#!/usr/bin/env bash
# Retire allowlisted SQL databases on modern and Classic servers.
set -euo pipefail

fail() {
  echo "##vso[task.logissue type=error]$*"
  echo "ERROR: $*" >&2
  exit 1
}

lowercase() {
  tr '[:upper:]' '[:lower:]' <<<"$1"
}

already_absent() {
  local error_codes='DatabaseNotFound|ResourceNotFound|ParentResourceNotFound|ResourceGroupNotFound'
  grep -Eq "^(Code: (${error_codes})$|ERROR: \((${error_codes})\)([[:space:]]|$))" <<<"$1"
}

add_database_targets() {
  local scope="$1" subscription="$2" resource_group="$3"
  local allowed_subscription allowed_group allowed_server database_name
  local database_names=(fieldconfig-microservice-blue)

  case "${scope}:${ENVIRONMENT:-}" in
    modern:dev)
      allowed_subscription='f27f4f47-2766-40c8-8450-f585675f76a2'
      database_names+=(fieldconfig-microservice-blue-imta-21884 permissions-blue-imta-21884)
      ;;
    modern:tst) allowed_subscription='0022ef8e-d44e-49c5-8cfd-5e8e9c6e913e' ;;
    modern:pre) allowed_subscription='3978eb4f-add1-415d-839b-db398e65a7d9' ;;
    modern:prd) allowed_subscription='5f38dc6f-69b9-4d1b-9000-7e0b8277e515' ;;
    classic:tst) allowed_subscription='00f1225e-37c2-4c7b-bc71-634164b667c6' ;;
    classic:pre) allowed_subscription='81ca326e-6270-418a-b764-e02a4ca60457' ;;
    classic:prd) allowed_subscription='79ee8c9c-33d7-4074-9f4c-a13f07c62a33' ;;
    *) fail "Unsupported SQL scope '${scope}' for ENVIRONMENT '${ENVIRONMENT:-}'" ;;
  esac

  local environment_prefix
  environment_prefix="$(tr '[:lower:]' '[:upper:]' <<<"${ENVIRONMENT}")"
  if [[ "${scope}" == "classic" ]]; then
    # IMTA-21925: Permissions green remains only in PRE and PRD Classic.
    database_names+=(permissions-blue)
    case "${ENVIRONMENT}" in
      pre|prd) database_names+=(permissions-green) ;;
    esac
    allowed_group="${environment_prefix}IMPINFRGP001"
    allowed_server="${environment_prefix}IMPDBSSQA001"
    if [[ "${ENVIRONMENT}" != "tst" ]]; then
      # The TST Countries pair is already tracked by the Classic decommission pipeline.
      database_names+=(
        fieldconfig-microservice-green
        countries-microservice-blue
        countries-microservice-green
      )
    fi
  else
    allowed_group="${environment_prefix}IMPINFRG1401"
    allowed_server="${environment_prefix}IMPDBSSQ1401"
  fi
  [[ "$(lowercase "${subscription}")" == "${allowed_subscription}" &&
     "$(lowercase "${resource_group}")" == "$(lowercase "${allowed_group}")" ]] \
    || fail "Deployment subscription or resource group does not match the allowlisted ${scope} SQL server for ${ENVIRONMENT}"

  local server_id="/subscriptions/${allowed_subscription}/resourceGroups/${allowed_group}/providers/Microsoft.Sql/servers/${allowed_server}"
  for database_name in "${database_names[@]}"; do
    database_ids+=("${server_id}/databases/${database_name}")
  done
}

delete_database() {
  local database_id="$1" result
  local subscription_path="${database_id#/subscriptions/}"
  local az_args=(--ids "${database_id}" --subscription "${subscription_path%%/*}" --only-show-errors)

  if ! result="$(az sql db show "${az_args[@]}" --query id -o tsv 2>&1)"; then
    if already_absent "${result}"; then
      echo "Already absent: ${database_id}"
      return
    fi
    printf '%s\n' "${result}" >&2
    fail "Could not read ${database_id}"
  fi

  [[ "$(lowercase "${result}")" == "$(lowercase "${database_id}")" ]] \
    || fail "Azure returned an unexpected resource ID for ${database_id}"

  if [[ "${DRY_RUN:-true}" != "false" ]]; then
    echo "Would delete ${database_id}"
  elif result="$(az sql db delete "${az_args[@]}" --yes -o none 2>&1)"; then
    echo "Deleted ${database_id}"
  elif already_absent "${result}"; then
    echo "Already absent: ${database_id}"
  else
    printf '%s\n' "${result}" >&2
    fail "Could not delete ${database_id}"
  fi
}

database_ids=()
add_database_targets modern "${SUBSCRIPTION_ID:-}" "${RESOURCE_GROUP_NAME:-}"
if [[ -n "${CLASSIC_SUBSCRIPTION_ID:-}${CLASSIC_RESOURCE_GROUP_NAME:-}" ]]; then
  [[ -n "${CLASSIC_SUBSCRIPTION_ID:-}" && -n "${CLASSIC_RESOURCE_GROUP_NAME:-}" ]] \
    || fail "Set both CLASSIC_SUBSCRIPTION_ID and CLASSIC_RESOURCE_GROUP_NAME for Classic SQL cleanup"
  add_database_targets classic "${CLASSIC_SUBSCRIPTION_ID}" "${CLASSIC_RESOURCE_GROUP_NAME}"
fi

for database_id in "${database_ids[@]}"; do
  delete_database "${database_id}"
done

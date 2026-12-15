#!/usr/bin/env bash
# IMTA-21911: Retire Field Config SQL databases on modern and Classic servers.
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

scope="${1:-modern}"
database_names=(fieldconfig-microservice-blue)
case "${scope}:${ENVIRONMENT:-}" in
  modern:dev)
    allowed_subscription='f27f4f47-2766-40c8-8450-f585675f76a2'
    database_names+=(fieldconfig-microservice-blue-imta-21884)
    ;;
  modern:tst) allowed_subscription='0022ef8e-d44e-49c5-8cfd-5e8e9c6e913e' ;;
  modern:pre) allowed_subscription='3978eb4f-add1-415d-839b-db398e65a7d9' ;;
  modern:prd) allowed_subscription='5f38dc6f-69b9-4d1b-9000-7e0b8277e515' ;;
  classic:tst) allowed_subscription='00f1225e-37c2-4c7b-bc71-634164b667c6' ;;
  classic:pre)
    allowed_subscription='81ca326e-6270-418a-b764-e02a4ca60457'
    database_names+=(fieldconfig-microservice-green)
    ;;
  classic:prd)
    allowed_subscription='79ee8c9c-33d7-4074-9f4c-a13f07c62a33'
    database_names+=(fieldconfig-microservice-green)
    ;;
  *) fail "Unsupported SQL scope '${scope}' for ENVIRONMENT '${ENVIRONMENT:-}'" ;;
esac

environment_prefix="$(tr '[:lower:]' '[:upper:]' <<<"${ENVIRONMENT}")"
if [[ "${scope}" == "classic" ]]; then
  allowed_group="${environment_prefix}IMPINFRGP001"
  allowed_server="${environment_prefix}IMPDBSSQA001"
else
  allowed_group="${environment_prefix}IMPINFRG1401"
  allowed_server="${environment_prefix}IMPDBSSQ1401"
fi
[[ "$(lowercase "${SUBSCRIPTION_ID:-}")" == "${allowed_subscription}" &&
   "$(lowercase "${RESOURCE_GROUP_NAME:-}")" == "$(lowercase "${allowed_group}")" ]] \
  || fail "Deployment subscription or resource group does not match the allowlisted ${scope} SQL server for ${ENVIRONMENT}"

delete_database() {
  local database_id="$1" result
  local az_args=(--ids "${database_id}" --subscription "${allowed_subscription}" --only-show-errors)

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

server_id="/subscriptions/${allowed_subscription}/resourceGroups/${allowed_group}/providers/Microsoft.Sql/servers/${allowed_server}"
for database_name in "${database_names[@]}"; do
  delete_database "${server_id}/databases/${database_name}"
done

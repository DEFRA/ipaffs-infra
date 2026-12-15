#!/usr/bin/env bash
# IMTA-21911: Retire Field Config SQL databases in the IPAFFS subscriptions.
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

database_names=(fieldconfig-microservice-blue)
case "${ENVIRONMENT:-}" in
  dev)
    allowed_subscription='f27f4f47-2766-40c8-8450-f585675f76a2'
    database_names+=(fieldconfig-microservice-blue-imta-21884)
    ;;
  tst) allowed_subscription='0022ef8e-d44e-49c5-8cfd-5e8e9c6e913e' ;;
  pre) allowed_subscription='3978eb4f-add1-415d-839b-db398e65a7d9' ;;
  prd) allowed_subscription='5f38dc6f-69b9-4d1b-9000-7e0b8277e515' ;;
  *) fail "Expected ENVIRONMENT to be dev, tst, pre or prd" ;;
esac

environment_prefix="$(tr '[:lower:]' '[:upper:]' <<<"${ENVIRONMENT}")"
allowed_group="${environment_prefix}IMPINFRG1401"
allowed_server="${environment_prefix}IMPDBSSQ1401"
[[ "$(lowercase "${SUBSCRIPTION_ID:-}")" == "${allowed_subscription}" &&
   "$(lowercase "${RESOURCE_GROUP_NAME:-}")" == "$(lowercase "${allowed_group}")" ]] \
  || fail "Deployment subscription or resource group does not match the allowlisted SQL server for ${ENVIRONMENT}"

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

#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
hook="${script_dir}/../hooks/dev/15-delete-countries-identities.sh"
test_dir="$(mktemp -d)"
trap 'rm -rf "${test_dir}"' EXIT
export PATH="${test_dir}:${PATH}"
export TEST_DIR="${test_dir}"
export SUBSCRIPTION='f27f4f47-2766-40c8-8450-f585675f76a2'
export ID_SCOPE="/subscriptions/${SUBSCRIPTION}/resourceGroups/DEVIMPINFRG1401/providers/Microsoft.ManagedIdentity/userAssignedIdentities"
export AZ_CALLS="${test_dir}/az-calls"

cat > "${test_dir}/az" <<'AZ'
#!/usr/bin/env bash
set -euo pipefail
[[ "$1" == identity ]] || exit 99
action="$2"
if [[ "${action}" == federated-credential ]]; then
  [[ "$3" == list && "$4" == --identity-name && "$6" == --resource-group && "$7" == DEVIMPINFRG1401 ]] || exit 99
  id="${ID_SCOPE}/$5"
  shift 7
else
  [[ "$3" == --ids ]] || exit 99
  id="$4"
  shift 4
fi
[[ " $* " == *" --subscription ${SUBSCRIPTION} "* ]] || exit 99
case "${id}" in
  "${ID_SCOPE}/devimpinfrg1401-dev-countries-service") role=service ;;
  "${ID_SCOPE}/devimpinfrg1401-dev-countries-migrations") role=migrations ;;
  *) exit 99 ;;
esac
printf '%s %s\n' "${action}" "${role}" >>"${AZ_CALLS}"

if [[ ! -f "${TEST_DIR}/${role}" ]]; then
  echo "ERROR: (ResourceNotFound) The identity was not found." >&2
  exit 3
fi

case "${action}:${role}:${SCENARIO}" in
  show:migrations:wrong-id)
    printf '%s-unexpected\n' "${id}"
    exit
    ;;
  list-resources:migrations:attached)
    printf '[{"id":"%s"}]\n' "${ID_SCOPE}/another-resource"
    exit
    ;;
  delete:migrations:delete-denied)
    echo "ERROR: (AuthorizationFailed) Permission denied." >&2
    exit 1
    ;;
esac

case "${action}" in
  show) tr '[:upper:]' '[:lower:]' <<<"${id}" ;;
  list-resources) echo '[]' ;;
  federated-credential)
    issuer='https://uksouth.oic.prod-aks.azure.com/770a2450-0227-4c62-90c7-4e38537f1102/48adc1eb-da60-4709-94e4-6971b7458732/'
    case "${SCENARIO}:${role}" in
      no-credentials:*) echo '[]'; exit ;;
      wrong-subject:migrations) role=another-service ;;
      wrong-issuer:migrations) issuer='https://example.test/' ;;
    esac
    printf '[{"subject":"system:serviceaccount:dev:countries-%s","issuer":"%s","audiences":["api://AzureADTokenExchange"]}]\n' "${role}" "${issuer}"
    ;;
  delete) rm "${TEST_DIR}/${role}" ;;
  *) exit 99 ;;
esac
AZ
chmod +x "${test_dir}/az"

run_hook() {
  : >"${AZ_CALLS}"
  ENVIRONMENT="${1:-dev}" DRY_RUN="${2:-}" SCENARIO="${3:-}" \
    SUBSCRIPTION_ID="${4-${SUBSCRIPTION}}" RESOURCE_GROUP_NAME="${5-DEVIMPINFRG1401}" bash "${hook}"
}

expect_failure() {
  local diagnostic="$1" output
  shift
  if output="$(run_hook "$@" 2>&1)" || [[ "${output}" != *"${diagnostic}"* ]]; then
    printf 'Expected failure containing %s\n%s\n' "${diagnostic}" "${output}" >&2
    exit 1
  fi
}

expect_no_deletes() {
  if grep -q '^delete ' "${AZ_CALLS}"; then
    printf 'Unexpected delete calls:\n%s\n' "$(cat "${AZ_CALLS}")" >&2
    exit 1
  fi
}

touch "${test_dir}/service" "${test_dir}/migrations"
expect_failure 'ENVIRONMENT to be dev' tst false
[[ ! -s "${AZ_CALLS}" ]]
expect_failure 'subscription or resource group' dev false '' '0022ef8e-d44e-49c5-8cfd-5e8e9c6e913e'
[[ ! -s "${AZ_CALLS}" ]]
expect_failure 'subscription or resource group' dev false '' "${SUBSCRIPTION}" TSTIMPINFRG1401
[[ ! -s "${AZ_CALLS}" ]]

dry_run_output="$(run_hook dev '' '' "${SUBSCRIPTION}" devimpinfrg1401)"
grep -Fxq "Would delete ${ID_SCOPE}/devimpinfrg1401-dev-countries-service" <<<"${dry_run_output}"
grep -Fxq "Would delete ${ID_SCOPE}/devimpinfrg1401-dev-countries-migrations" <<<"${dry_run_output}"
expect_no_deletes

expect_failure 'unexpected resource ID' dev false wrong-id
expect_no_deletes
expect_failure 'no associated Azure resources' dev false attached
expect_no_deletes
expect_failure 'Unexpected federated credentials' dev false wrong-subject
expect_no_deletes
expect_failure 'Unexpected federated credentials' dev false wrong-issuer
expect_no_deletes

expect_failure 'AuthorizationFailed' dev false delete-denied
[[ ! -f "${test_dir}/service" && -f "${test_dir}/migrations" ]]
run_hook dev false no-credentials
[[ ! -f "${test_dir}/migrations" ]]
run_hook dev false
[[ "$(cat "${AZ_CALLS}")" == $'show service\nshow migrations' ]]

echo "All Countries identity cleanup hook checks passed"

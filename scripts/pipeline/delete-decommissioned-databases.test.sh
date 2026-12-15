#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
hook="${script_dir}/../hooks/15-delete-decommissioned-databases.sh"
test_dir="$(mktemp -d)"
trap 'rm -rf "${test_dir}"' EXIT
export PATH="${test_dir}:${PATH}"
export AZ_CALLS="${test_dir}/az-calls"
export DATABASE_PRESENT="${test_dir}/database-present"
export FEATURE_DATABASE_PRESENT="${test_dir}/feature-database-present"
export DEV_PERMISSIONS_DATABASE_PRESENT="${test_dir}/permissions-database-present"
export CLASSIC_BLUE_DATABASE_PRESENT="${test_dir}/classic-blue-database-present"
export GREEN_DATABASE_PRESENT="${test_dir}/green-database-present"
export COUNTRIES_BLUE_DATABASE_PRESENT="${test_dir}/countries-blue-database-present"
export COUNTRIES_GREEN_DATABASE_PRESENT="${test_dir}/countries-green-database-present"
export PERMISSIONS_BLUE_PRESENT="${test_dir}/permissions-blue-present"
export PERMISSIONS_GREEN_PRESENT="${test_dir}/permissions-green-present"

cat > "${test_dir}/az" <<'AZ'
#!/usr/bin/env bash
set -euo pipefail
echo "$*" >> "${AZ_CALLS}"
database_present="${DATABASE_PRESENT}"
case "$5" in
  */fieldconfig-microservice-blue-imta-21884) database_present="${FEATURE_DATABASE_PRESENT}" ;;
  */permissions-blue-imta-21884) database_present="${DEV_PERMISSIONS_DATABASE_PRESENT}" ;;
  */servers/*IMPDBSSQA001/databases/fieldconfig-microservice-blue) database_present="${CLASSIC_BLUE_DATABASE_PRESENT}" ;;
  */fieldconfig-microservice-green) database_present="${GREEN_DATABASE_PRESENT}" ;;
  */countries-microservice-blue) database_present="${COUNTRIES_BLUE_DATABASE_PRESENT}" ;;
  */countries-microservice-green) database_present="${COUNTRIES_GREEN_DATABASE_PRESENT}" ;;
  */permissions-blue) database_present="${PERMISSIONS_BLUE_PRESENT}" ;;
  */permissions-green) database_present="${PERMISSIONS_GREEN_PRESENT}" ;;
esac
case "$1 $2 $3" in
  "sql db show")
    case "${SCENARIO:-}" in
      missing-group) echo "Code: ResourceGroupNotFound" >&2; exit 3 ;;
      read-forbidden) echo "ERROR: (AuthorizationFailed) Read denied" >&2; exit 1 ;;
      unexpected-id) echo "${5%-blue}-green"; exit 0 ;;
    esac
    if [[ ! -f "${database_present}" ]]; then
      echo "ERROR: (ResourceNotFound) Database missing" >&2
      exit 3
    fi
    tr '[:upper:]' '[:lower:]' <<<"$5"
    ;;
  "sql db delete")
    case "${SCENARIO:-}" in
      delete-locked) echo "ERROR: (ScopeLocked) Delete denied" >&2; exit 1 ;;
      feature-locked)
        if [[ "${database_present}" == "${FEATURE_DATABASE_PRESENT}" ]]; then
          echo "ERROR: (ScopeLocked) Delete denied" >&2
          exit 1
        fi
        ;;
      already-deleted)
        rm -f "${database_present}"
        echo "ERROR: (DatabaseNotFound) Database missing" >&2
        exit 3
        ;;
    esac
    rm -f "${database_present}"
    ;;
  *) exit 99 ;;
esac
AZ
chmod +x "${test_dir}/az"
touch "${PERMISSIONS_BLUE_PRESENT}" "${PERMISSIONS_GREEN_PRESENT}"

run_hook() {
  : > "${AZ_CALLS}"
  ENVIRONMENT="$1" SUBSCRIPTION_ID="$2" RESOURCE_GROUP_NAME="$3" DRY_RUN="$4" \
    SCENARIO="${5:-}" CLASSIC_SUBSCRIPTION_ID="${6:-}" CLASSIC_RESOURCE_GROUP_NAME="${7:-}" \
    bash "${hook}"
}

expect_failure() {
  local diagnostic="$1" output
  shift
  if output="$(run_hook "$@" 2>&1)" || [[ "${output}" != *"${diagnostic}"* ]]; then
    printf 'Expected failure containing %s\n%s\n' "${diagnostic}" "${output}" >&2
    exit 1
  fi
}

check_scope() {
  local environment="$1" subscription="$2" group="$3" server="$4"
  local classic_subscription="${5:-}" classic_group="${6:-}" classic_server="${7:-}"
  local server_id="/subscriptions/${subscription}/resourceGroups/${group}/providers/Microsoft.Sql/servers/${server}"
  local expected=("${server_id}/databases/fieldconfig-microservice-blue")
  if [[ -n "${classic_subscription}" ]]; then
    local classic_server_id="/subscriptions/${classic_subscription}/resourceGroups/${classic_group}/providers/Microsoft.Sql/servers/${classic_server}"
    expected+=(
      "${classic_server_id}/databases/fieldconfig-microservice-blue"
      "${classic_server_id}/databases/permissions-blue"
    )
    if [[ "${environment}" != "tst" ]]; then
      expected+=(
        "${classic_server_id}/databases/fieldconfig-microservice-green"
        "${classic_server_id}/databases/countries-microservice-blue"
        "${classic_server_id}/databases/countries-microservice-green"
        "${classic_server_id}/databases/permissions-green"
      )
    fi
  fi

  local output database_id subscription_path
  output="$(run_hook "${environment}" "${subscription}" "${group}" "" "" "${classic_subscription}" "${classic_group}")"
  for database_id in "${expected[@]}"; do
    subscription_path="${database_id#/subscriptions/}"
    grep -qxF "Would delete ${database_id}" <<<"${output}"
    grep -qxF "sql db show --ids ${database_id} --subscription ${subscription_path%%/*} --only-show-errors --query id -o tsv" "${AZ_CALLS}"
  done
  [[ "$(wc -l < "${AZ_CALLS}")" -eq "${#expected[@]}" && -f "${DATABASE_PRESENT}" &&
     -f "${CLASSIC_BLUE_DATABASE_PRESENT}" && -f "${GREEN_DATABASE_PRESENT}" &&
     -f "${COUNTRIES_BLUE_DATABASE_PRESENT}" && -f "${COUNTRIES_GREEN_DATABASE_PRESENT}" ]]
}

dev_subscription='f27f4f47-2766-40c8-8450-f585675f76a2'
tst_subscription='0022ef8e-d44e-49c5-8cfd-5e8e9c6e913e'
pre_subscription='3978eb4f-add1-415d-839b-db398e65a7d9'
prd_subscription='5f38dc6f-69b9-4d1b-9000-7e0b8277e515'
classic_tst_subscription='00f1225e-37c2-4c7b-bc71-634164b667c6'
classic_pre_subscription='81ca326e-6270-418a-b764-e02a4ca60457'
classic_prd_subscription='79ee8c9c-33d7-4074-9f4c-a13f07c62a33'
dev_target=(dev "${dev_subscription}" devimpinfrg1401 false)
dev_database="/subscriptions/${dev_subscription}/resourceGroups/DEVIMPINFRG1401/providers/Microsoft.Sql/servers/DEVIMPDBSSQ1401/databases/fieldconfig-microservice-blue"
feature_database="${dev_database}-imta-21884"
dev_permissions_database="${dev_database%/*}/permissions-blue-imta-21884"
prd_target=(prd "${prd_subscription}" prdimpinfrg1401 false)
prd_database="/subscriptions/${prd_subscription}/resourceGroups/PRDIMPINFRG1401/providers/Microsoft.Sql/servers/PRDIMPDBSSQ1401/databases/fieldconfig-microservice-blue"

touch "${DATABASE_PRESENT}" "${FEATURE_DATABASE_PRESENT}" "${CLASSIC_BLUE_DATABASE_PRESENT}" "${GREEN_DATABASE_PRESENT}" \
  "${COUNTRIES_BLUE_DATABASE_PRESENT}" "${COUNTRIES_GREEN_DATABASE_PRESENT}"
touch "${DEV_PERMISSIONS_DATABASE_PRESENT}"
output="$(run_hook dev "${dev_subscription}" DEVIMPINFRG1401 true)"
for database_id in "${dev_database}" "${feature_database}" "${dev_permissions_database}"; do
  grep -qxF "Would delete ${database_id}" <<<"${output}"
  grep -qxF "sql db show --ids ${database_id} --subscription ${dev_subscription} --only-show-errors --query id -o tsv" "${AZ_CALLS}"
done
[[ "$(wc -l < "${AZ_CALLS}")" -eq 3 && -f "${DATABASE_PRESENT}" && -f "${FEATURE_DATABASE_PRESENT}" &&
   -f "${DEV_PERMISSIONS_DATABASE_PRESENT}" ]]
check_scope tst "${tst_subscription}" TSTIMPINFRG1401 TSTIMPDBSSQ1401 "${classic_tst_subscription}" TSTIMPINFRGP001 TSTIMPDBSSQA001
check_scope pre "${pre_subscription}" PREIMPINFRG1401 PREIMPDBSSQ1401 "${classic_pre_subscription}" PREIMPINFRGP001 PREIMPDBSSQA001
check_scope prd "${prd_subscription}" PRDIMPINFRG1401 PRDIMPDBSSQ1401 "${classic_prd_subscription}" PRDIMPINFRGP001 PRDIMPDBSSQA001
check_scope tst "${tst_subscription}" TSTIMPINFRG1401 TSTIMPDBSSQ1401

expect_failure "Unsupported SQL scope" snd "${dev_subscription}" DEVIMPINFRG1401 false
[[ ! -s "${AZ_CALLS}" ]]
expect_failure "Unsupported SQL scope" "${dev_target[@]}" "" "${classic_tst_subscription}" TSTIMPINFRGP001
[[ ! -s "${AZ_CALLS}" ]]
expect_failure "Set both CLASSIC_" "${prd_target[@]}" "" "${classic_prd_subscription}"
[[ ! -s "${AZ_CALLS}" ]]
expect_failure "Set both CLASSIC_" "${prd_target[@]}" "" "" PRDIMPINFRGP001
[[ ! -s "${AZ_CALLS}" ]]
expect_failure "does not match the allowlisted classic" "${prd_target[@]}" "" "${prd_subscription}" PRDIMPINFRGP001
[[ ! -s "${AZ_CALLS}" ]]
expect_failure "does not match the allowlisted classic" pre "${pre_subscription}" PREIMPINFRG1401 false "" "${classic_pre_subscription}" PREIMPINFRGP002
[[ ! -s "${AZ_CALLS}" ]]
expect_failure "does not match" prd "${pre_subscription}" PRDIMPINFRG1401 false
[[ ! -s "${AZ_CALLS}" ]]
expect_failure "does not match" prd "${prd_subscription}" PRDIMPINFRGP001 false
[[ ! -s "${AZ_CALLS}" ]]
expect_failure "unexpected resource ID" "${prd_target[@]}" unexpected-id
[[ "$(wc -l < "${AZ_CALLS}")" -eq 1 && -f "${DATABASE_PRESENT}" ]]
expect_failure "Could not read" "${prd_target[@]}" read-forbidden
[[ "$(wc -l < "${AZ_CALLS}")" -eq 1 && -f "${DATABASE_PRESENT}" ]]
expect_failure "Could not delete" "${prd_target[@]}" delete-locked
[[ "$(wc -l < "${AZ_CALLS}")" -eq 2 && -f "${DATABASE_PRESENT}" ]]

[[ "$(run_hook "${prd_target[@]}")" == "Deleted ${prd_database}" ]]
grep -qxF "sql db delete --ids ${prd_database} --subscription ${prd_subscription} --only-show-errors --yes -o none" "${AZ_CALLS}"
[[ "$(wc -l < "${AZ_CALLS}")" -eq 2 && ! -f "${DATABASE_PRESENT}" ]]
[[ "$(run_hook "${prd_target[@]}")" == "Already absent: ${prd_database}" ]]
[[ "$(wc -l < "${AZ_CALLS}")" -eq 1 ]]
[[ "$(run_hook "${prd_target[@]}" missing-group)" == "Already absent: ${prd_database}" ]]
[[ "$(wc -l < "${AZ_CALLS}")" -eq 1 ]]

touch "${DATABASE_PRESENT}"
[[ "$(run_hook "${prd_target[@]}" already-deleted)" == "Already absent: ${prd_database}" ]]
[[ "$(wc -l < "${AZ_CALLS}")" -eq 2 && ! -f "${DATABASE_PRESENT}" ]]

touch "${DATABASE_PRESENT}"
expect_failure "Could not delete ${feature_database}" "${dev_target[@]}" feature-locked
[[ "$(wc -l < "${AZ_CALLS}")" -eq 4 && ! -f "${DATABASE_PRESENT}" && -f "${FEATURE_DATABASE_PRESENT}" &&
   -f "${DEV_PERMISSIONS_DATABASE_PRESENT}" ]]
output="$(run_hook "${dev_target[@]}")"
grep -qxF "Already absent: ${dev_database}" <<<"${output}"
for database_id in "${feature_database}" "${dev_permissions_database}"; do
  grep -qxF "Deleted ${database_id}" <<<"${output}"
  grep -qxF "sql db delete --ids ${database_id} --subscription ${dev_subscription} --only-show-errors --yes -o none" "${AZ_CALLS}"
done
[[ "$(wc -l < "${AZ_CALLS}")" -eq 5 && ! -f "${FEATURE_DATABASE_PRESENT}" && ! -f "${DEV_PERMISSIONS_DATABASE_PRESENT}" ]]
output="$(run_hook "${dev_target[@]}")"
grep -qxF "Already absent: ${dev_permissions_database}" <<<"${output}"
[[ "$(wc -l < "${AZ_CALLS}")" -eq 3 ]]

touch "${DATABASE_PRESENT}"
classic_prd_target=("${prd_target[@]}" "" "${classic_prd_subscription}" PRDIMPINFRGP001)
classic_prd_blue="/subscriptions/${classic_prd_subscription}/resourceGroups/PRDIMPINFRGP001/providers/Microsoft.Sql/servers/PRDIMPDBSSQA001/databases/fieldconfig-microservice-blue"
classic_prd_green="${classic_prd_blue%-blue}-green"
classic_prd_countries_blue="${classic_prd_blue%/*}/countries-microservice-blue"
classic_prd_countries_green="${classic_prd_countries_blue%-blue}-green"
classic_prd_permissions_blue="${classic_prd_blue%/*}/permissions-blue"
classic_prd_permissions_green="${classic_prd_blue%/*}/permissions-green"
output="$(run_hook "${classic_prd_target[@]}")"
for database_id in "${prd_database}" "${classic_prd_blue}" "${classic_prd_green}" \
    "${classic_prd_countries_blue}" "${classic_prd_countries_green}" \
    "${classic_prd_permissions_blue}" "${classic_prd_permissions_green}"; do
  subscription_path="${database_id#/subscriptions/}"
  grep -qxF "Deleted ${database_id}" <<<"${output}"
  grep -qxF "sql db delete --ids ${database_id} --subscription ${subscription_path%%/*} --only-show-errors --yes -o none" "${AZ_CALLS}"
done
[[ "$(wc -l < "${AZ_CALLS}")" -eq 14 && ! -f "${DATABASE_PRESENT}" &&
   ! -f "${CLASSIC_BLUE_DATABASE_PRESENT}" && ! -f "${GREEN_DATABASE_PRESENT}" &&
   ! -f "${COUNTRIES_BLUE_DATABASE_PRESENT}" && ! -f "${COUNTRIES_GREEN_DATABASE_PRESENT}" &&
   ! -f "${PERMISSIONS_BLUE_PRESENT}" && ! -f "${PERMISSIONS_GREEN_PRESENT}" ]]
run_hook "${classic_prd_target[@]}" > /dev/null
[[ "$(wc -l < "${AZ_CALLS}")" -eq 7 ]]

echo "All decommissioned database hook checks passed"

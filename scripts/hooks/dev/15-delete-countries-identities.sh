#!/usr/bin/env bash
# IMTA-21856: Retire the two identities from the old Countries service name.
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
  local error_codes='ResourceNotFound|ParentResourceNotFound|ResourceGroupNotFound'
  grep -Eq "^(Code: (${error_codes})$|ERROR: \\((${error_codes})\\)([[:space:]]|$))" <<<"$1"
}

subscription='f27f4f47-2766-40c8-8450-f585675f76a2'
resource_group='DEVIMPINFRG1401'
issuer='https://uksouth.oic.prod-aks.azure.com/770a2450-0227-4c62-90c7-4e38537f1102/48adc1eb-da60-4709-94e4-6971b7458732/'

[[ "${ENVIRONMENT:-}" == dev ]] || fail "Expected ENVIRONMENT to be dev"
[[ "$(lowercase "${SUBSCRIPTION_ID:-}")" == "${subscription}" &&
   "$(lowercase "${RESOURCE_GROUP_NAME:-}")" == "$(lowercase "${resource_group}")" ]] \
  || fail "Deployment subscription or resource group does not match the allowlisted Countries identities"

az_args=(--subscription "${subscription}" --only-show-errors)
identity_scope="/subscriptions/${subscription}/resourceGroups/${resource_group}/providers/Microsoft.ManagedIdentity/userAssignedIdentities"
candidates=()

for role in service migrations; do
  name="devimpinfrg1401-dev-countries-${role}"
  identity_id="${identity_scope}/${name}"
  if ! result="$(az identity show --ids "${identity_id}" "${az_args[@]}" --query id -o tsv 2>&1)"; then
    if already_absent "${result}"; then
      echo "Already absent: ${identity_id}"
      continue
    fi
    printf '%s\n' "${result}" >&2
    fail "Could not read ${identity_id}"
  fi
  [[ "$(lowercase "${result}")" == "$(lowercase "${identity_id}")" ]] \
    || fail "Azure returned an unexpected resource ID for ${identity_id}"

  resources="$(az identity list-resources --ids "${identity_id}" "${az_args[@]}" -o json)" \
    || fail "Could not list associated resources for ${identity_id}"
  jq -e 'type == "array" and length == 0' <<<"${resources}" >/dev/null \
    || fail "Expected no associated Azure resources for ${identity_id}"

  credentials="$(az identity federated-credential list --identity-name "${name}" \
    --resource-group "${resource_group}" "${az_args[@]}" -o json)" \
    || fail "Could not list federated credentials for ${identity_id}"
  jq -e --arg subject "system:serviceaccount:dev:countries-${role}" --arg issuer "${issuer}" '
    type == "array" and length <= 1 and all(.[]; .subject == $subject and .issuer == $issuer
      and .audiences == ["api://AzureADTokenExchange"])
  ' <<<"${credentials}" >/dev/null || fail "Unexpected federated credentials on ${identity_id}"

  candidates+=("${identity_id}")
done

if [[ ${#candidates[@]} -eq 0 ]]; then
  exit 0
fi

for identity_id in "${candidates[@]}"; do
  if [[ "${DRY_RUN:-true}" != "false" ]]; then
    echo "Would delete ${identity_id}"
  elif result="$(az identity delete --ids "${identity_id}" "${az_args[@]}" -o none 2>&1)"; then
    echo "Deleted ${identity_id}"
  elif already_absent "${result}"; then
    echo "Already absent: ${identity_id}"
  else
    printf '%s\n' "${result}" >&2
    fail "Could not delete ${identity_id}"
  fi
done

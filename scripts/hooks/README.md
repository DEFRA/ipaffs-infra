# Deployment hooks

The `RunHooks` stage runs deployment hooks directly after the Entra group stages.
Its Azure CLI task calls `scripts/pipeline/run-hooks.sh`, which discovers hook
scripts in this directory.

## Naming and order

Hooks are `NN-what-it-does.sh` and run in lexical filename order, so the numeric
prefix sets the sequence (`10-` before `20-`), as with the Bicep layers.

Only `*.sh` files run. Any other suffix is ignored, so `00-hello-world.sh.example`
is a disabled hook kept as a template: copy it and drop the suffix to start a new one.

## Environment overrides

Hooks in an environment subdirectory (`dev`, `tst`, `pre`, `prd`) are
merged in by filename before sorting.

- a same-named file replaces the common hook for that environment
- a new name is added to the sequence for that environment only
- a same-named no-op (`exit 0`) disables a common hook for that environment

## Contract

Every hook must:

- be idempotent: a second run makes no changes and exits 0
- honour `DRY_RUN`: when `true`, log what would change and change nothing
- exit non-zero with a clear message on failure; the runner then fails the
  pipeline and skips the remaining hooks

Hooks run with `bash`, so the execute bit is not required.

## Environment variables

Set by the stage for every hook:

| Variable              | Value                                                   |
|-----------------------|---------------------------------------------------------|
| `ENVIRONMENT`         | `dev`, `tst`, `pre` or `prd`                             |
| `DRY_RUN`             | whether the run previews changes                        |
| `SUBSCRIPTION_ID`     | the environment's modern subscription                  |
| `RESOURCE_GROUP_NAME` | the environment's modern infrastructure resource group |

The Azure CLI task uses the environment's `serviceConnection`. In TST, PRE
and PRD it also passes `CLASSIC_SUBSCRIPTION_ID` and
`CLASSIC_RESOURCE_GROUP_NAME` for the Field Config hook to select the Classic
SQL server.

## Dry run

The stage applies hooks on `main` and on tags in the infrastructure release
pipeline. Other branches default to `DRY_RUN=true`. The infrastructure pipeline
has a `runHooksOnBranch` parameter that forces a real run from a branch so a new
hook can be tested end to end. Use it sparingly and only against lower
environments.

## Hooks

| Hook | What it does |
|------|--------------|
| `10-delete-decommissioned-secrets.sh` | Deletes the secrets named in `decommissioned-secrets.txt` from the environment's Key Vault (`<ENV>IMPINFKV1401`). Secrets already absent are skipped, and deletion is a soft delete that is never purged, so a secret can be recovered within the vault's retention period. The pipeline identity needs a Key Vault role that allows `secrets/delete`. Tests: `bash scripts/pipeline/delete-decommissioned-secrets.test.sh` |
| `15-delete-decommissioned-databases.sh` | Deletes the allowlisted Field Config databases on modern and Classic SQL (IMTA-21911), the Countries blue and green databases in PRE and PRD Classic (IMTA-21856), and the retired Permissions databases in TST, PRE and PRD Classic (IMTA-21925). The Classic decommission inventory handles the TST Countries pair. The hook checks the deployment scope and returned database IDs, and skips absent databases. Tests use `bash scripts/pipeline/delete-decommissioned-databases.test.sh`. |
| `20-delete-unused-elastic-pools.sh` | Removes the explicitly listed SQL elastic pool resource ID for TST, PRE or PRD (IMTA-21420). The hook checks the deployment subscription and resource group against the listed ID, skips missing pools, and fails if Azure cannot confirm the pool is empty. |
| `30-delete-unused-redis.sh` | Removes the allowlisted Azure Cache for Redis instance and its dedicated private endpoint from the new DEV, TST, PRE or PRD subscription (IMTA-21720). The hook verifies their resource IDs and bindings before deleting either resource and skips resources already absent. Existing records in the shared Private Link DNS zones require separate cleanup by the DNS owner. Tests: `bash scripts/pipeline/delete-unused-redis.test.sh` |
| `dev/15-delete-countries-identities.sh` | Removes the two DEV user-assigned identities left from the old Countries service name (IMTA-21856). It verifies their resource IDs, confirms that no Azure resources are attached and accepts only the expected federated credentials. Tests use `bash scripts/pipeline/delete-countries-identities.test.sh`. |

# GCP BYOC v2 bootstrap module

This module prepares an existing dedicated customer project for Braintrust-managed data planes.

Deployment manages application RBAC through project-wide `container.roles.bind` and `container.roles.escalate` grants. It can grant itself arbitrary namespaced Kubernetes permissions in accessible clusters. This standard managed model assumes the project is dedicated to Braintrust. Review the [effective permissions](PERMISSIONS.md#grant-boundaries) before applying it to a project with other workloads or a customer-managed IAM design.
It creates access identities, API configuration, and encrypted storage. It creates no data plane resources.

The project must belong to a Google Cloud organization. Braintrust does not support projects outside an organization.
The plan reads the project ancestry. It fails if the project has no organization, or if `organization_id` differs from the organization of the project. This check also applies to a project in a folder.

The [customer root](examples/customer/README.md) accepts the Braintrust tfvars file.
A standalone root can reference this public module through an approved immutable commit:

```hcl
source = "git::https://github.com/braintrustdata/terraform-google-braintrust-data-plane.git//managed-byoc?ref=<approved-commit-sha>"
```

## Inputs and handoff

| Required input | Purpose |
| --- | --- |
| `project_id`, `project_number` | Existing project and expected numeric identity. |
| `region` | Deployment region and default bucket location. |
| `bootstrap_id` | Braintrust-assigned `bsp_` UUIDv7 identifier. |
| `braintrust_bridge_service_account` | Exact Braintrust account with deployment impersonation access. No default. |
| `organization_id` | Numeric ID of the organization that contains the project. The PAM service agent of this organization manages diagnostics grants. Run `gcloud projects get-ancestors <project_id>` to find it. |
| `deployment_name` | Name of the data plane. Required if `enable_name_conditions` is true (default). |

Optional inputs control name conditions, the diagnostics approval mode and notifications, the Editor removal, labels, bucket placement, existing keys, license secret references, and quota requests.
[variables.tf](variables.tf) defines validation and defaults.
The `bootstrap` output contains resource references for Braintrust, without credentials or secret values.
The bootstrap supports one data plane in the dedicated project.

## Data plane settings

The data plane module keeps its defaults for deployments without this bootstrap.
With this bootstrap, set these data plane inputs:

| Input | Value | Reason |
| --- | --- | --- |
| `deploy_service_account_email` | The deployment account | The deployer identity for the worker firewall settings. |
| `loop_runtime_options.installer_service_account_email` | `bootstrap.loop_installer_service_account` from the bootstrap output | The Loop installer Kubernetes Job runs as this account through Workload Identity. The module then creates no installer account and no `roles/container.admin` grant. The deployer can grant `workloadIdentityUser` on this account only, so keep `grant_installer_workload_identity` at its default, `true`. |
| `manage_isolated_worker_firewall_role` | `false` | The deployment account cannot create custom roles. The bootstrap grants the same firewall permissions in its `firewall` role. |
| `isolated_worker_dns_roles` | `bootstrap.isolated_worker_dns_roles` from the bootstrap output | The bootstrap defines the two DNS roles. Without this input, the module looks for older role names, or uses broader predefined roles. |
| `loop_runtime_options.grant_license_access` | `false` | The bootstrap grants license read access on the exact `license_secrets` and on the secrets under `license_secret_prefix`. The deployment account cannot grant `secretAccessor` on the project. |

Include the Brainstore license secret in `license_secrets`, or create it under `license_secret_prefix`.
See [License secrets](#license-secrets).
The data plane caller also passes the `kubernetes.isolated_workers` provider for the installer Job. See the data plane `ISOLATED_WORKERS.md`.

## License secrets

Each data plane reads its Brainstore license from a Secret Manager secret. The bootstrap grants read access in one of two ways. You can use both.

| Input | Grant | Use |
| --- | --- | --- |
| `license_secrets` | One grant on each exact secret. The secret can be in another project. | A few long-lived licenses. A new license needs a change of this input and a new apply of the bootstrap. |
| `license_secret_prefix` | One project grant, with the condition `bt_license_prefix`, on each secret in the bootstrap project whose ID starts with the prefix. | One license for each deployment. A new deployment needs only a new secret under the prefix. The bootstrap does not change. |

Use a prefix that no other secret in the project uses, for example `braintrust-license-`.
The condition keeps out the secrets that the data plane module owns: the IDs that end with `-postgres-password`, `-tls-seed`, `-server-tls`, or `-client-tls`.
The Deployment account and the Loop installer account get the same read access: secret metadata, the secret policy, and the version payloads.
The grant uses the project number form of the secret name, because Secret Manager evaluates conditions with that form.

To add a license for a new deployment:

1. Create the secret `<prefix><deployment>` in the bootstrap project, for example `braintrust-license-acme`.
2. Add the license key as the first version.
3. Give the secret ID to the deployment as its license secret name.

The customer creates the secret and its enabled license version through their approved secret workflow. This module grants access; it does not create or ingest license values.
Exact `license_secrets` must exist before bootstrap apply. A prefix grant does not require matching secrets to exist at that point; the selected secret and an enabled version must exist before data plane deployment.
Keep values out of Terraform inputs, Terraform-managed secret versions, state, plans, logs, and handoff files. Use a license for the Braintrust application organization selected by the deployment.

## Resources and access

| Resource | Access |
| --- | --- |
| Deployment account | Workload administration in three grant groups (see [Permissions](PERMISSIONS.md)), and separate state, evidence, key metadata, and optional license grants. |
| Observer account | Cloud health and metrics. The Braintrust support group can impersonate it. |
| Loop installer account | Kubernetes object administration, RBAC escalate and bind on the project, and license reads for the Loop installer Job, which uses it through Workload Identity. Deployment controls who can use it: Deployment creates the Job and can grant Workload Identity on the account, also to itself. During a PAM grant, diagnostics can also reach it. See [Permissions](PERMISSIONS.md). |
| Diagnostics entitlement | PAM grants the diagnostics role to a Braintrust engineer for a maximum of 4 hours. No service account. |
| Default Compute Engine account | The bootstrap removes `roles/editor` from it, unless `remove_default_compute_editor = false`. |
| State bucket | Private, versioned, encrypted storage for later data plane operations. |
| Evidence bucket | Separate private, versioned, encrypted storage. Deployment can create and list objects. |
| APIs and service agents | Required services and Google-managed identities for later deployment. |

The customer credentials require API, service account, custom role, project IAM, bucket, KMS, and PAM entitlement administration for the declared resources.
Service Usage and Resource Manager access must exist before the first apply.
External key projects also require custom role and project IAM access, plus policy access on the selected resources.
Exact license secrets and external project APIs must already exist. Secrets selected through a prefix may be created after bootstrap apply.

[Permissions](PERMISSIONS.md) describes the grants and their limits.
[Service agents](SERVICE_AGENTS.md) describes API preparation and resource ownership.

## Storage

`state_storage` and `evidence_storage` independently accept `location`, `data_locations`, and `kms_key`.
Location defaults to `region`. Configurable dual-region placement requires two supported regions.
The [location catalog](data/storage-locations.json) defines accepted combinations.

Each bucket uses a separate module-created KMS key unless an existing key is supplied.
An existing key requires a full CryptoKey reference, symmetric encryption, and an enabled primary version.
Its location must match the bucket location. `EU` maps to `europe`. Global keys are unsupported.
The Storage service agent receives encryption access. Deployment receives key metadata access only.
Existing objects still require their original keys after a default key change.

The customer controls this bootstrap root's backend separately from these buckets.
The [customer setup](examples/customer/README.md#setup) covers the optional backend.

Terraform waits 60 seconds after creation or an update of either storage role before it applies the bucket grants.
The delay uses the `hashicorp/time` provider and repeats after either role changes or requires replacement.
Later applies without role changes do not repeat the delay.
The delay reduces role propagation failures, but GCP can require more time.

## Quotas

Quota requests default to disabled.
`request_quotas = true` requires a customer `quota_contact_email` with quota update permission.
Default regional targets are 500 vCPUs and 22,500 GB of Local SSD for each of the C4A and C4 families.
Braintrust prefers C4A, and uses C4 if C4A is not available.
The targets are the same for GKE Autopilot and Standard.
`quota_preferences` replaces those targets.

Terraform can request decreases after input changes.
The output separates requested values, granted values, and pending status. Apply success does not guarantee capacity.
Existing preferences require import before management.
The customer provider pins version `8.4.0`, which retains quota preferences in Google Cloud after Terraform removal.

## Module contract

`data/contract.json` declares the contract version of the bootstrap inputs, outputs, and data files.
The version increases when inputs, outputs, or grant rendering rules require different behavior in the deployment management system. Compatible permission-list changes use the same contract. The immutable module commit and data digest identify their exact grant definitions and preserve historical package verification.
A commit without the file implements contract 1.

| Contract | Change |
| --- | --- |
| 1 | Initial v2 bootstrap. |
| 2 | Adds the Loop installer account, `data/permissions/loop-installer.json`, and the `loop_installer_service_account` output. Deployment can grant only Workload Identity on the installer account. It has no IAM `actAs` on any bootstrap account, but it can use the installer account through Workload Identity. |
| 3 | Adds the `license_secret_prefix` input and output, and the conditional project grants `bt_license_prefix` for Deployment and the Loop installer. |
| 4 | Factors the shared license prefix check outside the resource-type branches to meet IAM's 12-logical-operator limit. Permissions and outputs stay the same. Readiness must compare the contract 4 expression. |
| 5 | Matches both project-ID and project-number GKE resource names. Cluster lifecycle requests use the ID; the IAM-authenticated DNS endpoint checks `container.clusters.connect` with the number. Both retain the configured region and cluster-name prefixes. |

Contract 3's prefix condition has 13 logical operators; Google rejects both prefix grants during apply. Exact-secret grants are unaffected.
For an interrupted prefix bootstrap, retain its Terraform state and request a contract 4 package for the same bootstrap after your deployment management system supports that contract. Review the new plan and finish the apply before registering outputs and validating readiness. Do not edit an issued package or add broader license grants manually.

Contracts 1 through 4 match only project-ID GKE paths. With name conditions enabled, infrastructure can deploy successfully while DNS endpoint access returns 403. Upgrade the same bootstrap to contract 5 or later after your deployment management system supports it. Keep the existing backend, project, and identities; review and apply the new IAM condition before registering outputs and validating readiness. This correction preserves the cluster-name restrictions.

## Procedure for the retention handoff

Buckets and module-created keys use `ABANDON`. APIs remain enabled after removal.
Key and platform IAM grants use `prevent_destroy` while their resource configuration remains present.
Module removal removes those guards, so retained resources require an explicit grant handoff.

1. Stop Braintrust operations for this bootstrap.
2. Record the retained buckets, keys, historical key dependencies, and platform grants.
3. Preserve the bootstrap state and its history.
4. From the repository root, review the grant addresses below.

```bash
terraform -chdir=managed-byoc/examples/customer state rm -dry-run \
  'module.bootstrap.google_kms_crypto_key_iam_member.storage_service_agent' \
  'module.bootstrap.google_project_iam_member.service_agents'
```

5. Remove those grants from Terraform state without a cloud revocation.

```bash
terraform -chdir=managed-byoc/examples/customer state rm \
  'module.bootstrap.google_kms_crypto_key_iam_member.storage_service_agent' \
  'module.bootstrap.google_project_iam_member.service_agents'
terraform -chdir=managed-byoc/examples/customer plan -destroy -var-file=customer.tfvars
```

6. Review the destroy plan before module removal.
7. Retain the encryption keys and grants that retained objects require.

Other roots require their actual module addresses.
A later apply can manage the grants again. Retained resources require import before reuse.
[Access control](ACCESS.md) covers revocation without bootstrap removal.

## Validation status

Local tests use mock providers. Live permission, revocation, and lifecycle acceptance remain incomplete.
The output reports `issuable = false`, `machine_execution_supported = false`, and `diagnostics_activation_supported = true`.
Live tests of the IAM management role limits and the data plane name conditions remain incomplete.
[Design limits](DESIGN.md) lists the remaining checks.

```bash
mise run lint
mise run validate
mise run test
```

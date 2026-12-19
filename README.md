# Braintrust Terraform Google Module

This module is used to create the VPC, Databases, Redis, Storage, IAM, and associated resources for the self-hosted Braintrust data plane on Google using Google Kubernetes Engine.

## Managed BYOC v2 bootstrap

The separate [customer bootstrap root](managed-byoc/examples/customer/README.md) prepares a dedicated GCP project for Braintrust-managed BYOC v2.
Braintrust supplies the customer tfvars file.
The customer applies that file through the bootstrap root.
The bootstrap module does not create the data plane.
The data plane root and its examples do not call the bootstrap module.

## Module Configuration

Module input variables are defined in [`variables.tf`](variables.tf) and
outputs are defined in [`outputs.tf`](outputs.tf).

## Existing Cloud KMS keys

By default, the module creates one regional Cloud KMS CryptoKey and uses it for
Cloud SQL, Redis, GCS, and GKE. For a new deployment that must use
caller-managed keys, provide all four keys by service type:

```hcl
kms_key_ids = {
  cloud_sql = "projects/example-kms/locations/us-central1/keyRings/data/cryptoKeys/cloud-sql"
  redis     = "projects/example-kms/locations/us-central1/keyRings/data/cryptoKeys/redis"
  gcs       = "projects/example-kms/locations/us-central1/keyRings/data/cryptoKeys/storage"
  gke       = "projects/example-kms/locations/us-central1/keyRings/compute/cryptoKeys/gke"
}
```

Values must be full CryptoKey resource IDs, not key ring or CryptoKey version
IDs. Partial key configuration is not supported.
Cloud SQL, Redis, GKE, and the module's regional GCS buckets require keys in
the deployment region. GKE covers control-plane encryption and all node boot
disks, including isolated worker clusters and pools.

In external-key mode, the module creates no KMS key ring or CryptoKey. Do not
change KMS mode or key IDs after deployment. Changing to a different CryptoKey
requires a separate service-specific migration that retains old-key access,
migrates or re-encrypts data where supported, and validates recovery before an
old key is retired.

For a supplied key, the key owner must grant
`roles/cloudkms.cryptoKeyEncrypterDecrypter` before applying. The module does
not change IAM on supplied keys. Grant the role to
`service-<project-number>@gcp-sa-cloud-sql.iam.gserviceaccount.com`,
`service-<project-number>@cloud-redis.iam.gserviceaccount.com`,
`service-<project-number>@gs-project-accounts.iam.gserviceaccount.com`, and,
for GKE, both
`service-<project-number>@container-engine-robot.iam.gserviceaccount.com` and
`service-<project-number>@compute-system.iam.gserviceaccount.com`.

### Rollback

> [!WARNING]
> After applying a version that supports `kms_key_ids` with that input unset or
> set to `null`, Terraform tracks the module-managed key ring, CryptoKey, and
> KMS IAM grants under `module.kms[0]`. Downgrading to a version that predates
> this input can plan to destroy and recreate those resources, putting access
> to encrypted data at risk.

Before pinning the previous version, pause automated applies, back up the
deployment's Terraform state, and run `terraform state list` from the caller's
root configuration in the deployment workspace. If the KMS resources use
`module.kms[0]`, move the module instance back to `module.kms`. For the
`braintrust-data-plane` example, run the following command.

```sh
terraform state mv \
  'module.braintrust-data-plane.module.kms[0]' \
  'module.braintrust-data-plane.module.kms'
```

Use the full module prefix shown by `terraform state list` on both addresses.
Omit the prefix if this is the root module. Skip the move if the KMS address
is already unindexed.

Pin the previous version and run `terraform init`. Review `terraform plan`
and apply only after confirming it preserves the existing key ring, CryptoKey,
and KMS IAM grants.

## Loop Runtime infrastructure

Set `enable_loop_runtime = true` to install isolated workers and persistent TLS
through a Kubernetes Job on the worker cluster. Terraform waits for the Job and for
worker readiness. The Job is created with the `kubernetes.isolated_workers` provider,
which every caller passes to this module (see [Kubernetes provider](ISOLATED_WORKERS.md#kubernetes-provider)).
Pass `loop_runtime` to the
[GKE app module](https://github.com/braintrustdata/terraform-google-braintrust-gke-app#managed-loop-runtime),
or use `loop_runtime_helm_values_yaml` with a
[direct Helm installation](https://github.com/braintrustdata/helm/tree/main/braintrust/examples/gke-loop-runtime).

Installer accounts are created automatically, including for human logins.
Set `loop_runtime_options.installer_service_account_email` only to a dedicated
installer account. Any principal that can run a pod as the installer Kubernetes
service account in a cluster of the project can act as that account, so never use
the Terraform deployment account. See [configuration and lifecycle](ISOLATED_WORKERS.md)
for worker overrides, client-secret references and removal steps.

This interface ships in v4.0.0 and requires GKE app v3 for app-module consumers;
follow the [upgrade order](ISOLATED_WORKERS.md#upgrading-to-v400).

For clusters managed by your own Terraform, call the
[worker bootstrap module](modules/gke-loop-bootstrap) directly to get the same
Helm values without adopting this module's cluster or network resources.

## GKE Cluster Modes

GKE Autopilot is the preferred solution for new Braintrust deployments. GKE Standard is supported when customer requirements prevent Autopilot use.
Autopilot remains the module default.

Standard mode creates separate `services` and `brainstore` node pools. The defaults use the Arm C4A (Axion) machine series. The Brainstore pool uses Local SSD storage for Kubernetes ephemeral storage.

Node auto-upgrade is always enabled, because clusters enrolled in a release channel reject node pools that disable it. Node upgrades and repairs recreate node ephemeral storage, so treat Local SSD contents as a cache that Brainstore rebuilds.

> [!WARNING]
> A deployment must keep its initial `gke_cluster_mode`.
> A mode change replaces the GKE cluster and causes data-plane downtime.
> The replacement cluster requires redeployment of the Braintrust Helm release.

### Configure Standard mode

Set `gke_cluster_mode` to `standard`.

```hcl
gke_cluster_mode = "standard"
```

Adjust the default node pools for the workload and regional quota.

Set `node_locations` for a machine type that is unavailable in one or more zones.
Leave `node_locations` unset to use the cluster node locations.

```hcl
gke_standard_node_pools = {
  services = {
    machine_type         = "c4a-standard-16"
    total_min_node_count = 2
    total_max_node_count = 10
  }
  brainstore = {
    machine_type         = "c4a-standard-48-lssd"
    total_min_node_count = 6
    total_max_node_count = 10
  }
}
```

Set the Helm value `google.mode` to `standard`.

Use `braintrust/workload` in the Helm node selectors. Set its value to `services` or `brainstore`.

Standard node pools use generated GKE names. Every machine type change replaces the pool. Disk type and disk size changes use GKE surge upgrades.

Bundled Local SSD count changes also require replacement. The module uses one replacement procedure for all machine type changes.

The default surge configuration uses `max_surge = 1` and `max_unavailable = 0`. GKE waits for a new node to reach Ready state before it removes an old node.

If GCP cannot create a surge node, the update waits or fails without an intentional capacity reduction.
Each node has a unique `braintrust/node-pool` label and a stable `braintrust/workload` label.

The Terraform map key sets both labels by default. Set `workload` to let multiple pools serve one Helm workload.
Automatic replacement preserves the workload label and needs no Helm selector change.

Add a temporary Brainstore pool before a manual pool replacement when extra capacity is required.

```hcl
brainstore-replacement = {
  workload             = "brainstore"
  machine_type         = "c4a-standard-48-lssd"
  total_min_node_count = 6
  total_max_node_count = 10
}
```

The Helm selector `braintrust/workload: brainstore` schedules Brainstore pods on both pools.
Every pool for the Brainstore workload requires bundled Local SSD or an explicit Local SSD count.
Verify quota, pod readiness, and PDB behavior before deleting the source pool.
The default single writer can restart during replacement without causing an outage.

The per-pool `respect_pdb_on_delete` option defaults to `true`. GKE respects Helm-defined PDBs during pool deletion for up to one hour.

Set `respect_pdb_on_delete = false` only to opt out of deletion protection. This option omits `node_drain_config` for new pools.

The isolated worker pools use `gke_isolated_workers.respect_pdb_on_delete` instead. It defaults to `false` for both pools.
Terraform deletes these pools when isolated workers are turned off, when the deployment is destroyed, or when a change replaces the pool.
A change to `gke_isolated_workers.machine_type` replaces the worker pool.
With `false`, these deletions do not wait for PodDisruptionBudgets. Stop new allocations and drain active sandboxes before any of these changes.
See [Isolated worker infrastructure](ISOLATED_WORKERS.md).

The module leaves custom drain timeouts unset because those values require project enablement from Google.
The basic PDB option still requires verification against the target GKE project.

The Helm GKE Standard example enables independent PDBs for the API and each Brainstore role with `maxUnavailable: 1`.
One writer can stop briefly during eviction. With multiple writers, the budget permits one unavailable replica.
A writer budget of `minAvailable: 1` blocks voluntary eviction when only one writer exists.

For a resource replacement, Terraform creates the new pool before it deletes the old pool.
Initial nodes per zone equal the total minimum divided by the effective zone count, rounded up.
`total_max_node_count` must equal or exceed the initial nodes per zone multiplied by the zone count.
If a pool sets no `node_locations`, the plan uses three zones for this check. GKE uses three zones for a regional cluster that sets no node locations.
With this count, the check runs at plan time, also before the cluster exists.
The default Brainstore minimum creates two nodes in each of three zones.
The module rejects a maximum below the rounded initial capacity.
Later autoscaler minimum changes do not replace the pool.
A zero minimum provides no initial capacity guarantee.
The minimum does not represent current load, and smaller nodes must still fit each pod's resource requests.
Terraform waits for GKE pool creation, but it does not verify application readiness or cache recovery.

### Later machine type changes

Machine type changes replace the node pool. Replacement nodes must fit each pod's resource requests.

GKE respects PDBs for up to one hour. After that period, deletion can interrupt workloads.

A Terraform timeout does not cancel the GKE deletion.

The project needs temporary quota for surge nodes or both pool versions. A resource replacement can interrupt workloads.

The C4A machine series requires Hyperdisk boot disks. The default node-pool configuration uses `hyperdisk-balanced`. Set `disk_type` when a pool uses a machine series that does not support Hyperdisk.

### Arm and x86 nodes

The default node pools use the Arm C4A machine series.

GKE applies a `kubernetes.io/arch=arm64:NoSchedule` taint to Arm nodes by default. The module disables this taint for all Standard node pools.

Braintrust images support Arm and x86. The container runtime selects the correct image after the scheduler assigns a node.

The cluster is dedicated to Braintrust, so the architecture taint adds no workload protection. Braintrust workloads need no architecture tolerations.

Customers select only the node pool machine types. The module does not expose architecture taint behavior as an input.

The x86 C4 series is also supported. C4A is available in fewer regions than C4, so use the C4 equivalents when C4A is unavailable in the deployment region.

```hcl
gke_standard_node_pools = {
  services = {
    machine_type         = "c4-standard-16"
    total_min_node_count = 2
    total_max_node_count = 10
  }
  brainstore = {
    machine_type         = "c4-standard-48-lssd"
    total_min_node_count = 6
    total_max_node_count = 10
  }
}
```

Verify regional availability for the machine types in use, and set `node_locations` when a machine type is missing from a cluster zone.

### Brainstore Local SSD

The `brainstore` pool must use Local SSD. In Standard mode, the module requires either a bundled Local SSD machine type or `local_ssd_count` for machine types that require Local SSD disks to be selected explicitly.

Bundled Local SSD machine types include `lssd` in the name. Examples include `c4a-standard-48-lssd`, `c4-standard-48-lssd`, `c4d-standard-48-lssd`, `c3-standard-44-lssd`, and `c3d-standard-30-lssd`.

Machine types that require Local SSD disks to be selected explicitly, such as N2D, must set a positive `local_ssd_count`:

```hcl
brainstore = {
  machine_type         = "n2d-standard-32"
  disk_type            = "pd-balanced"
  local_ssd_count      = 4
  total_min_node_count = 6
  total_max_node_count = 10
}
```

GKE validates that the selected count is compatible with the machine type and zone.

A single Brainstore writer can have a brief interruption during a node pool replacement.

The replacement deletes the node ephemeral storage. Brainstore treats that storage as a cache and rebuilds its contents.

If replacement capacity allocation fails, Terraform keeps the old pool.

## How to use this module

Choose the example for a new deployment:

| GKE mode | Example |
| --- | --- |
| Autopilot (preferred) | [braintrust-data-plane](examples/braintrust-data-plane) |
| Standard (when Autopilot cannot meet customer requirements) | [braintrust-data-plane-gke-standard](examples/braintrust-data-plane-gke-standard) |

Copy the selected directory into your repository.
Follow its README for setup and deployment.

Both examples use production-sized defaults.
An existing deployment must keep its initial cluster mode.

## Subnet range changes

With `create_vpc = true`, you can only expand `subnet_cidr_range`.
The new range must contain the current range, for example `10.0.0.0/24` to `10.0.0.0/22`.
GCP expands a subnet range in place.
Any other change replaces the subnet, and the replacement fails because the subnet name is fixed.

The module records the subnet range of the first apply in the state.
A plan fails when the new range does not contain that recorded range.
The check does not know about later expansions.
After an expansion, do not set a smaller range, even one that still contains the first range.
The provider compares the new range with the current range of the subnet. A smaller range is a shrink, and the provider plans a replacement of the subnet.
The same applies after an apply that expanded the subnet and then failed. A return to the earlier range plans a replacement.
Do not apply a plan that replaces the subnet.
For an existing deployment, the first apply after the upgrade records the current range.
Do not change `subnet_cidr_range` in that apply.

## GKE maintenance window

`gke_maintenance_window` sets the GKE maintenance window in UTC.

- Without `day`, the window is daily at `start_time`. GKE selects the length of a daily window. This is the default.
- With `day` (1-7, Monday=1), the window is weekly on that day. It starts at `start_time` and lasts four hours.

The weekly window uses a GKE recurring window with a weekly RRULE.
GKE requires a window of at least four hours and 48 hours of availability in each 92-day period.
A four-hour weekly window gives at least 52 hours in 92 days.
GKE reads the day of the week in UTC.
See [Configure maintenance windows](https://docs.cloud.google.com/kubernetes-engine/docs/how-to/maintenance-windows-and-exclusions).

Earlier module versions ignored `day` and always set a daily window.
If your configuration sets `day`, the next apply changes the cluster to a weekly window.
To keep the daily window, remove `day`.

## Cloud SQL machine types

The module supports only Cloud SQL Enterprise Plus.
It selects the disk type from `postgres_machine_type`.
The default remains `db-perf-optimized-N-8`
A change to the database machine type causes downtime.

| Machine type | Disk |
| --- | --- |
| `db-perf-optimized-N-*` | SSD |
| `db-c4a-highmem-*` | Hyperdisk Balanced |
| `db-perf-optimized-C4-*` | Hyperdisk Balanced |

## Teardown and data retention

A `terraform destroy` removes the infrastructure. These settings control what the destroy keeps.

| Input | Default | Effect on a destroy |
| --- | --- | --- |
| `postgres_deletion_protection` | `true` | The destroy fails while the value in the Terraform state is `true`. |
| `postgres_final_backup_retention_days` | `30` | Cloud SQL makes a final backup when it deletes the instance. Cloud SQL keeps the backup for this number of days. `null` disables the final backup. |
| `kms_key_deletion_policy` | `ABANDON` | Terraform removes the KMS key from the state and leaves the key versions unchanged. `DELETE` destroys each key version. `PREVENT` makes the destroy fail. |
| `gcs_bucket_deletion_policy` | `null` | The module sets no policy on the Brainstore, API, and access log buckets. `ABANDON` removes the buckets from the state and leaves them in the project. `DELETE` deletes the buckets. `PREVENT` makes the destroy fail. |
| `gcs_force_destroy` | `false` | The destroy fails for a bucket that holds objects. `true` deletes the objects. |
| `gke_deletion_protection` | `true` | The destroy fails while the value in the Terraform state is `true`. |

Terraform reads these values from the state, not from the configuration.
Before a destroy, apply the configuration with the values that you want.

If the isolated workers are configured, the module also creates a sandbox filesystems bucket.
`gcs_bucket_deletion_policy` and `gcs_force_destroy` also apply to that bucket, with one difference.
If `gcs_bucket_deletion_policy` is `null`, the bucket uses `ABANDON` and stays in the project after each destroy.
The provider-level policy does not apply to it.
To delete the bucket with its objects, set `gcs_bucket_deletion_policy = "DELETE"` and `gcs_force_destroy = true`.
The `data_bucket_deletion_policies` output shows the policy of the bucket. Refer to [ISOLATED_WORKERS.md](ISOLATED_WORKERS.md).

The `google` provider block accepts a `deletion_policy` argument that applies to each resource without its own policy.
The two policy inputs relate to that argument differently:

- If `gcs_bucket_deletion_policy` is `null`, the buckets use the provider-level policy. Without a provider-level policy, the provider deletes the buckets.
- If `gcs_bucket_deletion_policy` has a value, that value replaces the provider-level policy for the buckets.
- `kms_key_deletion_policy` always replaces the provider-level policy for the KMS key. If your provider block sets `deletion_policy = "PREVENT"` and the key must use it, set `kms_key_deletion_policy = "PREVENT"`.

To keep the customer data and remove the other infrastructure, do these steps:

1. Set `gcs_bucket_deletion_policy = "ABANDON"`.
2. Keep `kms_key_deletion_policy = "ABANDON"` and a `postgres_final_backup_retention_days` value.
3. Set the deletion protections to `false`.
4. Run `terraform apply`.
5. Run `terraform destroy`.

The final backup and the buckets use the module KMS key.
Keep the default `ABANDON` policy if you keep a backup or a bucket. Without the key versions, the data is unreadable.
A destroy removes the grants of the Cloud SQL and Cloud Storage service agents on the key.
Before you restore a backup or read a retained bucket, grant `roles/cloudkms.cryptoKeyEncrypterDecrypter` on the key to the applicable service agent again.

Google Cloud does not delete KMS key rings. The key ring stays in the project after each destroy.

The output `data_retention` lists the database instance, the KMS key, the buckets, and these settings.
If you set `kms_key_ids`, the KMS key fields are null and `external_kms_key_ids` lists your keys. The module does not destroy them.
It reads the final backup retention and the deletion policies from the resources. `data_bucket_deletion_policies` shows the policy of each data bucket after an apply.
Record this output before a destroy.

### Upgrade an existing deployment

An existing deployment gets the final backup setting and the `ABANDON` policy for the KMS key on its next apply.
Neither change replaces a resource.

The Cloud SQL documentation states that a change of the final backup setting restarts the instance.
Refer to [Configure final backups](https://docs.cloud.google.com/sql/docs/postgres/backup-recovery/manage-standard-backups#configure-final-backups).
A test with Terraform did not show a restart. The test used an empty PostgreSQL 17 instance of the `ENTERPRISE_PLUS` edition, with zonal and with regional availability.
Cloud SQL completed each change in one second, and PostgreSQL did not stop.

If an interruption of the database is not acceptable, apply this module version in a maintenance window.
To delay the change, set `postgres_final_backup_retention_days = null` until the maintenance window.

> [!WARNING]
> Check `gcs_bucket_deletion_policy` and `gcs_force_destroy` before you apply this version to a deployment with isolated workers.
> Earlier versions always kept the sandbox filesystems bucket and its checkpoints.
> This version applies both inputs to that bucket.
> If `gcs_bucket_deletion_policy` is `DELETE` and `gcs_force_destroy` is `true`, a later destroy deletes the bucket and its checkpoints.
> If `gcs_bucket_deletion_policy` is `DELETE` and `gcs_force_destroy` is `false`, the destroy fails while the bucket holds objects.
> The bucket has no soft-delete retention, so the checkpoints cannot be recovered.
> To keep the bucket, set `gcs_bucket_deletion_policy = "ABANDON"` before the destroy.

If you call the `modules/redis` child module directly, add the new `project_number` input.
The module uses it for the Memorystore service agent. The root module supplies it.

#### Loop runtime license (`enable_loop_runtime = true`)

This applies only to deployments with `enable_loop_runtime = true`. Deployments without the Loop runtime are not affected.

- The Loop installer now requires the license secret. Earlier v4.x versions ran the workers without a license, with no error, if the secret in `loop_runtime_options.brainstore_license_secret_name` did not exist. The default name is `brainstore-license-key`.
- In this version, the installer stops if the secret is missing, or if its latest version is disabled or destroyed. The error names the secret.
- Before you upgrade, make sure that the secret exists and has an enabled version.
- To run the workers without a license, set `loop_runtime_options.brainstore_license_secret_name = ""`.
- Expect one replacement of each Loop worker after the upgrade. The worker revision now includes the license secret version. The worker controller drains and replaces each worker. Active sandboxes on a replaced worker stop.
- Apply the upgrade when an interruption of active sandboxes is acceptable.

## Private registries

If you use a private registry, grant the node service account the permissions required to pull images.
For Artifact Registry, grant `roles/artifactregistry.reader` on each required repository to the account from `gke_node_service_account_email`.

## Development Setup

This section is only relevant if you are a contributor who wants to make changes to this module. All others can skip this section.

1. Clone the repository
2. Install [mise](https://mise.jdx.dev/about.html):

    ```bash
    curl https://mise.run | sh
    echo 'eval "$(mise activate zsh)"' >> "~/.zshrc"
    echo 'eval "$(mise activate zsh --shims)"' >> ~/.zprofile
    exec $SHELL
    ```

3. Run `mise install` to install required tools
4. Run `mise run setup` to install pre-commit hooks

## TODO

- This module will fail the first time it is deployed due to timing issue with the private connection for the VPC. Exploring ways to fix this still without adding a module depends on which causes issues.
- Explore customer support module like AWS module
- Explore using Terraform to enable google services instead of CLI/GUI

## Isolated workers

The optional `gke_isolated_workers` configuration creates a dedicated Standard cluster in the same project and VPC.
It supports either primary cluster mode and uses a separate subnet and the shared deployment KMS key.
Its services and worker pools use separate node identities.
The default worker pool uses Intel C4 nodes with nested virtualization and raw local SSD.

[Isolated worker configuration and acceptance procedure](ISOLATED_WORKERS.md)

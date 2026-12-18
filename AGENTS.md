# Braintrust GCP Data Plane - Terraform Module

This is a Terraform module that provisions GCP infrastructure for the Braintrust hybrid data plane on Google Kubernetes Engine.

## Module Structure

```
├── main.tf, variables.tf, outputs.tf, versions.tf   # Root module - orchestrates submodules
├── modules/
│   ├── database/       # Cloud SQL (PostgreSQL)
│   ├── gke-cluster/    # GKE cluster (Standard or Autopilot)
│   ├── gke-node-pool/  # User-managed node pools for GKE Standard
│   ├── gke-loop-bootstrap/ # Isolated worker installation and persistent TLS
│   ├── gke-iam/        # IAM, Workload Identity, HMAC keys
│   ├── kms/            # Cloud KMS encryption keys
│   ├── redis/          # Memorystore (Redis)
│   ├── storage/        # GCS buckets
│   └── vpc/            # VPC, subnets, private service connections
├── examples/
│   ├── braintrust-data-plane/                # GKE Autopilot example
│   └── braintrust-data-plane-gke-standard/   # GKE Standard example
└── mise.toml                    # Tool versions and tasks (terraform, tflint)
```

### Examples

The `braintrust-data-plane` example explicitly uses Autopilot and contains no Standard node pool configuration.
The `braintrust-data-plane-gke-standard` example explicitly uses Standard with services and Brainstore pools.
Both examples are independent directories that customers can copy.
The validation task verifies both examples against the local module.

Keep Standard pool settings and replacement instructions in the Standard example.
Do not copy Terraform state, `.terraform` directories, or customer values into examples.

### Key architecture concepts

- Define resources in their owning submodules (buckets in `storage`, IAM grants in `gke-iam`); root only wires modules.
- This module creates VPC, GKE, Cloud SQL, Redis, GCS, and IAM resources. With `enable_loop_runtime`, it also owns the isolated Loop worker backend: an installer Kubernetes Job on the worker cluster's services pool deploys Sandbox Service and retains its TLS in Secret Manager. The Job runs as the installer account through Workload Identity, and callers pass the `kubernetes.isolated_workers` provider for it. Worker image and capacity settings belong to that bootstrap so Terraform and direct Helm consumers use the same installation. The primary Braintrust application release and its configuration remain in the separate app module or Helm deployment.
- **`deployment_name`** prefixes all resource names and must be unique per deployment in the same GCP project.
- **Workload Identity** is used to grant GKE pods access to GCP resources. The `gke-iam` module creates GCP service accounts and binds them to Kubernetes service accounts via `roles/iam.workloadIdentityUser`.

## GKE mode recommendation

GKE Autopilot is the preferred solution for new Braintrust deployments.
Standard is supported when customer requirements prevent Autopilot use.
The separate Standard example does not change this preference.
Existing deployments must keep their initial cluster mode.
A mode change replaces the cluster, causes downtime, and requires Helm release redeployment.

Recommend Autopilot first for new deployments.
Present Standard as a supported alternative for customer constraints.
Do not imply that existing Standard customers must switch modes.

## Critical Safety Constraints

### Release Versioning

Choose the module version bump based on changes to the Terraform module and any changes it introduces to Braintrust release compatibility:

- **Major:** Increment the major version for breaking changes in either the module or the associated Braintrust release.
- **Minor:** Increment the minor version for non-breaking changes in either the module or the associated Braintrust release, unless the release contains only documentation changes and backward-compatible bug fixes.
- **Patch:** Increment the patch version when the release contains only documentation changes and backward-compatible bug fixes.

Removing a top-level Terraform module input variable is a breaking change and requires a major version bump.

Use the highest applicable version bump across all changes in the release. Reset the minor and patch versions to zero when incrementing the major version, and reset the patch version to zero when incrementing the minor version.

This module provisions infrastructure; the Helm chart manages Braintrust application versions. Apply this policy to Braintrust release changes when they require a corresponding module release.

### Teardown and data retention

The KMS key defaults to `deletion_policy = "ABANDON"`. Do not change the default to `DELETE`.
The provider `DELETE` path destroys each key version, and the retained buckets and database backups become unreadable.
The Cloud SQL instance makes a final backup on deletion by default.
The Cloud SQL documentation states that a change of the final backup setting restarts the instance. A test with Terraform on an `ENTERPRISE_PLUS` instance showed no restart. Keep the README statement of both facts.
The sandbox filesystems bucket uses `gcs_bucket_deletion_policy` and `gcs_force_destroy`. A `null` policy gives this bucket `ABANDON`, not the provider-level policy. Do not change that default.
The bucket deletion policy defaults to `null`. Do not change the default to a value. A value replaces a `deletion_policy` that the caller sets in the `google` provider block.
Terraform reads `deletion_protection`, `deletion_policy`, and `force_destroy` from the state. An apply must write a new value before a destroy uses it.
Keep the `data_retention` output in step with each resource that holds customer data.

### GKE Cluster Mode

Treat `gke_cluster_mode` as immutable after the initial deployment.
Do not instruct users to switch between Autopilot and Standard modes.
State that a mode change replaces the cluster and causes data-plane downtime.
State that the replacement cluster requires redeployment of the Braintrust Helm release.

### Node Pool Defaults

The Standard node pool defaults use the Arm C4A machine series (`c4a-standard-16` and `c4a-standard-48-lssd`).
The node pool module always sets `node_config.taint_config.architecture_taint_behavior` to `NONE`.
This value disables the `kubernetes.io/arch=arm64:NoSchedule` taint that GKE applies to Arm nodes.
Braintrust images support Arm and x86, and the cluster is dedicated to Braintrust workloads.
Do not expose the architecture taint behavior as a module input.
GKE manages that taint, so it never belongs in the `taints` input.
Recommend the x86 C4 equivalents only when C4A is unavailable in the deployment region.

### Node Pool Updates

Machine type changes replace node pools. Disk type and disk size changes use the GKE node upgrade strategy.
Bundled Local SSD machine type changes replace the node pool.
The GKE update API cannot change the fixed Local SSD count with the machine type.
The default surge configuration uses `max_surge = 1` and `max_unavailable = 0`.
GKE creates a surge node and waits for Ready state before it removes an old node.
If GCP cannot create the surge node, the update waits or fails without an intentional capacity reduction.
Arm and x86 machine changes use create-before-destroy pool replacement.
All Standard node pools use generated names and `create_before_destroy` for resource replacements.
Each node has a unique `braintrust/node-pool` label for pool identity.
Each node also has a stable `braintrust/workload` label for Helm node selectors.
The Terraform pool map key sets both labels by default.
The optional workload value lets multiple pools serve one Helm workload.
Custom labels cannot override either reserved label.
Automatic replacement preserves the workload label without a Helm change.
The per-pool `respect_pdb_on_delete` option defaults to `true`.
When enabled, node pool deletion respects PodDisruptionBudgets for up to one hour.
The module omits `node_drain_config` when the option is false.
The isolated worker pools set `send_pdb_opt_out`, so a false value sends a disabled `node_drain_config`.
The provider keeps the current value of an omitted block, so only the explicit value turns protection off on an existing pool.
`gke_isolated_workers.respect_pdb_on_delete` defaults to `false`, because a worker PDB with `maxUnavailable: 0` blocks the drain for one hour.
Do not set custom drain timeout values. GKE requires project enablement for those values.
Initial capacity derives from the total minimum and effective zones, rounded up per zone.
Ignore later changes to initial_node_count so autoscaler minimum changes do not replace pools.
`create_before_destroy` does not verify application capacity or readiness.
The Helm GKE Standard example enables separate PDBs for the API and each Brainstore role.
Its maxUnavailable value of one permits a brief single-writer interruption and one unavailable replica for replicated roles.
Chart budgets remain optional and disabled by default on every cloud.
GKE PDB protection expires after one hour. A Terraform timeout does not cancel a GKE deletion.
A resource replacement can interrupt workloads.

### Brainstore Local SSD

The `brainstore` node pool in Standard mode must use Local SSD.
Bundled Local SSD machine types select a fixed count automatically,
other machine types require a positive `local_ssd_count`. GKE validates the selected machine type, count, zone, and quota.
Do not add a table of machine types and Local SSD counts.
Changing an explicit Local SSD count replaces the node pool.
The module ignores `node_config[0].ephemeral_storage_local_ssd_config` because GKE populates that block.
Node auto-upgrade is hardcoded to `true`, because clusters enrolled in a release channel reject node pools that disable it.

### Workload Identity Bindings

The `gke-iam` module uses `google_service_account_iam_binding`, which is **authoritative** - it sets the complete list of members for the given role. If members are added manually outside Terraform for the same role, they will be removed on the next apply.

Both the `brainstore` and `braintrust-api` Kubernetes service accounts must be bound to the brainstore GCP service account. The API pod accesses GCS directly for endpoints like `/brainstore/object-data-exists`.

### First-Deploy Timing Issue

The module may fail on the first `terraform apply` due to a timing issue with the VPC private service connection. Re-running `terraform apply` typically resolves it.

## Development

Tool versions are managed via `mise.toml`:

```bash
mise install        # Install terraform, tflint
mise run setup      # Install pre-commit hooks
mise run lint       # terraform fmt + tflint
mise run validate   # terraform init + validate
mise run test       # Run Terraform tests
```

Pre-commit hooks run automatically on commit. Run `mise run lint` to check before committing.

## Managed BYOC v2 bootstrap

`managed-byoc` contains the independent customer bootstrap module.
`managed-byoc/examples/customer` contains its customer root and accepts the Braintrust tfvars file.
The tfvars file includes the exact bootstrap-specific bridge service account.
The data plane root and its examples must not call this module.
The bootstrap module creates access resources, APIs, and storage for later Braintrust operations.
It creates no data plane infrastructure.
The v1 bootstrap scripts are removed. Earlier commits keep them.

# Isolated worker infrastructure

Set `enable_loop_runtime = true` to create Loop's worker infrastructure in the
primary project and VPC, leaving the primary cluster's mode unchanged. This
defaults to false. Existing standalone `gke_isolated_workers` configurations
retain their current behavior while the flag stays false.

Enabling the flag on an existing standalone worker cluster makes its IP endpoint
private and enables the IAM-authenticated DNS endpoint. Kubeconfigs that use the
public IP stop working; plan to use DNS access instead. If worker `node_locations`
is unset, the worker pool also changes to one zone, which can add or remove nodes.
Set `gke_isolated_workers.node_locations` explicitly to retain the existing zones.

Terraform owns networking, IAM, KMS, node pools and the worker bootstrap job.
The job installs the worker Helm release, which owns privileged Pods, `/dev/kvm`,
disk preparation, control API authentication and guest isolation.

## Enable Loop

```hcl
enable_loop_runtime = true
```

This provisions private discovery at `sandbox.<deployment_name>.internal`
(replacing underscores with hyphens in the deployment name), a
worker cluster, its two node pools, and the Loop identity. It reserves
`10.82.0.0/16` for worker ranges and validates overlap with known primary ranges.
The worker pool starts in one cluster zone; its autoscaler maximum remains ten.
Use `gke_isolated_workers` only to override network ranges, sizing or placement.
For example, a different address block needs only:

```hcl
enable_loop_runtime = true
gke_isolated_workers = { network_cidr = "10.96.0.0/16" }
```

The apply installs workers, persists mTLS in Secret Manager and waits for readiness.
Pass `loop_runtime` to the app module or `loop_runtime_helm_values_yaml` after your
existing Helm values. The runtime loads its client bundle through Workload Identity;
private keys never enter Terraform state or Helm values. See the
[Helm guide](https://github.com/braintrustdata/helm/tree/main/braintrust/examples/gke-loop-runtime).

If your platform owns the worker infrastructure, use the
[standalone bootstrap](modules/gke-loop-bootstrap) to install into that existing
cluster and obtain the same Helm output.

`loop_runtime_options` overrides `services_version`, `worker_replicas` and
`worker_helm_values`; defaults are pinned in `modules/gke-loop-bootstrap/VERSIONS.json`.
The runtime tag follows the worker version; keep both compatible with the primary
API, Brainstore, routed AI Gateway and a chart supporting `loopRuntime.sandbox.clientTlsSecret`.
For services upgrades, set `loop_runtime_options.services_version` to the selected
primary chart's `loopRuntime.image.tag`, apply infrastructure, then the app.
This sets the worker and runtime version without requiring a new data-plane
module release. The worker chart has a separate pinned URL and checksum; an image
override does not change that chart. Defaults in `VERSIONS.json` are updated with
data-plane releases, not automatically with every primary chart release.
`brainstore_license_secret_name` defaults to `brainstore-license-key`. Set it to an
empty string to omit the worker telemetry license. If the name is set, the secret and
an enabled latest version must exist. If not, the installer fails before the chart
changes. See [License changes](modules/gke-loop-bootstrap/README.md#license-changes).
The module grants the installer read access to that secret. If you already grant
this access another way, set `loop_runtime_options.grant_license_access = false`.

### Kubernetes provider

The installer is a Kubernetes Job on the worker cluster. This module creates it with
the `kubernetes.isolated_workers` provider. Every caller passes that provider, even
without Loop. It is unused unless `enable_loop_runtime` is true. Configure it from
the `loop_installer_kubernetes` output, which gives the worker cluster DNS endpoint.
That endpoint authenticates a Google access token and needs no cluster certificate.
Use `gke-gcloud-auth-plugin`, which renews the token: an apply can create the worker
cluster and then wait up to 50 minutes for the installer Job, longer than one token lasts.
A fixed `token` from `google_client_config` can expire during the apply and fail it
with `401 Unauthorized`. With `--use_application_default_credentials`, the plugin uses
Application Default Credentials, so run Terraform with the same identity there:

```hcl
provider "kubernetes" {
  alias = "isolated_workers"
  host  = try(module.braintrust-data-plane.loop_installer_kubernetes.host, null)
  exec {
    api_version = "client.authentication.k8s.io/v1beta1"
    command     = "gke-gcloud-auth-plugin"
    args        = ["--use_application_default_credentials"]
  }
}

module "braintrust-data-plane" {
  # ...
  providers = {
    google                      = google
    google-beta                 = google-beta
    kubernetes.isolated_workers = kubernetes.isolated_workers
  }
}
```

In that mode the plugin ignores `--impersonate_service_account`. If Terraform
impersonates a service account, the plugin must use the same account, or Kubernetes
requests run as the base identity. Either configure Application Default Credentials to
impersonate it (`gcloud auth application-default login --impersonate-service-account=<email>`),
or use the plugin's gcloud mode with explicit impersonation:

```hcl
  exec {
    api_version = "client.authentication.k8s.io/v1beta1"
    command     = "gke-gcloud-auth-plugin"
    env         = { CLOUDSDK_AUTH_IMPERSONATE_SERVICE_ACCOUNT = "<email>" }
  }
```

Do not pass a provider for the primary cluster: the Job must run on the worker cluster.

The Job runs in the `braintrust-loop-installer` namespace on the services pool
(`braintrust.io/workload=sandbox-system`), so the services pool must use amd64 nodes.
With Loop, the plan rejects an Arm C4A, T2A, or N4A services pool machine type.
Its Kubernetes service account `loop-installer` uses Workload Identity to run as the
installer account. The module binds it with `roles/iam.workloadIdentityUser` on that
account, which needs `iam.serviceAccounts.setIamPolicy` on it. If another tool makes
this grant, set `loop_runtime_options.grant_installer_workload_identity = false`.
The Job uses the services pool's existing egress: HTTPS through Cloud NAT to download
Helm and the worker chart, Google APIs, and the worker cluster API.

### Retrying a failed install

A failed installer Job blocks ready outputs, and the apply reports the failure.
Fix the reported cause, then rerun the same configuration. A failed Job is
replaced on the next apply. To rerun a successful Job with the same configuration:

```sh
terraform apply -replace=module.braintrust-data-plane.module.gke_loop_bootstrap.terraform_data.execution
```

Use your infrastructure module's address in place of `module.braintrust-data-plane`.
For a standalone `module "loop"` bootstrap, replace `module.loop.terraform_data.execution`.
Only the execution trigger and the Job are replaced; the cluster and TLS are retained.
Read the installer logs with `kubectl logs -n braintrust-loop-installer job/<name>`.

The default subnet is created even when the primary deployment uses an existing
VPC. That VPC still needs the routing, NAT and API access described below. Supply
worker subnet/range overrides for existing network allocations, and explicit
runtime source ranges when the module does not create the primary cluster.

## Standalone worker configuration

```hcl
gke_isolated_workers = {
  network_cidr     = "10.64.0.0/16" # Must not overlap existing or peered ranges.
  authorized_cidrs = ["192.0.2.10/32"] # Replace with operator and CI egress ranges.
  discovery    = { dns_name = "sandbox.example.internal" }
}
```

The defaults create two pools:

| Pool | Default capacity | Node configuration |
| --- | --- | --- |
| `services` | 1 node in 1 zone | `e2-standard-2`, COS, balanced boot disks |
| `isolated-workers` | 1 node, autoscaling to 10 | `c4-standard-4-lssd`, Ubuntu, nested virtualization, raw local SSD |

Intel C3 and C4 machines with bundled local SSD are supported; availability depends
on the region, quota, and GKE version. Both pools use non-Spot nodes, automatic
repair, and automatic upgrades. The services pool needs no nested virtualization
or local SSD. `services_pool` overrides its machine, disk, capacity, and zones;
worker capacity and `node_locations` are configured directly in `gke_isolated_workers`.
Minimums are totals across zones and must be positive for system Pods. Initial
capacity rounds up per zone: two nodes across three zones initially creates three.
The services pool defaults to one zone with both capacity bounds set to one.
To retain the previous two-zone baseline when upgrading, explicitly set
`services_pool.node_locations`, `total_min_node_count = 2`, and `total_max_node_count = 4`.
Changing zones can add or remove nodes.

`respect_pdb_on_delete` controls PodDisruptionBudget protection when GKE deletes
the `services` and `isolated-workers` pools. The default is `false`. Terraform deletes
a pool when isolated workers are turned off, when the deployment is destroyed, or when
a change replaces the pool. A machine type change replaces the pool. Stop new
allocations and drain active sandboxes before any of these changes.
A boot disk type or size change does not replace the pool. GKE recreates the
nodes with the node upgrade strategy, and node recreation destroys sandbox state.
Drain active sandboxes before a boot disk change too.
With `true`, a worker PodDisruptionBudget with `maxUnavailable: 0` blocks the node
drain, and GKE forces the pool deletion only after one hour.
The module sends the value to existing pools as an in-place update.
The Google provider can omit a `false` value from the update request, so GKE can keep
the earlier setting. After the update of an existing pool, check `nodeDrainConfig`
with `gcloud container node-pools describe`. If PDB protection is still on, drain the
workers before Terraform deletes the pool.

Node autoscaling responds to pending Kubernetes Pods, not sandbox occupancy.
The worker Helm release controls the worker replica count; raise its `replicas`
to request more workers, keeping the node-pool maximum high enough to schedule them.

The published Sandbox Service chart uses these placement settings:

| Workload | Node selector | Toleration |
| --- | --- | --- |
| Controller, external-dns | `braintrust.io/workload: sandbox-system` | None |
| Workers | `braintrust.io/workload: sandbox-service` | `braintrust.io/sandbox=true:NoSchedule` |

Require hostname anti-affinity for at most one worker Pod per node and reserve
resources for GKE system Pods. Keep controller credentials on services nodes;
both pools still share the isolated control plane and network rules.
The outputs expose pool names, node identities, selectors, and `worker_tolerations`.

## Address allocation

`network_cidr` reserves one IPv4 /16 block. For `10.64.0.0/16`, Terraform derives:

| Purpose | Range |
| --- | --- |
| Pods | `10.64.0.0/18` |
| Nodes | `10.64.64.0/24` |
| Services | `10.64.68.0/22` |
| Control plane | `10.64.72.0/28` |

`node_cidr`, `pod_cidr`, `service_cidr`, and `control_plane_cidr` override these
allocations. Retain explicit ranges on existing deployments to avoid replacement.
The control plane requires a /28; predictable Pod and Service ranges let Terraform
configure firewalls before cluster creation. Terraform rejects overlap among worker
ranges and known primary ranges; also check peered networks and private service access.
GCP performs its own allocation checks.

With `create_vpc = false`, supply a separate `existing_subnet_self_link` inside
`gke_isolated_workers`. Its node range is read automatically and may sit outside
`network_cidr` if it does not overlap the other ranges. The module validates its
VPC, region, node range, and Private Google Access. The customer owns both supplied
subnets and must plan secondary ranges. With a module-created VPC, Terraform creates
the worker subnet and GKE allocates its configured secondary ranges. Isolation
firewalls and optional DNS apply to either path; omit `discovery` to retain existing DNS.

## IAM

Loop IAM is created only when isolated workers are enabled; its output is otherwise null.
The runtime retains object-write and bucket-read access to both deployment buckets.
Each pool has a separate node service account with standard GKE node roles and no
module-created registry, controller, DNS administration, or service-account
impersonation grants. Worker nodes also receive object access to the dedicated
sandbox filesystem bucket; services nodes receive no checkpoint access, and neither
node identity receives access to the API or Brainstore buckets. Controller
permissions require workload identities and Kubernetes RBAC in the Helm release.
The one worker workload identity that Terraform creates is the installer: the
`braintrust-loop-installer/loop-installer` Kubernetes service account on the worker
cluster, bound to the installer account through Workload Identity. Terraform creates
no other worker workload identity, and no service-account key, HMAC key, or guest
Google credential. Public ECR images require
no Artifact Registry grants.

Both pools and the isolated cluster use the shared deployment KMS key. The KMS
module owns one grant per project-wide GKE and Compute Engine service agent.
Project and organization grants outside this module still apply.

API and Brainstore retain their name-based Workload Identity grants, including API
access to the Brainstore identity. Clusters in a project share an identity pool:
matching namespace and service account names in another cluster receive the same
grants. Separate clusters and node identities do not constrain those grants.
Restrict Kubernetes permissions and credential access in the worker release.
See [Google Workload Identity identifiers](https://docs.cloud.google.com/kubernetes-engine/docs/concepts/workload-identity#kubernetes-resources-iam-policies).

## Networking and guest isolation

Nodes are private. With `enable_loop_runtime`, IP-based control-plane access is
private and the installer uses the IAM-authenticated DNS endpoint without CI egress IPs.
It runs as `loop_runtime_options.installer_service_account_email`, or as a module-created
account with project-wide `roles/container.admin` for chart installation and RBAC.
It never runs as `deploy_service_account_email`. Any principal that can create a pod as
`braintrust-loop-installer/loop-installer` in a cluster of the project can act as the
installer account, so use a dedicated account, never the Terraform deployment account.
A supplied account also needs RBAC `escalate` and `bind` on Roles and ClusterRoles,
because Kubernetes ignores other IAM permissions when the chart creates its RBAC.
GKE IAM cannot restrict Kubernetes permissions to one
cluster. The runtime reads only its client bundle; the installer reads bootstrap
bundles and the optional telemetry license. The Terraform caller creates the
installer Job, its namespace and its Kubernetes service account on the worker cluster,
and binds that service account to the installer account through Workload Identity.
Secret Manager is enabled automatically. ServiceAccount token and client-certificate
authentication to the DNS endpoint remain disabled. See [GKE endpoint access](https://docs.cloud.google.com/kubernetes-engine/docs/how-to/latest/network-isolation#dns-based_endpoint).

The standalone worker interface retains its public IP endpoint with DNS access
disabled. In that mode `authorized_cidrs` is required and restricts access to
explicit operator/CI egress ranges plus isolated node and Pod ranges. Empty,
malformed, noncanonical and default-route ranges are rejected.
`master_global_access` controls cross-region access to the private endpoint.
Infrastructure operations use Google APIs. Only the Loop installer Job uses the
`kubernetes.isolated_workers` provider.

| Priority | Rule |
| --- | --- |
| 800 | Explicit TCP exceptions, runtime discovery, and the Loop Git proxy |
| 900 | Required intra-cluster and control-plane traffic |
| 925 | Deny private/reserved destinations, known primary ranges, and runtime ranges |
| 950 | Outbound TCP 443 to public IPv4 destinations |
| 1000 | Deny remaining ingress and egress |

Rules target stable deployment-specific network tags. Higher-priority customer
policies still apply; verify the effective policy before starting guest workloads.
`ingress_rules` and `egress_rules` accept named TCP exceptions with explicit
source/destination ranges and ports. They have no application exceptions by
default and reject `0.0.0.0/0` or empty port sets; review broad ranges separately.

Public HTTPS supports ECR authentication and image downloads, other registries,
and Google APIs without an IP allowlist or Artifact Registry mirror. It is not
restricted to those services. Public HTTP and direct public DNS on port 53 remain
blocked. Existing Google API DNS resolution is preserved, and the private Google
API VIP remains reachable over HTTPS. Module-created VPCs provide NAT for all
subnets; customer-supplied VPCs must already have NAT and suitable routes, including
[Private Google Access](https://docs.cloud.google.com/vpc/docs/configure-private-google-access).

VPC firewalls alone do not isolate guests: Kubernetes intra-cluster traffic stays
available, and the HTTPS rule cannot distinguish host traffic from forwarded
guest traffic. The worker must block guest access to metadata, unrestricted DNS,
host credentials, and other guests, and enforce guest internet policy. Publicly
addressed private destinations outside supplied primary/runtime ranges need
separate policy. IAM restricts module-created identities but cannot prevent an
attacker from using external credentials on a compromised host.

## Discovery and runtime connectivity

`discovery` creates a private Cloud DNS zone resolvable by both clusters. It derives
`runtime_source_ranges` from the primary node subnet and effective Pod range,
covering SNAT and direct Pod traffic. An explicit set replaces these defaults and
must include every permitted source. With `deploy_gke_cluster = false`, supply
explicit runtime ranges. Customer egress policies and NetworkPolicies must also
allow the connection.

Only worker nodes receive runtime ingress on TCP 9400. The endpoint is
`https://workers.<dns_name>:9400`; external-dns creates its A/TXT records from the
worker headless Service after Helm starts. Terraform creates no worker records.
The zone uses `force_destroy`, so a destroy also deletes the records that external-dns
wrote. After the worker cluster is deleted, external-dns cannot remove them itself.
Discovery also reserves an internal IP in the primary subnet, publishes
`loop-egress.<dns_name>`, and permits worker egress to that IP on TCP 4002 for Loop's
Git proxy. The Loop Helm release binds its internal load balancer to
`gke_isolated_workers.loop_egress.address` and restricts ingress to its `source_ranges`.

External-dns uses the Kubernetes principal directly through Workload Identity
Federation, without a Google service account or annotation. Custom roles retain narrow project-list
and zone-record permissions. Fresh projects use DNS Reader on the project and DNS
Admin on the private discovery zone: records can be read across the project but
written only within that zone. Cloud DNS is enabled automatically.

Deleted, disabled or incomplete custom role pairs fail instead of broadening access;
use `isolated_worker_dns_roles` to select an explicit pair. Terraform manages their
grants, not the legacy role definitions.

With `deploy_service_account_email`, the module also creates a worker firewall
custom role and grants it to that account. This needs custom role administration.
If you already grant firewall permissions to that account another way, set
`manage_isolated_worker_firewall_role = false`.

The default namespace is `braintrust-sandbox`; override `external_dns_namespace`
as needed. Automatic installation uses `external-dns`; standalone workers can
override `external_dns_service_account`.
Keep that name pair exclusive to this deployment because matching identities in
other project clusters receive the same grants. The `discovery` output supplies
the hostname, endpoint, zone, and `external_dns_extra_args` for the worker chart's
Google provider. Annotate the headless Service with the hostname and install the
controller/external-dns RBAC through Helm.

Workers require mTLS with server certificates covering the discovery hostname.
With `enable_loop_runtime`, the installer generates separate client and server
CAs, persists their bundles, and installs worker Kubernetes Secrets. The runtime
loads its client bundle into an in-memory volume on startup. Existing bundles
are reused; inconsistent stored trust roots fail the job rather than silently
rotating them. For standalone worker infrastructure, the caller still owns chart
installation and TLS. See [Cloud DNS zone IAM](https://docs.cloud.google.com/dns/docs/zones/iam-per-resource-zones)
and the [external-dns Google provider](https://github.com/kubernetes-sigs/external-dns/blob/v0.21.0/provider/google/google.go).

## Storage and lifecycle

GKE selects the bundled raw SSD count from the machine shape when the provider
sends an empty raw SSD configuration (count zero). Terraform ignores only the
returned count; machine and capability changes replace the pool. Primary Brainstore
ephemeral storage is independent. See [raw local SSD](https://docs.cloud.google.com/kubernetes-engine/docs/how-to/persistent-volumes/local-ssd-raw).

The worker release must prepare XFS before advertising capacity and preserve data
across Pod restarts. Node replacement destroys local caches and VM state. Stop new
allocations and drain active sandboxes before retiring nodes or removing
infrastructure. Pool creation and PodDisruptionBudgets do not establish that guest
state is safe.

Isolated workers provision a dedicated encrypted, private GCS bucket for filesystem
checkpoints. `gke_isolated_workers.checkpoint_store` exposes its `gs://.../sandbox-filesystems`
URI. Apply infrastructure before enabling filesystem retention in a compatible
Sandbox Service Helm release. The existing local SSD/XFS disks remain the working
storage; recovery restores the last completed filesystem checkpoint, not running
processes or subsequent writes.

`sandbox_checkpoint_retention_days` (default 14) deletes checkpoint objects that
many days after they were uploaded. Shared base-image chunks are kept.
Checkpoints are incremental: a recent checkpoint can still use chunks uploaded by
earlier checkpoints, and those chunks keep their original upload time. When a
required chunk expires, Loop starts a fresh sandbox in the same conversation, and
files saved only in the old sandbox are lost. Set a retention period longer than
saved files need to last.

The rule applies to objects already in the bucket. The first apply, or lowering
the value, deletes checkpoint objects already older than the retention period.

Workers use host networking, so Google credentials come from their worker-node
service account rather than ordinary Kubernetes Workload Identity annotations.
Only that node identity receives `roles/storage.objectUser` on the checkpoint
bucket. Keep guest access to metadata and host credentials blocked by the worker.
See [GKE host-network identity restrictions](https://docs.cloud.google.com/kubernetes-engine/docs/concepts/workload-identity#restrictions_of).

Two mechanisms delete checkpoint objects. Sandbox Service checkpoint GC removes
objects that the sandbox's kept checkpoint no longer references, and never
removes objects that checkpoint still needs. The age-based
`sandbox_checkpoint_retention_days` rule deletes checkpoint objects by upload
time whether or not a checkpoint still needs them, so saved checkpoints can
disappear as described above. A second rule aborts incomplete multipart uploads
after one day. The bucket uses Standard storage and disables versioning and soft
delete, so deleted objects cannot be recovered. The general Brainstore/API
storage lifecycle settings do not apply to it. By default, Terraform abandons
the bucket instead of deleting it when isolated workers are removed or the deployment
is destroyed. If you set `gcs_bucket_deletion_policy`, the bucket uses that policy.
With `DELETE`, the removal of isolated workers also deletes the bucket, and
`gcs_force_destroy = true` lets Terraform delete its objects. Record the
checkpoint URI before removal and retain its encryption key. Before re-enabling
workers with existing checkpoints, import the original bucket into Terraform state
rather than creating a replacement checkpoint store.

Deletion protection defaults to true. The cluster name is
`<deployment_name>-gke-isolated-workers`, with a truncated prefix and six-character
hash when needed for the 40-character limit. Changing it replaces the cluster and
requires redeploying the worker Helm release.

Before any change that replaces the worker cluster, destroy the installer namespace,
which also removes the installer Job, its service account and its Workload Identity
binding. During the replacement the `kubernetes.isolated_workers` provider cannot read
those objects on the old cluster, so Terraform cannot recreate them on the new cluster in
the same apply. The next apply creates them on the new cluster and reruns the installer:

```sh
terraform apply -destroy -target='module.braintrust-data-plane.module.gke_loop_bootstrap[0].kubernetes_namespace_v1.installer'
```

## Removing Loop

Set `loop_runtime_options.worker_replicas = 0`, apply and wait for sandboxes to drain.
Disable the primary runtime and uninstall the drained worker release.
While `enable_loop_runtime` is still true, delete the installer Job, its service account
and its namespace. The `kubernetes.isolated_workers` provider loses its host when Loop
is off, so Terraform must delete these objects first:

```sh
terraform apply -destroy -target='module.braintrust-data-plane.module.gke_loop_bootstrap[0].kubernetes_namespace_v1.installer'
```

Then set `enable_loop_runtime = false` and apply infrastructure. Cluster deletion protection
still applies; retain checkpoint storage and its key for recoverable sandboxes.

## Upgrading to v5.0.0

The Loop installer moves from a Cloud Run job to a Kubernetes Job on the worker
cluster. On the first v5 apply:

- Every caller passes the `kubernetes.isolated_workers` provider, also with Loop off.
  Without it, `terraform init` fails with "Missing required provider configuration".
  See [Kubernetes provider](#kubernetes-provider).
- With Loop on, the apply deletes the Cloud Run installer job. The Terraform identity
  needs `run.jobs.delete` once for that deletion.
- The installer runs again as a Kubernetes Job. It reuses the TLS bundles in Secret
  Manager and upgrades the `sandbox-service` release in place.
- The installer no longer runs as `deploy_service_account_email`. Without
  `loop_runtime_options.installer_service_account_email`, the module creates a dedicated
  installer account and grants it project-wide `roles/container.admin`, which needs
  service account and project IAM administration. A supplied installer account needs
  Kubernetes RBAC `escalate` and `bind` on Roles and ClusterRoles.
- Standalone `modules/gke-loop-bootstrap` callers drop the removed `region` input and
  pass a `kubernetes` provider for the worker cluster.

## Upgrading to v4.0.0

The changed `loop_runtime` output is a breaking interface and requires GKE app v3.
Drain active sandboxes with app v2's `loop_runtime_options.worker_replicas = 0`,
then apply data-plane v4 before app v3. Data-plane v3 retains the previous output
contract and does not include this bootstrap. The first bootstrap creates new
trust roots and replaces worker TLS Secrets, so Loop is unavailable until the app apply.
The existing `sandbox-service` release is upgraded in place; nothing needs uninstalling.
Keep old worker provider blocks through the app's first v3 apply so its removed
blocks can release state without deleting live resources, then remove them.

Replacing the stored CA and bundles outside Terraform does not change its outputs.
Restart the runtime to reload them with
`kubectl rollout restart deployment/braintrust-loop-runtime -n <namespace>`
(adjust the Deployment name if `loopRuntime.name` is customized).

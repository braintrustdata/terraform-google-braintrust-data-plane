# Bootstrap permissions

The JSON files in [data/permissions](data/permissions) define every permission and every IAM management role limit.
Review these files to see the exact access. Terraform only loads them and adds the grant conditions.
The deployer grants have three groups. Each group has a different limit.

| Group | Contents | Limit |
| --- | --- | --- |
| Project-wide | Reads that a name condition cannot match, Kubernetes, Cloud SQL users, service status, and Loop DNS. | No condition. GCP checks these requests on the project, or the API does not support conditions. |
| IAM management | IAM administration for the grants that the data-plane module makes. | Each grant allows only the roles that the module grants. The bootstrap accounts are excluded, except Workload Identity on the Loop installer account. |
| Data plane | GKE, network, private services access, Cloud SQL, Redis, KMS, Storage, secrets, and the worker firewall role. | Name conditions on `deployment_name`, if `enable_name_conditions` is true. |

| Identity | Grants | Definition |
| --- | --- | --- |
| Deployment | The project-wide, IAM management, and data plane grants. | [deployment.json](data/permissions/deployment.json) |
| Deployment | State object access and evidence creation and list access on separate buckets. | [deployment.json](data/permissions/deployment.json) |
| Deployment | Metadata access on selected keys and external key projects. | [deployment-bootstrap.json](data/permissions/deployment-bootstrap.json) |
| Deployment | Read access on exact `license_secrets` references, when supplied. | [deployment-bootstrap.json](data/permissions/deployment-bootstrap.json) |
| Loop installer | The deployer `kubernetes` role permissions with `container.clusters.connect` and `container.clusters.get`, on the project. Read access on exact `license_secrets` references. RBAC `escalate` and `bind` on Roles and ClusterRoles, so that it can create the Sandbox Service chart RBAC. The data plane installer Kubernetes Job runs as this account through Workload Identity. | [loop-installer.json](data/permissions/loop-installer.json) |
| Observer | Cloud health, metrics, and alert metadata. | [observer.json](data/permissions/observer.json) |
| Braintrust engineers | The diagnostics role, only during a PAM grant. | [diagnostics.json](data/permissions/diagnostics.json) |
| Google service agents | Service-specific project roles, Storage key access, and the PAM service agent. | [service-agents.json](data/permissions/service-agents.json) |

The assigned Braintrust bridge can impersonate Deployment.
`group:byoc-support@braintrustdata.com` can impersonate Observer and request diagnostics access.
Workload runtime grants belong to the data-plane module.

## IAM management grants

[deployment-role-limits.json](data/permissions/deployment-role-limits.json) lists the allowed roles.

| Grant | Permission | Allowed roles | Resources |
| --- | --- | --- | --- |
| Project IAM | `resourcemanager.projects.setIamPolicy` | The 4 node roles and the `dns_list` role | The project |
| Bucket IAM | `storage.buckets.setIamPolicy` | `objectAdmin`, `objectUser`, `objectCreator`, `bucketViewer`, `legacyBucketReader` | Buckets of the data plane. Not the state or evidence bucket. |
| Key IAM | `cloudkms.cryptoKeys.setIamPolicy` | `cryptoKeyEncrypterDecrypter` | Keys of the data plane. Not the bootstrap keys. |
| Secret IAM | `secretmanager.secrets.setIamPolicy` | `secretAccessor`, `secretVersionAdder` | Secrets of the data plane |
| Service account IAM | `iam.serviceAccounts.setIamPolicy` | `workloadIdentityUser`, `serviceAccountTokenCreator`, `serviceAccountUser` | All service accounts except the bootstrap accounts |
| Loop installer IAM | `iam.serviceAccounts.setIamPolicy` | `workloadIdentityUser` | The Loop installer account only. The data plane binds the installer Job to it. The bootstrap cannot make this grant, because the workload identity pool exists only after the first GKE cluster. |
| Service accounts | create, delete, update, disable, enable | Not applicable | Create on the project. The other permissions exclude the bootstrap accounts. |
| Service account use | `iam.serviceAccounts.actAs` | Not applicable | All service accounts except the bootstrap accounts |
| Service identity | `serviceusage.services.generateServiceIdentity` | Not applicable | The project |

The deployer cannot create, change, or delete custom roles.
The bootstrap defines the two DNS roles that the deployer grants to the external-dns principal of the isolated workers: `bt_<suffix>_dns_list` and `bt_<suffix>_dns_records`.
[worker-dns.json](data/permissions/worker-dns.json) contains their definitions.
The `bootstrap` output gives their names in `isolated_worker_dns_roles`.
The firewall permissions of the isolated workers are the `firewall` role in [deployment.json](data/permissions/deployment.json), a data plane grant.
A test keeps them equal to the worker firewall role of the network module.

The IAM management grants limit the roles, not the members.
The deployer can grant an allowed role to itself or to another principal.
For example, it can grant itself `objectAdmin` on a data bucket.
The optional guardrails modules stop the use of these grants.

## Data plane grants: name conditions

If `enable_name_conditions` is true, each data plane grant matches only resource names that start with `<deployment_name>-`.
The isolated worker and Loop resources use a short prefix: the first 14 characters of `deployment_name`, a hyphen, and 6 characters of its SHA-256 hash.
The bucket, key, and secret IAM management grants use the same name terms.

If `enable_name_conditions` is false, the data plane grants have no name terms.
The deployer can then manage data planes with any name in the project.
The IAM management role limits and the bootstrap exclusions stay.
Use this setting only in Braintrust test projects.

## Grant boundaries

- Storage and KMS grants exclude direct administration of the bootstrap buckets and their selected keys.
- Evidence permits object creation and list access, without content reads, replacement, or deletion.
- Managed PostgreSQL secret access uses the reserved `-postgres-password` suffix.
- Loop installation runs as a Kubernetes Job on the worker cluster, as the Loop installer account. The bootstrap enables no Cloud Run API, and Deployment has no Cloud Run permissions.
- The Loop installer account has RBAC `bind` and `escalate` on the project. Kubernetes RBAC escalation prevention ignores other IAM permissions, so the installer needs them to create the Sandbox Service chart Roles and ClusterRoles. GKE does not evaluate IAM conditions for Kubernetes API requests, so the grant cannot exclude the primary cluster. The installer can therefore grant any RBAC permission in every cluster of the project. The account has no interactive pod access, token creation, or cluster lifecycle permissions. A pod that runs as the `braintrust-loop-installer/loop-installer` Kubernetes service account in any cluster of the project gets this account.
- Loop TLS secret access uses the Loop secret names. Without name conditions, it uses the reserved `-tls-seed`, `-server-tls`, and `-client-tls` suffixes.
- Loop checkpoint access permits object deletion, without reads or writes, in buckets whose names contain `-sandbox-filesystems-`.
- License references grant metadata and version reads on exact existing secrets in the project. Terraform does not fetch their values.
- Selected-key grants permit metadata and policy reads, without cryptographic use or policy changes.
- External key projects grant only `iam.roles.get` and `resourcemanager.projects.get` for readiness metadata.
- The Loop DNS role is unchanged. It holds zone administration, including `dns.managedZones.setIamPolicy`, without a condition.

Deployment excludes direct token creation, service account keys, HMAC, interactive pod sessions, logs, and general object payload access.
It also excludes API disablement, quota administration, destructive KMS operations, custom role administration, and organization administration.
The deletion of buckets, Cloud SQL instances, and backups stays in the data plane grants for now.

## Diagnostics

The bootstrap creates no diagnostics service account.
It creates the custom role `bt_<suffix>_diag` and a PAM entitlement for `group:byoc-support@braintrustdata.com`.
PAM grants the role directly to the engineer who requests access, for a maximum of 4 hours.
At rest, nobody holds the role.

| Setting | Value |
| --- | --- |
| Role | `bt_<suffix>_diag`, from [diagnostics.json](data/permissions/diagnostics.json), and the predefined viewer roles for networks, logs, metrics, and Redis |
| Approval | `diagnostics_approval = "braintrust"` (default): the requester gives a justification, with no approval step. `"customer"`: one member of `diagnostics_approvers` must approve each request. |
| Notifications | `diagnostics_notification_emails` |
| Revocation | The Braintrust group, and with customer approval also the approvers, can revoke any diagnostics grant. |
| Visibility | The Braintrust group can see the entitlement. It cannot change it. |

The diagnostics role has no Kubernetes Secrets, tokens, or node proxy, and no Cloud SQL export.
It includes `container.pods.exec`. A shell in a pod has the credentials of that pod.

Observer excludes Kubernetes workload configuration, logs, secret values, object payloads, Redis AUTH strings, and database access.

The [design limits](DESIGN.md) describe the live checks that remain incomplete.

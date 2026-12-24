# Bootstrap design limits

The dedicated GCP project is the resource boundary.
Standard managed Deployment can create and bind arbitrary namespaced Kubernetes Roles through project-wide IAM delegation grants. This enables unattended Helm installation and permits self-granted pod sessions, logs, and tokens. Deployment has no direct ClusterRole delegation grant, but retains its documented indirect cluster-admin path through the Loop installer. Customer-managed IAM needs a separately reviewed delegation model.
The bootstrap supports one data plane in the project. The `deployment_name` input names it.
The bootstrap ID and project ID determine resource names. The project number provides an identity check before resource creation.

The customer owns project policy, bootstrap state, and emergency account disablement.
Braintrust owns the bridge identity and later data plane deployment.
The module creates no federation pool, service account keys, application configuration, or audit archive.

Do not manage the project IAM policy with authoritative Terraform resources, for example `google_project_iam_policy`.
An authoritative apply removes the bootstrap grants, the grants of the data-plane module, and active PAM grants.

## Incomplete acceptance

Local mock tests do not establish these properties:

- Effective workload permissions, custom role support, or denied operations.
- The effect of the IAM management role limits and the data plane name conditions on live requests.
- Customer revocation, account restoration, token expiration, or IAM propagation.
- Kubernetes admission policy authorization and workload RBAC.
- Runtime SQL identity preparation, backup creation, or recovery.
- Service-agent activation and effective access to retained encrypted objects.
- Observer response contents and complete health coverage.
- PAM activation, approval, notification, and revocation for diagnostics.
- Effective license access and independent deployment readiness.

Destructive data cleanup requires separate implementation.
Customer issuance and machine execution remain unsupported in the module outputs.

[Permissions](PERMISSIONS.md), [access control](ACCESS.md), and [retention](README.md#procedure-for-the-retention-handoff) describe the implemented controls.

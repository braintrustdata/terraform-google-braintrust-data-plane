# Loop workers on an existing GKE cluster

Call this module from your own Terraform when your platform already provisions
the worker cluster, networking, DNS, checkpoint storage and runtime identity.
It installs Sandbox Service, manages persistent mTLS and returns the complete
Loop Helm configuration. The data-plane module calls this same installer with
`enable_loop_runtime = true`.

```hcl
# The worker cluster. The installer Job runs there. The plugin renews the access token,
# because the apply waits up to 50 minutes for the Job.
provider "kubernetes" {
  alias = "workers"
  host  = module.platform.worker_api_dns_endpoint
  exec {
    api_version = "client.authentication.k8s.io/v1beta1"
    command     = "gke-gcloud-auth-plugin"
    args        = ["--use_application_default_credentials"]
  }
}

module "loop" {
  source    = "github.com/braintrustdata/terraform-google-braintrust-data-plane//modules/gke-loop-bootstrap"
  providers = { kubernetes = kubernetes.workers }

  deployment_name              = var.deployment_name
  endpoint                     = module.platform.worker_api_dns_endpoint
  runtime_service_account      = module.platform.loop_runtime_service_account
  # Optional. A dedicated installer account, never the Terraform deployment account.
  # Null creates an installer account.
  deploy_service_account_email = var.loop_installer_service_account_email
  workers                      = module.platform.workers
}

output "loop_runtime_helm_values_yaml" {
  value = module.loop.helm_values_yaml
}
```

Here `module.platform` represents your existing infrastructure, not another
Braintrust module. `endpoint` is its IAM-authenticated GKE DNS API URL, including
`https://`. `workers` has the same shape as the data-plane `gke_isolated_workers`
output: `checkpoint_store`, `discovery` and `loop_egress`. `discovery` supplies the worker `hostname`, HTTPS `endpoint`, and
`external_dns_extra_args` selecting the project and private zone; the namespace
defaults to `braintrust-sandbox` and the DNS service account is `external-dns`.
`loop_egress` supplies the Git proxy's `address`, `url` and worker `source_ranges`.

Workers need the documented [KVM, storage and network configuration](../../ISOLATED_WORKERS.md).
The supplied runtime identity needs Workload Identity and API/Brainstore bucket
access; the module adds client-bundle access only. The installer account needs
Kubernetes administration, including RBAC `escalate` and `bind` on Roles and
ClusterRoles; omitting that account creates a project Kubernetes administrator
automatically. Despite its name, `deploy_service_account_email` is the installer
account. Use a dedicated account, never the Terraform deployment account: any pod
that runs as `braintrust-loop-installer/loop-installer` in a cluster of the project
can act as the installer account through the Workload Identity grant. The installer runs as a Kubernetes Job in the
`braintrust-loop-installer` namespace, on amd64 nodes labeled
`braintrust.io/workload=sandbox-system`, with outbound HTTPS and Google API access.
Its Kubernetes service account `loop-installer` runs as the installer account through
Workload Identity. The module grants `roles/iam.workloadIdentityUser` on the installer
account for that, unless `options.grant_installer_workload_identity` is false.

After apply, pass `loop_runtime_helm_values_yaml` after your existing Helm values,
or pass `module.loop.loop_runtime` to the GKE app module. Existing placement,
Cloud SQL Proxy and organization settings remain in your primary Helm values.
Use `options` for worker image, capacity and Helm overrides, as described in the
[Loop configuration guide](../../ISOLATED_WORKERS.md#enable-loop).

A failed Job fails the apply and blocks ready outputs. After fixing the cause,
apply again, or rerun the same configuration with
`terraform apply -replace=module.loop.terraform_data.execution`; the worker
cluster and TLS remain in place. See [retrying a failed install](../../ISOLATED_WORKERS.md#retrying-a-failed-install).

## License changes

The installer reads the latest version of `options.brainstore_license_secret_name`
from Secret Manager. It writes the value to the Kubernetes Secret `sandbox-telemetry`.
Workers read the value as an environment variable when they start. Thus a running
worker keeps its old license until a new worker replaces it.

The installer adds the resolved version name to the worker pod template revision,
for example `projects/123/secrets/brainstore-license-key/versions/7`. The version
name is not secret. The license value and hashes of the value never go into Helm values.
A different secret or a different latest version changes the pod template.

The worker StatefulSet uses the `OnDelete` update strategy. The Sandbox Service worker
controller replaces each worker whose pod template changed. It uses the same drain
and disruption rules as a TLS rotation. The installer waits until all workers use
the new template.

- Sandboxes that run on a replaced worker are interrupted.
- The first installer run after an upgrade to this module version replaces each
  licensed worker one time, because the revision now includes the license version.
  Deployments without a license secret keep the same revision.
- Terraform sees only the secret name. A new version in the same secret takes effect
  at the next installer run. To start a run, apply a configuration change, or run
  `terraform apply -replace=module.loop.terraform_data.execution`.

If the license secret name is set, the secret and an enabled latest version must exist.
If the secret is missing, or its latest version is disabled or destroyed, the installer
fails with an error that names the secret. The chart does not change. Add an enabled
version, or set the name to an empty string to run workers without a license.

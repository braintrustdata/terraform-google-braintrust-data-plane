# GCP BYOC v2 customer bootstrap

This root prepares a dedicated GCP project for Braintrust-managed BYOC v2.
Braintrust supplies the customer tfvars file and deploys the data plane after bootstrap.
The repository root and other examples remain separate data plane entry points.

## Requirements

- The project must belong to a Google Cloud organization. Braintrust does not support projects outside an organization.
- The tfvars file must contain the numeric ID of that organization in `organization_id`.
- Billing must be enabled on the project before applying the bootstrap.
- Use customer-controlled administrator credentials for the declared IAM, API, storage, KMS, and PAM resources. A gcloud CLI login does not by itself select Terraform's Application Default Credentials.

Before `terraform init`, verify that your chosen credential source can refresh its credentials.
For the ADC setup below, run `gcloud auth application-default print-access-token >/dev/null`.
If reauthentication is required, run `gcloud auth application-default login`, then repeat the check.
An account marked `ACTIVE` by `gcloud auth list` only identifies the selected CLI account; it does not prove that its session or the separate ADC session can refresh.
If your Terraform wrapper uses a short-lived token from `gcloud auth print-access-token --account=ACCOUNT` instead, verify that exact account and stop the wrapper if refresh fails or returns an empty token.
Keep tokens out of command output and files, and do not silently fall back to another credential source.

## Setup

1. Obtain the repository revision and customer tfvars file from Braintrust.
2. Place the file at `managed-byoc/examples/customer/customer.tfvars` in that checkout.
3. Review the project ID, project number, organization ID, and Braintrust bridge identity.
4. Authenticate with customer-controlled Application Default Credentials.
5. For remote bootstrap state, copy `backend.tf.example` to `backend.tf`.
6. If you use that backend, set its existing bucket and prefix. Create the bucket separately first if your organization has no suitable backend; see [Bootstrap state backend](#bootstrap-state-backend).
7. From the repository root, initialize Terraform and create a plan.

```bash
terraform -chdir=managed-byoc/examples/customer init
terraform -chdir=managed-byoc/examples/customer plan -var-file=customer.tfvars -out=bootstrap.tfplan
```

8. Review the plan.
9. Apply the reviewed plan.

```bash
terraform -chdir=managed-byoc/examples/customer apply bootstrap.tfplan
```

10. Export the outputs for Braintrust.

```bash
terraform -chdir=managed-byoc/examples/customer output -json bootstrap
terraform -chdir=managed-byoc/examples/customer output -json quota_preferences
```

## Configuration

The [example tfvars](customer.tfvars.example) shows the format.
The [module inputs](../../variables.tf) define all options and defaults.
The file contains resource references, not credentials or license values.
The bridge identity controls Braintrust impersonation access and has no default.

Bootstrap state uses local storage unless you configure a backend.
A remote backend requires an existing customer bucket.
The bucket that this module creates stores later data plane state, not this bootstrap state.

## Bootstrap state backend

There are three separate Terraform roots when you provision a new backend:

| Root | What it manages | Where its state lives |
| --- | --- | --- |
| Optional backend setup | The bootstrap backend bucket | Local state, or a separately managed organizational backend |
| This customer bootstrap | Access identities, APIs, state/evidence buckets and keys | Your existing backend, or local state if no backend is configured |
| Later data plane deployment | GKE and other data plane resources | The state bucket created by this bootstrap |

The bootstrap cannot use a bucket it has yet to create as its own initial backend.
You can use an existing organizational Terraform backend instead of creating another bucket.
If you need a new bucket, create a separate directory outside this example and manage it with a separate Terraform root. For example:

```hcl
terraform {
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "= 8.4.0"
    }
  }
}

variable "project_id" {
  type = string
}
variable "bucket_name" {
  type = string
}
variable "location" {
  type = string
}

provider "google" {
  project = var.project_id
}

resource "google_storage_bucket" "bootstrap_state" {
  project                     = var.project_id
  name                        = var.bucket_name
  location                    = var.location
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = false
  deletion_policy             = "ABANDON"

  versioning {
    enabled = true
  }

  lifecycle {
    prevent_destroy = true
  }
}
```

Use a globally unique bucket name, the reviewed project, and a location permitted by your organization.
Run `terraform init`, then plan and review this separate root before applying it.
Verify the actual bucket's project, location, uniform access, public access prevention, and versioning.
Then return here, configure `backend.tf` with that bucket and a unique bootstrap prefix, and initialize the customer bootstrap.
If Braintrust supplies a generated package with `backend.tf`, create the exact reviewed bucket rather than editing that package's backend coordinates.

This example uses Google-managed encryption. Apply your organization's requirements for encryption, access, recovery, and state backup.
The backend setup root uses local state unless you give it an independent backend. Protect that state, its backups and saved plans; keep them out of source control and preserve a private backup.
Do not put the backend setup root's state in the bucket it manages.
Keep the bucket and its setup state through bootstrap upgrades and teardown. The data plane deployment identity does not need access to this bootstrap backend.
`prevent_destroy` protects Terraform operations while that configuration is present; it does not prevent direct cloud deletion. `ABANDON` retains the bucket when Terraform relinquishes it.

## License preparation

The customer creates the Brainstore license secret separately; this module manages read access and does not store the license value.
For `license_secrets`, create each exact secret before bootstrap apply so Terraform can grant access to it.
For `license_secret_prefix`, the bootstrap grants conditional access before any matching secret exists. You can add secrets later without reapplying the bootstrap.
Before deploying the data plane, create its selected secret and an enabled version containing the license for the Braintrust application organization.
The application organization is separate from the cloud project and any deployment-management customer record.

Deliver the value through your approved secret workflow directly to Secret Manager. Keep license values out of tfvars, Terraform-managed secret versions, state, saved plans, logs, and handoff files.
Supply only the secret reference to Braintrust. See [License secrets](../../README.md#license-secrets) for prefix boundaries and grants.

## Limits

Live permission and lifecycle acceptance remain incomplete.
The output reports `issuable = false` and unsupported machine execution. Diagnostics access uses PAM.
A successful apply does not establish deployment readiness or quota approval.

See the [module guide](../../README.md) for resources, permissions, and removal requirements.

#----------------------------------------------------------------------------------------------
# Braintrust service account
#----------------------------------------------------------------------------------------------
resource "google_service_account" "braintrust" {
  account_id   = "${var.deployment_name}-braintrust"
  display_name = "${var.deployment_name}-braintrust"
  description  = "Service account for Braintrust for GCP GKE workload identity."
}

# Data plane versions before 2.0.0 require HMAC keys for API GCS access. 2.0.0+ can use native auth.
resource "google_storage_hmac_key" "braintrust" {
  count = var.braintrust_hmac_key_enabled ? 1 : 0

  service_account_email = google_service_account.braintrust.email
}

resource "google_service_account_iam_binding" "braintrust_workload_identity" {
  service_account_id = google_service_account.braintrust.id
  role               = "roles/iam.workloadIdentityUser"

  members = [
    "serviceAccount:${var.workload_identity_pool}[${var.braintrust_kube_namespace}/${var.braintrust_kube_svc_account}]"
  ]
}

resource "google_service_account_iam_member" "braintrust_token_creator" {
  service_account_id = google_service_account.braintrust.id
  role               = "roles/iam.serviceAccountTokenCreator"
  member             = "serviceAccount:${google_service_account.braintrust.email}"
}

#----------------------------------------------------------------------------------------------
# Brainstore service account
#----------------------------------------------------------------------------------------------
resource "google_service_account" "brainstore" {
  account_id   = "${var.deployment_name}-brainstore"
  display_name = "${var.deployment_name}-brainstore"
  description  = "Service account for Brainstore for GCP GKE workload identity."
}

resource "google_service_account_iam_binding" "brainstore_workload_identity" {
  service_account_id = google_service_account.brainstore.id
  role               = "roles/iam.workloadIdentityUser"

  members = [
    "serviceAccount:${var.workload_identity_pool}[${var.braintrust_kube_namespace}/${var.brainstore_kube_svc_account}]", # brainstore pods
    "serviceAccount:${var.workload_identity_pool}[${var.braintrust_kube_namespace}/${var.braintrust_kube_svc_account}]", # API pod(s)
  ]
}

resource "google_service_account_iam_member" "brainstore_impersonation_target" {
  for_each = toset(var.brainstore_impersonation_targets)

  service_account_id = each.value
  role               = "roles/iam.serviceAccountTokenCreator"
  member             = "serviceAccount:${google_service_account.brainstore.email}"
}

#----------------------------------------------------------------------------------------------
# Loop runtime service account
#----------------------------------------------------------------------------------------------
resource "google_service_account" "loop_runtime" {
  count        = var.loop_runtime_enabled ? 1 : 0
  account_id   = "${var.deployment_name}-loop"
  display_name = "${var.deployment_name}-loop-runtime"
  description  = "Service account for the Braintrust Loop runtime."
}

resource "google_service_account_iam_binding" "loop_runtime_workload_identity" {
  count              = var.loop_runtime_enabled ? 1 : 0
  service_account_id = google_service_account.loop_runtime[0].id
  role               = "roles/iam.workloadIdentityUser"
  members = [
    "serviceAccount:${var.workload_identity_pool}[${var.braintrust_kube_namespace}/${var.loop_runtime_kube_svc_account}]"
  ]
}

#----------------------------------------------------------------------------------------------
# Deployment bucket access
#
# The API, Brainstore, and Loop runtime accounts each receive object admin and bucket
# read access on both deployment buckets. Keys are "<account>/<bucket>/<role>" and must
# stay stable: moved_state.tf maps the previous per-grant resources onto them.
#----------------------------------------------------------------------------------------------
locals {
  bucket_access_accounts = merge(
    {
      braintrust = google_service_account.braintrust.email
      brainstore = google_service_account.brainstore.email
    },
    { for sa in google_service_account.loop_runtime : "loop_runtime" => sa.email },
  )

  bucket_access_buckets = {
    api        = var.braintrust_api_bucket_id
    brainstore = var.brainstore_gcs_bucket_id
  }

  bucket_access_roles = {
    object_admin = "roles/storage.objectAdmin"
    reader       = "roles/storage.legacyBucketReader"
  }

  bucket_access_grants = {
    for grant in setproduct(keys(local.bucket_access_accounts), keys(local.bucket_access_buckets), keys(local.bucket_access_roles)) :
    "${grant[0]}/${grant[1]}/${grant[2]}" => {
      bucket = local.bucket_access_buckets[grant[1]]
      role   = local.bucket_access_roles[grant[2]]
      member = "serviceAccount:${local.bucket_access_accounts[grant[0]]}"
    }
  }
}

resource "google_storage_bucket_iam_member" "bucket_access" {
  for_each = local.bucket_access_grants

  bucket = each.value.bucket
  role   = each.value.role
  member = each.value.member
}

resource "google_storage_bucket_iam_member" "sandbox_filesystems_worker" {
  count = var.sandbox_filesystems_enabled ? 1 : 0

  bucket = var.sandbox_filesystems_bucket_id
  role   = "roles/storage.objectUser"
  member = "serviceAccount:${var.sandbox_worker_service_account}"
}

#----------------------------------------------------------------------------------------------
# Common
#----------------------------------------------------------------------------------------------

locals {
  default_origins = [
    "https://braintrust.dev",
    "https://*.braintrust.dev",
    "https://*.preview.braintrust.dev"
  ]

  all_origins = concat(local.default_origins, var.gcs_additional_allowed_origins)

  common_labels = merge(var.custom_labels, {
    braintrustdeploymentname = var.deployment_name
  })

  create_access_log_bucket = (
    var.gcs_brainstore_logging_config == null ? false : var.gcs_brainstore_logging_config.log_bucket == null
    ) || (
    var.gcs_api_logging_config == null ? false : var.gcs_api_logging_config.log_bucket == null
  )
}

data "google_project" "current" {}

data "google_client_config" "current" {}

data "google_storage_project_service_account" "gcs" {
  project = data.google_project.current.project_id
}

resource "random_id" "gcs_suffix" {
  byte_length = 4
}

resource "google_storage_bucket" "sandbox_filesystems" {
  count = var.sandbox_filesystems_enabled ? 1 : 0

  name                        = "${substr(var.deployment_name, 0, 34)}-sandbox-filesystems-${random_id.gcs_suffix.hex}"
  location                    = data.google_client_config.current.region
  storage_class               = "STANDARD"
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = var.gcs_force_destroy
  # The shared bucket inputs apply, but a null policy keeps the bucket. The
  # bucket holds sandbox checkpoints, and earlier versions always kept it.
  deletion_policy = coalesce(var.gcs_bucket_deletion_policy, "ABANDON")
  labels          = local.common_labels

  versioning {
    enabled = false
  }

  soft_delete_policy {
    retention_duration_seconds = 0
  }

  lifecycle_rule {
    condition {
      age            = var.sandbox_checkpoint_retention_days
      matches_prefix = ["sandbox-filesystems/sandbox-checkpoints-v1/"]
    }
    action {
      type = "Delete"
    }
  }

  lifecycle_rule {
    condition {
      age = 1
    }
    action {
      type = "AbortIncompleteMultipartUpload"
    }
  }

  dynamic "encryption" {
    for_each = var.gcs_kms_cmek_id != null ? ["encryption"] : []

    content {
      default_kms_key_name = var.gcs_kms_cmek_id
    }
  }

  depends_on = [google_kms_crypto_key_iam_member.gcp_project_gcs_cmek]
}

#----------------------------------------------------------------------------------------------
# Google cloud storage (GCS) bucket - access logs
#----------------------------------------------------------------------------------------------
resource "google_storage_bucket" "access_logs" {
  count = local.create_access_log_bucket ? 1 : 0

  name                        = "${var.deployment_name}-access-logs-${random_id.gcs_suffix.hex}"
  location                    = data.google_client_config.current.region
  storage_class               = var.gcs_storage_class
  uniform_bucket_level_access = true
  force_destroy               = var.gcs_force_destroy
  deletion_policy             = var.gcs_bucket_deletion_policy
  public_access_prevention    = "enforced"

  versioning {
    enabled = var.gcs_versioning_enabled
  }

  soft_delete_policy {
    retention_duration_seconds = var.gcs_soft_delete_retention_days * 86400
  }

  # Delete access logs after the configured retention period. Null retains them forever.
  dynamic "lifecycle_rule" {
    for_each = var.gcs_access_log_retention_days == null ? [] : [var.gcs_access_log_retention_days]

    content {
      condition {
        age = lifecycle_rule.value
      }
      action {
        type = "Delete"
      }
    }
  }

  # Permanently remove deleted (noncurrent) access log versions.
  lifecycle_rule {
    condition {
      days_since_noncurrent_time = var.gcs_bucket_retention_days
    }
    action {
      type = "Delete"
    }
  }

  dynamic "encryption" {
    for_each = var.gcs_kms_cmek_id != null ? ["encryption"] : []

    content {
      default_kms_key_name = var.gcs_kms_cmek_id
    }
  }

  labels = local.common_labels

  lifecycle {
    ignore_changes = [
      name,
    ]
  }

  depends_on = [
    google_kms_crypto_key_iam_member.gcp_project_gcs_cmek
  ]
}

resource "google_storage_bucket_iam_member" "access_log_writer" {
  count = local.create_access_log_bucket ? 1 : 0

  bucket = google_storage_bucket.access_logs[0].name
  role   = "roles/storage.objectCreator"
  member = "group:cloud-storage-analytics@google.com"
}

#----------------------------------------------------------------------------------------------
# Google cloud storage (GCS) bucket - Brainstore
#----------------------------------------------------------------------------------------------
resource "google_storage_bucket" "brainstore" {
  name                        = "${var.deployment_name}-brainstore-${random_id.gcs_suffix.hex}"
  location                    = data.google_client_config.current.region
  storage_class               = var.gcs_storage_class
  uniform_bucket_level_access = var.gcs_uniform_bucket_level_access
  force_destroy               = var.gcs_force_destroy
  deletion_policy             = var.gcs_bucket_deletion_policy
  public_access_prevention    = "enforced"

  versioning {
    enabled = var.gcs_versioning_enabled
  }

  soft_delete_policy {
    retention_duration_seconds = var.gcs_soft_delete_retention_days * 86400
  }

  lifecycle_rule {
    condition {
      days_since_noncurrent_time = var.gcs_bucket_retention_days
    }
    action {
      type = "Delete"
    }
  }

  dynamic "lifecycle_rule" {
    for_each = var.custom_gcs_brainstore_lifecycle_rules
    content {
      action {
        type          = lifecycle_rule.value.action.type
        storage_class = lifecycle_rule.value.action.storage_class
      }
      condition {
        age                        = lifecycle_rule.value.condition.age
        days_since_noncurrent_time = lifecycle_rule.value.condition.days_since_noncurrent_time
        matches_prefix             = lifecycle_rule.value.condition.matches_prefix
        matches_suffix             = lifecycle_rule.value.condition.matches_suffix
        with_state                 = lifecycle_rule.value.condition.with_state
      }
    }
  }

  lifecycle_rule {
    condition {
      age = 1
    }
    action {
      type = "AbortIncompleteMultipartUpload"
    }
  }

  # Lifecycle rule to clean up delete ops from Brainstore index and wal prefixes
  # !IMPORTANT!: do not change this path
  lifecycle_rule {
    condition {
      age            = var.gcs_bucket_retention_days
      matches_prefix = ["brainstore/index/delete_ops/", "brainstore/wal/delete_ops/"]
    }
    action {
      type = "Delete"
    }
  }

  dynamic "encryption" {
    for_each = var.gcs_kms_cmek_id != null ? ["encryption"] : []

    content {
      default_kms_key_name = var.gcs_kms_cmek_id
    }
  }

  dynamic "logging" {
    for_each = var.gcs_brainstore_logging_config == null ? [] : [{
      log_bucket = var.gcs_brainstore_logging_config.log_bucket == null ? (
        google_storage_bucket.access_logs[0].name
      ) : var.gcs_brainstore_logging_config.log_bucket
      log_object_prefix = var.gcs_brainstore_logging_config.log_bucket == null ? (
        "brainstore"
      ) : var.gcs_brainstore_logging_config.log_object_prefix
    }]

    content {
      log_bucket        = logging.value.log_bucket
      log_object_prefix = logging.value.log_object_prefix
    }
  }

  labels = local.common_labels

  lifecycle {
    ignore_changes = [
      name,
    ]
  }

  depends_on = [
    google_kms_crypto_key_iam_member.gcp_project_gcs_cmek,
    google_storage_bucket_iam_member.access_log_writer,
  ]
}

#----------------------------------------------------------------------------------------------
# Google cloud storage (GCS) bucket - api (combines code-bundle and brainstore-cache)
#----------------------------------------------------------------------------------------------
resource "google_storage_bucket" "api" {
  name                        = "${var.deployment_name}-api-${random_id.gcs_suffix.hex}"
  location                    = data.google_client_config.current.region
  storage_class               = var.gcs_storage_class
  uniform_bucket_level_access = var.gcs_uniform_bucket_level_access
  force_destroy               = var.gcs_force_destroy
  deletion_policy             = var.gcs_bucket_deletion_policy
  public_access_prevention    = "enforced"

  versioning {
    enabled = var.gcs_versioning_enabled
  }

  soft_delete_policy {
    retention_duration_seconds = var.gcs_soft_delete_retention_days * 86400
  }

  dynamic "lifecycle_rule" {
    for_each = var.custom_gcs_api_lifecycle_rules
    content {
      action {
        type          = lifecycle_rule.value.action.type
        storage_class = lifecycle_rule.value.action.storage_class
      }
      condition {
        age                        = lifecycle_rule.value.condition.age
        days_since_noncurrent_time = lifecycle_rule.value.condition.days_since_noncurrent_time
        matches_prefix             = lifecycle_rule.value.condition.matches_prefix
        matches_suffix             = lifecycle_rule.value.condition.matches_suffix
        with_state                 = lifecycle_rule.value.condition.with_state
      }
    }
  }

  # Lifecycle rule for code-bundle path (API layer writes here)
  lifecycle_rule {
    condition {
      days_since_noncurrent_time = var.gcs_bucket_retention_days
      matches_prefix             = ["code-bundle/"]
    }
    action {
      type = "Delete"
    }
  }

  # Lifecycle rule for response path (API layer writes here)
  lifecycle_rule {
    condition {
      age            = 1
      matches_prefix = ["response/"]
    }
    action {
      type = "Delete"
    }
  }

  # Lifecycle rule for brainstore-cache path (Brainstore writes here, ephemeral cache)
  lifecycle_rule {
    condition {
      age            = 1
      matches_prefix = ["brainstore-cache/"]
    }
    action {
      type = "Delete"
    }
  }

  # Lifecycle rule for incomplete multipart uploads
  lifecycle_rule {
    condition {
      age = 1
    }
    action {
      type = "AbortIncompleteMultipartUpload"
    }
  }

  # Unified CORS configuration (union of both buckets)
  cors {
    origin          = local.all_origins
    method          = ["PUT", "GET", "HEAD"]
    response_header = ["*"]
    max_age_seconds = 3600
  }

  dynamic "encryption" {
    for_each = var.gcs_kms_cmek_id != null ? ["encryption"] : []

    content {
      default_kms_key_name = var.gcs_kms_cmek_id
    }
  }

  dynamic "logging" {
    for_each = var.gcs_api_logging_config == null ? [] : [{
      log_bucket = var.gcs_api_logging_config.log_bucket == null ? (
        google_storage_bucket.access_logs[0].name
      ) : var.gcs_api_logging_config.log_bucket
      log_object_prefix = var.gcs_api_logging_config.log_bucket == null ? (
        "api"
      ) : var.gcs_api_logging_config.log_object_prefix
    }]

    content {
      log_bucket        = logging.value.log_bucket
      log_object_prefix = logging.value.log_object_prefix
    }
  }

  labels = local.common_labels

  lifecycle {
    ignore_changes = [
      name,
    ]
  }

  depends_on = [
    google_kms_crypto_key_iam_member.gcp_project_gcs_cmek,
    google_storage_bucket_iam_member.access_log_writer,
  ]
}

resource "google_kms_crypto_key_iam_member" "gcp_project_gcs_cmek" {
  count         = var.manage_gcs_kms_cmek_iam ? 1 : 0
  crypto_key_id = var.gcs_kms_cmek_id
  role          = "roles/cloudkms.cryptoKeyEncrypterDecrypter"
  member        = "serviceAccount:${data.google_storage_project_service_account.gcs.email_address}"
}

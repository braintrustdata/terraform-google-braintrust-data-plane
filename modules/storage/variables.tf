#----------------------------------------------------------------------------------------------
# Common
#----------------------------------------------------------------------------------------------
variable "deployment_name" {
  description = "Name of the deployment. Used to prefix resource names."
  type        = string
}

variable "custom_labels" {
  type        = map(string)
  description = "Optional labels to apply to all resources that support labels."
  default     = {}
}

#----------------------------------------------------------------------------------------------
# GCS
#----------------------------------------------------------------------------------------------
variable "gcs_storage_class" {
  type        = string
  description = "Storage class of Braintrust GCS buckets."
  default     = "STANDARD"
}

variable "sandbox_filesystems_enabled" {
  type        = bool
  description = "Create checkpoint storage when isolated sandbox workers are enabled."
  default     = false
}

variable "sandbox_checkpoint_retention_days" {
  type        = number
  description = "Days before Sandbox Service checkpoint objects expire. Shared base-image chunks are retained."
  default     = 14

  validation {
    condition     = var.sandbox_checkpoint_retention_days >= 1 && floor(var.sandbox_checkpoint_retention_days) == var.sandbox_checkpoint_retention_days
    error_message = "`sandbox_checkpoint_retention_days` must be a positive integer."
  }
}

variable "gcs_uniform_bucket_level_access" {
  type        = bool
  description = "Boolean to enable uniform bucket level access on Braintrust GCS buckets."
  default     = true
}

variable "gcs_force_destroy" {
  type        = bool
  description = "Boolean indicating whether to allow force destroying the Braintrust GCS buckets. GCS buckets can be destroyed if it is not empty when `true`."
  default     = false
}

variable "gcs_bucket_deletion_policy" {
  type        = string
  description = "What Terraform does with the Brainstore, API, and access log buckets when they are destroyed. DELETE deletes each bucket. ABANDON removes each bucket from the Terraform state and leaves the bucket and its objects in the project. PREVENT makes the destroy fail. The default null sets no policy on these buckets, so a deletion_policy in the google provider block applies. Without a provider-level policy, the provider deletes each bucket. The sandbox filesystems bucket also uses a value that you set, but null keeps that bucket (ABANDON)."
  default     = null
  nullable    = true

  validation {
    condition     = var.gcs_bucket_deletion_policy == null || contains(["ABANDON", "DELETE", "PREVENT"], coalesce(var.gcs_bucket_deletion_policy, "DELETE"))
    error_message = "The bucket deletion policy must be null, ABANDON, DELETE, or PREVENT."
  }
}

variable "gcs_versioning_enabled" {
  type        = bool
  description = "Boolean to enable versioning on Braintrust GCS buckets."
  default     = true
}

variable "gcs_bucket_retention_days" {
  type        = number
  description = "Number of days to retain objects in the Brainstore GCS buckets."
  default     = 7
}

variable "gcs_additional_allowed_origins" {
  type        = list(string)
  description = "Additional allowed origins for the Braintrust GCS buckets."
  default     = []
}

variable "gcs_brainstore_logging_config" {
  description = "Optional Brainstore access log configuration. Omit log_bucket to create a dedicated bucket."
  type = object({
    log_bucket        = optional(string)
    log_object_prefix = optional(string)
  })
  default = null

  validation {
    condition = var.gcs_brainstore_logging_config == null ? true : (
      var.gcs_brainstore_logging_config.log_bucket == null ? true : trimspace(var.gcs_brainstore_logging_config.log_bucket) != ""
    )
    error_message = "`gcs_brainstore_logging_config.log_bucket` must be null or a non-empty bucket name."
  }
}

variable "gcs_api_logging_config" {
  description = "Optional API access log configuration. Omit log_bucket to use the dedicated bucket."
  type = object({
    log_bucket        = optional(string)
    log_object_prefix = optional(string)
  })
  default = null

  validation {
    condition = var.gcs_api_logging_config == null ? true : (
      var.gcs_api_logging_config.log_bucket == null ? true : trimspace(var.gcs_api_logging_config.log_bucket) != ""
    )
    error_message = "`gcs_api_logging_config.log_bucket` must be null or a non-empty bucket name."
  }
}

variable "gcs_access_log_retention_days" {
  type        = number
  description = "Number of days to retain objects in the dedicated GCS access log bucket. Set to null to retain access logs forever. Deleted (noncurrent) versions are removed after `gcs_bucket_retention_days`."
  default     = 90

  validation {
    condition     = var.gcs_access_log_retention_days == null ? true : var.gcs_access_log_retention_days >= 1 && floor(var.gcs_access_log_retention_days) == var.gcs_access_log_retention_days
    error_message = "`gcs_access_log_retention_days` must be null or a whole number of days greater than or equal to 1."
  }
}

variable "gcs_kms_cmek_id" {
  type        = string
  description = "ID of Cloud KMS customer managed encryption key (CMEK) to use for Braintrust GCS buckets encryption."
  default     = null
}

variable "manage_gcs_kms_cmek_iam" {
  type        = bool
  description = "Whether this module manages the Cloud Storage service identity's access to gcs_kms_cmek_id. Set false when the caller owns IAM for an externally managed key."
  default     = true
}

variable "gcs_soft_delete_retention_days" {
  type        = number
  description = "Number of days to retain soft-deleted objects in Braintrust GCS buckets. During this period, deleted objects can be recovered. Set to 0 to disable soft delete policy. This value must be be 0 or between 7 and 90 days."
  default     = 7

  validation {
    condition     = var.gcs_soft_delete_retention_days == 0 || (var.gcs_soft_delete_retention_days >= 7 && var.gcs_soft_delete_retention_days <= 90)
    error_message = "`gcs_soft_delete_retention_days` must be 0 or between 7 and 90 days."
  }
}

variable "custom_gcs_brainstore_lifecycle_rules" {
  description = "Additional lifecycle rules for the brainstore GCS bucket. Allows defining custom object expiration policies for specific prefixes."
  type = list(object({
    action = object({
      type          = string
      storage_class = optional(string)
    })
    condition = object({
      age                        = optional(number)
      days_since_noncurrent_time = optional(number)
      matches_prefix             = optional(list(string))
      matches_suffix             = optional(list(string))
      with_state                 = optional(string)
    })
  }))
  default = []
}

variable "custom_gcs_api_lifecycle_rules" {
  description = "Additional lifecycle rules for the API GCS bucket. Allows defining custom object expiration policies for specific prefixes."
  type = list(object({
    action = object({
      type          = string
      storage_class = optional(string)
    })
    condition = object({
      age                        = optional(number)
      days_since_noncurrent_time = optional(number)
      matches_prefix             = optional(list(string))
      matches_suffix             = optional(list(string))
      with_state                 = optional(string)
    })
  }))
  default = []
}

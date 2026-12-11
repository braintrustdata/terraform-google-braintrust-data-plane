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

variable "kms_key_deletion_policy" {
  type        = string
  description = "What Terraform does with the KMS key when the key is destroyed. ABANDON leaves the key and its versions in the project, so that retained buckets and database backups stay readable. DELETE destroys every key version. PREVENT makes the destroy fail."
  default     = "ABANDON"

  validation {
    condition     = contains(["ABANDON", "DELETE", "PREVENT"], var.kms_key_deletion_policy)
    error_message = "The KMS key deletion policy must be ABANDON, DELETE, or PREVENT."
  }
}

variable "grant_gke_access" {
  type        = bool
  default     = false
  description = "Grant the project GKE and Compute service agents access to this key."
}
variable "project_number" {
  type        = string
  default     = null
  description = "Project number for Google service-agent identities."
  validation {
    condition     = !var.grant_gke_access || can(regex("^[0-9]+$", var.project_number))
    error_message = "GKE key access requires a numeric project number."
  }
}

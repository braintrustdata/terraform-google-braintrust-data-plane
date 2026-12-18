variable "project_id" {
  description = "Existing dedicated customer project ID."
  type        = string
}

variable "project_number" {
  description = "Expected customer project number."
  type        = string
}

variable "region" {
  description = "Customer deployment region."
  type        = string
}

variable "bootstrap_id" {
  description = "Exact bootstrap ID from Braintrust."
  type        = string
}

variable "organization_id" {
  description = "Numeric ID of the organization that contains the project. Projects outside an organization are not supported."
  type        = string
}

variable "deployment_name" {
  description = "deployment_name of the data plane in this project. Required if enable_name_conditions is true."
  type        = string
  default     = null
}

variable "enable_name_conditions" {
  description = "Limit the deployer infrastructure grants to resources whose names start with deployment_name."
  type        = bool
  default     = true
}

variable "diagnostics_approval" {
  description = "Approval mode for diagnostics access: braintrust or customer."
  type        = string
  default     = "braintrust"
}

variable "diagnostics_approvers" {
  description = "Customer principals that approve diagnostics requests. Required for customer approval."
  type        = list(string)
  default     = []
}

variable "diagnostics_notification_emails" {
  description = "Customer email addresses that PAM notifies about diagnostics grants."
  type        = list(string)
  default     = []
}

variable "remove_default_compute_editor" {
  description = "Remove roles/editor from the default Compute Engine service account."
  type        = bool
  default     = true
}

variable "labels" {
  description = "Customer resource labels."
  type        = map(string)
  default     = {}
}

variable "request_quotas" {
  description = "Submit reviewed quota preferences through Terraform apply."
  type        = bool
  default     = false
}

variable "quota_contact_email" {
  description = "Customer Google account email with quota update permission."
  type        = string
  default     = null
}

variable "quota_preferences" {
  description = "Optional replacement for the default Compute quota targets."
  type = map(object({
    quota_id        = string
    preferred_value = number
    dimensions      = optional(map(string), {})
  }))
  default = null
}

variable "state_storage" {
  description = "State bucket location, optional dual-region pair, and optional existing CryptoKey."
  type = object({
    location       = optional(string)
    data_locations = optional(list(string), [])
    kms_key        = optional(string)
  })
  default  = {}
  nullable = false
}

variable "evidence_storage" {
  description = "Evidence bucket location, optional dual-region pair, and optional existing CryptoKey."
  type = object({
    location       = optional(string)
    data_locations = optional(list(string), [])
    kms_key        = optional(string)
  })
  default  = {}
  nullable = false
}

variable "license_secrets" {
  description = "Exact existing license secrets for read-only Deployment grants."
  type        = set(string)
  default     = []
  nullable    = false
}

variable "license_secret_prefix" {
  description = "Secret ID prefix for per-deployment license secrets in this project. Empty turns the prefix grant off."
  type        = string
  default     = ""
  nullable    = false
}

variable "braintrust_bridge_service_account" {
  description = "Exact bootstrap-specific Braintrust bridge account from the Braintrust tfvars file."
  type        = string
  nullable    = false
}

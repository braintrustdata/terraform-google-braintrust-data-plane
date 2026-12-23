variable "deployment_name" { type = string }
variable "project" {
  type = object({
    id     = string
    number = string
  })
  default     = null
  description = "Project identity from the caller. Null reads provider metadata. Supply the object when upstream changes defer this module's data reads; its attributes may be unknown until apply."
}
variable "region" { type = string }
variable "endpoint" { type = string }
variable "worker_dependencies" {
  type        = any
  default     = []
  description = "Infrastructure the installer requires for setup and drain. Pass resource or module references to preserve their lifecycle ordering."
}
variable "deploy_service_account_email" {
  type        = string
  default     = null
  description = "Existing deployment service account. Null creates an installer with project Kubernetes administration."
  validation {
    condition     = var.deploy_service_account_email == null || can(regex("^[a-zA-Z0-9._-]+@[a-zA-Z0-9.-]+\\.gserviceaccount\\.com$", var.deploy_service_account_email))
    error_message = "The deployment identity must be a Google service account email, or null to create an installer automatically."
  }
}
variable "runtime_service_account" { type = string }
variable "sandbox_ca_kms_key" {
  description = "Optional Cloud KMS key for storing sandbox egress CA keys."
  type        = object({ id = string })
  default     = null
}
variable "workers" {
  type = object({
    checkpoint_store = string
    discovery = object({
      hostname                     = string
      endpoint                     = string
      external_dns_namespace       = optional(string, "braintrust-sandbox")
      external_dns_service_account = optional(string, "external-dns")
      external_dns_extra_args      = list(string)
    })
    loop_egress = object({
      address       = string
      url           = string
      source_ranges = list(string)
    })
  })
  validation {
    condition     = var.workers.discovery.external_dns_service_account == "external-dns"
    error_message = "The worker chart requires the external-dns Kubernetes service account. Grant discovery-zone access to that identity."
  }
}
variable "options" {
  type = object({
    helm_chart_version                = optional(string, "7.8.0")
    services_version                  = optional(string)
    worker_replicas                   = optional(number, 1)
    worker_helm_values                = optional(string, "")
    brainstore_license_secret_name    = optional(string, "brainstore-license-key")
    brainstore_license_secret_version = optional(string, "latest")
    control_plane_telemetry           = optional(string, "status,metrics,usage")
    worker_node_recovery              = optional(bool, false)
  })
  default  = {}
  nullable = false
  validation {
    condition     = can(regex("^[0-9]+\\.[0-9]+\\.[0-9]+(-[0-9A-Za-z.-]+)?$", var.options.helm_chart_version))
    error_message = "Select a published primary Helm chart version, for example 7.8.0."
  }
  validation {
    condition     = var.options.worker_replicas >= 0 && floor(var.options.worker_replicas) == var.options.worker_replicas
    error_message = "Worker replicas must be a non-negative integer."
  }
  validation {
    condition     = var.options.worker_helm_values == "" || can(keys(yamldecode(var.options.worker_helm_values)))
    error_message = "Worker Helm values must be valid YAML."
  }
}

variable "drain_on_destroy" {
  type        = bool
  default     = false
  description = "Drain and uninstall Sandbox Service before removing the bootstrap job."
}

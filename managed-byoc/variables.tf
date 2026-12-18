variable "project_id" {
  description = "Existing dedicated customer project ID."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{4,28}[a-z0-9]$", var.project_id))
    error_message = "The project ID must contain 6 to 30 lowercase letters, digits, or hyphens."
  }
}

variable "project_number" {
  description = "Expected customer project number, distinct from the project ID."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[1-9][0-9]{0,19}$", var.project_number))
    error_message = "The project number must be a positive decimal string."
  }
}

variable "region" {
  description = "Customer deployment and quota region. Bucket locations default to this region."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[a-z]+-[a-z]+[0-9]+$", var.region))
    error_message = "The region must be a GCP region name, such as us-central1."
  }
}

variable "bootstrap_id" {
  description = "Canonical bootstrap ID assigned by Braintrust. It defines deterministic resource names."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^bsp_[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$", var.bootstrap_id))
    error_message = "The bootstrap ID must be a canonical bsp_ UUIDv7 identifier."
  }
}

variable "braintrust_bridge_service_account" {
  description = "Exact bootstrap-specific Braintrust bridge account assigned by Braintrust."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{4,28}[a-z0-9]@[a-z][a-z0-9-]{4,28}[a-z0-9]\\.iam\\.gserviceaccount\\.com$", var.braintrust_bridge_service_account))
    error_message = "The bridge must be one exact GCP service account email."
  }
}

variable "organization_id" {
  description = "Numeric ID of the organization that contains the project. Projects outside an organization are not supported. The PAM service agent of this organization manages diagnostics grants."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[1-9][0-9]{0,19}$", var.organization_id))
    error_message = "The organization ID must be a positive decimal string."
  }
}

variable "diagnostics_approval" {
  description = "Approval mode for diagnostics access. braintrust: Braintrust activates access with a justification. customer: one member of diagnostics_approvers must approve each request."
  type        = string
  default     = "braintrust"
  nullable    = false

  validation {
    condition     = contains(["braintrust", "customer"], var.diagnostics_approval)
    error_message = "The diagnostics approval mode must be braintrust or customer."
  }
}

variable "diagnostics_approvers" {
  description = "Customer principals that approve diagnostics requests, for example group:byoc-approvers@example.com. Required if diagnostics_approval is customer."
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    condition     = alltrue([for principal in var.diagnostics_approvers : can(regex("^(group|user):[^[:space:]@]+@[^[:space:]@]+\\.[^[:space:]@]+$", principal))])
    error_message = "Each diagnostics approver must be a group: or user: principal."
  }

  validation {
    condition     = var.diagnostics_approval != "customer" || length(var.diagnostics_approvers) > 0
    error_message = "Customer approval requires at least one diagnostics approver."
  }
}

variable "diagnostics_notification_emails" {
  description = "Customer email addresses that PAM notifies about diagnostics grants. With customer approval, these addresses also get the approval requests."
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    condition     = alltrue([for email in var.diagnostics_notification_emails : can(regex("^[^[:space:]@]+@[^[:space:]@]+\\.[^[:space:]@]+$", email))])
    error_message = "Each diagnostics notification recipient must be an email address."
  }
}

variable "labels" {
  description = "Customer labels for bootstrap storage. The braintrust_bootstrap label is reserved."
  type        = map(string)
  default     = {}
  nullable    = false

  validation {
    condition = length(var.labels) <= 63 && alltrue([
      for key, value in var.labels :
      can(regex("^[a-z][a-z0-9_-]{0,62}$", key)) && value != null && can(regex("^[a-z0-9_-]{0,63}$", value))
    ]) && !contains(keys(var.labels), "braintrust_bootstrap")
    error_message = "Labels must use valid keys and values and must not override braintrust_bootstrap."
  }
}

variable "request_quotas" {
  description = "Manage quota preferences through customer Terraform apply. Defaults to disabled."
  type        = bool
  default     = false
  nullable    = false
}

variable "quota_contact_email" {
  description = "Customer Google account email for quota communication. It requires quota update permission."
  type        = string
  default     = null

  validation {
    condition     = !var.request_quotas || can(regex("^[^[:space:]@]+@[^[:space:]@]+\\.[^[:space:]@]+$", var.quota_contact_email))
    error_message = "If quota requests are enabled, provide a customer contact email with quota update permission."
  }
}

variable "quota_preferences" {
  description = "Optional replacement for the default Compute quota targets. Null selects the default targets."
  type = map(object({
    quota_id        = string
    preferred_value = number
    dimensions      = optional(map(string), {})
  }))
  default = null

  validation {
    condition = var.quota_preferences == null ? true : try(alltrue([
      for key, preference in var.quota_preferences :
      can(regex("^[a-z][a-z0-9-]{0,62}$", key)) &&
      can(regex("^[A-Za-z0-9-]+$", preference.quota_id)) &&
      preference.preferred_value >= 0 && floor(preference.preferred_value) == preference.preferred_value &&
      alltrue([for dimension, value in preference.dimensions :
        !contains(["region", "user", "resource"], dimension) && value != null && trimspace(value) != ""
      ])
    ]), false)
    error_message = "Quota preferences require stable keys, quota IDs, and nonnegative integer values. Region, user, and resource dimensions are reserved."
  }

  validation {
    condition = var.quota_preferences == null ? true : try(length(distinct([
      for preference in values(var.quota_preferences) : jsonencode([
        preference.quota_id,
        { for key, value in preference.dimensions : key => key == "vm_family" ? upper(value) : value }
      ])
    ])) == length(var.quota_preferences), false)
    error_message = "Each quota and dimension combination must appear only once."
  }
}

variable "state_storage" {
  description = "Independent state bucket placement and optional existing CryptoKey. Null location selects region."
  type = object({
    location       = optional(string)
    data_locations = optional(list(string), [])
    kms_key        = optional(string)
  })
  default  = {}
  nullable = false

  validation {
    condition = var.state_storage.kms_key == null ? true : can(regex(
      "^projects/([a-z][a-z0-9-]{4,28}[a-z0-9]|[1-9][0-9]*)/locations/[a-z0-9-]+/keyRings/[A-Za-z0-9_-]{1,63}/cryptoKeys/[A-Za-z0-9_-]{1,63}$",
      var.state_storage.kms_key
    ))
    error_message = "The state key must identify a full CryptoKey resource, without a version suffix."
  }

  validation {
    condition = length(var.state_storage.data_locations) == 0 ? contains(concat(
      local.storage_catalog.regions, local.storage_catalog.multi_regions, local.storage_catalog.predefined_dual_regions
      ), lower(coalesce(var.state_storage.location, var.region))) : (
      length(var.state_storage.data_locations) == 2 && length(distinct([for location in var.state_storage.data_locations : try(lower(location), "")])) == 2 &&
      alltrue([for region in [for location in var.state_storage.data_locations : try(lower(location), "")] : contains(try(local.storage_catalog.dual_region_members[lower(coalesce(var.state_storage.location, var.region))], []), region)]) &&
      !contains(["us-central1/us-east1", "europe-north1/europe-west4"], join("/", sort([for location in var.state_storage.data_locations : try(lower(location), "")]))) &&
      (!contains([for location in var.state_storage.data_locations : try(lower(location), "")], "us-east5") || length(setintersection(toset([for location in var.state_storage.data_locations : try(lower(location), "")]), toset(["us-central1", "us-east1"]))) > 0) &&
      (join("/", sort([for location in var.state_storage.data_locations : try(lower(location), "")])) != "europe-west12/europe-west8" || lower(coalesce(var.state_storage.location, var.region)) == "it") &&
      (join("/", sort([for location in var.state_storage.data_locations : try(lower(location), "")])) != "europe-west10/europe-west3" || lower(coalesce(var.state_storage.location, var.region)) == "de")
    )
    error_message = "The state bucket requires a supported location or a valid pair of distinct regions in its location area."
  }

  validation {
    condition = var.state_storage.kms_key == null ? true : try(
      split("/", var.state_storage.kms_key)[3] == lookup(local.storage_catalog.kms_location_overrides, lower(coalesce(var.state_storage.location, var.region)), lower(coalesce(var.state_storage.location, var.region))), false
    )
    error_message = "The state key location must match the bucket location. EU requires europe. Global keys are unsupported."
  }
}

variable "evidence_storage" {
  description = "Independent evidence bucket placement and optional existing CryptoKey. Null location selects region."
  type = object({
    location       = optional(string)
    data_locations = optional(list(string), [])
    kms_key        = optional(string)
  })
  default  = {}
  nullable = false

  validation {
    condition = var.evidence_storage.kms_key == null ? true : can(regex(
      "^projects/([a-z][a-z0-9-]{4,28}[a-z0-9]|[1-9][0-9]*)/locations/[a-z0-9-]+/keyRings/[A-Za-z0-9_-]{1,63}/cryptoKeys/[A-Za-z0-9_-]{1,63}$",
      var.evidence_storage.kms_key
    ))
    error_message = "The evidence key must identify a full CryptoKey resource, without a version suffix."
  }

  validation {
    condition = length(var.evidence_storage.data_locations) == 0 ? contains(concat(
      local.storage_catalog.regions, local.storage_catalog.multi_regions, local.storage_catalog.predefined_dual_regions
      ), lower(coalesce(var.evidence_storage.location, var.region))) : (
      length(var.evidence_storage.data_locations) == 2 && length(distinct([for location in var.evidence_storage.data_locations : try(lower(location), "")])) == 2 &&
      alltrue([for region in [for location in var.evidence_storage.data_locations : try(lower(location), "")] : contains(try(local.storage_catalog.dual_region_members[lower(coalesce(var.evidence_storage.location, var.region))], []), region)]) &&
      !contains(["us-central1/us-east1", "europe-north1/europe-west4"], join("/", sort([for location in var.evidence_storage.data_locations : try(lower(location), "")]))) &&
      (!contains([for location in var.evidence_storage.data_locations : try(lower(location), "")], "us-east5") || length(setintersection(toset([for location in var.evidence_storage.data_locations : try(lower(location), "")]), toset(["us-central1", "us-east1"]))) > 0) &&
      (join("/", sort([for location in var.evidence_storage.data_locations : try(lower(location), "")])) != "europe-west12/europe-west8" || lower(coalesce(var.evidence_storage.location, var.region)) == "it") &&
      (join("/", sort([for location in var.evidence_storage.data_locations : try(lower(location), "")])) != "europe-west10/europe-west3" || lower(coalesce(var.evidence_storage.location, var.region)) == "de")
    )
    error_message = "The evidence bucket requires a supported location or a valid pair of distinct regions in its location area."
  }

  validation {
    condition = var.evidence_storage.kms_key == null ? true : try(
      split("/", var.evidence_storage.kms_key)[3] == lookup(local.storage_catalog.kms_location_overrides, lower(coalesce(var.evidence_storage.location, var.region)), lower(coalesce(var.evidence_storage.location, var.region))), false
    )
    error_message = "The evidence key location must match the bucket location. EU requires europe. Global keys are unsupported."
  }
}

variable "license_secrets" {
  description = "Exact existing global license secrets for read-only grants. Empty requires separate license access before execution."
  type        = set(string)
  default     = []
  nullable    = false

  validation {
    condition = alltrue([for secret in var.license_secrets : can(regex(
      local.license_secret_pattern, secret
    ))])
    error_message = "Each license secret must identify an existing global secret without a version suffix."
  }

  validation {
    condition = alltrue([for secret in var.license_secrets : try(
      !contains([var.project_id, var.project_number], split("/", secret)[1]) || !endswith(secret, "-postgres-password"), false
    )])
    error_message = "License secrets in the data plane project must not use the module-owned -postgres-password suffix."
  }

  validation {
    condition = alltrue([for secret in var.license_secrets : try(
      !contains([var.project_id, var.project_number], split("/", secret)[1]) ||
      !anytrue([for suffix in local.loop_secret_suffixes : endswith(secret, suffix)]), false
    )])
    error_message = "License secrets in the data plane project must not use the module-owned Loop TLS suffixes."
  }
}

variable "license_secret_prefix" {
  description = "Secret ID prefix for per-deployment license secrets in the bootstrap project. Deployment and the Loop installer get read access on each secret whose ID starts with the prefix. Empty turns the prefix grant off."
  type        = string
  default     = ""
  nullable    = false

  validation {
    condition     = var.license_secret_prefix == "" || can(regex("^[A-Za-z0-9_-]{1,200}$", var.license_secret_prefix))
    error_message = "The license secret prefix must be 1 to 200 letters, digits, underscores, or hyphens."
  }
}

variable "remove_default_compute_editor" {
  description = "Remove roles/editor from the default Compute Engine service account. Set to false if the organization already prevents this grant or another tool manages it."
  type        = bool
  default     = true
  nullable    = false
}

variable "deployment_name" {
  description = "deployment_name of the data plane in this project. The deployer infrastructure grants match only resources whose names start with this name. Required if enable_name_conditions is true."
  type        = string
  default     = null

  validation {
    condition     = var.deployment_name == null || can(regex("^[a-z]([a-z0-9_-]{0,61}[a-z0-9])?$", var.deployment_name))
    error_message = "The deployment name must use the same format as the data-plane module deployment_name."
  }
}

variable "enable_name_conditions" {
  description = "Limit the deployer infrastructure grants to resources whose names start with deployment_name. If false, these grants have no name conditions, and the deployer can manage data planes with any name in the project. Keep true for customer projects."
  type        = bool
  default     = true
  nullable    = false

  validation {
    condition     = !var.enable_name_conditions || var.deployment_name != null
    error_message = "Name conditions require deployment_name."
  }
}

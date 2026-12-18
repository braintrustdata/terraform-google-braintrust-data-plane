variable "deployment_name" {
  type        = string
  description = "Deployment name for resource labels."
}

variable "custom_labels" {
  type        = map(string)
  description = "Labels for resources that support GCP resource labels."
  default     = {}
}

variable "name" {
  type        = string
  description = "GKE node pool name."

  validation {
    condition     = can(regex("^[a-z]([-a-z0-9]{0,38}[a-z0-9])?$", var.name))
    error_message = "`name` must contain 1 through 40 lowercase letters, numbers, or hyphens."
  }
}

variable "workload" {
  type        = string
  description = "Workload value for the `braintrust/workload` Kubernetes node label. Null uses the pool name."
  default     = null

  validation {
    condition     = var.workload == null || can(regex("^[a-z]([-a-z0-9]{0,61}[a-z0-9])?$", var.workload))
    error_message = "`workload` must be null or contain 1 through 63 lowercase letters, numbers, or hyphens."
  }
}

variable "project_id" {
  type        = string
  description = "GCP project ID for the GKE node pool."
}

variable "location" {
  type        = string
  description = "GKE cluster location."
}

variable "cluster_id" {
  type        = string
  description = "GKE cluster resource ID."
}

variable "service_account_email" {
  type        = string
  description = "Email address of the node service account."
}

variable "boot_disk_kms_key" {
  type        = string
  description = "Cloud KMS key ID for node boot disks."
}

variable "machine_type" {
  type        = string
  description = "Compute Engine machine type for each node. GKE configures the fixed Local SSD count for bundled-SSD machine types."
}

variable "local_ssd_count" {
  type        = number
  description = "Number of Local SSD volumes to configure as GKE ephemeral storage. Null uses no explicit configuration; bundled-SSD machine types configure their fixed count automatically."
  default     = null

  validation {
    condition     = var.local_ssd_count == null ? true : var.local_ssd_count >= 1 && floor(var.local_ssd_count) == var.local_ssd_count
    error_message = "`local_ssd_count` must be null or a positive integer."
  }

  validation {
    condition     = !endswith(var.machine_type, "-lssd") || var.local_ssd_count == null
    error_message = "Bundled Local SSD machine types must not set `local_ssd_count`; GKE derives their fixed count from the machine type."
  }
}

variable "image_type" {
  type        = string
  description = "GKE node image type."
  default     = "COS_CONTAINERD"
}

variable "disk_type" {
  type        = string
  description = "Boot disk type for each node."
  default     = "hyperdisk-balanced"
}

variable "disk_size_gb" {
  type        = number
  description = "Boot disk size in GiB for each node."
  default     = 100

  validation {
    condition     = var.disk_size_gb >= 10
    error_message = "`disk_size_gb` must be at least 10."
  }
}

variable "spot" {
  type        = bool
  description = "Whether the node pool uses Spot VMs."
  default     = false
}

variable "total_min_node_count" {
  type        = number
  description = "Minimum total node count across all zones."

  validation {
    condition     = var.total_min_node_count >= 0
    error_message = "`total_min_node_count` must be zero or greater."
  }
}

variable "total_max_node_count" {
  type        = number
  description = "Maximum total node count across all zones."

  validation {
    condition     = var.total_max_node_count >= var.total_min_node_count
    error_message = "`total_max_node_count` must equal or exceed `total_min_node_count`."
  }

  # The effective zones come from the cluster and are unknown before the
  # cluster exists. node_location_count is known at plan time, so the second
  # term can fail the plan before Terraform creates anything.
  validation {
    condition = (
      ceil(var.total_min_node_count / length(coalesce(var.node_locations, var.cluster_node_locations))) *
      length(coalesce(var.node_locations, var.cluster_node_locations)) <= var.total_max_node_count
      ) && (
      var.node_location_count == null ? true :
      ceil(var.total_min_node_count / var.node_location_count) * var.node_location_count <= var.total_max_node_count
    )
    error_message = "`total_max_node_count` must equal or exceed the rounded initial capacity across all node zones. The initial capacity is `total_min_node_count` divided by the zone count, rounded up, multiplied by the zone count."
  }
}

variable "node_location_count" {
  type        = number
  description = "Optional number of node zones that the caller knows at plan time. The capacity check uses it when the zone list is not known yet. Set it only when it equals the effective zone count."
  default     = null

  validation {
    condition     = var.node_location_count == null ? true : var.node_location_count >= 1 && floor(var.node_location_count) == var.node_location_count
    error_message = "`node_location_count` must be null or a positive whole number."
  }
}

variable "location_policy" {
  type        = string
  description = "Autoscaler location policy. Valid values are `BALANCED` and `ANY`."
  default     = "BALANCED"

  validation {
    condition     = contains(["BALANCED", "ANY"], var.location_policy)
    error_message = "`location_policy` must be `BALANCED` or `ANY`."
  }
}

variable "node_locations" {
  type        = list(string)
  description = "Optional zones for the node pool. GKE uses the cluster node locations when this value is null."
  default     = null

  validation {
    condition     = var.node_locations == null ? true : length(var.node_locations) > 0 && alltrue([for location in var.node_locations : trimspace(location) != ""])
    error_message = "`node_locations` must be null or a list of non-empty zone names."
  }
}

variable "labels" {
  type        = map(string)
  description = "Kubernetes labels for each node."
  default     = {}
}

variable "taints" {
  type = list(object({
    key    = string
    value  = string
    effect = string
  }))
  description = "Kubernetes taints for each node."
  default     = []

  validation {
    condition = alltrue([
      for taint in var.taints : contains(["NO_SCHEDULE", "PREFER_NO_SCHEDULE", "NO_EXECUTE"], taint.effect)
    ])
    error_message = "Each taint effect must be `NO_SCHEDULE`, `PREFER_NO_SCHEDULE`, or `NO_EXECUTE`."
  }
}

variable "auto_repair" {
  type        = bool
  description = "Whether GKE repairs unhealthy nodes."
  default     = true
}

variable "max_surge" {
  type        = number
  description = "Maximum additional nodes during an upgrade."
  default     = 1
}

variable "respect_pdb_on_delete" {
  type        = bool
  description = "Whether GKE respects PodDisruptionBudgets during node pool deletion. Custom drain timeouts remain unset."
  default     = true
  nullable    = false
}

variable "send_pdb_opt_out" {
  type        = bool
  description = "Whether a false `respect_pdb_on_delete` sends an explicit disabled drain configuration. The provider keeps the current value when the block is omitted, so an existing pool needs the explicit value to turn PDB protection off."
  default     = false
  nullable    = false
}

variable "max_unavailable" {
  type        = number
  description = "Maximum unavailable nodes during an upgrade."
  default     = 0
}

variable "enable_secure_boot" {
  type        = bool
  description = "Whether Shielded GKE Nodes use Secure Boot."
  default     = true
}

variable "enable_integrity_monitoring" {
  type        = bool
  description = "Whether Shielded GKE Nodes use integrity monitoring."
  default     = true
}

variable "cluster_node_locations" {
  type        = list(string)
  description = "Cluster node zones for the initial capacity calculation when node_locations is unset."

  validation {
    condition     = length(var.cluster_node_locations) > 0
    error_message = "`cluster_node_locations` must contain at least one zone."
  }
}

variable "enable_nested_virtualization" {
  type        = bool
  description = "Enable nested virtualization. A change replaces the pool."
  default     = false
}

variable "raw_local_ssd" {
  type        = bool
  description = "Expose bundled Local SSD as raw block devices. A change replaces the pool."
  default     = false

  validation {
    condition     = !var.raw_local_ssd || can(regex("^c[34]-.*-lssd$", var.machine_type))
    error_message = "Raw Local SSD requires a C3 or C4 machine type with bundled Local SSD."
  }
}

variable "network_tags" {
  type        = list(string)
  description = "Network tags for node firewall rules."
  default     = []
}

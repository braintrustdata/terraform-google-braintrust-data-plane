#----------------------------------------------------------------------------------------------
# Common
#----------------------------------------------------------------------------------------------
locals {
  common_labels = merge(var.custom_labels, {
    braintrustdeploymentname = var.deployment_name
  })
  cluster_name = coalesce(var.gke_cluster_name, "${var.deployment_name}-gke-${var.gke_cluster_mode}")

  # A weekly window uses a GKE recurring window. GKE requires a window of at
  # least four hours and 48 hours of availability in each 92-day period. Four
  # hours each week gives at least 52 hours in 92 days. The first occurrence is
  # on the selected weekday of the week of 2024-01-01, a Monday, so the start
  # date and the RRULE agree. GKE evaluates the times and the RRULE in UTC.
  maintenance_start_utc = var.gke_maintenance_window.day == null ? null : format(
    "2024-01-%02dT%02d:%s:00Z",
    var.gke_maintenance_window.day,
    tonumber(split(":", var.gke_maintenance_window.start_time)[0]),
    split(":", var.gke_maintenance_window.start_time)[1],
  )
  weekly_maintenance_window = var.gke_maintenance_window.day == null ? null : {
    start_time = local.maintenance_start_utc
    end_time   = timeadd(local.maintenance_start_utc, "4h")
    recurrence = "FREQ=WEEKLY;BYDAY=${element(["MO", "TU", "WE", "TH", "FR", "SA", "SU"], var.gke_maintenance_window.day - 1)}"
  }
}

#----------------------------------------------------------------------------------------------
# GKE cluster
#----------------------------------------------------------------------------------------------
resource "google_container_cluster" "braintrust" {
  name    = local.cluster_name
  project = var.project_id

  enable_autopilot         = var.gke_cluster_mode == "autopilot" ? true : null
  remove_default_node_pool = var.gke_cluster_mode == "standard" ? true : null
  initial_node_count       = var.gke_cluster_mode == "standard" ? 1 : null

  dynamic "node_config" {
    for_each = var.gke_cluster_mode == "standard" ? [1] : []

    content {
      service_account   = google_service_account.gke.email
      boot_disk_kms_key = var.gke_kms_cmek_id
      tags              = var.gke_node_network_tags
      oauth_scopes = [
        "https://www.googleapis.com/auth/cloud-platform",
      ]
    }
  }

  release_channel {
    channel = var.gke_release_channel
  }

  # Location and network configuration
  location   = var.region
  network    = var.gke_network
  subnetwork = var.gke_subnetwork

  deletion_protection = var.gke_deletion_protection

  resource_labels = local.common_labels

  dynamic "ip_allocation_policy" {
    for_each = (
      var.gke_pods_ipv4_cidr_block != null ||
      var.gke_pods_secondary_range_name != null ||
      var.gke_services_ipv4_cidr_block != null ||
      var.gke_services_secondary_range_name != null
    ) ? [1] : []

    content {
      cluster_ipv4_cidr_block       = var.gke_pods_ipv4_cidr_block
      cluster_secondary_range_name  = var.gke_pods_secondary_range_name
      services_ipv4_cidr_block      = var.gke_services_ipv4_cidr_block
      services_secondary_range_name = var.gke_services_secondary_range_name
    }
  }

  # Private cluster configuration
  dynamic "private_cluster_config" {
    for_each = var.gke_cluster_is_private ? [1] : []

    content {
      enable_private_nodes    = true
      enable_private_endpoint = var.gke_enable_private_endpoint
      master_ipv4_cidr_block  = var.gke_control_plane_cidr

      master_global_access_config {
        enabled = var.gke_enable_master_global_access
      }
    }
  }

  dynamic "control_plane_endpoints_config" {
    for_each = var.gke_dns_endpoint_enabled == null ? [] : [var.gke_dns_endpoint_enabled]
    content {
      dns_endpoint_config {
        allow_external_traffic    = control_plane_endpoints_config.value
        enable_k8s_certs_via_dns  = false
        enable_k8s_tokens_via_dns = false
      }
    }
  }

  # Master authorized networks
  dynamic "master_authorized_networks_config" {
    for_each = var.gke_control_plane_authorized_cidrs == null ? [] : [1]

    content {
      gcp_public_cidrs_access_enabled = false

      dynamic "cidr_blocks" {
        for_each = var.gke_control_plane_authorized_cidrs

        content {
          cidr_block = cidr_blocks.value
        }
      }
    }
  }

  enable_l4_ilb_subsetting = var.gke_l4_ilb_subsetting_enabled

  addons_config {
    http_load_balancing {
      disabled = var.gke_http_load_balancing_disabled
    }
  }

  workload_identity_config {
    workload_pool = "${var.project_id}.svc.id.goog"
  }

  logging_service = "logging.googleapis.com/kubernetes"

  database_encryption {
    state    = "ENCRYPTED"
    key_name = var.gke_kms_cmek_id
  }

  maintenance_policy {
    dynamic "daily_maintenance_window" {
      for_each = local.weekly_maintenance_window == null ? [true] : []
      content {
        start_time = var.gke_maintenance_window.start_time
      }
    }

    dynamic "recurring_window" {
      for_each = local.weekly_maintenance_window == null ? [] : [local.weekly_maintenance_window]
      content {
        start_time = recurring_window.value.start_time
        end_time   = recurring_window.value.end_time
        recurrence = recurring_window.value.recurrence
      }
    }
  }

  dynamic "cluster_autoscaling" {
    for_each = var.gke_cluster_mode == "autopilot" ? [1] : []

    content {
      auto_provisioning_defaults {
        service_account   = google_service_account.gke.email
        boot_disk_kms_key = var.gke_kms_cmek_id
      }
    }
  }

  lifecycle {
    ignore_changes = [node_config]
  }

  depends_on = [
    google_project_iam_member.gke_default_node_sa
  ]

}

#----------------------------------------------------------------------------------------------
# GKE cluster service account
#----------------------------------------------------------------------------------------------
resource "google_service_account" "gke" {
  project      = var.project_id
  account_id   = coalesce(var.gke_node_service_account_id, "${var.deployment_name}-gke-cluster")
  display_name = "${var.deployment_name}-gke-cluster"
  description  = "Service account for GKE node system tasks."
}

resource "google_project_iam_member" "gke_default_node_sa" {
  project = var.project_id
  role    = "roles/container.defaultNodeServiceAccount"
  member  = "serviceAccount:${google_service_account.gke.email}"
}

resource "google_project_iam_member" "gke_stackdriver_writer" {
  project = var.project_id
  role    = "roles/stackdriver.resourceMetadata.writer"
  member  = "serviceAccount:${google_service_account.gke.email}"
}

# Optional identity for the isolated cluster's services pool.
resource "google_service_account" "services_nodes" {
  count        = var.gke_services_node_service_account_id == null ? 0 : 1
  project      = var.project_id
  account_id   = var.gke_services_node_service_account_id
  display_name = "${var.deployment_name} isolated cluster services nodes"
}

resource "google_project_iam_member" "services_nodes" {
  for_each = var.gke_services_node_service_account_id == null ? toset([]) : toset([
    "roles/container.defaultNodeServiceAccount",
    "roles/logging.logWriter",
    "roles/monitoring.metricWriter",
    "roles/stackdriver.resourceMetadata.writer",
  ])
  project = var.project_id
  role    = each.key
  member  = "serviceAccount:${google_service_account.services_nodes[0].email}"
}

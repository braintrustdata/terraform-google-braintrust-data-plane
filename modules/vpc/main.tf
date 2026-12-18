#----------------------------------------------------------------------------------------------
# Network
#----------------------------------------------------------------------------------------------
resource "google_compute_network" "vpc" {
  name                            = "${var.deployment_name}-${var.vpc_name}"
  auto_create_subnetworks         = false
  delete_default_routes_on_create = false
  routing_mode                    = "REGIONAL"
}

# Terraform cannot read the prior value of an argument during a plan. This
# resource keeps the subnet range of the first apply in the state, because
# ignore_changes stops later updates. The subnet precondition compares the new
# range with it.
resource "terraform_data" "subnet_cidr_baseline" {
  input = var.subnet_cidr_range

  lifecycle {
    ignore_changes = [input]
  }
}

locals {
  subnet_cidr_baseline = terraform_data.subnet_cidr_baseline.output
  subnet_cidr_prefix   = split("/", var.subnet_cidr_range)[1]
}

resource "google_compute_subnetwork" "subnets" {
  name                     = "${var.deployment_name}-${var.vpc_name}-private"
  network                  = google_compute_network.vpc.self_link
  ip_cidr_range            = var.subnet_cidr_range
  private_ip_google_access = true

  lifecycle {
    # GCP expands a subnet range in place. Any other change replaces the
    # subnet, and the new subnet has the same fixed name, so GCP refuses it.
    precondition {
      condition = (
        tonumber(local.subnet_cidr_prefix) <= tonumber(split("/", local.subnet_cidr_baseline)[1]) &&
        cidrhost(var.subnet_cidr_range, 0) == cidrhost("${split("/", local.subnet_cidr_baseline)[0]}/${local.subnet_cidr_prefix}", 0)
      )
      error_message = "subnet_cidr_range must contain the subnet range of the first apply (${local.subnet_cidr_baseline}). GCP changes a subnet range in place only when the new range contains the current range. Another change replaces the subnet, and the replacement fails because the subnet name is fixed."
    }
  }

  dynamic "log_config" {
    for_each = var.subnet_flow_logs_config == null ? [] : [var.subnet_flow_logs_config]

    content {
      aggregation_interval = log_config.value.aggregation_interval
      flow_sampling        = log_config.value.flow_sampling
      metadata             = log_config.value.metadata
      metadata_fields      = log_config.value.metadata_fields
      filter_expr          = log_config.value.filter_expr
    }
  }
}

resource "google_compute_router" "router" {
  name    = "${var.deployment_name}-${var.vpc_name}-router"
  network = google_compute_network.vpc.self_link
}

resource "google_compute_router_nat" "nat" {
  name                               = "${var.deployment_name}-${var.vpc_name}"
  router                             = google_compute_router.router.name
  nat_ip_allocate_option             = "AUTO_ONLY"
  source_subnetwork_ip_ranges_to_nat = "ALL_SUBNETWORKS_ALL_IP_RANGES"

  log_config {
    enable = true
    filter = "ERRORS_ONLY"
  }
}

#----------------------------------------------------------------------------------------------
# Private Services Connection for Cloud SQL and Redis
#----------------------------------------------------------------------------------------------
resource "google_compute_global_address" "private_ip_address" {
  name          = "${var.deployment_name}-private-ip-address"
  purpose       = "VPC_PEERING"
  address_type  = "INTERNAL"
  address       = var.private_service_access_address
  prefix_length = var.private_service_access_prefix_length
  network       = google_compute_network.vpc.id
}

resource "google_service_networking_connection" "private_vpc_connection" {
  network                 = google_compute_network.vpc.id
  service                 = "servicenetworking.googleapis.com"
  reserved_peering_ranges = [google_compute_global_address.private_ip_address.name]
  deletion_policy         = "ABANDON" # Due to https://github.com/hashicorp/terraform-provider-google/issues/19908 resource cannot be deleted
}

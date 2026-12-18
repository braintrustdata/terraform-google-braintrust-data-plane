mock_provider "kubernetes" {}
mock_provider "kubernetes" {
  alias = "isolated_workers"
}
mock_provider "google" {
  override_data {
    target = data.google_client_config.current
    values = { region = "us-central1", project = "braintrust-test" }
  }
  override_data {
    target = data.google_project.current
    values = { number = "123456789012", project_id = "braintrust-test" }
  }
}
mock_provider "google-beta" {}
mock_provider "random" {}

variables {
  deployment_name  = "braintrust"
  gke_cluster_mode = "standard"
}

# The cluster does not exist yet, so its zones are unknown at plan time.
# A maximum of 2 fails this plan with the default three zones. Terraform tests
# cannot expect a failure from a child module variable, so the failure cases
# below test the node pool module directly.
run "default_zones_accept_capacity_at_plan" {
  command = plan
  variables {
    gke_standard_node_pools = {
      services   = { machine_type = "c4a-standard-4", total_min_node_count = 1, total_max_node_count = 3 }
      brainstore = { machine_type = "c4a-standard-4-lssd", total_min_node_count = 1, total_max_node_count = 3 }
    }
  }
}

run "known_zone_count_rejects_low_maximum" {
  command = plan
  module { source = "./modules/gke-node-pool" }
  variables {
    name                   = "services"
    project_id             = "braintrust-test"
    location               = "us-central1"
    cluster_id             = "projects/braintrust-test/locations/us-central1/clusters/braintrust-test"
    cluster_node_locations = ["us-central1-a"]
    service_account_email  = "nodes@braintrust-test.iam.gserviceaccount.com"
    boot_disk_kms_key      = "projects/braintrust-test/locations/us-central1/keyRings/test/cryptoKeys/nodes"
    machine_type           = "c4a-standard-4"
    total_min_node_count   = 1
    total_max_node_count   = 2
    node_location_count    = 3
  }
  expect_failures = [var.total_max_node_count]
}

run "known_zone_count_accepts_enough_maximum" {
  command = plan
  module { source = "./modules/gke-node-pool" }
  variables {
    name                   = "services"
    project_id             = "braintrust-test"
    location               = "us-central1"
    cluster_id             = "projects/braintrust-test/locations/us-central1/clusters/braintrust-test"
    cluster_node_locations = ["us-central1-a"]
    service_account_email  = "nodes@braintrust-test.iam.gserviceaccount.com"
    boot_disk_kms_key      = "projects/braintrust-test/locations/us-central1/keyRings/test/cryptoKeys/nodes"
    machine_type           = "c4a-standard-4"
    total_min_node_count   = 1
    total_max_node_count   = 3
    node_location_count    = 3
  }
}

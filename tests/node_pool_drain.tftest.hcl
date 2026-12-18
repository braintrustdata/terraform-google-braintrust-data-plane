mock_provider "kubernetes" {}
mock_provider "kubernetes" {
  alias = "isolated_workers"
}
mock_provider "google" {}

variables {
  deployment_name        = "braintrust"
  name                   = "services"
  project_id             = "braintrust-test"
  location               = "us-central1"
  cluster_node_locations = ["us-central1-a", "us-central1-b", "us-central1-c"]
  cluster_id             = "projects/braintrust-test/locations/us-central1/clusters/braintrust-test"
  service_account_email  = "nodes@braintrust-test.iam.gserviceaccount.com"
  boot_disk_kms_key      = "projects/braintrust-test/locations/us-central1/keyRings/test/cryptoKeys/nodes"
  machine_type           = "c4a-standard-16"
  total_min_node_count   = 2
  total_max_node_count   = 10
}

run "explicit_opt_out_omits_drain_configuration" {
  command = plan

  module {
    source = "./modules/gke-node-pool"
  }

  variables {
    respect_pdb_on_delete = false
  }

  assert {
    condition     = length(google_container_node_pool.this.node_drain_config) == 0
    error_message = "The explicit opt-out must omit drain configuration."
  }
}

run "explicit_opt_out_sends_disabled_drain_configuration" {
  command = plan

  module {
    source = "./modules/gke-node-pool"
  }

  variables {
    respect_pdb_on_delete = false
    send_pdb_opt_out      = true
  }

  assert {
    condition = (
      length(google_container_node_pool.this.node_drain_config) == 1 &&
      google_container_node_pool.this.node_drain_config[0].respect_pdb_during_node_pool_deletion == false &&
      google_container_node_pool.this.node_drain_config[0].pdb_timeout_duration == null
    )
    error_message = "The explicit opt-out must send a disabled drain configuration, so an existing pool also turns PDB protection off."
  }
}

run "default_protection_omits_custom_timeouts" {
  command = plan

  module {
    source = "./modules/gke-node-pool"
  }

  assert {
    condition     = google_container_node_pool.this.node_drain_config[0].respect_pdb_during_node_pool_deletion
    error_message = "The PDB option must enable PDB protection during pool deletion."
  }

  assert {
    condition = (
      google_container_node_pool.this.node_drain_config[0].pdb_timeout_duration == null &&
      google_container_node_pool.this.node_drain_config[0].grace_termination_duration == null
    )
    error_message = "The PDB option must not send custom drain timeout values."
  }
}

run "initial_capacity_rounds_up_across_cluster_zones" {
  command = plan
  module { source = "./modules/gke-node-pool" }
  variables { total_min_node_count = 5 }
  assert {
    condition     = google_container_node_pool.this.initial_node_count == 2
    error_message = "Five nodes across three zones must start with two nodes per zone."
  }
}

run "reject_rounded_initial_capacity_above_maximum" {
  command = plan
  module { source = "./modules/gke-node-pool" }
  variables {
    total_min_node_count = 5
    total_max_node_count = 5
  }
  expect_failures = [var.total_max_node_count]
}

run "explicit_zones_control_initial_capacity" {
  command = plan
  module { source = "./modules/gke-node-pool" }
  variables {
    total_min_node_count = 5
    node_locations       = ["us-central1-a"]
  }
  assert {
    condition     = google_container_node_pool.this.initial_node_count == 5
    error_message = "A single-zone pool must start with the configured total minimum."
  }
}

run "create_services_pool" {
  command = apply
  module { source = "./modules/gke-node-pool" }
  assert {
    condition     = terraform_data.machine_type.triggers_replace == var.machine_type
    error_message = "Existing primary pools must retain the original replacement trigger value."
  }
}

run "raw_local_ssd_keeps_existing_trigger_value" {
  command = plan
  module { source = "./modules/gke-node-pool" }
  variables {
    machine_type  = "c4-standard-4-lssd"
    raw_local_ssd = true
  }
  assert {
    condition     = terraform_data.machine_type.triggers_replace == jsonencode(["c4-standard-4-lssd", false, true])
    error_message = "Existing raw-Local-SSD pools must retain their replacement trigger value when no explicit count is configured."
  }
}

run "minimum_change_keeps_pool" {
  command = apply
  module { source = "./modules/gke-node-pool" }
  variables { total_min_node_count = 5 }
  assert {
    condition     = google_container_node_pool.this.id == run.create_services_pool.id
    error_message = "An autoscaler minimum change must preserve the pool."
  }
}

run "architecture_change_replaces_services_pool" {
  command = apply
  module { source = "./modules/gke-node-pool" }
  variables { machine_type = "c4-standard-16" }
  assert {
    condition     = google_container_node_pool.this.id != run.create_services_pool.id
    error_message = "An architecture change must replace the services pool."
  }
}

run "pool_identity_and_workload_labels_are_reserved" {
  command = plan
  module { source = "./modules/gke-node-pool" }
  variables {
    name         = "brainstore-replacement"
    workload     = "brainstore"
    machine_type = "c4-standard-48-lssd"
    labels = {
      "braintrust/node-pool" = "incorrect"
      "braintrust/workload"  = "incorrect"
    }
  }
  assert {
    condition     = google_container_node_pool.this.node_config[0].labels["braintrust/node-pool"] == "brainstore-replacement"
    error_message = "The pool key must determine the pool identity label."
  }
  assert {
    condition     = google_container_node_pool.this.node_config[0].labels["braintrust/workload"] == "brainstore"
    error_message = "The workload input must determine the workload label."
  }
}

run "enable_nested_virtualization_replaces_pool" {
  command = apply
  module { source = "./modules/gke-node-pool" }
  variables {
    machine_type                 = "c4-standard-16"
    enable_nested_virtualization = true
  }
  assert {
    condition     = google_container_node_pool.this.id != run.architecture_change_replaces_services_pool.id
    error_message = "A nested virtualization change must replace the affected pool."
  }
}

run "disable_nested_virtualization_replaces_pool" {
  command = apply
  module { source = "./modules/gke-node-pool" }
  variables { machine_type = "c4-standard-16" }
  assert {
    condition     = google_container_node_pool.this.id != run.enable_nested_virtualization_replaces_pool.id
    error_message = "Removal of nested virtualization must replace the affected pool."
  }
}

run "create_n2d_pool_without_explicit_local_ssd" {
  command = apply
  module { source = "./modules/gke-node-pool" }
  variables {
    machine_type = "n2d-standard-32"
    disk_type    = "pd-balanced"
  }
}

run "adding_local_ssd_count_replaces_pool" {
  command = apply
  module { source = "./modules/gke-node-pool" }
  variables {
    machine_type    = "n2d-standard-32"
    disk_type       = "pd-balanced"
    local_ssd_count = 4
  }
  assert {
    condition     = google_container_node_pool.this.id != run.create_n2d_pool_without_explicit_local_ssd.id
    error_message = "Adding an explicit Local SSD count must replace the node pool."
  }
}

run "unchanged_local_ssd_count_preserves_pool" {
  command = apply
  module { source = "./modules/gke-node-pool" }
  variables {
    machine_type    = "n2d-standard-32"
    disk_type       = "pd-balanced"
    local_ssd_count = 4
  }
  assert {
    condition     = google_container_node_pool.this.id == run.adding_local_ssd_count_replaces_pool.id
    error_message = "An unchanged explicit Local SSD count must preserve the node pool."
  }
}

run "changing_local_ssd_count_replaces_pool" {
  command = apply
  module { source = "./modules/gke-node-pool" }
  variables {
    machine_type    = "n2d-standard-32"
    disk_type       = "pd-balanced"
    local_ssd_count = 8
  }
  assert {
    condition     = google_container_node_pool.this.id != run.unchanged_local_ssd_count_preserves_pool.id
    error_message = "Changing an explicit Local SSD count must replace the node pool."
  }
}

run "removing_local_ssd_count_replaces_pool" {
  command = apply
  module { source = "./modules/gke-node-pool" }
  variables {
    machine_type = "n2d-standard-32"
    disk_type    = "pd-balanced"
  }
  assert {
    condition     = google_container_node_pool.this.id != run.changing_local_ssd_count_replaces_pool.id
    error_message = "Removing an explicit Local SSD count must replace the node pool."
  }
}

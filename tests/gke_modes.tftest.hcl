mock_provider "kubernetes" {}
mock_provider "kubernetes" {
  alias = "isolated_workers"
}
mock_provider "google" {
  override_data {
    target = data.google_client_config.current
    values = {
      region = "us-central1"
    }
  }

  override_data {
    target = data.google_project.current
    values = {
      number     = "123456789012"
      project_id = "braintrust-test"
    }
  }
}

mock_provider "google-beta" {}
mock_provider "random" {}

variables {
  deployment_name = "braintrust"
}

override_module {
  target = module.gke-cluster
  outputs = {
    gke_cluster_name               = "braintrust-gke-standard"
    gke_cluster_endpoint           = "https://standard.example.test"
    gke_cluster_master_version     = "1.33.0"
    gke_cluster_id                 = "projects/braintrust-test/locations/us-central1/clusters/braintrust-gke-standard"
    gke_node_locations             = ["us-central1-a", "us-central1-b", "us-central1-c"]
    gke_cluster_location           = "us-central1"
    gke_node_service_account_email = "braintrust-gke-cluster@braintrust-test.iam.gserviceaccount.com"
    workload_identity_pool         = "braintrust-test.svc.id.goog"
  }
}

run "autopilot_is_the_default" {
  command = plan

  override_module {
    target = module.gke-cluster
    outputs = {
      gke_cluster_name               = "braintrust-gke-autopilot"
      gke_cluster_endpoint           = "https://autopilot.example.test"
      gke_cluster_master_version     = "1.33.0"
      gke_cluster_id                 = "projects/braintrust-test/locations/us-central1/clusters/braintrust-gke-autopilot"
      gke_node_locations             = ["us-central1-a", "us-central1-b", "us-central1-c"]
      gke_cluster_location           = "us-central1"
      gke_node_service_account_email = "braintrust-gke-cluster@braintrust-test.iam.gserviceaccount.com"
      workload_identity_pool         = "braintrust-test.svc.id.goog"
    }
  }

  assert {
    condition     = output.gke_cluster_mode == "autopilot"
    error_message = "The default GKE cluster mode must remain Autopilot."
  }

  assert {
    condition     = output.gke_cluster_name == "braintrust-gke-autopilot"
    error_message = "The default Autopilot cluster name must remain unchanged."
  }

  assert {
    condition     = length(output.gke_node_pool_names) == 0
    error_message = "Autopilot mode must not create Standard node pools."
  }
}

run "standard_creates_default_node_pools" {
  command = plan

  variables {
    gke_cluster_mode = "standard"
  }

  assert {
    condition     = output.gke_cluster_mode == "standard"
    error_message = "The Standard configuration must report Standard mode."
  }

  assert {
    condition     = output.gke_cluster_name == "braintrust-gke-standard"
    error_message = "The Standard cluster must use the Standard cluster suffix."
  }

  assert {
    condition     = toset(keys(output.gke_node_pool_names)) == toset(["brainstore", "services"])
    error_message = "Standard mode must create the default services and Brainstore node pools."
  }
}

run "brainstore_requires_a_local_ssd_machine_type" {
  command = plan

  variables {
    gke_cluster_mode = "standard"
    gke_standard_node_pools = {
      services = {
        machine_type         = "c4a-standard-16"
        total_min_node_count = 2
        total_max_node_count = 10
      }
      brainstore = {
        machine_type         = "c4a-standard-48"
        total_min_node_count = 3
        total_max_node_count = 10
      }
    }
  }

  expect_failures = [var.gke_standard_node_pools]
}

run "brainstore_accepts_n2d_with_an_explicit_local_ssd_count" {
  command = plan

  variables {
    gke_cluster_mode = "standard"
    gke_standard_node_pools = {
      services = {
        machine_type         = "c4a-standard-16"
        total_min_node_count = 2
        total_max_node_count = 10
      }
      brainstore = {
        machine_type         = "n2d-standard-32"
        disk_type            = "pd-balanced"
        local_ssd_count      = 4
        total_min_node_count = 3
        total_max_node_count = 10
      }
    }
  }
}

run "brainstore_rejects_a_missing_explicit_local_ssd_count" {
  command = plan

  variables {
    gke_cluster_mode = "standard"
    gke_standard_node_pools = {
      services = {
        machine_type         = "c4a-standard-16"
        total_min_node_count = 2
        total_max_node_count = 10
      }
      brainstore = {
        machine_type         = "n2d-standard-32"
        disk_type            = "pd-balanced"
        total_min_node_count = 3
        total_max_node_count = 10
      }
    }
  }

  expect_failures = [var.gke_standard_node_pools]
}

run "brainstore_rejects_an_explicit_count_for_bundled_local_ssd" {
  command = plan

  variables {
    gke_cluster_mode = "standard"
    gke_standard_node_pools = {
      services = {
        machine_type         = "c4a-standard-16"
        total_min_node_count = 2
        total_max_node_count = 10
      }
      brainstore = {
        machine_type         = "c4a-standard-48-lssd"
        local_ssd_count      = 4
        total_min_node_count = 3
        total_max_node_count = 10
      }
    }
  }

  expect_failures = [var.gke_standard_node_pools]
}

run "additional_brainstore_workload_accepts_local_ssd" {
  command = plan

  variables {
    gke_cluster_mode = "standard"
    gke_standard_node_pools = {
      services = {
        machine_type         = "c4a-standard-16"
        total_min_node_count = 2
        total_max_node_count = 10
      }
      brainstore = {
        machine_type         = "c4a-standard-48-lssd"
        total_min_node_count = 6
        total_max_node_count = 10
      }
      brainstore-replacement = {
        workload             = "brainstore"
        machine_type         = "c4-standard-48-lssd"
        total_min_node_count = 6
        total_max_node_count = 10
      }
    }
  }

  assert {
    condition     = contains(keys(output.gke_node_pool_names), "brainstore-replacement")
    error_message = "Standard mode must create the additional Brainstore workload pool."
  }
}

run "additional_brainstore_workload_requires_local_ssd" {
  command = plan

  variables {
    gke_cluster_mode = "standard"
    gke_standard_node_pools = {
      services = {
        machine_type         = "c4a-standard-16"
        total_min_node_count = 2
        total_max_node_count = 10
      }
      brainstore = {
        machine_type         = "c4a-standard-48-lssd"
        total_min_node_count = 6
        total_max_node_count = 10
      }
      brainstore-replacement = {
        workload             = "brainstore"
        machine_type         = "c4a-standard-48"
        total_min_node_count = 6
        total_max_node_count = 10
      }
    }
  }

  expect_failures = [var.gke_standard_node_pools]
}

run "standard_requires_a_brainstore_workload" {
  command = plan

  variables {
    gke_cluster_mode = "standard"
    gke_standard_node_pools = {
      services = {
        machine_type         = "c4a-standard-16"
        total_min_node_count = 2
        total_max_node_count = 10
      }
      brainstore = {
        workload             = "services"
        machine_type         = "c4a-standard-48-lssd"
        total_min_node_count = 6
        total_max_node_count = 10
      }
    }
  }

  expect_failures = [var.gke_standard_node_pools]
}

run "brainstore_replacement_can_outlive_the_original_pool" {
  command = plan

  variables {
    gke_cluster_mode = "standard"
    gke_standard_node_pools = {
      services = {
        machine_type         = "c4a-standard-16"
        total_min_node_count = 2
        total_max_node_count = 10
      }
      brainstore-replacement = {
        workload             = "brainstore"
        machine_type         = "c4-standard-48-lssd"
        total_min_node_count = 3
        total_max_node_count = 10
      }
    }
  }

  assert {
    condition     = toset(keys(output.gke_node_pool_names)) == toset(["brainstore-replacement", "services"])
    error_message = "Standard mode must allow the replacement Brainstore workload pool after the original is removed."
  }
}

mock_provider "google" {}

variables {
  deployment_name = "braintrust"
  project_id      = "braintrust-test"
  region          = "us-central1"
  gke_network     = "projects/braintrust-test/global/networks/main"
  gke_subnetwork  = "projects/braintrust-test/regions/us-central1/subnetworks/main"
  gke_kms_cmek_id = "projects/braintrust-test/locations/us-central1/keyRings/test/cryptoKeys/gke"
}

run "default_window_stays_daily" {
  command = plan
  module { source = "./modules/gke-cluster" }
  assert {
    condition = (
      google_container_cluster.braintrust.maintenance_policy[0].daily_maintenance_window[0].start_time == "08:00" &&
      length(google_container_cluster.braintrust.maintenance_policy[0].recurring_window) == 0
    )
    error_message = "Without a day, the cluster must keep the daily maintenance window."
  }
}

run "day_selects_a_weekly_window" {
  command = plan
  module { source = "./modules/gke-cluster" }
  variables {
    gke_maintenance_window = { day = 6, start_time = "9:30" }
  }
  assert {
    condition = (
      length(google_container_cluster.braintrust.maintenance_policy[0].daily_maintenance_window) == 0 &&
      google_container_cluster.braintrust.maintenance_policy[0].recurring_window[0].start_time == "2024-01-06T09:30:00Z" &&
      google_container_cluster.braintrust.maintenance_policy[0].recurring_window[0].end_time == "2024-01-06T13:30:00Z" &&
      google_container_cluster.braintrust.maintenance_policy[0].recurring_window[0].recurrence == "FREQ=WEEKLY;BYDAY=SA"
    )
    error_message = "A day must select a four-hour weekly window on that day."
  }
}

run "late_start_ends_the_next_day" {
  command = plan
  module { source = "./modules/gke-cluster" }
  variables {
    gke_maintenance_window = { day = 7, start_time = "22:00" }
  }
  assert {
    condition = (
      google_container_cluster.braintrust.maintenance_policy[0].recurring_window[0].end_time == "2024-01-08T02:00:00Z" &&
      google_container_cluster.braintrust.maintenance_policy[0].recurring_window[0].recurrence == "FREQ=WEEKLY;BYDAY=SU"
    )
    error_message = "A window that starts late must end on the next day."
  }
}

run "reject_an_invalid_day" {
  command = plan
  module { source = "./modules/gke-cluster" }
  variables {
    gke_maintenance_window = { day = 8, start_time = "08:00" }
  }
  expect_failures = [var.gke_maintenance_window]
}

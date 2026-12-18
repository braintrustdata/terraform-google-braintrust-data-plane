mock_provider "google" {}

variables {
  deployment_name   = "braintrust"
  vpc_name          = "main"
  subnet_cidr_range = "10.0.0.0/24"

  private_service_access_prefix_length = 20
}

run "first_apply_records_the_subnet_range" {
  command = apply
  module { source = "./modules/vpc" }
  assert {
    condition     = terraform_data.subnet_cidr_baseline.output == "10.0.0.0/24"
    error_message = "The first apply must record the subnet range."
  }
}

run "expansion_is_accepted" {
  command = plan
  module { source = "./modules/vpc" }
  variables { subnet_cidr_range = "10.0.0.0/22" }
  assert {
    condition     = google_compute_subnetwork.subnets.ip_cidr_range == "10.0.0.0/22"
    error_message = "A range that contains the existing range must plan."
  }
}

run "shrink_is_refused" {
  command = plan
  module { source = "./modules/vpc" }
  variables { subnet_cidr_range = "10.0.0.0/25" }
  expect_failures = [google_compute_subnetwork.subnets]
}

run "move_is_refused" {
  command = plan
  module { source = "./modules/vpc" }
  variables { subnet_cidr_range = "10.1.0.0/24" }
  expect_failures = [google_compute_subnetwork.subnets]
}

run "larger_range_elsewhere_is_refused" {
  command = plan
  module { source = "./modules/vpc" }
  variables { subnet_cidr_range = "10.0.4.0/22" }
  expect_failures = [google_compute_subnetwork.subnets]
}

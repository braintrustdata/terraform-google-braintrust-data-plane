mock_provider "google" {}
mock_provider "google-beta" {}
mock_provider "random" {}

variables {
  deployment_name      = "sql-max-wal-size-test"
  postgres_network     = "projects/test/global/networks/test"
  postgres_kms_cmek_id = "projects/test/locations/us-central1/keyRings/test/cryptoKeys/test"
}

run "max_wal_size_unset_by_default" {
  command = plan
  module { source = "./modules/database" }
  assert {
    condition = length([
      for flag in google_sql_database_instance.braintrust.settings[0].database_flags : flag if flag.name == "max_wal_size"
    ]) == 0
    error_message = "max_wal_size must not be set unless postgres_max_wal_size is set."
  }
}

run "max_wal_size_set" {
  command = plan
  module { source = "./modules/database" }
  variables {
    postgres_max_wal_size = 65536
  }
  assert {
    condition = contains([
      for flag in google_sql_database_instance.braintrust.settings[0].database_flags : "${flag.name}=${flag.value}"
    ], "max_wal_size=65536")
    error_message = "postgres_max_wal_size must set the max_wal_size flag."
  }
}

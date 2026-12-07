mock_provider "google" {}
mock_provider "google-beta" {}
mock_provider "random" {}

variables {
  deployment_name      = "sql-flags-test"
  postgres_network     = "projects/test/global/networks/test"
  postgres_kms_cmek_id = "projects/test/locations/us-central1/keyRings/test/cryptoKeys/test"
}

run "default_flags" {
  command = plan
  module { source = "./modules/database" }
  assert {
    condition = {
      for flag in google_sql_database_instance.braintrust.settings[0].database_flags : flag.name => flag.value
      } == {
      "max_connections"               = "8000"
      "cloudsql.enable_pg_cron"       = "on"
      "cloudsql.enable_pg_hint_plan"  = "on"
      "random_page_cost"              = "1"
      "cloudsql.enable_index_advisor" = "on"
      "enable_seqscan"                = "off"
    }
    error_message = "Omitting postgres_database_flags must keep the existing default flags."
  }
}

run "additional_and_overriding_flags" {
  command = plan
  module { source = "./modules/database" }
  variables {
    postgres_database_flags = {
      max_wal_size     = "65536"
      random_page_cost = "1.1"
    }
  }
  assert {
    condition = {
      for flag in google_sql_database_instance.braintrust.settings[0].database_flags : flag.name => flag.value
      } == {
      "max_connections"               = "8000"
      "cloudsql.enable_pg_cron"       = "on"
      "cloudsql.enable_pg_hint_plan"  = "on"
      "random_page_cost"              = "1.1"
      "cloudsql.enable_index_advisor" = "on"
      "enable_seqscan"                = "off"
      "max_wal_size"                  = "65536"
    }
    error_message = "postgres_database_flags must add new flags and override defaults."
  }
}

mock_provider "google" {}

run "grant_member_is_known_from_the_project_number" {
  command = plan
  module { source = "./modules/redis" }
  variables {
    deployment_name   = "braintrust"
    project_number    = "123456789012"
    redis_network     = "projects/braintrust-test/global/networks/main"
    redis_kms_cmek_id = "projects/braintrust-test/locations/us-central1/keyRings/test/cryptoKeys/redis"
  }
  assert {
    condition     = google_kms_crypto_key_iam_member.redis_sa_cmek[0].member == "serviceAccount:service-123456789012@cloud-redis.iam.gserviceaccount.com"
    error_message = "The Redis key grant must use the project number from the caller, so pending changes in other modules do not replace it."
  }
}

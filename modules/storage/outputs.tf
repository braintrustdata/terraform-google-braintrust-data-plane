output "brainstore_bucket_name" {
  value = google_storage_bucket.brainstore.name
}

output "brainstore_bucket_self_link" {
  value = google_storage_bucket.brainstore.self_link
}

output "access_log_bucket_name" {
  value = try(google_storage_bucket.access_logs[0].name, null)
}

output "api_bucket_name" {
  value = google_storage_bucket.api.name
}

output "api_bucket_self_link" {
  value = google_storage_bucket.api.self_link
}

output "sandbox_filesystems_bucket_name" {
  value = try(google_storage_bucket.sandbox_filesystems[0].name, null)
}

output "data_bucket_deletion_policies" {
  value = {
    brainstore          = google_storage_bucket.brainstore.deletion_policy
    api                 = google_storage_bucket.api.deletion_policy
    access_logs         = try(google_storage_bucket.access_logs[0].deletion_policy, null)
    sandbox_filesystems = try(google_storage_bucket.sandbox_filesystems[0].deletion_policy, null)
  }
  description = "Deletion policy that each data bucket resource has. A value is unknown during a plan if the module sets no policy."
}

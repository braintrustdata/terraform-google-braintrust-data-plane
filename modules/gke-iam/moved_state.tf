moved {
  from = google_service_account.loop_runtime
  to   = google_service_account.loop_runtime[0]
}

moved {
  from = google_service_account_iam_binding.loop_runtime_workload_identity
  to   = google_service_account_iam_binding.loop_runtime_workload_identity[0]
}

moved {
  from = google_storage_bucket_iam_member.loop_runtime_brainstore_gcs_object_admin
  to   = google_storage_bucket_iam_member.loop_runtime_brainstore_gcs_object_admin[0]
}

moved {
  from = google_storage_bucket_iam_member.loop_runtime_brainstore_gcs_reader
  to   = google_storage_bucket_iam_member.loop_runtime_brainstore_gcs_reader[0]
}

moved {
  from = google_storage_bucket_iam_member.loop_runtime_api_bucket_gcs_object_admin
  to   = google_storage_bucket_iam_member.loop_runtime_api_bucket_gcs_object_admin[0]
}

moved {
  from = google_storage_bucket_iam_member.loop_runtime_api_bucket_gcs_reader
  to   = google_storage_bucket_iam_member.loop_runtime_api_bucket_gcs_reader[0]
}

# Per-grant bucket IAM resources consolidated into google_storage_bucket_iam_member.bucket_access.
# The Loop runtime entries chain from the count migration above.

moved {
  from = google_storage_bucket_iam_member.braintrust_api_api_bucket_gcs_object_admin
  to   = google_storage_bucket_iam_member.bucket_access["braintrust/api/object_admin"]
}

moved {
  from = google_storage_bucket_iam_member.braintrust_api_api_bucket_gcs_reader
  to   = google_storage_bucket_iam_member.bucket_access["braintrust/api/reader"]
}

moved {
  from = google_storage_bucket_iam_member.braintrust_api_brainstore_gcs_object_admin
  to   = google_storage_bucket_iam_member.bucket_access["braintrust/brainstore/object_admin"]
}

moved {
  from = google_storage_bucket_iam_member.braintrust_api_brainstore_gcs_reader
  to   = google_storage_bucket_iam_member.bucket_access["braintrust/brainstore/reader"]
}

moved {
  from = google_storage_bucket_iam_member.brainstore_api_bucket_gcs_object_admin
  to   = google_storage_bucket_iam_member.bucket_access["brainstore/api/object_admin"]
}

moved {
  from = google_storage_bucket_iam_member.brainstore_api_bucket_gcs_reader
  to   = google_storage_bucket_iam_member.bucket_access["brainstore/api/reader"]
}

moved {
  from = google_storage_bucket_iam_member.brainstore_brainstore_gcs_object_admin
  to   = google_storage_bucket_iam_member.bucket_access["brainstore/brainstore/object_admin"]
}

moved {
  from = google_storage_bucket_iam_member.brainstore_brainstore_gcs_reader
  to   = google_storage_bucket_iam_member.bucket_access["brainstore/brainstore/reader"]
}

moved {
  from = google_storage_bucket_iam_member.loop_runtime_api_bucket_gcs_object_admin[0]
  to   = google_storage_bucket_iam_member.bucket_access["loop_runtime/api/object_admin"]
}

moved {
  from = google_storage_bucket_iam_member.loop_runtime_api_bucket_gcs_reader[0]
  to   = google_storage_bucket_iam_member.bucket_access["loop_runtime/api/reader"]
}

moved {
  from = google_storage_bucket_iam_member.loop_runtime_brainstore_gcs_object_admin[0]
  to   = google_storage_bucket_iam_member.bucket_access["loop_runtime/brainstore/object_admin"]
}

moved {
  from = google_storage_bucket_iam_member.loop_runtime_brainstore_gcs_reader[0]
  to   = google_storage_bucket_iam_member.bucket_access["loop_runtime/brainstore/reader"]
}

# The Compute Engine API grants roles/editor to the default Compute Engine service account
# when the organization does not prevent this grant. The data plane does not use this account.
resource "google_project_iam_member_remove" "default_compute_editor" {
  count = var.remove_default_compute_editor ? 1 : 0

  project = data.google_project.customer.project_id
  role    = "roles/editor"
  member  = "serviceAccount:${var.project_number}-compute@developer.gserviceaccount.com"

  depends_on = [google_project_service.required]
}

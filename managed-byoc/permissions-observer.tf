# data/permissions/observer.json defines the observer permissions.

resource "google_service_account_iam_member" "observer_group" {
  service_account_id = google_service_account.bootstrap["observer"].name
  role               = "roles/iam.serviceAccountTokenCreator"
  member             = "group:byoc-support@braintrustdata.com"
}

resource "google_project_iam_member" "observer" {
  project = data.google_project.customer.project_id
  role    = google_project_iam_custom_role.foundation["observer"].name
  member  = "serviceAccount:${google_service_account.bootstrap["observer"].email}"
}

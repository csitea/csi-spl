# The VM's own identity: logs and metrics only, as 060.
resource "google_service_account" "temp" {
  account_id   = var.vm_name
  display_name = "the temporary work box (063): logging + monitoring only"
}

resource "google_project_iam_member" "temp" {
  for_each = toset(["roles/logging.logWriter", "roles/monitoring.metricWriter"])
  project  = var.gcp_project
  role     = each.value
  member   = "serviceAccount:${google_service_account.temp.email}"
}

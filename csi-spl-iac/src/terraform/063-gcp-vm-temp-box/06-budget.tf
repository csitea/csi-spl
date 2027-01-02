# A budget alert on this box's label only (as 059). It mails the billing
# account's admins; it stops nothing (end_time does).
data "google_project" "this" {
  project_id = var.gcp_project
}

resource "google_billing_budget" "temp" {
  provider        = google.billing
  billing_account = var.billing_account_id
  display_name    = var.vm_name

  budget_filter {
    projects = ["projects/${data.google_project.this.number}"]
    labels   = { box = var.box_label }
  }

  amount {
    specified_amount {
      units = tostring(var.budget_amount_month)
    }
  }

  dynamic "threshold_rules" {
    for_each = [0.5, 0.9, 1.0]
    content {
      threshold_percent = threshold_rules.value
    }
  }
}

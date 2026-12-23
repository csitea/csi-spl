output "drive_sa_email" {
  value = one(google_service_account.drive[*].email)
}

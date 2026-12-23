# Spec 194 section 3 and build row B1 (SPL-9140; owner poll b9a1142c Q2 = A):
# the workspace's Google Drive uploads run as their own dedicated service
# account, never as the env's project SA or any other existing SA.
#   - ONE SA per workspace, in prd only: dev renders drive_sa_id = "" and
#     the count below makes nothing there (dev tests use a fake Drive, B6).
#   - NO GCP IAM role at all: the SA reaches only the Shared Drive the owner
#     shares with it (owner step S3), nothing in GCP.
#   - NO key here (repo CLAUDE.md: no key in terraform state). The key is
#     minted out of band by do_gcp_drive_sa_key (row B2), on the owner's go.
# Guarded by csi-spl-iac/src/bash/tests/tf-072-drive-sa.tst.sh.
resource "google_service_account" "drive" {
  count = var.drive_sa_id == "" ? 0 : 1

  account_id   = var.drive_sa_id
  display_name = var.drive_sa_id
  description  = "Uploads a workspace's posted files to its Shared Drive (spec 194); no GCP IAM role, no key in terraform."
}

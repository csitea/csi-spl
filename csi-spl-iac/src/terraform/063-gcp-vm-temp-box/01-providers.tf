terraform {
  required_version = ">= 1.5.0"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 6.0"
    }
    # 07-ansible.tf: the inventory + run-ansible script
    local = {
      source  = "hashicorp/local"
      version = "~> 2.5"
    }
  }

  backend "gcs" {}
}

# No credentials path is baked in (as 060): the csi-spl-all SA key (tf_key_project).
provider "google" {
  project = var.gcp_project
  region  = var.gcp_region

  add_terraform_attribution_label = false
}

# The budget API needs the quota project named, else 403 (as 059).
provider "google" {
  alias                 = "billing"
  project               = var.gcp_project
  region                = var.gcp_region
  user_project_override = true
  billing_project       = var.gcp_project

  add_terraform_attribution_label = false
}

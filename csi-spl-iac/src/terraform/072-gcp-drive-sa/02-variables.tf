variable "org" {
  type        = string
  description = "The 3-letter organisation code (csi)."
}

variable "app" {
  type        = string
  description = "The application code (spl)."
}

variable "env" {
  type        = string
  description = "The environment: a cnf env name, e.g. dev or prd (lde is local docker only, never terraform)."

  validation {
    condition     = can(regex("^[a-z][a-z0-9]{1,9}$", var.env)) && var.env != "lde"
    error_message = "env must be a cnf env name (<env>.env.yaml: 2-10 lowercase letters or digits, a letter first), never lde."
  }
}

variable "gcp_project" {
  type        = string
  description = "The GCP project id: cnf env.gcp.gcp_project (by default <org>-<app>-<env>). The Drive SA lives here and holds no role on it."
}

variable "gcp_region" {
  type        = string
  description = "The GCP region every resource of the spool lives in."
  default     = "europe-north1"
}

variable "drive_sa_id" {
  type        = string
  description = "The workspace Drive uploader SA's account id: cnf env.drive.sa_id (drv-<WS>, prd only), spec 194 section 3. Empty (dev): the step makes nothing."
  default     = ""

  validation {
    condition     = var.drive_sa_id == "" || can(regex("^[a-z][a-z0-9-]{4,28}[a-z0-9]$", var.drive_sa_id))
    error_message = "drive_sa_id must be empty or a service account id (6..30 chars, a-z 0-9 -)."
  }
}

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
  description = "Rendered from prd only, as 060: the box lives in csi-spl-all."

  validation {
    condition     = var.env == "prd"
    error_message = "063-gcp-vm-temp-box renders from prd only (one temporary box, in csi-spl-all)."
  }
}

variable "gcp_project" {
  type        = string
  description = "The project, csi-spl-all (steps.063.gcp_project)."
}

variable "gcp_region" {
  type        = string
  description = "The GCP region."
}

variable "gcp_zone" {
  type        = string
  description = "The zone of the machine and its disks."
}

variable "vm_name" {
  type        = string
  description = "The instance name; every other resource of this step is named from it."

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{4,28}[a-z0-9]$", var.vm_name)) && !strcontains(var.vm_name, "satellite")
    error_message = "vm_name must be a 6..30 character name (it is also the service account id) and must not be the satellite's (060)."
  }
}

variable "box_tag" {
  type        = string
  description = "The fleet box name, the first label of the host name. Never sat (060)."

  validation {
    condition     = can(regex("^[a-z][a-z0-9]{1,14}$", var.box_tag)) && var.box_tag != "sat"
    error_message = "box_tag must be 2..15 lower-case letters and digits and must not be sat (060's box)."
  }
}

variable "box_label" {
  type        = string
  description = "The value of the box label this step's budget filters on."

  validation {
    condition     = var.box_label != "satellite"
    error_message = "box_label must not be satellite: the 059 budget would count this box."
  }
}

variable "end_time" {
  type        = string
  description = "When the machine stops by itself, RFC3339 in UTC. Changing it here REPLACES the machine (provider: ForceNew); the data disk stays."

  validation {
    condition     = can(regex("^20[0-9]{2}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$", var.end_time)) && can(timeadd(var.end_time, "0s"))
    error_message = "end_time must be RFC3339 in UTC, e.g. 2027-01-04T20:00:00Z."
  }
}

variable "subnet_cidr" {
  type        = string
  description = "The one subnet of the box's own VPC."
}

variable "machine_type" {
  type        = string
  description = "The machine type, one cnf value. Its family decides which disk_type it takes."
}

variable "boot_disk_image" {
  type        = string
  description = "A dated Debian 13 image. Never an image or a snapshot of another box: a copy would start that box's agents a second time."

  validation {
    condition     = can(regex("^projects/debian-cloud/global/images/debian-13-trixie-v[0-9]{8}$", var.boot_disk_image))
    error_message = "boot_disk_image must be a dated debian-13-trixie-vYYYYMMDD image of debian-cloud."
  }
}

variable "boot_disk_size_gb" {
  type        = number
  description = "The boot disk size."
}

variable "data_disk_size_gb" {
  type        = number
  description = "The data disk size."
}

variable "disk_type" {
  type        = string
  description = "The type of both disks: hyperdisk-balanced for an n4 or c4 machine (they take no pd-*)."
}

variable "data_disk_iops" {
  type        = number
  description = "Provisioned IOPS of the data disk (hyperdisk only; the first 3000 are free)."
}

variable "data_disk_throughput" {
  type        = number
  description = "Provisioned MiB/s of the data disk (hyperdisk only; the first 140 are free)."
}

variable "os_user" {
  type        = string
  description = "The GCE Debian default user."
}

variable "ssh_public_key_file" {
  type        = string
  description = "The PUBLIC key minted by TEMP_BOX_CMD=keygen do_temp_box. The private half never enters terraform."

  validation {
    condition     = endswith(var.ssh_public_key_file, ".pub")
    error_message = "ssh_public_key_file must name the .pub half."
  }
}

variable "ssh_source_ranges" {
  type        = list(string)
  description = "Who may reach tcp/22: Google IAP only."

  validation {
    condition     = length(var.ssh_source_ranges) > 0 && !contains(var.ssh_source_ranges, "0.0.0.0/0") && !contains(var.ssh_source_ranges, "::/0")
    error_message = "ssh_source_ranges must be non-empty and must not be the whole internet."
  }
}

variable "billing_account_id" {
  type        = string
  description = "GCP_BILLING_ACCOUNT_ID at run time (make passes it as TF_VAR_billing_account_id), never cnf."

  validation {
    condition     = can(regex("^[0-9A-F]{6}-[0-9A-F]{6}-[0-9A-F]{6}$", var.billing_account_id))
    error_message = "billing_account_id must be set from GCP_BILLING_ACCOUNT_ID (XXXXXX-XXXXXX-XXXXXX)."
  }
}

variable "budget_amount_month" {
  type        = number
  description = "The budget alert's amount, in the billing account's own currency."
}

variable "proj_path" {
  type        = string
  description = "csi-spl-iac's path in the tf-runner (TF_VAR_proj_path, exported by do_tf_init). Empty: no ansible files are written."
  default     = ""
}

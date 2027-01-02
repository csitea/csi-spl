# A TEMPORARY second work box like the satellite (060), SPL-10415: the same
# programs, a bigger machine, its own state, names, network and budget. This step reads
# no state and no resource of 060, so no plan or apply of it can touch sat.
# A fresh Debian image + 060's playbook, never a disk copy of sat.
locals {
  labels = {
    org        = var.org
    app        = var.app
    env        = var.env
    managed_by = "terraform"
    step       = "063-gcp-vm-temp-box"
    box        = var.box_label
  }
  ssh_tag          = "allow-ssh-iap-${var.vm_name}"
  data_device_name = "temp-box-data"
}

resource "google_compute_disk" "data" {
  # checkov:skip=CKV_GCP_37: Google-managed encryption; a CSEK would put a raw key in tfvars or state
  name   = "${var.vm_name}-data"
  type   = var.disk_type
  size   = var.data_disk_size_gb
  zone   = var.gcp_zone
  labels = local.labels

  provisioned_iops       = var.data_disk_iops
  provisioned_throughput = var.data_disk_throughput
}

resource "google_compute_instance" "temp" {
  # checkov:skip=CKV_GCP_38: Google-managed encryption; a CSEK would put a raw key in tfvars or state
  name         = var.vm_name
  machine_type = var.machine_type
  zone         = var.gcp_zone
  hostname     = "${var.box_tag}.${var.gcp_project}.internal"
  tags         = [local.ssh_tag]
  labels       = local.labels

  boot_disk {
    initialize_params {
      image  = var.boot_disk_image
      size   = var.boot_disk_size_gb
      type   = var.disk_type
      labels = local.labels
    }
  }

  attached_disk {
    source      = google_compute_disk.data.id
    device_name = local.data_device_name
    mode        = "READ_WRITE"
  }

  # no public IP: outbound through Cloud NAT (05), inbound tcp/22 from IAP
  network_interface {
    subnetwork = google_compute_subnetwork.temp.id
    nic_type   = "GVNIC" # n4 and c4 take no other
  }

  metadata = {
    ssh-keys               = "${var.os_user}:${trimspace(file(pathexpand(var.ssh_public_key_file)))}"
    enable-oslogin         = "FALSE"
    block-project-ssh-keys = "TRUE"
  }

  # Temporary: Compute Engine itself stops the machine at end_time. Nothing on
  # the box has to run for it, and the disks stay until the step is removed.
  scheduling {
    termination_time            = var.end_time
    instance_termination_action = "STOP"
  }

  service_account {
    email  = google_service_account.temp.email
    scopes = ["cloud-platform"]
  }

  shielded_instance_config {
    enable_secure_boot          = true
    enable_vtpm                 = true
    enable_integrity_monitoring = true
  }

  allow_stopping_for_update = true

  # the alert exists before the cost does, and the way out before the first boot
  depends_on = [google_billing_budget.temp, google_compute_router_nat.temp]

  lifecycle {
    precondition {
      condition     = timecmp(var.end_time, plantimestamp()) > 0
      error_message = "REFUSED: end_time ${var.end_time} has passed, so the machine has stopped itself. Remove the box (do_temp_box), or set a later end_time in cnf."
    }
  }
}

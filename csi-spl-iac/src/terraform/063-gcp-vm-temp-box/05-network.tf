# The box's own VPC, as 060's: never the default network, never sat's.
resource "google_compute_network" "temp" {
  name                    = "${var.vm_name}-vpc"
  auto_create_subnetworks = false
}

resource "google_compute_subnetwork" "temp" {
  name                     = "${var.vm_name}-${var.gcp_region}"
  network                  = google_compute_network.temp.id
  region                   = var.gcp_region
  ip_cidr_range            = var.subnet_cidr
  private_ip_google_access = true

  log_config {
    aggregation_interval = "INTERVAL_10_MIN"
    flow_sampling        = 0.1
    metadata             = "EXCLUDE_ALL_METADATA"
  }
}

resource "google_compute_router" "temp" {
  name    = "${var.vm_name}-router"
  network = google_compute_network.temp.id
  region  = var.gcp_region
}

resource "google_compute_router_nat" "temp" {
  name                               = "${var.vm_name}-nat"
  router                             = google_compute_router.temp.name
  region                             = var.gcp_region
  nat_ip_allocate_option             = "AUTO_ONLY"
  source_subnetwork_ip_ranges_to_nat = "LIST_OF_SUBNETWORKS"

  subnetwork {
    name                    = google_compute_subnetwork.temp.id
    source_ip_ranges_to_nat = ["ALL_IP_RANGES"]
  }

  log_config {
    enable = true
    filter = "ERRORS_ONLY"
  }
}

# The ONE ingress rule: tcp/22 from Google IAP.
resource "google_compute_firewall" "ssh_iap" {
  name        = local.ssh_tag
  network     = google_compute_network.temp.id
  direction   = "INGRESS"
  target_tags = [local.ssh_tag]

  allow {
    protocol = "tcp"
    ports    = ["22"]
  }

  source_ranges = var.ssh_source_ranges
}

output "instance_name" {
  value = google_compute_instance.temp.name
}

output "end_time" {
  value = var.end_time
}

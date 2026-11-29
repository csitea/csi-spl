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
  description = "The environment: dev or prd (lde is local docker only, never terraform)."

  validation {
    condition     = contains(["dev", "prd"], var.env)
    error_message = "env must be dev or prd."
  }
}

variable "gcp_project" {
  type        = string
  description = "The GCP project id, csi-spl-<env>."
}

variable "gcp_region" {
  type        = string
  description = "The GCP region every resource of the spool lives in."
  default     = "europe-north1"
}

variable "service_name" {
  type        = string
  description = "The Cloud Run service, csi-spl-hub-<env> (cnf hub.service_name)."
}

variable "runtime_sa_account_id" {
  type        = string
  description = "account_id of the hub's runtime service account (cnf hub.runtime_sa_account_id)."
}

variable "image" {
  type        = string
  description = "The image the service runs: cnf hub.image.ref, <region>-docker.pkg.dev/<project>/<028 repository>/<name>:<tag>. Terraform owns it; a deploy is a new tag + apply."
}

variable "container_port" {
  type        = number
  description = "The port the hub listens on inside the container (cnf hub.cloud_run.port); Cloud Run passes it as $PORT."
  default     = 8080
}

variable "cpu" {
  type        = string
  description = "CPU limit (cnf hub.cloud_run.cpu)."
  default     = "1"
}

variable "memory" {
  type        = string
  description = "Memory limit (cnf hub.cloud_run.memory)."
  default     = "512Mi"
}

variable "min_instances" {
  type        = number
  description = "Minimum instances; milestones M1: 1 (cnf hub.cloud_run.min_instances)."
  default     = 1
}

variable "max_instances" {
  type        = number
  description = "Maximum instances; OQ-05: 1 in M1, so every box WS lands on one instance (cnf hub.cloud_run.max_instances)."
  default     = 1

  validation {
    condition     = var.max_instances >= 1
    error_message = "max_instances must be at least 1."
  }
}

variable "concurrency" {
  type        = number
  description = "Requests (each WS is one) per instance (cnf hub.cloud_run.concurrency)."
  default     = 1000
}

variable "timeout_seconds" {
  type        = number
  description = "Request timeout: the longest any request, a WS included, holds its instance (Cloud Run max 3600). Keep it above the hub's SPOOL_HUB_WS_MAX_LIFE (cnf hub.cloud_run.timeout_seconds, SPL-2252)."
  default     = 600

  validation {
    condition     = var.timeout_seconds >= 1 && var.timeout_seconds <= 3600
    error_message = "timeout_seconds must be 1..3600."
  }
}

variable "health_path" {
  type        = string
  description = "Startup + liveness probe path."
  default     = "/healthz"
}

variable "ingress" {
  type        = string
  description = "Who may reach the service at all (cnf hub.cloud_run.ingress). all since owner 2026-09-19 (csi-rel: Cloud Run domain mappings, no load balancer); internal-and-cloud-load-balancing was the M1 LB-only shape."

  validation {
    condition     = contains(["all", "internal", "internal-and-cloud-load-balancing"], var.ingress)
    error_message = "ingress must be all, internal or internal-and-cloud-load-balancing."
  }
}

variable "allow_unauthenticated" {
  type        = bool
  description = "Grant allUsers run.invoker. Boxes authenticate with their Ed25519 key on WS hello, not GCP IAM (OQ-06)."
  default     = true
}

variable "environment_variables" {
  type        = map(string)
  description = "The hub's runtime env, rendered from cnf hub.env (the published SPOOL_HUB_* names). Never a secret."
  default     = {}
}

variable "pdf_url" {
  type        = string
  description = "The topic PDF renderer's URL (cnf hub.pdf.url = step 031's service_uri, spec 183 7.1.6), passed to the hub as SPOOL_PDF_URL. \"\" (before 031 is applied) passes no SPOOL_PDF_URL."
  default     = ""

  validation {
    condition     = var.pdf_url == "" || can(regex("^https://[^/]+$", var.pdf_url))
    error_message = "pdf_url must be \"\" or https://<host> with no path (031's service_uri)."
  }
}

variable "pdf_timeout" {
  type        = string
  description = "The hub's wait for one render, a cold start included (cnf hub.pdf.timeout, spec 183 7.1.6), passed to the hub as SPOOL_PDF_TIMEOUT alongside SPOOL_PDF_URL. A Go duration of minutes and/or seconds (120s, 2m, 2m30s), above the renderer's 115 s cap and below the hub's 600 s request timeout."
  default     = "120s"

  validation {
    condition = var.pdf_timeout != "" && can(regex("^([0-9]+m)?([0-9]+s)?$", var.pdf_timeout)) && try(
      60 * try(tonumber(trimsuffix(regex("^([0-9]+m)?([0-9]+s)?$", var.pdf_timeout)[0], "m")), 0)
      + try(tonumber(trimsuffix(regex("^([0-9]+m)?([0-9]+s)?$", var.pdf_timeout)[1], "s")), 0) > 115
      && 60 * try(tonumber(trimsuffix(regex("^([0-9]+m)?([0-9]+s)?$", var.pdf_timeout)[0], "m")), 0)
      + try(tonumber(trimsuffix(regex("^([0-9]+m)?([0-9]+s)?$", var.pdf_timeout)[1], "s")), 0) < 600,
    false)
    error_message = "pdf_timeout must be a Go duration of minutes and/or seconds above 115s and below 600s (e.g. \"120s\", \"2m\")."
  }
}

variable "media_signed_url_host" {
  type        = string
  description = "The host a Qto media file's GCS V4 signed URL names (cnf hub.media.signed_url_host, spec 190 C9), passed to the hub as SPOOL_HUB_MEDIA_SIGNED_URL_HOST; the WUI CSP reads the same cnf row. \"\" passes none (the hub then signs on the GCS client's own endpoint)."
  default     = ""

  validation {
    condition     = var.media_signed_url_host == "" || can(regex("^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$", var.media_signed_url_host))
    error_message = "media_signed_url_host must be \"\" or a bare lower-case host (no scheme, port, path or wildcard)."
  }
}

variable "cost_labels_translate_url" {
  type        = string
  description = "The Cloud Translation v3 parent the hub drafts cost labels with (spec 123 16.6.3, row L3w): cnf env.cost.labels_translate_api_base + /projects/<gcp_project>/locations/<labels_translate_location>, passed as SPOOL_HUB_COST_LABELS_TRANSLATE_URL. \"\" passes none of the three translate vars (the hub answers 503 translate_unavailable)."
  default     = ""

  validation {
    condition     = var.cost_labels_translate_url == "" || can(regex("^https://[^/]+/.*/projects/[a-z0-9-]+/locations/[a-z0-9-]+$", var.cost_labels_translate_url))
    error_message = "cost_labels_translate_url must be \"\" or https://<host>/<version>/projects/<project>/locations/<location>."
  }
}

variable "cost_labels_translate_timeout" {
  type        = string
  description = "The hub's wait for one translateText call (cnf env.cost.labels_translate_timeout_s), passed as SPOOL_HUB_COST_LABELS_TRANSLATE_TIMEOUT with the url. A Go duration in whole seconds, 1s..60s."
  default     = "8s"

  validation {
    condition     = can(regex("^[0-9]+s$", var.cost_labels_translate_timeout)) && try(tonumber(trimsuffix(var.cost_labels_translate_timeout, "s")) >= 1 && tonumber(trimsuffix(var.cost_labels_translate_timeout, "s")) <= 60, false)
    error_message = "cost_labels_translate_timeout must be <n>s with 1 <= n <= 60 (e.g. \"8s\")."
  }
}

variable "cost_labels_translate_daily_chars" {
  type        = number
  description = "The hub's daily character cap for translateText, per process and UTC day (cnf env.cost.labels_translate_daily_chars), passed as SPOOL_HUB_COST_LABELS_TRANSLATE_DAILY_CHARS with the url. 0 = no cap."
  default     = 200000

  validation {
    condition     = var.cost_labels_translate_daily_chars >= 0 && floor(var.cost_labels_translate_daily_chars) == var.cost_labels_translate_daily_chars
    error_message = "cost_labels_translate_daily_chars must be a whole number >= 0."
  }
}

variable "secret_environment_variables" {
  type        = map(string)
  description = "env var -> Secret Manager secret id (cnf hub.secret_env); injected at its secret_versions pin."
  default     = {}
}

# Cloud Run radar step 6 (SPL-2251): never `latest`. A revision reads the
# version named here, so a version added out of band changes nothing until the
# pin is raised in cnf and 030 is applied (rotation:
# csi-spl-doc/doc/md/secret-rotation.md).
variable "secret_versions" {
  type        = map(string)
  description = "Secret Manager secret id -> the version number the hub injects (cnf hub.secret_versions)."
  default     = {}

  validation {
    condition     = alltrue([for v in values(var.secret_versions) : can(regex("^[1-9][0-9]*$", v))])
    error_message = "secret_versions values must be version numbers (1, 2, ...), never latest."
  }
}

variable "cloud_sql_instance_name" {
  type        = string
  description = "The 040 instance (cnf steps.040-cloud-sql-postgres.instance_name), mounted at /cloudsql."
}

variable "files_bucket_name" {
  type        = string
  description = "The 050 bucket (cnf steps.050-gcs-files.files_bucket_name); the runtime SA gets objectUser on it."
}

variable "auth_secret_ids" {
  type        = list(string)
  description = "Secret Manager ids of the sign-in + mail secrets (cnf env.auth.social.secret_env + env.mail.secret_env values). 030 creates each as an empty slot; versions are added out of band."
  default     = []
}

variable "deletion_protection" {
  type        = bool
  description = "google_cloud_run_v2_service.deletion_protection (cnf hub.cloud_run.deletion_protection). true in the committed config; flipped false through cnf ONLY for a destroy run, then back to true (owner, 2026-09-19)."
  default     = true
}

variable "github_app_key_secret_id" {
  type        = string
  description = "Secret Manager id of the GitHub App private key (cnf env.docs.repo_edit.secret_env.SPOOL_GITHUB_APP_KEY, spec 075 repo-edit). 07 imports the existing slot and grants the runtime SA read; the version is added out of band (do_spl_gh_app_key_put)."

  validation {
    condition     = can(regex("^[A-Za-z0-9_-]+$", var.github_app_key_secret_id))
    error_message = "github_app_key_secret_id must be a Secret Manager secret id."
  }
}

variable "vendor_keys_pepper_version" {
  type        = string
  default     = ""
  description = "Pinned version of the vendor key pepper (cnf hub.secret_versions), mounted at the path in env SPOOL_HUB_VENDOR_KEYS_PEPPER_FILE. Empty while cnf vendor_keys.inject is not true: no volume."

  validation {
    condition     = can(regex("^([1-9][0-9]*)?$", var.vendor_keys_pepper_version))
    error_message = "vendor_keys_pepper_version must be a version number or empty."
  }
}

variable "vendor_keys_pepper_secret_id" {
  type        = string
  description = "Secret Manager id of the vendor key fingerprint pepper (cnf env.vendor_keys.pepper_secret, spec 159). Step 057 owns the slot and the runtime SA's read on it. 04 mounts it as a file while vendor_keys_pepper_version is set."

  validation {
    condition     = can(regex("^[A-Za-z0-9_-]+$", var.vendor_keys_pepper_secret_id))
    error_message = "vendor_keys_pepper_secret_id must be a Secret Manager secret id."
  }
}

# SPL-4298: 04 reads the live service to pick the revision name. The data
# source fails on a service that does not exist, so the very first create of
# an estate sets this false (TF_VAR_service_exists=false) for that one apply.
variable "service_exists" {
  type        = bool
  description = "The hub service already exists in the project (every apply but an estate's first create)."
  default     = true
}

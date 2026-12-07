# The hub's Postgres (spec 007 US4 / FR-005): Cloud SQL, spool schema only.
# The schema is NOT terraform: it is csi-spl-rdb's SQL, applied by the hub's
# Go migrator (`spool migrate`), locally by csi-spl-orc do_setup_app_inf and
# against Cloud SQL only with the owner's go.
#
# NO DATABASE USER AND NO PASSWORD HERE, deliberately. A google_sql_user with
# a password (or a random_password feeding one) writes that password into the
# state bucket in clear -- the same reason 020 does not mint the relay SA key.
# The hub's user and the DSN built from it are created out of band by the
# owner, and the DSN is added as a VERSION of the secret slot below:
#   gcloud sql users create <user> --instance=<instance_name> --password=... --account=...
#   printf %s 'postgres://<user>:<pw>@/<db>?host=/cloudsql/<connection_name>' |
#     gcloud secrets versions add <dsn_secret_id> --data-file=- --account=...
# 030 mounts the instance's unix socket at /cloudsql and injects the secret as
# SPOOL_HUB_DB_DSN.
#
# 017 T029: that injected DSN is the hub's RUNTIME login (cnf hub.db_user),
# which owns nothing. The schema OWNER (cnf hub.db_owner_user) runs `spool
# migrate`; its DSN sits in the second slot below, which only the per-env SA
# reads (csi-spl-orc do_spl_db_bootstrap, do_spl_db_owner_split).
resource "google_sql_database_instance" "hub" {
  name             = var.instance_name
  project          = var.gcp_project
  region           = var.gcp_region
  database_version = var.database_version

  deletion_protection = var.deletion_protection

  settings {
    tier                        = var.tier
    edition                     = "ENTERPRISE"
    availability_type           = var.availability_type
    disk_type                   = "PD_SSD"
    disk_size                   = var.disk_size_gb
    disk_autoresize             = true
    deletion_protection_enabled = var.deletion_protection

    # SPL-2161 (radar step 2, trivy GCP-0017): the public IP stays, on
    # purpose. Every client but the hub runs OUTSIDE Google's network - the
    # GitHub-hosted runners of wf 20 (migrate before each roll), 45 (backup
    # verify, restore check) and 49 (restore drill), and the boxes'
    # owner-gated orc actions - and reaches the instance only through the
    # Cloud SQL Auth Proxy over this IP; a private-IP-only instance cuts all
    # of them off. NO authorized network (measured dev + prd 2026-10-19:
    # none), so a raw Postgres client cannot connect at all; the way in is
    # the Cloud SQL connector (Cloud Run's /cloudsql socket, the Auth Proxy),
    # which authenticates with IAM (roles/cloudsql.client) and encrypts.
    # connector_enforcement REQUIRED (cnf) makes that the ONLY way in, even
    # if someone adds an authorized network by hand.
    # Plan: csi-spl-doc/specs/007-spool-hub-api-infra/radar-step2-sql-private-ip.md
    connector_enforcement = var.connector_enforcement

    ip_configuration {
      ipv4_enabled = true
      ssl_mode     = "ENCRYPTED_ONLY"
    }

    backup_configuration {
      enabled                        = var.backup_enabled
      point_in_time_recovery_enabled = var.backup_enabled
      start_time                     = "01:00"
    }

    # r17-10 (SPL-7411): pgaudit writes DDL and role changes (CREATE, ALTER,
    # DROP, GRANT, REVOKE, CREATE ROLE) to Cloud Logging, so a schema or
    # privilege change on the hub's DB leaves a trail. Never read, write or
    # log_statement=all: those log query values and PII (02-variables.tf
    # refuses them). cloudsql.iam_authentication readies IAM database users.
    # The flags come from cnf; the apply waits for the owner's go.
    dynamic "database_flags" {
      for_each = var.database_flags
      content {
        name  = database_flags.key
        value = database_flags.value
      }
    }

    # SPL-7294: the window is per env (cnf), dev's a day before prd's, so a
    # mandatory Google update lands on dev first (dev leads prd).
    maintenance_window {
      day  = var.maintenance_window_day
      hour = var.maintenance_window_hour
    }

    # Query Insights (spec 029 D1, owner go 2026-09-21). WHY: measured on both
    # envs 2026-09-21, there are NO per-statement timings at all -
    # pg_stat_statements is available but NOT installed, and installing it
    # needs a flag that RESTARTS the instance. Insights is the additive,
    # no-restart half of that answer, so it goes first and 029 keeps
    # pg_stat_statements as the owner-gated next step.
    #
    # record_client_address and record_application_tags stay OFF: neither is
    # needed to find a slow query, and both widen what the panel stores about
    # callers. Cloud SQL normalises the query text (literals are replaced
    # before storage), which is why the string length below is a shape budget
    # and not a data budget.
    dynamic "insights_config" {
      for_each = var.query_insights_enabled ? [1] : []
      content {
        query_insights_enabled  = true
        query_string_length     = var.query_insights_string_length
        query_plans_per_minute  = var.query_insights_plans_per_minute
        record_application_tags = false
        record_client_address   = false
      }
    }

    user_labels = {
      org  = var.org
      app  = var.app
      env  = var.env
      role = "hub-db"
    }
  }
}

resource "google_sql_database" "spool" {
  name     = var.database_name
  project  = var.gcp_project
  instance = google_sql_database_instance.hub.name
}

# The empty slot for the hub's DSN. No google_secret_manager_secret_version:
# a version resource puts the secret value into state.
resource "google_secret_manager_secret" "hub_db_dsn" {
  project   = var.gcp_project
  secret_id = var.dsn_secret_id

  replication {
    user_managed {
      replicas {
        location = var.gcp_region
      }
    }
  }

  labels = {
    org  = var.org
    app  = var.app
    env  = var.env
    role = "hub-db-dsn"
  }
}

# 017 T029: the empty slot for the schema OWNER's DSN. Never referenced by
# 030: the hub's runtime SA gets no accessor on it, so a hub compromise does
# not reach the login that could ALTER ... NO FORCE ROW LEVEL SECURITY.
resource "google_secret_manager_secret" "hub_db_owner_dsn" {
  project   = var.gcp_project
  secret_id = var.owner_dsn_secret_id

  replication {
    user_managed {
      replicas {
        location = var.gcp_region
      }
    }
  }

  labels = {
    org  = var.org
    app  = var.app
    env  = var.env
    role = "hub-db-owner-dsn"
  }
}

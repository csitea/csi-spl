# The hub DB's maintenance window: dev a day before prd, SPL-7294

**Decision (owner HUM-10, t1 2776bfa4, poll 5bca4319, msg 3be619be):**
"Steps 2 + 3 + 4: dev first, check the other 4 projects, watch". Step 2:
move dev's window to Saturday 03:00Z, so a mandatory Google update patches
dev a day before prd. That answer is the go for the dev apply only, and only
for a plan whose sole change is dev's maintenance window.

## 1. Why

Google's mandatory Cloud SQL update (notice of 2026-12-04) runs in each
instance's configured window between 2026-12-11T08:00Z and
2026-12-19T07:59Z; the window can be changed until 2026-12-11T07:59Z.
Measured before this change (gcloud, each env's SA): both `csi-spl-dev-pg`
and `csi-spl-prd-pg` had day 7 hour 3 (Sunday 03:00Z), no deny period. Same
window = no dev-first proof: both envs would take the update in the same
hour. With dev on Saturday, a broken update shows on dev a day before it
reaches prd (dev leads prd, developer guide 2.1.4).

## 2. Where it lives

| | value | where |
|---|---|---|
| prd (and the default) | day 7, hour 3 (Sunday 03:00Z) | `csi-spl-cnf/csi-spl/all.env.yaml`, `steps.040-cloud-sql-postgres.maintenance_window_{day,hour}` |
| dev | day 6, hour 3 (Saturday 03:00Z) | `csi-spl-cnf/csi-spl/dev.env.yaml`, same step, `maintenance_window_day` |
| terraform | `var.maintenance_window_day` / `_hour` (1 = Monday .. 7 = Sunday, UTC) | `csi-spl-iac/src/terraform/040-cloud-sql-postgres/03-cloud-sql.tf` |

Rendered by `ENV=<env> ./run -a do_tpl_gen` into each env's
`040-cloud-sql-postgres.vars.tfvars`; `tf-steps-render-and-validate.tst.sh`
holds dev = 6/3, prd = 7/3 and the `var.` wiring.

## 3. Applying it

Plan both envs (`cd csi-spl-orc && ENV=<env> STEP=040-cloud-sql-postgres
make do-tf-plan`): prd shows no change, dev shows only
`settings.maintenance_window.day 7 -> 6`. Dev is applied after the
orchestrator checks that plan (`make do-provision`, dev only). prd is not
applied: its value does not change.

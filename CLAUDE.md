# csi-spl — "the spool"

One git repository (`github.com/csitea/csi-spl`, trunk `master`) for the spool:
the agent-messaging hub, its box CLI and web UI, and the GCP estate that runs
them.

| dir | holds |
|---|---|
| `csi-spl-api` | Go module (`src/go/spool-hub-api`) for spool box CLI, MCP server, and Cloud Run hub API |
| `csi-spl-wui` | Nuxt 3 + TypeScript Slack-like WUI (M3). lde is `pnpm dev`; ship is `nuxt generate` to Firebase Hosting (terraform steps `016`, `019`). Hub API stays on Cloud Run. |
| `csi-spl-iac` | `./run` actions (GCP project bootstrap, the csi-rel `gcp-*` and `tf-*` actions, `do_provision`) and the terraform steps |
| `csi-spl-orc` | Local dev orchestration (`lde`), the terraform infra stack (`make do-setup-app-inf`: `con-csi-csi-spl-{tf-runner,tpl-gen,conf-validator}`) and its `make do-tf-*` targets, test DB, test dispatch |
| `csi-spl-cnf` | `csi-spl/<env>.env.yaml`, the single source of truth; tpl-gen renders `csi-spl/<env>/tf/*.tfvars` from it |
| `csi-spl-doc` | `doc/md/csi-spl.feature.md` — start there |
| `csi-spl-polyglot` | the language-learning tables page (Vue 3 + Vite, static, to be served at `/polyglot`): `csi-spl-doc/specs/213-polyglot-app/spec.md`; tests: `pnpm test` |
| `csi-spl-rdb` | the hub's Postgres schema: ordered, forward-only DDL in `csi-spl-rdb/src/sql/postgres/spool-hub/` |
| `csi-spl-utl` | box upkeep `./run` actions (`src/bash/run/`): disk sweep and guard (`do_sweep_workdirs`), health checks, log rotation, orphan and container reaping |
| `csi-spl-dat` | README only, until it has content |
| `tpl-gen/` | git-ignored sibling clone, pinned by `csi-spl-iac/cnf/tpl-gen.ref` |

## Environments

`dev` and `prd` only. GCP projects `csi-spl-dev` / `csi-spl-prd`, region
`europe-north1`. The org (`env.gcp.gcp_org_id`) and the owner account
(`env.gcp.gcp_account_owner_email`) are cnf in
`csi-spl-cnf/csi-spl/all.env.yaml` (an env file may override), and the ONLY
place those literals live; `GCP_ORG_ID` / `GCP_FOLDER_ID` still override the
org. The billing account stays an **environment variable that fails fast**
(`GCP_BILLING_ACCOUNT_ID`) — never commit it.

### Service accounts only, per environment (owner rule 2026-09-19)

> "once the service account keys are provisioned, then you should be using
> only the service accounts per environment for everything. You should not be
> using the owner account." — "You should be using the service account keys."

- Every shell wrapper resolves the identity once via `do_gcp_account` /
  `do_gcp_pin_account`: `ACCOUNT` > `GCP_ACCOUNT` > the per-env project SA
  from its key `~/.gcp/.csi/key-csi-spl-<env>.json` (its `client_email`,
  activated in a throwaway `CLOUDSDK_CONFIG`) > **refuse**. No fallback to
  the owner account, and never to the active gcloud account.
- `gcp_account_owner_email` is read ONLY by the human bootstrap gcp-000..004
  (`do_gcp_pin_bootstrap_account`), which mints those keys, and only while no
  key exists yet.
- Nothing writes the shared `~/.config/gcloud`; `--account` on every call.
- A key that lacks a permission is reported, never worked around with the
  owner account.
- Gate: `csi-spl-iac/src/bash/tests/gcloud-account-pinned.tst.sh`.

### Nothing ad hoc: every infra step is a named action (owner rule 2026-09-19)

Every infra step is a named `./run` action that lands with its test in the
same commit, then runs through that action; infra actions live in
`csi-spl-iac`, local orchestration in `csi-spl-orc`. The naming and the
dispatch: [developer guide, coding
standards](csi-spl-doc/doc/md/developer-guide.md#ws-doc-5396f07f-c552-4cc4-a2e1-f4d29d060d43) section 2.4. Terraform: below.

## Rules specific to this repo

- **Rebase every 5 minutes until merged** (owner, 2026-12-28, msg `f02ac0f0`:
  "Rebase must happen every 5 minutes for every branch, rebase from the master").
  Every branch with commits not on master, working, waiting, in review, on hold
  or paused, is rebased onto origin/master every 5 minutes UNTIL IT IS MERGED,
  and once more right before every push: a plain rebase, no test run and no push
  because of it; on a conflict, abort and report. Full text:
  [29-rebase-every-5-min.md](csi-spl-orc/src/bash/features/spool-install/assets/claude/claude-md/29-rebase-every-5-min.md).
- **Nothing mutates GCP without the owner.** `gcloud projects create`, a
  billing link, an IAM change and `terraform apply` each need an explicit go.
  The gcp-000..004 bootstrap is a dry run unless `DRY_RUN=0`. The destructive
  `gcp-*` actions (project delete, SA delete, apis disable, lb cleanup) are
  never run without the owner's go for that call.
- **Terraform runs only in the tf-runner container, never on the host**
  (csi-rel's path, flow map: `csi-spl-doc/specs/007-spool-hub-api-infra/csi-rel-flow-map.md`).
  From the main checkout: `cd csi-spl-orc && ENV=<env> STEP=<step> make do-tf-plan`,
  then `make do-provision` with the owner's go. `do_tf_init` sets
  `GOOGLE_APPLICATION_CREDENTIALS` to the project key
  `~/.gcp/.csi/key-csi-spl-<env>.json`. Tfvars are rendered with
  `make do-generate-config-for-step` (conf-validator, then tpl-gen).
  - **Dev always equals or leads prd**: a prd apply is refused while dev
    has pending changes for that step (`ENV_ORDER_OVERRIDE=<owner msg id>`
    for an emergency). The rule and its checks:
    [fleet-rules-index.md](csi-spl-doc/doc/md/fleet-rules-index.md) section 2.
  - **One run per env + step at a time**: `do_tf_init` wipes
    `csi-spl-iac/bin/csi/spl/<env>/<step>` first, so two concurrent runs on
    the same env and step break each other.
  - **One infra stack per box**, mounting the tree that last ran
    `make do-setup-app-inf` (which does `down --rmi all`). Run it only from
    the main checkout, and not while someone is applying.
- **Every gcloud call carries `--account`, or runs under a throwaway
  `CLOUDSDK_CONFIG`.** The box's `~/.config/gcloud` is shared by every agent;
  never `gcloud config set` anything in it.
- **No key in git, in terraform state or in a log.** A service account key is
  minted out of band; terraform never creates it. One exception, the owner's
  (HUM-10, #laskut f655b326, msg 8d767855): the billing SA's key is made by
  step `002-gcp-billing-sa` and written to the applying user's
  `~/.gcp/.csi/key-csi-spl-billing.json` (mode 0600). Its private key is
  therefore in that step's state, `gs://csi-spl-all-tfstate/terraform/002-gcp-billing-sa`,
  readable by csi-spl-all's owners and editors; never in git, an output or a
  log. Every other key stays out of terraform.
- Tests: `bash csi-spl-iac/src/bash/tests/run-all-tests.sh`. Keep them green.
- **Run the cheap gate for the tree you touched, before you push.** Measured
  2026-09-21 (`csi-spl-doc/specs/016-spool-testability/ci-gate-reliability-2026-09-21.md`):
  42 red runs that day were SIX defects — each one red for the 5..20 minutes
  and the 4..12 other pushes that landed before its lane fixed it. Every one of
  them was catchable locally in under a minute:

  | you touched | run first |
  |---|---|
  | anything at all | `cd csi-spl-iac && ./run -a do_check_dist_hygiene` (~1 s) |
  | `csi-spl-cnf/**`, a tfvars, an image tag | `ENV=<env> ./run -a do_tpl_gen` then `git diff --exit-code` |
  | `csi-spl-wui/**` | `pnpm run typecheck` |
  | `csi-spl-wui/**`, anything the browser renders | `BASE_URL=<generated bundle> pnpm run test:e2e` — typecheck does not drive Chrome |
  | `csi-spl-api/**` | `bash csi-spl-api/src/bash/tests/run-all-tests.sh` |
  | any `.sh`, workflow, Dockerfile, wui `.mjs/.js`, `.yml/.json` | `./run -a do_check_pre_push_lint` (seconds; the scanners below, touched files only) |

  **Lint parts** (CI's scanners on touched files): `cd csi-spl-iac && ./run -a do_check_pre_push_lint`.
  Parts table, tools, weekly scan: [pre-push-gate.md](csi-spl-doc/doc/md/pre-push-gate.md).

  The pre-push HOOK runs `do_check_pre_push` FAST: touched parts only, cached
  verdicts, slow parts in CI ([pre-push-gate.md](csi-spl-doc/doc/md/pre-push-gate.md)).
  A store, auth or migration change adds the Postgres tests by itself (part `api-pg`, same page, 1.5).

  Pushing onto a red trunk is NOT the thing to avoid — that just serialises the
  fleet and punishes lanes that did nothing. Landing the red is.
- **A control that has to turn trunk red belongs on a throwaway branch**
  (`gh workflow run <file> --ref <branch>`), not on trunk. In the run list a
  deliberate plant is indistinguishable from a defect, and the next person to
  read that list spends an hour proving it was intentional.
- What is red lately, per JOB rather than per run:
  `cd csi-spl-iac && CI_GATE_RUNS=100 CI_GATE_SIGNATURES=1 ./run -a do_report_ci_gate`.
  Counted per run, one bad line reads as twelve broken pipelines.
- **A speed-up starts with a measurement**, not a fix: time the real waiting,
  count the cost with a trace, guard it with a counting test. See
  [lesson-speed-up-measure-first.md](csi-spl-doc/doc/md/lesson-speed-up-measure-first.md).
- **Spool posts are markdown, no fence needed** (owner, 2026-09-26, SPL-975):
  the one rule is `csi-spl-doc/doc/help/how-to-post.md`; point to it, never
  restate it.
- **Never roll the version by hand** (owner, 2026-09-27: "we should have been
  at 1.3 by now"). Every hub (20) and WUI (30) deploy mints its commit's
  version with `do_release_version`: a `v<X.Y.Z>` git tag, one odometer step
  past the highest tag, claimed by pushing it (the remote is the lock). The hub
  image tag, `/version` and the WUI footer + `build.json` all show it.
  `.version` = cnf `hub.image.tag` is only the FLOOR: raise it (all 10 files,
  still 0-9 digits) only for a deliberate jump such as 2.0.0. What is live:
  `git ls-remote --tags origin 'v*'`.
- Commits: `Yordan Georgiev <yordan.georgiev@csitea.net>`, as author and
  committer; the other commit rules: [developer guide, coding
  standards](csi-spl-doc/doc/md/developer-guide.md#ws-doc-5396f07f-c552-4cc4-a2e1-f4d29d060d43) section 2.9.
- **Agent ceiling: 40 concurrent agent windows**, the **data rule** (who may
  take secrets) and the **language rule** (no multilingual text ships without
  a language check, and that check is Google Cloud Translation,
  `do_spl_lang_review_gct`; agy optional, owner msg 36b3ff7f) are
  fleet-wide: their one home is the global CLAUDE.md section "Spawn an
  agent", source
  `csi-spl-orc/src/bash/features/spool-install/assets/claude/claude-md/20-spawn-an-agent.md`
  (the count command is there and in each launcher's section 1.1). Agent ids:
  [spec 061 section 0](csi-spl-doc/specs/061-agent-id-rename/spec.md#0-the-marker-the-old-form-ends-2026-10-03).
- **The delivery flow every lane follows** (each node, who runs it, entry and
  exit criteria, the only allowed transitions):
  [AGENTS_WORKFLOW.md](csi-spl-doc/doc/md/AGENTS_WORKFLOW.md), generated from
  the delivery graph (spec 211); never edit its version line, dot block or
  table by hand: `cd csi-spl-orc && ./run -a do_delivery_graph_export`.
- **A Chromium window signed in as the owner stays open and signed in**
  (owner, 2026-12-28, msgs `43701d51`, `12b1f2bc`): no agent signs out of it,
  closes it, restarts it or replaces its profile, also when its own task ends;
  it stays for the next agent as long as its box is up. Before a site needs
  the owner's sign-in, look for the running signed-in window and attach to it;
  ask the owner to sign in only when there is none.
- **Every fleet rule source and its one home:**
  [fleet-rules-index.md](csi-spl-doc/doc/md/fleet-rules-index.md). A rule lives
  in one place, the others point to it; `./run -a do_check_fleet_rules_drift`
  (csi-spl-orc, also in the pre-push hygiene part) fails when two copies of a
  pinned fact disagree, or when this file or `AGENTS.md` names a path, action,
  make target, spec folder or terraform step that is not on the tree, or the
  dir table above has no row for a top-level `csi-spl-*` dir.

# Hub secrets: pinned versions and rotation

SPL-2251, Cloud Run radar step 6. The hub's Cloud Run service reads each
Secret Manager secret at a **pinned version number**, never `latest`.

## 1. Where the pin lives

- cnf `env.hub.secret_versions` in `csi-spl-cnf/csi-spl/<env>.env.yaml`:
  secret id -> version number, one row per secret the hub injects.
- `ENV=<env> ./run -a do_tpl_gen` renders `secret_versions` into
  `csi-spl-cnf/csi-spl/<env>/tf/030-cloud-run-hub.vars.tfvars`, for the
  injected secrets only.
- Step 030 (`04-cloud-run-service.tf`) injects
  `lookup(var.secret_versions, <secret>)`. A precondition fails the plan when
  an injected secret has no pin; `02-variables.tf` refuses a pin that is not a
  number.
- The hub deploy (wf 20, `do_deploy_hub`) changes only the image, so a deploy
  keeps the pins. Only a 030 apply moves them.
- Test: `csi-spl-iac/src/bash/tests/hub-secret-versions-030.tst.sh`.

Why: with `latest`, every new instance resolves the newest version when it
starts. A version added out of band reaches instances one by one as they scale
or restart, so two instances can run with two values, and nobody chose the
moment. A pin makes the switch one reviewed apply, with one revision to roll
back to.

## 2. Rotating one secret

`do_spl_secret_rotate` (csi-spl-iac, SPL-2657) walks these steps for one
secret and refuses a step out of order. `ROTATE_STEP=status` (the default)
prints the newest enabled version, the cnf pin and the live hub pin, and names
the next step:
`cd csi-spl-iac && ENV=<env> SECRET=<id> ./run -a do_spl_secret_rotate`.
Test: `csi-spl-iac/src/bash/tests/spl-secret-rotate.tst.sh`.

1. **Add the new version** with the secret's seed action; `status` names it
   per secret (for example `do_spl_mail_secret_seed`,
   `do_spl_payment_secret_seed`, `do_spl_gh_app_key_put`). The session key,
   the box-wui key and the DB DSN have no rotating seed action yet: their
   version is added by hand. The hub still reads the old pin: nothing changes
   yet.
2. **Raise the pin**: `ROTATE_STEP=pin DRY_RUN=0` sets cnf
   `hub.secret_versions` to the newest enabled version (it refuses when that
   is not above the pin) and runs `do_tpl_gen`; commit both.
3. **Apply 030**, dev first, then prd, with the owner's go:
   `cd csi-spl-orc && ENV=<env> STEP=030-cloud-run-hub make do-tf-plan`, then
   `make do-provision`. Cloud Run makes a new revision that reads the new
   version; the old revision still reads the old one.
4. **Prove it**: `ROTATE_STEP=verify` checks that the live hub reads the cnf
   pin and its newest revision is Ready; `do_check_hub_deploy` and `/version`
   answer, and the hub logs show no secret-access error.
5. **Disable the old version**: `ROTATE_STEP=disable`, which runs
   `do_spl_secret_version_disable_old` (dry run first, then `DRY_RUN=0`). It
   refuses while the hub still pins the version it would disable.

Undo before step 5: lower the pin and apply 030 again, or route traffic back
to the previous revision. Undo after step 5:
`gcloud secrets versions enable <n> --secret=<id> --project=<project>` first.

## 3. What breaks if a pinned version is disabled first

Cloud Run resolves an env-var secret when an instance **starts**. A disabled
or destroyed pinned version:

- does not stop instances already running: the value is already in their
  environment;
- makes every new instance fail to start (scale-out, a crashed instance, the
  min-instance replacement), and a new revision (a deploy, a 030 apply) never
  becomes ready.

So the hub keeps serving on its warm instances and then fails at the next
start. That is why step 5 comes last, and why
`do_spl_secret_version_disable_old` reads the live service first. `latest`
does not avoid it: disabling the newest version breaks `latest` the same way.

## 4. Rotation schedule (owner approved: poll c5bf2101, answer A, 2026-10-20)

cnf `env.secrets.max_age_days.per_secret` (all.env.yaml) holds a max age in
days for each secret the hub pins; it beats the class value
`secret_version` (90 days, SPL-1945). `do_spl_secret_age_report` shows each
secret's max age and flags it `OVER` past it (exit 1). A test keeps the list
equal to the secrets pinned in dev and prd.

| secret | max age, days | how a new version is made |
|---|---|---|
| `csi-spl-hub-db-dsn` | 90 | new password for the hub DB user in Cloud SQL, then the new DSN as a version |
| `csi-spl-hub-auth-session-key` | 180, or on a leak | 48 random bytes; signs every session out (one key, no key ring) |
| `csi-spl-hub-auth-{google,facebook,linkedin}-client-secret` | 180, or when the IdP rotates | at the IdP, then `do_spl_auth_idp_secret_seed` |
| `csi-spl-hub-marketing-linkedin-client-{id,secret}` | 180 | at LinkedIn, the pair together |
| `csi-spl-hub-mail-smtp-password` | 180 | a new app password, then `do_spl_mail_secret_seed` |
| `csi-spl-hub-stripe-secret-key` | 180 | roll at Stripe, then `do_spl_payment_secret_seed` |
| `csi-spl-hub-stripe-webhook-secret` | 365 | roll the endpoint's secret at Stripe |
| `spool-hub-github-app-key` | 180 | a new key in the GitHub App, then `do_spl_gh_app_key_put` |
| `csi-spl-hub-vendor-key-pepper` | 90, the class value | no rotation action exists yet (`do_spl_vendor_key_pepper_put` adds only the first version). A new version changes every stored vendor key fingerprint. The hub reads it as a volume file, not an env secret, so `do_spl_secret_rotate` does not see its live pin |
| `csi-spl-hub-wui-key` | 365, or on a leak | spec 014 `contracts/wui-dispatch.md` section 2.3: the boxes trust its public key, so a box rollout too |

### 4.1 Why no secret rotates by itself

Secret Manager's own rotation schedule (`rotation` + `topics` on a secret)
only publishes a message to a Pub/Sub topic when a rotation is due; a
rotator subscribed to it would still have to add the version, and the pin
move is a 030 apply that waits for the owner's go. Nine of the thirteen
secrets are made at a third party (IdPs, LinkedIn, Stripe, the mail
provider, GitHub), where no rotator can reach. So the schedule lives in cnf and the age report
reads it; no Pub/Sub topic, service agent or rotator is built, and the
project has no Pub/Sub API enabled (cnf `steps.001-enable-gcp-services`).
The four made here (DB DSN, session key, box-wui key, vendor key pepper)
could get a rotator later; each needs a seed action that adds a version
first, the box-wui key a box rollout too, and the pepper changes every stored
fingerprint.

## 5. SPL-1945 build order

The owner's six answers (t1 fee9a38d, msg 4b8250d9): max ages GCP SA keys
30 d, DB and session 90 d, vendor and payment 180 d, seat logins on re-login
(Q1); the prd project key first, with a short pause of that box's prd actions
until the new key is proven on both boxes and in CI (Q2); unused credentials
removed only after their dry-run list is shown to the owner (Q3); one
fine-grained GitHub token per box (Q4); root and desk box keys rehearsed on
dev, then prd one workspace at a time, new key before old (Q5); secret reading
moves to one dedicated user (Q6). One row per rotation, in build order. Every
step that mints a key, changes IAM or Secret Manager, or touches prd needs the
owner's go for that step.

| # | rotation | named action | owner gate | proof |
|---|---|---|---|---|
| 1 | per-env project SA key, prd first (Q2) | `do_gcp_sa_key_rotate` (csi-spl-iac, built: 5.1); the copy to the other box `do_box_copy_gcp_key FORCE=1` (csi-spl-orc) | key mint and key delete: owner go per step, prd per step | `ROTATE_STEP=prove` proof id on both boxes + a green CI run on the new key, then `status` shows one key |
| 2 | unused credentials: dry-run list (Q3) | `do_spl_secret_unused_list` (csi-spl-iac, read-only, SPL-2896): the SA keys, empty secret containers, GitHub token files and seat credential backups, each with its verdict and evidence; removal is a second step | the list is shown to the owner before anything is removed; each removal (IAM / Secret Manager / GitHub) is owner go | the list, then the same list empty |
| 3 | one fine-grained GitHub token per box (Q4), except the owner's own machines, which share one (5.2) | `do_gh_box_token_put` (stdin only) + `do_gh_box_token_check` (read-only) (csi-spl-iac, SPL-2897: 5.2); the org-wide token goes in row 2 | a GitHub token is minted by the owner | each box's `gh api` call answers with its own token; the old token revoked |
| 4 | DB passwords: `csi-spl-hub-db-dsn`, 90 d | `do_spl_secret_rotate` (section 2); the new password + DSN version still by hand, a seed action to build | Cloud SQL user change, Secret Manager version, 030 apply: owner go each | `ROTATE_STEP=verify`, `do_check_hub_deploy`, `do_spl_secret_age_report` exit 0 |
| 5 | vendor and payment keys, 180 d | the seed actions of section 4, then `do_spl_secret_rotate` | made at the vendor by the owner; 030 apply owner go | `ROTATE_STEP=verify`, the age report shows none `OVER` |
| 6 | root and desk box keys (Q5) | to build: a box-key rotate action, new key before old | rehearsal on dev; prd one workspace at a time, owner go per workspace | each workspace's desk answers on the new key before the old one is removed |
| 7 | one dedicated secret-reading user (Q6) | design row first (its own spec), no action yet | the design is the owner's to accept | the design's own tests |

### 5.1 Rotating the per-env project SA key (row 1)

`do_gcp_sa_key_rotate` (csi-spl-iac, SPL-2735) walks one rotation of
`$HOME/.gcp/.<org>/key-<project>.json` (the key `do_gcp_account` reads) and
refuses a step out of order. It runs as that key's SA in a throwaway gcloud
config, never as the owner account, and never prints the key.
`cd csi-spl-iac && ENV=<env> ./run -a do_gcp_sa_key_rotate`.
Test: `csi-spl-iac/src/bash/tests/gcp-sa-key-rotate.tst.sh`.

1. **status** (the default): the SA's user-managed keys, their age against
   the 30 d max (`OVER`), which one the key file holds, and the next step.
2. **mint** (`ROTATE_STEP=mint`, a dry run unless `DRY_RUN=0`): a new key,
   written only to the key file, mode 600; the old file stays beside it as
   `<file>.prev` for the undo. Refused while the SA already holds a second
   user key.
3. **copy** the new key file to the other box (`do_box_copy_gcp_key`,
   `FORCE=1`), and to the box's other prd user, on each box
   (`cd csi-spl-orc && KEY_NAME=<key file> TO_USER=<the other user> FORCE=1 DRY_RUN=0 ./run -a do_gcp_key_copy_local_user`,
   SPL-2901: a box runs prd jobs as two users, each reading the key under its
   own `$HOME`; the replaced key stays as `<file>.prev`; test
   `gcp-key-copy-local-user.tst.sh`), and to the CI secret (`cd csi-spl-iac && ENV=<env> DRY_RUN=0 ./run -a do_gh_secret_put_gcp_key`, SPL-2893: the key on gh's stdin only; test `gh-secret-put-gcp-key.tst.sh`).
4. **prove** (`ROTATE_STEP=prove`) on each box: the key file alone mints a
   token and reads the project; it prints a proof id `<box>:<key id
   prefix>:<UTC time>` and records it on that box. Then one green CI run on
   the new key.
5. **retire** (`ROTATE_STEP=retire OLD_KEY_ID=<id> PROOF_IDS=<this box's>,<the
   other box's> CI_RUN_ID=<run id>`, a dry run unless `DRY_RUN=0`): deletes
   the old key id and `<file>.prev`. It checks this box's recorded proof and
   the form of the other proof (another box, the same new key); it cannot
   reach the other box or CI itself, so those ids are the caller's evidence.

Undo before step 5: put `<file>.prev` back as the key file; the old key is
still valid. After step 5 the old key is gone: mint again.

### 5.2 Per-box GitHub token (row 3)

**The owner's own machines share one token** (HUM-10, t1 b8b8a8f6, SPL-9953):
the machines of cnf `env.box.auth_replicator.github_token` get the source's
token file through the Auth Replicator
([auth-replicator.md](../../specs/058-multi-machine-fleet/auth-replicator.md)
2.9), so there the new token is put on the source only. The owner's token is a
classic one: `do_gh_box_token_check` exits 1 on those machines ("not
fine-grained"), and `do_gh_box_token_put` still refuses a classic token. The
rest of this section, one fine-grained token per box, is for every other box.

`do_gh_box_token_put` and `do_gh_box_token_check` (csi-spl-iac, SPL-2897,
`src/bash/run/gh-box-token-put.func.sh` and `gh-box-token-check.func.sh`, one
action per file as `./run` requires) put and prove one fine-grained token per
box. Every reader in this repo takes the token from `ALL_CSI_GITHUB_TOKEN` in
`$HOME/.github/.csi/crs` (the one file and the one variable,
[secrets round 1](secrets-round-1.md) section 6); gh's stored login serves git
on the box. Put writes both, check proves both, and neither prints the token. Test: `csi-spl-iac/src/bash/tests/gh-box-token.tst.sh`.

- **put** reads the token on stdin only (a hidden prompt on a terminal); a
  token on argv is refused, because `./run` logs its argv. It refuses a token
  that is not fine-grained (`github_pat_`) or that GitHub does not answer to.
  A dry run unless `DRY_RUN=0`, which rewrites the `ALL_CSI_GITHUB_TOKEN`
  (and `GITHUB_TOKEN`) line of the file, other lines and its mode kept, keeps
  the old file as `crs.prev` (the undo) and replaces gh's stored login.
- **check** prints the login, the token type (`fine-grained`, `classic`, ...),
  its expiry and the repo permissions it grants, then gh's stored login and
  whether it is the same token. Exit 0 only for a fine-grained token on both.

The scope the readers need (`git grep` of the gh calls, 2026-10-22), on the
spool repo only (the tpl-gen clone is public):

| permission | level | needed by |
|---|---|---|
| Contents | read and write | git fetch and push, the `v<X.Y.Z>` tags, `gh release` |
| Workflows | read and write | a push that changes `.github/workflows/` |
| Actions | read and write | `gh run list/view/watch/rerun/cancel`, `gh workflow run`, job logs |
| Secrets | read and write | `gh secret list/set` (`do_gh_secret_put_gcp_key`) |
| Variables | read and write | `gh variable list/set` (`do_gh_set_ci_vars`) |
| Administration | read and write | repo runners and their registration token, rulesets, Actions and security settings |
| Secret scanning alerts | read and write | `do_spl_secret_scan_alert_triage` |
| Checks | read | check-run annotations (CI red notes) |
| Metadata | read | always on |
| Organization: Self-hosted runners | read and write | runner groups and org runners (`do_gh_runner_*`, the runner health check) |

The owner's mint steps, one token per box:

1. On github.com: profile menu, Settings, Developer settings, Personal access
   tokens, Fine-grained tokens, Generate new token.
2. Name `spool-<box>`, description `SPL-1945 row 3`.
3. Resource owner: the org (not the personal account).
4. Expiration: Custom, 180 days from today (Q1: vendor credentials, 180 d).
5. Repository access: Only select repositories, the spool repo.
6. Permissions: the table above; leave every other one at No access.
7. Generate, and copy the token once. If the org requires approval of
   fine-grained tokens, approve it under the org's Settings, Personal access
   tokens, Pending requests.
8. With the owner's go for that box, as every box user that runs agents:
   `cd csi-spl-iac && DRY_RUN=0 ./run -a do_gh_box_token_put` and paste the
   token at the prompt; then `./run -a do_gh_box_token_check` exits 0.
9. When every box checks green and one push and one `gh run list` work on
   each: delete the old classic token on GitHub (Developer settings, Tokens
   (classic)), then on each box and user
   `cd csi-spl-iac && GH_BOX_TOKEN_DROP_PREV=1 DRY_RUN=0 ./run -a do_gh_box_token_put`.

Undo before step 9: put `token.prev` back as the token file and run
`gh auth login --with-token` from it; the old token is still valid.

The satellite playbook (terraform step `060-gcp-vm-satellite`, role `06_secrets`, SPL-2902) keeps a box user's own token: it writes the controller's `GITHUB_TOKEN` only into a missing or empty token file, so a playbook run after step 8 leaves put's token in place (test: `satellite-ansible.tst.sh` 4b).

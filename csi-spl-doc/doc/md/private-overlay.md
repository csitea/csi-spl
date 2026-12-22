# The private overlay: hidden workspaces in a public repo

> Generated from qto doc `737a2da7-d4b7-4995-9417-556c132c09f2`; edit it there. Workspace `system`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

SPL-1874. Owner HUM-10, t1 topic 7b4b9ddb, poll 6c701ac9: "Let's have the
csitea and relishbg visible, and the rest not visible". Our own platform
workspaces visible on poll 7b41f5e6: csi-rel, t1, system, demo, e2e, e2e-2.
Every other workspace slug is HIDDEN: it is never written into this repo.

<a id="ws-doc-1281bbfe-8ec1-4cba-acee-d3bc998494e5"></a>
## 1. How it works

- The public cnf (`csi-spl-cnf/csi-spl/<env>.env.yaml`) lists a hidden
  workspace by its **placeholder**, `ws-hidden-NN`, in place of its slug
  (`env.dns.mapped_tenants`, `steps.052-gcs-workspace-docs.workspaces`,
  `marketing.workspaces`). `do_tpl_gen` renders the placeholders into
  `<env>.env.json` and the tfvars as they are, so CI's render parity needs
  no secret.
- The **overlay** maps each placeholder to its slug. It is one file, never in
  git: `$HOME/.gcp/.csi/csi-spl-private.yaml` (override: `SPL_PRIVATE_CNF`),
  mode 600, or 640 with the agent user's named ACL read entry, beside the project SA keys, so the tf-runner reads it through its
  `~/.gcp` mount.
- Only what needs the real slug resolves it, through one library,
  `csi-spl-iac/lib/bash/funcs/spl-private-cnf.func.sh`:
  - terraform: `do_tf_init` writes the resolved tfvars into the step's run dir
    (`tf_vars_path`, mode 600); every `do_tf_*` action reads that. A tfvars
    with a placeholder and no overlay is a FATAL that names the file: no plan
    or apply ever runs on placeholders.
  - the runtime cnf: `do_spl_cloud_cnf` resolves `SPL_CNF` (a private state
    dir). Without the overlay it WARNS and keeps the placeholders;
    `do_spl_tenant_test_purge` then refuses.
  - the tenant host actions (`do_spl_tenant_host_provision`, `_reconcile`,
    `_deprovision`) write the placeholder into the cnf. A NEW tenant is
    hidden by default: the action adds its line to the overlay. Visible
    instead: `TENANT_VISIBLE=1` (and `e2e*` test workspaces). In GitHub
    Actions the overlay is a copy of a secret, so a new hidden tenant is
    refused there. Commit messages name the placeholder, never the slug.
    A new hidden tenant is added only on the overlay's master box
    (`SPL_PRIVATE_MASTER_BOX`, default sat); any other box refuses before any
    change and prints the run for sat plus the overlay pull for itself
    (SPL-2278).
  - the gates: the 10 ci distribution-hygiene Sweep, and `do_oss_gate`'s
    `{{private:workspaces}}` / `{{private:orgs}}` rules.

<a id="ws-doc-b3742089-6420-449a-b6f0-ebc177739293"></a>
## 2. The file

```yaml
workspaces:            # one line per hidden workspace
  ws-hidden-01: <slug>
forms_only:            # slugs that are also ordinary words here
  - <slug>
orgs:                  # other organisations (do_oss_gate other-org)
  - <org>
deny:                  # other literals the hygiene gate refuses (PCRE)
  - '<regex>'
customer_strings:      # what the public dataset gate drops (spec 091)
  - key:<PREFIX>
  - domain:<domain>
  - server:<name>
customer_ignore:       # what the customer check accepts as not a customer
  - key:<PREFIX>
  - domain:<domain>
customer_channels:     # the channels the customer check reads
  - <workspace>/<channel>
claude_trusted_accounts:  # the Claude accounts the Auth Replicator trusts
  - <address>
```

- **Hide a slug:** add its `ws-hidden-NN` line, write the placeholder in
  place of the slug in the cnf, `ENV=<env> ./run -a do_tpl_gen` (csi-spl-iac).
- **Never hidden by the reserve** (SPL-8318): a slug that a
  `csi-spl-cnf/csi-spl/*.env.yaml` already names under a tenant key (a key
  ending in `tenant(s)`, `workspace(s)` or `workspace_ids`) is public, so
  `do_spl_tenant_host_reserve` skips it, in one INFO line that names it, and
  workflow 40 keeps it `pending provision` until a person provisions it with
  `TENANT_VISIBLE=1` (SPL-8460). A missing or empty `all.env.yaml` reserves
  nothing (spec 158 section 10.4 item 1 names the code).
- **Refused under `workspaces:`** (SPL-8318): a new slug that is a word in the
  tracked tree, because the gate would fail on every such file.
  `spl_private_add` refuses it, and the reserve skips it with one WARN. A
  person decides: `TENANT_VISIBLE=1` (public), or list it under `forms_only:`
  first (an ordinary word). It is not moved to `forms_only:` by itself: the
  word may be a hidden name that leaked into the tree.
- **Make one visible:** the reverse: delete its line, write the slug back.
- **The trusted Claude accounts** (`claude_trusted_accounts`, SPL-8156):
  one `  - <address>` line per account, compared whole, in any letter case.
  `do_spl_auth_replica_resume` answers Claude's "This session belongs to
  another account" dialog only when both accounts it names are listed, and
  `do_spl_auth_replicator` moves the main login to another account only
  between two listed ones (spec 058 `auth-replicator.md` section 2.7). Set it
  on the master box with `OVERLAY_SECTION_FILE=<file> DRY_RUN=0 ./run -a
  do_spl_private_overlay_merge`, then `do_spl_private_overlay_pull` on the
  other boxes. It is one section of this file, never a file of its own: an
  overlay of only this section has no `workspaces:` map, and
  `do_spl_cloud_cnf` stops with a FATAL (SPL-8361).
- A `forms_only` slug (the product word `spool` is one) is refused only as a
  workspace: an entry of a list whose key names workspaces, tenants or fqdns,
  a DNS record name, a `<slug>.[dev.]<BASE_DOMAIN>` host. Any other slug is
  refused anywhere, as a word.


<a id="ws-doc-5f12973d-cb05-4885-bd2e-5f30a2621597"></a>
## 3. The gate

The 10 ci Sweep builds its patterns with `spl_private_gate_patterns` from the
overlay: in CI the repository secret `SPL_PRIVATE_CNF_YAML` (the file's
content), on a box the file (`./run -a do_check_dist_hygiene`). It prints a
label and file:line, never the name. A master push with no overlay fails; a
pull request (no secrets) warns; a wf 11 dispatch warns too. Controls:
`csi-spl-iac/src/bash/tests/hygiene-hidden-workspaces.tst.sh` and
`spl-private-cnf.tst.sh`.

Skipped, named in the Sweep: rdb migration 0051, whose sha256 is pinned in
every env's `spool_schema_migrations` (forward-only: a changed comment fails
the hub's migrate).

<a id="ws-doc-0a9d0663-b751-4b78-a7d4-3f9f222ed543"></a>
## 4. Where the copies are, and the backup


- The satellite: `~/.gcp/.csi/` of the box owner user and of the agent user
  (cnf `box_owner_user`, `box_agent_user`). The other box: the same paths,
  pulled from the satellite (which cannot reach it), for both users, by
  `cd csi-spl-orc && DRY_RUN=0 ./run -a do_spl_private_overlay_pull`
  (SPL-1919): it fails fast when either source is missing or empty, writes
  each file mode 600, or 640 with the agent user's named ACL read entry, owned by its user, verifies the sha256 and never prints
  the content. Dry run by default.
- GitHub: the secret `SPL_PRIVATE_CNF_YAML` (write-only; it feeds CI and the
  40 reconcile workflow).
- An update is made on the satellite, then copied to the other user, the
  other box and the secret
  (`gh secret set SPL_PRIVATE_CNF_YAML < <file>`).
- A new hidden workspace needs no person (spec 158 H4, H5, section 10.11):
  on the satellite `do_spl_tenant_host_reserve` runs every minute. It adds
  the placeholder of each new hidden `tenant_hosts` row (the line stamped
  `# reserved <ts>`, under the lock of `spl_private_add`), syncs the other
  user, sets the secret from stdin with the owner's token
  (`RESERVE_GH_TOKEN_FILE`, no default, mode 600 or 400), reads its `updated_at` back and writes
  the row's detail. Every other box pulls the overlay every 2 minutes. The
  40 reconcile workflow takes the row once the stamp is `HOST_RESERVE_HOLD`
  minutes old (default 5), and past that hold the reserve dispatches it.
  Both crons are installed by
  `cd csi-spl-orc && DRY_RUN=0 ./run -a do_spl_private_overlay_install_cron`
  (on the satellite with `RESERVE_GH_TOKEN_FILE=<the token file>`).
- The satellite's two users stay equal by `cd csi-spl-orc && DRY_RUN=0 ./run -a do_spl_private_overlay_sync` (SPL-2677): it copies the owner user's file to the agent user with the pull's checks (`SYNC_FROM_USER` picks the other way), refuses a differing target that is newer, and a new hidden tenant runs it at once.
- Lost everywhere: the names are recoverable. Git history before SPL-1874
  still holds every slug in place (no history rewrite, CLAUDE.md 5.1): the
  placeholder at a list position stands for the slug at the same position in
  `git show <sha before SPL-1874>:csi-spl-cnf/csi-spl/prd.env.yaml`. A tenant
  hidden later is in the hub's `tenants` table and 052's terraform state.


<a id="ws-doc-828edfed-f026-43d9-b948-e87aa3ee39ce"></a>
## 5. What it does not do

- It does not rewrite history: commits before SPL-1874 still hold the names.
- It cannot prove absence (a deny list only finds what it names): a slug that
  is not in the overlay is not swept.
- The 40 reconcile workflow is enabled and runs on its schedule (state
  `active`, a run every hour, SPL-6385). Its job logs on a public repo are public, so
  in Actions `spl_th_ci_mask` registers every hidden slug as a runner mask
  (`::add-mask::`) before any line can name it: each slug of the overlay, and
  each open `tenant_hosts` row that would be a new hidden workspace. The log
  shows `***` in its place, terraform's plan lines included, and the FATAL for
  a new hidden workspace names no slug at all (SPL-5015). Logs written before
  SPL-5015 may still name one; they are not rewritten here. A slug in neither
  the overlay nor an open row is not masked.

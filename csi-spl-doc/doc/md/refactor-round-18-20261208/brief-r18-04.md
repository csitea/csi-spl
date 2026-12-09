# Row brief r18-04: r18-04-split-provision-firebase-dns (refactor round 18, 2026-12-08)

Epic: SPL-2402
Spec: csi-spl-doc/specs/011-spool-project-refactor
Class: refactor
Kind: simple_coding
Issue-Note: the spawn files it ("r18-04 split-provision-firebase-dns: refactor round 18 row, plan refactor-round-18-20261208-plan.md v1.0")
Topic: <the row's own discussion, opened by the holder (rulebook 4.3)>
Window: W=2026-12-07T00:59:51+01:00
Plan: csi-spl-doc/doc/md/refactor-round-18-20261208-plan.md (v1.0; sections 1.3, 2, 2.1, 3)
Wave: 2, within 30 min after r18-02 lands (both edit `provision-firebase-dns.func.sh`)
Vendor: claude (re-checked at placement; never mistral)
R7: a grok seat (cross-vendor; queued by `BOX_PICK_KIND=grok ./run -a do_spl_box_pick`, never mistral)

## The finding, verbatim (plan 1.3)

| F | site and evidence on `9cec3bafd4` |
|---|---|
| F4 | `iac:src/bash/run/provision-firebase-dns.func.sh:20-188`: `do_provision_firebase_dns` is **169** lines (cap 75), the bash gate's last `LONG` entry (`iac:src/bash/tests/bash-cleancode.tst.sh:26`). |

## The plan row, verbatim (R4)

| # | row (subject slug) | F | sites file:line (max 5) | test or red control (R2) | kind | vendor | R7 | wave |
|---|---|---|---|---|---|---|---|---|
| 04 | `refactor(r18-04-split-provision-firebase-dns)` | F4 | `iac:src/bash/run/provision-firebase-dns.func.sh:20-188`, `iac:src/bash/tests/bash-cleancode.tst.sh:25-27` | Split into named steps, each <= 75 lines; delete the `LONG` line (the list is then empty). **C2:** behaviour preserved: `DRY_RUN=1` output on a fixture cnf identical before and after (diff in the body). **Red control:** the gate with the line deleted on base fails on the 169-line function, passes after. Test column: `bash-cleancode.tst.sh`, `gcp-sa-key-email.tst.sh`, `wui-hosting-019-031.tst.sh`, `action-header-tags.tst.sh`. | simple_coding | claude | grok | 2, after 02 |

- **r18-04:** split `do_provision_firebase_dns` into named steps in the same file, keep its env contract and output; delete the `LONG` line.

## Files: ONLY
- `csi-spl-iac/src/bash/run/provision-firebase-dns.func.sh`
- `csi-spl-iac/src/bash/tests/bash-cleancode.tst.sh` (the `LONG` line)
- Shared with another row, serialised by its wave: `csi-spl-iac/src/bash/run/provision-firebase-dns.func.sh` (02 edits its `@example` only; 04 splits the function after 02 lands).

## NOT
- every other r18 row's files: `csi-spl-cnf/csi-spl/all.env.yaml`, `csi-spl-cnf/csi-spl/dev.env.json`, `csi-spl-cnf/csi-spl/prd.env.json`, `csi-spl-orc/src/bash/tests/cpu-guard.tst.sh`, `csi-spl-doc/doc/md/cron-no-stack.md`, `csi-spl-iac/src/bash/run/gcp-project-delete.func.sh`, `csi-spl-iac/src/bash/run/gcp-tail-logs.func.sh`, `csi-spl-iac/src/bash/tests/action-header-tags-baseline.txt`, `csi-spl-orc/src/bash/run/spl-ask-ack.func.sh`, `csi-spl-orc/src/bash/run/spl-ask-close.func.sh`, `csi-spl-orc/src/bash/run/spl-ask-put.func.sh`, `csi-spl-orc/src/bash/run/spl-lane-put.func.sh`, `csi-spl-orc/src/bash/run/spl-file-erase.func.sh`, `csi-spl-orc/src/bash/tests/no-literal-paths.baseline`, `csi-spl-orc/src/bash/tests/spl-file-erase.tst.sh`, `csi-spl-api/src/go/spool-hub-api/internal/store/blocker_issue.go`, a new store test beside it in csi-spl-api/src/go/spool-hub-api/internal/store/, `csi-spl-api/src/go/spool-hub-api/internal/hub/release_notes.go`, `csi-spl-api/src/go/spool-hub-api/internal/hub/operator_workspaces.go`, a new hub test in csi-spl-api/src/go/spool-hub-api/internal/hub/;
- nothing under `csi-spl-wui/`, `.github/`, `csi-spl-rdb/` or terraform; no other file.

## Do
1. Re-measure first: re-read the F row above on the `origin/master` you start from; say in your result if a count or line moved.
2. The red control RED on the base, then GREEN after the change, both shown in the commit body (R2). A Postgres probe runs only on the row's own throwaway `hub-pg`, never against a live database.
3. One logical change. Subject `refactor(r18-04-split-provision-firebase-dns, SPL-<row issue>): ...`; release note per csi-spl-doc/doc/help/release-notes.md. `Docs: none (<why>)` in the body (plan section 2, Notes).
4. Push `review/r18-04` and send the R7 grok seat that sha; land on master only with its PASS and the holder's GO (`do_spl_push_master`, rebase, no force).
5. Gates: `cd csi-spl-iac && ./run -a do_check_pre_push`, and every test the row's test column names.

## Never
Read no key, print no secret, name no host, OS user, box, bucket or live identifier (PUBLIC repo). No GCP or prd mutation. No owner-topic post. Report to the dispatch holder on the row's task.

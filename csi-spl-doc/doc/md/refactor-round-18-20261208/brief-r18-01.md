# Row brief r18-01: r18-01-cpu-guard-sheds-every-minute-crons (refactor round 18, 2026-12-08)

Epic: SPL-2402
Spec: csi-spl-doc/specs/011-spool-project-refactor
Class: refactor
Kind: simple_coding
Issue-Note: the spawn files it ("r18-01 cpu-guard-sheds-every-minute-crons: refactor round 18 row, plan refactor-round-18-20261208-plan.md v1.0")
Topic: <the row's own discussion, opened by the holder (rulebook 4.3)>
Window: W=2026-12-07T00:59:51+01:00
Plan: csi-spl-doc/doc/md/refactor-round-18-20261208-plan.md (v1.0; sections 1.3, 2, 2.1, 3)
Wave: 1 (tonight)
Vendor: claude (re-checked at placement; never mistral)
R7: a grok seat (cross-vendor; queued by `BOX_PICK_KIND=grok ./run -a do_spl_box_pick`, never mistral)

## The finding, verbatim (plan 1.3)

| F | site and evidence on `9cec3bafd4` |
|---|---|
| F1 | `orc:cnf/box-crons/box-crons.manifest`: `grep -cE '^\S+\s*\|\s*\* \* \* \* \*'` -> **16** every-minute rows. `cnf:all.env.yaml:1847-1857` `shed_jobs` lists **10**; `cpu-guard` itself must run. The other 5 (g-619 N1): `uplink-probe` :36, `reverse-tunnel` :50, `file-streams` (`file-stream-follow-cron.sh`) :59, `rel-box-beat` :88, `agent-steps-log` :93. c-543's commit (190776a86b) names `file-stream-follow-cron.sh` and `agent-steps-log-cron.sh` as the follow-up; the other 3 keep the box reachable and beating. No test says which every-minute row is shed or kept, so a new one is silently never shed. |

## The plan row, verbatim (R4)

| # | row (subject slug) | F | sites file:line (max 5) | test or red control (R2) | kind | vendor | R7 | wave |
|---|---|---|---|---|---|---|---|---|
| 01 | `refactor(r18-01-cpu-guard-sheds-every-minute-crons)` | F1 | `cnf:all.env.yaml:1847-1857`, the rendered `cnf:dev.env.json` and `cnf:prd.env.json` (`shed_jobs`), `orc:src/bash/tests/cpu-guard.tst.sh` (a new case); reads `box-crons.manifest`, never edits it; `csi-spl-doc/doc/md/cron-no-stack.md` section 4 (one line) | `shed_jobs` gains `file-stream-follow-cron.sh` and `agent-steps-log-cron.sh`. A new case: every `* * * * *` row of the manifest is in `shed_jobs` or on the test's KEEP list with its reason (`cpu-guard`, `uplink-probe`, `reverse-tunnel`, `rel-box-beat`). **Red control:** the case on base names the 2 unlisted rows (red), green after. 16 = 12 shed + 4 kept. Test column: `cpu-guard.tst.sh`, `do_tpl_gen` parity (`git diff --exit-code`). | simple_coding | claude | grok | 1 |

- **r18-01:** two `shed_jobs` lines in `cnf:all.env.yaml`, `do_tpl_gen` for dev and prd, the new KEEP case in `cpu-guard.tst.sh`, one doc line in `cron-no-stack.md`. If SPL-7525 lands first and changes the manifest's columns, the case reads the schedule column the way `do_install_box_crons` does.

## Files: ONLY
- `csi-spl-cnf/csi-spl/all.env.yaml` (`env.box.cpu_guard.shed_jobs` only)
- `csi-spl-cnf/csi-spl/dev.env.json` (rendered by `do_tpl_gen`, never by hand)
- `csi-spl-cnf/csi-spl/prd.env.json` (rendered by `do_tpl_gen`, never by hand)
- `csi-spl-orc/src/bash/tests/cpu-guard.tst.sh`
- `csi-spl-doc/doc/md/cron-no-stack.md` (section 4, one line)
- Read only: reads `csi-spl-orc/cnf/box-crons/box-crons.manifest`, never edits it (SPL-7525 edits it)

## NOT
- every other r18 row's files: `csi-spl-iac/src/bash/run/gcp-project-delete.func.sh`, `csi-spl-iac/src/bash/run/gcp-tail-logs.func.sh`, `csi-spl-iac/src/bash/run/provision-firebase-dns.func.sh`, `csi-spl-iac/src/bash/tests/action-header-tags-baseline.txt`, `csi-spl-orc/src/bash/run/spl-ask-ack.func.sh`, `csi-spl-orc/src/bash/run/spl-ask-close.func.sh`, `csi-spl-orc/src/bash/run/spl-ask-put.func.sh`, `csi-spl-orc/src/bash/run/spl-lane-put.func.sh`, `csi-spl-iac/src/bash/tests/bash-cleancode.tst.sh`, `csi-spl-orc/src/bash/run/spl-file-erase.func.sh`, `csi-spl-orc/src/bash/tests/no-literal-paths.baseline`, `csi-spl-orc/src/bash/tests/spl-file-erase.tst.sh`, `csi-spl-api/src/go/spool-hub-api/internal/store/blocker_issue.go`, a new store test beside it in csi-spl-api/src/go/spool-hub-api/internal/store/, `csi-spl-api/src/go/spool-hub-api/internal/hub/release_notes.go`, `csi-spl-api/src/go/spool-hub-api/internal/hub/operator_workspaces.go`, a new hub test in csi-spl-api/src/go/spool-hub-api/internal/hub/;
- nothing under `csi-spl-wui/`, `.github/`, `csi-spl-rdb/` or terraform; no other file.

## Do
1. Re-measure first: re-read the F row above on the `origin/master` you start from; say in your result if a count or line moved.
2. The red control RED on the base, then GREEN after the change, both shown in the commit body (R2). A Postgres probe runs only on the row's own throwaway `hub-pg`, never against a live database.
3. One logical change. Subject `refactor(r18-01-cpu-guard-sheds-every-minute-crons, SPL-<row issue>): ...`; release note per csi-spl-doc/doc/help/release-notes.md. This row edits `cron-no-stack.md` section 4 (which crons are shed and why the 4 are kept); that is its doc.
4. Push `review/r18-01` and send the R7 grok seat that sha; land on master only with its PASS and the holder's GO (`do_spl_push_master`, rebase, no force).
5. Gates: `ENV=dev ./run -a do_tpl_gen` and `ENV=prd ./run -a do_tpl_gen` then `git diff --exit-code` on the rendered json, and `cd csi-spl-iac && ./run -a do_check_pre_push`.

## Never
Read no key, print no secret, name no host, OS user, box, bucket or live identifier (PUBLIC repo). No GCP or prd mutation. No owner-topic post. Report to the dispatch holder on the row's task.

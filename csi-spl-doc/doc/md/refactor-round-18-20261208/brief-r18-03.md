# Row brief r18-03: r18-03-orc-ask-and-lane-put-headers (refactor round 18, 2026-12-08)

Epic: SPL-2402
Spec: csi-spl-doc/specs/011-spool-project-refactor
Class: refactor
Kind: simple_coding
Issue-Note: the spawn files it ("r18-03 orc-ask-and-lane-put-headers: refactor round 18 row, plan refactor-round-18-20261208-plan.md v1.0")
Topic: <the row's own discussion, opened by the holder (rulebook 4.3)>
Window: W=2026-12-07T00:59:51+01:00
Plan: csi-spl-doc/doc/md/refactor-round-18-20261208-plan.md (v1.0; sections 1.3, 2, 2.1, 3)
Wave: 2, within 30 min after r18-02 lands (both edit `action-header-tags-baseline.txt`)
Vendor: claude (re-checked at placement; never mistral)
R7: a grok seat (cross-vendor; queued by `BOX_PICK_KIND=grok ./run -a do_spl_box_pick`, never mistral)

## The finding, verbatim (plan 1.3)

| F | site and evidence on `9cec3bafd4` |
|---|---|
| F3 | `orc:src/bash/run/spl-ask-ack.func.sh`, `spl-ask-close.func.sh`, `spl-ask-put.func.sh`, `spl-lane-put.func.sh` are `[missing]` in the same baseline. |

## The plan row, verbatim (R4)

| # | row (subject slug) | F | sites file:line (max 5) | test or red control (R2) | kind | vendor | R7 | wave |
|---|---|---|---|---|---|---|---|---|
| 03 | `refactor(r18-03-orc-ask-and-lane-put-headers)` | F3 | `orc:src/bash/run/spl-ask-ack.func.sh`, `spl-ask-close.func.sh`, `spl-ask-put.func.sh`, `spl-lane-put.func.sh` (headers), `iac:src/bash/tests/action-header-tags-baseline.txt` | **Red control** (c-852 re-ran in a copy of the `9cec3bafd4` tree, n=1): on base, delete the 4 files' `[missing]` lines -> rc 1, one `FAIL: <file>: no description= or no example= in its parsed header` per file (4); after the 4 header fixes plus the 4 deleted lines: rc 0. The count goes 7 -> 3 after row 02 (the 3 `spl-spawn-*` files stay, section 7); run alone on base, before 02, the gate reads 5 missing, 1 long-example (g-872 N3, n=1). Test column: `action-header-tags.tst.sh`, `asks.tst.sh`, `lane-map.tst.sh`, `test-spawn-lane-files.sh`, `test-agent-id-reap-lane-close.sh`, `spl-role-seat-discussion.tst.sh`, `wd-snapshot-cnf.tst.sh`, and every other test `git grep -lE 'spl-ask-(ack\|close\|put)\|do_spl_ask_(ack\|close\|put)'` names (the lane lists them). No behaviour change. | simple_coding | claude | grok | 2, after 02 |

- **r18-02 / r18-03:** header comments only; delete the baseline lines. No code line changes (`git diff` shows comment lines only; C1).

## Files: ONLY
- `csi-spl-orc/src/bash/run/spl-ask-ack.func.sh` (header)
- `csi-spl-orc/src/bash/run/spl-ask-close.func.sh` (header)
- `csi-spl-orc/src/bash/run/spl-ask-put.func.sh` (header)
- `csi-spl-orc/src/bash/run/spl-lane-put.func.sh` (header)
- `csi-spl-iac/src/bash/tests/action-header-tags-baseline.txt`

## NOT
- every other r18 row's files: `csi-spl-cnf/csi-spl/all.env.yaml`, `csi-spl-cnf/csi-spl/dev.env.json`, `csi-spl-cnf/csi-spl/prd.env.json`, `csi-spl-orc/src/bash/tests/cpu-guard.tst.sh`, `csi-spl-doc/doc/md/cron-no-stack.md`, `csi-spl-iac/src/bash/run/gcp-project-delete.func.sh`, `csi-spl-iac/src/bash/run/gcp-tail-logs.func.sh`, `csi-spl-iac/src/bash/run/provision-firebase-dns.func.sh`, `csi-spl-iac/src/bash/tests/bash-cleancode.tst.sh`, `csi-spl-orc/src/bash/run/spl-file-erase.func.sh`, `csi-spl-orc/src/bash/tests/no-literal-paths.baseline`, `csi-spl-orc/src/bash/tests/spl-file-erase.tst.sh`, `csi-spl-api/src/go/spool-hub-api/internal/store/blocker_issue.go`, a new store test beside it in csi-spl-api/src/go/spool-hub-api/internal/store/, `csi-spl-api/src/go/spool-hub-api/internal/hub/release_notes.go`, `csi-spl-api/src/go/spool-hub-api/internal/hub/operator_workspaces.go`, a new hub test in csi-spl-api/src/go/spool-hub-api/internal/hub/;
- nothing under `csi-spl-wui/`, `.github/`, `csi-spl-rdb/` or terraform; no other file.

## Do
1. Re-measure first: re-read the F row above on the `origin/master` you start from; say in your result if a count or line moved.
2. The red control RED on the base, then GREEN after the change, both shown in the commit body (R2). A Postgres probe runs only on the row's own throwaway `hub-pg`, never against a live database.
3. One logical change. Subject `refactor(r18-03-orc-ask-and-lane-put-headers, SPL-<row issue>): ...`; release note per csi-spl-doc/doc/help/release-notes.md. `Docs: none (<why>)` in the body (plan section 2, Notes).
4. Push `review/r18-03` and send the R7 grok seat that sha; land on master only with its PASS and the holder's GO (`do_spl_push_master`, rebase, no force).
5. Gates: `cd csi-spl-iac && ./run -a do_check_pre_push`, and every test the row's test column names.

## Never
Read no key, print no secret, name no host, OS user, box, bucket or live identifier (PUBLIC repo). No GCP or prd mutation. No owner-topic post. Report to the dispatch holder on the row's task.

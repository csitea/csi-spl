# Row brief r18-07: r18-07-no-postgres-text-in-release-and-settings-errors (refactor round 18, 2026-12-08)

Epic: SPL-2402
Spec: csi-spl-doc/specs/011-spool-project-refactor
Class: refactor
Kind: simple_coding
Issue-Note: the spawn files it ("r18-07 no-postgres-text-in-release-and-settings-errors: refactor round 18 row, plan refactor-round-18-20261208-plan.md v1.0")
Topic: <the row's own discussion, opened by the holder (rulebook 4.3)>
Window: W=2026-12-07T00:59:51+01:00
Plan: csi-spl-doc/doc/md/refactor-round-18-20261208-plan.md (v1.0; sections 1.3, 2, 2.1, 3)
Wave: 2, after r17-05 (SPL-7408) lands with `wire.PublicError`; if r17-05 is dropped, the holder decides whether 07 adds the helper itself
Vendor: claude (re-checked at placement; never mistral)
R7: a grok seat (cross-vendor; queued by `BOX_PICK_KIND=grok ./run -a do_spl_box_pick`, never mistral)

## The finding, verbatim (plan 1.3)

| F | site and evidence on `9cec3bafd4` |
|---|---|
| F7 | 4 handlers send Postgres error text to the client: `api:internal/hub/release_notes.go:365` (`bad_query`), `:420`, `:438` (`bad_ref`), `api:internal/hub/operator_workspaces.go:456` (`bad_settings`), each `err.Error()` into `writeErr` (r17 close input, holder msg b8b6fcf4, re-read here). r17-05 adds `wire.PublicError` (on `review/r17-05`, not landed). |

## The plan row, verbatim (R4)

| # | row (subject slug) | F | sites file:line (max 5) | test or red control (R2) | kind | vendor | R7 | wave |
|---|---|---|---|---|---|---|---|---|
| 07 | `fix(r18-07-no-postgres-text-in-release-and-settings-errors)` | F7 | `api:internal/hub/release_notes.go:365,420,438`, `api:internal/hub/operator_workspaces.go:456`, a hub test | Each of the 4 sends `wire.PublicError(err)` (r17-05's helper). **Red control:** a fake store returning a `*pgconn.PgError` with `Detail: "Key (x)=(secret)"` shows the text in the body on base (red), not after (green). Test column: the new test, `release_notes_b6_test.go` and every hub test that asserts `bad_query` / `bad_ref` / `bad_settings` (the lane greps). | simple_coding | claude | grok | 2, after r17-05 (SPL-7408) lands |

- **r18-07:** four call sites and the test, after r17-05.

## Files: ONLY
- `csi-spl-api/src/go/spool-hub-api/internal/hub/release_notes.go`
- `csi-spl-api/src/go/spool-hub-api/internal/hub/operator_workspaces.go`
- a new hub test in csi-spl-api/src/go/spool-hub-api/internal/hub/

## NOT
- every other r18 row's files: `csi-spl-cnf/csi-spl/all.env.yaml`, `csi-spl-cnf/csi-spl/dev.env.json`, `csi-spl-cnf/csi-spl/prd.env.json`, `csi-spl-orc/src/bash/tests/cpu-guard.tst.sh`, `csi-spl-doc/doc/md/cron-no-stack.md`, `csi-spl-iac/src/bash/run/gcp-project-delete.func.sh`, `csi-spl-iac/src/bash/run/gcp-tail-logs.func.sh`, `csi-spl-iac/src/bash/run/provision-firebase-dns.func.sh`, `csi-spl-iac/src/bash/tests/action-header-tags-baseline.txt`, `csi-spl-orc/src/bash/run/spl-ask-ack.func.sh`, `csi-spl-orc/src/bash/run/spl-ask-close.func.sh`, `csi-spl-orc/src/bash/run/spl-ask-put.func.sh`, `csi-spl-orc/src/bash/run/spl-lane-put.func.sh`, `csi-spl-iac/src/bash/tests/bash-cleancode.tst.sh`, `csi-spl-orc/src/bash/run/spl-file-erase.func.sh`, `csi-spl-orc/src/bash/tests/no-literal-paths.baseline`, `csi-spl-orc/src/bash/tests/spl-file-erase.tst.sh`, `csi-spl-api/src/go/spool-hub-api/internal/store/blocker_issue.go`, a new store test beside it in csi-spl-api/src/go/spool-hub-api/internal/store/;
- nothing under `csi-spl-wui/`, `.github/`, `csi-spl-rdb/` or terraform; no other file.

## Do
1. Re-measure first: re-read the F row above on the `origin/master` you start from; say in your result if a count or line moved.
2. The red control RED on the base, then GREEN after the change, both shown in the commit body (R2). A Postgres probe runs only on the row's own throwaway `hub-pg`, never against a live database.
3. One logical change. Subject `fix(r18-07-no-postgres-text-in-release-and-settings-errors, SPL-<row issue>): ...`; release note per csi-spl-doc/doc/help/release-notes.md. `Docs: none (<why>)` in the body (plan section 2, Notes).
4. Push `review/r18-07` and send the R7 grok seat that sha; land on master only with its PASS and the holder's GO (`do_spl_push_master`, rebase, no force).
5. Gates: `bash csi-spl-api/src/bash/tests/run-all-tests.sh` and `cd csi-spl-iac && ./run -a do_check_pre_push`.

## Never
Read no key, print no secret, name no host, OS user, box, bucket or live identifier (PUBLIC repo). No GCP or prd mutation. No owner-topic post. Report to the dispatch holder on the row's task.

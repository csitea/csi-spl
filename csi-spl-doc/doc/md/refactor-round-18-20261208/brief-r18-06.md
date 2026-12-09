# Row brief r18-06: r18-06-blocker-answer-no-like-wildcard (refactor round 18, 2026-12-08)

Epic: SPL-2402
Spec: csi-spl-doc/specs/011-spool-project-refactor
Class: refactor
Kind: simple_coding
Issue-Note: the spawn files it ("r18-06 blocker-answer-no-like-wildcard: refactor round 18 row, plan refactor-round-18-20261208-plan.md v1.0")
Topic: <the row's own discussion, opened by the holder (rulebook 4.3)>
Window: W=2026-12-07T00:59:51+01:00
Plan: csi-spl-doc/doc/md/refactor-round-18-20261208-plan.md (v1.0; sections 1.3, 2, 2.1, 3)
Wave: 1 (tonight)
Vendor: claude (re-checked at placement; never mistral)
R7: a grok seat (cross-vendor; queued by `BOX_PICK_KIND=grok ./run -a do_spl_box_pick`, never mistral)

## The finding, verbatim (plan 1.3)

| F | site and evidence on `9cec3bafd4` |
|---|---|
| F6 | `api:internal/store/blocker_issue.go:313`: `from_id LIKE $4 \|\| '@%'` with `$4` the bare id unescaped, so a `_` or `%` in it matches other ids. The escape helper exists (`api:internal/store/personal_contacts_postgres.go:53`, `likeEscaped`); `starts_with(from_id, $4 \|\| '@')` needs none. |

## The plan row, verbatim (R4)

| # | row (subject slug) | F | sites file:line (max 5) | test or red control (R2) | kind | vendor | R7 | wave |
|---|---|---|---|---|---|---|---|---|
| 06 | `fix(r18-06-blocker-answer-no-like-wildcard)` | F6 | `api:internal/store/blocker_issue.go:313`, a store test beside it | `from_id = $4 OR starts_with(from_id, $4 \|\| '@')`; the `starts_with(body, $5)` term stays as is. **Red control** on `hub-pg` Postgres (`PRE_PUSH_TIER=full`): a post from `ab-1@x` is returned for the id `a_-1` on base (red), not after (green); the own-id and relayed cases stay green. Test column: the new test, `api:internal/hub/blocker_issue_test.go`, `issue_epic_autoclose_test.go`, `issue_epic_close_test.go`. | simple_coding | claude | grok | 1 |

- **r18-06:** one SQL line and the `hub-pg` test.

## Files: ONLY
- `csi-spl-api/src/go/spool-hub-api/internal/store/blocker_issue.go`
- a new store test beside it in csi-spl-api/src/go/spool-hub-api/internal/store/

## NOT
- every other r18 row's files: `csi-spl-cnf/csi-spl/all.env.yaml`, `csi-spl-cnf/csi-spl/dev.env.json`, `csi-spl-cnf/csi-spl/prd.env.json`, `csi-spl-orc/src/bash/tests/cpu-guard.tst.sh`, `csi-spl-doc/doc/md/cron-no-stack.md`, `csi-spl-iac/src/bash/run/gcp-project-delete.func.sh`, `csi-spl-iac/src/bash/run/gcp-tail-logs.func.sh`, `csi-spl-iac/src/bash/run/provision-firebase-dns.func.sh`, `csi-spl-iac/src/bash/tests/action-header-tags-baseline.txt`, `csi-spl-orc/src/bash/run/spl-ask-ack.func.sh`, `csi-spl-orc/src/bash/run/spl-ask-close.func.sh`, `csi-spl-orc/src/bash/run/spl-ask-put.func.sh`, `csi-spl-orc/src/bash/run/spl-lane-put.func.sh`, `csi-spl-iac/src/bash/tests/bash-cleancode.tst.sh`, `csi-spl-orc/src/bash/run/spl-file-erase.func.sh`, `csi-spl-orc/src/bash/tests/no-literal-paths.baseline`, `csi-spl-orc/src/bash/tests/spl-file-erase.tst.sh`, `csi-spl-api/src/go/spool-hub-api/internal/hub/release_notes.go`, `csi-spl-api/src/go/spool-hub-api/internal/hub/operator_workspaces.go`, a new hub test in csi-spl-api/src/go/spool-hub-api/internal/hub/;
- nothing under `csi-spl-wui/`, `.github/`, `csi-spl-rdb/` or terraform; no other file.

## Do
1. Re-measure first: re-read the F row above on the `origin/master` you start from; say in your result if a count or line moved.
2. The red control RED on the base, then GREEN after the change, both shown in the commit body (R2). A Postgres probe runs only on the row's own throwaway `hub-pg`, never against a live database.
3. One logical change. Subject `fix(r18-06-blocker-answer-no-like-wildcard, SPL-<row issue>): ...`; release note per csi-spl-doc/doc/help/release-notes.md. `Docs: none (<why>)` in the body (plan section 2, Notes).
4. Push `review/r18-06` and send the R7 grok seat that sha; land on master only with its PASS and the holder's GO (`do_spl_push_master`, rebase, no force).
5. Gates: `bash csi-spl-api/src/bash/tests/run-all-tests.sh` and `PRE_PUSH_TIER=full ./run -a do_check_pre_push` (a store change: Postgres, `hub-pg`).

## Never
Read no key, print no secret, name no host, OS user, box, bucket or live identifier (PUBLIC repo). No GCP or prd mutation. No owner-topic post. Report to the dispatch holder on the row's task.

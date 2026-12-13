# Row brief r20-07: r20-07-gosec-g101-false-positives-annotated (refactor round 20, 2026-12-13)

Epic: SPL-2402
Spec: csi-spl-doc/specs/011-spool-project-refactor
Class: refactor
Kind: simple_coding
Issue-Note: the spawn files it ("r20-07 gosec-g101-false-positives-annotated: refactor round 20 row, plan refactor-round-20-20261213-plan.md v1.0")
Topic: 61260ef8-afec-42bd-ab3c-3214234da67c (the round discussion; the holder may open a row topic and link it, rulebook 4.3)
Window: W=2026-12-10T21:51:44+02:00
Plan: csi-spl-doc/doc/md/refactor-round-20-20261213-plan.md (v1.0; sections 1.3, 2, 2.1, 2.2, 3)
Wave: 1, tonight
Vendor: claude (re-checked at placement; never mistral)
R7: a agy seat (cross-vendor; never mistral)
Box: the R7 agy seat where agy has quota (plan section 4 picked <box2> at 17:55Z; the holder re-reads `BOX_PICK_KIND=agy ./run -a do_spl_box_pick`); the claude author may sit on either box

## The finding, verbatim (plan 1.3)

| F | site and evidence on `539d99c150` |
|---|---|
| F3 | `.gosec-baseline.txt`: `G101|internal/auth/idp.go|1`, `G101|internal/auth/native.go|1`, `G101|internal/auth/oidc.go|1`, `G101|internal/wire/wire.go|1`; its own triage: "entropy false positives on OAuth/field-name string constants". The candidate constants (`grep`, not gosec): `idp.go:58` `googleTokenURL`, `:70` `GoogleTokenPath`, `:73` `FacebookTokenPath`; `native.go:31-35` the `ErrTok*` error tokens; `oidc.go:114` `linkedinTokenURL`; `wire.go:41` `TToken`, `:272` `TokenFromNotAnnounced`. Which line gosec flags per file is **not measured**: `gosec -severity high -include=G101 ./internal/auth/ ./internal/wire/` ran out of a 300 s budget on this box (17:57Z); the lane reads it with the gate (`cd csi-spl-iac && SEC_GOSEC=1 ./run -a do_sec_gosec`, CI `62_gosec.yml`). A count below its baseline line fails the gate (r5-05), so the annotation and the baseline line go in one commit. |

## The plan row, verbatim (R4)

| # | row (subject slug) | F | sites file:line (max 5) | test or red control (R2) | kind | vendor | R7 | wave |
|---|---|---|---|---|---|---|---|---|
| 07 | `refactor(r20-07-gosec-g101-false-positives-annotated)` | F3 | `api:internal/auth/idp.go`, `api:internal/auth/native.go`, `api:internal/auth/oidc.go`, `api:internal/wire/wire.go` (the 1 flagged line each, read with the gate), `.gosec-baseline.txt` | Each flagged constant gets `// #nosec G101 -- <why it is no credential>`, the r17-02 form; the 4 lines leave the baseline and its triage comment says none is left. No code line changes (C1: `git diff` shows comments and the baseline only). **Red control:** on base, delete one baseline line -> `do_sec_gosec` fails naming that file; after, the empty baseline passes; and an annotation removed after -> fails again. Test column: `cd csi-spl-iac && SEC_GOSEC=1 ./run -a do_sec_gosec` (the lane names its gosec version), `go build ./...`, `go vet ./internal/auth/ ./internal/wire/`, `go test ./internal/auth/ ./internal/wire/`. Budget a slow first gosec run on a cold Go build cache: the planner's ran out of 300 s (panel N5). | simple_coding | claude | agy | 1 |

- **r20-07:** read the 4 flagged lines with the gate; annotate each with its reason; empty the baseline.

## Files: ONLY
- `csi-spl-api/src/go/spool-hub-api/internal/auth/idp.go`
- `csi-spl-api/src/go/spool-hub-api/internal/auth/native.go`
- `csi-spl-api/src/go/spool-hub-api/internal/auth/oidc.go`
- `csi-spl-api/src/go/spool-hub-api/internal/wire/wire.go`
- `.gosec-baseline.txt`

## NOT
- every other r20 row's files: `.shellcheck-warning-baseline.txt`, `csi-spl-iac/src/bash/tests/check-pre-push.tst.sh`, `csi-spl-iac/src/bash/tests/check-weekly-full-scan.tst.sh`, `csi-spl-iac/src/bash/tests/py-cleancode.tst.sh`, `csi-spl-iac/src/bash/tests/satellite-actions.tst.sh`, `csi-spl-iac/src/bash/tests/workflow-tool-checksums.tst.sh`, `csi-spl-orc/src/bash/features/spawn-agents/scripts/agent-identity.py`, `csi-spl-orc/src/bash/features/spawn-agents/scripts/spool-mirror.py`, `csi-spl-orc/src/bash/run/spl-desk-rebox.func.sh`, `csi-spl-orc/src/bash/run/spl-invite-e2e.func.sh`, `csi-spl-orc/src/bash/run/spl-m3-e2e.func.sh`, `csi-spl-orc/src/bash/run/spl-spool-refresh.func.sh`, `csi-spl-orc/src/bash/run/spl-wd-ensure.func.sh`, `csi-spl-orc/src/bash/scripts/latency-probe.py`, `csi-spl-orc/src/bash/scripts/perf-budget.py`, `csi-spl-orc/src/bash/tests/no-literal-paths-spelled.baseline`;
- round 19's open rows (r19-03 parked SPL-7624 on `wip/c-219-r19-03`, r19-05 after it, r19-09 live): `csi-spl-wui/src/stores/channel-send.ts`, `csi-spl-wui/src/stores/channel.ts`, `csi-spl-wui/src/components/PollForm.vue`, `csi-spl-wui/src/pages/t/[task_id].vue`, `csi-spl-wui/tests/unit/cleancode.test.mjs`, `csi-spl-wui/tests/unit/send-one-object.test.mjs`, `csi-spl-wui/i18n/locales/ro.json`, `sk.json`, `pl.json`, `csi-spl-wui/i18n/i18n-untranslated-baseline.json`
- r18-04's `csi-spl-iac/src/bash/run/provision-firebase-dns.func.sh` and `csi-spl-iac/src/bash/tests/bash-cleancode.tst.sh`; r17-03's store DSN files (`c-845@<box2>`)
- `csi-spl-orc/src/bash/scripts/spec-import-issues.py` (`c-296@<box2>`, plan 2.2)
- nothing under `.github/`, `csi-spl-rdb/`, `csi-spl-cnf/`, a locale file or terraform; no other file.

## Do
1. Re-measure first: re-read the F row above on the `origin/master` you start from; say in your result if a count or line moved.
2. The red control RED on the base, then GREEN after the change, both shown in the commit body (R2).
3. One logical change. Subject `refactor(r20-07-gosec-g101-false-positives-annotated, SPL-<row issue>): ...`; release note per csi-spl-doc/doc/help/release-notes.md. `Docs: none (no behaviour change)`. Read which line gosec flags in each file with the gate itself; the plan did not measure it (F3). **Budget time:** the first `do_sec_gosec` on a cold Go build cache is slow, the planner's ran out of 300 s on one box (panel N5); run it in the background with a long timeout, not in a 2-minute call. The annotation and its baseline line go in one commit (a count under its baseline fails the gate, r5-05). Comments only in the Go files (C1). Name the gosec version in the body.
4. Push `wip/<your id>-r20-07` (not `review/`: holder rule c-003 msg 942a721f, the pre-push hook skips the gate on `wip/*`) and send the R7 seat that sha; land on master only with its PASS and the holder's GO (`do_spl_push_master`, rebase, no force).
5. Gates: `cd csi-spl-iac && ./run -a do_check_pre_push`, and every test the row's test column names.

## Never
Read no key, print no secret, name no host, OS user, box, bucket or live identifier (PUBLIC repo). No GCP or prd mutation. No owner-topic post. Report to the dispatch holder on the row's task.

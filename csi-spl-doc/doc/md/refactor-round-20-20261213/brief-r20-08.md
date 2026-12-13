# Row brief r20-08: r20-08-iac-tests-sc2034-and-dead-curl-guard (refactor round 20, 2026-12-13)

Epic: SPL-2402
Spec: csi-spl-doc/specs/011-spool-project-refactor
Class: refactor
Kind: tests
Issue-Note: the spawn files it ("r20-08 iac-tests-sc2034-and-dead-curl-guard: refactor round 20 row, plan refactor-round-20-20261213-plan.md v1.0")
Topic: 61260ef8-afec-42bd-ab3c-3214234da67c (the round discussion; the holder may open a row topic and link it, rulebook 4.3)
Window: W=2026-12-10T21:51:44+02:00
Plan: csi-spl-doc/doc/md/refactor-round-20-20261213-plan.md (v1.0; sections 1.3, 2, 2.1, 2.2, 3)
Wave: 1, tonight
Vendor: claude (re-checked at placement; never mistral)
R7: a grok seat (cross-vendor; never mistral)
Box: the R7 grok seat where grok has quota (plan section 4 picked <box2> at 17:55Z; the holder re-reads `BOX_PICK_KIND=grok ./run -a do_spl_box_pick`); the claude author may sit on either box

## The finding, verbatim (plan 1.3)

| F | site and evidence on `539d99c150` |
|---|---|
| F4 | `.shellcheck-warning-baseline.txt` (68 lines, `do_sec_shellcheck`, counts per code and file must equal it). `shellcheck -S warning -i SC2034` (0.10.0) on the 4 iac test lines: `iac:src/bash/tests/check-pre-push.tst.sh:56` `APP_PATH="$T"` and `check-weekly-full-scan.tst.sh:29` `APP_PATH=...` (read by the function each sources next), `satellite-actions.tst.sh:46` `GCP_ACCOUNT=...` inside the `do_gcp_pin_account` stub (read by the action under test), and `workflow-tool-checksums.tst.sh:33` `naked=$(grep -nE 'curl .*releases/download/.*\.(tar\.gz\|tgz)' "$WF" \| wc -l)`: the comment above it says "Guard against a future step that curls a release asset raw", and no line reads `naked` (`grep -n naked` -> line 33 only). So the guard is dead. Today no workflow curls a tarball (`grep -cE` of that pattern on each `.github/workflows/*.yml` -> 0 each), so asserting it is green now. |

## The plan row, verbatim (R4)

| # | row (subject slug) | F | sites file:line (max 5) | test or red control (R2) | kind | vendor | R7 | wave |
|---|---|---|---|---|---|---|---|---|
| 08 | `test(r20-08-iac-tests-sc2034-and-dead-curl-guard)` | F4 | `iac:src/bash/tests/workflow-tool-checksums.tst.sh:33`, `iac:src/bash/tests/check-pre-push.tst.sh:56`, `iac:src/bash/tests/check-weekly-full-scan.tst.sh:29`, `iac:src/bash/tests/satellite-actions.tst.sh:46`, `.shellcheck-warning-baseline.txt` (their 4 lines) | `workflow-tool-checksums.tst.sh` asserts `naked` is 0 (PASS/FAIL like its other checks). The 3 others keep their assignment with a `# shellcheck disable=SC2034  # read by the sourced <function>` line above it. The 4 lines leave the baseline (68 -> 64). **Red control:** a copy of the workflow with one raw `curl ... releases/download/x.tar.gz` line -> the test FAILs on the new assert (on base it passes: the dead guard); the real workflow -> PASS. And `do_sec_shellcheck` on base with the 4 lines deleted -> fails naming the 4 files; after -> passes. Test column: the 4 tests themselves, `cd csi-spl-iac && SEC_SHELLCHECK=1 ./run -a do_sec_shellcheck`, `./run -a do_check_pre_push_lint`. **R9** (a gate lane: it changes a test's assertion and a scanner baseline): its tests run under `PRE_PUSH_TIER=full` and once with every `PRE_PUSH_*` unset before its first push. | tests | claude | grok | 1 |

- **r20-08:** assert `naked`; 3 disable lines with their reason; delete 4 baseline lines.

## Files: ONLY
- `csi-spl-iac/src/bash/tests/workflow-tool-checksums.tst.sh`
- `csi-spl-iac/src/bash/tests/check-pre-push.tst.sh`
- `csi-spl-iac/src/bash/tests/check-weekly-full-scan.tst.sh`
- `csi-spl-iac/src/bash/tests/satellite-actions.tst.sh`
- `.shellcheck-warning-baseline.txt` (these 4 files' lines only)

## NOT
- every other r20 row's files: `.gosec-baseline.txt`, `csi-spl-api/src/go/spool-hub-api/internal/auth/idp.go`, `csi-spl-api/src/go/spool-hub-api/internal/auth/native.go`, `csi-spl-api/src/go/spool-hub-api/internal/auth/oidc.go`, `csi-spl-api/src/go/spool-hub-api/internal/wire/wire.go`, `csi-spl-iac/src/bash/tests/py-cleancode.tst.sh`, `csi-spl-orc/src/bash/features/spawn-agents/scripts/agent-identity.py`, `csi-spl-orc/src/bash/features/spawn-agents/scripts/spool-mirror.py`, `csi-spl-orc/src/bash/run/spl-desk-rebox.func.sh`, `csi-spl-orc/src/bash/run/spl-invite-e2e.func.sh`, `csi-spl-orc/src/bash/run/spl-m3-e2e.func.sh`, `csi-spl-orc/src/bash/run/spl-spool-refresh.func.sh`, `csi-spl-orc/src/bash/run/spl-wd-ensure.func.sh`, `csi-spl-orc/src/bash/scripts/latency-probe.py`, `csi-spl-orc/src/bash/scripts/perf-budget.py`, `csi-spl-orc/src/bash/tests/no-literal-paths-spelled.baseline`;
- round 19's open rows (r19-03 parked SPL-7624 on `wip/c-219-r19-03`, r19-05 after it, r19-09 live): `csi-spl-wui/src/stores/channel-send.ts`, `csi-spl-wui/src/stores/channel.ts`, `csi-spl-wui/src/components/PollForm.vue`, `csi-spl-wui/src/pages/t/[task_id].vue`, `csi-spl-wui/tests/unit/cleancode.test.mjs`, `csi-spl-wui/tests/unit/send-one-object.test.mjs`, `csi-spl-wui/i18n/locales/ro.json`, `sk.json`, `pl.json`, `csi-spl-wui/i18n/i18n-untranslated-baseline.json`
- r18-04's `csi-spl-iac/src/bash/run/provision-firebase-dns.func.sh` and `csi-spl-iac/src/bash/tests/bash-cleancode.tst.sh`; r17-03's store DSN files (`c-845@<box2>`)
- `csi-spl-orc/src/bash/scripts/spec-import-issues.py` (`c-296@<box2>`, plan 2.2)
- nothing under `.github/`, `csi-spl-rdb/`, `csi-spl-cnf/`, a locale file or terraform; no other file.

## Do
1. Re-measure first: re-read the F row above on the `origin/master` you start from; say in your result if a count or line moved.
2. The red control RED on the base, then GREEN after the change, both shown in the commit body (R2).
3. One logical change. Subject `test(r20-08-iac-tests-sc2034-and-dead-curl-guard, SPL-<row issue>): ...`; release note per csi-spl-doc/doc/help/release-notes.md. `Docs: none (no behaviour change)`. **R9** (gate lane): run the tests under `PRE_PUSH_TIER=full` and once with every `PRE_PUSH_*` unset before the first push. A `test(...)` subject does not close the row issue: put `Closes: SPL-<row issue>` in the body's last paragraph.
4. Push `wip/<your id>-r20-08` (not `review/`: holder rule c-003 msg 942a721f, the pre-push hook skips the gate on `wip/*`) and send the R7 seat that sha; land on master only with its PASS and the holder's GO (`do_spl_push_master`, rebase, no force).
5. Gates: `cd csi-spl-iac && ./run -a do_check_pre_push`, and every test the row's test column names.

## Never
Read no key, print no secret, name no host, OS user, box, bucket or live identifier (PUBLIC repo). No GCP or prd mutation. No owner-topic post. Report to the dispatch holder on the row's task.

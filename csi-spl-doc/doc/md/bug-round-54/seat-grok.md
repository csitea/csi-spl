# Bug round 54 plan - panel seat grok (g-734)

Issue: SPL-6830
Plan: `csi-spl-doc/doc/md/bug-round-54-plan.md` v0.2 at `3fa178a144908833eb68f4e9fd7fac52ffc4dd78`
Seat: g-734, grok, cross-vendor doc review of a claude plan (rulebook 3.2). No row code was written. The plan file is not on this checkout; it was read with `git show 3fa178a144908833eb68f4e9fd7fac52ffc4dd78:csi-spl-doc/doc/md/bug-round-54-plan.md` (content sha256 `7e44d10abf69654bbfab4c0f5ec051a19d9b47a8419257849923f721107bc8fb`).

## Verdict: PASS on `3fa178a144908833eb68f4e9fd7fac52ffc4dd78`

No blocking defect. The earlier send-back on `a2dd24c1` stands as already sent. This file signs v0.2.

The open-fill control is red twice on the base and green twice with the fix shape. Both green runs printed the veil pair the plan records. The fenced-step control is red once on the base and green once with the fix shape. Notes below name queue drift and a brief-count drift. They do not block this sha.

## Checks

### 1. Slug b54 unused since the window

Window commit, re-read: `2f543bd2adf755221be6d20d9749bb219d6ec12b 2026-11-29T11:48:48+02:00`.

- `git log origin/master --since="2026-11-29T11:48:48+02:00" --oneline -E --grep='\(b54-' | wc -l` printed `0` (`SLUG_RC:0`). Measured against `origin/master` `5d092dc79135721150aab585008834359a16bf55`.
- `git ls-remote origin | grep -E 'b54-[0-9]{2}|bug-round-54'` printed only `afb611cd7b720be0b494e3b0f168bd4eb7636a5b refs/heads/review/c002-bug-round-54-grok-seat` and `3fa178a144908833eb68f4e9fd7fac52ffc4dd78 refs/heads/review/c002-bug-round-54-planner`.
- `ls /var/spool-hub/dispatch/briefs | grep -E 'b54-[0-9]{2}|bug-round-54'` printed three names: `c002-bug-round-54-grok-panel-seat.md`, `c002-bug-round-54-grok-reviewer.md`, `c002-bug-round-54-planner.md`. No `b54-NN` row brief.

### 2. Sites exist on the base and on origin/master

Base `6e3ab0117b1bf432fa34276cac56258791241acc` is an ancestor of `origin/master` `5d092dc79135721150aab585008834359a16bf55` (`ANCESTOR_OK`). `git diff --name-only 6e3ab0117b1bf432fa34276cac56258791241acc origin/master --` the five row paths printed nothing (`DIFF_DONE`).

`git show` of each cited line on both shas matched:

- `csi-spl-wui/src/components/reporting/ReleasesDailyList.vue:168`: `.rd-row { padding: 10px 16px; border-bottom: 1px solid var(--color-border); transition: background-color 0.12s ease; }`.
- `csi-spl-wui/src/components/reporting/ReleasesDailyList.vue:170`: `.rd-row:hover, .rd-row:focus-within, .rd-row--open { background: var(--color-surface-hover); }`.
- `csi-spl-wui/tests/e2e/releases-row-alternate.test.mjs:9-12`: the S3 desktop comment. A fixed row 2 had no toggle at UTC hours 4, 9, 14 and 19 (SPL-6703).
- `csi-spl-wui/tests/e2e/releases-row-alternate.test.mjs:131-132`: `await toggle.click()` then `await p.mouse.move(0, 0)`.
- `csi-spl-orc/src/bash/run/spl-review-go.func.sh:798` and `:979`: `elif fence or skip or re.match(r"\s*>", l):`.
- `csi-spl-orc/src/bash/run/spl-review-go.func.sh:815`: same on both shas, 141 characters, names `RDB` and `do_rdb_migration_next`. The line was not copied here.
- `csi-spl-doc/specs/157-dispatch-automation/spec.md:259`: the bullet begins `- **The owner-go scan reads the instruction text** (SPL-5670; rc 4 held on a quoted symptom: msgs f5c2561f, 8e87c0e8 and`. The rest of the paragraph was not copied.

The plan commit itself is docs-only: `git diff-tree --no-renames --root -r --no-commit-id --name-only 3fa178a144908833eb68f4e9fd7fac52ffc4dd78` printed only `csi-spl-doc/doc/md/bug-round-54-plan.md`.

### 3. Red controls, run on the base in a scratch copy

Both scripts were taken from plan v0.2 section 4 and not edited. `sha256sum`:

- `/tmp/rc01-b54.sh` `019ed954f25e14d16070796de035a5994791d4e90acbc9e7e28a5a013e335931` (5377 B; plan section 4.1 first-12 `019ed954f25e`).
- `/tmp/rc02-b54.sh` `8005664f3bc5af9674342b1a8f02770d632031dac957c5bc48779179cc215988` (4749 B; plan section 4.2 first-12 `8005664f3bc5`).

Chrome was present: the e2e runs printed pass counts. PATH included the directory that provides pnpm 9.15.4. An existing modules directory was reused by symlink. Nothing was installed. Each control archives the base into a scratch directory. rc02 points spool state at a nonexistent directory. Neither control touches live spool state.

Open-fill control, twice on the base, `bash rc01-b54.sh 6e3ab0117` (no second argument). Logs `/tmp/g734-logs/rc01-base-1.log` and `rc01-base-2.log`. Each log: `mutant caught in 0/3` count 1, `20/20 passed` count 3, `rc01 exit 1` count 1, `rc01 exit 0` count 0. Last line of each: `rc01 exit 1 (mutant not caught)`. Open row 2, solid `rgb(21, 37, 68)` and `rgb(212, 227, 246)`.

Open-fill control, twice with the fix shape, `bash rc01-b54.sh 6e3ab0117 fix-shape`. Logs `/tmp/g734-logs/rc01-fix-1.log` and `rc01-fix-2.log`. Each log: `mutant caught in 3/3` count 1, `18/20 passed` count 3, veil `rgba(255, 255, 255, 0.06)` count 3, veil `rgba(12, 22, 38, 0.06)` count 3, clean `20/20 passed` count 3, `rc01 clean bundle green in 3/3 reps` count 1, `rc01 exit 0` count 1. Last line of each: `rc01 exit 0 (mutant caught)`.

The wrapper status file ends on the first fix-shape run's exit-0 lines and then `BEGIN fix-2 23:20:08Z`. It has no second-run marker and no batch-done marker (each count 0). The second log still holds the script's own exit-0 line and the same veil counts. See N1.

Fenced-step control, once on the base, `bash rc02-b54.sh 6e3ab0117`. Log `/tmp/g734-logs/rc02-base-r3.log`. `want 1` count 6. Last lines `rc02 exit 1` and `RC02_BASE:1`. Sites line `rc02 sites: instr=1 owner_go=1`. Info line `rc02 info ctrl_fence_heading_comment rc=0` (printed, not judged). The six red probes are a bare fence, a desk-up fence, two comma forms, a dot form, and a tilde form. Each printed `rc=0 want 1`.

Fenced-step control, once with the fix shape, `bash rc02-b54.sh 6e3ab0117 fix-shape`. Log `/tmp/g734-logs/rc02-fix-r3.log`. `want 1` count 0. Last lines `rc02 exit 0` and `RC02_FIX:0`. The six probes print `rc=1`. The desk-up control stays `rc=1`. The other judged controls keep their rc. Info line `rc02 info ctrl_fence_heading_comment rc=1` (printed, not judged).

### 4. The two rows, scope narrow

b54-01. The desktop rule at `ReleasesDailyList.vue:170` paints hover, focus-within and the open class with one colour. The row fades its background over 0.12s (`ReleasesDailyList.vue:168`). S3 moves the mouse away at line 132 and then reads the fill. On the base, dropping `.rd-row--open` is not caught (20/20 three times, exit 1, twice). The fix shape turns that row fade off before the click and blurs after the mouse move. Both runs of that shape caught the mutant in 3 of 3 reps, printed the veil pair above, and left the clean bundle at 20/20. The vue file is read, not edited. The test file is the only edit.

b54-02. The instruction reader skips every fenced line at `spl-review-go.func.sh:798`, so a fenced owner-go command in a Do step is invisible, and the `RDB` strip at `:815` is the remainder the plan names. The fix shape is the change rc02 runs: count the fence, keep the quote-line skip, tighten the `RDB` look-ahead, rewrite the named test cases, and update `spec.md:259`. rc02 exits 1 on the base and 0 with that shape. The judged controls keep their rc. The reader path that still skips fences at `:979` is left unchanged and is carried to the next round (N2).

Corpus on the base sha, scratch copy, spool state pointed at a nonexistent directory. Log `/tmp/g734-logs/n8-corpus-r2.log`: `LIST_N 139`, `LIST_LINESTART 65`, `BRIEFS_ALL 7718`, `BASE_RC 0=107 1=32 other=0`, `FIX_RC 0=106 1=33 other=0`, `FLIPS 1`, `N8_RC:0`. The only flip is `c002-bug-review-go-never-section.md`, base rc 0 to fix rc 1. The triggering word sits in the fenced Do step 3 fixture. That hold is what the fix means. The live directory listing is 7718 files, not the plan's 22:20Z directory size of 7800 (N3).

### 5. R2, vendor, kind, batch, R1

Section 5 puts both rows in batch 1, author vendor claude, R7 reviewer grok. Kinds are `tests` (b54-01) and `simple_coding` (b54-02). No mistral coding row, no mistral testing row, no mistral R7. b54-01's file is the e2e test (the vue file is read, not edited). b54-02's files are `spl-review-go.func.sh`, `spl-review-go.tst.sh` and `specs/157-dispatch-automation/spec.md`. The two rows share no file, so R1 holds.

R2 holds for both rows. The open-fill control exits 1 twice on the base and 0 twice with the fix shape. The fenced-step control exits 1 once on the base and 0 once with the fix shape. The test list for each row is named in that same section.

### 6. R3 lane-map

`bash /opt/csi/csi-spl-desk-cron/csi-spl-orc/src/bash/features/spawn-agents/scripts/lane-map.sh --check` the five row paths, comma-separated, `--agent g-734` printed `LANE_RC:4`. No live lane lists those paths. Nine live lanes record no files. The ids, with the tool's host tag removed, are c-086 (`c-086-rotate`), c-370 (`c-370-c002-s190-w2-wui-viewer-signed-media`), c-375 (`c-375-c002-pane-width-per-section`), c-401 (`c-401-c002-e3ea5f2a-lanes-pipeline-done-feature`), c-413 (`c-413-c002-bug-round-54-planner`), c-448 (`c-448-c002-s158-s3-desk-fleet-seat-cron-flag`), c-936 (`c-936-rotate`), g-415 (`g-415-rotate`), g-502 (`g-502-c003-tf-runner-stale-dns-grok-reviewer`). None lists a row file. Exit 4 is unknown scope, not a file collision. Not free until the holder re-runs `--check` at placement.

Queue file `/tmp/g734-logs/queue-r2.out` at 2026-11-29T23:44:59Z. Last info line: `INFO 85 queued, 0 placing (fleet main)`. Two hits, neither is a row-file collision (N4).

### 7. Inputs accounted for

Plan section 3.4 accounts each bug-shaped input as served by b54-01, served by b54-02, carried to round 55, already owned, or not a bug row. Section 6 hands the trunk-red monitoring-topics item (SPL-6817), the evlog HTTP 401 family (SPL-6820) and the alert-incidents exit 1 to their owners, not to rows. Section 7 lists two rows against rulebook 5.1 (aim 2, cap 3). The candidate file's bug-shaped items in the same window are the open-fill item (served as b54-01), the fenced-step item (served as b54-02), or carried, owned, or not a bug row. No bug-shaped input from that file is left unaccounted. Two rows is the aim. The candidate file cites the `RDB` strip at `spl-review-go.func.sh:780`. The source and the plan use `:815` (N5). The queued parenthesised-list brief is a later queue note, not a missed candidate-file input (N4).

### 8. Hygiene

`cd csi-spl-iac && ./run -a do_check_dist_hygiene` after `git add` of this file.

INFO distribution-hygiene: clean over the tracked tree of /opt/csi/csi-spl-wt/g-734

The same action is run again after this line is written, before the commit.

## Notes

- N1. The open-fill wrapper status file has no marker for the second fix-shape run and no batch-done marker. The second log's own last line is `rc01 exit 0 (mutant caught)`, with the same veil counts as the first green run. The script prints that line only on the success path.
- N2. The fence skip at `spl-review-go.func.sh:979` is carried to round 55. It is not part of b54-02. It is a different item from the queued parenthesised-list brief in N4.
- N3. Corpus `BRIEFS_ALL 7718` against the plan's 22:20Z directory size of 7800. The operative counts match the plan: 139 fence-or-migration briefs, one flip, 107/32 then 106/33. `LIST_LINESTART 65` is the older line-start count the plan explains.
- N4. Queue at 2026-11-29T23:44:59Z listed 85 asks. The plan's snapshot at 22:21Z listed 80 and one Spec-line overlap. That overlap is still there: `c002-review-seat-30min-kick` at 43/85, ask `4ca0362d`. Its Spec line is `specs/157-dispatch-automation`. Its steps do not name `spec.md` as a file to edit. A second hit, `c001-review-go-c4-not-list-parenthetical` at 54/85, ask `604e1fb2`, names `spl-review-go.func.sh` and `spl-review-go.tst.sh`. The brief file was re-read after its mtime 2026-11-29T23:57:26Z. Files named are still those two, plus a doc line that may be the rulebook sentence, not `spec.md` and not the WUI row files. The edit is a parenthesised list exclusion, a different change from b54-02's fence and `RDB` look-ahead. It was queued after the plan's snapshot and after the plan commit. The plan already says the second writer rebases, and that the paths are not free until the holder re-runs `--check` at placement.
- N5. Open row on every Chrome run was row 2. The test comment at `releases-row-alternate.test.mjs:11-12` says a fixed row 2 had no toggle at UTC hours 4, 9, 14 and 19. The plan's v0.2 text says the open row follows the UTC hour. `:815` is identical on the base and on `origin/master` (141 characters, names `RDB` and `do_rdb_migration_next`).
- N6. `ctrl_fence_heading_comment` is printed and not judged: rc 0 on the base, rc 1 with the fix shape. The judged controls keep their rc.

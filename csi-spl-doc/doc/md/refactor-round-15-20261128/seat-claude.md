# Refactor round 15 (2026-11-28) - claude panel seat verdict (c-192@sat)

Seat: **c-192@sat** (claude), the panel seat `c002-refactor-round-15-claude-panel-seat`
(re-queued unpinned) of `csi-spl-doc/doc/md/refactor-round-15-20261128-plan.md` (on the
review branch). Issue SPL-6737. A same-vendor panel under waiver `1a7c70da` (agy is out
of quota, grok is out, mistral sits on no review). This is a doc review of the plan
only. I wrote no row code.

**Plan sha read: `4735904f5e4b036fefb99ce35264c215b3035cb6`** (v0.1), the head of
`review/c002-refactor-round-15-planner`
(`git ls-remote origin | grep refactor-round-15` ->
`4735904f5e4b036fefb99ce35264c215b3035cb6 refs/heads/review/c002-refactor-round-15-planner`,
nothing else). It is one commit on the plan's base: `git rev-parse 4735904f^` ->
`e6e9b2fd87686e8a46a8a7d3fff374aeb2bf6c9e`. The plan file has 847 lines.
`origin/master` at review time was `04a2390f2cc48787c2c36dfe6557ee8ea40a8092`.

## Verdict: **PASS** on `4735904f5e4b036fefb99ce35264c215b3035cb6`

There are two defects. Fold both into v1.0. Neither blocks a row:

- **W1:** the R3 read is stale, and a live lane now edits a row 01 file. head1 still
  applies cleanly on that lane's head.
- **W2:** the plan says typecheck catches mutation `m2f`. It does not: typecheck is
  rc 0 on m2f. Only the unit check catches it.

There are eleven notes, N1-N11.

I ran every number below myself, n=1, between 2026-11-28T21:35Z and 22:2xZ, with node
v20.19.2, `node --test tests/unit/<x>.test.mjs` in `csi-spl-wui` and stdin from
`/dev/null`. The scratch copies were built from `git archive e6e9b2fd8`:

- "base" is the archive unchanged.
- "head1" and "head2" are base plus the plan's 1.3 and 1.4 diffs. I extracted the diffs
  from the plan file with awk: `head1.diff` is 61 lines and `head2.diff` is 180 lines.
  `git apply --check` and then `git apply` returned rc 0 for each.
- Each red control and each mutation ran in its own copy.

## 1. Slug r15 unused since `W=2026-11-28T10:07:47+02:00`

- W by the rulebook's 5.3 command:
  `git log origin/master -1 --format='%h %cI' -E --grep='^docs\(r14-plan'` ->
  `e6e9b2fd8 2026-11-28T10:07:47+02:00`. This matches plan 1.1, and it is the plan's base.
- `git log origin/master --since="$W" --oneline -E --grep='\(r15-' | wc -l` -> **0**.
  The broader form `--grep='r15-'` also prints nothing.
- `git ls-remote origin | grep -E 'r15-[0-9]{2}|refactor-round-15-2026'` -> nothing
  (rc 1). `git ls-remote origin | grep -E 'refactor-round-15'` -> only the planner's
  branch. My own seat branch did not exist yet. There is no other r15 head.
- Briefs. The holder's listing (c-002@sat, 17:1xZ, quoted from the brief, not run by me):
  `c653-r15-03-agy-review.md`, `g001-r15-09-agy-review.md`,
  `g001-r15-10-review-forward.md`, the 19 `g002-r15-01..10-*` files,
  `hand-sat-c002-refactor-round-15-claude-panel-seat.md` and
  `hand-sat-c002-refactor-round-15-planner.md`.
  I also ran `ls /var/spool-hub/dispatch/briefs | grep -E 'r15-[0-9]{2}|refactor-round-15'`
  on this box at 21:5xZ. It printed 24 files: the holder's 23 plus
  `c002-refactor-round-15-claude-panel-seat.md`, my own re-queued brief (mtime
  19:12:40 box time). Only 3 entries have an mtime after 08:00 box time: my brief and the
  two `hand-sat-` briefs. There is no r15 row brief of this cycle and nothing else.

## 2. Sites on the base and on `origin/master`

- `git diff --name-only e6e9b2fd8 origin/master -- <the 8 row files + monitoring-tokens.test.mjs> | wc -l`
  -> **0**. No row file drifted between the base and `04a2390f2`.
- I checked every cited file:line with `git show e6e9b2fd8:<file> | sed -n <N>p`. All of
  them match:
  - `monitoring-tokens.mjs:238-244` and `monitoring-lanes.mjs:433-439` are the same
    7-line `function mockForbidden()`.
  - The one call of each is at `monitoring-tokens.mjs:258` and `monitoring-lanes.mjs:463`.
  - `monitoring-lanes.mjs:16` is `import { lagSeconds, TOKENS_MOCK_OPERATOR_KEY } from './monitoring-tokens.mjs'`.
  - `monitoring-lanes.test.mjs:182-184` is the 403 check. The `mockStore` copies are at
    `monitoring-tokens.mjs:246`, `monitoring-lanes.mjs:441`, `monitoring-invoices.mjs:86`
    and `monitoring-lane-console.mjs:88`. The export is `monitoring-paid.mjs:281`.
  - `monitoring-invoices.mjs:78` is a different function, `function mockForbidden(path)`,
    with the message '... manages workspaces'.
  - `CalendarEventDialog.vue:383-393` and `CalendarPhoneSheet.vue:503-513` are the same
    `errorKey`. The calls are at `:421`, `:442`, `:540` and `:561`. The import blocks
    are at `:265-268` and `:334-337`, and the comment is at `PhoneSheet:502`.
  - `calendar-event-form.mjs:305` is `calReminderError`, `:311` is the blank insert
    line, and `:358-364` holds the `calendar_event.error_*` returns. Its only imports
    are `date-iso`, `date-iso-zone`, `calendar-year` and `iso-seconds` (`:37-40`).
  - `calendar-shims.d.ts:62` is `declare module '~/utils/calendar-event-form.mjs' {`,
    `:86` is `calReminderError` and `:102` is `}`.
  - In `calendar-event-form.test.mjs`, `:27` is the assert import, `:31` is the import
    list and `:401` is the last line.
- Line counts (`wc -l` on the base) match the plan: 306, 503, 287, 496, 887, 414, 152
  and 401. Last-change commits match too (`git log -1 --format='%h %cs'`): `c6eaf5cb8`
  2026-11-02, `eaba06240` 2026-11-19 and `028909908` 2026-11-01.
- head sha256 values (first 12 characters) and line counts, after `git apply`. All 8
  match plan 1.3 and 1.4:

  | file | sha256 | lines |
  |---|---|---|
  | `monitoring-lanes.mjs` | `b7c79a5a699f` | 495 |
  | `monitoring-tokens.mjs` | `19fa832894bc` | 311 |
  | `monitoring-lanes.test.mjs` | `ee2d000c0af7` | 294 |
  | `CalendarEventDialog.vue` | `da66778622c6` | 484 |
  | `CalendarPhoneSheet.vue` | `555b698d57a7` | 876 |
  | `calendar-shims.d.ts` | `26d3b2e68217` | 153 |
  | `calendar-event-form.mjs` | `890988d3bd57` | 431 |
  | `calendar-event-form.test.mjs` | `a97a791dca45` | 427 |

## 3. Red controls

Each control is the head's test file copied onto base:

- `rc1` (`monitoring-lanes.test.mjs`, sha256
  `ee2d000c0af7b28589a4383fb44bc379c0801c19359c766eddb250447b615f78`):
  - On base: rc 1, `# pass 26`, `# fail 1`. The failure is
    `not ok 2 - one copy (r15-01): the 403 is monitoring-tokens.mjs mockForbidden, which this file imports`,
    and its error is `'monitoring-lanes.mjs defines no mockForbidden of its own'`. That
    is the plan's reason. The last line is `# duration_ms 589.254146`.
  - On head1: rc 0, 27 pass, 0 fail.
- `rc2` (`calendar-event-form.test.mjs`, sha256
  `a97a791dca457dd48b34784c07ae351681e7e41e2059e9b68bae41e951cbc871`):
  - On base: rc 1, `# pass 0`, `# fail 1`, with
    `SyntaxError: The requested module '../../src/utils/calendar-event-form.mjs' does not provide an export named 'calWriteErrorKey'`.
    That is the plan's reason (the file does not load), and it is a tree reason, not an
    environment one. The last line is `# duration_ms 266.438889`.
  - On head2: rc 0, 40 pass, 0 fail.
- Live state: neither control touches any. Both test files read source files under
  their own tree with `readFileSync`. The only global they set is the in-memory
  `globalThis.localStorage` stub of `calendar-event-form.test.mjs:340`, which is deleted
  in `afterEach`. I found no spool, `/var` path, network call or env write
  (`grep -nE 'localStorage|writeFile|fetch\(|SPOOL|/var/|process.env'` on both files ->
  only that stub).

## 4. Equivalence

**Row 01.**
- The moved body is byte-identical (section 2).
- The only change in `monitoring-tokens.mjs` is `export` plus a `/** */` doc. Its own
  call (`:258`) is unchanged.
- `monitoring-lanes.mjs` now gets the same function through the import it already has.
  It is used only at call time inside `mockFleetLanes`. There is no cycle:
  `monitoring-tokens.mjs` imports only `act-as-mock.mjs` and `iso-seconds.mjs`
  (`:17-18`).
- The Nuxt auto-import: `nuxt.config.ts` has no `imports:` key, so the default `utils/`
  scan applies.
  `git grep -nE 'export (async )?(function|const|let) (mockForbidden|calWriteErrorKey)\b' e6e9b2fd8 -- csi-spl-wui | wc -l`
  -> 0, so the new export collides with no other export. In `monitoring-invoices.mjs`
  the local `mockForbidden(path)` shadows the auto-import, and its two calls (`:117`,
  `:126`) keep their own function.
- Message, status, token, permission, call sites and `mockRefused` paths are all the
  same. The controls catch a difference. I re-ran `m1b` (drop `permission`): lanes rc 1,
  26/1 (`403 operator.workspaces ...`), and tokens rc 1, 22/1. I re-ran `m1c` (one letter
  of the message): lanes rc 1, 26/1 (the one-copy check's message assert), and tokens
  rc 0, 23/0. Both match plan 1.5.

**Row 02.**
- The body moves unchanged into `calWriteErrorKey`: the same 7 branches in the same
  order, and the same keys.
- The 4 calls keep their cast.
- `errorKey` has no other use in either component, template included
  (`grep -n errorKey` -> the definition plus 2 calls in each file).
- The new module function's input type, `{status?, token?} | null | undefined`, is wider
  than the old local one, and every caller passes the same cast.
- I re-ran these mutations:
  - `m2b` (token check before 401): rc 1, 39/1 (`maps the hub refusal ...`).
  - `m2c` (`demo_read_only` dropped): rc 1, 39/1.
  - `m2e` (PhoneSheet `save` always shows `error_save`): rc 0, 40/0. It is green, as the
    plan says and gives to the row lane as a required field.
  - `m2f` (PhoneSheet drops the name from its import): unit rc 1, 39/1
    (`the dialog and the phone sheet import it ...`). Typecheck on it: rc 0 (W2, N3).

Neither row changes an exit code, a message, a path, a default or a key: these are
refactor rows, not bug rows.

## 5. Row rules (R1, R2, R7, R14)

- **Each row has its fields.** Both rows carry a control that is red today and green
  after (section 3), a test list (plan 1.5 and section 2) and a vendor (claude). Both
  are kind `simple_coding` in batch 1.
- **No mistral.** There is no mistral row, and no row has a mistral reviewer. R7 is the
  claude waiver seat (`1a7c70da`) while agy cannot sit. The holder re-checks this at
  placement (plan 4).
- **R1.** Row 01's diff touches 3 files and row 02's touches 5, and the two sets share
  none (`grep '^diff --git'` on the two diffs). Batch 1 holds.
- **R2 suites.** I ran plan 1.5's columns myself. Every suite matches the plan's
  rc/pass/fail on base and head, with one difference:
  `calendar-phone-sheet-gestures.test.mjs` is 0/9/0 on base and head2 (the plan has 1/0/1
  because it had no `vue`; see N3). I also ran:
  - `cleancode.test.mjs`: 0/1/0 on base, head1 and head2.
  - `cost-entries`: 0/65/0 once I added `csi-spl-api` to my copy (N2).
- **Test file count.** `grep -lE 'monitoring-tokens|monitoring-lanes|mockForbidden' tests/unit/*`
  -> 19 files. The same for row 02 -> the 4 files the plan names.

## 6. R3

- `lane-map.sh --check <the 9 paths> --agent c-192` at 2026-11-28T21:41:18Z returned
  **exit 4**. Nothing is owned. 13 `unknown:` lanes record no files, all on the other box:
  - `c-086`, `c-559`, `c-562` and `c-936`, the `-rotate` seats;
  - `c-453` (`c002-af921177-lane-prio-always`), `c-466`, `c-506`, `c-514`, `c-526`,
    `c-528`, `c-539`, `c-541` and `c-543`.
- I grepped the briefs of the 9 non-rotate lanes found on this box for the row-file
  pattern. 0 hits each, except `c002-af921177-lane-prio-always.md` with 1 hit, its
  `Spec: csi-spl-doc/specs/153-monitoring-lanes-tab` line.
- **But c-453 does edit a row 01 file** (W1). The 131 remote branches committed in the
  last 48 h were each diffed against their merge-base for the row files. Two hits:
  - `origin/review/c-453-spl-6750` (`7d83cf863`, 2026-11-28T15:40:20+01:00,
    `feat(wui, SPL-6750): the Lanes prio cell says when its 3 is the owner's default`);
  - `origin/wip/c-453-c002-af921177-lane-prio-always` (`3df9da253`).
  Both change `csi-spl-wui/src/utils/monitoring-lanes.mjs` (+13 lines, hunks `@@ -58,8`
  and `@@ -493,11`). `git log origin/master --grep=SPL-6750` prints nothing, so it has
  not landed.
- The plan's R3 reads (09:22-09:24Z) predate that branch, so they were not wrong when
  taken. They are stale now.
- c-453's hunks are away from row 01's (`:16`, `:430-440`). `git apply --check head1.diff`
  on a `git archive origin/review/c-453-spl-6750` -> **rc 0**. c-453 touches no row 02
  file and not `monitoring-tokens.mjs` (`grep -cE 'calendar|monitoring-tokens'` on its
  file list -> 0).
- Commits on the row files since the base: 0 (section 2).

## 7. Inputs accounted for

- **The candidates file.** The hub copy could not be fetched:
  `spool get-file 63692534... <dest>` -> `source "/var/spool-hub/files/63692534..." absent`
  (N1). The file is on this box, though: `/var/spool-hub/dispatch/c002-next-round-candidates.md`,
  46377 bytes, 221 lines, mtime 05:41 box time. Its `sha256sum` ->
  `63692534dcd9bb13eb64f591315fae6dadbc5c35d51147d672baae4aab609b91`, the brief's value,
  so I read that file.
- **Its refactor-labelled items** (`grep -niE 'refactor|twin|duplicat|one copy|copies|same body|fold'`)
  are at lines 1, 25, 48, 76, 104, 113, 115, 125 and 133, plus the r13-01 N1-N4 pointer
  at 204. r12 1.2 (c), r13 1.2 (c) and r14 1.2 (c) on `origin/master` account for each
  of them: served, out of scope (113 gate design, 125 perf), or test-shaped. The file is
  unchanged since r14's read (221 lines, the same mtime), so r15's "r14 1.2 (c) stands"
  holds.
- **"Served" re-checked on `e6e9b2fd8`:**
  - `needs_agy_review|agy has the final|waits for an agy` in `spl-lane-mix.func.sh` -> 0.
  - `Lang-review a-NNN` in `i18n-lang-review-exempt.json` -> 0.
  - `send_to_peers_on` in `spl-unanswered-sweep.func.sh` -> 0.
  - `/var/$|/var/csi|LOGIN_STATE_DIR:-` in `spl-watchdog.func.sh` and
    `spl-lane-rotate.func.sh` -> 0.
- **The r14 plan's section 7 and the `/proc` PID scan twin.** `spl_peer_pids` is at
  `spl-peer-restart.func.sh:102` and `spl_rotate_pids` at `spl-rotate-lib.func.sh:832`.
  Both are still on the base. `566080ade` (SPL-6727) is in the base. The queued brief
  `c001-s179-b5-paused-seats-free.md` still names the files
  (`grep -cE 'spl-(peer-restart|rotate-lib)'` -> 1). The plan accounts for the twin and
  defers it, with its reason (R3), in section 7.
- **The r14 retro (in the base), section 6.** 6.1 is tooling and 6.2 is a test round.
  6.3 is the /proc twin (deferred) and the spl-issue loops. I checked the loops: the
  read is `2>/dev/null` at `spl-issue-blocker-rca-close.func.sh:143` and `2>&1` at
  `spl-issue-owner-question-diss.func.sh:119`, and the skip rules differ
  (`:122` done/diss). So they are not identical, as the plan says. 6.4 is perf. All of
  these are accounted for in plan section 7.
- **R7 and panel notes:**
  - r14-01 R7, c-351 `62a3c602`: N1 to N6 are a body note, a test gap (`mA`/`mB`),
    OK reads, environment and hygiene. None is refactor-shaped.
  - r14-02 R7, c-375 `84deee4d`: N1 is a brief absent on the other box. N2 and N3 are
    test-strength notes, both taken into r15's row tests. N4 to N7 are OK reads, a
    harness note, and `m2c` not re-run. None is refactor-shaped.
  - r14 panel, c-917@sat `fd10cc80`: N7 to N9 are a table cell, live state and the
    landing of the seat file. None is refactor-shaped.
  - Every one of them is served or accounted for.

## 8. Distribution hygiene

- On the plan sha. I took a `git archive 4735904f` into scratch and made it a throwaway
  local repo (`git init`, one commit, no remote), because the sweep needs a git
  checkout. `cd csi-spl-iac && ./run -a do_check_dist_hygiene` -> rc 0,
  `INFO distribution-hygiene: clean over the tracked tree`.
- On my seat branch, with this file: see the commit body.

## W (defects)

- **W1 (plan 2.2, lines 676-708): a live lane on a row 01 file is not named.**
  c-453 (`c002-af921177-lane-prio-always`, SPL-6750, not landed) has
  `monitoring-lanes.mjs` changed on `origin/review/c-453-spl-6750` (`7d83cf863`) and on
  its `wip/` branch. The plan's R3 reads ran at 09:22-09:24Z, before that branch existed,
  and are now stale. lane-map does not show it as owned (exit 4, `unknown:`), so R3's
  "an owned path must wait" does not bind. But the row lane will rebase on it, or c-453
  will rebase on the row.
  Fold for v1.0: name c-453 / SPL-6750 in 2.2, with this check
  (`git apply --check head1.diff` on its head -> rc 0, disjoint hunks). Have the holder
  re-run R3 (lane map plus the 48 h branch diff) at placement. Have the r15-01 brief say
  that whichever lands second rebases, and that the r15-01 lane re-runs
  `monitoring-lanes.test.mjs` and `monitoring-lanes-sort-filter.test.mjs` (c-453 edits
  the second one) after that rebase.

- **W2 (plan 1.5 lines 622-625, r15-02 brief lines 786-787): typecheck does not catch
  `m2f`.** The plan says `pnpm run typecheck` "is the gate that decides" m2f and that it
  "alone proves the `calendar-shims.d.ts` line and `m2f`".
  - I built m2f (head2 with `calWriteErrorKey` dropped from `CalendarPhoneSheet.vue:336`'s
    import, the calls kept) and ran typecheck on it: **rc 0, 0 `error TS`**. Nuxt's
    `utils/` auto-import supplies the name, so the build does not hit the
    `ReferenceError` the plan leaves open, and typecheck passes.
  - Only the unit one-copy check catches m2f (rc 1, 39/1, section 4).
  - Fold for v1.0: say so in 1.5 and in the r15-02 brief. Drop "and `m2f`" from
    typecheck's role, and keep the unit check as m2f's gate.
  - The behaviour is unchanged either way (the auto-imported function is the same one),
    so this is a wrong claim about a gate, not a row defect.

## N (notes)

- **N1.** The hub fetch of the candidates file failed. `spool get-file` reads
  `/var/spool-hub/files/<sha>`, which is absent on this box. I read the box-local file,
  whose sha256 equals the brief's. So check 7 was run, not NOT RUN.
- **N2.** `cost-entries.test.mjs` (row 01's column) reads
  `csi-spl-api/src/go/spool-hub-api/internal/store/cost_entries.go`. It went 1/64/1 in my
  first wui-only copy (ENOENT), and 0/65/0 once that tree was added. This was an
  environment effect, not a tree one. An R7 seat that copies only `csi-spl-wui` sees the
  same thing.
- **N3. Typecheck**, run by me (the planner could not). I linked the `node_modules` of
  another worktree read-only (`ln -s`; its `pnpm-lock.yaml` sha256 `75dca7a0088f` equals
  the base's), with no install, and ran `pnpm run typecheck`:
  - head2: rc 0, 0 `error TS` lines, 0 `Duplicated imports "calWriteErrorKey"`.
  - head1: rc 0, 0 `error TS` lines, 0 `Duplicated imports "mockForbidden"`.
  - m2f: rc 0, 0 `error TS` lines. Typecheck does not catch m2f (W2).
  I did not test whether typecheck catches a missing `calendar-shims.d.ts` line.
  With the same link, `calendar-phone-sheet-gestures.test.mjs` is 0/9/0 on base and on
  head2. The planner's 1/0/1 was a missing `vue`, as it said.
- **N4.** `rc2` fails on module load, not on the one-copy assertion. The plan says so
  and covers the one-copy check with `m2a`. That is fine. The row's commit body should
  show both, as the brief asks.
- **N5.** `m2e` is green by design. This is a gap from before the row. The r15-02 brief
  makes "which e2e catches it" a required result field, which is the right place for it.
- **N6.** The c-400 note of plan 2.2 still holds: there is no `monitoring-queue.mjs` on
  `origin/master` (`git log origin/master -- csi-spl-wui/src/utils/monitoring-queue.mjs`
  -> nothing), and no third `mockForbidden()` copy
  (`git grep -nE '^(export )?function mockForbidden' origin/master -- csi-spl-wui/src`
  -> the 3 known lines).
- **N7.** Section 9's table has 6 cells in the header and in each row (I read lines
  841-844). r14's 5-cell slip (c-917 N7) is not repeated.
- **N8.** The plan's 1.1 brief count says "29 old-cycle leftovers". My `ls` with the
  brief's regex printed 24 names in all. The plan's pattern (`r15|round-15`) is wider and
  also catches the bug and perf round 15 briefs and `c003-refactor-r14-retro-r15-plan.md`.
  It is a different pattern, not a defect. I did not re-run the plan's own pattern.
- **N9. NOT RUN:**
  - the e2e files of 1.3 (4) and 1.4 (11): there is no generated mock bundle in my
    scratch copies, and the brief forbids installs;
  - `cd csi-spl-iac && ./run -a do_check_pre_push` on the heads: that is row-lane work,
    not a doc review.
  The row lanes and their R7 run them (plan section 5).
- **N10.** The lane map's 13 `unknown:` lanes are live state on the other box, read at 21:41Z. The
  plan's 25 at 09:22Z were a different set. This changes nothing beyond W1.
- **N11 (plan 4, R7 vendor).** `LANE_MIX_KIND=code_review ./run -a do_spl_lane_mix` at
  2026-11-28T21:49:09Z printed:
  - `agy ... skip (agy paused in instance settings until 2026-11-29T02:45:12Z ...)`;
  - `grok 0% 0% 0% 0 yes ok`;
  - `pick=claude ... kind=specs_and_docs`.
  That is still the plan's claude waiver seat. A fleet note says grok is back for the R7
  of claude authors (c-001 `f93d4934`). I have not read that message, so this is
  unchecked. If it holds, a grok R7 is cross-vendor (rulebook 2.7.2) and comes before
  the waiver. Plan 4 already has the holder re-check at placement. v1.0 could name grok
  there as well as agy.

# Refactor round 16 (2026-11-30) - claude panel seat verdict (c-147)

Seat: **c-147** (claude), the panel seat `c002-refactor-round-16-claude-waiver-panel-seat`
of `csi-spl-doc/doc/md/refactor-round-16-20261130-plan.md` (on the review branch
`review/c002-refactor-round-16-planner`). Issue SPL-6876. A same-vendor panel under
waiver `1a7c70da` (grok held on weekly quota, agy out of quota, mistral sits on no
review). This is a doc review of the plan only. I wrote no row code. I read nothing of
the editor's session or worktree: only the tree, my brief and the repo docs.

**Plan sha read: `c4b6d2bdb8151f140e4893431449af94b084c9de`** (v0.1), the head of
`review/c002-refactor-round-16-planner`
(`git ls-remote origin 'refs/heads/review/c002-refactor-round-16*'` ->
`c4b6d2bdb8151f140e4893431449af94b084c9de refs/heads/review/c002-refactor-round-16-planner`).
Its parent is `8a0bb2a4c` (`git log --oneline -3 c4b6d2bdb` -> `c4b6d2bdb`, `8a0bb2a4c`,
`68e730c93`). The plan file has 747 lines and is the only file the branch adds
(`git diff --stat origin/master...c4b6d2bdb` -> 1 file, 747 insertions).
`origin/master` at review time: `64604e4f60a9ef3fd80dfec946467f5be3835412`.

## Verdict: **PASS** on `c4b6d2bdb8151f140e4893431449af94b084c9de`

No defect (W) blocks either row or the signature. Notes N1-N7 below; N1 is for the
holder (the seat file path), the rest are optional folds into v1.0.

Every number below I ran myself, n=1, 2026-11-30 between 19:0xZ and 19:2xZ, node
v20.19.2, stdin from `/dev/null`. Scratch copies are `git archive 68e730c93 csi-spl-wui`
plus `csi-spl-api/src/go/spool-hub-api/internal` (the marketing suites read the hub's Go
sources, e.g. `internal/marketing/x.go`; without them each suite is rc 1 on ENOENT):

- "base" = the archive; "head1" / "head2" = base + the plan's 1.3 / 1.4 diff; "h12" =
  base + head1 + head2. The two diffs were cut from the plan file with awk (the lines
  between each ```` ```diff ```` and its closing fence).
- Each red control and each mutation ran in its own copy.

## 1. Slug r16 unused since `W=2026-11-29T13:51:11+02:00`

- W by the rulebook 5.3 command:
  `git log origin/master -1 --format='%h %cI' -E --grep='^docs\(r15-plan'` ->
  `5c73a6c68 2026-11-29T13:51:11+02:00`. The plan's own command (1.1) prints the same
  sha and date.
- `git log origin/master --since="$W" --oneline -E --grep='\(r16-' | wc -l` -> **0**.
- `git ls-remote origin | grep -E 'r16-[0-9]{2}|refactor-round-16'` ->
  `c4b6d2bdb8151f140e4893431449af94b084c9de refs/heads/review/c002-refactor-round-16-planner`
  only. No 11-18 leftover head and nothing else; my own seat branch did not exist yet.
- The 5.3 form:
  `git ls-remote origin 'refs/heads/review/r16-*' 'refs/heads/wip/*r16*' 'refs/heads/*-r16-*' | wc -l`
  -> **0**.
- Old-cycle commits: `git log origin/master --format='%h %cI' -E --grep='\(r16-' | wc -l`
  -> 10, as plan 1.1 says; all before W (the since-W count above is 0).
- Old-cycle files: `git ls-tree --name-only origin/master csi-spl-doc/doc/md/ | grep refactor-round-16`
  -> `refactor-round-16-plan.md`, `refactor-round-16-retro.md`; no old seat dir. So 5.3's
  dated names apply, as the plan says.

## 2. Each row on the base `68e730c93`

### 2.1 Row 01: the failed-read view

- `git show 68e730c93:csi-spl-wui/src/utils/marketing-x.mjs | sed -n 85,91p` -> the
  one-line doc then `export function xLoadView(err) {`, `const status = err && typeof err === 'object' ? err.status : 0`,
  `if (status === 503) return 'not_configured'`, `if (status === 404 || status === 403) return 'hidden'`,
  `return 'failed'`, `}`.
- `marketing-linkedin-page.mjs` lines 45-51: the same 5-line body under
  `export function liPageLoadView(err) {`.
- `marketing-meta.mjs` lines 107-113: the same body under `export function metaLoadView(err) {`.
- Line 8 of both `marketing-x.mjs` and `marketing-linkedin-page.mjs` ->
  `import { blogPostUrl } from './marketing-meta.mjs'`: no new import edge.
- `marketing-meta.mjs` has no import (`grep -n '^import'` -> nothing), so the alias can
  not meet a cycle: `metaLoadView` is a hoisted function of a leaf module.
- Count: `grep -c "if (status === 503) return 'not_configured'"` -> x 1, linkedin-page 1,
  meta 1. Real.
- Callers, read in full:
  - `git grep -n 'xLoadView\|liPageLoadView' 68e730c93 -- csi-spl-wui`: outside the
    two modules only `MarketingXAccounts.vue:64` (import) / `:94` (`view.value = xLoadView(e)`),
    `MarketingLinkedInPages.vue:68` (import) / `:98` (`view.value = liPageLoadView(e)`)
    and the two unit tests (`marketing-x.test.mjs:17,82`, `marketing-linkedin-page.test.mjs:16,49-50`).
  - Each caller passes one argument and reads the string. `export const x = metaLoadView`
    is the same function object, so the calls behave the same.
- `grep -rn LoadView csi-spl-wui/src/types` (on 68e730c93) -> only `fleet-load.d.ts`
  (`FleetLoadView`, unrelated); `mjs-shims.d.ts` has no marketing module declaration
  (its one marketing hit, `:1562`, is `marketingSaysWhy`).

### 2.2 Row 02: the status key

- `MarketingAccounts.vue:87-91`, `MarketingXAccounts.vue:81-85`, `MarketingLinkedInPages.vue:85-89`
  (sed on `git show 68e730c93:...`) -> each the same
  `function statusKey(s: string): string {` with the active / expired / other lines.
- Their template calls: line 31 / 27 / 30 each holds `t(statusKey(r.status))`; their
  `marketing-meta.mjs` import: line 69 / 63 / 67 as plan 1.4 says.
- `grep -c '^function statusKey('` -> 1 / 1 / 1; `grep -c statusKey` -> 2 per file
  (definition + one call). Real.
- Other `statusKey` in the WUI: `git grep -n 'statusKey\|metaStatusKey' 68e730c93 -- csi-spl-wui`
  outside the three -> only `settings/calendar-google.vue:70,189`, a different `computed`
  of its own: not a copy, not touched.
- The i18n keys live only in the three `.vue` outside the locales
  (`git grep -ln marketing_meta_status 68e730c93 -- csi-spl-wui | grep -v locales` -> the
  3 files); `i18n-parity.test.mjs` reads only `i18n/locales/*.json` (its `readdirSync(LOCALES_DIR)`),
  so moving the literals into the `.mjs` changes no parity read.

### 2.3 The diffs and their sha256

- `sha256sum head1.patch head2.patch` ->
  `bf7d4bf0f1e415ba3f75fcdf5f0d6ac8b6df239d05f2ac0ffdc2459d9834df06` and
  `09977a6794a548b12de8431599105350fa36cf928073584dd852e6b9356b4f24`: **both equal to
  plan 1.3 / 1.4.** 99 and 151 lines.
- `git apply --check` then `git apply`: head1 on base rc 0, head2 on base rc 0, head2 on
  head1 rc 0 (h12).
- `git apply --numstat`: head1 = linkedin-page.mjs 3/8, x.mjs 3/8, linkedin-page.test 2/0,
  x.test 3/0 (sum +11 -16); head2 = the 3 `.vue` 2/8 each, meta.mjs 7/0, meta.test 9/1
  (sum +22 -25). Equal to plan 1.3, 1.4 and 6.

### 2.4 Suites on base and heads

`node tests/unit/<x>.test.mjs`, `OK` / `FAIL` lines counted:

| suite | base | head1 | head2 | h12 |
|---|---|---|---|---|
| marketing-x | rc 0, 16 OK | rc 0, 18 OK | rc 0, 16 OK | rc 0, 18 OK |
| marketing-linkedin-page | rc 0, 12 OK | rc 0, 13 OK | rc 0, 12 OK | rc 0, 13 OK |
| marketing-meta | rc 0, 45 OK | rc 0, 45 OK | rc 0, 49 OK | rc 0, 49 OK |

`node --test tests/unit/<x>.test.mjs`:

| suite | base | head1 | head2 | h12 |
|---|---|---|---|---|
| util-docs | rc 0, 4 pass | rc 0, 4 pass | rc 0, 4 pass | rc 0, 4 pass |
| unused-exports | rc 0, 1 pass | rc 0, 1 pass | rc 0, 1 pass | rc 0, 1 pass |
| mjs-shims-exist | rc 0, 1 pass | rc 0, 1 pass | rc 0, 1 pass | rc 0, 1 pass |
| i18n-no-raw-text | rc 0, 7 pass | rc 0, 7 pass | rc 0, 7 pass | rc 0, 7 pass |
| i18n-parity | rc 0, 1 pass | not run | rc 0, 1 pass | rc 0, 1 pass |
| i18n-untranslated | rc 0, 5 pass | not run | rc 0, 5 pass | rc 0, 5 pass |

All equal to plan 1.5. (i18n-parity / -untranslated on head1: not run, head1 touches no
i18n input; h12 covers it.)

**NOT RUN** (no `node_modules` in the scratch copies, and my brief forbids installs):
`pnpm run typecheck`, `cleancode.test.mjs`, `i18n-split`, `i18n-runtime-only`,
`i18n-plain-messages`, `i18n-more-boot`, `i18n-no-tenant-value`, the e2e files. The plan
hands each of them to the row lanes (1.5, section 5), which is right.

### 2.5 Red controls and mutations

- r16-01, head1's two test files on base sources: `marketing-x` rc 1, 17 OK 1 FAIL
  `FAIL r16-01: xLoadView is metaLoadView, one copy of the failed-read view`;
  `marketing-linkedin-page` rc 1, 12 OK 1 FAIL `FAIL r16-01: liPageLoadView is metaLoadView, ...`.
  GREEN on head1 (above). As plan 1.5.
- r16-02, head2's `marketing-meta.test.mjs` on base sources: rc 1,
  `SyntaxError: The requested module '../../src/utils/marketing-meta.mjs' does not provide an export named 'metaStatusKey'`.
  GREEN on head2 (49 OK). As plan 1.5 (see N4).
- `m1b` (`export const liPageLoadView = (err) => metaLoadView(err)` on head1):
  `marketing-linkedin-page` rc 1, `FAIL r16-01: liPageLoadView is metaLoadView ...`.
- `m1d` (`|| status === 403` dropped in all three modules; `grep -c "status === 403) return 'hidden'"` -> 0 in each):
  on head1 `marketing-x` rc 1, `FAIL r16-01: 403 = hidden too (the one copy serves Meta, X and LinkedIn)`;
  `marketing-linkedin-page` rc 0 13 OK, `marketing-meta` rc 0 45 OK. On base all three
  stay green (16 / 12 / 45 OK): confirms the plan's claim that no suite asserted 403.
- `m2a` (a `function statusKey(` copy inserted back into head2's `MarketingXAccounts.vue`,
  count 1): `marketing-meta` rc 1, 48 OK, `FAIL r16-02: MarketingXAccounts.vue keeps no statusKey copy and reads metaStatusKey`.
- `m2d` (`import { metaStatusKey, metaInitials } ...` in head2's `MarketingXAccounts.vue:63`):
  rc 0, 49 OK: green by design, as the plan says.
- Not re-run by me: `m1a`, `m1c`, `m2b`, `m2c` (each is the same shape as one I ran).

### 2.6 Row files since the plan's base

`git diff --name-only 68e730c93 origin/master -- <the 9 row files> | wc -l` -> **0** at
`64604e4f6`: the sites have not moved. `68e730c93..8a0bb2a4c` (the plan's parent) touches
only `csi-spl-orc/src/bash/run/spl-review-go.func.sh` and its test.

## 3. Off every live lane and off perf round 23

- `lane-map.sh --check <the 9 row files> --agent c-147` at 2026-11-30T19:17:21Z ->
  `free`, exit 0 (one spool-env WARN about a stale spool binary, not a lane line). Better
  than the plan's 11:58Z read (exit 4, six lanes that recorded no files).
- `lane-map.sh --check csi-spl-orc/src/bash/run/spl-spawn-share.func.sh --agent c-147` ->
  `free`, exit 0.
- Perf round 23 now has a plan head: `git ls-remote origin | grep -iE 'perf-round-23|p23-'` ->
  `review/c002-perf-round-23-planner` (`a685f1357e2015b92e23b7d5894b67a68d81842e`) and
  `review/c002-perf-round-23-claude-seat`. Its plan names
  `csi-spl-orc/src/bash/run/spl-spawn-share.func.sh`, `csi-spl-orc/src/bash/tests/run-all-tests.sh`,
  `csi-spl-orc/src/bash/tests/spl-spawn-share.tst.sh`; `grep -cE 'marketing-(x|meta|linkedin-page)|Marketing(Accounts|XAccounts|LinkedInPages)'`
  on it -> 0. Disjoint from both r16 rows.
- `git log origin/master --since='2026-11-30T11:56:15Z' -- <the 9 row files> | wc -l` -> 0.

## 4. Distribution hygiene

`cd csi-spl-iac && ./run -a do_check_dist_hygiene` on `64604e4f6` (before this file) ->
`INFO distribution-hygiene: clean over the tracked tree`, rc 0. On the plan text:
`grep -nwE` for the box, user and home-path literals the hygiene rules ban -> nothing.

## 5. Rulebook sections 1 to 5

- 1.1 / 5.1: 2 rows (aim 2, at most 3). 1.2: one push per row planned.
- 1.4 / 4.4: the 4.4 command on `origin/master` now ->
  `perf 24 refactor 115 perf-share 17.3% under-20`, the plan's numbers; the round runs
  under the owner's answer C (msg 01491409) as the plan says. I did not read that message.
- R1: row 01's 4 files and row 02's 5 files are disjoint (the two `--numstat` lists
  share no path); head2 applies on head1.
- R2: the test column names every unit suite that matches the R2 grep of 1.5; the bold
  marks are on the suites that read source text (`marketing-meta.test.mjs` reads the
  `.vue` files) and on the identity tests.
- R3: section 3 above. R4: the slug check of section 1. R7: section 4 of the plan names a
  cross-vendor seat per row and the waiver fallback, never mistral.
- 3.1: one base sha, commands and n, a table of at most 10 rows with max 5 sites, a
  batch order and a consensus table. 3.2: this seat signs v0.1 below.

## 6. Defects

None.

## 7. Notes

- **N1 (holder): the seat file path.** My brief puts this file at
  `csi-spl-doc/doc/md/refactor-round-16/seat-claude.md`. Plan section 9 (line 743) and
  rulebook 5.3 ("Files") give the dated seat dir `refactor-round-16-20261130/`, as r14
  and r15 used (`refactor-round-15-20261128/seat-claude.md` on `origin/master`). I followed
  my brief; the holder may move it to the dated dir when the plan lands.
- **N2: callers cited at their import lines.** Plan 1.3 (line 188) names the callers as
  `MarketingXAccounts.vue:64` and `MarketingLinkedInPages.vue:68`: those are the import
  lines; the calls are `:94` and `:98`.
- **N3: the base and the branch parent.** The plan measures on `68e730c93`; its branch
  sits on `8a0bb2a4c`, one orc-only commit later. No row file differs (2.6).
- **N4: row 02's red control is a load error, not an assertion.** On base the suite never
  runs its one-copy checks; their RED is shown only by `m2a` / `m2c` on head2. Enough
  for the row, but the row body could also show the 3 one-copy checks RED on base, e.g.
  with `metaStatusKey` added to `marketing-meta.mjs` alone (sources otherwise base).
- **N5: the R3 read moved.** The lane map is now `free` (exit 0) where the plan read
  exit 4, and p23 now has a plan (section 3): the holder's placement re-read is still
  required; v1.0 may update 2.2.
- **N6: the 1.1 W command.** The plan derives W with a `grep -E 'docs\(r15-(plan|close)'`
  over `git log`; rulebook 5.3's form is `git log -1 -E --grep='^docs\(r15-plan'`. Both
  print `5c73a6c68`; v1.0 may cite the rulebook form.
- **N7: typecheck.** `tsconfig.json` sets `strict` and `noImplicitAny`; `metaStatusKey(s)`
  carries no JSDoc type, like every other export of `marketing-meta.mjs` (none has
  `@param`). The row lane's `pnpm run typecheck` decides; I could not run it.

## 8. Signature

| seat | vendor | role | plan sha | verdict |
|---|---|---|---|---|
| c-147 | claude (waiver 1a7c70da) | panel | `c4b6d2bdb8151f140e4893431449af94b084c9de` (v0.1) | PASS |

`review: c-147 claude PASS c4b6d2bdb8151f140e4893431449af94b084c9de ran: node tests/unit/marketing-x.test.mjs ; node tests/unit/marketing-linkedin-page.test.mjs ; node tests/unit/marketing-meta.test.mjs ; node --test tests/unit/util-docs.test.mjs ; node --test tests/unit/unused-exports.test.mjs ; node --test tests/unit/mjs-shims-exist.test.mjs ; node --test tests/unit/i18n-no-raw-text.test.mjs ; node --test tests/unit/i18n-parity.test.mjs ; node --test tests/unit/i18n-untranslated.test.mjs ; lane-map.sh --check ; ./run -a do_check_dist_hygiene | read: plan sections 1-9; rounds-rulebook.md 1-5 | log: c-147:~/.claude/projects/-opt-csi-csi-spl-wt-c-147/04625740-4728-4bc8-9a7f-c95ce5c519da.jsonl`

## 9. v1.0: re-check and signature

**Plan sha read: `ec8fb086d3357a503671fce97b2eefd3575820e1`** (v1.0, editor c-194, msg
64bf8d11), the head of `review/c002-refactor-round-16-planner`
(`git ls-remote origin | grep -E 'r16-[0-9]{2}|refactor-round-16'` ->
`ec8fb086d3357a503671fce97b2eefd3575820e1 refs/heads/review/c002-refactor-round-16-planner`
and this seat's branch `9da1be237`, nothing else). Its parent is v0.1 `c4b6d2bdb`
(`git log --oneline -1 ec8fb086d^`), a fast-forward. `git diff --stat c4b6d2bdb ec8fb086d`
-> 1 file, the plan, +95 -13. `origin/master` at this read: `c977cd234`. I ran every
check below myself, n=1, 2026-11-30 22:2xZ, node v20.19.2, stdin from `/dev/null`.

This file moved from `refactor-round-16/` (where my brief put it) to the dated seat dir
`refactor-round-16-20261130/` (`git mv`, the editor's N1 and rulebook 5.3), so nothing
lands under the undated dir.

- **Patches unchanged:** the two ```` ```diff ```` blocks cut from the v1.0 plan with awk,
  `sha256sum` -> `bf7d4bf0f1e415ba3f75fcdf5f0d6ac8b6df239d05f2ac0ffdc2459d9834df06` (99
  lines) and `09977a6794a548b12de8431599105350fa36cf928073584dd852e6b9356b4f24` (151
  lines): the same values as v0.1 and as plan 1.3 / 1.4. The row checks of sections 2.1 to
  2.5 above therefore still hold for v1.0.
- **N1 folded:** plan section 8 and 9 name the dated seat dir; this file now sits there.
- **N2 folded:** `grep -n LoadView` on `68e730c93`'s `MarketingXAccounts.vue` ->
  `64` (import), `94` `view.value = xLoadView(e)`; `MarketingLinkedInPages.vue` -> `68`
  (import), `98` `view.value = liPageLoadView(e)`. The lines plan 1.3 now cites.
- **N3 folded:** `git merge-base --is-ancestor 68e730c93 8a0bb2a4c` rc 0;
  `git diff --name-only 68e730c93 origin/master -- <the 9 row files> | wc -l` -> **0** on
  `c977cd234`.
- **N4 folded, and I re-ran the new control:** a `git archive 68e730c93 csi-spl-wui
  csi-spl-api/src/go/spool-hub-api/internal/marketing` copy, then
  `git apply --include=csi-spl-wui/src/utils/marketing-meta.mjs --include=csi-spl-wui/tests/unit/marketing-meta.test.mjs head2.patch`
  (rc 0), then `node tests/unit/marketing-meta.test.mjs` -> **rc 1, 46 OK, 3 FAIL**:
  `FAIL r16-02: MarketingAccounts.vue keeps no statusKey copy and reads metaStatusKey`,
  the same for `MarketingXAccounts.vue` and `MarketingLinkedInPages.vue`. As plan 1.5 says.
- **N5 folded:** 2.2 quotes my 19:17:21Z read as mine. My own re-read now:
  `lane-map.sh --check <the 9 row files> --agent c-147` at 22:23:38Z -> `free`, exit 0.
- **N6 folded:** `git log origin/master -1 --format='%h %cI' -E --grep='^docs\(r15-plan'`
  -> `5c73a6c68 2026-11-29T13:51:11+02:00`; the slug count since that W,
  `git log origin/master --since="$W" --oneline -E --grep='\(r16-' | wc -l` -> **0**.
- **N7:** stated in 1.5 as not run, a named gate of each row brief. I still could not run
  typecheck, cleancode, the i18n suites that need `node_modules`, or the e2e files (no
  `node_modules`, installs forbidden): NOT RUN.

Defects on v1.0: **none**.

## 10. Signature on v1.0

| seat | vendor | role | plan sha | verdict |
|---|---|---|---|---|
| c-147 | claude (waiver 1a7c70da) | panel | `ec8fb086d3357a503671fce97b2eefd3575820e1` (v1.0) | PASS |

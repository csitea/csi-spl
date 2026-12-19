# Perf round 26 - panel seat r2 (agy, fresh)

Verdict: **PASS** on `ace713ba5b74c2da277ccaece3c9a02e92f581bc` (`review/c-131-perf-round-26-editor-r2`, v1.0).

Reviewed `csi-spl-doc/doc/md/perf-round-26-plan.md` (section 4 `/search?q=` bullet, row 01, window paragraph, section 9) and `csi-spl-doc/doc/md/perf-round-26/editor.md` (sections 3 and 7) at `ace713ba5b74c2da277ccaece3c9a02e92f581bc`, against `origin/master` (`f456692681`).

## Checks

### 1. Plan and editor files read at `ace713ba5b`

- `git show ace713ba5b74c2da277ccaece3c9a02e92f581bc:csi-spl-doc/doc/md/perf-round-26-plan.md | nl -ba` -> 283 lines (v1.0; W1 folded via option 2, N1 both window dates noted, N2 no change, N3 vendor status and section 5 updated).
- `git show ace713ba5b74c2da277ccaece3c9a02e92f581bc:csi-spl-doc/doc/md/perf-round-26/editor.md | nl -ba` -> 235 lines (section 7 re-read on `f456692681`).
- `git diff origin/master ace713ba5b74c2da277ccaece3c9a02e92f581bc -- csi-spl-wui` -> empty (WUI tree on `ace713ba5b` is identical to `origin/master` `f456692681`).

### 2. SearchPanel argument (W1, option 2)

Every cited `file:line` was verified at `ace713ba5b74c2da277ccaece3c9a02e92f581bc` (identical to `origin/master`):

- `git show ace713ba5b74c2da277ccaece3c9a02e92f581bc:csi-spl-wui/src/utils/i18n-first-screen.mjs | nl -ba | sed -n '10,17p;135,145p'` -> `FIRST_SCREEN_PAGES` lists `index`, `lobby`, `login`, `t-task_id`, `channel-name`, `dm-peer` (`search` absent); `isFirstScreenRoute(route)` at lines 138-141.
- `git show ace713ba5b74c2da277ccaece3c9a02e92f581bc:csi-spl-wui/src/plugins/i18n-more.client.ts | nl -ba | sed -n '25,45p;85,105p'` -> `needsMore(to)` returns `true` when `!isFirstScreenRoute(to)` (lines 32-36); `if (needsMore(boot)) await boundedWait(load(routeLocale(boot)))` at lines 93-94.
- `git show ace713ba5b74c2da277ccaece3c9a02e92f581bc:csi-spl-wui/src/utils/i18n-more-boot.mjs | nl -ba | sed -n '12,18p'` -> `export const MORE_WAIT_MS = 4000` at line 15.
- `git show ace713ba5b74c2da277ccaece3c9a02e92f581bc:csi-spl-wui/src/pages/search.vue | nl -ba | sed -n '1,30p'` -> `onMounted` calls `search.openPanel(q)` and `void navigateTo(localePath('/'), { replace: true })` at lines 18-22.
- `git show ace713ba5b74c2da277ccaece3c9a02e92f581bc:csi-spl-wui/src/stores/search.ts | nl -ba | sed -n '95,108p'` -> `openPanel(query)` sets `panelOpen.value = true` and calls `void s.run(query)` at lines 98-104.

Assessment:
- On a normal cold `/search?q=` load (second catalogue arrives within `MORE_WAIT_MS = 4000`), `i18n-more.client.ts:93-94` awaits the second catalogue during boot before `search.vue` mounts, so the `te()` gate adds no wait there. Past the 4 s bound (a held/stuck chunk), `SearchPanel` waits for the catalogue rather than rendering raw keys while the home page and top bar render.
- The new e2e case in `on-demand-words-wait.test.mjs` (row 01 and section 4) is specific enough to catch a regression: it tests both `en` and `fi`, holds the second catalogue past the boot's 4 s bound on a cold `/search?q=<term>`, asserts the home page renders with no panel and no raw key, and once released asserts the panel opens on its own with translated text and runs the query (`stores/search.ts:98-104`). Section 4 also adds an interleaved `n=5` timing check (parent vs change) with a drop rule if `SearchPanel` slows cold `/search?q=` beyond the larger spread (keeping option 1 as fallback: `-63` keys, `-1074 B`).

### 3. Catalogue script re-run (editor.md section 7)

Re-run read-only in a temp copy of `csi-spl-wui` with `node_modules` linked (Node `v20.20.2`):

```text
base keys 1114 gz 17626 raw 68360
ActAsPicker: keys -33 gz -681
SearchPanel: keys -26 gz -249
ChannelConfirmDialog: keys -14 gz -238
CommandPalette: keys -16 gz -162
A4: keys 1114 -> 1025 (-89) gz 17626 -> 16283 (-1343)
A3-no-SearchPanel: keys 1114 -> 1051 (-63) gz 17626 -> 16552 (-1074)
```

Matches editor.md section 7's claimed `1114` keys / `17626 B` and `-89` keys / `-1343 B` (`-63` keys / `-1074 B` without `SearchPanel`).

### 4. Rulebook 4.4 and 4.1

- Rulebook 4.4 count (`git fetch -q origin master && git log origin/master --since='14 days ago' --format=%s | ...`):
  `perf 1 refactor 24 perf-share 4.0% under-20` (matches plan and editor.md section 7).
- Rulebook 4.1: baselines name sha, method, and `n` (`ci_home_gzip_kb` `325.1` KB, `n=3` on gate 10 runs `50465057537`, `50456114728`, `50452203123`; catalogue `1114` keys / `17626 B`, deterministic `n=1` on `f456692681`). Expected values (`about -1.3 KB`, `-89` keys / `-1343 B`) and drop rules (`< 0.5 KB` saving; `n=10` paint p50; `n=5` cold `/search?q=` p50) are stated.
- Ceiling citations verified at `ace713ba5b`: `perf-budgets.json:9` (`"ci_home_gzip_kb": 348.5,`), `:37` (`"ci_home_gzip_kb": 347.1`), `calendar.test.mjs:38` (`const HOME_KB = 348.5`).

### 5. Slug `p26` free

- `git log origin/master --oneline -E --grep='\(p26-' | wc -l` -> `0`
- `git ls-remote origin | grep -E 'p26-[0-9]{2}|perf-round-26'` ->
  - `ace713ba5b74c2da277ccaece3c9a02e92f581bc	refs/heads/review/c-131-perf-round-26-editor-r2`
  - `37b6cb04f2c834f9ac237ddd58aa06a557a13eb4	refs/heads/review/c003-perf-round-26-agy-seat`
  - `f5c2c5e9659aa67d2e085a724ae64a91da4b194b	refs/heads/review/c003-perf-round-26-planner`

### 6. Collisions (R3)

- `lane-map.sh --check` on row 01's 9 files (`i18n-first-screen.mjs`, `ActAsPicker.vue`, `SearchPanel.vue`, `ChannelConfirmDialog.vue`, `CommandPalette.vue`, `i18n-split.test.mjs`, `on-demand-words-wait.test.mjs`, `perf-budgets.json`, `calendar.test.mjs`) -> **exit 4**: no live lane lists any of those paths; 18 live lanes record no files (`unknown`, re-checked by the holder at placement per R3).

### 7. Distribution hygiene

- `cd csi-spl-iac && ./run -a do_check_dist_hygiene` -> exit 0 (`distribution-hygiene: clean`).

## Defects

None.

## Notes

- **N1 (R3 at placement):** 18 live lanes currently record no files in `lane-map.sh`; re-check at row placement.
- **N2 (section 9 sha):** `perf-round-26-plan.md:282` lists `c-131`'s `plan sha` as `v1.0 (named to the holder)` since the author cannot self-cite its own commit sha inside the commit.

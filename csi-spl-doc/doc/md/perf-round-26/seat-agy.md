# Perf round 26 (p26) — panel seat (a-101, agy)

- **Target:** `csi-spl-doc/doc/md/perf-round-26-plan.md` and `csi-spl-doc/doc/md/perf-round-26/editor.md` on `review/c003-perf-round-26-planner`
- **Plan sha:** `f5c2c5e9659aa67d2e085a724ae64a91da4b194b` (v0.1, 2026-12-18)
- **p25 close sha:** `b806390be7be3bd2fc5e0d46bef758a31e68f77e`
- **Verdict:** **FAIL** on `f5c2c5e9659aa67d2e085a724ae64a91da4b194b` (1 blocking defect W1; 3 notes N1–N3)

## Checks

### 1. Slug p26 unused before the plan
```text
$ git log origin/master --oneline -E --grep='\(p26-' | wc -l
0
$ git ls-remote origin | grep -E 'p26-[0-9]{2}|perf-round-26'
f5c2c5e9659aa67d2e085a724ae64a91da4b194b	refs/heads/review/c003-perf-round-26-planner
$ git ls-tree --name-only origin/master csi-spl-doc/doc/md/ | grep -c 'perf-round-26' || true
0
```

### 2. Measurements (4.1, 4.4) and cited file:lines
- **4.4 perf-share count** on `origin/master` (`c4f23e0c19`):
  ```text
  $ git fetch -q origin master && git log origin/master --since='14 days ago' --format=%s | grep -oE '^(test|refactor|ci|fix|feat|perf)\((p[0-9]+|r[0-9]+)-[0-9]{2}-' | sed -E 's/^[a-z]+\(//; s/-$//' | sort -u | awk '/^p/{p++} /^r/{r++} END{t=p+r; printf "perf %d refactor %d perf-share %s %s\n", p, r, (t ? sprintf("%.1f%%", 100*p/t) : "n/a"), (t == 0 ? "no-rows" : (5*p >= t ? "floor-met" : "under-20"))}'
  perf 1 refactor 24 perf-share 4.0% under-20
  ```
- **Gate 10 baseline runs** cited in `editor.md` section 2:
  ```text
  $ for id in 50178569280 50182799983 50185442575; do gh api "repos/csitea/csi-spl/actions/runs/$id" --jq '"\(.id) \(.head_sha[0:9]) \(.conclusion)"'; done
  50178569280 04e9065e2 success
  50182799983 a16de7120 success
  50185442575 ffaa9a7ac success
  ```
- **Cited `file:line` references** on `origin/master` (`c4f23e0c19`):
  - `csi-spl-wui/src/utils/i18n-first-screen.mjs:23`: `export const ON_DEMAND_COMPONENTS = {`
  - `csi-spl-wui/src/components/UserMenu.vue:262`: `<LazyActAsPicker v-if="actAsUsed" :open="actAsOpen" @update:open="actAsOpen = $event" />`
  - `csi-spl-wui/src/layouts/default.vue:67`: `<LazySearchPanel v-if="shellIn && searchStore.panelOpen" />`
  - `csi-spl-wui/src/layouts/default.vue:187`: `<ClientOnly><LazyCommandPalette v-if="globalKeys.paletteOpen.value" /></ClientOnly>`
  - `csi-spl-wui/src/components/ChannelSidebar.vue:495`: `<LazyChannelConfirmDialog`
  - `csi-spl-wui/src/components/ChannelSidebar.vue:504`: `<LazyChannelConfirmDialog`
  - `csi-spl-doc/specs/027-spool-performance/contracts/perf-budgets.json:9`: `"ci_home_gzip_kb": 348.5,`
  - `csi-spl-doc/specs/027-spool-performance/contracts/perf-budgets.json:37`: `"ci_home_gzip_kb": 347.1`
  - `csi-spl-doc/specs/027-spool-performance/contracts/perf-budgets.json:42`: `"ci_home_gzip_kb_basis": ...`
  - `csi-spl-wui/tests/e2e/calendar.test.mjs:38`: `const HOME_KB = 348.5`
  - `csi-spl-wui/src/components/TopBar.vue:466`: `try { timerLoad.value = !!localStorage.getItem('spool.hours-timer') } catch { /* no storage */ }`
- **e2e files naming `SearchPanel` or `search-panel`**:
  ```text
  $ git grep -l -E 'SearchPanel|search-panel' origin/master -- csi-spl-wui/tests/e2e/ | wc -l
  24
  ```

### 3. First-screen closure, ceiling, counting test and red control
- **ActAsPicker**, **ChannelConfirmDialog**, and **CommandPalette** open only on user click/key action (`UserMenu.vue:223,262`, `ChannelSidebar.vue:495,504`, `layouts/default.vue:187`).
- **SearchPanel** does NOT open only on click/user action on `/` (`csi-spl-wui/src/pages/search.vue:18-22` calls `search.openPanel(q)` on mount) — see **W1**.
- Ceiling lowers in the same commit (`perf-budgets.json:9,37,42`, `calendar.test.mjs:38`); counting tests (`i18n-split.test.mjs`, `on-demand-words-wait.test.mjs`, `perf-budget.py bundle`) and red controls are named.

### 4. Collisions (`lane-map.sh --check`)
```text
$ bash /opt/csi/csi-spl-desk-cron/csi-spl-orc/src/bash/features/spawn-agents/scripts/lane-map.sh --check csi-spl-wui/src/utils/i18n-first-screen.mjs,csi-spl-wui/src/components/ActAsPicker.vue,csi-spl-wui/src/components/SearchPanel.vue,csi-spl-wui/src/components/ChannelConfirmDialog.vue,csi-spl-wui/src/components/CommandPalette.vue,csi-spl-wui/tests/unit/i18n-split.test.mjs,csi-spl-wui/tests/e2e/on-demand-words-wait.test.mjs,csi-spl-doc/specs/027-spool-performance/contracts/perf-budgets.json,csi-spl-wui/tests/e2e/calendar.test.mjs,csi-spl-doc/doc/md/perf-round-26/seat-agy.md --agent a-101
(exit 4: no live lane lists any of them, 42 live lane(s) record no files: their scope is unknown, not free)
```

### 5. Distribution hygiene
```text
$ cd csi-spl-iac && ./run -a do_check_dist_hygiene
distribution-hygiene: clean over the tracked tree of /opt/csi/csi-spl-wt/a-101
```

## Defects

- **W1 (`perf-round-26-plan.md:102,158-161`):** `SearchPanel` does not open only on a user click/action. `csi-spl-wui/src/pages/search.vue:18-22` calls `search.openPanel(q)` inside `onMounted()` and navigates to `/` (`void navigateTo(localePath('/'), { replace: true })`), so a cold load of a `/search?q=...` link (bookmark or copied hit) opens `LazySearchPanel` (`csi-spl-wui/src/layouts/default.vue:67`) at first paint. Behind a `te()` gate, a cold `/search?q=...` load waits for the second catalogue before rendering the panel — the same cold-load first-paint wait for which section 6 (`perf-round-26-plan.md:191`) excluded `HoursTimer`, `FlowList`, `TenantNotMember`, and `FirstRunChecklist`. Meanwhile, the row's `on-demand-words-wait.test.mjs` spec (`perf-round-26-plan.md:102`) tests only `"a search from the top bar"` with the second catalogue held. In v1.0, either:
  1. drop `SearchPanel` from row 01 (the remaining 3 components — `ActAsPicker`, `ChannelConfirmDialog`, `CommandPalette` — total ~1081 B core catalogue gzip individually, above the 0.5 KB drop line; re-run the group measurement), OR
  2. keep `SearchPanel` with an explicit stated reason why a cold `/search?q=...` redirect wait is acceptable and add an e2e case in `on-demand-words-wait.test.mjs` covering `/search?q=...` with the second catalogue held.

## Notes

- **N1 (Window timestamp, `perf-round-26-plan.md:36-40`):** `W=2026-12-05T01:29:21+01:00` (`d4177705b`) was read before `b806390be7` (the p25 close commit, `2026-12-18T04:14:49+02:00`) lands. Once `b806390be7` lands on master, `git log origin/master -1 --format='%h %cI' -E --grep='^docs\(p25-plan'` will return `b806390be7`'s date; v1.0 should adopt `b806390be7`'s timestamp (or note both, as `perf-round-25-plan.md` did).
- **N2 (p25 close `b806390be7`):** `csi-spl-doc/doc/md/perf-round-25-retro.md` on `b806390be7` states honestly that `p25-02` (`SPL-7413`) was superseded by `SPL-7606` (`ae098278a`) and measured no gain (line 28: `superseded, measured no gain`; lines 56-68: `SPL-7606 took its gain first`, `first-screen-static.test.mjs` 10 pass 0 fail, `operator-console.mjs` no longer on the first screen).
- **N3 (`perf-round-26-plan.md:27-29,172`):** Non-blocking: v0.1 notes agy was out of quota until `2026-12-20 03:01Z`; an agy panel seat (`a-101`) is now active on this review, so v1.0 may update lines 27-29 and 172 if desired.

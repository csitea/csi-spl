# Perf round 26 - editor seat (c-336, claude; v1.0 c-131, claude): raw reads

Every read in sections 1 to 6 is on `origin/master` **`f35c1bcb6`**, 2026-12-18,
times UTC; section 7 is the v1.0 re-read on `f456692681`, 2026-12-19.
Read-only: no build, no prd write, no load test. The plan:
[../perf-round-26-plan.md](../perf-round-26-plan.md).

## 1. Slug, window and the 4.4 count (02:11:46Z)

```bash
git log origin/master -1 --format='%h %cI' -E --grep='^docs\(p25-plan'
# d4177705b8 2026-12-05T01:29:21+01:00   -> Window: W=2026-12-05T01:29:21+01:00
git log origin/master --oneline -E --grep='\(p26-' | wc -l                                   # 0
git log origin/master --since="$W" --oneline -E --grep='\(p26-' | wc -l                      # 0
git ls-remote origin 'refs/heads/*p26*' 'refs/heads/*perf-round-26*' | wc -l                 # 0
git ls-remote origin 'refs/heads/review/p26-*' 'refs/heads/wip/*p26*' 'refs/heads/*-p26-*' | wc -l   # 0
ls csi-spl-doc/doc/md | grep -c 'perf-round-26'                                              # 0 (before this seat)
# rulebook 4.4 command -> perf 2 refactor 23 perf-share 8.0% under-20
```

## 2. The bytes on trunk: gate 10 (02:08Z)

`gh run list --workflow 10_ci-quality.yml --branch master --limit 30`, then the
`wui: nuxt generate (mock tenant)` job's log of each run where that job ran (it is
skipped when no WUI input changed):

| run | sha | node | `ci_initial_gzip_kb` | `ci_home_gzip_kb` |
|---|---|---|---|---|
| 50178569280 | `04e9065e2` | v22.23.5 | 153.9 <= 154.3 | 325.1 <= 348.5 |
| 50182799983 | `a16de7120` | v22.24.0 | 153.9 <= 154.3 | 325.1 <= 348.5 |
| 50185442575 | `ffaa9a7ac` | v22.24.0 | 153.9 <= 154.3 | 325.1 <= 348.5 |

`git diff --stat 04e9065e21 ffaa9a7acd -- csi-spl-wui` and `git diff --stat
ffaa9a7acd origin/master -- csi-spl-wui` -> empty: one WUI tree, n=3, two node
patch versions, the same reading. The four later runs (`b76ebedbf` to `d1ac08f97`)
skipped the generate job.

- Home: **325.1 KB**, 23.4 KB under the 348.5 ceiling (the ceiling did not follow
  SPL-7606's -23.0 KB; spec 027 `lazy-load-batch1-2026-12-09.md` section 4).
- Initial: **153.9 KB**, 0.4 KB under 154.3; the local gate keeps a 0.3 KB margin.

## 3. The core catalogue: which lazy components still hold words in it (02:09Z to 02:15Z)

`tests/unit/first-screen-static.test.mjs` and the script below need the WUI's
`node_modules`; this worktree had none, so a sibling worktree's was linked
(`@intlify/bundle-utils` is what `split-catalogue.mjs` imports). Node 22.24.0.

The script adds one component (or a group) to `ON_DEMAND_COMPONENTS` in memory,
re-runs the splitter's own walk (`firstScreenFiles()`, `keysNamedBy()`), and
gzips the core catalogue as the build compiles it (`compiledModule()` of
`splitCatalogue(en, keep).core`):

```js
import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import { gzipSync } from 'node:zlib'
const WUI = process.argv[2]
const sc = await import(join(WUI, 'src/node/i18n/split-catalogue.mjs'))
const fs = await import(join(WUI, 'src/utils/i18n-first-screen.mjs'))
const en = JSON.parse(readFileSync(join(WUI, 'i18n/locales/en.json'), 'utf8'))
function measure() {
  const keep = sc.keysNamedBy(sc.firstScreenFiles(), en)
  const mod = sc.compiledModule(sc.splitCatalogue(en, keep).core, 'en.json')
  return { keys: keep.size, gz: gzipSync(Buffer.from(mod)).length, keep }
}
// for each candidate: fs.ON_DEMAND_COMPONENTS[`components/${n}.vue`] = 'idle'; measure(); delete ...
```

Base: **1114 core keys, 17626 B** gzip (68360 B raw). Each of the study's C1b
components alone (deterministic, n=1):

| component | keys out | gzip out (B) | mounted |
|---|---:|---:|---|
| ActAsPicker | 33 | 681 | `UserMenu.vue:262`, `v-if="actAsUsed"`, set by the menu click (`openActAs`) |
| HoursTimer | 17 | 348 | `TopBar.vue:117`, `v-if="timerLoad"`, **true at start when a timer is stored** (`TopBar.vue:466`) |
| FlowList | 27 | 342 | `ChannelSidebar.vue:534`, no `v-if`, shown when the sidebar tab is Flow |
| SearchPanel | 26 | 249 | `layouts/default.vue:67`, `v-if="shellIn && searchStore.panelOpen"`, set by `openPanel` (a search) |
| TenantNotMember | 4 | 240 | `app.vue:5`, a full page at load for a non-member |
| ChannelConfirmDialog | 14 | 238 | `ChannelSidebar.vue:495,504`, `v-if` on a delete / archive target (row menu) |
| FirstRunChecklist | 11 | 178 | `pages/lobby.vue:89`, async; shown at load on a new workspace's lobby |
| AddToNotePicker | 14 | 168 | `useAddToNote.ts:70`, imported on the action |
| CommandPalette | 16 | 162 | `layouts/default.vue:187`, `v-if="globalKeys.paletteOpen.value"` (its key) |
| LogoDialog | 5 | 143 | `TopBar.vue:29`, `layouts/login.vue:40`, `v-if="logoOpen"` |
| SidebarTopicTags | 4 | 63 | - |
| PwaInstallOffer | 4 | 60 | - |
| MulticastDialog | 6 | 53 | `TopicSelectBar.vue:83`, `v-if` on open |
| PeopleInvitedRows | 3 | 50 | - |
| IssueEpicsPanel | 7 | 47 | - |
| MsgShortcutsHelp | 3 | 34 | - |
| PeopleContactRows | 3 | 30 | - |
| EmojiPicker | 1 | 10 | - |
| TopicBulkToast | 0 | 0 | - |
| DebugPanel | - | - | no such file any more |
| all 19 together | 201 | 3202 | |

Groups (the same script, the group added at once):

```text
group A [ActAsPicker, SearchPanel, ChannelConfirmDialog, CommandPalette]:
  keys 1114 -> 1025 (-89), core gz 17626 -> 16283 (-1343 B); namespaces {"sidebar":14,"search":26,"users":26,"act_as":7,"palette":16}
group B [AddToNotePicker, LogoDialog, MulticastDialog, IssueEpicsPanel]:
  keys 1114 -> 1082 (-32), core gz 17626 -> 17211 (-415 B)
A + B: keys -123, core gz -1797 B
```

Cross-check against built rows, the same kind of change (keys out of core, bytes
read on a whole build): p25-01 143 keys -2641 B (18.5 B a key); SPL-7577 153 keys
-1920 B (12.5 B a key); group A 89 keys -1343 B (15.1 B a key) on the catalogue
alone. The row's own build sets the number.

## 4. Row 02 of p25 against today's first screen (02:07:50Z)

```text
node --test tests/unit/first-screen-static.test.mjs
ok 8 - keeps utils/operator-console.mjs off the first download: the rail store needs only the probe (operator-probe-core.mjs), not the console
# pass 10
# fail 0
```

## 5. The gate's wall time, per part (02:11:06Z)

`cd csi-spl-iac && ./run -a do_report_pre_push_part_times` on this box's verdict
log (the last 50 PASS runs per part and tier; seconds):

```text
part               tier     n    p50    p95    max   t/o   budget
api                fast    11    400    554    554     0      840
orc                fast    50     11    684    748     0     1030
orc-features       fast    44    658    715    733     2     1080
wui                fast    42    188    243    302     0      370
wui-e2e            fast     3    531   1025   1025     1     1540
wui-vendor         fast    11      1   1274   1274     0     1920
```

`orc-features` is the long pole of a fast-tier run that touches the orc tree: p50
658 s. No trace of what it waits on was taken here (lesson, rules 1 and 2).

## 6. Lanes and the queue (R1, R3)

- `./run -a do_spl_lane_map`, 02:06:44Z: 39 live rows shown (11 older hidden);
  none on a p25 or p26 row. Two name WUI e2e work in their scope line: c-875
  (spec 187 S9 e2e resume) and c-335 (its R7 re-review seat); neither records
  files. R3 at placement re-reads them.
- `./run -a do_spl_spawn_queue`, 02:06:56Z: 36 queued; one WUI ask,
  `c003-wui-collapsed-topic-title-markdown` (bug, prio 5); no perf ask.
- `lane-map.sh --check <row 01 files, the ceiling files, this plan, its seat dir,
  the p25 retro and seat dir> --agent c-336`, 02:11:25Z -> **exit 4**: `WARN no
  live lane lists` any of them, `but 37 live lane(s) record no files`.
- Briefs of the last 4 days under the spool's `spawn-remote/briefs` and
  `dispatch/briefs` naming a row file (`i18n-first-screen`, `ActAsPicker`,
  `SearchPanel.vue`, `ChannelConfirmDialog`, `CommandPalette`,
  `i18n-split.test`, `on-demand-words-wait`, `perf-budgets.json`,
  `calendar.test.mjs`): SPL-8073 (12-15) and r19-09 (12-16), neither live on the
  lane map; the p25-02 resume (12-16, retired); this seat's own brief.
- Round 21's rows (`spec-import-issues.py`, `sa-usage-report.py`,
  `spec-tasks-reconcile.py`) and r20-08 (four `csi-spl-iac` test files and
  `.shellcheck-warning-baseline.txt`): no file in common with row 01.

## 7. v1.0 re-read (editor c-131, claude), `origin/master` `f456692681`, 2026-12-19 17:0xZ to 17:2xZ UTC

The branch was rebased from `f5c2c5e96` onto `f456692681` (175 commits past
`f35c1bcb6`; `git diff --stat f35c1bcb6 f456692681 -- csi-spl-wui` -> 11 files,
none a row file or a component of section 3: `useIssueDetailForm.ts`,
`issue-attrs.ts`, `scheduled-tasks.mjs`, two help pages, the e2e shard weights
and five tests).

Slug, window and the 4.4 count (17:09:25Z):

```bash
git log origin/master -1 --format='%h %cI' -E --grep='^docs\(p25-plan'
# d4177705b8 2026-12-05T01:29:21+01:00   -> W unchanged
git log -1 --format='%h %cI' b806390be7
# b806390be7 2026-12-18T04:14:49+02:00   (the p25 close as a-101 read it)
git log -1 --format='%h %cI' b1dfc7225e
# b1dfc7225e 2026-12-19T18:08:04+01:00   (the same commit after this rebase)
git log origin/master --oneline -E --grep='\(p26-' | wc -l                                   # 0
git ls-remote origin 'refs/heads/review/p26-*' 'refs/heads/wip/*p26*' 'refs/heads/*-p26-*' | wc -l   # 0
# rulebook 4.4 command -> perf 1 refactor 24 perf-share 4.0% under-20
```

The bytes on trunk, gate 10's `wui: nuxt generate (mock tenant)` job of the three
newest green runs where it ran (`gh run list --workflow 10_ci-quality.yml
--branch master --limit 40`, then each job's log):

| run | sha | node | `ci_initial_gzip_kb` | `ci_home_gzip_kb` |
|---|---|---|---|---|
| 50465057537 | `573b31f9e` | v22.24.0 | 153.9 <= 154.3 | 325.1 <= 348.5 |
| 50456114728 | `389da1551` | v22.24.0 | 153.9 <= 154.3 | 325.1 <= 348.5 |
| 50452203123 | `7b039d57b` | v22.24.0 | 153.9 <= 154.3 | 325.1 <= 348.5 |

`git diff --stat 7b039d57b 573b31f9e -- csi-spl-wui` -> empty: one WUI tree, n=3.
After `573b31f9e` four WUI files changed (`scheduled-tasks.mjs`, a help page,
two tests), not re-read. The ceilings did not move: `perf-budgets.json:9` 348.5,
`:37` 347.1, `calendar.test.mjs:38` `HOME_KB = 348.5`.

The catalogue, section 3's script with a group line added, node v20.20.2, run
twice (deterministic, both runs identical):

```text
base keys 1114 gz 17626 raw 68604
ActAsPicker: keys -33 gz -681
SearchPanel: keys -26 gz -249
ChannelConfirmDialog: keys -14 gz -238
CommandPalette: keys -16 gz -162
A4: keys 1114 -> 1025 (-89) gz 17626 -> 16283 (-1343) ns {"sidebar":14,"search":26,"users":26,"act_as":7,"palette":16}
A3-no-SearchPanel: keys 1114 -> 1051 (-63) gz 17626 -> 16552 (-1074) ns {"sidebar":14,"users":26,"act_as":7,"palette":16}
```

Same keys and gzip bytes as section 3 (raw 68604 here, 68360 there; `en.json` did not
change between the two shas, so node v20 against v22 or the linked
`node_modules` (the main checkout's, this worktree has none); the cause is not
checked, and the gzip size is the one the plan uses). Without SearchPanel the row keeps
-1074 B, over the 0.5 KB drop line (a-101 estimated about 1081 B by adding the
single reads).

W1, the cold `/search?q=` path (read on `f456692681`):

- `csi-spl-wui/src/pages/search.vue:18-22`: `onMounted` calls
  `search.openPanel(q)`, then `navigateTo(localePath('/'), { replace: true })`.
- `csi-spl-wui/src/utils/i18n-first-screen.mjs:10-17`: `FIRST_SCREEN_PAGES` is
  `index`, `lobby`, `login`, `t-task_id`, `channel-name`, `dm-peer`; no `search`
  (`grep -c '"search"' ... ` -> 0). `isFirstScreenRoute` at :138.
- `csi-spl-wui/src/plugins/i18n-more.client.ts:31-35`: `needsMore()` is true for
  a route that is not a first-screen page; :93-94 awaits the second catalogue for
  the boot route during the plugin, `boundedWait` with `MORE_WAIT_MS` 4000
  (`csi-spl-wui/src/utils/i18n-more-boot.mjs:15`).
- So the panel that `search.vue` opens mounts after the catalogue is merged (or
  after 4 s if it is stuck). Not measured in a browser here (no build on this
  seat); the row times it (plan section 4).

R3 (17:10:48Z): `lane-map.sh --check` of the row files, the ceiling files, the
plan and this file, `--agent c-131` -> **exit 4**: no live lane lists any of
them; 9 live lanes record no files: a-513, c-149, c-285 (a WUI unread bug), c-372
(a seat-box bug), c-462, c-466, c-476, c-822, c-865. The holder re-reads them at
placement.

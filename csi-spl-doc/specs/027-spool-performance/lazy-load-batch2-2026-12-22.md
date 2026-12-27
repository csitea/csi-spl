# Lazy-load Batch 2 investigation: measured candidates (2026-12-22, SPL-7597)

Issue `SPL-7597`, epic `SPL-2403`, spec `027-spool-performance`. Investigation
only: no product code changed. Builds on Batch 1
(`lazy-load-batch1-2026-12-09.md`, `SPL-7606`, which cut `index.html` by
`-23.0 KB` to `324.9 KB`).

## 1. How it was measured

| item | value |
|---|---|
| tree | `1835ae18b83fb0b82fe31b3c8f32846b129d36a5` (`origin/master`, 2026-12-22) |
| node | `v22.24.0` (wf 10 pins `node-version: 22`) |
| build | `pnpm run generate` (`NUXT_PUBLIC_USE_MOCK=1`, `NUXT_PUBLIC_DEFAULT_LOCALE=en`, wf 10 env), `n = 1` |
| tools | `csi-spl-orc/src/bash/scripts/perf-budget.py bundle`, `node src/node/test/chunk-cycles.mjs`, Node `zlib.gzipSync` per chunk, `src/node/i18n/split-catalogue.mjs` |

### Baseline on `1835ae18b8` (`n = 1`)

- `ci_initial_gzip_kb` (`200.html`, 3 chunks): **154.0 KB** (`157,727 B`) <= `154.6 KB` ceiling (**0.6 KB** headroom)
  - `#entry` (`DMpbvdA7.js`): `96,126 B` (`93.87 KB`)
  - Vue runtime (`DlLAtQDP.js`): `42,688 B` (`41.69 KB`)
  - Nuxt/router/i18n/icons (`D3zLMTt3.js`): `18,913 B` (`18.47 KB`)
- `ci_home_gzip_kb` (`index.html`, 105 chunks): **327.2 KB** (`335,025 B`) <= `348.5 KB` ceiling (**21.3 KB** headroom)
  - Largest home-only chunks: shell (`BCtIT4Yn.js`: `39,145 B` / `38.23 KB`), `en.json` core (`BLOO8MFO.js`: `16,464 B` / `16.08 KB`), `MessageComposer` (`8JrQKekK.js`: `15,731 B` / `15.36 KB`), `useMove`/`topic-archive` (`mKQ_TiMT.js`: `4,841 B` / `4.73 KB`), `UiIcon` (`BP8Ktq7H.js`: `4,318 B` / `4.22 KB`), `channel` fetch/errors (`CyH89pgu.js`: `3,038 B` / `2.97 KB`), `pane-focus`/`collapse` (`CCC3EF4d.js`: `2,968 B` / `2.90 KB`), `SpoolAvatar` (`ftVRepKS.js`: `2,960 B` / `2.89 KB`), `TenantDropBox` (`CbBYmve7.js`: `2,386 B` / `2.33 KB`), `UiDialog` (`CAYfkmg0.js`: `2,312 B` / `2.26 KB`), `SidebarRowMenu` (`DmXu3t5r.js`: `2,309 B` / `2.25 KB`), `move.mjs` (`CnKaRe-w.js`: `2,164 B` / `2.11 KB`), `MentionList` (`o7ydQON8.js`: `2,155 B` / `2.10 KB`).
- Route budgets: `ci_costs_route_gzip_kb` `11.9 KB` (<= `12.0`), `ci_roadmap_route_gzip_kb` `2.7 KB` (<= `25.0`), `ci_marketing_handover_gzip_kb` `3.5 KB` / `9.0 KB` raw (<= `5.0` / `15.0`).
- `chunk-cycles`: `670 chunks, 2474 static imports, 0 cycle(s)`.

## 2. Ranked lazy-load candidates

| rank | component / module | reachability & mechanism | KB gzip saved | effort | risk |
|---:|---|---|---:|---|---|
| 1 | Move, archive, drag (`mKQ_TiMT.js` 4.73, `CnKaRe-w.js` 2.11, `B9Mob61Q.js` 1.28, `w9dPtVSa.js` 0.52, `MergeConfirmDialog.vue`) | Behind drag start or card/topic menu. Split thin `move-core` state flags; dynamic `import()` on first drag/action + `<LazyMergeConfirmDialog>`. `MoveUndoToast.vue`, `ArchiveUndoToast.vue`, `DeleteUndoToast.vue`, and their static child `UndoSnackbar.vue` (`1.37 KB`) stay **eager** (`CLE-77840`: a lazy chunk is gone on a stale tab and reloads the page instead of showing the toast). | **8.6 – 9.6 KB** (`index.html`) | Medium | Low (first drag waits ~150 ms) |
| 2 | User menu & tenant switcher (`CbBYmve7.js` 2.33, `mL4ACeh7.js` 1.37, `KSNbKiD2.js` 0.96, `Dd-J0gJe.js` 1.09, `UserMenu.vue` dropdown, `BuyWorkspaceLink.vue`) | Behind TopBar click (`UserMenu` / `TenantDropBox` dropdowns). Keep trigger buttons in `TopBar.vue`; `defineAsyncComponent` for dropdown panels + add to `ON_DEMAND_COMPONENTS` (`-18` keys, `-207 B` i18n). | **4.5 – 5.9 KB** (`index.html`) | Low–Medium | Low (respect `te()` gate key isolation) |
| 3 | Notifications & notice shells (`NotificationCenter.vue` `-252 B` i18n, `ErrorNotice.vue` 1.05, `ClosableNotice.vue` 0.99) | Behind bell click or notice state. `<LazyNotificationCenter>`, `<LazyErrorNotice>`, `<LazyClosableNotice>`; `ON_DEMAND_COMPONENTS` for `NotificationCenter.vue`, `ErrorNotice.vue`. `ErrorSnackbar.vue` and its static child `PlainErrorNotice.vue` (`1.21 KB`) stay **eager** (`SPL-4524`: reports the first chunk-load error on a stale tab); `UndoSnackbar.vue` (`1.37 KB`) also stays **eager** with the three undo toasts (`CLE-77840`). | **2.3 – 2.7 KB** (`index.html`) | Low–Medium | Low |
| 4 | Dialog & confirm shells (`CAYfkmg0.js` 2.26 `UiDialog.vue`, `ogoOA6pN.js` 0.78 `UiConfirm.vue`) | Only used inside modals/confirms. Drops out of `index.html` automatically once callers (`MergeConfirmDialog`, `SidebarRowMenu` confirms) are async. | **3.0 KB** (`index.html`) | Low | Low |
| 5 | Composer extras (`o7ydQON8.js` 2.10 `MentionList.vue`, `ComposerOpenAsk.vue`, `KECIv4tP.js` 0.75 `add-to-note`) | `MentionList` on `@`, `ComposerOpenAsk` on open-channel post, `add-to-note` on menu click. Dynamic `import()` / `defineAsyncComponent` + `ON_DEMAND_COMPONENTS`. | **2.8 – 3.5 KB** (`index.html`) | Low | Low |
| 6 | Sidebar row menu (`DmXu3t5r.js` 2.25 `sidebar-row-menu.mjs`, `SidebarRowMenu.vue`) | Behind row `...` / contextmenu click in `ChannelSidebar.vue`. `<LazySidebarRowMenu v-if="menuRow">` + dynamic `import()` of row actions. | **2.3 – 2.8 KB** (`index.html`) | Low | Low |
| 7 | Entry background plugins (`calendar-reminders.client.ts` 1.2 KB raw, `event-log.client.ts` 1.6 KB raw, `perf-rum.client.ts` 1.7 KB raw) | Run on timers / background after mount, not first paint. Defer bodies behind `requestIdleCallback` + dynamic `import()` to keep `200.html` under `154.6 KB` when Batch 2 adds lazy chunk names to `__vite__mapDeps`. | **1.0 – 2.0 KB** (`200.html` & `index.html`) | Low–Medium | Low |
| 8 | i18n `te()` pitfall fix + remaining on-demand components (`OpenMessageToast.vue`, `MergeConfirmDialog.vue`, `MentionList.vue`, `ComposerOpenAsk.vue`, `BuyWorkspaceLink.vue`) | **Live pitfall on `1835ae18b8`**: `i18n-first-screen.mjs` comments literally quote `'poll.chat'` and `'await_reply.spin'`; `keysNamedBy` scans comments, keeping both keys in core and defeating `te()` gates. Reword comments + add remaining click/toast components to `ON_DEMAND_COMPONENTS` (`PollBody.vue` and `AwaitReply.vue` are already listed there). | **0.8 – 1.2 KB** (`index.html`, i18n alone) | Low | Low–Medium (never quote gate keys in first-screen files/comments) |

Not candidates (required at first paint or 100% executed): Vue runtime (`41.69 KB`), Nuxt/router/i18n core (`18.47 KB`), `UiIcon` (`4.22 KB`), `SpoolAvatar` (`2.89 KB`), `PaneDivider` (`1.09 KB`), `PaneCollapseToggle` (`0.97 KB`), `ThemeToggle` (`1.48 KB`), `TopBarTenant` (`1.06 KB`).

## 3. Recommended Batch 2 (first batch)

Because `200.html` (`ci_initial_gzip_kb` = `154.0 KB`) has only **0.6 KB** headroom under `154.6 KB`, pair any new lazy-chunk splits (which add ~20–25 B per chunk name to `__vite__mapDeps` in `#entry`) with entry-side savings:

1. **Entry headroom**: defer `calendar-reminders` / `event-log` / `perf-rum` plugin bodies behind `requestIdleCallback` + dynamic `import()` (`-1.0` to `-2.0 KB` on `200.html`; `ErrorSnackbar` has no drawer and stays eager/static per `SPL-4524`).
2. **i18n `te()` pitfall + on-demand dialogs/toasts**: fix `'poll.chat'` / `'await_reply.spin'` comment quotes in `i18n-first-screen.mjs` and add `NotificationCenter.vue`, `UserMenu.vue`, `MergeConfirmDialog.vue`, `OpenMessageToast.vue`, `MentionList.vue`, `BuyWorkspaceLink.vue`, `ComposerOpenAsk.vue` (`-0.8` to `-1.2 KB` on `index.html`).
3. **Low-risk async shells**: `Move / Archive / Drag` + `MergeConfirmDialog` (excluding the 3 eager undo toasts and `UndoSnackbar.vue` per `CLE-77840`, `-8.6` to `-9.6 KB`) + `UserMenu / TenantDropBox` dropdowns (`-4.5` to `-5.9 KB`) + `UiDialog / UiConfirm` automatic fallout (`-3.0 KB`) + `SidebarRowMenu` (`-2.3` to `-2.8 KB`).

**Expected Batch 2 total**: **~19 – 22.5 KB gzip** saved on `index.html` (`327.2 KB` -> **~304.7 – 308 KB**), and **~0.5 – 1.5 KB gzip** saved on `200.html` (`154.0 KB` -> **~152.5 – 153.5 KB**, after ~0.5 KB `__vite__mapDeps` overhead).

## 4. Build rows to add to spec 027 (`tasks.md`)

```markdown
| B2-0 | SPL-7597 lazy-load Batch 2 baseline & candidate measurement (`lazy-load-batch2-2026-12-22.md`) | a-882 | **done** (investigation only) | `1835ae18b8` (`nuxt generate` mock `en`, Node `v22.24.0`, `perf-budget.py`, `n = 1`): `200.html` `154.0 KB` (3 chunks <= `154.6`), `index.html` `327.2 KB` (105 chunks <= `348.5`), 0 chunk cycles |
| B2-1 | Entry headroom: the `calendar-reminders` / `event-log` / `perf-rum` plugin bodies, plus `doc-path-links`, `commit-links` and `issue-links`, in one late chunk (`utils/background-late.ts`, asked by `plugins/background-late.client.ts` after `onNuxtReady`; each part starts on its own). `session-recover`, `pwa` and `build-watch` stay plugins: they repair a page; `ErrorSnackbar` stays eager/static per `SPL-4524` | c-855, c-898 | built (`SPL-9495`, round 2) | measured, section 5: `200.html` `158,037 B` -> `157,207 B` (**-830 B**, `154.3` -> `153.5 KB`), entry chunk `96,436 B` -> `95,606 B`; `index.html` `327.7` -> `327.2 KB`; 0 chunk cycles |
| B2-2 | i18n `te()` pitfall fix (`poll.chat`, `await_reply.spin` in `i18n-first-screen.mjs`) + on-demand toasts/menus (`ON_DEMAND_COMPONENTS`) | TBD | planned | target `-0.8 .. -1.2 KB` on `index.html` (`BLOO8MFO.js`) |
| B2-3 | Lazy `useMove` / `topic-archive` / `useDragReorder` + `MergeConfirmDialog` + `UiDialog`/`UiConfirm` fallout (undo toasts + `UndoSnackbar.vue` stay eager per `CLE-77840`) | TBD | planned | target `-11.6 .. -12.6 KB` on `index.html` |
| B2-4 | Lazy `UserMenu` / `TenantDropBox` dropdowns + `SidebarRowMenu` + `MentionList` | TBD | planned | target `-9.6 .. -12.2 KB` on `index.html` |
```

## 5. B2-1 measured (SPL-9495, 2026-12-25)

Tree `7eeb70dc0c` (`origin/master`) against the SPL-9495 head of round 2,
same build as section 1 (node `v22.24.0`, wf 10 generate env with its
`NUXT_PUBLIC_REPO_*` values, each side stamped with its full commit sha as wf 10
builds it, `perf-budget.py bundle`, `n = 1` per side).
Bytes are Node `zlib.gzipSync` (level 6) of each `200.html` chunk.

| | `7eeb70dc0c` | SPL-9495 | change |
|---|---:|---:|---:|
| `ci_initial_gzip_kb` (`200.html`, 3 chunks) | `154.3 KB` (`158,037 B`) | `153.5 KB` (`157,207 B`) | **-830 B** |
| entry chunk | `96,436 B` | `95,606 B` | `-830 B` |
| `ci_home_gzip_kb` (`index.html`) | `327.7 KB` | `327.2 KB` | `-0.5 KB` |
| chunk cycles | 0 | 0 | |

- In the late chunk: calendar reminders, the event-log shipper, the timing
  collector, doc path links, commit links and issue links. The commit and
  issue link hooks (`utils/commit-link-hook.mjs`, `utils/issue-link-hook.mjs`)
  hold their provider in a ref, so a body rendered before the chunk arrives
  re-renders once it links.
- Each part starts on its own (`startPart`): a throw in one is noted in the
  error journal (`source: 'background'`, the part's name) and the others
  start.
- A late chunk that does not load (a stale tab, a weak network) reloads
  nothing and shows nothing: `quietChunk` (`utils/chunk-reload.ts`) names its
  error, and chunk-reload's two reload paths (`vite:preloadError`,
  `app:chunkError`) wait one task and skip a named error. Every other failed
  lazy import still reloads the tab once. Only a JS failure is quiet: a CSS
  preload failure still reloads, and no quiet import loads CSS.
- Round 1 (c1cc0fef1f, `-959 B`) also moved session recover and the PWA's
  manifest + service worker with its stale-shell check. Its review (R7 FAIL 1)
  found that a failed late chunk then left an empty shell where master
  recovered it, and lost the stale-shell reload. Both are plugins of their own
  again: nothing that repairs a page waits for a chunk that may not arrive.
- Of the candidates left after round 1, commit links and issue links moved
  (their share alone was not measured). Not moved: `build-watch.client.ts`
  (a failed quiet chunk would silence the new-build check) and
  `notify-open.client.ts` (a person waits on a tapped alert). Short of
  `1.0 KB` by `194 B`; the holder accepts a smaller saving, not a lost
  behaviour.
- `ErrorSnackbar.vue`, `PlainErrorNotice.vue`, the three undo toasts and
  `UndoSnackbar.vue` stay eager.

## 6. What came back, and the second cut (SPL-9775, 2026-12-27)

On 2026-12-27 `ci_initial_gzip_kb` stood at `154.3 KB` on `9273abb4df`: the
highest value the local gate passes (`154.6` less its margin of `0.3`), so any
WUI change that added a byte to the first download was refused. Same build as
section 5, node `v22.20.0`, one box; bytes are Node `zlib.gzipSync` (level 6).

| | SPL-9495 landing `1eb4a22cda` | master `9273abb4df` | SPL-9775 | change to master |
|---|---:|---:|---:|---:|
| `ci_initial_gzip_kb` (`200.html`, 3 chunks) | `153.5 KB` (`157,222 B`) | `154.3 KB` (`158,023 B`) | `153.8 KB` (`157,491 B`) | **-532 B** |
| entry chunk | `95,621 B` | `96,391 B` | `95,859 B` | `-532 B` |
| builds | 2 | 2 | 1 | |

The SPL-9775 build here ended in the prerender step, on a time limit of the
caller; its three chunks were read from the finished client bundle
(`.nuxt/dist/client`), not through `perf-budget.py`. It was taken with the moved
helpers in two files of their own; they now stand in `channel-feed.mjs`, which is
outside the entry just the same.

CI measured that final layout (wf 10 run `52148029193` on `3a64ffcc07`, the same
change on master `94a4de2dff`, `perf-budget.py`, 1 build, another machine):
`ci_initial_gzip_kb` **`153.7 KB`**, `ci_home_gzip_kb` `329.9 KB` (master read
`329.6` on the box above), 0 chunk cycles, the 8 browser shards green.

**What grew** (+801 B in two days; each module minified and gzipped on its own,
from the bundler's own module list, so the parts do not add up to the total):

| module in the entry | gzip alone | from |
|---|---:|---|
| `stores/channel.ts` | `3,758` -> `4,141 B` | SPL-9668, the hub-paged Priority list (`c461613911`, `f4631e5b44`; `3ff4b00a55` had already moved its order out) |
| lazy chunk names (`__vite__mapDeps`) | `4,243` -> `4,312 B` | 471 -> 481 names, every new lazy chunk of any lane |
| `utils/spool-client.mjs` | `6,158` -> `6,215 B` | SPL-9668 (list parameters), stub names of SPL-9440 and SPL-8767 |
| `vite/preload-helper.js` | `905` -> `959 B` | SPL-9682, no second main stylesheet after a deploy |
| `utils/feed-read.mjs`, `utils/channel-feed-core.mjs` | `+40`, `+25 B` | SPL-9668 |
| `utils/view-api-core.mjs` | `+45 B` | SPL-9440, SPL-9430 |
| `composables/useLive.ts` | `+23 B` | SPL-8767 |

**What moved.** Not one more `import()`: helpers that only lazy code calls sat
in files the entry needs for something else, and a file's exports stay in one
chunk. They now stand where only lazy code reaches them:

- `parseMention`, `rowFromAck` (from `channel-feed-core.mjs`) and `sha256Hex`,
  `normalizeChannelId`, `isPublicChannel`, `rosterHumanIds` (from
  `spool-client.mjs`) -> `channel-feed.mjs`, the core's lazy half;
- `failureToken`, the one thing `offline-queue.mjs` needs of
  `send-failure.mjs`, -> `utils/failure-token.mjs`, so the resend and
  empty-send code leaves the entry.

`tests/unit/entry-send-helpers.test.mjs` walks the entry's static imports and
fails when one of them is back.

**Left, the same kind of cut** (gzip alone; the gain in the bundle is less):
`agent-id.mjs` `418 B` (the id kinds and the write-path check),
`notify.mjs` `346 B` (muted channels, alert states), `drafts.ts` `298 B`,
`read-cursor.mjs` `278 B`, `shell-bootstrap.mjs` `246 B`, `useSpoolApi.ts`
`240 B`, `error-journal-format.mjs` `236 B` (`ageParts`). The names of the
lazy client methods (`LAZY_METHODS`) and the chunk names are the next larger
blocks.

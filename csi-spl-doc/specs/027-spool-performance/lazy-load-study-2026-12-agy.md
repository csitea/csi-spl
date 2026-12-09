# WUI Lazy-Loading Study: Shrinking the First-Screen Bundle (2026-12-09)

- **Issue**: SPL-7597 · **Epic**: SPL-2403 · **Spec**: `csi-spl-doc/specs/027-spool-performance`
- **Scope**: Read-only investigation on product code (no product-code changes, no budget changes, no deploy).
- **Owner prompt**: HUM-10 (`msg:9fef3524-39d3-43db-89d2-88fc27cae79f`, `msg:966a24a9-e581-4869-b14b-5166ae215e5c`, `msg:ab206b05-5302-4189-9054-3a4ee34a3715`, `msg:fbdec881-53b1-4659-973a-9f4b73bf7976`): investigate lazy-loading rarely used WUI parts so the ~80% everyday core bundle is smaller than today, note the missing usage heat map, and run independently across vendors.

---

## 1. Executive Summary

- **Baseline (`origin/master` `d2d92f7e75`, Node `v22.23.5`, wf 10 mock `nuxt generate`, `n=1`)**:
  - Home first-screen set (`index.html`, `ci_home_gzip_kb`): **347.1 KB gzip** (`355,400 B` across **110 chunks**, `965,088 B` raw) against the `348.5 KB` ceiling (`1.4 KB` headroom after SPL-7577).
  - SPA shell set (`200.html`, `ci_initial_gzip_kb`): **153.9 KB gzip** (`157,599 B` across **3 chunks**, `444,627 B` raw) against the `154.3 KB` ceiling (`0.4 KB` headroom).
- **Headline finding**: **26.05 KB gzip** (`-26,680 B`, **-11 chunks**) can be removed from `index.html` right away with **zero UX click delay and zero layout shift** (Recommended **Batch 1**: `C1`–`C4`), because it is currently pulled into the first screen by two structural leaks:
  1. **i18n core-catalogue leakage (`C1`, `-7.13 KB` measured)**: `src/node/i18n/split-catalogue.mjs` traverses dynamic `import(...)` edges, `*-mock.mjs` modules, and `<Lazy...>` components not yet listed in `ON_DEMAND_COMPONENTS`. As a result, `utils/spool-client.mjs` drags `utils/spool-client-lazy.mjs` and mock helpers into `firstScreenFiles()`, keeping hundreds of admin, monitoring, reporting, event-log, checkout, contacts, operator, and lazy-dialog keys inside the core `en.json` chunk (`20.63 KB`, 1,386 keys).
  2. **Over-wide static imports (`C2`–`C4`, `-18.92 KB` net measured)**: four tiny first-screen call sites pull entire secondary subsystems into `index.html`:
     - `layouts/default.vue` imports `useMsgShortcutsHelp()` (a 3-line `ref(false)`) and `useGlobalKeys.ts` imports `shortcutsOn()` (a 1-line check), dragging **8.21 KB** (`useMsgShortcuts.ts`, `msg-shortcuts.mjs`, `msg-menu.mjs`, `topic-open.mjs`, `topic-pause.mjs`).
     - `MessageComposer.vue` / `useComposerKeys.ts` / `useComposerSend.ts` / `topic-in.mjs` / `msg-edit.mjs` import only fence helpers (`fenceStateAt`, `exitFence`, `closeOpenFence`, `sendLimitError`) from `code-blocks.mjs` and `code-view.mjs`, dragging **7.33 KB net** (`code-blocks.mjs`, `code-view.mjs`, `link-target.mjs`, `release-link.mjs`, `contact-links.mjs`, `doc-path-hook.mjs`, `id-link-gate.mjs`).
     - `stores/operator-pane.ts` imports 2 tiny probe helpers from `utils/operator-console.mjs` (**-2.91 KB**), and `utils/section-strip.mjs` imports 6 route path constants from `utils/reporting-costs.mjs` (**-1.27 KB**).
- **Empirically verified Before -> After (Recommended Batch 1, `C1`–`C4`, throwaway build in same clone path, Node `v22.23.5`, `n=1`)**:
  - **`index.html` (`ci_home_gzip_kb`)**: **`347.1 KB` (`355,400 B`, 110 chunks) -> `321.0 KB` (`328,720 B`, 99 chunks)** = **`-26.05 KB` (`-26,680 B`, `-7.5%` of total home gzip, `-13.5%` of the home-only layer above `200.html`)**, `chunk-cycles: 0`.
  - **`200.html` (`ci_initial_gzip_kb`)**: **`153.9 KB` (`157,599 B`) -> `153.9 KB` (`157,565 B`)** (unchanged; Batch 3 targets `200.html`).
- **Further upside (estimated from exact baseline chunk sizes)**:
  - **Batch 2 (`C5`–`C9`, on-demand UI interaction splits)**: an additional **`~24.5–28.5 KB`** off `index.html`, bringing `ci_home_gzip_kb` to **`~292–296 KB`** (`~51–55 KB` below today, near the realistic ~290–300 KB floor).
  - **Batch 3 (`C10`–`C11`, entry `200.html` slimming)**: **`~3.0–4.5 KB`** off **both** `200.html` (`153.9 -> ~149.5–151.0 KB`) and `index.html`.
- **No usage heat map exists today**: verified empirically via `git grep -iE 'heat.?map' csi-spl-wui/ csi-spl-api/ csi-spl-doc/specs/` -> `0` matches. All rankings below are derived from **code-path reachability** (first paint vs. click-only menu/dialog vs. admin/rare flow), **not** measured WUI panel/dialog usage. Build row **`L0`** adds a lightweight, privacy-safe per-workspace UI open counter (enum keys only, no user ID, no message content) so the next round ranks by real empirical usage.

---

## 2. Measurement Harness & Baseline Verification

Every number in this report follows spec 027 FR-001 (config, tree, `n`):

| Field | Value |
|---|---|
| Tree / SHA | `origin/master` at `d2d92f7e75` (directly after SPL-7577 `080c95542a`) |
| Build command | `pnpm install --frozen-lockfile && pnpm run generate` in a throwaway clone of `origin/master` |
| Generate env (matches `.github/workflows/10_ci-quality.yml` job `wui-generate`) | `NUXT_PUBLIC_USE_MOCK=1`, `NUXT_PUBLIC_DEFAULT_LOCALE=en`, `NUXT_PUBLIC_REPO_WEB_URL="https://git.example.org/acme/spool"`, `NUXT_PUBLIC_REPO_COMMIT_PATH="/commit/"`, `NUXT_PUBLIC_REPO_CLONE_URL="https://git.example.org/acme/spool"`, `NUXT_PUBLIC_REPO_HELP_PATH="/blob/master/csi-spl-doc/doc/help/"` |
| Toolchain | Node `v22.23.5` (matches CI runner Node 22 used in SPL-7457 and SPL-7577), `pnpm 9.15.4`, Nuxt `4.6.4`, Vite `8.3.8`, Vue `3.5.45`, Terser `5.51.4` |
| Budget script | `python3 ../csi-spl-orc/src/bash/scripts/perf-budget.py bundle --pub .output/public --budgets ../csi-spl-doc/specs/027-spool-performance/contracts/perf-budgets.json` (Node `zlib.gzipSync`, level 6, summing `<script src>` + `<link rel="modulepreload">`) |
| Cycle gate | `node src/node/test/chunk-cycles.mjs .output/public/_nuxt` |
| Sample count (`n`) | `n=1` baseline `nuxt generate`, `n=1` client sourcemap build (`NUXT_CLIENT_SOURCEMAP=true`) for VLQ byte attribution, `n=1` throwaway Batch 1 `nuxt generate` in the exact same clone path (note: SPL-7457 and SPL-7577 verified byte-identical `n=2` builds on one checkout path) |

### Baseline `perf-budget.py` output (`d2d92f7e75`, `n=1`)

| Document / Route | Chunks | Raw bytes | Gzip bytes | Gzip KB | Ceiling KB | Headroom |
|---|---:|---:|---:|---:|---:|---:|
| `200.html` (`ci_initial_gzip_kb`) | 3 | 444,627 | 157,599 | **153.9** | 154.3 | 0.4 KB |
| `index.html` (`ci_home_gzip_kb`) | 110 | 965,088 | 355,400 | **347.1** | 348.5 | 1.4 KB |
| `index.html`-only delta (`index` minus `200`) | 107 | 520,461 | 197,801 | **193.2** | — | — |
| `ci_roadmap_route_gzip_kb` | 2 | 6,246 | — | 2.7 | 25.0 | 22.3 KB |
| `ci_costs_route_gzip_kb` | 3 | 33,280 | — | 11.9 | 12.0 | 0.1 KB |
| `ci_marketing_handover_gzip_kb` | 1 | 9,216 | — | 3.5 | 5.0 | 1.5 KB |

`chunk-cycles.mjs`: `644 chunks, 2359 static imports, 0 cycle(s)`.

---

## 3. First-Screen Architecture & Where the 347.1 KB Lives

How `nuxt.config.ts` (`firstScreenHintsModule` and `codeSplitting.groups`) constructs the two gated chunk sets:

1. **`200.html` (`153.91 KB` gzip, 3 chunks)**:
   - `DojKIYRU.js` (`93.75 KB` gzip, `280,667 B` raw, `app-initial` entry): 120 app modules (~`43.05 KB` est. gzip) + 15 npm packages (`nuxt`, `unhead`, `ofetch`, `ufo`, `cookie-es`, `hookable`, `ohash`, `devalue`, `@nuxtjs/i18n`, `@pinia/nuxt`, `h3`, `defu`, `destr`, `klona`) + Nuxt virtuals (`routes.mjs` ~`5.98 KB`, `nuxt.config.mjs` ~`1.46 KB`, `i18n-options.mjs` ~`1.02 KB`).
   - `DlLAtQDP.js` (`41.69 KB` gzip, `115,174 B` raw): `@vue/shared`, `@vue/reactivity`, `@vue/runtime-core`, `@intlify/*`, `vue-i18n`.
   - `D3zLMTt3.js` (`18.47 KB` gzip, `48,786 B` raw): `@vue/runtime-dom`, `vue-router`, `pinia`.
2. **`index.html`-only (`193.17 KB` gzip, 107 `modulepreload` chunks)**:
   - Static-import closure of three roots injected by `src/utils/first-screen-hints.mjs`: `src/pages/index.vue`, `src/layouts/default.vue`, and `i18n/.split/en.json`.
   - Dominated by 4 mega-chunks plus 103 satellite chunks:
     - `Bf37cgKG.js` (**`37.84 KB`** gzip, 41 modules): `layouts/default.vue` (~3.10 KB), `ChannelSidebar.vue` (~8.06 KB), `UserMenu.vue` (~2.47 KB), `TopBar.vue` (~2.06 KB), `SidebarRowMenu.vue` (~1.28 KB), `channel-members.ts` (~1.01 KB), `useLoopStrip.ts` (~0.99 KB), `error-snackbar.ts` + `ErrorSnackbar.vue` (~1.30 KB), `useSidebarVersion.ts` (~0.87 KB), `useSidebarRowKeys.ts` (~0.78 KB), `useSidebarChannelAdmin.ts` (~0.53 KB), `useSidebarChannelCreate.ts` (~0.44 KB), `useSidebarRowDrag.ts` (~0.43 KB), `MergeConfirmDialog.vue` (~0.35 KB), 5 eager toast components (~0.53 KB), plus template/glue (~8.85 KB).
     - `CuUG2ho8.js` (**`20.63 KB`** gzip, `67,970 B` raw): `i18n/.split/en.json` core catalogue (**1,386** of 4,591 `en.json` keys).
     - `DFweZBzf.js` (**`15.16 KB`** gzip, 18 modules): `MessageComposer.vue` (~4.18 KB) + its 16 composables/utils (`useComposerSize`, `useComposerWrap`, `omnibox-dock`, `useComposerPickers`, `topic-in`, `useComposerTarget`, `useComposerDock`, `useComposerSyntax`, `useComposerSend`, `useComposerKeys`, `useComposerDraft`, `useOpenChannelAsk`, `useComposerFiles`, `ComposerOpenAsk`, etc.).
     - `BWdJ266c.js` (**`5.55 KB`** gzip, 9 modules): `useMove.ts` (~1.59 KB), `move.mjs` (~1.02 KB), `move-drag.ts` (~0.90 KB), `useArchiveUndo.ts` (~0.49 KB), `reselect-row.mjs` (~0.38 KB), `useDeleteUndo.ts` (~0.36 KB), `useDrafts.ts` (~0.28 KB), `unread-first.mjs` + `useUnreadOrder.ts` (~0.18 KB).
     - **103 satellite chunks (`113.99 KB` gzip total)**: ranging from `Br-dO4JQ.js` (`UiIcon.vue` + `uiIcons.ts`, `4.17 KB`) down to `CmScxArY.js` (`0.07 KB`). See **Appendix A** for the complete 110-chunk listing.

### Top i18n Core-Catalogue Leakage Sources (`CuUG2ho8.js`, 1,386 keys)

Tracing `firstScreenFiles()` (`653` files) and `keysNamedBy()` in `src/node/i18n/split-catalogue.mjs` shows why `en.json` core still weighs `20.63 KB` gzip even after SPL-7457 and SPL-7577:

| Leak path in `split-catalogue.mjs` | Reached via | Keys leaked into core | Standalone raw / gzip |
|---|---|---:|---:|
| `utils/spool-client-lazy.mjs` (dynamic `import()` from `spool-client.mjs`) | `event-log-scope.mjs` (41), `monitoring-lanes.mjs` (25), `monitoring-file-streams.mjs` (17), `reporting-sql.ts` (12), `vendor-keys.mjs` (8), `vendor-logins.mjs` (7), `signin-relay.mjs` (6), `embed-admin.mjs` (7) | **105** | ~1.87 KB compiled gz |
| `utils/*-mock.mjs` (`tenant-users-mock`, `tenant-settings-mock`, `spool-client-mock`, `embed-admin-mock`) | `tenant-users.mjs` (26), `tenant-settings.mjs` (21), `box-lock.mjs` (9) | **28** net (135 combined with above) | ~0.42 KB compiled gz |
| `utils/operator-console.mjs` (static import from `stores/operator-pane.ts`) | `operator.*` (still in core even after SPL-7577 moved `OperatorPane.vue` out) | **27** | 1,867 B / 687 B |
| `utils/checkout-client.ts` (dynamic `import()` from `BuyWorkspaceLink.vue`) | `checkout.*` (link only uses 2 keys; client holds 20 error/form keys) | **20** | 1,498 B / 657 B |
| `utils/contacts-client.mjs` (via `stores/search.ts` -> `search-results.mjs`) | `contacts.*` | **15** | 767 B / 359 B |
| 19 already-lazy `<Lazy...>` / `defineAsyncComponent` components not in `ON_DEMAND_COMPONENTS` | `DebugPanel`, `ChannelConfirmDialog`, `HoursTimer`+`hours-timer`, `TenantNotMember`, `CommandPalette`, `MsgShortcutsHelp`, `AddToNotePicker`+`add-to-note`, `EmojiPicker`+`emoji`, `ActAsPicker`, `MulticastDialog`, `LogoDialog`, `FlowList`, `SearchPanel`+`useSearchSideItems`, `SidebarTopicTags`, `IssueEpicsPanel`, `PeopleInvitedRows`, `PeopleContactRows`, `FirstRunChecklist`, `PwaInstallOffer`, `TopicBulkToast` | **263** | ~3.77 KB compiled gz |

**Important pitfall from SPL-7577 (`080c95542a`)**: `split-catalogue.mjs` scans every quoted string literal in every first-screen file — **comments included**. Any component added to `ON_DEMAND_COMPONENTS` MUST gate its render on `te('<key>')` where `<key>` is quoted **only** inside that component (never in `i18n-first-screen.mjs`, its parent, or any comment), and `tests/unit/i18n-split.test.mjs` must assert that each gate key stays out of core. Otherwise `te()` returns `true` at first paint and the dialog renders raw keys if opened before `i18n-more.client.ts` finishes its idle fetch.

---

## 4. The 80/20 Split: What Stays in Core vs. What Becomes Lazy

### How "Everyday 80%" Was Decided (and Its Limitation)

**There is no WUI panel/dialog usage heat map in the codebase today** (`git grep -iE 'heat.?map' csi-spl-wui/ csi-spl-api/ csi-spl-doc/specs/` -> `0` matches). Prior work (`first-screen-floor-2026-12-08.md` §7.1) counted 200,000 production hub API requests over ~9.4 hours, which confirms high traffic on topics/roster/channels/flow/issues and very low traffic on operator/workspaces/invites/search/hours, **but** API counts mix agent polling with human opens and cannot see in-page menus, dialogs, or drag flows.

Therefore, this study classifies features strictly by **code-path reachability** (clearly stating this is not measured human UI usage):

| Tier | Classification Rule | Included Features | Core Budget Share |
|---|---|---|---:|
| **Tier 0 — Mandatory Boot Runtime (stays in `200.html` + `/`)** | Required to hydrate Vue/Nuxt, resolve route/locale/theme, probe auth, open hub REST/WS, and detect stale builds | `vendor-vue`, `vendor-i18n`, Nuxt runtime, router + locale route expansion, `session`/`channel`/`roster`/`notification` stores, `spool-client.mjs`, `live-ws-lazy.mjs`, `BuildUpdateBar` | ~149–154 KB gzip |
| **Tier 1 — Everyday 80% Core UI (stays eager in `/`)** | Rendered or invoked on first paint of `/`, `/lobby`, `/channel/*`, `/dm/*`, `/t/*`, `/login`, or required immediately on any message read/send without a chunk round trip | `layouts/default.vue` 3-pane shell, `TopBar` frame (logo button, active workspace name, theme toggle, search trigger, avatar button), `ChannelSidebar` rail + Channels/DM lists + unread badges + health dot + version stamp, `MessageComposer` core textarea + target chip + send + drafts + fence balance (`code-fence-core.mjs`), `UiIcon`, `SpoolAvatar`, `HumanName`, `StatusDot`, `LastDataClock`, `PaneDivider`/`PaneCollapseToggle`, `useMobileStack`, first-screen core `en.json` (~900 keys), stale-deploy-sensitive undo toasts (`CLE-77840`) | ~140–167 KB gzip (after Batch 2 / Batch 1) |
| **Tier 2 — ~20% Rare / On-Demand / Admin / Secondary Flows (move to lazy chunks)** | Never rendered on first paint; reached only via an explicit click (menu, modal, `?`, `@`, attach, drag), a secondary role (operator/admin/debug), another device class (phone-only on desktop), or a non-first-screen route | Leaked i18n keys (`C1`), rich markdown/link/contact parser on empty composer (`C2`), message-card shortcuts/menu on layout (`C3`), operator console/reporting-costs/notes-picker/bulk helpers (`C4`), Create Channel & Merge dialogs + `UiDialog` (`C5`), drag/move/reorder + `SidebarRowMenu` (`C6`), `UserMenu` dropdown + phone `TopBarTenant` (`C7`), composer `@mention`/attach/syntax-help/`in:` pickers (`C8`), `ErrorNotice`/`ErrorSnackbar` shells (`C9`), non-critical boot plugins & error-journal formatter (`C10`–`C11`) | **~51–58 KB gzip** removable across Batches 1–3 |

**Not candidates (must stay eager)**:
- `vendor-vue` + `vendor-i18n` (`60.16 KB`) and Nuxt core/router runtime (~`50 KB`): required to hydrate.
- `Br-dO4JQ.js` (`UiIcon.vue` + `uiIcons.ts`, `4.17 KB`): 100% executed on first paint (`first-screen-floor-2026-12-08.md` §2).
- `BuildUpdateBar.vue` and stale-deploy undo toasts (`MoveUndoToast`, `ArchiveUndoToast`, `DeleteUndoToast`, `CLE-77840`): a lazy toast chunk 404s on a tab older than the latest deploy and triggers `chunk-reload`, wiping the undo action. Only move them if paired with a tiny inline fallback (see `C5`/`C9`).
- Dedicated pages (`/calendar`, `/notes`, `/roadmap`, `/issues`, `/monitoring/*`, `/reporting/*`, `/expenses/*`, `/tenant-settings/*`, `/workspace/docs`, `/blog/*`): already route-split by Nuxt.

---

## 5. Ranked Lazy-Loading Candidates (`C1`–`C11`)

Ranked by **KB saved per unit of risk and UX cost**. Every row explicitly labels whether the saving is **measured** (throwaway `nuxt generate` + `perf-budget.py`, Node `v22.23.5`, `n=1`) or an **estimate** (from baseline chunk sizes & VLQ sourcemap attribution).

| Rank | ID | Candidate & Source Modules | When Used (Code Path) | Lazy Technique | KB Saved (Gzip) | Measured / Est. | Effort | Risk & Mitigations |
|---:|---|---|---|---|---:|---|---|---|
| 1 | **C3** | Message shortcuts & card menu (`useMsgShortcuts.ts`, `msg-shortcuts-dispatch.mjs`, `msg-shortcuts-dom.mjs`, `row-keys.mjs`, `msg-shortcuts.mjs`, `msg-menu.mjs`, `topic-open.mjs`, `topic-pause.mjs`) | Only when a feed page renders `MessageCard.vue` / shortcuts; pulled into `layouts/default.vue` by 3-line `useMsgShortcutsHelp()` and into `useGlobalKeys.ts` by 1-line `shortcutsOn()` | Core-split (`useMsgShortcutsHelp.ts`, `msg-shortcuts-core.mjs`); full module stays with feed chunks | **-8.21 KB** (`-8,402 B`) | **Measured** (`n=1`) | S (half day) | **Very low**: zero click delay, zero layout shift, zero raw-key risk. Guard with unit test asserting none of those chunks appear in `index.html` |
| 2 | **C2** | Rich code-block, link & contact parser (`code-blocks.mjs`, `code-view.mjs`, `link-target.mjs`, `release-link.mjs`, `contact-links.mjs`, `doc-path-hook.mjs`, `id-link-gate.mjs`) | Feed message rendering; pulled into `index.html` only because `MessageComposer`, `useComposerKeys`, `useComposerSend`, `topic-in.mjs`, and `msg-edit.mjs` call `fenceStateAt`/`exitFence`/`closeOpenFence`/`sendLimitError` | Core-split (`utils/code-fence-core.mjs`: pure tokenizer + fence/limit helpers, re-exported by `code-blocks.mjs` & `code-view.mjs`) | **-7.33 KB** (`-7,507 B` net) | **Measured** (`n=1`) | S (half day) | **Very low**: zero click delay, zero layout shift, same pattern as `bidi.mjs` split. Keep exact unit parity (`code-blocks.test.mjs`, `code-view.test.mjs`) |
| 3 | **C1** | Core i18n catalogue leak fix + already-lazy components (`split-catalogue.mjs` skip `*-mock.mjs` & `spool-client-lazy.mjs`; `ON_DEMAND_COMPONENTS` for 19 already-lazy modals/panels + `checkout-client.ts`, `contacts-client.mjs`) | Admin/monitoring/reporting/checkout/contacts flows & click-only lazy dialogs (`DebugPanel`, `ChannelConfirmDialog`, `HoursTimer`, `CommandPalette`, `EmojiPicker`, `AddToNotePicker`, `FlowList`, `SearchPanel`, etc.) | On-demand catalogue (`split-catalogue.mjs` + `ON_DEMAND_COMPONENTS` + per-component exclusive-key `te()` gate) | **-7.13 KB** (`-7,296 B`, 1,386 -> 901 keys) | **Measured** (`n=1`) | M (1–2 days; split into 2 lanes) | **Medium (raw-key flash)**: SPL-7577 pitfall — every added component MUST gate on `te()` of a key quoted ONLY by that component (never in first-screen files/comments), verified by `i18n-split.test.mjs` and `on-demand-words-wait.test.mjs` |
| 4 | **C4** | Accidental admin/reporting/bulk static imports (`operator-console.mjs` -2.91 KB, `reporting-costs.mjs` -1.27 KB, `issues-bulk.ts` -0.65 KB, plus `useNotesOffered` prep for `useAddToNote`) | Operator admin console, Reporting -> Costs page, bulk topic selection | Core-split (`operator-probe-core.mjs`, `reporting-costs-paths.mjs`, `useNotesOffered.ts`) + dynamic import of `issues-bulk.ts` on first topic tick | **-4.17 KB** measured (`-4.8 KB` w/ `issues-bulk`) | **Measured** (`-4.17 KB`, `n=1`) + **Est.** (`-0.65 KB`) | S (half day) | **Very low**: zero click delay, zero layout shift. Also removes 27 `operator.*` + 6 `reporting.*` keys from core `en.json` |
| 5 | **C6** | Move, drag-reorder, archive & row admin (`useMove.ts`, `move.mjs`, `move-drag.ts`, `move-apply.mjs`, `useDragReorder.ts`, `useSidebarRowDrag.ts`, `SidebarRowMenu.vue` popup + `useSidebarChannelAdmin.ts` + unlocks `useAddToNote.ts` & `add-to-note.mjs`) | Rare flow: dragging a card/row to move/reorder, or opening a channel/DM row's `⋯` context menu | Dynamic import of util on first drag-start / live move frame (`move-apply.mjs`, `move-drag.ts`, `useDragReorder.ts`) + `defineAsyncComponent` for `SidebarRowMenuPanel` | **~7.5–8.5 KB** (+~0.4 KB i18n) | **Estimate** (from baseline chunks `5.55 + 2.12 + 0.91 + 0.43 + 1.28 + 0.53 + 1.63` minus thin shell) | M (1–2 days) | **Low–medium**: ~150 ms delay on first drag or first `⋯` click; must buffer pointer state during first drag import and keep `useMove` reactive toast/ws-frame stub eager |
| 6 | **C8** | Composer extras (`MentionList.vue` + `useMentionPicker.ts` + `mention-autocomplete.mjs` 3.53 KB; `file-preview.ts` + `useFileAttach.ts` + `transfer-files.ts` + `useComposerFiles.ts` 2.42 KB; `useComposerSyntax.ts` + inline syntax dialog + `topic-in.mjs` + `ComposerOpenAsk.vue` 2.72 KB) | Interactive typing/attach flows: typing `@`, typing `in:`, clicking `?` search help, or attaching/pasting a file | `defineAsyncComponent` (`LazyMentionList`, `LazySearchSyntaxPanel`, `LazyComposerOpenAsk`) + dynamic `import()` on first `@`, `in:`, `?`, or file pick/paste | **~6.5–7.5 KB** | **Estimate** (from baseline chunks `2.11 + 1.42 + 1.17 + 0.99 + 0.26 + 2.12` minus triggers) | M (1–2 days) | **Medium**: first `@` keystroke or pasted file must not be dropped while the chunk loads (queue/replay the current input event or `File[]`) |
| 7 | **C5** | Inline dialogs & `UiDialog` shell (`ChannelCreateDialog` extracted from `ChannelSidebar.vue`, `UiDialog.vue` + `useDialogDrag` + `dialog-drag` 2.26 KB, `useSidebarChannelCreate.ts` 0.44 KB; optionally `MergeConfirmDialog.vue` + `UiConfirm.vue` 1.13 KB) | Rare flow: clicking `+` to create a channel, or drag-dropping a topic onto another topic to merge | `defineAsyncComponent` (`LazyChannelCreateDialog v-if="createOpen"`, `LazyMergeConfirmDialog v-if="move.mergeAsk.value"`) + `ON_DEMAND_COMPONENTS` | **~4.2–5.0 KB** (+~0.3 KB i18n) | **Estimate** (`2.26 + 0.78 + 0.44 + 0.35 + ~1.0` inline template) | S–M (1 day) | **Low** for `ChannelCreateDialog`; **medium (CLE-77840)** for `MergeConfirmDialog` (stale-deploy 404 on drag-merge: mitigate with `window.confirm()` fallback if chunk fails, or leave `MergeConfirmDialog` eager and save ~1.6 KB without freeing `UiDialog`) |
| 8 | **C7** | `UserMenu` dropdown panel & device-only workspace switcher (`UserMenuPanel.vue` + `useUserMenuNav.ts` + picture upload; phone-only `TopBarTenant.vue` 1.06 KB; optional listbox part of `TenantDropBox.vue`) | Menu click (top-right avatar) and phone viewport (`<= 820 px`) | `defineAsyncComponent` (`LazyUserMenuPanel v-if="open"`, `LazyTopBarTenant v-if="phone"`) + `ON_DEMAND_COMPONENTS` for `user_menu.*` panel items | **~3.2–4.0 KB** (+~0.3 KB i18n) | **Estimate** (`~2.0` panel + `0.47` nav + `1.06` phone switcher) | S (half day) | **Low**: ~150 ms click delay on first avatar open; zero layout shift (avatar button stays eager at 32×32 px; `TenantDropBox` desktop label stays eager to avoid top-bar shift) |
| 9 | **C9** | Error UI shells (`ErrorNotice.vue` 1.05 KB, `PlainErrorNotice.vue` 1.21 KB, `ErrorSnackbar.vue` + `error-snackbar.ts` 1.30 KB) | Rare flow: network/API error or send failure | `defineAsyncComponent` with inline 5-line `<p role="alert">{{ message }}</p>` fallback if chunk fails to load | **~3.0–3.5 KB** | **Estimate** (`1.05 + 1.21 + 1.30` minus tiny fallback) | S (half day) | **Medium (offline/stale deploy)**: an error notice often triggers BECAUSE the network is offline, so its chunk can fail to fetch. An inline plain fallback is mandatory |
| 10 | **C10** | Entry (`200.html`) diagnostics & idle boot plugins (`errorJournal.mjs` + `error-journal-format.mjs` 2.11 KB; idle-loaded bodies for `build-watch`, `pwa`, `calendar-reminders`, `commit-links`, `doc-path-links`, `issue-links`, `event-log`) | Rare/background: error-journal export/formatting (debug users only) and post-hydration linkers/watchers | Keep thin ring-buffer stub in entry + dynamic `import()` of formatter on `DebugPanel` open; follow `perf-rum.client.ts` `perfWhenIdle(() => import(...))` pattern for non-first-paint plugins | **~2.0–3.0 KB** (off **both** `200.html` & `/`) | **Estimate** (VLQ entry attribution: `errorJournal` `1.43` + `format` `0.68` + 7 small plugins `~1.5`) | M (1 day) | **Low–medium**: links (`commit-links`, `doc-path-links`, `issue-links`) must register before first feed render if a deep link opens a topic directly; limit deferral to plugins that already wait for idle/session |
| 11 | **C11** | Entry (`200.html`) notification push/chime engine (`stores/notification.ts` 2.22 KB + `utils/notify.mjs` 1.52 KB + `plugins/notify.client.ts` 0.79 KB) | Background/on-event: WebAudio chime & browser Notification API only fire on incoming background message or bell click | Split unread-badge counter state (~0.8 KB, needed at first paint) from WebAudio/Notification permission/toast helpers (dynamic import on first chime/toggle/incoming alert) | **~1.5–2.0 KB** (off **both** `200.html` & `/`) | **Estimate** (VLQ entry attribution `4.53 KB` total; ~40% is permission/chime/toast code) | M (1 day) | **Medium**: browser `Notification.requestPermission()` requires a synchronous user-gesture call stack on Safari/Firefox — keep the permission call sync on click and lazy-load only audio synthesis / display helpers |

---

## 6. Recommended First Batch (Batch 1: `C1`–`C4`) — Measured Result

**Recommendation**: land **Batch 1 (`C1` + `C2` + `C3` + `C4`)** first. All four are pure static-import untangling and i18n catalogue leak cleanup with **zero click delay**, **zero layout shift**, **zero stale-deploy toast risk**, and strictly disjoint files across parallel lanes.

### Empirically Measured Before vs. After (Throwaway Build, Node `v22.23.5`, `n=1`)

| Metric | Baseline (`d2d92f7e75`) | After Batch 1 (`C1`–`C4`) | Delta | Notes |
|---|---:|---:|---:|---|
| `index.html` (`ci_home_gzip_kb`) | **347.1 KB** (`355,400 B`) | **321.0 KB** (`328,720 B`) | **-26.05 KB** (`-26,680 B`) | **-7.5%** total home gzip; **-13.5%** of home-only layer |
| `index.html` chunk count | 110 | 99 | **-11 chunks** | Fewer HTTP/2 streams & parse tasks on cold load |
| `200.html` (`ci_initial_gzip_kb`) | **153.9 KB** (`157,599 B`) | **153.9 KB** (`157,565 B`) | -0.03 KB (`-34 B`) | Unchanged (Batch 3 targets `200.html`) |
| `i18n/.split/en.json` gzip | 20.63 KB (`21,121 B`, 1,386 keys) | 13.50 KB (`13,825 B`, 901 keys) | **-7.13 KB** (`-7,296 B`, -485 keys) | `monitoring.*` 38->0, `users.*` 26->0, `tenant_settings.*` 43->1, `operator.*` 29->1, `checkout.*` 22->2, `contacts.*` 18->0 |
| `chunk-cycles.mjs` | 0 cycles (644 chunks) | 0 cycles (645 chunks) | 0 | No circular-dependency TDZ introduced |
| Estimated cold first-message p50 gain (d1440-4g, ~5 ms/KB slope from `first-screen-floor-2026-12-08.md` §3) | — | — | **~130 ms faster** (estimate) | Plus 11 fewer modulepreload chunks |

**Projected core bundle progression across batches**:
- **Today (`d2d92f7e75`)**: `index.html` **347.1 KB** (`200.html` **153.9 KB**)
- **After Batch 1 (`C1`–`C4`, measured)**: `index.html` **321.0 KB** (`-26.1 KB`, zero UX delay)
- **After Batch 1 + Batch 2 (`C5`–`C9`, estimated)**: `index.html` **~292–296 KB** (`-51..55 KB` total, near the realistic ~290–300 KB floor)
- **After Batch 3 (`C10`–`C11`, estimated)**: `200.html` **~149.5–151.0 KB** (`-3..4.5 KB` headroom below `154.3 KB`) and `index.html` **~288–293 KB**

---

## 7. Build Rows (One Lane Each, Disjoint Files)

Every lane owns a **disjoint file set** within its batch so lanes in the same batch can run in parallel without merge conflicts. (`perf-budgets.json` and `calendar.test.mjs` ceiling ratchets are updated sequentially on rebase as each lane lands, per spec 027).

| Row | Batch | Title | Owned Files (Disjoint Within Batch) | Expected Saving | Verification & Red Control | Risk |
|---|---|---|---|---:|---|---|
| **L1** | Batch 1 | Decouple `useMsgShortcutsHelp` & `shortcutsOn` from `useMsgShortcuts.ts` (`C3`) | New `src/utils/msg-shortcuts-core.mjs`, new `src/composables/useMsgShortcutsHelp.ts`; edit `src/layouts/default.vue`, `src/composables/useGlobalKeys.ts`, `src/composables/useMsgShortcuts.ts`, `src/utils/msg-shortcuts.mjs`, `tests/unit/msg-shortcuts*.test.mjs` | **-8.2 KB** (measured) | Unit test asserting `msg-shortcuts`/`msg-menu` stay out of `index.html` initial set + existing shortcut e2e; RED control restores layout import | Very low |
| **L2** | Batch 1 | Split `code-fence-core.mjs` out of `code-blocks.mjs` & `code-view.mjs` (`C2`) | New `src/utils/code-fence-core.mjs`; edit `src/utils/code-blocks.mjs`, `src/utils/code-view.mjs`, `src/components/MessageComposer.vue`, `src/composables/useComposerKeys.ts`, `src/composables/useComposerSend.ts`, `src/utils/topic-in.mjs`, `src/utils/msg-edit.mjs`, `tests/unit/code-blocks.test.mjs`, `tests/unit/code-view.test.mjs` | **-7.3 KB** (measured) | Unit parity tests + `perf-budget.py` delta; RED control imports `fenceStateAt` from `code-blocks.mjs` | Very low |
| **L3** | Batch 1 | Fix `split-catalogue.mjs` leaks (`*-mock.mjs`, `spool-client-lazy.mjs`, `checkout-client`, `contacts-client`) (`C1a`) | `src/node/i18n/split-catalogue.mjs`, `src/utils/i18n-first-screen.mjs`, `tests/unit/i18n-split.test.mjs` | **-3.4 KB** (subset of `C1` measured) | `i18n-split.test.mjs` asserts `monitoring.*`, `users.*`, `contacts.*`, `checkout.error.*` stay out of core; e2e `i18n-split` + `tenant-settings` + `monitoring*` | Low |
| **L4** | Batch 1 | Move 19 already-lazy click/rare components to `ON_DEMAND_COMPONENTS` with exclusive-key `te()` gates (`C1b`, runs after `L3`) | `src/utils/i18n-first-screen.mjs`, the 19 already-lazy component files (`DebugPanel`, `ChannelConfirmDialog`, `HoursTimer`, `TenantNotMember`, `CommandPalette`, `MsgShortcutsHelp`, `AddToNotePicker`, `EmojiPicker`, `ActAsPicker`, `MulticastDialog`, `LogoDialog`, `FlowList`, `SearchPanel`, `SidebarTopicTags`, `IssueEpicsPanel`, `PeopleInvitedRows`, `PeopleContactRows`, `FirstRunChecklist`, `PwaInstallOffer`, `TopicBulkToast`), `tests/unit/i18n-split.test.mjs`, `tests/e2e/on-demand-words-wait.test.mjs` | **-3.7 KB** (subset of `C1` measured) | `i18n-split.test.mjs` asserts every gate key leaves core (SPL-7577 rule); `on-demand-words-wait.test.mjs` holds second catalogue and proves 0 raw keys | Medium (raw-key gate discipline) |
| **L5** | Batch 1 | Split `operator-probe-core`, `reporting-costs-paths`, `useNotesOffered` & lazy `issues-bulk` (`C4`) | New `src/utils/operator-probe-core.mjs`, new `src/utils/reporting-costs-paths.mjs`, new `src/composables/useNotesOffered.ts`; edit `src/stores/operator-pane.ts`, `src/utils/operator-console.mjs`, `src/utils/section-strip.mjs`, `src/utils/reporting-costs.mjs`, `src/composables/useRailOrder.ts`, `src/composables/useAddToNote.ts`, `src/stores/topicSelect.ts` | **-4.8 KB** (`-4.2 KB` measured + `-0.6 KB` est.) | Unit tests for operator probe, section-strip paths, rail order, topicSelect; `perf-budget.py` + `operator-console` / `reporting-costs` e2e | Very low |
| **L6** | Batch 2 | Extract `LazyChannelCreateDialog` & fallback-guarded `LazyMergeConfirmDialog` to free `UiDialog` (`C5`) | New `src/components/ChannelCreateDialog.vue`; edit `src/components/ChannelSidebar.vue`, `src/composables/useSidebarChannelCreate.ts`, `src/layouts/default.vue`, `src/components/MergeConfirmDialog.vue`, `src/utils/i18n-first-screen.mjs` | **~4.2–5.0 KB** (est.) | E2e create-channel + drag-merge + stale-chunk fallback unit test (`CLE-77840`) | Low–medium |
| **L7** | Batch 2 | Dynamic-import move/drag/reorder & extract `LazySidebarRowMenuPanel` (`C6`) | New `src/components/SidebarRowMenuPanel.vue`; edit `src/components/SidebarRowMenu.vue`, `src/composables/useMove.ts`, `src/composables/useSidebarRowDrag.ts`, `src/composables/useSidebarChannelAdmin.ts`, `src/components/ChannelSidebar.vue` (after `L6`) | **~7.5–8.5 KB** (est.) | E2e topic-move, drag-reorder, sidebar-row-menu, add-to-note; first-drag pointer buffering unit test | Low–medium |
| **L8** | Batch 2 | Extract `LazyUserMenuPanel` & phone-only `LazyTopBarTenant` (`C7`) | New `src/components/UserMenuPanel.vue`; edit `src/components/UserMenu.vue`, `src/components/TopBar.vue`, `src/utils/i18n-first-screen.mjs` | **~3.2–4.0 KB** (est.) | E2e user-menu, avatar-upload, tenant-switcher (desktop + phone); desktop CLS = 0 check | Low |
| **L9** | Batch 2 | Lazy-load composer extras (`@mention` picker, file attach/preview, `/search` syntax help, `in:` picker) (`C8`) | New `src/components/SearchSyntaxPanel.vue`; edit `src/components/MessageComposer.vue`, `src/composables/useComposerPickers.ts`, `src/composables/useComposerFiles.ts`, `src/composables/useComposerSyntax.ts` (after `L2`) | **~6.5–7.5 KB** (est.) | E2e mention-picker, file-attach, search-syntax, topic-in; keystroke/paste replay test while chunk loads | Medium |
| **L10** | Batch 3 | Slim `200.html` entry: lazy `errorJournal` formatter + `ErrorNotice` inline-fallback shells + idle boot plugins (`C9` + `C10`) | `src/composables/errorJournal.mjs`, `src/utils/error-journal-format.mjs`, `src/components/TopBar.vue`, `src/layouts/default.vue`, `src/plugins/{build-watch,pwa,calendar-reminders}.client.ts` | **~5.0–6.5 KB** off `/` (`~2.0–3.0 KB` off `200.html`, est.) | Offline chunk-failure fallback e2e + `perf-budget.py` checking `ci_initial_gzip_kb` drops | Medium |
| **L0** | Telemetry (Independent, recommended alongside Batch 1) | **Privacy-safe UI feature usage counter (heat map for next round)** | Hub: new forward-only migration `csi-spl-rdb/src/sql/postgres/spool-hub/<next>_ui_feature_counts.sql` (`ui_feature_counts(tenant_id, day, feature_key, opens)` with tenant RLS), new allow-listed handler in `csi-spl-api/src/go/spool-hub-api/internal/hub/ui_counts.go` (`POST /v1/perf/ui-counts`, `GET /v1/perf/ui-counts` admin read). WUI: new `src/utils/ui-usage-counter.mjs` (allow-listed enum keys only: `dialog:*`, `panel:*`, `action:*`, `composer:*`, `route:*`; piggybacks on `perf-rum.client.ts` `perfWhenIdle` flush; **zero** user ID, **zero** message content, **zero** free-text; gated by cnf `env.perf.rum_enabled`) | **+0.1 KB** (idle chunk; **0 B** on first paint) | Go RLS + allow-list rejection test (`TestUICountsRejectsUnknownKey`, `TestUICountsRLSIsolation`); WUI unit test proving no user/content fields leave the browser and 0 B added to `index.html` initial set | Very low; unlocks real empirical heat map after 14 days on prd |

---

## Appendix A: Complete First-Screen Chunk Inventory (`d2d92f7e75`, 110 Chunks)

Every `<script src>` and `<link rel="modulepreload">` chunk loaded by `/` (`index.html`, 110 chunks, `355,400 B` = `347.07 KB` gzip) and `/200.html` (`200.html`, 3 chunks, `157,599 B` = `153.91 KB` gzip), measured on Node `v22.23.5` with `zlib.gzipSync` (level 6), sorted descending by gzip bytes:

| # | Chunk | Doc set | Tag | Raw B | Gzip B | Gzip KB | Source modules | When used (code path) |
|---:|---|---|---|---:|---:|---:|---|---|
| 1 | `DojKIYRU.js` | `200` + `/` | `script` | 280667 | 95998 | 93.75 | app-initial entry (120 app modules + 15 npm pkgs: nuxt, unhead, ofetch, @nuxtjs/i18n, …) | First paint (boot entry; mixed core + diagnostic/plugin candidates C10) |
| 2 | `DlLAtQDP.js` | `200` + `/` | `modulepreload` | 115174 | 42688 | 41.69 | vendor-i18n + vue core (@vue/shared, @vue/reactivity, @vue/runtime-core, @intlify/shared, @intlify/utils, @intlify/message-compiler, @intlify/core-base, vue-i18n) | First paint (framework runtime; not movable) |
| 3 | `Bf37cgKG.js` | `/` | `modulepreload` | 119752 | 38744 | 37.84 | src/components/ChannelSidebar.vue, src/components/UserMenu.vue, src/components/TopBar.vue (+38 modules) | First paint / shared shell helper |
| 4 | `CuUG2ho8.js` | `/` | `modulepreload` | 67970 | 21121 | 20.63 | i18n/.split/en.json (core catalogue, 1,386 keys) | First paint + leaked rare/admin/lazy keys (C1: -7.13 KB measured) |
| 5 | `D3zLMTt3.js` | `200` + `/` | `modulepreload` | 48786 | 18913 | 18.47 | vendor-vue (nostics, @vue/runtime-dom, pinia, vue-router) | First paint (framework runtime; not movable) |
| 6 | `DFweZBzf.js` | `/` | `modulepreload` | 44361 | 15523 | 15.16 | src/components/MessageComposer.vue (+17 modules) | First paint omnibox + composer extras (C8) |
| 7 | `BWdJ266c.js` | `/` | `modulepreload` | 14945 | 5681 | 5.55 | src/composables/useMove.ts (+8 modules) | Rare flow: drag-move / archive-undo / delete-undo (C6) |
| 8 | `Br-dO4JQ.js` | `/` | `modulepreload` | 13296 | 4268 | 4.17 | src/utils/uiIcons.ts, src/components/UiIcon.vue | First paint (100% executed SVG icons; not movable) |
| 9 | `CtGcwLvE.js` | `/` | `modulepreload` | 8865 | 3483 | 3.40 | src/utils/code-blocks.mjs | Feed render / code fences; pulled by composer fence helpers (C2: measured gone) |
| 10 | `CQbC7pFl.js` | `/` | `modulepreload` | 8807 | 3273 | 3.20 | src/utils/msg-shortcuts-dispatch.mjs, src/utils/row-keys.mjs, src/utils/msg-shortcuts-dom.mjs, src/composables/useMsgShortcuts.ts | Message cards / shortcuts; pulled by layout 1-line ref (C3: measured gone) |
| 11 | `CTZEwrqD.js` | `/` | `modulepreload` | 9533 | 3162 | 3.09 | src/utils/operator-console.mjs | Admin/operator flow; pulled by 15-line probe in operator-pane store (C4: measured gone) |
| 12 | `CMv34H_N.js` | `/` | `modulepreload` | 7405 | 3044 | 2.97 | src/composables/useMobileStack.ts | First paint (phone shell & responsive breakpoint) |
| 13 | `C-rHNfjX.js` | `/` | `modulepreload` | 7683 | 3037 | 2.97 | src/stores/live.ts | First paint store / shell state |
| 14 | `BR8sb-iQ.js` | `/` | `modulepreload` | 6646 | 2972 | 2.90 | src/utils/pane-focus.ts, src/stores/pane-focus.ts, src/utils/emoji.mjs (+2 modules) | First paint: 3-pane desktop layout |
| 15 | `DKJpjQ6f.js` | `/` | `modulepreload` | 7388 | 2960 | 2.89 | src/utils/avatar.ts | First paint: avatars & display names |
| 16 | `NjXkZKkk.js` | `/` | `modulepreload` | 6932 | 2651 | 2.59 | src/utils/search.mjs | First paint: Omnibox search mode & operators |
| 17 | `ZQssjGrS.js` | `/` | `modulepreload` | 6495 | 2465 | 2.41 | src/components/PaneDivider.vue, src/composables/usePaneWidths.ts | First paint: 3-pane desktop layout |
| 18 | `d3nNZ1Gj.js` | `/` | `modulepreload` | 5558 | 2386 | 2.33 | src/components/TenantDropBox.vue | First paint workspace label + on-click workspace switcher (C7 partial) |
| 19 | `D9PSN6sS.js` | `/` | `modulepreload` | 5449 | 2312 | 2.26 | src/utils/dialog-drag.mjs, src/composables/useDialogDrag.ts, src/composables/useInModal.ts, src/components/UiDialog.vue | Dialog shells: Create Channel & Merge Confirm (C5) |
| 20 | `DEL0ZAgg.js` | `/` | `modulepreload` | 5673 | 2278 | 2.22 | src/composables/useRailOrder.ts, src/composables/useChannelOrder.ts, src/utils/sidebar-row-menu.mjs | First paint: sidebar rail & channel/DM order |
| 21 | `CHCE2RgT.js` | `/` | `modulepreload` | 5755 | 2275 | 2.22 | npm: nuxt | First paint / shared shell helper |
| 22 | `BLwdDZ11.js` | `/` | `modulepreload` | 7624 | 2173 | 2.12 | src/utils/move-apply.mjs | Rare flow: drag reorder / move / archive (C6) |
| 23 | `BqGjYzhf.js` | `/` | `modulepreload` | 4947 | 2157 | 2.11 | src/components/StatusDot.vue, src/components/MentionList.vue, src/composables/useMentionPicker.ts | Composer extras: @mention picker & file attach/preview (C8) |
| 24 | `DlDc7cAF.js` | `/` | `modulepreload` | 6849 | 2123 | 2.07 | src/utils/msg-shortcuts.mjs | Message cards / shortcuts; pulled by layout 1-line ref (C3: measured gone) |
| 25 | `eHsxQ7KS.js` | `/` | `modulepreload` | 5436 | 2116 | 2.07 | src/utils/topic-list.ts, src/utils/topic-kind.ts, src/stores/viewer.ts | First paint store / shell state |
| 26 | `DYz675po.js` | `/` | `modulepreload` | 4330 | 1711 | 1.67 | src/utils/release-link.mjs, src/utils/link-target.mjs | Feed render / code fences; pulled by composer fence helpers (C2: measured gone) |
| 27 | `Bef09Fpm.js` | `/` | `modulepreload` | 3750 | 1689 | 1.65 | src/utils/feed.mjs, src/utils/channel-feed.mjs | First paint: feed/channel helpers |
| 28 | `D7xWcUU4.js` | `/` | `modulepreload` | 4608 | 1668 | 1.63 | src/utils/msg-menu.mjs | Message cards / shortcuts; pulled by layout 1-line ref (C3: measured gone) |
| 29 | `FArjrW26.js` | `/` | `modulepreload` | 3571 | 1577 | 1.54 | src/utils/code-view.mjs | Feed render / code fences; pulled by composer fence helpers (C2: measured gone) |
| 30 | `C6XBACfa.js` | `/` | `modulepreload` | 3672 | 1541 | 1.50 | src/utils/mobile-stack.mjs | First paint (phone shell & responsive breakpoint) |
| 31 | `D2KOwaeW.js` | `/` | `modulepreload` | 3803 | 1530 | 1.49 | src/utils/pane-widths.mjs | First paint: 3-pane desktop layout |
| 32 | `D_4rXLms.js` | `/` | `modulepreload` | 3304 | 1530 | 1.49 | src/utils/phone-gestures.mjs, src/composables/useGlobalKeys.ts | First paint / shared shell helper |
| 33 | `B3SJvap3.js` | `/` | `modulepreload` | 3127 | 1512 | 1.48 | src/components/ThemeToggle.vue | First paint: theme & view preferences |
| 34 | `D_kJJRWz.js` | `/` | `modulepreload` | 3501 | 1454 | 1.42 | src/utils/mention-autocomplete.mjs | Composer extras: @mention picker & file attach/preview (C8) |
| 35 | `CR9Fu28B.js` | `/` | `modulepreload` | 3648 | 1406 | 1.37 | src/utils/reporting-costs.mjs | Reporting -> Costs page; pulled by 6 path strings in section-strip (C4: measured gone) |
| 36 | `Dqtzjr3t.js` | `/` | `modulepreload` | 2959 | 1402 | 1.37 | src/utils/outside-tap.mjs, src/components/UndoSnackbar.vue | Rare flow: undo toast (CLE-77840 stale-deploy risk; keep eager or fallback) |
| 37 | `mL4ACeh7.js` | `/` | `modulepreload` | 3186 | 1402 | 1.37 | src/utils/tenant-switcher.mjs | First paint workspace label + on-click workspace switcher (C7 partial) |
| 38 | `W-xfejJT.js` | `/` | `modulepreload` | 2844 | 1362 | 1.33 | src/utils/touch-ui.ts, src/utils/viewport-resize.ts, src/composables/useTouchUi.ts | First paint (phone shell & responsive breakpoint) |
| 39 | `sPQOX-qk.js` | `/` | `modulepreload` | 3046 | 1327 | 1.30 | src/stores/search.ts | First paint store / shell state |
| 40 | `B9Mob61Q.js` | `/` | `modulepreload` | 3649 | 1310 | 1.28 | src/utils/topic-archive.mjs | Rare flow: drag reorder / move / archive (C6) |
| 41 | `lu5sj0IZ.js` | `/` | `modulepreload` | 2562 | 1239 | 1.21 | src/utils/plain-error-ref.mjs, src/components/PlainErrorNotice.vue | Rare flow: error display (C9, keep inline fallback) |
| 42 | `Cty40vhe.js` | `/` | `modulepreload` | 3217 | 1195 | 1.17 | src/stores/topic.ts, src/utils/born-topics.ts | First paint store / shell state |
| 43 | `CxlJ9rmo.js` | `/` | `modulepreload` | 2545 | 1195 | 1.17 | src/utils/contact-links.mjs | Feed render / code fences; pulled by composer fence helpers (C2: measured gone) |
| 44 | `B2tdAqJU.js` | `/` | `modulepreload` | 2217 | 1193 | 1.17 | src/utils/file-preview.ts | Composer extras: @mention picker & file attach/preview (C8) |
| 45 | `LECisRQR.js` | `/` | `modulepreload` | 3083 | 1186 | 1.16 | src/utils/rail-order.ts | First paint: sidebar rail & channel/DM order |
| 46 | `COYB-Vrk.js` | `/` | `modulepreload` | 2468 | 1113 | 1.09 | src/utils/access.mjs, src/stores/access.ts | First paint store / shell state |
| 47 | `C7UHx5nG.js` | `/` | `modulepreload` | 2031 | 1083 | 1.06 | src/components/TopBarTenant.vue | Phone-only workspace switcher (C7: lazy on desktop) |
| 48 | `BKNUL7TL.js` | `/` | `modulepreload` | 2512 | 1075 | 1.05 | src/utils/sidebar-tabs.mjs, src/utils/section-strip.mjs | First paint: sidebar rail & channel/DM order |
| 49 | `SeUq2bQk.js` | `/` | `modulepreload` | 2322 | 1071 | 1.05 | src/components/common/ErrorNotice.vue | Rare flow: error display (C9, keep inline fallback) |
| 50 | `CLsVeuSw.js` | `/` | `modulepreload` | 2342 | 1068 | 1.04 | src/utils/place-popover.ts | First paint / shared shell helper |
| 51 | `mTQWjGQl.js` | `/` | `modulepreload` | 2698 | 1026 | 1.00 | src/utils/send-failure-key.mjs, src/utils/msg-edit.mjs | First paint / shared shell helper |
| 52 | `DpWAWitb.js` | `/` | `modulepreload` | 2109 | 1011 | 0.99 | src/components/ClosableNotice.vue, src/utils/transfer-files.ts, src/composables/useFileAttach.ts | Composer extras: @mention picker & file attach/preview (C8) |
| 53 | `BS9O8AVw.js` | `/` | `modulepreload` | 2040 | 1001 | 0.98 | src/composables/useViewPrefs.ts, src/utils/feedback-channel.ts, src/utils/submit-key.ts, src/composables/useSubmitKey.ts | First paint: theme & view preferences |
| 54 | `_EXm-CkI.js` | `/` | `modulepreload` | 2320 | 1001 | 0.98 | src/stores/topicSelect.ts | First paint store / shell state |
| 55 | `BsFJOJ4l.js` | `/` | `modulepreload` | 2092 | 986 | 0.96 | src/utils/topic-pane.mjs, src/components/PaneCollapseToggle.vue | First paint: 3-pane desktop layout |
| 56 | `KSNbKiD2.js` | `/` | `modulepreload` | 1988 | 982 | 0.96 | src/utils/user-menu.ts | Menu: top-right user menu helpers (C7) |
| 57 | `CmKG4SJH.js` | `/` | `modulepreload` | 1907 | 932 | 0.91 | src/composables/useDragReorder.ts | Rare flow: drag reorder / move / archive (C6) |
| 58 | `CtJBYDRp.js` | `/` | `modulepreload` | 1592 | 899 | 0.88 | src/composables/useAddToNote.ts | Menu action: Add to note (C4/C6) |
| 59 | `BD1jEEO_.js` | `/` | `modulepreload` | 2027 | 869 | 0.85 | src/utils/topic-open.mjs | Message cards / shortcuts; pulled by layout 1-line ref (C3: measured gone) |
| 60 | `Dpz3TC1a.js` | `/` | `modulepreload` | 1590 | 836 | 0.82 | src/utils/perf-mark-core.mjs | First paint / shared shell helper |
| 61 | `CJKK9xTY.js` | `/` | `modulepreload` | 1693 | 827 | 0.81 | src/utils/tenant-host.mjs | First paint workspace label + on-click workspace switcher (C7 partial) |
| 62 | `D4rrZSTa.js` | `/` | `modulepreload` | 1804 | 820 | 0.80 | src/utils/scroll-anchor.mjs | First paint / shared shell helper |
| 63 | `CLLgiBaJ.js` | `/` | `modulepreload` | 1649 | 802 | 0.78 | src/components/UiConfirm.vue | Dialog shells: Create Channel & Merge Confirm (C5) |
| 64 | `CVsNtICF.js` | `/` | `modulepreload` | 1457 | 790 | 0.77 | src/components/HumanName.vue | First paint: avatars & display names |
| 65 | `CMVBrOxQ.js` | `/` | `modulepreload` | 1374 | 787 | 0.77 | src/components/SpoolAvatar.vue | First paint: avatars & display names |
| 66 | `KECIv4tP.js` | `/` | `modulepreload` | 1544 | 770 | 0.75 | src/utils/add-to-note.mjs | Menu action: Add to note (C4/C6) |
| 67 | `Cy8qsMi9.js` | `/` | `modulepreload` | 1358 | 750 | 0.73 | src/stores/human-status.ts, src/utils/when-signed-in.mjs | First paint store / shell state |
| 68 | `Bt54C2bR.js` | `/` | `modulepreload` | 1253 | 750 | 0.73 | src/composables/useOpenMessage.ts | First paint / shared shell helper |
| 69 | `CFUItxPr.js` | `/` | `modulepreload` | 1452 | 741 | 0.72 | src/composables/useTenantSwitch.ts | First paint workspace label + on-click workspace switcher (C7 partial) |
| 70 | `C14Vf2sm.js` | `/` | `modulepreload` | 1860 | 737 | 0.72 | src/utils/omnibox-topic.mjs | First paint / shared shell helper |
| 71 | `DMDpcTIL.js` | `/` | `modulepreload` | 1301 | 732 | 0.71 | src/utils/plain-error.mjs | Rare flow: error display (C9, keep inline fallback) |
| 72 | `DLrinW8R.js` | `/` | `modulepreload` | 1419 | 712 | 0.70 | src/utils/section-search.mjs, src/stores/omnibox.ts | First paint store / shell state |
| 73 | `DbQZwBbd.js` | `/` | `modulepreload` | 1561 | 702 | 0.69 | src/utils/date-iso.mjs | First paint / shared shell helper |
| 74 | `BZBvAQ6P.js` | `/` | `modulepreload` | 1342 | 680 | 0.66 | src/utils/perf-mark.mjs | First paint / shared shell helper |
| 75 | `YCakXIoN.js` | `/` | `modulepreload` | 1418 | 671 | 0.66 | src/composables/useMessageEdit.ts, src/composables/useTopicBulkNotice.ts | First paint / shared shell helper |
| 76 | `C_Y5IdMb.js` | `/` | `modulepreload` | 1423 | 667 | 0.65 | src/utils/issues-bulk.ts | Rare flow: bulk topic selection (C4) |
| 77 | `BHpzRShx.js` | `/` | `modulepreload` | 1202 | 620 | 0.61 | src/utils/view-api.mjs | First paint: feed/channel helpers |
| 78 | `DZmqwEAE.js` | `/` | `modulepreload` | 1218 | 609 | 0.59 | src/composables/useTapAnim.ts | First paint / shared shell helper |
| 79 | `wEZcIq0G.js` | `/` | `modulepreload` | 1042 | 592 | 0.58 | src/utils/live-follow.mjs | First paint: feed/channel helpers |
| 80 | `B_crVPAk.js` | `/` | `modulepreload` | 878 | 572 | 0.56 | src/pages/index.vue | First paint: front-door redirect |
| 81 | `TdBV2p-v.js` | `/` | `modulepreload` | 1185 | 545 | 0.53 | src/utils/tenant-settings-nav.ts | First paint / shared shell helper |
| 82 | `1_Krn1r3.js` | `/` | `modulepreload` | 926 | 525 | 0.51 | src/utils/pane-close.ts, src/stores/editMode.ts | First paint store / shell state |
| 83 | `wkcZHttq.js` | `/` | `modulepreload` | 834 | 512 | 0.50 | src/components/MobileBack.vue | First paint (phone shell & responsive breakpoint) |
| 84 | `G4VpdTbg.js` | `/` | `modulepreload` | 1005 | 500 | 0.49 | src/utils/view-prefs.mjs | First paint: theme & view preferences |
| 85 | `BNRX62f8.js` | `/` | `modulepreload` | 825 | 477 | 0.47 | src/utils/msg-jump.mjs | First paint / shared shell helper |
| 86 | `BNNbEoFQ.js` | `/` | `modulepreload` | 860 | 469 | 0.46 | src/utils/people-order.mjs | First paint: sidebar rail & channel/DM order |
| 87 | `CJbCvIcq.js` | `/` | `modulepreload` | 897 | 469 | 0.46 | src/utils/topic-pause.mjs | Message cards / shortcuts; pulled by layout 1-line ref (C3: measured gone) |
| 88 | `Bj0c9SfX.js` | `/` | `modulepreload` | 792 | 464 | 0.45 | src/utils/undo-timer.ts | First paint / shared shell helper |
| 89 | `CS5YW3YE.js` | `/` | `modulepreload` | 724 | 443 | 0.43 | src/components/UiCloseButton.vue | First paint / shared shell helper |
| 90 | `BlsbPO0-.js` | `/` | `modulepreload` | 726 | 433 | 0.42 | (Vite/Rolldown interop runtime helper) | First paint / shared shell helper |
| 91 | `Dk-2xfI4.js` | `/` | `modulepreload` | 655 | 427 | 0.42 | src/utils/upload-retry.mjs | First paint / shared shell helper |
| 92 | `CunDtglU.js` | `/` | `modulepreload` | 644 | 391 | 0.38 | src/utils/build-stamp.mjs | First paint / shared shell helper |
| 93 | `DrpI5SyI.js` | `/` | `modulepreload` | 617 | 373 | 0.36 | src/stores/operator-pane.ts | First paint store / shell state |
| 94 | `DhjyAw84.js` | `/` | `modulepreload` | 545 | 364 | 0.36 | src/components/SheetBackdrop.vue | First paint / shared shell helper |
| 95 | `wcXz1eWv.js` | `/` | `modulepreload` | 513 | 355 | 0.35 | src/components/PoweredBy.vue | First paint / shared shell helper |
| 96 | `JZDRDoOY.js` | `/` | `modulepreload` | 544 | 341 | 0.33 | src/composables/useSettledQuery.ts | First paint: front-door redirect |
| 97 | `QDCYIq3i.js` | `/` | `modulepreload` | 597 | 324 | 0.32 | src/utils/pane-scroll.mjs | First paint: 3-pane desktop layout |
| 98 | `BFifysRt.js` | `/` | `modulepreload` | 432 | 311 | 0.30 | src/utils/clipboard.mjs | First paint / shared shell helper |
| 99 | `s3Ylmp3Y.js` | `/` | `modulepreload` | 440 | 300 | 0.29 | src/utils/doc-path-hook.mjs | Feed render / code fences; pulled by composer fence helpers (C2: measured gone) |
| 100 | `D9t2sZYp.js` | `/` | `modulepreload` | 446 | 272 | 0.27 | src/utils/id-link-gate.mjs | Feed render / code fences; pulled by composer fence helpers (C2: measured gone) |
| 101 | `H4xMJnF3.js` | `/` | `modulepreload` | 402 | 257 | 0.25 | src/composables/useSidePane.ts | First paint / shared shell helper |
| 102 | `D6-96cHX.js` | `/` | `modulepreload` | 342 | 251 | 0.25 | src/utils/omnibox-call.ts | First paint / shared shell helper |
| 103 | `De2TI4BV.js` | `/` | `modulepreload` | 271 | 210 | 0.21 | src/composables/useCopyText.ts | First paint / shared shell helper |
| 104 | `JWdMpFb9.js` | `/` | `modulepreload` | 245 | 182 | 0.18 | src/composables/useOperatorReader.ts | Admin/accountant rail gate probes (tiny, <0.2 KB each) |
| 105 | `BtAQfxpr.js` | `/` | `modulepreload` | 234 | 178 | 0.17 | src/utils/agent-kind.mjs | First paint / shared shell helper |
| 106 | `ghUTB2VX.js` | `/` | `modulepreload` | 182 | 158 | 0.15 | src/composables/useExpensesReader.ts | Admin/accountant rail gate probes (tiny, <0.2 KB each) |
| 107 | `BIHFUnlE.js` | `/` | `modulepreload` | 112 | 113 | 0.11 | src/composables/debugAudience.mjs | First paint / shared shell helper |
| 108 | `CaMX5rQB.js` | `/` | `modulepreload` | 70 | 88 | 0.09 | src/utils/latest-only.mjs | First paint / shared shell helper |
| 109 | `Biv6ZhZv.js` | `/` | `modulepreload` | 65 | 80 | 0.08 | (Vite asset URL helper: `/logo.webp`) | First paint / shared shell helper |
| 110 | `CmScxArY.js` | `/` | `modulepreload` | 54 | 72 | 0.07 | npm: nuxt | First paint / shared shell helper |

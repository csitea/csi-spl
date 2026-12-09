# Rarely used screens that can wait to load (2026-12, grok)

Issue SPL-7597, epic SPL-2403, spec 027. Study only: this lane commits
this note and no product code, and it does not change
`contracts/perf-budgets.json`. A second study of the same question was
ordered separately. This note does not use it.

The placement brief named a folder `027-wui-perf-budget`. That folder is
not on the tree. This note sits with the other spec 027 studies.

## 1. How it was measured

| item | value |
|---|---|
| tree | `6b2ec9690a939be7c0e48dffcd138ade67ab8c30` (origin/master) |
| build | `nuxt generate` the way workflow 10's bundle job does it (mock, locale `en`), then `perf-budget.py bundle` against `contracts/perf-budgets.json` |
| node | v22.23.5, the version the budgets file names for that job. pnpm 9.15.4. nuxt 4.6.4 |
| gzip | node `zlib.gzipSync` level 6, the gate's method. Python's zlib is a different byte count and was not used |
| what the gate counts | `<script src>` plus `<link rel="modulepreload">` on `index.html` (logged-in home) and `200.html` (logged-out page). Prefetch is not counted |
| builds | n=1. A second generate was not run. Two generates are not byte-identical when the checkout path differs, because locale chunk names include that path. A same-checkout before/after is the comparison that can be trusted |
| sourcemaps | off, as in the gate job. This generate wrote 644 client scripts and 0 source maps. A map build changes the gzip (the 2026-12-08 study saw +3.6 KB from map comments) and is not the gate number |
| when | generate finished 2026-12-09T12:03:22Z |

The gate printed `DOC index.html 110 chunk(s) gzip 349 KB`,
`PASS ci_home_gzip_kb 349 <= 349.1`, `ci_home_gzip_kb=349.0`,
`DOC 200.html 3 chunk(s) gzip 153.9 KB`,
`PASS ci_initial_gzip_kb 153.9 <= 154.3`, `ci_initial_gzip_kb=153.9`.
The byte sums below are the same run. The gate rounds to one decimal.

Chunk file names below are from this one generate. The next generate
renames them. The source file is the stable name.

A module marked `preload` in the client manifest is not on the home
gate. On this generate 919 of 938 manifest entries were marked preload,
including catalogues that `index.html` does not modulepreload. The home
set is the HTML parse only.

## 2. Before

| page | chunks | gzip bytes | gate KB | ceiling | result |
|---|---:|---:|---:|---:|---|
| home `index.html` | 110 | 357384 | 349.0 | 349.1 | pass |
| logged-out `200.html` | 3 | 157598 | 153.9 | 154.3 | pass |

357384 / 1024 = 349.008 KB. The exact sum sits 94 bytes under the
349.1 KB mark (349.1 × 1024). The gate fails when the rounded figure
becomes 349.2. Growth of the home set is against a ceiling that is
already touching the rounded line.

157598 / 1024 = 153.904 KB. The logged-out ceiling has about 0.4 KB
of room before 154.3.

The three logged-out chunks are also on the home page. They are the
app entry (95997 B gzip), the Vue runtime (42688 B) and the
vue-router / pinia / DOM renderer chunk (18913 B). Home-only is
110 − 3 = 107 chunks, 357384 − 157598 = 199786 B, 195.1 KB.

The final home HTML also had 128 prefetch links. They are not in the
110 and not in the 349.0 KB.

## 3. What "everyday" means

There is no usage heat map. A search for `heat map`, `heatmap` and
`usage heat` across `vue`, `mjs`, `js`, `ts`, `md`, `py` and `json`
files in this tree returned no matches. The ranking is the static
import graph of the logged-in home page. It is not measured use.

A chunk stays when that graph uses it on first paint or on the
everyday read, compose and live loop, or when it is one of the three
chunks that are also on the logged-out page. Menus, dialogs, admin
pages, settings, the operator console body, the reporting route table,
the sidebar row menu and the shortcut help are the move candidates.

| bucket | chunks | gzip bytes | share |
|---|---:|---:|---:|
| stays (everyday shell) | 103 | 340048 | 95.15% |
| first batch (one home edge each) | 2 | 4568 | 1.28% |
| later (same files as an open string lane) | 2 | 5551 | 1.55% |
| not a clean cut | 3 | 7217 | 2.02% |
| total | 110 | 357384 | 100% |

The ask to keep about 80% of everyday function in the core and move
the rest cannot be met as a 20% cut. By this code path the everyday
shell is already 95.15% of home gzip. The cleanly movable remainder
on this tree is 1.28%. Adding the later pair reaches 2.83%. The three
unclean chunks are a further 2.02% and are not a promise. Forcing
every candidate, clean or not, is 17336 B, 4.85% of home gzip.

## 4. What stays in the core

These six pieces are inside the 340048 B. They are the bulk of the
349.0 KB (234971 B, 229.5 KB):

| piece | gzip bytes | on the logged-out page | why it stays |
|---|---:|---|---|
| app entry | 95997 | yes | nuxt entry. Its static imports are only the two framework chunks. It has 80 dynamic imports. Admin-page strings inside it are inlined modules or route-table paths. Lazy-loading an admin page does not, by itself, shrink this 93.7 KB |
| Vue runtime | 42688 | yes | first paint of both pages |
| layout | 38744 | no | the shell: rail, sidebar, user-menu button. The language switcher, the notification centre and the connection status inside the user menu are already loaded on open |
| English core catalogue | 23106 | no | 1542 keys the first-screen file graph names. Pretty-printed in the chunk (raw 75022 B). Compact JSON of the same object is 68659 B. The two numbers are not interchangeable |
| vue-router, pinia, DOM renderer | 18913 | yes | first paint of both pages |
| message composer | 15523 | no | everyday writing |

Also staying, and named so a later lane does not "save" them: the live
move helper (the layout calls it at setup so a move frame from another
tab moves the rows), the icon table, search, pane focus, pane widths,
the tenant switcher, the dialog shell, the link helper, the avatar
helper, the theme toggle, the mobile stack, the undo snackbar, and the
toasts and the merge confirm the layout mounts immediately. The shared
shortcut-key table stays with the always-on key listener even if the
shortcut help itself leaves.

Moving code out of the two framework chunks would shrink both ceilings.
That is not an app-level batch. A change that adds bytes to the entry
or to those two chunks can fail the logged-out gate (about 0.4 KB of
room) and the home gate (section 2) together.

An `import()` that still runs at setup drops the bytes out of the gate,
because prefetch is not counted, and the reader still downloads them.
Only a fetch that waits until the person opens the feature matches the
request.

## 5. Ranked candidates

Sizes are the whole chunk's gzip from section 1. They are upper bounds.
The second generate was not run, so none of these is a measured after.

| rank | what | chunk (this generate) | gzip bytes | technique | effort | risk |
|---|---|---|---:|---|---|---|
| 1 | reporting path list | `CR9Fu28B.js` | 1406 | extract the path list so the section strip does not static-import the costs module | small | low. The section-list chunk stays. The costs pages keep the rest of the module. Upper bound 1.37 KB |
| 2 | operator console body | `CTZEwrqD.js` | 3162 | move the two visibility helpers into a small file the store imports; the pane, already off the home set, keeps the rest | small | the two helpers stay, so the saving is under 3.09 KB. Two home chunks of 182 B and 158 B that import the store's chunk were not identified by source text |
| 3 | shortcut help | `CQbC7pFl.js` | 3273 | dynamic import when Shift+? opens the list | small | a key delay. The shared key table (2123 B) and its menu helper (1668 B) stay. The layout file is also edited by an unmerged string lane |
| 4 | sidebar row menu | `DEL0ZAgg.js` | 2278 | dynamic import when the row menu opens | small | a click delay. The sidebar file is also edited by that same unmerged lane |

Not in the first batch, because one dynamic import does not remove them:

| what | chunk | gzip bytes | why it stays on the home graph |
|---|---|---:|---|
| markdown inline parser | `CtGcwLvE.js` | 3483 | home parents include the composer, the code-language chunk, and the send-failed strings, and the layout and the live-move helper both load those strings |
| code language list | `FArjrW26.js` | 1577 | the same module exports the send-limit error, and the composer loads that error with a static import |
| mention list | `BqGjYzhf.js` | 2157 | home parents are the layout and the composer, both everyday. The layout edge is the mention toast the shell mounts immediately |

### 5.1 Reporting path list

`section-strip.mjs` static-imports `COSTS_PAGES` and `legacyCostsPath`
from `reporting-costs.mjs`, and `isSectionPage` uses both. The layout
static-imports `isSectionPage`. On this generate the costs chunk's only
home parent is the section-list chunk. Costs pages, the costs header
and the legacy monitoring redirect import the big module from routes
that are already off the home set.

The cut is a new small module that holds the path list and the legacy
path helper. The section strip imports that. The rest of
`reporting-costs.mjs` stays with the costs pages. Upper bound 1406 B.
The section-list chunk itself stays.

### 5.2 Operator console body

The operator pane component is already a separate chunk, off the home
set, loaded when the pane opens. The home edge is the store. The layout
calls `useOperatorPane()` at setup because the rail button has to know
whether the console is visible. The store static-imports
`normalizeOperatorWorkspaces` and `operatorConsoleVisible` from
`operator-console.mjs`. The type import is erased. Those two functions
are small. The mock data, the readiness probe, the filter and the
create call are the rest of the module (the file runs to the mock
readiness export near the end).

The cut is a new small module with those two functions. The store
imports that. The pane keeps importing the rest. `OperatorPane.vue` is
not edited. Upper bound 3162 B, and a bit less because the two
functions stay on the home graph.

The client API already loads its lazy half with a dynamic import, and
that half is off the home set. This row does not touch it.

### 5.3 Why ranks 3 and 4 wait

Both are real cuts. Both edit a file the unmerged string lane also
edits (`default.vue` for the shortcut help, `ChannelSidebar.vue` for
the row menu). Starting them while that branch is open collides.
Sequence them after it lands. Their upper bound together is 5551 B,
5.4 KB. The shortcut help does not take the shared key table with it.

## 6. Recommended batch, and the after figure

Build rows A and B in section 7. Together they are 4568 B, 4.461 KB,
and only if each chunk leaves whole.

| | gzip bytes | gate KB |
|---|---:|---:|
| home before | 357384 | 349.0 |
| home after, if both chunks leave whole and the new helper is negligible | 352816 | 344.5 |
| logged-out before and after | 157598 | 153.9 |

The operator helper that stays makes the home saving smaller than
4.461 KB. The logged-out page does not contain either chunk, so it
stays 153.9 KB. This after column was not produced by a second
generate.

That is the honest size of "the rarely used parts" on this tree. It
is a few KB under a 349.1 KB ceiling, not a dramatic shrink, because
the everyday shell is the home set.

## 7. Build rows

One lane each. The file lists are disjoint. None of them is this study.

| row | files | expected upper bound | when |
|---|---|---|---|
| A | `csi-spl-wui/src/utils/section-strip.mjs`, a new small path module split out of `csi-spl-wui/src/utils/reporting-costs.mjs`. Costs pages keep importing the big module | 1.37 KB | first |
| B | `csi-spl-wui/src/stores/operator-pane.ts`, a new small module split out of `csi-spl-wui/src/utils/operator-console.mjs` with `normalizeOperatorWorkspaces` and `operatorConsoleVisible`. Do not edit `OperatorPane.vue` | 3.09 KB, a bit less | first |
| C | `csi-spl-wui/src/layouts/default.vue`, the shortcut-help import only | 3.20 KB | after the open string lane lands |
| D | `csi-spl-wui/src/components/ChannelSidebar.vue`, so its imports of `sidebar-row-menu.mjs` and `useChannelOrder` run when the row menu opens | 2.22 KB | after that same land |
| E | a new counter module and the open hooks. Counts which panel or dialog opened, per workspace, with no message content. Does not edit the files of rows A–D | none on this generate; it exists so the next round can rank by real opens | any time it stays off A–D |
| F | `csi-spl-wui/src/utils/i18n-first-screen.mjs` and the unit test that pins the key list | unknown gzip. See section 8 | after the open string lane |

Recommended first batch: rows A and B.

Row E is the missing measurement. This study's ranking is the import
graph. A counter of panel and dialog opens, per workspace, with no
message body, is what would let the next round rank by use.

## 8. Strings, and the lane that is not on master yet

The English core chunk counts as stay in the 95.15%. The splitter on
this tree, same node, reported keep 1542, core leaves 1542, second-catalogue
leaves 3049, compact core 68659 B, compact second catalogue 132499 B.
The home chunk's gzip is 23106 B. A compact-byte sum is not a gzip saving.

Prefixes that are clearly not first paint, compact bytes: operator 4200,
tenant settings 2641, monitoring 2223, checkout 1521, release notes 1257,
reporting 1211. Sum 13053 B compact. Gzip of that cut was not generated.
Everyday-looking prefixes (feed, sidebar, auth, search, channels,
composer, topic, user menu) are 33032 of the 68659. The remainder is
not a list of rare strings: flow, notify, users, events and contacts
may be everyday, and a key named in a first-screen file keeps its whole
subtree in the core even when the component is supposed to wait.

The second catalogues and the non-English core catalogues are already
off the home modulepreload. Moving them again saves nothing on this gate.

SPL-7457 is on this tree (`ac9af2bd56`). It moved operator-caps label
strings off the first screen and lowered the home ceiling from 349.5
to 349.1. This study did not re-measure that delta.

SPL-7577 is not on this tree. `155d0b1a4a` (the three dialogs wait for
the second catalogue) and `2341534169` (ceiling 349.1 to 348.5) are not
ancestors of origin/master. They are on `review/c-944-spl7577-headroom`.
The on-demand component list in `i18n-first-screen.mjs` on this tree
does not name `ChannelPropertiesDialog`, `OperatorPane` or
`ReleaseNotesDialog`. Their reported measurement (their base, same
gate) was home 357319 B to 355376 B, logged-out 157595 B to 157613 B.
This study's before is `6b2ec9690`, without that land. Rows C, D and F
wait for it because they touch `default.vue`, `ChannelSidebar.vue` or
`i18n-first-screen.mjs`. Rows A and B do not.

The string-lane pitfall applies to row F: a gate key that a first-screen
file still names keeps the subtree in the core. The dialog's own script
is already off the home set; what that lane moves is strings.

## 9. The 2026-12-08 floor study

`first-screen-floor-2026-12-08.md` (SPL-7454) measured an older tree,
`c93112cf5d`, with source maps and browser coverage, and reported home
349.5 KB. It recorded that the client stores no route-open counts.
Its candidate KB, its theoretical floor and its proposed ceiling
allowance are that study's numbers. They are not copied here, and this
note does not raise any ceiling.

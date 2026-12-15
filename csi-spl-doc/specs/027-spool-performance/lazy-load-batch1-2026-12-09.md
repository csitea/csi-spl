# Lazy-load Batch 1: measured record (2026-12-09, SPL-7606)

The owner chose A on poll 227a22c7 (msg a11bc16a): Batch 1 of the
lazy-load study (agy study `2bf466d7b8`, section 5), estimated at
-26 KB gzip on the home set with no delayed paint. This file records what
each commit measured. The usage counter (SPL-7607) is another lane.

## 1. How it was measured

- One box, one checkout path, the wf 10 generate environment, Node 22.23.5
  (the CI version), `perf-budget.py` gzip, the chunk-cycles check.
- n = 1 build per arm. Each arm is the tree of its commit, measured before
  that commit was made (the row's parent sha plus its change).
- `ci_home_gzip_kb` is `index.html`'s chunk set; `ci_initial_gzip_kb` is
  `200.html`'s.

## 2. Results

| arm | commit | index.html (home) | chunks | delta | 200.html (initial) |
|---|---|---|---|---|---|
| base | ace783782a | 355708 B (347.4 KB) | 110 | | 157649 B |
| C3 shortcut map | 48d56cb0a5 | 348140 B (340.0 KB) | 107 | -7568 B | 157701 B |
| C2 fence helpers | 074f93a14e | 341012 B (333.0 KB) | 102 | -7128 B | 157662 B |
| C4 operator probe, Costs paths | cf730151d6 | 337149 B (329.2 KB) | 102 | -3863 B | 157692 B |
| C1a i18n walk | 31eb2f2187 | 333367 B (325.6 KB) | 102 | -3782 B | 157695 B |

Batch total: home set 355708 -> 333367 B, **-22341 B (-21.8 KB)**, 8 fewer
chunks. Budget PASS and 0 chunk cycles on every arm.

`200.html` moved by +3..+52 B on this base. Batch 1 frees no
`ci_initial_gzip_kb` bytes. Section 5 corrects "all of it chunk hash
names": each new lazy chunk also adds its name to the entry chunk's
preload table.
The C1a i18n change shrinks the core catalogue (1387 -> 1165 keys),
which the home set downloads; the initial set does not carry it.

## 3. What each commit moved

- **C3**: the layout's Shift + ? flag and the shortcut switch moved to
  `useMsgShortcutsHelp.ts` and `msg-shortcuts-core.mjs`; `/` no longer
  downloads the message shortcut map.
- **C2**: the composer's fence helpers and send limit moved to
  `code-fence-core.mjs`; `/` no longer downloads `code-blocks.mjs` and
  `code-view.mjs`.
- **C4**: `operator-probe-core.mjs` and `reporting-costs-paths.mjs`;
  `/` no longer downloads `operator-console.mjs` and `reporting-costs.mjs`.
- **C1a**: the i18n split treats `*-mock.mjs` as on demand and
  idle-gates `spool-client-lazy.mjs`, `checkout-client.ts` and
  `contacts-client.mjs` (`ON_DEMAND_COMPONENTS`).

Guard: `tests/unit/first-screen-static.test.mjs` fails when a moved module
comes back into the static closure of `/`; `tests/unit/i18n-split.test.mjs`
fails when the mock or on-demand clients' words come back into core.

## 4. Not in this batch

- **C1b**: the 20 already-lazy components that still gate on `te()` keys
  in core. Left out of this lane; a follow-up issue is needed.
- The `ci_home_gzip_kb` ceiling (348.5) is unchanged. The headroom rule
  (first-screen-floor-2026-12-08.md section 5) is still a proposal for
  the owner.
- The `issues-bulk.ts` dynamic import of the study's C4 (estimated
  -0.65 KB, never measured) is not in C4 here.
- Measured -21.8 KB against the study's measured -26.05 KB (its base
  355400 B on d2d92f7e75, this one 355708 B on ace783782a). Per part,
  study vs here: C1 -7.13 vs -3.7 KB (C1a only; C1b is the rest, ~3.4 KB),
  C2 -7.33 vs -7.0 KB, C3 -8.21 vs -7.4 KB, C4 -4.17 vs -3.8 KB.

## 5. Rebase onto d4e51afcc4 and the C5 entry cut (2026-12-15)

The owner lifted the 12-12 pause (t1 c5378883, msg 6585e4fa). The 5
commits were rebased onto trunk d4e51afcc4. The pre-push gate then refused
them: `200.html` read 154.1 KB, inside the local 0.3 KB margin under the
154.3 ceiling (`_ppe_budget_margin`). The batch adds no code to the entry
chunk. Its splits make 4 more lazy chunks, and the entry chunk's preload
table (`__vite__mapDeps`) names each one: 532 -> 536 names, +88 B gzip.
The ceiling stays (owner polls e99a974d and c5c17e17: no raise, cut
first), so C5 cuts the entry chunk instead.

- **C5**: `showAlert`, `notificationOptions` and `notificationTarget`
  moved from `notify.mjs` to `notify-show.mjs`. The notification store
  loads it on the first alert (a ping or Settings' test alert), so it
  leaves the entry chunk. An alert now waits for that one import the
  first time; the chime still plays at once.
- **C5 fix** (send-back e6337999): with the alert raised only after the
  import resolved, `tests/e2e/chime-mute.test.mjs` read no alert (wf 10
  run 49669819194, 6 of 32 red). The store now loads `notify-show.mjs`
  once at start and keeps it, so a ping raises its alert in the same task
  as before C5; only a ping before the chunk arrives waits. Same box,
  served generated bundle, n = 1 each: chime-mute 26/32 on 85f0098214,
  32/32 with the fix; 200.html 157614 B (153.9 KB, +56 B over C5).

Same box and checkout path, wf 10 generate env, Node 22.23.5, n = 2 per
arm, every run byte-identical:

| arm | sha | 200.html (initial) | entry chunk gzip | index.html (home) | chunks |
|---|---|---|---|---|---|
| trunk | d4e51afcc4 | 157726 B (154.0 KB) | 96125 B | 356305 B (348.0 KB) | 110 |
| Batch 1 rebased | 0dcaf3460d | 157814 B (154.1 KB) | 96213 B | 332956 B (325.2 KB) | 103 |
| Batch 1 + C5 | this commit | 157558 B (153.9 KB) | 95957 B | 332705 B (324.9 KB) | 103 |

The rebased Batch 1 head was measured n = 1. Against trunk:
`200.html` -168 B, home set -23600 B (-23.0 KB). The vendor chunks of
`200.html` are byte-identical in every arm. Budget PASS and 0 chunk cycles
in every arm.


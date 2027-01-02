# 087: on a phone, Back is always one level, and the app reopens where you left off

**Feature ID**: `087-phone-back-and-resume` · **Milestone**: M3 · **Status**: Planned
**Created**: 2026-10-05 · **Lane**: c-246 (spec only) · **Topic**: c893c3a9-b31e-45ca-a61b-fc8260f2d800
**Authority**: this file for the behaviour; `tasks.md` for what is built, with the sha and the check for each item. Status vocabulary: `../README.md` §2.3. Docs only: this spec builds nothing.

Builds on, and does not repeat:
[043 the WUI on phones](../043-spool-wui-mobile/spec.md) (N1-N5 the three-level stack, T005 the swipe, T055 overlays as stack steps).

Evidence base: `../../doc/md/mobile-usability-consensus-20261005.md` D7, U1 and build item 4,
`../../doc/md/mobile-usability-ideas-20261004.md` §1.1 task 9, §3.4, `../../doc/md/mobile-usability-grok-view-20261005.md` A7, A8.

---

## 1. Why, and the owner's ask

Owner: "ideas for specs to improve the ui usability for mobile" (prd t1 `c893c3a9`, msg `cb3a56c0`); DoD "the ready specs to implement" (`44ff08f3`). Back has failed the owner before: c78fb3ec, "the back button on both the bottom and top bars does not work ... one has to close the app" (`src/utils/mobile-stack.mjs:60-66`). The consensus joins two items that live in the same code (`useMobileStack`): a Back that never leaves the level structure, and a reopen that rebuilds it.

## 2. Today, measured

Mock bundle, tree `7289ef28` (c-246) and g-249's pass, touch, n = 1 per row.

| # | fact | evidence |
|---|---|---|
| 1 | Reopening the app at `/` (the manifest `start_url`, the home-screen icon) after `/channel/feedback` lands on **level 1, Messages tab**: the place is lost; getting back costs 2 taps (channel) or 3 (topic) | c-246 ideas §1.1 task 9 |
| 2 | **Browser Back from level 1 after a visit to `/login` shows the sign-in page while signed in**: "Sign-in is unavailable right now. Signed in as HUM-1 · Continue to topics · Sign out" | c-246, 360x780, `/login` -> `/` -> Back (`w10-back-to-login-360.png`); g-249 A7/A8 saw the same screen after an edge swipe |
| 3 | g-249: an edge swipe from x = 8 at level 3 went to level 1 at 360 (skipping the channel) | g-249 A8, n = 1 |
| 4 | c-246 could **not** reproduce row 3: an edge swipe (x = 8) and a swipe from x = 100 each went 3 -> 2 at 360 and 390 on the tap path (Channels, `#lobby`, a card), and 3 -> 2 -> 1 on four deep-link entries (fresh tab at `?topic=`; `/` then `?topic=`; `/login`, `/`, `?topic=`; `/channel/lobby` then `?topic=`); browser Back 3 -> 2 at both widths | c-246 walks 8-9, n = 1 per path and width |
| 4a | Browser Back on deep links was not measured in v0.1; measured 2026-10-05 by T002 (`phone-back-matrix`, n = 3): 16 cells red, every deep-link entry at both widths skips levels or leaves the app (tasks T007) | c-283, T002 |
| 5 | The in-app swipe is one listener on the shell (`layouts/default.vue:32` `@touchend` -> `useMobileStack().swipe.onTouchEnd`), active only at level > 1; a pop walks `history.back()` when the entry under is ours (`mobileHasBelow`), else steps down in place | `src/composables/useMobileStack.ts:301-335` |
| 6 | The normal sign-in leaves no `/login` entry (`navigateTo(redirect, { replace: true })`); an external identity-provider round trip or a typed `/login` does | `src/pages/login.vue:96`; `middleware/signed-out-redirect.global.ts:36,74` |
| 7 | CDP touch events cannot drive the **browser's own** back gesture (iOS Safari edge swipe, Android system Back). Neither walk measured it | both docs, "not measured" |

So the measured defects are rows 1 and 2. Row 3 is unreproduced: this spec turns every Back path into a gate, so a skip on any path is caught, and asks a real-phone pass for row 7.

## 3. The design

### 3.1 Back never shows the sign-in page to a signed-in member

When a history step (Back, a swipe, the OS gesture) lands on `/login` and the session is signed in, the app does not render the sign-in page. It replaces that entry with the app's front door and steps back once more, so Back continues out of the app exactly as it would have without the stale entry. A signed-out member still sees the sign-in page.

### 3.2 Back is one level on every path: a gate

One e2e matrix, part of CI: **entry** x **method** x **width**.

- entries: the tap path to level 3; a fresh tab at level 3 (`?topic=`); a fresh tab at level 2; `/` then a level-3 deep link; `/login`, `/`, then level 3; a resumed place (§3.3); a notification open (`/m/<msg_id>`)
- methods: the header chevron, the dock Back, the edge swipe (x = 8), a swipe from x = 100, browser Back, and the same with an overlay (a sheet) open first
- widths: 360x780, 390x844

Each step must move exactly one level (3 -> 2 -> 1), an overlay first closes itself (T055), and no step reaches `/login` while signed in.

### 3.3 Reopen where you left off

- The app remembers, per signed-in member, the last place shown: the route, its `?topic=` and the anchor message of the scroll position (`spool.lastPlace` in the browser: `{<human_id>: {path, topic, anchor, ts}}`).
- A cold start at `/` (no query, no hash, not a notification open) within **12 hours** of `ts` opens that place, at that anchor, with the stack rebuilt under it: level 2 under a level-3 place, level 1 under that, so Back walks 3 -> 2 -> 1 and only then leaves the app.
- A deep link, a notification tap (`notify-open`), a shared URL or a `?settings=` route always wins over the restore.
- Sign-out deletes the member's entry (as 080 FR-008 does for drafts). A place that no longer exists (archived topic, removed channel) falls back to level 1 without an error.
- Phones only (<= 820 px). A desktop keeps its tabs.

### 3.4 Back in a discussion: one level, never another section

Owner HUM-10, t1 `90194aeb` (msg `1966d7e6`, 2026-11-10, SPL-5232): "Regardless of which back button I'm using (the top one or the bottom one)" Back in a discussion (a channel, the lobby, a direct message) is one level up, and "it shouldn't bring me on mobile into some completely different section".

| on screen | the chevron, the dock's Back, a swipe |
|---|---|
| a topic (level 3) | its channel's topics (level 2) |
| a channel's topics (level 2) | the channel list (level 1) |
| the channel list (level 1) | the previous view, as browser Back; the dock's Back is enabled only while the tab has an app entry before this one (vue-router `state.back`), else disabled as before. The top chevron is drawn there too (SPL-5268), in the head of the Channels and Direct messages lists, only while that entry exists: no entry, no chevron (no dead tap) |

Measured on origin/master `b52b7838d`, mock bundle, n = 1 per cell at 360 and 390: a channel opened by a link from another section's page (an issue's discussion link, Notes) left its entry tagged with that page's level (`splBelow` 2), and `mobileBackStep` took any entry below as `history.back()`, so Back at the channel's topics went to the Issues list (2 -> 2), 8 of 8 cells (chevron, dock, edge and mid swipe). The tap path, the rail tap from another section, deep links and a reload already walked 3 -> 2 -> 1. The rule: in a discussion `history.back()` is taken only when the entry below is a LOWER level of ours; otherwise Back steps down in place. A lower level keeps CLE-77882 (a message opened in place from a list returns to the list). Browser Back keeps the browser's history (the page the link was on). The gate: `phone-back-matrix` entries `link` and `rail`.

**Browser Back walks the levels too; only the channel list leaves Discussions.** Owner HUM-10, t1 `acfc125c` (2026-11-24, msgs `6d7f4f27`, `64154494`, `d911deb2`, SPL-6379): "Whenever I'm on the topics listing in a channel, if I click on the back button or on the back button on the top row, I should get to the channel level and not outside of the whole discussions UI" ... "Once I am in the discussions area, the only way to get out of there when clicking the back button is by being on the channels' top channels view."

| on screen | Back (browser Back and the top chevron; the dock's Back and a swipe too) goes to |
|---|---|
| a topic | that channel's topics list |
| a channel's topics list | the channel list (Discussions' top level) |
| the channel list | out of Discussions (the ONLY place that leaves it) |

Measured on origin/master `09f137d40`, mock bundle, n = 1 per cell at 360 and 390: the chevron already met it on every entry, but browser Back from a channel's topics left Discussions when the entry had no level of ours under it: a fresh tab or deep link of the channel and of a topic left the app (`about:blank`), and a channel opened by a link from another section's page went back to that page (`/issues`). The rule in code (`mobileDiscussionStack`, applied by `useMobileStack`): a discussion entry (a channel, the lobby, a DM) at level 2 or 3 with no level of ours directly under it (a fresh load, a link from another section, another channel or a topic) becomes the channel list (level 1, the same page, no topic), and the topics (level 2) and, on a topic, the topic (level 3) are pushed on top of it; a topic opened on such topics builds them the same way. So browser Back walks 3 -> 2 -> 1, and the next Back from the channel list leaves (the page before it, or the app). 1440 px is unchanged: no stack, the channel list is on screen beside every feed, and browser Back stays the browser's own history (deep link: leaves; a link from `/issues`: back to it). The gate: `tests/e2e/phone-topics-back-to-channels.test.mjs` (entries tap, deep, topic, link, rail, section x browser Back, chevron x 360, 390; 1440 printed as INFO).

**The top of another section opened from a topic.** Owner HUM-10, t1 `acfc125c` (poll `e70d1a05`, answer A, 2026-11-24, SPL-6356): "Back to that exact topic, like the browser's Back". A section reached from inside a topic (its control in the strip, which stays on top at level 3: Docs, Help, Workspace settings, Issues, Notes, Archive, Calendar, Monitoring, Reporting) and Back pressed at that section's top lands on that exact topic (the channel and the topic, level 3), by every in-app Back the section draws (the head's chevron, the dock's Back, a swipe) and by browser Back. In code it is the section rule above: outside a discussion an entry of ours below is `history.back()` (`mobileBackStep`, the section page's entry has the topic's level-3 entry below it). Docs keeps it after a walk down and back up its own levels (a folder, a document). Measured on origin/master `aea828942` (the tree prd serves for the WUI), mock bundle, n = 1 per cell at 360 and 390: every cell already lands on the topic, entries the store open, a tap on the topic's card, a fresh tab at `?topic=` and a notification open. The gate: `phone-back-section-top`.

### 3.5 On a computer: Back in an open discussion shows its list (SPL-9872)

A member's report: "With the Back arrow I leave the app completely", in an open discussion. Above 820 px a discussion opened beside its list replaced the list's history entry, so on a tab that began there nothing of the app was under it.

The rule: an open discussion is one history entry over its channel's list, so Back shows the list and the next Back does what it did before the discussion opened. One entry, however many discussions are opened in a row; one closed by its X costs no extra Back; Forward opens the discussion again. A discussion opened by a link from inside the app (Issues, search, an alert) still returns to where the link was. In code: `deskOpenPlan` and `deskPopIsDead` (`src/utils/mobile-stack.mjs`), applied by `useMobileStack`, the only writer of this history.

Measured on origin/master `497ac11d0d` and with the fix, mock bundle, 1440x900, a tab that began at about:blank, n = 1 per cell; each cell is where the first and the second Back land:

| the discussion was opened by | before | with the fix |
|---|---|---|
| a click in the channel's list; the same from `/`; two opened in a row; one closed by its X and another opened | out of the app | the list, then out |
| a link with `?topic=`; `/m/<msg_id>`; `/t/<task_id>`; a reload in the open discussion; a `?topic=` link with no stored sign-in | out of the app | the list, then out |
| Issues, then the channel's list, then a click | Issues, then out | the list, then Issues |
| a link from Issues; an alert opened inside the app | that page, then out | the same |

At 820 and 390 px no entry left the app from an open discussion, before or after (9 entries each). The cold start that restores the last place (§3.3) is not built, so it has no row. Not measured: Chrome's own Back button may pass over an entry that a page added before the reader first clicked or typed in it, so on a `?topic=` link that nobody touched it can still leave at once; the test's Back does not apply that rule. The gate: `tests/e2e/discussion-back-to-list.test.mjs`.

### 3.6 A link to People opens the list of people (SPL-10434)

At 820 px and below `/people` opened at level 2, the middle panel, which holds one line ("Select a person to see their card."); the list itself is the People section of the left panel, level 1. Consensus item U3 (`../../doc/md/mobile-usability-consensus-20261005.md`) names it.

The rule: a page whose whole content is the left panel's list has no level 2 on a phone. `/people` (any locale prefix) is level 1 with the People section selected, on a direct visit, a reload, a link inside the app, and after a person or a contact is removed. A person's card (`/people/<id>`) stays level 2, and Back from it is the list. Above 820 px nothing changes: the list stands beside the middle panel. In code: `isMobileListPage` and `mobileLoadLevel` (`src/utils/mobile-stack.mjs`), applied by `useMobileStack`. The gate: `tests/e2e/people-on-phone.test.mjs`, at 390, 700 and 1440 px.

## 4. User stories

| ID | Priority | Role | Story | Benefit |
|---|---|---|---|---|
| **US1** | **P1** | Member on a phone | Reopen the app and be back in the channel or topic I left | 2-3 taps saved per return |
| **US2** | **P1** | Member on a phone | Press Back and always go one step up | no surprise jumps |
| **US3** | **P1** | Signed-in member | Never see the sign-in page by pressing Back | no "unavailable" scare |
| **US4** | **P2** | Member opening an alert | Land on the alert's message, not my last place | the alert wins |

## 5. Functional requirements

| ID | Description | Status |
|---|---|---|
| **FR-001** | A history step that lands on `/login` with a signed-in session replaces that entry with the front door and steps back once more; the sign-in page is never painted for a signed-in member | Planned |
| **FR-002** | Every Back method (chevron, dock Back, edge swipe, mid swipe, browser Back) moves exactly one level from every entry of §3.2, at 360 and 390 px; with an overlay open the first Back closes it | Partial (043 T005, T055 cover the tap path; the matrix is new) |
| **FR-003** | The app stores the last place per human id in `spool.lastPlace` (`path`, `topic`, `anchor`, `ts`) on every level-2/3 change and on `pagehide` | Planned |
| **FR-004** | A cold start at bare `/` within 12 h of `ts` opens the stored place with the stack rebuilt under it (history entries tagged 1 and 2 below a level-3 place) and scrolls to `anchor` | Planned |
| **FR-005** | A deep link, a query or hash, a notification open (`/m/<id>`, `notify-open`) or a `?settings=` route skips the restore | Planned |
| **FR-006** | Sign-out deletes the member's `spool.lastPlace` entry; a stored place that fails to load falls back to level 1 with no error notice | Planned |
| **FR-007** | Above 820 px no restore runs; Back is unchanged except from an open discussion, where it shows the channel's list first (§3.5) | Partial (§3.5 done, SPL-9872) |
| **FR-009** | In a discussion every in-app Back (chevron, dock, swipe) moves one level (§3.4): the topic to its topics, the topics to the channel list, never to an entry of another section; at level 1 the dock's Back and the top chevron (drawn only then, SPL-5268) are browser Back while an app entry is before it. At the top of another section opened from inside a topic, every in-app Back returns to that exact topic, as browser Back does (SPL-6356). Browser Back walks the same levels, however the discussion was entered (a deep link, a link from another section): the topic to its topics, the topics to the channel list, and only the channel list leaves Discussions (SPL-6379) | Done (SPL-5232, SPL-5268, SPL-6356, SPL-6379) |
| **FR-010** | At 820 px and below `/people` is the list of people (level 1, section People) on a visit, a reload and a link inside the app; Back from a person returns to it (§3.6) | Done (SPL-10434) |
| **FR-008** | Help `interface-overview.md` §8 says the app reopens where you left off on a phone, and how to start fresh (the section chooser) | Planned |

## 6. Acceptance scenarios

All e2e against a generated mock bundle with a signed-in mock session (`spool.mock.session`), touch on, at 360x780 and 390x844.

| # | Check / test | Proves |
|---|---|---|
| **AC1** | `/login`, then `/`, then browser Back: the URL is not `/login`, and no element with `data-test` of the sign-in form or the text "Sign-in is unavailable" is painted at any point (MutationObserver log) | FR-001 |
| **AC2** | the §3.2 matrix (7 entries x 6 methods x 2 widths): each Back moves `data-mobile-level` by exactly one, an open sheet closes first, and `/login` never appears; the run prints the full matrix | FR-002 |
| **AC3** | open `#feedback`, then a topic, scroll to its 3rd reply; close the page; new page at `/` -> level 3, the same topic, the 3rd reply in view; Back -> level 2 `#feedback`; Back -> level 1 | FR-003, FR-004 |
| **AC4** | as AC3, but `ts` set 13 h back -> level 1 | FR-004 |
| **AC5** | as AC3, but open `/m/<msg_id>` of another message -> that message, not the stored place; and `/?settings=` -> the settings list | FR-005 |
| **AC6** | sign out -> `localStorage['spool.lastPlace']` has no entry for that human; a stored topic id that the mock does not know -> level 1, no `ErrorNotice` | FR-006 |
| **AC7** | 1440x900: a fresh `/` opens as before; the `mobile-stack`, `mobile-back-stuck`, `mobile-overlay` e2e and the `notify` unit test stay green | FR-007 |
| **AC8** | real phone (tasks T006): the OS back gesture (iOS Safari edge swipe in an installed app, Android system Back) on the AC2 tap path moves one level and never shows sign-in | FR-002 on the real gesture |

## 7. Overlaps

| with | how |
|---|---|
| 043 (`useMobileStack`, N3-N5, T055) | the stack and its history tags are reused; the restore pushes tagged entries the same way `push()` does. 043's rule that only `useMobileStack` writes stack history holds: the restore lives in it |
| 080 (drafts) and 088 (phone drafts) | the restored place loads its draft through 080's model; 088 owns that interplay |
| 085 (phone composer) | none in code |
| `notify-open` (CLE-77890) | an alert open wins (FR-005) |
| consensus Q1 (the section bar) | independent; the bar's More sheet is an overlay (T055 rules) |
| c78fb3ec, `mobile-back-stuck.test.mjs` | the earlier Back fix; its test joins the gate |

## 8. Not in scope

Restoring on a desktop. Syncing the last place across devices. Changing the 043 level model.

## 9. Open questions, each with a recommended answer

| # | Question | Recommended answer |
|---|---|---|
| **Q1** | How long is a stored place fresh? | **12 hours**: covers a working day and an overnight break is a fresh start at the section chooser. Slack has no limit; a limit avoids reopening a stale thread days later |
| **Q2** | Restore level 3 (the topic) or only level 2 (its channel)? | **Level 3**, with level 2 rebuilt under it, so one Back is the channel (Slack, WhatsApp reopen the thread you were in) |
| **Q3** | At level 1, should Back leave the app or stay? | **Leave**, as today: Android expects the system Back at the root to leave; the fix is only that no stale `/login` sits in between (FR-001) |
| **Q4** | Keep the browser storage key per human id or per tab? | **Per human id**, the 080 pattern: a second member on the same browser never reopens the first one's place |

## 10. Version log

| Version | Change | Author |
|---|---|---|
| v0.1 | First spec from the mobile consensus, build item 4 (D7 + U1) | c-246 |
| v0.2 | §3.4 and FR-009: Back in a discussion per level (owner t1 90194aeb, SPL-5232) | c-498 |
| v0.3 | §3.4 and FR-009: the top chevron at level 1 of Discussions, as browser Back (owner t1 90194aeb, poll 157965f2 A, SPL-5268) | c-455 |
| v0.4 | §3.4 and FR-009: Back at the top of another section opened from a topic returns to that exact topic (owner t1 acfc125c, poll e70d1a05 A, SPL-6356) | c-680 |
| v0.5 | §3.4 and FR-009: browser Back and the chevron from a channel's topics go to the channel list, the only place that leaves Discussions (owner t1 acfc125c, msgs 6d7f4f27, 64154494, d911deb2, SPL-6379) | c-087 |
| v0.6 | §3.5 and FR-007: on a computer, Back in an open discussion shows its channel's list (SPL-9872) | c-063 |
| v0.7 | §3.6 and FR-010: a link to People on a phone opens the list of people (SPL-10434) | c-795 |

<!-- version: 0.7.0 · updated: 2027-01-02 · last-edit: 2027-01-02T16:45:00Z -->

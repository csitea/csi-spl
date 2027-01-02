# Feature Specification: The WUI on Phones and Small Tablets (one panel at a time)

**Feature ID**: `043-spool-wui-mobile` · **Milestone**: M3 · **Status**: In progress (see `tasks.md`)
**Created**: 2026-09-27 · **Lead + verifier**: CLE-35022 · **Epic**: SPL-988 (lanes SPL-989..993)
**Authority**: this file for the rule; `tasks.md` for the lanes, the file ownership and what is built.

Status vocabulary follows `../README.md` §2.3.

Addendum (2026-11-13, SPL-5467): CLE-77886 also gave every section page a
close X on the desktop (`SectionClose.vue`). The owner retired it (HUM-10, t1
fc38e637 msg d93462e4: "the users should use only the left sections bar to
navigate"): no section page has one, on a desktop or a phone; the left
sections bar is the only way out. The phone rules below are unchanged.

## 1. The owner's request, verbatim

prd t1 `#spool-hub-mobile`, topic `c397d781-5d22-4566-8aad-e1d0dfb7b760`, 2026-09-27 07:55-08:08Z:

> we need a complete revamp on the mobile site

> should start with analysis from all of the agent types ...

> than a small discussion on the subject and taking a new plan

> and by mobile I mean up till small tablettes size ...

> the mobile should behave a bit like the slack app

> basically all of the most used functions available on this desktop web app should be available for mobile as well ..

> now the channels and left most pane gets collapsed ...

> the problem is the 3 vertical lines - the regular smart phones are too narrow for that , so we need some kind of
> accordion / each pannel at the time , type of UI ... which will go slowly from left to write and slide .. .

> so first the user will end up always choosing the sections - channels , issues , flow etc. and see the left most
> panel only , than only after clicking the left most panel should close and the middle pannel shoud open , than on
> click the third panel will open and by closing one will be able to go back to the second and the first view

> ok , this is your job to work now autonomously for the next 100 minutes ... fork new agents all of the time

## 2. Scope

- **S1** "Mobile" is a viewport at most **820 px** wide: phones (360-430 px) and small tablets in portrait
  (600-820 px). The one breakpoint is the literal `@media (max-width: 820px)` with the token
  `--mobile-max: 820px` (`assets/css/base.css`); `--tap: 44px` is the touch target.
- **S2** Above 820 px **nothing changes**: the desktop 3-pane layout stays pixel-identical. Every lane proves it
  with a 1440 px screenshot before and after its change.
- **S3** The WUI only (`csi-spl-wui`). The hub API does not change.

## 3. Today, measured (the analysis)

Run: prd e2e, build v0.9.7 (trunk `f9e87b07`), headless Chrome with touch emulation, n=1 per width, 8 routes plus
the open-topic, message-menu, emoji and search flows. The full tables are in the topic (message `a657ea12`,
08:18Z) and in `analysis.md` in this folder.

| area | 360-430 px | 768 px | 820 px |
|---|---|---|---|
| layout | three columns: a 72 px sidebar (rail 18-22 px + list 51-54 px) and a 288-358 px feed | the same 72 px sidebar | the desktop layout (260 + 554) |
| channel and DM names | hidden (`#` and avatars only) | hidden | shown |
| rail tab tap size | 17-21 px | 37 px | 40 px |
| topic pane | 280 px over the feed, which still shows a 72-150 px strip | 380 px overlay | 380 px overlay |
| Back after opening a topic | leaves the page (no history entry) | same | same |
| composer in a channel | **none**: it is in the top bar behind the search icon | top bar | top bar |
| message menu / emoji buttons | 32 / 32 px (at 360 the picker did not open) | 32 / 32 | 32 / 32 |
| hover-only controls | the 3 card-clip mode buttons (opacity 0) | same | same |
| controls under 44 px (#lobby) | 136-138 of 162 | 159 of 163 | 146 of 163 |
| Issues | an 8-column table with 106-130 controls off-screen; the detail is a 380 px overlay | 31 off-screen | 54 off-screen |
| page x-scroll | none | none | none |

AGY-3501 posted an independent code-read analysis (08:11Z). It agrees on every item above. It adds two: no
`viewport-fit=cover` / safe-area insets (notch, home bar), and inputs under 16 px make iOS zoom on focus. It
disagrees on one: it read the phone topic pane as full-width, but the measured width is 280 px.

## 4. The navigation model (the owner's, fixed)

- **N1** The stack has three levels, and **only one is on screen** at <= 820 px:
  1. **Level 1, sections**: the section chooser (DMs, Channels, Issues, Topics, Flow, Event log, Archive, and Users
     for admins) and the chosen section's list, full width, with every name shown.
  2. **Level 2, the list or feed**: the page of the route (a channel, a DM, #lobby, /issues, /search, /settings,
     /events, /archive), full width.
  3. **Level 3, the item**: an open topic, thread or issue, full width.
- **N2** The app opens on level 1. A tap on a row goes to level 2. A tap on a message's topic, a reply count or an
  issue goes to level 3.
- **N3** Closing goes back **one** level (3 -> 2 -> 1). The header's back arrow, a right swipe from the left edge,
  and browser/OS Back all do the same thing, because each level is a history entry.
- **N4** Moving between levels is a 200 ms horizontal slide (forward from the right, back to the right). There is
  none under `prefers-reduced-motion`.
- **N5** One module owns the stack: `composables/useMobileStack.ts` over the pure `utils/mobile-stack.mjs`
  (M1, `f35dca1c`; `rightPanel(open, close)` for an open issue, `558f3e03`). It provides `isMobile`, `level`,
  `push(2)`, `pop()`, `home()` and `rightPanel()`. Route changes and topic opens need no call. No other file writes
  stack or history logic. The shell sets `data-mobile-level="1|2|3"` on `.spool-shell`.

## 5. Decisions (the discussion round, in the topic after the analysis)

| # | question | decision | why |
|---|---|---|---|
| D1 | a bottom tab bar or the level-1 panel? | **level 1**: the sections as a 44 px icon+label strip across the top of level 1, with the list below. No bottom tab bar. | the owner's model makes level 1 the chooser, so a tab bar would duplicate it and cost 56 px on every screen |
| D2 | tablets 600-820 px | one panel, the same as phones, plus a narrow channel strip beside levels 2 and 3 (amended 2026-10-19, SPL-2145) | the owner said "up till small tablets", and one rule is simpler to test. Amended: an outside UI review the owner pasted (HUM-10, t1 1061f05f msg 4d63f24c, suggestion 3) asked for "a narrow sidebar strip" at 600-820 px instead of single-panel stacking. `components/TabletStrip.vue`: 60 px, each channel as its initials (name on title / aria-label), the open one `aria-current`, a top button that expands to the full list (level 1). Hidden on level 1 and on a section page (its own strip is on top). Under 600 px nothing changes. Test: `tests/e2e/tablet-strip.test.mjs` (700 and 390 px) |
| D3 | message actions | a **visible 44 px menu button** and a **visible 44 px emoji button**, and a long-press opens the same actions as a bottom sheet (reactions, reply in topic, edit, delete, kind, copy link) | there is no hover on touch. Amended 2026-09-27 ~10:45Z: the first build hid the emoji button on phones (reactions only in the sheet); the owner, topic e0b12a2c: "the \"set emoji\" button is not visible on mobile" |
| D4 | composer | pinned to the **bottom** of levels 2 and 3, above the keyboard (`visualViewport`, `interactive-widget=resizes-content`); on phones the top bar keeps search only, as a full-screen sheet | it is the thumb zone, and it is Slack's pattern |
| D5 | top bar at <= 820 px | one row: back arrow (levels 2 and 3), tenant name, search, avatar. Language, theme and notifications move into the avatar sheet. | four 44 px targets fit 360 px |
| D6 | dropped on phones | the drag dividers, dragging to reorder the rail (still in Settings -> Behaviour), the keyboard-hint lines, the version hover card | there is no mouse or keyboard to use them |
| D7 | the notch and home bar | `viewport-fit=cover`, plus `env(safe-area-inset-*)` padding on the top bar, the sheets and the composer | AGY-3501 |
| D8 | iOS zoom on focus | text inputs are 16 px at <= 820 px | AGY-3501 |
| D9 | page zoom (added 2026-10-22, SPL-2829) | **off**: the viewport meta carries `maximum-scale=1, user-scalable=no` (Android Chrome honours it) and `html` takes `touch-action: manipulation` at <= 820 px (no double-tap zoom); a zoom forced anyway (Chrome's "force enable zoom") lifts the docked composer onto the visual viewport (`keyboardInset` counts every px under it while `visualViewport.scale > 1`), and the grip snaps by the visual viewport | owner, HUM-10 t1 d8ede89a (msg b4ff9ea6): the omnibox "snaps too low ... It might be related somehow to Android zooming ... If it is possible to disable this Android zooming, that would be okay, because we have the Appearance and font setting". Cause: zoomed x~1.07 the screen ends ~50 px above the layout viewport's bottom, under the 60 px keyboard floor, so the fixed dock sat under the nav bar. Test: `tests/e2e/omnibox-phone-zoom.test.mjs` (412x915, and a 34 px bottom safe-area inset) |
| D10 | the thread arrow while a message is edited (added 2026-11-11, SPL-5315) | **hidden**: the phone thread's round jump arrow (`thread-jump`, `useLiveFeedThreadEnds`) is not shown while any card of that feed has its editor open, and comes back when the edit ends by Save or Cancel. Each `MessageCard` reports its open editor to the `LiveFeed` it sits in (`composables/useFeedEditing.ts`); a desktop has no arrow, so nothing changes there | owner, HUM-10 t1 ce99fef5 (msg 49cd3875): the button "is obsolete in editing mode of a message because it gets in the way of the save button". Test: `tests/e2e/thread-jump-edit.test.mjs` (390 px: shown, hidden while editing, back after Cancel and after Save) |
| D11 | the words under the rail icons (added 2026-11-13, SPL-5429) | **every rail control names itself**: the docs link (SPL-5336), Help and the workspace gear carry their word under the icon, on the phone strip in the tab label style and on the desktop rail in the "Show labels" style; Help reads `help.title`, the gear the short key `sidebar.settings` ("Settings", in all 19 locales; `tenant_settings.title` stays the page title). The three are `sidebar-rail__named` in `ChannelSidebar.vue` and stay squares of one size on the desktop rail; the operator button stays an icon | owner, HUM-10 t1 6407fdbe (msgs 958f78cd, f6230e89, 7b053f63): "There should be a label \"Settings\" below the icon", "this label should be translated into all of the languages", "the same for the internal help, so it should be just called help". Test: `tests/e2e/rail-help-settings-label.test.mjs` (390 and 1440 px, every locale) |
| D12 | the depth of the title bars (added 2026-12-31, SPL-10280) | **one light depth for every title in the accent's colours, on phones and computers**: a light upper edge, a dark lower edge and a soft shadow, from one rule in `main.css` (`.topic-head__bar`, `.topic-heading__title` outside a bar, `.cal-tabs__range--day`); a new title of this kind takes it from there, never a copy. Under the mouse the shadow is a little stronger (not on a touch screen); pressed, the bar goes in, only where a click does something: not for the name of a channel or a conversation, the calendar's day over its month list, a computer's calendar day, a collapsed issue's title or the operator pane's. The round Back and X on a bar have the same look with their own hover and pressed state. Shadows only: no size, place or fill changes, so the text's contrast is what it was; with "reduce motion" nothing moves. Its parts are the `--title-*` shadows of `variables.css`; the tab of an open issue that is not chosen takes them without the dark lower edge, on the fill of its panel (SPL-10413) | owner, HUM-10 t1 ca30bb92 (msg 2857f27c): "We need a slight 3D effect on the title stripe, or all of the elements which have this title stripe, on mobile and on the desktop. It has to be a really subtle effect, and also there has to be a slight effect on hover and on click."; (msg c90c63b9): "Also, add a small 3D effect on the actual button for going back on those title stripes on each one of the different sections." Test: `tests/e2e/title-bar-depth.test.mjs` (360 and 1440 px) |

## 6. Functional requirements

- **FR-001** At <= 820 px exactly one of sidebar, main and topic/issue detail is visible (width = viewport), per N1.
- **FR-002** Level 1 shows every channel, DM, topic and issue-epic name; rows are >= 44 px tall.
- **FR-003** Every level-2 and level-3 screen has a back arrow (>= 44 px) at the start of its header.
- **FR-004** Back (arrow, swipe, browser) goes exactly one level up; a deep link to level 3 goes back to its level 2.
- **FR-005** Every interactive control on a level has a hit area of at least 44 x 44 px (the icon may be smaller).
  Inline links inside message text are exempt.
- **FR-006** No control appears only on hover: anything hover-revealed on desktop is always visible, or reachable
  through the long-press sheet.
- **FR-007** A composer is pinned at the bottom of every chat level (channel, DM, #lobby, topic) with attach, emoji
  and send; it stays above the software keyboard; the @ mention list opens upward.
- **FR-008** Issues at <= 820 px: level 2 is a one-column card list (key, title, status, priority, assignee); the
  sort and filter controls live in one sheet; level 3 is the full-screen issue with its subtasks.
- **FR-009** Settings, dialogs and the other pages fit 360 px: dialogs are full-screen sheets, the settings tabs are
  a level-2 list, and label/value grids stack at <= 480 px.
- **FR-010** No horizontal page scroll at any width from 360 to 820 px, on any route.
- **FR-011** Every most-used desktop function has a mobile path (the table in `analysis.md` §5): choose a section,
  open a channel or DM, read, send, attach, react, the message menu, open a topic, reply, search, the issues
  list/open/edit, a new issue, settings, switch tenant, sign out.
- **FR-012** Above 820 px the layout, the dividers and the keyboard shortcuts are unchanged (S2).
- **FR-013** (SPL-10430) A left swipe on a reply in the topic view, or on any comment of an open issue, hides it for
  this member in this browser, and a thicker line stands in its place; a tap on the line shows it again. In an issue
  the swipe never archives. The marks are a list per member in localStorage (`src/utils/hidden-cards.mjs`, at most 1000
  each), they survive a sign-out, and nothing goes to the hub. When the topic or the issue is archived its marks go,
  once Undo is over (`src/utils/hidden-cards-sweep.ts`): from what the app loads anyway, with no request of its own.
  A link straight to a hidden reply shows it again.

## 7. Acceptance

- **A1** The lead's audit (`csi-spl-wui/tests/e2e/mobile-audit-live.proof.mjs`) on prd e2e and dev t1 at
  360x780, 390x844, 430x932, 768x1024 and 820x1180 reads, on every route: one panel visible, no x-scroll,
  0 hover-only controls, and no control under 44 px except those FR-005 exempts.
- **A2** Walking N2 and back (level 1 -> channel -> topic -> Back -> Back) lands on level 1 with browser Back and
  with the arrow, at 390 and 820.
- **A3** The 1440 px screenshots of `/lobby`, `/issues` and `/settings` before and after are identical (FR-012).
- **A4** Every lane: `pnpm run typecheck`, the unit tests, the mock browser e2e, the 160 KB first-paint budget and
  `do_check_dist_hygiene` green; live on dev AND prd (build.json carries the sha); 390 and 820 px screenshots
  posted in the topic.

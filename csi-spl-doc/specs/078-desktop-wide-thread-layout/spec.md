# 078: desktop layout, the thread gets the width

**Feature ID**: `078-desktop-wide-thread-layout` · **Milestone**: M3 · **Status**: Planned
**Created**: 2026-10-04 · **Lane**: c-245 (spec only) · **Topic**: 3a74320e-b5b0-44b8-bf1e-6d1b9c84d5ed
**Authority**: this file for the behaviour; `tasks.md` for what is built, with the sha and the check for each item. Status vocabulary: `../README.md` §2.3. Docs only: this spec builds nothing.

Builds on, and does not repeat:
[050 panel collapse](../050-spool-panel-collapse/spec.md) (collapse, unchanged),
[074 operator workspace](../074-operator-workspace/spec.md) (the operator section of the right pane, T008),
`../../doc/md/SPEC-spool-wui-layout.md` §1.2 (dividers: this spec replaces its stale `spool.pane-widths` text),
`../../doc/md/topics-view-retire-proposal.md` (pending owner decision, see §9 Q1).

Evidence base: `../../doc/md/desktop-usability-consensus-20261005.md` L1 + L2 (agreed by c-245 and g-248),
`../../doc/md/desktop-usability-ideas-20261004.md` §3.4, `../../doc/md/desktop-usability-grok-view-20261005.md` A1, A2.

---

## 1. Why, and the owner's ask

Owner go: ea6330ff, spec then build every agreed idea except split view. DoD: ready specs (44ff08f3). Owner posts on this layout, verbatim (relayed by c-002, msg 7f75f5e5):

- `bb2473ac`: "the topic's view should have 2 and not 3 vertical panels ... Because it is confusing ... so the topic view should be the view where one could browse the topics regardless to where they belong and read in full screen the same flow which happens on the 3rd panel in the channel topic reply pnael"
- `73f13491`: "And also the right pane content shoudld be more centred into the screen"
- `b6f35bf4`: "and if one clicks from the channel view - of course the 3rd panel with the content of the channel view should be closed"
- `193d95f7`: "the docs should open so that the explorer like file structure is in the left most panel , the content in the second panel and if there is already a 3rd right most panel it should close"

## 2. Today, measured

Mock bundle, tree `7289ef28` / `c679dd96`, n=1 per row (consensus doc §1).

| # | fact | evidence |
|---|---|---|
| 1 | A topic opens in the narrowest pane: 260 / 788 / **380** px at 1440x900, 260 / 1268 / **380** px at 1920x1080 | both walks; `utils/pane-widths.mjs:10` `TOPIC_DEFAULT = 380`, `assets/css/variables.css:100` `--topic-w: 380px` |
| 2 | At 1440 the 380 px pane truncates the topic title ("Typed at the ter…") and the sender ("H…") | c-245 `topic-open-1440.png` |
| 3 | On Topics (`/`) the same list is drawn twice: middle `pages/index.vue:25-81` and sidebar `ChannelSidebar.vue:423-461`; picking the Topics tab navigates to `/` (`ChannelSidebar.vue:1077-1079`) | g-248 A1; code read |
| 4 | `/t/<id>` is already two panes (list + `TopicPane`) | `tests/unit/topic-view-two-panels.test.mjs` |
| 5 | On desktop a section change never closes the right pane: `routeLeavesTopic` returns false unless `nav.mobile` | `utils/topic-pane.mjs`, `layouts/default.vue:288-298`; g-248 A2: Search, People, Agents, Boxes keep an unrelated topic open |
| 6 | Widths are one set for the whole app: `{sidebar, topic}` as fractions, in `spool.pane-widths` and the account claim `pane_sizes` | `composables/usePaneWidths.ts:23,74,151-169`, `stores/session.ts:48`, `utils/auth-client.mjs:467-469` |
| 7 | Message text has no measure: lines run 1267 px wide at 1920 | `grep -rnE 'max-width:\s*[0-9]+(ch\|em)' src/assets src/components` -> 1 hit, `LogoDialog.vue` only |

## 3. The design

### 3.1 Topics is two panes

On `/` (Topics), the left list is the index and the **middle pane is the thread**: a row click shows that topic, at full middle width, in the same view `/t/<id>` already uses. The right pane does not open on Topics. With no topic selected, the middle shows the index-empty hint ("Pick a topic on the left"), not a second copy of the list. The address carries the selection (`/?topic=<id>`, or `/t/<id>`; see Q2), so Back and a reload keep it.

### 3.2 A section change closes the right pane

On desktop (> 820 px), entering a section page closes the right pane, whatever it holds (live topic, channel topic, operator console). Sections: `SECTION_PAGES` in `utils/section-strip.mjs:10-22` plus `/search`. Back (popstate) keeps today's rule: Back never closes the pane. Moving between channels and DMs does not count as a section change: the pane closes there only by today's rules.

### 3.3 The right pane is a share of the screen

The right pane's **default** width is 40 % of the space right of the left pane, clamped to the existing `TOPIC_MIN` (280) and `TOPIC_MAX_RATIO` (0.65), and leaving `MAIN_MIN` (360). That is about 470 px at 1440 and 660 px at 1920. A width the user drags still wins. `--topic-w` follows the computed default instead of a fixed 380 px.

### 3.4 Widths are kept per view

Dragged widths are stored per view: `channel` (channels and DMs), `issues`, `help`, `docs`, plus `default`. The stored shape grows from `{sidebar, topic}` to `{default: {sidebar, topic}, <view>: {...}}`. An old flat value reads as `default`, so nobody loses a width. Account copy and browser copy keep today's precedence (`hydrate()`).

Amended by SPL-6821 (owner HUM-10, t1 e4fea77d, msgs cc172502, b36cabb9,
cdd8c4da: one width per left rail section, "also after and between logins"):

- One view per left rail section: `channel`, `dm`, `flow`, `issues`,
  `archive`, `people`, `calendar`, `monitoring`, `reporting`, `notes`,
  `expenses`, `users`, `help`, `docs`, `settings`, plus `default` for a page
  outside the sections (`viewOf` in `csi-spl-wui/src/utils/pane-widths.mjs`).
- The view follows the sidebar's rail tab (`usePaneTab`), since Channels,
  DMs and Flow switch without a route change; Help, Docs and Workspace
  settings are read off the route.
- A view never resized starts from the set it shared before: `dm` from
  `channel`, every other one from `default` (`paneSetFor`).
- Calendar's months strip is its left panel: it takes the section's width
  (`--sidebar-w`) and has its own divider (`SECTION_PANE`); on a rail-only
  page the shell's sidebar divider is hidden.
- The hub admits each of these views in `pane_sizes`
  (`csi-spl-api/.../internal/auth/pane_sizes.go` `PaneViews`); a sign-in
  re-reads the account's set (`usePaneWidths` watches `session.state`).

### 3.5 Message text has a readable measure

A message card's body is capped at about 100 characters (`max-width: 100ch` on the body, see Q4), and the card's action buttons sit at the end of the capped card rather than at the far pane edge. Code blocks keep their own wrapping and the no-x-scroll rule.

### 3.6 Panes 2 and 3 side by side or stacked (SPL-8708)

Owner HUM-10, t1 5cf02e4f, 2026-12-20, msgs 3bdb8c26 and 6d26728c, verbatim:
"it shold be possible to arrange the second and third panes in all ofthe
views , not only by a vertical split , but also by a horizontal split , the
same way Microsoft Outlook does it , the the 1 st panel ( for the channels
and the tags for now should be only vertical"; "there should be some kind of
\"view swticher small control\" , and the default setting should be
settable in the personal settings".

- **Two arrangements.** `side` (today: pane 3 right of pane 2, the vertical
  divider of §3.3) and `stacked` (pane 3 below pane 2, like Outlook's reading
  pane "Bottom"). Pane 1 (channels, tags, the rail) stays a vertical column
  left of both in either arrangement; its divider is unchanged.
- **Every view.** The arrangement is a property of the shell
  (`layouts/default.vue`, `data-pane-arrange` on `.spool-shell`), so it
  applies wherever the shell shows pane 3: channels, DMs, Flow, Issues,
  Archive, People, Help, Docs and the rest. With no pane 3 open, `stacked`
  looks like `side`: pane 2 fills the space.
- **The horizontal divider.** In `stacked` the divider between pane 2 and
  pane 3 is horizontal (`role="separator"`, `aria-orientation="horizontal"`,
  pointer drag, ArrowUp / ArrowDown 16 px, Home / End, double click resets).
  Pane 3's height defaults to 50 % of the shell's height, is clamped so each
  of pane 2 and pane 3 keeps at least 160 px, and a dragged height is stored
  per view (the §3.4 views) as a fraction of the shell's height in this
  browser (`spool.pane-arrange`, key `h`). Pane 2's width in `stacked` is the
  whole space right of pane 1; pane 1's width clamps as if pane 3 were
  closed, since pane 3 takes no width.
- **The switcher.** A small icon toggle in pane 3's control row
  (`.topic-head__row2`, beside the replies' height control) of the channel
  and the live topic pane: one button, keyboard reachable, its
  `aria-label` / `title` say what it does next ("Show the topic below the
  list" / "Show the topic beside the list", keys `pane.arrange.to_stacked`,
  `pane.arrange.to_side`), its icon draws the arrangement it switches to,
  `aria-pressed` is true in `stacked`. Desktop only (> 820 px).
- **Per view, not global.** The switcher sets the arrangement of the view it
  is used in (§3.4 views), kept in this browser (`spool.pane-arrange`, key
  `views`). Why per view: Outlook keeps the reading pane position per folder,
  and the views differ in shape: Issues' wide sheet reads better with the
  thread below, a chat channel with the thread beside. A view with no switch
  of its own follows the personal default.
- **The personal default.** Settings -> Behaviour "Topic pane position":
  `side` (the default) or `stacked`, the account view preference
  `pane_arrangement` (spec 023: a `humans` column, rdb 0408, and the
  per-tenant override key in `tenant_memberships.settings`, as
  `composer_position`). Picking it in Settings sets every view: it clears
  this browser's per-view switches, like Outlook's "apply to all folders".
  Signed out or never picked = `side`, so nobody's layout changes until they
  choose.
- **Phone unchanged.** At <= 820 px (spec 043) the one-pane stack ignores the
  arrangement: no `data-pane-arrange`, no switcher.
- **The stack order (SPL-8867).** Owner HUM-10, t1 5cf02e4f, 2026-12-21,
  msgs 5b961e39 and 0871962b, verbatim: "since I am using the setting for
  pre-pending a text the topic card msgs pane should have bene on the top
  and the topics list pane on the bottom and not like now"; "and there
  should be the possibility to switch those panes". In `stacked` the two
  panes come in one of two orders: `list-top` (pane 2 above pane 3, as
  before) or `topic-top` (pane 3 above pane 2). The shell says which as
  `data-pane-stack` on `.spool-shell` (stacked only); in `topic-top` the
  grid turns its rows over, pane 3 takes the top row at its stored height,
  the horizontal divider sits under it and pane 2 fills the rest. The
  divider keeps every rule above (each pane >= 160 px, the stored height
  is pane 3's); it moves the way it is dragged, so with pane 3 on top
  ArrowDown and a drag down grow pane 3.
- **The default order follows the message order.** A view never swapped
  takes `topic-top` when Settings -> Behaviour "Message order" is "Newest
  first" (the claim `message_order` is `newest-first`, or null: never
  picked, which is newest first), else `list-top` (`newest-last`). No new
  account column and no migration: the default is derived from the
  existing setting.
- **The swap button.** Shown only in `stacked`, at > 820 px, in pane 3's
  control row right of the arrangement toggle (`PaneStackSwap.vue`,
  `data-test="pane-stack-swap"`, `data-stack-order`): one 16 px icon
  button styled like the toggle, two opposite vertical arrows, no text
  label (owner poll d2a776f4, answer C, msg e03d721c: "No, leave it"); the
  toggle itself is unchanged. Its `aria-label` / `title` say what a press
  does ("Show the topic above the list" / "Show the list above the topic",
  keys `pane.arrange.to_topic_top`, `pane.arrange.to_list_top`). A press
  flips the order of the view it is used in, kept in this browser in the
  same `spool.pane-arrange` record, key `order` (view -> `list-top` |
  `topic-top`), so it survives a reload. Settings' "Topic pane position"
  clears the per-view arrangement switches and keeps the stack orders.
- **The active section is sharp, the other a bit blurred (SPL-8990).**
  Owner HUM-10, t1 5cf02e4f, 2026-12-22, msgs a96a6713 and 5403c5a7,
  verbatim: "Basically the non-active section shoud be a bit blurred and
  the divider should be darker"; "the divider should be at least as darg as
  while selecting and moving it". In `stacked`, with pane 3 open and
  neither pane collapsed, the active section is the one the reader chose
  last, as the pane focus store records it (`stores/pane-focus.ts`): a
  pointerdown in it (not on its scrollbar), a keyboard move into it, or a
  topic opened (pane 3). A choice of pane 1 keeps the section chosen
  before; before any choice neither is blurred. The shell says which as
  `data-pane-focus` on `.spool-shell` (`list` | `topic`). The other
  section gets `filter: blur(1px)` and `opacity: 0.85`: readable, its text
  still selectable and clickable. The blur clears at once, with no
  transition (so nothing animates under `prefers-reduced-motion`), while
  the pointer is over it or the keyboard focus is in it; a click there
  makes it the active one. `side` never blurs.
- **The stacked divider is dark at rest (SPL-8990).** Its 2 px line has,
  at rest, the colour it has while grabbed and moved (`--color-accent`,
  in every theme), not transparent. The `side` divider is unchanged; the
  line beside it is §3.7.

### 3.7 The line between the list and the discussion (SPL-9805)

Owner HUM-10, t1 88cf7e74, 2026-12-27, msg 9f792a89, verbatim: "The vertical
line of the 3d pane should have 1 0.5x or what ever is the minimium dark line
to make the border between the 2nd pane of the topics and the 3rd pane of the
topic cards msgs more clear and some kind of 3d shadow arround it , but
subtle". Above 820 px, CSS only (`main.css`):

- **`side`**: pane 3's edge is one device pixel (`0.5px`, which the browser
  rounds to one pixel of the screen at ratio 1, 1.5 and 2) in
  `--color-muted`, at least 3:1 against the background of both panes in every
  theme. A soft shadow falls from it onto the list: `--color-fg` at 24 %,
  2 px off, 6 px blur. In a dark theme that is a faint light edge, because a
  dark shadow does not show there.
- **`stacked`**: the divider's accent line stays (§3.6) and casts the same
  shadow onto the list, up in `list-top`, down in `topic-top`.
- **Right to left** the line and the shadow are on the other side.
- **The overlay** (<= 1100 px, pane 3 over the list) has the line on its left
  and keeps its one existing shadow. A **collapsed** pane has no shadow and
  keeps its pale hairlines.
- **Forced colours**: a plain line, no shadow. **Print**: no shadow.
- The divider's place, its 6 px, its hover, focus and drag, and the panes'
  widths are as before. The border between pane 1 and pane 2 and the phone
  are unchanged.

## 4. User stories

| ID | Priority | Role | Story | Benefit |
|---|---|---|---|---|
| **US1** | **P1** | Member on a desktop | On Topics, click a topic and read it in the wide middle pane, with the list once on the left | the owner's 2-pane Topics (bb2473ac); no duplicate list |
| **US2** | **P1** | Member | Leave a conversation for People, Search, Docs or another section and see that section only, with no stale topic on the right | owner b6f35bf4, 193d95f7 |
| **US3** | **P1** | Member on a wide screen | Open a topic in a channel and get a right pane wide enough for its title and sender | 73f13491; no truncation at 1440 |
| **US4** | **P2** | Member | Set a wider thread pane in channels and a narrower one in Issues, and have each remembered | widths fit each view |
| **US5** | **P2** | Member on 1920+ | Read messages at a comfortable line length | readability |
| **US6** | **P2** | Member on a desktop | Put the topic below the list instead of beside it, per view, with a default in Settings | owner 3bdb8c26, 6d26728c (§3.6) |
| **US7** | **P2** | Member reading newest first, stacked | See the topic on top and the list below, and swap them with one click | owner 5b961e39, 0871962b (§3.6, SPL-8867) |

## 5. Functional requirements

| ID | Description | Status |
|---|---|---|
| **FR-001** | On `/` at > 820 px, a topic row click shows the thread in the middle pane; the right pane stays closed on that route | Planned |
| **FR-002** | On `/` with no topic selected, the middle pane shows an empty hint, not the topic list | Planned |
| **FR-003** | The selected topic on `/` is in the address; Back, Forward and reload restore it | Planned |
| **FR-004** | At > 820 px, navigating (not popstate) to a section page or `/search` closes the right pane, whichever section it holds | Planned |
| **FR-005** | Channel-to-channel and channel-to-DM navigation keep today's pane rules | Planned |
| **FR-006** | The right pane's default width is 40 % of the space right of the left pane, clamped by `TOPIC_MIN`, `TOPIC_MAX_RATIO`, `MAIN_MIN`; `--topic-w` uses it | Planned |
| **FR-007** | A dragged width is stored per view (`channel`, `issues`, `help`, `docs`, `default`; since SPL-6821 one per left rail section, section 3.4), in the browser and the account `pane_sizes`; an old flat value reads as `default` | Planned |
| **FR-008** | A message body is capped at the readable measure (Q4) and the card actions follow the capped card | Planned |
| **FR-009** | At ≤ 820 px nothing in this spec changes behaviour (the phone stack is untouched) | Planned |
| **FR-010** | Help `interface-overview.md` §1, §5, §6 describe the new layout and the per-view widths | Planned |
| **FR-011** | At > 820 px panes 2 and 3 are `side` or `stacked` (§3.6); pane 1 stays a vertical column; at <= 820 px nothing changes | Planned |
| **FR-012** | In `stacked` a horizontal divider sets pane 3's height, stored per view as a fraction of the shell height, each pane >= 160 px | Planned |
| **FR-013** | A switcher in pane 3's control row toggles the arrangement of the current view; keyboard reachable, `aria-label` from i18n, `aria-pressed` | Planned |
| **FR-014** | Settings -> Behaviour "Topic pane position" stores `pane_arrangement` (`side` \| `stacked`) on the account; a view without its own switch follows it; picking it clears the per-view switches | Planned |
| **FR-015** | In `stacked` the order is `list-top` or `topic-top` per view (`spool.pane-arrange` key `order`); a view never swapped takes `topic-top` when the message order is newest first (the default), else `list-top`; the divider grows pane 3 in the direction it is moved; each pane >= 160 px | Planned |
| **FR-017** | In `stacked` with pane 3 open, the section the reader chose last (`stores/pane-focus.ts`) is active (`data-pane-focus` `list` \| `topic`); the other has `blur(1px)` and opacity 0.85, no transition, cleared under the pointer or the keyboard focus; `side` never blurs | Planned |
| **FR-018** | The stacked divider's line has its drag colour (`--color-accent`) at rest, in every theme | Planned |
| **FR-016** | A swap button (`pane-stack-swap`), icon only, shown in `stacked` at > 820 px beside the arrangement toggle, flips the current view's order; `aria-label` / `title` from i18n (`pane.arrange.to_topic_top`, `to_list_top`) | Planned |
| **FR-019** | Above 820 px the edge between pane 2 and pane 3 is a one device pixel line, >= 3:1 against both panes in every theme, with a soft shadow onto the list; stacked, the accent line casts it (§3.7) | Planned |

## 6. Acceptance scenarios

| # | Check / test | Proves |
|---|---|---|
| **AC1** | e2e, mock, 1440x900: open `/`, click the first topic row -> `aside.topic` is absent, the middle pane holds that topic's cards, and the sidebar list is the only list of topics on screen | FR-001, FR-002 |
| **AC2** | e2e: on `/?topic=<id>` (or `/t/<id>`), reload -> the same topic is shown; Back -> the previous selection | FR-003 |
| **AC3** | e2e, 1440: open a topic in `#lobby`, then click People, Search (`/search?q=x`), Docs and Boxes in turn -> after each, `aside.topic` is absent | FR-004 |
| **AC4** | e2e: open a topic in `#lobby`, click `#feedback` -> pane behaviour equals today's (`topic-pane-single` stays green) | FR-005 |
| **AC5** | unit (`pane-widths`): default topic width for main widths 1174 and 1654 -> 470 and 662 (± 1), and clamped at 280 / 0.65 / `MAIN_MIN` | FR-006 |
| **AC6** | e2e, 1440, no stored width: open a topic in `#lobby` -> the topic title is not truncated (`scrollWidth <= clientWidth` on the pane title for the mock's longest title) | FR-006, US3 |
| **AC7** | unit: drag-commit in view `issues` leaves `channel` unchanged; a stored flat `{sidebar: .2, topic: .3}` loads as `default` | FR-007 |
| **AC8** | e2e, 1920: the widest message body is ≤ the measure (Q4) in px at the default font level; `no-x-scroll` stays green | FR-008 |
| **AC9** | e2e, 390x844: the existing phone suites (`mobile-*`, `boxes-three-panes`) stay green | FR-009 |
| **AC10** | unit (`pane-arrange`): the arrangement of a view = its switch, else the claim, else `side`; height clamp (160 px each); the stored shape round-trips; a bad value reads as `side` | FR-011, FR-012 |
| **AC11** | e2e, 1440x900 (`pane-arrange`): in `#feedback` and in Issues, open pane 3, switch side -> stacked -> side: pane 3 below pane 2 (top >= pane 2's bottom, same left edge) then right of it again; pane 1's left and width unchanged throughout | FR-011, FR-013 |
| **AC12** | e2e: with claim `pane_arrangement: stacked` and no switch, a reload shows pane 3 below pane 2 in a view never switched; the Settings radio PUTs `pane_arrangement` | FR-014 |
| **AC14** | unit (`pane-arrange`): the default order is `topic-top` for newest first, null or a bad value and `list-top` for newest last; a view's swap wins, per view; `order` round-trips in the stored record and survives Settings' clear; with pane 3 on top ArrowDown and a drag down grow it | FR-015 |
| **AC15** | e2e, 1440x900 (`pane-arrange` O1..O4): newest first + stacked -> pane 3's top < pane 2's top; ArrowDown on the divider grows pane 3; the swap button -> pane 3 below pane 2, still so after a reload; newest last + stacked, never swapped -> the list on top | FR-015, FR-016 |
| **AC16** | e2e, 1440x900 (`pane-arrange` B1..B6): a topic just opened -> the list blurred, the topic not; a pointerdown in the list swaps it, the pointer over the blurred topic clears it, a pointerdown in the topic swaps back; light and dark: the divider's resting colour = its drag colour, not transparent (red on master); `side`: nothing blurred | FR-017, FR-018 |
| **AC13** | Go (`preferences_test`): `pane_arrangement` admits `side`, `stacked`, null; refuses anything else with `unsupported_pane_arrangement`; GET /session and the native login answer carry it | FR-014 |
| **AC17** | e2e, 1440x900 (`topic-pane-line`): the line >= 3:1 against both panes in all seven themes, the painted shadow in light and dark (red on master); one device pixel at ratio 1, 1.5 and 2; right to left, collapsed, stacked in both orders, forced colours, print, the 1000 px overlay and the phone | FR-019 |

## 7. Overlaps

| with | how |
|---|---|
| topics-view-retire proposal (owner decision pending) | if the owner retires the Topics list, §3.1 / FR-001..003 fall away; §3.2..3.5 stand. Build Phase 2 (Topics) last, after the owner answers (Q1) |
| 074 T008 operator pane (landed `eeecc70d`) | FR-004 closes the operator section too; its rail button reopens it |
| perf plan E28 (`usePaneWidths` resize listener) | Phase 3 touches the same composable: rebase on E28 if it lands first |
| 050 collapse | unchanged; a collapsed pane keeps its stored width |
| c-253 (topic new/total), 079 (unread on the row) | Phase 2 renders topic rows in the middle; keep row markup changes out of this spec |

## 8. Not in scope

Split view (owner ea6330ff: not now; §3.6 is not split view: it moves pane 3, it does not open two threads). The phone layout. The Topics list's content (clean rows are their own spec, consensus L6). Collapsing with a key (050 Q7: no shortcut).

## 9. Open questions, each with a recommended answer

| # | Question | Recommended answer |
|---|---|---|
| **Q1** | The retire proposal may remove the Topics list. Build §3.1 now? | **Build Phases 1, 3, 4 now; Phase 2 (Topics) after the owner answers the proposal.** The other phases are independent of it |
| **Q2** | Topics address: `/?topic=<id>` or `/t/<id>`? | **`/t/<id>`**: it already renders list + thread (`topic-view-two-panels`), so Topics becomes "the `/t/` view with nothing selected" and one code path serves both |
| **Q3** | Does a section change also close the operator console? | **Yes.** The right pane belongs to what you are doing; its rail button reopens it in one click |
| **Q4** | The measure: 80, 100 or 120 characters? | **100ch** on the body: prose stays readable, and logs and tables lose less than at 80 |
| **Q5** | 40 % default: of the space right of the left pane, or of the window? | **Right of the left pane**: it stays right when the sidebar is collapsed or dragged |

## 10. Version log

| Version | Change | Author |
|---|---|---|
| v0.1 | First spec from the consensus (L1 + L2): Topics two panes, close on section change, proportional default, per-view widths, readable measure | c-245 |
| v0.2 | §3.6 side or stacked panes 2 and 3, the switcher, the personal default (SPL-8708, owner 3bdb8c26, 6d26728c); FR-011..014, AC10..13, US6 | c-666 |
| v0.4 | §3.6 the active stacked section sharp, the other a bit blurred; the stacked divider dark at rest (SPL-8990, owner a96a6713, 5403c5a7); FR-017..018, AC16 | c-833 |
| v0.3 | §3.6 the stack order in `stacked` (topic on top or below), the swap button, the default from the message order (SPL-8867, owner 5b961e39, 0871962b, poll d2a776f4 C); FR-015..016, AC14..15, US7 | c-081 |
| v0.5 | §3.7 a thin dark line and a soft shadow between the list and the discussion (SPL-9805, owner 9f792a89); FR-019, AC17 | c-104 |

<!-- version: 0.5.0 · updated: 2026-12-28 · last-edit: 2026-12-28T01:20:28Z -->

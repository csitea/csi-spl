# Feature Specification: Issues, the Way Linear Keeps Them

**Feature ID**: `039-spool-issues` · **Milestone**: M3 · **Status**: Implemented (MVP; "Next" list open)
**Created**: 2026-09-26 · **Lane**: issues (CLE-34993 lead, GRK-3519 web UI)
**Authority**: this file for the behaviour and its rules;
`contracts/issues-v1.md` for the wire; `tasks.md` for what is built, with the
sha and the check for each item. Status vocabulary: `../README.md` §2.3.

Builds on `003` (the hub, the view door, the browser socket), `005` (the
3-pane WUI), `025` (tenant roles), `033` (message levels), rdb 0021
(fail-closed RLS) and 0028 (the read door).

## The owner's request, verbatim (2026-09-26, prd #spool-hub-devel, topic 9c19bfe9)

> after the event log we must create the issues section in the left most bar ,
> the issues those must be shown the way Linear shows the issues , keeping
> still this 3 vertical lines structurre though , but with the attributes and
> behavious on how linear does that

Refined the same morning (binding where it differs from the first request):

> each issue must have prio , deadline , level , titgle , description ( which
> will be shown only on the right side always ), the deadline must be a
> calendar control , which has also time , one opened in the right side , one
> shoud be able to sor t the issues by prio , level , filter them by each
> attribute , once the agents start working on somehting instead of writing a
> "task" type of msg , they should formulate the issues and start working on
> them ... aka discussions where things are communicated should go into the
> discussions toipics and msgs , but concrete work , which has been specsed and
> advancedments of it must go to the issues section . The issues section should
> be third actually after the channels and not after the event log . Whenever
> something is not clear how it should wor on the issues - it should work as in
> the Linear SAAS , becuase it is he best

**Rule of interpretation (owner):** when this spec is silent, behave like Linear.

## Layout (SPL-1027: 2 panes and a modal on desktop / tablet)

- **Rail**: an `Issues` tab, the THIRD tab, directly after Channels.
- **Middle pane**: the issue sheet (a table: column names, a filter row, one
  issue per row). A row shows the key, the title, the status, the priority,
  the level, the assignee, the labels, the deadline, when it was updated and
  a delete action. It never shows the description. Every cell but the key and
  Updated is edited in place (FR-010).
- **No right pane** (owner 2026-09-28, prd t1 topic 89485c7a: "the
  right-most panel could be removed"). Above 820 px an opened issue is a
  MODAL dialog (FR-011): title and description (markdown) edited in place,
  every attribute as a picker, the deadline as a calendar control with time,
  the subtasks, then the issue's discussion with its composer.
- **Phones (<= 820 px, SPL-992)**: unchanged. The sheet is a card list (level
  2) and an opened issue is the full-screen level 3, which is what a modal is
  on a phone.
- **The link to an issue's discussion (SPL-9232, SPL-9416)**, owner HUM-10 (t1
  4e487bde, msg 6ebf7869): "change the link to the discussions to be an
  descirptive icon for this list". On a list row and a phone card
  (`IssueTopicLink.vue`, variants `inline` and `card`) it is the two speech
  bubbles alone, at least 24 px on a row and 44 px on a card; its words are the
  tooltip and the accessible name. It stays a real link, and a click on it never
  opens the issue. A card keeps that corner free: its tags wrap before the link
  and its title ends above it, in both writing directions. The open issue shows
  the same icon alone (SPL-9792, msg ff4935b2: "It should be set also here."):
  first of the buttons in a computer's header, 32 px (variant `tool`); on a
  phone 44 px, in the row under the bar (variant `line`). It is not in the
  phone's bar: Back, a key of 4 digits (63 px) and six 44 px buttons need
  371 px; the bar has 336 px on a 360 px phone and 366 px on a 390 px one. An
  archived issue has the icon, a new one not yet saved has none. Test:
  `tests/e2e/issues-channel.test.mjs` (P2c, P2d, P2e).
- **The opened issue's hierarchy (issues-06, SPL-3072)**: the title is the
  pane's heading (above 820 px 1.25rem; its look: the next bullet), then the
  description, then the property panel (beside them above 820 px, below them
  on a phone). The panel is a grid: one label column width for every row
  (`--issues-meta-k`), 12 px between rows, every value on one edge; the
  created / updated lines sit under it on that value edge. Tests:
  `tests/unit/issue-detail-layout.test.mjs`, and
  `tests/e2e/issue-detail-layout.test.mjs` at 412x915 and 1280x800, light
  and dark.
- **The open issue's title looks like an open discussion's (SPL-9793)**, owner
  HUM-10 (t1 4e487bde, msg a46665ca): "apply the same style for the title of
  the issue, which is for the title of the topics. With the back button as
  well". One home for the look, spec 150 section 3.3: `IssueTitleField.vue`
  and the phone's header use the discussion's own classes
  (`.topic-heading__title`, `.topic-head__bar`, `main.css`).
  - On a phone the header starts with one stripe, 1 mm from each screen edge:
    the round Back button, the thin line, the title. The key and the buttons
    are under it. The title is shown once.
  - Above 820 px the title has the same colours and keeps its 1.25rem; the
    dialog keeps its X and has no Back. The title in the header of a dialog
    with a collapsed description (SPL-9230) has the colours too, on one line.
  - The title is 2 lines at most, then an ellipsis. A tap or a click edits it
    and shows it whole; it is cut again 0.3 s after it is left, so the press
    that leaves it reaches the control it was made on. Leaving or `Enter` saves
    (`Enter` keeps the focus); `Esc` closes the dialog and drops what was
    typed, or leaves the title on a phone, both as before. A title stays one line of text: pasted line breaks become spaces.
  - On a phone it stays at the top while the issue scrolls, as a discussion's
    does (SPL-9841, owner HUM-10, t1 88cf7e74, msg 0eb1eee2): a scroll down
    takes away the logo bar, the section strip and the row with the key and the
    buttons, a scroll up brings them back.
  - Test: `tests/e2e/open-issue-title.test.mjs`, which compares the computed
    look with a discussion's in every theme and scrolls it on a phone.
- **The dialog's parts collapse (SPL-9230)**, owner HUM-10 (csitea CSI-193,
  msg 7dfc72d0): "make the descrption collapsable and the right pane fo the
  form and the buttons also , and wehn it collapses the discussion should get
  the full width and height of the modal dialog". Above 820 px the dialog's
  header holds one spec 050 triangle per part (`IssueFoldToggle.vue`,
  `useIssueFolds.ts`): the description (with the title field and the
  subtasks; the header then shows the title), the fields, the buttons. With
  the first two collapsed the discussion is the dialog's whole body and its
  only scroller, the comment box in view. The state is kept in this browser
  (`spool.issue-dialog-collapsed`), all open by default. A part is hidden,
  not removed, so an edit stays; a part with a refused value does not
  collapse, a description save that fails opens it again, and any other error
  shows above the discussion. A new issue has no control, and a phone has
  none in its top bar (its rows: SPL-9794). Test:
  `tests/e2e/issue-dialog-collapse.test.mjs`.
- **A phone folds the description and the fields (SPL-9794)**, owner HUM-10
  (t1 4e487bde, msg 136a81ae): "on mobile, the description collapsible the
  same way it is on the desktop ... place the controls for collapsing in a
  different place, in a way which is the best practice for this type of UI on
  mobile. Have the same collapsible buttons for the attributes". At 820 px
  and below an open issue has two heading rows, **Description** (where its
  label stood) and **Properties** (over the fields): each row is the button
  (`IssueFoldRow.vue`), 44 px high, the name at its start, the triangle at
  its end (up while open, down while folded), `aria-expanded` and
  `aria-controls`. A tap folds the part to its row, a second tap opens it;
  nothing is added to the top bar. The title never folds on a phone, only
  the description under it, and the subtasks stay. SPL-9230's rules hold: a
  part is hidden, not removed (an edit stays), a part with a refused value
  stays open with its field focused, a description save that fails opens it
  again. The phone's choice is kept in this browser apart from the
  computer's (`spool.issue-phone-collapsed`; on a computer `desc` also folds
  the title and the subtasks, so one stored value would mean two layouts);
  both open at first, and a screen turned past 820 px shows that width's own
  choice. A new issue has no row. Test: `tests/e2e/issue-phone-folds.test.mjs`
  at 390 and 360 px, right to left included; `tests/unit/issue-folds.test.mjs`.
- **The dialog's Attachments section (SPL-9233)**, owner HUM-10 (t1 c7702f57,
  msg 6a2e8d6c): "we need to add a collapsable section for new section for
  issues the attachments". Between the subtasks and the discussion
  (`IssueAttachments.vue`): the count in the heading, an attach button and
  SPL-9230's control and stored state (part `files`; open by default,
  collapsed at first on a phone; away while the discussion fills the dialog).
  It lists every file the description names or a comment carries, once
  (by content), newest first, with who and when; a comment's file links to the
  comment. The button takes the description's upload path: the file rides on a
  note in the discussion, and the description's text is not changed. The X is
  there for the author of a comment that carries the file, as on the comment.
  The dialog reads 50 comments; when there are more, the same topic read goes
  on to its end (200 rows a read, `useIssueComments.ts`), and until then, or when
  it fails, the section says so and shows no count and no list. A comment
  deleted or edited during that read is deleted or edited in the list too. The
  section is one instance per issue: its notice, error and disabled button do
  not follow to the next issue opened, and an upload that ends after the switch
  leaves the open issue's comments alone. Tests:
  `tests/e2e/issue-attachments.test.mjs`, `tests/unit/issue-files-read.test.mjs`,
  `tests/unit/issue-attach-switch.test.mjs`.
- **Attaching on a phone (SPL-9505)**, owner HUM-10 (t1 3217abc3, msgs
  8a59abde, f049e90e): "Attaching files on mobile does not work", "for issues"
  only. An open issue has four paperclips on a phone, and a file from each is on
  the issue and seen: the dock's goes up with the dock's comment, with or
  without text; the comment box takes the focus after a pick, so its own rule
  (Enter, or a tap elsewhere) sends the file; the description's link is saved
  also when the file or its upload comes after the editor was left; the
  collapsed Attachments section opens when its own button stored a file (the
  stored choice stays). Tests: `tests/e2e/issue-attach-phone.test.mjs`,
  `tests/unit/issue-dock-files.test.mjs`, `tests/unit/issue-folds.test.mjs`.
- **Create stays put on a phone (SPL-9548)**: the new-issue form's Discussions
  block loads after the form, so it is the last thing in it, below **Create**
  and the properties, and pushes nothing down when it arrives. When its script
  does not load, the form goes on without it: the page does not reload, and the
  issue is created with the workspace's default discussion. Test:
  `tests/e2e/issue-create-steady-phone.test.mjs`.
- **One object per opened issue (SPL-9244, part 1a)**: the comments, their files,
  their read, the live subscription and the places an Undo puts a comment back
  to belong to one object (`openIssueWindow` in `useIssueComments.ts`). It is
  made when an issue opens and thrown away when another one opens, the dialog
  closes, **New issue** starts or the page is left (one watch, `useOpenIssue`).
  So a late answer or an Undo never reaches another issue, and only the open
  issue is subscribed to. Test: `tests/unit/issue-comments.test.mjs`.
- **A read loses nothing that came live (SPL-9244, part 1b)**: a comment, an
  edit, a delete or a reaction that comes while the comments are being read is
  played again onto the read's older answer. The same issue read again (a
  comment sent, a field saved) keeps its comments on screen until the answer is
  there, and when the read fails. A comment deleted here stays away, with its
  file in **Attachments**, while its Undo is offered, also when the issue is
  closed and opened again. Test: `tests/unit/issue-comment-load.test.mjs`.
- **The newest comments are read (SPL-9244, part 2a)**: the dialog reads the
  newest 200 comments (`GET /v1/issues/{ref}/comments?order=desc`, the hub's
  most rows a read) and holds them oldest first, as before. It read the oldest
  50 and no further page, so an issue with 60 comments never showed its newest
  10. Above 200 only the newest 200 show; there is no paging. Tests:
  `tests/unit/issue-comments.test.mjs`, `tests/e2e/issue-comment-newest.test.mjs`.
- **The order of the comments (SPL-9244, part 2b)**, owner HUM-10 (t1 cf354a6b,
  msg f9e16425): "the flow of the comments should be set to flow according to
  the pre-pending or appending setting in the ui for topics and discussions .
  And there should be control to rerverse the direction of the flow in the
  modal dialog of the issue". The comments follow `message_order` (Settings ->
  Behaviour), a change of it at once; the comment box sits beside the newest
  comment, above the list with the newest at the top and below it with the
  newest at the bottom. An icon in the row of the tabs, 0.5cm
  before the card size controls (`issues-comment-order`, the setting's own
  words as its tooltip; SPL-10413) reverses them. The choice
  is kept in this browser for every issue (`spool.issue-comment-order`), never
  on the account; reversing back drops it, so the setting rules again
  (`useIssueCommentOrder.ts`, `IssueCommentList.vue`). A message of another
  topic shown as a comment (SPL-9441) takes its place by its own time. An
  issue opens at its newest end: the first read of the opened issue's object
  (part 1a) says so, and that "shown once" mark belongs to the object, so an
  issue opened again after **New issue** and **Cancel** opens at its newest end
  again. An issue with no comment opens at its top. The landing stays on the
  newest end while the comments still grow, at most 2 seconds, and ends at the
  reader's first own scroll, touch, wheel, key or press; one made before the
  comments have arrived means no landing, so nobody is pulled back. The
  reader's own new comment comes into view, also out from behind the sticky
  comment box; any other change of the list leaves what is being read where it
  is. A phone is the same. Tests: `tests/e2e/issue-comment-order.test.mjs`,
  `tests/unit/issue-comment-order.test.mjs`, `tests/unit/issue-comments.test.mjs`.

## Attributes (FR-001)

| attribute | values | notes |
|---|---|---|
| key | `<prefix>-<number>`, e.g. `SPL-12` | one team per tenant for now, prefix `SPL`; numbers from a per-tenant counter, never reused |
| title | 1..255 characters | required |
| description | markdown, <= 20000 characters | the issue dialog only (was the right pane) |
| status | 01-eval, 02-todo, 03-wip, 03-diss, 05-blocked, 06-onhold, 07-qas, 09-done (ids `eval todo wip diss blocked onhold qas done`; a hover gives the long name) | the owner's set, 2026-09-26 (rdb 0055, 0061 SPL-966; old names normalize); default eval |
| prio | the number 1..5 | the owner's scale, 2026-09-26 (rdb 0054 + 0055); old 0 became 5. A new issue's prio when its create names none: [lane issue and docs](../../doc/md/lane-issue-and-docs.md) section 1.1b (SPL-4725) |
| level | 1 epic / feature, 2 issue, 3 subtask | the row's place in the tree, derived by the hub (owner 2026-09-26, SPL-949, rdb 0056); was a 0..5 t-shirt estimate |
| assignee | a member `HUM-*` or a roster agent, or nobody | an id nobody in the tenant can act on is refused. A bare agent id that two boxes announce is refused as ambiguous, so the WUI picker lists such an agent once per box as `<id>@<box>` and saves the box picked; an agent on one box stays its bare id, the form lanes store and the exact list filter matches (SPL-7244). A lane's issue is assigned to the lane; a lane the roster does not announce (only an agent seated on its box's desk is on it) is filed with no assignee, never the placing desk, and is assigned when `do_spl_desk_up` seats it (`lifetime/issue-assignee-pending`, `LANE_ISSUE_OP=assign`, SPL-7172) |
| reviewer | one agent id, bare or `<ID>@<box>`, or one member `HUM-<n>`, or nobody | the R7 seat that reviews the issue's lane (SPL-7177, rdb 0347), or the member who reviews it (SPL-9229, rdb 0422): [Reviewer](#reviewer-spl-7177) |
| labels | the tenant's label catalogue (name + colour), <= 20 per issue | |
| deadline | date AND time; stored UTC, shown in local time | a calendar + time control. Every issue has one (owner HUM-10, t1 202e6ac5, msg 53a21d8e, 2026-12-20: "each issue when created MUST get a deadline , if no deadline is provided - the deadline should be 7 days after the creation of the issue"): a create with none (or `""`) gets its creation time + 7 days (UTC, same time of day), set in the store's `CreateIssue` (`defaultDeadline`, both drivers), so every create door gets it; every kind alike, epics and features included. A given deadline is kept. A PATCH `deadline ""` is refused (`bad_issue` 400) and changes nothing. The new-issue form shows the default as the empty field's hint. Issues created before it keep no deadline; nothing is backfilled (SPL-8737) |
| parent | another issue of the tenant | sub-issues; no cycles. UI next |
| created by / at, updated by / at | | stamped by the hub |
| completed at / canceled at | | set when the status enters done / diss, cleared when it leaves |
| discussion | an ordinary spool topic on the issue's `task_id` under the reserved channel id `issues` (§Discussion space) | comments are reply-level messages (033 level 2), so edit, emoji, files and agents work unchanged, and they never become cards in any feed. In the open issue the comment box sits right under the comments with a visible "Comment" label, above the linked discussions (SPL-5710) |

**Past its deadline (SPL-8739).** Owner HUM-10, t1 a9b43eff msg 5fa61b0c:
"the issues in the issues listing whould have reddish backround if they have
by-passed their deadline". An issue past its deadline and still open (not
done, diss or archived) has its list row and its phone card tinted red,
`--color-overdue-row`, with `data-overdue="true"`, and the page re-reads
the clock once a minute. The marker stays when the row or card is selected,
checked or hovered (SPL-9005, msg 13085324): a red bar at its start and a
deeper red fill, `--color-overdue-row-hover` / `--color-overdue-row-selected`.
Tests: `tests/unit/issue-overdue.test.mjs`, `tests/e2e/issues-overdue-row.test.mjs`.

## Behaviour

- **FR-002** List grouped by status in workflow order, with counts per group.
- **FR-003** Sort by priority (default; urgent first, no priority last), level
  (largest first), deadline (soonest first, none last), updated, created
  (newest first). Ties: the newest number first.
- **FR-003a** Archived issues always last (SPL-8992; owner HUM-10, t1
  b53a052b, msg fa4319c9: "the archived issues MUST be shown always at the
  end of the list, so that that active issues will not be buried behind
  them ... REGARDLESS Of by which attribute is sorted"). Every sort key, both
  directions (the sheet's column sort and the default order included), puts
  every archived row after every live one; inside each part the order is the
  sort's own. The hub ranks it before paging (`issueLess`,
  `internal/hub/issues_page.go`; the keyset cursor carries the archived
  flag), so Load more never shows an archived row before a live one; the WUI
  orders do the same (`cmpArchivedLast` in `sortIssues`, `orderIssues`,
  `sortSheet`, and so `groupIssues`). Which rows a filter returns is
  unchanged. Tests: `internal/hub/issues_archived_last_test.go`,
  `tests/unit/issues-archived-last.test.mjs`.
- **FR-004** Filter by EVERY attribute: status, priority, level, assignee
  (incl. `me` and `none`), label, deadline range. The hub answers the same
  filters (`GET /v1/view/issues?...`) so an agent gets what a person sees.
- **FR-005** Keyboard (list focused), Linear's keys: `C` create, `J`/`K`
  move, `Enter` open, `S` status, `P` priority, `L` label, `A` assign, `Esc`
  back. The same pickers inline on the row and in the issue dialog. In the
  sheet (SPL-1027) the arrows move a cell cursor: Up / Down between rows,
  Left / Right between cells; `Enter` edits the cell (opens the issue on the
  key cell), `Esc` cancels an edit, `Tab` moves on to the next control.
  `Enter` goes to what the user moved to last (SPL-9437): on a focused button
  or link it presses that control, on the phone too; after `J` / `K` (or Up /
  Down) it opens the row again. With no cell on, `J` / `K` and Up / Down put
  the focus on the row they move to (its card on a phone), never on the page.
  While a date picker, the Status filter's list, or a phone's filter sheet,
  sort sheet or open issue is open, `J` / `K` and the arrows leave the list
  and the focus alone; the date picker's own arrows still move its day.
  The three parent pickers (Parent and the two level moves, SPL-4610) open a
  focused search box above the list: typing filters by key and title in any
  case, non-ASCII too; Up / Down, `Enter` and `Esc` work; "No epic" is the
  first row and can be typed; no match shows a line. The desktop menu and the
  phone sheet alike; the other pickers stay plain lists.
- **FR-006** Every change reaches every open tab of the tenant as a live
  `issue` / `issue_label` frame: no reload. A reload shows the same state.
- **FR-007** Access: every member reads (`topics.read`); a member writes with
  `notes.send` (every role, like Linear's "anyone on the team files an issue").
  A non-member reads nothing (403 at the tenant door, as every view); an
  issue number of another tenant reads 404.
- **FR-007a** A comment is edited like any message (SPL-6480; HUM-24
  csitea 5c9dcfe7; owner HUM-10 csitea c707c7a5: "everyone who has write
  access to the Issues must be able to change their own comments too. But
  there must be a mark that the comment was changed"; t1 66f4500c: the edit
  shows in History). Its author edits it (`PATCH /v1/messages/{id}`: author
  only, `notes.send`; a reader and another author get 403), from the card
  menu, a double-click or `e`; delete follows the message rule. The card
  shows the message's "(edited)" mark. Each saved edit is one History row,
  `comment_edited`: who and when, no old text (read from
  `message_revisions`, no table of its own). The card menu of a comment opens
  OVER the issue modal (`useInModal`: UiDialog provides it, MessageMenu lifts
  its panel); before this it opened under the dialog, in the DOM but not
  clickable, which was the reported "inactive menu".
- **FR-008** Agents do concrete, specced work as issues (owner): a seated
  agent creates and updates issues and posts its progress as a comment on the
  issue, over its own box socket, as itself (the agent must be one its box
  announced). Talk stays in topics and messages. Front ends: `spool issue`,
  the MCP tool, `do_spl_issue_*` desk actions.
- **FR-008a** A new issue carries its five required attributes, as
  [spec 135](../135-work-process/spec.md) section 12 says.
- **FR-009** Delete (SPL-1027, revises "no delete"): a row action, confirmed
  with the one destructive confirm (UiConfirm, SPL-1001). The hub soft
  deletes (rdb 0071 `deleted_at` / `deleted_by`; the number stays taken, the
  discussion stays, the way back is one UPDATE) and from then on treats the
  issue as absent (404, never listed, never a parent). Who may: the member
  who created it, or a role with `tenant.settings` (admin, owner); anyone
  else gets 403 `forbidden`. An issue with live children is refused, 409
  `issue_has_children` (delete or move them first). Canceled stays the
  workflow's terminal status.
- **FR-010** The sheet is fully CRUD, inline (owner 2026-09-28, topic
  89485c7a: "the grid should be fully CRUD"). CREATE: the round + (or `C`)
  puts a new row at the top of the sheet with its title typed in place;
  `Enter` stores it (status, priority, assignee, labels, deadline, epic and
  kind are set on that row before or after), `Esc` drops it. READ: the
  columns, the header sort and the filter row. UPDATE: every cell in place -
  the title (`Enter` or a double click; `Enter` / leaving saves, `Esc`
  cancels), status, priority and level select boxes (SPL-972), assignee,
  labels (an empty cell still opens the picker) and the deadline picker.
  DELETE: FR-009. The hub decides every write; a refusal is shown and the
  cell shows the stored value.
- **FR-011** Above 820 px opening an issue (a row click, `Enter`, a deep
  link `?issue=SPL-n`) opens it in a modal dialog (UiDialog, large): `Esc`,
  the X and a backdrop click close it, focus is trapped inside and returns to
  the row. The URL carries `?issue=SPL-n` while it is open (Back closes it,
  a deep link opens it). In the dialog `S` / `P` / `A` / `L` open the pickers
  and `E` edits the description; `Esc` with a picker open closes the picker
  only.
  `/issues/<KEY>` (SPL-9283, at every width) forwards to
  `/issues?view=list&fold=wip,blocked,qas&issue=<KEY>`, the owner's link
  format; what is no key ends on the list.

- **FR-012** Views (SPL-1028, owner 2026-09-28 topic 89485c7a: "the
  Linear-style grouping of issues in views, i.e. the default is a list, but
  there could be a view by status as well"). Above 820 px a switch in the
  sheet's toolbar: **List** (the default, FR-010) | **By status**: one group
  per status in the workflow order (01-eval .. 09-done, 05-blocked and
  06-onhold included), each with its count and a + that files a new row
  straight into it, the same CRUD rows and header sort inside. Every group is
  shown, the empty ones too (a drop target). A group folds (per browser). A
  row dragged onto another group takes that status (the Status cell does the
  same). The chosen view is the person's: `humans.issues_view` (rdb 0072,
  list | status, NULL = list), the `issues_view` session claim and `PUT
  /api/v1/auth/preferences`, like the rdb 0070 layout keys. The column-header
  sort stays; the removed Sort / Group-by dropdowns (topic e65c0f60) do not
  come back. Phones keep the card list.
- **Links in a description** (SPL-2425, owner HUM-10 t1 cb8a9c73: "the
  links to the spec must be clickable"): an issue key (`SPL-n`) opens the
  issue, a repo doc path the doc (SPL-1592), and a spec folder written as
  text, `Spec: csi-spl-doc/specs/<NNN-slug>`, opens its `spec.md` on
  `/docs` when the docs store lists it (`utils/doc-paths.mjs`); else text.

- **FR-013** The list's full state is in its URL (SPL-4648, owner HUM-10, t1
  e04820a5: "the full state of the issues listing should be setable from the
  URL of it", "point to a certain set of issues by simply copy asting the
  url"). `utils/issues-list-url.ts` reads and writes it,
  `composables/useIssueListUrl.ts` keeps the page and the address together;
  a change uses `router.replace`, so Back and Forward walk the entries the
  page already had.

  | parameter | values | what it sets |
  |---|---|---|
  | `view` | `list`, `status` | List or By status (a phone keeps its card list) |
  | `sort`, `dir` | a sheet column; `asc`, `desc` | the sheet's sort |
  | `unread` | `1` | Unread (the viewer's own unread issues) |
  | `status` | a status; with `epic` also `10-archived`, `non-archived` (FR-015) | the Status filter |
  | `priority` | `1`..`5` | the Priority filter |
  | `level` | `1`..`3` | the Level filter |
  | `assignee` | a person id, `me`, `none` | the Assignee filter |
  | `label` | a label id | the Label filter |
  | `deadline` | `YYYY-MM-DDTHH:MM`, the reader's local time | due on or before that minute |
  | `epic` | an epic key | the epic the list is narrowed to |
  | `fold` | statuses, comma separated | the folded status groups |
  | `issue` | an issue key | the open issue (FR-011) |

  - A URL with `view` is complete: what it does not name is off, and the
    reader's stored sort and folds do not apply. A URL without it (an older
    link, the Issues tab) takes the stored choices, and the address is then
    completed with them, so what is copied always names the whole list.
  - A parameter beats a stored choice and does not change it; picking a view
    still saves it as the person's own.
  - The "me" filter is written as the viewer's id, so a pasted link names the
    same person for its reader. `unread` stays the reader's own.
  - A value that cannot be used (a bad value, a label, epic or person this
    workspace does not hold) is ignored with no error and leaves the address.
  - A pick that also closes its phone sheet lands too: the sheet's Back
    cancels the replace, which is sent once more when the route has landed.
  - No replace starts while a move to another page is on its way: it would
    cancel that move. If the move is refused, the address then catches up,
    also when the move cancelled a replace already sent or a phone sheet closed
    on the way.
  - Clear filters clears the sort and the filters; `view`, `epic` and `fold`
    are not filters and stay.
  - An empty list (SPL-10440): read to its end with no filter, no `epic` and no
    row, it says "No issues yet" with New issue (for who has `notes.send`) and
    hides Clear filters; with a filter or an `epic` it says "No issues match"
    and Clear filters stays. While it loads, or after a refused read, neither.
  - Left out, on purpose: column widths and column order (personal layout,
    stored per person),
    how many pages Load more has read, the row selection, the keyboard cursor
    and an open sheet or picker (they do not decide which rows the list holds).

### Selection: the select phase (SPL-6646)

The list's ticks (owner HUM-10, t1 53ab04e7, msg 14b0e604: "the issues
listing should have checkboxes to perform multiple actions the same way as
in gmail") behave as the topics' select phase, spec 186 section 4.1 step 1
(owner HUM-10, t1 11d7836d, 2026-11-26, msgs 926d0a46 and 2e9c4cdf: "make
the selection for the issues work and behave as the selections for the
topics", "they should not be shown be default").

- **Off by default.** The list shows no box: no row box, no page box. On a
  desktop a row's box shows on hover and on focus, as a topic card's does;
  a phone card shows none.
- **Entering.** The header's select tick (a phone: the bar above the cards)
  ticks exactly the issues listed, all of them with no filter, the filtered
  ones under a filter. A row menu's Select (right after Edit), a hovered
  row's box and `x` on the focused row tick one row.
- **In the phase** (one row or more checked): every row and card shows its
  box, the bulk bar takes the header's place with the page box, Gmail's
  "Select all N matching" and the bulk actions; shift-click checks a run;
  `x` toggles the focused row; a phone tap on a card toggles it and does
  not open the issue. A phone card's swipes rest (no archive, no menu), as
  a topic card's do while its selection is non-empty (spec 186 4.6); a
  swipe under way when the phase starts snaps back. Entered by a right
  swipe and the menu's Select, the phase takes the very next tap: the
  click the swipe's menu ate is not held over to swallow it.
- **Leaving.** Esc, Clear, unchecking the last row, a finished delete or
  archive of every checked row, or another filter (unlike topics, a filter
  change clears: the issues are one list) end the phase, and the boxes hide
  again. The list's keys (C, J/K, S, P, A, L) are unchanged.
- Code: `pages/issues.vue`, `composables/useIssueBulk.ts`; the tick rules
  are the shared `utils/issues-bulk.ts`. Tests: `tests/e2e/issues.test.mjs`
  (17a..18e4), `tests/e2e/issues-frow-density.test.mjs` (5).

### Bulk fields (SPL-9423)

Owner HUM-10, t1 c9da6a6a (2026-12-24, msgs 00a436cb and 86d2312b): "it
should be possible to multipe-set not only assigned but also the reviewer
in this view", "as well as deadline as well as all of the single settable
attribute values which can be set per issue".

- **The fields.** The bulk bar sets, on every checked row, each field one
  issue takes one value for (the hub's `PATCH /v1/issues/{ref}`, the row
  and open-issue editors): status, assignee, reviewer, priority, deadline,
  level and the epic (Move to). Title and description are one issue's free
  text, labels hold several values: neither is a bulk action.
- **One path.** Each action opens the page's one picker with `bulk: true`
  and runs one `PATCH` per issue, 4 at a time (no bulk route); the body of
  each row is `bulkPatchBody` in `utils/issues-bulk.ts`. "No assignee", "No
  reviewer" and "No deadline" clear the field on all. The deadline picker is
  the row's (`DeadlinePicker`), then Set or No deadline
  (`components/IssueBulkDeadline.vue`); Set works as soon as a full date
  and time is typed, with no Enter first.
- **Level** offers 1 and 2 only, moved as the single-row editor moves them
  with no parent to pick: to 1 the row becomes a feature; to 2 a subtask
  goes up under its epic. A row already at the level takes no call. A row
  that cannot take the value (a move that needs a parent picked, an epic
  under an epic, a row the hub refuses, such as an archived one) is named in
  "Not changed (n): <keys>" and never changed another way.
- **Layout.** Status, Assignee and Reviewer show; Priority, Deadline,
  Level, Move to, Archive and Delete sit behind one More menu, so the phone
  bar stays one 44 px row (SPL-3026) and a 1280 px desktop bar one row.
  More opens on `<body>` under its button, inside the screen, and works by
  keyboard as every point menu (`usePointMenu`): Enter or Space opens it with
  the focus on the first entry, the arrows, Home and End move, the list keys
  do nothing behind it; Esc closes it, gives the focus back to its button
  and keeps the selection.
- Tests: `tests/e2e/issues-bulk-fields.test.mjs` (1..11),
  `tests/unit/issues-bulk.test.mjs` (`bulkPatchBody`).

### Column order (SPL-8734)

Owner HUM-10, t1 a2e64d82 (2026-12-20, msg 8b531f7e): "The users should be
able to create a personalized view here ... by being able to drag the ordre
of the columns and each time after the dragging when the user accesses it the
last order whould be the current one".

- **Who moves what.** On a desktop sheet (List and By status) a person drags
  a column's name to a new place; a bar marks where it lands, and a press that
  does not travel stays a click (it sorts). The keyboard way:
  `Alt+Shift+ArrowLeft` / `ArrowRight` on the focused name moves it one place
  (the focus follows it); `Alt+ArrowLeft` / `ArrowRight` alone stays the
  width's key. Key is the sheet's frozen first column (it holds the row
  boxes) and never moves; the row actions stay last. The names row, the
  filter row, the new-issue row, every issue row and the cell cursor's Left /
  Right all follow the order. The phone's cards have no columns: unchanged.
- **Where it is kept.** Like the widths: signed in, it is the person's, per
  workspace, in the membership override (`issues_col_order`, rdb 0078, no
  DDL), answered as the `issues_col_order` session claim (GET /session and
  the native login answer) and written with `PUT /api/v1/auth/preferences
  {"issues_col_order": [...]}`, one PUT per move. The hub admits 1..9
  distinct columns of title, status, priority, level, assignee, reviewer,
  label, deadline, updated (`auth.IsIssuesColOrder`), else 400
  `unsupported_issues_col_order`; a column the list does not name follows the
  named ones in the default order. Signed out it is kept per browser
  (`localStorage` `spool.issues.colorder`).
- **Reset.** "Reset column order", on the title row beside Clear filters,
  shows only while the order is not the default one; it stores null (the
  sheet's own order). Clear filters does not touch the order.
- Code: `utils/issues-colorder.ts`, `composables/useIssueColumnOrder.ts`,
  `pages/issues.vue`; hub `internal/auth/issues_col_order.go`. Tests:
  `tests/unit/issues-colorder.test.mjs`, `tests/e2e/issues-col-order.test.mjs`
  (O0..O7), `internal/auth/issues_col_order_test.go`.

## Epic panel: order, sort, filter (FR-014, SPL-6455)

Owner HUM-10, t1 topic 7132e969, 2026-11-24:

> one should be able to order the order of the EPICS in the issues section by
> drag and dropping , which will be their priority (msg 5c3eccd3)

> there should be sorter and filterred on the top of the left list where the
> epic issues are -sort alphabetically , by prio , by time modified , by time
> created (msg c92589ce)

> there should be also filter of the issues based on the silar type of fitler
> as in the issues view on the right (msg 45a3831a)

Status: specified, not built (build rows T017, `tasks.md`).

### FR-014.0 What is there today

Measured on origin/master `2924c633f`:

| what | where | command -> answer |
|---|---|---|
| the panel: one link row per level-1 row, no sort, no filter, no drag | `csi-spl-wui/src/components/IssueEpicsPanel.vue` | `wc -l` -> 97 |
| its order: open before done / canceled, then by number | `csi-spl-api/src/go/spool-hub-api/internal/hub/issues.go` | `grep -n "func epicSummaries"` -> 836; `grep -n "sort.SliceStable(out"` -> 865 |
| the summary row: key, kind, number, title, status, total, done, canceled, counts; no priority, no times | same file, `type epicSummary` | `grep -n "type epicSummary struct"` -> 822 |
| archived and deleted rows are never in it | `csi-spl-api/src/go/spool-hub-api/internal/store/issues_postgres.go` | `grep -n "archived_at IS NULL"` -> 416 |
| a frame re-reads the summary, 400 ms debounced | `csi-spl-wui/src/pages/issues.vue` | `grep -n "function refreshEpics"` -> 1610 |
| the phone's epic chip strip reads the same summary | same file | `grep -n 'data-test="issues-epic-chips"'` -> 111 |
| the sheet's filter row and the phone filter sheet | same file | `grep -n 'class="issues-frow"'` -> 180; `grep -n 'data-test="issues-filter-sheet"'` -> 616 |
| the filter state | `csi-spl-wui/src/composables/useIssueFilters.ts` | `grep -n "export function useIssueFilters"` -> 204 |
| the client-side match on every attribute | `csi-spl-wui/src/utils/issues.mjs` | `grep -n "export function matchIssue"` -> 176 |
| a pointer drag with before / after places, a hold that opens the row menu first | `csi-spl-wui/src/utils/tree-drag.ts` | `grep -n "export type TreeDropPlace"` -> 23 |
| the per-person default sort of the sheet (membership settings, rdb 0078) | `csi-spl-api/src/go/spool-hub-api/internal/auth/issues_sort.go` | `grep -n "^var IssuesSortColumns"` -> 21 |
| an own priority change is stamped (rdb 0273) | `csi-spl-api/src/go/spool-hub-api/internal/store/issues.go` | `grep -n "if p.PriorityOwn && old.Priority"` -> 807 |
| the precedent for a dragged order: a rank inside a priority, the drop takes the neighbour's priority | `csi-spl-doc/specs/153-monitoring-lanes-tab/spec.md` 3.22.7, rdb 0323 | `grep -n "3.22.7 Drag"` -> 1846 |

### FR-014.1 The manual order is the epics' priority

The panel has ONE shared order per workspace, the **manual order**, and it is
the level-1 rows' priority read top-down.

**D1, what is stored.** The existing `priority` (1..5, FR-001) stays the
priority, and a new rank orders the rows inside one priority:
`issues.epic_rank` (bigint, NULL = never placed), `epic_rank_by`,
`epic_rank_at`. The manual order is:

1. open rows, then closed rows (done, diss), as today;
2. priority, 1 first;
3. ranked rows first, lower rank first;
4. then by number, lower first (today's tie-break).

On deploy no row is ranked yet, so open epics of different priorities move
into priority order (today the hub ignores priority, `hub/issues.go:865`);
within one priority today's by-number order stays.

Why both, and how they relate: the owner said the dragged order "will be their
priority". A rank alone would leave two orders that can disagree (the panel
says A above B, the priority column says B is 1 and A is 3), and every other
place that reads priority (the sheet's sort, the filters, the agents' issue
reads) would not see the drag. Mapping the position onto 1..5 alone cannot hold
a 12-epic order in five numbers. So a drop does both, the way the fleet queue
already does (spec 153 3.22.7, owner-accepted):

- **the moved row takes the priority of the row it now sits directly above**
  (of the row above it, when it lands last). A drop across a priority line is
  therefore what it looks like, and read top-down the priorities never go
  back up. The write is the row's own priority change (`PriorityOwn`, stamps
  `priority_set_at`, writes an issue history line), so it beats an older
  discussion priority (spec 150 3.4 item 4) and shows wherever priority shows.
  After the transaction commits, the move calls `spreadIssuePriority`
  exactly as the PATCH path does (`hub/issues.go:468-470`,
  `hub/topic_priority_spread.go`): the epic's discussions and their issues
  follow it, the same as for a priority picked in the sheet. The move writes
  the priority and the rank in one UPDATE, so its own priority write does not
  clear the rank it sets (D4);
- it gets a rank between its two neighbours. Every unranked open row of that
  priority above it gets a rank in its current order (a rank cannot sit below
  an unranked row); those rows get no `epic_rank_by` and no history line,
  because nothing visible about them changed;
- a drop between two rows of the same priority changes only the rank: no
  priority write, no history line;
- ranks use gaps of 1024; when a gap runs out, that priority's ranks are
  renumbered in the same transaction.

**D2, per workspace, not per user.** The rank is a column of the issue row,
under the tenant's RLS like every issue column. Why: priority is the
workspace's, so an order that IS the priority cannot be one person's. A person
who wants another view picks a sort (FR-014.2), which is theirs.

**D3, a new epic.** No rank: it lands after the ranked rows of its priority,
by number (rule 4), so the newest epic of a priority is its last. Why: an
epic nobody placed yet must not jump above ones somebody did place.

**D4, a priority change by any other path** (the picker, the sheet cell, an
agent's update, a newer discussion priority) clears the row's rank: a new
decision, the row joins its new priority by rule 4. Stored as: an update that
changes the priority sets `epic_rank = NULL` in the same UPDATE (store
`UpdateIssue`). A discussion priority reaches an issue only through that
same write (`applyIssuePriority` -> `UpdateIssue`,
`hub/topic_priority_follow.go:280-286`), so it clears the rank the same way.
Nothing is overlaid at read time: unlike `fleet_asks` (spec 153), the issue
list never reads `topic_priorities`. Other rows keep theirs.

**D5, open and closed rows.** Only open rows (every status but done and diss)
are dragged, and only among open rows; closed rows stay under them, dimmed, as
today. A closed row keeps its rank, so reopening it puts it back where it was
(its priority unchanged). A drop below the last open row lands as the last open
row. Why: the panel is a work list; a finished epic has no priority to set.

**D6, a level change or a delete.** A row that stops being level 1 (kind
`issue`) loses its rank in the same UPDATE. An archived or deleted row keeps
its columns; it is not in the summary, and the gaps it leaves are harmless.

**D7, who may reorder.** Any member who may change an issue's priority, in
the browser: the route uses the PATCH path's own gate, `issueWriter`
(`hub/issues.go:951`: `notes.send` (FR-007), `topics.manage` (spec 077 G3),
and a paid workspace). An agent has no position door in this
version: it changes an epic's priority with the existing update, which clears
the rank (D4). Why: a drag is a person's act on a list they see; an agent
cannot see the neighbours the position names.

**D8, not only a mouse** (HTML drag does not fire on a phone and has no
keyboard):

- **Mouse**: a row lifts after 5 px of travel (`TREE_DRAG_START_PX`), a
  line between rows shows where it drops, `Esc` cancels.
- **Touch and pen** (`tree-drag.ts:139` treats a pen as touch): the hold
  already opens the row menu (SPL-1226, long-press);
  a finger that then moves lifts the row instead (`tree-drag.ts`'s rule), so
  the menu still opens without a drag. A finger that moves before the hold
  scrolls the list.
- **Keyboard**: on a focused row, `Alt+ArrowUp` / `Alt+ArrowDown` move it one
  place. An `aria-live` line says "SPL-17 moved to place 3 of 12".
- **Row menu** (right-click, long-press): Move up, Move down, Move to top.
  All of them are the same position call.

The drop is shown at once; a refusal puts the row back and shows the hub's
reason under the panel heading (the FR-010 rule: the hub decides every write).

### FR-014.2 The sorter

A toolbar under the panel's heading holds the sort and the filter.

| sort | order | default direction |
|---|---|---|
| Manual (the default) | FR-014.1 | fixed |
| Name | the title, `Intl.Collator` of the UI locale, numeric | A to Z |
| Priority | priority, then the manual order inside it | 1 first |
| Updated | the row's own `updated_at` | newest first |
| Created | the row's own `created_at` | newest first |

- A direction button flips every sort but Manual.
- In every sort, closed rows stay under the open ones. Why: the panel is a
  work list (D5).
- Updated and Created are the epic row's own stamps, the same values the
  sheet's Updated column shows; a change to a child issue does not count. Why:
  one meaning of "modified" everywhere.
- Priority ascending lists the same open rows as Manual; it is kept because
  the owner named it, and descending (5 first) differs.
- **The choice is remembered per person per workspace**: membership setting
  `issues_epics_sort` `{col: manual|title|priority|updated|created, dir:
  asc|desc}` (rdb 0078 column, no migration), written with `PUT
  /api/v1/auth/preferences` and read from the session claim, like
  `issues_sort`. Null or never picked = Manual. Why: a sort is a way to look,
  not the workspace's order.
- Not in the URL: FR-013's URL names the rows the list holds, and the panel's
  sort does not change them.

### FR-014.3 The filter

A filter button beside the sort opens the same fields the sheet filters by
(FR-004), applied to the level-1 rows themselves:

| field | values | note |
|---|---|---|
| text | part of the key or the title, any case, non-ASCII too | the parent pickers' match (FR-005); the panel has no column header to sort or find by |
| kind | epic, feature, both | replaces Level: every row here is level 1 |
| status | any status, plus Open (not done / diss) and Closed | the owner's "open / done" need without a new control |
| priority | 1..5 | |
| assignee | `me`, `none`, a person | |
| label | a label of the workspace | |
| deadline | due on or before a minute (`YYYY-MM-DDTHH:MM`, local time) | the sheet's deadline picker, default time 23:59 (FR-013 `deadline`) |

- **One filter code**: the rows are matched with `matchIssue`
  (`utils/issues.mjs`) on the summary rows, which therefore carry the epic's
  own priority, assignee, labels and deadline (FR-014.5). The text field
  is matched outside `matchIssue`, with the parent pickers' match (FR-005). The status,
  priority, assignee, label and deadline controls move out of the sheet's
  filter row into one component per field, used by the sheet's filter row,
  the phone filter sheet and this panel. No second filter is written. Why:
  the owner asked for "the silar type of fitler as in the issues view".
- The filter does not change the issue list on the right; picking an epic
  still does (`?epic=`).
- An active filter shows a dot on its button and a line "4 of 12 epics";
  Clear resets it.
- **Not remembered**: kept for the browser tab, never stored, not in the URL.
  Why: a stored filter would hide epics on the next visit with nothing on
  screen saying why.

### FR-014.4 Drag only in the manual order, unfiltered

Dragging (and Move up / down / to top, and `Alt+Arrow`) works only while the
sort is Manual and no filter hides a row. Otherwise rows show no drag
affordance, a press does not lift, and the Move items are disabled with the
hint "Switch to Manual order and clear the filter to reorder". Why: in another
sort the place a row is dropped is not a place in the manual order; under a
filter the neighbours on screen are not the stored neighbours, so the call
would be refused as stale.

### FR-014.5 Contracts

**Store (rdb, next free number at build, `do_rdb_migration_next`).**
`ALTER TABLE issues ADD COLUMN IF NOT EXISTS epic_rank bigint CHECK (epic_rank > 0)`,
`epic_rank_by text`, `epic_rank_at timestamptz`. Nullable, no backfill, no
rewrite; `SET LOCAL lock_timeout = '5s'` like rdb 0323. The running image
ignores the columns, so the file rolls before the hub that writes them. RLS:
the table's existing policies cover new columns. Both drivers (memory and
Postgres) implement `SetEpicPosition`.

**Hub, the summary.** `epics[]` of `GET /v1/view/issues` (issues-v1 §8) is
listed in the manual order (FR-014.1) and each row gains:

```json
{"priority": 2, "rank": 3072, "assignee": "HUM-10", "labels": ["lbl-1"],
 "deadline": "2026-12-01T09:00:00Z",
 "created_at": "2026-10-02T08:11:00Z", "updated_at": "2026-11-24T16:20:21Z"}
```

`rank` is null when unranked. Unset values have the issue JSON's shapes
(`toIssueJSON`, `hub/issues.go:140-145`): `assignee` `""`, `labels` `[]`
(never null), `deadline` `""`; `matchIssue` relies on them
(`issue.labels.some`, `assignee === ''` for `none`). The WUI sorts
and filters client-side: the summary is every level-1 row of the workspace,
tens of rows, already sent whole.

**Hub, the move.** `PUT /v1/issues/{ref}/position`, browser session, body
`{"before": "<key>"|null, "after": "<key>"|null}`: the row's two neighbours as
the page saw them (`before` = the row now above it). In one transaction, with
the workspace's open level-1 rows locked (`FOR UPDATE`):

| case | answer |
|---|---|
| done | 200 `{"issue": <issue JSON>, "epics": [<summary>]}`; an `issue` frame for every row whose priority or rank changed |
| `{ref}` not level 1 | 400 `not_epic` |
| both neighbours null, or one is `{ref}` | 400 `bad_position` |
| `{ref}` or a neighbour closed | 409 `epic_closed` |
| a neighbour no longer adjacent, or gone | 409 `stale_position`; nothing changes, the page re-reads and says so |
| refused by `issueWriter` (D7) | 403 `forbidden`; 402 on an unpaid workspace, as PATCH |
| `{ref}` of another tenant | 404 `not_found` |

The PATCH path (FR-010) clears `epic_rank` when it changes the priority or the
kind (D4, D6).

**Hub, CORS.** This is the first `PUT` under `/v1/issues`: `OPTIONS
/v1/issues/{ref}/position` is registered beside the other write paths
(`hub/issues.go:893-900`), and `issuesPreflight` (`hub/issues.go:1246`)
allows `POST, PATCH, PUT, DELETE` (issues-v1 §1, its OPTIONS row, says the
same). Without it a browser on another origin cannot send the move.

**Hub, the preference.** `issues_epics_sort` joins `MembershipSettings` and
the preferences body, its shape checked like `parseIssuesSort` (an unknown
column or direction: 400 `unsupported_issues_epics_sort`).

**WUI.** `IssueEpicsPanel.vue` gains the toolbar (sort select, direction
button, filter button with its popover) and the drag through `tree-drag.ts`
with only the `before` / `after` places. The panel's displayed list (sort,
then filter) and the sort and filter state live in one shared composable,
`useEpicPanelList` (`useState`), imported only by `IssueEpicsPanel.vue` and
`pages/issues.vue`: on a phone at level 2 the lazy panel may not be mounted,
and the chip strip still reads the same list.

**WUI, first-paint budget.** The initial JS stays at or under the
`ci_initial_gzip_kb` ceiling, 155.0 KB
(`csi-spl-doc/specs/027-spool-performance/contracts/perf-budgets.json`, where
the current value lives; on 2026-11-30 its metric read 153.2 KB, n=6 wf 10
runs, about 1.8 KB of room). `IssueEpicsPanel.vue` is lazy
(`<LazyIssueEpicsPanel v-if="tab === 'issues'" />`,
`components/ChannelSidebar.vue:508`), so everything new stays behind it or
behind the Issues page: `useEpicPanelList`, the T017e filter components,
`utils/issues.mjs` and `tree-drag.ts` are never imported by
`ChannelSidebar.vue`, a layout or any other module of the entry chunk. The
eager side gains only the `issues_epics_sort` key in the session's settings
type and the preferences call (a few hundred bytes); the check is
`csi-spl-wui/src/node/test/bundle-size.mjs` on a mock generate.

**Phone (<= 820 px, SPL-992).** The panel is level 1, full width; the toolbar
is two 44 px icon buttons (sort, filter) that open bottom sheets like the
issue list's. Rows drag by hold-then-move (D8); the row menu has the Move
items. The epic chip strip (`pages/issues.vue`) shows the panel's sorted and
filtered list, "All" first; chips do not drag (a horizontal strip of chips is
no place to set an order): reorder in the panel.

**Help.** `csi-spl-doc/doc/help/issues.md`, its Epics line: the order is the
priority, how to drag, sort and filter. It is the export of a qto doc: the
change is made there and exported (T017h).


## Archived issues per epic (FR-015, SPL-7077)

Owner HUM-10, t1 327bbab9, 2026-12-02:

> add the status=10-archived , when one is in the issues section and
> traverses the epics in this view prio-05 (msg 88e82603)

> and the All by default should mean to show also the archived issues , per
> epic (msg b768c82c)

> but there should be a filter called - non-archived , to show only the
> non-carchived issues per epic (msg 4ae67a4d)

- **Per epic only.** With an epic picked (`?epic=`, not Unread), desktop list,
  By status and the phone's filter sheet, the Status filter reads:
  **All** (the default: the epic's open, done AND archived issues),
  **Non-archived** (only its issues that are not archived: the All of every
  other view), `01-eval` .. `09-done` (live rows of that status only) and
  `10-archived` (only its archived issues). Without an epic the filter,
  the list and the tab stay as they were: no archived row, no new option;
  a `status=archived` or `non-archived` left over from an epic is dropped.
- **An archived row reads as archived**: muted, with an **Archived** pill,
  its status shown `10-archived`, never unopened, never overdue; its cells
  are read-only (no inline edit, no drag, no delete button). By status
  per epic adds a last group `10-archived` (it folds like the others; it is
  neither a drop target nor a + to file into). Sorting by status puts it after
  `09-done`.
- **Live frames.** Per epic, under All or `10-archived`, an `op: "archive"`
  frame marks the row and its descendants archived in place instead of
  dropping them; every other view drops them as before. A delete always
  drops.
- **URL (FR-013).** `status=10-archived` (read as `archived`) and
  `status=non-archived` are kept only with `epic`; `fold` may name
  `archived` with `epic`.
- **The hub** answers it with `include_archived=1` and the `archived` /
  `non-archived` status values (contract `contracts/issues-v1.md` section
  4.1). A list call without them answers as before, so every other client
  (the agents' `spool issue`, the calendar, search, hours) is unchanged.
  Deleted rows are never listed. The epic summary (`epics`, FR-014) stays
  over live rows only.
- **The mock hub** (`utils/issues.mjs`) follows the same rule.
- Code: `csi-spl-api/src/go/spool-hub-api/internal/hub/issues.go`
  (`matchStatus`, `listIssues`), `internal/store/issues_postgres.go`
  (`ListIssuesWithArchived`, `ListIssueSheetWithArchived`),
  `csi-spl-wui/src/composables/useIssueFilters.ts` (`buildServerFilter`,
  `perEpicMode`), `utils/issues.mjs`, `utils/issues-view.mjs`
  (`applyIssueFrame`), `utils/issues-list-url.ts`, `pages/issues.vue`.
  Tests: `internal/hub/issues_archived_test.go`,
  `internal/store/issues_archived_test.go` (memory and PostgreSQL),
  `csi-spl-wui/tests/unit/issues-archived-filter.test.mjs`,
  `tests/e2e/issues-views.test.mjs`.

## A discussion's issues row (SPL-9716, SPL-9725)

Owner HUM-10, t1 96cccb6b, 2026-12-27 (msg ef2cbff5):

> The list of hte issues disappears from time to time. A long discussion with
> having done issues , must not have an empty issues list in the issues slider
> - they all should be there .

And on the same day, on what the row says (msg 821eda01, SPL-9725):

> So even if there are 8 issues which are archived and 1 which is work in
> progress, it should show "archive" and "done". From the point of view of this
> interface, it is kind of the same thing, only from the point of view of this
> interface. Because when I want to check a discussion, what I want to see is
> how many are work in progress out of the total, and then drill down into how
> many have been done. Or have been archived

The row above an open discussion, "<k> in progress of <n> issues" (look and
place: [spec 153](../153-monitoring-lanes-tab/spec.md) section 3.5):

- **Every linked issue is there**: open, done, diss and archived. The row reads
  `GET /v1/view/issues?discussion=<task_id>&include_archived=1` with no
  `limit`, so one answer holds them all, never a page. Deleted issues are never
  listed. A discussion no issue links shows no row.
- **Archived chips come last** in Done, each with the word **Archived**
  (`issues.archived_badge`) in the chip, its `aria-label` and its hover text;
  the dashed border is only an addition. A click opens the archived issue.
- **The counts**: `n` is all of them, archived ones too; `k` is those with
  status `wip` that are not archived. One `wip` and 8 archived read
  "1 in progress of 9 issues"; three archived ones "0 in progress of 3 issues".
- **Opened, three groups**, each with its heading and count, in this order. An
  empty group is not drawn, and the three counts always add up to `n`:

  | group | holds |
  |---|---|
  | In progress | `wip` |
  | Not finished | `eval`, `todo`, `blocked`, `onhold`, `qas` and any status not named in this table |
  | Done | `done`, `diss` and every archived issue, whatever its status |

- **Closed each time a discussion is opened** (SPL-9810, owner HUM-10, t1
  88cf7e74 msg a0c67034: "now when one opens a discussion the issues progress
  section opens as well, but it should be closed when one opens the topic by
  default"): from the list, by a link, by Back or Forward, after a reload. A
  click, Enter or Space opens it, another closes it; a new message, a
  reconnect or a switch of the browser tab leaves it as it is. Nothing is
  stored: a value an older version kept (`spool.issue-chips-open.<hum>`) has no
  effect. A discussion closed and clicked again at once opens and stays open:
  the late drop of `?topic=` is cancelled (`useTopicRoute.ts`).
- The folded line is one line at every width and in every language.
- **A failed read is tried again** after 1, 2, 4 and 8 s, then once each time
  the connection returns or the page becomes visible. It never empties a row
  the same discussion already shows, and an answer for a discussion no longer
  open is dropped.
- The hub's list without `include_archived` answers as before, and the mock hub
  follows the same filter (`utils/issues.mjs`).
- Code: `csi-spl-wui/src/components/TopicIssueChips.vue`,
  `utils/issue-chips-fold.mjs` (`chipsOf`, `chipGroups`, `chipsSummary`),
  `utils/issue-chips-read.mjs` (`chipsReader`). Tests:
  `tests/unit/issue-chips-fold.test.mjs`, `tests/unit/issue-chips-read.test.mjs`,
  `tests/e2e/topic-issue-row-archived.test.mjs`.

## MVP now / next

- **Now**: FR-001..FR-013.
- **Specified, not built**: FR-014, the epic panel's order, sort and filter
  (build rows T017).
- **Next**: sub-issue UI, several teams / prefixes per tenant, cycles and
  projects, bulk select (`X`), an undelete in the UI, archive, an activity history per issue,
  `is:issue` in the omnibox (with the search lane, CLE-34992).

## Discussion space (SPL-68)

Owner, 2026-09-26: "the tasks channel should be removed - issues should be
used for it".

Until hub 0.7.2 an issue's discussion was a topic in `#tasks`, a default
channel. `#tasks` is gone; the discussion is stored under the reserved
channel id `issues` (`store.ChannelIssues`), which is NOT a channel:

| rule | how |
|---|---|
| listed since SPL-9231 | still no `channels` row; `GET /v1/view/channels` shows it as the default #issues (section "The default #issues channel" below); every other list (search, settings, hours) still drops it |
| never created | `CreateChannel` refuses it (`ChannelReserved`), and rdb 0050 adds `CHECK (channel_id NOT IN ('issues', 'tasks'))`, like `general` |
| readable | by every member of the tenant, exactly as the issue list is (topics.read): the read doors treat it as public (`store.PublicChannels`), so who may read the issue may read its thread |
| writable | a browser `send` with the issue's `task_id` and `channel` `issues` (the hub knows the id without a row); an agent comments through the `issue` frame, never by posting a box envelope into it (no agent is a member) |
| out of the other lists | `TopicQuery.NoIssues` still hides the topic from every list but `GET /v1/view/topics?channel=issues` (§7 of issues-v1; SPL-9231) |

The retired id `tasks` stays public, hidden and reserved in the hub so a hub
could roll before the data moved. rdb `0050_issue_channel_replaces_tasks.sql`
then moved every issue topic's messages (task or parent task = an issue's
`task_id`) to `issues`, moved every other `#tasks` message to `#lobby` (all of
them were live-proof artefacts, measured per env before writing it), dropped
`tasks` from the tenant seed trigger and deleted every tenant's `#tasks` row.

Live proof, 2026-09-26 (hub 0.7.2 d33f8a0d, WUI d33f8a0d, rdb 0050 applied
dev 09:28Z / prd 09:30Z; n = 1 per env):

| check | dev t1 | prd e2e |
|---|---|---|
| `tasks-gone-live.proof.mjs`: hub channel list and sidebar show neither `tasks` nor `issues` | PASS | PASS |
| an issue commented BEFORE the move shows every comment (dev SPL-7, 2; prd SPL-2, 1) | PASS | PASS |
| a new comment from the right pane is signed into `issues` | PASS | PASS |
| stored `messages.channel` of those comments (do_spl_db_query by msg_id) | `issues` x3 | `issues` x2 |
| `issues-live.proof.mjs` (create in the UI, edit, live second tab, comment, reload, deep link) | 12/12 (SPL-11) | 12/12 (SPL-6) |
| a new tenant is seeded lobby, alerts, feedback only (`do_spl_tenant_create`, throwaway `spl68-093728`) | PASS | - |
| `tasks` rows left in `channels` / `messages`, any tenant | 0 / 0 | 0 / 0 |

prd t1 is the owner's tenant and gets no scripted sign-in; its data checks are
the SQL rows above (0 `tasks`, 22 messages under `issues`). A signed envelope
keeps the channel it was signed with, so a comment from before the move still
reads `tasks` in the topic read's `env`; the stored channel, which the read
door uses, is `issues`, and the WUI treats both as the issue channel.

## The default #issues channel (SPL-9231)

Owner HUM-10, t1 d32137c3, 2026-12-23: "we need to have the default #issues
channel, which will contain the discussions of all of the issues - so that
whenever an issue is opened the <<issue-id>> <<issue-title>> will become the
opening msg of a new topic in that channel" (9b835e0a), "they will be using
the same data" (a86d39f1), each title links to the other side (d649bfbd),
"each generated issue discussion must have 1..1 issue and each issue must
have 1..1 generated issue" (191868d8).

It changes the "never listed" and "out of lists" rows of the Discussion
space above; every other row of it stands. The data does not move: a topic
of #issues IS the issue's `task_id` topic, its comments the messages stored
under `issues`. No copy, no sync job, no second table.

### Contract (hub; the WUI lane builds from it)

| surface | answer |
|---|---|
| `GET /v1/view/channels` | one more row, ordered as every row (newest activity first): `channel` `issues`, `name` `issues`, `default` true, `created_by` `hub`, `count` / `last_ts` / `last_cursor` = the comments stored under `issues`, exactly as every channel counts its messages, `unread` always 0, `members.agents` and `members.boxes` 0, `members.posters` = the distinct comment authors. Counted from comments, not issues, on purpose: the channel list's change stamp moves on a message under `issues` and never on an issues row (rdb 0196), so a count of issues would read stale behind a 304 |
| `GET /v1/view/topics?channel=issues` | one row per live issue, an issue with no comment included, newest activity first; activity = the later of the issue's `updated_at` and its newest comment. Paged in SQL by `before=<next>` and `limit=` as every topic list. `since=` answers the full page (`delta` false); `per_topic=` (1..50) is accepted and ignored: the same rows, no inline `messages` (SPL-9307; the web page sends it on every channel read), and a bad value is 400 `bad_json` as on every channel; `dm=`, `peer=`, `tag=`, `agent=`, `dm_counts=`, `roots=false` are refused with 400 `bad_query` on this channel |
| that row | `task_id` = `issues.task_id`; `channel` `issues`; `subject` = `<KEY> <title>`; `first_ts` = the issue's `created_at`; `last_ts` = the activity above; `count` = its comments + 1 (the opening); `participants` = the creator first, then the comment authors; NEW `issue_key` (e.g. `SPL-12`) and `issue_title` |
| `GET /v1/view/topics/{task_id}` of an issue's topic | the messages are the comments, as today. NEW on a read that is not an `after=` poll: `issue` = `{key, title, status, created_by, created_at}` and `opening` = `{text, from, ts}`, where `text` = `<KEY> <title>`, `from` = the creator, `ts` = `created_at`. The WUI shows `opening` as the topic's first message. It is DERIVED from the issue row at each read and never stored: a rename shows at the next read. It has no msg_id: it takes no edit, reaction, file or move |
| issue rows (`GET /v1/view/issues`, `/v1/view/issues/{ref}`, every issue object) | unchanged: `task_id` and `channel` (`issues`) are already on every issue object, so the issue links to its topic with no second request |
| a post in an issue's topic | a browser `send` with `channel` `issues` and the issue's `task_id` is a comment, unchanged: same row, same live frames, edits, files and reactions, same write right |
| a post that would START a topic in #issues | refused, 409 `issue_topic_needs_issue`, "a topic in #issues is an issue's discussion: open an issue instead": a browser send whose `task_id` is no issue's `task_id` (a new topic included), a message move into `issues` (already refused), the file door, an agent or box envelope tagged `issues`. An agent still comments through the `issue` frame |
| channel doors | `issues` still cannot be created, renamed, archived, deleted, joined or given agents (the reserved-id checks stand). `tasks` stays hidden |
| reading | unchanged: who may read an issue reads its topic (topics.read on the tenant). A `channel_guest`, a demo user and #public gain nothing |
| delivery | unchanged: listing the channel sends nothing to any agent seat or dispatcher, rings nobody and its `unread` stays 0. Since SPL-9453 (owner HUM-10, t1 9ae1bc6e: "only those which are tagging directly the person to answer something") a comment counts as unread for a reader only when its text tags them, `@<their id>`, and they have not read it: the hub counts it in the Flow keys `ch:issues` and `t:<task_id>` ([flow-v1](../062-flow-per-user-counts/contracts/flow-v1.md) section 2), which the row, the rail, the tab title and the card's `<new>` read ([079](../079-unread-on-the-row/spec.md) FR-014). A tag of someone else, of a group or of the channel, a comment on an issue they hold, a line only addressed to them and an agent's status line never count. The flow, the box archive, the tail counts and the file door keep skipping `issues` |
| archive / delete of an issue | its topic leaves the #issues list with it (only live issues are listed), as the issue leaves the issue list; the comments are kept or removed exactly as today |
| the selection bar in #issues (SPL-9430, WUI only) | an #issues card is ticked as any topic card (owner HUM-10, t1 3d115ea5, msg 98f26e83). The bar's Archive and Delete run on the issue (`archiveIssue` / `deleteIssue` with `cascade`, the Issues list's calls and rights), so the topic goes with it; Copy link, Mark as read and AI actions run as on any topic (no Re-incarnate while only issue discussions are ticked); Multicast, Pause and Free up leave issue discussions out, counted as skipped. "Select all N matching" pages `GET /v1/view/topics?channel=issues` (200 a read, at most 100 reads). The hub is unchanged: spec 186 7.1.6 "Issue discussions" |
| one to one | `issues.task_id` NOT NULL and UNIQUE (tenant_id, task_id) (rdb 0047) stay. A link (`issue_discussions`, rdb 0194) never makes a second generated topic and never changes the first |

### Each place that skipped `issues`, decided one by one

| place (csi-spl-api/src/go/spool-hub-api) | decision |
|---|---|
| `store.ChannelHidden` / `hiddenChannels` | stays: `issues` is still no `channels` row; only `ViewChannelStatsIssues` (the channel list of `GET /v1/view/channels`) adds its row |
| `store/channels_postgres.go` `result`, `channels_memory.go` `visibleChannelStatsLocked` | changed: keep the #issues row when asked, `unread` 0 |
| `store/channels_postgres.go` `hiddenUnreadRead` (`um` skips `$8`) | stays: the row's unread is 0 anyway |
| `store.ChannelReserved`, `CreateChannel`, rdb 0050's CHECK, archive, delete, members, agents, box pins | stay: #issues cannot be created, renamed, archived, deleted, joined or given agents |
| `store.ChannelPublic`, `PublicChannels` (read doors) | stay: every member who passes the view door reads every issue's topic, as the issue list |
| `TopicQuery.NoIssues` (`handleViewTopics`, `topic_select.go`) | stays for the unfiltered list and the select phase; `channel=issues` takes its own path (`listIssueTopics`) |
| `store/flow.go`, `flow_postgres.go` (the flow) | stays: a comment is never a card in any feed |
| `hub/tail_count_door.go`, `box_archive.go`, `notes_agent.go`, `join_token_channels.go` | stay: agents are not members of #issues and comment through the `issue` frame; nothing is delivered to an agent seat or a dispatcher |
| `store/file_door.go`, `channels_postgres.go` file carriers | stay: the file door is a read door and starts no topic; a file rides on a send, which passes `checkTags` |
| `hub/message_move.go` `targetChannel` (both movers) | changed: a move into `issues` answers 409 `issue_topic_needs_issue` (it was a 404 `unknown_channel`, which read wrong once #issues is listed) |
| `hub/channels.go` `checkTags` (browser send and box send) | changed: a post tagged `issues` whose `task_id` no issue ever had answers 409 `issue_topic_needs_issue`; a box post on an issue's topic is still refused as before (no agent is a member) |

### Tests

`internal/hub/issue_channel_test.go`, one per point of the lane brief
(memory and Postgres): `TestIssuesChannelListedAsDefault`,
`TestIssuesChannelTopicPerIssuePaged`, `TestIssuesChannelOpeningDerived`,
`TestIssuesChannelPostIsComment`, `TestIssuesChannelGuestGainsNothing`,
`TestIssuesChannelNeverUnread`, `TestIssuesChannelArchiveDelete`,
`TestIssuesChannelNoTopicWithoutIssue`, `TestIssuesChannelLinksBothWays`.
Code: `internal/hub/issue_channel.go`, `internal/store/issue_channel.go`.

## Reviewer (SPL-7177)

Owner HUM-10, csitea owner topic 283e1d2c, msg 42d8973b (answer A to poll
673e4400): "Yes: add a reviewer field to every issue, set when the review is
queued". The assignee is the lane that builds; the reviewer is the R7 seat
that reviews it, or a member.

**A member can be the reviewer** (SPL-9229). Owner HUM-10, csitea topic
8ad139df, 2026-12-23: "Change the reviewer to be me in this issue the assignee
to be that agent" (msg cba032c8), "HUMANS MUST be able to be the reviewers of
issues" (msg 25d38f55). It replaces the first rule of this section, that the
reviewer is a seat and never a person:

- **Who**: a member `HUM-<n>` of the issue's own workspace, by the same check
  as the assignee (`issueMember`, `internal/hub/issues.go`). A member of
  another workspace, an unknown id, a guest `GST-*` or a member at a box is
  `bad_reviewer` 400.
- **What they get** is what a member assignee gets, by the same code: the Flow
  watch on the issue's topic (`flowWatchPeopleSQL`), the `unopened` mark until
  they open the issue, and its place in the Issues tab's count and the
  **Unread** list (both read `?mine=1`: the caller is the assignee or the
  reviewer).
- **An R7 seat never replaces a member**: the seat's write (below) reads the
  issue first and leaves a member reviewer in place, one INFO line; an issue
  it cannot read is not written. A set by hand (the WUI, `spool issue update
  --reviewer`, `do_spl_issue_reviewer_set`) replaces anyone.
- **WUI**: the Reviewer picker and filter list the members beside the agents.

- **Stored**: `issues.reviewer` (rdb 0347), NULL = none, read as `""`. One
  agent id in the new grammar, bare (`a-336`) or `<ID>@<box>`
  (`a-336@<box>`), or one member id (`HUM-10`, rdb 0422). A legacy id or a
  malformed box is refused: `bad_reviewer` 400 at the hub,
  `issues_reviewer_check` in the database.
- **Never a roster check, never a fallback**: an agent id is stored as given. A
  queued R7 seat is set before its agent announces, so an id no roster knows
  yet is accepted; the hub never substitutes the caller or a desk for it (the
  assignee's `bad_assignee` fallback to the placing desk is not repeated).
- **Only the current one**: a new round's seat replaces the reviewer; every
  earlier one is a `changed reviewer old -> new` row of the issue history
  (rdb 0181's trigger, extended by 0347).
- **Who sets it** (SPL-7202, row 2): an R7 seat, a `SPAWN_PLACE` slug
  ending in `-reviewer` or `-r7` (a bare `-review` is none: most are language
  reviews; a `-panel-seat` is none: several sit on one issue), sets the reviewer of the key on its brief's `Issue:`
  line, through `spool issue update --ref <KEY> --reviewer <value>` from the
  lease's desk (`spl_spawn_reviewer_set`, `csi-spl-orc/src/bash/run/spl-spawn-placed.func.sh`):
  - `do_spl_spawn_enqueue` writes the seat's slug as a placeholder. The hub
    takes no slug, so it answers `bad_reviewer`: one INFO line,
    the reviewer left as it is, the ask queued anyway.
  - the placement (the placer's launch and `do_spl_spawn_placed`) writes the
    placed agent `<ID>@<box>`. Both keep a member reviewer (SPL-9229): the
    write passes `ISSUE_REVIEWER_KEEP_MEMBER=1` when it re-runs as the desk's
    owner.
  - It never writes the desk and never clears: a refused or failed write is
    one line, the reviewer stays, and the queue and the placement go on. The
    live write is killed after `LI_HUB_TIMEOUT` (default 20) seconds (rc 124,
    one `timed out after <n>s` line, every time), so a
    stalled hub never stalls the placer's tick. A
    review FAIL changes nothing. A seat whose brief has no `Issue:` line sets
    nothing (one WARN).
  - A desk that moved under another user (spec 069 8.4): the write re-runs
    once as that desk's owner, `do_spl_issue_reviewer_set` through
    `spl_desk_action_hop` (SPL-7251), the way the placer's epic reopen does.
    The placer cron runs as the box user and the desk is 0700 under the
    agent user, so before it every R7 write there said "FATAL no seated
    desk" and the reviewer stayed empty.
  The WUI column is row 3; row 1 shipped the field.
- **API** ([issues-v1](contracts/issues-v1.md) sections 2 to 4):
  `reviewer` on every issue object, in the create and patch body (`""`
  clears), and the list filter `reviewer=<id>,..|none`. `spool issue
  create|update --reviewer <id>` and `spool issue list --reviewer <id>|none`;
  the MCP `spool_issue` passes `issue.reviewer` and `query` through.
- Tests: `internal/store/issue_reviewer_test.go` (memory and Postgres, and
  the column's CHECK), `internal/hub/issue_reviewer_test.go`,
  `cmd/spool/issue_test.go` (csi-spl-api/src/go/spool-hub-api).

## Data

rdb `0047_issues.sql`: `issue_counters`, `issue_labels`, `issues`; RLS in the
0021 fail-closed form plus the operator policy on all three. Applied to dev
and prd with `do_spl_db_bootstrap` before any hub that reads them rolled.

Every issue links to one or more discussions (rdb 0194); one with no other
links its workspace's "Issue backlog" topic, t1 included since rdb 0310
(SPL-6212): [issues-v1](contracts/issues-v1.md) section 2.2.

## Changing a workspace's prefix (SPL-3570)

A key shows the workspace's CURRENT prefix (`issue_counters.prefix`), so a
prefix change (csitea `SPL` -> `CSI`, owner HUM-10, csitea topic 26a21b5a)
renames every key in the Issues view at once. The text written before it,
messages, issue titles, descriptions and the 11 fields of spec 135 section
14.1 (SPL-9355), workspace docs, still says
`SPL-n`, and t1 uses `SPL` for its own numbers: csitea's old `SPL-44` and
t1's `SPL-44` are different issues. A blind replace would break every t1
reference.

`cd csi-spl-orc && ENV=prd TENANT_ID=csitea ./run -a do_spl_issue_ref_scan`
reads all of it (one READ ONLY transaction, the env's service account) and
sorts each old key into one of three classes, rules in
`csi-spl-orc/src/bash/scripts/issue-ref-scan.py`:

| class | when | reasons |
|---|---|---|
| rewrite | the key is the workspace's own | `link` (an issues link on its own host, or its markdown label, n within the workspace's counter), `named` (the line names the workspace), `plain` (a live number, and no key above the workspace's range in that text) |
| keep | not the workspace's | `other-link` (an issues link on another host), `foreign-link` (an issues link on its own host, n above the counter: rewritten it would be a dead link, SPL-5073; every one is listed), `not-ours` (n above the workspace's counter) |
| ambiguous | listed apart, never rewritten | `mixed` (the text also holds a t1-range key), `names-other` (t1, the spool-hub project, "on dev"), `commit` (a commit scope or `Closes:` trailer), `deleted` |
| archived | a would-be rewrite key in the title, description or a field of an archived or deleted issue: listed apart, never in the plan | the hub's update path finds only live issues and answers `not_found` (csitea CSI-20, SPL-3821) |

It prints the counts per source, samples per class and every ambiguous, archived and foreign-link hit,
and writes a plan (ids and offsets, no text) for a writer. It writes nothing:
the owner OKs the scan before anything is changed, and the change then goes
through the hub's own edit paths (a message edit keeps its revision), never
raw SQL. Test: `csi-spl-orc/src/bash/tests/spl-issue-ref-scan.tst.sh`.

### The writer (SPL-3821)

After the owner's OK (csitea topic 26a21b5a, msg 642a2179: rewrite the
plan, leave the ambiguous ones),
`ENV=prd TENANT_ID=csitea SCAN_PLAN=<plan> ./run -a do_spl_issue_ref_rewrite`
re-reads each planned field's current text (READ ONLY), re-checks every key
at its offset, prints before/after per key and routes the field
(`csi-spl-orc/src/bash/scripts/issue-ref-rewrite.py`):

| route | the field | with DRY_RUN=0 |
|---|---|---|
| edit | a message this host's desk box sent | `do_spl_desk_edit` as its author; the hub keeps the old body as a revision |
| issue | an issue title, description or field | `spool issue update` as `ISSUE_AGENT`, each field by its own flag, only when it is set; a description goes out with the issue's set fields, so that the hub does not copy a renamed old line over a newer field (spec 135 section 14.4, rule 2); an agent this box's desk announces, else the hub refuses `from_not_announced` |
| other-box | a message another live desk box sent | nothing: run the action on that box |
| human | a message typed in the WUI (`box-wui`) | nothing: its author, the owner or an admin edits it in the WUI |
| no-pin | a message from a box whose pin is revoked | nothing: no box can re-sign it |
| done / stale / gone | already new / changed since the scan / deleted | skipped; scan again for stale |
| archived | an archived or deleted issue | nothing: its keys stay (the owner's choice for csitea's CSI-20, archived on 2026-10-12) |

Only the planned keys change; every other byte stays. A plan holding a key
above the workspace's `last_number` is refused whole (exit 2, SPL-5073). Dry run unless
`DRY_RUN=0`. Test: `csi-spl-orc/src/bash/tests/spl-issue-ref-rewrite.tst.sh`.

## Done by a landing on a customer's work branch (SPL-10300)

`LANE_ISSUE_OP=end LANE_ISSUE_STATUS=done LANE_LANDED_REPO=<name>
LANE_LANDED_SHA=<sha>` (`do_spl_lane_issue`) takes a sha on the repo's
`origin/<trunk>`. Customer work can land on a long-lived work branch, so the
repo's OWN row may name more branches that count as landed:

```yaml
env:
  box:
    landed_repos:
      - {name: <name>, src_dir: <absolute path of its clone on this box>, trunk: <trunk>, box: <box tag>, branches: [<work branch>]}
```

- The row is one of the box-side `$SPOOL_ROOT/landed-repos.yaml` (never in
  git, so it may name a customer's repo) or of cnf `env.box.landed_repos`. The
  workspace box map (`workspace-repos.tsv`) has no such field.
- A box-side row is `github: <owner>/<repo>`, or `src_dir` for a git host that
  is not GitHub. The box-side file must be owned by root or the spool root's
  owner and not be group- or other-writable, else it adds no row.
- The branch comes from the row only; a lane cannot pass one. The trunk is
  read first, then the branches in order, each fetched by name: a branch gone
  on origin does not count, though the clone may still hold its old ref.
- The issue's comment names the branch (`landed in a workspace repo <sha> on
  origin/<branch>`); for a box-side row never the repo.
- No `branches`: a sha that is only on a branch is refused, as before. The
  done-claim check and the **Live** proof read the trunk only.
- The check runs where the clone is and its git host answers; a box that
  cannot reach that host refuses (`cannot fetch`).

Test: `csi-spl-orc/src/bash/tests/spl-lane-issue.tst.sh`.

<!-- version: 0.12.3 · updated: 2026-12-31 · last-edit: 2026-12-31T19:36:00Z -->

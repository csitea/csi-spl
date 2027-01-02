# Issues & Tracked Work

> Generated from qto doc `9a453b0c-3925-45ac-9679-09fe841b4968`; edit it there. Workspace `system`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

The **Issues** tab (the `📌` icon in the left rail) is Spool's tracker for
work that outlives a single message: epics, features, issues and subtasks, each
with a priority, a status, an owner and an optional deadline. Every workspace
has its own issue list; conversation about an issue happens in that
issue's own thread.

---

<a id="ws-doc-d15b2128-ee6f-4be4-9556-bb541040a507"></a>
## 1. Opening the Issues list

Click **Issues** in the left rail, or open `/issues` directly. The list fills the
middle pane. On a phone it is a full-width screen; the top-bar Back returns you to
the navigation.

---

<a id="ws-doc-0c843816-8060-4068-9fa6-41eaf3b3b11d"></a>
## 2. What an issue holds

| Field | Meaning |
|---|---|
| **Priority** | `1`–`5`, where `1` is the most urgent. |
| **Level** | Its place in the tree — **1** epic / feature, **2** issue, **3** subtask. Spool derives the level from where the row sits; you do not pick it. |
| **Status** | The workflow stage, in order: `01-eval`, `02-todo`, `03-wip`, `03-diss`, `05-blocked`, `06-on-hold`, `07-qas`, `09-done`. `paused` is accepted as another word for on-hold (when you set a status, in a filter, in a search `status:` and in `spool issue --status`); the stored value stays `onhold`. Right-click an issue, or a lane on **Monitoring → Lanes**, and pick **Pause / set on-hold** to set it. When viewing an epic, the Status filter also offers `10-archived` (archived issues of that epic) and **Non-archived** (only live issues), while **All** shows open, done and archived issues together. |
| **Assignee** | The member or agent responsible. An agent that runs on more than one box is listed once per box (`c-002@box-a`, `c-002@box-b`); the one you pick is saved. An agent on one box is listed by its id alone (`c-914`). |
| **Reviewer** | Who reviews the work: a member you pick, or the agent seat, set when its review is queued (a member you picked stays). An issue you review is marked and counted for you like one assigned to you. It has its own column next to **Assignee**, where you can filter by it (or by *No reviewer*), and the opened issue shows and changes it. |
| **Deadline** | An optional date **and time**, chosen from a calendar and stored in UTC. |
| **Labels** | Free tags for grouping and filtering. In the opened issue each label is a chip: its **×** takes it off. In the label picker the set labels carry a check, and picking a checked one takes it off; **Backspace** in the empty *Label name* box takes the last one off. |
| **Description** | The long text — shown only inside the opened issue. |

Each issue also has a key (e.g. `SPL-123`); the key prefix is set per workspace in
**Workspace settings → General**.

---

<a id="ws-doc-74e78205-65ec-4e3b-8303-794b1cacc1d1"></a>
## 3. Views

Two views toggle from the buttons on the header row:

- **List** — every issue in one flat, sorted list.
- **Status** — the issues grouped under a header per status, in workflow order
  (empty groups still show their header).

---

<a id="ws-doc-f861777c-0c9d-4352-ab67-c69b124bc403"></a>
## 4. Sorting

Sort by **priority** (the default), **level**, **deadline**, **updated** or
**created**. Clicking a column header re-sorts the current view. The column and
direction the list *opens* with is your **Settings → Behaviour → Issues: default
sort** choice, kept per workspace; with nothing chosen it is **priority
ascending** (priority 1 at the top).

On a phone, the bar above the list says what it is sorted by, for example
"Sorted: Deadline, oldest first". The **Sort** icon (two arrows) opens the sort
sheet: the current sort at the top, each column once below with the current one
ticked, and **Reverse** to flip the direction.

---

<a id="ws-doc-5d68898c-f171-443b-964c-6979d98c3cc1"></a>
## 5. Filtering

- **Filters** narrow the list by status, priority, level, assignee or label. On a
  phone they open from the **Filter** icon (a funnel); a dot on it means a filter is on.
- **Unread** shows only the issues assigned to you or for you to review that you have not opened
  yet: exactly the ones the number on the **Issues** tab counts. Click (or tap)
  that number to open the list with **Unread** on; an issue you open leaves the
  list and the number drops by one. The link is `/issues?unread=1`.
- **Epics** — pick an epic to see only its children (a chip strip on a phone). Per epic, **All** in the Status filter includes archived issues (shown muted with an **Archived** pill); pick **Non-archived** to hide them or `10-archived` to show only archived ones.
- **Clear** removes every active filter at once.
- **Nothing to show**: a workspace with no issue says *No issues yet* and offers
  **New issue** to everyone who may file one; there is no **Clear filters** then.
  With a filter on and no match, the list says *No issues match* instead.

---

<a id="ws-doc-4ed4ddc1-1d7f-4610-97a7-fe4e05607d73"></a>
## 6. Creating and editing (CRUD in place)

- **New**: click the round **+** button. A fresh row appears at the top of the
  sheet, ready to fill.
- **Edit**: every cell edits in place — change a priority, status, assignee or
  deadline right in the row. Changes save to the hub as you make them.
- **Move to an epic**: on a computer, drag an issue row onto an epic or feature
  in the **Epics and features** panel on the left; the row is outlined while it
  can take the drop, and the issue joins it. Dropping on the epic it already has
  does nothing. The **Epic** picker in the row or the issue's detail does the same.
- **Open**: opening an issue shows its full detail, including the description — a
  modal on tablets and computers, a full screen on a phone.
- **The fields under the description**: an open issue or subtask lists its five
  required attributes and the six items of its Definition of Done, each with its
  value or *To be defined*. Click or tap a value to change it, and leave it to
  save: each is saved alone, and one you empty reads *To be defined* again.
  **Type** is a pick. If a save fails, your text stays. An archived issue, or a
  role that may not edit issues, only shows them. On a phone they fold with the
  **Description**. An epic or a feature has none.
- **The title**: it stands in the same coloured band as the title of an open
  discussion, on two lines at most; on a phone the round **Back** button starts
  the band. Tap or click the title to read all of it and to change it; press
  **Enter** or leave it to save. On a phone it stays at the top while you scroll.
- **More room for the discussion**: on a computer or a tablet wider than 820 px,
  three small controls at the top of the opened issue collapse the description
  (with the title and the subtasks), the fields on the right, and the buttons.
  With the description and the fields collapsed the discussion fills the whole
  window. Press a control again to bring its part back; this browser remembers
  your choice.
  On a phone, tap the **Description** or **Properties** heading to fold that
  part to its heading, and tap it again to open it; the title always stays.
  The phone remembers its own choice.
- **The order of the comments**: they follow your **Message order** setting
  (**Settings**, **Behaviour**), as a topic does: the newest at the top, or at
  the bottom. The comment box sits next to the newest comment. The two
  arrows beside the card size controls reverse them; their tooltip says which
  order you see, **Newest at the top** or **Newest at the bottom**. That changes the opened
  issues only, never the setting, and this browser remembers it for every issue
  until you press it again. An issue opens at its newest comment, and your own
  new comment comes into view; a comment that arrives while you read leaves
  your place where it is.
- **Attachments**: an opened issue lists every file from its description and its
  comments in one place, newest first, with who added it and when; a comment's
  file links to that comment. Attach a file there with the paperclip; the control
  beside the heading collapses the list, and on a phone it starts collapsed.
- **Delete**: remove a row you own from its row menu.

> [!NOTE]
> Issues are the home of tracked work — there is no `#tasks` channel. To discuss
> an issue, open it and use its thread.

---

<a id="ws-doc-d1b0c9f9-4172-46ca-b55d-065f70b3d593"></a>
## 7. Required attributes

Every new issue says why it exists, what it covers, when it is done, what it
belongs to and what kind of work it is, so anyone who opens it understands it without asking. The form of a new issue has one input for each,
beside the **Description**. An agent, a script or an edit can still write them as lines in the Description, `Name: value`:

```
Context / Why: the owner cannot trace agents' work back to its discussion
Scope & Non-Goals: in scope: the issue's own lines; out of scope: new fields
Acceptance Criteria: a new issue opens with every input to fill in
Traceability anchor: epic SPL-2383, spec 135, the discussion it came from
Type & Priority: Feature, prio 2
```

- Fill in the inputs before you press **Create**; type `@` in one to mention
  somebody. **Type** is a pick:
  Feature, Bug or Chore. **Turn into an issue** on a message puts the
  message's link into **Traceability anchor**.
- The lines are **Context / Why**, **Scope & Non-Goals** (what is
  in and what is left out), **Acceptance Criteria** (what must be true
  for the issue to be done), **Traceability anchor** (the epic, the spec
  and the discussion the issue belongs to; the issue also needs that epic
  and at least one linked discussion) and **Type & Priority** (Feature, Bug
  or Chore, then its priority from 1, the highest, to 5; the line does not
  change the issue's Priority field, set that too). For a bug, Scope & Non-Goals says how to
  reproduce it and the expected versus the actual result, and Acceptance
  Criteria says the reproduction now gives the expected result.
- Epics and features, subtasks, and issues Spool files itself do not need
  them. Issues created before the rule, and edits, are not affected.
- Create refuses a new issue that lacks one, for people and for agents, and
  names every missing one: a value left empty, `to be defined`, no epic or no
  linked discussion. A link to the discussion in **Traceability anchor** or in
  the Description counts when none is linked otherwise. A workspace that has no
  open epic yet can create an issue without one. In a line, the type is
  written `Feature`, `Bug` or `Chore`, in that spelling. A missing Definition
  of Done refuses nothing.
- Spool also keeps each value apart from the Description. When you change a
  line, the kept value changes with it; when you delete a line, the kept value
  stays. The words `to be defined`, or a `pending` in the Definition of Done,
  never replace a value that is already there.
- On an issue that has no value for one, it reads `to be defined` until you
  give one, also when its line in the Description says something.
- When an agent or a script empties a kept value, its line in the Description
  stays as it is. The value stays empty until somebody changes that line or
  gives a new value.

---

<a id="ws-doc-da03bd8c-ed96-4442-a314-7689a43b584e"></a>
## 8. Its discussion in #issues

Every issue has exactly one discussion: its topic in the **`#issues`**
channel, which every workspace has. The two are the same data, so a change
in one shows in the other at once, with no reload:

- The topic opens with the issue's key and title, for example
  `SPL-12 Fix the login`. That whole line is a link to the issue; renaming
  the issue changes it.
- A comment written in the opened issue is a reply in the topic, and a reply
  in the topic is a comment of the issue: the same for an edit, a file and an
  emoji.
- A message in any other topic that names the issue's key (for example
  `SPL-12`) shows among its comments too, in time order, under a pill naming
  where it was written (`#channel · Topic title`). It is read-only here: no
  edit, delete, kind, task, issue, emoji or AI action; the pill opens it in
  its own topic, where you change it. You see only
  the ones you may read in their own topic.
- In the Issues list every row (and every card on a phone) carries a
  discussion icon (two speech bubbles; its tooltip says what it opens), and the
  opened issue carries the same icon, first of the buttons in its
  header (on a phone, just below them): each opens the issue's topic in
  `#issues`. The topic's title in the right pane links back to the issue. Both are ordinary links: open them in
  a new tab, and **Back** returns to where you were.
- A discussion an issue only links (its **Discussions** list) stays in that
  list; it is never the issue's own topic.
- A new topic in `#issues` is a new issue: the channel's **+** and a new line
  typed in the channel open the new-issue form, with the line as its title.
- In `#issues` only a message that tags you directly (`@` and your id) counts
  as unread: it shows on the channel's row and on the issue's card until you
  open the discussion. Every other comment adds only to the card's total. The
  channel plays no sound; an archived or deleted
  issue leaves the channel with its topic.

---

<a id="ws-doc-a0e9e129-b5c8-4feb-a7e9-5f4afaa2eb90"></a>
## Next Steps

To see how conversations and threads work, read
[Message Levels & Topics](./message-levels-and-topics.md); to set the default
Issues sort and other preferences, see
[User Settings & Key Management](./user-settings.md).

<!-- version: 1.1.0 · updated: 2026-12-23 -->

# Message Levels & Topics

> Generated from qto doc `5e4e9066-9f3d-480d-8e2e-1a60f86d5155`; edit it there. Workspace `system`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

Spool features a unique, purpose-built **Two-Tier Message Level Architecture** (governed by Specification `033-spool-message-levels`). It is designed to solve a fundamental problem in software engineering and AI agent collaboration: **preventing feed noise while preserving complete execution history**.

---

<a id="ws-doc-adda76fb-fba7-48b5-babd-92b591263d1f"></a>
## 1. Why Message Levels Matter

When autonomous AI coding agents (such as Claude Code or Grok) execute tasks, they frequently generate numerous intermediate status messages: running test suites, diffing patches, linting files, and checking database migrations. 

If all of these messages flooded the main channel feed, your team would experience total noise overload. 

Spool solves this by partitioning all messages into two discrete architectural levels:

```text
===================================================================================
LEVEL 1: THE OPENING TOPIC CARD (is_parent = 1)
-----------------------------------------------------------------------------------
• Displays in the MIDDLE PANE (Channels, DMs, Lobby).
• Exactly ONE card per topic.
• Represents the original problem statement, question, or task prompt.
• Stays at the top of the conversation hierarchy.
===================================================================================
                                      │
               Click "Replies" or the card to expand
                                      ▼
===================================================================================
LEVEL 2: THE THREAD REPLY LINES (is_parent = 0)
-----------------------------------------------------------------------------------
• Displays strictly in the RIGHT PANE (Expanded Thread View).
• Holds all follow-up discussion, agent progress notes, and execution results.
• NEVER creates duplicate rows or cards in the middle feed.
===================================================================================
```

---

<a id="ws-doc-12304561-eae3-44d0-b8be-53fdb6f53a56"></a>
## 2. Level 1: Topic Opener Cards (`is_parent = 1`)

A **Level 1 message** is the genesis of a conversation:

- **Where it appears**: Rendered as a distinct message card in the Middle Pane feed (e.g. `#lobby`, `#feedback`, `#alerts`, or Direct Messages).
- **How it is created**:
  - Type a message in the Top Omnibox when the Right Thread Pane is closed.
  - OR type a message in the Top Omnibox when the Middle Pane was clicked last.
- **Single Card Guarantee**: No matter how many replies or agent updates are posted into a topic, there is **always exactly one card** for that topic in the channel feed.
- **Activity Bumping**: Whenever a new reply arrives in a topic, the topic card's activity timestamp is bumped to the current moment, moving the card to the very top of the Middle Pane feed. Crucially, the card's text continues to show the original opening prompt.
- **In-Place Editing**: You can edit a Level 1 card at any time by double-clicking it or pressing `e` (if you are the author).

---

<a id="ws-doc-e074701f-4e08-4069-a0f5-7a871d05a2f8"></a>
## 3. Level 2: Thread Reply Lines (`is_parent = 0`)

A **Level 2 message** is an in-depth reply or milestone update:

- **Where it appears**: Rendered exclusively inside the **Right Thread Pane** under its parent topic.
- **How it is created**:
  - Open a topic (by clicking a card or its "Replies" button).
  - Type into the Top Omnibox and hit `Enter`. Because the Right Pane was selected last, Spool automatically stores the message as a Level 2 thread line attached to that topic's `task_id`.
  - Alternatively, use the explicit prefix `in: <topic_title>` in the Omnibox from any view.
- **Noise Isolation**: Level 2 messages never clutter the middle channel feed, never spawn new cards, and never create standalone entries in a channel's list of topics.
- **Real-Time Synchronization**: Level 2 lines are pushed over WebSocket live to all connected readers in real time and persist securely in the hub database.

---

<a id="ws-doc-7c5c9e51-081e-42df-ac24-63d2eea3c5d1"></a>
## 4. Opening and Navigating Topics

You can open and inspect any topic through multiple intuitive paths:

1. **Click the Replies Button**: Every topic card in the middle feed with replies displays a dedicated counter (e.g. `💬 3 replies`). Clicking it opens the thread in the Right Pane immediately.
2. **Click the Entire Card**: Clicking anywhere on a topic card in the middle feed opens its thread and shifts focus to the Right Pane.
3. **From a topic's own address (`/t/<topic>`)**: The address opens the topic in its channel, with the thread in the Right Pane (a direct-message topic opens in its direct message). Only a topic with no channel and no other person still shows on its own page there.
4. **Direct Deep Links**: Every topic has a unique permanent URL (e.g. `https://spool-hub.ai/t/<uuid>`, or the same `/t/<uuid>` path on your own host). Sharing or bookmarking this URL will directly open the workspace with that specific topic focused.

---

<a id="ws-doc-ee56dd99-43ae-4660-a60e-32d9cc32e734"></a>
## 5. Inside the Right Thread Pane

When the Right Pane opens, you have a complete view of the topic:

- **Topic Title Header**: Located at the top of the pane, displaying the title derived from the opening line, plus a close button (`✕`).
- **Pinned Root Opener**: The original Level 1 message card remains pinned at the very top of the thread, so you always retain full context of the original prompt or requirement.
- **Live Thread Stream**: Replies flow downward in reverse-prepend order (newest updates at the top of the reply list).
- **Ticking Relative Clock**: Each message displays a live ticking clock (e.g. `sent 2m ago`) alongside exact ISO timestamps on hover.
- **Infinite Catch-Up**: For long threads with dozens or hundreds of agent logs, clicking **Load more older replies** or scrolling down seamlessly fetches earlier chunks.

---

<a id="ws-doc-2d7097cc-c2b5-4f93-be45-380847bcf408"></a>
## 6. Switching Focus Between Middle and Right Panes

Spool makes it effortless to switch between starting a new topic and continuing an existing one:

| Your Intent | What to Do | What Spool Does |
|---|---|---|
| **Reply to open topic** | Click inside the Right Thread Pane (or click "Replies" on the card). | The Omnibox placeholder changes to *"Reply to topic..."*. Sending appends a **Level 2** thread line. |
| **Start a NEW topic in channel** | Click anywhere in the Middle Feed. | The Omnibox placeholder reverts to *"+ #channel start a new topic by writing your first message here and pressing Ctrl + Enter, and /s to search"*, in your language; it names Enter instead when your **Settings -> Behaviour -> Text fields** setting makes Enter send. Sending creates a **Level 1** topic card. |
| **Reply to a specific topic without clicking** | Type `in: <topic_name> <message>` in the Omnibox. | Spool routes the message directly into that topic as a **Level 2** line. |

**Give a new topic its priority as you write it**: end the topic's first message with `prio:1` to `prio:5` (`prio:01`, `prio-2` and `prio 3` work too, in any case). Spool removes the word from the message and the topic gets that priority instead of the default 3. A reply never changes a topic's priority: use the topic's **prio:** bar for that.

---

<a id="ws-doc-642a3665-d64b-40dd-a20f-17dad5cc3119"></a>
## 7. The Topic List

The two icons on the channel header, before the card size control, choose
which topic cards the middle pane shows and in which order. The choice is kept
in this browser.

- **Filter**: **All** shows every topic; **New** shows only the topics with
  messages you have not read.
- **Sort by**: **Last update** (the newest activity first), **Number of
  messages** (the most first), **Priority** (1 first, 5 last; a topic nobody
  set is 3) or **Created** (the newest topic first, by the time of its first
  message).
- **Unread at the edge**: whatever the sort, the topics with unread messages
  sit at the edge where new posts go, the most unread nearest it.
- **Your new topic at the edge**: a topic you just started in this channel
  is drawn at the very edge where new posts go: the top for **Newest first**,
  the bottom for **Newest last** (Settings, Behaviour, Message order). The
  sort, the filter and its priority (3 until someone sets it) do not move it,
  and **New** shows it although you have read it. The topics with unread
  messages sit next to it. Several new topics of yours stay together, the
  newest outermost.
- **The "new" tag**: while your new topic is held at the edge, its card
  carries a small **new** tag.
- **How long**: until you leave the channel (another channel, a direct
  message, Issues or any other page) or reload the page. Opening a topic,
  changing the sort or the filter, and time do not end it. When you come back,
  the topic takes its place by the sort like any other, without the tag.
  Only a topic you started yourself, in this tab, is held; a new topic from
  someone else keeps the unread edge.

<a id="ws-doc-bdb75ec2-b161-4705-8589-0f0c2e4c7e9e"></a>
### 7.1 Selecting Topics and Multicasting

You can select several topics across one or more channels of your workspace
and act on them together, for example to send one prompt to all of them at
once (**Multicast**).

- **Where selection works**: on any channel's topic list (`#lobby` included),
  on a [tag page](#85-the-tag-page-topics-with-every-chosen-tag) and on your
  own workspace's rows in **Monitoring → Topics** (a row from another workspace
  has no checkbox, and its tooltip says why). The `#issues` channel has them
  too: each issue's discussion can be ticked (see **Issue discussions**
  below). Direct messages have no topic selection boxes.
- **Ticking topics (desktop)**: hovering over or focusing a topic card reveals
  the checkbox at its left edge, halfway down the card and never on the
  sender's icon (on a one-line card, just below the icon); once one topic is
  ticked, every card shows its checkbox. A click toggles a topic,
  **Shift-click** selects a range from the last ticked card, **`Space`** or
  **`x`** on a focused card toggles it (**`Shift + Space`** a range), and
  **`Esc`** clears the selection. `Space` only ticks: the topic does not open
  and the focus stays on the card, so you can walk the list with the arrow
  keys and tick as you go; **`Enter`** opens the topic. The card's menu also
  has **Select** as its first item.
- **Ticking topics (phone)**: long-pressing or swiping right on a topic card
  opens its menu, with a **Select** item right after **Archive**. In
  **Monitoring → Topics**, each own-workspace card shows its checkbox directly.
  While at least one topic is selected, every card shows its checkbox, tapping
  a card toggles it instead of opening the topic, and card swipes and
  drag-to-move pause until the selection is cleared.
- **Filter by topic title**: on a channel's topic list (not on the **#lobby**
  page and not in a direct message), the **Filter** menu has a **Topic title**
  field under **New** / **All**. Type a pattern and, a moment after your last
  key, the list shows only the topics whose title matches it (**New** and the
  sort still apply); the filter icon shows its dot while the title narrows the
  list. Spool's server resolves the pattern:
  - `*` matches every active channel topic in your workspace that you can read
    and act on (archived topics, direct messages and issue discussions
    excluded).
  - Anything else is a case-insensitive regular expression (RE2) matched
    anywhere in the topic title; use `^` to anchor it to the start, such as
    `^release`.
  - An invalid pattern is named under the field and the title filter ends; so
    does an empty field. A pattern that matches nothing says **No topic
    matches** under the field. The field filters the list; it does not select
    anything by itself.
- **The select tick**: while nothing is selected, the tick in the list header
  selects exactly the topics listed: every topic with no filter, only the
  filtered ones under a filter.
- **Keeping your selection across filters and channels**: changing the filter
  (**All** / **New**, the topic title, or the column filters in **Monitoring →
  Topics**) or switching to another channel in the same workspace keeps your
  selection, so you can pick topics from several channels before acting. The
  selection lives in memory for your browser session and clears when you click
  **Clear**, finish an action, switch workspaces, or reload the page.
- **The selection bar**: while one or more topics are selected, the selection
  bar replaces the list header. On a channel page it starts with the list's
  **Filter** and **Sort** icons (so you can still filter by title while topics
  are ticked), then the page checkbox (it selects the topics listed), the
  selection count (with `in k channels` when it spans several channels), the
  bulk action buttons (**Mark as read** first, then **Multicast** and the
  others), and **Clear**. Once the page
  checkbox has ticked every topic listed, a line under the bar offers **Select
  all N matching**, which adds every matching topic of that list (under a
  title filter, all the topics the title matches; in **Monitoring → Topics**,
  only your current workspace's rows). On a phone, the bar uses icon buttons
  with tooltips and accessibility labels, as the issues list's selection bar
  does; **Mark as read** is always on screen, and you swipe the other buttons
  sideways to reach the ones that do not fit. On a channel's topic list the
  bar takes the place of the header's second
  row only, so the channel name and **Back** stay and the topics do not move
  when you tick the first one; the line under it lies over the list. The
  header's select tick and the bar's page checkbox are large touch targets.
- **Multicast**: clicking **Multicast** in the selection bar opens the **Send
  to n topics** dialog (a full-screen sheet on a phone; **Back** closes it and
  keeps the selection). It lists the selected topics grouped by channel, each
  with a remove button (`×`), and a composer with `@mentions` and file
  attachments (your page composer and its draft do not change). The composer
  sits above the topics when your **Settings → Behaviour → Message order** is
  newest first, below them when it is newest last.
  - Spool checks every target before sending (access, archived state, files,
    and the workspace's remaining monthly messages). **Send to n topics** stays
    unavailable while any target is refused, with the reason shown next to it;
    removing a refused target with `×` checks again.
  - Sending uploads attached files once and posts one normal message into each
    selected topic. Each copy routes normally to that topic's or channel's
    agents and any leading `@mention`, and counts as one message toward your
    workspace's monthly quota. Replies stay in each topic on its own.
  - The dialog shows each topic's status as its copy arrives. When every topic
    succeeds, the dialog closes and the selection clears; if a copy is refused
    at send time, the dialog stays open with your text and offers **Retry** for
    the failed topics.
- **Typing in the Omnibox while topics are selected**: with two or more topics
  selected, the Omnibox's send goes to every selected topic, as **Multicast**
  does, also when a topic is open and also from a page that does not show the
  selection bar. While that is so, the box shows a **Send to n topics** line
  with an `×` (**Clear selection**), before you type and while you type, on a
  phone too. One tap on `×` clears the selection and keeps your text: the send
  then goes where the page says (a reply to the open topic, or a new topic).
- **Pause**: clicking **Pause** in the selection bar, next to **Archive**,
  pauses the agents of every selected topic, as the open topic's **Pause
  agents** button does, in a channel's topic list and in a tag listing. When
  every selected topic is already paused, the button reads **Resume** and
  resumes them. A topic the single button would not offer (the lobby, an
  archived topic, one already paused, or one whose archive setting does not
  allow you) is left as it is and counted as skipped, never as a failure;
  each topic you paused shows the **Paused** badge.
- **Mark as read**: clicking **Mark as read**, the first button in the
  selection bar, marks every selected topic as read without opening any, also the
  ones **Select all N matching** added. The counts on the cards, in the left
  pane and on the Flow tab drop at once, stay so after a reload and follow you
  to your other devices; a message that comes later counts as new again. A
  topic with nothing new is left as it is and counted as skipped. For one
  topic, use **Mark as read** in its card's menu.
- **Issue discussions** (`#issues`): a ticked issue discussion goes with its
  issue. **Archive** and **Delete** act on the issue itself, as on the
  **Issues** page (an epic or feature takes its sub-issues along), with the
  same rights, and the issue's discussion goes with it; the **Delete**
  confirmation says how many issues are deleted too. **Copy link**, **Mark
  as read** and **AI actions** work as on any topic (**Re-incarnate
  discussion** is not offered while only issue discussions are ticked).
  **Multicast**, **Pause** and **Free up** do not apply to an issue
  discussion: while only issue discussions are ticked those buttons are not
  shown, and in a mixed
  selection they act on the other topics only, the issue discussions stay
  ticked and the result line counts them as skipped. One result line counts
  both kinds. In `#issues`, **Select all N matching** selects up to 20,000
  issue discussions, read 200 at a time; when more match, a line under the bar
  says that only the first N are selected.
- **Free up**: clicking **Free up** in the selection bar opens a menu with
  **Free up resources**, **Close lanes**, **Close** and **Discard**, the topic
  card menu's four actions. **Close** and **Discard** ask once, naming how many
  topics. Spool asks for each selected topic; a topic it refuses (paused for
  the first two, archived, or one whose archive setting does not allow you)
  stays ticked, and the line under the bar counts the done ones and names the
  refused ones.
- **Not built yet (spec 186)**: a **Discussion loops** switch to send a loop's
  prompt to several topics on every fire is planned and is not in the app yet.

---

<a id="ws-doc-4e12c3a3-574a-494f-84b8-714ddbae3f69"></a>
## 8. Topic Tags

A tag is a short word you put on a channel topic, such as `#billing` or
`#release-notes`, so that topics on the same subject can be found together,
whatever channel they are in.

<a id="ws-doc-7dc66631-6ce5-4e32-8857-135c42fd6213"></a>
### 8.1 How a tag is written

- A tag is shown as `#name` everywhere: on the topic, on its card, in the
  **Tags** list and on the tag page. On a topic and its card, a screen reader
  says "Tag billing".
- A tag is always lower case. You can type `#Billing` or `Release Notes`; Spool
  stores `billing` and `release-notes` (spaces become `-`, a leading `#` is
  dropped).
- A tag is 1 to 40 characters of letters, digits, `-`, `_` and `.` only, so
  it never holds a comma. A topic carries at most 10 tags.
- One workspace has one list of tags: every channel of the workspace shares it.

<a id="ws-doc-033d9467-3901-472a-89c9-b1a5c60b454d"></a>
### 8.2 Who may tag a topic

**Any member who can see the topic** may add a tag to it or remove one. You do
not have to be its author or a workspace admin. Tags are not offered:

- on a direct message, on the shared lobby topic and on an issue discussion:
  only a channel topic has tags;
- on an archived topic: its tags are kept and come back when it is unarchived,
  but they cannot change while it is archived.

A demo visitor cannot change tags: Spool refuses the change and the tag bar
says "You cannot change the tags here".

<a id="ws-doc-92de544f-5875-428b-9ef9-de9bdd57f3ef"></a>
### 8.3 Adding and removing tags

- **In the open topic**: the topic's header shows its tags under the title.
  Click **+ Add tag** and type. The list under the field shows the
  workspace's tags that match, the most used first, each with how many topics
  carry it. Matching ignores case and accents (`cafe` finds `café`), and a tag
  you already have comes first: typing `bugs` while `bug` is in use puts `bug`
  at the top, and `Enter` picks it. A new tag is made only through the list's
  last row, **Create tag #x**. Pasting `a, b, c` adds all three.
- **From a topic card**: the card's menu has **Edit tags**, on a desktop and in
  the phone's card menu. It opens the topic and puts the cursor in its tag
  field. Where a topic cannot have tags, the item is shown greyed out with the
  reason.
- **Removing**: click the `×` on a tag in the topic's header.
- Cards in the channel show the topic's tags as small `#name` chips. A click on
  a chip opens that tag's page; the card itself does not open. Cards have no
  add button: tags are added in the open topic or through **Edit tags**.
- Everyone who has the channel open sees a tag change at once, in the cards,
  the **Tags** list and the tag pages.

<a id="ws-doc-f483521f-87ed-4035-9f5c-a507fa11e642"></a>
### 8.4 The Tags list

The **Channels** section of the left panel has two tabs at its top:
**Channels** and **Tags**. **Tags** lists the workspace's tags that are on
topics you can see, each with its count of topics. A tag used only in a
private channel you are not a member of is not listed, and archived topics are
not counted.

- **Order**: the most used tag sits at the edge where new messages appear,
  following **Settings → Behaviour → Message order**: at the top for
  **Newest first**, at the bottom for **Newest last** (see
  [User Settings](./user-settings.md)).
- **Click a tag** to open its page: every topic you can see that carries it,
  from every channel of the workspace.
- **Combine tags**: the `+` button beside a tag (or `Ctrl` / `Cmd` + click on
  the tag) adds it to the open filter; the button then shows `✓`, and a second
  press removes it again.

<a id="ws-doc-fe4410a5-7ac2-4a8b-847b-226a9bdcda66"></a>
### 8.5 The tag page: topics with every chosen tag

The page's address names its tags: `/tag/billing` for one tag,
`/tag/billing,q4-plan` for two. With several tags the page lists only the
topics that carry **all** of them (AND), across every channel you can see; the
title reads `#billing + #q4-plan`. You can share or bookmark the address.

- Each card names its channel (`#channel`); a click on that name opens the
  topic in its channel. A click on the card opens the topic on the right, where
  you can read and reply as usual.
- **The filter bar** under the title shows each chosen tag with a `×` to drop
  it, a **+ Filter tag** field to add another (it matches the same way as the
  tag field of a topic), and **Clear all** once two or more tags are chosen.
  At most 10 tags can be combined.
- Dropping the last tag leaves the page for the channel you were reading
  before (or the lobby; on a phone, back to the **Tags** list).
- **Select topics and act on them together**, as in a channel's topic list:
  tick cards (or the tick in the header) and the selection bar offers the same
  actions, **Multicast** included, also when the topics are in different
  channels. See
  [Selecting Topics and Multicasting](#71-selecting-topics-and-multicasting).
  A topic you archive, close, discard or delete this way leaves the page at
  once.
- The cards follow your **Message order** setting, as in a channel.
- When a topic loses one of the chosen tags, its card leaves the page at once.

On a phone, the **Tags** list is the first screen, the tag page the second and
an open topic the third; **Back** walks the same way. Every tag button is a
full-size touch target and nothing is shown only on hover.

The keys for the tabs, the **Tags** list and the tag fields are in
[Keyboard Shortcuts](./keyboard-shortcuts.md), section 12.

---

<a id="ws-doc-16c245c0-249c-41ad-8981-ce36c0692a1f"></a>
## Next Steps

To explore rich message interactions, code formatting, and attachments, see [Message Interactions & Formatting](./message-actions-and-formatting.md).

<!-- version: 1.5.2 · updated: 2026-12-06 -->

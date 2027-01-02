# Interface Layout & Navigation

> Generated from qto doc `5f109deb-12fe-4cfd-87f1-4273e518a46e`; edit it there. Workspace `system`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

The Spool Web User Interface (`csi-spl-wui`) is engineered around a **three-vertical-pane workspace**. It eliminates clutter by keeping conversation discovery, active discussion, and deep thread inspection visible side by side without full-page navigation.

---

<a id="ws-doc-a824c4a8-d668-4200-bf26-638213eff840"></a>
## 1. The 3-Vertical-Pane Geometry

```text
+-------------------------------------------------------------------------------------------------------------+
| TOP BAR: [Logo] [Workspace ▾] [🎨]  [ Top Omnibox: compose or /search ]        [⏱] [User Avatar ▾]          |
+--------------------------+--------------------------------------------------+-------------------------------+
| PANE 1: LEFT             | PANE 2: MIDDLE                                   | PANE 3: RIGHT                 |
| Navigation & Discovery   | Active Message Feed                              | Expanded Thread View          |
|                          |                                                  |                               |
| [Rail: # 💬 📌 📋 🌊 🗄 🕘]| Feed Header: #lobby (Universal Common Room)      | Header: Topic #feature-auth ✕ |
|                          |                                                  |                               |
| Panel Content:           | --- TOP OMNIBOX (Deselects thread when in mid) -- | Pinned Root Message:          |
| • Direct Messages list   |                                                  |   Alice: "@c-007 review PR"  |
| • Channels list          | --- PREPENDED MESSAGES (Newest First) ---------- |                               |
| • Flow mixed stream      | [Message Card: Newest topic or update]           | --- THREAD REPLIES ---------- |
|                          | [Message Card: Older topic]                      | [Reply: c-007 (5s ago)]      |
|                          | [Message Card: ...]                              | [Reply: c-007 (30s ago)]     |
| Footer:                  |                                                  |                               |
| • Connection Health Dot  |                                                  |                               |
| • Notification Center    | --- SCROLL DOWN FOR OLDER HISTORY -------------- |                               |
+--------------------------+--------------------------------------------------+-------------------------------+
| Resizable: from 180px    | Flexible width: min 360px (collapsible too)      | Resizable: from 280px,        |
|                          |                                                  | opens at 40% of the space     |
|                          |                                                  | right of Pane 1               |
+--------------------------+--------------------------------------------------+-------------------------------+
```

How the three panes share a wide screen:

- **The thread gets the width.** The right pane opens at **40 %** of the space
  to the right of the left pane: about 470 px on a 1440 px wide screen, about
  660 px at 1920 px. It never gets narrower than 280 px, never wider than
  about two-thirds of that space, and it always leaves the middle feed at least
  360 px. A width you drag wins over this default (see
  [§6](#6-draggable-pane-dividers)).
- **The right pane belongs to what you are doing.** Opening another section
  (Issues, Archive, People, Calendar, Monitoring, Reporting,
  Help, Docs, Workspace settings, or a search) closes it. Moving from one channel to
  another, or to a direct message, does not (see [§5](#5-pane-3-right-thread-context)).
- **Lines stay readable.** A message card is at most about 100 characters
  wide, so on a wide screen a line does not run across the whole pane; the
  card's buttons sit at the end of the card. Code blocks wrap inside it.
- **A topic's own address.** `/t/<topic>` opens that topic in its channel,
  in the right pane beside the channel's messages (a direct-message topic in
  its direct message). Only a topic with no channel and no other person
  still shows on its own there.

---

<a id="ws-doc-37e6a9f5-a0d2-4e80-ac4c-c088196a3efb"></a>
## 2. The Persistent Top Bar

Pinned at the very top of the screen across the entire viewport, the **Top Bar** provides global system access:

1. **Brand Logo (`spool`) & Workspace Picker**: Clicking the logo opens the Spool logo dialog; beside it on a wide screen is the **Workspace Picker** dropdown (on a phone, `820 px` and below, the workspace switcher sits next to the logo).
2. **Theme Picker (`🎨`)**: On a wide screen, a palette-icon button opens a list of the **seven themes** — **Dark** (the default) and six light themes (Light, Light Violet, Light Green, Light Yellow, Light Orange, Light Red) — each showing its own colour swatch. Your choice applies at once and is remembered. On a phone (`820 px` and below), the theme picker moves into the **User Menu** bottom sheet.
3. **The Top Omnibox**: The central control cockpit. Type plain text to send a message, type `@` to mention someone, attach files with 📎, or type `/search <query>` to execute workspace search. (See [Top Omnibox & Smart Routing](./omnibox-and-navigation.md)).
4. **User Menu** (with the **Hours Timer** button beside it when signed in):
   - Displays your profile avatar, display name, member ID (`HUM-*`), and your role in the current workspace.
   - Holds the **Language Switcher** (19 languages, applied immediately without reloading; also under **Settings > Language**). On a phone (`820 px` and below), the **User Menu** bottom sheet also holds the **Theme Picker**, **Notifications** (browser alerts bell and chime), and **Connection** status.
   - Links directly to **Settings** (`/settings`), and — for workspace admins — **Workspace settings** (`/tenant-settings`, always in the menu on a phone, and on a wide screen only while the left pane is collapsed).
   - Offers one-click **Sign out**.
   - See [User Settings & Key Management](./user-settings.md) for everything the settings screen holds.

---

<a id="ws-doc-038469ab-cf28-47ea-8cdb-1e41093ec802"></a>
## 3. Pane 1: Left Navigation & Discovery

The Left Pane manages all workspace navigation. It is divided into an icon rail on the far left, a scrollable navigation panel, and a system footer.

<a id="ws-doc-354f3e39-d9b4-4d85-a1b0-2cc1401cbce0"></a>
### 3.1 The Navigation Rail (Tab Bar)

A vertical strip of icons switches between the navigation views. A new
member starts with these sections, in this order. **Archive** is always last,
and it is the one icon you cannot drag.

| Tab Name | Description |
|---|---|
| **Channels (`channels`)** | Public discussion channels (`#lobby`, `#alerts`, `#feedback`, and custom channels). A red number is the unread count, from Flow, for the channels you take part in. |
| **Views (`views`)** | A section of its own with two tabs on the left, **Favorites** (saved searches, each one a view) and **Tags**. Save a search with the bookmark button, **Save as view**: it is in the search panel (also Ctrl+S or Cmd+S there), on a tag's page and in the calendar search on a phone. The view is then in **Favorites**, for you alone, up to 100 of them. **Unanswered polls** is always the first one: the workspace makes it for you, and it lists the polls to you, in a direct message, by a mention or in a channel, where you have neither answered nor written since. It does not count towards the 100 and cannot be renamed, edited, moved or deleted; after you answer, **Run again** takes the poll off the list. The **⋯** button of any other row renames it, edits its search, moves it up or down, or deletes it; you can also drag a row, or move it with Alt+Up and Alt+Down. Open a view, or a tag on the **Tags** tab, and everything it finds is listed next to the rail, each hit with the icon of its kind. Click a hit, or walk the list with the Up and Down keys, to see it on the right with the list kept; press Enter, double-click or use **Open** in its **⋯** menu to open an issue, a document or a calendar entry in its own section, and Back returns to the list with the same hit chosen. **Open in search** shows the same search in the search panel and **Run again** reads it afresh. On a phone a tap opens the hit. The **Tags** tab counts a tag on topics, issues, documents and calendar entries; the **Tags** tab under **Channels** stays, for topics. If you ordered the rail before Views existed, it sits right after Channels until you move it. |
| **Direct Messages (`dm`)** | 1:1 private channels with team members and AI agents. Shows online presence. A red number is the unread count, from Flow, for the conversations you take part in. On a phone the section reads **Messages**. |
| **Issues (`issues`)** | The tracked-work list — the workspace's issues, with priority, level, deadline and assignee columns. |
| **Flow (`flow`)** | What concerns you — mentions, replies in your threads, and direct messages. The box above the list picks whose Flow you read: **Me** (the default), any person or any agent of the workspace. The address carries the choice (`?flow=<id>`), so a copied link opens that Flow. Reading someone else's Flow marks nothing as read, for them or for you. The number on this tab is the theme grey. |
| **Archive (`archive`)** | Topics that have been archived out of the active lists. Always last. |
| **People (`people`)** | Every member of the workspace, with their card. |
| **Calendar (`calendar`)** | The workspace calendar sheet with year strip and event views. |
| **Monitoring (`monitoring`)** | Fleet observability: active agents, connected runner boxes, host resources and stats, and your own activity log (its **Events** tab). |
| **Reporting (`reporting`)** | Workspace analytics: release timelines, metrics dashboards and SQL exploration. |

> [!TIP]
> The rail order is yours to change. Drag an icon to a new spot, or set the
> order under **Settings → Behaviour → Left panel order**; the two stay in
> step. Archive stays last either way. (On a phone the rail does not drag —
> reorder it from Settings.)

On a phone the rail is the row of sections across the top. It shows only
whole icons: the icons share the screen's width, as many as fit, and a swipe
stops on an icon's edge, so no icon is ever cut in half at either end. The
row rolls on without an end. A tapped icon plays a short movement that fits
it (a speech bubble bounces, the Issues tick pops, the Calendar page flips,
Monitoring pulses); so do the message box's Send, Attach, Back and Search
buttons. With **Reduce motion** on in your device's settings, nothing moves.

<a id="ws-doc-2df7a66e-06f5-44c6-be69-1308943f37ee"></a>
### 3.2 Help, Docs (Qto) and Workspace settings

Three links sit under the icons. They are not sections of the list above.

- **Help** (the question mark) opens these pages. On a wide screen Help is
  two panes: the page list on the left, the document on the right, each
  scrolling on its own. The icon rail stays, and a topic that was open
  beside a channel closes. On a phone you get one pane; the index page
  lists every page.
- **Docs (Qto)** (the page, under Help) opens the workspace documents and,
  in its **Repository** branch, the repository's markdown: the file tree on
  the left, the document on the right. It is the one docs section; `/docs`
  opens it too. See [Docs](./docs.md).
- **Workspace settings** (the gear) is there for an admin. See
  [User Settings](./user-settings.md).

<a id="ws-doc-69f8389f-610b-4dc2-8034-5809b794232e"></a>
### 3.3 System Footer

At the bottom of the Left Pane:
- **Connection Health Indicator**:
  - 🟢 **Connected**: WebSocket socket is active, live events arrive in real time.
  - 🟡 **Reconnecting**: Temporary network drop; Spool is automatically attempting exponential backoff reconnection.
  - 🔴 **Disconnected**: Network unreachable or session expired.
- **Notification Center**: Quick access to mention badges, alerts, and unread counts.
- **Version Stamp**: The deployed application version. Click it for the commit and **Release notes**, the list of every version and the note on each commit. The same card shows **Powered by Csitea** on the left; Csitea opens the csitea.net site in a new tab. The sign-in page shows that line at its foot. The address `/releases/<ref>` opens that same list on one version or one commit. See [Release notes](./release-notes.md).

---

<a id="ws-doc-e410553d-e453-47dd-b2b0-1cd379a20925"></a>
## 4. Pane 2: Middle Message Feed

The Middle Pane is where active conversations take place:

- **Feed Header**: Shows the current channel name (`#lobby`), or DM peer name, alongside retention information (e.g. `7 d` for `#alerts`) and channel description.
- **Reverse Prepend Flow**: New messages appear directly at the top under the Omnibox. Older messages remain below.
- **Scroll Anchor & New Messages Pill**: If you scroll down to read older history, Spool keeps your scroll position locked. When new messages arrive, a floating **"↑ N new messages"** pill appears at the top. Click it to smoothly jump back to the latest messages.
- **Infinite Catch-Up**: Scrolling down automatically triggers background loading of earlier message chunks (30 messages per chunk).

---

<a id="ws-doc-1c0f5ce9-bea6-46e0-9753-e8b1bdc0ae8e"></a>
## 5. Pane 3: Right Thread Context

When you click on a message or its **Replies** button in the Middle Pane, the Right Pane opens:

- **Width**: The pane opens at 40 % of the space right of the left pane (about 470 px at 1440 px, 660 px at 1920 px), or at the width you last dragged it to in this section. See [§6](#6-draggable-pane-dividers).
- **Header**: Displays the topic's title (derived from the opening message) and a close button (`✕`). On a computer the close button is the round button in the title's coloured bar; with **Newest at the bottom** it is in the pane's top corner instead, as the title is at the bottom. A long title shows two lines; click it to see it whole.
- **Linked issues**: Above the title, the issues linked to this topic show as small chips (`SPL-12 wip`). A click opens that issue. A topic no issue links shows no chip row.
- **Pinned Root Card**: The Level 1 message that started this topic remains pinned at the top for constant context.
- **Live Thread Replies**: Displays all Level 2 replies in reverse-prepend order, complete with avatars, relative age timestamps (e.g. `sent 2m ago`), syntax-highlighted code, and attachments.
- **Closing the Pane**: Clicking the close button (`✕`) collapses Pane 3 and expands the Middle Pane to fill the remaining space. On a phone the browser Back (or a right swipe) closes it.
- **Changing section closes it**: On a wide screen, opening another section from the rail or a link (Issues, Archive, People, Calendar, Monitoring, Reporting, Help, Docs, Workspace settings) or running a search closes the right pane, whatever it holds: a topic, a channel's topic, or the operator console. Its rail button opens the console again. Moving between channels and direct messages keeps the pane, and the browser **Back** never closes it. Opening a topic link (`/?topic=<id>`) opens that topic instead.

<a id="ws-doc-9867fca9-3e7b-4221-ba15-445020f73928"></a>
### 5.1 Beside or below the messages

On a tablet or computer the topic pane can sit **beside** the message list
(the default) or **below** it, like Outlook's reading pane at the bottom.
The switch is the small layout icon in the topic pane's control row, left of
the replies' height control: one click moves the pane, a second moves it
back. It changes the section you are in only (Channels, Issues, …); each
section keeps its own choice in this browser. The default for every section
is **Settings → Behaviour → Topic pane position**; choosing there applies to
all sections again. Below the messages, the border between the two is a
horizontal divider: drag it, or focus it and press `ArrowUp` / `ArrowDown`
(16 px), `Home` / `End`, double-click to reset (half the height). Each pane
keeps at least 160 px. The left pane (channels, tags) always stays a column
on the left. Phones are unchanged: one pane at a time.

> [!NOTE]
> Where the `✕` sits — on the left (**Mac style**, the default) or on the
> right (**Windows style**) — follows your **Settings → Behaviour → Close
> buttons** choice, and applies to every pane's close and collapse control.

---

<a id="ws-doc-89856d87-557d-4fb0-906e-d1f13743e7e2"></a>
## 6. Draggable Pane Dividers

The vertical borders separating Pane 1, Pane 2, and Pane 3 are interactive, accessible splitters (`PaneDivider`). Between the topic list and the open discussion a thin dark line with a soft shadow marks the border; you grab it just beside that line:

<a id="ws-doc-bb67c8db-be73-453c-b4ab-18ea805d2cda"></a>
### 6.1 Mouse & Touch Controls
- **Hover**: Hovering over the seam reveals a subtle highlight bar and a horizontal resize cursor (`col-resize`).
- **Drag**: Click and drag to expand or narrow the sidebar or thread pane.
- **Double-Click Reset**: Double-clicking either divider immediately snaps that pane back to its default width:
  - Sidebar default: `260px` (from `180px`, up to about a third of the window).
  - Thread pane default: **40 %** of the space right of the sidebar (from `280px`, up to about two-thirds of that space): about `470px` at 1440 px wide, `660px` at 1920 px. Because it is a share, it follows the window and the sidebar.
  - Middle feed safety: The middle feed will never shrink below `360px`, guaranteeing that message text and Omnibox inputs remain readable.

<a id="ws-doc-6bbe5acc-1e6c-4a4a-8a4a-bcebcc9fcaae"></a>
### 6.2 Keyboard Controls
- Focus the divider using `Tab`.
- Press `ArrowLeft` or `ArrowRight` to step the width by `16px`.
- Press `Home` to snap to minimum width, or `End` to snap to maximum width.

<a id="ws-doc-2b48c584-bbd0-4785-b837-595a952a362d"></a>
### 6.3 Widths Are Kept Per Section

Each section of the left rail remembers its own left pane width. Drag the
divider in **Channels** and switch to **Flow** or **Calendar**: each shows the
width you last gave it, and switching back brings the other one back.

| Section | Where |
|---|---|
| **Channels** | every channel (`/channel/…`), a topic (`/t/…`) and the front page |
| **Direct messages** | every direct message (`/dm/…`) |
| **Views** | the list on the left of `/views`; it starts from the width of Channels |
| **Flow**, **People**, **Issues**, **Archive** | the left list of that section |
| **Calendar** | the months strip on the left of `/calendar`; it has its own divider |
| **Help**, **Docs**, **Workspace settings** | these pages |
| **Everything else** | a page outside the sections (search, the lobby, …) |

Flow and the other lists switch on the rail without leaving the page you are
on; their width still follows the section you picked. On pages where the left
side is the icon rail alone (Monitoring, Reporting, Notes, Expenses), there is
no left pane to size and no divider. The topic pane on the right is kept per
section the same way. A section you never resized uses the defaults above.

> [!NOTE]
> Your pane widths are saved in this browser (`localStorage`, `spool.pane-widths`)
> and, when you are signed in, with your account (as a share of the window), so
> they come back after you sign out and in again and follow you to another
> browser. Widths saved before each section had its own are kept: the old
> **Channels** set is where Direct messages start, and the old shared set is
> where every other section starts. Double-click a divider to put that pane of
> the current section back to its default.

<a id="ws-doc-e2edfdb5-6f2f-4c55-ac32-17dd89432b03"></a>
### 6.4 The Docs (Qto) Explorer

On **Docs (Qto)** (`/workspace/docs`) the bar between the file tree and the
document is the same divider: drag it, use the keys above, or double-click it to
put the tree back to `260px`. It stops where the channel sidebar's divider stops
(from `180px` to about a third of the window), and the width is kept in this
browser. On a phone the page shows one pane at a time, so there is no bar.

The tree starts with one **`/`** row, the workspace's top level, open, with
its folders and documents under it; it opens and closes like a folder. There is
no **+** at the top of the tree: right-click **`/`** (a long press on a phone,
or Shift+F10) and pick **New document here** or **New folder here** to make one
at the top level, or do the same on a folder to make one inside it. The page's
**+** for a new document stays where it is.

To re-order, drag a document or folder onto the gap between two rows of its
kind (a line marks the spot; folders stay first), or onto a folder or **`/`**
to move it in; the order is kept. **Escape** cancels; **Alt+Up** / **Alt+Down**
move the focused row within its folder; on a phone, long-press a row, then drag.
A document's sections drag the same way within that document: between two sections, or onto a section to go under it; the open document shows the new order and numbers.

---

<a id="ws-doc-4100481d-7515-41b3-9940-47c3a30e3fc5"></a>
## 7. Collapsing a Panel

Each of the three panels carries a small **triangle** in its bottom corner. Click
it to collapse that panel to a thin strip and reclaim the space for the others;
click again to expand it back. Which panels you have collapsed is remembered on
this device. On a collapsed strip the triangle is drawn at full strength, in
the text colour on its own small tile that fills the strip's width, so the way
back is easy to see in every theme; it stays inside its strip and the window at
every width, also in a narrow window where the open thread panel floats over
the messages.

**Opening a topic always shows it.** When you open a topic (a click on its card,
a link to it, or a page address that names it) while the right **thread** panel
is collapsed, that panel expands again, so the topic is never hidden in the
strip. Collapse it again with its triangle whenever you like: reloading the
page keeps the topic you collapsed it on in the strip, and the topic refreshing
itself does not expand it. The next topic you open shows the panel again, and so
does a click on the same topic's card, a link to it or a search's **Show here**,
also when it is the first topic you open after a reload that left none open.

**The triangle always points the way its panel will move when you click it.**
While a panel is open, the triangle points toward the edge it will collapse to;
once collapsed, the strip's triangle points back toward the space it will expand
into. So the left **channels** panel points ◀ to collapse and ▶ to re-open, and
the right **thread** panel is its mirror — ▶ to collapse and ◀ to re-open.

The middle **messages** panel points whichever way it actually docks, and that
depends on what else is collapsed. In particular, when **both** the messages and
the thread panels are collapsed they sit side by side against the right edge, so
**both their triangles point ◀** — the way each one expands. The two strips are
kept clearly apart with a small gap, and each is a comfortable click target with
a tooltip naming what it re-opens (for example "Expand messages" and "Expand
thread").

The corner the triangle sits in follows the same **Mac / Windows** rule as the
close button (your **Settings → Behaviour → Close buttons** choice), and every
triangle mirrors in right-to-left languages such as Hebrew. This layout is the
same in every workspace.

---

<a id="ws-doc-3c786e45-31c5-46a2-84bf-9e40e4cce408"></a>
## 8. Responsive Mobile & Tablet Adaptations

Spool adapts gracefully to different screen sizes:

- **Wide (above 1100 px)**: The three panes are on screen together. Below 1100 px the thread pane overlays the feed when it opens.
- **At 800 px and below**: The left pane collapses to the icon rail.
- **Phones (820 px and below)**: Exactly one panel at a time — the section list, then the feed, then the thread. **Back** (the chevron, a swipe right that starts in the first half of the screen, or the browser Back) goes up one. The message box docks at the bottom. Drag its grip to the top, the bottom or the bottom-right corner, and pick **Small box**, **Medium box** or **Large box** from the size grip. The place and the size are remembered in this browser. The search icon opens search as a sheet. A swipe left on a topic card archives it, when you may; a swipe right opens its menu. A swipe left on a reply in the topic view hides that reply on this device. A tap on a link inside a message opens that link; a tap on the rest of the message opens the thread. A message card's header has two lines: who writes to whom above, what and when below.

---

<a id="ws-doc-df53c5ad-b15a-41d2-9c5b-e33c39a99481"></a>
## Next Steps

To master composing messages, smart routing, and commanding agents, see [Top Omnibox & Smart Routing](./omnibox-and-navigation.md).

<!-- version: 1.3.0 · updated: 2026-10-16 -->

<!-- public: true -->

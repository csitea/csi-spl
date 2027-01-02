# Keyboard Shortcuts Cheat Sheet

> Generated from qto doc `514cf337-1312-4e6e-b370-521d17f1b5fc`; edit it there. Workspace `system`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

Spool is designed with a **keyboard-first philosophy**, enabling software engineers and operators to navigate channels, inspect threads, author code blocks, and command AI agents without taking their hands off the keyboard.

---

<a id="ws-doc-74439ef4-41fa-490b-ab81-29acb261c244"></a>
## 1. Global Navigation

| Shortcut | Context | Action |
|---|---|---|
| **`Ctrl + K`** / **`Cmd + K`** | Global, also while typing and over Settings. On a phone: tap your avatar, then **Go to** | Open the **command palette**: type to jump to a section, channel, person, topic, doc or settings page, then `Enter`; start with `>` to run an action on the selected message (Archive, Reply, …) or switch the theme. `Ctrl + K` again or `Escape` closes it; on a phone, **Back** does. The avatar menu on a phone also has **Keyboard shortcuts**, the list that `Shift + ?` opens. |
| **`/`** | Global, not on a phone | Focus the **Top Omnibox** immediately. On a phone the box is docked and `/` does nothing. |
| **`/`** | An open issue, not on a phone | Put the cursor in the issue's **Comment** field, from the **History** tab too. `Escape` then goes back to where you were and leaves what you typed in the field, unsent; a second `Escape` closes the issue |
| **`Escape`** | Omnibox focused | Blur the Omnibox and return focus to the previously active element |
| **`Escape`** | Modal or menu open | Dismiss open modal, dialog, or context menu |
| **`Escape`** | Message editor active | Cancel in-place message edit and restore original text |
| **`Shift + W`** | Global, desktop, not while typing | Close the **rightmost pane**, the same as its X: the topic pane on the right first, then a page's side pane (a user, the calendar hours), then the search results on the left. A section page (Issues, Calendar, …) has no X and is not closed: the left sections bar leaves it. With no such pane open it does nothing. In a text field it types a capital W; `Ctrl + W` / `Cmd + W` stays the browser's. Off while **Settings → Behaviour → Keyboard shortcuts** is off |
| **`Tab`** / **`Shift + Tab`** | Global | Navigate forward or backward through interactive focus stops |
| **`ArrowDown` / `ArrowUp`** | Channels list, a channel row focused (a click on it keeps the focus there), desktop | Open the next or previous channel at once; the focus moves with it. The list does not wrap at its ends |
| **`j` / `k`** | Channels list, a channel row focused, desktop | The same as `ArrowDown` / `ArrowUp`; off while **Settings → Behaviour → Keyboard shortcuts** is off |
| **`Home` / `End`** | Channels list, a channel row focused, desktop | Open the first or the last channel |
| **`Enter`** | Channels list, the open channel's row, desktop | Move the focus into the channel's messages |

---

<a id="ws-doc-5eb960d8-ef88-4056-9243-42f893a4b4a4"></a>
## 2. Top Omnibox & Composer

| Shortcut | Context | Action |
|---|---|---|
| **`Enter`** | Omnibox (Plain text) | Send message or dispatch agent task (default; see **Settings → Behaviour → Text fields**) |
| **`Enter`** | Omnibox (`/search` mode) | Submit global workspace search query |
| **`Shift + Enter`** | Omnibox | Insert a newline without sending |
| **`Ctrl + Enter`** / **`Cmd + Enter`** | Omnibox / Composer | Send — even inside a code block |
| **` ``` `** + **`Enter`** | Omnibox start of line | Enter **Code Composer Mode** (fenced code editor) |
| **`Enter`** | In Code Block | Insert a newline |
| **`Escape`** | In Code Block | Close the fence and keep typing normal text below it |
| **`@`** | Omnibox | Trigger mention autocomplete for team members and AI agents |
| **`in:`** | Omnibox | Trigger topic autocomplete for target routing |
| **`ArrowDown` / `ArrowUp`** | Autocomplete menu | Move selection through suggestion list |
| **`Enter` / `Tab`** | Autocomplete menu | Insert selected mention, topic, or operator |

---

<a id="ws-doc-af96e6f9-1456-4cd2-8713-98475840cb01"></a>
## 3. Message Cards & Thread Navigation

| Shortcut | Context | Action |
|---|---|---|
| **`Double-Click`** | Any message of yours | Open **In-Place Message Editor** |
| **`e`** | Focused message of yours | Open **In-Place Message Editor** |
| **`Enter`** | Focused message card | Open the message's thread context in the **Right Thread Pane** |
| **`Space`** | Focused topic card of a channel's topic list, the lobby or a tag page | Tick or untick the topic, the same as a click on its checkbox; the topic does not open and the focus stays on the card, so the next arrow key moves on. **`Shift + Space`** ticks or unticks a range from the last ticked card. `Enter` still opens the topic |
| **`x`** | Focused topic card of a channel's topic list, the lobby or a tag page | Tick or untick the topic, as `Space` does but with no range; it also works with the focus inside the card, except in a field, a dialog or a menu |
| **`Space`** | Focused card with no checkbox (a direct message, an `issues` card) | Open the topic, the same as `Enter` |
| **`Enter`** | Editing message | Save changes and update message across workspace |
| **`Right-Click`** | Message card | Open **Message Actions Context Menu** |
| **`ArrowDown` / `ArrowUp`** | Message feed | Move focus between message cards in feed |
| **`j` / `k`** | Message feed | **j** moves the selection down and **k** moves it up, the same as the arrow keys |

---

<a id="ws-doc-1ff2c8f0-98df-44d7-9122-0f13c0011cde"></a>
## 4. Pane Dividers & Resizing

| Shortcut | Context | Action |
|---|---|---|
| **`Double-Click`** | Pane divider seam | Reset sidebar or thread pane to default width |
| **`ArrowLeft` / `ArrowRight`** | Focused pane divider | Step pane width by **`16px`** |
| **`Home`** | Focused pane divider | Snap pane to its minimum permitted width |
| **`End`** | Focused pane divider | Snap pane to its maximum permitted width |

---

<a id="ws-doc-d101aedc-3812-4661-a5f1-1201ed8bfa21"></a>
## 5. Global Search Results (`/search`)

| Shortcut | Context | Action |
|---|---|---|
| **`ArrowDown` / `ArrowUp`** | Search results | Move selection across grouped search result items |
| **`Enter`** | Selected search item | Open the selected message, thread, channel, or file |
| **`Home` / `End`** | Search results | Jump directly to the top or bottom of the search results |

---

<a id="ws-doc-b6e51fab-4a09-46c0-ba07-7d74858c46e2"></a>
## 6. Accessibility & Screen Reader Support

Spool conforms to modern accessibility standards:
- **Logical Tab Order**: Follows DOM reading order (Top Bar → Navigation Rail → Active Feed → Thread Pane).
- **WAI-ARIA Attributes**: Message cards announce sender, timestamp, kind, and reply counts via `aria-label` and `aria-describedby`.
- **Live Regions**: Incoming live messages and connection status transitions announce via `aria-live="polite"`.

---

<a id="ws-doc-e871a099-4f3f-4ff5-86e7-482bcbe54445"></a>
## 7. Message shortcuts

These keys act on the **selected message**. They work on a desktop. Turn them off under **Settings → Behaviour → Keyboard shortcuts**; while that setting is off, the keys do nothing.

| Shortcut | Context | Action |
|---|---|---|
| **`Shift + H`** | Selected message, desktop | Hide from flow |
| **`Shift + R`** | Selected message, desktop | Open menu |
| **`Shift + E`** | Selected message, desktop | Edit |
| **`Shift + A`** | Selected message, desktop | Archive |
| **`Shift + O`** | Selected message, desktop | Open |
| **`Shift + P`** | Selected message, desktop | Open parent section |
| **`Shift + B`** | Selected message, desktop | Go to the topic's first message in the list |
| **`Shift + U`** | Selected message, desktop | Back to the reply |
| **`Shift + C`** | Selected message, desktop | Copy link |
| **`Shift + L`** | Selected message, desktop | Discussion loops… |
| **`Shift + F`** | Selected message, desktop | Free up resources |
| **`Shift + I`** | Selected message, desktop | Re-incarnate discussion |
| **`Shift + N`** | Selected message, desktop | Add to note |
| **`Shift + K`** | Selected message, desktop | Change kind |
| **`Shift + X`** | Selected message, desktop | Make it a task |
| **`Shift + T`** | Selected message, desktop | Make it a topic |
| **`Shift + M`** | Selected message, desktop | Move or merge… |
| **`Shift + D`** | Selected message, desktop | Delete |

<a id="ws-doc-e6b1d949-e215-4b53-8f0f-ca70e515832e"></a>
## 8. When these keys stay quiet

A message shortcut runs only when that menu item would be offered for the selected message. **`Shift + R`** opens the selected message's menu. **`Shift + F`** and **`Shift + I`** act on a whole discussion: on the selected topic card in the middle, or, with anything in the topic pane on the right selected, on the discussion that pane shows. **`Shift + I`** posts the request for the new discussion at once, as the menu item does. **`Shift + B`** works on a reply in the topic pane on the right: it selects that topic's first message in the list in the middle (the channel's or the direct messages' card, or the topic's row in the topic view) and scrolls it into view. When the list does not show that topic, it selects the topic's first message in the topic pane instead, reading older replies in when that message is not loaded. **`Shift + U`** on that first message selects the reply you came from again, in the panel it was in, or the topic's latest reply when you did not come from one. On a topic's first message, or a message with no topic, **`Shift + B`** does nothing. It does nothing while you are typing, while a menu or a dialog is open, or while Ctrl, Cmd or Alt is held, and it does nothing on a phone. **`Shift + ?`** opens this list.

<a id="ws-doc-fb9968aa-aec2-41a0-a085-2b9e0c1b3047"></a>
## 9. Release notes

In the **Release notes** dialog (the version at the bottom of the left pane, then **Release notes**). The letter keys work on a desktop, never while you type, and turn off with **Settings → Behaviour → Keyboard shortcuts**.

| Shortcut | Context | Action |
|---|---|---|
| **`j` / `k`** | Release notes list, desktop | Move to the next or previous version row; past the last one it loads older versions |
| **`Enter`** | A version row, desktop | Open that version alone |
| **`h` / `l`** | An opened version, desktop | Show the older or the newer version |
| **`Escape`** | An opened version | Back to the list, on the version you opened (**All versions** does the same) |
| **`Escape`** | Release notes list | Close the dialog |

**Load older versions** at the end of the list reads the next older versions, until the list ends with **This is the first entry**.

<a id="ws-doc-60ffb40e-cc62-434a-938a-de9bceb69cb0"></a>
## 10. Issue row shortcuts

On the **Issues** list these keys act on the **selected issue row**, the same keys the messages use for the same actions. Each runs the row's right-click menu item, and only when that menu offers it. They work on a desktop and follow **Settings → Behaviour → Keyboard shortcuts**. On a phone, swipe an issue card **left** to archive it (after a confirm) and **right** to open its menu, the same as a message card; a long press opens the menu too.

| Shortcut | Context | Action |
|---|---|---|
| **`Shift + R`** | Selected issue row, desktop | Open menu |
| **`Shift + E`** | Selected issue row, desktop | Edit |
| **`Shift + A`** | Selected issue row, desktop | Archive |
| **`Shift + O`** | Selected issue row, desktop | Open |
| **`Shift + P`** | Selected issue row, desktop | Open parent |
| **`Shift + C`** | Selected issue row, desktop | Copy link |
| **`Shift + K`** | Selected issue row, desktop | Change kind |
| **`Shift + M`** | Selected issue row, desktop | Move to… |
| **`Shift + D`** | Selected issue row, desktop | Delete |

<a id="ws-doc-f32d4298-de71-4491-a272-3f023969a77b"></a>
## 11. Flow line shortcuts

In the **Flow** list these keys act on the **selected line**, the same keys the messages use for the same actions. A line folds one topic's day (or one day of releases), so the keys that change one message (edit, archive, move, delete, the thread jumps) do nothing there. **Shift + O** and **Enter** open a topic line in its place, as a message card's **Open in channels view** does: the left panel switches to Channels (or Direct messages) with the channel selected, the topic and the message selected; on a release line Shift + O opens the release log. Right-click a line for its menu (on a phone, a long press or the line's **≡** menu button): Open in channels view (Open in direct msg view on a direct message line), Open discussion, Open issue when the topic has one, Open release log, Copy link, Copy text and Mark read. They follow **Settings → Behaviour → Keyboard shortcuts**.

| Shortcut | Context | Action |
|---|---|---|
| **`Shift + R`** | Selected Flow line, desktop | Open menu |
| **`Shift + O`** | Selected Flow line, desktop | Open in channels view |
| **`Shift + O`** | Selected Flow line, desktop | Open release log |
| **`Shift + C`** | Selected Flow line, desktop | Copy link |
| **`Shift + K`** | Selected Flow line, desktop | Change kind |

<a id="ws-doc-9ceb23dd-165b-4fcd-a6e0-0d372673ac12"></a>
## 12. Topic tags

The **Channels** section of the left panel has two tabs, **Channels** and **Tags** ([topic tags](./message-levels-and-topics.md)). Tags are set in an open topic's header and combined on the tag page (`/tag/<slug1>,<slug2>`). While **Settings → Behaviour → Keyboard shortcuts** is off, `j` / `k` do nothing in the Tags list and `Enter` on a tag row only opens its page; the other keys always work.

| Shortcut | Context | Action |
|---|---|---|
| **`ArrowLeft` / `ArrowRight`** | The Channels / Tags tabs, a tab focused | Switch to the other tab |
| **`Home` / `End`** | The Channels / Tags tabs, a tab focused | Switch to **Channels** / to **Tags** |
| **`ArrowDown` / `ArrowUp`** | Tags list, a tag row focused, desktop | Move the focus to the next or previous tag; the tag's page does not open. The list does not wrap at its ends |
| **`j` / `k`** | Tags list, a tag row focused, desktop | The same as `ArrowDown` / `ArrowUp` |
| **`Home` / `End`** | Tags list, a tag row focused, desktop | Move the focus to the first or the last tag |
| **`Enter`** | Tags list, a tag row focused, desktop | Open the tag's page and move the focus into its topics; on the open tag's row, move the focus into its topics |
| **`Space`** | Tags list, a tag row focused, desktop | Add the tag to the open filter, or remove it (the same as its `+` / `✓` button) |
| **`Ctrl + click`** / **`Cmd + click`** | A tag in the Tags list, desktop | Add the tag to the open filter, or remove it, instead of opening its page |
| **`ArrowDown` / `ArrowUp`** | A topic's tag field (**+ Add tag**) | Move through the suggested tags and the **Create tag** row |
| **`Enter`** or **`,`** | A topic's tag field | Add the highlighted tag (an existing tag comes first; a new tag only from **Create tag**) |
| **`Escape`** | A topic's tag field | Close the field and return the focus to **+ Add tag** |
| **`Backspace`** | A topic's tag field, empty | Move the focus to the `×` of the topic's last tag |
| **`Backspace`** / **`Delete`** | The `×` of a topic's tag focused | Remove that tag |
| **`ArrowDown` / `ArrowUp`** | The tag page's **+ Filter tag** field | Move through the tags you can add to the filter |
| **`Enter`** | The tag page's **+ Filter tag** field, its list open | Add the highlighted tag to the filter |
| **`Escape`** | The tag page's **+ Filter tag** field, its list open | Close the list and clear the field |

A topic card's menu has **Edit tags** (right-click on a desktop, the card menu on a phone): it opens the topic with its tag field ready for typing. No Shift + letter key opens it.

<!-- version: 1.3.1 · updated: 2026-12-06 -->

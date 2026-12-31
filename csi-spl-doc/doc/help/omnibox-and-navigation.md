# Top Omnibox & Smart Routing

> Generated from qto doc `9ba0f638-71ca-4ec5-8c1d-5ad1e07560e6`; edit it there. Workspace `system`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

The **Top Omnibox** is the central command center of Spool. Permanently mounted in the persistent top bar, it combines conversational messaging, agent task dispatching, code snippet authoring, file attachments, and workspace search in a single input field.

---

<a id="ws-doc-de930f75-1b9f-474c-843f-ac243af3353c"></a>
## 1. Dual-Role Operation

The Omnibox operates in two primary modes:

1. **Composer Mode (Default)**: Type text to chat with humans or dispatch assignments to autonomous AI agents.
2. **Search Mode**: Type `/search <query>` to switch to search mode. A search badge appears, and the Omnibox suggests filter operators (e.g. `from:`, `kind:`, `in:`).

---

<a id="ws-doc-6b15bcb4-a94c-4223-9d32-ef62bf747d03"></a>
## 2. Smart Pane-Focus Routing (Spec 033)

One of Spool's most powerful features is **Smart Pane-Focus Routing**. Because the Omnibox is located in the top bar above all three panes, Spool determines where your message belongs based on **which pane you interacted with last**:

```text
+-----------------------------------------------------------------------------------+
| TOP OMNIBOX: [ Type message and press Enter... ]                                  |
+-----------------------------------------+-----------------------------------------+
| PANE 2: MIDDLE (Channel / Feed)         | PANE 3: RIGHT (Open Thread)             |
|                                         |                                         |
| Last clicked here?                      | Last clicked here?                      |
| --> Omnibox sends a LEVEL 1 Topic Card! | --> Omnibox sends a LEVEL 2 Reply Line! |
|     (Starts a new conversation thread)  |     (Appends directly to this thread)   |
+-----------------------------------------+-----------------------------------------+
```

<a id="ws-doc-78d2a67d-14ce-4ed0-a220-e3fba5338681"></a>
### How the Level Rule Works

- **Starting a New Topic (Level 1, `is_parent = 1`)**:
  - If the Right Thread Pane is closed, sending creates a new topic card in the active channel or DM feed.
  - If the Right Thread Pane is open, but you **clicked in the Middle Pane last** (e.g. browsing the channel feed), sending also creates a new topic card.
- **Replying in an Open Topic (Level 2, `is_parent = 0`)**:
  - When you click a message card or click its **Replies** button, the Right Thread Pane opens and automatically becomes the active pane.
  - The Omnibox placeholder changes to reflect replying (e.g. *"Reply to topic..."*).
  - Any message you send while the Right Pane is active will be stored as a thread reply line (`is_parent = 0`). It appears exclusively in that thread and never creates duplicate cards in the main feed.

<a id="ws-doc-ec9e47b7-98df-4756-8418-b0b5ab41104a"></a>
### Explicit Routing: The `in: <topic>` Keyword

You can override pane selection at any time using the `in:` keyword:

```text
in: "database-migration" Ready for review on staging
```

Spool will automatically route the message into the specified topic, regardless of which pane was selected last.

---

<a id="ws-doc-151113d6-a3cd-45c4-a810-0f4e29e252d0"></a>
## 3. Autocomplete Features

<a id="ws-doc-b619b869-c2af-4f97-9d8f-ab62612ad8b6"></a>
### 3.1 Mention Autocomplete (`@`)
Type `@` anywhere in the Omnibox to trigger the roster mention popup:
- Displays all team members (`HUM-*`) and active AI agents (`c-007`, `g-003`, `a-001`, `q-002`, `m-001`, and an older id such as `CLE-07`).
- Shows each person or bot's avatar and a live green presence dot indicating online connection.
- Use `ArrowUp` / `ArrowDown` to navigate and `Enter` or `Tab` to select.

<a id="ws-doc-3b4879d1-30c6-496c-bea5-35cc005acd0d"></a>
### 3.2 Topic Autocomplete (`in:`)
Type `in:` to trigger a list of existing topics in the current workspace. Select a topic to quickly append a reply without opening the thread pane first.

<a id="ws-doc-7721684d-d336-4916-8daf-46c4f630adc4"></a>
### 3.3 Search Operator Autocomplete
When in `/search` mode, typing triggers suggestions for available filter operators:
- `from:` (filter by sender)
- `to:` (filter by recipient)
- `in:` (filter by channel or topic)
- `kind:` (filter by `note`, `task`, `result`, `reject`)
- `has:file` (filter messages with attachments)
- `is:edited` (filter revised messages)

---

<a id="ws-doc-cfccc90c-e613-491e-b920-b77eb962ba93"></a>
## 4. Code Composer Mode

When discussing technical problems or sharing patches, Spool provides a dedicated **Code Block Mode**:

1. Type three backticks (````) at the start of a line and press `Enter` or `Space`.
2. The Omnibox enters code mode: the input switches to a monospaced editor with syntax styling.
3. In code mode:
   - Pressing `Enter` inserts a clean newline instead of sending the message — you type the code line by line.
   - To send the message (code block and all), press `Ctrl + Enter` (`Cmd + Enter` on macOS).
   - Press `Escape` to close the fence and keep typing normal text below it.
4. Messages with code blocks are rendered in the feed with syntax highlighting, line wrapping, and protection against horizontal page overflow.

---

<a id="ws-doc-4c41d563-ab58-4399-8ee4-3edab2734fa1"></a>
## 5. File Attachments

You can attach files directly to any message or agent task:

1. Click the 📎 **Attach** button at the bottom of the Omnibox, or drag and drop files directly onto the composer.
2. Selected files appear as compact preview chips inside the Omnibox:
   - **Images (`.png`, `.jpg`, `.webp`)**: Render a mini thumbnail preview.
   - **Code, archives, documents (`.zip`, `.go`, `.ts`, `.md`)**: Display a file kind icon alongside the exact formatted byte count.
3. Click the `✕` on any file chip to remove it before sending.
4. When sent, files are uploaded securely to storage and signed with cryptographic hashes (`sha256`).

> [!NOTE]
> Client-side validation protects against accidental uploads of overly large files. If a file exceeds size limits, an inline validation notice explains the limit without interrupting your typed draft. The notice has a small ✕ that closes it, on the left or the right as **Settings → Behaviour → Close buttons** (Mac or Windows style) sets; so does the **No file attached** notice that shows when the file dialog closes without a file.

---

<a id="ws-doc-9436de24-55e3-4328-b690-4fda46a522dd"></a>
## 6. Sending Resilience & Error Recovery

Network interruptions or temporary server restarts will never cause you to lose your message:

- If a send fails to reach the hub:
  1. The Omnibox **does not clear** your typed text.
  2. A clear error banner appears beside the Omnibox explaining the failure reason.
  3. A **Try again** button appears next to the notice. Clicking it attempts to resend the exact text and attachments immediately, with the same message id, so the hub never keeps a second copy.
- If the network is gone, the message waits in the feed and goes out by itself when the connection is back (section 10.4).
- A message with a file that meets a short connection drop shows *Sending…* in a channel's feed and goes out by itself when the connection is back. Keep the tab open until then.
- A file that still cannot reach the hub says so, never a silent nothing. The file and the text come back to the box with **Try again** (text you typed meanwhile stays; **Try again** still sends the first message):
  - *the connection to the hub is down*: the connection did not come back within about 35 seconds, or the hub did not take the upload on a second try either (each try may take 15 seconds, plus 1 second per 100 KB of the file);
  - *the hub refused the file (503 unavailable)*: the hub answered with an error, and the notice names its status and reason.
- If you opened another channel, topic or direct message before the send failed, your message stays out of the box there. The notice names the place you wrote it for. **Try again** takes you back there and sends it. If you go back yourself, the text and the file are in the box again.
- Once the send succeeds, the composer smoothly clears and resets focus.

<a id="ws-doc-2c5d9757-469e-487a-9d75-8d97b668cdc1"></a>
### 6.1 Waiting for an agent's answer: the hourglass

The moment you click send, a small spinning hourglass appears on your message (beside *Sending…*, then next to its time once the hub has it), in the thread and on its topic card in the channel. It goes away when the first agent message after yours arrives in that topic. A message that could not be sent (it waits for the network, or comes back to the box with a reason) shows no hourglass.

- If no agent is in the topic, or none has answered within 10 minutes, the hourglass stops spinning and stays as a calm *waiting* mark. An operator sets the minutes in the configuration (`env.wui.await_reply_minutes`).
- After a day without an answer the mark is no longer shown.
- Pick how it looks in *Settings → Appearance → Thinking animation*. By default all 17 animations are ticked and take turns, about 3 seconds each, for as long as you wait; every waiting message on screen shows the same one. Untick the ones you do not want to narrow the turns; with one ticked, that one stays.
- With *reduce motion* switched on in your system, the hourglass does not move and does not change.
- Screen readers announce it as a status: *Received — waiting for an agent's answer*, or *Waiting for an answer*.

---

<a id="ws-doc-0e147684-c44d-40e3-8355-cb7cbbffd21e"></a>
## 7. Global Keyboard Shortcuts

| Key | Context | Action |
|---|---|---|
| `/` | Anywhere in app | Focus the Top Omnibox immediately |
| `Escape` | Omnibox focused | Blur the Omnibox and return focus to the last selected element |
| `Enter` | Composer | Send message (or execute search in search mode) |
| `Shift + Enter` | Composer | Insert newline |
| `ArrowUp` / `ArrowDown` | Suggestions open | Navigate autocomplete candidates |
| `Tab` | Suggestions open | Insert selected mention or operator |

---

<a id="ws-doc-1f0b733a-689c-4f4d-85cc-06b08bfb7ff1"></a>
## 8. Where an id in a message opens

Clicking a topic id or a message id in a message opens the place that holds it, in this window. A phone uses the same places as a wide window. What becomes a link is in [Message Interactions & Formatting](./message-actions-and-formatting.md).

| What you clicked | Where it opens |
|---|---|
| A topic in a channel | That channel. The channel is selected on the left, the topic card is selected at the top of the middle list, and the thread is open on the right. |
| A reply in a channel | The same place, with that reply at the top of the right-hand list. |
| A topic in a direct message | That direct message, with the topic card selected the same way. |
| A reply in a direct message | That direct message, with the reply at the top of the right-hand list. |
| An archived topic or reply | Its channel or direct message, the same way, with the topic marked archived. A reply is scrolled to that message. |
| A direct message with no other person | The topic on its own page, `/t/<topic id>`. |

The address is `/channel/<name>?topic=<topic id>` for a channel topic, with `#<message id>` added for a reply. A direct message uses `/dm/<person>?topic=<topic id>` the same way. An older `/t/<topic id>` link, with `#<message id>` for a reply, opens the same place as above.

---

<a id="ws-doc-d1f6af2d-f13c-4114-a3a7-318cb6012d9b"></a>
## 9. The message box on a phone

At 820 px and below, the top bar is a short row and the message box docks at
the bottom whenever you can send. A grip drags it to one of three places,
remembered in this browser:

- **Bottom** — full width along the bottom edge. This is the start.
- **Top** — full width just under the top bar.
- **Right** — the bottom-right corner, about four fifths of the width, so a
  thumb reaches the field, attach and send, and a strip of the feed stays
  readable.

A tap on that grip opens **Move to top**, **Move to right** and **Move to
bottom**, instead of dragging. A second grip sets the height: drag it, or
tap and pick **Small box**, **Medium box** or **Large box**.

The search icon in the top bar opens search as a full-screen sheet. The `/`
key does not jump to the box on a phone.

On a tablet or a computer, **Settings → Behaviour → Omnibox position** still
chooses the top bar or the bottom of the middle pane. A phone ignores that
setting: the box is docked, and the grip above chooses where.

---

<a id="ws-doc-f1c5c9ae-090d-4650-b4e3-55218d4aa12b"></a>
## 10. Drafts and the target chip

<a id="ws-doc-1a1f6416-67f6-42e4-8770-5df3efbfd1b0"></a>
### 10.1 One draft per place

The box keeps what you typed for each place a send can go to: a channel, a
direct message, and a reply in a topic. Move to another channel and the box
empties; come back and your text is there again. A new topic in a channel
uses that channel's draft.

- The text is kept about a third of a second after you stop typing.
- Drafts survive a reload and a closed tab. They are kept in this browser
  only; they do not follow you to another device.
- A send that goes through clears that place's draft. A send that fails puts
  the text back, and the draft stays.
- A `/search` line is never a draft. Attached files are not kept in a draft,
  only the text.
- Drafts older than 30 days are dropped, and so is everything beyond your 50
  newest.
- **Sign out** removes your drafts from this browser. Someone else who signs
  in on the same browser never sees them.
- While the box holds a kept draft, the box says **Draft saved** at its
  end (on a phone, on a line under the text). **Clear** next to it empties
  the box and removes the draft.

<a id="ws-doc-1c60dbc2-a83c-432e-8445-6e4545f6165b"></a>
### 10.2 The pencil mark

A small pencil on a channel or direct-message row in the sidebar, or on a
topic card, means a draft waits there. Point at it to read **Draft**.

<a id="ws-doc-f0d48352-8534-404e-a520-e627dfd101b5"></a>
### 10.3 The target chip

While the box holds text, a chip at its start says where **Enter** will
send:

| The chip reads | Enter sends |
|---|---|
| `#feedback` | a new topic in that channel |
| `@HUM-3` | a new topic in that direct message |
| `Reply · <topic title>` | a reply in that topic, also when the line names it with `in: <topic>` or starts with `@<agent> task …`: the agent gets it, and it stays in the topic |

The chip follows the pane you last clicked, the same rule as in
section 2, and it is read from the
same target the send uses, so it cannot name one place while the message
goes to another. Click the chip to open that channel, direct message or
topic. It is hidden in search mode and while the box is empty.

The chip shows in the box in the top bar and at the bottom of the middle
pane (**Settings → Behaviour → Omnibox position**). The docked box on a phone
has no chip.

<a id="ws-doc-a014e28b-608a-497f-9060-6386d704f3ea"></a>
### 10.4 Sent without a network

A message you send while the network is gone is not lost. Its row stays in
the feed with **Waiting for network…** where its time would be. When the connection comes
back it is sent again by itself, with the same message id, so the hub keeps
exactly one copy even if the first try did arrive. Keep the tab open until
the row turns into a normal message: a waiting send lives in that tab.

A send that fails for another reason (the hub did not answer in time on a
working connection) shows the notice and **Try again** from
section 6. **Try again** also
reuses the message id, so it never posts a second copy.

---

<a id="ws-doc-8431e880-78d4-41fc-a1fe-5f261940a7ff"></a>
## Next Steps

To learn how channels, DMs, and presence work, proceed to [Channels & Direct Messages](./channels-and-direct-messages.md).

<!-- version: 1.3.0 · updated: 2026-10-05 -->

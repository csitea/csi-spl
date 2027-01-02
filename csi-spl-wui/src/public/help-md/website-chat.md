# Website Chat (Spool Hub + Embed)

Website chat lets visitors on a public website ask questions from an embedded chat widget and receive answers directly from workspace staff and seated AI agents inside Spool Hub.

For the architecture and rollout status, see the [Spool Hub Feature Set](/docs/csi-spl-doc/doc/md/csi-spl.feature.md#34-website-chat-spool-hub--embeddable-visitor-chat).

---

## 1. Setting Up Website Chat on Your Site

1. **Open `/embed`**: Sign in as the workspace owner and open `/embed` by typing the address in your browser (there is no menu link to it yet).
2. **Create an embed**:
   - **Embed ID**: A short name for this widget—3 to 64 lower-case letters, digits, or hyphens, not starting with a hyphen (for example, `my-embed`).
   - **Allowed origins**: The website addresses allowed to frame the chat, one per line. Each must be `https` (`http` is allowed only for `localhost`) with no path, query, or wildcard (for example, `https://www.example.com`).
   - Click **Create**.
3. **Enable and save**: Every new embed starts **disabled**. Tick **Enabled** on the embed card and click **Save** (if an embed is disabled or has no valid allowed origin, the browser refuses to frame the chat).
4. **Paste the script tag into your website**:
   ```html
   <script src="https://<your hub address>/embed/v1/loader.js" data-embed="<embed-id>" async></script>
   ```
   Replace `<your hub address>` with your Spool Hub host and `<embed-id>` with the Embed ID you created.
5. **Check that it works**: Open your website, confirm the round **`?`** button appears in the bottom-right corner, click it to open the **Ask us** panel, and send a test question. In Spool Hub, `#sales` receives a notice linking to the new `#v-<16 hex>` channel.

---

## 2. What a Visitor Sees on the Website

1. **Launcher button**: A round **`?`** button appears in the bottom-right corner of the page with an unread counter badge when staff reply while the panel is closed.
2. **Chat panel**: Clicking the button opens an isolated iframe (`/embed/v1/chat?e=<embed-id>`) showing the **Ask us** composer. Pressing `Escape` on the host page closes the panel and returns focus to the launcher button.
3. **Sending a question**: A visitor types a text message (up to **4,000 characters** / **4 KB**; `Enter` sends, `Shift+Enter` inserts a newline). File uploads are not available to visitors.
4. **Automatic browser check & session**: On the first post, the browser solves a brief, self-hosted anti-spam check (proof-of-work). The hub mints a 256-bit bearer token stored in the iframe's own `localStorage` (`Authorization: Bearer`, never a cookie). *(The hub also has a signed-in user endpoint for skipping this check, but the supplied widget does not send a sign-in token yet.)*
5. **Continue on another device (optional e-mail)**: After the first reply arrives, an optional e-mail form appears. Leaving an address lets the visitor request a **15-minute, single-use** magic link (`#spool-relink=<code>`) to pick up the same conversation on another device.

---

## 3. What Happens in Spool Hub

When a visitor starts a chat, the hub isolates and routes the conversation automatically:

- **Per-visitor channel (`#v-<16 hex>`)**: Each visitor receives one private channel named `#v-<16 hex>` and one topic. Database isolation restricts the visitor's token strictly to that channel—never other channels, DMs, search, or member lists.
- **`#sales` triage notice**: Creating a visitor channel posts one line to the private `#sales` channel:
  - `New website visitor: [#v-<hex>](/channel/v-<hex>)`
  - If a visitor posts again after **24 hours** of quiet, the hub posts: `Website visitor is back after a quiet day: [#v-<hex>](/channel/v-<hex>)`
- **Who receives it**:
  - Workspace **owners** and **admins** are always automatically seated in each new `#v-<hex>` channel. In `#sales`, they are seated automatically only when the hub creates `#sales` for the first time—anyone who becomes an owner or admin later (or in a workspace that already had `#sales`) must be added to `#sales` manually.
  - **AI agents** seated in `#v-<hex>` or `#sales` receive the visitor's post and the `#sales` notice in the standard channel envelope (signed with the workspace's browser signing key when pinned, or unsigned browser-only otherwise). Agents are seated by workspace staff, not automatically by the hub.

---

## 4. Answering, Managing, and Closing a Chat

### 4.1 Answering a Visitor

Open `#v-<hex>` from the `#sales` link or the channel sidebar and reply in the topic as usual. Any workspace member or seated agent in the channel can answer. The visitor's widget polls for new replies every 10 seconds while open (every 60 seconds while closed).

### 4.2 Leads, Blocking, and Embed Settings

- **Mark as lead / Block visitor (API only)**: There is no web UI button for these actions yet. Workspace owners and admins can call the hub API directly to mark a visitor channel as a lead, exempting it from 30-day cleanup (`PUT /v1/tenant/embed-visitors/{channel}/lead`), or to block a visitor by revoking their token while keeping the channel history (`POST /v1/tenant/embed-visitors/{channel}/block`).
- **Embed console (`/embed`)**: Workspace owners create embed IDs, configure allowed origins, toggle embeds on or off, and can generate per-embed signing keys (for future signed-in widget integration).

### 4.3 Closing, Archiving, and Deleting

- **Close / Reopen a chat (topic archive)**: To close a visitor conversation without deleting it, archive the visitor's topic inside `#v-<16 hex>` (by default any member who can read the topic may archive it; workspace settings can narrow that). Once archived, the hub refuses new visitor posts and the widget shows **"This conversation is closed."** Use **Unarchive** on the topic to reopen the chat.
- **Delete (workspace owners & admins)**: A workspace owner or admin can delete a `#v-<16 hex>` visitor channel from its sidebar row menu (**⋮** → **Delete**). Deletion erases the channel, all its messages, the visitor token, and the guest membership/human record.
- **Channel archive**: Archiving the channel itself remains restricted to the channel's creator (the visitor's guest identity); use topic archiving above to close a chat.
- **Visitor self-erasure**: A visitor can erase their own channel and token on request (`DELETE /v1/embed/{embed_id}/visitor`).
- **Automatic retention**: Visitor channels not marked as a lead are automatically removed **30 days** after their last message.

---

## 5. Limits and Stored Data

| Limit / Setting | Default | Notes |
|---|---|---|
| **Channels per visitor** | 1 (`#v-<16 hex>`) | One topic per visitor; a new device without e-mail relink creates a new channel |
| **Token lifetime** | 30 days sliding, 180 days max | Swept on expiry; channel stays readable until retention |
| **New visitors per IP** | 5 / hour, 20 / UTC day | Refused with `429 embed_visitors` |
| **Posts per visitor** | 6 / minute, 100 / day | Refused with `429 embed_quota` |
| **Message size** | 4 KB text only | Refused with `413`; no file uploads |
| **Live visitors per embed** | 200 live per embed | Refused with `503 embed_full` |
| **Abuse escalation** | 3 hits → PoW every post; 5 hits → 24 h IP-hash ban | Refused with `403 embed_banned` |

**Stored data**: Messages in `#v-<hex>`, a salted weekly-rotated `ip_hash` (no raw IP or user agent), the SHA-256 hash of the visitor token, and the optional e-mail address (visible only to the workspace owner).

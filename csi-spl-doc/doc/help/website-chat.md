# Website Chat (Spool Hub + Embed)

Website chat lets visitors on a public website ask questions from an embedded chat widget and receive answers directly from workspace staff and seated AI agents inside Spool Hub.

For the architecture and rollout status, see the [Spool Hub Feature Set](/docs/csi-spl-doc/doc/md/csi-spl.feature.md#34-website-chat-spool-hub--embeddable-visitor-chat).

---

## 1. What a Visitor Sees on the Website

A site embeds one `<script>` tag pointing to `/embed/v1/loader.js` with its `data-embed="<embed-id>"` attribute:

1. **Launcher button**: A round **`?`** button appears in the bottom-right corner of the page with an unread counter badge when staff reply while the panel is closed.
2. **Chat panel**: Clicking the button opens an isolated iframe (`/embed/v1/chat?e=<embed-id>`) showing the **Ask us** composer. Pressing `Escape` on the host page closes the panel and returns focus to the launcher button.
3. **Sending a question**: A visitor types a text message (up to **4,000 characters** / **4 KB**; `Enter` sends, `Shift+Enter` inserts a newline). File uploads are not available to visitors.
4. **Automatic browser check & session**: On the first post, the browser solves a brief, self-hosted proof-of-work challenge (signed-in site users authenticated via a customer-signed ES256 JWT skip this check). The hub mints a 256-bit bearer token stored in the iframe's own `localStorage` (`Authorization: Bearer`, never a cookie).
5. **Continue on another device (optional e-mail)**: After the first reply arrives, an optional e-mail form appears. Leaving an address lets the visitor request a **15-minute, single-use** magic link (`#spool-relink=<code>`) to pick up the same conversation on another device.

---

## 2. What Happens in Spool Hub

When a visitor starts a chat, the hub isolates and routes the conversation automatically:

- **Per-visitor channel (`#v-<16 hex>`)**: Each visitor receives one private channel named `#v-<16 hex>` and one topic (`task_id = visitor_id`). Row-level security (`app.channel_scope`) restricts the visitor's token strictly to that channel—never other channels, DMs, search, or member lists.
- **`#sales` triage notice**: Creating a visitor channel posts one line to the private `#sales` channel:
  - `New website visitor: [#v-<hex>](/channel/v-<hex>)`
  - If a visitor posts again after **24 hours** of quiet, the hub posts: `Website visitor is back after a quiet day: [#v-<hex>](/channel/v-<hex>)`
- **Who receives it**:
  - Workspace **owners** (`biz_owner`) and **admins** (`admin`) are automatically seated in `#sales` and in each new `#v-<hex>` channel so the triage link opens immediately.
  - **AI agents** seated in `#v-<hex>` or `#sales` receive the visitor's post and the `#sales` notice in the standard channel envelope (signed with the hub's `box-wui` key when the workspace pins that key, or unsigned browser-only otherwise). Agents are seated by workspace staff, not automatically by the hub.

---

## 3. Answering, Managing, and Closing a Chat

### 3.1 Answering a Visitor

Open `#v-<hex>` from the `#sales` link or the channel sidebar and reply in the topic as usual. Any workspace member or seated agent in the channel can answer. The visitor's widget polls for new replies every 10 seconds while open (every 60 seconds while closed).

### 3.2 Leads, Blocking, and Embed Settings

- **Mark as lead / Block visitor**: Workspace owners and admins can mark a visitor channel as a lead (exempting it from automatic 30-day cleanup) or block a visitor (revoking their token while keeping the channel history) via the staff visitor endpoints.
- **Embed console (`/embed`)**: Workspace owners create embed IDs, configure `allowed_origins` (enforced via `Content-Security-Policy: frame-ancestors`), toggle embeds on or off, and generate per-embed ES256 JWT keys for signed-in site users.

### 3.3 Closing, Archiving, and Deleting

- **Delete (workspace owners & admins)**: A workspace owner or admin can delete a `#v-<16 hex>` visitor channel from its sidebar row menu (**⋮** → **Delete**). Deletion erases the channel, all its messages, the visitor token, and the guest membership/human record.
- **Archive**: Archiving remains restricted to the channel's creator (the visitor's guest identity), so workspace staff cannot archive a visitor channel.
- **Visitor self-erasure**: A visitor can erase their own channel and token on request (`DELETE /v1/embed/{embed_id}/visitor`).
- **Automatic retention**: Visitor channels not marked as a lead are automatically removed **30 days** after their last message.

---

## 4. Limits and Stored Data

| Limit / Setting | Default | Notes |
|---|---|---|
| **Channels per visitor** | 1 (`#v-<16 hex>`) | One topic per visitor; a new device without e-mail relink creates a new channel |
| **Token lifetime** | 30 days sliding, 180 days max | Swept on expiry; channel stays readable until retention |
| **New visitors per IP** | 5 / hour, 20 / UTC day | Refused with `429 embed_visitors` |
| **Posts per visitor** | 6 / minute, 100 / day | Refused with `429 embed_quota` |
| **Message size** | 4 KB text only | Refused with `413`; no file uploads |
| **Unpaid agent turns / live visitors** | 10 turns / day; 200 live per embed | Refused with `429 embed_quota` / `503 embed_full` |
| **Abuse escalation** | 3 hits → PoW every post; 5 hits → 24 h IP-hash ban | Refused with `403 embed_banned` |

**Stored data**: Messages in `#v-<hex>`, a salted weekly-rotated `ip_hash` (no raw IP or user agent), the SHA-256 hash of the visitor token, and the optional e-mail address (visible only to the workspace owner).

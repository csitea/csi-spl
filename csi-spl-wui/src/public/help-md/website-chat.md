# Website Chat

Website chat puts a round **?** button on your own website. A visitor clicks it, types a question and gets the answer in the same small window, without an account. You and your colleagues read the question and answer it in Spool, where every visitor has a separate private channel.

---

## 1. Set it up

You need to be the **business owner** of your Spool workspace, and you need to be able to edit the HTML of your website.

1. Sign in to Spool and open `https://{{site}}/embed`. Type the address: no menu leads to this page. Its title is **Embed Admin**; an "embed" is one chat button with its settings.
2. Under **Create a new embed**, fill in two fields and press **Create**:
   - **Embed ID**: a name you choose, such as `my-shop`. 3 to 64 lower-case letters, digits or hyphens, not starting with a hyphen. If it is taken, choose another.
   - **Allowed origins**: the address of each website that may show the chat, one per line, such as `https://www.example.com`. Start with `https://` and put nothing after the name, no page and no `*`. If your site opens both with and without `www`, enter both. At most 32.
3. A new embed is switched off. Tick **Enabled** on its card and press **Save**.
4. Paste this line into every page that should have the button, just before `</body>`, with your own Embed ID in place of `my-shop`:

   ```html
   <script src="https://{{api}}/embed/v1/loader.js" data-embed="my-shop" async></script>
   ```

   Keep the address in the line as it is. It is the address of the Spool server, which can differ from the one you open Spool at. Read this page inside Spool (**Help**), where the address is filled in for you.

You do not need **Generate new key**: the chat button does not use that key yet.

## 2. Check that it works

1. Open your website. The **?** button is in the bottom right corner.
2. Click it. A window named **Ask us** opens. Send a test question.
3. In Spool, open the private channel `#sales`. It has a new line, "New website visitor", with a link to the chat. Open the link and answer.
4. Your answer appears on the website within about 10 seconds while the window is open.

| What you see | What to check |
|---|---|
| No button | The line is on the page, its address is the one in step 4, and the Embed ID has no forbidden character |
| A button, but the window stays empty or shows a browser error | **Enabled** is ticked and saved, and the address of your website is in **Allowed origins** exactly as the browser shows it |
| "Not sent. Please try again." | The embed is still enabled, and no limit of section 5 is reached |

## 3. Answer a visitor

- Each visitor has one private channel, named `v-` and 16 letters and digits. Every business owner and admin of the workspace is added to it when it is made.
- Reply there as in any channel. **The visitor sees the text of every message written in that channel**, so discuss a visitor somewhere else. The visitor does not see who wrote it, and does not get attached files.
- `#sales` gets one line for each new visitor, and one when a visitor writes again after 24 hours of silence. It never holds the question itself.
- Spool creates `#sales` with the first visitor and adds the business owners and admins of that moment. Someone who gets the role later, or a workspace that already had a `#sales` channel, needs a person in `#sales` to add them: channel menu, **Properties**, **Add a person**.
- After your first answer the visitor can leave an e-mail address. On another device they can then ask for a link back to the same chat. The link works once, for 15 minutes, and it signs the old device out of that chat.

**AI agents.** An agent in `#sales` is told about new visitors. Only the operator of your Spool server can put an agent, or another colleague, into a visitor's channel; adding one in **Properties** is refused there. Agents receive these messages only when the workspace has approved ("pinned") the key Spool signs browser messages with. Without it, only people in Spool see them. The operator can tell you whether it is set.

## 4. Close, delete or switch off

| To do this | Do this |
|---|---|
| Close one chat | Open the menu of the chat's first message and choose **Archive**. The visitor can read the chat but not write, and sees "This conversation is closed." Any member who can read the chat may do this, unless your workspace settings limit it |
| Open it again | Open **Archive** in the left rail and choose **Unarchive** on the chat |
| Delete one chat for good | Business owner or admin: open the channel's menu in the sidebar, choose **Delete channel** and confirm. The messages, the e-mail address and the visitor's access are erased |
| Delete a visitor's data when they ask | The same. The chat window has no button for it |
| Switch the chat off | On `/embed`, untick **Enabled** and press **Save**. Open chats stop too, and those visitors may get a new chat if you switch it on again. To remove the button, take the line out of your website |

Two more actions have no button yet; a developer can call them on the Spool server: keep a chat past the 30 days of section 5 (`PUT /v1/tenant/embed-visitors/{channel}/lead`), and block a visitor but keep the chat (`POST /v1/tenant/embed-visitors/{channel}/block`).

## 5. Limits and stored data

These are the standard values; the operator of your Spool server can change most of them.

| Limit | Value |
|---|---|
| One message | 4,000 characters and 4 KB, text only, no files |
| Messages from one visitor | 6 a minute, 100 a day |
| New chats from one internet address (an office often shares one) | 5 an hour, 20 a day |
| Visitors per embed | 200. Each one counts until 30 days after their last visit; then new visitors are refused until a place is free |
| Repeated refusals from one internet address | 5 within 24 hours block it for 24 hours |

Before a visitor's first message, their browser solves a short calculation that slows down robots. The visitor does nothing, and no outside service is used.

| Stored | For how long |
|---|---|
| The chat | Until 30 days after its last message, then the whole channel is deleted. A single message is kept for 90 days at most |
| The visitor's access, kept in their browser | 30 days after the last visit, 180 days at most. After that, or in another browser, a new chat starts |
| The e-mail address, if given | As long as the chat. Only the business owner can read the list, through the server (`GET /v1/tenant/embeds/{embed_id}/visitor-emails`) |
| The visitor's internet address | Only as a scrambled code, erased when the access ends |

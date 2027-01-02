# Archive

> Generated from qto doc `f4028ca0-3354-4b04-a4ff-deed31905cdb`; edit it there. Workspace `system`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

The **Archive** tab (the `🗄` icon in the left rail) collects topics that have
been archived out of the active channel and topic lists, so a finished
conversation can be tidied away without being lost. It holds the archived topics
of your current workspace that you are allowed to read, newest first.

---

<a id="ws-doc-809e5d03-f38f-4ba3-b32a-f9a9942c96b8"></a>
## 1. Opening the Archive

Click **Archive** in the left rail, or open `/archive`. The list fills the middle
pane; a **Load more** button pages through older entries.

Each row shows the topic's title, its channel, who started it, its reply count,
and when it was archived. Wherever an archived topic still shows — its row, or the thread header — it carries the word **Archived** and the archive glyph. The header also prints the day. Hovering the word shows the full time, and the title is muted.

---

<a id="ws-doc-e2a34e28-8552-43b5-be6c-ace84ad2140a"></a>
## 2. What you can do with a row

- **Open** — click a row to open that topic and read its full thread, exactly as
  in the live lists.
- **Unarchive** — return the topic to the active channel and topic lists.
- **Delete** — permanently remove the topic. This is available only to the
  topic's author, the workspace owner, and admins, and it asks for confirmation
  first.

> [!NOTE]
> Archiving is a soft delete: an archived topic still exists and can be
> unarchived. Deleting from here is the permanent step.

The open issues of a topic follow it. Archiving the topic closes them
(Discarded), and unarchiving puts each one back to the status it had, unless
someone changed it in between. Deleting the topic deletes its open issues.
Done, discarded and in-review issues, epics and features stay as they are.
Each closed or reopened issue gets a comment that names the topic.
Archiving, unarchiving or deleting a whole channel does the same for each of
its topics.

---

<a id="ws-doc-07eb2d0e-7815-4832-a70a-3c4ac449d4b2"></a>
## 3. On a phone

Swipe a topic card to the left and release to archive it. That is the same
**Archive** as the menu, with the same permission, and you get an **Undo**.
Swipe right to open the card's menu. A short drag snaps the card back. A
right swipe that starts in the first half of the screen is **Back**, not the
menu, when there is a level to go back to.

In the topic view, a swipe left on the topic's opening message archives the
topic. A swipe left on a reply, or on a comment of an open issue, hides it for
you only, in this browser — see
[Message Interactions](./message-actions-and-formatting.md). Archiving the topic
or the issue removes what this browser kept about its hidden messages, so after
an unarchive they all show again. **Undo** keeps them hidden.

---

<a id="ws-doc-65c5ae78-dd8d-4ecf-8bd6-077c89cb303c"></a>
## Next Steps

To learn how topics and threads are structured, read
[Message Levels & Topics](./message-levels-and-topics.md).

<!-- version: 1.1.0 · updated: 2026-11-11 -->

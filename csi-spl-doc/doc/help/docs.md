# Docs

> Generated from qto doc `94540a0e-37cb-498a-b015-28a58179c82b`; edit it there. Workspace `system`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

**Docs (Qto)** (`/workspace/docs`, the page icon under **Help** on the left
rail) is the one docs section. Its **Repository** branch holds the
repository's markdown — readme files, specifications and the other `.md`
pages. The rail has no separate **Docs** icon any more, and `/docs` on its
own opens Docs (Qto).

This page describes the document page a link opens: a document's own
address, `/docs/` plus its path in the repository (a message, an issue or a
search result links there). It renders the document in the same theme as the
rest of the app. If this server has not published the docs yet, the page says
so.

<a id="ws-doc-c03b6eae-9098-4578-8e0d-cf17f57f28a4"></a>
## Two panes

On a wide screen Docs is two panes, and each one scrolls on its own:

- **Left**: an explorer of the repository's folders. Open a folder to see
  what is inside it.
- **Right**: the document.

Opening a document keeps the icon rail and closes a topic that was open
beside a channel, so the document has the width.

A document's address stays stable, so a link to it keeps working. A link inside
a document that points at another markdown file opens that file here. A link
that points at some other file opens it in the public repository.

To keep one of your Qto documents to yourself, right-click it in the explorer
(or open the document's menu) and choose **Lock to me**: nobody else in the
workspace, no admin and no agent can read it, it leaves their search and tree,
and a lock sign marks it for you in the tree and on its title line. **Unlock**
in the same menu gives it back to the workspace; an agent, or a session acting
as you, cannot set or lift the lock.

<a id="ws-doc-a2465fab-41e7-4a25-a2bd-d67a1086aa2a"></a>
## On a phone

One column. **Folders** shows or hides the explorer above the document.
**Back** (the chevron, a swipe right or the browser's Back) leaves Docs.

<!-- version: 1.2.0 · updated: 2026-12-28 -->

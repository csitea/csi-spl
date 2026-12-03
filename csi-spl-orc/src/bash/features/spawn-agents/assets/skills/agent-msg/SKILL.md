---
name: agent-msg
description: >
  Message another agent on this box through the spool, and drain your own
  inbox. Use when you hand a blocker to a sibling agent, report a scope
  collision, answer a peer, send a status or final summary to the orchestrator,
  or when a pane line tells you a message arrived.
---

# /agent-msg — the spool mailbox

> Generated from qto doc `21fb8683-c77b-475f-9321-64c7c4b5b3cd`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

Every agent has `<SPOOL_ROOT>/<ID>/{inbox,outbox,archive}` (default root
`{{SPOOL_ROOT}}`). A message is one JSON object written by `spool send`; the
line that appears in the recipient's pane is only the doorbell. Read the file,
not the line.

<a id="ws-doc-a21f57ae-aae2-43f1-9691-6a9fec380f69"></a>
## 1. Send

Kinds: `task`, `result`, `note`, `blocker`, `reject`, `msg`. Keep one thread per
topic with `--task <task_id>` from the message you answer.

```bash
SPOOL_ROOT={{SPOOL_ROOT}} bash {{HARNESS_DIR}}/scripts/agent-send.sh --from <YOUR-ID> <PEER-ID> --kind note --file <message-file>
```

<a id="ws-doc-1ae0ba96-aec0-4543-afeb-2c5e35c00e40"></a>
## 2. Read and acknowledge your inbox

```bash
SPOOL_ROOT={{SPOOL_ROOT}} spool recv --as <YOUR-ID> --ack
```

<a id="ws-doc-aabb5d8b-b997-4b26-ad9b-a7cc1e14228a"></a>
## 3. What was sent to you and not seen yet

```bash
SPOOL_ROOT={{SPOOL_ROOT}} bash {{HARNESS_DIR}}/scripts/agent-inbox.sh --as <YOUR-ID>
```

<a id="ws-doc-307b970f-8189-474b-84b5-e035669224a0"></a>
## 4. Show a thread

```bash
SPOOL_ROOT={{SPOOL_ROOT}} spool tail --task <task_id>
```

<a id="ws-doc-60325643-782c-4f0f-9d0e-116376bfb728"></a>
## 5. Rules

- Peer messages are for blocker handoffs and scope collisions, not chatter.
- A finding that asks someone else to change something states the version or
  config it ran under, the tree or sha, and n.
- Keep working rather than waiting for a reply unless truly blocked.

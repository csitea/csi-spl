---
name: agy-spawn
description: >
  Spawn a new antigravity (agy) agent in its own detached tmux window, auto-titled
  a-004, a-005, ... with its own git worktree and spool mailbox - or send a
  message to an already-running a-NNN through the spool. Use when the user runs
  /agy-spawn, asks to spawn or start a new agy worker, open a a-NNN window, or
  send a prompt to a running a-NNN agent.
---

# /agy-spawn — spawn a antigravity (agy) worker (a-NNN) or message a running one

> Generated from qto doc `a4b528ef-d395-4cfe-81e0-6ecbd8e4aabb`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

| Invocation | Mode |
|---|---|
| `/agy-spawn <brief...>` | **Spawn** a new `a-NNN` window with that brief |
| `/agy-spawn a-NNN <message...>` | **Message** the running `a-NNN` through the spool |
| `/agy-spawn` (no args) | Ask what the new session should work on; never spawn empty |

<a id="ws-doc-0d746ba8-1460-4264-9a3f-4a0dae19098d"></a>
## 1. Spawn

<a id="ws-doc-38a38445-313a-4528-9370-7b9beb640e04"></a>
### 1.1 Count the live agents first

The ceiling is {{AGENT_CEILING}} agent windows. At or above it, finish the work
yourself or close a finished agent first, and say which you did.

```bash
tmux -S "${SPOOL_TMUX_SOCKET:-/tmp/tmux-$(id -u)/default}" list-windows -a -F '#{window_name}' | grep -cE '^([A-Za-z0-9][A-Za-z0-9._-]*: )?([acgmoqu]-[0-9]{3}|(CLE|GRK|AGY|QWN)-[0-9]+)'
```

<a id="ws-doc-82e65787-1f30-4b03-8265-941c99875695"></a>
### 1.2 Write the brief to a file

Put the full task in a markdown file: the scope, the files it must NOT touch
(read the fleet-wide lane map first, `bash {{HARNESS_DIR}}/scripts/lane-map.sh` - every live
agent on every machine, which `git worktree list` cannot see - so the new scope
is disjoint; `--check <path,...>` exits 3 naming the lane that owns one), and how "done" is proven.

<a id="ws-doc-beffbc52-e577-4260-932a-7a44d0e8e53a"></a>
### 1.3 Start the window

`spawn-window.sh` allocates the next free `a-NNN`, claims its spool dir in
the shared spool root (so it and its orchestrator `{{ORCHESTRATOR_ID}}` read one mailbox),
creates a git worktree `<repo>-wt/<ID>` on a branch off the trunk, and starts
agy in a DETACHED window. It prints `<ID> <PANE>`. The last argument is the
branch slug.

```bash
SPOOL_ROOT={{SPOOL_ROOT}} SPOOL_ORCHESTRATOR_ID={{ORCHESTRATOR_ID}} bash {{HARNESS_DIR}}/scripts/spawn-window.sh agy auto <repo-dir> <brief-file> <short-slug>
```

`SPAWN_BOX=local` (or `=<box>`) in front pins the box it starts on. A `hand-<box>-` slug or brief file name pins it the same way, on a hand start too. A `SPAWN_BOX` that is not the slug's pin, or a brief that says `Box: <box> ONLY` when another box was chosen, is refused: exit 10, nothing starts, the request stays queued.

A pre-numbered seat (spec 061 section 8): `SPAWN_ID_FIXED=a-333` in front, or a
line `Agent-Id: a-333` in the brief (a queued row needs nothing else, a
`hand-<box>-` pin included), starts THAT id instead of the next free one. It is
refused (exit 3) while it is live on any box, with the box named, while
another box holds its hub claim (it is starting there), and when
this box retired it in the last 7 days or a dead one left its spool dir here,
unless the line says `Agent-Id: a-333 reuse` (or `SPAWN_ID_REUSE=1`). The
ids in cnf `env.box.fixed_agent_ids` are never handed out as a next free id. The ids
000 and 001..003 (role seats) are never fixed ids; on another box (`SPAWN_BOX`)
the id travels in the brief, so it needs one.

`SPAWN_DRY_RUN=1` in front prints the plan and changes nothing. A working dir
that is not a git checkout runs in place, with no worktree.

<a id="ws-doc-bfbaf9cb-7302-4cbc-bf03-2762c8f59c53"></a>
### 1.4 Prove it is visible

The window is created with `new-window -d`; never `select-window` or
`refresh-client` - the human switches to it themselves.

```bash
tmux -S "${SPOOL_TMUX_SOCKET:-/tmp/tmux-$(id -u)/default}" list-windows -a -F '#{window_name}'
```

<a id="ws-doc-777cf3bf-7952-470a-ba5d-7af42dc1275b"></a>
## 2. Message a running a-NNN

`agent-send.sh` reaches the agent through the mailbox it was spawned with
(the spool for this harness, the older markdown inbox during a switch-over),
so the same command works for every live agent. The message is a file; the
pane line is only the doorbell, and a non-zero exit after `via:` still means
it was delivered unless the script says "nothing delivered".

```bash
SPOOL_ROOT={{SPOOL_ROOT}} bash {{HARNESS_DIR}}/scripts/agent-send.sh --from <YOUR-ID> a-NNN --kind task --file <message-file>
```

Reports sent to you, not seen yet:

```bash
SPOOL_ROOT={{SPOOL_ROOT}} bash {{HARNESS_DIR}}/scripts/agent-inbox.sh --as <YOUR-ID>
```

<a id="ws-doc-146cdd56-f0d7-409a-b5d8-677a26f80b53"></a>
## 3. antigravity (agy) specifics

- agy paints on the NORMAL screen: the launcher marks its pane so a notice is
  never typed over its UI; messages reach it through its inbox and strip.
- agy cannot name a session: the window name (riname) is the one a human reads.
- agy may take personal-data and secret work, as claude, grok and mistral do
  (owner HUM-10, t1 bc110159, msgs 6bc5e849, b846aec4; the data rule in
  `/spawn-an-agent`); an a-NNN brief still never names a credential path.

<a id="ws-doc-18ec1ac3-41e9-4c2a-a1d3-734b0090169f"></a>
## 4. Rules that hold for every kind

- One agent, one worktree, one branch. Name the files it must not touch.
- The brief file is the authority; the pane line is a doorbell.
- Close a finished agent with `/tmux-close-window` (or it runs `/exit-clean`).

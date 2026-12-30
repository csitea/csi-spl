---
name: qwen-spawn
description: >
  Spawn a new Qwen Code (qwen) agent in its own detached tmux window, auto-titled
  q-004, q-005, ... with its own git worktree and spool mailbox - or send a
  message to an already-running q-NNN through the spool. Use when the user runs
  /qwen-spawn, asks to spawn or start a new qwen worker, open a q-NNN window, or
  send a prompt to a running q-NNN agent.
---

# /qwen-spawn — spawn a Qwen Code (qwen) worker (q-NNN) or message a running one

> Generated from qto doc `95a0aa8c-c65d-4144-8444-a3067cfef4c1`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

| Invocation | Mode |
|---|---|
| `/qwen-spawn <brief...>` | **Spawn** a new `q-NNN` window with that brief |
| `/qwen-spawn q-NNN <message...>` | **Message** the running `q-NNN` through the spool |
| `/qwen-spawn` (no args) | Ask what the new session should work on; never spawn empty |

<a id="ws-doc-8871a723-68a1-46c6-addd-8ef88e150459"></a>
## 1. Spawn

<a id="ws-doc-fab5f145-3762-4a7c-8207-ca278d85a9fe"></a>
### 1.1 Count the live agents first

The ceiling is {{AGENT_CEILING}} agent windows. At or above it, finish the work
yourself or close a finished agent first, and say which you did.

```bash
tmux -S "${SPOOL_TMUX_SOCKET:-/tmp/tmux-$(id -u)/default}" list-windows -a -F '#{window_name}' | grep -cE '^([A-Za-z0-9][A-Za-z0-9._-]*: )?([acgmoqu]-[0-9]{3}|(CLE|GRK|AGY|QWN)-[0-9]+)'
```

<a id="ws-doc-6ac1ebf8-1f7c-4afb-8abd-ac77d7d6f4b3"></a>
### 1.2 Write the brief to a file

Put the full task in a markdown file: the scope, the files it must NOT touch
(read the fleet-wide lane map first, `bash {{HARNESS_DIR}}/scripts/lane-map.sh` - every live
agent on every machine, which `git worktree list` cannot see - so the new scope
is disjoint; `--check <path,...>` exits 3 naming the lane that owns one), and how "done" is proven.

<a id="ws-doc-2b649fa8-6b93-46d9-9072-fabd98a10d93"></a>
### 1.3 Start the window

`spawn-window.sh` allocates the next free `q-NNN`, claims its spool dir in
the shared spool root (so it and its orchestrator `{{ORCHESTRATOR_ID}}` read one mailbox),
creates a git worktree `<repo>-wt/<ID>` on a branch off the trunk, and starts
qwen in a DETACHED window. It prints `<ID> <PANE>`. The last argument is the
branch slug.

```bash
SPOOL_ROOT={{SPOOL_ROOT}} SPOOL_ORCHESTRATOR_ID={{ORCHESTRATOR_ID}} bash {{HARNESS_DIR}}/scripts/spawn-window.sh qwen auto <repo-dir> <brief-file> <short-slug>
```

`SPAWN_BOX=local` (or `=<box>`) in front pins the box it starts on. A `hand-<box>-` slug or brief file name pins it the same way, on a hand start too. A `SPAWN_BOX` that is not the slug's pin, or a brief that says `Box: <box> ONLY` when another box was chosen, is refused: exit 10, nothing starts, the request stays queued.

`SPAWN_DRY_RUN=1` in front prints the plan and changes nothing. A working dir
that is not a git checkout runs in place, with no worktree.

<a id="ws-doc-ebf8c119-b695-43c1-87f1-8e140d82783f"></a>
### 1.4 Prove it is visible

The window is created with `new-window -d`; never `select-window` or
`refresh-client` - the human switches to it themselves.

```bash
tmux -S "${SPOOL_TMUX_SOCKET:-/tmp/tmux-$(id -u)/default}" list-windows -a -F '#{window_name}'
```

<a id="ws-doc-fcd46790-d4e3-4eb1-80b3-23667107307e"></a>
## 2. Message a running q-NNN

`agent-send.sh` reaches the agent through the mailbox it was spawned with
(the spool for this harness, the older markdown inbox during a switch-over),
so the same command works for every live agent. The message is a file; the
pane line is only the doorbell, and a non-zero exit after `via:` still means
it was delivered unless the script says "nothing delivered".

```bash
SPOOL_ROOT={{SPOOL_ROOT}} bash {{HARNESS_DIR}}/scripts/agent-send.sh --from <YOUR-ID> q-NNN --kind task --file <message-file>
```

Reports sent to you, not seen yet:

```bash
SPOOL_ROOT={{SPOOL_ROOT}} bash {{HARNESS_DIR}}/scripts/agent-inbox.sh --as <YOUR-ID>
```

<a id="ws-doc-d3f938c0-8668-494c-8329-8e5c4df05433"></a>
## 3. Qwen Code (qwen) specifics

- qwen is the cheap lane: mechanical, well-specified work. Its hosted endpoints
  are run by a third-party provider, so work that carries personal data or
  secrets (credentials, keys, customer data) never goes to it, and a q-NNN brief
  never names a credential path.
- Auth is set once by a human in the agent user's `~/.qwen/settings.json` and
  `~/.qwen/.env` (mode 0600). The launcher passes no key on any command line.
- qwen cannot name a session: the window name (riname) is the one a human reads.

<a id="ws-doc-877a086e-c79d-4a13-a6a5-514970687e7a"></a>
## 4. Rules that hold for every kind

- One agent, one worktree, one branch. Name the files it must not touch.
- The brief file is the authority; the pane line is a doorbell.
- Close a finished agent with `/tmux-close-window` (or it runs `/exit-clean`).

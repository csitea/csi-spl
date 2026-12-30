---
name: claude-spawn
description: >
  Spawn a new Claude Code agent in its own detached tmux window, auto-titled
  c-004, c-005, ... with its own git worktree and spool mailbox - or send a
  message to an already-running c-NNN through the spool. Use when the user runs
  /claude-spawn, asks to spawn or start a new claude worker, open a c-NNN window, or
  send a prompt to a running c-NNN agent.
---

# /claude-spawn — spawn a Claude Code worker (c-NNN) or message a running one

> Generated from qto doc `9cf6d0b2-7c2b-434d-979b-1124df1d264d`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

| Invocation | Mode |
|---|---|
| `/claude-spawn <brief...>` | **Spawn** a new `c-NNN` window with that brief |
| `/claude-spawn c-NNN <message...>` | **Message** the running `c-NNN` through the spool |
| `/claude-spawn` (no args) | Ask what the new session should work on; never spawn empty |

<a id="ws-doc-d3283523-a13c-4b30-8941-929e5a7a690e"></a>
## 1. Spawn

<a id="ws-doc-62825861-9b6d-4626-825e-90fc052cad23"></a>
### 1.1 Count the live agents first

The ceiling is {{AGENT_CEILING}} agent windows. At or above it, finish the work
yourself or close a finished agent first, and say which you did.

```bash
tmux -S "${SPOOL_TMUX_SOCKET:-/tmp/tmux-$(id -u)/default}" list-windows -a -F '#{window_name}' | grep -cE '^([A-Za-z0-9][A-Za-z0-9._-]*: )?([acgmoqu]-[0-9]{3}|(CLE|GRK|AGY|QWN)-[0-9]+)'
```

<a id="ws-doc-d0ccab27-5408-4a69-aae6-04eab86c6d30"></a>
### 1.2 Write the brief to a file

Put the full task in a markdown file: the scope, the files it must NOT touch
(read the fleet-wide lane map first, `bash {{HARNESS_DIR}}/scripts/lane-map.sh` - every live
agent on every machine, which `git worktree list` cannot see - so the new scope
is disjoint; `--check <path,...>` exits 3 naming the lane that owns one), and how "done" is proven.

<a id="ws-doc-a7f6172d-e802-4ecc-ba8e-123c28b80fd3"></a>
### 1.3 Start the window

`spawn-window.sh` allocates the next free `c-NNN`, claims its spool dir in
the shared spool root (so it and its orchestrator `{{ORCHESTRATOR_ID}}` read one mailbox),
creates a git worktree `<repo>-wt/<ID>` on a branch off the trunk, and starts
claude in a DETACHED window. It prints `<ID> <PANE>`. The last argument is the
branch slug.

```bash
SPOOL_ROOT={{SPOOL_ROOT}} SPOOL_ORCHESTRATOR_ID={{ORCHESTRATOR_ID}} bash {{HARNESS_DIR}}/scripts/spawn-window.sh claude auto <repo-dir> <brief-file> <short-slug>
```

In a fleet, an `auto` lane starts on the box with the fewest busy agents and prints `<ID>@<box> <PANE>`; `SPAWN_BOX=local` (or `=<box>`) pins it. A `hand-<box>-` slug or brief file name pins it the same way, on a hand start too. A `SPAWN_BOX` that is not the slug's pin, or a brief that says `Box: <box> ONLY` when another box was chosen, is refused: exit 10, nothing starts, the request stays queued.

A pre-numbered seat (spec 061 section 8): `SPAWN_ID_FIXED=c-333` in front, or a
line `Agent-Id: c-333` in the brief (a queued row needs nothing else, a
`hand-<box>-` pin included), starts THAT id instead of the next free one. It is
refused (exit 3) while it is live on any box, with the box named, while
another box holds its hub claim (it is starting there), and when
this box retired it in the last 7 days or a dead one left its spool dir here,
unless the line says `Agent-Id: c-333 reuse` (or `SPAWN_ID_REUSE=1`). The
ids in cnf `env.box.fixed_agent_ids` are never handed out as a next free id. The ids
000 and 001..003 (role seats) are never fixed ids; on another box (`SPAWN_BOX`)
the id travels in the brief, so it needs one.

`SPAWN_DRY_RUN=1` in front prints the plan and changes nothing. A working dir
that is not a git checkout runs in place, with no worktree.

Spawns in a parallel batch are serialised at the trust step: each one waits
for the box-wide trust lock, verifies its folder reads back as trusted, and
holds the lock a few seconds while its claude starts. A spawn whose trust does
not verify stops with an error, rather than leaving a window that sits on
"Is this a project you trust?".

In a git checkout the brief carries the DEPLOY-GATE footer, so every push
succeeds the first time:

- run `cd csi-spl-iac && ./run -a do_check_pre_push` before every push, and
  again after the rebase. It includes the lint parts: the CI scanners on the
  touched files.
- missing scanners are installed with `./run -a do_install_lint_tools`.
- never `SPL_PREPUSH_OVERRIDE=1` without the owner's go for that one push.
- after the push, check the scanner workflows on that sha
  (`gh run list --commit <sha>`) and fix a red one in the same lane.

<a id="ws-doc-4a03412e-e50b-4e4f-87d3-0235d2c56daf"></a>
### 1.4 Prove it is visible

The window is created with `new-window -d`; never `select-window` or
`refresh-client` - the human switches to it themselves.

```bash
tmux -S "${SPOOL_TMUX_SOCKET:-/tmp/tmux-$(id -u)/default}" list-windows -a -F '#{window_name}'
```

<a id="ws-doc-fd67164f-334b-4945-bb3b-0f26369b6dfb"></a>
## 2. Message a running c-NNN

`agent-send.sh` reaches the agent through the mailbox it was spawned with
(the spool for this harness, the older markdown inbox during a switch-over),
so the same command works for every live agent. The message is a file; the
pane line is only the doorbell, and a non-zero exit after `via:` still means
it was delivered unless the script says "nothing delivered".

```bash
SPOOL_ROOT={{SPOOL_ROOT}} bash {{HARNESS_DIR}}/scripts/agent-send.sh --from <YOUR-ID> c-NNN --kind task --file <message-file>
```

Reports sent to you, not seen yet:

```bash
SPOOL_ROOT={{SPOOL_ROOT}} bash {{HARNESS_DIR}}/scripts/agent-inbox.sh --as <YOUR-ID>
```

<a id="ws-doc-d0dd8ddc-6e75-4087-8fbf-b460b5af5e1c"></a>
## 3. Claude Code specifics

- The session names itself: the seed prompt asks it to run `/rename`.
- Use this lane for architectural, ambiguous or correctness-critical work,
  and for any work that carries personal data or secrets.

<a id="ws-doc-c9c7956a-b9f3-4c3e-a7eb-e7209dd2be34"></a>
## 4. Rules that hold for every kind

- One agent, one worktree, one branch. Name the files it must not touch.
- The brief file is the authority; the pane line is a doorbell.
- Close a finished agent with `/tmux-close-window` (or it runs `/exit-clean`).

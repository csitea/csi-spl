---
name: tmux-close-window
description: Close an agent's tmux window by its agent id, immediately or after the agent exits (--defer). Use when the user runs /tmux-close-window or asks to close an agent window.
---

# /tmux-close-window — close an agent window

> Generated from qto doc `bcc16209-f0d9-4dbb-a675-e6075835e9d5`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

The helper never guesses: with no provable owner it exits 3 and closes nothing,
and a window whose name does not carry the named id is refused (exit 4).

<a id="ws-doc-e3974a29-d9c1-4fe8-9bae-7c08fd4b32cf"></a>
## 1. Close another agent's window now

```bash
bash {{HARNESS_DIR}}/scripts/tmux-close-window.sh --agent <AGENT-ID>
```

With `--retire` it also closes an agent that has NO window but still runs: it
ends the process its identity record proves, puts its open issue on hold and
retires the id. Exit 6 means its worktree holds work that is on no remote
branch; the file or commit is named and nothing is ended.

<a id="ws-doc-96030cc6-11c4-40ef-84cd-e5400222268f"></a>
## 2. Close your OWN window after you exit

Schedule it first, then `/exit`. `--defer` waits for the agent CLI to leave the
pane (at most `--timeout`, default 180 s).

```bash
bash {{HARNESS_DIR}}/scripts/tmux-close-window.sh --agent <YOUR-AGENT-ID> --defer
```

<a id="ws-doc-8fd3a026-c9b9-4e6c-b4db-e80b0459a50b"></a>
## 3. See what it would close

```bash
bash {{HARNESS_DIR}}/scripts/tmux-close-window.sh --agent <AGENT-ID> --dry-run
```

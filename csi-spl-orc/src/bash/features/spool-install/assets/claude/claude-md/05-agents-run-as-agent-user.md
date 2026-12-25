> Generated from qto doc `59ff0f37-38b6-4f3b-bcad-13f68710c529`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

<a id="ws-doc-ac7ee01a-6119-4180-a615-282d6c328dbc"></a>
## Claude Code instances start as `{{AGENT_USER}}` — verify every programmatic start

Standing order (2026-10-01): every programmatically started Claude Code instance (spawn, restore, resume, reopen, respawn-pane, cron, `@reboot`, script) runs as `{{AGENT_USER}}` (`SPOOL_AGENT_USER={{AGENT_USER}} CLAUDE_BIN={{AGENT_HOME}}/.local/bin/claude` or `sudo su - {{AGENT_USER}} --pty -c '...'`), never `{{BOX_USER}}` unless the human explicitly orders it; keep it in its tmux window (`respawn-pane -k`).
Verify after every start that `ps -u {{BOX_USER}} -o pid=,args= | awk '$2 ~ /(^|\/)claude$/'` prints nothing; stop any `{{BOX_USER}}` agent and restart as `{{AGENT_USER}}` (copy transcript `~{{BOX_USER}}/.claude/projects/<slug>/<sid>.jsonl` + `<sid>/` to the same `<slug>` under `~{{AGENT_USER}}/.claude/projects/`, chown `{{AGENT_USER}}`, `--resume <sid>` from the same cwd).

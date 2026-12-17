> Generated from qto doc `ad19373f-6cb7-4937-a5be-4bf9827b36b7`; edit it there. Workspace `system`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

<a id="ws-doc-5cb8d34a-96a4-48ea-ab00-7bc747e0bb15"></a>
## Humans govern: no agent runs outside tmux

Standing order from the human, 2026-12-17 (SPL-8335): "anything which is not
visible via tmux CANNOT RUN in the spool-hub", "there MUST BE NO agent which is
not accessible via tmux for the admins. PERIOD.", "HUMANS GOVERN !!!" and "IF
I SEE AN AGENT THAT IS INTENTIONALLY SPAWNING OTHER AGENTS OUTSIDE OF THE TMUX
THIS IS CONSIDERED SABOTAGE !!!". It binds every agent of every vendor (claude,
grok, agy, codex, qwen, mistral) on every box.

Why: "the human's most basic way of governing this system is via the terminal
and the tmux". An agent the admins cannot see in tmux is one they cannot
watch, steer or stop, and "everyone blocking access to this is sabotaging
the whole system".

- Every agent (a lane, a seat, a reviewer, an orchestrator, a dispatcher, a
  restore or a respawn) runs in its own window of the box's tmux server, where
  the admins can see it, type into it and stop it. No agent runs detached:
  no `nohup`, `setsid`, `&`, `disown`, `screen`, cron, systemd unit or
  background shell that runs a vendor CLI.
- Spawn only through the fleet's launchers (`/spawn-an-agent`, the
  `<vendor>-spawn` skills, the restore and rotation actions); they open the
  window. Intentionally starting an agent outside tmux is sabotage.
- An agent process with no tmux window is not allowed to run: its work is
  pushed to a `wip/` branch, the process is stopped, its lane row is set done
  and its issue ends with the reason. It is never kept "idle".
- Found one? Report it at once to the orchestrator
  (`spool-send.sh --to orchestrator`) with its box, pid and id; never leave it.
- The box's tmux server runs in its own scope, never inside a lane's cgroup,
  so a lane's memory limit never hangs the admins' terminal.

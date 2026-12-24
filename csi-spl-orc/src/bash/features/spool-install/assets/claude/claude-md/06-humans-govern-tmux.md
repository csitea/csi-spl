> Generated from qto doc `ad19373f-6cb7-4937-a5be-4bf9827b36b7`; edit it there. Workspace `system`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

<a id="ws-doc-5cb8d34a-96a4-48ea-ab00-7bc747e0bb15"></a>
## Humans govern: no agent runs outside tmux

Standing order (2026-12-17, SPL-8335): every agent of every vendor runs in its own window of the box's tmux server (own scope, never inside a lane's cgroup) via fleet launchers only; no detached/background agent (`nohup`, `setsid`, `&`, `disown`, `screen`, cron, systemd) — intentionally spawning outside tmux is sabotage.
If an agent has no tmux window: push its work to `wip/`, stop it, mark its lane done, end its issue with reason (never keep idle), and report box/pid/id `--to orchestrator`.

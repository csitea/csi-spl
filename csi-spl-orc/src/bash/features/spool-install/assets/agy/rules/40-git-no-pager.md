---
trigger: always_on
---

# Git output is never paged (agy)

> Generated from qto doc `9739f5d7-c595-406e-b26f-664b9bc02605`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

Your shell has a tty, so a git command that pages waits for a key nobody
presses (a-271 hung 38 min in `git log`, 2026-10-17, SPL-2432). The fleet
install sets `core.pager=cat` for the agent user and the box user, so git
output is never paged; if a pager ever appears anyway, run the command again
as `git --no-pager <command>` (e.g. `sudo -u <box user> git --no-pager log -n 10`).

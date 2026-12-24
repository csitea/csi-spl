> Generated from qto doc `2ba24040-dd42-4d60-9b08-e1a712fbe878`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

<a id="ws-doc-fa566d80-38af-4e0e-b0e8-0780e4238ccb"></a>
## A cross-lane finding states three fields

Standing rule (2026-08-28): any cross-lane finding that asks another agent to act or open a worktree MUST state **version/config**, **tree/sha**, and **n** (sample size).
Claims about a file must cite the command and output (e.g. `grep -c dataset-dir README.md -> 3`) or state "unchecked"; a ban-list or filter cannot prove absence.

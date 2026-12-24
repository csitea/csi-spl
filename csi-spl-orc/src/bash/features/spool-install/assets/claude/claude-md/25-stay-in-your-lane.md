> Generated from qto doc `01898f21-2562-4a5f-9907-086103c40eac`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

<a id="ws-doc-93abda71-10d7-4aec-ae00-a5ea78c2711e"></a>
## Stay in your own lane

Standing order (2026-10-09): do your brief and only your brief („Всяка жаба да си знае гьола“); never touch another lane's files, topic, or work.
Check paths before editing with `lane-map.sh --check <paths> --agent <you>` (exit 3 = owner, exit 4 = unknown/ask first, exit 5 = `LOCAL-ONLY:`/ask c-001); send out-of-lane findings `--to orchestrator` (fix yourself only if they block your own tests and nobody owns them).

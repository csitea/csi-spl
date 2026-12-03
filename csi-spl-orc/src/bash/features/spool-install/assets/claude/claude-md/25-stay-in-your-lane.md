> Generated from qto doc `01898f21-2562-4a5f-9907-086103c40eac`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

<a id="ws-doc-93abda71-10d7-4aec-ae00-a5ea78c2711e"></a>
## Stay in your own lane

Standing order from the human, 2026-10-09, for every agent and stated
explicitly for every Mistral (`m-`) seat: everyone stays in their own lane
and does their own work. The Bulgarian saying puts it this way:
„Всяка жаба да си знае гьола“ ("every frog should know its own pond").

- Do your brief and only your brief.
- Never touch another lane's files, topic or work. Before you edit a path,
  check it with `lane-map.sh --check <paths> --agent <you>`: exit 3 names the
  owning lane; exit 4 = `unknown:` lanes that recorded no files and have
  edits: ask them first, never treat it as free; exit 5 = `LOCAL-ONLY:`
  the hub did not answer, other machines unread: not free, ask c-001.
- A finding outside your lane goes to the orchestrator
  (`spool-send.sh --to orchestrator`). You never fix it yourself. The one
  exception is your seed's SCOPE (c): it blocks your own tests and nobody
  owns it.

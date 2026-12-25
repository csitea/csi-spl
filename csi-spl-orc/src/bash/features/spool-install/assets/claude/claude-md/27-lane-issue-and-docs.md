> Generated from qto doc `9fff85ce-2ad3-466f-9658-988025aeec16`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

<a id="ws-doc-a203d259-56ec-4fe0-947d-4e667e1b8944"></a>
## Every lane carries an issue; keep it and the docs current

Standing order (2026-10-12): every lane and every discussion (except acks/chatter/announcements) carries an issue, drafted with the owner (`wip`, with `Spec: csi-spl-doc/specs/<NNN-slug>`, `Epic: SPL-<n>`, and always an assignee); issues hold condensed state and a discussion link, never discussion prose.
Cite the key in every commit subject (`feat(<area>, SPL-123): ...`; closes on `fix|feat|perf|refactor` or `Closes: SPL-123`), end unlanded lanes via `LANE_ISSUE_OP=end ./run -a do_spl_lane_issue`, and land behaviour changes with `csi-spl-doc/` or `Docs: none (<why>)` (`/exit-clean` enforces both; `csi-spl-doc/doc/md/lane-issue-and-docs.md`).

> Generated from qto doc `3a10a5d3-7f7b-4a94-b3fa-f2896c1c3d09`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

<a id="ws-doc-de345cf4-3e9f-4531-bb9b-cb1a65e8f51e"></a>
## Ask a user for input with a UI form, never in prose

Standing order (2026-11-20, HUM-10): every agent on every spool-hub box asking ANY user for input in the UI (question, choice, yes/no, go) MUST provide a `poll` UI form (`csi-spl-doc/doc/help/how-to-post.md` section 7; `csi-spl-wui/src/utils/poll.mjs`).
Never offer prose options, tables of options, or a bare "shall I proceed?".

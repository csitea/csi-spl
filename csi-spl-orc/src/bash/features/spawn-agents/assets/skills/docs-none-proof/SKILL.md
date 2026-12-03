---
name: docs-none-proof
description: >
  Before you push a commit that carries `Docs: none (<why>)`, or a behaviour
  change with no csi-spl-doc/ path, prove no doc goes stale: run
  do_spl_docs_none_check, read every hit, then update that doc or name the id
  on a `Docs-ok: <id> (<why>)` line. Use before every push of code under
  csi-spl-api, -orc, -iac or -wui.
---

# docs-none-proof: a `Docs: none` line must be true

> Generated from qto doc `953217d8-4d31-416f-89ef-344c03c8af5f`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

The exit gate checks that a `Docs: none (<why>)` line is present, not that it
is true. "The Docs: none reason is wrong, two docs go false with this commit"
was a W1 (spec 193 C3).

<a id="ws-doc-e7a4b721-e020-49cd-a63d-fec9bcf60ceb"></a>
## 1. Run the check on your commits

```bash
cd csi-spl-orc && ./run -a do_spl_docs_none_check
```

It reads `origin/master..HEAD` (another range: `DOCS_NONE_RANGE=<range>`).
For each commit with `Docs: none (...)` and code under api, orc, iac or wui,
it takes the identifiers the diff changes (functions and actions defined or
removed, `@param` and `${VAR:-...}` env vars, the changed files' names),
greps `csi-spl-doc/` and the root `*.md`, and prints each hit as
`HIT <id> <file>:<line>: <text>`. Exit 1 = a hit is unaddressed.

It does NOT extract event kinds (`--kind <x>`, a `"kind": "<x>"` value) or
any other string literal: when your diff adds, renames or drops one, grep
`csi-spl-doc/` and the root `*.md` for it by hand.

<a id="ws-doc-186e4010-a1ec-4a63-81dc-fb406836a2d8"></a>
## 2. Address every hit

Open each `file:line`. Then either:

- the doc goes false: update it in this range (the hit then reads `UPDATED`),
  and drop the `Docs: none` line if the doc change is the whole answer;
- the doc still holds (a dated plan, a review record, a line that stays
  true): add `Docs-ok: <id> (<why it still holds>)` to that commit's message,
  one line per id (the hit then reads `ADDRESSED`).

<a id="ws-doc-1a3b9cc7-5d4d-4fdc-91d9-58386730cb24"></a>
## 3. Green before the push

Re-run until it prints `OK`, exit 0. Put the final `OK` line in your R7
request. It is not in the pre-push hook yet (spec 193 5.3): you run it.

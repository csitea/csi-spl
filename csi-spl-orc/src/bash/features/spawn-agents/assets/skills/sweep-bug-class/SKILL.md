---
name: sweep-bug-class
description: >
  When a reviewer's W names a bug, or your lane fixes one, turn the bug into a
  search pattern, grep the whole repo for its siblings, and fix them in the
  same head (one test each) or list each with a reason. Use after any bug fix
  or FAIL finding, before you push the fix head.
---

# sweep-bug-class: fix the class, not the one instance

> Generated from qto doc `8b1b2d03-a3b2-4859-a285-21c2bc305e26`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

A fix that leaves its siblings comes back as a second FAIL (spec 193: 7 of 24
simple_coding issues with a FAILed head failed again on the next head; "six
more caller knobs still reach the hook, same bug class as your knob fix").

<a id="ws-doc-5941ef90-e35f-486d-9d02-594fd7717725"></a>
## 1. Name the class as a pattern

Write the bug as something grep can find: the bad call
(`jq -r .x` with no `// empty`), the unanchored regex (`grep -q "$id"` with no
`-x` / `-w`), the env knob read without a default, the missing `|| return`.

<a id="ws-doc-09b523d1-4d84-499e-9814-86431a31b866"></a>
## 2. Grep the whole repo

```bash
git grep -nE '<pattern>' -- csi-spl-api csi-spl-orc csi-spl-iac csi-spl-wui csi-spl-utl
```

Read each hit; a hit is a sibling when the same input breaks it the same way.

<a id="ws-doc-5f7f40a5-b4e0-4362-9929-d3f8bffb768b"></a>
## 3. Fix or list every sibling

- In your scope: fix it in the same head, and add one test case per sibling
  that goes red without the fix.
- Outside your lane (`lane-map.sh --check <path> --agent <you>` exit 3, 4 or
  5): do not fix it; list it.

<a id="ws-doc-81e6560e-e6b6-4b82-90da-833acfb89747"></a>
## 4. Say what you swept

In the commit body and the R7 request, give the pattern, the hit count and
each sibling as `file:line fixed` or `file:line left: <reason>`, so the
reviewer can re-run the same grep and audit it in a minute.

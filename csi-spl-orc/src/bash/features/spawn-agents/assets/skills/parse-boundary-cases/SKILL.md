---
name: parse-boundary-cases
description: >
  Before you push a diff that adds or changes a regex or a hand parser (bash
  [[ =~ ]], Python re, Go regexp, jq): anchor it at both ends or say why not,
  and add table cases for prefix and suffix neighbours, digits next to words,
  an empty value, quotes inside quotes and a trailing newline.
---

# parse-boundary-cases: anchor the regex, test its edges

> Generated from qto doc `d7069eee-4f1a-4f88-a0a2-114b24026f36`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

Four of 45 sampled review findings were parse edge cases (spec 193 K3): an
unanchored, shortest-first `YEARS_RX` read "fourteen" as 4, "five years"
marked as backed, a count read as a verdict, a path resolved through a
symlink.

<a id="ws-doc-859323da-7914-4d05-a2b8-9feaabf47e80"></a>
## 1. Anchor both ends, or comment why not

`$` is not the end of the string everywhere. Measured on `"4\n"`:

| engine | `^[0-9]+$` matches `"4\n"` | whole-string form |
|---|---|---|
| bash `[[ =~ ]]` | no | `^...$` |
| Go `regexp` | no | `^...$` (no `(?m)`), or `\z` |
| Python `re.search` | **yes** | `re.fullmatch(...)` or `\A...\Z` |
| jq `test()` | **yes** | `"\\A...\\z"` |

An alternation tries left to right: `(four|fourteen)` takes "four" out of
"fourteen". Put the longer word first and bound it: `\b(fourteen|four)\b`.
A regex that must match inside a line carries a one-line comment saying so.

<a id="ws-doc-0180679f-4120-4722-b863-3baead9e34a0"></a>
## 2. Table cases

One row per edge, each with the expected value (or "no match"):

| case | input | expect |
|---|---|---|
| exact | `4 years` | 4 |
| prefix neighbour | `x4 years`, `14 years` | no match, 14 |
| suffix neighbour | `4 yearsold`, `4 years.` | no match, 4 |
| digits vs words | `fourteen years`, `four years` | 14 (or no match), 4 |
| empty value | `key=`, `""` | empty, not the next field |
| quotes in quotes | `"a \"b\" c"`, `'it''s'` | the whole quoted value |
| trailing newline | `4\n`, `4\r\n` | the rule you chose, tested |

Run the cases against the real function, not a copy of the regex, so a later
edit to the code is what the table catches.

<a id="ws-doc-6e8f9bc7-2038-4fdd-acec-426b0fbc4546"></a>
## 3. Red control

Remove one anchor (or reorder the alternation) and show the table FAIL on
its row, then PASS on the fix; both lines go in the commit body.

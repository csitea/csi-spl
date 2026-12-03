---
name: claim-reruns-before-push
description: >
  Before you push a doc or spec change, re-run every `command` -> result claim
  in it on the tree it names and fix each one that no longer matches. Use when a
  doc or spec diff carries a number, a count, a path or a "command -> result"
  line, before every push and every review head.
---

# claim-reruns-before-push

> Generated from qto doc `dcd62055-344e-448b-88c4-b44759b94313`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

A claim about the tree carries its own check: write the command that gives it,
never a bare count. A reviewer can then re-run it in a minute instead of
trusting it (spec 193, section 4.1 S1).

<a id="ws-doc-6a3d5665-6966-49bb-982a-a44b0f7eba1e"></a>
## 1. Write claims in the checkable form

- One backticked read-only command, `->`, then the result:
  `` `<command>` -> <result> ``, e.g. a `grep -c`, `git ls-files | wc -l` or
  `git show <sha>:<path>` with the count or text it prints.
- A result that starts with a number N matches an output of N, a first word of
  N (`wc -l f`) or N lines; `none` matches an empty output; any other result
  matches when each comma-separated item is in the output.
- Name the tree on the same line when it is not the head: `` on `208e5f757`: ... ``.
- What you did not run, say so: "I believe, unchecked, that ...".

<a id="ws-doc-1d13de5d-900c-48d7-9666-658a005f272e"></a>
## 2. Run the gate before every push

```bash
cd csi-spl-orc && ./run -a do_spl_claim_reruns_check
```

It reads the added lines of every `*.md` and `csi-spl-doc/` file since
`origin/master` (or `CLAIM_FILES=<path> ...` for whole files), re-runs each claim
read-only and prints one line per claim:

| line | means | do |
|---|---|---|
| `MATCH` | the tree gives the claimed result | nothing |
| `DIFF` | it does not, or the command failed | fix the text or the command; exit 3 refuses the push |
| `SKIP` | not an allow-listed reader (an action, sudo, a redirect) | nothing was run: check it by hand or say "unchecked" |
| `UNCHECKED` | a count with no command | add the command, or drop the number |

<a id="ws-doc-9354b1e3-99da-479d-a99a-a4854bff485d"></a>
## 3. Push only on exit 0

Re-run until it exits 0, then push. Paste its `claims: ...` tally in your
result to the reviewer.

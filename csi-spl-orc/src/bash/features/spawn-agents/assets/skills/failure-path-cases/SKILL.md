---
name: failure-path-cases
description: >
  Before you push a diff that calls something that can be missing or fail (a
  binary, a file, an OS user, a hub read, the network, a child process), list
  each such call site, write the test case where it is missing or fails, and
  assert fail fast or a named fail-open. Use when writing or reviewing code or
  tests that shell out, read a file, call the hub or start a process.
---

# failure-path-cases: every call that can fail has its failing case

> Generated from qto doc `2e2d44ab-ad87-4738-8c31-b5f40653c468`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

Failure paths are the largest class of review findings (spec 193, 7 of 45): a
FATAL text read as a unit name, a match that fails open, a source status
thrown away, a failed hub read that goes on, a missing tool nobody caught.

<a id="ws-doc-406d2e50-492a-49a5-a46e-7fd124e4f454"></a>
## 1. List the call sites

From your diff (`git diff origin/master...HEAD`), list every line that calls:
a binary (`jq`, `gh`, `python3`, `spool`, `docker`), a file or dir read, an
OS user (`sudo -u`, `id`, a `$HOME`), a hub or HTTP read, a child process or
`source`. Write the list down in your notes, one row per site with `file:line`.

<a id="ws-doc-c05db72c-cb4a-44eb-b815-13b2bc0a2cbd"></a>
## 2. One failing case per site

For each site, add a test case where it is missing or fails: a stub on `PATH`
that exits non-zero, a missing or unreadable file, a hub stub that answers
500 or times out, an unknown user. Assert the documented outcome, one of:

- **fail fast**: `rc != 0` and a `FATAL ...` line on stderr naming the site;
- **named fail-open**: the code goes on, and a comment at the site says why
  (`# fail-open: <decision>`), and the test asserts the WARN or the fallback.

A case that only checks "it did not crash" is not one: assert rc and text.

<a id="ws-doc-1175a67d-6154-4a4f-a765-e65efb59d0e4"></a>
## 3. Refuse the silent swallow

In your diff, each of these needs a comment on the same or the line above
that names the decision; else remove it:

```bash
git diff origin/master...HEAD | grep -nE '^\+.*(\|\| true|\.catch\(\(\) => null\)|2>/dev/null)'
```

<a id="ws-doc-623b9bc2-319d-46c9-964a-c5ae8160dba9"></a>
## 4. Prove the cases can go red

Plant the defect (drop the `|| return 1`, swallow the error), run the new
cases, see them FAIL, restore, see them PASS; both lines go in the commit
body (developer guide 2.12.1).

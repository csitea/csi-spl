---
name: fold-ledger-delta
description: >
  Fold a FAIL or SEND-BACK into ONE new head with a W/N ledger: one row per
  W/N line, the file:line you changed, the commit and a check command with its
  result. Use when you, as author or editor, receive a review FAIL or a
  SEND-BACK that lists W1.., N1.. lines.
---

# fold-ledger-delta

> Generated from qto doc `bd3250fd-b339-414d-bb48-b8231e12aa92`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

A head that FAILs again costs a whole review round; for specs_and_docs it is
the most common repeat (spec 193, sections 3.2 and 4.1 S3).
Fold every line, prove each fix, and send the reviewer a delta.

<a id="ws-doc-41916a40-35ec-45c0-bdf4-6ade0eb5871e"></a>
## 1. Write the ledger, one row per W/N line

| W/N id | file:line changed | commit | check command -> result |
|---|---|---|---|
| W1 | `spec.md:212` | `<sha>` | `` `<command>` -> <result> `` |
| N2 | none, declined: <why> | - | - |

- Every W row carries a check: a read-only command and the result it gives on
  the new head. A W with no check is not folded.
- An N row may be declined; say why in one line.
- Fix the class, not the one line: grep for the same mistake elsewhere in the
  diff and fold those too.

<a id="ws-doc-5f107ad2-4d63-420c-9064-2c685329fe82"></a>
## 2. Check the ledger before you push

```bash
cd csi-spl-orc && ./run -a do_spl_claim_reruns_check
```

The ledger's `` `command` -> result `` cells are claims: put the table in a doc
of the diff (or `CLAIM_FILES=<ledger.md>`) and push only on exit 0.

<a id="ws-doc-69e8701b-450f-4353-8919-d15684685244"></a>
## 3. Push ONE new head and send the table

- One new head for the whole FAIL, never one head per W.
- Send the reviewer the new 40-hex head and the ledger on the same task, so
  the re-review reads the delta, not the whole diff again.

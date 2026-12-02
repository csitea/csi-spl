---
name: fold-ledger-delta
description: >
  Fold a FAIL or SEND-BACK into ONE new head with a W/N ledger: one row per
  W/N line, the file:line you changed, the commit and a check command with its
  result. Use when you, as author or editor, receive a review FAIL or a
  SEND-BACK that lists W1.., N1.. lines.
---

# fold-ledger-delta

A head that FAILs again costs a whole review round; for specs_and_docs it is
the most common repeat (spec 193, sections 3.2 and 4.1 S3).
Fold every line, prove each fix, and send the reviewer a delta.

## 1. Write the ledger, one row per W/N line

| W/N id | file:line changed | commit | check command -> result |
|---|---|---|---|
| W1 | `spec.md:212` | `<sha>` | `` `<grep -c 'the old text' spec.md>` -> 0 `` |
| N2 | none, declined: <why> | - | - |

- Every W row carries a check: a read-only command and the result it gives on
  the new head. A W with no check is not folded.
- An N row may be declined; say why in one line.
- Fix the class, not the one line: grep for the same mistake elsewhere in the
  diff and fold those too.

## 2. Check the ledger before you push

```bash
cd csi-spl-orc && ./run -a do_spl_claim_reruns_check
```

The ledger's `` `command` -> result `` cells are claims: put the table in a doc
of the diff (or `CLAIM_FILES=<ledger.md>`) and push only on exit 0.

## 3. Push ONE new head and send the table

- One new head for the whole FAIL, never one head per W.
- Send the reviewer the new 40-hex head and the ledger on the same task, so
  the re-review reads the delta, not the whole diff again.

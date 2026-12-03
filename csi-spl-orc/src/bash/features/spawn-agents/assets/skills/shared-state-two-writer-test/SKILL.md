---
name: shared-state-two-writer-test
description: >
  When your diff reads, then writes, shared state (a Postgres row or counter,
  a file under the spool root, a ledger, a cron-trimmed log), name each
  read-modify-write, put it in one transaction (SELECT ... FOR UPDATE) or
  under one flock, and add a test that starts two writers together and goes
  red without the lock.
---

# shared-state-two-writer-test: two writers, one lock, one red test

> Generated from qto doc `af14622a-d995-4d89-8d65-749bddd1e4d3`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

"Race or two writers" was 3 of 45 blocking review findings (spec 193 X2): a
login lockout counted before it was recorded, outside a transaction; a trim
that lost another mount's record; a mirror key that did not move
`updated_at`. Each passed a one-writer test.

<a id="ws-doc-1bd599bd-9b5f-4410-9c7c-4c34cc7bbef4"></a>
## 1. Name each read-modify-write

List every place your diff reads a value and writes back something derived
from it: a counter, a "last seen", a file rewritten from its own content, a
log trimmed to N lines. Each one goes in the commit body: `RMW <file:line>
<what> -> <lock>`.

<a id="ws-doc-8d026a10-7c8a-4b72-a54e-6f14a8849b8f"></a>
## 2. Make it one step

- Postgres: one transaction; read with `SELECT ... FOR UPDATE`, or write it
  as one statement (`UPDATE ... SET n = n + 1 ... RETURNING n`,
  `INSERT ... ON CONFLICT DO UPDATE`). Move `updated_at` in the same write.
- A file: hold one `flock` around read, change and rename; write to a temp
  file in the same directory, then `mv` it over. A lock on an fd is
  inherited by a child (a tmux server): use a holder process.

<a id="ws-doc-c1c48897-c46c-41eb-aeb0-471d52bc4963"></a>
## 3. The two-writer test

- Bash: start both writers with `&`, then `wait`; assert both records are
  there (or the counter moved by 2). Wait on the event, never `sleep N`
  (developer guide 2.12.6).
- Go: two goroutines released by one channel close, `sync.WaitGroup`; run
  with `-race`; a store test runs on PostgreSQL (`PRE_PUSH_TIER=full`).

Red control: remove the lock (or the transaction) in a throwaway copy, show
the test red, then green with it; both lines go in the commit body.

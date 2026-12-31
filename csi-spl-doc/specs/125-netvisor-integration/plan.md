# Plan: Netvisor integration (125)

**Spec**: [spec.md](spec.md) v0.3 · **Issue**: SPL-4812 (this plan), build
rows under epic SPL-2380 · **Base**: `origin/master` `504cafd15`
(2026-11-04)

SPL-2380 is the hub's epic "Spec 125 - Netvisor integration" (status
`done`); SPL-4812 itself is filed under SPL-2400 ("Area: other work"), read
from the prd `issues` table on 2026-11-05.

Plan only: nothing here is built by this lane.

---

## 1. Where it stands (read 2026-11-04)

What `csitea/csi-spl` already holds, by `git log origin/master --grep=SPL-<n>`:

| row | what | commit | status |
|---|---|---|---|
| B4 | hub tables, `FORCE ROW LEVEL SECURITY` (rdb `0255`) | `7dd357744` (SPL-4721) | on `master` |
| B5 | hub routes; the `csitea` workspace from cnf (`SPOOL_HUB_NETVISOR_WORKSPACE`) | `ea47ad1e4` (SPL-4732), `3ae72a734` (SPL-4742) | on `master` |
| B7 | Reporting -> Finance screen | `c94bbc7ae` (SPL-4741) | on `master` |
| B8 | one-person Qto lock (rdb `0256`) | `0d0c3e5f3` (SPL-4723) | on `master` |
| D2 | every person of `csitea` reads; agents never (rdb `0260`) | `b335ce3db`, `1842893c6` (SPL-4792) | on `master` |

Not checked by this lane: the private `csitea/csi-int-nvs` rows (B1, B2,
B3, B6, B9's fetch part); the spec records their baseline `837fe08`
(section 2.1). Whether each `master` commit above is served on dev and prd
was not checked either.

## 2. Phases, in the owner's order (D4)

| phase | report the owner gets | rows | repo | gate |
|---|---|---|---|---|
| 1 | month-end cash forecast | B1, B2, B6 (+ B4, B5, B7 on `master`) | `csi-int-nvs` | C-NVS-1, -2, -6 against the test company; the figure equals Netvisor's own cash-flow screen (section 3.2) |
| 2 | card costs by vendor and type, every card | B3, B3b | `csi-int-nvs`, `csi-spl` | C-NVS-3, C-NVS-12 |
| 3 | monthly P&L (Qto document) | B11, B9 (P&L part) | `csi-spl`, `csi-int-nvs` | C-NVS-11, C-NVS-9 |
| 4 | balance sheet (Qto document) | B9 (balance-sheet part) | `csi-int-nvs`, `csi-spl` | C-NVS-9 |
| 5 | open invoice lists | B10 | both | the B10 order check |
| 6 | production | P1..P6 (spec section 9), after the owner's steps (spec section 10) | main box | P6: the prd figure equals Netvisor's own screen |

Every phase is proven on the Netvisor test company before the next phase's
production use (owner order, spec 1.1). Phases 2..5 may be BUILT in
parallel with phase 1; they SHIP to the owner in this order.

## 3. Design per new row

### 3.1 B3b, the spec-123 check (D12, spec 4.2 item 3)

1. rdb `<next>_netvisor_cost_dedup.sql`: `netvisor_card_cost_lines.recorded_in
   text NULL CHECK (recorded_in IN ('csitea', 'spool-hub'))`;
   `netvisor_settings.vendor_map jsonb` and `dedup_tolerance numeric NOT
   NULL DEFAULT 0` (absolute EUR). B3 also needs the card liability
   account(s) (spec 4.3, accountant Q4) as a setting: the main-box file or
   a `netvisor_settings` column; no row stores them today (`0255` holds the
   bank, VAT and tax accounts only).
2. `netvisor_cost_recorded_in(tenant, spec123_source, spec123_key, billed,
   month, net_amount, currency, tolerance) RETURNS text`, where
   `spec123_source` is `cost_lines` | `cost_entries:<type>` |
   `fleet_token_paid_items` from the map entry, and the function sums only
   that table (a fleet-token vendor can sit in both `cost_lines` and
   `fleet_token_paid_items`; summing both would double it). The store
   ingest reads `vendor_map` and `dedup_tolerance` in the ingest scope (it
   already reads `netvisor_settings` there,
   `internal/store/netvisor_postgres.go:135`), resolves the Netvisor vendor
   to its map entry, and passes the mapped spec-123 table and key, its
   billing mode and the tolerance. An unmapped vendor is never passed (no
   call, no label). `SECURITY DEFINER`, owned by a `NOLOGIN NOBYPASSRLS`
   role (the rdb `0168` / `0143` precedent: the migrator is a member `WITH
   INHERIT FALSE, SET TRUE`). That role holds column `SELECT` on the match
   columns and its own `SELECT` policy `TO` that role on `cost_lines`
   (`csitea`, `t1`, estate), `cost_entries` and `fleet_token_paid_items`.
   Not the migration role: `FORCE ROW LEVEL SECURITY` binds the table owner
   (`0014`), and the ingest transaction carries `app.tenant_id = csitea`
   and `app.rls_scope = netvisor_ingest`
   (`internal/store/netvisor_postgres.go:23`, `pgScopeNetvisorIngest`), so
   the owner would read only `csitea` rows and never return `spool-hub`. `search_path` pinned;
   it refuses (`42501`) unless `app.rls_scope = 'netvisor_ingest'` and
   the function's `tenant` argument equals `app.tenant_id`. The function
   never reads `netvisor_settings` and its role holds no grant on it (a
   read there would also run rdb `0260` `member_read`'s
   `netvisor_person_seat()`, which reads `tenant_memberships`, `humans` and
   `tenant_member_roles`): the `netvisor_settings` row test stays in the
   store ingest, which already ran it at `:135`; `EXECUTE` is revoked from
   `PUBLIC` and granted to the runtime login in
   `csi-spl-rdb/src/sql/postgres/spool-hub-roles/runtime-grants.sql`; it
   returns only the label (`csitea`, `spool-hub`, `check:csitea`,
   `check:spool-hub` or none), never an amount. The month follows the map
   entry's billing mode (`arrears` | `advance`, spec 4.2 item 3 (b)); the
   amount is the line's net amount, compared with a month's SUM.
3. Store ingest (`internal/store/netvisor_postgres.go` `NetvisorIngest`):
   calls it once per card or purchase line BEFORE `pgNetvisorIngestAsOwner`
   (which clears the ingest scope), while the transaction still carries
   `app.rls_scope = 'netvisor_ingest'`, and keeps the labels;
   `nvsInsertSnapshot` then writes `excluded` and `recorded_in` with the
   lines in the owner's scope. The forecast is not touched (a payment is
   still a payment).
4. WUI: the "already in Costs (`<workspace>`)" and "check: vendor also in
   Costs (`<workspace>`)" marks; i18n keys reviewed by `agy`.

### 3.2 B11, Qto `persons` mode (D3, spec 5.3)

1. rdb `<next>_workspace_doc_persons.sql`: `workspace_doc.restricted_to`
   `text NULL CHECK (restricted_to IN ('persons'))`; RESTRICTIVE policies on
   `workspace_doc`, `_item`, `_node`, `_rev_log` passing a `persons` row only
   when the statement carries a person (the `0260` `netvisor_person_seat()`
   test, generalised to a doc function so the doc read never opens finance
   rows, as `0256` keeps `app.doc_human_id` apart from `app.human_id`).
2. Store and hub: every read, tree, search (`0227`) and export path; the
   create route lets a person set the mode.
3. Tests: C-NVS-11, plus `TestRLSCoversEveryTenantTable` stays green.

## 4. Risks

- The vendor map is data the owner (or a person of `csitea`) keeps; an
  unmapped vendor is never matched and never compared, so a missing map
  entry double-counts; the screen lists the month's unmapped Netvisor
  vendors so a person can add a map entry.
- A credit card booked only as a monthly settlement gives one line per card
  (spec 4.3); the per-vendor slice is empty for it until the accountants
  book per line. That line names the card issuer, so the vendor map never
  matches a cloud or AI charge paid on such a card: that spend
  double-counts against spec 123 until the card is booked per line.
- B9 before B11 would put the figures where agent seats read: B9's gate
  refuses any document not in `persons` mode.

## 5. Writing to Netvisor, part 1 (spec section 13, `SPL-10153`)

Base: csi-spl `origin/master`, `csitea/csi-int-nvs` `origin/master`
`1243997` (2026-12-30). W1..W5 and W10 live in the private repository
(spec 1.1 item 4). Kind `secret`: `claude` main, `grok` backup.

### 5.1 W1, the guard (no Netvisor call)

`csi-int-nvs-utl/src/bash/run/nvs-write-gate.func.sh`, called first by
every write action, built from `do_nvs_private_cost`. In order:
1. **Box**: this box's id is the first 16 hex of the sha256 of
   `/etc/machine-id`, which a caller cannot set per call; no env value
   (`SPOOL_DESK_BOX`, `HOME`, an `NVS_*` override) is read for it. It must
   equal `NVS_WRITE_BOX` in `csi-int-nvs-utl/cnf/nvs-write-box.env`, a
   tracked, non-secret file of the private repository holding only that
   line, found from the gate's own path and read with a plain line read,
   never by sourcing the keys file of item 2. Else, the file or the
   machine id missing, exit 14 before the keys are read (R11).
2. **Settings file** mode `0600`, else exit 11 (R7).
3. **Dry run** unless `DRY_RUN=0`: it writes the request, its summary,
   the request key `nvs-<row>-<12 hex of sha256(business key)>` and the
   request digest `req-<16 hex>`, the sha256 of the whole request as it
   will be sent (the JSON body bytes with the PDF inside; for W4 the
   attachment request with its PDF); the agent posts a go form (a `poll`
   that says in words "test company", whose option names the key and the digest, never an amount or a name)
   in the asker's discussion (R5, R6); the asker reads the summary in
   that post, above the form, never in a log, a commit or this
   repository. One form may carry the key and the digest of every
   invoice of one ask (spec 13.5).
4. **The go, read on the hub** (`spool tail --url <hub>/m/<id> --json`,
   read only): `NVS_REQ_MSG_ID` is sent on only if its author, as the hub
   stored it, is in `NVS_WRITE_ASKERS` (`HUM-10`, `HUM-24`) of the box
   write file (item 5), never of a `HOME` file,
   it is in `NVS_REQ_TOPIC`, and it answers the form naming THIS key and
   THIS digest. An agent's message, another key, another digest, free text
   or an unreadable hub: 0 calls.
   Not checked: the JSON field that holds the author (W1 reads the hub's
   message schema).
5. **Run once, by the business key** (R4, R13): one 0600 record per
   business key (W3: supplier business id + invoice number; W4: invoice
   key + the PDF's sha256), created with an exclusive create inside the
   call lock, holding every request id that asked. ONE record directory
   and ONE lock file per box, named in the box write file: one root-owned
   file outside every checkout whose absolute path is a constant of the
   gate, so no checkout's file and no env value (`HOME`, an `NVS_*`
   override) moves them and two checkouts on one box read the same two
   paths. The same file holds the test company's host and organisation id
   (`NVS_WRITE_TEST_HOST`, `NVS_WRITE_TEST_ORG`, item 7). It, the record
   directory and the lock file are installed once per box by W1's
   `do_nvs_write_box_install` on `HUM-10`'s order: the file owned by
   root, the directory and the lock file by the OS user that sends;
   after the first install only `HUM-10` may order it again. A new,
   moved or emptied record directory forgets every `unconfirmed` and
   every used go, so the old records move along, or no go older than the
   new directory counts. A changed gate is outside what the gate can
   stop: sends run only from the private repository's `master`. The box
   write file missing, unreadable, not owned by root or writable by
   others -> 0 calls (N2). The record directory and the lock file must be
   absolute and, after `realpath`, outside the gate's
   own tree, else 0 calls. A record directory, a record or the lock file
   that cannot be opened, read or written (another OS user, a wrong mode,
   missing) -> 0 calls, never "no record": the gate creates neither the
   directory nor the lock file, and a key has no record only when the
   directory opens for reading and writing and the exclusive create of
   its record succeeds (`EEXIST`: read it; any other error: 0 calls).
   The one exception to the fixed path: a test names its own box write
   file with `NVS_WRITE_TEST_ROOT`; set,
   the gate has only the stub transport and signs nothing, so it moves
   no real send's record; the tests' pause hook is read only then.
   The record is first read once the call lock is held, then checked
   and moved to `sending` under the same hold that covers the POST,
   also out of `cleared`. `sending` before the
   POST, then `sent:<netvisor key>`, or `unconfirmed` when no answer was
   readable. Each of the three refuses every request with that key. A
   second run of the same key started at the same time fails the `flock
   -n` call lock or the exclusive create, and is refused.
6. **Who clears** (R14): `sending` whose writer pid is not alive and
   holds no call lock is read as `unconfirmed`. `unconfirmed` turns into
   `sent:<key>` only when a read-back FINDS it (W2 for an entry), or by
   `--resolve booked:<key>|not-booked` with a go checked as in item 4
   against the box write file's `NVS_WRITE_RESOLVERS` (`HUM-10` only),
   not the askers list, that answers a resolve form naming this one key
   and the outcome; a resolve go already in the record, or older on the
   hub than the go of the send it clears, clears nothing. A read-back
   that finds nothing changes nothing: the list may lag. `booked:<key>` leaves `sent:<key>`. `not-booked` leaves
   `cleared` and adds the resolve go id to the record. From `cleared` a
   send needs a NEW go: a message id not yet in the record (no ask go, no
   resolve go used before) and newer on the hub than the resolve go,
   checked as in item 4 against the current digest; it moves the record to `sending` again.
7. **The POST**, signed like the GETs, under the call lock, right after
   the digest of item 3 is recomputed from the bytes about to be sent and
   found equal to the go's, and the host and organisation id about to be
   sent are found equal to `NVS_WRITE_TEST_HOST` and `NVS_WRITE_TEST_ORG`
   (spec R8; `--env` alone proves nothing, `_nvs_call_setup` takes them
   from `NVS_ENV`); any other, missing or unreadable target -> 0 calls,
   whatever go it holds; the answer to a
   0600 file; the log line: resource, status, request id, byte count.

Test `csi-int-nvs-utl/src/bash/tests/nvs-write-gate.tst.sh`, with a stub
transport and a stub hub reader that count calls; red: every W1 cell of
spec 13.4, plus a dead `sending` and a new go -> 0 calls. Named among
them: two runs of one business key started at once (the stub POST of the
first run blocks until the second run has exited) -> 1 call, the second
refused; record `sent`, another `HOME` or an `NVS_*` override -> 0 calls;
run A holds the lock with its stub POST blocked, run B with another
`HOME` or an `NVS_*` lock override -> refused, 1 call; `cleared`, two new
go ids, run B held by a test hook right before its lock take while run A
sends -> 1 call in all; two tree copies on one machine id, each naming a
record directory inside itself, both live -> 1 call; a relative record
path or one under the gate's tree -> 0 calls; the key's record unreadable
-> 0 calls; a valid go with the real environment -> 0 calls; `test`
named while the organisation id or the host is another one -> 0 calls;
`NVS_WRITE_TEST_ROOT` set, a counting fake `curl` on the `PATH` and the
signer counted, a valid go -> 0 real calls, nothing signed; the variable
not set, another `HOME` and an `NVS_*` override that each hold a complete
box write file -> the fixed path is read, 0 calls; the record directory
or the lock file missing -> 0 calls and still missing after; the request
or its PDF edited after the go -> 0 calls; `SPOOL_DESK_BOX=<main>` in the env,
the gate run from a copy of the tree whose `nvs-write-box.env` names
another machine -> exit 14, 0 calls; `cleared`, the old go replayed -> 0
calls, an unused go older than the resolve go -> 0 calls, a new go -> 1
call; a resolve go replayed on the key's next `unconfirmed` -> still
`unconfirmed`, 0 calls. About 240
lines. Can break: the existing reads if the shared signer changes; a hub
outage stops every send, by design.

### 5.2 Rows W2..W5, W10 (payments, W6 and W7: part 2; the queue side: spec 13.2)

- **W2** `do_nvs_purchase_invoice_find --supplier <id> --number <n>`:
  `purchaseinvoicelist.nv` over the invoice-date window, then
  `getpurchaseinvoice.nv` per candidate; answers `found:<key>` or `none`;
  numbers never on the console; W1 items 1, 2 and 7 hold.
- **W3** `do_nvs_purchase_invoice --invoice-file <json> --pdf <file> --env
  test` (the test company only; W1 refuses every other target): `purchaseinvoice.nv` with status `open` and the PDF inside
  (`InvoiceSource` finvoice, S33), W2 first, sent through W1; the status
  is checked against an allow-list of `open` only (R1); the summary
  names the fee (R1, R4, R9). It records on the test company the approve
  page, the clicks of spec 13.5 and whether the invoice arrives posted.
  Can break: a wrong invoice in the test company, and the fee; risk high.
- **W4** `purchaseinvoiceattachment.nv`: no vendor page, so it starts by
  reading the schema on the test company and ends unbuilt if it does not
  add a PDF to an existing invoice.
- **W5** `purchaseinvoicecirculation.nv`, only if W3 shows an imported
  invoice reaches nobody's list; checker and approver from the settings,
  never from the asker's text.
- **W10** after every row of both parts:
  `csi-int-nvs-doc/purchase-invoice-howto.bg.md`, what to write to the
  agent, examples each tried on the test company, and what stays for a
  person (spec 13.5); its text passes `do_spl_lang_review_gct`. The
  holder posts it to `HUM-24`.

Each row's function file, test file and red test: [tasks.md](tasks.md)
section 9.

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

## 5. Writing to Netvisor (spec section 13, `SPL-10153`)

Plan only, base `origin/master` `11f1597e73` and `csitea/csi-int-nvs`
`origin/master` `1243997` (2026-12-30). W1..W7 and W10 live in the private
repository `csitea/csi-int-nvs` (spec 1.1 item 4); W8 and W9 are csi-spl
orchestration code and name no provider (spec 11, answer B): they speak of
a box-only request, not of Netvisor. Kind `secret` for every row (finance
data and keys): `claude` main, `grok` backup, never `agy`, `qwen` or
`mistral` for code. Every row that reads the keys runs on the main box.

### 5.1 W1, the write gate (no Netvisor call)

One file `csi-int-nvs-utl/src/bash/run/nvs-write-gate.func.sh` that every
write action calls first, taken from `do_nvs_private_cost` (it already has
the dry run, the go id, the record written before the send and the call
lock), so that action can move onto it later:
1. **Box**: the settings file names the one box the calls may run on
   (`NVS_WRITE_BOX`); this box's id (`SPOOL_DESK_BOX`, else the short host
   name) must equal it, else exit 14 before the keys are read. An unset
   `NVS_WRITE_BOX` refuses too (no default box).
2. **Settings file mode** `0600`, else exit 11 (C6).
3. **Dry run** unless `DRY_RUN=0`. The dry run writes the request, its
   summary and the request key `nvs-<row>-<12 hex of sha256 of the
   business key>`, and the agent posts a go form (a `poll` with the one
   option `go <request key>`) in the asker's discussion; the form carries
   the key, never an amount or a name (R6).
4. **The go of a person, checked on the hub** (R5, R10): a send needs
   `NVS_REQ_MSG_ID` (the go message) and `NVS_REQ_TOPIC` (the asker's
   discussion). The gate reads that message from the hub through this
   box's desk, read only (`spool tail --url <hub>/m/<id> --json`), and
   sends only if: its author, as the hub stored it, is a person in the
   settings file's `NVS_WRITE_ASKERS` (`HUM-10`, `HUM-24`), never an agent
   seat and never a value the agent sets; it is in `NVS_REQ_TOPIC`; and
   it is the answer to the go form whose option names THIS request key.
   A free-text go ("yes, pay it") cannot be checked by a machine against
   an invoice: it gives 0 calls, and the agent posts the form and waits.
   Hub not readable = 0 calls. Not checked: the NDJSON field name that
   holds the author; W1 takes it from the hub's message schema.
5. **Run once, by the business key** (R4, R13): one 0600 record file per
   business key, named by its sha256: W3 supplier business id + invoice
   number; W4 Netvisor invoice key + the PDF's sha256; W6b Netvisor
   invoice key. It is created inside the call lock with an exclusive
   create (`set -o noclobber`, O_EXCL), so two runs at once make one
   file and the second refuses; it holds every request id that asked.
   It says `sending` BEFORE the POST, then `sent:<netvisor key>`, or
   `unconfirmed` when no answer was readable. `sending`, `sent` and
   `unconfirmed` refuse every request with that business key, whatever
   its go id. **Who clears `unconfirmed`**: a person, `HUM-10`, after
   looking in Netvisor, by `--resolve booked:<netvisor key>` or
   `--resolve not-booked` with that person's own go id (checked as in
   item 4; the private-cost pattern, `nvs-private-cost.func.sh`); or a
   read-back that FINDS it (W2 for W3, W7 for W6b) sets `sent:<key>`. A
   read-back that does not find it never clears it: the list may lag.
6. **The POST**: signed like the GETs, under the call lock; the answer to a
   0600 file; the log line holds resource, Netvisor status, request id and
   byte count only.

Files: `csi-int-nvs-utl/src/bash/run/nvs-write-gate.func.sh`, test
`csi-int-nvs-utl/src/bash/tests/nvs-write-gate.tst.sh`, a stub transport and a stub
hub reader that count calls. Red controls: another box id -> 0 calls and
exit 14 (R11); `DRY_RUN` unset -> 0 calls (R5); a go message written by an
agent -> 0 calls; a go form answered for another request key -> 0 calls;
a free-text go -> 0 calls (R5); two go ids for one supplier + number -> 1
call; two runs at once -> 1 call; an `unconfirmed` first send, then a new
go id for the same invoice -> 0 calls (R4, R13); 0644 settings -> 0 calls
(R7); an amount planted in the log line -> the log-hygiene test fails (R6).
About 240 lines. What can break: the existing reads, if the shared signer
changes; a hub outage stops every send (by design); the gate adds functions
and changes none.

### 5.2 W2, the duplicate check (reads only)

`do_nvs_purchase_invoice_find --supplier <business id> --number <invoice
number>` reads `purchaseinvoicelist.nv` over the invoice-date window of the
invoice (and `getpurchaseinvoice.nv` for each candidate when the list lacks
the number) and answers `found:<netvisor key>` or `none`; the numbers it
compares never reach the console. Runs under W1's box check (R11).
Files: `csi-int-nvs-utl/src/bash/run/nvs-purchase-invoice-find.func.sh`, test
`csi-int-nvs-utl/src/bash/tests/nvs-purchase-invoice-find.tst.sh`. Red control: a fixture list holding the same supplier and number answers
`found`; drop the number compare and the test fails. Not checked: whether
the list filters by invoice number (the docs read so far do not say).

### 5.3 W3, enter a purchase invoice with its PDF

`do_nvs_purchase_invoice --invoice-file <json> --pdf <file> --env
test|prd` builds `purchaseinvoice.nv` XML in the status a person still
approves (never approved or accepted, R1), with the PDF as its attachment,
runs W2 first and refuses a hit (R4), and sends through W1. The summary
(0600) names the fee: one imported invoice charged (R9). Proven on
`--env test`; `--env prd` after `purchaseinvoice` is allowed (spec 13.5)
and the owner's go. It also records, on the test company, whether the
entered invoice reaches a person's approval list by itself: that decides
W5, the approve page of the person's one click (spec 13.1), and whether
editing an entered invoice resets its approval (spec 13.5). Files:
`csi-int-nvs-utl/src/bash/run/nvs-purchase-invoice.func.sh` (its XML builder, if in
Python, `csi-int-nvs-utl/src/python/nvs_purchase_invoice.py`, as the
private-cost action does), test `csi-int-nvs-utl/src/bash/tests/nvs-purchase-invoice.tst.sh`.
Red controls: approved status in the fixture -> refused; a W2 hit ->
refused before the POST. What can break: a wrong invoice in the books, and
the fee, both only on a real `DRY_RUN=0` send: risk high.

### 5.4 W4, attach a PDF to an invoice already in Netvisor

`purchaseinvoiceattachment.nv` for an invoice entered by hand or whose PDF
came later; refuses an invoice key that W2 cannot read back, and a second
attach of the same file to the same invoice (W1's business key: invoice
key + file hash). The vendor has no page for this resource (research.md
3.3): W4 starts by reading its schema on the test company, and ends
unbuilt if it is not a resource that adds a PDF to an existing invoice.
Files: `csi-int-nvs-utl/src/bash/run/nvs-purchase-invoice-attach.func.sh`, test
`csi-int-nvs-utl/src/bash/tests/nvs-purchase-invoice-attach.tst.sh`. Red control: the same
file twice -> 1 call.

### 5.5 W5, who checks and who approves (only if needed)

`purchaseinvoicecirculation.nv`, only if W3 showed that an imported invoice
reaches no person's approval list; else W5 ends unbuilt with that reason.
The checker and approver come from the settings file, never from the
asker's text. Files: `csi-int-nvs-utl/src/bash/run/nvs-purchase-invoice-circulation.func.sh`,
test `csi-int-nvs-utl/src/bash/tests/nvs-purchase-invoice-circulation.tst.sh`. Red control:
a circulation naming an approver not in the settings file is refused.

### 5.6 W6, prepare a payment: two lanes on one issue

W6 would pass 200 lines, so it is two lanes on `SPL-10167`: W6a lands
with `Refs:`, W6b closes the issue.

**W6a, the checks before a payment (reads only, about 160 lines).**
`nvs_payment_check <invoice key>` answers `ok:<open sum>` or a refusal,
from three reads made right before the payment: `getpurchaseinvoice.nv`
(`ApprovalStatus`, `InvoiceStatus`, `PurchaseInvoiceAmount`,
`PurchaseInvoicePaidAmount`, research.md S11), W7's read of our waiting
transfers, and `paymentlist.nv` for payments already made (S29). It
refuses when: not approved by a person; paid; part-paid so that the open
sum is 0 or below the asked sum; a transfer of ours for this invoice still
waits (W7 and W1's record); and, for an invoice W3 entered, when the
payee account, amount or reference differ from W3's record. Files:
`csi-int-nvs-utl/src/bash/run/nvs-payment-check.func.sh`, test
`csi-int-nvs-utl/src/bash/tests/nvs-payment-check.tst.sh`. Red tests, one fixture each:
not approved; paid; part-paid; a transfer waiting; asked sum above the
open sum; another payee account; another reference -> refused.

**W6b, the send (about 150 lines).** `do_nvs_payment --invoice-key <key>`
runs W6a, builds `payment.nv` from the invoice's own payee data (never
from the asker's text) for at most the open sum, and sends through W1
(business key: the invoice key), keeping the invoice link in W1's record,
because `payment.nv` has no element for it (S32). The transfer then waits
in Netvisor for a person to approve it and confirm it with strong
identification (S32, S35). **The vendor's word is the only ground for
that wait: W6b's first run is on the test company and must show the
transfer waiting; red: a transfer that executes without a person's
confirmation stops the row, and `--env prd` is refused until that proof
is recorded.** It also records the two pages of the person's part (spec
13.1). Files: `csi-int-nvs-utl/src/bash/run/nvs-payment.func.sh`, test
`csi-int-nvs-utl/src/bash/tests/nvs-payment.tst.sh`. Red controls: W6a refuses -> 0
calls; the same invoice twice -> 1 call. Risk high (money leaves when the
person confirms).

### 5.7 W7, our transfers still waiting (before W6a)

`unprocessedoutgoingpayments.nv` read: per transfer sent through the API,
`Status` 2 = OK, 3 = error ([research.md](research.md) 3.2, S30, a search
snippet only); that a transfer listed there still waits for a person is
**not checked** (W7 proves it on the test company with W6b's first
transfer). Counts only on the console; W6a uses it as a function. Files:
`csi-int-nvs-utl/src/bash/run/nvs-payment-waiting.func.sh`, test
`csi-int-nvs-utl/src/bash/tests/nvs-payment-waiting.tst.sh`. Red control: a fixture with
status 3 is reported as error.

### 5.8 W8, box-only requests in the queue (csi-spl orc)

A brief line `Box-only: <box>` (the box from the private settings, never a
literal in csi-spl): `do_spl_spawn_enqueue` refuses such a row unless its
slug is hand-pinned to that box (`hand-<box>-<slug>`, SPL-2088); the
placer gives it no fall-over of any kind (overflow, review seat, vendor
out) and holds it while the box cannot take it. An ask from `HUM-24` is
queued as one from `HUM-10` (R10). Files:
`csi-spl-orc/src/bash/run/spl-spawn-enqueue.func.sh`,
`csi-spl-orc/src/bash/run/spl-spawn-place.func.sh`, tests
`csi-spl-orc/src/bash/tests/spl-spawn-enqueue-box-only.tst.sh` and
`csi-spl-orc/src/bash/tests/spl-spawn-place-box-only.tst.sh`. Red test (R11): main box
offline in the stub box pick over N ticks -> the row stays queued, 0
launches; planting the fall-over launches it on the other box and the test
fails. What can break: every hand-pinned row's placement; risk medium.

### 5.9 W9, the offline post and the run once (csi-spl orc)

When a `Box-only:` row holds because its box is offline, the placer of the
box holding the dispatch lease posts ONE note in the ask's discussion that
tags `HUM-10`: the request's short id, that it waits for its box, and that
it runs there when the box is back, never elsewhere. A marker per row and
outage keeps it to one post; the marker clears when the row launches. Red
test (R12): offline over N ticks -> 1 post; without the marker -> N posts
and the test fails. R13: the row is acked once at launch, and W1's record
refuses a replay. Files:
`csi-spl-orc/src/bash/run/spl-spawn-place-box-offline.func.sh`, test
`csi-spl-orc/src/bash/tests/spl-spawn-place-box-offline.tst.sh`. Not checked: whether the other box's placer reads a row
the dispatcher queued there while the main box is down (the expected path).

### 5.10 W10, the how-to for `HUM-24` (last)

After W1..W9 work: a short how-to in Bulgarian,
`csi-int-nvs-doc/purchase-invoice-howto.bg.md`: what
to write to the agent to enter a purchase invoice, attach its PDF and
prepare a payment, with examples to copy, each one tried on the test
company first; and what stays for a person: approve the invoice, confirm
the payment, one click each, on the pages W3 and W6b recorded (spec
13.1). Its test: each example's dry-run output kept with the row, and the
`do_spl_lang_review_gct` report. The dispatch holder
posts it to `HUM-24`; no lane does.

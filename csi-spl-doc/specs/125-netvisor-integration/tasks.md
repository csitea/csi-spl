# Spec 125 tasks: Netvisor integration, in the owner's order

Issue SPL-4812 (this list), epic SPL-2380 ([plan.md](plan.md) header); [spec.md](spec.md) v0.4,
[plan.md](plan.md). Each row is one lane and one commit series, tests red
first, proven on the Netvisor test company. Rows in `csitea/csi-spl` land on
`master` and are done when served on dev AND prd; store rows run
`PRE_PUSH_TIER=full`. Data rule: every row is `claude`, `grok` or `mistral`
(spec header); a row that reads the keys runs on the main box.

## 1. Report 1: month-end cash forecast (D4: first)

| row | spec row | what | repo | test |
|---|---|---|---|---|
| T1 | B1 | XML parsers + sequential test-company probes for the forecast resources | `csi-int-nvs` | C-NVS-1 |
| T2 | B2 | `do_nvs_cash_forecast --env test`, route C, due date assumed (D7) | `csi-int-nvs` | C-NVS-2 |
| T3 | B6 | `do_nvs_sync --env test`, nightly cron + "Refresh now" poller (D6) | `csi-int-nvs` | C-NVS-6 |
| T3a | B4, B5, B7 | already on `master` ([plan.md](plan.md) section 1); this row is the end-to-end proof: a person of `csitea` reads the test-company forecast on dev, an agent seat reads 403 | `csi-spl` | C-NVS-5b, C-NVS-7 |

## 2. Report 2: card costs (D4: second)

| row | spec row | what | repo | test |
|---|---|---|---|---|
| T4 | B3 | `do_nvs_card_costs --env test`: debit lines, credit-card e-invoice rows, settlement-only cards as one line, settlement bill of a per-line card left out by its card liability account, a setting (main-box file or a `netvisor_settings` column; spec 4.3, accountant Q4) | `csi-int-nvs` | C-NVS-3 |
| T5 | B3b | the spec-123 check in both workspaces (spec 4.2 item 3, [plan.md](plan.md) 3.1) | `csi-spl` | C-NVS-12 |

## 3. Reports 3 and 4: P&L, then balance sheet (Qto)

| row | spec row | what | repo | test |
|---|---|---|---|---|
| T6 | B11 | Qto `persons` mode ([plan.md](plan.md) 3.2) | `csi-spl` | C-NVS-11 |
| T7 | B9 | monthly P&L into a `persons` Qto document | `csi-int-nvs` + `csi-spl` | C-NVS-9 |
| T8 | B9 | balance sheet into a `persons` Qto document | `csi-int-nvs` + `csi-spl` | C-NVS-9 |

## 4. Report 5: open invoice lists

| row | spec row | what | repo | test |
|---|---|---|---|---|
| T9 | B10 | open sales and purchase invoices with the overdue split; the five reports in D4's order on the Finance screen | both | B10 order check |

## 5. Production (after the owner's steps, spec section 10)

| row | spec row | what | who |
|---|---|---|---|
| T10 | P1..P5 | the owner's steps 1..5 | owner |
| T11 | P6 | first `--env prd` run on the main box, compared with Netvisor's own screen; then the nightly prd schedule | main-box lane, owner's go |

## 6. Dependencies

T1 -> T2 -> T3 -> T3a; T1 -> T4 -> T5; T6 -> T7 -> T8; T3 + T8 -> T9;
every T row before T11. T4, T5 and T6 may start in parallel with T2.

## 7. The monthly personnel cost (spec section 11, `SPL-6409`, `csitea` `CSI-102`)

Private repo, kind `secret`: `claude` main, `grok` backup.

| row | spec row | what | repo | test |
|---|---|---|---|---|
| T12 | N1 (B12) | parsers for payroll batches and the personnel ledger accounts, test company | `csi-int-nvs` | spec 11.5 N1 |
| T13 | N2 (B13) | `do_nvs_payroll_month --env test`: ledger split by payroll, posted to F3 on dev, idempotent | `csi-int-nvs` | spec 11.5 N2 |
| T14 | N3 (B14) | nightly days 1 to 5 + the no-figure notice to `ba50f507` | `csi-int-nvs` | spec 11.5 N3 |
| T15 | N4 (P7) | the last closed month in production, after `CSI-63` and the owner's go | main-box lane | spec 11.4 acceptance |

## 8. The generic finance connector in csi-spl (spec section 11.8, owner answer B `8ab39b9d`)

`claude` main, `grok` backup (finance schema; never `mistral`).

| row | spec row | what | repo | test |
|---|---|---|---|---|
| T16 | F1 | provider-neutral `finance_*` tables, no bookkeeping account column | `csi-spl` | F1 |
| T17 | F2 | store, wire, hub and routes on them; cnf `SPOOL_HUB_FINANCE_WORKSPACE` | `csi-spl` | F2 |
| T18 | F3 | the payroll door into spec 123 `hr` lines | `csi-spl` | F3 |
| T19 | F4 | Reporting -> Finance without the provider name, the account form removed | `csi-spl` | F4 |
| T20 | F5 | drop the old tables and routes, the docs moved, the name in the hygiene sweep | `csi-spl` | F5 |

T12 may start now. T16 -> T17 -> T18 -> T13 -> T14 -> T15; T17 -> T19 ->
T20; T20 after the private sync posts to the new routes.

## 9. Writing to Netvisor (spec section 13, `SPL-10153`)

One row = one lane = one issue (epic `SPL-2400`, spec 125, discussion
`2cc8ded0`), about 200 changed lines each, in this order. Kind `secret`:
`claude` main, `grok` backup. Design per row: [plan.md](plan.md) section 5.
Every row is proven on the test company before its `--env prd` use, and
`--env prd` waits for its Netvisor right (spec 13.5) and the owner's go.

| row | what | repo | ~lines | function file, test file | test (red control) | risk | what can break | right to switch on | after |
|---|---|---|---|---|---|---|---|---|---|
| W1 | the write gate: main box only, 0600 settings, dry run by default, a person's go checked on the hub (author, discussion, the go form of THIS request key), run once by the business key with an atomic record, `unconfirmed` cleared only by `HUM-10`'s `--resolve` or a read-back that finds it, signed POST under the call lock, no figure in a log (R4, R5, R6, R7, R11, R13) | `csi-int-nvs` | 240 | `csi-int-nvs-utl/src/bash/run/nvs-write-gate.func.sh`, `csi-int-nvs-utl/src/bash/tests/nvs-write-gate.tst.sh` | another box id -> exit 14, 0 calls; a go written by an agent -> 0 calls; free-text go -> 0 calls; two go ids, one supplier + number -> 1 call; two runs at once -> 1 call; unconfirmed then a new go id -> 0 calls; planted amount in the log -> hygiene fails | medium | the existing reads if the shared signer changes; a hub outage stops sends | none | the plan |
| W2 | the duplicate check: same supplier + invoice number in Netvisor (R4) | `csi-int-nvs` | 150 | `csi-int-nvs-utl/src/bash/run/nvs-purchase-invoice-find.func.sh`, `csi-int-nvs-utl/src/bash/tests/nvs-purchase-invoice-find.tst.sh` | the same pair in a fixture -> `found`; drop the number compare -> fails | low | nothing written | none (`purchaseinvoicelist`, `getpurchaseinvoice` already allowed) | W1 |
| W3 | enter a purchase invoice with its PDF, in a status a person approves; fee in the summary; records the approve page and whether an edit resets approval (R1, R4, R8, R9) | `csi-int-nvs` | 220 | `csi-int-nvs-utl/src/bash/run/nvs-purchase-invoice.func.sh`, `csi-int-nvs-utl/src/bash/tests/nvs-purchase-invoice.tst.sh` | approved status -> refused; W2 hit -> refused before the POST | high | a wrong invoice in the books; the fee | `purchaseinvoice` | W2 |
| W4 | attach a PDF to an invoice already in Netvisor (no vendor page: schema read on the test company first, else unbuilt) | `csi-int-nvs` | 150 | `csi-int-nvs-utl/src/bash/run/nvs-purchase-invoice-attach.func.sh`, `csi-int-nvs-utl/src/bash/tests/nvs-purchase-invoice-attach.tst.sh` | the same file twice -> 1 call | medium | an extra attachment on the wrong invoice | `purchaseinvoiceattachment` | W3 |
| W5 | name who checks and approves, ONLY if W3 shows an imported invoice reaches nobody's approval list | `csi-int-nvs` | 150 | `csi-int-nvs-utl/src/bash/run/nvs-purchase-invoice-circulation.func.sh`, `csi-int-nvs-utl/src/bash/tests/nvs-purchase-invoice-circulation.tst.sh` | an approver not in the settings -> refused | medium | the invoice routed to the wrong person | `purchaseinvoicecirculation` | W3 |
| W7 | read our transfers still waiting (`Status` 2 / 3); a function W6a calls | `csi-int-nvs` | 120 | `csi-int-nvs-utl/src/bash/run/nvs-payment-waiting.func.sh`, `csi-int-nvs-utl/src/bash/tests/nvs-payment-waiting.tst.sh` | status 3 in a fixture -> reported as error | low | nothing written | `unprocessedoutgoingpayments` | W1 |
| W6a | the checks before a payment, reads only: approved by a person; not paid, not part-paid beyond the open sum, no transfer of ours waiting; payee account, amount and reference equal W3's record (R2) | `csi-int-nvs` | 160 | `csi-int-nvs-utl/src/bash/run/nvs-payment-check.func.sh`, `csi-int-nvs-utl/src/bash/tests/nvs-payment-check.tst.sh` | one fixture each: not approved, paid, part-paid, transfer waiting, sum above the open sum, other payee account, other reference -> refused | medium | a good payment refused (nothing written) | none | W2, W3, W7 |
| W6b | prepare the payment, at most the open sum, through W1 (business key: invoice key); first run on the test company must show the transfer waiting, else `--env prd` stays refused (R2, R13) | `csi-int-nvs` | 150 | `csi-int-nvs-utl/src/bash/run/nvs-payment.func.sh`, `csi-int-nvs-utl/src/bash/tests/nvs-payment.tst.sh` | W6a refuses -> 0 calls; same invoice twice -> 1 call; a test transfer that executes without a person stops the row | high | a transfer to a wrong payee (stopped at the person's approval and strong identification) | `payment` | W6a |
| W8 | box-only requests: enqueue refuses an unpinned one, the placer never falls over; `HUM-24` asks as `HUM-10` (R10, R11) | `csi-spl` (orc) | 200 | `csi-spl-orc/src/bash/run/spl-spawn-enqueue.func.sh`, `csi-spl-orc/src/bash/run/spl-spawn-place.func.sh`, `csi-spl-orc/src/bash/tests/spl-spawn-enqueue-box-only.tst.sh`, `csi-spl-orc/src/bash/tests/spl-spawn-place-box-only.tst.sh` | main box offline over N ticks -> queued, 0 launches; planted fall-over -> launched elsewhere, fails | medium | the placement of every hand-pinned row | none | W1 |
| W9 | main box offline: ONE post tagging `HUM-10` from the lease holder's placer; runs once when back (R12, R13) | `csi-spl` (orc) | 180 | `csi-spl-orc/src/bash/run/spl-spawn-place-box-offline.func.sh`, `csi-spl-orc/src/bash/tests/spl-spawn-place-box-offline.tst.sh` | offline over N ticks -> 1 post; marker removed -> N posts, fails | medium | repeated posts to the owner | none | W8 |
| W10 | the how-to in Bulgarian for `HUM-24`, every example tried; language check `do_spl_lang_review_gct`; the holder posts it | `csi-int-nvs` (doc) | 80 | `csi-int-nvs-doc/purchase-invoice-howto.bg.md`; test: the examples' dry-run output + the GCT report | each example run on the test company; the GCT report | low | a wrong example | none | W1..W9 |

Order: W1 -> W2 -> W3 -> (W4, W5) ; W1 -> W7 ; (W3, W7) -> W6a -> W6b ;
W1 -> W8 -> W9 ; everything -> W10. W6a and W6b are two lanes on one
issue: W6a lands with `Refs: SPL-10167`, W6b closes it. W8 may start in parallel with W2. Approving and posting
an invoice (`purchaseinvoicepostingdata.nv`) is no row (spec 13.4 R3).

Issues (epic `SPL-2400`, status `todo`, prio 1): W1 `SPL-10162`, W2
`SPL-10163`, W3 `SPL-10164`, W4 `SPL-10165`, W5 `SPL-10166`, W6
`SPL-10167` (W6a and W6b), W7 `SPL-10168`, W8 `SPL-10169`, W9 `SPL-10170`, W10
`SPL-10171`.

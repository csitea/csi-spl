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

## 9. Writing to Netvisor, part 1 (spec section 13, `SPL-10153`)

One row = one lane = one issue (epic `SPL-2400`, discussion `2cc8ded0`),
in run order; `Order: k of 10` in each issue is that order (6 and 7, the
queue side, left this plan: spec 13.2). Kind
`secret`. Design: [plan.md](plan.md) section 5. Paths `run/` and `tests/`
are under `csi-int-nvs-utl/src/bash/`.

| order | row, issue | what | ~lines | files | red test | risk | right | after |
|---|---|---|---|---|---|---|---|---|
| 1 | W1 `SPL-10162` | the guard (R4..R8, R10, R11, R13, R14), the test company only | 240 | `run/nvs-write-gate.func.sh`, `tests/nvs-write-gate.tst.sh` | spec 13.4, the W1 cells: two runs at once -> 1 call; request edited after the go -> 0 calls; `SPOOL_DESK_BOX=<main>` on another machine -> exit 14; `cleared`, old go -> 0 calls, new go -> 1 call; record `sent` with another `HOME` or an `NVS_*` override -> 0 calls; run A holds the lock, its stub POST blocked, run B with another `HOME` or an `NVS_*` lock override -> refused, 1 call; `cleared`, two new go ids, run B held right before its lock take while run A sends -> 1 call in all; two tree copies on one machine id, each naming a record directory inside itself, both live -> 1 call; a relative record path or one under the gate's tree -> 0 calls; the key's record unreadable -> 0 calls; a valid go with the real environment, or `test` named while the organisation id or the host is another one -> 0 calls; `NVS_WRITE_TEST_ROOT` set, a counting fake `curl` and the signer counted -> 0 real calls, nothing signed; the variable not set, another `HOME` and an `NVS_*` override each holding a complete box write file -> the fixed path is read, 0 calls; the record directory or the lock file missing -> 0 calls and still missing after; `cleared`, an unused go older than the resolve go -> 0 calls; third person's go, or an agent named as asker in another `HOME`'s settings -> refused; resolve go in another topic, for another key, as free text, or answering `booked:<key>` used with `not-booked` (naming this one key and the outcome) -> still `unconfirmed`; one resolve go for two keys -> first only; a resolve go replayed on the same key's next `unconfirmed`, or older than that send's go -> still `unconfirmed` | medium | none | the plan |
| 2 | W2 `SPL-10163` | find supplier + number (R4) | 150 | `run/nvs-purchase-invoice-find.func.sh`, `tests/nvs-purchase-invoice-find.tst.sh` | number compare dropped -> fails | low | none | W1 |
| 3 | W3 `SPL-10164` | enter with PDF, status `open`, test company only (R1, R4, R8, R9) | 220 | `run/nvs-purchase-invoice.func.sh`, `tests/nvs-purchase-invoice.tst.sh` | `approved`, `accepted`, `readyforaccounting`, status missing, empty or `Approved`, W2 hit -> 0 POSTs | high | `purchaseinvoice` (test company) | W2 |
| 4 | W4 `SPL-10165` | attach a PDF later | 150 | `run/nvs-purchase-invoice-attach.func.sh`, `tests/nvs-purchase-invoice-attach.tst.sh` | same file twice -> 1 call | medium | `purchaseinvoiceattachment` | W3 |
| 5 | W5 `SPL-10166` | checker and approver, only if needed | 150 | `run/nvs-purchase-invoice-circulation.func.sh`, `tests/nvs-purchase-invoice-circulation.tst.sh` | approver not in settings -> refused | medium | `purchaseinvoicecirculation` | W3 |
| 8, 9 | W7 `SPL-10168`, W6 `SPL-10167` | payments: part 2, first closing the review findings listed at the end of spec 13.6 | | | | | | W3 |
| 10 | W10 `SPL-10171` | the how-to for `HUM-24` | 80 | `csi-int-nvs-doc/purchase-invoice-howto.bg.md` | examples' dry runs, GCT report | low | none | all |

The row names W1..W10 stay as filed (part 2's
brief names them); only the order numbers moved (round 2, N2).

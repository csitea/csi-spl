# 125 Netvisor integration: test company first, then production

Version v0.6 (2026-12-30, `SPL-10153`): agents WRITE to Netvisor for two
things only: they enter purchase invoices and prepare payments (section
13). The owner (`HUM-10`, `csitea` topic `cbae4271`, poll `4193e135`,
answer `msg:23761980`): "Направете записа и през API, с таксата за всяка
фактура" ("make the entry through the API too, with the fee per
invoice"). It replaces the read-only answer of 2026-10-16 (D5, section
1.5) for purchase invoices and payments, nothing else. A person still
approves each invoice and confirms each payment in Netvisor.

Version v0.5 (2026-12-21, `SPL-8827`): every agent of the `csitea`
workspace reads the figures. The owner (`HUM-10`, `csitea` topic
`2405a5ac`): "no no all of the agents should be able to see everything"
(`msg:fd8ed4f5`), "overrule my previous msg" (`msg:56039a86`), and poll
`d5579d1b`, answer `msg:c3ddb331`: "A — \"Agents see everything\"
(fd8ed4f5) overrules the old rule \"agents never see the figures\"
(91a1bc9a): read Netvisor via the API now". C7, C8 (section 1.2), 1.4, D1
(section 1.5) and the gates of 5.1 / 5.2 are rewritten; built by rdb
`0409_netvisor_agent_read.sql` and the hub's `netvisorReader` door.

Version v0.4 (2026-11-24, `SPL-6409`, `csitea` `CSI-102`): section 11,
the monthly personnel cost read automatically from the production company
(owner `msg:0f7db291`, rows in `csitea/csi-int-nvs`) and, after the owner's
answer B (`msg:8ab39b9d`), the rows that turn csi-spl's Netvisor-named code
into a generic finance connector; questions Q1..Q9 (section 11.9).
After review (R7 c-965, 2026-11-24, two rounds): the payroll door replaces a booked
`computed:` line of a component it posts (11.3, F3, Q9); two runs per
month, payroll on days 1 to 5, the ledger check as a correction after the
lock (11.2, 11.3, Q2, Q5); one closed-month rule (F3); every file naming the
provider (11.7) and the hygiene allow-list for the migrations that keep it
(F5); `account` holds the ledger account (11.3); rows B12..B14 and P7 in
sections 7 and 9.

Version v0.3 (2026-11-04, `SPL-4812`): every answer of `msg:91a1bc9a` as a
decision with its msg id (section 1.5); what each card type gives (section
4.3); the spec-123 check names where each workspace records a cost (section
4.2 item 3); the Qto visibility gap per workspace and row B11 (section 5.3);
section 8 answered; the owner's steps in order (section 10); the questions
for the accountants ([accountant-questions.md](accountant-questions.md)); the
build plan ([plan.md](plan.md)) and task rows ([tasks.md](tasks.md)).
After review (2026-11-05): the check's function has its own role, refuses
outside the ingest scope and compares a month's sum (4.2 item 3); the
store ingest calls it before it leaves the ingest scope, the month follows
the vendor's billing mode and the amount is net of VAT (4.2 item 3, round
2); the credit-card vendor follows the card type (4.1, 4.2); the card liability
account is a setting (4.3, B3).

Version v0.2 (2026-11-04): C7 rewritten for READING: every person of the
`csitea` workspace reads the figures, agents never (section 1.4, `SPL-4792`);
several credit cards plus debit cards (section 4); the spec-123 check looks
in both workspaces before a Netvisor cost is added (section 4.2); the report
order and row B10 (section 7); the accountant questions go with production
(section 9).

Version v0.1 (2026-11-03): initial specification derived from
[research.md](research.md) v1.3 and the owner's orders of 2026-11-03 in
`topic:fc0119cd-f4ea-4b9f-ada8-4c65d41a82cd` (`msg:7c8e6ced`, `msg:84dc795a`,
`msg:1ea0a8f0`).

Source: owner `HUM-10` in the `csitea` workspace,
`topic:fc0119cd-f4ea-4b9f-ada8-4c65d41a82cd` (earlier research asks in
`topic:67c25538` and poll `d19c1e1d`, `msg:125a5387`, `msg:11ca00a3`).
Issue: `SPL-4712` (`csitea` mirror: `CSI-67`). Epic: `SPL-2380`.

Data and placement rules:
- Every build row that handles Netvisor API responses, credentials or finance
  schema runs on a lane permitted by the fleet data rule (`claude`, `grok` or
  `mistral`, never `agy` or `qwen`).
- Every lane or cron job that reads the Netvisor credentials file runs on the
  main box only (C6).
- Any WUI translation keys added by a WUI build row are reviewed by `agy` under
  the fleet language rule (translation keys and locale strings only, never
  finance figures or account identifiers).
- No figures, identifiers, partner identifiers, customer identifiers, keys,
  bookkeeping account numbers, credential hostnames or credential file paths
  ever appear in this spec, in git commits, in logs, in CI output or in spool
  posts (C2, C7).

---

## 1. Owner's orders and constraints

### 1.1 Owner orders (2026-11-03)

In `topic:fc0119cd-f4ea-4b9f-ada8-4c65d41a82cd` (`HUM-10`, `msg:7c8e6ced`,
`msg:84dc795a`, `msg:1ea0a8f0`):

1. "so we need to first build the integrations of our functionalities according
   to our specs against the dev env" (the Netvisor test company).
2. "and than request some access to prod".
3. "take over the tasks of this sole ad-hoc session and put it on the lanes".
4. Code location rule (2026-11-03): "should you write any code it must be
   stored in the csi-int-nvs private project on the github" (`csitea/csi-int-nvs`
   for the Netvisor client and fetch actions; hub storage, hub routes and the
   `HUM-10` WUI screen in `csitea/csi-spl`, section 2.1).

### 1.2 Owner constraints C1..C9 (verbatim from research section 8.1)

| # | owner's words | rule for spec 125 |
|---|---|---|
| C1 | "C" (fc0119cd, msg 70b69575) | the cash balance comes from Netvisor's imported bank data (section 4); no bank API |
| C2 | "Anything related to the finances of [Csitea] should be private to this workspace." (fc0119cd, msg 873f6f84) | **superseded by C7** for who sees the data. Still stands: no figures, account numbers, ids or keys in git, specs, logs, CI output or other repos. |
| C3 | "The company has only one account." (fc0119cd, msg aa3a837e) | one bank bookkeeping account in the forecast; no bank account number needed (section 4.2) |
| C4 | "Almost everything is paid via" Netvisor (fc0119cd, msg c45c7cb0) | outgoing payments = Netvisor purchase invoices (section 4.4) |
| C5 | card payments and "the cost of their structures" (fc0119cd, msg 2a339876) | use case 2 (section 5) |
| C6 | "Keys and secrets should stay only on the [main] box, not on [the satellite]." (fc0119cd, msg 072a9990); scoped by msg c0bcb7b1: only the financial keys (bank and Netvisor) stay on the [main] box, "The Google keys could go on the SAT box as well." | the Netvisor and bank keys live only in a 0600 file on the main box, read by the main-box fetch action; not on the satellite and not in GCP Secret Manager; GCP keys are not affected; option B (section 6) |
| C7 | no access to the keys or the information for "any other member other than me" (fc0119cd, msg 42924894) | **rewritten for reading on 2026-11-04 and again on 2026-12-21 (section 1.4)**: every member seated in the `csitea` workspace READS the figures and reports (cash forecast and card costs now, the B9 balance sheet / P&L later), and so does every agent of it: a `pure_agent` seat and a box with an agent seated there, by its upload token (owner `msg:fd8ed4f5`: "no no all of the agents should be able to see everything"; `SPL-8827`, rdb `0409`). No act-as clone, time accountant, channel guest, operator service account, other token or other workspace reads them. Still for `HUM-10`, the workspace's Netvisor owner, alone: the keys (main box, C6), the settings (bookkeeping accounts, vendor exclusions) and "Refresh now". Enforced at the hub and in PostgreSQL RLS, never by UI hiding. Red controls: on rdb `0260` an agent seat and a seated box read nothing (403); reverting rdb 0260 hides the figures from a member |
| C8 | "We should strive to build a simple UI which will answer my questions and not actually give too much information to the agents (because the aim is to have the available data and create the analysis after the data exists in our database ...)" (fc0119cd, msg 9a9e0802) | the fetched data is stored in the hub DB first; a simple WUI screen answers the questions by code. **Rewritten on 2026-12-21 (section 1.4)**: the owner overruled "not actually give too much information to the agents" (`msg:fd8ed4f5`, `msg:56039a86`, poll `d5579d1b` answer `msg:c3ddb331`: "read Netvisor via the API now"); an agent of the workspace reads the figures on the hub's view routes with its box token. The hub still pushes no figure into an MCP tool or a spool message on its own (section 6) |
| C9 | "Also, I would like to enable the usage of the QTRO docs as a balance sheet statement because of its hierarchical structure capabilities." (fc0119cd, msg adc2981c; QTRO = the Qto workspace docs, specs 113/114/120) | option D: balance sheet and P&L generated by code as a hierarchical Qto document on each fetch, after a per-person, no-agent doc lock is built (section 6.1) |

### 1.3 Owner poll decisions (2026-10-16, poll `d19c1e1d`, `msg:125a5387`, `msg:11ca00a3`)

- **First build**: month-end cash forecast first (section 3); card-cost
  structure (section 4) and balance-sheet Qto export (section 5.3) follow in
  numbered rows.
- **Access mode**: strictly read-only (`GET` resources only; no write
  resources, no write permissions, no transaction fees).
- **Refresh cadence**: one nightly cron run on the main box plus an on-demand
  "Refresh now" button on `HUM-10`'s WUI screen.
- **Payables timing**: bills are assumed paid on their due date
  (`PurchaseInvoiceDueDate`).
- **Cards in use**: both a debit card on the single bank account and a separate
  credit card (widened on 2026-11-04, section 1.4: several credit cards and
  debit cards).
- **Product readiness**: keep workspace identifier, credentials source and
  bookkeeping account numbers parameterized so nothing in code hardcodes
  workspace literals ([research.md](research.md) section 6.2).

### 1.4 Owner decisions (2026-11-04, `csitea` topic `67c25538`)

- **Who reads the figures (poll `2a767008`, answer `msg:cfa78746`)**: "WS —
  Every member of the csitea workspace". In the same post (`msg:91a1bc9a`):
  "this is ok to be visible only for the csitea workspace, no need to
  restrict it for me only for now"; "agents never see the figures" still
  held then (overruled on 2026-12-21, below). C7 is rewritten for reading (section 1.2); built by `SPL-4792`: rdb
  `0260_netvisor_member_read.sql`, the hub's `netvisorReader` door and the
  Finance tab for every person of the workspace
  (`csi-spl-doc/doc/md/netvisor-finance-store.md`).
- **Agents see everything (2026-12-21, `csitea` topic `2405a5ac`)**: "no no
  all of the agents should be able to see everything" (`msg:fd8ed4f5`),
  "overrule my previous msg" (`msg:56039a86`); poll `d5579d1b`, answer
  `msg:c3ddb331`: "A — \"Agents see everything\" (fd8ed4f5) overrules the
  old rule \"agents never see the figures\" (91a1bc9a): read Netvisor via
  the API now"; "couldn't this info be fetched via the NetVisor api - now
  that we have the integration ?!" (`msg:5e63487b`), "use the api , it
  should be much faster" (`msg:b30b7c27`). The sentence "agents never see
  the figures" of `msg:91a1bc9a` no longer holds: C7 and C8 (section 1.2)
  and D1 (section 1.5) are rewritten; built by `SPL-8827`: rdb
  `0409_netvisor_agent_read.sql` (a `pure_agent` seat and a box with an
  agent seated in the workspace read) and the hub's `netvisorReader` door
  (a box's upload token reads the view routes). Agents still never write:
  the settings and "Refresh now" stay the owner's.
- **Cards**: "We have both debig cards , and credit cards ( several of them )"
  (section 4).
- **Costs already in spec 123**: "you have to be able to identify wheather a
  cost was added to the csitea workspace or to the spool-hub workspace before
  adding one from the NetVisor integration" (section 4.2 item 3).
- **Report order**: cash forecast, card costs, P&L, balance sheet, open
  invoice lists (section 7, row B10).
- **Bookkeeping accounts**: the questions for the accountants go with the
  production step (section 9, step P5).

### 1.5 Every answer of 2026-11-04 as a decision (`msg:91a1bc9a`, poll answer `msg:cfa78746`)

The owner answered the questions of [research.md](research.md) inline in
`msg:91a1bc9a` (`csitea` topic `67c25538`). Each answer is a decision:

| # | decision | owner's words | source | where in this spec |
|---|---|---|---|---|
| D1 | **Design B**: a job on the main box alone fetches the Netvisor data into the hub database. **Rewritten 2026-12-21**: every agent of the workspace reads the figures from the hub (`SPL-8827`); "agents never see the figures" is overruled | "agents never see the figures"; overruled by "no no all of the agents should be able to see everything" and "overrule my previous msg" | `msg:91a1bc9a`; `msg:fd8ed4f5`, `msg:56039a86`, poll `d5579d1b` answer `msg:c3ddb331` | 1.4, 5.1, 5.2 |
| D2 | The screen (cash today, cash at month end, card costs by vendor and type) is read by **every person of the `csitea` workspace**, "for now" | "this is ok to be visible only for the csitea workspace, no need to restrict it for me only for now" | `msg:91a1bc9a`; poll `2a767008`, answer `msg:cfa78746` ("WS — Every member of the csitea workspace") | 1.2 C7, 5.2 |
| D3 | **Design D**: the balance sheet and the P&L are written by code as a Qto document tree after each fetch, read by every person of `csitea`, no agent | the same sentence, given again under the Qto gap | `msg:91a1bc9a`, `msg:cfa78746` | 5.3, B9, B11 |
| D4 | Build order: 1 month-end cash forecast, 2 card costs, 3 monthly P&L, 4 balance sheet, 5 open invoice lists | "this one first", "this one second", "3rd", "4th", "5th" | `msg:91a1bc9a` | 7, [tasks.md](tasks.md) |
| D5 | **Read-only** (`GET` resources only) | "for now read-oly" | `msg:91a1bc9a` | 1.3, 9 P3 |
| D6 | Freshness: one nightly fetch plus a "Refresh now" button | "Nightly + reresh now if needed" | `msg:91a1bc9a` | 1.3, B6, B7 |
| D7 | Bills are paid on their due date; the forecast assumes the due date | "Yes. ALWAYS." and "YES" | `msg:91a1bc9a` | 3.1 |
| D8 | The keys go to the owner on the main box (the main-box file), never into a chat | "Keys to me on the [main] box" | `msg:91a1bc9a` | 5.2 item 1, 10 |
| D9 | Netvisor package: unknown; the owner buys `Professional` if the API needs it | "IDK. If needed I will purchase the Professional one" | `msg:91a1bc9a` | 8 Q1, 9 P1, [accountant-questions.md](accountant-questions.md) |
| D10 | Bank, VAT and tax-account bookkeeping accounts: unknown; found by asking the accountants | "WE CAN FIND OUT by asking the Accountants the right questions" | `msg:91a1bc9a` | 8 Q2, 9 P5, [accountant-questions.md](accountant-questions.md) |
| D11 | Several debit cards AND several credit cards | "We have both debig cards , and credit cards ( several of them )" | `msg:91a1bc9a` | 4, 4.3 |
| D12 | Before a Netvisor cost is added, the integration knows whether spec 123 already recorded it in the `csitea` workspace or in the `spool-hub` workspace | "you have to be able to identify wheather a cost was added to the csitea workspace or to the spool-hub workspace before adding one from the NetVisor integration" | `msg:91a1bc9a` | 4.2 item 3 |
| D13 | Card costs: the ledger's breakdown by account and cost centre, and the vendor named by e-invoices, are accepted as the sources | "ok", "ok" | `msg:91a1bc9a` | 4.1 |

---

## 2. Where code lives and what already works (2026-11-03)

### 2.1 Repository split: `csitea/csi-int-nvs` vs `csitea/csi-spl`

Per the owner's rule of 2026-11-03 and rules C6..C9:

1. **Private repository `csitea/csi-int-nvs`** holds all Netvisor API client
   code, HMAC-SHA256 request signing, XML response parsing, cash-forecast and
   card-cost extraction logic, and the main-box `./run` fetch actions.
   - Already on `csitea/csi-int-nvs` `master` at `837fe08`:
     - `./run -a do_nvs_api_call --resource <x>.nv [--query ..] [--env test|prd]`
       in `csi-int-nvs-utl` (authenticated, sequential `GET` caller reading the
       mode-`0600` credentials on the main box),
     - setup documentation in `csi-int-nvs-doc/setup.md`,
     - offline HMAC-SHA256 signing test suite (`8/8` passing).
   - Every `csitea/csi-int-nvs` build row starts from `837fe08`, never from
     scratch.
2. **Public repository `csitea/csi-spl`** holds the hub PostgreSQL tables and
   RLS policies (`csi-spl-rdb`), the hub ingest and `HUM-10`-only view routes
   (`csi-spl-api`), the per-person Qto document lock (`csi-spl-rdb` +
   `csi-spl-api`), and the `HUM-10` WUI screen (`csi-spl-wui`). No Netvisor
   credentials, raw Netvisor XML or company account numbers ever enter
   `csitea/csi-spl`.

| component | repository | sub-project | build rows |
|---|---|---|---|
| Netvisor signed API caller (`do_nvs_api_call`, baseline `837fe08`) | `csitea/csi-int-nvs` (private) | `csi-int-nvs-utl`, `csi-int-nvs-doc` | already built (`837fe08`) |
| Remaining GET resource probes and XML parsers (balances, ledger, payments, payroll, dimensions) | `csitea/csi-int-nvs` (private) | `csi-int-nvs-utl` | B1 |
| Month-end cash forecast computation (route C) | `csitea/csi-int-nvs` (private) | `csi-int-nvs-utl` | B2 |
| Card payments and cost-structure extractor (by vendor, account, cost centre) | `csitea/csi-int-nvs` (private) | `csi-int-nvs-utl` | B3 |
| Hub DB schema + `FORCE ROW LEVEL SECURITY` (`HUM-10`-only tables) | `csitea/csi-spl` | `csi-spl-rdb`, `csi-spl-api/internal/store` | B4 |
| Hub operator ingest endpoint + `HUM-10`-only view and refresh routes | `csitea/csi-spl` | `csi-spl-api/internal/hub`, `internal/wire` | B5 |
| Main-box sync action (`do_nvs_sync --env test|prd`), cron wrapper and refresh poller | `csitea/csi-int-nvs` (private) | `csi-int-nvs-utl` | B6 |
| Simple WUI finance screen for `HUM-10` (cash forecast, card costs, "Refresh now") | `csitea/csi-spl` | `csi-spl-wui` | B7 |
| Per-person, no-agent Qto document lock (`restricted_to_human`) | `csitea/csi-spl` | `csi-spl-rdb`, `csi-spl-api` | B8 |
| Hierarchical balance sheet & P&L Qto generator | `csitea/csi-int-nvs` + `csitea/csi-spl` | `csi-int-nvs-utl`, `csi-spl-api` | B9 |

### 2.2 What already works in the Netvisor test company (2026-11-03)

In the Netvisor test company (`--env test`), the integration is registered and
enabled with all API resource access rights switched on. Verified on 2026-11-03
with `./run -a do_nvs_api_call --env test` at `csitea/csi-int-nvs` `837fe08`:

| resource | method | verified result in test company (no figures) |
|---|---|---|
| `customerlist.nv` | `GET` | `ResponseStatus` `Status` = `OK` |
| `salesinvoicelist.nv` | `GET` | `ResponseStatus` `Status` = `OK` |
| `purchaseinvoicelist.nv` | `GET` | `ResponseStatus` `Status` = `OK` |
| `productlist.nv` | `GET` | `ResponseStatus` `Status` = `OK` |
| `accountlist.nv` | `GET` | `ResponseStatus` `Status` = `OK` |
| `getpurchaseinvoice.nv` | `GET` | `ResponseStatus` `Status` = `OK` |
| `getcustomer.nv` | `GET` | `ResponseStatus` `Status` = `OK` |

All build rows `B1..B9` use this working test company as their starting state.

---

## 3. Use case 1: month-end cash forecast (route C)

Chosen by the owner (`msg:70b69575`, C1, C3, C4; [research.md](research.md)
section 4): rebuild the end-of-month cash position solely from Netvisor's
bookkeeping and invoice resources, with no bank API and no bank account number
(IBAN).

### 3.1 Inputs and Netvisor resources

| term in the month-end sum | sign | Netvisor GET resource | fields used | rules and edge cases |
|---|---|---|---|---|
| **Booked bank balance today** | start | `accountbalance.nv` | `AccountNumber` (the single bank bookkeeping account, C3), `balancedates=<today>`, `Balance` | Keyed by bookkeeping account number from `accountlist.nv` / settings, never IBAN ([research.md](research.md) 4.2). |
| **Bank statement booking freshness** | metadata | `accountingledger.nv` | newest `VoucherDate` on the bank bookkeeping account | Shown beside the bank balance so `HUM-10` sees immediately if bank statement matching lags today ([research.md](research.md) 4.1). |
| **Open sales receivables due by month end** | `+` | `salesinvoicelist.nv` (`invoicestatus=open`), optional detail `getsalesinvoice.nv` | `InvoiceDueDate`, `OpenSum` (incl. VAT), `InvoiceStatus` | Sum `OpenSum` where `InvoiceDueDate <= month_end`. Overdue receivables (`InvoiceDueDate < today`) are totalled both in the sum and in a separate "of which overdue" line ([research.md](research.md) 4.4). |
| **Open purchase payables due by month end** | `-` | `purchaseinvoicelist.nv` (unpaid) + `getpurchaseinvoice.nv` per open invoice | `PurchaseInvoiceDueDate`, `OpenSum`, `InvoiceStatus`, `ApprovalStatus` | Bills are assumed paid on `PurchaseInvoiceDueDate` (owner poll answer 8). Split into **approved** vs **not yet approved** so unapproved bills are visible ([research.md](research.md) 4.4). |
| **Payments made after the bank balance voucher date** | `-` (deduped) | `paymentlist.nv` | `Date`, `HomeCurrencySum`, linked purchase invoice key | Any payment with `Date > newest_bank_voucher_date` is subtracted once from the starting balance, and its linked purchase invoice is excluded from open payables so it is never subtracted twice ([research.md](research.md) 4.4). |
| **Salaries and payslips in the month** | `-` | `getpayrollpaycheckbatchlist.nv` + `getpayrollpaycheckbatch.nv` | payment date in current month, status `Open`/`Confirmed`/`Paid`, net pay lines | Net pay due in the current month; employer contributions and withholding fall on the tax liability accounts below ([research.md](research.md) 4.4). |
| **VAT payable and employer/tax-account liabilities** | `-` | `accountbalance.nv` | configured VAT payable and tax-liability bookkeeping accounts, `balancedates=<today>` | Balances on the configured tax and VAT liability accounts ([research.md](research.md) 4.4, 8.2 item 6). |
| **Recurring contract sales (when used)** | `+` (optional) | `contractinvoicingreport.nv` | projected contract invoices for the month | Included only when contract invoicing rows exist and are not yet issued as open sales invoices ([research.md](research.md) 4.4). |

### 3.2 Concurrency, logging and acceptance rules

- **Sequential requests only**: `do_nvs_api_call` and every multi-resource
  action send one HTTP request at a time and wait for its response before the
  next call, with a timeout of at least 120 s ([research.md](research.md) 3.1).
- **Zero-amount logging**: actions log only the resource name, HTTP/Netvisor
  status (`OK` / error code) and element counts; XML payloads, invoice numbers,
  counterparty names, account numbers and monetary amounts are never written to
  stdout, stderr or log files (C2, C6, C8).
- **Acceptance proof**: the month-end total computed by code matches Netvisor's
  own UI cash-flow forecast screen for the same company on the same day, or
  explains any delta by item category (e.g. manual UI-only cash-flow events).

---

## 4. Use case 2: card payments and cost structure by vendor and cost type

Requested by the owner (`msg:2a339876`, C5; poll answer 9: the company uses
both a debit card on the single bank account and a separate credit card;
[research.md](research.md) section 5). Widened on 2026-11-04 (section 1.4, D11): several debit cards and
several credit cards. The routes
below hold for any number of cards: each credit card arrives as its own
card-provider purchase invoice and each debit card as its own bank statement
lines; the card cost lines say which route they came by, and the screen sums
all cards of a route together unless a later row names the card.

### 4.1 How card purchases are read from Netvisor

| card route | how it reaches Netvisor | Netvisor GET resources | vendor field | cost type (account) & cost centre (dimension) |
|---|---|---|---|---|
| **Credit / charge card e-invoice** (with electronic receipts; one per credit card) | Arrives as a card-provider purchase invoice with receipts; booked to a voucher or travel expense report | `purchaseinvoicelist.nv`, `getpurchaseinvoice.nv`, `accountingledger.nv` | Per-line-booked card: the e-invoice row or booked line text; settlement-only card: the card issuer (one line per card per month, 4.3) | `AccountNumber` (named via `accountlist.nv`), `LineSum`, VAT code, and dimension items (`dimensionlist.nv`, `getaccountdimensionlist.nv`) |
| **Debit cards on the single bank account** (each debit card's lines) | Arrives as a bank statement line; booked to a ledger voucher via posting rules or manual matching | `accountingledger.nv`, `accountlist.nv`, `dimensionlist.nv`, `getaccountdimensionlist.nv` | Merchant text from `VoucherDescription` / ledger line description (no separate vendor record) | `AccountNumber`, `LineSum`, VAT code, and dimension items on the booked voucher line |
| **Travel and expense reports** (card receipts via mobile/eScan) | Booked as expense vouchers once verified/accepted | `accountingledger.nv` | Line / voucher description | `AccountNumber`, `LineSum`, VAT code, dimension items |

Unbooked bank statement lines are not exposed by Netvisor's API until matched
to a voucher ([research.md](research.md) 5.2); the screen shows the newest
booked voucher date so the user knows the cutoff.

### 4.2 Breakdowns and spec 123 boundary

1. **Three slices on the Finance screen** (every person of the workspace, C7 as rewritten):
   - **By cost type**: grouped by bookkeeping `AccountNumber` and account name
     per calendar month.
   - **By vendor / merchant**: grouped by the e-invoice row or booked-line
     vendor (credit route, per-line cards), the card issuer (settlement-only
     cards) and the normalized merchant description (debit route) per
     calendar month.
   - **By cost centre (dimension)**: grouped by Netvisor dimension and
     dimension item where present.
2. **Privacy boundary with spec 123 (C7, C8)**:
   - Spec 123's `cost_lines` table is visible to any workspace member holding
     `costs.read`, and its rows can be read by a seated agent. Netvisor rows
     stay in spec 125's own tables (rdb `0255`, read rule rdb `0260`, `0409`:
     the members and agents of the workspace only, never another
     workspace) and are never written into
     shared `cost_lines` rows ([research.md](research.md) 5.3).
3. **Double-count guard with spec 123**:
   - Cloud and AI vendor bills already ingested by spec 123 (GCP billing
     export, AI subscription invoices) also appear as card charges or purchase
     invoices in Netvisor. Today a configurable vendor-exclusion list in the
     settings marks or skips those vendors (section 8, Q4).
   - **Owner, 2026-11-04 (section 1.4)**: a fixed vendor list is not enough.
     Before a cost from Netvisor is added, the integration checks whether
     spec 123 already recorded that cost, in the `csitea` workspace OR in the
     `spool-hub` workspace, and leaves it out (marked, never silently
     dropped) when it did. The vendor list stays as the fallback. No figure
     of either workspace leaves the hub for the check.
   - **Where spec 123 records a cost, per workspace** (read 2026-11-04 on
     `origin/master` `504cafd15`; prd `tenants`: `t1` is the workspace named
     `spool-hub`, the operator workspace; `csitea` is `csitea`):

     | the cost is in | table (rdb) | rows that count | read under |
     |---|---|---|---|
     | `csitea` | `cost_lines` (`0166`) | `tenant_id = 'csitea'`, live (`superseded_by IS NULL`) | the B3b function's own role (policy `TO` that role) |
     | `spool-hub` | `cost_lines` (`0166`) | `tenant_id = 't1'`, and the estate rows `tenant_id IS NULL` (GCP projects, fleet tokens), live | the B3b function's own role (policy `TO` that role) |
     | `spool-hub` | `cost_entries` (`0245`) | `type` `cloud` or `hr`, the month `period` | the B3b function's own role (policy `TO` that role) |
     | `spool-hub` | `fleet_token_paid_items` (`0205`) | AI vendor subscriptions and top-ups whose `period_start` falls in the compared month (an invoice is matched in the month it is charged, not spread) | the B3b function's own role (policy `TO` that role) |

   - **The check (row B3b, [tasks.md](tasks.md) T5)**: the store ingest
     runs it, for each Netvisor card or purchase cost line, through one
     `SECURITY DEFINER` SQL function that returns only a label, never an
     amount: `csitea`, `spool-hub`, `check:<workspace>` or none. The function is owned by its own
     `NOLOGIN NOBYPASSRLS` role with a `SELECT` policy `TO` that role on the
     three tables (the rdb `0168` / `0143` precedent), not by the table
     owner: `FORCE ROW LEVEL SECURITY` binds the owner, and the ingest runs
     under the `csitea` tenant scope, so the owner could never see a
     `spool-hub` row. It refuses (`42501`) unless the statement carries
     `app.rls_scope = 'netvisor_ingest'` and its `tenant` argument equals
     `app.tenant_id`, and only the runtime login may execute it, never
     `PUBLIC`. It never reads `netvisor_settings`: the store ingest, which
     already reads that row in the ingest scope, resolves the line's vendor
     through the vendor map and passes the mapped spec-123 table and key,
     its billing mode and the tolerance as arguments (an unmapped vendor
     gets no call).
     The store ingest calls it once per line while the transaction still
     carries the ingest scope, before it switches to the owner's scope to
     write the lines ([plan.md](plan.md) 3.1). A line matches a spec-123 record
     when all three agree: (a) the vendor, through a vendor map in
     `netvisor_settings` (a Netvisor vendor or merchant text -> a spec-123
     `project_or_vendor` / `vendor` / `label`; the map entry also names the
     spec-123 table, and only that table is summed; a vendor with no map
     entry is never matched and never compared); (b) the month: the Netvisor
     line's invoice-date month, matched against the spec-123 usage month of
     the mapped vendor. The map entry carries the vendor's billing mode:
     `billed: arrears` (default for `cost_lines` sources such as the cloud
     billing export, charged for the month before) compares the month
     before the invoice month; `billed: advance` (default for
     `cost_entries` and `fleet_token_paid_items`, subscriptions) compares
     the month whose `period` / `period_start` falls in the invoice month;
     (c) the amount: the Netvisor EUR line's net amount (without VAT, as
     the spec-123 tables hold no VAT) against the month's
     `SUM(eur_micros) / 1e6` of the mapped vendor's live `cost_lines` rows
     (one row per day, source, project and kind, so no single row equals a
     monthly bill), or against the SUM of `cost_entries.amount` (`type`,
     `label` = map entry, `period` = the month) or the SUM of
     `fleet_token_paid_items.amount × quantity` (vendor = map entry,
     `period_start` in the month) when every summed row is EUR;
     equal within the tolerance in `netvisor_settings` (absolute EUR,
     default 0). A mapped vendor whose spec-123 record is in another
     currency is never left out automatically: it shows as "check: vendor
     also in Costs (`<workspace>`)". A matched line is stored with
     `excluded = true` and a new `recorded_in` column (`csitea` | `spool-hub`), shown on the screen as
     "already in Costs (`<workspace>`)" and left out of the totals. A line
     whose vendor is mapped but whose amount does not match is kept and
     shown as "check: vendor also in Costs (`<workspace>`)" so a person
     decides; the function then returns `check:csitea` or `check:spool-hub`,
     still a label, never an amount. The screen lists the month's unmapped
     Netvisor vendors so a person can add a map entry; a missing entry double-counts.
   - The check reads the other workspace's rows only inside that function;
     a person of `csitea` sees the label `spool-hub`, never the `spool-hub`
     figure.

### 4.3 What each card type gives (D11)

Netvisor sees a card purchase only once it is booked. What it can show
depends on the card type and on how the purchase is booked:

| card type | what reaches Netvisor | vendor per purchase | cost type per purchase | what the screen can show |
|---|---|---|---|---|
| **Debit card** (on the bank account) | each purchase is its own bank statement line; once matched it is its own ledger voucher line | only as the merchant free text of the line | yes, the account the line is booked to | every purchase, with its merchant text and account; nothing before the line is booked |
| **Credit card, settlement bill only** | ONE purchase invoice per card per month from the card issuer: the monthly settlement | no: the vendor is the card issuer | one line, usually one account | one total per card per month; no breakdown by vendor |
| **Credit card, booked per line** | the same monthly bill, but its rows (from the issuer's e-invoice with receipts, or split by the bookkeeper) are booked line by line | yes, from the e-invoice rows or the line text | yes, per booked line | every purchase, like a debit card |
| **Expense report** (a card receipt filed by a person) | an expense voucher once accepted | the line text | yes | every accepted receipt |

Consequences:
- Whether a credit card is booked per line or as one settlement total is
  a question for the accountants
  ([accountant-questions.md](accountant-questions.md) Q4). Until it is
  answered, B3 reads both: a settlement-only card shows as one line
  "card issuer, settlement" per month.
- A per-line-booked credit card must never ALSO count its settlement
  payment as a cost: the settlement is a payment of the card debt, not a
  new cost. B3 leaves out the settlement purchase invoice of a card whose
  lines are booked (its account is the card liability account, accountant
  question Q4), and the cash forecast (section 3) still counts the open
  settlement bill as an outgoing payment on its due date. No row stores
  that account today (`netvisor_settings` holds the bank, VAT and tax
  accounts only, rdb `0255`): the card liability account(s) become a
  setting, in the main-box file or a `netvisor_settings` column (B3, T4).
- A settlement-only card's monthly line names the card issuer, so the
  vendor map of section 4.2 item 3 never matches a cloud or AI charge paid
  on that card: that spend double-counts against spec 123 until the card
  is booked per line.
- Debit card purchases not yet matched to a voucher are invisible
  (section 4.1); the screen shows the newest booked voucher date.

---

## 5. Architecture and security gates (Option B + Option D)

### 5.1 Option B data flow (`csitea/csi-int-nvs` -> `csitea/csi-spl`)

```
[Netvisor API: host from the main-box settings file]
        ^
        |  1. Sequential HMAC-SHA256 signed GETs (do_nvs_api_call)
        |     Keys & bookkeeping account settings in mode-0600 file on main box only (C6)
[Main box: csi-int-nvs do_nvs_sync (--env test | --env prd)]
        |
        |  2. HTTPS POST (operator ingest, csitea workspace only)
        |     Structured JSON snapshot (no raw XML, no keys, no logs with figures)
        v
[Spool Hub API (csi-spl-api) -> PostgreSQL (csi-spl-rdb)]
        |  FORCE RLS tenant_scope + member/agent read / owner write (C7, rdb 0260, 0409)
        |
        |  3. GET /v1/view/netvisor/* (any member's session in csitea, a pure_agent seat,
        |     a seated box's upload token; 403 for act-as clones, operator SA, other tokens, C8)
        |     POST /v1/netvisor/refresh, GET|PUT /v1/netvisor/settings: HUM-10 only
        v
[Spool WUI (csi-spl-wui): Finance screen of every person of csitea]
```

### 5.2 Access control and privacy invariants (C2, C6, C7, C8)

1. **Main-box key residency (C6)**:
   - `CustomerId`, `CustomerKey`, `PartnerId`, `PartnerKey`, the target
     organisation business identifier live only in the mode-`0600` file on
     the main box, separate per environment (`test` vs `prd`). The
     configured bookkeeping account numbers live in that file, or in
     `netvisor_settings` when `HUM-10` types them into the settings form
     (read by the members and agents of the workspace, rdb `0260`, `0409`);
     never in git, cnf or Secret Manager.
   - The file path and contents are never committed to git, never placed in
     `csi-spl-cnf`, never uploaded to GCP Secret Manager, and never copied to
     satellite boxes.
2. **Hub gates (C7 as rewritten, section 1.4)**:
   - The view routes (`GET /v1/view/netvisor/forecast`,
     `GET /v1/view/netvisor/card-costs`) check:
     1. with an `Authorization` header: the caller is a box whose upload
        token proves the target workspace (`csitea`; every other workspace
        `404`) and that holds an agent seat there (else `403`); any other
        token (the operator service account, the WUI's own) `403`,
     2. without one: the caller has an authenticated human member session in
        the target workspace (every other workspace `404`),
     3. caller is **not** an act-as clone (`403`),
     4. caller's seat in the workspace is not only a time accountant's or a
        channel guest's (`403`); a `pure_agent` seat reads (`SPL-8827`).
   - The owner routes (`POST /v1/netvisor/refresh`, `GET` / `PUT
     /v1/netvisor/settings`) check the same, plus: caller's authenticated
     `human_id` equals the workspace's Netvisor owner (`HUM-10`, data in
     `netvisor_settings`, never a code constant, per section 1.3), else
     `403 forbidden`.
   - At the PostgreSQL layer (`csi-spl-rdb`), every `netvisor_*` table enables
     `FORCE ROW LEVEL SECURITY` with `tenant_scope` and RESTRICTIVE policies:
     writes only by the owner (`app.human_id` = `owner_human_id`) or the
     operator-ingest scope; reads by the owner, a member seated in the
     workspace (a `pure_agent` seat included) or a box with an agent seated
     there (rdb `0409` `member_read`, `netvisor_reader_seat()`), never by the
     operator scope or a statement without a reader.
3. **Agents read through the hub (C8 as rewritten, `SPL-8827`)**:
   - An agent reads the figures on the view routes with its box's upload
     token. No MCP tool and no spool message payload carries Netvisor figures
     on the hub's own initiative, and nothing logs them (C2). A refresh
     notification to `HUM-10` may state only that a new snapshot is ready and
     link to the WUI screen, with zero numbers ([research.md](research.md)
     section 6).

### 5.3 Option D: hierarchical balance sheet and P&L in Qto docs (C9)

Per C9 (`msg:adc2981c`) and [research.md](research.md) section 6.1:

- Today `workspace_doc`, `workspace_doc_item`, `workspace_doc_node` and
  `workspace_doc_rev_log` (`0157_workspace_docs.sql`,
  `0165_workspace_doc_node.sql`) are scoped to the whole workspace (`docs.read`
  / `docs.write`), so any workspace member or seated agent can read them.
- **Row B8** adds a nullable `restricted_to_human text` column on
  `workspace_doc` and enforces `(restricted_to_human IS NULL OR
  restricted_to_human = NULLIF(current_setting('app.human_id', true), ''))` across
  every read, search and export path of `workspace_doc*`, with agent/desk
  sessions and act-as clones never setting `app.human_id`.
- **Row B9** reads monthly account balances (`accountbalance.nv` with
  `intervaltype=3`) and the chart of accounts (`accountlist.nv`) and writes
  the hierarchical P&L and balance sheet into a Qto document of the `csitea`
  workspace. Since 2026-11-04 (section 1.4, C7 as rewritten) these documents
  are for every person of the workspace, so B9 no longer needs
  `restricted_to_human`; agents still never read them. B8's
  `restricted_to_human` stays as a feature for documents that are one
  person's alone.

**Qto visibility per workspace: the gap (D3)**. Read 2026-11-04 on
`origin/master` `504cafd15`:

| who may read a Qto document | built? | where |
|---|---|---|
| every seat of the workspace with `docs.read`, **agent seats included** | yes, the default | rdb `0157`, `0165`; `pure_agent` holds `DocsRead` (`csi-spl-api/src/go/spool-hub-api/internal/rbac/rbac.go:247`) |
| one person only (no other member, no agent, no act-as clone) | yes, B8 (`SPL-4723`) | rdb `0256_workspace_doc_restricted_to_human.sql` |
| a grant per user, agent or role on a node | table only | rdb `0192_workspace_doc_acl.sql`; no read path calls `workspace_doc_acl_effect` (`grep -rn workspace_doc_acl_effect csi-spl-api/src/go --include=*.go` outside tests -> 0 lines) |
| **every person of the workspace, no agent** | **no** | the gap |

D3 needs the last line: the balance sheet and the P&L for every person of
`csitea`, never an agent. **Row B11** closes it: a document-level mode
`restricted_to = 'persons'` beside B8's one-person lock, enforced by a
RESTRICTIVE policy that reuses rdb `0260`'s `netvisor_person_seat()` test
(a live seat that is neither `pure_agent` nor `time_accountant`, not an
act-as clone, not a channel guest) on `workspace_doc`, `workspace_doc_item`,
`workspace_doc_node`, `workspace_doc_rev_log` and the search path. B9 writes
only into a document in that mode and refuses any other. The mode is per
workspace by construction (the tenant scope still applies), so the same
document type in another workspace reads only that workspace's persons.

---

## 6. Test and security cases

Every build row ships with automated tests and a red control proving the test
fails when the gate or logic is defective.

| case | row | what is proven | red control |
|---|---|---|---|
| C-NVS-1 | B1 | `do_nvs_api_call --env test` and the XML parsers read `accountbalance.nv`, `accountingledger.nv`, `paymentlist.nv`, `getpayrollpaycheckbatchlist.nv`, `dimensionlist.nv`, `getaccountdimensionlist.nv` sequentially against the test company (`Status` = `OK`) and emit zero monetary figures or account numbers to stdout/stderr/logs | plant an amount/account-number print in the parser: the log-hygiene assertion fails |
| C-NVS-2 | B2 | `do_nvs_cash_forecast --env test` computes the route-C month-end sum from fixture and test-company XML: subtracts a post-balance `paymentlist.nv` item once and drops its invoice from open payables; splits overdue receivables and unapproved payables; reports `newest_bank_voucher_date` | disable `paymentlist.nv` deduplication: the paid invoice is subtracted twice and the unit/fixture test fails |
| C-NVS-3 | B3 | `do_nvs_card_costs --env test` groups credit-card e-invoice purchase invoices by vendor and booked debit/credit card ledger lines by `AccountNumber` cost type and dimension cost centre, and skips/marks vendors on the spec-123 exclusion list | clear the exclusion list in the control run: excluded vendor lines enter the net card-cost total and fail the assertion; count the settlement bill of a per-line card: the card total doubles and the test fails |
| C-NVS-4 | B4 | Every `netvisor_*` table in `csi-spl-rdb` has `FORCE ROW LEVEL SECURITY` (`TestRLSCoversEveryTenantTable`); a query with `app.tenant_id` set to `csitea` but `app.human_id` unset or set to another human reads `0` rows | run with `app.human_id` policy clause removed in the control test: non-owner read returns rows and fails |
| C-NVS-5 | B5 | (the view routes: superseded by C-NVS-5b since D2; still holds for the owner routes) On all `/v1/view/netvisor/*` and `/v1/netvisor/*` routes: `HUM-10` gets `200`; another `csitea` admin (`HUM-20`), an act-as clone of `HUM-10`, the operator service account, a box session, and an agent desk session all get `403`; a caller in another workspace gets `404` | replace the `HUM-10` human-id check with a workspace `admin` role check: `HUM-20` gets `200` and the test fails |
| C-NVS-6 | B6 | `do_nvs_sync --env test` on the main box fetches the test-company forecast and card costs and ingests them into `dev` hub; a modes check refuses a credentials file whose mode is not `0600` | `chmod 0644` on a temporary test credentials file: `do_nvs_sync` refuses with exit non-zero before any HTTP call |
| C-NVS-7 | B7 | WUI e2e in Chrome: `HUM-10` opens the Finance screen, sees the forecast breakdown, newest voucher date, card costs by vendor/type/cost centre, and triggers "Refresh now"; a non-`HUM-10` admin sees `403` / no figures; all i18n keys pass `i18n-parity` and `i18n-no-raw-text` | omit a key in one non-English locale or render a raw label: `i18n-parity.test.mjs` / `i18n-no-raw-text.test.mjs` fails |
| C-NVS-5b | B5 (SPL-4792) | a person seated in `csitea` who is not `HUM-10` (a developer, an admin) reads the view routes `200` with the figures; an act-as clone of the owner, the operator service account's token and a forged token get `403`, no session `401`, another workspace `404`; the owner routes stay `403` for that person (`TestNetvisorHubRBAC`, `TestNetvisorStoreMemberRead`). The agents (a `pure_agent` seat, a box's upload token) are C-NVS-5c's since `SPL-8827` | rdb `0255`'s `owner_scope` put back in place of `0260`'s policies: the member's read is empty and the test fails |
| C-NVS-5c | B5 (SPL-8827) | per view route, a `pure_agent` seat of `csitea` and a box with an agent seated there (by its upload token) read `200` with the figures and get `403` on the owner routes; a box of `csitea` with no agent seated gets `403` (`forbidden`, `netvisor.owner`) on every route, a `pure_agent` seat and a box of another workspace `404` (`403` when that box's token names `csitea`); in the store, an agent seat's settings write and a seated box's snapshot insert are refused, and a box with no seat in `csitea` reads `0` rows (`TestNetvisorAgentsRead`, `TestNetvisorStoreAgentRead`) | origin/master before `SPL-8827` (rdb `0260`, the old door): every agent read is `403 person_only` and the store's agent reads are empty |
| C-NVS-8 | B8 | A `workspace_doc` row with `restricted_to_human = 'HUM-10'` is readable (`200`) by `HUM-10` and invisible (`403` / `0` rows in list, tree, node read and global `/s` search) to another `csitea` admin, an act-as clone of `HUM-10`, and any agent session | drop the `restricted_to_human` predicate in the control: the other admin or agent sees the document in list/search |
| C-NVS-9 | B9 | The balance-sheet & P&L generator creates/updates the hierarchical Qto doc from test-company `accountbalance.nv` (`intervaltype=3`) + `accountlist.nv` only into a document in B11's `persons` mode (v0.3; was `restricted_to_human = 'HUM-10'` before D2/D3); refuses to write into any other document | stub the mode check to return "workspace": generator aborts with fatal error and writes no node |
| C-NVS-11 | B11 | A `workspace_doc` in `persons` mode is readable by every person seated in `csitea` (admins and non-admins) and invisible (`403` / `0` rows in list, tree, node read, rev log and `/s` search) to an agent seat, a time accountant, an act-as clone, a channel guest and another workspace | drop the persons predicate from one read path (search): the agent seat finds the document and the test fails |
| C-NVS-12 | B3b | a Netvisor EUR line whose mapped vendor and month match, and whose amount equals the month's sum of the vendor's live `cost_lines` rows of `csitea` within the tolerance, is stored `excluded`, `recorded_in = 'csitea'`; one matching a `spool-hub` row (`cost_lines` `t1` / estate, `cost_entries`, `fleet_token_paid_items`) gets `recorded_in = 'spool-hub'`; an unmapped vendor is kept; a mapped vendor whose spec-123 record is in another currency is kept as "check"; the function returns no amount and refuses outside the `netvisor_ingest` scope | make the function look in `csitea` only: the `spool-hub` match is kept in the totals and the test fails |

---

## 7. Build order, test company first (B1..B9)

Per the owner's order (section 1.1), every build row is small enough for a
single lane and is built, tested and proven against the **Netvisor test
company (`--env test`)** before any production access is requested or configured
(section 9).

| row | repo | scope (one lane) | done-proof (test company first) | red control |
|---|---|---|---|---|
| **B1** | `csitea/csi-int-nvs` (private) | Extend `csi-int-nvs-utl` (starting from `837fe08` `do_nvs_api_call`) with XML parsers and test-company probes for `accountbalance.nv`, `accountingledger.nv`, `paymentlist.nv`, `getpayrollpaycheckbatchlist.nv`, `getpayrollpaycheckbatch.nv`, `dimensionlist.nv`, and `getaccountdimensionlist.nv`, enforcing sequential calls and zero-figure log output. | Offline parser unit tests green + live `--env test` probe action against the Netvisor test company returns `Status` = `OK` for every resource with zero figures or ids in logs (case C-NVS-1). | Plant a figure/account-number log line or concurrent call in the test harness: the log-hygiene and sequential-call tests fail. |
| **B2** | `csitea/csi-int-nvs` (private) | Build `./run -a do_nvs_cash_forecast --env test` in `csi-int-nvs-utl`: implements route C (section 3.1: bank balance on configured bank bookkeeping account, newest bank voucher date from `accountingledger.nv`, open sales receivables + overdue split, unpaid purchase invoices + `getpurchaseinvoice.nv` due-date & approval split, post-balance `paymentlist.nv` deduplication, payroll batches, VAT/tax account balances) and emits a schema-validated JSON snapshot to a local file/fd (counts only on stdout). | Fixture unit tests + `--env test` run against the Netvisor test company exits `0` and produces a valid forecast JSON structure matching the test company's accounts (case C-NVS-2). | Remove `paymentlist.nv` post-balance deduplication or `PurchaseInvoiceDueDate` month-end filter: the fixture test fails on double-subtracted payment / wrong month total. |
| **B3** | `csitea/csi-int-nvs` (private) | Build `./run -a do_nvs_card_costs --env test` in `csi-int-nvs-utl`: implements section 4 (credit-card e-invoice purchase invoices by vendor, booked debit/credit card ledger lines from `accountingledger.nv` by `AccountNumber` cost type, dimension cost centre and merchant description, plus the spec-123 vendor exclusion list); the card liability account(s) (accountant Q4) are a setting (main-box file, or a `netvisor_settings` column), used to leave out a per-line card's settlement bill (4.3). | Fixture unit tests + `--env test` run against the Netvisor test company exits `0` and produces a valid card-cost JSON breakdown by vendor, cost type and cost centre (case C-NVS-3). | Disable the spec-123 vendor exclusion filter or account mapping: excluded vendor rows enter the net total and the test fails. |
| **B4** | `csitea/csi-spl` | Hub PostgreSQL migration (`csi-spl-rdb/src/sql/postgres/spool-hub/<next>_netvisor_finance.sql`) and store package (`csi-spl-api/src/go/spool-hub-api/internal/store/netvisor*.go`) for `netvisor_settings`, `netvisor_snapshots`, `netvisor_forecast_items` and `netvisor_card_cost_lines`, with `FORCE ROW LEVEL SECURITY` (`tenant_scope` + `owner_human_id` check). | `PRE_PUSH_TIER=full ./run -a do_check_pre_push` green on PostgreSQL 16; `TestRLSCoversEveryTenantTable` and `TestNetvisorStoreRLS` green; deployed to `dev` and `prd` (case C-NVS-4). | Drop `FORCE ROW LEVEL SECURITY` or the `app.human_id` predicate in the control test: a tenant read without `HUM-10` returns rows and fails. |
| **B5** | `csitea/csi-spl` | Hub wire types and HTTP routes (`internal/wire/netvisor.go`, `internal/hub/netvisor.go`, `openapi.json`): operator ingest endpoint `POST /v1/operator/netvisor/snapshots` (`csitea` tenant only), `HUM-10`-only view/settings routes (`GET /v1/view/netvisor/forecast`, `GET /v1/view/netvisor/card-costs`, `POST /v1/netvisor/refresh`, `PUT /v1/netvisor/settings`), no MCP tool. Since 2026-11-04 (`SPL-4792`, section 1.4) the two view routes answer every person of `csitea`; refresh and settings stay `HUM-10`'s. | Go unit + Postgres integration tests (`TestNetvisorHubRBAC`, `TestNetvisorCrossTenant`) and pre-push gate green; deployed to `dev` and `prd` (case C-NVS-5). | Widen the route guard from `human_id == owner_human_id` to `Has(rbac.Admin)`: another `csitea` admin or act-as clone gets `200` instead of `403` and the test fails. |
| **B6** | `csitea/csi-int-nvs` (private) | Build `./run -a do_nvs_sync --env test` and its main-box nightly cron + refresh-queue poller in `csi-int-nvs-utl`: checks mode `0600` on the main-box credentials file, runs `B2` and `B3` against `--env test`, and posts the snapshot to `B5`'s ingest endpoint on `dev`. | Automated test with mock/dev hub + live `--env test` run on the main box ingests a test-company snapshot into `dev` with HTTP `200` and zero figures in the cron log (case C-NVS-6). | Set test credentials file mode to `0644` or target a non-`csitea` workspace: `do_nvs_sync` refuses before making any Netvisor call. |
| **B7** | `csitea/csi-spl` | Build the Finance screen in `csi-spl-wui` (for `HUM-10`; since 2026-11-04, `SPL-4792`, for every person of `csitea`, with "Refresh now" and the settings form `HUM-10`'s alone) (lazy route chunk, month-end cash forecast card + item table, newest bank voucher date badge, "Refresh now" button, card costs by vendor / cost type / cost centre, and bookkeeping-account settings form), with all locale translations reviewed by `agy`. | `pnpm run typecheck`, `i18n-parity`, `i18n-no-raw-text`, `i18n-untranslated`, and Chrome `pnpm run test:e2e` green against mock and `dev` test-company snapshot; deployed to `dev` and `prd` (case C-NVS-7). | Render the nav item or page data for a non-`HUM-10` admin or leave an untranslated key: e2e 403 check and `i18n-parity.test.mjs` fail. |
| **B8** | `csitea/csi-spl` | Add per-person, no-agent Qto document lock (`restricted_to_human` column on `workspace_doc` in `csi-spl-rdb` and enforcement across `workspace_doc*` store/hub read, tree and search routes in `csi-spl-api`, section 5.3). | `PRE_PUSH_TIER=full ./run -a do_check_pre_push` green; `TestWorkspaceDocRestrictedToHuman` proves `HUM-10` reads `200` while another `csitea` admin, act-as clone and agent session get `403` / `0` rows in doc read and `/s` search (case C-NVS-8). | Bypass the `restricted_to_human` filter on doc tree or search: non-`HUM-10` admin or agent session sees the locked doc and the test fails. |
| **B9** | `csitea/csi-int-nvs` + `csitea/csi-spl` | Build Option D (C9): `do_nvs_balance_sheet_qto --env test` in `csitea/csi-int-nvs` reads monthly `accountbalance.nv` (`intervaltype=3`) and `accountlist.nv` from the test company and pushes a hierarchical P&L and balance sheet tree into a Qto document of the `csitea` workspace via `csi-spl-api` (workspace scope, section 5.3: every person reads it, no agent). | Proven against `--env test` on `dev`: a person of `csitea` opens the generated hierarchical Qto P&L and balance sheet; agents see `0` rows (case C-NVS-9). | Generate into a document an agent seat can read: the ingest handler refuses with `400` and writes nothing. |
| **B10** | `csitea/csi-int-nvs` + `csitea/csi-spl` | The open invoice lists (open sales invoices and open purchase invoices, with due dates and the overdue split) and the report order of the Finance screen (owner, 2026-11-04, section 1.4): cash forecast, card costs, P&L, balance sheet, open invoice lists. Workspace scope like B9. | The Finance screen shows the five reports in that order on `dev` against the test company; agents see `0` rows. | Reorder or drop a report: the e2e order check fails. |
| **B3b** | `csitea/csi-spl` | The spec-123 check of section 4.2 item 3 (D12): rdb migration adds `recorded_in` to `netvisor_card_cost_lines` and the vendor map + tolerance to `netvisor_settings`; one `SECURITY DEFINER` function, owned by its own `NOLOGIN NOBYPASSRLS` role with a `SELECT` policy `TO` that role on the three spec-123 tables and executable by the runtime login only, returns `csitea`, `spool-hub` or none for a line ([plan.md](plan.md) 3.1); the ingest (B5) calls it per line. | `PRE_PUSH_TIER=full ./run -a do_check_pre_push` green on PostgreSQL; case C-NVS-12. | Make the function look in `csitea` only: a `spool-hub` match stays in the totals and the test fails. |
| **B11** | `csitea/csi-spl` | Qto `persons` mode (section 5.3, D3): a document every person of the workspace reads and no agent seat does; RESTRICTIVE policies on `workspace_doc*` and the search path, reusing `netvisor_person_seat()`. B9's prerequisite. | `PRE_PUSH_TIER=full` green; case C-NVS-11. | Drop the predicate from the search path: the agent seat finds the document. |

**Batching**:
- Batch 1 (parallel): **B1** (`csitea/csi-int-nvs`) and **B4** (`csitea/csi-spl`), plus **B8** (`csitea/csi-spl`, independent `workspace_doc` lock).
- Batch 2 (parallel, after Batch 1): **B2** and **B3** (`csitea/csi-int-nvs`, after B1), and **B5** (`csitea/csi-spl`, after B4).
- Batch 3 (parallel, after Batch 2): **B6** (`csitea/csi-int-nvs`, after B2, B3, B5) and **B7** (`csitea/csi-spl`, after B5).
- Batch 4 (after B6): **B3b** (after B3 and B5) and **B11** (`csitea/csi-spl`, independent).
- Batch 5 (after B6 and B11): **B9** (`csitea/csi-int-nvs` + `csitea/csi-spl`; B8 is no longer a prerequisite since 2026-11-04, B11 is).
- Batch 6 (after B9): **B10**.
- **B12..B14** (the monthly personnel cost, `csitea/csi-int-nvs`): section 11.5 rows N1..N3, and the csi-spl connector rows F1..F5 of section 11.8.
- The owner's order (D4) is the order the reports SHIP in: 1 cash forecast (B1, B2, B4..B7), 2 card costs (B3, B3b), 3 P&L and 4 balance sheet (B11, B9), 5 open invoice lists (B10). [tasks.md](tasks.md) lists them as T rows in that order; [plan.md](plan.md) says what is already on `master`.

---

## 8. Questions for the owner: answered on 2026-11-04

[research.md](research.md) section 8.2 left four choices open; `msg:91a1bc9a`
answered or redirected each:

1. **Q1 — Production Netvisor package**: unknown; the owner buys
   `Professional` if the API needs it (D9). Asked of the accountants
   ([accountant-questions.md](accountant-questions.md) Q6) before P1.
2. **Q2 — Production bookkeeping account numbers**: unknown; asked of the
   accountants (D10, [accountant-questions.md](accountant-questions.md)
   Q1..Q3). The numbers go into the main-box `0600` settings file with the
   keys (D8) or the owner's settings form (B7); never into git, a spec or a
   chat (C2).
3. **Q3 — When to ask Netvisor partner support for production**: still
   open; the default, unless the owner says otherwise, is after the first
   report (the cash forecast: B1, B2, B4..B7) works against the test
   company, because the owner put it first (D4).
4. **Q4 — Spec-123 vendor bills**: decided by D12 (section 4.2 item 3):
   matched by vendor map, month and amount in both workspaces; a matched
   line is marked "already in Costs (`<workspace>`)" and left out of the
   totals.

---

## 9. Production access (after test-company proof)

Production work begins **only after** the test-company build rows in section 7
are verified green against `--env test` and the owner gives the go.

| step | action | who | needs owner (`HUM-10`)? |
|---|---|---|---|
| **P1** | Confirm the production company is on a Netvisor package that includes the API (`Professional`, `Premium`, or `Palkat`, section 8 Q1). | Company admin (`HUM-10` / accountant) | **Yes (owner)** |
| **P2** | Submit the test-proven integration (`csitea/csi-int-nvs` against `--env test`) to **Netvisor partner support** for validation; partner support validates the integration and sends the production partner credentials (`PartnerId` + `PartnerKey`) by email ([research.md](research.md) 1.2 step 4). | Developer + Netvisor partner support | **Yes (owner / partner contact receives the production partner credentials)** |
| **P3** | In the **production** Netvisor company, open **Company menu > Access rights for interface resources** (the same "API resource access rights" page used in the test company) and allow the read-only (`GET`) resources used by `B1..B3` (`accountlist.nv`, `accountbalance.nv`, `accountingledger.nv`, `salesinvoicelist.nv`, `getsalesinvoice.nv`, `purchaseinvoicelist.nv`, `getpurchaseinvoice.nv`, `paymentlist.nv`, `getpayrollpaycheckbatchlist.nv`, `getpayrollpaycheckbatch.nv`, `dimensionlist.nv`, `getaccountdimensionlist.nv`, `contractinvoicingreport.nv`); keep all write resources disabled ([research.md](research.md) 1.2 step 5, 3.3). | Company admin in production Netvisor | **Yes (owner / company admin)** |
| **P4** | In the **production** Netvisor company, under a dedicated integration user, open **Company menu > Api identifiers > Create new api identifier** to mint the production `CustomerId` and `CustomerKey` ([research.md](research.md) 1.2 step 6, 1.3). | Company admin in production Netvisor | **Yes (owner / company admin)** |
| **P5** | Place the production credentials and production bookkeeping account numbers into the main-box mode-`0600` production credentials/settings file (or the `HUM-10` settings form for account numbers, Q2); never in git, chat or logs (C2, C6). The questions for the accountants about the bookkeeping accounts (which accounts hold the bank, VAT, tax and card costs) are asked here, with the production step (owner, 2026-11-04, section 1.4). | Owner / main-box operator, with the accountants | **Yes (owner)** |
| **P6** | Verify the production read path from the main box with `./run -a do_nvs_api_call --resource accountlist.nv --env prd` and `./run -a do_nvs_sync --env prd` (checking `ResponseStatus` `Status` = `OK` and comparing the resulting month-end forecast on `HUM-10`'s `prd` screen against Netvisor's production cash-flow forecast screen), then enable the nightly `--env prd` schedule on the main box. | Main-box lane (after owner go) + `HUM-10` verification on screen | **Yes (owner go before running `--env prd`, and owner visual check on screen)** |
| **P7** | The monthly personnel cost in production (section 11.4, row N4): `do_nvs_payroll_month --env prd` for the last closed month, compared with the month's ledger and payroll; then its nightly schedule. | Main-box lane + the accountant on screen | **Yes (owner go)** |

---

## 10. What the owner does, in order

Each line is one step for `HUM-10`; the dispatcher turns them into forms.
Nothing here is done by an agent, and no key, number or file path is
written into a chat.

1. Forward [accountant-questions.md](accountant-questions.md) to the
   accountants and keep their answers off chat (they go into the main-box
   file in step 5).
2. Confirm the production company's Netvisor package; buy `Professional` if
   the API needs it (D9, P1).
3. You are the contact person for the Netvisor partner registration (D8);
   partner support writes to you for the production partner keys (P2).
4. In production Netvisor, create a dedicated integration user and, under
   it, the API identifier (customer keys), with only the read resources of
   P3 switched on (P3, P4).
5. Put the partner keys, the customer keys and the accountants' account
   numbers into the `0600` file on the main box yourself (D8, P5).
6. Give the go for the first `--env prd` run and check its month-end figure
   against Netvisor's own cash-flow screen (P6).

---

## 11. Monthly personnel cost, read automatically, and the generic finance connector (v0.4, `SPL-6409`)

Source: owner `HUM-10`, `csitea` #csi-fina, `topic:e2c54e32` (2026-11-24):
`msg:e31ea3e7` "we need automatic mean to retrieve from producion the
personnel's costs on monthly basis", pointing at `topic:ba50f507`; poll
`d17ce479`, answer `msg:0f7db291`: **A**, the production Netvisor company,
payroll and the two salary-cost accounts the poll named, through this spec.
Then poll `b343220a`, answer `msg:8ab39b9d`: **B**, "Private csitea repo;
csi-spl keeps only a generic finance connector", for the reasons of
`msg:9c5d4a52` (the audience of csi-spl is "global startups which want to
have a free argents harness") and `msg:eff79fbb` (Google Contacts and
Calendar belong in csi-spl, Netvisor does not). The `csitea` issue is
`CSI-102` (status `eval`, prd `issues`, read 2026-11-24).

Two parts. 11.1 to 11.6 are the monthly personnel-cost read: every build
row of it is a `csitea/csi-int-nvs` row (private, section 2.1), never a
`csitea/csi-spl` row. 11.7 and 11.8 turn what csi-spl holds today under the
Netvisor name into a provider-neutral finance connector that the private
repo writes into. 11.9 holds the owner's questions.

Hygiene, as in the header: no figure, salary, account balance, person name,
key, key path, company id, box name or OS user here. The two salary-cost
accounts are called the **wages account** and the **owner-salary account**
below; their numbers are in the owner's answer `msg:0f7db291` and go into
the main-box settings file of the private repo, never into csi-spl.

### 11.1 What exists today, and the gap

| what | state | evidence |
|---|---|---|
| Payroll resources in the build plan | listed for B1 only, as probes and parsers | section 2.1 row B1 (line 181); section 7 row B1 (line 538) |
| Payroll in the cash forecast | **net pay as a cash outflow** of the current month, not a cost; employer contributions and withholding are read only as liability balances | section 3.1 (lines 227-228); B2 (line 539); rdb `0255_netvisor_finance.sql:92` (`payroll` is a forecast item category) |
| Payroll in the test cases | C-NVS-1 reads `getpayrollpaycheckbatchlist.nv` for log hygiene only | section 6 (line 514) |
| Production access to payroll | P3 allows `getpayrollpaycheckbatchlist.nv`, `getpayrollpaycheckbatch.nv`, `accountbalance.nv`, `accountingledger.nv` once the owner opens production | section 9 P3 (line 596); `csitea` `CSI-63` is `todo` (prd `issues`, read 2026-11-24) |
| B4, B5, B7, B8, D2 | on `master` | [plan.md](plan.md) section 1 (`7dd357744`, `ea47ad1e4`, `3ae72a734`, `c94bbc7ae`, `0d0c3e5f3`, `b335ce3db`, `1842893c6`) |
| B3b (spec-123 check), B11 (Qto `persons` mode), B10 | not on `master` | `git grep -n recorded_in origin/master -- csi-spl-rdb csi-spl-api` -> 0 lines; no persons mode on `workspace_doc` in `csi-spl-rdb` (the only `'persons'` there is a cost-view label, rdb `0304_cost_view_rules.sql:33`) |
| B1, B2, B3, B6, B9 (private repo) | **not checked**: this lane does not read `csitea/csi-int-nvs` | section 2.1 records the baseline `837fe08` |
| Personnel costs entered by hand (spec 123 sections 16.2 to 16.5, `SPL-5433`) | built: persons by code, components in 8 groups, the month lock on the 6th, the employer side computed, the payslip check | rdb `0280_hr_people_and_periods.sql:41-105`, `0284_hr_rates.sql:23`, `0286_hr_worker_side.sql:31-56`; routes `internal/hub/hr_costs.go:39-44`, `hr_payroll.go:28-32`, `cost_entries.go:65-68`; `store.CostCloseDay` = 6 (`internal/store/hr_costs.go:33`) |

**The gap to "monthly personnel cost, automatic"**: nothing reads a
month's gross pay, the employer's contributions and the ledger movement on
the personnel accounts as a COST; nothing runs it on a schedule; nothing
writes it where the cost report reads (the spec 123 `hr` lines); and
production is closed (`CSI-63`). Today the figure reaches spool-hub only by
hand: `topic:ba50f507` (`msg:f0c4c138` v1, `msg:8614cbe4` v2) read the
payslips and two ledger extracts of one period into a report, and the
accountant types `hr` lines on Expenses -> HR costs.

### 11.2 The monthly figure

**What one month's personnel cost is** (`msg:8939ad9f`, `topic:ba50f507`:
not only gross pay but also the statutory insurances and the other costs
without which a person could not work in the company):

| part | from | Netvisor resource | spec 123 component group |
|---|---|---|---|
| gross pay: monthly salary, hourly pay, the owner's salary, allowances, bonuses, paid leave | payroll batches of the month | `getpayrollpaycheckbatchlist.nv`, then `getpayrollpaycheckbatch.nv` per batch (one line per person and wage type) | `salaries_wages`, `working_time_allowances`, `bonuses_incentives`, `leave_absence` |
| employer's statutory contributions: pension (TyEL), unemployment, accident and group life insurance, health insurance | the batch's employer side, and the ledger | `getpayrollpaycheckbatch.nv`; `accountingledger.nv` on the social-cost accounts | `employer_contributions` |
| booked personnel cost of the month | the general ledger | `accountingledger.nv` on the wages account, the owner-salary account and the social-cost accounts, voucher dates in the month | none: the check below ("how payroll and ledger agree") |

**What each account holds** (as `topic:ba50f507` read the company's own
books, `msg:f0c4c138`): the **owner-salary account** carries the owner's
gross salary; the **wages account** carries the hourly workers' gross pay.
Both are gross only: the employer's contributions are booked on separate
social-cost expense accounts, and `msg:8614cbe4` found that the pension
expense account also carries the employee's share, booked through it. So
the two named accounts alone are NOT the personnel cost the owner asked
for (`msg:8939ad9f`); the social-cost accounts are needed too (Q3).

**How payroll and ledger agree or differ** (`msg:8614cbe4`):
- **Accrual vs payment.** A payroll batch has a payment date; the ledger
  books the pay to the pay period. A month's batch paid on the first days
  of the next month is the earlier month's cost in the ledger and the
  next month's in a payment-date read.
- **Pay without a payslip.** In two months the ledger's wages account held
  more than that month's payslips: an extra amount paid as hourly pay in
  the same payroll run, with its contributions booked, but no payslip
  behind it.
- **Shares mixed on one account.** The pension expense account holds the
  employee's share as well, so its movement is not the employer's cost
  until that share is taken out.

**The reported number** (recommended, Q2 A): the ledger's personnel cost of
the pay period month (accrual), split by the payroll into persons and
components. What the payroll does not explain is kept as an organisation
line per ledger account ("booked, not on a payslip"), so the month's total
always equals the books and nothing is hidden. It arrives in two steps,
because the books of a month are often not booked by the time the hub locks
it (the 6th, 11.3):
1. **Days 1 to 5 of the next month, the payroll figure**: the persons and
   components of the batches whose pay period is the month (the batch's
   period, never its payment date; N1 proves the test company's batches
   carry it, else the batch is assigned by the accountant's map in the
   settings file). This is what the month holds when it closes.
2. **After the lock, the ledger check**: each night the action compares the
   ledger of the month with what the month holds plus its corrections set
   (the connector lines of later months with `corrects_period` = the month),
   so a correction already posted is never posted again; once the accountant has
   booked it, a difference lands once as organisation lines in the open
   month with `corrects_period` = the month (spec 123 4.5: a closed month is
   never rewritten), and the notice says whether the books and the payroll
   agreed. A month with no ledger difference gets no correction.

**Per person or total** (Q4): personal pay is personal data. In a company
with few employees the total of one employment type IS one person's pay,
so the total cannot go where every person of `csitea` reads (the Finance
screen, rule C7 as rewritten, section 1.4). The rule spec 123 already
applies (section 16.2, `hr_person_names`; 13.6 "no report row is a
person's") fits: per person by code only on Expenses -> HR costs, to the
accountants (`costs.write` in the operator workspace), names only to them;
the reports sum per component group. Agents never read a person's line
(C8).

### 11.3 Automatic: when, where, who

- **The action** (private repo, row N2): `./run -a do_nvs_payroll_month
  --env test|prd --month <YYYY-MM>` in `csi-int-nvs-utl`, on the main box
  (C6). It reads the resources of 11.2 one at a time (section 3.2), maps
  each wage type to a spec 123 component and each payroll employee to an
  `hr_people` code (both maps in the main-box settings file; no name is
  sent), and posts the month to the connector's payroll door (11.8 row
  F3). Its log carries counts and status only (section 3.2).
- **When**: nightly on the main box on days 1 to 5 of the next month, for
  the month before, plus by hand. The hub closes a month at 00:00
  Europe/Helsinki on the 6th (`store.CostCloseDay`,
  `internal/store/hr_costs.go:33`). After that the nightly run is the
  ledger check of 11.2 step 2: a difference lands once as a correction line
  in the open month (`corrects_period`, spec 123 16.2: a closed month is
  never rewritten). Q5.
- **Where it is stored**: as spec 123 `hr` lines in `cost_entries`
  (rdb 0245 + 0280), `source` = `connector:<provider> payroll <YYYY-MM>`,
  `account` = the ledger account the line is booked to (data the private
  side sends, at most 20 characters, as spec 123 16.2 defines the column;
  the number lives in the database, never in git), one line per person
  code and component, plus the organisation lines of 11.2. Not in the spec 125
  snapshot tables: those are read by every person of `csitea` (rdb
  `0260`), and the cost report already reads `cost_entries` (Q1).
- **Idempotent**: the door replaces the month's `connector:` lines of that
  provider as one set in one transaction: the set's key is (provider,
  period, `corrects_period`), so a correction set is replaced as a set too.
  The same month posted twice writes nothing the second time.
- **Against the other `hr` lines of the same person, component and month**
  (spec 123 16.4 counts every source that does not start with `computed:`
  as typed, `internal/store/hr_payroll.go:349`, and the booking removes a
  `computed:` line only when it rebooks it or no rate computes it any more,
  `:396-416`):
  - a **`computed:` line** (booked from the rates) is removed by the door in
    the same transaction: the payroll's amount is the real one, and leaving
    both would count the contributions twice in `cost_entries`. A later
    booking does not write it again, because the connector line counts as
    typed (Q9);
  - a **hand-typed line** (any other source) wins: the connector line is
    skipped and counted in the answer, so nobody's typed work is
    overwritten (Q9).
- **Who sees it**: Expenses -> HR costs per person code to the accountants;
  Reporting -> Costs -> Persons per group, and Total with the rest, to the
  estate's cost readers (`operatorReaders` = admin and product owner,
  `internal/hub/operator_read.go:26`; the accountants, `:52`); never an
  agent session, an act-as clone or another workspace. Not checked by this
  lane: whether an agent seat can hold one of those roles in the operator
  workspace; row F3 proves it cannot read a connector line.
- **What `topic:ba50f507` needs it for**: the owner's goal is full costing
  of every software project of spool-hub for the customer demo
  (`msg:3522524f`), with the personnel costs in the cost report beside the
  others (`msg:c5f312e8`); the member's personnel-cost report was made by
  hand from payslips and ledger extracts (`msg:cb898d98`, v1
  `msg:f0c4c138`, v2 `msg:8614cbe4`). Delivered there as data, not as a
  post: each month the report fills by itself. After each run the action
  sends one notice to the topic with no figure (C8, section 5.2 item 3):
  the month, "personnel costs updated", the link to Reporting -> Costs, and
  whether the books and the payslips agreed.

### 11.4 Test company first, then production

- N1 to N3 are built and proven against the Netvisor test company
  (`--env test`) into the `dev` hub, with made-up payroll in the test
  company and fixtures (section 1.1, owner order 1).
- Production only after `CSI-63` (P1..P5) and with the owner's go for the
  first `--env prd` payroll run (section 9 P7, row N4). The payroll resources are already
  on P3's list (line 596); nothing new is asked of Netvisor.
- **Acceptance** (row N4): the last closed month in production. On the
  `prd` hub, the month's connector lines summed per ledger account equal the
  ledger movement of that month on those accounts in Netvisor production,
  and the persons' gross and contributions equal the month's payroll
  batches; any difference is an organisation line with its reason. The
  accountant checks it on screen against Netvisor's own P&L for the month;
  no figure goes into a chat.

### 11.5 Rows: the monthly read (private repo `csitea/csi-int-nvs`)

Kind `secret` (payroll is personal data): `claude` main, `grok` backup
(the data rule; never `agy`, `qwen` or `mistral` for code). Each runs on
the main box when it reads the keys (C6).

| row | scope | tests | red control | docs |
|---|---|---|---|---|
| **N1** (B12) | parsers for the payroll batch list and batch (per person, wage type, employer side) and the ledger lines of configured account roles; extends B1 | fixture unit tests; live `--env test` probe `Status` = `OK` with zero figures in the log | plant an amount print in the batch parser: the log-hygiene test fails | `csi-int-nvs-doc` |
| **N2** (B13) | `do_nvs_payroll_month --env test --month <YYYY-MM>`: the figure of 11.2, the wage-type and person-code maps, the organisation lines, the post to F3 on `dev` | fixtures: accrual month, pay without a payslip, a pension account carrying the employee's share; a second post writes 0 lines | leave out the employer contributions: the fixture month total misses and fails; post twice without the replace-set: duplicate lines fail the count | `csi-int-nvs-doc` |
| **N3** (B14) | the nightly days-1-to-5 cron and the no-figure notice to `topic:ba50f507` | cron test with a mock hub: one run per night; the notice holds no amount | a notice carrying a figure: the notice test fails | `csi-int-nvs-doc` |
| **N4** (P7) | first `--env prd` run for the last closed month, then the nightly prd schedule; after `CSI-63` and the owner's go | the acceptance of 11.4 | none planted (production) | this section |

### 11.6 Order

F1 -> F2 -> F3 (11.8) before N2 posts anything; N1 may start now. N1 -> N2
-> N3 on `dev` against the test company; N4 after `CSI-63` and the owner's
go. F4 and F5 follow F2 and do not hold up the payroll read.

### 11.7 What csi-spl holds today under the Netvisor name

`git ls-tree -r --name-only origin/master | grep -ic netvisor` -> 17 paths
(read on `e7e0dd768`, 2026-11-24); beyond them, the files that name it:

| part | paths (lines with the name: `grep -ic netvisor <file>`) |
|---|---|
| rdb | `0255_netvisor_finance.sql` (30; settings with the bank, VAT and tax bookkeeping accounts, lines 58-62; snapshots, forecast items, card cost lines, lines 54-125), `0257_netvisor_refresh.sql` (5), `0258_netvisor_card_line_account_optional.sql` (6), `0260_netvisor_member_read.sql` (15; `netvisor_person_seat()`, line 54); and a comment in `0256_workspace_doc_restricted_to_human.sql:21` |
| hub | `internal/hub/netvisor.go` (172; routes lines 72-87), `netvisor_test.go` (53), `netvisor_internal_test.go` (12); `server.go:242-245,638`; `operator.go:303`; `openapi.json` (45) |
| store, wire | `internal/store/netvisor.go` (64), `netvisor_postgres.go` (81), `netvisor_test.go` (91); `internal/wire/netvisor.go` (45) |
| other hub code | `internal/config/config.go:472-477,924-925` (`SPOOL_HUB_NETVISOR_WORKSPACE`); `cmd/spool/hub.go:435`; `internal/channelmove/catalogue.go:207-208`; `internal/store/reporting_sql.go:70`; tests `rls_test.go:77-78`, `crosstenant_test.go` (17), `label_length_test.go` (3), `reporting_sql_test.go:178` |
| cnf | `csi-spl-cnf/csi-spl/all.env.yaml:662-666`; rendered `dev.env.json`, `prd.env.json`, `dev/tf/030-cloud-run-hub.vars.tfvars`, `prd/tf/030-cloud-run-hub.vars.tfvars` (1 each); `example.env.yaml:332-337` |
| WUI | `pages/reporting/finance.vue` (11), `components/reporting/finance/FinanceSettings.vue` (6; the bookkeeping-account form), `pages/reporting.vue:53-76`, `utils/reporting-finance.mjs` (37), `utils/reporting-tabs.mjs:34-77` (`netvisorReader`), `public/help-md/reporting.md:20`; `i18n/locales/*.json` (19 files, e.g. `en.json:4203-4259`); tests `tests/unit/reporting-finance.test.mjs` (58), `tests/e2e/reporting.test.mjs` (6), `tests/e2e/rail-order-default.test.mjs` (1) |
| orc | the credential-file guard `src/bash/scripts/box-state-pack.sh:13,40-41` (a regex naming the provider); comments in `lib/bash/funcs/spl-box-state-mounts.func.sh:93`, `src/bash/run/spl-box-state-backup.func.sh:15`, `spl-lane-handover-wip.func.sh:13`; tests `spl-box-state-backup.tst.sh` (4), `spl-box-state-mount.tst.sh` (2) |
| docs | this spec folder (5 files), `doc/md/netvisor-finance-store.md`, `doc/help/reporting.md`, `doc/md/csi-spl.feature.md`, `doc/md/workspace-doc-lock.md`, `doc/md/box-state-backup.md`, `doc/md/box-state-mount.md`, `doc/md/lane-handover.md`, three round plans (`bug-round-42-plan.md`, `bug-round-44-plan.md`, `refactor-round-33-plan.md`), `sat-alone-panel-plan.md`, specs 143 (`incomes.md`), 171 and 181 |

Two parts are tied to one country's books beyond the name: the settings'
bookkeeping account columns (`0255:58-62`) with their form
(`FinanceSettings.vue`), and the card routes and forecast categories as
fixed enums (`0255:91-92`, the card `route`).

### 11.8 Rows: the generic finance connector (`csitea/csi-spl`)

Kind `complex_coding` for F1 to F3 and F5, `simple_coding` for F4; the data
rule applies (finance schema): `claude` main, `grok` backup, never
`mistral` (coding, and the WUI rule). Every rdb row is forward-only
(developer guide 2.8.3; its number from `do_rdb_migration_next`) and runs
`PRE_PUSH_TIER=full`. Every row lands with its `csi-spl-doc/` change.

| row | scope | migration / config | tests | red control |
|---|---|---|---|---|
| **F1** | the provider-neutral tables, empty: `finance_settings` (tenant, `provider` text, owner, env, refresh request; NO bookkeeping account column), `finance_snapshots` (+ `provider`), `finance_forecast_items`, `finance_cost_lines` (card route as a bounded text, not an enum), `finance_person_seat()`; the same `FORCE ROW LEVEL SECURITY` policies as `0255` + `0260` | `csi-spl-rdb/src/sql/postgres/spool-hub/<next>_finance_connector.sql` | `TestRLSCoversEveryTenantTable`; `TestFinanceStoreMemberRead` | the `0255` `owner_scope` in place of the member read: a member reads empty, the test fails |
| **F2** | store, wire and hub on the new tables: `internal/{store,wire,hub}/finance*.go`; routes `GET /v1/view/finance/forecast`, `GET /v1/view/finance/cost-lines`, `POST /v1/finance/refresh`, `GET` and `PUT /v1/finance/settings`, `PUT /v1/operator/finance/owner`, `POST /v1/operator/finance/snapshots`, `GET /v1/operator/finance/refresh`; `openapi.json`; the old routes still served for one release so the private sync can switch | cnf `SPOOL_HUB_FINANCE_WORKSPACE` beside the old name (the new one wins): `all.env.yaml`, the rendered tfvars, `example.env.yaml`; step `030` apply with the owner's go | `TestFinanceHubRBAC`, `TestFinanceCrossTenant` (from the Netvisor ones) | widen the reader check to `rbac.Admin`: an act-as clone reads 200, the test fails |
| **F3** | the payroll door: `PUT /v1/operator/finance/payroll/{month}`, operator token, the finance workspace only; writes spec 123 `hr` lines with `source` `connector:<provider> payroll <YYYY-MM>`, person by `hr_people` code (an unknown code is refused), the component must exist; replace-set keyed by (provider, period, `corrects_period`); a closed `{month}` answers 409 `month_closed`, and the action then posts the difference to the open month with `?corrects=<closed month>` (written with `corrects_period`); removes the `computed:` line of a component it posts; a hand-typed line wins (skipped, counted) | none (rdb 0245 + 0280 suffice) | `TestFinancePayrollReplace` (twice = 0 writes), `TestFinancePayrollClosedMonth`, `TestFinancePayrollAgentReadsNothing`, `TestFinancePayrollReplacesComputed` | drop the replace-set: the second post doubles the month; keep the `computed:` line: the month's employer side counts twice; both tests fail |
| **F4** | WUI: Reporting -> Finance provider-neutral: `financeReader` for `netvisorReader`, the bookkeeping-account form removed (the accounts live in the private settings file, section 5.2 item 1), strings without the provider name in all 19 locales, the language check before it ships | none | `pnpm run typecheck`; `reporting-finance.test.mjs`, `i18n-parity`, `i18n-no-raw-text`; Chrome `test:e2e` `reporting.test.mjs` | a leftover provider-named string: the F5 hygiene word fails the sweep |
| **F5** | contract: drop the `netvisor_*` tables and `netvisor_person_seat()`; stop the old routes; the provider name out of `channelmove/catalogue.go`, `rls_test.go`, `crosstenant_test.go`, `label_length_test.go`, `reporting_sql.go`, `reporting_sql_test.go`, `config.go` and the cnf; the orc credential guard reads its name list from the cnf; the docs of 11.7 rewritten or moved (Q8); then the name joins the hygiene sweep's banned words, with a path allow-list entry in the same Sweep step (`.github/workflows/10_ci-quality.yml`, beside `allow_line`; the sweep exports every tracked file, `csi-spl-iac/src/bash/run/check-dist-hygiene.func.sh:56`) for the migrations that keep the name for ever: `0255`, `0256`, `0257`, `0258`, `0260` and the drop migration | `<next>_finance_connector_drop_legacy.sql`; the old cnf key removed (step `030` apply, owner's go) | `run-all-tests.sh` of api, orc and iac; `do_check_dist_hygiene` | plant the name in a WUI file: `do_check_dist_hygiene` fails |

The migrations `0255`, `0256` (a comment), `0257`, `0258`, `0260` and
F5's drop migration keep the name for ever (forward-only), so it stays in
the migration history only, behind F5's allow-list entry.

### 11.9 Questions for the owner

The dispatcher asks them as one form. Each has a recommendation.

| # | question | options | recommended |
|---|---|---|---|
| Q1 | Where is the monthly personnel cost stored? | **A** as spec 123 `hr` lines through the connector's payroll door (the cost report and the accountants' screen read them); **B** in the finance snapshot tables, on the Finance screen; **C** both | **A**: the report already reads them, and B shows pay to every person of `csitea` |
| Q2 | Which number is the month's cost? | **A** the ledger of the pay period month, split by the payroll: the payroll on days 1 to 5, the ledger's difference as a correction once booked (11.2); **B** the payroll by payment date; **C** the ledger only, no split | **A**: it equals the books and still shows persons and components |
| Q3 | Which accounts? | **A** the two salary-cost accounts plus the social-cost accounts the accountants name; **B** only the two named in the poll | **A**: the two hold gross pay only; `msg:8939ad9f` asks for the contributions too |
| Q4 | Per person or total? | **A** per person by code to the accountants only, reports per group (as spec 123 today); **B** the month's total only | **A** |
| Q5 | When does it run, and a late change? | **A** nightly on days 1 to 5 for the month before (payroll), then nightly the ledger check until the month's books agree, a difference as a correction line in the open month; **B** once on the 5th; **C** until the accountant marks the books closed (needs a change of the month lock) | **A** |
| Q6 | The connector's name in csi-spl? | **A** `finance` (`finance_*`, `/v1/*/finance/*`); **B** `accounting`; **C** `books` | **A**: the screen is already Reporting -> Finance |
| Q7 | How do the tables change? | **A** new tables, filled again by the next sync, the old ones dropped after (F1, F5); **B** `ALTER TABLE ... RENAME` in place; **C** new tables plus a copy of the rows | **A**: the snapshots are derived and the source is Netvisor; B breaks the hub revision still serving during the rollout |
| Q8 | Where does this spec go? | **A** spec 125 and the Netvisor docs move to `csi-int-nvs-doc`; csi-spl gets a short connector spec; **B** spec 125 stays in csi-spl | **A**: it follows `msg:8ab39b9d` |
| Q9 | The connector line against the other lines of the same person, component and month? | **A** a hand-typed line wins (the connector line is skipped and counted); a `computed:` line is replaced by the connector line; **B** the connector line replaces both; **C** the connector line replaces neither (the `computed:` line stays and the month counts twice) | **A**: nobody's typed work is overwritten, and nothing counts twice (spec 123 16.4) |

## 12. Bank account transactions (`account_transactions`, rdb `0443`, `SPL-9927`)

The table `account_transactions` holds one row per bank transaction of a
workspace, as the bank's own web page shows it: the company's account and
card and the owner's private account and card (`holder`, `source_kind`;
a card keeps only its last 4 digits), with every field the bank shows in
`details`. The owner asked for it so he need not sign in to the bank each
time (`HUM-10`, `csitea` topic `d60edc91`, `msg:ca7e2e00`). Each load sets
`last_refreshed_at` on every row of the account, so `max(last_refreshed_at)`
is when the data was last refreshed (`msg:a297f5ae`), also when a load
brings no new row. The data comes from the bank page through a CSV kept on
the owner's main box, loaded from there; no row is seeded by a migration. Access
is the `0255` shape: the workspace's `tenant_scope` plus a RESTRICTIVE
`owner_scope`, so only the human named in `owner_human_id` reads or writes
a row; another member, a scope with no human, another workspace and the
operator scope read and write 0 rows (`account_transactions_test.go`); the
workspace delete's counting door (rdb `0414`) counts its rows, no more. The
first creation, on prd, was by hand on the owner's order (`msg:097e37b8`:
"just appl the table to the db ad-hoc , add the sql code with the proper
commit on the lane later one"); `0443` carries the same DDL, so on prd it
changes no column or row and on dev it builds the table, plus the counting
door's grant and policy, which the hand DDL lacked.

## 13. Writing to Netvisor: purchase invoices in, payments prepared (v0.6, `SPL-10153`)

Plan only: nothing in this section is built yet, and no Netvisor call was
made to write it. The rows are W1..W10 ([tasks.md](tasks.md) section 9);
the design per row is in [plan.md](plan.md) section 5.

### 13.1 The owner's words, with their message ids

| msg | where | the owner's words | what it decides |
|---|---|---|---|
| `msg:23761980` | `csitea` topic `cbae4271`, poll `4193e135`, answer B | "Направете записа и през API, с таксата за всяка фактура" ("make the entry through the API too, with the fee per invoice") | agents write purchase invoices and prepare payments through the API, and the fee per imported invoice is accepted; replaces D5 ("for now read-oly", section 1.5) for these two things only |
| `msg:3acba3ee` | the same topic | "не върши механичната работа , казвай му какво да прави , той да си ги попълва и само накрая му ги одобрявай" ("don't do the mechanical work, tell it what to do, it fills them in, and only at the end you approve them") | the agent ENTERS; a person APPROVES |
| `msg:f268fd30` | the same topic | "If the api function does not exist and CAN be coded in our api , spawn another discussion - a tecnical one , in the spool-hub channel of this workspace with the issues to create it" | the technical discussion `2cc8ded0` and one issue per row (13.6) |
| `msg:6ce21860` | `csitea` topic `2cc8ded0` | "yes , add them and ad the end tell [`HUM-24`] how-to use the prompt to use those functions" | row W10, the last: a how-to for `HUM-24` |
| `msg:9995129b` | the same topic | "and she should be able to call them ,but the api calls shuld happen only on the [main] box , aka if the [main] box is offline a msg tag to me , do not transfer the calls on the [satellite] box" | requirements R10..R13 |
| `msg:e3f7c28a` | topic `b71ced9e` | "so the same principle as before - the agents do most of the cognitive and mechanical work - the humans the last decision with minimun effort !!!" | the person's part below: one click per invoice, one per payment |

**The person's part** (`msg:e3f7c28a`, `msg:3acba3ee`). The agent reads,
fills in, checks and prepares; the person only decides:
1. **One click per invoice**: the green approve button on the entered
   invoice, page Purchases > Purchase invoices > Open purchase invoices
   ([research.md](research.md) 3.3, S36, S37; the vendor's pages also
   give a second path, so W3 records the real one on the test company).
2. **One click per payment**: approve the prepared transfer, page
   Purchases > Open and Paid Bank Transfers (S35); then, once per batch
   and not per payment, "Authenticate to confirm payments" in Ready for
   payment, which asks for strong identification (S35). So a payment
   costs one click plus a share of one sign-in, not one click alone. W6
   records both pages on the test company; W10 tells `HUM-24` which page
   is which.

### 13.2 Scope

In scope, and only this:
1. **Enter a purchase invoice** (`purchaseinvoice.nv`), with its PDF, in
   the status a person still has to approve.
2. **Attach a PDF** to an invoice already in Netvisor
   (`purchaseinvoiceattachment.nv`).
3. **Name who checks and who approves** an entered invoice
   (`purchaseinvoicecirculation.nv`), only if W3 shows an imported invoice
   reaches no person's approval list by itself (13.5).
4. **Prepare a payment** of an invoice a person has approved
   (`payment.nv`): a bank transfer that waits in Netvisor until a person
   confirms it. Source: the vendor's page, "Bank transfers can be imported
   via the API but they must be accepted or paid in Netvisor"
   ([research.md](research.md) 3.3, S32). This sentence is the safety
   ground of the whole plan, and a vendor page is not a proof: **W6 does
   not run on the company's own books until its first run on the test
   company has shown the transfer waiting for a person.**
5. **Read whether a prepared payment still waits**
   (`unprocessedoutgoingpayments.nv`).

Out of scope: approving or posting an invoice by API
(`purchaseinvoicepostingdata.nv`), confirming or sending a payment, any
other write resource (`accounting.nv`, `eScan.nv`, `salesinvoice.nv`,
vendors), and every read that sections 3 to 11 already cover.

### 13.3 What exists today (read 2026-12-30)

| what | state | evidence |
|---|---|---|
| The box fetcher | it is the private repository's `do_nvs_*` actions (`csitea/csi-int-nvs`, `csi-int-nvs-utl/src/bash/run/`), not a csi-spl action. The name `do_spl_netvisor_read` was only a planned name in [research.md](research.md) section 6 (option B, v1.2, commit `2b219b5184`) and was never built under it; the owner's code-location rule (section 1.1 item 4) put the Netvisor client in the private repository, so it is not, and never will be, on csi-spl's `master` | `git log --all -S do_spl_netvisor_read` in csi-spl -> research commits only; `csitea/csi-int-nvs` `origin/master` `1243997` holds `do_nvs_api_call`, `do_nvs_sync`, `do_nvs_cash_forecast`, `do_nvs_card_costs`, `do_nvs_private_cost` |
| One write already exists | `do_nvs_private_cost` books one invoice paid with a private card as a trip expense (`tripexpense.nv`, `CSI-280`, `SPL-9832`): a dry run by default, a send only with `DRY_RUN=0` and the owner's go message id, a local 0600 record written BEFORE the send so the same invoice (seller + number) is never sent twice, a call lock, no figure on the console. W1 starts from it | `csi-int-nvs-utl/src/bash/run/nvs-private-cost.func.sh` header, `csitea/csi-int-nvs` `1243997` |
| A box check | none: no action checks which box it runs on; only the key file's place keeps the calls on the main box (C6) | `git grep -n -i hostname -- csi-int-nvs-utl/src` in `csitea/csi-int-nvs` -> `run.sh` sets `HOST_NAME` only |
| The write calls | none of the six resources of 13.2 is called by any code | the same repository, `git grep -n 'purchaseinvoice\.nv\|payment\.nv'` -> 0 lines in code |
| Rights in the production company | allowed: `purchaseinvoicelist`, `getpurchaseinvoice`, `paymentlist`, `accountbalance`; **blocked**: `purchaseinvoice`, `purchaseinvoicepostingdata`, `purchaseinvoicecirculation`, `purchaseinvoiceattachment`, `payment`, `unprocessedoutgoingpayments`, `accounting`, `escan`. The integration-specific column was not read | an agent's read-only look at Netvisor's rights page, 2026-12-30 (`99348bb8`) |
| The test company | the integration is registered there "with all API resource access rights switched on" (2026-11-03); the private actions take `--env test` | section 2.2; `csi-int-nvs-doc/netvisor-integration.md`. Whether that still holds for the write resources: **not checked** (no call made) |
| Who is offline | the hub marks a box `offline` when its connection ends (`internal/hub/presence.go`); the spawn placer holds a lane hand-pinned to a box that cannot take it, with no fall-over (`spl-spawn-place.func.sh`, SPL-2088, SPL-9529) | `origin/master` `11f1597e73` |

### 13.4 Requirements (each with its test)

| # | requirement | the test that proves it (row) |
|---|---|---|
| R1 | **An agent enters, a person approves** (`msg:3acba3ee`): an invoice is entered only in the status `open`; the code never sends `approved` or `accepted`, which the API itself would take (S33) | a fixture whose status is approved: the request builder refuses, nothing is sent (W3) |
| R2 | **A person confirms each payment, and nothing is paid twice**: the code only prepares a transfer, never confirms or sends one, and prepares one only for an invoice a person has approved. It refuses an invoice that Netvisor shows paid, part-paid beyond its open sum, or with a transfer of ours still waiting (`unprocessedoutgoingpayments.nv`, read first); it pays at most the open sum; for an invoice W3 entered, the payee account, amount and reference must equal W3's record | one red fixture each: not approved, paid, part-paid, a transfer waiting, sum above the open sum, another payee account, another reference -> refused, 0 calls (W6a) |
| R3 | **No approve or posting right is asked for** unless a row shows why it is needed: `purchaseinvoicepostingdata` is in no row's rights list | the rights table of 13.5; review |
| R4 | **The same invoice is never entered twice**: before an entry, Netvisor is read for the same supplier and invoice number, and the local record, keyed by that pair, is checked; either hit refuses the entry | a fixture list holding the same supplier + number: refused before any POST (W2, W3); two go ids for one supplier + number -> 1 call (W1) |
| R5 | **A dry run is the default, and a send needs a person's go**: every write action builds its request and a summary and sends nothing unless `DRY_RUN=0` and the id of a go message are given; W1 reads that message from the hub and sends only if a person in the askers list wrote it, in the request's discussion, as the answer to the go form that carries this request's key (plan 5.1 item 4) | no `DRY_RUN`: 0 calls; **red test**: the id of a message an agent wrote -> 0 calls; a go form answered for another key -> 0 calls (W1) |
| R6 | **Every write is logged without a key, an amount or a name** in any public place (console, log, spool post, issue, git): resource, status, request id and counts only; the request and the summary go to 0600 files on the main box | a planted amount in the log line: the log-hygiene test fails (W1) |
| R7 | **Keys stay in the 0600 file on the main box** (C6); a write action refuses a settings file of any other mode | a 0644 test settings file: refused before any call (W1) |
| R8 | **The test company first**: each write row is proven with `--env test`; `--env prd` only after the admin switched that row's right on (13.5) and the owner's go | the row's `--env test` proof (W3..W7) |
| R9 | **The fee is counted**: each real entry's summary says that one imported invoice is charged (13.5) | the summary fixture (W3) |
| R10 | **`HUM-24` may ask for every function, as `HUM-10` may** (`msg:9995129b`): a request from either is queued and run the same way; another person's is refused with a reason | two asks, from `HUM-10` and `HUM-24`, queue the same row; a third person's is refused (W8) |
| R11 | **The calls run only on the main box**: every write action, and every read action W2 and W7 add, refuses on any other box before it reads the keys; no queue, placer or fall-over moves such a request to another box | **red test**: the action run with the box id of another box exits non-zero with 0 transport calls (W1); **red test**: a queued request pinned to the main box, main box offline, stays queued over N placer ticks and is launched nowhere else (W8) |
| R12 | **Main box offline = one post that tags `HUM-10`**: when a request comes while the main box is offline, ONE post in the asker's discussion tags `HUM-10` and says the request waits; it runs when the main box is back, or not at all, never elsewhere. The post is sent by the spawn placer of the box that holds the dispatch lease (never the main box, which is down). Not checked: how soon the lease moves off a box that stops renewing it | **red test**: main box offline over N ticks -> exactly 1 post, from the placer of the other box; without the once-marker the test sees N posts and fails (W9) |
| R13 | **After an outage a waiting request runs once, never twice**: the queue row is launched once, and the write action's local record, keyed by the business key, refuses a second run of the same request id or of any request for the same invoice | replay the same request after the outage: the second run is refused and the transport counts 1 call in all (W1, W9) |

### 13.5 Rights and fees

**For the FIRST row in the order, W1: no right.** W1 builds the write gate
and calls nothing in Netvisor. W2 reads only resources already allowed in
production (`purchaseinvoicelist`, `getpurchaseinvoice`).

**For the first row that writes, W3, the admin switches on ONE right**, on
Netvisor's page "Rajapintaresurssien käyttöoikeudet" (Company menu > Access
rights for interface resources): `purchaseinvoice` from blocked to
"Sallittu" (allowed), in the company's column and in the integration's own
column. The page's name, the value "Sallittu" and "per integration too"
come from the read-only look `99348bb8` (2026-12-30), the menu path from
[research.md](research.md) S7; that look did not read the integration's
column, so that a second column exists is that look's word, **not
checked**. That is the whole list for W3; nothing else is switched on before a
later row needs it.

| row | right switched on (the name on Netvisor's page) | when |
|---|---|---|
| W1, W2 | none | |
| W3 | `purchaseinvoice` | before W3's first `--env prd` run |
| W4 | `purchaseinvoiceattachment` | before W4's first `--env prd` run |
| W5 | `purchaseinvoicecirculation` | only if W5 is needed (13.2 item 3) |
| W7 | `unprocessedoutgoingpayments` | before W7's first `--env prd` run, so before W6a |
| W6a, W6b | `payment` | before W6b's first `--env prd` run (W6a only reads) |
| never | `purchaseinvoicepostingdata`, `accounting`, `escan` | R3 |

**The fee per invoice**: every purchase invoice imported with
`purchaseinvoice.nv` is charged as an e-invoice transaction; the price list
in force on 1.10.2026 has e-invoice reception at 0.87 to 0.34 € per invoice
by monthly volume band, excl. VAT, and the vendor's API pricing page says
the interface may be priced per transaction at the e-invoice price
([research.md](research.md) section 2.1, sources S5, S22). The rate for this
company's contract was not read. No fee was found for `payment.nv`,
`purchaseinvoiceattachment.nv` or `purchaseinvoicecirculation.nv` (S5 lists
fees on `accounting.nv` with attachment, `purchaseinvoice.nv` and
`eScan.nv` only).

**Not checked** (each needs a person in Netvisor, or a page not yet read):
the API user's profile and rights; the integration-specific rights column;
whether `purchaseinvoicelist.nv` filters by invoice number (W2 compares in
code if not); **whether editing an approved purchase invoice resets its
approval** (the vendor's pages do not say; S35 says an edited approved
bank transfer loses its approvals; W3 proves it on the test company, and
until then W6a re-reads the invoice right before each payment); whether
`purchaseinvoiceattachment.nv` exists as its own resource (no vendor page
found, S33). **Read since**: paying a transfer asks for strong
identification once per batch (S35, the person's part in 13.1);
`payment.nv` has no element that links the transfer to the invoice (S32),
so W6b keeps that link in its own record.

### 13.6 Rows and their issues

The rows, in order, are [tasks.md](tasks.md) section 9 (W1..W10), each one
lane and one issue under epic `SPL-2400`, linked to the discussion
`2cc8ded0`. Against the six issues first planned there: issue 1 is W1;
issue 2 is cut in two, W2 (the duplicate check, a read) and W3 (the entry
with its PDF); issues 3 to 6 are W4 to W7 (W6 runs as two lanes on its
one issue: W6a, the checks before a payment, and W6b, the send; the read
of waiting transfers, W7, now comes before them); W8 and W9 are new (R10 to R13);
W10 is the how-to for `HUM-24`, last.

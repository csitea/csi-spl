# 125 Tax tracking: how agents follow the company's taxes each month

Version v0.1 (2026-11-28, `SPL-6762`, epic `SPL-2380`): the process only.
It describes how an agent follows the company's taxes each month: the
sources, who may read them, the checks (rules A, C and D), what the agent
posts and to whom, and what it never does. It builds nothing and holds no
figure. Sibling of [spec.md](spec.md) (the accounting-system integration);
the [questions for the accountants](accountant-questions.md) stay there.

Source: the owner's answer **SP** in `csitea` `topic:d51fbf45`
(`HUM-10`, `msg:85a0dbe3`, 2026-11-26: write the spec of the process,
option A of the question `msg:3eaab78b`), on the "AI action: Spec" of
`HUM-24` (`msg:2ead4d7a`, 2026-11-25). Rules A, C and D: `csitea`
`topic:d195251d` (`HUM-24`, `msg:6e95e5c1`, 2026-11-25, recorded in
`msg:6ea5dd86`, issue `CSI-121` done, `msg:463a488c`); B and E were not
adopted (`msg:6ea5dd86`).

Public repository: this file names no figure, no tax or invoice document
number, no bank, no account, no link to a stored document and no person.
It says **the company**, and roles: **the owner** (`HUM-10`), **the finance
contact** (the workspace member who follows the topic and checks the
accounting system, today `HUM-24`) and **the accountant** (the external
bookkeeping firm).

---

## 1. What went wrong, and what caught it

The process below is written from what the agents ran in `topic:d51fbf45`
between 2026-11-24 and 2026-11-27. Three errors reached the finance contact
before any check did:

| # | error | where it entered | caught by | rule that now stops it |
|---|---|---|---|---|
| E1 | an invoice date was read as the payment date, and a later date said in chat was taken as "the payment day" without a document. The summary then called a payment "not needed" that was already due and paid | a summary post and an e-mail draft to the accountant | the finance contact, in the accounting system (`msg:e1166b7a`) | A: a date names its document and its field, never a chat line |
| E2 | the tax portal's payment list (CSV, decimal comma, four decimals) was opened in a spreadsheet with an English locale: every amount, on every row, read 10 000 times too large | a converted spreadsheet in the shared folder | the finance contact, by eye (`msg:d68c5026`) | C: a conversion is reconciled with its source's total and row count |
| E3 | the summary said the prepayment is paid every month; the prepayment decision sets a fixed number of instalments in part of the year | the summary of 2026-11-24 | an agent re-reading the documents for this spec (`msg:3eaab78b`) | A: the schedule comes from the decision document, never assumed |

All three share one cause, as `msg:e9364c3f` put it: a number or date was
read or copied by one agent and nobody compared it with its source. The
check that found the true values (`msg:2e00000d`) compared each value with
the tax portal's payment list, the accounting system's invoice and payment
rows and the two decision documents, and named each source.

A fourth risk was named by the owner, not yet an error: several people or
agents writing to the accountant about the same thing (`msg:7ca609d4`).
Rule D answers it.

## 2. Sources and who may read them

| source | what it gives | how it is read | who reads it |
|---|---|---|---|
| the tax portal (the tax administration's online service) | the decisions (prepayment, final assessment, reminders), the monthly statement of transactions, the monthly payment-status summary, payment certificates, messages, the list of payments and refunds (CSV) | downloaded in a session the owner opens with the owner's own strong authentication; the program keeps no password and changes nothing in the portal | the owner logs in; an agent reads only the downloaded files |
| the accounting system | purchase invoices from the tax administration (invoice date, due date, amount), their payments, the remaining balance | today: what the finance contact reads in it or shows from it; later: the read-only integration of [spec.md](spec.md) | the finance contact and the owner; agents see only what a person posted (Q1) |
| the company's shared document folder (Google Drive) | the stored copies of the portal documents | read in place | the workspace's people and the agent of the process; the accountant has read access to the folder |
| the workspace topic | what the people said and decided | the hub | the topic's members |

The shared folder keeps one tree per year and month,
`<year>/<year>-<month>/vero/`, with one sub-folder per document kind:
`decisions`, `statements`, `balance`, `certificates`, `msgs`, `payments`. A
file name starts with the document's date, so a folder sorts by date. A
document goes to the month in which it arrived.

A chat line is never a source for an amount or a date (E1): it says what to
look up, not what the value is.

## 3. The monthly cadence

| when | step | who |
|---|---|---|
| each week (planned: Tuesday afternoon, Finnish time) | fetch the new portal documents into the month's folder and post a short "what is new" list: kind, document date, file name | a scheduled fetch in a session the owner opens; prepared, **not switched on** as of 2026-11-24 (`msg:085655ca`); not re-checked since (Q2) |
| after the portal's month-end documents arrive (the statement of transactions and the payment-status summary) | the monthly check (section 4): the instalments and payments due in the month, the credit left unused in the portal, the next due dates | the agent of the process |
| on a new decision (prepayment, change of prepayment, final assessment) | re-read the instalment schedule from the decision; the old schedule is replaced, never merged | the agent |
| when the finance contact or the owner reports a difference | mark the affected lines "do not act on these" in the topic at once, then re-check them from the sources | the agent |

The cadence is monthly; nothing in it runs more often than the weekly
fetch.

## 4. The monthly check

For the month just closed, the agent:

1. lists the tax items due in the month from the documents: each with its
   kind, due date and amount, and the document, row and field it came from;
2. matches each due item with a payment: in the portal's payment list
   (received date, amount) and, for an item paid through the accounting
   system, its purchase invoice and payment row (due date, payment date,
   remaining balance);
3. reads the credit left unused in the portal from the payment-status
   summary or the payment list, never by adding up an earlier summary;
4. reads the next due dates from the decisions in force (E3);
5. says what it could not check, and why (a document not yet downloaded, a
   session the owner has to open), instead of filling the gap.

The result is one post (section 6). It changes nothing anywhere.

## 5. The rules, and how each is verified

### 5.1 Rule A: every amount and date names its source

Every amount and every date in a post, a summary or a file names its
source: the document (kind and document date), the row, and the field, with
the field's own label from that document. "Invoice date", "due date" and
"payment date" are three fields; the agent copies the label it read and
never infers one from another (E1).

Verified by:

- the agent, before it posts: each amount or date of the draft has its
  source next to it; a value without one is removed or marked "not checked";
- the post ends with one line, `Sources: <n> values, <n> with a source`.
  The two numbers are equal, or the post says which values are not checked;
- the reader can open any value's document and find it in the named field.

### 5.2 Rule C: every export is reconciled with its source, the original kept

Every export or conversion (a CSV into a spreadsheet, a portal list into a
table, a file for the accountant) is reconciled with its source:

- the same number of rows;
- the same total of each amount column, in euros with two decimals;
- the amounts parsed with the source's decimal separator, never the
  spreadsheet's locale (E2);
- the original kept unchanged beside the new file (the same content as
  downloaded), and the new file named so that it cannot be taken for the
  original.

Verified by: the post that announces the file carries
`Reconciled: rows <n>/<n>, total equal, original unchanged`. A conversion
that does not reconcile is not shared; the agent reports the difference
instead.

### 5.3 Rule D: nothing goes out without an explicit "yes"

Nothing goes out of the company (an e-mail to the accountant, a message or
form to the tax administration, a file shared outside the workspace)
without an explicit "yes" from the responsible person: the owner, or the
person the owner named for that message (Q3).

- The agent prepares the text and the attachments and posts them in the
  topic with the recipient, checked under A and C.
- The "yes" is a post in the topic that answers that draft. Silence, an
  acknowledgement or a "yes" to an earlier draft is not one.
- One sender per message: the "yes" names who sends it. An agent sends only
  when the "yes" says the agent sends it.
- A correction to something already sent is a new draft and a new "yes";
  when the finance contact or the owner says no new message is needed
  (`msg:8f51508f`), none is written.

Verified by: when the message has gone out, the agent records the message
id of the "yes" in the topic; a message sent without one is an error,
reported in the topic.

## 6. What the agent posts, and to whom

- **Where:** the company's finance topic in the `csitea` workspace, in the
  language of that topic. Never figures outside that workspace: not in
  another workspace, git, a spec, a log or CI output ([spec.md](spec.md) C2).
- **To whom:** the owner and the finance contact read it; the accountant
  gets only what passed rule D.
- **What:** the monthly check (section 4) as a short table (item, due date,
  paid: date and amount, source), then the open points, then the
  `Sources:` line (A) and, when a file is attached, the `Reconciled:` line
  (C).
- **When a value turns out wrong:** first a post that marks the affected
  lines "do not act on these", then the checked values with their sources,
  then where the error entered and which field was misread.
- **A question to a person** is a poll form, never options in prose (fleet
  rule).

## 7. What the agent never does

- Never sends, files or shares anything outside the company without rule
  D's "yes".
- Never writes to the tax portal: no form, no request, no change of a
  prepayment, no payment. A change the company wants is drafted and goes
  through rule D; the owner or the accountant files it.
- Never writes to the accounting system or the bank: no payment, no
  cancelled or edited invoice. Read only ([spec.md](spec.md) D5).
- Never holds or asks for the owner's login, password or strong
  authentication, and never handles a credential.
- Never deletes or overwrites a stored original; a wrong copy is reported
  to whoever made it (`msg:99b4109b`).
- Never takes an amount or a date from a chat line or from an earlier
  summary (A).
- Never decides a tax matter for the accountant: whether a prepayment
  change is justified is the accountant's call (`msg:c0af4956`).

## 8. Open questions

| # | question | for |
|---|---|---|
| Q1 | [spec.md](spec.md) D1 says agents never see the accounting system's figures (the integration's data). In this process an agent read tax figures from downloaded portal documents and from what the finance contact posted. Does the tax process keep that, or does it move behind the integration's no-agent door once that is built? | owner |
| Q2 | Is the weekly portal fetch to be switched on, and in whose session? Its state after 2026-11-24 was not re-checked for this spec. | owner |
| Q3 | Who is the responsible person for rule D, by recipient: the owner for everything, or the finance contact for messages to the accountant? | owner |
| Q4 | Does the monthly check run on a fixed day (for example the first working day after the portal's month-end documents), or only when those documents arrive? | owner, finance contact |
| Q5 | Are rule A's and rule C's lines (`Sources:`, `Reconciled:`) checked by code before a post in the finance topic, or do they stay the agent's own check? | owner |

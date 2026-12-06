# Receipts mailer: the month's receipt files to the receipts inbox

`do_spl_receipts_mail` (csi-spl-orc, SPL-7348, spec
[125](../../specs/125-netvisor-integration/spec.md)) mails every photo or PDF
attached in a channel topic named `<YYYY-MM> kuitit` to the bookkeeping
service's receipts inbox, once per file, and posts back what it sent. It is
started by hand only: no cron, no timer (owner HUM-10, 2026-12-05).

The action is provider-neutral: spec 125 section 2.1 keeps provider-named code
in the private integration repository, and section 11.8 row F5 bans the
provider's name from this one. The inbox address is box-local configuration.

## 1. What one run does

1. Finds the month's topic (`RECEIPTS_MONTH`, default the current UTC month)
   by its subject in the channel, read through a desk agent seated on the box.
   No topic yet: `DRY_RUN=0` posts `<YYYY-MM> kuitit` into the channel, so
   the first run of a new month opens it.
2. Reads the topic (`spool hub-tail`). Each attached file named `*.pdf`,
   `*.jpg`, `*.jpeg`, `*.png`, `*.heic`, `*.heif` or `*.webp` whose sha256 is
   not in the ledger is new. The same file posted twice is mailed once.
3. With `DRY_RUN=0`, per new file: fetches it, checks that its bytes hash to
   its sha256, mails it over SMTP with STARTTLS (one mail per file; the
   subject is `Receipt: <first line of the post>`, the body the post's text,
   the file name and its sha256), then adds the ledger row.
4. With `DRY_RUN=0`, posts one reply into the topic: each file's name, short
   sha256 and sent time, and how many files the ledger holds for the month.

`DRY_RUN=1` (the default) reads the topic and lists what it would mail. It
mails nothing, posts nothing and writes no file.

Write the description of a receipt (vendor, card date, amount, what was
bought) in the text of the post that carries the file: that text is the mail's
subject and body (owner HUM-10, `#laskut` msg 4119d241). The action never puts
it in a log line or a post.

## 2. Box-local configuration

Every setting can be an env var; the rest come from
`RECEIPTS_CNF_FILE` (default `$HOME/.config/csi-spl/receipts-mail.env`),
`KEY=value` lines, mode `0600`, owned by the user who runs the action (both
are checked: anything else is refused), never in git. The env wins over the
file.

| key | what |
|---|---|
| `TENANT_ID` | the workspace of the channel |
| `RECEIPTS_CHANNEL` | the channel id, without `#` |
| `DESK_AGENT` | the desk agent seated in that channel on this box; the hub reads and posts as it |
| `DESK_BOX` | the desk box id (default: the box's `SPOOL_DESK_BOX`) |
| `RECEIPTS_MAIL_TO` | the receipts inbox address |
| `RECEIPTS_MAIL_FROM` | the sender address the inbox accepts |
| `RECEIPTS_SMTP_HOST` | the SMTP submission host of that sender's mail provider |
| `RECEIPTS_SMTP_PORT` | default `587` (STARTTLS required) |
| `RECEIPTS_SMTP_USER` | the SMTP login, usually the sender address |
| `RECEIPTS_SMTP_PASSWORD_FILE` | a mode `0600` file, owned by the run user, holding the SMTP password (an app password; spaces are kept) and nothing else |
| `RECEIPTS_LEDGER` | default `$HOME/.local/state/csi-spl/receipts-mail.tsv` |

With `DRY_RUN=0` a missing or loose setting is a FATAL before any hub call;
with `DRY_RUN=1` it is a WARN. Only the names of the missing settings are
logged, never a value.

The inbox accepts mail only from the sender on its allow-list, so mail is sent
from that address's own mailbox; a receipt that arrived in another mailbox is
first forwarded there, or attached in the month's topic.

## 3. Run it

From `csi-spl-orc`, as the user who owns the desk and the configuration:

1. `ENV=prd ./run -a do_spl_receipts_mail` lists what it would mail.
2. `ENV=prd DRY_RUN=0 ./run -a do_spl_receipts_mail` mails it and posts the
   list back into the topic.
3. A past month: add `RECEIPTS_MONTH=YYYY-MM`.

The default month is the current UTC month. A receipt attached in last
month's topic after that month's last run is mailed only by a run with
`RECEIPTS_MONTH=<last month>`: on the first run of a new month, run the
previous month once too.

The ledger makes a re-run safe: a file already mailed is skipped. A run that
fails part way stops at the failing file; the next run continues there. Two
runs at once: the second is refused (a lock beside the ledger).

- A mail the relay refuses gets no ledger row, so the next run sends it.
- If the relay accepted a mail but the connection failed before curl saw
  the answer, the run treats it as refused and the next run sends that file
  again: SMTP cannot tell the two apart. The inbox may then hold one
  duplicate.
- If the mails went out but the post back into the topic failed, the ledger
  already holds them, so no later run posts that list again. The run ends
  with a FATAL naming the cause; the ledger rows (section 4) are the record.

## 4. The ledger

One tab-separated row per mailed file: sha256, month, sent time (UTC), file
name, the hub message id that carried it, the mail's Message-ID. It lives
outside git, mode `0600`.

## 5. Tests

`csi-spl-orc/src/bash/tests/spl-receipts-mail.tst.sh` (hub and SMTP stubbed,
no real mail): the dry run mails nothing, the same sha posted twice is mailed
once, a second run mails nothing, a mail the relay refuses is not ledgered
and the next run sends it, a missing credential fails before any hub call, the
password reaches curl as one quoted token, the month topic is picked by name and a new month is opened, bytes that
do not match their sha256 are not mailed, and the configuration file's mode
and precedence.

# 058 add-on: Claude account moves (SPL-8389)

Owner HUM-10, t1 811203de, 2026-12-18: msg 2e1298b8 ("make the
approvedAccountMoves in the .claude.json does have all of the following
emails", the private overlay's `claude_trusted_accounts`) and msg 176565ca
("this should be a setting for the whole cluster on all of the boxes").

## 1. What Claude Code reads

Claude Code 2.1.346 and newer shows "This session belongs to another
account" when a session started under one login resumes under another,
unless `~/.claude.json` already approves that move (c-345, msg 739c2401;
2.1.323 and older do not read the key):

- `knownAccounts`: `{<account uuid>: {emailAddress, organizations: {<org uuid>: ...}}}`,
  written by Claude Code at each account's first login on that box, as that
  OS user.
- `approvedAccountMoves`: `{"login:<acct>:<org>>login:<acct>:<org>": true}`,
  one entry per directed move; the dialog's "don't ask again" writes it.

## 2. The action

`cd csi-spl-orc && ./run -a do_spl_claude_account_moves`
(`csi-spl-orc/src/bash/run/spl-claude-account-moves.func.sh`; the per-file
part: `csi-spl-orc/src/bash/scripts/claude-account-moves.sh`).

- Which files: the `~/.claude.json` of box.env `SPOOL_AGENT_USER` (the agent
  fleet) and of the human who runs UI programs: box.env `SPOOL_UI_USER`, else
  the user running the action (SPL-8473). The cron row is in the box user's
  crontab, so on a box whose box.env names no `SPOOL_UI_USER` the UI user
  is the box user, with no WARN line. Run by hand as
  the agent user, that default is the agent user itself: one file. Run as
  root with no `SPOOL_UI_USER`, root is not taken: a WARN line, the agent
  user only. `CLAUDE_MOVES_USERS=<u1>,<u2>` names them by hand.
- Which accounts: those of `knownAccounts` whose `emailAddress` is on the
  trusted list, the same one the resume reads (section 2.7 of
  [auth-replicator.md](auth-replicator.md)): the private overlay's section
  `claude_trusted_accounts` of the user running the action, plus cnf
  `env.box.auth_replicator.trusted_accounts` (empty in git). Whole address,
  any letter case.
- What it writes: the union of `approvedAccountMoves` with every directed
  pair of those accounts' `login:<acct>:<org>` keys (an account with two
  organizations has two keys). An entry already there is kept; one that says
  `false` is set `true`; nothing is removed. Nothing to add = no write.
- How: as the file's own user (`sudo -n -u <user> -H` for another user),
  under Claude Code's own config lock (SPL-8511), then a
  `.claude.json.bak` (0600), then a 0600 temp file in the same directory,
  checked as JSON, `mv`'d over the file, only while the file is still the one
  read (sha256; else read again, 3 tries).
- The lock: Claude Code (proper-lockfile; read in the 2.1.311 binary) saves
  `~/.claude.json` only while it holds the directory `~/.claude.json.lock`
  (made with `mkdir`, its mtime refreshed while held), and re-reads the file
  under it before it writes. The helper takes the same lock with `mkdir`
  before its read for the write, and removes it after the `mv`. A running
  claude that saves meanwhile waits for it, then re-reads the file with the
  new entries in it; a claude holding the lock makes the helper wait (stderr
  `waiting:`), then the helper reads the claude's save. Held longer than
  `CLAUDE_MOVES_LOCK_WAIT` s (default 30): exit 1, nothing written, the lock
  left to its holder (the next 5-minute run tries again). Older than
  `CLAUDE_MOVES_LOCK_STALE` s (default 30; a live claude refreshes it about
  every 5 s): a dead holder's lock, removed with a WARN line. A plan, or a
  write with nothing to add, takes no lock. A writer that takes no lock (an
  older claude) is still caught by the sha256 recheck, except in the instant
  between that recheck and the `mv`.
- The hold (SPL-8528): Claude Code takes a lock older than 10 s as stale,
  and the helper never refreshes its lock's mtime, so its hold is bounded
  instead. It `mv`s only while the lock is younger than
  `CLAUDE_MOVES_LOCK_HOLD` s (default 5, 1..8 accepted) and is still the
  directory it made (device, inode and mtime, read right after its `mkdir`);
  else exit 1, `FATAL ... held over <s> s or no longer ours; nothing
  written`. On exit it removes the lock only while it is still that
  directory: a lock a claude made after taking the helper's as stale is left
  to the claude, with a WARN line. No owner file goes inside the lock
  directory, so a killed helper still leaves a lock that `rmdir` clears.
- Every exit path (an error, TERM, INT, HUP, the end) removes the helper's
  `.claude.json.moves.XXXXXXXX` temp copy (0600, the whole config) and its
  lock (SPL-8528). A SIGKILL, or a signal it does not trap (QUIT), can
  still leave the temp copy.
- Output: counts only, one line per user, `known= trusted= matched= unseen=
  keys= have= add= wrote=`, then `files= trusted= add= dry= rc=`. Never an
  address, uuid or token; the addresses reach the helper on stdin, not argv.
- An account the user has never logged in with on that box is not in
  `knownAccounts`, so it has no uuid there: it is counted (`unseen=`), not
  invented. After its first login on that box as that user, the next run adds
  its pairs.
- Exit: 0 done, 1 a file failed (named), 2 a refusal.
- The report (SPL-8393): `CLAUDE_MOVES_REPORT=1 ./run -a do_spl_claude_account_moves`
  only reads, also with `DRY_RUN=0`, and takes no lock. Per user, one line
  per directed pair of the trusted accounts seen there, `held` or `missing`
  `acct-<8 hex>>acct-<8 hex>` (the label the login sync prints), then
  `pairs= held= missing= other= unseen=`. `other` counts the entries that are
  no such pair. An account with several organizations has one line per pair,
  `held` only when every one of its moves is. An unseen account has no uuid on
  that box, so its pairs have no line: compare the labels of two boxes.

## 3. On every box

Cron row `claude-account-moves` of `csi-spl-orc/cnf/box-crons/box-crons.manifest`,
every 5 minutes at minute 2, 7, ... (2 minutes after the auth replicator's
row), every role, the box user's crontab; installed by `do_install_box_crons`
like every row. Script: `csi-spl-orc/src/bash/scripts/claude-account-moves-cron.sh`,
log `<state dir>/claude-account-moves/cron.log`. The script keeps the
action's `claude-account-moves@<box>:` lines and its `FATAL` lines, each
stamped with the UTC time. A tick whose action fails ends its log with
`claude-account-moves: FATAL do_spl_claude_account_moves exit <n>` (exit
124: `(timed out after <s> s)`, `CLAUDE_MOVES_CRON_TIMEOUT`, default 120),
and the script exits 1; it refuses an agent worktree and a missing `./run`
(exit 2).

The cron runs `DRY_RUN=cnf`: it writes only while cnf
`env.box.claude_account_moves.apply` is `true`. It landed `false` (SPL-8389),
so every box first logged its plan (the counts). It is `true` since SPL-9718,
on the owner's go for all machines (HUM-10, 2026-12-27, msg
31534bf7-d28b-465c-87f7-71fbeb2b3d96). The first tick after a box's checkout
has the new value writes that box's missing pairs; every later tick writes
only when a pair is missing, e.g. after an account's first login there.

To undo the owner's go: set `apply` back to `false`, and the cron writes
nothing more. The entries already written stay (the action never removes
one); a box loses them by hand, by deleting the keys from
`approvedAccountMoves`.

## 4. Tests

`csi-spl-orc/src/bash/tests/spl-claude-account-moves.tst.sh`, on fixture
files with placeholder addresses and ids: the dry run writes nothing; the
write adds every missing pair, keeps the entries already there, sets a false
one true, skips an untrusted account, matches any letter case, leaves the
rest of the file unchanged, 0600, `.bak`; a re-run writes nothing; the unseen
count; no address or id in any output; `DRY_RUN=cnf` both ways; refusals; a
red control (a helper that replaces instead of adding fails). The user path
(box.env, getent and sudo shims): `SPOOL_UI_USER` unset = the running user,
no WARN; as root no default; a set `SPOOL_UI_USER` wins.
The lock (SPL-8511, case 10): a held `<file>.lock` is waited for and the
claude's save made meanwhile is kept with every move (red on the helper
without the lock: the claude's save drops the moves); a lock held past the
wait = exit 1, nothing written, the lock kept; an hour-old lock removed; a
lock-less save between the build and the `mv` caught by the sha256 recheck.
Case 11 (SPL-8528), each red on the helper before it: a build slower than
`CLAUDE_MOVES_LOCK_HOLD` writes nothing and releases the lock; a lock a
claude took over mid-build is neither written under nor removed; a TERM or
a HUP mid-build leaves no `.claude.json.moves.*` copy and no lock (INT is
trapped too; a background job in the test cannot receive it).

`csi-spl-orc/src/bash/tests/claude-account-moves-cron.tst.sh`, the cron
script on a fixture tree with a stub `./run`: `DRY_RUN=cnf`, the system PATH
first, the log filter and time stamp, `CLAUDE_MOVES_CRON_DRY_RUN=1`, a failed
action and a timeout named in the log, the worktree and missing `./run`
refusals.
Case 12 of the first test: the report.

`csi-spl-orc/src/bash/tests/spl-cancelled-login-drill.tst.sh` (SPL-8393), the
drill, made-up logins and a fixture pane only: a pane on a cancelled login is
found, and one real tick of `do_spl_auth_replicator` installs the hub's newer
login of another trusted account and resumes the pane's own session on it.
With the moves approved no dialog shows and no key is sent; without them the
resume answers the dialog in code (auth-replicator.md section 2.7). Red
controls: no tick, the pane stays on the cancelled login; no approval and no
answer, it stays on the dialog.

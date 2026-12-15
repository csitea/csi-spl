# agy login sync: box 1 -> sat each minute, sat -> the third box

Add-on to [spec 060](spec.md), next to the Claude one in
[claude-account-failover.md](claude-account-failover.md) section 4.3. Issue
SPL-7877, epic SPL-2364.

Owner HUM-10, 2026-12-13, in the orchestrator's terminal: "I renewed the
google's agy limit on this box, make sure you have the script which
automatically updates the same auth to the sat box", "because the new deb box
will have a cron which will fetch the agy auth from the sat box to it as
well", and "the whole auth \"portability\" setup for the feature should be
documented". This page is the agy part; the page for every vendor (Claude,
agy, the Auth Replicator) is its own docs lane.

## 1. Which files are an agy login

Measured on agy 1.5.30, 2026-12-13, by name and key only (no value read):

| form | files under the agent user's home | made by |
|---|---|---|
| unified (today's sign-in) | `.gemini/antigravity-cli/antigravity-oauth-token-unified` (the token, `.token.expiry` an ISO time) and the empty marker `.gemini/antigravity-unified-session` | the CLI's unified Google sign-in (its log: `unifiedOAuth: authenticated successfully`) |
| legacy (an older sign-in) | `.gemini/antigravity-cli/antigravity-oauth-token` (the token, `.token.expiry`) and `.config/antigravity/credential-user-scope` | the sign-in before the unified one |

The CLI tries the OS keyring first; on a box without one it falls back to the
files (its log: `Failed to load stored token from keyring, falling back to
file`). The proof, `agy -p` as the agent user on a scratch home:

- the unified token alone -> no login (`Print mode: silent auth failed`, it
  asks for a browser sign-in);
- the unified token and the empty marker -> it answers (`silent auth
  succeeded`);
- the legacy pair alone -> it answers (the third box, agy 1.5.30, 21:16Z).

A box keeps whichever form it signed in with. A new sign-in writes the unified
form and removes the legacy token.

## 2. The cnf

`csi-spl-cnf/csi-spl/all.env.yaml`, `env.box.agent_cred_sync.agy.main`:

| key | value | meaning |
|---|---|---|
| `files` | the unified token | the login; file 1 holds the token |
| `markers` | the unified session marker | empty files the login needs; one missing on the target is made (empty, 600) |
| `legacy` | the legacy pair | used, without markers, when the source has no file 1 (a box still on the older form) |
| `expiry` | `.token.expiry` | newer only: copied when the source token expires later |
| `proof` | `agy` | `agy -p` once on the target after the copy |

## 3. Who pushes, and when

| step | where | what |
|---|---|---|
| box 1 -> sat | box 1, the box user's crontab, row `agy-cred-sync` of `csi-spl-orc/cnf/box-crons/box-crons.manifest`, every minute | `csi-spl-orc/src/bash/scripts/agy-cred-sync-cron.sh` runs `do_spl_agent_cred_sync` with `CRED_VENDOR=agy`, this box -> each tag of box.env `SPOOL_LOGIN_PEERS`, `DRY_RUN=0` |
| sat -> the third box | the third box, its own cron (the owner's plan; that box's, not this repo's row) | `do_spl_agent_cred_sync` with `CRED_VENDOR=agy CRED_SRC_BOX=sat CRED_DST_BOX=<its tag> DRY_RUN=0`, run there (the copy runs from either end, the other one over ssh) |

The row is installed on every box, but it runs only where box.env names
peers. Only the box whose box.env sets `SPOOL_LOGIN_PEERS` names them, so on
every other box a tick runs nothing and logs nothing.
While the box's CPU guard sheds (cnf `env.box.cpu_guard.shed_jobs`,
`csi-spl-doc/doc/md/cron-no-stack.md` section 4) the tick is skipped too;
the next tick after it copies whatever is newer.

The guards are the action's (section 4.3 of the Claude page): newer only;
each file temp + mv as the agent user, mode 600, the old one kept as
`<file>.bak-cred-<UTC>`; then `agy -p` on the target, and when it is not ok
every file is put back and a marker the copy made is removed (exit 1). A file
the target already holds byte for byte is not written again.

Two edge cases:

- sat's agy refreshes its own access token, so its expiry can be later than
  box 1's. The tick then says "the source is not newer" until box 1 refreshes
  again. Both hold the same login.
- A sat that still has the legacy pair keeps it. The unified token and the
  marker are written beside it, and the CLI takes the unified one.

## 4. How to check it

- The last ticks on box 1:
  `tail -n 5 /var/csi/csi-spl/agy-cred-sync/cron.log`. A line is
  `cred-sync[agy main <box 1> -> sat]: up to date (<sha12>)`, or
  `copied <sha12>, expires <UTC>; the agy -p proof is ok`.
- The row is installed: `crontab -l | grep -c 'csi-spl:box-cron:agy-cred-sync'`
  -> 1 on box 1.
- A plan by hand, on box 1:
  `cd csi-spl-orc && CRED_VENDOR=agy CRED_SRC_BOX=<box 1 tag> CRED_DST_BOX=sat ./run -a do_spl_agent_cred_sync`
  (a dry run unless `DRY_RUN=0`).
- sat answers: `ssh satellite 'sudo -n -u <agent user> bash -lc "cd && ~/.local/bin/agy -p \"Reply with the single word ok.\""'`.

The output names sha prefixes and expiries only, never a token.

## 5. Tests

`csi-spl-orc/src/bash/tests/spl-agent-cred-sync.tst.sh`. Cases 1..6 cover the
legacy form. Case 14 covers the unified form: a newer source, older or the
same, the marker alone, a failed proof that removes the new token and the
marker. Case 15 is the cron script, one sync per peer and nothing without
peers. Each has a red control.
`csi-spl-orc/src/bash/tests/install-box-crons.tst.sh` checks that the row
installs.

## 6. The other readers of these names

Since SPL-7886 every "is agy signed in here" reader takes either form
([spec 060](spec.md) FR-065), and since SPL-8035 they read the names from
this same cnf block (`csi-spl-orc/src/bash/features/spawn-agents/lib/agy-login.inc.sh`,
its fallback list when the cnf is not readable). The workspace login copy
(`do_spl_ws_login_copy`) carries a unified login under its own names, the
token and its empty marker.

| version | date | change |
|---|---|---|
| 1.0 | 2026-12-13 | the agy login sync: files, cnf, the every-minute push, how to check (SPL-7877) |
| 1.1 | 2026-12-15 | section 6: the known gap is closed (SPL-7886); the readers take the names from this cnf block and the workspace copy carries the unified form (SPL-8035) |

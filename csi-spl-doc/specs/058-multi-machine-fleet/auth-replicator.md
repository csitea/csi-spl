# 058 add-on: the Auth Replicator

Status: **built both ways (SPL-7854), switched off until an owner or admin
trusts a box.** Epic SPL-2398. Owner HUM-10, t1 4c62d073:

- c5eeae69: "We need an API endpoint which a client on a trusted machine to
  the cluster can call and fetch the auth for Claude code"
- dcd766ae: "each time I update the Claude Code on the TAK box, it should
  also update the value for that endpoint"
- 63d8d654: "It should be called Auth Replicator"
- 2ab64983: "perform the call to the API every 30 minutes, and it will update
  the Claude Code auth on the machine which is running the auth replicator"

- 57d3813f (poll 884e6c2e): Q1 = **B, both ways**: a box whose own `claude`
  renewed the sign-in sends it back; Q2: the third box is the deb box; Q3:
  switch it on in prd after landing.

v1 (c-001, msg 64398de6) was one way; the owner's Q1 made it both ways. The
hub still holds ciphertext only, with no push frame: each box polls. Still
the owner's: dropping the ssh peer path of the home box's login copy.
Section 6 (SPL-8611) is the plan for the other sign-in kinds. The grok
peer cron of that section is built. The factory is not.

## 1. Why the hub

The third box sits behind a home NAT and the home box is NATed too, so no ssh
path joins them ([third-box-tunnel-plan.md](third-box-tunnel-plan.md)), and the
owner rejected a mesh. Every box already reaches the hub outbound and is
known to it by the key it pinned at join. The hub therefore carries the
sign-in, without ever being able to read it.

## 2. How it works

| who | what |
|---|---|
| every trusted box, publishing | `do_spl_auth_replica_publish`, cron row `auth-replica-pub` every 5 min (roles `home`, `login-replica`): when its agent login changed (a renewal, or the owner's own `/login`) or the trusted boxes changed, and the login probes ok, it copies the cnf login files (`env.box.agent_cred_sync.claude.main`) into a 0700 tmpfs directory and runs `spool auth-replica publish`, which seals them with **age to the desk recipients of every other trusted box** and sends only the ciphertext. It skips the login the replicator last wrote here (`fetched.sha`: no ping-pong) and a login the hub holds newer of the same account |
| the hub | keeps the newest sealed copy per workspace and kind (rdb 0386), the trusted boxes, and an audit row per publish (a refused one too), fetch, trust and revoke; decides what a box may store (2.2) under the stored row's lock |
| every trusted box, fetching | `do_spl_auth_replicator`, cron row `auth-replicator` every 5 min (roles `home`, `login-replica`), acting every `env.box.auth_replicator.every_min` minutes (cnf, 30), and at every tick while the login here has expired or expires within `env.box.auth_replicator.expiry_lead_min` minutes (cnf, 20; SPL-8077, 2.5): `spool auth-replica fetch` opens the copy with the box's desk key into a 0700 tmpfs directory; `do_spl_agent_cred_sync` then copies it in with all its guards; when the login is then the fetched one, it records its sha in `fetched.sha` |

Both talk to the hub as the box's fleet desk (box.env `SPOOL_FLEET_ENV` and
`SPOOL_FLEET_TENANT` when it names both, else both from cnf
`env.box.auth_replicator.fleet`, so a box that also runs another workspace's
desks needs no box-wide key, SPL-8078; and the desk id), on a one-shot session signed by the
desk's pinned key: the hub knows the box from its key, never from what a
frame says.

Both act on the Claude login of the fleet agent user that box.env
`SPOOL_AGENT_USER` names, whatever user the cron runs as (the publisher
passes it to the login helper as `LOGIN_AGENT_USER`, the replicator to the
sync as `CRED_AGENT_USER`). A box.env without it is refused: FATAL, exit 2,
no hub call.

Their state (the last run, `fetched.sha`) is in `<var app dir>/auth-replica`
(`spl_run_paths`), the same for the cron and a run by hand; no such dir
known is FATAL, exit 1, never `/tmp` (SPL-8078).

The `auth-replicator` cron row runs
`csi-spl-orc/src/bash/scripts/auth-replicator-cron.sh`, which writes
`<var app dir>/auth-replica/replicator.log` (SPL-8513). The log keeps the
replicator's `auth-replicator: ...` lines, the sync's `cred-sync[...]: ...`
lines (where a REFUSED or FAILED says why) and `FATAL` lines, with
the framework's START, STOP and ERROR lines dropped. Every kept line is
masked first: an e-mail address, an `sk-ant-` token and any run of 32 or
more key characters show as `<redacted>`. The cron exits with the action's
own code (0, 1 failed, 2 refused, 124 timed out), never a flattened 1.
Before SPL-8513 the filter dropped the `cred-sync` lines, so a refusal showed
only as `FATAL ... failed at line 185 with status 2`. The test is case 13
of `csi-spl-orc/src/bash/tests/spl-auth-replica.tst.sh`.

The desk key that opens a copy, `<desk dir>/spool/.hub/desk-x25519.key`, must
be mode 0600: a key its group can read is refused (`keydesk/seal.go:99-100`,
`action/auth_replica.go:304-305`). Both actions run the spool with
`SPOOL_ROOT=<desk dir>/spool` (`spl-auth-replica.func.sh:20-22`; desk dir =
`<state root>/desk/<workspace>/<desk id>`, `spl-cloud-cnf.func.sh:183`), so the
key is in the desk user's state root, not in the box spool root (cnf
`env.box.spool_root`). `do_provision_spool_root` and `do_repair_spool_root`
walk only the box spool root (`provision-spool-root.func.sh:52`, `:83`): they
set a `desk-x25519.key` found there to 0600 with no ACL (SPL-8078), and never
reach the replicator's key. Nothing re-seats it either: the spool makes the
key only when it is missing (`keydesk/seal.go:111`, O_EXCL) and refuses one of
the wrong mode. The fix is by hand, as the desk user that owns the file:
`setfacl -b <key> && chmod 600 <key>` (the two steps of
`provision-spool-root.func.sh:83`). Deleting the key instead makes a new one
at the next enroll: a rotated key, row 13c.

The replica's copy keeps every guard of the ssh copy: newer only (the token
expiry), each file through a temp file and a rename as the agent user, mode
600, the old file kept as `.bak-cred-<UTC>`, then a headless `claude -p`
proof, and the old files put back when the proof fails. Running agents keep
working; it is the same file swap as before. One guard differs (SPL-8387): a
main login of another account label is replaced when BOTH accounts are
trusted, on the owner's standing go (HUM-10 t1 811203de, msg d39c2734 "set it
now to replicate the auth automatically"); see the table in 2.6. The ssh copy
by hand keeps the refusal. The proof runs without the caller's agent-session
environment (`SPOOL_*`, `CLAUDE*`, `ANTHROPIC_*`, `TMUX*`): started from an
agent's session, the spool hooks once answered that agent's inbox in the
proof, which then read `unknown` and rolled a good login back.

### 2.1 The box lane ops (`wire/auth_replica.go`)

Every op is open to any live trusted box, source or replica.

| op | answer | refusals |
|---|---|---|
| `auth_replica_recipients {kind}` | the desk recipients of every other live trusted box (the source included) by box, the boxes with no desk key (`unenrolled`), and the stored copy's recipients, expiry, account label and publisher | `untrusted`, `revoked` |
| `auth_replica_enroll {recipient}` | `{state}`: `enrolled`, or `unchanged`. The box registers its own desk key (the public half), kept on its trust row (rdb 0392) | `untrusted`, `revoked`; `repinned` when the session was not signed by the box's current pinned key; `bad_frame` |
| `auth_replica_put {kind, sealed, recipients, account_label, expires_at[, signed_in_at, base_gen]}` | `{kind, published_at, signin_gen}` | the above; `recipients_changed` when a recipient is no other live trusted box's current desk key; the rule of 2.2 (`no_blob`, `other_account`, `not_newer`, `stale_signin`, `signin_future`); `bad_frame` (not armored age, over 256 KiB, more than 64 recipients) |
| `auth_replica_get {kind}` | `{kind, sealed, account_label, expires_at, published_at, signin_gen, signed_in_at}` | `untrusted` (never trusted, or another workspace's box), `revoked`, `own_copy` (this box published the stored copy), `stale_key` (the pin has no desk key, or the copy is not sealed to its current one: its publisher re-seals at its next tick), `no_blob` |

**Where a box's desk key comes from (SPL-8077).** A join as a dedicated box
sends it with the join. A shared box, one that serves several workspaces,
sends none, so nothing could be sealed to it: every publisher answered "no
other trusted box holds a desk key yet". The replicator therefore runs
`spool auth-replica enroll` before each fetch. The enrolled key is not written
to the pin, because the sign-in relay picks its box by the pin's key, and it
counts only while the pinned key that signed the enrollment is still the box's
pin: a re-pinned box enrolls again. A publisher seals to it at its next check
(`AUTH_REPLICA_RECHECK_S`, 10 min).

### 2.2 What a box may store (both ways)

Checked against the stored copy under its row lock (`store.AuthReplicaGuard`),
so two boxes publishing at once leave the winner, whichever lands first.
A put is a renewal, or a sign-in claim (section 2.8).

| put | stored |
|---|---|
| a renewal from a replica | a stored copy exists (`no_blob`), of the same account label (`other_account`), expiring strictly earlier (`not_newer`); at the same expiry only a re-seal of its own copy |
| a renewal from the source | the first copy; else the same account label (`other_account`) and never an older copy (`not_newer`); re-seals at the same expiry |
| a sign-in claim, any trusted box | any account, any expiry, when it is newer than the stored sign-in (2.8): `stale_signin`, `signin_future` otherwise |

Until SPL-8158 the source switched the account with a plain publish; it now
switches it with a sign-in claim like every other box, so a stale source
cannot put an old account back.

**A copy for some boxes only (SPL-9953).** `spool auth-replica publish` seals
to every other live trusted box. With `--boxes <a,b>` it seals only to those of
them it names: a trusted box that is not named holds no key to the copy, and
its fetch answers `stale_key`. An empty list or an empty name is refused and
nothing is sent; a named box the hub does not trust is left out. A spool binary
older than the flag refuses the call. The owner's GitHub token file uses it (2.9)
with the cnf list `env.box.auth_replicator.github_token` (`source`, `boxes`),
which is kept apart from `trust`: a member's box may be trusted with the Claude
login and must never get that token. Test:
`TestAuthReplicaPublishOnlyListedBoxes` (`internal/action/auth_replica_test.go`).

### 2.3 The owner routes

| route | does |
|---|---|
| `GET /v1/auth-replica` | the trusted boxes (role, by whom, when, revoked, whether the pin holds a desk key), the stored copies (account label, expiry, by which box, how many replicas: never the ciphertext), the newest 50 audit rows |
| `PUT /v1/auth-replica/boxes/{box}` `{"role": "source"\|"replica"}` | trust a live pin of the workspace; one live source per workspace (`409 source_taken`); a revoked trust is renewed |
| `DELETE /v1/auth-replica/boxes/{box}` | revoke: the box's next fetch and publish are refused, and the next seal by any trusted box leaves its key out |

Who: `vendor_logins.manage` (biz owner, admin), never under act-as, never an
operator-made manager no confirmed one has confirmed: the sign-in relay's rule.

### 2.4 What never leaves the boxes in the clear

No table, log line, error, response header or audit row holds a byte of the
sign-in: the hub stores age ciphertext, the routes answer labels and times,
the actions print sha prefixes, labels, box ids and times. Tests:
`internal/hub/auth_replica_test.go` (`TestAuthReplicaNeverLeaks` searches the
hub log, every owner route's body and headers, a refusal and, on Postgres,
every table of the schema), `internal/hub/auth_replica_return_test.go` (the
return path, the rules of 2.2, concurrent publishes),
`csi-spl-orc/src/bash/tests/spl-auth-replica.tst.sh` and
`spl-auth-replica-heal.tst.sh`.

### 2.5 A dead login is fetched at once (SPL-8077)

The source renews its login 20 min before expiry (spec 058 section 9.2) and
that rotates the refresh token: a replica still holding the old copy when
its own `claude` refreshes, about 5 min before expiry, dies on "could not be
refreshed" (spec 058 section 9.1). So the replicator does not wait
`every_min` while the login here has expired (a dead file with `expiresAt`
0 too) or expires within `expiry_lead_min` minutes: every 5-min tick
fetches, and the sync takes the copy as soon as it is newer. A box with no
login file keeps the `every_min` wait.

The owner's test (HUM-10 t1 65548771 msg 717cace5),
`csi-spl-orc/src/bash/tests/spl-auth-replica-heal.tst.sh`: two boxes and a
stub hub with the hub's sealing rules, cron ticks only, no
`AUTH_REPLICA_FORCE`: the replica's login-check probes expired; its
replicator enrolls its desk key; the source's publish seals to it; the
replicator's next tick, inside `every_min`, fetches and the real sync copies
it; login-check probes ok. Red on master before this lane (no enroll, the
30 min wait): 3 FAIL; `HEAL_RED=noenroll|nowait` replays either gap.

The login check does not wait for the two 5-minute rows either (SPL-10026;
2026-12-29: a renewal revoked the old login at once, and a machine fed only
by the hub stayed on it for minutes). On a box with the role `home` or
`login-replica`, `do_spl_agent_login_check` starts one publish tick right
after it renewed the login and pushed it to its ssh peers, and one fetch tick
while its probe says `expired`, at most one a minute, also when the file's
own expiry is hours away. Both are detached, run the cron rows' scripts and
write their logs, and take the replicator's lock, so a row in the same second
does nothing twice. A fetch started this way (`AUTH_REPLICA_DEAD_SHA`) does
not install the hub's copy when it is the same dead login and restarts no
seat unless the login changed. A box the hub calls untrusted or revoked
(`<state>/untrusted`, written by the replicator) starts neither. A box whose
seats are all idle can still see a revoked login up to `LOGIN_PROBE_EVERY`
(300 s) late: its last probe is reused until a pane is stuck. A publish or
fetch that fails is a line in the log; the 5-minute row tries again. Tests:
`spl-agent-login-check.tst.sh` case 30, `spl-auth-replica.tst.sh` case 17.

### 2.6 The login is installed on every run (SPL-8156)

Owner HUM-10, t1 45c362c9 (msg 2f0d2487): "I want the login auth to BE
replicate even if nothing has changed". Each run of the replicator that
fetches (every `every_min`, and every tick while the login is dead, 2.5)
calls the sync with `CRED_ALWAYS=1`:

| the fetched login vs the one here | done |
|---|---|
| the same bytes | written again (temp + mv, 600, `.bak-cred-*`); no `claude -p` proof, the bytes did not change. Each write keeps a `.bak-cred-*` of the newest `LOGIN_BAK_KEEP` (5), so after 5 same-byte runs every kept copy is the current login and the last different one is gone (R7 N1, a known cost: that login was older or the same expiry) |
| the same expiry, other bytes | copied, then the proof |
| here names no expiry (`expiresAt` 0, what claude writes on "could not be refreshed") | copied, then the proof |
| newer | copied, then the proof (as before) |
| older | refused, nothing written (as before) |
| another account label, both accounts trusted | replaced (SPL-8387) only when the hub holds the newer sign-in (SPL-8158, 2.8): the replicator then passes the owner's standing go d39c2734 as `CRED_REPLACE_ACCOUNT` and the trusted list as `CRED_REPLACE_TRUSTED`; newer only still holds (an older source is not copied), then the proof, the roll back on a failed one |
| another account label, either account not trusted | refused, exit 2, nothing written; an unlabelled target is refused too |

The trusted list is one list for the whole fleet (owner msgs 2e1298b8 and
176565ca): the private overlay's section `claude_trusted_accounts`, the same
list the resume answers the account dialog with (2.7), plus cnf
`env.box.auth_replicator.trusted_accounts`, which stays empty in this public
repo. The addresses never reach git, argv or a log: the sync compares the
sha256 of each lowercased address (the f-op `facctmail`). An overlay with no
such section, or one that does not read, trusts nobody. This list is not
Claude Code's own `.claude.json` key `approvedAccountMoves` (2.1.346: directed
account pairs `login:<account uuid>:<org uuid>><same>` -> true, beside
`knownAccounts`), which its "another account" dialog keeps; the replicator
does not write that key.

A caller that asks a person first (SPL-9889) names two more parameters of the
sync. `CRED_REPLACE_ONLY=acct-<8 hex>`, with `CRED_REPLACE_ACCOUNT`: the go
replaces a main login only while it is still that account. The sync checks the
label at its own read, and the helper checks it again on the target box, with
the sha of the token file, directly before each write; anything else (another
sign-in, a renewal in between, no label) is REFUSED, exit 2, and a login signed
in meanwhile stays, also when the proof fails, but for three cases. The check
and the `mv` are two steps, in the write and in the put back: a sign-in in the
short gap between them is not seen. After a failed proof a changed token beside
the source's label counts as the proof's own renewal, so the put back also
undoes a sign-in that has written only its token file by then, and a new sign-in
to the source's own account. The helper writes only what the source had when it
was read: a source that answers nothing, a part or another login writes nothing.
When the answer of a write is lost, the put back knows the copy by its
renewal-blind id; a file it cannot read is a put back that FAILED, never another
login.
`LOGIN_CLAUDE_BIN=<absolute path on the target box>`: the proof runs exactly
that program, whatever the PATH holds; no executable file there is a FATAL,
exit 1, before anything is written. The replicator sets neither. Tests:
`spl-agent-cred-sync.tst.sh` cases 19 and 20.

A proof that answers `limited` (the login signs in, its usage limit is spent)
keeps the copy under `CRED_ALWAYS`; `expired` or `unknown` still puts the old
files back. Every run logs one line, sha prefixes and the expiry only:
`auth-replicator: login <sha12 before> -> <sha12 after> (id <id12 before> -> <id12 after>), expires <UTC>, changed=yes|no`.

**The change rule (SPL-8374).** `changed` compares the login's
renewal-blind id, never the file sha: `agent-login-cred.sh ident` hashes the
login's sorted JSON without `claudeAiOauth.refreshToken` and
`refreshTokenExpiresAt`. A box where only another box renews removes the
renewal token from its copy; the hub copy carries it. Counted by file sha,
the same account with the same access token and expiry read as a new login
on every run, and every claude seat of the box restarted about every 35
minutes (one replica, 2026-12-17/18: waves of 5 to 19 seats). With the id, the two
forms are one login (`changed=no`); a new access token, a new expiry or
another account still is `changed=yes`. When the id cannot be read (jq
missing or failing; `ident` exits 1), `changed` falls back to the file sha
with a WARN line, never to two equal "none"s. Test: `spl-auth-replica.tst.sh`
cases 11h to 11l.

**A box that does not renew strips before it installs (SPL-8436).** Only
one box renews the claude login; the others must never hold its renewal
token. Before SPL-8436 a replica installed the hub copy WITH
`refreshToken` and `refreshTokenExpiresAt`, and only a later box cron
(box-local, not in this repo) removed them, so the token sat on that box
for up to ~30 minutes each run. Now the replicator reads box.env key cnf
`env.box.auth_replicator.login_renew.box_env_key` (`SPOOL_LOGIN_RENEW`):

| box.env | done |
|---|---|
| `SPOOL_LOGIN_RENEW=0` | the fetched copy loses both keys in its 0700 temp directory, BEFORE the sync; the installed file never carries them; log line `SPOOL_LOGIN_RENEW=0 (another box renews the login): the renewal token stripped before the install` |
| `=1` | unchanged: the hub copy is installed as it is |
| no key | cnf `login_renew.default` (1): unchanged |
| any other value, or a strip that fails (jq) | FATAL, exit 1, nothing installed, the temp directory removed |

The id of the change rule above is blind to both keys, so a stripped
install over a stripped login is `changed=no`, and `fetched.sha` is the
stripped file's sha, which the publish skips. That skip covers only the file
the replicator wrote: a box that strips its own login published the stripped
file until SPL-10460 (below). Set the key on every replica, never on the box
that renews. Test: `spl-auth-replica.tst.sh` cases 11m to 11p.

**A login that can renew itself stays (SPL-10460).** On 2027-01-02 a box
dropped its own renewal token and published that file; the box that renews
fetched it as a login "of the same expiry", lost its token too, and nobody
was told. An empty `refreshToken` counts as none. Now:

- **Publish:** a claude login with no renewal token is never published, on any
  box, whatever its box.env says: one log line, exit 0. When it cannot be told
  (jq missing or failing): nothing published, exit 1.
- **Write:** on a box that renews (`SPOOL_LOGIN_RENEW` not 0), `fput` does not
  replace a claude login that has a renewal token with the same login (same
  `ident`) without one. The file stays, the sync logs `kept the target's login`
  and exits 0, with no proof. A jq that cannot read the input = nothing
  written, exit 1. A later expiry or another account is written as before, also
  with no token: the alarm below then tells it.
- **Alarm:** at every tick, also one that skips, the replicator of a box that
  renews looks for the token. None = one blocker to the dispatch holder and one
  to the orchestrator, with the time the login ends, and again only for another
  login or end time (`<state>/no-renewal.holder`, `no-renewal.orchestrator`).
  A send that failed is tried by the next tick.

Tests: `spl-auth-replica.tst.sh` cases 11i and 19, `spl-agent-cred-sync.tst.sh`
case 21.

**The strip is on every write (SPL-9559).** The replicator was only one of
the ways a login reaches a box. The login check's push and
`do_spl_agent_cred_sync` wrote the whole file, so the token was back on a
non-renewing box until the replicator's next run. Now the box that is written
decides, in `agent-login-cred.sh`, whoever writes:

- `put` and `fput` of a claude login read `SPOOL_LOGIN_RENEW` from that box's
  own box.env (the script runs there as text over ssh, so it reads neither the
  cnf nor a checkout). `0` = both keys are dropped in the temp file, before the
  `mv`. No key or `1` = written as it came. Any other value, a box.env that
  exists and cannot be read, or a failed strip = nothing written, exit 1.
- `put` still refuses an input with no renewal token: that check runs before
  the strip.
- The sha the write answers is then not the source's. The callers
  (`do_spl_agent_login_check`, `do_spl_agent_cred_sync`,
  `do_spl_agent_login2_sync`, `do_spl_ws_login_copy`) then compare the
  renewal-blind id of the two boxes; the login check and the login2 sync do so
  too for two files with the same expiry, so one login in its two forms is "in
  sync", with no "credentials differ" warning.
- Not stripped: `renew` (the refresher's own write), and a customer
  workspace's own login on its claimed box: no other box renews that one.

Tests: `spl-agent-login-check.tst.sh` case 29, `spl-agent-cred-sync.tst.sh`
case 18, `spl-agent-login2-sync.tst.sh` L5, `ws-login-copy.tst.sh` case 19.

Without `CRED_ALWAYS` (an ssh sync by hand, the agy cron) the sync's own
guards are unchanged.

### 2.7 The seats resume after an install (SPL-8156)

Owner HUM-10, t1 45c362c9: the replicator "does restart all of the running
claude agents with their own old state so that they can continue" (msg
ca68fe31), and "There must be always one pure claude instance spawned after
the renewal to check that the agents are unstuck, if they are stuck to
restart them and exit" (msg 3daa84d5). After a real run (`DRY_RUN=0`, the
sync exit 0):

- `changed=yes` (the login's id changed: a renewal reached this box): the
  replicator starts ONE plain `claude -p --dangerously-skip-permissions` as
  the agent user, in its checkout, under a flock (`<state>/checker.lock`;
  held = skipped, the resume stays pending, below). Its prompt is fixed: run
  `AUTH_REPLICA_CHANGED=1 DRY_RUN=0 ./run -a do_spl_auth_replica_resume`,
  answer that action's last line and `RESUME-DONE <rc>`, stop. The
  replicator sends that line as one spool note to the dispatch lease holder
  (task `dispatch-auth-replica-resume`, `_ar_note`), from its own cron
  process as login-check does: the checker's window has no agent id, and
  `spool-send.sh` refuses a send from there with exit 10 (SPL-9904). That claude is also the proof the new login works. When it does not
  start, fails, times out (`AUTH_REPLICA_CHECKER_TIMEOUT`, 900 s) or never
  answers `RESUME-DONE`, the replicator logs a WARN and runs the same action
  itself: no model is needed for the restart, so a spent limit still heals.
  It runs in its own window `login-checker@<tag>` of the box's tmux server,
  where the admins see it, type into it and stop it (C-c: the shell action
  runs instead), closed when it ends: `spl_claude_window`, the one helper it
  shares with the post-renewal probe ([post-renewal-probe.md](post-renewal-probe.md)).
  No tmux session, or no window opened: no claude is started, never a detached
  one, and the shell action runs (SPL-9721; owner HUM-10, t1 `f11c6364`, msg
  `18a45213`: "I do not want any of the work of the agents to be hidden").
  `RESUME-DONE 0` (it ran, also when no seat needed it) and `1` (it ran, a
  seat failed) are done; `75` and `76` are not, see the next points; any other number
  counts as no answer.
- **A resume is done only when it ran to its end** (SPL-8361), exit 0 or 1.
  Exit 75 of the action means: stopped before the first seat, nothing
  restarted. The replicator writes `<state>/resume.pending` (the epoch of
  the try) BEFORE the first try after a renewal, so a tick the cron kills
  during that try leaves it too. Only an end with 0 or 1 removes it. On 75,
  or any other exit of the shell action, it stays, and each later tick
  of the same cron, also one that skips, is refused or fails its fetch, runs
  the shell action with `AUTH_REPLICA_CHANGED=1` until one ends with 0 or 1.
  A retry passes the epoch as `AUTH_REPLICA_SINCE`: a seat restored or
  started since then already has the new login and is left alone. So a retry
  that the cron's 240 s limit cuts off goes on at the next tick where it
  stopped, and restarts no seat twice. A newer renewal moves the epoch, so
  every seat restarts for it. A dry run prints the pending resume as a plan.
- **A seat whose own check runs is not stopped** (SPL-8862). A stop kills the
  check with the seat: on 2026-12-31 a renewal cut two running self-checks.
  A check is what the lane rotation and the watchdog call one: a live ticket or
  slot in the box's gate slot dir that names the seat (pid and start time, so a
  reused pid is none; a land worker's counts), or a process under its claude
  that matches `spl_wd_gate_re` (pre-push gate, push, module suite,
  `do_spl_review_ready`). The action resumes the other seats, prints
  `gated=<n>` and, after a renewal, ends with 76, also when another seat
  failed: `resume.pending` stays, and each next tick looks again until the
  seat is resumed. This holds too when the old login has really expired: the
  check needs no login. What ends the wait is the check's end, or its age: from
  cnf `env.prepush.rotate_defer_max_s` (14400 s, a slot wait plus a full run)
  on it counts as hung, and a hung check must not keep a seat on a dead login.
  `do_spl_agent_login_check` does not look for a check yet: it can still stop a
  stuck seat. Test: case 20 (red control `RESUME_RED=nogate`), and 12j of
  `spl-auth-replica.tst.sh`.
- **A seat stopped by a try that was cut off is brought back** (SPL-8361
  N3). The action marks a seat (`stopped.<id>` in login-check's state
  directory) right before its stop and removes the mark once the restore
  has started it. A try cut off between the two (the checker claude at its
  900 s limit: its window closes, the action with it;
  or the tick killed) leaves that seat with no claude and no pane, so no
  list of running seats holds it any more. Every later run of the action
  first restores each marked seat that is not running, without a stop,
  whatever `AUTH_REPLICA_CHANGED` says; a marked seat that runs again loses
  its mark. Test: `spl-auth-replica-resume.tst.sh` case 15 (red control
  `RESUME_RED=nostopped`).
- **A stopped seat that did not start is tried again at the next tick**
  (SPL-9904). `RESUME-DONE 1` ends the renewal's resume, but a seat whose
  restore failed keeps its `stopped.<id>` mark, now with its count of tries.
  While such a mark stands, every tick that ran no resume of its own runs
  the shell action with `AUTH_REPLICA_CHANGED=0` (`_ar_left`), also a tick
  inside `every_min`. After `AUTH_REPLICA_RESUME_TRIES` (3) tries, or when
  the seat cannot be restored at all, it is started no more: one note to the
  dispatch lease holder names it, and the mark goes when that note is sent
  (a note that fails is sent by the next tick). A seat that runs again (the
  watchdog, a rotation) loses its mark with no note. A held seat
  (`<id>/lifetime/heldout`) is not started while the hold stands.
  Test: case 19, and case 16 of `spl-auth-replica.tst.sh`.
- **The seat's own notice strip is no start coming up** (SPL-9904). The
  restore skips a seat while a young launcher runs in its window. A poke
  redraws the notice strip, so a strip can be seconds old: the re-check now
  passes over a pane whose `@spool_notices` is that id (`_ai_is_strip`). A
  strip of another id, or a mark that cannot be read, still counts as a
  start, so no seat is started twice. Test:
  `test-agent-identity-restore-once.sh` cases 10 and 11.
- `changed=no` (the same login, with or without its renewal token, or
  nothing taken): the shell action alone,
  with `AUTH_REPLICA_CHANGED=0`. It restarts only seats stuck on the login
  or the usage-limit screen, so an unchanged login with healthy seats
  restarts nothing.

`do_spl_auth_replica_resume` (csi-spl-orc) is built from
`do_spl_agent_login_check`'s parts, not a new restart path:

- which seats: `changed=1` = every running claude agent of the identity map
  on the box; `changed=0` = the stuck ones, by login-check's two signals
  (the pane footer shows the login or limit banner AND the transcript's last
  answer is an API error: the words alone on a pane are not stuck);
- each seat, one at a time: left alone while it cools down (restored by
  this action or by login-check, or its claude started, under cnf
  `env.box.login_check.cooldown_min` ago: no restart storm); never stopped
  when the restore could not bring it back (session, worktree, adapter,
  transcript); a stuck seat re-read right before its stop; then its pane
  and its own claude pid stopped, and `do_spl_agent_identity_restore`
  resumes ITS OWN session (`--resume <sid>`, its worktree, its tmux window,
  the launcher's flags, as the agent user); its restore note names the cause
  the caller passes (`IDENTITY_RESTORE_CAUSE`: a login renewal here, the login
  check for a stuck seat), and a neutral sentence when none is known (SPL-8862);
- one at a time per box: it holds login-check's `tick.lock`. Held: it waits
  up to cnf `env.box.auth_replicator.resume_lock_wait_s` (60 s;
  `AUTH_REPLICA_RESUME_LOCK_WAIT` overrides it). Still held = exit 75, with
  the pid and action that have the lock open when this user can read them. A
  lock file, state directory, library or cnf value that cannot be used is
  exit 75 too, and so is a bad parameter.
- **the box user's tmux** (SPL-9302): the action runs as the agent user,
  whose own default socket has no server. It takes `SPOOL_TMUX_SOCKET` from
  the environment, else from the box config (a leading `~/` is expanded),
  else the box user's `/tmp/tmux-<uid>/default`, as the restore does, also
  when the replicator's cron starts it. No server on that socket, or 0 panes: exit 75
  with the socket named, never `seats=0` as done, so a pending resume is
  tried again. A server with panes and no claude seat is still done. One
  exception: a seat marked `stopped.<id>` that was the only pane is restored
  first, which starts the server; that run did its work and is no 75.
- each resumed seat must reach its input box (start-check.inc.sh over the
  pane the restore names, `AUTH_REPLICA_READY_WAIT`, 60 s). Claude's
  "This session belongs to another account" dialog (a seat started as one
  account, logged in as another) is answered in code with "Continue, and
  don't ask again for A → B" ONLY when both accounts are on the trusted list
  below. The dialog is live only with its own footer ("enter to confirm ·
  esc to exit") as the last text on the screen, so a ready seat whose history
  quotes it, even whole, gets no keys. The rows are read from the screen, the
  cursor is moved, read again on the wanted row, and only then Enter is sent.
  Any other known dialog is never answered, and neither is no input box: the
  seat counts as failed and is named (exit 1).
- **the second screen** (SPL-9302). After that answer Claude can ask
  "Continue this session as B?", with the rows "Continue" and "Go Back" and
  the cursor on "Go Back" (captured on a box 2026-12-23, 2 panes). It is
  answered with "Continue" under the same rule: B from the title and A from
  its text ("sessions started as A while you're logged in as B"), both on
  the trusted list, the cursor read again before Enter. It is live only with
  its own footer ("enter to confirm · esc to cancel") as the last text. An
  account that cannot be read, a text that contradicts the title, an unknown
  row or footer: no keys, reported. A seat still on either screen afterwards
  counts as failed.
- **one block, one screen**. The accounts, the rows, the cursor and the
  footer of either screen count only when they stand in one block: the title,
  its text, the option rows with no other line between them (the second
  screen: exactly one "Continue" and one "Go Back"), the footer, then nothing.
  The accounts of the second screen come from the last sentence of that text,
  and only when it names them once. So a trusted screen quoted in the pane
  above another live one never lends it its accounts: no keys, reported. An
  unreadable screen is read a few times more before it is reported, because it
  can be half drawn. A seat gets at most 3 answers in all.
- a parked seat that was answered is ready when its input box is drawn and no
  dialog stands below it: an old "Please run /login" or "usage limit reached"
  line in the redrawn history above the box does not fail it, a "Not logged
  in" footer below the box does. A seat this run resumed is still read over
  its whole screen.

**The trusted accounts** (owner, t1 45c362c9 msg 62147140: "the replicator
answers only switches inside it and reports any other account"; msg a3bbcfae:
"Private overlay, never in git"). The list is the section
`claude_trusted_accounts` of each box's private overlay
(`~/.gcp/.csi/csi-spl-private.yaml` of every user that runs the resume: the
cron's and the agent user), one `  - <address>` line per account, compared
whole, in any letter case. The cnf key
`env.box.auth_replicator.trusted_accounts` in `all.env.yaml` is read too and
stays empty, because the repo is public. To set the section: on the overlay's
master box `OVERLAY_SECTION_FILE=<file> DRY_RUN=0 ./run -a
do_spl_private_overlay_merge`, then `do_spl_private_overlay_pull` on the other
boxes (`csi-spl-doc/doc/md/private-overlay.md`).

The section is one part of the box's overlay file, never an overlay of its
own (SPL-8361 N1). A file that holds ONLY `claude_trusted_accounts` has no
`workspaces:` map, so the cnf's hidden workspace placeholders cannot be
resolved: `do_spl_cloud_cnf`, and every action that reads the cnf through
it, stops with `FATAL ... names placeholder(s) the private overlay does not
map` and `FATAL cannot resolve the hidden workspaces of the <env> cnf`.
Never write the section to a new file or copy it over
`csi-spl-private.yaml`; merge it with the action above, which keeps the
other sections. Checked 2026-12-22: `spl_cnf_private_resolve` over the dev
cnf with an overlay of only this section -> exit 1 and those two lines.

An account outside the list (started as or logged in as), an empty or
unreadable list, a wrapped or unknown option row: no Enter is sent, the seat
counts as failed, and one spool `blocker` (task
`dispatch-auth-replica-resume`) tells the dispatch lease holder the box, the
agent and which of these it was. No log line or message carries an address.

**A seat parked on the dialog that this run did not resume** (SPL-8461: a
hand restart, a login-check restore, a seat left alone by its cool-down) is
picked up on every run of the action, `changed=0` included, and on **every tick**
of `do_spl_auth_replicator`, however the tick ends (SPL-8508): a skip inside
`every_min`, a refused fetch (`own_copy`, the steady state of the publishing
box, where the owner's own `/login` changes the account; `no_blob`,
`untrusted`, `revoked`, `stale_key`), a failed fetch or sync, an early refusal,
a dry run, a tick the login check started for a dead login. `_ar_run` does it
after `_ar_tick` and `_ar_retry`:

- a resume that ran to its end in this tick (exit 0 or 1, by the shell or the
  checker claude) has looked already: no second look;
- else `_ar_parked` runs the action with `AUTH_REPLICA_PARKED_ONLY=1`: this step
  alone, under the same login-check lock. It stops and restores no seat and
  starts no checker claude. After a resume that did not run (75) it does not
  wait for the lock again; the next tick looks;
- the tick's exit code stays its own. A look that fails is one WARN line; a
  parked seat is the action's last line; no pane to read is one line; no seat
  parked is no line. With `DRY_RUN=1` it only plans, and a `DRY_RUN` that is
  neither 0 nor 1 skips it.

Two ticks have no look: one that finds the replicator's own lock busy
(`_arn_locked`: the tick that holds it has its own), and one the cron's 240 s
limit cuts off first. Test: case 18 of `spl-auth-replica.tst.sh`.

Each running claude seat of the identity map
whose screen shows either screen live (the same footer rule) gets the same rule:
both accounts trusted = the same keys, nothing stopped or restored, and the
seat must then reach its input box like a resumed one; anything
else = no keys, the seat counts as failed, and the blocker is sent once per
seat and claude pid (the mark `<login-check state>/parked.<id>.<pid>`),
not at every run; the mark goes when the dialog is gone. An Enter after which
the dialog stays on the screen is failed and reported too. A dry run plans it.
The summary line counts these seats as `parked=<n>`. The enforcing code:
`_arr_parked` in `csi-spl-orc/src/bash/run/spl-auth-replica-resume.func.sh`.

Tests: `csi-spl-orc/src/bash/tests/spl-auth-replica-resume.tst.sh` (the
seat list, healthy = nothing, stuck = only it, the lock held past the wait,
freed within it or not openable, the cool-down, a retry killed midway, a
dry run, a seat that could not resume, the account dialog of two trusted
accounts answered, of any other account reported with no keys, quoted in a
ready seat left alone, another dialog failed, a parked seat this run did
not resume answered or reported once (case 14), the box user's tmux socket
and no server or 0 panes on it (case 16), the second screen (case 17);
`RESUME_RED=all|nolock|nosince|noanswer|loose|notrust|noparked|nosocket|noscreen2` replays the gaps red) and case 11 of `spl-auth-replica.tst.sh` (the table of 2.6
and both resume paths) and case 12 (a resume that did not run is retried by
the next tick, a real `RESUME-DONE 0` is not); `AR_RED=noalways` replays the
sync without `CRED_ALWAYS`: 4 FAIL.

### 2.8 The newest login wins (SPL-8158)

Owner HUM-10, t1 45c362c9: "no no no this requires me to be errorless in my
actions with the renewal of the login - and this is not the case"
(928986ac); "all of the edge cases - and not only the happy scenarios must
be taken into consideration" (f444589e); form e35ddebb, answer 6e8417bd:
"S — Only the newest-login-wins part". So one sign-in by the owner on ANY
trusted box, with ANY account (another one after a spent weekly limit, say),
spreads to every trusted box, and nothing older ever replaces it.

**Two kinds of change.** A login here changes in two ways, and only one of
them may switch the account:

| change | how the publisher tells it | what it sends |
|---|---|---|
| a **sign-in**: a human ran `/login` | the new login's account label differs from the login before it, or there was no login before it | a sign-in claim: `--signed-in-at` (when the publisher saw it) and `--base-gen` (the hub's generation this box last read) |
| a **renewal**: claude's own 8 h refresh | the same account label as the login before it | a plain publish, the rules of 2.2: the same account, a later expiry |

Each box records its login in `<state>/login.state` (`<sha12> <label> <gen>
<at> <kind>`, kind `none`, `renewal`, `signin`, `published`, `stale`,
`fetched` or `unknown`) and the hub generation it last read in
`<state>/hub.gen`. A renewal inherits the generation and time of the login
it renews. A box with no `login.state` yet (one upgraded to this code)
records its login as `unknown`, and its renewals stay `unknown`. The upgrade
itself makes no stale copy win, in either direction:

- **push:** an `unknown` login is never sent as a claim;
- **pull** (R7 W1): the replicator's first compare records the hub's
  generation as the box's baseline and does not switch; it switches the
  login only to a sign-in the hub stores later (a higher generation). The
  first compare is also one where the hub holds this box's own account
  (R7 r2 W1, `_arn_baseline`): the replicator's fetch answer or the
  publisher's hub read (every `AUTH_REPLICA_RECHECK_S`, 600 s) records the
  baseline then, so a box upgraded while it holds the hub's account switches
  on the next sign-in of another account. So a
  login made on a replica before this code (one the old hub refused as
  `other_account`) is not thrown away by the deploy, and the next real
  sign-in anywhere still reaches the box.

**One tick at a time** (R7 W2). The publisher and the replicator are two
5-min crons; each tick runs under one lock, `<state>/tick.lock`
(`_arn_locked`, a holder process, so the `claude -p` child of the proof
cannot keep it). A publish tick therefore never classifies the copy the
replicator is writing, before its `fetched.sha`, as a sign-in. A tick that
finds the lock held past `AUTH_REPLICA_LOCK_WAIT_S` (120 s, under the
cron's 240 s timeout) skips, rc 0; the next tick runs. A dry run takes no
lock.

**The order is a generation, not an expiry.** The hub keeps, with the
stored copy (rdb 0402), `signin_gen` (1 for the first copy, +1 at each
accepted sign-in; a renewal keeps it) and `signed_in_at`. A claim is
stored when either holds:

1. its base generation is the stored one: nobody signed in since this box
   last read the hub, so this sign-in is the newest one. No clock is
   compared, so clock skew does not matter here;
2. else (the box could not read the hub since, e.g. it was offline for days
   and the owner signed in on it meanwhile): its time is later than the
   stored sign-in by more than 10 min (`store.AuthReplicaSkew`); a time
   ahead of the hub's clock by more than that is `signin_future`.

Anything else is `stale_signin`. A stored claim takes the next generation
and `signed_in_at` = its time, never later than the hub's clock.

**The edge cases**, each with its test:

| case | outcome | test |
|---|---|---|
| the owner signs in with another account on a replica (not the source) | stored as the next generation; every other box takes it | `TestAuthReplicaSignInSpreads`; orc case 2 |
| a stale box (offline, or still on the old account) renews the old account | `other_account`: a renewal never switches; the publisher does not even send it | `TestAuthReplicaStaleNeverWins`; orc case 3 |
| a stale box claims a sign-in based on an old generation, no later in time | `stale_signin`; its login is marked `stale` and the replicator replaces it | `TestAuthReplicaStaleNeverWins`; orc case 5 |
| a box whose clock runs ahead claims on an old generation | `signin_future`, also marked `stale` | guard test, `TestAuthReplicaStaleNeverWins` |
| a box whose clock runs ahead claims on the stored generation | stored; its time is clamped to the hub's clock | guard test |
| the owner signed in on a box while it could not reach the hub | stored when that sign-in is more than 10 min later than the stored one | `TestAuthReplicaOfflineSignIn` |
| two sign-ins at once, on two boxes, on the same generation | the first to take the row lock wins; the other is `stale_signin` and its box takes the winner, so every box ends on one login | `TestAuthReplicaConcurrentSignIns`, `TestAuthReplicaFirstSignInRace` (Postgres too) |
| a sign-in whose token expires at, or before, the stored expiry | stored: expiry does not order sign-ins | `TestAuthReplicaSignInEqualExpiry` |
| a renewal at the stored expiry from another box | `not_newer`, as before | `TestAuthReplicaSignInEqualExpiry` |
| the automatic 8 h renewals | unchanged: a renewal of the stored account with a later expiry, from any box | `TestAuthReplicaSignInSpreads`, `TestAuthReplicaReturnPath` |
| the owner signs in on a box whose newer login has not been published yet, and the hub holds another account | the replicator never overwrites it: it switches a login only when `login.state` names it a known older one (`renewal`, `fetched` or `published` of a lower generation, or `stale`) | orc case 7 |
| the fetched login fails its `claude -p` proof | the old files are put back (cred-sync guard 4) | orc case 8 |
| a box upgraded to this code holds a newer login of another account than the hub's | kept: never switched to the hub's copy stored before the first compare, nor at its renewals; a sign-in the hub stores later switches it | orc case 10 (red control `NEWEST_RED=nounknown`) |
| a box upgraded to this code holds the same account as the hub | its first compare records the hub's generation as the baseline; the next sign-in of another account switches it | orc cases 12, 12b |
| a publish tick runs while the replicator writes the fetched copy | it waits for the tick lock (skips past 120 s), so the copy is never claimed as a sign-in; a replicator tick waits the same way, and the lock is free when the tick ends, also while its `claude -p` child still runs | orc cases 11, 11b (red control `NEWEST_RED=nolock`), 11c (`NEWEST_RED=fdlock`) |

**The replica side.** The replicator passes the owner's standing go
(`CRED_REPLACE_ACCOUNT`) and the trusted list (`CRED_REPLACE_TRUSTED`) to
`do_spl_agent_cred_sync` only in that case, so an account switch needs all
three: the hub holds the newer sign-in (this section), BOTH accounts are on
the trusted list, and the fetched token is not older than the one here (the
SPL-8387 rule of 2.6; orc cases 6, 6b, 6c). In every other case the sync
gets no go and its account guard refuses the other account. The copy keeps
the old files as `.bak-cred-<UTC>`, runs the `claude -p` proof and rolls
back on a failure. A box with no `login.state` yet (its first tick after
the deploy) is not switched even when both accounts are trusted; the next
sign-in on any box switches it (ruled by the orchestrator, c-001 msg
ce3398c6: a switch on the first tick could replace a newer sign-in with an
older copy; orc case 4h). Inside `every_min` a tick
still fetches when the hub holds a newer sign-in of another account
(`_arn_hub_newer`, one `recipients` read), so a sign-in reaches every box
within one 5-min tick of its publish, and the publisher sends it within one
tick of the `/login`.

**One limit.** A same-account `/login` over a login of the same account is
a renewal by this rule: it spreads by its later expiry, as before. The one
place that matters: the owner signs in again with account A on a box that
still holds A while the hub holds B. The replicator replaces that box's A
with B at its next tick, and a `/login` with A after that is a sign-in.

The code: `internal/store/auth_replica.go` (`AuthReplicaGuard`),
`internal/hub/auth_replica.go`, `spool auth-replica publish --signed-in-at
--base-gen`, `csi-spl-orc/lib/bash/funcs/spl-auth-replica-newest.func.sh`;
tests `internal/store/auth_replica_guard_test.go`,
`internal/hub/auth_replica_newest_test.go`,
`csi-spl-orc/src/bash/tests/spl-auth-replica-newest.tst.sh`.

### 2.9 The GitHub token file on the owner's own machines (SPL-9953)

Owner HUM-10, t1 b8b8a8f6: "we should add the auth replicator a func to sync
those too". `do_spl_auth_replica_github` (csi-spl-orc) keeps
`$HOME/.github/.csi/crs` the same on the machines that cnf
`env.box.auth_replicator.github_token` names. `auth-replicator-cron.sh` runs it
after the Claude part, under its own 45 s; its exit code is never the cron's.
It has its own lock (`<state>/github.lock`) and is a dry run unless `DRY_RUN=0`.

| who | what |
|---|---|
| a machine not on the list, trusted or not; an empty or unreadable list; a placeholder the private overlay does not map | nothing, no hub call |
| the source | asks GitHub about its box user's token, installs it for its agent user, and publishes kind `github` with `--boxes <the list>` when the token or the listed boxes' keys changed. It looks at the file at every 5 min tick and asks GitHub and the hub again only when the token changed or `every_min` passed. It never writes the box user's file |
| a listed box | every `every_min`: takes the copy only when the source published it (`published_by`), asks GitHub about it, installs it for its box user and its agent user. It never publishes |

**GitHub decides.** `gh api -i user`, the token in the environment of that one
call: 200 with an account id = accepted; 401 = refused, never sent or
installed; anything else = could not ask, nothing changes, the next tick tries
again. An old token is replaced only by one of the same account. When GitHub
refuses the old one, the account it last accepted there
(`<state>/github.account.<user>`) is compared; no record = nothing changes and
the log says so. A user with no file gets one.

**The write** runs as the file's user: a temp file in the same folder, then
`mv`; folder 700, file 600; the `ALL_CSI_GITHUB_TOKEN` and `GITHUB_TOKEN` lines
change, the others stay; the old file is kept once as `crs.replaced`
(`crs.prev` belongs to `do_gh_box_token_put`). A file that changed since it was
read, or a symlink, is left alone. On its way the token is only in a 0700
directory on tmpfs, removed on every path; no tmpfs = refused.

Not built: setting gh's stored login when GitHub refuses it, and the one note
when no machine has a token GitHub accepts. Until then such a state shows only
in `replicator.log`. A new GitHub account is not followed: the hub answers
`other_account`. The source needs a spool binary that knows `--boxes`.
Test: `csi-spl-orc/src/bash/tests/spl-auth-replica-github.tst.sh`.

## 3. Switching it on (the owner's go)

Nothing replicates until a box is trusted. The provisioning script is
`do_spl_auth_replica_trust` (csi-spl-orc), the shell twin of the owner
routes of 2.3: the operator path through the Cloud SQL proxy as the env's
project service account (like `do_spl_tenant_member_remove`), one
transaction, every value a psql variable, `DRY_RUN=1` by default. The desks
it trusts are cnf `env.box.auth_replicator.trust` (`source`, `replicas`),
set per env (prd: the owner's three boxes, poll 884e6c2e, and a member's PC, 3.1); each must be a
live pin of the workspace, and another live source is refused. `TRUST_BY`
is the owner's or an admin's `HUM-<n>`, the audit actor.

A box id that may not stand in this public repo is written there as a
placeholder, `box-hidden-NN` (prd: the source and two replicas). The action
maps it through the private overlay of SPL-1874
(`csi-spl-doc/doc/md/private-overlay.md`), section `boxes:`, one
`  box-hidden-NN: <desk id>` line per placeholder. An unmapped placeholder,
a duplicate or malformed line, or no overlay is a FATAL before any call;
the plan and every FATAL name the placeholder, never the desk.

With the owner's go:

0. on the box that runs step 1, the overlay holds the `boxes:` lines, each
   desk checked against the workspace's live pins (`AUTH_REPLICA_OP=list`
   and the pin list, read only); no other section changes;
1. `ENV=prd AUTH_REPLICA_OP=trust TRUST_BY=HUM-<n> ./run -a do_spl_auth_replica_trust`
   prints the plan; again with `DRY_RUN=0` it trusts the cnf desks (a
   second run changes nothing). `AUTH_REPLICA_OP=list` shows the trusts and
   the stored copy, never its ciphertext; `AUTH_REPLICA_OP=revoke
   AUTH_REPLICA_BOX=<desk>` revokes one;
2. the one per-box step: box.env names `SPOOL_AGENT_USER` (the fleet agent
   user) and `BOX_CRONS_ROLES` (`home` on the source; `login-replica` is
   derived from the cnf trust, spec.md section 11.2); then `do_install_box_crons` there: both rows run on each.
   `BOX_PROV_ROLES_ADD=<role> ./run -a do_spl_box_login_provision` writes both
   keys; `BOX_CRONS_ONLY=<row>` installs one row without the role.

The first source tick after step 1 publishes; each replica takes it within
`every_min`, and a renewal on any box reaches the others the same way.
The ssh copy of the home box's login (`SPOOL_LOGIN_PEERS`) stays until the
owner drops it.

### 3.1 A member's PC the owner trusts (SPL-9889)

The same two cron rows on one more box, no new program. `box-hidden-03` is
that box in the prd trust list. It is in the workspace through `spool join`
(`~/.spool`), so it has a pinned key but no desk directory, no box.env and no
checkout; the steps make those three. Steps 1 to 6 run in ONE shell on the
PC, as its agent user (cnf `env.steps.060-gcp-vm-satellite.box_agent_user`,
with sudo); steps 7, 9, 11 and 12 also work in a new shell of that user, and
step 10 follows step 9 in its shell. Step 8 runs on the box that runs the
trust. None of this was run on such a PC yet.

1. What the PC has: `t1`, one box id, one `box-<id>.key`. Stop if the key ends
   in `.key.enc` (sealed), or `/var/spool-hub/box.env` or `/opt/csi/csi-spl`
   exists.
   ```bash
   J=<OS user that ran the join>; H="$(getent passwd "$J" | cut -d: -f6)"; BOX="$(sudo bash -c '. "$1"; echo "$SPOOL_BOX_ID"' _ "$H/.spool/env")"; sudo grep SPOOL_TENANT= "$H/.spool/env"; echo "box $BOX"; sudo ls "$H/.spool/keys"; ls -d /var/spool-hub/box.env /opt/csi/csi-spl
   ```
2. The programs, on the PATH a cron job has. Every line must be a path; `yq`
   is the mikefarah v4 one; `go` at least the version of the api `go.mod`
   (a Go under the member's `~/.local/go`: `sudo cp -a "$H/.local/go" /usr/local/go`).
   ```bash
   for p in git jq yq python3 flock crontab tmux; do PATH=/usr/local/bin:/usr/bin:/bin command -v $p || echo "MISSING $p"; done; ls /usr/local/go/bin/go ~/.local/bin/claude
   ```
3. The checkout and the state directory, owned by the agent user.
   ```bash
   sudo install -d -o "$(id -un)" -g "$(id -gn)" /opt/csi /var/csi/csi-spl /var/spool-hub && git clone https://github.com/csitea/csi-spl /opt/csi/csi-spl && cd /opt/csi/csi-spl/csi-spl-orc
   ```
4. box.env; no secret is in it. `SPOOL_LOGIN_RENEW=0`: this box never holds
   the renewal token (2.6).
   ```bash
   printf '%s\n' "SPOOL_BOX_TAG=$BOX" "SPOOL_DESK_BOX=$BOX" "SPOOL_AGENT_USER=$(id -un)" SPOOL_FLEET_ENV=prd SPOOL_FLEET_TENANT=t1 BOX_CRONS_ROLES=login-replica SPOOL_LOGIN_RENEW=0 >/var/spool-hub/box.env; cat /var/spool-hub/box.env
   ```
5. The desk directory: a copy of the box's signing key, readable by the agent
   user only, never printed. The X25519 key is not copied: step 6 makes one.
   Not `do_spl_desk_up`: it starts a second `hub-run` for the box.
   ```bash
   : "${H:?run step 1 first}" "${BOX:?run step 1 first}"; D="$HOME/.local/share/csi-spl/cloud/prd/desk/t1/$BOX"; (umask 077; mkdir -p "$D/keys" "$D/spool/.hub"; sudo cat "$H/.spool/keys/box-$BOX.key" >"$D/keys/box-$BOX.key"); ls -l "$D/keys"
   ```
6. One real run BEFORE the trust: it builds the spool (minutes, once), makes
   the box's own X25519 key and asks the hub, which hands an untrusted box
   nothing. Proof that key, box id and hub fit: `nothing to do: the hub answers
   untrusted`. (A dry run makes no key and ends in `no desk identity`.)
   ```bash
   DRY_RUN=0 ./run -a do_spl_auth_replicator
   ```
7. The Claude login already there: `none`, or the label `AUTH_REPLICA_OP=list`
   shows for the stored copy. Any other label is refused in step 9: with every
   Claude closed, move `~/.claude/.credentials.json` away and delete
   `oauthAccount` from `~/.claude.json`, both. One of the two is not enough.
   ```bash
   cd /opt/csi/csi-spl/csi-spl-orc && bash src/bash/scripts/agent-login-cred.sh acct
   ```
8. On the trust box, in its `csi-spl-orc`, with the owner's go: the overlay line
   `  box-hidden-03: <desk id>` under `boxes:`, then the plan, the same with
   `DRY_RUN=0`, and the list. Proof: one `trusted | <desk> | replica` line.
   ```bash
   ENV=prd AUTH_REPLICA_OP=trust TRUST_BY=HUM-<n> ./run -a do_spl_auth_replica_trust
   ```
9. The first fetch. The first run says `registered this box's desk key` and
   `not yet: the hub answers stale_key`; run it again after the source's
   recheck (up to 15 min): `copied acct-...; the claude -p proof is ok`.
   ```bash
   cd /opt/csi/csi-spl/csi-spl-orc && AUTH_REPLICA_FORCE=1 DRY_RUN=0 ./run -a do_spl_auth_replicator
   ```
10. The two rows, and only these: without `BOX_CRONS_ONLY` every row with no
    role is installed too (58 rows, n=1). So never run
    `do_spl_box_login_provision` here without `BOX_PROV_INSTALL=0`. The plan
    shows two `+` lines; then again with `DRY_RUN=0`.
    ```bash
    BOX_CRONS_ONLY=auth-replica-pub,auth-replicator ./run -a do_install_box_crons
    ```
11. The proof, 35 min later: a fetch by the cron, `ok`, and `false` (no
    renewal token).
    ```bash
    cd /opt/csi/csi-spl/csi-spl-orc && tail -n 5 /var/csi/csi-spl/auth-replica/replicator.log; bash src/bash/scripts/agent-login-cred.sh probe; jq '.claudeAiOauth | has("refreshToken")' ~/.claude/.credentials.json
    ```
12. The way back. First on the trust box `AUTH_REPLICA_OP=revoke
    AUTH_REPLICA_BOX=<desk id>` (section 3), and the placeholder out of the
    cnf: a later trust run renews a revoked box that is still listed. Then on
    the PC, in a new shell of its agent user; the login it held works until its
    access token expires. Proof: the last line starts with `GONE`. Without that
    line the key or the login is still there.
    ```bash
    (
      set -e; cd /opt/csi/csi-spl/csi-spl-orc; SPOOL_DESK_BOX=; . /var/spool-hub/box.env
      BOX="${SPOOL_DESK_BOX:?is empty in box.env: stop, nothing removed}"
      [[ "$BOX" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || { echo "STOP: the box id in box.env is not valid, nothing removed"; exit 1; }
      [ "$(id -un)" = "$SPOOL_AGENT_USER" ] || { echo "STOP: run this as $SPOOL_AGENT_USER, nothing removed"; exit 1; }
      D="$HOME/.local/share/csi-spl/cloud/prd/desk/t1/$BOX"
      BOX_CRONS_ACTION=remove BOX_CRONS_ONLY=auth-replica-pub,auth-replicator DRY_RUN=0 ./run -a do_install_box_crons
      rm -rf -- "$D"; rm -f ~/.claude/.credentials.json*
      if { ls -d "$D" ~/.claude/.credentials.json* 2>/dev/null || :; } | grep .; then echo "STILL THERE: the paths above"; exit 1; fi
      echo "GONE: $D and ~/.claude/.credentials.json*"
    )
    ```

What to know:

- **Off for days:** the access token has expired and there is no renewal
  token, so its Claude asks for a sign-in. Nobody signs in: the first tick
  after the start fetches at once (2.5), within 5 min while the hub is reached.
- **Nobody runs `/login` there.** A sign-in on any trusted box is a sign-in
  claim (2.8): it replaces the hub's copy for the whole fleet.
- **The owner switches to another account:** the PC refuses the new one, as it
  has no `claude_trusted_accounts`; step 7 (both files), then the next fetch.
  Do not give it an overlay with that section alone: `do_spl_cloud_cnf` then
  fails on the unmapped `ws-hidden-NN` and the replicator stops.
- **The box joins again with a new key:** step 1's command (it sets `H` and
  `BOX`; its stop rule is for the first time only), then step 5 in that shell.
- **An overlay without the new line** stops only `AUTH_REPLICA_OP=trust`
  (FATAL, before any call). No cron row runs it; publish and fetch never read
  the list, and a box trusted before keeps its role.
- **No tmux session on the PC:** the login is installed, but the resume (2.7)
  logs `did NOT run` at each tick; there is no seat to restart.

## 4. Edge cases (SPL-8157)

Owner HUM-10, t1 45c362c9: "all of the edge cases - and not only the happy
scenarios must be taken into consideration" (f444589e); "it has to work so
that even if the limit of the claude expires the "dumm" service of the auth
replicator does replicate it and it does restart all of the running claude
agents with their own old state" (ca68fe31). The owner's form e35ddebb was
answered S (6e8417bd): the newest login wins; no owner form before the
weekly limit.

Read on origin/master `086253c53b`, 2026-12-16, from the code only: no
replicator, publisher or login-check was run for this table (n = 0 runs).
Line numbers are those of that sha. "unchecked" = nothing in the code
decides it, or the vendor's own behaviour decides it and nobody measured
it. The rule of the "must" column: no human step, except a sign-in when no
account has quota left.

Lanes in flight: **SPL-8156** (c-571: copy on every run, then resume the
stuck seats with their own session), **SPL-8158** (c-576: the newest
sign-in on any box, with any account, spreads). **ER-n** are the new rows
of 4.1.

| # | scenario | what happens today | what must happen | gap? | closed by |
|---|---|---|---|---|---|
| 1 | access token near its expiry | every claude refreshes ~5 min before expiry and re-reads the file first (spec 058 section 9). The source renews 20 min early (`spl-agent-login-check.func.sh:364-384`); its publish tick (5 min) sends it; a replica fetches at every tick inside `expiry_lead_min` (`spl-auth-replicator.func.sh:58`, `86-94`) | the new login on every box before any claude reaches its own refresh window | no, while row 2 holds | - |
| 2 | the early renew needs ssh peers | `_lc_renew` returns at once on a box that names no `SPOOL_LOGIN_PEERS` (`spl-agent-login-check.func.sh:367`). When the owner drops the ssh path (section 3, last line), the source renews only in claude's own ~5 min window, the same window as every replica: the 9.1 race comes back | the Auth Replicator source (role `home`) renews early, ssh peers or not | **yes** | ER-2 |
| 3 | the source rotated the refresh token, a replica still holds the old one | the replica fetches at every tick from 20 min before expiry (2.5). If its own claude refreshes first, it writes a dead file (`expiresAt` 0, spec 058 9.1): row 11 | the replica takes the new copy; a dead file never blocks it | **yes** (row 11) | ER-1 |
| 4 | weekly or usage limit spent, same account | the login is valid but `claude -p` answers `limited` (`agent-login-cred.sh:90`). The publisher refuses every probe that is not `ok` (`spl-auth-replica-publish.func.sh:96`); the sync rolls back a copy whose proof is not `ok` (`spl-agent-cred-sync.func.sh:254-255`); login-check leaves stuck seats alone while the probe is not `ok` (`spl-agent-login-check.func.sh:415-418`) and restarts them once it is `ok` again | the same account's renewal still spreads (a `limited` login is a working login); when the limit resets the seats are restarted with no human step; when no account has quota, the one human step is a sign-in with another account (row 5) | **yes**: `limited` is treated as a dead login on the copy and publish paths | ER-3; SPL-8156 (resume) |
| 5 | the owner signs in with ANOTHER account | on the source: stored (`store/auth_replica.go:77-78` refuses only an older copy of the same account). On a replica: the hub refuses `other_account` (`store/auth_replica.go:71-72`), and the sync never writes a main login with another label (`spl-agent-cred-sync.func.sh:210-211`) | the newest sign-in spreads to every trusted box, any account | **yes** | SPL-8158 |
| 6 | a sign-in on a box that is not the source | same account, later expiry: not refused by `store/auth_replica.go:71-76`, so stored as a replica renewal (`:80`) and spread. Another account: row 5 | spreads, whichever box | **yes** (another account) | SPL-8158 |
| 7 | source box down, off or asleep | the stored copy is still served; each replica's claude refreshes on its own at ~5 min. With two or more replicas on one refresh token, the first rotates it and the others write dead files (row 11); the winner publishes as a replica renewal (`store/auth_replica.go:80`). The source wakes with an old token: the hub holds a newer copy, so it does not publish (`spl-auth-replica-publish.func.sh:74`), and its replicator fetches it | the fleet keeps one live login while the source is away; the source takes it on wake | **yes** (row 11) | ER-1; ER-5 |
| 8 | hub down | the fetch fails (`spl-auth-replicator.func.sh:64`, `130`) and `replicator.last` is not written, but the last good one stays: the next tick skips until `every_min` (30) has passed since it (`:58`), unless the login here is inside `expiry_lead_min` (then every tick tries); the publish fails the same way (`spl-auth-replica-publish.func.sh:66`). One line in the cron log, no alert. A box behind NAT misses every renewal until the hub is back | a failed fetch retried at the next tick, and the dispatch holder told after N failed ticks in a row | **yes** (no alert) | ER-4 |
| 9 | clock skew between boxes | the hub's rules compare the vendor's `expiresAt` (server minted): skew does not move them. The lead windows compare it with the box clock (`spl-auth-replicator.func.sh:92`, `spl-agent-login-check.func.sh:371-372`): a clock 20 min off moves the early fetch past the refresh window. The box clock IS checked: cron row `rel-clock-sync` every 5 min (`box-crons.manifest:113`, `do_os_clock_sync_check`, `csi-spl-utl/src/bash/run/clock-sync-check.func.sh`: `NTPSynchronized`, states UNSYNCED / LOST, an alert at `:107`); but neither lead window reads its verdict | a box whose clock is not synced (as today) is not trusted with a lead window: it fetches at every tick. "Newest sign-in" (SPL-8158) is judged by the hub's clock or the vendor's expiry, never a box clock | **yes** | ER-6; SPL-8158 (design) |
| 10 | two boxes publish at once | the stored row is read `FOR UPDATE` (`store/auth_replica_postgres.go:112-126`): the newer copy stays, whichever lands first (2.2) | as today | no | - |
| 10b | two boxes renew one token at once | only a box with ssh peers renews early (row 2); nothing stops two boxes from naming peers, and two early renewers rotate each other's refresh token (the 9.1 mechanism): unchecked | exactly one early renewer per fleet | **yes** | ER-5 |
| 11 | a half-written, corrupt or dead login file here | our own writes are temp + rename, mode 600 (`agent-login-cred.sh:230-238`). But a file that exists with `expiresAt` 0 (claude's "could not be refreshed") or that is not JSON reads as expiry 0 (`agent-login-cred.sh:344-352`; `echo '{"claudeAiOauth":{"expiresAt":0}}' \| jq -r '(.claudeAiOauth.expiresAt) // empty'` -> `0`), and the sync refuses it: "the target's token names no expiry", exit 2 (`spl-agent-cred-sync.func.sh:220`). The replicator fetches at every tick for exactly that file (`spl-auth-replicator.func.sh:91-92`) and every tick is refused. The heal test uses an expiry of now - 1 h, not 0 (`spl-auth-replica-heal.tst.sh:110`) | a dead or unreadable login here is replaced by any live copy (the old file kept as `.bak-cred-<UTC>`, the proof, the roll back) | **yes**, the main one: the dead box never heals | ER-1 (sent to c-571, which may fold it into SPL-8156) |
| 11b | a corrupt copy in transit | the hub takes only armored age (`hub/auth_replica.go:255`); the box writes the opened files temp + rename (`action/auth_replica.go:354`); the publisher checks the sha it read (`spl-auth-replica-publish.func.sh:106-107`). A stored copy that does not open fails every fetch (`action/auth_replica.go:283`), and the publisher re-seals only when its login or the recipients change (`spl-auth-replica-publish.func.sh:77`): up to one 8 h renewal cycle | the replica reports it, and the publisher re-seals at its next tick | **yes** | ER-7 |
| 12 | a revoked login (signed out, or revoked by the vendor) | the probe reads `expired` (`agent-login-cred.sh:89`); the publisher never sends it (`spl-auth-replica-publish.func.sh:96`); login-check alerts the dispatch holder (`spl-agent-login-check.func.sh:523`). Every box on that token is dead | a sign-in on any box spreads (no live login anywhere: the one allowed human step) | **yes** (the spread) | SPL-8158 |
| 13 | desk key missing | `enroll` makes one, mode 0600 (`action/auth_replica.go:84-104`), and registers it; the publisher seals to it at its next recheck, 10 min (2.1); `stale_key` until then (`spl-auth-replicator.func.sh:121-123`) | as today | no | - |
| 13b | desk key of the wrong mode | the key is refused (`keydesk/seal.go:99-100`, `action/auth_replica.go:304-305`): the enroll warns, every fetch fails, retried as row 8 says (after `every_min`, or at every tick inside the lead), no alert; `do_repair_spool_root` does not fix it: its `_spool_root_perm_cmds` (`repair-spool-root.func.sh:47`, `provision-spool-root.func.sh:83`) walk only cnf `env.box.spool_root` (`provision-spool-root.func.sh:52`), and the key is in the desk's spool (`spl-auth-replica.func.sh:20-22`). The fix today is by hand, as the desk user: `setfacl -b` and `chmod 600` on `<desk dir>/spool/.hub/desk-x25519.key` (section 2) | as row 8: the dispatch holder told, the fix named | **yes** | ER-4 |
| 13c | desk key rotated, or the box re-pinned | `enroll` registers the new key; `repinned` until the session is signed by the current pin (2.1); `stale_key` until the publisher re-seals | as today | no | - |
| 14 | a box untrusted, revoked or new | the hub refuses `untrusted` / `revoked`: one line, exit 0 (`spl-auth-replicator.func.sh:125-128`, `spl-auth-replica-publish.func.sh:65`). Trust is the owner's or an admin's step (section 3) | as today: trusting a box is a security decision, not a sign-in | no (by design) | - |
| 15 | cron not running, or the box rebooted | the crontab and the state dir (`<var app dir>/auth-replica`) survive a reboot (SPL-8078); `box-sessions-boot` brings the seats back (`box-crons.manifest:45`). A missing cron row is the snitch's (`box-crons.manifest:114`); a row present that does not run (crond stopped): unchecked | a trusted box with no fetch for 2 x `every_min` is reported (the hub already audits every fetch, 2.3) | **yes** | ER-4 |
| 16 | the hub's copy is older than, or equal to, the login here | the sync copies nothing: "the source is not newer" (`spl-agent-cred-sync.func.sh:221-222`), at equal expiry too (owner 2f0d2487 wants the copy) | equal: copied on every run; older: never | **yes** (equal) | SPL-8156 |
| 17 | running agents that do not re-read the file | a running claude re-reads the file before its own refresh (spec 058 section 9); whether it re-reads on a 401 or a limit mid-session: unchecked (vendor behaviour) | after an install that changed the login, every stuck seat is restarted with its own session | **yes** | SPL-8156 |
| 18 | agents stuck on the login or the limit screen | login-check (every minute, every box, `box-crons.manifest:51`) finds them by two signals and restarts them one by one with `do_spl_agent_identity_restore`, only while the probe is `ok` (`spl-agent-login-check.func.sh:412-443`); nothing starts that check right after an install | resume right after the install, each seat with its own session (owner 3daa84d5: one plain claude checks, then exits) | **yes** | SPL-8156 |
| 19 | the resume claude cannot start (limit spent) | no resume claude exists today | the shell runs the same resume action itself, no AI (c-571's design, msg c3f06838) | **yes** | SPL-8156 |
| 20 | restart storm | login-check: one stop per seat per tick, a 10 min cool-down per seat (cnf `env.box.login_check.cooldown_min`), one tick at a time (`spl-agent-login-check.func.sh:112`). No cap found in lines 412-443: a seat that stays stuck while the probe is `ok` is restarted every 10 min for ever | at most N restarts per seat per hour, then one alert, and the seat left alone | **yes** | ER-8 |
| 21 | agy and grok logins | the hub stores one kind (section 6). agy moves over ssh (SPL-7877). grok moves over ssh on the peer cron (SPL-8611) | the same sealed copy and the same trust. The peer cron is built. The factory is not | **yes** | SPL-8611 |

### 4.1 The new rows, by risk

One small lane each; the dispatch holder files their issues.

1. **ER-1** a dead login here heals (rows 3, 7, 11): the sync takes a live
   copy over a target login that exists but reads expiry 0 or is not JSON
   (old file kept, proof, roll back). Red control: the heal test with a
   target `expiresAt` 0. File `spl-agent-cred-sync.func.sh` is c-571's while
   SPL-8156 is open, so it goes to c-571 first.
2. **ER-2** early renew on the replicator source (row 2): `_lc_renew` runs on
   a box of role `home` with no ssh peers too, so dropping
   `SPOOL_LOGIN_PEERS` cannot bring the 9.1 race back.
3. **ER-3** a `limited` login is a live login (row 4): the publish probe and
   the sync proof accept `limited`, never `expired` or `unknown`.
4. **ER-4** a silent replicator is reported (rows 8, 13b, 15): N failed ticks
   in a row, or no fetch for 2 x `every_min` (the hub's audit rows), is one
   spool alert to the dispatch holder that names the repair action.
5. **ER-5** one early renewer per fleet (rows 7, 10b): a second box that
   would renew early is refused and reported.
6. **ER-6** lead windows read the clock check (row 9): while `rel-clock-sync`
   says UNSYNCED or LOST, the replicator fetches at every tick and the early
   renew warns instead of trusting its window.
7. **ER-7** an undecryptable stored copy (row 11b): the replica reports it to
   the hub, and its publisher re-seals at the next tick.
8. **ER-8** restart cap (row 20): at most N restarts per seat per hour, then
   one alert.

## 5. Lessons from the manual login switch (SPL-8409)

Owner HUM-10, t1 45c362c9 (msgs d57ae022, c1e1c4a0): "also check this doc"
(the DevOps guide, Qto doc `78e51717`), "and combine the lessons learnt into
the Auth Replicator tool". Its section 18 "Agent CLI logins" moves a box to
another login by hand with `do_spl_agent_cred_sync`. Each of its parts is
one row below: the lesson, what the replicator does today, the gap, the rule
the replicator adopts, its test and its build row (5.1).

Read on origin/master `eef6e2aada`, 2026-12-18, from the code and the Qto
export of the guide only: no replicator, sync or publisher was run for this
table (n = 0 runs). Line numbers are those of that sha. Files:
`run/` = `csi-spl-orc/src/bash/run/`, `scripts/` = `csi-spl-orc/src/bash/scripts/`.
Nothing here is built yet: this section is the plan.

The operator view of the replicator, with these lessons in short, is the Qto
doc "Auth Replicator" (`66359115-0814-4979-a1f3-1681cb22c204`, workspace
t1; owner msg a292603d "create also a separate qto doc for hte Auth
Replicator"); it links here and copies none of sections 4 and 5.

| # | guide | lesson | what the replicator does today | gap | rule it adopts | test | build |
|---|---|---|---|---|---|---|---|
| LS-1 | 18.1 when to switch | switch at 97 % weekly to a box holding another account with room; all boxes on one account share its quota | it never reads the weekly usage. All trusted boxes converge on the hub's one copy, the newest login (owner form e35ddebb answered S: the newest login wins, no owner form before the weekly limit). The weekly alert posts at 90, 95, 99 (`run/spl-weekly-limit-alert.func.sh:37`), in #alerts, not to the dispatch holder, and names no next step | nothing asks for the switch at 97 %, and nothing says that with the replicator one sign-in of another trusted account on any trusted box is the whole switch | at 97 % claude weekly on a trusted box (cnf `env.box.auth_replicator.switch_at_pct`, 97), ONE note per reset week to the dispatch holder: the account label, its %, its reset, and the step "sign in with another trusted account on any trusted box; the replicator spreads it". No automatic pick of a second account: no box holds one for the replicator today (the hub keeps one copy per workspace and kind), and an automatic one is the owner's to decide | stub quota reader at 96 / 97 / 98 and a second tick in the same week: one note at 97, none after; the cnf mark at 101 sends none (a negative case); red control: with the once-per-reset-week mark removed, the second tick sends a second note | LB-1 |
| LS-2 | 18.2 measure | read every box's weekly % before a switch (`do_spl_box_pick`), the reading may be cached | the run line (`run/spl-auth-replicator.func.sh:139`) names the shas, the id, the expiry and `changed`, never the usage | after an install nobody sees whether the new login has room | the run line adds `weekly <n>%` of this box's claude from `spl_box_quota_here` (`csi-spl-orc/lib/bash/funcs/spl-box-quota.func.sh:541`, no new probe), or `weekly ?` with no reading, never 0 | the run line with a stub reading and with none | LB-2 |
| LS-3 | 18.3 the owner's Go | another account on a main login only on an owner Go, a hub message id | the owner's standing go d39c2734 (`run/spl-auth-replicator.func.sh:253`) and the trusted list (`:260-274`) go to the sync, which moves the account only when both are trusted (`run/spl-agent-cred-sync.func.sh:237`, `:258-268`); any other account is REFUSED, exit 2 | no gap in the guard. The refusal is one cron log line: nobody is told (the same gap as ER-4, row 8 of section 4) | keep the guard. A REFUSED other account sends one blocker to the dispatch holder per stored copy (labels only, never an address). The seat dialog for a trusted move is SPL-8389's (`approvedAccountMoves`), not this row's | sync stub that exits 2 with the other-account line: one blocker, a second tick with the same copy none; red control: no blocker without the row | LB-3 (with ER-4) |
| LS-4 | 18.4 dry run | read the PLAN line before the real run | `DRY_RUN=1` is the default (`run/spl-auth-replicator.func.sh:104`) and reaches the sync (`:124-126`), which prints `PLAN <what>, then the claude -p proof` (`run/spl-agent-cred-sync.func.sh:254`); a pending resume prints its own PLAN (`run/spl-auth-replicator.func.sh:194`). The dry run skips the enroll (`:118`) | the dry run does not say what follows the install: `changed` and so the checker claude or the shell resume. `changed` needs the fetched copy's id, and the peer serves read ops without `ident` (`scripts/auth-replica-peer.sh`, its `case` of ops) | one replicator line in a dry run: `PLAN install <label> expires <UTC>, changed=<yes\|no>, then <the checker claude\|the shell resume>`, from the fetched copy's `ident` (the peer serves `ident` as one more read op) | dry run over a same-id copy (`changed=no`, shell resume) and a new-token copy (`changed=yes`, checker); nothing written, no `replicator.last` | LB-4 |
| LS-5 | 18.5 real run | temp + mv as the agent user, mode 600, `.bak-cred-<UTC>`; one `claude -p` proof; a failed proof puts every file back, exit 1 | built in, the sync's: `lc_write` (`scripts/agent-login-cred.sh:257-268`), the proof (`run/spl-agent-cred-sync.func.sh:296-303`), the put-back (`:306-327`); the proof runs without the agent-session env (`scripts/agent-login-cred.sh:61-63`, SPL-8387). Under `CRED_ALWAYS` a same-byte write has no proof (`run/spl-agent-cred-sync.func.sh:295`) and `limited` keeps the copy (`:297-298`) | none in the install. A failed proof is a log line only (ER-4) | keep. The failed-proof line is one of the events LB-3 / ER-4 report | the existing cases of `spl-auth-replica.tst.sh` (case 11) and `spl-agent-cred-sync.tst.sh` stay green | - (ER-4) |
| LS-6 | 18.6 a target behind a jump host | a hand-made `CRED_PEER_CMD` wrapper, the helper copied to the target's `/tmp` by hand; "not built into the action yet" | the replicator needs no ssh: every box reaches the hub outbound (section 1) and its peer is a local 0700 directory (`scripts/auth-replica-peer.sh`). The hand sync still has only a direct ssh destination (`run/spl-agent-cred-sync.func.sh:173-177`); none = `REFUSED no ssh destination for the peer` (`:145`) | for a trusted box: none, the hub path is the jump. For the fallback: the wrapper and the helper copy are by hand, and the copy is left in `/tmp` when the run is cut off | the fallback gets a built-in jump peer: a box.env peer value `jump:<jump dest>/<user there>/<dest from there>` makes `_cs_at` run the two hops and stream the helper as the direct path does (`bash -c "$(cat helper)"`), so no file is copied to the target and nothing is left to remove; stdin passes through | stub `ssh` on PATH: two hops recorded, the login bytes passed on stdin, no file written on the target; red control: the value form with the parse removed is REFUSED | LB-5 |
| LS-7 | 18.7 prove it, notify | a second dry run says nothing copied; tell the orchestrator and the target box's seat (labels, expiry, proof line). Under `CRED_ALWAYS=1` that proof does not hold: a same-byte run plans "installed again" (`run/spl-agent-cred-sync.func.sh:243`); the replicator's proof is the run line `changed=no` of the next run | every run logs its line (`run/spl-auth-replicator.func.sh:139`). After `changed=yes` only the checker claude sends a note, to the dispatch lease holder (`:243`); when the checker does not finish, the shell resume runs (`:221-222`) and nobody is told of the install. The box seat is never told | the notice depends on a model run; the box's own seat and an account move are not named | after `changed=yes` the replicator itself (shell, no model) sends ONE note to the dispatch holder and the box's own orchestrator seat: label before -> after, expiry, the proof line, then the resume's last line. The checker's prompt keeps its own note | stub checker that fails: the note is still sent once; `changed=no`: none | LB-6 |
| LS-8 | 18.8 roll back | automatic on a failed proof; a passed switch is undone the other way with a new Go, or from the `.bak-cred-<UTC>` copies | the automatic put-back is the sync's (LS-5). By hand: each write keeps the newest `LOGIN_BAK_KEEP` (5) `.bak-cred-*` (`scripts/agent-login-cred.sh:272`), and a same-byte write on every run (2.6) makes one each run, so after 5 runs the last different login is gone (2.6, R7 N1); a restored `.bak` is replaced at the next fetch whenever the hub copy is newer, the usual case after a switch | a passed switch cannot be undone on a replica box: its `.bak` of the old login is pruned within about 5 x `every_min`, and the next tick installs the hub copy again | a same-byte write keeps no new `.bak` (nothing to put back); the replicator honours a hold file `<state>/hold` (written by a named rollback action with the owner's msg id and an end time): held = one line, no fetch, no install. The rollback action puts back the newest `.bak-cred-*` of another login id, as the agent user, mode 600, then the proof | 6 same-byte runs: the last different `.bak` is still there; hold set: no sync call; hold past its end: the sync runs; rollback dry run prints PLAN | LB-7 |
| LS-9 | 18.9 control flow | the flowchart of the manual switch | the replicator's own flow is sections 2.5 to 2.7 | the guide shows the hand path as the only path | the guide's section 18 points to this spec (5.2) | - | LB-8 |

### 5.1 The build rows

One small lane each; the dispatch holder files their issues. Every row
lands with its test and a red control (`rounds-rulebook.md` C2). Open lanes
read on 2026-12-18 (read only):

- **SPL-8374** is on master (`eef6e2aada`); nothing waits for it.
- **SPL-8158 r2** (c-356, `origin/wip/c-356-spl8158-r2` at `abe39dbe6`)
  changes `run/spl-auth-replicator.func.sh`, `run/spl-agent-cred-sync.func.sh`,
  `scripts/agent-login-cred.sh`, `scripts/auth-replica-peer.sh`,
  `run/spl-auth-replica-publish.func.sh`, adds
  `csi-spl-orc/lib/bash/funcs/spl-auth-replica-newest.func.sh`, changes
  `tests/box-crons-desk-reach.py` and the tests of those files, the hub's
  `internal/{action,hub,store,wire}/auth_replica*.go` and
  `cmd/spool/auth_replica.go` (with tests), migration
  `0402_auth_replica_signin_gen.sql`, and this spec.
- **SPL-8389** is on master (`05ff6ed7fb`); nothing waits for it.

So every row that touches a file of either waits until that lane has landed.

| build | rows | files | waits for |
|---|---|---|---|
| LB-1 | LS-1 | `run/spl-weekly-limit-alert.func.sh` (or a new `run/spl-auth-replica-switch-ask.func.sh`), cnf `all.env.yaml`, a new test | - |
| LB-2 | LS-2 | `run/spl-auth-replicator.func.sh`, `tests/spl-auth-replica.tst.sh` | SPL-8158 r2 |
| LB-3 | LS-3, LS-5 | `run/spl-auth-replicator.func.sh`, `tests/spl-auth-replica.tst.sh`; folds into ER-4 when that is filed | SPL-8158 r2 |
| LB-4 | LS-4 | `run/spl-auth-replicator.func.sh`, `scripts/auth-replica-peer.sh`, `tests/spl-auth-replica.tst.sh` | SPL-8158 r2 |
| LB-5 | LS-6 | `run/spl-agent-cred-sync.func.sh`, `tests/spl-agent-cred-sync.tst.sh` | SPL-8158 r2 |
| LB-6 | LS-7 | `run/spl-auth-replicator.func.sh`, `tests/spl-auth-replica.tst.sh` | SPL-8158 r2 |
| LB-7 | LS-8 | `scripts/agent-login-cred.sh` (no `.bak` on a same-byte write), `run/spl-auth-replicator.func.sh` (the hold), a new rollback action and its test | SPL-8158 r2 |
| LB-8 | LS-9 | the Qto doc `78e51717` (DevOps guide section 18), then its export | LB-1 to LB-7 landed |

### 5.2 What section 18 of the DevOps guide becomes

Once LB-1 to LB-7 have landed (not before; the Qto doc is not edited by this
lane):

- 18 opens with: on a trusted box the Auth Replicator (this spec) moves and
  spreads the login; the switch is one sign-in of another trusted account on
  any trusted box, asked for at 97 % (LB-1).
- 18.1 to 18.5 and 18.7 point to 5 and to 2.5 to 2.7 here, and keep only
  what the operator reads (the note of LB-6, the run line of LB-2).
- `do_spl_agent_cred_sync` by hand stays the fallback, for a box that is
  not trusted or a hub that is down: 18.4 and 18.5 as today, 18.6 with the
  built-in jump peer (LB-5) instead of the wrapper and the helper copy, 18.8
  with the hold and the rollback action (LB-7).
- 18.9 gets the replicator's flow beside the hand path.

## 6. Every kind, one registry (SPL-8611)

The grok peer cron of this section is built. The hub part of "Hub after
that change" is built (SPL-8611 narrowed, owner HUM-10 t1 26fb2390 msg
8b133524: "A - Narrow the scope"). The factory is not. Each
claim line names the tree it was read on. The ssh peer rows stay the
fallback until that kind's hub path is on.

**Built on the boxes, part 1 (SPL-8932).** Publish, enroll and fetch take
the kind from the registry, `env.box.agent_cred_sync.<kind>.main`. A kind
is on when its entry says `replicate: true`; only claude's does. A run is
for the one kind that is on, or for the one `AUTH_REPLICA_KIND` names. An
unknown kind, a kind that is off, no kind on, or two on with none named is
refused with exit 2 before any hub call. `helper_ops: slot`, set only on
claude, keeps claude on the login helper's own `stat`, `acct` and `probe`,
so its calls are as before. Any other kind is read through the helper's
file ops from its `files`, `expiry`, `account` and `proof`, and with no
`account` key it gets the label described below. A registry entry that
cannot be read, or a `helper_ops: slot` kind with no `account`, is refused
with exit 1 before the publish call: a login never goes out without its
account file. The test
`csi-spl-orc/src/bash/tests/spl-auth-replica-kind.tst.sh` proves it with a
fake kind. Part 2 is the next paragraph; a state directory per kind is
part 3 (SPL-8933).

**Built on the boxes, part 2 (SPL-10220).** Install, resume, trust and the
cron entry take the kind the same way, with the same refusals. Three more
keys of a kind's entry say which steps it has; only claude's entry sets
them, so claude runs as before. `strip_refresh` lists the renewal token's
paths, dropped before the install on a box that does not renew; a kind
without it keeps its file as fetched, and a `helper_ops: slot` kind
without it is refused there, nothing installed. `resume: true` starts the
checker and the resume of section 2.7; without it no seat is looked at,
and the resume action says so and exits 0. `trusted` names the private
overlay's section of accounts an account switch may move between; without
it there is no switch. A trust stays per box, for every kind; the shell
action's trust and revoke are audited under the resolved kind. A resume
with no readable cnf is now refused with exit 2, no seat stopped. The cron
scripts take the kind as an optional argument; a line installed before
this change has none and runs the one kind that is on. Not built: the
state directory per kind (SPL-8933); seat code for a kind other than
claude (the panes and the account dialog the resume reads are Claude's, so
`resume: true` is claude's alone until a kind brings its own); the login
check, which starts the cron scripts without naming a kind; a cron row
for a second kind; and the hub's audit kind, which stays `claude`. Do not
switch a second kind on before SPL-8933 is on master and the login check
names its kind.

**Owner.** HUM-10, 2026-12-19, msg bc87d6db-c3e6-41fa-8bf7-61e13ca26511:
"A — Yes: one lane adds grok and agy to the hub replicator (same sealed
copy, same trust), and a grok cron row meanwhile". The factory order, msg
0c5364b6, verbatim: "aka do not do the work here , but just take it into
considreation , aka use factory design pattern to be able to add 1 or more
kinds of ai agents in every possible functoin where this will be used".

**Hub kind today.** Built: the hub, the store and both table checks take
any kind token that matches `^[a-z][a-z0-9-]{0,15}$`; migration 0411
widens the two kind checks of 0386, which stays as it was. The status
view (`GET /v1/auth-replica`) lists the kinds the store holds a copy of,
claude first, then by name. The boxes send the kind the registry switches
on, today claude alone, so in practice the store holds no other sign-in.

On `78116aa80c54f3626af1166e9a74c65984e10a46` `grep -nF 'AuthReplicaKindRe = ' csi-spl-api/src/go/spool-hub-api/internal/store/auth_replica.go` -> 24:var AuthReplicaKindRe = regexp.MustCompile(`^[a-z][a-z0-9-]{0,15}$`)

On `78116aa80c54f3626af1166e9a74c65984e10a46` `git grep -cw AuthReplicaKinds -- csi-spl-api/` -> no match (exit 1)

On `78116aa80c54f3626af1166e9a74c65984e10a46` `grep -cF "kind ~ '^[a-z][a-z0-9-]{0,15}$'" csi-spl-rdb/src/sql/postgres/spool-hub/0411_auth_replica_kind_token.sql` -> 2

On `78116aa80c54f3626af1166e9a74c65984e10a46` `grep -cF 'store.ValidAuthReplicaKind(in.Kind)' csi-spl-api/src/go/spool-hub-api/internal/hub/auth_replica.go` -> 2

On `78116aa80c54f3626af1166e9a74c65984e10a46` `grep -cF '"kinds": kinds' csi-spl-api/src/go/spool-hub-api/internal/hub/auth_replica.go` -> 1

On `78116aa80c54f3626af1166e9a74c65984e10a46` `grep -cF -- '--kind claude' csi-spl-orc/src/bash/run/spl-auth-replicator.func.sh` -> 3

The tests: `TestAuthReplicaKindToken` and `TestAuthReplicaKindTableCheck`
(`internal/store/auth_replica_kind_test.go`) and `TestAuthReplicaKindGrok`
(`internal/hub/auth_replica_kind_test.go`): a grok copy goes publish ->
fetch beside the claude one, and `Other!`, `9x`, a 17-character token, an
empty one and `-grok` are refused by the Go check and by both table checks
(SQLSTATE 23514).

Before that change (read on `915d3b9b535403f95258e1050ded75ca44914df8`):
the store named one kind. Both kind checks, on the blob and on the audit,
named that same kind. Migrations 0392 and 0402 leave the kind check alone.
The account-label check is the same shape on both tables. The agy slot and
the grok slot have no account key; only the claude slots do.

On `915d3b9b535403f95258e1050ded75ca44914df8` `grep -nF 'AuthReplicaKinds = ' csi-spl-api/src/go/spool-hub-api/internal/store/auth_replica.go` -> var AuthReplicaKinds = []string{"claude"}

On `915d3b9b535403f95258e1050ded75ca44914df8` `grep -cF "kind IN ('claude')" csi-spl-rdb/src/sql/postgres/spool-hub/0386_auth_replica.sql` -> 2

On `915d3b9b535403f95258e1050ded75ca44914df8` `grep -cF 'kind IN' csi-spl-rdb/src/sql/postgres/spool-hub/0392_auth_replica_enroll.sql` -> 0

On `915d3b9b535403f95258e1050ded75ca44914df8` `grep -cF 'kind IN' csi-spl-rdb/src/sql/postgres/spool-hub/0402_auth_replica_signin_gen.sql` -> 0

On `915d3b9b535403f95258e1050ded75ca44914df8` `grep -cF 'acct-[0-9a-f]{8}' csi-spl-rdb/src/sql/postgres/spool-hub/0386_auth_replica.sql` -> 2

On `915d3b9b535403f95258e1050ded75ca44914df8` `grep -cF 'account: .claude.json' csi-spl-cnf/csi-spl/all.env.yaml` -> 1

A third hub-side pin sits in Go, not in the store: the hub audits every
enroll, trust and revoke under the constant `authReplicaAuditKind`, which
is `claude`. Trust is per box, the audit table is per kind, so a grok or
agy box's enroll, trust or revoke is audited as claude today.

On `50d8c65ab32c6bde52f2bd85066809dee6802078` `grep -nF 'const authReplicaAuditKind = ' csi-spl-api/src/go/spool-hub-api/internal/hub/auth_replica.go` -> 53:const authReplicaAuditKind = "claude"

On `50d8c65ab32c6bde52f2bd85066809dee6802078` `grep -cF 'Kind: authReplicaAuditKind' csi-spl-api/src/go/spool-hub-api/internal/hub/auth_replica.go` -> 3

**claude.** Registry slot `env.box.agent_cred_sync.claude.main`. One login
file. The expiry path is `.claudeAiOauth.expiresAt`. The proof command is
`claude`. A second slot, `"2"`, is another directory of the same program,
not a second hub kind. The hub keeps one blob per tenant and kind. The
expiry count and the proof count below are the main slot and slot `"2"`
together.

On `915d3b9b535403f95258e1050ded75ca44914df8` `grep -cF 'files: [.claude/.credentials.json]' csi-spl-cnf/csi-spl/all.env.yaml` -> 1

On `915d3b9b535403f95258e1050ded75ca44914df8` `grep -cF '.claudeAiOauth.expiresAt' csi-spl-cnf/csi-spl/all.env.yaml` -> 2

On `915d3b9b535403f95258e1050ded75ca44914df8` `grep -cF 'proof: claude' csi-spl-cnf/csi-spl/all.env.yaml` -> 2

Which box renews: one designated box. The cnf names the box.env key. When
that value is 0, the refresh token is removed from the first file before
install. The box that renews is the one that does not strip.

On `915d3b9b535403f95258e1050ded75ca44914df8` `grep -cF 'box_env_key: SPOOL_LOGIN_RENEW' csi-spl-cnf/csi-spl/all.env.yaml` -> 1

On `915d3b9b535403f95258e1050ded75ca44914df8` `grep -cF 'del(.claudeAiOauth.refreshToken' csi-spl-orc/src/bash/run/spl-auth-replicator.func.sh` -> 1

**agy.** Registry slot `env.box.agent_cred_sync.agy.main`. The unified
token is the login file; markers and the legacy pair are the other files
of that slot ([agy-login-sync.md](../060-role-rotation/agy-login-sync.md)).
The expiry path is `.token.expiry`. The proof command is `agy`. The
program refreshes the access token on the box that holds the files, so a
copy with a later expiry waits. The box that names `SPOOL_LOGIN_PEERS`
pushes, newer only.

On `915d3b9b535403f95258e1050ded75ca44914df8` `grep -cF 'files: [.gemini/antigravity-cli/antigravity-oauth-token-unified]' csi-spl-cnf/csi-spl/all.env.yaml` -> 1

On `915d3b9b535403f95258e1050ded75ca44914df8` `grep -cF '.token.expiry' csi-spl-cnf/csi-spl/all.env.yaml` -> 1

On `915d3b9b535403f95258e1050ded75ca44914df8` `grep -cF 'proof: agy' csi-spl-cnf/csi-spl/all.env.yaml` -> 1

On `915d3b9b535403f95258e1050ded75ca44914df8` `grep -c '^agy-cred-sync' csi-spl-orc/cnf/box-crons/box-crons.manifest` -> 1

**grok.** Registry slot `env.box.agent_cred_sync.grok.main`. One file,
`.grok/auth.json`. The expiry value is a jq filter, kept out of a table
cell: `'[.[] | .expires_at? | strings] | max'`. The proof command is
`grok`. The program refreshes the access token on the box that holds the
file ([grok-login-sync.md](../060-role-rotation/grok-login-sync.md)). The
repo row pushes that file, newer only, to each tag in `SPOOL_LOGIN_PEERS`.
The proof runs inside the copy action.

On `915d3b9b535403f95258e1050ded75ca44914df8` `grep -cF 'files: [.grok/auth.json]' csi-spl-cnf/csi-spl/all.env.yaml` -> 1

On `915d3b9b535403f95258e1050ded75ca44914df8` `grep -cF 'expires_at? | strings' csi-spl-cnf/csi-spl/all.env.yaml` -> 1

On `915d3b9b535403f95258e1050ded75ca44914df8` `grep -cF 'proof: grok' csi-spl-cnf/csi-spl/all.env.yaml` -> 1

`grep -cE '^grok-cred-sync' csi-spl-orc/cnf/box-crons/box-crons.manifest` -> 1

**Meanwhile row.** The grok peer cron sits beside the agy one: an ssh push
to `SPOOL_LOGIN_PEERS`, newer only, with the `grok -p` proof inside the
copy action. The snitch skips both rows when no peers are named. The
cpu-guard shed list names both scripts. This cron names its vendor, the
same way the agy row does. That name moves into the registry when the
factory lands. The factory below is not built.

On `915d3b9b535403f95258e1050ded75ca44914df8` `grep -cF 'agy-cred-sync)' csi-spl-utl/src/bash/run/cron-heartbeat-snitch.func.sh` -> 1

`grep -cF 'grok-cred-sync)' csi-spl-utl/src/bash/run/cron-heartbeat-snitch.func.sh` -> 1

On `915d3b9b535403f95258e1050ded75ca44914df8` `grep -cF -e '- agy-cred-sync-cron.sh' csi-spl-cnf/csi-spl/all.env.yaml` -> 1

`grep -cF grok-cred-sync-cron.sh csi-spl-cnf/csi-spl/all.env.yaml` -> 1

**State directory today.** One flat directory. A second kind must not
share `fetched.sha` and `login.state`.

On `915d3b9b535403f95258e1050ded75ca44914df8` `grep -cF 'spl_var_app_subdir d auth-replica' csi-spl-orc/lib/bash/funcs/spl-auth-replica.func.sh` -> 1

**Registry flags the code will read.** `replicate`, `helper_ops`,
`strip_refresh`, `resume` and `trusted` are in the cnf and read (parts 1
and 2 above). The keys below are not in the cnf yet.
`renewer` is `designated` for claude and `self` for agy and grok.
`state_layout` is `flat` only on claude,
so the live files stay put; any other value uses a subdirectory named by
the kind. Production code checks the flags. A kind name stays in the
registry.

**Account label for a slot with no account key.** The publisher writes
`acct-` plus the first 8 hex digits of the sha256 of the kind name. The
existing check holds, and one row per tenant and kind stays the whole
copy. Claude keeps the label it already publishes. The check is not
widened for these kinds. This does not say the programs themselves emit
that label.

**Factory.** One factory returns a kind's handlers from the registry
(`env.box.agent_cred_sync.<kind>`: files, expiry, proof, renewer, and the
flags above). Publish, enroll, fetch, install, resume, trust and the cron
entry loop the registry's kinds and call the factory. No kind name in
those functions outside the registry. Tests and the cnf may name kinds.
Adding a kind is one cnf entry plus its proof command, and no code change.
A test proves it with a fake fourth kind. A kind missing from the registry
is refused; that refusal is the red control.

**Hub after that change.** The hub does not read the box yaml, so a
registered kind on the hub cannot mean the box registry. The hub accepts
a kind token that matches `^[a-z][a-z0-9-]{0,15}$`. The box factory
refuses a kind that is not in the registry. A new forward-only migration
widens both kind checks. The number comes from `do_rdb_migration_next`.
Migration 0386 is not edited. The Go test that sets the kind to `other`
and expects a refusal has to use a malformed token instead: `other`
matches the pattern, so that test would stay green for the wrong reason.
The factory row also handles the third pin, `authReplicaAuditKind`: a
trust row has no kind, so the row decides what a second kind's enroll,
trust and revoke audit under (one audit row per kind the box holds, or a
kind-neutral value that the same migration allows). Until then the audit
names claude for every box. Built (SPL-8611 narrowed): the token
pattern, migration 0411 and the malformed-token tests; see "Hub kind
today". The label publisher and the registry flags are built with parts 1
and 2 (SPL-8932, SPL-10220, above). Not built: the per-kind state directory
and the third pin, which stays `claude`.

**Qto.** The operator doc `66359115-0814-4979-a1f3-1681cb22c204` (workspace
t1) section 1 still says Claude only. That line is the doc lane's. This
lane names it and does not edit the doc.

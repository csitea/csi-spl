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

The desk key that opens a copy, `<spool root>/.hub/desk-x25519.key`, must be
mode 0600: a key its group can read is refused. `do_provision_spool_root`
and `do_repair_spool_root` open every other file of the spool root to the
group and set this one to 0600 with no ACL (SPL-8078).

The replica's copy keeps every guard of the ssh copy: newer only (the token
expiry), a main login is never written with another account label, each file
through a temp file and a rename as the agent user, mode 600, the old file
kept as `.bak-cred-<UTC>`, then a headless `claude -p` proof, and the old
files put back when the proof fails. Running agents keep working; it is the
same file swap as before.

### 2.1 The box lane ops (`wire/auth_replica.go`)

Every op is open to any live trusted box, source or replica.

| op | answer | refusals |
|---|---|---|
| `auth_replica_recipients {kind}` | the desk recipients of every other live trusted box (the source included) by box, the boxes with no desk key (`unenrolled`), and the stored copy's recipients, expiry, account label and publisher | `untrusted`, `revoked` |
| `auth_replica_enroll {recipient}` | `{state}`: `enrolled`, or `unchanged`. The box registers its own desk key (the public half), kept on its trust row (rdb 0392) | `untrusted`, `revoked`; `repinned` when the session was not signed by the box's current pinned key; `bad_frame` |
| `auth_replica_put {kind, sealed, recipients, account_label, expires_at}` | `{kind, published_at}` | the above; `recipients_changed` when a recipient is no other live trusted box's current desk key; the rule of 2.2 (`no_blob`, `other_account`, `not_newer`); `bad_frame` (not armored age, over 256 KiB, more than 64 recipients) |
| `auth_replica_get {kind}` | `{kind, sealed, account_label, expires_at, published_at}` | `untrusted` (never trusted, or another workspace's box), `revoked`, `own_copy` (this box published the stored copy), `stale_key` (the pin has no desk key, or the copy is not sealed to its current one: its publisher re-seals at its next tick), `no_blob` |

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
so two boxes publishing at once leave the newer copy, whichever lands first.

| publisher | stored |
|---|---|
| a replica | only a renewal: a stored copy exists (`no_blob`), of the same account label (`other_account`), expiring strictly earlier (`not_newer`); at the same expiry only a re-seal of its own copy |
| the source | anything but an older copy of the same account (`not_newer`): it may switch the account (the owner's own `/login`) and re-seal at the same expiry |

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

## 3. Switching it on (the owner's go)

Nothing replicates until a box is trusted. The provisioning script is
`do_spl_auth_replica_trust` (csi-spl-orc), the shell twin of the owner
routes of 2.3: the operator path through the Cloud SQL proxy as the env's
project service account (like `do_spl_tenant_member_remove`), one
transaction, every value a psql variable, `DRY_RUN=1` by default. The desks
it trusts are cnf `env.box.auth_replicator.trust` (`source`, `replicas`),
set per env (prd: the owner's three boxes, poll 884e6c2e); each must be a
live pin of the workspace, and another live source is refused. `TRUST_BY`
is the owner's or an admin's `HUM-<n>`, the audit actor.

A box id that may not stand in this public repo is written there as a
placeholder, `box-hidden-NN` (prd: the source and one replica). The action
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
   user) and `BOX_CRONS_ROLES` (`home` on the source, `login-replica` on
   each replica); then `do_install_box_crons` there: both rows run on each.
   `BOX_PROV_ROLES_ADD=<role> ./run -a do_spl_box_login_provision` writes both
   keys; `BOX_CRONS_ONLY=<row>` installs one row without the role.

The first source tick after step 1 publishes; each replica takes it within
`every_min`, and a renewal on any box reaches the others the same way.
The ssh copy of the home box's login (`SPOOL_LOGIN_PEERS`) stays until the
owner drops it.

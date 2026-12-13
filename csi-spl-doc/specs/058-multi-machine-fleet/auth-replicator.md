# 058 add-on: the Auth Replicator

Status: **v1 built (SPL-7854), switched off until an owner or admin trusts a
box.** Epic SPL-2398. Owner HUM-10, t1 4c62d073:

- c5eeae69: "We need an API endpoint which a client on a trusted machine to
  the cluster can call and fetch the auth for Claude code"
- dcd766ae: "each time I update the Claude Code on the TAK box, it should
  also update the value for that endpoint"
- 63d8d654: "It should be called Auth Replicator"
- 2ab64983: "perform the call to the API every 30 minutes, and it will update
  the Claude Code auth on the machine which is running the auth replicator"

Decided by the orchestrator for v1 (c-001, msg 64398de6): one way only (the
source publishes, the replicas fetch on the poll), the hub holds ciphertext
only, no push frame, no write-back. Still the owner's: what happens when a
replica's own `claude` renews the token (refresh-token rotation, Q1 of the
first report), trusting the first box in prd, and dropping the ssh peer path
of the home box's login copy.

## 1. Why the hub

The third box sits behind a home NAT and the home box is NATed too, so no ssh
path joins them ([third-box-tunnel-plan.md](third-box-tunnel-plan.md)), and the
owner rejected a mesh. Every box already reaches the hub outbound and is
known to it by the key it pinned at join. The hub therefore carries the
sign-in, without ever being able to read it.

## 2. How it works

| who | what |
|---|---|
| the **source** box (the one that renews the login: the home box) | `do_spl_auth_replica_publish`, cron row `auth-replica-pub` every 5 min (role `home`): when its agent login changed (a renewal, or the owner's own `/login`) or the trusted replicas changed, and the login probes ok, it copies the cnf login files (`env.box.agent_cred_sync.claude.main`) into a 0700 tmpfs directory and runs `spool auth-replica publish`, which seals them with **age to the desk recipients of the trusted replicas** and sends only the ciphertext |
| the hub | keeps the newest sealed copy per workspace and kind (rdb 0379), the trusted boxes, and an audit row per publish, fetch, trust and revoke |
| a **replica** box | `do_spl_auth_replicator`, cron row `auth-replicator` every 5 min (role `login-replica`), acting every `env.box.auth_replicator.every_min` minutes (cnf, 30): `spool auth-replica fetch` opens the copy with the box's desk key into a 0700 tmpfs directory; `do_spl_agent_cred_sync` then copies it in with all its guards |

Both talk to the hub as the box's fleet desk (box.env `SPOOL_FLEET_ENV`,
`SPOOL_FLEET_TENANT`, the desk id), on a one-shot session signed by the
desk's pinned key: the hub knows the box from its key, never from what a
frame says.

The replica's copy keeps every guard of the ssh copy: newer only (the token
expiry), a main login is never written with another account label, each file
through a temp file and a rename as the agent user, mode 600, the old file
kept as `.bak-cred-<UTC>`, then a headless `claude -p` proof, and the old
files put back when the proof fails. Running agents keep working; it is the
same file swap as before.

### 2.1 The box lane ops (`wire/auth_replica.go`)

| op | caller | answer | refusals |
|---|---|---|---|
| `auth_replica_recipients {kind}` | the live source | the live replicas' desk recipients by box, the boxes with no desk key (`unenrolled`), the recipients the stored copy is sealed to | `untrusted`, `revoked`, `not_source` |
| `auth_replica_put {kind, sealed, recipients, account_label, expires_at}` | the live source | `{kind, published_at}` | the above; `recipients_changed` when a recipient is no live replica's current desk key; `bad_frame` (not armored age, over 256 KiB, more than 64 recipients) |
| `auth_replica_get {kind}` | a live replica | `{kind, sealed, account_label, expires_at, published_at}` | `untrusted` (never trusted, or another workspace's box), `revoked`, `not_replica`, `stale_key` (the pin has no desk key, or the copy is not sealed to its current one: the source re-seals at its next tick), `no_blob` |

### 2.2 The owner routes

| route | does |
|---|---|
| `GET /v1/auth-replica` | the trusted boxes (role, by whom, when, revoked, whether the pin holds a desk key), the stored copies (account label, expiry, by which box, how many replicas: never the ciphertext), the newest 50 audit rows |
| `PUT /v1/auth-replica/boxes/{box}` `{"role": "source"\|"replica"}` | trust a live pin of the workspace; one live source per workspace (`409 source_taken`); a revoked trust is renewed |
| `DELETE /v1/auth-replica/boxes/{box}` | revoke: the box's next fetch is refused, and the source's next seal leaves its key out |

Who: `vendor_logins.manage` (biz owner, admin), never under act-as, never an
operator-made manager no confirmed one has confirmed: the sign-in relay's rule.

### 2.3 What never leaves the boxes in the clear

No table, log line, error, response header or audit row holds a byte of the
sign-in: the hub stores age ciphertext, the routes answer labels and times,
the actions print sha prefixes, labels, box ids and times. Tests:
`internal/hub/auth_replica_test.go` (`TestAuthReplicaNeverLeaks` searches the
hub log, every owner route's body and headers, a refusal and, on Postgres,
every table of the schema) and `csi-spl-orc/src/bash/tests/spl-auth-replica.tst.sh`.

## 3. Switching it on (the owner's go)

Nothing replicates until a box is trusted. With the owner's go, an admin of
the fleet workspace:

1. `PUT /v1/auth-replica/boxes/<home box desk id>` `{"role":"source"}`;
2. `PUT /v1/auth-replica/boxes/<replica desk id>` `{"role":"replica"}` per
   replica; the replica must be joined (pinned, with a desk key);
3. `BOX_CRONS_ROLES` names `home` on the source and `login-replica` on each
   replica, then `do_install_box_crons` there.

The first source tick after step 2 publishes; each replica takes it within
`every_min`. The ssh copy of the home box's login (`SPOOL_LOGIN_PEERS`) stays
until the owner drops it.

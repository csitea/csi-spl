# grok login sync: one renewing box, replicas without a renewal token

Add-on to [spec 060](spec.md), the grok sibling of
[agy-login-sync.md](agy-login-sync.md). Issue SPL-7971, epic SPL-2398.

The owner wants every such setup in csi-spl, provisioned by a script. Until
this row, one box copied the grok login from the renewing box with a hand
cron and a temporary cnf row (2026-12-14). This page is what replaces it.

## 1. Which file is a grok login

`.grok/auth.json` under the agent user's home: a JSON map of logins, each
with its access token, its `expires_at` (an ISO time) and its renewal token
`refresh_token`. Read by key only, never by value.

One box renews the login, and every other box holds a **replica**: the same
login with every renewal token taken out, so no other box can renew it and
two boxes never renew the same login against each other (the design of the
hand copy this row replaces, c-004 msg 83cb24b6; not measured here whether
grok rotates its renewal token). A replica works until its access token
expires (about 6 h after the last renewal, the same message) and then needs
the next copy.

## 2. The cnf

`csi-spl-cnf/csi-spl/all.env.yaml`, `env.box.agent_cred_sync.grok.main`:

| key | value | meaning |
|---|---|---|
| `files` | `.grok/auth.json` | the login |
| `expiry` | `[.[].expires_at] \| max` | newer only: copied when the source expires later |
| `replica` | `true` | the target is a replica: the `renewal` field is taken out of file 1 on the source box, before the file leaves it |
| `renewal` | `refresh_token` | the field that is taken out, at any depth |
| `proof` | `grok` | `grok -p` once on the target after the copy |

What `do_spl_agent_cred_sync` does with `replica: true` (guard 1c of its
header):

- The sha it compares and copies is the one of the replica form, so a
  target that holds the replica is `up to date`. A renewal on the source
  (a later `expires_at`) is copied again.
- The target's file is checked for its own renewal token first. A target
  that has one has signed in itself, so the copy is REFUSED (exit 2) and
  the file stays as it is: whether that box keeps its own sign-in is a
  person's call, not the cron's.
- The other guards are those of every vendor: temp + mv as the agent user,
  mode 600, the old file kept as `.bak-cred-<UTC>`, then `grok -p` on the
  target, and when that is not ok the old file is put back (exit 1).
- Nothing runs `grok login` or `grok logout`.

## 3. Who copies, and when

The row `grok-cred-sync` of `csi-spl-orc/cnf/box-crons/box-crons.manifest`,
every 10 minutes, runs `csi-spl-orc/src/bash/scripts/grok-cred-sync-cron.sh`.
`do_install_box_crons` installs it on every box. What a tick does depends on
the box's own box.env (`<tag>=<ssh dest>`):

| box.env key | set on | a tick |
|---|---|---|
| `SPOOL_GROK_LOGIN_PEERS=<tag>=<dest>,...` | the renewing box | pushes this box's login to each peer |
| `SPOOL_GROK_LOGIN_SOURCE=<tag>=<dest>` | a replica the renewing box cannot reach over ssh | pulls the source's login to this box |
| neither | every other box | runs nothing, logs nothing |

`SPOOL_LOGIN_PEERS` (the claude and agy refresher's list) is not read: grok's
renewing box is its own. Every 10 minutes is enough for a login that lives
about 6 h, and keeps the row out of the CPU guard's every-minute shed list.

## 4. How to check it

- The last ticks: `tail -n 5 <var dir>/grok-cred-sync/cron.log` (the var dir
  is `SPL_VAR_APP_DIR`). A line is
  `cred-sync[grok main <source> -> <target>]: up to date (<sha12>)`, or
  `copied <sha12> (the renewal token taken out), expires <UTC>; the grok -p proof is ok`.
- The row is installed: `crontab -l | grep -c 'csi-spl:box-cron:grok-cred-sync'` -> 1.
- A plan by hand, from either box:
  `cd csi-spl-orc && CRED_VENDOR=grok CRED_SRC_BOX=<source tag> CRED_DST_BOX=<target tag> ./run -a do_spl_agent_cred_sync`
  (a dry run unless `DRY_RUN=0`).

The output names sha prefixes and expiries only, never a token.

## 5. Moving a box from the hand copy to the row

On the box that ran the hand copy, after the row has landed:

1. Remove the hand cron line and its script; the temporary cnf row lived in
   a temp file only.
2. Set `SPOOL_GROK_LOGIN_SOURCE=<source tag>=<ssh dest>` in its box.env (or
   `SPOOL_GROK_LOGIN_PEERS` on the source, when it reaches this box).
3. `cd csi-spl-orc && DRY_RUN=0 ./run -a do_install_box_crons`, then read
   back `crontab -l` and the first line of the cron log.

## 6. Tests

`csi-spl-orc/src/bash/tests/spl-agent-cred-sync.tst.sh`, on fake logins:
case 16 (a newer source is copied with every renewal token taken out; the
same login is up to date and an older one copies nothing; a failed proof
puts the old login back; a target with its own renewal token is REFUSED; no
call is `grok login` or `grok logout`), case 17 (the cron: push per peer,
pull from the source, nothing with neither), and case 9 (two cred-sync rows,
agy and grok, none for claude). Red controls: the strip taken out fails 16a,
the own-login refusal taken out fails 16d, the restore taken out fails 16c.
`csi-spl-orc/src/bash/tests/install-box-crons.tst.sh` checks that the row
installs.

| version | date | change |
|---|---|---|
| 1.0 | 2026-12-14 | the grok replica login sync: cnf row, the 10-min cron, push or pull (SPL-7971) |

# Auth portability: how an agent CLI login moves between the fleet's boxes

Issue SPL-8068, epic SPL-2398, [spec 060](../../specs/060-role-rotation/spec.md).
Owner HUM-10, 2026-12-13: "we should have this documented in the md docs, the
whole auth 'portability' setup for the feature should be documented".

A person signs in once, on one box. Code then carries that login to the other
boxes, so the agents there work without a second sign-in. This page shows every
path in one place: what runs it, which box is the source, and what happens when
that box is down. The design and the reasons stay in the page each section
links.

## 1. The boxes and the words

| word | means |
|---|---|
| home box | where the owner signs in. It is behind NAT and reaches the satellite over ssh |
| satellite | the cloud VM. The other two boxes ssh to it; no copy relies on it reaching them |
| third box | a box behind another home NAT. It reaches the satellite over ssh |
| agent user | the OS user the agents run as, box.env `SPOOL_AGENT_USER`. Every login below is this user's |
| box user | the OS user whose crontab runs the copies and whose ssh key reaches the other box |
| `<home>`, `<sat>`, `<third>` | the boxes' tags, box.env `SPOOL_BOX_TAG` |
| `<state>` | the box's state folder, `SPL_VAR_APP_DIR` |

box.env is `$SPOOL_ROOT/box.env`. Cron rows are rows of
`csi-spl-orc/cnf/box-crons/box-crons.manifest`, installed by
`do_install_box_crons`. Every `./run` command below runs in `csi-spl-orc`
unless it says otherwise, and is a dry run unless `DRY_RUN=0`.

```text
            ssh push, every minute               ssh pull, every 15 min
            (claude, agy)                        (claude, agy; grok every 30)
 home box ---------------------------> satellite <--------------------- third box
     |                                     |                                |
     +------------- the hub: the Auth Replicator (claude, sealed) ----------+
                    every trusted box publishes and fetches
```

## 2. What every copy keeps to

- **Newer only.** A login is copied when its token expires later than the
  target's. The sections name the exceptions.
- **No half-written file.** Each file goes to a temp file, then `mv`, as the
  agent user, mode 600. The old one stays beside it as `.bak-<copy>-<UTC>`.
- **No content in an output.** Logs show the first 12 characters of a sha256,
  an account label (`acct-` and 8 characters) and times.

Two guards are not on every path:

| guard | `do_spl_agent_cred_sync`, agy, the Auth Replicator | the every-minute claude push (3.1) |
|---|---|---|
| the account | a claude main login of another account is refused (agy and grok have no such check) | not compared: two boxes on accounts of their own must not be in `SPOOL_LOGIN_PEERS` |
| the proof | one headless prompt on the target after the copy; not ok = the old files are put back | the login must work on the box it comes from; the target is not probed after the copy |

A box that loses its source keeps the login it has. How long that login works
depends on who can renew it:

- **The satellite** holds the whole login and renews it itself, so it goes on
  without the home box.
- **The third box** holds claude and grok without the renewal (refresh) token
  (3.3, 8). Its login ends when the access token does: for claude about 8 hours
  after the last renewal on the satellite.

While a box's CPU guard sheds load, the every-minute rows `agent-login-check`
and `agy-cred-sync` skip their ticks ([cron-no-stack.md](cron-no-stack.md)
section 4).

## 3. claude

### 3.1 The main login: the every-minute push

| | |
|---|---|
| action | `do_spl_agent_login_check` |
| cron row | `agent-login-check`, every minute, on every box |
| peers | on the one refresher only: cnf `env.box.login_check.peers`; box.env `SPOOL_LOGIN_PEERS=<tag>=<ssh dest>,...` overrides it and `none` means no peer ([spec 058 section 11.3](../../specs/058-multi-machine-fleet/spec.md)) |
| direction | home box -> satellite. A pull back in two cases, below |
| source | the box that names peers: the home box |
| file | `~/.claude/.credentials.json` |

Every box runs the row, to probe its own login and to repair stuck agents. Only
the box that names peers copies. It pushes when its login differs from the
peer's, expires later and works here. It pulls the peer's login, at most once a
tick, when that one works there and either its own is expired or the peer's is
newer.

It also renews early: when its login has less than 20 minutes left
(`LOGIN_RENEW_LEAD_MIN`, 0 = off), the tick first renews it in a throwaway
folder, then pushes it at once. The satellite then has the new login before its
own claude would try to renew the old one. It holds the CLI's own refresh lock
meanwhile, so no running claude uses the same renewal token. A try that may have
used that token is the only one for its login: when it fails the tick warns, and
claude renews the login itself as before. One that did not use it is repeated
each minute.

**The home box is down:** nothing is pushed; the satellite keeps its login and
renews it. Back up, the home box finds the newer login on the satellite and
pulls it. **The satellite is down:** the tick warns `no credential to compare`
and the home box is not affected. A login with less than 60 minutes left that
nobody renewed is an early warning to the dispatch lease holder, on any box.

Detail: [claude-account-failover.md](../../specs/060-role-rotation/claude-account-failover.md)
section 4.3; the early renewal:
[spec 058](../../specs/058-multi-machine-fleet/spec.md) section 9.

### 3.2 The second folder (the login2 slot)

The agent user's second config folder, `~/.claude-2` (`CLAUDE2_CONFIG_DIR`),
holds a backup account for new seats when the main one is at its limit.

| | |
|---|---|
| action | `do_spl_agent_login2_sync` (`do_spl_agent_cred_sync` with `CRED_VENDOR=claude CRED_SLOT=2` and no box) |
| cron row | `login2-sync`, every 5 minutes. With a peer source the login check's tick runs it every minute too |
| box.env | `SPOOL_LOGIN2_PEER=<tag>=<ssh dest>`, else `SPOOL_LOGIN2_SRC=<folder>`. The peer wins; neither = one WARN line and no copy |

| source | direction | the source is down |
|---|---|---|
| `SPOOL_LOGIN2_SRC`: the box user's own Claude folder | one way, inside one box | no other box is involved |
| `SPOOL_LOGIN2_PEER`: the other box's main login | both ways, driven by the box that can ssh: each box's second folder gets the other's account. A newer copy of the same account goes back into the lender's main login when it works | a WARN, nothing copied; the second folder keeps the last copy |

A peer named in both `SPOOL_LOGIN_PEERS` and `SPOOL_LOGIN2_PEER` is refused: the
push of 3.1 would overwrite that box's own account. New seats move to the
second folder on their own only with cnf `env.box.claude_login_pool.enabled`,
which is `false`. Another account in a second folder is stale and is replaced at
once, newer or not.

### 3.3 The third box: its own pull

Two lines of the box user's crontab there, not rows of this repo, run
`do_spl_agent_cred_sync` (section 4) from the satellite to the box itself (read
on the box, 2026-12-15):

- every 15 minutes, the line tagged `csi-spl:<third>-login-pull`: claude, then agy;
- every 30 minutes, the box's own script `claude-login-sync`: the same claude
  copy, after which it removes the renewal token from the copy. Then only the
  satellite renews the shared login: a second box that renews it can sign the
  satellite out. When under 32 minutes are left it tries again every 2 minutes,
  for up to 26 minutes.

**The satellite is down:** the copy is `REFUSED ... (unreachable)`. The third box
works until its access token expires, then its claude agents stop until the
satellite is back or a person signs in on the box. **The home box is down:** the
pull goes on, from the satellite's login.

## 4. One copy by hand: `do_spl_agent_cred_sync`

It copies one vendor's login in one direction, when someone runs it. The agy
push, the third box's pulls and the Auth Replicator all use it.

| | |
|---|---|
| cron row | none of its own |
| vendors | `agy`, `claude`, `grok`: the keys of cnf `env.box.agent_cred_sync` (`csi-spl-cnf/csi-spl/all.env.yaml`), which names each login's files, expiry and proof |
| direction | `CRED_SRC_BOX` -> `CRED_DST_BOX`. One of them is the box you run it on |
| box.env | the other box's ssh destination: `SPOOL_LOGIN_PEERS` or `SPOOL_LOGIN2_PEER`, or `CRED_PEERS=<tag>=<ssh dest>` on the command |
| run it as | the box user, whose ssh key reaches the other box |

```bash
CRED_VENDOR=claude CRED_SRC_BOX=<sat> CRED_DST_BOX=<third> CRED_PEERS=<sat>=<ssh dest> ./run -a do_spl_agent_cred_sync
```

In order: compare the expiries, keep the old files as `.bak-cred-<UTC>`, copy,
then run one headless prompt on the target. A failed proof puts the old files
back (exit 1).

**The source is down**, or a login cannot be read: `REFUSED`, exit 2, nothing
copied. To replace a main claude login with another account, the owner's
message id goes in `CRED_REPLACE_ACCOUNT`.

## 5. Setting a box up: `do_spl_box_login_provision`

It writes the box.env keys of 3.1 from cnf, then runs `do_install_box_crons`. It
copies no login and needs no other box.

| box.env key | from cnf | on which box |
|---|---|---|
| `SPOOL_AGENT_USER` | `env.steps.060-gcp-vm-satellite.box_agent_user` | every box |
| `BOX_CRONS_ROLES` | its present roles, `login-replica` when the cnf trusts the box, plus `BOX_PROV_ROLES_ADD` | every box; a role is added, never removed |
| `SPOOL_LOGIN_PEERS` | `env.box.login_check.peers` (`prd.env.yaml`) without the box itself | only a box whose roles name `env.box.login_check.refresher_role` (`home`) |

```bash
BOX_PROV_ROLES_ADD=home ./run -a do_spl_box_login_provision
```

Run it again at any time: a key that is right stays as it is, and a changed
box.env is backed up first. A box that is not the refresher but names peers is
kept as it is, with a WARN: two refreshers race.

## 6. claude through the hub: the Auth Replicator

For boxes that cannot ssh to each other. The hub carries the login sealed (age)
to the other trusted boxes' keys and cannot read it.

| | publish | fetch |
|---|---|---|
| action | `do_spl_auth_replica_publish` | `do_spl_auth_replicator` |
| cron row | `auth-replica-pub`, every 5 minutes | `auth-replicator`, every 5 minutes; it acts every `env.box.auth_replicator.every_min` (30) |
| direction | box -> hub, when the login here changed and works | hub -> box, through `do_spl_agent_cred_sync` and its guards |

- **box.env:** `SPOOL_AGENT_USER`, `SPOOL_BOX_TAG`, `SPOOL_FLEET_ENV`,
  `SPOOL_FLEET_TENANT`, and `BOX_CRONS_ROLES` with `home` (the source) or
  `login-replica` (a replica). A box the cnf
  trusts (`env.box.auth_replicator.trust`) has `login-replica` without naming
  it; a box with neither role does not get the rows.
- **Both ways:** every trusted box publishes and fetches. A replica may only
  send back a renewal of the stored account. Only the source may change the
  account.
- **Trusted pins:** nothing is copied until a box is trusted. The trusted boxes
  are cnf `env.box.auth_replicator.trust`, per env. With the owner's go,
  `ENV=<env> AUTH_REPLICA_OP=trust TRUST_BY=HUM-<n> DRY_RUN=0 ./run -a do_spl_auth_replica_trust`
  applies them; each must be a live pin of the workspace.
- **A member's PC the owner trusts** runs the same two rows; its setup, step by
  step, and the way back:
  [auth-replicator.md](../../specs/058-multi-machine-fleet/auth-replicator.md) section 3.1.
- **Revoke:** `AUTH_REPLICA_OP=revoke AUTH_REPLICA_BOX=<desk>` in the same
  action. The box's next fetch and publish are refused and the next seal leaves
  its key out. It does not remove the login the box already holds: to end that
  one, sign out or change the account at the vendor.
- **Audit:** the hub keeps one row per publish (a refused one too), fetch, trust
  and revoke. `AUTH_REPLICA_OP=list`, or `GET /v1/auth-replica` for an owner or
  admin, shows the trusted boxes and the stored copy's label and times, never
  the copy.

**The source box is down:** the replicas go on fetching the copy the hub holds,
and a replica that renews the login publishes it for the others. A new account
waits for the source. **The hub is down:** the fetch fails, the box keeps its
login, and the next tick tries again.

The ssh push of 3.1 stays until the owner drops it. Both may run at once: each
copies only a newer login. Detail:
[auth-replicator.md](../../specs/058-multi-machine-fleet/auth-replicator.md).

## 7. agy

| | home box -> satellite | satellite -> third box |
|---|---|---|
| runs | `agy-cred-sync-cron.sh`, which calls `do_spl_agent_cred_sync` with `CRED_VENDOR=agy` | the same action, as a pull |
| cron row | `agy-cred-sync`, every minute. On every box, but it does nothing where box.env names no peers | the third box's own crontab line (3.3), every 15 minutes, after claude |
| box.env | `SPOOL_LOGIN_PEERS`, the same key as 3.1 | none: the line names the satellite in `CRED_PEERS` |
| source | the home box | the satellite |
| the source is down | the satellite keeps its login and renews it | `REFUSED ... (unreachable)`; the third box keeps the whole login it last copied |

The login is the token file
`~/.gemini/antigravity-cli/antigravity-oauth-token-unified` and the empty marker
`~/.gemini/antigravity-unified-session`: the token without the marker is no
login, so the copy makes the marker. A box with an older sign-in has two other
files, which cnf lists as `legacy`. Detail:
[agy-login-sync.md](../../specs/060-role-rotation/agy-login-sync.md).

## 8. grok and the other CLIs

**grok** is `~/.grok/auth.json`, copied by `do_spl_agent_cred_sync` with
`CRED_VENDOR=grok`. The repo row `grok-cred-sync` pushes it, newer only, to each tag in `SPOOL_LOGIN_PEERS` (SPL-8611).
On the third box the box user's own script `grok-login-sync` pulls it
from the satellite every 30 minutes and then removes the renewal token, as for
claude. A grok login made on the third box itself is never overwritten. (The
plan to run it in the 15-minute line, after agy, was not in that crontab on
2026-12-15.)

**The satellite is down:** the third box's grok works until its access token
expires. Detail:
[grok-login-sync.md](../../specs/060-role-rotation/grok-login-sync.md).

**Mistral** and **Codex** have no copy path: each box gets its own, with
`do_set_mistral_key`, and with `codex login --device-auth` or
`do_set_codex_key`.

## 9. The GitHub login on a new box

Two things, both set up once, by hand. No cron renews them and no `./run` action
does the copy.

**The `gh` login**, for `gh` and https git. The owner ordered a copy from the
satellite (t1 1ae1ecaf, msg 62ffeeee: "scp the auth files for this account").
The file is the agent user's `~/.config/gh/hosts.yml`, mode 600, so a plain
`scp` as another ssh user cannot read it. One read as the satellite's agent
user, straight into a file, does. On the new box, as its agent user:

```bash
umask 077; mkdir -p ~/.config/gh
[ ! -e ~/.config/gh/hosts.yml ] || cp -p ~/.config/gh/hosts.yml ~/.config/gh/hosts.yml.bak-$(date -u +%Y%m%dT%H%M%SZ)
ssh <ssh dest> 'sudo -n -u <agent user> cat <agent home>/.config/gh/hosts.yml' > ~/.config/gh/hosts.yml.new &&
  test -s ~/.config/gh/hosts.yml.new && mv ~/.config/gh/hosts.yml.new ~/.config/gh/hosts.yml
gh auth status && gh auth setup-git
```

When the agent user has no ssh key to the satellite, the box user runs the
`ssh` and pipes it into the agent user's file. Never `cat` the file, and never
use `tee` or `ssh -v` here. Ask the owner before each new box: the copy gives
the agents there everything that login may do on GitHub.

This copy is the exception. The standing rule is one fine-grained token per box
([secret-rotation.md](secret-rotation.md) section 5.2), so
`do_gh_box_token_check` fails on a box that has only the copy.

**A deploy key**, for pushes to this one repository. It is not copied: each box
makes its own, and the private half never leaves it.

1. `ssh-keygen -t ed25519 -f ~/.ssh/<key file>`, as the agent user.
2. The owner adds the `.pub` file in the repository's settings, Deploy keys,
   with write access.
3. `~/.ssh/config` gets a `Host <alias>` with `HostName github.com`, `User git`,
   `IdentityFile ~/.ssh/<key file>` and `IdentitiesOnly yes`.
4. `git remote set-url --push origin git@<alias>:csitea/csi-spl`, once per
   checkout (its worktrees share it).

**The satellite is down:** nothing changes on a box that is set up. A token
revoked or replaced on GitHub ends every copy of it, and no path brings the new
one: copy it again. The deploy key depends on no other box.

## 10. The table: each CLI on each box

The check commands copy nothing. Those that name `<state>` read the last ticks
of a cron row.

| CLI | box | source | copy path | check, on that box |
|---|---|---|---|---|
| claude, main | home box | the owner's sign-in; a newer login of the satellite | 3.1 (pull) | `tail -n 3 <state>/agent-login-check/cron.log`: `probe=ok` |
| claude, main | satellite | home box | 3.1 (push) | the same: `probe=ok` |
| claude, main | third box | satellite | 3.3 (its own pull) | the same: `probe=ok` |
| claude, main | any trusted box | the hub's newest copy | 6 | `tail -n 3 <state>/auth-replica/replicator.log <state>/auth-replica/publish.log` |
| claude, second folder | home box, satellite | a folder of the box user, or the other box | 3.2 | `./run -a do_spl_agent_login2_sync`: `up to date` |
| claude, second folder | third box | none set up | none | the same: `WARN no source set` |
| agy | home box | the owner's sign-in | none | `~/.local/bin/agy -p "Reply with the single word ok."`, as the agent user |
| agy | satellite | home box | 7 (push) | the same; on the home box `tail -n 3 <state>/agy-cred-sync/cron.log` |
| agy | third box | satellite | 7 (its own pull) | the same; the log its crontab line names |
| grok | home box, satellite | a sign-in there | none, or 4 by hand | `grok -p "Reply with the single word ok."`, as the agent user |
| grok | third box | satellite | 8 (its own pull) | the same |
| Mistral, Codex | every box | its own key or sign-in | none | the CLI's own headless prompt |
| `gh` | home box, satellite | the box's own token | none | `gh auth status` |
| `gh` | third box | satellite | 9 (once, by hand) | `gh auth status` |
| git push | a box with a deploy key | its own key | none | `git ls-remote "$(git remote get-url --push origin)" HEAD`: the key is accepted |

| version | date | change |
|---|---|---|
| 1.0 | 2026-12-15 | every login path in one page (SPL-8068) |

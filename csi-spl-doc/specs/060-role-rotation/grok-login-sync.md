# grok login sync: the same copy as agy and claude

Add-on to [spec 060](spec.md), next to [agy-login-sync.md](agy-login-sync.md)
and [claude-account-failover.md](claude-account-failover.md) section 4.3.
Issue SPL-8037, epic SPL-2398.

Owner HUM-10, 2026-12-15, t1 7197b895 (the third box's login pull): "than
replicate the same setup for the agy agent" (msg 53d38de0), "separate control
execution path - separate functions - the same cron" (msg ee46f647), "and at
last for the grok" (msg 099d4457).

## 1. The login

grok keeps its login in one file of the agent user, `~/.grok/auth.json`: a
JSON object with one entry per signed-in account, keyed
`https://auth.x.ai::<id>`. Each entry holds the API key, a refresh token,
`create_time` and `expires_at`, both ISO times with nanoseconds. Measured
2026-12-15 on the agent user's file (key names and value shapes only):
`expires_at` was 14 minutes ahead, an access token that grok refreshes itself.

## 2. The cnf

`csi-spl-cnf/csi-spl/all.env.yaml`, `env.box.agent_cred_sync.grok.main`:

| key | value | meaning |
|---|---|---|
| `files` | `.grok/auth.json` | the login, one file |
| `expiry` | `[.[] \| .expires_at? \| strings] \| max` | newer only: copied when the source's latest `expires_at` is later than the target's |
| `proof` | `grok` | `grok -p` once on the target after the copy; not ok = the old file put back |

No code change was needed: `agent-login-cred.sh fstat` already reads an ISO
expiry (`date -d`), and the copy, the 600 mode, the `.bak-cred-<UTC>` and the
roll back are those of every vendor (`do_spl_agent_cred_sync`).

## 3. Who pulls, and when

The third box's one box-user cron line (every 15
minutes) pulls from sat: claude, then agy, then grok, each a separate
`do_spl_agent_cred_sync` call joined by `;`, so one vendor's failure does not
stop the next. The grok step:

`env CRED_VENDOR=grok CRED_SRC_BOX=sat CRED_DST_BOX=<its tag> DRY_RUN=0 ./run -a do_spl_agent_cred_sync >> <its grok log> 2>&1`

That box's crontab is its own, not a row of this repo. This repo's row
`grok-cred-sync` pushes to `SPOOL_LOGIN_PEERS`, newer only, the same way
the agy row does (SPL-8611). The third box's own crontab is unchanged.

## 4. Tests

`csi-spl-orc/src/bash/tests/spl-agent-cred-sync.tst.sh` case 16: a fixture
`auth.json` (one account key, ISO times with nanoseconds); a newer source is
copied (600, `.bak-cred` kept, the account key kept) and proven with `grok -p`
on the target; an older one copies nothing; the same file is up to date. Each
has a red control. Case 5 also checks no output names the account key or the
file.

| version | date | change |
|---|---|---|
| 1.0 | 2026-12-15 | grok joins the login copy: cnf, the pull step, tests (SPL-8037) |
| 1.1 | 2026-12-19 | the repo row grok-cred-sync pushes to SPOOL_LOGIN_PEERS (SPL-8611). The third box's own crontab is unchanged |

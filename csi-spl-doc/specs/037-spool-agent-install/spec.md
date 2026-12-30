# Feature Specification: Installable Spool Agent Harness

**Feature ID**: `037-spool-agent-install` · **Milestone**: M3 · **Status**: Partial
**Created**: 2026-09-25 · **Lane**: spool-installer (CLE-34966)
**Authority**: this file for the behaviour and its rules; `tasks.md` for what is
built, with the sha and the check for each item. Status vocabulary:
`../README.md` §2.3.

Builds on `036-spool-terminal-mirror` (the `spool-agent` wrapper and the mirror
hooks), `028-spool-terminal-delivery` (the desk seat that types a human's DM
into the pane) and `012-spool-box-api` (the box key and its pin).

## The owner's request, verbatim (2026-09-25)

> could we make some kind of agent-client harness which will wrapp all ofthose so that whenever the user starts claude with that wrapper , this will be the behaviour
> we must make it "installable" , so that whenever another user with claude code or grok or agy runs our install script , they will get installed with the latest grok , agy or claude code installed including our harness , provided they have bash and git
> and yes add this command as well

"This command" is `spool-agent`, on the user's PATH.

## Use

Clone the repo as the user who will run the agents, then:

```bash
SPOOL_HUB_URL=<the hub URL> bash csi-spl-orc/src/bash/features/spool-install/install.sh --cli claude,grok --tenant <slug>
```

Then, inside tmux: `spool-agent claude`. `--dry-run` prints the plan;
`--no-seat` installs without a hub; `--update` pulls the clone first.

## Decisions

- **Where it lives.** `csi-spl-orc/src/bash/features/spool-install/install.sh`,
  next to the `spawn-agents` feature it installs. It runs FROM a clone: the
  harness scripts, the cnf the desk actions read, and the `spool` sources are
  all the checkout itself, so nothing is copied and `--update` is a
  `git pull --ff-only`. No repo URL is baked into any file.
- **"bash and git" means bash, git and the base tools every Linux or macOS box
  already has**: curl or wget (every vendor installer needs one), tar,
  python3 (the mirror hook, the settings merge), perl (`./run`), flock and
  setsid (util-linux; the desk sidecar), and tmux to seat an agent. A missing
  one is NAMED with the package line; the installer never runs sudo. That is
  the only place root is ever needed, and it is the user's to run.
- **The vendor CLIs** come from each vendor's own documented installer, which
  installs or updates to the latest release: `https://claude.ai/install.sh`,
  `https://x.ai/cli/install.sh` (with `GROK_BIN_DIR=<prefix>/bin`),
  `https://antigravity.google/cli/install.sh`. agy's installer stops when agy
  exists, so an installed agy runs `agy update`, its documented path. Each URL
  can be pointed at a mirror (`SPOOL_INSTALL_URL_CLAUDE` / `_GROK` / `_AGY`).
  Measured 2026-09-25: all three answer 200 with a shell script.
- **The spool binary is BUILT, not downloaded.** No prebuilt binary is
  published (`gh release list -R csitea/csi-spl` -> empty, 2026-09-25), and
  `do_spl_desk_up` rebuilds `spool` on every run (`spl_host_spool`) with the
  offline `build.sh` - so Go is needed on the box anyway. When no Go at least
  as new as `go.mod` is found, the latest Go from `go.dev` goes to
  `<prefix>/share/spool-agent/tools/go` (no sudo); likewise yq v4 (the desk
  actions read the cnf with it). The first build fetches the Go modules once
  through Go's default proxy; every later build is offline.
- **The mirror hooks go into `~/.claude/settings.json`** (claude reads it; grok
  reads it through its claude-compat hook scan). Any older `spool-mirror.py`
  entry is replaced, never added to (two copies post each prompt twice). The
  hook does nothing in a session with no agent id, so a plain `claude` is
  unaffected. `spool-agent` then adds no per-session copy (it already checks).
- **Git never pages for an agent** (`--fleet`, SPL-2432): `core.pager=cat` in
  the global git config of the agent user and the box user
  (`steps/y16-git-pager-off.sh`; both: `./run -a do_spl_git_pager_off_install`),
  since agy's shell has a tty and `git log` waited in less for 38 min.
- **The seat: no new auth flow.** The hub pins a box ONLY through
  `POST /v1/pins` signed by the tenant root key (`internal/hub/rest.go`
  `handlePin`); a 023 human key does not pin a box and no invite does. So
  (**DECIDED** with CLE-3496, 2026-09-25):
  1. with `ROOT_KEY_JSON` (the user is the tenant admin) the installer pins
     the box itself;
  2. without it the seat is **PENDING**: the box key is minted, the installer
     prints the ONE `spool hub-pin` line the tenant admin runs, and exits 0;
     re-running it asks the hub (`spool hub-sync`) and picks the pin up. The
     key is reused across re-runs, so the admin's line stays valid.
  A hub-side join token (an admin mints a one-time token in the web UI, the
  installer redeems it) is **OPEN**, relayed to the owner; not built without a go.
- **`SPOOL_HUB_URL` has no default** (repo rule) and must equal the cnf hub of
  `--env`: the desk actions run against the cnf hub, so a mismatch is refused.
- **The box id** defaults to `box-<user>-<host>` (unique per tenant); `--box`
  or `SPOOL_BOX` wins. `box-wui` is reserved.

## Requirements

- **FR-001** With bash, git and the base tools present, one run installs the
  chosen CLIs at their latest release, the toolchain, `spool`, the
  `spool-agent` command and the mirror hooks, without sudo.
- **FR-002** Re-running is safe: nothing already correct is downloaded or
  rewritten twice (the hooks stay one per event, the key stays one key).
- **FR-003** `--dry-run` prints every step and changes nothing (no download,
  no file under HOME).
- **FR-004** `spool-agent` runs this checkout's `spool-agent.sh` with the env,
  tenant and box from `~/.config/spool-agent/env` (0600); an option on its
  command line wins.
- **FR-005** A file at `<prefix>/bin/spool-agent` that the installer did not
  write is never overwritten (exit 7).
- **FR-006** The seat follows the two modes above; a PENDING seat exits 0 and
  prints the admin line; a failed seat exits 5 with the reason.
- **FR-007** No root key reaches an argv or a log: it goes through a 0600
  scratch file (`do_spl_desk_pin`, as `do_spl_desk_up` does).
- **FR-008** Adding a seat never restarts the box's live `hub-run` sidecar
  (SPL-3713): hub-run picks the new inbox up on its own rescan, so the box
  link and its ONLINE state in the WUI stay up while agents are seated one
  by one. A sidecar whose spool binary was rebuilt is restarted on the next
  RE-seat of an agent already on the box (the reconcile tick re-seats every
  agent); a `DESK_BOX_POKE` that differs from the live one restarts it on any
  call, because that flag is only read at exec. Both say why in the log.
- **FR-009** One line connects a member's computer (SPL-9882). Settings ->
  Agents (a new join token) and Settings -> Keys (Connect my computer) show the
  same complete line, built by one function (`myBoxLine`): it runs the site's
  `agent-install.sh` with the token in the environment, never in a URL. A token
  bound to no machine id makes a line with no `--box`; the installer then uses
  the name in `~/.spool/env`, else `box-<hostname>`. The API's `join_line` stays
  the short `spool join` line; the panel falls back to it only where the
  installer cannot run (a plain-http hub that is not localhost).
- **FR-010** A machine already seated on the workspace keeps its name
  (SPL-9882). Before it joins, `agent-install.sh` asks the hub, with each box
  key the machine holds, whether that seat is live (`spool box-presence`):
  - live: the name stays, the token is not used, the missing service and tools
    are added, and one line says so;
  - refused (`unpinned_box`, `bad_sig`: never joined, or revoked by an admin):
    the line joins as it says;
  - no answer: a seat the installer made itself (`~/.spool/seated`) is kept; a
    machine that `spool join` seated by hand stops with exit 4, so it never
    joins a second time under another name.

  A line for another workspace joins as before: on a machine whose claim names
  a workspace, `spool join` refuses before it calls the hub (one box = one
  workspace, spec 108 3.5), the token stays unused and the installer ends with
  exit 4; `~/.spool/env` already names the new workspace by then.

## Components

| path | role |
|---|---|
| `csi-spl-orc/src/bash/features/spool-install/install.sh` | the installer |
| `csi-spl-orc/src/bash/run/spl-desk-pin.func.sh` | `do_spl_desk_pin`: key + pin, modes self / admin / check |
| `csi-spl-orc/src/bash/features/spool-install/tests/test-install.sh` | hermetic suite (vendor installers, network, build, seat stubbed) |
| `csi-spl-orc/src/bash/tests/desk-pin.tst.sh` | the action's suite |
| `csi-spl-orc/src/bash/run/spl-desk-up.func.sh` | `do_spl_desk_up`: seat an agent, one `hub-run` sidecar per box (`spl_desk_sidecar_recycle`: when it restarts) |
| `csi-spl-orc/src/bash/tests/desk-up-seat-no-restart.tst.sh` | FR-008 on a sandbox desk: a new seat keeps the sidecar, a re-seat or a box-poke change restarts it |
| `csi-spl-wui/src/public/agent-install.sh` | the one-line installer of a member's computer (FR-009, FR-010); its suite is `csi-spl-orc/src/bash/tests/agent-install.tst.sh` |
| `csi-spl-wui/src/utils/my-box-install.mjs` | `myBoxLine`: the line both settings pages show |
| `csi-spl-orc/src/bash/tests/spool-install.tst.sh` | runs the installer suite in the orc CI job |

## Known limits

- agy is installed but `spool-agent` starts claude or grok only (036's
  wrapper); agy has no mirror hooks.
- `./run` writes its log under a dir derived from the checkout path; a user
  running a checkout owned by someone else hits a read-only log dir. The
  installer is meant to run from the user's own clone.

## Laptop box (SPL-6680)

A member's own Debian laptop runs fleet agents during her working hours, so
its hardware is used (owner HUM-10, topic 87573eb9, msgs 1b125e4e, 8c6f8e07,
9ab3bcea: "the interface for her ( and she does have sudo ) on her Debian
laptop , should be just oneliners , nothing else"; "the aim is to utilize the
hardware resources of her box for at least the working time of her").

Decided on the plan's form (cc2a02da, answers f0757e6f, 878ec53f, 85225ba1,
0dd2fe4f):

| # | question | answer |
|---|---|---|
| 1 | agent logins on the laptop | the laptop pulls the move box's Claude login over ssh, read-only (it is behind her home network: the move box cannot push) |
| 2 | working hours | she sets them in the install one-liner (`--hours "Mon-Fri 09:00-17:00"`) |
| 3 | agents at once | 4, until measured |
| 4 | which lanes | any lane the placer picks, inside her hours |
| 5 | end of her hours | she is asked whether to continue; no answer in 15 min, or Stop: the lanes move to the move box, `LAPTOP_MOVE_BOX` (`do_spl_lane_handover`). How she is asked is one switch: a desktop pop-up or a WUI form (the two readers answered differently) |
| 6 | secrets on the laptop | MIN: a GitHub push token only (`sudo spl-laptop-box github-token`, into the agents' user's gh login, stdin only); lanes that need a GCP key stay on the move box |
| 7 | she has root, so she can read the fleet login stored there | accepted (GO) |

Rules:

- **Her account is never used.** The agents run as their own OS user (no
  sudo, a locked password); her own Claude CLI, if any, is not touched.
- **Only one-liners.** Each step she runs is one line on the help page
  `csi-spl-doc/doc/help/laptop-box.md`; nothing is done on her machine by an
  agent, and no agent messages her.
- **No secret on a command line.** The join token is read from
  `SPOOL_JOIN_TOKEN` or asked without echo, and reaches the installer through
  a 0600 file that is removed at once.

| path | role |
|---|---|
| `csi-spl-orc/src/bash/run/spl-laptop-box-install.func.sh` | `do_spl_laptop_box_install`: packages, the agents' user, the spool root, box.env + `/etc/spl-laptop-box/laptop-box.env` (root's: hours, cap), then `install.sh --cli claude --fleet` as that user |
| `csi-spl-orc/lib/bash/funcs/spl-laptop-box.func.sh` | the hours window, the tag check, the cnf read (python3: no yq yet), the root plan, the token prompt |
| `csi-spl-orc/src/bash/tests/spl-laptop-box-install.tst.sh` | its suite (stubs only: no apt, user, sudo or hub) |
| `csi-spl-orc/src/bash/run/spl-laptop-box-tick.func.sh` | `do_spl_laptop_box_tick`, every 5 min as the agents' user (`spl-laptop-box-tick.timer`): in her hours the box takes lanes up to the cap; outside them (or off / stopped) no new lanes, and with lanes still running it asks her, waits for Continue (1 h) or moves every lane to `MOVE_BOX` (`do_spl_lane_handover`) on Stop or after 15 min unanswered |
| `csi-spl-orc/src/bash/features/laptop-box/laptop-box-ctl.sh` | her controls, installed root-owned as `/usr/local/bin/spl-laptop-box`: `status`, `stop` (today), `off`, `start`, `continue`, `sudo ... github-token` (the GitHub push token, question 6), `sudo ... remove` (refused while agents still run) |
| `csi-spl-orc/src/bash/features/laptop-box/laptop-box-ask.sh` | the desktop pop-up (5a = DSK), root-owned, in her own session every minute (a global user timer, `ConditionUser=<her>`): Continue 1 h / Stop |
| `csi-spl-orc/src/bash/tests/spl-laptop-box-tick.tst.sh` | the working day: hours, cap, the question, Continue, Stop, 15 min, a failed move, her controls, remove |

The markers live in `<spool root>/dispatch/laptop-box/` (group-writable by
the spool group, which she joins), so the controls need no sudo and run a
copy the agents' user cannot change.

Her hours and the `stopped` date are read in one zone, `LAPTOP_TZ` in
`laptop-box.env` (SPL-7985, spec 207 T08): the laptop's own at install, or
`--laptop-tz`. The tick and her controls both use it, whatever `TZ` their
process has. An older install has no such line and keeps the box's zone until
the install line runs again. A name that is no zone file (magic `TZif`;
`leapseconds` is a file of the zone folder too) is refused by the install
(exit 2), the tick and `spl-laptop-box stop` (exit 3), since `date` would
read it as UTC.

How she is asked is one switch, `LAPTOP_ASK` in `laptop-box.env` (install
`--laptop-ask`): `wui` (the default until the owner picks; HUM-24's answer)
posts the question as a new topic in `LAPTOP_ASK_CHANNEL`, as the box's desk
agent `LAPTOP_ASK_FROM`, tagging her (`LAPTOP_ASK_HUM`), with a poll form
(`(CON) Continue 1 h`, `(STP) Stop`), and reads her answer back from that
topic on each tick (only her reply counts); `dsk` (HUM-10's answer) leaves it
to the desktop pop-up. A `wui` box with no channel set asks no one and moves
the lanes after the wait.

The login pull (Q1 = PUL) needs only a read-only key on the move box. The
laptop's agents' user gets its own ssh key at install (its public line is
printed for the workspace admin); on the move box
`do_spl_laptop_box_login_grant` (the owner's go) adds ONE authorized_keys
line for it: `restrict` (no shell, pty or forwarding) and a forced command,
`laptop-login-serve.sh`, root-owned, that serves the read ops of
`agent-login-cred.sh` (stat, get, account) on the cnf's claude login files
only (`env.box.agent_cred_sync.claude.main`). On the laptop
`do_spl_laptop_box_login_pull` (`spl-laptop-box-login.timer`, every 15 min)
is `do_spl_agent_cred_sync` from the move box to this box through
`laptop-login-peer.sh`: newer only, account label, backup, the headless
proof. `revoke` removes the line. The key line is taken only as one
`ssh-ed25519` line: a newline or a carriage return in it is refused (a
second line would carry no marker, and `revoke` would never remove it), and
`LAPTOP_SERVE_LIB` only as an absolute plain path.

| path | role |
|---|---|
| `csi-spl-orc/src/bash/run/spl-laptop-box-login-grant.func.sh` | `do_spl_laptop_box_login_grant` (on the move box): grant / revoke the laptop's read-only line |
| `csi-spl-orc/src/bash/run/spl-laptop-box-login-pull.func.sh` | `do_spl_laptop_box_login_pull` (on the laptop): the newer-only pull |
| `csi-spl-orc/src/bash/features/laptop-box/laptop-login-serve.sh` | the key's forced command: read ops on the served files, everything else refused |
| `csi-spl-orc/src/bash/features/laptop-box/laptop-login-peer.sh` | the laptop's ssh for the sync's peer ops: plain words only |
| `csi-spl-orc/src/bash/tests/spl-laptop-box-login.tst.sh` | serve refusals, peer words, grant / regrant / revoke, the pull's wiring |

The lane move (owner HUM-10, form 1cf6af26 = A: a shell key to the move box
on her laptop, the same session resumes on the move box): the install makes a second key,
the move key; `LAPTOP_GRANT_CMD=grant-move` adds a plain authorized_keys
line for it on the move box, so `do_spl_lane_handover` can reach it as that
box's user (`HANDOVER_SSH` with the move key, `BOX_SSH_<BOX>` =
`LAPTOP_MOVE_SSH`) and resume each lane's session there. Anyone with root
on the laptop holds that shell: accepted by the owner. `revoke` removes both
lines. The handover needs the same checkout path on both boxes, so the
install line clones to the canonical path.

The fleet services (question 6 = MIN, so only those that need no GCP key):
the install ends, as the agents' user, with `do_spl_desk_install_service`
(the desk reconcile cron and its hub-run sidecar; `DESK_CRON_PROBE=0`, no
prd probe login on a laptop) and `do_spl_spawn_remote_install_cron` (the
cross-box spawn receiver). Their var log dir and their self-updating
checkout `<checkout>-desk-cron` (both as `spl_run_paths` derives them) are
made in the root plan, because their parents are root's. `install.sh` puts
yq and go under the agents' user's tools dir
(`~/.local/share/spool-agent/tools/{bin,go/bin}`) only, so that dir is on
the PATH of both systemd units and of the services step, and the step
writes `PATH=` and `DESK_CRON_PATH_EXTRA=` at the head of that user's
crontab (a cron job reads no profile). `sudo spl-laptop-box remove` takes
that crontab out and expires the account before it kills the user's
processes, so no cron job starts between the kill and `userdel`, and
fails when the user is still there after three tries. The GitHub push
token goes in with `sudo spl-laptop-box github-token`: read without echo
(or from stdin), handed to `gh auth login --with-token` as the agents' user
on stdin only (no `GH_TOKEN`, `GITHUB_TOKEN` or gh config dir of the
caller crosses over), then `gh auth setup-git`; no clear-text git credential store
(SPL-3761).

The install refuses a box without python3 (a minimal Debian image) before
it reads the cnf, and names the apt line.

Precondition: the move box's ssh must be reachable from her network (the
login pull and the lane move both use it). Behind a home NAT, where neither
box can be dialled, the install's `--mesh 1` (SPL-7797, owner poll c31bf185
= MESH) first puts the laptop on the fleet's mesh as a pulling box
(`do_spl_box_mesh_join MESH_ROLE=box`, before the timers are written), and
`--move-ssh` names the move box's mesh address; the move box joins with
`MESH_ROLE=src`. The mesh, its one-rule policy, the read-only check
(`do_spl_box_mesh_check`) and the undo:
[spec 058, third-box-tunnel-plan.md section 7](../058-multi-machine-fleet/third-box-tunnel-plan.md#7-built-spl-7797).
Without the mesh, opening the path (a firewall rule or IAP) is a separate
owner decision. The help
page with every one-liner: `csi-spl-doc/doc/help/laptop-box.md`.

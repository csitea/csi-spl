# Spec 192: log in, log out and renew each agent vendor's login on a workspace's boxes, from Settings, admins only

**Feature ID**: `192-agent-login-from-wui` · **Status**: Implemented v0.5
(Q-1..Q-5 answered by the owner, section 9; rows L0-L8 built, section 12) · **Epic**: SPL-2398 · **Issue**: SPL-6374 ·
**Created**: 2026-11-24 · **Lead**: c-747 · **Placement slug**:
`c002-agent-login-from-wui-spec` · **Class**: feature
**Discussion**: t1 topic `4781ca4e-f43b-43f0-a86d-0dc37ea19d0a`
**Authority**: this file for logging the agent vendors' CLIs in and out on
the boxes a workspace has, from the web UI. Status vocabulary:
[README.md](../README.md) §2.3. Docs only: this spec builds nothing.

Next-free check, on origin/master `dbd127c96` and every `origin/review/*`
branch (fetched 2026-11-24):
`git ls-tree --name-only origin/master csi-spl-doc/specs/ | sort | tail -3`
-> `190-qto-doc-media`, `191-a2ui-evaluation`, `README.md`; the same
listing over every `origin/review/*` branch names no folder above `191`.
`192` is free.

Builds on, and does not repeat:

- [181 private workspace VM](../181-buy-private-workspace-vm/spec.md) row
  B11 (gap G11, owner Q-5, Q-14 A): the web-UI sign-in relay to a CLI's
  terminal login, one switch per vendor, default off, the input sealed to
  the box and stored nowhere. Built as SPL-6345 on
  `review/c002-s181-b11-signin-relay` (`e614ff9b5` api, `0ebd2d69a` orc,
  `a83b81c83` wui); on master as `61869b56f3` api, `a51a7f1da8` orc,
  `50dbdaa6d1` wui (row L0). This spec reuses that relay as
  it is (section 4) and does not specify it again.
- [159 BYO AI keys](../159-byo-ai-keys/spec.md) v0.3: who may manage a
  vendor's credentials (3), what each vendor's terms allow (4.1, 4.2), the
  claude self sign-in and its rule that the hub, the WUI and the desk never
  see the token (4.3).
- [132 fleet login self-heal](../132-fleet-login-selfheal-3-boxes/spec.md)
  and the [060 add-on, claude account failover](../060-role-rotation/claude-account-failover.md):
  how the fleet's claude login is checked, renewed, copied and failed over
  today (section 3).
- [108 workspace-owned boxes](../108-workspace-owned-boxes/spec.md): a box
  enrolled into a workspace (its pin), its OS user (3.5), `shared` and
  `dedicated` boxes (3.8).
- [127 workspace vendor keys](../127-workspace-vendor-keys/spec.md): the
  API-key path (Agent keys page), unchanged here.

`<W>` (a workspace), `<box>`, `<kind>` (claude, grok, agy, mistral, qwen)
and `<W>`'s OS user (the OS user that serves `<W>` on a box, section 2)
are placeholders. No credential, token, login input,
key path, account email or OS user name appears in this file.

## 1. The owner's words

Owner HUM-10, t1 `4781ca4e`, verbatim:

> "we need to enable the login and logout per agent type as well as the
> renewing of the tokens which happen in the terminal , when the weekly
> limits are not avialable for claude to be possible to be one via the web
> interface , only the admin of a workspace gets to do those"
> (msg `7c6e3169-8a94-43cb-a7c6-f43c67a99422`)

> "and the new logins should be replicated automatically to all ofthe boxes
> to which the workspace has access to"
> (msg `37775465-cc18-4cbc-9d98-7137003e2a13`)

> "should be done via the Settins , there should be ai vendors section in
> the settings up next from the vendor split"
> (msg `a330682c-105a-4b56-a538-2b04fa88c9b6`, with a screenshot of Settings)

So:

| # | requirement | section |
|---|---|---|
| N1 | log in, log out and renew each vendor's CLI login from the web UI, not the terminal | 5 |
| N2 | the case that drives it: a vendor's weekly limit is hit, the admin switches that vendor to another account | 6 |
| N3 | workspace admins only | 2 |
| N4 | a login made once reaches every box the workspace has, automatically, including a box added later | 7 |
| N5 | a new **AI vendors** section of workspace Settings, right after the vendor split | 8 |

## 2. Who and where (N3)

- **Who.** A new permission `vendor_logins.manage`, given by rdb migration
  to `admin` and `biz_owner` [Q-1 A], the two roles that hold
  `vendor_keys.manage` today (
  `csi-spl-api/src/go/spool-hub-api/internal/rbac/rbac.go:272-281`). The hub
  checks it on every route of section 5; the WUI shows the section only when
  `/v1/view/me` lists it. Refused under an act-as session, and for an
  operator-made member until a confirmed manager confirms it, the same two
  rules as `vendor_keys.manage` (159 section 3, `rbac.go:82-89`). A member
  without it gets 403 and never sees the section.
- **Which boxes.** The workspace's enrolled boxes: its pins (108 3.2) whose
  desk is enrolled for sealed input (`pins.box_x25519`, rdb
  `0235_pins_box_x25519.sql`). A pin with no recipient is listed as
  "re-join needed" and gets nothing. A box outside `<W>` is never offered
  and never reached (red control R3).
- **Which OS user: the one that serves `<W>` on that box, never another
  workspace's.** An OS user never serves two workspaces (108 3.5), and a
  workspace's seat on a fleet box runs as `<W>`'s own OS user, "never as the
  fleet's agent user", with its own config dir, "not the fleet's login and
  not a shared one" (159 4.3, 5.2, 5.3). So:
  - the **operator workspace** (the fleet's own agents) on a fleet box: the
    box's `SPOOL_AGENT_USER` (box.env), the one user its agents run as
    (`csi-spl-orc/src/bash/features/spool-install/assets/claude/claude-md/05-agents-run-as-agent-user.md`).
    Which workspace is the operator's is the box's own fact,
    `SPOOL_FLEET_TENANT` (box.env), never the desk's `SPOOL_TENANT`:
    `do_spl_desk_up` sets that to each seated workspace's own slug, so a
    fleet-seated workspace would pass a check against it (SPL-7930);
  - **any other workspace** on a fleet (`shared`) box: `<W>`'s own OS user
    there, made by 159 T3 (159 5.2); a fleet box with no such user for
    `<W>` is not one of `<W>`'s boxes for this spec and gets nothing;
  - a `dedicated` box: `<W>`'s own OS user (108 3.5).

  The box resolves the user from its own binding of `<W>` (the desk that
  enrolled for `<W>`, its spool root and state dir, 108 3.5), never from the
  hub frame, and refuses an op for `<W>` that would write into a user bound
  to another workspace, the fleet agent user included unless `<W>` is the
  operator workspace (R7). Never the human's own user. Every login, logout,
  copy (7.1), pause (6.2) and restart in this spec is per (`<W>`, kind,
  box): two workspaces on one shared box never share a login file or a
  pause row.

## 3. How the fleet logs in today (measured)

On origin/master `dbd127c96`, 2026-11-24, n = 1 per read.

| piece | state | where |
|---|---|---|
| claude login of the agent user, checked every minute | Implemented | `csi-spl-orc/src/bash/run/spl-agent-login-check.func.sh:1-50` (cron row agent-login-check): scan panes: a seat is STUCK only when its footer shows a dead login or a limit screen AND its transcript's last answer is an API error (lines 7-10); `claude -p` probe (ok, expired, limited, unknown), repair stuck seats by stop + restore while the probe says ok |
| claude renewal | Implemented, by the CLI itself | the access token lives about 8 h and the CLI renews it only in its last minutes (060 add-on section 3: 56 renewals in 15 days on one box; 132 section 3); the check warns under 60 min to expiry, not renewed (`spl-agent-login-check.func.sh:44-48`) |
| claude login copied between boxes | Implemented, one refresher | the box naming `SPOOL_LOGIN_PEERS` pushes (and pulls) the credential over ssh, temp + mv, mode 600 (`spl-agent-login-check.func.sh:13-30`); the file ops are `csi-spl-orc/src/bash/scripts/agent-login-cred.sh:8-28`: `stat`, `probe`, `acct` print a sha12, an `acct-<8 hex>` label or a short verdict; `get` (line 10) prints the credential itself and `acctget` (lines 17-18) the `oauthAccount` object, both "only ever into a pipe" to a `put` / `acctput`. So the content does leave the box on a copy, over ssh only; its line 30 ("never prints credential content") holds for the logs, not for those two ops |
| a second claude account per box (failover) | Built, off | cnf `env.box.claude_login_pool.enabled: false` (`csi-spl-cnf/csi-spl/all.env.yaml:1310-1320`); its rule D4: "The code never signs in, never logs out and never changes an account" (060 add-on line 29) |
| the claude sign-in action for a workspace user | Implemented, behind its switch | `csi-spl-orc/src/bash/run/spl-ws-claude-signin.func.sh`: `claude auth login --claudeai` (its argv, line 106) run in a tmux session (`new-session`, line 126), `auth logout` (line 141), status |
| grok login | file only | `~/.grok/auth.json` of the agent user, empty or missing = no sign-in (`csi-spl-orc/src/bash/run/spl-agent-identity-restore.func.sh:332-345`); how it is made: by a person at the terminal, flow not recorded in the repo |
| agy login | file only | the unified token and its session marker, or the legacy token and its user scope: `csi-spl-orc/src/bash/features/spawn-agents/lib/agy-login.inc.sh` names them (SPL-7886, [spec 060](../060-role-rotation/spec.md) FR-065); made by a person, flow not recorded |
| mistral | API key, not a login | `<agent home>/.vibe/.env` `MISTRAL_API_KEY=`, read from a tty, a file or stdin, `TO_BOX=` over ssh stdin (`csi-spl-orc/src/bash/run/set-mistral-key.func.sh:3-20`) |
| qwen | settings files | "Auth is set once by a human in the agent user's `~/.qwen/settings.json`" and `~/.qwen/.env` (`csi-spl-orc/src/bash/features/spawn-agents/assets/commands/qwen-spawn.md:94-95`); the qwen.ai login's free tier ended 2026-04-15 (159 4.1) |
| weekly limit read | Implemented | claude's banner "You've used N% of your weekly limit" and grok's "Weekly limit left: N%" (`csi-spl-orc/lib/bash/funcs/spl-box-quota.func.sh:64-85`), claude's cached % (`spl_box_quota_cache_read`, line 202); agy's "Individual quota reached ... Resets in 13h53m38s" (`csi-spl-orc/src/bash/features/watchdog/situations/lib.inc.sh:53-55`) |
| per-vendor pause | Implemented, operator workspace only | `lane_op fleet_load_pause {kind, until, reason}` writes the operator workspace's row, keyed by kind alone (`Box` is the reporter), and pauses that kind for every box, at most `MaxKindPause` (8 days) ahead (`csi-spl-api/src/go/spool-hub-api/internal/hub/fleet_load.go:434-474`, `internal/store/fleet_load.go:60-68`); a nil entry lifts it (`mergePauses`, `internal/store/fleet_load.go:236-260`) |
| the queue's vendor swap | Implemented | lane mix: main, then backup, then agy, grok, claude (`_spl_lane_mix_chain`, `csi-spl-orc/src/bash/run/spl-lane-mix.func.sh`); the placer's AGY OUT and coding-rule swaps (`csi-spl-orc/src/bash/run/spl-spawn-place.func.sh:116-145`) |
| the Settings sections | Implemented | `csi-spl-wui/src/utils/tenant-settings-nav.ts:28-40`: `split` (line 31, "vendor split", `tenant.settings`) then `agent-keys` (line 32, `vendor_keys.manage`) |

What is missing: no web path logs a fleet box's vendor CLI in or out; a
dead or limited login needs a person at that box's terminal (132 section 5).

## 4. What this spec adds on top of 181 B11

B11 relays ONE sign-in: one kind, one box (the workspace's dedicated VM),
from Agent keys, as `<W>`'s OS user, claude wired only (`no_login` for
grok and mistral in `do_spl_ws_signin_relay`, `0ebd2d69a`). Reused as it
is: `POST /v1/signin-relay`, the input sealed to the box's desk recipient
inside the input handler, the relay in memory for 10 min, nothing in a
table or a log, the per-vendor hub switch `SPOOL_HUB_SIGNIN_RELAY_KINDS`
and box switch `env.box.signin_relay_kinds`, both off by default.

This spec adds:

| # | addition |
|---|---|
| A1 | every enrolled box of `<W>`, shared fleet boxes included, not only a dedicated VM; on each, the OS user bound to `<W>` (section 2) |
| A2 | log out and renew, not only log in (section 5) |
| A3 | the login flows of grok and agy on the box side; mistral and qwen stay on Agent keys (section 5.2, Q-5 B) |
| A4 | the fan-out to every box, its per-box state, and a box added later (section 7) |
| A5 | the state per kind and box, with no secret: signed in or not, account label, expiry, weekly % and reset (section 5.3) |
| A6 | the weekly-limit switch: lift the pause, restart every seat of the kind on the new account (section 6) |
| A9 | the login copied box-to-box over the ssh peer path, per-box sign-in where no peer reaches (section 7) |
| A10 | the relay on for the operator workspace now, every wired vendor; customer workspaces keep the per-vendor gate (section 4.1) |
| A7 | a new permission and the **AI vendors** section of Settings (sections 2, 8) |
| A8 | an audit table for every op (section 10) |

### 4.1 The switch per workspace [Q-3 B]

B11's hub switch `SPOOL_HUB_SIGNIN_RELAY_KINDS` is one list for the whole
instance. This spec splits it: the **operator workspace** (the owner's own
fleet, his own accounts on his own boxes, through the unmodified CLI) is on
now for every kind with a wired login (claude; grok and agy once row L4
wires them); every **customer workspace** keeps the per-vendor gate, on only
after that vendor's written OK (O1 Anthropic, O2 xAI, O3 Mistral; 159 4.3,
181 Q-14 A). agy is the one exception: since 2027-01-01 it is on for
customer workspaces by the owner's decision (`SPOOL_HUB_SIGNIN_RELAY_KINDS:
"agy"`, 159 4.3), and its vendor has not confirmed it. The box switch `env.box.signin_relay_kinds` is set on the fleet
boxes for the same kinds. The owner's reading of the 159 4.1 quote: "Nor
does it prevent an end user from signing in to the unmodified Claude Code
binary with their own Claude subscription, including where a platform hosts
Claude Code".

## 5. Log in, log out, renew (N1)

### 5.1 The ops

| op | what the box does, as `<W>`'s OS user there (section 2) | when the admin uses it |
|---|---|---|
| **log in** | starts the unmodified CLI's own login (5.2) in a fresh tmux session; the relay shows its URL; the admin's input goes in by `tmux load-buffer -` (stdin, never argv, env or log, as B11) | a box with no login, or a switch to another account (6) |
| **log out** | stops new seats of that kind for `<W>` on that box (a pause for (`<W>`, kind, box), 6.2), runs the CLI's own logout as `<W>`'s OS user there (section 2), removes that user's login files only | an account leaves the workspace |
| **renew** | a log in to the **same** account (the box checks the label of 5.3 after it, and reports `other_account` when it differs) | the box's login is `expired`: the CLI's own refresh failed (132 section 1). A live login is never "renewed" by hand: the CLI renews itself |

Every op is a dry run on the box unless the hub frame says otherwise, as
B11's sidecar passes `DRY_RUN=0`.

### 5.2 The terminal flow per vendor

| kind | what the CLI does | how the relay drives it | state |
|---|---|---|---|
| claude | `claude auth login --claudeai` prints an https URL and waits for a code the person pastes (`spl-ws-claude-signin.func.sh:106`) | the box reports the URL, the WUI shows it as a link (https only, B11's `signinSafeUrl`), the admin pastes the code once, the box types it in | built (B11, row L0) |
| grok | `grok login --device-auth` prints an https device URL with its code and completes when the person confirms that code in the browser; nothing is pasted (measured by row L4, grok 1.0.96, n=1, `spl-ws-signin-kinds.func.sh:9`) | the box drives it as flow `device` and reports the URL; the WUI shows the link and the same code field as claude. Gap: the relay panel (`SigninRelayPanel.vue`) has no device step and the hub's input route refuses an empty input (`handleSigninRelayInput`, `signinInputOK`), so from the web the relay stays at state `url` (follow-up F1, section 12) | box side built (row L4, `4a1c9bef58`); web sign-in not complete (F1); renew refused (`no_label`) |
| agy | an OAuth sign-in that writes the marker file of section 3: the bare CLI offers Google OAuth, prints an https URL and asks for the authorization code (measured by row L4, agy 1.5.20, n=1, `spl-ws-signin-kinds.func.sh:12`) | as claude: flow `paste`, the admin pastes the code once | built (row L4, `4a1c9bef58`); renew refused (`no_label`) |
| mistral | no login: an API key | not relayed: the key is set on Agent keys (spec 127, as today: the hub keeps it sealed and leases it to the boxes); AI vendors shows its state per box and links there [Q-5 B] | decided |
| qwen | no login since 2026-04-15: a provider key in its settings | as mistral [Q-5 B] | decided |

### 5.3 The state shown, with no secret

Per kind and box, read on the box and sent as a box fact (the shape of
`agent-login-cred.sh stat` and `acct`):

- **signed in**: yes, no, expired, limited (the probe of section 3);
- **account**: the label `acct-<8 hex>` (sha256 of the CLI's own account
  id, 060 add-on 4.1), plus a name the admin may give that label in the page
  (stored on the hub; 1 to 40 letters, digits, spaces, `-` or `_`; a name
  with `@`, or any other character, is refused with 400 `bad_label_name`, so
  no email-shaped name reaches a table or the WUI; R1);
- **plan kind** where the CLI's own status shows one; none is read from a
  token;
- **expires**: the access token's `expiresAt` (claude); "renews itself" is
  shown beside it;
- **weekly limit**: used % and the reset time, from the readers of
  section 3; "unknown" when the box has none.

Never shown in the page, sent to the hub or stored on it: the token, the
pasted code, the vendor URL after the relay ends, any email. The credential
itself does leave the source box on a copy (7.1), by design and by the
owner's choice [Q-2 B]: `agent-login-cred.sh get` (line 10) prints it and
`acctget` (lines 17-18) prints the `oauthAccount` object, into a pipe to
the peer's `put` / `acctput` over ssh, never into a log, a file of ours or
the hub. Every output and log line carries a sha12 at most.

## 6. The weekly limit (N2)

### 6.1 What the admin does

The AI vendors section shows the kind's weekly % per box and its reset
time. When it reads 100% (or the pause of section 3 is on), the admin
presses **Switch account** for that kind: it is a log in (5.1) on every box
of the workspace (section 7) with the other account, which the admin signs
into in the vendor's page.

### 6.2 What happens to seats and the queue [Q-4 B]

1. **Before**: the kind's pause (section 3) already holds new seats of that
   kind; the lane mix and the placer already swap them to the backup vendor
   (section 3). Nothing changes there.
2. **During**: the box writes the new login through the same temp + mv as
   `agent-login-cred.sh put`, so a reader never sees half a file. Running
   seats are not touched until the new login works.
3. **After**, when the new login probes `ok` on that box: the box lifts its
   own pause entry for (`<W>`, kind) (a nil entry, `mergePauses`), then
   **restarts every seat of that kind that `<W>` runs on the box at once**
   (the seats of `<W>`'s OS user, section 2; another workspace's seats on a
   shared box are never touched) on the new
   account, stuck or not: each seat is stopped (its pane wrapper, then its
   own pid, as step 4 of `do_spl_agent_login_check` does) and brought back
   by `do_spl_agent_identity_restore`, which resumes its session from its
   transcript. The self-heal's cool-down does not hold these restarts back.
   A seat the restore cannot bring back (no session, worktree, adapter or
   transcript) is not stopped and is reported by id in the box's answer.
   The cost the owner accepted: a turn in flight in a working seat is cut
   and replayed from the transcript. Queued rows swapped to the backup
   vendor stay swapped; new rows go to the kind again.
4. Today's pause is the operator workspace's row, one entry per kind for
   every box (`fleet_load.go:434-474`: it writes the operator workspace's
   row, keys the map by kind, and `Box` is only the reporter). Row L5 keys
   the pause by (`<W>`, kind, box): a box whose login was switched does not
   lift a pause another box still needs, and one workspace's switch or log
   out on a shared box never lifts or sets another workspace's pause there
   (R8, R10).
5. A **log out** sets (`<W>`, kind, box)'s pause with reason
   `logged out`, bounded by `MaxKindPause` (8 days); the box re-sets it on
   each check while there is no login, so it never runs out silently.

The second-account failover of the 060 add-on (slot 2, off) is untouched:
this spec writes slot 1 (the main login of `<W>`'s OS user) only. Its rule D4
("the code never signs in ... never changes an account") still holds in its
sense: a person signs in, in the vendor's own page, and the code relays the
person's input. The place the owner swaps accounts moves from the terminal
to the web UI.

### 6.3 Read one slot's week

`agent-login-cred.sh usage` reads one login slot's weekly usage: `LOGIN_SLOT`
1 (the main login folder) or 2 (the second folder). It makes one GET of the
vendor usage endpoint with that slot's current access token. It does not
refresh, sign in, or write. On HTTP 200 it prints the status, the slot, a 12-character prefix of the
hash of the account key (never the token; "-" when the account id is missing),
the seven-day utilization and the reset time. A 401 or a 403 prints the status
and exits non-zero, and one line on the error stream says that slot needs the
owner to sign in again; no second request is made. Any other status prints the
status and exits non-zero. A missing login file is FATAL and exits non-zero.
The token is never printed. When the wrapper's config path is unset it reads
the repo config for the usage host, and a host it cannot resolve is FATAL
before any request. The wrapper is `./run -a do_spl_agent_login_usage`.

## 7. One login, every box (N4)

### 7.1 How each box gets it [Q-2 B]

**Sign in once, then copy the login box-to-box over the existing ssh peer
path; per-box sign-in where no peer reaches.**

1. **One sign-in.** A "log in" on the page starts ONE B11 relay, on the
   source box: the enrolled box of `<W>` that reaches the most of the
   others over its peer path (its `SPOOL_LOGIN_PEERS` in box.env), else the
   first one online. The admin opens the vendor's URL and pastes the code
   once.
2. **The copy.** When the new login probes `ok` on the source box, it copies
   the login to each peer of `<W>` it reaches, the way
   `do_spl_agent_login_check` does today: `agent-login-cred.sh get | ssh
   <peer> ... put` (temp + mv; the old file kept as `.bak-login-<UTC>`;
   mode 600). The content moves through that pipe and nowhere else (5.3);
   outputs and logs carry a sha12 and the label at most. It reads from
   `<W>`'s OS user on the source box and writes to `<W>`'s OS user on the
   peer, which the peer resolves from its own binding of `<W>` (section 2):
   a `put` for `<W>` into a user bound to another workspace is refused
   there (R7, R10). The peer probes it and answers `ok` or `failed`. A peer
   is copied to only when the hub lists it as an enrolled pin of `<W>`
   (R3); a peer line naming any other box is skipped and reported.
3. **Boxes no peer reaches** (a customer's boxes have no ssh to each other;
   a box behind NAT is reached one way only,
   `spl-agent-login-check.func.sh:30`): the page opens one per-box
   sign-in for each, as the relay does for the source box.
4. **Today's copy is claude only, and for the fleet agent user only**
   (`agent-login-cred.sh` reads and writes claude's credential and
   `.claude.json` of `LOGIN_AGENT_USER`). Row L8 makes the user `<W>`'s OS
   user (section 2) and adds the grok and agy login files to its ops; until
   then those kinds, and every workspace but the operator's, get per-box
   sign-in.

Neither path copies a login through the hub: the hub carries the sealed
code of the one sign-in and the per-box results, never a login file.

**Risks the owner accepted with Q-2 B**, kept here so the build guards them:

- **claude's terms**: "developers may not collect, store, or intermediate
  Claude.ai credentials or session tokens" (159 4.1). The copy moves the
  owner's own login between the owner's own boxes; for a customer workspace
  the copy stays behind the per-vendor gate of 4.1.
- **the shared-renewal risk**: 19 of 19 stuck-login episodes fell within
  15 min of a renewal of a credential shared by two boxes (060 add-on
  section 3, n = 19, one box), and on 2026-10-25 a peer's renewal killed
  the older copy (n = 1). The guard is today's: the source box is the one
  refresher for that login and keeps the copies converged on each renewal
  (`spl-agent-login-check.func.sh:13-30`); the expiry warning of
  section 3 tells the admins when it is silent.
- **spec 132 section 2** ("End copying a login between boxes") is
  superseded for logins made from the web UI (section 13).

### 7.2 Per-box status in the page

Each box's row reads one of: `done` (signed in, label shown, and `copied
from <box>` or `signed in here`), `waiting for code`, `failed` (with the
box's reason word: `no_relay`, `other_account`, `switch_off`, `timeout`,
`copy_failed`), `offline`, `re-join needed` (no recipient).

### 7.3 A box offline, or added later

- A box **offline** when the op starts: its row stays `offline`. When its
  desk is back (its hello), a box of `<W>` that reaches it copies the
  current login to it, with no person needed. Only when no peer reaches it
  does the hub post **one** notice to the workspace's
  `vendor_logins.manage` holders: "`<box>` is back: `<kind>` needs a
  sign-in there", with a link to the section.
- A box **added later** (a new pin): the same, for every kind another box
  of `<W>` has signed in: a peer copy, else the one notice.
- **Log out and renew fan out the same way**: one relay per box, the per-box
  rows above. A log out needs no input, so it runs at once on every box
  online, and on an offline box when it is back, with no person needed (the
  hub keeps "logged out, pending on `<box>`", never a secret).
- **A pending op stays until the box answers it done** (SPL-7007, R7 N4 of
  SPL-6950): a log out's `signed_out`, a copy that reached the box. A failed
  answer keeps it for the box's next hello, and the answer drops only the
  row its relay ran (matched by its put time), so a newer op stays.
- **"Added later" is the store's word, not one instance's** (SPL-7007, R7
  N2): an instance that holds no sheet of the box reads the stored sheets
  first, so a box another hub instance has already seen is never new and
  gets no copy back after a log out.

## 8. The AI vendors section of Settings (N5)

- A new entry in `TENANT_SETTINGS_SECTIONS`
  (`csi-spl-wui/src/utils/tenant-settings-nav.ts:28`), **between `split`
  (line 31) and `agent-keys` (line 32)**:
  `{ id: 'ai-vendors', label: 'tenant_settings.ai_vendors', perm: 'vendor_logins.manage' }`,
  page `csi-spl-wui/src/pages/tenant-settings/ai-vendors.vue`. A member
  without the permission sees no entry (the nav filters on `/v1/view/me`,
  `tenant-settings-nav.ts:58-72`), and the hub answers 403 on a direct call.
  The mock build gates only the ids in `MOCK_GATED` (line 51, today
  `agent-keys` alone): row L6 adds `ai-vendors` to it, so an e2e that plays
  a role without the permission does not see the section.
- The page: one card per kind (claude, grok, agy, mistral, qwen; a kind the
  workspace's split weighs at 0 is folded), each with a row per box (7.2)
  showing the state of 5.3 and the buttons **Log in**, **Switch account**
  (with a confirm that names the running seats it restarts, 6.2),
  **Renew** (only on `expired`), **Log out** (with a confirm that names the
  boxes and the running seats of that kind).
- A kind whose switch is off (B11's per-vendor switch) shows "not switched
  on for this vendor" and no buttons, as Agent keys does on the review
  branch. A kind whose box reports `no_relay` (5.2: its CLI's flow cannot
  be relayed) shows "sign in at the terminal" on that box's row and no Log
  in, Switch account or Renew button there; Log out stays.
- B11's panel on Agent keys stays for the dedicated VM until this section
  is built; then Agent keys links here for sign-ins (row L6).
- Every string is a translation key in every locale, checked with the
  language check before it ships: the Google Cloud Translation check
  `do_spl_lang_review_gct` (repo CLAUDE.md, the language rule; agy
  optional).

## 9. The owner's decisions

Owner HUM-10 answered form `2728652b` in t1 `4781ca4e`, msg
`4379dd90-b3f7-4ac9-80af-611c70f5549b` (2026-11-24), relayed verbatim by
the dispatch holder c-002@sat (msg `7cd4319b`). v0.1 recommended A on Q-2
and Q-4; the owner chose B on both.

| # | question | decision | where |
|---|---|---|---|
| Q-1 | who may log the vendors in and out | **A**: workspace admins and the business owner | 2 |
| Q-2 | how a login made once reaches every box | **B**: sign in once, then copy the login file box-to-box over the existing ssh peer path where boxes reach each other; per-box sign-in elsewhere; fully automatic where it works | 7 |
| Q-3 | does 159's per-vendor gate hold the operator's own fleet | **B**: on for the operator workspace now, through the unmodified CLI; customer workspaces keep the per-vendor gate | 4.1 |
| Q-4 | running seats after Switch account | **B**: every seat of that vendor on the box restarts on the new account at once | 6.2 |
| Q-5 | where mistral and qwen keys are set | **B**: on Agent keys, as today; the hub keeps the key sealed; AI vendors shows their state and links there | 5.2 |

## 10. Audit, with no secret

A new table `workspace_vendor_login_audit` (tenant_id, kind, box, op
`login|logout|renew|switch|copy`, actor, at, result word, account label;
RLS like every tenant table, developer guide 2.6.4). `actor` is the
member's id (the hub's human id), never an email or a display
name; the page shows the member's name by a join at read time. The hub's
human id is `HUM-<n>`, not a uuid (`humanIDRe = ^HUM-[0-9]+$`,
`internal/hub/keys.go`, `internal/store/humans.go`): row L2 stores `actor`
under that check (build plan v1.0, 2.4 N1). One row per
box per op, written by the hub when the box answers. No column holds a
token, code, URL or email; the label is a hash prefix, and the admin-given
label name (5.3) is refused when it is email-shaped. Shown in the section as "who did what,
when".

## 11. Red controls

| # | control | planted defect -> the test fails |
|---|---|---|
| R1 | a relayed input (code or key), or an email, found in any hub table, the audit table and the label names included, or any hub or box log | the input written to the audit row's result -> the table walk on Postgres finds it (B11's walk, extended to the new tables); a label name `x@example.com` -> 400 `bad_label_name`, and with the check removed the walk finds the `@` row; an audit row whose `actor` is an email instead of the member's id -> fails |
| R2 | a member without `vendor_logins.manage` | `GET` / `POST /v1/vendor-logins/...` -> 403; the section is absent from the nav; the permission check removed -> the test sees 200 |
| R3 | a box or desk outside `<W>` | a fan-out for `<W>` that reaches a pin of another workspace -> the test fails; a frame for `<W>` opened by another box's desk, or by another workspace's desk on the same shared box -> refused (sealed to another recipient) |
| R4 | the switch off (hub or box) | a log in -> 403 `signin_relay_off` and the box reports `switch_off`; the switch check removed -> 201 and the test fails. On the box a log out and a status are gated the same way (SPL-7930): with the kind off they report `switch_off` and the login file stays |
| R5 | the copy stays inside `<W>` and off the hub [Q-2 B] | a source box whose peer list names a box that is not a pin of `<W>` -> 0 copies to it, reported; the pin check removed -> the copy reaches it and the test fails; a login file's bytes (or its sha beyond 12 hex) found in a hub table, frame or log -> fails |
| R9 | every seat of the kind restarts after a switch [Q-4 B] | 3 seats of the kind on the box (1 stuck, 2 working), the new login probes ok -> 3 stops and 3 restores, other kinds' seats untouched; the restart limited to stuck seats -> 1 restore and the test fails; the new login probing `expired` -> 0 stops |
| R6 | act-as | a log in under an act-as session -> 403; the check removed -> 201 |
| R7 | the OS user is `<W>`'s | an op for a customer `<W>` aimed at the fleet agent user, or at another workspace's OS user -> refused; the operator workspace's op aimed at a customer's user -> refused; on a box with no claim, a fleet-seated `<W>` whose own desk names it (`SPOOL_TENANT` = `<W>` != box.env `SPOOL_FLEET_TENANT`), or a box with no `SPOOL_FLEET_TENANT` -> refused, its log out and status leave the main login untouched (SPL-7930); the refusal removed -> the test sees the op start |
| R8 | the weekly switch lifts only its own (`<W>`, box) | `<W>` switched on box A, box B still at the limit -> (`<W>`, kind, B)'s pause stays, and another workspace's pause on A stays; the lift written for every box or every workspace -> the test fails |
| R10 | two workspaces on one shared box | W1 and W2 each with an OS user on box S: W1 logs in, switches, logs out and copies -> W2's login file sha, its (W2, kind, S) pause and its seats are unchanged after each; a pause keyed without the workspace, or a `put` into W2's user -> the test fails |

## 12. Rows for the build

Each row is one small lane with its red control. Paths under `internal/`
are in `csi-spl-api/src/go/spool-hub-api/`.

| # | lane | task | red control | waits on | status (origin/master) |
|---|---|---|---|---|---|
| L0 | hub + orc + wui (claude) | land 181 B11 (SPL-6345) | B11's own | its R7 review | landed: `61869b56f3`, `a51a7f1da8`, `50dbdaa6d1` (SPL-6345) |
| L1 | rdb + hub (claude) | `vendor_logins.manage` (rdb migration, number from `do_rdb_migration_next`) to `admin` and `biz_owner` [Q-1 A]; act-as and operator-made refusals as `vendor_keys.manage`; the relay switch per workspace: the operator workspace on for every wired kind, customer workspaces on the per-vendor list (4.1) [Q-3 B] | R2, R4, R6 | L0 | landed: `20a235b7f0` (SPL-6519) |
| L2 | rdb + hub (claude) | the fan-out: `POST /v1/vendor-logins/{kind}` `{op}` picks the source box, opens its B11 relay, asks it to copy to the peers of `<W>` it reaches, and opens a per-box relay for each box no peer reaches (7.1); `GET /v1/vendor-logins` the state per kind and box (5.3, from box facts); the audit table (10); the offline and new-box copy or notice (7.3) | R1, R3, R5 | L0, L1 | landed: `69cbdfe80d`, `a6827c7977` (SPL-6950), `7291865a92` (SPL-7007) |
| L3 | orc (claude) | box side: `do_spl_ws_signin_relay` runs as the OS user bound to `<W>` on that box (section 2: the fleet agent user for the operator workspace only), ops in, out, renew, status; status as a box fact with the label, expiry, weekly % and reset (5.3), never content | R1, R7, R10 | L0 | landed: `c0a2d45362`, `992866d698` (SPL-6656) |
| L4 | orc (claude) | grok and agy logins on the box side: measure each CLI's flow on a test account, wire it when it prints a URL and reads a pasted code or a device code, else `no_relay` | a `no_relay` kind offered a Log in button -> fails | L3 | landed: `4a1c9bef58` (SPL-6951) |
| L5 | hub + orc (claude) | the pause per workspace and box: `KindPause` keyed by (`<W>`, kind, box), for customer workspaces too; the switch lifts its own entry; a log out sets one; after a switch, every seat of the kind that `<W>` runs on the box restarts at once through `do_spl_agent_identity_restore` (6.2) [Q-4 B] | R8, R9, R10 | L3 | landed: `dcb511a1ae`, `7ef633d70f`, `60876873db`, `6eeff5865e` (SPL-6981) |
| L6 | wui (claude) | the AI vendors section (8), `ai-vendors` in `MOCK_GATED`, no Log in / Switch / Renew for a `no_relay` row, locale texts, language check last (`do_spl_lang_review_gct`); Agent keys links here for sign-ins | the section shown to a member without the permission -> e2e fails; a `no_relay` row with a Log in button -> e2e fails; a code left in any input, page text, Pinia or storage after send -> e2e fails (B11's e2e step) | L2, L4 | landed: `93af2ddd4e` (SPL-7060) |
| L7 | doc (agy) | `csi-spl-wui/src/public/help-md/user-settings.md`: the AI vendors section; the 159 4.3, 132 section 2 and 060 add-on D4 notes as section 13 says | `grep -c 'ai-vendors' csi-spl-wui/src/public/help-md/user-settings.md` -> 0 fails | L6 | this row (SPL-7250): help section 9 AI vendors, the 159, 132 and 060 notes, this column |
| L8 | orc (claude) | the box-to-box copy [Q-2 B]: the source box copies the new login from `<W>`'s OS user to `<W>`'s OS user on every peer of `<W>` it reaches (7.1, `agent-login-cred.sh get \| put` with the user resolved per workspace), checked against the hub's pin list; the grok and agy login files added to `agent-login-cred.sh`'s ops | R5, R10 | L3, L4 | landed: `d347e43fd8`, `12fc82a033` (SPL-6960) |
| L9 | hub + orc + wui (claude) | token limits and their expiry (SPL-9190, owner t1 87d9662d msg 90ee31b5): every box's 5-minute box-stats tick (`do_post_box_stats`) puts its logins per kind and OS user in its snapshot, `snapshot.vendors` (`store.BoxVendor`: token expiry, weekly % and reset, limited, read time; no token, key or email); `GET /v1/vendor-limits` (`internal/hub/vendor_limits.go`, `vendor_logins.manage`) answers them per box x kind x OS user, soonest expiry or reset first, with the AI vendors page's status answer for a (box, kind) the box reports nothing of; GET /v1/tenant/box-stats never shows them; the **Token limits** section (`/tenant-settings/vendor-limits`) lists them with relative times and marks a row limited now or expiring within 24 h | `TestVendorLimits` (box-stats shows vendors, an audit.read gate, no carry-over -> fails); `box-vendor-facts.tst.sh`; `vendor-limits.test.mjs`; e2e `vendor-limits.test.mjs` | L2, L3, L6 | this row |

Follow-up, outside rows L0-L9:

- **F1** (not built): a Grok sign-in from the web. Grok's CLI completes on
  a device code with nothing pasted (5.2), but the relay panel offers only
  the code field and the hub refuses an empty input, so the relay waits at
  state `url`. Needs a device step in the panel (show
  the code, no field, poll until `signed_in`) and its hub side; a wui + hub
  lane of its own. Until then the help page says to sign Grok in at the
  box's terminal. Found by the R7 review of row L7 (msg `82b3a7e2`).

## 13. What this spec changes in other specs

- **159 4.3** ("the hub, the WUI and the desk never see the token"):
  **kept**. The relay carries the person's code sealed to one box; no token
  reaches the hub or the WUI. 159's per-vendor gate (O1, O2, O3) is kept for
  customer workspaces; it does not hold the operator workspace, which is on
  now [Q-3 B] (4.1). Row L7 records this in 159 4.3.
- **060 add-on D4**: kept in its sense (a person signs in, never the code);
  the place moves to the web UI (6.2).
- **132 section 2** ("End copying a login between boxes"): **superseded**
  for logins made from the web UI: they are copied box-to-box over the peer
  path [Q-2 B] (7.1). Today's refresher copy stays and carries those
  copies for the fleet agent user; row L8 does the same per workspace OS
  user.
- **181 B11**: reused, widened to every enrolled box and the OS user bound
  to `<W>` there
  (section 4).

## 14. History

- v0.1 (2026-11-24, c-747, SPL-6374): first draft for the panel, from the
  owner's three messages in t1 `4781ca4e`; Q-1..Q-5 open.
- v0.2 (2026-11-24, c-747, SPL-6374): Q-1..Q-5 decided by the owner (msg
  `4379dd90`): Q-1 A, Q-2 B, Q-3 B, Q-4 B, Q-5 B. Section 7 now copies the
  login box-to-box over the peer path (per-box sign-in only where no peer
  reaches); 6.2 restarts every seat of the kind at once after a switch; new
  4.1 (the switch per workspace); 5.2 mistral and qwen on Agent keys; red
  controls R5 rewritten, R9 added; rows L1, L2, L5, L7, L8 updated; 13 marks
  132 section 2 superseded for web-UI logins.
- v0.3 (2026-11-24, c-747, SPL-6374): R7 FAIL by g-065@sat on `591419fb6`
  (msg `10a3f679`), send-back by c-002@sat (msg `85aeaed4`). W1: the login,
  copy, pause and restart are per workspace OS user (section 2: the fleet
  agent user for the operator workspace only, 108 3.5, 159 5.2-5.3), the
  pause keyed by (`<W>`, kind, box), new R10 (two workspaces on one shared
  box), R7, L3, L5, L8 re-keyed. W2: section 3 and 5.3 say `get` and
  `acctget` print content and the Q-2 B copy moves it over ssh by design.
  W3: the language check named (`do_spl_lang_review_gct`). W4: no Log in
  for a `no_relay` row, L6 waits on L4. W5: an email-shaped label name
  refused, the audit actor is the member's id, both planted in R1. N1, N2,
  N3, N8, N9 line cites corrected.
- v0.4 (2026-12-04, c-819, SPL-7250, row L7): rows L0-L8 built; section
  12 gains a status column with each row's landed shas; 5.2 records the
  grok and agy flows row L4 measured; section 10 notes the actor is
  `HUM-<n>`, not a uuid (build plan 2.4 N1); the 159 4.3, 132 section 2
  and 060 add-on D4 notes of section 13 are written there.
- v0.5 (2026-12-06, c-473, SPL-7250, row L7 R7 send-back `504b3671`):
  5.2 grok and agy rows say what row L4 measured, no `unchecked` left; the
  grok row records that the web sign-in cannot complete (no device step in
  the panel, the hub refuses an empty input) as follow-up F1 in section
  12; the help page documents the real Log out (one row logs out at once,
  no confirm; every box asks first) and the Grok gap.
- v0.6 (2026-12-21, g-976, SPL-8843): section 6.3 names agent-login-cred.sh
  usage and do_spl_agent_login_usage.
- v0.7 (2026-12-21, g-083, SPL-8843): section 6.3 records the 401 and 403
  sign-in line and the 200 account-key prefix.
- v0.8 (2027-01-01, c-442, SPL-10368): 4.1 records that agy is on for
  customer workspaces by the owner's decision (159 4.3).

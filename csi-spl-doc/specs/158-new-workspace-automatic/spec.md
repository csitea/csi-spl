# Spec 158: a new workspace works automatically

**Feature ID**: `158-new-workspace-automatic` · **Status**: Draft v0.7 (for R7) ·
**Epic**: SPL-2398 · **Issue**: SPL-3504, v0.6 SPL-4990, v0.7 SPL-6411, 10.12 SPL-9407 · **Created**: 2026-10-26 · **Lead**: c-456 ·
**Placement slug**: `c002-s158-new-workspace-automatic`

v0.6 adds section 10: a workspace created in the UI reaches usable with no
agent step (the web address, the box-wui pin, the seats, the proof).
v0.7 (10.11): the owner's scope change of 2026-11-24, the host starts from the
create; rows H4 and H5 built that way.

Related: [spec 074 operator workspace](../074-operator-workspace/),
[spec 108 workspace-owned boxes](../108-workspace-owned-boxes/spec.md),
[fleet roles](../../doc/md/SPEC-spool-fleet-roles.md) (the 3-minute rule).

## 1. The owner's order

Owner HUM-10, typed in an orchestrator (c-001) terminal on 2026-10-26 at about 09:2xZ
(relayed in c-001 msgs 1a1ff276, 150a1232 and 52ca9ef6),
verbatim: "WHEN THERE IS A NEW WORKSPACE EVERYTHING MUST WORK AUTOMATICALLY".

The cause: members posted in a prd workspace from 08:57Z, and no agent
could answer because no agent was seated there. The sweep did escalate it
(ESC to c-001 at 09:11Z, msg 80249346), but no seat existed to answer.

Corrected in v0.3 (c-001 msg b8845a1e, re-measured in M11-M12): the
workspace was created on 2026-09-26 by the shell action, and its create
JSON, the root key included, WAS kept in one box's tenant store. Nothing
read it. A desk is seated only when someone runs `do_spl_desk_pin` /
`do_spl_desk_up` with that file by hand, and in a month nobody did. On the
day, two orchestrators searched for the key and missed the file. c-001
then seated the workspace by hand with it, at about 10:4xZ. So the failure
is not a lost key. It is that **nothing seats the fleet in a workspace
automatically**, whether or not a key exists.

**No human step.** No root-key download, no join token by hand, no
`do_spl_desk_up` typed for that workspace.

Follow-up, folded in v0.5: HUM-10 msg e0510945, in the item-01 discussion
(relayed c-002 msg a60d93e8), verbatim: "also make sure the existing
workspaces get the same configs and stay "up-to-date" with the latest
versoin". Rows R5 and R6, section 7.

## 2. What happens today (measured on tree 46fe77794, 2026-10-26)

Paths are relative to the repo root. `hub` = `csi-spl-api/src/go/spool-hub-api/internal/hub`,
`orc/run` = `csi-spl-orc/src/bash/run`.

| # | fact | where |
|---|---|---|
| M1 | A workspace is created by an admin of the operator workspace: `POST /v1/operator/workspaces`, which the WUI operator pane calls. The shell twin is `do_spl_tenant_create`. | `hub/operator_workspaces.go:280-330`, `orc/run/spl-tenant-create.func.sh` |
| M2 | With no `root_pubkey` in the request, the hub generates a root key pair. The private half is in the 201 body ONCE and is "never stored or logged". The shell action prints it once on stdout. | `hub/operator_workspaces.go:256-262, 283-285, 318-320` |
| M3 | A desk is seated by `do_spl_desk_up` (ENV, TENANT_ID, DESK_AGENT). Its first run needs `ROOT_KEY_JSON`, the create JSON at mode 0600, or `SPOOL_JOIN_TOKEN`. With neither, an unpinned box exits 3 and prints the admin command. Later runs reuse `<state>/desk/<ws>/<box>/pinned`. | `orc/run/spl-desk-up.func.sh:30-41, 216-264` |
| M4 | A spec 108 join token is minted only by a member holding `agents.join` in that workspace (Admin only). `box_join_enabled` defaults to false. A shared box (the fleet desks) is refused anyway: 403 `box_mode_shared`. No operator route mints for another workspace. | `hub/join_tokens.go:129-137, 183, 370-379`; rdb `0170_box_join_switch.sql:32` |
| M5 | The set of workspaces a box serves is the desk dirs on its disk. The reconcile cron re-ups `$SPL_STATE_DIR/desk/*/` with `DESK_SEATED_ONLY=1`, and nothing lists the hub's workspaces to find a new one. | `orc/run/spl-desk-up-tenants.func.sh:36-42`; `csi-spl-orc/src/bash/scripts/desk-reconcile-cron.sh:82, 456` |
| M6 | A box announce puts no agent into any channel. Agents join a channel by invite (`POST /v1/channels/{channel}/agents`, or `do_spl_channel_agent_add_op`). The one automatic add, `do_spl_dispatch_tick`, subscribes the role seats to every channel, but only in workspaces with a pinned desk dir and only where the roster already holds the seat. | `hub/channel_members.go:343-346, 399`; `orc/run/spl-dispatch-subscribe.func.sh:3-28` |
| M7 | The unanswered sweep reads EVERY workspace of the env in one operator-scope query. There is no list: test workspaces are skipped by `SWEEP_SKIP_TENANTS` / `SWEEP_SKIP_RE`. It runs every minute. | `orc/run/spl-unanswered-sweep.func.sh:8-9, 351-365`; `spl-unanswered-sweep-install-cron.func.sh:40-64` |
| M8 | Nothing alarms on a workspace that has member posts and 0 agent seats. The delivery probe reads a workspace with no seat on this machine as `remote`, which never alerts. `store.CountBots` counts agent roster rows, but no route or action calls it. | `orc/run/spl-workspace-delivery-probe.func.sh:18-23`; `internal/store/seats_postgres.go:64` |
| M9 | `spool hub-pin --root-key <path>`, where no file is at that path, said "the --root-key text is not a base64 ed25519 private key (nor a readable file)". A missing file falls into the key-text branch. | `internal/action/pin.go:66-88` |
| M10 | `agents.join` is in the Admin role only, by design: `BizOwner` (the workspace owner) lacks it and `withAgents()` adds only DM/start/mention/post/reply. rdb 0119 seeds `('admin', 'agents.join')` only, so code and DB agree. A biz_owner who is not admin gets no join-token panel (WUI `mayJoin = canJoinAgents`) and cannot seat agents. On 2026-10-26 the first-case workspace was unblocked by hand, on the owner's order: `box_join_enabled` set on, and the owner made admin there (c-001 msgs e96aa466, d2815aa9). | `internal/rbac/rbac.go:217-225`; rdb `0119_agent_join_tokens.sql:66-67` |
| M11 | Measured on ONE box (n=1; the other box not measured), 2026-10-26: its tenant store held 12 create JSONs (one per workspace, mode 0600, the box user's). The same box had 11 desk dirs. 4 workspaces with a kept key had no desk (5 before the hand seating of the day), and 3 workspaces with a desk had no kept key. The hub and WUI create keeps no key at all (M2); a file exists only when an operator saved the shell action's output there. | `ls -l` of the store and of `<state>/desk/` (names and modes only, never contents) |
| M12 | `do_spl_desk_up` and `do_spl_desk_pin` never look in the tenant store: the key comes only from `ROOT_KEY_JSON` given by hand. `spl_newest_tenant_key`, the one reader of the store, is used only by e2e and rebox actions. | `grep -l spl_newest_tenant_key csi-spl-orc/src/bash/run/*` -> `spl-invite-e2e`, `spl-desk-rebox`, `spl-m3-e2e` |
| M13 | The dispatcher and failover briefs list "a desk in every workspace: {TENANTS}", rendered ONCE by `do_spl_dispatch_setup` from `DISPATCH_TENANTS` (the pinned desk dirs at that moment). A workspace seated later is not in the list. On 2026-10-26, after the hand seating, the failover brief still listed 8 workspaces without the new one, and the failover seat did not see the owner's posts there (c-003 msg 5a9f8050 via c-001 msg 896823ae, n=1). | `csi-spl-orc/src/bash/features/dispatch/brief-dispatcher.tpl.md:57`; `csi-spl-orc/src/bash/run/spl-dispatch-setup.func.sh:305-309` |
| M14 | Existing workspaces get nothing of the above: the 4.2 migration leaves `fleet_seating` false on every existing row, and only a hand switch per workspace would change it. Each box already reports its spool binary's version in its host report (the spool entry of `Runtimes`). The hub serves it (`hub/box_facts.go`, `hub/view.go`) and the WUI box pages display it (`MonitoringBoxFacts.vue`, `BoxStatsPane.vue`), but nothing compares it with the newest release. Nothing compares a workspace's seats, channel members or dispatcher listing with what a new workspace gets. | `internal/hubclient/host.go:133-135`; section 7.3 of v0.4 |

## 3. Requirements (each one a testable row)

| id | requirement | test that proves it |
|---|---|---|
| R1 | Within 5 minutes of a workspace's create, the fleet's desks are seated in it: every desk box listed for fleet seating has a live pin and its role seats are in the roster. | e2e on dev: create a workspace through the operator route, then poll `GET /v1/view/roster` until the role seats are listed (5 min budget). |
| R2 | The fleet agents are members of every channel of that workspace, including channels created later. | Same e2e: the role seats are in `#general`'s members, and in a channel created after the seating within one tick. |
| R3 | The unanswered sweep covers the new workspace, and so do the dispatcher and failover seats: their brief and their desks follow a new workspace with no re-setup. | The sweep part is already true (M7); its unit test proves a new tenant id appears in the rows with no list change. The seats part is row T10b (M13). |
| R4 | A member's first post gets a first agent answer within the 3-minute rule. | e2e on dev: an invited member posts, and an agent message lands in that topic within 180 s. |
| R5 | Every existing workspace (not a test one, not suspended or archived) gets the same fleet seating and configuration as a new one, the baseline of section 7.1, with no step per workspace. | orc test of the backfill (row T12): three planted workspaces with `fleet_seating` false are switched in one run, and a test workspace is skipped. Control: a second run changes nothing. On dev: the drift check (R6) reports 0 workspaces off the baseline. |
| R6 | A recurring check keeps every workspace on the baseline and every fleet desk on the latest released spool version. It repairs the drift its box owns, and the rest reaches the orchestrator as a blocker within 15 minutes, repeated hourly while it lasts. | orc test with planted drift (a role seat missing from one channel, a desk on an older version, `fleet_seating` off on a non-test workspace): each one is repaired or reported. Red control: the same rows on the baseline send nothing. |
| A | Nothing human is needed to seat the fleet, whether or not a root key was kept (M11-M12). The end state needs no root key (section 4). No root key is stored anywhere new. | Hub unit tests of 4.2 and 4.3; a grep gate: no root private key in any new table, log line or file. |
| B | A workspace with member posts and 0 agent seats reaches the orchestrator as a blocker within 5 minutes, and repeats hourly while it lasts. | `orc` test with a planted row set (red control: the same rows with 1 seat send nothing). |
| C | `--root-key <path>` with no file there says in plain words that the file does not exist, without echoing the value. | `internal/action/rootkey_test.go` `TestReadRootKeyMissingFile` (red on the old code, shown in the commit). |

## 4. Design for A: fleet seating, with no root key

### 4.1 Options

| option | how | verdict |
|---|---|---|
| A-keep | The create writes the root private key to the box operator's tenant store (0600). | **Rejected.** The create runs on Cloud Run or in the browser, not on a box, so the key would have to travel to a box (a new secret channel) or sit in the hub DB. Both are new places a root key lives. |
| A-store | The desk cron seats every workspace whose create JSON is already in this box's tenant store and has no desk dir yet (`do_spl_desk_store_seat`, reusing `spl_newest_tenant_key` and `do_spl_desk_up`). | **Interim only (row T3b), on its own GO.** It would have seated the 2026-10-26 workspace a month early, with keys that already sit on the box (no new copy). It cannot seat a WUI-created workspace (no key kept, M2), so it is not the end state. On prd its first run seats the 4 kept-key workspaces with no desk (M11): a seat change, so its first `DRY_RUN=0` on prd is c-001's, with the owner's go. |
| A-token | The operator route mints a spec 108 join token for the new workspace and hands it to the fleet. | **Rejected.** It still moves a secret to the boxes, and spec 108 refuses shared boxes by design (M4). |
| **A-fleet** | The hub trusts the fleet desk boxes the operator workspace has already pinned. A listed desk box proves itself with its operator-workspace box key and enrols a fresh per-workspace key into every workspace marked for fleet seating. | **Chosen.** No root key moves or is kept. The trust already exists today: the same fleet desks serve every workspace. |

### 4.2 Hub (A-fleet)

1. **rdb**: `tenants.fleet_seating boolean NOT NULL DEFAULT false`. Every
   workspace create sets it to true unless told false: the insert itself
   (`store.CreateTenant`, `Tenant.FleetSeatingOff`) writes it, so the
   operator route (`fleet_seating` in the request, default true),
   `spool hub-tenant` / `do_spl_tenant_create` (`--fleet-seating`, default
   true) and any later create path get it with no second write that could
   fail on its own. The operator can flip it with
   `PATCH /v1/operator/workspaces/{id}` (audited), as with `box_join_enabled`.
   A workspace's own admin cannot write it.

   What was wrong in the first build of T5 (SPL-4295): only the operator
   route wrote the switch, in a second write after the insert whose failure
   was only logged. a prd workspace was created on 2026-10-29 13:54Z by
   `do_spl_tenant_create`, which inserts through `spool hub-tenant` and never
   calls that route (no `operator_audit` create row for it on prd), so it
   kept the column default false.
2. **rdb**: `fleet_desk_boxes (box_id, added_by, added_at)`. These are the
   desk boxes of the operator workspace that may self-enrol. The operator
   manages them through `PUT/DELETE /v1/operator/fleet-desks/{box}` and the
   twin action `do_spl_fleet_desk_box`. A box can be listed only while it
   holds a live pin in the operator workspace.
3. **`GET /v1/fleet/workspaces`**: signed by a listed desk box's
   operator-workspace key. It lists the workspaces with `fleet_seating` true
   that are not suspended or archived, and says whether this box is already
   pinned in each one.
4. **`POST /v1/fleet/enrol`** `{tenant, box_id, pubkey, ts, sig_op, sig_new}`:
   `sig_op` is made by the operator-workspace box key and `sig_new` by the new
   key, each over the same payload, which proves possession. The hub pins
   `pubkey` in `tenant` as `box_id` with `box_mode = 'fleet'`. The usual
   rules hold: the live pubkey is unique (spec 108 3.2), `ts` is later than
   the last pin op, and a revoked pin is never re-enrolled until the operator
   lists the box again. One `operator_audit` row is written.
5. Revoking a box's pin in the operator workspace, or removing it from
   `fleet_desk_boxes`, stops new enrolments. Its pins elsewhere stay until
   they are revoked (spec 108 3.7).

### 4.3 Box (A-fleet)

1. `spool fleet-workspaces` and `spool fleet-enrol --tenant <ws>` are signed
   with the operator-workspace desk key the box already holds.
2. `do_spl_desk_fleet_seat` (orc, new) runs in the desk-reconcile cron. It
   lists the fleet workspaces, and for each one with no desk dir on this box
   it runs `do_spl_desk_up` in a new `DESK_PIN_MODE=fleet`. The desk makes
   its per-workspace key and enrols it through `spool fleet-enrol`, with no
   `ROOT_KEY_JSON` and no token, then seats the role seats.
3. The dispatch tick already takes `DISPATCH_TENANTS` from the pinned desk
   dirs (M6), so the role seats join every channel of the new workspace on
   the next tick. That gives R2 with no new code: the tests in rows T9-T10
   prove it.
3a. The dispatcher and failover briefs stop carrying a frozen list (M13).
   `{TENANTS}` becomes a command the seat runs,
   `./run -a do_spl_dispatch_tenants` (the same `DISPATCH_TENANTS` the tick
   uses, printed). `do_spl_desk_fleet_seat` seats every role seat (the
   orchestrator, master and failover dispatchers) in the new workspace, not
   only the first one. Row T10b. The list is the fleet's workspaces, not
   this box's desk dirs: `DISPATCH_TENANTS` today is the box's own desks,
   so a re-run of the setup on a box without the new desk still leaves it
   out (measured on the second box, n=1: setup rc 0, the new workspace
   listed 0 times). `do_spl_dispatch_tenants` reads `GET /v1/fleet/workspaces`
   (row T7) and falls back to the desk dirs only when the hub is unreachable.
4. One box enrols a workspace's role seats and the rest stand by, per the
   fleet lease (spec 101). The orchestrator and dispatch seats follow the
   lease holder's box.

### 4.4 Threat model (A-fleet)

| threat | answer |
|---|---|
| A fleet desk box key is stolen. | The thief can enrol a key into every fleet-seated workspace. This is no wider than today, where that box already serves them all. Revoking the box's operator-workspace pin plus removing it from `fleet_desk_boxes` stops new enrolments (4.2.5). Every enrolment writes an audit row. |
| A customer wants no fleet in its workspace. | `fleet_seating` false (an operator PATCH). Spec 108's dedicated boxes are unchanged. |
| A workspace admin turns fleet seating on for itself, or lists a box. | No workspace route writes either; operator admin only (spec 074). |
| Replay of an enrol request. | `ts` must be later than the last pin op (004 pin semantics section 5); `sig_new` binds the key. |
| Root key exposure. | None new: A-fleet never reads, stores or moves a root key. The create still answers it once, for a workspace's own admin to keep. The interim A-store reads keys already in the box store (0600, box user) through `do_spl_desk_up`'s existing path (a 0600 mktemp copy, deleted after the pin) and writes no new copy. |

### 4.5 Seating with neither switch (M4, M10)

A-fleet does not use spec 108's join path. It needs neither `agents.join`
in any member's role nor `box_join_enabled` on the workspace: the
enrolment is authorised by the box's operator-workspace pin plus
`fleet_seating` (4.2), which the create sets. So a workspace whose owner
is biz_owner only, and whose `box_join_enabled` is false (the default),
is still seated with no human step. The hand fix of 2026-10-26 (M10) is
then not needed for the next workspace.

Kept as is, deliberately: `agents.join` stays admin-only, and
`box_join_enabled` keeps its default false. Both belong to spec 108's
workspace-owned boxes, which the owner made a switched, paid feature
(spec 108 3.8). Whether a TenantOwner should also get `agents.join` is a
spec 108 permission question, not needed for R1-R4. It is listed for the
dispatcher to route, with the built default "no change".

Test (row T7): enrolment into a workspace with `box_join_enabled` false
and no member holding `agents.join` succeeds. Control: the same
workspace with `fleet_seating` false is refused.

## 5. Design for B: the 0-seat alarm

`do_spl_workspace_seat_alarm` (orc, new) runs from the unanswered sweep's
cron script, so it runs every minute, before the sweep. It makes one
read-only operator-scope query: each workspace, not a test one, not suspended
or archived, with at least one `HUM-*` post in the last `SEAT_ALARM_DAYS`
(default 7) and no roster row whose `agent_id` is not `HUM-*`. Each such
workspace is one row in ONE spool blocker to the orchestrator
(`--to orchestrator`, task `seat-alarm`; spool-send journals it as an ask).
A row repeats only when it is new, or after `SEAT_ALARM_REALERT` (default
3600 s). The memory file is `<lease dir>/seat-alarm.state`. In fleet mode
only the lease holder's machine sends, as the sweep does. `DRY_RUN=1` (the
default) prints the plan only.

## 6. Design for C: a plain error

`ReadRootKey` (`internal/action/pin.go`): a value that is not a valid key and
looks like a path says "the root key file does not exist: no file at the
--root-key path. Save the workspace root key there (mode 0600), or pass the
key text, or - to read it from stdin". A value looks like a path when it
starts with `/`, `~`, `./` or `../`, or holds a character outside the base64
alphabet. A directory says it is a directory. The value is never echoed.

## 7. Design for R5 and R6: existing workspaces and drift

### 7.1 The baseline

The baseline is one list in code, `spl_workspace_baseline` (orc). The
create path, the backfill and the drift check all read it, so they cannot
disagree about what a seated workspace has:

1. Hub: `fleet_seating` true, plus the create-time seeds (the public notice,
   rdb 0173).
2. Each fleet desk box has a desk dir with a live pin (R1), and the role
   seats are in the roster.
3. The role seats are members of every channel (R2).
4. The workspace is printed by `do_spl_dispatch_tenants` (R3, row T10b).
5. Each fleet desk box runs the latest released spool binary: the version
   in its host report equals the newest release. Row T16 first measures
   what that field holds today and which release it should equal; the
   version check is built only on that measurement.
   Measured by row T16 (2026-11-29, dev, tree `878c5b085`, n = 8 boxes,
   10 host reports, read-only): the field is `runtimes.spool` of
   `box_facts`, stamped by `hubclient.HostFacts` from the binary's
   `main.version`. It holds the `.version` floor the box's spool was built
   with (`build.sh` takes `SPOOL_BUILD_VERSION`, which no box build sets):
   `1.1.3` in all 10, while the newest release was `v4.9.7` (tag
   `v4.9.7-c4`). So the check accepts the `.version` of origin/master and
   the newest release on origin/master. It catches a box built before a
   floor raise, not one built from an older commit under the same floor;
   a box build that stamps the release would close that (not in T16).
6. box-wui holds a live pin (10.6), `system` exempt.
7. The web address is not stuck: its `tenant_hosts` row is not `failed`
   and has not waited past `HOST_WAIT_LIMIT` minutes (10.5).

A row added to the baseline later applies to every workspace on the next
drift run. That is how "stay up-to-date" holds for config added after
this spec.

### 7.2 Backfill (R5)

`do_spl_fleet_seating_switch ALL=1` (row T12) sets `fleet_seating` true for
every workspace except test, suspended and archived ones. It uses the
sweep's skip rule (`SWEEP_SKIP_TENANTS` / `SWEEP_SKIP_RE`). The desk cron
(row T9) then seats each one, exactly as for a new workspace. Dry run by
default. On prd it is a member/seat change: c-001 runs it once, after 4.3
is on prd, with the owner's go for that run. The owner's order e0510945 is
the policy for all of them. A workspace created after that needs nothing
(row T5 defaults `fleet_seating` to true).

### 7.3 Drift check (R6)

`do_spl_workspace_drift` (orc, new) runs from the desk-reconcile cron every
5 minutes. It is read-only except for the repairs below. For each
workspace from `GET /v1/fleet/workspaces`, and each baseline item:

- What this box owns, it repairs: its own missing desk or pin is re-seated
  through row T9, and a missing channel membership through the dispatch
  tick's subscribe.
- Everything else is reported: `fleet_seating` off on a non-test
  workspace, another box's missing seat, a desk box on an older spool
  version, and a repair that did not hold on the next run. The check never
  restarts a desk on another box and never flips `fleet_seating` itself:
  that is the backfill's named action.

Reports work as in row B (section 5): one spool blocker per run to the
orchestrator (task `workspace-drift`), each row repeated only when it is
new or after an hour, sent only from the lease holder's machine,
`DRY_RUN=1` by default. The blocker goes out as the caller's proven id
(its agent window's; a cron job as the orchestrator itself), since
spool-send refuses any other sender, and a refused send logs spool-send's
own error line (SPL-8731). A role seat's row under another vendor letter
(`a-001` for `c-001`, `spl_role_seat_ids`) counts as that seat: neither
this check nor the dispatch subscribe reports it while the seat is live.
This check drops an alias row's missing channel only while the same
workspace and box roster another id of that number that is a member of the
channel; a sole alias (`g-003` on a box with no `c-003`, or `a-001` where
no `c-001` is rostered) missing a channel is reported or repaired (SPL-8731
R7 W1).

## 8. Rollout

1. B and C land first, small, each through R7, the GO, land, then dev AND prd.
2. A lands in rows 4.2 then 4.3, migration first on dev and prd (the DDL-first
   rule), each through R7.
3. **Existing workspaces.** The migration leaves `fleet_seating` false for
   every existing row. The backfill (section 7.2) turns it on for all of
   them in one named run. On prd that is a member/seat change: c-001 runs
   it with the owner's go, never a lane. The drift check (section 7.3) is
   switched on with it and keeps every workspace on the baseline after
   that.
4. **First case: the workspace of 2026-10-26.** Once 4.3 is on prd, c-001 runs the switch for
   that workspace with the owner's go, and the desk cron seats it with no other
   step. Until then it stays blocked on the owner's root key (c-001's ask
   0139e006).
5. The queued DevOps guide row on workspace root keys (ask ce366e73) stays
   disjoint: it documents the manual root-key path, which A-fleet does not
   remove. This lane adds one guide section for fleet seating when 4.3 lands.

## 9. Not in scope

- Spec 108 dedicated boxes and their join tokens (unchanged).
- Agent quality of the first answer: R4 measures time to the first agent
  message, not its content.

## 10. Amendment v0.6: created in the UI, usable with no agent step

Owner HUM-10, t1 topic d6c53e6f, msg 72a94e67, 2026-11-07, verbatim, the
workspace name replaced: "I created manually via the ui the `<drill workspace>`
workspace ... what is the status for it ... want to ensure that workspaces
could be created up till usability without any agents interventions".

Two real cases, by placeholder (a hidden workspace is never named here):
`<drill workspace>`, the owner's live drill, read only; and `<older gap
workspace>`, an older workspace with the same pin gap.

### 10.1 Usable, as testable rows

| id | usable means | test |
|---|---|---|
| U1 | The create answers 201 and the first admin's invite is stored and mailed. | The 201 body's `invite.status` is `invited` and its `invite.mail` is neither `not_sent`, `not_configured` nor `send_failed`. |
| U2 | That person accepts the invite. | `tenant_invites.accepted_at` is set. |
| U3 | They log in on the web address `https://<workspace>.<fqdn>`, with no hop to another host. | `tenant_hosts.status` = `ready`, and a browser signs in there. Target 60 min from the create. The WUI text says 15-60 min since SPL-6439 and, past 60 min, to write to support or the inviting admin with the address; the bound is read off wf 40's runs, 2026-11-25: the reserve's 1 min + the 5 min hold, then the next scheduled start (start gaps since 11-17: median 14.7, p95 24.3, p99 30.2, max 44 min, n=747; no reserve dispatch since 10-29), then the run (green runs over 4 min since 10-26: 4.3-24.7 min, median 9.3, n=15), so about 55 min at p95; not end to end: row E1 measures that, then this target is set. |
| U4 | Docs works on that address. | The workspace's Docs answers 200, not 503 (its 052 bucket exists). |
| U5 | They post, and the post is signed for the boxes. | The stored post has a non-empty `env_sig`, so a box can receive it. |
| U6 | An agent answers. | An agent message lands in that topic within 180 s of the post (R4). Seats arrive within R1's 5 minutes of the create. |
| U7 | A stuck step shows with no agent looking. | The operator page shows each of U1..U6's states for the workspace (row V2). |

### 10.2 What was measured (2026-11-07, 13:5xZ)

Read only; nothing in a live workspace changed. Tree: origin/master
`a27e25136`. n=1 per row unless it says otherwise.

| # | fact | where |
|---|---|---|
| M15 | `<drill workspace>`: invite stored about 11:19Z (its expiry less 7 days), 1 mail, accepted 11:44Z; one admin member. U1 and U2 hold. | `do_spl_hub_member_list` |
| M16 | `<drill workspace>`: no host. `tenant_hosts` stayed `pending` with no detail, then went `failed` once a run got past M18. U3 and U4 fail: the plan of that run still had its docs bucket to create. | `do_spl_tenant_host_reconcile` (dry run); job log |
| M17 | wf 40 is enabled and on schedule, against `private-overlay.md` section 5, which says it is disabled. All 10 finished runs from 11:23Z to 13:38Z failed; the 5 before them were green. | `gh workflow list`; `gh run list` |
| M18 | One new hidden workspace fails the whole env's run, confirmed in code. `spl_th_token ... new` refuses it in CI. `spl_th_reconcile_apply` runs `spl_th_tenant_set ... \|\| return 1` in its add loop, before the render. So every other add and every remove of that env waits, and that path marks no row, so its detail stays empty. Rows that only need a check run first and are not held. dev and prd do not hold each other (`fail-fast: false`). What moved it: the overlay line was written on this box at 13:24Z and the secret at 13:25Z; by whom is not read. | `spl-tenant-host-provision.func.sh:166-180`; `spl-tenant-host-reconcile.func.sh:89-118`; `gh secret list`; the overlay's mtime |
| M19 | **A second stop, not known before this read:** with the overlay line in place, the prd run pushed its cnf (`a27e25136`), and the apply of the first step was REFUSED by the order gate: `the dev plan of 052-gcs-workspace-docs failed, so dev's state is unknown`. The workflow writes the dev key only in the dev job (line 126), so the prd job likely cannot plan dev. **Likely, not proven:** the plan's own error is in a log file the job never prints. Since the gate landed (`aa7664339`, 10-15), every prd host but this one came from the box action: `git log --since=2026-10-15` -> 1 `cnf(024): prd` (this one), 4 `cnf(orc): prd tenant host`. So wf 40 may never have added a prd host under the gate. | job log; `40_tenant-host-reconcile.yml:126`; `check-dev-leads-prd.func.sh:45-52` |
| M20 | **The hidden slug reaches the wf 40 job log.** The prd job's log held the drill's slug on 3 lines in two failed runs, and on 5 in the run past the overlay (`reconcile: ... add [...]`, the FATAL, the plan's resource addresses, `tenant_hosts ... ->`). So it still prints with its line in the secret. The repo is public: `gh repo view` -> PUBLIC. An anonymous API read of the log answers 403, and of the run's metadata 200; I believe, unchecked, that any signed-in GitHub account can read the log. `private-overlay.md` section 5 made clean logs the condition for enabling the workflow. | `grep -c` on the job logs of 4 runs: 3 prd failures, 1 green run with 0 |
| M21 | Box-wui pin: prd 23 workspaces, 3 gaps: both real cases, each with 0 unsigned human posts in 7 days, and `system`, also 0. dev 28 workspaces, 23 gaps (their kinds not read). The other 20 prd workspaces hold the same hub key, so one key across workspaces is accepted. | `do_spl_check_box_wui_pins` |
| M22 | Only `do_spl_tenant_create` pins box-wui. The UI create does not, and no workflow or cron calls the pin (`grep` on `.github` and `csi-spl-orc/src/bash/scripts`: 0). Spec 014 2.2 has the tenant operator pin it with the root key. | `spl-tenant-create.func.sh:231-243`; `specs/014-*/contracts/wui-dispatch.md` |
| M23 | The hub's pin route needs the root signature, and accepts for box-wui only the hub's own key (`wui_key_mismatch`). What boxes read has no root signature to check: `wire.PinEntry` is the box id and the key (plus a sealing flag on the POST answer), so a box already trusts the hub's list. | `hub/rest.go:443-470`; `wire/wire.go:1130` |
| M24 | The paid checkout is a separate create: `paidTx` inserts into `tenants` with no `fleet_seating`, so it takes the column default false (rdb 0230). T5's "every create path" does not hold for it. Whether checkout is in use on prd: not read. **Fixed by row P3 (SPL-5021)**: the paid create writes `fleet_seating` true on both drivers (`TestPaidCreateFleetSeating`); the private-workspace order submit (spec 181 B2) shares `insertTenantTx` and still writes false, an open question. Existing paid rows are not backfilled (row T12). | `store/payments_postgres.go:184`; `grep -c fleet_seating` on that file -> 0 before P3 |
| M25 | Seats: `fleet_desk_boxes` is empty on dev and on prd. `spool fleet-workspaces`, `spool fleet-enrol`, `do_spl_desk_fleet_seat`, `DESK_PIN_MODE`, `do_spl_workspace_drift`: 0 non-test files. No action file for `do_spl_dispatch_tenants`, `do_spl_fleet_seating_switch`, `do_spl_desk_store_seat`. T8..T10b, T12, T15, T16 and T3b are unbuilt. | `do_spl_fleet_desk_box`; `git grep`; `ls csi-spl-orc/src/bash/run` |
| M26 | The operator page cannot show a stuck step: `workspaceBody` is id, display name, billing, plan, created / suspended / archived and the operator flag. Read in the code; the live page was not opened. | `hub/operator_workspaces.go`; `OperatorPane.vue` |
| M27 | The overlay has no cron: `crontab -l \| grep -c private_overlay` -> 0 for the box owner user on this box, `git grep` in `scripts` and `features` -> 0. A box whose overlay lacks a placeholder the cnf names FATALs on resolve (`spl_private_resolve`, SPL-2677). | `spl-private-cnf.func.sh` |
| M28 | Not read: first login on the address (it does not exist yet), the mail's text, the live operator page, the master box's token and crontab. | |

### 10.3 Why the build stopped at T7

No decision to stop was found. Nothing queued the next row.

- Landed: T1-T3 and T4 on 10-26, T5 on 10-28, T6 on 10-29, T7 and the T5 fix
  on 10-30 (ACCEPTED about 07:50Z).
- This box's lane briefs: those naming T8 are the T4, T5 and T7 ones, as a next
  step; none builds it (titles read). c-001's critical path of 10-26 and 10-28
  names T8 as next. A c-001 note of 10-31 still says "until spec 158 fleet seating
  lands".
- Likely cause, inferred, the issue's own record not read: `SPL-3504` was closed
  by its first `fix(api, SPL-3504)` commits on 10-26 (the landing rule), and T4..T7
  each got an issue only when a lane was placed. So T8 onward had no open issue,
  and nothing in the tracker said work was left.
- Not read: the other box's message archive.

The fix is in the process, not the code: every row of `tasks.md` section 6 gets
its issue under SPL-2398 when this amendment lands, status `todo`, not when a
lane starts. `tasks.md` carries a status column.

### 10.4 Host: address and placeholder with no person

**Design: a small reserve action on the overlay's master box; wf 40 stays the
only thing that applies.**

1. `do_spl_tenant_host_reserve` (orc, new, cron every minute since v0.7, refuses
   on any other box, like `spl_th_overlay_box_ok`). It reads the open `tenant_hosts`
   rows of dev and prd, with the reconcile's own filters (not unpaid, not
   suspended or archived, not an `e2e*` slug). For each new hidden slug, under a
   lock, in this order: `spl_private_add`, `do_spl_private_overlay_sync`,
   `gh secret set SPL_PRIVATE_CNF_YAML`, read the secret's `updated_at` back, then
   write the row's `detail` as `placeholder reserved <ts>`. The master stays the
   one writer, so no copy loses a line. The overlay line carries the stamp
   (`  ws-hidden-NN: <slug>  # reserved <ts>`), so wf 40 reads the age from the
   secret's copy (v0.7).
   Never reserved (SPL-8318): a slug that a `csi-spl-cnf/csi-spl/*.env.yaml`
   already names under a tenant key (a key whose name ends in `tenant(s)`,
   `workspace(s)` or `workspace_ids`; its value, list item, comma item or map
   key: it is public; SPL-8460 narrowed it from every scalar of every key), and a slug that is a
   word in the tracked tree, refused with one WARN until a person provisions it with
   `TENANT_VISIBLE=1` or lists it under `forms_only:`, as the hygiene gate would
   fail on every such file ([private overlay](../../doc/md/private-overlay.md)
   section 2). Enforced by `spl_thr_cnf_names` and `spl_thr_env_read`
   (`csi-spl-orc/src/bash/run/spl-tenant-host-reserve.func.sh`, SPL-8460): each
   cnf-named row it skips is named in one INFO line, and an absent
   `all.env.yaml` or an empty, non-map or unparsable cnf file is a FATAL line
   with nothing reserved in that env and the run red, never a partial list.
   Test: `csi-spl-orc/src/bash/tests/tenant-host-reserve.tst.sh` case 9.
2. A pull cron on every other box (`do_spl_private_overlay_pull`, every 2
   minutes since v0.7; an equal copy is not rewritten), so no box FATALs on a
   placeholder (M27).
3. wf 40 changes only in what it does with such a row (10.5). It takes a
   reserved row once the reservation is `HOST_RESERVE_HOLD` minutes old
   (default 5 since v0.7, two pull runs), so the pull has run before the cnf
   names the placeholder. A box that was off longer FATALs until its first
   pull, with today's message. Past the hold the reserve dispatches wf 40 for
   that env at once (10.11).

Rejected: writing the line in CI (the copy is a secret: the master never gets
it, which is the reason for the refusal today); `do_spl_tenant_host_provision`
from a cron on the box (a second applier beside wf 40, one infra stack per box,
and the owner's standing go covers the workflow only); public by default
(against owner poll 6c701ac9); moving the overlay into the hub DB (the gates and
every box read it, and dev and prd have separate DBs).

**The order gate (M19).** First step of its row: print the failed dev plan's
error, and measure. Expected fix: the prd job also writes the dev key, as the
dev job already carries both, and a prd-only change plans clean on dev, so the
gate passes with no override. The gate itself stays as it is.

**Logs (M20).** Before its first log line, under `GITHUB_ACTIONS=true`, the
reconcile emits `::add-mask::` for every overlay slug and every open row's slug
that is not visible, so later lines of the job print `***`, the terraform plan's
addresses included. Control: a planted hidden slug is absent from a test run's
output. **What has already been logged stays:** deleting those logs is the owner's
choice (10.9, OD3).

Threat model:

| threat | answer |
|---|---|
| A hostile slug reaches the overlay or a shell. | Slugs pass the DB's `CHECK` and `spl_private_add`'s regex: lowercase, digits, dashes. |
| Anyone with a create floods the overlay. | Only an operator admin or a paid checkout can create; unpaid rows are left alone. Placeholder numbers are cheap. |
| The token that writes the secret is stolen from the master box. | That box already holds the overlay and SA keys, so the slugs add nothing, but a broad token would add much. So: a fine-grained token, this repo, `secrets: write` only (OD2). |
| Two writers race on the overlay (the cron and a person). | Both go through `spl_private_add`, which gets a lock in this row. A hand edit outside it is still possible; the sync already refuses a newer differing target. |
| The hidden name reaches git. | Unchanged: commits and cnf carry only the placeholder (`git show a27e25136 \| grep -c` of the slug -> 0). |
| The master box is down. | Rows wait in `pending` with their reason, wf 40 stays green, and V2 and the 10.5 limit show it. Nothing else is held. |

### 10.5 One stuck workspace holds up no other

Today it does (M18). It should not: the reconcile classifies a new hidden row
with no placeholder, or one reserved under `HOST_RESERVE_HOLD` minutes ago
(default 5, 10.4), into a new `wait` list
before anything is edited.

- A `wait` row is not an add: it stays `pending` with `detail` saying what it
  waits for, it does not count in `apply` (no infra stack built for it), and the
  run stays green with its adds and removes done.
- Past `HOST_WAIT_LIMIT` (default 30 minutes) it is marked `failed` with that
  reason, and the run reports it as it does a failed check. Red is then earned:
  the master box's cron is not working.
- A slug the public cnf names under a tenant key (10.4 item 1) that is not
  mapped is neither a `wait` nor an add (SPL-8460): the reserve never makes it
  a placeholder, so before SPL-8460 it waited and then failed every scheduled
  run from minute 30 on. It is now `pending-provision`: it stays `pending`
  with the provision command in `detail` (`TENANT_VISIBLE=1`, a person runs it),
  it is not in `apply`, `HOST_WAIT_LIMIT` never fails it, and the run stays
  green. Enforced by `spl_th_pending_provision` and `spl_th_prov_mark`
  (`csi-spl-orc/src/bash/run/spl-tenant-host-reconcile.func.sh`); test:
  `csi-spl-orc/src/bash/tests/tenant-host.tst.sh` case 5e2.
- A failed apply still marks every add of that run failed and retries: terraform
  applies them together, so one bad row can hold others for one run. The detail
  says so. Splitting the apply per tenant is not worth its cost.

### 10.6 Pin: the hub pins its own key

**Design: the hub writes the box-wui pin itself, with no root signature.** No
create path then needs a root key, and an operator-supplied public key (where
the hub holds no private key) is the same case.

1. `ensureWUIPin(ctx, tenant)` (hub, new): when the workspace has **no pin row**
   for box-wui and the hub has a key, `PutPin` it with the hub's own key, not
   forced, and write one `operator_audit` row. It never touches a live pin of
   another key or a revoked pin.
2. The operator create calls it, and reports `box_wui_pin` in the 201 body; a
   failure there does not fail the create, as with the invite (the root key is
   answered only once).
3. A sweep beside `PostPublicNotices` (same shape) pins every workspace with no
   box-wui pin row, except `system`, suspended, archived and unpaid. Its switch is
   cnf `hub.box_wui_pin_sweep`, default false.
   Built (row P2, SPL-5020): `SweepWUIPins` in `hub/wui_pin.go` runs on every
   retention sweep tick (10 min), after `PostPublicNotices`; the store read is
   `TenantsMissingWUIPin` (`store/wui_pin_sweep.go`: no `pins` row for box-wui,
   revoked rows count as a row; `billing_status` `unpaid`; archived is also
   suspended). Each pin calls `ensureWUIPin`, so its audit row names actor
   `system` / `HUB-0`. The cnf key reaches the hub as
   `SPOOL_HUB_BOX_WUI_PIN_SWEEP` (step 030); off, or with no box-wui key, the
   sweep does nothing.
4. `do_spl_check_box_wui_pins` exempts `system` (no fleet seats, 0 unsigned
   posts, M21), so its GAP count means something. Built (row P2): the row
   reads `exempt (system: no fleet seats)` and is not counted as a gap.

| create path | today | with this |
|---|---|---|
| Operator route, key generated (the WUI) | no pin | pinned in the create |
| Operator route, operator's public key | no pin | pinned in the create; no private key needed |
| Paid checkout (`paidTx`) | no pin, `fleet_seating` false (M24) | pinned by the sweep; `fleet_seating` true since row P3 (OD1) |
| `spool hub-tenant` / `do_spl_tenant_create` | pinned with the root key | unchanged; the sweep catches a failed pin. `TENANT_PIN_WUI=0` is used only by its own test (`git grep`) |
| `auth-demo` | a local demo | not in scope |

**Old gaps.** Switching the sweep on repairs them: `<older gap workspace>`, the
drill, and dev's rows. It changes pins in live workspaces, so on prd it is the
owner's go (row P2, on dev first). `do_spl_check_box_wui_pins` must then read 0
gaps. Then `do_spl_replay_unsigned` for any workspace with unsigned posts in the
window (both real cases read 0 in 7 days, M21). A pin revoked or not the hub's
key stays a reported GAP: re-keying needs the root key or an operator's decision,
and a key rotation (014 2.3) is not changed here.

Threat model:

| threat | answer |
|---|---|
| The pin no longer carries the root key's consent. | True, and the change to spec 014 2.2. It adds no power: boxes read their pins from the hub with no root signature (M23), so a hostile hub could already list a key. The key is only ever the hub's own, and box-wui keeps its role (`task` and `note`). |
| A customer holding its own root key does not want browser posts to reach its boxes. | It revokes the pin with its root key; the hub never re-pins a revoked row (a row exists). |
| A sealed workspace (spec 136). | Read by row P1: nothing changes. `spool_enc` is only answered by the root-signed pin route (`rest.go`) and the welcome and roster frames (`ws.go`), to a box seat; sealing is done by the seats with their age keys (136 3.3). box-wui is never a seat (014 FR-004) and its pin is an ed25519 verify key, so a hub-written pin seals nothing and opens nothing; a new workspace starts with `spool_enc` false. |
| An attacker makes the hub pin another key. | `ensureWUIPin` takes no key input: only the loaded hub key. |
| The sweep overwrites something. | It writes only where no pin row exists, not forced. Control: a revoked row and a foreign key both stay as they are. |
| A silent failure. | `box_wui_pin` in the 201 body, the audit row, V2, and the dispatch tick's existing `UNSIGNED` report. |

### 10.7 Seats: T8..T11 against today's code

The hub half is landed and still fits: `routeFleet` and the store rules are as
4.2 says (T7, `688f46ad7`). The box half is unbuilt (M25) and needs these changes,
all read from code landed after the spec:

| row | still fits? | change |
|---|---|---|
| T8 | Yes. | None. Payloads are in `wire/fleet_enrol.go`. |
| T9 | Yes, with three additions. | (a) `spl_desk_moved_to` (SPL-4699): a desk moved to the desk user belongs to that user, so the seat runs as the OS user holding the operator-workspace key and skips a moved desk. (b) `spl_box_ws_claim`: a box enrolled in one workspace seats nothing. (c) A new desk dir has no seated agents, and `DESK_SEATED_ONLY=1` would seat none, so the action names the role seats itself (`spl_role_seat`, lease.conf). The enrol's box id must be the id pinned in the operator workspace. |
| T10 | Yes. | `spl-dispatch-subscribe` works from the pinned workspaces; a test is all it needs. |
| T10b | Yes. | `do_spl_dispatch_setup` still renders the list once (M13). |
| T11 | Replaced. | Row E1 is its superset. |
| T3b | Not needed. | Unbuilt, interim, and on its own GO. Dropped once S3 lands, unless the holder objects. |

Two corrections to the text above:

- R1 says every listed desk box is seated; 4.3.4 says one box enrols the role
  seats and the rest stand by. Read together: **every listed box holds a desk dir
  and a live pin; the role seats follow the lease holder's box.** E1 tests that.
- Section 8 item 4 says the 10-26 workspace "stays blocked on the owner's root
  key". Section 1 says it was seated by hand. T13 is then only the switch for
  that workspace.

**What lists a desk box:** `FLEET_DESK_CMD=add BOX_ID=<box> DRY_RUN=0 ./run -a
do_spl_fleet_desk_box` (`PUT /v1/operator/fleet-desks/{box}`), refused 409
`no_live_pin` without a live pin in the operator workspace, one audit row. It is
per box and once, never per workspace, so "no agent step per workspace" holds. It
stays a decision on trust: the orchestrator runs it with the owner's go, on dev,
then prd. Both lists are empty today (M25), so T9 does nothing until then.

**Two ways to run the seat on a box (SPL-5030).** A box takes one, never both:

| the box | what runs the seat | who connects the new desk |
|---|---|---|
| runs the desk reconcile | `desk-reconcile-cron.sh` with `DESK_FLEET_SEAT=1` (row S3) | `do_spl_desk_up`, its own sidecar |
| a service holds its desk connections, no reconcile runs | the box-cron row `desk-fleet-seat`, every 4 minutes, only where `BOX_CRONS_ROLES` names `fleet-seat`: `desk-fleet-seat-cron.sh` runs `do_spl_desk_fleet_seat` alone | the service (`csi-spl-iac/cnf/box-os/hub-ws.sh`), within about 30 s of the pin |

The second way sets `DESK_SIDECAR=service`: the desk is made, enrolled and pinned
and the role seats get their dirs, but `do_spl_desk_up` starts no sidecar, so there
is no second connection and no sign-in relay. It waits up to
`DESK_SERVICE_WAIT_SECS` (60) per seat for the service's connection, then for the
announce. A service that is late gives rc 1 once; the pin and the seats stay, and
the service announces them when it connects. Later ticks see the pin and do not
check again, except after a run that was cut short (a reboot, the cron's timeout):
`<desk dir>/.seating`, written before the pin and removed when the run ends, names
its role seats, and the next tick finishes them while the hub lists the box's pin.
Unset, `DESK_SIDECAR` changes nothing. Either way the closing line counts the
skipped workspaces: moved, pinned elsewhere, barred by `never_workspaces`. A box whose
private overlay is missing, empty or unreadable enrols nothing, rc 1
([spec 058](../058-multi-machine-fleet/spec.md) section 13); there is no setting for a
box without one, as none that runs the seat does (a laptop box has none, and its install
turns no seat on). The row starts only when a box's role is set (owner's yes:
msg 5d2e0dfe).

**Who answers on a hub with no dispatch lease (SPL-5029).** A box's lease files
are the lease of one hub, `lease.conf` `LEASE_ENV` (prd). dev has no lease row, so
a post in a dev workspace reached 001, 002 and 003, each read the prd lease, was on
standby and stayed silent, and `do_spl_desk_reply` would have refused it (U6 failed
twice). The rule, for a person's channel post from a hub that is not `LEASE_ENV`'s:

- One seat answers, whoever holds the prd lease: 003, then 002, then 001, the
  first that is seated in the workspace and live on the box. A seat that is not
  able (`dispatch/able.<id>`) comes after the able ones.
- Two boxes: the lowest box id with a dispatcher seat (002 or 003) in the
  workspace's roster. The roster also names boxes that are off, so one that is off
  and sorts first leaves the post unanswered.
- `spool-notify.sh` tells that seat in front of the post. The others get the post
  as before. `do_spl_desk_reply` and `do_spl_take` let that seat pass, and refuse
  the prd holder's first reply there.
- The pick is kept per topic in `<spool root>/dispatch/nolease-seat/<topic>`. With
  no readable roster or no live seat nobody is told, nobody replies first, and the
  sidecar log says `no answering seat proven`.
- Unchanged: a post from `LEASE_ENV`'s hub, a DM, a post that names an agent or a
  person, a test workspace (`e2e`, `test`, `proof` in its id). A live lease row on
  the other hub: that hub sends the post to its holder's box alone.

Code: `csi-spl-orc/src/bash/features/spawn-agents/lib/nolease-seat.inc.sh`, test
`test-spool-notify-nolease.sh` next to it. Not yet run against a real dev workspace.

### 10.8 The proof

**E1, one e2e on dev**, from the create to an answered post, through the operator
route: U1..U6 in order, each with its time in the commit body. Its workspace is a
non-`e2e*` hidden slug, or it would skip the reserve path; it deprovisions its host
and its overlay line at the end. It needs the secret write, so it runs on the
master box. Red control: the same run with the reserve cron off stops at U3 and V2
names it. The create and the readiness reads are signed by dev's service account,
with a fresh token per call; a read the hub refuses (401, 403) ends the run at once.
The test no longer proves that an administrator's browser session can create a
workspace (SPL-9513).

**V1 + V2, the operator page.** `GET /v1/operator/workspaces/{id}/readiness`
answers each step's state and its detail: `invite` (not sent, sent, accepted),
`host` (waiting with the reason, ready, failed with the reason, from
`tenant_hosts`), `docs` (with the host), `pin` (U5: ok only when box-wui is
pinned to this hub's key AND a stored member post has a non-empty `env_sig`, as
10.1 defines U5; else no post yet, unsigned, missing, revoked, other key),
`seats` (listed boxes pinned of listed, role seats in the roster) and `first_answer`
(no member post yet, waiting since, answered). It is read-only and operator admin
only. It reads stored facts only: U3's browser sign-in and U6's clocks (60 min,
180 s) are E1's measurements, not states the route can read. `first_answer` and
`pin` read the newest 20 topics, 50 messages each, oldest first: a member post
outside that window reads as no post. A member post is a member's post, never
the hub's notice: a message the hub writes itself (from `HUB-0`, such as the
create's #public notice, though it is stored as box-wui and signed) counts for
neither `pin` nor `first_answer` (SPL-6848). The row shows them as one line of states
with the reason for a stuck one, in
every locale, in the rem and focus rules, with agy's final word on the text. A stuck
step then reads in the page, with no agent.

### 10.9 Choices for the owner

The holder puts these to the owner; each has a recommendation.

| id | choice | recommended | why |
|---|---|---|---|
| OD1 | A paid checkout's workspace gets `fleet_seating` true, like every other create? | Yes. | Section 1's order names no exception, and `fleet_seating` is a PATCH away. The other answer: a customer who bought it gets the fleet only on request. |
| OD2 | A fine-grained token (this repo, `secrets: write`) on the overlay's master box, for the reserve cron? | Yes, the owner mints it once. | Without a secret write, wf 40 cannot learn a new placeholder and a person stays in the loop. Which token the master box holds today is not read. |
| OD3 | Delete the wf 40 job logs that hold a hidden slug? | Yes, once row H1 is live. | M20. The holder has the run ids; this public spec does not list them. A deleted log does not come back. |

Answered: owner HUM-10, t1 d6c53e6f, msg 3fa530a7, poll d1118c17, 2026-11-07 15:11Z, verbatim: "Answer 1: A — Yes, on like every other create Answer 2: Y — Yes, I mint it when asked". OD1 = yes: a paid checkout's workspace gets `fleet_seating` true.
OD2 = yes: the owner mints the fine-grained token when row H4 is ready, not before.

### 10.10 Rollout

In the order of `tasks.md` section 6. H1 goes first because the log is written on
every run. Named owner's go, each for its one call: the token (OD2), listing a real
desk box on dev and on prd, the sweep on prd, the seat backfill T12 on prd, T13.
wf 40's applies keep the standing go they have. None of these rows touches the drill
workspace by hand: after H2 its host should finish by itself, and after the prd
sweep and S6 its pin and seats. That is the owner's own test.

### 10.11 Amendment v0.7: the host starts from the create (H4, H5)

Owner HUM-10, t1 topic 4a5911f1, 2026-11-24, relayed by the dispatch holder,
verbatim: msg 671fdf87 "well that build should start automatically ..."; msg
b5e9dbec "improve the code so that it will be triggered as soon as somebody
click on the wui ...".

**The trigger.** The create in the WUI inserts the `tenants` row, and rdb 0015's
trigger queues its `tenant_hosts` row in the same transaction. The reserve on
the master box reads the open rows every minute, so it sees the click at most
one minute later. Its read is one read-only query per env through the proxy;
nothing is written when nothing is new. The hub does not call out: it cannot
reach the master box (only boxes reach the hub), and the placeholder can only be
made where the master overlay is (10.4, "Rejected"). A dispatch from the hub to
GitHub would need a new GitHub credential in Cloud Run (a GCP change, the
owner's go), and wf 40 still could not make the placeholder, so it would only
wait.

**What runs, in order, with no person:**

| step | what | when, worst case |
|---|---|---|
| 1 | the create (201) queues `tenant_hosts` `pending` | t0 |
| 2 | `do_spl_tenant_host_reserve` sees it: the stamped overlay line, the box sync, `gh secret set SPL_PRIVATE_CNF_YAML`, the read back, the row's detail | t0 + 1 min (cron), + its run |
| 3 | every other box pulls the overlay (`do_spl_private_overlay_pull`) | within 2 min of step 2 |
| 4 | the hold (`HOST_RESERVE_HOLD`, 5 min) ends; the next reserve run dispatches wf 40 for that env (`gh workflow run`) | t0 + 7 min |
| 5 | wf 40 adds the host: cnf push, 052 + 019 + 025 apply, the custom domain and the WUI probe, `tenant_hosts` `ready` | its run time: unmeasured here; row E1 measures it |

Worst case from the click to a reachable host: about 7 minutes to the start of
wf 40, plus wf 40's own run. Without the dispatch (the token lacks `actions:
write`, or the dispatch fails) wf 40's 15-minute schedule picks the row up:
about 22 minutes to its start. The schedule stays as the retry backstop, and so
does the reserve's minute cron: a run that fails after the overlay add publishes
on the next run (`<state>/unpublished`), and a refused dispatch is tried again.

**The token (OD2).** The reserve reads the box's GitHub credential, the
`ALL_CSI_GITHUB_TOKEN` line of the file `gh_box_token_file` names
(`csi-spl-orc/lib/bash/funcs/gh-box-token.func.sh`), as every other reader
does (owner HUM-10, t1 cb52b374, msgs a48d680a and 9c4d1f08, 2026-11-25:
the credential is on both boxes; SPL-6534). `RESERVE_GH_TOKEN_FILE`, a file
of the same form, overrides it. gh gets the parsed token only, never the whole
file. It fails fast when the file is missing, empty, a symlink, has no token
line or is readable by its group or other users (mode 600 or 400 only). A failed psql or proxy
call logs a fixed line and its rc, never its output, which may name a hidden
slug (the reserve runs from cron). The owner mints it: a fine-grained token, this repo,
`secrets: write`, plus `actions: write` for step 4. Nothing here asks for,
mints or stores one.

**Install, once the box credential is in place** (the orchestrator, from the
main checkout of each box, as the box owner user; the master box's cron line
names no token path unless `RESERVE_GH_TOKEN_FILE` is set for the install):

- the master box: `cd csi-spl-orc && DRY_RUN=0 ./run -a do_spl_private_overlay_install_cron`
- every other box: `cd csi-spl-orc && DRY_RUN=0 ./run -a do_spl_private_overlay_install_cron`
- check, any box: `cd csi-spl-orc && PRIVATE_OVERLAY_CRON_ACTION=check ./run -a do_spl_private_overlay_install_cron`

The same action installs the line of the box's role (the master box: the
reserve every minute; any other: the pull every 2 minutes) and drops the other
role's line.

**What changed against 10.4 / 10.5:** the reserve cron every minute (was 5), the
pull every 2 minutes (was 5), the hold 5 minutes and configurable (was 10), the
reservation's time in the overlay line (wf 40 reads only the secret's copy), the
dispatch of wf 40 past the hold, and a lock in `spl_private_add` (N1).

### 10.12 The apex asks the hub whether the address is up (SPL-9407)

Owner HUM-10, t1 topic 4c494412, 2026-12-24, priority one: a member of a hidden
workspace never got past "the address is not ready yet" on the apex, although
the workspace's host was up.

**The cause.** Before it moves a reader from the apex to a workspace's host, the
page read `<host>/build.json`. The served `connect-src` lists the hosts of cnf
`env.dns.mapped_tenants`, where a hidden workspace is only its placeholder
`ws-hidden-NN`. The browser refused the read, the page took that for "not up",
and asked again for ever. It held for every hidden workspace.

**What it does now.** `GET /v1/view/host/{tenant}`, on the api host the CSP
already names:

| caller | answer |
|---|---|
| a member of the workspace, any page | 200 `{"tenant": "<id>", "host": "ready"}` when `tenant_hosts.status` is `ready`, else `"waiting"` (no reason is given: that stays on the operator page) |
| signed in, not a member (a demo seat outside the demo workspace is none) | 404 `not_found` |
| signed in, no such workspace, or not a name | the same 404, byte for byte |
| signed out | 401 `view_door`, whatever the name |

- The page goes when the hub says `ready`. When it does not, the page still reads
  `<host>/build.json`: that gets through for a mapped host, so a signed-out
  visitor's link to one works as before.
- Neither: the waiting page, asked again every 30 s.
- A sign-in return (`?tenant=`) to a host the page cannot see stays on the apex,
  the sign-in form usable. Once signed in, the hub is asked again and the page
  goes to the workspace, to the page asked for (`?redirect=` on `/login`).
- The CSP is unchanged: no hidden name and no wildcard in it.
- Found by the Chrome test: the page called the browser's `fetch` as a method of
  its own object, which Chrome refuses ("Illegal invocation"), and read the throw
  as "no answer". So `GET /v1/view/locate/{id}` was never sent either, and an old
  apex link of another workspace's topic stayed on the apex. Both are sent now.
- Found by the same test: on a cold load of a prerendered page (`/login`, `/`)
  the hydration drops the query from the address for a moment, and the page read
  `?tenant=` in that moment. It now reads the address as the document loaded it.

Tests: `internal/hub/host_state_test.go`, `tests/unit/tenant-host-boot.test.mjs`,
and in Chrome under a CSP that omits the host,
`tests/e2e/tenant-host-hop-csp.test.mjs`.

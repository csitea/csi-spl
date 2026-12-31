# 060: hourly role rotation (orchestrator and dispatchers)

Status: **specified** (2026-10-02, CLE-77941). Being built in two lanes:
orchestrator rotation CLE-77939, dispatcher rotation CLE-77940.
Version: 1.7 (change log: section 11).
Plan: [plan.md](plan.md). Tasks: [tasks.md](tasks.md).
Related: [SPEC-spool-fleet-roles.md](../../doc/md/SPEC-spool-fleet-roles.md)
(the roles, the leases, the ask book), [058 the fleet on many machines](../058-multi-machine-fleet/spec.md)
(names `<ID>@<box>`, ids 001-003 reserved per box), CLE-77935 (a stalled
master gives up its lease).

## 1. What the owner asked for (verbatim, 2026-10-02 ~04:25Z)

> "create proper specs for this because it is crucial for the operation of the whole system"

| # | owner requirement | FRs |
|---|---|---|
| R1 | "on HOURLY basis the orchestrator creates a summary of this role and current session and spawns another orchestrator with the new CLE-001 (some how renames itself) and there is a new claude code instance doing the work of the orchestrator ... because you blow off your token limits all the time" | FR-001..FR-004, FR-010..FR-019, FR-040..FR-043, section 6 |
| R2 | "the same should happen on hourly basis to the master dispatcher and the fail-over dispatcher ... so it should be the failover who should take this responsibilities and that the orchestrator should re-create the failover too" | FR-020..FR-031 |
| R3 | "this could be triggered with cron on hourly basis, but starting at the 5th minute of each hour" | FR-050..FR-053 |
| R4 | "the new instances should be started with auto mode on and dangerously skip permissions" | FR-060..FR-063 |
| R5 | "this should be scripted as much as possible - it should be mechanical - and not strong decision making requiring tokens" | FR-001, FR-005, FR-040, FR-070..FR-074 |
| R6 | standing rules: agents run as the agent user only (`SPOOL_AGENT_USER`); one agent = one small task; `<ID>@<box>` naming, CLE-001/002/003 reserved per box (058); a multi-machine fleet (the home box + `sat`) under ONE fleet lease (orch + dispatch roles, CLE-77911) | FR-006, FR-007, FR-044, FR-045, section 7 |
| R7 | "I need not only you to restart, but to make sure that no dispatcher would run longer than 30 min without restart" (HUM-10, 2026-11-04 ~11:20Z, SPL-4795) | FR-044, FR-046, FR-050 |
| R8 | "ok , but we should have also the stand-by orchestrator switch at least on 2h basis"; "is it the case that the current spool daemon serice does not enforce that" (HUM-10, 2026-11-04 ~16:3xZ, SPL-4807) | FR-010, FR-044, FR-047, FR-053 |

The owner answered four design questions through CLE-001 (2026-10-02
~04:30Z, msg `db90b283`). These answers are binding:

| # | decision | FRs |
|---|---|---|
| D1 | a session that is busy at the trigger is rotated ANYWAY, on schedule, even mid-task. The new session picks up from the handoff, so the handoff captures in-flight work mechanically: open asks, the last outbox and inbox items, and the last terminal lines | FR-011, section 6 |
| D2 | a new session that fails to start or never acks: KEEP THE OLD session in the role, and ALERT (an ask in the ask book plus a DM to the owner) | FR-013, FR-014, FR-027, FR-075 |
| D3 | orchestrator at `:05`, dispatchers at `:15` (`5 * * * *`, `15 * * * *`), so the new orchestrator is in place when the failover is re-created | FR-050, FR-051 |
| D4 | the old session ends with `/exit-clean`, and is force-killed if it is not gone after 5 min | FR-015, FR-016 |

Why it matters: a role session re-reads its whole context on every turn, and
the orchestrator and master dispatcher run all day. Measured on the home box
2026-10-02 04:00Z (`ps -o etimes`, n=1 each): `CLE-001`, `CLE-002` and
`CLE-003` had each been up about 34 200 s, roughly 9.5 h on one resumed
session. All three were already on their second login after the first hit
its weekly limit on 2026-10-01.

## 2. Words

| word | means |
|---|---|
| **role** | `orch` (`CLE-001`), `master` (`CLE-002`), `failover` (`CLE-003`); the ids come from `lease.conf` (`LEASE_ORCH`, `LEASE_MASTER`, `LEASE_FAILOVER`) |
| **old / new session** | the claude process holding the role id before the rotation / the one the rotation starts under the SAME id |
| **acting** | the session named by the role's local lease file (`lease.orch`, `lease`): its own id and box, at most 180 s old (fleet-roles 4.1). Only the acting session routes, spawns or posts |
| **handoff** | the markdown file the script writes for the new session (section 6) |
| **ack** | the new session's first command, run before it reads anything: it says the session took the role and reads the handoff and its inbox next (FR-041, SPL-8478) |
| **run id (`rid`)** | `<UTC yyyymmddThhmmZ>-<role>`, one per attempt; every log line and file of the attempt carries it |
| **idle pane** | `classify_screen` (`agent-state.inc.sh`) = `idle` and the visible screen byte-identical over `ROTATE_IDLE_SEC` (10 s) |
| **stalled pane** | the CLE-77935 rule: the pane footer matches `LEASE_STALL_RE` (usage limit, `/login`, invalid key, onboarding, trust screen) |
| **retiring window** | the old session's window after the rename of FR-007 |

## 3. User stories

- **US1 (owner).** Every hour the orchestrator's work moves to a fresh claude
  session under the same `CLE-001@<box>`, so no session re-reads a 9-hour
  transcript. I do nothing, and no ask I sent is dropped.
- **US2 (owner).** Every hour the master dispatcher is replaced by a fresh
  session while the failover covers for it. The failover is then re-created
  too, so no dispatcher session lives much beyond an hour.
- **US3 (lane agent).** I keep sending to `CLE-001`, `CLE-002` or
  `--to orchestrator` as before. My message reaches whichever session holds the id, and
  nothing is lost across a rotation.
- **US4 (operator).** One command shows each role's last rotation, its phase
  and its last skip reason. One switch turns rotation off on a machine.
- **US5 (fleet).** With two machines, rotation never moves a lease to the
  other machine, never has two acting orchestrators and never has two masters.

## 4. Functional requirements

### 4.1 Common to every role

- **FR-001** Rotation is a bash run action per role in `csi-spl-orc`:
  `do_spl_orch_rotate` (orch) and `do_spl_dispatch_rotate` (master +
  failover). No step calls a model to decide, summarise or write. The only
  model work is the new session reading what it is given and running the ack
  command.
- **FR-002** Every step writes ONE log line
  `<UTC ts> <rid> <PHASE> <OK|SKIP|WAIT|FAIL|PLAN|ABORT> <detail>` to
  `<spool root>/dispatch/rotate.log`. Both roles write to this one file, so
  a single tail shows the whole hour. The current phase is also kept in
  `<spool root>/dispatch/rotate.<orch|dispatch>.state` (`<rid> <phase> <epoch>`).
- **FR-003** A run can be resumed. The next run reads the `.state` file and
  either continues the phase, when its effect can be checked (such as "the
  new pid is live"), or runs that phase's failure path. A role never has two
  rotations at once. The ctx records the run's pid and start tick
  (`ROTATE_RUN_PID`, `ROTATE_RUN_START`). A ctx whose run is gone before
  anything was spawned (GATE, HOLD, QUIESCE, HANDOFF, REFRESH, no new pid) is
  not resumed: it ends as `ABORT STALE` (a switched lease.conf and the hold go
  back), with no FAIL and no owner alert, and the run starts a new rotation
  under its own id. A ctx whose run is still alive is left to it
  (`GATE SKIP ... is still run by pid`). SPL-1837, 2026-10-14: a resumed
  GATE of a killed run raised a false owner alert.
- **FR-003a** A run started from inside a pane its QUIESCE interrupts (the
  orch pane; the master or failover pane) re-runs itself detached (`setsid`,
  same environment), logs `GATE SKIP inside: ... re-run detached`, and ends;
  its output goes to `<spool root>/dispatch/rotate.<orch|dispatch>.detached.log`.
  The Escape would otherwise kill the run with its own tool call (SPL-1837,
  `20261014T0914Z-orch`). A detached run still inside refuses, never loops.
- **FR-004** One `flock` per role (`rotate.orch.lock`, `rotate.dispatch.lock`).
  A busy lock = `SKIP locked`, exit 0.
- **FR-005** `DRY_RUN=1` is the default from a shell: one `PLAN` line per
  step, nothing touched. The cron line passes `DRY_RUN=0`.
- **FR-006** Every new session is started:
  - as the agent user (`SPOOL_AGENT_USER` from box.env);
  - through `spawn-window.sh claude <ID>` with `SPAWN_REUSE_ID=1`: the same
    spool dir, so the same inbox and archive.
  - in a working dir that is never a home dir (`spl_rotate_workdir`,
    SPL-2715): `ROTATE_WORKDIR`, else the id's newest registry rundir (on a
    seat switch, the other end's too), else the old pid's cwd (read as root,
    `ROTATE_PRIV`, when the caller cannot), else for a role id the role's
    checkout (`ROTATE_ROLE_WORKDIR`, default the tree the code runs from).
    None of them = the step FAILs with the reason. In a home dir Claude reads
    `<home>/.claude/settings.json` as project settings: on 2026-10-20 (one box,
    rid `20261020T0905Z-orch`) a hook there denied every Bash call and the
    successor never acked.

  The spawn rewrites the identity map `agents/<ID>.json` for the new pid. The
  rotation checks that `ai_pane_of <ID>` resolves to the NEW pane before it
  waits for the ack. A session started as the box user is a `FAIL`: the
  `ps -u <box user>` check of the box CLAUDE.md must print nothing.
- **FR-007** Naming:
  - the new session's window is `<ID>@<box>` (058 F5), in the same tmux
    session as the old one, with the same claude `--name`;
  - when the new one starts, the old window becomes
    `<ID>-<UTC hhmm>Z-retiring`;
  - `spool_id_of_window_var` parses the retiring name as no id (it fails
    `SPOOL_ID_RE`), so pokes, `spool_pane_of` and `--agent <ID>` lookups by
    window name never land on it;
  - on a failure path the old window gets its name back.
- **FR-008** A role is rotated only when its old session is at least
  `ROTATE_MIN_AGE` (3300 s) old (`ps -o etimes`). That way the next `:05`
  catches a session started at the previous `:05`, despite a few minutes of
  drift. A younger session = `SKIP young`.
- **FR-009** A stalled pane (CLE-77935) is not rotated: the new session
  would run on the same login and stall too. The run logs
  `SKIP stalled <footer text>` and sends the orchestrator one note per
  distinct footer. The CLE-77935 lease rule already moves a stalled master's
  lease to the failover. The footer is the rows below the last input rule
  (`───`) of the pane, never the transcript or the prompt line above it: a
  reply that quotes "limit resets" is not a stall (SPL-3483, 2026-10-25). A
  screen with no rule (a full-screen login picker) is read by its last rows.
  The lease's stall check (`spl_lease_stall`, `spl_lease_footer`) reads the
  same footer, plus the last turn above the input box when it is the CLI's
  own answer to a prompt (`⎿` rows, no `●` reply: the idle-at-the-limit
  banner); the spinner is still read above the box (SPL-3736).

### 4.2 The orchestrator (`CLE-001`)

There is no standby orchestrator inside a machine, so the new session starts
while the old one still exists. The old one is first stopped mid-turn, so
it cannot act during the overlap.

- **FR-010** Gates, in order. Each failure is a `SKIP`, exit 0:
  1. the switch is on (FR-090);
  2. `lease.conf` names `LEASE_ORCH`;
  3. this machine holds the orch lease (FR-044): `lease.orch` names
     `<LEASE_ORCH>@<this box>` and is fresh; on a standby machine the seat
     passes only when it is `ROTATE_ORCH_STANDBY_MAX_AGE` old (FR-047);
  4. exactly ONE live claude process carries `SPOOL_AGENT_ID=<LEASE_ORCH>`.
     None = `SKIP absent`. Two or more = `SKIP duplicate`: a rotation is in
     flight or a stray is running, so the orchestrator gets a note;
  5. the FR-008 age;
  6. not stalled (FR-009).
- **FR-010a** Lane rotation (`do_spl_lane_rotate`; its other skips are in its header) never touches a seat under a human hold, `<id>/.human-hold` holding an epoch in the future (`do_spl_wd_hold`): `SKIP human hold for N min` in the tick and `GATE SKIP` in the worker, before any quiesce or kill; a garbage hold is no hold (SPL-2431). A hold that ended less than `ROTATE_LANE_HOLD_GRACE` (120 s) ago still skips the seat, logged `SKIP human hold lapsed less than 120s ago`, so its owner can renew it; `do_spl_wd_hold MIN=0` lifts it at once. The worker reads the hold again right before the QUIESCE and right before the old session's `/exit`: a hold that came in meanwhile ends the run as `ABORT HELD`, the new session is closed and the old one keeps the lane. Once `/exit` is typed a new hold no longer stops the rotation. The warning names the earliest start, `ROTATE_LANE_WARN_LEAD` (120 s) after it is sent (kept as `<pid> <epoch>` in `lifetime/rotate.lane.warned`), and no START fires before it: `DEFER warned: no start before <UTC>`; from then on the first quiet point or the deadline counts as before. Why (SPL-8038, one box, 2026-12-15): a seat whose hold lapsed at 11:06:54Z was warned "rotation at 11:09Z" at 11:07:34Z and started at 11:07:36Z; the renewed hold landed at 11:08:00Z, and the browser in which a human had signed in was closed. A seat with a signed-in browser and no hold is not detected: set a hold. Test: `lane-rotate.tst.sh` cases 18 and 42.
- **FR-010b** Lane rotation never starts a session for a lane whose vendor is on its usage limit (SPL-3779; a box on 2026-10-27, rid `20261027T0237Z-lane-a-751`: agy on "Individual quota reached" was spawned, `FAIL ACK` after 600 s, again every `ROTATE_LANE_RETRY`). Before the warning and the SPAWN the tick asks the readers the role rotations and the spawn placer already use (`spl_lane_rotate_limit`): claude `spl_rotate_claude_out` (its limit line only), grok `spl_rotate_grok_out`, agy `spl_spawn_place_agy_out` (a live a- seat's S2 kind=limit or quota banner: live = listed in a fresh `dispatch/agent-run.tsv`, and none older than an answered probe `dispatch/vendor-probe/agy.ok`, SPL-3846), mistral and qwen `_spl_lane_mix_limit`. A limit logs `SKIP <id>: <vendor> is on its limit until <UTC> (<evidence>)` (the worker: `GATE SKIP`); it is no failure (no `rotate.lane.last`, no note), and the lane is judged again every tick, so it rotates once the verdict clears or ages out. Test: `lane-rotate.tst.sh` case 22. The tick reads each vendor's limit once (the verdict is the vendor's, not the lane's), and the watchdog-dir scan of `spl_rotate_claude_out` / `spl_rotate_grok_out` reads the registry once and stats every verdict file in one call (SPL-4358, 2026-10-30: one read per lane at 54..90 s each held `tick.lock` from <=05:56Z to ~06:58Z on a loaded box, 3 starts an hour, lanes at 177 min; after: 0.35 s a claude read, n=1). Test: `lane-rotate.tst.sh` case 27. A SPAWN that stops on a vendor's limit dialog (`grok weekly limit`, `usage limit`) records it, `<epoch> <id> <dialog>` in `dispatch/lane-rotate/limit.<kind>`, and when no reader says so the next ticks and the worker `SKIP` on that record, the first failure being the only one counted (SPL-4590, rid `20261030T0555Z-lane-g-523`: no grok seat of that box had an S2 limit verdict, the old session wrote clean ones, so every `ROTATE_LANE_RETRY` spawned and failed until the reset). The record ends with its reader's window (grok `ROTATE_GROK_LIMIT_FRESH`, claude `ROTATE_CLAUDE_LIMIT_FRESH`, else `LANE_MIX_LIMIT_FRESH`), or earlier when a seat of that vendor started after it has a verdict without a limit written at least `ROTATE_LANE_LIMIT_PROOF` (300 s) after its start; a session older than the record lifts nothing. It stays on the box that saw the dialog. The dispatch rotation writes and reads the same record (FR-046, SPL-7073). Test: `lane-rotate.tst.sh` case 28.
- **FR-010d** Lane rotation never rotates a role seat (SPL-4501). Left out, every tick and again at the worker's gate: the lease.conf `LEASE_ORCH` / `LEASE_MASTER` / `LEASE_FAILOVER`, each also as its live seat (`spl_fleet_seat_id`: lease.conf `c-002` whose seat runs as `g-002`), the orch and dispatch lease holders on this box, and every id a role rotation in flight acts on (`spl_lane_rotate_role_inflight`: `rotate.orch.ctx`, `rotate.dispatch.ctx` or `role-failover/rotate.failover-*.ctx` in a phase other than DONE, FAIL, ABORT or ALERT, saved within `ROTATE_HOLD_MAX`; its seat from the handoff file name and both ends of its seat switch). The tick logs `<id> SKIP role seat: the role rotation <rid> acts on <id>`, the worker `GATE SKIP role seat: ...`. Why: on 2026-10-31 the master rotation `20261031T1115Z-master` flipped `LEASE_MASTER` g-002 -> c-002 at 11:16:00Z (its seat switch, before the ack); the tick at 11:16:15Z no longer read g-002 as a role seat and started `20261031T1116Z-lane-g-002` on the same pid; both failed their ack and rolled back. Test: `lane-rotate-role-seats.tst.sh` (red control: the in-flight read emptied rotates g-002).
- **FR-010e** Lane rotation never cuts a pre-push or push gate at its deadline (SPL-4820). A busy lane is rotated anyway once it reaches its stagger deadline (`ROTATE_LANE_MAX_AGE` less `ROTATE_LANE_SLOT` per round), except while a descendant of its agent process matches `ROTATE_LANE_GATE_RE` (default `do_check_pre_push|git push`, a subset of `ROTATE_LANE_BUSY_RE`): then the tick logs `<id> DEFER gate: running '<command>' for N min (...)`, one line per change, and judges it again every tick, so it rotates on the first tick after the gate ends. The youngest matching descendant decides, so an old hung `git push` never hides a younger live gate. No age cuts a live gate (SPL-7618): `ROTATE_LANE_GATE_MAX_AGE` defaults to 0, no cap, and the DEFER line reads `(never cut: rotated when it ends)`. Why: the 7200 s cap of SPL-4820 cut c-049's `PRE_PUSH_TIER=full` gate on 2026-12-09 at 120 min (started 18:34Z, rotated 20:34Z, `lane-rotate.log`: `START rotate ... (gate past ROTATE_LANE_GATE_MAX_AGE, 120 min)`), about 1 min before its verdict as the issue records it; a gate's wall grows with the box's load, so no fixed cap fits, and the SPL-7644 panels counted 30 gate kills in 14 days. A gate that hangs for good keeps its lane; `do_spl_agent_age_check` reports the session past `ROTATE_LANE_REPORT_AGE`. An operator may set a cap again (`ROTATE_LANE_GATE_MAX_AGE` > 0 in `rotate.conf`): a gate older than it is then taken as hung and the lane is rotated anyway, the handoff naming that gate (`running '<command>' (gate past ROTATE_LANE_GATE_MAX_AGE, N min)`), not an older busy match. The cap, when set, is per gate, and a gate's own subshells (same command line, younger start) are not separate gates: the search stops at a match. Back-to-back gates with no tick between them chain. The cap: the full tier's wall on the home box, `~/.cache/csi-spl/pre-push.log` 2026-10-28..11-04, PART lines with `tier=full` grouped per (tree, HEAD), a new run when a part repeats, runs of 35 distinct parts with no FAIL: p50 ~1535 s, p90 ~3750 s, max 4815 s (n=94; 12 over 3600 s), (the 7200 s default of SPL-4820 cleared that max by about 40 %, and still cut c-049). Known limits: the match is on command text, so a command that only names `do_check_pre_push` (a log grep) defers too, up to the cap; `git -C <dir> push` and `git -c k=v push` are not matched. A session may therefore run past 60 min while its gate runs; `do_spl_agent_age_check` still reports it after `ROTATE_LANE_REPORT_AGE`. A gate the agent runs under `setsid` is no descendant and is not seen, but it also does not die with the session: `do_spl_push_master` runs its push (and so the pre-push hook's gate) in a `setsid -f` worker, and RETIRE signals only the agent's pid. Why: c-850 lost two `PRE_PUSH_TIER=full` runs on 2026-11-04 (10:56Z, 11:58Z), each about 60 min in with 0 FAIL, to "rotated anyway". Test: `lane-rotate.tst.sh` case 29 (red control: without the fix the gate lanes are rotated mid-gate; c-294 the youngest gate decides, c-295 the handoff names the gate past the cap, c-296 a younger subshell of the gate does not reset its age; those three run with the cap set to 7200) and case 38 (SPL-7618: the Bash tool's and the hook's gate shapes, 121 min old, are deferred with no cap and rotated on the tick after they end; control: an idle lane rotates on time; red control on origin/master: both cut, `gate past ROTATE_LANE_GATE_MAX_AGE, 121 min`).
- **FR-010b** The GC agent (`do_spl_gc` `restart`, `spl-gc.func.sh`) restarts a lane only after a poke on an earlier pass with no heartbeat progress since; progress unknown (`-`: agy writes none) is never "no progress": a changed or other pane, or a post, ack or session since the poke, is `MOVED`, no restart. An id with two panes is judged in the one whose process carries `SPOOL_AGENT_ID=<id>`, and `do_spl_agent_restart` keys the session, rebirth and restart counts to the id's first open registry row, so they carry across rotations and restarts (SPL-2443).
- **FR-010c** The spawn a rotation runs in its new pane never prompts: its fetch of the seat's main checkout (`spawn-core.inc.sh` `_spawn_worktree`, `git-fetch-fresh.sh`, the only network git call from the rotation to the new session) runs with `GIT_TERMINAL_PROMPT=0` under `SPAWN_FETCH_TIMEOUT` (60 s), and a failed or timed-out fetch is one `WARN: spawn fetch: ...` line naming the repo; the worktree starts from the last fetched trunk. A seat in another repo with an https origin that wants a login stopped its new pane on `Username for ...` until the 120 s start wait failed SPAWN, every retry (one box, rid 20261022T1101Z-lane-c-179; SPL-2864, test `spawn-agents/tests/test-spawn-fetch-no-prompt.sh`, red control included). A failed SPAWN still closes its own new window by pane id (`spl_rotate_restore`), never the old one.
- **FR-011** QUIESCE (owner D1: a busy session is rotated anyway):
  - wait up to `ROTATE_IDLE_GRACE` (60 s) for an idle pane;
  - still busy: send `Escape` to the old pane, which interrupts the current
    turn, and wait up to 30 s for idle;
  - a permission or choice dialog on screen: `Escape` as well;
  - still not idle: rotate anyway, and the log line says
    `QUIESCE WAIT busy-rotated`.

  QUIESCE runs BEFORE the handoff is written. The handoff therefore captures
  the screen where the turn stopped. When QUIESCE sends `Escape`, it records
  the UTC second for the run (`quiesce-esc.<rid>`) and, once the pane turns
  idle with an empty composer (never over unsent text or a dialog), types
  `: 'ROTATION <rid>: Escape by the rotation script, not by a human'` and
  `Enter` into the pane so the interrupted session sees it too. Both handoff
  writers (`spl_rotate_handoff` section 2 and `spl_lane_rotate_handoff`
  section 1) write `quiesce: interrupted by rotation <rid>, at <utc>` (or
  `busy-rotated, Escape by rotation <rid>, at <utc>`) only when that stamp
  matches the run; an interrupt with no rotation Escape stamp names no
  rotation and stays a human stop, and every rotation seed carries
  `spl_rotate_stop_rule` (an "owner stop" in a retire or handoff report
  needs an owner msg id or the owner's typed words). Test: `orch-rotate.tst.sh`
  case 27, `lane-rotate.tst.sh` case 41 (SPL-8842).
- **FR-012** HANDOFF: the script writes the handoff (section 6) before
  anything is spawned. A source that fails shows
  `UNAVAILABLE: <why>` and never blocks the rotation.
- **FR-013** SPAWN: the old window is renamed (FR-007), then the new
  session starts with the seed of FR-040. If no pid appears within
  `ROTATE_START_WAIT` (120 s), or `ai_pane_of` still points at the old pane:
  - the new window is closed;
  - the old window gets its name back;
  - `FAIL spawn` and an ALERT (FR-075).

  The old session keeps the role (owner D2).
- **FR-013a** The start check (`spl_rotate_start_check`, rotate-lib; the
  same in `spl_ars_spawn` of `do_spl_agent_restart`, phase `RS-SPAWN`):
  up to `ROTATE_START_CHECK_WAIT` (45 s) for the new session's input box. A
  known dialog of `start-check.inc.sh` fails the start at once, never
  answered, with one `SPAWN WAIT <pane>: a '<dialog>' dialog; screen: <last
  rows>` line before the `FAIL`. One exception, the login gap (SPL-6615,
  rid `20261126T1245Z-master`, `%9200`): two boxes share one Claude
  credential; about 5 min before its expiry both refresh, the loser writes
  empty tokens (`expiresAt` 0), and the login check heals it within one
  cron tick. On `auth/login`, when the agent user's credential
  (`agent-login-cred.sh stat`, slot 2 for a `ROTATE_CLAUDE_CONFIG_DIR`
  start) is wiped (`expiresAt` 0) or was written under
  `ROTATE_LOGIN_RACE_AGE` (90) s ago, the run waits up to
  `ROTATE_LOGIN_RACE_WAIT` (90 s: one tick plus a margin) for a credential
  with an expiry that probes ok (`agent-login-cred.sh probe`, once per new
  credential). Then the parked session is signalled (TERM, KILL, nothing
  typed), its window closed, and the start runs ONCE more; that second start
  is checked the same way, with no further retry. A credential that stays
  wiped, or an `auth/login` on an older live credential, fails as before,
  with its ask. Each step is a `SPAWN WAIT` line. Tests:
  `dispatch-rotate.tst.sh` case 14b, `agent-restart.tst.sh` case 13c.
- **FR-014** ACK: the script waits up to `ROTATE_ACK_TIMEOUT` (900 s) for the
  ack (FR-041). On a timeout:
  - `/exit` is typed into the NEW pane, and its process is killed after 30 s;
  - its window is closed and the old window gets its name back;
  - `FAIL ack` and an ALERT (FR-075).

  The old session keeps the role (D2). The script then types into the old
  pane one line naming the handoff path:
  `Rotation <rid> failed; you keep the role. Read <path> for anything you were interrupted on.`
- **FR-015** RETIRE (owner D4): after the ack, the script types `/exit-clean` +
  Enter into the OLD pane, then waits `ROTATE_EXIT_WAIT` (300 s) for its pid
  to go, then sends SIGTERM, waits 30 s, then SIGKILL. Each signal is logged.
  If the process is still alive after SIGKILL: `FAIL exit` and an ALERT, and
  the next run's duplicate gate (FR-010) refuses until a human clears it.
- **FR-015a** Lane rotation (`do_spl_lane_rotate`) never leaves two sessions
  of one id behind (SPL-3982). Rid `20261027T1612Z-lane-c-423` had a
  session restored by hand at 15:16Z. Its RETIRE logged `/exit into %1110` at
  16:14:37Z and its next line at 16:56:43Z, and both sessions acted on the
  same owner topic in between. The calls between those two lines are tmux
  captures, one keypress and `sleep 1`, and none of them had a time bound.
  Which call hung is unproven: no trace exists. The same tmux server served
  the other rotations of that window in about 2 s.
  - Each tmux call of RETIRE is bounded by `ROTATE_LANE_TMUX_TIMEOUT`
    (15 s; `spl_rotate_tmux` honours `ROTATE_TMUX_TIMEOUT`). A call that
    times out reads as "no input box", so the old pid gets its SIGTERM
    (FR-015) by its own pid.
  - Before CLOSE's checks, every other live process of the id that sits in
    a tmux pane of its own (a hand restore started after GATE counted one)
    is retired the same way: `/exit`, its restore wrapper, TERM, KILL by its
    own pid, then its window is closed. A process of the id in the NEW pane
    (a child of the new session) or in no pane is logged and left, and
    CLOSE's one-process check counts it.

  Tests: `lane-rotate.tst.sh` cases 25 (a hung old pane) and 26 (an extra
  session; control: one in the new pane is left).
- **FR-016** `/exit-clean` from a retiring window must close ITS OWN window,
  never the new one. `tmux-close-window.sh --agent <ID>` resolves a window
  by the name that carries the id, which after FR-007 is the NEW window.
  So:
  - when the caller's own pane (`$TMUX_PANE`, `$CLE_TMUX_PANE`) sits in a
    retiring window of that id, the script closes that pane's window;
  - otherwise, if the caller's pane and the `--agent` window differ, it
    refuses.

  The exit-clean report goes to the orchestrator as usual. The
  `do_spl_lane_put` "done" step does nothing for a role id: role ids have no
  lane row.
- **FR-017** CLOSE: if the retiring window is still open (the deferred close
  did not run), the script closes it by its window id, never by name. A lane
  rotation reads that id (`ROTATE_OLD_WIN`) from the old pane at GATE and
  keeps it in its ctx, because an agy pane closes with its CLI at RETIRE
  while the window's notice strip (`spool-notice-pane.sh`) keeps the window
  up (SPL-7665). It never kills the new pane's window, and CLOSE logs FAIL
  when the old window is still in the window list after the kill. It then
  checks three things:
  - one live process carries the id;
  - `lease.orch` names `<ID>@<box>`, and the fleet renew follows the new
    pid. The lease is keyed by id, so the rotation writes no lease and leaves
    no gap;
  - the identity map points at the new pid.

  Then `DONE`, and a `result` note to the new session on task
  `orch-rotate-<rid>` with the `rid`, the handoff path and the counts.
  - **Notice strips and orphan detection (SPL-7818)**:
    `spool_show_notice_pane` (`csi-spl-orc/src/bash/features/spawn-agents/lib/spool-poke-queue.inc.sh`)
    starts (`split-window -c`) and respawns (`respawn-pane -k -c`) every
    `spool-notice-pane.sh` strip in the seat's own spool dir
    (`$SPOOL_ROOT/<id>`), never inheriting a caller or agent worktree cwd
    (`SPOOL_NOTICE_PANE_V=9`; `SPOOL_NOTICE_RECORD_V` stays `1` so live logs
    are not rotated). In `csi-spl-utl/src/bash/run/orphan-process-reap.func.sh`,
    a non-test-fixture process (or its child) belonging to a live seat — via
    its live tmux pane (`list-panes` in a live seat window or `@spool_notices`
    pane), its cmdline naming a live agent's spool dir (`<spool_root>/<live id>/...`),
    or a notice strip (`spool-notice-pane.sh` / `tail`) for a live seat's
    `.pokes/notices.log` — is never listed or signalled, whatever its cwd.
- **FR-018** After SPAWN the old session gets no new input: pokes resolve to
  the new window (FR-006, FR-007), and nothing is typed into the old pane
  except FR-014's failure line and FR-015's `/exit-clean`.
- **FR-019** An ask (fleet-roles 4.3) that the old session acked but did not
  close stays open in the ask book. The new session sees it in
  `do_spl_orch_inbox` and re-acks it as the same `<ID>@<box>`.

### 4.3 The dispatchers (`CLE-002` master, `CLE-003` failover)

The failover covers the master's rotation through the existing lease, and is
then re-created itself. **The ids stay bound to their roles.** `lease.conf`
is never rewritten to swap `LEASE_MASTER` and `LEASE_FAILOVER`:
- 058 3.0 reserves `CLE-002` = master on every box;
- every brief and agent sends owner text to `CLE-002`. After a swap, those
  messages would land in a standby session that reads them but never acts.

- **FR-020** PRECHECK. Each failure is a `SKIP`, exit 0:
  - the switch is on;
  - `lease.conf` names both ids;
  - this machine holds the dispatch lease (FR-044; a standby machine
    refreshes its seats in place instead, FR-046);
  - `rotate.dispatch.last` is older than half `ROTATE_DISPATCH_MIN_AGE`
    (1200 s), and the master's process at least `ROTATE_DISPATCH_MIN_AGE`
    old (FR-046; the orch rotation keeps `ROTATE_MIN_AGE`, 3300 s).

  If an orch rotation of this machine is between SPAWN and DONE, the run
  waits up to `ROTATE_SEQ_WAIT` (600 s) for it, then logs `SKIP orch-busy`
  (FR-051).
- **FR-021** HEAL: when M or F has no live claude process, the script spawns
  the missing one (same id, FR-006, with the dispatcher brief
  `do_spl_dispatch_setup` renders) and does nothing else this hour. This
  keeps the box from ever having zero dispatchers.
- **FR-022** A stalled M (FR-009) gives `SKIP stalled`: the CLE-77935 rule
  has already moved the lease to F, and a new M would stall too.
- **FR-023** HOLD: the script writes `<spool root>/dispatch/rotate.hold`
  (`<LEASE_MASTER> <epoch> <rid>`). While the hold is younger than
  `ROTATE_HOLD_MAX` (1800 s), `spl_lease_agent_able` (the CLE-77935 gate)
  treats M as unable, so:
  - the renew loop stops renewing for M;
  - the watch loop and the fleet loop's local-candidate pick skip M;
  - each of these logs one line.

  F takes the lease by the existing path: written under `lease.lock`
  locally, or by the fleet CAS `<M>@<box> -> <F>@<box>`, on the same
  machine. The script waits up to `ROTATE_PROMOTE_WAIT` (240 s) for the
  local lease file to name `<F>@<box>`. On a timeout it removes the hold,
  logs `FAIL promote`, and M keeps acting. F is told `ACTIVE` by the lease
  loop, as on any promotion, and works M's unread inbox. From here on, the
  old M stands by: the lease file no longer names it.
- **FR-024** A hold older than `ROTATE_HOLD_MAX` is ignored by the loops with
  one `WARN` in `lease.log`. A crashed rotation therefore cannot pin the
  lease on F.
- **FR-025** QUIESCE M (FR-011 rule), then HANDOFF for M (section 6). The
  handoff includes the list of messages still unread in M's inbox.
- **FR-026** SPAWN M:
  - the old M's window is renamed (FR-007);
  - a new session starts under the same id (FR-006) with the dispatcher brief
    as its seed. The brief's first step is "read your inbox";
  - the handoff reaches the new M as a spool `task` in its inbox, on task
    `dispatch-rotate-<rid>`, naming the handoff path and the ack command.

  The old M stays alive and idle until the ack. That lets D2 keep it.
- **FR-027** ACK M, within `ROTATE_ACK_TIMEOUT` (600 s), by FR-041. If no
  pid appears, or no ack arrives:
  - the new M is killed and its window closed;
  - the old window gets its name back;
  - the hold is removed, so the old M renews and takes the lease back by the
    existing handback;
  - `FAIL spawn|ack` and an ALERT (FR-075).

  The old M keeps the role (D2).
- **FR-028** RETIRE the old M (FR-015 and FR-016: `/exit-clean`, 300 s,
  TERM, KILL). Then RELEASE:
  - the hold is removed;
  - the new M (the only `CLE-002` process left) renews and takes the lease
    back by the existing handback (fleet-roles 4: "the master's own renewal
    is the handback");
  - F is told `STANDBY`;
  - the script waits up to `ROTATE_RELEASE_WAIT` (600 s) for the local
    lease file to name `<M>@<box>`. A timeout = `FAIL release` and an
    ALERT. F keeps acting, so dispatch never stops.

  SPL-5333: in fleet mode nobody writes the lease back at RELEASE. The fleet
  loop moves it: the new M shows able on its next tick, then the same-box
  seat move waits `LEASE_SEAT_HOLD` (2) ticks in a row (SPL-3069). Under load
  the ticks are 100 to 250 s apart; a gap over 2 x `LEASE_STALE` (360 s, the
  keeper's hung-loop age) restarts the count. Until SPL-6236 the bound was
  `LEASE_STALE` itself: sat ticked 228 s and 190 s apart on 2026-11-22
  05:55-06:03Z, the count restarted every tick and 20261122T0545Z-master
  ended `RELEASE FAIL`. On sat, n=55 master releases (2026-11-10 and 11): the lease came
  back after 78 to 484 s (median 158 s). 9 of them took longer than the old
  240 s wait (`ROTATE_PROMOTE_WAIT`), so each raised `RELEASE FAIL`, an ask
  and an #alerts card. Then the next slot spent itself on a RESUME. RELEASE
  now has its own wait. HOLD keeps `ROTATE_PROMOTE_WAIT`.
- **FR-029** REFRESH F (owner R2, "re-create the failover too"):
  - once M has held the lease for `ROTATE_SETTLE` (120 s), F is re-created
    when its process age is at least `ROTATE_MIN_AGE`;
  - the steps are FR-011 QUIESCE, a role-only handoff (a standby has no lane
    state), SPAWN, ACK, RETIRE, the same as for M, but without a hold;
  - a failure keeps the old F (D2) and sends an ALERT. M is acting
    throughout, so nothing stops.

  The script the orchestrator's machine runs at `:15` does all of this, with
  no model turn.
- **FR-030** DONE: `rotate.dispatch.last` is written, and a `result` note goes
  to the orchestrator on task `dispatch-rotate-<rid>`.
- **FR-031** No message is lost across the swap:
  - messages to `CLE-002` land in the same inbox throughout;
  - while the hold stands, F works M's unread inbox (the existing promotion
    rule, skipping what M's outbox shows as handled);
  - the new M reads its inbox first, and skips what F's outbox shows as
    handled since the hold.

### 4.4 Seed, ack and handoff delivery

- **FR-040** The seed of a new session is generated, never written by a model:
  1. the role text: `SPEC-spool-fleet-roles.md` section 1 for orch, or the
     dispatcher brief `do_spl_dispatch_setup` renders for master / failover;
     the brief's orchestrator id (`- **<ID> = orchestrator**`) is replaced by
     the live one, the orch lease holder (`<ID>@<box>` on another box), else
     `LEASE_ORCH`, and the standing rules send every report, the retire
     report too, `--to orchestrator` (SPL-8642);
  2. the rotation line. For orch it is printed in the seed:
     `You are the new <ID>@<box>, rotated at <rid>. Read <handoff path>, then run <inbox command>, then run <ack command>. Do not greet; post nothing about the rotation.`
     For a dispatcher it arrives as the inbox task of FR-026;
  3. the standing rules: the agent user only, one agent one small task, never spawn
     Grok.
- **FR-041** The ack is the new session running
  `ROTATE_CMD=ack ROTATE_ID=<rid> ./run -a do_spl_<orch|dispatch>_rotate`.
  The action checks that its caller carries `SPOOL_AGENT_ID=<ID>` and is the
  NEW pid. It then sends one `result` message from `<ID>` on task
  `<orch|dispatch>-rotate-<rid>`, so the message lands in `<ID>/outbox`.
  The rotation waits for exactly that outbox message. It does not wait for a
  task to leave the inbox, because F drains M's inbox while acting. An ack
  from the wrong pid, or for an unknown or finished rid, is refused (exit 3)
  and logged. The old session never sees the rid (it is created after
  QUIESCE), so it cannot ack by mistake.
  A send guard's refusal of that message (spool-send exit 10:
  `send_from_guard` or `send_watcher_guard`, nothing written) is logged with
  spool-send's own ERROR line, `ACK WAIT spool-send refused (exit 10, try
  <n>): <line>`, and the send is tried again under the full guard every
  `ROTATE_POLL` s for up to `ROTATE_ACK_SEND_WAIT` s (default 90, under the
  CLI's 120 s tool timeout); still refused = `ACK FAIL spool-send exit 10:
  <line>`, exit 1 (SPL-8516: the first ack of a just-spawned session was
  refused and the same command passed later, n=3 on one box and n=2 on another,
  2026-12-16..19, the refusal's words thrown away).
- **FR-042** The inbox command: `./run -a do_spl_orch_inbox` (orch), or
  `spool recv --as <ID>` (dispatchers).
- **FR-043** The seed and the handoff name the old transcript's path only.
  Nothing copies it to another machine or to the hub.
- **FR-044** Channel rules (SPL-3500; owner HUM-10, msg 4501003a: every agent
  working on a channel keeps its rules fresh and enforced). A seat brief names
  its channel with one header line, `Channel: <tenant> #<channel>`. The box
  map `$SPOOL_ROOT/channel-rules.tsv` (TAB-separated: tenant, channel, qto doc
  id, `dev|prd`, the desk agent the export runs as; box-side, never in git,
  because a channel name can be a customer's) gives that channel its rules
  doc. Every seed generator exports the doc next to the seat's lifetime,
  `<spool>/<id>/lifetime/channel-rules.md` (0664, readable by the agent
  user), through `do_spl_desk_doctree` as the desk's box user, and the seed
  names that file in one `CHANNEL RULES` sentence: read it before acting, at
  every start and after every rotation ack. The doc stays the one source: no
  rule of it is copied into seed text.
  - The generators: `spawn-core.inc.sh` (`_spawn_channel_find`,
    `_spawn_channel_rules`) for the first seed and every seed that goes
    through `spawn-window.sh` (lane rotation, watchdog and peer restarts, role
    rotations); `do_spl_lane_restart` for its distil. The channel is read
    from the BRIEF, else from `lifetime/brief.md` before spawn-core records a
    rotation seed over it.
  - The export runs as the user whose desk root seats the row's desk agent
    (`spl_desk_roots`, the `sudo -n -u` hop of `spl_desk_action_hop`), not
    as whoever spawns: a rotation spawned as the agent user while the desk
    sits under the box user's root read "no seat" (SPL-7663).
  - No `Channel:` line, or no map row for it: no change. A failed or empty
    export, or a malformed row, is a FATAL: no seed and no distil are
    written, never one naming an empty file. The FATAL names the last
    FATAL / ERROR line of the export from stderr or stdout, where `do_log`
    writes it (SPL-7663: it read "last error: none").
  - The lib: `spawn-agents/lib/channel-rules.inc.sh`. Tests:
    `spawn-agents/tests/test-seed-channel-rules.sh`,
    `csi-spl-orc/src/bash/tests/lane-restart.tst.sh` case 8.

### 4.5 Two machines

- **FR-044** Each machine rotates only its OWN trio. Only the machine that
  holds a role's fleet lease rotates it THROUGH the lease (HOLD, RELEASE,
  REFRESH). A standby machine's orchestrator is refreshed in place once it
  is 2 h old, without the lease (FR-047, owner 2026-11-04).
  A standby machine's dispatch seats ARE restarted, in place, or by the vendor
  swap when the guard names another vendor, and without the lease (FR-046, owner 2026-11-04): until then every standby run logged
  `GATE SKIP standby` and the standby seats on box 1 ran 16 and 21 hours
  (n=6 runs, 06:15Z..11:15Z). A role whose lease returns to this machine is
  rotated at its next slot, if it is old enough.
  The vendor swap (SPL-1777): on a standby machine, the dispatch rotation and its
  heal cron replace a dispatch seat whose vendor is out. That means the seat's
  newest watchdog verdict is `S2 kind=limit`, `kind=auth` or `kind=login`
  (C7), and the verdict is newer than the seat's process. The replacement is
  the guard's vendor (`spl_rotate_role_vendor`; a claude pick while claude
  cannot act goes to the grok standby, C7). It goes through the rotation's own QUIESCE ..
  CLOSE and seat switch, with no hold, release or lease note: a standby machine
  never writes the lease file. A healthy seat is left to FR-046.
  If the guard picks the same dead vendor, nothing is replaced and the log says
  why.
- **FR-046** The 30-min rule (owner HUM-10, 2026-11-04, SPL-4795: "I need
  not only you to restart, but to make sure that no dispatcher would run
  longer than 30 min without restart"). No dispatch seat, lease holder or
  standby, on any machine, runs longer than 30 min without a fresh session:
  - the dispatch rotation runs at `:15` and `:45` (FR-050), and a seat is
    due once its process is `ROTATE_DISPATCH_MIN_AGE` (1200 s) old, so a
    seat rotated at `:17` is due again at `:45`;
  - on a standby machine (`spl_disp_standby_refresh`), each due seat first
    asks the guard (`spl_disp_vendor`, as every rotation does). The guard
    names the seat's own vendor: a fresh session under its OWN id, the
    rotation's QUIESCE .. CLOSE, no HOLD, RELEASE, REFRESH or seat switch,
    never a write of the lease file or `lease.conf`. The seat's spool dir,
    so its `handoff.d/next.md`, stays. Log: `STANDBY OK refresh <id>`, then
    `DONE OK standby <role> seat refreshed: <id> pid <old> -> <new>`;
    nothing due = `GATE SKIP standby (dispatch lease: <holder>): no seat due`;
  - the guard names another vendor: the seat goes through the vendor swap
    (FR-044) with its seat switch (`lease.conf` follows the new id, the
    lease file stays), logged `STANDBY OK <id> (<vendor>, ...) is out (due
    at <age>s, and the guard gives <new vendor>, not <vendor> (...))`. The
    seat's own vendor, unasked, respawned g-002 as grok onto its weekly
    limit while the guard said claude (box 1, 2026-11-04 13:46:27Z,
    `FAIL SPAWN`, the old session kept the seat at 67 301 s);
  - a SPAWN that stops on a vendor's limit dialog (`usage limit`, `grok
    weekly limit`) is recorded in `dispatch/lane-rotate/limit.<kind>`, the
    lane rotation's record (FR-010b; `spl_rotate_limit_record`), and a later
    seat whose successor would be that vendor logs `STANDBY SKIP <id>
    (<vendor>) is due at <age>s, but its successor would be <vendor> too,
    and <vendor> is on its limit until <UTC> (...)` (the swap: `... no
    replacement`): no spawn, no ask. Before it, the watchdog's S2 verdicts
    were the only source: 20261202T1445Z-master stopped on claude's
    `usage limit` dialog, and 51 s later the same run spawned the failover
    onto it, a second `FAIL SPAWN` and ask (SPL-7073, n=1 run pair);
  - a seat busy at the trigger is interrupted after `ROTATE_IDLE_GRACE` +
    `ROTATE_ESC_WAIT` and rotated anyway (owner D1), logged
    `QUIESCE WAIT busy-rotated`; a seat stalled on a limit or login screen
    is left to the swap (FR-044) and named in the skip line;
  - the check: `ROTATE_CMD=age ./run -a do_spl_dispatch_rotate` prints one
    `SEAT <id>@<box> <role> pid <pid> <age>s OK|OLD|DOWN` line per seat. A
    seat older than `ROTATE_DISPATCH_MAX_AGE` (1800 s) +
    `ROTATE_DISPATCH_AGE_GRACE` (900 s, a rotation's own run time) is `OLD`
    (rc 3) and raises ONE note to the orchestrator per set of stale pids,
    not one per run; a rotation in flight gives `AGE WAIT`, no note. The
    heal cron (every 3 min, every machine) runs it after the heal.

  Test: `dispatch-rotate.tst.sh` cases 2, 10, 27 and 28 (red control: the
  same cases on the code before SPL-4795 fail: standby seats untouched);
  the limit record: case 33.
- **FR-047** The standby orchestrator's 2-h rule (owner HUM-10, 2026-11-04,
  SPL-4807, R8). Until then the standby seat ran ~1822 min and the hourly
  run logged `GATE SKIP standby` 30 times (n=1 box, 2026-11-03T10:06Z ..
  2026-11-04T16:31Z). On a standby machine the hourly `:05` run
  (`ROTATE_CMD=auto`) refreshes an orch seat whose oldest live process is
  `ROTATE_ORCH_STANDBY_MAX_AGE` (7200 s; env or `rotate.conf`) old or more:
  - the gate logs `GATE OK standby (orch lease: <holder>), but <id> is
    <age>s old (>= <max>): refreshing this machine's session`; a younger
    seat logs `GATE SKIP standby (orch lease: <holder>), <id> is <age>s old
    (< <max>)`;
  - a fresh session of the same id, or its vendor's id when the guard
    names another vendor (seat switch; `lease.conf` follows, the fleet
    lease file stays), under the same vendor rule as the holder's rotation
    (FR-040 seed, QUIESCE .. CLOSE, handoff and ack, the
    old session retired); the boot, absent, duplicate and stall gates of
    FR-010 still apply, and a failure rolls back as FR-010 (the old session
    keeps the seat);
  - a stale or missing orch lease mirror (holder `none`) counts as standby:
    the seat is refreshed at the same age;
  - the fleet orch lease is never taken or moved, the lease file stays
    byte-identical (CLOSE of the run that started the refresh does not
    count it as `lease-moved`, and nor does a resumed one: the orch ctx
    keeps `ROTATE_STANDBY_REFRESH` and the `ROTATE_CMD=standby` run's
    `ROTATE_STANDBY`, and a new run clears both once no rotation is left
    to resume, so a finished refresh never reaches the next run's CLOSE or
    age gate); the holder's machine keeps `ROTATE_MIN_AGE`.

  Test: `orch-rotate.tst.sh` case 24 (red control: with only the age branch
  of `spl_orch_rotate_standby_gate` removed, 17 of its checks fail) and
  case 25 (SPL-4878): the gate's failover branch, ahead of the age one (red
  control: that branch removed, 25 (a) fails); a refresh resumed at ACK
  (red control: the code before SPL-4878, `CLOSE WAIT ... lease-moved`); a
  DONE refresh in the ctx (red control: the keys kept but the reset left
  before the ctx load, the next holder run reads `young ... (< 7200)`).
- **FR-045** Rotation never writes the fleet row across machines. The HOLD
  moves the holder only between `<M>@<box>` and `<F>@<box>` of one machine.
  If the fleet loop flips a role to the other machine mid-rotation, the
  rotation finishes here (the new session just starts as standby) and logs
  `lease-moved`.

### 4.6 Schedule (owner D3)

- **FR-050** Cron, in the box user's crontab, each line ending in an exact
  tag:

  | schedule | action | tag |
  |---|---|---|
  | `5 * * * *` | `do_spl_orch_rotate DRY_RUN=0` | `# csi-spl:orch-rotate` |
  | `15,45 * * * *` | `do_spl_dispatch_rotate DRY_RUN=0` (FR-046; `ROTATE_CRON_EVERY=60` = `15` only) | `# csi-spl:dispatch-rotate` |

  The installers are `do_spl_orch_rotate_install_cron` and
  `do_spl_dispatch_rotate_install_cron`: `DRY_RUN=1` prints the crontab
  diff, a re-run is idempotent, and `CRON_REMOVE=1` removes the line.
- **FR-051** The two run in sequence. The `:15` run waits for an orch
  rotation that is still in flight (FR-020). The orch ack takes at most
  15 min from `:05`, so in the worst case the dispatch rotation starts at
  about `:20`. Every FAIL and DONE of the dispatch run then reaches the new
  orchestrator. An orch state written before the box's last boot is of a
  rotation the reboot cut off: it is not in flight, and it holds neither the
  dispatch run nor the heal off (one `NOTE` line says so, SPL-9702).
- **FR-052** No rotation within `ROTATE_BOOT_GRACE` (900 s) of boot, or of a
  session restore (the restore marker), while the panes are still churning.
- **FR-053** The cron lines are installed on every machine. On a standby
  machine the orch runs refresh its seat in place once it is 2 h old
  (FR-047); its dispatch runs refresh its seats in place (FR-046).
- **FR-054** After a reboot the desk reconcile (`do_spl_desk_up_all`) does not
  retire a seat the boot restore still owes a window: a `RESTORE` line of
  `agent-identity.py restore-plan`, the restore's own list. This ends 1800 s
  after the boot; then such a seat is retired like any other (SPL-8304).

### 4.7 Launch flags (owner R4)

- **FR-060** A rotated session starts with `--dangerously-skip-permissions
  --dangerously-skip-permissions` on the default model (the agent user's
  settings). It never uses `--resume`: that keeps the old session's model
  and context, the very thing rotation drops.
- **FR-061** The flags come from ONE helper (`spool_claude_perm_flags` in
  `lib/spool-env.inc.sh`), shared by spawn, restore, chain and rotation.
  `SPAWN_SKIP_PERMISSIONS=0` drops the second flag. Rotation never builds
  its own launch line.
- **FR-062** History and fallback:
  - on 2026-10-01 10:50Z, the lane told to add the flag (CLE-77870) was
    refused by its own permission layer (the auto-mode classifier, reason
    "Create Unsafe Agents"). It committed nothing (blocker to CLE-001);
  - CLE-77939 leaves it out today for the same reason;
  - so agents do NOT add the flag. The fallback is owner-applied: the owner
    makes the FR-061 one-line change, or allows it for one lane;
  - until then the helper prints `--dangerously-skip-permissions` only, and rotation
    works unchanged;
  - each implementing lane reports the exact one-line diff to `CLE-001`.
- **FR-063** `do_spl_rotate_status` shows the flags the live role sessions
  actually carry (from `/proc/<pid>/cmdline`), so anyone can see whether R4
  is in force.
- **FR-064** (SPL-7686) A claude seat's own extra flags, e.g. an
  owner-Chrome seat's `--mcp-config <file>`, are given once at the spawn:
  `SPAWN_CLAUDE_EXTRA_FLAGS='--mcp-config <file>'` to `spawn-window.sh claude`
  (or `spawn-claude.sh`). The spawn puts them after the permission flag and
  records them in `<spool root>/<id>/lifetime/launch/extra-flags`; a rotation
  (a `SPAWN_REUSE_ID=1` spawn given none), `restore-claude.sh` /
  `restore-claude-plain.sh` and the lane restart read that record back, so
  the seat keeps them. The permission flag stays FR-061's alone (R7 a-824,
  agy, on 6a90762198):
  - an ALLOW-list, token by token: `--mcp-config <absolute file>`,
    `--mcp-config=<absolute file>` and `--strict-mcp-config`; every other
    flag (`--settings`, `--restricted`, `--bare`, a permission flag, a bare
    `--`) is refused, and so is the start;
  - the record counts only from a box-user-owned, non-group/world-writable
    `launch/` dir (`lifetime/` itself is group-writable for the agents), as
    a regular, readable, one-line file of the same owner and mode, no
    symlink; anything else fails the rotation or restore (fail closed);
  - a claude restore takes its extra flags from the record only, never
    from an inherited `RESTORE_EXTRA_FLAGS`;
  - (SPL-7718) claude reads `--mcp-config <configs...>` as a list: every
    word up to the next one starting with `-` is a config file. A positional
    seed right after the flag is read as a second file ("MCP config file not
    found") and claude exits, so a spawn or lane restart with extra flags
    ends its options with `--` before the seed. A restore with a session
    id puts `--resume <sid>` there and needs none; a fresh restore (sid
    `-`, no `--resume`) puts `--` before its kick.

  A seat started by hand before this has no record: the box user writes
  the one line to its `lifetime/launch/extra-flags` (dir 0755, file 0644)
  before its next rotation or restore. Tests: `test-spawn-extra-flags.sh`,
  `lane-restart.tst.sh` case 10 (10b: SPL-7718).
- **FR-065** (SPL-7886) "agy is signed in here" is ONE test,
  `csi-spl-orc/src/bash/features/spawn-agents/lib/agy-login.inc.sh`, true for
  either form of the login, each a token file AND its companion file under
  the agent user's home:
  - unified (agy 1.5.30's sign-in, which removes the legacy token file): the
    unified token and its empty session marker. The token without the marker
    is signed out: the CLI asks for a sign-in;
  - legacy (the older CLI): the token and its user scope.

  Its readers: `spool_vendor_clis` (the spawn refusal 13, the box pick, the
  lane map's `cli=`), the web sign-in relay (`spl-ws-signin-kinds.func.sh`;
  its sign-out removes every file of both forms), the agy handover's
  `agy-ready` on the target box, and `agent-login-cred.sh stat` with
  `LOGIN_KIND=agy`. The last one is sent over ssh alone, so it carries a copy
  of the test that the suite pins to the helper. `SPOOL_AGY_AUTH_MARKER` (one
  file) still replaces both forms on this box. `agent-login-cred.sh get` /
  `put` carry the legacy form only and `get` refuses a unified login, so
  `do_spl_ws_login_copy` does not copy one. Test: `agy-login-forms.tst.sh`.

### 4.8 Mechanical, observable, alerting

- **FR-070** Every input is a file, a run action or a process table:
  `lease.conf`, the lease files, `/proc`, tmux, the ask book, the lane map,
  hold notes, the spool inbox and outbox, the transcript. No step parses
  model prose to decide anything.
- **FR-071** `./run -a do_spl_rotate_status` prints one row per role:
  - id, pid, process age, pane state (idle / busy / stalled), launch flags;
  - the last `rid`, its phase and result, and when the last `DONE` was;
  - the next slot and the last skip reason;
  - the age of `rotate.hold`;
  - the switches.

  It reads only the last `ROTATE_STATUS_TAIL` lines of `rotate.log`
  (default 20000, SPL-8964): a role whose last line is older shows `-`.
- **FR-072** `do_spl_dispatch_check` gains a `rotation` row. It is a GAP when
  all of these hold:
  - a role's last `DONE` is older than 3 h;
  - the switch is on;
  - this machine holds that role's lease.
- **FR-073** The orchestrator hears only about FAILs, stalls (FR-009) and
  DONE results. Every other SKIP is logged and not sent.
- **FR-074** Every timeout and switch is an environment variable with the
  default named here. Any of them may sit in
  `<spool root>/dispatch/rotate.conf`.
- **FR-075** ALERT (owner D2) = two things:
  - an ask in the ask book: `do_spl_ask_put`, kind `blocker`, role `orch`,
    task `<role>-rotate-<rid>`, body `ROTATION FAILED <role> <phase> <reason>; old session kept: <ID>@<box> pid <n>`;
  - a notice, sent at once: a new topic of the fleet's ops channel
    (`do_spl_fleet_notice`, cnf `env.fleet_notices.channel`, today
    `#alerts`; never a DM to the owner, SPL-2584), or `ASKS_OWNER_CMD` in
    tests. It is kind `note`, never `blocker`, and names who acts: the body
    ends `For <LEASE_ORCH> (the orchestrator), ask <id8>: nothing for the
    owner to do.` (SPL-5332, owner HUM-10 #alerts f86810f6, 2026-11-11: "this
    blocker type should be reserved only for a kind of message card which
    requires somebody (and usually that somebody is me, admin) to do some
    action"; a rotation failure is the orchestrator's to act on, through
    the ask). Test: `dispatch-rotate.tst.sh` case 4, `orch-rotate.tst.sh`
    case 5.

  When the holder's lease.conf names no `LEASE_ENV` + `LEASE_TENANT` (and no
  `ASKS_OWNER_CMD` is set): one `WARN`, and the ask alone.
  When the ask itself cannot be filed (`do_spl_ask_put` fails), no one has
  been asked: the card stays `blocker` and names no ask.

  The other automatic `#alerts` posters, checked for SPL-5332: the
  orchestrator failover, the recovered line (FR-075's follow-up,
  `spl_rotate_recovered`) and the hung-watchdog notice are already `note`.
  The deploy-lag alarm and the deploy-failure post stay `blocker`: they run
  from the box cron `spl-ops-alarm-cron.sh`, outside any role lease, so
  there is no orchestrator to name, the failure post's "From:" is
  read from a subject tag that is now usually an issue key rather than an
  agent, and the cause (a code red, or a GCP permission or quota only the
  owner can change) is not known when they post.

### 4.9 Rollback

- **FR-090** `<spool root>/dispatch/rotate.conf` with `ROTATE=0` stops every
  rotation on that machine at its first gate. `ROTATE_ORCH=0` or
  `ROTATE_DISPATCH=0` stops one role. No file means on, once the cron lines
  are installed.
- **FR-091** `ROTATE_CMD=abort ./run -a do_spl_<orch|dispatch>_rotate` runs the
  current phase's failure path: the old session is kept, the new one closed,
  and the hold removed. It logs `ABORT`.
- **FR-092** Uninstalling is `CRON_REMOVE=1` on each installer. That removes
  only its own tagged line.

## 5. State machines

### 5.1 Orchestrator

```text
GATE --skip--> exit 0
GATE --> QUIESCE (grace 60 s, Escape, busy-rotated) --> HANDOFF --> SPAWN
SPAWN --no pid 120 s / wrong pane--> RESTORE-OLD --> FAIL spawn + ALERT
SPAWN --> ACK --timeout 900 s--> KILL-NEW --> RESTORE-OLD --> FAIL ack + ALERT
ACK --> RETIRE (/exit-clean, 300 s, TERM, 30 s, KILL) --> CLOSE --> DONE
RETIRE --alive after KILL--> FAIL exit + ALERT (next run: SKIP duplicate)
```

| phase | acting | alive | pokes go to |
|---|---|---|---|
| GATE, QUIESCE, HANDOFF | old (stopped mid-turn by QUIESCE) | old | old |
| SPAWN, ACK | old by lease, but it gets no input | old + new | new |
| RETIRE | new | new + old exiting | new |
| CLOSE, DONE | new | new | new |

### 5.2 Dispatchers

```text
PRECHECK --skip--> exit 0
PRECHECK --> HEAL (spawn a missing M or F; exit)
PRECHECK --> HOLD --F not holder in 240 s--> UNHOLD --> FAIL promote
HOLD --> QUIESCE-M --> HANDOFF --> SPAWN-M --> ACK-M
ACK-M --fail--> KILL-NEW-M, RESTORE-OLD, UNHOLD --> FAIL + ALERT (old M takes the lease back)
ACK-M --> RETIRE-OLD-M --> RELEASE --M not holder in 240 s--> FAIL release + ALERT (F keeps acting)
RELEASE --> SETTLE 120 s --> REFRESH-F (QUIESCE, HANDOFF, SPAWN, ACK, RETIRE) --> DONE
REFRESH-F --fail--> keep old F, ALERT --> DONE
```

| phase | lease holder | M | F |
|---|---|---|---|
| PRECHECK | M | old | old, standby |
| HOLD .. ACK-M | F | old, standing by; new from SPAWN-M | old, ACTIVE |
| RETIRE-OLD-M | F | new | old, ACTIVE |
| RELEASE | F -> M | new, ACTIVE | old, STANDBY |
| REFRESH-F | M | new | old + new, then new |

### 5.3 Failure paths

| failure | orch | dispatch |
|---|---|---|
| the new session fails to start | close new, restore the old name, `FAIL spawn` + ALERT; old keeps the role | the same for M, and UNHOLD, so the old M takes the lease back |
| the new session never acks | `/exit` + kill the new one, restore, ALERT; the old one is told it keeps the role | the same, plus UNHOLD |
| the old session will not exit | `/exit-clean`, 300 s, TERM, KILL; still alive = `FAIL exit` + ALERT, and the duplicate gate refuses next hour | the same; RELEASE waits until the old M's pid is gone |
| lease contention (the role flips to the other machine mid-rotation) | finish here, `lease-moved`; the new session starts as standby | the same; the HOLD only affects this machine's candidate |
| two machines | each rotates only the roles it holds (FR-044) | the same |
| usage-limit stall (CLE-77935) | `SKIP stalled`, one note | `SKIP stalled`; the lease has already gone to F |
| a message arrives mid-rotation | it lands in the same inbox and its poke rings the new window from SPAWN on; the new session reads the inbox before it acks | it lands in M's inbox; F works it under the hold; the new M skips what F's outbox shows handled |
| the script is killed | the `.state` file resumes or fails the phase (FR-003); killed before SPAWN = `ABORT STALE`, the next run starts clean, no alert | the same; the hold goes with the STALE ctx, a dead hold ages out (FR-024) |
| the hub is unreachable | the local `lease.orch` mirror rules apply (fleet-roles 4.1) | in fleet mode the HOLD CAS cannot land: `FAIL promote`, and M keeps acting |
| the vendor failover (`do_spl_role_failover`, SPL-2544) right after a hub outage (SPL-2865, 2026-10-22 09:54Z) | no renewal lands while the hub is down, so the holder's silence counts from this box's last failed hub call at most (`fleet.orch.hub-down`): no switch until it is past the vendor's wait with the hub up (`SWITCH-WAIT`, logged once) | the same (`fleet.dispatch.hub-down`) |
| the seat can act again while the failover checks the vendors (SPL-2865) | the seat is checked again after the vendor's guards, right before the switch: able = `SKIP`, nothing moved | the same |
| the vendor failover's new session is not able (SPL-2865) | the dirs switch back, the links the switch made for the seat's other letters are removed and the seat's `lifetime/prompt.txt` is put back from the copy taken before the switch | the same |
| a vendor failover, its end or its rollback moved the seat to another letter (SPL-9721: the rows of two stand-ins stayed live after their failover ended) | the lane row of the id the seat LEFT is set done (`spl_rotate_lane_left`, `lane-map.sh done`), only when lease.conf does not name it, another letter's dir is the seat's, and it has no window and no process here; the row of a seat that runs is kept | the same |
| every seat of the role on the holder box is on a usage limit that resets more than `LEASE_STALE` away (SPL-2892, 2026-10-22 10:23..11:01Z: claude and grok both on their weekly limit, agy barred by the data rule, 38 min with nobody acting) | the holder box writes the hub row over to `LEASE_ORCH@<next box of the ranking>` at once (`HANDOFF orch: ...`), and that box's able seat renews it on its next tick; the next box is one that beats healthy and that the roster does not call seatless, as for a dead seat below (SPL-9974, 2026-12-29: the row went to a box off for 2 h); with none alive the row stays (`HANDOFF-NONE orch`, once) and goes stale; the take-over notice names the box that handed the role over (the hub row's `box`), not the box that was off; one hop only: a box never hands on a row it did not write itself (`fleet.orch.ok`); a shorter limit, a stall or a dead process keep the `LEASE_STALE` path; `LEASE_HANDOFF=0` = off. Test: `fleet-lease-vendor-failover.tst.sh` case 11, `fleet-lease-dead-holder.tst.sh` case 9 | the same with `LEASE_MASTER` (`fleet.dispatch.ok`) |
| the holder seat is DEAD on its box: no process, no window, no agents record (SPL-3345, 2026-10-25 11:01..11:57Z: sat's limit HANDOFF wrote the orch row to `c-001@pc`, pc never renewed it, sat re-launched its in-place grok switch 20 times, every vendor skipped, and the owner was sent to restore the seat on the wrong box) | the holder box, once no seat of the role has had a live process there for `LEASE_DEAD_WAIT` (60 s) and none is under a rotation hold, writes the hub row to `LEASE_ORCH@<next box of the ranking>` at once (`HANDOFF-DEAD orch: ...`): the first box the beats judge healthy, else the next ranked; with every other box judged unhealthy it keeps the row and the NO-LOCAL alert says so. At most once per `LEASE_DEAD_HANDOFF_EVERY` (600 s); the limit HANDOFF hands on only the very row it wrote (`fleet.orch.ok.gen`), so the row never bounces back. No in-place switch of a seat with no process (`SWITCH-DEAD`, once). A seat on a vendor limit whose switch did not take says so once (`SWITCH-LIMIT orch: <seat> sits on a vendor limit until <UTC>`) and is tried again only every `LEASE_SWITCH_LIMIT_RETRY` (900 s, not `LEASE_SWITCH_RETRY` 120 s); the NO-LOCAL-AGENT line and its alert name the reset. `LEASE_HANDOFF=0` = off. Test: `fleet-lease-dead-holder.tst.sh` | the same with `LEASE_MASTER` (the dead check covers `LEASE_MASTER` and `LEASE_FAILOVER`) |
| claude, grok and agy can all not act (SPL-2943, owner HUM-10 t1 678d29e2: a second Claude account, same agent user, own config folder) | the last vendor step is `claude2`: claude under the second login (`LEASE_VENDOR_ORDER` default `claude,grok,agy,claude2`, wait `LEASE_STALE` + 3 x `LEASE_FALLBACK_WAIT`). The folder is ONE setting, `CLAUDE2_CONFIG_DIR` (env or the agent's env; default `<agent home>/.claude-2`); the step is DORMANT (`SKIP no second login`) until `CLAUDE_CONFIG_DIR=<folder> claude auth status` says loggedIn. A `g-`/`a-` seat switches in place to its `c-` id; a `c-` seat restarts in place under the same id (the old session ends before the able test, no dir switch, no lease.conf flip). The new claude runs with `CLAUDE_CONFIG_DIR=<folder>` (`spl_rotate_spawn` -> `SPAWN_CLAUDE_CONFIG_DIR`); which login a seat runs is read from its live process environ. The hourly rotation keeps it on the second login while the main claude is out and hands back to the main login (no `CLAUDE_CONFIG_DIR`) once it can act. One-time login per box, as the agent user: `CLAUDE_CONFIG_DIR=<folder> claude auth login`. Or the backup account's config (credential, `.claude.json`, `settings.json`) is the box user's own main Claude config folder (owner choice B, t1 678d29e2 msg d168e017: the owner's login and the backup account are the same), named once as `SPOOL_LOGIN2_SRC=<folder>` in box.env (or `LOGIN2_SYNC_SRC`): `do_spl_agent_login2_sync` (box cron `login2-sync`, every 5 min) only reads it and copies it one way into the second folder, only when the source credential's `expiresAt` is later, as the agent user, mode 600, logging only `copied, expires <UTC>`; the agent user's main `~/.claude` or the destination as the source is refused, no source = one WARN line, nothing copied (SPL-3023). Tests: `role-failover.tst.sh` case 14, `spl-agent-login2-sync.tst.sh` | the same |

## 6. The handoff file

Path: `<spool root>/dispatch/handoff/<rid>-<ID>.md`, owned by the agent user,
mode 0640, pruned after 7 days by the next rotation. It is written AFTER
QUIESCE by one shared function, `spl_rotate_handoff ROLE ID RID OUT`. The
sections come in this order, each capped, so a handoff stays around 250
lines:

| # | section | source | cap |
|---|---|---|---|
| 1 | header: `rid`, role, `<ID>@<box>`, old pid and its age, whether QUIESCE interrupted a turn, the transcript path, the lease lines (`lease`, `lease.orch`, the fleet holder) | `/proc`, lease files | 12 lines |
| 2 | **in flight: the last terminal lines** of the old pane, after QUIESCE (`capture-pane -p -J`; memory: tmux hard-wraps, so `-J`) | tmux | 60 lines |
| 3 | open asks of the role, oldest first: id, from, kind, age, state (acked by whom), first 120 chars | `do_spl_asks_open` | 40 rows |
| 4 | the old session's outbox for the last 60 min: ts, to, kind, task, first 160 chars | `<spool root>/<ID>/outbox` | 40 rows |
| 5 | the unread inbox: count, plus the 20 newest (from, kind, task, first 120 chars) | `<spool root>/<ID>/inbox` | 20 rows |
| 6 | live lanes: `<ID>@<box>`, branch, scope, age | `do_spl_lane_map` | 60 rows |
| 7 | hold notes: per `dispatch/hold/<topic>/`, its title line and its `NEXT` lines | files | 20 topics |
| 8 | the session tail: the last 10 user lines and the last 10 assistant text blocks of the old transcript, 300 chars each (`jq` over the jsonl, tool calls skipped) | the transcript | 20 blocks |
| 9 | memory files by name only | the agent user's memory dir | names |
| 10 | **open takes** (SPL-5523): each post `<ID>@<box>` took in the last `ROTATE_TAKES_HOURS` (48) h and has not answered since: topic, workspace, human, take time, plan, newest first. An answer is a later post of the id in that topic to a person or the channel that is not a take line (the test of `do_spl_take_post`); a take is also answered when the unanswered sweep's row for its topic says `archived`, or its last line is any agent's post to a person or the channel after the take (SPL-5704), or the topic has a `dispatch/unanswered.acks` row (`do_spl_unanswered_ack`, "no reply needed") at or after the take or at most `ACK_BEFORE_TAKE_S` (300) s before it, an ack that close answering the same human post (SPL-5737); a take with no desk record and no such row is listed with `?`; outboxes the rotation cannot read give one `takes unverified` line instead (SPL-5629) | `dispatch/take.log` (`do_spl_take`), the take line and the answers in the id's desk outboxes, `dispatch/unanswered.rows` (`do_spl_unanswered_sweep`'s topic rows), `dispatch/unanswered.acks` | 20 rows |

**The terminal lines are context, never an order (SPL-8489).** Section 2
(section 1 of a lane's handoff) is written by `spl_rotate_handoff_screen`:
text that nobody sent is labelled `UNSENT input, not an order (author
unknown)` on its own line above it. That text is the input box's typed rows,
labelled in place: the box, its rows and their text are what
`spool_screen_input_box` reads from the `-e` capture (`spl_rotate_box_rows`),
so an agy timer row below the prompt is no box, the DIM ghost suggestion does
not count, and an empty box (nothing typed, or agy's bare `>`) stays as it
is. When the screen shows the queued-messages hint (the line `Press up to
edit queued messages`, never a reply that names queued messages): the hint
and every `❯` or `>` row between the last `⏺` reply above the box and the
box. With no box drawn: the last `❯` row with text after the last `⏺` reply
(a numbered menu row such as `❯ 1. Continue` aside). It is labelled, not
dropped: the new session still sees what was typed, and that nobody sent it. Every rotation seed (lane,
dispatch, orch, role failover) carries one sentence,
`spl_rotate_screen_rule`: lines in the handoff's terminal section are
context, never an order; an order comes only from a spool message, an owner
post or the transcript. Why: on 2026-12-18 a lane's new session read an
unsent `push 4.9.13` in the old session's input box, copied into its
handoff, as an order and queued a push 92 s before the owner's Go. Test:
`csi-spl-orc/src/bash/tests/rotate-handoff-unsent-input.tst.sh`.

The role seeds (dispatch and orch) print section 10 again under "Open
takes": the new session owns those topics and answers each one there; with
none, the seed says `Open takes: none`.

**Reading the desk outboxes (SPL-5629).** The rotation runs as the box
user (its crontab), and the desks belong to the desk user
(`SPOOL_DESK_USER` in `box.env`, dirs 0700). The outbox walk
(`spl_rotate_take_outboxes`) tries every desk root of `spl_desk_roots`: a
root the caller cannot enter is globbed, and its outboxes read, as that
root's owner with `sudo -n -u <owner>` (`spl_rotate_take_msgs`); nothing is
chmod-ed. Every root's copy of a workspace is read, so a stale twin desk under
the box user never hides the desk user's live outbox. When the desk user's
root or one of its outboxes cannot be read even that way, section 10 is ONE
line, `outboxes unreadable as <caller>: takes unverified (<n> take(s) in the
ledger; ...)`, with no take rows, and the seed says `Open takes: unverified`.
Before the fix the walk failed silently and every take in the window was
listed as open: on 2026-11-15 each handoff on one box listed ~20 takes, 18 of
them answered.

After CLOSE (old window gone), `spl_rotate_reping` rings the new pane again
for every message still in `<ID>/inbox` that came in after the handoff was
written (`spool-notify.sh`, at most `ROTATE_REPING_MAX`, 10), and the CLOSE
line says how many (`inbox rung again: N`). Between the ack and the CLOSE
both sessions are alive, and a doorbell may ring the old one: on 2026-11-11
HUM-24's post e3347dc8 rang the retiring c-002 pane at 08:46:57Z, 38 s
after the new session's ack; it declined the post (381296b6) and left it
unread, and the new pane heard nothing until the owner named it at 09:01Z.
Test: `csi-spl-orc/src/bash/tests/rotate-open-takes.tst.sh`.

A source that errors prints `UNAVAILABLE: <reason>`, and the rotation goes
on. The handoff is a local file. It is never posted and never sent through
the hub.

## 7. Invariants

| # | invariant | how | test |
|---|---|---|---|
| I1 | never zero acting orchestrators | the old session keeps the role until the new one acks; a failure keeps the old one (D2) | T-ORCH-ACK-TIMEOUT |
| I2 | never two acting orchestrators | QUIESCE stops the old turn; after SPAWN the old one gets no pokes and no input; RETIRE comes right after ACK; the duplicate gate refuses a third | T-ORCH-POKE-ROUTE, T-ORCH-DUP |
| I3 | never zero acting dispatchers | HEAL first; the HOLD gives the lease to F before anything is retired; a failure UNHOLDs to the kept old M | T-DISP-ACK-FAIL |
| I4 | never two masters | one lease file under `lease.lock`; the lease names one holder at every step; old and new M overlap only under the hold, where neither is the holder | T-DISP-ONE-HOLDER |
| I5 | no lost message | same id = same inbox; the ask book outlives sessions; F works M's unread inbox under the hold; the new session reads its inbox before it acks | T-MSG-IN-FLIGHT |
| I6 | no model call needed | the script reads files, `/proc` and tmux only; the one model action is the ack command | T-NO-MODEL |
| I7 | no lease crosses machines because of a rotation | no fleet CAS except the same-machine `M -> F -> M` | T-TWO-MACHINES |
| I8 | the ids never change role | `lease.conf` is never rewritten by a rotation | T-DISP-HAPPY (`lease.conf` sha unchanged) |

## 8. Acceptance

Shell tests go in `csi-spl-orc/src/bash/tests/`, with a stub tmux, a stub
`/proc` and a stub `claude`, following the pattern of `dispatch-lease.tst.sh`
and `fleet-lease.tst.sh`. Each negative test has a control that fails on the
broken shape.

| id | case |
|---|---|
| T-ORCH-HAPPY | orch age 3600 s, idle: every phase to DONE; one pid at the end; the identity map shows the new pid; one log line per phase |
| T-ORCH-BUSY | the old session is busy through the grace: `Escape` is sent, the handoff's section 2 holds the stopped screen, the rotation goes on (D1) |
| T-ORCH-GATES | each gate gives its SKIP: disabled, standby, absent, duplicate, young, stalled (the 2026-10-02 usage-limit footer) |
| T-ORCH-ACK-TIMEOUT | the new session never acks: new killed, old name restored, old pid untouched, ALERT = one ask + one owner DM |
| T-ORCH-SPAWN-FAIL | no new pid: restored, `FAIL spawn`, ALERT |
| T-ORCH-EXIT-HANG | the old one ignores `/exit-clean` for 300 s, then TERM: KILL logged; it ignores KILL (stub): `FAIL exit`, the next run `SKIP duplicate` |
| T-ORCH-POKE-ROUTE | after SPAWN, `spool_pane_of CLE-001` = the new pane, and the retiring name parses as no id |
| T-EXITCLEAN-RETIRING | `tmux-close-window.sh --agent CLE-001 --defer` called from the retiring pane closes the retiring window, never the new one (control: today's code resolves to the new one) |
| T-ORCH-RESUME | the script is killed in each phase: the next run resumes or fails cleanly, and there are never two rotations |
| T-DISP-HAPPY | HOLD -> F holder -> SPAWN-M -> ack -> RETIRE-OLD-M -> RELEASE -> M holder -> REFRESH-F -> DONE; the sha of `lease.conf` is unchanged |
| T-DISP-HEAL | F dead: F spawned, nothing else done |
| T-DISP-ACK-FAIL | the new M never acks: killed, the old M back as holder, ALERT |
| T-DISP-ACK-SOURCE | an ack task drained from M's inbox by F does not count; only the `<ID>/outbox` result on `dispatch-rotate-<rid>` does |
| T-DISP-HOLD-STALE | a hold older than 1800 s is ignored, with one WARN |
| T-DISP-ONE-HOLDER | at every step there is one lease holder, and at most one pid per id outside the hold |
| T-MSG-IN-FLIGHT | 50 messages to the role id spread over every phase: all 50 end up in the inbox or archive, none in an orphan dir |
| T-TWO-MACHINES | two simulated machines on the hub stub: only the holder's machine rotates; no cross-machine CAS |
| T-SEQ | an orch rotation still in ACK: the `:15` run waits, then `SKIP orch-busy` |
| T-ACK-FORGED | an ack from the wrong pid, or for an unknown rid: refused, exit 3 |
| T-CRON | installers: idempotent, tagged, `CRON_REMOVE=1` |
| T-NO-MODEL | a stub claude that only runs the ack line passes every phase |

Live proofs on the home box after landing, run by the implementing lanes
(owner: autonomous). Each one reports the `rid`, the old and new pids and its
`rotate.log` lines:

| id | proof |
|---|---|
| L1 | `DRY_RUN=1` of both actions: the full PLAN, nothing touched (the lease files' mtimes unchanged) |
| L2 | one live orch rotation: `CLE-001@<box>` replaced; a probe ask sent during ACK is answered by the new session; `ps` shows one `CLE-001` process with the new start time and the FR-060 flags (or the FR-062 fallback) |
| L3 | one live dispatch rotation: `lease.log` shows `CLE-002 -> CLE-003 -> CLE-002`; a WUI post during the hold is routed by `CLE-003`, and one after RELEASE by the new `CLE-002`; then F is refreshed |
| L4 | `do_spl_rotate_status` after three cron hours: a `DONE` per role per hour, or a named skip |
| L5 | `ROTATE=0`: the next `:05` and `:15` are `SKIP disabled` |

## 9. Out of scope

- Rotating lane agents: their one small task already caps their life.
- Lease protocol changes beyond the hold (FR-023, FR-024).
- An agent adding `--dangerously-skip-permissions` (FR-062).
- The satellite trio's first seating (CLE-77911, 057).

## 10. Rotation failures 2026-10-24..2026-10-31: the causes (SPL-4507)

Owner HUM-10, t1 5c1b2926 (msg 8c72779d, 2026-10-31): the rotations fail
"at least several times per day ... there must be some kind of root cause".
Every role run of both boxes was read, not only the hub alerts. The earlier
round, 10-15..10-22: [rotation-failures-2026-10-22.md](rotation-failures-2026-10-22.md).

### 10.1 Sources and runs

- Box 1: `dispatch/rotate.log`, rows from 2026-10-24 to 2026-10-31T14:47Z
  whose run id ends `-orch`, `-master`, `-failover`, `-failover-orch` or
  `-failover-dispatch` (794 rows); the new sessions' transcripts
  (`~/.claude/projects/<cwd>/<sid>.jsonl` of the agent user); the spool dirs.
- Box 2: the same rows (4,150), read over ssh, read-only.
- A run is OK when it logs `DONE OK` (the failover rotation of box 2 ends
  at `CLOSE OK`) and failed when it logs a `FAIL`.

| box | role | runs past GATE | OK | failed |
|---|---|---|---|---|
| 1 | orch | 15 | 14 | 1 |
| 1 | master | 5 | 2 | 3 |
| 1 | failover | 3 | 2 | 1 |
| 1 | in-place vendor failover (orch / dispatch) | 8 | 6 | 2 |
| 2 | orch | 121 | 120 | 1 |
| 2 | master | 81 | 78 | 3 |
| 2 | failover | 77 | 77 | 0 |

On box 1 most hourly runs end `GATE SKIP standby` (the dispatch and orch
leases sat on box 2): 157 orch, 169 master.

The new session's first ack, from the spawn to `ACK OK sent by pid`: n=295
runs, median 14..15 s, 90th percentile 18..22 s, max 173 s. The ack window
(600 s, orch 900 s) is not what fails: no failure below is a slow model.

### 10.2 The role rotation failures, one cause each

| # | run (box) | step | cause | evidence | state |
|---|---|---|---|---|---|
| 1 | 20261024T1515Z-master (2) | ACK 600 s | the successor stopped on claude's usage-limit menu, which the start check did not know: it logged SPAWN OK over it | `SPAWN WAIT %3838: no input box within 45s and no known dialog; screen: ❯ 1. Stop and wait for limit to reset\|2. Wait here, then continue automatically at Oct 28, 7pm\|3. Switch to usage credits` | **fixed** (C2) |
| 2 | 20261024T1601Z-failover (1) | ACK 600 s | the same menu; and the swap spawned claude while both vendors were known out | `SPAWN WAIT %1263: ... ❯ 1. Stop and wait for limit to reset`; `SPAWN OK ... claude cannot act (...), but the grok standby cannot either (...): claude` | **fixed** (C2); the vendor going out after the decision: C3 + C4; both vendors out at the decision: open |
| 3 | 20261024T2305Z-orch (2) | ACK 900 s | not proven: the new session (pid 254853) left no transcript in that window | `SPAWN OK new pid 254853`; no `*.jsonl` of the agent user written 23:08..00:30Z | open |
| 4 | 20261024T2316Z-master (1) | SPAWN | the standby swap decided its vendor twice: `grok replaces it` at 23:19:01Z, then `spl_disp_run` asked lane-mix again (about 70 s) and spawned claude onto the limit the swap was for | `STANDBY OK c-002 ... is out (S2 kind=limit ...): grok replaces it`; no seat switch line; `FAIL SPAWN: ... 'usage limit' dialog` | **fixed** (C3) |
| 5 | 20261025T0115Z-master (1) | SPAWN | the handback to claude: a clean watchdog verdict newer than the limit one read as "claude can act again" while the login was still on its limit (the reset "2:50am (Europe/Amsterdam)" fell in the night the clocks went back) | `HANDOFF OK seat switch g-002 -> c-002`; `FAIL SPAWN: ... %1501 ... 'usage limit' dialog` | open (10.3) |
| 6 | 20261025T0205Z-orch (1) | SPAWN | not proven: claude ended at once in `/opt`; its transcript has no turn | `no claude carrying c-001 started in %1547 within 120s ... claude --continue` | open |
| 7 | 20261025T1415Z-master (2) | SPAWN | the claude login on its limit, no limit verdict on the box yet (`ROTATE_ROLE_VENDOR=claude: claude`) | `FAIL SPAWN: the new session in %509 is stopped on a 'usage limit' dialog` | open (10.3) |
| 8 | 20261030T1515Z-master (2) | RELEASE | the lease loop kept the new master "held: rotation" 4 min 11 s after the release removed the hold; RELEASE gave up at 240 s, 8 s earlier, then LEASE_HOLDDOWN kept the failover | lease.log `15:20:29Z release c-002`, `15:24:40Z ABLE c-002: able (was: held: rotation since 253s)`; rotate.log `15:24:32Z RELEASE FAIL` | open, n=1 |
| 9 | 20261031T1115Z-master (1) | ACK 600 s | the ack scan was blind: the new c-002 acked 9 s after its start, its result sat in its outbox, and `spl_rotate_ack_seen` returned 1 for 600 s | transcript: ack command 11:16:04Z; rotate.log `11:16:07Z ACK OK sent by pid 504671`; outbox `20261031T111607Z--c-002--ack-rotation-...json` | **fixed** (C1) |

By cause, n=9: the successor's vendor on its usage limit 5 (#1, #2, #4, #5,
#7); a blind ack scan 1 (#9); RELEASE against the lease loop 1 (#8); not
proven 2 (#3, #6).

Two crons on one seat: during #9 the lane rotation also rotated g-002
(`20261031T1116Z-lane-g-002`, SPL-4501, not this lane's) and failed the same
way, its ack in the same outbox. No run of the window followed the wrong pid
after a switch.

### 10.3 The fixes

- **C1 the ack scan** (`spl_rotate_ack_seen`, rotate-lib). Since SPL-4031
  (2026-10-28 19:20Z) a seat switch leaves one real spool dir and no
  a-/c-/g-/m-/q-00N link. The scan handed all five outboxes to one `find`;
  the missing ones made `find` exit 1, and under the `./run` pipefail the
  pipeline failed though `grep` matched. Measured on the live outbox, the
  same function and data: rc 0 without pipefail, rc 1 with it. Only the
  outboxes that exist are read now. Box 1's seat 002 has no letter link
  (its last switch 2026-10-31 12:26Z), so every master rotation and lane,
  restart or vendor-failover ack of that seat failed this way; seats 001
  and 003 and all of box 2 still had their old links. Test:
  `csi-spl-orc/src/bash/tests/rotate-ack-seen.tst.sh`.
- **C2 the usage-limit menu** (`SPOOL_START_DIALOGS`, start-check). "Stop
  and wait for limit to reset" and "Switch to usage credits" now name the
  `usage limit` dialog: the run fails in seconds as SPAWN, the old session
  keeps the role, and the alert names the limit instead of a missing ack.
  Test: `spawn-agents/tests/test-start-check.sh`.
- **C3 one vendor decision per standby swap** (`spl_disp_standby_one`,
  `spl_disp_run`). The swap's decision is the one spawned
  (`ROTATE_VENDOR_FIXED=1`); lane-mix is asked once. Test:
  `dispatch-rotate.tst.sh` case 19, SPL-4507. Row #2 is this pattern too:
  rotate.log 16:05:03Z `STANDBY OK c-003 ... grok replaces it`, and the
  second decision at 16:08:53Z spawned claude, "but the grok standby cannot
  either (g-002 S2 kind=limit 0m ago)". With C3 alone that run spawns grok,
  whose limit was filed about 3 min 50 s after the decision (n=1).
- **C4 the decided vendor re-checked before the spawn**
  (`spl_rotate_limit_since`, rotate-lib; `spl_disp_run`). C3 removed the
  only re-check: the swap notes when it decided (`ROTATE_VENDOR_AT`), and
  just before the seat switch the decided vendor's watchdog verdicts
  (`<wd>/ctx*/<id>/out.s2`, the files `spl_rotate_failover_vendor` and
  `spl_rotate_grok_out` read) are read again, no second lane-mix call. Its
  newest verdict since the decision saying `S2 kind=limit` (claude:
  `kind=auth` or `kind=login`) ends the run as `FAIL SPAWN: the decided vendor <v> went on
  its limit after the decision (<evidence>): no spawn`; the old session
  keeps the role, and no vendor known out is spawned instead. The start
  check's `usage limit` dialog now carries its hint (the login has no
  quota until its reset: the successor must be another vendor), and the
  menu's words match only as its numbered option line, not quoted in a log.
  Tests: `dispatch-rotate.tst.sh` case 19, SPL-4728;
  `spawn-agents/tests/test-start-check.sh`.
- **C5 the weekly % before a successor** (`spl_rotate_weekly_first`,
  rotate-lib; the last step of `spl_disp_vendor` and
  `spl_orch_rotate_vendor`, so the master and failover rotations, the
  standby swap and refresh and the orch rotation all pass it). SPL-5697,
  spec 175 task 5.8: a session spawned at 17:49 hit "You've hit your weekly
  limit" at 18:11; the rotation had started a claude seat with the box at
  99..100 %. A claude or grok successor whose weekly usage on this box
  (`spl_box_quota_known`, the reading the placer holds lanes on) is at or
  over its mark (`spl_box_quota_max`: cnf `vendor_weekly_max_pct.<kind>`,
  else `weekly_max_pct`, 90) goes to the other one of the two when that one
  can act (grok: `spl_rotate_grok_why`; claude: `spl_rotate_claude_out`)
  and is under its own mark: the vendor reason ends `; but claude weekly
  99% >= 90%: grok`. Else it stays, both reasons named (`..., but grok
  cannot take it (<why>): claude stays`). No reading = no change. agy, the
  second claude login (`ROTATE_CLAUDE_CONFIG_DIR`) and
  `ROTATE_GROK_STANDBY=0` are left as they are. Test:
  `csi-spl-orc/src/bash/tests/rotate-weekly-first.tst.sh`.
- **C6 active Claude S2 verdicts and idle seats** (`spl_rotate_claude_out`,
  `spl_rotate_limit_since`, rotate-lib; SPL-8378): `S2 kind=login` counts as
  Claude unable to act alongside `kind=limit` and `kind=auth`. An active
  Claude hit (within `ROTATE_CLAUDE_ACTIVE_S`, default 90 s, or on a live
  Claude seat from `agent-run.tsv` / readable proc entries) is never masked by
  another seat's clean `out.s2`; an older non-live hit is cleared only by a
  newer clean verdict whose seat is not idle or unproven since the hit
  (heartbeat `progress_ts > hit` when `ctx*/<id>/heartbeat` exists). Tests:
  `orch-rotate.tst.sh` section 20, `dispatch-rotate.tst.sh` section 19.
- **C7 a login screen is out, and its swap goes to another vendor**
  (`spl_disp_seat_out`, `spl_disp_login_stuck`, `spl_disp_standby_vendor`,
  dispatch-rotate; SPL-8390). A standby box, 2026-12-18: c-002 and c-003 sat on
  `Login expired` for about 5 h (watchdog asks 7ab00684, 7e69c1b6), and the
  standby swap never judged them out: it read only `kind=limit|auth`.
  - `S2 kind=login` is out with its own window, `ROTATE_DISP_LOGIN_FRESH`
    (default 604800 s, as long as a dead key: a login does not heal by
    waiting, unlike a limit; a newer clean verdict of the seat ends it).
  - It counts only once login-check could not restore the seat, read from
    the watchdog's own episode files `<wd>/<id>.ep.S2.*`: `.dm` (the
    watchdog asked a human to /login) at once, else an episode
    (`.lc_since`, `.lc`) at least `ROTATE_DISP_LOGIN_GRACE` s old (default
    `WD_LOGIN_HEAL_GRACE`, 900). No episode file = not yet.
  - Does a swap help? Not to claude: the successor starts under the same OS
    user and the same `~/.claude` login, so it opens on the same screen.
    With no `ROTATE_ROLE_VENDOR` (the box default) the guard said
    `dispatch seats: claude`, and the swap ended `no replacement`. Now
    `spl_disp_standby_vendor` sends a claude pick while claude cannot act
    (`spl_rotate_claude_out`, C6) to the grok standby when grok can act
    (`spl_rotate_grok_why`); else nothing is replaced and both reasons are
    logged. The same applies to a claude seat out on a limit or a dead key.
    `ROTATE_ROLE_VENDOR` set, `ROTATE_GROK_STANDBY=0` and a seat on the
    second login (`ROTATE_CLAUDE_CONFIG_DIR`) keep the guard's pick. A
    second-login (claude2) standby is not picked here.
  - The swapped-in grok seat's 30-min refresh (FR-046) asks the same pick,
    so it is refreshed as grok while claude cannot act, and handed back to
    claude by the first refresh after claude can act. A claude seat that
    is due is refreshed as itself. For this pick a `kind=login` verdict
    holds `ROTATE_DISP_LOGIN_FRESH` too (`spl_rotate_claude_out` with
    `ROTATE_CLAUDE_LOGIN_FRESH`), not the 6 h limit window: after the swap
    nothing writes the out seat's verdict again, and a 6 h window handed the
    grok seat back onto the dead login (R7 W1). Claude can act again only on
    a newer clean claude verdict. A limit keeps the 6 h window: it heals.
  - Test: `dispatch-rotate.tst.sh` sections 19 and 29 (SPL-8390 cases).

Open, not built here (each n=1..2): #5 and #7, claude judged able while its
login is on a limit. The watchdog's `<id>.limit` reset epoch is no guard: on
2026-10-31 box 1 held claude seats on a limit until 2026-11-05T09:00Z while
claude seats worked, so a newer clean verdict must keep clearing it. With C2
such a start ends in seconds instead of 600 s. #8, the RELEASE wait against
the lease loop's able refresh of the new pid. #2's other half: the swap
that decides claude although both vendors are already out at the decision
(`... but the grok standby cannot either (...): claude`); C4 re-checks only
verdicts filed after the decision, so with C2 that start still fails in
seconds as SPAWN.

## 11. Change log

| version | date | change |
|---|---|---|
| 1.1 | 2026-11-04 | R8, FR-047 (SPL-4807): a standby machine's orchestrator is refreshed in place once it is 2 h old; FR-010 gate 3, FR-044 and FR-053 follow |
| 1.2 | 2026-11-05 | FR-047 (SPL-4878): the standby keys are kept in the orch ctx, so a resumed refresh or re-seat logs no `lease-moved`; case 25 tests the failover branch of the standby gate |
| 1.3 | 2026-11-27 | FR-013a (SPL-6615): the start check written down; an `auth/login` start in the shared-credential refresh gap waits for the healed credential and respawns once; the dialog FAIL logs the screen |
| 1.4 | 2026-12-10 | FR-064 (SPL-7686): a claude seat's extra launch flags (`--mcp-config`) are recorded at the spawn and kept by the rotation and the restore |
| 1.5 | 2026-12-10 | FR-064 (SPL-7686, R7 a-824): an allow-list of extra flags, the record in a box-user-only `launch/` dir and checked (owner, mode, symlink, one line), a restore never trusts an inherited `RESTORE_EXTRA_FLAGS`, the lane restart keeps the flags too |
| 1.6 | 2026-12-11 | FR-064 (SPL-7718): `--` before the seed when extra flags are set; the variadic `--mcp-config` swallowed the seed and the c-715 lane restart started no claude |
| 1.7 | 2026-12-11 | FR-064 (SPL-7718, R7 a-992 W2): a fresh claude restore (sid `-`) with extra flags puts `--` before its kick; "a restore needs none" held only with `--resume` |
| 1.8 | 2026-12-14 | FR-065 (SPL-7886): one test for a signed-in agy, the unified and the legacy form; four readers knew only the legacy token file, so a box signed in with agy 1.5.30 got no agy lane |
| 1.9 | 2026-12-18 | SPL-8378 (C6): `spl_rotate_claude_out` and `spl_rotate_limit_since` match `S2 kind=login`; active/live Claude hits are not masked by an idle seat's clean `out.s2` |
| 1.10 | 2026-12-18 | SPL-8390 (C7, FR-044): the standby swap counts `S2 kind=login` out once login-check could not restore the seat, and a claude seat out goes to the grok standby, not to claude on the same login |
| 1.11 | 2026-12-20 | SPL-8642 (FR-040): the dispatcher seed names the live orchestrator, not the one its brief was rendered with; a c-002 brief rendered while a-001 held the orch sent its retire reports to a-001's unread inbox |
| 1.12 | 2026-12-21 | SPL-7818 (FR-017): notice strips start and respawn in the seat spool dir (`-c`, `SPOOL_NOTICE_PANE_V=9`); `orphan-process-reap.func.sh` spares non-test-fixture processes of a live seat by live tmux pane, live spool-dir args, or live `.pokes/notices.log` strip command line |
| 1.13 | 2026-12-27 | SPL-9702 (FR-051): an orch state written before the box's last boot is not in flight; it holds neither the dispatch run nor the heal off |
| 1.14 | 2026-12-31 | SPL-8304 (FR-054): the desk reconcile does not retire a seat the boot restore still owes a window, for 1800 s after the boot |

<!-- last-edit: 2026-10-02T04:40:00Z — CLE-77941 -->

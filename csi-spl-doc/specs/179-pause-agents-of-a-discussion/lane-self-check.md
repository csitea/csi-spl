# Spec 179, section 11: the lane self-check (an agent with no lane wraps up, then is frozen)

Part of [spec 179](spec.md) (pause the agents of a discussion), issue SPL-7331,
epic SPL-2398. A file of its own beside `spec.md` because `spec.md` is being
edited by another live lane; the next edit of `spec.md` links it from its
section list.

## 11.1 The owner's words (HUM-10, t1 `8ed88c16`, msg `ebc87098`), verbatim

"Well, there might be some kind of mechanism: an agent which is running should
check whether or not it does have a lane within every 2 minutes, directly from
the database, but via a precompiled shell action (so that it wouldn't have to
figure out the exact poll whenever it has to do that check).

Whenever it doesn't have a lane, it should just wrap up and commit and try to
stay still. Then, within the next 5 minutes, the orchestrator should simply
Ctrl+Z it."

## 11.2 The check: `do_spl_lane_have`

1. One precompiled action, `cd csi-spl-orc && AGENT_ID=<id> ./run -a do_spl_lane_have`
   (`csi-spl-orc/src/bash/run/spl-lane-have.func.sh`). Any agent, a human or
   the caller of 11.3 runs it the same way.
2. It makes one hub read: `spool lane --fleet <fleet>`, every row, open and
   done. That is the lane map's read (`spl_lane_hub_read`, its tries and its
   desk key); no new credential. The hub answers from `fleet_lanes`.
3. It prints one line and exits with its verdict:

   | line | exit | when |
   |---|---|---|
   | `LANE <id> yes live <why>` | 0 | an open row of `<id>` on this box whose stored state (`lane_state`) is `live` |
   | `LANE <id> yes exempt <why>` | 0 | a seat with a standing role (11.5) |
   | `LANE <id> no paused <why>` | 3 | its open row is `paused` (3.4) |
   | `LANE <id> no done <why>` | 3 | no open row, and a `done` row on this box newer than the seat's placement: the lane was closed or its id retired |
   | `LANE <id> unknown - <why>` | 1 | no fleet; the hub did not answer; its open row, or its only `done` row, is another box's; the hub holds no row at all for `<id>`; its newest `done` row on this box predates the seat's placement, or the seat was placed inside the grace (7 below) |
   | (a FATAL log line) | 2 | `AGENT_ID` is not an agent id |

4. **"Has a lane"**, precisely: `<id>` has a row in `fleet_lanes` (the
   operator workspace's fleet) on this box with `state` open (`live` or
   `paused` on the wire, spec 179 3.4) and stored `lane_state` `live`.
5. **"No lane" needs proof.** It is `paused`, or a `done` row and no open one.
   A missing row is `unknown`, never `no`: a lane whose put the hub refused has
   none. Measured on 2026-12-05: this lane's own put was refused
   (`<spool root>/c-078/lane.log`: `hub refused: bad_frame (topic 8ed88c16
   names no single discussion (rdb 0264: a lane needs one))`), so the lane map
   showed it `src local` only. Read as "no lane", it would have been frozen
   while it worked.
6. "Could not tell" (exit 1) is never treated as no, by anything.
7. **A reused id is not its old lane** (SPL-7695). Ids are handed out again
   after a 24 h quarantine and `fleet_lanes` keeps one row per id and box, so
   until the new placement's put lands the row is the id's former lane.
   Measured 2026-12-10: c-645 was placed 20:44:16Z and got a WRAP-UP at
   20:44:17Z from its old row, closed 2026-12-08 18:16Z. So a `done` row is
   `no` only when it is the id's newest row on this box (the latest
   `updated_at` among this box's rows: ids are per box, so another box's
   `done` row is that box's lane and reads `unknown` here) and the
   seat's placement, the mtime of `<spool root>/<id>/lifetime/brief.md`
   (written by every spawn), is older than it and older than
   `LANE_HAVE_PLACE_GRACE_S` (default 300 s, covering a slow put and a clock
   skew between the box and the hub). Otherwise it is `unknown`. A seat with
   no brief file keeps the old reading. A rotation that puts the brief back
   (`spl_lane_rotate_brief_back`) keeps its mtime (`cp -p`).

## 11.3 The 2-minute caller: `do_spl_lane_self_check`

1. The check runs outside the model. The agent wakes by the spool poke, never
   by a poll loop of its own (seed rule), so no model schedules anything. A
   box cron row does it: `lane-self-check`, `*/2 * * * *`, in
   `csi-spl-orc/cnf/box-crons/box-crons.manifest`, running
   `src/bash/scripts/lane-self-check-cron.sh` on every box under its own lock.
   That script runs `DRY_RUN=0 ./run -a do_spl_lane_self_check`.
2. Why a new cron row and not an existing loop: the per-minute
   `paused-seats-free` run and its SIGSTOP watcher act on paused lanes only,
   and both belong to another lane's live work. A separate row keeps the
   files apart and can be turned off on its own.
3. One pass reads the hub once (11.2 step 2), then each agent with a live
   window on this box (`spl_lane_live_here`, the tmux window names) gets the
   verdict of 11.2 (`spl_lane_have_eval`, the same code):
   - **yes**: nothing. If the agent has a record (11.4), it is cleared; a
     frozen agent first gets `SIGCONT` to its recorded pid.
   - **no, paused**: nothing. The pause path owns a paused lane (3.3.2: the
     `SIGSTOP` of step 0, the `PAUSED` note, the drain).
   - **no, done, first time**: one WRAP-UP note, then the record.
   - **no, done, again, less than 300 s after the first no**: nothing.
   - **no, done, 300 s or more after the first no**: the freeze (11.4).
   - **unknown**: nothing.
   - **the hub did not answer, or tmux cannot be read**: nothing for anyone in
     that pass.
4. The WRAP-UP note goes from the orch role seat (`spl_role_seat 1`) to the
   agent, kind `note`, task `lane-check-<id>`. The text, fixed:

   > WRAP-UP: the hub has no lane for `<id>` (`<why>`). Commit what is done (a
   > WIP commit on your branch), push nothing unreviewed, write where your
   > issue stands, send your result if it is not sent, then stay still: run no
   > command, start nothing new, schedule nothing. Still no lane at `<UTC>`:
   > this agent is frozen (Ctrl+Z, SIGTSTP). Check it: cd csi-spl-orc &&
   > AGENT_ID=`<id>` ./run -a do_spl_lane_have. Wrong? Tell the orchestrator
   > now.

   No delivery (no `msg_id` back from `spool-send.sh`), no record: the next
   pass sends it again.

## 11.4 The freeze, 5 minutes later

1. The record is `<spool root>/<id>/lifetime/lane-self-check`, one line,
   tab-separated, written atomically: state (`noted`, `would`, `frozen`), the
   pid, its start time (`/proc/<pid>/stat` field 22), the first-no epoch, the
   note's `msg_id`, the freeze time, and how (the verdict line, or the signal).
2. The pid is the agent's vendor CLI process: the lowest pid whose environ
   carries `SPOOL_AGENT_ID=<id>` (`spl_paused_sigstop_pid`, the pause path's
   lookup). It is read when the WRAP-UP goes out and recorded. Never a
   pattern, never a list of pids.
3. At `LANE_SELF_CHECK_FREEZE_AFTER` (300 s) or more after the first no, still
   no:
   - The recorded pid's start time is not the recorded one (it died or the
     pid was reused): no signal. The record goes, so the next pass sends a
     fresh WRAP-UP.
   - Its push or pre-push runs (`spl_paused_seat_busy`,
     `spl_paused_seat_gate`): no signal this pass.
   - Otherwise `SIGTSTP` (what Ctrl+Z sends) to that ONE pid, as the pid's
     owner. If its state is not `T` (stopped) within
     `LANE_SELF_CHECK_STOP_WAIT` (3 s), then `SIGSTOP`. The record becomes
     `frozen` with the signal that worked. Neither worked: the record stays and
     the next pass tries again. Never pid 0 or 1, never the caller.
4. **On in the cron run since the owner's go** (t1 8ed88c16, msg d76783b9,
   "GO — Go", SPL-7339). The cron script `lane-self-check-cron.sh` passes
   `LANE_SELF_CHECK_FREEZE=1` to the action unless its environment says
   otherwise. **Kill switch**: `LANE_SELF_CHECK_FREEZE=0` in the box crontab's
   environment; step 3 is then one `WOULD FREEZE <id>` log line per record
   (state `would`), and no signal is sent. The action run by hand
   (`./run -a do_spl_lane_self_check`) keeps its own default, 0 (off), unless
   told. `LANE_SELF_CHECK_DRY_RUN=1` makes the whole run a plan (no note
   either).

## 11.5 Exempt seats

These read `yes exempt` and are never noted or frozen, whatever their rows say:

1. a role seat, `001..003` of any vendor letter (`spl_is_role_seat`);
2. an id that `lease.conf` names as `LEASE_MASTER`, `LEASE_FAILOVER` or
   `LEASE_ORCH`;
3. a desk seat: the id answers a whole workspace, i.e. it has mailboxes on
   the desks of 2 or more workspaces, or on another box's desk
   (`spl_archived_seat_desks` read through `spl_archived_seat_workspace_wide`,
   the same test the archive, pause and park paths use). One mailbox on its
   own workspace's desk of this box is NOT a desk seat: every plain lane gets
   one when it posts in a topic (SPL-7371, measured 2026-12-07 on one box,
   tree b2b1514339: 14 of 21 live non-role windows read `exempt a desk
   seat`, build and review lanes among them, so the freeze never reached
   them);
4. a standing seat: its `lifetime/brief.md` opens with `# Seat brief`.

## 11.6 How a frozen agent is resumed or closed

1. **Resumed.** The hub gives it a lane again: a fresh `live` row for the id
   (`lane-map.sh put --agent <id> ...`, the spawn path's put). The next pass
   reads yes, sends `SIGCONT` to the recorded pid (only if its start time
   still matches) and clears the record. By hand, as the pid's owner:
   `kill -CONT <recorded pid>`.
2. **Closed.** The orchestrator closes it like any finished lane:
   `tmux-close-window.sh --agent <id> --retire`. A frozen agent's work is
   already committed (11.3 step 4) and its worktree is kept 24 h (developer
   guide section 8).

## 11.7 Tests

`csi-spl-orc/src/bash/tests/spl-lane-self-check.tst.sh`, hermetic: the hub,
tmux, the desks, the busy read, the pid lookup, the sender, the signal and the
clock are stubs; the processes are a fake `/proc`. It covers yes, no (done),
no (paused), unknown (no row, another box's row, hub down), the exempt seats,
a lane with one desk mailbox (not exempt: `no` with a done row, `unknown`
with no row; SPL-7371), a reused id placed after its old done row and a
seat placed inside the grace (`unknown`, no WRAP-UP), three done rows on
this box out of time order (the newest one decides) and a done row on
another box only (`unknown`, no WRAP-UP; SPL-7695),
the dry run, one WRAP-UP only, no freeze at 120 s or 299 s, the freeze off by
default (WOULD once), `SIGTSTP` then `SIGSTOP`, a push in flight, a reused
pid, `SIGCONT` when the lane is back, the switches' range checks, and the
cron script passing the freeze on (1 with no env, 0 with the kill switch).
Each guard has a red control: the test cuts the guard out of a copy of the
action file (or of the cron script) and the case that holds it must fail.

<!-- version: 0.3.1 · updated: 2026-12-10 · last-edit: 2026-12-10T22:14:36Z -->

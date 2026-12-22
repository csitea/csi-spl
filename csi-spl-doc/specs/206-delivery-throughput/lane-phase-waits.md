# Lane phase waits: where a `build` lane really waits (SPL-8958)

Spec 206 F4 (rows R13, R14a, R14b, R14c) gave a lane row its `phase`. Owner
loop prompt, t1 fe1786b9 msg e0fe4403, top-3 action 1: the lane map could not
show where the lanes were waiting while master took no commit from 09:29Z to
12:26Z on 2026-12-21. This page is the measurement, before the fix (repo
`CLAUDE.md`: "a speed-up starts with a measurement").

## 1 The measurement

One reading, n=1, on one box (the box that runs the lane), 2026-12-22
04:07Z..04:15Z, origin/master `1908c94ad`. Sources per row: the fleet lane
map (`LANE_FORMAT=json ./run -a do_spl_lane_map`), the lane's tmux pane,
the box's gate slot dir (`/var/tmp/csi-spl-gate-slots`: `slot-<i>.who`,
`q-<seq>` tickets, `orc-features.lock.who`), the running processes
(`ps`, `AGENT_ID` in `/proc/<pid>/environ`), the review-ready logs
(`~/.cache/csi-spl/review-ready/<sha12>.log`) and `origin/review/<agent>-*`.

### 1.1 The rows that read `build`

| row | phase on the map | where it really was | why the phase is wrong |
|---|---|---|---|
| c-360 | build | `do_spl_review_ready` running since about 03:31Z (pid 2645704); pane: "do_spl_review_ready is running in the background, I have not sent READY" | the self-check gate had not finished; nothing writes a phase while a gate waits or runs |
| c-363 | build | `do_spl_review_ready` since 03:17Z; its pre-push run held ticket `q-000000003030` in the slot line, then the box's `orc-features` lock (`orc-features.lock.who`: c-363) | waited for a gate slot and the orc-features lock: no phase for that wait |
| c-367 | build | `do_spl_review_ready` since 04:00Z; ticket `q-000000003031` (its `api` part) in the slot line | waiting for a gate slot |
| c-373 | build | `do_spl_review_ready` since 03:43Z; ticket `q-000000003029` (its `orc` part) in the slot line | waiting for a gate slot |
| c-001, c-002, c-003 (both boxes) | build | role seats | right: a role seat is no lane and the box pick skips it |
| c-040, c-077, c-116, c-406, c-489, c-499, c-830 (`<id>-rotate` branches), c-538, c-718, c-730, c-822 | build | not measured: their panes and slot dirs are on another box, not readable from this one | unknown |
| c-187, c-361, c-907, c-914 | build | not measured (another box). c-187's row was last written 2026-12-18T10:55Z, 3.5 days before | unknown; c-187's age suggests a row nobody closed |

Two lanes in the slot dir, c-370 and c-372 (each holding a slot with
`pre-push orc` / `pre-push iac`), had **no hub row**: the map showed them only
from their local worktree, with no phase. `do_spl_lane_phase` cannot write a
phase for them (exit 6, no open row). That is outside this lane's scope and
went to the orchestrator.

### 1.2 The 5 rows with a review branch

The brief counted 5 `build` rows of agents that also have an
`origin/review/<agent>-*` branch (deb, 00:33Z). On this reading the same test
gives c-040, c-116, c-538, c-907 and c-914, and each of those branches belongs
to an **earlier lane of the same id** (agent ids are reused): for example
`review/c-914-s150-b10` is from 2026-11-02, while c-914's row is the SPL-8105
land seat. A review branch named by the agent prefix is therefore no proof of a
stale phase; the branch name must match the row's branch.

### 1.3 The callers of `spl_lane_phase_set`

| caller | ran on the measured rows? | evidence |
|---|---|---|
| `spl-review-ready.func.sh` (wait-review on rc 0) | not yet: the 4 runs above were still inside their gate | `ps` (the 4 `do_spl_review_ready` pids), empty `<sha12>.log` for each |
| `spl-review-go.func.sh` (wait-go, build) | no PASS record for these lanes yet | no review seat placed for their shas |
| `spl-land-queue.func.sh` (wait-land) | not reached | none of them was GO |
| `spl-land-train.func.sh` (build on a send-back) | not reached | |
| `do_spl_push_master` worker (landed) | wrote `landed` for c-686 and c-706 | their rows read `landed` |

No write was found reset: a lane's re-put (`spl-lane-put.func.sh`, at spawn
and on every heartbeat) sends no `--phase`, and the hub keeps the stored one
(`fleet_lane_postgres.go`, `COALESCE(NULLIF($15, ''), fleet_lanes.phase)`).
So the measured gap is not a missed write but a **missing phase**: the time a
lane's gate waits for a box gate slot or the orc-features lock (here 7 to 52
min per lane, 4 lanes at once) reads `build`.

## 2 The fix

- `wait-gate` (rdb 0412): written by the gate-slot lib when a gate takes a
  ticket in the slot line or the orc-features line (`_gs_phase wait`,
  `csi-spl-iac/lib/bash/funcs/gate-slot.func.sh`); the phase it replaced is
  saved and put back, only while the row still reads `wait-gate`, when the
  gate starts or is refused (`_gs_phase back`). The writer is
  `do_spl_lane_phase` with `LANE_PHASE_SAVE` and `LANE_PHASE_IF`. The box
  pick's lane cap counts it as not building, like every phase but `build`.
- `phase_since` (rdb 0412): the hub stamps it when a put changes the phase
  and keeps it on a put with the same phase (or none), so time in phase can
  be read per row.
- `do_spl_lane_phase_report`: per phase, the count and the p50 and max time
  in phase over the live rows; the holder and the orchestrator read it for
  the hourly measurement.

Two waiters of the same lane at once (parallel parts): the second finds the
row already `wait-gate` and saves nothing, so the first one's start puts the
phase back while the second may still wait. The map then reads the phase from
before the wait a little early, never a wrong older one.

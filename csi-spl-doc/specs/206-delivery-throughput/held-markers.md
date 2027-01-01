# Held markers of the spawn queue and placer (SPL-8402)
As on origin/master `621a1e977c`; section 5's fixes (SPL-8402 r3) are cited by function. `p:` `q:` 
`a:` `c:` = `csi-spl-orc/src/bash/run/spl-spawn-{place,queue,after,claim}.func.sh`; files live in 
`<asks dir>`; `.place.lock` (`p:359`) is a mutex.
## 1. Held markers (meaning; set; clear; effect)
- **Hub `hold_reason`** (`store/fleet_ask_holds.go:106`, <=240 chars): the `.place.wait` reason, 
`held: waiting on` = `After:`, first in the line even under an earlier hold (gap 2). Set: 
`holds_send` `p:3232`, home rows `home_p1_send` `p:3274`. Cleared by the next map; pause/resume 
NULL (`store/topic_pause_postgres.go:139-141`). Read cross-box by `q_p1_stuck` `q:268`, `q_p1_pre` 
`q:318`; `away_hold` `p:2799` keeps its `held: waiting on` head.
- **Room hold**: `no_room` `p:1312` (windows, gap, load) holds the line at `p:452-456`; the head 
keeps its place; `room_wait` writes `no room: <why>` to its `.place.wait`, drops every other `no 
room: ` line, all of them when there is room (gap 4). Not a P1 or grace class; the seat alarm 
re-judges it.
- **`.place.wait`** (`id\tepoch\twhy`): set by every hold and the room hold via `place_wait` 
`p:3201`. Clear: launch `p:3070`; `wait_keep` `p:3217` from `mark` `p:487` and each hold. Seen: 
`WAIT` of `q_waits` `q:110` (`STALE` >15m), `spl_desk_running_ask` 
(`spl-desk-running-ask.func.sh:26`, reads `:74-76`), `spl_fsa_hold` 
(`spl-fleet-stopped-alarm.func.sh:148`).
- **`.place.last` / `.place.agent`**: the gap after a launch. `take` touches `.last` `p:1644`, a 
HOLD puts it back `p:1649`; the launch writes `.agent` `p:3069`. `gap_hold` `p:1385` (via `no_room` 
`p:1317`) holds 3 min, then up to 10 min until that lane shows progress.
- **`.place.preempt`** (`id\tepoch`): holder only; `preempt` `p:1354-1361` pauses one P3..P5 lane 
for an eprio-1 head on a window or load hold, once per ask ever; `SPAWN_PREEMPT=dry` by default.
- **`.place.slugs` / `.place.lanes`**: decide if an `After:` row is held: launches (`a:475`, read 
`a:99`), hub lane map kept 15 min (`a:176`); neither knows it: `held ... never placed` (`a:278`).
A read-only run (`SPAWN_AFTER_READONLY=1`) writes neither: the queue view, the placer and the 
fleet-stopped alarm share one lane map a run, in a temporary directory that goes when the run ends 
(`spl_spawn_after_run_copy`, SPL-10312). A failed read is not kept.
- **`.place.p1sent` / `.place.holds`**: home rows sent as `held: waiting on` (`p:3293`, re-read at 
15 min `p:3328`); the last map sent (`p:3242`), not re-sent unchanged.
- **`.place.prio-hold`**: P1..P4 rows on `After:`, cordon, silent-box or quota holds (`p:665`); at 
120 min `prio_exempt` `p:699` lifts the barrier, not PRIO-01; noted once (`p:715`, `p:731`).
- **`.place.dark` / `.handed` / `.unread`**: silent box retry (`p:3164`, cleared `p:3147`); handed 
to the holder (`p:3343`, pruned `p:490`); launch exit 0, no id (`p:3123`, `p:1302`), never put 
back.
- **`.place.after-alarm` / `.place.seat-alarm`**: one blocker per ask and kind, pruned to the 
queue: `after_alarm` `a:432`, `seat_alarm` `p:1239` (file `p:1241`).
- **Queue view** (`q:60-79`): `POS` `placing` or `pos/len`; `WAIT` (`q_waits`, placer pauses of 
`queued` rows by `q_paused` `q:131`, called `q:78`); `HELD`/`RELEASED` (`q_afters` `a:573`). Hub 
`state='paused'` rows never show: `q_rows` `q:200` keeps `queued`/`acked`.
- **PRIO-01 globals** (rows of `eprio` 1, `q_eprio_jq`: priority 1 or `ci`, gap 1): 
`SPL_SPAWN_P1_EXEMPT` (prerequisites of every P1 row) reset `q:239`, set by `q_p1_pre` `q:346`, 
used as `SPAWN_PLACE_P1_EXEMPT` `p:424` and by `q_p1_holds` `q:352`. `SPL_SPAWN_P1_STUCK_IDS` 
`q:252` leave `SPAWN_PLACE_BARRIER` (`p:425`, `p:692`), the queue's min eprio; `held_jq` `p:576` 
holds P4/P5 above it, P3 when it is 1.
## 2. Row states
`queued` -> held (still `queued`) | `paused` (hub) | `placing` (`acked`) | `declined`. `placing` -> 
`placed` (`done`, `placed: <ID>@<box>`) | `queued` after 30 min (`stalled` `p:1288`, not 
`.unread`). The slug claim frees when the seat is gone (`c:156`).
## 3. Holds in tick order: the first one wins
`p:437-446`: `p1_hold`, `paused`, `work_window`, `review_vendor`, `agy`, `away`, `pin`, `agy_box`, 
`dark`, `after_hold`. Each drops its rows from the line (`p:1941`, `p:2783`, `p:2811`, `p:2881`), 
so the first hold's why is the row's line. One exception (gap 2): `after_hold` also tests the rows 
an earlier hold dropped; held on `After:`, the line is `held: <state>; <earlier why>`.
## 4. The P1 rule (PRIO-01 first)
P1 = `eprio` 1: priority 1 or a `ci` row, as for the barrier and the preempt (gap 1); the band 
takes a `ci` row before the priority-1 rows (SPL-9532). While a fleet P1 row is `queued` (or 
`placing` < 30 min) and can start, every non-exempt row below P1 holds (`p1_hold` `p:518`, claims 
`c:74`). One that cannot start (`q_p1_stuck`: `After:` held, its work window 
(SPL-9271, `spl_ww_ask_held_r`: from the window itself), topic paused, or its last hold agy, 
vendor quota, cordon or silent box, `q_p1_hold_r`: this box's `.place.wait`, else the hub reason; 
gap 3; a cordon only where it applies, gap 6) holds nothing; its prerequisites stay exempt. A hub `paused` P1 row is outside the set 
(`q_p1_r` `q:242` selects `queued`/`acked`). A P1 head may preempt.
## 5. Gaps (SPL-8402)
1. `ci` = eprio 1 (barrier, preempt `p:570`); PRIO-01 read `.priority` (`q:242`). Done in eb3c9dedf.
2. First hold wins: a row also paused or pinned never reached `after_hold`; the hub got no `held: 
waiting on`, so a far P1's prerequisite stayed held. Done in eb3c9dedf.
3. A P1 on an agy, quota, cordon or silent-box hold counted as startable. Owner ruled A (poll 
cc00cd61, msg 7e64bbe7): not startable. Done in eb3c9dedf.
4. The room hold set no reason. Done in eb3c9dedf.
5. `home_p1_send` sends a whole snapshot map, racing `holds_send` (`p:3289`): the hub's `holds` 
op replaces the whole map (`askPlanHolds`), so the later send wipes the other's holds. Part 1 done 
(SPL-8690): ask op `holds_merge` (`spool ask holds_merge --by <ID>@<box> --holds '{"<ask_id>": 
"<why>"}'`), same body, line rules, `AskHoldsMax` cap and changed-rows-only write as `holds`, but 
only the named asks change, an empty reason clears one, the rest keep theirs; `holds` unchanged 
(`store.AskHolds.Merge`; tests `hub/fleet_ask_holds_merge_test.go`). Part 2 OPEN: the orc switch, 
`home_p1_send` uses `holds_merge`, the whole map on a hub without it (live on dev and prd first).
6. A cordon hold counted on every box: one box, cordoned and too slow to read the lane map, wrote 
`CORDONED` to the hub, and another box started a priority 2 row past a P1 row it could start itself 
(2026-12-28, n=2). Done in SPL-9887. The two sentences that name a box, and their one reader, are in 
`spl-box-cordon.func.sh` (`spl_box_cordon_says`, `spl_box_map_unread_says`, `spl_box_hold_box_r`).
   - A cordon hold is "cannot start" on the box it names, for a row pinned to it, and on a box that 
may not start the row (`q_p1_here`: no brief here, or a home placer and the row is queued from or 
pinned to another box: the orch holder starts it). Else the row holds the line.
   - An unread lane map on a cordoned box is a retry (`<box> could not read the lane map, ...`): the 
row can start and holds the line, but not on a home placer that may not start it.
   - "every box with a sample is CORDONED" names no one box: cannot start anywhere, as before.

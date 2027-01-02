#!/bin/bash
#------------------------------------------------------------------------------
# @description The spawn queue's placer, one tick (owner HUM-10, t1 c9beaa77
# @description msg ca668844: "once resources are free they will be just
# @description taken"; rdb 0180). It replaces the orchestrator's hand-kept
# @description queue file and runner loop. Every machine may run it; the
# @description machine whose agent holds the orch role places (the same rule as
# @description the asks tick), and every other machine places only the rows
# @description queued from it whose brief is there, past SPAWN_PLACE_HOME_MIN
# @description (the home placer, SPL-7310; spl_spawn_place_home_by), only on
# @description itself, never on another box (SPL-8809); with its own run on (cnf
# @description env.box.intake any_row, SPL-9989) any queued row. Each tick, in order:
# @description   1. STALLED - a request the placer took (acked, "placing") and
# @description      not closed within SPAWN_PLACE_LOCK_MIN goes back in line at
# @description      its old place (enqueued_at is set once), before the asks
# @description      tick's own lock timeout could ever re-raise it
# @description  1b. ACKED (SPL-9543) - an acked row, by any placer or a seat's
# @description      claim, whose lane the fleet lane map shows live is closed
# @description      "placed: <ID>@<box>"; one with no lane, the map read with
# @description      the hub's answer, goes back in line after
# @description      SPAWN_PLACE_CLAIM_MIN (10); an unread map keeps it
# @description      (spl-spawn-place-acked.func.sh). Holder and home placer
# @description   2. ONE ROW, ONE START - a request somebody is starting (acked)
# @description      holds only itself (SPL-9542): its claim at the hub stops a
# @description      second start, and it counts as load that is coming on its
# @description      box. A request HANDED to the holder (4b)
# @description      blocks only the asks that need the holder too: the next
# @description      ask the placer can launch (placement + brief file) is placed
# @description      under the same room rules (SPL-2042). A handed request that
# @description      came back (1) waits behind every ask the placer can launch
# @description   3. ROOM - position 1 is taken only when the agent windows on
# @description      this box are below SPOOL_AGENT_CEILING (40), the fleet load
# @description      target does not say hold (do_spl_box_pick) and the gap
# @description      after the last launch ended: SPAWN_PLACE_GAP_FLOOR_MIN (3)
# @description      after it once the placed lane shows progress since the
# @description      launch (its heartbeat's progress_ts, else a metered token
# @description      burn bucket: this box's collector, or the hub's for a lane
# @description      on another box, SPL-3574), else SPAWN_PLACE_GAP_MIN (10)
# @description      after it (no signal = the ceiling). A cordon on the placed
# @description      lane's box written since the launch and shorter than the
# @description      floor (the owner's wait between spawns, SPL-8696) is the
# @description      floor (SPL-8828). No room: it stays
# @description      queued, one INFO line says why. THE GAP SKIP (SPL-9093;
# @description      owner HUM-10, polls 3f3c2b53 = B, msg d05420ec, and
# @description      bd638d0e = A, msg 942d1a7f): when the row the band takes
# @description      next is at priority 1 (ci counts as 1) or a review, land or
# @description      takeover row, neither the floor nor the ceiling holds it on
# @description      a box whose CPU idle, read again since the last start, is
# @description      SPAWN_PLACE_GAP_SKIP_IDLE_PCT (50) % or more; the other
# @description      room rules, the pick order and one placement per tick stay
# @description      (spl-spawn-place-gap-skip.func.sh). Every other row skips it
# @description      too, on a reading at least SPAWN_PLACE_GAP_OPEN_S (90) s
# @description      past the end of that start (SPL-9352, spec 157 section 4.8).
# @description      THE FILL (SPL-9542, spec 157 section 4.11): while a box is
# @description      under its load band, up to SPAWN_PLACE_FILL_STARTS_PER_TICK
# @description      (3) starts in one run from one read of the slow parts, with
# @description      no gap and no spawn-wait cordon, until the load that is coming reaches the
# @description      band (spl-spawn-place-fill.func.sh)
# @description   0b. WORK GROUPS (SPL-2370) - each group (do_spl_spawn_group_put)
# @description      with fewer than its width N of rows in flight (queued,
# @description      placing or running) gets its next waiting rows into this
# @description      queue, through the path every enqueue takes; from there
# @description      they are rows like any other (bands, bypass, one at a
# @description      time). A row whose lane landed or closed frees its slot
# @description   0. SUPPLY (SPL-1817) - at most once an hour per class: when the
# @description      live share of refactor or bug is under its band and no row of
# @description      that class is queued, the dispatch lease holder gets ONE
# @description      blocker asking for the next rows of that class. Supply
# @description      lead (spec 166 row B3): while do_spl_rhythm_phase says day
# @description      now and night SPAWN_SUPPLY_LEAD_MIN (120) from now, and
# @description      fewer than twice the night's refactor lanes (its band's
# @description      floor of the live lanes) are queued, the refactor blocker
# @description      names the night instead, once per night, so the day's
# @description      planner has rows ready at its start
# @description   2p. PRIO-01 FIRST, AND ALONE (SPL-8310; owner HUM-10 2026-12-17)
# @description      - while any row of the fleet at priority 1 is queued, held
# @description      or not, every row below it holds (queued, out of the line,
# @description      before every other hold; its .place.wait names the
# @description      priority 1 rows), except the After: prerequisite of a
# @description      priority 1 brief here (spl_spawn_place_p1_hold); the
# @description      priority 1 rows go first, after a ci row: a review seat,
# @description      takeover, rewrite or LAND row, then the rest, each oldest
# @description      first (SPL-9532)
# @description   3b. BANDS (SPL-1817) - a ci row (CI-red on trunk), wherever it
# @description      stands in the queue and at any priority, is taken first
# @description      when the placer can launch it; then a flagged head (urgent
# @description      bug, owner bypass feature) is taken as it is;
# @description      then a review seat queued on the owner's review-seat GO
# @description      (SPL-3349, any class: its hub row flagged bypass on the GO, read
# @description      on every placer box since SPL-8596, or in the local bypass log);
# @description      otherwise the queued row of the class furthest under its band
# @description      of the live lanes (do_spl_spawn_share) is taken, a class over
# @description      its band only when no other class waits; ties refactor > bug
# @description      > feature, then the queue's order. The bands are the rhythm
# @description      phase's (spec 166 row B2, do_spl_spawn_share): at night a
# @description      refactor or bug class whose last 24 h share reached its 24 h
# @description      top (capped) waits behind the feature rows, before the
# @description      classes over their band. A 24 h sample is taken when one is
# @description      due (SPAWN_SHARE_SAMPLE_MIN), queue or not. The rule's one
# @description      home: csi-spl-doc/doc/md/fleet-rules-index.md
# @description   4. TAKE - the ask is read again first: claimed since the tick
# @description      read the queue (a hand placement), closed or paused since
# @description      -> skipped, the next row goes (SPL-7908, SPL-9542); so is
# @description      one whose ack the hub refuses as ask_held (SPL-9867). Else
# @description      the row is acked by the orch holder (placing) and read
# @description      again: no longer its, or a box's spawn-reply "ok" names
# @description      its seat (then closed as placed, also at each tick's
# @description      start for a queued or placing row) -> not launched
# @description      (SPL-8624); then
# @description      a. with a placement <vendor>:<slug> and its brief file: the
# @description         existing launcher, `spawn-window.sh <vendor> auto
# @description         <SPAWN_PLACE_WORKDIR> <brief> <slug>`; the new id -> done
# @description         "placed: <ID>@<box>" and the sender is told; spawn-window's
# @description         HOLD (exit 10) or a failure -> back in line (a failure
# @description         also tells the holder). The id is any letter of
# @description         SPOOL_AGENT_ID_NEW_RX (o- codex included, SPL-5470); an
# @description         exit 0 with no id read is held, acked, never retried
# @description         (not even by 1. STALLED): one WARN with the output and
# @description         one blocker asks the holder to record it with
# @description         do_spl_spawn_placed. A HOLD's reason (e.g. "waiting:
# @description         claude weekly >= 90% on box-a, box-b", SPL-2035) is kept
# @description         in <asks dir>/.place.wait and do_spl_spawn_queue shows it.
# @description         Only a launch starts the SPAWN_PLACE_GAP_MIN slot
# @description         (.place.last); a hand-off (4b) or a hold burns none:
# @description         a HOLD puts .place.last back as it was (SPL-4265),
# @description         and the tick takes the next row the placer can
# @description         launch, the held one keeping its place, up to
# @description         SPAWN_PLACE_HOLD_TRIES rows a tick. A failure whose exit
# @description         code says nothing was started burns none either, and its
# @description         row goes to another box first (SPL-9542, spec 157 4.14,
# @description         spl-spawn-place-failed.func.sh); one whose result is not
# @description         known holds the gap. A box that never
# @description         answers a launch pinned to it (spawn-window exit 8 on
# @description         spawn-remote exit 5) holds the same way (SPL-5143):
# @description         the box is tried again once per
# @description         SPAWN_PLACE_DARK_RETRY_MIN, its rows leave the line
# @description         until then, and a row dark for
# @description         SPAWN_PLACE_DARK_ALARM_MIN tells the holder once.
# @description         spawn-window's REFUSED for a vendor CLI the box it
# @description         would start on lacks (exit 13; a pinned box, this box
# @description         on any path that starts here) holds like a HOLD,
# @description         "no box to start <vendor> on: <why>" in .place.wait,
# @description         no blocker (SPL-5397, a-494 on 2026-11-10)
# @description      HAND-PINNED SLUG (SPL-2088), the dispatcher's convention:
# @description         hand-<box>-<slug> or <box>hand-<slug> pins the lane to
# @description         <box>, a known box id matched whole, longest first, so
# @description         a dashed id pins (SPL-7944; the boxes of lease.conf's
# @description         LEASE_PRIORITY* / LEASE_INTERMITTENT, this box,
# @description         SPAWN_PLACE_BOXES; do_spl_spawn_enqueue refuses a pin
# @description         that names none, also after the hub's BOX lines). Its brief is
# @description         <slug>.md (the full slug's file wins when it exists), the
# @description         launch is `SPAWN_BOX=<box> spawn-window.sh ... <slug>`;
# @description         <box> at or past its overflow mark (do_spl_box_pick's BOX
# @description         line: load% >= high * BOX_PICK_OVERFLOW / 100), HW THROTTLE
# @description         (seats too, no fall-over; SPL-9529), DEGRADED, RECOVERING
# @description         or AT CAP -> HOLD: it stays queued, the reason in
# @description         .place.wait, nothing acked; out of the tick's line
# @description         before the head and the band pick, so it blocks no
# @description         other row (SPL-4009). A logged review seat is judged
# @description         at the seats' own mark (SPL-6521); past it, it FALLS
# @description         OVER to the fleet pick at that mark among the boxes
# @description         with its vendor's CLI and launches there (SPAWN_BOX,
# @description         the brief carried by spawn-remote.sh), else it holds
# @description         (SPL-6617). The box a seat is judged on is the box it
# @description         launches on, under the overflow hold too
# @description         (spl_spawn_place_seat_past)
# @description      UI RULE (owner HUM-10, t1 b61851fb): a mistral placement whose
# @description         brief names csi-spl-wui/ launches claude instead while
# @description         cnf env.box.agent_split.mistral_ui_allowed is not true
# @description         (spl_lane_mix_mistral_ui_off, do_spl_vendor_ui_retest);
# @description         agy when the brief's "Kind:" is specs_and_docs or i18n
# @description         (a review stays cross-vendor to a claude author, SPL-2942).
# @description         A review seat (slug ending -reviewer, or Kind: review)
# @description         or a panel seat (slug ending -panel-seat, or
# @description         -panel-seat-<vendor>[-<suffix>] or -panel-seat-<digits>,
# @description         read-only, SPL-6028, SPL-6071, SPL-6093) stays mistral
# @description         (SPL-3954, owner msg 594d77e1:
# @description         mistral may review UI work read-only); on a mistral
# @description         author it is refused, handed back to the holder (SPL-3776).
# @description         REVIEW RULE (owner HUM-10, t1 91992830, 2026-11-24): while
# @description         cnf env.box.agent_split.mistral_review_allowed is not true
# @description         no review or panel seat stays mistral: it launches as the
# @description         first vendor of the review precedence that is in
# @description         (spl_lane_mix_review_target, spl_spawn_place_review_heir)
# @description      REVIEW PRECEDENCE (SPL-8301; owner HUM-10, t1 45c362c9,
# @description         2026-12-17, msgs 27448ba2 and 257dda42): a review or panel
# @description         seat whose vendor is out goes to the first vendor of
# @description         agy -> grok -> claude that is in, nobody is asked; the
# @description         author's vendor is skipped, except claude, the last step,
# @description         and agy on a secret-class brief.
# @description         Out before the launch (spl_spawn_place_review_vendor): agy
# @description         out where the seat would launch, a fresh S2 kind=limit
# @description         verdict on a live lane of the vendor, the pinned box at
# @description         its weekly mark, the Fleet load page's off or pause;
# @description         after it (spl_spawn_place_review_next): the launcher's HOLD
# @description         "waiting: <vendor> weekly" or REFUSED exit 13 (no CLI).
# @description         Every step out: the seat holds as before
# @description      AGY OUT (SPL-3018): while agy is out on every box (this
# @description         box: agy's banner in the watchdog's pane capture, or an
# @description         S2 kind=limit verdict on an a- lane), a row swapped to agy
# @description         HOLDS when it is a review (brief Kind: review, or
# @description         "review" in its file name or first heading): queued, out
# @description         of the line, the reset in .place.wait; any other such
# @description         row launches claude. A row placed directly as agy:<slug>
# @description         HOLDS too, review or not (SPL-3024): agy was picked on
# @description         purpose, claude would change the vendor. Each box's agy
# @description         is judged alone (SPL-5078): quota (another box's only
# @description         while its lane is live there), or the program or its
# @description         login missing there (spool_vendor_clis). A row holds
# @description         only while every box is out, the line naming each box
# @description      AGY TARGET BOX (SPL-4020, SPL-5078): while any box's agy is
# @description         out (live lane or not), an agy row is judged against the
# @description         box it launches on (a pinned slug's box, else
# @description         do_spl_box_pick's pick with BOX_PICK_KIND=agy): that box
# @description         out -> a box that is in and not full (this box first),
# @description         else HOLD (queued, out of the line, the reason in
# @description         .place.wait); the box judged is the launch's SPAWN_BOX
# @description      BRIEF ON ANOTHER BOX (SPL-3470): a placed row whose brief
# @description         file is not here and whose hub row was last written on
# @description         another box (writer_box: the dispatcher queued it there,
# @description         and briefs are written on the dispatcher's box) HOLDS:
# @description         queued, out of the line, never handed to the holder;
# @description         .place.wait names that box. It is placed by the placer
# @description         on that box once the orch role is there, or here once
# @description         the file is copied here. A row queued from this box
# @description         with no brief here is handed off as below
# @description      CODING RULE (owner HUM-10, t1 b61851fb, msg 91bf8278): a
# @description         mistral placement whose brief's "Kind:" is not
# @description         specs_and_docs or i18n (none counts as coding) launches
# @description         claude instead while cnf
# @description         env.box.agent_split.mistral_coding_allowed is not true
# @description         (spl_lane_mix_mistral_code_off); do_spl_spawn_enqueue
# @description         refuses such a placement up front
# @description      REVIEW SEAT (SPL-3776): a slug ending in -reviewer (or a
# @description         brief Kind: review) writes no code: the coding rule
# @description         never swaps it; a swap onto its author's vendor (an
# @description         Author: line, else every lane id the brief names) is
# @description         refused: handed to the holder, nothing launched
# @description      b. otherwise (no placement, no brief file here, or a brief
# @description         whose epic is done, diss or archived on the hub, SPL-2508:
# @description         the brief needs judgement) the holder gets ONE blocker
# @description         "place ask X now" with the summary and the close command
# @description         (do_spl_spawn_placed); 1 brings it back if it is not placed
# @description      ARCHIVED DISCUSSION (SPL-4955, owner HUM-10 msg 51465f86): a row
# @description         whose discussion or dispatch-<topic8> topic is archived
# @description         on the hub is not placed: declined with the reason, its
# @description         sender and the holder told, the next row taken in the same
# @description         tick. do_spl_archived_followup lists it in a new
# @description         discussion (declined rows only since SPL-5284; the
# @description         issues follow their discussion in the hub). A failed
# @description         read places as before, one WARN.
# @description         A launch writes `Ask-Topic: <topic>` into the brief, the
# @description         lane's binding for do_spl_archived_seats_free
# @description      PAUSED DISCUSSION (spec 179 5.2 row 5, row B4): a queued row
# @description         whose topic (spl_spawn_place_row_topics: its discussion,
# @description         its topic, its brief's Ask-Topic:, Discussion: and
# @description         Topic: lines) is paused on the hub HOLDS, never declined:
# @description         it stays queued at its place, out of the tick's line, so
# @description         the rows behind it are placed; its .place.wait line reads
# @description         "topic <t8> paused by <by> since <at>"
# @description         (spl_spawn_place_paused_hold: one hub read per tick for
# @description         the topics of all queued rows, `spool lane --paused
# @description         --topics`, SPL-7100; one per topic from an older hub or
# @description         binary; again per topic right before a launch). The resume lifts
# @description         the hold on the next tick, and the held rows are placed
# @description         in their queue order. A failed or too-old read places as
# @description         before, one WARN. Work groups feed no waiting row of a
# @description         paused topic (spl_spawn_group_feed).
# @description      WORK WINDOWS (spec 166 rows B9 and B10, SPL-7147; owner
# @description         HUM-10 t1 e4b7878a and b15f4059): every queued row
# @description         whose class do_spl_work_windows says is held now
# @description         (cnf env.rhythm.work_windows, default refactor and perf
# @description         Mon-Fri 08:00 to 20:00 Europe/Berlin, bug never) HOLDS
# @description         in place, never declined: the rows behind it are
# @description         placed; its .place.wait line names the window and its
# @description         open edge, one "hold reason=..." line a tick per class
# @description         (spl_spawn_place_work_window_hold). The running lanes
# @description         of a held class are closed and restored on their own
# @description         box (do_spl_work_window_lanes). The hourly refactor
# @description         supply blocker is silent while refactor is held.
# @description      BLOCKERS (SPL-7709; owner HUM-10, csitea 50e26cfe, msgs
# @description         6ab8dfbf "The rule should be for non-blockers only" and
# @description         ae03e77c "it gets prioritized"): a row whose brief says
# @description         `Blocker: <why>` (spl_ww_blocker, marked _k) is never
# @description         held by a work window ("OPEN blocker") and is picked
# @description         ahead of the bands (3b, before the review seats; one
# @description         bypass log line, WHY blocker).
# @description      LANDERS SKIP THE BAND (SPL-8653; owner HUM-10, t1 26fb2390,
# @description         msg d08fb858, poll bdb504af = Y): a LAND row (slug ending
# @description         -land or -land-r<N>, or a brief whose first heading starts
# @description         "Lane brief: LAND" or "LAND SPL-"; any class) moves code
# @description         that already passed R7 + GO, so the band pick takes the
# @description         first one in line right after the review seats (3b,
# @description         spl_spawn_place_lander; one bypass log line, WHY land),
# @description         ahead of the resume pick, the tiers and the bands. The
# @description         PRIO-01 hold and the priority barrier stay above it, the
# @description         room hold (windows, gap, load, cordon) before it; it still
# @description         counts in no class's share (SPL-9837).
# @description      CATEGORY (spec 143 4.4, SPL-2790): before a launch (4a) the
# @description         brief's "Kind:" and "Category: <path>" are recorded on
# @description         the request (fleet_asks work_kind, category_path) for
# @description         the token rollup by category; a brief without them
# @description         places as before, a refused path is one WARN line
# @description   2a. REVIEW SEATS (SPL-4966, spec 146) - a logged review seat
# @description      (spl_spawn_place_seats: a -reviewer slug, or a panel seat since
# @description      SPL-6834) whose brief's first heading says review (a panel
# @description      seat's may say panel)
# @description      (spl_spawn_place_seat_pass) finishes work already written, so its
# @description      launch carries BOX_PICK_REVIEW_SEAT=1: do_spl_box_pick then
# @description      holds it at cnf env.box.quota.review_seat_max_pct (95, at most
# @description      99), not at weekly_max_pct. At that mark, at 100%, and on every
# @description      other hold (window ceiling, load, disk, cordon, pin, agy out) it
# @description      stays queued like any lane; held for its hold class's time
# @description      (cnf env.box.seat_alarm, spec 157 4.2a, SPL-9930, SPL-10058), the
# @description      dispatch lease holder gets ONE blocker naming
# @description      the seat and the hold, #alerts one post with neither, only
# @description      the hold's class from a fixed list (spl_spawn_place_hold_class,
# @description      SPL-5686: "CPU overflow", "weekly quota", ...) and what the
# @description      seat is: the issue key and heading of its brief, its vendor,
# @description      its author lane (spl_spawn_place_seat_what, SPL-6219); both
# @description      channels carry that
# @description      (spl_spawn_place_seat_alarm)
# @description   2a. REVIEW SEAT PAST THE CPU OVERFLOW HOLD (SPL-5686) - when the
# @description      load pick holds every row because no box is below its overflow
# @description      mark, the first logged review seat in line that passes the
# @description      heading check is re-picked with BOX_PICK_OVERFLOW at the review
# @description      seats' own mark, cnf env.box.fleet_load.review_seat_overflow_pct
# @description      (unset since SPL-9529: the ordinary mark, so no overflow pass). A box
# @description      below that mark -> the seat is taken this tick, its launch
# @description      carries the same BOX_PICK_OVERFLOW; every other row holds.
# @description      The window ceiling, the gap and every other hold stay. Why:
# @description      the authors' lanes wait on the review, so a held seat keeps
# @description      the load up (19 review-seat alarms in 42 h, panel task 5.5)
# @description   2g. AFTER (spec 157 4.2, SPL-5874) - a queued row whose brief
# @description      carries `After: <issue key | row slug>` (do_spl_spawn_enqueue's
# @description      SPAWN_AFTER) HOLDS until that prerequisite has landed on
# @description      origin/master (fetched once a tick while such a row waits),
# @description      then its `After-Delay:` minutes: queued, out of the line,
# @description      never acked or closed, the reason in .place.wait. Then it is
# @description      placed like any row, once (spl-spawn-after.func.sh).
# @description      A held row never waits unseen (SPL-5897): a prerequisite
# @description      that will never land (diss, unknown, a bad hand-copied
# @description      After: line) or a hold SPAWN_AFTER_ALARM_MIN old gives the
# @description      dispatch lease holder ONE note per ask (spl_spawn_after_alarm);
# @description      such a row is no review-seat alarm and no supply of its class
# @description   9. HOLDS (spec 153 3.22.8, row Q3) - after the tick, the whole map
# @description      of .place.wait (ask id -> why it was passed over) goes to
# @description      the hub as ONE `spool ask holds`, only when it differs from
# @description      the map last sent (<asks dir>/.place.holds), so a quiet tick
# @description      sends nothing; the Queue tab's "Waits on" reads it. A hub or
# @description      spool binary that refuses the op: one WARN per map, the
# @description      placing goes on as before
# @description Installed by do_spl_spawn_place_install_cron (every minute).
# @param SPAWN_PLACE_SEAT_OVERFLOW (optional) - the review seats' overflow mark, % of a box's high, overrides cnf env.box.fleet_load.review_seat_overflow_pct; must be above BOX_PICK_OVERFLOW (200); unset in both = that mark
# @param SPAWN_PLACE_SEAT_ALARM_GAP_MIN (optional) - minutes between two such alarms at least; a seat due meanwhile goes in the next one, default 30
# @param SPAWN_PLACE_SEAT_HELD_GAP_MIN (optional) - minutes with no tick after which a review seat's hold is counted from now again (SPL-10058), default 30
# @param SPAWN_PLACE_LOCK_MIN (optional) - minutes a placing request may stay unclosed before it goes back in line, default 30
# @param SPAWN_PLACE_CLAIM_MIN (optional) - minutes an acked row whose lane the fleet lane map does not show holds the line before it goes back in line (SPL-9543), default 10
# @param SPAWN_PLACE_MAP_CMD (optional) - replaces `lane-map.sh --json` for the acked-row read (tests)
# @param SPAWN_PLACE_GAP_MIN (optional) - minutes between two placements at most (the ceiling), default 10
# @param SPAWN_PREEMPT (optional) - dry (default, until the owner turns it live; the resume, row B16c, re-queues a paused lane): only names the victim; live: a priority 1 head on a window-ceiling or load hold pauses one priority 5, 4, 3, then 2 lane, only while the box pick names no box with room (spec 150 3.4.1, row B16b, SPL-9747); off: neither
# @param SPAWN_PREEMPT_COOLDOWN_MIN (optional) - minutes a resumed lane (<spool>/<id>/lifetime/resumed, written by the resume, row B16c) cannot be paused again, default 5; one priority 1 ask pauses at most one lane, ever
# @param SPAWN_PLACE_HOLD_TRIES (optional) - rows one tick tries while the launcher answers HOLD (SPL-4265), default 5
# @param SPAWN_PLACE_OWN_RUN_MIN (optional) - minutes the orch holder, its box over its high mark, leaves an author row to a box under its band whose own run is on (SPL-10080), default 30; 0 = off
# @param SPAWN_PLACE_SLOW_S (optional) - seconds one run may take before a WARN line names its slowest steps (SPL-9730), default 60
# @param SPAWN_PLACE_LEARN_MIN (optional) - minutes between two measurements of the load5 one start adds, per box, never over load_per_start (SPL-9730), default 360; 0 = off
# @param SPAWN_PLACE_FAIL_RETRY_MIN (optional) - minutes a row stays off the box its start failed on (SPL-9542), default 10
# @param SPAWN_PLACE_DARK_RETRY_MIN (optional) - minutes before a box that gave no reply is tried again (SPL-5143), default 30
# @param SPAWN_PLACE_DARK_ALARM_MIN (optional) - minutes a row waits on a silent box before its one blocker to the holder (SPL-5143), default 120
# @param SPAWN_PLACE_HOME (optional) - 0: a box that does not hold the orch role places nothing (before SPL-7310); default 1, it places the rows queued from it whose brief is only there (the home placer)
# @param SPAWN_PLACE_HOME_MIN (optional) - minutes a row queued from this box waits in line before this box, not holding the orch role, places it (the holder's first), default 10
# @param SPAWN_PLACE_P1_RECHECK_MIN (optional) - minutes after which a home placer with no priority-1 hold of its own reads the hub again for a stale "held: waiting on" reason of its rows (SPL-8402), default 15
# @param SPAWN_PLACE_GAP_FLOOR_MIN (optional) - minutes between two placements at least, when the placed lane shows progress, default 3; a shorter cordon on the placed lane's box written since the launch takes its place (SPL-8828)
# @param SPAWN_PLACE_GAP_SKIP_IDLE_PCT (optional) - the CPU idle % of the picked box from which a row skips the gap (SPL-9093, SPL-9352), overrides cnf env.box.fleet_load.gap_skip_idle_pct, default 50; 0 = no skip
# @param SPAWN_PLACE_GAP_READ_S (optional) - seconds this box's idle is measured over at least before a gap skip, default 20
# @param SPAWN_PLACE_GAP_OPEN_S (optional) - seconds past the end of the last launch the idle reading must reach before a row that is not priority 1, review, land or takeover skips the gap (SPL-9352), default 90
# @param SPAWN_PLACE_FILL_STARTS_PER_TICK (optional) - lanes one run may start while a box is under its load band (SPL-9542), overrides cnf env.box.fleet_load.fill.starts_per_tick, default 3; 0 = no fill
# @param SPAWN_PLACE_FILL_LOAD_PER_START SPAWN_PLACE_FILL_COMING_MIN (optional) - the load5 one start adds and the minutes it counts as coming, override the same cnf map, default 2 and 10
# @param SPAWN_PLACE_FILL_ALARM_MIN SPAWN_PLACE_FILL_ALARM_GAP_MIN (optional) - minutes a box stands under its band with a startable row waiting before the dispatch holder is told, and between two such lines, override the same cnf map, default 10 and 60
# @param TOKEN_BURN_STATE_DIR (optional) - the token burn collector's state dir, whose buckets.tsv shows a lane's progress on this box, default <SPL_VAR_APP_DIR>/token-burn (spl_token_burn_state_dir)
# @param SPAWN_PLACE_ARCHIVED_CMD (optional, tests) - gets a topic id, prints the hub's `lane --archived --topic` answer
# @param SPAWN_PLACE_PAUSED_CMD (optional, tests) - gets a topic id, prints the hub's `lane --paused --topic` answer (spec 179)
# @param SPAWN_PLACE_BURN_CMD (optional, tests) - prints the hub's fleet-tokens answer ({by_agent: [...]}) instead of GET /v1/operator/fleet-tokens
# @param SPOOL_AGENT_CEILING (optional) - the agent window ceiling, default 40
# @param SPAWN_PLACE_BRIEF_DIR (optional) - where <slug>.md (or c001-<slug>.md) is, default <spool root>/dispatch/briefs
# @param SPAWN_PLACE_BOXES (optional) - more box ids a hand pin may name, comma or space separated, beside this box and lease.conf's LEASE_PRIORITY* / LEASE_INTERMITTENT (SPL-7944)
# @param SPAWN_PLACE_CNF (optional) - the cnf whose mistral_ui_allowed and mistral_coding_allowed the UI and coding rules read, default <APP_PATH>/csi-spl-cnf/csi-spl/all.env.yaml
# @param SPAWN_BOX_OFF_CMD (optional, tests) - runs in place of the detached do_spl_box_off_notice (SPL-10170)
# @param SPAWN_PLACE_REASONS_LOG SPAWN_PLACE_REASONS_MAX_KB (optional) - with env.box.intake reasons on for this box (SPL-10179): the log of its rounds, default <spool root>/dispatch/intake-rounds.tsv, and the KB at which it becomes <log>.1, default 10240
# @param SPAWN_PLACE_WORKDIR (optional) - the launcher's WORKDIR, default the checkout this action runs from
# @param SPOOL_TMUX_SOCKET (optional) - the box's tmux server, whose agent windows are counted, else box.env's, else /tmp/tmux-<uid of the box user>/default
# @param SPAWN_PLACE_WINDOWS_CMD SPAWN_PLACE_PICK_CMD SPAWN_PLACE_LAUNCH_CMD (optional, tests) - print the window count / the box pick / run the launch
# @param SPAWN_SHARE_SUPPLY_MIN (optional) - minutes between two supply blockers of one class, default 60
# @param SPAWN_SHARE_HELD_REPEAT_MIN (optional) - minutes between two supply blockers of bug naming the same held rows (After:), default 360
# @param SPAWN_SHARE_REFACTOR_NOTE_MIN (optional) - minutes between two notes that no refactor row waits (SPL-9837), default 1440
# @param SPAWN_SUPPLY_LEAD_MIN (optional) - minutes before the night the supply lead asks for its refactor rows, default 120; 0 = no lead
# @param SPAWN_SUPPLY_ENQUEUE_MAX (optional) - refactor rows the supply check queues itself from todo refactor issues when the refactor 24 h share is under its floor (SPL-8808), 0..10, default 2; 0 = off (the note only)
# @param SPAWN_SUPPLY_KIND (optional) - the do_spl_lane_mix kind of those rows, default complex_coding
# @param SPAWN_SUPPLY_ISSUES_CMD (optional, tests) - prints the todo refactor issue list JSON instead of reading the hub
# @param SPAWN_SHARE_DISPATCH (optional) - the dispatch lease holder <ID>@<box>; default the lease file <spool root>/dispatch/lease
# @param SPAWN_SHARE_LANES_CMD (optional, tests) - as do_spl_spawn_share
# @param SPAWN_PLACE_LOAD_CMD (optional, tests) - prints the lane map's JSON ({load: [...]}) the per-box agy state reads the live boxes and their CLIs from, instead of do_spl_lane_map
# @param ASKS_FLEET ASKS_ENV ASKS_TENANT ASKS_DESK_BOX ASKS_HUB_CMD ASKS_HOLDER (optional) - as do_spl_asks_tick
# @param SPAWN_GROUP_DIR SPAWN_GROUP_POLL_MIN SPAWN_GROUP_GRACE_MIN (optional) - as do_spl_spawn_group_put
# @param SPAWN_AFTER_GIT_DIR (optional) - the clone whose origin/master a dependent row's prerequisite is read on (spec 157 4.2), default the checkout this action runs from
# @param SPAWN_AFTER_FETCH (optional) - 0: no git fetch before the dependent rows are judged (the last fetched trunk counts), default 1
# @param SPAWN_AFTER_ALARM_MIN (optional) - minutes in line after which a row still held by its After: line alarms once, overrides cnf env.box.spawn_after.alarm_min, default 1440; 0 = never
# @param SPAWN_AFTER_CHECK_MIN (optional) - minutes between two hub reads of the held rows' prerequisites (diss or unknown -> one alarm), default 15
# @example ./run -a do_spl_spawn_place
# @example SPAWN_PLACE_GAP_MIN=0 ./run -a do_spl_spawn_place
#------------------------------------------------------------------------------

declare -F spl_spawn_group_feed >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-spawn-group-put.func.sh"
declare -F spl_spawn_place_after_hold >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-spawn-after.func.sh"
declare -F spl_spawn_place_work_window_hold >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-work-windows.func.sh"
declare -F spl_spawn_brief_missing_warn >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-spawn-brief-missing.func.sh"
declare -F spl_spawn_place_gap_skip >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-spawn-place-gap-skip.func.sh"
declare -F spl_spawn_place_fill >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-spawn-place-fill.func.sh"
declare -F spl_spawn_place_floor_pick >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-spawn-place-floor.func.sh"
declare -F spl_spawn_place_flight_left >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-spawn-place-flight.func.sh"
declare -F spl_spawn_place_clock >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-spawn-place-round.func.sh"
declare -F spl_spawn_place_reason >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-spawn-place-reasons.func.sh"
declare -F spl_spawn_place_ws_hold >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-spawn-place-ws.func.sh"
declare -F spl_spawn_place_failed_hold >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-spawn-place-failed.func.sh"
declare -F spl_spawn_place_acked_free >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-spawn-place-acked.func.sh"
declare -F spl_spawn_place_land_pass >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-spawn-place-land-pass.func.sh"
declare -F spl_spawn_place_land_fits >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-spawn-place-land-places.func.sh"

do_spl_spawn_place() {
  local rc=0
  spl_asks_init || return 1
  [[ "$LANE_MODE" == hub ]] || { do_log "INFO no fleet hub here: no spawn queue to place"; return 0; }
  ! declare -F spl_spawn_after_run_copy >/dev/null || spl_spawn_after_run_copy  # SPL-10312
  spl_spawn_place_reasons_start
  spl_spawn_place_run || rc=$?
  spl_spawn_place_reasons_write
  spl_spawn_place_box_off_start
  return "$rc"
}

# One run, as the orch holder's box, the home placer or the box's own run.
spl_spawn_place_run() {
  local holder own
  SPAWN_PLACE_SHARE="" SPAWN_PLACE_ANY_ROW=""
  own=" $(spl_spawn_place_own_runs) "
  # shellcheck disable=SC2034 # SPL-9990: read by the holds and the picks
  SPAWN_PLACE_ORDER_HERE=""; [[ " $(spl_spawn_place_own_runs order_here) " != *" $ASKS_BOX "* ]] || SPAWN_PLACE_ORDER_HERE=1
  holder="$(spl_asks_holder)"
  local -x BOX_PICK_OWN_RUNS=""  # SPL-9989: the holder's picks, the launcher's too, leave these boxes out
  if [[ "${holder##*@}" == "$ASKS_BOX" ]]; then BOX_PICK_OWN_RUNS="$(xargs <<<"${own/" $ASKS_BOX "/ }")"
  elif [[ "$own" == *" $ASKS_BOX "* ]]; then SPAWN_PLACE_ANY_ROW=1; fi
  [[ -n "$holder$SPAWN_PLACE_ANY_ROW" ]] || { SPAWN_PLACE_ENDED="nobody holds the orch role"; do_log "INFO nobody holds the orch role right now: nothing placed"; return 0; }
  if [[ "${holder##*@}" != "$ASKS_BOX" ]]; then
    local me; me="$(spl_spawn_place_home_by)" ||
      { SPAWN_PLACE_ENDED="only the orch holder's box ${holder##*@} places"; do_log "INFO the orch role is held on ${holder##*@} ($holder): its machine places"; return 0; }
    exec 6>>"$(spool_asks_dir)/.place.lock"
    flock -n 6 || { do_log "INFO another placer tick is running: skipped"; return 0; }
    if [[ -n "$SPAWN_PLACE_ANY_ROW" ]]; then do_log "INFO own run (SPL-9989): $me takes any queued row it may run here; the orch role: ${holder:-held by nobody}"
    else do_log "INFO the orch role is held on ${holder##*@} ($holder): its machine places; here $me places only the rows queued here whose brief is here"; fi
    spl_spawn_place_fill_ticks "$me" home
    spl_spawn_place_home_p1_send "$me"
    return 0
  fi
  exec 6>>"$(spool_asks_dir)/.place.lock"
  flock -n 6 || { do_log "INFO another placer tick is running: skipped"; return 0; }
  spl_spawn_place_fill_ticks "$holder"
  spl_spawn_place_holds_send "$holder"
  return 0
}

# HOME PLACER (SPL-7310). The holder's box holds a row queued on another box
# whose brief is not on it (spl_spawn_place_away_hold, "it is placed from
# <box>"), and before, that box never placed it: its placer returned at once
# for not holding the role. 9 rows waited 10-18 h on 2026-12-04. Now a box
# that does not hold the orch role runs the same tick, under its own lock,
# room, load and vendor checks, on its own rows only (spl_spawn_place_home_rows),
# as its own orchestrator <ID>@<this box>. It acks before it launches, and the
# hub refuses an ack of a row another holder acked (ask_held): a row whose
# brief is on both boxes is placed once, by whichever acks first; the holder
# gets the first SPAWN_PLACE_HOME_MIN of it. Its holder-only steps (work
# groups, stalled rows, supply, alarms, the holds map) stay the holder's, and
# the 24 h sample too, but an own run (SPAWN_PLACE_ANY_ROW) takes its own.
# SPAWN_PLACE_HOME=0 turns it off.
# Prints <ID>@<this box>; 1 when it is off or this box names no orchestrator.
spl_spawn_place_home_by() {
  local me="${LEASE_ORCH:-${SPOOL_ORCHESTRATOR_ID:-}}"
  [[ "${SPAWN_PLACE_HOME:-1}" != 0 && -n "$me" ]] || return 1
  me="${me%@*}@$ASKS_BOX"
  [[ "$me" =~ ^${SPOOL_PARTICIPANT_RX}@[a-z0-9][a-z0-9-]{0,31}$ ]] || return 1
  printf '%s' "$me"
}

# OWN RUN (SPL-9989, spec 157 4.19.10 J2). The boxes, space separated, whose own
# placer run takes any row it may run, whoever queued it and wherever: cnf
# env.box.intake.per_box.<box>.any_row, or any_row=true in the private overlay's
# box_pick item, which wins (spl_box_limits). None by default. On such a box the
# home placer runs with SPAWN_PLACE_ANY_ROW=1, also while nobody holds the orch
# role; the holder's picks leave the box out (BOX_PICK_OWN_RUNS) and a row
# pinned to it waits for its own run (spl_spawn_place_home_hold). The hub's
# claim gives a row to one box. Settings that do not read: none, as before.
# KEY names another switch of the same place: order_here (SPL-9990, J3).
spl_spawn_place_own_runs() {  # [KEY]
  local cnf="${SPAWN_PLACE_CNF:-$APP_PATH/csi-spl-cnf/csi-spl/all.env.yaml}" pub lim
  [[ -r "$cnf" ]] || return 0
  declare -F spl_box_limits >/dev/null || source "$PROJ_PATH/lib/bash/funcs/spl-box-limits.func.sh"
  pub="$(yq -o=json -I=0 '.env.box.intake.per_box // {}' "$cnf" 2>/dev/null)" && lim="$(SPL_PRIVATE_WARN=0 spl_box_limits "$cnf" 2>/dev/null)" &&
    jq -nr --argjson p "$pub" --argjson l "$lim" --arg k "${1:-any_row}" '$p * $l | [to_entries[] | select(.value[$k] == true) | .key] | join(" ")' 2>/dev/null ||
    do_log "WARN env.box.intake or the per-box limits do not read: ${1:-any_row} is off on every box (SPL-9989)" >&2
}

# The home placer's rows of ROWS (spl_spawn_q_rows): a queued row with a
# placement, queued from this box (writer_box) at least SPAWN_PLACE_HOME_MIN
# (10) ago, whose brief is here; a row this placer BY acked. With
# SPAWN_PLACE_ANY_ROW: queued from any box, at once.
spl_spawn_place_home_rows() {  # BY ROWS
  local id slug no mine=()
  while IFS=$'\t' read -r id slug no; do
    [[ -n "$no" ]] || { spl_spawn_place_brief_r "$slug"; [[ -n "$REPLY" ]] || no="its brief is not on this box"; }
    if [[ -n "$no" ]]; then spl_spawn_place_reason "$id" "$no"; else mine+=("$id"); fi
  done < <(jq -r --arg box "$ASKS_BOX" --arg any "${SPAWN_PLACE_ANY_ROW:-}" --argjson min "$(( ${SPAWN_PLACE_HOME_MIN:-10} * 60 ))" '.[]
    | select(.state == "queued") | "\(.ask_id)\t\(.placement // "" | sub("^[^:]*:"; "") | if . == "" then "-" else . end)\t" +
      if (.placement // "") == "" then "it has no placement: the orch holder places it by hand" elif $any != "" then ""
      elif (.writer_box // "") != $box then "queued on \(.writer_box // "another box"): only the orch holder takes it, the own run of this box is off"
      elif (.wait_s // 0) < $min then "queued here under \($min / 60) min ago: the orch holder goes first" else "" end' <<<"$2")
  jq -c --arg by "$1" --argjson m "$(spl_spawn_place_json_ids "${mine[@]}")" \
    '[.[] | select((.state == "acked" and (.acked_by // "") == $by) or (.ask_id as $i | $m | index($i) != null))]' <<<"$2"
}

# ONLY ON ITS OWN BOX (SPL-8809). A box starts a lane for the orch lease
# holder only (spawn-remote.sh serve), so a home placer's launch on another
# box is always refused (spawn-window exit 8): before, an agy row whose box
# pick named another box, a review seat's fall-over or a pin to another box
# was sent there and refused every 10 min (ask e6e8a601, 2026-12-20). So a
# home tick sets SPAWN_PLACE_ONLY_BOX to this box: a row with no pin is judged
# and launched as one pinned here (spl_spawn_place_pin_r), nothing falls over
# (spl_spawn_place_pin_fallover), and a row pinned to another box HOLDS here,
# queued, for the holder. "" in the holder's tick: only a row pinned to a box
# whose own run is on (BOX_PICK_OWN_RUNS, SPL-9989) holds, for that box.
# Prints ROWS minus the held ones.
spl_spawn_place_home_hold() {  # MARKED ROWS
  local id slug held=() only="${SPAWN_PLACE_ONLY_BOX:-}"
  if [[ -n "$only${BOX_PICK_OWN_RUNS:-}" ]]; then
    while IFS=$'\t' read -r id slug; do
      spl_spawn_place_pin_r "$slug"
      if [[ -z "$only" ]]; then
        [[ -n "$REPLY" && " $BOX_PICK_OWN_RUNS " == *" $REPLY "* ]] || continue
        spl_spawn_place_wait "$id" "own run: it is pinned to $REPLY, which starts its rows itself (SPL-9989)"
      else
        [[ "$REPLY" != "$only" ]] || continue
        spl_spawn_place_wait "$id" "home placer: it is pinned to $REPLY, and $only does not hold the orch role: ${SPAWN_PLACE_ANY_ROW:+its own run or }the holder places it"
      fi
      held+=("$id")
    done < <(jq -r '.[] | select(.state == "queued" and ._l) | "\(.ask_id)\t\(.placement | sub("^[^:]*:"; ""))"' <<<"$1")
    (( ${#held[@]} == 0 )) ||
      do_log "INFO hold: ${#held[@]} row(s) pinned to another box ($(printf '%s\n' "${held[@]}" | cut -c1-8 | paste -sd' ')) stay queued$([[ -n "$only" ]] && echo " for the orch holder: a home placer starts lanes only on $only (SPL-8809)" || echo ": their boxes' own runs start them (SPL-9989)")" >&2
  fi
  spl_spawn_place_wait_keep held "$(printf '%s\n' "${held[@]}")" "^(home placer|own run): "
  jq -c --argjson h "$(spl_spawn_place_json_ids "${held[@]}")" '[.[] | select(.ask_id as $i | $h | index($i) | not)]' <<<"$1"
}

# 1-8. One tick under the lock, as the holder HOLDER, or as the home placer
# (HOME, spl_spawn_place_home_by) on its own rows (spl_spawn_place_home_rows)
# with no holder-only step. ALL is every row of the fleet, for the PRIO-01
# gate (spl_spawn_place_p1_hold): a priority-1 row on any box holds this
# box's lower rows too.
spl_spawn_place_tick() {  # HOLDER [home]
  local holder="$1" home="${2:-}" all rows marked
  # shellcheck disable=SC2034 # read by spl_spawn_place_fill_next
  SPAWN_PLACE_ONLY_BOX="${home:+$ASKS_BOX}" SPAWN_PLACE_FILL_KEPT=""  # SPL-8809, SPL-9542
  spl_spawn_place_clock "the queue read"
  SPAWN_PLACE_ENDED="the hub did not answer"  # until the rows are read (SPL-10179)
  spl_ww_state
  [[ -n "$home" ]] || spl_spawn_group_feed "$holder"
  all="$(spl_spawn_q_rows)" || { do_log "WARN the hub did not answer: nothing placed this tick"; return 0; }
  spl_spawn_place_clock "the briefs, replies and claims"
  declare -F spl_spawn_brief_fetch >/dev/null || source "${BASH_SOURCE[0]%/*}/spl-spawn-brief-fetch.func.sh"; spl_spawn_brief_fetch "$all"  # SPL-8520
  [[ -n "$home" ]] || spl_spawn_brief_missing_warn "$all"  # SPL-8503: what the fetch could not bring
  if spl_spawn_place_replied_close "$holder" "$all"; then
    all="$(spl_spawn_q_rows)" || return 0
  fi
  if spl_spawn_place_acked_free "$holder" "$all"; then  # SPL-9543: a row whose lane runs, a claim nobody finished
    all="$(spl_spawn_q_rows)" || return 0
  fi
  if [[ -z "$home" ]] && spl_spawn_place_stalled "$holder" "$all"; then
    all="$(spl_spawn_q_rows)" || return 0
  fi
  # shellcheck disable=SC2034 # SPL-10179: read by spl_spawn_place_reasons_write
  rows="$all" SPAWN_PLACE_SEEN="$all" SPAWN_PLACE_ENDED=""
  [[ -z "$home" ]] || rows="$(spl_spawn_place_home_rows "$holder" "$all")"
  spl_spawn_place_clock "PRIO-01 and the barrier"
  spl_spawn_q_p1_r "$all" || :  # the exemption holds whatever the return: a stuck priority-1 row's prerequisites too (R7 c-839 W1)
  SPAWN_PLACE_P1_EXEMPT="$SPL_SPAWN_P1_EXEMPT"
  spl_spawn_place_barrier_read "$all"
  spl_spawn_place_clock "the supply check"
  [[ -n "$home" ]] || spl_spawn_place_supply "$holder" "$rows"
  spl_spawn_place_clock "the marks and alarms"
  rows="$(spl_spawn_place_mark "$rows")"
  if [[ -z "$home" ]]; then
    spl_spawn_place_seat_alarm "$holder" "$rows"
    spl_spawn_after_alarm "$holder" "$rows"
    spl_spawn_place_dark_alarm "$holder" "$rows"
  fi
  spl_spawn_place_fill_acked "$all" "$rows"  # SPL-9542: an acked row holds only itself
  marked="$rows"
  spl_spawn_place_clock "the holds"
  local SPAWN_PLACE_FULL_HERE=""  # SPL-9352: read by every pick and the launch; a home placer holds as before
  [[ -n "$home" ]] || SPAWN_PLACE_FULL_HERE="$(spl_spawn_place_full_here)"
  rows="$(spl_spawn_place_p1_hold "$all" "$rows")"
  rows="$(spl_spawn_place_pin_mark "$rows")"
  rows="$(spl_spawn_place_paused_hold "$rows")"
  rows="$(spl_spawn_place_work_window_hold "$rows")"
  rows="$(spl_spawn_place_home_hold "$rows")"
  rows="$(spl_spawn_place_review_vendor "$rows")"
  rows="$(spl_spawn_place_ws_hold "$rows")"
  rows="$(spl_spawn_place_agy_hold "$rows")"
  rows="$(spl_spawn_place_away_hold "$rows")"
  rows="$(spl_spawn_place_pin_hold "$rows")"
  rows="$(spl_spawn_place_own_run_hold "$rows")"
  rows="$(spl_spawn_place_agy_box_hold "$rows")"
  rows="$(spl_spawn_place_full_hold "$rows")"
  rows="$(spl_spawn_place_high_hold "$rows")"
  rows="$(spl_spawn_place_dark_hold "$rows")"
  rows="$(spl_spawn_place_failed_hold "$rows")"
  spl_spawn_place_clock "the After: lines"
  rows="$(spl_spawn_place_after_hold "$rows" "$marked")"
  spl_spawn_place_fill_keep "$all" "$rows"
  spl_spawn_place_tick_start "$holder" "$home" "$all" "$rows"
}

# 2b-4. The rest of a tick: the row of ROWS (ALL minus what the holds keep out)
# that starts now. Also the later starts of a run, on the kept rows
# (spl_spawn_place_fill_next, SPL-9542).
spl_spawn_place_tick_start() {  # HOLDER HOME ALL ROWS
  local holder="$1" home="$2" all="$3" rows lead head why
  spl_spawn_place_clock "the row and box pick"
  rows="$(spl_spawn_place_line "$4")"
  if [[ -n "${SPAWN_PLACE_ORDER_HERE:-}" ]]; then rows="$(spl_spawn_place_here_line "$rows")"
  else
    rows="$(spl_spawn_place_tier_line "$holder" "$rows" "$all" "$home")"
    rows="$(spl_spawn_place_p1_pass_line "$all" "$rows")"
  fi
  lead="$rows"  # SPL-9429: the rows that may take a free place
  [[ "$rows" != *'"_pp"'* ]] || spl_spawn_place_p1_over || lead="$(jq -c '[.[] | select(._pp | not)]' <<<"$rows")"
  [[ -n "$home" && -z "${SPAWN_PLACE_ANY_ROW:-}" ]] || spl_spawn_place_band_sample  # an own run too: its refactor floor reads it (SPL-9837)
  head="$(jq -c '.[0] // empty' <<<"$rows")"
  [[ -n "$head" ]] || { do_log "INFO the spawn queue is empty, or holds only asks for the holder while one is with it, or only asks the priority barrier holds"; return 0; }
  if why="$(spl_spawn_place_fill_why "$head" "$lead")"; then
    if spl_spawn_place_fill "$head" "$lead" "$why"; then  # SPL-9542 a box under its band, SPL-9093 the gap skip: this row only
      spl_spawn_place_room_wait "" ""
      spl_spawn_place_head_hand "$holder" "$head" "$SPAWN_PLACE_GAP_PICK" "$lead"
      spl_spawn_place_take_next "$holder" "$SPAWN_PLACE_GAP_PICK" "[$SPAWN_PLACE_GAP_PICK]"
      return 0
    fi
    [[ -z "${SPAWN_PLACE_FILL_MORE:-}" ]] || return 0; spl_spawn_place_room_wait "$(jq -r '.ask_id' <<<"$head")" "$why"
    SPAWN_PLACE_ENDED="no room: $why"
    spl_spawn_place_seat_take "$holder" "$lead" "$why" && return 0
    [[ -z "$home" ]] && spl_spawn_place_preempt_take "$holder" "$head" "$lead" "$why" && return 0
    [[ "$lead" == "$rows" ]] || { spl_spawn_place_seat_take "$holder" "$(jq -c '[.[] | select(._pp)]' <<<"$rows")" "$why" && return 0; }
    # SPL-8608: the UTC time of each hold, for do_spl_spawn_place_gap_report
    do_log "INFO hold: $why; ask $(jq -r '.ask_id[0:8]' <<<"$head") stays position $(jq -r '"\(.position) of \(.queue_len)"' <<<"$head"); at $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    return 0
  fi
  spl_spawn_place_room_wait "" ""
  # shellcheck disable=SC2034 # read by spl_spawn_place_reasons_rest
  [[ "$lead" != "[]" ]] || { SPAWN_PLACE_ENDED="PRIO-01 first: there is room for the priority-1 row, a review row waits (SPL-9429)"; do_log "INFO PRIO-01 first (SPL-9429): there is room, so the priority-1 row goes first and the review row(s) wait"; return 0; }
  why="$head"; head="$(spl_spawn_place_band "$head" "$lead" "$holder")"
  spl_spawn_place_head_hand "$holder" "$why" "$head" "$lead"
  spl_spawn_place_take_next "$holder" "$head" "$lead"
}

# THE ORDER OF ONE BOX (SPL-9990, spec 157 4.19.10 J3; owner HUM-10, form
# 31afd75f, answer d7b8adc4). With env.box.intake order_here on for this box
# (SPAWN_PLACE_ORDER_HERE) its placer has no PRIO-01 hold, no barrier, no grace
# and no pin mark: the other holds take out each row that cannot start, and what
# is left stands in order, so a row that cannot start here holds nothing here.
# LINE by priority, in one priority the hand-pinned rows (_pn) first, then the
# queue's place. The pick reads the same order (spl_spawn_place_here_top).
spl_spawn_place_here_line() {  # LINE
  local id slug pinned=() REPLY PIN_SLUG PIN_KNOWN
  while IFS=$'\t' read -r id slug; do
    SPAWN_PLACE_ONLY_BOX="" spl_spawn_place_pin_r "$slug"; [[ -z "$REPLY" ]] || pinned+=("$id")
  done < <(jq -r '.[] | select(.placement // "" | test("hand-")) | "\(.ask_id)\t\(.placement | sub("^[^:]*:"; ""))"' <<<"$1")
  jq -c --argjson n "$(spl_spawn_place_json_ids "${pinned[@]}")" "$(spl_spawn_place_prio_jq)"'
    map(._pn = (.ask_id as $i | $n | index($i) != null)) | sort_by(eprio, (._pn | not), .position)' <<<"$1"
}

# The rows of LINE the pick may take now: the highest priority in it, and of
# those the pinned ones when there are any. One nobody can launch counts only as
# a priority 1 row of its own: it goes to the holder (spl_spawn_place_p1_pick).
spl_spawn_place_here_top() {  # LINE
  jq -c "$(spl_spawn_place_prio_jq)"' map(select(.state == "queued"))
    | if any(.[]; ._l != false) then map(select(._l != false or (eprio == 1 and .counts_by == null))) else . end
    | (map(eprio) | min) as $m | map(select(eprio == $m)) | if any(.[]; ._pn) then map(select(._pn)) else . end' <<<"$1"
}

# 4. A HEAD the placer cannot launch goes to the holder in the tick that starts
# PICK, a row behind it that it can launch (SPL-9674; one hand-off a tick):
# before, it was the tick's only row. First
# the hand-off: the claim of PICK then reads HEAD as acked. A priority 1 or ci
# HEAD goes over only when the band picks it, as before (SPL-9532). A row of
# LINE nobody can launch that a priority 1 row waits on (counts_by) goes first,
# wherever it stands: only the holder can free that priority 1 row.
spl_spawn_place_head_hand() {  # HOLDER HEAD PICK LINE
  local row
  row="$(jq -c --argjson h "$2" --argjson p "$3" "$(spl_spawn_place_prio_jq)"' if $p._l == false then empty else
    ([.[] | select(.state == "queued" and .counts_by != null and ._l == false)] + [$h | select(._l == false and eprio != 1)])
    | map(select(.ask_id != $p.ask_id)) | .[0] // empty | del(._l, ._h, ._k, ._r, ._d) end' <<<"$4")"
  [[ -z "$row" ]] || spl_spawn_place_take "$1" "$row" || :
}

# 3. SPL-8402 gap 4: the room hold (spl_spawn_place_no_room: windows, the
# gap, the load target) writes "no room: <why>" to the head ASK_ID's
# .place.wait line, so the queue view, the fleet-stopped alarm and the hub's
# hold_reason say why the head waits; every other "no room: " line goes.
# Before, the room hold set no reason (hold_reason ""). ASK_ID "": there is
# room, every such line goes, but those of the rows the high mark holds
# (SPL-10222): spl_spawn_place_pin_hold prunes them.
spl_spawn_place_room_wait() {  # ASK_ID WHY
  [[ -z "$1" ]] || spl_spawn_place_wait "$1" "no room: $2"
  spl_spawn_place_wait_keep held "$1 $(awk -F'\t' '$3 ~ /^no room: .*over its high mark / { print $1 }' "$(spool_asks_dir)/.place.wait" 2>/dev/null)" "^no room: "
}

# SPL-10222: 0 = every priority 1 row that holds the line (the tick's
# spl_spawn_q_p1_r) waits for a box under its high mark. None is in the line
# then, so a review seat that may pass them (_pp) starts as on any room hold.
spl_spawn_place_p1_over() {
  local row REPLY
  [[ -n "${SPL_SPAWN_P1_AHEAD:-}" ]] || return 1
  while IFS= read -r row; do
    [[ -n "$row" ]] || continue
    spl_spawn_q_p1_why_r "$row"
    [[ "$REPLY" == "no room: "*"over its high mark "* ]] || return 1
  done <<<"$SPL_SPAWN_P1_AHEAD"
}

# 4. Takes HEAD; while the launcher answers HOLD (10), the next row of LINE
# the placer can launch, up to SPAWN_PLACE_HOLD_TRIES rows. A held row keeps
# its place. Before, one held grok head stopped 40 rows on sat for over an
# hour (2026-10-29, SPL-4265). A row whose start failed with nothing started
# (SPAWN_PLACE_FAILED_ASK) stays in LINE for another box; a row the fill or the
# gap skip named for one box does not, the next step of the run judges it.
spl_spawn_place_take_next() {  # HOLDER HEAD LINE
  local head="$2" rows="$3" n=1 rc
  spl_spawn_place_clock "the launch"
  while :; do
    rc=0 SPAWN_PLACE_FAILED_ASK=""
    spl_spawn_place_take "$1" "$(jq -c 'del(._l, ._h, ._k, ._r, ._d)' <<<"$head")" || rc=$?
    # shellcheck disable=SC2034 # read by spl_spawn_place_floor_pick
    (( rc != 10 )) || [[ "$head" != *'"_f":true'* ]] || SPAWN_PLACE_FLOOR_HELD=1  # SPL-9837
    (( rc == 10 && n < ${SPAWN_PLACE_HOLD_TRIES:-5} )) || return 0
    [[ -z "$SPAWN_PLACE_FAILED_ASK" || -z "${SPAWN_PLACE_GAP_PICK:-}" ]] || return 0
    rows="$(jq -c --arg i "$(jq -r '.ask_id' <<<"$head")" --arg f "$SPAWN_PLACE_FAILED_ASK" '[.[] | select(._l and (.ask_id != $i or $i == $f))]' <<<"$rows")"
    rows="$(spl_spawn_place_dark_hold "$rows")"
    rows="$(SPAWN_PLACE_WAIT_ADD=1 spl_spawn_place_failed_hold "$rows")"  # the tick's own hold lines stay (SPL-9956)
    head="$(jq -c '.[0] // empty' <<<"$rows")"
    [[ -n "$head" ]] || return 0
    head="$(spl_spawn_place_band "$head" "$rows" "$1")"
    n=$((n + 1))
  done
}

# 2. Marks each row: _l = the placer can launch it (a placement and its brief
# file here), _k = that brief marks a blocker (spl_ww_blocker), _r = that
# brief resumes a lane a priority 1 ask paused (its `Resume-Lane: <id>` line,
# spec 150 3.4.1 row B16c), _d = that brief is a LAND brief (its first heading
# starts "Lane brief: LAND" or "LAND SPL-", SPL-8653), _h = it was handed to the holder (<asks dir>/.place.handed, one
# ask_id per line, pruned to the rows still in line). The .place.wait lines of
# asks no longer in the queue are pruned too (SPL-3138).
spl_spawn_place_mark() {  # ROWS
  local f id slug launchable=() handed=() blockers=() resumes=() landers=()
  spl_spawn_place_wait_keep queued "$(jq -r '.[].ask_id' <<<"$1")"
  f="$(spool_asks_dir)/.place.handed"
  while IFS=$'\t' read -r id slug; do
    spl_spawn_place_brief_r "$slug"; [[ -n "$REPLY" ]] || continue
    launchable+=("$id")
    grep -qE '^[*]*Resume-Lane[*]*: *[a-z]-[0-9]{3}' "$REPLY" 2>/dev/null && resumes+=("$id")
    spl_ww_blocker "$REPLY" && blockers+=("$id")
    spl_spawn_place_land_brief "$REPLY" && landers+=("$id")
  done < <(jq -r '.[] | select((.placement // "") != "") | "\(.ask_id)\t\(.placement | sub("^[^:]*:"; ""))"' <<<"$1")
  [[ -r "$f" ]] && mapfile -t handed < <(grep -xF -f <(jq -r '.[].ask_id' <<<"$1") "$f" | sort -u)
  if { (( ${#handed[@]} == 0 )) || printf '%s\n' "${handed[@]}"; } >"$f.$$"; then mv -f "$f.$$" "$f"; else rm -f "$f.$$"; fi
  jq -c --argjson l "$(spl_spawn_place_json_ids "${launchable[@]}")" --argjson h "$(spl_spawn_place_json_ids "${handed[@]}")" \
    --argjson k "$(spl_spawn_place_json_ids "${blockers[@]}")" --argjson r "$(spl_spawn_place_json_ids "${resumes[@]}")" \
    --argjson d "$(spl_spawn_place_json_ids "${landers[@]}")" \
    '[.[] | .ask_id as $i | . + {_l: ($l | index($i) != null), _h: ($h | index($i) != null), _k: ($k | index($i) != null), _r: ($r | index($i) != null), _d: ($d | index($i) != null)}]' <<<"$1"
}

# 0 = the first heading of BRIEF says LAND (_d, SPL-8653).
spl_spawn_place_land_brief() {  # BRIEF
  grep -qE '^# +(Lane brief: +LAND([[:space:]]|$)|LAND SPL-)' <<<"$(grep -m1 '^# ' "$1" 2>/dev/null)"
}

# PRIO-01 FIRST, AND ALONE (SPL-8310; owner HUM-10, 2026-12-17: "DO NOT
# ENTER INTO THE QUEUE live anything which is not 1 IF THERE ARE PRIO-01 Not
# started", "this is what bypassing means"). While ALL (the fleet's rows,
# every box) holds a queued priority-1 row, held or not, every queued row of
# MARKED ROWS below priority 1 HOLDS: queued at its place, out of the tick's
# line before every other hold, so no ci, flag (feature+bypass included),
# blocker, review-seat or band pick and no hand-off takes it. Its .place.wait
# line names the priority-1 rows ahead of it, one INFO line a tick. A
# prerequisite their briefs name (After:) is not held (spl_spawn_q_p1_r).
# Before, the rule was text only: 2 priority-1 rows held by their After:
# lines waited 2 days while priority 2, 3 and 5 lanes were placed past them.
# A priority-1 row that cannot start (held on its After:, paused) holds no
# row (spl_spawn_q_p1_stuck, SPL-8402): one INFO line a tick names it, and
# its own WAIT line says so (spl_spawn_place_p1_note).
# SPL-9429: a review seat that may pass (spl_spawn_q_p1_review_pass) stays,
# marked _pp = the priority-1 rows it passes; the tick starts it only on a
# room hold, past it (spl_spawn_place_seat_take), never on a free place.
# SPL-9581: an unfinished issue of a priority-1 discussion holds no row (the
# owner withdrew SPL-9515, msg 1b1fa6c9); only the queue's rows do.
# SPL-9747: a reviewed LAND row of priority 2 or 3 with room for it beside
# every priority-1 row that can start (spl_spawn_place_land_pass) stays too,
# marked _lp; the barrier lets it pass on the same mark. One INFO line names
# those that pass, one why the others wait.
spl_spawn_place_p1_hold() {  # ALL MARKED_ROWS
  local id row ahead held=() pass=() rc=0
  [[ -z "${SPAWN_PLACE_ORDER_HERE:-}" ]] || { spl_spawn_place_wait_keep held "" "^PRIO-01 first: "; printf '%s' "$2"; return 0; }  # SPL-9990
  spl_spawn_q_p1_r "$1" || rc=$?
  spl_spawn_place_land_pass "$1" "$2"
  [[ -z "$SPAWN_PLACE_LAND_WHY" ]] || do_log "INFO landing (SPL-9747): LAND row(s) wait: $SPAWN_PLACE_LAND_WHY" >&2
  # shellcheck disable=SC2086 # one ask id per word
  set -- "$1" "$(jq -c --argjson l "$(spl_spawn_place_json_ids $SPAWN_PLACE_LAND_PASS)" 'map(del(._lp) | if (.ask_id as $i | $l | index($i)) != null then ._lp = true else . end)' <<<"$2")"
  [[ -z "$SPL_SPAWN_P1_STUCK" ]] ||
    do_log "INFO PRIO-01 first (SPL-8402): priority-1 row(s) that cannot start hold no row: ${SPL_SPAWN_P1_STUCK//$'\n'/; }" >&2
  if (( rc != 0 )); then
    spl_spawn_place_wait_keep held "" "^PRIO-01 first: "
    printf '%s' "$2"; return 0
  fi
  ahead="$REPLY"
  while IFS=$'\t' read -r id row; do
    spl_spawn_q_p1_holds "$row" || continue
    [[ $'\n'"$SPAWN_PLACE_LAND_PASS"$'\n' != *$'\n'"$id"$'\n'* ]] ||
      { do_log "INFO landing (SPL-9747): LAND row ${id:0:8} passes PRIO-01 first: a box has room for it beside every priority-1 row that can start: $ahead" >&2; continue; }
    if spl_spawn_q_p1_review_pass "$row"; then pass+=("$id"); continue; fi
    held+=("$id")
    spl_spawn_place_wait "$id" "PRIO-01 first: $SPL_SPAWN_P1_WHY"
  done < <(jq -r "$(spl_spawn_place_prio_jq)"' .[] | select(.state == "queued" and eprio != 1) | "\(.ask_id)\t\(tojson)"' <<<"$2")
  spl_spawn_place_wait_keep held "$(printf '%s\n' "${held[@]}")" "^PRIO-01 first: "
  (( ${#held[@]} == 0 )) ||
    do_log "INFO PRIO-01 first (SPL-8310): ${#held[@]} row(s) below priority 1 hold ($(printf '%s\n' "${held[@]}" | cut -c1-8 | paste -sd' ')): $SPL_SPAWN_P1_WHY" >&2
  jq -c --argjson h "$(spl_spawn_place_json_ids "${held[@]}")" --argjson p "$(spl_spawn_place_json_ids "${pass[@]}")" --arg a "$ahead" \
    '[.[] | .ask_id as $i | select($h | index($i) | not) | if ($p | index($i)) != null then ._pp = $a else . end]' <<<"$2"
}

# SPL-9429: LINE after every hold of this tick, the passing review rows (_pp)
# last, so a priority-1 row in line is the head. The rule is read again: a
# hold of this tick replaced a priority-1 row's room line, so that row holds
# the review rows again, each with its PRIO-01 wait line.
spl_spawn_place_p1_pass_line() {  # ALL LINE
  local id
  [[ "$2" == *'"_pp"'* ]] || { printf '%s' "$2"; return 0; }
  if spl_spawn_q_p1_r "$1" && ! spl_spawn_q_p1_room; then
    while IFS= read -r id; do
      spl_spawn_place_wait "$id" "PRIO-01 first: priority-1 row(s) not started: $REPLY (SPL-8310)"
    done < <(jq -r '.[] | select(._pp) | .ask_id' <<<"$2")
    jq -c '[.[] | select(._pp | not)]' <<<"$2"
    return 0
  fi
  jq -c 'sort_by(has("_pp"))' <<<"$2"
}

# The WAIT line's tail for a held row of priority PRIO (SPL-8402): "; priority
# 1: does not hold the queue (SPL-8402)" for priority 1, as the hold that
# writes it (held on its After:, paused) is one the PRIO-01 gate lets pass
# (spl_spawn_q_p1_stuck); nothing for any other priority. Short: the reason
# goes to the hub cut at 240 characters.
spl_spawn_place_p1_note() {  # PRIO
  [[ "$1" != 1 ]] || printf '; priority 1: does not hold the queue (SPL-8402)'
}

# The arguments as a JSON array of strings.
spl_spawn_place_json_ids() {  # ID...
  (( $# > 0 )) || { printf '[]'; return 0; }
  printf '%s\n' "$@" | jq -R -s -c 'split("\n") | map(select(. != ""))'
}

# 2b. The queued rows that may be taken this tick, in queue order. An ask
# with the holder (handed, acked) blocks nothing the placer can launch
# itself: only those are in line. An acked row somebody is starting (_l, not
# _h) blocks nothing (SPL-9542). A handed ask that came back (stalled)
# waits behind every ask the placer can launch.
spl_spawn_place_line() {  # MARKED ROWS
  local held out
  held="$(jq -r '[.[] | select(.state == "acked" and (._l != true or ._h == true)) | .ask_id[0:8]] | join(" ")' <<<"$1")"
  [[ -z "$held" ]] || do_log "INFO ask $held is with the holder: placing only an ask the placer launches itself, $(jq '[.[] | select(.state == "queued" and ._l)] | length' <<<"$1") of $(jq '[.[] | select(.state == "queued")] | length' <<<"$1") queued" >&2
  out="$(jq -c 'any(.[]; .state == "acked" and (._l != true or ._h == true)) as $held | any(.[]; .state == "queued" and ._l) as $any_l
    | [.[] | select(.state == "queued")
       | select(if $held then ._l elif $any_l then ._l or (._h | not) else true end)]
    | sort_by(.position)' <<<"$1")"
  spl_spawn_place_reason_gone "$1" "$out" '"no brief or no placement here: the orch holder places it by hand, after the rows the placer can start"'
  printf '%s\n' "$out"
}

# The effective priority of a row, as jq: a ci row is 1 (trunk red never
# waits), a row with no priority 3 (spec 150 section 3.4.1). The one eprio
# of every priority rule: the barrier, the preempt and PRIO-01
# (spl_spawn_q_eprio_jq, SPL-8402 gap 1).
spl_spawn_place_prio_jq() { printf '%s' 'def eprio: if (.class // "") == "ci" then 1 else (.priority // 3) end;'; }
# 2c. held($b): the barrier $b holds this row (priority 4 or 5 above $b;
# priority 3 too while $b is 1 or 2: owner HUM-10 2026-12-17 for priority 1,
# msgs 4097729f, d02b43dd and 9edd5141 for 2..4, SPL-9581; $b leaves out
# the rows that cannot start, spl_spawn_place_tier_stuck). One rule for the
# barrier line, the review-seat alarm, the grace notice and the claim.
# A priority 1 row's prerequisite (SPAWN_PLACE_P1_EXEMPT, the tick's
# spl_spawn_q_p1_r, SPL-8310) is never held: it starts before that row.
# A review seat, takeover or LAND row is held like any row (SPL-9674; owner
# HUM-10, t1 6d00fb7f, msg a7adc444: "prior 2 bypasses prior 3, prior 4, and
# prior 5. Prior 3 bypasses prio 4 and prio 5"; it ends the pass of SPL-9120),
# but for a review seat PRIO-01 let pass (_pp, SPL-9429) and a reviewed
# priority 2 or 3 landing (_lp, SPL-9747, spl_spawn_place_land_pass).
# A row pinned to a box where a pinned row of a higher priority waits (_ph,
# spl_spawn_place_pin_mark, SPL-9956) is held whatever $b is.
spl_spawn_place_held_jq() {
  spl_spawn_place_prio_jq
  # shellcheck disable=SC2086 # one ask id per word
  printf ' def p1pre: %s; def held($b): eprio as $p | (._pp | not) and (._lp | not) and (.ask_id as $i | p1pre | index($i) | not) and ((._ph // "") != "" or ($p >= 3 and $p > $b));' \
    "$(spl_spawn_place_json_ids ${SPAWN_PLACE_P1_EXEMPT:-})"
}

# 2c. THE PRIORITY BARRIER (spec 150 section 3.4.1, row B15b; owner HUM-10,
# poll 42eb27c6 Q9 = B, msg 9b05df65; t1 45c362c9 msg 2823645a: "I can see
# quite often prio-04 and prio-05 lanes running and not being paused or
# stopped when they should have to"). Priority 4 starts "when there are
# resources and no prio-01,prio-02,prio-03 are queueing", priority 5 when no
# 1..4 are (msg d744269f). "Queued" is the UNFILTERED queue: a row a hold
# keeps out of the line (a pin, a cordon, agy out, a brief on another box, an
# After: line, a silent box, a paused topic, a runtime HOLD) still blocks.
# Prints the lowest effective priority of the queued rows of ALL, 5 when
# none: a row of priority P may start only when P <= 3 or P <= it. The asks
# of the JSON array EXEMPT (row B15c, spl_spawn_place_prio_exempt: held past
# the grace time) hold nothing.
# SPL-9581 (owner HUM-10, t1 2bd9d9df, msg 4097729f: "No prio 3 can start if
# therrme is even 1 prio 1 or 2 lane queued"; form a1b09ab2 answered A, msg
# d02b43dd: "if one prio 2 job is pending the other and canoot start because
# of this and we have spare capacity we take prio 3 jobs"; msg 9edd5141:
# "And the same principle applies for bigger number having of prio jobs"):
# SPL_SPAWN_TIER_STUCK_IDS = the queued priority 2, 3 and 4 rows of ALL that
# cannot start, one ask id a line, by the test of a stuck priority-1 row
# (spl_spawn_q_p1_stuck, SPL-8402: its After: line, its work window, an agy,
# quota, cordon or silent-box hold, a paused topic), or that nobody can launch
# (spl_spawn_place_unlaunchable, SPL-9674). The barrier leaves them
# out like a stuck priority-1 row (spl_spawn_place_p1_stuck_ids): a row of
# priority N that can start holds every higher number, one that cannot holds
# none. Only a row below the highest queued priority is tested (a row with
# nothing above it holds nothing): lowest priority first, in queue order, up
# to the first row that
# can start: the barrier is that row's priority whatever the rows after it
# are, so a tick tests one row when the first can start, and none while a
# priority 1 row that can start (SPL_SPAWN_P1_AHEAD, the last
# spl_spawn_q_p1_r) sets it to 1. In the caller's shell.
# SPL-9956: a row pinned to one box that can start is left out too: it holds the
# higher numbers on its box only (SPL_SPAWN_TIER_PINS, spl_spawn_place_pin_mark).
# SPL-10077: so is one with no pin whose brief this box refuses
# (spl_spawn_brief_kept_off): another box starts it, so it holds none here.
spl_spawn_place_tier_stuck() {  # ALL
  local id row REPLY ids=""
  SPL_SPAWN_TIER_STUCK_IDS="" SPL_SPAWN_TIER_PINS=""
  [[ -z "${SPL_SPAWN_P1_AHEAD:-}" ]] || return 0
  declare -F spl_spawn_q_p1_stuck >/dev/null || return 0  # ./run loads it; sourcing it here would redefine the caller's queue functions
  declare -F spl_spawn_brief_kept_off >/dev/null || source "${BASH_SOURCE[0]%/*}/spl-spawn-brief-fetch.func.sh"
  while IFS=$'\x1f' read -r id row; do
    [[ -n "$id" ]] || continue
    if ! spl_spawn_place_unlaunchable "$row" && ! spl_spawn_q_p1_stuck "$row"; then
      if spl_spawn_place_pin_line_r "$row"; then SPL_SPAWN_TIER_PINS+="$REPLY"$'\n'
      else spl_spawn_brief_kept_off "$id" || break; fi
    fi
    ids+="${ids:+$'\n'}$id"
  done < <(jq -r "$(spl_spawn_place_prio_jq)"' [.[] | select(.state == "queued")] | (map(eprio) | max) as $mx | [.[] | select(eprio >= 2 and eprio < $mx)] | sort_by(eprio, .position // 0) | .[] | [.ask_id, tojson] | join("\u001f")' <<<"$1" 2>/dev/null)
  SPL_SPAWN_TIER_STUCK_IDS="$ids"
}

# SPL-9956: REPLY = "<box>\t<priority>\t<ask id>" of ROW when its slug is
# hand-pinned to a box, a home placer's own box not counted; 1 = no pin.
spl_spawn_place_pin_line_r() {  # ROW
  local id prio slug PIN_SLUG PIN_KNOWN
  IFS=$'\x1f' read -r id prio slug < <(jq -r "$(spl_spawn_place_prio_jq)"' [.ask_id, (eprio | tostring), (.placement // "" | sub("^[^:]*:"; ""))] | join("\u001f")' <<<"$1" 2>/dev/null)
  SPAWN_PLACE_ONLY_BOX="" spl_spawn_place_pin_r "$slug"
  [[ -n "$REPLY" ]] && REPLY+=$'\t'"$prio"$'\t'"$id"
}

# 2d. A PINNED ROW HOLDS ON ITS BOX ONLY (SPL-9956; owner HUM-10, t1 2bd9d9df,
# msgs d02b43dd, 9edd5141). The pinned rows that can start, of every priority 1
# to 4 (SPL_SPAWN_P1_PINS of spl_spawn_q_p1_r, SPL_SPAWN_TIER_PINS), are in no
# fleet-wide barrier. Instead each queued row of ROWS below one of them gets
# _pb = the boxes of those above it, which every box choice leaves out
# (spl_spawn_place_failed_hold puts them in _x), or _ph = its own box when that
# is one of them (its pin; every row's in a home placer): held($b) holds it.
# A row the barrier never holds (a priority 1 row's prerequisite, _pp) gets
# neither; a landing that passes it (_lp) gets the boxes of the priority 1 rows
# only. Before, rows pinned to two full boxes held every priority 4 row
# of a third one at 17 % load (2026-12-29).
spl_spawn_place_pin_mark() {  # ROWS
  local id slug pb rows own='{}' REPLY PIN_SLUG PIN_KNOWN pins="${SPL_SPAWN_P1_PINS:-}${SPL_SPAWN_TIER_PINS:-}"
  [[ -z "${SPAWN_PLACE_ORDER_HERE:-}" ]] && [[ -n "$pins" || "$1" == *'"_pb"'* || "$1" == *'"_ph"'* ]] || { printf '%s' "$1"; return 0; }
  rows="$(jq -c --arg pins "$pins" "$(spl_spawn_place_held_jq)"' ($pins | split("\n") | map(select(. != "") | split("\t"))) as $pins
    | map(del(._pb, ._ph) | (if ._lp then 2 else eprio end) as $p | ([$pins[] | select((.[1] | tonumber) < $p) | .[0]] | unique) as $b
      | if .state == "queued" and ($b | length) > 0 and (. + {_ph: "x"} | del(._lp) | held(5)) then ._pb = $b else . end)' <<<"$1")" || { printf '%s' "$1"; return 0; }
  while IFS=$'\t' read -r id slug pb; do
    spl_spawn_place_pin_r "$slug"
    [[ -z "$REPLY" || " $pb " != *" $REPLY "* ]] || own="$(jq -c --arg i "$id" --arg b "$REPLY" '.[$i] = $b' <<<"$own")"
  done < <(jq -r '.[] | select(._pb) | "\(.ask_id)\t\(.placement // "" | sub("^[^:]*:"; ""))\t\(._pb | join(" "))"' <<<"$rows")
  jq -c --argjson o "$own" 'map(if $o[.ask_id] then ._ph = $o[.ask_id] | del(._pb) else . end)' <<<"$rows"
}

# 0 = nobody can launch ROW as it is queued: it has no placement, or its brief
# is missing on the box that queued it (this one, or none is named). A row
# queued on another box can start from there: 1 (SPL-9674).
spl_spawn_place_unlaunchable() {  # ROW
  local slug wb REPLY
  IFS=$'\x1f' read -r slug wb < <(jq -r '[(.placement // "" | sub("^[^:]*:"; "")), .writer_box // ""] | join("\u001f")' <<<"$1" 2>/dev/null) || return 1
  [[ -n "$slug" ]] || return 0
  [[ -z "$wb" || "$wb" == "${ASKS_BOX:-}" ]] || return 1
  spl_spawn_place_brief_r "$slug"
  [[ -z "$REPLY" ]]
}

# ROWS as the priority barrier counts them (SPL-9908): a row that moved up by
# its waiting time (spl_spawn_q_age) goes first in the order but holds nobody
# back, so it has the number it was filed with. One a priority 1 row waits on
# stays 1. Only the ALL side of each barrier rule takes these rows (the level,
# the rows that cannot start, the grace time, the blockers named, the landings
# above); the row it judges, held($b), keeps the number it has reached.
spl_spawn_place_filed() {  # ROWS
  jq -c 'map(if .filed_priority and .priority != 1 then .priority = .filed_priority else . end)' <<<"$1" 2>/dev/null || printf '%s' "$1"
}

# ALL: from spl_spawn_place_filed.
spl_spawn_place_barrier() {  # ALL [EXEMPT]
  jq -r --argjson x "${2:-[]}" "$(spl_spawn_place_prio_jq)"' [.[] | select(.state == "queued") | select(.ask_id as $i | $x | index($i) | not) | eprio]
    | (min // 5) | if . > 5 then 5 elif . < 1 then 1 else . end' <<<"$1" 2>/dev/null || echo 5
}

# The tick's barrier step: SPL_SPAWN_TIER_STUCK_IDS (read once a tick, SPL-9581)
# and SPAWN_PLACE_BARRIER of ALL. In the caller's shell, never in $(...): the
# rest of the tick reads both.
spl_spawn_place_barrier_read() {  # ALL
  [[ -z "${SPAWN_PLACE_ORDER_HERE:-}" ]] || { SPAWN_PLACE_BARRIER=5; return 0; }  # SPL-9990: no barrier
  set -- "$(spl_spawn_place_filed "$1")"
  spl_spawn_place_tier_stuck "$1"
  SPAWN_PLACE_BARRIER="$(spl_spawn_place_barrier "$1" "$(spl_spawn_place_p1_stuck_ids "$1" "$(spl_spawn_place_prio_exempt)")")"
}

# 2c. LINE without the rows the barrier BAR holds (priority 4 or 5 above
# BAR; priority 3 too while BAR is 1: owner HUM-10 2026-12-17, relayed by
# c-001 f8f86835, "You should not even start lanes with prio-03 and
# prio-04 and prio-05 if YOU DO HAVE LANES which are queueing with prio-01";
# and while a priority 2 row that can start is queued, SPL-9581, msgs
# 4097729f, d02b43dd and 9edd5141: a row that cannot start holds no level),
# feature, bypass, review seat, takeover and LAND row alike (SPL-9674), so neither the band pick, a review seat (spl_spawn_place_seat, its
# overflow pass spl_spawn_place_seat_take: Q11 = B, Q13 = A) nor a launcher
# HOLD's fall-through (spl_spawn_place_take_next) reaches them. When it holds
# a row: one INFO line naming them, the tier they wait on and the queued asks
# of ALL that hold them, each with its .place.wait reason ("in line": none); a
# pinned one is no such ask (SPL-9956): the rows held on their own box only
# (_ph) have a line each, with the pinned rows that hold them.
spl_spawn_place_barrier_line() {  # LINE BAR ALL
  local bar="${2:-5}" low lim tiers blockers held pinned=() id slug REPLY PIN_SLUG PIN_KNOWN
  [[ "$bar" =~ ^[1-5]$ ]] || bar=5
  held="$(spl_spawn_place_held_jq)"
  low="$(jq -r --argjson b "$bar" "$held"' [.[] | select(._lp) | select(del(._lp) | held($b)) | "\(.ask_id[0:8]) (priority \(eprio))"] | join(", ")' <<<"$1")"
  [[ -z "$low" ]] || do_log "INFO priority barrier: LAND row $low passes: a reviewed landing waits only for a landing of a higher priority (SPL-9747)" >&2
  while IFS= read -r id; do
    [[ -z "$id" ]] || do_log "INFO priority barrier: ask $id" >&2
  done < <(jq -r --arg pins "${SPL_SPAWN_P1_PINS:-}${SPL_SPAWN_TIER_PINS:-}" "$held"' ($pins | split("\n") | map(select(. != "") | split("\t"))) as $pins
    | .[] | select(._ph and held(5)) | eprio as $p | ._ph as $b | "\(.ask_id[0:8]) (priority \($p)) waits for \($b), where a pinned row of a higher priority goes first (SPL-9956): "
      + ([$pins[] | select(.[0] == $b and (.[1] | tonumber) < $p) | "\(.[2][0:8]) (priority \(.[1]))"] | .[0:5] | join(", "))' <<<"$1")
  set -- "$(jq -c "$held"' map(select((._ph and held(5)) | not))' <<<"$1")" "$2" "$3"
  low="$(jq -r --argjson b "$bar" "$held"' [.[] | select(held($b)) | eprio] | min // empty' <<<"$1")"
  [[ -n "$low" ]] || { printf '%s' "$1"; return 0; }
  while IFS=$'\t' read -r id slug; do
    SPAWN_PLACE_ONLY_BOX="" spl_spawn_place_pin_r "$slug"; [[ -z "$REPLY" ]] || pinned+=("$id")
  done < <(jq -r '.[] | select(.placement // "" | test("hand-")) | "\(.ask_id)\t\(.placement | sub("^[^:]*:"; ""))"' <<<"$3")
  lim=$((low - 1)) tiers="1..$((low - 1))"
  blockers="$(jq -r --argjson lo "$lim" --argjson pinned "$(spl_spawn_place_json_ids "${pinned[@]}")" --rawfile w <(cat "$(spool_asks_dir)/.place.wait" 2>/dev/null) "$(spl_spawn_place_prio_jq)"'
    ($w | split("\n") | map(split("\t") | select(length >= 3) | {key: .[0], value: (.[2:] | join(" "))}) | from_entries) as $why
    | [.[] | select(.state == "queued" and (.ask_id as $i | $pinned | index($i) | not)) | eprio as $p | select($p <= $lo)
       | "\(.ask_id[0:8]) (priority \($p): \($why[.ask_id] // "in line"))"] | .[0:5] | join("; ")' <<<"$3")"
  do_log "INFO priority barrier: ask $(jq -r --argjson b "$bar" "$held"' [.[] | select(held($b)) | "\(.ask_id[0:8]) (priority \(eprio))"] | join(", ")' <<<"$1") waits: a priority $tiers ask is queued (spec 150 3.4.1, Q9 = B; a row that cannot start holds none, SPL-9581): ${blockers:-none named}" >&2
  jq -c --argjson b "$bar" "$held"' [.[] | select(held($b) | not)]' <<<"$1"
}

# 2c. THE GRACE TIME (spec 150 section 3.4.1, row B15c; owner HUM-10 poll
# 2846b563 Q10 = C, msg fd876ec6; poll 9813894b Q12 = C, msg 877622f3): a
# queued priority 1..4 ask held on a box cordon, a vendor quota, a silent box
# or a stuck After: prerequisite stops holding the barrier once it has been
# held that long. In whole minutes: SPAWN_PRIO_UNBLOCK_GRACE_MIN, else cnf
# env.box.spawn_priority.unblock_grace_min, else 120; 0 = off (the barrier
# always holds). Not a whole number: one WARN, 120.
spl_spawn_place_unblock_grace_min() {
  local v="${SPAWN_PRIO_UNBLOCK_GRACE_MIN-}" cnf="${SPAWN_PLACE_CNF:-$APP_PATH/csi-spl-cnf/csi-spl/all.env.yaml}"
  [[ -n "$v" || ! -r "$cnf" ]] || v="$(yq -r '.env.box.spawn_priority.unblock_grace_min // ""' "$cnf" 2>/dev/null)"
  [[ -n "$v" ]] || { printf 120; return 0; }
  [[ "$v" =~ ^[0-9]{1,6}$ ]] && { printf '%s' "$((10#$v))"; return 0; }
  do_log "WARN the priority grace time '$v' (SPAWN_PRIO_UNBLOCK_GRACE_MIN / env.box.spawn_priority.unblock_grace_min) is not a whole number of minutes: 120" >&2
  printf 120
}

# 2c. The qualifying hold class of the hold line WHY (.place.wait), nothing
# for every other hold: a post-land After: delay is no stuck prerequisite
# (W2), a missing agy program or login no quota outage; missing vendor CLI,
# a brief on another box, box health, disk and capacity never qualify.
spl_spawn_place_prio_hold_class() {  # WHY
  case "$1" in
    *"placed after its"*|*"agy program"*|"no room: "*) return 0 ;;
    "held: waiting on "*) echo "After: prerequisite" ;;
    *CORDONED*) echo "box cordoned" ;;
    *"no reply from"*) echo "silent box" ;;
    *"agy "*quota*) echo "agy quota" ;;
    *weekly*) echo "weekly quota" ;;
  esac
  return 0
}

# 2c. Rewrites <asks dir>/.place.prio-hold, one line per queued priority 1..4
# ask of ALL on a qualifying hold: "<ask_id>\t<class>\t<first epoch>\t<told
# 0|1>". The class is read from its .place.wait line; an ask with an active
# .place.dark row is a "silent box" whose first epoch is that row's (field 3),
# so the dark retry release every SPAWN_PLACE_DARK_RETRY_MIN, which takes its
# hold line away, never restarts the count (R7 c-062 W1). An ask still on a
# qualifying hold keeps its first epoch and told flag; any other ask, or one
# no longer queued, is dropped (its next hold is a new episode).
spl_spawn_place_prio_hold_track() {  # ALL
  local d f now id cls first of n line
  local -A why=() dark=() old=()
  d="$(spool_asks_dir)"; f="$d/.place.prio-hold"; now="$(date +%s)"
  if [[ -r "$d/.place.wait" ]]; then while IFS=$'\t' read -r id _ line; do why[$id]="$line"; done <"$d/.place.wait"; fi
  if [[ -r "$d/.place.dark" ]]; then while IFS=$'\t' read -r id _ first _; do dark[$id]="$first"; done <"$d/.place.dark"; fi
  if [[ -r "$f" ]]; then while IFS= read -r line; do [[ -z "$line" ]] || old[${line%%$'\t'*}]="$line"; done <"$f"; fi
  while IFS= read -r id; do
    if [[ -n "${dark[$id]:-}" ]]; then cls="silent box"; first="${dark[$id]}"
    else cls="$(spl_spawn_place_prio_hold_class "${why[$id]:-}")"; [[ -n "$cls" ]] || continue; first="$now"; fi
    n=0
    if [[ -n "${old[$id]:-}" ]]; then
      IFS=$'\t' read -r _ _ of n <<<"${old[$id]}"
      [[ -n "${dark[$id]:-}" || ! "$of" =~ ^[0-9]+$ ]] || first="$of"
    fi
    printf '%s\t%s\t%s\t%s\n' "$id" "$cls" "$first" "${n:-0}"
  done < <(jq -r "$(spl_spawn_place_prio_jq)"' .[] | select(.state == "queued" and eprio <= 4) | .ask_id' <<<"$1") >"$f.$$" &&
    mv -f "$f.$$" "$f" || rm -f "$f.$$"
}

# 2c. SPL-8402 (dispatch holder c-003, GO b0edb535): the JSON array EXTRA
# plus the ask ids of ALL whose priority-1 row cannot start (this tick's
# SPL_SPAWN_P1_STUCK_IDS, spl_spawn_q_p1_r: full ids, R7 c-839 N1). The
# priority barrier reads the unfiltered queue, so such a row set it to 1 and
# held every priority-3 row (SPL-8167): the freeze SPL-8402 ended, one layer
# down. Both barrier reads (strict and with the grace) leave them out, so no
# grace notice is sent for them.
spl_spawn_place_p1_stuck_ids() {  # ALL [EXTRA]
  jq -c --arg s "${SPL_SPAWN_P1_STUCK_IDS:-}"$'\n'"${SPL_SPAWN_TIER_STUCK_IDS:-}" --argjson x "${2:-[]}" '($s | split("\n") | map(select(. != ""))) as $k
    | $x + [.[] | select(.ask_id as $i | $k | index($i) != null) | .ask_id] | unique' <<<"$1" 2>/dev/null || printf '%s' "${2:-[]}"
}

# 2c. The asks of .place.prio-hold held for the grace time or longer, a JSON
# array of ids; [] when the grace time is 0 or none is.
spl_spawn_place_prio_exempt() {
  local g
  g="$(spl_spawn_place_unblock_grace_min)"
  (( g > 0 )) || { printf '[]'; return 0; }
  awk -F'\t' -v n="$(date +%s)" -v s="$(( g * 60 ))" '$3 ~ /^[0-9]+$/ && n - $3 >= s { print $1 }' "$(spool_asks_dir)/.place.prio-hold" 2>/dev/null |
    jq -R -s -c 'split("\n") | map(select(. != ""))'
}

# 2c. Auto-unblock (Q10 = C / Q12 = C): the rows of LINE (priority 4 or 5; priority 3 behind a priority 1)
# that only the grace time lets start (above the barrier STRICT of every
# queued ask, at or under BAR of the asks not held past it). One INFO line a
# tick naming them and the held asks of ALL with their class and minutes;
# ONE note to the dispatch lease holder (none: HOLDER) per held ask and hold
# episode, its told flag in .place.prio-hold, never #alerts. The held ask
# keeps its place, priority and state; the dark-box and After: alarms are
# not touched.
spl_spawn_place_prio_unblock() {  # HOLDER LINE STRICT BAR ALL
  local up held f g to text new
  up="$(jq -r --argjson s "$3" --argjson b "$4" "$(spl_spawn_place_held_jq)"' [.[] | select(held($s) and (held($b) | not))
    | "\(.ask_id[0:8]) (priority \(eprio))"] | join(", ")' <<<"$2")"
  [[ -n "$up" ]] || return 0
  f="$(spool_asks_dir)/.place.prio-hold"; g="$(spl_spawn_place_unblock_grace_min)"
  held="$(jq -r --rawfile h <(cat "$f" 2>/dev/null) --argjson n "$(date +%s)" --argjson g "$g" "$(spl_spawn_place_prio_jq)"'
    ($h | split("\n") | map(split("\t") | select(length >= 4) | {key: .[0], value: .}) | from_entries) as $hm
    | [.[] | select(.state == "queued") | $hm[.ask_id] as $r | select($r != null and ($n - ($r[2] | tonumber)) >= $g * 60)
       | "\(.ask_id)\t\(.ask_id[0:8]) (priority \(eprio), \($r[1]), held \(($n - ($r[2] | tonumber)) / 60 | floor) min >= \($g) min)\t\($r[3])"] | .[]' <<<"$5")"
  do_log "INFO priority grace: ask $up may start: every queued ask above it that holds the barrier is held past the grace time (spec 150 3.4.1, Q10 = C / Q12 = C): $(cut -f2 <<<"$held" | paste -sd';' - | sed 's/;/; /g'); each keeps its place" >&2
  new="$(awk -F'\t' '$3 != "1" { print $1 }' <<<"$held")"
  [[ -n "$new" ]] || return 0
  text="**SPAWN QUEUE: priority grace time passed (${g} min, env.box.spawn_priority.unblock_grace_min).** $(grep -F -f <(printf '%s\n' "$new") <<<"$held" | cut -f2 | paste -sd';' - | sed 's/;/; /g') stay queued at their place and start the moment their hold ends; meanwhile ask $up, which the priority barrier held, may start (spec 150 3.4.1). The dark-box and After: alarms are unchanged. The queue: \`./run -a do_spl_spawn_queue\`."
  to="$(spl_spawn_place_dispatch)"
  spl_spawn_q_send "$1" "${to:-$1}" note spawn-queue "$text" || { do_log "WARN the priority grace note reached nobody: sent again next tick" >&2; return 0; }
  awk -F'\t' -v OFS='\t' -v ids="$(tr '\n' ' ' <<<"$new")" 'BEGIN { n = split(ids, a, " "); for (i = 1; i <= n; i++) K[a[i]] = 1 }
    $1 in K { $4 = 1 } { print }' "$f" >"$f.$$" && mv -f "$f.$$" "$f" || rm -f "$f.$$"
}

# 2c. The line the priority tiers allow this tick (rows B15b, B15c): tracks
# the held priority 1..4 asks of ALL (.place.prio-hold), sets
# SPAWN_PLACE_BARRIER from the asks not held past the grace time, names the
# rows only the grace time lets start (INFO, ONE note to the holder; not for
# the home placer: HOME set), then drops the rows the barrier holds.
spl_spawn_place_tier_line() {  # HOLDER LINE ALL [HOME]
  local strict out
  set -- "$1" "$2" "$(spl_spawn_place_filed "$3")" "${4:-}"
  spl_spawn_place_prio_hold_track "$3"
  strict="$(spl_spawn_place_barrier "$3" "$(spl_spawn_place_p1_stuck_ids "$3")")"
  SPAWN_PLACE_BARRIER="$(spl_spawn_place_barrier "$3" "$(spl_spawn_place_p1_stuck_ids "$3" "$(spl_spawn_place_prio_exempt)")")"
  if [[ -z "${4:-}" && "$SPAWN_PLACE_BARRIER" != "$strict" ]]; then
    spl_spawn_place_prio_unblock "$1" "$2" "$strict" "$SPAWN_PLACE_BARRIER" "$3"
  fi
  out="$(spl_spawn_place_barrier_line "$2" "$SPAWN_PLACE_BARRIER" "$3")"
  spl_spawn_place_reason_gone "$2" "$out" 'if (._ph // "") != "" then "it waits for \(._ph), where a pinned row of a higher priority goes first (SPL-9956)"
    else "priority barrier: a queued row of a higher priority that can start goes first (the barrier is at '"$SPAWN_PLACE_BARRIER"')" end'
  printf '%s' "$out"
}

# 0. The supply blocker: refactor or bug under the owner's 24 h band floor
# (SPL_SPAWN_BANDS, the share's .h24; not the phase band), nothing of it
# queued -> ONE blocker to the dispatch lease holder per class per
# SPAWN_SHARE_SUPPLY_MIN. A row its After: line holds is not queued supply
# (spl_spawn_after_unheld, R7 c-434 N2 of SPL-5874). In the supply lead the refactor blocker is the
# lead's (spl_spawn_place_supply_lead). Inside the refactor workday hold
# (spec 166 row B9) the hourly refactor blocker stays silent: the placer would
# hold the rows it asks for; the lead still announces the evening. Leaves the
# share it read in SPAWN_PLACE_SHARE. Held rows of the class are named in the
# line ("no unheld <c> row is queued; held: <ask8> after <target>, ..."), and
# while the held set equals the one the last blocker named (<asks dir>/.share.<c>.held)
# it repeats only every SPAWN_SHARE_HELD_REPEAT_MIN (SPL-7372).
# Refactor under its floor (outside the lead and the work window hold) first
# queues up to SPAWN_SUPPLY_ENQUEUE_MAX rows from the backlog's todo refactor
# issues itself (spl_spawn_supply_enqueue, SPL-8808): rows queued = no note;
# none = the note, naming why. Bug: the note only, as before.
spl_spawn_place_supply() {  # HOLDER ROWS
  local d c due=() gap=$(( ${SPAWN_SHARE_SUPPLY_MIN:-60} * 60 )) now share to line night rows held ids why
  d="$(spool_asks_dir)"; now="$(date +%s)"
  for c in refactor bug; do
    (( now - $(stat -c %Y "$d/.share.$c.last" 2>/dev/null || echo 0) >= gap )) && due+=("$c")
  done
  (( ${#due[@]} > 0 )) || return 0
  share="$(spl_spawn_share)" || { do_log "WARN the live share could not be read: no supply check this tick"; return 0; }
  SPAWN_PLACE_SHARE="$share"
  (( $(jq '.known' <<<"$share") > 0 )) || return 0
  rows="$(spl_spawn_after_unheld "$2")"
  for c in "${due[@]}"; do
    if [[ "$c" == refactor ]] && night="$(spl_spawn_place_supply_lead "$d")"; then
      spl_spawn_place_supply_lead_send "$1" "$2" "$share" "$night" && continue
    fi
    # spec 166 rows B9 and B10: no hourly ask for rows the work window would hold
    [[ "$c" == refactor ]] && spl_ww_held refactor && continue
    held="$(spl_spawn_place_supply_held "$2" "$rows" "$c")"; ids="$(cut -f1 <<<"$held" | paste -sd' ')"
    line="$(jq -r --arg c "$c" --arg h "$(awk -F'\t' 'NF { printf "%s%s after %s", (n++ ? ", " : ""), substr($1, 1, 8), $2 }' <<<"$held")" --slurpfile rows <(printf '%s' "$rows") '
      def cls: (.class // "") | if . == "" or . == "ci" then "bug" else . end;
      .by[$c] as $b | (.h24.by[$c].lo // $b.lo) as $lo
      | select($b.pct < $lo and ([$rows[0][] | select(.state == "queued" and cls == $c)] | length) == 0)
      | "\($c) share \($b.pct)% < \($lo)% (\($b.n) of \(.known) live lanes with a class) and "
        + if $h == "" then "no \($c) row is queued" else "no unheld \($c) row is queued; held: \($h)" end' <<<"$share")"
    [[ -n "$line" ]] || continue
    why=""
    if [[ "$c" == refactor ]]; then
      # SPL-8808: queue refactor rows from the backlog's issues first; none -> the note, naming why
      declare -F spl_spawn_supply_enqueue >/dev/null || source "${BASH_SOURCE[0]%/*}/spl-spawn-supply-enqueue.func.sh"
      if spl_spawn_supply_enqueue "$1" "$2" "$share"; then
        touch "$d/.share.$c.last"
        do_log "OK supply: $line; queued $SPAWN_SUPPLY_N refactor row(s) ($SPAWN_SUPPLY_KEYS): no note"; continue
      fi
      why=" The refactor supply queued nothing: $SPAWN_SUPPLY_WHY."
    fi
    if spl_spawn_place_supply_quiet "$d" "$c" "$ids" "$now"; then
      touch "$d/.share.$c.last"  # the next check waits SPAWN_SHARE_SUPPLY_MIN (R7 W1)
      do_log "INFO supply: $line; told within $([[ "$c" == refactor ]] && echo SPAWN_SHARE_REFACTOR_NOTE_MIN || echo "SPAWN_SHARE_HELD_REPEAT_MIN, same held set"): not repeated"; continue
    fi
    to="$(spl_spawn_place_dispatch)"
    [[ -n "$to" ]] || { do_log "WARN $line, and nobody holds the dispatch lease: not told"; continue; }
    if spl_spawn_q_send "$1" "$to" note spawn-share "**SPAWN SHARE: $line.** Request the next $c rows (a $c round / its rows) and queue them with \`SPAWN_CLASS=$c ./run -a do_spl_spawn_enqueue\`. The bands: fleet-rules-index.md (owner msg 8cb6cc7d); the report: \`./run -a do_spl_spawn_share\`.$why"; then
      touch "$d/.share.$c.last" "$d/.share.$c.told"
      if [[ -n "$ids" ]]; then printf '%s\n' "$ids" >"$d/.share.$c.held"; else rm -f "$d/.share.$c.held"; fi
      do_log "OK supply: $line; $to told"
    fi
  done
}

# The queued rows of CLASS in ROWS that their After: line holds (not in
# UNHELD, spl_spawn_after_unheld), one "<ask_id>\t<After: target>" per line,
# by ask id.
spl_spawn_place_supply_held() {  # ROWS UNHELD CLASS
  local id place
  while IFS=$'\t' read -r id place; do
    spl_spawn_place_brief_r "${place#*:}"; spl_spawn_after_of_r "$REPLY"
    printf '%s\t%s\n' "$id" "${REPLY%%$'\t'*}"
  done < <(jq -r --arg c "$3" --slurpfile u <(printf '%s' "$2") '
      def cls: (.class // "") | if . == "" or . == "ci" then "bug" else . end;
      [$u[0][].ask_id] as $k
      | .[] | select(.state == "queued" and (.placement // "") != "" and cls == $c and (.ask_id as $i | $k | index($i) | not))
      | "\(.ask_id)\t\(.placement)"' <<<"$1" | sort)
}

# 0 = stay silent: the last supply blocker of CLASS named this same nonempty
# held set IDS (<asks dir>/.share.<c>.held, written only by a send, so its
# mtime is that send's time) less than SPAWN_SHARE_HELD_REPEAT_MIN (default
# 360) minutes before NOW. A new or released held row, or none, is told at the
# SPAWN_SHARE_SUPPLY_MIN cadence. The caller touches .share.<c>.last on a quiet
# skip, so the share is not read again every tick (R7 W1).
# Refactor is told once per SPAWN_SHARE_REFACTOR_NOTE_MIN (default 1440, one line a
# day, SPL-9837; <asks dir>/.share.refactor.told), whatever is held.
spl_spawn_place_supply_quiet() {  # ASKS_DIR CLASS IDS NOW
  if [[ "$2" == refactor ]]; then
    (( $4 - $(stat -c %Y "$1/.share.refactor.told" 2>/dev/null || echo 0) < ${SPAWN_SHARE_REFACTOR_NOTE_MIN:-1440} * 60 )); return
  fi
  [[ -n "$3" && "$(cat "$1/.share.$2.held" 2>/dev/null)" == "$3" ]] || return 1
  (( $4 - $(stat -c %Y "$1/.share.$2.held" 2>/dev/null || echo 0) < ${SPAWN_SHARE_HELD_REPEAT_MIN:-360} * 60 ))
}

# 0b. The supply lead (spec 166 row B3, section 4.3): prints the night's
# date (UTC, of its start) and returns 0 when do_spl_rhythm_phase says day
# at RHYTHM_NOW and night SPAWN_SUPPLY_LEAD_MIN later, and DIR's
# .share.refactor.lead does not already name that night. No hour arithmetic
# here: the phase decides.
spl_spawn_place_supply_lead() {  # ASKS_DIR
  local lead="${SPAWN_SUPPLY_LEAD_MIN:-120}" t later night
  [[ "$lead" =~ ^[0-9]+$ ]] && (( lead > 0 )) || return 1
  t="$(spl_spawn_share_now)"; later=$(( t + lead * 60 ))
  night="$(date -u -d "@$later" +%F)" || return 1
  [[ "$(cat "$1/.share.refactor.lead" 2>/dev/null)" != "$night" ]] || return 1
  [[ "$(RHYTHM_NOW="@$t" do_spl_rhythm_phase 2>/dev/null)" == day ]] || return 1
  [[ "$(RHYTHM_NOW="@$later" do_spl_rhythm_phase 2>/dev/null)" == night ]] || return 1
  printf '%s' "$night"
}

# The supply lead's blocker: fewer than twice the night's refactor lanes
# (the night band's floor, SPL_SPAWN_BANDS_NIGHT, of the known live lanes,
# at least 1) queued -> ONE blocker naming NIGHT, stamped for the night and
# as the hourly refactor blocker. Returns 1 when enough rows are queued (the
# hourly check then runs as by day) or the blocker could not be sent.
spl_spawn_place_supply_lead_send() {  # HOLDER ROWS SHARE NIGHT
  local d line to
  d="$(spool_asks_dir)"
  line="$(jq -r --argjson nb "$SPL_SPAWN_BANDS_NIGHT" --slurpfile rows <(printf '%s' "$2") '
      def cls: (.class // "") | if . == "" or . == "ci" then "bug" else . end;
      ((.known * $nb.refactor[0] + 99) / 100 | floor | if . < 1 then 1 else . end) as $m
      | ([$rows[0][] | select(.state == "queued" and cls == "refactor")] | length) as $q
      | select($q < 2 * $m)
      | "\($q) refactor row(s) queued, fewer than 2 x \($m) (the night band floor \($nb.refactor[0])% of \(.known) live lanes with a class)"' <<<"$3")"
  [[ -n "$line" ]] || return 1
  to="$(spl_spawn_place_dispatch)"
  [[ -n "$to" ]] || { do_log "WARN supply lead: the night of $4 starts within ${SPAWN_SUPPLY_LEAD_MIN:-120} min, $line, and nobody holds the dispatch lease: not told"; return 0; }
  spl_spawn_q_send "$1" "$to" note spawn-share "**SPAWN SUPPLY LEAD: the night of $4 starts within ${SPAWN_SUPPLY_LEAD_MIN:-120} min (do_spl_rhythm_phase) and $line.** Request the next refactor rows now (a round's planner runs by day, its rows at night: rounds-rulebook.md 1.4) and queue them with \`SPAWN_CLASS=refactor ./run -a do_spl_spawn_enqueue\`, so they are ready when the night starts.$(spl_ww_held refactor && printf ' Until %s they wait in the queue (%s).' "$(spl_ww_when "$(spl_ww_next_edge refactor "$SPL_WW_NOW")")" "$(spl_ww_label refactor)") The night bands: spec 166 section 3.1; the report: \`./run -a do_spl_spawn_share\`." || return 1
  touch "$d/.share.refactor.last"
  printf '%s\n' "$4" >"$d/.share.refactor.lead"
  do_log "OK supply lead: the night of $4, $line; $to told"
}

# The dispatch lease holder as <ID>@<box>, or nothing.
spl_spawn_place_dispatch() {
  local h="${SPAWN_SHARE_DISPATCH:-}"
  [[ -n "$h" ]] || { [[ -r "$SPOOL_ROOT/dispatch/lease" ]] && read -r h _ <"$SPOOL_ROOT/dispatch/lease"; }
  case "$h" in none@*|unknown:*|'') return 0 ;; *@*) ;; *) h="$h@$ASKS_BOX" ;; esac
  [[ "$h" =~ ^${SPOOL_PARTICIPANT_RX}@[a-z0-9][a-z0-9-]{0,31}$ ]] && printf '%s' "$h"
  return 0
}

# 3b. The row the bands pick: a ci row, wherever it stands (the oldest queued
# one of ROWS the placer can launch, SPL-1817; before every priority 1 row
# since SPL-9532, owner HUM-10 2026-12-21, form 53e2a77c: "trunk red goes
# first, now and in the future"; SPL-8310 had the oldest priority 1 row before
# it), a priority 1 row (its own or its discussion's, SPL-5524): a review
# seat, takeover, rewrite or LAND row before every other one, each oldest
# first (spl_spawn_place_p1_pick, SPL-9532), HEAD when it is ci
# or flagged or dragged
# (a rank_by, spec 153 3.22.8), then only among the rows of the highest
# priority in line (spl_spawn_place_top, SPL-9674): a blocker (its brief's `Blocker: <why>`,
# _k, SPL-7709: "it gets prioritized") next, a review seat on the owner's
# review-seat GO next, a LAND row (spl_spawn_place_lander, SPL-8653) next,
# a review seat, takeover or land row without a GO
# (spl_spawn_place_review_row_pick, SPL-8926) next,
# or HEAD when the share cannot be read (the hub's order holds). The hub
# orders by priority first, so a ci row on an unset discussion sits behind
# every priority 1 or 2 row. The share goes to jq as a file, never argv: its
# bypass list is over one argument's 128 KiB (171 KB on sat 2026-10-29,
# SPL-4156). HOLDER is the placer's holder, for the bypass log.
spl_spawn_place_band() {  # HEAD ROWS [HOLDER]
  local share pick why by top
  pick="$(jq -c '[.[] | select(.state == "queued" and (.class // "") == "ci" and ._l != false)] | sort_by(.enqueued_at // "", .position) | .[0] // empty' <<<"$2")"
  if [[ -n "$pick" ]]; then
    if [[ "$(jq -r .ask_id <<<"$pick")" == "$(jq -r .ask_id <<<"$1")" ]]; then why="ci head" by="placed first"
    else why="ci row" by="placed first, ahead of the queue's order (SPL-1817)"; fi
    do_log "INFO $why: ask $(jq -r '"\(.ask_id[0:8]) (\(.placement // ""), queue position \(.position))"' <<<"$pick") is $by: trunk red goes first, the oldest ci row (SPL-9532)" >&2
    printf '%s' "$pick"; return 0
  fi
  if [[ -n "${SPAWN_PLACE_ORDER_HERE:-}" ]]; then  # SPL-9990
    top="$(spl_spawn_place_here_top "$2")"
    set -- "$(jq -c --argjson h "$1" 'if any(.[]; .ask_id == $h.ask_id) then $h else .[0] // $h end' <<<"$top")" "$top" "${3:-}"
  fi
  spl_spawn_place_p1_pick "$2" "${3:-}" && return 0
  if jq -e '(.class // "") == "ci" or (.flag // "") != ""' >/dev/null <<<"$1"; then printf '%s' "$1"; return 0; fi
  if jq -e '(.rank_by // "") != ""' >/dev/null <<<"$1"; then
    do_log "INFO dragged head: ask $(jq -r '"\(.ask_id[0:8]) (\(.class // "") \(.placement // ""), dragged by \(.rank_by))"' <<<"$1") is placed first, ahead of the bands (spec 153 3.22.8)" >&2
    spl_spawn_place_bypass_note "drag:$(jq -r '.rank_by' <<<"$1")" "$1" "${3:-}"
    printf '%s' "$1"; return 0
  fi
  top="$(spl_spawn_place_top "$2")"
  set -- "$(jq -c --argjson h "$1" 'if any(.[]; .ask_id == $h.ask_id) then $h else .[0] // $h end' <<<"$top")" "$top" "${3:-}"
  pick="$(jq -c '[.[] | select(.state == "queued" and ._k == true and ._l != false)] | sort_by(.position) | .[0] // empty' <<<"$2")"
  if [[ -n "$pick" ]]; then
    do_log "INFO blocker pick: ask $(jq -r '"\(.ask_id[0:8]) (\(.class // "")+blocker \(.placement // ""), queue position \(.position))"' <<<"$pick") is placed first, ahead of the bands (SPL-7709)" >&2
    spl_spawn_place_bypass_note blocker "$pick" "${3:-}"
    printf '%s' "$pick"; return 0
  fi
  pick="$(spl_spawn_place_seat "$2")"
  if [[ -n "$pick" ]]; then
    do_log "INFO review-seat pick: ask $(jq -r '"\(.ask_id[0:8]) (\(.class // "") \(.placement), queue position \(.position))"' <<<"$pick") on owner GO ${SPL_SPAWN_REVIEW_SEAT_GO:0:8}, ahead of the bands" >&2
    printf '%s' "$pick"; return 0
  fi
  pick="$(spl_spawn_place_lander "$2")"
  if [[ -n "$pick" ]]; then
    do_log "INFO lander pick: ask $(jq -r '"\(.ask_id[0:8]) (\(.class // "") \(.placement), priority \(.priority // 3), queue position \(.position))"' <<<"$pick") lands code past R7 PASS + GO: after any review seat, ahead of the bands (SPL-8653, owner msg d08fb858)" >&2
    spl_spawn_place_bypass_note land "$pick" "${3:-}"
    printf '%s' "$pick"; return 0
  fi
  pick="$(spl_spawn_place_review_row_pick "$2")"
  if [[ -n "$pick" ]]; then
    do_log "INFO review-row pick: ask $(jq -r '"\(.ask_id[0:8]) (\(.class // "") \(.placement), priority \(.priority // 3), queue position \(.position))"' <<<"$pick") is a review seat, takeover or land row: ahead of the author rows of its priority (SPL-8926, owner msg 67117faf; SPL-9674, owner msg a7adc444)" >&2
    printf '%s' "$pick"; return 0
  fi
  pick="$(spl_spawn_place_resume_pick "$1" "$2")"
  if [[ -n "$pick" ]]; then
    do_log "INFO resume pick: ask $(jq -r '"\(.ask_id[0:8]) (\(.class // "") \(.placement), priority \(.priority // 3), queue position \(.position))"' <<<"$pick") resumes a lane a priority 1 ask paused: after any review seat, ahead of the bands of its priority (spec 150 3.4.1, row B16c)" >&2
    printf '%s' "$pick"; return 0
  fi
  pick="$(spl_spawn_place_floor_pick "$1" "$2")"  # SPL-9837
  [[ -z "$pick" ]] || { printf '%s' "$pick"; return 0; }
  spl_spawn_place_band_tier "$1" && return 0
  share="${SPAWN_PLACE_SHARE:-}"
  [[ -n "$share" ]] || share="$(spl_spawn_place_fill_share)" || { do_log "WARN the live share could not be read: the queue's order holds" >&2; printf '%s' "$1"; return 0; }
  pick="$(jq -c --slurpfile share <(printf '%s' "$share") --argjson hp "$(jq "$(spl_spawn_place_prio_jq) eprio" <<<"$1")" "$(spl_spawn_place_prio_jq)"'
    def cls: (.class // "") | if . == "" or . == "ci" then "bug" else . end;
    $share[0] as $share | [.[] | select(.state == "queued" and eprio == $hp) | cls as $c | $share.by[$c] as $b
     | (if $b.pct < $b.lo then 0 elif $c == "feature" or $b.pct < $b.hi then 1 else 3 end) as $t0
     | (if ($b.capped // false) and $t0 < 2 then 2 else $t0 end) as $t
     | . + {_t: $t, _o: ({"refactor": 0, "bug": 1, "feature": 2}[$c]), _c: $c, _p: $b.pct,
            _s: (if $t == 0 then ($b.lo - $b.pct) / $b.lo elif $t == 1 and $c != "feature" then ($b.hi - $b.pct) / $b.hi else 0 end)}]
    | sort_by(.filed_priority != null, ._t, -._s, ._o, .position) | .[0] // empty' <<<"$2")"  # an aged row after those filed at this number (SPL-9908)
  [[ -n "$pick" ]] || { printf '%s' "$1"; return 0; }
  do_log "INFO band pick: ask $(jq -r '"\(.ask_id[0:8]) (\(._c) at \(._p)%, queue position \(.position))"' <<<"$pick") of $(spl_spawn_share_line "$share")" >&2
  jq -c 'del(._t, ._o, ._c, ._p, ._s)' <<<"$pick"
}

# 3b. The rows of ROWS the picks after the P1, flagged and dragged head may
# take, by position: those of the highest effective priority in line, so a
# blocker, review seat, LAND, takeover or resume row goes first only among its
# own priority (SPL-9674; owner HUM-10, t1 6d00fb7f, msg a7adc444). A priority
# 1 row's prerequisite (SPAWN_PLACE_P1_EXEMPT, SPL-8310) stays, as before. A
# row the placer cannot launch (_l false) counts only when it can launch none;
# at the head it goes to the holder (spl_spawn_place_head_hand).
spl_spawn_place_top() {  # ROWS
  # shellcheck disable=SC2086 # one ask id per word
  jq -c --argjson x "$(spl_spawn_place_json_ids ${SPAWN_PLACE_P1_EXEMPT:-})" "$(spl_spawn_place_prio_jq)"'
    [.[] | select(.state == "queued")] | sort_by(.position) | (if any(.[]; ._l != false) then map(select(._l != false)) else . end)
    | (map(eprio) | min) as $m | map(select(eprio == $m or (.ask_id as $i | $x | index($i) != null)))' <<<"$1"
}

# 3b. The priority 1 row of ROWS to place, logged with the rule that picked
# it; 1 = none (SPL-9532; owner HUM-10, msg 67117faf: "review seats and
# takeover lanes AHEAD of every new author lane"). First the oldest launchable
# review seat, takeover, rewrite or LAND row (spl_spawn_place_review_row_jq),
# else the oldest row of all; every row the placer cannot launch (_l false),
# author rows too, goes after every one it can, so it stops no row that can
# start. When it can launch none, the oldest is still picked and handed to the
# holder; but one that only counts as 1 (counts_by, SPL-9674) is no pick while
# any other row of ROWS can start (spl_spawn_place_head_hand hands it over).
# Before, the oldest row went, whatever it was: on 2026-12-25 an author
# row started before ten priority 1 reviews. A row a hold keeps out is not in
# ROWS; after a launcher HOLD spl_spawn_place_take_next asks again without
# that row.
spl_spawn_place_p1_pick() {  # ROWS [HOLDER]
  local kind r pick="" why
  while IFS=$'\t' read -r kind r; do
    [[ "$kind" == rest ]] || spl_spawn_place_review_row_ok "$r" || continue
    pick="$r"; break
  done < <(jq -r "$(spl_spawn_place_review_row_jq)"' def rev: revrow or rewriterow;
    [.[] | select(.state == "queued")] | any(.[]; ._l != false) as $any
    | map(select((.priority // 3) == 1 and (($any and .counts_by != null and ._l == false) | not))) | sort_by(.enqueued_at // "", .position // 0)
    | (.[] | select(rev and ._l != false) | "review\t\(tojson)"),
      (sort_by(._l == false) | .[0] // empty | "rest\t\(tojson)")' <<<"$1")
  [[ -n "$pick" ]] || return 1
  why="the oldest priority 1 row, no review, takeover or land row can start before it (SPL-8310, SPL-9532)"
  [[ "$kind" == rest ]] || why="the oldest priority 1 review seat, takeover, rewrite or LAND row, before every other priority 1 row (SPL-9532)"
  do_log "INFO priority 1 head: ask $(jq -r '"\(.ask_id[0:8]) (\(.class // "") \(.placement // ""))"' <<<"$pick") is placed first, ahead of the bands (SPL-5524); $why" >&2
  spl_spawn_place_bypass_note "prio1:$(jq -r '.priority_by // ""' <<<"$pick")" "$pick" "${2:-}"
  printf '%s' "$pick"
}

# 3b. LANDERS SKIP THE BAND (SPL-8653; owner HUM-10, t1 26fb2390, msg
# d08fb858, poll bdb504af = Y: "LAND rows (PASS + GO) skip the night class
# band"): the first queued launchable LAND row of ROWS by position, nothing
# when none. A LAND row: its slug is a landrow (spl_spawn_place_review_row_jq),
# or its brief's first heading starts "Lane brief: LAND" or "LAND SPL-" (_d,
# set by spl_spawn_place_mark), any class, among the rows of its own priority
# only (the band passes spl_spawn_place_top; SPL-9674, owner msg a7adc444, ends
# SPL-9110's place before every priority 2 row). It moves code that already passed R7 +
# GO, so holding it behind a band finishes nothing. The band calls it after
# the review-seat pick (a lander waits on no review, but a review seat is the
# step before some other lander) and before the resume pick and the tiers.
# ROWS went through the PRIO-01 hold and the priority barrier: a lander they
# hold is not in ROWS; a reviewed priority 2 or 3 one they let pass
# (spl_spawn_place_land_pass, SPL-9747) goes after the higher rows in line. The
# room hold (no_room: windows, gap, load, cordon) runs before the band: a lander
# never passes it. It counts in no class's share (SPL-9837).
spl_spawn_place_lander() {  # ROWS
  jq -c "$(spl_spawn_place_review_row_jq)"'[.[] | select(.state == "queued" and ._l != false and landrow)]
    | sort_by(.position) | .[0] // empty' <<<"$1"
}

# 3b. THE ONE SLUG RULE of the rows the owner's review flow puts at the head
# (SPL-8926; global CLAUDE.md "Review flow", owner msg 67117faf: "place review
# seats and takeover lanes AHEAD of every new author lane"), as jq defs on a
# queue row:
#   landrow: a LAND row, its slug ends -land, then an optional round digit
#            (-land2), an optional -r<N> and an optional -<hex 7..40> (a land
#            of one sha): -land, -land-r3, -land-fe236be4, -land-r4-ade3f296,
#            -land2-2a44fb5b (SPL-9110); "-land" starts a word, so -island,
#            -landing and -land-review-notes are no LAND rows; or _d (its
#            brief's LAND heading, spl_spawn_place_mark);
#   seatrow: a review seat, its slug ends -reviewer, -r7 (so -tests-r7,
#            do_spl_review_split's two seats), is a standing reviewer seat
#            (hand-<box>-review-standing), or holds -panel-seat (the caller
#            then asks spl_spawn_place_seat_slug, the panel pattern's home);
#   takerow: a takeover lane, its slug ends -takeover, then an optional
#            -r<N> (-takeover, -r3-takeover, -takeover-r2; SPL-9093: 9 of the
#            26 takeover briefs of one box ended in a bare -takeover);
#   revrow:  any of the three;
#   rewriterow: a rewrite lane (-rewrite, -rw, then an optional -<letter> and
#            -r<N>), a review row among priority 1 rows only (SPL-9515,
#            SPL-9532), so it is not in revrow.
# The slug is the placement's part after "<vendor>:".
spl_spawn_place_review_row_jq() {
  printf '%s' 'def rslug: (.placement // "") | sub("^[^:]*:"; "");
    def landrow: ._d == true or (rslug | test("-land[0-9]*(-r[0-9]+)?(-[0-9a-f]{7,40})?$"));
    def seatrow: rslug | test("(-reviewer|-r7)$|^hand-[A-Za-z0-9._-]+-review-standing$|-panel-seat");
    def takerow: rslug | test("-takeover(-r[0-9]+)?$");
    def revrow: landrow or seatrow or takerow;
    def rewriterow: rslug | test("-(rewrite|rw)(-[a-z])?(-r[0-9]+)?$");'
}

# 0 when the revrow ROW is one: a -panel-seat slug that is no land or takeover
# row only when spl_spawn_place_seat_slug calls it a panel seat.
spl_spawn_place_review_row_ok() {  # ROW
  [[ "$(jq -r '.placement // ""' <<<"$1")" != *-panel-seat* ]] ||
    jq -e "$(spl_spawn_place_review_row_jq)"'landrow or takerow' >/dev/null <<<"$1" ||
    spl_spawn_place_seat_slug "$(jq -r '.placement // ""' <<<"$1")"
}

# 3b. REVIEW ROWS FIRST (SPL-8926): the first queued launchable row of ROWS
# that is a review seat, a takeover or a LAND row
# (spl_spawn_place_review_row_jq), by effective priority first, then by
# position, nothing when none. The band passes only the rows of the highest
# priority in line (spl_spawn_place_top), so it goes before the author rows of
# its own priority, never before a higher one (SPL-9674; owner HUM-10, t1
# 6d00fb7f, msg a7adc444). The holds (load, quota, After:,
# cross-vendor, PRIO-01) still apply: a row they keep out is not in ROWS. It needs
# no review-seat GO: in the 17:2xZ queue of 2026-12-21 (all priority 3) the
# R7 seats (-r7, -tests-r7), the takeovers (-takeover-rN) and the lands
# (-land-<sha8>) sat behind six new bug author rows. The band calls it after
# the P1 head, ci, drag, blocker, GO seat and lander picks, before the resume
# pick and the tiers. A -panel-seat candidate is kept only when
# spl_spawn_place_seat_slug calls it a panel seat (not -panel-seat-no-ui-swap).
spl_spawn_place_review_row_pick() {  # ROWS
  local r
  while IFS= read -r r; do
    [[ -n "$r" ]] || continue
    spl_spawn_place_review_row_ok "$r" || continue
    printf '%s' "$r"; return 0
  done < <(jq -c "$(spl_spawn_place_prio_jq) $(spl_spawn_place_review_row_jq)"'
    [.[] | select(.state == "queued" and ._l != false and revrow)] | sort_by(eprio, .position) | .[]' <<<"$1")
  return 0
}

# 3b. The resume ask of a paused lane (spec 150 3.4.1 step 4, row B16c, Q11 =
# B / Q13 = A): the first queued launchable row of ROWS marked _r (its brief's
# Resume-Lane: line) at HEAD's effective priority, nothing when none. ROWS
# went through the priority barrier: a resume ask of a lower priority than
# HEAD never jumps it, and one the barrier holds is not in ROWS. The band
# calls it after the review-seat pick: a tier reads logged review seat ->
# Resume-Lane: -> class-band peers.
spl_spawn_place_resume_pick() {  # HEAD ROWS
  jq -c --argjson hp "$(jq "$(spl_spawn_place_prio_jq) eprio" <<<"$1")" "$(spl_spawn_place_prio_jq)"'
    [.[] | select(.state == "queued" and ._r == true and ._l != false and eprio == $hp)] | sort_by(.position) | .[0] // empty' <<<"$2"
}

# 3b. The tiers of spec 150 section 3.4.1 (row B15b): a priority 2 HEAD
# ("bypass others in the queue", msg d744269f) and a priority 3 HEAD (strict
# queue order, poll 42eb27c6 Q6 = A: "do not bypass the queue") are taken as
# they are, but for a refactor row under its 24 h floor (SPL-9837,
# spl_spawn_place_floor_pick, asked before); prints HEAD and returns 0. A priority 4 or 5 head returns 1: the
# bands pick, only among the rows of its own priority.
spl_spawn_place_band_tier() {  # HEAD
  local p
  p="$(jq -r "$(spl_spawn_place_prio_jq) eprio" <<<"$1")"
  case "$p" in
    2) do_log "INFO priority 2 head: ask $(jq -r '"\(.ask_id[0:8]) (\(.class // "") \(.placement // ""))"' <<<"$1") is placed next, ahead of the bands and priority 3..5 (spec 150 3.4.1)" >&2 ;;
    3) do_log "INFO priority 3 head: ask $(jq -r '"\(.ask_id[0:8]) (\(.class // "") \(.placement // ""), queue position \(.position))"' <<<"$1") is placed in queue order, no band jump (spec 150 3.4.1, Q6 = A)" >&2 ;;
    *) return 1 ;;
  esac
  printf '%s' "$1"
}

# 3b. One bypass log line for a head taken past the bands (spec 153 3.22.8,
# owner msg 8cb6cc7d "You have to keep track for me"): time, ask id, WHY
# (prio1:<priority_by> or drag:<rank_by>), the holder, the summary. Once per
# ask and WHY: a head the launcher holds is picked again every tick.
spl_spawn_place_bypass_note() {  # WHY HEAD HOLDER
  local id f
  id="$(jq -r '.ask_id // ""' <<<"$2")"
  [[ -n "$id" ]] || return 0
  f="$(spool_asks_dir)/bypass.tsv"
  [[ -s "$f" ]] && awk -F'\t' -v a="$id" -v m="$1" '$2 == a && $3 == m { found = 1 } END { exit !found }' "$f" && return 0
  declare -F spl_spawn_share_bypass_record >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-share.func.sh"
  spl_spawn_share_bypass_record "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$id" "$1" "${3:-$(spl_spawn_place_dispatch)}" "$(jq -r '.summary // ""' <<<"$2")" ||
    do_log "WARN the bypass log could not be written for ask ${id:0:8} ($1)" >&2
  return 0
}

# 3b. The first logged review seat of ROWS, nothing when none.
spl_spawn_place_seat() {  # ROWS
  jq -c '.[0] // empty' <<<"$(spl_spawn_place_seats "$1")"
}

# The logged review seats of ROWS by effective priority, then position (SPL-9674:
# so the _pp pass takes the highest first), a JSON array: queued, a seat
# placement (spl_spawn_place_seat_slug: -reviewer, a standing seat since
# SPL-8367, or a panel seat since SPL-6834), on the review-seat GO: either its
# hub row is flagged bypass with flag_msg = the GO, or its ask is in the local
# bypass log on the GO.
# The hub row is the fleet's record (SPL-8596): the enqueue queues such a seat
# as feature + bypass with the GO as flag_msg (SPL-5638) and logs it only in
# the QUEUING box's bypass.tsv, so a placer on another box read none of it and
# left the seat in plain FIFO behind newer lanes (sat's f31c50fe, 2 h+ on
# 2026-12-18). The local log still counts for an older row the hub keeps
# unflagged. A non-review row flagged bypass never matches: the slug filter
# holds it out. The log ids go to jq as a file: the log only grows
# (SPL-4156). jq keeps the -reviewer and -panel-seat candidates; only a
# -panel-seat one is then read by spl_spawn_place_seat_slug.
spl_spawn_place_seats() {  # ROWS
  local f rows r
  f="$(spool_asks_dir)/bypass.tsv"
  [[ -s "$f" ]] || f=/dev/null
  declare -F spl_spawn_q_review_seat_go >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-enqueue.func.sh"
  rows="$(jq -c --arg go "$SPL_SPAWN_REVIEW_SEAT_GO" --slurpfile ids <(awk -F'\t' -v m="$SPL_SPAWN_REVIEW_SEAT_GO" '$3 == m { print $2 }' "$f" | jq -R -s -c 'split("\n") | map(select(length > 0))') \
    "$(spl_spawn_place_prio_jq)"'$ids[0] as $ids | [.[] | select(.state == "queued" and ((.placement // "") | sub("^[^:]*:"; "") | test("-reviewer$|^hand-[A-Za-z0-9._-]+-review-standing$|-panel-seat"))
    and (((.flag // "") == "bypass" and (.flag_msg // "") == $go) or (.ask_id as $a | $ids | index($a))))] | sort_by(eprio, .position)' <<<"$1")" || return 1
  [[ "$rows" == *-panel-seat* ]] || { printf '%s\n' "$rows"; return 0; }
  while IFS= read -r r; do
    if spl_spawn_place_seat_slug "$(jq -r '.placement // ""' <<<"$r")"; then printf '%s\n' "$r"; fi
  done < <(jq -c '.[]' <<<"$rows") | jq -s -c '.'
}

# 2a. May this logged seat pass the weekly hold? Its first "# " heading says review,
# reviewer or R7. The slug alone logs a row by itself (spl_spawn_q_enqueue), so a
# coding lane named -reviewer would pass. All 984 *-reviewer.md briefs on sat say it
# (11-07). "Kind:" cannot be the check: 3 of them carry review, 171 complex_coding.
# This stops a wrong name, not a forged heading: nothing proves a lane only reads.
# A panel seat's brief (slug with -panel-seat, SPL-6834) may say panel or
# panelist instead: of 189 such briefs on sat (2026-11-30) 186 say review, 3
# only panel, e.g. "spec 173 build round plan - the PANEL seat, grok".
spl_spawn_place_seat_pass() {  # BRIEF
  local w='review|reviewer|R7'
  [[ "$(basename "$1" .md)" != *-panel-seat* ]] || w+='|panel|panelist'
  grep -qiE "\b($w)\b" <<<"$(grep -m1 '^# ' "$1" 2>/dev/null)"
}

# 2a. The review seats' own overflow mark (SPL-5686), % of a box's high:
# SPAWN_PLACE_SEAT_OVERFLOW, else cnf env.box.fleet_load.review_seat_overflow_pct.
# Unset (the cnf since SPL-9529: no seat starts over the band): the ordinary
# mark, BOX_PICK_OVERFLOW (200), so a seat passes the lane-cap and free-capacity
# holds (SPL-7641, SPL-9429) but no overflow hold. Not a whole number above BOX_PICK_OVERFLOW (200):
# returns 1 with one WARN, so a typo never lowers the mark for a seat.
spl_spawn_place_seat_overflow() {
  local v="${SPAWN_PLACE_SEAT_OVERFLOW-}" cnf="${SPAWN_PLACE_CNF:-$APP_PATH/csi-spl-cnf/csi-spl/all.env.yaml}"
  [[ -n "$v" || ! -r "$cnf" ]] || v="$(yq -r '.env.box.fleet_load.review_seat_overflow_pct // ""' "$cnf" 2>/dev/null)"
  [[ -n "$v" ]] || { printf '%s' "${BOX_PICK_OVERFLOW:-200}"; return 0; }
  [[ "$v" =~ ^[0-9]+$ ]] && (( v > ${BOX_PICK_OVERFLOW:-200} )) && { printf '%s' "$v"; return 0; }
  do_log "WARN the review seats' overflow mark '$v' is not a whole % above the overflow mark ${BOX_PICK_OVERFLOW:-200}: no pass" >&2
  return 1
}

# 2a. May the logged review seat PLACEMENT (<vendor>:<slug>) pass the hold WHY
# (spl_spawn_place_no_room)? Only the load pick's CPU overflow, per-core lane
# cap or free-capacity hold (SPL-8333: review seats keep their bypass of the
# room floors), only a seat whose brief's heading says review
# (spl_spawn_place_seat_pass), only when a box has room at the seats' own mark. Prints that box or pick, returns 0.
# ONE RULE (SPL-6617): the box judged here is the box the launch goes to. A
# seat with a launch box (BOX: the row's _b, set by a pin fall-over; else the
# placement's hand-pinned box) is judged on that box at the seats' mark, as
# spl_spawn_place_pin_hold judges it, and falls over the same way
# (spl_spawn_place_pin_fallover); spl_spawn_place_take launches it on the box
# printed here; only the overflow hold falls over: a launch box held for any
# other reason (weekly, DISK, CORDONED, DEGRADED, RECOVERING, AT CAP) holds the
# seat (R7 W2). Only a seat with no launch box is judged by the fleet pick, and
# its launch re-runs that pick with the same BOX_PICK_OVERFLOW and
# BOX_PICK_REVIEW_SEAT. Before, a pinned seat passed on the fleet pick (another
# box) and launched on its pin (sat): ask adf2ed26. A seat that launches as
# agy passes on the fleet pick only when that box's agy is in
# (spl_spawn_place_agy_not_in, SPL-7232: a-598 passed onto the main box, its
# agy out).
spl_spawn_place_seat_past() {  # PLACEMENT WHY [BOX]
  local brief ovf pick why box="${3:-}" vendor=""
  spl_spawn_place_seat_hold "$2" || return 1
  spl_spawn_place_brief_r "${1#*:}"; brief="$REPLY"
  [[ -n "$brief" ]] && spl_spawn_place_seat_pass "$brief" || return 1
  ovf="$(spl_spawn_place_seat_overflow)" || return 1
  [[ -n "$box" ]] || box="$(spl_spawn_place_slug "${1#*:}" | sed -n 1p)"
  if [[ -n "$box" ]]; then
    [[ "$1" != *:* ]] || vendor="${1%%:*}"
    why="$(spl_spawn_place_pin_seat_full "$box" "$vendor" "$ovf")" || { printf '%s' "$box"; return 0; }
    [[ "$why" == *"past its overflow mark"* ]] || return 1
    spl_spawn_place_pin_fallover "$vendor" "$box" "$ovf" "${1#*:}"
    return
  fi
  pick="$(BOX_PICK_OVERFLOW="$ovf" BOX_PICK_REVIEW_SEAT=1 spl_spawn_place_pick)"
  [[ -n "$pick" && "$pick" != hold* ]] || return 1
  why="$(spl_spawn_place_agy_not_in "${1%%:*}" "${pick%% *}" "${1#*:}")"
  [[ -z "$why" ]] || { do_log "INFO no review-seat pass on ${pick%% *} for an agy seat: $why" >&2; return 1; }
  printf '%s' "$pick"
}

# 0 = the hold WHY is one a review seat may pass: the load pick's overflow,
# lane-cap or free-capacity hold; not the gap, the window ceiling, a cordon.
spl_spawn_place_seat_hold() {  # WHY
  [[ "$1" == "the fleet load target says hold"*"overflow mark"* || "$1" == "the fleet load target says hold"*"lane cap"* \
    || "$1" == "the fleet load target says hold"*"has free capacity"* ]]
}

# 2e. Prints why BOX takes no logged review seat of VENDOR now, at the seats'
# mark OVF (spl_spawn_place_pin_full), and returns 0; 1 = it has room. The
# pick runs as spl_spawn_place_pin_hold runs it: BOX_PICK_KIND and
# BOX_PICK_REVIEW_SEAT=1, but not for agy (spl_spawn_place_agy_box_hold judges
# its quota). PICK_OUT: do_spl_box_pick's output when the caller read it.
spl_spawn_place_pin_seat_full() {  # BOX VENDOR OVF [PICK_OUT]
  local kind="$2" seat=1 out="${4-}"
  [[ "$kind" != agy ]] || kind=""
  [[ -n "$out" ]] || out="$(BOX_PICK_KIND="$kind" BOX_PICK_REVIEW_SEAT="$seat" spl_spawn_place_pick_out)"
  BOX_PICK_OVERFLOW="$3" spl_spawn_place_pin_full "$1" "$out"
}

# 2e. The box a logged review seat of VENDOR, pinned to BOX past the seats'
# mark OVF, falls over to (SPL-6617): the fleet pick at that mark
# (BOX_PICK_OVERFLOW=OVF, BOX_PICK_REVIEW_SEAT=1) with BOX_PICK_KIND=VENDOR, so
# a box measured without the vendor's CLI is never picked. Prints the box,
# returns 0; returns 1 when the pick holds, finds no box with the CLI, names
# BOX itself, or VENDOR is empty. The brief is not copied: the launch reads it
# on this box and spawn-remote.sh carries its text to SPAWN_BOX, as for every
# remote placement. A seat that launches as agy (VENDOR agy, or mistral whose
# swap for SLUG's brief is agy) never falls over to a box whose agy is not in
# (spl_spawn_place_agy_state: out, or steer on a closed lane's blocker): it
# returns 1 and the seat holds on its pin (SPL-6681). do_spl_box_pick does not
# judge agy quota; before, a-761 and a-822 fell over to the main box, its agy out until
# 12-03, once a-761's blocker was closed and it read steer. A seat whose brief
# keeps it on its box (spl_spawn_place_pin_stays, SPL-7239) never falls over.
spl_spawn_place_pin_fallover() {  # VENDOR BOX OVF [SLUG]
  local pick st
  [[ -n "$1" && -z "${SPAWN_PLACE_ONLY_BOX:-}" ]] || return 1  # a home placer: no other box (SPL-8809)
  st="$(spl_spawn_place_pin_stays "${4:-}" "$1")"
  [[ -z "$st" ]] || { do_log "INFO no fall-over from $2 for a review seat: $st, so it holds on its pin" >&2; return 1; }
  pick="$(BOX_PICK_KIND="$1" BOX_PICK_REVIEW_SEAT=1 BOX_PICK_OVERFLOW="$3" spl_spawn_place_pick)"
  pick="${pick%% *}"
  [[ "$pick" =~ ^[a-z0-9][a-z0-9-]*$ && "$pick" != hold && "$pick" != nokind && "$pick" != "$2" ]] || return 1
  st="$(spl_spawn_place_agy_not_in "$1" "$pick" "${4:-}")"
  [[ -z "$st" ]] || { do_log "INFO no fall-over from $2 to $pick for an agy seat: $st" >&2; return 1; }
  printf '%s' "$pick"
}

# Why BOX takes no row of VENDOR that launches as agy (VENDOR agy, or mistral
# whose swap for SLUG's brief is agy): its line of spl_spawn_place_agy_state
# when not in (out, steer, no login). Nothing for any other row or an in box.
spl_spawn_place_agy_not_in() {  # VENDOR BOX [SLUG]
  [[ "$1" == agy || ( "$1" == mistral && -n "${3:-}" && "$(spl_spawn_place_swap mistral "$(spl_spawn_place_brief "$3")" | cut -f1)" == agy ) ]] || return 0
  awk -F'\t' -v b="$2" '$1 == b && $2 != "in" { print $3; exit }' <<<"$(spl_spawn_place_agy_state)"
}

# 2e. Why the review seat SLUG never falls over from its pin (SPL-7239), else
# nothing: its brief restricts its box (a line-start "Box: <box> ONLY", any
# case) or is under the data rule (spl_spawn_place_data_rule: Kind: secret,
# Data: secret, Data rule:). Before, c-433 fell over from its box on 12-03
# though its brief said "Box: <box> ONLY" and Kind: secret (ask ad96ff71).
# A "Box-only: <box>" line (spl_spawn_place_box_only_r) keeps it too, and so
# does a hosted workspace for a seat of VENDOR agy (SPL-10382).
spl_spawn_place_pin_stays() {  # SLUG [VENDOR]
  local brief dr w
  [[ -n "$1" ]] || return 0
  spl_spawn_place_box_only_r "$1"
  [[ -z "$REPLY" ]] || { printf 'its brief says "Box-only: %s"' "$REPLY"; return 0; }
  spl_spawn_place_brief_r "$1"; brief="$REPLY"
  [[ -n "$brief" && -r "$brief" ]] || return 0
  if grep -qiE '^[-*_ ]*Box:[*_ ]*[a-z0-9][a-z0-9.-]*[*_ ]+only\b' "$brief"; then
    printf 'its brief says "%s"' "$(grep -m1 -oiE 'Box:[*_ ]*[a-z0-9][a-z0-9.-]*[*_ ]+only' "$brief")"
    return 0
  fi
  if [[ "${2:-}" == agy ]] && w="$(spl_spawn_place_ws_of "$brief")" && [[ -n "$w" && "$(spl_spawn_place_ws_box "$w")" != ours ]]; then
    printf 'that box hosts its workspace (SPL-10382)'; return 0
  fi
  declare -F spl_lane_mix_brief_kind >/dev/null || source "$PROJ_PATH/src/bash/run/spl-lane-mix.func.sh"
  dr="$(spl_spawn_place_data_rule "$brief" "$(spl_lane_mix_brief_kind "$brief")")"
  [[ -z "$dr" ]] || printf 'its brief is under the data rule (%s)' "$dr"
}

# SPL-10169 (spec 157 4.25): REPLY = the box the "Box-only: <box>" line of
# SLUG's brief names, in lower case; "" without a line. Lines that name several
# boxes give them all, and a line with no box id gives "?", so neither equals a
# pin. Builtins only: spl_spawn_place_pin_hold calls it per pinned row.
spl_spawn_place_box_only_r() {  # SLUG
  local l b only="" PIN_SLUG PIN_KNOWN
  spl_spawn_place_brief_r "$1"
  [[ -n "$REPLY" && -r "$REPLY" ]] || { REPLY=""; return 0; }
  while IFS= read -r l || [[ -n "$l" ]]; do
    l="${l,,}"
    [[ "$l" == *box-only*:* && "$l" =~ ^[-*_\ ]*box-only[*_\ ]*:[*_\`[:space:]]*(.*)$ ]] || continue
    b="${BASH_REMATCH[1]}"
    if [[ "$b" =~ ^([a-z0-9][a-z0-9-]*)([*_\`\([:space:]]|$) ]]; then b="${BASH_REMATCH[1]}"; else b="?"; fi
    [[ " $only " == *" $b "* ]] || only+="${only:+ }$b"
  done <"$REPLY"
  REPLY="$only"
}

# SPL-10169: why the row SLUG, whose brief has a "Box-only:" line, does not
# start on BOX now (0): the line names another box, or BOX has no BOX line in
# PICK_OUT (it sent no load sample). Its "no reply from" is the silent box
# class, so a priority 1 row held for it holds no other row. 1 = it may start,
# or its brief has no such line.
spl_spawn_place_box_only_why() {  # SLUG BOX PICK_OUT
  local REPLY
  spl_spawn_place_box_only_r "$1"
  [[ -n "$REPLY" ]] || return 1
  if [[ "$REPLY" != "$2" ]]; then printf 'its brief says "Box-only: %s", not %s' "$REPLY" "${2:-no box}"
  elif ! grep -qE "^BOX $2 " <<<"$3"; then printf 'no reply from %s: the box pick has no BOX line for it, and its brief says "Box-only: %s", so the row waits for it' "$2" "$2"
  else return 1; fi
}

# SPL-10170: the last step of a run on the box of the dispatch lease. When the
# hub's reason of a row it read says its only box is off, do_spl_box_off_notice
# starts, detached: a slow or failed note holds no tick. A test starts nothing
# but its own SPAWN_BOX_OFF_CMD.
spl_spawn_place_box_off_start() {
  local to log="$SPOOL_ROOT/dispatch/box-off-notice.log"
  grep -qE '"hold_reason":"pinned to [a-z0-9-]+: no reply from [^"]*\\"Box-only: ' <<<"${SPAWN_PLACE_SEEN:-}" || return 0
  to="$(spl_spawn_place_dispatch)"
  [[ -n "$to" && "${to##*@}" == "$ASKS_BOX" ]] || return 0
  if [[ -n "${SPAWN_BOX_OFF_CMD:-}" ]]; then "$SPAWN_BOX_OFF_CMD"; return 0; fi
  [[ "${SPOOL_TEST:-}" != 1 ]] || return 0
  [[ "$(stat -c %s "$log" 2>/dev/null || echo 0)" -lt 1048576 ]] || mv -f "$log" "$log.1"
  spl_desk_detach "$log" env DRY_RUN=0 "$PROJ_PATH/run" -a do_spl_box_off_notice
}

# 2a. Under the hold WHY, take the first logged review seat of ROWS when it may
# pass (spl_spawn_place_seat_past); every other row holds. 1 = nothing taken.
# A seat with a launch box (its _b, else its pin) launches on the box
# spl_spawn_place_seat_past judged, carried as its _b (SPL-6617).
spl_spawn_place_seat_take() {  # HOLDER ROWS WHY
  local seat pick box
  seat="$(spl_spawn_place_seat "$2")"
  [[ -n "$seat" ]] || return 1
  box="$(jq -r '._b // ""' <<<"$seat")"
  [[ -n "$box" ]] || box="$(spl_spawn_place_slug "$(jq -r '.placement // "" | sub("^[^:]*:"; "")' <<<"$seat")" | sed -n 1p)"
  pick="$(spl_spawn_place_seat_past "$(jq -r '.placement' <<<"$seat")" "$3" "$box")" || return 1
  [[ -z "$box" ]] || seat="$(jq -c --arg b "$pick" '._b = $b' <<<"$seat")"
  local what="CPU overflow"
  [[ "$3" == *"lane cap"* && "$3" != *"overflow mark"* ]] && what="lane cap"
  [[ "$3" == *"has free capacity"* ]] && what="no free capacity"
  do_log "INFO review seat past the $what hold: ask $(jq -r '.ask_id[0:8]' <<<"$seat") launches on the review seats' overflow mark $(spl_spawn_place_seat_overflow)% (pick $pick); every other row holds: $3$(jq -r 'if ._pp then "; it passes priority-1 row(s) \(._pp), no box has room for them (SPL-9429)" else "" end' <<<"$seat")"
  spl_spawn_place_take "$1" "$(jq -c 'del(._l, ._h, ._k, ._r, ._d, ._pp)' <<<"$seat")" || :
  return 0
}

# 2a. The class of a hold line WHY, from a fixed list: the one part of a hold
# the #alerts post may carry (a hold line can name a slug, a brief or a box).
# The class also sets the minutes (spl_spawn_place_alarm_min_r), so a line no
# pattern knows alarms as "other". The first match wins: a line that quotes
# another (PRIO-01 first, a full box and the pick without it, a list of boxes)
# comes before the one it quotes. A new hold line needs its case in
# spl-spawn-place-hold-class.tst.sh, which feeds the lines as the code writes them.
spl_spawn_place_hold_class() {  # WHY
  case "$1" in
    "held: waiting on "*|"on "*": held: waiting on "*) echo "After: prerequisite" ;;
    "PRIO-01 first: "*|"it stays off "*" goes first "*) echo "PRIO-01 first" ;;  # before the rest, its line names slugs; the 2nd: SPL-9956
    "topic "*" paused by "*) echo "paused" ;;
    "work window "*": placed from the window's end"*) echo "work window, no opening" ;;  # SPL-10344: no next edge known
    "work window "*) echo "work window" ;;
    "held: its brief"*) echo "brief not readable" ;;
    "workspace agy: "*) echo "workspace box rule" ;;  # SPL-10382
    "this box is full: "*) echo "window ceiling" ;;
    "its start failed on "*) echo "failed start" ;;
    *"no reply from"*|"it goes to "*" has not answered"*) echo "silent box" ;;
    *"no box to start"*|*"agy program"*|*"no "[a-z]*" CLI"*) echo "vendor CLI missing" ;;
    *"it was queued on"*) echo "brief on another box" ;;
    *"agy "*quota*) echo "agy quota" ;;
    *" weekly "*) echo "weekly quota" ;;  # with its spaces: a slug may hold the word
    *CORDONED*) echo "box cordoned" ;;
    *" is draining "*) echo "box draining" ;;  # SPL-10341
    *"could not read the lane map"*) echo "lane map unread" ;;
    *"never runs on"*|*"WORKSPACE "*" never runs here"*|*"its brief is kept off "*) echo "workspace box rule" ;;
    *"HW THROTTLE"*) echo "hardware load" ;;
    *"per-box limits"*|*": box "*" MEM "*|*": box "*" LIMITS "*|*"takes none: MEM "*|*"takes none: LIMITS "*) echo "box limits" ;;
    *"agent windows "[0-9]*|*"WINDOWS at the ceiling"*|*"AGENTS "*">= the ceiling"*|*"its sample names "*"the ceiling is"*) echo "window ceiling" ;;
    *"disk headroom"*|*DISK*) echo "disk" ;;
    *DEGRADED*|*RECOVERING*|*"recovering hold"*) echo "box health" ;;
    *"has free capacity"*|*"NO ROOM ("*|*" in flight to "*) echo "no free capacity" ;;
    *"overflow mark"*|*"load mark"*|*"over its high mark"*|*"not under its load band"*) echo "CPU overflow" ;;
    *"lane cap"*|*"AT LANE CAP"*) echo "lane cap" ;;
    *"CI-busy"*|*", AT CAP"*) echo "CI cap" ;;
    *) echo "other" ;;
  esac
}

# 2a. What the logged review seat PLACEMENT (<vendor>:<slug>) is, in words, for
# its #alerts line (owner HUM-10, msgs b8f1b546 and c97d462d, SPL-6219: "what
# is the issue, which reviewers, what is the thing"): the issue it reviews (its
# brief's `Issue:` key) and the thing (the brief's first "# " heading, without
# "Lane brief: ", at most 160 characters), the seat's vendor (the placement's),
# and the author lane when a line-start `Author:` names one. A brief this box
# cannot read gives "brief not on this box", never an empty field. With POST (the
# text goes to #alerts, which readers from outside see) a private job
# (spl_spawn_place_brief_private) is its issue key, "a private job" and the
# vendor: no heading, no author (SPL-10206).
spl_spawn_place_seat_what() {  # PLACEMENT [POST]
  local brief key head author="" out
  [[ -n "${SPOOL_AGENT_ID_NEW_RX:-}" ]] || source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/spool-env.inc.sh"
  spl_spawn_place_brief_r "${1#*:}"; brief="$REPLY"
  if [[ -z "$brief" || ! -r "$brief" ]]; then
    out="reviews: brief not on this box"
  else
    key="$(grep -m1 -E '^Issue:' "$brief" | grep -oE '\b[A-Z][A-Z0-9]*-[0-9]+\b' | sed -n 1p)"
    if [[ -n "${2:-}" ]] && spl_spawn_place_brief_private "$brief"; then
      printf 'reviews: %s, a private job; seat: %s' "${key:-no Issue: line}" "${1%%:*}"
      return 0
    fi
    head="$(grep -m1 '^# ' "$brief" | sed -E 's/^# +//; s/^Lane brief: *//')"
    (( ${#head} <= 160 )) || head="${head:0:157}..."
    out="reviews: ${key:-no Issue: line}${head:+ \"$head\"}"
    author="$(grep -m1 -iE '^Author:' "$brief" | grep -oE "\b${SPOOL_AGENT_ID_NEW_RX}(@[A-Za-z0-9._-]+)?" | sed -n 1p)"
  fi
  out+="; seat: ${1%%:*}"
  [[ -z "$author" ]] || out+="; author: $author"
  printf '%s' "$out"
}

# 2a. 0 = the heading of BRIEF may not stand in a post of t1 (SPL-10206: on
# 2026-12-30 an alert showed the title of another workspace's job). Public is
# only a brief whose header lines say so: a Kind: line and none of them secret,
# no data-rule marker, t1 the one workspace it names (its Channel: and
# Workspace: lines, spl_brief_workspaces, and the word before and the bracket
# after every id or key), only SPL- keys on its Issue: and Epic: lines.
# Anything else is private: an unreadable brief too, and a helper, its source file
# or a grep that is missing or fails (a grep's "no match", rc 1, is an answer).
spl_spawn_place_brief_private() {  # BRIEF
  local kinds bad named id='([0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}|SPL-[0-9]+)'
  [[ -n "${1:-}" && -r "$1" ]] || return 0
  declare -F spl_brief_workspaces >/dev/null || source "$PROJ_PATH/lib/bash/funcs/spl-box-limits.func.sh" || return 0
  kinds="$(grep -iE '^[-*_ ]*Kind[*_ ]*:' "$1")" || return 0
  bad="$(
    set -o pipefail
    spl_spawn_place_grep -iE ':[*_` ]*secret' <<<"$kinds" || exit 1
    spl_spawn_place_data_rule "$1" "" || exit 1
    spl_spawn_place_grep -iE '^[*]{0,2}(Channel|Workspace)[*]{0,2}:' "$1" | spl_spawn_place_grep -vE ':[*` ]*t1([^A-Za-z0-9-]|$)' || exit 1
    spl_spawn_place_grep -E '^[*]{0,2}(Issue|Epic)[*]{0,2}:' "$1" | spl_spawn_place_grep -oE '\b[A-Z][A-Z0-9]*-[0-9]+\b' | spl_spawn_place_grep -v '^SPL-'
  )" || return 0
  [[ -z "$bad" ]] || return 0
  named="$(
    # under pipefail its rc is its last line's match: 1 on an ordinary brief
    set +o pipefail; spl_brief_workspaces "$1" || exit 1
    set -o pipefail
    ids="$(spl_spawn_place_grep -E '^[*]{0,2}(Topic|Discussion|Ask-Topic|Issue|Epic)[*]{0,2}:' "$1")" || exit 1
    spl_spawn_place_grep -oE "[a-z0-9-]+[[:space:]]+\`?$id" <<<"$ids" | sed -E 's/[[:space:]].*//' || exit 1
    spl_spawn_place_grep -oE "$id\`?[[:space:]]+\((owner[[:space:]]+[A-Za-z0-9-]+,[[:space:]]+)?((prd|dev)[[:space:]]+)?[a-z0-9][a-z0-9-]*" <<<"$ids" | sed -E 's/.*[( ]//'
  )" || return 0
  [[ "$(sort -u <<<"$named")" != t1 ]]
}

# grep, but "no match" (rc 1) is rc 0: any other rc is a grep that failed.
spl_spawn_place_grep() { grep "$@" || (( $? == 1 )); }

# 2a. The alarm times (SPL-9930, spec 157 4.2a part 1), minutes, from cnf
# env.box.seat_alarm into SPAWN_PLACE_ALARM_MIN[<key>]; the defaults are here
# only. No whole number: one WARN, that key's default.
spl_spawn_place_alarm_cnf() {
  local cnf="${SPAWN_PLACE_CNF:-$APP_PATH/csi-spl-cnf/csi-spl/all.env.yaml}" j="" kv k v
  declare -gA SPAWN_PLACE_ALARM_MIN=()
  [[ ! -r "$cnf" ]] || j="$(yq -r '.env.box.seat_alarm // {} | to_entries | .[] | .key + "=" + (.value | tostring)' "$cnf" 2>/dev/null)"
  for kv in p1_stuck_min=15 capacity_min=60 quota_min=30 other_min=30; do
    k="${kv%=*}"; v="$(sed -n "s/^$k=//p" <<<"$j")"
    [[ "${v:=${kv#*=}}" =~ ^(0|[1-9][0-9]{0,4})$ ]] ||
      { do_log "WARN env.box.seat_alarm.$k '$v' is not a whole number of minutes: ${kv#*=}" >&2; v="${kv#*=}"; }
    SPAWN_PLACE_ALARM_MIN[$k]="$v"
  done
}

# 2a. REPLY = the minutes (a priority 1 row: in line; a review seat: held,
# spl_spawn_place_seat_held_r) after which a hold of class CLS alarms, "" =
# never: the queue's order, a pause, an After: line (its own alarm, 4.2), a
# work window that opens again by itself (SPL-10344: on 2027-01-01 three
# refactoring reviews waiting for their 19:00Z window raised "cannot start and
# need somebody to act"). A work window with no next opening ("work window, no
# opening": its WAIT line says "placed from the window's end") still alarms,
# after the time of the other classes. A work window table that cannot be read
# holds no row (spl_ww_state, fail-open), so it writes no work window line.
# KEY: the time of every class but capacity (p1_stuck_min for a priority 1 row).
spl_spawn_place_alarm_min_r() {  # CLS [KEY]
  case "$1" in
    "PRIO-01 first"|paused|"After: prerequisite"|"work window") REPLY="" ;;
    "CPU overflow"|"lane cap"|"no free capacity"|"window ceiling"|"CI cap"|"box limits"|"hardware load") REPLY="${SPAWN_PLACE_ALARM_MIN[capacity_min]}" ;;
    "agy quota"|"weekly quota") REPLY="${SPAWN_PLACE_ALARM_MIN[${2:-quota_min}]}" ;;
    *) REPLY="${SPAWN_PLACE_ALARM_MIN[${2:-other_min}]}" ;;
  esac
}

# 2a. 0 = another allowed vendor can take the review seat PLACEMENT, held on the
# quota line WHY: one of its review order (spl_spawn_place_review_pick) but the
# vendor WHY names, else the seat's own. A brief not readable here: 0.
spl_spawn_place_quota_other() {  # PLACEMENT WHY
  local brief skip="${1%%:*}"
  spl_spawn_place_brief_r "${1#*:}"; brief="$REPLY"
  [[ -n "$brief" && -r "$brief" ]] || return 0
  [[ ! "$2" =~ ([a-z]+)\ weekly\  ]] || skip="${BASH_REMATCH[1]}"
  spl_spawn_place_pin_r "${1#*:}"
  spl_spawn_place_review_pick "$brief" "$skip" "$REPLY" >/dev/null
}

# 2a. Sends the alarm TEXT as a note (SPL-10365: the hub files an unanswered
# blocker as an issue) to the dispatch lease holder (none: HOLDER) and POST to
# #alerts as an alert of KIND (spec 175 3.5). 1 = neither channel took it.
spl_spawn_place_alarm_send() {  # HOLDER TEXT POST KIND
  local to out ok=1
  to="$(spl_spawn_place_dispatch)"
  spl_spawn_q_send "$1" "${to:-$1}" note spawn-queue "$2" && ok=0
  if out="$(spl_asks_alert_post "${1%@*}" "$3" "$4" 6>&-)"; then ok=0; else do_log "WARN the review-seat alarm did not post in #alerts: ${out:0:200}"; fi
  (( ok == 0 )) || do_log "WARN the review-seat alarm reached nobody: retried next tick"
  return "$ok"
}

# 2a. REPLY = why the queued priority 1 row ID (PLACEMENT) cannot start, "" when
# it can or nobody has to act; ALARM_CLS = its class, from a fixed list. The
# cause is this tick's of the PRIO-01 rule (spl_spawn_q_p1_r), else this box's
# own hold line, but for a room hold and one the rule reads as startable.
spl_spawn_place_p1_cause_r() {  # ID PLACEMENT
  local l why=""
  ALARM_CLS="" REPLY=""
  while IFS= read -r l; do
    [[ "$l" != "${1:0:8} (${2:-no placement}): "* ]] || why="${l#"${1:0:8} (${2:-no placement}): "}"
  done <<<"${SPL_SPAWN_P1_STUCK:-}"
  case "$why" in
    "held on "*|"topic "*" paused by "*) return 0 ;;
    "") why="$(spl_spawn_place_wait_why "$1")"
      case "$why" in ""|"no room: "*|"home placer: "*|"work window "*) return 0 ;; esac
      [[ -z "$(spl_spawn_q_p1_hold_class "$why")" ]] || return 0
      ALARM_CLS="$(spl_spawn_place_hold_class "$why")" ;;
    "work window "*) ALARM_CLS="$(spl_spawn_place_hold_class "$why")" ;;
    "nobody can launch it"*) ALARM_CLS="no placement or brief" ;;
    "its brief "*) ALARM_CLS="brief not readable" ;;
    *) ALARM_CLS="${why%%: *}" ;;  # spl_spawn_q_p1_hold_r: "<class>: <why>"
  esac
  REPLY="$why"
}

# 2a. 0 = the hold WHY is a cordon of one box that the box pick no longer shows:
# it ended after the last tick wrote the line, and this tick drops it.
spl_spawn_place_cordon_over() {  # WHY
  local REPLY
  [[ "$1" == *CORDONED* ]] || return 1
  declare -F spl_box_hold_box_r >/dev/null || source "$PROJ_PATH/src/bash/run/spl-box-cordon.func.sh"
  spl_box_hold_box_r "$1"
  [[ -n "$REPLY" ]] && awk -v b="$REPLY" '$1 == "BOX" && $2 == b { f = 1; if (/CORDONED/) c = 1 } END { exit !(f && !c) }' <<<"$(spl_spawn_place_pick_out)"
}

# 2a. A PRIORITY 1 ROW THAT CANNOT START (SPL-9930, spec 157 4.2a; HUM-10, t1
# d6d26697): one alarm per ask names the row and its cause, whether or not a
# review seat waits behind it, outside the gap between seat alarms. The #alerts
# post never carries the slug or the hold line (as below).
spl_spawn_place_p1_alarm() {  # HOLDER MARKED_ROWS SEEN_FILE
  local id place min why what lines="" plines="" fired=() REPLY ALARM_CLS
  while IFS=$'\x1f' read -r id place min; do
    spl_spawn_place_p1_cause_r "$id" "$place"
    why="$REPLY"
    [[ -n "$why" ]] || continue
    spl_spawn_place_alarm_min_r "$ALARM_CLS" p1_stuck_min
    [[ -n "$REPLY" ]] && (( min >= REPLY )) || continue
    ! spl_spawn_place_cordon_over "$why" || continue
    what="$(spl_spawn_place_seat_what "$place")"
    lines+=$'\n'"- ask ${id:0:8} (${place:-no placement}), $min min in line, cannot start: $why; ${what/#reviews: /row: }"
    what="$(spl_spawn_place_seat_what "$place" post)"; what="${what/#reviews: /row: }"
    plines+=$'\n'"- ask ${id:0:8}, $min min in line, cannot start: $ALARM_CLS; $what"
    fired+=("$id")
  done < <(jq -r --rawfile seen "$3" "$(spl_spawn_place_prio_jq)"' ($seen | split("\n")) as $d
    | .[] | select(.state == "queued" and eprio == 1 and (.ask_id as $a | $d | index($a) | not))
    | [.ask_id, .placement // "", ((.wait_s // 0) / 60 | floor)] | join("\u001f")' <<<"$2")
  (( ${#fired[@]} > 0 )) || return 0
  what="**SPAWN QUEUE: ${#fired[@]} priority 1 row(s) cannot start and need somebody to act.**"
  spl_spawn_place_alarm_send "$1" "$what$lines"$'\n\n'"The queue: \`./run -a do_spl_spawn_queue\`." \
    "$what$plines"$'\n\n'"The dispatch lease holder has the row and the whole cause in a blocker." p1-row-stuck || return 0
  printf '%s\n' "${fired[@]}" >>"$3"
  do_log "ALERT priority 1 row(s) cannot start:$(tr '\n' ' ' <<<"$lines")"
}

# 2a. REPLY = the minutes the review seat ASK_ID has been held, this tick included
# (SPL-10058; before, the alarm counted its time in line, so on 2026-12-30 a
# 4 min cordon alarmed for 12 seats at once). <asks dir>/.place.seat-held has
# "<ask_id>\t<since>\t<last tick>"; this tick's line goes to SEAT_HELD, the
# caller's, and a seat with none there is no longer held. Another reason or
# class goes on counting. LIM "" = a hold that never alarms (the queue's order,
# a pause, an After: line): its time does not count, and what was counted
# before it stays. No line, one of the future or one with no tick for
# SPAWN_PLACE_SEAT_HELD_GAP_MIN (30; the lease was on another box): from now.
spl_spawn_place_seat_held_r() {  # ASK_ID LIM
  local now since="" last="" n='^[1-9][0-9]{0,11}$'
  printf -v now '%(%s)T' -1
  IFS=$'\t' read -r _ since last < <(grep -m1 "^$1"$'\t' "$(spool_asks_dir)/.place.seat-held" 2>/dev/null)
  [[ "$since" =~ $n && "$last" =~ $n ]] && (( since <= last && last <= now && now - last <= ${SPAWN_PLACE_SEAT_HELD_GAP_MIN:-30} * 60 )) || since="$now" last="$now"
  [[ -n "$2" ]] || since=$(( since + now - last ))
  SEAT_HELD+="$1"$'\t'"$since"$'\t'"$now"$'\n'
  REPLY=$(( (now - since) / 60 ))
}

# 2a. A logged review seat under a hold: on 11-06 three R7 seats waited 320-406
# min under the weekly hold and their authors sat on written work (spec 146,
# what-broke-20261106 3.2). A seat a hold stops alarms ONCE per ask, when it has
# been held (spl_spawn_place_seat_held_r, SPL-10058; not only in line) for its hold
# class's minutes (spl_spawn_place_alarm_min_r, SPL-9930): one blocker to the dispatch lease
# holder (none: HOLDER), one #alerts post. A seat behind a priority 1 row
# (PRIO-01 first) never does; a priority 1 row that cannot start has its own
# alarm (spl_spawn_place_p1_alarm). A quota hold does only when another vendor
# can take the review (spl_spawn_place_quota_other).
# The post is ask id8, minutes, count, the hold's class and what the seat is
# (spl_spawn_place_seat_what POST: issue key, brief heading, vendor, author;
# SPL-6219; of a private job no heading and no author, SPL-10206),
# never the slug or the hold line: a hold line can hold the slug, a brief path or a
# box (spl_spawn_place_away_hold, _pin_hold), and every human of the tenant reads
# #alerts.
# The hold is its .place.wait line (a launcher HOLD, a pin, agy out, a brief on
# another box), else the room check without its gap: the gap is a pace, no hold.
# Time in line alone is no alarm: 209 of 412 logged seats since 10-31 took 30 min
# or more from log to close (journal updated_at, an upper bound). Nor is a seat
# its After: line holds (spl_spawn_after_held): that hold is intended, e.g. a
# review row waiting on its GO (R7 c-434 N1 of SPL-5874). At most one
# alarm per SPAWN_PLACE_SEAT_ALARM_GAP_MIN; a seat due meanwhile goes in the next.
# Neither channel took it: retried next tick. Never stops the tick.
# A tick inside that gap still counts each seat's hold.
spl_spawn_place_seat_alarm() {  # HOLDER MARKED_ROWS
  local d f gap=$(( ${SPAWN_PLACE_SEAT_ALARM_GAP_MIN:-30} * 60 )) id place min held bar why room="" text post tail lines="" plines="" fired=() what cls lim gap_over="" SEAT_HELD=""
  d="$(spool_asks_dir)"; f="$d/.place.seat-alarm"
  spl_spawn_place_alarm_cnf
  [[ -e "$f" ]] || : >"$f"
  grep -xF -f <(jq -r '.[].ask_id' <<<"$2") "$f" 2>/dev/null | sort -u >"$f.$$"; mv -f "$f.$$" "$f"
  spl_spawn_place_p1_alarm "$1" "$2" "$f"
  (( $(date +%s) - $(stat -c %Y "$f.last" 2>/dev/null || echo 0) < gap )) || gap_over=1
  while IFS=$'\t' read -r id place min bar; do
    if [[ "$bar" == true ]] || spl_spawn_after_held "$place"; then spl_spawn_place_seat_held_r "$id" ""; continue; fi
    why="$(spl_spawn_place_wait_why "$id")"
    [[ "$why" != "no room: "* ]] || why=""  # the room hold's own line (gap 4): judged afresh, without the gap
    if [[ -z "$why" ]]; then
      [[ -n "$room" ]] || room="$(SPAWN_PLACE_GAP_MIN=0 spl_spawn_place_no_room)" || room="-"
      if [[ "$room" == - ]] || spl_spawn_place_seat_past "$place" "$room" >/dev/null; then
        # it could start: the hold ends, but for a silent box's or a failed
        # start's next try, which has no hold line: counted on, no alarm now
        ! grep -qs "^$id"$'\t' "$d/.place.dark" "$d/.place.failed" || spl_spawn_place_seat_held_r "$id" retry
        continue
      fi
      why="$room"
    fi
    cls="$(spl_spawn_place_hold_class "$why")"
    spl_spawn_place_alarm_min_r "$cls"; lim="$REPLY"
    spl_spawn_place_seat_held_r "$id" "$lim"
    [[ -n "$gap_over" && -n "$lim" ]] && (( REPLY >= lim )) || continue
    held="$REPLY"
    [[ "$cls" != *" quota" ]] || spl_spawn_place_quota_other "$place" "$why" || continue
    what="$(spl_spawn_place_seat_what "$place")"
    lines+=$'\n'"- ask ${id:0:8} ($place), $min min in line, held $held min: $why; $what"
    what="$(spl_spawn_place_seat_what "$place" post)"
    plines+=$'\n'"- ask ${id:0:8}, $min min in line, held $held min by: $cls; $what"
    fired+=("$id")
  done < <(spl_spawn_place_seats "$2" | jq -r --rawfile seen "$f" --argjson bar "${SPAWN_PLACE_BARRIER:-5}" "$(spl_spawn_place_held_jq)"'
    ($seen | split("\n")) as $d | .[] | select(.ask_id as $a | $d | index($a) | not)
    | "\(.ask_id)\t\(.placement)\t\((.wait_s // 0) / 60 | floor)\t\(held($bar))"')
  { printf '%s' "$SEAT_HELD" >"$d/.place.seat-held.$$" && mv -f "$d/.place.seat-held.$$" "$d/.place.seat-held"; } 2>/dev/null ||
    do_log "WARN $d/.place.seat-held cannot be written: no review seat's hold is counted, none alarms"
  (( ${#fired[@]} > 0 )) || return 0
  tail="A logged seat passes a weekly hold below env.box.quota.review_seat_max_pct, never at 100%, the lane-cap and free-capacity holds, and a CPU overflow hold only below its own mark (env.box.fleet_load.review_seat_overflow_pct, unset = none); no other hold is passed. The queue: \`./run -a do_spl_spawn_queue\`."
  text="**SPAWN QUEUE: ${#fired[@]} review seat(s) held past the time of their hold, and their authors wait on them.**"
  post="$text$plines"$'\n\n'"The dispatch lease holder has the seat and the hold in a blocker. $tail"
  spl_spawn_place_alarm_send "$1" "$text$lines"$'\n\n'"$tail" "$post" review-seats-held || return 0
  printf '%s\n' "${fired[@]}" >>"$f"
  touch "$f.last"
  do_log "ALERT review seat(s) held:$(tr '\n' ' ' <<<"$lines")"
}

# 1. Placing requests quiet SPAWN_PLACE_LOCK_MIN go back in line, but for a
# launch that exited 0 with no id read (spl_spawn_place_unread). 0 = one did.
spl_spawn_place_stalled() {  # HOLDER ROWS
  local id n=0 lock=$(( ${SPAWN_PLACE_LOCK_MIN:-30} * 60 )) unread
  unread="$(spl_spawn_place_unread_keep "$2")"
  while IFS= read -r id; do
    [[ -n "$id" ]] || continue
    spl_spawn_q_requeue "$id" "$1" || continue
    do_log "INFO ask ${id:0:8} was not placed within ${SPAWN_PLACE_LOCK_MIN:-30} min: back in line at its place"
    n=$((n + 1))
  done < <(jq -r --argjson l "$lock" --argjson u "$unread" '.[] | select(.state == "acked" and .quiet_s >= $l
    and (.ask_id as $i | $u | index($i) | not)) | .ask_id' <<<"$2")
  (( n > 0 ))
}

# <asks dir>/.place.unread pruned to the asks of ROWS, printed as a JSON array.
spl_spawn_place_unread_keep() {  # ROWS
  local f ids=()
  f="$(spool_asks_dir)/.place.unread"
  [[ -s "$f" ]] || { printf '[]'; return 0; }
  mapfile -t ids < <(grep -xF -f <(jq -r '.[].ask_id' <<<"$1") "$f" | sort -u)
  if { (( ${#ids[@]} == 0 )) || printf '%s\n' "${ids[@]}"; } >"$f.$$"; then mv -f "$f.$$" "$f"; else rm -f "$f.$$"; fi
  spl_spawn_place_json_ids "${ids[@]}"
}

# 3. Prints why there is no room and returns 0; returns 1 when there is room.
# The window ceiling holds only the box it counts (SPL-9352): with this box's
# agent windows at SPOOL_AGENT_CEILING the load pick is asked with this box
# left out (BOX_PICK_FULL); another box it names is room, and every launch
# then goes there (spl_spawn_place_full_hold, spl_spawn_place_full_box). A
# home placer places only here: at the ceiling it holds.
spl_spawn_place_no_room() {
  local n ceil="${SPOOL_AGENT_CEILING:-40}" pick="" full=""
  n="$(spl_spawn_place_windows)"
  [[ "$n" =~ ^[0-9]+$ ]] || { printf 'the agent windows could not be counted%s' "${n:+ ($n)}"; return 0; }
  if (( n >= ceil )); then
    full=", this box full"
    [[ -z "${SPAWN_PLACE_ONLY_BOX:-}" ]] && pick="$(SPAWN_PLACE_FULL_HERE="${ASKS_BOX:-}" spl_spawn_place_pick)" &&
      [[ -n "$pick" && "$pick" != hold* && "$pick" != nokind* && "${pick%% *}" != "${ASKS_BOX:-}" ]] ||
      { printf 'agent windows %s >= the ceiling %s' "$n" "$ceil"; return 0; }
  fi
  spl_spawn_place_gap_hold && return 0
  [[ -n "$pick" ]] || pick="$(spl_spawn_place_pick)"
  [[ "$pick" == hold* ]] && { printf 'the fleet load target says %s' "$pick"; return 0; }
  SPAWN_PLACE_ROOM="windows $n/$ceil$full, load pick ${pick:-unknown}"
  return 1
}

# "<this box>" when its agent windows are at SPOOL_AGENT_CEILING, else "" (also
# when they cannot be counted: spl_spawn_place_no_room holds on that). The tick
# sets SPAWN_PLACE_FULL_HERE from it before its holds, read by every pick
# (BOX_PICK_FULL) and the launch.
spl_spawn_place_full_here() {
  local n
  n="$(spl_spawn_place_windows)"
  [[ "$n" =~ ^[0-9]+$ ]] && (( n >= ${SPOOL_AGENT_CEILING:-40} )) && printf '%s' "${ASKS_BOX:-}"
  return 0
}

# SPL-9352: with this box full (SPAWN_PLACE_FULL_HERE) ROW launches only on
# another box: REPLY = the box spl_spawn_place_gap_box names for it (its hold
# box, its pin, else the pick for its vendor, this box left out); 1 when that
# is this box or no box: the row is held, the next one goes. Not full: 0, REPLY "".
# The same for a row that stays off a box (_x, SPL-9542): the box is named here,
# never left to the launcher's own pick.
spl_spawn_place_full_box() {  # ROW
  REPLY=""
  [[ -n "${SPAWN_PLACE_FULL_HERE:-}" || "$1" == *'"_x"'* ]] || return 0
  REPLY="$(spl_spawn_place_gap_box "$1")" && [[ "$REPLY" != "${SPAWN_PLACE_FULL_HERE:-}" ]] && return 0
  REPLY=""; return 1
}

# 2g. SPL-9352: with this box at its agent window ceiling (SPAWN_PLACE_FULL_HERE)
# a queued row that can start only here leaves the tick's line before the
# band, the gap skip and the take, so it holds no row behind it and uses none
# of SPAWN_PLACE_HOLD_TRIES: one pinned or held (_b) here, or one whose vendor
# no other box takes (the pick for it, this box left out, names this box, hold,
# nokind or nothing; agy and mistral are asked with no vendor, as
# spl_spawn_place_gap_box). Each gets its .place.wait line. Every other
# unpinned row carries the box the pick named as _b, the launch's SPAWN_BOX,
# marked _bf: spl_spawn_place_failed_hold may pick again.
# When the pick with no vendor names no other box, nothing here: the window
# hold of spl_spawn_place_no_room holds the line as before. One pick per
# vendor and seat mark a tick. Prints ROWS minus the held ones.
spl_spawn_place_full_hold() {  # MARKED ROWS
  local id vendor slug b box why key seat seats held=() to='{}' rx="^this box is full: "
  local -A picks=()
  [[ -n "${SPAWN_PLACE_FULL_HERE:-}" ]] && picks[":0"]="$(spl_spawn_place_pick)" && spl_spawn_place_full_other "${picks[":0"]}" ||
    { spl_spawn_place_wait_keep held "" "$rx"; echo "$1"; return 0; }
  seats="$(spl_spawn_place_seats "$1" | jq -r '.[].ask_id')"
  while IFS=$'\t' read -r id vendor slug b; do
    box="$b" why="its hold box is $b"
    [[ -n "$box" ]] || { spl_spawn_place_pin_r "$slug"; box="$REPLY" why="it is pinned there"; }
    if [[ -n "$box" ]]; then
      [[ "$box" == "$SPAWN_PLACE_FULL_HERE" ]] || continue
    else
      [[ "$vendor" != agy && "$vendor" != mistral ]] || vendor=""
      seat=0; ! grep -qxF -e "$id" <<<"$seats" || seat=1
      key="$vendor:$seat"
      [[ -v "picks[$key]" ]] || picks[$key]="$(BOX_PICK_KIND="$vendor" BOX_PICK_REVIEW_SEAT="$seat" spl_spawn_place_pick)"
      box="${picks[$key]%% *}" why="the load pick with this box left out says ${picks[$key]:-nothing}"
      ! spl_spawn_place_full_other "$box" || { to="$(jq -c --arg i "$id" --arg b "$box" '.[$i] = $b' <<<"$to")"; continue; }
    fi
    why="this box is full: $SPAWN_PLACE_FULL_HERE is at its agent window ceiling ${SPOOL_AGENT_CEILING:-40} and $why (SPL-9352)"
    spl_spawn_place_wait "$id" "$why"
    do_log "INFO hold: ask ${id:0:8}: $why; it stays queued, the next row goes" >&2
    held+=("$id")
  done < <(jq -r '.[] | select(.state == "queued" and ._l)
    | "\(.ask_id)\t\(.placement // "" | if test(":") then sub(":.*$"; "") else "" end)\t\(.placement // "" | sub("^[^:]*:"; ""))\t\(._b // "")"' <<<"$1")
  spl_spawn_place_wait_keep held "$(printf '%s\n' "${held[@]}")" "$rx"
  jq -c --argjson h "$(spl_spawn_place_json_ids "${held[@]}")" --argjson to "$to" \
    '[.[] | select(.ask_id as $i | $h | index($i) | not) | if $to[.ask_id] then ._b = $to[.ask_id] | ._bf = true else . end]' <<<"$1"
}

# 3a. The holder's tick on a hold WHY: when spl_spawn_place_preempt paused a
# lane for HEAD, re-checks room with SPAWN_PLACE_GAP_MIN=0 and takes the
# head now (the gap skipped), or logs the hold left; 0. 1: nothing paused.
spl_spawn_place_preempt_take() {  # HOLDER HEAD ROWS WHY
  local why head="$2"
  spl_spawn_place_preempt "$2" "$4" "$1" || return 1
  if why="$(SPAWN_PLACE_GAP_MIN=0 spl_spawn_place_no_room)"; then
    do_log "INFO hold: $why after the pause; ask $(jq -r '.ask_id[0:8]' <<<"$2") starts when it frees (spec 150 3.4.1)"
    return 0
  fi
  head="$(spl_spawn_place_band "$2" "$3" "$1")"
  # the freed place is on the paused lane's box: HEAD starts there unless pinned (SPL-9735)
  if [[ "$SPAWN_PLACE_PREEMPTED" =~ ^[^\ @]+@([a-z0-9-]+)\  ]] && [[ "$(jq -r .ask_id <<<"$head")" == "$(jq -r .ask_id <<<"$2")" ]]; then
    why="${BASH_REMATCH[1]}"; spl_spawn_place_pin_r "$(jq -r '.placement // "" | sub("^[^:]*:"; "")' <<<"$head")"
    [[ -n "$REPLY" ]] || head="$(jq -c --arg b "$why" '._b //= $b' <<<"$head")"
  fi
  spl_spawn_place_take_next "$1" "$head" "$3"
  return 0
}

# 3a. PRIORITY-1 PREEMPTION (spec 150 section 3.4.1, row B16b, case C414a;
# owner HUM-10 t1 45c362c9 msg 1eeb0f9a "by even pausing prio-04 and prio-05
# already running lanes", poll 5c77d515 A; poll 42eb27c6 Q7 = A; t1 2bd9d9df
# msg 98ac9978 "even pauses prio 2,3,4,5 lanes", SPL-9584). When HEAD
# is at effective priority 1 (its own, its discussion's, a ci row, or a job a
# priority 1 row waits on that can be launched, SPL-9674) and WHY
# is a capacity hold (the agent window ceiling or the fleet load target; not
# the gap, not an uncountable window list), pauses one running priority 2..5
# lane of any box (do_spl_lane_preempt DRY_RUN=0, SPL-9735; PREEMPT_BOX = the
# box a pinned HEAD must run on); with BOX, WHY is "pinned to BOX: box BOX ..."
# (spl_spawn_place_pin_p1, SPL-9736): a row hand-pinned to BOX waits there
# because BOX is full, and the lane paused is one of BOX (PREEMPT_BOX = BOX),
# then the caller re-checks room with SPAWN_PLACE_GAP_MIN=0: the launch skips
# the gap. Only while no box that may take HEAD has room, by the box pick's
# own answer (spl_spawn_place_preempt_room, SPL-9747). At most ONE pause per ask, ever (spec 150 3.4.1 Trigger; <asks
# dir>/.place.preempt "<ask_id>\t<epoch>"), so a load hold that outlives
# the pause never takes a second lane for the same ask. The pause queues the
# lane's resume ask (row B16c), sent as HOLDER. SPAWN_PREEMPT=dry (the default
# until the owner turns it live)
# only names the victim, in the tick's output too; =off skips it. 0 when a lane was paused (its
# "<id>@<box> (...)" in SPAWN_PLACE_PREEMPTED), 1 otherwise.
spl_spawn_place_preempt() {  # HEAD WHY [HOLDER] [BOX]
  local ask f now last mode="${SPAWN_PREEMPT:-dry}" out rc=0 none="no lane (none eligible)" REPLY PIN_SLUG PIN_KNOWN
  SPAWN_PLACE_PREEMPTED=""
  [[ "$mode" == off ]] && return 1
  jq -e "$(spl_spawn_place_prio_jq)"' eprio == 1 and ((.counts_by != null and ._l == false) | not)' >/dev/null <<<"$1" || return 1
  [[ "$2" == "agent windows "*" >= the ceiling "* || "$2" == "the fleet load target says "* || ( -n "${4:-}" && "$2" == "pinned to $4: box $4 "* ) ]] || return 1
  ask="$(jq -r '.ask_id // ""' <<<"$1")"; [[ -n "$ask" ]] || return 1
  f="$(spool_asks_dir)/.place.preempt"; now="$(date +%s)"
  last="$(awk -F'\t' -v a="$ask" '$1 == a {e = $2} END {print e + 0}' "$f" 2>/dev/null || echo 0)"
  if (( last > 0 )); then
    do_log "INFO priority 1 head: ask ${ask:0:8} already paused a lane at $(date -u -d "@$last" +%FT%TZ); at most one pause per ask (spec 150 3.4.1)"; return 1
  fi
  if ! spl_spawn_place_preempt_room "$2" "${4:-}"; then
    do_log "INFO priority 1 head: ask ${ask:0:8} $([[ "$mode" == live ]] && echo paused || echo would pause) no lane: $REPLY (SPAWN_PREEMPT=$mode: nothing paused)"; return 1
  fi
  do_log "INFO priority 1 head: ask ${ask:0:8} waits on a capacity hold ($2): pausing a priority 2..5 lane (spec 150 3.4.1, SPAWN_PREEMPT=$mode)"
  spl_spawn_place_pin_r "$(jq -r '.placement // "" | sub("^[^:]*:"; "")' <<<"$1")"
  out="$(PREEMPT_ASK="$ask" PREEMPT_BOX="${4:-$REPLY}" PREEMPT_LOADS="$(spl_spawn_place_preempt_loads)" PREEMPT_FROM="${3:-}" PREEMPT_TOPIC="$(jq -r '.discussion // .topic // ""' <<<"$1")" \
    DRY_RUN="$([[ "$mode" == live ]] && echo 0 || echo 1)" do_spl_lane_preempt)" || rc=$?
  case "$rc" in 0|2) ;; 3) none="no lane yet (another box is asked)" ;; *) none="no lane: $(grep -E 'FATAL|WARN' <<<"$out" | tail -1)" ;; esac
  if [[ "$mode" != live ]]; then
    do_log "INFO priority 1 head: ask ${ask:0:8} would pause $(awk -F'\t' '$1 == "preempt-victim" {print $2; exit}' <<<"$out" | grep . || echo "$none") (SPAWN_PREEMPT=$mode: nothing paused)"; return 1
  fi
  [[ $rc == 0 ]] && grep -q '^preempt-paused' <<<"$out" || { do_log "INFO priority 1 head: ask ${ask:0:8} paused $none"; return 1; }
  { awk -F'\t' -v a="$ask" '$1 != a' "$f" 2>/dev/null; printf '%s\t%s\n' "$ask" "$now"; } >"$f.$$" && mv -f "$f.$$" "$f"
  SPAWN_PLACE_PREEMPTED="$(awk -F'\t' '$1 == "preempt-paused" {print $2; exit}' <<<"$out")"
  do_log "INFO priority 1 head: ask ${ask:0:8} paused $SPAWN_PLACE_PREEMPTED; placing it now, the gap skipped"
  return 0
}

# SPL-9747 (HUM-10, t1 159bec58 msg 99ff7e78 "If you have enough resources,
# you don't have anything to pause"; t1 d51bae23 msg f60f6faa): 0 = the hold
# WHY of a priority 1 head leaves no box that may take it with room, by the
# box pick's own answer, and a pause lets it start; 1 = nothing is paused,
# REPLY says why. A pinned head (BOX, SPL-9736) counts its own box only: 0.
# On the window ceiling the pick is read with this box left out
# (spl_spawn_place_no_room's own read, kept for the run): another box named
# = "room on <box>"; a hold or nokind there = only this box can take it, and
# a pause here does. On the fleet load target a hold a pause cannot lift (all
# boxes CORDONED, past the disk headroom mark, recovering, or out of weekly
# quota) pauses nothing. The pick with no answer, or a box with no load
# sample (it may have room): nothing is paused, one WARN.
spl_spawn_place_preempt_room() {  # WHY [BOX]
  local out pick miss full="${SPAWN_PLACE_FULL_HERE:-}"
  REPLY=""
  [[ -z "${2:-}" ]] || return 0
  [[ "$1" != "agent windows "* ]] || full="${ASKS_BOX:-}"
  out="$(SPAWN_PLACE_FULL_HERE="$full" spl_spawn_place_pick_out 2>/dev/null)"
  pick="$(sed -n 's/^pick=//p' <<<"$out" | tail -1)"
  miss="$(sed -n 's/^WARN box \([^:]*\): no load sample.*/\1/p' <<<"$out" | paste -sd' ' -)"
  if [[ -z "$pick" || -n "$miss" ]]; then
    REPLY="$([[ -z "$pick" ]] && echo "the box pick did not answer" || echo "box $miss sent no load sample (it may have room)")"
    do_log "WARN priority 1 head: $REPLY: nothing is paused (spec 150 3.4.1, SPL-9747)"; return 1
  fi
  if [[ "$pick" != hold* && "$pick" != nokind* ]]; then
    [[ "$1" == "agent windows "* && "${pick%% *}" == "${ASKS_BOX:-}" ]] && return 0
    REPLY="room on ${pick%% *}"; return 1
  fi
  [[ "$1" == "agent windows "* ]] && return 0
  case "$pick" in
    *"is CORDONED ("*|*"over the disk headroom mark"*|*"in its recovering hold"*|"hold reason=waiting: "*)
      REPLY="the hold is not one of room, a pause does not let it start (${pick:0:120})"; return 1 ;;
  esac
  return 0
}

# "<box>=<load5 in % of its cores> ..." of this tick's box pick, for the pick's
# tie between boxes.
spl_spawn_place_preempt_loads() {
  spl_spawn_place_pick_out 2>/dev/null | awk '$1 == "BOX" && $3 == "load5" && $5 == "cpus" && $6 > 0 { printf "%s%s=%d", s, $2, 100 * $4 / $6; s = " " }'
}

# The gap after a launch (SDLC row 06): prints why and returns 0 while it
# holds. It ends SPAWN_PLACE_GAP_FLOOR_MIN (3) after the launch once the
# placed lane (<asks dir>/.place.agent, written by its launch) shows progress
# since the launch (spl_spawn_place_progress), else at SPAWN_PLACE_GAP_MIN
# (10). No progress signal at all, or SPAWN_PLACE_HOLD_TRIES failures in a row
# (no .place.agent newer than .place.last; SPL-9542, SPL-9730: a launch that
# failed alone put .place.last back), holds to the ceiling, the line naming that ask,
# its box and exit code (spl_spawn_place_failed_last). The floor line names the placed
# lane too (SPL-8608), so do_spl_spawn_place_gap_report splits every gap
# minute by the box the lane went to. The floor follows the placed lane's box
# cordon when that is shorter (SPL-8828, spl_spawn_place_cordon_floor).
# Any row may pass it on a box measured idle (SPL-9093, SPL-9352,
# spl_spawn_place_gap_skip).
spl_spawn_place_gap_hold() {
  local d last now agent="" ceil=$(( ${SPAWN_PLACE_GAP_MIN:-10} * 60 )) floor=$(( ${SPAWN_PLACE_GAP_FLOOR_MIN:-3} * 60 ))
  local fmin="${SPAWN_PLACE_GAP_FLOOR_MIN:-3}" fwhy="" cmin fail=""
  d="$(spool_asks_dir)"; now="$(date +%s)"
  last="$(stat -c %Y "$d/.place.last" 2>/dev/null || echo 0)"
  (( now - last >= ceil )) && return 1
  (( floor > ceil )) && floor=$ceil
  if (( $(stat -c %Y "$d/.place.agent" 2>/dev/null || echo 0) >= last )); then
    agent="$(head -1 "$d/.place.agent" 2>/dev/null)"
    [[ "$agent" =~ ^${SPOOL_AGENT_ID_NEW_RX}(@[a-z0-9-]+)?$ ]] || agent=""
  else
    fail="$(spl_spawn_place_failed_last "$last")"
  fi
  if [[ -n "$agent" ]] && cmin="$(spl_spawn_place_cordon_floor "$agent" "$last")" && (( cmin * 60 < floor )); then
    floor=$(( cmin * 60 )); fmin="$cmin"; fwhy=" of the cordon on ${agent#*@}"
  fi
  (( now - last < floor )) && { printf 'the last placement started under %s min ago (the floor)%s, %s' "$fmin" "$fwhy" "${fail:+its launch failed: }${fail:-its lane ${agent:-unknown}}"; return 0; }
  [[ -n "$agent" ]] && spl_spawn_place_progress "$agent" "$last" && return 1
  [[ -z "$fail" ]] || { printf 'the last placement started under %s min ago and its launch failed: %s' "${SPAWN_PLACE_GAP_MIN:-10}" "$fail"; return 0; }
  printf 'the last placement started under %s min ago and %s has no heartbeat or token-burn progress since' "${SPAWN_PLACE_GAP_MIN:-10}" "${agent:-its lane}"
  return 0
}

# SPL-8828: the minutes of the cordon on the placed lane's box, when one was
# written at or after the launch LAST (min= of <spool root>/dispatch/cordon/<box>,
# do_spl_box_cordon); 1 when there is none. The orch cordons a box for the
# owner's wait between spawns right after each spawn there (SPL-8696, poll
# 7e32770e: 2 min); a floor longer than that wait held every
# placement past it (the far box: 4 to 8 min between spawns). The caller takes it
# only when it is shorter than SPAWN_PLACE_GAP_FLOOR_MIN: the cordon itself
# keeps its box out of the pick, and the 10 min cap and the progress check
# stay as they are. A lane with no @<box> is on this box (ASKS_BOX).
spl_spawn_place_cordon_floor() {  # AGENT LAST
  local box="${ASKS_BOX:-}" f line at min
  [[ "$1" == *@* ]] && box="${1#*@}"
  [[ "$box" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || return 1
  declare -F spl_box_cordon_dir >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-box-cordon.func.sh"
  f="$(spl_box_cordon_dir)/$box"
  line="$(head -1 "$f" 2>/dev/null)" || return 1
  [[ "$line" =~ (^| )at=([0-9T:.-]+Z)( |$) ]] && at="${BASH_REMATCH[2]}" || return 1
  [[ "$line" =~ (^| )min=([0-9]{1,5})( |$) ]] && min="${BASH_REMATCH[2]}" || return 1
  (( min >= 1 && $(spl_spawn_place_epoch "$at") >= $2 )) || return 1
  echo "$min"
}

# 0 when the lane AGENT (<ID>[@<box>]) shows progress since the epoch LAST,
# by the first signal it really produces (SPL-3574):
#   1. its heartbeat.json progress_ts (spool-agent-hook.sh; claude and the
#      hooked vendors), read on this box only;
#   2. token burn: a metered bucket (tokens > 0, the model answered) whose
#      minute ends after LAST. agy writes no heartbeat, but the box's token
#      burn collector meters its brain transcript per lane id
#      (spl-token-burn-collect.func.sh). On this box: the collector's
#      buckets.tsv in spl_token_burn_state_dir (no dir: no proof); for a
#      lane on another box: the hub's GET /v1/operator/fleet-tokens
#      by_agent row of <box, ID> (spl_spawn_place_burn_hub), where every box
#      pushes its buckets. A grok lane's row counts unmetered too
#      (SPL-8608): grok writes its token counts (usage.json) only when a
#      turn ends, and a lane's first turn often runs past the 10 min cap,
#      so the box's collector sends an unmetered grok sample for each
#      minute the session logged a model answer (updates.jsonl), and only
#      then: no grok sample says a pane is merely alive.
# A pane that is only alive (an unmetered agy or qwen sample) is no progress.
spl_spawn_place_progress() {  # AGENT LAST
  local id="${1%@*}" box="${ASKS_BOX:-}" ts f
  [[ "$1" == *@* ]] && box="${1#*@}"
  if [[ "$box" == "${ASKS_BOX:-}" ]]; then
    ts="$(jq -r '.progress_ts // empty' "$SPOOL_ROOT/$id/heartbeat.json" 2>/dev/null)"
    [[ -n "$ts" ]] && (( $(spl_spawn_place_epoch "$ts") >= $2 )) && return 0
    declare -F spl_run_paths >/dev/null ||
      source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-run-paths.func.sh"
    declare -F spl_token_burn_state_dir >/dev/null ||
      source "$(dirname "${BASH_SOURCE[0]}")/spl-token-burn-collect.func.sh"
    spl_token_burn_state_dir f 2>/dev/null || return 1
    f="$f/buckets.tsv"
    [[ -r "$f" ]] || return 1
    awk -F'\t' -v a="$id" -v t="$2" '$1 == a && $4 + 60 > t && $5 + $6 + $7 + $8 > 0 { ok = 1 } END { exit !ok }' "$f"
    return
  fi
  ts="$(spl_spawn_place_burn_hub | jq -r --arg a "$id" --arg b "$box" \
    '[.by_agent[]? | select(.agent_id == $a and .box == $b and (.is_metered == true or .vendor == "grok")) | .last_active] | max // empty' 2>/dev/null)"
  [[ -n "$ts" ]] && (( $(spl_spawn_place_epoch "$ts") + 60 > $2 ))
}

# An ISO-8601 UTC stamp (or an epoch) as an epoch; 0 when it is neither.
spl_spawn_place_epoch() {  # TS
  if [[ "$1" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]+Z$ ]]; then date -u -d "$1" +%s 2>/dev/null || echo 0
  elif [[ "$1" =~ ^[0-9]+$ ]]; then echo "$1"
  else echo 0; fi
}

# The hub's token burn of the last hour (GET /v1/operator/fleet-tokens), as
# the env's project service account (do_gcp_pin_account, never the owner
# account), in a subshell so the pinned gcloud config stays in it. Empty when
# this machine has no hub cnf (spl_lane_init did not resolve one) or the hub
# did not answer 200: the gap then holds as before. SPAWN_PLACE_BURN_CMD
# (tests) prints the answer instead.
spl_spawn_place_burn_hub() {
  if [[ -n "${SPAWN_PLACE_BURN_CMD:-}" ]]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    $SPAWN_PLACE_BURN_CMD 2>/dev/null; return 0
  fi
  [[ -z "${LANE_HUB_CMD:-}" && -n "${SPL_CNF:-}" && -n "${SPL_HUB_URL:-}" ]] || return 0
  (
    do_gcp_pin_account "$SPL_CNF" >/dev/null 2>&1 || exit 0
    spl_hub_operator_call GET '/v1/operator/fleet-tokens?window=1h' >/dev/null 2>&1 || exit 0
    [[ "$SPL_HUB_OP_STATUS" == 200 ]] && printf '%s' "$SPL_HUB_OP_BODY"
  )
}

# The agent windows on this box (the fleet's ceiling count). The id letters
# come from their one home, SPOOL_AGENT_ID_NEW_RX (SPL-5576: o- codex was not counted).
# Counted on the box's one tmux server (spool_tmux_argv: SPOOL_TMUX_SOCKET, as
# the box user), never on the caller's own (SPL-9983: a cron whose user is not
# the box user counted nothing and every row held). A server that does not
# answer prints its socket and the users in place of a number, so the callers
# hold. Call it as $(...): spool_env_resolve sets variables and may exit.
# A start in flight on this box counts too (SPL-9730): its window may not be open
# yet. Once it is, the lane counts twice until its launcher ends, never not at all.
spl_spawn_place_windows() {
  local n; n="$(spl_spawn_place_windows_open)"
  [[ ! "$n" =~ ^[0-9]+$ || -z "${ASKS_BOX:-}" ]] || ! declare -F spool_asks_dir >/dev/null || n=$(( n + $(spl_spawn_place_flight_on "$ASKS_BOX" | grep -c .) ))
  printf '%s\n' "$n"
}
spl_spawn_place_windows_open() {
  if [[ -n "${SPAWN_PLACE_WINDOWS_CMD:-}" ]]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    $SPAWN_PLACE_WINDOWS_CMD; return
  fi
  local names
  declare -F spool_tmux_argv >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/spool-env.inc.sh"
  SPOOL_ENV_NO_BINS=1 spool_env_resolve
  spool_tmux_argv
  [[ "${SPOOL_TM[0]}" != sudo ]] || SPOOL_TM=(sudo -n "${SPOOL_TM[@]:1}")  # never a password prompt
  names="$("${SPOOL_TM[@]}" list-windows -a -F '#{window_name}' 2>/dev/null)" ||
    { printf 'tmux server %s of %s, asked by %s' "$SPOOL_TMUX_SOCKET" "$SPOOL_BOX_USER" "$(id -un)"; return 0; }
  grep -cE "^([A-Za-z0-9][A-Za-z0-9._-]*: )?(${SPOOL_AGENT_ID_NEW_RX}|(CLE|GRK|AGY|QWN)-[0-9]+)" <<<"$names"
}

# The fleet load target's pick: "<box> ..." or "hold ...", "" when it said nothing.
spl_spawn_place_pick() {
  sed -n 's/^pick=//p' <<<"$(spl_spawn_place_pick_out)" | tail -1
}

# do_spl_box_pick's whole output: one BOX line per box, then the pick line. It
# takes about 12 s, so one run of the placer (SPAWN_PLACE_RUN_DIR, SPL-9542)
# asks it once per vendor, seat, mark and full box; SPAWN_PLACE_PICK_FRESH=1
# (the last look before a launch) asks again and renews that answer.
# SPAWN_PLACE_LEAVE_OUT: more boxes left out, those a row stays off (SPL-9542).
spl_spawn_place_pick_out() {
  local f="" out reads="" full="${SPAWN_PLACE_FULL_HERE:-}"
  full+="${SPAWN_PLACE_LEAVE_OUT:+${full:+ }$SPAWN_PLACE_LEAVE_OUT}"
  [[ -z "${SPAWN_PLACE_RUN_DIR:-}" ]] ||
    f="$SPAWN_PLACE_RUN_DIR/pick:${BOX_PICK_KIND:-}:${BOX_PICK_REVIEW_SEAT:-0}:${BOX_PICK_OVERFLOW:-}:$full${BOX_PICK_HIGH:+:high}"
  if [[ -s "$f" && -z "${SPAWN_PLACE_PICK_FRESH:-}" ]]; then cat "$f"; return 0; fi
  # one read of the hub for every pick of a run, but the last look's (SPL-9730)
  [[ ! -d "${SPAWN_PLACE_RUN_DIR:-}" ]] || { reads="$SPAWN_PLACE_RUN_DIR/reads"; mkdir -p "$reads"; }
  if [[ -n "${SPAWN_PLACE_PICK_CMD:-}" ]]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    out="$(BOX_PICK_FULL="$full" $SPAWN_PLACE_PICK_CMD 2>&1)"
  else
    out="$(BOX_PICK_FULL="$full" BOX_PICK_READS_DIR="$reads" BOX_PICK_READS_FRESH="${SPAWN_PLACE_PICK_FRESH:-0}" timeout "${SPAWN_PLACE_TIMEOUT:-60}" bash "$PROJ_PATH/run" -a do_spl_box_pick 2>&1)"
  fi
  # an answer with no pick line (a timeout) is not kept
  [[ -z "$f" ]] || { if grep -q '^pick=' <<<"$out"; then printf '%s\n' "$out" >"$f"; else rm -f "$f"; fi; }
  printf '%s\n' "$out"
}

# A hand-pinned slug (SPL-2088): hand-<box>-<slug> or <box>hand-<slug> ->
# two lines "<box>" "<slug>"; any other slug -> "" "<slug>".
spl_spawn_place_slug() {  # SLUG
  spl_spawn_place_pin_r "$1"
  printf '%s\n%s\n' "$REPLY" "$PIN_SLUG"
}

# REPLY = the box a hand-pinned SLUG names, PIN_SLUG = its slug without the pin,
# PIN_KNOWN = 1 when that box is a known one (SPL-7944). The box is matched
# against spl_spawn_place_boxes_load's boxes, longest first, so a box id with
# dashes pins whole: hand-lab-deb-box-x was box "lab" before, and the hub
# refused the launch (unpinned_box, ask d53af3bb). A pin no known box names
# keeps the old cut, letters and digits only (a row queued before the enqueue
# refused it, spl_spawn_place_pin_unknown). No pin: REPLY "" (in a home
# placer's tick this box, SPAWN_PLACE_ONLY_BOX, SPL-8809), PIN_SLUG SLUG.
# Builtins only: the per-row loops of a tick call it.
spl_spawn_place_pin_r() {  # SLUG
  local b s="$1"
  REPLY="${SPAWN_PLACE_ONLY_BOX:-}" PIN_SLUG="$1" PIN_KNOWN=0
  [[ "$s" == *hand-* ]] || return 0
  spl_spawn_place_boxes_load
  for b in "${SPL_SPAWN_PLACE_BOXES[@]}"; do
    if [[ "$s" == "hand-$b-"?* ]]; then REPLY="$b" PIN_SLUG="${s#"hand-$b-"}" PIN_KNOWN=1; return 0; fi
    if [[ "$s" == "${b}hand-"?* ]]; then REPLY="$b" PIN_SLUG="${s#"${b}hand-"}" PIN_KNOWN=1; return 0; fi
  done
  if [[ "$s" =~ ^hand-([a-z0-9]+)-(.+)$ || "$s" =~ ^([a-z0-9]+)hand-(.+)$ ]]; then
    REPLY="${BASH_REMATCH[1]}" PIN_SLUG="${BASH_REMATCH[2]}"
  fi
  return 0
}

# SPL_SPAWN_PLACE_BOXES = the box ids a hand pin may name, longest first
# (SPL-7944): this box (LEASE_MACHINE, SPOOL_DESK_BOX), the fleet lease's box
# lists in <root>/dispatch/lease.conf (LEASE_PRIORITY, _ORCH, _DISPATCH,
# LEASE_INTERMITTENT, LEASE_MACHINE, LEASE_DESK_BOX) and SPAWN_PLACE_BOXES,
# comma or space separated. Read again only when one of its sources changed
# (the key); builtins only.
spl_spawn_place_boxes_load() {
  local f="${SPOOL_ROOT:-}/dispatch/lease.conf" line b i
  local k="$f|${LEASE_MACHINE:-}|${SPOOL_DESK_BOX:-}|${SPAWN_PLACE_BOXES:-}"
  local -a l=() ids=()
  local -A dup=()
  [[ "${SPL_SPAWN_PLACE_BOXES_KEY-}" == "$k" ]] && return 0
  l=("${LEASE_MACHINE:-}" "${SPOOL_DESK_BOX:-}")
  IFS=', ' read -ra ids <<<"${SPAWN_PLACE_BOXES:-}"; l+=("${ids[@]}")
  if [[ -r "$f" ]]; then
    while IFS= read -r line; do
      case "$line" in
        LEASE_PRIORITY=*|LEASE_PRIORITY_ORCH=*|LEASE_PRIORITY_DISPATCH=*|LEASE_INTERMITTENT=*|LEASE_MACHINE=*|LEASE_DESK_BOX=*)
          IFS=',' read -ra ids <<<"${line#*=}"; l+=("${ids[@]}") ;;
      esac
    done <"$f"
  fi
  SPL_SPAWN_PLACE_BOXES=()
  for b in "${l[@]}"; do
    [[ "$b" =~ ^[a-z0-9][a-z0-9-]*$ && -z "${dup[$b]:-}" ]] || continue
    dup[$b]=1
    for ((i = ${#SPL_SPAWN_PLACE_BOXES[@]}; i > 0; i--)); do
      (( ${#SPL_SPAWN_PLACE_BOXES[i-1]} < ${#b} )) || break
      SPL_SPAWN_PLACE_BOXES[i]="${SPL_SPAWN_PLACE_BOXES[i-1]}"
    done
    SPL_SPAWN_PLACE_BOXES[i]="$b"
  done
  SPL_SPAWN_PLACE_BOXES_KEY="$k"
}

# Prints why a hand-pinned PLACEMENT (<vendor>:<slug>) names no known box and
# returns 0, else returns 1 (SPL-7944): the enqueue refuses it there, so a bad
# pin never reaches a launch. A slug starting hand-, or <box>hand- (a box id
# may have dashes), is a pin. The known boxes: spl_spawn_place_boxes_load's,
# then for a pin they miss the BOX lines of do_spl_box_pick (the boxes the hub
# measures), longest first. A box only the hub names passes when its id has no
# dash (the placer's old cut reads it whole); a dashed one is refused, since
# no other reader of the slug sees the hub's list: it pins once lease.conf or
# SPAWN_PLACE_BOXES names it (R7 W2). No BOX line (the box pick down): one
# WARN, the pin passes unchecked (R7 W1, fail open).
spl_spawn_place_pin_unknown() {  # PLACEMENT
  local s="${1#*:}" b hub
  [[ "$s" == hand-* || "$s" =~ ^[a-z0-9]+(-[a-z0-9]+)*hand- ]] || return 1
  spl_spawn_place_pin_r "$s"
  (( PIN_KNOWN )) && return 1
  hub="$(spl_spawn_place_pick_out | awk '$1 == "BOX" && $2 ~ /^[a-z0-9][a-z0-9-]*$/ { print length($2), $2 }' | sort -rn | cut -d' ' -f2)"
  if [[ -z "$hub" ]]; then
    do_log "WARN the hand pin $s is not checked: do_spl_box_pick gave no BOX line (SPL-7944, fail open)" >&2
    return 1
  fi
  for b in $hub; do
    [[ "$s" == "hand-$b-"?* || "$s" == "${b}hand-"?* ]] || continue
    [[ "$b" == *-* ]] || return 1
    printf '%s names box %s, which only do_spl_box_pick lists: a box id with dashes pins once lease.conf or SPAWN_PLACE_BOXES names it\n' "$s" "$b"
    return 0
  done
  printf '%s names no known box (known: %s); a box id is matched whole, longest first: hand-<box>-<slug> or <box>hand-<slug>\n' \
    "$s" "$(printf '%s\n' "${SPL_SPAWN_PLACE_BOXES[@]}" $hub | awk 'NF && !d[$0]++' | paste -sd' ')"
  return 0
}

# Prints why the pinned BOX takes no lane now and returns 0: its BOX line is at
# or past its overflow mark, CORDONED, DEGRADED, RECOVERING or AT CAP, or
# do_spl_box_pick marked it "not picked" for its DISK, its own per-box limits
# (MEM, LIMITS; SPL-7875), its agent window ceiling (WINDOWS, AGENTS;
# SPL-9352), a workspace it never runs (WORKSPACE, SPL-8884:
# only when the pick read BOX_PICK_WORKSPACES, which the placer never sets:
# spawn-window's last check holds such a row, SPL-9042), its hardware load (HW THROTTLE,
# every kind of row, SPL-9529: before, the mark was not read here, and a-079 and
# a-081 started on a box over its cpu pressure mark) or, with BOX_PICK_KIND,
# that vendor's weekly quota (SPL-6539). No line for it (it sent no load
# sample): held when it is cordoned (spl_spawn_place_pin_dark_cordon,
# SPL-10063), else returns 1 (spawn-window judges it). PICK_OUT is do_spl_box_pick's output when the caller
# already read it. A box's own "review-seat overflow N%" on its line (a review
# seat's pick only) is the mark judged, in place of BOX_PICK_OVERFLOW.
# SPAWN_PLACE_PIN_HIGH=1 (a row hand-pinned to BOX, no review seat: SPL-9736)
# judges the high mark of the box's band too: at or over it the row waits
# ("box <b> at N% is at or over its high mark (H%)"). No load figure, or a box
# whose free CPU decides (LOAD NOT JUDGED, spec 157 4.7): not judged, as before.
spl_spawn_place_pin_full() {  # BOX [PICK_OUT]
  local line out="${2-}"
  [[ -n "$out" ]] || out="$(spl_spawn_place_pick_out)"
  line="$(grep -E "^BOX $1 " <<<"$out" | tail -1)"
  declare -F spl_box_cordon_says >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-box-cordon.func.sh"
  [[ -n "$line" ]] || { spl_spawn_place_pin_dark_cordon "$1"; return; }
  awk -v b="$1" -v cord="$(spl_box_cordon_says "$1")" -v over="${BOX_PICK_OVERFLOW:-200}" -v hm="${SPAWN_PLACE_PIN_HIGH:-}" '{
    for (i = 1; i <= NF; i++) {
      if (!seen && $i ~ /^[0-9]+%$/) { p = $i + 0; seen = 1 }
      if ($i == "band") { split($(i + 1), h, "[.][.]"); hi = h[2] + 0 }
    }
    if (/  CORDONED /) { printf "box %s", cord; exit 0 }
    if (/DEGRADED/) { printf "box %s is DEGRADED", b; exit 0 }
    if (match($0, /RECOVERING \([^)]*\)/)) { printf "box %s is %s: no new lanes until its hold ends", b, substr($0, RSTART, RLENGTH); exit 0 }
    if (match($0, /DISK [^ ]+ [0-9]+% >= [0-9]+%: not picked/)) { printf "box %s %s", b, substr($0, RSTART, RLENGTH); exit 0 }
    if (match($0, /  (MEM|LIMITS|WORKSPACE|WINDOWS|AGENTS|OWN RUN) [^:]+: not picked/)) { printf "box %s %s", b, substr($0, RSTART + 2, RLENGTH - 2); exit 0 }
    if (match($0, /  HW THROTTLE [^:]+: not picked/)) { printf "box %s %s", b, substr($0, RSTART + 2, RLENGTH - 2); exit 0 }
    if (match($0, /review-seat overflow [0-9]+%/)) over = substr($0, RSTART + 21) + 0
    if (match($0, /[a-z0-9_-]+ weekly (unknown, its own mark [0-9]+%|[0-9]+% >= [0-9]+%): not picked/)) { printf "box %s %s", b, substr($0, RSTART, RLENGTH); exit 0 }
    if (match($0, /lanes [0-9]+\/[0-9]+ \([^)]*\), AT LANE CAP: not picked/)) { printf "box %s %s", b, substr($0, RSTART, RLENGTH); exit 0 }
    if (match($0, /  NO ROOM \(/)) { r = substr($0, RSTART + 2); printf "box %s %s", b, substr(r, 1, index(r, "): not picked") + 12); exit 0 }
    if (/AT CAP/) { printf "box %s is at its CI-busy agent cap", b; exit 0 }
    if (!/  LOAD NOT JUDGED/ && seen && hi > 0 && p >= hi * over / 100) { printf "box %s at %d%% is past its overflow mark (%d%%, %d%% of its high %d%%)", b, p, hi * over / 100, over, hi; exit 0 }
    if (hm == 1 && !/  LOAD NOT JUDGED/ && seen && hi > 0 && p >= hi) { printf "box %s at %d%% is at or over its high mark (%d%%)", b, p, hi; exit 0 }
    exit 1 }' <<<"$line"
}

# SPL-10063: "box <spl_box_cordon_says>" and 0 when BOX, which has no BOX line,
# is cordoned here or by another box (spl_box_cordon_fleet), else 1. The other
# boxes' cordons come from the hub rows the run's box pick already read, never a
# read per row; without them this box's own markers decide and one line says so.
spl_spawn_place_pin_dark_cordon() {  # BOX
  local f="${SPAWN_PLACE_RUN_DIR:-}/reads/rows" rows=""
  if [[ -n "${SPAWN_PLACE_RUN_DIR:-}" && -s "$f" ]]; then rows="$(<"$f")"
  else do_log "INFO box $1 has no BOX line and the hub rows were not read: only the cordons of this box are judged (SPL-10063)" >&2; fi
  spl_box_cordon_fleet "$rows" "${LANE_BOX_ROW_ID:-BOX-0}" "${LANE_BOX:-${ASKS_BOX:-}}" | jq -e --arg b "$1" 'has($b)' >/dev/null || return 1
  printf 'box %s' "$(spl_box_cordon_says "$1")"
}

# THE HIGH MARK HOLDS A NEW AUTHOR LANE (SPL-10222; HUM-10: "Above: start
# nothing new"). An author row with no pin of its own starts on no box at or
# over the high mark of its band, whatever the other boxes read; it waits in line.
# Until then it waited only while another box was under its LOW mark (SPL-9730),
# so with all boxes busy it started on one at 89 % (band 70..85, 2026-12-30).
# The band reads load5, also on a box whose free CPU lifts the overflow mark
# (LOAD NOT JUDGED). A ci, land, review seat or takeover row
# (spl_spawn_place_author_row) and a hand-pinned row (spl_spawn_place_pin_full)
# keep their own marks. A box with no BOX line is not judged here. The callers:
#   - a home placer's tick and an own run: spl_spawn_place_pin_hold;
#   - the orch holder's tick: spl_spawn_place_high_hold, and the launcher's own
#     pick (BOX_PICK_HIGH) for a row that names no box;
#   - all three, right before a launch on a named box: spl_spawn_place_last_look;
#   - with OWN_BOX (spl_spawn_place_own_run_hold, SPL-10080): only while that
#     box, whose own run is on, is under its low mark.
# Prints why box SPAWN_PLACE_ONLY_BOX (OWN_BOX: this one) does not take ROW, and
# the box under its band that does, if one is; 1 = it is not held.
spl_spawn_place_home_over() {  # ROW SEAT PICK_OUT [OWN_BOX]
  local why here="${SPAWN_PLACE_ONLY_BOX:-}" own="${4:-}"
  [[ -z "$own" ]] || here="${ASKS_BOX:-}"
  [[ -n "$here" && "$2" != 1 ]] || return 1
  SPAWN_PLACE_ONLY_BOX="" spl_spawn_place_pin_r "$(jq -r '.placement // "" | sub("^[^:]*:"; "")' <<<"$1")"
  [[ -z "$REPLY" ]] || return 1
  why="$(awk -v b="$here" -v own="$own" '$1 == "BOX" {
    p = lo = hi = ""
    for (i = 3; i <= NF; i++) {
      if (p == "" && $i ~ /^[0-9]+%$/) p = $i + 0
      if ($i == "band") { split($(i + 1), h, "[.][.]"); lo = h[1] + 0; hi = h[2] + 0 }
    }
    if (p == "" || hi == "") next
    if (own != "") sub(/  OWN RUN [^:]+: not picked/, "")  # it keeps the holder out, not the row
    if ($2 == b) { if (p >= hi) over = p "% of its cores, over its high mark " hi "%" }
    else if ((own == "" || $2 == own) && p < lo && !/not picked|  CORDONED |  DEGRADED |  RECOVERING |AT CAP/ && under == "") under = $2 " is under its band (" p "% < " lo "%)"
  } END { if (over == "" || (own != "" && under == "")) exit 1; printf "box %s is at %s", b, over; if (under != "") printf ", while %s: %s starts it there", under, (own == "" ? "the orch holder" : "its own run") }' <<<"$3")" || return 1
  spl_spawn_place_author_row "$1" || return 1
  printf '%s' "$why"
}

# 2e'. SPL-10080: the holder's picks leave a box whose own run is on out
# (BOX_PICK_OWN_RUNS), so its load counted for nothing: on 2026-12-30 the pick
# named the holder's box at 86 % and 115 % of its cores while such a box was at
# 60 %, and two author lanes started there. Now an author row with no pin, whose
# pick is this box at or over its high mark, stays in line while such a box that
# can take it is under its low mark: that box's own run starts it, never the
# holder. The holder cannot see all that may keep the row off there (a start that
# failed, a brief that did not come), so it waits SPAWN_PLACE_OWN_RUN_MIN (30) at
# most, then any box under its high mark may start it, this one only once it is
# under its own (spl_spawn_place_high_hold, SPL-10222). <asks dir>/.place.own:
# "<ask id>\t<since>" per row this stands for. Prints ROWS minus the held ones.
spl_spawn_place_own_run_hold() {  # MARKED ROWS
  local id vendor slug row kind u why f now since seat seats min="${SPAWN_PLACE_OWN_RUN_MIN:-30}" stand="" held=()
  local -A outs=()
  [[ -n "${BOX_PICK_OWN_RUNS:-}" && -z "${SPAWN_PLACE_ONLY_BOX:-}" ]] || { printf '%s\n' "$1"; return 0; }
  [[ "$min" =~ ^(0|[1-9][0-9]{0,3})$ ]] || min=30
  f="$(spool_asks_dir)/.place.own"; now="$(date +%s)"
  seats="$(spl_spawn_place_seats "$1" | jq -r '.[].ask_id')"
  while IFS=$'\t' read -r id vendor slug; do
    spl_spawn_place_pin_r "$slug"
    [[ -z "$REPLY" ]] || continue
    kind="$vendor"; [[ "$kind" != agy ]] || kind=""
    [[ -v "outs[_$kind]" ]] || outs[_$kind]="$(BOX_PICK_KIND="$kind" BOX_PICK_REVIEW_SEAT=0 spl_spawn_place_pick_out)"
    grep -q "^pick=$ASKS_BOX " <<<"${outs[_$kind]}" || continue
    seat=0; ! spl_spawn_place_pin_seat "$seats" "$id" "$slug" || seat=1
    row="$(jq -c --arg i "$id" 'first(.[] | select(.ask_id == $i))' <<<"$1")" why=""
    for u in $BOX_PICK_OWN_RUNS; do
      why="$(spl_spawn_place_home_over "$row" "$seat" "${outs[_$kind]}" "$u")" && spl_spawn_place_own_run_takes "$row" "$vendor" "$slug" "$u" && break
      why=""
    done
    [[ -n "$why" ]] || continue
    since="$(awk -F'\t' -v a="$id" '$1 == a { print $2; exit }' "$f" 2>/dev/null)"; since="${since:-$now}"
    stand+="$id"$'\t'"$since"$'\n'
    if (( now - since >= min * 60 )); then
      do_log "INFO ask ${id:0:8}: $why, but $u did not take it in $min min: any box under its high mark may start it now (SPL-10080)" >&2
      continue
    fi
    spl_spawn_place_wait "$id" "own run: $why (SPL-10080)"
    do_log "INFO hold: ask ${id:0:8}: $why; it stays queued (SPL-10080)" >&2
    held+=("$id")
  done < <(jq -r '.[] | select(.state == "queued" and ._l and ((._b // "") == "")) | "\(.ask_id)\t\(if (.placement | test(":")) then (.placement | sub(":.*$"; "")) else "" end)\t\(.placement | sub("^[^:]*:"; ""))"' <<<"$1")
  if [[ -n "$stand" ]]; then printf '%s' "$stand" >"$f"; else rm -f "$f"; fi
  jq -c --argjson h "$(spl_spawn_place_json_ids "${held[@]}")" '[.[] | select(.ask_id as $i | $h | index($i) | not)]' <<<"$1"
}

# "box <BOX> at N% is at or over its high mark (H%)" and 0 when PICK_OUT says so.
spl_spawn_place_at_high() {  # BOX PICK_OUT
  awk -v b="$1" '$1 == "BOX" && $2 == b { p = hi = ""
      for (i = 3; i <= NF; i++) { if (p == "" && $i ~ /^[0-9]+%$/) p = $i + 0; if ($i == "band") { split($(i + 1), h, "[.][.]"); hi = h[2] + 0 } } }
    END { if (p == "" || hi == "" || p < hi) exit 1; printf "box %s at %d%% is at or over its high mark (%d%%)", b, p, hi }' <<<"$2"
}

# The box PICK_OUT's pick names, "" for hold, nokind or no pick line.
spl_spawn_place_picked() {  # PICK_OUT
  sed -n 's/^pick=\([a-z0-9][a-z0-9-]*\).*$/\1/p' <<<"$1" | tail -1 | grep -vxE 'hold|nokind'
}

# 2g'. SPL-10222: the orch holder's tick. A plain author row with no pin whose
# box (_b, else the pick for its vendor) is at or over its high mark goes to
# the box the pick names among those under theirs (BOX_PICK_HIGH=1): as _b when
# a hold had named the box, else by the launcher's own pick. None: it stays
# queued, out of this tick's line, so it holds no other row there. At priority
# 1 it then asks for the pause a row pinned to that full box asks for
# (spl_spawn_place_pin_p1, SPL-9736), but not while a box whose own run is on
# may take it. Prints ROWS minus the held ones. The pick is read once per vendor
# and the mark once per box and vendor, an empty answer too: a queued row that
# is not held starts no process here (SPL-7555).
spl_spawn_place_high_hold() {  # MARKED ROWS
  local id vendor slug b box row kind why alt u line seats held=() to='{}' p1done=0
  local -A outs=() highs=() picks=() overs=() alts=()
  [[ -z "${SPAWN_PLACE_ONLY_BOX:-}" ]] || { printf '%s\n' "$1"; return 0; }
  seats="$(spl_spawn_place_seats "$1" | jq -r '.[].ask_id')"
  while IFS=$'\x1f' read -r id vendor slug b; do
    spl_spawn_place_pin_r "$slug"; [[ -z "$REPLY" ]] || continue
    kind="$vendor"; [[ "$kind" != agy && "$kind" != mistral ]] || kind=""
    if [[ ! -v "outs[_$kind]" ]]; then
      outs[_$kind]="$(BOX_PICK_KIND="$kind" BOX_PICK_REVIEW_SEAT=0 spl_spawn_place_pick_out)"
      picks[_$kind]="$(spl_spawn_place_picked "${outs[_$kind]}")"
    fi
    box="${b:-${picks[_$kind]}}"
    [[ -v "overs[$box:$kind]" ]] || overs[$box:$kind]="$(spl_spawn_place_at_high "$box" "${outs[_$kind]}")"
    why="${overs[$box:$kind]}"
    [[ -n "$why" ]] && ! spl_spawn_place_pin_seat "$seats" "$id" "$slug" || continue
    row="$(jq -c --arg i "$id" 'first(.[] | select(.ask_id == $i))' <<<"$1")"
    spl_spawn_place_author_row "$row" || continue
    if [[ ! -v "highs[_$kind]" ]]; then
      highs[_$kind]="$(BOX_PICK_HIGH=1 BOX_PICK_KIND="$kind" BOX_PICK_REVIEW_SEAT=0 spl_spawn_place_pick_out)"
      alts[_$kind]="$(spl_spawn_place_picked "${highs[_$kind]}")"
      ! spl_spawn_place_at_high "${alts[_$kind]}" "${highs[_$kind]}" >/dev/null || alts[_$kind]=""
    fi
    alt="${alts[_$kind]}"
    if [[ -n "$alt" ]]; then
      [[ -n "$b" ]] || continue
      [[ -n "$(spl_spawn_place_agy_not_in "$vendor" "$alt" "$slug")" ]] || { to="$(jq -c --arg i "$id" --arg b "$alt" '.[$i] = $b' <<<"$to")"; continue; }
    fi
    alt=""
    for u in ${BOX_PICK_OWN_RUNS:-}; do
      line="$(grep "^BOX $u " <<<"${outs[_$kind]}" | sed 's/  OWN RUN [^:]*: not picked//')"
      [[ -n "$line" ]] && ! SPAWN_PLACE_PIN_HIGH=1 spl_spawn_place_pin_full "$u" "$line" >/dev/null && spl_spawn_place_own_run_takes "$row" "$vendor" "$slug" "$u" && alt="$u" && break
    done
    spl_spawn_place_wait "$id" "no room: $why, and $([[ -n "$alt" ]] && echo "$alt starts its rows itself" || echo "no box that takes the row is under its own") (SPL-10222)"
    do_log "INFO hold: ask ${id:0:8}: $why; it stays queued, the next row goes (SPL-10222)" >&2
    held+=("$id")
    [[ -n "$alt" ]] || (( p1done == 1 )) || ! spl_spawn_place_pin_p1 "$1" "$id" "$box" "$why" || p1done=1
  done < <(jq -r '.[] | select(.state == "queued" and ._l) | (.placement // "") as $p
    | [.ask_id, (if ($p | test(":")) then ($p | sub(":.*$"; "")) else "" end), ($p | sub("^[^:]*:"; "")), ._b // ""] | join("\u001f")' <<<"$1")
  jq -c --argjson h "$(spl_spawn_place_json_ids "${held[@]}")" --argjson to "$to" \
    '[.[] | select(.ask_id as $i | $h | index($i) | not) | if $to[.ask_id] then ._b = $to[.ask_id] else . end]' <<<"$1"
}

# 0 = nothing the holder can see keeps ROW off BOX, whose own run is on, but
# its BOX line (spl_spawn_place_home_over): its agy is in, the brief names no
# other box ("Box: <box> ONLY"), its never_workspaces does not list the row's
# workspace. Limits that do not read: 1.
spl_spawn_place_own_run_takes() {  # ROW VENDOR SLUG BOX
  local brief only own cnf app ws
  [[ -z "$(spl_spawn_place_agy_not_in "$2" "$4" "$3")" ]] || return 1
  spl_spawn_place_brief_r "$3"; brief="$REPLY"
  [[ -n "$brief" ]] || return 0
  only="$(sed -nE 's/^[-*_ ]*Box:[*_ ]*([a-z0-9][a-z0-9.-]*)[*_ ]+only\b.*/\1/Ip' "$brief" | sed -n 1p)"
  [[ -z "$only" || "${only,,}" == "$4" ]] || return 1
  declare -F spl_lane_workspaces >/dev/null || source "$PROJ_PATH/lib/bash/funcs/spl-box-limits.func.sh"
  app="$(basename "$PROJ_PATH")"; app="${app%-orc}"
  cnf="${BOX_PICK_CNF:-$APP_PATH/$app-cnf/$app/all.env.yaml}"
  own="$(SPL_PRIVATE_WARN=0 spl_box_limits "$cnf" 2>/dev/null)" || return 1
  spl_box_ws_listed "$own" "$4" || return 0
  ws="$(spl_lane_workspaces "$brief" "$(jq -r '.discussion // ""' <<<"$1")" "$(spl_brief_workspaces "$brief" | paste -sd, -)" 2>/dev/null)"
  ! spl_box_ws_never "$own" "$4" "$ws" >/dev/null
}

# 0 = ROW is a plain author row: no ci row and no revrow (land, review seat,
# takeover: spl_spawn_place_review_row_jq). The launch drops a row's marks, so
# a LAND brief is read here again (_d).
spl_spawn_place_author_row() {  # ROW
  local row="$1"
  spl_spawn_place_brief_r "$(jq -r '.placement // "" | sub("^[^:]*:"; "")' <<<"$row")"
  [[ -z "$REPLY" ]] || ! spl_spawn_place_land_brief "$REPLY" || row="$(jq -c '._d = true' <<<"$row")"
  jq -e '(.class // "") != "ci"' >/dev/null <<<"$row" || return 1
  ! jq -e "$(spl_spawn_place_review_row_jq)revrow" >/dev/null <<<"$row" || ! spl_spawn_place_review_row_ok "$row"
}

# What the load of BOX reads in PICK_OUT, for the launch line (SPL-9529): its
# BOX line's load, band and idle and, for this box, the governor's kept reading
# (spl_box_hwload_note).
spl_spawn_place_reading() {  # BOX PICK_OUT
  local r
  declare -F spl_box_hwload_note >/dev/null || source "$PROJ_PATH/lib/bash/funcs/spl-box-hwload.func.sh"
  r="$(awk -v b="$1" '$1 == "BOX" && $2 == b { r = ""
      for (i = 3; i <= NF; i++) {
        if (r == "" && $i ~ /^[0-9]+%$/) r = "load5 " $i " of cores"
        if ($i == "band") r = r ", band " $(i + 1)
        if ($i == "idle") { r = r ", idle " $(i + 1); break } }
    } END { print r }' <<<"$2")"
  [[ "$1" != "${ASKS_BOX:-}" ]] || r="${r:+$r, }$(spl_box_hwload_note)"
  printf '%s' "${r:-no load reading}"
}

# 4a. THE LAST LOOK (SPL-9529): BOX, which the launch names (SPAWN_BOX, so
# spawn-window asks no pick), is read once more right before the start. A tick
# reads its boxes once and may launch 2 min later: on 2026-12-25 two lanes
# started on a box cordoned in between. 0 = BOX takes no lane now
# (spl_spawn_place_pin_full): the ask is back in line with the reason. 1 = go,
# the load read in SPAWN_PLACE_READ. No BOX: 1, the launcher's own pick judges.
# A "Box-only:" row (SPL-10169) starts on no other box, nor on one with no line.
spl_spawn_place_last_look() {  # HOLDER ID VENDOR SEAT OVF BOX [ROW]
  local kind="$3" out why slug
  SPAWN_PLACE_READ=""
  slug="$(jq -r '.placement // "" | sub("^[^:]*:"; "")' <<<"${7:-null}" 2>/dev/null)"
  [[ -n "$6" ]] || spl_spawn_place_box_only_why "$slug" "" "" >/dev/null || return 1
  [[ "$kind" != agy ]] || kind=""
  out="$(BOX_PICK_KIND="$kind" BOX_PICK_REVIEW_SEAT="$4" SPAWN_PLACE_PICK_FRESH=1 spl_spawn_place_pick_out)"
  SPAWN_PLACE_READ="$(date -u +%H:%M:%SZ) $(spl_spawn_place_reading "$6" "$out")"
  if ! why="$(BOX_PICK_OVERFLOW="${5:-200}" spl_spawn_place_pin_full "$6" "$out")" && ! why="$(spl_spawn_place_box_only_why "$slug" "$6" "$out")" &&
     ! why="$(SPAWN_PLACE_ONLY_BOX="${SPAWN_PLACE_ONLY_BOX:-$6}" spl_spawn_place_home_over "${7:-null}" "$4" "$out")"; then
    # SPL-9542: a start by the fill, only while the box is still under its band
    [[ "${SPAWN_PLACE_FILL_NOW:-}" == "$6" ]] && ! spl_spawn_place_fill_judge "$6" "$out" || return 1
    why="${REPLY:-it is not under its load band any more, with the starts that are coming} (SPL-9542)"
  fi
  spl_spawn_q_op queue "$2" "$1" >/dev/null
  spl_spawn_place_wait "$2" "pinned to ${6:-none}: $why"
  do_log "INFO hold: ask ${2:0:8}: $why, read again before the launch ($SPAWN_PLACE_READ); it stays queued"
}

# The load the lane ID was started on: the last look's, else the launcher's own
# load pick line in OUT.
spl_spawn_place_launch_note() {  # ID AGENT OUT
  local r="${SPAWN_PLACE_READ:-}"
  [[ -n "$r" ]] || r="$(sed -n 's/^spawn-window: .*load target: //p' <<<"$3" | sed -n 1p)"
  do_log "INFO ask ${1:0:8} started as $2 on this load: ${r:-no reading (the launcher named none)}"
}

# 4. Take the head: placing, then launch it or hand it to the holder. A head
# pinned to a full box never gets here (spl_spawn_place_pin_hold). The launch
# box (SPAWN_BOX) is the row's _b when a hold set one (an agy target, a review
# seat's pin fall-over, SPL-6617), else its pin, else none. An ask claimed or
# closed since the tick's read is not placed (spl_spawn_place_unclaimed, its
# return code). Returns 10 when the launcher says HOLD, 11 when the start's result
# is not known (SPL-9730): .place.last is then put back as it was, neither burns
# a gap slot (SPL-4265); after 11 the step ends, a further start of the run goes
# only to a box under its band.
spl_spawn_place_take() {  # HOLDER HEAD
  local holder="$1" id place hub_place brief vendor closed="" ps=() last prev rc=0 box
  ! spl_spawn_place_closed_hold "$(jq -r '.ask_id' <<<"$2")" "" || return 10  # SPL-10341: before the claim
  spl_spawn_place_drop_archived "$holder" "$2" && return 10
  # spec 179 5.2 row 5: paused since the tick's hold read -> held, the next row
  [[ "$(spl_spawn_place_paused_hold "[$2]" take)" != "[]" ]] || return 10
  id="$(jq -r '.ask_id' <<<"$2")"; SPAWN_PLACE_TRIED+=" $id"
  spl_spawn_place_full_box "$2" ||
    { spl_spawn_place_reason "$id" "no box that may take this row has room (SPL-9352)"; do_log "INFO ask ${id:0:8} waits: ${SPAWN_PLACE_FULL_HERE:+$SPAWN_PLACE_FULL_HERE is at its agent window ceiling and }no other box takes this row (SPL-9352$(sed 's/..*/; it stays off &, SPL-9542/' <<<"$(spl_spawn_place_failed_boxes "$2")"))"; return 10; }
  local full_box="$REPLY"
  IFS=$'\x1f' read -r place hub_place < <(jq -r '[.placement // "", ._hp // .placement // ""] | join("\u001f")' <<<"$2")
  mapfile -t ps < <(spl_spawn_place_slug "${place#*:}")
  spl_spawn_place_brief_r "${place#*:}"; brief="$REPLY"
  declare -F spl_spawn_q_issue_reuse >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-queue-issue.func.sh"
  [[ -z "$place" || -z "$brief" ]] || spl_spawn_q_issue_reuse "$2" "$brief"  # SPL-8780: the row's issue, never a second one
  [[ -z "$place" || -z "$brief" ]] || closed="$(spl_spawn_place_epic_closed "$brief")"
  [[ "$closed" != *$'\t'auto-closed ]] || closed="$(spl_spawn_place_reopen "$brief" "${place#*:}" "${closed%$'\t'auto-closed}")"
  [[ -n "$closed" || -z "$place" || -z "$brief" ]] || closed="$(spl_spawn_place_origin_closed "$brief")"
  [[ -n "$closed" || -z "$place" || -z "$brief" ]] || closed="$(spl_spawn_place_no_links "$2" "$brief")"
  spl_spawn_place_unclaimed "$id" "$hub_place" || return $?
  spl_spawn_place_ack "$id" "$holder" || { rc=$?; (( rc == 10 )) || rc=0; return "$rc"; }
  spl_spawn_place_still_ours "$holder" "$id" "$hub_place" || return $?
  if [[ -n "$place" && -n "$brief" && -z "$closed" ]] && ! vendor="$(spl_spawn_place_vendor "${place%%:*}" "$brief" "$id")"; then
    spl_spawn_place_hand "$holder" "$2" "$vendor"
  elif [[ -n "$place" && -n "$brief" && -z "$closed" ]]; then
    last="$(spool_asks_dir)/.place.last"
    prev="$(stat -c %Y "$last" 2>/dev/null)"
    touch "$last"
    spl_spawn_place_category "$holder" "$id" "$brief"
    box="$(jq -r '._b // ""' <<<"$2")"
    [[ -z "$full_box" ]] || box="$full_box"  # SPL-9352: never this full box, never a fallback to it
    spl_spawn_place_launch "$holder" "$2" "$vendor" "${ps[1]}" "$brief" "${box:-${ps[0]}}" || rc=$?
    (( rc == 10 || rc == 11 )) || return "$rc"
    if [[ -n "$prev" ]]; then touch -d "@$prev" "$last"; else rm -f "$last"; fi
    return "$rc"
  else
    spl_spawn_place_hand "$holder" "$2" "$(if [[ -n "$closed" ]]; then echo "$closed"; elif [[ -z "$place" ]]; then echo "no placement was recorded"; else echo "no brief file for ${place#*:} under ${SPAWN_PLACE_BRIEF_DIR:-$SPOOL_ROOT/dispatch/briefs}"; fi)"
  fi
}

# 4. Is ask ID still queued on the hub, read right before the placer's ack
# (SPL-7908)? Every pick path (head, ci, blocker, review seat, band, the next
# row after a HOLD) launches through spl_spawn_place_take, so through this
# read. The hub's ack refuses another placer's claim (ask_held), but a hand
# placement by the holder claims as the placer's own id, and a tick reads the
# queue once, at its start: on 2026-12-13 ask 69e0998c was claimed and placed
# by hand during a tick, and the placer then placed it again. What
# is left of that window is the time between this read and the ack after it.
# 0 = queued, go on; 1 = the hub did not answer: the tick ends; 10 = claimed
# (placing: it holds only itself, SPL-9542) or no longer in the queue (placed,
# declined, paused): skipped, the next row goes. Also 10: queued again with
# another placement than HUB_PLACEMENT, the one this tick read at the hub
# (SPL-7786: agy -> claude, seated as agy 58 s later); the holds judged the old
# vendor and box, so the next tick judges the new one.
# The fields are joined with \x1f: an empty acked_by folds away between blanks.
spl_spawn_place_unclaimed() {  # ASK_ID HUB_PLACEMENT
  local out state by now
  out="$(spl_asks_hub list --fleet "$LANE_FLEET" --role orch 2>/dev/null)" &&
    out="$(jq -er --arg i "$1" '.asks | arrays | (map(select(.ask_id == $i)) | .[0] // {}) | [.state // "closed", .acked_by // "?", .placement // ""] | join("\u001f")' <<<"$out" 2>/dev/null)" ||
    { do_log "WARN the hub did not answer the read of ask ${1:0:8} before its launch: nothing placed this tick"; return 1; }
  IFS=$'\x1f' read -r state by now <<<"$out"
  case "$state" in
    queued)
      [[ "$now" != "$2" ]] || return 0
      do_log "INFO ask ${1:0:8} was queued again as ${now:-no placement} since this tick read it as ${2:-no placement}: not started, the next tick judges it (SPL-7786)"
      return 10 ;;
    acked) do_log "INFO ask ${1:0:8} is claimed by $by since this tick read the queue: not placed a second time (SPL-7908)"; return 10 ;;
  esac
  do_log "INFO ask ${1:0:8} left the queue since this tick read it: not placed ($state, SPL-7908)"
  return 10
}

# 4. The placer's ack of ask ID (SPL-9867). 0 = taken; 10 = ask_held, another
# placer acked it between the read above and this ack: that one starts it, so
# only this row is skipped, the next row goes, up to SPAWN_PLACE_HOLD_TRIES as
# after a HOLD; before, a lost race ended the whole round with nothing started.
# 1 = any other refusal, or no answer: the step ends, as before.
spl_spawn_place_ack() {  # ASK_ID HOLDER
  local said rc=0
  said="$(spl_spawn_q_op ack "$1" "$2" 2>&1 >/dev/null)" || rc=$?
  [[ -z "$said" ]] || printf '%s\n' "$said" >&2
  (( rc != 0 )) || return 0
  [[ "$said" == *"hub refused: ask_held"* ]] || return 1
  do_log "INFO ask ${1:0:8}: another placer took it first: skipped, the next row goes (SPL-9867)"
  return 10
}

# 4. SPL-8624: is ask ID still this placer's, read again on the hub after its
# ack and right before the launch, and has no box already answered a spawn of
# it? On 2026-12-19 the box2 placer acked ask 865e7630 and launched a second
# seat while c-294@sat, placed for it by spawn-remote at 16:39Z, had answered
# "ok" at 16:40Z (cron.out 186852-186854: the close was refused, ask_closed,
# "placed: c-294@sat"). 0 = acked by HOLDER and no reply: launch; 10 = not
# launched, one INFO line, the next row goes: closed, declined, paused, back
# in line or acked by another holder since the ack, or a spawn-reply names
# its seat (spl_spawn_place_replied: then closed as placed with that seat);
# 1 = the hub did not answer: nothing launched, the row stays placing.
# Queued again with another placement than HUB_PLACEMENT between the read
# before the ack and the ack (SPL-7786): put back in line at its place, 10.
spl_spawn_place_still_ours() {  # HOLDER ASK_ID HUB_PLACEMENT
  local out state by now seat
  out="$(spl_asks_hub list --fleet "$LANE_FLEET" --role orch 2>/dev/null)" &&
    out="$(jq -er --arg i "$2" '.asks | arrays | (map(select(.ask_id == $i)) | .[0] // {}) | [.state // "closed", .acked_by // "-", .placement // ""] | join("\u001f")' <<<"$out" 2>/dev/null)" ||
    { do_log "WARN the hub did not answer the read of ask ${2:0:8} after its ack: not launched this tick, it stays placing (SPL-8624)"; return 1; }
  IFS=$'\x1f' read -r state by now <<<"$out"
  if [[ "$state" != acked || "$by" != "$1" ]]; then
    do_log "INFO ask ${2:0:8} is no longer this placer's since its ack ($state, acked by ${by:--}): not launched (SPL-8624)"
    return 10
  fi
  if [[ "$now" != "$3" ]]; then
    do_log "INFO ask ${2:0:8} was queued again as ${now:-no placement} since this tick read it as ${3:-no placement}: put back in line, the next tick judges it (SPL-7786)"
    spl_spawn_q_requeue "$2" "$1" || :
    return 10
  fi
  seat="$(spl_spawn_place_replied "$1" | awk -F'\t' -v i="$2" '$1 == i { s = $2 } END { print s }')"
  [[ -n "$seat" ]] || return 0
  do_log "INFO ask ${2:0:8}: a spawn-reply says $seat runs it: closed as placed, not launched again (SPL-8624)"
  spl_spawn_placed_close "$2" "$1" "$seat" >&2
  return 10
}

# SPL-8624: "<ask_id>\t<ID>@<box>" per ask a box answered "ok" for: a
# spawn-request (spawn-remote.sh) carrying "ask: <id>" in its head and the
# spawn-reply "status: ok" whose "request:" is that request's msg_id, both in
# HOLDER's inbox, outbox or archive, written in the last
# SPAWN_PLACE_REPLY_MIN (default 240) minutes. A late reply used to reach
# nobody: the placer had put the row back in line (spawn-window exit 8 on
# spawn-remote exit 5), or the row stayed placing until a hand close.
# Each file is judged by itself (SPL-10403, as SPL-10400): one that is not
# whole JSON costs only itself and one WARN that names it. One jq for them
# all; grep -H ends each file's last line, which jq -R would join to the next.
spl_spawn_place_replied() {  # HOLDER
  local me="${1%@*}" d line
  local -a dirs=()
  for d in inbox outbox archive; do [[ -d "$SPOOL_ROOT/$me/$d" ]] && dirs+=("$SPOOL_ROOT/$me/$d"); done
  (( ${#dirs[@]} > 0 )) || return 0
  find "${dirs[@]}" -maxdepth 1 -type f -name '*.json' -mmin "-${SPAWN_PLACE_REPLY_MIN:-240}" -print0 2>/dev/null |
    xargs -0r grep -lE 'spawn-(request|reply) v1' 2>/dev/null | tr '\n' '\0' |
    { LC_ALL=C xargs -0r grep -aH '' -- 2>/dev/null || :; } |
    jq -Rnr 'def f($k): map(select(startswith($k + ": "))) | (.[0] // "") | ltrimstr($k + ": ");
      reduce (inputs | split(".json:")) as $l ({}; .[$l[0] + ".json"] += [$l[1:] | join(".json:")])
      | to_entries[] | .key as $p | (.value | map(select(test("\\S")))) as $t
      | (try [$t | join("\n") | fromjson] catch (try [$t[] | fromjson] catch null)) as $v # one value, else one a line
      | if $v == null or $v == [] then "BAD\t\($p)" else $v[] | try (
      ((.body // "") | split("\n")) as $l | ($l | .[0:($l | index("---") // length)]) as $h
      | if $h[0] == "spawn-request v1" then "Q\t\(.msg_id // "")\t\($h | f("ask"))"
        elif $h[0] == "spawn-reply v1" and ($h | index("status: ok")) then "R\t\($h | f("request"))\t\($h | f("agent"))"
        else empty end) catch empty end' 2>/dev/null |
    while IFS= read -r line; do
      if [[ "$line" == BAD$'\t'* ]]; then do_log "WARN ${line#*$'\t'} is not whole JSON: no spawn request or reply read from it (SPL-10403)" >&2; else printf '%s\n' "$line"; fi
    done |
    awk -F'\t' '$2 != "" && $3 != "" { if ($1 == "Q") q[$2] = $3; else r[$2] = $3 }
      END { for (m in r) if ((m in q) && r[m] ~ /^[a-zA-Z0-9-]+@[a-z0-9][a-z0-9-]*$/) print q[m] "\t" r[m] }'
}

# 1. SPL-8624: a row of ROWS a box already answered "ok" for is closed as
# placed with that seat (spl_spawn_placed_close: the sender told, an R7
# seat's reviewer set), never launched again, never left placing until a
# hand close or SPAWN_PLACE_LOCK_MIN. Queued rows and rows HOLDER acked
# (placing); a row another holder acked is that holder's. 0 = one closed.
spl_spawn_place_replied_close() {  # HOLDER ROWS
  local id seat n=0
  local -A map=()
  while IFS=$'\t' read -r id seat; do [[ -n "$id" ]] && map[$id]="$seat"; done < <(spl_spawn_place_replied "$1")
  (( ${#map[@]} > 0 )) || return 1
  while IFS= read -r id; do
    [[ -n "$id" && -n "${map[$id]:-}" ]] || continue
    do_log "INFO ask ${id:0:8}: a spawn-reply says ${map[$id]} runs it: closed as placed (SPL-8624)"
    spl_spawn_placed_close "$id" "$1" "${map[$id]}" >&2 && { spl_spawn_place_failed_clear "$id" "${map[$id]#*@}"; n=$((n + 1)); }
  done < <(jq -r --arg by "$1" '.[] | select(.state == "queued" or (.state == "acked" and (.acked_by // "") == $by)) | .ask_id' <<<"$2")
  (( n > 0 ))
}

# The topic a row works for, for the archive read: its discussion (a full or
# an 8-hex id), else its topic when that is a full id or dispatch-<topic8>;
# nothing for any other task name.
spl_spawn_place_row_topic() {  # ROW
  local t
  t="$(jq -r '.discussion // ""' <<<"$1")"
  [[ "$t" =~ ^[0-9a-f]{8}((-[0-9a-f]{4}){3}-[0-9a-f]{12})?$ ]] && { printf '%s' "$t"; return 0; }
  t="$(jq -r '.topic // ""' <<<"$1")"
  if [[ "$t" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]]; then printf '%s' "$t"
  elif [[ "$t" =~ ^dispatch-([0-9a-f]{8})$ ]]; then printf '%s' "${BASH_REMATCH[1]}"
  fi
}

# The archive state of TOPIC (a full or an 8-hex id): the one read of the
# placer (spl_spawn_place_drop_archived), the enqueue and the queue view
# (SPL-5671). SPAWN_PLACE_ARCHIVED_CMD <topic> replaces `spool lane --archived
# --topic` (tests). 0 = archived, its archived-at on stdout; 1 = live; 2 = no
# readable answer, its last line on stdout; 3 = an older binary or hub that
# ignored --topic.
spl_spawn_topic_archived() {  # TOPIC
  local out at
  if [[ -n "${SPAWN_PLACE_ARCHIVED_CMD:-}" ]]; then
    out="$($SPAWN_PLACE_ARCHIVED_CMD "$1" 2>&1)"
  else
    out="$(spl_lane_hub --fleet "$LANE_FLEET" --archived --topic "$1" 2>&1)"
  fi
  if ! jq -e '.lanes | type == "array"' >/dev/null 2>&1 <<<"$out"; then
    tail -1 <<<"$out" | cut -c1-160
    return 2
  fi
  at="$(jq -r '.topic_archived_at // ""' <<<"$out")"
  [[ -z "$at" ]] || { printf '%s\n' "$at"; return 0; }
  # a topic read always answers no lanes on a hub with SPL-4955: lanes prove
  # that an older binary or hub ignored --topic
  jq -e '.lanes | length > 0' >/dev/null 2>&1 <<<"$out" && return 3
  return 1
}

# Spec 179 (row B4): the topics ROW works for, one per line, for the pause
# read (5.2 rows 4-5): spl_spawn_place_row_topic, then the Ask-Topic:,
# Discussion:, Topic: and Task: lines of its placement's brief, bare or bold
# (**Topic:**), as spl_archived_seat_binding reads them (a full or an 8-hex
# id, or dispatch-<topic8>). An 8-hex id that a listed full id starts with is
# left out: one read per topic.
spl_spawn_place_row_topics() {  # ROW
  spl_spawn_place_topics_r pause "$1"
  (( ${#SPL_ROW_TOPICS[@]} == 0 )) || printf '%s\n' "${SPL_ROW_TOPICS[@]}"
}

# SPL-7213: the topics ROW is checked against for the archive read, one per
# line: spl_spawn_place_row_topic, then each hub uuid on its placement brief's
# Topic:, Discussion: and Ask-Topic: lines (bare or bold). A spool task id
# (dispatch-<x>, a bare 8-hex) on a brief line is not a hub topic and is not
# read. Ask d715c84f (row topic dispatch-desk-stale-test-desks, no discussion)
# was placed as c-469 on 2026-12-03 although its brief's topic 8af34b9c was
# archived on 11-26: the row alone named no topic to read.
spl_spawn_place_archive_topics() {  # ROW
  spl_spawn_place_topics_r archive "$1"
  (( ${#SPL_ROW_TOPICS[@]} == 0 )) || printf '%s\n' "${SPL_ROW_TOPICS[@]}"
}

# SPL_ROW_TOPICS = the topics of ROW, as spl_spawn_place_row_topics (MODE
# pause) or spl_spawn_place_archive_topics (MODE archive) print them, one per
# element. One jq and builtins, in the caller's shell (SPL-7555): before, three
# jq, the brief's lookup, a sed and an awk per row and pass.
spl_spawn_place_topics_r() {  # MODE ROW
  local out d t p l g=4 rx
  local -a ts=()
  local -A full=() tseen=()
  SPL_ROW_TOPICS=()
  rx='^[*]{0,2}(Ask-Topic|Discussion|Topic|Task)([*]{0,2}:|:[*]{0,2})[[:space:]]*`?(dispatch-)?([0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}|[0-9a-f]{8})`?([[:space:]].*)?'$'\r''?$'
  [[ "$1" == pause ]] || { g=3
    rx='^[*]{0,2}(Ask-Topic|Discussion|Topic)([*]{0,2}:|:[*]{0,2})[[:space:]]*`?([0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12})`?([[:space:]].*)?'$'\r''?$'; }
  out="$(jq -r '[.discussion // "", .topic // "", .placement // ""] | map(tostring) | join("\u001f")' <<<"$2" 2>/dev/null)"
  d="${out%%$'\x1f'*}"; out="${out#*$'\x1f'}"; t="${out%%$'\x1f'*}"; p="${out#*$'\x1f'}"
  if [[ "$d" =~ ^[0-9a-f]{8}((-[0-9a-f]{4}){3}-[0-9a-f]{12})?$ ]]; then ts+=("$d")
  elif [[ "$t" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]]; then ts+=("$t")
  elif [[ "$t" =~ ^dispatch-([0-9a-f]{8})$ ]]; then ts+=("${BASH_REMATCH[1]}")
  fi
  REPLY=""; [[ -z "$p" ]] || spl_spawn_place_brief_r "${p#*:}"
  if [[ -n "$REPLY" ]]; then
    while IFS= read -r l || [[ -n "$l" ]]; do
      [[ "$l" =~ $rx ]] && ts+=("${BASH_REMATCH[g]}")
    done <"$REPLY"
  fi
  for t in "${ts[@]}"; do (( ${#t} != 36 )) || full[${t:0:8}]=1; done
  for t in "${ts[@]}"; do
    [[ -z "${tseen[$t]+x}" ]] || continue
    tseen[$t]=1
    (( ${#t} == 8 )) && [[ -n "${full[$t]+x}" ]] && continue
    SPL_ROW_TOPICS+=("$t")
  done
  return 0
}

# The pause of TOPIC (a full or an 8-hex id): the one read of the enqueue,
# the placer, the queue view and the work groups (spec 179 5.2 rows 4-5, the
# hub's lane_op paused of row B2). SPAWN_PLACE_PAUSED_CMD <topic> replaces
# `spool lane --paused --topic` (tests). 0 = paused, "<by>\t<at>\t<reason>"
# on stdout; 1 = live; 2 = no readable answer, its last line on stdout; 3 =
# an older binary or hub that ignored --topic.
spl_spawn_topic_paused() {  # TOPIC
  local out
  if [[ -n "${SPAWN_PLACE_PAUSED_CMD:-}" ]]; then
    out="$($SPAWN_PLACE_PAUSED_CMD "$1" 2>&1)"
  else
    out="$(spl_lane_hub --fleet "$LANE_FLEET" --paused --topic "$1" 2>&1)"
  fi
  if ! jq -e '.lanes | type == "array"' >/dev/null 2>&1 <<<"$out"; then
    tail -1 <<<"$out" | cut -c1-160
    return 2
  fi
  if jq -e '(.topic_paused_at // "") != ""' >/dev/null 2>&1 <<<"$out"; then
    jq -r '"\(.topic_paused_by // "?")\t\(.topic_paused_at)\t\(.topic_pause_reason // "" | gsub("[\t\r\n]"; " "))"' <<<"$out"
    return 0
  fi
  # a topic read answers no lanes: lanes prove an older binary or hub
  jq -e '.lanes | length > 0' >/dev/null 2>&1 <<<"$out" && return 3
  return 1
}

# Perf round 24 row 02 (SPL-7100): the KIND (archived or paused) state of
# every TOPIC in ONE `spool lane --<KIND> --topics` call per 200 ids, in place
# of one process and one hub connection per topic. Fills SPL_SPAWN_TOPICS_MEMO,
# keyed by the id as given, with "<rc>\t<stdout>" exactly as
# spl_spawn_topic_<KIND> gives them (archived: 0 + its stamp, or 1; paused:
# 0 + "<by>\t<at>\t<reason>", or 1). An older peer leaves its ids out, so
# the pass reads them per topic as before: a hub answer with no topics array,
# or a binary that refuses --topics (rc 1). A timeout or no readable answer
# sets @down to "2\t<its last line>", what a failed one-topic read gives. A
# set SPAWN_PLACE_ARCHIVED_CMD / SPAWN_PLACE_PAUSED_CMD (the tests' one-topic
# hooks) skips the batch. stderr stays out of the parsed answer.
spl_spawn_topics_state() {  # KIND TOPIC...
  local kind="$1" hook out err rc i line id list
  local -a ids=() chunk=()
  local -A uniq=()
  shift
  declare -gA SPL_SPAWN_TOPICS_MEMO=()
  hook="SPAWN_PLACE_${kind^^}_CMD"
  [[ "$kind" =~ ^(archived|paused)$ && -z "${!hook:-}" ]] || return 0
  for id in "$@"; do [[ -z "$id" || -n "${uniq[$id]+x}" ]] || { uniq[$id]=1; ids+=("$id"); }; done
  (( ${#ids[@]} > 0 )) || return 0
  err="$(mktemp)" || return 0
  for (( i = 0; i < ${#ids[@]}; i += 200 )); do
    chunk=("${ids[@]:i:200}")
    printf -v list '%s,' "${chunk[@]}"
    rc=0; out="$(spl_lane_hub --fleet "$LANE_FLEET" "--$kind" --topics "${list%,}" 2>"$err")" || rc=$?
    # an empty or blank answer is never valid: jq 1.6 -e exits 0 on no input (1.7: 4), SPL-7923
    if [[ -z "${out//[[:space:]]/}" ]] || ! jq -e '.topics | type == "array"' >/dev/null 2>&1 <<<"$out"; then
      # an older hub (its lane list, no topics) or binary: per topic, as before
      [[ -n "${out//[[:space:]]/}" ]] && jq -e '.lanes | type == "array"' >/dev/null 2>&1 <<<"$out" && break
      (( rc == 1 )) && grep -q 'flag provided but not defined: -topics' "$err" && break
      line="$(cat - "$err" <<<"$out" | grep -v '^[[:space:]]*$' | tail -1 | cut -c1-160)"
      SPL_SPAWN_TOPICS_MEMO[@down]="2"$'\t'"$line"
      break
    fi
    while IFS= read -r line; do
      SPL_SPAWN_TOPICS_MEMO[${line%%$'\t'*}]="${line#*$'\t'}"
    done < <(spl_spawn_topics_lines "$kind" <<<"$out")
  done
  rm -f "$err"
  return 0
}

# One "<id>\t<rc>\t<stdout>" line per entry of a topics answer on stdin: the
# rc and stdout spl_spawn_topic_archived / spl_spawn_topic_paused give it.
spl_spawn_topics_lines() {  # KIND
  jq -r --arg k "$1" '.topics[] | select((.topic // "") | test("^[0-9a-f-]{8,36}$"))
    | if $k == "archived" then
        if (.topic_archived_at // "") != "" then "\(.topic)\t0\t\(.topic_archived_at)" else "\(.topic)\t1\t" end
      elif (.topic_paused_at // "") != "" then
        "\(.topic)\t0\t\(.topic_paused_by // "?")\t\(.topic_paused_at)\t\(.topic_pause_reason // "" | gsub("[\t\r\n]"; " "))"
      else "\(.topic)\t1\t" end'
}

# The pause pass's batch (SPL-7100): spl_spawn_topics_state paused TOPICS
# into SPL_SPAWN_PAUSED_MEMO, which spl_spawn_paused_why reads first. A failed
# batch is kept as @batch: the pass's first topic not yet read takes it as
# its own failed read (the same WARN, then @down), so a dead hub costs one
# timeout per pass, not two.
spl_spawn_paused_fill() {  # TOPIC...
  local t
  [[ -n "${SPL_SPAWN_PAUSED_ON:-}" ]] || spl_spawn_paused_reset
  spl_spawn_topics_state paused "$@"
  for t in "${!SPL_SPAWN_TOPICS_MEMO[@]}"; do
    if [[ "$t" == @down ]]; then SPL_SPAWN_PAUSED_MEMO[@batch]="${SPL_SPAWN_TOPICS_MEMO[$t]}"
    else SPL_SPAWN_PAUSED_MEMO[$t]="${SPL_SPAWN_TOPICS_MEMO[$t]}"; fi
  done
}

# The first paused topic of TOPICS: 0, and SPL_SPAWN_PAUSED_WHY = "topic <t8>
# paused by <by> since <at>"; 1 = none. Call it in the caller's shell, never
# in $(...): each topic is read once while SPL_SPAWN_PAUSED_MEMO holds it
# (each pass clears it first with spl_spawn_paused_reset). A read that fails
# or is too old is one WARN line on stderr ("<WHAT> as before") and counts as
# live, as for the archive read: a doubt never stops a lane. It also ends the
# pass's reads (every topic not yet read counts as live, no WARN; one read
# before it keeps its answer), so a hub that does not answer costs one
# timeout per pass, not one per topic.
# No top-level statement: this file stays lazy for the ./run loader
# (run-eager-files.tst.sh), so the globals are declared here.
spl_spawn_paused_reset() { declare -gA SPL_SPAWN_PAUSED_MEMO=(); SPL_SPAWN_PAUSED_ON=1; }
spl_spawn_paused_why() {  # WHAT TOPIC...
  local what="$1" t rc got by at
  shift
  [[ -n "${SPL_SPAWN_PAUSED_ON:-}" ]] || spl_spawn_paused_reset
  SPL_SPAWN_PAUSED_WHY=""
  for t in "$@"; do
    [[ -n "$t" ]] || continue
    if [[ -z "${SPL_SPAWN_PAUSED_MEMO[$t]+x}" ]]; then
      [[ -z "${SPL_SPAWN_PAUSED_MEMO[@down]+x}" ]] || continue
      if [[ -n "${SPL_SPAWN_PAUSED_MEMO[@batch]+x}" ]]; then  # the pass's failed batch read (SPL-7100)
        rc="${SPL_SPAWN_PAUSED_MEMO[@batch]%%$'\t'*}" got="${SPL_SPAWN_PAUSED_MEMO[@batch]#*$'\t'}"
      else rc=0; got="$(spl_spawn_topic_paused "$t")" || rc=$?; fi
      SPL_SPAWN_PAUSED_MEMO[$t]="$rc"$'\t'"$got"
      case "$rc" in
        2) SPL_SPAWN_PAUSED_MEMO[@down]=2
           do_log "WARN the pause state of topic $t could not be read: $what as before, no other topic read this pass. $got" >&2 ;;
        3) SPL_SPAWN_PAUSED_MEMO[@down]=3
           do_log "WARN the spool binary or hub is too old to read the pause state of topic $t: $what as before, no other topic read this pass" >&2 ;;
      esac
    fi
    [[ "${SPL_SPAWN_PAUSED_MEMO[$t]%%$'\t'*}" == 0 ]] || continue
    IFS=$'\t' read -r by at _ <<<"${SPL_SPAWN_PAUSED_MEMO[$t]#*$'\t'}"
    SPL_SPAWN_PAUSED_WHY="topic ${t:0:8} paused by $by since $at"
    return 0
  done
  return 1
}

# 2f. Spec 179 5.2 row 5 (row B4): a queued row of a paused topic HOLDS. It is
# never declined: it stays queued at its place and out of this tick's line,
# so the rows behind it are placed; one INFO line and its .place.wait line
# ("topic <t8> paused by <by> since <at>", the queue view's WAIT) say why.
# The resume lifts it: the next tick reads the topic live, its line is
# dropped and the row is placed in its queue order. One hub read per tick
# for the topics of all rows (spl_spawn_paused_fill, SPL-7100), per topic
# from an older peer. MODE take (spl_spawn_place_take, right before a
# launch) reads its one row afresh, per topic, and prunes no other row's line.
# Prints ROWS minus the held ones.
spl_spawn_place_paused_hold() {  # MARKED ROWS [take]
  local row id why i held=() ts=() rows=() tsl=() all=()
  spl_spawn_paused_reset
  while IFS= read -r row; do
    spl_spawn_place_topics_r pause "$row"; ts=("${SPL_ROW_TOPICS[@]}")
    (( ${#ts[@]} > 0 )) || continue
    rows+=("$row") tsl+=("${ts[*]}") all+=("${ts[@]}")
  done < <(jq -c --arg m "${2:-}" '.[] | select(.state == "queued" or $m == "take")' <<<"$1")
  [[ "${2:-}" == take ]] || spl_spawn_paused_fill "${all[@]}"
  for i in "${!rows[@]}"; do
    read -r -a ts <<<"${tsl[i]}"
    spl_spawn_paused_why placed "${ts[@]}" || continue
    why="$SPL_SPAWN_PAUSED_WHY"
    id="$(jq -r '.ask_id' <<<"${rows[i]}")"
    why+="$(spl_spawn_place_p1_note "$(jq -r '.priority // 3' <<<"${rows[i]}")")"
    spl_spawn_place_wait "$id" "$why"
    do_log "INFO hold: ask ${id:0:8}: $why; it stays queued, never declined, and is placed in its turn once the discussion is resumed (spec 179)" >&2
    held+=("$id")
  done
  [[ "${2:-}" == take ]] || spl_spawn_place_wait_keep held "$(printf '%s\n' "${held[@]}")" "^topic [0-9a-f]+ paused by "
  jq -c --argjson h "$(spl_spawn_place_json_ids "${held[@]}")" '[.[] | select(.ask_id as $i | $h | index($i) | not)]' <<<"$1"
}

# SPL-4955: 0 when ROW's discussion is archived, so it must not be placed; and
# SPL-7085: also when its placement brief's Issue: key is archived on the hub
# (spl_park_issue_why), so the 5-min park cron is never late. The row is
# parked through do_spl_archived_queue_park's spl_park_decline, under its
# journal lock: the journal line first, then the decline (a put-back restores
# it at the back of its band); then its sender and the holder are told. A
# decline the hub refused, or a busy lock, still returns 0 (not placed this
# tick) and the next tick tries again. A row with no topic and no archived
# key, a live one or a failed read returns 1 (t1 2e46fcb6: archived 11-01
# 08:59Z, its queued row 1bd6c305 placed 11-06 23:42Z as c-702). Its topics
# include its brief's Topic:, Discussion: and Ask-Topic: uuids (SPL-7213,
# spl_spawn_place_archive_topics).
spl_spawn_place_drop_archived() {  # HOLDER ROW
  local topic at id8 why="" bind="" res row rc
  id8="$(jq -r '.ask_id[0:8]' <<<"$2")"
  while IFS= read -r topic; do
    rc=0; at="$(spl_spawn_topic_archived "$topic")" || rc=$?
    case "$rc" in
      0) why="discussion archived: topic $topic was archived at $at, so this row is not placed (SPL-4955); parked (SPL-7085): it rejoins the back of its priority band once the topic is put back"
         bind="topic:$topic"; break ;;
      2) do_log "WARN ask $id8: the archive state of topic $topic could not be read: placed as before. $at" >&2 ;;
      3) do_log "WARN ask $id8: the spool binary or hub is too old to read the archive state of topic $topic: placed as before" >&2 ;;
    esac
  done < <(spl_spawn_place_archive_topics "$2")
  declare -F spl_park_decline >/dev/null || source "$PROJ_PATH/src/bash/run/spl-archived-queue-park.func.sh"
  if [[ -z "$why" ]]; then
    res="$(spl_park_issue_why "$2")" || return 1
    why="${res%$'\t'*}" bind="${res##*$'\t'}"
  fi
  rc=0; spl_park_locked spl_park_decline "$1" "$2" "$why" "$bind" || rc=$?
  case "$rc" in
    0) row="$(jq -c --arg w "$why" '.state = "declined" | .reason = $w' <<<"$2")" ;;
    4) do_log "OK ask $id8 not placed: parked meanwhile ($bind)" >&2; return 0 ;;
    *) do_log "WARN ask $id8: not placed, its $bind is archived, but it was not parked: the next tick tries again" >&2; return 0 ;;
  esac
  spl_spawn_q_reply "$row" "$1" "not placed: $why" || do_log "WARN ask $id8 is declined but its sender was not told" >&2
  spl_spawn_q_send "$1" "$1" note spawn-queue "**SPAWN QUEUE: ask $id8 not placed.** $why. Its summary: $(jq -r '.summary // ""' <<<"$2" | cut -c1-300)" ||
    do_log "WARN ask $id8 is declined but the holder was not told" >&2
  do_log "OK ask $id8 not placed: $why" >&2
  return 0
}

# Who queued ROW, as <id>@<box> (SPL-7922): the launcher runs as the orch
# holder, so a spawn on another box would lose the dispatcher who asked, whom
# its issue note names. A bare id is of the box that queued the row
# (writer_box), else of this box. No sender: nothing.
spl_spawn_place_asker() {  # ROW
  jq -r --arg box "$ASKS_BOX" '(.from // "") as $f
    | if $f == "" or ($f | contains("@")) then $f
      else $f + "@" + (if (.writer_box // "") == "" then $box else .writer_box end) end' <<<"$1"
}

# Writes the row's topic into BRIEF as its one `Ask-Topic:` line, the lane's
# binding when its discussion is archived (do_spl_archived_seats_free): it
# travels with the brief to another box and to lifetime/brief.md. When ROW is
# passed, also writes one `Source-Msg: <uuid>` line per source message id next
# to it (spec 195 section 5.3 G8). A brief that cannot be written is one WARN
# line: the lane falls back to its own lines.
spl_spawn_place_ask_topic() {  # BRIEF TOPIC [ROW]
  local body
  if [[ -n "$2" ]]; then
    if ! { [[ -w "$1" ]] && body="$(grep -v '^Ask-Topic:' "$1")" && printf '%s\n\nAsk-Topic: %s\n' "$body" "$2" >"$1"; } 2>/dev/null; then
      do_log "WARN brief $1 takes no Ask-Topic line: its lane binds by its own lines only" >&2
    fi
  fi
  [[ -z "${3:-}" ]] || spl_spawn_place_source_msgs "$1" "$3"
  return 0
}

# Writes one `Source-Msg: <uuid>` line per source message id on ROW (spec 195
# section 5.3 G8) into BRIEF, preserving any existing `Source-Msg:` lines
# without duplicating them. A row with no source_msg_ids leaves BRIEF untouched.
spl_spawn_place_source_msgs() {  # BRIEF ROW
  local id add="" seen=" " sep=""
  while IFS= read -r id; do
    [[ "$id" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] || continue
    [[ "$seen" == *" $id "* ]] && continue
    seen+="$id "
    grep -qiE "^[[:space:]]*(\*\*)?Source-Msg(\*\*)?:(\*\*)?[[:space:]]*(\*\*)?${id}(\*\*)?([[:space:]]|\$)" "$1" 2>/dev/null && continue
    add+="${add:+$'\n'}Source-Msg: $id"
  done < <(jq -r '(.source_msg_ids // [])[] | select(type == "string") | ascii_downcase' <<<"$2" 2>/dev/null)
  [[ -n "$add" ]] || return 0
  [[ -s "$1" ]] && ! grep -q '^Ask-Topic:' "$1" 2>/dev/null && sep=$'\n'
  if ! { [[ -w "$1" ]] && printf '%s%s\n' "$sep" "$add" >>"$1"; } 2>/dev/null; then
    do_log "WARN brief $1 takes no Source-Msg line: its lane binds by topic only" >&2
  fi
  return 0
}

# The brief's work kind and category on the hub's request (spec 143 4.4,
# SPL-2790): its "Kind:" (spl_lane_mix_brief_kind, the picker's read; one
# that is no fleet_asks work_kind is left out) and its line-start
# "Category: <path>". The token rollup by category reads them. A brief with
# neither sends nothing and places as before; a refused or failed record
# (a path the tree does not hold) is one WARN line and the placement goes on.
spl_spawn_place_category() {  # HOLDER ASK_ID BRIEF
  local kind cat out
  declare -F spl_lane_mix_brief_kind >/dev/null || source "$PROJ_PATH/src/bash/run/spl-lane-mix.func.sh"
  kind="$(spl_lane_mix_brief_kind "$3")"
  case " ${SPAWN_PLACE_WORK_KINDS:-specs_and_docs tests simple_coding complex_coding i18n secret review dispatch} " in
    *" $kind "*) ;; *) kind="" ;;
  esac
  cat="$(grep -m1 -oE '^Category:[*_ ]*[a-z0-9_]+(/[a-z0-9_]+)*' "$3" 2>/dev/null | sed -E 's/^Category:[*_ ]*//')"
  [[ -n "$kind$cat" ]] || return 0
  if out="$(spl_asks_hub category --fleet "$LANE_FLEET" --id "$2" --by "$1" --work-kind "$kind" --category "$cat" 2>&1)"; then
    do_log "INFO ask ${2:0:8}: work_kind ${kind:-none}, category ${cat:-none} recorded" >&2
  else
    do_log "WARN ask ${2:0:8}: its category was not recorded (${kind:-none} ${cat:-none}): $(tail -1 <<<"$out" | cut -c1-200); placed without it" >&2
  fi
  return 0
}

# The brief's epic is closed on the hub (li_brief_epic_closed, SPL-2508): the
# lane's issue would be refused at launch (unknown_parent, spawn-window exit
# 12) and the row retried every SPAWN_PLACE_GAP_MIN. An epic the SPL-1729
# close archived (the `auto-closed` field) is reopened and the row launched
# (spl_spawn_place_reopen, SPL-2558: the closer reopens only for a brief on
# its own box). A close by a person or an agent, or a failed reopen, goes to
# the holder once instead, the reason in the blocker; nothing is launched.
spl_spawn_place_epic_closed() {  # BRIEF
  declare -F li_brief_epic_closed >/dev/null ||
    . "$PROJ_PATH/src/bash/features/spawn-agents/lib/lane-issue.inc.sh" >&2 || return 0
  li_brief_epic_closed "$1"
}

# The brief's `Origin-Issue:` key is diss or done on the hub (SPL-8128: an
# alert lane enqueued 19:05Z was placed 23:15Z, 41 min after the owner
# dismissed its alert issue SPL-8092): handed to the holder once, the reason
# in the blocker, nothing launched, as the epic check above. A brief with no
# `Origin-Issue:` line (a heading's "row N of", "review of" is no origin
# here), an open origin or a hub that did not answer: placed as before.
spl_spawn_place_origin_closed() {  # BRIEF
  local key st
  declare -F li_origin_line_of_brief >/dev/null ||
    . "$PROJ_PATH/src/bash/features/spawn-agents/lib/lane-issue.inc.sh" >&2 || return 0
  key="$(li_origin_line_of_brief "$1")"
  [[ -n "$key" ]] || return 0
  st="$(li_hub_read "$key" | li_status_of "$key")"
  case "$st" in
    done|diss) printf "brief %s names Origin-Issue %s, but %s is %s on the hub: its alert or finding was closed, so this lane is not placed; reopen %s to place it (SPL-8128)\n" "$1" "$key" "$key" "$st" "$key" ;;
  esac
  return 0
}

# Every lane names its discussion and its issue (spec 153 3.20, SPL-4797;
# owner HUM-10, t1 f94e07bf msg 33f8eecb: "each lane must have at least 1
# link to an issue WHAT It is doing and at least 1 link to a discusion from
# where did it originated", t1 0c2d08a2 msg 08ac07da: "the links must be
# enforced"). Prints why a row may not launch, nothing when it may: no
# discussion = the ask's topic is neither a hub uuid nor dispatch-<topic8>,
# the ask carries no discussion and the brief names none
# (li_discussion_from_brief); no issue = the brief has no `Issue:` key and no
# Epic:/Spec: pair the placer files one under (li_brief_epic_spec). The row
# goes to the holder (spl_spawn_place_hand) with the line to add.
spl_spawn_place_no_links() {  # ROW BRIEF
  local topic disc why=""
  declare -F li_discussion_from_brief >/dev/null ||
    . "$PROJ_PATH/src/bash/features/spawn-agents/lib/lane-issue.inc.sh" >&2 || return 0
  topic="$(jq -r '.topic // ""' <<<"$1")"
  disc="$(jq -r '.discussion // ""' <<<"$1")"
  if [[ ! "$topic" =~ ^([0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}|dispatch-[0-9a-f]{8})$ &&
    ! "$disc" =~ ^[0-9a-f]{8}((-[0-9a-f]{4}){3}-[0-9a-f]{12})?$ ]] &&
    ! li_discussion_from_brief "$2" >/dev/null; then
    why="no discussion: the ask's topic '${topic}' names no hub topic and brief $2 names none (add a 'Topic: <uuid>' line, or report on dispatch-<topic8>)"
  fi
  if ! li_brief_epic_spec "$2" >/dev/null 2>&1; then
    why="${why:+$why; }no issue: brief $2 has no 'Issue: <KEY>' line and no 'Epic: SPL-<n>' + 'Spec: <folder>' pair to file one under"
  fi
  [[ -z "$why" ]] || printf 'lane refused, %s\n' "$why"
}

# Reopen the auto-closed epic BRIEF names (do_spl_epic_reopen) as the lease's
# desk, in a subshell: its ENV / DESK_AGENT stay there. A moved desk re-runs it
# as the desk's owner (spec 069 8.4, R7 W1 of SPL-4985).
# Prints nothing when it reopened, else WHY with the failure for the hand-off.
# COMMENT (optional) replaces the placer's comment on the epic (the enqueue's).
spl_spawn_place_reopen() {  # BRIEF SLUG WHY [COMMENT]
  local epic out
  declare -F li_epic_reopen >/dev/null ||
    . "$PROJ_PATH/src/bash/features/spawn-agents/lib/lane-issue.inc.sh" >&2 || { printf '%s\n' "$3"; return 0; }
  epic="$(li_brief_epic_spec "$1" 2>/dev/null)"; epic="${epic#*$'\t'}"
  if out="$(
    declare -F do_spl_epic_reopen >/dev/null || source "$PROJ_PATH/src/bash/run/spl-epic-reopen.func.sh"
    EPIC_KEY="$epic" DRY_RUN=0 \
      EPIC_COMMENT="${4:-Reopened by do_spl_spawn_place: auto-closed (SPL-1729), head brief $2 names it on its Epic: line, and its lane files its issue under it (SPL-2558).}" \
      do_spl_epic_reopen 2>&1
  )"; then
    do_log "OK $epic reopened: it was auto-closed and brief $2 names it (SPL-2558)" >&2
    return 0
  fi
  do_log "WARN reopening the auto-closed epic $epic failed: $(tail -n 1 <<<"$out")" >&2
  printf '%s; reopening it failed: %s\n' "$3" "$(tail -n 1 <<<"$out")"
}

# The vendor a mistral row launches as, "<vendor>\t<why>": VENDOR and no why
# unless it is mistral on UI work while the cnf switch mistral_ui_allowed is
# not true, or on a coding kind while mistral_coding_allowed is not true (the
# UI and coding rules, spl-lane-mix.func.sh, owner HUM-10 t1 b61851fb). Such a
# row swaps to agy when its brief's kind is specs_and_docs or i18n (agy is the
# main of both, and a review stays cross-vendor to a claude author, SPL-2942),
# else to claude. A brief under the data rule (spl_spawn_place_data_rule,
# SPL-3627) swaps the same way since agy may take secrets (SPL-7604; owner
# HUM-10, t1 bc110159, msgs 6bc5e849, b846aec4), never to qwen. A review seat
# (spl_spawn_place_review_seat) writes no code, so neither rule swaps it,
# whatever its brief's kind or paths: the coding rule since SPL-3776 (a Kind:
# secret brief read as coding put a claude reviewer on a claude author), the
# UI rule since SPL-3954 (owner HUM-10, t1 1be0e370, msg 594d77e1: "Mistral
# may review them, read-only (it writes no code; your UI-work rule still
# holds for building)"). A panel seat is read-only too, its scope its seat
# file, though its brief says Kind: specs_and_docs, so it is spared the same
# way: a slug ending -panel-seat (SPL-6028), or -panel-seat-<vendor> with an
# optional -<suffix>, e.g. -panel-seat-mistral-2 (SPL-6071), or
# -panel-seat-<digits>, the numbered form, e.g. -panel-seat-3 (SPL-6093). A
# coding lane whose slug merely holds the words (-panel-seat-no-ui-swap,
# -panel-seat-3-no-ui-swap) is no seat. A mistral review or panel seat on a
# mistral author (spl_spawn_place_authors) prints "refuse\t<why>".
# Since 2026-11-24 (owner HUM-10, t1 91992830, msgs 65a45673 and 591ca574:
# "remove mistral from the review for all") no review or panel seat
# (spl_lane_mix_review_target) stays mistral while cnf
# env.box.agent_split.mistral_review_allowed is not true: it launches as its
# cross-vendor heir (spl_spawn_place_review_heir).
spl_spawn_place_swap() {  # VENDOR BRIEF
  local why kind to=claude au cnf="${SPAWN_PLACE_CNF:-$APP_PATH/csi-spl-cnf/csi-spl/all.env.yaml}"
  [[ "$1" == mistral ]] || { printf '%s\t\n' "$1"; return 0; }
  declare -F spl_lane_mix_mistral_ui_off >/dev/null || source "$PROJ_PATH/src/bash/run/spl-lane-mix.func.sh"
  kind="$(spl_lane_mix_brief_kind "$2")"
  if spl_spawn_place_review_seat "$2" "$kind" || [[ -n "$(spl_lane_mix_review_target "$2" "$kind")" ]]; then
    why="$(spl_lane_mix_mistral_review_off "$cnf" "$2" "$kind")"
    [[ -z "$why" ]] || { spl_spawn_place_review_heir "$2" "$kind" "$why"; return 0; }
    au="$(spl_spawn_place_authors "$2" | awk -F'\t' '$1 == "mistral" { printf "%s%s", (n++ ? ", " : ""), $2 }')"
    [[ -z "$au" ]] || { printf 'refuse\ta review seat on mistral would review its author'"'"'s vendor (mistral: %s), so it is not placed (SPL-3776)\n' "$au"; return 0; }
    printf '%s\t\n' "$1"; return 0
  fi
  why="$(spl_lane_mix_mistral_ui_off "$cnf" "$2" "")"
  [[ -n "$why" ]] || why="$(spl_lane_mix_mistral_code_off "$cnf" "$kind")"
  [[ -n "$why" ]] || { printf '%s\t\n' "$1"; return 0; }
  case "$kind" in specs_and_docs|i18n) to=agy ;; esac
  printf '%s\t%s\n' "$to" "$why"
}

# The cross-vendor heir of a review seat mistral may not take, "<vendor>\t<why>":
# the first vendor of the review precedence (spl_spawn_place_review_order) that
# is not out (spl_spawn_place_vendor_out): agy, else grok, else claude. Every
# vendor out: the first of the order, which then holds as before
# (spl_spawn_place_agy_hold, the launcher's HOLD).
spl_spawn_place_review_heir() {  # BRIEF KIND WHY
  local v
  if v="$(spl_spawn_place_review_pick "$1" "")"; then
    printf '%s\t%s; %s reviews (review precedence %s, SPL-8301)\n' "$v" "$3" "$v" "$(spl_spawn_place_review_precedence | sed 's/ / -> /g')"
  else
    v="$(spl_spawn_place_review_order "$1" | sed -n 1p)"
    printf '%s\t%s; %s reviews, every vendor of the review precedence is out\n' "$v" "$3" "$v"
  fi
}

# The review precedence (owner HUM-10, t1 45c362c9, 2026-12-17, msgs 27448ba2
# "IF an agent kind is out of quota than the other agent kind takes its place.
# the ordre of presedence is as follows: agy-grok-claude" and 257dda42 "do not
# ask me what to do if the fucking quota of an agent has ended - USE THE NEXT
# ONE"; SPL-8301). Its one home is the "Reviews:" rule of the fleet CLAUDE.md
# (spool-install/assets/claude/claude-md/20-spawn-an-agent.md). A function,
# not a variable: the lazy loader keeps this file lazy.
spl_spawn_place_review_precedence() { echo agy grok claude; }

# The vendors a review seat of BRIEF may take, in precedence order, one a line:
# spl_spawn_place_review_precedence minus an author lane's vendor (spl_spawn_place_authors:
# cross-vendor, rounds-rulebook 2.7.2), except the last, claude, which stays as
# the last step even on a claude author (a same-vendor review, the brief of
# SPL-8301). A secret-class brief (Kind: secret or orchestration, or a data-rule
# marker, spl_spawn_place_data_rule) leaves agy out: grok, claude (spec 115
# 13.3). Mistral is in no step (owner t1 91992830).
spl_spawn_place_review_order() {  # BRIEF
  local au v last kind sec=""
  local -a prec
  read -r -a prec <<<"$(spl_spawn_place_review_precedence)"
  last="${prec[-1]}"
  au=$'\n'"$(spl_spawn_place_authors "$1" | cut -f1)"$'\n'
  declare -F spl_lane_mix_brief_kind >/dev/null || source "$PROJ_PATH/src/bash/run/spl-lane-mix.func.sh"
  kind="$(spl_lane_mix_brief_kind "$1")"
  [[ "$kind" != orchestration && -z "$(spl_spawn_place_data_rule "$1" "$kind")" ]] || sec=1
  for v in "${prec[@]}"; do
    [[ -z "$sec" || "$v" != agy ]] || continue
    [[ "$v" == "$last" || "$au" != *$'\n'"$v"$'\n'* ]] && echo "$v"
  done
  return 0
}

# The first vendor of spl_spawn_place_review_order BRIEF that is not in SKIP
# (words) and not out for a seat pinned to PIN (spl_spawn_place_vendor_out);
# none: returns 1.
spl_spawn_place_review_pick() {  # BRIEF SKIP [PIN]
  local v
  while read -r v; do
    [[ -n "$v" && " $2 " != *" $v "* ]] || continue
    [[ -n "$(spl_spawn_place_vendor_out "$v" "${3:-}")" ]] || { echo "$v"; return 0; }
  done < <(spl_spawn_place_review_order "$1")
  return 1
}

# Why VENDOR cannot take a review seat now, else nothing. PIN: the box the seat
# is pinned to, empty for an unpinned one. agy: out on every box
# (spl_spawn_place_agy_all_out), or the box the seat would launch on is out and
# no other may take it (spl_spawn_place_agy_target, STATE: its state when the
# caller read it). Another vendor: a fresh watchdog S2 kind=limit verdict on one
# of its live lanes here (_spl_lane_mix_limit), or PIN at that vendor's weekly
# mark (spl_spawn_place_pin_full, the pick as spl_spawn_place_pin_hold runs it,
# BOX_PICK_REVIEW_SEAT 1 unless the caller sets it). Any vendor: the Fleet load
# page's switch, off or paused on this box (_spl_lane_mix_inst_off;
# LANE_MIX_INSTANCE=0 skips the hub read). An unpinned seat's weekly HOLD is
# the launcher's answer (spl_spawn_place_review_next).
spl_spawn_place_vendor_out() {  # VENDOR [PIN] [STATE]
  local hit="" st="${3:-}"
  declare -F _spl_lane_mix_limit >/dev/null || source "$PROJ_PATH/src/bash/run/spl-lane-mix.func.sh"
  if [[ "$1" == agy ]]; then
    [[ -n "$st" ]] || st="$(spl_spawn_place_agy_state)"
    hit="$(spl_spawn_place_agy_all_out "$st")"
    if [[ -z "$hit" ]] && awk -F'\t' '$2 == "out" { f = 1 } END { exit !f }' <<<"$st"; then
      hit="$(spl_spawn_place_agy_target "$st" "${2:-}")" && hit=""
    fi
  else
    hit="$(_spl_lane_mix_limit "$1" "$SPOOL_ROOT" "${LANE_MIX_REGISTRY:-$SPOOL_ROOT/registry.tsv}" 0 "$(spl_spawn_place_agy_live)")"
    hit="${hit#*$'\t'}"
    if [[ -z "$hit" && -n "${2:-}" ]]; then
      hit="$(spl_spawn_place_pin_full "$2" "$(BOX_PICK_KIND="$1" BOX_PICK_REVIEW_SEAT="${BOX_PICK_REVIEW_SEAT:-1}" spl_spawn_place_pick_out)")" || hit=""
      [[ "$hit" == *" $1 weekly "* ]] || hit=""
    fi
  fi
  [[ -z "$hit" ]] || { printf '%s out: %s\n' "$1" "$hit"; return 0; }
  [[ "${LANE_MIX_INSTANCE:-1}" != 0 ]] && declare -F spl_lane_init >/dev/null || return 0
  _spl_lane_mix_instance >/dev/null 2>&1
  hit="$(_spl_lane_mix_inst_off "$1" 2>/dev/null)"
  [[ -z "$hit" ]] || printf '%s out: %s\n' "$1" "$hit"
}

# Could BRIEF be a review or panel seat? Builtins only, no exec (the per-row
# fork budget, SPL-7555): every seat spl_spawn_place_review_any finds has
# "review" on a line with "Kind:" (spl_lane_mix_brief_kind reads the first
# such line), or "review" or "panel" in its brief's name.
spl_spawn_place_review_maybe() {  # BRIEF
  local l n="${1##*/}"
  [[ "$n" != *review* && "$n" != *panel* ]] || return 0
  while IFS= read -r l; do
    [[ "$l" != *Kind:* || "${l,,}" != *review* ]] || return 0
  done <"$1"
  return 1
}

# A review or panel seat (spl_spawn_place_review_seat, spl_lane_mix_review_target).
spl_spawn_place_review_any() {  # BRIEF
  local kind
  declare -F spl_lane_mix_brief_kind >/dev/null || source "$PROJ_PATH/src/bash/run/spl-lane-mix.func.sh"
  kind="$(spl_lane_mix_brief_kind "$1")"
  spl_spawn_place_review_seat "$1" "$kind" || [[ -n "$(spl_lane_mix_review_target "$1" "$kind")" ]]
}

# 2b1. Before every hold that judges a vendor: each queued review or panel seat
# whose vendor is out where it would launch (spl_spawn_place_vendor_out, its pin
# kept) goes on this tick as the first vendor of the review precedence that is
# in, one INFO line. Its placement in ROWS carries that vendor, so the agy, pin
# and box holds, the seat pass and the take judge the vendor that launches; the
# hub's row is not written; _hp keeps its placement for the reads right before
# the launch (SPL-7786). Judged at the take (the first SPL-8301 head), a
# pinned seat was held on the old vendor and never got here, and a seat moved
# to agy skipped the box check (R7 c-293, W1, W2). Every vendor out: the row
# stays as it is and holds as before. A mistral row is judged as its heir
# (spl_spawn_place_swap). Each (vendor, pin, seat mark) is judged once a tick.
# A row placed as its author's own vendor starts at the first step of the order
# (SPL-10219: a claude row of a claude author launched with agy in, and the GO
# held its PASS rc 2); no line of the brief keeps it on its author's vendor.
spl_spawn_place_review_vendor() {  # MARKED ROWS
  local id vendor slug brief now v new why pin seat key steps st="" seats to='{}'
  local -A outs=()
  seats="$(spl_spawn_place_seats "$1" | jq -r '.[].ask_id')"
  while IFS=$'\t' read -r id vendor slug; do
    spl_spawn_place_brief_r "$slug"; brief="$REPLY"
    [[ -n "$brief" ]] && spl_spawn_place_review_maybe "$brief" && spl_spawn_place_review_any "$brief" || continue
    now="$vendor" new="" why="" seat=0
    [[ "$vendor" != mistral ]] || now="$(spl_spawn_place_swap mistral "$brief" | cut -f1)"
    [[ "$now" != refuse && "$now" != mistral ]] || continue
    spl_spawn_place_pin_r "$slug"; pin="$REPLY"
    ! spl_spawn_place_pin_seat "$seats" "$id" "$slug" || seat=1
    steps="$(spl_spawn_place_review_order "$brief")"
    if spl_spawn_place_review_same "$brief" "$now"; then why="$now wrote the change"
    else steps="$now $(grep -vx "$now" <<<"$steps")"; fi
    for v in $steps; do
      [[ "$v" != agy || -n "$st" ]] || st="$(spl_spawn_place_agy_state)"
      key="$v:$pin:$seat"
      [[ -v "outs[$key]" ]] || outs[$key]="$(BOX_PICK_REVIEW_SEAT="$seat" spl_spawn_place_vendor_out "$v" "$pin" "$st")"
      [[ -n "${outs[$key]}" ]] || { new="$v"; break; }
      [[ -n "$why" ]] || why="${outs[$key]}"
    done
    [[ -n "$new" && -n "$why" && "$new" != "$now" ]] || continue
    do_log "INFO ask ${id:0:8}: review seat placed as $vendor, goes on as $new: $why; the next vendor of the review precedence $(spl_spawn_place_review_precedence | sed 's/ / -> /g') takes the seat, nobody is asked (SPL-8301)" >&2
    to="$(jq -c --arg i "$id" --arg v "$new" '.[$i] = $v' <<<"$to")"
  done < <(jq -r '.[] | select(.state == "queued" and ._l and ((.placement // "") | test(":")))
    | "\(.ask_id)\t\(.placement | sub(":.*$"; ""))\t\(.placement | sub("^[^:]*:"; ""))"' <<<"$1")
  jq -c --argjson to "$to" 'map(if $to[.ask_id] then ._hp = (._hp // .placement) | .placement = $to[.ask_id] + ":" + (.placement | sub("^[^:]*:"; "")) else . end)' <<<"$1"
}

# 4a. After the launch: the launcher's answer OUT (exit RC) says VENDOR is out
# for this seat: HOLD "waiting: <VENDOR> weekly ..." (do_spl_box_pick: every
# box at that vendor's weekly mark), or REFUSED exit 13 (no box has its CLI).
# A review seat then goes to the next vendor of the precedence not in TRIED and
# not out where it would launch: prints "<vendor>\t<box>", one INFO line; else
# returns 1 (held as before). The box: BOX for a row whose slug is pinned (its
# pin or fall-over); else agy's target box (spl_spawn_place_agy_target, as
# spl_spawn_place_agy_box_hold picks it) while some box's agy is not in; else
# none, the launcher picks. With this box at its agent window ceiling
# (SPAWN_PLACE_FULL_HERE) the box is never none nor this one: the pick for that
# vendor with this box left out, else returns 1, held (SPL-9352).
spl_spawn_place_review_next() {  # BRIEF VENDOR RC OUT TRIED ROW BOX
  local why v id box="" st slug
  case "$3" in
    10) why="$(sed -n "s/^spawn-window: HOLD [^:]*: \\(waiting: $2 weekly .*\\)\$/\\1/p" <<<"$4" | tail -1)" ;;
    13) why="$(sed -n 's/^spawn-window: REFUSED [^:]*: //p' <<<"$4" | tail -1)" ;;
  esac
  [[ -n "${why:-}" ]] && spl_spawn_place_review_any "$1" || return 1
  id="$(jq -r '.ask_id' <<<"$6")" slug="$(jq -r '.placement // "" | sub("^[^:]*:"; "")' <<<"$6")"
  [[ -z "$(spl_spawn_place_slug "$slug" | sed -n 1p)" ]] || box="$7"
  v="$(spl_spawn_place_review_pick "$1" "$5 $2" "$box")" || return 1
  if [[ "$v" == agy && -z "$box" ]]; then
    st="$(spl_spawn_place_agy_state)"
    ! awk -F'\t' '$2 != "in" { f = 1 } END { exit !f }' <<<"$st" || box="$(spl_spawn_place_agy_target "$st" "" | cut -f1)"
  fi
  if [[ -n "${SPAWN_PLACE_FULL_HERE:-}" && ( -z "$box" || "$box" == "$SPAWN_PLACE_FULL_HERE" ) ]]; then  # SPL-9352, never a launcher's own pick
    box="$(spl_spawn_place_gap_box "$(jq -c --arg v "$v" '.placement = $v + ":" + (.placement // "" | sub("^[^:]*:"; "")) | del(._b)' <<<"$6")")" &&
      [[ "$box" != "$SPAWN_PLACE_FULL_HERE" ]] ||
      { do_log "INFO ask ${id:0:8}: review seat launched as $2 came back ${why%%: queue the lane*}; $v has no box but $SPAWN_PLACE_FULL_HERE, which is at its agent window ceiling: held (SPL-9352)" >&2; return 1; }
  fi
  do_log "INFO ask ${id:0:8}: review seat launched as $2 came back ${why%%: queue the lane*}; the next vendor of the review precedence $(spl_spawn_place_review_precedence | sed 's/ / -> /g'), $v, takes the seat, nobody is asked (SPL-8301)" >&2
  printf '%s\t%s\n' "$v" "$box"
}

# Is VENDOR an author's vendor of review BRIEF (SPL-10219)? Read at the enqueue
# and on each placer tick.
spl_spawn_place_review_same() {  # BRIEF VENDOR
  [[ $'\n'"$(spl_spawn_place_authors "$1" | cut -f1)"$'\n' == *$'\n'"$2"$'\n'* ]]
}

# VENDOR at its weekly mark on every box of the pick (an unpinned seat's
# weekly, which spl_spawn_place_vendor_out leaves to the launcher), else nothing.
spl_spawn_place_review_weekly() {  # VENDOR
  local out
  out="$(BOX_PICK_KIND="$1" BOX_PICK_REVIEW_SEAT=1 spl_spawn_place_pick_out | grep '^BOX ')" || return 0
  ! grep -qvE "  $1 weekly [^:]+: not picked" <<<"$out" || return 0
  printf '%s out: at its weekly mark on every box' "$1"
}

# 4b. After a launch (SPL-8960): a review seat of BRIEF that launched as
# VENDOR claude, the last step of the review precedence, on a claude author
# (spl_spawn_place_authors), when every earlier step of its order
# (spl_spawn_place_review_order: agy is no step on secret-class work) was out:
# in TRIED (the launcher's answer) or spl_spawn_place_vendor_out (PIN kept).
# Appends "<ts>\t<AGENT>\t<SLUG>\t<claude authors, comma>\t<why>" to
# REVIEW_FALLTHROUGH_TSV ($SPOOL_ROOT/dispatch/review-fallthrough.tsv), the
# record review-go reads before it holds a same-vendor pair rc 2
# (_spl_review_go_fallthrough); the owner's yes to such a review is HUM-10,
# msg e4e58645. SPL-10219: a dispatch lease holder on another box, whose box
# runs review-go, gets the row as a note "review-fallthrough: <row>".
# Anything else writes nothing; never fails.
spl_spawn_place_review_fallthrough() {  # BRIEF VENDOR TRIED AGENT SLUG [PIN]
  local v o au why="" last row to tsv="${REVIEW_FALLTHROUGH_TSV:-$SPOOL_ROOT/dispatch/review-fallthrough.tsv}"
  last="$(spl_spawn_place_review_precedence)"; last="${last##* }"
  [[ "$2" == "$last" && -r "$1" ]] && spl_spawn_place_review_any "$1" || return 0
  au="$(spl_spawn_place_authors "$1" | awk -F'\t' -v v="$2" '$1 == v { printf "%s%s", (n++ ? "," : ""), $2 }')"
  [[ -n "$au" ]] || return 0
  while read -r v; do
    [[ -n "$v" && "$v" != "$2" ]] || continue
    if [[ " $3 " == *" $v "* ]]; then o="$v out: the launcher's answer"
    else o="$(spl_spawn_place_vendor_out "$v" "${6:-}" | tr '\t\n' '  ')"; fi
    [[ -n "${o// /}" || -n "${6:-}" ]] || o="$(spl_spawn_place_review_weekly "$v")"
    [[ -n "${o// /}" ]] || return 0
    why+="${why:+; }${o% }"
  done < <(spl_spawn_place_review_order "$1")
  [[ "$(spl_spawn_place_review_order "$1")" == *agy* ]] || why="agy is no step on secret-class work${why:+; }$why"
  row="$(printf '%s\t%s\t%s\t%s\t%s' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$4" "$5" "$au" "$why; allowed by HUM-10 e4e58645")"
  printf '%s\n' "$row" 2>/dev/null >>"$tsv" || return 0
  do_log "INFO review seat $4 ($5) launched as $2 on its $2 author $au: every earlier step of the review precedence was out ($why); recorded for review-go (SPL-8960)" >&2
  to="$(spl_spawn_place_dispatch)"
  [[ -z "$to" || "${to##*@}" == "$ASKS_BOX" ]] || spl_spawn_q_send "$(spl_role_seat 1)" "$to" note review-fallthrough "review-fallthrough: $row" >&2 || :
}

# A review seat (SPL-3776): its brief's file name, the placement slug, ends in
# -reviewer (the review-seat GO's mechanical mark, spl_spawn_q_review_seat_go),
# or its "Kind:" (KIND) is review or code_review, or it is a standing
# reviewer seat's (hand-<box>-review-standing, SPL-8367: its brief says Kind
# specs_and_docs, as every R7 brief). The wider "review" match of
# spl_spawn_place_review (any heading word) is not one: a coding lane may say
# review in its title.
spl_spawn_place_review_seat() {  # BRIEF KIND
  [[ "$(basename "$1" .md)" == *-reviewer || "$(basename "$1" .md)" =~ ^hand-[A-Za-z0-9._-]+-review-standing$ ]] && return 0
  [[ "$2" == review || "$2" == code_review ]]
}

# The review-seat GO's seat (spl_spawn_q_review_seat_go), by the PLACEMENT
# (<vendor>:<slug>) in hand at enqueue and at placement: a slug ending in
# -reviewer, a standing reviewer seat hand-<box>-review-standing (SPL-8367:
# `up` queued it as a plain feature at position 27 of 30), or a panel seat
# (SPL-6834): a slug ending -panel-seat,
# -panel-seat-<digits> or -panel-seat-<vendor>[-<suffix>] that
# spl_lane_mix_review_target calls a panel seat (its one pattern; so not
# -panel-seat-no-ui-swap, nor a panel slug of a coding kind). KIND is the
# lane's kind when the caller has it (SPAWN_KIND), else the queued brief's
# "Kind:" (spl_spawn_place_brief; a slug with / or .. reads no brief). Before
# SPL-6834 a panel seat was never logged, so it waited out a fleet-wide
# overflow behind the bands (ask d788a371, 6 h).
spl_spawn_place_seat_slug() {  # PLACEMENT [KIND]
  local s="${1#*:}" brief="" kind="${2:-}"
  [[ -n "$s" ]] || return 1
  [[ "$s" == *-reviewer || "$s" =~ ^hand-[A-Za-z0-9._-]+-review-standing$ ]] && return 0
  [[ "$s" == *-panel-seat* ]] || return 1
  declare -F spl_lane_mix_review_target >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-lane-mix.func.sh"
  [[ "$s" == */* || "$s" == *..* ]] || { SPOOL_ROOT="${SPOOL_ROOT:-}" spl_spawn_place_brief_r "$s"; brief="$REPLY"; }
  [[ -n "$kind" ]] || kind="$(spl_lane_mix_brief_kind "$brief")"
  [[ "$(spl_lane_mix_review_target "${brief:-$s.md}" "$kind")" == "panel seat "* ]]
}

# The author lanes of a review BRIEF, one "<vendor>\t<id>" line each: the id on
# a line-start "Author:" line, else every lane id the brief names but the role
# seats (spl_is_role_seat; a review brief names its author in its row; any
# other lane it names counts too, so a doubt refuses rather than places a
# same-vendor review). The vendor is spl_kind_of_agent_id's.
spl_spawn_place_authors() {  # BRIEF
  local ids id
  [[ -r "$1" ]] || return 0
  declare -F spl_kind_of_agent_id >/dev/null ||
    source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/spool-env.inc.sh"
  ids="$(grep -m1 -iE '^Author:' "$1" | grep -oE "\b${SPOOL_AGENT_ID_NEW_RX}\b")"
  [[ -n "$ids" ]] || ids="$(grep -oE "\b${SPOOL_AGENT_ID_NEW_RX}\b" "$1")"
  while read -r id; do
    [[ -n "$id" ]] && ! spl_is_role_seat "$id" || continue
    printf '%s\t%s\n' "$(spl_kind_of_agent_id "$id")" "$id"
  done < <(sort -u <<<"$ids")
}

# Why the brief is under the data rule (personal data or secrets: claude,
# grok, mistral or agy only, never qwen; global CLAUDE.md "Spawn an agent"),
# else nothing: its "Kind:" is secret (KIND), a line-start "Data: secret"
# (the marker a dispatcher writes, guide-how-to-be-a-dispatcher.md), or the
# words "Data rule:" anywhere (the prose ask c581963b carried, SPL-3627).
spl_spawn_place_data_rule() {  # BRIEF KIND
  [[ "$2" == secret ]] && { echo "Kind: secret"; return 0; }
  [[ -n "$1" && -r "$1" ]] || return 0
  if grep -qiE '^Data:[*_ ]*secret\b' "$1"; then echo "Data: secret"
  elif grep -qiF 'Data rule:' "$1"; then echo "Data rule:"
  fi
  return 0
}

# The vendor to launch (spl_spawn_place_swap). A swap to agy while agy is out
# on every box (spl_spawn_place_agy_all_out, SPL-3018) launches claude instead,
# unless the row is a review: spl_spawn_place_agy_hold keeps those queued.
# A row queued before the enqueue refused it is launched, not dropped. A
# refused swap (a mistral review seat on a mistral author, SPL-3776) is one WARN
# line, prints why and returns 1: the row is handed to the holder, not placed.
spl_spawn_place_vendor() {  # VENDOR BRIEF ASK_ID
  local sw to why out
  sw="$(spl_spawn_place_swap "$1" "$2")"; to="${sw%%$'\t'*}" why="${sw#*$'\t'}"
  [[ -n "$why" ]] || { echo "$to"; return 0; }
  if [[ "$to" == refuse ]]; then
    do_log "WARN ask ${3:0:8}: placed as mistral, its swap is refused: $why" >&2
    printf '%s\n' "$why"
    return 1
  fi
  if [[ "$to" == agy ]] && ! spl_spawn_place_review "$2" && out="$(spl_spawn_place_agy_all_out)" && [[ -n "$out" ]]; then
    to=claude why="$why; $out"
  fi
  do_log "INFO ask ${3:0:8}: placed as mistral, launched as $to: $why" >&2
  echo "$to"
}

# A review row (SPL-3018; a review seat stays cross-vendor to its author,
# SPL-2942, rounds-rulebook 2.7.2/2.7.3): the brief's "Kind:" is review, or
# its file name or first "# " heading says review ("the cross-vendor R7
# reviewer"). Any other row is not one.
spl_spawn_place_review() {  # BRIEF
  declare -F spl_lane_mix_brief_kind >/dev/null || source "$PROJ_PATH/src/bash/run/spl-lane-mix.func.sh"
  [[ "$(spl_lane_mix_brief_kind "$1")" == review ]] && return 0
  grep -qi 'review' <<<"$(basename "$1") $(grep -m1 '^# ' "$1" 2>/dev/null)"
}

# agy out of quota on this box (SPL-3018): "agy is out of quota until <UTC>
# (<evidence>)", else nothing. Read only, from two records the box keeps:
# lane-mix's verdict (_spl_lane_mix_limit agy: a watchdog S2 kind=limit on an
# a- lane, held LANE_MIX_LIMIT_FRESH s), and agy's own banner "Individual
# quota reached ... Resets in 13h53m38s" in the watchdog's pane capture
# (<wd>/ctx*/a-*/pane; the reset is its mtime + that time). Both fire since
# SPL-3022 made the watchdog read that banner as S2 kind=limit; the banner
# alone also covers a lane the watchdog has not judged yet.
# Only a live lane's record counts (SPL-3846: the captures of every dead a-
# lane stay on disk, and one stale banner held every agy row for 3 days while
# agy answered): live = listed in a fresh agent-run.tsv
# (spl_spawn_place_agy_live), except a closed lane's banner while the quota
# probe gives no Gemini reading (spl_spawn_place_agy_nogem, SPL-8126): it then
# holds to its reset, and the line says so. A record not newer than agy's last answered
# probe (<probe-dir>/agy.ok, its mtime) is dropped too. The watchdog rewrites its
# capture and its verdict each pass, so their mtime is no read time: a static
# banner rolled "until" forward for as long as it stayed on screen (SPL-4965).
# A record counts from its first sighting (spl_spawn_place_agy_first), and the
# line says how long ago that was. The S2 verdict names no reset, so its
# LANE_MIX_LIMIT_FRESH window is only the fallback: a counted banner or quota
# probe names the exact reset, and that bounds the hold (a banner's even when
# it is past; a probe's past reset is no reading) - but only a reset not before
# the verdict's first sighting, which that reset then explains (SPL-7241,
# 2026-12-03: agy came back at ~22:44Z, a banner and the probe said so, and the
# S2 window held every agy row until 04:3xZ). A verdict first seen after a
# banner's reset is a new limit, and the S2 window holds (R7 W1: a stale banner
# on a live lane made agy "in" while a fresh S2 said out). The verdict's first
# sighting is the box's ("agy S2"), not the lane's: a verdict moving on to the
# next a- lane restarted the 6 h each time.
spl_spawn_place_agy_out() {
  local wd="${LANE_MIX_WD_DIR:-$SPOOL_ROOT/dispatch/wd}" now f line t best=0 bestat=0 ev="" hit live since=0 id at
  local s2=0 s2at=0 s2ev="" exact=0 nogem dead
  local -a seen=()
  local ok="${SPAWN_PLACE_PROBE_DIR:-$SPOOL_ROOT/dispatch/vendor-probe}/agy.ok"
  now="$(date +%s)"
  live="$(spl_spawn_place_agy_live)"
  [[ -e "$ok" ]] && since="$(stat -c %Y "$ok" 2>/dev/null || echo 0)"
  declare -F _spl_lane_mix_limit >/dev/null || source "$PROJ_PATH/src/bash/run/spl-lane-mix.func.sh"
  hit="$(_spl_lane_mix_limit agy "$SPOOL_ROOT" "${LANE_MIX_REGISTRY:-$SPOOL_ROOT/registry.tsv}" "$since" "$live")"
  if [[ -n "$hit" ]]; then
    id="${hit#*$'\t'}" id="${id%% *}"
    at="$(spl_spawn_place_agy_first "agy S2" "${hit%%$'\t'*}")"
    seen+=("agy S2")
    (( at > since )) && s2at="$at" s2=$(( at + ${LANE_MIX_LIMIT_FRESH:-21600} )) s2ev="${hit#*$'\t'}"
  fi
  nogem="$(spl_spawn_place_agy_nogem "$since")"
  for f in "$wd"/ctx*/a-*/pane; do
    id="$(basename "$(dirname "$f")")" dead=""
    if [[ -n "$live" && "$live" != *"|$id|"* ]]; then
      [[ -n "$nogem" ]] || continue
      dead=", a closed lane, and $nogem"
    fi
    line="$(grep -aoE 'Individual quota reached.*Resets in ([0-9]+h)?([0-9]+m)?([0-9]+s)?' "$f" 2>/dev/null | tail -n 1)"
    [[ "$line" =~ Resets\ in\ (([0-9]+)h)?(([0-9]+)m)?(([0-9]+)s)?$ ]] || continue
    t=$(( 10#${BASH_REMATCH[2]:-0} * 3600 + 10#${BASH_REMATCH[4]:-0} * 60 + 10#${BASH_REMATCH[6]:-0} ))
    at="$(spl_spawn_place_agy_first "Resets in ${line##*Resets in }" "$(stat -c %Y "$f" 2>/dev/null || echo 0)")"
    seen+=("Resets in ${line##*Resets in }")
    (( at > since )) || continue
    t=$(( at + t ))
    (( t >= s2at )) || continue
    exact=1
    (( t > best )) && best="$t" bestat="$at" ev="$id banner, Resets in ${line##*Resets in }$dead"
  done
  spl_spawn_place_agy_first_keep "${seen[@]}"
  hit="$(spl_spawn_place_agy_probe "$since" "$now")"
  if [[ -n "$hit" ]]; then
    IFS=$'\t' read -r t line at <<<"$hit"
    if (( t >= s2at )); then
      exact=1
      (( t > best )) && best="$t" bestat="$at" ev="$line"
    fi
  fi
  (( exact )) || best="$s2" bestat="$s2at" ev="$s2ev"
  (( best > now )) || return 0
  (( bestat > 0 )) && ev+=", read $(( (now - bestat) / 60 ))m ago"
  printf 'agy is out of quota until %s (%s)\n' "$(date -u -d "@$best" +%FT%TZ)" "$ev"
}

# Why the cached quota probe gives no Gemini reading (SPL-8126), else nothing:
# "the quota probe reads no gemini-5h bucket" when <probe-dir>/agy-quota.tsv,
# newer than SINCE (agy.ok), lacks gemini-weekly or gemini-5h, the pool a
# default launch draws on. Such a reading proves agy neither in nor out, so a
# closed lane's banner is not dropped on it (spl_spawn_place_agy_out). On
# 2026-12-15 one box's probe read only "gemini-weekly 0.063371", a-679 and a-681
# stopped at their seed on "Individual quota reached, Resets in 160h" and were
# closed, the live-only rule (SPL-3846) dropped both banners, and the next agy
# row was placed there again. No file, or an empty one, is no reading at all:
# SPL-3846's rule stands (a dead lane's banner holds nothing).
spl_spawn_place_agy_nogem() {  # SINCE
  local f="${SPAWN_PLACE_PROBE_DIR:-$SPOOL_ROOT/dispatch/vendor-probe}/agy-quota.tsv" q b miss=""
  q="$(cat -- "$f" 2>/dev/null)" && [[ -n "$q" ]] || return 0
  (( $(stat -c %Y "$f" 2>/dev/null || echo 0) > ${1:-0} )) || return 0
  for b in gemini-weekly gemini-5h; do
    awk -F'\t' -v b="$b" '$1 == b && $2 ~ /^[0-9.]+$/ { f = 1 } END { exit !f }' <<<"$q" || miss+="${miss:+ / }$b"
  done
  [[ -z "$miss" ]] || echo "the quota probe reads no $miss bucket"
}

# agy out on this box by its cached quota probe (SPL-6891), as
# "<until epoch>\t<evidence>\t<read epoch>", else nothing. A lane stopped on
# the limit and closed leaves no live record (2026-11-30: a-614 and a-902 each
# stopped at once, 0 rows in agy-limit-seen.tsv), but the start's quota
# reading stays: <probe-dir>/agy-quota.tsv, "<bucket> TAB <fraction> TAB
# <reset>", the fallback lib's own (spool_agy_quota). It is read from that
# file only: no probe starts here, and an unreadable file is no evidence.
# Out when a Gemini bucket the default launch draws on (gemini-weekly,
# gemini-5h) reads 0 with its reset ahead, and the reading is newer than
# SINCE (agy.ok, as for the records above); not out when the lib's own rule
# (spool_agy_fallback_decide) would start the seat on another model, judged
# on that same reading. A 0 holds until its reset, whatever the file's age
# (SPL-7619): the reading is only refreshed when an agy seat starts, and
# before, a file older than the lib's cache_s (300 s) read as no evidence,
# so 5 min after a start sat's agy read in again with gemini-weekly 0 until
# 12-13, and the fall-over placed a-202 (12-09) and a-620 (12-10) into it.
# The lib's cache_s stays its own rule: when to ask agy again at a start.
# That rule is asked for a review seat, which no Kind: bars: the hold is per
# box, not per row, so a row whose kind is not in agy_fallback.kinds is not
# told apart.
spl_spawn_place_agy_probe() {  # SINCE NOW
  local dir="${SPAWN_PLACE_PROBE_DIR:-$SPOOL_ROOT/dispatch/vendor-probe}" q b fr rs t at best=0 ev="" model fresh f
  declare -F spool_agy_quota >/dev/null || source "$PROJ_PATH/src/bash/features/spawn-agents/lib/agy-fallback.inc.sh" || return 0
  q="$(cat -- "$dir/agy-quota.tsv" 2>/dev/null)" && [[ -n "$q" ]] || return 0
  at="$(stat -c %Y "$dir/agy-quota.tsv" 2>/dev/null || echo 0)"
  (( at > $1 )) || return 0
  while IFS=$'\t' read -r b fr rs; do
    [[ "$b" == gemini-weekly || "$b" == gemini-5h ]] && [[ "$fr" =~ ^[0-9.]+$ ]] || continue
    awk -v f="$fr" 'BEGIN { exit !(f + 0 <= 0) }' || continue
    t="$(date -u -d "$rs" +%s 2>/dev/null)" || continue
    (( t > $2 && t > best )) && best="$t" ev="quota probe $b $fr until $rs"
  done <<<"$q"
  (( best > 0 )) || return 0
  # the lib decides on this reading as if fresh: copies, touched, in a temp dir;
  # each with its <file>.account, else the lib's account check (SPL-7759)
  # misses for any signed-in agy user and the fallback is never judged (SPL-8032)
  fresh="$(mktemp -d 2>/dev/null)" || return 0
  for f in agy-quota.tsv agy-models.tsv; do
    [[ -s "$dir/$f" ]] && cp -- "$dir/$f" "$fresh/$f" 2>/dev/null && touch -- "$fresh/$f"
    [[ ! -e "$dir/$f.account" ]] || cp -- "$dir/$f.account" "$fresh/$f.account" 2>/dev/null
  done
  model="$(SPOOL_AGY_PROBE_DIR="$fresh" SPOOL_AGY_QUOTA_CMD=false SPOOL_AGY_MODELS_CMD=false SPAWN_DRY_RUN=1 \
    spool_agy_fallback_decide placer-review-seat 2>/dev/null; echo "${AGY_FB_MODEL:-}")"
  rm -rf -- "$fresh"
  [[ -z "$model" ]] || return 0
  printf '%s\t%s\t%s\n' "$best" "$ev" "$at"
}

# The first sighting of agy limit record KEY (a banner's own text, "agy S2" for
# a verdict on any a- lane of this box), else WHEN, recorded: <probe-dir>/agy-limit-seen.tsv, KEY TAB epoch.
# Best effort: a file that cannot be written answers WHEN, the old behaviour.
spl_spawn_place_agy_first() {  # KEY WHEN
  local f="${SPAWN_PLACE_PROBE_DIR:-$SPOOL_ROOT/dispatch/vendor-probe}/agy-limit-seen.tsv" at
  at="$(awk -F'\t' -v k="$1" '$1 == k { print $2; exit }' "$f" 2>/dev/null)"
  if [[ "$at" =~ ^[0-9]+$ ]]; then echo "$at"; return 0; fi
  mkdir -p "$(dirname "$f")" 2>/dev/null && printf '%s\t%s\n' "$1" "$2" >>"$f" 2>/dev/null
  echo "$2"
}

# Forgets every first sighting but KEYS: a record gone from the watchdog's dir
# is over, and the same text coming back later is a new reading.
spl_spawn_place_agy_first_keep() {  # KEY...
  local f="${SPAWN_PLACE_PROBE_DIR:-$SPOOL_ROOT/dispatch/vendor-probe}/agy-limit-seen.tsv" k
  [[ -s "$f" ]] || return 0
  { for k in "$@"; do printf '%s\n' "$k"; done; } | awk -F'\t' 'NR == FNR { w[$0] = 1; next } $1 in w' - "$f" >"$f.$$" 2>/dev/null &&
    mv -f "$f.$$" "$f" 2>/dev/null || rm -f "$f.$$" 2>/dev/null
  return 0
}

# The lane map's JSON ({load: [...]}), or nothing when the hub is silent.
spl_spawn_place_agy_load() {
  local f="" out
  # read once a run: the agy state and the workspace rows (SPL-10382) ask it
  [[ ! -d "${SPAWN_PLACE_RUN_DIR:-}" ]] || f="$SPAWN_PLACE_RUN_DIR/agy-load"
  if [[ -s "$f" ]]; then printf '%s\n' "$(<"$f")"; return 0; fi
  if [[ -n "${SPAWN_PLACE_LOAD_CMD:-}" ]]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    out="$($SPAWN_PLACE_LOAD_CMD 2>/dev/null)"
  else
    out="$(LANE_FORMAT=json timeout "${SPAWN_SHARE_TIMEOUT:-90}" bash "$PROJ_PATH/run" -a do_spl_lane_map 2>/dev/null | grep -E '^\{' | tail -1)"
  fi
  [[ -z "$f" || -z "$out" ]] || printf '%s\n' "$out" >"$f"
  printf '%s\n' "$out"
}

# Each box's agy, one "<box>\t<in|out>\t<why>" line (SPL-5078): judged per
# box, not as one for the fleet as SPL-3998 read it (2026-11-04: every agy row
# waited on a sat banner while a-122 and a-236 answered on the main box; which
# login each box uses is not measured, so two boxes may still share one). The
# boxes are this one and the lane map's live ones. This box is out on
# spl_spawn_place_agy_out, another on its watchdog blocker from a live lane
# (spl_spawn_place_agy_boxes); a blocker from a closed lane only makes that
# box "steer" (SPL-5208): in for the every-box-out judgement, but a row is
# steered off it to a box that is in; either is out when measured without the agy
# program or its login (spool_vendor_clis, the lane map's clis; 2026-11-06:
# sat lost both, and a launch there fails and returns to position 1). No
# measurement = unknown = not out; a hub that is silent lists this box and
# the boxes with a blocker only.
spl_spawn_place_agy_state() {
  local f="" out
  # read once a run (SPL-9730): three holds ask it, each a lane map
  [[ ! -d "${SPAWN_PLACE_RUN_DIR:-}" ]] || f="$SPAWN_PLACE_RUN_DIR/agy-state"
  if [[ -s "$f" ]]; then printf '%s\n' "$(<"$f")"; return 0; fi
  out="$(spl_spawn_place_agy_state_read)"
  [[ -z "$f" ]] || printf '%s\n' "$out" >"$f"
  printf '%s\n' "$out"
}

# spl_spawn_place_agy_state's answer, read now.
spl_spawn_place_agy_state_read() {
  local outs load here clis box line
  declare -F spool_vendor_clis >/dev/null || source "$PROJ_PATH/src/bash/features/spawn-agents/lib/spool-env.inc.sh"
  load="$(spl_spawn_place_agy_load)"
  [[ -n "$load" ]] || load='{}'
  outs="$(spl_spawn_place_agy_boxes "$load")"
  here="$(spl_spawn_place_agy_out)"
  clis="$(spool_vendor_clis 2>/dev/null)" || clis="?"
  [[ "$clis" == "?" || ",$clis," == *,agy,* ]] || here="${here:-the agy program or its login is missing on $ASKS_BOX}"
  printf '%s\t%s\t%s\n' "$ASKS_BOX" "$([[ -n "$here" ]] && echo out || echo in)" "$here"
  while IFS= read -r box; do
    [[ -n "$box" && "$box" != "$ASKS_BOX" ]] || continue
    line="$(awk -F'\t' -v b="$box" '$1 == b { print $3 "\t" $2; exit }' <<<"$outs")"
    if [[ "$line" == live$'\t'* ]]; then
      printf '%s\tout\tagy on %s is at its quota limit until %s\n' "$box" "$box" "${line#*$'\t'}"
    elif [[ -n "$line" ]]; then
      printf '%s\tsteer\tagy on %s may be at its quota limit until %s, a closed lane'"'"'s blocker\n' "$box" "$box" "${line#*$'\t'}"
    elif jq -e --arg b "$box" 'any(.load[]?; .box == $b and .clis != null and ((.clis | index("agy")) == null))' <<<"$load" >/dev/null 2>&1; then
      printf '%s\tout\tthe agy program or its login is missing on %s\n' "$box" "$box"
    else
      printf '%s\tin\t\n' "$box"
    fi
  done < <({ jq -r '.load[]? | select(.live) | .box' <<<"$load" 2>/dev/null; cut -f1 <<<"$outs"; } | sort -u)
}

# Every box's why, joined, when no box's agy is in; else nothing. A steer box
# (a closed lane's blocker only) counts as in (SPL-5078 W1).
spl_spawn_place_agy_all_out() {  # [STATE]
  local st="${1:-$(spl_spawn_place_agy_state)}"
  awk -F'\t' '$2 != "out" { exit 1 }' <<<"$st" || return 0
  cut -f3 <<<"$st" | paste -sd ';' - | sed 's/;/; /g'
}

# The other boxes' watchdog limit blockers (SPL-3998) as
# "<id>\t<box>\t<reset epoch>\t<msg_id8>\t<sent epoch>" lines: reset ahead
# of NOW, sent after SINCE (epoch, 0 = any), from a box that is not this one.
# Each file is judged by itself (SPL-10400): one that holds no JSON costs its
# own record and a WARN line, never the files after it. One jq for them all;
# grep ends each file's last line, which jq -R would join to the next file.
spl_spawn_place_agy_recs() {  # SINCE NOW
  local here="${ASKS_BOX:-${SPOOL_DESK_BOX:-}}" f line files=()
  for f in "$SPOOL_ROOT"/*/inbox/*--watchdog-093-s2-kind-limit-a-*.json "$SPOOL_ROOT"/*/archive/*--watchdog-093-s2-kind-limit-a-*.json; do
    if [[ -s "$f" ]]; then files+=("$f"); elif [[ -e "$f" ]]; then do_log "WARN $f is empty: no agy limit read from it" >&2; fi
  done
  (( ${#files[@]} )) || return 0
  while IFS= read -r line; do
    if [[ "$line" == BAD$'\t'* ]]; then do_log "WARN ${line#*$'\t'} is not whole JSON: no agy limit read from it" >&2; else printf '%s\n' "$line"; fi
  done < <({ LC_ALL=C grep -aH '' -- "${files[@]}" 2>/dev/null || :; } | TZ=UTC jq -Rnr --arg here "$here" --argjson since "$1" --argjson now "$2" '
    reduce (inputs | split(".json:")) as $l ({}; .[$l[0] + ".json"] += [$l[1:] | join(".json:")])
    | to_entries[] | .key as $f | (.value | map(select(test("\\S")))) as $t
    | (if $t == [] then null else try [$t | join("\n") | fromjson] catch (try [$t[] | fromjson] catch null) end) as $v # one value, else one a line
    | if $v == null then "BAD\t\($f)" else $v[] | try (
        (.body // "" | capture("^WATCHDOG \\(093 S2 kind=limit\\): (?<id>a-[0-9]+) is on its usage limit until (?<u>[0-9T:-]+Z).* box (?<b>[a-z0-9-]+),")) as $c
        | select($c.b != $here and ($c.u | fromdate) > $now and ((.ts // "") | try fromdate catch 0) > $since) # TZ=UTC jq
        | "\($c.id)\t\($c.b)\t\($c.u | fromdate)\t\(.msg_id // "" | .[0:8])\t\((.ts // "") | try fromdate catch 0)") catch empty end' | sort -u) # TZ=UTC jq
}

# The other boxes whose agy login is on its limit (SPL-4020), one
# "<box>\t<UTC> (<evidence>)\t<live|closed>" line per box, its latest reset.
# A blocker holds while its reset is ahead and its lane is live on its box
# (SPL-5078, the check SPL-3846 set): in that box's busy_ids of LOAD, the lane
# map's JSON, read from its BOX-0 row. A banner from a lane with no window
# proves nothing either way, and with agy.ok unwritten nothing else would
# clear it before its reset, so it is "closed": it holds no box, it only
# steers a row off it (SPL-5208, SPL-4020's a-097). A closed lane's blocker
# sent within LANE_MIX_LIMIT_FRESH s (default 21600, the window this box's own
# limit verdict holds) is live too (SPL-7232): an agy lane that stops on the
# limit at its start closes at once, so every blocker from that box came from
# a closed lane, the box read steer, and the placer kept starting agy there
# (2026-12-03: a-501, a-504, a-508, a-466, then a-598 .. a-695 on the main
# box). SPL-5208's stale banner was days old. A box with a live blocker is
# live. No load for that box, or only its lane rows (src rows): liveness
# unknown, live. A probe here proves nothing about another box's login, so
# agy.ok is not read.
spl_spawn_place_agy_boxes() {  # LOAD
  local load="$1" id box u m s lv ev now
  [[ -n "$load" ]] || load='{}'
  now="$(date +%s)"
  while IFS=$'\t' read -r id box u m s; do
    [[ -n "$id" ]] || continue
    lv=1 ev=""
    if jq -e --arg b "$box" --arg i "$id" 'any(.load[]?; .box == $b and .src != "rows" and ((.busy_ids // []) | index($i) == null))' <<<"$load" >/dev/null 2>&1; then
      lv=0
      (( now - ${s:-0} < ${LANE_MIX_LIMIT_FRESH:-21600} )) && lv=1 ev=", sent $(( (now - s) / 60 ))m ago by a closed lane"
    fi
    printf '%s\t%s\t%s\t%s (%s@%s S2 kind=limit, its watchdog'"'"'s blocker %s%s)\n' \
      "$box" "$lv" "$u" "$(date -u -d "@$u" +%FT%TZ)" "$id" "$box" "$m" "$ev"
  done <<<"$(spl_spawn_place_agy_recs 0 "$now")" | sort -t $'\t' -k1,1 -k2,2nr -k3,3nr |
    awk -F'\t' '!s[$1]++ { print $1 "\t" $4 "\t" ($2 ? "live" : "closed") }'
}

# The ids with a live process on this box as "|<id>|<id>|" ("|" = none), from
# the lease loop's agent-run.tsv (SPAWN_PLACE_AGENT_RUN, default
# $SPOOL_ROOT/dispatch/agent-run.tsv: "# agent-run v1 <epoch>", then one
# "<id>\t<run|stop>..." row per live id) while it is younger than
# SPAWN_PLACE_RUN_STALE s (default 300). No fresh report prints nothing:
# liveness unknown, every record counts as before.
spl_spawn_place_agy_live() {
  local f="${SPAWN_PLACE_AGENT_RUN:-$SPOOL_ROOT/dispatch/agent-run.tsv}" at="" id ids="|"
  [[ -r "$f" ]] || return 0
  read -r _ _ _ at _ <"$f"
  [[ "$at" =~ ^[0-9]+$ ]] && (( $(date +%s) - at <= ${SPAWN_PLACE_RUN_STALE:-300} )) || return 0
  while IFS=$'\t' read -r id _; do
    [[ "$id" == \#* || -z "$id" ]] || ids+="$id|"
  done <"$f"
  echo "$ids"
}

# 2c. While agy is out on every box (spl_spawn_place_agy_all_out), a queued row
# the placer launches HOLDS when it is placed as agy (SPL-3024: agy was picked
# on purpose, review or not), or when its swap is to agy (spl_spawn_place_swap)
# and it is a review (spl_spawn_place_review, SPL-3018): claude would break
# the cross-vendor review of a claude author (SPL-2942). A held row stays
# queued and out of this tick's line, so it blocks no other row; one INFO line
# and its .place.wait line name the reset; the agy line of any row not held
# this tick is dropped (SPL-3138: agy back in quota, or the row no longer
# holds). Prints ROWS minus the held ones. A review seat comes here as the
# vendor spl_spawn_place_review_vendor gave it (SPL-8301).
spl_spawn_place_agy_hold() {  # MARKED ROWS
  local out="" id vendor slug brief why held=()
  while IFS=$'\t' read -r id vendor slug; do
    spl_spawn_place_brief_r "$slug"; brief="$REPLY"
    [[ -n "$brief" ]] || continue
    if [[ "$vendor" == agy ]]; then
      why="placed as agy"
    else
      [[ "$(spl_spawn_place_swap mistral "$brief" | cut -f1)" == agy ]] || continue
      spl_spawn_place_review "$brief" || continue
      why="a review row stays cross-vendor (SPL-2942)"
    fi
    [[ -n "$out" ]] || out="$(spl_spawn_place_agy_all_out)"
    [[ -n "$out" ]] || break
    why="$why, and $out"
    spl_spawn_place_wait "$id" "$why"
    do_log "INFO hold: ask ${id:0:8}: $why; it stays queued" >&2
    held+=("$id")
  done < <(jq -r '.[] | select(.state == "queued" and ._l and (._ws | not) and ((.placement // "") | test("^(mistral|agy):")))
    | "\(.ask_id)\t\(.placement | sub(":.*$"; ""))\t\(.placement | sub("^[^:]*:"; ""))"' <<<"$1")
  spl_spawn_place_wait_keep held "$(printf '%s\n' "${held[@]}")" "(placed as agy|stays cross-vendor \\(SPL-2942\\)), and "
  jq -c --argjson h "$(spl_spawn_place_json_ids "${held[@]}")" '[.[] | select(.ask_id as $i | $h | index($i) | not)]' <<<"$1"
}

# 2d. A queued row with a placement but no brief file here, last written on
# another box (writer_box), HOLDS (SPL-3470): briefs are written on the box of
# the dispatcher that queued the row, and the placer moves with the orch role.
# Handing it to the holder would make the holder decline it, and a declined
# ask cannot be queued again (13 rows on 2026-10-25). A held row stays queued
# and out of this tick's line, so it blocks no other row; one INFO line and
# its .place.wait line name the box; the line of a row no longer held is
# dropped. No writer_box, or this box: not held (4b hands it off as before).
# The After: hold its own box sent the hub (spl_spawn_place_home_p1_send,
# "held: waiting on ...") is kept at the head of the reason, "on <box>:
# held: ...; ", so the holder's holds map does not wipe it and the PRIO-01
# gate still reads the prerequisite (spl_spawn_q_p1_pre, SPL-8310 R7 c-239
# W1). A row whose brief this box refuses (its never_workspaces, SPL-9386)
# HOLDS the same way, whatever box queued it, with a reason that names no
# slug; its one log line is the fetch's (spl_spawn_brief_skip).
# Prints ROWS minus the held ones.
spl_spawn_place_away_hold() {  # MARKED ROWS
  local id slug wb prio hr why held=() rx='(held: waiting on [^;]*)'
  local -A skip=()
  declare -F spl_spawn_brief_skipped >/dev/null || source "${BASH_SOURCE[0]%/*}/spl-spawn-brief-fetch.func.sh"
  while IFS=$'\t' read -r id why; do skip[$id]="$why"; done < <(spl_spawn_brief_skipped)
  while IFS=$'\x1f' read -r id slug wb prio hr; do
    if [[ -n "${skip[$id]-}" ]]; then
      why="its brief is kept off $ASKS_BOX: ${skip[$id]}; it is placed by another box's placer"
      [[ ! "$hr" =~ $rx ]] || why="on ${wb:-another box}: ${BASH_REMATCH[1]}$(spl_spawn_place_p1_note "$prio"); $why"
      spl_spawn_place_wait "$id" "$why"
      held+=("$id"); continue
    fi
    [[ -n "$wb" && "$wb" != "$ASKS_BOX" ]] || continue
    why="its brief $slug.md is not under ${SPAWN_PLACE_BRIEF_DIR:-$SPOOL_ROOT/dispatch/briefs} on $ASKS_BOX: it was queued on $wb, so the file is there; it is placed from $wb, or here once the file is copied here"
    [[ ! "$hr" =~ $rx ]] || why="on $wb: ${BASH_REMATCH[1]}$(spl_spawn_place_p1_note "$prio"); $why"
    spl_spawn_place_wait "$id" "$why"
    do_log "INFO hold: ask ${id:0:8}: $why; it stays queued" >&2
    held+=("$id")
  done < <(jq -r '.[] | select(.state == "queued" and (._l | not) and (.placement // "") != "")
    | [.ask_id, (.placement | sub("^[^:]*:"; "")), (.writer_box // ""), (.priority // 3 | tostring), (.hold_reason // "" | gsub("[\u001f\n]"; " "))] | join("\u001f")' <<<"$1")
  spl_spawn_place_wait_keep held "$(printf '%s\n' "${held[@]}")" "(is not under .* on [^:]*: it was queued on |its brief is kept off [^:]*: )"
  jq -c --argjson h "$(spl_spawn_place_json_ids "${held[@]}")" '[.[] | select(.ask_id as $i | $h | index($i) | not)]' <<<"$1"
}

# 2e. A queued row the placer can launch whose slug is hand-pinned to a box
# at or past its overflow mark, CORDONED, DEGRADED, RECOVERING or AT CAP
# (spl_spawn_place_pin_full) HOLDS (SPL-4009): it stays queued, out of this
# tick's line, so it blocks no other row; one INFO line and its .place.wait
# line say why. Before, the hold was judged on the head only, and one row
# pinned to a full box stopped every row behind it (27 queued, none placed,
# 2026-10-28). do_spl_box_pick runs once per tick per (vendor, seat) pair, only
# when a row is pinned, with BOX_PICK_KIND and BOX_PICK_REVIEW_SEAT so a
# pinned claude or grok row holds on its vendor's weekly quota and on DISK, as
# an unpinned one does (SPL-6539); agy stays with spl_spawn_place_agy_box_hold.
# The line of a row no longer held is dropped, for a box id with dashes too:
# before, the prune matched "^pinned to [a-z0-9]+: ", so a row pinned to a
# dashed box kept "is CORDONED" after the cordon expired, launched and failed
# back into line (ask 2481cb12, SPL-8031). A logged review seat
# (spl_spawn_place_pin_seat) is judged at the seats' own overflow mark and
# weekly mark, as an unpinned one is (spl_spawn_place_seat_past, SPL-6521):
# before, a hand-<box>- seat held at 200% of the box's high and never reached
# that pass. A logged review seat whose pinned box is past the seats' mark
# FALLS OVER (SPL-6617) to the fleet pick at that mark with BOX_PICK_KIND = its
# vendor (spl_spawn_place_pin_fallover): another box under the mark that has
# the vendor's CLI. The row then carries that box as _b, the launch's SPAWN_BOX
# (spl_spawn_place_take: _b before the pin); no such box -> it holds as before.
# Before, 10 agy R7 seats pinned to sat at 278..547% held up to 238 min while
# another box had room and agy. Only the overflow hold falls over: a seat whose
# pin is held for any other reason (weekly, DISK, CORDONED, DEGRADED,
# RECOVERING, AT CAP) holds on it (R7 W2). Nor does a seat whose brief keeps
# it on its box (spl_spawn_place_pin_stays: Box: <box> ONLY, the data rule;
# SPL-7239): it holds and its hold line says why. It is judged before the
# fall-over cache, which is per vendor and box, not per brief. Every other
# pinned row keeps its pin.
# HW THROTTLE holds every pinned row, seat or not, and no seat falls over from it.
# SPL-10169: a row whose brief has a "Box-only: <box>" line also holds while
# that box has no BOX line (spl_spawn_place_box_only_why); any other pinned row
# is still tried there.
# SPL-9736 (HUM-10, t1 6d00fb7f msg 271f815d; msg 968a7a95 "the check to not
# OVERLOAD"): a row HAND-pinned to its box (hand-<box>-, <box>hand-; not a
# home placer's own box) that is no review seat holds at the HIGH mark of the
# box's band, not at the overflow mark (200 % of it): before, a priority 1 row
# pinned to a full box started there as one lane more (example 38 of
# SPL-9729). A review seat keeps its marks above. A priority 1 row held on its
# box's load (spl_spawn_place_pin_p1) asks for a pause of a lane of that box.
# Prints ROWS minus the held ones, the fallen-over ones with _b.
spl_spawn_place_pin_hold() {  # MARKED ROWS
  local id vendor slug box why pre kind seat rseat key ak held=() ps=() seats ovf alt stay to='{}' high p1done=0
  local -A outs=() alts=()
  seats="$(spl_spawn_place_seats "$1" | jq -r '.[].ask_id')"
  while IFS=$'\t' read -r id vendor slug; do
    mapfile -t ps < <(spl_spawn_place_slug "$slug")
    box="${ps[0]}"
    [[ -n "$box" ]] || continue
    seat=0; rseat=0; ovf=""; high=0
    [[ "${ps[1]}" == "$slug" ]] || high=1
    if spl_spawn_place_pin_seat "$seats" "$id" "$slug"; then
      seat=1; ovf="$(spl_spawn_place_seat_overflow)" && rseat=1
    fi
    [[ -n "$ovf" ]] || ovf="${BOX_PICK_OVERFLOW:-200}"
    (( seat == 0 )) || high=0
    kind="$vendor"; [[ "$kind" == agy ]] && kind=""
    key="$kind:$seat"
    [[ -v "outs[$key]" ]] || outs[$key]="$(BOX_PICK_KIND="$kind" BOX_PICK_REVIEW_SEAT="$seat" spl_spawn_place_pick_out)"
    pre="pinned to $box"
    why="$(BOX_PICK_OVERFLOW="$ovf" SPAWN_PLACE_PIN_HIGH="$high" spl_spawn_place_pin_full "$box" "${outs[$key]}")" ||
      why="$(spl_spawn_place_box_only_why "$slug" "$box" "${outs[$key]}")" ||
      { why="$(spl_spawn_place_home_over "$(jq -c --arg i "$id" 'first(.[] | select(.ask_id == $i))' <<<"$1")" "$seat" "${outs[$key]}")" && pre="no room"; } || continue
    stay=""
    (( rseat == 0 )) || [[ "$why" != *"past its overflow mark"* ]] || stay="$(spl_spawn_place_pin_stays "$slug" "$vendor")"
    [[ -z "$stay" ]] || why+="; no fall-over: $stay"
    if (( rseat == 1 )) && [[ -z "$stay" && "$why" == *"past its overflow mark"* ]]; then
      ak="$vendor:$box"; [[ "$vendor" != mistral ]] || ak+=":$slug"
      [[ -v "alts[$ak]" ]] || alts[$ak]="$(spl_spawn_place_pin_fallover "$vendor" "$box" "$ovf" "$slug")"
      alt="${alts[$ak]}"
      if [[ -n "$alt" ]]; then
        do_log "INFO ask ${id:0:8} is a review seat pinned to $box: $why; it falls over to $alt (the fleet pick at the seats' mark ${ovf}%, with the $vendor CLI)" >&2
        to="$(jq -c --arg i "$id" --arg b "$alt" '.[$i] = $b' <<<"$to")"
        continue
      fi
    fi
    [[ -z "${SPAWN_PLACE_ONLY_BOX:-}" ]] || why+=" (a home placer starts lanes only here, SPL-8809)"
    spl_spawn_place_wait "$id" "$pre: $why"
    do_log "INFO hold: ask ${id:0:8} is pinned to $box: $why; it stays queued" >&2
    held+=("$id")
    (( p1done == 1 )) || ! spl_spawn_place_pin_p1 "$1" "$id" "$box" "$why" || p1done=1
  done < <(jq -r '.[] | select(.state == "queued" and ._l) | "\(.ask_id)\t\(if (.placement | test(":")) then (.placement | sub(":.*$"; "")) else "" end)\t\(.placement | sub("^[^:]*:"; ""))"' <<<"$1")
  spl_spawn_place_wait_keep held "$(printf '%s\n' "${held[@]}")" "^pinned to [a-z0-9][a-z0-9-]*: |^no room: .*over its high mark "
  jq -c --argjson h "$(spl_spawn_place_json_ids "${held[@]}")" --argjson to "$to" \
    '[.[] | select(.ask_id as $i | $h | index($i) | not) | if $to[.ask_id] then ._b = $to[.ask_id] else . end]' <<<"$1"
}

# SPL-9736: the row ID of MARKED ROWS, held on its pinned BOX for WHY, is at
# effective priority 1 and WHY says the box is full (its high or overflow mark,
# NO ROOM, its lane cap, its agent window ceiling; not a cordon, DEGRADED,
# RECOVERING, HW THROTTLE, the disk, memory or a weekly quota): the holder's tick asks
# spl_spawn_place_preempt to pause a priority 2..5 lane OF THAT BOX, so the
# row starts there, never on another box (HUM-10 msg 98ac9978: a new 1
# "bypasses EVERYTHING and even pauses prio 2,3,4,5 lanes"). Every lane of the
# box a 1 or protected: nothing is paused, the row waits with the one blocker
# of do_spl_lane_preempt. A home placer asks no pause (as at the head). 0 = a
# lane was paused (one per tick), 1 = none.
spl_spawn_place_pin_p1() {  # MARKED ROWS ID BOX WHY
  local row
  [[ -z "${SPAWN_PLACE_ONLY_BOX:-}" ]] || return 1
  [[ "$4" == *" is at or over its high mark ("* || "$4" == *" is past its overflow mark ("* || "$4" == "box $3 NO ROOM ("* \
    || "$4" == *", AT LANE CAP: not picked" || "$4" == "box $3 WINDOWS "* || "$4" == "box $3 AGENTS "* ]] || return 1
  row="$(jq -c --arg i "$2" 'first(.[] | select(.ask_id == $i)) // empty' <<<"$1")"
  [[ -n "$row" ]] || return 1
  spl_spawn_place_preempt "$row" "pinned to $3: $4" "${holder:-}" "$3" >&2
}

# Returns 0 when the row ID (pinned SLUG) is a logged review seat: its ask id
# is one of SEAT_IDS (spl_spawn_place_seats) and its brief's heading says
# review (spl_spawn_place_seat_pass). Else returns 1: the row keeps the
# overflow mark and its vendor's own weekly mark.
spl_spawn_place_pin_seat() {  # SEAT_IDS ID SLUG
  local brief
  grep -qxF -e "$2" <<<"$1" || return 1
  spl_spawn_place_brief_r "$3"; brief="$REPLY"
  [[ -n "$brief" ]] && spl_spawn_place_seat_pass "$brief"
}

# 2f. A queued row the placer would launch as agy (placed as agy, or swapped
# to agy and not turned to claude by spl_spawn_place_vendor) is judged
# against the box it goes to (SPL-4020, SPL-5078): each box's agy login has its own
# quota (2026-10-28: agy answered on sat while every a- seat on the main box
# showed "Individual quota reached" until 11-03), and once those seats were
# closed no record held, so sat launched a-097 onto the main box. While any
# box is out (spl_spawn_place_agy_state), the target is the box a review seat
# fell over to (its _b from spl_spawn_place_pin_hold, judged as a pin,
# SPL-6617), else the pinned slug's box,
# else do_spl_box_pick's pick (BOX_PICK_KIND=agy). Target out: an unpinned row
# goes to a box that is in and not full (spl_spawn_place_pin_full), this box
# first, else to a steer box; else it HOLDS, queued, out of this tick's line,
# the why in .place.wait. Target steer (only a closed lane's blocker, SPL-5208):
# an unpinned row goes to a box that is in and not full, else it launches on
# the target; it never holds (SPL-5078 W1). Target in:
# the row carries it as _b, the launch's SPAWN_BOX, so the launch goes where
# it was judged. With no row placed as agy or mistral it returns before the
# state, which runs the lane map (10.6 s on sat, n=1, on a 1-min cron).
# Prints ROWS minus the held ones.
spl_spawn_place_agy_box_hold() {  # MARKED ROWS
  local st id vendor slug fb off out brief pin box pout="" lout="" why held=() to='{}'
  local rx="^(agy on [a-z0-9-]+ is at its quota limit until |agy is out of quota until |the agy program or its login is missing on )"
  jq -e 'any(.[]; .state == "queued" and ._l and ((.placement // "") | test("^(mistral|agy):")))' <<<"$1" >/dev/null 2>&1 || {
    spl_spawn_place_wait_keep held "" "$rx"; echo "$1"; return 0
  }
  st="$(spl_spawn_place_agy_state)"
  [[ -n "$(awk -F'\t' '$2 != "in"' <<<"$st")" ]] || { spl_spawn_place_wait_keep held "" "$rx"; echo "$1"; return 0; }
  while IFS=$'\x1f' read -r id vendor slug fb off; do  # not a tab: IFS whitespace folds an empty box
    spl_spawn_place_brief_r "$slug"; brief="$REPLY"
    [[ -n "$brief" ]] || continue
    if [[ "$vendor" == mistral ]]; then
      [[ "$(spl_spawn_place_swap mistral "$brief" | cut -f1)" == agy ]] || continue
      if ! spl_spawn_place_review "$brief"; then
        [[ -n "$lout" ]] || lout="$(spl_spawn_place_agy_all_out "$st")" lout="${lout:--}"
        [[ "$lout" == - ]] || continue
      fi
    fi
    pin="${fb:-$(spl_spawn_place_slug "$slug" | sed -n 1p)}"
    [[ -n "$pin$pout" ]] || pout="$(BOX_PICK_KIND=agy spl_spawn_place_pick_out)"
    out="$pout"; [[ -n "$pin" || -z "$off" ]] || out="$(SPAWN_PLACE_LEAVE_OUT="$off" BOX_PICK_KIND=agy spl_spawn_place_pick_out)"  # SPL-9956
    if why="$(spl_spawn_place_agy_target "$st" "$pin" "$out")"; then
      box="${why%%$'\t'*}" why="${why#*$'\t'}"
      [[ -n "$box" ]] || continue
      [[ -z "$why" ]] || do_log "INFO ask ${id:0:8}: $why: it launches on $box" >&2
      [[ -n "$pin" ]] || to="$(jq -c --arg i "$id" --arg b "$box" '.[$i] = $b' <<<"$to")"
      continue
    fi
    spl_spawn_place_wait "$id" "$why"
    do_log "INFO hold: ask ${id:0:8}: $why; it stays queued" >&2
    held+=("$id")
  done < <(jq -r '.[] | select(.state == "queued" and ._l and (._ws | not) and ((.placement // "") | test("^(mistral|agy):")))
    | [.ask_id, (.placement | sub(":.*$"; "")), (.placement | sub("^[^:]*:"; "")), ._b // "", (._pb // [] | join(" "))] | join("\u001f")' <<<"$1")
  spl_spawn_place_wait_keep held "$(printf '%s\n' "${held[@]}")" "$rx"
  jq -c --argjson h "$(spl_spawn_place_json_ids "${held[@]}")" --argjson to "$to" \
    '[.[] | select(.ask_id as $i | $h | index($i) | not) | if $to[.ask_id] then ._b = $to[.ask_id] else . end]' <<<"$1"
}

# 2f. The box a row goes to as agy under STATE (spl_spawn_place_agy_state): PIN,
# else do_spl_box_pick's pick (PICK_OUT, its output when the caller read it).
# Prints "<box>\t<why it is not the pick>" (the why empty when it is), or an
# empty line when the pick names no box, and returns 0. That box out, and no
# other in or steer box with room for an unpinned row: prints why, returns 1.
# The one judge for spl_spawn_place_agy_box_hold and the review seats that move
# to agy (spl_spawn_place_vendor_out, spl_spawn_place_review_next; SPL-8301).
spl_spawn_place_agy_target() {  # STATE PIN [PICK_OUT]
  local box="$2" pout="${3:-}" line sb why a="" full=""
  if [[ -z "$box" ]]; then
    [[ -n "$pout" ]] || pout="$(BOX_PICK_KIND=agy spl_spawn_place_pick_out)"
    box="$(sed -n 's/^pick=\([a-z0-9][a-z0-9-]*\).*$/\1/p' <<<"$pout" | tail -1)"
    [[ -n "$box" && "$box" != hold && "$box" != nokind ]] || { echo; return 0; }
  fi
  line="$(awk -F'\t' -v b="$box" '$1 == b && $2 != "in" { print $2 "\t" $3; exit }' <<<"$1")"
  [[ -n "$line" ]] || { printf '%s\t\n' "$box"; return 0; }
  sb="${line%%$'\t'*}" why="${line#*$'\t'}"
  if [[ -z "$2" ]]; then
    a="$(spl_spawn_place_agy_alt "$1" in)"
    [[ -n "$a" || "$sb" != out ]] || a="$(spl_spawn_place_agy_alt "$1" steer)"
    if [[ -n "$a" ]] && ! full="$(spl_spawn_place_pin_full "$a" "$pout")"; then printf '%s\t%s\n' "$a" "$why"; return 0; fi
  fi
  [[ "$sb" == out ]] || { printf '%s\t\n' "$box"; return 0; }
  printf '%s, and %s\n' "$why" "${full:-the row is pinned there}"
  return 1
}

# The first box of STATE (spl_spawn_place_agy_state) whose agy is WHICH (in,
# steer), this box first, or nothing; never the box at its agent window
# ceiling (SPAWN_PLACE_FULL_HERE, SPL-9352), nor one whose own run is on (SPL-9989).
spl_spawn_place_agy_alt() {  # STATE WHICH
  awk -F'\t' -v h="$ASKS_BOX" -v w="$2" -v x=" ${SPAWN_PLACE_FULL_HERE:-} ${BOX_PICK_OWN_RUNS:-} " '$2 == w && !index(x, " " $1 " ") { if ($1 == h) { print $1; f = 1; exit } if (!a) a = $1 } END { if (!f && a) print a }' <<<"$1"
}

# The brief file of SLUG on this box, or nothing; a hand-pinned SLUG falls
# back to its slug without the hand prefix.
spl_spawn_place_brief() {  # SLUG
  spl_spawn_place_brief_r "$1"
  [[ -z "$REPLY" ]] || printf '%s' "$REPLY"
  return 0
}

# REPLY = spl_spawn_place_brief's file of SLUG, or "". Builtins only, in the
# caller's shell: the per-row loops of a tick call it (SPL-7555; before, each
# row cost a $(...), a pipe and a tail).
spl_spawn_place_brief_r() {  # SLUG
  local d="${SPAWN_PLACE_BRIEF_DIR:-$SPOOL_ROOT/dispatch/briefs}" f c="$1"
  REPLY=""
  [[ -n "$1" ]] || return 0
  spl_spawn_place_pin_r "$1"; c="$PIN_SLUG" REPLY=""
  for f in "$d/$1.md" "$d/c001-$1.md" "$d/$c.md" "$d/c001-$c.md"; do
    [[ -s "$f" ]] && { REPLY="$f"; return 0; }
  done
  return 0
}

# 4a'. A logged review seat row first goes to spec 206 F12 (SPL-8329,
# spl-review-standing.func.sh): 0 = a standing reviewer seat took it, launch
# nothing; 1 = launch as before (both cnf switches off: at once). A seat
# launched from a review-standing slug joins the standing seats
# (spl_spawn_after_launched).
# A standing seat takes its round without the launcher, so without its check of
# a box's never_workspaces. A round of a workspace some box refuses, or of an
# unknown one while a box has such a list, is handed to none (SPL-9384): it
# launches, and the launcher keeps it off that box. Its second reviewer (the
# pair) is still made, as a queue row, and launches the same way. So does a
# round whose brief has a "Box-only:" line: a standing seat may be on any box.
spl_spawn_place_standing() {  # HOLDER ROW VENDOR SLUG BRIEF
  spl_spawn_place_box_only_r "$4"
  [[ -z "$REPLY" ]] && ! spl_spawn_place_ws_refused "$5" "$2" || local -x REVIEW_STANDING=off
  declare -F spl_review_standing_take >/dev/null || source "$PROJ_PATH/src/bash/run/spl-review-standing.func.sh"
  spl_review_standing_take "$@"
}

# 0 when some box refuses the workspace of BRIEF's or ROW's discussion, or it
# is unknown while a box has a never_workspaces list. No list: 1, no hub call.
# Limits that do not read: 0, the launcher judges the row.
spl_spawn_place_ws_refused() {  # BRIEF ROW
  local own cnf app ws
  declare -F spl_lane_workspaces >/dev/null || source "$PROJ_PATH/lib/bash/funcs/spl-box-limits.func.sh"
  app="$(basename "$PROJ_PATH")"; app="${app%-orc}"
  cnf="${BOX_PICK_CNF:-$APP_PATH/$app-cnf/$app/all.env.yaml}"
  own="$(SPL_PRIVATE_WARN=0 spl_box_limits "$cnf" 2>/dev/null)" || return 0
  spl_box_ws_listed "$own" || return 1
  ws="$(spl_lane_workspaces "$1" "$(jq -r '.discussion // ""' <<<"$2")" "$(spl_brief_workspaces "$1" | paste -sd, -)" 2>/dev/null)"
  spl_box_ws_refused "$own" "$ws"
}

# 4a. The existing launcher. The new id closes the ask; HOLD (returns 10) or
# a failure puts it back in line. PIN (a hand-pinned slug's box) is its
# SPAWN_BOX. A pinned box that gave no reply returns 10 too (SPL-5143): each
# such failure re-armed the gap and the row was picked first again, 4 h with
# nothing placed on any box (2026-11-07). A retry can start the lane again each
# time the box takes the request and only its reply is lost: the pinned path has
# no slug check and nothing caps the retries, so spl_spawn_place_dark_hold only
# paces them to one try per SPAWN_PLACE_DARK_RETRY_MIN. Why not a skip of rows that failed lately: that
# keeps the gap armed, a dark box would still cost a slot on every try.
# spawn-window's REFUSED for a missing vendor CLI (exit 13: the box it would
# start on, a pinned one included, is measured without the program) holds the
# same way, its reason in .place.wait (SPL-5397): no gap slot, no blocker.
spl_spawn_place_launch() {  # HOLDER ROW VENDOR SLUG BRIEF [PIN] [TRIED]
  local holder="$1" id rc=0 seat=0 ovf="${BOX_PICK_OVERFLOW:-}" fly REPLY ws
  id="$(jq -er '.ask_id' <<<"$2")" || return 1
  if [[ "$(spl_spawn_place_seats "[$2]")" != '[]' ]]; then
    if spl_spawn_place_seat_pass "$5"; then
      seat=1
      ovf="$(spl_spawn_place_seat_overflow)" || ovf="${BOX_PICK_OVERFLOW:-}"
      do_log "INFO ask ${id:0:8} is a logged review seat: it launches on the review-seat weekly mark (env.box.quota.review_seat_max_pct)${ovf:+ and overflow mark $ovf%}"
    else
      do_log "WARN ask ${id:0:8} is logged as a review seat by its slug ($4), but its brief's first heading does not say review: it launches on the weekly mark"
    fi
  fi
  spl_spawn_place_ws_launch "$holder" "$id" "$3" "$5" "${6:-}" || return 10  # SPL-10382
  ws="$REPLY"
  (( seat == 0 )) || [[ -n "$ws" ]] || ! spl_spawn_place_standing "$holder" "$2" "$3" "$4" "$5" || return 0
  if spl_spawn_place_last_look "$holder" "$id" "$3" "$seat" "$ovf" "${6:-}" "$2" || spl_spawn_place_full_launch_hold "$holder" "$id" "${6:-}" ||
    spl_spawn_place_closed_hold "$id" "${6:-}" "$holder"; then return 10; fi  # SPL-9529, SPL-9352, SPL-10341
  local -x BOX_PICK_HIGH=""  # SPL-10222: the launcher's own pick keeps an author row off a box over its high mark
  [[ "$seat" == 1 || -n "${6:-}" ]] || ! spl_spawn_place_author_row "$2" || BOX_PICK_HIGH=1
  # The lane row's topic (spec 153 3.4): the ask's topic, set once for both
  # launch lines, when it is a full hub uuid, or the 8 hex of a dispatch-<topic8>
  # task, which the hub resolves to the full uuid at put (3.12); any other
  # task name sets nothing; else the ask's discussion (3.20, R7 c-343 W1)
  local ask_topic ask_disc; ask_topic="$(jq -r '.topic // ""' <<<"$2")"; ask_disc="$(jq -r '.discussion // ""' <<<"$2")"
  if [[ "$ask_topic" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]]; then
    local -x SPAWN_LANE_TOPIC="${BASH_REMATCH[0]}"
  elif [[ "$ask_topic" =~ ^dispatch-([0-9a-f]{8})$ ]]; then
    local -x SPAWN_LANE_TOPIC="${BASH_REMATCH[1]}"
  elif [[ "$ask_disc" =~ ^[0-9a-f]{8}((-[0-9a-f]{4}){3}-[0-9a-f]{12})?$ ]]; then
    local -x SPAWN_LANE_TOPIC="${BASH_REMATCH[0]}"
  fi
  spl_spawn_place_ask_topic "$5" "${SPAWN_LANE_TOPIC:-}" "$2"
  fly="$(spool_asks_dir)/.place.flight/$id"
  rm -rf "${fly:?}"; mkdir -p "$fly" && printf '%s\0' "$seat" "${SPAWN_PLACE_READ:-}" "$@" >"$fly/args" || return 1
  # stdout is the launcher's "<ID>[@<box>] <PANE>"; its stderr names other ids
  ( spl_spawn_place_flight_fds
    if [[ -n "${SPAWN_PLACE_LAUNCH_CMD:-}" ]]; then
      # shellcheck disable=SC2086 # a command line, split on purpose
      SPAWN_ASK_ID="$id" SPAWN_ASKED_BY="$(spl_spawn_place_asker "$2")" SPAWN_BOX="${6:-}" BOX_PICK_REVIEW_SEAT="$seat" BOX_PICK_OVERFLOW="$ovf" $SPAWN_PLACE_LAUNCH_CMD "$3" auto "${ws:-${SPAWN_PLACE_WORKDIR:-$APP_PATH}}" "$5" "$4" || rc=$?
    else
      SPAWN_ASK_ID="$id" SPAWN_ASKED_BY="$(spl_spawn_place_asker "$2")" SPAWN_BOX="${6:-}" BOX_PICK_REVIEW_SEAT="$seat" BOX_PICK_OVERFLOW="$ovf" SPOOL_AGENT_ID="${holder%@*}" bash "$PROJ_PATH/src/bash/features/spawn-agents/scripts/spawn-window.sh" \
        "$3" auto "${ws:-${SPAWN_PLACE_WORKDIR:-$APP_PATH}}" "$5" "$4" || rc=$?
    fi
    echo "$rc" >"$fly/rc" ) >"$fly/out" 2>"$fly/err" </dev/null &
  echo $! >"$fly/pid"
  spl_spawn_place_flight_left "$fly" "$id" "${6:-}" || spl_spawn_place_landed "$fly"
}

# SPL-9736: a ci ROW (a repair of a red master) launched as AGENT on this box
# leaves its class in <spool root>/<id>/lifetime/class, so do_spl_lane_preempt
# counts the running lane as priority 1 (spl_lane_preempt_class): the hub's
# fleet-lanes row carries no class, and the brief's Class: line may name
# another one (a ci review seat). Any other row, or a lane on another box:
# nothing. Never fails the launch.
spl_spawn_place_class_note() {  # ROW AGENT
  local id="${2%@*}"
  jq -e '(.class // "") == "ci"' >/dev/null <<<"$1" || return 0
  [[ "$2" != *@* || "${2#*@}" == "${ASKS_BOX:-}" ]] || return 0
  [[ "$id" =~ ^${SPOOL_AGENT_ID_NEW_RX}$ ]] || return 0
  { mkdir -p "$SPOOL_ROOT/$id/lifetime" && printf 'ci\n' >"$SPOOL_ROOT/$id/lifetime/class"; } 2>/dev/null || :
  return 0
}

# 4a. What follows a launch, once the launcher of FLIGHT ended: at once, or for
# a start in flight when a later step lands it (SPL-9542).
spl_spawn_place_landed() {  # FLIGHT
  local fly="$1" holder id out err rc agent why nxt seat failed SPAWN_PLACE_READ
  local -a a=(); mapfile -d '' -t a <"$fly/args"
  seat="${a[0]}" SPAWN_PLACE_READ="${a[1]}"; set -- "${a[@]:2}"
  holder="$1" id="$(jq -r '.ask_id' <<<"$2")" err="$fly/err" rc="$(cat "$fly/rc" 2>/dev/null || echo 1)"
  failed="$(spl_spawn_place_failed_kind "$rc" "$err")"
  out="$(<"$fly/out")"$'\n'"$(awk '(/ carries issue / && !c++) || (/load target: / && !l++)' "$err")"$'\n'"$(tail -3 "$err")"; rm -rf "${fly:?}"
  # the id letters every launcher mints, from their one home (SPL-5470: o- was missing)
  [[ -n "${SPOOL_AGENT_ID_NEW_RX:-}" ]] || source "$PROJ_PATH/src/bash/features/spawn-agents/lib/spool-env.inc.sh"
  agent="$(grep -oE "^${SPOOL_AGENT_ID_NEW_RX}(@[a-z0-9][a-z0-9-]{0,31})?( |\$)" <<<"$out" | tail -1 | tr -d ' ')"
  if (( rc == 0 )) && [[ -n "$agent" ]]; then
    [[ "$agent" == *@* ]] || agent="$agent@$ASKS_BOX"
    printf '%s\n' "$agent" >"$(spool_asks_dir)/.place.agent"; spl_spawn_place_launch_note "$id" "$agent" "$out"
    spl_spawn_place_gap_arm; spl_spawn_place_wait "$id" ""; spl_spawn_place_dark_clear "${6:-}"; spl_spawn_place_failed_clear "$id" "${agent#*@}"
    spl_spawn_place_class_note "$2" "$agent"
    spl_spawn_placed_close "$id" "$holder" "$agent"
    declare -F spl_review_notify_placed >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-review-notify.func.sh"
    spl_review_notify_placed "$holder" "$agent" "$4" "$5"
    spl_spawn_after_launched "$4" "$agent" "$out"; spl_spawn_place_review_fallthrough "$5" "$3" "${7:-}" "$agent" "$4" "${6:-}"
    return 0
  fi
  (( rc != 0 )) || { spl_spawn_place_unread "$holder" "$id" "$3" "$4" "$out" "$failed" "${6:-}"; return 11; }
  ! spl_spawn_place_not_launched "$holder" "$2" "$rc" "$out" || return 0  # SPL-7233, SPL-9316: no retry
  ! nxt="$(BOX_PICK_REVIEW_SEAT="$seat" spl_spawn_place_review_next "$5" "$3" "$rc" "$out" "${7:-}" "$2" "${6:-}")" || { spl_spawn_place_launch "$1" "$2" "${nxt%%$'\t'*}" "$4" "$5" "${nxt#*$'\t'}" "${7:-} $3"; return $?; }  # SPL-8301: the next vendor of the precedence
  # a result that is not known: the claim stays, never a second lane (SPL-9730)
  if [[ "$failed" != unknown$'\t'* ]] || grep -q 'did not start (spawn-remote exit 5)$' <<<"$out"; then spl_spawn_q_op queue "$id" "$holder" >/dev/null; fi
  if (( rc == 10 )); then
    why="$(sed -n 's/^spawn-window: HOLD [^:]*: //p' <<<"$out" | tail -1 | sed 's/: queue the lane, spawn nothing.*$//; s/ Queue it; nothing was spawned\. Why unknown: / Why unknown: /; s/\. Queue it; nothing was spawned\.$//')"
    spl_spawn_place_wait "$id" "${why:-every box is past its load mark}"
    do_log "INFO ask ${id:0:8}: the launcher says HOLD (${why:-every box is past its load mark}): back in line at position 1"
    return 10
  fi
  if (( rc == 8 )) && grep -q 'did not start (spawn-remote exit 5)$' <<<"$out"; then
    spl_spawn_place_dark_note "$id" "${6:-}" 1
    why="no reply from ${6:-its box} since $(spl_spawn_place_dark_since "$id")"
    spl_spawn_place_wait "$id" "$why"
    do_log "INFO hold: ask ${id:0:8}: $why: it stays queued, the next row goes this tick"
    return 10
  fi
  why="$(sed -n 's/^spawn-window: REFUSED [^:]*: //p' <<<"$out" | tail -1 | sed 's/; nothing was spawned$//')"
  if (( rc == 13 )) && [[ -n "$why" ]]; then
    spl_spawn_place_wait "$id" "no box to start $3 on: $why"
    do_log "INFO hold: ask ${id:0:8}: no box to start $3 on: $why; it stays queued, the next row goes this tick"
    return 10
  fi
  spl_spawn_place_stopped_note "$id" "$out"
  spl_spawn_place_failed "$holder" "$id" "$rc" "$3:$4" "${6:-}" "$failed" "$out"
}

# 0 when PICK (spl_spawn_place_pick's answer) names a box that is not this
# full one (SPAWN_PLACE_FULL_HERE): not hold, nokind or nothing (SPL-9352).
spl_spawn_place_full_other() {  # PICK
  local b="${1%% *}"
  [[ "$b" =~ ^[a-z0-9][a-z0-9-]{0,31}$ && "$b" != hold && "$b" != nokind && "$b" != "${SPAWN_PLACE_FULL_HERE:-}" ]]
}

# 4a. SPL-9352, the last guard: with this box at its agent window ceiling
# (SPAWN_PLACE_FULL_HERE) a launch whose BOX (its SPAWN_BOX) is none, local
# or this box would start here or let spawn-window pick, and its pick does not
# leave this box out. The ask goes back in line with its .place.wait line;
# returns 0 (the caller returns 10, held). Else 1.
spl_spawn_place_full_launch_hold() {  # HOLDER ASK_ID BOX
  local why
  [[ -n "${SPAWN_PLACE_FULL_HERE:-}" ]] && [[ -z "$3" || "$3" == "$SPAWN_PLACE_FULL_HERE" || "$3" == local ]] || return 1
  spl_spawn_q_op queue "$2" "$1" >/dev/null
  why="this box is full: $SPAWN_PLACE_FULL_HERE is at its agent window ceiling ${SPOOL_AGENT_CEILING:-40} and the launch names no other box (SPL-9352)"
  spl_spawn_place_wait "$2" "$why"
  do_log "INFO hold: ask ${2:0:8}: $why; back in line"
}

# SPL-10341: 0 = this box is closed to new jobs: the row waits with the reason,
# its claim given back when HOLDER is given. Both marks are files of this box,
# so a silent hub changes nothing. Read before the claim and right before the
# launch: on 2027-01-01 a drain began in the middle of a run.
#   - draining (do_spl_box_leave): spawn-window refuses every start (exit 6),
#     also one for another box, so nothing is launched whatever BOX is; another
#     box's placer takes the row ("no room": it can start elsewhere)
#   - cordoned, and BOX (the SPAWN_BOX) is this box: spawn-window obeys
#     SPAWN_BOX. BOX "": its own pick leaves a cordoned box out
spl_spawn_place_closed_hold() {  # ASK_ID BOX [HOLDER]
  local why
  if [[ -e "${SPOOL_ROOT:-/var/spool-hub}/dispatch/box.leave" ]]; then
    why="no room: ${ASKS_BOX:-this box} is draining (do_spl_box_leave) and starts no job, here or on another box"
  else
    [[ -n "$2" ]] && [[ "$2" == local || "$2" == "${ASKS_BOX:-}" ]] || return 1
    declare -F spl_box_cordon_active >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-box-cordon.func.sh"
    spl_box_cordon_active | jq -e --arg b "${ASKS_BOX:-}" 'has($b)' >/dev/null || return 1
    why="pinned to ${ASKS_BOX:-}: box $(spl_box_cordon_says "${ASKS_BOX:-}")"
  fi
  [[ -z "${3:-}" ]] || spl_spawn_q_op queue "$1" "$3" >/dev/null
  spl_spawn_place_wait "$1" "$why"
  do_log "INFO hold: ask ${1:0:8}: $why; it stays queued (SPL-10341)"
}

# 4a, the two refusals a retry does not change: 0 when RC is one of them, the
# row dealt with. 16 (SPL-7233): another placer has it. 20 (SPL-9316): the lane
# has no live discussion or no issue; the holder gets the row with the reason.
spl_spawn_place_not_launched() {  # HOLDER ROW RC OUT
  local why
  (( $3 == 16 || $3 == 20 )) || return 1
  why="$(sed -n 's/^spawn-window: REFUSED [^:]*: //p' <<<"$4" | tail -1)"
  if (( $3 == 16 )); then do_log "INFO ask $(jq -r '.ask_id[0:8]' <<<"$2"): not launched, $why"; return 0; fi
  spl_spawn_place_hand "$1" "$2" "lane refused, ${why%; nothing was spawned}"
}

# 4a, exit 11 of a spawn request: spawn-window stopped the START FAIL session
# by its pane id before this re-place (SPL-7510); one INFO line names it.
spl_spawn_place_stopped_note() {  # ASK_ID OUT
  local w
  w="$(sed -n 's/^spawn-window: START FAIL \([^ ]* [^:]*\): .*placed once (SPL-7510)$/\1/p' <<<"$2" | tail -1)"
  [[ -z "$w" ]] || do_log "INFO ask ${1:0:8}: the launcher stopped its START FAIL session $w before the re-place (SPL-7510)"
}

# 4a, exit 0 and no id: the launcher printed no agent id the placer reads. A zero
# exit says it started something: before, the row went back in line as
# "failed (exit 0)" and was launched again (SPL-5470: ask 2d10de53, its box
# had answered o-805@<box>). Now the ask stays acked, handed (.place.handed: the line
# moves on) and in .place.unread, which spl_spawn_place_stalled never puts back
# in line; a human or the orch records it with do_spl_spawn_placed. One WARN
# with the output, one blocker to the holder.
spl_spawn_place_unread() {  # HOLDER ASK_ID VENDOR SLUG OUT FAILED BOX
  local d last on box
  d="$(spool_asks_dir)"; last="$(tail -3 <<<"$5" | tr '\n' ' ' | cut -c1-400)"
  printf '%s\n' "$2" >>"$d/.place.handed"
  printf '%s\n' "$2" >>"$d/.place.unread"
  # it counts as coming on its box, which answered, and holds no other row (SPL-9730)
  on="${6##*$'\t'}"; box="${on##* }"; box="${box:-${7:-local}}"; [[ "$box" != local ]] || box="${ASKS_BOX:-}"
  spl_spawn_place_failed_line "$2" "$box" "exit 0, no lane named" heard 0; spl_spawn_place_failed_coming "$box"
  do_log "WARN ask ${2:0:8}: the launch of $3:$4 exited 0 but printed no agent id; held, not retried, until it is recorded. Output: $last"
  spl_spawn_q_send "$1" "$1" blocker spawn-queue "**SPAWN QUEUE: ask ${2:0:8} ($3:$4) exited 0 with no agent id read**: the launcher may have started a lane. The ask is held and never retried; find the lane, then record it: \`ASK_ID=${2:0:8} PLACED_AS=<ID>@<box> ./run -a do_spl_spawn_placed\`. Last lines: $last" || true
}

# <asks dir>/.place.dark (SPL-5143), one line per row waiting on a silent box:
# "<ask_id>\t<box>\t<first epoch>\t<last try epoch>\t<told 0|1>". TRIED 1 stamps
# this try; a row seen again keeps its first epoch and told flag.
spl_spawn_place_dark_note() {  # ASK_ID BOX TRIED
  local f tmp
  f="$(spool_asks_dir)/.place.dark"; tmp="$f.$$"
  touch "$f"
  awk -F'\t' -v OFS='\t' -v a="$1" -v b="$2" -v t="$3" -v n="$(date +%s)" '
    $1 == a { first = $3; last = $4; told = $5; next } { print }
    END { print a, b, (first ? first : n), (t ? n : last + 0), told + 0 }' "$f" >"$tmp" && mv -f "$tmp" "$f"
}

# When ASK_ID's wait on a silent box began, for its wait line: the timestamp
# of .place.wait moves on every write, so the start is in the text.
spl_spawn_place_dark_since() {  # ASK_ID
  date -u -d "@$(awk -F'\t' -v a="$1" '$1 == a { print $3 }' "$(spool_asks_dir)/.place.dark")" +%Y-%m-%dT%H:%MZ
}

# A launch started on BOX: it answers, its rows go back in line.
spl_spawn_place_dark_clear() {  # BOX
  local f tmp
  f="$(spool_asks_dir)/.place.dark"; tmp="$f.$$"
  [[ -n "$1" && -s "$f" ]] || return 0
  awk -F'\t' -v b="$1" '$2 != b' "$f" >"$tmp" && mv -f "$tmp" "$f"
}

# 2a. A queued row pinned to a box that gave no reply in the last
# SPAWN_PLACE_DARK_RETRY_MIN HOLDS (SPL-5143, R7 W1): out of the line, so it
# uses none of a tick's SPAWN_PLACE_HOLD_TRIES. Before, five such rows took
# all the tries, every tick. Each box costs one 300 s wait per window. It runs
# after spl_spawn_place_agy_box_hold, which sets the _b box of an agy or mistral
# row (R7 W4), or a review seat's pin fall-over (SPL-6617): the box judged is
# the launch box, _b before the pin, as spl_spawn_place_take launches it (R7
# W1 of SPL-6636). Run again after each HOLD, so the other rows of a box that
# just failed go too.
# Prints ROWS minus the held ones.
spl_spawn_place_dark_hold() {  # MARKED ROWS
  local f id slug pin box last now held=() ps=() retry=$(( ${SPAWN_PLACE_DARK_RETRY_MIN:-30} * 60 ))
  f="$(spool_asks_dir)/.place.dark"
  [[ -s "$f" ]] || { echo "$1"; return 0; }
  now="$(date +%s)"
  while IFS=$'\t' read -r id slug pin; do
    mapfile -t ps < <(spl_spawn_place_slug "$slug")
    box="${pin:-${ps[0]}}"
    [[ -n "$box" ]] || continue
    last="$(awk -F'\t' -v b="$box" '$2 == b && $4 > m { m = $4 } END { print m + 0 }' "$f")"
    (( now - last < retry )) || continue
    spl_spawn_place_dark_note "$id" "$box" 0
    spl_spawn_place_wait "$id" "no reply from $box since $(spl_spawn_place_dark_since "$id")"
    do_log "INFO hold: ask ${id:0:8} is pinned to $box, which gave no reply: it stays queued, the box is tried again within ${SPAWN_PLACE_DARK_RETRY_MIN:-30} min" >&2
    held+=("$id")
  done < <(jq -r '.[] | select(.state == "queued" and ._l) | "\(.ask_id)\t\(.placement | sub("^[^:]*:"; ""))\t\(._b // "")"' <<<"$1")
  jq -c --argjson h "$(spl_spawn_place_json_ids "${held[@]}")" '[.[] | select(.ask_id as $i | $h | index($i) | not)]' <<<"$1"
}

# Drops the .place.dark lines of asks no longer in the queue, then one blocker
# to the holder for the rows dark SPAWN_PLACE_DARK_ALARM_MIN or more and not
# told yet (SPL-5143, R7 W2: the HOLD has no end, so somebody must hear of it).
# A blocker that was not delivered is sent again next tick.
spl_spawn_place_dark_alarm() {  # HOLDER MARKED ROWS
  local f tmp due min="${SPAWN_PLACE_DARK_ALARM_MIN:-120}"
  f="$(spool_asks_dir)/.place.dark"; tmp="$f.$$"
  [[ -s "$f" ]] || return 0
  awk -F'\t' -v ids="$(jq -r '[.[].ask_id] | join(" ")' <<<"$2")" '
    BEGIN { n = split(ids, a, " "); for (i = 1; i <= n; i++) K[a[i]] = 1 } $1 in K' "$f" >"$tmp" && mv -f "$tmp" "$f"
  due="$(awk -F'\t' -v n="$(date +%s)" -v s="$(( min * 60 ))" '!$5 && n - $3 >= s { print substr($1, 1, 8) " on " $2 }' "$f" | paste -sd, - | sed 's/,/, /g')"
  [[ -n "$due" ]] || return 0
  spl_spawn_q_send "$1" "$1" blocker spawn-queue "**SPAWN QUEUE: rows pinned to a box that gave no reply for ${min} min or more: ${due}.** They stay queued and the placer tries the box every ${SPAWN_PLACE_DARK_RETRY_MIN:-30} min; the box needs a look, or the rows a decline." || return 0
  awk -F'\t' -v OFS='\t' -v n="$(date +%s)" -v s="$(( min * 60 ))" 'n - $3 >= s { $5 = 1 } { print }' "$f" >"$tmp" && mv -f "$tmp" "$f"
}

# Why ASK_ID waits, kept for the queue view: one "<ask_id>\t<epoch>\t<why>"
# line per ask in <asks dir>/.place.wait; WHY "" drops the ask's line.
spl_spawn_place_wait() {  # ASK_ID WHY
  local f tmp l
  spl_spawn_place_reason "$1" "$2"
  f="$(spool_asks_dir)/.place.wait"; tmp="$f.$$"
  # builtins but the mv: it runs once per held row (SPL-7555)
  { if [[ -r "$f" ]]; then while IFS= read -r l || [[ -n "$l" ]]; do [[ "$l" == "$1"$'\t'* ]] || printf '%s\n' "$l"; done <"$f"; fi
    [[ -z "$2" ]] || printf '%s\t%(%s)T\t%s\n' "$1" -1 "$2"; } >"$tmp"
  mv -f "$tmp" "$f" 2>/dev/null || rm -f "$tmp"
}

# The why of ASK_ID's .place.wait line, "" when it has none.
spl_spawn_place_wait_why() {  # ASK_ID
  awk -F'\t' -v a="$1" '$1 == a { sub(/^[^\t]*\t[^\t]*\t/, ""); print; exit }' "$(spool_asks_dir)/.place.wait" 2>/dev/null
}

# Prunes <asks dir>/.place.wait. queued IDS: keeps only the lines of IDS
# (ask_ids, one per line). held IDS [WHY_RX]: drops every line whose reason
# matches WHY_RX (default "agy is out of quota") and whose ask is not in IDS,
# keeps every other line. WHY_RX goes in through ENVIRON, not -v: -v runs
# escape processing, and gawk (the hosted CI runner's awk) turns the "\(" of
# "^refactor workday hold \(" into "(", an unmatched paren, a fatal regexp
# error, so no line was pruned there; mawk kept the "\(" (SPL-6907).
spl_spawn_place_wait_keep() {  # queued|held IDS [WHY_RX]
  [[ -z "${SPAWN_PLACE_WAIT_ADD:-}" ]] || return 0  # SPL-9542: a later start of a run sees only the kept rows
  local f tmp
  f="$(spool_asks_dir)/.place.wait"; tmp="$f.$$"
  [[ -s "$f" ]] || return 0
  if SPL_WAIT_KEEP_RX="${3:-agy is out of quota}" awk -F'\t' -v m="$1" -v ids="${2//$'\n'/ }" '
    BEGIN { rx = ENVIRON["SPL_WAIT_KEEP_RX"]; n = split(ids, a, " "); for (i = 1; i <= n; i++) if (a[i] != "") K[a[i]] = 1 }
    m == "queued" { if ($1 in K) print; next }
    !($3 ~ rx && !($1 in K))' "$f" >"$tmp"; then mv -f "$tmp" "$f" 2>/dev/null || rm -f "$tmp"; else rm -f "$tmp"; fi
}

# 9. The hold map to the hub (spec 153 3.22.8, ask_op holds): the
# .place.wait reasons by ask id, one line each, sent only when they differ
# from the map last sent (<asks dir>/.place.holds; none = {}). A refused
# send keeps the old map, so the next tick tries again; its WARN is written
# once per map (<asks dir>/.place.holds.fail).
spl_spawn_place_holds_send() {  # HOLDER
  local d map last
  d="$(spool_asks_dir)"
  map="$(jq -R -s -c -S '[split("\n")[] | split("\t") | select(length >= 3 and (.[0] | test("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$")))
    | {key: .[0], value: (.[2:] | join(" ") | gsub("[\r\n]"; " ") | .[0:240])} | select(.value != "")] | from_entries' "$d/.place.wait" 2>/dev/null)" || map='{}'
  [[ -n "$map" ]] || map='{}'
  last="$(cat "$d/.place.holds" 2>/dev/null)"
  [[ -n "$last" ]] || last='{}'
  [[ "$map" == "$last" ]] && return 0
  if spl_asks_hub holds --fleet "$LANE_FLEET" --by "$1" --holds "$map" >/dev/null 2>"$d/.place.holds.err"; then
    printf '%s\n' "$map" >"$d/.place.holds"; rm -f "$d/.place.holds.fail"
    do_log "INFO the hub has the placer's holds: $(jq 'length' <<<"$map") ask(s) held"
    return 0
  fi
  [[ "$(cat "$d/.place.holds.fail" 2>/dev/null)" == "$map" ]] && return 0
  printf '%s\n' "$map" >"$d/.place.holds.fail"
  do_log "WARN the hub did not take the placer's holds ($(head -c 200 "$d/.place.holds.err" 2>/dev/null | tr '\n' ' ')): the Queue tab's Waits on stays as it was; placing is not affected"
  return 0
}

# 9h. HOME PLACER, PRIO-01 (SPL-8310, R7 c-239 W1): a priority-1 row queued
# here whose brief is only here waits on its After: prerequisite, and the
# holder, with no brief, could not tell which row that is: it held the
# prerequisite behind the row that waits on it, a fleet-wide deadlock. So the
# home placer sends the hub its own "held: waiting on ..." reason of such a
# row (.place.wait, spl_spawn_place_after_hold), inside the hub's current
# map (the holds op replaces the whole map), only when the hub's reason for
# the row does not carry it yet. The holder keeps it (spl_spawn_place_away_hold)
# and the gate exempts the prerequisite (spl_spawn_q_p1_pre). The same for
# every row a priority-1 row waits on through After: links (the exempt ids,
# R7 c-267 W1): a prerequisite held here on its own After: line, its brief
# only here, sends its reason too, so the holder follows the chain past it.
# SPL-8402: the hub reason is also what the gate reads to let a priority-1
# row that cannot start hold no row (spl_spawn_q_p1_stuck), so a reason
# that ended here (the prerequisite landed) is taken off the hub: every row
# of this home placer (spl_spawn_place_home_rows) with no "held: waiting on"
# line here whose hub reason still carries one loses that reason, unless its
# brief's After: still holds it (spl_spawn_place_p1_still_held). Before, it
# stayed for good (the holder's away hold copies it back each tick).
# <asks dir>/.place.p1sent lists the rows held here or whose hub reason
# still carries it (a refused send is retried), so a box with neither asks
# the hub nothing, until the file is due (spl_spawn_place_p1sent_due).
spl_spawn_place_home_p1_send() {  # ME
  local f rows own map ex="" mine sent keep
  f="$(spool_asks_dir)/.place.wait"; sent="$(spool_asks_dir)/.place.p1sent"
  own="$(awk -F'\t' '$3 ~ /^held: waiting on / { print $1 "\t" $3 }' "$f" 2>/dev/null)"
  [[ -n "$own" || -s "$sent" ]] || spl_spawn_place_p1sent_due "$sent" || return 0
  rows="$(spl_spawn_q_rows)" || return 0
  spl_spawn_q_p1_r "$rows" 2>/dev/null || :; ex="$SPL_SPAWN_P1_EXEMPT"  # a stuck priority-1 row's prerequisites too (R7 c-839 W1)
  mine="$(spl_spawn_place_home_rows "$1" "$rows" | jq -c --arg box "$ASKS_BOX" '[.[] | select(.state == "queued" and (.writer_box // "") == $box) | .ask_id]')" || mine='[]'  # never another box's hold line (SPL-9989)
  own="$(jq -R -s -c '[split("\n")[] | split("\t") | select(length >= 2) | {key: .[0], value: (.[1:] | join(" ") | .[0:240])}] | from_entries' <<<"$own")"
  keep="$(spl_spawn_place_p1_still_held "$rows" "$own" "${mine:-[]}")"
  map="$(jq -c -S --argjson own "$own" --argjson mine "${mine:-[]}" --arg box "$ASKS_BOX" --arg ex "$ex" --arg keep "$keep" "$(spl_spawn_place_prio_jq)"' ($ex | split("\n")) as $x | ($keep | split("\n")) as $k
    | [.[] | .ask_id as $i | select((eprio == 1 or ($x | index($i)) != null) and .state == "queued" and (.writer_box // "") == $box and $own[$i] != null
      and ((.hold_reason // "") | contains($own[$i]) | not))] as $send
    | [.[] | .ask_id as $i | select(($mine | index($i)) != null and $own[$i] == null and ($k | index($i)) == null
      and ((.hold_reason // "") | contains("held: waiting on")))] as $drop
    | if ($send | length) + ($drop | length) == 0 then empty else
      ([.[] | select((.hold_reason // "") != "") | {key: .ask_id, value: .hold_reason}] | from_entries)
      + ([$send[] | {key: .ask_id, value: $own[.ask_id]}] | from_entries)
      | delpaths([$drop[] | [.ask_id]]) end' <<<"$rows" 2>/dev/null)"
  jq -r --argjson own "$own" --argjson mine "${mine:-[]}" '.[] | .ask_id as $i | select(.state == "queued" and ($own[$i] != null
      or (($mine | index($i)) != null and ((.hold_reason // "") | contains("held: waiting on"))))) | $i' <<<"$rows" >"$sent.$$" 2>/dev/null &&
    mv -f "$sent.$$" "$sent" || rm -f "$sent.$$"
  [[ -n "$map" ]] || return 0
  if spl_asks_hub holds --fleet "$LANE_FLEET" --by "$1" --holds "$map" >/dev/null 2>&1; then
    do_log "INFO PRIO-01 first (SPL-8310): the hub has this box's After: hold of its priority-1 row(s) and their prerequisites, so the holder exempts the rows they wait on"
  else
    do_log "WARN PRIO-01 first (SPL-8310): the hub did not take this box's After: hold of its priority-1 row(s) and their prerequisites: the holder holds the rows they wait on; retried next tick"
  fi
  return 0
}

# SPL-8402 (R7 c-428 W1): the ask ids, one per line, of this home placer's
# queued rows (MINE) with no "held: waiting on" line in .place.wait (OWN)
# whose hub reason carries one and whose brief's After: still holds them
# (spl_spawn_after_held, as spl_spawn_q_p1_stuck reads it). .place.wait holds
# one line per ask, and an earlier hold of the tick (a pause, an agy quota, a
# pin, ...) overwrites the After: line, so "no line this tick" is not "the
# prerequisite landed": such a row keeps its hub reason.
spl_spawn_place_p1_still_held() {  # ROWS OWN MINE
  local id pl
  declare -F spl_spawn_after_held >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-after.func.sh"
  while IFS=$'\t' read -r id pl; do
    spl_spawn_after_held "$pl" && printf '%s\n' "$id"
  done < <(jq -r --argjson own "$2" --argjson mine "$3" '.[] | .ask_id as $i | select(.state == "queued" and ($mine | index($i)) != null
    and $own[$i] == null and ((.hold_reason // "") | contains("held: waiting on"))) | "\(.ask_id)\t\(.placement // "")"' <<<"$1" 2>/dev/null)
  return 0
}

# SPL-8402 (R7 c-366 W1): an empty .place.p1sent alone kept a stale "held:
# waiting on" reason on the hub for good when the file did not list its row:
# no file at all (the first tick after a deploy, a lost file) or a row that
# came to this box's placer later (a writer_box change). So a missing file,
# or one not rewritten for SPAWN_PLACE_P1_RECHECK_MIN (15) minutes, makes
# the box read the hub once (each read rewrites the file).
spl_spawn_place_p1sent_due() {  # SENT
  [[ -e "$1" ]] || return 0
  [[ -n "$(find "$1" -mmin +"${SPAWN_PLACE_P1_RECHECK_MIN:-15}" 2>/dev/null)" ]]
}

# 4b. The brief needs the orchestrator: one blocker to the holder.
spl_spawn_place_hand() {  # HOLDER ROW WHY
  local id8
  id8="$(jq -r '.ask_id[0:8]' <<<"$2")"
  spl_spawn_place_reason "$(jq -r '.ask_id' <<<"$2")" "the orch holder places it by hand: $3"
  if spl_spawn_q_send "$1" "$1" blocker spawn-queue "$(jq -r --arg why "$3" --arg room "${SPAWN_PLACE_ROOM:-}" --arg lock "${SPAWN_PLACE_LOCK_MIN:-30}" '
    "**SPAWN QUEUE: place ask \(.ask_id[0:8]) now** - it is next and the box has room (\($room)). It needs you: \($why).\n\n"
    + "- from \(.from), topic \(.topic), in line \((.wait_s // 0) / 60 | floor) min: \(.summary)\n\n"
    + "Place it with the launcher (spawn-window.sh / spawn-remote.sh), then: `ASK_ID=\(.ask_id[0:8]) PLACED_AS=<ID>@<box> ./run -a do_spl_spawn_placed` (tells the sender). "
    + "Not placed within \($lock) min: it goes back to position 1."' <<<"$2")"; then
    do_log "OK ask $id8 handed to $1 to place ($3)"
    jq -r '.ask_id' <<<"$2" >>"$(spool_asks_dir)/.place.handed"
  else
    spl_spawn_q_op queue "$(jq -r '.ask_id' <<<"$2")" "$1" >/dev/null
    do_log "WARN ask $id8 could not be handed to $1: back in line"
  fi
}

# A queued row's issue key and brief, readable by every placer (SPL-8520)

Split out of SPL-8503 (its fixes 1 and 2; fix 3, the WARN per row whose
brief is missing on the placing box, is SPL-8503's own, spec 157 section
4.3). Epic SPL-2398.

## 1. Why

Measured on deb at origin/master c5e3c97a0, n=47
(`do_spl_spawn_queue SPAWN_QUEUE_FORMAT=json`):

- all 47 queued rows had `writer_box=sat`, and none of their 47 briefs was in
  deb's `/var/spool-hub/dispatch/briefs`. The placer moves between boxes
  about every 30 min, so every placer not on sat held those rows
  (`spl_spawn_place_away_hold`) and the PRIO-01 exemption could not read them;
- `issue_key` was empty on all 47: `spool ask --issue` existed for `enqueue`
  (od jobs) only, not for `queue`;
- the hub served a blob only to an end or a delivery target of a message that
  carries it (`do_spl_file_door_probe`: a stranger box gets 404), and an ask
  carries no blob.

## 2. What changed

| layer | change |
|---|---|
| rdb 0406 | `fleet_asks.brief_sha`: `""` or a sha256 file id (the 0183 `issue_key` column already existed) |
| hub, `ask_op queue` | takes `issue_key` and `brief_sha`; `""` keeps the stored value; refused on any other op; the list answer returns both |
| hub, `GET /v1/files/{id}` | a box of the tenant may read a blob that a fleet ask names as its brief (`askBriefHeld`), whichever box queued it; box-wui still may not |
| hub, retention | keeps a blob while an ask names it (`fileKept`); a closed ask is pruned 7 days after it closed |
| CLI | `spool ask queue --issue SPL-n --brief <file>`: blobs the file, uploads it (`POST /v1/files`) and names its sha256; `--brief-sha <sha>` names a blob already on the hub |
| orc, enqueue | `do_spl_spawn_enqueue` passes the SPAWN_PLACE brief's `Issue:` key and the brief file (`spl_spawn_q_enqueue_op`); a hub or desk binary that refuses them queues the row without them, with one WARN line |
| orc, placer | at the start of each tick, `spl_spawn_brief_fetch` (`csi-spl-orc/src/bash/run/spl-spawn-brief-fetch.func.sh`) writes each queued or acked row's missing brief into this box's briefs dir (mode 0660) through `spool hub-get-file`, only when its bytes hash to the row's `brief_sha`; a blob that does not come or does not match is one WARN line and the row is held as before. `SPAWN_BRIEF_FETCH=0` turns it off |

The placer never overwrites a brief that is already in the briefs dir (the
cron of section 2.2 does). The fetch runs before SPL-8503's missing-brief WARN, so that WARN names only the rows
whose brief still did not come.

### 2.1 A box kept out of a workspace fetches none of its briefs (SPL-9386)

A box whose limits list `never_workspaces` (spec 164 section 5.5) takes no
lane of those workspaces, but the fetch copied their briefs to it, and a copy
deleted there came back while the row was queued.

- **When**: before any byte of the blob is read (`spl_spawn_brief_skip`). The
  workspace is that of the row's discussion, else its topic, on the hub
  (`spl_topic_workspaces`), never read from the brief. Unknown counts as
  refused, and so do box limits that do not read.
- **A discussion no desk of the box sees** (SPL-10081): the hub names its
  workspaces itself, slugs only (spec 164 section 5.5 item 6). Before, such a
  row was refused as unknown even when it was in a workspace the box may run:
  7 rows on 2026-12-30, one for 5 h. In the two discussions traced to the end
  an agent of the box sits in the channel, but the opening post is gone, and
  the hub's tail door (SPL-7917) reads the channel from that post only. The
  launcher's HOLD line names the discussion and who was asked.
- **Cost**: a box with no list makes no hub call. On a box with one the
  workspace is read once per row and kept in `<asks dir>/.place.brief-skip`;
  an unknown one is read again after `SPAWN_BRIEF_WS_RETRY_MIN` (10). A tick
  makes at most `SPAWN_BRIEF_WS_MAX` (5) reads and begins none after
  `SPAWN_BRIEF_WS_BUDGET` (20) seconds; the rows not read yet wait.
- **What is seen**: one INFO line per row with its ask id and the reason, no
  slug; the queue view's WAIT line `its brief is kept off <box>: ...` (hold
  class `workspace box rule`), and no BRIEF-MISSING.
- **The row**: it holds on this box only (`spl_spawn_place_away_hold`) and
  blocks no row behind it: at priority 2 to 4 and with no pin it is left out of
  this box's priority barrier too (`spl_spawn_brief_kept_off`, SPL-10077; on
  2026-12-30 one priority 3 row held 35 lower ones for 4 hours). A priority 1
  row, or one whose workspace is only not read yet, still holds. The box that queued it places it (its home
  placer), or the next orch holder that may have the brief. A row this box
  queued itself, its brief gone, waits for such a holder and is not handed
  off to be declined. PRIO-01 still reads its After: hold and its issue key.
- **The other readers of the blob** (`spl_spawn_q_issue_reuse`,
  `spl_spawn_q_issue_drop`, the issue back-fill) ask the same question first
  (`spl_spawn_brief_refused`). A row declined on a box that refuses its brief
  keeps its enqueue-filed issue open, with one WARN line.
- It deletes nothing: a brief already on the box stays.

### 2.2 Every box, every minute, by itself (SPL-9986)

The hub had every brief: of the 915 rows queued in the 48 h before 2026-12-29
10:10Z none lacked its `brief_sha` (`spool ask list --role orch --all`). But the
placer fetches a missing brief only, so a box kept an older copy, and briefs
were still copied by hand: 640 "BRIEF COPY" messages to one orchestrator in the
same 48 h, 386 with the very sha of the row, 242 with another one (a brief
edited around its enqueue). The cron `brief-fetch` (`do_spl_spawn_brief_fetch`, every minute,
every box) makes the row's `brief_sha` the truth, for queued rows:

| on this box | what it does |
|---|---|
| no brief | fetches it (section 2, with the refusals of 2.1) |
| not the row's `brief_sha` | replaces it by the hub's, the old text kept as `<slug>.md.old`. The key lines a placer adds at the end (`Issue:`, `Issue-Filed:`, `Ask-Topic:`) are no difference |
| the same, on the box that queued or last wrote the row | keeps it and says so: queue the same ask again to send it |
| a row that is being placed (acked) | nothing: the launch writes into the brief. The swap waits for the placer's lock for the same reason |
| two rows with one slug | the newest row's brief |

**A line to the dispatch holder**, once per row, all of a run in one note: the
row has no brief on the hub (said by the box that last wrote the row), the blob
did not come or has a wrong checksum, the writer's file differs, or the row is
pinned to a box that may not hold its brief. A line goes out when two runs in a
row see it; one that could not be sent is tried again. What was told is in
`<asks dir>/.brief-fetch.told`.

**A brief edited after its enqueue** (the 242): the hub's copy wins on every
box but the writer's, because the row names that checksum and every box can
check it; a file alone does not say which edit is the newer one. The edit is
lost nowhere: the writer's file stays and is named to the holder, a replaced
copy is kept as `.old`. Queue the same ask again and the edit is the hub's copy,
on every box a minute later (case 19).

**On and off**: cnf `env.box.brief_fetch.boxes`, a list of box ids or `all`;
`[]`, as shipped, is off. `./run -a do_spl_spawn_brief_fetch` lists what it
would do on a box where it is off too. Over its CPU band a box
sheds the job (cnf `env.box.cpu_guard.shed_jobs`): it is cordoned then and
takes no job, and the run comes back with the undo, or after `max_shed_min`.
**Before it is on**, a brief that was
changed after its enqueue and copied by hand must be queued again: the hub
still has the old text, and the cron would bring that back.

## 3. Tests

- `csi-spl-api/src/go/spool-hub-api/internal/hub/fleet_ask_brief_test.go`:
  box-b queues with `--issue` and `--brief`; box-c, never an end of a message
  carrying the blob, reads it past the upload grace; a blob no ask names stays
  `not_found` for box-c (the RED control); retention keeps the named brief and
  deletes the unnamed orphan; the refusals. Runs on Postgres in `hub-pg`.
- `csi-spl-orc/src/bash/tests/spl-spawn-brief-fetch.tst.sh`: a row queued on
  box-b is placed by the holder on box-a once its brief came from the hub
  (RED CONTROL: `SPAWN_BRIEF_FETCH=0` holds it); a mismatched blob is refused;
  a local brief is kept; an old hub queues the row without the two fields.
  Cases 7 to 13 are section 2.1, with a count of the workspace reads. Cases 14
  to 19 are section 2.2 (RED CONTROL: on a tree without it the old file stays).
  Case 20 is an alert's row as `do_spl_alert_issue_tick` queues it, case 21 the
  barrier of section 2.1 (both SPL-10077).

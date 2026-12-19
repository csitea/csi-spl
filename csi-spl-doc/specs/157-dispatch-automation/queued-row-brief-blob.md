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
| rdb 0403 | `fleet_asks.brief_sha`: `""` or a sha256 file id (the 0183 `issue_key` column already existed) |
| hub, `ask_op queue` | takes `issue_key` and `brief_sha`; `""` keeps the stored value; refused on any other op; the list answer returns both |
| hub, `GET /v1/files/{id}` | a box of the tenant may read a blob that a fleet ask names as its brief (`askBriefHeld`), whichever box queued it; box-wui still may not |
| hub, retention | keeps a blob while an ask names it (`fileKept`); a closed ask is pruned 7 days after it closed |
| CLI | `spool ask queue --issue SPL-n --brief <file>`: blobs the file, uploads it (`POST /v1/files`) and names its sha256; `--brief-sha <sha>` names a blob already on the hub |
| orc, enqueue | `do_spl_spawn_enqueue` passes the SPAWN_PLACE brief's `Issue:` key and the brief file (`spl_spawn_q_enqueue_op`); a hub or desk binary that refuses them queues the row without them, with one WARN line |
| orc, placer | at the start of each tick, `spl_spawn_brief_fetch` (`csi-spl-orc/src/bash/run/spl-spawn-brief-fetch.func.sh`) writes each queued or acked row's missing brief into this box's briefs dir (mode 0660) through `spool hub-get-file`, only when its bytes hash to the row's `brief_sha`; a blob that does not come or does not match is one WARN line and the row is held as before. `SPAWN_BRIEF_FETCH=0` turns it off |

A brief that is already in the briefs dir is never overwritten. The fetch
runs before SPL-8503's missing-brief WARN, so that WARN names only the rows
whose brief still did not come.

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

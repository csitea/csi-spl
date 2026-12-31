# Issues every lane has left (SPL-6913)

Owner HUM-10, t1 642d6cc6, 2026-11-30 23:28Z (msgs 3168096d, 8c4808fe):

> why those lanes are reported as ended , but the issues in there are marked as wip ...
> I would expect that also the issues will be done

## 1. What was measured

prd hub tables `fleet_lanes` and `issues`, read-only, 2026-11-30 ~23:50Z, n=1:

```sql
select l.issue_key, i.status, count(*) lanes, max(l.updated_at) last
from issues i join fleet_lanes l on l.tenant_id = i.tenant_id and l.issue_key = 'SPL-' || i.number
where i.tenant_id = 't1' and i.status in ('wip', 'onhold') and i.deleted_at is null
group by l.issue_key, i.status
having bool_and(l.state = 'done')
```

16 issues, every lane row `done`. 4 of them a queued spawn ask still
carries (`Issue:` line or summary): SPL-6239, SPL-6524, SPL-6776 and
SPL-6406 (its queued DNS ask). That leaves 12 with no lane to carry them; one
of them, SPL-5070, is an epic (it closes with its last open child), and
SPL-6891 is onhold by the owner's pause.

## 2. Why the issue stayed wip

- `csi-spl-orc/src/bash/features/spawn-agents/scripts/agent-id-retire.sh`
  step 6 (`lane-map.sh done --agent <id>`) sets the hub lane row `done` on
  every window close and never looks at the lane's issue. A window closed
  any other way than a gated `/exit-clean` (a reap, a hand close, a seat
  rotation) ends the lane and leaves its issue as it was. Of the last lanes
  of the 12, 9 read in `.retired/<id>.<utc>/lifetime/` left no `issue-end`
  record (g-666, c-927, c-086, c-995, c-315, c-508, a-598, a-676, c-912);
  c-051 ended SPL-6891 onhold (the owner's pause); c-980 and c-217 were not
  read (their ids were reused since).
- The exit gate (`lib/lane-issue.inc.sh` `li_gate`) lets a review or shared
  seat out with "left as it is" (lines 613 and 631): correct while the owning
  lane is live, but when that seat is the LAST lane nobody is left to move
  the issue (SPL-5006: the R7 seat g-666 was its last lane).
- The gate also passes on a closing commit that landed BEFORE a later
  placement reopened the issue (line 655), and the closer's ledger never
  closes an issue again with the same sha (SPL-5026: done by the closer at
  16:05Z, set wip again by a placement at 17:01Z, its last lane exited on the
  old commit).

## 3. The sweep

`cd csi-spl-orc && ENV=prd TENANT_ID=t1 DESK_AGENT=<desk> DESK_BOX=<box> ./run -a do_spl_issue_lane_orphans`
(`src/bash/run/spl-issue-lane-orphans.func.sh`, selector
`src/bash/scripts/issue-lane-orphans.py`). For each wip or onhold level-2
issue that a lane row names (`issue_key` or `origin_issue`, the lane map's
every row, done ones too):

| guard, in order | verdict |
|---|---|
| a lane on it is not `done` (live, gone) | keep |
| its last lane ended less than `ISSUE_ORPHAN_GRACE_MIN` (30) min ago | keep |
| a queued spawn ask names the key in its summary or its brief | keep |
| a queued ask works on one of its lanes' topics and its brief is not on this box | keep |
| a human (`HUM-`) changed it after its last lane ended | keep |
| a commit on `origin/master` closes the key (the one landing rule, `issue-close-landed.py --keys`) and the closer's ledger has not acted on it | **done** |
| a closing commit, but the closer's ledger (`closed.tsv`) is not readable | keep |
| the only closing commits are in the ledger: they closed it once and it was reopened since (a reopen is never undone) | **end** (wip) |
| no closing commit, status wip | **end**: `ISSUE_ORPHAN_END_STATUS`, default `onhold` |
| already onhold, nothing newer closes it | keep |

Each move sets the status first, then a comment says why (a move the hub
refuses posts no comment, so it is never repeated every tick). The ledger is
`ISSUE_ORPHAN_LEDGER`, else the closer cron's state dir for the env and
tenant. A lane map whose hub did not answer holds this box's rows only, so
another machine's live lane would be missed: the run stops unless the map's
`hub` is `ok` (or `off`, one machine with no hub). `DRY_RUN=1` (the default)
prints the plan (0600, `$SPL_STATE_DIR/issue-lane-orphans/`). An epic is
never read: it closes with its last open child. An unread lane map or spawn
queue stops the run before any change.

### 3.1 Turning it on

The standing run is OFF by default. It rides the closer's 5-minute cron
(`src/bash/scripts/issue-close-landed-cron.sh`, row `issue-close-landed`),
after the closer, as the closer's desk, only on the box of the dispatch lease
holder. The holder is read from `<spool root>/dispatch/lease`, `<id>@<box>
<epoch>`: the epoch is the time of the last renewal, not an expiry, and a lease
not renewed for `LEASE_STALE` (180) seconds names no holder. The cron asks
`spool_notify_holder_var` (`spawn-agents/lib/spool-notify.inc.sh`) for it, so
the rule has no copy of its own there; a reader that cannot be loaded is a red
tick. Until SPL-9376 the cron read the epoch as an expiry, found no holder on
any box and never swept. To turn it on, on that box:

```bash
echo ISSUE_LANE_ORPHANS=1 | sudo tee -a /var/spool-hub/box.env
```

Remove the line to turn it off. Test:
`csi-spl-orc/src/bash/tests/spl-issue-lane-orphans.tst.sh`, with red
controls: the live-lane guard removed ends the issue of a live lane; the hub
check removed ends an issue whose live lane is on an unread machine; an
empty ledger sets the reopened issue done.

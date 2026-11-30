# Perf round 23 (p23): editor's measurements

Seat: c-005 (claude), planner and editor of [perf-round-23-plan.md](../perf-round-23-plan.md).
Every number below was read on 2026-11-30 between 11:52Z and 12:03Z, on one box
of the fleet. Raw outputs stay in the measuring user's scratch dir (`<scratch>`
below); this file quotes them. Nothing was posted, nothing was written to dev
or prd, and no action that places, sends or writes was traced.

<a id="p23e-1"></a>

## 1. The one tree and the box

- `origin/master` at the first reading: `68e730c93` (11:52Z). At 12:00Z it was
  `8a0bb2a4c`; the files the rows read did not change between them:
  `git diff --stat 68e730c93 8a0bb2a4c -- csi-spl-orc/src/bash/run/spl-spawn-share.func.sh
  csi-spl-orc/src/bash/run/spl-spawn-place.func.sh
  csi-spl-orc/src/bash/run/spl-spawn-enqueue.func.sh` -> empty.
- Every action ran from this lane's worktree (`csi-spl-orc`, the tree above)
  against the live spool root and the prd hub, read-only, as the box's git
  user (`sudo -u <git user> env SPOOL_ROOT=<spool root> ./run -a ...`).
- Box load during the readings (`uptime`): 25.25 at 11:53Z, 34.99 at 11:55Z,
  26.15 at 11:58Z, 19.33 at 11:59Z. Times move with it; each table says n.

<a id="p23e-2"></a>

## 2. Box-side action run times (the input p22 did not read)

`TIMEFORMAT='%R s real %U user %S sys'; time <command>`, n=1 each:

| action | real | user | sys | when |
|---|---|---|---|---|
| `./run -a do_spl_lane_map` | 2.9 s | 1.1 s | 1.0 s | 11:53:05Z |
| `./run -a do_spl_spawn_queue` | **59.8 s** | 26.5 s | **27.2 s** | 11:53:08Z |
| same, `SPAWN_QUEUE_ARCHIVED=0 SPAWN_QUEUE_SHARE=0` | 13.5 s | 8.1 s | 4.2 s | 11:54:29Z |
| same, `SPAWN_QUEUE_ARCHIVED=0` (the share line on) | 43.6 s | 21.8 s | 15.8 s | 11:54:42Z |
| same, `SPAWN_QUEUE_SHARE=0` (the archive read on) | 28.3 s | 12.0 s | 8.5 s | 11:55:26Z |
| `SPAWN_SHARE_FORMAT=line ./run -a do_spl_spawn_share`, under `bash -x` | 36.9 s | 18.0 s | 20.4 s | 11:56:11Z |

The queue view is the command every planner brief tells its seat to run for R3,
and the holder reads it at each placement. Its parts, by difference (n=1, load
moving): the share line about 30 s, the archive read about 15 s, the rest about
13.5 s. System time near half of the total is the lesson's sign (checklist 2 of
[lesson-speed-up-measure-first.md](../lesson-speed-up-measure-first.md)):
starting processes, not the logic.

<a id="p23e-3"></a>

## 3. One share read, traced

`PS4='+${EPOCHREALTIME} ${FUNCNAME[0]:-main} ' bash -x ./run -a do_spl_spawn_share`
(the 36.9 s run of section 2), 23,000 trace lines. A scratch script
(`prof.py`, not committed) gives each trace line's time to the line before it
and sums per function. The lane map runs in a child `bash` without `-x`, so
its inside is one line (`spl_spawn_share_lanes`).

| function (its own lines) | time | trace lines |
|---|---|---|
| `spl_spawn_share_seats` | 12.41 s | 7,095 |
| `spl_spawn_share_lanes` (the lane map JSON, child process) | 8.92 s | 10 |
| `spl_spawn_share_jq` (ONE `jq`) | 5.42 s | 7 |
| `spl_spawn_place_brief` (called by the seats loop) | 3.77 s | 3,808 |
| `do_spl_spawn_share` (the line format) | 1.80 s | 9 |
| `spl_spawn_place_slug` (called by `spl_spawn_place_brief`) | 1.32 s | 1,003 |

<a id="p23e-3-1"></a>

### 3.1 The seats loop: about 2,500 process starts per read

`spl_spawn_share_seats` (`csi-spl-orc/src/bash/run/spl-spawn-share.func.sh:224-239`)
walks every closed review-seat ask of the hub's week (done, flag bypass, flag
message the review-seat GO, `placed:`). Per ask it runs `$(spl_spawn_place_brief
...)` (a subshell, which runs `$(spl_spawn_place_slug ...)` and `tail -1`), then
`grep | sed | tr` on the brief, then one `jq` to add the key to the map.
Counted in the trace:

| what | count |
|---|---|
| `spl_spawn_q_review_seat_go` calls (asks walked) | 419 |
| `spl_spawn_place_brief` calls | 417 |
| `jq` starts | 426 |
| `grep` | 428 |
| `sed` | 424 |
| `tr` | 420 |
| `tail` | 424 |

So about 6 process starts per seat plus two subshells, and the count grows with
the review seats closed in the hub's week (each R7 and panel seat adds one).
It is the shape the lesson fixed in the ask book, and the shape perf round 16
row 02 fixed in `spl_spawn_share_briefs`, the function just above it in the
same file.

<a id="p23e-3-2"></a>

### 3.2 The one-pass shape, prototyped in scratch (A/B)

The hub's asks list, read once with the desk's own `spool ask list --fleet
main --role orch --all` (11:58Z; 1,610 asks, 453 done bypass rows,
1,244,233 B), saved to `<scratch>/in/asks.json`. A scratch script
(`seats-ab.sh`, not committed) sources the three real files from this worktree
(`spl-spawn-enqueue.func.sh`, `spl-spawn-place.func.sh`,
`spl-spawn-share.func.sh`) and runs, on the same input, the real
`spl_spawn_share_seats` and a one-pass prototype:

- the same `jq -r` list of seat asks;
- per seat, bash builtins only: `spl_spawn_q_review_seat_go` (already
  builtins), the hand-pin slug cut with `BASH_REMATCH` (as
  `spl_spawn_place_slug` does), the four candidate paths of
  `spl_spawn_place_brief` tested with `[[ -s ]]`; the `/` and `..` refusal kept;
- ONE `grep -m1 -oiHE '^Class: ...'` over every brief file found;
- ONE `jq` that joins the ids, the files and the grep lines into the map
  (no brief -> `null`, as today).

| run (11:59:23Z on) | real `spl_spawn_share_seats` | one-pass prototype |
|---|---|---|
| 1 | 8.649 s (5.7 user, 5.3 sys) | 0.387 s (0.2 user, 0.1 sys) |
| 2 | 10.671 s | 0.275 s |
| 3 | 8.480 s | 0.292 s |

n=3 each, interleaved. Output: `jq -S` of both maps -> `cmp` IDENTICAL; 411
keys, 409 with a class. The trace's 12.41 + 3.77 + 1.32 = 17.5 s (section 3) is
the same loop under `bash -x`, which adds the cost of printing each line; the
untraced 8.5 to 10.7 s is the number the row is held to.

<a id="p23e-3-3"></a>

### 3.3 The bypass list: one ask-list scan per log line

`spl_spawn_share_jq` (`spl-spawn-share.func.sh:141-176`) builds `bypasses`
from the hub's bypass asks plus every line of the local bypass log
(`<spool root>/asks/bypass.tsv`, 2,939 lines at 11:58Z). For each log line,
`:172` scans the whole asks list: `([$asks.asks[] | select(.ask_id == $a)] |
.[0])`, so 2,939 x 1,610 comparisons per read, and the log only grows (its own
comment: "it outlives the hub's week of closed rows").

A/B on the same two inputs (`asks.json` above; `log.json` made from
`bypass.tsv` with `spl_spawn_share_bypass_log`'s own `jq`), only the
`bypasses` expression, `jq-1.7`, the shell's `time`:

| run | today's expression (a scan per line) | an index built once (`reduce ... .[$r.ask_id] = $r`, first row kept, as `.[0]` keeps it) |
|---|---|---|
| 1 | 3.614 s | 0.108 s |
| 2 | 3.319 s | 0.076 s |
| 3 | 3.065 s | 0.102 s |

n=3 each, 11:58Z, load 26 to 29. Output: `cmp` IDENTICAL, 2,888 entries (the
count the share line prints as "2888 bypass(es)").

<a id="p23e-4"></a>

## 4. Who pays for one share read

`grep -rn 'spl_spawn_share\b' csi-spl-orc/src/bash --include=*.sh`, outside the
tests: the queue view (`spl-spawn-queue.func.sh:69`), `do_spl_spawn_share`, the
placer (`spl-spawn-place.func.sh:397` the hourly supply check, `:502` the band
pick when the supply check did not read it this tick, `:536` the 10-minute
sample), the fill (`spl-spawn-fill.func.sh:88`) and the reflection gather
(`spl-reflection-gather.func.sh:452`).

The placer runs from the box's cron every minute under `flock -n`. Its ticks,
sampled with `ps -eo pid=,etimes=,args=` every 5 s from 11:57:20Z to 12:02:15Z
(read only; the lock was never taken), n=2 ticks:

| tick | first seen | longest elapsed seen |
|---|---|---|
| A | 11:57:20Z at 78 s | 124 s (last seen 11:58:05Z) |
| B | 11:59:01Z at 0 s | 194 s at 12:02:15Z, still running when the sampling ended |

So a tick takes 2 to 3 minutes or more, and the cron starts in between find the
lock held and do nothing. The placer was not traced (it places and sends: not
read-only), so its split per step is not measured here; a tick that reads the
share carries the two costs of section 3 once per read.

<a id="p23e-5"></a>

## 5. The other inputs, read

- **The queue view's archive read.** `SPAWN_QUEUE_SHARE=0 bash -x ./run -a
  do_spl_spawn_queue` (11:57:25Z, 26.9 s): `spl_spawn_q_archived` asks the hub
  once per queued topic (`spl_spawn_topic_archived` -> `spool lane --archived
  --topic <uuid>`): 42 reads, 8.2 s. One read per topic is the hub's API
  today; a batch read needs a hub change (`csi-spl-api`), not a one-push row.
  Next round's input.
- **The lane map JSON inside the share** (`spl_spawn_share_lanes`, `LANE_ALL=1
  LANE_FORMAT=json`): 8.9 s in the trace, against 2.9 s for the table view in
  section 2 (n=1 each, different moments). Not traced inside; next round's
  input.
- **The queue view's After lines** (`spl_spawn_q_afters`,
  `spl_spawn_after_row_landed`, `li_landed`): about 7 s in the same trace,
  mostly `git` and file reads. Not split further.
- **The WUI initial JS budget**: not re-read. p22 read 153.2 of 155.0 on CI's
  bundle of `871194f1a`; its retro (input 3) found that the only large byte
  lever costs a deep link 736 ms. No new lever here.
- **Hub reads before the rail**: p22 counted 5 on a phone cold load, none a
  duplicate (p22 editor 4, n=5). Not re-read.
- **Spec 027 `tasks.md`**: its open items are owner decisions D1 to D6 (T050,
  T070, T080, T090, T100, T110); none is a lane's row.

<a id="p23e-6"></a>

## 6. Rulebook 4.4 and the slug

- 4.4 count, 11:52:41Z on `68e730c93`: `perf 24 refactor 115 perf-share 17.3%
  under-20` (the command of rulebook 4.4).
- Window, read once at 11:52:41Z: `W=$(git log origin/master -1 --format=%cI
  -E --grep='^docs\(p22-plan')` -> `2026-11-30T03:47:20+01:00` (`385222bc8`),
  the brief's queue-time reading.
- Slug: `git log origin/master --oneline -E --grep='\(p23-' | wc -l` -> 0, and
  with `--since="$W"` -> 0; `git ls-remote origin 'refs/heads/*p23*'
  'refs/heads/*perf-round-23*' 'refs/heads/review/p23-*' 'refs/heads/wip/*p23*'
  'refs/heads/*-p23-*'` -> nothing; `ls csi-spl-doc/doc/md | grep -i
  perf-round-23` -> nothing before this seat.

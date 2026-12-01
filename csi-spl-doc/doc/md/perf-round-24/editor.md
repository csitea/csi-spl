# Perf round 24 (p24): editor's measurements

Seat: c-441 (claude), planner and editor of [perf-round-24-plan.md](../perf-round-24-plan.md).
Every number below was read on 2026-12-01 between 20:41Z and 21:27Z, on
`origin/master` `9bda732bc` (fetched 20:41Z), from this lane's worktree, as the
box's git user, against the live spool root and the prd hub. Raw outputs stay
in the measuring user's scratch dir (`<scratch>` below); this file quotes them.
Nothing was posted, nothing was written to dev or prd, and no action that
places, sends or writes was traced or run. The one local write is the share's
own 24 h sample (`<asks dir>/share.24h.tsv`, at most one per 10 minutes), which
every `do_spl_spawn_share` run makes, as p23's section 4 noted.

Box load (`uptime`) moved between 34 and 67 during the readings; each table
says when it ran and n. Times are wall clock (`TIMEFORMAT='%R real %U user %S sys'; time ...`).

<a id="p24e-1"></a>

## 1. Window, slug and the 4.4 count (20:41:56Z)

- `W=$(git log origin/master -1 --format=%cI -E --grep='^docs\(p23-plan')` ->
  `2026-12-01T07:57:29+02:00` (`8cdf651c8`, "perf round 23 closed"), the same
  as the brief's queue-time reading.
- `git log origin/master --since="$W" --oneline -E --grep='\(p24-' | wc -l` -> `0`;
  with no `--since` -> `0`.
- `git ls-remote origin 'refs/heads/*p24*' 'refs/heads/*perf-round-24*' 'refs/heads/review/p24-*' 'refs/heads/wip/*p24*' 'refs/heads/*-p24-*'`
  -> nothing.
- `ls csi-spl-doc/doc/md/ | grep -c perf-round-24` -> `0` before this lane's files.
- The rulebook 4.4 command on `9bda732bc` -> `perf 21 refactor 113 perf-share 15.7% under-20`
  (the brief's reading on `e395b77b2` was 24 / 117 / 17.0%: rows older than
  14 days left the window).

<a id="p24e-2"></a>

## 2. The share read on master, after p23 (retro input 3)

`SPAWN_SHARE_FORMAT=line ./run -a do_spl_spawn_share`, untraced, n=3:

| run | when | load | real | user | sys |
|---|---|---|---|---|---|
| 1 | 20:42:11Z | 35.0 | 10.10 s | 2.47 s | 1.71 s |
| 2 | 20:42:22Z | 36.2 | 8.22 s | 2.70 s | 1.76 s |
| 3 | 20:42:30Z | 37.0 | 10.10 s | 2.69 s | 1.66 s |

p23 read 21.4 to 34.1 s before its rows and 6.4 to 9.7 s after (its retro,
section 1); this is the after range. CPU is now under half of the wall time:
the read waits rather than starts processes.

One run under `PS4='+${EPOCHREALTIME} ${FUNCNAME[0]:-main} ' bash -x` (20:42:45Z,
13.9 s, 22,988 trace lines; a scratch script sums each line's time to the next
per function and lists the longest single lines):

| where | time |
|---|---|
| `spl_spawn_share_lanes`: the lane map as JSON, one child `./run` | 5.22 s (one line) |
| `spl_spawn_share`: the hub's asks list (`spool ask list --all`), one call | 2.38 s (one line) |
| `spl_spawn_share_seats` + `spl_spawn_share_slug_brief` (p23-01's pass) | 1.03 s over 9,840 lines |
| `spl_spawn_share_jq` (p23-02's index) | 0.19 s |

The two p23 loops are gone from the top. What is left is two single calls.
(Section 3.2 says why a `-x` trace can undercount hub reads; these two calls
do not capture stderr into their answer, so this trace holds them.)

<a id="p24e-2-1"></a>

### 2.1 The lane map inside it

`LANE_ALL=1 LANE_FORMAT=json ./run -a do_spl_lane_map` against the table view,
interleaved, n=3 (20:43:09Z on): JSON 7.20 / 4.54 / 4.37 s, table 4.49 / 3.89 /
4.00 s. Traced once (16,744 lines): the longest single lines are the hub's lane
list (0.99 s), `spool_vendor_clis` (0.81 s) and a few `jq` merges of the whole
map (0.2 to 0.4 s each); `spl_lane_local_rows` is 4,910 trace lines and 0.45 s.
No step is over 1 s and none repeats per lane at a cost: no row (plan section 6).

<a id="p24e-3"></a>

## 3. The queue view (retro input 2), and a second per-topic read

<a id="p24e-3-1"></a>

### 3.1 Run times

`./run -a do_spl_spawn_queue`, untraced:

| run | when | load | full | `SPAWN_QUEUE_ARCHIVED=0` | `SPAWN_QUEUE_SHARE=0` | both 0 |
|---|---|---|---|---|---|---|
| 1 | 20:43:58Z | 53.4 | 62.6 s | 43.3 s | 62.6 s | 32.4 s |
| 2 | 20:47:19Z | 53.7 | 64.9 s | 36.9 s | 56.0 s | 32.8 s |

p23 read 59.8 s (its editor 2) on 2026-11-30. The view is no faster although
the share read inside it lost 12 to 25 s to p23's rows (section 2).

<a id="p24e-3-2"></a>

### 3.2 A `bash -x` trace hides the hub reads of these two passes

The same run traced is much faster than untraced, with the same output (112
lines each, `wc -l`):

| run (archive read off, share off) | real, n=3 interleaved, 21:00Z on |
|---|---|
| `./run -a do_spl_spawn_queue` | 19.96 / 30.81 / 21.11 s |
| `bash -x ./run -a do_spl_spawn_queue` | 5.61 / 3.67 / 4.14 s |

Why, read in the traces: both per-topic reads capture stderr into the answer
(`out="$(spl_lane_hub ... 2>&1)"`, `spl-spawn-place.func.sh:1069` and
`:1116`). Under `-x` the trace lines land in `out`, `jq` cannot parse it, and
the read reports "no readable answer" (rc 2). The pause pass then stops after
its first topic, by design ("a hub that does not answer costs one timeout per
pass", the comment at `:1131-1141`), and the archive pass marks nothing: the traced run logs
`WARN the pause state of topic ec5e6237-... could not be read: listed as
before, no other topic read this pass` and `WARN the archive state of 66
queued ask(s) could not be read, so none of them is marked`.
`strace -f -e trace=execve` counted it: the plain run starts 43
`spool lane --paused --topic` processes, the `-x` run none.

So a traced profile of these actions undercounts their hub reads. p23's
editor read the archive pass under `-x` (its section 5: 42 reads, 8.2 s), and
the pause pass (SPL-6859, `6dbe6c521`, landed 2026-11-30 13:30Z, after p23's
readings at 11:5xZ) has not been in a trace that counts it. Every number from
here on is untraced unless it says so. This is a tooling note for the holder,
not a row (plan section 6).

<a id="p24e-3-3"></a>

### 3.3 The count, untraced

`strace -f -tt -e trace=execve -o <scratch>/st-full.txt ./run -a do_spl_spawn_queue`
with `SPAWN_QUEUE_SHARE=0` (21:09:57Z; strace makes the run slow, so only the
counts are used): 1,553 process starts, 90 of them `spool` calls:

| `spool` call | count | who |
|---|---|---|
| `lane --fleet main --paused --topic <id>` | 44 | `spl_spawn_q_paused` -> `spl_spawn_paused_why` -> `spl_spawn_topic_paused` (`spl-spawn-queue.func.sh:98-113`, `spl-spawn-place.func.sh:1111-1167`) |
| `lane --fleet main --archived --topic <id>` | 45 | `spl_spawn_q_archived` -> `spl_spawn_topic_archived` (`spl-spawn-queue.func.sh:119-139`, `spl-spawn-place.func.sh:1064-1081`) |
| `ask list` | 1 | the queue rows |

Each `spool` call is `timeout` + `env` + the binary: a fresh process and a
fresh hub connection. 44 topic ids are read twice, once by each pass. The
per-call time, read from the `-x` run's archive pass (the calls ran there,
only their parse failed): 42 calls, median 0.394 s, min 0.288 s, max 0.642 s,
sum 17.24 s; the pass spans 19.03 s.

<a id="p24e-3-4"></a>

### 3.4 What the per-topic reads cost: A/B with the reads answered at once

Both reads already have a test hook that replaces the hub call with a command
(`SPAWN_PLACE_ARCHIVED_CMD`, `SPAWN_PLACE_PAUSED_CMD`, `spl-spawn-place.func.sh:1066`
and `:1113`). A scratch stub that prints `{"fleet":"main","lanes":[]}` (every
topic live) keeps everything else of the view as it is. `SPAWN_QUEUE_SHARE=0`
both sides, interleaved, n=3:

| run | when | load | per-topic hub reads (today) | reads answered by the stub |
|---|---|---|---|---|
| 1 | 21:05:24Z | 67.2 | 58.82 s (10.7 user, 6.7 sys) | 14.58 s (4.6 user, 4.2 sys) |
| 2 | 21:06:37Z | 60.1 | 56.38 s | 14.14 s |
| 3 | 21:07:48Z | 58.6 | 56.95 s | 18.21 s |

So about **40 to 44 s** of a share-less queue view is its ~89 per-topic hub
reads. Answering all topics of a pass in ONE hub call per kind leaves the
stub's time plus two calls (about 0.4 to 0.6 s each, section 3.3). The stub
runs are not the same output (they mark no topic paused or archived), so they
bound the gain; they are not the new shape.

The archive read alone, the same way (`SPAWN_QUEUE_SHARE=0`, archive read on
against `SPAWN_QUEUE_ARCHIVED=0`, interleaved, n=3, 20:52Z on, load 37 to 43):
54.64 / 46.33 / 51.12 s against 28.26 / 28.43 / 33.09 s, so **18 to 26 s**.

<a id="p24e-3-5"></a>

### 3.5 Why one call per pass needs the hub

`spool lane --archived` / `--paused` with `--topic` answer ONE topic
(`csi-spl-api/src/go/spool-hub-api/internal/hub/box_lane_archived.go:78-97`
`laneOneTopicArchived`, `box_lane_paused.go:92-111` `laneOneTopicPaused`).
Without `--topic` they list the live LANES whose topic is archived or paused,
not the queued asks' topics, so the box cannot get a pass's states from one
existing call. The frame's lane object is decoded by the op itself
(`json.Unmarshal(f.Lane, &want)`, `box_lane_archived.go:39-43` and the same in `box_lane_paused.go`), so a
`topics` list is a new field of that object and of the answer: no route, no
`openapi.json`, no `ws.go` change (`grep -c topic_archived_at internal/hub/openapi.json`
-> 0). An older hub ignores the unknown field and answers its lane list
without a `topics` key, which the box can tell apart.

The box's `spool` binary is rebuilt from each box's checkout when its Go
sources change (`spl_host_spool`, `csi-spl-orc/lib/bash/funcs/spl-cloud-cnf.func.sh:471-488`),
and CI deploys the hub on the push, so the CLI half reaches the boxes with no
hand step.

<a id="p24e-4"></a>

## 4. The placer tick (retro input 4)

The placer runs from the orch box's cron every minute under `flock -n`; on
this box it only logs `the orch role is held on <other box>: its machine
places`. Its tick runs the same pause pass over every queued row
(`spl_spawn_place_paused_hold`, `spl-spawn-place.func.sh:1178-1193`, called at
`:338`; its header, `:191`: "one hub read per topic per tick"), so each tick
pays the pause reads of section 3.3, about 44.

Tick lengths on the orch box, read only over ssh: the elapsed time
(`ps -o etimes`) of the `flock` child of the placer's cron line, sampled every
10 s from 21:03:34Z to 21:27:11Z (138 samples; the other box's 1-minute load
between 15.5 and 109.8). A tick's length is its last sample, so each is up to
10 s short:

| tick | last seen | length (last sample) |
|---|---|---|
| 1 | 21:07:24Z | 502 s (first seen at 273 s) |
| 2 | 21:11:23Z | 202 s |
| 3 | 21:14:29Z | 148 s |
| 4 | 21:19:10Z | 249 s |
| 5 | 21:21:24Z | 82 s |
| 6 | 21:22:56Z | 54 s |
| 7 | 21:23:47Z | 45 s |
| 8 | 21:24:48Z | 47 s |
| 9 | 21:27:11Z | 130 s, still running |

n=8 whole ticks: 45 to 502 s, median 115 s; p23 read 124 s and 194 s+ (n=2).
The cron starts in between find the lock held and do nothing. The long ticks
come with the high load (tick 1 at 109.8). The tick was not traced (it places
and sends), so its split is not measured; the pause reads are counted, not
timed, inside it: 44 per tick at the section 3.3 median of 0.394 s is about
17 s, computed. Row 02's lane reads the tick lengths before and after the
same way.

<a id="p24e-5"></a>

## 5. The other inputs, read

- **The share's panel-seat test** (p23 retro input 3, second half): the seats
  pass is 1.03 s of a 13.9 s traced share read (section 2), the panel-seat
  calls a part of that. Not a row.
- **The share's asks list**: one hub call, 2.38 s in the trace. One call already.
- **Spec 027 `tasks.md`**: its open items are still owner decisions D1 to D6.
- **p23 retro input 5** (row 01's N1 and N2, row 02's N1; the Qto doc
  `dd1162f3`): the holder's, not perf rows.
- **The reflection gather's archive loop** (`spl-reflection-gather.func.sh:154`,
  one `spl_spawn_topic_archived` per topic): the same per-topic read; not
  measured (it runs once per reflection, not per view or tick). Row 02 does
  not change it; it can call row 02's helper later.

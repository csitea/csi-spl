# The orchestrator watch: spl-orch-watch (SPL-8046)

Owner HUM-10, t1 382888cb, 2026-12-15:

- "i do not want the cluster to run without an orchestrator for more than 5
  minutes" (b999fc06); one run takes "less than 3 min" (0923f893).
- The boxes have a fixed order of election (278ad4e9); each box keeps it in its
  own file (section 3), because a box id may not go in this public repo.
- "start small , than increase the complexity" (bf4f44ae), first in "a kind of
  "sniffing" scheduling mode" (4c49e99c), "at least ones per 5 min" (69800fb0).
- A small Rust program in the `bin/` of the checkout the box runs from
  (314294b9), started by cron with minimal arguments, "without any ai help"
  (7f27c280).

## 1. Steps

| step | does | state |
|---|---|---|
| v1 | reads the signal, logs the verdict and the box it would elect; moves no lease, starts no seat | this page |
| v2 | the elected box takes the lease and starts its seat through the existing restore path | not built; needs v1's log first |
| v3 | hands back to a higher box, with a hold-down | not built |

## 2. What "running" means

An orchestrator runs when its session is alive **and** no ask waits with no
ack. The lease row alone proves neither.

- **The session:** a `claude` process started as `--name <id>@<box>`. Not
  `SPOOL_AGENT_ID`: every child process inherits it. On 2026-12-14 an agy
  probe, started by hand from the seat in a private tmux server, carried
  `SPOOL_AGENT_ID=c-001` for over a day. `spl_lease_agent_pid` took it for the
  orchestrator on a box that had none.
- **Its last reply:** the age of the newest model reply in the session's own
  transcript is logged (`local_reply_age_s`), not judged: an idle orchestrator
  is healthy, and no limit has been measured yet. v1's log supplies it.
- **Across boxes:** a box cannot see another box's processes. Each box writes
  its own seat's heartbeat as the hub lease row `beat-orch-<box>`, only while
  the session lives; the hub's clock ages it. Off until cnf `write_beat`.
- **Asks:** an open ask that nobody ever acked, older than `ask_max_s`. A held
  (acked) ask is an answer. In the night of 2026-12-15 the fleet's 46 asks were
  38 done, 3 declined, 1 queued and 4 dead, and all 4 dead ones had been acked:
  counting them would have thrown out a working orchestrator.

| state | when | would elect |
|---|---|---|
| `running` | the holder's session is proven, no ask waits past the limit | nobody |
| `not_running` | nobody holds the lease; or the lease, or the holder's seat heartbeat, is older than `beat_max_s`; or this box holds it with no session | yes |
| `not_answering` | an ask waits past `ask_max_s` with no ack | yes |
| `unproven` | the lease is fresh, but that box never wrote a seat heartbeat | nobody |
| `unknown` | the hub or the config did not read, or the run was cut (rc 1) | nobody |

It elects the first box of the order that is not the failed holder and whose
hub beat is at most `beat_max_s` old.

## 3. Where things are

| what | where |
|---|---|
| code | `csi-spl-orc/src/rust/spl-orch-watch` (`decide.rs` is the whole rule) |
| install | `cd csi-spl-orc && ORCH_WATCH_ORDER=<a>,<b>,<c> DRY_RUN=0 ./run -a do_build_spl_orch_watch` |
| cron | manifest row `orch-watch`, every minute, for a box whose `box.env` `BOX_CRONS_ROLES` names `orch-watch` |
| limits and mode | cnf `env.box.orch_watch` |
| the order | `<spool root>/dispatch/orch-watch.conf` `ORCH_WATCH_ORDER` (box ids are estate data, so not in this repo); else `lease.conf` `LEASE_PRIORITY_ORCH` |
| log | one JSON line a run, with every fact the verdict used, in the row's `orch-watch/cron.log` |
| test | `csi-spl-orc/src/bash/tests/spl-orch-watch.tst.sh` |

`mode: sniff` only logs. `mode: alert` also posts in `#alerts`, once per
episode, on the second down run in a row, from the box that would take over.

## 4. The time budget

Detection takes at most `beat_max_s` (120 s) + one cron minute = 180 s, by
design, which leaves 120 s of the owner's 300 s for v2 to start a seat and get
its first answer. An unanswered ask takes up to `ask_max_s` + 60 = 240 s. These
are sums of limits; the drill of v2 measures them. One run is cut at
`run_max_s` (150 s).

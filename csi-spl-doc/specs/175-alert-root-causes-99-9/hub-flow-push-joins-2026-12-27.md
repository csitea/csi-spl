# 2026-12-27, the view timeouts: the Flow count pushes are joined (SPL-9745)

From 10:35Z on 2026-12-27 the hub answered page loads with 503 `view_timeout`
while the prd database ran at 65 to 100 % CPU. This page covers the Flow counts
only. **It does not claim to be the whole repair:** in the hour before
13:31Z the Flow counts were 14 % of the statement time (470 calls, mean
630 ms); the other statements belong to SPL-9749, SPL-9750 and SPL-9751.

**Ruled out: JIT.** On a test Postgres most of a slow Flow count was JIT compile
time. prd has no JIT library (`pg_jit_available()` = false, read
2026-12-27 14:11Z), so nothing is compiled there. Measure with `jit = off`.

**One count is slow enough to matter when several run together.** Seeded Postgres
16.16, 1 CPU, `jit = off`, 320k messages, 6 512 read marks, 16k Flow events,
4 connections; the box itself was busy (load 19), so read the ratio, not
the absolute times:

| counts at once | n | p50 | slowest | over 5 s |
|---|---|---|---|---|
| 1 | 4 | 821 ms | 860 ms | 0 |
| 4 | 16 | 4 984 ms | 6 466 ms | 7 |
| 8 | 32 | 11 503 ms | 13 883 ms | 31 |

**What asked for repeated counts.** Every write of read marks and every archived
topic asked for a fresh count per member with an open screen. A burst of
writes cost one count each, although only the last state matters.

**The change** (`internal/hub/flow_push.go`): each hub process keeps a queue of
members who are owed fresh counts. A member is in it at most once, and one
count runs at a time. A member leaves the queue before their count is read, so
a change made during the count asks for one more: the last state is always
sent. A queued count is cancelled after 30 s. The 5 s view limit is unchanged.

`TestFlowPushesJoin`: 11 writes of one member and 1 of another cost 12 counts,
all side by side, before; 3 counts, one at a time, after.

**Not joined:** the counts sent with a new event (`fanoutFlow`) and the page's own
reads (`GET /v1/view/flow`). **Not known:** how many of prd's 470 counts an hour
were pushes, so how much this saves there.

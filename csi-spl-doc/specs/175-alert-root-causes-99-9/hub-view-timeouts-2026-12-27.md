# Hub view timeouts, 2026-12-27: the reads behind channels and direct messages

Epic SPL-2364. The earlier 5xx report of the month:
[hub-5xx-rise-2026-12.md](hub-5xx-rise-2026-12.md).

## 1. The discussion list's lobby lookup is one read per list (SPL-9749)

From 12:17Z to 13:11Z on 2026-12-27 many `/v1/view/*` reads answered
`503 view_timeout`, with the prd database CPU at 65 to 100 %. One cause found
in the hub's topic list: SPL-9715 (`7e67fe521`, 11:50Z) made the head read ask
whether the lobby's own card is archived with a subquery tied to each topic.
Only the lobby ever runs it, but the planner priced it for every candidate, so
the unfiltered list left its hash join for one `topic_heads` index probe per
topic. Measured on Postgres 16.16, one seed of 200 000 messages and 12 000
topics, n=4 runs per tree, the same 51 rows: 1 322 buffers before SPL-9715,
12 671 with it, 1 322 with the fix. The fix reads the lobby's card once per list
(an InitPlan); an archived lobby card still hides the lobby. That this lookup
is what filled the prd CPU is likely, not proven: no prd plan was read. Test:
`TestTopicHeadLobbyCardReadOnce` (`view_topics_head_plan_test.go`).

## 2. Two older reads bounded in the same incident (SPL-9749 part 2)

Neither text changed that day; what both read grows with the workspace. In the
hour to 13:31Z prd's query statistics showed the `since=` read at 1 770 ms on
average (896 ms over 24 h) and the channel counts at 489 ms (394 ms).

- **The `since=` read** (`viewChangesSQL`, a tab catching up after a lost
  socket) read every new message of the gap and hashed the whole `messages`
  table, though the hub throws an answer of 500 changes away and reads the
  full page. The new messages are now cut at that limit in their own index
  order, and each change is looked up by primary key.
- **The channel counts** (`countsRead`) sorted every channel line for
  `count(DISTINCT from_id)`, on disk at that size. They are now grouped per
  poster, then per channel.

Measured on Postgres 16.15, a seed of 200 000 messages and 12 000 topics, JIT
off (prd has none), n=4 runs per statement on a busy box:

| read | before | after |
|---|---|---|
| `since=`, 441 new messages in the gap | 2 352 buffers, 5-8 ms | 2 248 buffers, 6-7 ms |
| `since=`, 7 168 new | 9 071 buffers and 1 490 temp blocks, 439-483 ms | 2 538 buffers, 9-10 ms |
| `since=`, 63 101 new | 13 065 buffers and 1 715 temp blocks, 662-685 ms | 2 531 buffers, 9 ms |
| `since=`, 441 new and 20 000 archived | 10 043 buffers and 1 552 temp blocks, about 400-470 ms | 83 133 buffers, 163-198 ms |
| channel counts | 6 402 buffers and 447 temp blocks, 323-338 ms | 6 402 buffers, 204-221 ms |

Not bounded: the other kinds of change. A bulk archive or move inside the gap
is still looked up row by row, the fourth line: faster, but more buffers. No
prd plan was read.

Tests (`view_reads_bounded_plan_test.go`): `TestViewChangesReadsOnlyItsAnswer`
(also equal to the old statement at the limits around its answer, with moved,
archived and deleted messages, in two workspaces and for a reader of one
channel), `TestChannelCountsSortNoMessages`; and the counts' oracle
`TestChannelCountsMatchTheOracle`. Not changed: the unread reads per channel.

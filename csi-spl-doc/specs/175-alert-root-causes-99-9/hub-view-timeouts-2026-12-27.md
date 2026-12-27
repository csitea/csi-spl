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

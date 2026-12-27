# 2026-12-27, the view timeouts: the priority-1 read asked once per issue link (SPL-9751)

What started the 503 `view_timeout` answers of 2026-12-27 (from 10:35Z) is not
found. This is one cost that was found on the way, not a proven cause.

The hub's list of the orch queue carries `p1_open` (spec 150 3.4.1), read by
`prioOneOpenSQL` (`csi-spl-api/src/go/spool-hub-api/internal/store/prio_one_open.go`).
Its test "is this discussion archived in any workspace" stood in the last
WHERE, so Postgres scanned `tenants` and probed `topic_heads` once per
workspace for every issue link of a priority-1 discussion. The holder's
reading of prd (1 h to 13:31Z, n=1): 334 calls of 805 ms on average, 13 % of the
statement time; `tenants` 634 full scans a second, `topic_heads` 12 747 index
scans a second. If all of those were this query's, a call made about 6 800 and
137 000 of them. The test below gets 6 004 and 147 146 from the old query.

The fix works the archived discussions out first (`gone`), once per discussion
and workspace. Same rows, no migration, no index. The Memory store now also
looks for the archive in the caller's own workspace only when the read is not
the operator's, as row level security makes Postgres do.

Tests, `prio_one_open_heads_test.go`:

- `TestPrioOneOpenReadsHeadsOncePerTopic` counts the scans in the plan (200
  priority-1 discussions, 4 000 issue links, 29 workspaces, Postgres 16.6):
  the old query red with 6 004 scans of `tenants` and 147 146 probes of
  `topic_heads`, the new one green with 2 and 5 974.
- `TestPrioOneOpenIssuesAcrossWorkspaces` holds the rows, on Memory and
  Postgres: archived in another workspace, priority 1 in two workspaces, an
  origin link, the operator's read and the own one. The Postgres half is green
  on the old query too.

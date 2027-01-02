# The reviewer's vendor is checked before a review starts (SPL-10219)

Owner HUM-10, t1 6a249c48, msg e5a70a0a: "DX3: the reviewer is checked before
a review starts, not after it". Epic SPL-2364. The precedence itself (agy,
grok, claude; secret-class work: grok, claude) stays in
[spec 115](../115-vendor-split-by-task-kind/spec.md).

## 1. Why: the holds, counted

`do_spl_review_go` holds the PASS of a claude seat on a claude author (rc 2)
unless the placer recorded that every earlier vendor was out. Measured on
2026-12-30: the 145 `rc=2` lines of the GO box's `automation.log` from
2026-12-23T18:10Z to 2026-12-30T18:11Z, each joined to the newest earlier
`placed: <seat>` ask, and to the `review-fallthrough.tsv` of two boxes, the
GO box and one other (an earlier count of 138 had another window):

| rows | what happened | sort |
|---|---|---|
| 16 | placed before the record existed (b91cbef227, 2026-12-27T06:51Z) | not judged |
| 5 | recorded, but in the file of the box that placed the seat, which the GO box never reads | true fall-through, record lost |
| 81 | queued as `claude:` for one box, customer work. Of the newest 80 such briefs 76 are `Kind: secret` | fall-through with no record while grok was out |
| 12 | queued as `claude:`, `Kind:` secret or orchestration | the same |
| 3 | queued as `claude:`, another kind, so agy came first | wrong placement |
| 2 | queued as grok or agy, launched as claude, no record found | not explained |
| 26 | the ask's text names no vendor | not judged |

Not checked per row: whether grok or agy was out at that minute. That grok was
at its weekly mark comes from the records themselves (from 2026-12-28T16:15Z
on the GO box, 2026-12-29T09:04Z on the customer box).

So there are two causes. A row queued as `claude:` launched as claude without
asking about the earlier vendors, and an unpinned one got no record, because
only the launcher sees grok's weekly mark. And 139 of the 145 seats sat on
another box than the GO: there even a record did not count, since the GO knew
no start of the seat.

No owner message keeps customer reviews on claude. HUM-10 e4e58645 allows a
claude review of a claude change "when no other agent kind can take it", for
that change and every later case like it. They go grok, then claude, like all
secret-class work, and get the record.

## 2. The rule

1. **At the enqueue** (`spl_spawn_q_enqueue_cross`): a review seat queued as
   the vendor that wrote the change is queued as the first vendor of the
   precedence that is in. An R7 seat whose brief names a head sha but no
   author (no `Author:` line and no lane id) is refused with one line.
   This also holds for a mistral seat on a mistral author; one already queued
   as mistral is still handed back to the holder at the placement (SPL-3776).
2. **At the placement** (`spl_spawn_place_review_vendor`): the same check on
   each tick, so a vendor that ran out or came back since is seen. The two
   halves of a split review are two rows, each judged by itself.
3. **Claude reviews claude only as the last step**: every earlier vendor was
   out, or the launcher sent the seat back. Then the record is written, with
   the real `<id>@<box>` (`spl_spawn_place_review_fallthrough`). No line of the
   brief replaces that check.
4. **A row placed by hand** (`do_spl_spawn_placed`) gets the same record when
   the earlier vendors are out at that moment; else none, and the GO holds it.
5. **The record reaches the GO**: when the dispatch lease is on another box,
   its holder gets the row as a note `review-fallthrough: <row>`. The GO reads
   it from its dispatch seats' mail, only from a role seat 1. For a seat of
   another box the row counts when its slug is the one the seat was last
   placed for; ids are reused. Until SPL-10330 (2027-01-01) that read never
   ran: the holder was looked up in a subshell, so under `set -u` the note
   read died on an unset `LH` and the PASS was held rc 2 (31 times in one
   box's cron log, 30 with a note for that seat waiting). The GO now hands
   its holder down (`_spl_review_go_fallthrough <seat> <author> <holder>`).

Limit: the note goes to the lease holder of that moment. If the lease has
moved to a third box by the time of the PASS, the pair is held rc 2 as before.

Tests: `spl-spawn-queue-holds.tst.sh` 42e, 42f; `spl-spawn-queue-ui-swap.tst.sh`
(SPL-10219 lines); `spl-review-go.tst.sh` 72.

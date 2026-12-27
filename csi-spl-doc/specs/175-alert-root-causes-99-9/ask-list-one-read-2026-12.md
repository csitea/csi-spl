# One ask list is one read of the book (SPL-9765, 2026-12-27)

A cost, not shown to be a cause of the page timeouts of
[hub 5xx rate pages](hub-5xx-rise-2026-12.md). On prd, in the hour to
2026-12-27T13:31Z, the whole-list read of `fleet_asks` ran 5 423 times, about
90 a minute, mean 62 ms, 16 % of the database's statement time (read once by
the dispatch holder).

`spool ask list` takes the book in pages of 256 KiB, because one frame may
hold 1 MiB at most. The CLI asked for each page on a new socket, and for each
one the hub read the whole book again: the priorities and queue positions are
worked out over all of it. Now the CLI asks once with `stream`, the hub reads
the book once and sends every page on that socket (`askFollow`,
`internal/hub/box_ask_page.go`). Rows, order, positions and priorities are
the store's own, from one moment. A socket that ends halfway asks on from the
last page it got, on any instance: one more read. Pages that arrived
together with the socket's end are taken first (`nextReply`,
`internal/hubclient/hubclient.go`). An older CLI or an older
hub pages as before, so a box gets the saving when both sides are new.

| one `spool ask list --all` | reads before | reads after |
|---|---:|---:|
| test book, 1 000 asks (5 pages) | 5 | 1 |
| prd's book (12 to 17 pages, an estimate) | 12 to 17 | 1 |

Starts of `ask list` counted from the process list, 120 s a count, sampled
each second (a shorter start can be missed):

| box | starts | with `--all` | reads a minute for `--all` before | after |
|---|---:|---:|---:|---:|
| workstation, count 1 | 7 | 2 | 12 to 17 | 1 |
| workstation, count 2 | 4 | 1 | 6 to 9 | 0.5 |
| second box (counted by the dispatch holder) | 15 | 12 | 72 to 102 | 6 |
| third box (counted by its orchestrator) | 4 | 3 | 18 to 26 | 1.5 |

The reads before are the starts times the estimated 12 to 17 pages. Added up
they are at least the 90 a minute seen on prd, but one count a box, at
different times, is a rough size, and the prd read is of another hour: the
real drop is to be read once this is live. The second box held the dispatch
lease and queued two review rows in its window, so it is a box with a
dispatcher at work, not an idle one; its callers were not traced. The callers
of count 2 were `do_spl_spawn_queue` and `do_spl_spawn_place`, those of the
third box `do_spl_asks_tick` (all three `--all`) and `do_spl_spawn_place`.

Not changed: `do_spl_spawn_links` and `do_spl_spawn_claim` still read the
whole book to find one row.

Test: `TestBoxAskListIsOneReadOfTheBook`
(`internal/hub/box_ask_stream_test.go`) counts the store reads of one list.
`TestAwaitTakesQueuedRepliesBeforeTheEnd` (`internal/hubclient/await_test.go`)
holds that a reply already received is not lost to the socket's end.

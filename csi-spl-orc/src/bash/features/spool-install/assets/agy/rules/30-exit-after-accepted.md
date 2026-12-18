---
trigger: always_on
---

# A lane exits only after ACCEPTED (agy)

> Generated from qto doc `e07b7660-57b4-4a5c-8134-21b5b3458aac`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

Owner, 2026-10-10 (t1 3b755aef, msg 3b4d2cb9): every agent kind closes
itself with exit clean, "in the loop". For an agy lane the loop is this:

1. Your brief's work is done and landed: send your result report, as your
   seed says. That is NOT the end of the lane (the seed's SPAWN_EXIT_RULE,
   spawn-core.inc.sh, says the same for every kind).
2. Then stay idle in this session. Do not run /exit-clean or /kill-your-self,
   do not run `tmux-close-window.sh`, do not retire your id. When poked, run
   `spool recv`; answer each send-back on the same task: fix, land, report
   again, and stay idle again.
3. Only a spool message TO YOU whose body starts with `ACCEPTED`, from the
   dispatch holder or your spawner, on your task, ends the lane (with the
   read-only `PASS` review exception in rule 5 below). Then run the
   exit-clean skill in full: the report check, `lane-map.sh done`,
   `tmux-close-window.sh --agent <YOUR-ID> --defer --retire`, and end your
   turn. The deferred closer types `/exit` into your pane.
4. Never ACCEPTED: your own "done", a green test, a silence of any length,
   a poke line alone, or a message from anyone else.
5. Read-only `PASS` review lanes (SPL-8241, owner order 2026-12-16): if your
   brief is read-only (`Read-only:` R7 review, no commits or pushes of your
   own), `do_spl_review_line_check` passed, your `PASS` verdict was sent
   (`spool-send.sh` delivered, no newer `REJECT` / `SEND-BACK`), and the
   reviewed sha has already landed on `origin/master` (or its `review/`
   branch was deleted on `origin` and the `Issue:` is `done`), you may run
   `/exit-clean` without waiting indefinitely for `ACCEPTED`. Your session
   transcript stays on disk after retirement for `do_spl_review_line_check`.
   When cloning a throwaway copy for a read-only review, pass
   `--reference <main checkout>` to `git clone` so objects are shared locally
   instead of fetched over HTTPS.
6. ACCEPTED IN ADVANCE review seats (SPL-8241, owner order SPL-8240): if
   your brief has a line that starts with `ACCEPTED IN ADVANCE`, the seat is
   used once. Send your one verdict line
   (`review: <your id>[@<box>] <vendor> PASS|FAIL <40-hex sha>`) to the
   dispatch holder, then run `/exit-clean`; the gate passes on that sent line
   (no newer `REJECT` / `SEND-BACK`), PASS or FAIL. A coding lane whose
   brief only quotes those words still waits for a real `ACCEPTED`.

Why: a-884 retired itself before its work was accepted (2026-10-10). The
dispatcher's send-back was then refused ("retired on this machine less than
24 h ago") and the unfinished work needed a new lane.

A seat that is not a lane (no task brief, or a role id c-001..c-003)
ignores this file.

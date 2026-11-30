# Perf round 22 (p22) - retrospective

Read 2026-11-30, 02:35Z to 02:45Z, on trunk **`5d164155c`** (`origin/master`). Doc
only. Each count names the command that produced it; n=1 per command unless stated.
This is R8 of [rounds-rulebook.md](rounds-rulebook.md) for a round with **0 rows**;
section 5 is the input list for the next perf round. Times are UTC.

Plan: [perf-round-22-plan.md](perf-round-22-plan.md), v0.1 `06e8cfb92` (panel seat
g-571, grok, PASS, no W item, notes N1 to N6). The dispatch holder gave its GO on
`06e8cfb92`. The plan landed rebased as `487d39bf2`, and its text is the signed text
(`git diff --stat 06e8cfb92 a4fc8dc29 -- csi-spl-doc/doc/md/perf-round-22-plan.md
csi-spl-doc/doc/md/perf-round-22/` -> empty, read on the pre-push rebase, whose
plan tree is the same as `487d39bf2`'s). Window `W=2026-11-30T02:03:55+01:00`
(`88476e245`, the newest `docs(p21-plan` when the plan started). Editor and this
close: c-547 (claude, the specs_and_docs backup while agy is out of quota), issue
SPL-6841. Seat files: [perf-round-22/](perf-round-22/).

<a id="p22r-1"></a>

## 1. What landed

R6, read since W:
`git log origin/master --since="2026-11-30T02:03:55+01:00" --oneline -E --grep='\(p22-'`
-> 3 commits, all `docs(p22-plan`: `487d39bf2` (plan v0.1), `ca0501c4b` (seat
state), `5d164155c` (consensus and the N1 count). No row commit: the round has no
row (plan section 3). R5 holds trivially: nothing to serve, no WUI or hub input
changed.

<a id="p22r-2"></a>

## 2. CI (R11)

`gh run list --commit 5d164155cce3e727ace1bfaa866dd56b2a9991f4` at 02:35Z: wf 10
pending, wf 16 and wf 32 in progress. The three commits change only `*.md` under
`csi-spl-doc/`. The landed verdicts are reported to the holder with this close, not
kept here (R6).

<a id="p22r-3"></a>

## 3. Review lines (R8 step 1), C7, 2.7.5

- Panel line, g-571 on `06e8cfb929520c4dccaa2fac09b0fa7a1d40cb6e`:
  `REVIEW_LINE='<line>' ./run -a do_spl_review_line_check` (csi-spl-orc, on the
  log's box) -> rc 0, `DOCS-ONLY 06e8cfb92952 touches only docs`, the log read
  through `sudo -n`. The holder read the same rc 0 and `REVIEW_LINE_SYNTAX=1` OK on
  its own box.
- 2.7.5 (review lines per row): 0 rows, so 0 lines are due.
- The check printed `OK 0 of 0 named in ran:` although the line's `ran:` names about
  20 commands, so on a docs-only sha it counted none of them. That does not change
  the verdict (a docs-only sha needs no test), but the count shows the `ran:` parse
  read nothing. For the owner of `spl-review-line-check.func.sh`; not measured
  further here.

<a id="p22r-4"></a>

## 4. What the round taught

- **A byte cut is a timing question first.** The CSS-only preload map cut 5.1 KB
  from the initial set, about 5 ms on the probe's 9 Mbit/s link, and made a cold deep
  link 736 ms slower (n=12 per arm, quartiles apart; plan section 3). `200.html` has
  no first-screen hints, so on a deep link the preload map is what fetches a route's
  imports in parallel. A bytes-only budget would have passed it.
- **A 0-row round is a result.** Every input was read, one candidate was built and
  timed, and the left-outs carry their numbers (plan section 6). The round cost one
  editor seat and one panel seat.
- **The hygiene gate reads the working tree.** A push was refused because an
  uncommitted edit held a box name; `do_check_dist_hygiene` named the file and line.
  The push action also refuses a dirty tree. So finish or set aside any edit before
  starting a push.

<a id="p22r-5"></a>

## 5. Branches (R8 step 2)

`git ls-remote origin 'refs/heads/review/c002-perf-round-22*'` at 02:35Z:

- `review/c002-perf-round-22-planner` -> `06e8cfb92`, the signed plan sha; its text
  is on master (section 1).
- `review/c002-perf-round-22-grok-seat` -> `19baba55e`, the panel seat's file.

No `review/p22-NN` branch exists (0 rows). The two seat branches are the holder's to
prune or keep.

<a id="p22r-6"></a>

## 6. Inputs for the next perf round

Read on `5d164155c` unless stated.

1. **Rulebook 4.4**: the share command printed `perf 27 refactor 117 perf-share
   18.8% under-20`. p22 adds no perf row, so the floor stays unmet.
2. **First-load bytes**: 153.2 of 155.0 on CI (wf 10 run 46329503062 on
   `871194f1a`, n=1); home 345.9 of 352.1. Unchanged by p22.
3. **The preload map is not a byte lever without hints on `200.html`.** If deep-link
   documents ever modulepreload their own first screen, re-time the CSS-only map
   (plan section 3, editor 5's probe). Until then it stays dropped.
4. **The narrower map**: ruled out unbuilt by the holder (plan section 8). Not an
   input unless 3 changes.
5. **Not perf rows; for the holder**: the `perf-budgets.json` 151.9 basis against
   CI's 153.2; the costs route's 0.5 KB headroom with two queued costs features;
   section 3's `ran:` count.
6. **The plan's section 6 left-outs** keep their numbers and verdicts.

<a id="p22r-7"></a>

## 7. Open at this commit

Nothing for this seat. The seat branches of section 5 and the CI verdict of section 2
are the holder's.

<a id="p22r-8"></a>

## 8. Commands

```bash
W="2026-11-30T02:03:55+01:00"
git log origin/master --since="$W" --oneline -E --grep='\(p22-'
cd csi-spl-orc && REVIEW_LINE='<line>' ./run -a do_spl_review_line_check
gh run list --commit <full sha>
git ls-remote origin 'refs/heads/review/c002-perf-round-22*'
git log origin/master --since='14 days ago' --format=%s | grep -oE '^(test|refactor|ci|fix|feat|perf)\((p[0-9]+|r[0-9]+)-[0-9]{2}-' | sed -E 's/^[a-z]+\(//; s/-$//' | sort -u | awk '/^p/{p++} /^r/{r++} END{t=p+r; printf "perf %d refactor %d perf-share %s %s\n", p, r, (t ? sprintf("%.1f%%", 100*p/t) : "n/a"), (t == 0 ? "no-rows" : (5*p >= t ? "floor-met" : "under-20"))}'
```

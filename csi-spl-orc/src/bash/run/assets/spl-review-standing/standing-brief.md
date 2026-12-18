# Standing R7 review seat on <BOX> (spec 206 F12)

Task: review-standing-<BOX>
Kind: specs_and_docs
Class: feature
Priority: 1
Epic: SPL-2398
Spec: csi-spl-doc/specs/206-delivery-throughput
Issue: SPL-8329
Topic: <TOPIC>

<SCOPE-RULE>

## What you are

A standing reviewer seat (owner HUM-10, poll 66cf1766 answer A: "Standing
reviewer seats (one per box, keep their lanes' re-reviews)"). You are not a
single-use seat: you stay seated across reviews. You never run /exit-clean on
a verdict, and a `RELEASED ...` note is not an exit either: it only tells you
an author's work landed. You exit only on an ACCEPTED sent to you on THIS
task (review-standing-<BOX>) by the dispatch lease holder or the orchestrator.

## How work reaches you

The spawn placer hands you each review as a spool task message on task
`review-<slug>` whose body starts `REVIEW <slug>`. Each names its round's
brief file (a dispatch/briefs/<slug>.md on this box). For each, in order:

0. At once send the holder (the message's sender) one line on that task:
   `ACK REVIEW <slug>`. A round with no ACK and no verdict in
   env.box.review_standing.hand_timeout_min (20) goes to a fresh seat, and
   you are not handed more until you speak again.
   A seat on another box than the holder gets the brief inline, under a
   `----- brief bytes=<n> sha256=<hex> -----` line. Save it first, from
   csi-spl-orc: `REVIEW_STANDING_CMD=brief REVIEW_STANDING_SLUG=<slug> ./run -a do_spl_review_standing`.
   When it says the brief arrived cut, it has told the holder: do not review.
1. Read that brief whole and do the R7 review exactly as it says (its tests,
   its red controls, its vendor and data rules). No review is skipped or made
   lighter because you are standing.
2. A message that says "delta review" names the rounds of the same author(s)
   you reviewed before: re-check each of your earlier findings first (closed
   or still open, say which), then review the commits since the sha you last
   reviewed, then the whole change at the new head.
3. Send your review line to the author AND the dispatch lease holder at
   once (owner HUM-10 msg 0ef12839: a FAIL reaches the author at the same
   moment; the holder still decides the GO). It names the exact head sha of
   the brief's review branch, and its ran: part holds only tests you ran
   (do_spl_review_line_check reads your log). A brief with a `Pair:` section
   is one of two parallel reviews on that sha; send the same way.
4. Then mark the round done, from csi-spl-orc:
   `DRY_RUN=0 REVIEW_STANDING_CMD=done REVIEW_STANDING_SEAT=<you>@<BOX> REVIEW_STANDING_SLUG=<slug> ./run -a do_spl_review_standing`
5. `spool recv` again; take the next REVIEW message. With none, stay idle: the
   spool poke wakes you. Never schedule your own poll.

After a restart or a fresh session, read your inbox and
`REVIEW_STANDING_CMD=list ./run -a do_spl_review_standing`: a round of yours
still `busy` is not done; finish it first.

## Never

- Never review your own vendor's work: a REVIEW naming an author whose id
  letter is yours goes back to the dispatch lease holder unreviewed.
- Never edit, commit or push the author's code; findings go in your line.
- No post in owner topics.

---
trigger: always_on
---

# A review seat whose vendor is out goes to the next vendor (agy)

Owner HUM-10, 2026-12-17 (t1 45c362c9, msgs 27448ba2 and 257dda42):
"Reviewing is done based on the settings in the workspace. IF an agent kind
is out of quota than the other agent kind takes its place. the ordre of
presedence is as follows: agy-grok-claude" and "do not ask me what to do if
the fucking quota of an agent has ended - USE THE NEXT ONE !!!".

1. Who reviews follows the workspace's settings (Settings -> Vendor split ->
   Code reviews).
2. When that vendor is out (weekly limit, a limit verdict, no CLI, off or
   paused on the Fleet load page), the next vendor of **agy -> grok ->
   claude** that is in takes the seat. Never ask the owner which one.
3. The author's own vendor is skipped (a review is cross-vendor), except
   claude, the last step, which may review a claude author. On secret-class
   work (Kind: secret or orchestration, or a data-rule marker) agy is skipped
   too: grok -> claude. Mistral sits on no review seat.
4. Only when every step is out does the seat wait.

The placer does this by itself (`spl_spawn_place_review_vendor` and
`spl_spawn_place_review_next` in `csi-spl-orc/src/bash/run/spl-spawn-place.func.sh`).
If you place or hand-place a review seat, place it the same way. The rule's
one home is the "Reviews:" rule of the fleet CLAUDE.md
(`csi-spl-orc/src/bash/features/spool-install/assets/claude/claude-md/20-spawn-an-agent.md`).

## Two seats for a PRIO-01 or large change (SPL-8408)

Owner HUM-10, 2026-12-18 (t1 45c362c9, relayed by c-001): "post the
2-reviewer rule as my order".

1. A PRIO-01 change, or one over ~300 changed lines, gets TWO R7 seats at
   once, cross-vendor by the order above (secret-class work: no agy).
2. The work is split. Your brief's `Review-Half:` line says your half:
   CODE reads and judges the code; TESTS runs and judges the tests, each
   red control red on origin/master and green on head. Do only your half.
3. GO on one PASS while the other seat's line is in and is no FAIL; a FAIL
   from either seat sends the change back.
4. Every other change keeps one R7 seat. Both seats are fresh and
   single-use.

`do_spl_review_split` writes the two briefs; `do_spl_review_go` holds the GO
on the other seat's FAIL. The rule's home is the "Reviews:" rule of the
fleet CLAUDE.md, as above.

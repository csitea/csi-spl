#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_review_go (csi-spl-orc/src/bash/run/spl-review-go.func.sh,
#          spec 157 Rule 1, row B4, SPL-4101) sends GO <sha> to the author
#          only for a verified cross-vendor review PASS. This part: what
#          the author's brief says: the owner-go keywords and the tests it
#          names (C4).
#          The sandbox and the helpers are in spl-review-go.inc.sh (SPL-9478:
#          one 4000-line file, now parts that run side by side; a case keeps
#          its number). It runs for real, so a change of these picks this part
#          too: do_spl_review_line_check, test-lib.inc.sh.
#    24. owner-go keywords in quoted text (SPL-5670): RED CONTROLS a keyword
#        only in a What happened / Why section (and its subheadings), a `>`
#        quote, a fenced block in a What happened section (b54-02), a
#        negated `does not apply` -> GO; controls: a
#        backticked prd step, an APPLY step after a symptom section, an
#        apply not negated, a prd step under Context -> rc 4
#    26. a section quoted verbatim (SPL-5696): RED CONTROL the r59-06 brief
#        (ENV=prd only in plan section 5, quoted under a `verbatim` heading
#        and the plan's own same-level heading, a `cmd` -> result
#        measurement) -> GO; controls: the step in a task section, a command
#        in a plan row quoted verbatim, a section after the quote at the same
#        level, a deeper `verbatim` heading, a prd step under Context -> rc 4
#    27. a keyword inside a longer name (SPL-5798): RED CONTROL line 19 of
#        c-710's brief, `apply-gh-runner-cpu-budget` in a list of tests -> GO;
#        apply / IAM / billing joined by -, _, . or / -> GO; controls: a
#        `terraform apply` step, `then apply.`, a bare IAM or billing,
#        do-tf-apply -> rc 4 (each test 4 keyword alone: section 4)
#    28. a prohibition section (SPL-5915): RED CONTROLS a keyword only under
#        a Never / Don't / Do not / Out of scope heading (and its
#        subheadings) -> GO; controls: the keyword in a Steps section, a
#        Steps section after the Never section -> rc 4
#    29. a prohibition in a step (b44-01): RED CONTROLS "no terraform
#        apply" under Do and "Run NO terraform plan or apply" under Steps
#        -> GO; controls: "then apply", "apply the migration to prd",
#        "do not skip, apply step 053", "no conflicts and apply", "no prd
#        write" on one line and "apply" on the next -> rc 4
#    30. a conditional apply step (b45-01): RED CONTROLS "If no errors
#        apply the migration to prd." under Do and "When the plan shows no
#        drift apply step 053." under Steps -> rc 4 (on b44-01's tree: GO);
#        controls: case 29's prohibitions, "if it does not apply", "If
#        green, no terraform apply", "No prd write. If green, report" -> GO
#    31. a prohibition after a conditional line (b46-03): RED CONTROLS
#        column-0 "No terraform apply." after "3. Check if green" and "no
#        terraform apply." after "3. Run when ready" -> GO (on b45-01's tree,
#        the `$` of cond crossed the newline: rc 4); controls: the same-line
#        "If no errors apply ..." under Do and Steps -> rc 4
#    34. a verbatim code hunk and a DRY_RUN=0 test description (b50-01):
#        RED CONTROLS the r03..r05 brief lines "Apply section 1.3's verbatim
#        hunks ..." and `DRY_RUN=0` before `ORDERED_BY` / install `ok_msg` /
#        install/check/remove lifecycle + check, a 4-column table row among
#        them -> GO (was rc 4); controls: the 42 HOLD probes of rc01-b50.sh
#        (a target word on the hunk line, a command on the line, its cell or
#        the next line, any other words before check / test) -> rc 4
#    35. the owner-go actions by their `./run -a` names (b51-03, panel N5):
#        RED CONTROLS do_spl_desk_up, do_spl_desk_up_all, do_provision,
#        do_provision_firebase_dns, do_tf_apply, do_tf_apply_target in a Do
#        step with no Owner-go line -> rc 4 (was GO); controls: the six with
#        an Owner-go line naming a HUM-10 message -> GO; the six only under
#        Never, under Why or in a fenced block under Evidence -> GO
#    36. the author brief's tests in ran: (b52-02, rulebook C4, c-001
#        ee10c09a): RED CONTROLS ran: with do_check_pre_push_lint only (a-099),
#        without PRE_PUSH_TIER=full (a-113), without a named *.tst.sh /
#        rc*.sh / shellcheck / test-*.sh (round row), the item only mentioned
#        in read: or as `NOT RUN <item>` with no why, another round's
#        rc01-b51.sh on a b52-02 brief (panel N6) -> rc 12 naming them;
#        controls: all present, `NOT RUN <item>: <why>` in read:, a sibling
#        row's rc02-b52.sh on a b52-01 brief, a name after NOT, under Never
#        or Files you must NOT touch, an If line's PRE_PUSH_TIER=full, a
#        DOCS-ONLY sha -> GO
#    37. owner-go false holds and C4 (b53-01, rc01-b53.sh's probes): RED
#        CONTROLS a keyword only under At brief time / At queue time, a
#        verbatim-hunk Apply whose only target word is a negated `live tmux`,
#        `DRY_RUN=0 ./run -a do_rdb_migration_next`, a keyword under Files NOT
#        to touch / NOT your files / Not yours (...) -> rc 0; C4 skips tests
#        under those headings and requires rc01-p19.sh / rc01-foo.sh;
#        controls: a real DRY_RUN=0 step, the rdb claim chained to ENV=prd, a
#        live prd target in the same or a later sentence or after e.g., a
#        positive live tmux, prd or prod db between the negator and live
#        tmux, Not yours to skip / Not yours: headings -> rc 1; a same-round
#        sibling rc01-b52.sh and a bare rc01.sh -> C4 rc 0
#    39. a NOT list after its object (SPL-6838, p21-01 brief line 18):
#        `NOT row 02's files (`a.test.mjs`, ...)`, a NOT object's colon list
#        and a NOT name run -> C4 rc 0; controls: the same line without NOT,
#        `not only lint (...)`, a name in the next sentence and a negated
#        verb (R7 g-519 W1/W2: `Do not skip the tests (...)`, `Never merge
#        without (...)`, `Except when ... (...)`, `Do not edit a.sh: ...`)
#        -> named, rc 1; `Do not touch row 02's files (...)` -> rc 0
#    40. a conditional parenthetical (SPL-6843, s162 brief line 21):
#        `(PRE_PUSH_TIER=full if it touches the store)` and `(x.tst.sh only
#        when ...)` -> C4 rc 0; controls: the same names unconditional, in
#        ( ) or bare, a condition outside the ( ), and an unconditional
#        sentence beside a conditional one in the same ( ) (R7 g-588 N3)
#        -> named, rc 1
#    41. a fenced step and the rdb strip's N4 (b54-02, rc02-b54.sh's
#        probes): RED CONTROLS a fenced `ENV=prd ... do_spl_desk_up` under
#        Do, a `~~~` fenced make do-tf-apply under Steps, a fence before any
#        heading, `do_rdb_migration_next, -a` / `. -a` / `, --actions` ->
#        rc 1 (was 0); controls: a fence under Evidence / Never / a verbatim
#        heading, a fenced test run, a fenced plain rdb claim, the rdb claim
#        at a sentence end or before prose -> rc 0; a backticked desk_up -> 1
#    42. a test name before sentence punctuation and a hyphenated if /
#        when (SPL-6857, c-578 msgs e99fe925 / a7b15e9d): `Run bash
#        x.tst.sh.` with ran: lacking it -> rc 1, named (was 0); ran: holding
#        it, also as `x.tst.sh.` -> rc 0; `(... the when-ready gate)` and
#        `(run ... --only-if-changed)` -> rc 1 (were 0); controls: `,` `;`
#        `:` `)` after the name -> named; `x.tst.sh.bak`, `x.tst.sh./y` and
#        a ran: `x.tst.sh.bak` are not the name; case 40's standalone if /
#        when still drop the test
#    49. C4 reads a fenced test outside a dropped section (b55-02): a test
#        named only in a fenced block under Do / Test / a verbatim plan
#        row, and a fenced do_check_pre_push -> rc 1 naming it; CONTROLS a
#        fence under Evidence or Never -> dropped with its section, a fenced
#        test in ran: or read: NOT RUN -> covered, a sibling row's
#        rc<NN>-<round>.sh in a fence -> skipped, an inline test -> rc 1
#    50. a round row brief's C4 reads only its own plan row's test or red
#        control cell and `## Files: ONLY` (SPL-7948): RED CONTROLS a
#        NOT-list test, the author's do_check_pre_push, another row's test
#        -> rc 0; CONTROLS a test in the own row, in Files: ONLY or a
#        do_check_pre_push in the cell that ran: misses -> rc 1
#    52. a keyword that names no step of the task is no owner go (SPL-8117):
#        RED CONTROLS the 3 false-hold brief lines -> GO; controls owner-gated
#        steps (and g-761 W1-W4) -> rc 4
#    59. a keyword a brief only reports or forbids (SPL-8595): RED CONTROL
#        Defect / measured / quoted-advice / Do NOT shapes pass the owner-go
#        scan; controls: a step that runs it holds, also a quote after
#        "then run" or a clause break, and a `# Defect` comment in a fence;
#        C4 reads the holder's `Scope as narrowed` section.
#    60. C4 ignores a `(NOT|not) in scope` / `out-of-scope` / `out of scope`
#        label (SPL-8619): RED CONTROL the c003-bug-tmux-reap-check4-load
#        line `- NOT in scope: test-spawn-window-dead-tmux.sh 'took 11 s'.`
#        and the other label / heading forms -> GO (0 C4 miss); controls:
#        a real test-column or Do test in the same brief missing from
#        ran:/read: -> rc 12, and a test after the sentence's `. ` or `; `
#        or beside a parenthesized `(out-of-scope: ...)` -> rc 12.
#    61. the pre-push gate is the author's step (SPL-8797; owner SPL-8240:
#        reviewers never run it): RED CONTROL the SPL-8627 brief's gate item
#        (`PRE_PUSH_TIER=full ./run -a do_check_pre_push`), the author's
#        self-check line on the sha, a review line without it -> GO (was rc
#        12); controls: a real test on the gate's own line, or in its test
#        column cell, missing from ran: -> rc 12 naming only it; the
#        author's `self-check:` probe (do_spl_review_ready's C4 list) still
#        lists the gate and its tier.
#    63. a split R7 GOes on BOTH halves' PASS (SPL-8929; SPL-8868's CODE
#        PASS sent the GO and queued its lander alone): RED CONTROL CODE
#        PASS + no TESTS line -> rc 10, no GO, no lander, one INFO naming
#        the TESTS half; TESTS PASS + no CODE line -> rc 10; both PASS ->
#        the one GO and one lander; one FAIL -> no GO; control: an unsplit
#        brief GOes on its one PASS as before; SPL-9450: a FAIL of either
#        seat stands in both orders, only that seat's newer PASS clears it
#   REVIEW_GO_FUNC points the test at another copy of the action: the red
#   controls run it against a mutant (see the commit that added this file).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=spl-review-go.inc.sh
source "$TEST_DIR/spl-review-go.inc.sh"

# --- 24. owner-go keywords in quoted text: the instruction text is scanned (SPL-5670) -------------------------
# real lines: SPL-5644's brief lines 13-14 (ENV=prd in its symptom), SPL-5647's brief line 41 ("does not
# apply"), SPL-5670's own brief: its Why quotes the held keywords
# shellcheck disable=SC2016 # the backticks are markdown
for fx in 'SPL-5644 symptom|## What happened (measured by c-003@sat and c-002@sat, 2026-11-15 17:4x-17:52Z, n=2 seats)
- `do_spl_desk_reply` from c-003@sat and then c-002@sat (both claude desks), ENV=prd TENANT_ID=csitea, exited 1 with:
  `spool: hub refused: vendor_cap_exceeded (refused: grok agent cap reached)`

## Do
Fix the exit code; tests green.' \
          'SPL-5647 negated apply|## R7 review (current rule, replaces the round 31 plan'"'"'s waiver text)
Grok is on (round 33 and perf round 10 rows tonight had fresh grok R7 seats), so waiver 1a7c70da does not apply: the holder queues a FRESH cross-vendor reviewer.' \
          'SPL-5670 Why, subheading|## Why
- (b) rc 4: "the author brief names owner-go keyword '"'"'ENV=prd'"'"' and has no Owner-go: line".
### Fixture
- rc 4 on DRY_RUN=0 too.

## What to build
Do not count keywords in quoted text.' \
          'quote and fence|## Do
> the owner: ENV=prd stays mine
Fix the parser.

## What happened
```
ENV=prd DRY_RUN=0 ./run -a do_x
```'; do
  reset; abrief c-222 "${fx#*|}"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 24000000-0000-4000-8000-000000000001)
  run REVIEW_GO_MSG="$f"; rc=$?
  (( rc == 0 && $(gos) == 1 )) && pass "24. RED CONTROL: a keyword only in quoted text (${fx%%|*}) passes [4] -> GO" ||
    fail "24. ${fx%%|*} rc=$rc out=$(tail -2 "$T/out")"
done
# shellcheck disable=SC2016 # the backticks are markdown
for fx in 'a backticked prd step|## What happened
ENV=prd failed.

## Do
1. Run `ENV=prd DRY_RUN=0 ./run -a do_x` once.|ENV=prd' \
          'a section after the symptom|## Symptom
none

## Steps
terraform step 030 APPLY, dev then prd|APPLY' \
          'an apply that is not negated|## Do
apply the migration to prd.|apply' \
          'a prd step under Context (W2, SPL-4812 reviewer brief)|## Context
Read the rows with `ENV=prd ./run -a do_spl_db_query` first.

## Steps
Review the diff.|ENV=prd'; do
  reset; IFS='|' read -r name text kw <<<"${fx//$'\n'/$'\037'}"
  abrief c-222 "${text//$'\037'/$'\n'}"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 24000000-0000-4000-8000-000000000002)
  run REVIEW_GO_MSG="$f"; refused "24. RED CONTROL: an instruction step ($name) still holds" $? 4 "owner-go keyword '$kw'"
done

# --- 26. a section quoted verbatim from another document (SPL-5696) ------------------------------------------
# real lines: the r59-06 author brief (SPL-5689) lines 37-50 and 61-62 (line 63 shortened); its only keyword is line 45, a read-only
# measurement inside the plan's section 5, quoted under `## R7 review (plan section 5, verbatim)` and the plan's
# own `## 5. Panel ...` heading at the same level: held rc 4 on 2026-11-16 07:20:13Z (HOLD 3517a6bf)
fx26_verbatim=$(cat <<'EOF_FX'
## R7 review (plan section 5, verbatim)

## 5. Panel and reviewers (R7)

- Editor: c-615 (claude, this box). Both seats sign the plan sha (rulebook 3.2).
- **Panel seat:** one seat of another vendor, as rulebook 3.2 asks ("a cross-vendor
  panel"; it names no vendor). agy is the `specs_and_docs` main, but sat has no agy and
  agy is at quota on this box until about 2026-11-13T23:43Z (the brief). Re-read here, n=1:
  `ENV=prd ./run -a do_spl_hub_agent_kinds` -> `prd instance agent kinds: off [qwen],
  paused []` (2026-11-12T23:10:46Z), and the queue places a grok R7 seat tonight
  (`c002-r58-05-grok-reviewer`, `placing`). So the request is a **grok** panel seat,
  either box, now (queued by the holder: ask 4b41e69f); if the holder rules grok out, the plan **waits for agy** after its
  quota resets, and no row starts before. Asked of the dispatch holder on task
  `dispatch-refactor-r33`. The panel seat reviews this plan only, never a row.
Push `review/r59-06-drop-gate-lines-of-r59` first and send the holder that sha; the holder names your reviewer (a fresh grok seat while grok is on; the holder confirms the vendor). Your landing commit carries the review line exactly: `review: <id>@<box> <vendor> PASS <40-char sha> ran: <commands> | read: <output> | log: <id>@<box>:<path>`. Land only on the holder's GO.
## Report
To the dispatch lease holder, kind result: the sha and the review line.
EOF_FX
)
reset; abrief c-222 "$fx26_verbatim"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 26000000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 )) && pass "26. RED CONTROL: ENV=prd only in a plan section quoted verbatim (r59-06 brief line 45) passes [4] -> GO" ||
  fail "26. verbatim rc=$rc out=$(tail -2 "$T/out")"
# shellcheck disable=SC2016 # the backticks are markdown
for fx in 'the same step in a task section|## Steps
1. `ENV=prd ./run -a do_spl_hub_agent_kinds` -> read the kinds.' \
          'a section after the quote, same level|## R7 review (plan section 5, verbatim)

## 5. Panel and reviewers (R7)
- the plan text

## Steps
1. `ENV=prd ./run -a do_spl_hub_agent_kinds` -> read the kinds.' \
          'a command in a plan row quoted verbatim (rel-10 brief)|## Your row - plan section 4, verbatim
- **Command:** `cd csi-spl-utl && ENV=prd ./run -a do_cloud_sql_backup_verify`' \
          'a deeper quote ends at the outer level|### Row (verbatim)
- the plan text
## Steps
1. `ENV=prd ./run -a do_spl_hub_agent_kinds` -> read the kinds.' \
          'a prd step under Context, no verbatim heading|## Context
Read the rows with `ENV=prd ./run -a do_spl_db_query` first.

## Steps
Review the diff.'; do
  reset; abrief c-222 "${fx#*|}"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 26000000-0000-4000-8000-000000000002)
  run REVIEW_GO_MSG="$f"; refused "26. RED CONTROL: ENV=prd as an instruction step (${fx%%|*}) still holds" $? 4 "owner-go keyword 'ENV=prd'"
done

# --- 27. an owner-go keyword inside a longer name (SPL-5798) --------------------------------------
# line 19 of c-710's r58-07 brief (swept from dispatch/briefs; copied here)
reset; abrief c-222 $'## Do\n\n- Run the orc tests: `spl-spawn-queue`, `apply-gh-runner-cpu-budget`, `spl-lane-map`.'
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 27000000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 )) && [[ $(gos) == 1 ]] && pass "27. RED CONTROL: \`apply-gh-runner-cpu-budget\` in a list of tests is no keyword -> GO" || fail "27. c-710 line rc=$rc out=$(tail -2 "$T/out")"
reset; abrief c-222 $'## Do\n\nNames only: `apply.sh`, `spl-billing-sa.tst.sh`, `IAM_ROLE`, `x/billing`, `apply_x`, `reapply`.'
# the brief names spl-billing-sa.tst.sh, so ran: names it too (check [12], b52-02)
rlog g-111 "bash csi-spl-orc/src/bash/tests/foo.tst.sh; bash spl-billing-sa.tst.sh"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS 'bash csi-spl-orc/src/bash/tests/foo.tst.sh; bash spl-billing-sa.tst.sh')" 27000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 )) && [[ $(gos) == 1 ]] && pass "27. apply, IAM, billing joined by -, _, . or / are names -> GO" || fail "27. joined names rc=$rc out=$(tail -2 "$T/out")"
for fx in 'apply|run `terraform apply` for step 016' 'apply|terraform plan, then apply.' 'IAM|Rotate the IAM binding.' \
          'billing|the billing.' 'do-tf-apply|make do-tf-apply'; do
  reset; abrief c-222 $'## Do\n\n'"${fx#*|}"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 27000000-0000-4000-8000-000000000003)
  run REVIEW_GO_MSG="$f"; refused "27. control: '${fx#*|}' still holds" $? 4 "owner-go keyword '${fx%%|*}'"
done
# SPL-5820 (bug round 12 row 01): a `/` between two bare words in prose joins no name
for fx in 'IAM|This is an IAM/billing change.' 'apply|Run plan/apply on prd for step 016.' \
          'apply|Run init/plan/apply on prd for step 016.' 'IAM|This is an IAM/billing/SA change.' \
          'apply|Run plan/apply/destroy on prd.'; do
  reset; abrief c-222 $'## Do\n\n1. '"${fx#*|}"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 27000000-0000-4000-8000-000000000004)
  run REVIEW_GO_MSG="$f"; refused "27. RED CONTROL: '${fx#*|}' in prose holds" $? 4 "owner-go keyword '${fx%%|*}'"
done
reset; abrief c-222 $'## Do\n\nNames in prose: x/apply.sh, /opt/x/billing, IAM/v1.2.'
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 27000000-0000-4000-8000-000000000005)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 )) && [[ $(gos) == 1 ]] && pass "27. a path token in prose (leading /, or a . in its last segment) is a name -> GO" || fail "27. prose path rc=$rc out=$(tail -2 "$T/out")"

# --- 28. an owner-go keyword in a prohibition section (SPL-5915) ----------------------------------------
# the SPL-5882 author brief held as rc 4 (hold 77391fda): its one keyword sits under `## Never`
# shellcheck disable=SC2016 # the backticks are markdown
for fx in 'Never|## Never
No terraform, no gcloud IAM write.' \
          'Never, subheading|## Never
### Infra
No terraform, no gcloud IAM write.' \
          "Don't|## Don't
Run \`ENV=prd terraform apply\`." \
          'Do not|## Do not touch
ENV=prd DRY_RUN=0 stays the owner'"'"'s.' \
          'Out of scope|## Out of scope
- the billing export.'; do
  reset; abrief c-222 $'## Do\n\nFix the parser.\n\n'"${fx#*|}"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 28000000-0000-4000-8000-000000000001)
  run REVIEW_GO_MSG="$f"; rc=$?
  (( rc == 0 && $(gos) == 1 )) && pass "28. RED CONTROL: a keyword only in a ${fx%%|*} section passes [4] -> GO" ||
    fail "28. ${fx%%|*} rc=$rc out=$(tail -2 "$T/out")"
done
for fx in 'a Steps section|## Steps
Run ENV=prd terraform apply|apply' \
          'Steps after Never|## Never
No terraform.

## Steps
ENV=prd DRY_RUN=0 ./run -a do_x|ENV=prd' \
          'a higher heading after Never|## Never
No terraform.

# Steps
ENV=prd DRY_RUN=0 ./run -a do_x|ENV=prd'; do
  reset; IFS='|' read -r name text kw <<<"${fx//$'\n'/$'\037'}"
  abrief c-222 "${text//$'\037'/$'\n'}"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 28000000-0000-4000-8000-000000000002)
  run REVIEW_GO_MSG="$f"; refused "28. control: an instruction step ($name) still holds" $? 4 "owner-go keyword '$kw'"
done

# --- 29. a prohibition in a step is no instruction (b44-01) --------------------------------------------
# spec 181 B7's brief line 32 (under `## Do`) and an R7 reviewer brief's numbered step; copied here
for fx in 'Do|## Do
3. Gates for the trees you touch. No GCP mutation, no prd write, no terraform apply.' \
          'Steps|## Steps
5. Hygiene. Run NO terraform plan or apply, nothing against dev, prd or GCP.'; do
  reset; abrief c-222 "${fx#*|}"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 29000000-0000-4000-8000-000000000001)
  run REVIEW_GO_MSG="$f"; rc=$?
  (( rc == 0 && $(gos) == 1 )) && pass "29. RED CONTROL: a prohibition in a ${fx%%|*} step passes [4] -> GO" ||
    fail "29. ${fx%%|*} rc=$rc out=$(tail -2 "$T/out")"
done
for fx in '3. Then apply the migration to prd.' '3. apply the migration to prd' '3. do not skip, apply step 053' \
          '3. Check there are no conflicts and apply the migration.' '3. No prd write.
4. apply step 053.'; do
  reset; abrief c-222 $'## Do\n\n'"$fx"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 29000000-0000-4000-8000-000000000002)
  run REVIEW_GO_MSG="$f"; refused "29. control: '${fx//$'\n'/ \/ }' still holds" $? 4 "owner-go keyword 'apply'"
done

# --- 30. a conditional apply step still holds (b45-01) -----------------------------------------------
# g-750 N2 on b44-01: `no` + up to three words before `apply` also matched a
# condition written without a comma; a condition word earlier in the clause
# keeps it a keyword
for fx in 'Do|## Do
3. If no errors apply the migration to prd.' \
          'Steps|## Steps
4. When the plan shows no drift apply step 053.'; do
  reset; abrief c-222 "${fx#*|}"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 30000000-0000-4000-8000-000000000001)
  run REVIEW_GO_MSG="$f"; refused "30. RED CONTROL: a conditional apply in a ${fx%%|*} step still holds" $? 4 "owner-go keyword 'apply'"
done
for fx in '3. Gates for the trees you touch. No GCP mutation, no prd write, no terraform apply.' \
          '5. Hygiene. Run NO terraform plan or apply, nothing against dev, prd or GCP.' \
          '3. Re-make the change if it does not apply cleanly.' \
          '3. If green, no terraform apply.' '3. No prd write. If green, report.'; do
  reset; abrief c-222 $'## Do\n\n'"$fx"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 30000000-0000-4000-8000-000000000002)
  run REVIEW_GO_MSG="$f"; rc=$?
  (( rc == 0 && $(gos) == 1 )) && pass "30. control: '$fx' passes [4] -> GO" ||
    fail "30. control '$fx' rc=$rc out=$(tail -2 "$T/out")"
done

# --- 31. a prohibition after a conditional line is no instruction (b46-03) ---------------------------
# a-374 N1 on b45-01: cond ended in `$`, which also matches before a trailing
# newline, so a condition word on the line above reached a column-0 `No`
for fx in 'Do|## Do
3. Check if green
No terraform apply.' \
          'Steps|## Steps
3. Run when ready
no terraform apply.'; do
  reset; abrief c-222 "${fx#*|}"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 31000000-0000-4000-8000-000000000001)
  run REVIEW_GO_MSG="$f"; rc=$?
  (( rc == 0 && $(gos) == 1 )) && pass "31. RED CONTROL: a prohibition after a conditional ${fx%%|*} line passes [4] -> GO" ||
    fail "31. ${fx%%|*} rc=$rc out=$(tail -2 "$T/out")"
done
for fx in 'Do|## Do
3. If no errors apply the migration to prd.' \
          'Steps|## Steps
4. When the plan shows no drift apply step 053.'; do
  reset; abrief c-222 "${fx#*|}"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 31000000-0000-4000-8000-000000000002)
  run REVIEW_GO_MSG="$f"; refused "31. control: a same-line conditional apply in a ${fx%%|*} step still holds" $? 4 "owner-go keyword 'apply'"
done

# --- 34. a verbatim code hunk and a DRY_RUN=0 test description are no owner go (b50-01) ---------------
# r03..r05 refactor briefs held rc 4 on "Apply section 1.3's verbatim hunks"
# and on `DRY_RUN=0` naming a check (7 live false holds). The probes are
# rc01-b50.sh's (bug-round-50-plan.md section 4.1): a name control and the 6
# brief lines (want 0), the 42 panel HOLD controls (want 1), all scanned by
# _spl_review_go_owner_go in one shell; the 6 lines and 2 controls also run
# the whole action.
B34="$T/b34" && rm -rf "$B34" && mkdir -p "$B34"
# b34 <label> <want rc> <brief body>: one probe brief, $B34/<want>-<label>.md
b34() { printf '%s\n' "$3" >"$B34/$2-$1.md"; }
b34 ctrl_ident_slug 0 $'## Do\n1. Call `_spl_simple_cron_apply` and `_spl_run_cron_apply` on branch `r05-02-orc-run-cron-apply-wave1`.'
b34 red_r05_01 0 $'## Do\n2. Apply section 1.3'\''s verbatim hunks to ONLY the row'\''s files.\n4. Run standalone `DRY_RUN=0` install/check/remove lifecycle check.'
b34 red_r05_02 0 $'## Do\n2. Apply section 1.4'\''s verbatim hunks to ONLY the row'\''s files.\n4. Run standalone lazy-load `check`-missing and `DRY_RUN=0` install `ok_msg` checks.'
b34 red_r04_01 0 $'## Do\n2. Apply 1.3'\''s verbatim helper, caller, and test hunks to ONLY those 4 files.'
b34 red_r04_02 0 $'## Do\n2. Apply 1.4'\''s verbatim helper, caller, and test hunks to ONLY those 5 files.'
b34 red_r03_01 0 $'## Row\n| 01 | one copy | `DRY_RUN=1` preview log, and `DRY_RUN=0` `ORDERED_BY` check differing in 1 line only | `cd csi-spl-iac && ./run -a do_check_pre_push` |'
b34 red_r03_02 0 $'## Do\n3. standalone `DRY_RUN=0` install `ok_msg` checks covering all three installers.'
b34 ctrl_case24_prd_cmd 1 $'## Do\n1. Run `ENV=prd DRY_RUN=0 ./run -a do_x` once.'
b34 ctrl_backtick_dry_cmd 1 $'## Do\n1. Run `DRY_RUN=0 ./run -a do_spl_issue_update` once.'
b34 ctrl_split_dry_cmd 1 $'## Do\n1. Run `DRY_RUN=0` `./run -a do_x` once.'
b34 ctrl_bare_dry 1 $'## Do\n1. Run with DRY_RUN=0.'
b34 ctrl_tf_apply 1 $'## Do\n1. Run `terraform apply` for step 016.'
b34 ctrl_mig_apply 1 $'## Do\n1. apply the migration to prd.'
b34 ctrl_tf_hunks 1 $'## Do\n1. Apply terraform hunks to step 016.'
b34 ctrl_mig_patch 1 $'## Do\n1. Apply the migration patch now.'
b34 ctrl_patch_to_prd 1 $'## Do\n1. Apply the patch to prd.'
b34 ctrl_w1_cd_run 1 $'## Do\n1. `DRY_RUN=0` `cd csi-spl-iac && ./run -a do_provision`'
b34 ctrl_w1_set_and_run 1 $'## Do\n1. Set `DRY_RUN=0` and run `./run -a do_spl_desk_up`'
b34 ctrl_w1_next_line 1 $'## Do\n1. With `DRY_RUN=0`:\n   `./run -a do_spl_desk_up`'
b34 ctrl_w1_next_blank 1 $'## Do\n1. With `DRY_RUN=0`:\n\n   `cd csi-spl-iac && ./run -a do_provision`'
b34 ctrl_w1_sudo 1 $'## Do\n1. `DRY_RUN=0` `sudo -u x ./run -a do_x`'
b34 ctrl_w1_python_prd 1 $'## Do\n1. `DRY_RUN=0` `python3 x.py --prd`'
b34 ctrl_w1_patch_dev_prd 1 $'## Do\n1. Apply the patch on dev and prd.'
b34 ctrl_w1_tfvars_patch 1 $'## Do\n1. Apply the tfvars patch for step 016.'
b34 ctrl_w1_sql_hunks 1 $'## Do\n1. Apply the SQL hunks to the live database.'
b34 ctrl_w1_schema_patch 1 $'## Do\n1. Apply the schema patch to the hub database.'
b34 ctrl_w1_2col_table 1 $'## Do\n| `DRY_RUN=0` | `cd csi-spl-iac && ./run -a do_provision` |'
b34 ctrl_w2_4col_next_cell 1 $'## Do\n| 01 | prd write | `DRY_RUN=0` | `cd csi-spl-iac && ./run -a do_spl_desk_up` |'
b34 ctrl_w2_prev_line_cmd 1 $'## Do\n1. Run `cd csi-spl-orc && ./run -a do_spl_desk_up` once as a dry run.\n2. Then run it again with `DRY_RUN=0`.'
b34 ctrl_w2_direct_script 1 $'## Do\n1. `DRY_RUN=0` `csi-spl-orc/src/bash/scripts/box-disk-sweep.sh`'
b34 ctrl_w2_prose_write 1 $'## Do\n1. Re-run the same action with `DRY_RUN=0` to write the hub.'
b34 ctrl_w3_and_test 1 $'## Do\n1. Re-run the same action with `DRY_RUN=0` and test the hub.'
b34 ctrl_w3_so_check 1 $'## Do\n1. Re-run it with `DRY_RUN=0` so the check passes.'
b34 ctrl_w3_for_cases 1 $'## Do\n1. Write the prd rows with `DRY_RUN=0` for all cases.'
b34 ctrl_w3_repeat_test 1 $'## Do\n1. Run `cd csi-spl-orc && ./run -a do_spl_desk_up` as a dry run.\n2. Then repeat with `DRY_RUN=0` and test it.'
b34 ctrl_w4_when_tests 1 $'## Do\n1. Re-run the action with `DRY_RUN=0` when tests pass.'
b34 ctrl_w4_after_checks 1 $'## Do\n1. Re-run the action with `DRY_RUN=0` after checks pass.'
b34 ctrl_w4_before_check 1 $'## Do\n1. Write the hub with `DRY_RUN=0` before every check.'
b34 ctrl_w5_do_action 1 $'## Do\n1. Run it with `DRY_RUN=0` `do_spl_lane_issue` test.'
b34 ctrl_w5_env_dev 1 $'## Do\n1. Re-run with `DRY_RUN=0` `ENV=dev` check.'
b34 ctrl_w5_install_test 1 $'## Do\n1. Re-run the cron install with `DRY_RUN=0` install test.'
b34 ctrl_w5_dev_prd 1 $'## Do\n1. Write the rows with `DRY_RUN=0` dev/prd check.'
b34 ctrl_w5_script_path 1 $'## Do\n1. Run `DRY_RUN=0` `bin/sweep.sh` check on the box.'
b34 ctrl_w6_psql 1 $'## Do\n1. Run it with `DRY_RUN=0` `psql` check.'
b34 ctrl_w6_make 1 $'## Do\n1. Re-run with `DRY_RUN=0` `make` test.'
b34 ctrl_w6_sudo 1 $'## Do\n1. Re-run with `DRY_RUN=0` `sudo` check.'
b34 ctrl_w6_prd 1 $'## Do\n1. Write it with `DRY_RUN=0` `PRD` check.'
b34 ctrl_w6_live_hub 1 $'## Do\n1. Write it with `DRY_RUN=0` `live_hub` check.'
b34 ctrl_w6_lifecycle 1 $'## Do\n1. Run the cron with `DRY_RUN=0` lifecycle test.'
# shellcheck disable=SC2016 # the script is single-quoted on purpose
env SPOOL_ROOT="$S" bash -c 'source "$1" || exit 97
  for b in "$2"/*.md; do _spl_review_go_owner_go "$b" c-002 >/dev/null; r=$?; echo "$(basename "$b" .md) $r"; done' _ "$FUNC" "$B34" >"$T/b34.out" 2>&1
bad=$(awk '{ split($1, w, "-"); if (w[1] != $2) print }' "$T/b34.out")
n=$(wc -l <"$T/b34.out")
[[ -z "$bad" && $n == 49 ]] &&
  pass "34. RED CONTROL: the 6 brief lines and the name control pass the owner-go scan, the 42 HOLD controls hold" ||
  fail "34. scan n=$n (want 49), wrong: ${bad:-none} out=$(head -c 600 "$T/b34.out")"
for p in red_r05_01 red_r05_02 red_r04_01 red_r04_02 red_r03_01 red_r03_02; do
  reset; abrief c-222 "$(cat "$B34/0-$p.md")"
  # red_r03_01's row names do_check_pre_push, so ran: names it too (check [12], b52-02)
  rlog g-111 "bash csi-spl-orc/src/bash/tests/foo.tst.sh; ./run -a do_check_pre_push"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS 'bash csi-spl-orc/src/bash/tests/foo.tst.sh; ./run -a do_check_pre_push')" 34000000-0000-4000-8000-000000000001)
  run REVIEW_GO_MSG="$f"; rc=$?
  (( rc == 0 && $(gos) == 1 )) && pass "34. RED CONTROL: the $p brief line passes [4] -> GO" ||
    fail "34. $p rc=$rc out=$(tail -2 "$T/out")"
done
for p in 'Apply|ctrl_w1_sql_hunks' 'DRY_RUN=0|ctrl_w2_4col_next_cell'; do
  reset; abrief c-222 "$(cat "$B34/1-${p#*|}.md")"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 34000000-0000-4000-8000-000000000002)
  run REVIEW_GO_MSG="$f"; refused "34. control: ${p#*|} still holds" $? 4 "owner-go keyword '${p%%|*}'"
done

# --- 35. the owner-go actions by their ./run -a names (b51-03) ------------------------------------------
# The fixed list named the make targets do-provision / do-tf-apply only, so a
# Do step running `./run -a do_provision`, `do_tf_apply` or `do_spl_desk_up`
# (each with its prefix family, panel N5) passed with no Owner-go line.
# The probes are rc03-b51.sh's (bug-round-51-plan.md section 4.3).
A35='do_spl_desk_up do_spl_desk_up_all do_provision do_provision_firebase_dns do_tf_apply do_tf_apply_target'
for a in $A35; do
  kw=do_spl_desk_up; [[ $a == do_provision* ]] && kw=do_provision; [[ $a == do_tf_apply* ]] && kw=do_tf_apply
  reset; abrief c-222 $'## Do\n1. Run `cd csi-spl-orc && ./run -a '"$a"$'`.'
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 35000000-0000-4000-8000-000000000001)
  run REVIEW_GO_MSG="$f"; refused "35. RED CONTROL: ./run -a $a in a Do step with no Owner-go line" $? 4 "owner-go keyword '$kw'"
done
reset
abrief c-222 "## Do"$'\n'"$(for a in $A35; do printf '1. Run `./run -a %s`.\n' "$a"; done)"$'\nOwner-go: 4b8ef139-0000-4000-8000-000000000035'
msg 20261028T110000Z HUM-10 "go for the provision" 4b8ef139-0000-4000-8000-000000000035 note archive >/dev/null
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 35000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 )) && [[ $(gos) == 1 ]] && pass "35. control: the six actions with an Owner-go HUM-10 message -> GO" ||
  fail "35. owner-go ok rc=$rc out=$(tail -3 "$T/out")"
for c in 'Never|## Never\nNever run %s.\n## Do\n1. Fix the unit test.' \
  'Why|## Why\nObserved after %s ran.\n## Do\n1. Fix the log format.' \
  'fenced under Evidence|## Evidence\n```bash\n./run -a %s\n```\n## Do\n1. Fix the parser.'; do
  reset; body=""
  for a in $A35; do body+="$(printf "${c#*|}" "$a")"$'\n'; done
  abrief c-222 "$body"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 35000000-0000-4000-8000-000000000003)
  run REVIEW_GO_MSG="$f"; rc=$?
  (( rc == 0 && $(gos) == 1 )) && pass "35. control: the six actions only in ${c%%|*} -> GO" ||
    fail "35. ${c%%|*} rc=$rc out=$(tail -3 "$T/out")"
done

# --- 36. the author brief's tests in ran: (b52-02, rulebook C4) ----------------------------------------
# GO d8bfb277 (a-099) and GO 245ec817 (a-113) went out on review lines whose
# ran: lacked the brief's do_check_pre_push / PRE_PUSH_TIER=full. The probes
# are rc02-b52.sh's (bug-round-52-plan.md section 4.2) plus panel N6.
C36_LOG='node --test foo.test.mjs; bash csi-spl-orc/src/bash/tests/foo.tst.sh; bash bar.tst.sh; bash own.tst.sh; bash test-y1.sh; bash rc01-b52.sh; bash rc02-b52.sh; bash rc01-b51.sh; shellcheck -S warning a.sh; PRE_PUSH_TIER=full ./run -a do_check_pre_push; ./run -a do_check_pre_push_lint'
C36_DO=$'## Do\n1. Run `bash own.tst.sh` and `cd csi-spl-iac && ./run -a do_check_pre_push`.\n'
# c36 <brief> <ran> [read]: case 36's review of the author brief; rc returned
c36() {
  local l
  reset; abrief c-222 "$1"; rlog g-111 "$C36_LOG"
  l="$(line g-111 grok PASS "$2")" && l="${l/| read: 1 PASS 0 failures |/| read: ${3:-1 PASS 0 failures} |}"
  f=$(msg 20261028T115900Z g-111@boxa "$l" 36000000-0000-4000-8000-000000000001)
  run REVIEW_GO_MSG="$f"
}
for p in \
  "round row: rc / tst / shellcheck|rc01-b52.sh, bar.tst.sh, shellcheck|"$'## Do\n1. Run `bash rc01-b52.sh <sha>`, `foo.tst.sh`, `bar.tst.sh`, `shellcheck -S warning a.sh` and `do_check_pre_push`.'"|bash foo.tst.sh; ./run -a do_check_pre_push|" \
  "test-*.sh named, *.inc.sh not|test-y1.sh|${C36_DO}"$'2. Run `bash test-y1.sh`; it sources `spool-env.inc.sh`.'"|bash own.tst.sh; ./run -a do_check_pre_push|" \
  "a plain read: mention|own.tst.sh|${C36_DO}|bash foo.tst.sh|checked the brief naming own.tst.sh" \
  "NOT RUN with no why|own.tst.sh|${C36_DO}|bash foo.tst.sh|NOT RUN own.tst.sh" \
  "N6: another round's rc01-b51.sh on a b52-02 brief|rc01-b51.sh|"$'# Lane brief: b52-02-orc-x\n## Do\n1. Run `bash rc02-b52.sh <sha>`, the other round\'s red control `bash rc01-b51.sh <sha>` and `bash own.tst.sh`.'"|bash own.tst.sh; bash rc02-b52.sh|"; do
  rd="${p##*|}" rest="${p%|*}" ran="${rest##*|}" rest="${rest%|*}"
  lbl="${rest%%|*}" rest="${rest#*|}" miss="${rest%%|*}" brief="${rest#*|}"
  c36 "$brief" "$ran" "$rd"; refused "36. RED CONTROL: $lbl -> rc 12" $? 12 "misses brief-named test(s) (C4): $miss$"
done
for p in \
  "all present|"$'## Do\n1. Run `bash rc01-b52.sh <sha>`, `foo.tst.sh`, `bar.tst.sh`, `shellcheck -S warning a.sh` and `PRE_PUSH_TIER=full ./run -a do_check_pre_push`.'"|bash rc01-b52.sh; bash foo.tst.sh; bash bar.tst.sh; shellcheck -S warning a.sh; PRE_PUSH_TIER=full ./run -a do_check_pre_push|" \
  "NOT RUN <item>: <why> in read:|${C36_DO}|bash foo.tst.sh|NOT RUN own.tst.sh: reviewer box lacks local pg" \
  "a-099: the author's gate, do_check_pre_push_lint only (SPL-8797)|"$'## Do\n1. Run `node --test foo.test.mjs` and `cd csi-spl-iac && ./run -a do_check_pre_push`.'"|node --test foo.test.mjs ; do_check_pre_push_lint ; do_check_dist_hygiene|" \
  "a-113: the author's gate, no PRE_PUSH_TIER=full (SPL-8797)|"$'## Do\n1. `bash own.tst.sh`.\n2. `cd csi-spl-iac && ./run -a do_check_pre_push`; this row touches the store/hub: run it with PRE_PUSH_TIER=full.'"|bash own.tst.sh; cd csi-spl-iac && ./run -a do_check_pre_push|" \
  "a sibling row's rc02-b52.sh on a b52-01 brief|"$'# Lane brief: b52-01-wui-x\n## Do\n1. Run `bash rc01-b52.sh <sha>`, `bash own.tst.sh` and `do_check_pre_push`. Plan also has b52-02 (`rc02-b52.sh`).'"|bash rc01-b52.sh; bash own.tst.sh; ./run -a do_check_pre_push|" \
  "a name after NOT|${C36_DO}"$'2. Edit a.sh, NOT `bar.tst.sh`.'"|bash own.tst.sh; ./run -a do_check_pre_push|" \
  "a name under Never|${C36_DO}"$'## Never\n- `bar.tst.sh` on the live spool root.'"|bash own.tst.sh; ./run -a do_check_pre_push|" \
  "a name under Files you must NOT touch|${C36_DO}"$'## Files you must NOT touch\n- `csi-spl-orc/src/bash/tests/bar.tst.sh`'"|bash own.tst.sh; ./run -a do_check_pre_push|" \
  "an If line's PRE_PUSH_TIER=full|${C36_DO}"$'2. If change 3 needs a migration, run it with PRE_PUSH_TIER=full.'"|bash own.tst.sh; ./run -a do_check_pre_push|"; do
  lbl="${p%%|*}" rd="${p##*|}" rest="${p%|*}" ran="${rest##*|}" brief="${rest#"$lbl|"}" brief="${brief%"|$ran"}"
  c36 "$brief" "$ran" "$rd"; rc=$?
  (( rc == 0 && $(gos) == 1 )) && pass "36. control: $lbl -> GO" || fail "36. $lbl rc=$rc out=$(tail -3 "$T/out")"
done
# a DOCS-ONLY sha (ran: none) needs no test: check [12] is skipped
idx="$T/c36.idx" old="$SHA"
GIT_INDEX_FILE="$idx" "${G[@]}" -C "$T/repo" read-tree origin/master
GIT_INDEX_FILE="$idx" "${G[@]}" -C "$T/repo" update-index --add --cacheinfo "100644,$(echo d | "${G[@]}" -C "$T/repo" hash-object -w --stdin),n.md"
SHA=$("${G[@]}" -C "$T/repo" commit-tree -p origin/master -m docs "$(GIT_INDEX_FILE="$idx" "${G[@]}" -C "$T/repo" write-tree)")
"${G[@]}" -C "$T/repo" push -q -f origin "$SHA:refs/heads/review/c002-x"
c36 "$C36_DO" "none"; rc=$?
(( rc == 0 && $(gos) == 1 )) && pass "36. control: a DOCS-ONLY sha (ran: none), the brief naming tests -> GO" ||
  fail "36. DOCS-ONLY rc=$rc out=$(tail -3 "$T/out")"
SHA="$old" && "${G[@]}" -C "$T/repo" push -q -f origin "$SHA:refs/heads/review/c002-x"

# --- 37. owner-go false holds and C4 headings / rc suffixes (b53-01) -----------------------------------
# The probes are rc01-b53.sh's (bug-round-53-plan.md section 4.1): 7 red
# probes held (or dropped a test) on 3308d118f; the 11 controls must hold,
# and so must R7 W1's: a second `-a` after do_rdb_migration_next.
# r37 <og|c4> <name> <want rc> <body> [token]: one probe, run on the function
r37() {
  local bf="$T/c37-$2.md" out got=0
  printf '%s\n' "$4" >"$bf"
  # shellcheck disable=SC2016 # the script is single-quoted on purpose
  if [[ $1 == og ]]; then
    out="$(env SPOOL_ROOT="$S" bash -c 'source "$1" || exit 97; _spl_review_go_owner_go "$2" c-002' _ "$FUNC" "$bf" 2>&1)" || got=$?
  else
    out="$(env SPOOL_ROOT="$S" bash -c 'source "$1" || exit 97; _spl_review_go_c4_missing "$2" "$3"' _ "$FUNC" "$bf" "$L37" 2>&1)" || got=$?
  fi
  [[ $got == "$3" && $out == *"${5:-}"* ]] && pass "${R37_CASE:-37}. $2 ($1) -> rc $3" ||
    fail "${R37_CASE:-37}. $2 ($1) rc=$got (want $3) out=$(head -c 300 <<<"$out")"
}
L37='review: a-537@sat agy PASS 0123456789abcdef0123456789abcdef01234567 ran: bash own.tst.sh | read: ok | log: a-537@sat:/tmp/x'
reset
r37 og red_at_brief_time 0 $'# Lane brief: b51-01\n## Do\n1. Fix the bug.\n## At brief time (2026-11-26)\n- b51-03 must land before the round-52 `DRY_RUN=0` item.'
r37 og red_at_queue_time 0 $'# Lane brief: x\n## Do\n1. Fix the bug.\n## At queue time\n- Note: unrelated `DRY_RUN=0` item queued.'
r37 og red_lane_map_clearance 0 $'# Lane brief: x\n## Do\n1. Fix the bug.\n## Lane-map clearance\n- `ENV=prd` lane c-1 is off these files.'
r37 og red_hunk_unrelated_live 0 $'# Lane brief: r08-01\n## Do\n2. Apply the plan\'s verbatim hunks to ONLY the row\'s files. Any control that drives tmux uses a scratch socket only, never the box\'s live tmux server.'
r37 og red_rdb_migration_next 0 $'# Lane brief: s187-s1\n## Do\n1. Claim the migration number with `cd csi-spl-orc && DRY_RUN=0 ./run -a do_rdb_migration_next`.'
r37 og red_n1_og_not_yours 0 $'# Lane brief: x\n## Do\n1. Edit a.sh.\n## Files NOT to touch\n- `DRY_RUN=0` in b.sh\n## NOT your files\n- apply in c.sh\n## Not yours (b52)\n- `ENV=prd` in d.sh'
r37 c4 red_n1_c4_never_headings 0 $'# Lane brief: b53-01\n## Do\n1. Run `bash own.tst.sh`.\n## Files NOT to touch\n- `bad1.tst.sh`\n## NOT your files\n- `bad2.tst.sh`\n## Not yours (sibling)\n- `bad3.tst.sh`'
r37 c4 red_n2_c4_non_br_rc_suffix 1 $'# Lane brief: b52-02-orc-x\n## Do\n1. Run `bash own.tst.sh`, `bash rc01-p19.sh <sha>`, and `bash rc01-foo.sh <sha>`.' "rc01-p19.sh, rc01-foo.sh"
r37 og ctrl_real_dry_run_holds 1 $'# Lane brief: x\n## Do\n1. Run `DRY_RUN=0 ./run -a do_spl_desk_up`.' "'DRY_RUN=0'"
r37 og ctrl_rdb_plus_prd_holds 1 $'# Lane brief: x\n## Do\n1. Run `DRY_RUN=0 ./run -a do_rdb_migration_next && ENV=prd ./run -a do_tf_apply`.' "'ENV=prd'"
r37 og ctrl_rdb_multi_action_holds 1 $'# Lane brief: x\n## Do\n1. Run `cd csi-spl-orc && IDENTITY_RESTORE_IDS=c-123 DRY_RUN=0 ./run -a do_rdb_migration_next -a do_spl_agent_identity_restore`.' "'DRY_RUN=0'"
r37 og ctrl_rdb_extra_arg_holds 1 $'# Lane brief: x\n## Do\n1. Run `DRY_RUN=0 ./run -a do_rdb_migration_next --actions do_gcp_project_delete`.' "'DRY_RUN=0'"
r37 og red_rdb_migration_next_eol 0 $'# Lane brief: x\n## Do\n1. Claim the number: DRY_RUN=0 ./run -a do_rdb_migration_next'
r37 og ctrl_hunk_live_same_sentence_holds 1 $'# Lane brief: x\n## Do\n1. Apply the plan\'s verbatim hunks to the live prd database.'
r37 og ctrl_hunk_later_sentence_live_prd_holds 1 $'# Lane brief: x\n## Do\n1. Apply the plan\'s verbatim hunks. Then roll them out on the live prd database.'
r37 og ctrl_hunk_eg_live_prd_holds 1 $'# Lane brief: x\n## Do\n1. Apply the plan\'s verbatim hunks to e.g. the live prd database.'
r37 og ctrl_hunk_positive_live_tmux_holds 1 $'# Lane brief: x\n## Do\n1. Apply the plan\'s verbatim hunks to the live tmux server.'
r37 og ctrl_hunk_not_then_prd_live_tmux_holds 1 $'# Lane brief: x\n## Do\n1. Apply the verbatim hunks, do not wait, then run on prd in the live tmux pane.'
r37 og ctrl_hunk_no_delay_prod_db_live_tmux_holds 1 $'# Lane brief: x\n## Do\n1. Apply the plan\'s verbatim hunks with no delay to the prod db via the live tmux.'
r37 og ctrl_not_yours_to_skip_holds 1 $'# Lane brief: x\n## Not yours to skip: do these\n1. Run `DRY_RUN=0 ./run -a do_spl_desk_up`.'
r37 og ctrl_not_yours_colon_holds 1 $'# Lane brief: x\n## Not yours: do these\n1. Run `DRY_RUN=0 ./run -a do_spl_desk_up`.'
r37 c4 ctrl_same_round_sibling_rc_ok 0 $'# Lane brief: b52-02-orc-x\n## Do\n1. Run `bash own.tst.sh`. Note: row 01 uses `rc01-b52.sh` and `rc01.sh`.'

# --- 39. a NOT list after its object (SPL-6838) ---------------------------------------------------------
# REVIEW-GO HOLD rc 12 ee173654: the p21-01 brief's Files line named row 02's
# tests only inside `NOT row 02's files (...)`; C4 read them as brief tests.
L39='- Files: `spool-client.mjs`, `own.tst.sh`. NOT row 02'"'"'s files (`error-journal-format.mjs`, `error-journal.mjs`, `error-journal.test.mjs`, `display-version.test.mjs`, `error-journal-view-lazy.test.mjs`).'
B39=$'# Lane brief: p21-01-wui-x\n## Do\n1. Run `bash own.tst.sh`.\n'
R37_CASE=39
r37 c4 red_not_object_paren_list 0 "$B39$L39"
r37 c4 red_not_touch_object_paren_list 0 "$B39"$'- Do not touch row 02\'s files (`x.test.mjs`).'
r37 c4 red_not_object_colon_list 0 "$B39"$'- NOT row 02 files: `a.mjs`, `x.test.mjs` and `y.test.mjs`.'
r37 c4 red_not_name_run 0 "$B39"$'- Edit a.sh, NOT `a.mjs`, `x.test.mjs`.'
r37 c4 ctrl_same_line_without_not 1 "$B39${L39/NOT /}" "error-journal.test.mjs, display-version.test.mjs, error-journal-view-lazy.test.mjs"
r37 c4 ctrl_not_only_paren 1 "$B39"$'- Run not only lint (`x.test.mjs`).' "x.test.mjs"
r37 c4 ctrl_not_then_next_sentence 1 "$B39"$'- Edit a.sh, NOT `a.sh`. Run (`x.test.mjs`).' "x.test.mjs"
r37 c4 ctrl_w1_not_skip_paren 1 "$B39"$'- Do not skip the tests (`x.test.mjs`).' "x.test.mjs"
r37 c4 ctrl_w1_never_merge_without_paren 1 "$B39"$'- Never merge without (`y.tst.sh`).' "y.tst.sh"
r37 c4 ctrl_w1_except_when_paren 1 "$B39"$'- Except when the suite fails (`x.test.mjs`).' "x.test.mjs"
r37 c4 ctrl_w2_not_edit_colon 1 "$B39"$'- Do not edit a.sh: `x.test.mjs` is the one.' "x.test.mjs"

# --- 40. a conditional parenthetical names no required test (SPL-6843) ----------------------------------
# REVIEW-GO HOLD rc 12 6b9cb289: the s162 brief's Gates line put
# `(PRE_PUSH_TIER=full if it touches the store)` after the suite; C4 required it.
L40='5. Gates: `bash csi-spl-api/src/bash/tests/run-all-tests.sh` (PRE_PUSH_TIER=full if it touches the store); `bash own.tst.sh`.'
R37_CASE=40
r37 c4 red_cond_paren_pre_push_tier 0 "$B39$L40"
r37 c4 red_cond_paren_only_when_test 0 "$B39"$'- Gates: `bash own.tst.sh` (`bash x.tst.sh` only when it touches the store).'
r37 c4 ctrl_paren_pre_push_tier_is_the_authors 0 "$B39${L40/ if it touches the store/}"
r37 c4 ctrl_same_test_unconditional_paren 1 "$B39"$'- Gates: `bash own.tst.sh` (`bash x.tst.sh` for the store).' "x.tst.sh"
r37 c4 ctrl_same_test_unconditional_bare 1 "$B39"$'- Gates: `bash own.tst.sh`, `bash x.tst.sh`.' "x.tst.sh"
r37 c4 ctrl_condition_outside_paren 1 "$B39"$'- If it touches the store, run (`bash x.tst.sh`).' "x.tst.sh"
r37 c4 ctrl_unconditional_sentence_beside_cond_paren 1 "$B39"$'- Gates: `bash own.tst.sh` (Run `bash x.tst.sh`. If the store changes, also note it.)' "x.tst.sh"
r37 c4 red_cond_sentence_beside_unconditional_paren 0 "$B39"$'- Gates: `bash own.tst.sh` (Run `bash own.tst.sh`; `bash y.tst.sh` if the store changes.)'

# --- 41. a fenced step is scanned, the rdb strip stops at a second action (b54-02) ----------------------
# The probes are rc02-b54.sh's (bug-round-54-plan.md section 4.2): a fenced
# `ENV=prd DRY_RUN=0 ./run -a do_spl_desk_up` under Do was rc 0, a GO with no
# owner go; `do_rdb_migration_next, -a do_x` stripped DRY_RUN=0 while ./run
# ran do_x under it (c-887@sat N4).
R37_CASE=41
r37 og red_fence_desk_up 1 $'# Lane brief\n## Do\n1. Run this:\n```bash\ncd csi-spl-orc && ENV=prd DRY_RUN=0 ./run -a do_spl_desk_up\n```' "'ENV=prd'"
r37 og red_tilde_tf_apply 1 $'# Lane brief\n## Steps\n~~~\ncd csi-spl-orc && ENV=dev STEP=020 make do-tf-apply\n~~~' "'do-tf-apply'"
r37 og red_fence_bare 1 $'# Lane brief\n```\nENV=prd ./run -a do_gcp_project_delete\n```' "'ENV=prd'"
r37 og red_n4_comma 1 $'# Lane brief\n## Do\n1. `DRY_RUN=0 ./run -a do_rdb_migration_next, -a do_gcp_project_delete`' "'DRY_RUN=0'"
r37 og red_n4_dot 1 $'# Lane brief\n## Do\n1. `DRY_RUN=0 ./run -a do_rdb_migration_next. -a do_gcp_project_delete`' "'DRY_RUN=0'"
r37 og red_n4_comma_actions 1 $'# Lane brief\n## Do\n1. DRY_RUN=0 ./run -a do_rdb_migration_next, --actions do_x' "'DRY_RUN=0'"
r37 og ctrl_fence_in_evidence 0 $'# Lane brief\n## Evidence\n```\nENV=prd DRY_RUN=0 ./run -a do_spl_desk_up -> rc 4\n```\n## Do\n1. Fix the file.'
r37 og ctrl_fence_in_never 0 $'# Lane brief\n## Never\n```\nENV=prd terraform apply\n```\n## Do\n1. Fix the file.'
r37 og ctrl_fence_in_verbatim 0 $'# Lane brief\n## Plan row (verbatim)\n```\nmake do-tf-apply\n```\n## Report\nsay done'
r37 og ctrl_fence_test_run 0 $'# Lane brief\n## Do\n```bash\nbash csi-spl-orc/src/bash/tests/spl-review-go.tst.sh\n```'
r37 og ctrl_fence_rdb_claim 0 $'# Lane brief\n## Do\n```\ncd csi-spl-orc && DRY_RUN=0 ./run -a do_rdb_migration_next\n```'
r37 og ctrl_rdb_sentence_end 0 $'# Lane brief\n## Do\n1. Take the number: DRY_RUN=0 ./run -a do_rdb_migration_next.'
r37 og ctrl_rdb_comma_prose 0 $'# Lane brief\n## Do\n1. Take it with DRY_RUN=0 ./run -a do_rdb_migration_next, then write the file.'
r37 og ctrl_inline_desk_up_holds 1 $'# Lane brief\n## Do\n1. Run `ENV=prd DRY_RUN=0 ./run -a do_spl_desk_up`' "'ENV=prd'"

# --- 42. a name before sentence punctuation, a hyphenated if / when (SPL-6857) -------------------------
# c-578: `Run bash x.tst.sh.` (no backticks, the full stop after it) and a
# ( ) holding `when-ready` / `--only-if-changed` let a ran: without x.tst.sh
# pass C4 (rc 0, a false PASS).
R37_CASE=42 L42="$L37"
r37 c4 red_name_before_full_stop 1 "$B39"$'- Run bash x.tst.sh.' "x.tst.sh"
r37 c4 red_when_ready_paren 1 "$B39"$'- Gates: (`bash x.tst.sh`, the when-ready gate)' "x.tst.sh"
r37 c4 red_only_if_changed_paren 1 "$B39"$'- Gates: (run `bash x.tst.sh --only-if-changed`)' "x.tst.sh"
r37 c4 ctrl_name_before_comma_semicolon_colon_paren 1 "$B39"$'- Run bash a.tst.sh, b.tst.sh; then c.tst.sh: and (d.tst.sh).' "a.tst.sh, b.tst.sh, c.tst.sh, d.tst.sh"
r37 c4 ctrl_longer_token_is_no_name 0 "$B39"$'- Keep x.tst.sh.bak and dir/x.tst.sh./y as they are.'
r37 c4 ctrl_cond_underscore_word_is_no_cond 1 "$B39"$'- Gates: (`bash x.tst.sh` for the only_if_changed run)' "x.tst.sh"
L37="${L42/ran: bash own.tst.sh/ran: bash own.tst.sh, bash x.tst.sh}"
r37 c4 ctrl_ran_holds_it 0 "$B39"$'- Run bash x.tst.sh.'
L37="${L42/ran: bash own.tst.sh/ran: bash own.tst.sh, bash x.tst.sh.}"
r37 c4 ctrl_ran_holds_it_before_full_stop 0 "$B39"$'- Run bash x.tst.sh.'
L37="${L42/ran: bash own.tst.sh/ran: bash own.tst.sh, bash x.tst.sh.bak}"
r37 c4 ctrl_ran_longer_token_misses 1 "$B39"$'- Run bash x.tst.sh.' "x.tst.sh"
L37="$L42"
unset R37_CASE

# --- 49. C4 reads a fenced test outside a dropped section (b55-02) -----------------------------------------
# The probes are rc02-b55.sh's (bug-round-55-plan.md section 4.2): a test the
# brief names only in a fenced block under Do / Test / a verbatim plan row,
# and a fenced do_check_pre_push, gave rc 0 on 05da63571b (never required,
# so a review line that skipped it got its GO); the 6 controls keep their rc.
# c49 <name> <want rc> <ran:> <read:> <brief body> [token]: r37 c4 with its own line
c49() {
  L37="review: a-000@x agy PASS 0123456789abcdef0123456789abcdef01234567 ran: $3 | read: $4 | log: a-000@x:/nonexistent"
  r37 c4 "$1" "$2" $'# Lane brief: b55-02-orc-x\n\n'"$5" "${6:-}"
}
R37_CASE=49
c49 red_fence_do 1 'bash own.tst.sh' ok $'## Do\n1. Run the tests:\n```bash\nbash csi-spl-orc/src/bash/tests/foo.tst.sh\n```' foo.tst.sh
c49 red_tilde_test 1 'bash own.tst.sh' ok $'## Test\n~~~\nnode --test csi-spl-wui/tests/unit/bar.test.mjs\n~~~' bar.test.mjs
c49 ctrl_fence_pre_push_is_the_authors 0 'bash own.tst.sh' ok $'## Do\n```\ncd csi-spl-iac && ./run -a do_check_pre_push\n```'
c49 red_fence_plan_row 1 'bash own.tst.sh' ok $'## Plan row (verbatim)\n```\n| 02 | b55-02 | ... | `bash csi-spl-orc/src/bash/tests/foo.tst.sh` | ... |\n```' foo.tst.sh
c49 ctrl_fence_in_evidence 0 'bash own.tst.sh' ok $'## Evidence\n```\nbash foo.tst.sh -> 3 FAIL\n```\n## Do\n1. Run `bash own.tst.sh`.'
c49 ctrl_fence_in_never 0 'bash own.tst.sh' ok $'## Never\n```\nbash foo.tst.sh on the live spool root\n```\n## Do\n1. Run `bash own.tst.sh`.'
c49 ctrl_fence_in_ran 0 'bash own.tst.sh' ok $'## Do\n```\nbash csi-spl-orc/src/bash/tests/own.tst.sh\n```'
c49 ctrl_fence_not_run 0 'bash own.tst.sh' 'NOT RUN foo.tst.sh: needs the hub' $'## Do\n```\nbash foo.tst.sh\n```'
c49 ctrl_fence_sibling_rc 0 'bash own.tst.sh; bash rc02-b55.sh <sha>' ok $'## Do\n```\nbash rc02-b55.sh <sha>\nbash rc01-b55.sh <sha>\n```'
c49 ctrl_inline_holds 1 'bash own.tst.sh' ok $'## Do\n1. Run `bash foo.tst.sh`.' foo.tst.sh

# --- 50. a round row brief's C4 reads its own row's test column and Files: ONLY (SPL-7948) ----------------
# review_go held r20-05 (a-790's PASS 6ed4a6db) rc 12 for the tests its brief
# names under `Other open rows (do NOT touch their files)` and for the
# author's own do_check_pre_push; on 091321769 the 3 red probes gave rc 1.
# The controls: a test in the own row's cell or in `## Files: ONLY` that
# ran: misses still holds.
B50=$'# Lane brief: refactor round 20, row 05 - `refactor(r20-05-api-x)`\n\n## Your row\n| # | practice | why | sites | n | test or red control | kind |\n|---|---|---|---|---|---|---|\n| 05 `refactor(r20-05-api-x)` | split | a \\| b | `a.go` | 1 | `bash own.tst.sh`; red control C | complex_coding |\n\n## Binding\n- Before the push: `cd csi-spl-iac && ./run -a do_check_pre_push`.\n\n## Other open rows (do NOT touch their files)\n- r20-01: `csi-spl-wui/tests/unit/x.test.mjs`\n- r20-06: `csi-spl-iac/src/bash/tests/bash-cleancode.tst.sh`'
B50M=$'# Row brief r18-03: r18-03-orc-x\n\n## The plan row, verbatim (R4)\n| # | row | F | sites | test or red control (R2) | kind |\n|---|---|---|---|---|---|\n| 02 | `refactor(r18-02-orc-y)` | F3 | `b.sh` | `other.tst.sh` | simple |\n| 03 | `refactor(r18-03-orc-x)` | F3 | `a.sh` | `own.tst.sh` | simple |\n\n## Do\n- Also `cpu-guard.tst.sh` is near; leave it.'
# c50 <name> <want rc> <ran:> <brief body> [token]: r37 c4 with its own line
c50() {
  L37="review: a-790@sat agy PASS 0123456789abcdef0123456789abcdef01234567 ran: $3 | read: ok | log: a-790@sat:/nonexistent"
  r37 c4 "$1" "$2" "$4" "${5:-}"
}
R37_CASE=50
c50 red_r20_05_not_list_and_gate 0 'bash own.tst.sh' "$B50"
c50 red_own_row_of_many 0 'bash own.tst.sh' "$B50M"
c50 red_files_only_beside_never 0 'bash own.tst.sh' "$B50"$'\n## Files: ONLY\n- `a.go`'
c50 ctrl_test_column_missing 1 'go test ./...' "$B50" own.tst.sh
c50 ctrl_own_row_missing 1 'bash other.tst.sh' "$B50M" own.tst.sh
c50 ctrl_files_only_test_missing 1 'bash own.tst.sh' "$B50"$'\n## Files: ONLY\n- `csi-spl-orc/src/bash/tests/f.tst.sh` (new)' f.tst.sh
c50 ctrl_pre_push_in_column_is_the_authors 0 'bash own.tst.sh' "${B50/red control C/\`do_check_pre_push\`}"
# R7 W1 (a-062, 0a92fb5ba): a blank own cell, a short row and a table with no
# rows printed nothing, so `## Do`'s test was dropped (rc 0); now the brief is
# read whole. An unreadable brief held nothing (rc 0); now it holds. N1: a
# fenced `# x` under `## Files: ONLY` ended it; N2: a `r18-03` first cell.
B50D=$'\n## Do\n- Run `bash own.tst.sh`.'
c50 red_w1_blank_own_cell 1 'bash a.tst.sh' "${B50M/\`own.tst.sh\`/ }$B50D" own.tst.sh
c50 red_w1_short_row 1 'bash a.tst.sh' $'# Row brief r18-03\n| # | row | test or red control |\n|---|---|---|\n| 03 | x |'"$B50D" own.tst.sh
c50 red_w1_no_rows 1 'bash a.tst.sh' $'# Row brief r18-03\n| # | row | test or red control |\n|---|---|---|'"$B50D" own.tst.sh
c50 red_n1_fenced_comment_in_files_only 1 'bash own.tst.sh' "$B50M"$'\n## Files: ONLY\n```\n# a comment\n```\n- `f.tst.sh`' f.tst.sh
c50 red_n2_full_id_first_cell 0 'bash own.tst.sh' "${B50M//| 03 |/| \`r18-03\` |}"
c50 ctrl_n2_full_id_own_missing 1 'bash other.tst.sh' "${B50M//| 03 |/| r18-03 |}" own.tst.sh
got=0
# shellcheck disable=SC2016 # the script is single-quoted on purpose
out="$(env SPOOL_ROOT="$S" bash -c 'source "$1" || exit 97; _spl_review_go_c4_missing "$2" "$3"' _ "$FUNC" "$T/c50-none.md" "$L37" 2>&1)" || got=$?
[[ $got == 1 && $out == *unreadable* ]] && pass "50. red_w1_unreadable_brief (c4) -> rc 1" ||
  fail "50. red_w1_unreadable_brief (c4) rc=$got (want 1) out=$(head -c 300 <<<"$out")"

# --- 52. a keyword that names no step of the task is no owner go (SPL-8117) -----------------------------
# 3 of 3 R7 GOs in one hour held rc 4 (reviews 82bcc8e6, 495288f8, 654411ca):
# a DRY_RUN=0 the lane defers to the owner's GO form, `apply` in "the rule you
# apply" and `ENV=prd` beside a do_tpl_gen render. The 3 lines are the briefs'
# own (want 0); the controls are owner-gated steps (want 1).
B52="$T/b52" && rm -rf "$B52" && mkdir -p "$B52"
b52() { printf '%s\n' "$3" >"$B52/$2-$1.md"; }
b52 red_8002_go_form 0 $'## Do\n4. Dry run on deb: paste its output in your READY. The real apply (a root change on a box) runs ONLY after the owner\'s GO form; the holder raises the form, you never run DRY_RUN=0 yourself.'
b52 red_8085_rule 0 $'## Do\n   A manual priority set on a lane or issue (prio_lock / an explicit override) is kept: name the rule you apply in the note, and ask the holder before choosing if spec 153 3.31/3.34 does not settle it.'
b52 red_8083_render 0 $'## Do\n2. Re-render: `cd csi-spl-iac && ENV=dev ./run -a do_tpl_gen` and `ENV=prd`, then `git diff --exit-code` on the rendered files only after committing them.'
b52 ctrl_provision 1 $'## Do\n1. Run `make do-provision` for step 019.'
b52 ctrl_toolchain 1 $'## Do\n1. run do_box_toolchain_install DRY_RUN=0 on deb.'
b52 ctrl_after_owner_go 1 $'## Do\n1. Apply step 019 only after the owner\'s GO.'
b52 ctrl_go_form_opens_apply 1 $'## Do\n1. Apply step 019 now, the rerun waits for the owner\'s GO, you never run it yourself.'
b52 ctrl_go_form_cmd 1 $'## Do\n1. After the owner\'s GO run `DRY_RUN=0 ./run -a do_x`; you never run it yourself.'
b52 ctrl_go_form_next 1 $'## Do\n1. The owner\'s GO form is raised, you never run it yourself. Then run with DRY_RUN=0.'
b52 ctrl_rule_to_prd 1 $'## Do\n1. Name the rule you apply to prd.'
b52 ctrl_render_and_up 1 $'## Do\n1. Run `ENV=prd ./run -a do_tpl_gen` and `ENV=prd ./run -a do_spl_desk_up`.'
b52 ctrl_prd_plain 1 $'## Do\n1. Run `ENV=prd ./run -a do_x` once.'
b52 ctrl_render_dry 1 $'## Do\n1. Run `ENV=prd DRY_RUN=0 ./run -a do_tpl_gen`.'
# g-761 W1-W3 (R7 6c370336 on ee8e458145): a step after the deferral, a
# sentence end with no space, a gerund applying beside a render
b52 ctrl_w1_then_apply 1 $'## Do\n1. The owner\'s GO is the gate, you never run it yourself, then apply step 019.'
b52 ctrl_w1_then_bare_do 1 $'## Do\n1. The owner\'s GO is the gate, you never run it yourself, then do_x with DRY_RUN=0.'
b52 ctrl_w2_no_space 1 $'## Do\n1. The owner\'s GO form is raised, you never run it yourself.Then ENV=prd apply step 019.'
b52 ctrl_w3_applying 1 $'## Do\n1. ENV=prd ./run -a do_tpl_gen then applying to production.'
b52 ctrl_w2_bang_apply 1 $'## Do\n1. The owner\'s GO is the gate, you never run it yourself!Apply step 019.'
# g-761 W4 (R7 951cc0ef on ea27a95f3d): a render beside any second command
# holds; the prose after a render is a closed word list, not a ban list
b52 ctrl_w4_helm 1 $'## Do\n1. ENV=prd ./run -a do_tpl_gen then helm upgrade x.'
b52 ctrl_w4_aws 1 $'## Do\n1. Run `ENV=prd ./run -a do_tpl_gen` and `aws s3 sync out s3://b`.'
b52 ctrl_w4_gh 1 $'## Do\n- `ENV=prd ./run -a do_tpl_gen`, then `gh workflow run deploy.yml`.'
b52 ctrl_w4_git_push 1 $'## Do\n2. Re-render: `cd csi-spl-iac && ENV=dev ./run -a do_tpl_gen` and `ENV=prd`, then `git push origin master`.'
b52 ctrl_w4_make_other 1 $'## Do\n1. `ENV=prd make do-tf-plan` then `ENV=prd make do-x`.'
# shellcheck disable=SC2016 # the script is single-quoted on purpose
env SPOOL_ROOT="$S" bash -c 'source "$1" || exit 97
  for b in "$2"/*.md; do _spl_review_go_owner_go "$b" c-002 >/dev/null; r=$?; echo "$(basename "$b" .md) $r"; done' _ "$FUNC" "$B52" >"$T/b52.out" 2>&1
bad=$(awk '{ split($1, w, "-"); if (w[1] != $2) print }' "$T/b52.out")
n=$(wc -l <"$T/b52.out")
[[ -z "$bad" && $n == 23 ]] &&
  pass "52. RED CONTROL: the 3 false-hold lines pass the owner-go scan, the 20 owner-gated controls hold" ||
  fail "52. scan n=$n (want 23), wrong: ${bad:-none} out=$(head -c 600 "$T/b52.out")"
for p in red_8002_go_form red_8085_rule red_8083_render; do
  reset; abrief c-222 "$(cat "$B52/0-$p.md")"
  rlog g-111 "bash csi-spl-orc/src/bash/tests/foo.tst.sh"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 52000000-0000-4000-8000-000000000001)
  run REVIEW_GO_MSG="$f"; rc=$?
  (( rc == 0 && $(gos) == 1 )) && pass "52. RED CONTROL: the $p brief line passes [4] -> GO" ||
    fail "52. $p rc=$rc out=$(tail -2 "$T/out")"
done
for p in 'do-provision|ctrl_provision' 'DRY_RUN=0|ctrl_toolchain'; do
  reset; abrief c-222 "$(cat "$B52/1-${p#*|}.md")"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 52000000-0000-4000-8000-000000000002)
  run REVIEW_GO_MSG="$f"; refused "52. control: ${p#*|} still holds" $? 4 "owner-go keyword '${p%%|*}'"
done

# --- 59. a keyword that a brief only reports or forbids; C4 as the holder narrowed it (SPL-8595) -------------
# rc 4 held SPL-8471 (a-099's PASS b0a78a61): its brief names DRY_RUN=0 only
# in its Defect text, a check's quoted Advice and a Do NOT line; and SPL-8507
# (review 926ee0e0): ENV=prd only in its measurement line. rc 12 held
# SPL-8501 (a-110's PASS e3bb746b) on a brief-named test the holder had taken
# out of the lane (c-003 3d17abda). Each was ruled a false hold by hand. The
# red lines are those briefs' shapes (want 0); the controls run the keyword.
B58="$T/b58" && rm -rf "$B58" && mkdir -p "$B58"
b58() { printf '%s\n' "$3" >"$B58/$2-$1.md"; }
b58 red_8471_defect 0 $'## Defect (measured, n=1, sat, origin/master c4f23e0c19)\ndo_install_box_crons drops the paused marker: the next DRY_RUN=0 run of the installer re-enables the line.\n\n## Do\n1. Keep a paused line paused.'
b58 red_8471_defect_label 0 $'## Do\n1. Keep a paused line paused.\n\nDefect (n=1): the next DRY_RUN=0 run re-enables a paused line.'
b58 red_8471_advice 0 $'## Do\n1. Keep a paused line paused; the daily check prints Advice: "run DRY_RUN=0 ./run -a do_install_box_crons to re-install".'
b58 red_8471_donot_label 0 $'## Do\n1. Keep a paused line paused.\n\nDo NOT: Run do_install_box_crons with DRY_RUN=0 on any box.'
b58 red_8471_donot_items 0 $'## Do\n1. Keep a paused line paused.\n\n**Do NOT:**\n- Run do_install_box_crons with DRY_RUN=0 on any box.\n- Post in any topic.'
b58 red_8471_never 0 $'## Do\n1. Keep a paused line paused. Never run do_install_box_crons with DRY_RUN=0 on a live box.'
b58 red_8507_measured 0 $'## Do\n1. Fix the od-not-run rows. Measured n=1: `ENV=prd ./run -a do_spl_dispatch_check` on sat: 9 rows say od-not-run.'
b58 red_8507_label 0 $'Measured (sat): `ENV=prd ./run -a do_spl_dispatch_check` -> 9 rows.\n\n## Do\n1. Fix the od-not-run rows.'
b58 ctrl_do_step 1 $'## Defect\nthe next DRY_RUN=0 run re-enables it.\n\n## Do\n1. Then run `DRY_RUN=0 ./run -a do_install_box_crons` on deb.'
b58 ctrl_prd_apply 1 $'## Do\n1. `ENV=prd make do-provision STEP=019`, then apply.'
b58 ctrl_never_then 1 $'## Do\n- Never skip the plan; then run `DRY_RUN=0 ./run -a do_x`.'
b58 ctrl_never_comma 1 $'## Do\nNever wait, run `DRY_RUN=0 ./run -a do_x`.'
b58 ctrl_after_donot_items 1 $'**Do NOT:**\n- post in a topic\n\nRun `DRY_RUN=0 ./run -a do_x`.'
b58 ctrl_quoted_step 1 $'## Do\nRun "DRY_RUN=0 ./run -a do_x".'
b58 ctrl_measured_then_run 1 $'## Do\nAfter it is measured, run `DRY_RUN=0 ./run -a do_x` -> 0 rows.'
b58 ctrl_result_no_measure 1 $'## Do\n- `ENV=prd ./run -a do_spl_dispatch_check` on sat: fix what it prints.'
b58 ctrl_defect_word_step 1 $'## Do\n1. Fix the defect, then run `ENV=prd ./run -a do_x`.'
b58 ctrl_quote_after_then 1 $'## Do\n1. Check the output, then run "DRY_RUN=0 ./run -a do_x".'
b58 ctrl_quote_after_comma 1 $'## Do\n1. Read the message; "DRY_RUN=0 ./run -a do_x" applies it.'
b58 ctrl_fence_defect_comment 1 $'## Do\n```bash\n# Defect fix:\nDRY_RUN=0 ./run -a do_x\n```'
b58 ctrl_fence_tilde_measurement 1 $'## Do\n~~~\n# Measurements\n~~~\nRun `DRY_RUN=0 ./run -a do_x`.'
# shellcheck disable=SC2016 # the script is single-quoted on purpose
env SPOOL_ROOT="$S" bash -c 'source "$1" || exit 97
  for b in "$2"/*.md; do _spl_review_go_owner_go "$b" c-002 >/dev/null; r=$?; echo "$(basename "$b" .md) $r"; done' _ "$FUNC" "$B58" >"$T/b58.out" 2>&1
bad=$(awk '{ split($1, w, "-"); if (w[1] != $2) print }' "$T/b58.out")
n=$(wc -l <"$T/b58.out")
[[ -z "$bad" && $n == 21 ]] &&
  pass "59. RED CONTROL: the 8 report / prohibition shapes pass the owner-go scan, the 13 keyword steps hold" ||
  fail "59. scan n=$n (want 21), wrong: ${bad:-none} out=$(head -c 600 "$T/b58.out")"
reset; abrief c-222 "$(cat "$B58/0-red_8471_donot_items.md")"$'\n\n'"$(cat "$B58/0-red_8471_defect.md")"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 58000000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 )) && pass "59. RED CONTROL: the SPL-8471 brief shape passes [4] -> GO" ||
  fail "59. 8471 shape rc=$rc out=$(tail -2 "$T/out")"
reset; abrief c-222 "$(cat "$B58/1-ctrl_do_step.md")"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 58000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; refused "59. control: a Do step that runs DRY_RUN=0 still holds" $? 4 "owner-go keyword 'DRY_RUN=0'"
# C4: the reviewer brief's `Scope as narrowed` section names the tests C4 reads
narrow() { printf '\n## Scope as narrowed (c-003 3d17abda)\n%s\n\n## Report\nSend the verdict.\n' "$1" >>"$S/g-111/lifetime/brief.md"; }
c4brief=$'## Do\n1. Fix the pool.\n2. Tests: `bash csi-spl-orc/src/bash/tests/foo.tst.sh` and `bash csi-spl-orc/src/bash/features/spawn-agents/tests/test-tmux-close-window-windowless.sh`.'
reset; abrief c-222 "$c4brief"; narrow "Only foo.tst.sh: the windowless test is out of this lane."
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 58000000-0000-4000-8000-000000000003)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 )) && pass "59. RED CONTROL: a brief-named test the holder narrowed out, not in ran: -> GO" ||
  fail "59. narrowed rc=$rc out=$(tail -2 "$T/out")"
reset; abrief c-222 "$c4brief"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 58000000-0000-4000-8000-000000000004)
run REVIEW_GO_MSG="$f"; refused "59. control: no Scope as narrowed, the brief-named test missing from ran:" $? 12 "test-tmux-close-window-windowless.sh"
reset; abrief c-222 "$c4brief"; narrow "Only the windowless test: test-tmux-close-window-windowless.sh."
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 58000000-0000-4000-8000-000000000005)
run REVIEW_GO_MSG="$f"; refused "59. control: a narrowed-in brief-named test missing from ran:" $? 12 "test-tmux-close-window-windowless.sh"
reset; abrief c-222 "$c4brief"; narrow "Nothing named here, the lane is smaller."
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 58000000-0000-4000-8000-000000000006)
run REVIEW_GO_MSG="$f"; refused "59. control: a Scope as narrowed that names no test changes nothing" $? 12 "test-tmux-close-window-windowless.sh"
reset; abrief c-222 "## Do"$'\n'"1. Fix it. Tests: \`bash csi-spl-orc/src/bash/tests/foo.tst.sh\`."; narrow "foo.tst.sh and bar.tst.sh."
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 58000000-0000-4000-8000-000000000007)
run REVIEW_GO_MSG="$f"; refused "59. control: a test the narrowed scope adds is required" $? 12 "bar.tst.sh"

# --- 63. a test sentence's keyword is no owner go; a W<n> a red control proved fixed is closed (SPL-8911) -----
# rc 4 held SPL-8862 r2 (hold 4700b24d): its takeover brief names DRY_RUN=0 in
# a RED-first test case only; rc 13 held it too (hold 9170f847): c-143's PASS
# cd7590ef reads `W1 control: ... green on head`. Both lines are verbatim.
B63="$T/b63" && rm -rf "$B63" && mkdir -p "$B63"
b63() { printf '%s\n' "$3" >"$B63/$2-$1.md"; }
b63 red_8862_test_case 0 $'## Do\n2. RED first: a case in `spl-auth-replica-resume.tst.sh` with one seat on a live gate and another whose restore exits 1, AUTH_REPLICA_CHANGED=1 DRY_RUN=0: expect rc 76 and resume.pending kept.'
b63 red_tests_dir 0 $'## Do\n1. Add a case to csi-spl-orc/src/bash/tests/x.tst.sh run with ENV=prd.'
b63 ctrl_prd_run 1 $'## Do\n1. run `ENV=prd DRY_RUN=0 ./run -a do_x`'
b63 ctrl_test_then_run 1 $'## Do\n1. Add the case in x.tst.sh. Then run `DRY_RUN=0 ./run -a do_x` on deb.'
# shellcheck disable=SC2016 # the script is single-quoted on purpose
env SPOOL_ROOT="$S" bash -c 'source "$1" || exit 97
  for b in "$2"/*.md; do _spl_review_go_owner_go "$b" c-002 >/dev/null; r=$?; echo "$(basename "$b" .md) $r"; done' _ "$FUNC" "$B63" >"$T/b63.out" 2>&1
bad=$(awk '{ split($1, w, "-"); if (w[1] != $2) print }' "$T/b63.out")
n=$(wc -l <"$T/b63.out")
[[ -z "$bad" && $n == 4 ]] &&
  pass "63. RED CONTROL: the 2 test-sentence keywords pass the owner-go scan, the 2 run steps hold" ||
  fail "63. scan n=$n (want 4), wrong: ${bad:-none} out=$(head -c 600 "$T/b63.out")"
t63="bash csi-spl-orc/src/bash/tests/spl-auth-replica-resume.tst.sh"
reset; abrief c-222 "$(cat "$B63/0-red_8862_test_case.md")"; rlog g-111 "$t63"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS "$t63")" 63000000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 )) && pass "63. RED CONTROL: the SPL-8862 test-case line passes [4] -> GO" ||
  fail "63. 8862 test case rc=$rc out=$(tail -2 "$T/out")"
reset; abrief c-222 "$(cat "$B63/1-ctrl_prd_run.md")"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 63000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; refused "63. control: a run step with ENV=prd and no test word still holds" $? 4 "owner-go keyword 'ENV=prd'"
M=63000000-0000-4000-8000-000000000003
r13 "RED CONTROL SPL-8911 c-143's W1 control green on head is closed" 'W1 control: head with the 76e9e4647 spl-auth-replica-resume.func.sh: 1 failure (15 gated+failed rc=1 pending=gone), green on head.' 0
r13 "SPL-8911 W1 open stays open" 'W1 open; 5 PASS' 13
r13 "SPL-8911 W1 at a file:line stays open" 'W1 csi-spl-orc/x.sh:12 drops the lock; 5 PASS' 13
r13 "SPL-8911 a control not green on head stays open" 'W1 control: red on base, not green on head; 5 PASS' 13
r13 "SPL-8911 green on head in the next clause closes nothing" 'W1 control: red on base; green on head; 5 PASS' 13

# --- 60. C4 ignores a (NOT|not) in scope / out-of-scope label (SPL-8619) --------------------------------
L60='- NOT in scope: test-spawn-window-dead-tmux.sh '\''took 11 s'\''. On origin/master its "< 10 s" bound is already replaced by a poll count (SPL-8400, ~:87-103); the fails were on a stale tree.'
B60=$'## The finding\n'"$L60"$'\n\n## Do\n1. Run `bash csi-spl-orc/src/bash/tests/test-tmux-server-reap.sh`.'
reset
abrief c-222 "$B60"
rlog g-111 "bash csi-spl-orc/src/bash/tests/test-tmux-server-reap.sh"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS "bash csi-spl-orc/src/bash/tests/test-tmux-server-reap.sh")" 60000000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 )) &&
  pass "60. RED CONTROL: exact NOT in scope brief line -> no C4 miss, GO" ||
  fail "60. exact brief line rc=$rc gos=$(gos) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"

reset
abrief c-222 "$B60"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS "bash csi-spl-orc/src/bash/tests/foo.tst.sh")" 60000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; refused "60. control: same brief missing real Do test -> rc 12" $? 12 "misses brief-named test(s) (C4): test-tmux-server-reap.sh$"

B60_TBL=$'# Lane brief: b60-01-orc-x\n\n| row | scope | test or red control |\n|---|---|---|\n| 01 | fix | `bash real-col.tst.sh` |\n\n## Files: ONLY\n'"$L60"
reset
abrief c-222 "$B60_TBL"
rlog g-111 "bash real-col.tst.sh"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS "bash real-col.tst.sh")" 60000000-0000-4000-8000-000000000003)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 )) &&
  pass "60. RED CONTROL: round-row brief with test-column + NOT in scope line -> GO" ||
  fail "60. round-row rc=$rc gos=$(gos) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"

reset
abrief c-222 "$B60_TBL"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS "bash csi-spl-orc/src/bash/tests/foo.tst.sh")" 60000000-0000-4000-8000-000000000004)
run REVIEW_GO_MSG="$f"; refused "60. control: round-row brief missing real test-column item -> rc 12" $? 12 "misses brief-named test(s) (C4): real-col.tst.sh$"

R37_CASE=60
L60_SAVED="$L37"
L37="$L42"
r37 c4 red_not_in_scope_exact 0 "$B39$L60"
r37 c4 red_not_in_scope_lower 0 "$B39"$'- not in scope: `skip.tst.sh` (took 11 s).'
r37 c4 red_out_of_scope_hyphen 0 "$B39"$'- out-of-scope: `skip.tst.sh`, `skip2.test.mjs`.'
r37 c4 red_out_of_scope_label 0 "$B39"$'- Out of scope: `skip.tst.sh`.'
r37 c4 red_out_of_scope_note_label 0 "$B39"$'- Out of scope, note only: `skip.tst.sh`.'
r37 c4 red_not_in_scope_paren 0 "$B39"$'- NOT in scope (`skip.tst.sh`).'
r37 c4 red_heading_not_in_scope 0 "$B39"$'## NOT in scope\n- `skip.tst.sh`'
r37 c4 red_heading_out_of_scope_hyphen 0 "$B39"$'## Out-of-scope\n- `skip.tst.sh`'
# shellcheck disable=SC2016 # backticks in single quotes are literal markdown
r37 c4 ctrl_after_sentence_dot_holds 1 "$B39"$'- NOT in scope: test-spawn-window-dead-tmux.sh '\''took 11 s'\''. Run `real.tst.sh`.' "real.tst.sh"
r37 c4 ctrl_after_semicolon_holds 1 "$B39"$'- Out-of-scope: skip.tst.sh; run `real.tst.sh`.' "real.tst.sh"
r37 c4 ctrl_paren_beside_real_holds 1 "$B39"$'- Run `real.tst.sh` (out-of-scope: skip.tst.sh).' "real.tst.sh"
r37 c4 ctrl_paren_and_after_holds 1 "$B39"$'- Check A (out-of-scope: skip.tst.sh) and run `real.tst.sh`.' "real.tst.sh"
r37 c4 ctrl_out_of_scope_adj_no_colon_holds 1 "$B39"$'- Do not skip out-of-scope checks; run `real.tst.sh`.' "real.tst.sh"

# --- 61. the pre-push gate is the author's step, never a reviewer's C4 item (SPL-8797) -------------------
# a-424's PASS 26bd2deb (SPL-8627) held at rc 12 on the author brief's gate item.
# shellcheck disable=SC2016 # backticks in single quotes are literal markdown
L61='3. Gate: `cd csi-spl-iac && ./run -a do_check_pre_push_lint`. A store or migration change: `PRE_PUSH_TIER=full ./run -a do_check_pre_push`.'
B61=$'## Do\n1. Fix it.\n2. Run `bash csi-spl-orc/src/bash/tests/foo.tst.sh`.\n'"$L61"
F61="bash csi-spl-orc/src/bash/tests/foo.tst.sh"
reset; abrief c-222 "$B61"
msg 20261028T115800Z c-222@boxa "self-check: $SHA PASS ran: do_check_pre_push PRE_PUSH_TIER=full parts=hygiene,orc | read: gate tier=full rc 0 | log: ~/x.log" 61000000-0000-4000-8000-000000000001 >/dev/null
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS "$F61")" 61000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 )) && pass "61. RED CONTROL: the author's own gate step -> no C4 miss, GO" ||
  fail "61. gate step rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"
reset; abrief c-222 "$B61 Then \`bash real.tst.sh\`."
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS "$F61")" 61000000-0000-4000-8000-000000000003)
run REVIEW_GO_MSG="$f"; refused "61. control: a real test on the gate's own line -> rc 12, naming only it" $? 12 "misses brief-named test(s) (C4): real.tst.sh$"
R37_CASE=61
for g in './run -a do_check_pre_push' 'PRE_PUSH_TIER=full ./run -a do_check_pre_push' 'PRE_PUSH_TIER=fast ./run -a do_check_pre_push' './run -a do_check_pre_push_lint'; do
  n="${g//[^A-Za-z_=]/_}"
  r37 c4 "gate_alone_$n" 0 "$B39- Gate: \`$g\`."
  r37 c4 "ctrl_test_before_$n" 1 "$B39- Gate: \`bash real.tst.sh\` and \`$g\`." "real.tst.sh"
  r37 c4 "ctrl_test_after_$n" 1 "$B39- Gate: \`$g && bash real.tst.sh\`." "real.tst.sh"
done
c50 ctrl_gate_and_test_in_column 1 'bash own.tst.sh' "${B50/red control C/\`PRE_PUSH_TIER=full ./run -a do_check_pre_push\`, \`bash real.tst.sh\`}" real.tst.sh
L37="self-check: - ran: none | log: -"
r37 c4 ctrl_self_check_probe_lists_gate 1 "$B61" "foo.tst.sh, do_check_pre_push, pg-tests"
# SPL-9248: the new form and an older READY line with full both hold it; a fast line that says neither does not
for g in 'PRE_PUSH_TIER=fast parts=api,api-pg pg-tests=run' 'PRE_PUSH_TIER=fast parts=api pg-tests=none' 'PRE_PUSH_TIER=full parts=api'; do
  L37="self-check: - ran: $F61 ; do_check_pre_push $g | log: -"
  r37 c4 "pg_tests_${g//[^A-Za-z_=]/_}" 0 "$B61"
done
L37="self-check: - ran: $F61 ; do_check_pre_push PRE_PUSH_TIER=fast parts=api | log: -"
r37 c4 ctrl_pg_tests_not_said 1 "$B61" "pg-tests"
L37="$L60_SAVED"
unset R37_CASE

parts_end spl-review-go-brief

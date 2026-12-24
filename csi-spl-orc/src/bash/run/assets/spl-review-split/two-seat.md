
## Two-seat review (SPL-8408)

Owner HUM-10, 2026-12-18: PRIO-01 changes and changes over ~300 lines get
two cross-vendor R7 seats at once, and the work is split. This change:
{{WHY}}.

- Your half: **{{HALF}}**. The other seat's half: {{OTHER_HALF}}, placed as
  `{{OTHER_SLUG}}`. Do only your half; a defect you see in the other half is
  a NOTE to the dispatch holder, never your FAIL.
- CODE: read and judge the code of merge-base(origin/master, {{SHA}})..{{SHA}}
  within the issue's scope: correctness, the scope, the docs, the commit
  rules. `ran:` names at least one test you ran on head (the review line
  check refuses a `ran:` with none); each other test the author brief names
  goes in `read:` as `NOT RUN <test>: TESTS half, {{OTHER_SLUG}}`. On a web
  UI change do the same for each e2e file the line check selects, by its path
  (`NOT RUN tests/e2e/<file>: TESTS half, {{OTHER_SLUG}}`).
- TESTS: run on the box the tests the change adds or touches, each red
  control twice (red on origin/master, green on head), and every e2e file the
  line check selects (the GO waits for that run). The module suites of the
  touched files and the database suite come from CI on {{SHA}}, per
  "Whole test sets" above; a brief-named test you did not run goes in `read:`
  as `NOT RUN <test>: CI <run id> job <job id>`. Judge whether the tests
  cover the change. `read:` gives each run's counts.
- The GO: each seat sends its own R7 line. GO when one seat's PASS stands
  and the other seat's line is in and is no FAIL; a FAIL from either seat
  sends the change back; one PASS while the other seat has not reported
  waits (`do_spl_review_go`, check [10]).
- Both seats are fresh and single-use (SPL-8240).

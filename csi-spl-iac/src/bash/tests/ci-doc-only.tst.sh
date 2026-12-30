#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Per-part selection in workflow 10 (owner, t1 f67e3656, msg 52474112, CI
# action 1; spec 133 seat C), grown from the express docs lane (owner, t1
# a477c187, msgs 50a349f4 + 31e00aee). Three halves:
#   1. the classifier csi-spl-orc/src/bash/scripts/ci-doc-only.sh on a
#      throwaway repo, docs-only (parts= empty) vs code: doc-only, mixed, a .md
#      under csi-spl-wui/ and under .github/, a renamed .md, a .md renamed to
#      code, a deleted .md, AGENTS_WORKFLOW.md (orc), an empty diff, a merge, a force-push base, an
#      all-zero base, an unreadable base -> each verdict asserted. Everything
#      it cannot prove is parts=all (the full gate).
#   2. the part map: a one-part push names that part's jobs and its readers
#      only (a wui push never names hub, an api push never names wui), a file
#      on the wui list adds wui, the shared infra and an unmapped path are
#      parts=all; and --select: each part from its OWN last green run (a red
#      hub does not hold back a wui skip), a failed or skipped job is no base,
#      no base or an empty list runs the part.
#   3. the wiring in .github/workflows/10_ci-quality.yml: the classify job
#      fails safe (a classifier error runs every part), takes its bases from
#      finished runs, never github.event.before (a superseded pending run's
#      code push was never gated), every code job skips ONLY on its own
#      run_<part> == 'false', and the jobs that must keep running for a doc
#      (distribution-hygiene, no-ysg-box-ref, pr-sec-scan) do not depend on it.
# CONTROLS: a copy of wf 10 with hub-suite's condition removed, one with
# wui-e2e keyed on the hub part, one with distribution-hygiene gated on
# classify, and one diffing from github.event.before are all red.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_PREFIX
CLS="$APP_ROOT/csi-spl-orc/src/bash/scripts/ci-doc-only.sh"
W10="${W10:-$APP_ROOT/.github/workflows/10_ci-quality.yml}"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0
command -v yq >/dev/null || { echo "FAIL: yq is required"; exit 1; }
[[ -f "$CLS" ]] || { echo "FAIL: no $CLS"; exit 1; }

R="$T/repo"
g() { git -C "$R" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false "$@"; }
put() { mkdir -p "$R/$(dirname "$1")"; echo "$2" >"$R/$1"; }
commit() { g add -A >/dev/null && g commit -q --allow-empty -m "$1" && g rev-parse HEAD; }
cls() { (cd "$R" && CI_WUI_EXTERNAL="${WUI_EXT-}" bash "$CLS" "$@" 2>/dev/null); }
expect_parts() {  # <want parts line> <label> <base> <head>
  local got; got=$(cls "$3" "$4")
  [[ "$got" == "$1" ]] && pass "$2 -> $got" || fail "$2: want '$1', got '$got'"
}

git init -q -b master "$R"
put README.md a; put csi-spl-doc/x.md a; put csi-spl-api/main.go a
put csi-spl-wui/README.md a; put .github/workflows/README.md a
base=$(commit base)

put csi-spl-doc/x.md b; put README.md b; h=$(commit doc)
expect_parts parts= "two .md outside wui/.github"          "$base" "$h"
g reset -q --hard "$base"
put csi-spl-doc/x.md c; put csi-spl-api/main.go c; h=$(commit mixed)
expect_parts "parts=hub iac orc" "mixed .md + .go"   "$base" "$h"
g reset -q --hard "$base"
put csi-spl-wui/README.md c; h=$(commit wui)
expect_parts "parts=iac orc wui" ".md under csi-spl-wui/" "$base" "$h"
g reset -q --hard "$base"
put .github/workflows/README.md c; h=$(commit gh)
expect_parts parts=all ".md under .github/"          "$base" "$h"
g reset -q --hard "$base"
g mv csi-spl-doc/x.md csi-spl-doc/y.md; h=$(commit ren)
expect_parts parts= "renamed .md -> .md"                   "$base" "$h"
g reset -q --hard "$base"
g mv csi-spl-doc/x.md csi-spl-doc/x.sh; h=$(commit ren2)
expect_parts "parts=iac orc" "renamed .md -> .sh (doc, not .md)" "$base" "$h"
g reset -q --hard "$base"
g mv csi-spl-doc/x.md csi-spl-wui/x.md; h=$(commit ren3)
expect_parts "parts=iac orc wui" "renamed .md into csi-spl-wui/" "$base" "$h"
g reset -q --hard "$base"
g rm -q csi-spl-doc/x.md; h=$(commit del)
expect_parts parts= "deleted .md"                          "$base" "$h"
g reset -q --hard "$base"
put csi-spl-doc/doc/md/AGENTS_WORKFLOW.md b; h=$(commit agents-workflow)
expect_parts parts=orc "AGENTS_WORKFLOW.md (generated, spec 211)" "$base" "$h"
g reset -q --hard "$base"
h=$(commit empty)
expect_parts parts=all "empty diff"                  "$base" "$h"

# a merge in the range, though every path is a .md
g reset -q --hard "$base"
g checkout -q -b side; put csi-spl-doc/s.md s; commit side >/dev/null
g checkout -q master; put csi-spl-doc/m.md m; commit main >/dev/null
g merge -q --no-ff -m merge side >/dev/null 2>&1; h=$(g rev-parse HEAD)
expect_parts parts=all "merge commit (.md only)"              "$base" "$h"

# a force-push: the old tip is not an ancestor of the new one
g reset -q --hard "$base"; put csi-spl-doc/x.md old; old=$(commit old)
g reset -q --hard "$base"; put csi-spl-doc/x.md new; h=$(commit new)
expect_parts parts=all "force-push base not an ancestor"      "$old" "$h"
expect_parts parts=all "all-zero base (new branch)"           "0000000000000000000000000000000000000000" "$h"
expect_parts parts=all "empty base"                           "" "$h"
expect_parts parts=all "unreadable base"                      "1234567890abcdef1234567890abcdef12345678" "$h"
expect_parts parts=all "empty head"                           "$base" ""

# --- 2. the part map and the per-part base ------------------------------------
g reset -q --hard "$base"
put csi-spl-wui/src/a.ts a; put csi-spl-orc/src/bash/run/x.func.sh a; put csi-spl-iac/src/bash/run/y.func.sh a
put csi-spl-rdb/src/sql/0001_a.sql a; put csi-spl-doc/blog/posts/p.md a; put csi-spl-doc/doc/help/h.md a
put csi-spl-doc/specs/x/c.json a; put csi-spl-cnf/csi-spl/dev.env.yaml a; put csi-spl-orc/lib/bash/l.sh a
put csi-spl-orc/src/bash/scripts/gate-fail-fast.sh a; put csi-spl-orc/src/bash/tests/run-all-tests.sh a
put csi-spl-api/src/go/go.mod a; put csi-spl-wui/pnpm-lock.yaml a; put csi-spl-iac/run a; put Makefile a
put csi-spl-orc/src/bash/scripts/wui-e2e-mock-serve.sh a; put csi-spl-orc/src/bash/features/f/lib/x.inc.sh a
put csi-spl-iac/src/bash/run/check-pre-push.func.sh a
put csi-spl-polyglot/src/a.ts a; put csi-spl-polyglot/package.json a
base2=$(commit base2)
one() {  # <want> <label> <path> - a push that changes only <path>
  g reset -q --hard "$base2"; echo b >>"$R/$3"; local h; h=$(commit "$2")
  expect_parts "$1" "$2" "$base2" "$h"
}
one "parts=iac orc wui"     "wui source only (no hub, no cnf)"          csi-spl-wui/src/a.ts
one "parts=iac polyglot"    "only csi-spl-polyglot changed = the polyglot job runs (no wui)" csi-spl-polyglot/src/a.ts
one "parts=iac polyglot"    "the polyglot app's own package.json"        csi-spl-polyglot/package.json
one "parts=hub iac orc"     "api source only (no wui)"                   csi-spl-api/main.go
one "parts=hub iac orc"     "rdb migration = the hub part"               csi-spl-rdb/src/sql/0001_a.sql
one "parts=cnf hub iac orc" "orc action only (no wui)"                   csi-spl-orc/src/bash/run/x.func.sh
one "parts=cnf iac orc"     "iac action only (no hub, no wui)"           csi-spl-iac/src/bash/run/y.func.sh
one "parts=iac orc"         "a non-.md doc file"                         csi-spl-doc/specs/x/c.json
one "parts=wui"             "a blog post .md (the wui build reads it)"   csi-spl-doc/blog/posts/p.md
one "parts=cnf hub iac orc wui" "an orc script the e2e job runs"         csi-spl-orc/src/bash/scripts/wui-e2e-mock-serve.sh
one "parts=cnf hub iac orc" "a feature's own lib/ is the orc part, not the full gate" csi-spl-orc/src/bash/features/f/lib/x.inc.sh
one "parts=cnf iac orc wui" "the pre-push gate (the wui list source) is iac + wui, not the full gate" csi-spl-iac/src/bash/run/check-pre-push.func.sh
WUI_EXT="csi-spl-doc/doc/help"
one "parts=wui"             "a help .md on the wui list"                 csi-spl-doc/doc/help/h.md
WUI_EXT="csi-spl-api/*.go"
one "parts=hub iac orc wui" "an api file on the wui list (glob)"         csi-spl-api/main.go
WUI_EXT=""
for f in csi-spl-cnf/csi-spl/dev.env.yaml csi-spl-orc/lib/bash/l.sh csi-spl-orc/src/bash/scripts/gate-fail-fast.sh \
         csi-spl-orc/src/bash/tests/run-all-tests.sh csi-spl-api/src/go/go.mod csi-spl-wui/pnpm-lock.yaml \
         csi-spl-iac/run Makefile; do
  one parts=all "full gate: $f" "$f"
done
# SPL-8313: the file-type map, only with CI_PARTS_BY_TYPE=1 (off above = today)
export CI_PARTS_BY_TYPE=1
mkdir -p "$R/csi-spl-orc/src/python" "$R/csi-spl-iac/src/terraform/010-x"
one "parts=cnf hub iac orc" "typed: a cnf yaml (no wui, no e2e)"         csi-spl-cnf/csi-spl/dev.env.yaml
one "parts=iac orc"         "typed: an orc .py (no cnf, no hub)"          csi-spl-orc/src/python/x.py
one "parts=iac orc"         "typed: a step .tf (no cnf)"                  csi-spl-iac/src/terraform/010-x/main.tf
one "parts=iac"             "typed: a workflow other than wf 10"          .github/workflows/20_x.yml
one parts=all               "typed: wf 10 itself stays the full gate"     .github/workflows/10_ci-quality.yml
one parts=all               "typed: a .github action stays the full gate" .github/actions/a/action.yml
one "parts=cnf hub iac orc" "typed: an orc .sh is unchanged"              csi-spl-orc/src/bash/run/x.func.sh
WUI_EXT="csi-spl-cnf/csi-spl/dev.env.yaml"
one "parts=cnf hub iac orc wui" "typed: a cnf yaml on the wui list adds wui" csi-spl-cnf/csi-spl/dev.env.yaml
WUI_EXT=""
unset CI_PARTS_BY_TYPE

# --select: <run> TAB <sha> TAB <job> TAB <conclusion>, newest run first
g reset -q --hard "$base2"; s0=$base2
echo b >>"$R/csi-spl-api/main.go"; s1=$(commit hub-change)
echo b >>"$R/csi-spl-doc/x.md";    s2=$(commit doc)
echo b >>"$R/csi-spl-wui/src/a.ts"; s3=$(commit wui-change)
JOBS="$T/jobs.tsv"
printf '%s\n' \
  "30	$s1	hub: suite	failure" "30	$s1	wui: unit	success" "30	$s1	wui: e2e 1/3	success" \
  "30	$s1	iac: suite	success" "30	$s1	orc: hermetic 1/2	success" "30	$s1	orc: features	success" \
  "30	$s1	cnf: validator	success" "30	$s1	polyglot: unit	success" "30	$s1	distribution-hygiene sweep	success" \
  "20	$s0	hub: suite	success" "20	$s0	wui: unit	success" "20	$s0	cnf: validator	skipped" \
  >"$JOBS"
sel() { (cd "$R" && CI_WUI_EXTERNAL="" bash "$CLS" --select "$1" "$2" 2>/dev/null) | paste -sd' ' -; }
want="run_cnf=false run_hub=true run_iac=false run_orc=false run_polyglot=false run_wui=false"
got=$(sel "$s2" "$JOBS")
[[ "$got" == "$want" ]] && pass "select at s2 (a doc push): red hub runs (base s0), green parts skip from their own base s1" \
  || fail "select at s2: want '$want', got '$got'"
want="run_cnf=false run_hub=true run_iac=true run_orc=true run_polyglot=false run_wui=true"
got=$(sel "$s3" "$JOBS")
[[ "$got" == "$want" ]] && pass "select at s3 (a wui change): wui, iac, orc and the red hub run; cnf skips" \
  || fail "select at s3: want '$want', got '$got'"
printf '%s\n' "40	$s3	hub: suite	success" "40	$s3	wui: e2e 2/3	success" "40	$s3	cnf: validator	success" "40	$s3	polyglot: unit	success" \
  "40	$s3	iac: suite	success" "40	$s3	orc: features	success" >"$T/j2.tsv"
g reset -q --hard "$s3"; echo b >>"$R/csi-spl-wui/src/a.ts"; s4=$(commit wui-again)
want="run_cnf=false run_hub=false run_iac=true run_orc=true run_polyglot=false run_wui=true"
got=$(sel "$s4" "$T/j2.tsv")
[[ "$got" == "$want" ]] && pass "select: a wui-only push skips hub and cnf" || fail "select wui-only: want '$want', got '$got'"
printf '%s\n' "50	$s1	wui: e2e 1/3	success" "50	$s1	wui: e2e 2/3	cancelled" "50	$s1	cnf: validator	skipped" >"$T/j3.tsv"
[[ "$(sel "$s2" "$T/j3.tsv")" == *run_cnf=true*run_wui=true* ]] && pass "select: a cancelled shard or a skipped job = no green base for its part" \
  || fail "select: a cancelled shard or a skipped job counted as green: $(sel "$s2" "$T/j3.tsv")"
want="run_cnf=true run_hub=true run_iac=true run_orc=true run_polyglot=true run_wui=true"
[[ "$(sel "$s3" "$T/none.tsv")" == "$want" ]] && pass "select: no job list -> every part runs" || fail "select: no list did not run all"
printf '%s\n' "60	1234567890abcdef1234567890abcdef12345678	hub: suite	success" >"$T/j4.tsv"
[[ "$(sel "$s3" "$T/j4.tsv")" == *run_hub=true* ]] && pass "select: an unreadable base -> the part runs" || fail "select: unreadable base skipped"

# SPL-9525: the hub Postgres gate skipped RIGHTLY (no store, auth or rdb path
# since its last pass, SPL-9085) does not cost the hub its base. p0: the full
# hub green; h1: a hub change outside the store, its run green with the
# Postgres job skipped; d2: documents only -> hub skips. A store change in
# the range, a cancelled hub job, a run with only the skipped Postgres row,
# or a hub change after the documents -> hub runs.
PG="hub: Postgres gate, pg coverage floor"
g reset -q --hard "$s4"; p0=$s4
hubrows() {  # <run> <sha> <suite conclusion> <pg conclusion>
  printf '%s\n' "$1	$2	hub: gofmt, go vet, go test, smoke, GCS gate	$3" "$1	$2	hub: live tests	success" "$1	$2	$PG	$4"
}
echo c >>"$R/csi-spl-api/main.go"; h1=$(commit hub-not-store)
echo c >>"$R/csi-spl-doc/x.md";    d2=$(commit doc-only)
{ hubrows 110 "$h1" success skipped; hubrows 100 "$p0" success success; } >"$T/p1.tsv"
[[ "$(sel "$d2" "$T/p1.tsv")" == *run_hub=false* ]] && pass "select (SPL-9525): hub green, Postgres rightly skipped, then a doc push -> hub skips" \
  || fail "select (SPL-9525): a rightly skipped Postgres job cost the hub its base: $(sel "$d2" "$T/p1.tsv")"
{ hubrows 110 "$h1" cancelled skipped; hubrows 100 "$p0" success success; } >"$T/p2.tsv"
[[ "$(sel "$d2" "$T/p2.tsv")" == *run_hub=true* ]] && pass "select (SPL-9525): a cancelled hub job beside a skipped Postgres job is no base -> hub runs" \
  || fail "select (SPL-9525): a cancelled hub job counted as a base: $(sel "$d2" "$T/p2.tsv")"
{ printf '%s\n' "110	$h1	$PG	skipped"; hubrows 100 "$p0" success success; } >"$T/p3.tsv"
[[ "$(sel "$d2" "$T/p3.tsv")" == *run_hub=true* ]] && pass "select (SPL-9525): a run whose only hub row is the skipped Postgres job is no base -> hub runs" \
  || fail "select (SPL-9525): a lone skipped Postgres row counted as a base: $(sel "$d2" "$T/p3.tsv")"
echo c >>"$R/csi-spl-api/main.go"; h3=$(commit hub-after-docs)
{ hubrows 120 "$d2" success skipped; hubrows 110 "$h1" success skipped; hubrows 100 "$p0" success success; } >"$T/p4.tsv"
[[ "$(sel "$h3" "$T/p4.tsv")" == *run_hub=true* ]] && pass "select (SPL-9525): a hub change after two pushes that skipped Postgres -> hub runs" \
  || fail "select (SPL-9525): a hub change after the skips was skipped: $(sel "$h3" "$T/p4.tsv")"
g reset -q --hard "$p0"
put csi-spl-api/src/go/spool-hub-api/internal/store/s.go a; h5=$(commit store-change)
echo c >>"$R/csi-spl-doc/x.md"; d6=$(commit doc-after-store)
{ hubrows 130 "$h5" success skipped; hubrows 100 "$p0" success success; } >"$T/p5.tsv"
[[ "$(sel "$d6" "$T/p5.tsv")" == *run_hub=true* ]] && pass "select (SPL-9525): Postgres skipped with a store change in its range (a wrong skip) -> hub runs" \
  || fail "select (SPL-9525): a wrongly skipped Postgres job counted as a base: $(sel "$d6" "$T/p5.tsv")"
[[ "$(cd "$R" && CI_HUB_PG_NEED=/nonexistent bash "$CLS" --select "$d2" "$T/p1.tsv" 2>/dev/null)" == *run_hub=true* ]] \
  && pass "select (SPL-9525): the Postgres need check fails -> the skip is unproven, hub runs" \
  || fail "select (SPL-9525): a failed Postgres need check let hub skip"

# --reuse (SPL-6385 A1b): a schedule run on a head whose newest finished
# all-parts gate was green runs no part; a new head, a red or a cancelled one
# runs all. A partial green gate (parts skipped) proves nothing and is passed.
reuse() { (cd "$R" && bash "$CLS" --reuse "$1" "$2" 2>/dev/null) | paste -sd' ' -; }
full() {  # <run> <sha> <conclusion of hub: suite> - one all-parts run
  printf '%s\n' "$1	$2	classify: parts	success" "$1	$2	hub: suite	$3" "$1	$2	wui: browser e2e (mock, generated) 1/8	success" \
    "$1	$2	iac: suite	success" "$1	$2	orc: hermetic action tests (stubbed gcloud/curl/docker) 1/4	success" \
    "$1	$2	cnf: validator	success" "$1	$2	polyglot: unit	success" "$1	$2	distribution-hygiene sweep	success" "$1	$2	gate health	skipped"
}
partial() {  # <run> <sha> - a reused or docs-only run: every part skipped
  printf '%s\n' "$1	$2	classify: parts	success" "$1	$2	hub: suite	skipped" "$1	$2	wui: e2e 1/3	skipped" \
    "$1	$2	iac: suite	skipped" "$1	$2	orc: hermetic 1/2	skipped" "$1	$2	cnf: validator	skipped" "$1	$2	polyglot: unit	skipped" \
    "$1	$2	distribution-hygiene sweep	success"
}
NONE="run_cnf=false run_hub=false run_iac=false run_orc=false run_polyglot=false run_wui=false"
ALL="run_cnf=true run_hub=true run_iac=true run_orc=true run_polyglot=true run_wui=true"
{ partial 72 "$s4"; full 71 "$s4" success; } >"$T/r1.tsv"
[[ "$(reuse "$s4" "$T/r1.tsv")" == "$NONE reused=71" ]] && pass "reuse: a head with a green all-parts gate (behind a reused run) runs no part" \
  || fail "reuse: green all-parts head: want '$NONE reused=71', got '$(reuse "$s4" "$T/r1.tsv")'"
full 73 "$s3" success >"$T/r2.tsv"
[[ "$(reuse "$s4" "$T/r2.tsv")" == "$ALL" ]] && pass "reuse: a new head (green gate only on an older sha) runs every part" \
  || fail "reuse: new head: want '$ALL', got '$(reuse "$s4" "$T/r2.tsv")'"
{ full 75 "$s4" failure; full 74 "$s4" success; } >"$T/r3.tsv"
[[ "$(reuse "$s4" "$T/r3.tsv")" == "$ALL" ]] && pass "reuse: a head whose newest all-parts gate was red runs every part" \
  || fail "reuse: red head: want '$ALL', got '$(reuse "$s4" "$T/r3.tsv")'"
{ full 77 "$s4" cancelled; full 76 "$s4" success; } >"$T/r4.tsv"
[[ "$(reuse "$s4" "$T/r4.tsv")" == "$ALL" ]] && pass "reuse: a head whose newest all-parts gate was cancelled runs every part" \
  || fail "reuse: cancelled head: want '$ALL', got '$(reuse "$s4" "$T/r4.tsv")'"
full 79 "$s4" success | sed 's/hygiene sweep	success/hygiene sweep	failure/' >"$T/r5.tsv"
[[ "$(reuse "$s4" "$T/r5.tsv")" == "$ALL" ]] && pass "reuse: green parts but a red always-on job is no green gate" \
  || fail "reuse: red hygiene: want '$ALL', got '$(reuse "$s4" "$T/r5.tsv")'"
# W1 (c-904 R7 on A2): a mapped push run (its e2e jobs named "wui: mapped
# browser e2e", the budget cut files left out) ran every part green but is
# no full e2e: the scheduled run on that head must still run every part.
printf '%s\n' "80	$s4	classify: parts	success" "80	$s4	hub: suite	success" "80	$s4	wui: unit	success" \
  "80	$s4	wui: e2e plan	success" "80	$s4	wui: mapped browser e2e (mock, generated) 1/2	success" \
  "80	$s4	wui: mapped browser e2e (mock, generated) 2/2	success" "80	$s4	iac: suite	success" \
  "80	$s4	orc: hermetic 1/2	success" "80	$s4	cnf: validator	success" "80	$s4	polyglot: unit	success" "80	$s4	distribution-hygiene sweep	success" >"$T/r7.tsv"
[[ "$(reuse "$s4" "$T/r7.tsv")" == "$ALL" ]] && pass "reuse: a mapped push run (no full browser e2e) is no full gate: every part runs" \
  || fail "reuse: a mapped run counted as full: want '$ALL', got '$(reuse "$s4" "$T/r7.tsv")'"
# A3 (SPL-6385): a mapped orc push run (its hermetic jobs named "orc: hermetic
# (mapped) action tests", only the files its change maps to) is no full orc
# suite either, even with a full browser e2e: the schedule runs every part.
full 81 "$s4" success | sed 's#orc: hermetic action tests (stubbed gcloud/curl/docker) 1/4#orc: hermetic (mapped) action tests (stubbed gcloud/curl/docker) 1/1#' >"$T/r8.tsv"
[[ "$(reuse "$s4" "$T/r8.tsv")" == "$ALL" ]] && pass "reuse: a mapped orc push run (no full orc hermetic suite) is no full gate: every part runs" \
  || fail "reuse: a mapped orc run counted as full: want '$ALL', got '$(reuse "$s4" "$T/r8.tsv")'"
partial 78 "$s4" >"$T/r6.tsv"
[[ "$(reuse "$s4" "$T/r6.tsv")" == "$ALL" && "$(reuse "$s4" "$T/none.tsv")" == "$ALL" ]] \
  && pass "reuse: only a partial gate, or no list -> every part runs" || fail "reuse: partial or no list skipped a part"

# W1 (a-725 R7): a newer run on the head whose jobs call failed, that has no
# jobs (cancelled, startup_failure) or that was not green must not vanish from
# the list: wf 10's jobs_of adds a red row for it, so the older green gate is
# not reused. Driven through the workflow's own jobs_of with a stub gh.
jobs_fn=$(yq '.jobs.classify.steps[] | select(.id == "cls") | .run' "$W10" | awk '/^jobs_of\(\) \{/,/^}/')
run_jobs_of() {  # <fn> <ids> <tsv>: jobs_of against a stub gh (91 = api error, 92 = 0 jobs, 90 = green full)
  ( export REPO=o/r; tsv="$3"; : >"$tsv"
    gh() { case "$2" in */91/*) return 1 ;; */92/*) return 0 ;; */90/*) full 90 "$s4" success ;; esac; }
    eval "$1"; jobs_of "$2" >/dev/null )
}
for c in "91	$s4	success" "92	$s4	cancelled" "92	$s4	startup_failure"; do
  run_jobs_of "$jobs_fn" "$c"$'\n'"90	$s4	success" "$T/w1.tsv"
  [[ "$(reuse "$s4" "$T/w1.tsv")" == "$ALL" ]] && pass "reuse: a newer run ($(tr '\t' ' ' <<<"${c:0:2} ${c##*	}")) with an api error or no jobs runs every part" \
    || fail "reuse: newer run '${c:0:2} ${c##*	}' hid behind an older green gate: $(reuse "$s4" "$T/w1.tsv")"
done
run_jobs_of "$jobs_fn" "90	$s4	success" "$T/w2.tsv"
[[ "$(reuse "$s4" "$T/w2.tsv")" == "$NONE reused=90" ]] && pass "reuse: the stubbed jobs_of still reuses a lone green all-parts gate" \
  || fail "reuse: stubbed jobs_of on a green gate: $(reuse "$s4" "$T/w2.tsv")"
run_jobs_of "$(sed '/run conclusion/d' <<<"$jobs_fn")" "91	$s4	success"$'\n'"90	$s4	success" "$T/w3.tsv"
[[ "$(reuse "$s4" "$T/w3.tsv")" != "$ALL" ]] && pass "CONTROL: a jobs_of that drops a run with an api error reuses the older gate (caught above)" \
  || fail "CONTROL: dropping the red row still ran every part: the W1 cases prove nothing"

# --- 3. the wiring in wf 10 ---------------------------------------------------
declare -A JOB_PART=([hub-suite]=hub [wui-suite]=wui [wui-generate]=wui [wui-e2e]=wui [iac-suite]=iac
  [orc-suite]=orc [orc-features]=orc [cnf-suite]=cnf [polyglot-suite]=polyglot)
KEEP_JOBS=(distribution-hygiene no-ysg-box-ref pr-sec-scan)
check10() {  # <wf 10 file> - prints the first violation, or nothing
  local f="$1" j p ifc needs run
  for p in cnf hub iac orc polyglot wui; do
    [[ "$(yq ".jobs.classify.outputs.run_$p" "$f")" == *"steps.cls.outputs.run_$p"* ]] \
      || { echo "classify job has no run_$p output"; return; }
  done
  run=$(yq '.jobs.classify.steps[] | select(.id == "cls") | .run' "$f")
  [[ "$run" == *ci-doc-only.sh* && "$run" == *'--select'* && "$run" == *'v=true'* && "$run" == *'run_$p=false'* ]] \
    || { echo "classify step does not run ci-doc-only.sh --select with a run-it default"; return; }
  [[ "$run" == *'status=$st'* && "$run" == *'for st in success failure'* \
     && "$(yq '.jobs.classify.steps[] | select(.id == "cls") | .env.BASE' "$f")" != *event.before* ]] \
    || { echo "classify bases are not finished runs (github.event.before may be a superseded, never-gated code push)"; return; }
  [[ "$(yq '.jobs.classify.steps[] | select(.id == "cls") | .env.CI_PARTS_BY_TYPE' "$f")" \
       == *"github.event_name == 'push' && vars.SPOOL_CI_PARTS_BY_TYPE || '0'"* ]] \
    || { echo "the file-type map (CI_PARTS_BY_TYPE) is not push-only behind the repo var, default off"; return; }
  [[ "$(yq '.jobs.classify.steps[] | select(.id == "cls") | .continue-on-error' "$f")" == true ]] \
    || { echo "classify step is not continue-on-error (a classifier crash must not red the gate)"; return; }
  for j in "${!JOB_PART[@]}"; do
    p=${JOB_PART[$j]}
    needs=$(yq ".jobs.\"$j\".needs" "$f"); ifc=$(yq ".jobs.\"$j\".if" "$f")
    [[ "$needs" == *classify* ]] || { echo "$j does not need classify"; return; }
    [[ "$ifc" == *"!cancelled()"* && "$ifc" == *"needs.classify.outputs.run_$p != 'false'"* ]] \
      || { echo "$j if '$ifc' does not skip ONLY on run_$p == 'false' (fail safe: a failed classify must run it)"; return; }
    [[ "$(yq '.jobs."gate-health".needs | .[]' "$f")" == *"$j"* ]] || { echo "gate-health does not count $j"; return; }
  done
  for j in "${KEEP_JOBS[@]}"; do
    [[ "$(yq ".jobs.\"$j\"" "$f")" != null ]] || { echo "$j is gone"; return; }
    [[ "$(yq ".jobs.\"$j\" | (.if // \"\") + \" \" + ((.needs // []) | tostring)" "$f")" != *classify* ]] \
      || { echo "$j depends on classify: it must run for a doc-only push"; return; }
  done
}
v=$(check10 "$W10"); [[ -z "$v" ]] && pass "wf 10: each code job skips only on its own run_<part>, hygiene jobs always run" || fail "wf 10: $v"

# A1b: the schedule branch reuses a green all-parts gate of its own head only,
# and only on wf 10's own timer (wf 13 calls this file on a schedule of its own).
check_reuse() {  # <wf 10 file> - prints the first violation, or nothing
  local run
  run=$(yq '.jobs.classify.steps[] | select(.id == "cls") | .run' "$1")
  [[ "$run" == *'--reuse "$HEAD_SHA"'* ]] || { echo "the schedule branch does not call ci-doc-only.sh --reuse"; return; }
  [[ "$run" == *'head_sha=$HEAD_SHA&status=completed'* && "$run" == *'.id != $RUN_ID'* ]] \
    || { echo "the reuse list is not the finished runs on this head (other than this run)"; return; }
  [[ "$run" == *'"$EVENT" == schedule && "$WORKFLOW_REF" == */.github/workflows/10_ci-quality.yml@*'* \
     && "$(yq '.jobs.classify.steps[] | select(.id == "cls") | .env.WORKFLOW_REF' "$1")" == *github.workflow_ref* ]] \
    || echo "the reuse branch is not limited to wf 10's own schedule (wf 13's image check would skip every part)"
}
v=$(check_reuse "$W10"); [[ -z "$v" ]] && pass "wf 10: a schedule run reuses only a green all-parts gate of its own head, on its own timer" || fail "wf 10: $v"
yq '(.jobs.classify.steps[] | select(.id == "cls") | .run) |= sub(" && \"\$WORKFLOW_REF\" == \*/.github/workflows/10_ci-quality.yml@\*", "")' "$W10" >"$T/c5.yml"
[[ -n "$(check_reuse "$T/c5.yml")" ]] && pass "CONTROL: reuse on any schedule (wf 13's call too) is caught" \
  || fail "CONTROL: reuse on wf 13's scheduled call passed"
yq '(.jobs.classify.steps[] | select(.id == "cls") | .run) |= sub("head_sha=\$HEAD_SHA&", "")' "$W10" >"$T/c6.yml"
[[ -n "$(check_reuse "$T/c6.yml")" ]] && pass "CONTROL: a reuse list not filtered on the head is caught" \
  || fail "CONTROL: a reuse list of every head passed"

yq '(.jobs.classify.steps[] | select(.id == "cls") | .env.CI_PARTS_BY_TYPE) = "1"' "$W10" >"$T/c7.yml"
[[ -n "$(check10 "$T/c7.yml")" ]] && pass "CONTROL: the file-type map switched on for every event is caught" \
  || fail "CONTROL: CI_PARTS_BY_TYPE=1 hard-wired passed"
yq 'del(.jobs."hub-suite".if)' "$W10" >"$T/c1.yml"
[[ -n "$(check10 "$T/c1.yml")" ]] && pass "CONTROL: hub-suite without its run_hub condition is caught" \
  || fail "CONTROL: hub-suite without the condition passed"
yq '.jobs."wui-e2e".if |= sub("run_wui", "run_hub")' "$W10" >"$T/c4.yml"
[[ -n "$(check10 "$T/c4.yml")" ]] && pass "CONTROL: wui-e2e keyed on the hub part is caught" \
  || fail "CONTROL: wui-e2e keyed on run_hub passed"
yq '.jobs."gate-health".needs -= ["polyglot-suite"]' "$W10" >"$T/c8.yml"
[[ "$(check10 "$T/c8.yml")" == "gate-health does not count polyglot-suite" ]] && pass "CONTROL: a gate-health that does not count polyglot-suite is caught" \
  || fail "CONTROL: gate-health without polyglot-suite passed"
yq '(.jobs.classify.steps[] | select(.id == "cls") | .env.BASE) = "${{ github.event.before }}"' "$W10" >"$T/c3.yml"
[[ -n "$(check10 "$T/c3.yml")" ]] && pass "CONTROL: a base of github.event.before (a superseded push) is caught" \
  || fail "CONTROL: a github.event.before base passed"
yq '.jobs."distribution-hygiene".if = "needs.classify.outputs.run_hub != '"'false'"'"' "$W10" >"$T/c2.yml"
[[ -n "$(check10 "$T/c2.yml")" ]] && pass "CONTROL: distribution-hygiene gated on classify is caught" \
  || fail "CONTROL: distribution-hygiene gated on classify passed"

echo "---"; (( fails == 0 )) && echo "PASS: all ci-doc-only.tst.sh assertions" || { echo "ci-doc-only: $fails failed"; exit 1; }

#!/usr/bin/env bash
# test-timeout: 300 -- many gate runs on a fixture repo, like check-pre-push-carry.tst.sh
#------------------------------------------------------------------------------
# Purpose: the carried review verdict across boxes and its no-carry reasons
#          (SPL-9523). Fixture repo and a bare
#          remote in a temp dir; a "box" is its own cache file and
#          PRE_PUSH_CARRY_BOX name.
#     1. review on box a, land on box b (empty cache): carried
#        CONTROL: PRE_PUSH_CARRY_SHARE=0 -> runs, "no review record"
#     2. the shared record keeps the conditions: master touched an input -> runs
#     3. a run on a cache that is not the box's own shares nothing by default
#     4. the remote is gone: the review passes, the land runs the part
#     5. a malformed line on the ref is no record
#     6. two writers of one box: both records are on the ref
#     7. one no-carry line per reason; none for a carried part
#     8. a function a test file defines is no name of it: master's new test with
#        its own check_it() leaves a lane file with that word carried;
#        CONTROL: the lane's test sources that test file -> runs
#     9. hygiene named in PRE_PUSH_CARRY_PARTS still runs
#    10. api (SPL-9538): carried; runs when master touched its paths or an
#        outside input, on a dirty tree, on a failed git call. wui and wui-e2e
#        too, and they run on another node or pnpm
#    11. each outside input of api, wui and wui-e2e is shared; CONTROL: taken
#        out of the list it is not. A file with the text a test scans for (or
#        a public doc, now or at the record's base) is shared; without it, not
#    12. no outside path a test of the part names is missing from both lists
#        (_pp_paths, _pp_carry_ext); CONTROL: one taken out is named
#    13. api-pg (SPL-10281): carried like api; runs when master touched its
#        paths, an outside input or a script that names GOMODCACHE; CONTROLS:
#        that script without the name: carried; out of PRE_PUSH_CARRY_PARTS it runs
#------------------------------------------------------------------------------
set -uo pipefail
# shellcheck source=SCRIPTDIR/check-pre-push-carry.inc.sh
. "$(cd "$(dirname "$0")" && pwd)/check-pre-push-carry.inc.sh"

NS=refs/gate-carry
BARE="$ROOT/origin.git"
forget() { git -C "$R" for-each-ref --format='%(refname)' $NS | while read -r r; do git -C "$R" update-ref -d "$r"; done; }
boxed() {  # <box> <review|land> [env...]
  local b="$1" m="$2"; shift 2
  # shellcheck disable=SC2034 # gate() of the .inc.sh reads it
  local CACHE="$ROOT/box-$b.green"
  if [ "$m" = review ]; then set -- PRE_PUSH_REF=review PRE_PUSH_REVIEW_PARTS="orc" "$@"; else set -- PRE_PUSH_REF=master "$@"; fi
  gate PRE_PUSH_CARRY_SHARE=1 PRE_PUSH_CARRY_BOX="$b" "$@"
}
start() {  # a fresh repo and remote, two boxes with no cache
  fresh; rm -rf "$BARE" "$ROOT"/box-*.green*; git init -q --bare "$BARE"; git -C "$R" remote add origin "$BARE"
}
refs() { git -C "$BARE" for-each-ref $NS | grep -c .; }
# Cases 10 and 13 start from one reviewed lane each: it is built and reviewed
# once, and every later call gets a copy of the repo, the remote and the caches
# as they were right after that review. tree.pass goes too: a kept lane has the
# same commits again, and an earlier case's pass must not stand in for this run.
keep() { mkdir "$ROOT/kept-$1"; cp -a "$R" "$BARE" "$ROOT"/box-*.green* "$ROOT/kept-$1/"; }
kept() {  # <name>; rc 1 = nothing kept under it yet
  rm -f "$ROOT/tree.pass"; [ -d "$ROOT/kept-$1" ] || return 1
  rm -rf "$R" "$BARE" "$ROOT"/box-*.green*; cp -a "$ROOT/kept-$1/." "$ROOT/"
}
# A gate run that selects wui asks pnpm for its version 4 times, 0.74 s each
# (80 of this file's 150 s): the real one is asked once, a stand-in repeats it.
if v="$(pnpm -v 2>/dev/null)"; then
  mkdir "$ROOT/tools"; printf '#!/bin/sh\necho %s\n' "$v" >"$ROOT/tools/pnpm"; chmod +x "$ROOT/tools/pnpm"
  PATH="$ROOT/tools:$PATH"
fi

# 1. across boxes
start; boxed a review; eq "1. review on box a passes" 0 "$?"
eq "1. ... and shares its record on one ref" 1 "$(refs)"
trunk "$O/run/carry-other.sh" "echo other2"; forget
: >"$RUNS"; boxed b land; eq "1. land on box b passes" 0 "$?"
eq "1. ... without running orc" 0 "$(runs)"
eq "1. ... logged PASS-cached carry=" yes "$(carried)"
eq "1. ... and no no-carry line" "" "$(why)"
: >"$RUNS"; boxed c land PRE_PUSH_CARRY_SHARE=0; eq "1. CONTROL: sharing off -> orc runs" 1 "$(runs)"
eq "1. CONTROL: ... reason" "no review record for these commits" "$(why | sed 's/ (commit.*//')"

# 2. the conditions hold for a shared record
start; boxed a review; trunk "$O/run/carry-lib.func.sh" "# trunk line"; forget
: >"$RUNS"; boxed b land; eq "2. master touched an input: a shared record does not carry" 1 "$(runs)"
eq "2. ... reason names the file" "input touched by $O/run/carry-lib.func.sh" "$(why)"

# 3. a scratch cache (a fix-only re-review) shares nothing
start; CACHE="$ROOT/box-x.green" gate PRE_PUSH_REF=review PRE_PUSH_REVIEW_PARTS=orc
eq "3. a review on another cache file shares no record" 0 "$(refs)"

# 4. the remote is gone
start; git -C "$R" remote set-url origin "$ROOT/none.git"
boxed a review; eq "4. remote gone: the review still passes" 0 "$?"
trunk "$O/run/carry-other.sh" "echo other2"
: >"$RUNS"; boxed b land; eq "4. ... and a land on box b passes" 0 "$?"
eq "4. ... by running orc" 1 "$(runs)"

# 5. a malformed line: the true record cut short, and one with an extra word
start; boxed a review; ref="$(git -C "$BARE" for-each-ref --format='%(refname)' $NS)"
rec="$(git -C "$BARE" log -1 --format=%s "$ref")"; tree="$(git -C "$BARE" rev-parse "$ref^{tree}")"
git -C "$BARE" update-ref "$ref" "$(git -C "$BARE" commit-tree "$tree" -m "${rec:0:${#rec}-3}")"
trunk "$O/run/carry-other.sh" "echo other2"; forget
: >"$RUNS"; boxed b land; eq "5. a record cut short is no record -> orc runs" 1 "$(runs)"
git -C "$BARE" update-ref "$ref" "$(git -C "$BARE" commit-tree "$tree" -m "$rec")"; forget
rm -f "$ROOT"/box-b.green*; boxed b land; eq "5. CONTROL: the whole record carries" yes "$(carried)"

# 6. two writers of one box, started together
start
# shellcheck source=/dev/null
( . "$FUNC"; do_log() { :; }; export PRE_PUSH_CARRY_BOX=a
  _pp_carry_share "$R" "one" & _pp_carry_share "$R" "two" & wait ) >/dev/null 2>&1
eq "6. two writers: both records on the ref" "one two" "$(git -C "$BARE" log --glob="$NS/*" --format=%s | sort | paste -sd' ' -)"

# 7. the reasons
new() { start; boxed a review; trunk "$O/run/carry-other.sh" "echo other2"; }
new; boxed b land PRE_PUSH_TIER=full; eq "7. tier" yes "$([[ "$(why)" == "tier differs: record "*" is fast, this run full"* ]] && echo yes || why)"
new; cp "$FUNC" "$ROOT/func.keep"; echo '# x' >>"$FUNC"; boxed b land; cp "$ROOT/func.keep" "$FUNC"
eq "7. gate code" yes "$([[ "$(why)" == "gate code differs from record "* ]] && echo yes || why)"
new; echo d >>"$R/csi-spl-doc/a.md"; boxed b land; eq "7. dirty" "tree not clean" "$(why)"
new; boxed b land CARRY_GIT_FAIL=log; eq "7. git" "git call failed: the other changes" "$(why)"
new; boxed b land PRE_PUSH_NO_CACHE=1; eq "7. no cache" "PRE_PUSH_NO_CACHE=1" "$(why)"
start; trunk "$O/run/carry-other.sh" "echo other2"; boxed a review
git -C "$R" checkout -q trunk; git -C "$R" reset -q --hard HEAD~1; git -C "$R" checkout -q lane
git -C "$R" rebase -q --onto trunk lane~1 >/dev/null 2>&1; rm -f "$ROOT"/box-a.green
boxed b land; eq "7. base" yes "$([[ "$(why)" == "merge-base "*" not an ancestor"* ]] && echo yes || why)"

# 9. a part that is never carried
start; gate PRE_PUSH_CARRY_SHARE=1 PRE_PUSH_REF=review PRE_PUSH_CARRY_PARTS="hygiene orc"
eq "9. hygiene writes no record" 0 "$(git -C "$BARE" log --glob="$NS/*" --format=%s | grep -c '^v1 hygiene ')"
boxed b land PRE_PUSH_CARRY_PARTS="hygiene orc"
eq "9. ... and runs at the land" yes "$(grep -q ' PART hygiene PASS ' "$LOG" && echo yes || echo no)"

# 8. a test file's own helper functions
own_fn() {  # <line the lane's test gains>
  start; printf '%s\n' "$1" >>"$R/$O/tests/carry-lib.tst.sh"; git -C "$R" commit -qam "lane: test"
  boxed a review; trunk "$O/tests/carry-far.tst.sh" "check_it() { :; }"; forget; : >"$RUNS"; boxed b land; }
own_fn "check_it"; eq "8. a function master's new test defines is no shared input" yes "$(carried)"
own_fn ". ./carry-far.tst.sh"; eq "8. CONTROL: the lane's test sources that file -> orc runs" 1 "$(runs)"

# 10. the server and the web page tests
api_new() {  # <trunk path>: the lane changes the api and the web page
  kept api || { start; mkdir -p "$R/csi-spl-api" "$R/csi-spl-wui/src"
    echo x >"$R/csi-spl-api/a.go"; echo x >"$R/csi-spl-wui/src/a.vue"
    git -C "$R" add -A; git -C "$R" commit -qm "lane: api and wui"
    boxed a review PRE_PUSH_REVIEW_PARTS="api wui wui-e2e" E2E_STUB=1; keep api; }
  trunk "$1" x; forget; : >"$RUNS"; }
api_new csi-spl-doc/b.md; boxed b land
eq "10. master touches no api input: carried" yes "$(carried api)"
eq "10. ... api did not run" 0 "$(runs api)"
for f in csi-spl-api/b.go csi-spl-rdb/b.sql .version docker-compose.yml; do
  api_new "$f"; boxed b land; eq "10. master touches $f: api runs" "1 input touched by $f" "$(runs api) $(why api)"
done
api_new csi-spl-doc/b.md; echo d >>"$R/csi-spl-doc/a.md"; boxed b land
eq "10. a dirty tree: api runs" "1 tree not clean" "$(runs api) $(why api)"
api_new csi-spl-doc/b.md; boxed b land CARRY_GIT_FAIL=log
eq "10. a failed git call: api runs" "1 git call failed: the other changes" "$(runs api) $(why api)"
# web: a land; "<runs> <reason>" of wui, then of wui-e2e
web() { boxed b land E2E_STUB=1 "$@"; echo "$(runs wui) $(why wui) | $(runs wui-e2e) $(why wui-e2e)"; }
api_new csi-spl-doc/b.md; got="$(web)"
eq "10. master touches no web page input: wui and wui-e2e did not run" "0  | 0 " "$got"
eq "10. ... both carried" "yes yes" "$(carried wui) $(carried wui-e2e)"
f=csi-spl-wui/src/b.vue; api_new $f; eq "10. master touches $f: both run" "1 input touched by $f | 1 input touched by $f" "$(web)"
f=$O/scripts/wui-e2e-mock-serve.sh; api_new $f; eq "10. master touches the mock serve: wui-e2e runs" "0  | 1 input touched by $f" "$(web)"
api_new csi-spl-doc/b.md; echo d >>"$R/csi-spl-doc/a.md"
eq "10. a dirty tree: both run" "1 tree not clean | 1 tree not clean" "$(web)"
api_new csi-spl-doc/b.md; f="git call failed: the other changes"
eq "10. a failed git call: both run" "1 $f | 1 $f" "$(web CARRY_GIT_FAIL=log)"
for t in node pnpm; do
  mkdir -p "$ROOT/other-$t"; printf '#!/bin/sh\necho v0.0.1-other\n' >"$ROOT/other-$t/$t"; chmod +x "$ROOT/other-$t/$t"
  api_new csi-spl-doc/b.md; got="$(web PATH="$ROOT/other-$t:$PATH")"
  eq "10. another $t: both run" yes "$([[ "$got" == "1 wui scope differs: "*"$t=v0.0.1-other"*" | 1 wui-e2e scope differs: "*"$t=v0.0.1-other"* ]] && echo yes || echo "$got")"
done
# shellcheck source=/dev/null
eq "10. the scope of a narrow wui run is one word of the record" "tests_a.test.mjs_b.test.mjs" \
  "$( . "$FUNC"; _PP_WUI_SCOPE="tests a.test.mjs b.test.mjs" _pp_carry_scope wui | cut -d+ -f1)"

# 11. shared <part> <file> <line> [<path taken out>] -> what the carry check
# says of a master commit that adds the line to the file (- = removes it), under
# a lane that changes the part. WAS=<line>: the file before that commit.
shared() {
  # shellcheck source=/dev/null
  ( . "$FUNC"; g() { git -C "$R" "$@"; }; _PP_TOP="$R"
    if [ -n "${4:-}" ]; then kept=" $(_pp_carry_ext "$1") "; kept="${kept// $4 / }"; _pp_carry_ext() { echo "$kept"; }; fi
    g checkout -q --detach trunk; mkdir -p "$(dirname "$R/$2")" "$R/csi-spl-api" "$R/csi-spl-wui/tests/unit"
    # shellcheck disable=SC2016 # the literal ${env}
    printf '%s\n' "join(REPO, 'csi-spl-rdb/a.sql')" 'join(REPO, `csi-spl-dat/${env}.json`)' >"$R/csi-spl-wui/tests/unit/a.test.mjs"
    [ -z "${WAS:-}" ] || echo "$WAS" >"$R/$2"
    g add -A; g commit -qm base; b="$(g rev-parse HEAD)"
    if [ "$3" = - ]; then rm -f "$R/$2"; else echo "$3" >"$R/$2"; fi
    g add -A; g commit -qm master; m="$(g rev-parse HEAD)"
    echo x >"$R/csi-spl-api/a.go"; echo x >"$R/csi-spl-wui/a.vue"; g add -A; g commit -qm lane
    _pp_carry_shared "$R" "$1" "${BASE:-$b}" "$m" "$m" "$(g rev-parse HEAD)" | sort -u | paste -sd' ' - )
}
start; S=$O/features/spawn-agents/lib HUB=csi-spl-api/src/go/spool-hub-api I=csi-spl-iac/lib/bash/funcs
while read -r f p part; do part="${part:-api}"
  eq "11. $part: $f is shared" "$f" "$(shared "$part" "$f" x)"
  eq "11. CONTROL: $part: $p taken out: not shared" "" "$(shared "$part" "$f" x "$p")"
done <<EOF
csi-spl-cnf/csi-spl/dev/tf/030.tfvars csi-spl-cnf/csi-spl
docker-compose.yml docker-compose.yml
example.env.yaml example.env.yaml
.github/workflows/10_ci-quality.yml .github/workflows/10_ci-quality.yml
csi-spl-wui/i18n/locales/en.json csi-spl-wui
csi-spl-orc/lib/bash/funcs/b.func.sh csi-spl-orc/lib/bash/funcs
$O/run/b.func.sh $O/run
$S/b.inc.sh $S
$O/tests/fixtures/i18n-mask/a.json $O/tests/fixtures/i18n-mask
csi-spl-orc/cnf/public-dataset/allow-list.v9.yaml csi-spl-orc/cnf/public-dataset
$I/suite-hand-run.func.sh $I
$I/gate-slot.func.sh $I
$I/spl-merged-cnf.func.sh $I
$I/spl-private-cnf.func.sh $I
$I/gcp-require-live-account.func.sh $I
csi-spl-cnf/csi-spl/all.env.yaml csi-spl-cnf/csi-spl wui
example.env.yaml example.env.yaml wui
csi-spl-cnf/csi-spl/dev.env.json csi-spl-cnf/csi-spl wui-e2e
csi-spl-doc/blog/posts/en/a.md csi-spl-doc/blog wui-e2e
csi-spl-doc/specs/001-x/tasks.md csi-spl-doc/specs wui-e2e
$O/run/spl-spec-progress.func.sh $O/run/spl-spec-progress.func.sh wui-e2e
$O/scripts/wui-e2e-fonts.conf $O/scripts/wui-e2e-fonts.conf wui-e2e
$O/scripts/perf-budget.py $O/scripts/perf-budget.py wui-e2e
$O/scripts/render-wui-firebase-json.sh $O/scripts/render-wui-firebase-json.sh wui-e2e
$HUB/internal/hub/openapi.json $HUB/internal/hub/openapi.json wui-e2e
EOF
f=csi-spl-utl/src/bash/run/b.func.sh
eq "11. a script that names GOMODCACHE is shared" "$f" "$(shared api "$f" "go env GOMODCACHE")"
eq "11. CONTROL: the same script without it is not" "" "$(shared api "$f" x)"
for t in "pnpm run typecheck" "vue-ts""c --noEmit" "export NODE_OPTIONS=x"; do for f in $O/run/b.func.sh csi-spl-iac/src/bash/run/b.func.sh; do
  eq "11. wui: $f with '$t' is shared" "$f" "$(shared wui "$f" "$t")"
done; done
eq "11. CONTROL: wui: the same script without them is not" "" "$(shared wui "$f" x)"
for f in csi-spl-rdb/a.sql csi-spl-dat/dev.json; do eq "11. wui: $f, which a unit test names, is shared" "$f" "$(shared wui "$f" x)"; done
eq "11. ... also when master removes it" csi-spl-rdb/a.sql "$(WAS=x shared wui csi-spl-rdb/a.sql -)"
f=csi-spl-doc/doc/md/p.md; P="<!-- public: true -->"
for part in wui wui-e2e; do
  eq "11. $part: a public doc is shared" "$f" "$(shared $part $f "$P")"
  eq "11. $part: a doc public only at the record's base too" "$f" "$(WAS="$P" shared $part $f "now private")"
  eq "11. CONTROL: $part: a private doc is not" "" "$(WAS=y shared $part $f x)"
done
# shellcheck source=/dev/null
eq "11. a record base that cannot be read counts as public" yes "$( . "$FUNC"; _pp_carry_md_public "$R" 0123456789012345678901234567890123456789 csi-spl-doc/a.md && echo yes || echo no)"

# 12. The outside paths the part's tests name in their own text. api:
# "../../../../x", the Go join of the same (also over two lines; of a glob, its
# dir), $ROOT/x. wui, wui-e2e: '../x', join(REPO, 'x'); wui-e2e also $here/x of
# the mock serve and $tree/x, $1/x of the part's code (not the gate's own files:
# the record names the gate code). Left out: bare csi-spl-orc (channel_move_test;
# what it sources is listed) and csi-spl-api (example-env asks if it exists).
TOP="$(cd "$TEST_DIR/../../../.." && pwd)" W="$TOP/csi-spl-wui"
js() { perl -0777 -ne 'print "$1\n" while m{(?:join\((?:REPO|ROOT),\s*[\x27"`]|[\x27"`](?:\.\./)+)(?!\.\.)([.\w][\w./-]*)}g' "$@"; }
named() {
  case "$1" in
    api) find "$TOP/csi-spl-api/src" -name '*_test.go' -o -name '*.sh' | xargs perl -0777 -ne '
      s{repoRoot\(t\),\s*"}{"../../../../}g; s{"\s*,\s*"}{/}g;
      while (m{(?:(?:\.\./){4,}|\$(?:APP_)?ROOT"?/)(?!\.\.)([.\w][\w./-]*)(\*?)}g) {
        my ($p, $g) = ($1, $2); $p =~ s{/[^/]*$}{} if $g; print "$p\n" }' ;;
    wui) js "$W"/tests/unit/*.mjs ;;
    wui-e2e) js "$W"/tests/e2e/*.test.mjs "$W"/src/node/{blog,docs,roadmap}/*.mjs
      sed -nE "s#.*[\$]here/([A-Za-z0-9_.-]+).*#$O/scripts/\1#p" "$TOP/$O/scripts/wui-e2e-mock-serve.sh"
      grep -oE '[$](tree|1)/csi-spl-[A-Za-z0-9_./-]+' "$TOP/csi-spl-iac/src/bash/run/check-pre-push-e2e.func.sh" |
        sed -E 's#^[^/]*/##' | grep -v '^csi-spl-iac/src/bash/run/check-pre-push' ;;
  esac | sed 's#/$##' | sort -u | grep -vxE 'csi-spl-(orc|api)|src' | while IFS= read -r p; do [ -e "$TOP/$p" ] && echo "$p"; done
}
gaps() {  # <part> [<path taken out>] -> the named repo paths no list covers; a dir is covered by a listed file in it
  # shellcheck source=/dev/null
  ( . "$FUNC"; _PP_TOP="$TOP"; l=" ${PATHS[$1]} $(_pp_carry_ext "$1") "; l="${l// ${2:--} / }"; read -r -a a <<<"$l"
    while IFS= read -r p; do _pp_touches "$p" "${a[@]}" || { [ -d "$TOP/$p" ] && [[ "$l" == *" $p/"* ]]; } || echo "$p"; done <<<"${NAMED[$1]}" ) | paste -sd' ' -
}
declare -A NAMED PATHS
for part in api wui wui-e2e; do
  NAMED[$part]="$(named $part)"
  # shellcheck source=/dev/null
  PATHS[$part]="$( . "$FUNC"; _PP_TOP="$TOP" _pp_paths $part)"
  eq "12. $part: every outside path its tests name is listed" "" "$(gaps $part)"
done
while read -r part p; do
  eq "12. CONTROL: $part: $p taken out is named" yes "$([[ " $(gaps "$part" "$p") " == *" $p"* ]] && echo yes || gaps "$part" "$p")"
done <<EOF
api example.env.yaml
api docker-compose.yml
api .github/workflows/10_ci-quality.yml
api csi-spl-orc/cnf/public-dataset
api $O/tests/fixtures/i18n-mask
api csi-spl-rdb
wui example.env.yaml
wui-e2e csi-spl-cnf/csi-spl
wui-e2e csi-spl-doc/blog
wui-e2e $O/run/spl-spec-progress.func.sh
wui-e2e $O/scripts/wui-e2e-fonts.conf
wui-e2e $O/scripts/wui-e2e-mock-api.py
wui-e2e $O/scripts/perf-budget.py
wui-e2e $O/scripts/render-wui-firebase-json.sh
wui-e2e $HUB/internal/hub/openapi.json
EOF

# 13. the Postgres tests: the lane changes the store, so the diff selects api-pg
pg_new() {  # <trunk path> [text]: review runs api-pg green, then master gains <trunk path>
  kept pg || { start; mkdir -p "$R/$HUB/internal/store"; echo x >"$R/$HUB/internal/store/a.go"
    git -C "$R" add -A; git -C "$R" commit -qm "lane: store"
    boxed a review PRE_PUSH_REVIEW_PARTS="api api-pg"; keep pg; }
  trunk "$1" "${2:-x}"; forget; : >"$RUNS"; }
pg_new csi-spl-doc/b.md; boxed b land
eq "13. master touches no api-pg input: carried" yes "$(carried api-pg)"
eq "13. ... api-pg did not run" 0 "$(runs api-pg)"
for f in csi-spl-api/b.go csi-spl-rdb/b.sql docker-compose.yml; do
  pg_new "$f"; boxed b land; eq "13. master touches $f: api-pg runs" "1 input touched by $f" "$(runs api-pg) $(why api-pg)"
done
f=csi-spl-utl/src/bash/scripts/b.sh  # under no path or outside input of api-pg: only the text scan sees it
pg_new "$f" "go env GOMODCACHE"; boxed b land
eq "13. master's script names GOMODCACHE: api-pg runs" "1 input touched by $f" "$(runs api-pg) $(why api-pg)"
pg_new "$f" "go env GOCACHE"; boxed b land
eq "13. CONTROL: the same script without GOMODCACHE: carried" "0 yes" "$(runs api-pg) $(carried api-pg)"
pg_new csi-spl-doc/b.md; boxed b land PRE_PUSH_CARRY_PARTS="orc api"
eq "13. CONTROL: api-pg out of PRE_PUSH_CARRY_PARTS: it runs" 1 "$(runs api-pg)"
# shellcheck source=/dev/null
eq "13. api-pg reads api's outside inputs" "$( . "$FUNC"; _pp_carry_ext api)" "$( . "$FUNC"; _pp_carry_ext api-pg)"

# shellcheck disable=SC2154 # the .inc.sh sets it
echo "-- check-pre-push-carry-share.tst.sh: $fails failed"
[ "$fails" -eq 0 ]

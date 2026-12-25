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
#        outside input, on a dirty tree, on a failed git call; wui and wui-e2e
#        are not carried, even when PRE_PUSH_CARRY_PARTS names them
#    11. each outside input of api is shared; CONTROL: taken out of the list
#        it is not. A script naming GOMODCACHE is shared; without it, not
#    12. no outside path an api test names is missing from both lists
#        (_pp_paths, _pp_carry_ext); CONTROL: one taken out is named
#------------------------------------------------------------------------------
set -uo pipefail
# shellcheck source=SCRIPTDIR/check-pre-push-carry.inc.sh
. "$(cd "$(dirname "$0")" && pwd)/check-pre-push-carry.inc.sh"

NS=refs/gate-carry
BARE="$ROOT/origin.git"
forget() { git -C "$R" for-each-ref --format='%(refname)' $NS | while read -r r; do git -C "$R" update-ref -d "$r"; done; }
boxed() {  # <box> <review|land> [env...]
  local b="$1" m="$2"; shift 2
  local CACHE="$ROOT/box-$b.green"
  if [ "$m" = review ]; then set -- PRE_PUSH_REF=review PRE_PUSH_REVIEW_PARTS="orc" "$@"; else set -- PRE_PUSH_REF=master "$@"; fi
  gate PRE_PUSH_CARRY_SHARE=1 PRE_PUSH_CARRY_BOX="$b" "$@"
}
start() {  # a fresh repo and remote, two boxes with no cache
  fresh; rm -rf "$BARE" "$ROOT"/box-*.green*; git init -q --bare "$BARE"; git -C "$R" remote add origin "$BARE"
}
refs() { git -C "$BARE" for-each-ref $NS | grep -c .; }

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

# 10. the server tests
api_new() {  # <trunk path> [review env...]: the lane changes the api and the web page
  local p="$1"; shift; start; mkdir -p "$R/csi-spl-api" "$R/csi-spl-wui/src"
  echo x >"$R/csi-spl-api/a.go"; echo x >"$R/csi-spl-wui/src/a.vue"
  git -C "$R" add -A; git -C "$R" commit -qm "lane: api and wui"
  boxed a review PRE_PUSH_REVIEW_PARTS="api wui" "$@"; trunk "$p" x; forget; : >"$RUNS"; }
api_new csi-spl-doc/b.md; boxed b land
eq "10. master touches no api input: carried" yes "$(carried api)"
eq "10. ... api did not run" 0 "$(runs api)"
eq "10. ... wui is not carried: it ran" 1 "$(runs wui)"
for f in csi-spl-api/b.go csi-spl-rdb/b.sql .version docker-compose.yml; do
  api_new "$f"; boxed b land; eq "10. master touches $f: api runs" "1 input touched by $f" "$(runs api) $(why api)"
done
api_new csi-spl-doc/b.md; echo d >>"$R/csi-spl-doc/a.md"; boxed b land
eq "10. a dirty tree: api runs" "1 tree not clean" "$(runs api) $(why api)"
api_new csi-spl-doc/b.md; boxed b land CARRY_GIT_FAIL=log
eq "10. a failed git call: api runs" "1 git call failed: the other changes" "$(runs api) $(why api)"
api_new csi-spl-doc/b.md PRE_PUSH_CARRY_PARTS="api wui wui-e2e"
eq "10. wui named in the variable writes no record" "v1 api" "$(git -C "$BARE" log --glob="$NS/*" --format=%s | cut -d' ' -f1,2)"
boxed b land PRE_PUSH_CARRY_PARTS="api wui wui-e2e"; eq "10. ... and runs" 1 "$(runs wui)"
# shellcheck source=/dev/null
eq "10. wui-e2e neither" no "$( . "$FUNC"; PRE_PUSH_CARRY_PARTS="wui-e2e" _pp_carry_on wui-e2e && echo yes || echo no)"

# 11. shared <file> <line> [<path taken out>] -> what the carry check says of a
# master commit that adds the line to the file, under a lane that changes the api
shared() {
  # shellcheck source=/dev/null
  ( . "$FUNC"; g() { git -C "$R" "$@"; }
    if [ -n "${3:-}" ]; then kept=" $(_pp_carry_ext api) "; kept="${kept// $3 / }"; _pp_carry_ext() { echo "$kept"; }; fi
    g checkout -q --detach trunk; b="$(g rev-parse HEAD)"; mkdir -p "$(dirname "$R/$1")" "$R/csi-spl-api"
    echo "$2" >"$R/$1"; g add -A; g commit -qm master; m="$(g rev-parse HEAD)"
    echo x >"$R/csi-spl-api/a.go"; g add -A; g commit -qm lane
    _pp_carry_shared "$R" api "$b" "$m" "$m" "$(g rev-parse HEAD)" | sort -u | paste -sd' ' - )
}
start; S=$O/features/spawn-agents/lib I=csi-spl-iac/lib/bash/funcs
while read -r f p; do
  eq "11. $f is shared" "$f" "$(shared "$f" x)"
  eq "11. CONTROL: $p taken out: not shared" "" "$(shared "$f" x "$p")"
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
EOF
f=csi-spl-utl/src/bash/run/b.func.sh
eq "11. a script that names GOMODCACHE is shared" "$f" "$(shared "$f" "go env GOMODCACHE")"
eq "11. CONTROL: the same script without it is not" "" "$(shared "$f" x)"

# 12. The outside paths the api tests name in their own text: "../../../../x",
# the Go join of the same (also over two lines; of a glob, its dir), $ROOT/x.
# Left out: bare csi-spl-orc (channel_move_test; what it sources is listed).
TOP="$(cd "$TEST_DIR/../../../.." && pwd)"
named() {
  find "$TOP/csi-spl-api/src" -name '*_test.go' -o -name '*.sh' | xargs perl -0777 -ne '
    s{repoRoot\(t\),\s*"}{"../../../../}g; s{"\s*,\s*"}{/}g;
    while (m{(?:(?:\.\./){4,}|\$(?:APP_)?ROOT"?/)(?!\.\.)([.\w][\w./-]*)(\*?)}g) {
      my ($p, $g) = ($1, $2); $p =~ s{/[^/]*$}{} if $g; print "$p\n" }' | sed 's#/$##' | sort -u | grep -vx csi-spl-orc
}
NAMED="$(named)"
gaps() {  # [<path taken out>] -> the named repo paths no list covers
  # shellcheck source=/dev/null
  ( . "$FUNC"; l=" $(_pp_paths api) $(_pp_carry_ext api) "; read -r -a l <<<"${l// ${1:--} / }"
    while IFS= read -r p; do [ -e "$TOP/$p" ] && ! _pp_touches "$p" "${l[@]}" && echo "$p"; done <<<"$NAMED" ) | paste -sd' ' -
}
eq "12. every outside path an api test names is listed" "" "$(gaps)"
for p in example.env.yaml docker-compose.yml .github/workflows/10_ci-quality.yml csi-spl-orc/cnf/public-dataset $O/tests/fixtures/i18n-mask csi-spl-rdb; do
  eq "12. CONTROL: $p taken out is named" yes "$([[ "$(gaps "$p")" == "$p"* ]] && echo yes || gaps "$p")"
done

echo "-- check-pre-push-carry-share.tst.sh: $fails failed"
[ "$fails" -eq 0 ]

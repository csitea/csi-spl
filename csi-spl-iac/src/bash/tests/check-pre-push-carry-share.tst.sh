#!/usr/bin/env bash
# test-timeout: 300 -- many gate runs on a fixture repo, like check-pre-push-carry.tst.sh
#------------------------------------------------------------------------------
# Purpose: the carried review verdict across boxes, its no-carry reasons and
#          the api / wui / wui-e2e parts (SPL-9523). Fixture repo and a bare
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
#     8. api, wui, wui-e2e: carried; master touches an input (wui*: also
#        csi-spl-cnf/csi-spl) -> run
#    11. their inputs outside their paths (_pp_carry_ext, a public doc) -> run;
#        CONTROL: a private doc, a script without the scanned word -> carried
#    12. no outside path these parts' tests name is missing from both lists
#        (_pp_paths, _pp_carry_ext); CONTROL: one taken out is named
#    10. a function a test file defines is no name of it: master's new test with
#        its own check_it() leaves a lane file with that word carried;
#        CONTROL: the lane's test sources that test file -> runs
#     9. hygiene named in PRE_PUSH_CARRY_PARTS still runs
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
  if [ "$m" = review ]; then set -- PRE_PUSH_REF=review PRE_PUSH_REVIEW_PARTS="orc api wui wui-e2e" "$@"; else set -- PRE_PUSH_REF=master "$@"; fi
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

# 8. the other parts: the lane changes one file of each
# parts8 <trunk path> [<line>] [seed]: master adds <line> (default x) to the
# path; with "seed" the path is public on trunk before the review and master
# then replaces it with <line> (SPL-9538: a doc that WAS bundled)
parts8() {  # -> "<part>=<c|r>" per part of the land on box b
  local ROOT="$ROOT/p8.$BASHPID"; mkdir -p "$ROOT"
  local R="$ROOT/repo" LOG="$ROOT/pp.log" CACHE="$ROOT/parts.green" RUNS="$ROOT/runs" BARE="$ROOT/origin.git"
  start; local p out=""
  [ "${3:-}" = seed ] && trunk "$1" "<!-- public: true -->"
  for p in csi-spl-api/a.go csi-spl-wui/src/a.vue; do mkdir -p "$(dirname "$R/$p")"; echo x >"$R/$p"; done
  git -C "$R" add -A; git -C "$R" commit -qm "lane: api and wui"
  boxed a review E2E_STUB=1
  if [ "${3:-}" = seed ]; then
    git -C "$R" checkout -q trunk; printf '%s\n' "$2" >"$R/$1"; git -C "$R" commit -qam "trunk: $1 private"
    git -C "$R" checkout -q lane; git -C "$R" rebase -q trunk >/dev/null 2>&1 || fail "rebase onto trunk ($1)"
  else trunk "$1" "${2:-x}"; fi
  forget; : >"$RUNS"; boxed b land E2E_STUB=1
  for p in api wui wui-e2e; do
    if [ "$(carried $p)" = yes ] && [ "$(runs $p)" = 0 ]; then out+=" $p=c"; elif [ "$(runs $p)" = 1 ] && [ -n "$(why $p)" ]; then out+=" $p=r"; else out+=" $p=?"; fi
  done; echo "${out# }"; rm -rf "$ROOT"
}
# case8 <name> <want> <parts8 args...>: the check, on a repo of its own, at most
# 4 at once; case8_end waits for all, prints them in order and counts the reds
n8=0
case8() {
  local name="$1" want="$2" out; shift 2; out="$ROOT/case8.$(printf %03d $n8)"; n8=$((n8 + 1))
  while [ "$(jobs -rp | wc -l)" -ge 4 ]; do wait -n; done
  ( trap - EXIT; eq "$name" "$want" "$(parts8 "$@")" ) >"$out" 2>&1 &
}
case8_end() {
  wait; local got; cat "$ROOT"/case8.*; got="$(cat "$ROOT"/case8.* | grep -c '^PASS: ')"
  fails=$((fails + n8 - got))
}
case8 "8. master touches none of their inputs: all carried" "api=c wui=c wui-e2e=c" csi-spl-doc/b.md
case8 "8. master touches csi-spl-api: api runs" "api=r wui=c wui-e2e=c" csi-spl-api/b.go
case8 "8. master touches csi-spl-rdb: api runs" "api=r wui=c wui-e2e=c" csi-spl-rdb/b.sql
case8 "8. master touches csi-spl-wui: all run (api greps it)" "api=r wui=r wui-e2e=r" csi-spl-wui/src/b.vue
case8 "8. master touches the cnf: all run" "api=r wui=r wui-e2e=r" csi-spl-cnf/csi-spl/dev.env.yaml
case8 "8. master touches the e2e mock: wui-e2e runs" "api=c wui=c wui-e2e=r" csi-spl-orc/src/bash/scripts/wui-e2e-mock-serve.sh
# 11. the inputs outside the parts' paths (SPL-9538, _pp_carry_ext)
case8 "11. docker-compose.yml: api runs" "api=r wui=c wui-e2e=c" docker-compose.yml
case8 "11. an orc run action: api runs" "api=r wui=c wui-e2e=c" csi-spl-orc/src/bash/run/b.func.sh
case8 "11. an orc lib: api runs" "api=r wui=c wui-e2e=c" csi-spl-orc/lib/bash/funcs/b.func.sh
case8 "11. the public-dataset allow-list: api runs" "api=r wui=c wui-e2e=c" csi-spl-orc/cnf/public-dataset/allow-list.v9.yaml
case8 "11. the suite's gate-slot helper: api runs" "api=r wui=c wui-e2e=c" csi-spl-iac/lib/bash/funcs/gate-slot.func.sh
case8 "11. the firebase render: wui-e2e runs" "api=c wui=c wui-e2e=r" csi-spl-orc/src/bash/scripts/render-wui-firebase-json.sh
case8 "11. the hub openapi.json: api, wui-e2e run" "api=r wui=c wui-e2e=r" csi-spl-api/src/go/spool-hub-api/internal/hub/openapi.json
case8 "11. a blog post: wui-e2e runs" "api=c wui=c wui-e2e=r" csi-spl-doc/blog/posts/p/en.md
case8 "11. a spec: wui-e2e runs" "api=c wui=c wui-e2e=r" csi-spl-doc/specs/001-x/tasks.md
case8 "11. the spec-progress action: api, wui-e2e run" "api=r wui=c wui-e2e=r" csi-spl-orc/src/bash/run/spl-spec-progress.func.sh
case8 "11. a public doc: wui, wui-e2e run" "api=c wui=r wui-e2e=r" csi-spl-doc/doc/md/p.md "<!-- public: true -->"
case8 "11. a doc public at the record's base, private now: wui, wui-e2e run" "api=c wui=r wui-e2e=r" csi-spl-doc/doc/md/p.md "now private" seed
case8 "11. example.env.yaml: api, wui run" "api=r wui=r wui-e2e=c" example.env.yaml
case8 "11. workflow 10: api runs" "api=r wui=c wui-e2e=c" .github/workflows/10_ci-quality.yml
case8 "11. the i18n-mask fixture: api runs" "api=r wui=c wui-e2e=c" $O/tests/fixtures/i18n-mask/a.json
case8 "11. a spawn-agents lib: api runs" "api=r wui=c wui-e2e=c" $O/features/spawn-agents/lib/b.inc.sh
case8 "11. the e2e font file: wui-e2e runs" "api=c wui=c wui-e2e=r" $O/scripts/wui-e2e-fonts.conf
case8 "11. the bundle budget script: wui-e2e runs" "api=c wui=c wui-e2e=r" $O/scripts/perf-budget.py
case8 "11. a script that names GOMODCACHE: api runs" "api=r wui=c wui-e2e=c" csi-spl-utl/src/bash/run/b.func.sh 'export GOMODCACHE="$T/mod"'
case8 "11. an iac run action that names typecheck: wui runs" "api=c wui=r wui-e2e=c" csi-spl-iac/src/bash/run/b.func.sh "pnpm run typecheck"
case8 "11. CONTROL: an iac run action without those words: all carried" "api=c wui=c wui-e2e=c" csi-spl-iac/src/bash/run/b.func.sh
case8 "11. CONTROL: a private doc: all carried" "api=c wui=c wui-e2e=c" csi-spl-doc/doc/md/p.md "private"
case8_end

# 12. the outside paths the parts' tests name, read from their text
TOP="$(cd "$TEST_DIR/../../../.." && pwd)"
# named <part>: repo-relative candidates, one per line. api: "../../../../x" and
# the Go join of the same (a glob gives its dir), bare csi-spl-orc left out (channel_move_test's dir:
# what it sources is listed by hand). wui*: '../x', '../../../x' and
# join(REPO|ROOT, 'x').
# wui-e2e: also $here/x of the mock serve, $tree/x and $1/x of the part's code,
# without the gate's own files (the record names the gate code).
named() {
  local w="$TOP/csi-spl-wui" js="s#^join[(](REPO|ROOT), *['\`]##; s#^['\`]([.][.]/)+##"
  local x='[.]?[A-Za-z0-9_][A-Za-z0-9_./-]*'
  local jre="join[(](REPO|ROOT), *['\`]$x|['\`]([.][.]/|[.][.]/[.][.]/[.][.]/)$x"
  case "$1" in
    api) grep -rhE --include='*_test.go' --include='*.sh' '[.][.]|repoRoot' "$TOP/csi-spl-api/src" |
           sed -E 's#repoRoot[(]t[)], *"#"../../../../#g; s#", *"#/#g; s#/[^/"]*[*][^"]*"#"#g' |
           grep -oE "([.][.]/){4,}$x" | sed -E 's#^([.][.]/)+##' | grep -vxE 'csi-spl-orc' ;;
    wui) grep -rhoE "$jre" "$w/tests/unit" | sed -E "$js" ;;
    wui-e2e) grep -hoE "$jre" "$w"/tests/e2e/*.test.mjs "$w"/src/node/{blog,roadmap,docs}/*.mjs | sed -E "$js"
      grep -oE '[$]here/[A-Za-z0-9_.-]+' "$TOP/$O/scripts/wui-e2e-mock-serve.sh" | sed "s#^.here#$O/scripts#"
      grep -oE '[$](tree|1)/csi-spl-[A-Za-z0-9_./-]+' "$RUN_DIR/check-pre-push-e2e.func.sh" | sed -E 's#^[^/]*/##' |
        grep -v '^csi-spl-iac/src/bash/run/check-pre-push' ;;
  esac
}
# gaps <part> [<path taken out of the lists>] -> the named repo paths no list covers.
# wui: files only, a dir there is the base of a name _pp_wui_external narrows.
gaps() {
  # shellcheck source=/dev/null
  ( . "$FUNC" >/dev/null 2>&1; _PP_TOP="$TOP"; n=0; all="$(named "$1" | sort -u)"
    lists=" $(_pp_paths "$1") $(_pp_carry_ext "$1") "; [ -z "${2:-}" ] || lists="${lists// $2 / }"
    set -f
    while IFS= read -r p; do
      p="${p%/}"; [ -n "$p" ] && [ -e "$TOP/$p" ] || continue
      [ "$1" = wui ] && [ -d "$TOP/$p" ] && continue
      # shellcheck disable=SC2086 # a list of paths
      n=$((n + 1)); _pp_touches "$p" $lists || echo "$p"
    done <<<"$all"
    [ "$n" -gt 0 ] || echo "no path found: the reader is broken" ) | paste -sd' ' -
}
for p in api wui wui-e2e; do eq "12. $p: every outside path its tests name is listed" "" "$(gaps $p)"; done
for p in "api example.env.yaml" "api .github/workflows/10_ci-quality.yml" "api $O/tests/fixtures/i18n-mask" \
  "api csi-spl-orc/cnf/public-dataset" "wui example.env.yaml" "wui-e2e $O/scripts/wui-e2e-fonts.conf" "wui-e2e $O/scripts/perf-budget.py"; do
  # shellcheck disable=SC2086 # "<part> <path>"
  eq "12. CONTROL: $p taken out is named" yes "$([[ "$(gaps $p)" == "${p#* }"* ]] && echo yes || gaps $p)"
done

# 9. a part that is never carried
start; gate PRE_PUSH_CARRY_SHARE=1 PRE_PUSH_REF=review PRE_PUSH_CARRY_PARTS="hygiene orc"
eq "9. hygiene writes no record" 0 "$(git -C "$BARE" log --glob="$NS/*" --format=%s | grep -c '^v1 hygiene ')"
boxed b land PRE_PUSH_CARRY_PARTS="hygiene orc"
eq "9. ... and runs at the land" yes "$(grep -q ' PART hygiene PASS ' "$LOG" && echo yes || echo no)"

# 10. a test file's own helper functions
own_fn() {  # <line the lane's test gains>
  start; printf '%s\n' "$1" >>"$R/$O/tests/carry-lib.tst.sh"; git -C "$R" commit -qam "lane: test"
  boxed a review; trunk "$O/tests/carry-far.tst.sh" "check_it() { :; }"; forget; : >"$RUNS"; boxed b land; }
own_fn "check_it"; eq "10. a function master's new test defines is no shared input" yes "$(carried)"
own_fn ". ./carry-far.tst.sh"; eq "10. CONTROL: the lane's test sources that file -> orc runs" 1 "$(runs)"

echo "-- check-pre-push-carry-share.tst.sh: $fails failed"
[ "$fails" -eq 0 ]

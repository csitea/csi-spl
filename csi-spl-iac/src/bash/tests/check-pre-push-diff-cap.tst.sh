#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the diff-cap part of do_check_pre_push (spec 208 section 3.1,
#          SPL-9256), on a throwaway repo and its bare origin:
#   1. planned on every tier, kept by a review run   2. 200 -> PASS, 201 -> FAIL
#   3. what counts   4. the limit of the base only; none or 0 = off, malformed
#   = FAIL   5. reverts   6. the pass of whole review branches   7. edge cases
#   8. the owner's waiver, against a stub hub and the base's diff_cap_waiver_from
#------------------------------------------------------------------------------
set -uo pipefail
unset "${!GIT_@}" "${!PRE_PUSH_@}" 2>/dev/null || true
RUN_DIR=$(cd "$(dirname "$0")/../run" && pwd)
fails=0; do_log() { :; }
# shellcheck source=../run/check-pre-push.func.sh
. "$RUN_DIR/check-pre-push.func.sh"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
ROOT=$(mktemp -d); trap 'rm -rf "$ROOT"' EXIT; R="$ROOT/r"; CNF=csi-spl-cnf/csi-spl/all.env.yaml
g() { git -C "$R" "$@"; }
put() { mkdir -p "$(dirname "$R/$1")"; seq -f "${3:-l} %g" "$2" >"$R/$1"; }  # <path> <lines> [word]
commit() { g add -A; g commit -qm "$1"; }
fresh() { g checkout -q -B work origin/master; }
review() { g push -q origin "HEAD:review/$1"; }
want() {  # <case> <PASS|FAIL|WARN> <text in the line>
  local out rc=0; out="$(_pp_part_diff_cap "$R" 2>&1)" || rc=$?
  if [[ "$out" == "diff-cap: $2 "*"$3"* && "$(wc -l <<<"$out")" == 1 && "$rc" == "$([[ "$2" == FAIL ]] && echo 1 || echo 0)" ]]; then echo "PASS: $1"
  else echo "FAIL: $1 -- rc=$rc $out"; fails=$((fails + 1)); fi
}
git init -q --bare "$ROOT/o"; git init -q -b master "$R"; g remote add origin "$ROOT/o"
mkdir -p "$R/csi-spl-orc"; export HUB="$ROOT/hub"; mkdir "$HUB"
# the stub hub: $HUB/<uuid> = "<from>|<copied, revoked or empty>|<body>"; DOWN=1 = no answer
cat >"$R/csi-spl-orc/run" <<'SH'
#!/usr/bin/env bash
[[ -z "${DOWN:-}" && "$ENV $*" == "prd -a do_spl_db_query" ]] || { echo "FATAL hub-secret"; exit 1; }
id="$(grep -oE '[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}' <<<"$SQL")"; [[ -e "$HUB/$id" ]] || exit 0
IFS='|' read -r who how body <"$HUB/$id"; [[ -n "$how" && "$SQL" == *"$how"* ]] && exit 0
echo " DCW|$who|$(base64 -w0 <<<"$body")"
SH
chmod +x "$R/csi-spl-orc/run"
put old.sh 300 old; put ctx.sh 9; commit seed; g branch precap
mkdir -p "$R/${CNF%/*}"; printf 'env:\n  prepush:\n    diff_cap_lines: 200\n    diff_cap_waiver_from: HUM-10\n' >"$R/$CNF"; commit cap; g push -q origin master

for t in fast full; do
  p="$(PRE_PUSH_PLAN=1 PRE_PUSH_TIER=$t PRE_PUSH_TREE="$R" do_check_pre_push 2>/dev/null)"
  if [[ "$p" == *"arch diff-cap"* && " $_PP_REVIEW_PARTS_DEFAULT " == *" diff-cap "* ]]; then echo "PASS: 1 $t plan"; else echo "FAIL: 1 $t plan -- $p"; fails=$((fails + 1)); fi
done
fresh; put a.sh 200; commit a; want "2 200 lines" PASS "200 changed lines, limit 200"
put a.sh 201; commit a; want "2 201 lines, with how to split" FAIL "201 changed lines, limit 200, no waiver. Split: "
fresh; want "3 an empty diff" PASS "0 changed"
fresh; g rm -q old.sh; commit del; want "3 a deletion counts" FAIL "300 changed"
fresh; g mv old.sh new.sh; head -c 9000 /dev/urandom >"$R/b.bin"; commit mv; want "3 a pure rename and a binary file are 0" PASS "0 changed"
fresh; for f in csi-spl-doc/specs/1/s.md csi-spl-wui/i18n/locales/fi.json x/a.tfvars x/go.sum pnpm-lock.yaml b.lock c.svg; do put "$f" 260; done
commit skip; want "3 the skipped files" PASS "0 changed"
fresh; put csi-spl-doc/doc/a.md 110; put x/a.tst.sh 110; commit doc; want "3 another doc and a test count" FAIL "220 changed"
fresh; sed -i 's/200/999/' "$R/$CNF"; put a.sh 210; commit raise; want "4 its own limit" FAIL "212 changed lines, limit 200"
g checkout -q -B off; for v in 0 null x -5; do
  echo "env: {prepush: {diff_cap_lines: $v}}" >"$R/$CNF"; g commit -qam "off $v"; g branch -f offb; put z.sh 300 "$v"; commit z
  if [[ $v == [0n]* ]]; then PRE_PUSH_BASE=offb want "4 limit $v is off" PASS "no limit"; else PRE_PUSH_BASE=offb want "4 limit $v is malformed" FAIL "not a whole number"; fi
done

fresh; put big.sh 400; commit big; g push -q origin work:master; big="$(g rev-parse HEAD)"
g revert --no-edit HEAD >/dev/null; want "5 a revert" PASS "400 changed"
fresh; { seq -f 'l %g' 250; seq -f 'other %g' 150; } >"$R/big.sh"; g commit -qam 'Revert "big"' -m "This reverts commit $big."; want "5 a rewrite named a revert" FAIL "300 changed"

g checkout -q -B work precap; put one.sh 250; sed -i 's/l 5/mine/' "$R/ctx.sh"; commit one; want "6 not on a review branch" FAIL "252 changed"
review one; one="$(g rev-parse HEAD)"
fresh; put two.sh 150; commit two; review two; two="$(g rev-parse HEAD)"
fresh; sed -i 's/l 7/theirs/' "$R/ctx.sh"; commit trunk; g push -q origin work:master
g cherry-pick "$one" >/dev/null; want "6 a rebased lander of a branch from before the limit" PASS "252 changed"
put more.sh 1; commit more; want "6 one more commit" FAIL "253 changed"
fresh; put six.sh 150; commit six; review six; six="$(g rev-parse HEAD)"
fresh; g cherry-pick "$two" "$six" >/dev/null; want "6 two whole branches of 150, rebased: a land train" PASS "300 changed"
g merge -q --no-ff -m m "$one" &>/dev/null; want "6 a merge commit in the push" FAIL "changed"
# each branch below is pushed with no gate, as one that skipped the part
fresh; put three.sh 250; commit three; review three; want "6 a 250-line branch gives no pass" FAIL "250 changed"
fresh; put four.sh 150; commit four; review four; put five.sh 150; commit five; review five
want "6 two jobs of 150 stacked on one branch" FAIL "300 changed"
fresh; put c1.sh 500; commit c1; c1="$(g rev-parse HEAD)"; g revert --no-edit HEAD >/dev/null; review tmp
fresh; g cherry-pick "$c1" >/dev/null; want "6 W1: +500 and its revert on a branch, the +500 alone" FAIL "500 changed"
fresh; put p.sh 150; commit p1; p1="$(g rev-parse HEAD)"; put p.sh 300; commit p2; p2="$(g rev-parse HEAD)"; put p.sh 100; commit p3; p3="$(g rev-parse HEAD)"; review net
fresh; g cherry-pick "$p1" "$p2" >/dev/null; want "6 W1: +150 +150 -200 on a branch, the first two alone" FAIL "300 changed"
g cherry-pick "$p3" "$six" >/dev/null; want "6 that branch whole, with another: a land train" PASS "250 changed"

id=11111111-2222-4333-8444-55555555555
hub() { echo "$2" >"$HUB/$id$1"; }
w() { PRE_PUSH_DIFF_CAP_WAIVER="$id$1" want "8 $2" "$3" "$4"; }
hub 1 "HUM-10||Yes, no split: diff cap waived for SPL-77 private-text"; hub 2 "c-001||diff cap waived for SPL-77"
hub 3 "HUM-10||diff cap waived for SPL-778"; hub 4 "HUM-10||no diff cap for SPL-77"; hub 5 "HUM-24||diff cap waived for SPL-77"
hub 6 "HUM-101||diff cap waived for SPL-77"; hub 7 "HUM-10|copied_from is null|diff cap waived for SPL-77"
hub 8 "HUM-10|revoked_at is null|diff cap waived for SPL-77"; hub a "HUM-10||SPL-77 is fine"
hub b "HUM-10||the diff cap stays for SPL-77"; hub c "HUM-10||we don’t lift the diff cap for SPL-77"
fresh; put w.sh 201; commit "feat(iac, SPL-77): w"
w 1 "the owner's waiver" PASS "limit 200: owner waiver 11111111"; w 9 "an unknown message" FAIL "11111111 is not on the prd hub"
w 2 "an agent's message" FAIL "not from the owner"; w 5 "another human" FAIL "not from the owner"; w 6 "a longer human id" FAIL "not from the owner"
w 7 "a copied message" FAIL "not on the prd hub"; w 8 "a revoked message" FAIL "not on the prd hub"
w 3 "another issue's waiver" FAIL "does not waive"; w a "no 'diff cap' in it" FAIL "does not waive"
for m in 4 b c; do w $m "an owner's no ($m)" FAIL "does not waive"; done
w "" "a short id" FAIL "waiver 11111111 is not a full message uuid"; DOWN=1 w 1 "the hub cannot be read" FAIL "hub read failed"
if out="$(PRE_PUSH_DIFF_CAP_WAIVER="${id}1" _pp_part_diff_cap "$R"; PRE_PUSH_DIFF_CAP_WAIVER="${id}3" _pp_part_diff_cap "$R"; DOWN=1 PRE_PUSH_DIFF_CAP_WAIVER="${id}1" _pp_part_diff_cap "$R")"
  [[ "$out" == *"${id:0:13}"* || "$out" == *private-text* || "$out" == *hub-secret* ]]; then echo "FAIL: 8 no text, credential or full id in a line -- $out"; fails=$((fails + 1)); else echo "PASS: 8 no text, credential or full id in a line"; fi
g commit -q --amend -m "feat(iac): w"; w 1 "a push with no issue key" FAIL "does not waive"
put v.sh 150; commit "feat(iac, SPL-77): v"; g commit -q --amend -m "feat(iac, SPL-77): v" -m "Diff-cap-waiver: ${id}1"; v="$(g rev-parse HEAD)"
want "8 the trailer" PASS "owner waiver 11111111"; review waived
fresh; g cherry-pick "$v^" "$v" "$two" "$six" >/dev/null; want "8 a waived branch whole in a land train" PASS "whole review branches"
fresh; g cherry-pick "$v^" >/dev/null; want "8 a part of a waived branch" FAIL "201 changed"
fresh; put u.sh 201; commit "feat(iac, SPL-77): u"; g commit -q --amend -m "feat(iac, SPL-77): u" -m "Diff-cap-waiver: ${id}5"; review unwaived
want "8 a branch with a refused waiver gives no pass" FAIL "not from the owner"
fresh; sed -i 's/HUM-10/HUM-24/' "$R/$CNF"; put w.sh 201; commit "feat(iac, SPL-77): own waiver"
w 5 "its own waiver_from" FAIL "not from the owner (HUM-10)"; w 1 "the base's waiver_from" PASS "owner waiver"
for v in "" null x HUM-; do
  g checkout -q -B off origin/master; sed -i "s/_from: .*/_from: $v/" "$R/$CNF"; [[ -n "$v" ]] || sed -i /_from:/d "$R/$CNF"
  g commit -qam "from $v"; g branch -f offb; put w.sh 201; commit "feat(iac, SPL-77): w"
  PRE_PUSH_BASE=offb w 1 "waiver_from '$v'" FAIL "no valid env.prepush.diff_cap_waiver_from"
done

fresh; g checkout -q --orphan lone; commit lone; want "7 no merge base" WARN "no merge base"
git clone -q --depth 1 --single-branch "file://$ROOT/o" "$ROOT/s"; put "../s/a.sh" 201; git -C "$ROOT/s" add -A; git -C "$ROOT/s" commit -qm s
R="$ROOT/s" want "7 a shallow single-branch clone counts" FAIL "201 changed"
fresh; g cherry-pick "$two" "$six" >/dev/null; g remote set-url origin "$ROOT/gone"
want "7 origin not reached, the local copy passes" WARN "passed on the local origin/review/*"
g cherry-pick "$c1" >/dev/null; want "7 origin not reached, a refusal" FAIL "origin not reached"

echo "check-pre-push-diff-cap: $fails failure(s)"; ((fails == 0))

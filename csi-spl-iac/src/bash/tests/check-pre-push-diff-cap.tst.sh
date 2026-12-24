#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the diff-cap part of do_check_pre_push (spec 208 section 3.1,
#          SPL-9256), on a throwaway repo, its bare origin and a stub hub:
#   1. planned on every tier, kept by a review run   2. 199, 200 -> PASS, 201
#   -> FAIL   3. deletions count, a pure rename and the skipped files do not
#   4. a push cannot raise its own limit; no key or 0 = off   5. a revert
#   passes, a fake one fails   6. a rebased head or a train of review branches
#   that kept the limit (or predate it) passes, one that did not fails
#   7. the waiver, checked against the hub and the base's diff_cap_waiver_from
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
want() {  # <case> <PASS|FAIL> <text in the line>
  local out rc=0; out="$(_pp_part_diff_cap "$R" 2>&1)" || rc=$?
  if [[ "$out" == *"diff-cap: $2 "*"$3"* && "$rc" == "$([[ "$2" == PASS ]] && echo 0 || echo 1)" ]]; then echo "PASS: $1"
  else echo "FAIL: $1 -- rc=$rc $out"; fails=$((fails + 1)); fi
}
git init -q --bare "$ROOT/o"; git init -q -b master "$R"; g remote add origin "$ROOT/o"
mkdir -p "$R/csi-spl-cnf/csi-spl" "$R/csi-spl-orc"
put old.sh 300 old; put ctx.sh 9 # below, the stub hub: $HUB/<uuid> = "<from>|<body>"; DOWN=1 = no answer
cat >"$R/csi-spl-orc/run" <<'SH'
#!/usr/bin/env bash
[[ -z "${DOWN:-}" ]] || exit 1
id="$(grep -oE '[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}' <<<"$SQL")"
[[ ! -e "$HUB/$id" ]] || echo " DCW|$(cut -d'|' -f1 "$HUB/$id")|$(cut -d'|' -f2- "$HUB/$id" | base64 -w0)"
SH
chmod +x "$R/csi-spl-orc/run"; export HUB="$ROOT/hub"; mkdir "$HUB"
commit seed; g branch precap
printf 'env:\n  prepush:\n    diff_cap_lines: 200\n    diff_cap_waiver_from: HUM-10\n' >"$R/$CNF"; commit cap; g push -q origin master

for t in fast full; do
  p="$(PRE_PUSH_PLAN=1 PRE_PUSH_TIER=$t PRE_PUSH_TREE="$R" do_check_pre_push 2>/dev/null)"
  if [[ "$p" == *"arch diff-cap"* && " $_PP_REVIEW_PARTS_DEFAULT " == *" diff-cap "* ]]; then echo "PASS: 1 $t plan"; else echo "FAIL: 1 $t plan -- $p"; fails=$((fails + 1)); fi
done
for n in 199 200 201; do
  fresh; put a.sh "$n"; commit "a $n"
  want "2 $n lines" "$([[ $n == 201 ]] && echo FAIL || echo PASS)" "$n changed lines, limit 200"
done
fresh; g rm -q old.sh; commit del; want "3 a deletion counts" FAIL "300 changed"
fresh; g mv old.sh new.sh; commit mv; want "3 a pure rename is 0" PASS "0 changed"
fresh; for f in csi-spl-doc/specs/1/s.md csi-spl-wui/i18n/locales/fi.json x/a.tfvars x/go.sum pnpm-lock.yaml b.lock c.svg; do put "$f" 260; done
commit skip; want "3 the skipped files" PASS "0 changed"
fresh; put csi-spl-doc/doc/a.md 260; commit doc; want "3 another doc counts" FAIL "260 changed"
fresh; sed -i 's/200/999/' "$R/$CNF"; put a.sh 210; commit raise; want "4 its own limit" FAIL "212 changed lines, limit 200"
g checkout -q -B off; for v in 0 null; do
  echo "env: {prepush: {diff_cap_lines: $v}}" >"$R/$CNF"; g commit -qam "off $v"; g branch -f offb; put z.sh 300 "$v"; commit z
  PRE_PUSH_BASE=offb want "4 limit $v is off" PASS "no limit"
done

fresh; put big.sh 400; commit big; g push -q origin work:master; big="$(g rev-parse HEAD)"
g revert --no-edit HEAD >/dev/null; want "5 a revert" PASS "400 changed"
fresh; g rm -q old.sh; g commit -qm 'Revert "big"' -m "This reverts commit $big."; want "5 a fake revert" FAIL "300 changed"
fresh; { seq -f 'l %g' 250; seq -f 'other %g' 150; } >"$R/big.sh"; g commit -qam 'Revert "big"' -m "This reverts commit $big."; want "5 a rewrite named a revert" FAIL "300 changed"

g checkout -q -B work precap; put one.sh 250; sed -i 's/l 5/mine/' "$R/ctx.sh"; commit one; want "6 not on a review branch" FAIL "252 changed"
g push -q origin work:review/one; one="$(g rev-parse HEAD)"
fresh; put two.sh 150; commit two; g push -q origin work:review/two; two="$(g rev-parse HEAD)"
fresh; sed -i 's/l 7/theirs/' "$R/ctx.sh"; commit trunk; g push -q origin work:master
g cherry-pick "$one" >/dev/null; want "6 a rebased reviewed head from before the cap" PASS "252 changed"
g cherry-pick "$two" >/dev/null; want "6 a train of two" PASS "402 changed"
put more.sh 1; commit more; want "6 one more commit" FAIL "403 changed"

# each branch below is pushed with no gate, as one that skipped the part
fresh; put three.sh 250; commit three; g push -q origin work:review/three
want "6 a branch over the limit that skipped the part" FAIL "250 changed"
g commit -q --amend -m "feat(iac, SPL-77): three"; want "6 its lander" FAIL "250 changed"
fresh; put four.sh 150; commit four; g push -q origin work:review/four; put five.sh 150; commit five; g push -q origin work:review/five
want "6 a second job stacked on the first" FAIL "300 changed"
fresh; put six.sh 150; commit six; g push -q origin work:review/six; six="$(g rev-parse HEAD)"
fresh; g cherry-pick "$two" "$six" >/dev/null; want "6 two jobs, each within the limit" PASS "300 changed"

fresh; put w.sh 201; commit "feat(iac, SPL-77): w"
id=11111111-2222-4333-8444-55555555555
hub() { echo "$2" >"$HUB/$id$1"; }
hub 1 "HUM-10|Yes, no split: diff cap waived for SPL-77"; hub 2 "c-001|diff cap waived for SPL-77"
hub 3 "HUM-10|diff cap waived for SPL-778"; hub 4 "HUM-10|do not lift the diff cap for SPL-77"
hub 5 "HUM-24|diff cap waived for SPL-77"; hub 6 "HUM-101|diff cap waived for SPL-77"
w() { PRE_PUSH_DIFF_CAP_WAIVER="$id$1" want "7 $2" "$3" "$4"; }
w 1 "the owner's waiver" PASS "owner waiver 11111111"; w 9 "an unknown message" FAIL "not on the prd hub"
w 2 "an agent's message" FAIL "not from the owner"; w 5 "another human" FAIL "not from the owner"; w 6 "a longer id" FAIL "not from the owner"
w 3 "another issue's waiver" FAIL "does not say"; w 4 "an owner's no" FAIL "does not say"
w "" "no full uuid" FAIL "not a full message uuid"; DOWN=1 w 1 "the hub is down" FAIL "hub read failed"
g commit -q --amend -m "feat(iac, SPL-77): w" -m "Diff-cap-waiver: ${id}1"; want "7 the trailer" PASS "owner waiver"
g push -q origin work:review/w; w="$(g rev-parse HEAD)"
fresh; g cherry-pick "$w" "$two" >/dev/null; want "7 a train with a waived branch" PASS "351 changed"
fresh; sed -i 's/HUM-10/HUM-24/' "$R/$CNF"; put w.sh 201; commit "feat(iac, SPL-77): own waiver"
w 5 "its own waiver_from" FAIL "not from the owner (HUM-10)"; w 1 "the base's waiver_from" PASS "owner waiver"
for v in "" null x HUM-; do
  g checkout -q -B off origin/master; sed -i "s/_from: .*/_from: $v/" "$R/$CNF"; [[ -n "$v" ]] || sed -i /_from:/d "$R/$CNF"
  g commit -qam "from $v"; g branch -f offb; put w.sh 201; commit "feat(iac, SPL-77): w"
  PRE_PUSH_BASE=offb w 1 "waiver_from '$v'" FAIL "no valid env.prepush.diff_cap_waiver_from"
done

echo "check-pre-push-diff-cap: $fails failure(s)"; ((fails == 0))

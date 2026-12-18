#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the private overlay library (SPL-1874,
#          csi-spl-iac/lib/bash/funcs/spl-private-cnf.func.sh) over a
#          SYNTHETIC overlay (no real hidden name is in this file):
#   1. resolve: every placeholder becomes its slug, a public word is kept,
#      a placeholder that is a prefix of another (01 / 011) is not mixed up
#   2. a missing overlay FAILS FAST and names the file; nothing is written
#   3. a placeholder the overlay does not map fails; nothing is written
#   4. a malformed or duplicate overlay line fails (never a partial map)
#   5. token / add: a hidden slug -> its placeholder, a public one -> itself;
#      add appends the next placeholder, once
#   6. gate patterns: a word slug matches as a word only; a forms_only slug
#      matches as a workspace-list entry, a DNS record name and a tenant host,
#      never as the plain word; the boundaries are Unicode letters and
#      digits under the gate's UTF-8 locale (SPL-4249); the word slugs
#      share one lookbehind and one lookahead (perf round 9 row 01)
#      5d. SPL-8318: add refuses (rc 3) a slug that is a word in the tracked
#      tree; files the gate skips, a longer word, an accented neighbour and an
#      untracked file are no hit; a forms_only slug is added; a tree that
#      cannot be searched adds nothing
#      5e. SPL-8460: no FATAL of the add names the value it was given (a
#      line that does not read back, a value that is not a slug)
#   7. the tracked cnf of this repo: every placeholder it names is a token
#      shape the resolver knows (no stray ws-hidden-x form)
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
LIB="$PROJ_ROOT/lib/bash/funcs/spl-private-cnf.func.sh"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0
# shellcheck source=/dev/null
source "$LIB" || { echo "FAIL: cannot source $LIB"; exit 1; }

export SPL_PRIVATE_CNF="$T/overlay.yaml"
cat >"$SPL_PRIVATE_CNF" <<'EOF'
# synthetic
workspaces:
  ws-hidden-01: zz-alpha
  ws-hidden-02: zz-beta   # a comment
  ws-hidden-11: zz-gamma
forms_only:
  - zz-beta
orgs:
  - zz-org
deny:
  - '(?i)zz-delta'
EOF

# the tree spl_private_add searches: synthetic (this file names the zz-* slugs)
export SPL_PRIVATE_TREE="$T/tree"
mkdir -p "$SPL_PRIVATE_TREE/sub"; git init -q "$SPL_PRIVATE_TREE"
printf 'The zz-plain word. zz-forms too. zz-longer here, xízz-acc there.\n' >"$SPL_PRIVATE_TREE/README.md"
printf 'ZZ-Plain in capitals\n' >"$SPL_PRIVATE_TREE/sub/LICENSE"
printf 'zz-skipped\n' | tee "$SPL_PRIVATE_TREE/CLAUDE.md" >"$SPL_PRIVATE_TREE/sub/AGENTS.md"
git -C "$SPL_PRIVATE_TREE" add -A
printf 'zz-untracked\n' >"$SPL_PRIVATE_TREE/notes.txt"

# --- 1. resolve ---------------------------------------------------------------
printf 'workspaces = ["t1", "ws-hidden-01", "ws-hidden-11"]\nhost = "ws-hidden-02.example.test"\nkeep = "csitea"\nenv = "t1,ws-hidden-01,ws-hidden-02"\n' >"$T/in.tfvars"
spl_private_resolve "$T/in.tfvars" "$T/out.tfvars"; rc=$?
[[ $rc -eq 0 ]] && grep -qxF 'workspaces = ["t1", "zz-alpha", "zz-gamma"]' "$T/out.tfvars" &&
  grep -qxF 'host = "zz-beta.example.test"' "$T/out.tfvars" && grep -qxF 'keep = "csitea"' "$T/out.tfvars" &&
  grep -qxF 'env = "t1,zz-alpha,zz-beta"' "$T/out.tfvars" &&
  pass "1. every placeholder resolves (adjacent ones too), 01 and 11 stay apart, a public slug is kept" ||
  fail "1. resolve rc=$rc: $(cat "$T/out.tfvars" 2>/dev/null)"
[[ "$(stat -c %a "$T/out.tfvars")" == 600 ]] && pass "1. the resolved file is mode 600" || fail "1. mode $(stat -c %a "$T/out.tfvars")"
spl_private_has_tokens "$T/in.tfvars" && ! spl_private_has_tokens "$T/out.tfvars" &&
  pass "1. has_tokens: the public file has them, the resolved one none" || fail "1. has_tokens"

# --- 2. missing overlay -------------------------------------------------------
out=$(SPL_PRIVATE_CNF="$T/nope.yaml" spl_private_resolve "$T/in.tfvars" "$T/out2.tfvars" 2>&1); rc=$?
[[ $rc -ne 0 && ! -e "$T/out2.tfvars" && "$out" == *"FATAL the private overlay is missing: $T/nope.yaml"* ]] &&
  pass "2. a missing overlay fails fast, names the file, writes nothing" || fail "2. rc=$rc out=$out"

# --- 3. an unmapped placeholder -----------------------------------------------
printf 'w = ["ws-hidden-01", "ws-hidden-07"]\n' >"$T/in3.tfvars"
out=$(spl_private_resolve "$T/in3.tfvars" "$T/out3.tfvars" 2>&1); rc=$?
[[ $rc -ne 0 && ! -e "$T/out3.tfvars" && "$out" == *"ws-hidden-07"* ]] &&
  pass "3. an unmapped placeholder fails, named, nothing written" || fail "3. rc=$rc out=$out"

# --- 4. malformed / duplicate overlay lines -----------------------------------
for bad in '  ws-hidden-03 zz-x' '  ws-hidden-01: zz-other' '  ws-hidden-04: zz-alpha' '  wsx-1: zz-y'; do
  { cat "$SPL_PRIVATE_CNF"; } | awk -v b="$bad" '{print} /^workspaces:/{print b}' >"$T/bad.yaml"
  if SPL_PRIVATE_CNF="$T/bad.yaml" spl_private_map >/dev/null 2>&1; then fail "4. accepted: '$bad'"; else pass "4. refused: '$bad'"; fi
done

# --- 5. token / add -------------------------------------------------------------
[[ "$(spl_private_token zz-gamma)" == ws-hidden-11 && "$(spl_private_token csitea)" == csitea ]] &&
  pass "5. token: hidden -> placeholder, public -> itself" || fail "5. token"
cp "$SPL_PRIVATE_CNF" "$T/keep.yaml"
t1=$(spl_private_add zz-new); t2=$(spl_private_add zz-new)
[[ "$t1" == ws-hidden-12 && "$t2" == ws-hidden-12 && "$(grep -c 'zz-new' "$SPL_PRIVATE_CNF")" == 1 ]] &&
  [[ "$(spl_private_list forms_only)" == zz-beta ]] && [[ "$(stat -c %a "$SPL_PRIVATE_CNF")" == 600 ]] &&
  pass "5. add: the next placeholder, once, inside workspaces:, file kept 600" || fail "5. add $t1 $t2: $(cat "$SPL_PRIVATE_CNF")"
# 5b. spec 158 H4: the reserve's comment rides the line; the map ignores it
t3=$(spl_private_add zz-res 'reserved 2026-11-24T14:00:00Z')
grep -qxF '  ws-hidden-13: zz-res  # reserved 2026-11-24T14:00:00Z' "$SPL_PRIVATE_CNF" && [[ "$t3" == ws-hidden-13 ]] &&
  [[ "$(spl_private_token zz-res)" == ws-hidden-13 ]] &&
  pass "5b. add with a comment: the line carries '# reserved <ts>', the map reads it as a plain line" || fail "5b. comment add $t3: $(cat "$SPL_PRIVATE_CNF")"
[[ "$(spl_private_reserved_at zz-res)" == 2026-11-24T14:00:00Z && "$(spl_private_reserved_at ws-hidden-13)" == 2026-11-24T14:00:00Z ]] &&
  r=$(spl_private_reserved_at zz-new) && [[ -z "$r" ]] && ! spl_private_reserved_at zz-none >/dev/null &&
  pass "5b. reserved_at: by slug or placeholder; a hand-added line reads empty; an unknown slug fails" || fail "5b. reserved_at"
out=$(spl_private_add zz-bad 'x; rm -rf /' 2>&1); rc=$?
[[ $rc -ne 0 ]] && ! grep -q zz-bad "$SPL_PRIVATE_CNF" && pass "5b. CONTROL: a comment with shell characters is refused, nothing added" || fail "5b. bad comment rc=$rc: $out"
# 5c. the lock: two adds at once take two numbers, no line lost; a held lock
# refuses after SPL_PRIVATE_LOCK_WAIT (the red control of the lock itself)
for s in zz-p1 zz-p2 zz-p3 zz-p4; do spl_private_add "$s" >"$T/add-$s.out" & done; wait
nums=$(cat "$T"/add-zz-p*.out | sort -u | wc -l)
[[ "$nums" == 4 && "$(grep -cE '^  ws-hidden-[0-9]+: zz-p[1-4]$' "$SPL_PRIVATE_CNF")" == 4 ]] && spl_private_map >/dev/null &&
  pass "5c. four concurrent adds: four placeholders, four lines, a valid map" || fail "5c. concurrent: $nums: $(cat "$SPL_PRIVATE_CNF")"
exec {held}>"$SPL_PRIVATE_CNF.lock"; flock "$held"
out=$(SPL_PRIVATE_LOCK_WAIT=1 spl_private_add zz-locked 2>&1); rc=$?
exec {held}>&-
[[ $rc -ne 0 && "$out" == *"another writer holds"* ]] && ! grep -q zz-locked "$SPL_PRIVATE_CNF" &&
  pass "5c. CONTROL: a held lock -> the add waits, then refuses and adds nothing" || fail "5c. held lock rc=$rc: $out"
# 5d. a word of the tracked tree is refused (SPL-8318)
cp "$SPL_PRIVATE_CNF" "$T/before5d.yaml"
out=$(LC_ALL=C spl_private_add zz-plain 2>&1); rc=$?
[[ $rc -eq 3 && "$(wc -l <<<"$out")" == 1 && "$out" == "FATAL "*"a word in 2 tracked file(s)"*forms_only* && "$out" != *zz-plain* ]] &&
  cmp -s "$SPL_PRIVATE_CNF" "$T/before5d.yaml" &&
  pass "5d. a plain word of the tree: rc 3, one line with no name, nothing added" || fail "5d. word rc=$rc: $out"
for s in zz-long zz-acc zz-skipped zz-untracked; do
  out=$(LC_ALL=C spl_private_add "$s" 2>&1); rc=$?
  [[ $rc -eq 0 && "$out" == ws-hidden-* ]] && pass "5d. CONTROL: $s is no word the gate would hit: added" || fail "5d. $s rc=$rc: $out"
done
awk '{ print } /^forms_only:/ { print "  - zz-forms" }' "$T/before5d.yaml" >"$SPL_PRIVATE_CNF"
out=$(spl_private_add zz-forms 2>&1); rc=$?
[[ $rc -eq 0 && "$out" == ws-hidden-* ]] && pass "5d. CONTROL: a word a person listed under forms_only: added" || fail "5d. forms rc=$rc: $out"
cp "$T/before5d.yaml" "$SPL_PRIVATE_CNF"
out=$(SPL_PRIVATE_TREE="$T/no-tree" spl_private_add zz-nt 2>&1); rc=$?
[[ $rc -eq 1 && "$out" == *"cannot be searched"* ]] && cmp -s "$SPL_PRIVATE_CNF" "$T/before5d.yaml" &&
  pass "5d. a tree that cannot be searched: refused, nothing added" || fail "5d. no tree rc=$rc: $out"
[[ "$(SPL_PRIVATE_TREE="$T/no-tree" spl_private_add zz-alpha)" == ws-hidden-01 ]] &&
  pass "5d. an already hidden slug keeps its placeholder, no search" || fail "5d. existing slug"
# 5e. SPL-8460 N3: no FATAL of the add names the slug it was given. A line
# that does not read back (the token lookup after the write is stubbed to
# miss) and a value that is not a slug are each refused without the value
cp "$T/before5d.yaml" "$SPL_PRIVATE_CNF"
out=$( spl_private_token() { printf '%s\n' "$1"; }; spl_private_add zz-notake 2>&1 ); rc=$?
[[ $rc -eq 1 && "$out" == "FATAL "*"did not take"* && "$out" != *zz-notake* ]] &&
  pass "5e. an add that does not read back: rc 1, its FATAL names no slug" || fail "5e. did not take rc=$rc: $out"
out=$(spl_private_add 'Zz-Upper' 2>&1); rc=$?
[[ $rc -eq 1 && "$out" == "FATAL not a workspace slug"* && "$out" != *Zz-Upper* ]] && ! grep -qi zz-upper "$SPL_PRIVATE_CNF" &&
  pass "5e. a value that is not a slug: refused, its FATAL does not echo it" || fail "5e. bad slug rc=$rc: $out"
cp "$T/keep.yaml" "$SPL_PRIVATE_CNF"

# --- 6. gate patterns -----------------------------------------------------------
pats=$(spl_private_gate_patterns example.test); rc=$?
alt=$(paste -sd'|' <<<"$pats")
hit() { grep -qP "$alt" <<<"$1"; }
[[ $rc -eq 0 ]] && hit 'owner zz-alpha said' && hit 'zz-gamma-utl' && hit 'a zz-delta line' && hit 'Zz-Alpha' &&
  pass "6. a word slug and a deny entry match, any case" || fail "6. word: $pats"
! hit 'zz-alphabet' && ! hit 'xzz-alpha' && pass "6. a word slug only as a word" || fail "6. word boundary"
# perf round 9 row 01: the word slugs share ONE lookbehind / lookahead, in
# map order (one per word slug tried the boundary once per slug per position)
nlb=$(grep -oF '(?<![\p{L}\p{N}])' <<<"$pats" | wc -l)
[[ "$nlb" == 1 ]] && grep -qxF '(?i)(?<![\p{L}\p{N}])(?:zz-alpha|zz-gamma)(?![\p{L}\p{N}])' <<<"$pats" &&
  pass "6. the word slugs share one lookaround, in map order" || fail "6. word lookbehinds=$nlb: $pats"
# SPL-4249: the word boundary is Unicode, under the gate's own UTF-8 locale
# whatever the caller's (a slug that ends a Spanish word after an accented
# letter is no hit); the run starts from LC_ALL=C on purpose
loc=$(LC_ALL=C spl_private_gate_locale); rc=$?
[[ $rc -eq 0 && -n "$loc" ]] && pass "6. the gate has a UTF-8 locale ($loc)" || fail "6. no gate locale rc=$rc"
uhit() { LC_ALL="$loc" grep -qP "$alt" <<<"$1"; }
! uhit 'xízz-alpha' && ! uhit 'zz-alphaé' && ! uhit 'Ñzz-alpha' && ! uhit 'xízz-beta.example.test' &&
  pass "6. a slug inside a non-ASCII word is no hit" || fail "6. non-ASCII boundary"
uhit 'zz-alpha' && uhit 'zz-alpha-dev' && uhit '"zz-alpha"' && uhit '/zz-alpha/' && uhit 'é zz-alpha é' &&
  uhit '«zz-alpha»' && uhit 'zz-beta.example.test' &&
  pass "6. CONTROL: the slug alone, -dev, quoted, a path, beside a non-ASCII non-letter still hit" || fail "6. unicode form too narrow"
hit '    workspaces: [t1, zz-beta, e2e]' && hit 'additional_fqdns = ["zz-beta.example.test"]' &&
  hit '{"name": "zz-beta", "type": "A"}' && hit 'mapped_tenants: [zz-beta]' &&
  pass "6. a forms_only slug matches as a list entry, a DNS name, a tenant host" || fail "6. forms"
! hit 'the zz-beta binary' && ! hit 'filepath.Join(root, "zz-beta", "pins")' && ! hit 'Runtimes["zz-beta"]' &&
  pass "6. a forms_only slug is never matched as the plain word" || fail "6. forms too wide"

# --- 7. the tracked cnf ---------------------------------------------------------
stray=$(grep -rhoE '\bws-hidden-[a-z0-9-]*' "$APP_ROOT/csi-spl-cnf/csi-spl" | grep -vxE "$SPL_PRIVATE_TOKEN_RE" | sort -u)
[[ -z "$stray" ]] && pass "7. every placeholder in the tracked cnf has the resolver's shape" || fail "7. stray: $stray"

if [[ $fails -eq 0 ]]; then
  echo "PASS: all spl-private-cnf.tst.sh assertions"
else
  echo "FAIL: $fails assertion(s) in spl-private-cnf.tst.sh"
fi
[[ $fails -eq 0 ]]

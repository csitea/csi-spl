#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the arch part of do_check_pre_push (spec 208 section 1.1,
#          SPL-8347), on a throwaway repo holding the real boundary table:
#   1. every tier and mode plans arch right after commit-links; a review run
#      keeps it; a lint-only run has none
#   2. RED: a new Go file in internal/store importing internal/hub -> FAIL,
#      with the ARCH-VIOLATION line
#   3. RED: a new WUI src/utils file importing src/pages (alias and relative)
#      -> FAIL
#   4. RED: a lib/ bash file sourcing src/bash/run -> FAIL
#   5. CONTROL: valid imports, a _test.go file and a baselined edge -> PASS
#   6. RED: a push that adds a baseline line -> FAIL (it only shrinks); a
#      shrunk baseline and the commit that creates it -> PASS
#   7. an allow edge under a forbidden prefix -> PASS (ARCH_CNF)
#   8. the real tree: every governed file is clean or baselined
#------------------------------------------------------------------------------
set -uo pipefail
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_QUARANTINE_PATH GIT_COMMON_DIR GIT_PREFIX 2>/dev/null || true
unset PRE_PUSH_REF PRE_PUSH_REVIEW_PARTS ARCH_CNF ARCH_BASELINE ARCH_ALL ARCH_LIST 2>/dev/null || true
unset PRE_PUSH_BASE PRE_PUSH_MODE PRE_PUSH_TIER PRE_PUSH_ONLY PRE_PUSH_PLAN PRE_PUSH_LINT PRE_PUSH_LINT_ONLY PRE_PUSH_SKIP_PASSED 2>/dev/null || true
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
REPO_ROOT=$(cd "$PROJ_ROOT/.." && pwd)
FUNC="$PROJ_ROOT/src/bash/run/check-pre-push.func.sh"
CNF_REL=csi-spl-cnf/csi-spl/arch-boundaries.yaml
BL_REL=csi-spl-cnf/csi-spl/arch-boundaries-baseline.txt
GO=csi-spl-api/src/go/spool-hub-api/internal
MOD=github.com/csitea/csi-spl/spool-hub-api/internal

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1 -- ${2:-}"; fails=$((fails + 1)); }

do_log() { :; }
# shellcheck source=../run/check-pre-push.func.sh
. "$FUNC"

export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
ROOT=$(mktemp -d); trap 'rm -rf "$ROOT"' EXIT
R="$ROOT/r"
put() {  # <path> <content>
  mkdir -p "$(dirname "$R/$1")"; printf '%s\n' "$2" >"$R/$1"
}
git init -q "$R"
mkdir -p "$R/csi-spl-cnf/csi-spl"; cp "$REPO_ROOT/$CNF_REL" "$R/$CNF_REL"
put "$BL_REL" "# baseline
$GO/store/old.go -> $GO/wire"
put "$GO/store/old.go" "package store
import \"$MOD/wire\""
git -C "$R" add -A; git -C "$R" commit -qm seed; git -C "$R" branch trunk

# Runs the part on the commits since trunk; prints its output, then rc=<rc>.
part() { local out rc; out="$(PRE_PUSH_BASE=trunk _pp_part_arch "$R" 2>&1)"; rc=$?; printf '%s\nrc=%s\n' "$out" "$rc"; }
commit() { git -C "$R" add -A; git -C "$R" commit -qm "$1"; }
reset_trunk() { git -C "$R" reset -q --hard trunk; }

# 1. the plan
plan() {  # [env...] -> the parts= field
  ( for kv in "$@"; do export "${kv?}"; done; PRE_PUSH_PLAN=1 PRE_PUSH_TREE="$R" PRE_PUSH_BASE=trunk do_check_pre_push 2>/dev/null ) \
    | sed -n 's/^PRE_PUSH_PLAN .* parts=//p'
}
for m in "PRE_PUSH_MODE=fast PRE_PUSH_TIER=fast" "PRE_PUSH_MODE=full PRE_PUSH_TIER=full"; do
  # shellcheck disable=SC2086
  p="$(plan $m)"
  case "$p" in "hygiene stale-tree owner-orders commit-links arch"*) pass "1. $m plans arch after commit-links" ;; *) fail "1. $m plans arch" "$p" ;; esac
done
case " $_PP_REVIEW_PARTS_DEFAULT " in *" arch "*) pass "1. a review run keeps arch" ;; *) fail "1. a review run keeps arch" "$_PP_REVIEW_PARTS_DEFAULT" ;; esac
p="$(plan PRE_PUSH_ONLY=lint)"
case " $p " in *" arch "*) fail "1. a lint-only run has no arch part" "$p" ;; *) pass "1. a lint-only run has no arch part" ;; esac

# 2. RED: store -> hub
put "$GO/store/new.go" "package store

import (
	\"context\"

	\"$MOD/hub\"
)"
commit "feat: store imports hub"; o="$(part)"
case "$o" in *"ARCH-VIOLATION $GO/store/new.go:6 $GO/store -> $GO/hub"*"rc=1") pass "2. store -> hub FAILS with its ARCH-VIOLATION line" ;; *) fail "2. store -> hub" "$o" ;; esac
reset_trunk

# 3. RED: utils -> pages, by alias and by a relative path
put csi-spl-wui/src/utils/new.ts "import Page from '~/pages/index.vue'
export { x } from \"../pages/admin/x\""
commit "feat: utils imports pages"; o="$(part)"
case "$o" in *"ARCH-VIOLATION csi-spl-wui/src/utils/new.ts:1 csi-spl-wui/src/utils -> csi-spl-wui/src/pages/index.vue"*) pass "3. utils -> ~/pages FAILS" ;; *) fail "3. utils -> ~/pages" "$o" ;; esac
case "$o" in *"new.ts:2 csi-spl-wui/src/utils -> csi-spl-wui/src/pages/admin/x"*"rc=1") pass "3. utils -> ../pages FAILS" ;; *) fail "3. utils -> ../pages" "$o" ;; esac
reset_trunk

# 4. RED: lib -> run
put csi-spl-orc/lib/bash/funcs/new.func.sh "  source \"\${BASH_SOURCE[0]%/*}/../../../src/bash/run/x.func.sh\""
commit "feat: lib sources run"; o="$(part)"
case "$o" in *"ARCH-VIOLATION csi-spl-orc/lib/bash/funcs/new.func.sh:1 csi-spl-orc/lib -> csi-spl-orc/src/bash/run/x.func.sh"*"rc=1") pass "4. lib -> run FAILS" ;; *) fail "4. lib -> run" "$o" ;; esac
reset_trunk

# 5. CONTROL: valid imports, a test file and the baselined edge pass
put "$GO/store/ok.go" "package store
import \"$MOD/uid\""
put "$GO/store/ok_test.go" "package store
import \"$MOD/hub\""
put csi-spl-wui/src/utils/ok.ts "import { a } from './other'
import { b } from '~/composables/useB'
import { c } from 'vue'"
put csi-spl-wui/src/pages/ok.vue "<script setup>import X from '~/components/X.vue'</script>"
printf '%s\n' "// touched" >>"$R/$GO/store/old.go"
commit "feat: valid imports"; o="$(part)"
case "$o" in *"arch: PASS 4 file(s)"*"rc=0") pass "5. valid imports, a _test.go and a baselined edge PASS" ;; *) fail "5. control" "$o" ;; esac
reset_trunk

# 6. RED: the baseline only shrinks
printf '%s\n' "$GO/store/more.go -> $GO/wire" >>"$R/$BL_REL"
commit "chore: grow the baseline"; o="$(part)"
case "$o" in *"ARCH-BASELINE-GROWS $GO/store/more.go -> $GO/wire"*"rc=1") pass "6. a grown baseline FAILS" ;; *) fail "6. a grown baseline" "$o" ;; esac
reset_trunk
sed -i '/old.go/d' "$R/$BL_REL"; rm "$R/$GO/store/old.go"
commit "refactor: drop the edge and its baseline line"; o="$(part)"
case "$o" in *"rc=0") pass "6. a shrunk baseline PASSES" ;; *) fail "6. a shrunk baseline" "$o" ;; esac
reset_trunk

# 6. the commit that creates the baseline adds nothing
git -C "$R" rm -q "$BL_REL"; commit "chore: no baseline yet"; git -C "$R" branch -f trunk
put "$BL_REL" "$GO/store/old.go -> $GO/wire"
commit "feat: the first baseline"; o="$(part)"
case "$o" in *"rc=0") pass "6. creating the baseline PASSES" ;; *) fail "6. creating the baseline" "$o" ;; esac
reset_trunk

# 7. an allow edge
cat >"$ROOT/allow.yaml" <<YAML
rules:
  - id: t
    from: [csi-spl-wui/src/utils]
    forbid: [csi-spl-wui/src/components]
    allow: [csi-spl-wui/src/components/shared]
YAML
put csi-spl-wui/src/utils/al.ts "import A from '~/components/shared/A.vue'"
commit "feat: allowed edge"; o="$(ARCH_CNF="$ROOT/allow.yaml" part)"
case "$o" in *"rc=0") pass "7. an allow edge PASSES" ;; *) fail "7. allow" "$o" ;; esac
put csi-spl-wui/src/utils/al.ts "import A from '~/components/A.vue'"
commit "feat: forbidden edge"; o="$(ARCH_CNF="$ROOT/allow.yaml" part)"
case "$o" in *"ARCH-VIOLATION csi-spl-wui/src/utils/al.ts:1"*"rc=1") pass "7. outside the allow edge FAILS" ;; *) fail "7. outside allow" "$o" ;; esac
reset_trunk

# 8. the real tree is clean or baselined
o="$(_ppa_check "$REPO_ROOT" HEAD 1 0 2>&1)"; rc=$?
[[ $rc == 0 ]] && pass "8. the real tree: $o" || fail "8. the real tree" "$o"

echo "check-pre-push-arch: $fails failure(s)"
[ "$fails" -eq 0 ]

#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_docs_none_check (spec 193 C3, skill docs-none-proof) refuses
#          a `Docs: none (<why>)` commit whose changed identifiers still have
#          a doc hit in csi-spl-doc/ or a root *.md, and passes it once each
#          hit is addressed. Each case builds a sandbox git repo under $T.
#   1. renamed action + Docs: none, the guide names the old one: HIT, rc 1
#      (the planted defect: the C3 evidence, SPL-5740 "two docs go false")
#   2. the same with `Docs-ok: <id> (<why>)`: ADDRESSED, rc 0
#   3. the same with the doc updated in the range: UPDATED, rc 0
#   4. no Docs: none line: SKIP, rc 0; an empty reason `Docs: none ()` too
#   5. Docs: none on a test/markdown-only change: SKIP no behaviour change
#   6. an @param env var hit in a ROOT *.md is found; a *.md outside
#      csi-spl-doc/ below the root is not grepped
#   7. a range that does not resolve: FATAL, rc 2
#   8. a range of two commits, one bad: FAIL 1 of 2, rc 1
#   9. a comment line yields no identifier (its `@param NAME` prose, its
#      `${VAR:-}`); a code line with a function and a `${VAR:-}` yields both
#  10. one case per extractor, each id yielded by that extractor alone:
#      a `# @param` var the body never reads, a Go `func (r) Name(`, a JS
#      `export function name(` (R7 W2 on 38fdfbd9a)
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
ACTION="$PROJ_ROOT/src/bash/run/spl-docs-none-check.func.sh"

# chk RANGE: run the action on the sandbox repo $R, print its output
chk() {
  ( set +u
    export PROJ_PATH="$PROJ_ROOT"
    # shellcheck source=../run/spl-docs-none-check.func.sh
    source "$ACTION"
    DOCS_NONE_REPO="$R" DOCS_NONE_RANGE="$1" do_spl_docs_none_check ) 2>&1
}
g() { git -C "$R" -c user.name=t -c user.email=t@example.com "$@"; }
# put PATH TEXT: write a file in the sandbox and stage it
put() { mkdir -p "$(dirname "$R/$1")"; printf '%s\n' "$2" >"$R/$1"; g add "$1"; }

# new_repo: a sandbox with an action do_foo_bar, a guide and a README naming it
new_repo() {
  R="$T/r$1"; mkdir -p "$R"; g init -q -b master
  put csi-spl-orc/src/bash/run/foo-bar.func.sh $'# @param FOO_LIMIT (optional) - cap\ndo_foo_bar() {\n  echo "${FOO_LIMIT:-3}"\n}'
  put csi-spl-doc/doc/md/guide.md $'# Guide\n\nRun `./run -a do_foo_bar` to foo.'
  put README.md $'# Readme\n\nSet FOO_LIMIT to cap it.'
  put csi-spl-orc/notes.md 'do_foo_baz is not a doc root'
  g commit -qm base
}
# rename_commit MSG: rename do_foo_bar -> do_foo_baz in a commit with MSG
rename_commit() {
  sed -i 's/do_foo_bar/do_foo_baz/' "$R/csi-spl-orc/src/bash/run/foo-bar.func.sh"
  g add csi-spl-orc/src/bash/run/foo-bar.func.sh; g commit -qm "$1"
}

# 1. planted defect: the guide still names the old action
new_repo 1; rename_commit $'feat(orc): rename\n\nDocs: none (internal rename)'
out="$(chk HEAD)"; rc=$?
[[ "$rc" == 1 && "$out" == *"HIT do_foo_bar csi-spl-doc/doc/md/guide.md:3: Run"* && "$out" == *"FAIL 1 of 1"* ]] &&
  pass "1. Docs: none with a stale guide line: HIT file:line, rc 1" || fail "1. rc $rc: $out"
[[ "$out" != *"notes.md"* ]] && pass "1. a *.md outside csi-spl-doc/ below the root is not grepped" || fail "1. notes.md grepped: $out"

# 2. addressed by name
new_repo 2; rename_commit $'feat(orc): rename\n\nDocs: none (internal rename)\nDocs-ok: do_foo_bar (the guide is the historic record)'
out="$(chk HEAD)"; rc=$?
[[ "$rc" == 0 && "$out" == *"ADDRESSED do_foo_bar csi-spl-doc/doc/md/guide.md:3"* && "$out" == *"OK 1 "* ]] &&
  pass "2. Docs-ok names the id: ADDRESSED, rc 0" || fail "2. rc $rc: $out"

# 3. the doc changed in the range
new_repo 3; base=$(g rev-parse HEAD)
rename_commit $'feat(orc): rename\n\nDocs: none (the next commit fixes the guide)'
put csi-spl-doc/doc/md/guide.md $'# Guide\n\nRun `./run -a do_foo_baz`; was do_foo_bar.'; g commit -qm 'docs: guide'
out="$(chk "$base..HEAD")"; rc=$?
[[ "$rc" == 0 && "$out" == *"UPDATED do_foo_bar csi-spl-doc/doc/md/guide.md:3"* ]] &&
  pass "3. the doc changed in the range: UPDATED, rc 0" || fail "3. rc $rc: $out"

# 4. no trailer, and an empty reason
new_repo 4; rename_commit 'feat(orc): rename, no docs line'
out="$(chk HEAD)"; rc=$?
[[ "$rc" == 0 && "$out" == *"SKIP "*"no 'Docs: none"* && "$out" != *HIT* ]] &&
  pass "4. no Docs: none line: SKIP, rc 0" || fail "4. rc $rc: $out"
new_repo 4b; rename_commit $'feat(orc): again\n\nDocs: none ()'
out="$(chk HEAD)"; rc=$?
[[ "$rc" == 0 && "$out" == *"SKIP "*"no 'Docs: none"* && "$(g log -1 --format=%s)" == "feat(orc): again" ]] && pass "4. Docs: none () with no reason is not the trailer" || fail "4. empty: rc $rc: $out"

# 5. no behaviour change
new_repo 5; put csi-spl-orc/src/bash/tests/foo.tst.sh 'do_foo_bar() { :; }'
g commit -qm $'test(orc): x\n\nDocs: none (test only)'
out="$(chk HEAD)"; rc=$?
[[ "$rc" == 0 && "$out" == *"SKIP "*"no behaviour change"* ]] && pass "5. test-only Docs: none: SKIP, rc 0" || fail "5. rc $rc: $out"

# 6. an env var in a root *.md
new_repo 6
sed -i 's/FOO_LIMIT/FOO_CAP/g' "$R/csi-spl-orc/src/bash/run/foo-bar.func.sh"
g add -u; g commit -qm $'feat(orc): cap\n\nDocs: none (renamed knob)'
out="$(chk HEAD)"; rc=$?
[[ "$rc" == 1 && "$out" == *"HIT FOO_LIMIT README.md:3: Set FOO_LIMIT"* ]] &&
  pass "6. a removed @param / \${VAR:-} found in a root *.md: HIT, rc 1" || fail "6. rc $rc: $out"

# 7. bad range
out="$(chk no-such-rev)"; rc=$?
[[ "$rc" == 2 && "$out" == *"FATAL range"* ]] && pass "7. an unresolved range: FATAL, rc 2" || fail "7. rc $rc: $out"

# 8. two commits, one bad
new_repo 8; base=$(g rev-parse HEAD)
put csi-spl-orc/src/bash/run/other.func.sh 'do_other_thing() { :; }'
g commit -qm $'feat(orc): other\n\nDocs: none (new, no doc names it)'
rename_commit $'feat(orc): rename\n\nDocs: none (internal)'
out="$(chk "$base..HEAD")"; rc=$?
[[ "$rc" == 1 && "$out" == *"FAIL 1 of 2"* && "$(grep -c '^CHECK' <<<"$out")" == 2 ]] &&
  pass "8. a range of two, one stale: FAIL 1 of 2, rc 1" || fail "8. rc $rc: $out"

# 9. comments are not identifiers; one code line can carry two
new_repo 9
put csi-spl-doc/doc/md/ids.md $'NAME_X COMMENT_VAR\nrun_it_now LINE_VAR'
g commit -qm docs
put csi-spl-orc/src/bash/run/nine.func.sh $'# see @param NAME_X and ${COMMENT_VAR:-x}\nrun_it_now() { echo "${LINE_VAR:-1}"; }'
g commit -qm $'feat(orc): nine\n\nDocs: none (new)'
out="$(chk HEAD)"; rc=$?
[[ "$rc" == 1 && "$out" == *"HIT run_it_now csi-spl-doc/doc/md/ids.md:2"* && "$out" == *"HIT LINE_VAR csi-spl-doc/doc/md/ids.md:2"* ]] &&
  pass "9. a code line's function and \${VAR:-} are both identifiers" || fail "9. code line: rc $rc: $out"
[[ "$out" != *"HIT NAME_X"* && "$out" != *"HIT COMMENT_VAR"* ]] &&
  pass "9. a comment's @param prose and \${VAR:-} are not" || fail "9. comment ids: $out"

# 10. each extractor alone: @param, Go func, JS function
new_repo 10
put csi-spl-doc/doc/md/ten.md $'PARAM_ONLY_KNOB\nGoOnlyHandler\njsOnlyHelper'
g commit -qm docs
put csi-spl-orc/src/bash/run/ten.func.sh $'# @param PARAM_ONLY_KNOB (optional) - read by a child\nten_run() { :; }'
put csi-spl-api/src/go/x/ten.go $'package x\nfunc (s *Srv) GoOnlyHandler(w int) error { return nil }'
put csi-spl-wui/src/utils/ten.mjs $'export function jsOnlyHelper(a) { return a }'
g commit -qm $'feat(orc): ten\n\nDocs: none (new)'
out="$(chk HEAD)"; rc=$?
[[ "$rc" == 1 && "$out" == *"HIT PARAM_ONLY_KNOB csi-spl-doc/doc/md/ten.md:1"* ]] &&
  pass "10. a # @param var the body never reads is an identifier" || fail "10. @param: rc $rc: $out"
[[ "$out" == *"HIT GoOnlyHandler csi-spl-doc/doc/md/ten.md:2"* ]] &&
  pass "10. a Go method func (r) Name( is an identifier" || fail "10. Go func: $out"
[[ "$out" == *"HIT jsOnlyHelper csi-spl-doc/doc/md/ten.md:3"* ]] &&
  pass "10. a JS export function name( is an identifier" || fail "10. JS function: $out"

[[ "$fails" == 0 ]] && echo "ALL PASS" || { echo "FAILED: $fails"; exit 1; }

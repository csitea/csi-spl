#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_check_qto_doc_drift (SPL-2164) fails when a md file that is a
#          qto doc's export drifts from its doc, naming the file.
#   1. the map check passes on this tree (the known-drift list included)
#   2. a fixture tree (2 rows, 2 exported files) passes
#   3. CONTROLS, each red and naming the file: a stamp that names another
#      doc; a mapped file with no stamp; a mapped file that is gone; a
#      stamped file no row names; a path mapped twice; a bad row; two stamps
#   4. the known-drift list: a listed drift is a WARN (exit 0); a listed file
#      that no longer drifts is a FAIL (the ratchet)
#   5. do_spl_doctree_export_md QTO_CHECK=1 (the hub stubbed, the real
#      composer): an equal file is OK and untouched; CONTROL: a hand edit is
#      a FAIL naming the file, with its diff, and the file is NOT rewritten;
#      every row is still read; without QTO_CHECK the same run rewrites it;
#      CONTROL (SPL-6758): a section the doc lacks is named on its own FAIL
#      line, though an earlier hunk fills the diff head
#   6. the live check (QTO_DRIFT_LIVE=1) runs that compare over the map,
#      QTO_DRIFT_FS=repo only the repo rows
#   7. a git tree (SPL-2307): a GIT-IGNORED stamped md with no map row (a
#      terraform modules/README.md) is not read, the tree passes; CONTROL:
#      the same file tracked is red, naming it
#   8. the workspace (SPL-3541): CONTROLS, each red: a planted row of a
#      private workspace (csitea), a stamp naming one, a stamp naming none
#      (the old form), a stamp and row that disagree, an old two-column row,
#      a known-drift line trying to waive a workspace FAIL, a missing cnf
#      and an empty allow list (fail closed); the real map passes (case 1)
#   9. a test fixture (SPL-7088 N3): a stamped */tests/*.fixture.md with no
#      map row passes rule 4; CONTROLS, each red: the same stamped file not
#      named *.fixture.md, and a *.fixture.md outside a tests dir
#  10. a .txt row (SPL-8819), a seed text under csi-spl-orc features/<name>/
#      assets/: it passes without a stamp, the export writes only the code
#      block of the doc's Prompt section, the live compare is OK when equal;
#      CONTROLS, each red: a missing file, a .txt path elsewhere, a hand edit
#      in the live compare, a doc with no Prompt block (the file is untouched)
#  12. the push check (QTO_DRIFT_FILES, SPL-10442), through the gate's own
#      hygiene part on a git tree with the hub stubbed: RED CONTROL a line
#      changed by hand under a correct stamp fails, naming the file, the doc
#      id and both commands, and no text of the doc; also red: a newer doc;
#      green: an export with its new map row, only the changed file is read;
#      no exported file changed or a deleted one: no hub call; a listed drift
#      is a WARN; a silent hub, a hung one, no readable desk seat
#      (no hub call) and no base ref are a WARN NOT RUN
#   Nothing outside the throwaway trees is written.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
APP_ROOT=$(cd "$PROJ_ROOT/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0 passes=0
pass() { echo "PASS: $1"; passes=$((passes + 1)); }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
do_log() { echo "$*"; }
# shellcheck source=/dev/null
source "$PROJ_ROOT/src/bash/run/check-qto-doc-drift.func.sh"

A=11111111-1111-4111-8111-111111111111 B=22222222-2222-4222-8222-222222222222
MAPREL=csi-spl-doc/doc/md/qto-docs.tsv

# expect <label> <want rc> <want substring> -- <env...>: one map-check run.
expect() {
  local label="$1" want="$2" grep_for="$3" out rc=0
  shift 4
  out="$(env "$@" bash -c "source '$PROJ_ROOT/src/bash/run/check-qto-doc-drift.func.sh'; do_check_qto_doc_drift" 2>&1)" || rc=$?
  if [[ "$rc" == "$want" && "$out" == *"$grep_for"* ]]; then pass "$label"; else fail "$label: rc=$rc (want $want), no '$grep_for' in: $out"; fi
}

# stamp <doc id> <title> [workspace, default system]
stamp() { printf '# %s\n\n> Generated from qto doc `%s`; edit it there. Workspace `%s`.\n\nbody\n' "$2" "$1" "${3:-system}"; }
# cnf <tree> [allow-list yaml, default [system, t1]]: the tree's cnf
cnf() { mkdir -p "$1/csi-spl-cnf/csi-spl"; printf 'env:\n  docs:\n    repo_export_tenants: %s\n' "${2:-[system, t1]}" >"$1/csi-spl-cnf/csi-spl/all.env.yaml"; }

# A tree with two exported files: a.md (doc A, repo = workspace system) and
# sub/b.md (doc B, workspace t1), and its cnf.
mk_tree() {  # <dir>
  local d="$1"
  rm -rf "$d"; mkdir -p "$d/csi-spl-doc/doc/md" "$d/sub"
  printf '%s\ta.md\trepo\n%s\tsub/b.md\tt1\n' "$A" "$B" >"$d/$MAPREL"
  stamp "$A" "Doc A" >"$d/a.md"
  stamp "$B" "Doc B" t1 >"$d/sub/b.md"
  cnf "$d"
}

# 1. this tree
rc=0; out="$(QTO_DRIFT_TREE="$APP_ROOT" do_check_qto_doc_drift 2>&1)" || rc=$?
if (( rc == 0 )) && [[ "$out" == *"OK qto doc map:"* ]]; then pass "1 this tree passes: ${out##*OK }"; else fail "1 this tree: rc=$rc $out"; fi

# 2. the fixture
F="$T/f"; mk_tree "$F"
expect "2 a fixture tree passes" 0 "OK qto doc map: 2 rows, 2 exported md files" -- QTO_DRIFT_TREE="$F"

# 3. controls
mk_tree "$F"; stamp "$B" "Doc A" >"$F/a.md"
expect "3a CONTROL a stamp naming another doc is red" 1 "FAIL a.md: its generated-from line names qto doc $B, the map $A" -- QTO_DRIFT_TREE="$F"
mk_tree "$F"; printf '# Doc A\n\nhand written\n' >"$F/a.md"
expect "3b CONTROL a mapped file with no stamp is red" 1 "FAIL a.md: mapped to qto doc $A, but it has no generated-from line" -- QTO_DRIFT_TREE="$F"
mk_tree "$F"; rm "$F/sub/b.md"
expect "3c CONTROL a mapped file that is gone is red" 1 "FAIL sub/b.md: mapped to qto doc $B, but the file does not exist" -- QTO_DRIFT_TREE="$F"
mk_tree "$F"; stamp 33333333-3333-4333-8333-333333333333 "Doc C" >"$F/sub/c.md"
expect "3d CONTROL a stamped file no row names is red" 1 "FAIL sub/c.md: says generated from qto doc 33333333" -- QTO_DRIFT_TREE="$F"
mk_tree "$F"; printf '33333333-3333-4333-8333-333333333333\ta.md\trepo\n' >>"$F/$MAPREL"
expect "3e CONTROL a path mapped twice is red" 1 "FAIL a.md: qto-docs.tsv:3: the path is mapped twice" -- QTO_DRIFT_TREE="$F"
mk_tree "$F"; printf 'not-a-uuid\tsub/x.md\tt1\n' >>"$F/$MAPREL"
expect "3f CONTROL a bad row is red" 1 "FAIL sub/x.md: qto-docs.tsv:3: a row is <uuid> TAB" -- QTO_DRIFT_TREE="$F"
mk_tree "$F"; printf '%s\t../up.md\tt1\n' 33333333-3333-4333-8333-333333333333 >>"$F/$MAPREL"
expect "3g CONTROL a path out of the tree is red" 1 "FAIL ../up.md: qto-docs.tsv:3: a row is" -- QTO_DRIFT_TREE="$F"
mk_tree "$F"; stamp "$A" "Doc A" >>"$F/a.md"
expect "3h CONTROL two stamps in one file are red" 1 "FAIL a.md: 2 generated-from lines" -- QTO_DRIFT_TREE="$F"

# 4. the known-drift list
mk_tree "$F"; printf '# Doc A\n\nhand written\n' >"$F/a.md"; printf '# c\na.md\twaits for its export\n' >"$F/known.tsv"
expect "4a a listed drift is a WARN, exit 0" 0 "WARN a.md: mapped to qto doc $A, but it has no generated-from line: its export never landed (known drift: waits for its export)" -- QTO_DRIFT_TREE="$F" QTO_DRIFT_KNOWN="$F/known.tsv"
mk_tree "$F"; printf 'a.md\twaits for its export\n' >"$F/known.tsv"
expect "4b CONTROL a listed file that no longer drifts is red" 1 "FAIL a.md: listed in known.tsv, but it no longer drifts" -- QTO_DRIFT_TREE="$F" QTO_DRIFT_KNOWN="$F/known.tsv"

# 5. the export in compare mode. The hub is stubbed: do_spl_desk_doctree
# answers head / read / export from $HUB/<doc>.*; the composer is the real one.
HUB="$T/hub"; mkdir -p "$HUB"
for n in A B; do
  d="${!n}"
  printf '{"title":"Doc %s","root":"r1"}\n' "$n" >"$HUB/$d.head"
  printf '{"items":[{"id":"r1","body":""},{"id":"i1","parent":"r1","title":"Intro","outline":"1","body":"hello %s"}]}\n' "$n" >"$HUB/$d.read"
  printf '# Doc %s\n\n## 1 Intro\n\nhello %s\n' "$n" "$n" >"$HUB/$d.export"
done
E="$T/e"
mk_export_tree() {
  rm -rf "$E"; mkdir -p "$E/csi-spl-doc/doc/md" "$E/sub"
  printf '%s\ta.md\trepo\n%s\tsub/b.md\tt1\n' "$A" "$B" >"$E/$MAPREL"
  cnf "$E"
  python3 "$PROJ_ROOT/src/bash/run/spl-doctree-md.py" compose "$HUB/$A.head" "$HUB/$A.read" "$HUB/$A.export" "$A" system >"$E/a.md"
  python3 "$PROJ_ROOT/src/bash/run/spl-doctree-md.py" compose "$HUB/$B.head" "$HUB/$B.read" "$HUB/$B.export" "$B" t1 >"$E/sub/b.md"
}
# run_export <env...>: the export action in a subshell with the stubbed hub;
# CALLS gets "<fs> <verb> <doc>" per hub call.
run_export() {
  env TENANT_ID=t1 "$@" APP_PATH="$E" PROJ_PATH="$PROJ_ROOT" HUB="$HUB" CALLS="$T/calls" bash -c '
    do_log() { echo "$*"; }
    do_require_bin() { return 0; }
    do_spl_desk_doctree() {
      read -r verb doc _ <<<"$DOCTREE_ARGS"
      echo "${DOCTREE_FS:-} $verb $doc" >>"$CALLS"
      case "$verb" in head) cat "$HUB/$doc.head" ;; read) cat "$HUB/$doc.read" ;; export) cat "$HUB/$doc.export" ;; *) return 1 ;; esac
    }
    source "$PROJ_PATH/lib/bash/funcs/spl-desk-cron-tree-guard.func.sh"
    source "$PROJ_PATH/src/bash/run/spl-doctree-export-md.func.sh"
    source "$PROJ_PATH/src/bash/run/check-qto-doc-drift.func.sh"
    if [[ -n "${VIA_DRIFT:-}" ]]; then do_check_qto_doc_drift; else do_spl_doctree_export_md; fi' 2>&1
}

mk_export_tree; before="$(stat -c %Y.%s "$E/a.md")"; sleep 1
rc=0; out="$(run_export QTO_CHECK=1)" || rc=$?
if (( rc == 0 )) && [[ "$out" == *"OK 2 md file(s) equal their qto doc's export"* && "$(stat -c %Y.%s "$E/a.md")" == "$before" ]]; then
  pass "5a QTO_CHECK=1: equal files are OK and untouched"
else fail "5a QTO_CHECK=1 equal: rc=$rc $out"; fi

mk_export_tree
python3 -c 'import sys; p=sys.argv[1]; s=open(p).read(); open(p,"w").write(s.replace("hello A", "hello A, by hand"))' "$E/a.md"
cp "$E/a.md" "$T/a.hand"; : >"$T/calls"
rc=0; out="$(run_export QTO_CHECK=1)" || rc=$?
if (( rc == 1 )) && [[ "$out" == *"FAIL a.md differs from qto doc $A"* && "$out" == *"-hello A, by hand"* \
      && "$out" == *"FAIL 1 of 2 md file(s) differ"* ]] && cmp -s "$E/a.md" "$T/a.hand" && grep -q "export $B" "$T/calls"; then
  pass "5b CONTROL QTO_CHECK=1: a hand edit is red, named, with its diff; not rewritten; the next row still read"
else fail "5b CONTROL QTO_CHECK=1 hand edit: rc=$rc $out"; fi

rc=0; out="$(run_export)" || rc=$?
if (( rc == 0 )) && [[ "$out" == *"OK a.md written from qto doc $A"* ]] && ! cmp -s "$E/a.md" "$T/a.hand"; then
  pass "5c without QTO_CHECK the same run rewrites the file"
else fail "5c export without QTO_CHECK: rc=$rc $out"; fi

# 5d. SPL-6758: the doc has no item for a whole section of the page, and an
# earlier one-line edit fills the diff head. The FAIL must name the missing
# section itself, not only the first hunk.
H="$T/h"; mkdir -p "$H"
printf '{"title":"Doc A","root":"r1"}\n' >"$H/full.head"
long="$(for i in $(seq 1 20); do printf 'multicast line %s\\n' "$i"; done)"
printf '{"items":[{"id":"r1","body":""},{"id":"i1","parent":"r1","title":"Topic list","outline":"1","body":"sort new\\n\\nmore\\nmore\\nmore\\nmore\\nmore\\nmore\\n"},{"id":"i2","parent":"r1","title":"Multicast","outline":"1.1","body":"%s"}]}\n' "$long" >"$H/full.read"
printf '# 1 Topic list\n\nsort new\n\nmore\nmore\nmore\nmore\nmore\nmore\n\n## 1.1 Multicast\n\n%b\n' "$long" >"$H/full.export"
mk_export_tree
python3 "$PROJ_ROOT/src/bash/run/spl-doctree-md.py" compose "$H/full.head" "$H/full.read" "$H/full.export" "$A" system >"$E/a.md"
cp "$HUB/$A.read" "$HUB/$A.read.keep"; cp "$HUB/$A.export" "$HUB/$A.export.keep"
printf '{"items":[{"id":"r1","body":""},{"id":"i1","parent":"r1","title":"Topic list","outline":"1","body":"sort old\\n\\nmore\\nmore\\nmore\\nmore\\nmore\\nmore\\n"}]}\n' >"$HUB/$A.read"
printf '# 1 Topic list\n\nsort old\n\nmore\nmore\nmore\nmore\nmore\nmore\n' >"$HUB/$A.export"
rc=0; out="$(run_export QTO_CHECK=1 QTO_DOC="$A")" || rc=$?
if (( rc == 1 )) && [[ "$out" == *"FAIL a.md differs from qto doc $A"* && "$out" == *"-sort new"* \
      && "$out" == *"FAIL a.md: section '### 1.1 Multicast' (line "*") is in the md, not in qto doc $A"* \
      && "$out" == *"a.md: 2 hunk(s)"* ]]; then
  pass "5d CONTROL QTO_CHECK=1: a section the qto doc lacks is named, though the diff head shows only an earlier hunk"
else fail "5d CONTROL QTO_CHECK=1 missing section: rc=$rc $out"; fi
mv "$HUB/$A.read.keep" "$HUB/$A.read"; mv "$HUB/$A.export.keep" "$HUB/$A.export"

# 6. the live check over the map
mk_export_tree
python3 -c 'import sys; p=sys.argv[1]; s=open(p).read(); open(p,"w").write(s.replace("hello B", "hello B, by hand"))' "$E/sub/b.md"
: >"$T/calls"
rc=0; out="$(run_export VIA_DRIFT=1 QTO_DRIFT_TREE="$E" QTO_DRIFT_LIVE=1)" || rc=$?
if (( rc == 1 )) && [[ "$out" == *"OK qto doc map: 2 rows"* && "$out" == *"FAIL sub/b.md differs from qto doc $B"* ]]; then
  pass "6a CONTROL QTO_DRIFT_LIVE=1: the map check passes, the live compare names the hand-edited file"
else fail "6a QTO_DRIFT_LIVE=1: rc=$rc $out"; fi
: >"$T/calls"
rc=0; out="$(run_export VIA_DRIFT=1 QTO_DRIFT_TREE="$E" QTO_DRIFT_LIVE=1 QTO_DRIFT_FS=repo)" || rc=$?
if (( rc == 0 )) && [[ "$out" == *"OK 1 md file(s) equal"* ]] && grep -q "^repo export $A" "$T/calls" && ! grep -q "$B" "$T/calls"; then
  pass "6b QTO_DRIFT_FS=repo reads only the repo rows, from the repo tree"
else fail "6b QTO_DRIFT_FS=repo: rc=$rc $out / $(cat "$T/calls")"; fi
rc=0; out="$(run_export VIA_DRIFT=1 QTO_DRIFT_TREE="$E" QTO_DRIFT_LIVE=1 QTO_DRIFT_FS=bogus)" || rc=$?
if (( rc == 1 )) && [[ "$out" == *"FATAL QTO_DRIFT_FS is repo or workspace, not 'bogus'"* ]]; then
  pass "6c a bad QTO_DRIFT_FS is refused"
else fail "6c QTO_DRIFT_FS=bogus: rc=$rc $out"; fi

# 7. only tracked files are read in a git tree
G="$T/g"; mk_tree "$G"; mkdir -p "$G/bin/dev"
stamp 33333333-3333-4333-8333-333333333333 "Modules" >"$G/bin/dev/README.md"
printf 'bin/\n' >"$G/.gitignore"
git -C "$G" init -q && git -C "$G" add .gitignore a.md sub csi-spl-doc
expect "7a a git-ignored stamped md with no row is skipped" 0 "OK qto doc map: 2 rows, 2 exported md files" -- QTO_DRIFT_TREE="$G"
git -C "$G" add -f bin/dev/README.md
expect "7b CONTROL the same file tracked is red" 1 "FAIL bin/dev/README.md: says generated from qto doc 33333333" -- QTO_DRIFT_TREE="$G"

# 8. the workspace (SPL-3541)
C=33333333-3333-4333-8333-333333333333
mk_tree "$F"; printf '%s\tsub/c.md\tcsitea\n' "$C" >>"$F/$MAPREL"; stamp "$C" "Doc C" csitea >"$F/sub/c.md"
expect "8a CONTROL a planted row of workspace csitea is red" 1 "FAIL sub/c.md: mapped to workspace csitea, which is not in cnf docs.repo_export_tenants (system, t1)" -- QTO_DRIFT_TREE="$F"
mk_tree "$F"; stamp "$B" "Doc B" csitea >"$F/sub/b.md"
expect "8b CONTROL a stamp naming workspace csitea is red" 1 "FAIL sub/b.md: its generated-from line names workspace csitea, which is not in cnf" -- QTO_DRIFT_TREE="$F"
mk_tree "$F"; printf '# Doc B\n\n> Generated from qto doc `%s`; edit it there. This file is its export.\n' "$B" >"$F/sub/b.md"
expect "8c CONTROL a stamp naming no workspace (the old form) is red" 1 "FAIL sub/b.md: its generated-from line names no workspace" -- QTO_DRIFT_TREE="$F"
mk_tree "$F"; stamp "$B" "Doc B" system >"$F/sub/b.md"
expect "8d CONTROL a stamp and its row naming two workspaces is red" 1 "FAIL sub/b.md: its generated-from line names workspace system, its map row t1" -- QTO_DRIFT_TREE="$F"
mk_tree "$F"; printf '%s\ta.md\trepo\n%s\tsub/b.md\n' "$A" "$B" >"$F/$MAPREL"
expect "8e CONTROL an old two-column row (no workspace) is red" 1 "FAIL sub/b.md: qto-docs.tsv:2: a row is <uuid> TAB <repo-relative .md> TAB <repo|workspace id>" -- QTO_DRIFT_TREE="$F"
mk_tree "$F"; printf '%s\tsub/c.md\tcsitea\n' "$C" >>"$F/$MAPREL"; stamp "$C" "Doc C" csitea >"$F/sub/c.md"; printf 'sub/c.md\twaived\n' >"$F/known.tsv"
expect "8f CONTROL the known-drift list never waives a workspace FAIL" 1 "FAIL sub/c.md: mapped to workspace csitea" -- QTO_DRIFT_TREE="$F" QTO_DRIFT_KNOWN="$F/known.tsv"
mk_tree "$F"; rm -r "$F/csi-spl-cnf"
expect "8g CONTROL a missing cnf fails closed" 1 "cnf docs.repo_export_tenants is not readable or empty" -- QTO_DRIFT_TREE="$F"
mk_tree "$F"; cnf "$F" '[]'
expect "8h CONTROL an empty allow list fails closed" 1 "cnf docs.repo_export_tenants is not readable or empty" -- QTO_DRIFT_TREE="$F"
mk_tree "$F"; cnf "$F" '[system]'
expect "8i CONTROL the same t1 row is red once t1 leaves the allow list" 1 "FAIL sub/b.md: mapped to workspace t1, which is not in cnf docs.repo_export_tenants (system)" -- QTO_DRIFT_TREE="$F"

# 9. a test fixture
mk_tree "$F"; mkdir -p "$F/sub/tests"; { stamp "$A" "Doc A"; stamp "$B" "Doc B" t1; } >"$F/sub/tests/today.fixture.md"
expect "9a a stamped */tests/*.fixture.md with no map row passes" 0 "OK qto doc map: 2 rows, 3 exported md files" -- QTO_DRIFT_TREE="$F"
mv "$F/sub/tests/today.fixture.md" "$F/sub/tests/today.md"
expect "9b CONTROL the same stamped file, not a fixture, is still red" 1 "FAIL sub/tests/today.md: says generated from qto doc $A, but no map row names it" -- QTO_DRIFT_TREE="$F"
mv "$F/sub/tests/today.md" "$F/sub/today.fixture.md"
expect "9c CONTROL a *.fixture.md outside a tests dir is still red" 1 "FAIL sub/today.fixture.md: says generated from qto doc $A, but no map row names it" -- QTO_DRIFT_TREE="$F"

# 10. a .txt row: a seed text
TXT=csi-spl-orc/src/bash/features/spawn-agents/assets/seed-x.txt
printf '# About\n\nprose\n\n# Prompt\n\n```text\nThe rule.\n```\n' >"$HUB/$C.export"
mk_txt_tree() { mk_export_tree; mkdir -p "$E/${TXT%/*}"; printf 'The rule.\n' >"$E/$TXT"; printf '%s\t%s\tt1\n' "$C" "$TXT" >>"$E/$MAPREL"; }
mk_txt_tree
expect "10a a .txt row passes with no stamp in its file" 0 "OK qto doc map: 3 rows, 2 exported md files" -- QTO_DRIFT_TREE="$E"
rc=0; out="$(run_export QTO_CHECK=1 QTO_DOC="$C")" || rc=$?
(( rc == 0 )) && [[ "$out" == *"OK $TXT unchanged"* ]] && pass "10b the live compare: equal is OK" || fail "10b rc=$rc $out"
printf 'By hand.\n' >"$E/$TXT"
rc=0; out="$(run_export QTO_CHECK=1 QTO_DOC="$C")" || rc=$?
(( rc == 1 )) && [[ "$out" == *"FAIL $TXT differs from qto doc $C"* && "$(cat "$E/$TXT")" == "By hand." ]] &&
  pass "10c CONTROL the live compare: a hand edit is red, not rewritten" || fail "10c rc=$rc $out"
rc=0; out="$(run_export QTO_DOC="$C")" || rc=$?
(( rc == 0 )) && printf 'The rule.\n' | cmp -s - "$E/$TXT" && pass "10d the export writes the Prompt block only" || fail "10d rc=$rc $out"
printf '# About\n\nno block\n' >"$HUB/$C.export"
rc=0; out="$(run_export QTO_DOC="$C")" || rc=$?
(( rc == 1 )) && [[ "$out" == *"has 0 sections titled Prompt"* && "$(cat "$E/$TXT")" == "The rule." ]] &&
  pass "10e CONTROL a doc with no Prompt section is refused, the file untouched" || fail "10e rc=$rc $out"
rm "$E/$TXT"
expect "10f CONTROL a missing .txt file is red" 1 "FAIL $TXT: mapped to qto doc $C, but the file does not exist" -- QTO_DRIFT_TREE="$E"
mk_export_tree; printf '%s\tsub/x.txt\tt1\n' "$C" >>"$E/$MAPREL"
expect "10g CONTROL a .txt path elsewhere is red" 1 "FAIL sub/x.txt: qto-docs.tsv:3: a row is <uuid> TAB <repo-relative .md>" -- QTO_DRIFT_TREE="$E"

# 11. a row's languages (spec 202 row X1)
fi_tree() { mk_tree "$F"; printf '%s\ta.md\trepo%s\n' "$A" "$1" >"$F/$MAPREL"; rm "$F/sub/b.md"; stamp "$C" "Doc A" | sed "s/\`system\`\./& It is the \`fi\` translation of qto doc \`$2\`./" >"$F/a.fi.md"; }
fi_tree $'\tfi, sv' "$A"
expect "11a a 4-column row: its fi file passes, the missing sv file too" 0 "OK qto doc map: 1 rows, 2 exported md files" -- QTO_DRIFT_TREE="$F"
fi_tree "" "$A"
expect "11b CONTROL the same fi file, its row with no language, is red" 1 "FAIL a.fi.md: says generated from qto doc $C, but no map row names it" -- QTO_DRIFT_TREE="$F"
fi_tree $'\tfi' "$B"
expect "11c CONTROL a fi file of another source is red" 1 "FAIL a.fi.md: it must say once that it is the fi translation of qto doc $A" -- QTO_DRIFT_TREE="$F"
fi_tree $'\tfi,xx' "$A"
expect "11d CONTROL an unknown language is red" 1 "FAIL a.md: qto-docs.tsv:1: a row is <uuid> TAB" -- QTO_DRIFT_TREE="$F"

# 12. the push check, through the gate's hygiene part
GATE="$APP_ROOT/csi-spl-iac/src/bash/run/check-pre-push.func.sh"
g() { git -C "$E" -c user.name=t -c user.email=t@t.invalid "$@" >/dev/null 2>&1; }
# The fixture tree's ./run: the real export on the stubbed hub of run_export.
mk_push_tree() {
  mk_export_tree
  local r="$E/csi-spl-orc/src/bash/run" f
  mkdir -p "$r"
  for f in check-qto-doc-drift.func.sh check-qto-doc-drift.py qto-private-index.py spl-doctree-md.py; do ln -s "$PROJ_ROOT/src/bash/run/$f" "$r/$f"; done
  cat >"$E/csi-spl-orc/run" <<EOF
#!/usr/bin/env bash
[[ -z "\${HUB_HANG:-}" ]] || exec sleep 30
export APP_PATH="$E" PROJ_PATH="$PROJ_ROOT"
do_log() { echo "\$*"; }
do_require_bin() { return 0; }
do_spl_desk_doctree() {
  read -r verb doc _ <<<"\$DOCTREE_ARGS"
  echo "\$verb \$doc" >>"$T/calls"
  [[ -z "\${HUB_DOWN:-}" ]] || { echo "FATAL hub unreachable"; return 1; }
  cat "$HUB/\$doc.\$verb"
}
source "$PROJ_ROOT/src/bash/run/spl-doctree-export-md.func.sh"
"\$2"
EOF
  chmod +x "$E/csi-spl-orc/run"
  g init -q -b master; g add -f .; g commit -qm seed; g update-ref refs/remotes/origin/master HEAD
}
commit() { g add -A; g commit -qm change; : >"$T/calls"; }
hand() { sed -i "s/^hello $2\$/hello $2 BY-HAND/" "$E/$1"; }
# push <label> <want rc> <want substring> [VAR=value...]: the hygiene part over
# origin/master..HEAD; its output stays in $out.
push() {
  local label="$1" want="$2" has="$3" rc=0
  shift 3
  out="$(env -u PRE_PUSH_BASE -u QTO_DRIFT_FILES QTO_DRIFT_SEAT=c-001 QTO_PRIVATE_INDEX="$T/none" "$@" bash -c '
    do_log() { echo "$*"; }
    source "$1"
    do_check_dist_hygiene() { :; }
    _pp_part_hygiene "$2"' _ "$GATE" "$E" 2>&1)" || rc=$?
  if [[ "$rc" == "$want" && "$out" == *"$has"* ]]; then pass "$label"; else fail "$label: rc=$rc (want $want), no '$has' in: $out"; fi
}
calls() { [[ "$(sort "$T/calls" | tr '\n' ';')" == "$2" ]] && pass "$1" || fail "$1: $(tr '\n' ';' <"$T/calls")"; }

mk_push_tree; hand a.md A; commit
push "12a RED CONTROL a hand edit under a correct stamp fails the push" 1 "FAIL a.md is not the export of its qto doc $A"
[[ "$out" == *"DOCTREE_ARGS='edit $A "* && "$out" == *"QTO_DOC=$A ./run -a do_spl_doctree_export_md"* ]] &&
  pass "12b it names both commands" || fail "12b $out"
[[ "$out" != *hello* ]] && pass "12c it prints no text of the doc" || fail "12c $out"
calls "12d only the changed file's doc is read" "export $A;head $A;read $A;"
printf '# Doc A\n\nby hand\n' >"$E/a.md"; printf 'a.md\tx\n' >"$E/csi-spl-doc/doc/md/qto-docs-drift-known.tsv"; commit
push "12e a listed drift is a WARN, the push passes" 0 "WARN a.md differs from qto doc $A (known drift)"
mk_push_tree; echo x >"$E/other.txt"; commit
push "12f no exported file changed passes" 0 "no exported file changed"
calls "12g and makes no hub call" ""
mk_push_tree; rm "$E/a.md"; commit
push "12h a deleted file is the map check's" 1 "FAIL a.md: mapped to qto doc $A, but the file does not exist"
calls "12i and makes no hub call" ""
mk_push_tree; g update-ref refs/remotes/origin/master "$(git -C "$E" -c user.name=t -c user.email=t@t.invalid commit-tree -m e "$(git -C "$E" mktree </dev/null)")"; g reset -q --soft origin/master; commit
push "12j new exports with their map rows pass" 0 "OK sub/b.md equals the export of qto doc $B"
mk_push_tree; echo >>"$E/a.md"; commit; cp "$HUB/$A.export" "$T/keep"; sed -i 's/hello A/newer/' "$HUB/$A.export"
push "12k a doc newer than the file fails" 1 "FAIL a.md is not the export of its qto doc $A"
mv "$T/keep" "$HUB/$A.export"
mk_push_tree; hand a.md A; commit
push "12l a silent hub is a WARN NOT RUN" 0 "WARN qto push check NOT RUN for a.md" HUB_DOWN=1
push "12m a hung hub is cut and is a WARN NOT RUN" 0 "(exit 124, time limit)" HUB_HANG=1 QTO_DRIFT_TIMEOUT=1
push "12n no base ref is a WARN NOT RUN" 0 "WARN qto push check NOT RUN: no list" PRE_PUSH_BASE=origin/none
: >"$T/calls"
push "12o no readable desk seat is a WARN NOT RUN" 0 "WARN qto push check NOT RUN for a.md (qto doc $A): no desk seat could be read" QTO_DRIFT_SEAT=
calls "12p and makes no hub call" ""

echo "check-qto-doc-drift: $passes passed, $fails failed"
(( fails == 0 ))

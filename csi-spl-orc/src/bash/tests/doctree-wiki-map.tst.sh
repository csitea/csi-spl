#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_doctree_wiki_map (SPL-7511 piece 2) builds the publish map of
#          a wiki copy in Qto from the Qto tree on every run. The hub is a fake
#          _spl_doctree_call that answers nodes / head / read / export from a
#          fixture tree:
#            R: [doc A (page 1)], F1, doc D (page 4), doc E (no page)
#            F1: [doc B (page 2)], doc C (page 3, its wiki parent is 1)
#   1. the action exists (red before it landed)
#   2. a publish_pages row per page: page id, title, version, the parent and
#      position from the folder listing, the wiki parent (wiki_parent_id);
#      the root page keeps its wiki parent
#   3. a doc added in Qto with no wiki page (E) is in new_pages, with its
#      parent and position: the map is the tree, not a snapshot
#   4. moved: page 3 sits under page 2 in Qto, under page 1 on the wiki
#   5. md/<page id>.md and md/new/<doc>.md are the doc exports
#   6. only read verbs reach the hub
#   7. the same page id on two docs: both left out, named, exit 4; a folder
#      whose first node is not a doc: named, its subtree left out, exit 4; a
#      folder met twice: refused
#   8. QTO_WIKI_OUT inside the repository: refused, no hub call
#   9. the map reads back with doc-hub's guard grammar: one flow mapping per
#      line, strings JSON-quoted, version an int
#  10. the map says master: qto, and each row keeps its wiki parent at the
#      last sync (wiki_parent_id): doc-hub then writes Qto's title and
#      parent, and tells a wiki move from a Qto one (piece 3)
#  11. a folder that lists its sub-folders before its own doc (SPL-10056): the
#      own doc is the one that every other doc there, and a sub-folder's page,
#      names as its wiki parent; the rest keep the listing's order
#  12. no sure own doc (a page moved in, a new doc, a sub-folder's page that
#      names another doc, no page that names one, a doc whose parent_id
#      equals its own page_id): the folder is named, exit 4
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
export IN_ORC_RUN="spl-doctree-export-md spl-doctree-wiki-map"

R=aaaaaaaa-0000-0000-0000-000000000000
F1=bbbbbbbb-0000-0000-0000-000000000000
FX="$T/fx"
mkdir -p "$FX"
node() { printf '{"kind":"%s","id":"%s","doc":"%s"}' "$1" "$2" "${3:-}"; }
nodes() { local f="$1"; shift; local IFS=,; printf '{"nodes":[%s]}\n' "$*" >"$FX/nodes_--parent_$f"; }
doc() { # doc <id> <title> <wiki json|null>
  printf '{"id":"%s","title":%s,"root":"r-%s"}\n' "$1" "$(python3 -c 'import json,sys; print(json.dumps(sys.argv[1]))' "$2")" "$1" >"$FX/head_$1"
  printf '{"items":[{"id":"r-%s","attrs":{"wiki":%s}}]}\n' "$1" "$3" >"$FX/read_$1_--item_r-$1"
  printf '# %s\n\nbody of %s\n' "$2" "$1" >"$FX/export_$1"
}
fixture() {
  rm -f "$FX"/*
  nodes "$R" "$(node doc nA docA)" "$(node folder "$F1")" "$(node doc nD docD)" "$(node doc nE docE)"
  nodes "$F1" "$(node doc nB docB)" "$(node doc nC docC)"
  doc docA "Root page" '{"page_id":"1","version":3,"parent_id":"0"}'
  doc docB "Page two" '{"page_id":"2","version":5,"parent_id":"1"}'
  doc docC 'Page "three"' '{"page_id":"3","version":1,"parent_id":"1"}'
  doc docD "Page four" '{"page_id":"4","version":2,"parent_id":"1"}'
  doc docE "Added in Qto" null
}

run() {
  : >"$T/calls"
  SNIPPET='_spl_doctree_call() { echo "$1" >>"$CALLS"; local k="${1// /_}"; [[ -f "$FX/$k" ]] && cat "$FX/$k"; }
do_spl_doctree_wiki_map' in_orc TENANT_ID=t1 DESK_AGENT=a-1 FX="$FX" CALLS="$T/calls" QTO_WIKI_FOLDER="$R" "$@" >"$T/o" 2>&1
  rc=$?
}
row() { grep -F "page_id: \"$1\"" "$T/out/map.yaml"; }

# 1
fixture
run QTO_WIKI_OUT="$T/out"
grep -qE 'do_spl_doctree_wiki_map: command not found|no src/bash/run/spl-doctree-wiki-map' "$T/o" &&
  { fail "do_spl_doctree_wiki_map does not exist"; echo "doctree-wiki-map: $fails failure(s)"; exit 1; }
pass "do_spl_doctree_wiki_map exists"

# 2
[[ $rc -eq 0 ]] || fail "the run failed (rc=$rc): $(tail -5 "$T/o")"
[[ "$(row 1)" == '  - { md: "1.md", page_id: "1", title: "Root page", version: 3, parent_id: "0", position: 0, doc: "docA", wiki_parent_id: "0" }' &&
  "$(row 2)" == '  - { md: "2.md", page_id: "2", title: "Page two", version: 5, parent_id: "1", position: 0, doc: "docB", wiki_parent_id: "1" }' &&
  "$(row 3)" == '  - { md: "3.md", page_id: "3", title: "Page \"three\"", version: 1, parent_id: "2", position: 0, doc: "docC", wiki_parent_id: "1" }' &&
  "$(row 4)" == '  - { md: "4.md", page_id: "4", title: "Page four", version: 2, parent_id: "1", position: 1, doc: "docD", wiki_parent_id: "1" }' ]] &&
  pass "a publish_pages row per page, parent and position from the Qto listing" || fail "publish_pages rows: $(cat "$T/out/map.yaml")"

# 3
[[ "$(sed -n '/^new_pages:/,$p' "$T/out/map.yaml")" == 'new_pages:
  - { md: "new/docE.md", title: "Added in Qto", parent_id: "1", parent_doc: "docA", position: 2, doc: "docE" }' ]] &&
  pass "a doc added in Qto is in the map (new_pages), with its parent and position" || fail "new_pages: $(cat "$T/out/map.yaml")"

# 4
[[ "$(python3 -c 'import json,sys; print(json.dumps(json.load(open(sys.argv[1]))["moved"]))' "$T/out/rows.json")" == \
  '[{"page_id": "3", "qto_parent_id": "2", "wiki_parent_id": "1"}]' ]] &&
  pass "moved names page 3: its Qto parent is 2, its wiki parent 1" || fail "moved: $(cat "$T/out/rows.json")"

# 5
grep -q '^body of docC$' "$T/out/md/3.md" && grep -q '^# Page "three"$' "$T/out/md/3.md" && grep -q '^body of docE$' "$T/out/md/new/docE.md" &&
  [[ $(find "$T/out/md" -name '*.md' | wc -l) -eq 5 ]] &&
  pass "md/<page id>.md and md/new/<doc>.md are the doc exports" || fail "md export: $(find "$T/out" -type f) / $(tail -3 "$T/o")"

# 6
[[ -z "$(grep -vE '^(nodes --parent|head|read|export|asset-get) ' "$T/calls")" ]] &&
  pass "only read verbs reach the hub" || fail "a non-read verb: $(grep -vE '^(nodes --parent|head|read|export|asset-get) ' "$T/calls")"

# 7
fixture
doc docD "Page four" '{"page_id":"2","version":2,"parent_id":"1"}'
run QTO_WIKI_OUT="$T/out7" QTO_WIKI_MD=0
[[ $rc -eq 4 ]] && ! grep -qF 'page_id: "2"' "$T/out7/map.yaml" && grep -qF 'page_id: "3"' "$T/out7/map.yaml" &&
  grep -q 'FAIL 1 problem' "$T/o" && grep -q '"on 2 docs"' "$T/o" &&
  pass "a page id on two docs: both left out, named, exit 4" || fail "duplicate page id (rc=$rc): $(cat "$T/o")"
fixture
nodes "$R" "$(node doc nA docA)" "$(node folder cccccccc-0000-0000-0000-000000000000)" "$(node doc nD docD)"
nodes cccccccc-0000-0000-0000-000000000000 "$(node folder "$F1")" "$(node doc nE docE)"
run QTO_WIKI_OUT="$T/out7b" QTO_WIKI_MD=0
[[ $rc -eq 4 ]] && grep -q "its first node is not its page's doc" "$T/o" && grep -qF 'page_id: "1"' "$T/out7b/map.yaml" &&
  grep -qF 'page_id: "4"' "$T/out7b/map.yaml" && ! grep -qF 'page_id: "2"' "$T/out7b/map.yaml" &&
  pass "a folder whose first node is not a doc: named, exit 4" || fail "ownerless folder (rc=$rc): $(cat "$T/o")"

nodes "$F1" "$(node doc nB docB)" "$(node folder "$R")"
run QTO_WIKI_OUT="$T/out7c" QTO_WIKI_MD=0
[[ $rc -eq 1 ]] && grep -q "is listed twice in the tree" "$T/o" &&
  pass "a folder met twice (a cycle) is refused, not walked again" || fail "cycle (rc=$rc): $(tail -3 "$T/o")"

# 8
fixture
run QTO_WIKI_OUT="$APP_ROOT/csi-spl-dat/wiki-map-tst"
[[ $rc -ne 0 && ! -s "$T/calls" ]] && grep -q 'inside this repository' "$T/o" &&
  pass "QTO_WIKI_OUT inside the repository: refused, no hub call" || fail "out in repo (rc=$rc): $(cat "$T/o")"
rm -rf "$APP_ROOT/csi-spl-dat/wiki-map-tst"

# 9
python3 - "$T/out/map.yaml" <<'PY' && pass "every map row reads back with the guard's grammar" || fail "map grammar: $(cat "$T/out/map.yaml")"
import json, re, sys
ROW = re.compile(r'^\s*-\s*\{(.*)\}\s*$')
PAIR = re.compile(r'(\w+):\s*("(?:[^"\\]|\\.)*"|[^,}]+)')
rows = [dict((k, json.loads(v) if v.startswith('"') else int(v)) for k, v in PAIR.findall(ROW.match(l).group(1)))
        for l in open(sys.argv[1]) if ROW.match(l)]
assert len(rows) == 5, rows
assert rows[2]["title"] == 'Page "three"' and rows[2]["version"] == 1, rows[2]
PY

# 10
[[ "$(grep -n '^master:' "$T/out/map.yaml")" == "$(($(grep -n '^publish_pages:' "$T/out/map.yaml" | cut -d: -f1) - 1)):master: qto" ]] &&
  pass "the map says master: qto, on the line above publish_pages" || fail "master key: $(cat "$T/out/map.yaml")"

# 11: R lists F1, D, then its own doc A, then a second sub-folder F2 that lists
# its own sub-folder F3 first
F2=dddddddd-0000-0000-0000-000000000000
F3=eeeeeeee-0000-0000-0000-000000000000
folder_first() {
  fixture
  nodes "$R" "$(node folder "$F1")" "$(node doc nD docD)" "$(node doc nA docA)" "$(node folder "$F2")"
  nodes "$F2" "$(node folder "$F3")" "$(node doc nG docG)"
  nodes "$F3" "$(node doc nH docH)"
  doc docG "Page seven" '{"page_id":"7","version":1,"parent_id":"1"}'
  doc docH "Page eight" '{"page_id":"8","version":1,"parent_id":"7"}'
}
places() { python3 -c 'import json,sys; print(" ".join("%s<%s@%s" % (p["page_id"], p["parent_id"], p["position"]) for p in sorted(json.load(open(sys.argv[1]))["pages"], key=lambda p: p["page_id"])))' "$1/rows.json"; }
folder_first
run QTO_WIKI_OUT="$T/out11" QTO_WIKI_MD=0
[[ $rc -eq 0 && "$(places "$T/out11")" == "1<0@0 2<1@0 3<2@0 4<1@1 7<1@2 8<7@0" ]] &&
  pass "sub-folders before the own doc: mapped, the others in the listing's order" || fail "folder first (rc=$rc): $(places "$T/out11") $(tail -2 "$T/o")"

# 12
unsure() { # <what>: the run names folder R only and maps no page of it
  run QTO_WIKI_OUT="$T/out12" QTO_WIKI_MD=0
  [[ $rc -eq 4 && -z "$(places "$T/out12")" ]] && grep -q "FAIL 1 problem.*$R.*its first node is not its page's doc" "$T/o" &&
    pass "no sure own doc, $1: named, exit 4" || fail "$1 (rc=$rc): $(places "$T/out12") $(tail -2 "$T/o")"
}
folder_first
doc docD "Moved in" '{"page_id":"4","version":2,"parent_id":"99"}'
unsure "a page moved in"
folder_first
doc docD "Added in Qto" null
unsure "a new doc beside it"
folder_first
nodes "$R" "$(node folder "$F1")" "$(node doc nA docA)" "$(node doc nD docD)" "$(node folder "$F2")"
doc docG "Page seven" '{"page_id":"7","version":1,"parent_id":"4"}'
unsure "a sub-folder's page names another doc"
folder_first
nodes "$R" "$(node folder "$F1")" "$(node doc nA docA)"
doc docB "Page two" '{"page_id":"2","version":5,"parent_id":"99"}'
unsure "no page names it"
folder_first
nodes "$R" "$(node folder "$F1")" "$(node doc nA docA)"
nodes "$F1" "$(node doc nB docB)"
doc docA "Root page" '{"page_id":"1","version":3,"parent_id":"1"}'
doc docB "Page two" '{"page_id":"2","version":5,"parent_id":"99"}'
unsure "its own parent_id equals its page_id"

echo "doctree-wiki-map: $fails failure(s)"
((fails == 0))

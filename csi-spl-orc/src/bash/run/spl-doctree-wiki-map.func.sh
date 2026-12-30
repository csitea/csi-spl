#!/bin/bash
#------------------------------------------------------------------------------
# @description The publish map of a wiki copy in Qto, built from the Qto tree on
# @description every run (SPL-7511 piece 2, spec 137): no hand-made map, no
# @description snapshot. QTO_WIKI_FOLDER is a Qto folder holding a wiki page
# @description tree: a folder owned by page P lists P's own doc (first, or the one
# @description its other pages name as their wiki parent) and P's children in
# @description order (a doc, or the folder a child with children owns). Each imported page's doc keeps its wiki page id and synced
# @description version on its root (attrs.wiki). It only reads Qto, and writes
# @description QTO_WIKI_OUT only: map.yaml (doc-hub's publish map, master: qto:
# @description a publish_pages row per page with md, page_id, title, version,
# @description parent_id, position, doc and wiki_parent_id; a new_pages row per
# @description doc with no wiki page yet), rows.json (also "moved": a page whose Qto parent
# @description is not its wiki parent, and "problems"), and md/<page id>.md (or
# @description md/new/<doc id>.md) with its pictures, the export of
# @description do_spl_doctree_export_md. A page in "problems" (its folder
# @description has no sure own doc, its page id on two docs, no version)
# @description is left out of the map and the run exits 4.
# @param ENV (required) - dev or prd (the hub the Qto docs live on)
# @param TENANT_ID (required) - the workspace that holds the folder
# @param DESK_AGENT (required) - a seat of this box's desk (do_spl_desk_doctree)
# @param QTO_WIKI_FOLDER (required) - the Qto folder id of the wiki copy
# @param QTO_WIKI_OUT (required) - the package dir to write, outside this repository
# @param QTO_WIKI_MAP_HEAD (optional) - a file of map keys (confluence_base,
# @param   doc_md_base, ...) written on top of map.yaml as it is
# @param QTO_WIKI_MD (optional) - 0: the map and rows only, no md export (default 1)
# @example ENV=prd TENANT_ID=<tenant> DESK_AGENT=<seat> QTO_WIKI_FOLDER=<folder id> QTO_WIKI_OUT=<dir> ./run -a do_spl_doctree_wiki_map
#------------------------------------------------------------------------------
do_spl_doctree_wiki_map() {
  do_require_bin python3 || return 1
  local folder="${QTO_WIKI_FOLDER:-}" out="${QTO_WIKI_OUT:-}" py="$PROJ_PATH/src/bash/run/spl-doctree-wiki-map.py"
  local rc=0 n doc rel
  [[ "$folder" =~ ^[0-9a-f-]{36}$ ]] || { do_log "FATAL QTO_WIKI_FOLDER must be a Qto folder id, got '$folder'"; return 1; }
  [[ -n "$out" ]] || { do_log "FATAL QTO_WIKI_OUT is required: the package dir to write"; return 1; }
  mkdir -p "$out" && out="$(cd "$out" && pwd -P)" || { do_log "FATAL QTO_WIKI_OUT $out cannot be made"; return 1; }
  if [[ "$out/" == "$(cd "$APP_PATH" && pwd -P)/"* ]]; then
    do_log "FATAL QTO_WIKI_OUT $out is inside this repository; a wiki copy never goes to git here"
    return 1
  fi
  if [[ -n "${QTO_WIKI_MAP_HEAD:-}" && ! -r "$QTO_WIKI_MAP_HEAD" ]]; then
    do_log "FATAL QTO_WIKI_MAP_HEAD $QTO_WIKI_MAP_HEAD is not readable"
    return 1
  fi
  _spl_wiki_map_tree "$folder" "$out/tree.json" || return 1
  python3 "$py" rows "$out/tree.json" >"$out/rows.json" || { do_log "FATAL the map rows were not built from $out/tree.json"; return 1; }
  { [[ -z "${QTO_WIKI_MAP_HEAD:-}" ]] || cat "$QTO_WIKI_MAP_HEAD"
    echo "# built from Qto folder $folder by do_spl_doctree_wiki_map at $(date -u +%Y-%m-%dT%H:%M:%SZ); rebuilt every run, never edited"
    python3 "$py" yaml "$out/rows.json"; } >"$out/map.yaml.tmp" && mv "$out/map.yaml.tmp" "$out/map.yaml" || return 1
  read -r n < <(python3 -c 'import json,sys; r=json.load(open(sys.argv[1])); print(len(r["pages"]), len(r["new"]), len(r["moved"]), len(r["problems"]))' "$out/rows.json")
  do_log "INFO map $out/map.yaml: pages new moved problems = $n"
  if [[ "${QTO_WIKI_MD:-1}" != 0 ]]; then
    while IFS=$'\t' read -r doc rel; do
      QTO_ROOT="$out/md" QTO_FS="" QTO_WS="$TENANT_ID" _spl_doctree_export_one "$doc" "$rel" || rc=1
    done < <(python3 -c '
import json, sys
r = json.load(open(sys.argv[1]))
for p in r["pages"] + r["new"]:
    print(p["doc"] + "\t" + p["md"])' "$out/rows.json")
    (( rc == 0 )) || { do_log "FATAL a page was not exported (above); the package in $out is incomplete"; return 1; }
  fi
  if [[ "${n##* }" != 0 ]]; then
    do_log "FAIL ${n##* } problem(s) in the Qto tree, their pages left out of the map: $(python3 -c 'import json,sys; print(json.dumps(json.load(open(sys.argv[1]))["problems"]))' "$out/rows.json" | cut -c1-600)"
    return 4
  fi
  do_log "OK the publish map of Qto folder $folder is $out/map.yaml"
}

# _spl_wiki_map_tree <folder id> <json file>: the folder tree and each doc's
# title and attrs.wiki, as the JSON spl-doctree-wiki-map.py rows reads.
_spl_wiki_map_tree() {
  local tmp rc=0
  tmp="$(mktemp -d /tmp/doctree-wiki-map.XXXXXX)" || return 1
  _spl_wiki_map_walk "$1" "$tmp" || rc=1
  (( rc )) || python3 -c '
import glob, json, os, sys
tmp, top = sys.argv[1], sys.argv[2]
def last(path):
    lines = [l for l in open(path, encoding="utf-8").read().splitlines() if l.startswith("{")]
    return json.loads(lines[-1])
folders = {os.path.basename(p)[:-11]: last(p).get("nodes") or [] for p in glob.glob(tmp + "/*.nodes.json")}
docs = {}
for p in glob.glob(tmp + "/*.head.json"):
    doc = os.path.basename(p)[:-10]
    items = last(tmp + "/" + doc + ".root.json").get("items") or []
    root = items[0] if items and not items[0].get("parent") else {}
    docs[doc] = {"title": last(p).get("title") or "", "wiki": (root.get("attrs") or {}).get("wiki")}
json.dump({"root": top, "folders": folders, "docs": docs}, open(sys.argv[3], "w", encoding="utf-8"), ensure_ascii=False)' "$tmp" "$1" "$2" || rc=1
  rm -rf "$tmp"
  (( rc == 0 )) || do_log "FATAL the Qto tree of folder $1 was not read"
  return "$rc"
}

# _spl_wiki_map_walk <folder id> <tmp dir>: each folder's listing to
# <id>.nodes.json, each doc's head and root read to <doc>.head.json and
# <doc>.root.json, depth first. A folder met twice is refused, never walked
# again.
_spl_wiki_map_walk() {
  local folder="$1" tmp="$2" kind id doc root
  [[ ! -e "$tmp/$folder.nodes.json" ]] || { do_log "FATAL Qto folder $folder is listed twice in the tree"; return 1; }
  _spl_doctree_call "nodes --parent $folder" >"$tmp/$folder.nodes.json" || return 1
  while IFS=$'\t' read -r kind id doc; do
    if [[ "$kind" == folder ]]; then
      _spl_wiki_map_walk "$id" "$tmp" || return 1
    elif [[ "$kind" == doc ]]; then
      _spl_doctree_call "head $doc" >"$tmp/$doc.head.json" || return 1
      root="$(python3 -c '
import json, sys
print(json.loads([l for l in open(sys.argv[1]).read().splitlines() if l.startswith("{")][-1])["root"])' "$tmp/$doc.head.json")" || return 1
      _spl_doctree_call "read $doc --item $root" >"$tmp/$doc.root.json" || return 1
    fi
  done < <(python3 -c '
import json, sys
lines = [l for l in open(sys.argv[1]).read().splitlines() if l.startswith("{")]
for n in (json.loads(lines[-1]).get("nodes") or []) if lines else []:
    print("%s\t%s\t%s" % (n.get("kind"), n.get("id"), n.get("doc") or ""))' "$tmp/$folder.nodes.json")
}

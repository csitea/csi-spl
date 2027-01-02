#!/bin/bash

#------------------------------------------------------------------------------
# @description Fail when a md file that is a qto doc's export (spec 137, the
#   map csi-spl-doc/doc/md/qto-docs.tsv) drifts from its qto doc (SPL-2164).
#   Two checks:
#   map (default, no hub, well under a second; the cheap pre-push part and
#   CI run it):
#     1 each map row is <uuid> TAB <repo-relative .md> TAB <repo|workspace id>
#       ("repo" = the system tenant's repository docs; SPL-3541), then
#       optionally TAB <languages> (spec 202 section 7.1): a <stem>.<lang>.md
#       of one must say it is that translation of the row's doc; not there
#       = not published yet, no finding
#     2 no doc id and no path is mapped twice
#     3 each mapped file exists and carries exactly one generated-from line
#       ("> Generated from qto doc `<id>`; edit it there. Workspace `<ws>`."),
#       naming ITS map id and ITS row's workspace; a .txt row (a seed text
#       under csi-spl-orc features/<name>/assets/, SPL-8819) must exist and
#       carries no such line: only the live check compares it
#     4 no md file carries a generated-from line without a map row; in a
#       git checkout only TRACKED md files are read, so a git-ignored
#       generated one (a terraform modules/README.md) is not (SPL-2307);
#       a test fixture (*/tests/*.fixture.md, a pinned copy of exports such
#       as the spool-install CLAUDE.md fixture) is not either (SPL-7088)
#     5 the known-drift list (QTO_DRIFT_KNOWN) names only files that still
#       fail 1-4: a fixed one must leave the list (a ratchet)
#     6 every row's and every stamp's workspace is in cnf
#       docs.repo_export_tenants (QTO_TENANT_CNF; spec 114 section 9.4.2,
#       SPL-3541): a private workspace's doc never lands in this PUBLIC
#       repository. A stamp naming no workspace, a bad row and an unreadable
#       or empty cnf list FAIL too, and the known-drift list never makes
#       one of these a WARN
#     7 the hand-copy check (SPL-3541): no md line equals a private
#       workspace doc's id, title or heading, by the hashed index of
#       do_spl_private_doc_index (QTO_PRIVATE_INDEX, outside the repo;
#       qto-private-index.py check). FAIL names file:line, never the text.
#       No index: a WARN that it was NOT RUN, or a FAIL once cnf
#       docs.private_index_required is true
#   It cannot see a hand edit of the text under a correct stamp: the qto docs
#   live on the hub (the system tenant for "repo" rows, spec 137 unified-fs.md
#   section 1), which CI cannot reach. That is the live check:
#   live (QTO_DRIFT_LIVE=1, a box with a seated desk): exports every mapped
#   doc in compare mode (do_spl_doctree_export_md QTO_CHECK=1, nothing
#   written) and fails on each file whose bytes differ from its qto doc's
#   export, naming it. QTO_DRIFT_FS=repo|workspace limits it to one tree.
#   push (QTO_DRIFT_FILES set, the pre-push hygiene part, SPL-10442): the
#   live compare of only the exported files in that list (the files a push
#   changes). One that differs is a FAIL naming the file, its doc id and the
#   two commands (edit the doc, export); on the known-drift list, a WARN. One
#   that was not compared (no hub, no desk or seat, a time limit) is a WARN
#   that says NOT RUN. No exported file in the list: no hub call. It never
#   prints text of a doc.
#   Read-only. A failure names the file and the rule.
# @param QTO_DRIFT_TREE (optional) - default: $APP_PATH, the checkout to read
# @param QTO_MAP (optional) - default <tree>/csi-spl-doc/doc/md/qto-docs.tsv
# @param QTO_DRIFT_KNOWN (optional) - default
#   <tree>/csi-spl-doc/doc/md/qto-docs-drift-known.tsv (path TAB reason): the
#   files the map check reports as WARN, not FAIL
# @param QTO_TENANT_CNF (optional) - default
#   <tree>/csi-spl-cnf/csi-spl/all.env.yaml, the cnf of rule 6
# @param QTO_PRIVATE_INDEX (optional) - rule 7's index; default
#   ${XDG_STATE_HOME:-$HOME/.local/state}/csi-spl/qto-private-index.txt
# @param QTO_DRIFT_LIVE (optional) - 1: also the live check; then ENV,
#   TENANT_ID and DESK_AGENT must be set (do_spl_doctree_export_md)
# @param QTO_DRIFT_FS (optional) - live only: repo or workspace; default both
# @param QTO_DRIFT_FILES (optional) - repo-relative paths, one per line: also
#   the push check over them (set but empty: none of them, no hub call)
# @param QTO_DRIFT_SEAT (optional) - push check: the desk seat that reads;
#   default the box's role seat 1; neither readable: NOT RUN, no hub call
# @param QTO_DRIFT_TIMEOUT (optional) - push check: seconds for all its hub
#   reads, default 60; a file not reached by then is NOT RUN
# @example ./run -a do_check_qto_doc_drift
# @example QTO_DRIFT_LIVE=1 ENV=prd TENANT_ID=t1 DESK_AGENT=<seat> ./run -a do_check_qto_doc_drift
#------------------------------------------------------------------------------
do_check_qto_doc_drift() {
  local tree="${QTO_DRIFT_TREE:-${APP_PATH:-}}" rc=0
  [[ -n "$tree" && -d "$tree" ]] || { _qdd_log "FATAL QTO_DRIFT_TREE is not a directory: '$tree'"; return 1; }
  local map="${QTO_MAP:-$tree/csi-spl-doc/doc/md/qto-docs.tsv}"
  local known="${QTO_DRIFT_KNOWN:-$tree/csi-spl-doc/doc/md/qto-docs-drift-known.tsv}"
  [[ -r "$map" ]] || { _qdd_log "FATAL no qto doc map: $map"; return 1; }
  command -v python3 >/dev/null || { _qdd_log "FATAL python3 is not on PATH"; return 1; }
  local cnf="${QTO_TENANT_CNF:-$tree/csi-spl-cnf/csi-spl/all.env.yaml}"
  _qdd_map "$tree" "$map" "$known" "$cnf" || rc=1
  _qdd_private "$tree" "$cnf" || rc=1
  if [[ "${QTO_DRIFT_LIVE:-0}" == 1 ]]; then
    _qdd_live "$map" || rc=1
  fi
  if [[ -n "${QTO_DRIFT_FILES+x}" ]]; then
    _qdd_push "$tree" "$map" "$known" || rc=1
  fi
  return "$rc"
}

_qdd_log() { if declare -F do_log >/dev/null; then do_log "$*"; else echo "$*"; fi; }

# _qdd_map <tree> <map> <known> <cnf>: rules 1-6 of the header, by
# check-qto-doc-drift.py; one log line per finding.
_qdd_map() {
  local py out rc=0
  py="$(dirname "${BASH_SOURCE[0]}")/check-qto-doc-drift.py"
  out="$(python3 "$py" "$1" "$2" "$3" "$4")" || rc=$?
  while IFS= read -r line; do [[ -n "$line" ]] && _qdd_log "$line"; done <<<"$out"
  (( rc == 0 )) || _qdd_log "FAIL qto doc drift: export the doc again (cd csi-spl-orc && QTO_DOC=<id> ./run -a do_spl_doctree_export_md) or fix its map row"
  return "$rc"
}

# _qdd_private <tree> <cnf>: rule 7 of the header, by qto-private-index.py.
_qdd_private() {
  local py out rc=0
  local idx="${QTO_PRIVATE_INDEX:-${XDG_STATE_HOME:-$HOME/.local/state}/csi-spl/qto-private-index.txt}"
  py="$(dirname "${BASH_SOURCE[0]}")/qto-private-index.py"
  out="$(python3 "$py" check "$1" "$idx" "$2")" || rc=$?
  while IFS= read -r line; do [[ -n "$line" ]] && _qdd_log "$line"; done <<<"$out"
  return "$rc"
}

# _qdd_live <map>: the mapped docs exported in compare mode (QTO_CHECK=1),
# only the rows of QTO_DRIFT_FS when it is set.
_qdd_live() {
  local map="$1" want="${QTO_DRIFT_FS:-}" tmp rc=0
  [[ -z "$want" || "$want" == repo || "$want" == workspace ]] ||
    { _qdd_log "FATAL QTO_DRIFT_FS is repo or workspace, not '$want'"; return 1; }
  declare -F do_spl_doctree_export_md >/dev/null ||
    { _qdd_log "FATAL the live check needs do_spl_doctree_export_md: run it through csi-spl-orc ./run"; return 1; }
  tmp="$(mktemp /tmp/qto-drift-map.XXXXXX)" || return 1
  awk -F'\t' -v w="$want" '/^#/ || NF < 2 { next } { fs = ($3 == "repo" ? "repo" : "workspace") } w == "" || fs == w' "$map" >"$tmp"
  QTO_MAP="$tmp" QTO_CHECK=1 do_spl_doctree_export_md || rc=1
  rm -f "$tmp"
  return "$rc"
}

# _qdd_push <tree> <map> <known>: the push check of the header over
# QTO_DRIFT_FILES. The verdict per file is read from the export's own lines, so
# a file it never reached is NOT RUN, whatever its exit code was.
_qdd_push() {
  local tree="$1" map="$2" known="$3" tmp doc rel fs seat why erc=0 rc=0
  tmp="$(mktemp -d)" || return 1
  _qdd_push_rows "$tree" "$map" "$tmp"
  if [[ ! -s "$tmp/files" ]]; then
    _qdd_log "OK qto push check: no exported file changed, the hub was not asked"
    rm -rf "$tmp"; return 0
  fi
  seat="$(_qdd_push_seat "$tree")"
  if [[ -n "$seat" ]]; then
    _qdd_push_export "$tree" "$tmp/map" "$seat" >"$tmp/out" 2>&1 || erc=$?
    why="the hub or this box's desk gave no answer (exit $erc$( ((erc == 124)) && echo ', time limit'))"
  else
    : >"$tmp/out"; why="no desk seat could be read on this box (set QTO_DRIFT_SEAT)"
  fi
  while IFS=$'\t' read -r doc rel fs; do
    if grep -qF "FAIL $rel differs from qto doc " "$tmp/out"; then
      if [[ -r "$known" ]] && grep -qxF -- "$rel" <<<"$(cut -f1 "$known")"; then
        _qdd_log "WARN $rel differs from qto doc $doc (known drift)"
      else
        _qdd_push_fail "$doc" "$rel" "$fs"; rc=1
      fi
    elif grep -qF "OK $rel unchanged (qto doc " "$tmp/out"; then
      _qdd_log "OK $rel equals the export of qto doc $doc"
    else
      _qdd_log "WARN qto push check NOT RUN for $rel (qto doc $doc): $why; a hand edit of it would not be seen. See why: $(_qdd_push_cmd "$doc" QTO_CHECK=1)"
    fi
  done <"$tmp/files"
  rm -rf "$tmp"
  return "$rc"
}

# _qdd_push_rows <tree> <map> <tmp dir>: the files of QTO_DRIFT_FILES that
# exist and are a map row's export or one of its translations: <tmp>/files
# (source doc id, path, tree), and the rows to compare, <tmp>/map, each with
# only the languages that changed. A deleted file is the map check's.
_qdd_push_rows() {
  local f
  while IFS= read -r f; do
    [[ -z "$f" || ! -f "$1/$f" ]] || printf '%s\n' "$f"
  done <<<"$QTO_DRIFT_FILES" >"$3/changed"
  : >"$3/files"; : >"$3/map"
  awk -F'\t' -v OFS='\t' -v files="$3/files" -v map="$3/map" '
    FILENAME == ARGV[1] { changed[$0]; next }
    /^#/ || NF < 3 { next }
    { langs = ""; stem = $2; sub(/\.md$/, "", stem); n = split($4, la, /[ ,]+/)
      if ($2 in changed) print $1, $2, $3 >files
      for (i = 1; i <= n; i++) if (la[i] != "" && (stem "." la[i] ".md") in changed) {
        langs = langs (langs == "" ? "" : ",") la[i]; print $1, stem "." la[i] ".md", $3 >files }
      if (langs != "") print $1, $2, $3, langs >map
      else if ($2 in changed) print $1, $2, $3 >map }' "$3/changed" "$2"
}

# _qdd_push_seat <tree>: the desk seat that reads: QTO_DRIFT_SEAT, else the
# box's role seat 1; nothing when neither can be read.
_qdd_push_seat() {
  if [[ -n "${QTO_DRIFT_SEAT:-}" ]]; then printf '%s' "$QTO_DRIFT_SEAT"; return 0; fi
  (source "$1/csi-spl-orc/src/bash/features/spawn-agents/lib/spool-env.inc.sh" && spl_role_seat 1) 2>/dev/null || true
}

# _qdd_push_export <tree> <map> <seat>: that tree's own export in compare mode
# over the map, in its own process (the gate sources this file without ./run).
_qdd_push_export() {
  cd "$1/csi-spl-orc" &&
    env -u PROJ_PATH -u APP_PATH -u ORG_PATH -u BASE_PATH -u VAR_DIR -u QTO_DOC -u QTO_MAP_SEED -u DESK_BOX \
      ENV=prd TENANT_ID=t1 DESK_AGENT="$3" QTO_CHECK=1 QTO_MAP="$2" \
      timeout -k 5 "${QTO_DRIFT_TIMEOUT:-60}" ./run -a do_spl_doctree_export_md
}

# _qdd_push_cmd <doc id> [VAR=value]: the export command of one doc.
_qdd_push_cmd() {
  echo "cd csi-spl-orc && ENV=prd TENANT_ID=t1 DESK_AGENT=<your seat>${2:+ $2} QTO_DOC=$1 ./run -a do_spl_doctree_export_md"
}

# _qdd_push_fail <doc id> <path> <map column 3>: the FAIL and its two commands.
_qdd_push_fail() {
  local fs=""; [[ "$3" != repo ]] || fs=" DOCTREE_FS=repo"
  _qdd_log "FAIL $2 is not the export of its qto doc $1: a hand edit, or a newer doc not exported yet. Never edit this file by hand:"
  _qdd_log "  1 edit the doc: cd csi-spl-orc && AGENT_ID=<your seat> ENV=prd TENANT_ID=t1 DESK_AGENT=<your seat>$fs DOCTREE_ARGS='edit $1 <item id> --field body' DOCTREE_IN=<file> DRY_RUN=0 ./run -a do_spl_desk_doctree"
  _qdd_log "  2 export it: $(_qdd_push_cmd "$1"), then commit the file"
}

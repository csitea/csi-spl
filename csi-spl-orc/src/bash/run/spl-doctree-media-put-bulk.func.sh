#!/bin/bash
#------------------------------------------------------------------------------
# @description Store many files (pdf, office, svg, csv, pictures ...) in Qto
# @description docs, file by file, through `spool doctree media-put` run by
# @description do_spl_desk_doctree (spec 190, SPL-7171). MEDIA_MAP names one
# @description file per line: `<file name>\t<qto doc id>[\t<stored name>]`;
# @description blank lines and lines starting with # are skipped. Each file is
# @description read from MEDIA_DIR (a base name, no /). One log line per file:
# @description `imported <file> -> <doc> as <name> (kind <kind>)`, `refused <code>
# @description <file>` (the hub's code, e.g. 415 denied_type), `over cap <file>`,
# @description `failed <file>` (any other error), `skip done <file>`, or with
# @description DRY_RUN=1 `would import <file>` after the parse-only check.
# @description Resumable: every imported file is appended to the done-ledger
# @description (MEDIA_LEDGER, default `<MEDIA_MAP>.done`) and a re-run skips
# @description the map lines already in it. Exit 1 when any file failed.
# @description MEDIA_DIR must lie where do_spl_desk_doctree reads a file: the
# @description caller's worktree, /tmp or /var/spool-hub/dispatch.
# @param MEDIA_DIR (required) - the directory holding the files
# @param MEDIA_MAP (required) - the map file, one `<file>\t<doc>[\t<name>]` per line
# @param ENV (required) - dev or prd (or self), passed to do_spl_desk_doctree
# @param TENANT_ID (required) - the workspace the docs are in
# @param DESK_AGENT (required) - the desk seat the uploads run as (a DRY_RUN=0
# @param   write needs it to be the caller, AGENT_ID)
# @param MEDIA_LEDGER (optional) - the done-ledger, default `<MEDIA_MAP>.done`
# @param DOCTREE_FS (optional) - workspace (default) or repo, as do_spl_desk_doctree
# @param DRY_RUN (optional) - 1 (default): check each line and file, write nothing; 0 uploads
# @example MEDIA_DIR=/tmp/import MEDIA_MAP=/tmp/import/map.tsv ENV=prd TENANT_ID=t1 DESK_AGENT=c-123 ./run -a do_spl_doctree_media_put_bulk
#------------------------------------------------------------------------------
do_spl_doctree_media_put_bulk() {
  local dir="${MEDIA_DIR:?MEDIA_DIR must be set (the directory holding the files)}"
  local map="${MEDIA_MAP:?MEDIA_MAP must be set (one <file>\\t<doc>[\\t<name>] per line)}"
  : "${ENV:?ENV must be set}" "${TENANT_ID:?TENANT_ID must be set}" "${DESK_AGENT:?DESK_AGENT must be set}"
  local ledger="${MEDIA_LEDGER:-$map.done}" dry=1
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  [[ -d "$dir" ]] || { do_log "FATAL MEDIA_DIR is not a directory: $dir"; return 1; }
  [[ -f "$map" && -r "$map" ]] || { do_log "FATAL MEDIA_MAP is not a readable file: $map"; return 1; }
  if (( ! dry )); then
    touch "$ledger" 2>/dev/null || { do_log "FATAL the done-ledger cannot be written: $ledger"; return 1; }
  fi
  local line n=0 ok=0 skip=0 bad=0 rc
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    [[ -z "${line//[[:space:]]/}" || "$line" == \#* ]] && continue
    n=$((n + 1)); rc=0
    _spl_media_bulk_one "$dir" "$ledger" "$dry" "$line" || rc=$?
    case "$rc" in 0) ok=$((ok + 1)) ;; 2) skip=$((skip + 1)) ;; *) bad=$((bad + 1)) ;; esac
  done <"$map"
  local verb=imported; (( dry )) && verb="would import"
  do_log "INFO media-put bulk: $n line(s): $ok $verb, $skip skipped as done, $bad failed (ledger $ledger)"
  (( dry )) && do_log "OK DRY_RUN nothing was written. Re-run with DRY_RUN=0 to upload."
  (( bad == 0 ))
}

# _spl_media_bulk_one <dir> <ledger> <dry> <map line>: one file. 0 imported
# (or would be), 2 skipped as done, 1 failed; one log line either way.
_spl_media_bulk_one() {
  local dir="$1" ledger="$2" dry="$3" line="$4" file doc name extra
  IFS=$'\t' read -r file doc name extra <<<"$line"
  if [[ -z "$file" || -z "$doc" || -n "$extra" || "$file" == */* || "$file" == . || "$file" == .. ]]; then
    do_log "ERROR failed bad map line (want <file>\\t<doc>[\\t<name>], a base name): $line"; return 1
  fi
  local key="$file"$'\t'"$doc"$'\t'"$name"
  if [[ -f "$ledger" ]] && K="$key" awk -F'\t' '($1 "\t" $2 "\t" $3) == ENVIRON["K"] { f = 1 } END { exit !f }' "$ledger"; then
    do_log "INFO skip done $file -> $doc"; return 2
  fi
  [[ -f "$dir/$file" ]] || { do_log "ERROR failed $file: not in MEDIA_DIR"; return 1; }
  local args out rc=0
  args="$(python3 -c 'import shlex,sys; print(shlex.join(a for a in sys.argv[1:] if a))' media-put "$doc" ${name:+--name} "$name")" ||
    { do_log "ERROR failed $file: the arguments do not quote"; return 1; }
  out="$(DOCTREE_ARGS="$args" DOCTREE_IN="$dir/$file" DRY_RUN="$dry" do_spl_desk_doctree 2>&1)" || rc=$?
  _spl_media_bulk_report "$file" "$doc" "$rc" "$out" "$dry" || return 1
  (( dry )) && return 0
  printf '%s\t%s\n' "$key" "$(_spl_media_bulk_field "$out" name)" >>"$ledger"
}

# _spl_media_bulk_report <file> <doc> <rc> <output> <dry>: the file's log line;
# 1 when it failed.
_spl_media_bulk_report() {
  local file="$1" doc="$2" rc="$3" out="$4" dry="$5" code
  if (( rc == 0 )); then
    if (( dry )); then do_log "INFO would import $file -> $doc"; return 0; fi
    do_log "OK imported $file -> $doc as $(_spl_media_bulk_field "$out" name) (kind $(_spl_media_bulk_field "$out" kind))"
    return 0
  fi
  if [[ "$out" == *"over cap"* || "$out" == *"413: too_large"* || "$out" == *"413: too large"* ]]; then
    do_log "ERROR over cap $file: $(_spl_media_bulk_tail "$out")"; return 1
  fi
  code="$(grep -oE '\b4[0-9]{2}: [a-z_]+' <<<"$out" | tail -n 1)"
  if [[ -n "$code" ]]; then
    do_log "ERROR refused ${code/: / } $file: $(_spl_media_bulk_tail "$out")"; return 1
  fi
  do_log "ERROR failed $file (exit $rc): $(_spl_media_bulk_tail "$out")"
  return 1
}

# _spl_media_bulk_tail <output>: its last non-empty line, for the log.
_spl_media_bulk_tail() { grep -v '^[[:space:]]*$' <<<"$1" | tail -n 1; }

# _spl_media_bulk_field <output> <key>: one string field of the hub's JSON
# answer (the last line that parses as a JSON object), "?" when none.
_spl_media_bulk_field() {
  python3 -c '
import json, sys
for l in reversed(sys.argv[1].splitlines()):
    try:
        d = json.loads(l)
    except ValueError:
        continue
    if isinstance(d, dict):
        print(d.get(sys.argv[2], "?")); break
else:
    print("?")' "$1" "$2"
}

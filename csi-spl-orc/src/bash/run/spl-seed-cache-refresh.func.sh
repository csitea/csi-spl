#!/bin/bash
#------------------------------------------------------------------------------
# @description Refresh this box's cache of the truth rule, the first sentence
# @description of every seed, from its master Qto doc (spec 200 section 6.3,
# @description SPL-8819). The doc is the qto-docs.tsv row of
# @description seed-truth-rule.txt; the text is the one code block of its
# @description Prompt section, read with do_spl_desk_doctree export. A text
# @description that spool_truth_rule_ok refuses is never cached. The file,
# @description $SPOOL_ROOT/dispatch/prompt-cache/seed-truth-rule.txt, is written
# @description to a temp name beside it, then renamed, so a reader sees the old
# @description or the new text, never half of one. Each good run renews its
# @description time, also when the text is the same: spool_truth_rule
# @description (spawn-agents/lib/spool-env.inc.sh) reads a file older than
# @description SPOOL_SEED_CACHE_STALE_S as missing and takes the git file. A
# @description failed run leaves the file as it is. The box cron row
# @description prompts-sys-export runs it hourly. No spawn calls it.
# @description Dry run unless DRY_RUN=0: it reads the doc and writes nothing.
# @param SEED_CACHE_ENV (optional) - the hub env of the doc, default prd
# @param SEED_CACHE_AGENT (optional) - the desk seat that reads the doc, default the orchestrator role seat (spl_role_seat 1)
# @param SEED_CACHE_EXPORT_CMD (optional, tests) - run as <cmd> <doc id>, prints the export
# @param QTO_MAP (optional) - default <repo>/csi-spl-doc/doc/md/qto-docs.tsv
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ./run -a do_spl_seed_cache_refresh
# @example DRY_RUN=0 ./run -a do_spl_seed_cache_refresh
#------------------------------------------------------------------------------
do_spl_seed_cache_refresh() {
  local dry="${DRY_RUN:-1}" rel=csi-spl-orc/src/bash/features/spawn-agents/assets/seed-truth-rule.txt
  local map="${QTO_MAP:-$APP_PATH/csi-spl-doc/doc/md/qto-docs.tsv}" doc ws tmp f rc=0
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got: '$dry'"; return 1; }
  SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}"
  declare -F spool_truth_rule_ok >/dev/null ||
    source "$PROJ_PATH/src/bash/features/spawn-agents/lib/spool-env.inc.sh"
  read -r doc ws < <(awk -F'\t' -v r="$rel" '$2 == r { print $1, $3; exit }' "$map" 2>/dev/null)
  [[ -n "$doc" && -n "$ws" ]] || { do_log "FATAL seed-cache: no row for $rel in $map"; return 1; }
  tmp="$(mktemp -d)" || return 1
  if ! _spl_seed_cache_text "$doc" "$ws" "$tmp" >"$tmp/text"; then
    do_log "FATAL seed-cache: qto doc $doc ($ws) was not read, the cache stays as it is: $(tail -n 2 "$tmp/err" 2>/dev/null | tr '\n' ' ' | cut -c1-300)"; rc=1
  elif ! spool_truth_rule_ok "$tmp/text"; then
    do_log "FATAL seed-cache: the Prompt block of qto doc $doc ($ws) is not a valid truth rule (one plain line, at most $SPOOL_TRUTH_RULE_MAX bytes, opening with TRUTH FIRST); the cache stays as it is"; rc=1
  else
    f="$(spool_truth_rule_cache)"
    if [[ "$dry" == 1 ]]; then
      do_log "OK seed-cache: DRY_RUN would write $(wc -c <"$tmp/text") bytes of qto doc $doc to $f"
    else
      _spl_seed_cache_put "$tmp/text" "$f" && do_log "OK seed-cache: $f holds qto doc $doc ($(wc -c <"$f") bytes)" || rc=1
    fi
  fi
  rm -rf "$tmp"
  return "$rc"
}

# _spl_seed_cache_text <doc id> <workspace> <tmp dir>: the doc's Prompt block
# on stdout; what went wrong in <tmp dir>/err.
_spl_seed_cache_text() {
  local fs="" ws="$2"
  if [[ -n "${SEED_CACHE_EXPORT_CMD:-}" ]]; then
    $SEED_CACHE_EXPORT_CMD "$1" >"$3/export.md" 2>"$3/err" || return 1
  else
    [[ "$ws" != repo ]] || { fs=repo; ws=t1; }  # the repo tree is read from the operator workspace's desk
    ENV="${SEED_CACHE_ENV:-prd}" TENANT_ID="$ws" DESK_AGENT="${SEED_CACHE_AGENT:-$(spl_role_seat 1)}" DOCTREE_FS="$fs" \
      DOCTREE_IN="" DOCTREE_ARGS="export $1" do_spl_desk_doctree >"$3/export.md" 2>"$3/err" ||
      { cat "$3/export.md" >>"$3/err"; return 1; }
  fi
  python3 "$PROJ_PATH/src/bash/run/spl-doctree-md.py" prompt "$3/export.md" 2>>"$3/err"
}

# _spl_seed_cache_put <text file> <cache file>: write beside, then rename. The
# modes also cap what the dispatch dir's default ACL grants: the group reads,
# only the user that runs the cron writes.
_spl_seed_cache_put() {
  local d="${2%/*}" t
  [[ -d "${d%/*}" ]] || { do_log "FATAL seed-cache: no ${d%/*} on this box"; return 1; }
  [[ ! -L "$d" ]] || { do_log "FATAL seed-cache: $d is a symlink"; return 1; }
  [[ -d "$d" ]] || mkdir -m 0755 "$d" || { do_log "FATAL seed-cache: cannot create $d"; return 1; }
  t="$(mktemp "$d/.seed.XXXXXX")" || { do_log "FATAL seed-cache: $(id -un) cannot write in $d"; return 1; }
  if cat "$1" >"$t" && chmod 0644 "$t" && mv -fT "$t" "$2"; then return 0; fi
  rm -f "$t"
  do_log "FATAL seed-cache: cannot write $2"
  return 1
}

#!/usr/bin/env bash
#------------------------------------------------------------------------------
# @description The ARCH part of do_check_pre_push (spec 208 section 1.1,
# @description SPL-8347): the files a push changes (PRE_PUSH_BASE...HEAD) may
# @description not import across a layer boundary. The forbidden and allowed
# @description edges are csi-spl-cnf/csi-spl/arch-boundaries.yaml: Go
# @description internal/* imports, WUI src/* imports and Bash source lines of
# @description lib/ vs run/ vs features/. Each edge that is not in the
# @description shrink-only baseline csi-spl-cnf/csi-spl/arch-boundaries-baseline.txt
# @description prints 'ARCH-VIOLATION <file>:<line> <from> -> <to>' and fails;
# @description so does a push that adds a line to the baseline.
# @param PRE_PUSH_BASE (optional) - the push base, default origin/master
# @param ARCH_TREE (optional) - do_check_pre_push_arch only: the checkout, default $APP_PATH
# @param ARCH_ALL (optional) - do_check_pre_push_arch only: 1 = check every governed file, not only the changed ones
# @param ARCH_LIST (optional) - do_check_pre_push_arch only: 1 = print each violation as a baseline line and exit 0
# @param ARCH_CNF (optional) - the boundary table, default csi-spl-cnf/csi-spl/arch-boundaries.yaml of the tree
# @param ARCH_BASELINE (optional) - the baseline, default csi-spl-cnf/csi-spl/arch-boundaries-baseline.txt of the tree
# @example ./run -a do_check_pre_push_arch
# @example ARCH_ALL=1 ARCH_LIST=1 ./run -a do_check_pre_push_arch
#------------------------------------------------------------------------------

_PPA_CNF_REL=csi-spl-cnf/csi-spl/arch-boundaries.yaml
_PPA_BASELINE_REL=csi-spl-cnf/csi-spl/arch-boundaries-baseline.txt

# Reads the rules file (id, from, forbid, allow; lists comma-joined), then the
# governed files, and prints "file<TAB>line<TAB>from<TAB>to" per forbidden
# edge. q is a single quote (the program lives in single quotes).
# shellcheck disable=SC2016
_PPA_AWK='
  function norm(p,   n, a, i, k, st, out) {
    n = split(p, a, "/"); k = 0
    for (i = 1; i <= n; i++) {
      if (a[i] == "" || a[i] == ".") continue
      if (a[i] == "..") { if (k > 0) k--; continue }
      st[++k] = a[i]
    }
    out = ""; for (i = 1; i <= k; i++) out = out (i > 1 ? "/" : "") st[i]
    return out
  }
  function under(x, list,   n, a, i) {
    n = split(list, a, ",")
    for (i = 1; i <= n; i++) if (a[i] != "" && (x == a[i] || index(x, a[i] "/") == 1)) { hit = a[i]; return 1 }
    return 0
  }
  function emit(t,   i, fr) {
    for (i = 1; i <= nr; i++) {
      if (!under(f, rfrom[i])) continue
      fr = hit
      if (under(t, rforbid[i]) && !under(t, rallow[i])) print f "\t" FNR "\t" fr "\t" t
    }
  }
  function js(m) {
    if (m ~ /^(~|@)\//) return "csi-spl-wui/src/" substr(m, 3)
    if (m ~ /^(~~|@@)\//) return "csi-spl-wui/" substr(m, 4)
    if (m ~ /^\.\.?\//) return norm(dir "/" m)
    return ""
  }
  BEGIN {
    FS = "\t"
    jsre = "(from|import)[ \t(]*[\"" q "][^\"" q "]+[\"" q "]"
    shre = "(csi-spl-[a-z]+/)?(src/bash/|lib/)[^\"" q " ;)|&]*"
  }
  FILENAME == rules { nr++; rfrom[nr] = $2; rforbid[nr] = $3; rallow[nr] = $4; next }
  FNR == 1 {
    f = FILENAME; sub(/^\.\//, "", f); lang = ""; blk = 0
    if (f ~ /\.go$/ && f !~ /_test\.go$/) lang = "go"
    else if (f ~ /\.(ts|tsx|mts|js|mjs|vue)$/) lang = "js"
    else if (f ~ /\.(sh|bash)$/) lang = "sh"
    dir = f; sub(/\/[^\/]*$/, "", dir); proj = f; sub(/\/.*/, "", proj)
  }
  lang == "go" && /^import[ \t]*\(/ { blk = 1; next }
  lang == "go" && blk && /^\)/ { blk = 0; next }
  lang == "go" && (blk || /^import[ \t]+[^(]/) && match($0, /"[^"]+"/) {
    m = substr($0, RSTART + 1, RLENGTH - 2)
    if (index(m, gomod "/") == 1) emit(godir "/" substr(m, length(gomod) + 2))
    next
  }
  lang == "js" {
    s = $0
    while (match(s, jsre)) {
      m = substr(s, RSTART, RLENGTH); s = substr(s, RSTART + RLENGTH)
      sub(/^(from|import)[ \t(]*./, "", m); m = substr(m, 1, length(m) - 1)
      t = js(m); if (t != "") emit(t)
    }
  }
  lang == "sh" && /^[ \t]*(source|\.)[ \t]/ && match($0, shre) {
    t = substr($0, RSTART, RLENGTH); if (t !~ /^csi-spl-/) t = proj "/" t
    emit(t)
  }
'

# The rules as "id<TAB>from,..<TAB>forbid,..<TAB>allow,..".
_ppa_rules() {  # <cnf>
  yq -r '.rules[] | [.id, (.from | join(",")), (.forbid | join(",")), ((.allow // []) | join(","))] | @tsv' "$1"
}

# The governed files at HEAD: every file under a rule's from, or (with a
# changed list) only the changed ones among them.
_ppa_files() {  # <tree> <rules-file> [<changed-list>]
  local tree="$1" rules="$2" changed="${3-}" froms
  mapfile -t froms < <(cut -f2 "$rules" | tr ',' '\n' | sed '/^$/d' | sort -u)
  ((${#froms[@]})) || return 0
  if [[ $# -lt 3 ]]; then
    git -C "$tree" ls-files -- "${froms[@]}"
  else
    [[ -n "$changed" ]] || return 0
    git -C "$tree" ls-files -- "${froms[@]}" | grep -Fx -f <(printf '%s\n' "$changed") || true
  fi
}

# Prints "file<TAB>line<TAB>from<TAB>to" per forbidden edge of the files.
_ppa_scan() {  # <tree> <rules-file> <files...>
  local tree="$1" rules="$2"; shift 2
  (($#)) || return 0
  ( cd "$tree" && awk -v q="'" -v rules="$rules" \
      -v gomod=github.com/csitea/csi-spl/spool-hub-api -v godir=csi-spl-api/src/go/spool-hub-api \
      "$_PPA_AWK" "$rules" "$@" )
}

# Lines the push adds to the baseline: it may only shrink. A line counts when
# the merge-base's baseline lacks it; the commit that creates the file adds
# nothing (there is no older list to grow).
_ppa_baseline_grows() {  # <tree> <base>
  local mb old
  mb="$(git -C "$1" merge-base "$2" HEAD 2>/dev/null)" || return 0
  old="$(git -C "$1" show "$mb:$_PPA_BASELINE_REL" 2>/dev/null)" || return 0
  git -C "$1" show "HEAD:$_PPA_BASELINE_REL" 2>/dev/null | sed -e '/^#/d' -e '/^$/d' \
    | grep -Fvx -f <(printf '%s\n' "$old") || true
}

# The check: rc 0 clean, 1 a violation or a grown baseline, 2 a broken setup.
_ppa_check() {  # <tree> <base> <all:0|1> <list:0|1>
  local tree="$1" base="$2" all="$3" list="$4" cnf bl rules changed rows bad grown rc=0
  cnf="${ARCH_CNF:-$tree/$_PPA_CNF_REL}" bl="${ARCH_BASELINE:-$tree/$_PPA_BASELINE_REL}"
  [[ -r "$cnf" ]] || { echo "arch: PASS no boundary table in this tree ($_PPA_CNF_REL)"; return 0; }
  rules="$(mktemp)" || return 2
  if ! _ppa_rules "$cnf" >"$rules" || [[ ! -s "$rules" ]]; then
    echo "arch: FAIL cannot read the rules of $cnf (yq)"; rm -f "$rules"; return 2
  fi
  local -a files
  if [[ "$all" == 1 ]]; then
    mapfile -t files < <(_ppa_files "$tree" "$rules")
  else
    changed="$(git -C "$tree" diff --name-only --no-renames "$base"...HEAD 2>/dev/null)" \
      || { echo "arch: FAIL cannot diff against '$base'"; rm -f "$rules"; return 2; }
    mapfile -t files < <(_ppa_files "$tree" "$rules" "$changed")
  fi
  rows="$(_ppa_scan "$tree" "$rules" "${files[@]}")"; rm -f "$rules"
  if [[ "$list" == 1 ]]; then
    [[ -z "$rows" ]] || awk -F'\t' '{ print $1 " -> " $4 }' <<<"$rows" | sort -u
    return 0
  fi
  local blf=/dev/null; [[ -r "$bl" ]] && blf="$bl"
  bad="$(awk -F'\t' 'FILENAME == bl { if ($0 !~ /^#/ && NF) ok[$0] = 1; next }
    NF && !(($1 " -> " $4) in ok) { printf "ARCH-VIOLATION %s:%s %s -> %s\n", $1, $2, $3, $4 }' \
    bl="$blf" "$blf" - <<<"$rows")"
  [[ -z "$bad" ]] || { echo "$bad"; rc=1; }
  grown="$([[ "$all" == 1 ]] || _ppa_baseline_grows "$tree" "$base")"
  [[ -z "$grown" ]] || { sed 's/^/ARCH-BASELINE-GROWS /' <<<"$grown"; rc=1; }
  if ((rc)); then
    echo "arch: FAIL ${#files[@]} file(s) checked; fix the import, or move the code to the layer it belongs to ($_PPA_CNF_REL). The baseline only shrinks."
  else
    echo "arch: PASS ${#files[@]} file(s) checked against $_PPA_CNF_REL"
  fi
  return "$rc"
}

# The part. An unknown base has no changed files to read: it passes and says
# so (the gate itself already WARNs and widens to FULL for it).
_pp_part_arch() {  # <tree>
  local tree="$1" base="${PRE_PUSH_BASE:-origin/master}"
  if ! git -C "$tree" rev-parse -q --verify "$base^{commit}" >/dev/null 2>&1; then
    echo "arch: WARN unknown base '$base' -- no changed files to check"
    return 0
  fi
  _ppa_check "$tree" "$base" 0 0
}

do_check_pre_push_arch() {
  local tree="${ARCH_TREE:-$APP_PATH}" base="${PRE_PUSH_BASE:-origin/master}"
  git -C "$tree" rev-parse --git-dir >/dev/null 2>&1 \
    || { do_log "FATAL arch: $tree is not a git checkout"; return 2; }
  _ppa_check "$tree" "$base" "${ARCH_ALL:-0}" "${ARCH_LIST:-0}"
}

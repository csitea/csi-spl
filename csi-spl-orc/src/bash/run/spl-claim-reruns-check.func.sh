#!/bin/bash
#------------------------------------------------------------------------------
# @description Re-run every `command` -> result claim of a doc or spec diff,
# @description read-only, and refuse on a claim the tree no longer gives (spec
# @description 193 section 4.1 S1, gate of the claim-reruns-before-push skill).
# @description (1) Reads the added lines of the doc paths (`*.md`, csi-spl-doc/)
# @description of merge-base(CLAIM_BASE, HEAD)..the working tree and every line of
# @description an untracked doc file, or every line
# @description of CLAIM_FILES. (2) A claim is a backticked command, `->` (or
# @description `→`), then the result, cut at `;`, ` (`, `. `, `: `, ` | ` or the
# @description next claim. (3) Re-runs the command read-only on the tree the
# @description line names: a backticked 7..40-hex sha that is a commit (its
# @description `git archive`, extracted to a temp dir), else CLAIM_TREE, else
# @description the checkout as it is. File reads see that tree; a git command
# @description reads the repo and names its own refs. Every pipeline segment
# @description must be an allow-listed reader (grep, ls, wc, head, tail, cat,
# @description sort, uniq, cut, tr, find, sed, awk, jq, git log/show/ls-tree/
# @description ls-files/rev-parse/grep/diff/..., cd); anything else (a ./run
# @description action, sudo, an env prefix, `$(`, a redirect other than
# @description `2>/dev/null`) is `SKIP`, never run. The allow-list is a guard,
# @description not a sandbox. (4) Prints MATCH or DIFF per claim: a result that
# @description starts with a number N matches an output of N, an output whose
# @description first word is N, or N non-empty output lines; `none` matches an
# @description empty output; any other result matches when each of its
# @description comma-separated items is in the output. (5) Flags a number with
# @description a count word (`12 files`, `3 of 7`, `53.1 %`) on a line with no
# @description claim as `UNCHECKED` (no refusal). Exit 3 on any DIFF, 1 on a
# @description bad parameter, else 0.
# @param CLAIM_REPO (optional) - the git checkout to read; default the one this action runs from
# @param CLAIM_BASE (optional) - the diff base; default origin/master
# @param CLAIM_FILES (optional) - space-separated repo-relative paths: check every line of them instead of the diff
# @param CLAIM_TREE (optional) - a commit to re-run every claim on when its line names none
# @param CLAIM_TIMEOUT (optional) - seconds per command; default 20
# @example cd csi-spl-orc && ./run -a do_spl_claim_reruns_check
# @example cd csi-spl-orc && CLAIM_FILES=csi-spl-doc/specs/193-skills-per-agent-kind/spec.md ./run -a do_spl_claim_reruns_check
#------------------------------------------------------------------------------
do_spl_claim_reruns_check() {
  local repo tmp rc lines
  repo="${CLAIM_REPO:-$(git -C "${PROJ_PATH:-.}" rev-parse --show-toplevel 2>/dev/null)}"
  [[ -n "$repo" ]] && git -C "$repo" rev-parse --git-dir >/dev/null 2>&1 ||
    { echo "FATAL CLAIM_REPO is no git checkout: '${repo}'"; return 1; }
  repo="$(cd "$repo" && pwd)"
  [[ "${CLAIM_TIMEOUT:-20}" =~ ^[1-9][0-9]*$ ]] || { echo "FATAL CLAIM_TIMEOUT must be a positive integer"; return 1; }
  if [[ -n "${CLAIM_TREE:-}" ]]; then
    git -C "$repo" rev-parse --verify -q "${CLAIM_TREE}^{commit}" >/dev/null ||
      { echo "FATAL CLAIM_TREE is no commit in $repo: '${CLAIM_TREE}'"; return 1; }
  fi
  if [[ -n "${CLAIM_FILES:-}" ]]; then
    lines="$(_spl_crc_file_lines "$repo")"; rc=$?
  else
    lines="$(_spl_crc_diff_lines "$repo" "${CLAIM_BASE:-origin/master}")"; rc=$?
  fi
  (( rc == 0 )) || { echo "$lines"; return 1; }
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/csi-spl-crc.XXXXXX")" || return 1
  _spl_crc_scan "$repo" "$tmp" <<<"$lines"; rc=$?
  rm -rf "$tmp"
  return "$rc"
}

# _spl_crc_file_lines <repo> - `<path>\x1f<n>\x1f<text>` for every line of CLAIM_FILES
_spl_crc_file_lines() {
  local repo="$1" f
  for f in ${CLAIM_FILES}; do
    [[ -f "$repo/$f" ]] || { echo "FATAL CLAIM_FILES: no file $f in $repo"; return 1; }
    awk -v p="$f" '{ printf "%s\x1f%d\x1f%s\n", p, NR, $0 }' "$repo/$f"
  done
}

# _spl_crc_diff_lines <repo> <base> - the added lines of the doc paths, merge-base..working tree
_spl_crc_diff_lines() {
  local repo="$1" base="$2" mb
  mb="$(git -C "$repo" merge-base "$base" HEAD 2>/dev/null)" ||
    { echo "FATAL CLAIM_BASE '$base' has no merge-base with HEAD in $repo"; return 1; }
  git -C "$repo" -c core.quotepath=off diff -U0 --no-color --no-ext-diff "$mb" -- '*.md' 'csi-spl-doc/' |
    awk '
      /^\+\+\+ / { p = substr($0, 5); sub(/^b\//, "", p); next }
      /^@@ / { split($3, a, ","); n = substr(a[1], 2) + 0; next }
      /^\+/ { printf "%s\x1f%d\x1f%s\n", p, n, substr($0, 2); n++ }'
  git -C "$repo" -c core.quotepath=off ls-files -z --others --exclude-standard -- '*.md' 'csi-spl-doc/' |
    while IFS= read -r -d '' f; do
      awk -v p="$f" '{ printf "%s\x1f%d\x1f%s\n", p, NR, $0 }' "$repo/$f"
    done
}

# _spl_crc_scan <repo> <tmp> - stdin: the lines; prints one verdict per claim and the tally
_spl_crc_scan() {
  local repo="$1" tmp="$2" path n text m=0 d=0 s=0 u=0 v
  while IFS=$'\x1f' read -r path n text; do
    [[ -n "$path" ]] || continue
    if _spl_crc_has_claim "$text"; then
      while IFS= read -r v; do
        case "$v" in MATCH*) m=$((m + 1)) ;; DIFF*) d=$((d + 1)) ;; SKIP*) s=$((s + 1)) ;; esac
        echo "$v"
      done < <(_spl_crc_line "$repo" "$tmp" "$path" "$n" "$text")
    elif v="$(_spl_crc_bare_number "$text")"; then
      u=$((u + 1)); echo "UNCHECKED $path:$n: '$v' carries no \`command\` -> result"
    fi
  done
  echo "claims: $m MATCH, $d DIFF, $s SKIP; $u UNCHECKED"
  (( d == 0 )) || { echo "REFUSED: $d claim(s) the tree no longer gives; fix the text or the claim, then re-run"; return 3; }
  return 0
}

# _spl_crc_rx - the claim regex: a backticked command (1), the arrow (2), the rest of the line (3)
_spl_crc_rx() { printf '%s' '`([^`]+)`[[:space:]]*(->|→)[[:space:]]*(.*)$'; }

# _spl_crc_has_claim <text> - true when the line holds a `command` -> result claim
_spl_crc_has_claim() { local rx; rx="$(_spl_crc_rx)"; [[ "$1" =~ $rx ]]; }

# _spl_crc_bare_number <text> - prints the first count-like number of a line (backtick spans cut)
_spl_crc_bare_number() {
  local t nouns='files|lines|tests|cases|rows|runs|commits|issues|findings|agents|lanes|messages|hits|matches|times|seconds|minutes|hours|days|skills|actions|items|errors|failures|pushes|heads|branches|words|bytes'
  t="$(sed -E 's/`[^`]*`//g' <<<"$1")"
  [[ "$t" =~ (^|[^0-9A-Za-z.:/#-])([0-9]+(\.[0-9]+)?[[:space:]]?%|[0-9]+[[:space:]]of[[:space:]][0-9]+|[0-9]+[[:space:]]($nouns))([^0-9A-Za-z]|$) ]] || return 1
  echo "${BASH_REMATCH[2]}"
}

# _spl_crc_line <repo> <tmp> <path> <n> <text> - one verdict line per claim of the line
_spl_crc_line() {
  local repo="$1" tmp="$2" path="$3" n="$4" rest="$5" cmd res tree dir why rx
  rx="$(_spl_crc_rx)"
  tree="$(_spl_crc_tree "$repo" "$rest")"
  while [[ "$rest" =~ $rx ]]; do
    cmd="${BASH_REMATCH[1]}" rest="${BASH_REMATCH[3]}"
    res="$(_spl_crc_result "$rest")"
    rest="${rest:${#res}}"
    res="$(_spl_crc_trim "$res")"
    cmd="${cmd//\\|/|}"
    [[ "$cmd" =~ ^[A-Za-z./~_][^[:space:]]*[[:space:]] ]] || continue
    if ! why="$(_spl_crc_readonly "$cmd")"; then
      echo "SKIP $path:$n \`$cmd\`: $why"; continue
    fi
    dir="$(_spl_crc_dir "$repo" "$tmp" "$tree")" || { echo "SKIP $path:$n \`$cmd\`: tree $tree not extracted"; continue; }
    _spl_crc_rerun "$repo" "$dir" "$(dirname "$path")" "$cmd" "$tmp"
    _spl_crc_compare "$path:$n" "$cmd" "$res" "$tmp/out" "$tmp/err"
  done
}

# _spl_crc_result <text after the arrow> - the claimed result, up to its first stop
_spl_crc_result() {
  local t="$1" stop
  if [[ "$t" =~ ^(.*)(\`[^\`]+\`[[:space:]]*(->|→).*)$ ]]; then t="${BASH_REMATCH[1]}"; fi
  [[ "$t" =~ ^\`[^\`]*\` ]] && { printf '%s' "${BASH_REMATCH[0]}"; return 0; }
  for stop in '; ' ' (' '. ' ': ' ' |'; do t="${t%%"$stop"*}"; done
  printf '%s' "$t"
}

# _spl_crc_trim <result> - the result without padding, bold, backticks, quotes or a final stop
_spl_crc_trim() {
  local t="${1//\*\*/}"
  [[ "$t" == *')' && "$t" != *'('* ]] && t="${t%)}"
  t="${t#"${t%%[![:space:]]*}"}"; t="${t%"${t##*[![:space:]]}"}"
  t="${t%[.;,]}"
  [[ "$t" == \`*\` && ${#t} -ge 2 ]] && t="${t:1:${#t}-2}"
  [[ ( "$t" == \"*\" || "$t" == \'*\' ) && ${#t} -ge 2 ]] && t="${t:1:${#t}-2}"
  printf '%s' "$t"
}

# _spl_crc_tree <repo> <text> - the commit the line names (a backticked sha), else CLAIM_TREE, else empty
_spl_crc_tree() {
  local repo="$1" t="$2" w
  while [[ "$t" =~ \`([0-9a-f]{7,40})\` ]]; do
    w="${BASH_REMATCH[1]}"; t="${t#*\`"$w"\`}"
    git -C "$repo" rev-parse --verify -q "${w}^{commit}" 2>/dev/null && return 0
  done
  [[ -n "${CLAIM_TREE:-}" ]] && git -C "$repo" rev-parse --verify -q "${CLAIM_TREE}^{commit}"
  return 0
}

# _spl_crc_dir <repo> <tmp> <sha|""> - the dir a claim runs in: the checkout, or that commit extracted once
_spl_crc_dir() {
  local repo="$1" tmp="$2" sha="$3"
  [[ -n "$sha" ]] || { echo "$repo"; return 0; }
  if [[ ! -d "$tmp/tree-$sha" ]]; then
    mkdir -p "$tmp/tree-$sha.part" &&
      git -C "$repo" archive --format=tar "$sha" | tar -x -C "$tmp/tree-$sha.part" &&
      mv "$tmp/tree-$sha.part" "$tmp/tree-$sha" || return 1
  fi
  echo "$tmp/tree-$sha"
}

# _spl_crc_run <repo> <dir> <cmd> <tmp> - runs it in <dir>: stdout to <tmp>/out, stderr to <tmp>/err; its rc
_spl_crc_run() {
  local repo="$1" dir="$2" cmd="$3" tmp="$4" gd=()
  [[ "$dir" == "$repo" ]] || gd=("GIT_DIR=$(git -C "$repo" rev-parse --absolute-git-dir)")
  [[ -d "$dir" ]] || { echo "no dir $dir" >"$tmp/err"; : >"$tmp/out"; return 2; }
  (cd "$dir" && env "${gd[@]}" GIT_PAGER=cat PAGER=cat GIT_OPTIONAL_LOCKS=0 \
    timeout "${CLAIM_TIMEOUT:-20}" bash -o pipefail -c "$cmd" </dev/null >"$tmp/out" 2>"$tmp/err")
}

# _spl_crc_rerun <repo> <dir> <doc dir> <cmd> <tmp> - runs it at the tree's root; a run that fails with
# an error (rc != 0 and stderr) runs again in the doc's own dir, where `grep -c x spec.md` names its file
_spl_crc_rerun() {
  local repo="$1" dir="$2" sub="$3" cmd="$4" tmp="$5"
  rm -f "$tmp/failed"
  _spl_crc_run "$repo" "$dir" "$cmd" "$tmp" && return 0
  [[ -s "$tmp/err" ]] || return 0
  if [[ "$sub" != "." ]]; then
    _spl_crc_run "$repo" "$dir/$sub" "$cmd" "$tmp" && return 0
    [[ -s "$tmp/err" ]] || return 0
  fi
  : >"$tmp/failed"
  return 0
}

# _spl_crc_readonly <cmd> - true when every pipeline segment is an allow-listed reader; else prints why
_spl_crc_readonly() {
  local cmd="$1" bare seg
  case "$cmd" in *'$('* | *'<('* | *'>('*) echo 'command substitution is not run'; return 1 ;; esac
  bare="$(_spl_crc_unquoted "$cmd")"
  bare="${bare//2>\/dev\/null/}"; bare="${bare//>\/dev\/null/}"
  [[ "$bare" == *'>'* || "$bare" == *'<'* ]] && { echo 'a redirect is not run'; return 1; }
  [[ "$bare" =~ (^|[^&])\&([^&]|$) || "$bare" == *';'* ]] && { echo 'only |, && and || join commands'; return 1; }
  while IFS= read -r seg; do
    _spl_crc_reader "$seg" "$cmd" || return 1
  done < <(sed -E 's/\|\||&&|\|/\n/g' <<<"$bare")
  return 0
}

# _spl_crc_unquoted <cmd> - the command with its quoted spans blanked
_spl_crc_unquoted() {
  sed -E "s/'[^']*'/''/g; s/\"([^\"\\\\]|\\\\.)*\"/\"\"/g" <<<"$1"
}

# _spl_crc_reader <segment, quotes blanked> <whole command> - true when the segment starts with an
# allow-listed reader; a find, sed or awk is checked on the whole command, its quoted script included
_spl_crc_reader() {
  local seg="$1" cmd="$2" w
  read -r -a w <<<"$seg"
  (( ${#w[@]} > 0 )) || { echo 'an empty pipeline segment'; return 1; }
  case "${w[0]}" in
    head | tail | grep | egrep | fgrep | ls | wc | cat | sort | uniq | cut | tr | comm | nl | tac | \
      paste | basename | dirname | realpath | readlink | stat | du | jq | cd) return 0 ;;
    find) [[ "$cmd" =~ [[:space:]]-(delete|exec|execdir|ok|okdir|fprint|fprint0|fprintf|fls)([[:space:]]|$) ]] &&
      { echo 'find may not write or run'; return 1; }; return 0 ;;
    sed) _spl_crc_sed "$cmd"; return $? ;;
    awk) [[ "$cmd" =~ system|getline|\>[[:space:]]*\"|\|[[:space:]]*\" ]] && { echo 'awk may not write or run'; return 1; }; return 0 ;;
    git) _spl_crc_git "${w[@]:1}"; return $? ;;
  esac
  echo "'${w[0]}' is not an allow-listed reader"
  return 1
}

# _spl_crc_sed <command> - true for a sed with no in-place edit and no w / W / e command
_spl_crc_sed() {
  [[ "$1" =~ [[:space:]](-i|--in-place|-[a-zA-Z]*i) || "$1" =~ [[:space:]\'/\;\}0-9][wWe]([[:space:]]|\'|$) ]] &&
    { echo 'sed may not write or run'; return 1; }
  return 0
}

# _spl_crc_git <args> - true for a read-only git subcommand (after -C <dir> / --no-pager)
_spl_crc_git() {
  while (( $# > 0 )); do
    case "$1" in
      -C) shift 2 ;;
      --no-pager) shift ;;
      log | show | ls-tree | ls-files | rev-parse | grep | diff | cat-file | merge-base | rev-list | blame | \
        shortlog | describe | for-each-ref | count-objects | name-rev)
        [[ " $* " == *' --output'* ]] && { echo 'git --output writes'; return 1; }
        return 0 ;;
      *) echo "'git $1' is not an allow-listed reader"; return 1 ;;
    esac
  done
  echo 'git with no subcommand'; return 1
}

# _spl_crc_compare <where> <cmd> <claimed> <out file> <err file> - prints MATCH or DIFF; a run that
# failed with an error is a DIFF whatever it printed
_spl_crc_compare() {
  local where="$1" cmd="$2" want="$3" got n item ok=1 first lines
  got="$(sed -E 's/\r$//; s/[[:space:]]+$//' "$4")"
  lines="$(grep -c . <<<"$got")"
  first="$(head -1 <<<"$got")"
  if [[ -s "$5" && -e "${5%/*}/failed" ]]; then
    rm -f "${5%/*}/failed"
    echo "DIFF $where \`$cmd\` -> $want (the command failed: $(head -1 "$5" | cut -c1-160))"; return 0
  fi
  if [[ "$want" =~ ^([0-9]+)([[:space:]]|$) ]]; then
    n="${BASH_REMATCH[1]}"
    [[ "$got" == "$n" || "${first%%[[:space:]]*}" == "$n" || "$lines" == "$n" ]] || ok=0
  elif [[ "${want,,}" =~ ^(none|nothing|empty|\(none\)|\(empty\)|no[[:space:]]output)$ ]]; then
    [[ -z "$got" ]] || ok=0
  else
    while IFS= read -r item; do
      item="$(_spl_crc_trim "$item")"
      [[ -z "$item" || "$item" == '...' || "$item" == '…' ]] && continue
      [[ "$got" == *"$item"* ]] || { ok=0; break; }
    done < <(tr ',' '\n' <<<"$want")
  fi
  if (( ok )); then
    echo "MATCH $where \`$cmd\` -> $want"
  else
    echo "DIFF $where \`$cmd\` -> $want (got $lines line(s): $(head -3 <<<"$got" | paste -sd'|' | cut -c1-160))"
  fi
}

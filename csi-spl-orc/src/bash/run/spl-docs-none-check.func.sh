#!/bin/bash
#------------------------------------------------------------------------------
# @description Prove a `Docs: none (<why>)` line true (spec 193 C3, skill
# @description docs-none-proof): for each commit of the range that changes
# @description behaviour (li_is_code: code under api, orc, iac or wui) and
# @description carries `Docs: none (...)`, take the identifiers its diff
# @description changes (functions and actions defined or removed, `@param` and
# @description `${VAR:-...}` env vars, the changed code files' basenames), grep
# @description csi-spl-doc/ and the root *.md at the range's tip for each one,
# @description and print every hit as `HIT <id> <file>:<line>: <text>`. A hit
# @description is addressed when its doc file changed in the range (UPDATED)
# @description or the commit message names the id on its `Docs: none (...)`
# @description or a `Docs-ok: <id> (<why>)` line (ADDRESSED). Read-only.
# @description Exit 0 = no unaddressed hit; 1 = an unaddressed hit (FAIL line);
# @description 2 = the range or repo does not resolve. Not in the pre-push
# @description hook (spec 193 5.3): the skill runs it before a push.
# @description Not extracted (spec 193 4.3 lists them): event kinds, and any
# @description other string literal; grep those by hand.
# @param DOCS_NONE_RANGE (optional) - git range, default <origin trunk>..HEAD; a single rev checks that one commit
# @param DOCS_NONE_REPO (optional) - repo to read, default the repo holding this checkout
# @example ./run -a do_spl_docs_none_check
# @example DOCS_NONE_RANGE=HEAD ./run -a do_spl_docs_none_check
#------------------------------------------------------------------------------
do_spl_docs_none_check() {
  declare -F li_is_code >/dev/null ||
    . "$PROJ_PATH/src/bash/features/spawn-agents/lib/lane-issue.inc.sh" || return 2
  local repo="${DOCS_NONE_REPO:-}" range="${DOCS_NONE_RANGE:-}" tip shas s n=0 bad=0
  [ -n "$repo" ] || repo="$(git -C "$PROJ_PATH" rev-parse --show-toplevel)" || return 2
  if [ -z "$range" ]; then
    range="$(li_trunk "$repo")" || { echo "FATAL no origin trunk in $repo: set DOCS_NONE_RANGE" >&2; return 2; }
    range="$range..HEAD"
  fi
  [[ "$range" == *..* ]] || range="$range^!"
  tip="${range##*..}"; [[ "$range" == *'^!' ]] && tip="${range%^!}"
  tip="$(li_git "$repo" rev-parse --verify -q "${tip:-HEAD}^{commit}")" &&
    shas="$(li_git "$repo" rev-list --reverse "$range")" ||
    { echo "FATAL range $range does not resolve in $repo" >&2; return 2; }
  for s in $shas; do
    spl_dnc_commit "$repo" "$range" "$tip" "$s"
    case $? in 0) ;; 1) bad=$((bad + 1)) ;; 3) continue ;; *) return 2 ;; esac
    n=$((n + 1))
  done
  if [ "$bad" -gt 0 ]; then
    echo "FAIL $bad of $n Docs: none commit(s) leave a doc hit unaddressed: update that doc, or name the id on a 'Docs-ok: <id> (<why>)' line of the commit message"
    return 1
  fi
  echo "OK $n Docs: none commit(s) checked, every doc hit addressed"
}

# spl_dnc_docs_lines REPO SHA -> the commit message's `Docs: none (...)` and
# `Docs-ok: ...` lines, each joined with its wrapped continuation (up to a
# blank line or the next `Key:` line), as li_docs_verdict reads the trailer.
spl_dnc_docs_lines() {
  li_git "$1" log -1 --format=%B "$2" |
    awk 'f && (/^[[:space:]]*$/ || /^[A-Za-z0-9-]+:/) { print j; f = 0 }
         f { sub(/^[[:space:]]+/, ""); j = j " " $0; next }
         tolower($0) ~ /^docs(-ok)?:/ { j = $0; f = 1 }
         END { if (f) print j }'
}

# spl_dnc_code_paths REPO SHA -> the commit's changed paths that change
# behaviour (a rename lists both sides: --no-renames).
spl_dnc_code_paths() {
  local p
  while IFS= read -r p; do
    li_is_code "$p" && printf '%s\n' "$p"
  done < <(li_git "$1" diff-tree --no-commit-id --name-only -r --no-renames --root "$2")
}

# spl_dnc_idents REPO SHA PATH... -> the identifiers the diff of PATHs
# changes, one per line, unique, 4 characters or more: the paths' basenames,
# an action header's `# @param <VAR>` line, and on a +/- line that is not a
# comment: bash `name()`, Go `func Name`, JS `function name`, a `${VAR:-...}`
# (also := :? :+) whose VAR holds an underscore. Event kinds and other
# string literals are not extracted (header).
spl_dnc_idents() {
  local repo="$1" sha="$2" p lines code; shift 2
  lines="$(li_git "$repo" diff-tree -p --no-commit-id --no-renames --root -r "$sha" -- "$@" |
    grep -E '^[+-]' | grep -vE '^(\+\+\+|---)( |$)' | sed -E 's/^[+-]//')"
  code="$(grep -vE '^[[:space:]]*(#|//|\*)' <<<"$lines")"
  {
    for p in "$@"; do basename "$p"; done
    sed -nE 's/^[[:space:]]*#[[:space:]]*@param[[:space:]]+([A-Z][A-Z0-9_]+).*/\1/p' <<<"$lines"
    sed -nE 's/^[[:space:]]*(function[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)[[:space:]]*\(\).*/\2/p' <<<"$code"
    sed -nE 's/^func[[:space:]]+(\([^)]*\)[[:space:]]*)?([A-Za-z_][A-Za-z0-9_]*).*/\2/p' <<<"$code"
    grep -oE '\bfunction[[:space:]]+[A-Za-z_][A-Za-z0-9_]*' <<<"$code" | sed -E 's/^function[[:space:]]+//'
    grep -oE '\$\{[A-Z][A-Z0-9]*_[A-Z0-9_]*:?[-=?+]' <<<"$code" | sed -E 's/^\$\{//; s/:?[-=?+]$//'
  } | grep -E '^.{4,}$' | sort -u
}

# spl_dnc_commit REPO RANGE TIP SHA: check one commit. 0 = checked, every hit
# addressed; 1 = an unaddressed hit; 3 = skipped (no trailer / no code).
spl_dnc_commit() {
  local repo="$1" range="$2" tip="$3" s="$4" docs changed id f rest rc=0 paths
  docs="$(spl_dnc_docs_lines "$repo" "$s")"
  if ! grep -iqE '^Docs:[[:space:]]*none[[:space:]]*\([^)]*[^[:space:])][^)]*\)' <<<"$docs"; then
    echo "SKIP ${s:0:12} no 'Docs: none (<why>)' line"; return 3
  fi
  mapfile -t paths < <(spl_dnc_code_paths "$repo" "$s")
  [ "${#paths[@]}" -gt 0 ] || { echo "SKIP ${s:0:12} no behaviour change"; return 3; }
  echo "CHECK ${s:0:12} $(li_git "$repo" log -1 --format=%s "$s" | cut -c1-100)"
  changed="$(li_git "$repo" log --format= --name-only "$range" -- csi-spl-doc ':(glob)*.md' | sort -u)"
  while IFS= read -r id; do
    while IFS= read -r f; do
      rest="${f#*:}"; f="${f%%:*}"
      if [ -n "$changed" ] && grep -qxF "$f" <<<"$changed"; then
        echo "UPDATED $id $f:${rest%%:*}"
      elif grep -qwF -- "$id" <<<"$docs"; then
        echo "ADDRESSED $id $f:${rest%%:*}"
      else
        echo "HIT $id $f:${rest%%:*}: $(cut -c1-160 <<<"${rest#*:}")"; rc=1
      fi
    done < <(li_git "$repo" grep -n -I -w -F -e "$id" "$tip" -- csi-spl-doc ':(glob)*.md' | sed "s/^$tip://")
  done < <(spl_dnc_idents "$repo" "$s" "${paths[@]}")
  return "$rc"
}

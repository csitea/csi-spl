#!/bin/bash
#------------------------------------------------------------------------------
# @description Claim numbered ids before a review push (spec 193 S2/X1, skill
# @description numbered-id-claim). The ids: a spec folder number (`NNN-slug/`,
# @description also a specs README row), and, in a csi-spl-doc/specs/**/*.md
# @description file, a section number (`### 3.17`) and a table row id: a case
# @description id (`| C71 |`) or a plan row id (`| B4 |`). Migration numbers
# @description are out: do_rdb_migration_next claims them. check (default):
# @description the ids HEAD adds over its merge base with the trunk; the trunk
# @description side is read from `git merge-tree --write-tree <trunk> HEAD`
# @description (the trunk tip when that merge conflicts), the other side from
# @description every origin review/* and wip/* branch and every live worktree
# @description head (tip younger than NUMBERED_ID_MAX_AGE_DAYS, not this
# @description lane's own). Prints `MINE <id>` per id and `COLLISION <id>:
# @description <ref> adds "<line>"` when another ref adds the same id with
# @description another line; an id the trunk already holds (also after a
# @description clean rebase) that HEAD gives more distinct lines than the
# @description merge base had is a COLLISION with the trunk; the same count
# @description (an edit in place, also of one of several rows) is not. next:
# @description prints `TAKEN <id> <ref>` over the trunk, HEAD and those refs
# @description (spec folders and specs README rows), then `NEXT <id>`.
# @description Read-only: the merge-tree objects go to a mktemp object dir.
# @description Offline: reads the local refs as of the last fetch, never
# @description fetches. Shallow: no merge base of the trunk and HEAD = rc 2
# @description (deepen the fetch); another ref without a merge base is read
# @description over the trunk tip, with a NOTE.
# @description Exit 0 = no collision; 1 = a collision; 2 = bad input or repo.
# @description Not in the pre-push hook (spec 193 5.3): the skill runs it.
# @param NUMBERED_ID_CMD (optional) - check (default) or next
# @param NUMBERED_ID_KIND (optional) - for next: spec (default), section or row
# @param NUMBERED_ID_FILE (optional) - for next section or row: the spec .md path, repo-relative
# @param NUMBERED_ID_PARENT (optional) - for next section: the parent number, 3 gives 3.N; empty gives a top-level N
# @param NUMBERED_ID_PREFIX (optional) - for next row: the id letters, default C (a case id)
# @param NUMBERED_ID_MAX_AGE_DAYS (optional) - skip a branch or worktree tip older than this, default 14; 0 = no limit
# @param NUMBERED_ID_REPO (optional) - repo to read, default the repo holding this checkout
# @example ./run -a do_spl_numbered_id_check
# @example NUMBERED_ID_CMD=next NUMBERED_ID_KIND=spec ./run -a do_spl_numbered_id_check
#------------------------------------------------------------------------------
do_spl_numbered_id_check() {
  local repo="${NUMBERED_ID_REPO:-}" trunk head mb mine dups tf rf n=0 bad=0 sha name theirs
  local -a paths
  case "${NUMBERED_ID_MAX_AGE_DAYS:-14}" in *[!0-9]*) echo "FATAL NUMBERED_ID_MAX_AGE_DAYS=$NUMBERED_ID_MAX_AGE_DAYS is not a whole number" >&2; return 2 ;; esac
  [ -n "$repo" ] || repo="$(git -C "$PROJ_PATH" rev-parse --show-toplevel)" || return 2
  SPL_NIC_REPO="$repo"
  trunk="$(spl_nic_trunk)" || { echo "FATAL no origin trunk in $repo" >&2; return 2; }
  head="$(spl_nic_git rev-parse --verify -q 'HEAD^{commit}')" || { echo "FATAL no HEAD in $repo" >&2; return 2; }
  case "${NUMBERED_ID_CMD:-check}" in
    next) spl_nic_next "$trunk" "$head"; return ;;
    check) ;;
    *) echo "FATAL NUMBERED_ID_CMD=${NUMBERED_ID_CMD:-} is not check or next" >&2; return 2 ;;
  esac
  mb="$(spl_nic_git merge-base "$trunk" "$head")" ||
    { echo "FATAL no merge base of $trunk and HEAD (a shallow clone? git fetch --deepen or --unshallow)" >&2; return 2; }
  [ "$(spl_nic_git rev-parse --is-shallow-repository)" != true ] ||
    echo "NOTE shallow repo: a ref with no merge base is read over the $trunk tip" >&2
  mapfile -t paths < <(spl_nic_paths "$mb" "$head")
  mine="$(spl_nic_added new "$mb" "$head" "${paths[@]}")"
  dups="$(spl_nic_added dup "$mb" "$head" "${paths[@]}")"
  if [ -z "$mine" ]; then echo "OK HEAD adds no numbered id over $trunk"; return 0; fi
  awk -F'\t' '{ print "MINE " $1 " \"" $2 "\"" }' <<<"$mine"
  spl_nic_report "$trunk" "$dups" || bad=$((bad + 1))
  tf="$(mktemp)" || return 2
  rf="$(mktemp)" || { rm -f "$tf"; return 2; }
  printf '%s\n' "$mine" >"$tf"; spl_nic_refs "$head" >"$rf"
  theirs="$(spl_nic_trunk_side "$tf" "$trunk" "$mb" "$head" "${paths[@]}")" || { rm -f "$tf" "$rf"; return 2; }
  spl_nic_report "$trunk" "$theirs" || bad=$((bad + 1))
  while read -r sha name; do
    theirs="$(spl_nic_ref_side "$tf" "$trunk" "$head" "$sha" "$name" "${paths[@]}")" || continue
    n=$((n + 1))
    spl_nic_report "$name" "$theirs" || bad=$((bad + 1))
  done < <({ spl_nic_touching "$trunk" "$head" "$rf" -- "${paths[@]}" csi-spl-doc/specs/README.md
             grep -q '^spec ' "$tf" && spl_nic_touching "$trunk" "$head" "$rf" --diff-filter=A -- csi-spl-doc/specs
           } | sort -u)
  rm -f "$tf" "$rf"
  if [ "$bad" -gt 0 ]; then
    echo "FAIL $bad ref(s) add an id HEAD adds: take the next free one (NUMBERED_ID_CMD=next) and renumber"
    return 1
  fi
  echo "OK $(wc -l <<<"$mine") new id(s); trunk and $n other ref(s) with a related change add none of them"
}

spl_nic_git() { git -c safe.directory='*' -C "$SPL_NIC_REPO" "$@"; }

# spl_nic_trunk -> origin/<trunk> as of the last fetch.
spl_nic_trunk() {
  spl_nic_git symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null ||
    { spl_nic_git rev-parse -q --verify origin/master >/dev/null && echo origin/master; }
}

# spl_nic_paths BASE TIP -> the spec .md files the range adds or changes.
spl_nic_paths() {
  spl_nic_git diff --name-only --diff-filter=d "$1" "$2" -- 'csi-spl-doc/specs/*.md'
}

# spl_nic_ids TREEISH PATH... -> `<id>\t<line>`, sorted and unique. The ids:
# `spec NNN` (a specs/NNN-slug/ folder or a specs README row; the line is the
# slug), and in PATHs `sec <path> <n.n>`, `case <path> C<n>`, `row <path> <X><n>`.
spl_nic_ids() {
  local t="$1"; shift
  { spl_nic_git ls-tree --name-only "$t" csi-spl-doc/specs/ |
      sed -nE 's#^csi-spl-doc/specs/([0-9][0-9][0-9])-([^/]+)$#spec \1\t\2#p'
    [ "$#" -eq 0 ] || spl_nic_git grep -nIE \
      '^(#+[[:space:]]+[0-9]+(\.[0-9]+)*\.?([[:space:]]|$)|[|][[:space:]]*[*]*([A-Z][A-Z]?[A-Z]?[0-9]+[a-z]?|`[0-9][0-9][0-9]-[^`]+`)[*]*[[:space:]]*[|])' \
      "$t" -- "$@" 2>/dev/null | spl_nic_parse "$t"
  } | LC_ALL=C sort -u
}

# spl_nic_parse TREEISH: stdin `TREEISH:path:line:text` (git grep -n).
spl_nic_parse() {
  awk -v pre="$1:" '
    index($0, pre) == 1 {
      s = substr($0, length(pre) + 1); i = index(s, ":"); path = substr(s, 1, i - 1)
      s = substr(s, i + 1); text = substr(s, index(s, ":") + 1)
      if (text ~ /^#/) {
        h = text; sub(/^#+[[:space:]]+/, "", h); split(h, w, /[[:space:]]/); sub(/\.$/, "", w[1])
        print "sec " path " " w[1] "\t" text; next
      }
      c = text; sub(/^[|][[:space:]]*/, "", c); sub(/[[:space:]]*[|].*$/, "", c); gsub(/[*]/, "", c)
      if (c ~ /^`/) {
        if (path != "csi-spl-doc/specs/README.md") next
        gsub(/`/, "", c); sub(/\/$/, "", c); print "spec " substr(c, 1, 3) "\t" substr(c, 5); next
      }
      print (c ~ /^C[0-9]/ ? "case " : "row ") path " " c "\t" text
    }'
}

# spl_nic_added MODE BASE TIP PATH... -> new: the `<id>\t<line>` TIP adds for
# an id with more distinct lines in TIP than in BASE (a new id, or a duplicate
# of a BASE id, also when its BASE line is reworded); an id with as many or
# fewer lines is an edit in place. dup: the BASE lines of those duplicate ids.
spl_nic_added() {
  local m="$1" b="$2" t="$3"; shift 3
  awk -F'\t' -v m="$m" '
    NR == FNR { had[$0] = 1; bc[$1]++; bl[$1] = bl[$1] SUBSEP $0; next }
    { tc[$1]++; id[++n] = $1; ln[n] = $0 }
    END { for (i = 1; i <= n; i++) {
            if (tc[id[i]] <= bc[id[i]]) continue
            if (m == "new" && !(ln[i] in had)) print ln[i]
            if (m == "dup" && (id[i] in bl) && !done[id[i]]++) { k = split(substr(bl[id[i]], 2), o, SUBSEP); for (j = 1; j <= k; j++) print o[j] } } }' \
    <(spl_nic_ids "$b" "$@" csi-spl-doc/specs/README.md) <(spl_nic_ids "$t" "$@" csi-spl-doc/specs/README.md)
}

# spl_nic_theirs MINEFILE BASE TIP PATH... -> the `<id>\t<line>` TIP adds over
# BASE for an id of MINEFILE, with a line MINEFILE does not hold for it.
spl_nic_theirs() {
  local mf="$1" b="$2" t="$3"; shift 3
  awk -F'\t' 'FILENAME == ARGV[1] { mine[$1] = 1; same[$0] = 1; next }
              FILENAME == ARGV[2] { had[$1] = 1; next }
              ($1 in mine) && !($1 in had) && !($0 in same)' \
    "$mf" <(spl_nic_ids "$b" "$@" csi-spl-doc/specs/README.md) <(spl_nic_ids "$t" "$@" csi-spl-doc/specs/README.md)
}

# spl_nic_trunk_side MINEFILE TRUNK BASE HEAD PATH... -> the trunk's lines for
# HEAD's new ids, read from the merged tree (the trunk tip when it conflicts).
# The merge objects go to a mktemp object dir; the repo's store is only read.
spl_nic_trunk_side() {
  local mf="$1" trunk="$2" b="$3" h="$4" out tree od alt rc; shift 4
  alt="$(spl_nic_git rev-parse --path-format=absolute --git-common-dir)/objects" || return 2
  od="$(mktemp -d)" || return 2
  ( export GIT_OBJECT_DIRECTORY="$od" GIT_ALTERNATE_OBJECT_DIRECTORIES="$alt"
    out="$(spl_nic_git merge-tree --write-tree "$trunk" "$h" 2>&1)"
    case $? in
      0) tree="${out%%$'\n'*}" ;;
      1) echo "NOTE merge-tree $trunk HEAD conflicts: the trunk ids are read from the $trunk tip" >&2; tree="$trunk" ;;
      *) echo "FATAL merge-tree $trunk HEAD: $out" >&2; exit 2 ;;
    esac
    spl_nic_theirs "$mf" "$b" "$tree" "$@" ); rc=$?
  rm -rf "$od"
  return "$rc"
}

# spl_nic_ref_side MINEFILE TRUNK HEAD SHA NAME PATH... -> SHA's lines for
# HEAD's new ids over its own merge base with the trunk; rc 1 = SHA skipped: it
# shares a lane commit with HEAD (an older head of this lane). No merge base
# (a shallow clone or fetch): read over the trunk tip, with a NOTE.
spl_nic_ref_side() {
  local mf="$1" trunk="$2" h="$3" r="$4" name="$5" mbr s; shift 5
  if s="$(spl_nic_git merge-base "$h" "$r")"; then
    spl_nic_git merge-base --is-ancestor "$s" "$trunk" || return 1
  fi
  mbr="$(spl_nic_git merge-base "$trunk" "$r")" || {
    echo "NOTE $name: no merge base with $trunk (a shallow clone or fetch?): its ids are read over the $trunk tip" >&2
    mbr="$trunk"; }
  spl_nic_theirs "$mf" "$mbr" "$r" "$@"
}

# spl_nic_touching TRUNK HEAD REFSFILE LOGARG... -- PATHSPEC -> `<sha> <name>`
# of each ref of REFSFILE (spl_nic_refs) with a commit, on neither the trunk
# nor HEAD, that git log LOGARG... selects: one log pass over all refs.
spl_nic_touching() {
  local trunk="$1" h="$2" rf="$3"; shift 3
  { cut -d' ' -f1 "$rf"; echo "^$trunk"; echo "^$h"; } |
    spl_nic_git log --stdin --no-merges --source --format='S %S' "$@" |
    awk 'FILENAME != "-" { if (!($1 in nm)) nm[$1] = $2; next }
         /^S / && !seen[$2]++ && ($2 in nm) { print $2, nm[$2] }' "$rf" -
}

# spl_nic_report REF THEIRS -> COLLISION lines; rc 1 when THEIRS is not empty.
spl_nic_report() {
  [ -n "$2" ] || return 0
  awk -F'\t' -v ref="$1" '{ print "COLLISION " $1 ": " ref " adds \"" $2 "\"" }' <<<"$2"
  return 1
}

# spl_nic_refs HEAD -> `<sha> <name>` of every origin review/* and wip/*
# branch and every worktree head but this lane's own, tip younger than
# NUMBERED_ID_MAX_AGE_DAYS.
spl_nic_refs() {
  local h="$1" days="${NUMBERED_ID_MAX_AGE_DAYS:-14}" min=0 self top sha ct name wt
  [ "$days" = 0 ] || min=$(($(date +%s) - days * 86400))
  self="$(spl_nic_git symbolic-ref -q --short HEAD)"; self="${self#[a-z]-[0-9][0-9][0-9]-}"
  top="$(spl_nic_git rev-parse --show-toplevel)"; wt="$(mktemp)" || return 2
  { spl_nic_git for-each-ref --format='%(objectname) %(committerdate:unix) %(refname:short)' \
      refs/remotes/origin/review refs/remotes/origin/wip
    spl_nic_git worktree list --porcelain | awk -v top="$top" '
      /^worktree / { w = substr($0, 10) } /^HEAD / && w != top { print $2, "worktree:" w }' >"$wt"
    cut -d' ' -f1 "$wt" | spl_nic_git log --stdin --no-walk=unsorted --format='%H %ct' 2>/dev/null |
      awk 'FILENAME == "-" { ct[$1] = $2; next } ($1 in ct) { print $1, ct[$1], $2 }' - "$wt"
  } | while read -r sha ct name; do
    [ "$sha" != "$h" ] && [ "${ct:-0}" -ge "$min" ] || continue
    [ -n "$self" ] && case "$name" in origin/review/"$self" | origin/wip/"$self") continue ;; esac
    echo "$sha $name"
  done
  rm -f "$wt"
}

# spl_nic_next TRUNK HEAD -> TAKEN lines and the NEXT free id of
# NUMBERED_ID_KIND over the trunk, HEAD and every ref of spl_nic_refs: a spec
# number from each folder a ref's own commits add and from the specs README of
# each ref whose own commits change it, a section or row id from
# NUMBERED_ID_FILE of each ref whose own commits change it.
spl_nic_next() {
  local kind="${NUMBERED_ID_KIND:-spec}" f="${NUMBERED_ID_FILE:-}" par="${NUMBERED_ID_PARENT:-}" pat sha name rf
  case "$kind" in
    spec) pat='^spec ' ;;
    section) pat="^sec ${f//./\\.} ${par:+${par//./\\.}\\.}[0-9]+\$" ;;
    row) pat="^(case|row) ${f//./\\.} ${NUMBERED_ID_PREFIX:-C}[0-9]+[a-z]?\$" ;;
    *) echo "FATAL NUMBERED_ID_KIND=$kind is not spec, section or row" >&2; return 2 ;;
  esac
  if [ "$kind" != spec ] && [ -z "$f" ]; then echo "FATAL NUMBERED_ID_KIND=$kind needs NUMBERED_ID_FILE" >&2; return 2; fi
  rf="$(mktemp)" || return 2
  spl_nic_refs "$2" >"$rf"
  { for sha in "$1" "$2"; do
      spl_nic_ids "$sha" ${f:+"$f"} csi-spl-doc/specs/README.md | cut -f1 | grep -E "$pat" | sed "s#\$# ${sha/#$2/HEAD}#"
    done
    if [ "$kind" = spec ]; then
      { cut -d' ' -f1 "$rf"; echo "^$1"; echo "^$2"; } |
        spl_nic_git log --stdin --no-merges --source --format='S %S' --diff-filter=A --name-only -- csi-spl-doc/specs |
        awk 'FILENAME != "-" { nm[$1] = $2; next } /^S / { r = nm[$2]; next }
             match($0, /^csi-spl-doc\/specs\/[0-9][0-9][0-9]-/) { print "spec", substr($0, 19, 3), r }' "$rf" -
      spl_nic_touching "$1" "$2" "$rf" -- csi-spl-doc/specs/README.md | while read -r sha name; do
        spl_nic_ids "$sha" csi-spl-doc/specs/README.md | cut -f1 | grep -E "$pat" | sed "s#\$# $name#"
      done
    else
      spl_nic_touching "$1" "$2" "$rf" -- "$f" | while read -r sha name; do
        spl_nic_ids "$sha" "$f" | cut -f1 | grep -E "$pat" | sed "s#\$# $name#"
      done
    fi
  } | awk '!seen[$(NF - 1)]++ { print "TAKEN " $(NF - 1) " " $NF; k = split($(NF - 1), p, /[.]/)
                 n = p[k]; gsub(/[^0-9]/, "", n); if (n + 0 > max) max = n + 0 }
               END { print "MAXNUM " max + 0 }' | spl_nic_next_print "$kind"
  rm -f "$rf"
}

# spl_nic_next_print KIND: stdin TAKEN lines + `MAXNUM n` -> them + NEXT <id>.
spl_nic_next_print() {
  local line max=0
  while IFS= read -r line; do
    case "$line" in MAXNUM*) max="${line#MAXNUM }" ;; *) echo "$line" ;; esac
  done
  case "$1" in
    spec) printf 'NEXT %03d\n' $((10#$max + 1)) ;;
    section) echo "NEXT ${NUMBERED_ID_PARENT:+$NUMBERED_ID_PARENT.}$((max + 1))" ;;
    row) echo "NEXT ${NUMBERED_ID_PREFIX:-C}$((max + 1))" ;;
  esac
}

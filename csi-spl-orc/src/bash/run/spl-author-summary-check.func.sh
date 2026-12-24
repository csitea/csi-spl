#!/bin/bash
#------------------------------------------------------------------------------
# @description The fixed 5-line author summary (spec 208 part 9, SPL-9262;
# @description owner HUM-10: "Fixed 5-line author summary incl. blast radius,
# @description checked before the R7 seat"). A text holds it when it has an
# @description `Author-Summary:` line and, after it, these five lines, each
# @description with a non-empty value:
# @description   1. What changed: <files / symbols>
# @description   2. Why: <issue + root cause or goal>
# @description   3. Blast radius: <modules, tenants, or docs-only>
# @description   4. Proof: <test or command + its verdict>
# @description   5. Risk tier: low|medium|high
# @description A line still holding a <...> placeholder of the template is
# @description not filled in. The tier must be one of the three. With a tree
# @description and a head (AUTHOR_SUMMARY_TREE, AUTHOR_SUMMARY_HEAD) and the
# @description part 10 classifier in this checkout (spl-risk-tier.func.sh,
# @description spl_risk_tier) the tier must also equal the classifier's for
# @description merge-base(base, head)..head; a classifier that cannot read
# @description the change FAILs (never read as low). No classifier here: the
# @description tier is not cross-checked, and the OK line says so.
# @description One line out: `OK author-summary 5/5, ...` (rc 0) or
# @description `FAIL author-summary: <each missing or bad line>` (rc 1).
# @description Callers: do_spl_review_ready (before READY goes out) and the
# @description enqueue of an R7 seat (spl_spawn_q_enqueue_author_summary).
# @param AUTHOR_SUMMARY_FILE (required) - the file that holds the block (a READY body, a reviewer brief, a summary file)
# @param AUTHOR_SUMMARY_TREE (optional) - a git tree to classify the change in; with AUTHOR_SUMMARY_HEAD
# @param AUTHOR_SUMMARY_HEAD (optional) - the change's head sha
# @param AUTHOR_SUMMARY_BASE (optional) - the base, default origin/master
# @param AUTHOR_SUMMARY_CLASSIFIER (optional) - the file that defines spl_risk_tier, default $PROJ_PATH/src/bash/run/spl-risk-tier.func.sh
# @example AUTHOR_SUMMARY_FILE=/tmp/ready.md ./run -a do_spl_author_summary_check
# @example AUTHOR_SUMMARY_FILE=b.md AUTHOR_SUMMARY_TREE=$PWD/.. AUTHOR_SUMMARY_HEAD=HEAD ./run -a do_spl_author_summary_check
#------------------------------------------------------------------------------

# The five labels, in order (one home: the check, the template, the tests).
_spl_author_summary_labels() {
  printf '%s\n' "1. What changed:" "2. Why:" "3. Blast radius:" "4. Proof:" "5. Risk tier:"
}

do_spl_author_summary_check() {
  local f="${AUTHOR_SUMMARY_FILE:-}"
  [[ -r "$f" ]] || { echo "FAIL author-summary: AUTHOR_SUMMARY_FILE is no readable file: '$f'"; return 1; }
  spl_author_summary_check "$(cat "$f")" "${AUTHOR_SUMMARY_TREE:-}" "${AUTHOR_SUMMARY_HEAD:-}" "${AUTHOR_SUMMARY_BASE:-origin/master}"
}

# spl_author_summary_has_block <text>: rc 0 when the text opens a block.
spl_author_summary_has_block() {
  grep -qE '^[[:space:]>*_-]*Author-Summary:' <<<"$1"
}

# spl_author_summary_block <text>: the block itself, the Author-Summary: line
# and the five labelled lines after it (for a READY or a reviewer brief).
spl_author_summary_block() {
  awk '
    /^[[:space:]>*_-]*Author-Summary:/ { on = 1; print; next }
    on && /^[[:space:]>*_-]*[1-5]\. / { print; if (++n == 5) exit; next }
    on && NF { exit }
  ' <<<"$1"
}

# spl_author_summary_value <text> <n>: the value of line <n> of the block
# (the first such line after the Author-Summary: line), trimmed; empty if none.
spl_author_summary_value() {
  local label
  label="$(_spl_author_summary_labels | sed -n "${2}p")"
  awk -v l="$label" '
    /^[[:space:]>*_-]*Author-Summary:/ { on = 1; next }
    on { s = $0; sub(/^[[:space:]>*_-]+/, "", s)
         if (index(s, l) == 1) { v = substr(s, length(l) + 1); gsub(/^[[:space:]]+|[[:space:]]+$/, "", v); print v; exit } }
  ' <<<"$1"
}

# spl_author_summary_missing <text>: one line per missing, empty or
# placeholder (<...>) label; rc 1 when any.
spl_author_summary_missing() {
  local n label v out=""
  if ! spl_author_summary_has_block "$1"; then
    echo "no Author-Summary: block"; _spl_author_summary_labels; return 1
  fi
  for n in 1 2 3 4 5; do
    label="$(_spl_author_summary_labels | sed -n "${n}p")"
    v="$(spl_author_summary_value "$1" "$n")"
    if [[ -z "$v" ]]; then out+="$label (missing or empty)"$'\n'
    elif [[ "$v" =~ ^\<[^\>]*\>$ ]]; then out+="$label (still the template's $v)"$'\n'
    fi
  done
  [[ -z "$out" ]] && return 0
  printf '%s' "$out"; return 1
}

# spl_author_summary_tier_of <tree> <head> <base>: the part 10 classifier's
# tier on stdout. rc 2: no classifier in this checkout; rc 1: it could not
# read the change.
spl_author_summary_tier_of() {
  local fn="${AUTHOR_SUMMARY_CLASSIFIER:-${PROJ_PATH:-}/src/bash/run/spl-risk-tier.func.sh}" mb t
  if ! declare -F spl_risk_tier >/dev/null; then
    [[ -r "$fn" ]] || return 2
    # shellcheck disable=SC1090 # part 10's file, when this checkout has it
    source "$fn" || return 1
    declare -F spl_risk_tier >/dev/null || return 2
  fi
  mb="$(git -C "$1" merge-base "$3" "$2" 2>/dev/null)" || return 1
  t="$(git -C "$1" diff --name-only --no-renames "$mb" "$2" | spl_risk_tier 2>/dev/null)" || return 1
  [[ "$t" =~ ^(low|medium|high)$ ]] || return 1
  printf '%s' "$t"
}

# spl_author_summary_check <text> [tree head base]: the one verdict line.
spl_author_summary_check() {
  local text="$1" tree="${2:-}" head="${3:-}" base="${4:-origin/master}" miss tier want rc=0 note
  miss="$(spl_author_summary_missing "$text")"
  tier="$(spl_author_summary_value "$text" 5)"
  if [[ -n "$tier" && ! "$tier" =~ ^\<.*\>$ && ! "$tier" =~ ^(low|medium|high)([[:space:]]|$) ]]; then
    miss+="${miss:+$'\n'}5. Risk tier: '$tier' is not low, medium or high"
  fi
  tier="${tier%%[[:space:]]*}"
  note="tier $tier not cross-checked (no head given)"
  if [[ -z "$miss" && -n "$tree" && -n "$head" ]]; then
    want="$(spl_author_summary_tier_of "$tree" "$head" "$base")" || rc=$?
    case "$rc" in
      0) note="tier $tier = the part 10 classifier"
         [[ "$want" == "$tier" ]] || miss="5. Risk tier: '$tier', but the part 10 classifier reads '$want' for this change" ;;
      2) note="tier $tier not cross-checked (no part 10 classifier on this tree)" ;;
      *) miss="5. Risk tier: the part 10 classifier could not read the change ${head:0:12} (never read as low)" ;;
    esac
  fi
  if [[ -n "$miss" ]]; then
    echo "FAIL author-summary: $(paste -sd';' <<<"$miss" | sed 's/;/; /g')"
    return 1
  fi
  echo "OK author-summary 5/5, $note"
}

# spl_author_summary_template <what changed> [proof]: the block with what the
# tool fills in itself; the author writes lines 2, 3 and 5.
spl_author_summary_template() {
  printf 'Author-Summary:\n1. What changed: %s\n2. Why: <issue key + root cause or goal>\n3. Blast radius: <modules, tenants, or docs-only>\n4. Proof: %s\n5. Risk tier: <low|medium|high>\n' \
    "$1" "${2:-<filled in by do_spl_review_ready: the self-check it ran and its verdict>}"
}

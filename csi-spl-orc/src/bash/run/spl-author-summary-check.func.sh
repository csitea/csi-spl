#!/bin/bash
#------------------------------------------------------------------------------
# @description The fixed 5-line author summary (spec 208 part 9, SPL-9262;
# @description owner HUM-10: "Fixed 5-line author summary incl. blast radius,
# @description checked before the R7 seat"). A text holds it when it has an
# @description `Author-Summary:` line and, directly under it, these five lines in
# @description this order, no blank or other line between them, each with a
# @description non-empty value:
# @description   1. What changed: <files / symbols>
# @description   2. Why: <issue + root cause or goal>
# @description   3. Blast radius: <modules, tenants, or docs-only>
# @description   4. Proof: <test or command + its verdict>
# @description   5. Risk tier: low|medium|high
# @description A value with a <...> placeholder anywhere in it is not filled in.
# @description The tier is exactly one of the three words. A text holds one
# @description block: a second one FAILs, a `>`-quoted one is never read. With a tree
# @description and a head (AUTHOR_SUMMARY_TREE, AUTHOR_SUMMARY_HEAD) and the
# @description part 10 classifier in this checkout (its function
# @description spl_risk_tier, SPL-9257) the tier must also equal the classifier's for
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
# @param AUTHOR_SUMMARY_CLASSIFIER (optional) - the file that defines spl_risk_tier, default part 10's run file (SPL-9257)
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

# _spl_author_summary_parse <text>: the one reader of the block. It opens at the
# first line that is only `Author-Summary:` and ends at the first line that is
# not numbered `1.` to `5.` (a blank one too), so nothing further down in the
# text completes it. A `>`-quoted block is another message's: never read.
# Out, one record a line: `head`, `line<TAB><text>`, `value<TAB><n><TAB><value>`,
# `bad<TAB><why>` (a line out of order or twice, a second block).
_spl_author_summary_parse() {
  awk -v labels="$(_spl_author_summary_labels)" '
    BEGIN { split(labels, l, "\n") }
    { s = $0; sub(/^[[:space:]*_-]+/, "", s) }
    s ~ /^Author-Summary:[[:space:]*_]*$/ {
      if (seen++) { if (seen == 2) print "bad\ta second Author-Summary: block (keep one)"; on = 0; next }
      on = 1; print "head"; print "line\t" $0; next
    }
    on && s !~ /^[1-5]\. / { on = 0 }
    on {
      n = substr(s, 1, 1) + 0; print "line\t" $0
      if (n <= last) print "bad\tline " n ". is out of order or there twice (the order is 1. to 5.)"
      else last = n
      if (index(s, l[n]) != 1) next
      v = substr(s, length(l[n]) + 1); gsub(/^[[:space:]]+|[[:space:]]+$/, "", v)
      print "value\t" n "\t" v
    }
  ' <<<"$1"
}

# spl_author_summary_has_block <text>: rc 0 when the text opens a block.
spl_author_summary_has_block() {
  [[ "$(_spl_author_summary_parse "$1")" == head* ]]
}

# spl_author_summary_block <text>: the block itself, the Author-Summary: line
# and its numbered lines (for a READY or a reviewer brief).
spl_author_summary_block() {
  _spl_author_summary_parse "$1" | sed -n 's/^line\t//p'
}

# spl_author_summary_value <text> <n>: the value of line <n> of the block,
# trimmed; empty if none.
spl_author_summary_value() {
  _spl_author_summary_parse "$1" | awk -v n="$2" -F'\t' '$1 == "value" && $2 == n && !d { sub(/^value\t[1-5]\t/, ""); print; d = 1 }'
}

# spl_author_summary_shape <text>: one line per fault of the block's shape (a
# second block, a line out of order or twice); rc 1 when any.
spl_author_summary_shape() {
  local bad
  bad="$(_spl_author_summary_parse "$1" | sed -n 's/^bad\t//p')"
  [[ -z "$bad" ]] || { printf '%s\n' "$bad"; return 1; }
}

# spl_author_summary_missing <text>: one line per missing, empty or
# placeholder label (a <...> anywhere in the value) and per fault of the
# block's shape; rc 1 when any.
spl_author_summary_missing() {
  local n label v out="" token='<[^<>]*>'
  if ! spl_author_summary_has_block "$1"; then
    echo "no Author-Summary: block"; _spl_author_summary_labels; return 1
  fi
  for n in 1 2 3 4 5; do
    label="$(_spl_author_summary_labels | sed -n "${n}p")"
    v="$(spl_author_summary_value "$1" "$n")"
    if [[ -z "$v" ]]; then out+="$label (missing or empty)"$'\n'
    elif [[ "$v" =~ $token ]]; then out+="$label (still the template's ${BASH_REMATCH[0]})"$'\n'
    fi
  done
  out+="$(spl_author_summary_shape "$1")"
  [[ -z "$out" ]] && return 0
  printf '%s\n' "${out%$'\n'}"; return 1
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
  if [[ -n "$tier" && ! "$tier" =~ \<[^\<\>]*\> && ! "$tier" =~ ^(low|medium|high)$ ]]; then
    miss+="${miss:+$'\n'}5. Risk tier: '$tier' is not low, medium or high (that one word, nothing after it)"
  fi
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

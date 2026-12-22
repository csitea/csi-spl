#!/bin/bash
#------------------------------------------------------------------------------
# @description The cleanup queue of the non-blocking N<n> notes of an R7 PASS
# @description (spec 208 Part 5, SPL-8345; owner HUM-10, e2b17b80 msg
# @description 878600e1 A: "Cleanup queue for N notes; they never hold a
# @description land"). An N<n> never holds a GO or a land: do_spl_review_go
# @description holds only on an open W<n> (rc 13) and hands each open N<n> of
# @description a PASS line's read: part to spl_n_notes_enqueue, which adds it
# @description here. A cleanup lane drains the queue later, on its own.
# @description The queue is $SPOOL_ROOT/dispatch/n-notes-queue.tsv, every
# @description change under flock on n-notes-queue.lock; one row a note:
# @description   id state ts task reviewer sha ref taker text
# @description (id = <sha:0:12>-<ref>, state open|taken|done). N_NOTES_CMD:
# @description   add   one note; a note already queued (same id) is kept as
# @description         it is (rc 0, nothing added): a re-checked message
# @description         adds nothing twice
# @description   list  the rows in N_NOTES_STATE (default open; all = every row)
# @description   take  the oldest open row (or N_NOTES_ID) to taken by
# @description         N_NOTES_BY; prints it; rc 1 when none is open
# @description   done  N_NOTES_ID to done; rc 1 when no such row
# @param N_NOTES_CMD (optional) - add|list|take|done, default list
# @param N_NOTES_TASK (optional) - add: the review's task id
# @param N_NOTES_REVIEWER (optional) - add: the reviewer, <id>@<box>
# @param N_NOTES_SHA (optional) - add: the reviewed 40-hex sha
# @param N_NOTES_REF (optional) - add: the note's ref, N<n>
# @param N_NOTES_TEXT (optional) - add: the note's clause from read:
# @param N_NOTES_STATE (optional) - list: open|taken|done|all, default open
# @param N_NOTES_BY (optional) - take: the cleanup lane's id; needed with take
# @param N_NOTES_ID (optional) - take: that row, not the oldest; needed with done
# @param SPOOL_ROOT (optional) - the spool root, default /var/spool-hub
# @example N_NOTES_CMD=list ./run -a do_spl_n_notes_queue
# @example N_NOTES_CMD=take N_NOTES_BY=c-123 ./run -a do_spl_n_notes_queue
#------------------------------------------------------------------------------
do_spl_n_notes_queue() {
  local cmd="${N_NOTES_CMD:-list}" q
  q="$(_spl_n_notes_file)" || return 1
  case "$cmd" in
    add) _spl_n_notes_locked _spl_n_notes_add "$q" "${N_NOTES_TASK:-}" "${N_NOTES_REVIEWER:-}" "${N_NOTES_SHA:-}" "${N_NOTES_REF:-}" "${N_NOTES_TEXT:-}" ;;
    list) _spl_n_notes_list "$q" "${N_NOTES_STATE:-open}" ;;
    take)
      [[ -n "${N_NOTES_BY:-}" ]] || { do_log "FATAL take needs N_NOTES_BY=<the cleanup lane's id>"; return 1; }
      _spl_n_notes_locked _spl_n_notes_set "$q" take "${N_NOTES_ID:-}" "$N_NOTES_BY" ;;
    "done")
      [[ -n "${N_NOTES_ID:-}" ]] || { do_log "FATAL done needs N_NOTES_ID=<sha12>-N<n>"; return 1; }
      _spl_n_notes_locked _spl_n_notes_set "$q" "done" "$N_NOTES_ID" - ;;
    *) do_log "FATAL N_NOTES_CMD must be add, list, take or done, got: '$cmd'"; return 1 ;;
  esac
}

# _spl_n_notes_file: the queue's path on stdout, its dir made; rc 1 when it
# cannot be made.
_spl_n_notes_file() {
  local d="${SPOOL_ROOT:-/var/spool-hub}/dispatch"
  mkdir -p "$d" || { do_log "FATAL cannot make $d"; return 1; }
  echo "$d/n-notes-queue.tsv"
}

# _spl_n_notes_locked <func> <queue> <args...>: <func> under the queue's
# flock (10 s), its rc.
_spl_n_notes_locked() {
  local fn="$1" q="$2" rc lfd
  shift 2
  exec {lfd}>"${q%.tsv}.lock" || return 1
  flock -w 10 "$lfd" || { do_log "FATAL the n-notes queue lock ${q%.tsv}.lock is held"; exec {lfd}>&-; return 1; }
  "$fn" "$q" "$@"; rc=$?
  exec {lfd}>&-
  return "$rc"
}

# _spl_n_notes_add <queue> <task> <reviewer> <sha> <ref> <text>: one open row,
# unless its id is queued already. Tabs and newlines in a field are spaces.
_spl_n_notes_add() {
  local q="$1" task="$2" rev="$3" sha="$4" ref="$5" text="$6" id
  [[ "$sha" =~ ^[0-9a-f]{40}$ && "$ref" =~ ^N[0-9]+$ && -n "$task" && -n "$rev" ]] ||
    { do_log "FATAL add needs N_NOTES_TASK, N_NOTES_REVIEWER, a 40-hex N_NOTES_SHA and N_NOTES_REF=N<n>"; return 1; }
  id="${sha:0:12}-$ref"
  [[ -f "$q" ]] && cut -f1 "$q" | /usr/bin/grep -qxF -- "$id" && return 0
  text="$(tr '\t\n\r' '   ' <<<"$text")"
  printf '%s\topen\t%s\t%s\t%s\t%s\t%s\t-\t%s\n' "$id" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$task" "$rev" "$sha" "$ref" "${text% }" >>"$q"
}

# _spl_n_notes_list <queue> <state>: the rows in <state> (all: every row).
_spl_n_notes_list() {
  [[ "$2" =~ ^(open|taken|done|all)$ ]] || { do_log "FATAL N_NOTES_STATE must be open, taken, done or all, got: '$2'"; return 1; }
  [[ -f "$1" ]] || return 0
  awk -F'\t' -v s="$2" 's == "all" || $2 == s' "$1"
}

# _spl_n_notes_set <queue> take|done <id or empty> <taker>: take moves the
# row <id> (empty: the oldest open one) from open to taken by <taker> and
# prints it; done moves <id> to done. rc 1 when no row moved.
_spl_n_notes_set() {
  local q="$1" op="$2" id="$3" by="$4" tmp
  [[ -f "$q" ]] || { do_log "INFO the n-notes queue is empty" >&2; return 1; }
  tmp="$(mktemp "$q.XXXXXX")" || return 1
  awk -F'\t' -v OFS='\t' -v op="$op" -v id="$id" -v by="$by" -v row="$tmp.row" '
    !hit && (id == "" ? $2 == "open" : $1 == id) && (op == "done" || $2 == "open") {
      hit = 1; $2 = (op == "take" ? "taken" : "done"); if (op == "take") $8 = by; print > row
    }
    { print } END { exit !hit }' "$q" >"$tmp" || {
    rm -f "$tmp" "$tmp.row"; do_log "INFO no ${id:-open} row to $op in the n-notes queue" >&2; return 1; }
  mv "$tmp" "$q" && cat "$tmp.row" && rm -f "$tmp.row"
}

# spl_n_notes_enqueue <line> <task> <reviewer> <sha> <dry>: each open N<n> of
# the R7 line's read: part into the queue (spec 208 Part 5). An N<n> is read
# where _spl_review_go_open_w reads a W<n> (a ref list at a clause start);
# `N1-N3` is N1 N2 N3; a note its clause marks closed, folded, fixed or
# resolved is not queued. The note's text is its clause. Never a hold: rc 0
# always; a dry run prints PLAN N-NOTE lines and writes nothing.
spl_n_notes_enqueue() {
  local ref text
  [[ "$1" == *" | read: "* ]] || return 0
  while IFS=$'\t' read -r ref text; do
    [[ -n "$ref" ]] || continue
    if [[ "$5" == 1 ]]; then echo "PLAN N-NOTE $ref ${4:0:12} $3: $text"; continue; fi
    N_NOTES_CMD=add N_NOTES_TASK="$2" N_NOTES_REVIEWER="$3" N_NOTES_SHA="$4" N_NOTES_REF="$ref" N_NOTES_TEXT="$text" \
      do_spl_n_notes_queue >&2 || do_log "WARN the n-notes queue did not take $ref of ${4:0:12} (the GO is not held)" >&2
  done < <(_spl_n_notes_extract "$1")
  return 0
}

# _spl_n_notes_extract <line>: one `N<n>\t<clause>` line per open note.
_spl_n_notes_extract() {
  python3 - "$1" <<'EOF_PY'
import re, sys
r = sys.argv[1].split(" | read: ", 1)[1].split(" | log: ", 1)[0]
r = re.sub(r"[\s​⁠﻿]+", " ", r.replace("’", "'").replace("‘", "'"))
REF = r"[a-z]{1,2} ?[0-9]+\b"
GROUP = REF + r"(?:(?: ?(?:-|\.\.|/|&|\+|,) ?| and | )" + REF + r")*"
FILL = r"(?:of [a-z0-9-]+|[^ ]+:[0-9]+|is|are|was|were|now|all|both|been|has|have|verified|repros?)"
CLOSE = re.compile(r"\b(" + GROUP + r") (?:" + FILL + r" )*(?:closed|folded|fixed|resolved)\b", re.I)
NEG = re.compile(r"\b(?:not|no|never|cannot|nor|without)\b|n't\b", re.I)
LEAD = re.compile(r"(?:^|[,;:.] )[ *`>-]*(" + GROUP + r")", re.I)
def refs(g):
    out = []
    for a, b in re.findall(r"\bn ?([0-9]+)(?: ?(?:-|\.\.) ?n ?([0-9]+))?", g, re.I):
        out += [str(k) for k in range(int(a), int(b) + 1)] if b and 0 <= int(b) - int(a) < 50 else [a] + ([b] if b else [])
    return out
seen = []
for c in re.split(r";|\.(?: |$)|,(?! ?" + REF + ")", r, flags=re.I):
    shut = set()
    for m in CLOSE.finditer(c):
        if not NEG.search(c[:m.end()]):
            shut.update(refs(m.group(1)))
    for m in LEAD.finditer(c.strip()):
        for n in refs(m.group(1)):
            if n not in shut and n not in seen:
                seen.append(n)
                print("N" + n + "\t" + c.strip()[:300])
EOF_PY
}

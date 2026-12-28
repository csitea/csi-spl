#!/bin/bash
#------------------------------------------------------------------------------
# @description Weekly delivery-throughput report (spec 206 row R00): every
# @description measure of spec 206 section 2 over a SINCE..UNTIL window, read
# @description only (nothing written, no hub, no prd). One source per measure:
# @description   F1 the gate log (pre-push.log PART lines): gate runs per lane
# @description      (distinct HEAD, tier and hour; lane= else tree=), the runs
# @description      per ref= (review, master, other, unset) and the slot wait
# @description   F2 review-go's automation.log: GO records and holds by rc
# @description   the lane stages, joined per issue key: ask -> placed (the asks
# @description      book), placed -> PASS -> GO (spool messages: a `review: ...
# @description      PASS <sha>` line, a body starting `GO`), GO -> landed (the
# @description      first fix|feat|perf|refactor commit citing the key on master,
# @description      or its `Closes:`), landed -> ACCEPTED (a body starting
# @description      `ACCEPTED`). A stage counts only when both ends exist, the
# @description      end is at or after the start, and the end is in the window
# @description   F5 red hours of wf 10 on master (first red -> next green)
# @description   F6 keys with 2+ review seats (distinct reviewers per key)
# @description   F7 state-changing instructions (first word GO, SLOT, ACCEPTED,
# @description      HOLD, SEND-BACK, DECLINE, STOP) with an issue line on the
# @description      same key within 15 min
# @description   W  the top 5 categories of the W findings of the R7 verdicts, with a
# @description      ready-to-queue task text for each that nothing enforces
# @description      (do_spl_report_w_categories, spec 208 section 2.3)
# @description A message naming more than two keys is left out; one with no key
# @description takes it from its task id (dispatch-spl7780 -> SPL-7780). A
# @description missing source prints `n/a (no source: <VAR>)`, never a zero.
# @description Doc: csi-spl-doc/doc/md/delivery-throughput-report.md
# @param SINCE (optional) - window start, YYYY-MM-DD[THH:MM[:SS]Z]; default UNTIL - 7 days
# @param UNTIL (optional) - window end, exclusive, same forms; default now
# @param DT_LOOKBACK_DAYS (optional) - days before SINCE read for a stage's start, default 14
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @param DT_GATE_LOG (optional) - gate log, default $XDG_CACHE_HOME/csi-spl/pre-push.log
# @param DT_REVIEW_LOG (optional) - review-go log, default $SPOOL_ROOT/dispatch/automation.log
# @param DT_MSGS (optional) - spool messages: a dir of *.json or a JSON-lines file; default $SPOOL_ROOT/*/outbox
# @param DT_ASKS (optional) - the asks book dir, default $SPOOL_ROOT/asks
# @param DT_GIT_LOG (optional) - TSV <committer epoch> <subject> <Closes keys>; default git log origin/master
# @param DT_CI_RUNS (optional) - gh run list JSON of wf 10 on master; default gh run list
# @param DT_ISSUE_LINES (optional) - TSV <ISO ts> <key> <line>, the issue lines (no default)
# @example ./run -a do_report_delivery_throughput
# @example SINCE=2026-12-05 UNTIL=2026-12-12 ./run -a do_report_delivery_throughput
#------------------------------------------------------------------------------
declare -F spl_orch_load_ts >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/spl-orch-load-report.func.sh"
do_report_delivery_throughput() {
  local root="${SPOOL_ROOT:-/var/spool-hub}" since until s_ep u_ep lo_ep tmp rc=0
  do_require_bin jq || return 1
  until="$(spl_orch_load_ts "${UNTIL:-now}")" || return 1
  if [[ -n "${SINCE:-}" ]]; then since="$(spl_orch_load_ts "$SINCE")" || return 1
  else since="$(date -u -d "$until - 7 days" +%Y-%m-%dT%H:%M:%SZ)"; fi
  s_ep="$(date -u -d "$since" +%s)"; u_ep="$(date -u -d "$until" +%s)"
  (( s_ep < u_ep )) || { do_log "FATAL SINCE ($since) must be before UNTIL ($until)"; return 1; }
  [[ "${DT_LOOKBACK_DAYS:-14}" =~ ^[0-9]{1,3}$ ]] || { do_log "FATAL DT_LOOKBACK_DAYS is not a day count: '${DT_LOOKBACK_DAYS}'"; return 1; }
  lo_ep=$(( s_ep - ${DT_LOOKBACK_DAYS:-14} * 86400 ))
  tmp="$(mktemp -d)" || return 1
  echo "DELIVERY_THROUGHPUT window=$since..$until lookback_days=${DT_LOOKBACK_DAYS:-14}"
  _dt_gate "${DT_GATE_LOG:-${XDG_CACHE_HOME:-$HOME/.cache}/csi-spl/pre-push.log}" "$since" "$until" || rc=1
  _dt_review_go "${DT_REVIEW_LOG:-$root/dispatch/automation.log}" "$since" "$until" || rc=1
  _dt_events "$root" "$lo_ep" "$u_ep" "$tmp" || rc=1
  _dt_stages "$tmp" "$s_ep" "$u_ep" || rc=1
  _dt_red "$tmp" "$s_ep" "$u_ep" || rc=1
  _dt_w_categories "$root" "$since" "$until" || rc=1
  rm -rf "$tmp"
  return "$rc"
}

# _dt_w_categories <root> <since> <until> - the top 5 W categories of the R7
# verdicts, with a task text for each that nothing enforces (spec 208 2.3).
_dt_w_categories() {
  [[ -d "$1" ]] || { _dt_na "W_CATEGORIES" SPOOL_ROOT; return 0; }
  declare -F do_spl_report_w_categories >/dev/null ||
    source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/spl-report-w-categories.func.sh"
  SPOOL_ROOT="$1" SINCE="$2" UNTIL="$3" do_spl_report_w_categories
}

# _dt_na <label> <var> - the line for a measure whose source is missing.
_dt_na() { echo "$1 n/a (no source: $2)"; }

# _dt_stats - "n=<n> median=<m> p90=<p> mean=<a>" of the numbers on stdin
# (one per line; nearest-rank p90). POSIX awk: CI's is mawk, no asort.
_dt_stats() {
  sort -g | awk '{ v[++n] = $1; s += $1 }
    END { if (!n) { print "n=0"; exit }
      m = n % 2 ? v[(n + 1) / 2] : (v[n / 2] + v[n / 2 + 1]) / 2
      k = int(0.9 * n); if (k < 0.9 * n) k++
      printf "n=%d median=%.2f p90=%.2f mean=%.2f\n", n, m, v[k], s / n }'
}

# _dt_gate <log> <since> <until> - F1: gate runs per lane, runs per ref, the
# slot wait. A run is a distinct (lane, HEAD, tier, hour) of the PART lines.
_dt_gate() {
  [[ -r "$1" ]] || { _dt_na "F1 gate" DT_GATE_LOG; return 0; }
  local runs
  runs="$(awk -v s="$2" -v u="$3" '$3 == "PART" && $1 >= s && $1 < u {
      lane = ""; tree = ""; head = ""; tier = "fast"; ref = "unset"
      for (i = 4; i <= NF; i++) {
        if ($i ~ /^lane=/) lane = substr($i, 6); else if ($i ~ /^tree=/) tree = substr($i, 6)
        else if ($i ~ /^HEAD=/) head = substr($i, 6); else if ($i ~ /^tier=/) tier = substr($i, 6)
        else if ($i ~ /^ref=/) ref = substr($i, 5)
        else if ($i ~ /^slot-wait=[0-9]+s$/) { w = $i; gsub(/[^0-9]/, "", w); wait += w }
      }
      if (lane == "") lane = tree
      print "R", lane, head, tier, substr($1, 1, 13), ref }
    END { printf "W %d\n", wait }' "$1")"
  local per wait refs
  wait="$(awk '$1 == "W" { print $2 }' <<<"$runs")"
  per="$(awk '$1 == "R"' <<<"$runs" | sort -u | awk '{ c[$2]++ } END { for (l in c) print c[l] }')"
  refs="$(awk '$1 == "R"' <<<"$runs" | sort -u | awk '{ r[$6]++ }
    END { printf "review=%d master=%d other=%d unset=%d", r["review"], r["master"], r["other"], r["unset"] }')"
  echo "F1 gate runs_per_lane $(_dt_stats <<<"$per") runs=$(awk '{ s += $1 } END { print s + 0 }' <<<"$per")"
  echo "F1 gate ref $refs"
  awk -v w="${wait:-0}" 'BEGIN { printf "F1 gate slot_wait_h=%.2f\n", w / 3600 }'
}

# _dt_review_go <log> <since> <until> - F2: GO records (PASS lines) and the
# holds (action=refused) by rc, in rc order.
_dt_review_go() {
  [[ -r "$1" ]] || { _dt_na "F2 review_go" DT_REVIEW_LOG; return 0; }
  awk -v s="$2" -v u="$3" '
    $1 == "PASS" && $2 >= s && $2 < u { go++ }
    $2 == "review-go" && $4 == "action=refused" && $1 >= s && $1 < u && $5 ~ /^rc=[0-9]+$/ {
      r = substr($5, 4) + 0; h[r]++; holds++; if (r > max) max = r }
    END { line = sprintf("F2 review_go go=%d holds=%d", go, holds)
      for (r = 0; r <= max; r++) if (h[r]) line = line sprintf(" rc%d=%d", r, h[r])
      print line }' "$1"
}

# _dt_events <root> <lo epoch> <until epoch> <tmp> - writes <tmp>/events,
# "<epoch> <key> <event> <actor>", from the messages, the asks book, git and
# the issue lines. A missing source is named in <tmp>/missing.
_dt_events() {
  local root="$1" lo="$2" u="$3" t="$4" msgs="${DT_MSGS:-}" asks="${DT_ASKS:-$1/asks}"
  : >"$t/events"; : >"$t/missing"
  if [[ -n "$msgs" && -f "$msgs" ]]; then _dt_msg_events "$lo" "$u" <"$msgs" >>"$t/events"
  elif [[ -n "$msgs" && -d "$msgs" ]]; then _dt_json_dir "$msgs" '*.json' "$lo" | _dt_msg_events "$lo" "$u" >>"$t/events"
  elif [[ -z "$msgs" && -d "$root" ]]; then _dt_json_dir "$root" '*/outbox/*.json' "$lo" | _dt_msg_events "$lo" "$u" >>"$t/events"
  else echo DT_MSGS >>"$t/missing"; fi
  if [[ -d "$asks" ]]; then _dt_json_dir "$asks" '*.json' "$lo" | _dt_ask_events "$lo" "$u" >>"$t/events"
  else echo DT_ASKS >>"$t/missing"; fi
  _dt_git_tsv "$lo" "$u" >"$t/git.tsv" && _dt_git_events "$lo" "$u" <"$t/git.tsv" >>"$t/events" \
    || echo DT_GIT_LOG >>"$t/missing"
  if [[ -r "${DT_ISSUE_LINES:-}" ]]; then
    TZ=UTC jq -R -r 'split("\t") | select(length >= 2 and (.[1] | test("^SPL-[0-9]+$")))
      | "\(.[0] | sub("\\.[0-9]+"; "") | fromdateiso8601? // empty) \(.[1]) iline -" # TZ=UTC jq
        ' \
      <"$DT_ISSUE_LINES" >>"$t/events"
  else echo DT_ISSUE_LINES >>"$t/missing"; fi
}

# _dt_json_dir <dir> <path glob> <lo epoch> - cat every JSON file under the
# dir matching the glob and modified since lo (a file is written when sent).
_dt_json_dir() {
  find "$1/" -mindepth 1 -path "$1/$2" -type f -newermt "@$3" -print0 2>/dev/null | xargs -0 -r cat
}

# _dt_jq_keys - prints jq defs: keys_of($t), the issue keys a body names (none
# when more than two; else the key of the task id $t); ep, ISO -> epoch. A
# function, not a top-level variable, so the run.sh index keeps this file lazy.
_dt_jq_keys() {
  printf '%s' 'def keys_of($t): ([(.body // "") | scan("SPL-[0-9]+")] | unique) as $k
  | if ($k | length) > 2 then [] elif ($k | length) > 0 then $k
    else [($t // "") | ascii_downcase | scan("spl-?([0-9]+)") | "SPL-\(.[0])"] | unique | .[0:1] end;
  def ep: sub("\\.[0-9]+"; "") | fromdateiso8601? // empty;' # TZ=UTC jq
}

# _dt_msg_events <lo> <until> - stdin spool messages -> pass / go / accepted /
# seat / instr events, each msg_id once.
_dt_msg_events() {
  TZ=UTC jq -n -r --argjson lo "$1" --argjson u "$2" "$(_dt_jq_keys)"'
    [inputs | objects | (.ts // "" | ep) as $e | select($e != null and $e >= $lo and $e < $u) | . + {e: $e}]
    | unique_by(.msg_id // tostring) | .[]
    | . as $m | ((.body // "") | ltrimstr(" ") | split(" ")[0] | gsub("[:,.]$"; "")) as $w
    | [(.body // "") | scan("review: ([A-Za-z0-9._-]+)(?:@[A-Za-z0-9._-]+)? [A-Za-z]+ (PASS|FAIL) [0-9a-f]{7,40}")] as $r
    | keys_of($m.task_id)[] as $k
    | (if $w == "GO" then "\($m.e) \($k) go -" else empty end),
      (if $w == "ACCEPTED" then "\($m.e) \($k) accepted -" else empty end),
      (if ($w | IN("GO", "SLOT", "ACCEPTED", "HOLD", "SEND-BACK", "DECLINE", "STOP")) then "\($m.e) \($k) instr -" else empty end),
      ($r[] | "\($m.e) \($k) seat \(.[0])", (if .[1] == "PASS" then "\($m.e) \($k) pass -" else empty end))'
}

# _dt_ask_events <lo> <until> - stdin asks book rows -> ask (created_at) and
# placed (updated_at of an ask done with reason "placed: ...") events.
_dt_ask_events() {
  TZ=UTC jq -n -r --argjson lo "$1" --argjson u "$2" "$(_dt_jq_keys)"'
    [inputs | objects | select(.ask_id != null)] | unique_by(.ask_id) | .[]
    | . + {body: (.summary // "")} | . as $a | keys_of($a.topic)[] as $k
    | ((.created_at // "" | ep) as $e | select($e != null and $e >= $lo and $e < $u) | "\($e) \($k) ask -"),
      (if (.state == "done" and ((.reason // "") | startswith("placed: "))) then
        ((.updated_at // "" | ep) as $e | select($e != null and $e >= $lo and $e < $u) | "\($e) \($k) placed -")
      else empty end)'
}

# _dt_git_tsv <lo> <until> - DT_GIT_LOG, else origin/master's log as
# "<committer epoch>\t<subject>\t<Closes values>". Fails when neither reads.
_dt_git_tsv() {
  if [[ -n "${DT_GIT_LOG:-}" ]]; then [[ -r "$DT_GIT_LOG" ]] && cat "$DT_GIT_LOG"; return; fi
  local repo="${PROJ_PATH:-.}/.."
  git -C "$repo" rev-parse -q --verify origin/master >/dev/null 2>&1 || return 1
  git -C "$repo" log origin/master --since="@$1" --until="@$2" \
    --format='%ct%x09%s%x09%(trailers:key=Closes,valueonly,separator=%x20)'
}

# _dt_git_events <lo> <until> - stdin git TSV -> one landed event per commit
# and key: a fix|feat|perf|refactor subject with the key in its scope, or the
# key in its Closes: trailer (the two forms that close an issue).
_dt_git_events() {
  awk -F'\t' -v lo="$1" -v u="$2" '$1 >= lo && $1 < u {
      keys = ""
      if (match($2, /^(fix|feat|perf|refactor)\([^)]*\)!?:/)) keys = substr($2, 1, RLENGTH)
      keys = keys " " $3
      while (match(keys, /SPL-[0-9]+/)) { print $1, substr(keys, RSTART, RLENGTH), "landed", "-"; keys = substr(keys, RSTART + RLENGTH) }
    }'
}

# _dt_stages <tmp> <since epoch> <until epoch> - the stage, seat and issue
# line lines from <tmp>/events; a missing source makes its lines n/a.
_dt_stages() {
  local t="$1" m st a b label
  m="$(tr '\n' ' ' <"$t/missing")"
  for st in ask:placed:F4 placed:pass:ALL pass:go:F2 go:landed:F3 landed:accepted:ALL placed:landed:ALL; do
    IFS=: read -r a b label <<<"$st"
    if _dt_stage_missing "$a" "$b" "$m"; then _dt_na "$label stage ${a}_$b" "$(_dt_stage_src "$a" "$b" "$m")"; continue; fi
    _dt_stage "$t/events" "$a" "$b" "$2" "$3" "$label"
  done
  if [[ " $m " == *" DT_MSGS "* ]]; then _dt_na "F6 seats" DT_MSGS; else _dt_seats "$t/events" "$2" "$3"; fi
  if [[ " $m " == *" DT_MSGS "* || " $m " == *" DT_ISSUE_LINES "* ]]; then
    _dt_na "F7 issue_lines" "$([[ " $m " == *" DT_MSGS "* ]] && echo DT_MSGS || echo DT_ISSUE_LINES)"
  else _dt_issue_lines "$t/events" "$2" "$3"; fi
}

# _dt_stage_src <a> <b> <missing> - the first missing source a stage reads.
_dt_stage_src() {
  local e v
  for e in "$1" "$2"; do
    case "$e" in ask|placed) v=DT_ASKS ;; landed) v=DT_GIT_LOG ;; *) v=DT_MSGS ;; esac
    [[ " $3 " == *" $v "* ]] && { echo "$v"; return 0; }
  done
  return 1
}
_dt_stage_missing() { _dt_stage_src "$@" >/dev/null; }

# _dt_stage <events> <a> <b> <since> <until> <label> - per key, the first <a>
# and the first <b>; counted when b >= a and b is in the window. A b before
# its a is the out_of_order count, never a duration.
_dt_stage() {
  local d ooo
  d="$(awk -v a="$2" -v b="$3" -v s="$4" -v u="$5" '
      $3 == a && (!($2 in A) || $1 < A[$2]) { A[$2] = $1 }
      $3 == b && (!($2 in B) || $1 < B[$2]) { B[$2] = $1 }
      END { for (k in B) if ((k in A) && B[k] >= s && B[k] < u) {
          if (B[k] >= A[k]) printf "%.4f\n", (B[k] - A[k]) / 3600; else print "X" } }' "$1")"
  ooo="$(grep -c '^X$' <<<"$d")"
  echo "$6 stage ${2}_$3 $(grep -v '^X$' <<<"$d" | grep . | _dt_stats | sed 's/median=/median_h=/; s/p90=/p90_h=/; s/mean=/mean_h=/') out_of_order=$ooo"
}

# _dt_seats <events> <since> <until> - F6: distinct reviewers per key in the
# window; keys with 2+ and the extra seats beyond the first.
_dt_seats() {
  awk -v s="$2" -v u="$3" '$3 == "seat" && $1 >= s && $1 < u && !(($2, $4) in seen) { seen[$2, $4] = 1; c[$2]++ }
    END { for (k in c) { n++; if (c[k] >= 2) { two++; extra += c[k] - 1 } }
      printf "F6 seats keys=%d keys_2plus=%d share=%.1f%% extra_seats=%d\n", n, two, n ? 100 * two / n : 0, extra }' "$1"
}

# _dt_issue_lines <events> <since> <until> - F7: instructions in the window
# with an issue line on the same key at or up to 15 min after it.
_dt_issue_lines() {
  sort -n "$1" | awk -v s="$2" -v u="$3" '
    $3 == "iline" { L[$2] = L[$2] " " $1 }
    $3 == "instr" && $1 >= s && $1 < u { n++; I[n] = $1; K[n] = $2 }
    END { for (i = 1; i <= n; i++) { c = split(L[K[i]], t, " ")
        for (j = 1; j <= c; j++) if (t[j] >= I[i] && t[j] <= I[i] + 900) { hit++; break } }
      printf "F7 issue_lines instructions=%d with_line=%d share=%.1f%%\n", n, hit, n ? 100 * hit / n : 0 }'
}

# _dt_red <tmp> <since epoch> <until epoch> - F5: wf 10 on master, red from
# a failed run's end to the next green run's end (still red at UNTIL: to
# UNTIL); hours inside the window, episodes touching it, episodes over 1 h.
_dt_red() {
  local runs="$1/runs.json"
  if [[ -n "${DT_CI_RUNS:-}" ]]; then [[ -r "$DT_CI_RUNS" ]] && cp "$DT_CI_RUNS" "$runs"
  elif command -v gh >/dev/null; then
    (cd "${PROJ_PATH:-.}/.." && gh run list --workflow 10_ci-quality.yml --branch master --limit 1000 \
      --json updatedAt,status,conclusion) >"$runs" 2>/dev/null || rm -f "$runs"
  fi
  [[ -s "$runs" ]] || { _dt_na "F5 red" DT_CI_RUNS; return 0; }
  TZ=UTC jq -r '.[] | select(.status == "completed" and (.conclusion == "success" or .conclusion == "failure"))
    | "\(.updatedAt | sub("\\.[0-9]+"; "") | fromdateiso8601) \(.conclusion)" # TZ=UTC jq
      ' "$runs" | sort -n \
    | awk -v s="$2" -v u="$3" '
      function close_ep(e) { if (e > u) e = u; a = st > s ? st : s; if (e > a) { h += e - a; ep++; if (e - st > 3600) long++ } red = 0 }
      $1 >= u { next }
      $2 == "failure" && !red { red = 1; st = $1 }
      $2 == "success" && red { close_ep($1) }
      END { if (red) close_ep(u); printf "F5 red episodes=%d over_1h=%d red_h=%.2f\n", ep, long, h / 3600 }'
}

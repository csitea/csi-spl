#!/bin/bash
#------------------------------------------------------------------------------
# @description The jq parts of do_spl_queue_review (SPL-9998), sourced by it: a
# @description file of its own for the 100-line cap (SPL-9759).
#------------------------------------------------------------------------------

# jq: root = {h: the stuck row's ask id, why}, or null for a row that moves. A cordon: its box's end
# (every box: the first to end), epoch seconds; no live cordon (null, below any end) = lifted.
_spl_qr_stuck_jq() {
  cat <<'JQ'
  ($s[0].result.issues | map({key: .key, value: .}) | from_entries) as $I
  | ($waits | split("\n") | map(select(. != "") | split("\u001f") | {key: .[0], value: .}) | from_entries) as $W
  | $k[0].agent_kinds_off as $off
  | ($off + ($k[0].agent_kinds_paused // {} | keys) + [$k[0].agent_kind_box_pauses // {} | to_entries[] | select(.value != {}) | .key]) as $out
  | [$l[0].lanes[] | select(.state == "live")] as $L
  | [$q[0][] | $W[.ask_id] as $w | {id: .ask_id, key: (.issue_key // ""), slug: $w[1], tk: $w[2], ts: $w[3], rk: $w[4], why: $w[5],
      pos: (.position // 0), age: (.wait_s // 0), place: (.placement // "-"), hr: (.hold_reason // ""), hold: (.hold_reason // "" | gsub("[|\\s]+"; " ") | .[0:160]),
      v: (.placement // "" | split(":")[0]), seat: seatrow, moving: (.state != "queued")}] as $R
  | def cordon: [if $hb[0][.id] then $hb[0][.id] else (.hr | capture("every box with a sample is CORDONED \\((?<b>[^)]*)\\)").b // "" | split(" ")[] | select(. != "")) end
      | $C[0][.]] | if . == [] or min <= $now + 14400 then null
      else "The machine it is held for is cordoned until \(min | todate)" end;
    def own: if .why == "its discussion is paused" then "Its discussion is paused"
      elif $I[.key].status == "onhold" then "Its issue is on hold"
      elif .why | startswith("has no launcher name") then "It names no launcher, so no machine can start it"
      elif .why == "held by the placer, workspace box rule" then "The machine it is tied to may not run it"
      elif .why == "held by the placer, silent box" then "The machine it is held for does not answer"
      elif .why == "held by the placer, disk" then "The machine it is held for is over its disk mark"
      elif .why == "held by the placer, box cordoned" then cordon
      elif (.v as $v | $off | index($v)) and (.seat | not) then "Its vendor \(.v) is switched off" else null end;
  def target: if .tk != "" then .tk else .rk end;
  def dead: target as $t | "It waits on \(if $t != "" then $t else .ts end), "
    + (if $t == "" or $I[$t] == null then "which has not landed and is no open issue" elif $I[$t].status == "onhold" then "which is on hold"
       else "which has not landed, and no agent works on it" end);
  # who does the work a row waits on: "live", or the rows that do it ([] = nobody)
  def nexts: . as $r | target as $t | [$R[] | select(.id != $r.id and $r.ts != "" and .slug == $r.ts)] as $named
    | if $named != [] then $named
      elif any($L[]; ($t != "" and .issue_key == $t) or ($r.ts != "" and (.branch // "" | endswith("-" + $r.ts)))) then "live"
      else [$R[] | select(.id != $r.id and $t != "" and .key == $t and .tk + .ts != $r.tk + $r.ts)] end;
  def root($seen): .id as $id | if .moving then null
    elif own then {h: $id, why: own}
    elif .tk + .ts == "" then null
    elif $seen | index($id) then $seen[($seen | index($id)):] as $ring | [$R[] | select(.id as $i | $ring | index($i))]
      | {h: .[0].id, why: "It waits in a circle with \(.[1:] | map(if .key != "" then .key else .slug end) | join(", "))"}
    else dead as $dead | nexts | if . == "live" then null elif . == [] then {h: $id, why: $dead}
      else map([root($seen + [$id])]) | if any(.[]; . == [null]) then null else .[0][0] end end end;
JQ
}

# jq: the report and the form; nothing when no old row is stuck.
_spl_qr_text_jq() {
  cat <<'JQ'
  def dur: if . < 172800 then "\(. / 3600 | floor) h" else "\(. / 86400 | floor) days" end;
  def title: $I[.key].title // .slug // "" | sub("^(Lane|Seat) brief: *"; "") | gsub("[`\\s]+"; " ") | if length > 90 then .[0:87] + "..." else . end;
  [$R[] | select((.moving | not) and .age > $h * 3600)] as $old
  | [$old[] | .id as $r | root([]) | values | . + {r: $r}] | group_by(.h)
  | map(.[0] as $g | ($R[] | select(.id == $g.h)) + {stuck: $g.why, behind: (map(select(.r != $g.h)) | length)}) | sort_by(.pos) | select(. != [])
  | ([$old[] | select(.why == "brief not on this box" and root([]) == null)] | length) as $nb
  | "In line longer than \($h) h: \($old | length). Stuck, one question each: \(length).\(if $nb > 0 then " Not checked, their brief is not on this box: \($nb)." else "" end) The others wait their turn or wait behind one of these.", "",
    "| ask | in line | placement | behind it | why it is stuck | last reading |", "|---|---|---|---|---|---|",
    (.[] | "| \(.id[0:8]) | \(.age | dur) | \(.place) | \(.behind) | \(.stuck) | \(if .hold == "" then "-" else .hold end) |"), "", "```poll",
    (.[] | .id as $r | "\(if .key != "" then .key else .slug end) (\($r[0:8])), \(title): in line \(.age | dur)\(if .behind > 0 then ", \(.behind) more behind it" else "" end). \(.stuck).", "(K) Keep waiting",
      (if .stuck | endswith("is switched off") then ["agy", "grok", "claude"] - $out - (if ($secret | split("\n") | index($r)) then ["agy"] else [] end)
         | if . == [] then empty else "(S) Start now with \(.[0])" end else "(S) Start now" end),
      "(X) Drop the job"), "```"
JQ
}

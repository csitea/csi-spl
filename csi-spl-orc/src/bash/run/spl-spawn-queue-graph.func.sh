#!/bin/bash
#------------------------------------------------------------------------------
# @description The job queue as a text graph, live and read-only (SPL-9596;
# @description spec 150 section 3.4.3): the time of the read, RUNNING NOW, then
# @description per priority 1..5 the jobs that can start, in start order, and
# @description those that wait. "A > B": B starts only when A has landed. Any
# @description other wait (paused discussion, issue on hold, work window, brief
# @description not on this box) is one line in plain words. A priority behind
# @description one that can start is a count, except 1 and 2. ASCII, 72 wide.
# @description It reuses the reads of do_spl_spawn_queue, its After: state (the
# @description last fetched trunk), the lane map and the open issues. A read
# @description that fails: one FATAL line, exit 1, no half graph.
# @param GRAPH_FULL (optional) - 1 lists every job that can start, default 0
# @param SPAWN_AFTER_LANES_CMD SPAWN_FILL_ISSUES_CMD (optional, tests) - print the lane map / the issue list JSON
# @param ASKS_FLEET ASKS_ENV ASKS_TENANT ASKS_DESK_BOX ASKS_HUB_CMD (optional) - as do_spl_asks_open
# @example ./run -a do_spl_spawn_queue_graph
# @example GRAPH_FULL=1 ./run -a do_spl_spawn_queue_graph
#------------------------------------------------------------------------------
do_spl_spawn_queue_graph() {
  # shellcheck disable=SC2034 # SPAWN_AFTER_READONLY is read by the After: helpers
  local at waits out d i w rc=0 SPAWN_AFTER_READONLY=1 bad=""
  local -a pids=() what=("the queue" "the lane map" "the issues")
  [[ "${GRAPH_FULL:-0}" =~ ^[01]$ ]] || { do_log "FATAL GRAPH_FULL must be 0 or 1"; return 1; }
  spl_spawn_q_init || return 1
  spl_spawn_q_place_load
  declare -F spl_spawn_after_lanes >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-after.func.sh"
  declare -F spl_spawn_fill_issues >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-fill.func.sh"
  declare -F spl_ww_ask_held_r >/dev/null || source "$PROJ_PATH/src/bash/run/spl-work-windows.func.sh"
  spl_spawn_after_li
  d="$(mktemp -d)" || return 1
  at="$(date -u +'%Y-%m-%d %H:%MZ')"
  spl_spawn_q_rows >"$d/0" 2>/dev/null & pids+=($!)
  SPAWN_AFTER_LANES_MIN=0 spl_spawn_after_lanes >"$d/1" 2>/dev/null & pids+=($!)
  SPAWN_FILL_STATUS=eval,todo,wip,blocked,onhold,qas spl_spawn_fill_issues >"$d/2" 2>/dev/null & pids+=($!)
  for i in 0 1 2; do
    wait "${pids[i]}" && jq -e 'if type == "object" then .lanes // .result.issues else . end | type == "array"' "$d/$i" >/dev/null 2>&1 || bad+="${bad:+, }${what[i]}"
    [[ "$i$bad" == 0 ]] || continue
    for w in 0 1 2 3; do  # the rows in 4 parts, while the slower reads run
      spl_spawn_qg_waits "$(jq -c --argjson w "$w" '[.[range($w; length; 4)]]' "$d/0")" >"$d/w$w" 2>/dev/null & pids+=($!)
    done
  done
  wait "${pids[@]:3}"
  if [[ -z "$bad" ]]; then
    waits="$(cat "$d"/w?)"
    out="$(jq -n -r --arg at "$at" --arg full "${GRAPH_FULL:-0}" --arg waits "$waits" --slurpfile q "$d/0" --slurpfile l "$d/1" --slurpfile s "$d/2" \
      "$(spl_spawn_place_prio_jq) $(spl_spawn_place_review_row_jq) $(spl_spawn_qg_nodes_jq) $(spl_spawn_qg_print_jq)")" || rc=1
  fi
  rm -rf "$d"
  [[ -z "$bad" ]] || { do_log "FATAL the hub did not answer ($bad): no graph"; return 1; }
  (( rc == 0 )) || { do_log "FATAL the graph could not be drawn from the rows read"; return 1; }
  printf '%s\n' "$out"
}

# What each queued row of ROWS waits on, one line a row, fields split by \x1f:
# ask id, its slug without a pin, the After: target (KEY, SLUG, the slug's
# KEY: spl_spawn_q_p1_target_r) while that has not landed, any other reason
# (a placer hold by its class, never its raw line: that names asks and boxes).
spl_spawn_qg_waits() {  # ROWS
  local row id slug hr brief hold t why st i wf REPLY PIN_SLUG
  local -a SPL_ROW_TOPICS=() all=() rows=() tops=()
  local -A seen=()
  wf="$(spool_asks_dir)/.place.wait"
  mapfile -t rows < <(jq -c '.[]' <<<"$1")
  for i in "${!rows[@]}"; do spl_spawn_place_topics_r pause "${rows[i]}"; tops[i]="${SPL_ROW_TOPICS[*]}"; all+=("${SPL_ROW_TOPICS[@]}"); done
  spl_spawn_paused_reset
  (( ${#all[@]} == 0 )) || spl_spawn_paused_fill "${all[@]}" 2>/dev/null
  while IFS=$'\x1f' read -r i id slug hr; do
    t="" why="" hold="" row="${rows[i]}"
    spl_spawn_place_brief_r "$slug"; brief="$REPLY"
    [[ -z "$hr" && ! -s "$wf" ]] || { spl_spawn_q_p1_why_r "$row"; hold="$REPLY"; }
    if [[ -z "$slug" ]]; then why="has no launcher name, the dispatcher starts it by hand"
    elif [[ -z "$brief" ]]; then
      why="brief not on this box"
      [[ ! "$hold" =~ held:\ waiting\ on\ ([^:[:space:]]+) ]] || t="${BASH_REMATCH[1]}"
    else
      spl_spawn_after_of_r "$brief"; t="$REPLY"
      [[ -z "$t" || -n "${seen[$t]+x}" ]] || seen[$t]="$(spl_spawn_after_state "$brief" 2>/dev/null)"
      st="${t:+${seen[$t]}}"; t="${t%%$'\t'*}"
      if [[ "$st" =~ :\ landed\ .*\(([0-9]+)\ min\ left\) ]]; then t="" why="starts in ${BASH_REMATCH[1]} min, the delay after the job before it"
      elif [[ "$st" == free$'\t'* ]]; then t=""; fi
    fi
    read -r -a SPL_ROW_TOPICS <<<"${tops[i]}"
    if (( ${#SPL_ROW_TOPICS[@]} > 0 )) && spl_spawn_paused_why "live" "${SPL_ROW_TOPICS[@]}" 2>/dev/null; then why="its discussion is paused"
    elif spl_ww_ask_held_r "$row" 2>/dev/null; then why="outside the hours of its kind of work"
    elif [[ -z "$why" ]]; then case "$hold" in  # PRIO-01 first is the order itself, no wait of its own
      ""|"PRIO-01 first: "*|"home placer: "*|*"held: waiting on"*|*" paused by "*|"work window "*|"refactor workday"*) ;;
      "no room: "*) why="no room now, $(spl_spawn_place_hold_class "$hold")" ;;
      *) why="held by the placer, $(spl_spawn_place_hold_class "$hold")" ;;
    esac; why="${why%, other}"; fi
    REPLY=$'\x1f\x1f'; [[ -z "$t" ]] || spl_spawn_q_p1_target_r "$t"
    st="$REPLY"; spl_spawn_place_pin_r "$slug"
    printf '%s\x1f%s\x1f%s\x1f%s\n' "$id" "$PIN_SLUG" "$st" "$why"
  done < <(jq -r 'to_entries[] | [.key, .value.ask_id, (.value.placement // "" | sub("^[^:]*:"; "")), (.value.hold_reason // "" | gsub("[\u001f\n]"; " "))] | join("\u001f")' <<<"$1")
}

# jq: $N = the graph's nodes by id: the rows ({p, up: the node it waits on,
# why}) and the targets that are not in the queue; lab(n; p) = a node's name.
spl_spawn_qg_nodes_jq() {
  cat <<'JQ'
  def asc: gsub("[\u2013\u2014]"; "-") | gsub("[^ -~]+"; "?");
  def cut($n): if length > $n then .[0:$n - 3] + "..." else . end;
  def pad($n): . + ([range($n - length) | " "] | join(""));
  def short: sub("^c[0-9]+-"; "") | sub("^spl-?[0-9]+-"; "");
  ($s[0].result.issues | map({key: .key, value: .}) | from_entries) as $I
  | ($waits | split("\n") | map(select(. != "") | split("\u001f") | {key: .[0], value: .}) | from_entries) as $W
  | [$q[0][] | $W[.ask_id] as $w | {id: .ask_id, key: (.issue_key // ""), slug: $w[1], tk: $w[2], ts: $w[3], rk: $w[4], p: eprio,
      why: (if $I[.issue_key // ""].status == "onhold" then "its issue is on hold" else $w[5] end),
      room: ($w[5] | startswith("no room now")), starting: (.state == "acked"), rank: [eprio, (.state != "acked"), .class != "ci", (revrow | not), .position // 0]}]
  | sort_by(.rank) as $Q
  | [$Q[] | . as $r | select(.tk + .ts != "")
     | ([$Q[] | select(($r.ts != "" and .slug == $r.ts) or ($r.tk != "" and .key == $r.tk)) | .id] | (map(select(. != $r.id)) + .)[0]
        // "x:" + $r.tk + $r.ts) as $u | {key: $r.id, value: $u}] | from_entries as $U
  | [$Q[] | . + {up: $U[.id]}] as $R
  | ($R
     + ([$R[] | select($U[.id] // "" | startswith("x:")) | {id: $U[.id], key: (if .tk != "" then .tk else .rk end), slug: .ts, why: ""}] | unique_by(.id)
        | map(if $I[.key].status == "onhold" then .why = "its issue is on hold" else . end))
     | map({key: .id, value: .}) | from_entries) as $N
  | ([$N[].key] | group_by(.) | map({key: .[0], value: length}) | from_entries) as $C
  | def lab($n; $p): $N[$n] | (if .key == "" then .slug | short elif $C[.key] > 1 and .slug != "" then .key + " " + (.slug | short | cut(14)) else .key end | cut(25))
      + (if .p and .p != $p then " P\(.p)" else "" end);
JQ
}

# jq: the text. A tree too wide for a line is cut at a node (" > ..."), and
# that node starts a line of its own below.
spl_spawn_qg_print_jq() {
  cat <<'JQ'
  def ups($n): [limit(($R | length) + 1; $n | recurse($N[.].up | values))];
  (reduce ($R[] | select(.id as $i | ups($i)[1:] | index($i)) | .id) as $i ({}; .[$i] = true)) as $O
  | def kids($n): [$R[] | select(.up == $n and ($O[.id] | not)) | .id];
  def tree($n; $p; $d): lab($n; $p) as $l | kids($n) as $k
    | if $k == [] then [$l] elif $d == 0 then [$l + " > ..."]
      elif ($k | length) == 1 then tree($k[0]; $p; $d - 1) | [$l + " > " + .[0]] + (.[1:] | map(("" | pad(($l | length) + 3)) + .))
      else ("" | pad(($l | length) + 2)) as $s | [range($k | length) as $i | tree($k[$i]; $p; $d - 1)
        | (if $i == 0 then $l + " -+-> " else $s + "+-> " end) + .[0], (.[1:][] | $s + (if $i + 1 < ($k | length) then "|   " else "    " end) + .)] end;
  def at($d): if $d == 0 then select(kids(.) != []) else kids(.)[] | at($d - 1) end;
  def show($p): . as $n | ([range(9; 0; -1) | select(all(tree($n; $p; .)[]; length < 72))] | .[0] // 1) as $d
    | (tree($n; $p; $d)[] | " " + . | cut(72)), (at($d) | show($p));
  def low($n): [$n | recurse(kids(.)[]) | $N[.] | select(.up) | .p] | min;
  def title($k): $I[$k].title // "" | sub("^(Lane|Seat) brief: *"; "") | asc;
  def ring: ups(.) as $u | .  as $n | $u[0:($u[1:] | index($n)) + 2];
  ([$R[] | select(.up == null and (.why == "" or .room))]) as $go
  | ([$N[] | select((.up == null or $O[.id]) and kids(.id) != []) | {id, p: low(.id)}]) as $T
  | "QUEUE GRAPH, read \($at)", "A > B: B starts only when A has landed", "RUNNING NOW",
    ([$l[0].lanes[] | select(.state == "live" and (.scope // "" | test("^role |^$") | not))
      | (.issue_key // "" | if test("^[A-Z]") then . else "(no issue)" end) as $k
      | (.agent_box // "" | cut(16)) as $b | (54 - ($b | length)) as $w
      | " P\($I[$k].priority // "-")  \($k | pad(10)) \(($I[$k].title // (.scope // "")) | sub("^(Lane|Seat) brief: *"; "") | asc | cut($w) | pad($w)) \($b)"]
     | if . == [] then " nothing" else sort[] end),
    (if $R == [] then "The queue is empty." else empty end),
    (range(1; 6) as $p | [$R[] | select(.p == $p)] as $m | [$go[] | select(.p == $p)] as $g | ([$go[].p | select(. < $p)] | max) as $b
     | [$m[] | select(.up != null or (.why != "" and (.room | not)))] as $h
     | (if $g == [] then empty else "P\($p)  \($g | length) CAN START" + (if $b then ", after the P\($b) that can start" else "" end) + ", in this order",
          (if $p < 3 or $b == null or $full == "1" then $g | to_entries[] | .key as $i | .value
             | " \($i + 1 | tostring | (" " * 2 + .)[-3:]). \(lab(.id; $p) | pad(10)) \(if .starting then "(starting) " else "" end)\(title(.key))" | cut(72)
           else " a count only, GRAPH_FULL=1 lists them" end), ($g[] | select(.room) | " \(lab(.id; $p)): \(.why | asc)" | cut(72)) end),
       (if $h == [] then empty else "P\($p)  \($h | length) WAIT" end),
       ([$h[] | select(.why != "")] | group_by(.why)[] | (.[0].why | asc) as $w
         | if $p > 2 and length > 3 and $full != "1" then " \(length) jobs: \($w)" else .[] | " \(lab(.id; $p))  \($w)" end | cut(72)),
       ([$N[] | select(.p == null and .why != "")] | .[] | select(.id as $i | any($T[]; .id == $i and .p == $p)) | " \(lab(.id; $p))  \(.why)" | cut(72)),
       ([$R[] | select($O[.id]) | .id | ring | select(([.[] | $N[.].p] | min) == $p)] | unique_by(sort | unique)[]
         | " waits in a circle: " + (map(lab(.; $p)) | join(" > ")) | cut(72)),
       ($T[] | select(.p == $p) | .id | show($p)))
JQ
}

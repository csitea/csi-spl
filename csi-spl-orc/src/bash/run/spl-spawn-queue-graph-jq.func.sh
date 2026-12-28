#!/bin/bash
#------------------------------------------------------------------------------
# @description Two of the four jq parts of do_spl_spawn_queue_graph (SPL-9596),
# @description sourced by it: a file of its own for the 100-line cap (SPL-9759).
# @description The order of the program: rows, links, tree, text.
#------------------------------------------------------------------------------

# jq: $N = the graph's nodes by id: the rows ({p, up: the node it waits on,
# why}) and the targets that are not in the queue; lab(n; p) = a node's name.
spl_spawn_qg_links_jq() {
  cat <<'JQ'
  | def asc: gsub("[\u2013\u2014]"; "-") | gsub("[^ -~]+"; "?");
  def cut($n): if length > $n then .[0:$n - 3] + "..." else . end;
  def pad($n): . + ([range($n - length) | " "] | join(""));
  def short: sub("^c[0-9]+-"; "") | sub("^spl-?[0-9]+-"; "");
  [$Q[] | . as $r | select(.tk + .ts != "")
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

# jq: the text: RUNNING NOW, then what can start and what waits, per priority.
spl_spawn_qg_text_jq() {
  cat <<'JQ'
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

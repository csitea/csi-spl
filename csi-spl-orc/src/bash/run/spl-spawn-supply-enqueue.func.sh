#!/bin/bash
#------------------------------------------------------------------------------
# The refactor supply queues its own rows (SPL-8808; owner HUM-10, t1
# b3bde931, msg 84a07eb8 on form m/4d592b0b: "A - Yes: file the issue and
# queue one lane for it"). Called by the placer's supply step
# (spl_spawn_place_supply) when the refactor 24 h share is under its floor, no
# unheld refactor row is queued and the refactor work window does not hold
# (spl_ww_held). Before, the step only sent the dispatch holder a SPAWN SHARE
# note, and the 24 h refactor share stayed at 5.5% of the rows (g-705 SPL-8724,
# 2026-12-19/20: all 18 refactor rows filed by hand).
#   The source: open `todo` issues of kind issue labelled `refactor` on the
#   hub, under an epic (`epic`) and naming a spec folder in their text
#   (the restart card's `- spec:` line, else the first
#   `csi-spl-doc/specs/<NNN-slug>`; the text is the description and the 11
#   fields, from one `issue get` each, best first, until there are enough; a
#   failed get is not queued, SPL-9355), not needs-owner / blocker / epic, not
#   assigned to a person (HUM-*) or a live lane, and named by no queued or
#   live row (a live lane's key, an ask summary, the `Issue:` line of a queued
#   or placing row's brief). Order: priority (1 first, none last), then the
#   oldest. At most SPAWN_SUPPLY_ENQUEUE_MAX (default 2; 0 = off) per check.
#   Each row: the lane's vendor and discussion as the idle filler finds them
#   (spl_spawn_fill_vendor with kind SPAWN_SUPPLY_KIND, default
#   complex_coding; spl_spawn_fill_topic), a brief <slug>.md with Issue, Epic,
#   Spec, Class: refactor, Kind and Topic, an ask (its id derived from the
#   key, so a replay is the same ask) and do_spl_spawn_enqueue
#   SPAWN_CLASS=refactor: no direct queue write.
#   None queued: the caller keeps its note, with SPAWN_SUPPLY_WHY appended.
# The rule's one home: csi-spl-doc/doc/md/fleet-rules-index.md (spawn queue
# row); spec 166 row B11.
#------------------------------------------------------------------------------

declare -F spl_spawn_fill_held >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-spawn-fill.func.sh"

# 0 = at least one refactor row queued (SPAWN_SUPPLY_N, the keys in
# SPAWN_SUPPLY_KEYS); 1 = none, the reason in SPAWN_SUPPLY_WHY.
# shellcheck disable=SC2034 # SPAWN_SUPPLY_N/_KEYS/_WHY are read by the caller
spl_spawn_supply_enqueue() {  # HOLDER ROWS SHARE
  local max="${SPAWN_SUPPLY_ENQUEUE_MAX:-2}" issues held chosen row from
  SPAWN_SUPPLY_N=0 SPAWN_SUPPLY_KEYS="" SPAWN_SUPPLY_WHY=""
  [[ "$max" =~ ^([0-9]|10)$ ]] || { SPAWN_SUPPLY_WHY="SPAWN_SUPPLY_ENQUEUE_MAX must be 0..10, got '$max': nothing queued"; return 1; }
  (( max > 0 )) || { SPAWN_SUPPLY_WHY="the supply enqueue is off (SPAWN_SUPPLY_ENQUEUE_MAX=0)"; return 1; }
  issues="$(spl_spawn_supply_issues)" || { SPAWN_SUPPLY_WHY="the backlog's refactor issues could not be read"; return 1; }
  held='{"lanes": [], "keys": []}'
  jq -e '(.result.issues // []) | length > 0' >/dev/null <<<"$issues" && held="$(spl_spawn_supply_held "$2" "$3")"
  chosen="$(spl_spawn_fill_read "$(spl_spawn_supply_choose "$issues" "$held")" "$max" "$(spl_spawn_supply_spec)")"
  if [[ "$(jq 'length' <<<"$chosen")" == 0 ]]; then
    SPAWN_SUPPLY_WHY="the backlog has no refactor issue to queue (todo, labelled refactor, under an epic, naming a spec folder, named by no queued or live row, its issue get answered)"
    return 1
  fi
  from="$(spl_spawn_place_dispatch)"; from="${from:-$1}"
  while IFS= read -r row; do
    spl_spawn_supply_one "$row" "$from" || continue
    SPAWN_SUPPLY_N=$((SPAWN_SUPPLY_N + 1)); SPAWN_SUPPLY_KEYS+="${SPAWN_SUPPLY_KEYS:+ }$(jq -r .key <<<"$row")"
  done < <(jq -c '.[]' <<<"$chosen")
  (( SPAWN_SUPPLY_N > 0 )) && return 0
  SPAWN_SUPPLY_WHY="no refactor issue of $(jq -r 'map(.key) | join(", ")' <<<"$chosen") could be queued (the WARN lines say why)"
  return 1
}

# The todo refactor issues as one list document (`spool issue list`'s JSON),
# every assignee.
spl_spawn_supply_issues() {
  if [[ -n "${SPAWN_SUPPLY_ISSUES_CMD:-}" ]]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    $SPAWN_SUPPLY_ISSUES_CMD; return
  fi
  spl_lane_issue_desk "$SPOOL_ROOT" 0 >&2 || return 1
  spl_desk_issue_once >&2 || return 1
  spl_issue_list_fetch --status todo --label refactor --limit 100
}

# What is named already, as JSON {lanes: [ids], keys: [keys]}: the idle
# filler's held set (live lanes, their keys, every ask summary's keys) plus
# the `Issue:` key of each queued or placing row's brief in ROWS.
spl_spawn_supply_held() {  # ROWS SHARE
  local base slug keys=""
  base="$(spl_spawn_fill_held "$2")"
  while IFS= read -r slug; do
    spl_spawn_place_brief_r "$slug"; [[ -n "$REPLY" ]] || continue
    keys+="$(sed -nE '/^\**Issue:\**[[:space:]]*[A-Z]{2,10}-[0-9]+/{s/^\**Issue:\**[[:space:]]*([A-Z]{2,10}-[0-9]+).*/\1/p;q}' "$REPLY") "
  done < <(jq -r '.[] | select(.state == "queued" or .state == "acked") | .placement // "" | sub("^[^:]*:"; "") | select(. != "")' <<<"$1")
  jq -c --arg k "$keys" '.keys = (.keys + ($k | split(" ") | map(select(length > 0))) | unique)' <<<"$base"
}

# The jq step of spl_spawn_fill_read: a row gets the spec its text names, one
# that names none is dropped.
spl_spawn_supply_spec() {
  cat <<'JQ'
(.description | ([capture("(?m)^\\s*-\\s*spec:\\s*`?(?<s>csi-spl-doc/specs/[0-9]{3}-[a-z0-9][a-z0-9-]*)").s] + [match("csi-spl-doc/specs/[0-9]{3}-[a-z0-9][a-z0-9-]*"; "g").string]) | first // "") as $s | select($s != "") | .spec = $s
JQ
}

# The issues that may be queued, best first, as a JSON array of
# {key, title, priority, created_at, discussions, epic, class}.
spl_spawn_supply_choose() {  # ISSUES HELD
  jq -c --argjson held "$2" '
    def lbl: [.labels[]? | if type == "object" then (.id // .name) else . end];
    [.result.issues[]? | select((.kind // "issue") == "issue" and .status == "todo")
     | lbl as $l
     | select(($l | index("refactor")) and ($l | index("needs-owner") | not) and ($l | index("blocker") | not) and ($l | index("epic") | not))
     | select((.assignee // "") as $a | ($a | startswith("HUM-") | not) and ($held.lanes | index($a | sub("@.*"; "")) | not))
     | select(.key as $k | $held.keys | index($k) | not)
     | select((.epic // "") != "")
     | {key, title, priority: (.priority // 0), created_at, discussions: (.discussions // []),
        epic, class: "refactor",
        _p: (if (.priority // 0) < 1 then 9 else .priority end)}]
    | sort_by(._p, .created_at) | map(del(._p))' <<<"$1"
}

# The ask id of KEY: a UUID from its sha1, so a replay is the same ask.
spl_spawn_supply_ask_id() {  # KEY
  local h
  h="$(printf 'spawn-supply:%s' "$1" | sha1sum | cut -c1-32)"
  printf '%s-%s-5%s-a%s-%s' "${h:0:8}" "${h:8:4}" "${h:13:3}" "${h:17:3}" "${h:20:12}"
}

# One issue: its vendor, its discussion, the brief, the ask, the enqueue.
spl_spawn_supply_one() {  # ROW FROM
  local dir="${SPAWN_PLACE_BRIEF_DIR:-$SPOOL_ROOT/dispatch/briefs}" key vendor slug id topic row out
  key="$(jq -r .key <<<"$1")"; slug="supply-${key,,}"; id="$(spl_spawn_supply_ask_id "$key")"
  vendor="$(SPAWN_FILL_KIND="${SPAWN_SUPPLY_KIND:-complex_coding}" spl_spawn_fill_vendor "$(jq -r .sensitive <<<"$1")")"
  [[ -n "$vendor" ]] || { do_log "WARN supply $key: no vendor (the lane mix holds, or the data rule): not queued"; return 1; }
  topic="$(spl_spawn_fill_topic "$1" "$2")" || { do_log "WARN supply $key: no discussion of its own for the lane: not queued"; return 1; }
  row="$(jq -c --arg t "$topic" '.discussions = [{task_id: $t}]' <<<"$1")"
  { mkdir -p "$dir" && spl_spawn_supply_brief "$row" "$2" >"$dir/$slug.md" && [[ -s "$dir/$slug.md" ]]; } ||
    { do_log "WARN supply $key: the brief $dir/$slug.md was not written: not queued"; return 1; }
  out="$(spl_asks_hub put --fleet "$LANE_FLEET" --id "$id" --kind task --role orch --from "$2" \
    --topic "spawn-supply-${key,,}" --summary "SPAWN SUPPLY $key (refactor): $(jq -r .title <<<"$1" | cut -c1-140)" 2>&1)" ||
    { do_log "WARN supply $key: the hub did not take the ask: $(tail -1 <<<"$out" | cut -c1-200)"; return 1; }
  ASK_ID="$id" SPAWN_CLASS=refactor SPAWN_PLACE="$vendor:$slug" SPAWN_KIND="${SPAWN_SUPPLY_KIND:-complex_coding}" \
    ASK_BY="$(spl_asks_holder)" ASK_DISCUSSION="$topic" SPAWN_URGENT=0 SPAWN_BYPASS='' SPAWN_AFTER='' \
    do_spl_spawn_enqueue || { do_log "WARN supply $key: the enqueue failed"; return 1; }
  do_log "OK supply: queued $key as $vendor:$slug (ask ${id:0:8}, epic $(jq -r .epic <<<"$1"), $(jq -r .spec <<<"$1"))"
}

# The lane brief of one issue (markdown): the header every queued row needs
# (do_spl_brief_header_check: Issue, Epic, Spec, Kind, Topic) and Class.
spl_spawn_supply_brief() {  # ROW FROM
  jq -r --arg from "$2" --arg kind "${SPAWN_SUPPLY_KIND:-complex_coding}" '
    "# Lane brief: \(.key) \(.title) (one small task, refactor, from the refactor supply)\n",
    "Issue: \(.key)",
    "Epic: \(.epic)",
    "Spec: \(.spec)",
    "Class: refactor",
    "Kind: \($kind)",
    ([.discussions[]?.task_id // "" | select(test("^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$"))] | first | values | "Topic: \(.)"),
    "",
    "Queued by the placer refactor supply (spl_spawn_supply_enqueue): the 24 h refactor share is under its floor and no refactor row was queued. The issue is todo, priority \(.priority).",
    "Report your result to \($from) on task spawn-supply-\(.key | ascii_downcase); it judges Done.\n",
    "## 1. The issue\n", (if .description == "" then "(no description: read the title and the code)" else .description end), "",
    "## 2. Build\n",
    "Inspect the real code first. Already fixed, out of date, or it needs an owner decision: build nothing, end the issue with a reason (`LANE_ISSUE_OP=end`, your seed has the command) and report why.",
    "Otherwise refactor it in small commits that cite \(.key), behaviour unchanged, with the module tests green.\n",
    "## 3. Done\n",
    "Landed on origin/master, tests green; the result names the sha, the files and the test counts."' <<<"$1"
}

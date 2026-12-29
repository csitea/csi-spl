#!/bin/bash
#------------------------------------------------------------------------------
# @description The share of the live lanes per work class, against the owner's
# @description bands (SPL-1817; owner HUM-10 t1 3209f8b8, binding msg
# @description 8cb6cc7d: "20% to 30% refactoring, 20% to 30% bug fixing ...
# @description the rest will be new feature implementation ... You have to keep
# @description track for me"). The rule's one home is
# @description csi-spl-doc/doc/md/fleet-rules-index.md. Prints a markdown report
# @description the dispatcher posts for the owner: the live lanes by class with
# @description their %, the band verdict per class, the lanes whose class is
# @description unknown (placed before the class existed: left out of the
# @description denominator), and the feature bypasses of the last
# @description SPAWN_SHARE_BYPASS_HOURS (the owner msg id, the ask, the lane, who
# @description set it, when; md and json, SPL-9911) with the count of all time.
# @description While the refactor work window holds refactor work (the placer's
# @description table, do_spl_work_windows), the refactor row says so.
# @description A live lane's class: its spawn-queue row (closed "placed:
# @description <ID>@<box>", the hub keeps it a week; the newest such row of
# @description the id), else a `Class: <class>` line in its brief (<spool
# @description root>/<ID>/lifetime/brief.md, this box only). ci (a CI-red fix
# @description on trunk) counts as bug. Agent ids are reused: a "placed:" row
# @description counts only while it placed THIS lane, i.e. unless the title of
# @description the queued brief it names (dispatch/briefs) and the lane's hub
# @description scope (its brief's title, set at spawn) are both known and
# @description differ (SPL-6993, spec 166 row B9: a hand-placed feature seat
# @description on a reused id read as an old refactor row and was paused).
# @description An R7 review seat (queued as a feature + bypass on the review-seat
# @description GO, SPL-5638) has its brief's class: its own brief, else the
# @description queued brief in <spool root>/dispatch/briefs (SPL-6221).
# @description A landing lane and a review seat finish work, they start none:
# @description they are listed with their class but count in no share, live or
# @description 24 h (SPL-9837). The report also prints the refactor floor
# @description (cnf env.box.spawn_share.refactor_floor: enabled, pct): under it
# @description the placer takes a refactor row first in its priority
# @description (spl_spawn_place_floor_pick, spec 157 section 4.18).
# @description Bands by phase (spec 166 row B2; owner HUM-10, t1 c0b0d572 msg
# @description 421e479a, poll d102c775 Q2 B): do_spl_rhythm_phase says day or
# @description night, and the live lanes are judged against that phase's bands
# @description (SPL_SPAWN_BANDS_DAY / _NIGHT). Every computed share is also a
# @description sample in <asks dir>/share.24h.tsv (at most one per
# @description SPAWN_SHARE_SAMPLE_MIN); the report prints the last 24 h share of
# @description those samples against the owner's 24 h bands (SPL_SPAWN_BANDS).
# @description At night a refactor or bug class whose 24 h share has reached its
# @description 24 h top is marked capped: the placer stops preferring it.
# @param SPAWN_SHARE_FORMAT (optional) - md (default), line (one line, the GC summary's) or json
# @param SPAWN_SHARE_BYPASS_HOURS (optional) - the bypasses listed: those of the last N hours, a whole number, default 24
# @param SPAWN_SHARE_SAMPLE_MIN (optional) - minutes between two 24 h samples, default 10
# @param SPAWN_SHARE_REFACTOR_FLOOR_PCT (optional) - the refactor floor in %, overrides cnf env.box.spawn_share.refactor_floor.pct; 0 = off
# @param RHYTHM_NOW RHYTHM_CNF (optional) - as do_spl_rhythm_phase (the phase, and the samples' clock)
# @param SPAWN_SHARE_BANDS (optional, tests) - one bands JSON for every phase, in place of SPL_SPAWN_BANDS_DAY / _NIGHT
# @param SPAWN_SHARE_LANES_CMD (optional, tests) - prints the lane map's JSON ({lanes: [...]}) instead of do_spl_lane_map
# @param ASKS_FLEET ASKS_ENV ASKS_TENANT ASKS_DESK_BOX ASKS_HUB_CMD (optional) - as do_spl_asks_open
# @example ./run -a do_spl_spawn_share
# @example SPAWN_SHARE_FORMAT=json ./run -a do_spl_spawn_share
# @example SPAWN_SHARE_BYPASS_HOURS=168 ./run -a do_spl_spawn_share
#------------------------------------------------------------------------------

# The bands: class lower upper (percent of the known live lanes). The rule's
# one home is fleet-rules-index.md; these numbers are its code.
# SPL_SPAWN_BANDS is the owner's 24 h band (msg 8cb6cc7d); the live lanes are
# judged against the phase's band (spec 166 section 3.1).
SPL_SPAWN_BANDS='{"refactor": [20, 30], "bug": [20, 30], "feature": [40, 100]}'
SPL_SPAWN_BANDS_DAY='{"refactor": [10, 20], "bug": [15, 20], "feature": [60, 100]}'
SPL_SPAWN_BANDS_NIGHT='{"refactor": [40, 60], "bug": [30, 40], "feature": [0, 100]}'

declare -F do_spl_rhythm_phase >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-rhythm-phase.func.sh"

do_spl_spawn_share() {
  local fmt="${SPAWN_SHARE_FORMAT:-md}" share
  [[ "$fmt" =~ ^(md|line|json)$ ]] || { do_log "FATAL SPAWN_SHARE_FORMAT must be md, line or json"; return 1; }
  [[ "${SPAWN_SHARE_BYPASS_HOURS:-24}" =~ ^[1-9][0-9]{0,4}$ ]] ||
    { do_log "FATAL SPAWN_SHARE_BYPASS_HOURS must be a whole number of hours, 1 to 99999, got: '$SPAWN_SHARE_BYPASS_HOURS'"; return 1; }
  spl_spawn_q_init || return 1
  share="$(spl_spawn_share)" || { do_log "FATAL the live share could not be read (hub or lane map)"; return 1; }
  if [[ "$fmt" == json ]]; then printf '%s\n' "$share"; return 0; fi
  if [[ "$fmt" == line ]]; then spl_spawn_share_line "$share"; return 0; fi
  spl_spawn_share_md "$share"
}

# The share as JSON: {known, unknown, by: {refactor|bug|feature: {n, pct,
# lo, hi, verdict}}, lanes: [{id, class}], bypasses: [...] (the last
# bypass_hours only), bypass_total}; .by.refactor.held = the work window's
# label, only while it holds refactor work.
# The inputs go to jq as files, never as arguments: the hub's asks list (all
# states, a week of closed rows) is far over one argument's size limit
# (MAX_ARG_STRLEN, 128 KiB; 779 KB on sat 2026-10-14, "Argument list too long").
spl_spawn_share() {
  local lanes tmpdir rc=0
  lanes="$(spl_spawn_share_lanes)" || return 1
  tmpdir="$(mktemp -d)" || return 1
  printf '%s' "$lanes" >"$tmpdir/lanes.json" || rc=1
  ((rc == 0)) && { spl_asks_hub list --fleet "$LANE_FLEET" --role orch --all >"$tmpdir/asks.json" 2>"${ASKS_ERR:-/dev/null}" || rc=1; }
  ((rc == 0)) && { spl_spawn_share_briefs "$lanes" >"$tmpdir/briefs.json" || rc=1; }
  ((rc == 0)) && { spl_spawn_share_seats "$tmpdir/asks.json" >"$tmpdir/seats.json" || rc=1; }
  ((rc == 0)) && { spl_spawn_share_titles "$tmpdir/asks.json" "$tmpdir/lanes.json" >"$tmpdir/titles.json" || rc=1; }
  ((rc == 0)) && { spl_spawn_share_bypass_log >"$tmpdir/log.json" || rc=1; }
  ((rc == 0)) && { spl_spawn_share_jq "$tmpdir" >"$tmpdir/share.json"; rc=$?; }
  ((rc == 0)) && { spl_spawn_share_sample "$tmpdir/share.json"; cat "$tmpdir/share.json"; }
  rm -rf "$tmpdir"
  return "$rc"
}

# The phase (do_spl_rhythm_phase) and its bands: "<day|night|unknown> <bands
# JSON>". A phase that cannot be read is unknown, judged by the day bands, with
# a WARN.
spl_spawn_share_phase() {
  local p b
  p="$(do_spl_rhythm_phase 2>/dev/null)"
  [[ "$p" == day || "$p" == night ]] || { do_log "WARN the rhythm phase could not be read: the day bands" >&2; p=unknown; }
  if [[ "$p" == night ]]; then b="$SPL_SPAWN_BANDS_NIGHT"; else b="$SPL_SPAWN_BANDS_DAY"; fi
  printf '%s %s' "$p" "$(jq -c . <<<"${SPAWN_SHARE_BANDS:-$b}")"
}

# The label of the work window that holds refactor work now, "" when it is
# open: the placer's own verdict (spl_ww_held, SPL-9911). A table that cannot
# be read holds nothing (its WARN).
spl_spawn_share_held() {
  declare -F spl_ww_held >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-work-windows.func.sh"
  ! spl_ww_held refactor || spl_ww_label refactor
}

# The samples' clock, epoch seconds (RHYTHM_NOW in tests).
spl_spawn_share_now() {
  date -d "${RHYTHM_NOW:-now}" +%s 2>/dev/null || date +%s
}

# The 24 h samples as JSON [{t, phase, known, refactor, bug, feature}], the
# 24 h up to now only.
spl_spawn_share_hist() {
  local f now
  f="$(spool_asks_dir)/share.24h.tsv"; now="$(spl_spawn_share_now)"
  [[ -s "$f" ]] || { printf '[]'; return 0; }
  jq -R -s -c --argjson since "$((now - 86400))" --argjson now "$now" '[split("\n")[] | select(length > 0) | split("\t")
    | select(length == 6 and (.[0] | test("^[0-9]+$")))
    | {t: (.[0] | tonumber), phase: .[1], known: (.[2] | tonumber),
       refactor: (.[3] | tonumber), bug: (.[4] | tonumber), feature: (.[5] | tonumber)}
    | select(.t > $since and .t <= $now)]' "$f"
}

# The refactor floor (SPL-9837) as JSON {enabled, pct, now, under}: the cnf's
# setting, the last 24 h share of refactor in the samples of HIST_FILE (default
# the samples file, no live read; null without samples) and whether it is under
# the floor. On only when the setting says so: no file, no key, an unreadable
# file, an enabled that is no true or false, or a pct that is no whole 0..100
# is one WARN and off, never a guess.
spl_spawn_share_floor() {  # [HIST_FILE]
  local cnf="${SPAWN_PLACE_CNF:-$APP_PATH/csi-spl-cnf/csi-spl/all.env.yaml}" on="" pct="" env="${SPAWN_SHARE_REFACTOR_FLOOR_PCT:-}"
  [[ ! -r "$cnf" ]] || read -r on pct < <(yq -r '.env.box.spawn_share.refactor_floor | [.enabled, .pct] | map(tostring) | join(" ")' "$cnf" 2>/dev/null)
  [[ -z "$env" ]] || on=true pct="$env"
  if [[ "$on" != true && "$on" != false ]]; then
    do_log "WARN the refactor floor has no enabled: true or false in ${cnf##*/} (env.box.spawn_share.refactor_floor), or it cannot be read: off (SPL-9837)" >&2; on=false pct=0
  fi
  [[ "$pct" =~ ^(0|[1-9][0-9]?|100)$ ]] || { do_log "WARN the refactor floor '$pct' is not a whole % 0..100: off (SPL-9837)" >&2; pct=0; }
  jq -c --arg on "$on" --argjson p "$pct" '(map(.known) | add // 0) as $k
    | {enabled: ($on == "true" and $p > 0), pct: $p, now: (if $k > 0 then (map(.refactor) | add) * 100 / $k | floor else null end)}
    | .under = (.enabled and .now != null and .now < .pct)' < <(if [[ -n "${1:-}" ]]; then cat "$1"; else spl_spawn_share_hist; fi)
}

# Appends the share in FILE to the 24 h samples when the last sample is
# SPAWN_SHARE_SAMPLE_MIN old or more and the share has lanes with a class;
# keeps the last 24 h. A sample that cannot be written is skipped.
spl_spawn_share_sample() {  # SHARE_FILE
  local f now line
  spl_spawn_share_sample_due || return 0
  f="$(spool_asks_dir)/share.24h.tsv" || return 0
  now="$(spl_spawn_share_now)"
  line="$(jq -r --arg t "$now" 'select(.known > 0)
    | [$t, .phase, .known, .by.refactor.n, .by.bug.n, .by.feature.n] | map(tostring) | join("\t")' "$1" 2>/dev/null)"
  [[ -n "$line" ]] || return 0
  if { awk -F'\t' -v s="$((now - 86400))" '$1 ~ /^[0-9]+$/ && $1 > s' "$f" 2>/dev/null; printf '%s\n' "$line"; } >"$f.$$"; then
    mv -f "$f.$$" "$f"
  else rm -f "$f.$$"; fi
  return 0
}

# 0 when the last 24 h sample is SPAWN_SHARE_SAMPLE_MIN old or more (or none).
spl_spawn_share_sample_due() {
  local last
  last="$(tail -1 "$(spool_asks_dir)/share.24h.tsv" 2>/dev/null | cut -f1)"; [[ "$last" =~ ^[0-9]+$ ]] || last=0
  (( $(spl_spawn_share_now) - last >= ${SPAWN_SHARE_SAMPLE_MIN:-10} * 60 ))
}

# The share from the input files in DIR (lanes, asks, briefs, log .json; the
# 24 h samples hist.json, read here when absent; the review seats seats.json
# and the queued briefs' titles titles.json, {} when absent).
# A lane's class: the class of the ask that placed it, else its brief's. The
# ask is the newest "placed: <ID>@<box>" row of the id, and it is dropped when
# it placed an earlier lane of a reused id: its queued brief's title
# (titles.json, by ask id) and the lane's hub scope are both known and their
# first 80 characters differ (SPL-6993). A
# lane placed by a review seat (that ask is on the review-seat GO and the id is
# a key of seats.json, SPL-6221) takes its
# brief's class first: its own brief on this box, else the queued brief its
# ask names, else the ask's class (feature, as queued). seats.json holds a week
# of ids, so an older seat of a reused id says nothing (SPL-9837).
# A lane that finishes work has fin true and counts in no share (SPL-9837): its
# ask's slug is a LAND row or a review seat (spl_spawn_place_review_row_jq; a
# panel seat only on the review-seat GO), or its title says LAND.
# A bypass log line's ask is looked up in an index of the asks built once,
# keyed by the id's tojson (a null id is a key too, as == matches it), the
# first row kept (perf round 23 row 02): no scan of the asks per log line.
# The times are UTC ISO strings, compared as such; a row with no time stays.
spl_spawn_share_jq() {  # DIR
  local phase bands hours="${SPAWN_SHARE_BYPASS_HOURS:-24}" since
  since="$(date -u -d "@$(($(spl_spawn_share_now) - hours * 3600))" +%FT%TZ)"
  read -r phase bands < <(spl_spawn_share_phase)
  [[ -s "$1/hist.json" ]] || spl_spawn_share_hist >"$1/hist.json" || printf '[]' >"$1/hist.json"
  [[ -s "$1/seats.json" ]] || printf '{}' >"$1/seats.json"
  [[ -s "$1/titles.json" ]] || printf '{}' >"$1/titles.json"
  declare -F spl_spawn_place_review_row_jq >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-spawn-place.func.sh"
  declare -F spl_spawn_q_review_seat_go >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-spawn-enqueue.func.sh"
  jq -e -c -n --arg go "$SPL_SPAWN_REVIEW_SEAT_GO" --argjson floor "$(spl_spawn_share_floor "$1/hist.json")" --slurpfile lanes "$1/lanes.json" --slurpfile asks "$1/asks.json" --argjson bands "$bands" \
    --arg phase "$phase" --argjson owner "$SPL_SPAWN_BANDS" --slurpfile hist "$1/hist.json" \
    --slurpfile briefs "$1/briefs.json" --slurpfile log "$1/log.json" --slurpfile seats "$1/seats.json" \
    --slurpfile titles "$1/titles.json" --arg held "$(spl_spawn_share_held)" --arg since "$since" --argjson hours "$hours" "$(spl_spawn_place_review_row_jq)"'
    def fins: landrow or (seatrow and (rslug | test("-panel-seat") | not));
    def goseat: seatrow and .flag == "bypass" and .flag_msg == $go;
    def cls: if . == "ci" then "bug" else . end;
    def verdict($none; $p; $b): if $none then "no data" elif $p < $b[0] then "UNDER" elif $p > $b[1] then "OVER" else "ok" end;
    $lanes[0] as $lanes | $asks[0] as $asks | $briefs[0] as $briefs | $log[0] as $log | $hist[0] as $hist
    | $seats[0] as $seats | $titles[0] as $titles
    | ($hist | map(.known) | add // 0) as $hk
    | {samples: ($hist | length), by: ($owner | with_entries(.key as $c | .value as $b
        | (if $hk > 0 then (($hist | map(.[$c]) | add) * 100 / $hk | floor) else null end) as $p
        | .value = {pct: $p, lo: $b[0], hi: $b[1], verdict: verdict($hk == 0; $p; $b)}))} as $h24
    | ([$asks.asks[] | select(.state == "done" and ((.reason // "") | test("^placed: ")))]
      | sort_by(.updated_at // "")
      | map({key: (.reason | sub("^placed: "; "") | split(" ")[0]), value: {c: (.class // "" | if . == "" then null else cls end), f: fins, g: goseat, t: ($titles[.ask_id // ""] // "")}})
      | from_entries) as $placedrow
    | [$lanes[] | (.agent_id + "@" + .agent_box) as $id | (.scope // "") as $scope
       | ($placedrow[$id] | if . == null or (.t != "" and $scope != "" and .t[0:80] != $scope[0:80]) then null else . end) as $r | $r.c as $p
       | ($r.g and ($seats | has($id))) as $seat
       | (if $seat then $briefs[$id] // $seats[$id] // $p else $p // $briefs[$id] end) as $c
       | {id: $id, class: ($c // "" | cls | if . == "" then "unknown" else . end)}
         + (if $r.f or $seat or ($scope | test("^(Lane brief: +LAND( |$)|LAND SPL-)")) then {fin: true} else {} end)] as $all
    | [$all[] | select(.fin | not)] as $l
    | ([$l[] | select(.class != "unknown")] | length) as $known
    | {phase: $phase, known: $known, unknown: ([$l[] | select(.class == "unknown")] | length), finishing: (($all | length) - ($l | length)), floor: $floor, lanes: $all, h24: $h24,
       by: ($bands | with_entries(.key as $c | .value as $b
            | ([$l[] | select(.class == $c)] | length) as $n
            | (if $known > 0 then ($n * 100 / $known | floor) else 0 end) as $p
            | .value = {n: $n, pct: $p, lo: $b[0], hi: $b[1], verdict: verdict($known == 0; $p; $b),
                capped: ($phase == "night" and $c != "feature" and ($h24.by[$c].pct // -1) >= $h24.by[$c].hi)})),
       bypasses: ((reduce $asks.asks[] as $r ({}; ($r.ask_id | tojson) as $k | if has($k) then . else .[$k] = $r end)) as $ix
                  | [$asks.asks[] | select((.flag // "") == "bypass")
                   | {ask: .ask_id, msg: .flag_msg, by: .flag_by, at: .flag_at, state: .state,
                      lane: (if .state == "done" then (.reason // "" | sub("^placed: "; "")) else "" end), summary: .summary}]
                  + [$log[] | $ix[.ask | tojson] as $h
                     | select(($h.flag // "") != "bypass")
                     | if $h then . + {state: $h.state, lane: (if $h.state == "done" then ($h.reason // "" | sub("^placed: "; "")) else "" end)} else . end]
                  | sort_by(.at))}
    | if $held == "" then . else .by.refactor.held = $held end
    | . + {bypass_total: (.bypasses | length), bypass_hours: $hours}
    | .bypasses |= map(select((.at // "") == "" or .at >= $since))'
}

# The live lanes of the fleet map as a JSON array ({agent_id, agent_box,
# scope}: the scope is the hub row's, its brief's title, "" when absent),
# by the lane map's own recent rule (spl_lane_table_recent, SPL-2836): a row
# 0..LANE_RECENT_S (2 h) old, a live role seat (no Class: brief, so it only
# adds to unknown), or a row with no age while the input's .hub is not ok (a
# missing .hub reads as not ok). Hub rows nobody refreshed for days and
# leftover local worktrees are not live lanes.
spl_spawn_share_lanes() {
  local out
  declare -F spl_is_role_seat >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/spool-env.inc.sh"
  if [[ -n "${SPAWN_SHARE_LANES_CMD:-}" ]]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    out="$($SPAWN_SHARE_LANES_CMD 2>/dev/null)"
  else
    out="$(LANE_FORMAT=json LANE_ALL=1 timeout "${SPAWN_SHARE_TIMEOUT:-90}" bash "$PROJ_PATH/run" -a do_spl_lane_map 2>/dev/null | grep -E '^\{' | tail -1)"
  fi
  jq -e -c --argjson max "${LANE_RECENT_S:-7200}" --arg seat "^${SPL_ROLE_SEAT_RX}$" '
    (.hub // "") as $h
    | [.lanes[] | select(.state == "live" and (.agent_id // "") != "")
       | select((.agent_id | test($seat)) or (.age_s >= 0 and .age_s < $max) or (.age_s < 0 and $h != "ok"))
       | {agent_id, agent_box, scope: (.scope // "")}]' <<<"$out" 2>/dev/null
}

# {"<ID>@<box>": "<class>"} from the `Class:` line of the briefs on this box.
# One pass (perf round 16 row 02, SPL-5867): one grep reads every brief (-m1
# counts per file, -H names it) and one jq builds the map, in place of a
# grep | sed | tr and a jq per lane. A missing or empty brief gives no key.
spl_spawn_share_briefs() {  # LANES
  local id
  local -a briefs=()
  while IFS= read -r id; do
    [[ -n "$id" ]] && briefs+=("$SPOOL_ROOT/$id/lifetime/brief.md")
  done < <(jq -r --arg b "$ASKS_BOX" '.[] | select(.agent_box == $b) | .agent_id' <<<"$1")
  ((${#briefs[@]})) || { printf '{}'; return 0; }
  { grep -m1 -oiHE '^Class: *(ci|refactor|bug|feature)\b' "${briefs[@]}" 2>/dev/null || :; } |
    jq -R -s -c -j --arg b "$ASKS_BOX" '[split("\n")[] | capture("/(?<id>[^/]+)/lifetime/brief\\.md:class: *(?<c>[a-z]+)$"; "i")
      | {key: "\(.id)@\($b)", value: (.c | ascii_downcase)}] | from_entries'
}

# {"<ID>@<box>": "<class>" | null} for each lane an R7 review seat placed: an
# ask flagged bypass on the review-seat GO (spl_spawn_q_review_seat_go). The
# enqueue queues such a seat as a feature (SPL-5638), so the ask's class says
# nothing of the seat's work (SPL-6221). The value is the `Class:` line of the
# queued brief its placement slug names (spl_spawn_place_brief's four paths in
# this box's dispatch/briefs: the holder's box, where the seat briefs are
# written), null when there is none or the slug holds a / or .. (it is never
# read: a path out of dispatch/briefs). A seat id placed twice keeps its last
# class. Reads the hub's asks list in ASKS_FILE.
# One pass (perf round 23 row 01, SPL-6910): per seat only builtins (the
# hand-pin cut of spl_spawn_place_slug, the paths tested with [[ -s ]]), then
# one grep over every brief found and one jq that builds the map, in place of
# a $(spl_spawn_place_brief), a grep | sed | tr and a jq per seat.
spl_spawn_share_seats() {  # ASKS_FILE
  local id place msg f d="${SPAWN_PLACE_BRIEF_DIR:-$SPOOL_ROOT/dispatch/briefs}" pairs=''
  local -a briefs=()
  local -A seen=()
  declare -F spl_spawn_q_review_seat_go >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-spawn-enqueue.func.sh"
  while IFS=$'\t' read -r id place msg; do
    spl_spawn_q_review_seat_go "$place" "$msg" || continue
    spl_spawn_share_slug_brief "$d" "$place"; f="$REPLY"
    [[ -n "$f" && -z "${seen[$f]:-}" ]] && { seen[$f]=1; briefs+=("$f"); }
    pairs+="$id"$'\t'"$f"$'\n'
  done < <(jq -r --arg go "$SPL_SPAWN_REVIEW_SEAT_GO" '.asks[]? | select(.state == "done" and (.flag // "") == "bypass"
      and (.flag_msg // "") == $go and ((.reason // "") | test("^placed: ")))
    | [(.reason | sub("^placed: "; "") | split(" ")[0]), (.placement // ""), .flag_msg] | @tsv' "$1" 2>/dev/null)
  [[ -n "$pairs" ]] || { printf '{}'; return 0; }
  { ((${#briefs[@]} == 0)) || grep -m1 -oiHE '^Class: *(ci|refactor|bug|feature)\b' "${briefs[@]}" 2>/dev/null || :; } |
    jq -R -s -c -j --rawfile p <(printf '%s' "$pairs") '
      ([split("\n")[] | capture("^(?<f>.*):class: *(?<c>[a-z]+)$"; "i") | {key: .f, value: (.c | ascii_downcase)}]
        | from_entries) as $cls
      | [$p | split("\n")[] | select(length > 0) | split("\t")
         | {key: .[0], value: (if (.[1] // "") == "" then null else ($cls[.[1]] // null) end)}] | from_entries'
}

# REPLY = the queued brief a placement (<vendor>:<slug>) names in DIR, by
# spl_spawn_place_brief's four paths, or "" when there is none or the slug
# holds a / or .. (a slug is one file name in dispatch/briefs: one with a / or
# .. would read outside it, R7 W1). Builtins only: it runs once per row.
spl_spawn_share_slug_brief() {  # DIR PLACEMENT
  local s="${2#*:}" c f
  REPLY=""
  [[ -n "$s" && "$s" != */* && "$s" != *..* ]] || return 0
  declare -F spl_spawn_place_pin_r >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-spawn-place.func.sh"
  spl_spawn_place_pin_r "$s"; c="$PIN_SLUG" REPLY=""
  for f in "$1/$s.md" "$1/c001-$s.md" "$1/$c.md" "$1/c001-$c.md"; do
    [[ -s "$f" ]] && { REPLY="$f"; return 0; }
  done
}

# {"<ask id>": "<title>"} for the newest "placed: <ID>@<box>" row of each
# lane in LANES_FILE (spl_spawn_share_lanes): the first `# ` heading of the
# queued brief its placement names in this box's dispatch/briefs (the holder's
# box, where every queued brief is written), cut as the spawn cuts the lane's
# scope (spawn-core.inc.sh: no `#`s, no `Brief:`). An ask with no brief here,
# or a brief with no heading, gives no key: its row then counts as before.
# Why (SPL-6993, spec 166 row B9): agent ids are reused, and the hub keeps a
# week of "placed:" rows; on 2026-12-01 c-234 on another box, a hand-placed feature seat,
# read as the refactor row dfbc8309 that placed an earlier c-234 of that box on 11-28,
# and the refactor workday hold paused it. The lane's own brief is on its own
# box only; its hub scope (the title of the brief it was spawned with) is
# read on every box. One jq, one grep, one jq; builtins per row.
spl_spawn_share_titles() {  # ASKS_FILE LANES_FILE
  local ask place f d="${SPAWN_PLACE_BRIEF_DIR:-$SPOOL_ROOT/dispatch/briefs}" pairs=''
  local -a briefs=()
  local -A seen=()
  while IFS=$'\t' read -r ask place; do
    spl_spawn_share_slug_brief "$d" "$place"; f="$REPLY"
    [[ -n "$f" ]] || continue
    [[ -n "${seen[$f]:-}" ]] || { seen[$f]=1; briefs+=("$f"); }
    pairs+="$ask"$'\t'"$f"$'\n'
  done < <(jq -r --slurpfile l "$2" '($l[0] | map(.agent_id + "@" + .agent_box) | map({(.): 1}) | add // {}) as $live
    | [.asks[]? | select(.state == "done" and ((.reason // "") | test("^placed: ")))
       | . + {lane: (.reason | sub("^placed: "; "") | split(" ")[0])} | select($live[.lane])]
    | sort_by(.updated_at // "") | group_by(.lane)[] | last
    | select((.ask_id // "") != "") | [.ask_id, (.placement // "")] | @tsv' "$1" 2>/dev/null)
  [[ -n "$pairs" ]] || { printf '{}'; return 0; }
  { grep -m1 -HE '^#+ ' "${briefs[@]}" 2>/dev/null || :; } |
    jq -R -s -c -j --rawfile p <(printf '%s' "$pairs") '
      ([split("\n")[] | capture("^(?<f>[^:]+):#+ +(?<t>.*)$") | {key: .f, value: (.t | sub("^Brief: *"; "") | gsub("[\t\r]"; " "))}]
        | from_entries) as $t
      | [$p | split("\n")[] | select(length > 0) | split("\t") | select($t[.[1]]) | {key: .[0], value: $t[.[1]]}] | from_entries'
}

# The local bypass log (it outlives the hub's week of closed rows) as JSON.
spl_spawn_share_bypass_log() {
  local f
  f="$(spool_asks_dir)/bypass.tsv"
  [[ -s "$f" ]] || { printf '[]'; return 0; }
  jq -R -s -c '[split("\n")[] | select(length > 0) | split("\t")
    | {at: .[0], ask: .[1], msg: .[2], by: .[3], state: "logged", lane: "", summary: (.[4] // "")}]' "$f"
}

# Record a bypass in the local log: AT ASK MSG BY SUMMARY.
spl_spawn_share_bypass_record() {
  local d
  d="$(spool_asks_dir)" || return 1
  printf '%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "$(tr '\t\n' '  ' <<<"$5" | cut -c1-200)" >>"$d/bypass.tsv"
}

# floorsay: the refactor floor in words, for both reports.
SPL_SPAWN_SHARE_FLOOR_JQ='def floorsay: if .enabled then "\(.pct)% of the last 24 h, now \(if .now == null then "no data" else "\(.now)%" end)\(if .under then ": a refactor row goes first in its priority" else "" end)" else "off" end; '

# One line for the queue view and the logs.
spl_spawn_share_line() {  # SHARE
  jq -r "$SPL_SPAWN_SHARE_FLOOR_JQ"'"share of \(.known) known live lanes (\(.unknown) unknown, left out): "
    + ([.by | to_entries[] | "\(.key) \(.value.n) \(.value.pct)% (band \(.value.lo)-\(if .value.hi >= 100 then "" else "\(.value.hi)" end)%: \(.value.verdict)\(if .value.capped then ", 24 h top reached" else "" end)\(if .value.held then ", held: \(.value.held)" else "" end))"] | join(", "))
    + "; \(.bypass_total // (.bypasses | length)) bypass(es)"
    + (if .phase then "; phase \(.phase); last 24 h (\(.h24.samples) sample(s)): "
         + ([.h24.by | to_entries[] | "\(.key) \(if .value.pct == null then "-" else "\(.value.pct)%" end) (band \(.value.lo)-\(if .value.hi >= 100 then "" else "\(.value.hi)" end)%: \(.value.verdict))"] | join(", "))
       else "" end)
    + (if .finishing then "; \(.finishing) landing or review lane(s) not counted" else "" end)
    + (if .floor then "; refactor floor \(.floor | floorsay)" else "" end)' <<<"$1"
}

# The owner's report, markdown (how-to-post.md: no fence).
spl_spawn_share_md() {  # SHARE
  jq -r "$SPL_SPAWN_SHARE_FLOOR_JQ"'
    def band: "\(.lo)-\(if .hi >= 100 then "" else "\(.hi)" end)%";
    "**Work share of the live lanes** (\(.known) with a class, \(.unknown) placed before the class existed, left out; phase **\(.phase // "day")**\(if .phase == "unknown" then " (unread: the day bands)" else ", its bands" end); rule: fleet-rules-index.md, owner msg 8cb6cc7d, spec 166); \(.bypass_total) bypass(es) of all time\n",
    "| class | live lanes | share | band | verdict |", "|---|---|---|---|---|",
    (.by | to_entries[] | "| \(.key) | \(.value.n) | \(.value.pct)% | \(.value | band) | \(.value.verdict)\(if .value.capped then ", 24 h top reached: not preferred tonight" else "" end)\(if .value.held then ", held: \(.value.held)" else "" end) |"),
    "",
    (if .h24 then "**Last 24 h** (\(.h24.samples) sample(s) of the live share, against the owner'"'"'s 24 h bands):\n",
      "| class | 24 h share | band | verdict |", "|---|---|---|---|",
      (.h24.by | to_entries[] | "| \(.key) | \(if .value.pct == null then "-" else "\(.value.pct)%" end) | \(.value | band) | \(.value.verdict) |"), ""
     else empty end),
    (if .floor then "**Refactor floor:** \(.floor | floorsay). **Not counted:** \(.finishing) landing or review lane(s), they finish work (SPL-9837).", "" else empty end),
    (if .unknown == 0 then "**No class:** none." else "**No class** (placed before the class existed, or outside the queue: an unrecorded placement once the old lanes are gone): \([.lanes[] | select(.class == "unknown" and (.fin | not)) | .id] | join(", "))." end),
    "",
    "\(.bypass_total) of all time; more: SPAWN_SHARE_BYPASS_HOURS=<hours>" as $of
    | (if .bypass_total == 0 then "**Bypasses:** none recorded."
     elif (.bypasses | length) == 0 then "**Bypasses:** none in the last \(.bypass_hours) h (\($of))."
     else "**Bypasses** of the last \(.bypass_hours) h (\(.bypasses | length) of \($of)): a feature placed outside the bands, only on the owner'"'"'s explicit ask:\n",
          "| owner msg | ask | lane | set by | when |", "|---|---|---|---|---|",
          (.bypasses[] | "| \(.msg[0:8]) | \(.ask[0:8]) | \(if .lane == "" then .state else .lane end) | \(.by) | \(.at) |")
     end)' <<<"$1"
}

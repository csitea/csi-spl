#!/bin/bash
#------------------------------------------------------------------------------
# @description Tell this box's orchestrator when the box is outside its load range
# @description (SPL-9732, spec 157 4.19.10 J13), from the lines the placer writes
# @description each round (SPL-10179); it measures no load and stops nothing. Causes:
# @description low (15 min under the low mark, with room and a row it may run), high
# @description (15 min over the upper mark), dead (no round for 10 min). One line
# @description each, again after 60 min, one when it is over. Run by the cron script
# @description fleet-stopped-alarm-cron.sh. Off by default: env.box.intake load_alarm.
# @param LOAD_ALARM_CGROUP (optional, tests) - where the lanes' scopes are, default /sys/fs/cgroup/user.slice
# @param LOAD_ALARM_NOW (optional, tests) - the clock, epoch seconds
# @param DRY_RUN (optional) - 1 (default) prints the line; 0 sends it
# @example DRY_RUN=0 ./run -a do_spl_box_load_alarm
#------------------------------------------------------------------------------
do_spl_box_load_alarm() {
  BLA_DRY="${DRY_RUN:-1}" BLA_NOW="${LOAD_ALARM_NOW:-$(date +%s)}"
  spl_asks_init || return 1
  [[ " $(spl_spawn_place_own_runs load_alarm) " == *" $ASKS_BOX "* ]] || { do_log "INFO the load alarm is off on $ASKS_BOX (env.box.intake load_alarm)"; return 0; }
  [[ " $(spl_spawn_place_own_runs reasons) " == *" $ASKS_BOX "* ]] || { do_log "WARN the load alarm reads the lines of env.box.intake reasons, and reasons is off on $ASKS_BOX: no verdict"; return 0; }
  BLA_STATE="$SPOOL_ROOT/dispatch/load-alarm.state"
  ( flock -n 8 || { do_log "INFO another run of the load alarm is going: skipped"; exit 0; }
    spl_bla_judge ) 8>>"$BLA_STATE.lock"
}

# The rounds of this box -> "<last round> <last with a load> <load> <low mark>
# <upper mark> <low since> <high since>\t<first row that may run>"; 0 = none. In
# the file's order, so a clock set back, like a gap, starts a count anew.
spl_bla_rounds() {  # NO_CLAUDE
  local f="$SPOOL_ROOT/dispatch/intake-rounds.tsv"
  cat "$f.1" "$f" 2>/dev/null | tail -c 3000000 | awk -F'\t' -v box="$ASKS_BOX" -v nc="$1" '
    function ep(s,  y, m) {
      y = substr(s, 1, 4) + 0; m = substr(s, 6, 2) + 0; if (m < 3) { y--; m += 12 }
      return (365 * y + int(y / 4) - int(y / 100) + int(y / 400) + int((153 * m - 457) / 5) + substr(s, 9, 2) - 719469) * 86400 + substr(s, 12, 2) * 3600 + substr(s, 15, 2) * 60 + substr(s, 18, 2)
    }
    function may(why) {  # no test refused the row: its turn, its order or its start did
      return why ~ /^(the round ended before its turn|tried, and the hub or its launcher|PRIO-01 first: |priority barrier: |it waits for .*, where a pinned row|no room: )/ ||
        index(why, "its start failed on " box " ") == 1
    }
    function done() {
      if (!t) return
      last = t
      if (load != "?") {
        if (t < known || t - known > 600) ls = hs = 0
        known = t; l = load; a = lo; b = hi
        if (l + 0 < a + 0 && room == "yes" && row != "" && ended !~ /agent windows [0-9]+ >= the ceiling/) { if (!ls) ls = t; lrow = row } else ls = 0
        if (l + 0 > b + 0) { if (!hs) hs = t } else hs = 0
      }
      t = 0
    }
    $3 != box { next }
    $2 == "ROUND" && NF == 12 { done(); t = ep($1); load = $4; lo = $5; hi = $6; room = $9; ended = $12; row = "" }
    $2 == "ROW" && NF == 7 && row == "" && may($7) && !(nc && $6 ~ /^claude:/) { row = $6 " (priority " $5 ", ask " substr($4, 1, 8) "): " $7 }
    END { done(); printf "%d %d %s %s %s %d %d\t%s\n", last, known, l == "" ? "?" : l, a == "" ? "?" : a, b == "" ? "?" : b, ls, hs, lrow }'
}

# 0 when the login check, at most 15 min old, says this box's claude login is out.
spl_bla_login_out() {
  local dir at="" v=""
  dir="$(spl_claude_login_state_dir 2>/dev/null)" && { read -r at v _ <"$dir/probe"; } 2>/dev/null || return 1
  [[ "$at" =~ ^[0-9]+$ && -n "$v" && "$v" != ok ]] && (( BLA_NOW - at <= 900 ))
}

# The state file: "<cause> <since> <told> <open>" per cause; "seen <first> <last>",
# this program's runs with no break; "login <when it was last seen out>".
spl_bla_judge() {
  local last known load lo hi ls hs row k a b c nc=0 first=0 prev=0 out=0 num low="" high="" dead=""
  local -A ST=()
  while read -r k a b c; do
    case "$k" in seen) first="$a" prev="$b" ;; login) out="$a" ;; low|high|dead) ST[$k]="$a $b $c" ;; esac
  done < <(grep -xE '[a-z]+( [0-9]+){1,3}' "$BLA_STATE" 2>/dev/null)
  (( BLA_NOW >= prev && BLA_NOW - prev <= 900 )) || first="$BLA_NOW"
  ! spl_bla_login_out || { nc=1; out="$BLA_NOW"; }
  IFS=$'\t' read -r k row < <(spl_bla_rounds "$nc")
  read -r last known load lo hi ls hs <<<"$k"
  num="load5 $load% of its cores, marks $lo..$hi%"
  # neither: the machine was off until now, so an old round says nothing
  if (( BLA_NOW - last < 600 )); then dead=0; elif (( BLA_NOW - first >= 600 )); then dead=1; fi
  if (( BLA_NOW - known < 600 )); then
    (( ls == 0 || ls >= out )) || ls="$out"
    low="$(spl_bla_holds "$ls" "$known")" high="$(spl_bla_holds "$hs" "$known")"
    [[ "$nc$low" != 10 ]] || low=""  # the login is out: not over, and not told
  fi
  spl_bla_lanes "$hs"
  spl_bla_tell dead "$dead" "$(( last > first ? last : first ))" "$BLA_NOW" "has had no round of the placer for {MIN} min: nothing starts here. See spawn-place/cron.out" "$num"
  spl_bla_tell low "$low" "$ls" "$known" "is under its low mark for {MIN} min and has room: $num. The first job it may run, and why it did not start: $row" "$num"
  spl_bla_tell high "$high" "$hs" "$known" "is over its upper mark for {MIN} min: $num. The heaviest lanes, in cores: $REPLY. Nothing was stopped: the CPU guard does that" "$num"
  [[ "$BLA_DRY" == 0 ]] || return 0
  { echo "seen $first $BLA_NOW"; echo "login $out"; for k in "${!ST[@]}"; do echo "$k ${ST[$k]}"; done; } >"$BLA_STATE.$$" && mv -f "$BLA_STATE.$$" "$BLA_STATE"
}

# 1 = since SINCE for long enough, 0 = not at all, "" = not long enough to say.
spl_bla_holds() {  # SINCE UNTIL
  if (( $1 == 0 )); then echo 0; elif (( $2 - $1 >= 900 )); then echo 1; fi
}

# Tell CAUSE once, again after the gap, and once when it is over; a line that
# was not delivered is not noted, so the next run sends it.
spl_bla_tell() {  # CAUSE HOLDS SINCE UNTIL TEXT NUMBERS
  local since told open
  read -r since told open <<<"${ST[$1]:-0 0 0}"
  if [[ "$2" == 1 ]]; then
    (( open == 1 && since < $3 )) || since="$3"
    if (( BLA_NOW - told >= 3600 || told > BLA_NOW )); then
      spl_bla_send "$ASKS_BOX ${5/"{MIN}"/$(( ($4 - since) / 60 ))}" && told="$BLA_NOW" open=1
    fi
  elif [[ "$2" == 0 ]] && (( open == 1 )); then
    ! spl_bla_send "the alarm '$1' of $ASKS_BOX is over after $(( (BLA_NOW - since) / 60 )) min: $6" || open=0
  fi
  ST[$1]="$since $told $open"
}

# To the box's own orchestrator seat, or the one that stands in (lease.conf
# LEASE_ORCH); a seat that rotates finds the line in its inbox.
spl_bla_send() {  # TEXT
  local to
  to="$(spl_role_seat 1)" || return 1
  [[ "$BLA_DRY" == 0 ]] || { do_log "INFO dry run, would send $to: BOX LOAD: $1 (SPL-9732)"; return 1; }
  spl_spawn_q_send "$to" "$to" note box-load "BOX LOAD: $1 (SPL-9732)" && do_log "INFO told $to: $1"
}

# REPLY = the three lanes that used the most CPU since the run before this one,
# from the kernel's count per lane scope (lane-mem-scope.sh). Kept only while
# the box is over its upper mark (SINCE > 0).
spl_bla_lanes() {  # SINCE
  local f="$BLA_STATE.lanes" new
  REPLY="not known"
  (( $1 > 0 )) || { [[ "$BLA_DRY" != 0 ]] || rm -f "$f"; return 0; }
  new="$(echo "at $BLA_NOW"; find "${LOAD_ALARM_CGROUP:-/sys/fs/cgroup/user.slice}" -path '*/spl-lane-*.scope/cpu.stat' -exec awk '
    $1 == "usage_usec" && match(FILENAME, /spl-lane-[a-z]-[0-9]+-[0-9]+/) { id = substr(FILENAME, RSTART + 9, RLENGTH - 9); if (id !~ /^.-00[1-3]-/) print id, $2 }' {} + 2>/dev/null)"
  REPLY="$(awk 'NR == FNR { old[$1] = $2; next } $1 == "at" { dt = $2 - old["at"]; next }
    ($1 in old) && dt > 0 && dt <= 900 && $2 > old[$1] { i = $1; sub(/-[0-9]+$/, "", i); u[i] += ($2 - old[$1]) / 1000000 / dt } END { for (i in u) printf "%s %.1f\n", i, u[i] }' \
    <(cat "$f" 2>/dev/null) - <<<"$new" | sort -k2,2nr | head -3 | paste -sd, | sed 's/,/, /g')"
  REPLY="${REPLY:-not known}"
  [[ "$BLA_DRY" != 0 ]] || printf '%s\n' "$new" >"$f"
}

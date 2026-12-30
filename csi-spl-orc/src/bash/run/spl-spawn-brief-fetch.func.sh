#!/bin/bash
# A queued row's brief from the hub (SPL-8520, the hub half of SPL-8503).
#
# do_spl_spawn_enqueue queues a SPAWN_PLACE ask with its brief's Issue: key
# and the brief itself, put as a hub blob (`spool ask queue --issue SPL-n
# --brief <file>`, rdb 0406: the row's brief_sha). The hub lets ANY box of the
# fleet read that blob while an ask names it. The placer moves between boxes
# about every 30 min, and before this every placer not on the enqueuing box
# was blind to the row's brief (measured on deb, n=47: all 47 queued rows had
# writer_box=sat and none of their briefs was in deb's briefs dir): it held
# them (spl_spawn_place_away_hold) and the PRIO-01 exemption could not read
# them. spl_spawn_brief_fetch runs at the start of a placer tick and copies
# each missing brief into this box's briefs dir, so every existing read
# (spl_spawn_place_brief_r) finds it. SPAWN_BRIEF_FETCH=0 turns it off.
#
# A BOX KEPT OUT OF A WORKSPACE HOLDS NONE OF ITS BRIEFS (SPL-9386). A box
# whose own limits list never_workspaces (SPL-8884, spl_box_limits) takes no
# lane of those workspaces, yet the fetch copied their briefs too, and a copy
# deleted by hand came back while the row was queued. On such a box a row is
# fetched only once its discussion's workspaces are read from the hub
# (spl_topic_workspaces, never the brief's text: reading it would bring it
# here) and none is listed; an unknown workspace is refused too. A refused row
# stays queued and holds here only (spl_spawn_place_away_hold), with no
# BRIEF-MISSING line. A box with no list reads its limits and asks no hub.
#
#------------------------------------------------------------------------------
# @description Every queued row's brief on this box is the one the hub holds
# @description (SPL-9986, queued-row-brief-blob.md section 2.2): fetches a missing
# @description one, replaces one that is not the row's brief_sha, and tells the
# @description dispatch holder once per row what it could not do. The cron row
# @description brief-fetch runs it every minute on every box; it acts only on a
# @description box that cnf env.box.brief_fetch.boxes names ("all" = every box).
# @param DRY_RUN (optional) - 1 (default) lists, also where it is off; 0 writes and sends
# @param BRIEF_FETCH_CNF (optional) - the cnf file, default <app>-cnf/<app>/all.env.yaml
# @param SPAWN_PLACE_BRIEF_DIR (optional) - the briefs dir, default <spool root>/dispatch/briefs
# @example ./run -a do_spl_spawn_brief_fetch
# @example DRY_RUN=0 ./run -a do_spl_spawn_brief_fetch
#------------------------------------------------------------------------------
do_spl_spawn_brief_fetch() {
  local dry="${DRY_RUN:-1}" rows on app="${PROJ_PATH##*/}"; app="${app%-orc}"
  local cnf="${BRIEF_FETCH_CNF:-$PROJ_PATH/../$app-cnf/$app/all.env.yaml}"
  [[ "$dry" == [01] ]] || { do_log "FATAL brief-fetch: DRY_RUN must be 0 or 1, got '$dry'"; return 1; }
  spl_asks_init || return 1
  [[ "$LANE_MODE" == hub ]] || { do_log "WARN brief-fetch: no fleet hub is configured on $ASKS_BOX: nothing fetched"; return 0; }
  on="$(yq -o=json -I=0 '.env.box.brief_fetch.boxes' "$cnf" 2>/dev/null | jq -r --arg b "$ASKS_BOX" 'if type == "array" then any(.[]; . == $b or . == "all") else error("list") end' 2>/dev/null)" ||
    { do_log "FATAL brief-fetch: env.box.brief_fetch.boxes is not a list in $cnf"; return 1; }
  [[ "$dry" == 1 || "$on" == true ]] || { do_log "INFO brief-fetch: off on $ASKS_BOX (cnf env.box.brief_fetch.boxes)"; return 0; }
  rows="$(spl_spawn_q_rows)" || { do_log "WARN brief-fetch: the hub did not answer the queue read: nothing fetched"; return 1; }
  declare -F spl_spawn_place_brief_r >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-place.func.sh"
  (( dry )) || spl_spawn_brief_fetch "$rows"
  spl_spawn_brief_refresh "$rows" "$dry"
}

# Each queued slug of ROWS, its newest row: the brief here is the hub's, or it
# is replaced, or a line goes to the holder. A slug with an acked row is left
# alone: its launch may be reading and writing the file.
spl_spawn_brief_refresh() {  # ROWS DRY
  local d="${SPAWN_PLACE_BRIEF_DIR:-$SPOOL_ROOT/dispatch/briefs}" id slug sha wb from row why
  local -a tell=()
  local -A skip=()
  while IFS=$'\t' read -r id why; do skip[$id]="$why"; done < <(spl_spawn_brief_skipped)
  while IFS=$'\x1f' read -r id slug sha wb from row; do
    [[ "$slug" =~ ^[a-z0-9][a-z0-9._-]{0,63}$ ]] || continue
    if [[ ! "$sha" =~ ^[0-9a-f]{64}$ ]]; then
      [[ "$wb" != "$ASKS_BOX" ]] || tell+=("$id nosha its brief $slug.md is not on the hub: queue the same ask again from $wb")
      continue
    fi
    spl_spawn_place_brief_r "$slug"
    if [[ -z "$REPLY" ]]; then
      if (( $2 )); then echo "WOULD ${skip[$id]+NOT }FETCH ${id:0:8} $slug.md (${sha:0:12})${skip[$id]+: ${skip[$id]}}"
      elif [[ -z "${skip[$id]-}" ]]; then tell+=("$id $sha its brief $slug.md is not on $ASKS_BOX and the hub blob ${sha:0:12} did not come")
      else
        why="${skip[$id]}"; spl_spawn_place_pin_r "$slug"
        [[ "$REPLY" != "$ASKS_BOX" || "$why" == *"not read from the hub yet"* ]] || tell+=("$id pin it is pinned to $ASKS_BOX, which may not hold its brief: $why")
      fi
      continue
    fi
    ! spl_spawn_brief_same "$REPLY" "$sha" || continue
    if [[ "$wb" == "$ASKS_BOX" || "$from" == "$ASKS_BOX" ]]; then
      tell+=("$id $sha its brief $slug.md on $ASKS_BOX, the box that wrote it, is not the hub's ${sha:0:12}: kept; queue the same ask again to send it")
    elif (( $2 )); then echo "WOULD REPLACE ${id:0:8} $slug.md (${sha:0:12})"
    elif spl_spawn_brief_refused "$row"; then
      tell+=("$id refused its brief here is not the hub's, and is not fetched: $REPLY")
    elif why="$(spl_spawn_brief_replace "$sha" "$d/$slug.md")"; then
      do_log "INFO brief-fetch: ask ${id:0:8}: $slug.md was not the row's brief: replaced by the hub's ${sha:0:12}, the old text is in $slug.md.old"
    else tell+=("$id $sha its brief $slug.md on $ASKS_BOX is not the hub's ${sha:0:12} and was not replaced: $why")
    fi
  done < <(jq -r '[.[]? | select((.placement // "") != "") | . + {s: (.placement | sub("^[^:]*:"; ""))}] | group_by(.s)[]
    | select(all(.[]; .state == "queued")) | max_by(.enqueued_at // "")
    | [.ask_id, .s, (.brief_sha // ""), (.writer_box // ""), (.from // "" | sub("^[^@]*@?"; "")), ({ask_id, topic, discussion} | tojson)] | join("\u001f")' <<<"$1" 2>/dev/null)
  spl_spawn_brief_tell "$2" "${tell[@]}"
}

# 0 = FILE is the brief SHA, or that brief plus the key lines a placer adds at
# its end (Issue:, Issue-Filed:, Ask-Topic:, and Workspace: SPL-10083). Without this a row whose launch
# failed would be replaced and written again on every run.
spl_spawn_brief_same() {  # FILE SHA
  local t h
  h="$(sha256sum <"$1")"; [[ "${h%% *}" != "$2" ]] || return 0
  t="$(<"$1")"
  while [[ "${t##*$'\n'}" =~ ^((Issue|Issue-Filed|Ask-Topic|Workspace):.*)?$ && "$t" == *$'\n'* ]]; do
    t="${t%$'\n'*}"
    [[ -n "${t##*$'\n'}" ]] || continue
    for h in "$(printf '%s\n' "$t" | sha256sum)" "$(printf '%s' "$t" | sha256sum)"; do [[ "${h%% *}" != "$2" ]] || return 0; done
  done
  return 1
}

# The hub's blob SHA in place of DEST, the old text kept as DEST.old. The swap
# waits for the placer's lock and is dropped when DEST changed since it was
# read: a launch writes into the brief. On failure prints why, returns 1.
spl_spawn_brief_replace() {  # SHA DEST
  local was new="${2%/*}/.${2##*/}.new" rc=0
  was="$(sha256sum "$2" 2>/dev/null)"; rm -f "$new"
  spl_spawn_brief_fetch_one "$1" "$new" || return 1
  ( flock -w "${BRIEF_FETCH_LOCK_S:-20}" 6 || { echo "the placer kept its lock"; exit 1; }
    [[ "$(sha256sum "$2" 2>/dev/null)" == "$was" ]] || { echo "it changed meanwhile"; exit 1; }
    [[ ! -e "$2" ]] || cp -f "$2" "$2.old" || { echo "the old text could not be kept"; exit 1; }
    mv -f "$new" "$2" ) 6>>"$(spool_asks_dir)/.place.lock" || rc=1
  rm -f "$new"
  return "$rc"
}

# The lines ("<ask_id> <key> <text>") to the dispatch holder, one note a run,
# each line once: <asks dir>/.brief-fetch.told holds "<ask_id> <key> <told>". A
# line is sent when two runs in a row see it, so a hub hiccup or a writer about
# to queue again sends none; a send that failed is tried again.
spl_spawn_brief_tell() {  # DRY [LINE...]
  local f l id key text t to body="" now="" old=""; f="$(spool_asks_dir)/.brief-fetch.told"
  local dry="$1"; shift
  if (( dry )); then (( $# == 0 )) || printf 'WOULD TELL %s\n' "$@"; return 0; fi
  [[ ! -r "$f" ]] || old=$'\n'"$(<"$f")"$'\n'
  for l in "$@"; do
    read -r id key text <<<"$l"; t=0
    if [[ "$old" == *$'\n'"$id $key 1"$'\n'* ]]; then t=1
    elif [[ "$old" == *$'\n'"$id $key 0"$'\n'* ]]; then t=new; body+="WARN ask ${id:0:8}: $text"$'\n'; fi
    now+="$id $key $t"$'\n'
  done
  if [[ -n "$body" ]]; then
    do_log "${body%$'\n'}"
    to="$(spl_spawn_place_dispatch)"
    if [[ -n "$to" && -n "${LEASE_ORCH:-}" ]] && spl_spawn_q_send "$LEASE_ORCH" "$to" note brief-fetch "**brief-fetch on $ASKS_BOX**"$'\n'"$body"; then now="${now// new$'\n'/ 1$'\n'}"
    else do_log "WARN brief-fetch: the lines above did not reach the dispatch holder (${to:-none}): tried again next run"; fi
  fi
  printf '%s' "${now// new$'\n'/ 0$'\n'}" >"$f.$$" && mv -f "$f.$$" "$f"
}

# spl_spawn_brief_fetch ROWS: for each queued or acked row of ROWS
# (spl_spawn_q_rows) with a placement and a brief_sha whose brief is not
# here, writes <briefs dir>/<slug>.md (mode 0660) from the hub blob once its
# sha256 is the row's brief_sha. A blob that does not come or does not match
# is one WARN line, and the row stays as it was (held as before). A row this
# box refuses (spl_spawn_brief_skip) writes nothing at all. Always 0.
spl_spawn_brief_fetch() {  # ROWS
  local d="${SPAWN_PLACE_BRIEF_DIR:-$SPOOL_ROOT/dispatch/briefs}" id slug sha wb row why never="" loaded=0 asked=0 t0=$SECONDS f
  local -A was=() tws=()
  local -a now=()
  f="$(spool_asks_dir)/.place.brief-skip"
  [[ "${SPAWN_BRIEF_FETCH:-1}" != 0 ]] || { rm -f "$f"; return 0; }
  while IFS=$'\x1f' read -r id slug sha wb row; do  # not a tab: IFS whitespace folds an empty writer_box
    [[ "$slug" =~ ^[a-z0-9][a-z0-9._-]{0,63}$ && "$sha" =~ ^[0-9a-f]{64}$ ]] || continue
    spl_spawn_place_brief_r "$slug"; [[ -z "$REPLY" ]] || continue
    if (( ! loaded )); then
      loaded=1; spl_spawn_brief_never_r; never="$REPLY"
      [[ -z "$never" ]] || spl_spawn_brief_skip_load "$f"
    fi
    [[ -z "$never" ]] || ! spl_spawn_brief_skip "$id" "$row" || continue
    if why="$(spl_spawn_brief_fetch_one "$sha" "$d/$slug.md")"; then
      do_log "INFO ask ${id:0:8}: its brief $slug.md came from the hub (blob ${sha:0:12}, queued on ${wb:-?})" >&2
    else
      do_log "WARN ask ${id:0:8}: its brief $slug.md is not here and the hub blob ${sha:0:12} did not come: $why" >&2
    fi
  done < <(jq -r '.[]? | select((.state == "queued" or .state == "acked") and (.placement // "") != "" and (.brief_sha // "") != "")
    | [.ask_id, (.placement | sub("^[^:]*:"; "")), .brief_sha, (.writer_box // ""), ({ask_id, topic, discussion} | tojson)] | join("\u001f")' <<<"$1" 2>/dev/null)
  if (( ${#now[@]} )); then printf '%s\n' "${now[@]}" >"$f.$$" && mv -f "$f.$$" "$f"; else rm -f "$f"; fi
  return 0
}

# REPLY = this box's never_workspaces, space separated; "" = it has none; "!"
# = its limits do not read or are bad (never read as no limit: as
# do_spl_box_pick, which then picks nothing). No hub call.
spl_spawn_brief_never_r() {
  local own app="${PROJ_PATH##*/}"; app="${app%-orc}"
  declare -F spl_box_limits >/dev/null || source "$PROJ_PATH/lib/bash/funcs/spl-box-limits.func.sh"
  REPLY="!"
  own="$(SPL_PRIVATE_WARN=0 spl_box_limits "${BOX_PICK_CNF:-$PROJ_PATH/../$app-cnf/$app/all.env.yaml}" 2>/dev/null)" || return 0
  REPLY="$(jq -r --arg b "$ASKS_BOX" '.[$b] // {} | if has("bad") then "!" else (.never_workspaces // [] | join(" ")) end' <<<"$own" 2>/dev/null)" || REPLY="!"
  return 0
}

# REPLY = the workspaces of ROW's discussion on the hub (its discussion, else
# its topic), space separated; "?" = unknown: no full topic id, the hub does
# not answer, or it names none. One hub call.
spl_spawn_brief_ws_r() {  # TOPIC
  local ws
  REPLY="?"
  [[ "$1" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]] || return 0
  declare -F spl_topic_workspaces >/dev/null || return 0
  ws="$(spl_topic_workspaces "$1" </dev/null 2>/dev/null)" && ws="$(xargs <<<"$ws")" && [[ -n "$ws" ]] || return 0
  REPLY="$ws"
}

# 0 = a box with the list NEVER (spl_spawn_brief_never_r) refuses the brief of
# a row whose workspaces are WS (spl_spawn_brief_ws_r; "-" = not read yet),
# REPLY = why, naming no slug and no workspace; 1 = it may come here.
spl_spawn_brief_refuses() {  # NEVER WS
  local w
  REPLY=""
  case "$1:$2" in
    :*) return 1 ;;
    !:*) REPLY="the limits of $ASKS_BOX do not read, so no workspace is cleared for it"; return 0 ;;
    *:-) REPLY="its workspace is not read from the hub yet, and $ASKS_BOX has a never_workspaces list"; return 0 ;;
    *:\?) REPLY="a lane whose workspace is unknown never runs on $ASKS_BOX (its never_workspaces)"; return 0 ;;
  esac
  for w in $2; do
    [[ " $1 " != *" $w "* ]] || { REPLY="its workspace never runs on $ASKS_BOX (its never_workspaces)"; return 0; }
  done
  return 1
}

# 0 = this box refuses the brief of ROW, REPLY = why: for a caller outside the
# tick, before it reads the hub's copy. At most one hub call, none without a
# list.
spl_spawn_brief_refused() {  # ROW
  local never
  spl_spawn_brief_never_r; never="$REPLY"
  [[ -n "$never" ]] || return 1
  REPLY="-"; [[ "$never" == "!" ]] || spl_spawn_brief_ws_r "$(spl_spawn_place_row_topic "$1")"
  spl_spawn_brief_refuses "$never" "$REPLY"
}

# The tick's judge of one row, in spl_spawn_brief_fetch's shell (never, was,
# tws, now, asked, t0): 0 = refused, no byte is fetched. What it read is kept in
# <asks dir>/.place.brief-skip, one "<ask_id>\t<epoch>\t<workspaces>\t<1 =
# refused>\t<1 = logged>\t<why>" line per row whose brief is not here, so a
# workspace is read once per row, an unknown one again after
# SPAWN_BRIEF_WS_RETRY_MIN (10), and one INFO line is written once per row.
# At most SPAWN_BRIEF_WS_MAX (5) hub reads a tick, none begun past its first
# SPAWN_BRIEF_WS_BUDGET (20) seconds: a silent hub must not hold the placer;
# the rows past it stay refused until a later tick reads them.
spl_spawn_brief_skip() {  # ID ROW
  local at="" ws="" logged="" topic why="" t skip=0
  IFS=$'\t' read -r at ws _ logged _ <<<"${was[$1]-}"
  printf -v t '%(%s)T' -1
  if [[ "$never" != "!" ]] && { [[ -z "$ws" || "$ws" == - ]] || { [[ "$ws" == \? ]] && (( t - at >= ${SPAWN_BRIEF_WS_RETRY_MIN:-10} * 60 )); }; }; then
    topic="t$(spl_spawn_place_row_topic "$2")"
    if [[ -z "${tws[$topic]-}" ]] && (( asked < ${SPAWN_BRIEF_WS_MAX:-5} && SECONDS - t0 < ${SPAWN_BRIEF_WS_BUDGET:-20} )); then
      asked=$((asked + 1)); spl_spawn_brief_ws_r "${topic#t}"; tws[$topic]="$REPLY"
    fi
    [[ -z "${tws[$topic]-}" ]] || { ws="${tws[$topic]}"; at="$t"; }
  fi
  if spl_spawn_brief_refuses "$never" "${ws:--}"; then
    skip=1 why="$REPLY"
    if [[ "${logged:-0}" != 1 && ( "$never" == "!" || "${ws:--}" != - ) ]]; then
      logged=1; do_log "INFO ask ${1:0:8}: its brief is not fetched to $ASKS_BOX: $why; another box places it (SPL-9386)" >&2
    fi
  fi
  now+=("$1"$'\t'"${at:-$t}"$'\t'"${ws:--}"$'\t'"$skip"$'\t'"${logged:-0}"$'\t'"$why")
  (( skip ))
}

# was[ask_id] = the rest of its line in FILE (.place.brief-skip).
spl_spawn_brief_skip_load() {  # FILE
  local id rest
  [[ -r "$1" ]] || return 0
  while IFS=$'\t' read -r id rest; do [[ -z "$id" ]] || was[$id]="$rest"; done <"$1"
}

# "<ask_id>\t<why>" per row whose brief this box refused on the last tick.
spl_spawn_brief_skipped() {
  awk -F'\t' '$4 == 1 { print $1 "\t" $6 }' "$(spool_asks_dir)/.place.brief-skip" 2>/dev/null
  return 0
}

# 0 = this box refused the brief of ask ID on the last tick (SPL-10077); not
# one whose workspace is only not read yet: the next tick may fetch it.
spl_spawn_brief_kept_off() {  # ID
  awk -F'\t' -v i="$1" '$1 == i && $4 == 1 && $6 !~ /not read from the hub yet/ { f = 1 } END { exit !f }' "$(spool_asks_dir)/.place.brief-skip" 2>/dev/null
}

# spl_spawn_brief_fetch_one SHA DEST: the blob SHA from the hub into DEST,
# written only when its bytes hash to SHA (never a partial or foreign file).
# On failure prints why and returns 1.
spl_spawn_brief_fetch_one() {  # SHA DEST
  local tmp got
  mkdir -p "$(dirname "$2")" 2>/dev/null
  tmp="$(mktemp "$2.fetch.XXXXXX" 2>/dev/null)" || { echo "the briefs dir $(dirname "$2") is not writable"; return 1; }
  if ! spl_spawn_brief_get "$1" >"$tmp" 2>/dev/null; then
    rm -f "$tmp"; echo "the hub read failed (an old hub, or no ask names it)"; return 1
  fi
  got="$(sha256sum "$tmp" | cut -d' ' -f1)"
  if [[ "$got" != "$1" ]]; then
    rm -f "$tmp"; echo "the bytes hash to ${got:0:12}, not the row's brief_sha"; return 1
  fi
  # another fetch of this minute brought it first, and a launch may have written into it since
  if [[ -s "$2" ]]; then rm -f "$tmp"; return 0; fi
  chmod 0660 "$tmp" && mv -f "$tmp" "$2"
}

# spl_spawn_brief_get SHA: the blob's bytes on stdout, read through the desk
# (`spool hub-get-file`, the file read door) as the desk user.
# SPAWN_BRIEF_FETCH_CMD <sha> is the tests' seam.
spl_spawn_brief_get() {  # SHA
  if [[ -n "${SPAWN_BRIEF_FETCH_CMD:-}" ]]; then "$SPAWN_BRIEF_FETCH_CMD" "$1"; return; fi
  spl_lane_desk_spool "${ASKS_TIMEOUT:-30}" hub-get-file --file-id "$1" >/dev/null || return 1
  "${LANE_DESK_AS[@]+"${LANE_DESK_AS[@]}"}" cat "$LANE_DESK_DIR/spool/files/$1"
}

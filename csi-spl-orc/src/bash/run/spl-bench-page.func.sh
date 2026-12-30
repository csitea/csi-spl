#!/bin/bash
#------------------------------------------------------------------------------
# @description The bench page (SPL-8042; owner HUM-10, t1 382888cb, poll
# @description ac068a2a answer ca44ba1d "An alert that reaches you when a box is
# @description benched"): on 2026-12-14 23:55Z sat was benched, the #alerts
# @description line landed at 00:01Z, and nobody saw it for 10 h. A box that
# @description stays benched BENCH_PAGE_AFTER_S (15 min) pages the owner ONCE,
# @description again every BENCH_PAGE_EVERY_S (60 min) while it stays benched,
# @description and gets ONE recovered line when the lease's bench tick calls it
# @description back. A page goes two ways, either is enough: a mail to every
# @description cnf env.gcp.alert_email_<n> (the recipients the GCP alert
# @description policies page, through the hub's relay, do_spl_mail_send: it
# @description reaches the owner off-screen and needs no hub), and an #alerts
# @description post naming @<ASKS_OWNER> (the web UI chimes on #alerts and on a
# @description mention). The bench state is spl_box_benched (the one bench
# @description detection, lib/bash/funcs/spl-box-bench.func.sh). Every box
# @description keeps the page record <lease dir>/fleet.bench.page.<box>
# @description ("<since> <last page> <pages>"); only the pager sends: the first
# @description box of the orch order (LEASE_PRIORITY_ORCH, else LEASE_PRIORITY,
# @description then the other judged boxes) that fleet.bench reads ok and is
# @description not the benched box. A box in LEASE_INTERMITTENT (a laptop that
# @description sleeps) is never paged. A page that does not go out, or has no
# @description pager (no other box reads ok), is not recorded: retried next
# @description run; a back line with no pager keeps its record the same way.
# @description The lease loop runs it each tick while a bench or page record
# @description exists (LEASE_BENCH_PAGE=0 off).
# @param BENCH_PAGE_AFTER_S (optional) - seconds benched before the first page, default 900
# @param BENCH_PAGE_EVERY_S (optional) - seconds between pages while it stays benched, default 3600
# @param BENCH_PAGE_DIR (optional) - the lease dir with the bench records, default $SPOOL_ROOT/dispatch
# @param BENCH_PAGE_NOW (optional, tests) - the clock, epoch seconds
# @param BENCH_PAGE_CMD (optional, tests) - replaces both legs: BENCH_PAGE_OP=page|back, the text on stdin, exit 0 = sent
# @param LANE_BOX (optional) - this box's id, default the box id of box.env
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ./run -a do_spl_bench_page
# @example DRY_RUN=0 ./run -a do_spl_bench_page
#------------------------------------------------------------------------------
do_spl_bench_page() {
  local dry="${DRY_RUN:-1}" after="${BENCH_PAGE_AFTER_S:-900}" every="${BENCH_PAGE_EVERY_S:-3600}"
  local dir="${BENCH_PAGE_DIR:-${SPOOL_ROOT:-/var/spool-hub}/dispatch}" now box e s benched="" n=0
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got: '$dry'"; return 1; }
  [[ "$after" =~ ^[0-9]+$ && "$every" =~ ^[1-9][0-9]*$ ]] || { do_log "FATAL BENCH_PAGE_AFTER_S / BENCH_PAGE_EVERY_S must be whole seconds"; return 1; }
  [[ -d "$dir" ]] || { do_log "INFO no lease dir $dir: nothing benched here"; return 0; }
  spl_bench_page_conf "$dir"
  spl_lane_init || return 1
  now="${BENCH_PAGE_NOW:-$(date +%s)}"
  if [[ "$dry" == 0 ]]; then
    exec 7>>"$dir/.bench-page.lock"
    flock -n 7 || { do_log "INFO another bench page run holds the lock: skipped"; return 0; }
  fi
  while read -r box e s; do
    [[ -n "$box" ]] || continue
    if [[ ",${LEASE_INTERMITTENT:-}," == *",$box,"* ]]; then do_log "INFO $box benched $(spl_fleet_dur "$s"): intermittent (LEASE_INTERMITTENT), never paged"; continue; fi
    benched+=" $box"; n=$(( n + 1 ))
    spl_bench_page_box "$dir" "$box" "$e" "$s" "$now" "$after" "$every" "$dry"
  done < <(spl_box_benched "$dir" "$now")
  spl_bench_page_backs "$dir" "$benched" "$now" "$dry"
  do_log "INFO bench page on $LANE_BOX: $n box(es) benched${benched:+:$benched}"
  [[ "$dry" == 1 ]] && do_log "OK DRY_RUN nothing sent, no record written. Re-run with DRY_RUN=0."
  return 0
}

# The keys this action reads from the dispatch lease.conf, for the ones not
# already in the environment. Read, never sourced.
spl_bench_page_conf() {  # DIR
  local f="$1/lease.conf" k v
  [[ -f "$f" ]] || return 0
  while IFS='=' read -r k v; do
    [[ -z "${!k:-}" ]] && printf -v "$k" '%s' "$v"
  done < <(grep -E '^((LEASE_PRIORITY|LEASE_PRIORITY_ORCH|LEASE_INTERMITTENT)=[a-z0-9][a-z0-9,-]*|ASKS_OWNER=HUM-[0-9]+)$' "$f")
  return 0
}

# The box that sends the page about BOX: the first of the orch order, then
# the other judged boxes, that fleet.bench reads ok and is not BOX.
spl_bench_page_pager() {  # DIR BOX
  local k=LEASE_PRIORITY_ORCH
  [[ -n "${!k:-}" ]] || k=LEASE_PRIORITY
  jq -r --arg b "$2" --arg prio "${!k:-}" '(if type == "object" then . else {} end) as $s
    | [(($prio | split(",")) + ($s | keys))[] | select(. != "" and . != $b and $s[.] == "ok")][0] // ""' \
    "$1/fleet.bench" 2>/dev/null
}

# One benched box: page when it has been benched AFTER and was not paged in
# this episode, or its last page is EVERY old.
spl_bench_page_box() {  # DIR BOX SINCE_EPOCH BENCHED_S NOW AFTER EVERY DRY
  local dir="$1" box="$2" since="$3" s="$4" now="$5" f="$1/fleet.bench.page.$2" rs=0 last=0 pages=0 text who
  if (( s < $6 )); then do_log "INFO $box benched $(spl_fleet_dur "$s"), under the $(( $6 / 60 )) min before a page"; return 0; fi
  [[ -s "$f" ]] && read -r rs last pages <"$f"
  [[ "$rs" == "$since" && "$last" =~ ^[0-9]+$ && "$pages" =~ ^[0-9]+$ ]] || { last=0 pages=0; }
  if (( pages > 0 && now - last < $7 )); then
    do_log "INFO $box benched $(spl_fleet_dur "$s"): paged $(spl_fleet_dur $(( now - last ))) ago, next page in $(spl_fleet_dur $(( $7 - (now - last) )))"
    return 0
  fi
  text="$(spl_bench_page_text "$box" "$since" "$s" "$pages" "$7")"
  who="$(spl_bench_page_pager "$dir" "$box")"
  if [[ "$8" == 1 ]]; then echo "PLAN page (pager ${who:-none}): $text"; return 0; fi
  if [[ -z "$who" ]]; then
    do_log "WARN the page about $box has no pager (fleet.bench reads no other box ok): not recorded, retried next run"
    return 0
  elif [[ "$who" == "$LANE_BOX" ]]; then
    spl_bench_page_send page "$text" || { do_log "WARN the page about $box did not go out; retried next run"; return 0; }
    do_log "PAGE $text"
  else
    do_log "INFO the page about $box is ${who:-nobody}'s to send (the first healthy box of the orch order): recorded only"
  fi
  printf '%s %s %s\n' "$since" "$now" $(( pages + 1 )) >"$f.tmp.$$" && mv -f "$f.tmp.$$" "$f"
}

# The page text: the first, or the Nth while it stays benched.
spl_bench_page_text() {  # BOX SINCE_EPOCH BENCHED_S PAGES_BEFORE EVERY
  local at who=""
  at="$(date -u -d "@$2" +%Y-%m-%dT%H:%M:%SZ)"
  [[ "${ASKS_OWNER:-}" =~ ^HUM-[0-9]+$ ]] && who=" @$ASKS_OWNER"
  if (( $4 == 0 )); then
    printf '**BOX BENCHED**%s Box %s has been benched for %s (since %s): no new lanes, last for the roles. Paged again every %s while it stays benched; one line when it is back.' \
      "$who" "$1" "$(spl_fleet_dur "$3")" "$at" "$(spl_fleet_dur "$5")"
  else
    printf '**BOX STILL BENCHED**%s Box %s still benched after %s (since %s), page %s.' \
      "$who" "$1" "$(spl_fleet_dur "$3")" "$at" $(( $4 + 1 ))
  fi
}

# A page record whose box is no longer benched: the episode is over. Paged
# at least once: ONE recovered line (the pager sends it); never paged: the
# record goes quietly.
spl_bench_page_backs() {  # DIR " BENCHED BOXES" NOW DRY
  local r box rs last pages text who
  for r in "$1"/fleet.bench.page.*; do
    [[ -s "$r" && "$r" != *.tmp.* ]] || continue
    box="${r##*/fleet.bench.page.}"
    [[ " $2 " == *" $box "* ]] && continue
    read -r rs last pages <"$r"
    if [[ ! "$pages" =~ ^[1-9][0-9]*$ || ! "$rs" =~ ^[0-9]+$ ]]; then [[ "$4" == 1 ]] || rm -f "$r"; continue; fi
    text="**BOX BACK** Box $box is back: benched $(date -u -d "@$rs" +%Y-%m-%dT%H:%M:%SZ)..$(date -u -d "@$3" +%Y-%m-%dT%H:%M:%SZ) ($(spl_fleet_dur $(( $3 - rs )))), $pages page(s) sent."
    who="$(spl_bench_page_pager "$1" "$box")"
    if [[ "$4" == 1 ]]; then echo "PLAN back (pager ${who:-none}): $text"; continue; fi
    if [[ -z "$who" ]]; then
      do_log "WARN the back line about $box has no pager (fleet.bench reads no other box ok): kept, retried next run"
      continue
    elif [[ "$who" == "$LANE_BOX" ]]; then
      spl_bench_page_send back "$text" || { do_log "WARN the back line about $box did not go out; retried next run"; continue; }
      do_log "PAGE $text"
    fi
    rm -f "$r"
  done
  return 0
}

# Send TEXT both ways; 0 when either leg delivered it.
spl_bench_page_send() {  # OP TEXT
  if [[ -n "${BENCH_PAGE_CMD:-}" ]]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    BENCH_PAGE_OP="$1" $BENCH_PAGE_CMD <<<"$2" >/dev/null
    return
  fi
  local ok=1
  spl_bench_page_mail "$2" && ok=0
  spl_bench_page_post "$2" "$([[ "$1" == back ]] && echo box-back || echo box-benched)" && ok=0
  return "$ok"
}

# The mail leg: one mail per cnf env.gcp.alert_email_<n> of LANE_ENV. The
# address is never logged, only its cnf key.
spl_bench_page_mail() {  # TEXT
  local body k to ok=1 subj rcpt
  [[ "${LANE_ENV:-}" =~ ^(dev|prd)$ ]] || { do_log "WARN no LANE_ENV (lease.conf LEASE_ENV): no mail"; return 1; }
  rcpt="$(ENV="$LANE_ENV" do_spl_cloud_cnf >/dev/null 2>&1 && yq -r '.env.gcp // {} | to_entries[]
      | select(.key | test("^alert_email_[0-9]+$")) | select(.value != null and .value != "") | "\(.key) \(.value)"' "$SPL_CNF" 2>/dev/null)"
  [[ -n "$rcpt" ]] || { do_log "WARN no cnf env.gcp.alert_email_<n> for $LANE_ENV: no mail"; return 1; }
  body="$(mktemp)"; printf '%s\n' "${1//\*\*/}" >"$body"
  subj="csi-spl $LANE_ENV: $(sed -E 's/^\*\*([A-Z ]+)\*\*.*Box ([a-z0-9-]+).*/\1 \2/' <<<"$1" | tr '[:upper:]' '[:lower:]')"
  while read -r k to; do
    [[ -n "$to" ]] || continue
    if ( ENV="$LANE_ENV" TO="$to" SUBJECT="$subj" BODY_FILE="$body" DRY_RUN=0 do_spl_mail_send >/dev/null 2>&1 ); then
      ok=0; do_log "OK mailed the page to cnf env.gcp.$k"
    else
      do_log "WARN the page mail to cnf env.gcp.$k failed"
    fi
  done <<<"$rcpt"
  rm -f "$body"
  return "$ok"
}

# The #alerts leg, as the asks timer posts (kind note, LEASE_ORCH's desk).
spl_bench_page_post() {  # TEXT ALERT_KIND
  if [[ "${LANE_MODE:-}" != hub || -n "${LANE_HUB_CMD:-}" || -z "${LEASE_ORCH:-}" ]]; then
    do_log "WARN no hub desk on this machine (mode ${LANE_MODE:-none}, ${LEASE_ORCH:-no LEASE_ORCH}): no #alerts post"
    return 1
  fi
  ENV="$LANE_ENV" TENANT_ID="$LANE_TENANT" DESK_BOX="$LANE_DESK_BOX" DESK_AGENT="$LEASE_ORCH" DESK_CHANNEL=alerts \
    DESK_ALERT_KIND="$2" DESK_KIND=note DESK_BODY="$1" DRY_RUN=0 do_spl_desk_post >/dev/null 2>&1
}

#!/bin/bash
#------------------------------------------------------------------------------
# A box's agent logins for the hub (SPL-9190, spec 192 row L9; owner HUM-10,
# t1 87d9662d msg 90ee31b5 "token limits expiration endpoint and ui"): per
# agent kind and OS user, the login token's expiry, the weekly limit's used %
# and reset, limited (100 %), and when each was read. do_post_box_stats puts
# them in its sample's snapshot (snapshot.vendors) on the box-stats tick that
# already runs every 5 min: no new cron, no new probe. The hub answers them on
# GET /v1/vendor-limits (internal/hub/vendor_limits.go).
#   - expiry: claude's ~/.claude/.credentials.json of each OS user,
#     claudeAiOauth.expiresAt, read by jq as that user (sudo -n when the file
#     is not readable as the caller): only the number leaves jq, never the
#     token. A file that cannot be read gives no expiry, never a guess.
#   - weekly % and reset: the kept readings of spl_box_quota_keep (the weekly
#     limit alert and the BOX-0 wk= refresh them every 5 min), with their own
#     read time; a row whose reset passed is left out. They are the agent
#     user's: the transcripts and panes they come from are its.
#   - agy (SPL-10426): the weekly % and reset from the agy quota probe's file
#     <probe dir>/agy-quota.tsv (SPAWN_PLACE_PROBE_DIR, else
#     $SPOOL_ROOT/dispatch/vendor-probe), its gemini-weekly bucket, read at
#     the file's write time; only when the kept readings hold no agy row.
#     No expiry: agy's login renews itself.
# The OS users are the box's agent user (SPOOL_AGENT_USER, box.env) and the
# caller. Never a token, a key or an account email.
# Seams (tests): VENDOR_FACTS_USERS (space-separated), VENDOR_FACTS_HOME_ROOT
# (each user's home is <root>/<user>, read as the caller, no sudo),
# VENDOR_FACTS_NOW (epoch), LANE_QUOTA_STATE (the kept readings, as the
# quota library).
#------------------------------------------------------------------------------

# spl_box_vendor_facts: the rows as one compact JSON array, "[]" when none.
# One row per (kind, OS user); its read_at is the oldest of its facts' reads.
spl_box_vendor_facts() {
  local now u agent rows="" kind pct rst seen exp
  now="${VENDOR_FACTS_NOW:-$(date +%s)}"
  agent="$(spl_bvf_agent_user)"
  for u in $(spl_bvf_users "$agent"); do
    exp="$(spl_bvf_claude_expiry "$u")"
    [[ "$exp" =~ ^[0-9]+$ ]] || continue
    rows+="$(spl_bvf_row claude "$u" "$exp" "" "" "$now" "$now")"$'\n'
  done
  while IFS='|' read -r kind pct rst seen; do
    [[ "$kind" =~ ^[a-z]+$ && "$pct" =~ ^[0-9]+$ ]] || continue
    rows+="$(spl_bvf_row "$kind" "$agent" "" "$pct" "$rst" "$seen" "$now")"$'\n'
  done < <(spl_bvf_kept "$now"; spl_bvf_agy "$now")
  printf '%s' "$rows" | jq -s -c 'group_by([.kind, .os_user]) | map(add + {read_at: (map(.read_at) | min)})' 2>/dev/null || echo '[]'
}

# spl_bvf_agent_user: the box's agent user (the env, else box.env), else the caller.
spl_bvf_agent_user() {
  local u="${SPOOL_AGENT_USER:-}"
  [[ -z "$u" ]] && declare -F spl_box_key >/dev/null && u="$(spl_box_key SPOOL_AGENT_USER 2>/dev/null)"
  [[ "$u" =~ ^[a-z_][a-z0-9_-]{0,31}$ && "$u" != root ]] || u="$(id -un)"
  printf '%s' "$u"
}

# spl_bvf_users AGENT: the OS users to read, each once.
spl_bvf_users() {
  local u seen=" "
  for u in ${VENDOR_FACTS_USERS:-$1 $(id -un)}; do
    [[ "$u" =~ ^[a-z_][a-z0-9_-]{0,31}$ && "$seen" != *" $u "* ]] || continue
    seen+="$u "
    printf '%s\n' "$u"
  done
}

# spl_bvf_claude_expiry USER: the access token's expiry of USER's claude
# login, epoch s, or nothing.
spl_bvf_claude_expiry() {
  local home f q='.claudeAiOauth.expiresAt // empty | numbers | . / 1000 | floor'
  if [[ -n "${VENDOR_FACTS_HOME_ROOT:-}" ]]; then home="$VENDOR_FACTS_HOME_ROOT/$1"
  else home="$(getent passwd "$1" 2>/dev/null | cut -d: -f6)"; fi
  [[ -n "$home" ]] || return 0
  f="$home/.claude/.credentials.json"
  if [[ -r "$f" ]]; then jq -r "$q" "$f" 2>/dev/null
  elif [[ -z "${VENDOR_FACTS_HOME_ROOT:-}" && "$1" != "$(id -un)" ]]; then
    timeout 5 sudo -n -u "$1" jq -r "$q" "$f" 2>/dev/null
  fi
  return 0
}

# spl_bvf_kept NOW: the kept weekly readings, kind|pct|reset|read at (a
# blank reset stays a field: read would merge two tabs), a reset that passed
# left out. Reads the file only: no new reading.
spl_bvf_kept() {
  local f
  declare -F spl_box_quota_keep_file >/dev/null || return 0
  f="$(spl_box_quota_keep_file)"
  [[ -n "$f" && -r "$f" ]] || return 0
  awk -F'\t' -v OFS='|' -v now="$1" '$1 ~ /^[a-z]+$/ && $2 ~ /^[0-9]+$/ && $4 ~ /^[0-9]+$/ && ($3 == "" || $3 + 0 > now) { print $1, $2, $3, $4 }' "$f"
}

# spl_bvf_agy NOW: agy's weekly reading as agy|pct|reset|read at, from the
# probe's file only (no probe, no vendor call), else nothing. The file holds
# the fraction LEFT; the % used is rounded down, so 100 (limited) only at 0
# left. A reset "-" is no reset; a reset that passed: left out. None when the
# kept readings already hold agy: never two weekly figures for one row.
spl_bvf_agy() {
  local f at fr rst
  f="${SPAWN_PLACE_PROBE_DIR:-${SPOOL_ROOT:-/nonexistent}/dispatch/vendor-probe}/agy-quota.tsv"
  [[ -r "$f" && -s "$f" ]] || return 0
  spl_bvf_kept "$1" | grep '^agy|' >/dev/null && return 0
  at="$(stat -c %Y -- "$f" 2>/dev/null)" && [[ "$at" =~ ^[0-9]+$ ]] || return 0
  IFS=$'\t' read -r fr rst < <(awk -F'\t' '$1 == "gemini-weekly" && $2 ~ /^[0-9]*\.?[0-9]+$/ && $2 + 0 <= 1 { print $2 "\t" ($3 == "" ? "-" : $3); exit }' "$f" 2>/dev/null) || return 0
  [[ -n "$fr" ]] || return 0
  if [[ "$rst" == - ]]; then rst=""
  else rst="$(date -u -d "$rst" +%s 2>/dev/null)" && (( rst > $1 )) || return 0; fi
  printf 'agy|%s|%s|%s\n' "$(awk -v f="$fr" 'BEGIN { p = int((1 - f) * 100 + 1e-9); print (p > 100 ? 100 : p) }')" "$rst" "$at"
}

# spl_bvf_row KIND USER EXPIRY PCT RESET READ_AT NOW: one row as JSON; the
# epochs as RFC 3339, an empty one left out, a read time ahead of NOW is NOW.
spl_bvf_row() {
  local ts='def ts: if . == "" then empty else (tonumber | todate) end;'
  jq -n -c --arg k "$1" --arg u "$2" --arg e "$3" --arg p "$4" --arg r "$5" --arg s "$6" --arg n "$7" "$ts"'
    {kind: $k, os_user: $u}
    + (if $e != "" then {expires_at: ($e | ts)} else {} end)
    + (if $p != "" then {weekly_pct: ($p | tonumber | if . > 100 then 100 else . end), limited: (($p | tonumber) >= 100)} else {} end)
    + (if $r != "" then {weekly_reset: ($r | ts)} else {} end)
    + {read_at: ([($s | tonumber), ($n | tonumber)] | min | todate)}'
}

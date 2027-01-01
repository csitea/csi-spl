#!/bin/bash
#------------------------------------------------------------------------------
# Weekly quota (SPL-2035, c-001 spawn-share msg 46b6330a): the box pick
# placed three claude lanes on a box whose agent user's claude login was at
# 95-96 % of its weekly limit (the GC report of 2026-10-15T18:00Z); a lane that hits the
# limit mid-task stalls with a half-done worktree. So a new lane skips a box
# whose usage for the lane's vendor is at or over a threshold:
#   - the number is the one the GC report reads, the vendor's own banner in
#     the agent panes: claude "You've used 96% of your weekly limit · resets
#     Oct 17, 11am (Europe/Helsinki)" ("hit your weekly limit" = 100), grok
#     "Weekly limit left: 4%" (= 96 used), or grok's limit screen, which
#     draws no footer: "You hit your weekly limit." framed by its "┃" (= 100;
#     the newer of footer and screen wins). No new probe: the box reads the
#     footer (last 12 lines) of its agent panes (c- claude, g- grok), keeps the
#     highest reading per vendor; a claude reading whose reset time has
#     passed says nothing (spl_box_quota_parse);
#   - it tells the fleet: spl_lane_box_report puts wk=<vendor>:<pct>,... into
#     its BOX-0 row scope (every LANE_BOX_ROW_S, 300 s);
#   - do_spl_box_pick reads it (spl_box_quota_from_rows; its own box live)
#     and, for BOX_PICK_KIND, never picks a box at or over weekly_max_pct.
#     Every box with room over it -> pick=hold "waiting: <kind> weekly >= N%
#     on <boxes>" (the lane stays queued, no fallback). No reading (no
#     banner, the probe failed, a BOX-0 row LANE_BOX_ROW_MAX_S = 1 h old or
#     older with no reset ahead) is UNKNOWN, never 0: the box stays in and the
#     pick says so;
#   - a banner shows only for a moment, so every read is kept (SPL-4608,
#     spl_box_quota_keep): the pick and wk= answer from the last measured %
#     until its reset passes (spl_box_quota_known), or until a login or limit
#     change says it no longer holds (SPL-4702 and SPL-4932, spl_box_quota_keep);
#   - a reading states where it came from and when it was really read, and a
#     kept one lapses unless re-read (SPL-4965, spl_box_quota_read): an old
#     screen must not stop future work. A newer reading under the threshold
#     than the one that holds is an alarm (spl_box_quota_disagree);
#   - the transcripts are the agent user's, whatever login wrote them: a
#     limit entry written before the login's key changed is the OLD login's
#     and is no reading of the new one (SPL-7806, spl_box_quota_drop_stale).
# Settings: cnf env.box.quota.weekly_max_pct, env BOX_QUOTA_WEEKLY_MAX_PCT
# overrides, default 90. A vendor's own mark (SPL-5432, spl_box_quota_vendor_max:
# cnf env.box.quota.vendor_weekly_max_pct.<kind>, grok 95) replaces it for that
# vendor, and makes "unknown" wait. grok's reading also comes from its CLI's
# billing log (spl_box_quota_grok_read), so no grok pane is needed. claude's
# reading below the limit comes from its OAuth usage endpoint
# (spl_box_quota_usage, c002): the CLI's own cache of it went days stale.
#------------------------------------------------------------------------------

# spl_box_quota_reset_at WHEN TZ NOW: the banner's reset ("Oct 17 11am", or a
# time alone "8pm") as an epoch; a date with its year is read as given. The
# banner names none (SPL-4155): read as NOW's year, "resets Jan 2" on Dec 30
# was 363 days past and a box at its limit read free. A weekly reset is never
# more than a week ahead, so a date is the latest of next, this or last
# year's that is at most 8 days after NOW (Dec 30 + "Jan 2" -> next year;
# Jan 1 + "Dec 30" -> last year, stale).
spl_box_quota_reset_at() {
  local when="$1" tz="$2" now="$3" day rest y at off
  [[ "$when" =~ ^([A-Za-z]+\ [0-9]{1,2})(\ (.*))?$ ]] && day="${BASH_REMATCH[1]}" rest="${BASH_REMATCH[3]}"
  if [[ -z "${day:-}" || "$rest" =~ ^[0-9]{4} ]]; then
    TZ="$tz" date -d "$when" +%s 2>/dev/null; return 0
  fi
  y="$(TZ="$tz" date -d "@$now" +%Y)"
  for off in 1 0 -1; do
    at="$(TZ="$tz" date -d "$day $(( y + off )) $rest" +%s 2>/dev/null)" || continue
    (( at <= now + 8 * 86400 )) && { echo "$at"; return 0; }
  done
}

# spl_box_quota_parse VENDOR [NOW]: a pane's footer on stdin -> the used % of
# VENDOR's weekly limit from its newest banner line, or nothing. The claude
# banner starts its line: an agent quoting it mid-sentence is no reading.
# BOX_QUOTA_RESET=1 (the weekly limit alert, SPL-3849) appends the reset as
# "@<epoch>" when the banner names one ("96@1760688000"); unset, the % alone.
spl_box_quota_parse() {
  local now="${2:-$(date +%s)}" line pct when tz at
  case "$1" in
    claude)
      line="$(grep -E "^[[:space:]]*(⎿[[:space:]]+)?You('ve| have) (used [0-9]{1,3}% of|hit) your weekly limit( |$)" | tail -1)"
      [[ -n "$line" ]] || return 0
      if [[ "$line" =~ used\ ([0-9]{1,3})% ]]; then pct="${BASH_REMATCH[1]}"; else pct=100; fi
      if [[ "$line" =~ resets\ ([A-Za-z0-9\ ,:]*[a-z0-9])(\ \(([A-Za-z_/+-]+)\))? ]]; then
        when="${BASH_REMATCH[1]//,/}" tz="${BASH_REMATCH[3]:-UTC}"
        at="$(spl_box_quota_reset_at "$when" "$tz" "$now")"
        # a time alone ("resets 8pm") is the next one; a date in the past: reset, stale
        [[ "$when" =~ ^[0-9] && "$at" =~ ^[0-9]+$ ]] && (( at <= now )) && at=$(( at + 86400 ))
        [[ "$at" =~ ^[0-9]+$ ]] && (( at <= now )) && return 0
      fi ;;
    grok)
      # start-check's grok pattern starts its line (after the frame): a quote
      # mid-sentence is no reading, nor is a bare "weekly limit"
      line="$(grep -oE 'Weekly limit left: [0-9]{1,3}%|^[[:space:]]*(┃[[:space:]]*)?[Yy]ou hit your weekly limit' | tail -1)"
      [[ -n "$line" ]] || return 0
      if [[ "$line" =~ left:\ ([0-9]{1,3})% ]]; then pct=$(( 100 - BASH_REMATCH[1] )); else pct=100; fi ;;
    *) return 0 ;;
  esac
  (( pct > 100 )) && pct=100
  [[ "${BOX_QUOTA_RESET:-0}" == 1 && "${at:-}" =~ ^[0-9]+$ ]] && pct+="@$at"
  echo "$pct"
}

# spl_box_quota_log_scan DIR MIN: the claude CLI's own record of the limit
# (SPL-2196). The banner shows only on the turn that failed: a rotated or
# idle seat shows none, and a box at its limit read unknown (c-001 msg
# 5c025d6e; 16 claude panes, no banner: msg 414e2481). The CLI
# also writes it into the session transcript as a "<synthetic>" assistant
# entry. Prints the newest such "You've hit your weekly limit · resets ..."
# text in DIR's transcripts of the last MIN minutes, then that entry's
# timestamp on a line of its own, or nothing when a real model answer is newer
# (the limit was lifted). The first newer answer decides: the files are read
# newest first and the read stops there (SPL-10227: it read them all to the
# end, gigabytes on each lane map). The stop kills grep and xargs with SIGPIPE,
# so awk's output is the answer, never the pipeline's status.
# Runs as the agent user (spl_box_quota_log).
spl_box_quota_log_scan() {
  local d="$1" min="$2" last ts
  [ -d "$d" ] || return 0
  last="$(find "$d" -name '*.jsonl' -mmin "-$min" -print0 2>/dev/null | xargs -0 -r grep -h -F 'hit your weekly limit' 2>/dev/null |
    grep -F '"model":"<synthetic>"' | jq -r 'select(.type == "assistant")
      | "\(.timestamp)\t\(.message.content[0].text // "" | split("\n")[0])"' 2>/dev/null | sort | tail -n 1)"
  [ -n "$last" ] || return 0
  ts="${last%%$'\t'*}"
  [ -z "$(find "$d" -name '*.jsonl' -newermt "$ts" -printf '%T@ %p\0' 2>/dev/null | sort -zrn | cut -z -d' ' -f2- |
    xargs -0 -r grep -h -F '"type":"assistant"' 2>/dev/null | awk -v t="$ts" -v k='"timestamp":"' '
      index($0, "\"model\":\"<synthetic>\"") { next }
      { while (i = index($0, k)) {
          $0 = substr($0, i + length(k)); n = index($0, "\"")
          if (n > 1 && substr($0, 1, n - 1) "" > t "") { print 1; exit } } }')" ] || return 0
  printf '%s\n%s\n' "${last#*$'\t'}" "$ts"
}

# spl_box_quota_log [NOW]: claude's weekly usage from the agent user's
# transcripts (spl_box_quota_log_scan, then spl_box_quota_parse): 100 until
# the reset time, as "<pct>[@<reset>]~log~<the entry's epoch>", or nothing.
# LANE_QUOTA_LOG_MIN (default 1440) bounds the scan. Seam (tests):
# LANE_QUOTA_LOG_DIR scans that dir as this user; a test that fakes the panes
# (LANE_PANES_CMD) without it reads nothing.
spl_box_quota_log() {
  local now="${1:-$(date +%s)}" min="${LANE_QUOTA_LOG_MIN:-1440}" out r at
  [[ "$min" =~ ^[0-9]+$ ]] || min=1440
  out="$(spl_box_quota_agent_scan spl_box_quota_log_scan "$min")"
  r="$(spl_box_quota_parse claude "$now" <<<"$out")"
  [[ -n "$r" ]] || return 0
  at="$(date -u -d "$(tail -n 1 <<<"$out")" +%s 2>/dev/null)"
  echo "$r~log~${at:-$now}"
}

# spl_box_quota_agent_scan FUNC ARG: FUNC <claude projects dir> ARG, run as the
# agent user (whose transcripts they are). Seam (tests): LANE_QUOTA_LOG_DIR
# runs it on that dir as this user; a test that fakes the panes
# (LANE_PANES_CMD) or the reading (LANE_QUOTA_CMD) without it runs nothing.
spl_box_quota_agent_scan() {
  if [[ -n "${LANE_QUOTA_LOG_DIR:-}" ]]; then "$1" "$LANE_QUOTA_LOG_DIR" "$2"; return; fi
  [[ -z "${LANE_PANES_CMD:-}${LANE_QUOTA_CMD:-}" ]] || return 1
  declare -F spool_agent_exec >/dev/null ||
    source "$(dirname "${BASH_SOURCE[0]}")/../../../src/bash/features/spawn-agents/lib/spool-env.inc.sh"
  (
    [ -n "${SPOOL_AGENT_USER:-}" ] || SPOOL_ENV_NO_BINS=1 spool_env_resolve >/dev/null 2>&1
    SPOOL_RUN_AS_AGENT="${SPOOL_RUN_AS_AGENT:-su-dash}"
    spool_agent_exec "$(declare -f "$1"); $1 \"\$HOME/.claude/projects\" $(printf '%q' "$2")" </dev/null 2>/dev/null
  )
}

# spl_box_quota_turn_scan DIR SINCE: exit 0 when DIR's transcripts hold a
# real model answer (an assistant entry not "<synthetic>") newer than the
# epoch SINCE: the login answered after that moment, so it was not at its
# limit then (SPL-4702).
spl_box_quota_turn_scan() {
  local d="$1" since="$2" iso
  [ -d "$d" ] || return 1
  iso="$(date -u -d "@$since" +%Y-%m-%dT%H:%M:%S)" || return 1
  find "$d" -name '*.jsonl' -newermt "@$since" -print0 2>/dev/null | xargs -0 -r grep -h -F '"type":"assistant"' 2>/dev/null |
    grep -v -F '"model":"<synthetic>"' | grep -oE '"timestamp":"[^"]+"' | cut -d'"' -f4 |
    awk -v t="$iso" '$0 > t { f = 1 } END { exit !f }'
}

# spl_box_quota_lifted SINCE: exit 0 when claude was measured WITH quota after
# the epoch SINCE (SPL-4702: the login was swapped at 08:56Z, sat kept its
# 07:57Z 100 % until the reset four days later). Either the login probe of
# do_spl_agent_login_check ("<epoch> ok ...", LANE_QUOTA_PROBE_FILE, default
# <spl_claude_login_state_dir>/probe) said ok after SINCE, or a real answer in the agent
# user's transcripts is newer than SINCE. A probe that says limited, or no
# answer since, lifts nothing: a real limit holds until its reset.
spl_box_quota_lifted() {
  local since="$1" at
  [[ "$since" =~ ^[0-9]+$ ]] || return 1
  at="$(spl_box_quota_probe_at ok)"
  [[ -n "$at" ]] && (( at > since )) && return 0
  spl_box_quota_agent_scan spl_box_quota_turn_scan "$since"
}

# spl_box_quota_probe_at VERDICT: the epoch of the login probe's last answer
# when it said VERDICT, else nothing (also when no login-check dir is known).
spl_box_quota_probe_at() {
  local pf="${LANE_QUOTA_PROBE_FILE:-}" at verdict
  [[ -z "${LANE_QUOTA_CMD:-}${LANE_PANES_CMD:-}" || -n "$pf" ]] || return 0
  if [[ -z "$pf" ]]; then
    declare -F spl_claude_login_state_dir >/dev/null ||
      source "$(dirname "${BASH_SOURCE[0]}")/spl-claude-login.func.sh"
    pf="$(spl_claude_login_state_dir)/probe" || return 0
  fi
  read -r at verdict _ 2>/dev/null <"$pf" || return 0
  [[ "$at" =~ ^[0-9]+$ && "$verdict" == "$1" ]] && echo "$at"
  return 0
}

# spl_box_quota_cache_read [NOW]: the claude CLI's own cached usage (SPL-3849
# send-back, c-002@sat msg 90123310): banner and transcript show only AT the
# limit, so a box below it read "no reading" every tick. The CLI keeps its
# last fetch of the weekly used % in ~/.claude.json, cachedUsageUtilization
# (seven_day.utilization, resets_at, fetchedAtMs, accountUuid). ~/.claude.json
# on stdin -> "<pct>" ("<pct>@<reset epoch>" with BOX_QUOTA_RESET=1), or nothing when the cache is of another
# login than oauthAccount's, older than LANE_QUOTA_CACHE_MAX_S (default 21600:
# the CLI refetches it only now and then, measured 1.4..2 h old) or its reset
# has passed.
spl_box_quota_cache_read() {
  local now="${1:-$(date +%s)}" max="${LANE_QUOTA_CACHE_MAX_S:-21600}"
  [[ "$max" =~ ^[0-9]+$ ]] || max=21600
  TZ=UTC jq -r --argjson now "$now" --argjson max "$max" '
    (.cachedUsageUtilization // {}) as $c | ($c.utilization.seven_day // {}) as $w
    | select($c.accountUuid != null and $c.accountUuid == .oauthAccount.accountUuid)
    | select(($c.fetchedAtMs | type) == "number" and ($now - $c.fetchedAtMs / 1000) < $max)
    | select(($w.utilization | type) == "number" and ($w.resets_at | type) == "string")
    | ($w.resets_at | sub("\\.[0-9]+"; "") | sub("\\+00:00$"; "Z") | fromdateiso8601) as $at # TZ=UTC jq
    | select($at > $now)
    | "\([$w.utilization | floor, 100] | min)@\($at)"' 2>/dev/null |
    if [[ "${BOX_QUOTA_RESET:-0}" == 1 ]]; then cat; else sed 's/@.*//'; fi
}

# spl_box_quota_cache [NOW]: spl_box_quota_cache_read of the agent user's
# ~/.claude.json as "<pct>[@<reset>]~cache~<the fetch's epoch>", or nothing.
spl_box_quota_cache() {
  local now="${1:-$(date +%s)}" json r
  json="$(spl_box_quota_claude_json)"
  r="$(spl_box_quota_cache_read "$now" <<<"$json")"
  [[ -n "$r" ]] || return 0
  echo "$r~cache~$(jq -r '.cachedUsageUtilization.fetchedAtMs / 1000 | floor' <<<"$json")"
}

# spl_box_quota_claude_json: the login and cached usage fields of the agent
# user's ~/.claude.json, read as that user. Seam (tests): LANE_QUOTA_CLAUDE_JSON
# reads that file as this user; a test that fakes the panes (LANE_PANES_CMD) or
# the reading (LANE_QUOTA_CMD) without it reads nothing.
spl_box_quota_claude_json() {
  if [[ -n "${LANE_QUOTA_CLAUDE_JSON:-}" ]]; then
    cat "$LANE_QUOTA_CLAUDE_JSON"; return 0
  fi
  [[ -z "${LANE_PANES_CMD:-}${LANE_QUOTA_CMD:-}" ]] || return 0
  declare -F spool_agent_exec >/dev/null ||
    source "$(dirname "${BASH_SOURCE[0]}")/../../../src/bash/features/spawn-agents/lib/spool-env.inc.sh"
  (
    [ -n "${SPOOL_AGENT_USER:-}" ] || SPOOL_ENV_NO_BINS=1 spool_env_resolve >/dev/null 2>&1
    SPOOL_RUN_AS_AGENT="${SPOOL_RUN_AS_AGENT:-su-dash}"
    spool_agent_exec 'jq -c "{cachedUsageUtilization: {accountUuid: .cachedUsageUtilization.accountUuid, fetchedAtMs: .cachedUsageUtilization.fetchedAtMs, utilization: {seven_day: .cachedUsageUtilization.utilization.seven_day}}, oauthAccount: {accountUuid: .oauthAccount.accountUuid}}" "$HOME/.claude.json"' </dev/null 2>/dev/null
  )
}

# spl_box_quota_cred_account FILE HOST [ATKEY ACCOUNT_KEY]: the login of the
# claude credential FILE as "<access-token key> <account key>" ("a" or "k"
# and the first 12 hex of a sha256), or nothing when FILE has no access token.
# The account is the one the OAuth profile endpoint of HOST names for that
# token (account.uuid, the same id ~/.claude.json records at login): one call
# per access token, since ATKEY / ACCOUNT_KEY (the last answer) are reused
# while the token is the same. A failed call prints "<access-token key> -":
# no account until the next renewal, which is today's behaviour. The token is
# sent on stdin (curl -H @-), never on a command line, and never leaves this
# function. Seam (tests): LANE_QUOTA_CLAUDE_PROFILE_CMD, run with the token on
# stdin, prints the profile JSON in place of the call.
spl_box_quota_cred_account() {
  local t ak u
  t="$(jq -er '.claudeAiOauth.accessToken | strings | select(length > 0)' "$1" 2>/dev/null)" || return 0
  ak="a$(printf '%s' "$t" | sha256sum | cut -c1-12)"
  [[ "$ak" == "${3:-}" && -n "${4:-}" ]] && { echo "$ak $4"; return 0; }
  if [[ -n "${LANE_QUOTA_CLAUDE_PROFILE_CMD:-}" ]]; then
    u="$(printf '%s' "$t" | "$LANE_QUOTA_CLAUDE_PROFILE_CMD" 2>/dev/null | jq -er '.account.uuid | strings | select(length > 0)' 2>/dev/null)"
  elif [[ -n "$2" ]]; then
    u="$(printf 'Authorization: Bearer %s\nanthropic-beta: oauth-2025-04-20\n' "$t" |
      curl -sf -m 5 -H @- "https://$2/api/oauth/profile" 2>/dev/null | jq -er '.account.uuid | strings | select(length > 0)' 2>/dev/null)"
  fi
  if [[ -n "${u:-}" ]]; then echo "$ak k$(printf '%s' "$u" | sha256sum | cut -c1-12)"; else echo "$ak -"; fi
}

# spl_box_quota_profile_host: the host of the OAuth profile endpoint,
# LANE_QUOTA_CLAUDE_PROFILE_HOST, else cnf env.box.external_api_check's
# "anthropic" endpoint; no default (none = no account key, today's behaviour).
spl_box_quota_profile_host() {
  local h="${LANE_QUOTA_CLAUDE_PROFILE_HOST:-}"
  [[ -z "$h" && -r "${SPL_CNF:-}" ]] && command -v yq >/dev/null &&
    h="$(yq '[.env.box.external_api_check.endpoints[] | select(.name == "anthropic") | .host][0] // ""' "$SPL_CNF" 2>/dev/null)"
  [[ "$h" =~ ^[A-Za-z0-9.-]+$ ]] && echo "$h"
  return 0
}

# spl_box_quota_claude_key: the account key of the agent user's claude login
# now (spl_box_quota_cred_account of ~/.claude/.credentials.json, read as that
# user; b29-01), or nothing. ~/.claude.json's oauthAccount does not say it: a
# credential copied in from another login leaves it at the old label. Neither
# does the credential: its file, access token and refresh token all change at
# every renewal of one login (refresh token measured, see the commit). The last
# answer is kept in <kept file>.account, so the endpoint is asked once per
# access token. When the account key changes from one known key to another, a
# third field records when: the credential file's mtime, not this tick's time
# (SPL-7806, spl_box_quota_key_changed_at); a renewal of the same login, an
# unreadable credential or an unknown account carry the old one over. That
# file is written 600 (umask 077 on its temp file, whatever
# the caller's umask), and the kept access-token key reaches the agent-user hop
# on its stdin, never on a command line (b33-02: ps shows a command line to
# every user of the box). Seam (tests): LANE_QUOTA_CLAUDE_CRED reads that file
# as this user; a test that fakes the panes (LANE_PANES_CMD) or the reading
# (LANE_QUOTA_CMD) without it reads nothing.
spl_box_quota_claude_key() {
  local f c="" ak="" acct="" at="" host out ak2 acct2 mt=""
  f="$(spl_box_quota_keep_file)"
  [[ -n "$f" ]] && c="$f.account" && read -r ak acct at _ 2>/dev/null <"$c"
  if [[ -n "${LANE_QUOTA_CLAUDE_CRED:-}" ]]; then
    out="$(spl_box_quota_cred_account "$LANE_QUOTA_CLAUDE_CRED" "$(spl_box_quota_profile_host)" "$ak" "$acct")"
    [[ -n "$out" ]] && out+=" $(stat -c %Y "$LANE_QUOTA_CLAUDE_CRED" 2>/dev/null)"
  else
    [[ -z "${LANE_PANES_CMD:-}${LANE_QUOTA_CMD:-}" ]] || return 0
    host="$(spl_box_quota_profile_host)"
    declare -F spool_agent_exec >/dev/null ||
      source "$(dirname "${BASH_SOURCE[0]}")/../../../src/bash/features/spawn-agents/lib/spool-env.inc.sh"
    out="$(
      [ -n "${SPOOL_AGENT_USER:-}" ] || SPOOL_ENV_NO_BINS=1 spool_env_resolve >/dev/null 2>&1
      SPOOL_RUN_AS_AGENT="${SPOOL_RUN_AS_AGENT:-su-dash}"
      spool_agent_exec "$(declare -f spl_box_quota_cred_account); read -r ak acct _; o=\"\$(spl_box_quota_cred_account \"\$HOME/.claude/.credentials.json\" $(printf '%q' "$host") \"\$ak\" \"\$acct\")\"; [ -z \"\$o\" ] || echo \"\$o \$(stat -c %Y \"\$HOME/.claude/.credentials.json\" 2>/dev/null)\"" <<<"${ak:--} $acct" 2>/dev/null
    )"
  fi
  # "<access-token key> <account key> [<credential mtime>]"
  read -r ak2 acct2 mt _ <<<"$out"
  out="$ak2 $acct2"
  [[ "$out" =~ ^a[0-9a-f]{12}\ (k[0-9a-f]{12}|-)$ ]] || return 0
  [[ "$acct" =~ ^k && "$acct2" =~ ^k && "$acct2" != "$acct" && "$mt" =~ ^[0-9]+$ ]] && at="$mt"
  [[ "$at" =~ ^[0-9]+$ ]] || at=""
  [[ -n "$c" && "$out" != "$ak $acct" ]] && (umask 077; printf '%s%s\n' "$out" "${at:+ $at}" >"$c.$$" && mv -f "$c.$$" "$c") 2>/dev/null
  [[ "${out#* }" == - ]] || echo "${out#* }"
  return 0
}

# spl_box_quota_usage_fetch FILE HOST [ATKEY DUE]: the weekly usage of the
# claude credential FILE's login, asked of the OAuth usage endpoint of HOST
# (c002, the 2026-11-20 hold: the CLI's cache, spl_box_quota_cache, is
# rewritten only now and then: sat's was of 11-10 and of another login, the
# main box's 10.9 h old, so a box below the limit had no reading and a vendor
# with its own mark held every lane). Prints "<access-token key> <http code>
# <retry-after s or -> <pct>@<reset epoch>", the last "-" when the answer
# names no weekly %; "<access-token key> -" with no call when the token is
# ATKEY (the last one asked) and DUE is not 1; nothing when FILE has no access
# token or no HOST is known. The token is sent on stdin (curl -H @-), never on
# a command line, and never leaves this function. Seam (tests):
# LANE_QUOTA_CLAUDE_USAGE_CMD, run with the token on stdin, prints curl's
# answer in place of the call: the body, then a last line "<code> <retry-after>".
spl_box_quota_usage_fetch() {
  local t ak out code ra v
  t="$(jq -er '.claudeAiOauth.accessToken | strings | select(length > 0)' "$1" 2>/dev/null)" || return 0
  ak="a$(printf '%s' "$t" | sha256sum | cut -c1-12)"
  [[ "$ak" == "${3:-}" && "${4:-1}" != 1 ]] && { echo "$ak -"; return 0; }
  if [[ -n "${LANE_QUOTA_CLAUDE_USAGE_CMD:-}" ]]; then
    out="$(printf '%s' "$t" | "$LANE_QUOTA_CLAUDE_USAGE_CMD" 2>/dev/null)"
  elif [[ -n "$2" ]]; then
    out="$(printf 'Authorization: Bearer %s\nanthropic-beta: oauth-2025-04-20\n' "$t" |
      curl -s -m 5 -H @- -w '\n%{http_code} %header{retry-after}' "https://$2/api/oauth/usage" 2>/dev/null)"
  else
    return 0
  fi
  read -r code ra _ <<<"$(tail -n 1 <<<"$out")"
  [[ "${code:-}" =~ ^[0-9]{3}$ ]] || code=000
  [[ "${ra:-}" =~ ^[0-9]+$ ]] || ra=-
  v="$(sed '$d' <<<"$out" | TZ=UTC jq -r '.seven_day // {} | select((.utilization | type) == "number" and (.resets_at | type) == "string")
    | "\([[.utilization | floor, 100] | min, 0] | max)@\(.resets_at | sub("\\.[0-9]+"; "") | sub("\\+00:00$"; "Z") | fromdateiso8601)"' 2>/dev/null)" # TZ=UTC jq
  [[ "$v" =~ ^[0-9]+@[0-9]+$ ]] || v=-
  echo "$ak $code $ra $v"
}

# spl_box_quota_usage [NOW]: claude's weekly usage of the agent user's login
# now, "<pct>@<reset>~usage~<the answer's epoch>", or nothing. The endpoint
# (spl_box_quota_usage_fetch) is asked at most every LANE_QUOTA_USAGE_S
# (default 900), and not before its Retry-After when it refused (measured: sat
# 429, retry-after 3584; capped at a day), but at once for a new access token
# (a renewal, or a credential copied in). The last answer is kept in <kept
# file>.usage ("<asked epoch> <wait s> <answer epoch> <access-token key>
# <pct>@<reset> or -"), never the token, written 600 (umask 077 on its temp
# file); the kept access-token key reaches the agent-user hop on its stdin,
# never on a command line (b33-02). An answer of another token is no
# reading. A failed ask keeps the last answer of the same token until it is
# LANE_QUOTA_CACHE_MAX_S old (21600, as spl_box_quota_cache). The ask is
# recorded in .usage, by the same temp file and mv as the answer, before the
# endpoint is called; when that write fails, nothing is asked: the throttle
# would not hold. Seam (tests): LANE_QUOTA_CLAUDE_CRED reads that file as this
# user; a test that fakes the panes (LANE_PANES_CMD) or the reading
# (LANE_QUOTA_CMD) without it asks nothing.
spl_box_quota_usage() {
  local now="${1:-$(date +%s)}" every="${LANE_QUOTA_USAGE_S:-900}" max="${LANE_QUOTA_CACHE_MAX_S:-21600}" f c="" asked="" wait="" at="" ak="" r="" due=1 host out nak code ra v
  [[ "$every" =~ ^[0-9]+$ ]] || every=900
  [[ "$max" =~ ^[0-9]+$ ]] || max=21600
  f="$(spl_box_quota_keep_file)"
  if [[ -n "$f" ]]; then
    c="$f.usage"
    mkdir -p "$(dirname "$c")" 2>/dev/null
    read -r asked wait at ak r _ 2>/dev/null <"$c"
  fi
  [[ "$asked" =~ ^[0-9]+$ && "$wait" =~ ^[0-9]+$ ]] && (( now - asked < (wait > every ? wait : every) )) && due=0
  # W1 (R7 c-426, c-451): the throttle is this file, so the ask is recorded
  # first, by the very write the answer uses; a write that fails asks nothing
  (( due )) && { asked="$now"; wait=0; }
  [[ -z "$c" ]] || (umask 077; printf '%s %s %s %s %s\n' "${asked:-$now}" "${wait:-0}" "${at:-0}" "${ak:--}" "${r:--}" >"$c.$$" && mv -f "$c.$$" "$c") 2>/dev/null ||
    { rm -f "$c.$$" 2>/dev/null; return 0; }
  host="$(spl_box_quota_profile_host)"
  if [[ -n "${LANE_QUOTA_CLAUDE_CRED:-}" ]]; then
    out="$(spl_box_quota_usage_fetch "$LANE_QUOTA_CLAUDE_CRED" "$host" "$ak" "$due")"
  else
    [[ -z "${LANE_PANES_CMD:-}${LANE_QUOTA_CMD:-}" ]] || return 0
    declare -F spool_agent_exec >/dev/null ||
      source "$(dirname "${BASH_SOURCE[0]}")/../../../src/bash/features/spawn-agents/lib/spool-env.inc.sh"
    out="$(
      [ -n "${SPOOL_AGENT_USER:-}" ] || SPOOL_ENV_NO_BINS=1 spool_env_resolve >/dev/null 2>&1
      SPOOL_RUN_AS_AGENT="${SPOOL_RUN_AS_AGENT:-su-dash}"
      spool_agent_exec "$(declare -f spl_box_quota_usage_fetch); read -r ak due _; spl_box_quota_usage_fetch \"\$HOME/.claude/.credentials.json\" $(printf '%q' "$host") \"\$ak\" \"\$due\"" <<<"${ak:--} $due" 2>/dev/null
    )"
  fi
  read -r nak code ra v _ <<<"$out"
  [[ "${nak:-}" =~ ^a[0-9a-f]{12}$ ]] || return 0
  [[ "$nak" == "$ak" ]] || { at=""; r=""; }
  if [[ "$code" != - ]]; then
    [[ "$code" == 200 && "$v" =~ ^[0-9]+@[0-9]+$ ]] && { r="$v"; at="$now"; }
    [[ "$ra" =~ ^[0-9]+$ ]] || ra=0
    (( ra > 86400 )) && ra=86400
    [[ -z "$c" ]] || (umask 077; printf '%s %s %s %s %s\n' "$now" "$ra" "${at:-0}" "$nak" "${r:--}" >"$c.$$" && mv -f "$c.$$" "$c") 2>/dev/null
  fi
  # W2 (R7 c-426): an answer kept across failed asks ages like the CLI's cache
  [[ "$at" =~ ^[0-9]+$ && "$r" =~ ^[0-9]+@([0-9]+)$ ]] && (( at > 0 && BASH_REMATCH[1] > now && now - at < max )) || return 0
  echo "$r~usage~$at"
}

# spl_box_quota_throttled [NOW]: the epoch until which claude's usage endpoint
# refused this box (its last ask had a Retry-After, kept in <kept file>.usage),
# or nothing. SPL-7104, sat 2026-12-02: the main box's asks with the SAME access token
# used up the endpoint's rate, so sat's ask got 429 rate_limit_error and a
# Retry-After of ~3600 at every hour (n=4, 19:42Z..22:44Z) and read nothing.
spl_box_quota_throttled() {
  local now="${1:-$(date +%s)}" f asked="" wait=""
  f="$(spl_box_quota_keep_file)"
  [[ -n "$f" ]] && read -r asked wait _ 2>/dev/null <"$f.usage"
  [[ "$asked" =~ ^[0-9]+$ && "$wait" =~ ^[0-9]+$ ]] && (( wait > 0 && now < asked + wait )) && echo $(( asked + wait ))
  return 0
}

# spl_box_quota_acct: the account key of this box's claude login as last
# asked (<kept file>.account, spl_box_quota_claude_key), or nothing. Published
# as wka=claude:<key> in the BOX-0 row: two boxes on one login read one weekly %.
spl_box_quota_acct() {
  local f k=""
  f="$(spl_box_quota_keep_file)"
  [[ -n "$f" ]] && read -r _ k _ 2>/dev/null <"$f.account"
  [[ "$k" =~ ^k[0-9a-f]{12}$ ]] && echo "$k"
  return 0
}

# spl_box_quota_key_changed_at: the epoch the claude login's account key last
# changed (<kept file>.account, its third field: the credential's mtime then,
# spl_box_quota_claude_key), or nothing when no change was seen.
spl_box_quota_key_changed_at() {
  local f at=""
  f="$(spl_box_quota_keep_file)"
  [[ -n "$f" ]] && read -r _ _ at _ 2>/dev/null <"$f.account"
  [[ "$at" =~ ^[0-9]+$ ]] && echo "$at"
  return 0
}

# spl_box_quota_borrow LANES_JSON ROW_ID HERE [NOW]: (LANES_JSON: the hub's
# {"lanes": [...]} or the lane map's merged rows array) while this box's usage ask
# is throttled (spl_box_quota_throttled), the claude reading of another box on
# the SAME login (its freshest live BOX-0 row's wka= names this box's account
# key), "claude:<pct>@<reset>~peer~<its read time>", the newest one whose
# reset is ahead and whose read (wkr=) is under LANE_QUOTA_CACHE_MAX_S (21600,
# the age a usage answer is kept across refused asks) old; else nothing.
spl_box_quota_borrow() {
  local now="${4:-$(date +%s)}" max="${LANE_QUOTA_CACHE_MAX_S:-21600}" acct
  [[ "$max" =~ ^[0-9]+$ ]] || max=21600
  [[ -n "$(spl_box_quota_throttled "$now")" ]] || return 0
  acct="$(spl_box_quota_acct)"
  [[ -n "$acct" ]] || return 0
  jq -r --arg id "$2" --arg here "$3" --arg a "claude:$acct" --argjson now "$now" --argjson max "$max" '
    def field($k): [capture("(^| )" + $k + "=(?<v>[^ ]*)")][0].v // "" | split(",");
    [(if type == "array" then . else .lanes // [] end)[] | select(.agent_id == $id and .state == "live" and (.age_s // -1) >= 0 and .agent_box != $here)]
    | group_by(.agent_box) | map(min_by(.age_s))
    | [.[] | (.scope // "") as $s | select(any($s | field("wka")[]; . == $a))
       | {w: ([$s | field("wk")[] | capture("^claude:(?<p>[0-9]{1,3})@(?<r>[0-9]+)$")][0]),
          t: ([$s | field("wkr")[] | capture("^claude:[a-z]+:(?<t>[0-9]+)$")][0].t)}
       | select(.w != null and .t != null) | {p: .w.p, r: (.w.r | tonumber), t: (.t | tonumber)}
       | select(.r > $now and $now - .t < $max)]
    | max_by(.t) // empty | "claude:\(.p)@\(.r)~peer~\(.t)"' <<<"${1:-{\}}" 2>/dev/null
  return 0
}

# spl_box_quota_grok_read [NOW]: grok's weekly usage from its own log
# (SPL-5432). grok shows its weekly % only in a footer or on its limit screen,
# so a box with no grok pane read "grok weekly unknown". The grok CLI fetches
# the account's credits config at start and now and then after, and logs each
# fetch to ~/.grok/logs/unified.jsonl as "billing: fetched credits config" with
# ctx.config.creditUsagePercent and currentPeriod {type, end} (grok 1.0.77; one box
# 2026-11-13: 110 fetches from 21 grok processes between 02:23Z and 09:33Z, 15
# -> 27 %). The log on stdin -> "<pct>@<period end>~billing~<the entry's epoch>"
# from its newest such entry, or nothing when there is none, its period is not
# USAGE_PERIOD_TYPE_WEEKLY. Its age is no reason to drop it (SPL-9959): usage
# only rises inside a week, so it counts until its week ends. A week that has
# ended with nothing read since reads "0@<the running week's end>~reset~<its
# start>": only a grok start makes a new entry, so "no reading" kept grok off a
# box whose week had restarted, until someone started one by hand.
# A week with nothing used yet logs NO creditUsagePercent (grok 1.0.92, sat
# 2026-11-28 22:18Z, period start 11-28 06:30Z: the zero is left out), so an
# entry without it but with currentPeriod.start reads 0; with neither it reads
# nothing, as before.
spl_box_quota_grok_read() {
  local now="${1:-$(date +%s)}"
  { grep -F '"billing: fetched credits config"' || true; } | tail -n 1 | TZ=UTC jq -r --argjson now "$now" '
    def ep: sub("\\.[0-9]+"; "") | sub("\\+00:00$"; "Z") | fromdateiso8601; # TZ=UTC jq
    (.ctx.config // {}) as $c
    | (if ($c.creditUsagePercent | type) == "number" then $c.creditUsagePercent
       elif $c.creditUsagePercent == null and (($c.currentPeriod.start // "") | type) == "string"
            and ($c.currentPeriod.start // "") != "" then 0
       else null end) as $pct
    | select(($pct | type) == "number" and ($c.currentPeriod.type // "") == "USAGE_PERIOD_TYPE_WEEKLY")
    | (.ts | ep) as $t | ($c.currentPeriod.end | ep) as $at
    | if $at > $now then "\([[$pct | floor, 100] | min, 0] | max)@\($at)~billing~\($t)"
      else (($now - $at) / 604800 | floor) as $n | "0@\($at + ($n + 1) * 604800)~reset~\($at + $n * 604800)" end' 2>/dev/null
  return 0
}

# spl_box_quota_grok_log [NOW]: spl_box_quota_grok_read of the agent user's
# ~/.grok/logs/unified.jsonl, read as that user (only the newest billing line
# leaves its shell). Seam (tests): LANE_QUOTA_GROK_LOG reads that file as this
# user; a test that fakes the panes (LANE_PANES_CMD) or the reading
# (LANE_QUOTA_CMD) without it reads nothing.
spl_box_quota_grok_log() {
  local now="${1:-$(date +%s)}"
  if [[ -n "${LANE_QUOTA_GROK_LOG:-}" ]]; then
    spl_box_quota_grok_read "$now" <"$LANE_QUOTA_GROK_LOG" 2>/dev/null; return 0
  fi
  [[ -z "${LANE_PANES_CMD:-}${LANE_QUOTA_CMD:-}" ]] || return 0
  declare -F spool_agent_exec >/dev/null ||
    source "$(dirname "${BASH_SOURCE[0]}")/../../../src/bash/features/spawn-agents/lib/spool-env.inc.sh"
  (
    [ -n "${SPOOL_AGENT_USER:-}" ] || SPOOL_ENV_NO_BINS=1 spool_env_resolve >/dev/null 2>&1
    SPOOL_RUN_AS_AGENT="${SPOOL_RUN_AS_AGENT:-su-dash}"
    spool_agent_exec 'grep -F "\"billing: fetched credits config\"" "$HOME/.grok/logs/unified.jsonl" | tail -n 1' </dev/null 2>/dev/null
  ) | spl_box_quota_grok_read "$now"
}

# spl_box_quota_here: THIS box's weekly usage as it shows NOW, "claude:96,grok:4"
# (the vendors read), "" when nothing shows one; with BOX_QUOTA_RESET=1 a known
# reset follows its % ("claude:96@1760688000"). Every read is also kept for
# spl_box_quota_known, so the alert's own call feeds the pick.
spl_box_quota_here() {
  local out
  out="$(spl_box_quota_read)"
  spl_box_quota_keep "$out" >/dev/null
  out="$(spl_box_quota_top "$out")"
  if [[ "${BOX_QUOTA_RESET:-0}" == 1 ]]; then echo "$out"; else sed -E 's/@[0-9]+//g' <<<"$out"; fi
}

# spl_box_quota_known: THIS box's last measured weekly usage, always with its
# reset when one is known ("claude:95@1760688000,grok:91"): a read now, merged
# with the kept ones (spl_box_quota_keep). "" = never measured, or expired.
spl_box_quota_known() {
  spl_box_quota_keep "$(spl_box_quota_read)"
}

# spl_box_quota_keep_file: the kept readings' file, one per box user (the pick
# hops to the desk user, the crons run as it). Seam (tests): LANE_QUOTA_STATE;
# a test that fakes the reading without it keeps nothing.
spl_box_quota_keep_file() {
  if [[ -n "${LANE_QUOTA_STATE:-}" ]]; then echo "$LANE_QUOTA_STATE"; return 0; fi
  [[ -z "${LANE_QUOTA_CMD:-}${LANE_PANES_CMD:-}" ]] || return 0
  echo "${XDG_STATE_HOME:-$HOME/.local/state}/csi-spl/weekly-quota-reading.tsv"
}

# spl_box_quota_outdated PCT SEEN LOGIN ACCOUNT JSON NOW [KEPT_KEY KEY]: exit 0 when a kept
# claude row (PCT, read at SEEN, under LOGIN) no longer says anything about
# ACCOUNT, the login now (SPL-4932: the owner raised the limit and swapped the
# login, sat held new lanes for hours on a kept 97 until it was removed by
# hand). JSON is spl_box_quota_claude_json's. Either
#   - the row names another login: any %, that login's usage is not this one's;
#   - a row that names none (kept before SPL-4932): the CLI fetched after the
#     row was read, under another tag than oauthAccount. The CLI tags a fetch
#     with its process's own account, so a process still on the old identity
#     tags the new login's number with the old account (sat, 13:58:09Z), and
#     spl_box_quota_cache_read rightly ignores that number;
#   - the same login fetched LESS after the row was read and the row is under
#     100: usage only climbs inside a week, so the limit moved. An old cache
#     (fetched before SEEN) never gets here, and neither does a kept 100, which
#     is the CLI's own limit banner: spl_box_quota_lifted answers for that one;
#   - (b29-01) KEPT_KEY, the login key the row was kept under, differs from
#     KEY, the credential's now (spl_box_quota_claude_key): a credential copied
#     in from another login, any %, whatever ACCOUNT says. A renewal of the
#     same login keeps the key; an unreadable credential (no KEY) and a row
#     kept before b29-01 (no KEPT_KEY) say nothing here.
# An unknown ACCOUNT (no ~/.claude.json, no login) lifts nothing else.
spl_box_quota_outdated() {
  local pct="$1" seen="$2" login="$3" acct="$4" json="$5" now="$6" tag="" at="" cur
  [[ -n "$pct" ]] || return 1
  [[ -n "${7:-}" && -n "${8:-}" && "$7" != "$8" ]] && return 0
  [[ -n "$acct" ]] || return 1
  [[ -n "$login" && "$login" != "$acct" ]] && return 0
  read -r tag at < <(jq -r '.cachedUsageUtilization | [(.accountUuid // "-"), ((.fetchedAtMs // 0) / 1000 | floor)] | @tsv' <<<"$json" 2>/dev/null) || true
  [[ "$at" =~ ^[0-9]+$ ]] && (( at > seen )) || return 1
  if [[ "$tag" != "$acct" ]]; then [[ -z "$login" && "$tag" != - ]]; return; fi
  # no age limit here: a fetch newer than the row says so however old it is
  cur="$(BOX_QUOTA_RESET=0 LANE_QUOTA_CACHE_MAX_S="$now" spl_box_quota_cache_read "$now" <<<"$json")"
  [[ "$cur" =~ ^[0-9]+$ ]] && (( pct < 100 && cur < pct ))
}

# spl_box_quota_keep READING: merge READING into the kept file, print the
# result as READING's form. Best effort: a file that cannot be written leaves
# the answer of this call right and the next call starts from the old file.
spl_box_quota_keep() {
  local f rows old now tmp lifted="" pct="" rst="" seen="" login="" json="" acct="" reading="$1" at top kkey="" key=""
  f="$(spl_box_quota_keep_file)"
  [[ -n "$f" ]] || { spl_box_quota_top "$1"; return 0; }
  now="$(date +%s)"
  # "-" holds an empty login or key: read splits on runs of blanks
  read -r pct rst seen login kkey < <(awk -F'\t' '$1 == "claude" && $2 ~ /^[0-9]+$/ && $4 ~ /^[0-9]+$/ {
    print $2, $3 + 0, $4, ($5 != "" ? $5 : "-"), ($10 != "" ? $10 : "-"); exit }' "$f" 2>/dev/null) || true
  [[ "$login" == - ]] && login=""
  [[ "$kkey" == - ]] && kkey=""
  if [[ -n "$pct" || "$1" == *claude:* ]]; then
    json="$(spl_box_quota_claude_json)"
    acct="$(jq -r '.oauthAccount.accountUuid // empty' <<<"$json" 2>/dev/null)"
    key="$(spl_box_quota_claude_key)"
  fi
  if spl_box_quota_outdated "$pct" "$seen" "$login" "$acct" "$json" "$now" "$kkey" "$key"; then lifted=claude
  elif [[ -n "$pct" ]] && (( pct >= 100 )) && spl_box_quota_lifted "$seen"; then lifted=claude
  elif [[ -n "$pct" ]] && (( pct >= $(spl_box_quota_max "${SPL_CNF:-}" claude) && rst > now )); then
    # a hold shows on no screen once a seat stops; the probe saying limited is
    # its re-read. Any limit counts, not only the weekly one (LC_LIMITED_RE):
    # a lane placed on a limited login stalls anyway, and the hold still ends
    # at the reset, on a lower fetch, or LAPSE_S after the last limited.
    at="$(spl_box_quota_probe_at limited)"
    top="$(spl_box_quota_top "$reading")"
    [[ ",$top" =~ ,claude:([0-9]+) ]] && (( BASH_REMATCH[1] > pct )) && pct="${BASH_REMATCH[1]}"
    [[ -n "$at" ]] && (( at > seen )) && reading="claude:$pct@$rst~probe~$at${reading:+,$reading}"
  fi
  reading="$(spl_box_quota_drop_stale "$reading" "$acct" "$json" "$now")"
  old="$(cat "$f" 2>/dev/null)"
  rows="$(spl_box_quota_merge "$reading" "$now" "${LANE_QUOTA_KEEP_S:-86400}" "$lifted" "$acct" "$(spl_box_quota_lapse_s)" "$key" <<<"$old" | sort)"
  spl_box_quota_note_lapsed "$f" "$old" "$rows" "$now" "$lifted"
  tmp="$f.tmp.$$"
  if mkdir -p "$(dirname "$f")" 2>/dev/null && { [[ -z "$rows" ]] || printf '%s\n' "$rows"; } 2>/dev/null >"$tmp"; then
    mv -f "$tmp" "$f" 2>/dev/null || rm -f "$tmp" 2>/dev/null
  fi
  [[ -n "$rows" ]] || return 0
  awk -F'\t' '{ printf "%s%s:%s%s", (NR > 1 ? "," : ""), $1, $2, ($3 != "" ? "@" $3 : "") } END { print "" }' <<<"$rows"
}

# spl_box_quota_merge READING NOW KEEP_S [LIFTED [ACCOUNT [LAPSE_S [KEY]]]]: the kept rows on stdin (kind
# TAB pct TAB reset epoch or empty TAB read at, a claude row then TAB the login it was
# read under: ACCOUNT, or its old one when ACCOUNT is unknown; then TAB source, and the
# newest lower reading seen since: TAB pct TAB read at TAB source; a claude row
# then TAB the login key it was kept under, KEY, or its old one when KEY is
# unknown: b29-01), the new rows on stdout. A reset that
# passed drops its row, and so does LAPSE_S with no re-read (SPL-4965); a row with no reset (grok names none) lasts KEEP_S,
# since nothing says when its week ends and a box held on it would never be
# measured again. A new reading replaces a kept one, except inside one reset
# week (the two resets under a day apart, a banner rounds it): there usage only
# climbs, so an older CLI cache read after a banner cannot lower it, and it does
# not refresh the row either. LIFTED
# (kinds, comma-separated; spl_box_quota_lifted, spl_box_quota_outdated) drops
# those kept rows first: the new reading stands alone. READING is
# spl_box_quota_read's: "read at" is the token's own time, never this tick's,
# and a later token of a kind only counts as that kind's lower reading. A token
# already past its reset or LAPSE_S is no reading at all: the next one of its
# kind is then the reading, so an old limit entry cannot take a fresh fetch with it.
# grok (SPL-9959): LAPSE_S does not apply, a reading stands until its week ends;
# a row whose week has ended becomes 0 % of the running week (source "reset"),
# and a banner first seen before that week began is no reading of it.
spl_box_quota_merge() {
  awk -F'\t' -v OFS='\t' -v live="$1" -v now="$2" -v keep="$3" -v lifted="${4:-}" -v acct="${5:-}" -v lapse="${6:-36000}" -v ckey="${7:-}" -v week=604800 '
    function old(k, t) { return k != "grok" && lapse > 0 && now - t >= lapse }
    function gone(k) {
      if (at[k] == "") return now - seen[k] >= keep
      return at[k] <= now || old(k, seen[k])
    }
    function lower(k, p, t, s) { if (t > seen[k] && t > lowt[k] + 0) { lowp[k] = p; lowt[k] = t; lows[k] = s } }
    NF >= 4 && $1 ~ /^[a-z]+$/ && $2 ~ /^[0-9]+$/ && $3 ~ /^[0-9]*$/ && $4 ~ /^[0-9]+$/ {
      pct[$1] = $2; at[$1] = $3; seen[$1] = $4; login[$1] = $5; src[$1] = $6; lowp[$1] = $7; lowt[$1] = $8; lows[$1] = $9; key[$1] = $10
    }
    END {
      k = "grok"
      if ((k in pct) && at[k] != "" && at[k] + 0 <= now) {
        seen[k] = at[k] + int((now - at[k]) / week) * week; at[k] = seen[k] + week
        pct[k] = 0; src[k] = "reset"; lowp[k] = lowt[k] = lows[k] = ""
      }
      for (k in pct) if (gone(k) || index("," lifted ",", "," k ",")) { delete pct[k]; delete lowp[k]; delete lowt[k]; delete lows[k]; delete src[k] }
      n = split(live, v, ",")
      for (i = 1; i <= n; i++) {
        if (v[i] !~ /^[a-z]+:[0-9]+(@[0-9]+)?(~[a-z]+~[0-9]+)?$/) continue
        m = split(v[i], tk, "~"); s = (m > 1 ? tk[2] : ""); t = (m > 1 ? tk[3] + 0 : now)
        split(tk[1], kv, ":"); k = kv[1]; m = split(kv[2], pa, "@"); p = pa[1]; a = (m > 1 ? pa[2] : "")
        if (a == "" && at[k] + 0 > now) { a = at[k]; if (k == "grok" && t < a - week) continue }
        if (a != "" && (a <= now || old(k, t))) continue
        if (k in first) { lower(k, p, t, s); continue }
        first[k] = 1
        if (k in pct && at[k] != "") {
          d = (a == "" ? 0 : a - at[k]); if (d < 0) d = -d
          if (d < 86400) {
            if (pct[k] + 0 > p + 0) { lower(k, p, t, s); p = pct[k]; t = seen[k]; s = src[k] }
            else if (t < seen[k]) { t = seen[k]; s = src[k] }
          }
        }
        if (!(k in pct) || t > seen[k] || p + 0 != pct[k] + 0) { delete lowp[k]; delete lowt[k]; delete lows[k] }
        pct[k] = p; at[k] = a; seen[k] = t; src[k] = s
      }
      if (acct != "") login["claude"] = acct
      if (ckey != "") key["claude"] = ckey
      for (k in pct) if (!gone(k)) {
        r = k OFS pct[k] OFS at[k] OFS seen[k] OFS login[k] OFS src[k] OFS lowp[k] OFS lowt[k] OFS lows[k] OFS key[k]
        sub(/\t+$/, "", r)
        print r
      }
    }'
}

# spl_box_quota_lapse_s: how long a kept reading with a reset stands with no
# re-read, LANE_QUOTA_LAPSE_S, default 10 h. Measured 10-27..11-07: after a
# reading at 90 % or over, the next same or higher one came within 0.83..5.92 h
# on sat (n=6) and 0.83..8.33 h on the main box (n=6, the longest a real climb to 100); under
# that a real limit would lapse.
spl_box_quota_lapse_s() {
  local v="${LANE_QUOTA_LAPSE_S:-36000}"
  [[ "$v" =~ ^[0-9]+$ ]] || v=36000
  echo "$v"
}

# spl_box_quota_note_lapsed FILE OLD_ROWS NEW_ROWS NOW LIFTED: a kept row at or
# over the threshold that lapsed with its reset still ahead, and that nothing at
# or over the threshold replaced, goes to FILE.lapsed (kind TAB pct TAB source
# TAB read at TAB the % this box reads now, if any) for do_spl_weekly_limit_alert:
# that box now takes lanes on a hold nobody disproved, and the alarm is what makes
# that visible. Unlocked: overlapping reads can each add the lapse, the alarm reads
# them as one by its first four fields. A FILE.lapsed that cannot be opened ends
# it at once and quietly (SPL-5257): the redirect would fail before awk reads,
# and a feeding printf still writing then hits a closed pipe ("write error:
# Broken pipe" when SIGPIPE is ignored, as under CI), so each feeder is
# silenced too. A kind with no weekly limit (spl_box_quota_unlimited, SPL-7666)
# held nothing, and a grok reading stands until its week ends (SPL-9959), so
# neither one's lapse is ever noted.
spl_box_quota_note_lapsed() {
  local lapse k cnf skip="grok${5:+,$5}"
  lapse="$(spl_box_quota_lapse_s)"
  (( lapse > 0 )) || return 0
  { : >>"$1.lapsed"; } 2>/dev/null || return 0
  cnf="$(spl_box_quota_cnf)"
  for k in $(cut -f1 <<<"$2" 2>/dev/null | sort -u); do
    spl_box_quota_unlimited "$cnf" "$k" && skip+="${skip:+,}$k"
  done
  awk -F'\t' -v OFS='\t' -v max="$(spl_box_quota_max "${SPL_CNF:-}")" -v now="$4" -v lapse="$lapse" -v lifted=",$skip," \
    -v marks="$(spl_box_quota_marks "${SPL_CNF:-}" "$(cut -f1 <<<"$2" 2>/dev/null)")" "$(spl_box_quota_marks_awk)"'
    FNR == NR { if (NF) cur[$1] = $2; next }
    { mx = ($1 in m) ? m[$1] : max }
    $2 + 0 >= mx && $3 + 0 > now && now - $4 >= lapse && !index(lifted, "," $1 ",") && cur[$1] + 0 < mx {
      print $1, $2, ($6 != "" ? $6 : "kept"), $4, cur[$1] }' <(printf '%s\n' "$3" 2>/dev/null) <(printf '%s\n' "$2" 2>/dev/null) 2>/dev/null >>"$1.lapsed" || true
  [[ -s "$1.lapsed" ]] || rm -f "$1.lapsed" 2>/dev/null
  return 0
}

# spl_box_quota_drop_stale READING ACCOUNT JSON NOW: READING without a claude
# banner that a newer measure already overrules: an old banner still on a pane
# must not re-keep its % (the gap SPL-4932 named). The same rule as for a kept
# row (spl_box_quota_outdated, spl_box_quota_lifted), from the banner's first
# sighting. A claude limit entry from the transcripts (~log~) written before
# the login's account key last changed (spl_box_quota_key_changed_at) is the
# old login's, and is dropped too (SPL-7806: the main box 2026-12-12, the old
# login's entry 13 s before the credential changed held the new one at 100).
# Any other reading passes.
spl_box_quota_drop_stale() {
  local t out="" pct rt kc
  kc="$(spl_box_quota_key_changed_at)"
  for t in ${1//,/ }; do
    if [[ "$t" =~ ^claude:([0-9]+)(@[0-9]+)?~banner~([0-9]+)$ ]]; then
      pct="${BASH_REMATCH[1]}" rt="${BASH_REMATCH[3]}"
      spl_box_quota_outdated "$pct" "$rt" "$2" "$2" "$3" "$4" && continue
      (( pct >= 100 )) && spl_box_quota_lifted "$rt" && continue
    elif [[ -n "$kc" && "$t" =~ ^claude:[0-9]+(@[0-9]+)?~log~([0-9]+)$ ]]; then
      (( BASH_REMATCH[2] < kc )) && continue
    fi
    out+="${out:+,}$t"
  done
  echo "$out"
}

# spl_box_quota_top READING: spl_box_quota_read's READING as the plain form
# "claude:96@<reset>,grok:4": each kind's first (highest) token, no source.
spl_box_quota_top() {
  local t k out="" seen=","
  for t in ${1//,/ }; do
    k="${t%%:*}"
    [[ "$seen" == *",$k,"* ]] && continue
    seen+="$k,"; out+="${out:+,}${t%%~*}"
  done
  echo "$out"
}

# spl_box_quota_wkr: the kept readings' source and read time, "claude:cache:<epoch>,...",
# the BOX-0 row's wkr= (its own field: a reader of wk= from before it still parses).
spl_box_quota_wkr() {
  local f
  f="$(spl_box_quota_keep_file)"
  [[ -n "$f" && -r "$f" ]] || return 0
  awk -F'\t' '{ printf "%s%s:%s:%s", (NR > 1 ? "," : ""), $1, ($6 != "" ? $6 : "kept"), $4 } END { if (NR) print "" }' "$f"
}

# spl_box_quota_disagree MAX [CNF]: the kept readings at or over MAX that a NEWER
# reading under MAX contradicts (with CNF, a kind with its own weekly mark,
# spl_box_quota_vendor_max, is held to that mark instead of MAX), one per line:
# kind TAB pct TAB source TAB read at TAB lower pct TAB its source TAB its read at.
# Usage only climbs inside a week, so that is a limit that moved or a screen
# that lies, and a hold stands on it (11-06: the alert read 0 % while the
# placer held on 97 % for over 2 h).
# A lower reading OLDER than the kept one is only lag, and says nothing.
spl_box_quota_disagree() {
  local f
  f="$(spl_box_quota_keep_file)"
  [[ -n "$f" && -r "$f" ]] || return 0
  awk -F'\t' -v OFS='\t' -v max="$1" -v marks="$(spl_box_quota_marks "${2:-}" "$(cut -f1 "$f")")" "$(spl_box_quota_marks_awk)"'
    { mx = ($1 in m) ? m[$1] : max }
    $2 + 0 >= mx && $7 != "" && $7 + 0 < mx && $8 + 0 > $4 + 0 {
    print $1, $2, ($6 != "" ? $6 : "kept"), $4, $7, ($9 != "" ? $9 : "kept"), $8 }' "$f"
}

# spl_box_quota_ago EPOCH [NOW]: "2h15m" since EPOCH.
spl_box_quota_ago() {
  local s=$(( ${2:-$(date +%s)} - $1 ))
  (( s < 0 )) && s=0
  if (( s >= 3600 )); then echo "$(( s / 3600 ))h$(( s % 3600 / 60 ))m"; else echo "$(( s / 60 ))m"; fi
}

# spl_box_quota_banner_dated: the banners on screen now on stdin (id TAB
# value), each with its first sighting appended (id TAB value TAB epoch). A
# banner has no time of its own and a pane keeps showing it, so the first tick
# that saw THAT value on THAT id is when it was read. A banner gone from the
# screen is forgotten. <kept file>.banners; no file (tests that keep nothing,
# no write access): dated now.
spl_box_quota_banner_dated() {
  local f now rows old=/dev/null
  f="$(spl_box_quota_keep_file)"
  now="$(date +%s)"
  [[ -n "$f" && -r "$f.banners" ]] && old="$f.banners"
  rows="$(awk -F'\t' -v OFS='\t' -v now="$now" 'FILENAME != "-" { if (NF == 3) d[$1 FS $2] = $3; next }
    NF >= 2 { print $1, $2, (($1 FS $2) in d ? d[$1 FS $2] : now) }' "$old" - 2>/dev/null)" || return 0
  [[ -z "$f" ]] || { mkdir -p "$(dirname "$f")" 2>/dev/null && printf '%s\n' "$rows" >"$f.banners.$$" 2>/dev/null &&
    mv -f "$f.banners.$$" "$f.banners" 2>/dev/null; } || true
  [[ -z "$rows" ]] || printf '%s\n' "$rows"
}

# spl_box_quota_read: the read itself, with where each number came from and
# when it was really read: "claude:97@<reset>~banner~<epoch>,claude:5@<reset>~cache~<epoch>",
# each kind highest first, a kind's lower readings after it (SPL-4965). Reads
# the box user's tmux (spl_lane_tm), claude's transcripts (spl_box_quota_log),
# claude's cached usage (spl_box_quota_cache), claude's usage endpoint
# (spl_box_quota_usage) and grok's billing log
# (spl_box_quota_grok_log, SPL-5432). Seam (tests): LANE_QUOTA_CMD
# prints the answer (no source: read now). A grok banner names no reset: it
# takes the billing log's, and one first seen before that week began is dropped
# (SPL-9959). A test that fakes the panes
# (LANE_PANES_CMD) reads only LANE_QUOTA_LOG_DIR; LANE_QUOTA_BANNERS_CMD prints
# the screen (vendor TAB id TAB value) in place of tmux.
spl_box_quota_read() {
  if [[ -n "${LANE_QUOTA_CMD:-}" ]]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    $LANE_QUOTA_CMD 2>/dev/null; return 0
  fi
  local now t
  now="$(date +%s)"
  {
    for t in "$(BOX_QUOTA_RESET=1 spl_box_quota_log "$now")" "$(BOX_QUOTA_RESET=1 spl_box_quota_cache "$now")" "$(spl_box_quota_usage "$now")"; do
      [[ -n "$t" ]] && echo "claude:$t"
    done
    t="$(spl_box_quota_grok_log "$now")"
    [[ -n "$t" ]] && echo "grok:$t"
    t="${t#*@}"
    spl_box_quota_banners "$now" | awk -F'~' -v at="${t%%~*}" '
      at == "" || !/^grok:[0-9]+~/ { print; next }
      $3 + 0 >= at - 604800 { print $1 "@" at "~" $2 "~" $3 }'
  } | awk -F'[:@~]' '{ print $1, $2 + 0, $NF, $0 }' | sort -k1,1 -k2,2nr -k3,3nr | awk '!s[$1, $2]++ { print $4 }' | paste -sd, -
}

# spl_box_quota_banners NOW: the banners on this box's panes as read tokens,
# "<vendor>:<pct>[@<reset>]~banner~<first sighting>" (spl_box_quota_banner_dated).
spl_box_quota_banners() {
  local vid value t0
  while IFS=$'\t' read -r vid value t0; do
    echo "${vid%%/*}:$value~banner~$t0"
  done < <(spl_box_quota_pane_values "$1" | awk -F'\t' -v OFS='\t' '{ print $1 "/" $2, $3 }' | spl_box_quota_banner_dated)
}

# spl_box_quota_pane_values NOW: vendor TAB id TAB value per agent pane showing
# a banner now, from the last 12 lines of its footer.
spl_box_quota_pane_values() {
  if [[ -n "${LANE_QUOTA_BANNERS_CMD:-}" ]]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    $LANE_QUOTA_BANNERS_CMD 2>/dev/null; return 0
  fi
  [[ -z "${LANE_PANES_CMD:-}" ]] || return 0
  local dead pane name id v pct
  declare -F spool_id_of_window_var >/dev/null ||
    source "$(dirname "${BASH_SOURCE[0]}")/../../../src/bash/features/spawn-agents/lib/spool-env.inc.sh"
  spl_lane_tm
  while read -r dead pane name; do
    [[ "$dead" == 0 ]] || continue
    spool_id_of_window_var id "$name"
    case "$id" in c-*|CLE-*) v=claude ;; g-*|GRK-*) v=grok ;; *) continue ;; esac
    pct="$(timeout 5 "${LANE_TM[@]}" capture-pane -p -t "$pane" 2>/dev/null | grep -v '^[[:space:]]*$' | tail -n 12 | BOX_QUOTA_RESET=1 spl_box_quota_parse "$v" "$1")"
    [[ "$pct" =~ ^[0-9]+(@[0-9]+)?$ ]] && printf '%s\t%s\t%s\n' "$v" "$id" "$pct"
  done < <(timeout 10 "${LANE_TM[@]}" list-panes -a -F '#{pane_dead} #{pane_id} #{window_name}' 2>/dev/null)
}

# spl_box_quota_live: spl_box_quota_read in the plain form.
spl_box_quota_live() {
  spl_box_quota_top "$(spl_box_quota_read)"
}

# spl_box_quota_max [CNF [KIND]]: the threshold, a whole % (default 90). With
# KIND: that vendor's own mark when one is set (spl_box_quota_vendor_max),
# which wins over the all-vendor weekly_max_pct.
spl_box_quota_max() {
  local v="${BOX_QUOTA_WEEKLY_MAX_PCT:-}" own
  own="$(spl_box_quota_vendor_max "${1:-}" "${2:-}")"
  [[ -n "$own" ]] && { echo "$own"; return 0; }
  [[ -z "$v" && -r "${1:-}" ]] && command -v yq >/dev/null && v="$(yq '.env.box.quota.weekly_max_pct // ""' "$1" 2>/dev/null)"
  [[ "$v" =~ ^[0-9]+$ ]] || v=90
  echo "$v"
}

# spl_box_quota_vendor_max CNF KIND: KIND's own weekly mark, a whole %, or
# nothing (SPL-5432, owner b122105a: "start utilizing grok once again and stop
# when its usage is at 95% on weekly limit"): cnf
# env.box.quota.vendor_weekly_max_pct.<kind>, env BOX_QUOTA_WEEKLY_MAX_PCT_<KIND>
# (upper case) overrides; an env that is not a number or is over 3 digits is
# unset, so the cnf's mark stands (SPL-5604: a typo never drops the owner's
# stop), and so is such a cnf value. A vendor with
# its own mark is never placed on an unknown reading (do_spl_box_pick): the mark
# is a stop the owner asked for, and "unknown" would place with no stop at all.
spl_box_quota_vendor_max() {
  local k="${2:-}" v="" ev
  [[ "$k" =~ ^[a-z]+$ ]] || return 0
  ev="BOX_QUOTA_WEEKLY_MAX_PCT_${k^^}"
  v="${!ev:-}"
  [[ "$v" =~ ^[0-9]{1,3}$ ]] || v=""
  [[ -z "$v" && -r "${1:-}" ]] && command -v yq >/dev/null && v="$(yq ".env.box.quota.vendor_weekly_max_pct.$k // \"\"" "$1" 2>/dev/null)"
  [[ "$v" =~ ^[0-9]{1,3}$ ]] && echo "$(( 10#$v ))"
  return 0
}

# spl_box_quota_unlimited CNF KIND: true when KIND has no weekly limit, cnf
# env.box.quota.vendor_no_weekly_limit lists it (SPL-7137, owner HUM-10 msg
# cbe8d766 on grok: "it does not have weekly limit"). Its reading
# then never holds a lane of KIND (do_spl_box_pick), whatever its mark.
spl_box_quota_unlimited() {
  [[ "${2:-}" =~ ^[a-z]+$ && -r "${1:-}" ]] && command -v yq >/dev/null || return 1
  [[ "$(yq "[.env.box.quota.vendor_no_weekly_limit // [] | .[] | select(. == \"$2\")] | length > 0" "$1" 2>/dev/null)" == true ]]
}

# spl_box_quota_strict CNF KIND: "true" when a box with no reading of KIND is
# held too (KIND has its own weekly mark, SPL-5432), else "false".
spl_box_quota_strict() {
  if [[ -n "$(spl_box_quota_vendor_max "${1:-}" "${2:-}")" ]]; then echo true; else echo false; fi
}

# spl_box_quota_held_jq: the jq def weekly_held($pct; $max; $strict), the ONE
# rule whether a box is held for a kind on its weekly use: $max null (no weekly
# limit) holds at 100 % only, no reading ($pct null) holds when $strict, a
# reading holds at $max. Asked by the pick (spl_box_pick_decide) and by
# spl_box_quota_held.
spl_box_quota_held_jq() {
  printf '%s' 'def weekly_held($pct; $max; $strict): if $max == null then ($pct != null and $pct >= 100) elif $pct == null then $strict else $pct >= $max end;'
}

# spl_box_quota_held CNF KIND PCT: exit 0 when the pick holds a new lane of KIND
# on a box that reads PCT ("" = no reading), by the pick's own rule and marks.
spl_box_quota_held() {
  local max=null
  spl_box_quota_unlimited "$1" "$2" || max="$(spl_box_quota_max "$1" "$2")"
  jq -ne --argjson p "${3:-null}" --argjson m "$max" --argjson s "$(spl_box_quota_strict "$1" "$2")" \
    "$(spl_box_quota_held_jq)"'weekly_held($p; $m; $s)' >/dev/null
}

# spl_box_quota_cnf: the cnf the weekly alarms read for vendor_no_weekly_limit:
# SPL_CNF, else (a box in local lane mode) the one the box pick reads, from
# PROJ_PATH <org>-<app>-orc and APP_PATH. Nothing when neither names one.
spl_box_quota_cnf() {
  local cnf="${SPL_CNF:-}"
  [[ -n "$cnf" || ! "$(basename "${PROJ_PATH:-}")" =~ ^([a-z]+-[a-z]+)-orc$ ]] ||
    cnf="${APP_PATH:-}/${BASH_REMATCH[1]}-cnf/${BASH_REMATCH[1]}/all.env.yaml"
  printf '%s' "$cnf"
}

# spl_box_quota_marks CNF KINDS: "kind=mark ..." for each of KINDS (whitespace
# separated, a repeat once) with its own weekly mark (spl_box_quota_vendor_max),
# for the awk readers that hold each kind to its own stop: the hold re-read, the
# lapse and the disagree alarm (SPL-5604, review N2 of SPL-5432). A kind with no
# mark is left out: its reader falls back to weekly_max_pct.
spl_box_quota_marks() {
  local k v out="" seen=" "
  for k in $2; do
    [[ "$seen" == *" $k "* ]] && continue
    seen+="$k "
    v="$(spl_box_quota_vendor_max "${1:-}" "$k")"
    [[ -n "$v" ]] && out+="${out:+ }$k=$v"
  done
  echo "$out"
}
# spl_box_quota_marks_awk: the awk BEGIN block that loads spl_box_quota_marks's
# -v marks into m[kind]. A function, not a top-level constant: a top-level
# statement makes the run.sh index source this file eager (SPL-5620,
# run-eager-files.tst.sh MAX_EAGER).
spl_box_quota_marks_awk() {
  echo 'BEGIN { n = split(marks, a, " "); for (i = 1; i <= n; i++) { split(a[i], kv, "="); m[kv[1]] = kv[2] } }'
}

# spl_box_quota_seat_max [CNF [KIND]]: the weekly mark of a logged review seat (SPL-4966;
# spec 146, what-broke-20261106 section 7 item 3), a whole %: cnf
# env.box.quota.review_seat_max_pct, env BOX_QUOTA_REVIEW_SEAT_MAX_PCT overrides.
# A seat finishes work already written, so it passes the hold between
# weekly_max_pct and this mark. Who is one: spl_spawn_place_seat_pass, by slug, log
# and heading; nothing proves the lane only reads. Why 95: usage rose 1.4 points an hour on
# 11-06 (81 at 02:25, 97 at 13:55; n=1 day), so 95 leaves about 3.5 h. That is no
# guarantee: after a reading of 90+ the next one came 0.83..5.92 h later (sat, n=6),
# so 3 of those 6 gaps fit and a seat can still reach the limit. Then the vendor
# refuses the turn, the CLI's banner reads 100, nothing more is placed and the seat
# stalls like any lane. Never over 99, even when weekly_max_pct is: a login at 100
# answers no turn. Else never under weekly_max_pct; unset, not a number or over 3
# digits (bash arithmetic wraps) = weekly_max_pct: no pass.
spl_box_quota_seat_max() {
  local v="${BOX_QUOTA_REVIEW_SEAT_MAX_PCT:-}" max
  max="$(spl_box_quota_max "${1:-}" "${2:-}")"
  [[ -z "$v" && -r "${1:-}" ]] && command -v yq >/dev/null && v="$(yq '.env.box.quota.review_seat_max_pct // ""' "$1" 2>/dev/null)"
  [[ "$max" =~ ^[0-9]{1,3}$ ]] || max=99
  [[ "$v" =~ ^[0-9]{1,3}$ ]] || v="$max"
  (( 10#$v < 10#$max )) && v="$max"
  (( 10#$v > 99 )) && v=99
  echo "$(( 10#$v ))"
}

# spl_box_quota_from_rows LANES_JSON ROW_ID MAX_AGE_S KIND [HERE HERE_WK]:
# KIND's weekly usage per box as {"<box>": pct}, from each box's freshest live
# BOX-0 row, scope field wk=<kind>:<pct>[@<reset epoch>],...; HERE_WK (this
# box's spl_box_quota_known) replaces this box's row. A box without a reading
# is absent: unknown. So is a reading whose reset passed, and one with no reset
# on a row MAX_AGE_S old or older; a reset ahead holds whatever the row's age.
spl_box_quota_from_rows() {
  jq -c --arg id "$2" --argjson max "$3" --arg k "$4" --arg here "${5:-}" --arg hw "${6:-}" '
    def pct($aged): split(",") | map(capture("^(?<v>[a-z]+):(?<p>[0-9]{1,3})(@(?<at>[0-9]+))?$")) | map(select(.v == $k))[0]
      | if . == null then null
        elif (.at // "") == "" then (if $aged then null else .p | tonumber end)
        elif (.at | tonumber) <= now then null
        else .p | tonumber end;
    [(.lanes // [])[] | select(.agent_id == $id and .state == "live" and (.age_s // -1) >= 0)]
    | group_by(.agent_box) | map(min_by(.age_s))
    | map({key: .agent_box, value: ((.age_s >= $max) as $aged | (.scope // "") | [capture("(^| )wk=(?<w>[^ ]*)")][0].w // "" | pct($aged))})
    | from_entries
    | if $here != "" then .[$here] = ($hw | pct(false)) else . end
    | with_entries(select(.value != null))' <<<"${1:-{\}}" 2>/dev/null || echo '{}'
}

# spl_box_quota_why_from_rows LANES_JSON ROW_ID KIND [HERE HERE_WKR]: where each
# box's KIND reading came from, {"<box>": {"src": "cache", "at": <epoch>}}, from
# the wkr= of its freshest live BOX-0 row (spl_box_quota_wkr); HERE_WKR replaces
# this box's. A box whose row names none (no wkr= yet) is absent.
spl_box_quota_why_from_rows() {
  jq -c --arg id "$2" --arg k "$3" --arg here "${4:-}" --arg hw "${5:-}" '
    def why: split(",") | map(capture("^(?<v>[a-z]+):(?<src>[a-z]+):(?<at>[0-9]+)$")) | map(select(.v == $k))[0]
      | if . == null then null else {src, at: (.at | tonumber)} end;
    [(.lanes // [])[] | select(.agent_id == $id and .state == "live" and (.age_s // -1) >= 0)]
    | group_by(.agent_box) | map(min_by(.age_s))
    | map({key: .agent_box, value: ((.scope // "") | [capture("(^| )wkr=(?<w>[^ ]*)")][0].w // "" | why)})
    | from_entries
    | if $here != "" then .[$here] = ($hw | why) else . end
    | with_entries(select(.value != null))' <<<"${1:-{\}}" 2>/dev/null || echo '{}'
}

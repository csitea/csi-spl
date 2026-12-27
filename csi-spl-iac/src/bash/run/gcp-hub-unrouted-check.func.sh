#!/bin/bash
#------------------------------------------------------------------------------
# @description READ-ONLY live check of the hub's un-routed watch (SPL-7025,
# @description SPL-6957 finding 1, spec 146). On prd 2026-12-01 Cloud Run
# @description stopped routing to two hub instances, both lived on holding
# @description their open sockets, and with max_instances 2 the front end
# @description answered 939 requests 429 until one ended. The hub now closes
# @description its sockets UNROUTED_AFTER_S after its last routed request.
# @description Reads, as the env's project SA in a private gcloud config, the
# @description hub's own 'http' lines (their start = time - dur), its 'hub
# @description draining' and 'hub unrouted: closing sockets' lines, each
# @description instance's STARTUP probe line and the front end's 429s in
# @description [SINCE, UNTIL + READ_PAD_S], then prints per instance: started,
# @description last routed request (the container's own probe, GET /healthz
# @description on a loopback host, is not routed), held until (the end of its
# @description last routed request), held_s, the unrouted close, draining and
# @description last line. FAILS (rc 3) when an instance held a request more
# @description than UNROUTED_AFTER_S + MARGIN_S after its last routed one
# @description while another instance was starting or the front end answered
# @description 429 in that excess. Mutates nothing.
# @param ENV (required) - dev or prd
# @param SINCE (optional) - RFC3339 time or a duration like 30m, 2h, 1d (default 30m)
# @param UNTIL (optional) - RFC3339 time, the window end (default: now)
# @param UNROUTED_AFTER_S (optional) - the hub's SPOOL_HUB_WS_UNROUTED_AFTER in seconds (default 60)
# @param MARGIN_S (optional) - slack over UNROUTED_AFTER_S before a hold counts (default 30)
# @param READ_PAD_S (optional) - seconds read past UNTIL, so a socket open at UNTIL is seen ending (default 600, the request timeout)
# @param HUB_UNROUTED_LIMIT (optional) - max log entries read (default 300000)
# @example ENV=prd SINCE=2026-12-01T09:20:00Z UNTIL=2026-12-01T09:35:00Z ./run -a do_gcp_hub_unrouted_check
#------------------------------------------------------------------------------
# shellcheck source=../../../lib/bash/funcs/gcp-temp-sdk-config.func.sh
declare -F spl_gcp_temp_sdk_config >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/gcp-temp-sdk-config.func.sh"
# shellcheck source=./gcp-hub-instance-health.func.sh
declare -F _spl_hub_health_time >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/gcp-hub-instance-health.func.sh"
do_gcp_hub_unrouted_check() {
  local _spl_sdk_saved _spl_sdk_dir
  local w="${UNROUTED_AFTER_S:-60}" margin="${MARGIN_S:-30}" pad="${READ_PAD_S:-600}"
  local limit="${HUB_UNROUTED_LIMIT:-300000}" since until="" read_until=""
  local v
  for v in "UNROUTED_AFTER_S=$w" "MARGIN_S=$margin" "READ_PAD_S=$pad"; do
    [[ "${v#*=}" =~ ^[0-9]+$ ]] || { do_log "FATAL ${v%%=*} must be a whole number of seconds, got: '${v#*=}'"; return 2; }
  done
  ((w > 0)) || { do_log "FATAL UNROUTED_AFTER_S must be positive: the watch is off at 0, nothing to check"; return 2; }
  [[ "$limit" =~ ^[1-9][0-9]*$ ]] || { do_log "FATAL HUB_UNROUTED_LIMIT must be a positive integer, got: '$limit'"; return 2; }
  since="$(_spl_hub_health_time "${SINCE:-30m}")" || { do_log "FATAL SINCE must be RFC3339 or <n>m|h|d, got: '${SINCE:-}'"; return 2; }
  if [[ -n "${UNTIL:-}" ]]; then
    [[ "$UNTIL" == *T* ]] && until="$(_spl_hub_health_time "$UNTIL")" ||
      { do_log "FATAL UNTIL must be an RFC3339 time, got: '$UNTIL'"; return 2; }
    read_until="$(date -u -d "$until + $pad seconds" +%Y-%m-%dT%H:%M:%SZ)"
  fi
  spl_gcp_temp_sdk_config || return 1
  trap 'spl_gcp_temp_sdk_config_restore; trap - RETURN' RETURN

  do_require_bin yq jq || return 1
  do_gcp_spl_proj_id || return 1
  local p="$PROJ_ID" cnf="$_spl_sdk_dir/cnf.yaml" svc
  do_spl_merged_cnf "$APP_PATH/$ORG-$APP-cnf/$ORG-$APP" "$ENV" "$cnf" || return 1
  svc="$(yq -r '.env.hub.service_name // ""' "$cnf")"
  [[ -n "$svc" ]] || { do_log "FATAL the $ENV cnf has no env.hub.service_name"; return 1; }
  do_gcp_pin_account || return 1

  local raw="$_spl_sdk_dir/entries.json" n
  _spl_hub_unrouted_read "$p" "$svc" "$since" "$read_until" "$limit" "$raw" || return 1
  n="$(jq 'length' "$raw" 2>/dev/null)" && [[ "$n" =~ ^[0-9]+$ ]] ||
    { do_log "FATAL gcloud logging read returned no JSON array"; return 1; }
  ((n < limit)) || do_log "WARN read $n entries = HUB_UNROUTED_LIMIT: the window is truncated, last routed times may be early"
  [[ -n "$until" ]] || do_log "WARN no UNTIL: a socket still open now is unseen, its instance's last routed request may read early"
  echo "# hub unrouted check: $svc ($p), $since .. ${until:-now} (read to ${read_until:-now}), $n log entries, W=${w}s margin=${margin}s"
  _spl_hub_unrouted_rows "$raw" "$w" "$margin" "$since"
}

# _spl_hub_unrouted_read <project> <service> <since> <until|""> <limit> <out>
# One read: the hub's http / draining / unrouted lines, the STARTUP probe
# lines and the front end's 429s (no instance), as a JSON array.
_spl_hub_unrouted_read() {
  local p="$1" svc="$2" since="$3" until="$4" limit="$5" out="$6"
  local filter="resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"$svc\" AND timestamp>=\"$since\""
  [[ -n "$until" ]] && filter+=" AND timestamp<=\"$until\""
  filter+=" AND (jsonPayload.message=(\"http\" OR \"hub draining\" OR \"hub unrouted: closing sockets\")"
  filter+=" OR (logName=\"projects/$p/logs/run.googleapis.com%2Fvarlog%2Fsystem\" AND textPayload:\"STARTUP HTTP probe succeeded\")"
  filter+=" OR (logName=\"projects/$p/logs/run.googleapis.com%2Frequests\" AND httpRequest.status=429))"
  local fields='json(timestamp,resource.labels.revision_name,labels.instanceId,jsonPayload.message,jsonPayload.path,jsonPayload.host,jsonPayload.dur,textPayload,httpRequest.status)'
  do_log "INFO reading $svc in $p, $since .. ${until:-now} (limit $limit) as $GCP_ACCOUNT"
  gcloud logging read "$filter" --project="$p" --account="$GCP_ACCOUNT" --limit="$limit" \
    --format="$fields" >"$out" 2>"$out.err" ||
    { do_log "FATAL gcloud logging read failed: $(head -c 300 "$out.err")"; return 1; }
}

# _spl_hub_unrouted_rows <entries.json> <w> <margin> <since> -> the
# table, a FAIL line per instance that held a slot it should have freed, and
# the verdict; rc 3 on any FAIL. An instance id is shown by its last 8 chars.
_spl_hub_unrouted_rows() {
  local out rc
  out="$(TZ=UTC jq -r --argjson w "$2" --argjson m "$3" --arg since "$4" -f /dev/stdin "$1" <<'JQ'
def t: (sub("\\.[0-9]+"; "") | fromdateiso8601) + ((capture("\\.(?<f>[0-9]+)") | "0." + .f | tonumber) // 0); # TZ=UTC jq
def iso: if . == null then "-" else todate end;
def probe: (.p == "/healthz" or .p == "/v1/health") and (.h | test("^(127\\.|localhost|\\[?::1)"));
($since | t) as $s0
| map({inst: (.labels.instanceId // ""), rev: (.resource.labels.revision_name // "?"), at: (.timestamp | t),
       msg: (.jsonPayload.message // ""), p: (.jsonPayload.path // ""), h: (.jsonPayload.host // ""),
       dur: ((.jsonPayload.dur // 0) / 1000), txt: (.textPayload // ""), st: (.httpRequest.status // 0)})
| (map(select(.txt | startswith("STARTUP"))) | map({inst, at})) as $starts
| (map(select(.inst == "" and .st == 429)) | map(.at)) as $e429
| map(select(.inst != "")) | group_by(.inst)
| map((map(select(.msg == "http" and (probe | not)))) as $r
    | {inst: .[0].inst, rev: .[0].rev,
       started: (map(select(.txt | startswith("STARTUP"))) | map(.at) | min),
       routed: ($r | map(.at - .dur) | max), held: ($r | map(.at) | max),
       unrouted: (map(select(.msg == "hub unrouted: closing sockets")) | map(.at) | min),
       draining: (map(select(.msg == "hub draining")) | map(.at) | min), last: (map(.at) | max)})
| map(select(.routed != null and .routed >= $s0))
| map(. as $i | ($i.routed + $w + $m) as $x
    | $i + {held_s: (($i.held - $i.routed) | floor),
            pressure: (($starts | map(select(.inst != $i.inst and .at >= $x and .at <= $i.held + 10)) | length)
                       + ($e429 | map(select(. >= $x and . <= $i.held)) | length))}
    | . + {fail: (.held_s > $w + $m and .pressure > 0)})
| sort_by(.routed)
| (["revision", "instance_8", "started", "last_routed", "held_until", "held_s", "unrouted_close", "draining", "last_line", "pressure"] | @tsv),
  (.[] | [.rev, .inst[-8:], (.started | iso), (.routed | floor | iso), (.held | iso), .held_s, (.unrouted | iso), (.draining | iso), (.last | iso), .pressure] | map(tostring) | @tsv),
  (.[] | select(.fail) | "FAIL instance \(.inst) held a request \(.held_s) s after its last routed one (\(.routed | floor | iso)), over W+margin \($w + $m) s, with \(.pressure) start(s) or 429(s) waiting"),
  (if any(.[]; .fail) then "VERDICT FAIL \(map(select(.fail)) | length) of \(length) instance(s)" else "VERDICT OK \(length) instance(s), none held past W+margin under pressure" end)
JQ
)" || { do_log "FATAL the entries do not parse"; return 1; }
  echo "$out"
  rc=0
  grep -q '^VERDICT FAIL' <<<"$out" && rc=3
  return "$rc"
}

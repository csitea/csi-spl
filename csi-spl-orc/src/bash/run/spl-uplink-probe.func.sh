#!/bin/bash
#------------------------------------------------------------------------------
# @description Measure this box's uplink WHILE it is down (a box dropped out of
# @description the fleet 3 times on 2026-10-12; every outage was measured after
# @description the link had healed). One run = ONE sample, at most ~15 s:
# @description   1. ping -c 3 -W 1 -w 4 the default route's gateway -> loss %
# @description   2. getent hosts <hub API host>, under timeout 5
# @description   3. a TCP connect to <hub API host>:443, under timeout 5
# @description   4. 10 pings, 0.2 s apart, to an address outside the home
# @description      network (cnf env.box.uplink_probe.ping_target), beside
# @description      step 1 and cut after 4 s (5 s when ping ignores that)
# @description appended as one TSV line to <dir>/<box>.tsv:
# @description   <ISO-UTC> gw_loss_pct dns_ok dns_ms tcp_ok tcp_ms iface
# @description   loss_pct max_rtt_ms
# @description loss_pct / max_rtt_ms (SPL-10307; lines from before have 7
# @description columns) are the lost packets and the slowest round trip of
# @description step 4, or `-` when nothing was measured (no target in the cnf,
# @description ping missing or not permitted, no route) or nothing came back.
# @description dns_ok / tcp_ok are 1 or 0, or `-` when the hub host is unknown
# @description (the cnf could not be read: not a network fault). Samples older
# @description than 7 days are dropped. It only measures: no network change.
# @description In probe mode a down link never fails the probe: it exits 0.
# @description A config fault does, FATAL with rc 1: a dir it cannot derive,
# @description a box id that is not a plain name, or an UPLINK_PROBE_CMD other
# @description than probe, report or dns. Its cron (row uplink-probe of
# @description cnf/box-crons/box-crons.manifest) logs that FATAL and `WARN
# @description do_spl_uplink_probe rc=1` to its cron.log, then exits 0.
# @description
# @description UPLINK_PROBE_CMD=report prints the outage windows of the last
# @description UPLINK_PROBE_HOURS: runs of consecutive samples whose DNS lookup
# @description or TCP connect failed, each with its span and which check
# @description failed, then the count and the longest window. Gateway loss
# @description alone is NOT down (a cloud VM's virtual gateway may drop ICMP:
# @description sat's first sample read 100% loss with DNS and TCP fine); it
# @description is counted on its own, as gw_loss_100, and a gateway that never
# @description answered in the window reads `gateway: no answer`. Lost packets
# @description (pkt_loss) are not down either: their own line counts the samples
# @description with loss and names the worst. This is what an orchestrator reads.
# @description
# @description UPLINK_PROBE_CMD=dns asks ONE question, for the spawn gate
# @description (spawn-window.sh HUB DNS, SPL-4253): does this box resolve the
# @description hub API host now, within UPLINK_DNS_TIMEOUT_S? One line, no
# @description sample kept: `uplink-dns ok <host> <ms>ms` rc 0, `uplink-dns
# @description FAIL <host>: ...` rc 1; no hub host (cnf unreadable) is
# @description `uplink-dns unknown ...` rc 0: not a network fault.
# @description
# @description The hub API host is cnf env.dns.api_fqdn of ENV, the value
# @description do_spl_desk_cnf makes the desk's SPL_HUB_URL from
# @description (lib/bash/funcs/spl-cloud-cnf.func.sh): no literal host here.
# @param UPLINK_PROBE_CMD (optional) - probe (default) | report | dns
# @param UPLINK_DNS_TIMEOUT_S (optional) - dns: the lookup's timeout, 1..99 s, default 5
# @param UPLINK_PROBE_HOURS (optional) - report: the last N hours, default 24
# @param UPLINK_PROBE_DIR (optional) - default <BOX_CRONS_STATE_DIR, else
# @param   SPL_VAR_APP_DIR (spl_run_paths)>/uplink-probe; probe and report
# @param   fail when none is known
# @param UPLINK_PROBE_BOX (optional) - default the box id (spl_desk_box_default)
# @param ENV (optional) - dev | prd, the hub to reach; default prd
# @param UPLINK_HUB_HOST (optional) - the host to resolve and connect to,
# @param   instead of the cnf's
# @param UPLINK_PING_TARGET (optional) - the address of step 4, instead of the cnf's
# @param UPLINK_PROBE_NOW (optional) - epoch seconds for "now" (tests)
# @param UPLINK_ROUTE_CMD / UPLINK_PING_CMD / UPLINK_GETENT_CMD /
# @param   UPLINK_TCP_CMD (optional) - replace `ip -4 route show default`,
# @param   `ping`, `getent` and the /dev/tcp connect (tests)
# @example ./run -a do_spl_uplink_probe
# @example UPLINK_PROBE_CMD=report ./run -a do_spl_uplink_probe
# @example UPLINK_PROBE_CMD=dns ENV=prd ./run -a do_spl_uplink_probe
# @example UPLINK_PROBE_CMD=report UPLINK_PROBE_HOURS=6 UPLINK_PROBE_BOX=<box> ./run -a do_spl_uplink_probe
#------------------------------------------------------------------------------
do_spl_uplink_probe() {
  local cmd="${UPLINK_PROBE_CMD:-probe}" dir box file
  [[ "$cmd" != dns ]] || { spl_uplink_dns_check; return; }
  spl_uplink_probe_dir dir || return 1
  box="${UPLINK_PROBE_BOX:-$(spl_desk_box_default)}"
  [[ "$box" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || { do_log "FATAL the box id '$box' is not a plain name (set UPLINK_PROBE_BOX)"; return 1; }
  file="$dir/$box.tsv"
  case "$cmd" in
    probe) spl_uplink_sample "$file"; return 0 ;;
    report) spl_uplink_report "$file" "${UPLINK_PROBE_HOURS:-24}" "$box" ;;
    *) do_log "FATAL UPLINK_PROBE_CMD must be probe or report, got: '$cmd'"; return 1 ;;
  esac
}

# spl_uplink_probe_dir <var> - sets var to UPLINK_PROBE_DIR, else
# <BOX_CRONS_STATE_DIR, else SPL_VAR_APP_DIR>/uplink-probe (spl_run_paths,
# sourced on the first call so the ./run loader keeps this file lazy; no
# literal box path); rc 1 with a FATAL line when none is known.
spl_uplink_probe_dir() {
  local root="${BOX_CRONS_STATE_DIR:-}"
  if [[ -n "${UPLINK_PROBE_DIR:-}" ]]; then printf -v "$1" '%s' "$UPLINK_PROBE_DIR"; return 0; fi
  if [[ -z "$root" ]]; then
    declare -F spl_run_paths >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../lib/bash/funcs/spl-run-paths.func.sh"
    spl_run_paths && root="${SPL_VAR_APP_DIR:-}"
  fi
  [[ -n "$root" ]] || { do_log "FATAL cannot derive the uplink probe dir (no tree for spl_run_paths): set UPLINK_PROBE_DIR or BOX_CRONS_STATE_DIR"; return 1; }
  printf -v "$1" '%s' "$root/uplink-probe"
}

# spl_uplink_iso <epoch> - prints the epoch as <ISO-UTC> (no fork)
spl_uplink_iso() { TZ=UTC printf '%(%Y-%m-%dT%H:%M:%SZ)T' "$1"; }

# spl_uplink_now - epoch seconds, UPLINK_PROBE_NOW when set
spl_uplink_now() { printf '%s' "${UPLINK_PROBE_NOW:-${EPOCHSECONDS:-$(date +%s)}}"; }

# spl_uplink_ms - a millisecond wall clock (no fork)
spl_uplink_ms() { local t="${EPOCHREALTIME/[.,]/}"; printf '%s' "$((10#$t / 1000))"; }

# spl_uplink_hub_host - the hub API host: UPLINK_HUB_HOST, else cnf
# env.dns.api_fqdn of ENV (default prd). Empty when the cnf cannot be read.
spl_uplink_hub_host() {
  local h
  read -r h _ <<<"${UPLINK_HUB_HOST:-}"
  [[ -n "$h" ]] || read -r h _ <<<"$(spl_uplink_targets)"
  [[ "$h" == - ]] || printf '%s' "$h"
}

# spl_uplink_targets - prints "<hub API host> <ping target>", from their env
# vars, else from ONE read of the cnf of ENV (default prd); `-` = unknown.
# An empty or blank value is unknown; one per line, so none takes the other's place
spl_uplink_targets() {
  local h p e="${ENV:-prd}" ch="" cp=""
  read -r h _ <<<"${UPLINK_HUB_HOST:-}"; read -r p _ <<<"${UPLINK_PING_TARGET:-}"
  if [[ -z "$h" || -z "$p" ]]; then
    { read -r ch; read -r cp || true; } <<<"$(
      ENV="$e" do_spl_cloud_cnf >/dev/null 2>&1 || exit 0
      yq -r '(.env.dns.api_fqdn // "-"), (.env.box.uplink_probe.ping_target // "-")' "$SPL_CNF" 2>/dev/null
    )"
    [[ "$ch" =~ ^[A-Za-z0-9.-]+$ ]] || ch=-
  fi
  h="${h:-$ch}"; p="${p:-$cp}"
  [[ "$p" =~ ^[A-Za-z0-9][A-Za-z0-9.:-]*$ ]] || p=-
  printf '%s %s' "$h" "$p"
}

# spl_uplink_ping_far <target> - prints "<loss %> <slowest round trip ms>" of
# 10 pings, `-` for what was not measured; 5 s at most. No ping -w: with it,
# -c counts replies, and a packet still on its way reads as lost.
spl_uplink_ping_far() {
  local out="" loss=- rtt=-
  [[ "$1" == - ]] || out="$(timeout -s INT -k 1 4 ${UPLINK_PING_CMD:-ping} -n -q -c 10 -i 0.2 -W 1 "$1" 2>&1)" || true
  [[ "$out" =~ ([0-9]+)(\.[0-9]+)?%\ packet\ loss ]] && loss="${BASH_REMATCH[1]}"
  [[ "$out" =~ \ =\ [0-9.]+/[0-9.]+/([0-9]+) ]] && rtt="${BASH_REMATCH[1]}"
  printf '%s %s\n' "$loss" "$rtt"
}

# spl_uplink_dns_check - UPLINK_PROBE_CMD=dns: this box resolves the hub API
# host within UPLINK_DNS_TIMEOUT_S (rc 0), or not (rc 1); unknown host rc 0
spl_uplink_dns_check() {
  local host t="${UPLINK_DNS_TIMEOUT_S:-5}" t0
  local -a getent
  [[ "$t" =~ ^[1-9][0-9]?$ ]] || { do_log "FATAL UPLINK_DNS_TIMEOUT_S must be 1..99 s, got: '$t'"; return 2; }
  read -ra getent <<<"${UPLINK_GETENT_CMD:-getent}"
  host="$(spl_uplink_hub_host)"
  [[ -n "$host" ]] || { echo "uplink-dns unknown: no hub API host (cnf env.dns.api_fqdn of ENV=${ENV:-prd} unreadable): not judged"; return 0; }
  t0="$(spl_uplink_ms)"
  if timeout "$t" "${getent[@]}" hosts "$host" >/dev/null 2>&1; then
    echo "uplink-dns ok $host $(( $(spl_uplink_ms) - t0 ))ms"; return 0
  fi
  echo "uplink-dns FAIL $host: no DNS answer within ${t}s"
  return 1
}

# spl_uplink_gateway - prints "<gw> <iface>" of the default route, or nothing.
# The whole route listing is read into a variable first: no pipe, so no
# SIGPIPE under pipefail (m-869's `ip route | awk ... exit` reddened the gate).
spl_uplink_gateway() {
  local out line w prev gw="" dev=""
  out="$(${UPLINK_ROUTE_CMD:-ip -4 route show default} 2>/dev/null)" || true
  while IFS= read -r line; do
    [[ "$line" == default* ]] || continue
    prev=""
    for w in $line; do
      [[ "$prev" == via ]] && gw="$w"
      [[ "$prev" == dev ]] && dev="$w"
      prev="$w"
    done
    [[ -n "$gw" ]] && break
  done <<<"$out"
  [[ -n "$gw" ]] && printf '%s %s' "$gw" "${dev:--}"
  return 0
}

# spl_uplink_sample <file> - takes one sample and appends it; never fails
spl_uplink_sample() {
  local file="$1" gw="" iface="" loss=100 out host dns_ok=- dns_ms=0 tcp_ok=- tcp_ms=0 t0 now ts
  local target far far_loss=- far_rtt=-
  local -a getent tcp
  read -ra getent <<<"${UPLINK_GETENT_CMD:-getent}"
  read -ra tcp <<<"${UPLINK_TCP_CMD:-}"
  # shellcheck disable=SC2016 # $1 and $2 expand in the child bash
  ((${#tcp[@]})) || tcp=(bash -c 'exec 3<>"/dev/tcp/$1/$2"' _)
  read -r gw iface <<<"$(spl_uplink_gateway)"
  [[ -n "$iface" ]] || iface=-
  read -r host target <<<"$(spl_uplink_targets)"
  exec {far}< <(spl_uplink_ping_far "$target") # beside the gateway ping: no time added
  if [[ -n "$gw" ]]; then
    out="$(${UPLINK_PING_CMD:-ping} -n -q -c 3 -W 1 -w 4 "$gw" 2>&1)" || true
    [[ "$out" =~ ([0-9]+)(\.[0-9]+)?%\ packet\ loss ]] && loss="${BASH_REMATCH[1]}"
  fi
  read -r far_loss far_rtt <&"$far"
  exec {far}<&-
  if [[ "$host" != - ]]; then
    t0="$(spl_uplink_ms)"
    if timeout 5 "${getent[@]}" hosts "$host" >/dev/null 2>&1; then dns_ok=1; else dns_ok=0; fi
    dns_ms=$(( $(spl_uplink_ms) - t0 ))
    t0="$(spl_uplink_ms)"
    if timeout 5 "${tcp[@]}" "$host" 443 >/dev/null 2>&1; then tcp_ok=1; else tcp_ok=0; fi
    tcp_ms=$(( $(spl_uplink_ms) - t0 ))
  else
    do_log "WARN no hub API host (cnf env.dns.api_fqdn of ENV=${ENV:-prd} unreadable): dns and tcp recorded as -"
  fi
  now="$(spl_uplink_now)"
  ts="$(spl_uplink_iso "$now")"
  mkdir -p "${file%/*}" 2>/dev/null || { do_log "WARN cannot create ${file%/*}: sample not kept"; return 0; }
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$ts" "$loss" "$dns_ok" "$dns_ms" "$tcp_ok" "$tcp_ms" "$iface" "$far_loss" "$far_rtt" >>"$file" ||
    { do_log "WARN cannot append to $file"; return 0; }
  spl_uplink_trim "$file" "$(spl_uplink_iso $((now - 7 * 86400)))"
  echo "uplink-probe $ts gw_loss=$loss% dns_ok=$dns_ok ${dns_ms}ms tcp_ok=$tcp_ok ${tcp_ms}ms iface=$iface loss=$far_loss% max_rtt=${far_rtt}ms"
  return 0
}

# spl_uplink_trim <file> <cutoff-iso> - drops the samples older than the
# cutoff, only when the first line is older (one line read per sample else)
spl_uplink_trim() {
  local file="$1" cut="$2" first=""
  IFS=$'\t' read -r first _ <"$file" || return 0
  [[ "$first" < "$cut" ]] || return 0
  if awk -F'\t' -v cut="$cut" '$1 >= cut' "$file" >"$file.tmp.$$"; then
    mv -f "$file.tmp.$$" "$file" || do_log "WARN cannot trim $file"
  else
    rm -f "$file.tmp.$$"; do_log "WARN cannot trim $file"
  fi
  return 0
}

# spl_uplink_report <file> <hours> <box> - the outage windows of the last
# <hours>: runs of consecutive down samples, merged into one window each
spl_uplink_report() {
  local file="$1" hours="$2" box="$3" cut
  [[ "$hours" =~ ^[1-9][0-9]{0,3}$ ]] || { do_log "FATAL UPLINK_PROBE_HOURS must be 1..9999, got: '$hours'"; return 1; }
  [[ -r "$file" ]] || { echo "uplink-probe $box: no samples yet ($file)"; return 0; }
  cut="$(spl_uplink_iso $(($(spl_uplink_now) - hours * 3600)))"
  awk -F'\t' -v cut="$cut" -v hours="$hours" -v box="$box" '
    function close_window() {
      if (!open) return
      n++
      line[n] = sprintf("  %s .. %s  %d samples  gw_down=%d dns_fail=%d tcp_fail=%d", ws, we, wn, wg, wd, wt)
      if (wn > longest) { longest = wn; lws = ws; lwe = we }
      open = 0
    }
    $1 < cut || NF < 7 { next }
    {
      samples++
      gw100 += ($2 == 100)
      if (NF >= 9 && $8 ~ /^[0-9]+$/) {
        measured++; lossy += ($8 > 0)
        if ($8 > wl || ($8 > 0 && $8 == wl && $9 + 0 > wr + 0)) { wl = $8 + 0; wr = $9; wts = $1 }
      }
      down = ($3 == "0" || $5 == "0")
      if (!down) { close_window(); next }
      if (!open) { open = 1; ws = $1; wn = 0; wg = 0; wd = 0; wt = 0 }
      we = $1; wn++
      wg += ($2 == 100); wd += ($3 == "0"); wt += ($5 == "0")
    }
    END {
      close_window()
      printf "uplink-probe %s: last %d h, %d samples, %d outage windows", box, hours, samples, n
      if (n) printf ", longest %d samples (%s .. %s)", longest, lws, lwe
      if (samples && gw100 == samples) printf "; gateway: no answer (ping only, not down alone)\n"
      else printf "; gw_loss_100=%d samples (gateway ping only, not down alone)\n", gw100
      if (measured) {
        printf "pkt_loss=%d of %d measured samples (not down alone)", lossy, measured
        if (lossy) printf ", worst %d%% at %s, slowest reply %s", wl, wts, (wr == "-" ? "none" : wr " ms")
        printf "\n"
      }
      for (i = 1; i <= n; i++) print line[i]
    }' "$file"
}

#!/bin/bash
#------------------------------------------------------------------------------
# @description The lane shares baseline and pilot report (SPL-8315, spec 206):
# @description for one box and a time window, per gate part from the gate's
# @description PART lines, how many runs ran, their PASS %, how many waited
# @description for a gate slot, the slot-wait hours and the p50 / p90 run time
# @description of the PASSed runs; then the box from sysstat (sar, 10-min
# @description samples): CPU idle %, memory available GB, PSI memory full
# @description (avg10 %) and swap used %, over the whole window and over the
# @description samples in which some part waited for a slot. It reads only;
# @description run it on each box. A box without sysstat files says so.
# @param LANE_SHARES_LOGS (optional) - space-separated gate logs (one per box user), default PRE_PUSH_LOG, else ~/.cache/csi-spl/pre-push.log
# @param LANE_SHARES_SINCE (optional) - window start, UTC YYYY-MM-DDTHH:MM:SSZ, default 7 days before now
# @param LANE_SHARES_UNTIL (optional) - window end, same form, default now
# @param LANE_SHARES_SAR_DIR (optional) - sysstat data dir, default /var/log/sysstat; empty skips the box section
# @example ./run -a do_report_lane_shares
# @example LANE_SHARES_LOGS="/a/pre-push.log /b/pre-push.log" LANE_SHARES_SINCE=2026-12-10T00:00:00Z ./run -a do_report_lane_shares
#------------------------------------------------------------------------------
do_report_lane_shares() {
  local logs="${LANE_SHARES_LOGS:-${PRE_PUSH_LOG:-$HOME/.cache/csi-spl/pre-push.log}}"
  local since="${LANE_SHARES_SINCE:-$(date -u -d '7 days ago' +%Y-%m-%dT%H:%M:%SZ)}"
  local until="${LANE_SHARES_UNTIL:-$(date -u +%Y-%m-%dT%H:%M:%SZ)}" f waits
  local -a files=()
  local rx='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$'
  [[ "$since" =~ $rx && "$until" =~ $rx ]] || { echo "LANE_SHARES_SINCE / _UNTIL must read YYYY-MM-DDTHH:MM:SSZ" >&2; return 2; }
  for f in $logs; do
    [[ -r "$f" ]] || { echo "gate log not readable: $f" >&2; return 2; }
    files+=("$f")
  done
  echo "# gate parts $since .. $until ($logs)"
  printf '%-18s %6s %6s %6s %9s %6s %6s\n' part runs pass% waited wait_h p50_s p90_s
  _rls_part_lines "$since" "$until" "${files[@]}" | _rls_part_stats
  waits="$(mktemp "${TMPDIR:-/tmp}/rls-waits.XXXXXX")"
  _rls_part_lines "$since" "$until" "${files[@]}" | awk '$5 > 0 { print $6 - $4 - $5, $6 - $4 }' >"$waits"
  echo "# box sysstat ${LANE_SHARES_SAR_DIR-/var/log/sysstat}"
  _rls_sar_rows "$since" "$until" | _rls_sar_stats "$waits"
  rm -f "$waits"
}

# The epoch of "YYYY-MM-DD HH:MM:SS" (or the T...Z form), in awk: mawk has no
# mktime. Days from the civil date (H. Hinnant's algorithm), UTC.
_RLS_EPOCH='function ep(s,   y, m, d, a, era, yoe, doy, doe) {
  gsub(/[TZ]/, " ", s); split(s, a, /[- :]/); y = a[1] + 0; m = a[2] + 0; d = a[3] + 0
  y -= (m <= 2); era = int(y / 400); yoe = y - era * 400
  doy = int((153 * (m + (m > 2 ? -3 : 9)) + 2) / 5) + d - 1
  doe = yoe * 365 + int(yoe / 4) - int(yoe / 100) + doy
  return ((era * 146097 + doe - 719468) * 86400) + a[4] * 3600 + a[5] * 60 + a[6] }'

# <since> <until> <log>... -> "<part> <verdict> <ran 0|1> <secs> <slot-wait s> <end epoch>"
# per PART line inside the window; ran = the part ran (not cached, not
# skipped, not left out after another part's FAIL)
_rls_part_lines() {
  local since="$1" until="$2"; shift 2
  awk -v lo="$since" -v hi="$until" "$_RLS_EPOCH"'
    $3 == "PART" && $6 ~ /^[0-9]+s$/ && $1 >= lo && $1 <= hi {
      w = 0; for (i = 7; i <= NF; i++) if ($i ~ /^slot-wait=[0-9]+s$/) { w = $i; sub(/^slot-wait=/, "", w); w += 0 }
      print $4, $5, ($5 !~ /^(PASS-cached|SKIP|NOT-RUN)/), $6 + 0, w, ep($1) }' "$@"
}

# stdin from _rls_part_lines -> one row per part (sorted), then a TOTAL row
_rls_part_stats() {
  awk '
    function pct(q, k,   r) { r = int(q * pc[k]); if (r < q * pc[k]) r++; if (r < 1) r = 1; return v[k, r] }
    { k = $1; keys[k] = 1; w[k] += $5; wsum += $5; if ($5 > 0) { nw[k]++; nwt++ }
      if (!$3) next
      runs[k]++; nrun++
      if ($2 == "PASS") { ok[k]++; nok++; pc[k]++; v[k, pc[k]] = $4 } }
    END {
      for (k in keys) {
        c = pc[k]
        for (i = 2; i <= c; i++) { x = v[k, i]; for (j = i - 1; j >= 1 && v[k, j] > x; j--) v[k, j + 1] = v[k, j]; v[k, j + 1] = x }
        printf "%-18s %6d %6.1f %6d %9.2f %6s %6s\n", k, runs[k], runs[k] ? 100 * ok[k] / runs[k] : 0, nw[k], w[k] / 3600, c ? pct(0.5, k) : "-", c ? pct(0.9, k) : "-" | "LC_ALL=C sort"
      }
      close("LC_ALL=C sort")
      printf "%-18s %6d %6.1f %6d %9.2f\n", "TOTAL", nrun, nrun ? 100 * nok / nrun : 0, nwt, wsum / 3600
    }'
}

# <since> <until> -> "<end epoch> <idle %> <avail GB> <psi mem full avg10 %> <swap used %>"
# per sar sample in the window, from the saDD (or saDD.xz) of each day of it
_rls_sar_rows() {
  local dir="${LANE_SHARES_SAR_DIR-/var/log/sysstat}" d end f t
  [[ -n "$dir" && -d "$dir" ]] && command -v sadf >/dev/null || return 0
  t="$(mktemp -d "${TMPDIR:-/tmp}/rls-sar.XXXXXX")"
  d="$(date -u -d "${1/T/ }" +%F)"; end="$(date -u -d "${2/T/ }" +%F)"
  while [[ ! "$d" > "$end" ]]; do
    f="$dir/sa$(date -u -d "$d" +%d)"
    [[ -r "$f" ]] || { [[ -r "$f.xz" ]] && xz -dc "$f.xz" >"$t/sa" 2>/dev/null && f="$t/sa"; }
    [[ -r "$f" ]] && _rls_sar_file "$f" "$1" "$2"
    d="$(date -u -d "$d + 1 day" +%F)"
  done | sort -un
  rm -rf "$t"
}
_rls_sar_file() {  # <sa file> <since> <until>
  { sadf -d "$1" -- -u 2>/dev/null | awk -F';' '$4 == "-1" { print $3 ";u;" $10 }'
    sadf -d "$1" -- -r 2>/dev/null | awk -F';' '$5 ~ /^[0-9]+$/ { print $3 ";r;" $5 / 1048576 }'
    sadf -d "$1" -- -q MEM 2>/dev/null | awk -F';' '$8 ~ /^[0-9.]+$/ { print $3 ";m;" $8 }'
    sadf -d "$1" -- -S 2>/dev/null | awk -F';' '$6 ~ /^[0-9.]+$/ { print $3 ";s;" $6 }'
  } | awk -F';' -v lo="$2" -v hi="$3" "$_RLS_EPOCH"'
    BEGIN { elo = ep(lo); ehi = ep(hi) }
    { e = ep($1); if (e < elo || e > ehi) next; seen[e] = 1; val[e, $2] = $3 }
    END { for (e in seen) if ((e, "u") in val && (e, "r") in val)
      printf "%d %s %s %s %s\n", e, val[e, "u"], val[e, "r"], ((e, "m") in val) ? val[e, "m"] : 0, ((e, "s") in val) ? val[e, "s"] : 0 }'
}

# stdin from _rls_sar_rows; <waits file> ("<start epoch> <end epoch>" per wait)
# -> two rows: all samples, and the samples a slot wait overlaps
_rls_sar_stats() {
  awk -v wf="$1" '
    BEGIN { while ((getline l < wf) > 0) { split(l, a, " "); for (m = int(a[1] / 60); m <= int(a[2] / 60); m++) busy[m] = 1 } }
    function add(g) { n[g]++; idle[g] += $2; av[g] += $3; if ($4 > psi[g]) psi[g] = $4; if ($5 > sw[g]) sw[g] = $5
      if (!(g in lo) || $3 < lo[g]) lo[g] = $3 }
    NF == 5 { add("all"); w = 0; for (m = int(($1 - 600) / 60); m < int($1 / 60); m++) if (m in busy) { w = 1; break }
      if (w) add("waited") }
    END {
      if (!n["all"]) { print "no sysstat samples in the window: nothing on this box logs CPU or memory for it"; exit }
      printf "%-8s %6s %6s %8s %8s %8s %6s\n", "samples", "n", "idle%", "avail_gb", "min_gb", "psi_max", "swap%"
      for (g = 0; g < 2; g++) { k = g ? "waited" : "all"; if (!n[k]) { printf "%-8s %6d\n", k, 0; continue }
        printf "%-8s %6d %6.1f %8.1f %8.1f %8.2f %6.2f\n", k, n[k], idle[k] / n[k], av[k] / n[k], lo[k], psi[k], sw[k] }
    }'
}

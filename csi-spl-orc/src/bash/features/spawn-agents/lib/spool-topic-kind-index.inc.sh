#!/usr/bin/env bash
# spool-topic-kind-index.inc.sh — the local index of topic kinds that the
# owner-topic guard of scripts/spool-send.sh answers from (SPL-6512, latency
# action 2). Sourced by spool-send.sh after spool-env.inc.sh.
#
# Why: the guard ran scripts/spool-topic-kind.sh (a cold `spool hub-tail` on
# every live desk) on EVERY send with a uuid --task: p50 1,162 ms / p95
# 1,408 ms (lat-hub a-600, n=5, 2026-11-25), 0.48..0.67 s on a second box
# (lat-box c-456, n=5).
#
# The index is <spool root>/dispatch/topic-kind.idx, one line per topic:
#   <task uuid> TAB owner TAB <epoch s of the probe>
#   <task uuid> TAB agent TAB <epoch s of the probe> TAB seen
# It holds only definitive answers of that same probe (rc 0: owner or agent
# with >=1 row seen), never a blind 0-row probe ("unknown", SPL-6527):
#   owner   final: a topic does not lose its human post.
#   agent   past SPOOL_TOPIC_KIND_TTL s (default 600) still the answer, and
#           the send starts ONE detached refresh and does not wait for it.
#           Older than a day (_TOPIC_KIND_DAY) the send probes this one topic
#           first, bounded as for an absent one (SPL-9755): a person may have
#           joined since. With no hub answer the old one stands.
#           A legacy 3-column agent line (no 4th column "seen", possibly from
#           a pre-SPL-6527 blind probe) is immediately stale (epoch 0), and
#           any refresh that gets "unknown" evicts the agent line.
#   absent  (no entry, no index) the probe runs on the send path as before,
#           and its definitive answer is written to the index.
# The detached refresh (flock on <index>.lock) re-probes the topic the send
# needs, then at most SPOOL_TOPIC_KIND_REFRESH_MAX (default 0: none, SPL-9755)
# other stale agent entries, oldest first, then warms the index with the uuid topics of this box's inbox
# messages from the last SPOOL_TOPIC_KIND_WARM_MIN minutes (default 1440),
# at most SPOOL_TOPIC_KIND_WARM_MAX of them (default 40) per run: the topic
# an agent replies on is mostly one it received. Measured 2026-11-25 on a
# fleet box, 2 days of outboxes: 430 of 2157 uuid sends were the first send
# on their topic from that box, the probe's cost without warming.
#
# A topic a refresh got no owner / agent answer for goes to topic-kind.skip
# beside the index, <task uuid> TAB <epoch s until which warming leaves it out>:
# a day after "unknown", 15 min after no answer at all (SPL-9755). Before, each
# run asked the same first 40 again and the rest never got a turn. The topic a
# send needs is asked whatever this file says.
#
# SPOOL_TOPIC_KIND_INDEX=0 turns the index off (the probe on every send).

_topic_kind_idx() { printf '%s/dispatch/topic-kind.idx' "$SPOOL_ROOT"; }
_TOPIC_KIND_UUID_RX='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
_TOPIC_KIND_DAY=86400

topic_kind_index_on() { [ "${SPOOL_TOPIC_KIND_INDEX:-1}" != 0 ]; }

_topic_kind_ttl() {
  local t="${SPOOL_TOPIC_KIND_TTL:-600}"
  [[ "$t" =~ ^[0-9]+$ ]] || t=600
  echo "$t"
}

# "<kind> <epoch>" of TASK's entry on stdout; rc 1 when there is none.
# A legacy 3-column agent entry (missing 4th column "seen") returns epoch 0
# so the caller triggers an immediate detached re-probe without blocking.
topic_kind_index_get() {  # TASK
  local f
  f="$(_topic_kind_idx)"
  [ -r "$f" ] || return 1
  awk -F'\t' -v t="$1" '$1 == t && ($2 == "owner" || $2 == "agent") { k = $2; e = $3; s = $4 } END { if (k == "") exit 1; if (k == "agent" && s != "seen") e = 0; print k, e + 0 }' "$f" 2>/dev/null
}

# Write TASK's KIND (owner|agent) into the index, replacing its old line;
# atomic (tmp + mv), under the index lock. An owner line stays owner (final),
# an agent line carries the 4th column "seen" (verified by a non-blind probe),
# and an index that exists but cannot be read is left alone, not truncated.
topic_kind_index_put() {  # TASK KIND
  local f tmp row
  f="$(_topic_kind_idx)"
  if ! [[ "$1" =~ $_TOPIC_KIND_UUID_RX && "$2" =~ ^(owner|agent)$ ]]; then return 1; fi
  mkdir -p "${f%/*}" 2>/dev/null || return 1
  row="$(printf '%s\t%s\t%s' "$1" "$2" "$(date +%s)")"
  [ "$2" = agent ] && row+=$'\tseen'
  (
    exec 8>>"$f.wlock" || exit 1
    chmod 0664 "$f.wlock" 2>/dev/null
    flock -w 5 8 || exit 1
    [ ! -e "$f" ] || [ -r "$f" ] || exit 1
    [ "$2" = agent ] && awk -F'\t' -v t="$1" '$1 == t && $2 == "owner" { f = 1 } END { exit !f }' "$f" 2>/dev/null && exit 0
    tmp="$(mktemp "${f%/*}/.topic-kind.XXXXXX")" || exit 1
    { awk -F'\t' -v t="$1" '$1 != t' "$f" 2>/dev/null; printf '%s\n' "$row"; } >"$tmp" &&
      chmod 0664 "$tmp" 2>/dev/null && mv -f "$tmp" "$f" || { rm -f "$tmp"; exit 1; }
  )
}

# Remove a non-owner (agent) entry for TASK from the index, atomic under the
# same write lock (SPL-6527: a blind probe returning "unknown" must evict a
# poisoned agent entry). An owner line is final and never removed.
topic_kind_index_del() {  # TASK
  local f tmp
  f="$(_topic_kind_idx)"
  [[ "$1" =~ $_TOPIC_KIND_UUID_RX ]] || return 1
  [ -e "$f" ] || return 0
  (
    exec 8>>"$f.wlock" || exit 1
    chmod 0664 "$f.wlock" 2>/dev/null
    flock -w 5 8 || exit 1
    [ -e "$f" ] || exit 0
    [ -r "$f" ] || exit 1
    awk -F'\t' -v t="$1" '$1 == t && $2 != "owner" { f = 1 } END { exit !f }' "$f" 2>/dev/null || exit 0
    tmp="$(mktemp "${f%/*}/.topic-kind.XXXXXX")" || exit 1
    awk -F'\t' -v t="$1" '$1 != t || $2 == "owner"' "$f" 2>/dev/null >"$tmp" &&
      chmod 0664 "$tmp" 2>/dev/null && mv -f "$tmp" "$f" || { rm -f "$tmp"; exit 1; }
  )
}

# The stale agent entries (past TTL or legacy 3-column without "seen"), one
# uuid per line, oldest first (a legacy line counts as epoch 0), at most
# SPOOL_TOPIC_KIND_REFRESH_MAX of them (default 0: none) per run
# (SPL-7168): one probe is ~2 s (n=5, 2026-12-03), so the 726 stale entries a
# fleet box held made one uncapped run last ~25 min, and the next send started
# the next one as soon as it ended. The old default 20 never caught up either:
# ~5,000 entries on a fleet box, each stale again after the TTL (SPL-9755).
_topic_kind_stale() {
  local max="${SPOOL_TOPIC_KIND_REFRESH_MAX:-0}"
  [[ "$max" =~ ^[0-9]+$ ]] || max=0
  [ "$max" -gt 0 ] || return 0
  awk -F'\t' -v now="$(date +%s)" -v ttl="$(_topic_kind_ttl)" '$2 == "agent" && ($4 != "seen" || now - $3 >= ttl) { print ($4 == "seen" ? $3 + 0 : 0), $1 }' "$(_topic_kind_idx)" 2>/dev/null |
    sort -n -k1,1 | awk -v m="$max" 'NR <= m { print $2 }'
}

_topic_kind_skip() { printf '%s/dispatch/topic-kind.skip' "$SPOOL_ROOT"; }

# Drop the skip file's expired lines, the last line of a topic wins. Only the
# refresh run writes the file, under its lock.
_topic_kind_skip_prune() {
  local f tmp
  f="$(_topic_kind_skip)"
  [ -s "$f" ] || return 0
  tmp="$(mktemp "${f%/*}/.topic-kind.XXXXXX")" || return 1
  awk -F'\t' -v now="$(date +%s)" '{ e[$1] = $2 } END { for (t in e) if (e[t] + 0 > now) print t "\t" e[t] }' "$f" >"$tmp" &&
    chmod 0664 "$tmp" 2>/dev/null && mv -f "$tmp" "$f" || { rm -f "$tmp"; return 1; }
}

# At most SPOOL_TOPIC_KIND_WARM_MAX uuid topics of the recent inbox messages
# that neither the index nor the skip file holds, one per line.
_topic_kind_warm_list() {
  local f min="${SPOOL_TOPIC_KIND_WARM_MIN:-1440}" max="${SPOOL_TOPIC_KIND_WARM_MAX:-40}"
  f="$(_topic_kind_idx)"
  [[ "$min" =~ ^[0-9]+$ ]] || min=1440
  [[ "$max" =~ ^[0-9]+$ ]] || max=40
  [ "$max" -gt 0 ] || return 0
  find "$SPOOL_ROOT" -mindepth 3 -maxdepth 3 -path '*/inbox/*.json' -mmin "-$min" -print0 2>/dev/null |
    xargs -0r jq -r '.task_id // empty' 2>/dev/null | grep -E "$_TOPIC_KIND_UUID_RX" | sort -u |
    grep -vxFf <(cut -f1 "$f" "$(_topic_kind_skip)" 2>/dev/null) | head -n "$max"
}

# ONE detached refresh run (flock -n on <index>.lock): PROBE_FN TASK prints
# owner|agent (rc 0), or unknown (0 rows on every live desk; evicts a stale
# agent entry, never an owner one). Empty output on non-zero rc (hub down,
# timeout) leaves existing entries alone. Fds 0-2 are redirected and every
# other inherited fd is closed (spool_close_fds, SPL-7018): neither a caller's
# $(...) nor its `2>&1 | ...` pipe waits for it. The optional TASK (the topic
# the send needs) is probed first, outside the stale cap.
topic_kind_index_refresh_bg() {  # PROBE_FN [TASK]
  local f probe="$1" need="${2:-}" k rc t hold
  f="$(_topic_kind_idx)"
  [ -d "${f%/*}" ] || return 0
  (
    spool_close_fds
    exec 9>>"$f.lock" || exit 0
    chmod 0664 "$f.lock" 2>/dev/null
    flock -n 9 || exit 0
    _topic_kind_skip_prune
    while IFS= read -r t; do
      k="$("$probe" "$t" 2>/dev/null)"; rc=$?
      if [ "$rc" -eq 0 ] && { [ "$k" = owner ] || [ "$k" = agent ]; }; then
        topic_kind_index_put "$t" "$k"
        continue
      fi
      hold=900
      [ "$k" = unknown ] && { hold=$_TOPIC_KIND_DAY; topic_kind_index_del "$t"; }
      printf '%s\t%s\n' "$t" $(( $(date +%s) + hold )) >>"$(_topic_kind_skip)"
    done < <({ [[ "$need" =~ $_TOPIC_KIND_UUID_RX ]] && echo "$need"; _topic_kind_stale; _topic_kind_warm_list; } | awk '!seen[$0]++')
  ) </dev/null >/dev/null 2>&1 &
  disown 2>/dev/null || true
}

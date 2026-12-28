#!/bin/bash
#------------------------------------------------------------------------------
# @description The land slot (SPL-7602, spec 016 land-slot-2026-12-10.md): a lane
# @description whose push to master was refused by a moved master LAND_SLOT_AFTER
# @description times claims the slot, and every other do_spl_push_master worker
# @description waits before its next try until that lane landed, released, or its
# @description claim reached its cap. Measured before it (one box, 2 days, n=55
# @description PUSHED runs): 16 full gates lost to a moved master, 31,829 s.
# @description The lock is the remote, as in do_rdb_migration_next: a claim is
# @description refs/land-slot/<NNNNNN> (an empty-tree commit naming agent, sha,
# @description cap, at), a release is refs/land-slot/<NNNNNN>-done; both are
# @description created once, never moved or forced. The order is computed by
# @description every reader from the claims: start = max(at, end of the claim
# @description before), end = start + cap, or the done time when released. No
# @description gate part is skipped: the slot only stops others moving master.
# @description LAND_SLOT_CMD=show (default) prints the holder and the queue;
# @description claim gives LAND_SLOT_AGENT a slot by hand (the orch); release
# @description ends LAND_SLOT_SEQ. claim and release are dry runs unless DRY_RUN=0.
# @description A claim names its lane as <id>@box-<8 hex>: the box name is hashed
# @description (sha256), never written, and an unset AGENT_ID is "unknown", never
# @description the OS user: claims go to the public origin, whose commit-message
# @description hygiene refuses a box or user literal (R7 a-992 W1). show and the
# @description wait lines print this box's own tag back as its name.
# @description Per box (SPL-8302): with the land lock on (cnf env.prepush.land_concurrency 1 on <remote>/master),
# @description the claims of each box tag form their own line, env.prepush.land_concurrency_by_box.<box> of them
# @description at a time (1 for a box not listed); the lines of different boxes run side by side. Every reader
# @description (show, do_spl_push_master, the land train's wait) reads the lines from <remote>/master's cnf.
# @param LAND_SLOT_CMD (optional) - show (default) | claim | release
# @param LAND_SLOT_AGENT (optional) - claim: the lane, <id>@<box> (the box is hashed); default AGENT_ID@<this box>
# @param LAND_SLOT_SEQ (optional) - release: the claim number, NNNNNN
# @param LAND_SLOT_REMOTE (optional) - default origin
# @param LAND_SLOT_CAP_MIN (optional) - a claim's cap in minutes, default 60 (LAND_SLOT_CAP_S wins)
# @param LAND_SLOT_FETCH_FAILS (optional) - a waiting push gives up after this many fetch failures in a row, default 5
# @param DRY_RUN (optional) - 1 (default) or 0, for claim and release
# @example ./run -a do_spl_land_slot
# @example LAND_SLOT_CMD=claim LAND_SLOT_AGENT=c-123@box1 DRY_RUN=0 ./run -a do_spl_land_slot
#------------------------------------------------------------------------------

do_spl_land_slot() {
  local cmd="${LAND_SLOT_CMD:-show}" remote="${LAND_SLOT_REMOTE:-origin}" dir seq dry=1
  dir="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "FATAL LAND-SLOT: not in a git checkout"; return 1; }
  if [[ "${DRY_RUN:-1}" == 0 ]]; then dry=0; fi
  _spl_land_slot_fetch "$dir" "$remote" || { echo "FATAL LAND-SLOT: cannot fetch refs/land-slot/* from $remote"; return 1; }
  local LAND_SLOT_BOX_CAPS; LAND_SLOT_BOX_CAPS="$(_spl_land_slot_box_caps "$dir" "$remote")"
  case "$cmd" in
    show) _spl_land_slot_show "$dir" ;;
    claim)
      local who; who="$(_spl_land_slot_owner "${LAND_SLOT_AGENT:-$(_spl_land_slot_me)}")"
      ((dry)) && { echo "DRY_RUN would claim the land slot for $who on $remote (cap $(_spl_land_slot_cap) s); DRY_RUN=0 to claim"; return 0; }
      seq="$(_spl_land_slot_claim "$dir" "$remote" "$who" "$(git -C "$dir" rev-parse HEAD)")" || return 1
      echo "OK claimed land slot $seq for $who on $remote"; _spl_land_slot_show "$dir" ;;
    release)
      [[ "${LAND_SLOT_SEQ:-}" =~ ^[0-9]{6}$ ]] || { echo "FATAL LAND-SLOT: LAND_SLOT_SEQ must be NNNNNN"; return 1; }
      ((dry)) && { echo "DRY_RUN would release land slot $LAND_SLOT_SEQ on $remote; DRY_RUN=0 to release"; return 0; }
      _spl_land_slot_release "$dir" "$remote" "$LAND_SLOT_SEQ" hand ;;
    *) echo "FATAL LAND-SLOT: LAND_SLOT_CMD must be show, claim or release, got '$cmd'"; return 1 ;;
  esac
}

# spl_box_name: the box name from the config, never the hostname (SPL-4201)
declare -F spl_box_name >/dev/null || source "${BASH_SOURCE[0]%/*}/../../../lib/bash/funcs/spl-desk-box.func.sh"

# _spl_land_slot_boxtag <box> - box-<first 8 hex of sha256(box)>: a box tag
# safe for a commit message on the public origin (no box literal).
_spl_land_slot_boxtag() {
  local h; h="$(printf '%s' "$1" | sha256sum)"; echo "box-${h:0:8}"
}

# _spl_land_slot_owner <id>@<box> - the owner as written in a claim:
# <id>@box-<hash>; an owner already tagged is kept.
_spl_land_slot_owner() {
  local id="${1%@*}" box="${1##*@}"
  [[ "$1" == *@* ]] || box="$(spl_box_name)"
  [[ "$box" =~ ^box-[0-9a-f]{8}$ ]] || box="$(_spl_land_slot_boxtag "$box")"
  echo "${id:-unknown}@$box"
}

# _spl_land_slot_me - this lane as a slot owner: <AGENT_ID or unknown>@<box tag>.
_spl_land_slot_me() {
  _spl_land_slot_owner "${AGENT_ID:-unknown}@$(spl_box_name)"
}

# _spl_land_slot_shown <owner> - for humans: this box's tag printed as its name.
_spl_land_slot_shown() {
  local box; box="$(spl_box_name)"
  [[ "${1##*@}" == "$(_spl_land_slot_boxtag "$box")" ]] && { echo "${1%@*}@$box"; return 0; }
  echo "$1"
}

# _spl_land_slot_cap - a claim's cap in seconds: LAND_SLOT_CAP_S, else LAND_SLOT_CAP_MIN x 60, else 3600.
_spl_land_slot_cap() {
  local s="${LAND_SLOT_CAP_S:-}" m="${LAND_SLOT_CAP_MIN:-60}"
  [[ "$s" =~ ^[1-9][0-9]*$ ]] && { echo "$s"; return 0; }
  [[ "$m" =~ ^[1-9][0-9]*$ ]] || m=60
  echo $((m * 60))
}

_spl_land_slot_now() { echo "${LAND_SLOT_NOW:-$(date +%s)}"; }

# _spl_land_slot_fetch <dir> <remote> - mirrors the remote's refs/land-slot/* locally (pruned).
_spl_land_slot_fetch() {
  git -C "$1" fetch -q --prune "$2" '+refs/land-slot/*:refs/land-slot/*' 2>/dev/null
}

# _spl_land_slot_field <dir> <ref> <key> - the `<key>: <value>` of the ref's commit message.
_spl_land_slot_field() {
  local msg
  msg="$(git -C "$1" log -1 --format=%B "$2" 2>/dev/null)" || return 0
  awk -v k="$3: " 'index($0, k) == 1 && !seen { print substr($0, length(k) + 1); seen = 1 }' <<<"$msg"
}

# _spl_land_slot_rows <dir> - one line per claim, in number order:
# `<seq> <at> <cap> <agent> <done at or ->`.
_spl_land_slot_rows() {
  local ref seq d at cap who
  while IFS= read -r ref; do
    seq="${ref##*/}"
    [[ "$seq" =~ ^[0-9]{6}$ ]] || continue
    at="$(_spl_land_slot_field "$1" "$ref" at)"; cap="$(_spl_land_slot_field "$1" "$ref" cap)"
    who="$(_spl_land_slot_field "$1" "$ref" agent)"
    [[ "$at" =~ ^[0-9]+$ && "$cap" =~ ^[0-9]+$ ]] || continue
    d=-
    if git -C "$1" rev-parse -q --verify "$ref-done^{commit}" >/dev/null; then
      d="$(_spl_land_slot_field "$1" "$ref-done" at)"; [[ "$d" =~ ^[0-9]+$ ]] || d="$at"
    fi
    echo "$seq $at $cap ${who:--} $d"
  done < <(git -C "$1" for-each-ref --format='%(refname)' 'refs/land-slot/' | sort)
}

# _spl_land_slot_box_caps <dir> <remote> - the land lock's line per box (SPL-8302,
# owner HUM-10 t1 feb11733 msgs eb8d2b60, 7f795690: "parallel landing, BUT based
# on the capacity of the boxes"): `per-box <box tag>=<n> ...` from <remote>/master's
# cnf env.prepush.land_concurrency_by_box (a key is a box tag box-<8 hex> or a box
# name, hashed here), when its land_concurrency is 1 (LAND_CONCURRENCY wins);
# nothing when it is off. A value that is not a whole number from 1 is skipped
# with a WARN: that box keeps 1. Every reader takes it from master, so every box
# computes the same schedule.
_spl_land_slot_box_caps() {
  local rows conc k n out="per-box"
  rows="$(git -C "$1" show "$2/master:csi-spl-cnf/csi-spl/all.env.yaml" 2>/dev/null | awk '
    /^[^ #]/ { e = ($0 ~ /^env:/); p = 0; m = 0; next }
    e && /^  [^ #]/ { p = ($0 ~ /^  prepush:/); m = 0; next }
    !p || /^[ ]*(#.*)?$/ { next }
    /^    [^ ]/ { m = ($0 ~ /^    land_concurrency_by_box:/)
      if ($0 ~ /^    land_concurrency:[ ]*[0-9]+[ ]*(#.*)?$/) print "conc", $2
      next }
    m && /^      [^ ]/ { sub(/#.*/, ""); k = $1; sub(/:$/, "", k); gsub(/"/, "", k); v = $2; gsub(/"/, "", v); print "box", k, v }')"
  conc="${LAND_CONCURRENCY:-$(awk '$1 == "conc" { print $2; exit }' <<<"$rows")}"
  [[ "$conc" == 1 ]] || return 0
  while read -r _ k n; do
    [[ "$n" =~ ^[1-9][0-9]*$ ]] || { echo "$(date -u +%TZ) WARN land_concurrency_by_box.$k '$n' is not a whole number from 1: that box keeps 1" >&2; continue; }
    [[ "$k" =~ ^box-[0-9a-f]{8}$ ]] || k="$(_spl_land_slot_boxtag "$k")"
    out+=" $k=$n"
  done < <(awk '$1 == "box"' <<<"$rows")
  echo "$out"
}

# _spl_land_slot_schedule <now> - stdin: _spl_land_slot_rows; stdout per claim
# `<seq> <start> <end> <agent> <state>`, state holder | queued | ended.
# One line (LAND_SLOT_BOX_CAPS empty): start = max(at, end before). Per box
# (LAND_SLOT_BOX_CAPS `per-box <tag>=<n> ...`, _spl_land_slot_box_caps): the
# claims of one box tag form their own line, n of them at a time (1 for a box
# not listed), FIFO; the lines of different boxes run side by side: start =
# max(at, start of the box's claim before, the time fewer than n of the box's
# earlier claims are still running).
_spl_land_slot_schedule() {
  awk -v now="$1" -v caps="${LAND_SLOT_BOX_CAPS:-}" '
    BEGIN { per = (caps != ""); k = split(caps, kv, " ")
      for (i = 2; i <= k; i++) { j = index(kv[i], "="); if (j) cap[substr(kv[i], 1, j - 1)] = substr(kv[i], j + 1) + 0 } }
    { at = $2; c = $3; d = $5
      g = "all"; if (per) { g = $4; sub(/^[^@]*@/, "", g) }
      n = (per && (g in cap)) ? cap[g] : 1
      t = at; if ((g in last) && last[g] > t) t = last[g]
      # the ends after t in the line, ascending: the (busy - n + 1)th frees a place
      busy = 0
      for (i = 1; i <= cnt[g]; i++) { e = ends[g, i]; if (e > t) { busy++; b[busy] = e } }
      if (busy >= n) {
        for (i = 2; i <= busy; i++) { e = b[i]; for (j = i - 1; j >= 1 && b[j] > e; j--) b[j + 1] = b[j]; b[j + 1] = e }
        t = b[busy - n + 1]
      }
      start = t; end = start + c
      if (d != "-") { end = (d < end) ? d : end; if (end < start) end = start }
      last[g] = start; cnt[g]++; ends[g, cnt[g]] = end
      st = (end <= now || (d != "-" && (d <= now || end == start))) ? "ended" : (start <= now ? "holder" : "queued")
      print $1, start, end, $4, st }'
}

# _spl_land_slot_ahead <dir> <me> <now> - prints `<seq> <agent> <end>` of a
# live claim of <me>'s line (its box line under LAND_SLOT_BOX_CAPS, else the
# one line) that is not <me>'s and comes before <me>'s own live claim: the one
# whose end is <me>'s start, else the first; with no claim of <me>, the line's
# first live claim. Nothing when <me> may go now (its claim holds).
_spl_land_slot_ahead() {
  _spl_land_slot_rows "$1" | _spl_land_slot_schedule "$3" | awk -v me="$2" -v per="${LAND_SLOT_BOX_CAPS:-}" '
    function line(a) { if (per == "") return "all"; sub(/^[^@]*@/, "", a); return a }
    $5 == "ended" { next }
    { n++; q[n] = $1; a[n] = $4; s[n] = $2; e[n] = $3; st[n] = $5; if ($4 == me && !m) m = n }
    END {
      if (m && st[m] == "holder") exit
      g = line(me); f = 0
      for (i = 1; i <= n && (!m || i < m); i++) {
        if (a[i] == me || line(a[i]) != g) continue
        if (m && e[i] == s[m]) { print q[i], a[i], e[i]; exit }
        if (!f) f = i
      }
      if (f) print q[f], a[f], e[f] }'
}

# _spl_land_slot_mine <dir> <me> <now> - the number of <me>'s live claim, if any.
_spl_land_slot_mine() {
  _spl_land_slot_rows "$1" | _spl_land_slot_schedule "$3" | awk -v me="$2" '$4 == me && $5 != "ended" && !n { print $1; n = 1 }'
}

# _spl_land_slot_show <dir> - the holder and the queue, human-readable.
_spl_land_slot_show() {
  local now rows; now="$(_spl_land_slot_now)"
  rows="$(_spl_land_slot_rows "$1" | _spl_land_slot_schedule "$now" | awk '$5 != "ended"')"
  # who waits by the land hold (SPL-9916): its released claim says for whom, while that gate runs
  local ref obj a rest gates; gates="$(git -C "$1" ls-remote "${LAND_SLOT_REMOTE:-origin}" 'refs/land-gate/*' 2>/dev/null)"
  while read -r ref _ _ _ obj a rest; do
    grep -q "^$obj" <<<"$gates" || continue
    echo "land hold: $(_spl_land_slot_shown "$(_spl_land_slot_field "$1" "${ref%-done}" agent)") waits for $(_spl_land_slot_shown "$a") $rest"
  done < <(git -C "$1" for-each-ref --format='%(refname) %(contents:body)' 'refs/land-slot/*-done' | grep ' why: land hold ')
  [[ -n "$rows" ]] || { echo "land slot: free"; return 0; }
  local seq start end who st
  while read -r seq start end who st; do
    echo "land slot $seq $st $(_spl_land_slot_shown "$who") from $(date -u -d "@$start" +%TZ) until $(date -u -d "@$end" +%TZ)"
  done <<<"$rows"
}

# _spl_land_slot_commit <dir> <title> <body> - an empty-tree commit, printed.
_spl_land_slot_commit() {
  local tree
  tree="$(git -C "$1" mktree </dev/null)" || return 1
  git -C "$1" -c user.name="${PUSH_NAME:-land-slot}" -c user.email="${PUSH_EMAIL:-land-slot@localhost}" \
    commit-tree "$tree" -m "$2" -m "$3"
}

# _spl_land_slot_claim <dir> <remote> <agent> <sha> - claims the next number;
# prints it. A lost race (the number was taken meanwhile, ls-remote shows it)
# takes the next one; any other refusal (a hook, the network) fails at once
# with git's error, as do_rdb_migration_next does.
_spl_land_slot_claim() {
  local dir="$1" remote="$2" try top seq obj err
  for ((try = 1; try <= 20; try++)); do
    _spl_land_slot_fetch "$dir" "$remote" || { echo "FATAL LAND-SLOT: cannot fetch refs/land-slot/* from $remote" >&2; return 1; }
    top="$(git -C "$dir" for-each-ref --format='%(refname:lstrip=2)' 'refs/land-slot/' | awk '/^[0-9][0-9][0-9][0-9][0-9][0-9]$/ && $0 > t { t = $0 } END { print t }')"
    seq="$(printf '%06d' $((10#${top:-0} + 1)))"
    obj="$(_spl_land_slot_commit "$dir" "land-slot $seq" "agent: $3
sha: $4
cap: $(_spl_land_slot_cap)
at: $(_spl_land_slot_now)
nonce: $$-$RANDOM$RANDOM")" || { echo "FATAL LAND-SLOT: cannot make the claim commit" >&2; return 1; }
    if err="$(git -C "$dir" push -q "$remote" "$obj:refs/land-slot/$seq" 2>&1)"; then
      git -C "$dir" update-ref "refs/land-slot/$seq" "$obj"; echo "$seq"; return 0
    fi
    if [[ -z "$(git -C "$dir" ls-remote "$remote" "refs/land-slot/$seq" 2>/dev/null)" ]]; then
      echo "FATAL LAND-SLOT: the claim push of refs/land-slot/$seq was refused, not a lost race:" >&2
      printf '%s\n' "$err" | tail -n 20 >&2
      return 1
    fi
  done
  echo "FATAL LAND-SLOT: no claim after 20 lost races" >&2
  return 1
}

# _spl_land_slot_release <dir> <remote> <seq> <why> - writes <seq>-done once,
# then deletes pairs older than 24 h below the highest claim.
_spl_land_slot_release() {
  local dir="$1" remote="$2" seq="$3" obj
  obj="$(_spl_land_slot_commit "$dir" "land-slot $seq done" "why: $4
at: $(_spl_land_slot_now)
nonce: $$-$RANDOM$RANDOM")" || { echo "WARN LAND-SLOT: cannot make the release of $seq; it ends at its cap"; return 1; }
  if ! git -C "$dir" push -q "$remote" "$obj:refs/land-slot/$seq-done" >/dev/null 2>&1; then
    echo "WARN LAND-SLOT: the release of $seq was refused (already released?); it ends at its cap at the latest"; return 1
  fi
  echo "OK released land slot $seq ($4)"
  _spl_land_slot_prune "$dir" "$remote"
  return 0
}

# _spl_land_slot_prune <dir> <remote> - deletes the claims (and their done)
# that ended more than 24 h ago, released or capped, never the highest claim
# (the next number counts from it).
_spl_land_slot_prune() {
  local dir="$1" remote="$2" now top seq end
  local -a del
  now="$(_spl_land_slot_now)"
  _spl_land_slot_fetch "$dir" "$remote" || return 0
  top="$(_spl_land_slot_rows "$dir" | awk 'END { print $1 }')"
  while read -r seq _ end _; do
    [[ "$seq" != "$top" ]] && (( now - end > 86400 )) || continue
    del=(":refs/land-slot/$seq")
    git -C "$dir" rev-parse -q --verify "refs/land-slot/$seq-done" >/dev/null && del=(":refs/land-slot/$seq-done" "${del[@]}")
    git -C "$dir" push -q "$remote" "${del[@]}" >/dev/null 2>&1 || true
  done < <(_spl_land_slot_rows "$dir" | _spl_land_slot_schedule "$now")
  return 0
}

# _spl_land_slot_wait <dir> <remote> <me> - returns when no claim of another
# lane is live ahead of <me> (see _spl_land_slot_ahead), polling every
# LAND_SLOT_POLL_S (20); after LAND_SLOT_WAIT_MAX_S (14400) it goes on with a WARN.
# A failed fetch keeps waiting (a blip never lets the push race the holder);
# LAND_SLOT_FETCH_FAILS (5) failures in a row return 1: fail closed (R7 a-992 W2).
# A caller that did not set LAND_SLOT_BOX_CAPS (the land train) gets the box
# lines from <remote>/master here, as do_spl_land_slot and do_spl_push_master
# do: every reader computes the same schedule (SPL-8302, R7 c-734 W1).
_spl_land_slot_wait() {
  local dir="$1" remote="$2" me="$3" poll="${LAND_SLOT_POLL_S:-20}" max="${LAND_SLOT_WAIT_MAX_S:-14400}"
  local nf="${LAND_SLOT_FETCH_FAILS:-5}" t0 ahead last="" s a e fails=0
  if [[ -z "${LAND_SLOT_BOX_CAPS+x}" ]]; then
    local LAND_SLOT_BOX_CAPS; LAND_SLOT_BOX_CAPS="$(_spl_land_slot_box_caps "$dir" "$remote")"
  fi
  [[ "$nf" =~ ^[1-9][0-9]*$ ]] || nf=5
  t0="$(date +%s)"
  while :; do
    if ! _spl_land_slot_fetch "$dir" "$remote"; then
      fails=$((fails + 1))
      echo "$(date -u +%TZ) WARN land slot: cannot fetch refs/land-slot/* ($fails of $nf in a row)"
      (( fails >= nf )) && { echo "$(date -u +%TZ) FATAL land slot: $nf fetches failed in a row; not pushing"; return 1; }
      sleep "$poll"; continue
    fi
    fails=0
    ahead="$(_spl_land_slot_ahead "$dir" "$me" "$(_spl_land_slot_now)")"
    [[ -z "$ahead" ]] && return 0
    if [[ "$ahead" != "$last" ]]; then
      read -r s a e <<<"$ahead"
      echo "$(date -u +%TZ) waiting for the land slot $s ($(_spl_land_slot_shown "$a"), until $(date -u -d "@$e" +%TZ))"
      last="$ahead"
    fi
    if (( $(date +%s) - t0 >= max )); then echo "$(date -u +%TZ) WARN land slot: waited ${max} s, going on"; return 0; fi
    sleep "$poll"
  done
}

#!/usr/bin/env bash
# cpu-guard-cron.sh - the per-box CPU guard (SPL-7426; owner HUM-10,
# 2026-12-08: "this box must not overreach more than 80 %"). The hub's fleet
# load band only gates NEW lanes; this sheds load already running. Every
# minute, from the box user's crontab (box-crons.manifest row cpu-guard):
#
#   1. one sample: the cpu line of /proc/stat, read with a bash builtin (no
#      fork), against the one the last tick saved: us+sy % of the minute,
#      us = user + nice, sy = system + irq + softirq, of all the jiffies.
#   2. the band: the box's high mark, % (see band below). None: unguarded,
#      and a shed this guard set is undone.
#   3. over high and not shed: SHED. It writes the one switch that
#      cron-no-stack.sh reads (CRON_NO_STACK_SHED_FILE): the jobs of cnf
#      env.box.cpu_guard.shed_jobs, one per line; cron-no-stack.sh then exits
#      0 for them with a SHED line. It cordons the box (the cordon file
#      do_spl_box_cordon writes, by=cpu-guard, cordon_min minutes, renewed
#      every tick while shed) and sends ONE note to the orchestrator. When it
#      wrote its own cordon, it publishes this box's BOX-0 row at once
#      (do_spl_box_cordon_publish, as do_spl_box_cordon does; SPL-8684), so
#      every box's placer sees the cordon now, not at the next box-stats tick.
#      The switch's header carries max_shed_s (cnf
#      env.box.cpu_guard.max_shed_min x 60, default 60 min): a shed job that
#      has not started for that long runs once anyway, so under sustained
#      load each shed job still runs once per window (SPL-7974; 0 = no
#      maximum). cron-no-stack.sh reads it and logs a SHED-OVERDUE line.
#   4. shed and under high - hysteresis_pct (10) for undo_after_samples (3)
#      ticks in a row (SPL-8027; the count is <guard dir>/under, reset by any
#      tick at or over that mark and by a SHED): UNDO. Both are the box's own,
#      by the band's chain below (SPL-8465). It removes the switch, lifts its
#      own cordon (never one set by anyone else), publishes the BOX-0 row at
#      once when it lifted one, and sends one note. While it
#      counts the box stays shed and its cordon is renewed.
#
# The band, first one set wins (the box id is spl_box_name):
#   CPU_GUARD_HIGH_PCT         the env (a test, or a hand run)
#   SPOOL_BOX_CPU_HIGH_PCT     the box's own box.env: estate data, so a box
#                              id never has to be named in the public repo
#   env.box.cpu_guard.high_pct_by_box.<box>  the cnf (<env>.env.yaml over
#                              all.env.yaml), cached until a cnf file changes
# The release gap and the UNDO count, the same way (SPL-8465), first set wins:
#   CPU_GUARD_HYSTERESIS_PCT / CPU_GUARD_UNDO_AFTER          the env
#   SPOOL_BOX_CPU_HYSTERESIS_PCT / SPOOL_BOX_CPU_UNDO_AFTER  the box.env
#   env.box.cpu_guard.hysteresis_pct_by_box.<box> / undo_after_samples_by_box.<box>
#   env.box.cpu_guard.hysteresis_pct / undo_after_samples    the fleet's
#   10 / 3                                                   built in
#
# Env: SPOOL_ROOT (/var/spool-hub); CPU_GUARD_DIR (<spool root>/.cpu-guard,
# its sample and cnf cache); CRON_NO_STACK_SHED_FILE (<that dir>/shed);
# CPU_GUARD_STAT (/proc/stat); CPU_GUARD_HYSTERESIS_PCT and
# CPU_GUARD_UNDO_AFTER (the chain above); CPU_GUARD_CNF_DIR (the csi-spl-cnf/csi-spl of
# this tree); CPU_GUARD_ENV (SPOOL_FLEET_ENV of box.env, else prd);
# CPU_GUARD_CORDON_DIR (<spool root>/dispatch/cordon); CPU_GUARD_ALERT_TO
# (orchestrator); CPU_GUARD_ALERT_FROM (else SPOOL_AGENT_ID, else LEASE_ORCH);
# CPU_GUARD_ALERT_SEND_BIN (spool-send.sh; "none" sends nothing);
# CPU_GUARD_PUBLISH_CMD (this tree's ./run, run as `-a
# do_spl_box_cordon_publish`; "none" publishes nothing);
# CPU_GUARD_PUBLISH_TIMEOUT_S (30, the publish's cap; it never fails a tick);
# DRY_RUN (0 here: the cron is the guard; 1 says WOULD and changes nothing,
# the sample included); CPU_GUARD_YQ_DIRS (the dirs yq is looked for in when
# it is not on PATH, default /usr/local/bin /usr/bin /snap/bin
# $HOME/.local/bin $HOME/bin).
#
# yq (SPL-8284): cron's PATH is /usr/bin:/bin unless the crontab sets one, and
# yq is often in /usr/local/bin, so it is looked for on PATH, then in those
# dirs. None: a WARN every tick and ONE note to the orchestrator (marker
# <guard dir>/no-yq, removed once yq is found), since without the cnf every
# SHED sheds no job and the guard only cordons.
#
# Exit: 0, also when unguarded or on the first sample; 2 a bad band or cnf.
set -uo pipefail
export TZ=UTC
HERE="${BASH_SOURCE[0]%/*}"
# shellcheck source=/dev/null
[ -r "$HERE/../../../lib/bash/funcs/spl-desk-box.func.sh" ] && source "$HERE/../../../lib/bash/funcs/spl-desk-box.func.sh"
SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}"
DIR="${CPU_GUARD_DIR:-$SPOOL_ROOT/.cpu-guard}"
SHED="${CRON_NO_STACK_SHED_FILE:-$DIR/shed}"
UNDER="$DIR/under"
CORDON_DIR="${CPU_GUARD_CORDON_DIR:-$SPOOL_ROOT/dispatch/cordon}"
DRY="${DRY_RUN:-0}"
BOX_ENV="${SPOOL_BOX_ENV:-$SPOOL_ROOT/box.env}"

say() { printf '%(%Y-%m-%dT%H:%M:%SZ)T %s\n' -1 "$*"; }

# boxenv KEY: KEY's value in box.env, builtins only
boxenv() {
  local k v
  [ -r "$BOX_ENV" ] || return 1
  while IFS='=' read -r k v || [ -n "$k" ]; do
    k="${k#export }"
    [ "$k" = "$1" ] || continue
    v="${v%$'\r'}"; v="${v#\"}"; v="${v%\"}"; v="${v#\'}"; v="${v%\'}"
    printf '%s' "$v"; return 0
  done <"$BOX_ENV"
  return 1
}

# yq_bin: prints the yq to run: PATH first, then CPU_GUARD_YQ_DIRS.
yq_bin() {
  local d
  command -v yq 2>/dev/null && return 0
  for d in ${CPU_GUARD_YQ_DIRS:-/usr/local/bin /usr/bin /snap/bin ${HOME:+$HOME/.local/bin $HOME/bin}}; do
    [ -x "$d/yq" ] && { printf '%s\n' "$d/yq"; return 0; }
  done
  return 1
}

# no_yq: the WARN, and one note per missing spell (marker DIR/no-yq).
no_yq() {
  say "WARN yq is not installed: no cnf read (not on PATH $PATH, nor in ${CPU_GUARD_YQ_DIRS:-/usr/local/bin /usr/bin /snap/bin ${HOME:+$HOME/.local/bin $HOME/bin}}): every SHED sheds no job, the guard only cordons"
  [ "$DRY" = 1 ] || [ -f "$DIR/no-yq" ] && return 0
  printf '%(%Y-%m-%dT%H:%M:%SZ)T\n' -1 >"$DIR/no-yq"
  note "cpu-guard on $BOX: yq is not installed (PATH $PATH, nor in the known dirs): the cnf env.box.cpu_guard is not read, a SHED sheds no job and only cordons. Install yq or set CPU_GUARD_YQ_DIRS; one note until it is found."
}

box() { if declare -F spl_box_name >/dev/null; then spl_box_name; else printf '%s' "${HOSTNAME%%.*}"; fi; }

# cnf_read: sets C_HIGH C_HYST C_MIN C_UNDO C_MAXSHED C_JOBS from the cnf, through a cache that
# is read again only when a cnf file is newer than it (test -nt, no fork).
cnf_read() {
  local dir="${CPU_GUARD_CNF_DIR:-$HERE/../../../../csi-spl-cnf/csi-spl}" envn
  envn="${CPU_GUARD_ENV:-$(boxenv SPOOL_FLEET_ENV || echo prd)}"
  local all="$dir/all.env.yaml" one="$dir/$envn.env.yaml" cache="$DIR/cnf.$envn.$BOX" l
  C_HIGH="" C_HYST=10 C_MIN=10 C_UNDO=3 C_MAXSHED=60 C_JOBS=""
  [ -r "$all" ] || { say "WARN no cnf at $all: no cnf band, hysteresis 10, cordon 10 min, max shed 60 min, no job to shed"; return 0; }
  [ -r "$one" ] || one=""
  if [ ! -f "$cache" ] || [ "$all" -nt "$cache" ] || { [ -n "$one" ] && [ "$one" -nt "$cache" ]; }; then
    local yq; yq="$(yq_bin)" || { no_yq; return 0; }
    [ "$DRY" = 1 ] || [ ! -f "$DIR/no-yq" ] || rm -f "$DIR/no-yq"
    # shellcheck disable=SC2016 # yq's own $g
    BOX="$BOX" "$yq" ea -r '. as $i ireduce ({}; . * $i) | (.env.box.cpu_guard // {}) as $g | [
      "high=" + ((($g.high_pct_by_box // {})[strenv(BOX)] // "") | tostring),
      "hyst=" + ((($g.hysteresis_pct_by_box // {})[strenv(BOX)] // $g.hysteresis_pct // 10) | tostring),
      "min=" + ($g.cordon_min // 10 | tostring),
      "undo=" + ((($g.undo_after_samples_by_box // {})[strenv(BOX)] // $g.undo_after_samples // 3) | tostring),
      "maxshed=" + ($g.max_shed_min // 60 | tostring),
      "jobs=" + (($g.shed_jobs // []) | join(" "))] | .[]' "$all" ${one:+"$one"} >"$cache.tmp" 2>/dev/null &&
      mv -f "$cache.tmp" "$cache" || { rm -f "$cache.tmp"; say "WARN the cnf did not parse ($all${one:+ $one})"; return 0; }
  fi
  while IFS= read -r l; do
    case "$l" in
      high=*) C_HIGH="${l#high=}" ;; hyst=*) C_HYST="${l#hyst=}" ;;
      min=*) C_MIN="${l#min=}" ;; undo=*) C_UNDO="${l#undo=}" ;; jobs=*) C_JOBS="${l#jobs=}" ;;
      maxshed=*) C_MAXSHED="${l#maxshed=}" ;;
    esac
  done <"$cache"
}

alert_from() {
  local id
  for id in "${CPU_GUARD_ALERT_FROM:-}" "${SPOOL_AGENT_ID:-}" \
    "$(sed -n 's/^LEASE_ORCH=//p' "$SPOOL_ROOT/dispatch/lease.conf" 2>/dev/null | tail -1)"; do
    [[ "$id" =~ ^([acgmq]-[0-9]{3}|[A-Z]{2,4}-[0-9]+)$ ]] && { printf '%s' "$id"; return 0; }
  done
  return 1
}

# note BODY: one spool note to the orchestrator; a failure is a WARN line.
note() {
  local send="${CPU_GUARD_ALERT_SEND_BIN:-$HERE/../features/spawn-agents/scripts/spool-send.sh}" from
  [ "$send" = none ] && return 0
  [ -f "$send" ] || { say "WARN no spool-send.sh at $send: note not sent"; return 0; }
  from="$(alert_from)" || { say "WARN no agent id to send the note from (CPU_GUARD_ALERT_FROM, SPOOL_AGENT_ID, LEASE_ORCH): not sent"; return 0; }
  if bash "$send" --from "$from" --to "${CPU_GUARD_ALERT_TO:-orchestrator}" --kind note \
    --task "cpu-guard-$BOX" --body "$1" >/dev/null 2>&1; then say "INFO note sent"
  else say "WARN the note failed to send via $send"; fi
}

# cordon_on: the box's cordon file, by=cpu-guard, until now + C_MIN min;
# a live cordon someone else set is left as it is. One past its until= (or
# with no until=<epoch>) is none, as the cordon readers count it
# (spl_box_cordon_active), so it is replaced (SPL-8340: an expired one kept
# the guard's own cordon off for good). 0 when the guard's cordon is written,
# 1 when it is not (someone else's kept, a dir or write that failed).
cordon_on() {
  local f="$CORDON_DIR/$BOX" l="" u
  [ -f "$f" ] && { IFS= read -r l <"$f" || true; }
  case "$l" in
    "" | *" by=cpu-guard "*) ;;
    *)
      u="${l#until=}"; u="${u%% *}"
      if [[ "$l" == until=* && "$u" =~ ^[0-9]{1,12}$ ]] && ((10#$u > EPOCHSECONDS)); then
        say "INFO $f is someone else's cordon: kept"; return 1
      fi
      say "INFO $f is someone else's cordon, expired or without until= ($l): replaced" ;;
  esac
  [ -d "$CORDON_DIR" ] || mkdir -p "$CORDON_DIR" || return 1
  printf 'until=%s at=%(%Y-%m-%dT%H:%M:%SZ)T by=cpu-guard min=%s\n' "$((EPOCHSECONDS + C_MIN * 60))" -1 "$C_MIN" >"$f.tmp" &&
    mv -f "$f.tmp" "$f"
}

# cordon_off: lifts the cordon only when this guard set it. 0 when it lifted
# one, 1 when there was none or it is someone else's (kept).
cordon_off() {
  local f="$CORDON_DIR/$BOX" l=""
  [ -f "$f" ] || return 1
  IFS= read -r l <"$f" || true
  case "$l" in *" by=cpu-guard "*) rm -f "$f" ;; *) say "INFO $f is someone else's cordon: kept"; return 1 ;; esac
}

# publish WHAT: after the guard set (SHED) or lifted (UNDO) its own cordon,
# this box's BOX-0 row (cordon=) is published at once, so every box's placer
# reads it now, not up to 5 min later at the next box-stats tick (SPL-8684: a
# placer on another box sent a spawn to a box its guard had cordoned 1 min
# before, which refused it). The same call do_spl_box_cordon makes (SPL-8586):
# ./run -a do_spl_box_cordon_publish, i.e. spl_box_cordon_publish. Best
# effort: capped at CPU_GUARD_PUBLISH_TIMEOUT_S (30) s, never fails the tick,
# one line. CPU_GUARD_PUBLISH_CMD replaces ./run (a test); none: no publish.
publish() {
  local cmd="${CPU_GUARD_PUBLISH_CMD:-$HERE/../../../run}" out rc l line=""
  [ "$cmd" = none ] && return 0
  out="$(timeout "${CPU_GUARD_PUBLISH_TIMEOUT_S:-30}" "$cmd" -a do_spl_box_cordon_publish 2>&1)"; rc=$?
  while IFS= read -r l; do [[ "$l" == *"box-cordon: "* ]] && line="box-cordon: ${l#*box-cordon: }"; done <<<"$out"
  if ((rc != 0)); then say "WARN $1: the BOX-0 row was not published (do_spl_box_cordon_publish rc $rc${line:+: $line}): the other boxes read it at the next box-stats tick"
  elif [ -n "$line" ]; then say "INFO $1: $line"
  else say "INFO $1: no BOX-0 row published (no fleet here)"; fi
  return 0
}

shed_on() {  # PCT HIGH
  local j
  { printf '# by=cpu-guard box=%s at=%(%Y-%m-%dT%H:%M:%SZ)T pct=%s high=%s max_shed_s=%s\n' "$BOX" -1 "$1" "$2" "$((10#$C_MAXSHED * 60))"
    for j in $C_JOBS; do printf '%s\n' "$j"; done; } >"$SHED.tmp" && mv -f "$SHED.tmp" "$SHED"
}

# under_reset: drops the count of ticks under low (a test, no fork when none).
under_reset() { [ "$DRY" = 1 ] || [ ! -f "$UNDER" ] || rm -f "$UNDER"; }

undo() {  # WHY
  if [ "$DRY" = 1 ]; then say "WOULD UNDO $1"; return 0; fi
  local lifted=0
  rm -f "$SHED" "$UNDER"; cordon_off && lifted=1
  say "UNDO $1"
  ((lifted == 0)) || publish UNDO
  note "cpu-guard UNDO on $BOX: $1; the shed crons run again, the guard's cordon is lifted"
}

[ -d "$DIR" ] || mkdir -p "$DIR" || { say "FATAL cannot create $DIR"; exit 2; }
BOX="$(box)"
read -r _cpu u n s i w q sq st _rest <"${CPU_GUARD_STAT:-/proc/stat}" || { say "FATAL no cpu line in ${CPU_GUARD_STAT:-/proc/stat}"; exit 2; }
prev="" pat=0
[ -f "$DIR/stat" ] && { IFS= read -r prev <"$DIR/stat" || true; }
[ -n "$prev" ] && read -r pat pu pn ps pi pw pq psq pst <<<"$prev"
# a verdict needs a sample at least CPU_GUARD_MIN_GAP_S (30) old: two ticks
# seconds apart (a hand run after the cron's) read a few jiffies, not a load
[[ "$pat" =~ ^[0-9]+$ && -n "${pst:-}" ]] || prev=""
if [ -n "$prev" ] && ((EPOCHSECONDS - pat < ${CPU_GUARD_MIN_GAP_S:-30})); then
  say "INFO the last sample is $((EPOCHSECONDS - pat)) s old (< ${CPU_GUARD_MIN_GAP_S:-30} s): no verdict this tick, it is kept"
  exit 0
fi
[ "$DRY" = 1 ] || printf '%s %s %s %s %s %s %s %s %s\n' "$EPOCHSECONDS" "$u" "$n" "$s" "$i" "$w" "$q" "$sq" "$st" >"$DIR/stat"
[ -n "$prev" ] || { say "INFO first sample on $BOX: the next tick has a minute to compare"; exit 0; }
dus=$(( (u + n) - (pu + pn) )); dsy=$(( (s + q + sq) - (ps + pq + psq) ))
dtot=$(( (u + n + s + i + w + q + sq + st) - (pu + pn + ps + pi + pw + pq + psq + pst) ))
((dtot > 0 && dus >= 0 && dsy >= 0)) || { say "INFO the counters went back (a reboot?): no verdict this tick"; exit 0; }
pct=$(( (dus + dsy) * 100 / dtot ))

cnf_read
high="${CPU_GUARD_HIGH_PCT:-}" src=env
[ -n "$high" ] || { high="$(boxenv SPOOL_BOX_CPU_HIGH_PCT)" && src=box.env; } || true
[ -n "$high" ] || { high="$C_HIGH"; src=cnf; }
shed=0; [ -f "$SHED" ] && shed=1
if [ -z "$high" ]; then
  say "OK $BOX us+sy ${pct}% unguarded (no band: CPU_GUARD_HIGH_PCT, box.env SPOOL_BOX_CPU_HIGH_PCT, cnf env.box.cpu_guard.high_pct_by_box)"
  ((shed)) && undo "the band is gone"
  exit 0
fi
# knob VAR ENV BOXENV CNF: VAR = the first set of the env, box.env and cnf
# value (the cnf's own by_box over its fleet value), VAR_src = which one
knob() {
  local v="${!2:-}" s=env
  [ -n "$v" ] || { v="$(boxenv "$3")"; s=box.env; }
  [ -n "$v" ] || { v="$4"; s=cnf; }
  printf -v "$1" '%s' "$v"; printf -v "$1_src" '%s' "$s"
}
hyst="" hyst_src="" undo_after="" undo_after_src=""
knob hyst CPU_GUARD_HYSTERESIS_PCT SPOOL_BOX_CPU_HYSTERESIS_PCT "$C_HYST"
knob undo_after CPU_GUARD_UNDO_AFTER SPOOL_BOX_CPU_UNDO_AFTER "$C_UNDO"
[[ "$high" =~ ^[0-9]{1,3}$ && "$hyst" =~ ^[0-9]{1,3}$ && "$C_MIN" =~ ^[0-9]{1,4}$ && "$undo_after" =~ ^[0-9]{1,3}$ && "$C_MAXSHED" =~ ^[0-9]{1,5}$ ]] &&
  ((high >= 1 && high <= 100 && C_MIN >= 1 && undo_after >= 1)) ||
  { say "FATAL a band must be 1..100 %, hysteresis 0..999, cordon_min >= 1, undo_after_samples 1..999, max_shed_min 0..99999: high='$high' ($src) hysteresis='$hyst' ($hyst_src) cordon_min='$C_MIN' undo_after_samples='$undo_after' ($undo_after_src) max_shed_min='$C_MAXSHED'"; exit 2; }
low=$((high - hyst))

if ((pct > high)); then
  under_reset
  if ((shed)); then
    [ "$DRY" = 1 ] || cordon_on
    say "SHED $BOX us+sy ${pct}% > ${high}% ($src): still shed"
    exit 0
  fi
  if [ "$DRY" = 1 ]; then say "WOULD SHED $BOX us+sy ${pct}% > ${high}% ($src): ${C_JOBS:-<no job>}"; exit 0; fi
  cordoned=0; shed_on "$pct" "$high"; cordon_on && cordoned=1
  say "SHED $BOX us+sy ${pct}% > ${high}% ($src): ${C_JOBS:-<no job>} skip until under ${low}%; cordoned"
  ((cordoned == 0)) || publish SHED
  note "cpu-guard SHED on $BOX: us+sy ${pct}% over its band high ${high}% ($src). Shed every-minute crons: ${C_JOBS:-none listed}; box cordoned. Undone below ${low}%."
  exit 0
fi
if ((shed && pct < low)); then
  n=0; [ -f "$UNDER" ] && { read -r n <"$UNDER" || true; }
  [[ "$n" =~ ^[0-9]+$ ]] || n=0
  n=$((n + 1))
  if ((n >= undo_after)); then undo "us+sy ${pct}% < ${low}% (high ${high}% - ${hyst}), $n ticks in a row"; exit 0; fi
  [ "$DRY" = 1 ] || { printf '%s\n' "$n" >"$UNDER"; cordon_on; }
  say "SHED $BOX us+sy ${pct}% under ${low}% $n/$undo_after: still shed"
  exit 0
fi
under_reset
((shed)) && { [ "$DRY" = 1 ] || cordon_on; say "SHED $BOX us+sy ${pct}% not under ${low}% yet: still shed"; exit 0; }
say "OK $BOX us+sy ${pct}% <= ${high}% ($src)"
exit 0

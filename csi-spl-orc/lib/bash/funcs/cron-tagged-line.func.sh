#!/bin/bash
#------------------------------------------------------------------------------
# @description Drop every crontab line tagged `# <tag>` (matched only as the
# @description whole END of a line, so a line that merely contains the tag
# @description mid-line stays), append <line> when one is given, and report
# @description whether the crontab changed: "OK cron: nothing to change", or
# @description the diff before -> after (PLAN in a dry run, DO otherwise).
# @description Writes the crontab only when <dry> is 0 and it changed, after
# @description creating <log-dir> when a line is appended. The install-cron
# @description actions share it; each keeps its own final message and rc:
# @description   cron_drop_tagged_line ... || return $(( $? == 2 ? 0 : 1 ))
# @param crontab-cmd (required) - the crontab command (a fake one in tests)
# @param tag (required) - the tag, without the leading "# "
# @param dry (required) - 1 plans only, 0 writes
# @param log-dir (required) - created before a line is appended for real
# @param line (optional) - the line to append; empty or absent only drops
# @return 0 the crontab was written; 2 nothing was written (unchanged, or a
# @return dry run; already reported); 1 FATAL (logged)
# @example cron_drop_tagged_line crontab csi-spl:docker-prune 0 /var/log/x "$want"
#------------------------------------------------------------------------------
cron_drop_tagged_line() {
  local ct="$1" tag="$2" dry="$3" logdir="$4" line="${5:-}" before after
  before="$(mktemp)"; after="$(mktemp)"
  $ct -l 2>/dev/null >"$before" || true
  awk -v suf=" # $tag" '{ l = length($0); s = length(suf); if (l >= s && substr($0, l - s + 1) == suf) next; print }' "$before" >"$after"
  [[ -n "$line" ]] && printf '%s\n' "$line" >>"$after"
  if cmp -s "$before" "$after"; then
    echo "OK cron: nothing to change"; rm -f "$before" "$after"; return 2
  fi
  echo "$([[ "$dry" == 1 ]] && echo PLAN || echo DO) cron: the crontab before -> after"
  diff -u --label before --label after "$before" "$after" | sed 's/^/  /' || true
  if [[ "$dry" == 1 ]]; then
    rm -f "$before" "$after"; do_log "OK DRY_RUN nothing was touched. Re-run with DRY_RUN=0."; return 2
  fi
  if [[ -n "$line" ]] && ! mkdir -p "$logdir"; then
    rm -f "$before" "$after"; do_log "FATAL cannot create $logdir (the log dir)"; return 1
  fi
  $ct "$after" || { rm -f "$before" "$after"; do_log "FATAL crontab refused the new file"; return 1; }
  rm -f "$before" "$after"
}

# cron_refuse_linked_worktree <dry> [allow] [fatal_verb] [warn_noun]: refuse an
# install from a linked git worktree ($PROJ_PATH vanishes with it); dry=1 warns
# and returns 0, dry=0 logs FATAL and returns 1. allow=1 skips the check (for
# tests). Optional fatal_verb (default "install") and warn_noun (default "the
# path below") preserve caller wording verbatim.
cron_refuse_linked_worktree() {
  local dry="$1" allow="${2:-0}" fatal_verb="${3:-install}" warn_noun="${4:-the path below}" gd cd
  [[ "$allow" == 1 ]] && return 0
  gd="$(git -C "$PROJ_PATH" rev-parse --path-format=absolute --git-dir 2>/dev/null || true)"
  cd="$(git -C "$PROJ_PATH" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  [[ -n "$gd" && "$gd" != "$cd" ]] || return 0
  if [[ "$dry" == 0 ]]; then
    do_log "FATAL $PROJ_PATH is a linked worktree: $fatal_verb from the main checkout - nothing changed"
    return 1
  fi
  echo "WARN $PROJ_PATH is a linked worktree: $warn_noun would vanish with it; install from the main checkout"
}

# cron_zone_tick <schedule>: the five fields the crontab carries for an
# hour/day job: its minute, every hour. cron_zone_gate_pre decides the rest.
cron_zone_tick() { printf '%s * * * *' "${1%%[[:space:]]*}"; }

# cron_zone_gate_pre <orc dir> <zone> <schedule>: print the crontab words that
# run the job after them only at <schedule> in <zone> (cron-zone-gate.sh, spec
# 207 rule 5); rc 1 and a FATAL line on stderr for a zone with no tzdata file.
cron_zone_gate_pre() {
  local orc="$1" zone="$2" m h dom mon dow
  [[ "$zone" =~ ^[A-Za-z][A-Za-z0-9_+-]*(/[A-Za-z0-9_+-]+)*$ && -f "/usr/share/zoneinfo/$zone" ]] ||
    { echo "FATAL cron_zone_gate_pre: unknown time zone '$zone'" >&2; return 1; }
  read -r m h dom mon dow <<<"$3"
  printf "%s/src/bash/scripts/cron-zone-gate.sh %s '%s' " "$orc" "$zone" "$m $h $dom $mon $dow"
}

# cron_zone_line_sched <crontab line>: the `<schedule> <zone>` a gated line
# runs at; nothing and rc 1 for a line with no gate (it runs at box time)
cron_zone_line_sched() {
  [[ "$1" =~ cron-zone-gate\.sh\ ([^\ ]+)\ \'([^\']+)\'\  ]] || return 1
  printf '%s %s' "${BASH_REMATCH[2]}" "${BASH_REMATCH[1]}"
}

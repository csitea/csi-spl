#!/usr/bin/env bash
#------------------------------------------------------------------------------
# auth-replica-member.inc.sh - what auth-replica-member.sh (SPL-9889) installs
# beside the login on a member's computer, all under its user's home: yq and jq
# when missing (release files, sha256 checked; jq's as cnf env.box.toolchain.jq)
# and the 5 min timer. Sourced; reads BIN, SELF and die of that script.
#------------------------------------------------------------------------------
# shellcheck disable=SC2154  # BIN and SELF are the sourcing script's
UD="$HOME/.config/systemd/user"; UNIT=spool-login

# get_tool <name> <url> <sha256>: a release file into ~/.local/bin, checked
get_tool() {
  local t; t="$(mktemp)" || return 1
  curl -fsSL --retry 2 -o "$t" "$2" && [[ "$(sha256sum "$t" | cut -d' ' -f1)" == "$3" ]] && mkdir -p "$BIN" && install -m 755 "$t" "$BIN/$1"
  local rc=$?; rm -f "$t"; return "$rc"
}
yq4() { yq --version 2>/dev/null | grep -E 'mikefarah|version v?4\.' >/dev/null; }
tools() {
  local a=amd64 y=cfbbb9ba72c9402ef4ab9d8f843439693dfb380927921740e51706d90869c7e1 c
  local j=5942c9b0934e510ee61eb3e30273f1b3fe2590df93933a93d7c58b81d19c8ff5
  [[ "$(uname -m)" != aarch64 ]] || { a=arm64 y=a8186efb079673293289f8c31ee252b0d533c7bb8b1ada6a778ddd5ec0f325b6
    j=4dd2d8a0661df0b22f1bb9a1f9830f06b6f3b8f7d91211a1ef5d7c4f06a8b4a5; }
  yq4 || get_tool yq "https://github.com/mikefarah/yq/releases/download/v4.43.1/yq_linux_$a" "$y"
  command -v jq >/dev/null || get_tool jq "https://github.com/jqlang/jq/releases/download/jq-1.7.1/jq-linux-$a" "$j"
  yq4 || die 3 "yq v4 is missing and could not be installed into $BIN"
  for c in jq flock timeout curl claude; do command -v "$c" >/dev/null || die 3 "$c is missing on this computer: install it, then paste the line again"; done
}

user_systemd() { command -v systemctl >/dev/null && systemctl --user show-environment >/dev/null 2>&1; }
# cron_set [line]: our crontab line replaced (none = removed), every other kept;
# read whole before the write
cron_set() {
  local cur; cur="$(crontab -l 2>/dev/null | grep -v "# $UNIT\$")"
  printf '%s\n' ${cur:+"$cur"} "$@" | crontab -
}
timer_on() {
  if user_systemd; then
    mkdir -p "$UD" && printf '[Unit]\nDescription=the Claude login of the spool fleet\n[Service]\nType=oneshot\nExecStart=/usr/bin/env bash "%s" tick\n' "$SELF" >"$UD/$UNIT.service" &&
      printf '[Unit]\nDescription=fetch the Claude login every 5 min\n[Timer]\nOnStartupSec=1min\nOnUnitActiveSec=5min\n[Install]\nWantedBy=timers.target\n' >"$UD/$UNIT.timer" &&
      systemctl --user daemon-reload && systemctl --user enable --now "$UNIT.timer" >/dev/null 2>&1
  elif command -v crontab >/dev/null; then
    cron_set "*/5 * * * * bash \"$SELF\" tick >/dev/null 2>&1 # $UNIT"
  else return 1; fi
}
timer_off() {
  if [[ -e "$UD/$UNIT.timer" ]]; then
    systemctl --user disable --now "$UNIT.timer" >/dev/null 2>&1
    rm -f "$UD/$UNIT.timer" "$UD/$UNIT.service"; systemctl --user daemon-reload 2>/dev/null
  fi
  if crontab -l 2>/dev/null | grep "# $UNIT\$" >/dev/null; then cron_set; fi
}

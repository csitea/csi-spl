# shellcheck shell=bash disable=SC2154  # AR, BIN, CRED and SELF are the sourcing script's
# auth-replica-member.inc.sh - what the setup of auth-replica-member.sh needs
# (SPL-9889): the tools, the login that was here before, the timer, the question.
CJ="$HOME/.claude.json"; UD="$HOME/.config/systemd/user"; UNIT=spool-login
# --- the tools: found once by setup, kept in $AR/tools (PATH, yq, claude) -----
yq4() { yq --version 2>/dev/null | grep -E 'mikefarah|version v?4\.' >/dev/null; }
get_tool() { # <name> <url> <sha256>: a release file into ~/.local/bin
  local t rc; t="$(mktemp)" || return 1
  curl -fsSL --retry 2 -o "$t" "https://github.com/$2" && [[ "$(sha256sum <"$t" | cut -d' ' -f1)" == "$3" ]] && mkdir -p "$BIN" && install -m 755 "$t" "$BIN/$1"
  rc=$?; rm -f "$t"; return "$rc"
}
pin_tools() {
  local c a=amd64 y=cfbbb9ba72c9402ef4ab9d8f843439693dfb380927921740e51706d90869c7e1 j=5942c9b0934e510ee61eb3e30273f1b3fe2590df93933a93d7c58b81d19c8ff5
  [[ "$(uname -m)" != aarch64 ]] || { a=arm64 y=a8186efb079673293289f8c31ee252b0d533c7bb8b1ada6a778ddd5ec0f325b6 j=4dd2d8a0661df0b22f1bb9a1f9830f06b6f3b8f7d91211a1ef5d7c4f06a8b4a5; }
  yq4 || get_tool yq "mikefarah/yq/releases/download/v4.43.1/yq_linux_$a" "$y"; hash -r
  command -v jq >/dev/null || get_tool jq "jqlang/jq/releases/download/jq-1.7.1/jq-linux-$a" "$j"
  yq4 || die 3 "yq v4 is missing and could not be installed into $BIN"
  for c in jq flock timeout curl claude; do type -P "$c" >/dev/null || die 3 "$c is missing on this computer: install it, then paste the line again"; done
  # claude through a wrapper: one from npm finds the node of this PATH, not the system's
  printf '#!/bin/bash\nPATH=%q exec %q "$@"\n' "$PATH" "$(type -P claude)" >"$AR/claude" && chmod 700 "$AR/claude" || die 1 "cannot write to $AR"
  printf '%s\n' "$PATH" "$(type -P yq)" "$(type -P claude)" >"$AR/tools" || die 1 "cannot write to $AR"
}
# --- the login that was here before -------------------------------------------
# acct_set <JSON with oauthAccount>: that one field of ~/.claude.json; {} = none
acct_set() { (umask 077; jq --slurpfile o <(printf '%s' "$1") 'del(.oauthAccount) + ($o[0] | {oauthAccount} | del(.[] | nulls))' "$CJ" >"$CJ.tmp") && mv -f "$CJ.tmp" "$CJ"; }
# own_dead: the login here is judged dead, and is still the one that was judged
# (claude itself may rewrite a dead one: then once more)
own_dead() {
  local s; for _ in 1 2 3; do
    s="$(sha256sum <"$CRED")"
    [[ "$(LOGIN_CLAUDE_BIN="$(printf %q "$AR/claude")" login_op probe)" == expired* ]] || return 1
    [[ "$s" != "$(sha256sum <"$CRED")" ]] || return 0
  done
  return 1
}
# own_aside <UTC>: a missing or dead login makes room, kept beside. One that works, or
# cannot be judged, stays (the sync refuses it); so does the one installed here.
own_aside() {
  local lab; lab="$(login_op acct)"; [[ "$lab" == none || "$lab" != "$(installed_label)" ]] || return 0
  if [[ -s "$CRED" ]]; then
    own_dead || return 0
    mv "$CRED" "$CRED.own-$1" || return 1
    say "Your old login here no longer works; it is kept as $CRED.own-$1"
  fi
  [[ "$lab" == none || "$(login_op acct)" != "$lab" ]] || { cp -p "$CJ" "$CJ.own-$1" && acct_set '{}'; }
}
# own_back <UTC>: what own_aside kept, back in place, unless another login is there now
own_back() {
  [[ ! -e "$CRED" && "$(login_op acct)" == none ]] || return 0
  [[ ! -e "$CRED.own-$1" ]] || mv -n "$CRED.own-$1" "$CRED"
  [[ ! -e "$CJ.own-$1" ]] || { acct_set "$(cat "$CJ.own-$1")" && rm -f "$CJ.own-$1"; }
}
timer_on() {
  if command -v systemctl >/dev/null && systemctl --user show-environment >/dev/null 2>&1; then
    mkdir -p "$UD" && printf '[Unit]\nDescription=the Claude login of the spool fleet\n[Service]\nType=oneshot\nExecStart=/usr/bin/env bash "%s" tick\n' "$SELF" >"$UD/$UNIT.service" &&
      printf '[Unit]\nDescription=fetch the Claude login every 5 min\n[Timer]\nOnStartupSec=1min\nOnUnitActiveSec=5min\n[Install]\nWantedBy=timers.target\n' >"$UD/$UNIT.timer" &&
      systemctl --user daemon-reload && systemctl --user enable --now "$UNIT.timer" >/dev/null 2>&1
  else
    command -v crontab >/dev/null && { crontab -l 2>/dev/null | grep -v "# $UNIT\$"; echo "*/5 * * * * bash \"$SELF\" tick >/dev/null 2>&1 # $UNIT"; } | crontab -
  fi
}
ask() {
  local yes=""; say "This signs Claude on this computer in with the Claude account of the team that runs your workspace. It is not your own account." \
    "- The team's agents on this computer work with it, and so does every claude you start here." \
    "- Everyone who can use your account on this computer, and its administrator, can read and use this sign-in." \
    "- The account's weekly limit is shared: what is used here is gone for the team too, and the other way round." \
    "- This computer looks for a newer sign-in every 5 minutes, by itself." \
    "- To undo it, at any time: bash $SELF off"
  printf 'Do you agree? Type yes: '; read -r yes; [[ "$yes" == yes ]]
}

#!/usr/bin/env bash
# S6 (spec 093 6.1): unsent text in the input box. The box held the same
# non-empty text for more than WD_INPUT_MAX s (120), the agent is idle (the
# heartbeat says idle; with no heartbeat, no moving spinner), and no attached
# client was active in the last 120 s. poke=1 when the text is poke-shaped
# (starts with ": 'SPOOL "), or (SPL-7645) holds ONLY a folded-paste
# placeholder "[Pasted text #N ...]" proved against this pane's last_poke
# stamp (matching id, pane, appearance window, no turn or human client active
# since): only that one is cleared and re-poked. A box holding only a prompt
# glyph (agy's ">") is empty.
# Usage: s6.sh ID PID PANE (WD_CTX set; see lib.inc.sh)
# the scripts dir with no dirname fork (SPL-7550); "." for a bare name, as dirname
if [[ "$0" == */* ]]; then WD_SDIR="${0%/*}"; else WD_SDIR=.; fi
# shellcheck source=lib.inc.sh
. "${WD_SDIR:-/}/lib.inc.sh"

# 0 when TXT is ONLY a CLI folded-paste placeholder provably left by our own
# poke (WD_CTX/last_poke), never a human's paste or mixed draft (SPL-7645).
s6_our_folded_poke() {  # TXT AGE CLIENT_AGE
  local t="$1" age="$2" ca="$3" re='^\[Pasted text #[0-9]+( \+[0-9]+ lines?)?\]$'
  local pts="" pto="" ppane="" since turn
  [[ "$t" != *$'\n'* && "$t" != *$'\r'* ]] || return 1
  t="${t#"${t%%[![:blank:]]*}"}"
  t="${t%"${t##*[![:blank:]]}"}"
  [[ "$t" =~ $re ]] || return 1
  [[ -r "$WD_CTX/last_poke" ]] || return 1
  IFS=$'\t' read -r pts pto ppane _ < "$WD_CTX/last_poke" || return 1
  [[ "$pts" =~ ^[0-9]+$ && "$pto" == "$WD_ID" ]] || return 1
  [[ -z "$WD_PANE" || "$ppane" == "$WD_PANE" ]] || return 1
  since=$(( WD_NOW - age ))
  (( pts <= since + ${WD_S6_POKE_SKEW:-10} && since - pts <= ${WD_S6_POKE_WINDOW:-120} )) || return 1
  turn="$(wd_epoch "$(wd_hb turn_since)")"
  [[ -n "$turn" ]] && (( turn > pts )) && return 1
  if [[ "$ca" =~ ^[0-9]+$ ]] && (( WD_NOW - ca >= pts - ${WD_S6_CLIENT_SLACK:-5} )); then
    return 1
  fi
  return 0
}

max="${WD_INPUT_MAX:-120}"
[[ -n "$WD_PID" ]] && wd_has input || exit 0
# an empty agy / grok prompt reads back as its bare prompt glyph: no text
wd_box_empty && exit 0
txt="$(wd_f input)"
age="$(wd_f input_age)"
[[ "$age" =~ ^[0-9]+$ ]] && (( age > max )) || exit 0
c="$(wd_f client_age)"
[[ "$c" =~ ^[0-9]+$ ]] && (( c <= ${WD_HUMAN_IDLE:-120} )) && exit 0
if wd_has heartbeat; then
  [[ "$(wd_hb state)" == idle ]] || exit 0
else
  wd_spin_moving && exit 0
fi
poke=0
if [[ "$txt" == ": 'SPOOL "* ]] || s6_our_folded_poke "$txt" "$age" "$c"; then
  poke=1
fi
echo "HIT S6 poke=$poke input held ${age}s: $(wd_short 80 <<<"$txt")"

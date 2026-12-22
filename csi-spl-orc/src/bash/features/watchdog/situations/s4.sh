#!/usr/bin/env bash
# S4 (spec 093 6.1): one tool call over its limit. The heartbeat is in-tool
# and the call has run longer than its cap (wd_tool_cap: 15 min, Agent /
# Monitor / Workflow / grok's get_command_or_subagent_output 60 min,
# WebFetch / WebSearch 5 min), timed from the oldest open claude transcript
# tool_use (SPL-8956), the heartbeat's tool_since only when no transcript
# says (a heartbeat frozen by cancelled hooks is not the call). Not when the
# claude transcript shows no open tool_use: a PreToolUse whose PostToolUse
# never came leaves an idle session in-tool (6.2, c-486 2026-10-07: one
# with no tool_use, 3 s after a Stop, got an Escape into the idle prompt).
# Not vibe's self.sleep: a deliberate idle wait, not a hung call (m-801@sat
# 2026-10-11, n=2: restarted every 16 min); S1 still catches unread mail.
# Not while a gate runs under the harness (wd_gate: the pre-push gate, a
# module suite, review-ready, a push; SPL-7950): it prints "S4 HELD ..."
# instead, no HIT, at any age, as the lane rotation never cuts one.
# A grok permission prompt (SPL-8612): grok_perm "<epoch> <tool>" (the
# gather's spl_wd_grok_perm: a permission_requested with no
# permission_resolved in the seat's grok events.jsonl) open longer than
# WD_GROK_PERM_MAX s (cnf env.box.grok_cli.permission_prompt_max_sec, 180) is
# a hung call too: nobody answers it on a bypass seat, and grok itself denies
# it only after ~1000 s. It needs no heartbeat (grok writes none of its own).
# Usage: s4.sh ID PID PANE (WD_CTX set; see lib.inc.sh)
# the scripts dir with no dirname fork (SPL-7550); "." for a bare name, as dirname
if [[ "$0" == */* ]]; then WD_SDIR="${0%/*}"; else WD_SDIR=.; fi
# shellcheck source=lib.inc.sh
. "${WD_SDIR:-/}/lib.inc.sh"
if [[ -n "$WD_PID" ]] && wd_has grok_perm; then
  read -r psince ptool _ < "$WD_CTX/grok_perm" || true
  pcap="${WD_GROK_PERM_MAX:-180}"; [[ "$pcap" =~ ^[0-9]+$ ]] || pcap=180
  if [[ "$psince" =~ ^[0-9]+$ ]] && (( WD_NOW - psince > pcap )); then
    gate="$(wd_gate)"
    if [[ -n "$gate" ]]; then
      echo "S4 HELD tool=$ptool permission prompt open $(( WD_NOW - psince )) s > cap $pcap s, gate pid ${gate%% *} runs: $(wd_short 120 <<<"${gate#* }")"
      exit 0
    fi
    echo "HIT S4 tool=$ptool permission_prompt since=$psince open $(( WD_NOW - psince )) s > cap $pcap s (grok events.jsonl: permission_requested, no permission_resolved)"
    exit 0
  fi
fi
[[ -n "$WD_PID" && "$(wd_hb state)" == in-tool ]] || exit 0
tool="$(wd_hb tool)"
[[ "$tool" != self.sleep ]] || exit 0
# The clock is the oldest OPEN transcript tool_use (SPL-8956), the
# heartbeat's tool_since only when the transcript cannot say.
open="$(wd_open_tool_since)"
[[ "$open" != none ]] || exit 0
if [[ "$open" =~ ^([0-9]+)\ (.+)$ ]]; then
  since="${BASH_REMATCH[1]}" tool="${BASH_REMATCH[2]}"
else
  since="$(wd_epoch "$(wd_hb tool_since)")"
fi
[[ -n "$since" ]] || exit 0
cap="$(wd_tool_cap "$tool")"
(( WD_NOW - since > cap )) || exit 0
gate="$(wd_gate)"
if [[ -n "$gate" ]]; then
  echo "S4 HELD tool=$tool ran $(( (WD_NOW - since) / 60 )) min > cap $((cap / 60)) min, gate pid ${gate%% *} runs: $(wd_short 120 <<<"${gate#* }")"
  exit 0
fi
echo "HIT S4 tool=$tool since=$since ran $(( (WD_NOW - since) / 60 )) min > cap $((cap / 60)) min"

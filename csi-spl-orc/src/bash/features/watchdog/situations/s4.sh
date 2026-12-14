#!/usr/bin/env bash
# S4 (spec 093 6.1): one tool call over its limit. The heartbeat is in-tool
# and the call has run longer than its cap (wd_tool_cap: 15 min, Agent /
# Monitor / Workflow / grok's get_command_or_subagent_output 60 min,
# WebFetch / WebSearch 5 min). Not when the
# claude transcript shows no open tool_use: a PreToolUse whose PostToolUse
# never came leaves an idle session in-tool (6.2, c-486 2026-10-07: one
# with no tool_use, 3 s after a Stop, got an Escape into the idle prompt).
# Not vibe's self.sleep: a deliberate idle wait, not a hung call (m-801@sat
# 2026-10-11, n=2: restarted every 16 min); S1 still catches unread mail.
# Not while a gate runs under the harness (wd_gate: the pre-push gate, a
# module suite, review-ready, a push; SPL-7950): it prints "S4 HELD ..."
# instead, no HIT, at any age, as the lane rotation never cuts one.
# Usage: s4.sh ID PID PANE (WD_CTX set; see lib.inc.sh)
# the scripts dir with no dirname fork (SPL-7550); "." for a bare name, as dirname
if [[ "$0" == */* ]]; then WD_SDIR="${0%/*}"; else WD_SDIR=.; fi
# shellcheck source=lib.inc.sh
. "${WD_SDIR:-/}/lib.inc.sh"
[[ -n "$WD_PID" && "$(wd_hb state)" == in-tool ]] || exit 0
tool="$(wd_hb tool)"
[[ "$tool" != self.sleep ]] || exit 0
since="$(wd_epoch "$(wd_hb tool_since)")"
[[ -n "$since" ]] || exit 0
cap="$(wd_tool_cap "$tool")"
(( WD_NOW - since > cap )) || exit 0
wd_open_tool || exit 0
gate="$(wd_gate)"
if [[ -n "$gate" ]]; then
  echo "S4 HELD tool=$tool ran $(( (WD_NOW - since) / 60 )) min > cap $((cap / 60)) min, gate pid ${gate%% *} runs: $(wd_short 120 <<<"${gate#* }")"
  exit 0
fi
echo "HIT S4 tool=$tool since=$since ran $(( (WD_NOW - since) / 60 )) min > cap $((cap / 60)) min"

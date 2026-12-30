#!/bin/bash
# spl-e1-steps.func.sh: the steps U1..U6 of do_spl_workspace_ready_e2e (spec 158 10.1, row E1).

# spl_e1_u1 <state> <slug> <email>: the create through the operator route
spl_e1_u1() {
  local st="$1" body inv mail ev
  body="$(jq -cn --arg i "$2" --arg e "$3" '{id: $i, display_name: "Readiness check", first_admin_email: $e, first_admin_role: "admin"}')"
  spl_e1_op_call "$st" POST /v1/operator/workspaces "$body" || { spl_e1_step "$st" U1 FAIL "no answer from the operator route"; return 1; }
  # on stdin, never an argument: the answer holds the workspace's root key
  jq -Rs --argjson s "$SPL_HUB_OP_STATUS" 'rtrimstr("\n") as $b | {status: $s, body: ($b | try fromjson catch $b | if type == "object" then del(.root_private_key) else . end)}' <<<"$SPL_HUB_OP_BODY" >"$st/create.json"
  inv="$(jq -r '.body.invite.status // "none"' "$st/create.json")"
  mail="$(jq -r '.body.invite.mail // "none"' "$st/create.json")"
  ev="status $SPL_HUB_OP_STATUS, invite $inv, mail $mail, box_wui_pin $(jq -r '.body.box_wui_pin.status // "none"' "$st/create.json")"
  [[ "$SPL_HUB_OP_STATUS" == 201 && "$inv" == invited && "$mail" != none && ! "$mail" =~ ^(not_sent|not_configured|send_failed)$ ]] ||
    { spl_e1_step "$st" U1 FAIL "$ev"; return 1; }
  spl_e1_step "$st" U1 PASS "$ev"
}

# spl_e1_u2 <state>: the invitee reads the mail and signs in; invite accepted
spl_e1_u2() {
  local st="$1"
  spl_e1_engine "$st" accept || { spl_e1_step "$st" U2 FAIL "accept: $(cat "$st/accept.json" 2>/dev/null)"; return 1; }
  spl_e1_wait "$st" invite "${E1_STEP_WAIT:-300}" || { spl_e1_step "$st" U2 FAIL "invite: $(spl_e1_state "$st" invite)"; return 1; }
  spl_e1_step "$st" U2 PASS "mail after $(jq -r .mail_after_s "$st/accept.json") s, signed in, invite accepted"
}

# spl_e1_u3 <state>: the host is ready, then a sign-in on it (target 60 min)
spl_e1_u3() {
  local st="$1" t tgt
  spl_e1_wait "$st" host "${E1_HOST_WAIT:-5400}" ||
    { spl_e1_step "$st" U3 FAIL "host: $(spl_e1_state "$st" host) (the operator page shows the same)"; return 1; }
  spl_e1_engine "$st" signin-host || { spl_e1_step "$st" U3 FAIL "host ready, sign-in: $(cat "$st/signin-host.json" 2>/dev/null)"; return 1; }
  t="$(awk -F'\t' '$1 == "host" { print $2 }' "$st/seen.tsv")"
  tgt="within the 60 min target"; (( t <= 3600 )) || tgt="OVER the 60 min target"
  spl_e1_step "$st" U3 PASS "host ready at +${t}s ($tgt), signed in on the address, no hop"
}

# spl_e1_u4 <state>: Docs on the address
spl_e1_u4() {
  local st="$1"
  spl_e1_wait "$st" docs "${E1_STEP_WAIT:-300}" || { spl_e1_step "$st" U4 FAIL "docs: $(spl_e1_state "$st" docs)"; return 1; }
  spl_e1_engine "$st" docs || { spl_e1_step "$st" U4 FAIL "docs store ok, the member's read: $(cat "$st/docs.json" 2>/dev/null)"; return 1; }
  spl_e1_step "$st" U4 PASS "docs ok, the member's read answers 200"
}

# spl_e1_u5 <state>: a member post, signed for the boxes
spl_e1_u5() {
  local st="$1"
  spl_e1_engine "$st" post || { spl_e1_step "$st" U5 FAIL "post: $(cat "$st/post.json" 2>/dev/null)"; return 1; }
  spl_e1_wait "$st" pin "${E1_STEP_WAIT:-300}" || { spl_e1_step "$st" U5 FAIL "pin: $(spl_e1_state "$st" pin)"; return 1; }
  spl_e1_step "$st" U5 PASS "posted and acked; pin: $(spl_e1_state "$st" pin)"
}

# spl_e1_u6 <state>: an agent answers within E1_ANSWER_WAIT of the post (R4);
# the seats' time against R1's 5 minutes is reported with it
spl_e1_u6() {
  local st="$1" posted at ans seats r1
  posted="$(jq -r '.posted_at' "$st/post.json")"
  spl_e1_wait "$st" first_answer "${E1_ANSWER_WAIT:-180}" ||
    { spl_e1_step "$st" U6 FAIL "first_answer: $(spl_e1_state "$st" first_answer); seats: $(spl_e1_state "$st" seats)"; return 1; }
  at="$(jq -r '[.steps[] | select(.step == "first_answer")][0].at // ""' "$st/ready.json")"
  [[ -n "$at" ]] && at="$(date -u -d "$at" +%s 2>/dev/null)" ||
    { spl_e1_step "$st" U6 FAIL "answered, but the readiness step names no time that reads"; return 1; }
  ans=$(( at - posted ))
  (( ans >= 0 )) || { spl_e1_step "$st" U6 FAIL "the answer's time is $(( -ans ))s before the post: not an answer to it"; return 1; }
  seats="$(awk -F'\t' '$1 == "seats" { print $2 }' "$st/seen.tsv")"
  r1="seats seated at +${seats:-?}s"
  [[ -n "$seats" ]] && (( seats > 300 )) && r1="$r1, OVER R1's 5 min"
  (( ans <= ${E1_ANSWER_WAIT:-180} )) || { spl_e1_step "$st" U6 FAIL "answered ${ans}s after the post, over ${E1_ANSWER_WAIT:-180}s; $r1"; return 1; }
  spl_e1_step "$st" U6 PASS "answered ${ans}s after the post; $r1"
}

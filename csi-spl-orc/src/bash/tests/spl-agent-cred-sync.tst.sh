#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_agent_cred_sync (SPL-6487) on a temp tree: two fake homes,
# "here" (box-a) and a sandboxed fake peer (box-b, reached through
# CRED_PEER_CMD, no ssh), FAKE agy and claude logins (no real login is read),
# fake agy and claude CLIs in each home for the proof: each logs its box,
# CLAUDE_CONFIG_DIR and args, then prints FAKE_PROOF_OUT (default ok):
#   1. agy, the source expires later -> both files copied (600, the old ones
#      kept as .bak-cred-<UTC>), the proof ran on the target box, exit 0
#   2. the source expires earlier -> nothing copied; the same files -> up to date
#   3. a file of the source login missing -> REFUSED, exit 2, nothing copied
#   4. the proof fails on the target -> every file put back from its .bak, a
#      file the copy made removed, exit 1
#   5. the output names sha prefixes only: no token, no file path, no account id
#   6. DRY_RUN=1 (the default) plans and changes nothing; peer -> here works
#   7. claude: main is never written with another account (REFUSED, exit 2);
#      slot 2 with another account is replaced, only the two .claude.json
#      fields cross; the slot 2 proof runs with CLAUDE_CONFIG_DIR
#   8. refusals: same box, neither box here, no such vendor or slot
#  10. (R7 W1) an expiry that cannot be read at the source or an existing
#      target, or a target that cannot be reached -> REFUSED, exit 2
#  11. (R7 W2) claude main whose target has a credential but no account ->
#      REFUSED, exit 2 (its label is unknown), even when the source is newer
#  12. (R7 N5) a claude proof failure puts back the credential and the
#      .claude.json; a copy that fails at file 2 puts file 1 back
#  13. (SPL-7116) CRED_REPLACE_ACCOUNT=<owner msg id>: absent -> the main
#      refusal byte for byte; not a lowercase UUID -> FATAL, exit 1, nothing
#      copied; set on a labelled main target -> replaced though older (INFO
#      lines name the id and both labels), 600, .bak-cred kept; set and the
#      proof fails -> both files put back; set on an unlabelled target ->
#      REFUSED, exit 2; DRY_RUN=1 plans only
#   9. do_spl_agent_login2_sync is the wrapper: CRED_* boxes in the caller's
#      env do not reach it; no cron row runs claude's cred sync (owner N); the
#      one agy row agy-cred-sync runs its script (SPL-7877)
#  14. (SPL-7877) agy's unified login (one token file + an empty session
#      marker), cases 1..6 above run on the cnf legacy pair (the source has no
#      unified token): a newer source -> the token copied and the marker made
#      (600, empty) beside the target's legacy pair, the proof on the target;
#      older -> nothing, the same -> up to date; the same token but no marker
#      -> the marker made alone (no token .bak); a failed proof -> the new
#      token and the made marker removed, exit 1
#  15. (SPL-7877) agy-cred-sync-cron.sh: one sync per SPOOL_LOGIN_PEERS tag,
#      this box -> the peer, DRY_RUN=0; no peers -> nothing run, no output
#  16. (SPL-7971) grok, a replica (cnf replica: true, renewal refresh_token):
#      a newer source -> the login copied with every renewal token taken out
#      (600, .bak-cred kept), the proof on the target; the same login -> up
#      to date; an older source -> nothing; a failed proof -> the old login
#      put back, exit 1; a target with its own renewal token -> REFUSED,
#      exit 2, untouched; no grok call is ever `grok login` or `grok logout`
#  17. (SPL-7971) grok-cred-sync-cron.sh: one grok sync per
#      SPOOL_GROK_LOGIN_PEERS tag (this box -> the peer), or one from
#      SPOOL_GROK_LOGIN_SOURCE (the source -> this box), DRY_RUN=0; neither
#      -> nothing run, no output
#   CONTROL (red): cases 1, 2, 3, 4, 5, 10, 11, 13, 14 and 16 each FAIL on a copy of the action with
#   that guard taken out
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0

SECRET="fake-refresh-token-$$"
ME="$(id -un)"; CRED="$PROJ_ROOT/src/bash/scripts/agent-login-cred.sh"
HH="$T/h"; PH="$T/p"; PLOG="$T/probe.log"
AT=.gemini/antigravity-cli/antigravity-oauth-token; AS=.config/antigravity/credential-user-scope
UT=.gemini/antigravity-cli/antigravity-oauth-token-unified; UM=.gemini/antigravity-unified-session
mkuni() { mkdir -p "$1/${UT%/*}"; printf '{"token":{"refresh_token":"%s","expiry":"%s"},"unified":true}\n' "$SECRET" "$2" > "$1/$UT"; : > "$1/$UM"; }
mkagy() { mkdir -p "$1/${AT%/*}" "$1/${AS%/*}"; printf '{"token":{"refresh_token":"%s","expiry":"%s"}}\n' "$SECRET" "$2" > "$1/$AT"; printf 'scope-%s-%s\n' "$SECRET" "$2" > "$1/$AS"; }
GA=.grok/auth.json
# mkgrok HOME EXPIRY [renew]: a fake grok login, two entries; "renew" gives each its renewal token
mkgrok() { mkdir -p "$1/.grok"; jq -nc --arg e "$2" --arg r "${3:+$SECRET}" \
  '{a: {access_token: "acc-\($e)", expires_at: $e}, b: {access_token: "acc2", expires_at: "2020-01-01T00:00:00Z"}}
   | if $r != "" then map_values(.refresh_token = $r) else . end' > "$1/$GA"; }
mkclaude() { mkdir -p "$1/$2"; printf '{"claudeAiOauth":{"refreshToken":"%s","expiresAt":%s}}\n' "$SECRET" "$3" > "$1/$2/.credentials.json"
  printf '{"oauthAccount":{"accountUuid":"%s"},"hasCompletedOnboarding":true,"projects":{"p":1}}\n' "$4" > "$1/$5"; }
lab() { printf 'acct-%s' "$(printf '%s' "$1" | sha256sum | cut -c1-8)"; }
reset() { local h b; rm -rf "$HH" "$PH" "$PLOG"; : > "$PLOG"
  for h in "$HH" "$PH"; do mkdir -p "$h/.local/bin"; for b in agy claude grok; do
    printf '#!/bin/bash\necho "${PROBE_AT:-box-a}|${CLAUDE_CONFIG_DIR:-}|$*" | tee -a %q >> %q\necho "${FAKE_PROOF_OUT:-ok}"\n' "$T/all-calls.log" "$PLOG" > "$h/.local/bin/$b"; chmod +x "$h/.local/bin/$b"
  done; done; }
P1='-p Reply with the single word ok.' 
PCMD="f() { PROBE_AT=box-b LOGIN_AGENT_USER=$ME LOGIN_AGENT_HOME=$PH LOGIN_SUDO= bash $CRED \"\${@:2}\"; }; f"
# runner: PROJ (the orc tree) VAR=value...
runner() { local p="$1"; shift; PROJ_ROOT="$p" SNIPPET='do_spl_agent_cred_sync' in_orc SPOOL_AGENT_USER="$ME" SPOOL_ROOT="$T/spool" \
  SPOOL_BOX_ENV="$T/spool/box.env" SPOOL_BOX_TAG=box-a CRED_PEERS=box-b=peer-dest CRED_PEER_CMD="$PCMD" CRED_AGENT_HOME="$HH" CRED_SUDO= \
  CRED_SYNC_CNF="$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml" "$@" 2>&1; }
run() { runner "$PROJ_ROOT" "$@"; }
mkdir -p "$T/spool"; : > "$T/spool/box.env"
ALL=""

# ---- the checks; each takes a runner, so the controls rerun them on a broken copy
c1_newer() { local r="$1" out rc
  reset; mkagy "$HH" 2030-01-01T00:00:00Z; mkagy "$PH" 2029-01-01T00:00:00Z
  out="$($r CRED_VENDOR=agy CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0)"; rc=$?; ALL+="$out"
  [[ $rc == 0 && "$out" == *"copied $(sha256sum < "$HH/$AT" | cut -c1-12) $(sha256sum < "$HH/$AS" | cut -c1-12), expires 2030-01-01T00:00:00Z; the agy -p proof is ok"* ]] &&
    cmp -s "$HH/$AT" "$PH/$AT" && cmp -s "$HH/$AS" "$PH/$AS" && [[ "$(stat -c %a "$PH/$AT" "$PH/$AS" | tr '\n' ' ')" == "600 600 " ]] &&
    grep -q 2029 "$PH/$AT".bak-cred-* && grep -q 2029 "$PH/$AS".bak-cred-* && [[ "$(cat "$PLOG")" == "box-b||$P1" ]] || { echo "  rc=$rc out=$out probe=$(cat "$PLOG")"; return 1; }
}
c2_older() { local r="$1" out rc out2
  reset; mkagy "$HH" 2028-01-01T00:00:00Z; mkagy "$PH" 2029-01-01T00:00:00Z
  out="$($r CRED_VENDOR=agy CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0)"; rc=$?; ALL+="$out"
  cp -p "$HH/$AT" "$T/keep"; mkagy "$HH" 2029-01-01T00:00:00Z
  out2="$($r CRED_VENDOR=agy CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0)"; ALL+="$out2"
  [[ $rc == 0 && "$out" == *"the source is not newer"*"nothing copied"* && "$out2" == *"up to date"* ]] && grep -q 2029 "$PH/$AT" &&
    ! ls "$PH/$AT".bak-cred-* >/dev/null 2>&1 && [[ ! -s "$PLOG" ]] || { echo "  rc=$rc out=$out / $out2"; return 1; }
}
c3_missing() { local r="$1" out rc
  reset; mkagy "$HH" 2030-01-01T00:00:00Z; mkagy "$PH" 2029-01-01T00:00:00Z; rm "$HH/$AS"
  out="$($r CRED_VENDOR=agy CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0)"; rc=$?; ALL+="$out"
  [[ $rc == 2 && "$out" == *"REFUSED the source has no file 2 of 2"* ]] && grep -q 2029 "$PH/$AT" && grep -q 2029 "$PH/$AS" ||
    { echo "  rc=$rc out=$out"; return 1; }
}
c4_proof() { local r="$1" out rc
  reset; mkagy "$HH" 2030-01-01T00:00:00Z; mkagy "$PH" 2029-01-01T00:00:00Z; rm "$PH/$AS"
  out="$($r CRED_VENDOR=agy CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0 FAKE_PROOF_OUT='please run /login')"; rc=$?; ALL+="$out"
  [[ $rc == 1 && "$out" == *"FAILED the agy -p proof on the target (expired)"*"put back from its .bak (restored removed)"* ]] &&
    grep -q 2029 "$PH/$AT" && [[ ! -e "$PH/$AS" ]] && ! ls "$PH/$AT".bak-cred-* >/dev/null 2>&1 || { echo "  rc=$rc out=$out"; return 1; }
}
c10_expiry() { local r="$1" out rc o2 rc2 o3 rc3
  reset; mkagy "$HH" 2030-01-01T00:00:00Z; mkagy "$PH" GARBLED-DATE
  out="$($r CRED_VENDOR=agy CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0)"; rc=$?; ALL+="$out"
  rm -rf "${PH:?}/.gemini" "$PH/.config"; mkagy "$HH" NOT-A-DATE
  o2="$($r CRED_VENDOR=agy CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0)"; rc2=$?; ALL+="$o2"
  o3="$($r CRED_VENDOR=agy CRED_SRC_BOX=box-a CRED_DST_BOX=box-b CRED_PEER_CMD=false)"; rc3=$?; ALL+="$o3"
  [[ $rc == 2 && "$out" == *"REFUSED the target's token names no expiry"* && $rc2 == 2 && "$o2" == *"REFUSED the source token names no expiry"* &&
     $rc3 == 2 && "$o3" == *"REFUSED the target's file 1 cannot be read (unreachable)"* ]] && [[ ! -e "$PH/$AT" ]] && [[ ! -s "$PLOG" ]] ||
    { echo "  rc=$rc/$rc2/$rc3 out=$out / $o2 / $o3"; return 1; }
}
c11_noacct() { local r="$1" out rc
  reset; mkclaude "$HH" .claude 1950000000000 uuid-a .claude.json; mkclaude "$PH" .claude 1800000000000 uuid-b .claude.json; rm "$PH/.claude.json"
  out="$($r CRED_VENDOR=claude CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0)"; rc=$?; ALL+="$out"
  [[ $rc == 2 && "$out" == *"REFUSED the target's main login names no account"* ]] && grep -q 1800000000000 "$PH/.claude/.credentials.json" &&
    [[ ! -e "$PH/.claude.json" ]] || { echo "  rc=$rc out=$out"; return 1; }
}
GO=4b6e759e-0000-4000-8000-00000000c129
c13_fix() { reset; mkclaude "$HH" .claude 1861920000000 uuid-a .claude.json; mkclaude "$PH" .claude 1893456000000 uuid-b .claude.json
  cp -p "$PH/.claude/.credentials.json" "$T/c13c"; cp -p "$PH/.claude.json" "$T/c13j"; }
c13_kept() { cmp -s "$T/c13c" "$PH/.claude/.credentials.json" && cmp -s "$T/c13j" "$PH/.claude.json"; }
c13_absent() { local r="$1" out rc
  c13_fix; out="$($r CRED_VENDOR=claude CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0)"; rc=$?; ALL+="$out"
  [[ $rc == 2 ]] && grep -qxF "cred-sync[claude main box-a -> box-b]: REFUSED the target's main login is another account ($(lab uuid-b), the source $(lab uuid-a)): a main login is never written with another label" <<<"$out" &&
    c13_kept && [[ ! -s "$PLOG" ]] || { echo "  rc=$rc out=$out"; return 1; }
}
c13_bad() { local r="$1" out rc v
  for v in yes "${GO^^}" "$GO " "x$GO"; do
    c13_fix; out="$($r CRED_VENDOR=claude CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0 CRED_REPLACE_ACCOUNT="$v")"; rc=$?; ALL+="$out"
    [[ $rc == 1 && "$out" == *"FATAL CRED_REPLACE_ACCOUNT must be the owner's msg id, a lowercase UUID: nothing copied"* ]] && c13_kept && [[ ! -s "$PLOG" ]] ||
      { echo "  '$v' rc=$rc out=$out"; return 1; }
  done
}
c13_swap() { local r="$1" out rc
  c13_fix; out="$($r CRED_VENDOR=claude CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0 CRED_REPLACE_ACCOUNT="$GO")"; rc=$?; ALL+="$out"
  [[ $rc == 0 ]] && cmp -s "$HH/.claude/.credentials.json" "$PH/.claude/.credentials.json" &&
    [[ "$(jq -c '[.oauthAccount.accountUuid, (keys | length)]' "$PH/.claude.json")" == '["uuid-a",3]' ]] &&
    [[ "$(stat -c %a "$PH/.claude/.credentials.json" "$PH/.claude.json" | tr '\n' ' ')" == "600 600 " ]] &&
    cmp -s "$T/c13c" "$PH"/.claude/.credentials.json.bak-cred-* && cmp -s "$T/c13j" "$PH"/.claude.json.bak-cred-* &&
    [[ "$out" == *"INFO the owner's go $GO replaces the main login's account $(lab uuid-b) with $(lab uuid-a)"* &&
       "$out" == *"INFO the source token expires earlier"*"replaced anyway, the owner asked for the account"* &&
       "$out" == *"replaced the account $(lab uuid-b) with $(lab uuid-a) on the owner's go"*"; the claude -p proof is ok"* &&
       "$(cat "$PLOG")" == "box-b||$P1 --model haiku" ]] || { echo "  rc=$rc out=$out probe=$(cat "$PLOG")"; return 1; }
}
c13_rollback() { local r="$1" out rc
  c13_fix; out="$($r CRED_VENDOR=claude CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0 CRED_REPLACE_ACCOUNT="$GO" FAKE_PROOF_OUT='please run /login')"; rc=$?; ALL+="$out"
  [[ $rc == 1 && "$out" == *"FAILED the claude -p proof on the target (expired)"*"(restored restored)"* ]] && c13_kept || { echo "  rc=$rc out=$out"; return 1; }
}
c13_unknown() { local r="$1" out rc
  c13_fix; rm "$PH/.claude.json"
  out="$($r CRED_VENDOR=claude CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0 CRED_REPLACE_ACCOUNT="$GO")"; rc=$?; ALL+="$out"
  [[ $rc == 2 && "$out" == *"REFUSED the target's main login names no account"* ]] && cmp -s "$T/c13c" "$PH/.claude/.credentials.json" &&
    [[ ! -e "$PH/.claude.json" && ! -s "$PLOG" ]] || { echo "  rc=$rc out=$out"; return 1; }
}
c13_dry() { local r="$1" out rc
  c13_fix; out="$($r CRED_VENDOR=claude CRED_SRC_BOX=box-a CRED_DST_BOX=box-b CRED_REPLACE_ACCOUNT="$GO")"; rc=$?; ALL+="$out"
  [[ $rc == 0 && "$out" == *"PLAN replaced the account $(lab uuid-b) with $(lab uuid-a) on the owner's go"*"(DRY_RUN)"* ]] && c13_kept && [[ ! -s "$PLOG" ]] &&
    ! ls "$PH"/.claude.json.bak-cred-* >/dev/null 2>&1 || { echo "  rc=$rc out=$out"; return 1; }
}
c14_newer() { local r="$1" out rc
  reset; mkuni "$HH" 2030-01-01T00:00:00Z; mkagy "$PH" 2029-01-01T00:00:00Z
  out="$($r CRED_VENDOR=agy CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0)"; rc=$?; ALL+="$out"
  [[ $rc == 0 && "$out" == *"copied $(sha256sum < "$HH/$UT" | cut -c1-12), expires 2030-01-01T00:00:00Z; the agy -p proof is ok"* ]] &&
    cmp -s "$HH/$UT" "$PH/$UT" && [[ -e "$PH/$UM" && ! -s "$PH/$UM" && "$(stat -c %a "$PH/$UT" "$PH/$UM" | tr '\n' ' ')" == "600 600 " ]] &&
    grep -q 2029 "$PH/$AT" && [[ "$(cat "$PLOG")" == "box-b||$P1" ]] || { echo "  rc=$rc out=$out probe=$(cat "$PLOG")"; return 1; }
}
c14_older() { local r="$1" out rc out2
  reset; mkuni "$HH" 2028-01-01T00:00:00Z; mkuni "$PH" 2029-01-01T00:00:00Z
  out="$($r CRED_VENDOR=agy CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0)"; rc=$?; ALL+="$out"
  cp -p "$PH/$UT" "$HH/$UT"
  out2="$($r CRED_VENDOR=agy CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0)"; ALL+="$out2"
  [[ $rc == 0 && "$out" == *"the source is not newer"*"nothing copied"* && "$out2" == *"up to date"* ]] &&
    ! ls "$PH/$UT".bak-cred-* >/dev/null 2>&1 && [[ ! -s "$PLOG" ]] || { echo "  rc=$rc out=$out / $out2"; return 1; }
}
c14_mark() { local r="$1" out rc
  reset; mkuni "$HH" 2030-01-01T00:00:00Z; mkuni "$PH" 2029-01-01T00:00:00Z; cp -p "$HH/$UT" "$PH/$UT"; rm "$PH/$UM"
  out="$($r CRED_VENDOR=agy CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0)"; rc=$?; ALL+="$out"
  [[ $rc == 0 && "$out" == *"the files up to date ($(sha256sum < "$HH/$UT" | cut -c1-12)), made 1 marker(s) of the login; the agy -p proof is ok"* ]] &&
    [[ -e "$PH/$UM" && ! -s "$PH/$UM" ]] && ! ls "$PH/$UT".bak-cred-* >/dev/null 2>&1 && [[ "$(cat "$PLOG")" == "box-b||$P1" ]] ||
    { echo "  rc=$rc out=$out probe=$(cat "$PLOG")"; return 1; }
}
c14_proof() { local r="$1" out rc
  reset; mkuni "$HH" 2030-01-01T00:00:00Z; mkagy "$PH" 2029-01-01T00:00:00Z
  out="$($r CRED_VENDOR=agy CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0 FAKE_PROOF_OUT='please run /login')"; rc=$?; ALL+="$out"
  [[ $rc == 1 && "$out" == *"FAILED the agy -p proof on the target (expired)"*"put back from its .bak (removed removed)"* ]] &&
    [[ ! -e "$PH/$UT" && ! -e "$PH/$UM" ]] && grep -q 2029 "$PH/$AT" || { echo "  rc=$rc out=$out"; return 1; }
}
strip() { jq -c 'del(.. | objects | select(has("refresh_token")) | .refresh_token)' "$1"; }
c16_newer() { local r="$1" out rc
  reset; mkgrok "$HH" 2030-01-01T00:00:00Z renew; mkgrok "$PH" 2029-01-01T00:00:00Z
  out="$($r CRED_VENDOR=grok CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0)"; rc=$?; ALL+="$out"
  [[ $rc == 0 && "$out" == *"copied $(strip "$HH/$GA" | sha256sum | cut -c1-12) (the renewal token taken out), expires 2030-01-01T00:00:00Z; the grok -p proof is ok"* ]] &&
    [[ "$(strip "$HH/$GA")" == "$(cat "$PH/$GA")" ]] && ! grep -q refresh_token "$PH/$GA" && ! grep -qF "$SECRET" "$PH/$GA" &&
    [[ "$(stat -c %a "$PH/$GA")" == 600 ]] && grep -q 2029 "$PH/$GA".bak-cred-* && grep -q refresh_token "$HH/$GA" &&
    [[ "$(cat "$PLOG")" == "box-b||$P1" ]] || { echo "  rc=$rc out=$out probe=$(cat "$PLOG")"; return 1; }
}
c16_same() { local r="$1" out rc out2 rc2
  reset; mkgrok "$HH" 2030-01-01T00:00:00Z renew; strip "$HH/$GA" > "$PH/.x"; mkdir -p "$PH/.grok"; mv "$PH/.x" "$PH/$GA"
  out="$($r CRED_VENDOR=grok CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0)"; rc=$?; ALL+="$out"
  mkgrok "$HH" 2028-01-01T00:00:00Z renew
  out2="$($r CRED_VENDOR=grok CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0)"; rc2=$?; ALL+="$out2"
  [[ $rc == 0 && "$out" == *"up to date"* && $rc2 == 0 && "$out2" == *"the source is not newer"*"nothing copied"* ]] &&
    grep -q 2030 "$PH/$GA" && ! ls "$PH/$GA".bak-cred-* >/dev/null 2>&1 && [[ ! -s "$PLOG" ]] || { echo "  rc=$rc/$rc2 out=$out / $out2"; return 1; }
}
c16_proof() { local r="$1" out rc
  reset; mkgrok "$HH" 2030-01-01T00:00:00Z renew; mkgrok "$PH" 2029-01-01T00:00:00Z; cp -p "$PH/$GA" "$T/g16"
  out="$($r CRED_VENDOR=grok CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0 FAKE_PROOF_OUT='not logged in')"; rc=$?; ALL+="$out"
  [[ $rc == 1 && "$out" == *"FAILED the grok -p proof on the target (expired)"*"put back from its .bak (restored)"* ]] && cmp -s "$T/g16" "$PH/$GA" ||
    { echo "  rc=$rc out=$out"; return 1; }
}
c16_own() { local r="$1" out rc
  reset; mkgrok "$HH" 2030-01-01T00:00:00Z renew; mkgrok "$PH" 2029-01-01T00:00:00Z renew; cp -p "$PH/$GA" "$T/g16"
  out="$($r CRED_VENDOR=grok CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0)"; rc=$?; ALL+="$out"
  [[ $rc == 2 && "$out" == *"REFUSED the target holds its own renewal token"*"nothing copied"* ]] && cmp -s "$T/g16" "$PH/$GA" && [[ ! -s "$PLOG" ]] ||
    { echo "  rc=$rc out=$out"; return 1; }
}
c5_quiet() { local all="$1"
  [[ -n "$all" && "$all" != *"$SECRET"* && "$all" != *"$T"* && "$all" != *uuid-* && "$all" != *antigravity* && "$all" != *credentials* ]] ||
    { echo "  leaked: $all"; return 1; }
}

chk() { "$1" "$2" > "$T/msg"; }
chk c1_newer run && pass "1. agy, newer source: both files copied, 600, .bak-cred kept, the proof on the target" || fail "1. $(cat "$T/msg")"
chk c2_older run && pass "2. older source: nothing copied; the same files: up to date" || fail "2. $(cat "$T/msg")"
chk c3_missing run && pass "3. a missing source file: REFUSED, exit 2, nothing copied" || fail "3. $(cat "$T/msg")"
chk c4_proof run && pass "4. a failed proof: the .bak put back, a new file removed, exit 1" || fail "4. $(cat "$T/msg")"

reset; mkagy "$HH" 2030-01-01T00:00:00Z; mkagy "$PH" 2029-01-01T00:00:00Z
out="$(run CRED_VENDOR=agy CRED_SRC_BOX=box-a CRED_DST_BOX=box-b)"; rc=$?; ALL+="$out"
[[ $rc == 0 && "$out" == *"PLAN copied"*"(DRY_RUN)"* ]] && grep -q 2029 "$PH/$AT" && [[ ! -s "$PLOG" ]] && pass "6. DRY_RUN=1 by default: plans, changes nothing, no proof" || fail "6. rc=$rc $out"
reset; mkagy "$HH" 2028-01-01T00:00:00Z; mkagy "$PH" 2029-01-01T00:00:00Z
out="$(run CRED_VENDOR=agy CRED_SRC_BOX=box-b CRED_DST_BOX=box-a DRY_RUN=0)"; rc=$?; ALL+="$out"
[[ $rc == 0 ]] && cmp -s "$PH/$AT" "$HH/$AT" && [[ "$(cat "$PLOG")" == "box-a||$P1" ]] && pass "6. peer -> here: copied, the proof here" || fail "6b. rc=$rc $out"

reset; mkclaude "$HH" .claude 1893456000000 uuid-a .claude.json; mkclaude "$PH" .claude 1861920000000 uuid-b .claude.json
out="$(run CRED_VENDOR=claude CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0)"; rc=$?; ALL+="$out"
[[ $rc == 2 && "$out" == *"REFUSED the target's main login is another account ($(lab uuid-b)"* ]] && grep -q 1861920000000 "$PH/.claude/.credentials.json" &&
  pass "7. claude main with another account: REFUSED, exit 2" || fail "7. rc=$rc $out"
mkclaude "$PH" .claude-2 1924992000000 uuid-b .claude-2/.claude.json
out="$(run CRED_VENDOR=claude CRED_SLOT=2 CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0)"; rc=$?; ALL+="$out"
[[ $rc == 0 && "$out" == *"replaced the stale account $(lab uuid-b) with $(lab uuid-a)"* ]] && cmp -s "$HH/.claude/.credentials.json" "$PH/.claude-2/.credentials.json" &&
  [[ "$(jq -c '[.oauthAccount.accountUuid, (keys | length)]' "$PH/.claude-2/.claude.json")" == '["uuid-a",3]' && "$(cat "$PLOG")" == "box-b|$PH/.claude-2|$P1 --model haiku" ]] &&
  pass "7. claude slot 2, another account: replaced (older though), two fields, proof under CLAUDE_CONFIG_DIR" || fail "7b. rc=$rc $out $(cat "$PLOG")"
out="$(run CRED_VENDOR=claude CRED_SLOT=2 CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0)"; ALL+="$out"
[[ "$out" == *"up to date ($(lab uuid-a), "* ]] && pass "7. claude slot 2 again: up to date" || fail "7c. $out"

for a in "CRED_SRC_BOX=box-a CRED_DST_BOX=box-a|the same box" "CRED_SRC_BOX=box-c CRED_DST_BOX=box-b|neither box is this one" \
         "CRED_VENDOR=nosuch CRED_SRC_BOX=box-a CRED_DST_BOX=box-b|no cnf" "CRED_SLOT=3 CRED_SRC_BOX=box-a CRED_DST_BOX=box-b|no cnf"; do
  # shellcheck disable=SC2086  # the case's VAR=value words
  out="$(run CRED_VENDOR=agy ${a%%|*} DRY_RUN=0)"; rc=$?
  [[ $rc == 2 && "$out" == *"REFUSED"*"${a#*|}"* ]] && pass "8. ${a%%|*}: REFUSED" || fail "8. ${a%%|*} rc=$rc $out"
done

out="$(SNIPPET='do_spl_agent_login2_sync' in_orc SPOOL_AGENT_USER="$ME" LOGIN2_SUDO= HOME="$T/home" SPOOL_ROOT="$T/spool" SPOOL_BOX_ENV="$T/spool/box.env" \
  CRED_SRC_BOX=box-a CRED_DST_BOX=box-b CLAUDE2_CONFIG_DIR="$T/x" DRY_RUN=0 2>&1)"; rc=$?
[[ $rc == 0 && "$out" == "login2-sync: WARN no source set"* ]] && pass "9. login2-sync is the wrapper: the caller's CRED_* boxes do not reach it" || fail "9. rc=$rc $out"
MF="$PROJ_ROOT/cnf/box-crons/box-crons.manifest"
[[ "$(grep -cE '^[a-z0-9-]+ *\|.*cred.sync' "$MF")" == 2 ]] && grep -qE '^agy-cred-sync +\| \* \* \* \* \* +\| src/bash/scripts/agy-cred-sync-cron.sh ' "$MF" &&
  grep -qE '^grok-cred-sync +\| \*/10 \* \* \* \* +\| src/bash/scripts/grok-cred-sync-cron.sh ' "$MF" &&
  grep -q 'CRED_VENDOR=agy' "$PROJ_ROOT/src/bash/scripts/agy-cred-sync-cron.sh" && grep -q 'CRED_VENDOR=grok' "$PROJ_ROOT/src/bash/scripts/grok-cred-sync-cron.sh" &&
  ! grep -q 'CRED_VENDOR=claude' "$PROJ_ROOT/src/bash/scripts/agy-cred-sync-cron.sh" "$PROJ_ROOT/src/bash/scripts/grok-cred-sync-cron.sh" &&
  pass "9. two cron rows run the cred sync, agy and grok (claude on demand)" || fail "9. the cron rows: $(grep -E 'cred.sync' "$MF")"

chk c10_expiry run && pass "10. an unreadable expiry (target, source) or an unreachable target: REFUSED, exit 2" || fail "10. $(cat "$T/msg")"
chk c11_noacct run && pass "11. claude main, a target credential with no account: REFUSED, exit 2" || fail "11. $(cat "$T/msg")"

reset; mkclaude "$HH" .claude 1950000000000 uuid-a .claude.json; mkclaude "$PH" .claude-2 1800000000000 uuid-a .claude-2/.claude.json
cp -p "$PH/.claude-2/.credentials.json" "$T/c2"; cp -p "$PH/.claude-2/.claude.json" "$T/j2"
out="$(run CRED_VENDOR=claude CRED_SLOT=2 CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0 FAKE_PROOF_OUT='hit your limit')"; rc=$?; ALL+="$out"
[[ $rc == 1 && "$out" == *"FAILED the claude -p proof on the target (limited)"*"(restored restored)"* ]] && cmp -s "$T/c2" "$PH/.claude-2/.credentials.json" && cmp -s "$T/j2" "$PH/.claude-2/.claude.json" &&
  pass "12. a claude proof failure: the credential and the .claude.json put back" || fail "12. rc=$rc $out"
reset; mkagy "$HH" 2030-01-01T00:00:00Z; mkagy "$PH" 2029-01-01T00:00:00Z; chmod 500 "$PH/${AS%/*}"
out="$(run CRED_VENDOR=agy CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0)"; rc=$?; ALL+="$out"; chmod 700 "$PH/${AS%/*}"
[[ $rc == 1 && "$out" == *"FAILED the copy of file 2"*"(restored kept)"* ]] && grep -q 2029 "$PH/$AT" && grep -q 2029 "$PH/$AS" && [[ ! -s "$PLOG" ]] &&
  pass "12. a copy that fails at file 2: file 1 put back, no proof" || fail "12b. rc=$rc $out"

chk c13_absent run && pass "13. claude main, another account, no CRED_REPLACE_ACCOUNT: the refusal byte for byte, exit 2" || fail "13a. $(cat "$T/msg")"
chk c13_bad run && pass "13. CRED_REPLACE_ACCOUNT not a lowercase UUID: FATAL, exit 1, nothing copied" || fail "13b. $(cat "$T/msg")"
chk c13_swap run && pass "13. CRED_REPLACE_ACCOUNT on a labelled main target: replaced though older, INFO id + labels, 600, .bak-cred kept" || fail "13c. $(cat "$T/msg")"
chk c13_rollback run && pass "13. CRED_REPLACE_ACCOUNT and a failed proof: the credential and the .claude.json put back, exit 1" || fail "13d. $(cat "$T/msg")"
chk c13_unknown run && pass "13. CRED_REPLACE_ACCOUNT on an unlabelled main target: REFUSED, exit 2" || fail "13e. $(cat "$T/msg")"
chk c13_dry run && pass "13. CRED_REPLACE_ACCOUNT with DRY_RUN=1: plans the replace, changes nothing" || fail "13f. $(cat "$T/msg")"

chk c14_newer run && pass "14. agy unified, newer source: the token copied, the marker made (600, empty), the target's legacy pair kept, the proof" || fail "14a. $(cat "$T/msg")"
chk c14_older run && pass "14. agy unified, older source: nothing copied; the same token: up to date, no proof" || fail "14b. $(cat "$T/msg")"
chk c14_mark run && pass "14. agy unified, the same token but no marker: the marker made alone, no token .bak, the proof" || fail "14c. $(cat "$T/msg")"
chk c14_proof run && pass "14. agy unified, a failed proof: the new token and the made marker removed, exit 1" || fail "14d. $(cat "$T/msg")"

chk c16_newer run && pass "16. grok replica, newer source: copied with every renewal token taken out, 600, .bak-cred kept, the proof" || fail "16a. $(cat "$T/msg")"
chk c16_same run && pass "16. grok replica, the same login: up to date; an older source: nothing copied, no proof" || fail "16b. $(cat "$T/msg")"
chk c16_proof run && pass "16. grok replica, a failed proof: the old login put back, exit 1" || fail "16c. $(cat "$T/msg")"
chk c16_own run && pass "16. grok replica, a target with its own renewal token: REFUSED, exit 2, untouched" || fail "16d. $(cat "$T/msg")"
[[ -s "$T/all-calls.log" ]] && ! grep -qE '^[^|]*\|[^|]*\|(login|logout)\b' "$T/all-calls.log" && GCODE="$(grep -hvE '^ *#' "$PROJ_ROOT/src/bash/run/spl-agent-cred-sync.func.sh" "$PROJ_ROOT/src/bash/scripts/grok-cred-sync-cron.sh" 2>/dev/null)"
! grep -qE '(grok|PROOF[}"]*) +(login|logout)\b' <<<"$GCODE" &&
  [[ -f "$PROJ_ROOT/src/bash/scripts/grok-cred-sync-cron.sh" ]] && pass "16. no grok call is grok login or grok logout" || fail "16e. a grok login/logout: $(cat "$T/all-calls.log")"

# 15. the cron script, its sync command stubbed: it logs the CRED_* env per call
CRON="$PROJ_ROOT/src/bash/scripts/agy-cred-sync-cron.sh"; CLOG="$T/cron-calls.log"
printf '#!/bin/bash\necho "$CRED_VENDOR $CRED_SRC_BOX $CRED_DST_BOX $DRY_RUN" >> %q\necho "cred-sync[stub]: up to date"\n' "$CLOG" > "$T/sync-stub"; chmod +x "$T/sync-stub"
cronrun() { printf '%s\n' "$@" > "$T/cron-box.env"; : > "$CLOG"
  env -u SPOOL_BOX_TAG -u SPOOL_LOGIN_PEERS SPOOL_BOX_ENV="$T/cron-box.env" AGY_SYNC_ALLOW_WORKTREE=1 AGY_SYNC_RUN_CMD="$T/sync-stub" bash "$CRON" 2>&1; }
out="$(cronrun SPOOL_BOX_TAG=box-a 'SPOOL_LOGIN_PEERS=box-b=peer-b,box-c=peer-c')"; rc=$?
[[ $rc == 0 && "$(cat "$CLOG")" == $'agy box-a box-b 0\nagy box-a box-c 0' && "$(grep -c 'cred-sync\[stub\]: up to date' <<<"$out")" == 2 ]] &&
  pass "15. the cron: one agy sync per SPOOL_LOGIN_PEERS tag, this box -> the peer, DRY_RUN=0, its line logged" || fail "15a. rc=$rc out=$out calls=$(cat "$CLOG")"
out="$(cronrun SPOOL_BOX_TAG=box-a)"; rc=$?
[[ $rc == 0 && -z "$out" && ! -s "$CLOG" ]] && pass "15. the cron, no peers: nothing run, nothing logged" || fail "15b. rc=$rc out=$out"

# 17. the grok cron: push to SPOOL_GROK_LOGIN_PEERS, pull from SPOOL_GROK_LOGIN_SOURCE
GCRON="$PROJ_ROOT/src/bash/scripts/grok-cred-sync-cron.sh"
gcronrun() { printf '%s\n' "$@" > "$T/cron-box.env"; : > "$CLOG"
  env -u SPOOL_BOX_TAG -u SPOOL_GROK_LOGIN_PEERS -u SPOOL_GROK_LOGIN_SOURCE SPOOL_BOX_ENV="$T/cron-box.env" GROK_SYNC_ALLOW_WORKTREE=1 \
    GROK_SYNC_RUN_CMD="$T/sync-stub" bash "$GCRON" 2>&1; }
out="$(gcronrun SPOOL_BOX_TAG=box-a 'SPOOL_GROK_LOGIN_PEERS=box-b=peer-b,box-c=peer-c' SPOOL_LOGIN_PEERS=box-d=peer-d)"; rc=$?
[[ $rc == 0 && "$(cat "$CLOG")" == $'grok box-a box-b 0\ngrok box-a box-c 0' && "$(grep -c 'cred-sync\[stub\]: up to date' <<<"$out")" == 2 ]] &&
  pass "17. the grok cron: one grok sync per SPOOL_GROK_LOGIN_PEERS tag, this box -> the peer, DRY_RUN=0 (SPOOL_LOGIN_PEERS not read)" || fail "17a. rc=$rc out=$out calls=$(cat "$CLOG")"
out="$(gcronrun SPOOL_BOX_TAG=box-b 'SPOOL_GROK_LOGIN_SOURCE=box-a=peer-a')"; rc=$?
[[ $rc == 0 && "$(cat "$CLOG")" == 'grok box-a box-b 0' ]] && pass "17. the grok cron: SPOOL_GROK_LOGIN_SOURCE pulls the source -> this box" || fail "17b. rc=$rc out=$out calls=$(cat "$CLOG")"
out="$(gcronrun SPOOL_BOX_TAG=box-a SPOOL_LOGIN_PEERS=box-b=peer-b)"; rc=$?
[[ $rc == 0 && -z "$out" && ! -s "$CLOG" ]] && pass "17. the grok cron, no grok peer or source: nothing run, nothing logged" || fail "17c. rc=$rc out=$out"

chk c5_quiet "$ALL" && pass "5. every output: sha prefixes and labels only, no token, path or account id" || fail "5. $(cat "$T/msg")"

# ---- red controls: a copy of the orc tree whose action lost one guard
broken() { local d="$T/ctl-$1/csi-spl-orc"; mkdir -p "$d/src/bash"
  ln -sfn "$PROJ_ROOT/lib" "$d/lib"; ln -sfn "$PROJ_ROOT/src/bash/scripts" "$d/src/bash/scripts"
  mkdir -p "$d/src/bash/run"; cp "$PROJ_ROOT"/src/bash/run/spl-agent-{cred,login2}-sync.func.sh "$d/src/bash/run/"
  sed -i "$2" "$d/src/bash/run/spl-agent-cred-sync.func.sh"; echo "$d"; }
C1="$(broken copy 's/((CS_SEXP > CS_DEXP))/false/')"
C10="$(broken expiry 's/((CS_SEXP > 0)) ||/true ||/')"
C11="$(broken noacct 's/\[\[ "\${CS_DNEW\[0\]}" == 1 \]\] || { _cs_say "REFUSED the target.s main login names no account/true || { _cs_say "x/')"
C2="$(broken newer 's/((CS_SEXP > CS_DEXP))/true/')"
C3="$(broken missing 's/\[\[ "\$sst" =~ \^\[0-9a-f\]{12}\\ \[0-9\]+\$ \]\] ||/true ||/')"
C4="$(broken restore 's/^_cs_restore() {/_cs_restore() { echo skipped; return; /')"
C5="$(broken quiet 's/^_cs_say() { echo /_cs_say() { _cs_at "$CS_SRC" fget "${CS_SFILES[0]}" 2>\/dev\/null; echo /')"
C14A="$(broken nomarker 's/^  for f in "\${CS_MNEW\[@\]}"; do$/  for f in; do/')"
C14B="$(broken nomarkrestore 's/^  for i in "\${!CS_MMADE\[@\]}"; do$/  for i in; do/')"
C14C="$(broken nolegacy 's/^  ((\${#CS_LEGACY\[@\]})) || return 0$/  return 0/')"
C16A="$(broken nostrip 's/^_cs_strip() {$/_cs_strip() { return; /')"
C16B="$(broken noown 's/\[\[ "\$k" == yes \]\] \&\& {/false \&\& {/')"
C13A="$(broken swapall 's/-z "\${CS_REPLACE:-}"/-z "x"/')"
C13B="$(broken uuid 's/\[\[ -z "\$CS_REPLACE" || /[[ -n x || /')"
C13C="$(broken unlabelled 's/\[\[ "\$CS_DLAB" != none \]\] && swap=1/[[ -n "$CS_REPLACE" ]] \&\& swap=1/')"
rc14a() { IN_ORC_RUN="spl-agent-cred-sync spl-agent-login2-sync" runner "$C14A" "$@"; }
rc14b() { IN_ORC_RUN="spl-agent-cred-sync spl-agent-login2-sync" runner "$C14B" "$@"; }
rc14c() { IN_ORC_RUN="spl-agent-cred-sync spl-agent-login2-sync" runner "$C14C" "$@"; }
rc13a() { IN_ORC_RUN="spl-agent-cred-sync spl-agent-login2-sync" runner "$C13A" "$@"; }
rc13b() { IN_ORC_RUN="spl-agent-cred-sync spl-agent-login2-sync" runner "$C13B" "$@"; }
rc13c() { IN_ORC_RUN="spl-agent-cred-sync spl-agent-login2-sync" runner "$C13C" "$@"; }
rc16a() { IN_ORC_RUN="spl-agent-cred-sync spl-agent-login2-sync" runner "$C16A" "$@"; }
rc16b() { IN_ORC_RUN="spl-agent-cred-sync spl-agent-login2-sync" runner "$C16B" "$@"; }
rc1() { IN_ORC_RUN="spl-agent-cred-sync spl-agent-login2-sync" runner "$C1" "$@"; }
rc10() { IN_ORC_RUN="spl-agent-cred-sync spl-agent-login2-sync" runner "$C10" "$@"; }
rc11() { IN_ORC_RUN="spl-agent-cred-sync spl-agent-login2-sync" runner "$C11" "$@"; }
rc2() { IN_ORC_RUN="spl-agent-cred-sync spl-agent-login2-sync" runner "$C2" "$@"; }
rc3() { IN_ORC_RUN="spl-agent-cred-sync spl-agent-login2-sync" runner "$C3" "$@"; }
rc4() { IN_ORC_RUN="spl-agent-cred-sync spl-agent-login2-sync" runner "$C4" "$@"; }
rc5() { IN_ORC_RUN="spl-agent-cred-sync spl-agent-login2-sync" runner "$C5" "$@"; }
c1_newer rc1 >/dev/null && fail "CONTROL 1: the newer copy taken out, case 1 still passes" || pass "CONTROL 1: the newer copy taken out, case 1 FAILS"
c2_older rc2 >/dev/null && fail "CONTROL 2: newer-only taken out, case 2 still passes" || pass "CONTROL 2: newer-only taken out, case 2 FAILS"
c3_missing rc3 >/dev/null && fail "CONTROL 3: the missing-source refusal taken out, case 3 still passes" || pass "CONTROL 3: the missing-source refusal taken out, case 3 FAILS"
c4_proof rc4 >/dev/null && fail "CONTROL 4: the restore taken out, case 4 still passes" || pass "CONTROL 4: the restore taken out, case 4 FAILS"
c10_expiry rc10 >/dev/null && fail "CONTROL 10: the source-expiry refusal taken out, case 10 still passes" || pass "CONTROL 10: the source-expiry refusal taken out, case 10 FAILS"
c11_noacct rc11 >/dev/null && fail "CONTROL 11: the unknown-label refusal taken out, case 11 still passes" || pass "CONTROL 11: the unknown-label refusal taken out, case 11 FAILS"
c13_absent rc13a >/dev/null && fail "CONTROL 13a: the owner-go check taken out, case 13a still passes" || pass "CONTROL 13a: the owner-go check taken out, case 13a FAILS"
c13_bad rc13b >/dev/null && fail "CONTROL 13b: the UUID check taken out, case 13b still passes" || pass "CONTROL 13b: the UUID check taken out, case 13b FAILS"
c13_unknown rc13c >/dev/null && fail "CONTROL 13e: the override lets an unlabelled target through, case 13e still passes" || pass "CONTROL 13e: the override lets an unlabelled target through, case 13e FAILS"
c13_rollback rc4 >/dev/null && fail "CONTROL 13d: the restore taken out, case 13d still passes" || pass "CONTROL 13d: the restore taken out, case 13d FAILS"
c14_newer rc14a >/dev/null && fail "CONTROL 14a: the marker make taken out, case 14a still passes" || pass "CONTROL 14a: the marker make taken out, case 14a FAILS"
c14_mark rc14a >/dev/null && fail "CONTROL 14c: the marker make taken out, case 14c still passes" || pass "CONTROL 14c: the marker make taken out, case 14c FAILS"
c14_proof rc14b >/dev/null && fail "CONTROL 14d: the marker roll back taken out, case 14d still passes" || pass "CONTROL 14d: the marker roll back taken out, case 14d FAILS"
c1_newer rc14c >/dev/null && fail "CONTROL 14e: the legacy fallback taken out, case 1 still passes" || pass "CONTROL 14e: the legacy fallback taken out, case 1 FAILS"
c16_newer rc16a >/dev/null && fail "CONTROL 16a: the renewal strip taken out, case 16a still passes" || pass "CONTROL 16a: the renewal strip taken out, case 16a FAILS"
c16_own rc16b >/dev/null && fail "CONTROL 16d: the own-login refusal taken out, case 16d still passes" || pass "CONTROL 16d: the own-login refusal taken out, case 16d FAILS"
c16_proof rc4 >/dev/null && fail "CONTROL 16c: the restore taken out, case 16c still passes" || pass "CONTROL 16c: the restore taken out, case 16c FAILS"
ALL=""; c1_newer rc5 >/dev/null
c5_quiet "$ALL" >/dev/null && fail "CONTROL 5: a file printed, case 5 still passes" || pass "CONTROL 5: a file printed, case 5 FAILS"

(( fails == 0 )) && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }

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
#  13b. (SPL-8387) CRED_REPLACE_TRUSTED: not "none" or a list of sha256 hex,
#      or set without CRED_REPLACE_ACCOUNT -> FATAL, exit 1, nothing copied;
#      "none" with the go -> another account REFUSED (no one trusted), exit 2
#      (the trusted swap itself: spl-auth-replica.tst.sh cases 4b-4g)
#   9. do_spl_agent_login2_sync is the wrapper: CRED_* boxes in the caller's
#      env do not reach it; no cron row runs claude's cred sync (owner N); the
#      agy row and the grok row each run their script (SPL-7877, SPL-8611)
#  14. (SPL-7877) agy's unified login (one token file + an empty session
#      marker), cases 1..6 above run on the cnf legacy pair (the source has no
#      unified token): a newer source -> the token copied and the marker made
#      (600, empty) beside the target's legacy pair, the proof on the target;
#      older -> nothing, the same -> up to date; the same token but no marker
#      -> the marker made alone (no token .bak); a failed proof -> the new
#      token and the made marker removed, exit 1
#  15. (SPL-7877) agy-cred-sync-cron.sh: one sync per SPOOL_LOGIN_PEERS tag,
#      this box -> the peer, DRY_RUN=0; no peers -> nothing run, no output
#  16. (SPL-8037) grok, one file .grok/auth.json keyed by its account
#      (https://auth.x.ai::<id>), expiry its ISO expires_at: a newer source ->
#      copied (600, .bak-cred kept, the account key kept), the grok -p proof
#      on the target; older -> nothing; the same -> up to date
#  17. (SPL-8611) grok-cred-sync-cron.sh: one sync per SPOOL_LOGIN_PEERS tag,
#      this box -> the peer, DRY_RUN=0; no peers or a missing box.env -> nothing
#      run; a missing tag, a worktree, or a missing run -> exit 2; a failed
#      sync or a missing timeout command -> exit 1 and the stub is not handed
#      a login file. The stub is the action, so grok is never started.
#  18. (SPL-9559) a claude target whose box.env says SPOOL_LOGIN_RENEW=0: the
#      copy lands without the renewal token, is not FAILED and nothing is put
#      back; slot 2 too; again: not newer, nothing copied; =1 or no key: the
#      same bytes; a file that is no JSON: FAILED, the old one stays; agy is
#      never touched; a source that serves the read ops alone is enough; the
#      copy lands another login and answers its sha: FAILED, the old one back
#  19. (SPL-9889) CRED_REPLACE_ONLY=<label>: a sign-in of another account between
#      the sync's read and its write (whole, its token file alone, the token file
#      gone; the target here or a peer), or between the two writes -> REFUSED,
#      exit 2, the new login untouched; one during a proof that fails stays;
#      another label or none at the first read -> REFUSED, exit 2; the named
#      account -> replaced though older, proven; its own failed proof -> put
#      back; another form, no go or slot 2 -> FATAL, exit 1
#  19f. every step of the copy and the put back fails once (c19_fault), with
#      CRED_REPLACE_ONLY set and unset, the target here and a peer: both files are
#      byte for byte the old ones, or the put back says FAILED and the .bak is there
#  20. (SPL-9889) LOGIN_CLAUDE_BIN: a failing claude first in the system part of
#      the PATH is started 0 times, the named one proves; no executable file ->
#      FATAL, exit 1, nothing written
#  21. (SPL-10288) the cost: a call's shell carries at most 1500 functions, so
#      it sourced IN_ORC_RUN's two run files, not all of them
#   CONTROL (red): cases 1, 2, 3, 4, 5, 10, 11, 13, 14 and 16 each FAIL on a copy of the action with
#   that guard taken out
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
# no login and no claude of this box: HOME is an empty dir, getent knows no other.
# A function, for the helper puts the system dirs first on its PATH.
export HOME="$T/nohome" T; mkdir -p "$HOME"
getent() { echo "x:x:1:1::$T/nohome:/bin/sh"; }; export -f getent

SECRET="fake-refresh-token-$$"
ME="$(id -un)"; CRED="$PROJ_ROOT/src/bash/scripts/agent-login-cred.sh"
HH="$T/h"; PH="$T/p"; PLOG="$T/probe.log"
AT=.gemini/antigravity-cli/antigravity-oauth-token; AS=.config/antigravity/credential-user-scope
UT=.gemini/antigravity-cli/antigravity-oauth-token-unified; UM=.gemini/antigravity-unified-session
mkuni() { mkdir -p "$1/${UT%/*}"; printf '{"token":{"refresh_token":"%s","expiry":"%s"},"unified":true}\n' "$SECRET" "$2" > "$1/$UT"; : > "$1/$UM"; }
mkagy() { mkdir -p "$1/${AT%/*}" "$1/${AS%/*}"; printf '{"token":{"refresh_token":"%s","expiry":"%s"}}\n' "$SECRET" "$2" > "$1/$AT"; printf 'scope-%s-%s\n' "$SECRET" "$2" > "$1/$AS"; }
mkclaude() { mkdir -p "$1/$2"; printf '{"claudeAiOauth":{"refreshToken":"%s","expiresAt":%s}}\n' "$SECRET" "$3" > "$1/$2/.credentials.json"
  printf '{"oauthAccount":{"accountUuid":"%s"},"hasCompletedOnboarding":true,"projects":{"p":1}}\n' "$4" > "$1/$5"; }
GK='https://auth.x.ai::fake-user'
mkgrok() { mkdir -p "$1/.grok"; printf '{"%s":{"key":"%s","refresh_token":"%s","create_time":"2026-01-01T00:00:00.000000001Z","expires_at":"%s"}}\n' "$GK" "$SECRET" "$SECRET" "$2" > "$1/.grok/auth.json"; }
lab() { printf 'acct-%s' "$(printf '%s' "$1" | sha256sum | cut -c1-8)"; }
reset() { local h b; rm -rf "$HH" "$PH" "$PLOG"; : > "$PLOG"
  for h in "$HH" "$PH"; do mkdir -p "$h/.local/bin"; for b in agy claude grok; do
    printf '#!/bin/bash\necho "${PROBE_AT:-box-a}|${CLAUDE_CONFIG_DIR:-}|$*" >> %q\necho "${FAKE_PROOF_OUT:-ok}"\n' "$PLOG" > "$h/.local/bin/$b"; chmod +x "$h/.local/bin/$b"
  done; done; }
P1='-p Reply with the single word ok.' 
PENV="$T/peer-box.env"; : > "$PENV"
PCMD="f() { echo \"\$2\" >> $T/peer-ops; LOGIN_BOX_ENV=$PENV PROBE_AT=box-b LOGIN_AGENT_USER=$ME LOGIN_AGENT_HOME=$PH LOGIN_SUDO= bash $CRED \"\${@:2}\"; }; f"
# SPL-10288: every in_orc call sources these two run files only, not all of
# them: each process an action starts copies its shell's functions first (case 21).
# shellcheck disable=SC2034 # read by in_orc (test-lib.inc.sh), which shellcheck does not follow
IN_ORC_RUN="spl-agent-cred-sync spl-agent-login2-sync"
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
c13_trusted() { local r="$1" out rc v h
  h="$(printf x | sha256sum | cut -c1-64)"
  for v in "yes|$GO" "${h^^}|$GO" "$h,|$GO" "$h|"; do
    c13_fix; out="$($r CRED_VENDOR=claude CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0 CRED_REPLACE_TRUSTED="${v%%|*}" CRED_REPLACE_ACCOUNT="${v#*|}")"; rc=$?; ALL+="$out"
    [[ $rc == 1 && "$out" == *"FATAL CRED_REPLACE_TRUSTED must be none or a comma list of sha256 hex, with CRED_REPLACE_ACCOUNT: nothing copied"* ]] && c13_kept && [[ ! -s "$PLOG" ]] ||
      { echo "  '$v' rc=$rc out=$out"; return 1; }
  done
  c13_fix; out="$($r CRED_VENDOR=claude CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0 CRED_REPLACE_TRUSTED=none CRED_REPLACE_ACCOUNT="$GO")"; rc=$?; ALL+="$out"
  [[ $rc == 2 && "$out" == *"REFUSED the target's main login is another account"*"the source trusted: no, the target: no"* ]] && c13_kept && [[ ! -s "$PLOG" ]] ||
    { echo "  none rc=$rc out=$out"; return 1; }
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
c16_newer() { local r="$1" out rc
  reset; mkgrok "$HH" 2030-01-01T00:00:00.123456789Z; mkgrok "$PH" 2029-01-01T00:00:00.123456789Z
  out="$($r CRED_VENDOR=grok CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0)"; rc=$?; ALL+="$out"
  [[ $rc == 0 && "$out" == *"copied $(sha256sum < "$HH/.grok/auth.json" | cut -c1-12), expires 2030-01-01T00:00:00Z; the grok -p proof is ok"* ]] &&
    cmp -s "$HH/.grok/auth.json" "$PH/.grok/auth.json" && [[ "$(stat -c %a "$PH/.grok/auth.json")" == 600 ]] &&
    [[ "$(jq -r 'keys[]' "$PH/.grok/auth.json")" == "$GK" ]] && grep -q 2029 "$PH/.grok/auth.json".bak-cred-* &&
    [[ "$(cat "$PLOG")" == "box-b||$P1" ]] || { echo "  rc=$rc out=$out probe=$(cat "$PLOG")"; return 1; }
}
c16_older() { local r="$1" out rc out2
  reset; mkgrok "$HH" 2028-01-01T00:00:00.5Z; mkgrok "$PH" 2029-01-01T00:00:00.5Z
  out="$($r CRED_VENDOR=grok CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0)"; rc=$?; ALL+="$out"
  cp -p "$PH/.grok/auth.json" "$HH/.grok/auth.json"
  out2="$($r CRED_VENDOR=grok CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0)"; ALL+="$out2"
  [[ $rc == 0 && "$out" == *"the source is not newer"*"nothing copied"* && "$out2" == *"up to date"* ]] && grep -q 2029 "$PH/.grok/auth.json" &&
    ! ls "$PH/.grok/auth.json".bak-cred-* >/dev/null 2>&1 && [[ ! -s "$PLOG" ]] || { echo "  rc=$rc out=$out / $out2"; return 1; }
}
hasrt() { jq -e '.claudeAiOauth | has("refreshToken") or has("refreshTokenExpiresAt")' "$1" >/dev/null; }
c18_fix() { reset; mkclaude "$HH" .claude 1893456000000 uuid-a .claude.json; mkclaude "$PH" .claude 1861920000000 uuid-a .claude.json; echo "$1" > "$PENV"
  jq -c '.claudeAiOauth += {accessToken: "at-new", refreshTokenExpiresAt: 1999999999999}' "$HH/.claude/.credentials.json" > "$T/c18" && cp "$T/c18" "$HH/.claude/.credentials.json"; }
c18_strip() { local r="$1" out rc out2 rc2 n
  c18_fix SPOOL_LOGIN_RENEW=0
  out="$($r CRED_VENDOR=claude CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0)"; rc=$?; ALL+="$out"
  out2="$($r CRED_VENDOR=claude CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0)"; rc2=$?; ALL+="$out2"; : > "$PENV"
  n="$(find "$PH/.claude" -name '.credentials.json.bak-cred-*' | wc -l)"
  [[ $rc == 0 && "$out" == *"copied "*"the claude -p proof is ok"* && "$out" != *FAILED* && $rc2 == 0 && "$out2" == *"nothing copied"* && "$n" == 1 ]] &&
    ! hasrt "$PH/.claude/.credentials.json" && [[ "$(jq -r '.claudeAiOauth.accessToken' "$PH/.claude/.credentials.json")" == at-new ]] &&
    [[ "$(stat -c %a "$PH/.claude/.credentials.json")" == 600 ]] && cmp -s "$T/c18" "$HH/.claude/.credentials.json" || { echo "  rc=$rc/$rc2 baks=$n out=$out / $out2"; return 1; }
}
c18_slot2() { local r="$1" out rc
  c18_fix SPOOL_LOGIN_RENEW=0
  out="$($r CRED_VENDOR=claude CRED_SLOT=2 CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0)"; rc=$?; ALL+="$out"; : > "$PENV"
  [[ $rc == 0 && "$out" != *FAILED* ]] && ! hasrt "$PH/.claude-2/.credentials.json" && grep -q at-new "$PH/.claude-2/.credentials.json" || { echo "  rc=$rc out=$out"; return 1; }
}
c18_keep() { local r="$1" out rc v
  for v in '' SPOOL_LOGIN_RENEW=1; do
    c18_fix "$v"; out="$($r CRED_VENDOR=claude CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0)"; rc=$?; ALL+="$out"; : > "$PENV"
    [[ $rc == 0 ]] && cmp -s "$T/c18" "$PH/.claude/.credentials.json" && hasrt "$PH/.claude/.credentials.json" || { echo "  '$v' rc=$rc out=$out"; return 1; }
  done
}
c18_agy() { local r="$1" out rc
  reset; mkagy "$HH" 2030-01-01T00:00:00Z; mkagy "$PH" 2029-01-01T00:00:00Z; echo SPOOL_LOGIN_RENEW=0 > "$PENV"
  out="$($r CRED_VENDOR=agy CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0)"; rc=$?; ALL+="$out"; : > "$PENV"
  [[ $rc == 0 ]] && cmp -s "$HH/$AT" "$PH/$AT" && cmp -s "$HH/$AS" "$PH/$AS" || { echo "  rc=$rc out=$out"; return 1; }
}
# the helper's fput alone: a claude login by its name, or by its content
c18_fput() { local out rc; c18_fix SPOOL_LOGIN_RENEW=0; cp -p "$PH/.claude/.credentials.json" "$T/c18old"
  fp() { LOGIN_BOX_ENV="$PENV" LOGIN_AGENT_USER="$ME" LOGIN_AGENT_HOME="$PH" LOGIN_SUDO='' bash "$CRED" fput "$1" 20260101T000000Z 2>&1; }
  out="$(head -c 40 "$T/c18" | fp .claude/.credentials.json)"; rc=$?
  [[ $rc == 1 && "$out" == *"cannot be stripped"* ]] && cmp -s "$T/c18old" "$PH/.claude/.credentials.json" && [[ -z "$(find "$PH/.claude" -name '.cred-in*' -o -name '*.bak-cred-*')" ]] || { echo "  cut input rc=$rc out=$out"; return 1; }
  fp other/login.json < "$T/c18" >/dev/null && ! hasrt "$PH/other/login.json" || { echo "  by content"; return 1; }
  : > "$PENV"
}
# the source is the peer and serves the read ops alone (laptop-login-serve.sh);
# the target is here, its box.env the one SPOOL_BOX_ENV names
c18_readonly() { local r="$1" out rc
  c18_fix SPOOL_LOGIN_RENEW=0; cp "$PENV" "$T/named-box.env"; : > "$PENV"; : > "$T/peer-ops"
  cp "$T/c18" "$PH/.claude/.credentials.json"; mkclaude "$HH" .claude 1861920000000 uuid-a .claude.json
  out="$($r CRED_VENDOR=claude CRED_SRC_BOX=box-b CRED_DST_BOX=box-a DRY_RUN=0 SPOOL_BOX_ENV="$T/named-box.env")"; rc=$?; ALL+="$out"
  [[ $rc == 0 ]] && ! hasrt "$HH/.claude/.credentials.json" && cmp -s "$T/c18" "$PH/.claude/.credentials.json" &&
    ! grep -qvxE 'fstat|fget|facct|facctget|facctmail' "$T/peer-ops" || { echo "  rc=$rc out=$out ops=$(sort -u "$T/peer-ops" | tr '\n' ' ')"; return 1; }
}
# 21 (SPL-10460): the source is the target's login without the renewal token
c21_fix() { c18_fix "$1"; cp -p "$T/c18" "$PH/.claude/.credentials.json"; jq -c 'del(.claudeAiOauth.refreshToken, .claudeAiOauth.refreshTokenExpiresAt)' "$T/c18" > "$HH/.claude/.credentials.json"; }
c21_keep() { local r="$1" out rc v
  for v in '' SPOOL_LOGIN_RENEW=1 SPOOL_LOGIN_RENEW=0; do
    c21_fix "$v"; out="$($r CRED_VENDOR=claude CRED_ALWAYS=1 CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0)"; rc=$?; ALL+="$out"; : > "$PENV"
    if [[ "$v" == *=0 ]]; then [[ $rc == 0 && "$out" == *"of the same expiry"*"proof is ok"* ]] && ! hasrt "$PH/.claude/.credentials.json"
    else [[ $rc == 0 && "$out" == *"kept the target's login"* && ! -s "$PLOG" && -z "$(find "$PH/.claude" -name '.cred-in*' -o -name '*.bak-cred-*')" ]] && cmp -s "$T/c18" "$PH/.claude/.credentials.json"; fi ||
      { echo "  '$v' rc=$rc out=$out"; return 1; }
  done
}
# fput alone: a failing jq writes nothing; a broken file here, or a later expiry, is replaced
c21_fput() { local out rc f="$PH/.claude/.credentials.json"; c21_fix ''; mkdir -p "$T/nojq21"; printf '#!/bin/sh\nexit 3\n' > "$T/nojq21/jq"; chmod +x "$T/nojq21/jq"
  fp21() { LOGIN_BOX_ENV="$PENV" LOGIN_AGENT_USER="$ME" LOGIN_AGENT_HOME="$PH" LOGIN_SUDO="$1" bash "$CRED" fput .claude/.credentials.json 20260101T000000Z 2>&1 < "$HH/.claude/.credentials.json"; }
  out="$(fp21 "env PATH=$T/nojq21:$PATH")"; rc=$?
  [[ $rc == 1 && "$out" == *"cannot be told"*"nothing written"* ]] && cmp -s "$T/c18" "$f" || { echo "  no jq rc=$rc out=$out"; return 1; }
  echo '{"cut' > "$f"; fp21 '' >/dev/null && cmp -s "$HH/.claude/.credentials.json" "$f" || { echo "  broken file"; return 1; }
  cp "$T/c18" "$f"; jq -c '.claudeAiOauth.expiresAt += 1000' "$HH/.claude/.credentials.json" > "$T/c21" && cp "$T/c21" "$HH/.claude/.credentials.json"
  fp21 '' >/dev/null && cmp -s "$T/c21" "$f" || { echo "  later expiry"; return 1; }
}
# the target's fput lands another login and answers that file's own sha
c18_wrong() { local r="$1" out rc
  c18_fix SPOOL_LOGIN_RENEW=0; cp -p "$PH/.claude/.credentials.json" "$T/c18old"; rm -f "$T/c18landed"
  cat > "$T/cred-wrong.sh" <<EOF
#!/bin/bash
[[ "\$1" == fput && "\$2" == */.credentials.json ]] || exec bash "$CRED" "\$@"
jq -c '.claudeAiOauth.accessToken = "at-WRONG"' | bash "$CRED" "\$@"; rc=\$?
cp "$PH/\$2" "$T/c18landed"; exit \$rc
EOF
  out="$($r CRED_VENDOR=claude CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0 CRED_PEER_CMD="${PCMD/"bash $CRED"/"bash $T/cred-wrong.sh"}")"; rc=$?; ALL+="$out"; : > "$PENV"
  [[ $rc == 1 && "$out" == *"FAILED the copy of file 1"*restored* ]] && grep -q at-WRONG "$T/c18landed" &&
    cmp -s "$T/c18old" "$PH/.claude/.credentials.json" && [[ ! -s "$PLOG" ]] || { echo "  rc=$rc out=$out"; return 1; }
}
# 19: signin DIR both|cred|json|gone: what another person's sign-in leaves in DIR
signin() { [[ "$2" == gone ]] && { rm -f "$1/.claude/.credentials.json"; return; }
  [[ "$2" == json ]] || cp "$T/new/.claude/.credentials.json" "$1/.claude/.credentials.json"; [[ "$2" == cred ]] || cp "$T/new/.claude.json" "$1/.claude.json"; }
export -f signin
same() { cmp -s "$1/.claude/.credentials.json" "$2/.claude/.credentials.json" && cmp -s "$1/.claude.json" "$2/.claude.json"; }
# c19_fix DIR: DIR holds uuid-b's login (kept in $T/old), the other home an older one of uuid-a
c19_fix() { local src="$HH"; [[ "$1" == "$HH" ]] && src="$PH"; reset; rm -rf "$T/new" "$T/old"
  mkclaude "$src" .claude 1861920000000 uuid-a .claude.json; mkclaude "$T/new" .claude 1900000000000 uuid-c .claude.json
  mkclaude "$1" .claude 1893456000000 uuid-b .claude.json; mkclaude "$T/old" .claude 1893456000000 uuid-b .claude.json; }
# c19_run R DIR HOOK [VAR=value...]: the sync into DIR; HOOK "<op> <what>" signs in when the peer gets <op>
c19_run() { local r="$1" d="$2" s=box-a t=box-b h="$3"; shift 3; [[ "$d" == "$HH" ]] && { s=box-b; t=box-a; }
  "$r" CRED_VENDOR=claude CRED_SRC_BOX=$s CRED_DST_BOX=$t DRY_RUN=0 CRED_REPLACE_ACCOUNT="$GO" CRED_REPLACE_ONLY="$(lab uuid-b)" \
    CRED_PEER_CMD="h() { [[ \"\$2\" != ${h% *} ]] || signin $d ${h#* }; $PCMD \"\$@\"; }; h" "$@"; }
c19_race() { local r="$1" out rc v d op what want
  for v in "$HH fget both" "$HH fget cred" "$HH fget gone" "$HH fget json" "$HH facctget both" "$HH facctget json" "$PH fput both" "$PH fput json" "$PH facctput both" "$PH facctput json"; do
    read -r d op what <<<"$v"; c19_fix "$d"; want="$T/new"
    [[ "$what" == both ]] || { want="$T/want"; rm -rf "$want"; cp -r "$T/old" "$want"; signin "$want" "$what"; }
    out="$(c19_run "$r" "$d" "$op $what")"; rc=$?; ALL+="$out"
    [[ $rc == 2 && "$out" == *REFUSED* && ! -s "$PLOG" && -z "$(find "$d" -name '.cred-in*' -o -name '.acct-in*' -o -name '.claude.json.bak*')" ]] &&
      { same "$want" "$d" || [[ "$what" == gone && ! -e "$d/.claude/.credentials.json" ]]; } || { echo "  ${v#*/h } rc=$rc out=$out"; return 1; }
  done
}
c19_proof() { local r="$1" out rc
  c19_fix "$HH"; printf '#!/bin/bash\nsignin %q both\necho please run /login\n' "$HH" > "$HH/.local/bin/claude"
  out="$(c19_run "$r" "$HH" "- -")"; rc=$?; ALL+="$out"
  [[ $rc == 1 && "$out" == *"FAILED the claude -p proof"*"(left left)"* ]] && same "$T/new" "$HH" || { echo "  rc=$rc out=$out"; return 1; }
}
c19_label() { local r="$1" out rc v
  for v in uuid-c none; do
    c19_fix "$HH"; if [[ $v == none ]]; then echo '{}' > "$HH/.claude.json"; else signin "$HH" both; fi
    rm -rf "$T/was"; cp -r "$HH" "$T/was"; out="$(c19_run "$r" "$HH" "- -")"; rc=$?; ALL+="$out"
    [[ $rc == 2 && "$out" == *"REFUSED the target's main login ("*"is not the account named"* && ! -s "$PLOG" ]] && diff -r "$T/was" "$HH" || { echo "  $v rc=$rc out=$out"; return 1; }
  done
}
c19_named() { local r="$1" out rc d
  for d in "$HH" "$PH"; do
    c19_fix "$d"; out="$(c19_run "$r" "$d" "- -")"; rc=$?; ALL+="$out"
    [[ $rc == 0 && "$out" == *"replaced the account $(lab uuid-b) with $(lab uuid-a)"*"proof is ok"* && "$(jq -r .oauthAccount.accountUuid "$d/.claude.json")" == uuid-a ]] &&
      grep -q 1861920000000 "$d/.claude/.credentials.json" || { echo "  rc=$rc out=$out"; return 1; }
    c19_fix "$d"; out="$(c19_run "$r" "$d" "- -" FAKE_PROOF_OUT='please run /login')"; rc=$?; ALL+="$out"
    [[ $rc == 1 && "$out" == *"(restored restored)"* ]] && same "$T/old" "$d" || { echo "  put back rc=$rc out=$out"; return 1; }
  done
}
c19_form() { local r="$1" out rc v
  for v in CRED_REPLACE_ONLY=uuid-b "CRED_REPLACE_ONLY=$(lab uuid-b)0" CRED_REPLACE_ACCOUNT= CRED_SLOT=2 "CRED_SLOT=2 CRED_SRC_BOX= CRED_DST_BOX="; do
    # shellcheck disable=SC2086  # one or more VAR=value
    c19_fix "$HH"; out="$(c19_run "$r" "$HH" "- -" $v)"; rc=$?; ALL+="$out"
    [[ $rc == 1 && "$out" == *"FATAL CRED_REPLACE_ONLY must be"* ]] && same "$T/old" "$HH" || { echo "  $v rc=$rc out=$out"; return 1; }
  done
}
# 19f: a tree whose helper is $T/flt.sh, here and as the peer's. It fails call N of
# OP at the source (S) or the target (T), FLT="<S|T> OP N HOW": none = not run, no
# answer; lost = run, the answer lost; cut = half the answer; other = another
# account's; nosu = no command as the agent user runs; nomv = its mv fails; late =
# lost, then another sign-in. $T/fired = the fault was met.
flt_make() { local d="$T/flt/csi-spl-orc"; mkdir -p "$d/src/bash/scripts"; ln -sfn "$PROJ_ROOT/lib" "$d/lib"; ln -sfn "$PROJ_ROOT/src/bash/run" "$d/src/bash/run"
  printf '#!/bin/bash\n[[ "$1" == mv ]] && exit 1\nexec "$@"\n' > "$T/nomv"; chmod +x "$T/nomv"
  cat > "$T/flt.sh" <<EOF
read -r at op n how <<<"\${FLT:-- - 0 -}"; me=S; [[ "\$LOGIN_AGENT_HOME" == "\$FLT_DIR" ]] && me=T
[[ "\$me \$1" == "\$at \$op" ]] && { echo x >> "$T/calls"; [[ "\$n" == all || \$(wc -l < "$T/calls") == "\$n" ]]; } || exec bash "$CRED" "\$@"
echo "\$FLT" >> "$T/fired"
case "\$how" in
  none) exit 255 ;;
  lost) bash "$CRED" "\$@" >/dev/null; exit 255 ;;
  late) bash "$CRED" "\$@" >/dev/null; signin "\$FLT_DIR" both; exit 255 ;;
  cut) bash "$CRED" "\$@" | head -c 40 ;;
  other) echo '{"oauthAccount":{"accountUuid":"uuid-d"},"hasCompletedOnboarding":true}' ;;
  nosu) LOGIN_SUDO=false exec bash "$CRED" "\$@" ;;
  nomv) LOGIN_SUDO="$T/nomv" exec bash "$CRED" "\$@" ;;
esac
EOF
  cp "$T/flt.sh" "$d/src/bash/scripts/agent-login-cred.sh"; }
frun() { IN_ORC_RUN="spl-agent-cred-sync spl-agent-login2-sync" runner "$T/flt/csi-spl-orc" "$@"; }
# c19_flt DIR set|"" RENEW FLT [VAR=value...]: one sync into DIR with that fault: out, rc
c19_flt() { local d="$1" only="$2" renew="$3" flt="$4"; shift 4
  c19_fix "$d"; rm -f "$T/calls" "$T/fired"; echo "SPOOL_LOGIN_RENEW=$renew" | tee "$T/spool/box.env" > "$PENV"; [[ "$only" == set ]] && only="$(lab uuid-b)"
  out="$(PCMD="${PCMD/"bash $CRED"/"bash $T/flt.sh"}" c19_run frun "$d" "- -" CRED_REPLACE_ONLY="$only" FLT="$flt" FLT_DIR="$d" "$@")"; rc=$?; ALL+="$out"
  : > "$PENV"; : > "$T/spool/box.env"; }
# flt_lane HH|PH set|"": every fault for that target, in a temp tree of its own
flt_lane() { local out rc only="$2" d f n="$T/lane-$1-$2" bad=0; mkdir -p "$n/spool"
  PCMD="${PCMD//"$T/"/"$n/"}"; T="$n" HH="$n/h" PH="$n/p" PLOG="$n/probe.log" PENV="$n/peer-box.env"; d="${!1}"; ALL=""; flt_make
  # the old login stays, or is back
  for f in "1 S fstat 1 none" "1 T fstat 1 none" "1 S facct 1 none" "1 T facct 1 none" "1 S fget 1 none" "1 S fget 1 cut" "1 S fget 2 none" "1 S fget 2 cut" "1 S fget all none" "0 S fget 1 none" "0 S fget 2 none" \
    "1 T fput 1 none" "0 T fput 1 lost" "1 T fput 1 lost" "1 T fput 1 nosu" "1 T fput 1 nomv" "1 S facctget 1 none" "1 S facctget 1 cut" "1 S facctget 1 other" \
    "0 T facctput 1 none" "0 T facctput 1 lost" "1 T facctput 1 nosu" "1 T facctput 1 nomv" "0 T fprobe 1 none" "1 T fprobe 1 lost"; do
    # unset: one source read, and the account fields as they came, as before
    [[ -z "$only" && "$f" =~ ^1\ S\ (fget\ 2|.*other) ]] && continue
    c19_flt "$d" "$only" "${f%% *}" "${f#* }"
    [[ -s "$T/fired" && $rc != 0 && "$out" != *"put-back FAILED"* ]] && same "$T/old" "$d" && [[ -z "$(find "$d" -name '.cred-in*' -o -name '.acct-in*')" ]] ||
      { echo "  $1 only='$only' $f rc=$rc out=$out"; bad=1; }
  done
  # the put back itself fails: said, and the old file is in its .bak
  for f in "1 none" "1 nosu" "1 nomv" "2 none" "2 nomv"; do
    [[ -z "$only" && "$f" == *nosu ]] && continue # unset: answers "kept", as before
    c19_flt "$d" "$only" 1 "T frestore $f" FAKE_PROOF_OUT='please run /login'
    [[ -s "$T/fired" && $rc == 1 && "$out" == *"put-back FAILED"* ]] &&
      if [[ "$f" == 1* ]]; then cmp -s "$T/old/.claude/.credentials.json" "$d"/.claude/.credentials.json.bak-cred-*; else cmp -s "$T/old/.claude.json" "$d"/.claude.json.bak-cred-*; fi ||
      { echo "  $1 only='$only' frestore $f rc=$rc out=$out"; bad=1; }
  done
  # the answer is lost, then another sign-in: that one stays
  [[ -z "$only" ]] || for f in fput facctput; do c19_flt "$d" set 0 "T $f 1 late"
    [[ $rc == 1 && "$out" == *left* ]] && same "$T/new" "$d" || { echo "  $1 $f late rc=$rc out=$out"; bad=1; }; done
  printf '%s' "$ALL" > "$T/all"; return $bad
}
c19_fault() { local d o p=() bad=0
  for d in HH PH; do for o in set ''; do (flt_lane $d "$o") > "$T/lane-$d-$o.msg" & p+=($!); done; done
  for o in "${p[@]}"; do wait "$o" || bad=1; done
  cat "$T"/lane-*.msg; ALL+="$(cat "$T"/lane-*/all)"; return $bad
}
# 20: a copy of the tree whose helper has $T/sys first in the system part of its PATH
c20_bin() { local run="$1" out rc d="$T/my bin" v
  sed "s|^PATH=\"/usr/local/sbin|PATH=\"$T/sys:/usr/local/sbin|" "$CRED" > "$T/cred-sys.sh"; grep -q "^PATH=\"$T/sys:" "$T/cred-sys.sh" || return 1; mkdir -p "$T/sys" "$d"
  printf '#!/bin/bash\necho sys >> %q\necho please run /login\n' "$T/sys.log" > "$T/sys/claude"
  printf '#!/bin/bash\necho named >> %q\necho ok\n' "$T/sys.log" > "$d/claude"; chmod +x "$T/sys/claude" "$d/claude"; : > "$d/plain"
  for v in "$d/claude" "$d/plain" "$d/none" "$d" claude; do
    c19_fix "$PH"; rm "$PH/.local/bin/claude"; : > "$T/sys.log"
    out="$($run CRED_VENDOR=claude CRED_SRC_BOX=box-a CRED_DST_BOX=box-b DRY_RUN=0 CRED_REPLACE_ACCOUNT="$GO" LOGIN_CLAUDE_BIN="$v" CRED_PEER_CMD="${PCMD/"bash $CRED"/"bash $T/cred-sys.sh"}")"; rc=$?; ALL+="$out"
    if [[ "$v" == "$d/claude" ]]; then [[ $rc == 0 && "$out" == *"proof is ok"* && "$(cat "$T/sys.log")" == named ]]
    else [[ $rc == 1 && "$out" == *"FATAL LOGIN_CLAUDE_BIN"* && ! -s "$T/sys.log" ]] && same "$T/old" "$PH"; fi || { echo "  ${v##*/} rc=$rc started=$(tr '\n' ' ' < "$T/sys.log") out=$out"; return 1; }
  done
}
c5_quiet() { local all="$1"
  [[ -n "$all" && "$all" != *"$SECRET"* && "$all" != *"$T"* && "$all" != *uuid-* && "$all" != *antigravity* && "$all" != *credentials* &&
     "$all" != *auth.x.ai* && "$all" != *auth.json* ]] ||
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
[[ "$(grep -cE 'cred.sync' "$MF")" == 2 ]] && grep -qE '^agy-cred-sync +\| \* \* \* \* \* +\| src/bash/scripts/agy-cred-sync-cron.sh ' "$MF" &&
  grep -qE '^grok-cred-sync +\| \* \* \* \* \* +\| src/bash/scripts/grok-cred-sync-cron.sh ' "$MF" &&
  grep -q 'CRED_VENDOR=agy' "$PROJ_ROOT/src/bash/scripts/agy-cred-sync-cron.sh" && ! grep -q 'CRED_VENDOR=claude' "$PROJ_ROOT/src/bash/scripts/agy-cred-sync-cron.sh" &&
  grep -q 'CRED_VENDOR=grok' "$PROJ_ROOT/src/bash/scripts/grok-cred-sync-cron.sh" && ! grep -q 'CRED_VENDOR=claude' "$PROJ_ROOT/src/bash/scripts/grok-cred-sync-cron.sh" &&
  ! grep -q 'CRED_VENDOR=agy' "$PROJ_ROOT/src/bash/scripts/grok-cred-sync-cron.sh" &&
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
chk c13_trusted run && pass "13b. CRED_REPLACE_TRUSTED malformed or without the go: FATAL, exit 1; none: another account REFUSED, exit 2" || fail "13g. $(cat "$T/msg")"
chk c13_dry run && pass "13. CRED_REPLACE_ACCOUNT with DRY_RUN=1: plans the replace, changes nothing" || fail "13f. $(cat "$T/msg")"

chk c14_newer run && pass "14. agy unified, newer source: the token copied, the marker made (600, empty), the target's legacy pair kept, the proof" || fail "14a. $(cat "$T/msg")"
chk c14_older run && pass "14. agy unified, older source: nothing copied; the same token: up to date, no proof" || fail "14b. $(cat "$T/msg")"
chk c14_mark run && pass "14. agy unified, the same token but no marker: the marker made alone, no token .bak, the proof" || fail "14c. $(cat "$T/msg")"
chk c14_proof run && pass "14. agy unified, a failed proof: the new token and the made marker removed, exit 1" || fail "14d. $(cat "$T/msg")"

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

chk c16_newer run && pass "16. grok, newer source: auth.json copied, 600, .bak-cred kept, the account key kept, the grok proof on the target" || fail "16a. $(cat "$T/msg")"
chk c16_older run && pass "16. grok, older source: nothing copied; the same file: up to date, no proof" || fail "16b. $(cat "$T/msg")"

# 17. the grok cron, its sync command stubbed. Output stays out of ALL (case 5).
GCRON="$PROJ_ROOT/src/bash/scripts/grok-cred-sync-cron.sh"; GCLOG="$T/grok-cron-calls.log"; GCMD="$T/grok-cron-cmd.log"
printf '#!/bin/bash\necho "$CRED_VENDOR $CRED_SRC_BOX $CRED_DST_BOX $DRY_RUN" >> %q\ntr "\\0" " " < /proc/$$/cmdline >> %q\nif [ "$CRED_DST_BOX" = box-c ]; then echo "FATAL stub"; exit 1; fi\necho "cred-sync[stub]: up to date"\n' "$GCLOG" "$GCMD" > "$T/grok-sync-stub"; chmod +x "$T/grok-sync-stub"
gcronrun() { printf '%s\n' "$@" > "$T/grok-box.env"; : > "$GCLOG"; : > "$GCMD"
  env -u SPOOL_BOX_TAG -u SPOOL_LOGIN_PEERS SPOOL_BOX_ENV="$T/grok-box.env" GROK_SYNC_ALLOW_WORKTREE=1 GROK_SYNC_RUN_CMD="$T/grok-sync-stub" bash "$GCRON" 2>&1; }
out="$(gcronrun SPOOL_BOX_TAG=box-a 'SPOOL_LOGIN_PEERS=box-b=peer-b,box-d=peer-d')"; rc=$?
[[ $rc == 0 && "$(cat "$GCLOG")" == $'grok box-a box-b 0\ngrok box-a box-d 0' && "$(grep -c 'cred-sync\[stub\]: up to date' <<<"$out")" == 2 && -s "$GCMD" ]] \
  && ! grep -q 'auth.json' "$GCMD" && ! grep -q '=' "$GCMD" \
  && ! grep -q 'auth.json' "$T/grok-sync-stub" && ! grep -q 'auth.json' "$GCRON" \
  && pass "17. the cron: one grok sync per peer tag, DRY_RUN=0, stub cmdline has no login file" || fail "17a. rc=$rc out=$out calls=$(cat "$GCLOG") cmd=$(cat "$GCMD")"
out="$(gcronrun SPOOL_BOX_TAG=box-a)"; rc=$?
[[ $rc == 0 && -z "$out" && ! -s "$GCLOG" ]] && pass "17. the cron, no peers: nothing run, nothing logged" || fail "17b. rc=$rc out=$out"
out="$(gcronrun 'SPOOL_LOGIN_PEERS=box-b=peer-b')"; rc=$?
[[ $rc == 2 && "$out" == *"FATAL no SPOOL_BOX_TAG"* && ! -s "$GCLOG" ]] && pass "17. the cron, peers and no tag: FATAL, exit 2, nothing run" || fail "17c. rc=$rc out=$out"
out="$(gcronrun SPOOL_BOX_TAG=box-a 'SPOOL_LOGIN_PEERS=box-c=peer-c')"; rc=$?
[[ $rc == 1 && "$out" == *"FATAL stub"* && "$(cat "$GCLOG")" == "grok box-a box-c 0" ]] && pass "17. the cron, a failed sync: exit 1" || fail "17d. rc=$rc out=$out"
out="$(gcronrun SPOOL_BOX_TAG=box-a 'SPOOL_LOGIN_PEERS=box-b=peer-b,box-c=peer-c')"; rc=$?
[[ $rc == 1 && "$out" == *"cred-sync[stub]: up to date"* && "$out" == *"FATAL stub"* && "$(grep -c grok "$GCLOG")" == 2 ]] &&
  pass "17. the cron, one peer fails: exit 1, the other peer still logged" || fail "17e. rc=$rc out=$out calls=$(cat "$GCLOG")"
: > "$GCLOG"
# 17f runs a copy under a "<x>-wt/" tree with a stub run, so it holds from any
# checkout (a CI runner, the shared one, a temp clone), not only an agent worktree.
GWT="$T/lane-wt/csi-spl-orc"; mkdir -p "$GWT/src/bash/scripts"
cp "$GCRON" "$GWT/src/bash/scripts/grok-cred-sync-cron.sh"; printf '#!/bin/sh\nexit 0\n' > "$GWT/run"; chmod +x "$GWT/run" "$GWT/src/bash/scripts/grok-cred-sync-cron.sh"
out="$(env -u SPOOL_BOX_TAG -u SPOOL_LOGIN_PEERS -u GROK_SYNC_ALLOW_WORKTREE SPOOL_BOX_ENV="$T/grok-box.env" GROK_SYNC_RUN_CMD="$T/grok-sync-stub" bash "$GWT/src/bash/scripts/grok-cred-sync-cron.sh" 2>&1)"; rc=$?
[[ $rc == 2 && "$out" == *"FATAL"*"worktree"* && ! -s "$GCLOG" ]] && pass "17. the cron in a worktree without the allow: exit 2, nothing run" || fail "17f. rc=$rc out=$out"
: > "$GCLOG"
mkdir -p "$T/plain/src/bash/scripts"; cp "$GCRON" "$T/plain/src/bash/scripts/grok-cred-sync-cron.sh"; chmod +x "$T/plain/src/bash/scripts/grok-cred-sync-cron.sh"
out="$(env -u SPOOL_BOX_TAG -u SPOOL_LOGIN_PEERS SPOOL_BOX_ENV="$T/grok-box.env" GROK_SYNC_ALLOW_WORKTREE=1 GROK_SYNC_RUN_CMD="$T/grok-sync-stub" bash "$T/plain/src/bash/scripts/grok-cred-sync-cron.sh" 2>&1)"; rc=$?
[[ $rc == 2 && "$out" == *"FATAL"*"not found"* && ! -s "$GCLOG" ]] && pass "17. the cron, run missing: exit 2, nothing run" || fail "17g. rc=$rc out=$out"
out="$(GROK_SYNC_CRON_DRY_RUN=1 gcronrun SPOOL_BOX_TAG=box-a 'SPOOL_LOGIN_PEERS=box-b=peer-b')"; rc=$?
[[ $rc == 0 && "$(cat "$GCLOG")" == "grok box-a box-b 1" ]] && pass "17. the cron, GROK_SYNC_CRON_DRY_RUN=1: the stub sees DRY_RUN=1" || fail "17h. rc=$rc calls=$(cat "$GCLOG")"
: > "$GCLOG"
out="$(env -u SPOOL_BOX_TAG -u SPOOL_LOGIN_PEERS SPOOL_BOX_ENV="$T/no-such-box.env" GROK_SYNC_ALLOW_WORKTREE=1 GROK_SYNC_RUN_CMD="$T/grok-sync-stub" bash "$GCRON" 2>&1)"; rc=$?
[[ $rc == 0 && -z "$out" && ! -s "$GCLOG" ]] && pass "17. the cron, box.env missing: nothing run, nothing logged" || fail "17i. rc=$rc out=$out"
: > "$GCLOG"
out="$(GROK_SYNC_TIMEOUT_CMD="$T/no-such-timeout" gcronrun SPOOL_BOX_TAG=box-a 'SPOOL_LOGIN_PEERS=box-b=peer-b')"; rc=$?
[[ $rc == 1 && ! -s "$GCLOG" ]] && pass "17. the cron, timeout command missing: exit 1, the stub is not run" || fail "17j. rc=$rc out=$out calls=$(cat "$GCLOG")"

chk c18_strip run && pass "18. claude main to a target that does not renew: no renewal token there, not FAILED, nothing put back, no second copy" || fail "18a. $(cat "$T/msg")"
chk c18_slot2 run && pass "18. claude slot 2 to such a target: no renewal token there" || fail "18b. $(cat "$T/msg")"
chk c18_keep run && pass "18. a target with no key or =1: the same bytes, both keys" || fail "18c. $(cat "$T/msg")"
chk c18_agy run && pass "18. agy to such a target: its files as they are" || fail "18d. $(cat "$T/msg")"
chk c18_fput run && pass "18. fput there: a cut login writes nothing, exit 1; a claude login under another name is stripped" || fail "18e. $(cat "$T/msg")"
chk c18_readonly run && pass "18. such a target here, a source that serves the read ops alone: stripped, not FAILED" || fail "18f. $(cat "$T/msg")"
chk c21_keep run && pass "21. the same login without its renewal token over one with it: kept on a box that renews (no key, =1), written with =0" || fail "21a. $(cat "$T/msg")"
chk c21_fput run && pass "21. fput: a failing jq writes nothing; a broken file or an earlier login is replaced" || fail "21b. $(cat "$T/msg")"
chk c18_wrong run && pass "18. the copy lands another login: FAILED, exit 1, the old login is back, no proof" || fail "18g. $(cat "$T/msg")"

chk c19_race run && pass "19. another sign-in between the read and a write: REFUSED, exit 2, the new login untouched" || fail "19a. $(cat "$T/msg")"
chk c19_proof run && pass "19. another sign-in during a proof that fails: it stays" || fail "19b. $(cat "$T/msg")"
chk c19_label run && pass "19. another label, or none, at the first read: REFUSED, exit 2, nothing written" || fail "19c. $(cat "$T/msg")"
chk c19_named run && pass "19. the named account: replaced though older, proven; a failed proof: put back" || fail "19d. $(cat "$T/msg")"
chk c19_form run && pass "19. CRED_REPLACE_ONLY of another form, without the go or for slot 2: FATAL, exit 1" || fail "19e. $(cat "$T/msg")"
chk c19_fault run && pass "19. each step of the copy and the put back fails once: the old login stays or is back, or the put back says FAILED" || fail "19f. $(cat "$T/msg")"
chk c20_bin run && pass "20. LOGIN_CLAUDE_BIN: that program alone proves, the failing claude of the PATH starts 0 times; no executable: FATAL" || fail "20. $(cat "$T/msg")"

chk c5_quiet "$ALL" && pass "5. every output: sha prefixes and labels only, no token, path or account id" || fail "5. $(cat "$T/msg")"
n="$(SNIPPET='declare -F | wc -l' in_orc)"
[[ "$n" -gt 100 && "$n" -le 1500 ]] && pass "21. a call's shell carries $n functions (at most 1500)" ||
  fail "21. a call's shell carries $n functions, at most 1500: every process it starts copies them (IN_ORC_RUN)"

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
C13A="$(broken swapall 's/-z "\${CS_REPLACE:-}"/-z "x"/')"
C13B="$(broken uuid 's/\[\[ -z "\$CS_REPLACE" || /[[ -n x || /')"
C13C="$(broken unlabelled 's/\[\[ "\$CS_DLAB" != none \]\] && swap=1/[[ -n "$CS_REPLACE" ]] \&\& swap=1/')"
rc14a() { IN_ORC_RUN="spl-agent-cred-sync spl-agent-login2-sync" runner "$C14A" "$@"; }
rc14b() { IN_ORC_RUN="spl-agent-cred-sync spl-agent-login2-sync" runner "$C14B" "$@"; }
rc14c() { IN_ORC_RUN="spl-agent-cred-sync spl-agent-login2-sync" runner "$C14C" "$@"; }
rc13a() { IN_ORC_RUN="spl-agent-cred-sync spl-agent-login2-sync" runner "$C13A" "$@"; }
rc13b() { IN_ORC_RUN="spl-agent-cred-sync spl-agent-login2-sync" runner "$C13B" "$@"; }
rc13c() { IN_ORC_RUN="spl-agent-cred-sync spl-agent-login2-sync" runner "$C13C" "$@"; }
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
c16_newer rc1 >/dev/null && fail "CONTROL 16a: the newer copy taken out, case 16a still passes" || pass "CONTROL 16a: the newer copy taken out, case 16a FAILS"
c16_older rc2 >/dev/null && fail "CONTROL 16b: newer-only taken out, case 16b still passes" || pass "CONTROL 16b: newer-only taken out, case 16b FAILS"
ALL=""; c1_newer rc5 >/dev/null
c5_quiet "$ALL" >/dev/null && fail "CONTROL 5: a file printed, case 5 still passes" || pass "CONTROL 5: a file printed, case 5 FAILS"

(( fails == 0 )) && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }

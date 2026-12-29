#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_auth_replica_github (SPL-9953) on a temp tree with INVENTED
# tokens, a stub GitHub (gh), a stub hub, two stub users (boxu, agentu; sudo and
# getent are stubs) and a stub placeholder map. No real token file is read.
#   1. a changed file on the source reaches both users of the source and of a
#      listed box: 600 in 700, other lines kept, the old file kept once
#   2. who: a trusted machine that is not listed, an empty list, no cnf, an
#      unmapped source = no hub call, nothing written; publish names the list only
#   3. a token GitHub refuses is not sent and not installed; GitHub unreachable
#      changes nothing; another account's token never replaces a file
#   4. an old token GitHub refuses: replaced for the recorded account only
#   5. a copy the source did not publish is refused; no tmpfs = refused; a
#      target never publishes; a dry run writes nothing; an unchanged token is
#      not sent again; a file changed after it was read is kept
#   6. the cron: the Claude part's exit is the script's, whatever this one does
#   7. no token in any output, argv, state file or left-over directory
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
export T IN_ORC_RUN=spl-auth-replica-github
OLD="ghp_inventedOLD$$aaaaaaaaaaaaaaaa"; NEW="ghp_inventedNEW$$bbbbbbbbbbbbbbbb"; ALIEN="ghp_inventedALIEN$$cccccccccccccc"
mkdir -p "$T/stub" "$T/spool"; : >"$T/spool/box.env"
printf 'boxes:\n  box-hidden-01: home-box\n' >"$T/overlay.yaml"
stub() { { echo '#!/usr/bin/env bash'; cat; } >"$T/stub/$1"; chmod +x "$T/stub/$1"; }
stub getent <<<'echo "$2:x:1:1::$T/$BOX/$2:/bin/bash"'
stub sudo <<<'echo "sudo $*" >>"$T/argv"; shift 3; [[ -z "${RACE:-}" || "$*" != *mktemp* ]] || echo "RACE=1" >>"$T/$BOX/boxu/.github/.csi/crs"; exec "$@"'
stub stat <<<'[[ "$1" == -f ]] && { echo "${FAKE_FS:-tmpfs}"; exit 0; }; exec /usr/bin/stat "$@"'
stub gh <<'S'
echo "gh $*" >>"$T/argv"; [[ -z "${GH_DOWN:-}" ]] || exit 1
id="$(sed -n "s/^$GH_TOKEN //p" "$T/accepted")"
[[ -n "$id" ]] || { printf 'HTTP/2.0 401 Unauthorized\r\nX: y\r\n\r\n{"message":"Bad credentials"}'; exit 1; }
printf 'HTTP/2.0 200 OK\r\nX: y\r\n\r\n{"id":%s}' "$id"
S
stub hub <<'S'
echo "hub $*" >>"$T/argv"; echo "$2" >>"$T/hub.log"; op="$2"; while (($#)); do case "$1" in --dir) d="$2" ;; --boxes) b="$2" ;; esac; shift; done
case "$op" in
  recipients) jq -nc --arg by "$(cat "$T/by" 2>/dev/null)" --argjson s "$([[ -e "$T/by" ]] && echo '["age1far"]' || echo null)" \
    '{recipients:[{box:"far",recipient:"age1far"},{box:"member",recipient:"age1member"}],sealed_to:$s,published_by:$by}' ;;
  publish) echo "$b" >"$T/boxes"; cp "$d/token" "$T/blob"; echo home-box >"$T/by"; echo '{"state":"published","sealed_to":["far"]}' ;;
  fetch) cp "$T/blob" "$d/token"; echo '{"kind":"github"}' ;;
esac
S
cnf() { jq -nc --arg s "$1" --argjson b "$2" '{env:{box:{auth_replicator:{trust:{source:"box-hidden-01",replicas:["far","member"]},github_token:{source:$s,boxes:$b}}}}}' >"$T/cnf.json"; }
crs() { echo "$T/$1/$2/.github/.csi/crs"; }
tok() { sed -n 's/^export ALL_CSI_GITHUB_TOKEN=//p' "$(crs "$1" "$2")" 2>/dev/null; }
put() { local f; f="$(crs "$1" "$2")"; mkdir -p "${f%/*}"; printf '# mine\nexport ALL_CSI_GITHUB_TOKEN=%s\nGITHUB_TOKEN=%s\nOTHER=1\n' "$3" "$3" >"$f"; }
reset() { rm -rf "$T"/{home-box,far,member,st-*,shm,blob,by,boxes,hub.log}; mkdir -p "$T/shm"; cnf box-hidden-01 '["far"]'
  printf '%s 7\n%s 7\n%s 8\n' "$OLD" "$NEW" "$ALIEN" >"$T/accepted"; local b u; for b in home-box far member; do for u in boxu agentu; do put $b $u "$OLD"; done; done; }
# on <box> [VAR=value]...: one run on that box; its output is in $o, its exit in $rc
on() { local b="$1"; shift
  o="$(SNIPPET=do_spl_auth_replica_github in_orc BOX="$b" SPOOL_DESK_BOX="$b" SPOOL_BOX_TAG="$b" SPOOL_BOX_USER=boxu SPOOL_AGENT_USER=agentu SPOOL_ROOT="$T/spool" \
    SPOOL_BOX_ENV="$T/spool/box.env" SPL_BOX_CNF_JSON="$T/cnf.json" SPL_PRIVATE_CNF="$T/overlay.yaml" AUTH_REPLICA_HUB_CMD="$T/stub/hub" \
    AUTH_REPLICA_STATE_DIR="$T/st-$b" AUTH_REPLICA_TMP="$T/shm" AUTH_REPLICA_FORCE=1 DRY_RUN=0 "$@" 2>&1)"; rc=$?; printf '%s\n' "$o" >>"$T/all"; }
ok() { local n="$1"; shift; if "$@"; then pass "$n"; else fail "$n (rc $rc): $o"; fi; }
both() { [[ "$(tok "$1" boxu)" == "$2" && "$(tok "$1" agentu)" == "$2" ]]; }

one() { [[ $rc == 0 ]] && both far "$NEW" && [[ "$(tok home-box agentu)" == "$NEW" && "$(stat -c %a "$(crs far boxu)" "$(dirname "$(crs far boxu)")" | xargs)" == "600 700" \
  && "$(cat "$(crs far boxu)")" == "$(printf '# mine\nexport ALL_CSI_GITHUB_TOKEN=%s\nGITHUB_TOKEN=%s\nOTHER=1' "$NEW" "$NEW")" \
  && "$(cat "$(crs far boxu).replaced")" == *"$OLD"* && "$(cat "$T/boxes")" == far ]]; }
reset; put home-box boxu "$NEW"; on home-box; on far; ok "1 a changed file reaches both users of both machines" one
: >"$T/hub.log"; on home-box; ok "5 an unchanged token is not sent again" [ "$(cat "$T/hub.log")" = recipients ]
rm "$(crs far agentu)"; on far; ok "1 a user with no file gets one" grep -qx "ALL_CSI_GITHUB_TOKEN=$NEW" "$(crs far agentu)"

nobody() { [[ $rc == 0 && ! -s "$T/hub.log" ]] && both "$1" "$OLD"; }
reset; echo "$NEW" >"$T/blob"; echo home-box >"$T/by"; on member; ok "2 a trusted machine that is not listed gets nothing" nobody member
cnf box-hidden-01 '[]'; on far; ok "2 an empty list = nobody" nobody far
cnf box-hidden-99 '["far"]'; on far; ok "2 an unmapped source = nobody" nobody far
on far SPL_BOX_CNF_JSON="$T/none.json"; ok "2 no readable cnf = nobody" nobody far
put home-box boxu "$NEW"; cnf box-hidden-01 '[]'; on home-box; ok "2 the source with an empty list sends nothing" [ ! -s "$T/hub.log" ]

kept() { both far "$OLD" && [[ ! -e "$(crs far boxu).replaced" ]]; }
reset; put home-box boxu ghp_inventedDEADdddddddddddddddd; on home-box; ok "3 a refused token is not sent" [ ! -s "$T/hub.log" -a "$(tok home-box agentu)" = "$OLD" ]
echo ghp_inventedDEADdddddddddddddddd >"$T/blob"; echo home-box >"$T/by"; on far; ok "3 a refused token is not installed" kept
echo "$NEW" >"$T/blob"; on far GH_DOWN=1; ok "3 GitHub unreachable changes nothing" kept
echo "$ALIEN" >"$T/blob"; on far; ok "3 a token of another account replaces nothing" kept
reset; put home-box boxu "$NEW"; on home-box GH_DOWN=1; ok "3 GitHub unreachable: the source sends nothing" [ ! -s "$T/hub.log" ]

reset; echo "$NEW" >"$T/blob"; echo home-box >"$T/by"; sed -i "/^$OLD /d" "$T/accepted"
on far; ok "4 a refused old token with no recorded account stays" kept
mkdir -p "$T/st-far"; echo 8 | tee "$T/st-far/github.account.boxu" >"$T/st-far/github.account.agentu"; on far; ok "4 and stays when the record is of another account" kept
echo 7 | tee "$T/st-far/github.account.boxu" >"$T/st-far/github.account.agentu"; on far; ok "4 and is replaced for the recorded account" both far "$NEW"

reset; echo "$NEW" >"$T/blob"; echo member >"$T/by"; on far; ok "5 a copy another machine published is refused" kept
echo home-box >"$T/by"; on far FAKE_FS=ext2/ext3; ok "5 no tmpfs = nothing fetched" kept
on far DRY_RUN=1; ok "5 a dry run writes nothing" kept
on far RACE=1; ok "5 a file changed after it was read is kept" [ "$(tok far boxu)" = "$OLD" ]
ok "5 a target never publishes" [ -z "$(grep publish "$T/hub.log")" ]

mkdir -p "$T/orc/src/bash/scripts"; cp "$PROJ_ROOT/src/bash/scripts/auth-replicator-cron.sh" "$T/orc/src/bash/scripts/"
printf '#!/usr/bin/env bash\necho "$2" >>"$T/ran"\n[[ "$2" == *github ]] && { echo "auth-replica-github: x %s"; exit 1; }\necho "auth-replicator: y"; exit "$CRC"\n' "$NEW" >"$T/orc/run"; chmod +x "$T/orc/run"
for c in 0 2; do o="$(AUTH_REPLICA_ALLOW_WORKTREE=1 CRC=$c bash "$T/orc/src/bash/scripts/auth-replicator-cron.sh" 2>&1)"; rc=$?; printf '%s\n' "$o" >>"$T/all"
  ok "6 cron: the Claude part ends $c, this one fails: exit $c" [ "$rc $(xargs <"$T/ran")" = "$c do_spl_auth_replicator do_spl_auth_replica_github" ]; rm "$T/ran"; done
ok "7 no token in an output, an argv or a state file" [ -z "$(grep -rlE 'ghp_invented' "$T/all" "$T/argv" "$T"/st-*)" ]
ok "7 no directory left behind" [ -z "$(ls -A "$T/shm")" ]
echo "=== spl-auth-replica-github: $fails failure(s) ==="
((fails == 0))

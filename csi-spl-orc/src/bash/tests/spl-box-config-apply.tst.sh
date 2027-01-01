#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_box_config_apply (SPL-9201, spec 058 section 11.6): one file
# per box, <overlay>/boxes/<box>/spool.env, writes its box.env and cron rows.
# A synthetic overlay, box.env and crontab file; nothing reads this machine's.
#   1. dry run: the differences and the cron plan of the NEW roles, nothing
#      written; the box dir found by its tag, not by its name
#   2. DRY_RUN=0: the keys written, a key the file does not hold kept and
#      named, a backup, the box's cron rows installed; a second run is a no-op
#   3. check: green after 2; red on a changed key, an extra key, a missing row
#   4. a new box with no box.env: SPL_BOX_OVERLAY_BOX names its dir
#   5. refusals, nothing written: no overlay, no such box, two dirs with its
#      tag, and each schema fault (unknown key, bad value, twice, missing), the
#      value never printed
#   6. check-all: every box's file, a dir without one, one tag twice
#   7. the schema has every key box-config.sh knows and the readers of box.env
#      (spl_box_key, spl_file_stream_boxenv) name
#   8. a key whose value holds a space (FILE_STREAMS_HUBS): written, read back
#      whole by its own reader, check green; without it in the file: EXTRA; a TAB
#      in place of the space: refused
#   9. a `hand` key (SPOOL_BOX_GATE_SLOTS): in box.env check is green and names it
#      without its value, an apply leaves it as it is, a box file with it is
#      refused; an unknown key next to it is still EXTRA, FAIL. The search for a
#      printed value skips the temp folder's name and still catches the value
#  10. the keys of the directive and box-os features: good values taken, bad ones
#      refused, the value never printed
#  11. the three keys of the hub units (SPL-10354), among them a list with spaces:
#      written by apply without quotes, then do_box_os_apply (csi-spl-iac) renders
#      the same list into the unit, as one quoted assignment
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
unset BOX_CRONS_ROLES BOX_CRONS_SKIP SPL_BOX_OVERLAY SPL_BOX_OVERLAY_BOX SPOOL_BOX_TAG SPOOL_DESK_BOX SPOOL_AGENT_USER SPOOL_DESK_USER
O="$T/ov"; BE="$T/box.env"; CT="$T/crontab"; me="$(id -un)"
must() { printf 'SPOOL_BOX_TAG=%s\nSPOOL_DESK_BOX=%s\nSPOOL_AGENT_USER=%s\nSPOOL_FLEET_ENV=prd\nSPOOL_FLEET_TENANT=t9\n' "$1" "$1" "$me"; }
printf '#!/bin/sh\nif [ "$1" = -l ]; then cat "%s"; else cat "$1" >"%s"; fi\n' "$CT" "$CT" >"$T/ct"; chmod +x "$T/ct"
printf 'plain | 1 * * * * | src/bash/scripts/uplink-probe-cron.sh | plain/cron.log | | |\nfar | 2 * * * * | src/bash/scripts/uplink-probe-cron.sh | far/cron.log | | | tunnel\n' >"$T/man"
echo '{"env":{"box":{}}}' >"$T/cnf.json"
act() { # [env...]
  SNIPPET=do_spl_box_config_apply in_orc SPL_BOX_OVERLAY="$O" SPOOL_BOX_ENV="$BE" SPL_BOX_CNF_JSON="$T/cnf.json" \
    BOX_CRONS_MANIFEST="$T/man" BOX_CRONS_CRONTAB="$T/ct" BOX_CRONS_DESK_USER="$me" BOX_CRONS_STATE_DIR="$T/state" BOX_CRONS_ALLOW_WORKTREE=1 "$@" 2>&1
}
fresh() {
  rm -rf "$O" "$T"/box.env*; mkdir -p "$O/boxes/first" "$O/boxes/second"; : >"$CT"
  { echo '# first box'; must box-a; echo BOX_CRONS_ROLES=tunnel; } >"$O/boxes/first/spool.env"; must box-b >"$O/boxes/second/spool.env"
  { echo '# local'; must box-a | sed 's/=t9/=t1/'; echo EXTRA_KEY=x; } >"$BE"
}

# shows <regex>: $out holds it outside the name of $T. mktemp picks that name at
# random, so it can hold any short value ("73") that the action never printed.
shows() { grep -qE -- "$1" <<<"${out//"$T"/<T>}"; }

fresh; cp "$BE" "$T/orig"
out="$(act)"; rc=$?
[[ $rc -eq 0 ]] && grep -q "DIFF SPOOL_FLEET_TENANT: box.env 't1', the file 't9'" <<<"$out" && grep -q "EXTRA EXTRA_KEY" <<<"$out" \
  && grep -q '^  +.*box-cron:far$' <<<"$out" && cmp -s "$BE" "$T/orig" && [[ ! -s "$CT" ]] \
  && pass "1. dry run: the differences and the new role's row planned, nothing written" || fail "1. dry (rc $rc: $out)"

out="$(act DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 ]] && grep -qx SPOOL_FLEET_TENANT=t9 "$BE" && grep -qx BOX_CRONS_ROLES=tunnel "$BE" && grep -qx EXTRA_KEY=x "$BE" && grep -qx '# local' "$BE" \
  && [[ "$(grep -c 'box-cron:' "$CT")" == 2 && "$(ls "$T"/box.env.bak-* | wc -l)" == 1 ]] \
  && pass "2. DRY_RUN=0: the keys and both cron rows written, the extra key kept, a backup" || fail "2. write (rc $rc: $out | $(cat "$BE" "$CT"))"
cp "$BE" "$T/be2"; cp "$CT" "$T/ct2"; out="$(act DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 ]] && cmp -s "$BE" "$T/be2" && cmp -s "$CT" "$T/ct2" && [[ "$(ls "$T"/box.env.bak-* | wc -l)" == 1 ]] \
  && pass "2. a second run changes nothing" || fail "2. again (rc $rc: $out)"

sed -i '/EXTRA_KEY/d' "$BE"; out="$(act BOX_CONFIG_CMD=check)"; rc=$?
[[ $rc -eq 0 ]] && grep -q 'OK this box is as' <<<"$out" && pass "3. check: green when box.env and crontab match the file" || fail "3. green (rc $rc: $out)"
echo HAND=1 >>"$BE"; out="$(act BOX_CONFIG_CMD=check)"; rc=$?
[[ $rc -eq 1 ]] && grep -q 'EXTRA HAND' <<<"$out" && pass "3. a hand-set key: FAIL" || fail "3. extra (rc $rc: $out)"
sed -i '/HAND/d; s/=tunnel/=home/' "$BE"; out="$(act BOX_CONFIG_CMD=check)"; rc=$?
[[ $rc -eq 1 ]] && grep -q "DIFF BOX_CRONS_ROLES: box.env 'home', the file 'tunnel'" <<<"$out" && pass "3. a changed key: FAIL" || fail "3. diff (rc $rc: $out)"
cp "$T/be2" "$BE"; sed -i '/EXTRA_KEY/d' "$BE"; sed -i '/box-cron:far/d' "$CT"; out="$(act BOX_CONFIG_CMD=check)"; rc=$?
[[ $rc -eq 1 ]] && grep -qx 'MISSING box-cron:far' <<<"$out" && pass "3. a cron row its role needs is gone: FAIL" || fail "3. row (rc $rc: $out)"

fresh; rm "$BE"
out="$(act DRY_RUN=0)"; rc=$?
[[ $rc -eq 2 && ! -e "$BE" ]] && grep -q 'has no SPOOL_BOX_TAG yet' <<<"$out" && pass "4. a new box, no dir named: refused" || fail "4. new (rc $rc: $out)"
out="$(act DRY_RUN=0 SPL_BOX_OVERLAY_BOX=second)"; rc=$?
[[ $rc -eq 0 ]] && grep -qx SPOOL_BOX_TAG=box-b "$BE" && pass "4. SPL_BOX_OVERLAY_BOX names it: box.env made" || fail "4. named (rc $rc: $out)"

no() { # <label> <grep> [env...]
  local l="$1" g="$2"; shift 2; cp "$BE" "$T/orig"; out="$(act DRY_RUN=0 "$@")"; rc=$?
  [[ $rc -eq 2 && ! -s "$CT" ]] && grep -q -- "$g" <<<"$out" && cmp -s "$BE" "$T/orig" && ! shows s3cret && pass "5. $l: refused" || fail "5. $l (rc $rc: $out)"
}
F="$O/boxes/first/spool.env"
fresh; no "no overlay" 'SPL_BOX_OVERLAY must name' SPL_BOX_OVERLAY=
no "a relative overlay" 'SPL_BOX_OVERLAY must name' SPL_BOX_OVERLAY=ov
no "a dir that is not there" 'found 1' SPL_BOX_OVERLAY_BOX=third
cp "$F" "$O/boxes/second/spool.env"; no "two dirs with this tag" 'found 2'
fresh; rm "$F"; no "no file with this tag" 'found 0'
fresh; echo HUB_TOKEN=s3cret >>"$F"; no "a key the schema does not have" "not a key of the schema: 'HUB_TOKEN'"
fresh; echo SPOOL_LOGIN_RENEW=s3cret >>"$F"; no "a value of the wrong shape" 'value of SPOOL_LOGIN_RENEW does not match'
fresh; echo SPOOL_FLEET_ENV=dev >>"$F"; no "a key twice" 'SPOOL_FLEET_ENV is there twice'
fresh; sed -i '/AGENT_USER/d' "$F"; no "a key that must be there is missing" 'SPOOL_AGENT_USER is missing'
fresh; echo 'just words' >>"$F"; no "a line that is no KEY=VALUE" 'not a key of the schema'

fresh; out="$(act BOX_CONFIG_CMD=check-all)"; rc=$?
[[ $rc -eq 0 ]] && grep -q 'OK 2 box file(s)' <<<"$out" && pass "6. check-all: green" || fail "6. green (rc $rc: $out)"
mkdir "$O/boxes/third"; out="$(act BOX_CONFIG_CMD=check-all)"; rc=$?
[[ $rc -eq 1 ]] && grep -q 'boxes/third: no spool.env' <<<"$out" && pass "6. a box dir with no file: FAIL" || fail "6. none (rc $rc: $out)"
must box-a >"$O/boxes/third/spool.env"; out="$(act BOX_CONFIG_CMD=check-all)"; rc=$?
[[ $rc -eq 1 ]] && grep -q 'the tag of .*first again' <<<"$out" && pass "6. one tag in two files: FAIL" || fail "6. twice (rc $rc: $out)"

SC="$PROJ_ROOT/cnf/box-config/box-config.schema"; miss=""
for k in $(sed -n 's/^SPOOL_BOX_ENV_KEYS="\(.*\)"$/\1/p' "$PROJ_ROOT/src/bash/features/spawn-agents/lib/spool-env.inc.sh") \
  $(grep -rhoE '(spl_box_key|spl_file_stream_boxenv) [A-Z][A-Z0-9_]+' "$PROJ_ROOT/src/bash/run" "$PROJ_ROOT/lib" | awk '{ print $2 }' | sort -u); do
  grep -qE "^$k +(must|may|hand) +[^ ]+ +[^ ]" "$SC" || miss+=" $k"
done
[[ -z "$miss" ]] && pass "7. the schema has every box.env key the code names" || fail "7. not in the schema:$miss"
out="$(grep -vE '^(#|$)' "$SC" | grep -vE '^[A-Z][A-Z0-9_]* +(must|may|hand) ')"
[[ -z "$out" ]] && pass "7. every row's second word is must, may or hand" || fail "7. rows: $out"

fresh; sed -i '/EXTRA_KEY/d' "$BE"; echo 'FILE_STREAMS_HUBS=dev prd' >>"$F"; out="$(act DRY_RUN=0)"; rc=$?
got="$(SNIPPET='source "$PROJ_PATH/src/bash/run/spl-file-stream-follow.func.sh"; spl_file_stream_boxenv FILE_STREAMS_HUBS' in_orc SPOOL_BOX_ENV="$BE" 2>&1)"
[[ $rc -eq 0 && "$got" == 'dev prd' ]] && pass "8. a value with a space: written, its reader reads both words" || fail "8. write (rc $rc: '$got' $out)"
out="$(act BOX_CONFIG_CMD=check)"; rc=$?
[[ $rc -eq 0 ]] && pass "8. check: green with it in both" || fail "8. green (rc $rc: $out)"
sed -i '/FILE_STREAMS_HUBS/d' "$F"; out="$(act BOX_CONFIG_CMD=check)"; rc=$?
[[ $rc -eq 1 ]] && grep -q 'EXTRA FILE_STREAMS_HUBS' <<<"$out" && pass "8. only in box.env: EXTRA, FAIL" || fail "8. extra (rc $rc: $out)"
for v in dev prd 'prd dev'; do
  fresh; echo "FILE_STREAMS_HUBS=$v" >>"$F"; out="$(act BOX_CONFIG_CMD=check-all)"; rc=$?
  [[ $rc -eq 0 ]] && pass "8. '$v': taken" || fail "8. '$v' (rc $rc: $out)"
done
for v in '' ' dev' 'dev ' 'dev  prd' 'dev dev' 'dev,prd' 'dev s3cret' devprd '"dev prd"'; do
  fresh; echo "FILE_STREAMS_HUBS=$v" >>"$F"; no "FILE_STREAMS_HUBS '$v'" 'value of FILE_STREAMS_HUBS does not match'
done
fresh; echo 'FILE_STREAMS_FOLDERS=/var/log $HOME/app/log' >>"$F"; out="$(act BOX_CONFIG_CMD=check-all)"; rc=$?
[[ $rc -eq 0 ]] && pass "8. FILE_STREAMS_FOLDERS, two folders: taken" || fail "8. folders (rc $rc: $out)"
for v in 's3cret' '/var/log s3cret' '/var/log ' '/var/log,/srv' '/var/*'; do
  fresh; echo "FILE_STREAMS_FOLDERS=$v" >>"$F"; no "FILE_STREAMS_FOLDERS '$v'" 'value of FILE_STREAMS_FOLDERS does not match'
done
# The folders' reader splits on a plain space only: a TAB would lose both folders.
for kv in $'FILE_STREAMS_HUBS=dev\tprd' $'FILE_STREAMS_FOLDERS=/var/log\t/srv/s3cret'; do
  k="${kv%%=*}"; v="${kv#*=}"; fresh; echo "$kv" >>"$F"; out="$(act BOX_CONFIG_CMD=check-all)"; rc=$?
  [[ $rc -eq 1 ]] && grep -q "the value of $k does not match" <<<"$out" && ! shows "$v|s3cret" \
    && pass "8. $k, a TAB between two values: check-all refuses it, value not printed" || fail "8. $k TAB (rc $rc: $out)"
done

fresh; sed -i '/EXTRA_KEY/d' "$BE"; echo SPOOL_BOX_GATE_SLOTS=73 >>"$BE"; cp "$BE" "$T/orig"; out="$(act)"; rc=$?
[[ $rc -eq 0 ]] && grep -qx 'box-config: HAND SPOOL_BOX_GATE_SLOTS' <<<"$out" && cmp -s "$BE" "$T/orig" \
  && pass "9. dry run: the hand key named, nothing written" || fail "9. dry (rc $rc: $out)"
out="$(act DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 ]] && grep -qx SPOOL_FLEET_TENANT=t9 "$BE" && [[ "$(grep SPOOL_BOX_GATE_SLOTS "$BE")" == SPOOL_BOX_GATE_SLOTS=73 ]] \
  && pass "9. apply: the file's keys written, the hand key as it was" || fail "9. apply (rc $rc: $out | $(cat "$BE"))"
out="$(act BOX_CONFIG_CMD=check)"; rc=$?
[[ $rc -eq 0 ]] && grep -qx 'box-config: HAND SPOOL_BOX_GATE_SLOTS' <<<"$out" && ! shows 'EXTRA|73' \
  && pass "9. check: green, the hand key named without its value" || fail "9. check (rc $rc: $out)"
echo SPOOL_BOX_GATE_SLOTS_X=1 >>"$BE"; out="$(act BOX_CONFIG_CMD=check)"; rc=$?
[[ $rc -eq 1 ]] && grep -q 'EXTRA SPOOL_BOX_GATE_SLOTS_X is' <<<"$out" && ! grep -q 'EXTRA SPOOL_BOX_GATE_SLOTS is' <<<"$out" \
  && pass "9. an unknown key next to it: still EXTRA, FAIL" || fail "9. unknown (rc $rc: $out)"
fresh; echo SPOOL_BOX_GATE_SLOTS=73 >>"$F"; no "a hand key (9)" 'SPOOL_BOX_GATE_SLOTS is set by hand on the box'
shows 73 && fail "9. the refusal prints the value: $out" || pass "9. the refusal does not print the value"
out="box-config: OK this box is as $T/tmp.8gS8aj073K/box.env says"
T="$T/tmp.8gS8aj073K" shows 73 && fail "9. 73 in the temp folder's name counts as printed" || pass "9. 73 in the temp folder's name is not a printed value"
for v in 73 SPOOL_BOX_GATE_SLOTS=73 "box-config: HAND SPOOL_BOX_GATE_SLOTS is 73 in $T/tmp.8gS8aj073K/box.env"; do
  out="$v"; T="$T/tmp.8gS8aj073K" shows 73 && pass "9. a printed value is caught: '${v/"$T"/<T>}'" || fail "9. a printed value is missed: '$v'"
done

f40="$(printf 'A1%.0s' {1..20})"; f64="$(printf 'B2%.0s' {1..32})"
# One box dir per value and one check-all: a start of the action per value is slow.
rows() { # <prefix>, the KEY|value rows on stdin
  local i=0 k v; rm -rf "$O"; mkdir -p "$O/boxes"; KS=(); VS=()
  while IFS='|' read -r k v; do
    KS+=("$k"); VS+=("$v"); mkdir "$O/boxes/$1$i"; { must "$1$i"; echo "$k=$v"; } >"$O/boxes/$1$i/spool.env"; i=$((i + 1))
  done
  out="$(act BOX_CONFIG_CMD=check-all)"; rc=$?
}
rows good <<K
DIRECTIVE_FPR|$f40
DIRECTIVE_FPR|$f64
DIRECTIVE_FPR|$f40,$f64
DIRECTIVE_FPR|$f40 $f40
DIRECTIVE_LEDGER|/srv/hub/directives/used-nonces
DIRECTIVE_SESSION_STATE|/srv/lib/directive-session.state
BOX_OS_DESK_USER|desk_user-1
BOX_OS_DESK_HOME|/srv/home/desk_user-1
BOX_OS_BOX_USER|boxuser
BOX_OS_AGENT_USER|agent-usr
BOX_OS_HUB_TENANT|own-ws1
BOX_OS_HUB_SKIP|none
BOX_OS_HUB_SKIP|ws-a
BOX_OS_HUB_SKIP|ws-a ws-b 3c
BOX_OS_REPO_DIR|/srv/acme/the.repo-1
K
[[ $rc -eq 0 ]] && grep -qx "box-config: OK ${#KS[@]} box file(s)" <<<"$out" && pass "10. ${#KS[@]} good values of the 10 keys: taken" || fail "10. good (rc $rc: $out)"
sp=" "; rows bad <<K
DIRECTIVE_FPR|
DIRECTIVE_FPR|s3cret
DIRECTIVE_FPR|${f40:2}
DIRECTIVE_FPR|${f40}A
DIRECTIVE_FPR|${f40,,}
DIRECTIVE_FPR|0x$f40
DIRECTIVE_FPR|$f40,
DIRECTIVE_FPR|$f40, $f40
DIRECTIVE_FPR|"$f40"
DIRECTIVE_LEDGER|s3cret/used-nonces
DIRECTIVE_LEDGER|/srv/s3cret nonces
DIRECTIVE_SESSION_STATE|s3cret.state
DIRECTIVE_SESSION_STATE|/srv/\$(s3cret)
BOX_OS_DESK_USER|1s3cret
BOX_OS_DESK_USER|s3cret user
BOX_OS_DESK_HOME|~/s3cret
BOX_OS_DESK_HOME|
BOX_OS_BOX_USER|S3cret,s3cret
BOX_OS_AGENT_USER|s3cret:root
BOX_OS_HUB_TENANT|
BOX_OS_HUB_TENANT|s3cret ws
BOX_OS_HUB_TENANT|../s3cret
BOX_OS_HUB_SKIP|
BOX_OS_HUB_SKIP|"ws-a s3cret"
BOX_OS_HUB_SKIP|ws-a,s3cret
BOX_OS_HUB_SKIP|ws-a  s3cret
BOX_OS_HUB_SKIP|ws-a s3cret${sp}
BOX_OS_HUB_SKIP|ws-a	s3cret
BOX_OS_HUB_SKIP|S3cret s3cret
BOX_OS_REPO_DIR|s3cret/repo
BOX_OS_REPO_DIR|/srv/s3cret repo
K
[[ $rc -eq 1 ]] && grep -qx "box-config: FAIL ${#KS[@]} box file(s) read" <<<"$out" && ! shows 's3cret|A1A1|a1a1' \
  && pass "10. check-all FAILs on the bad values and prints none" || fail "10. bad (rc $rc: $out)"
for i in "${!KS[@]}"; do
  grep -qE "/bad$i/+spool.env: the value of ${KS[$i]} does not match" <<<"$out" \
    && pass "10. ${KS[$i]} '${VS[$i]}': refused" || fail "10. ${KS[$i]} '${VS[$i]}' taken: $(grep "/bad$i/" <<<"$out")"
done

fresh; printf 'BOX_OS_HUB_TENANT=own-ws1\nBOX_OS_HUB_SKIP=ws-a ws-b 3c\nBOX_OS_REPO_DIR=/srv/repo-1\nBOX_OS_BOX_USER=boxuser\nBOX_OS_AGENT_USER=agent-usr\n' >>"$F"
out="$(act DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 ]] && grep -qx 'BOX_OS_HUB_SKIP=ws-a ws-b 3c' "$BE" && pass "11. apply writes the list without quotes" || fail "11. write (rc $rc: $out)"
out="$(unset "${!BOX_OS_@}"; export PROJ_PATH="$APP_ROOT/csi-spl-iac" SPOOL_BOX_ENV="$BE" BOX_CLASS=pc BOX_OS_ROOT="$T/os" BOX_OS_FILES=hub-ws.service DRY_RUN=0
  source "$PROJ_PATH/src/bash/run/box-os-apply.func.sh" && do_box_os_apply 2>&1)"; rc=$?
U="$T/os/etc/systemd/system/spool-ws-hubs.service"
[[ $rc -eq 0 ]] && grep -qx 'Environment="WS_HUBS_SKIP=ws-a ws-b 3c"' "$U" && grep -q '^Environment=SPOOL_NOTIFY_CMD=/srv/repo-1/' "$U" \
  && pass "11. do_box_os_apply reads the same list back into the unit, one assignment" || fail "11. unit (rc $rc: $out)"
(( fails == 0 )) && { echo "ALL PASS"; exit 0; }
echo "$fails FAILED"; exit 1

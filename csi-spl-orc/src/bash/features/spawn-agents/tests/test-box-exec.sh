#!/usr/bin/env bash
# SPL-7994: one box runs an allow-listed ./run action on another through the
# spool (scripts/box-exec.sh).
#
# Two spool roots stand for the receiver (A, box home, which polls and runs)
# and the sender (B, box sat). The hub leg is SPOOL_FLEET_RELAY_CMD: a fake hub
# that writes the message into the OTHER root with from "<ID>@<sender box>".
# The checkout is a fake one whose csi-spl-orc/run records its action and env.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
t_spool_bin || { nok "cannot build spool"; t_done; exit 1; }
BX="$T_SCRIPTS/box-exec.sh"
A="$T_TMP/machine-a" B="$T_TMP/machine-b" CO="$T_TMP/checkout"
for id in c-001 c-002 c-005; do mkdir -p "$A/$id/inbox" "$B/$id/inbox"; done
mkdir -p "$A/dispatch" "$B/dispatch" "$CO/csi-spl-orc"
printf 'SPOOL_DESK_BOX=home\n' >"$A/box.env"
printf 'SPOOL_DESK_BOX=sat\n' >"$B/box.env"
printf 'LEASE_ORCH=c-001\n' | tee "$A/dispatch/lease.conf" >"$B/dispatch/lease.conf"
printf 'c-001@sat 1790995313\n' | tee "$A/dispatch/lease.orch" >"$B/dispatch/lease.orch"

cat >"$T_TMP/fake-hub" <<EOF
#!/usr/bin/env bash
from="" to="" kind="" body="" task="" tobox=""
while [ "\$#" -gt 0 ]; do
  case "\$1" in
    --from) from="\$2" ;; --to) to="\$2" ;; --kind) kind="\$2" ;;
    --body) body="\$2" ;; --task) task="\$2" ;; --to-box) tobox="\$2" ;;
  esac
  shift 2
done
case "\$tobox" in home) root="$A" ;; sat) root="$B" ;; *) echo "cannot resolve to_box" >&2; exit 3 ;; esac
# a task that is no uuid is hashed to one, as spool-fleet-relay.sh does
[ -z "\$task" ] || [[ "\$task" =~ ^[0-9a-f]{8}-([0-9a-f]{4}-){3}[0-9a-f]{12}\$ ]] ||
  task="\$(python3 -c 'import sys, uuid; print(uuid.uuid5(uuid.NAMESPACE_URL, "spool-task:" + sys.argv[1]))' "\$task")"
id="\$(python3 -c 'import uuid; print(uuid.uuid4())')"
jq -n --arg m "\$id" --arg t "\${task:-\$id}" --arg f "\$from@\$FAKE_FROM_BOX" --arg to "\$to" \
  --arg k "\$kind" --arg b "\$body" '{v:1, msg_id:\$m, task_id:\$t, ts:"x", from:\$f, to:\$to, kind:\$k, body:\$b, files:[]}' \
  >"\$root/\$to/inbox/\$id.json"
echo '{"delivery":"sent","msg_id":"m","task_id":"t","ts":"x"}'
EOF
cat >"$CO/csi-spl-orc/run" <<EOF
#!/usr/bin/env bash
printf '%s|%s|TAG=%s|NOTE=%s|pwd=%s\n' "\$1" "\$2" "\${TAG-unset}" "\${NOTE_X-unset}" "\$PWD" >>"$T_TMP/run.calls"
printf 'DRY_RUN=%s\n' "\${DRY_RUN-unset}" >>"$T_TMP/run.dry"
echo "hello from \$2"
echo "to stderr" >&2
[ "\${TAG-}" != fail ] || exit 7
[ "\${TAG-}" != big ] || head -c 40000 /dev/zero | tr '\0' x
exit 0
EOF
chmod +x "$T_TMP/fake-hub" "$CO/csi-spl-orc/run"
cat >"$T_TMP/allow.yaml" <<'EOF'
env:
  box:
    exec_allow:
      say-hello:
        module: orc
        action: do_say_hello
        timeout: 30
        args:
          TAG: '[a-z0-9]{1,16}'
      broken-row:
        module: orc
        action: 'rm -rf /'
EOF
on() {  # ROOT BOX CMD...
  local root="$1" box="$2"; shift 2
  env SPOOL_ROOT="$root" FAKE_FROM_BOX="$box" SPOOL_FLEET_RELAY_CMD="$T_TMP/fake-hub" \
    BOX_EXEC_CHECKOUT="$CO" BOX_EXEC_ALLOW_CNF="$T_TMP/allow.yaml" BOX_EXEC_POLL=1 "$@"
}
serve_a() { on "$A" home bash "$BX" --serve 2>>"$T_TMP/serve.err"; }
calls() { [ -f "$T_TMP/run.calls" ] && wc -l <"$T_TMP/run.calls" || echo 0; }
# A request from B in the background; A's receiver ticks until it is answered.
req_b() {  # OUT_FILE ARGS...
  local out="$1" _; shift
  ( on "$B" sat bash "$BX" --box home --wait 60 "$@" >"$out" 2>"$out.err"; echo $? >"$out.rc" ) &
  for _ in $(seq 1 60); do serve_a; [ -f "$out.rc" ] && break; sleep 1; done
  wait
}

# ---- 1. the orch holder runs an allow-listed action ------------------------------
req_b "$T_TMP/r1" say-hello TAG=abc
eq "1. the holder's request: exit 0" 0 "$(cat "$T_TMP/r1.rc")"
eq "1. the action ran once" 1 "$(calls)"
eq "1. ... as ./run -a <action> in the module, with only the allowed arg" "-a|do_say_hello|TAG=abc|NOTE=unset|pwd=$CO/csi-spl-orc" "$(cat "$T_TMP/run.calls")"
has "1. stdout carries the output tail" "hello from do_say_hello" "$(cat "$T_TMP/r1")"
has "1. ... stderr too, in the same stream" "to stderr" "$(cat "$T_TMP/r1")"
has "1. stderr names the exit and the full output file" "home exit 0 in" "$(cat "$T_TMP/r1.err")"
f="$(ls "$A"/box-exec/out/*.log)"
eq "1. the full output file is 600" 600 "$(stat -c %a "$f")"
has "1. serve.log says DONE" "DONE" "$(cat "$A/box-exec/serve.log")"
hasnt "1. serve.log never holds the output" "hello from" "$(cat "$A/box-exec/serve.log")"
serve_a
eq "1. a second tick does not run it again" 1 "$(calls)"
mkdir -p "$A/c-001/archive"; mv "$A"/c-001/inbox/*.json "$A/c-001/archive/"
serve_a
eq "1. ... nor once the agent has acked it into archive/" 1 "$(calls)"

# ---- 2. a non-zero exit comes back as exit 6 -------------------------------------
req_b "$T_TMP/r2" say-hello TAG=fail
eq "2. the action exited 7: the request exits 6" 6 "$(cat "$T_TMP/r2.rc")"
has "2. ... and says exit 7" "home exit 7 in" "$(cat "$T_TMP/r2.err")"

# ---- 3. refusals: sender, allow-list, args, expiry -------------------------------
req_b "$T_TMP/r3" --from c-005 say-hello TAG=abc
eq "3. a non-holder (c-005@sat): exit 4" 4 "$(cat "$T_TMP/r3.rc")"
has "3. ... the reason names the holder" "c-001@sat" "$(cat "$T_TMP/r3.err")"
req_b "$T_TMP/r3b" --from c-002 say-hello TAG=abc
eq "3. a role seat of sat before sat is in BOX_EXEC_FROM_BOXES: exit 4" 4 "$(cat "$T_TMP/r3b.rc")"
printf 'BOX_EXEC_FROM_BOXES="sat"\n' >>"$A/box.env"
req_b "$T_TMP/r3c" --from c-002 say-hello TAG=abc
eq "3. ... once sat is listed in the receiver's box.env: exit 0" 0 "$(cat "$T_TMP/r3c.rc")"
req_b "$T_TMP/r3d" --from c-005 say-hello TAG=abc
eq "3. ... a non-role seat of sat is still refused" 4 "$(cat "$T_TMP/r3d.rc")"
n="$(calls)"
req_b "$T_TMP/r4" free-shell CMD=id
eq "3. an action not on the allow-list: exit 4" 4 "$(cat "$T_TMP/r4.rc")"
has "3. ... named" "not on this box's allow-list" "$(cat "$T_TMP/r4.err")"
req_b "$T_TMP/r5" say-hello TAG='abc;id'
eq "3. a value its pattern does not match in full: exit 4" 4 "$(cat "$T_TMP/r5.rc")"
req_b "$T_TMP/r6" say-hello OTHER=x
eq "3. an arg the row does not name: exit 4" 4 "$(cat "$T_TMP/r6.rc")"
req_b "$T_TMP/r7" broken-row
eq "3. a row whose action is not a do_* name: exit 4" 4 "$(cat "$T_TMP/r7.rc")"
eq "3. ... and none of those ran anything" "$n" "$(calls)"
body="$(printf 'exec-request v1\naction: say-hello\nexpires: %s\narg: TAG=abc\n---\n' "$(( $(date +%s) - 5 ))")"
on "$B" sat bash "$T_SCRIPTS/spool-send.sh" --from c-001 --to c-001@home --kind task --no-ask --no-poke --body "$body" >/dev/null 2>&1
serve_a
body="$(printf 'exec-request v1\naction: say-hello\narg: TAG=abc\n---\n')"
on "$B" sat bash "$T_SCRIPTS/spool-send.sh" --from c-001 --to c-001@home --kind task --no-ask --no-poke --body "$body" >/dev/null 2>&1
serve_a
eq "3. an expired request and one with no expiry: never ran" "$n" "$(calls)"
eq "3. ... both logged EXPIRED" 2 "$(grep -c EXPIRED "$A/box-exec/serve.log")"
out="$(on "$B" sat bash "$BX" --box home say-hello 'TAG=$(id)x' 'bad' 2>&1)"; rc=$?
eq "3. the request side refuses a bad arg before sending: exit 2" 2 "$rc"

# ---- 4. an empty allow-list refuses everything -----------------------------------
printf 'env:\n  box:\n    exec_allow: {}\n' >"$T_TMP/empty.yaml"
( on "$B" sat bash "$BX" --box home --wait 60 say-hello TAG=abc >"$T_TMP/r8" 2>"$T_TMP/r8.err"; echo $? >"$T_TMP/r8.rc" ) &
for _ in $(seq 1 60); do on "$A" home env BOX_EXEC_ALLOW_CNF="$T_TMP/empty.yaml" bash "$BX" --serve 2>/dev/null; [ -f "$T_TMP/r8.rc" ] && break; sleep 1; done; wait
eq "4. the empty allow-list: exit 4" 4 "$(cat "$T_TMP/r8.rc")"
eq "4. ... nothing ran" "$n" "$(calls)"

# ---- 5. the output in the reply is capped ----------------------------------------
req_b "$T_TMP/r9" say-hello TAG=big
eq "5. a 40 KB output: exit 0" 0 "$(cat "$T_TMP/r9.rc")"
sz="$(wc -c <"$T_TMP/r9")"
check "5. ... the reply carries at most the 16 KiB tail ($sz bytes)" test "$sz" -le 16400
f="$(ls -t "$A"/box-exec/out/*.log | sed -n 1p)"
check "5. ... the full output stays on the receiver" test "$(wc -c <"$f")" -ge 40000

# ---- 6. --wait 0 returns the task at once ----------------------------------------
out="$(on "$B" sat bash "$BX" --box home --wait 0 say-hello TAG=abc 2>&1)"; rc=$?
eq "6. --wait 0: exit 0" 0 "$rc"
check "6. ... prints task <id>" grep -qE '^task [0-9a-f-]{36}$' <<<"$out"

# ---- 7. every row of the real allow-list names a real action -------------------
# Each row's module has a ./run and defines its action; a row with an arg that
# may set DRY_RUN would let a request turn a report into a write.
cnf="$T_REPO/csi-spl-cnf/csi-spl/all.env.yaml"
while IFS=$'\t' read -r name mod act; do
  check "7. row $name: csi-spl-$mod/run exists" test -x "$T_REPO/csi-spl-$mod/run"
  check "7. row $name: $act is defined in csi-spl-$mod" grep -rqE "^(function )?$act\(\)" "$T_REPO/csi-spl-$mod/src/bash/run"
done < <(yq -r '.env.box.exec_allow // {} | to_entries[] | [.key, .value.module, .value.action] | @tsv' "$cnf")
eq "7. no row lets a request set DRY_RUN" "" "$(yq -r '.env.box.exec_allow // {} | to_entries[] | select(.value.args.DRY_RUN) | .key' "$cnf")"

# ---- 8. a DRY_RUN in the receiver's env never reaches the action --------------
# SPL-8113 (review note N6 of SPL-7994): the rows are read-only only through the
# actions' DRY_RUN=1 default, so the serve tick strips DRY_RUN from the action's env.
: >"$T_TMP/run.dry"
( export DRY_RUN=0; req_b "$T_TMP/r11" say-hello TAG=dry )
eq "8. a serve tick with DRY_RUN=0 exported: exit 0" 0 "$(cat "$T_TMP/r11.rc")"
eq "8. ... the action saw DRY_RUN unset" "DRY_RUN=unset" "$(sort -u "$T_TMP/run.dry")"

# ---- 9. the reply comes back on the task the send really used (SPL-8629) ------
# spool-send moves a uuid task this box cannot tell from an owner topic to
# dispatch-<8hex> when it goes over the hub (SPL-8521), the relay hashes that
# name to a v5 uuid, and the far box answers on the hash. A random v4 request
# task was moved, and the requester polled the v4 until it exited 5 (same
# class as SPL-8593). The topic probe below answers "unknown", as a box that
# relayed only its own rows.
printf '#!/usr/bin/env bash\necho unknown\n' >"$T_TMP/kind-unknown"; chmod +x "$T_TMP/kind-unknown"
n="$(calls)"
( export SPOOL_OWNER_TOPIC_CMD="$T_TMP/kind-unknown" SPOOL_TOPIC_KIND_INDEX=0
  ( on "$B" sat bash "$BX" --box home --wait "${T_WAIT9:-20}" say-hello TAG=moved >"$T_TMP/r12" 2>"$T_TMP/r12.err"; echo $? >"$T_TMP/r12.rc" ) &
  for _ in $(seq 1 30); do serve_a; [ -f "$T_TMP/r12.rc" ] && break; sleep 1; done
  wait )
eq "9. a request over a hub that cannot tell the topic: exit 0" 0 "$(cat "$T_TMP/r12.rc")"
eq "9. ... the action ran once" "$((n + 1))" "$(calls)"
has "9. ... stdout carries its output" "hello from do_say_hello" "$(cat "$T_TMP/r12")"
t9="$(SPOOL_OWNER_TOPIC_CMD="$T_TMP/kind-unknown" SPOOL_TOPIC_KIND_INDEX=0 on "$B" sat bash "$BX" --box home --wait 0 say-hello TAG=nowait 2>/dev/null | sed -n 's/^task //p')"
req9="$(grep -l 'arg: TAG=nowait' "$A"/c-001/inbox/*.json | sed -n 1p)"
eq "9. --wait 0 prints the task the far box received" "$(jq -r .task_id "$req9" 2>/dev/null)" "$t9"
eq "9. ... a v5 uuid, which spool-send leaves as it is" 5 "${t9:14:1}"

t_done

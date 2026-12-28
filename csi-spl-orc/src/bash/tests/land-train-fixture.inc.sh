#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Shared fixture of the land train's tests (spl-land-train.tst.sh,
# spl-land-train-graph.tst.sh, land-train-graph-e2e.sh): a temp bare origin, a
# fake spool (the lease, the holder's outbox, dispatch/automation.log, the
# lanes' lifetime dirs), a stub gate (red when the tree holds a red-* file, each
# call logged with its tree) and a stub send-back (each call logged). Source it
# after test-lib.inc.sh and fails=0. Not a test itself.
#------------------------------------------------------------------------------
unset AGENT_ID LAND_QUEUE_CMD LAND_QUEUE_GO LAND_QUEUE_SHA LAND_QUEUE_LANE LAND_QUEUE_SEQ LAND_QUEUE_REMOTE \
  LAND_TRAIN_CMD LAND_TRAIN_MAX LAND_TRAIN_WAIT_S LAND_TRAIN_RETRIES LAND_TRAIN_REMOTE LAND_TRAIN_STATE \
  LAND_TRAIN_GATE_CMD LAND_TRAIN_SEND_CMD LAND_TRAIN_NOW LAND_TRAIN_LANGGRAPH LAND_TRAIN_GRAPH_CMD LAND_TRAIN_GRAPH_DSN LEASE_MACHINE LEASE_STALE SPL_PREPUSH_OVERRIDE SPL_CNF
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_QUARANTINE_PATH GIT_COMMON_DIR GIT_PREFIX 2>/dev/null || true
export IN_ORC_RUN="spl-land-train spl-land-queue spl-land-slot spl-dispatch-lease spl-accepted-close spl-done-claim-check spl-push-master"
SR="$T/spool" BX=tb
export SPOOL_ROOT="$SR" SPOOL_BOX_TAG="$BX"
mkdir -p "$SR/dispatch" "$SR/c-003/outbox" "$T/tmp" "$T/nohooks"
: >"$SR/dispatch/automation.log"
lease() { printf '%s %s\n' "$1" "$(($(date +%s) - ${2:-0}))" >"$SR/dispatch/lease"; }
lease c-003

B="$T/origin.git"
G=(-c user.name=lane -c user.email=lane@example.com -c init.defaultBranch=master -c advice.detachedHead=false)
git "${G[@]}" init -q --bare "$B"
git "${G[@]}" clone -q "$B" "$T/train" 2>/dev/null
git -C "$T/train" config core.hooksPath "$T/nohooks"
printf 'one\ntwo\nthree\n' >"$T/train/base.txt"; git -C "$T/train" add base.txt; git -C "$T/train" "${G[@]}" commit -qm base
git -C "$T/train" push -q origin HEAD:master

# The stub gate: red when the tree holds a red-* file; one line per call.
cat >"$T/gate.sh" <<EOF
#!/bin/bash
t="\$(git -C "\$1" rev-parse HEAD^{tree})"
if compgen -G "\$1/red-*" >/dev/null; then echo "GATE \$t FAIL" >>"$T/gate.log"; echo "FAIL: orc part: planted red \$(ls "\$1" | grep red-)"; exit 1; fi
echo "GATE \$t PASS" >>"$T/gate.log"
EOF
printf '#!/bin/bash\necho "SEND $*" >>"%s/send.log"\n' "$T" >"$T/send.sh"
: >"$T/gate.log"; : >"$T/send.log"

uuid() { printf '%08x-0000-4000-8000-%012x\n' "$1" "$1"; }
N=0
# go <to> <sha>: a GO from the holder in its outbox; its id in GO_ID
go() {
  # the holder is live: its lease goes stale after 180 s, sooner than a loaded box ends these tests
  lease "$(cut -d' ' -f1 "$SR/dispatch/lease")"
  local id; N=$((N + 1)); id="$(uuid "$N")"; GO_ID="$id"
  printf '{"body":"GO %s","files":[],"from":"c-003","kind":"task","msg_id":"%s","task_id":"dispatch-t%s","to":"%s","ts":"2026-12-16T07:07:06Z","v":1}' \
    "$2" "$id" "$N" "$1" >"$SR/c-003/outbox/20261216T070706Z--c-003--go-${id:0:8}.json"
}
passrow() { echo "PASS 2026-12-16T07:07:08Z $(uuid 9$N) dispatch-t$N $1 g-525 $2" >>"$SR/dispatch/automation.log"; }
# lanewt <id> [on]: a fresh lane clone on origin/master (or on <on>); prints its dir
lanewt() {
  local d="$T/wt-$1-$RANDOM"
  git "${G[@]}" clone -q "$B" "$d" 2>/dev/null
  git -C "$d" config core.hooksPath "$T/nohooks"; git -C "$d" config user.name lane; git -C "$d" config user.email lane@example.com
  [[ -n "${2:-}" ]] && { git -C "$d" fetch -q origin "+refs/heads/review/*:refs/remotes/origin/review/*"; git -C "$d" checkout -q --detach "$2"; }
  mkdir -p "$SR/$1/lifetime"
  echo "$d"
}
# commit <dir> <file> <content> [subject]: prints the new sha
commit() {
  mkdir -p "$(dirname "$1/$2")"; printf '%s\n' "$3" >"$1/$2"; git -C "$1" add "$2"; git -C "$1" commit -qm "${4:-feat(x, SPL-1): $2}"
  git -C "$1" rev-parse HEAD
}
# enqueue <dir> <id> <sha> [nopass]: review branch pushed, GO + PASS row, the real enqueue
enqueue() {
  git -C "$1" push -q -f origin "$3:refs/heads/review/$2"
  go "$2" "$3"; [[ -n "${4:-}" ]] || passrow "$2" "$3"
  local o
  o="$(SNIPPET='cd "$WT" && do_spl_land_queue' in_orc WT="$1" LAND_QUEUE_CMD=enqueue LAND_QUEUE_GO="$GO_ID" AGENT_ID="$2" DRY_RUN=0 2>&1)"
  [[ "$o" == *"as land queue entry"* || -n "${4:-}" ]] || echo "SETUP: enqueue of $2 ${3:0:12} failed: $(tail -n 1 <<<"$o")" >&2
}
train() {  # [VAR=value]... -> the action's output
  SNIPPET='cd "$WT" && do_spl_land_train' in_orc WT="$T/train" LAND_TRAIN_GATE_CMD="bash $T/gate.sh" \
    LAND_TRAIN_SEND_CMD="bash $T/send.sh" LAND_TRAIN_STATE="$T/lt" TMPDIR="$T/tmp" LAND_SLOT_POLL_S=1 "$@" 2>&1
}
has() { grep -qF -- "$2" <<<"$3" && pass "$1" || { fail "$1"; printf '%s\n' "$3" | sed 's/^/    | /' | tail -n 15; }; }
lacks() { grep -qF -- "$2" <<<"$3" && { fail "$1"; printf '%s\n' "$3" | sed 's/^/    | /' | tail -n 15; } || pass "$1"; }
master() { git -C "$T/train" ls-remote "$B" refs/heads/master | cut -f1; }
on_master() {  # <sha>: 0 when its patch is on origin's master
  git -C "$T/train" fetch -q origin master
  git -C "$T/train" merge-base --is-ancestor "$1" FETCH_HEAD 2>/dev/null && return 0
  [[ "$(git -C "$T/train" cherry FETCH_HEAD "$1" "$1^" 2>/dev/null)" == -* ]]
}
released() { [[ -n "$(git -C "$T/train" ls-remote "$B" "refs/land-queue/$1-done")" ]]; }
pid() { git -C "$T/train" show "$1" | git patch-id --stable | cut -d' ' -f1; }

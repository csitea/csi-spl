#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_evlog_read (spec 162 section 10.4.3, row T7, SPL-5882), the
#          box reader of the hub's Cloud Logging errors, against a stub gcloud
#          and a stub spool CLI whose hub keeps one cursor (the CAS of 10.4.4):
#   C39  DRY_RUN=1 prints the groups and sends no frame (no cursor, no put);
#        with no reader key it exits 3 naming it; every gcloud call carries
#        --account (and gcloud-account-pinned.tst.sh scans the file).
#   C40  two runs for one window, as two boxes on one hub, write the groups
#        once; the second prints `SKIP cursor_moved` and exits 0.
#   C45  Q1 B: gcloud runs as the reader SA from the reader key, even when the
#        caller set ACCOUNT / GCP_ACCOUNT; with only the project SA key on
#        the box (or a reader key file holding another SA) it exits 3 naming
#        the reader key and never calls gcloud.
#   cron the row `evlog-read` is in box-crons.manifest, marked desk, runs
#        evlog-read-cron.sh, hourly as cnf env.box.evlog_reader.interval_min says; the cnf
#        keeps it off; off / not a reader box = one SKIP line, exit 0; a
#        reader box runs the action once per cnf env.
# Red controls: EVLOG_READ_FUNC=<a planted copy> runs the action cases
# against it (C45: a reader that falls back to the project SA key; C40: a
# reader that re-reads the cursor after its gcloud read, so its put names a
# window it never read); the cron cases run evlog-read-cron.sh.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0

FUNC="${EVLOG_READ_FUNC:-$PROJ_ROOT/src/bash/run/spl-evlog-read.func.sh}"
CRON="$PROJ_ROOT/src/bash/scripts/evlog-read-cron.sh"
CNF_DIR="$APP_ROOT/csi-spl-cnf/csi-spl"
yq eval-all '. as $i ireduce ({}; . * $i)' "$CNF_DIR/all.env.yaml" "$CNF_DIR/dev.env.yaml" >"$T/cnf.yaml"
SA_ID=$(yq -r '.env.gcp.evlog_reader_sa_id' "$T/cnf.yaml")
SVC=$(yq -r '.env.hub.service_name' "$T/cnf.yaml")
PROJ=csi-spl-dev
READER="$SA_ID@$PROJ.iam.gserviceaccount.com" PROJSA="$PROJ@$PROJ.iam.gserviceaccount.com"
[[ "$SA_ID" =~ ^[a-z] && "$SVC" =~ ^[a-z] ]] && pass "the cnf names the reader SA id and the hub service" || fail "cnf: sa '$SA_ID' svc '$SVC'"
KD="$T/home/.gcp/.csi"; mkdir -p "$KD" "$T/bin" "$T/hub" "$T/state"
key() { printf '{"type":"service_account","client_email":"%s","private_key_id":"k-%s"}\n' "$2" "$RANDOM" >"$1"; chmod 600 "$1"; }
key "$KD/key-$PROJ.json" "$PROJSA"
RKEY="$KD/key-$PROJ-evlog-reader.json"

# the window's entries: one Cloud Run system line, one hub ERROR line, one stderr panic
cat >"$T/entries.json" <<'EOF'
[{"timestamp":"2026-11-28T09:10:00Z","severity":"ERROR","logName":"projects/p/logs/run.googleapis.com%2Fvarlog%2Fsystem","textPayload":"Memory limit of 512 MiB exceeded"},
 {"timestamp":"2026-11-28T09:20:00Z","severity":"ERROR","jsonPayload":{"service":"spool","message":"http 5xx"}},
 {"timestamp":"2026-11-28T09:30:00Z","severity":"ERROR","textPayload":"panic: boom"}]
EOF

# stub gcloud: "<CLOUDSDK_CONFIG>|<argv>" per call; activate records the key's
# SA as THAT config's account; `logging read` answers the entries. NEST_CMD,
# when the file exists, is run once inside the read: another box's run that
# happens while this one reads (C40).
cat >"$T/bin/gcloud" <<'EOF'
#!/usr/bin/env bash
echo "${CLOUDSDK_CONFIG-<unset>}|$*" >>"$GCLOUD_LOG"
case "$*" in
  "auth activate-service-account --key-file="*)
    for a in "$@"; do [[ "$a" == --key-file=* ]] && k="${a#--key-file=}"; done
    jq -r .client_email "$k" >"$CLOUDSDK_CONFIG/active" ;;
  "auth list"*) cat "$CLOUDSDK_CONFIG/active" 2>/dev/null ;;
  "logging read"*)
    if [[ -f "$NEST_CMD" ]]; then n="$NEST_CMD.run"; mv "$NEST_CMD" "$n"; bash "$n" >"$n.out" 2>&1; fi
    cat "$ENTRIES" ;;
esac
EOF
# stub spool: the evlog verb; its hub keeps one cursor in $HUB/cursor.json
# (gen, read_until), a put is a compare-and-set on it (the store's rule),
# every won put is one line of $HUB/writes.log
cat >"$T/bin/spool" <<'EOF'
#!/usr/bin/env bash
echo "${SPOOL_BOX_ID:-<none>}|$*" >>"$HUB/spool.log"
[[ "${1:-}" == evlog && -n "${2:-}" ]] || { echo "usage: spool evlog cursor --env <env> | put ..." >&2; exit 1; }
op="$2"; shift 2; dry=0
while [[ $# -gt 0 ]]; do case "$1" in --env) env="$2"; shift 2 ;; --from) from="$2"; shift 2 ;; --to) to="$2"; shift 2 ;; --gen) gen="$2"; shift 2 ;; --dry-run) dry=1; shift ;; *) exit 9 ;; esac; done
cur="$HUB/cursor.json"; [[ -f "$cur" ]] || printf '{"env":"%s","read_until":"0001-01-01T00:00:00Z","gen":0,"by":""}\n' "$env" >"$cur"
groups() { jq -c '[.[] | select(.severity == "ERROR" and (.jsonPayload.service // "") != "spool") | {kind: "error.cloudlog_other", level: "error", message: (.textPayload // ""), fingerprint: "0123456789abcdef", first_at: .timestamp, last_at: .timestamp, n: 1}]'; }
case "$op" in
  cursor) cat "$cur" ;;
  put)
    g="$(groups)"
    if [[ "$dry" == 1 ]]; then jq -nc --arg e "$env" --arg f "$from" --arg t "$to" --argjson g "$g" '{env: $e, gen: 0, from: $f, to: $t, groups: $g}'; exit 0; fi
    cg="$(jq -r .gen "$cur")" cr="$(jq -r .read_until "$cur")"
    if [[ "$gen" != "$cg" || ( "$cg" != 0 && "$from" != "$cr" ) ]]; then echo "SKIP cursor_moved: another box read this window first"; exit 0; fi
    jq -nc --arg e "$env" --arg t "$to" --arg b "$SPOOL_BOX_ID" --argjson n "$((cg + 1))" '{env: $e, read_until: $t, gen: $n, by: $b}' >"$cur"
    echo "$SPOOL_BOX_ID $from $to $(jq length <<<"$g")" >>"$HUB/writes.log"
    cat "$cur" ;;
esac
EOF
chmod +x "$T/bin/gcloud" "$T/bin/spool"

# run_read [VAR=value ...]: the action in a clean shell, as box SPOOL_DESK_BOX
# (default box-a); the desk resolver points at a pinned desk under $T.
run_read() {
  env -i PATH="$T/bin:/usr/local/bin:/usr/bin:/bin" HOME="$T/home" PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" \
    FUNC="$FUNC" T="$T" GCLOUD_LOG="$T/gcloud.log" HUB="$T/hub" ENTRIES="$T/entries.json" NEST_CMD="$T/nest.sh" \
    SPOOL_TEST=1 SPOOL_BOX_ENV= SPOOL_DESK_BOX=box-a EVLOG_TENANT=t0 EVLOG_SPOOL="$T/bin/spool" \
    EVLOG_NOW=2026-11-28T10:02:00Z ENV=dev "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    for f in require-bin gcp-account-pin spl-cloud-cnf spl-desk-box; do source "$PROJ_PATH/lib/bash/funcs/$f.func.sh"; done
    source "$FUNC"
    do_spl_desk_cnf() { export SPL_CNF="$T/cnf.yaml" SPL_PROJECT=csi-spl-dev SPL_HUB_URL=https://hub.example.com SPL_STATE_DIR="$T/state"; }
    spl_desk_dir() { mkdir -p "$T/desk/$2"; echo "$1/$2" >"$T/desk/$2/pinned"; printf %s "$T/desk/$2"; }
    do_spl_evlog_read' 2>&1
}
reset() { rm -f "$T/gcloud.log" "$T/hub/"* "$T/nest.sh"*; }
reads() { grep -c '|logging read' "$T/gcloud.log" 2>/dev/null || echo 0; }

# --- C45 / C39: no reader key ------------------------------------------------
reset
out=$(run_read ACCOUNT="$PROJSA" GCP_ACCOUNT="$PROJSA"); rc=$?
[[ $rc -eq 3 && "$out" == *"$RKEY"* && ! -s "$T/gcloud.log" && ! -s "$T/hub/spool.log" ]] \
  && pass "C45 only the project SA key (and ACCOUNT / GCP_ACCOUNT set): exit 3 naming the reader key, no gcloud, no frame" \
  || fail "C45 no reader key: rc=$rc gcloud=$(cat "$T/gcloud.log" 2>/dev/null) out=$out"
key "$RKEY" "$PROJSA"; reset
out=$(run_read); rc=$?
[[ $rc -eq 3 && "$out" == *"not of the reader SA $READER"* && ! -s "$T/gcloud.log" ]] \
  && pass "C45 a reader key file that holds another SA: exit 3, no gcloud" || fail "C45 wrong SA in the key: rc=$rc $out"

# --- C39: the dry run ----------------------------------------------------------
key "$RKEY" "$READER"; reset
out=$(run_read ACCOUNT="$PROJSA" GCP_ACCOUNT="$PROJSA"); rc=$?
[[ $rc -eq 0 && "$(grep -c '^GROUP ' <<<"$out")" -eq 2 && "$out" == *"OK DRY_RUN dev 2 group(s) in [2026-11-28T09:02:00Z, 2026-11-28T10:00:00Z)"* ]] \
  && pass "C39 DRY_RUN=1 prints the groups of [now-1h, now-2min)" || fail "C39 dry run: rc=$rc $out"
frames=$(grep -E '\|evlog (cursor|put)' "$T/hub/spool.log" | grep -cv -- '--dry-run$')
[[ "$frames" -eq 0 && -f "$T/hub/spool.log" && ! -f "$T/hub/writes.log" ]] \
  && pass "C39 the dry run sends no frame (no cursor, no put; only put --dry-run)" || fail "C39 the dry run sent a frame: $(cat "$T/hub/spool.log")"
line=$(grep '|logging read' "$T/gcloud.log")
[[ "$(reads)" -eq 1 && "$line" == *"--account=$READER"* && "$line" == *"--project=$PROJ"* && "$line" == *"resource.labels.service_name=\"$SVC\""* \
   && "$line" == *'timestamp>="2026-11-28T09:02:00Z" AND timestamp<"2026-11-28T10:00:00Z"'* && "$line" != *"$PROJSA"* ]] \
  && pass "C45 the read runs as the reader SA, on the env's project, the hub service and the window, despite ACCOUNT / GCP_ACCOUNT" \
  || fail "C45 the read: $line"
[[ "$(grep -v '|auth ' "$T/gcloud.log" | grep -vc -- "--account=$READER")" -eq 0 ]] && pass "C39 every gcloud call carries --account" || fail "C39 unpinned: $(cat "$T/gcloud.log")"
[[ "$(cut -d'|' -f1 "$T/gcloud.log" | sort -u)" != "<unset>" && "$(cut -d'|' -f1 "$T/gcloud.log" | sort -u | wc -l)" -eq 1 ]] \
  && pass "C39 gcloud runs in one throwaway CLOUDSDK_CONFIG" || fail "C39 config: $(cut -d'|' -f1 "$T/gcloud.log" | sort -u | tr '\n' ' ')"
reset
out=$(run_read EVLOG_RAW_OUT="$T/raw.json"); rc=$?
[[ $rc -eq 0 && "$(stat -c %a "$T/raw.json")" == 600 ]] && cmp -s <(jq -c . "$T/raw.json") <(jq -c . "$T/entries.json") \
  && pass "C39 EVLOG_RAW_OUT keeps the raw entries, mode 600 (the R5 fixtures)" || fail "C39 raw out: rc=$rc $out"

# --- C40: two boxes, one window ----------------------------------------------------
reset
printf 'cd %q && %s\n' "$PWD" "$(declare -f run_read); T=$(printf %q "$T") FUNC=$(printf %q "$FUNC") PROJ_ROOT=$(printf %q "$PROJ_ROOT") APP_ROOT=$(printf %q "$APP_ROOT") run_read DRY_RUN=0 SPOOL_DESK_BOX=box-a" >"$T/nest.sh"
out=$(run_read DRY_RUN=0 SPOOL_DESK_BOX=box-b); rc=$?
a_out=$(cat "$T/nest.sh.run.out" 2>/dev/null)
[[ "$a_out" == *"OK dev put [2026-11-28T09:02:00Z, 2026-11-28T10:00:00Z): cursor gen 1"* ]] \
  && pass "C40 box-a, reading while box-b reads, wins the window (gen 0 -> 1)" || fail "C40 box-a: $a_out"
[[ $rc -eq 0 && "$out" == *"SKIP cursor_moved"* ]] && pass "C40 box-b loses it: SKIP cursor_moved, exit 0" || fail "C40 box-b: rc=$rc $out"
[[ "$(wc -l <"$T/hub/writes.log")" -eq 1 && "$(cat "$T/hub/writes.log")" == "box-a 2026-11-28T09:02:00Z 2026-11-28T10:00:00Z 2" ]] \
  && pass "C40 the groups are written once" || fail "C40 writes: $(cat "$T/hub/writes.log" 2>/dev/null)"
grep -q '^box-b|evlog put .*--gen 0$' "$T/hub/spool.log" && grep -q '^box-b|evlog cursor --env dev$' "$T/hub/spool.log" \
  && pass "C40 box-b put the gen it read before the read, not a fresh one" || fail "C40 box-b frames: $(cat "$T/hub/spool.log")"
out=$(run_read DRY_RUN=0 SPOOL_DESK_BOX=box-b EVLOG_NOW=2026-11-28T11:02:00Z); rc=$?
[[ $rc -eq 0 && "$(tail -n 1 "$T/hub/writes.log")" == "box-b 2026-11-28T10:00:00Z 2026-11-28T11:00:00Z 2" ]] \
  && pass "C40 the next run goes on from the cursor box-a left (any box)" || fail "C40 next window: rc=$rc $out"
out=$(run_read DRY_RUN=0 EVLOG_NOW=2026-11-28T11:01:30Z); rc=$?
[[ $rc -eq 0 && "$out" == *"nothing to read"* && "$(wc -l <"$T/hub/writes.log")" -eq 2 ]] \
  && pass "a window under 2 min old reads nothing" || fail "empty window: rc=$rc $out"
printf '{"env":"dev","read_until":"2026-11-26T00:00:00Z","gen":7,"by":"box-a"}\n' >"$T/hub/cursor.json"
out=$(run_read DRY_RUN=0 EVLOG_MAX_WINDOW_H=24); rc=$?
[[ $rc -eq 0 && "$(tail -n 1 "$T/hub/writes.log")" == "box-a 2026-11-26T00:00:00Z 2026-11-27T00:00:00Z 2" ]] \
  && pass "a box off for days catches up 24 h per run" || fail "catch-up: rc=$rc $out"
out=$(run_read EVLOG_MAX_WINDOW_H=25); rc=$?
[[ $rc -eq 2 ]] && pass "EVLOG_MAX_WINDOW_H over 24 is refused" || fail "max window 25: rc=$rc"

# --- cron: the row, the cnf, the switch ------------------------------------------
MAN="$PROJ_ROOT/cnf/box-crons/box-crons.manifest"
row=$(grep -E '^evlog-read +\|' "$MAN")
IFS='|' read -r _ sched script _ _ as _ <<<"$row"
read -r m h dom mon dow <<<"$sched"; script="${script// /}" as="${as// /}"
iv=$(yq -r '.env.box.evlog_reader.interval_min' "$CNF_DIR/all.env.yaml")
[[ "$script" == src/bash/scripts/evlog-read-cron.sh && -x "$CRON" && "$as" == desk && "$(yq -r '.env.box.evlog_reader.run_as' "$CNF_DIR/all.env.yaml")" == desk ]] \
  && pass "cron the row runs evlog-read-cron.sh, marked desk (cnf run_as: desk)" || fail "cron row: $row"
[[ "$iv" == 60 && "$m" =~ ^[0-9]+$ && "$h $dom $mon $dow" == "* * * *" ]] && pass "cron hourly, as cnf interval_min $iv" || fail "cron schedule '$sched' vs interval_min $iv"
[[ "$(yq -r '.env.box.evlog_reader.enabled' "$CNF_DIR/all.env.yaml")" == false ]] \
  && pass "cron cnf keeps the reader off (flip it on the owner's go once the key is minted and the dev dry run is clean, and change this case)" \
  || fail "cron the reader is on in the cnf"
out=$(env -i PATH="$PATH" HOME="$T/home" bash "$CRON"); rc=$?
[[ $rc -eq 0 && "$out" == "SKIP evlog-read is off (cnf env.box.evlog_reader.enabled: false)" ]] && pass "cron off: one SKIP line, exit 0" || fail "cron off: rc=$rc $out"
yq '.env.box.evlog_reader.enabled = true | .env.box.evlog_reader.boxes = ["box-r"] | .env.box.evlog_reader.envs = ["dev"]' "$CNF_DIR/all.env.yaml" >"$T/on.yaml"
out=$(env -i PATH="$PATH" HOME="$T/home" EVLOG_READER_CNF="$T/on.yaml" EVLOG_BOX_NAME=box-x bash "$CRON"); rc=$?
[[ $rc -eq 0 && "$out" == "SKIP box-x is not a reader box"* ]] && pass "cron on, not a listed box: one SKIP line, exit 0" || fail "cron not listed: rc=$rc $out"
printf '#!/bin/sh\necho "run $* ENV=$ENV DRY_RUN=$DRY_RUN"\n[ "$ENV" = prd ] && exit 3\nexit 0\n' >"$T/bin/run"; chmod +x "$T/bin/run"
yq '.env.box.evlog_reader.envs = ["dev", "prd"]' "$T/on.yaml" >"$T/on2.yaml"
out=$(env -i PATH="$PATH" HOME="$T/home" EVLOG_READER_CNF="$T/on2.yaml" EVLOG_BOX_NAME=box-r EVLOG_CRON_RUN="$T/bin/run" bash "$CRON"); rc=$?
[[ $rc -eq 1 && "$out" == "dev run -a do_spl_evlog_read ENV=dev DRY_RUN=0"$'\n'"prd run -a do_spl_evlog_read ENV=prd DRY_RUN=0" ]] \
  && pass "cron on, a listed box: the action runs DRY_RUN=0 once per cnf env; a failed env reddens the run, the next still runs" || fail "cron listed: rc=$rc $out"

[[ "$fails" -eq 0 ]] && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1

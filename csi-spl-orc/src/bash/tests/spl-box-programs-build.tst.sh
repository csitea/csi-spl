#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_box_programs_build (SPL-9839): the two git-ignored programs
# of a checkout that git alone moves are rebuilt when their sources change. A
# fixture repository with a stub build.sh and a stub ./run (each logs its call
# and writes a small program); no Go, no cargo, no hub, no live path.
#   1. the dry run is the default: names both, builds nothing
#   2. missing programs are built once each, at nice 19, and stamped
#   3. unchanged sources, and a commit that touches none: no build
#   4. a Go commit rebuilds spool only; a Rust commit spl-run-path only
#   5. a failing build: exit 0, the old program byte-identical, no temporary
#      file, ONE FAIL line, one mark; not tried again before the retry time,
#      tried after it, tried at once on new sources; a success drops the mark
#   6. two runs at once = one build, the second says SKIP and does not wait
#   7. during a build the path holds the old program, whole, then the new one
#   8. over the band (the hub's own band for this box, the fleet's, 75 with no
#      hub) or shed by the CPU guard: WAIT, no build; under it: built
#   9. a box with an executable SPOOL_SHARED_BIN builds no spool
#  10. the reader of the program: spool-env.inc.sh calls the old one stale and
#      the rebuilt one current, with no WARN
#  11. a bad DRY_RUN or BOX_PROGRAMS_RETRY_S is refused
#  12. RED CONTROL: a copy that stamps a failed build fails the check of case 5
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
ORC=$(cd "$TEST_DIR/../../.." && pwd)
ACTION="$ORC/src/bash/run/spl-box-programs-build.func.sh"
source "$TEST_DIR/wait-event.inc.sh"
export SPOOL_TEST=1
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }

R="$T/csi-x" D="$T/state"
API="$R/csi-x-api/src" SP="$R/csi-x-api/src/go/spool-hub-api/bin/spool" RP="$R/bin/spl-run-path"
g() { git -C "$R" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false "$@"; }
land() { echo "$RANDOM$RANDOM" >>"$R/$1"; g add -- "$1"; g commit -q -m "$1"; }
mkdir -p "$API/bash" "$API/go/spool-hub-api"/{cmd,internal} "$R/csi-x-orc/src/rust/spl-run-path" "$T/spool" "$D"
git init -q -b master "$R"
printf '**/bin/\n' >"$R/.gitignore"
for f in cmd/a.go internal/b.go go.mod go.sum; do echo x >"$API/go/spool-hub-api/$f"; done
echo x >"$R/csi-x-orc/src/rust/spl-run-path/main.rs"; echo x >"$R/README.md"
# make <name> <out>: the stub build both programs go through
cat >"$T/make" <<'STUB'
#!/usr/bin/env bash
echo "$1 nice=$(nice)" >>"$T/builds"
[[ ! -e "$T/fail" ]] || { echo "noise"; echo "error: broken $1"; exit 1; }
mkdir -p "${2%/*}"
if [[ -e "$T/hold" ]]; then printf 'half' >"$2"; : >"$T/holding"; while [[ -e "$T/hold" ]]; do sleep 0.05; done; fi
printf '#!/bin/sh\n# main.commit=%s\necho "%s built"\n' "$(git -C "$R" rev-parse HEAD)" "$1" >"$2"; chmod +x "$2"
STUB
printf '#!/usr/bin/env bash\nexec "$T/make" spool "$1"\n' >"$API/bash/build.sh"
cat >"$R/csi-x-orc/run" <<'STUB'
#!/usr/bin/env bash
[[ "$*" == "-a do_build_spl_run_path" && "$DRY_RUN" == 0 ]] || exit 9
"$T/make" spl-run-path "$R/bin/spl-run-path.new" && mv -f "$R/bin/spl-run-path.new" "$R/bin/spl-run-path"
STUB
cat >"$T/hub" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"$T/hubcalls"
[[ "$*" == "fleet-load get" ]] && cat "$T/band"
STUB
chmod +x "$T/make" "$T/hub" "$R/csi-x-orc/run"
g add -A; g commit -q -m init
echo '9.00 1.00 9.00 1/1 1' >"$T/loadavg"
export T R

# act [VAR=value]...: the action in a fresh shell, DRY_RUN=0; rc, $T/log
act() {
  env SPOOL_ROOT="$T/spool" SPOOL_LIVE_ROOT="$T/spool" SPOOL_BOX_ENV="$T/spool/box.env" BOX_PROGRAMS_DIR="$D" BOX_PROGRAMS_HIGH_PCT=80 \
    LANE_LOADAVG="$T/loadavg" LANE_NPROC=10 PROJ_PATH="$R/csi-x-orc" APP_PATH="$R" DRY_RUN=0 "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source "$1"; do_spl_box_programs_build' _ "${FILE:-$ACTION}" >"${LOG:-$T/log}" 2>&1
  rc=$?
}
built() { grep -c "^$1 " "$T/builds" 2>/dev/null || true; }
counts() { echo "$(built spool)/$(built spl-run-path)"; }
is() { if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1: got '$2', want '$3' -- $(cat "$T/log")"; fi; }

act DRY_RUN=
[[ $rc == 0 && ! -e "$T/builds" && ! -e "$SP" ]] && grep -q 'DRY_RUN would build .*: spool spl-run-path' "$T/log" &&
  pass "1. the default is a dry run naming both" || fail "1. dry run (rc $rc): $(cat "$T/log")"

act; is "2. both missing: one build each" "$rc $(counts)" "0 1/1"
is "2. both run" "$("$SP") $("$RP")" "spool built spl-run-path built"
is "2. both builds ran at nice 19" "$(grep -c 'nice=19$' "$T/builds")" 2

act; is "3. unchanged: no build, no line" "$rc $(counts) $(wc -c <"$T/log")" "0 1/1 0"
land README.md; act; is "3. a commit outside the sources: no build" "$(counts)" "1/1"

land csi-x-api/src/go/spool-hub-api/internal/b.go; act; is "4. a Go commit: spool only" "$(counts)" "2/1"
land csi-x-orc/src/rust/spl-run-path/main.rs; act; is "4. a Rust commit: spl-run-path only" "$(counts)" "2/2"
act; is "4. and once" "$(counts)" "2/2"

# 5. failure. failed_ok: what a failed build of spool must leave behind
failed_ok() {
  [[ $rc == 0 && "$(sha256sum <"$SP")" == "$old" ]] && [[ -z "$(find "${SP%/*}" -name '*build*')" ]] &&
    [[ "$(grep -c '^FAIL the build of spool failed in .*, the old state is kept (error: broken spool; log ' "$T/log")" == 1 && "$(wc -l <"$T/log")" == 1 ]] &&
    [[ "$(sed -n 3p "$D/spool.csi-x.failed")" == "$(sed 's/^FAIL //' "$T/log")" ]] &&
    [[ "$(cat "$SP.src")" == "$stamp" ]]
}
land csi-x-api/src/go/spool-hub-api/cmd/a.go
old="$(sha256sum <"$SP")" stamp="$(cat "$SP.src")"; : >"$T/fail"
act; if failed_ok; then pass "5. a failing build: old program kept, one FAIL line, one mark"; else fail "5. failure (rc $rc): $(cat "$T/log")"; fi
act; is "5. the same sources are not tried again at once" "$(counts)" "3/2"
act BOX_PROGRAMS_RETRY_S=0; is "5. they are after the retry time" "$(counts)" "4/2"
land csi-x-api/src/go/spool-hub-api/cmd/a.go; rm "$T/fail"
act; is "5. new sources are tried at once, the mark goes" "$(counts) $(find "$D" -name '*.failed')" "5/2 "

# 6 + 7. a build held open by the stub, a second run beside it
land csi-x-api/src/go/spool-hub-api/cmd/a.go
old="$(sha256sum <"$SP")"; : >"$T/hold"
LOG="$T/log1" act & first=$!
wait_event 30 test -e "$T/holding" || fail "6. the first build did not start: $(cat "$T/log1")"
act; is "6. a second run while one builds: SKIP, no build" "$rc $(counts) $(grep -c '^SKIP another build' "$T/log")" "0 6/2 1"
is "7. meanwhile the path is the old program" "$(sha256sum <"$SP")" "$old"
rm "$T/hold"; wait "$first"
[[ "$(sha256sum <"$SP")" != "$old" && "$("$SP")" == "spool built" ]] && pass "7. then the new one, whole" || fail "7. after: $(cat "$T/log1")"
act; is "6. two updates at once = one build" "$(counts)" "6/2"

# 8. the band: load5 6.5 on 10 cpus = 65 %
land csi-x-api/src/go/spool-hub-api/cmd/a.go
echo '1.00 6.50 1.00 1/1 1' >"$T/loadavg"
band() { printf '%s' "$1" >"$T/band"; act BOX_PROGRAMS_HIGH_PCT= LANE_HUB_CMD="$T/hub" LANE_FLEET=f LANE_ENV=dev LANE_TENANT=t LANE_BOX=b1 LANE_DESK_BOX=b1; }
waits() { is "8. $1: WAIT, no build" "$rc $(counts) $(grep -c "^WAIT build of spool: .*high mark is $2 %" "$T/log")" "0 6/2 1"; }
band '{"low":50,"high":75,"boxes":{"b1":{"low":40,"high":60}}}'; waits "the box's own band" 60
band '{"low":40,"high":55,"boxes":{"b2":{"low":40,"high":90}}}'; waits "the fleet's band" 55
echo '1.00 7.60 1.00 1/1 1' >"$T/loadavg"; band 'no answer'; waits "no hub: the default" 75
echo '1.00 1.00 1.00 1/1 1' >"$T/loadavg"; : >"$T/shed"
act CRON_NO_STACK_SHED_FILE="$T/shed"; is "8. shed by the CPU guard: WAIT, no build" "$(counts) $(grep -c '^WAIT .*CPU guard' "$T/log")" "6/2 1"

# 9 before the last build of spool: it is due, and not built
printf '#!/bin/sh\n' >"$T/shared"; chmod +x "$T/shared"
echo "SPOOL_SHARED_BIN=$T/shared" >"$T/spool/box.env"
act; is "9. a box with a shared spool builds none" "$(counts)" "6/2"
rm "$T/spool/box.env"
band '{"low":50,"high":75,"boxes":{}}'; is "8. under the band: built" "$(counts)" "7/2"

# 10. the reader: a second fixture, under the names the reader looks for
# the suite exports SPOOL_BIN_STALE_WARN=0 (SPL-2911); the WARN is what case 10 reads
stale() { SPOOL_BIN_STALE_WARN=1 bash -c 'source "$1"; _spool_bin_stale "$2" "$3"' _ "$ORC/src/bash/features/spawn-agents/lib/spool-env.inc.sh" "$1" "$2" 2>&1; echo "rc=$?"; }
S="$T/csi-spl"; mkdir -p "$S"; cp -a "$R/csi-x-api" "$S/csi-spl-api"; mkdir -p "$S/csi-spl-orc/src/rust/spl-run-path"
rm -rf "$S/csi-spl-api/src/go/spool-hub-api/bin"; cp "$R/.gitignore" "$S/"; cp "$R/csi-x-orc/run" "$S/csi-spl-orc/"; echo x >"$S/csi-spl-orc/src/rust/spl-run-path/main.rs"
git init -q -b master "$S"; R="$S"; g add -A; g commit -q -m init
B="$S/csi-spl-api/src/go/spool-hub-api/bin/spool"; mkdir -p "${B%/*}" "$S/bin"; printf '#!/bin/sh\n' >"$B"; chmod +x "$B"; touch -d '2020-01-01' "$B"
out="$(stale "$S" "$B")"; [[ "$out" == *"older than its sources"*"rc=0" ]] && pass "10. the reader calls the old program stale, with the WARN" || fail "10. before: $out"
act PROJ_PATH="$S/csi-spl-orc" APP_PATH="$S"
is "10. after the build the reader takes it, no WARN" "$(stale "$S" "$B")" "rc=1"
R="$T/csi-x"

act DRY_RUN=yes; is "11. a bad DRY_RUN is refused" "$rc $(grep -c '^FATAL DRY_RUN' "$T/log")" "1 1"
act BOX_PROGRAMS_RETRY_S=soon; is "11. a bad retry time is refused" "$rc $(grep -c '^FATAL BOX_PROGRAMS_RETRY_S' "$T/log")" "1 1"

# 12. red control
land csi-x-api/src/go/spool-hub-api/cmd/a.go; : >"$T/fail"
old="$(sha256sum <"$SP")" stamp="$(cat "$SP.src")"
sed 's|^  do_log "FAIL \$why"|  echo "$key" >"$bin.src"; do_log "FAIL $why"|' "$ACTION" >"$T/planted.func.sh"
FILE="$T/planted.func.sh" act
if cmp -s "$ACTION" "$T/planted.func.sh"; then fail "12. RED CONTROL: nothing was planted"
elif failed_ok; then fail "12. RED CONTROL: a stamped failure was not seen"
else pass "12. RED CONTROL: a failed build that is stamped fails the check of case 5"; fi

echo "spl-box-programs-build: $fails failure(s)"
((fails == 0))

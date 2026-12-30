#!/usr/bin/env bash
# spawn-window.sh BOX PIN (SPL-10181): a job tied to one box never starts on
# another one, also when it is started by hand. On 2026-12-30 ask 6eed491f,
# slug hand-<box>-..., brief line "Box: <box> ONLY", was started with
# SPAWN_ASK_ID and no SPAWN_BOX: the load pick chose another box, and it ran there.
#   1. a hand-<box>- slug, no SPAWN_BOX, the pick says another box: it starts on
#      the pinned box, one line says so; CONTROL a plain slug follows the pick
#   2. the pin from the brief's file name; the pin is this box; a box whose id
#      has dashes, also when another box's id is its start; a word that is no box
#   3. SPAWN_BOX names another box than the slug's pin: exit 10, both named,
#      nothing started, the ask not claimed; the pin of the file name alone does
#      not refuse a SPAWN_BOX (the placer's review seat fall-over, SPL-6617)
#   4. "Box: <box> ONLY" in the brief and another box chosen (the pick, here,
#      SPAWN_BOX, the fallback to here): the same refusal; other Box: lines: none
#   5. the pinned box does not start it: exit 8, never moved to another box
#   6. a respawn and a role seat are not judged; a fixed id keeps its pin
# Stubs stand in for the pick, the lane map, the far box and the hub.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
unset LEASE_MACHINE LANE_FLEET SPAWN_BOX SPAWN_DRY_RUN SPAWN_BOX_PICK SPAWN_ORC_RUN SPAWN_PICK_HOP_CMD SPAWN_ASK_ID SPAWN_ID_FIXED SPAWN_PLACE_BOXES
SW="$T_SCRIPTS/spawn-window.sh"
export SPOOL_DESK_BOX=box-a
mkdir -p "$SPOOL_ROOT/dispatch" "$T_TMP/bin" "$T_TMP/wd" "$T_TMP/briefs"
printf '%s\n' LEASE_MASTER=c-002 LEASE_FAILOVER=c-003 LEASE_ORCH=c-001 LEASE_FLEET=main \
  LEASE_PRIORITY=box-a,box-b,lab,lab-deb-box > "$SPOOL_ROOT/dispatch/lease.conf"
echo "c-001@box-a 1" > "$SPOOL_ROOT/dispatch/lease.orch"

stub() { printf '#!/usr/bin/env bash\n%s\n' "$2" > "$T_TMP/bin/$1"; chmod +x "$T_TMP/bin/$1"; }
# shellcheck disable=SC2016 # expanded in the stubs
{
  stub pick 'printf "pick=%s reason=a stub pick\n" "$PICK"'
  stub map 'echo "{\"hub\":\"ok\",\"lanes\":[],\"load\":[]}"'
  stub remote 'echo "$*" >> "$CALLS.remote"; [ -z "${REMOTE_RC:-}" ] || exit "$REMOTE_RC"; echo "c-200@$2 %9"'
  stub claim 'echo "$ASK_ID" >> "$CALLS.claim"; echo "claim ok 11111111-1111-4111-8111-111111111111 prior=queued by=c-001@box-a"'
  stub links 'echo "links ok discussion=22222222-2222-4222-8222-222222222222 issue=SPL-1"'
}
export CALLS="$T_TMP/calls" PICK=box-b SPAWN_BOX_PICK_CMD="$T_TMP/bin/pick" SPAWN_PLACE_MAP_CMD="$T_TMP/bin/map" \
  SPAWN_REMOTE_CMD="$T_TMP/bin/remote" SPAWN_ASK_CLAIM_CMD="$T_TMP/bin/claim" SPAWN_LINKS_CMD="$T_TMP/bin/links" \
  SPAWN_ASK_PLACED_CMD=true SPAWN_ASK_ID=11111111

brief() { printf '# brief\n\n%s\n' "$2" > "$T_TMP/briefs/$1.md"; }
brief plain "Issue: SPL-1"
brief only-b "Box: box-b ONLY (the files are there)"
brief hand-lab-x "Issue: SPL-1"
sw() {  # SLUG BRIEF [ENV=VAL ...] -> OUT, RC
  local s="$1" b="$2"; shift 2
  rm -f "$CALLS".*
  OUT="$(env "$@" timeout 60 bash "$SW" claude "${T_TITLE:-auto}" "$T_TMP/wd" "$T_TMP/briefs/$b.md" "$s" 2>&1)"; RC=$?
}
there() { [ "$RC" = 0 ] && grep -q -- "^--box $1 claude " "$CALLS.remote"; }
# a start here stops at the missing tmux server of the sandbox
here() { [ "$RC" = 5 ] && [[ "$OUT" == *"no tmux session"* ]] && [ ! -e "$CALLS.remote" ]; }
refused() {  # BOX BOX: exit 10, one HOLD line naming both, nothing asked or claimed
  [ "$RC" = 10 ] && [ "$(grep -c '^spawn-window: HOLD .*nothing was spawned\.$' <<<"$OUT")" = 1 ] &&
    grep -qE "HOLD .*\b$1\b.*\b$2\b" <<<"$OUT" && [ ! -e "$CALLS.remote" ] && [ ! -e "$CALLS.claim" ]
}

# 1. The start of 13:53Z: the pick says box-b, the slug says lab.
sw hand-lab-books plain; check "1. hand-lab- slug, the pick says box-b: starts on lab" there lab
has "1. ... one line says why" "slug hand-lab-books pins it to lab" "$OUT"
sw books plain; check "1. CONTROL no pin: the pick's box-b" there box-b
hasnt "1. CONTROL ... no pin line" "pins it to" "$OUT"

# 2.
sw books hand-lab-x; check "2. the brief's file name hand-lab-x.md: starts on lab" there lab
sw hand-box-a-books plain; check "2. the pin is this box: starts here though the pick says box-b" here
sw hand-lab-deb-box-books plain; check "2. a dashed box id pins whole: lab-deb-box, not lab" there lab-deb-box
sw hand-over-notes plain; check "2. hand- and a word that is no box: no pin, the pick's box-b" there box-b

# 3.
sw hand-lab-books plain SPAWN_BOX=box-b; check "3. SPAWN_BOX=box-b against the slug's lab: refused" refused lab box-b
sw hand-lab-books plain SPAWN_BOX=local; check "3. SPAWN_BOX=local (box-a) against lab: refused" refused lab box-a
sw hand-lab-books plain SPAWN_BOX=lab; check "3. SPAWN_BOX=lab, the pin itself: starts there" there lab
sw books hand-lab-x SPAWN_BOX=box-b; check "3. only the file name pins, SPAWN_BOX=box-b (the placer's fall-over): box-b" there box-b

# 4.
sw books only-b PICK=lab; check "4. Box: box-b ONLY, the pick says lab: refused" refused box-b lab
sw books only-b PICK=box-a; check "4. ... the pick says here: refused" refused box-b box-a
sw books only-b SPAWN_BOX=lab; check "4. ... SPAWN_BOX=lab: refused" refused box-b lab
sw books only-b; check "4. ... the pick says box-b: starts there" there box-b
sw books only-b REMOTE_RC=5; eq "4. ... box-b did not answer: never here instead, exit 10" 10 "$RC"
has "4. ... the reason names both" "ONLY\", not on box-a" "$OUT"
for l in "Box: box-b" "Box: box-b or lab, NEVER box-a" 'The line `Box: box-b ONLY` in a text'; do
  brief other "$l"; sw books other PICK=lab; check "4. CONTROL '$l': not judged" there lab
done
brief md "- **Box:** Box-B only"; sw books md PICK=lab; check "4. as a list item, in bold, any case: refused" refused box-b lab

# 5.
sw hand-lab-books plain REMOTE_RC=5; eq "5. lab does not answer: exit 8, not moved" 8 "$RC"
eq "5. ... only lab was asked" "--box lab" "$(cut -d' ' -f1,2 "$CALLS.remote")"

# 6.
mkdir -p "$SPOOL_ROOT/c-301/inbox"
T_TITLE=c-301 sw hand-lab-books only-b SPAWN_REUSE_ID=1; check "6. a respawn stays here" here
T_TITLE=c-002 sw hand-lab-books only-b; check "6. a role seat stays here" here
sw hand-lab-books plain SPAWN_ID_FIXED=c-333; check "6. a fixed id starts on its pinned box" there lab
has "6. ... under its id" "claude c-333 " "$(cat "$CALLS.remote" 2>/dev/null)"
t_done

#!/usr/bin/env bash
# SPL-8894: a lane's bare role id (c-001 / c-002 / c-003, no @box) reaches
# the role's CURRENT holder by the lease, any box; it no longer lands on the
# same-named standby seat of the sender's own box.
#
# The incident (2026-12-21 14:51Z, n=1): an R7 seat on box A sent its PASS to
# bare c-002; A had its own standby c-002, the dispatch lease was on box B,
# the holder never saw the verdict and the row stalled ~30 min.
#
# Two spool roots stand for box A (box-a, the sender's) and box B (box-b).
# Both have every role seat. The hub leg is SPOOL_FLEET_RELAY_CMD, a fake hub
# that writes into the named box's root (the pattern of test-fleet-send.sh).
#
# Table: lease on the other box / on this box / standby local seat / no lease;
# controls: <ID>@<box> unchanged, a role seat's own bare send unchanged, a
# non-role id unchanged, seat 001 follows the orch lease.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
t_spool_bin || { nok "cannot build spool"; t_done; exit 1; }
SS="$T_SCRIPTS/spool-send.sh"
A="$T_TMP/box-a" B="$T_TMP/box-b"
for r in "$A" "$B"; do
  for id in c-001 c-002 c-003; do mkdir -p "$r/$id/inbox"; done
  mkdir -p "$r/dispatch"
done
mkdir -p "$A/c-905/inbox" "$B/g-906/inbox"
printf 'SPOOL_DESK_BOX=box-a\n' >"$A/box.env"
printf 'SPOOL_DESK_BOX=box-b\n' >"$B/box.env"
ROSTER="$T_TMP/roster"
: >"$ROSTER"
for id in c-001 c-002 c-003 c-905; do printf '%s box-a %s\n' "$id" "$A" >>"$ROSTER"; done
for id in c-001 c-002 c-003 g-906; do printf '%s box-b %s\n' "$id" "$B" >>"$ROSTER"; done

cat >"$T_TMP/fake-hub" <<EOF
#!/usr/bin/env bash
to="" tobox="" args=()
while [ "\$#" -gt 0 ]; do
  case "\$1" in
    --to-box) tobox="\$2"; shift 2 ;;
    --to) to="\$2"; args+=("\$1" "\$2"); shift 2 ;;
    *) args+=("\$1"); shift ;;
  esac
done
rows="\$(awk -v id="\$to" -v b="\$tobox" '\$1 == id && (b == "" || \$2 == b) {print \$3}' "$ROSTER")"
[ -n "\$rows" ] || { echo "no box announces \$to" >&2; exit 3; }
[ "\$(printf '%s\n' "\$rows" | wc -l)" = 1 ] || { echo "ambiguous_to_box: \$to" >&2; exit 3; }
echo "\$to@\$tobox" >>"$T_TMP/hub.log"
tmp="\$(mktemp -d)"; mkdir -p "\$tmp/\$to"
SPOOL_ROOT="\$tmp" SPOOL_NOTIFY_CMD=off "$SPOOL_BIN" send "\${args[@]}" >/dev/null || exit 1
mv "\$tmp/\$to/inbox/"*.json "\$rows/\$to/inbox/" && rm -rf "\$tmp"
echo '{"delivery":"sent","msg_id":"m","task_id":"t","ts":"x"}'
EOF
chmod +x "$T_TMP/fake-hub"
on() { local root="$1"; shift; env SPOOL_ROOT="$root" SPOOL_FLEET_RELAY_CMD="$T_TMP/fake-hub" SPOOL_SEND_BOX_GUARD=0 "$@"; }
n_in() { compgen -G "$1/*.json" | wc -l; }
# the inbox counts of c-001..c-003 on A, then on B: "a1 a2 a3 | b1 b2 b3"
counts() {
  printf '%s %s %s | %s %s %s' "$(n_in "$A/c-001/inbox")" "$(n_in "$A/c-002/inbox")" "$(n_in "$A/c-003/inbox")" \
    "$(n_in "$B/c-001/inbox")" "$(n_in "$B/c-002/inbox")" "$(n_in "$B/c-003/inbox")"
}
lease() { printf '%s 100\n' "$1" | tee "$A/dispatch/lease" >"$B/dispatch/lease"; }
orch() { printf '%s 100\n' "$1" | tee "$A/dispatch/lease.orch" >"$B/dispatch/lease.orch"; }
send() { local root="$1" from="$2" to="$3"; on "$root" bash "$SS" --from "$from" --to "$to" --kind result --body "verdict ${from} -> ${to}" --no-poke 2>&1; }

# ---- 1. the incident: standby c-002 here, the dispatch lease on box B ----------
lease c-003@box-b
out="$(send "$A" c-905 c-002)"; rc=$?
eq "1. lane's bare c-002, lease c-003@box-b: exit 0" 0 "$rc"
eq "1. ... reaches the holder c-003 on box B, not A's standby c-002" "0 0 0 | 0 0 1" "$(counts)"
has "1. ... and says where it went" "to: c-002 = c-003@box-b" "$out"
has "1. ... relayed with the box named" "c-003@box-b" "$(cat "$T_TMP/hub.log" 2>/dev/null)"
out="$(send "$A" c-905 c-003)"
eq "1. bare c-003 too (002 and 003 are both the dispatch role)" "0 0 0 | 0 0 2" "$(counts)"

# ---- 2. the holder is on this box: delivered locally to the holder ------------
lease c-002@box-a
out="$(send "$A" c-905 c-003)"; rc=$?
eq "2. lease c-002@box-a, bare c-003 from a lane on A: the local holder c-002" "0 1 0 | 0 0 2" "$(counts)"
has "2. ... named as a local id" "to: c-003 = c-002 (" "$out"
send "$A" c-905 c-002 >/dev/null
eq "2. bare c-002 = the holder itself: local, no hub" "0 2 0 | 0 0 2" "$(counts)"
eq "2. ... no hub call for either" 2 "$(wc -l <"$T_TMP/hub.log")"

# ---- 3. a lane on box B sends to a holder on box A ----------------------------
send "$B" g-906 c-003 >/dev/null
eq "3. lane on B, lease c-002@box-a: B's standby c-003 gets nothing" "0 3 0 | 0 0 2" "$(counts)"

# ---- 4. seat 001 follows the orch lease ---------------------------------------
orch c-001@box-b
out="$(send "$A" c-905 c-001)"
eq "4. bare c-001, orch lease c-001@box-b: B's c-001" "0 3 0 | 1 0 2" "$(counts)"
has "4. ... says so" "to: c-001 = c-001@box-b" "$out"

# ---- 5. controls: unchanged sends ------------------------------------------------
lease c-003@box-b
send "$A" c-905 c-002@box-a >/dev/null
eq "5. --to c-002@box-a (named box) stays on that box" "0 4 0 | 1 0 2" "$(counts)"
send "$A" c-002 c-003 >/dev/null
eq "5. a role seat's own bare send to its same-box sibling: unchanged" "0 4 1 | 1 0 2" "$(counts)"
send "$A" c-003 c-001 >/dev/null
eq "5. ... seat 003 to bare c-001 on its own box: unchanged" "1 4 1 | 1 0 2" "$(counts)"
send "$A" c-002 c-905 >/dev/null
eq "5. a non-role id: unchanged (local)" 1 "$(n_in "$A/c-905/inbox")"
out="$(on "$A" bash "$SS" --poke-only --from c-905 --to c-002 2>&1)"
hasnt "5. --poke-only is not re-routed" "to: c-002 =" "$out"

# ---- 6. no holder in the mirror: local as before, ONE WARN ----------------------
for h in none@unreachable 'unknown:x' c-003; do
  lease "$h"
  out="$(send "$A" c-905 c-002)"; rc=$?
  eq "6. lease '${h}': exit 0" 0 "$rc"
  has "6. lease '${h}': WARN names the seat" "to: WARN c-002: no lease mirror names the current holder of role seat 002" "$out"
done
eq "6. ... all three went to this box's c-002" "1 7 1 | 1 0 2" "$(counts)"
rm -f "$A/dispatch/lease" "$B/dispatch/lease"
out="$(send "$A" c-905 c-002)"
eq "6. no lease file: local" "1 8 1 | 1 0 2" "$(counts)"
has "6. ... with the WARN" "to: WARN c-002" "$out"

# ---- 7. the library function, table ------------------------------------------
fn() { SPOOL_ROOT="$A" bash -c '. "'"$T_FEAT"'/lib/spool-env.inc.sh"; . "'"$T_FEAT"'/lib/spool-fleet.inc.sh"; spool_env_resolve; spool_fleet_role_holder "$1"; echo " rc=$?"' _ "$1"; }
lease g-003@box-b; orch c-001@box-a
eq "7. 002, lease g-003@box-b -> g-003@box-b" "g-003@box-b rc=0" "$(fn 002)"
eq "7. 003 is the dispatch lease too" "g-003@box-b rc=0" "$(fn 003)"
eq "7. 001, orch lease on this box -> the bare id" "c-001 rc=0" "$(fn 001)"
eq "7. 004 is no role seat -> rc 1" " rc=1" "$(fn 004)"
lease 'c-002@box-b@x'
eq "7. a malformed holder -> rc 1" " rc=1" "$(fn 002)"
lease 'BAD@box-b'
eq "7. a holder that is no id -> rc 1" " rc=1" "$(fn 002)"
t_done

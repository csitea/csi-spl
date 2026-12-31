#!/usr/bin/env bash
# shellcheck disable=SC2016 # the planted lines expand in the runner, on purpose
#------------------------------------------------------------------------------
# Purpose: do_spl_workspace_offsite_scrub (spec 203 row B10), offline: a stub
# `gcloud storage` that keeps objects and generations in a file, a stub `psql`
# that hands out the rows of $T/due and logs each mark. Which rows are due is
# SQL: spl-workspace-offsite-scrub-pg.tst.sh runs that on a real Postgres.
#   1. DRY_RUN (default): counts, no delete, no mark, no alert
#   2. DRY_RUN=0: every version under the two prefixes of exactly that
#      workspace goes, a workspace whose id merely starts the same stays; it is
#      listed again to 0 and only then marked
#   3. an empty, malformed or protected id, and one that is in use again:
#      refused before any storage call
#   4. left under the retention: exit 3, not marked, one alert; the next run
#      finishes it. A listing error is never a 0
#   5. two due rows, one failing: the other is done and marked
#   6. a second run at the same time does nothing
#   7. the identity: storage as the backup SA only, --account on every call
#   8. the schedule: the cron script and its manifest row, on no box today;
#      as shipped it runs dev alone, and a bad list of envs runs nothing
#   9. RED CONTROLS: guards taken out of a copy; the same checks then fail
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
ACT="$PROJ_ROOT/src/bash/run/spl-workspace-offsite-scrub.func.sh"
CRON="$PROJ_ROOT/src/bash/scripts/workspace-offsite-scrub-cron.sh"

mkdir -p "$T/stub"
# $T/objs: <url> <generation> <live|old>. Faults: STUB_LS_ERR=<text of url>
# that listing is a 403; STUB_LS_MUTE=<..> it answers nothing, exit 0;
# STUB_LS_ERR2=<..> only once something was deleted; STUB_RM_KEEP=<..> the
# bucket refuses to delete the matching ones (retention)
cat >"$T/stub/gcloud" <<'STUB'
#!/usr/bin/env -S python3 -IS
import os, sys
T, E = os.environ["T"], os.environ.get
a = sys.argv[1:]
open(T + "/calls.log", "a").write("gcloud " + " ".join(a) + "\n")
if "print-access-token" in a:
    print("x" * 1024); sys.exit(0)
assert a[0] == "storage", a
verb, urls = a[1], [x for x in a[2:] if not x.startswith("--")]
objs = [l.split("\t") for l in open(T + "/objs").read().splitlines()]
def die(m):
    sys.stderr.write("ERROR: (gcloud.storage.%s) %s\n" % (verb, m)); sys.exit(1)
if verb == "ls":
    u, allv = urls[0], "--all-versions" in a
    if E("STUB_LS_ERR") and E("STUB_LS_ERR") in u: die("HTTPError 403: no storage.objects.list access")
    if E("STUB_LS_ERR2") and E("STUB_LS_ERR2") in u and "storage rm" in open(T + "/calls.log").read(): die("HTTPError 503")
    if E("STUB_LS_MUTE") and E("STUB_LS_MUTE") in u: sys.exit(0)
    assert u.endswith("**"), u
    out = [o[0] + ("#" + o[1] if allv else "") for o in objs if o[0].startswith(u[:-2]) and (allv or o[2] == "live")]
    if not out: die("One or more URLs matched no objects.")
    print("\n".join(out))
elif verb == "rm":
    keep, bad = E("STUB_RM_KEEP"), False
    for u in urls:
        for o in list(objs):
            if u == o[0] + "#" + o[1]:
                if keep and keep in u: bad = True
                else: objs.remove(o)
            elif u == o[0] and o[2] == "live": o[2] = "old"
    open(T + "/objs", "w").write("".join("\t".join(o) + "\n" for o in objs))
    if bad: die("HTTPError 403: Object is subject to bucket's retention policy")
else: die("unexpected verb")
STUB
cat >"$T/stub/psql" <<'STUB'
#!/usr/bin/env bash
sql="$(cat)"
[[ "$sql" == *"app.rls_scope = 'operator'"* ]] || exit 9
if [[ "$sql" == *UPDATE* ]]; then
  for a in "$@"; do [[ "$a" != id=* ]] || id="${a#id=}"; done
  [[ -z "${STUB_MARK_BAD:-}" ]] || exit 1
  echo "MARK $id" >>"$T/calls.log"; echo "$id"
else
  [[ -z "${STUB_DB_BAD:-}" ]] || exit 1
  cat "$T/due"; [[ -n "${STUB_DB_CUT:-}" ]] || echo wos-end
fi
STUB
chmod +x "$T/stub/gcloud" "$T/stub/psql"

B=gs://csi-spl-bkp-dev/dev/files
I1=11111111-1111-4111-8111-111111111111 I2=22222222-2222-4222-8222-222222222222
obj() { printf '%s\t%s\t%s\n' "$1" "${2:-1}" "${3:-live}" >>"$T/objs"; }
due() { jq -cn --arg i "$1" --arg w "$2" --argjson l "${3:-false}" '{id: $i, ws: $w, live: $l}' >>"$T/due"; }
world() {
  : >"$T/objs"; : >"$T/calls.log"; : >"$T/due"; : >"$T/alerts"
  obj "$B/t/acme/files/aa" 1 old; obj "$B/t/acme/files/aa" 2; obj "$B/t/acme/files/gone" 3 old; obj "$B/tmp/acme/n1" 4
  obj "$B/t/acme-2/files/bb"; obj "$B/tmp/acme-2/n2"; obj "$B/t/acm/files/cc"; obj "$B/t/other/files/dd"
  obj gs://csi-spl-bkp-dev/dev/db/dump.sql.gz; obj gs://csi-spl-bkp-dev/prd/files/t/acme/files/aa
}
do_log() { echo "$*"; }
export PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" SPL_STATE_DIR="$T/state/dev" SPL_VAR_APP_DIR="$T/var" ENV=dev T PATH="$T/stub:$PATH"
for f in "$PROJ_ROOT"/lib/bash/funcs/*.func.sh "$ACT"; do
  # shellcheck disable=SC1090
  source "$f"
done
do_require_bin() { return 0; }
do_gcp_pin_account() { export GCP_ACCOUNT=env-sa@example.com; }
spl_via_proxy() { SPL_PROXY_DSN=postgres://u:p@127.0.0.1:1/d "$@"; }
do_spl_alerts_note() { printf '%s\n' "$ALERTS_NOTE_BODY" >>"$T/alerts"; echo x >>"$T/alerts.n"; }
jq -n '{client_email: "bkp-sa@example.com"}' >"$T/bkp.json"
export SPL_BKP_KEY_FILE="$T/bkp.json"
# run [VAR=value]... -> $o, $rc; MUT=<sed expr> runs a changed copy of the action
run() {
  local v
  : >"$T/alerts.n"
  o=$(for v; do export "${v?}"; done
    if [[ -n "${MUT:-}" ]]; then
      sed "$MUT" "$ACT" >"$T/mut.sh"; ! cmp -s "$ACT" "$T/mut.sh" || { echo "MUT CHANGED NOTHING"; exit 99; }
      # shellcheck disable=SC1091
      source "$T/mut.sh"
    fi
    do_spl_workspace_offsite_scrub 2>&1 </dev/null); rc=$?
}
n() { grep -cE "$1" "$T/calls.log"; }
is() { if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1: want '$3', got '$2' :: $o"; fi; }
has() { if grep -qF -- "$2" <<<"$o"; then pass "$1"; else fail "$1: no '$2' in: $o"; fi; }
marks() { grep '^MARK' "$T/calls.log" | cut -d' ' -f2 | paste -sd,; }
left() { grep -cE "^$B/(t|tmp)/acme/" "$T/objs"; }

# --- 1. dry run ------------------------------------------------------------------
world; due "$I1" acme; cp "$T/objs" "$T/was"; run
is "dry run: exit 0, no delete, no mark, no alert" "$rc $(n 'storage rm') $(marks) $(wc -l <"$T/alerts.n")" "0 0  0"
has "dry run counts every version, noncurrent ones too" "$I1: 4 version(s)"
is "dry run: the bucket is as it was" "$(cat "$T/objs")" "$(cat "$T/was")"
world; run DRY_RUN=0
is "nothing due: exit 0, no storage call, no alert" "$rc $(n 'gcloud storage') $(wc -l <"$T/alerts.n")" "0 0 0"
for v in DRY_RUN=yes ENV=lde; do world; due "$I1" acme; run "$v"; is "$v is refused before any call" "$rc $(n .)" "1 0"; done

# --- 2. the live run ----------------------------------------------------------------
world; due "$I1" acme; grep -vE "^$B/(t|tmp)/acme/" "$T/objs" >"$T/want"; run DRY_RUN=0
is "live: exit 0, marked, no alert" "$rc $(marks) $(wc -l <"$T/alerts.n")" "0 $I1 0"
is "live: exactly this workspace's versions are gone (acme-2, acm, the dumps, prd/ stay)" "$(cat "$T/objs")" "$(cat "$T/want")"
is "listed again after the last delete, and marked after that" "$(sed -n '/storage rm/,$p' "$T/calls.log" | grep -oE 'storage (rm|ls)|MARK' | paste -sd,)" "storage rm,storage ls,storage ls,MARK"
world; due "$I2" gone; run DRY_RUN=0
is "a workspace with no copies left: marked, no delete" "$rc $(marks) $(n 'storage rm')" "0 $I2 0"
world; due "$I1" acm; run DRY_RUN=0
is "an id that is the beginning of others takes only its own" "$rc $(grep -c /acm/ "$T/objs") $(left) $(grep -c /acme-2/ "$T/objs")" "0 0 4 2"

# --- 3. refused before any storage call ------------------------------------------------
for w in '' ' ' / '*' '**' 'acme/' 'acme/../other' '../t' ACME $'acme\n' $'acme\nother' -acme t1 csitea system "$(printf 'a%.0s' {1..33})"; do
  world; due "$I1" "$w"; run DRY_RUN=0
  is "id '${w//$'\n'/\\n}': refused, no storage call, not marked, one alert" "$rc $(n 'gcloud storage') $(marks) $(wc -l <"$T/alerts.n")" "1 0  1"
done
world; due "$I1" acme true; run DRY_RUN=0
is "a workspace that exists again under this id: refused, no storage call, not marked" "$rc $(n 'gcloud storage') $(marks)" "1 0 "
is "the alert names the deletion, not the workspace" "$(grep -c "$I1" "$T/alerts") $(grep -c acme "$T/alerts")" "1 0"
world; echo 'not json' >"$T/due"; run DRY_RUN=0
is "a row that cannot be read: exit 1, no storage call" "$rc $(n 'gcloud storage')" "1 0"
world; due "$I1" acme; run DRY_RUN=0 SPL_BKP_KEY_FILE="$T/nokey"
is "no key of the backup project: exit 1, no storage call, one alert" "$rc $(n 'gcloud storage') $(wc -l <"$T/alerts.n")" "1 0 1"

# --- 4. left, unreadable -------------------------------------------------------------------
world; due "$I1" acme; run DRY_RUN=0 STUB_RM_KEEP=/t/acme/files/aa
is "versions still under the retention: exit 3, not marked, one alert" "$rc $(marks) $(wc -l <"$T/alerts.n")" "3  1"
is "the alert says how many are left" "$(grep -c '2 version(s) are left' "$T/alerts")" 1
run DRY_RUN=0
is "the next run finishes it" "$rc $(marks) $(left)" "0 $I1 0"
for u in /t/acme/ /tmp/acme/; do
  for k in STUB_LS_ERR STUB_LS_MUTE; do
    world; due "$I1" acme; run DRY_RUN=0 "$k=$u"
    is "$k $u: exit 1, no delete, not marked" "$rc $(n 'storage rm') $(marks)" "1 0 "
  done
  world; due "$I1" acme; run DRY_RUN=0 "STUB_LS_ERR2=$u"
  is "the second listing of $u fails: exit 1, not marked" "$rc $(marks)" "1 "
done
for k in STUB_DB_BAD STUB_DB_CUT; do
  world; due "$I1" acme; run DRY_RUN=0 "$k=1"
  is "$k: the journal is not (wholly) read: exit 1, no storage call, one alert" "$rc $(n 'gcloud storage') $(wc -l <"$T/alerts.n")" "1 0 1"
done
world; due "$I1" acme; run DRY_RUN=0 STUB_MARK_BAD=1
is "the mark fails: exit 1, one alert" "$rc $(wc -l <"$T/alerts.n")" "1 1"

# --- 5. two rows, one failing ------------------------------------------------------------------
world; due "$I1" acme; due "$I2" other; run DRY_RUN=0 STUB_LS_ERR=/t/acme/
is "the first of two fails: the second is done, only it is marked, one alert" "$rc $(marks) $(left) $(grep -c /other/ "$T/objs") $(wc -l <"$T/alerts.n")" "1 $I2 4 0 1"
world; due "$I1" acme; due "$I2" other; run DRY_RUN=0 STUB_RM_KEEP=/t/other/
is "the second of two is held: exit 3, only the first is marked" "$rc $(marks)" "3 $I1"

# --- 6. two runs at once --------------------------------------------------------------------------
world; due "$I1" acme; mkdir -p "$T/var/workspace-delete"
exec 8>"$T/var/workspace-delete/dev-_offsite.scrub.lock"; flock -n 8 || fail "the test cannot take the lock"
run DRY_RUN=0 8>&-
is "another run holds the lock: exit 0, nothing called" "$rc $(n .)" "0 0"
has "it says so" "another run"
exec 8>&-

# --- 7. the identity ----------------------------------------------------------------------------------
world; due "$I1" acme; run DRY_RUN=0
is "every storage call runs as the backup SA" "$(n 'gcloud storage') $(grep 'gcloud storage' "$T/calls.log" | grep -vc -- '--account=bkp-sa@example.com')" "5 0"

# --- 8. the schedule -------------------------------------------------------------------------------------
row="$(grep -E '^workspace-offsite-scrub ' "$PROJ_ROOT/cnf/box-crons/box-crons.manifest" | tr -s ' ')"
is "the manifest row: once a day, only a box with the role offsite-scrub" "$row" \
  "workspace-offsite-scrub | 37 5 * * * | src/bash/scripts/workspace-offsite-scrub-cron.sh | workspace-offsite-scrub/cron.log | | desk | offsite-scrub | Europe/Helsinki"
printf '#!/bin/sh\necho "$ENV $DRY_RUN $*" >>"$T/cron.calls"\n[ "$ENV" != "${BAD_ENV:-}" ]\n' >"$T/run"; chmod +x "$T/run"
A="-a do_spl_workspace_offsite_scrub"
# cron [VAR=value]... [-- arg...] -> $o, $rc, $calls; CRON_AT=<path> runs that copy
cron() {
  local -a e=()
  while (($#)) && [[ "$1" != -- ]]; do e+=("$1"); shift; done
  shift || true
  : >"$T/cron.calls"
  o="$(env "${e[@]}" WOS_RUN="$T/run" bash "${CRON_AT:-$CRON}" "$@" 2>&1)"; rc=$?
  calls="$(paste -sd, "$T/cron.calls")"
}
# cron_list <bash words>: a copy of the cron script whose list of envs is this,
# as a change in git would make it
mkdir -p "$T/orc/src/bash/scripts"; COPY="$T/orc/src/bash/scripts/cron.sh"
cron_list() {
  sed "s/^SCRUB_ENVS=(.*)$/SCRUB_ENVS=($1)/" "$CRON" >"$COPY"
  grep -qxF "SCRUB_ENVS=($1)" "$COPY" || fail "the cron script has no line SCRUB_ENVS=(...) to change to ($1)"
}
cron
is "the cron as shipped runs dev, live, and never prd" "$rc $calls" "0 dev 0 $A"
cron BAD_ENV=dev
is "dev fails: exit 1, and still no prd" "$rc $calls" "1 dev 0 $A"
cron ENV=prd SCRUB_ENVS=prd WOS_ENVS=prd -- prd
is "a box cannot add prd: neither a variable nor an argument reaches the list" "$rc $calls" "0 dev 0 $A"
for l in '' '""' '" "' prod PRD 'dev prod' 'prod dev' '"dev prd"' '"dev "' 'dev ""' '"*"'; do
  cron_list "$l"; CRON_AT="$COPY" cron
  is "the list ($l) is refused: exit 2, nothing runs, dev neither" "$rc $calls" "2 "
done
cron_list 'dev prd'
for e in '' dev prd; do
  CRON_AT="$COPY" cron BAD_ENV="$e"
  is "the list (dev prd): both, dev first; failing env '$e' stops neither" "$rc $calls" "$([[ -z "$e" ]] && echo 0 || echo 1) dev 0 $A,prd 0 $A"
done
[[ -x "$CRON" ]] && pass "the cron script is executable" || fail "the cron script is not executable"

# --- 9. red controls: the guard out, the bad thing happens --------------------------------------------------
world; due "$I1" ''; MUT='s/select(\.ws | test([^)]*))/./; s/&& _spl_wsgcs_slug_ok "\$ws"/\&\& true/' run DRY_RUN=0
is "RED CONTROL: no id check -> an empty id reaches storage" "$(( $(n 'gcloud storage') > 0 ))" 1
world; due "$I1" acme true; MUT="s/jq -e '\.live == false'/true/" run DRY_RUN=0
is "RED CONTROL: no in-use check -> a workspace that exists again loses its copies" "$(left)" 0
world; due "$I1" acme; MUT='s/_spl_wsgcs_rm "\$d\/del"/true/; s/((left == 0)) ||/true ||/' run DRY_RUN=0
is "RED CONTROL: no second count -> marked with everything still there" "$(marks) $(left)" "$I1 4"
world; due "$I1" acme; MUT='s/_spl_wsgcs_ls "\(.*\)" "\$d\/\(t\|tmp\)" ||/_spl_wsgcs_ls "\1" "$d\/\2" || true ||/' run DRY_RUN=0 STUB_LS_ERR=acme/
is "RED CONTROL: a listing error taken as 0 -> marked with everything still there" "$(marks) $(left)" "$I1 4"
world; due "$I1" acme; MUT='s/\$b\/t\/\$ws\//$b\/t\/$ws/; s/\/t\/\$2\/\*\*/\/t\/$2**/' run DRY_RUN=0
is "RED CONTROL: a prefix without its end slash -> the neighbour acme-2 loses its copies" "$(grep -c /t/acme-2/ "$T/objs")" 0
cron_list 'dev prod'; sed -i 's/^    dev | prd) ;;$/    *) ;;/' "$COPY"; CRON_AT="$COPY" cron
is "RED CONTROL: no check of the list -> a typo reaches the action" "$calls" "dev 0 $A,prod 0 $A"

if (( fails == 0 )); then echo "OK spl-workspace-offsite-scrub: all checks passed"; else echo "FAIL spl-workspace-offsite-scrub: $fails check(s)"; exit 1; fi

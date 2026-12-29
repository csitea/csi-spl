#!/usr/bin/env bash
# do_spl_workspace_brief_redact (SPL-10019): the guards, then the action
# against a REAL throwaway Postgres (runtime login, row-level security) and a
# directory that stands in for the files bucket. The name here is invented.
#
# The controls are the point:
#   - put the new object, move brief_sha, delete the old object last
#   - a row being placed is skipped and named; no row ever names a missing brief
#   - a listing, a download or a put that fails is never read as "clean"
#   - an object a message or another workspace holds stays; the undo restores
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=workspace-name-redact.inc.sh
source "$HERE/workspace-name-redact.inc.sh"
mkdir -p "$T/dev-t3-x" && echo x >"$T/dev-t3-x/map.tsv"
guards do_spl_workspace_brief_redact <<LIST
no NAME_FILE|NAME_FILE must be a readable|NAME_FILE=$T/nope
DRY_RUN=0 without EXPECT_N|DRY_RUN=0 needs EXPECT_N|DRY_RUN=0
the undo of another workspace|BRIEF_UNDO_DIR holds no map.tsv|BRIEF_UNDO_DIR=$T/dev-t3-x
CONTROL: good arguments reach the cloud step||DRY_RUN=0|EXPECT_N=1
LIST
pg_up
TA=$(id a0000000 1); A0=$(id aaaaaaaa 0)
seed t2 "$A0" "$TA" 1 0 "a message with a file"; seed t3 "$(id dddddddd 0)" "$(id d0000000 1)" 1 0 "another workspace"

mkdir -p "$T/bin" "$T/bucket/t/t2/files" "$T/bucket/t/t3/files"
cat >"$T/bin/gcloud" <<'STUB'
#!/usr/bin/env bash
# storage cp|cat|ls|rm on $BUCKET; every call is logged, FAIL_ON=<verb> fails one
a=(); for x in "$@"; do [[ "$x" == --* ]] || a+=("${x/#gs:\/\/files-bucket/$BUCKET}"); done
echo "${a[1]} ${a[2]##*/}" >>"$GCLOUD_LOG"
[[ "${FAIL_ON:-}" != "${a[1]}" ]] || exit 1
case "${a[1]}" in
  cp) if [[ "${a[2]}" == -I ]]; then while read -r u; do cp "${u/#gs:\/\/files-bucket/$BUCKET}" "${a[3]}" || exit 1; done; else cp "${a[2]}" "${a[3]}"; fi ;;
  cat) cat "${a[2]}" ;; rm) rm "${a[2]}" ;;
  ls) find "${a[2]%/\*\*}" -type f | sed "s|^$BUCKET|gs://files-bucket|" ;;
esac
STUB
chmod +x "$T/bin/gcloud"
put() { local h; h="$(sha256sum <<<"$2" | cut -d' ' -f1)"; printf '%s\n' "$2" >"$T/bucket/t/$1/files/$h"; echo "$h"; }
S1="$(put t2 "# Brief: Norcorp-x and /opt/NORCORP-X/src")"; S2="$(put t2 "# a clean brief")"; S3="$(put t2 "norcorp-x, being placed")"
S4="$(put t2 "norcorp-x, also attached to a message")"; SX="$(put t3 "norcorp-x of another workspace")"; GONE="$(printf 'f%.0s' {1..64})"
W1="$(sha256sum <<<"# Brief: $TO and /opt/$TO/src" | cut -d' ' -f1)"
n=0; for row in "t2 $S1 queued" "t2 $S1 done" "t2 $S2 queued" "t2 $S3 acked" "t2 $S4 queued" "t2 $GONE done" "t3 $SX queued"; do
  read -r t sha st <<<"$row"; n=$((n + 1))
  q -c "INSERT INTO fleet_asks (tenant_id, fleet, ask_id, kind, from_agent, state, writer_box, brief_sha) VALUES ('$t', 'fleet', '$(id cccccccc $n)', 'spawn', 'c-002', '$st', 'box-a', '$sha')" >/dev/null
done
q -c "UPDATE messages SET files = '[{\"file_id\": \"$S4\"}]' WHERE msg_id = '$A0'" >/dev/null
rows() { q -c "SELECT ask_id, state, brief_sha FROM fleet_asks WHERE brief_sha <> '' ORDER BY 1"; }
bucket() { (cd "$T/bucket" && find . -type f -exec sha256sum {} + | sort); }
brief() { # <dry> <expect> <undo dir or ''> [env...]
  local dry="$1" expect="$2" undo="$3"; shift 3; : >"$T/calls"; BD="$T/briefs/dev-t2-$((++RUNS))"; mkdir -p "$BD/old" "$BD/new"
  env PATH="$T/bin:$PATH" BUCKET="$T/bucket" GCLOUD_LOG="$T/calls" PROJ_PATH="$PROJ_ROOT" ENV=dev GCP_ACCOUNT=test@example.com SPL_PROXY_DSN="$RT_DSN" \
    TENANT_ID=t2 NAME_FILE="$T/name" REPLACE_WITH="$TO" EXPECT_N="$expect" SPL_BR_DRY="$dry" SPL_BR_DIR="$BD" \
    SPL_BR_URL="gs://files-bucket/t/t2/files" SPL_BR_UNDO="$undo" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source "$PROJ_PATH/lib/bash/funcs/spl-cloud-cnf.func.sh"
    source "$PROJ_PATH/src/bash/run/spl-workspace-brief-redact.func.sh"
    _spl_brief_redact_all' >"$T/out" 2>&1
}
rows >"$T/rows0"; bucket >"$T/bucket0"
unchanged() { rows | cmp -s - "$T/rows0" && bucket | cmp -s - "$T/bucket0"; }
brief 1 0 ""; rc=$?
[[ $rc -eq 0 ]] && has "4 of 5 brief(s) named by a row are stored" && has "6 row(s) with a brief, 4 to change (3 object(s))" && unchanged && [[ ! -e "$BD" ]] \
  && ! grep -qi "$NAME" "$T/out" && pass "briefs, dry run: 4 rows of 3 briefs listed by ask id, nothing changed or kept, the name not printed" || fail "brief dry: rc=$rc $(cat "$T/out")"
brief 0 3 ""; rc=$?; [[ $rc -ne 0 ]] && has "4 row(s), EXPECT_N=3" && unchanged && pass "briefs: a wrong EXPECT_N changes nothing" || fail "brief expect: $(cat "$T/out")"
brief 1 0 "" FAIL_ON=ls; rc=$?; [[ $rc -ne 0 ]] && has "cannot list" && pass "briefs: a listing that fails is not read as none" || fail "brief ls: $(cat "$T/out")"
brief 1 0 "" FAIL_ON=cp; rc=$?; [[ $rc -ne 0 ]] && has "not read whole" && pass "briefs: a download that fails is not read as clean" || fail "brief cp: $(cat "$T/out")"
brief 0 4 "" FAIL_ON=cat; rc=$?; [[ $rc -ne 0 ]] && has "no row changed" && rows | cmp -s - "$T/rows0" && ! grep -q '^rm' "$T/calls" \
  && pass "briefs: a new object that is not proven stored moves no row, deletes nothing" || fail "brief cat: $(cat "$T/out")"
brief 0 4 ""; rc=$?; RUN1="$BD"
[[ $rc -ne 0 ]] && has "3 row(s) moved" && has "SKIPPED $(id cccccccc 4) acked" && pass "briefs: 3 rows moved; the row being placed is named, rc 1" || fail "brief real: rc=$rc $(cat "$T/out")"
[[ "$(q -c "SELECT count(*) FROM fleet_asks WHERE brief_sha = '$W1'")" == 2 && ! -e "$T/bucket/t/t2/files/$S1" ]] && grep -qF "$W1" <(sha256sum "$T/bucket/t/t2/files/$W1") \
  && pass "briefs: both rows name the changed brief, its sha matches its bytes, the old object is gone" || fail "S1: $(rows)"
[[ -e "$T/bucket/t/t2/files/$S3" && -e "$T/bucket/t/t2/files/$S4" && -e "$T/bucket/t/t3/files/$SX" ]] && pass "briefs: an object a placed row or a message names stays, and so does another workspace's" || fail "deleted too much: $(bucket)"
rows | while IFS='|' read -r ask _ sha; do [[ "$sha" == "$GONE" || -n "$(find "$T/bucket" -name "$sha")" ]] || echo "$ask"; done | grep . >/dev/null && fail "a row names a missing object" || pass "briefs: every row still reaches its brief"
[[ "$(stat -c %a "$RUN1/old/$S1")" == 600 ]] && pass "briefs: the old brief is kept, 0600" || fail "no copy"
awk '/^cp/ && del { bad = 1 } /^rm/ { del = 1 } END { exit bad || !del }' "$T/calls" \
  && pass "briefs: every put is before the first delete" || fail "order: $(cat "$T/calls")"
brief 0 0 "$RUN1"; rc=$?
rows | cmp -s - "$T/rows0" && [[ -z "$(comm -23 "$T/bucket0" <(bucket))" ]] && pass "briefs, undo: every row names its old brief again and each is stored" || fail "brief undo: rc=$rc $(cat "$T/out") $(rows | diff "$T/rows0" -)"

done_line

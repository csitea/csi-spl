#!/usr/bin/env bash
# test-pre-push-review-ref.sh (spec 206 F1 row R02, SPL-7831) -- the pre-push
# hook tells the gate which ref it gates: a push of review/* refs only passes
# PRE_PUSH_REF=review (the gate then keeps only its cheap parts and takes no
# gate slot, R01), a push to master passes PRE_PUSH_REF=master and the auto
# tier (resolved to fast on master since SPL-7958; CI runs the full tier),
# anything else passes
# PRE_PUSH_REF=other and the fast tier, as before. SPL_PREPUSH_TIER set by hand
# still wins. The real hook, a STUB gate that records what it got; the stub
# plays the gate's review cut (check-pre-push-auto-tier.tst.sh proves the real
# one): a run that is not ref=review takes a slot.
#   1. review/* only                -> ref=review tier=fast, no slot taken
#      (the RED on master: no ref passed, the review push takes a slot)
#   2. master                       -> ref=master tier=auto, the slot taken
#   3. master + review/* in one push -> master (the strictest ref wins)
#   4. a lane branch                -> ref=other tier=fast (unchanged)
#   5. review/* + a lane branch     -> other: a review cut only when EVERY ref is review/*
#   6. review/* + wip/*             -> review (a wip ref is never gated)
#   7. SPL_PREPUSH_TIER=full        -> tier=full on master and on review/*
#   8. SPL_PREPUSH_OVERRIDE=1 on review/* -> the cheap parts, still ref=review
#   9. SPL_PREPUSH_TIER=fast (or bogus) on master -> tier=auto, one log line:
#      a hand tier may raise a land, never lower it (R7 g-525 W2; RED on
#      525fc7a97b: tier=fast reached the gate)
#  10. bare master/main are master; MASTER, Master, refs/heads/MASTER other
#  11. the REAL gate (its PLAN mode): a hub store change pushed to master ->
#      tier=fast, with SPL_PREPUSH_TIER=fast or none (owner HUM-10 2026-12-14,
#      SPL-7958: a land runs the quick tests, CI the full tier; this case read
#      full under SPL-7831); SPL_PREPUSH_TIER=full -> tier=full
set -uo pipefail
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_QUARANTINE_PATH GIT_COMMON_DIR GIT_PREFIX 2>/dev/null || true
for _v in $(compgen -v); do case "$_v" in SPL_PREPUSH_*|PRE_PUSH_*) unset "$_v" ;; esac; done
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$(cd "$HERE/../hooks" && pwd)/pre-push"

fails=0
pass() { echo "ok   - $1"; }
fail() { echo "FAIL - $1 ${2:+:: $2}"; fails=$((fails + 1)); }
eq()   { [ "$2" = "$3" ] && pass "$1" || fail "$1" "want '$2' got '$3'"; }

export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
ROOT=$(mktemp -d); trap 'rm -rf "$ROOT"' EXIT

REPO="$ROOT/repo"
mkdir -p "$REPO/csi-spl-iac"
cat >"$REPO/csi-spl-iac/run" <<'EOF'
#!/usr/bin/env bash
# stub gate: records the ref, tier and only it got; a run that is not
# ref=review plays a gate-slot take (the real cut: check-pre-push R01)
printf 'ref=%s tier=%s only=%s\n' "${PRE_PUSH_REF:-}" "${PRE_PUSH_TIER:-}" "${PRE_PUSH_ONLY:-}" >>"$SEEN"
[ "${PRE_PUSH_REF:-}" = review ] || echo slot >>"$SEEN.slot"
exit 0
EOF
chmod +x "$REPO/csi-spl-iac/run"
git -C "$REPO" init -q
echo seed >"$REPO/seed"; git -C "$REPO" add -A; git -C "$REPO" commit -qm seed
SHA="$(git -C "$REPO" rev-parse HEAD)"
ZERO=0000000000000000000000000000000000000000

n=0
hook() {  # <ref names, space-separated> [env assignments...] -> SEEN file of this run
  local refs="$1" r lines=""; shift
  n=$((n + 1)); SEEN="$ROOT/seen$n"
  for r in $refs; do lines+="refs/heads/x $SHA refs/heads/$r $ZERO"$'\n'; done
  ( cd "$REPO" && printf '%s' "$lines" | env "$@" SEEN="$SEEN" SPL_PREPUSH_LOG_DIR="$ROOT/log$n" bash "$HOOK" origin file://x >/dev/null 2>&1 )
}
seen() { cat "$SEEN" 2>/dev/null; }
slot() { [ -s "$SEEN.slot" ] && echo taken || echo none; }

# 1
hook review/c-999-r02; eq "1. review/* only -> exit 0" 0 "$?"
eq "1. review/* only -> ref=review tier=fast" "ref=review tier=fast only=" "$(seen)"
eq "1. review/* only -> no gate slot taken" none "$(slot)"

# 2
hook master; eq "2. master -> exit 0" 0 "$?"
eq "2. master -> ref=master tier=auto" "ref=master tier=auto only=" "$(seen)"
eq "2. master -> the land gate takes its slot" taken "$(slot)"

# 3
hook "review/c-999-r02 master"
eq "3. master + review/* -> ref=master tier=auto" "ref=master tier=auto only=" "$(seen)"

# 4
hook lane-c-999
eq "4. a lane branch -> ref=other tier=fast" "ref=other tier=fast only=" "$(seen)"

# 5
hook "review/c-999-r02 lane-c-999"
eq "5. review/* + a lane branch -> ref=other tier=fast" "ref=other tier=fast only=" "$(seen)"
eq "5. review/* + a lane branch -> the slot taken" taken "$(slot)"

# 6
hook "review/c-999-r02 wip/c-999-r02"
eq "6. review/* + wip/* -> ref=review" "ref=review tier=fast only=" "$(seen)"

# 7
hook master SPL_PREPUSH_TIER=full
eq "7. SPL_PREPUSH_TIER=full on master -> tier=full" "ref=master tier=full only=" "$(seen)"
hook review/c-999-r02 SPL_PREPUSH_TIER=full
eq "7. SPL_PREPUSH_TIER=full on review/* -> tier=full, still ref=review" "ref=review tier=full only=" "$(seen)"

# 8
hook review/c-999-r02 SPL_PREPUSH_OVERRIDE=1; eq "8. override on review/* -> exit 0" 0 "$?"
eq "8. override on review/* -> the cheap parts, ref=review" "ref=review tier=fast only=override" "$(seen)"

# 9
hook master SPL_PREPUSH_TIER=fast
eq "9. SPL_PREPUSH_TIER=fast on master -> tier=auto" "ref=master tier=auto only=" "$(seen)"
hook main SPL_PREPUSH_TIER=bogus
eq "9. SPL_PREPUSH_TIER=bogus on main -> tier=auto" "ref=master tier=auto only=" "$(seen)"
n=$((n + 1)); SEEN="$ROOT/seen$n"
err="$( cd "$REPO" && printf 'refs/heads/x %s refs/heads/master %s\n' "$SHA" "$ZERO" \
  | env SPL_PREPUSH_TIER=fast SEEN="$SEEN" SPL_PREPUSH_LOG_DIR="$ROOT/log$n" bash "$HOOK" origin file://x 2>&1 >/dev/null )"
case "$err" in *"SPL_PREPUSH_TIER=fast ignored on a master ref"*) pass "9. the ignored fast is logged" ;; *) fail "9. the ignored fast is not logged" "$err" ;; esac

# 10 -- raw ref names, as a hand-fed line may carry them
raw() {  # <remote ref> [env...]
  local r="$1"; shift; n=$((n + 1)); SEEN="$ROOT/seen$n"
  ( cd "$REPO" && printf 'refs/heads/x %s %s %s\n' "$SHA" "$r" "$ZERO" | env "$@" SEEN="$SEEN" SPL_PREPUSH_LOG_DIR="$ROOT/log$n" bash "$HOOK" origin file://x >/dev/null 2>&1 )
}
for r in master main; do raw "$r"; eq "10. bare $r -> ref=master tier=auto" "ref=master tier=auto only=" "$(seen)"; done
for r in MASTER Master refs/heads/MASTER; do raw "$r"; eq "10. $r -> ref=other tier=fast" "ref=other tier=fast only=" "$(seen)"; done

# 11 -- the real gate's plan: a stub ./run that sources check-pre-push.func.sh
# and prints its PLAN line; the hook's env reaches it unchanged
TOP="$(git -C "$HERE" rev-parse --show-toplevel)"
REPO2="$ROOT/repo2"; mkdir -p "$REPO2/csi-spl-iac" "$REPO2/doc"
cat >"$REPO2/csi-spl-iac/run" <<'EOF'
#!/usr/bin/env bash
do_log() { echo "$*"; }
do_check_dist_hygiene() { return 0; }
export APP_PATH="@REPO2@"
. "@TOP@/csi-spl-iac/src/bash/run/check-pre-push.func.sh"
t="$(PRE_PUSH_PLAN=1 PRE_PUSH_TREE="@REPO2@" PRE_PUSH_BASE=base PRE_PUSH_EXTRA_PATH='' do_check_pre_push 2>&1 \
  | sed -n 's/^PRE_PUSH_PLAN mode=[a-z]* \(tier=[a-z]*\) .*/\1/p')"
echo "ref=${PRE_PUSH_REF:-} $t" >>"$SEEN"
EOF
sed -i "s|@REPO2@|$REPO2|g; s|@TOP@|$TOP|g" "$REPO2/csi-spl-iac/run"
chmod +x "$REPO2/csi-spl-iac/run"
echo seed >"$REPO2/doc/seed.md"
git -C "$REPO2" init -q; git -C "$REPO2" add -A; git -C "$REPO2" commit -qm seed; git -C "$REPO2" branch base
store() {  # <path> [env...] -> SEEN of a master push of one change at <path>
  local f="$1"; shift
  git -C "$REPO2" checkout -q -B "lane$n" base
  mkdir -p "$REPO2/$(dirname "$f")"; echo "x$n" >"$REPO2/$f"; git -C "$REPO2" add -A; git -C "$REPO2" commit -qm "c$n"
  n=$((n + 1)); SEEN="$ROOT/seen$n"
  ( cd "$REPO2" && printf 'refs/heads/x %s refs/heads/master %s\n' "$(git rev-parse HEAD)" "$ZERO" \
    | env "$@" SEEN="$SEEN" XDG_CACHE_HOME="$ROOT/xdg" SPL_PREPUSH_LOG_DIR="$ROOT/log$n" bash "$HOOK" origin file://x >/dev/null 2>&1 )
}
ST="csi-spl-api/src/go/spool-hub-api/internal/store/x.go"
store "$ST" SPL_PREPUSH_TIER=fast
eq "11. real gate: SPL_PREPUSH_TIER=fast + a store change on master -> tier=fast (SPL-7958)" "ref=master tier=fast" "$(seen)"
store "$ST"
eq "11. no hand tier + a store change on master -> tier=fast (SPL-7958)" "ref=master tier=fast" "$(seen)"
store "$ST" SPL_PREPUSH_TIER=full
eq "11. (control) SPL_PREPUSH_TIER=full + a store change on master -> tier=full" "ref=master tier=full" "$(seen)"
store "csi-spl-orc/x.sh" SPL_PREPUSH_TIER=fast
eq "11. (control) SPL_PREPUSH_TIER=fast + an orc-only change on master -> tier=fast" "ref=master tier=fast" "$(seen)"

echo "test-pre-push-review-ref: $fails failure(s)"
[ "$fails" -eq 0 ]

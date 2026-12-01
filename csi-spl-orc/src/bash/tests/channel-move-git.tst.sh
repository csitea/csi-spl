#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spec 167 row B2 - the channel move's git and uncommitted transfer
#   (channel-move-git.inc.sh), on two sandbox boxes: box A's dirs hold the
#   source worktrees, box B's the target clones; the target is asked through
#   a stub ssh (runs the script with B's spool root), and a pack crosses as a
#   tar stream over that stub (the move's transport is row B3's). Cases, each
#   green on the lib and RED on its control (a mutated copy of the lib):
#     C2  a 220 MB checkout whose base the target has: the journal's S3 row
#         says < 1 MB, and the bundle applies (head equal). CONTROL: the base
#         check off (cmg_target_base answers none) ships the tree: > 200 MB.
#     C11 staged, unstaged, staged-then-changed, deleted, added and untracked
#         files (one binary, one in a new dir), an ignored file: the target's
#         `git status -z --porcelain` is byte-equal, the untracked bytes too,
#         the ignored file does not travel. CONTROL: no uncommitted transfer
#         (cmg_apply_work returns at once): the target is clean.
#     C19 a commit after S3 with the porcelain unchanged: the S8 re-check
#         ships one delta bundle, the target head equals the source's, the
#         next re-check says same; a second change refuses (rc 3, no pack).
#         CONTROLS: a snapshot of the porcelain only (the commit stays on the
#         source), and a re-check that ignores the delta mark (a second
#         change ships again instead of refusing).
#     OWN a single `git diff HEAD` patch for staged and unstaged work: C11 is
#         red (the paths arrive, the index state does not).
#     W1  no answer from the target (MOVE_SSH=false, or an ssh that exits 0
#         and says nothing) is rc 3, never "no base"; a target that answers
#         and holds no candidate is rc 0, empty. CONTROL: the answer check
#         off reads a failing ssh as no base.
#   Plus: the candidate commits travel on stdin, never on the ssh command
#   line; a relative pack dir is refused; pack files are 0600 in a 0700 dir;
#   a good apply leaves no *.err; cmg_apply refuses an existing worktree;
#   cmg_apply_delta refuses a target tree that changed after the S3 apply.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
SA="$PROJ_ROOT/src/bash/features/spawn-agents/lib"
LIB="$SA/channel-move-git.inc.sh"
A="$T/a"; B="$T/b"
mkdir -p "$A" "$B/in" "$T/stub" "$T/mut"
# hermetic git: no user or system config, no delta search on the big blobs
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="$T/gitconfig"
git config --file "$GIT_CONFIG_GLOBAL" user.name t
git config --file "$GIT_CONFIG_GLOBAL" user.email t@example.com
git config --file "$GIT_CONFIG_GLOBAL" init.defaultBranch master
git config --file "$GIT_CONFIG_GLOBAL" core.bigFileThreshold 1m
printf '#!/bin/bash\necho "$*" >>%q\nshift\nexec env SPOOL_ROOT=%q bash -c "$*"\n' "$T/ssh-argv.log" "$B" >"$T/stub/ssh-b"
chmod +x "$T/stub/ssh-b"

# lib LIBFILE FUNC ARGS...: one lib call on box A's side (B1's lib first, as
# a caller of this row loads it).
lib() {
  local f="$1"; shift
  env SPOOL_ROOT="${SIDE:-$A}" MOVE_SSH="$T/stub/ssh-b" bash -c '. "$1/channel-move.inc.sh"; . "$2"; shift 2; "$@"' _ "$SA" "$f" "$@"
}
tgt() { SIDE="$B" lib "$@"; }
# ship PACK NAME: the pack to box B as a tar stream over the stub ssh.
ship() { tar -C "$1" -cf - . | "$T/stub/ssh-b" box-b "mkdir -p $B/in/$2 && tar -C $B/in/$2 -xf -"; }
# mutant NAME SED...: a copy of the lib with the sed applied; fails when the
# sed changed nothing (the control would test the lib itself).
mutant() {
  local n="$1"; shift
  sed "$@" "$LIB" >"$T/mut/$n.inc.sh"
  cmp -s "$LIB" "$T/mut/$n.inc.sh" && { fail "mutant $n: the sed changed nothing"; return 1; }
  echo "$T/mut/$n.inc.sh"
}
commit() { git -C "$1" add -A && git -C "$1" commit -q -m "$2"; }

# fixture NAME MB: an upstream with a base commit (MB megabytes of random
# files), box B's clone of it, box A's worktree with one commit on top.
fixture() {
  local n="$1" mb="$2" i
  git init -q "$T/up-$n"
  printf 'a\n' >"$T/up-$n/a.txt"; printf 'b\n' >"$T/up-$n/b.txt"; printf 'c\n' >"$T/up-$n/c.txt"; printf 'd\n' >"$T/up-$n/d.txt"
  printf '*.log\n' >"$T/up-$n/.gitignore"
  for ((i = 1; i <= mb / 20; i++)); do head -c 20M /dev/urandom >"$T/up-$n/blob$i.bin"; done
  commit "$T/up-$n" base
  git clone -q "$T/up-$n" "$B/repo-$n" && git clone -q "$T/up-$n" "$A/wt-$n"
  printf 'work\n' >"$A/wt-$n/work.txt"; commit "$A/wt-$n" work
}

# ---- C2: a bundle on the target's base, not the checkout --------------------------------------
# c2 LIBFILE TAG: prints the journal's S3 bytes; 0 when < 1 MB and applied.
c2() {
  local base bytes p="$A/pack-c2-$2" j="$A/channel-move/m-$2/journal.tsv" start
  start="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  base="$(lib "$1" cmg_target_base box-b "$B/repo-big" "$A/wt-big" origin)"
  lib "$1" cmg_pack "$A/wt-big" "$base" "$p" >/dev/null || { echo "pack failed"; return 1; }
  lib "$1" cmg_journal_pack "$j" "S3:git:$A/wt-big" "$p" "$start"
  bytes="$(awk -F'\t' 'END { print $5 }' "$j")"
  echo "$bytes"
  [ "$bytes" -lt 1000000 ] || return 1
  ship "$p" "c2-$2" && tgt "$1" cmg_apply "$B/in/c2-$2" "$B/repo-big" "$B/wt-c2-$2" "seat-c2-$2" &&
    [ "$(git -C "$B/wt-c2-$2" rev-parse HEAD)" = "$(git -C "$A/wt-big" rev-parse HEAD)" ]
}
fixture big 220
checkout="$(du -sb --exclude=.git "$A/wt-big" | awk '{ print $1 }')"
[ "$checkout" -gt 220000000 ] && pass "C2 fixture: the checkout is $checkout B (> 220 MB) on a base box B has" || fail "C2 fixture: $checkout B"
out="$(c2 "$LIB" lib)"; rc=$?
C2_BYTES="$(sed -n 1p <<<"$out")"
[ "$rc" = 0 ] && pass "C2 the S3 row ships $C2_BYTES B (< 1 MB) and the target worktree is at the source head" || fail "C2: rc $rc $out"
[ "$(stat -c %a "$A/channel-move/m-lib/journal.tsv")" = 600 ] && pass "C2 the journal is 0600" || fail "C2 journal mode $(stat -c %a "$A/channel-move/m-lib/journal.tsv")"
if m="$(mutant c2-no-base-check 's/^cmg_target_base() {.*/&\n  return 0/')"; then
  out="$(c2 "$m" mut)"; rc=$?
  [ "$rc" != 0 ] && [ "$(sed -n 1p <<<"$out")" -gt 200000000 ] &&
    pass "C2 control: the base check off ships $(sed -n 1p <<<"$out") B (> 200 MB): red" || fail "C2 control stayed green: rc $rc $out"
fi
grep -qE '[0-9a-f]{40}' "$T/ssh-argv.log" && fail "the candidate commits were on the ssh command line" ||
  pass "the candidate commits travel on stdin, never on the ssh command line"

# ---- W1: no answer from the target is not "no base" -------------------------------------------
# base_via SSH LIBFILE REPO: cmg_target_base through the ssh command SSH;
# prints "rc=<rc> base=[<base>]".
base_via() {
  local out rc
  out="$(env SPOOL_ROOT="$A" MOVE_SSH="$1" bash -c '. "$1/channel-move.inc.sh"; . "$2"; cmg_target_base box-b "$3" "$4" origin' _ "$SA" "$2" "$3" "$A/wt-big" 2>/dev/null)"; rc=$?
  echo "rc=$rc base=[$out]"
}
r="$(base_via false "$LIB" "$B/repo-big")"
[ "$r" = "rc=3 base=[]" ] && pass "W1 a failing ssh (MOVE_SSH=false) refuses: $r" || fail "W1 failing ssh: $r"
r="$(base_via true "$LIB" "$B/repo-big")"
[ "$r" = "rc=3 base=[]" ] && pass "W1 an ssh that exits 0 and says nothing refuses: $r" || fail "W1 silent ssh: $r"
r="$(base_via "$T/stub/ssh-b" "$LIB" "$B/no-such-repo")"
[ "$r" = "rc=0 base=[]" ] && pass "W1 a target that answers and holds no candidate: $r" || fail "W1 no common commit: $r"
if m="$(mutant w1-no-answer-check 's/^  \[ "\$rc" = 0 \] && \[ "\$(tail -n 1 <<<"\$out")" = CMG_DONE \] ||$/  true ||/')"; then
  r="$(base_via false "$m" "$B/repo-big")"
  [ "$r" = "rc=0 base=[]" ] && pass "W1 control: without the answer check a failing ssh reads as no base: red ($r)" || fail "W1 control stayed green: $r"
fi

# ---- the pack dir: absolute, 0600 files, no *.err left after a good apply ---------------------
out="$(cd "$A" && lib "$LIB" cmg_pack "$A/wt-big" "" pack-rel 2>&1)"; rc=$?
[ "$rc" = 2 ] && [ ! -e "$A/pack-rel" ] && pass "a relative pack dir is refused before anything is written (rc 2)" || fail "relative OUT: rc $rc $out"
bad="$(find "$A/pack-c2-lib" -type f ! -perm 600)"
[ -z "$bad" ] && [ "$(stat -c %a "$A/pack-c2-lib")" = 700 ] && pass "every pack file is 0600 in a 0700 dir" || fail "pack modes: $(stat -c '%a %n' "$A/pack-c2-lib" $bad)"
bad="$(find "$B/in/c2-lib" -name '*.err')"
[ -z "$bad" ] && pass "a good apply leaves no *.err in the pack dir" || fail "left: $bad"
rm -rf "$T/up-big" "$A/wt-big" "$B/repo-big" "$B"/wt-c2-* "$B"/in/c2-* "$A"/pack-c2-*

# ---- C11: uncommitted and untracked work arrives, index state included ---------------------------
# c11 LIBFILE TAG: 0 when the target's porcelain is byte-equal and the
# untracked bytes arrived.
c11() {
  local s="$A/wt-small" p="$A/pack-c11-$2" w="$B/wt-c11-$2" base
  base="$(lib "$1" cmg_target_base box-b "$B/repo-small" "$s" origin)"
  lib "$1" cmg_pack "$s" "$base" "$p" >/dev/null || { echo "pack failed"; return 1; }
  ship "$p" "c11-$2" || return 1
  tgt "$1" cmg_apply "$B/in/c11-$2" "$B/repo-small" "$w" "seat-c11-$2" 2>&1 || echo "apply refused"
  [ -d "$w" ] || return 1
  cmp -s <(git -C "$s" status --porcelain -z) <(git -C "$w" status --porcelain -z) || { echo "porcelain differs:"; git -C "$w" status --porcelain; return 1; }
  cmp -s "$s/u.txt" "$w/u.txt" && cmp -s "$s/new dir/u2.bin" "$w/new dir/u2.bin" || { echo "untracked bytes differ"; return 1; }
  [ ! -e "$w/x.log" ] || { echo "the ignored file travelled"; return 1; }
}
fixture small 0
s="$A/wt-small"
printf 'a2\n' >"$s/a.txt"; git -C "$s" add a.txt                  # M_ staged
printf 'b2\n' >"$s/b.txt"                                         # _M unstaged
printf 'c2\n' >"$s/c.txt"; git -C "$s" add c.txt; printf 'c3\n' >"$s/c.txt"   # MM
rm "$s/d.txt"                                                     # _D
printf 'n\n' >"$s/n.txt"; git -C "$s" add n.txt                   # A_
printf 'draft\n' >"$s/u.txt"; mkdir "$s/new dir"; head -c 4096 /dev/urandom >"$s/new dir/u2.bin"   # ??
printf 'ignored\n' >"$s/x.log"
want="$(git -C "$s" status --porcelain | tr '\n' ' ')"
out="$(c11 "$LIB" lib)" && pass "C11 the target's git status --porcelain equals the source's ($want), untracked bytes equal, the ignored file stays" ||
  fail "C11: $out"
if m="$(mutant c11-no-work 's/^cmg_apply_work() {.*/&\n  return 0/')"; then
  out="$(c11 "$m" mut)" && fail "C11 control stayed green" || pass "C11 control: no uncommitted transfer leaves the target clean: red ($(sed -n 1p <<<"$out"))"
fi
if m="$(mutant own-one-patch -e 's/cmg_diff "\$1" --cached >/cmg_diff "$1" HEAD >/' -e 's/cmg_diff "\$1" >"\$2\/unstaged.patch"/: >"$2\/unstaged.patch"/')"; then
  out="$(c11 "$m" mut2)" && fail "OWN mutation (one git diff HEAD patch) stayed green" ||
    pass "OWN mutation: one git diff HEAD patch for staged and unstaged work turns C11 red ($(sed -n 1p <<<"$out"))"
fi
lib "$LIB" cmg_pack "$s" "" "$A/pack-c11-snap" >/dev/null
printf 'b3\n' >>"$s/b.txt"; printf 'more\n' >>"$s/u.txt"
lib "$LIB" cmg_recheck "$s" "$A/pack-c11-snap" "$A/pack-c11-snap2" >/dev/null; rc=$?
[ "$rc" = 10 ] && pass "a second edit of an already-modified and an untracked file (porcelain unchanged) is a change at the re-check (rc 10)" ||
  fail "re-check missed an edit the porcelain does not show: rc $rc"
out="$(tgt "$LIB" cmg_apply "$B/in/c11-lib" "$B/repo-small" "$B/wt-c11-lib" seat-again 2>&1)"; rc=$?
[ "$rc" = 3 ] && grep -q 'NEW worktree' <<<"$out" && pass "cmg_apply refuses a worktree that exists (rc 3)" || fail "apply existing: rc $rc $out"

# ---- C19: a commit after S3 ships one delta at the S8 re-check ------------------------------------
# c19 LIBFILE TAG: the S3 pack, apply, a commit on the source that leaves the
# porcelain as it was, then the S8 re-check protocol. 0 when the target head
# equals the source's and the next re-check says same.
c19() {
  local s="$A/wt-c19-$2" w="$B/wt-c19-$2" p="$A/pack-c19-$2" rc
  git clone -q "$T/up-small" "$s" && git -C "$s" checkout -q -b "lane-$2"
  printf 'w\n' >"$s/work.txt"; commit "$s" work
  printf 'draft\n' >"$s/u.txt"; printf 'b2\n' >"$s/b.txt"
  lib "$1" cmg_pack "$s" "$(lib "$1" cmg_target_base box-b "$B/repo-small" "$s")" "$p.1" >/dev/null || return 1
  ship "$p.1" "c19-$2.1" && tgt "$1" cmg_apply "$B/in/c19-$2.1" "$B/repo-small" "$w" "seat-c19-$2" || return 1
  printf 'late\n' >"$s/late.txt"; git -C "$s" add late.txt; git -C "$s" commit -q -m late   # a poke woke the seat
  lib "$1" cmg_recheck "$s" "$p.1" "$p.2" >/dev/null; rc=$?
  if [ "$rc" = 10 ]; then
    [ -f "$p.2/repo.bundle" ] || { echo "no delta bundle"; return 1; }
    lib "$1" cmg_journal_pack "$A/channel-move/m-c19-$2/journal.tsv" "S8:delta:$s" "$p.2" "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    ship "$p.2" "c19-$2.2" && tgt "$1" cmg_apply_delta "$B/in/c19-$2.2" "$B/in/c19-$2.1" "$w" || { echo "delta refused"; return 1; }
    [ "$(lib "$1" cmg_recheck "$s" "$p.2" "$p.3")" = same ] || { echo "the re-check after the delta is not same"; return 1; }
  elif [ "$rc" != 0 ]; then echo "recheck rc $rc"; return 1; fi
  [ "$(git -C "$w" rev-parse HEAD)" = "$(git -C "$s" rev-parse HEAD)" ] || { echo "the commit stayed on the source only"; return 1; }
  cmp -s <(git -C "$s" status --porcelain -z) <(git -C "$w" status --porcelain -z) || { echo "porcelain differs after the delta"; return 1; }
}
# c19_second LIBFILE TAG: after c19, a second change. 0 when it is refused.
c19_second() {
  local s="$A/wt-c19-$2" p="$A/pack-c19-$2" rc
  printf 'later\n' >>"$s/late.txt"; git -C "$s" commit -q -am later
  out="$(lib "$1" cmg_recheck "$s" "$p.2" "$p.4" 2>&1)"; rc=$?
  [ "$rc" = 3 ] && grep -q 'switch is refused' <<<"$out" && [ ! -e "$p.4" ] || { echo "rc $rc $out"; return 1; }
}
out="$(c19 "$LIB" lib)" && pass "C19 a commit after S3: one delta bundle at the S8 re-check, target head = source head, next re-check same" || fail "C19: $out"
db="$(awk -F'\t' '$1 ~ /^S8:delta:/ { print $5 }' "$A/channel-move/m-c19-lib/journal.tsv" 2>/dev/null)"
[ -n "$db" ] && [ "$db" -lt 100000 ] && pass "C19 the journal's S8 delta row: $db B" || fail "C19 journal delta row: '$db'"
out="$(c19_second "$LIB" lib)" && pass "C19 a second change after the delta refuses the switch (rc 3, no pack)" || fail "C19 second change: $out"
if m="$(mutant c19-porcelain-only 's/^cmg_snapshot() {.*/&\n  echo "- $(cmg_porcelain "$1" | sha256sum | cut -c1-64)"; return 0/')"; then
  out="$(c19 "$m" mut)" && fail "C19 control (porcelain-only snapshot) stayed green" || pass "C19 control: a porcelain-only snapshot switches with the commit on the source only: red ($out)"
fi
if m="$(mutant c19-no-delta-mark 's/\[ "\$(cmg_meta "\$2" delta)" = 1 \]/false/')"; then
  c19 "$m" mut2 >/dev/null
  out="$(c19_second "$m" mut2)" && fail "C19 control (delta mark ignored) stayed green" || pass "C19 control: a re-check that ignores the delta mark ships again on a second change: red"
fi
out="$(tgt "$LIB" cmg_apply_delta "$B/in/c19-lib.2" "$B/in/c19-lib.2" "$B/wt-c19-lib" 2>&1)"; rc=$?
[ "$rc" = 0 ] && pass "cmg_apply_delta re-applies onto an untouched target tree (rc 0)" || fail "apply_delta untouched: rc $rc $out"
printf 'seat edit\n' >>"$B/wt-c19-lib/u.txt"
out="$(tgt "$LIB" cmg_apply_delta "$B/in/c19-lib.2" "$B/in/c19-lib.2" "$B/wt-c19-lib" 2>&1)"; rc=$?
[ "$rc" = 3 ] && grep -q 'changed since the last pack' <<<"$out" && grep -q 'seat edit' "$B/wt-c19-lib/u.txt" &&
  pass "cmg_apply_delta refuses a target tree the seat changed after the apply (rc 3, its edit kept)" || fail "apply_delta changed tree: rc $rc $out"

echo "C2 measured: the S3 bundle row is $C2_BYTES B for a $checkout B checkout"
[ "$fails" -eq 0 ] && echo "ALL PASS channel-move-git" || { echo "FAILED $fails"; exit 1; }

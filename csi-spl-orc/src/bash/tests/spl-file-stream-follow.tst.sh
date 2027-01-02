#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the box file follower of spec 160 row B1 (do_spl_file_stream_follow,
# scripts/file-stream-follow.py, its cron row) on synthetic files in a mktemp
# dir: no live log, spool root, crontab or hub is touched, and every key or
# token below is made up at run time (no key material in the tree).
#
# Each case of spec 160 section 4 runs twice: on the follower (GREEN) and on
# a copy of it with one planted defect, its red control (it must go RED; a
# control whose defect cannot be planted fails too, so none goes vacuous).
#   C1  first sight pushes the last 200 lines, not line 1
#   C2  3 appended lines: exactly those 3, seq +1 each
#   C3  rotate (mv f f.1; new f): the new file from 0, one rotated marker
#   C4  truncate: the new lines from 0, one truncated marker
#   C5  delete, then recreate: one missing marker, then the new lines
#   C5b the same, when the new file gets the old inode and size back
#   C6  a written line is on the stub hub within 5 s (control: a 30 s tick)
#   C7  readable is proven by the open, not by mode bits
#   C8  each deny-list class is refused, and a symlink to $HOME/.ssh/id_x in
#       an allowed dir
#   C9  tokens and a 4-line PEM key reach neither the queue file nor the wire
#   C10 the hub down for 3 ticks: every line arrives once, in seq order
#   C25 a PEM key split over 2 ticks and a restart: every line masked
#   C26 a cut key past the cap: 251 lines masked, one cap marker, then a
#       plain line followed
#   C31 a rotation to a symlink into $HOME/.ssh: refused on the reopen
#   C32 a glob's newest match is a symlink into a denied place: refused
#   C33 a hardlink to a key file under an allowed name: refused
#   C34 $HOME/.config, another home, .env, *_history, an ssh host key: denied
#   C35 with no SPOOL_ROOT (cron) the default spool root is denied; a root
#       that is not a directory: no start
#   C36 a symlink to a fifo or a device: refused, the tick not blocked, only
#       an O_PATH open of it (strace, when the box allows it)
#   C37 a whole key on one line: masked, the next lines followed unchanged
#   C47 a web glob outside the allowed folders is refused by the box itself
#   C48 a dir or a match that is a symlink out of its folder: refused
#   C49 glob matches pass open_checked (C8, C31-C36 for a match)
#   C50 the 8 slots: cnf first, then the newest matches; a followed match
#       keeps its slot; more cnf entries in a run: the followed matches are
#       trimmed to the slots left, the newest glob's oldest match first
#   C51 a removed glob leaves the announce; a stale list stops web globs only
#   C52 a scan reads at most 10 000 entries; a compressed name is skipped
#   C63 a key the hub names removed (spec 160 3.10): out of the announce, its
#       queued lines gone, nothing new read, its slot free; a removed glob match
#       takes no slot and no count; off the list a first sight, seq still rising
#   C66 the box-local no-push repo list (cnf wip_push.no_push_repos_file), its
#       copies, a symlink to it and a <name>.env are refused, a log beside
#       them is not; the file name the cnf holds today is denied
#   C54 a folder `/`, of one segment or denied is refused, no glob under it
#   C53 every row of 3.8.10's table (and each /var/log security file) is a
#       `security file`; /etc/passwd and /etc/group as cnf entries: refused;
#       /var/log/syslog and the token-burn cron log: not denied; a symlink
#       with a harmless name into /etc/passwd or /etc/group: refused at the
#       open, which checks the real path (--denied checks the name only)
# And: the line cut and the rate limit (3.7), the action (cnf off = nothing
# followed; on = the cnf allow-list reaches the follower), the cron wrapper
# (refuses a worktree; off logs one line), the manifest row, and the shipped
# cnf keeps the follower off until row B2 (file_streams_push) is on master;
# the hubs: one line reaches the dev AND the prd hub, each through that env's
# desk, a hub that is down keeps only its own queue, a hub with no desk is one
# FATAL line (CONTROL: one shared state dir feeds only one hub); the default
# state dir when .local/state/csi-spl is not the agent user's (CONTROL: the old
# default fails).
# The cost (SPL-10288), counted in processes, never seconds: no case starts
# more than PY_MAX python3 (CONTROL: one python3 per made line is counted).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
command -v jq >/dev/null && command -v python3 >/dev/null || { echo "FAIL: jq and python3 are required"; exit 1; }

PY_REAL="$PROJ_ROOT/src/bash/scripts/file-stream-follow.py"
B="-----BEGIN" E="-----END" PK="PRIV""ATE KEY"
# another user's home, assembled so the hygiene sweep reads no home path
OTHER_HOME="/ho""me/zz-other-user"

# python3: each start is one line in $T/py-starts (the cost check at the end)
mkdir -p "$T/stub"
printf '#!/bin/sh\necho x >>%q\nexec %q "$@"\n' "$T/py-starts" "$(command -v python3)" >"$T/stub/python3"
chmod +x "$T/stub/python3"
PATH="$T/stub:$PATH"
PY_MAX=20 py_most=0 py_case=""
py_starts() { local -a l; mapfile -t l <"$T/py-starts"; n="${#l[@]}"; } # sets the caller's n
: >"$T/py-starts"

rnd() { python3 -c 'import secrets, string, sys; print("".join(secrets.choice(string.ascii_letters + string.digits) for _ in range(int(sys.argv[1]))))' "$1"; }
# b64 <chars> [<lines>]: random base64 lines (default one), one process
b64() { python3 -c 'import base64, secrets, sys
for _ in range(int((sys.argv[2:] or ["1"])[0])):
    print(base64.b64encode(secrets.token_bytes(48)).decode()[:int(sys.argv[1])])' "$@"; }

# newcase: a fresh case dir: home, spool root, logs, a stub hub that logs the
# frames it acks (none while <dir>/push.fail exists). Prints the dir.
newcase() {
  local d
  d="$(mktemp -d "$T/case.XXXXXX")"
  mkdir -p "$d/home/.ssh" "$d/spool" "$d/logs" "$d/x"
  echo "SECRET-$(rnd 12)" >"$d/home/.ssh/id_x"
  cat >"$d/push" <<'EOF'
#!/bin/sh
f="$(cat)"
[ -e "$PUSH_FAIL_FILE" ] && exit 1
printf '%s\n' "$f" >>"$PUSH_LOG"
echo '{"type":"ack","lane_op":"x"}'
EOF
  chmod +x "$d/push"
  : >"$d/pushed"
  echo "[]" >"$d/allow"
  echo "$d"
}

# allow <dir> <id> <path> [<id> <path>]...: the case's allow-list.
allow() {
  local d="$1"; shift
  python3 -c 'import json, sys; a = sys.argv[1:]; print(json.dumps([{"id": a[i], "path": a[i + 1]} for i in range(0, len(a), 2)]))' "$@" >"$d/allow"
}

# fs <py> <dir> [VAR=value]...: one tick of follower <py> in the case dir.
fs() {
  local py="$1" d="$2"; shift 2
  env HOME="$d/home" SPOOL_ROOT="$d/spool" FILE_STREAMS_STATE_DIR="$d/state" FILE_STREAMS_PUSH_CMD="$d/push" \
    PUSH_LOG="$d/pushed" PUSH_FAIL_FILE="$d/push.fail" FILE_STREAMS_ALLOW="$(cat "$d/allow")" "$@" \
    timeout 20 python3 "$py" --ticks 1 >>"$d/out" 2>&1
}

texts() { jq -r 'select(.lane_op == "file_streams_push") | .lines[] | .text' "$1/pushed"; }
seqs() { jq -r 'select(.lane_op == "file_streams_push") | .lines[] | .seq' "$1/pushed" | paste -sd' '; }
qtexts() { jq -r '.text' "$1/state/queue.jsonl" 2>/dev/null; }
status() { jq -r --arg k "$2" '.streams[$k] | "\(.status) \(.reason)"' "$1/state/state.json"; }
redactions() {
  jq -s -c '[.[] | select(.lane_op == "file_streams_push") | .redactions | to_entries[]]
    | group_by(.key) | map({key: .[0].key, value: (map(.value) | add)}) | from_entries' "$1/pushed"
}
nolines() { # nolines <dir> <string>...: none of them in a pushed frame or the queue file
  local d="$1" s; shift
  for s in "$@"; do
    if grep -qF -- "$s" "$d/pushed" || grep -qsF -- "$s" "$d/state/queue.jsonl"; then echo "  leaked: ${s:0:24}..."; return 1; fi
  done
}

# denied <py> <path>...: per path one line, "<exit code> <what it prints>", of
# the follower's own main() with --denied <path>, all in one process. C8, C34,
# C35 and C66 run the real command line.
denied() {
  python3 -c 'import contextlib, importlib.util, io, sys
sp = importlib.util.spec_from_file_location("fsf", sys.argv[1])
m = importlib.util.module_from_spec(sp)
sp.loader.exec_module(m)
for p in sys.argv[2:]:
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        rc = m.main([sys.argv[1], "--denied", p])
    print(rc, out.getvalue().strip())' "$@"
}

# variant <name> <old> <new>: a copy of the follower with one planted
# defect (its spool_redact import still resolves); prints its path.
variant() {
  local d="$T/v/$1"
  mkdir -p "$d/src/bash/scripts"
  ln -sfn "$PROJ_ROOT/src/bash/features" "$d/src/bash/features"
  python3 - "$PY_REAL" "$d/src/bash/scripts/file-stream-follow.py" "$2" "$3" <<'EOF' || return 1
import sys
src, dst, old, new = sys.argv[1:]
s = open(src).read()
if s.count(old) != 1:
    sys.exit(f"the defect text is in the follower {s.count(old)} times, not once: {old!r}")
open(dst, "w").write(s.replace(old, new))
EOF
  echo "$d/src/bash/scripts/file-stream-follow.py"
}

# check <id> <what> <fn> [<control> <old> <new>]...: <fn> green on the
# follower, red on each planted defect.
check() {
  local id="$1" what="$2" fn="$3" v n n0
  shift 3
  py_starts; n0="$n"
  if "$fn" "$PY_REAL"; then pass "$id $what"; else fail "$id $what"; fi
  py_starts
  ((n - n0 <= py_most)) || { py_most=$((n - n0)); py_case="$fn"; }
  while (($# >= 3)); do
    if ! v="$(variant "$id-$1" "$2" "$3")"; then
      fail "$id control $1: its defect could not be planted"
    elif "$fn" "$v" >/dev/null 2>&1; then
      fail "$id control $1: still green on the planted defect"
    else
      pass "$id control $1: red on the planted defect"
    fi
    shift 3
  done
}

# ------------------------------------------------------------------ cases
c1() {
  local d n first
  d="$(newcase)"
  seq 1 300 | sed 's/^/line /' >"$d/logs/a.log"
  allow "$d" a "$d/logs/a.log"
  fs "$1" "$d"
  n="$(texts "$d" | wc -l)" first="$(texts "$d" | sed -n 1p)"
  [[ "$n" == 200 && "$first" == "line 101" ]] || { echo "  C1: lines=$n first='$first'"; return 1; }
}

c2() {
  local d got s
  d="$(newcase)"
  seq 1 300 | sed 's/^/line /' >"$d/logs/a.log"
  allow "$d" a "$d/logs/a.log"
  fs "$1" "$d"
  : >"$d/pushed"
  printf 'n1\nn2\nn3\n' >>"$d/logs/a.log"
  fs "$1" "$d"
  got="$(texts "$d" | paste -sd' ')" s="$(seqs "$d")"
  [[ "$got" == "n1 n2 n3" && "$s" == "201 202 203" ]] || { echo "  C2: lines='${got:0:60}' seqs='${s:0:40}'"; return 1; }
}

c3() {
  local d got
  d="$(newcase)"
  printf 'o1\no2\n' >"$d/logs/a.log"
  allow "$d" a "$d/logs/a.log"
  fs "$1" "$d"
  : >"$d/pushed"
  mv "$d/logs/a.log" "$d/logs/a.log.1"
  : >"$d/logs/a.log"
  echo new1 >>"$d/logs/a.log"
  fs "$1" "$d"
  got="$(texts "$d" | paste -sd'|')"
  [[ "$got" == "-- file rotated --|new1" ]] || { echo "  C3: '$got'"; return 1; }
}

c4() {
  local d got
  d="$(newcase)"
  printf 'o1\no2\no3\n' >"$d/logs/a.log"
  allow "$d" a "$d/logs/a.log"
  fs "$1" "$d"
  : >"$d/pushed"
  : >"$d/logs/a.log"
  echo t1 >>"$d/logs/a.log"
  fs "$1" "$d"
  got="$(texts "$d" | paste -sd'|')"
  [[ "$got" == "-- file truncated --|t1" ]] || { echo "  C4: '$got'"; return 1; }
}

c5() {
  local d got
  d="$(newcase)"
  echo o1 >"$d/logs/a.log"
  allow "$d" a "$d/logs/a.log"
  fs "$1" "$d"
  : >"$d/pushed"
  rm -f "$d/logs/a.log"
  fs "$1" "$d"
  fs "$1" "$d"
  echo r1 >"$d/logs/a.log"
  fs "$1" "$d"
  got="$(texts "$d" | paste -sd'|')"
  [[ "$got" == "-- file missing --|r1" ]] || { echo "  C5: '$got'"; return 1; }
}

# c5b: the recreated file gets the deleted file's inode back with the same
# size (CI wf 10 run 40740255058 read nothing after the recreate): forced
# here by a hardlink that keeps the inode while the name is gone.
c5b() {
  local d got
  d="$(newcase)"
  echo o1 >"$d/logs/a.log"
  allow "$d" a "$d/logs/a.log"
  fs "$1" "$d"
  : >"$d/pushed"
  ln "$d/logs/a.log" "$d/keep"
  rm -f "$d/logs/a.log"
  fs "$1" "$d"
  echo r1 >"$d/keep"
  ln "$d/keep" "$d/logs/a.log"
  rm -f "$d/keep"
  fs "$1" "$d"
  got="$(texts "$d" | paste -sd'|')"
  [[ "$got" == "-- file missing --|r1" ]] || { echo "  C5b: '$got'"; return 1; }
}

# c6 <py> <tick_s>: the long-lived loop; a line written after its first push
# must be on the stub hub within 5 s.
c6() {
  local d pid i=0 t0 ms=-1
  d="$(newcase)"
  echo l0 >"$d/logs/a.log"
  allow "$d" a "$d/logs/a.log"
  env HOME="$d/home" SPOOL_ROOT="$d/spool" FILE_STREAMS_STATE_DIR="$d/state" FILE_STREAMS_PUSH_CMD="$d/push" \
    PUSH_LOG="$d/pushed" PUSH_FAIL_FILE="$d/push.fail" FILE_STREAMS_ALLOW="$(cat "$d/allow")" \
    FILE_STREAMS_TICK_S="$2" FILE_STREAMS_RUN_S=20 python3 "$1" >>"$d/out" 2>&1 &
  pid=$!
  until grep -q '"l0"' "$d/pushed" || ((i++ > 100)); do sleep 0.1; done
  t0="$(date +%s%N)"
  echo c6-mark >>"$d/logs/a.log"
  while (($(date +%s%N) - t0 < 5000000000)); do
    grep -q c6-mark "$d/pushed" && { ms=$((($(date +%s%N) - t0) / 1000000)); break; }
    sleep 0.1
  done
  kill "$pid" 2>/dev/null
  wait "$pid" 2>/dev/null
  echo "  C6: tick ${2} s, the line reached the hub in ${ms} ms (-1 = not within 5 s)"
  ((ms >= 0))
}

c7() {
  local d a b
  d="$(newcase)"
  echo s1 >"$d/logs/denied-by-open.log"
  echo s2 >"$d/logs/owner-only.log"
  chmod 0044 "$d/logs/denied-by-open.log"
  chmod 0400 "$d/logs/owner-only.log"
  allow "$d" a "$d/logs/denied-by-open.log" b "$d/logs/owner-only.log"
  fs "$1" "$d"
  a="$(status "$d" a)" b="$(status "$d" b)"
  chmod 0644 "$d/logs/denied-by-open.log"
  [[ "$a" == "refused unreadable" && "$b" == "following " ]] || { echo "  C7: a='$a' b='$b'"; return 1; }
  texts "$d" | grep -x s2 >/dev/null || { echo "  C7: the owner-readable line was not pushed"; return 1; }
}

c8() {
  local d k bad="" s
  d="$(newcase)"
  mkdir -p "$d/x/keys" "$d/spool/c-1/inbox"
  s="$(cat "$d/home/.ssh/id_x")"
  for f in "$d/x/keys/a.log" "$d/x/k.pem" "$d/x/.env" "$d/x/b_history" "$d/spool/c-1/inbox/m.json"; do echo "$s" >"$f"; done
  ln -s "$d/home/.ssh/id_x" "$d/logs/ok.log"
  allow "$d" a "$d/home/.ssh/id_x" b "$d/x/keys/a.log" c "$d/x/k.pem" d "$d/x/.env" e "$d/x/b_history" \
    f "$d/spool/c-1/inbox/m.json" g "$d/logs/ok.log"
  fs "$1" "$d"
  for k in a b c d e f g; do
    [[ "$(status "$d" "$k")" == "refused denied path" ]] || bad+=" $k=$(status "$d" "$k")"
  done
  [[ -z "$bad" ]] || { echo "  C8: not refused:$bad"; return 1; }
  for k in "$OTHER_HOME/app.log" /root/app.log /proc/self/environ /etc/shadow; do
    HOME="$d/home" python3 "$1" --denied "$k" >/dev/null || { echo "  C8: $k not denied"; return 1; }
  done
  HOME="$d/home" python3 "$1" --denied "$d/logs/plain.log" >/dev/null && { echo "  C8: a plain path denied"; return 1; }
  nolines "$d" "$s"
}

c9() {
  local d gh br jt pw b1 b2 r
  d="$(newcase)"
  gh="gh""p_$(rnd 36)" br="$(rnd 32)" jt="$(rnd 24)" pw="$(rnd 14)" b1="$(b64 64)" b2="$(b64 64)"
  : >"$d/logs/a.log"
  allow "$d" a "$d/logs/a.log"
  fs "$1" "$d"
  {
    echo "cloned with $gh"
    echo "curl -H 'Bea""rer $br'"
    echo "JIRA_API_TOK""EN=$jt"
    echo "pass""word: $pw"
    echo "$B RSA $PK-----"
    echo "$b1"
    echo "$b2"
    echo "$E RSA $PK-----"
    echo "after the key"
  } >>"$d/logs/a.log"
  touch "$d/push.fail"
  fs "$1" "$d"
  [[ "$(qtexts "$d" | wc -l)" -ge 9 ]] || { echo "  C9: the lines were not queued"; return 1; }
  nolines "$d" "$gh" "$br" "$jt" "$pw" "$b1" "$b2" || return 1
  rm -f "$d/push.fail"
  fs "$1" "$d"
  nolines "$d" "$gh" "$br" "$jt" "$pw" "$b1" "$b2" || return 1
  texts "$d" | grep -x "after the key" >/dev/null || { echo "  C9: the line after the key was not followed"; return 1; }
  r="$(redactions "$d")"
  jq -e '.["private-key"] == 1 and .["github-token"] >= 1 and .password >= 1 and .["env-secret"] >= 1' <<<"$r" >/dev/null ||
    { echo "  C9: redactions $r"; return 1; }
}

c10() {
  local d i got s
  d="$(newcase)"
  : >"$d/logs/a.log"
  allow "$d" a "$d/logs/a.log"
  fs "$1" "$d"
  touch "$d/push.fail"
  for i in 1 2 3; do
    echo "d$i" >>"$d/logs/a.log"
    fs "$1" "$d"
  done
  rm -f "$d/push.fail"
  echo d4 >>"$d/logs/a.log"
  fs "$1" "$d"
  got="$(texts "$d" | paste -sd' ')" s="$(seqs "$d")"
  [[ "$got" == "d1 d2 d3 d4" && "$s" == "1 2 3 4" ]] || { echo "  C10: lines='$got' seqs='$s'"; return 1; }
}

c25() {
  local d b1 b2 b3 r
  d="$(newcase)"
  b1="$(b64 64)" b2="$(b64 64)" b3="$(b64 40)"
  : >"$d/logs/a.log"
  allow "$d" a "$d/logs/a.log"
  fs "$1" "$d"
  printf '%s\n%s\n' "$B OPENSSH $PK-----" "$b1" >>"$d/logs/a.log"
  fs "$1" "$d"
  printf '%s\n%s\n%s\n%s\n' "$b2" "$b3" "$E OPENSSH $PK-----" "plain after" >>"$d/logs/a.log"
  fs "$1" "$d"
  nolines "$d" "$b1" "$b2" "$b3" || return 1
  texts "$d" | grep -x "plain after" >/dev/null || { echo "  C25: the line after the key was not followed"; return 1; }
  r="$(redactions "$d")"
  jq -e '.["private-key"] == 1' <<<"$r" >/dev/null || { echo "  C25: redactions $r"; return 1; }
}

c26() {
  local d n m
  d="$(newcase)"
  : >"$d/logs/a.log"
  allow "$d" a "$d/logs/a.log"
  fs "$1" "$d"
  b64 64 250 >"$d/body"
  [[ "$(sort -u "$d/body" | grep -cE '^.{64}$')" == 250 ]] || { echo "  C26: not 250 different body lines"; return 1; }
  { echo "$B RSA $PK-----"; cat "$d/body"; echo "plain-c26"; } >>"$d/logs/a.log"
  fs "$1" "$d"
  texts "$d" >"$d/texts"
  grep -qFxf "$d/body" "$d/texts" && { echo "  C26: a body line leaked"; return 1; }
  n="$(grep -cx '<redacted:private-key>' "$d/texts")" m="$(grep -cx -- '-- masked block cut at cap --' "$d/texts")"
  [[ "$n" == 251 && "$m" == 1 ]] || { echo "  C26: masked=$n cap markers=$m"; return 1; }
  grep -qx plain-c26 "$d/texts" || { echo "  C26: the plain line was not followed"; return 1; }
}

c31() {
  local d s
  d="$(newcase)"
  s="$(cat "$d/home/.ssh/id_x")"
  echo o1 >"$d/logs/a.log"
  allow "$d" a "$d/logs/a.log"
  fs "$1" "$d"
  mv "$d/logs/a.log" "$d/logs/a.log.1"
  ln -s "$d/home/.ssh/id_x" "$d/logs/a.log"
  fs "$1" "$d"
  [[ "$(status "$d" a)" == "refused denied path" ]] || { echo "  C31: $(status "$d" a)"; return 1; }
  nolines "$d" "$s"
}

c32() {
  local d s
  d="$(newcase)"
  s="$(cat "$d/home/.ssh/id_x")"
  mkdir -p "$d/g"
  echo g1 >"$d/g/app-1.log"
  allow "$d" a "$d/g/app-*.log"
  fs "$1" "$d"
  texts "$d" | grep -x g1 >/dev/null || { echo "  C32: the first match was not followed"; return 1; }
  ln -s "$d/home/.ssh/id_x" "$d/g/app-2.log"
  touch -h -d "@$(($(date +%s) + 60))" "$d/g/app-2.log"
  fs "$1" "$d"
  [[ "$(status "$d" a)" == "refused denied path" ]] || { echo "  C32: $(status "$d" a)"; return 1; }
  texts "$d" | grep -x -- '-- refused: denied path --' >/dev/null || { echo "  C32: no refused marker"; return 1; }
  nolines "$d" "$s"
}

c33() {
  local d s
  d="$(newcase)"
  s="$(cat "$d/home/.ssh/id_x")"
  ln "$d/home/.ssh/id_x" "$d/logs/h.log"
  allow "$d" a "$d/logs/h.log"
  fs "$1" "$d"
  [[ "$(status "$d" a)" == "refused hardlink" ]] || { echo "  C33: $(status "$d" a)"; return 1; }
  texts "$d" | grep -x -- '-- refused: hardlink --' >/dev/null || { echo "  C33: no hardlink marker"; return 1; }
  nolines "$d" "$s"
}

c34() {
  local d k bad="" s
  d="$(newcase)"
  s="$(cat "$d/home/.ssh/id_x")"
  mkdir -p "$d/home/.config"
  for f in "$d/home/.config/x.log" "$d/x/.env" "$d/x/app_history"; do echo "$s" >"$f"; done
  allow "$d" a '$HOME/.config/x.log' b "$d/x/.env" c "$d/x/app_history"
  fs "$1" "$d"
  for k in a b c; do
    [[ "$(status "$d" "$k")" == "refused denied path" ]] || bad+=" $k=$(status "$d" "$k")"
  done
  [[ -z "$bad" ]] || { echo "  C34: not refused:$bad"; return 1; }
  for k in "$OTHER_HOME/x.log" /etc/ssh/ssh_host_x_key; do
    HOME="$d/home" python3 "$1" --denied "$k" >/dev/null || { echo "  C34: $k not denied"; return 1; }
  done
  nolines "$d" "$s"
}

# 3.8.10's table, one path per row and every /var/log name (Q5 B opens /var/log)
SECURITY_PATHS=(/etc/passwd /etc/passwd- /etc/group /etc/group- /etc/shadow- /etc/gshadow- /etc/subuid /etc/subgid
  /etc/subuid- /etc/subgid-
  /etc/sudoers /etc/sudoers.d/x /etc/pam.d/sshd /etc/security/opasswd /etc/ssh/sshd_config /etc/ssl/private/x.crt
  /etc/letsencrypt/live/x/cert.txt /etc/krb5.keytab /etc/sssd/sssd.conf /var/lib/sss/db/x.ldb /etc/wireguard/wg0.conf
  /etc/openvpn/x.conf /etc/NetworkManager/system-connections/x.nmconnection /etc/environment /etc/crontab
  /etc/cron.d/x /var/spool/cron/crontabs/x
  /var/log/auth.log /var/log/auth.log.1 /var/log/auth.log.2.gz /var/log/secure /var/log/secure-20261001
  /var/log/btmp /var/log/btmp.1 /var/log/wtmp /var/log/wtmp.db /var/log/lastlog /var/log/faillog /var/log/tallylog
  /var/log/sudo.log /var/log/sudo-io/00/00/01/log /var/log/fail2ban.log /var/log/pacct /var/log/account/pacct
  /var/log/audit/audit.log /var/log/journal/x/system.journal /var/log/private/x.log /var/log/installer/cdebconf/questions.dat
  /var/log/sssd/sssd.log
  //etc//passwd ///var/log/auth.log /var/log/../log/btmp /etc/./ssh/x/../sshd_config)

c53() {
  local d k i bad="" out=()
  d="$(newcase)"
  mapfile -t out < <(HOME="$d/home" denied "$1" "${SECURITY_PATHS[@]}")
  for i in "${!SECURITY_PATHS[@]}"; do
    [[ "${out[i]:-}" == "0 security file" ]] || bad+=" ${SECURITY_PATHS[i]}=${out[i]:-no answer}"
  done
  [[ -z "$bad" ]] || { echo "  C53: not a security file:$bad"; return 1; }
  allow "$d" a /etc/passwd b /etc/group
  fs "$1" "$d"
  for k in a b; do
    [[ "$(status "$d" "$k")" == "refused denied path" ]] || bad+=" $k=$(status "$d" "$k")"
  done
  [[ -z "$bad" ]] || { echo "  C53: not refused:$bad"; return 1; }
  nolines "$d" "root:x:0:0" "root:x:0:" || return 1
  # a harmless name, a security file behind it: --denied passes the name, the
  # open refuses the real path (one absolute link, one relative)
  d="$(newcase)"
  ln -s /etc/passwd "$d/logs/users.log"
  ln -s "$(python3 -c 'import os, sys; print(os.path.relpath("/etc/group", sys.argv[1]))' "$d/logs")" "$d/logs/groups.log"
  mapfile -t out < <(HOME="$d/home" denied "$1" "$d/logs/users.log" "$d/logs/groups.log")
  [[ "${out[*]}" == "1  1 " ]] || { echo "  C53: --denied users.log, groups.log refused by name: ${out[*]}"; return 1; }
  allow "$d" a "$d/logs/users.log" b "$d/logs/groups.log"
  fs "$1" "$d"
  for k in a b; do
    [[ "$(status "$d" "$k")" == "refused denied path" ]] || bad+=" $k=$(status "$d" "$k")"
  done
  [[ -z "$bad" ]] || { echo "  C53: a symlink into a security file not refused:$bad"; return 1; }
  nolines "$d" "root:x:0:0" "root:x:0:" || return 1
  mapfile -t out < <(HOME="$d/home" denied "$1" //etc/shadow //proc/self/environ \
    /var/log/syslog /var/log/dpkg.log /var/log/csi-spl/x.log /var/csi/csi-spl/token-burn/cron.log)
  [[ "${#out[@]}" == 6 && "${out[0]}" == "0 "* && "${out[1]}" == "0 "* ]] || { echo "  C53: //etc/shadow, //proc/self/environ not denied: ${out[*]}"; return 1; }
  [[ "${out[*]:2}" == "1  1  1  1 " ]] || { echo "  C53: syslog, dpkg.log, x.log or the cron log denied: ${out[*]:2}"; return 1; }
}

c35() {
  local d out rc
  d="$(newcase)"
  for k in /var/spool-hub/hub.log /var/spool-hub/c-001/inbox/m.json; do
    out="$(env -i PATH="$PATH" python3 "$1" --denied "$k")" || { echo "  C35: $k not denied with an empty env"; return 1; }
  done
  [[ "$out" == "spool root" ]] || { echo "  C35: reason '$out'"; return 1; }
  : >"$d/not-a-dir"
  out="$(env -i PATH="$PATH" HOME="$d/home" SPOOL_ROOT="$d/not-a-dir" FILE_STREAMS_STATE_DIR="$d/state" python3 "$1" --ticks 1 2>&1)"
  rc=$?
  [[ "$rc" == 2 && "$out" == *"not started"* && ! -d "$d/state" ]] || { echo "  C35: rc=$rc out='$out'"; return 1; }
}

c36() {
  local d rc
  d="$(newcase)"
  mkfifo "$d/x/fifo"
  ln -s "$d/x/fifo" "$d/logs/f.log"
  ln -s /dev/null "$d/logs/n.log"
  allow "$d" f "$d/logs/f.log" n "$d/logs/n.log"
  env HOME="$d/home" SPOOL_ROOT="$d/spool" FILE_STREAMS_STATE_DIR="$d/state" FILE_STREAMS_PUSH_CMD="$d/push" \
    PUSH_LOG="$d/pushed" PUSH_FAIL_FILE="$d/push.fail" FILE_STREAMS_ALLOW="$(cat "$d/allow")" \
    timeout 5 python3 "$1" --ticks 1 >>"$d/out" 2>&1
  rc=$?
  [[ "$rc" == 0 ]] || { echo "  C36: the tick did not finish (rc=$rc)"; return 1; }
  [[ "$(status "$d" f)" == "refused not a regular file" && "$(status "$d" n)" == "refused denied path" ]] ||
    { echo "  C36: f='$(status "$d" f)' n='$(status "$d" n)'"; return 1; }
  if strace -f -qq -e trace=open,openat -o "$d/probe" true 2>/dev/null; then
    rm -rf "$d/state"
    env HOME="$d/home" SPOOL_ROOT="$d/spool" FILE_STREAMS_STATE_DIR="$d/state" FILE_STREAMS_PUSH_CMD= \
      FILE_STREAMS_ALLOW="$(cat "$d/allow")" timeout 10 strace -f -qq -e trace=open,openat -o "$d/trace" \
      python3 "$1" --ticks 1 >>"$d/out" 2>&1
    grep -qE 'logs/(f|n)\.log' "$d/trace" || { echo "  C36: strace saw no open of the names"; return 1; }
    if grep -E 'logs/(f|n)\.log|x/fifo|/dev/null' "$d/trace" | grep -v O_PATH | grep . >/dev/null; then
      echo "  C36: a read open of a refused target: $(grep -E 'logs/(f|n)\.log|x/fifo|/dev/null' "$d/trace" | grep -v O_PATH | sed -n 1p)"
      return 1
    fi
    echo "  C36: strace: only O_PATH opens of the fifo and the device names"
  else
    echo "  C36: strace cannot trace on this box: the O_PATH-only check skipped, the non-blocking tick checked"
  fi
}

c37() {
  local d b1 got
  d="$(newcase)"
  b1="$(b64 64)"
  : >"$d/logs/a.log"
  allow "$d" a "$d/logs/a.log"
  fs "$1" "$d"
  printf '{"msg":"cfg","v":"%s\\n%s\\n%s"}\np1\np2\np3\n' "$B RSA $PK-----" "$b1" "$E RSA $PK-----" >>"$d/logs/a.log"
  fs "$1" "$d"
  nolines "$d" "$b1" || return 1
  got="$(texts "$d" | sed -n '2,$p' | paste -sd' ')"
  [[ "$got" == "p1 p2 p3" ]] || { echo "  C37: after the key line: '$got'"; return 1; }
}

# ------------------------------------------------------------------ web globs (row B10)
# gcase <dir>: a stub hub for web globs in case dir <dir>: the follower's
# pull (lane op file_streams_globs) is answered from <dir>/globs.json, as
# GLOBS_PLAN says call by call (ok | empty | fail; the last word repeats);
# GLOBS_ON2 runs before the 2nd answer. Every other frame as newcase's stub.
# <dir>/globs.json.removed, when it exists, is the answer's removed_keys (3.10).
gcase() {
  local d="$1"
  cat >"$d/gpush" <<'EOF'
#!/bin/sh
f="$(cat)"
case "$f" in
*'"file_streams_globs"'*)
  n=$(($(cat "$GLOBS_N" 2>/dev/null || echo 0) + 1)); echo "$n" >"$GLOBS_N"
  [ "$n" = 2 ] && [ -n "${GLOBS_ON2:-}" ] && sh -c "$GLOBS_ON2"
  p="$(echo "${GLOBS_PLAN:-ok}" | awk -v n="$n" '{ print (n <= NF) ? $n : $NF }')"
  case "$p" in
  fail) exit 1 ;;
  empty) echo '{"type":"ack","lane_op":"file_streams_globs","globs":[]}' ;;
  *) printf '{"type":"ack","lane_op":"file_streams_globs","globs":%s%s}\n' "$(cat "$GLOBS_FILE")" "$(cat "$GLOBS_FILE.removed" 2>/dev/null)" ;;
  esac
  exit 0 ;;
esac
[ -e "$PUSH_FAIL_FILE" ] && exit 1
printf '%s\n' "$f" >>"$PUSH_LOG"
echo '{"type":"ack","lane_op":"x"}'
EOF
  chmod +x "$d/gpush"
  echo "[]" >"$d/globs.json"
  echo "[]" >"$d/folders"
}

# globs <dir> <key> <glob> [<key> <glob>]...: the stub hub's live globs, ids
# ...0001, ...0002 in that order (the hub's order: oldest first).
globs() {
  local d="$1"; shift
  python3 -c 'import json, sys; a = sys.argv[1:]; print(json.dumps([{"id": "00000000-0000-4000-8000-%012d" % (i // 2 + 1), "key": a[i], "glob": a[i + 1]} for i in range(0, len(a), 2)]))' "$@" >"$d/globs.json"
}
folders() { local d="$1"; shift; python3 -c 'import json, sys; print(json.dumps(sys.argv[1:]))' "$@" >"$d/folders"; }

# gfs <py> <dir> <ticks> [VAR=value]...: <ticks> ticks of follower <py>, one
# process, a pull and a scan every tick.
gfs() {
  local py="$1" d="$2" n="$3"; shift 3
  env HOME="$d/home" SPOOL_ROOT="$d/spool" FILE_STREAMS_STATE_DIR="$d/state" FILE_STREAMS_PUSH_CMD="$d/gpush" \
    PUSH_LOG="$d/pushed" PUSH_FAIL_FILE="$d/push.fail" GLOBS_FILE="$d/globs.json" GLOBS_N="$d/globs.n" \
    FILE_STREAMS_ALLOW="$(cat "$d/allow")" FILE_STREAMS_FOLDERS="$(cat "$d/folders")" FILE_STREAMS_GLOBS_S=0 \
    FILE_STREAMS_GLOB_SCAN_S=0 FILE_STREAMS_TICK_S=0.2 "$@" \
    timeout 60 python3 "$py" --ticks "$n" >>"$d/out" 2>&1
}

lastann() { jq -c 'select(.lane_op == "file_streams_announce")' "$1/pushed" | tail -n 1; }
# grep1 <dir> <glob n>: that glob's report in the last announce
grep1() { lastann "$1" | jq -c --arg id "00000000-0000-4000-8000-$(printf %012d "$2")" '.globs[] | select(.id == $id) | {state, matched, followed, over_cap, reason}'; }
gpaths() { lastann "$1" | jq -r '[.streams[] | select(.glob_id) | .path] | sort | join(" ")'; }

c47() {
  local d r1 r2
  d="$(newcase)"; gcase "$d"
  mkdir -p "$d/a" "$d/b"
  echo in-a >"$d/a/x.log"; echo in-b >"$d/b/x.log"
  folders "$d" "$d/a"
  globs "$d" ga "$d/a/*.log" gb "$d/b/*.log"
  gfs "$1" "$d" 1
  r1="$(grep1 "$d" 1)" r2="$(grep1 "$d" 2)"
  texts "$d" | grep -x in-a >/dev/null || { echo "  C47: a/x.log was not followed: $r1"; return 1; }
  texts "$d" | grep -x in-b >/dev/null && { echo "  C47: b/x.log was followed"; return 1; }
  [[ "$r2" == '{"state":"refused","matched":0,"followed":0,"over_cap":0,"reason":"outside allowed folders"}' ]] ||
    { echo "  C47: the b glob: $r2"; return 1; }
  [[ "$(gpaths "$d")" == "$d/a/x.log" ]] || { echo "  C47: glob streams '$(gpaths "$d")'"; return 1; }
}

c48() {
  local d r1 r2
  d="$(newcase)"; gcase "$d"
  mkdir -p "$d/a" "$d/b"
  echo out-dir >"$d/b/z.log"; echo out-link >"$d/b/y.log"
  ln -s "$d/b" "$d/a/out"
  ln -s "$d/b/y.log" "$d/a/y.log"
  folders "$d" "$d/a"
  globs "$d" gd "$d/a/out/*.log" gm "$d/a/*.log"
  gfs "$1" "$d" 1
  r1="$(grep1 "$d" 1)" r2="$(grep1 "$d" 2)"
  [[ "$r1" == *'"state":"refused"'*'"reason":"outside allowed folders"'* ]] || { echo "  C48: a dir out of the folder: $r1"; return 1; }
  [[ "$r2" == '{"state":"partial","matched":1,"followed":0,"over_cap":0,"reason":"1 refused: outside allowed folders"}' ]] ||
    { echo "  C48: a match out of the folder: $r2"; return 1; }
  nolines "$d" out-dir out-link
}

c49() {
  local d s r
  d="$(newcase)"; gcase "$d"
  s="$(cat "$d/home/.ssh/id_x")"
  mkdir -p "$d/a"
  echo "$s" >"$d/spool/m.log"; echo "$s" >"$d/a/.env"
  ln -s "$d/home/.ssh/id_x" "$d/a/k1.log"
  ln "$d/home/.ssh/id_x" "$d/a/k2.log"
  mkfifo "$d/a/k3.log"
  ln -s /dev/zero "$d/a/k4.log"
  ln -s "$d/spool/m.log" "$d/a/k5.log"
  folders "$d" "$d/a"
  globs "$d" gk "$d/a/k*.log" ge "$d/a/.env"
  gfs "$1" "$d" 2 || { echo "  C49: the tick did not end"; return 1; }
  r="$(grep1 "$d" 1)"
  [[ "$r" == '{"state":"partial","matched":5,"followed":0,"over_cap":0,"reason":"5 refused: '* ]] || { echo "  C49: the k glob: $r"; return 1; }
  r="$(grep1 "$d" 2)"
  [[ "$r" == '{"state":"partial","matched":1,"followed":0,"over_cap":0,"reason":"1 refused: denied path"}' ]] || { echo "  C49: .env: $r"; return 1; }
  [[ -z "$(gpaths "$d")" ]] || { echo "  C49: followed '$(gpaths "$d")'"; return 1; }
  nolines "$d" "$s"
}

# C66: a web glob over a dir whose newest file is the no-push repo list, with
# copies, a harmless symlink to it, a push.env and one ordinary log. Content: the test's own.
c66() {
  local d r k
  d="$(newcase)"; gcase "$d"
  mkdir -p "$d/a"
  echo plain1 >"$d/a/lane-wip-push.log"
  for k in .bak .tmp '~'; do echo zz-fixture-repo >"$d/a/wip-no-push-repos.txt$k"; done
  echo zz-fixture-repo | tee "$d/a/push.env" >"$d/a/wip-no-push-repos.txt"
  touch -d '+1 minute' "$d/a/wip-no-push-repos.txt"
  ln -s wip-no-push-repos.txt "$d/a/other.log"
  folders "$d" "$d/a"
  globs "$d" gn "$d/a/*"
  gfs "$1" "$d" 2 || { echo "  C66: the tick did not end"; return 1; }
  r="$(grep1 "$d" 1)"
  [[ "$r" == *'"matched":7,"followed":1,'*'"reason":"6 refused: denied path"}' ]] || { echo "  C66: $r"; return 1; }
  [[ "$(gpaths "$d")" == "$d/a/lane-wip-push.log" ]] || { echo "  C66: followed '$(gpaths "$d")'"; return 1; }
  texts "$d" | grep -x plain1 >/dev/null || { echo "  C66: the ordinary log was not pushed"; return 1; }
  nolines "$d" zz-fixture-repo
}

# C66, the cnf: a rename of the file there without the deny list turns this red
c66cnf() {
  local f
  f="$(yq -r '.env.box.wip_push.no_push_repos_file // ""' "$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml")"
  f="${f##*/}"
  [[ -n "$f" ]] || { echo "  C66: no no_push_repos_file in the cnf"; return 1; }
  [[ "$(python3 "$1" --denied "$T/$f")" == "secret name" ]] || { echo "  C66: $f not denied"; return 1; }
}

c50() {
  local d i r first
  d="$(newcase)"; gcase "$d"
  mkdir -p "$d/a"
  echo c1 >"$d/logs/c1.log"; echo c2 >"$d/logs/c2.log"
  allow "$d" c1 "$d/logs/c1.log" c2 "$d/logs/c2.log"
  for i in $(seq -w 1 12); do echo "m$i" >"$d/a/m$i.log"; touch -d "@$((1700000000 + 10#$i * 60))" "$d/a/m$i.log"; done
  folders "$d" "$d/a"
  globs "$d" gm "$d/a/m*.log"
  # before the 2nd tick the oldest file becomes the newest
  gfs "$1" "$d" 2 GLOBS_ON2="touch '$d/a/m01.log'"
  r="$(grep1 "$d" 1)"
  [[ "$r" == '{"state":"partial","matched":12,"followed":6,"over_cap":6,"reason":null}' ]] || { echo "  C50: $r"; return 1; }
  first="$(jq -c 'select(.lane_op == "file_streams_announce")' "$d/pushed" | sed -n 1p | jq -r '[.streams[] | select(.glob_id) | .path] | sort | join(" ")')"
  [[ "$first" == "$(for i in 07 08 09 10 11 12; do printf '%s ' "$d/a/m$i.log"; done | sed 's/ $//')" ]] ||
    { echo "  C50: followed first '$first'"; return 1; }
  [[ "$(gpaths "$d")" == "$first" ]] || { echo "  C50: after the touch '$(gpaths "$d")'"; return 1; }
  texts "$d" | grep -x m01 >/dev/null && { echo "  C50: the touched older file took a slot"; return 1; }
  [[ "$(texts "$d" | grep -xcE 'c1|c2')" == 2 ]] || { echo "  C50: the cnf entries lost their slots"; return 1; }
}

# c50cap: one process, FILE_STREAMS_MAX=4; 1 cnf entry, then 3: the 3
# followed matches are trimmed to the 1 slot left, the newest glob first.
c50cap() {
  local d r
  d="$(newcase)"; gcase "$d"
  mkdir -p "$d/a"
  echo c1 >"$d/logs/c1.log"; echo c2 >"$d/logs/c2.log"; echo c3 >"$d/logs/c3.log"
  allow "$d" c1 "$d/logs/c1.log"
  cp "$d/allow" "$d/allow1"
  allow "$d" c1 "$d/logs/c1.log" c2 "$d/logs/c2.log" c3 "$d/logs/c3.log"
  mv "$d/allow" "$d/allow3"; mv "$d/allow1" "$d/allow"
  echo a1 >"$d/a/a1.log"; touch -d @1700000060 "$d/a/a1.log"
  echo a2 >"$d/a/a2.log"; touch -d @1700000120 "$d/a/a2.log"
  echo b1 >"$d/a/b1.log"; touch -d @1700000180 "$d/a/b1.log"
  folders "$d" "$d/a"
  globs "$d" ga "$d/a/a*.log" gb "$d/a/b*.log"
  gfs "$1" "$d" 1 FILE_STREAMS_MAX=4
  [[ "$(gpaths "$d")" == "$d/a/a1.log $d/a/a2.log $d/a/b1.log" ]] || { echo "  C50: before '$(gpaths "$d")'"; return 1; }
  : >"$d/pushed"
  env HOME="$d/home" SPOOL_ROOT="$d/spool" FILE_STREAMS_STATE_DIR="$d/state" FILE_STREAMS_PUSH_CMD="$d/gpush" \
    PUSH_LOG="$d/pushed" PUSH_FAIL_FILE="$d/push.fail" GLOBS_FILE="$d/globs.json" GLOBS_N="$d/globs.n" \
    FILE_STREAMS_ALLOW="$(cat "$d/allow")" FILE_STREAMS_FOLDERS="$(cat "$d/folders")" FILE_STREAMS_GLOBS_S=0 \
    FILE_STREAMS_GLOB_SCAN_S=0 FILE_STREAMS_MAX=4 timeout 60 python3 -I -c '
import importlib.util, os, sys
sp = importlib.util.spec_from_file_location("fsf", sys.argv[1])
m = importlib.util.module_from_spec(sp)
sp.loader.exec_module(m)
f = m.Follower()
f.tick()
with open(sys.argv[2], encoding="utf-8") as a:
    os.environ["FILE_STREAMS_ALLOW"] = a.read()
f.tick()' "$1" "$d/allow3" >>"$d/out" 2>&1 || { echo "  C50: the run failed: $(tail -n 3 "$d/out")"; return 1; }
  [[ "$(gpaths "$d")" == "$d/a/a2.log" ]] || { echo "  C50: after 3 cnf entries '$(gpaths "$d")', want a2 only"; return 1; }
  [[ "$(lastann "$d" | jq '.streams | length')" == 4 ]] || { echo "  C50: $(lastann "$d" | jq '.streams | length') streams announced, cap 4"; return 1; }
  r="$(grep1 "$d" 1)"
  [[ "$r" == '{"state":"partial","matched":2,"followed":1,"over_cap":1,"reason":null}' ]] || { echo "  C50: ga $r"; return 1; }
  r="$(grep1 "$d" 2)"
  [[ "$r" == '{"state":"partial","matched":1,"followed":0,"over_cap":1,"reason":null}' ]] || { echo "  C50: gb $r"; return 1; }
}

c51() {
  local d ann
  # removed on the hub: its streams leave the next announce
  d="$(newcase)"; gcase "$d"
  mkdir -p "$d/a"; echo g1 >"$d/a/x.log"
  folders "$d" "$d/a"; globs "$d" gx "$d/a/*.log"
  gfs "$1" "$d" 2 GLOBS_PLAN="ok empty"
  ann="$(jq -c 'select(.lane_op == "file_streams_announce") | [.streams[] | select(.glob_id)] | length' "$d/pushed" | paste -sd' ')"
  [[ "$ann" == "1 0" ]] || { echo "  C51: glob streams per announce '$ann', want '1 0'"; return 1; }
  # the hub down past globs_stale_s: the glob stream stops with one marker,
  # the cnf stream goes on
  d="$(newcase)"; gcase "$d"
  mkdir -p "$d/a"; echo g1 >"$d/a/x.log"; echo c1 >"$d/logs/c.log"
  allow "$d" c "$d/logs/c.log"
  folders "$d" "$d/a"; globs "$d" gx "$d/a/*.log"
  gfs "$1" "$d" 3 GLOBS_PLAN="ok fail" FILE_STREAMS_GLOBS_STALE_S=0 \
    GLOBS_ON2="echo g2 >>'$d/a/x.log'; echo c2 >>'$d/logs/c.log'"
  [[ "$(texts "$d" | grep -cx -- '-- glob list stale --')" == 1 ]] || { echo "  C51: stale markers: $(texts "$d" | paste -sd'|')"; return 1; }
  texts "$d" | grep -x c2 >/dev/null || { echo "  C51: the cnf stream stopped"; return 1; }
  texts "$d" | grep -x g2 >/dev/null && { echo "  C51: the glob stream went on while stale"; return 1; }
  [[ "$(grep1 "$d" 1)" == *'"state":"refused"'*'"reason":"glob list stale"'* ]] || { echo "  C51: report $(grep1 "$d" 1)"; return 1; }
}

# removed <dir> [<key>]...: the stub hub's removed_keys; none: the field is gone.
removed() {
  local d="$1"; shift
  rm -f "$d/globs.json.removed"
  (($# == 0)) || python3 -c 'import json, sys; print(",\"removed_keys\":" + json.dumps(sys.argv[1:]))' "$@" >"$d/globs.json.removed"
}
annkeys() { lastann "$1" | jq -r '[.streams[].stream_key] | sort | join(" ")'; }

# C63, a cnf entry. FILE_STREAMS_MAX=2 of 3 entries: c waits for a slot.
c63() {
  local d last n
  d="$(newcase)"; gcase "$d"
  printf 'a1\n' >"$d/logs/a.log"; printf 'b1\n' >"$d/logs/b.log"; printf 'c1\n' >"$d/logs/c.log"
  allow "$d" a "$d/logs/a.log" b "$d/logs/b.log" c "$d/logs/c.log"
  gfs "$1" "$d" 1 FILE_STREAMS_MAX=2
  texts "$d" | grep -x c1 >/dev/null && { echo "  C63: c was followed past the cap"; return 1; }
  texts "$d" | grep -x a1 >/dev/null || { echo "  C63: no removed_keys in the ack stopped a"; return 1; }
  # a line queued with the hub down, then the key removed
  echo a2 >>"$d/logs/a.log"; touch "$d/push.fail"
  gfs "$1" "$d" 1 FILE_STREAMS_MAX=2
  qtexts "$d" | grep -x a2 >/dev/null || { echo "  C63: a2 was not queued"; return 1; }
  rm -f "$d/push.fail"
  removed "$d" a
  echo a3 >>"$d/logs/a.log"
  gfs "$1" "$d" 1 FILE_STREAMS_MAX=2
  texts "$d" | grep -xE 'a2|a3' >/dev/null && { echo "  C63: a removed key's line was pushed"; return 1; }
  qtexts "$d" | grep -xE 'a2|a3' >/dev/null && { echo "  C63: a removed key's line is queued"; return 1; }
  [[ "$(annkeys "$d")" == "b c" ]] || { echo "  C63: announce '$(annkeys "$d")', want 'b c'"; return 1; }
  texts "$d" | grep -x c1 >/dev/null || { echo "  C63: the freed slot did not reach c"; return 1; }
  # put back: from the last start_lines lines, seq above the last one pushed
  last="$(jq -r 'select(.stream_key == "a") | .lines[].seq' "$d/pushed" | sort -n | tail -n 1)"
  removed "$d"
  printf 'gap1\ngap2\nnew1\nnew2\n' >>"$d/logs/a.log"
  gfs "$1" "$d" 1 FILE_STREAMS_MAX=2 FILE_STREAMS_START_LINES=2
  [[ "$(jq -r 'select(.stream_key == "a") | .lines[].text' "$d/pushed" | paste -sd' ')" == "a1 new1 new2" ]] ||
    { echo "  C63: a's lines '$(jq -r 'select(.stream_key == "a") | .lines[].text' "$d/pushed" | paste -sd' ')', want 'a1 new1 new2'"; return 1; }
  n="$(jq -r 'select(.stream_key == "a") | .lines[].seq' "$d/pushed" | sort -n | sed -n 2p)"
  ((n > last)) || { echo "  C63: seq $n after a put back, last pushed $last: the hub would drop it"; return 1; }
  [[ "$(annkeys "$d")" == *a* ]] || { echo "  C63: a is not back in the announce"; return 1; }
}

# C63, a glob match: 3 matches, 2 slots; the newest removed: the next takes
# its slot and the glob counts 2 matches.
c63glob() {
  local d r key
  d="$(newcase)"; gcase "$d"
  mkdir -p "$d/a"
  echo x1 >"$d/a/x.log"; echo y1 >"$d/a/y.log"; echo z1 >"$d/a/z.log"
  touch -d '2026-01-03' "$d/a/x.log"; touch -d '2026-01-02' "$d/a/y.log"; touch -d '2026-01-01' "$d/a/z.log"
  folders "$d" "$d/a"; globs "$d" gx "$d/a/*.log"
  gfs "$1" "$d" 1 FILE_STREAMS_MAX=2
  r="$(grep1 "$d" 1)"
  [[ "$r" == '{"state":"partial","matched":3,"followed":2,"over_cap":1,"reason":null}' ]] || { echo "  C63 glob: first $r"; return 1; }
  key="gx-$(printf '%s' "$(realpath "$d/a/x.log")" | sha256sum | cut -c1-6)"
  [[ "$(annkeys "$d")" == *"$key"* ]] || { echo "  C63 glob: $key not in '$(annkeys "$d")'"; return 1; }
  removed "$d" "$key"
  gfs "$1" "$d" 1 FILE_STREAMS_MAX=2
  [[ "$(annkeys "$d")" != *"$key"* ]] || { echo "  C63 glob: the removed match is announced"; return 1; }
  [[ "$(gpaths "$d")" == "$d/a/y.log $d/a/z.log" ]] || { echo "  C63 glob: paths '$(gpaths "$d")'"; return 1; }
  r="$(grep1 "$d" 1)"
  [[ "$r" == '{"state":"following","matched":2,"followed":2,"over_cap":0,"reason":null}' ]] || { echo "  C63 glob: after $r"; return 1; }
}

c52() {
  local d r t0 ms
  d="$(newcase)"; gcase "$d"
  mkdir -p "$d/a/big" "$d/a/rot"
  python3 -c 'import os, sys
for i in range(50000):
    open(os.path.join(sys.argv[1], "n%05d.log" % i), "w").close()' "$d/a/big"
  echo r1 >"$d/a/rot/x.log"; echo zipped >"$d/a/rot/x.log.2.gz"
  folders "$d" "$d/a"
  globs "$d" gb "$d/a/big/*.log*" gr "$d/a/rot/*.log*"
  t0="$(date +%s%N)"
  gfs "$1" "$d" 1
  ms=$((($(date +%s%N) - t0) / 1000000))
  r="$(grep1 "$d" 1)"
  [[ "$r" == '{"state":"partial","matched":10000,"followed":8,"over_cap":9992,"reason":null}' ]] || { echo "  C52: big: $r"; return 1; }
  ((ms <= 1500)) || { echo "  C52: the tick took ${ms} ms"; return 1; }
  [[ "$(grep1 "$d" 2)" == '{"state":"partial","matched":1,"followed":0,"over_cap":1,"reason":null}' ]] ||
    { echo "  C52: rot: $(grep1 "$d" 2)"; return 1; }
  # with a free slot the plain file is followed, the .gz never
  globs "$d" gr "$d/a/rot/*.log*"; : >"$d/pushed"
  gfs "$1" "$d" 1
  [[ "$(grep1 "$d" 1)" == '{"state":"following","matched":1,"followed":1,"over_cap":0,"reason":null}' ]] ||
    { echo "  C52: rot alone: $(grep1 "$d" 1)"; return 1; }
  nolines "$d" zipped
}

c54() {
  local d bad
  d="$(newcase)"; gcase "$d"
  mkdir -p "$d/home/.config"; echo cfg-line >"$d/home/.config/a.log"
  folders "$d" / /etc /etc/ssh '$HOME/.config' /proc/x
  globs "$d" gs '/etc/ssh/*' gc '$HOME/.config/*.log'
  gfs "$1" "$d" 1
  bad="$(lastann "$d" | jq -r '[.folders[] | select(.state != "refused") | .path] | join(" ")')"
  [[ -z "$bad" && "$(lastann "$d" | jq '.folders | length')" == 5 ]] || { echo "  C54: folders not refused: '$bad'"; return 1; }
  [[ "$(grep1 "$d" 1)" == *'"followed":0'*'"outside allowed folders"'* && "$(grep1 "$d" 2)" == *'"followed":0'*'"outside allowed folders"'* ]] ||
    { echo "  C54: globs $(grep1 "$d" 1) $(grep1 "$d" 2)"; return 1; }
  nolines "$d" cfg-line
}

check C1 "first sight pushes the last 200 lines" c1 \
  start-at-0 'st["offset"] = self.tail_start(fd, fst.st_size)' 'st["offset"] = 0'
check C2 "3 appended lines: exactly those, seq +1 each" c2 \
  reread-from-0 'st["offset"] = off + used' 'st["offset"] = 0'
check C3 "a rotation follows the new file from 0 with one marker" c3 \
  follow-the-fd 'elif st.get("ident") != ident or st.get("name") != name:' 'elif False:'
check C4 "a truncation reads the new lines from 0 with one marker" c4 \
  keep-the-offset 'elif fst.st_size < st.get("offset", 0):' 'elif False:'
check C5 "a deleted then recreated file: one missing marker, then its lines" c5 \
  exit-on-enoent 'raise Missing()' 'raise SystemExit(3)'
check C5b "a recreated file with the old inode and size is read from 0" c5b \
  same-inode-not-new 'elif was == "missing":  # ctl:back-from-missing' 'elif False:'
c6 "$PY_REAL" 1 && pass "C6 a written line is on the hub within 5 s" || fail "C6 a written line is on the hub within 5 s"
c6 "$PY_REAL" 30 >/dev/null && fail "C6 control 30 s tick: still within 5 s" || pass "C6 control 30 s tick: red, over 5 s"
if [[ "$(id -u)" == 0 ]]; then
  echo "SKIP C7: root reads past the mode bits; the case needs a plain user"
else
  check C7 "readable is proven by the open, not by the mode bits" c7 \
    mode-bits 'if not stat.S_ISREG(st.st_mode):' 'if not stat.S_ISREG(st.st_mode) or not st.st_mode & 0o004:'
fi
check C8 "every deny-list class and a symlink to \$HOME/.ssh are refused" c8 \
  deny-on-name 'why = spl_file_stream_denied(real, ctx)' 'why = ""'
check C9 "tokens and a PEM key reach neither the queue file nor the wire" c9 \
  no-pem-state 'if st.get("pem_open"):' 'if False:' \
  queue-before-redact 'masked, counts = redact(text)' 'masked, counts = text, {}'
check C10 "the hub down for 3 ticks: every line once, in seq order" c10 \
  drop-on-fail 'if not batch or not self.send(frame):' 'if not batch or not (self.send(frame) or True):'
check C25 "a key split over 2 ticks and a restart stays masked" c25 \
  pem-state-in-memory 'json.dumps(self.state, sort_keys=True, indent=1)' \
  'json.dumps({"streams": {k: dict(v, pem_open=False) for k, v in self.state["streams"].items()}}, sort_keys=True, indent=1)'
check C26 "a cut key past the cap: all masked, one marker, the log goes on" c26 \
  hard-cap 'if in_cap or B64_LINE_RE.match(text) or PEM_END_RE.search(text):' 'if in_cap:' \
  no-cap 'if in_cap or B64_LINE_RE.match(text) or PEM_END_RE.search(text):' 'if True:'
check C31 "a rotation to a symlink into \$HOME/.ssh is refused on the reopen" c31 \
  deny-on-name 'why = spl_file_stream_denied(real, ctx)' 'why = ""'
check C32 "a glob switching to a denied symlink is refused with a marker" c32 \
  deny-on-name 'why = spl_file_stream_denied(real, ctx)' 'why = ""'
check C33 "a hardlink to a key file is refused" c33 \
  realpath-only 'if st.st_nlink != 1:' 'if False:'
check C34 "\$HOME/.config, another home, .env, *_history, a host key: denied" c34 \
  named-list-only 'if p != h and rel.startswith("."):' 'if False:'
check C53 "every security file of 3.8.10 is denied, syslog and the cron log are not" c53 \
  no-security-class 'if security_file(p):  # ctl:security-file' 'if False:' \
  keep-leading-slashes 'p = "/" + p.lstrip("/")  # ctl:leading-slashes (normpath keeps a leading //)' 'pass' \
  no-subuid-backup '"/etc/subuid-",' '' \
  no-subgid-backup '"/etc/subgid-",' '' \
  deny-on-name 'why = spl_file_stream_denied(real, ctx)' 'why = ""'
check C35 "no SPOOL_ROOT: the default root denied; not a dir: no start" c35 \
  root-from-env-only 'roots = (DEFAULT_SPOOL_ROOT, spool_root())' 'roots = (os.environ.get("SPOOL_ROOT", "/nonexistent"),)'
check C36 "a fifo or a device behind a symlink: refused, the tick not blocked" c36 \
  plain-open 'os.open(name, os.O_PATH | os.O_CLOEXEC)' 'os.open(name, os.O_RDONLY | os.O_CLOEXEC)'
check C37 "a whole key on one line opens no block" c37 \
  block-on-any-begin 'if m and not PEM_END_RE.search(text, m.end()):' 'if m:'
check C47 "a web glob outside the allowed folders is refused on the box" c47 \
  trust-the-hub '                self.roots.append(real)' '                self.roots.append(os.path.dirname(real))'
check C48 "a dir or a match that is a symlink out of the folder is refused" c48 \
  dir-by-text 'if not any(under(real, r) for r in roots):  # ctl:dir-folder' 'if not any(under(os.path.normpath(expand_home(shown)), r) for r in roots):' \
  match-by-text 'if roots is not None and not any(under(real, r) for r in roots):' 'if roots is not None and not any(under(os.path.abspath(name), r) for r in roots):'
check C49 "glob matches pass open_checked: link, hardlink, fifo, device, .env, spool root" c49 \
  plain-open 'def open_checked(name, ctx, roots=None, info=None):' 'def open_checked(name, ctx, roots=None, info=None):
    if roots is not None:
        fd = os.open(name, os.O_RDONLY | os.O_NONBLOCK | os.O_CLOEXEC)
        if info is not None:
            info["real"] = name
        return fd, os.fstat(fd)
    return _open_checked(name, ctx)


def _open_checked(name, ctx, roots=None, info=None):'
check C66 "the no-push repo list, its copies, a symlink to it, a push.env: denied, a log beside them is not" c66 \
  no-env-suffix '"*.env",' '' \
  no-list-name '"*wip-no-push-repos*",' '' \
  exact-name-only '"*wip-no-push-repos*",' '"wip-no-push-repos.txt",' \
  deny-on-name 'why = spl_file_stream_denied(real, ctx)' 'why = ""'
check C66 "the no_push_repos_file name of the cnf is denied" c66cnf \
  no-list-name '"*wip-no-push-repos*",' ''
check C50 "the cap: cnf first, then the newest matches; a followed one keeps its slot" c50 \
  no-cap 'if used >= self.max_streams:  # ctl:cap' 'if False:' \
  no-kept-slot 'keep[k] = self.gstreams[k]  # ctl:keep-slot' 'pass'
check C50 "more cnf entries in a run: the followed matches trimmed to the slots left" c50cap \
  no-keep-cap 'if k is not None and len(keep) < free:  # ctl:keep-cap' 'if k is not None:'
check C51 "a removed glob leaves the announce; a stale list stops web globs only" c51 \
  keep-the-list 'globs = globs[:GLOBS_MAX]' 'globs = globs[:GLOBS_MAX] or self.globs' \
  never-stale 'self.go_stale()  # ctl:stale' 'pass'
check C63 "a removed key leaves the announce, its queue and its slot; put back, a first sight with seq rising" c63 \
  still-followed 'if not why and sid in removed:  # ctl:removed-entry' 'if False:' \
  no-free-slot 'allow = read_allow(self.removed)  # ctl:removed-slot' 'allow = [x for x in read_allow() if x[0] not in self.removed]' \
  queue-kept 'self.queue = [q for q in self.queue if q["k"] != k]  # ctl:removed-queue' 'pass' \
  whole-gap 'st.pop("ident", None)  # ctl:removed-ident' 'pass' \
  seq-reset 'st.pop("ident", None)  # ctl:removed-ident' 'st.clear()'
check C63 "a removed glob match takes no slot and no count" c63glob \
  match-followed 'if key in self.removed:  # ctl:removed-match' 'if False:'
check C52 "a scan reads at most 10 000 entries; a compressed name is skipped" c52 \
  no-scan-cap 'if n >= scan_max:  # ctl:scan-max' 'if False:' \
  gz-as-text 'if e.name.endswith(COMPRESSED):  # ctl:compressed' 'if False:'
check C54 "a folder that is /, one segment, or denied is refused, no glob under it" c54 \
  no-folder-check 'why, real = folder_check(f, self.ctx)' 'why, real = "", os.path.realpath(expand_home(f))'

# ------------------------------------------------------------------ limits
d="$(newcase)"
: >"$d/logs/a.log"
allow "$d" a "$d/logs/a.log"
fs "$PY_REAL" "$d" FILE_STREAMS_RATE_PER_MIN=5 FILE_STREAMS_LINE_BYTES=10
printf '%s\n' "$(printf 'x%.0s' $(seq 1 30))" r2 r3 r4 r5 r6 r7 r8 >>"$d/logs/a.log"
fs "$PY_REAL" "$d" FILE_STREAMS_RATE_PER_MIN=5 FILE_STREAMS_LINE_BYTES=10
got="$(texts "$d" | paste -sd'|')"
[[ "$got" == "xxxxxxxxxx [cut 20 bytes]|r2|r3|r4|r5|-- dropped 3 lines --" ]] &&
  pass "3.7 a long line is cut, past the rate the rest is dropped with one marker" ||
  fail "3.7 cut and rate: '$got'"
ann="$(jq -c -S 'select(.lane_op == "file_streams_announce") | .streams' "$d/pushed" | sed -n 1p)"
[[ "$ann" == "[{\"path\":\"$d/logs/a.log\",\"state\":\"following\",\"stream_key\":\"a\"}]" ]] &&
  pass "3.3 the announce frame lists the stream and its state" || fail "3.3 announce: '$ann'"

# ------------------------------------------------------------------ action
d="$(newcase)"
seq 1 5 | sed 's/^/act /' >"$d/logs/a.log"
cat >"$d/cnf.yaml" <<EOF
env:
  box:
    file_streams:
      enabled: false
      allow:
        - id: act
          path: $d/logs/a.log
      start_lines: 2
EOF
act() {
  env HOME="$d/home" SPOOL_ROOT="$d/spool" FILE_STREAMS_STATE_DIR="$d/state" FILE_STREAMS_CNF="$d/cnf.yaml" \
    FILE_STREAMS_PUSH_CMD="$d/push" PUSH_LOG="$d/pushed" PUSH_FAIL_FILE="$d/push.fail" \
    FILE_STREAMS_AGENT_USER="$(id -un)" FILE_STREAMS_TICKS=1 "$@" \
    bash -c 'source "$1"; do_spl_file_stream_follow' _ "$PROJ_ROOT/src/bash/run/spl-file-stream-follow.func.sh" 2>&1
}
out="$(act)"
[[ "$out" == *"file-streams: off"* && ! -e "$d/state" ]] &&
  pass "action: cnf enabled false follows nothing" || fail "action off: '$out'"
if command -v yq >/dev/null; then
  out="$(act FILE_STREAMS_ENABLED=true)"
  got="$(texts "$d" | paste -sd' ')"
  [[ "$got" == "act 4 act 5" ]] && pass "action: on, the cnf allow-list and start_lines reach the follower" ||
    fail "action on: pushed '$got' out='$out'"
  # cron runs with no SPOOL_ROOT (SPL-4037: every tick from 18:24Z logged rc=1
  # with no output, the env helper's status). The follower then reads the
  # default root: a box has it (rc 0); a CI runner has none, and the follower
  # itself refuses to start, which still proves the helper let it run.
  out="$(act FILE_STREAMS_ENABLED=true SPOOL_ROOT= FILE_STREAMS_STATE_DIR="$d/state-cron")"; rc=$?
  { [[ "$rc" == 0 && "$out" != *FATAL* ]] ||
    [[ ! -d /var/spool-hub && "$out" == *"FATAL the spool root /var/spool-hub is not a directory"* ]]; } &&
    pass "action: on with no SPOOL_ROOT (cron) reaches the follower" ||
    fail "action no SPOOL_ROOT: rc=$rc out='$out'"
  # spec 160 3.8.2 (row B10): the allowed folders reach the follower from the
  # cnf (Q5 B: the box log folder and /var/log); box.env replaces them
  # the cnf folder is ${SPL_VAR_APP_DIR} (SPL-5527): pinned to the box value
  folders_got() { env SPOOL_TEST=1 FILE_STREAMS_FOLDERS= SPL_VAR_APP_DIR=/var/csi/csi-spl "$@" bash -c 'source "$1"; spl_file_stream_folders "$2"' _ \
    "$PROJ_ROOT/src/bash/run/spl-file-stream-follow.func.sh" "$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml"; }
  printf 'FILE_STREAMS_FOLDERS="/var/log /srv/app"\n' >"$d/box.env"
  [[ "$(folders_got)" == '["/var/csi/csi-spl","/var/log"]' && "$(folders_got SPOOL_BOX_ENV="$d/box.env")" == '["/var/log","/srv/app"]' &&
     "$(folders_got FILE_STREAMS_FOLDERS='["/x/y"]')" == '["/x/y"]' ]] &&
    pass "action: the folders come from the cnf (Q5 B), box.env replaces them, an env value wins" ||
    fail "action folders: cnf='$(folders_got)' box.env='$(folders_got SPOOL_BOX_ENV="$d/box.env")'"
else
  fail "action on: yq is required"
fi

# ------------------------------------------------------------------ hubs
# Owner HUM-10 poll 38eeb655 (BOTH): every box feeds the dev AND the prd hub,
# each through the box's desk of that env, each with its own state and queue.
# hubcase <dir>: a desk per env (keys dir, a stub spool that logs the frames
# it acks to <dir>/pushed-<env>, none while <dir>/fail-<env> exists) and the
# cnf with its <env>.env.json hub names.
hubcase() {
  local d="$1" e
  for e in dev prd; do
    mkdir -p "$d/cloud/$e/desk/t9/box-t/keys" "$d/cloud/$e/bin"
    cat >"$d/cloud/$e/bin/spool" <<EOS
#!/bin/sh
[ "\$1 \$2 \$3" = "file-streams push --json" ] || exit 9
f="\$(cat)"
[ -e "$d/fail-$e" ] && exit 1
printf '%s %s %s %s\n' "\$SPOOL_HUB_URL" "\$SPOOL_BOX_ID" "\$SPOOL_TENANT" "\$SPOOL_KEYS_DIR" >>"$d/via-$e"
printf '%s\n' "\$f" >>"$d/pushed-$e"
echo '{"type":"ack","lane_op":"x"}'
EOS
    chmod +x "$d/cloud/$e/bin/spool"
    printf '{"env":{"dns":{"api_fqdn":"%s.api.example.com"}}}\n' "$e" >"$d/$e.env.json"
    : >"$d/pushed-$e"
  done
  seq 1 3 | sed 's/^/hb /' >"$d/logs/a.log"
  printf 'env:\n  box:\n    file_streams:\n      enabled: true\n      hubs: [dev, prd]\n      allow:\n        - id: h\n          path: %s\n      start_lines: 1\n' \
    "$d/logs/a.log" >"$d/cnf.yaml"
}
# hub_act <func> <case> [env=val]: one tick of the action, under pipefail as ./run runs it
hub_act() {
  local func="$1" d="$2"; shift 2
  env -u FILE_STREAMS_PUSH_CMD -u FILE_STREAMS_HUBS HOME="$d/home" SPOOL_ROOT="$d/spool" SPOOL_TEST=1 \
    SPOOL_DESK_BOX=box-t FILE_STREAMS_TENANT=t9 FILE_STREAMS_DESK_USER="$(id -un)" \
    FILE_STREAMS_DESK_STATE="$d/cloud/%ENV%" FILE_STREAMS_STATE_DIR="$d/state" FILE_STREAMS_CNF="$d/cnf.yaml" \
    FILE_STREAMS_AGENT_USER="$(id -un)" FILE_STREAMS_TICKS=1 "$@" \
    bash -c 'set -o pipefail; source "$1"; do_spl_file_stream_follow' _ "$func" 2>&1
}
htexts() { jq -r 'select(.lane_op == "file_streams_push") | .lines[] | .text' "$1/pushed-$2" | paste -sd' '; }
if command -v yq >/dev/null; then
  FUNC="$PROJ_ROOT/src/bash/run/spl-file-stream-follow.func.sh"
  hd="$(newcase)"; hubcase "$hd"
  out="$(hub_act "$FUNC" "$hd")"; rc=$?
  [[ "$rc" == 0 && "$(htexts "$hd" dev)" == "hb 3" && "$(htexts "$hd" prd)" == "hb 3" ]] &&
    pass "hubs: one line reaches BOTH the dev and the prd hub" || fail "hubs both: rc=$rc dev='$(htexts "$hd" dev)' prd='$(htexts "$hd" prd)' out='$out'"
  [[ "$(sort -u "$hd/via-dev")" == "https://dev.api.example.com box-t t9 $hd/cloud/dev/desk/t9/box-t/keys" &&
     "$(sort -u "$hd/via-prd")" == "https://prd.api.example.com box-t t9 $hd/cloud/prd/desk/t9/box-t/keys" ]] &&
    pass "hubs: each push rides that env's desk (hub url, box, tenant, keys)" || fail "hubs via: dev='$(cat "$hd/via-dev")' prd='$(cat "$hd/via-prd")'"
  [[ "$out" == *"hub=dev "* && "$out" == *"hub=prd "* ]] && pass "hubs: every follower line names its hub" ||
    fail "hubs log: '$out'"

  # one hub down: its line stays queued for it, the other hub is not held back
  hd="$(newcase)"; hubcase "$hd"; : >"$hd/fail-prd"
  out="$(hub_act "$FUNC" "$hd")"; rc=$?
  q="$(jq -r '.text' "$hd/state/prd/queue.jsonl" 2>/dev/null | paste -sd' ')"
  [[ "$rc" == 0 && "$out" == *"hub=prd "*"push_rc=1"* ]] &&
    pass "hubs: prd down is not an error (rc 0), its follower logs push_rc=1" ||
    fail "hubs prd down rc: rc=$rc out='$out'"
  [[ "$(htexts "$hd" dev)" == "hb 3" && -z "$(htexts "$hd" prd)" && "$q" == "hb 3" &&
     -z "$(jq -r '.text' "$hd/state/dev/queue.jsonl" 2>/dev/null)" ]] &&
    pass "hubs: prd down keeps its line queued for prd; dev got it and its queue is empty" ||
    fail "hubs prd down: dev='$(htexts "$hd" dev)' prdq='$q' out='$out'"
  rm -f "$hd/fail-prd"
  hub_act "$FUNC" "$hd" >/dev/null
  [[ "$(htexts "$hd" prd)" == "hb 3" && "$(htexts "$hd" dev)" == "hb 3" ]] &&
    pass "hubs: prd back, the queued line reaches prd once, dev gets no second copy" ||
    fail "hubs prd back: dev='$(htexts "$hd" dev)' prd='$(htexts "$hd" prd)'"

  # CONTROL: one state dir for both hubs (the per-env dir removed): the second
  # follower finds the first one's lock and feeds nothing
  # ctree <case>: an orc copy where a planted func finds its sources and the follower
  ctree() {
    co="$1/c/csi-spl-orc"
    mkdir -p "$co/src/bash/run" "$co/src/bash/scripts" "$co/lib/bash/funcs"
    cp "$PROJ_ROOT/src/bash/run/spl-cost-tokens-read.func.sh" "$co/src/bash/run/"
    cp "$PROJ_ROOT/src/bash/scripts/file-stream-follow.py" "$co/src/bash/scripts/"
    cp "$PROJ_ROOT/lib/bash/funcs/spl-desk-box.func.sh" "$PROJ_ROOT/lib/bash/funcs/spl-desk-cron-lock.func.sh" \
      "$PROJ_ROOT/lib/bash/funcs/spl-run-paths.func.sh" "$co/lib/bash/funcs/"
    ln -sfn "$PROJ_ROOT/src/bash/features" "$co/src/bash/features"
  }
  hd="$(newcase)"; hubcase "$hd"; ctree "$hd"
  sed 's|"FILE_STREAMS_STATE_DIR=$base/$e"|"FILE_STREAMS_STATE_DIR=$base"|' "$FUNC" >"$co/src/bash/run/f.sh"
  grep -q '"FILE_STREAMS_STATE_DIR=$base"' "$co/src/bash/run/f.sh" || fail "hubs CONTROL: the sed did not plant the shared state dir"
  out="$(hub_act "$co/src/bash/run/f.sh" "$hd" FILE_STREAMS_TICKS=3)"
  # exactly one hub fed: a follower that never started (both empty) is no control
  [[ -n "$(htexts "$hd" dev)" ]] && hc_dev=1 || hc_dev=0
  [[ -n "$(htexts "$hd" prd)" ]] && hc_prd=1 || hc_prd=0
  (( hc_dev + hc_prd == 1 )) &&
    pass "hubs CONTROL: one shared state dir, one hub gets nothing" ||
    fail "hubs CONTROL: not exactly one hub fed with one state dir: dev='$(htexts "$hd" dev)' prd='$(htexts "$hd" prd)'"

  # box.env FILE_STREAMS_HUBS picks the hubs (the cron line carries no env;
  # owner poll 5a85c2c1: sat feeds prd only); an env FILE_STREAMS_HUBS beats it
  # hbcase <func> [env=val]: box.env FILE_STREAMS_HUBS=prd, then one tick
  hbcase() {
    local func="$1"; shift
    hd="$(newcase)"; hubcase "$hd"
    printf 'SPOOL_DESK_USER=x\nFILE_STREAMS_HUBS=prd\n' >"$hd/box.env"
    out="$(hub_act "$func" "$hd" SPOOL_BOX_ENV="$hd/box.env" "$@")"; rc=$?
  }
  hbcase "$FUNC"
  [[ "$rc" == 0 && -z "$(htexts "$hd" dev)" && "$(htexts "$hd" prd)" == "hb 3" && "$out" != *"hub=dev "* ]] &&
    pass "hubs: box.env FILE_STREAMS_HUBS=prd feeds prd only" ||
    fail "hubs box.env: rc=$rc dev='$(htexts "$hd" dev)' prd='$(htexts "$hd" prd)' out='$out'"
  hbcase "$FUNC" FILE_STREAMS_HUBS=dev
  [[ "$rc" == 0 && "$(htexts "$hd" dev)" == "hb 3" && -z "$(htexts "$hd" prd)" ]] &&
    pass "hubs: an env FILE_STREAMS_HUBS beats box.env" ||
    fail "hubs env over box.env: rc=$rc dev='$(htexts "$hd" dev)' prd='$(htexts "$hd" prd)'"
  # CONTROL: the func without the box.env read (cnf only, as before) feeds dev too
  ctree "$hd"; sf="$co/src/bash/run/f.sh"
  sed 's|hubs="${FILE_STREAMS_HUBS:-$(spl_file_stream_boxenv FILE_STREAMS_HUBS)}"|hubs="${FILE_STREAMS_HUBS:-}"|' "$FUNC" >"$sf"
  grep -q 'boxenv FILE_STREAMS_HUBS' "$sf" && fail "hubs box.env CONTROL: the sed did not remove the box.env read"
  hbcase "$sf"
  [[ "$(htexts "$hd" dev)" == "hb 3" && "$(htexts "$hd" prd)" == "hb 3" ]] &&
    pass "hubs box.env CONTROL: without the box.env read both hubs are fed" ||
    fail "hubs box.env CONTROL: rc=$rc dev='$(htexts "$hd" dev)' prd='$(htexts "$hd" prd)' out='$out'"

  # the default state dir, when .local/state/csi-spl belongs to another user
  # (one box, SPL-4037: root:root, every cron tick died on its mkdir): the agent
  # user gets a sibling dir of its own; a writable or absent one is kept.
  sb() { bash -c 'source "$1"; spl_file_stream_state_base "$2" "$3"' _ "$1" "$(id -un)" "$2"; }
  sbcase() { # sbcase <func>: fixture home with a csi-spl dir the user cannot write, then both hubs from the default base
    local hd h base
    hd="$(newcase)"; hubcase "$hd"; h="$hd/agent-home"
    mkdir -p "$h/.local/state/csi-spl"; chmod 555 "$h/.local/state/csi-spl"
    base="$(sb "$1" "$h")"
    out="$(hub_act "$1" "$hd" FILE_STREAMS_STATE_DIR="$base")"; rc=$?
    chmod 755 "$h/.local/state/csi-spl"
    [[ "$rc" == 0 && "$(htexts "$hd" dev)" == "hb 3" && "$(htexts "$hd" prd)" == "hb 3" ]]
  }
  if [[ "$(id -u)" == 0 ]]; then
    echo "SKIP state dir: root writes any dir"
  else
    sbcase "$FUNC" && pass "state dir: csi-spl not writable by the agent user, both hubs fed from csi-spl-file-streams" ||
      fail "state dir: rc=$rc dev='$(htexts "$hd" dev)' out='$out'"
    # CONTROL: the old default, planted in an orc copy where the func finds its
    # sources and the follower, fails on the mkdir as on that box (not earlier)
    ctree "$hd"; sf="$co/src/bash/run/f.sh"
    sed 's|echo "$s/csi-spl-file-streams"|echo "$s/csi-spl/file-streams"|' "$FUNC" >"$sf"
    grep -qF 'echo "$s/csi-spl-file-streams"' "$sf" && fail "state dir CONTROL: the sed did not plant the old default"
    if sbcase "$sf"; then fail "state dir CONTROL: the old default fed both hubs"
    elif [[ "$out" == *PermissionError*csi-spl/file-streams* && "$out" != *"no follower"* ]]; then
      pass "state dir CONTROL: the old default (csi-spl/file-streams) fails on its mkdir, as on that box"
    else fail "state dir CONTROL: failed, but not on the mkdir: rc=$rc out='$out'"; fi
    h="$hd/home-w"; mkdir -p "$h/.local/state/csi-spl"
    [[ "$(sb "$FUNC" "$h")" == "$h/.local/state/csi-spl/file-streams" &&
       "$(sb "$FUNC" "$hd/home-none")" == "$hd/home-none/.local/state/csi-spl/file-streams" ]] &&
      pass "state dir: a writable or absent csi-spl dir keeps csi-spl/file-streams (sat state stays)" ||
      fail "state dir keep: w='$(sb "$FUNC" "$h")' none='$(sb "$FUNC" "$hd/home-none")'"
  fi

  # a hub with no desk on the box: one FATAL line, the other hub still fed
  hd="$(newcase)"; hubcase "$hd"; rm -rf "$hd/cloud/prd/desk"
  out="$(hub_act "$FUNC" "$hd")"; rc=$?
  [[ "$rc" != 0 && "$(grep -c 'FATAL file-streams: hub=prd: no desk keys' <<<"$out")" == 1 &&
     "$(htexts "$hd" dev)" == "hb 3" && ! -e "$hd/state/prd" ]] &&
    pass "hubs: prd with no desk logs one FATAL line, dev is still fed" || fail "hubs no desk: rc=$rc '$out'"
  # the push runs as the agent user: a different desk user is reached by sudo,
  # the same one is not
  hd="$(newcase)"; hubcase "$hd"
  hc() { env SPOOL_TEST=1 SPOOL_DESK_BOX=box-t FILE_STREAMS_TENANT=t9 FILE_STREAMS_DESK_USER="$(id -un)" \
    FILE_STREAMS_DESK_STATE="$hd/cloud/%ENV%" bash -c 'source "$1"; spl_file_stream_hub_cmd "$2" dev "$3"' _ "$FUNC" "$hd/cnf.yaml" "$1"; }
  [[ "$(hc zz-agent)" == "sudo -n -u $(id -un) env SPOOL_ROOT="* && "$(hc "$(id -un)")" == "env SPOOL_ROOT="* ]] &&
    pass "hubs: the push sudoes to the desk user only when the agent user differs" ||
    fail "hubs sudo: other='$(hc zz-agent)' same='$(hc "$(id -un)")'"
  # a bare `spool` is never what the push calls
  [[ "$(grep -c 'timeout 20 spool ' "$FUNC")" == 0 ]] &&
    pass "hubs: no bare spool call in the action" || fail "hubs: a bare spool call is back"
  v="$(yq -r '.env.box.file_streams.hubs | join(" ")' "$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml")"
  [[ "$v" == "dev prd" ]] && pass "cnf: file_streams.hubs is dev and prd (owner: BOTH)" || fail "cnf hubs: '$v'"
  # spec 160 3.9 (SPL-4693): every shipped allow entry is well formed and
  # passes the deny list, the two agent-logs files of c-141 among them, one
  # id per file (CONTROL: the base cnf has no agent-logs entry)
  # its paths are ${SPL_VAR_APP_DIR}/... (SPL-5527), expanded as the action
  # does, pinned to the box value (a CI checkout would derive a home path)
  al="$(yq -o json -I0 '.env.box.file_streams.allow' "$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml" |
    SPL_VAR_APP_DIR=/var/csi/csi-spl bash -c 'source "$1"; spl_cnf_path_expand' _ "$PROJ_ROOT/lib/bash/funcs/spl-run-paths.func.sh")"
  bad="$(FILE_STREAMS_ALLOW="$al" python3 - "$PY_REAL" <<'EOF'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("follow", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
ctx = m.DenyContext()
for sid, path, why in m.read_allow():
    why = why or m.spl_file_stream_denied(path, ctx)
    if why:
        print(sid, why)
EOF
)"
  want=0
  for k in agent-c-141=/var/csi/csi-spl/agent-logs/c-141.log agent-c-141-steps=/var/csi/csi-spl/agent-logs/c-141.steps.log; do
    jq -e --arg i "${k%%=*}" --arg p "${k#*=}" 'any(.[]; .id == $i and .path == $p)' <<<"$al" >/dev/null && want=$((want + 1))
  done
  [[ -z "$bad" && "$want" == 2 ]] && pass "cnf: every allow entry passes the deny list, the agent-logs files among them" ||
    fail "cnf allow: refused='$bad' agent-logs entries=$want/2"
else
  fail "hubs: yq is required"
fi

# ------------------------------------------------------------------ cron
W="$T/x-wt/c-1/csi-spl-orc/src/bash"
mkdir -p "$W/scripts" "$W/run" "$W/../../lib/bash/funcs"
cp "$PROJ_ROOT/lib/bash/funcs/spl-desk-box.func.sh" "$PROJ_ROOT/lib/bash/funcs/spl-desk-cron-lock.func.sh" \
  "$PROJ_ROOT/lib/bash/funcs/spl-run-paths.func.sh" "$W/../../lib/bash/funcs/"
cp "$PROJ_ROOT/src/bash/scripts/file-stream-follow-cron.sh" "$W/scripts/"
cp "$PROJ_ROOT/src/bash/run/spl-file-stream-follow.func.sh" "$PROJ_ROOT/src/bash/run/spl-cost-tokens-read.func.sh" "$W/run/"
out="$(bash "$W/scripts/file-stream-follow-cron.sh" 2>&1)"
rc=$?
[[ "$rc" == 2 && "$out" == *"agent worktree"* ]] && pass "cron: an agent worktree is refused" || fail "cron worktree: rc=$rc '$out'"
out="$(FILE_STREAMS_ALLOW_WORKTREE=1 FILE_STREAMS_CNF="$d/cnf.yaml" bash "$W/scripts/file-stream-follow-cron.sh" 2>&1)"
rc=$?
[[ "$rc" == 0 && "$out" =~ ^[0-9T:-]+Z\ INFO\ file-streams:\ off ]] && pass "cron: off by cnf logs one stamped line" ||
  fail "cron off: rc=$rc '$out'"
grep -qE '^file-streams +\| \* \* \* \* \* +\| src/bash/scripts/file-stream-follow-cron.sh +\| file-streams/cron.log' \
  "$PROJ_ROOT/cnf/box-crons/box-crons.manifest" && [[ -x "$PROJ_ROOT/src/bash/scripts/file-stream-follow-cron.sh" ]] &&
  pass "cron: the manifest row file-streams runs the wrapper every minute" || fail "cron: no manifest row or wrapper"

# The guard of brief B1: the cron row lands off until row B2 (the hub's
# file_streams_push) is on master. Retires itself the day B2 lands.
CNF="$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml"
if grep -rqs file_streams_push "$APP_ROOT/csi-spl-api/src"; then
  echo "SKIP the off-until-B2 guard: B2 (file_streams_push) is on this tree"
elif command -v yq >/dev/null; then
  v="$(yq -r '.env.box.file_streams.enabled' "$CNF")"
  [[ "$v" == false ]] && pass "cnf: file_streams.enabled is false while B2 is not on the tree" ||
    fail "cnf: file_streams.enabled is '$v' but no hub takes file_streams_push yet"
fi

# ------------------------------------------------------------------ the cost
((py_most > 0 && py_most <= PY_MAX)) && pass "cost: no case starts more than $PY_MAX python3 (most: $py_case, $py_most)" ||
  fail "cost: $py_case starts $py_most python3, want 1..$PY_MAX: one process per line or path again?"
py_starts; n0="$n"
for _ in $(seq 1 $((PY_MAX + 1))); do b64 64; done >/dev/null
py_starts
((n - n0 > PY_MAX)) && pass "cost CONTROL: one python3 per made line: $((n - n0)) counted" || fail "cost CONTROL: $((n - n0)) counted"

[[ "$fails" == 0 ]] && echo "OK spl-file-stream-follow: all passed" || echo "FAIL spl-file-stream-follow: $fails failed"
((fails == 0))

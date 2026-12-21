#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_kdbx_get (SPL-8916) hands one KeePassXC field to the sink the
# caller names and never prints it.
#   1. a stub keepassxc-cli (always, CI too): password to a 0600 file,
#      username to an fd, totp; the selector it was called with; nothing of
#      the value on the action's stdout or stderr; an existing regular file
#      is replaced, still 0600; a failed read leaves no file (rc 3); an
#      entry without the asked field is rc 3 on both sinks, 0 bytes written.
#      Values are compared as bytes (cmp), so a trailing newline is seen.
#      Refusals (rc 2, cli never called): no sink, both sinks, fd 0, fd 1, an
#      fd dup of the action's stdout, a pty on fd 3, a symlink out file, a bad
#      field, KDBX_FPATH unset.
#      The in-test RED CONTROL only shows that leak() matches a printed value;
#      the red control of each case is a plant in the action (commit body).
#   2. the real keepassxc-cli, when this box has it: a throwaway .kdbx and
#      key file made here (import of an XML fixture, no master password);
#      password, username and the TOTP code, the code checked against an
#      RFC 6238 computation of its own; no TOTP on the entry = rc 3.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
export IN_ORC_RUN=spl-kdbx-get
PW='pw-sentinel-Qx7%z' USR='user-sentinel@example.com'
OUT="$T/out" && mkdir -p "$OUT" "$T/stub"

# --- 1. stub cli ---------------------------------------------------------------
printf 'stub-key\n' >"$T/k.key"
printf 'T/E1\tPassword\t%s\nT/E1\tUserName\t%s\nT/E1\ttotp\t123456\nT/E2\tPassword\tp2\n' "$PW" "$USR" >"$T/db.tsv"
cat >"$T/stub/keepassxc-cli" <<'EOF'
#!/usr/bin/env bash
echo "keepassxc-cli $*" >>"$STUB_LOG"
key="" field=""
while [ $# -gt 2 ]; do
  case "$1" in
    --key-file) key="$2"; shift ;;
    --attributes) field="$2"; shift ;;
    --totp) field=totp ;;
  esac
  shift
done
[ "$(cat "$key")" = stub-key ] || { echo "wrong key file" >&2; exit 1; }
v="$(awk -F'\t' -v e="$2" -v f="$field" '$1==e && $2==f {print $3}' "$1")"
# like the real cli: an entry without the asked attribute prints an empty line, rc 0
awk -F'\t' -v e="$2" '$1==e {f=1} END {exit !f}' "$1" || { echo "Could not find entry with path $2." >&2; exit 1; }
printf '%s\n' "$v"
EOF
chmod +x "$T/stub/keepassxc-cli"
kg() { SNIPPET='do_spl_kdbx_get' in_orc KDBX_FPATH="$T/db.tsv" KDBX_KEY_FILE="$T/k.key" KDBX_ENTRY=T/E1 "$@" 2>&1; }
leak() { grep -qF -e "$PW" -e "$USR" <<<"$1"; }
same() { cmp -s <(printf %s "$1") "$2"; }  # <value> <file>: the exact bytes, no trailing newline

out="$(kg KDBX_OUT_FILE="$OUT/pw")"; rc=$?
[ "$rc" = 0 ] && same "$PW" "$OUT/pw" && [ "$(stat -c %a "$OUT/pw")" = 600 ] \
  && pass "1. password to a 0600 file, its exact bytes, no trailing newline" || fail "1. password file (rc $rc: $out)"
leak "$out" && fail "1. the password reached the action's output: $out" || pass "1. ...and nothing of it on stdout/stderr"
grep -q -- '--attributes Password' "$T/calls.log" && grep -q -- '--no-password' "$T/calls.log" \
  && pass "1. ...read with --no-password --key-file --attributes Password" || fail "1. call: $(cat "$T/calls.log")"
compgen -G "$OUT/.kdbx-get*" >/dev/null && fail "1. a temp file was left: $(ls -A "$OUT")" || pass "1. ...no temp file left"

out="$(kg KDBX_FIELD=username KDBX_OUT_FD=3 3>"$OUT/usr")"; rc=$?
[ "$rc" = 0 ] && same "$USR" "$OUT/usr" && ! leak "$out" \
  && pass "1. username to fd 3, its exact bytes, nothing printed" || fail "1. username fd (rc $rc: $out)"

out="$(kg KDBX_FIELD=totp KDBX_OUT_FILE="$OUT/otp")"; rc=$?
[ "$rc" = 0 ] && same 123456 "$OUT/otp" && grep -q -- '--totp' "$T/calls.log" && ! grep -qF 123456 <<<"$out" \
  && pass "1. totp read with --totp, nothing printed" || fail "1. totp (rc $rc: $out)"

printf 'old\n' >"$OUT/pw2" && chmod 644 "$OUT/pw2"
out="$(kg KDBX_OUT_FILE="$OUT/pw2")"; rc=$?
[ "$rc" = 0 ] && same "$PW" "$OUT/pw2" && [ "$(stat -c %a "$OUT/pw2")" = 600 ] \
  && pass "1. an existing 0644 file is replaced, now 0600" || fail "1. replace (rc $rc: $out)"

out="$(kg KDBX_ENTRY=T/NOPE KDBX_OUT_FILE="$OUT/none")"; rc=$?
[ "$rc" = 3 ] && [ ! -e "$OUT/none" ] && ! compgen -G "$OUT/.kdbx-get*" >/dev/null \
  && pass "1. no such entry: rc 3, no file" || fail "1. missing entry (rc $rc: $out)"

out="$(kg KDBX_ENTRY=T/E2 KDBX_FIELD=username KDBX_OUT_FILE="$OUT/nofield")"; rc=$?
[ "$rc" = 3 ] && [ ! -e "$OUT/nofield" ] && ! compgen -G "$OUT/.kdbx-get*" >/dev/null \
  && pass "1. an entry without the asked field, file sink: rc 3, no file" || fail "1. no field, file (rc $rc: $out)"
: >"$OUT/nofield-fd"
out="$(kg KDBX_ENTRY=T/E2 KDBX_FIELD=username KDBX_OUT_FD=3 3>"$OUT/nofield-fd")"; rc=$?
[ "$rc" = 3 ] && [ ! -s "$OUT/nofield-fd" ] && ! grep -q '^OK ' <<<"$out" \
  && pass "1. an entry without the asked field, fd sink: rc 3, 0 bytes, no OK line" || fail "1. no field, fd (rc $rc: $out)"

ln -s "$OUT/pw" "$OUT/link"
: >"$T/calls.log"
refused() {  # <label> <args>...
  local label="$1" o r; shift
  o="$(kg "$@")"; r=$?
  [ "$r" = 2 ] && ! leak "$o" && pass "1. refused (rc 2): $label" || fail "1. $label (rc $r: $o)"
}
refused "no sink"
refused "both sinks" KDBX_OUT_FILE="$OUT/x" KDBX_OUT_FD=3 3>"$OUT/y"
refused "fd 0" KDBX_OUT_FD=0 0<>"$OUT/fd0"
refused "fd 1" KDBX_OUT_FD=1
o="$(kg KDBX_OUT_FD=3 3>&1)"; r=$?
[ "$r" = 2 ] && ! leak "$o" && pass "1. refused (rc 2): fd 3 is a dup of the action's stdout" || fail "1. fd 3 dup of stdout (rc $r: $o)"
refused "fd 57 not open" KDBX_OUT_FD=57
# a pty on fd 3 (stdout and stderr are a pipe here): only the terminal check refuses it
o="$(python3 -c 'import os,pty,sys
m,s=pty.openpty(); m=os.dup(m); os.set_inheritable(m,True); os.dup2(s,3)  # m may be 3: keep the master open
os.execvp(sys.argv[1],sys.argv[1:])' bash -c "$(declare -p PROJ_ROOT APP_ROOT T; declare -f in_orc kg); kg KDBX_OUT_FD=3" 2>&1)"; r=$?
[ "$r" = 2 ] && ! leak "$o" && grep -q 'is a terminal' <<<"$o" \
  && pass "1. refused (rc 2): fd 3 is a terminal (a pty)" || fail "1. fd 3 pty (rc $r: $o)"
refused "a symlink out file" KDBX_OUT_FILE="$OUT/link"
refused "a bad field" KDBX_FIELD=notes KDBX_OUT_FILE="$OUT/x"
refused "KDBX_FPATH unset" KDBX_FPATH= KDBX_OUT_FILE="$OUT/x"
[ ! -s "$T/calls.log" ] && pass "1. ...the cli was never called on a refusal" || fail "1. refusals called the cli: $(cat "$T/calls.log")"
same "$PW" "$OUT/pw" && pass "1. ...the symlink's target is untouched" || fail "1. symlink target changed"

# RED CONTROL: the ported-from way echoes the value; the leak check sees it
ctl="$(PATH="$T/stub:$PATH" STUB_LOG="$T/ctl.log" keepassxc-cli show --quiet --no-password --key-file "$T/k.key" --attributes Password "$T/db.tsv" T/E1 2>&1)"
leak "$ctl" && pass "1. RED CONTROL: printing to stdout is caught by the leak check" || fail "1. control: the leak check is blind ($ctl)"

grep -qE '/home/|/Users/|[A-Za-z0-9]\.kdbx' "$PROJ_ROOT/src/bash/run/spl-kdbx-get.func.sh" \
  && fail "1. the action names a home path or a .kdbx" || pass "1. the action carries no home path and no db name"

# --- 2. real keepassxc-cli -----------------------------------------------------
real="$(PATH="${PATH#"$T/stub:"}" command -v keepassxc-cli || true)"
if [ -z "$real" ]; then
  echo "INFO: section 2 not run: no keepassxc-cli on this machine (section 1 ran on the stub)"
else
  R="$T/real" && mkdir -p "$R/bin" "$R/out"
  ln -s "$real" "$R/bin/keepassxc-cli"
  SEED=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ
  head -c 64 /dev/urandom >"$R/k.key"
  cat >"$R/db.xml" <<EOF
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<KeePassFile><Meta><Generator>spl-kdbx-get.tst</Generator></Meta><Root>
<Group><UUID>AAAAAAAAAAAAAAAAAAAAAA==</UUID><Name>Root</Name>
<Group><UUID>AAAAAAAAAAAAAAAAAAAAAQ==</UUID><Name>T</Name>
<Entry><UUID>AAAAAAAAAAAAAAAAAAAAAg==</UUID>
<String><Key>Title</Key><Value>E1</Value></String>
<String><Key>UserName</Key><Value>$USR</Value></String>
<String><Key>Password</Key><Value ProtectInMemory="True">$PW</Value></String>
<String><Key>otp</Key><Value>otpauth://totp/x?secret=$SEED&amp;period=30&amp;digits=6&amp;issuer=x</Value></String>
</Entry>
<Entry><UUID>AAAAAAAAAAAAAAAAAAAAAw==</UUID>
<String><Key>Title</Key><Value>E2</Value></String>
<String><Key>Password</Key><Value>p2</Value></String>
</Entry></Group></Group></Root></KeePassFile>
EOF
  "$real" import -q --set-key-file "$R/k.key" "$R/db.xml" "$R/t.kdbx" </dev/null >/dev/null 2>&1
  rk() { SNIPPET='do_spl_kdbx_get' in_orc PATH="$R/bin:$PATH" KDBX_FPATH="$R/t.kdbx" KDBX_KEY_FILE="$R/k.key" KDBX_ENTRY=T/E1 "$@" 2>&1; }
  totp_at() {  # <unix time>: RFC 6238, sha1, 30 s, 6 digits
    python3 -c 'import base64,hmac,hashlib,struct,sys
k=base64.b32decode(sys.argv[1]); c=int(sys.argv[2])//30
h=hmac.new(k,struct.pack(">Q",c),hashlib.sha1).digest(); o=h[-1]&15
print("%06d"%((struct.unpack(">I",h[o:o+4])[0]&0x7fffffff)%1000000))' "$SEED" "$1"
  }
  out="$(rk KDBX_OUT_FILE="$R/out/pw")"; rc=$?
  [ "$rc" = 0 ] && same "$PW" "$R/out/pw" && [ "$(stat -c %a "$R/out/pw")" = 600 ] && ! leak "$out" \
    && pass "2. real cli: password to a 0600 file, nothing printed" || fail "2. real password (rc $rc: $out)"
  out="$(rk KDBX_FIELD=username KDBX_OUT_FD=3 3>"$R/out/usr")"; rc=$?
  [ "$rc" = 0 ] && same "$USR" "$R/out/usr" && ! leak "$out" \
    && pass "2. real cli: username to fd 3" || fail "2. real username (rc $rc: $out)"
  t0=$(date +%s); out="$(rk KDBX_FIELD=totp KDBX_OUT_FILE="$R/out/otp")"; rc=$?; t1=$(date +%s)
  code="$(cat "$R/out/otp" 2>/dev/null)"
  if [ "$rc" = 0 ] && [[ "$code" =~ ^[0-9]{6}$ ]] && { [ "$code" = "$(totp_at "$t0")" ] || [ "$code" = "$(totp_at "$t1")" ]; } && ! grep -qF "$code" <<<"$out"; then
    pass "2. real cli: the totp code equals the RFC 6238 code of the seed, not printed"
  else
    fail "2. real totp (rc $rc, code '$code': $out)"
  fi
  out="$(rk KDBX_ENTRY=T/E2 KDBX_FIELD=totp KDBX_OUT_FILE="$R/out/none")"; rc=$?
  [ "$rc" = 3 ] && [ ! -e "$R/out/none" ] && pass "2. real cli: an entry with no TOTP is rc 3, no file" || fail "2. no totp (rc $rc: $out)"
  out="$(rk KDBX_ENTRY=T/E2 KDBX_FIELD=username KDBX_OUT_FILE="$R/out/nf")"; rc=$?
  [ "$rc" = 3 ] && [ ! -e "$R/out/nf" ] && pass "2. real cli: an entry without a username, file sink: rc 3, no file" || fail "2. no username, file (rc $rc: $out)"
  : >"$R/out/nf-fd"
  out="$(rk KDBX_ENTRY=T/E2 KDBX_FIELD=username KDBX_OUT_FD=3 3>"$R/out/nf-fd")"; rc=$?
  [ "$rc" = 3 ] && [ ! -s "$R/out/nf-fd" ] && pass "2. real cli: an entry without a username, fd sink: rc 3, 0 bytes" || fail "2. no username, fd (rc $rc: $out)"
  printf 'other\n' >"$R/wrong.key"
  out="$(rk KDBX_KEY_FILE="$R/wrong.key" KDBX_OUT_FILE="$R/out/w")"; rc=$?
  [ "$rc" = 3 ] && [ ! -e "$R/out/w" ] && pass "2. real cli: a wrong key file is rc 3, no file" || fail "2. wrong key (rc $rc: $out)"
fi

[ "$fails" = 0 ] && echo "ALL PASS" || { echo "$fails FAIL"; exit 1; }

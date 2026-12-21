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
#   1b. the box-local conf (SPL-8938), a throwaway one under $T: its paths
#      are the defaults on the box spl_box_name names (at KDBX_CONF and at $HOME/.config/csi-spl/kdbx.conf,
#      ~/ expanded), mode 0600 or 0400; env beats it, whole or one key; refused (rc 2, cli never
#      called, no path printed): mode 0644 / 0640, a conf of another user
#      (a sudo -n chown'd throwaway, else a root-owned 0600/0400 file in /etc,
#      else a named SKIP), a symlink conf, an unknown
#      line, no KDBX_BOX, another box (the line names it), a named
#      KDBX_CONF that is missing, a vault or key that is a symlink or a dir;
#      no conf + no env = the old FATAL.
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
# HOME and KDBX_CONF of the test's own: a box's real conf is never read
kg() { SNIPPET='do_spl_kdbx_get' in_orc HOME="$T/nohome" KDBX_CONF= KDBX_FPATH="$T/db.tsv" KDBX_KEY_FILE="$T/k.key" KDBX_ENTRY=T/E1 "$@" 2>&1; }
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

# --- 1b. the box-local conf (SPL-8938) -------------------------------------------
HERE=kdbx-vault-here ELSE=kdbx-vault-elsewhere
C="$T/conf" && mkdir -p "$C" "$T/h/.config/csi-spl" "$T/h/v"
mkconf() {  # <file> <mode> <box> [fpath] [key] [extra line]
  printf 'KDBX_BOX=%s\nKDBX_FPATH=%s\nKDBX_KEY_FILE=%s\n%s' "$3" "${4:-$T/db.tsv}" "${5:-$T/k.key}" "${6:-}" >"$1"
  chmod "$2" "$1"
}
kc() { SNIPPET='do_spl_kdbx_get' in_orc HOME="$T/nohome" SPOOL_DESK_BOX="$HERE" KDBX_FPATH= KDBX_KEY_FILE= KDBX_ENTRY=T/E1 "$@" 2>&1; }
nopath() { ! grep -qF -e "$T/db.tsv" -e "$T/k.key" -e "$C/" -e "$T/h/" <<<"$1"; }
mkconf "$C/ok.conf" 600 "$HERE"
out="$(kc KDBX_CONF="$C/ok.conf" KDBX_OUT_FILE="$OUT/c1")"; rc=$?
[ "$rc" = 0 ] && same "$PW" "$OUT/c1" && ! leak "$out" \
  && pass "1b. KDBX_CONF's vault and key are the defaults (box = spl_box_name)" || fail "1b. conf defaults (rc $rc: $out)"
cp "$T/db.tsv" "$T/h/v/db.tsv" && cp "$T/k.key" "$T/h/v/k.key"
# shellcheck disable=SC2088 # the conf carries a literal ~/, the action expands it
mkconf "$T/h/.config/csi-spl/kdbx.conf" 600 "$HERE" '~/v/db.tsv' '~/v/k.key'
out="$(kc HOME="$T/h" KDBX_CONF= KDBX_OUT_FILE="$OUT/c2")"; rc=$?
[ "$rc" = 0 ] && same "$PW" "$OUT/c2" \
  && pass "1b. ...and at \$HOME/.config/csi-spl/kdbx.conf, ~/ expanded" || fail "1b. home conf (rc $rc: $out)"
mkconf "$C/far.conf" 600 "$ELSE" "$C/no-such.tsv" "$C/no-such.key"
out="$(kc KDBX_CONF="$C/far.conf" KDBX_FPATH="$T/db.tsv" KDBX_KEY_FILE="$T/k.key" KDBX_OUT_FILE="$OUT/c3")"; rc=$?
[ "$rc" = 0 ] && same "$PW" "$OUT/c3" \
  && pass "1b. env beats the conf: both set, the conf is not read" || fail "1b. env beats conf (rc $rc: $out)"
mkconf "$C/half.conf" 600 "$HERE" "$C/no-such.tsv"
out="$(kc KDBX_CONF="$C/half.conf" KDBX_FPATH="$T/db.tsv" KDBX_OUT_FILE="$OUT/c4")"; rc=$?
[ "$rc" = 0 ] && same "$PW" "$OUT/c4" \
  && pass "1b. ...one key: env KDBX_FPATH wins, the key file comes from the conf" || fail "1b. env beats one key (rc $rc: $out)"
mkconf "$C/400.conf" 400 "$HERE"
out="$(kc KDBX_CONF="$C/400.conf" KDBX_OUT_FILE="$OUT/c5")"; rc=$?
[ "$rc" = 0 ] && same "$PW" "$OUT/c5" && ! leak "$out" \
  && pass "1b. a conf of mode 0400 is accepted" || fail "1b. conf mode 0400 (rc $rc: $out)"
: >"$T/calls.log"
crefused() {  # <label> <grep for the line> <args>...
  local label="$1" want="$2" o r; shift 2
  o="$(kc "$@")"; r=$?
  [ "$r" = 2 ] && grep -q -- "$want" <<<"$o" && nopath "$o" && ! leak "$o" \
    && pass "1b. refused (rc 2, no path printed): $label" || fail "1b. $label (rc $r: $o)"
}
mkconf "$C/644.conf" 644 "$HERE"; mkconf "$C/640.conf" 640 "$HERE"
crefused "conf mode 0644" 'mode 0600' KDBX_CONF="$C/644.conf" KDBX_OUT_FILE="$OUT/x"
crefused "conf mode 0640" 'mode 0600' KDBX_CONF="$C/640.conf" KDBX_OUT_FILE="$OUT/x"
# a conf of another user (mode 0600 / 0400, a regular file): a throwaway file
# chowned with sudo -n, else a root-owned 0600/0400 file in /etc (never read:
# the owner check refuses it first), else a named SKIP
other=root; [ "$(id -u)" = 0 ] && other=nobody
mkconf "$C/other.conf" 600 "$HERE"
if sudo -n chown "$other" "$C/other.conf" 2>/dev/null; then oconf="$C/other.conf"
elif [ "$(id -u)" != 0 ]; then
  oconf="$(find /etc -maxdepth 1 -type f -user root \( -perm 600 -o -perm 400 \) -print -quit 2>/dev/null)"
else oconf=""; fi
if [ -n "$oconf" ]; then
  crefused "a conf owned by another user ($other)" 'owned by' KDBX_CONF="$oconf" KDBX_OUT_FILE="$OUT/x"
else echo "SKIP 1b. a conf owned by another user: no sudo -n chown and no root-owned 0600/0400 file in /etc"; fi
ln -s "$C/ok.conf" "$C/link.conf"
crefused "a symlink conf" 'not a link' KDBX_CONF="$C/link.conf" KDBX_OUT_FILE="$OUT/x"
crefused "another box: the line names it" "the vault is on box '$ELSE'" KDBX_CONF="$C/far.conf" KDBX_OUT_FILE="$OUT/x"
mkconf "$C/junk.conf" 600 "$HERE" "" "" 'PATH=/x'
crefused "an unknown conf line" 'not KDBX_BOX=' KDBX_CONF="$C/junk.conf" KDBX_OUT_FILE="$OUT/x"
printf 'KDBX_FPATH=%s\n' "$T/db.tsv" >"$C/nobox.conf" && chmod 600 "$C/nobox.conf"
crefused "a conf with no KDBX_BOX" 'no KDBX_BOX=' KDBX_CONF="$C/nobox.conf" KDBX_OUT_FILE="$OUT/x"
crefused "a named KDBX_CONF that is missing" 'KDBX_CONF names no file' KDBX_CONF="$C/missing.conf" KDBX_OUT_FILE="$OUT/x"
ln -s "$T/db.tsv" "$C/db-link.tsv" && mkdir -p "$C/key-dir"
mkconf "$C/vlink.conf" 600 "$HERE" "$C/db-link.tsv"; mkconf "$C/kdir.conf" 600 "$HERE" "" "$C/key-dir"
crefused "a vault path that is a symlink" 'KDBX_FPATH is not a readable regular file' KDBX_CONF="$C/vlink.conf" KDBX_OUT_FILE="$OUT/x"
crefused "a key path that is a directory" 'KDBX_KEY_FILE is not a readable regular file' KDBX_CONF="$C/kdir.conf" KDBX_OUT_FILE="$OUT/x"
crefused "no conf and no env: the old FATAL" 'FATAL KDBX_FPATH must be set (no default)' KDBX_CONF= KDBX_OUT_FILE="$OUT/x"
[ ! -s "$T/calls.log" ] && pass "1b. ...the cli was never called on a conf refusal" || fail "1b. conf refusals called the cli: $(cat "$T/calls.log")"
[ ! -e "$OUT/x" ] && pass "1b. ...and nothing was written" || fail "1b. a refusal wrote $OUT/x"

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
  rk() { SNIPPET='do_spl_kdbx_get' in_orc HOME="$T/nohome" KDBX_CONF= PATH="$R/bin:$PATH" KDBX_FPATH="$R/t.kdbx" KDBX_KEY_FILE="$R/k.key" KDBX_ENTRY=T/E1 "$@" 2>&1; }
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

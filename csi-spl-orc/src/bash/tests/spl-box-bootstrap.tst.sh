#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the one paste for the person at a new box (SPL-7797, spec 058
#          third-box-tunnel-plan.md section 8): do_spl_box_mesh_paste (the
#          message and its line) and box-bootstrap.sh (what the line runs).
#          Hermetic: uname, df, id, sudo, curl, wget and the install step are
#          stubs; no network, no root, no apt.
#   G1 the message: the steps, the line pinned to a commit with the payload
#      and the JOIN-TOKEN-HERE slot, the "if something goes wrong" part
#   G2 refused (exit 2): no mesh address, a commit on no remote branch, a
#      bad box tag
#   G3 the line exactly as printed, its script served by the curl stub: the
#      install gets the payload's values with --mesh 1 --dry-run 0 and the
#      token in a 0600 file, never an argv; rc 0, the last line ГОТОВО
#   G4 the line with curl and wget failing: ONE Bulgarian line, rc 1
#   B1 a Mac, Fedora, Debian 10, Ubuntu 20.04 -> one Bulgarian line, rc 3;
#      an Ubuntu derivative goes on
#   B2 the payload cut, missing, or no token / the placeholder -> the cut or
#      token line, rc 2; nothing past the checks
#   B3 a full disk 5; no internet 6; the hub down 7
#   B4 a wrong password (in the sudo group) 9; not a sudoer 8
#   B5 the install's exits: 4 the approval wait, 20 apt, 1 + spool-install
#      the join line, 1 other; the approval URL shown once; a dry run ends
#      "пробен режим" and writes no marker
#   B6 done: the keys shown and kept in ~/spl-box-keys.txt, the marker
#      written; a second paste: no sudo, no install, rc 0
#   B7 every run above ends in a Cyrillic line, never FATAL or a trace
#   B8 no run and no message names her contact by a role word: the OS lines
#      carry the payload's name; a cut paste on a Mac or an old OS, and a
#      message without PASTE_OWNER, say "the person who sent the command"
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
export IN_ORC_RUN="spl-box-mesh-paste spl-laptop-box-install"
BOOT="$PROJ_ROOT/src/bash/features/laptop-box/box-bootstrap.sh"

CO="$T/co"; mkdir -p "$CO/csi-spl-cnf/csi-spl" "$T/stub" "$T/home"
printf '{"env":{"dns":{"api_fqdn":"hub.example.com"},"box":{"mesh":{"cidr":"100.64.0.0/10","bootstrap_url":"https://raw.example.com/org/repo","repo_url":"https://git.example.com/org/repo","min_free_gb":10}},"steps":{"060-gcp-vm-satellite":{"box_agent_user":"agt-u"}}}}\n' \
  >"$CO/csi-spl-cnf/csi-spl/prd.env.json"
SHA="$(git -C "$APP_ROOT" rev-parse origin/master)"

# G1
paste_msg() { SNIPPET=do_spl_box_mesh_paste in_orc MESH_CHECKOUT="$CO" APP_PATH="$APP_ROOT" PASTE_BOX_TAG=box3 "PASTE_HOURS=Mon-Fri 09:00-17:00" \
  PASTE_TENANT=t9 PASTE_MOVE_BOX=home-x PASTE_OWNER=Тестер PASTE_SHA="$SHA" "$@"; }
paste_msg PASTE_MOVE_HOST=100.101.9.9 >"$T/msg" 2>&1; rc=$?
LINE="$(grep '^ { u=' "$T/msg")"
[[ $rc -eq 0 ]] && [[ "$LINE" == " { u=https://raw.example.com/org/repo/$SHA/csi-spl-orc/src/bash/features/laptop-box/box-bootstrap.sh; { curl -fsSL \$u || wget -qO- \$u || echo 'echo ГРЕШКА:"* ]] \
  && [[ "$LINE" == *"} 2>/dev/null | bash -s -- "*" JOIN-TOKEN-HERE; }" ]] && grep -q '^1. Отворете Терминал' "$T/msg" && grep -q '^Ако нещо се обърка:' "$T/msg" \
  && grep -q 'я изпратете на Тестер' "$T/msg" && pass "G1 the message: steps, the pinned line, the token slot, the help part" || fail "G1 rc=$rc $(head -c 600 "$T/msg")"
# G2
bad=""
paste_msg >/dev/null 2>&1; [[ $? -eq 2 ]] || bad+=" no-host"
paste_msg PASTE_MOVE_HOST=192.168.0.5 >/dev/null 2>&1; [[ $? -eq 2 ]] || bad+=" lan-host"
paste_msg PASTE_MOVE_HOST=100.101.9.9 PASTE_SHA=0000000000000000000000000000000000000000 >/dev/null 2>&1; [[ $? -eq 2 ]] || bad+=" sha"
paste_msg PASTE_MOVE_HOST=100.101.9.9 PASTE_BOX_TAG='Box 3' >/dev/null 2>&1; [[ $? -eq 2 ]] || bad+=" tag"
[[ -z "$bad" ]] && pass "G2 refused: no mesh address, a LAN address, an unpushed commit, a bad tag" || fail "G2:$bad"
PAYLOAD="$(awk '{print $(NF-2)}' <<<"$LINE")"

# the stubs: the box's tools, the sudo runner, the install step
printf 'PRETTY_NAME=x\nID=debian\nVERSION_ID="12"\nVERSION_CODENAME=bookworm\n' >"$T/os-debian"
cat >"$T/stub/uname" <<'EOF'
#!/bin/sh
echo "${UNAME_S:-Linux}"
EOF
cat >"$T/stub/df" <<'EOF'
#!/bin/sh
printf 'Filesystem 1024-blocks Used Available Capacity Mounted\n/dev/x 100 1 %s 1%% /\n' "${DF_KB:-52428800}"
EOF
cat >"$T/stub/id" <<'EOF'
#!/bin/sh
echo "${ID_GROUPS:-me sudo}"
EOF
cat >"$T/sudo" <<'EOF'
#!/usr/bin/env bash
echo "SUDO $*" >>"$STUB_LOG"
[ "$1" = -p ] && shift 2
[ "$1" = -v ] && exit "${SUDO_RC:-0}"
exec "$@"
EOF
cat >"$T/fetch" <<'EOF'
#!/bin/sh
case "$1" in *version) exit "${HUB_RC:-0}" ;; *) exit "${NET_RC:-0}" ;; esac
EOF
cat >"$T/install" <<'EOF'
#!/usr/bin/env bash
tf="$1"; shift
{ echo "ARGS $*"; echo "TOKEN $(cat "$tf")"; echo "MODE $(stat -c %a "$tf")"; } >>"$STUB_LOG"
[ -n "${INST_OUT:-}" ] && printf '%b\n' "$INST_OUT"
exit "${INST_RC:-0}"
EOF
# the line's own fetchers: curl serves this checkout's script, or both fail
printf '#!/bin/sh\n[ "${CURL_RC:-0}" = 0 ] && cat "%s"; exit ${CURL_RC:-0}\n' "$BOOT" >"$T/stub/curl"
printf '#!/bin/sh\nexit 4\n' >"$T/stub/wget"
chmod +x "$T/stub/"* "$T/sudo" "$T/fetch" "$T/install"
boot() { # <payload> <token> [VAR=v]...
  local p="$1" k="$2"; shift 2
  : >"$T/calls.log"; [[ -n "${KEEP_MARK:-}" ]] || rm -f "$T/mark"
  env PATH="$T/stub:$PATH" HOME="$T/home" STUB_LOG="$T/calls.log" BOOT_OS_RELEASE="$T/os-debian" BOOT_SUDO="$T/sudo" \
    BOOT_FETCH="$T/fetch" BOOT_INSTALL="$T/install" BOOT_MARK="$T/mark" "$@" bash "$BOOT" "$p" "$k" >"$T/o" 2>&1
}
last() { awk 'NF' "$T/o" | tail -n 1; }
TOK="spj1.t9.abcDEF123"
# Cyrillic by its UTF-8 bytes (U+0400..U+04FF lead 0xD0..0xD3): a [А-Я] range is
# locale-bound (glibc 2.43 C.UTF-8: "Invalid collation character", CI's runner)
cyr_ok=1; chk_cyr() { LC_ALL=C grep -q $'[\xd0-\xd3][\x80-\xbf]' <<<"$(last)" && ! grep -qE 'FATAL|Traceback|line [0-9]+:' "$T/o" || cyr_ok=0; chk_role; }
# the owner order: her contact is his name, never a role word ("собственика")
role_ok=1; chk_role() { ! grep -q 'обственик' "${1:-$T/o}" || role_ok=0; }

# G3 -- the line as printed, the token put in its slot
: >"$T/calls.log"; rm -f "$T/mark"
env PATH="$T/stub:$PATH" HOME="$T/home" STUB_LOG="$T/calls.log" BOOT_OS_RELEASE="$T/os-debian" BOOT_SUDO="$T/sudo" BOOT_FETCH="$T/fetch" \
  BOOT_INSTALL="$T/install" BOOT_MARK="$T/mark" bash -c "${LINE/JOIN-TOKEN-HERE/$TOK}" >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 && "$(last)" == ГОТОВО* ]] && grep -qx "ARGS --box-tag box3 --hours Mon-Fri 09:00-17:00 --tenant-id t9 --move-box home-x --move-ssh agt-u@100.101.9.9 --laptop-env prd --mesh 1 --dry-run 0" "$T/calls.log" \
  && grep -qx "TOKEN $TOK" "$T/calls.log" && grep -qx "MODE 600" "$T/calls.log" && ! grep -q "ARGS.*$TOK" "$T/calls.log" \
  && pass "G3 the printed line runs: the payload's values, --mesh 1, the token in a 0600 file only" || fail "G3 rc=$rc $(cat "$T/o" "$T/calls.log")"
chk_cyr
# G4
env PATH="$T/stub:$PATH" HOME="$T/home" CURL_RC=6 bash -c "${LINE/JOIN-TOKEN-HERE/$TOK}" >"$T/o" 2>&1; rc=$?
[[ $rc -eq 1 && "$(awk 'NF' "$T/o" | wc -l)" == 1 && "$(last)" == "ГРЕШКА: Няма интернет"* ]] && pass "G4 no fetch: one Bulgarian line, rc 1" || fail "G4 rc=$rc $(cat "$T/o")"
chk_cyr

# B1
bad=""
boot "$PAYLOAD" "$TOK" UNAME_S=Darwin; [[ $? -eq 3 && "$(last)" == *"Това е Mac"* ]] || bad+=" mac"; chk_cyr
printf 'ID=fedora\nVERSION_ID=40\n' >"$T/os-x"; boot "$PAYLOAD" "$TOK" BOOT_OS_RELEASE="$T/os-x"; [[ $? -eq 3 && "$(last)" == *"не се поддържа"* ]] || bad+=" fedora"; chk_cyr
printf 'ID=debian\nVERSION_ID="10"\n' >"$T/os-x"; boot "$PAYLOAD" "$TOK" BOOT_OS_RELEASE="$T/os-x"; [[ $? -eq 3 && "$(last)" == *"твърде стара"* ]] || bad+=" deb10"; chk_cyr
printf 'ID=ubuntu\nVERSION_ID="20.04"\n' >"$T/os-x"; boot "$PAYLOAD" "$TOK" BOOT_OS_RELEASE="$T/os-x"; [[ $? -eq 3 ]] || bad+=" ub20"
printf 'ID=linuxmint\nID_LIKE="ubuntu debian"\nVERSION_ID="22"\n' >"$T/os-x"; boot "$PAYLOAD" "$TOK" BOOT_OS_RELEASE="$T/os-x"; [[ $? -eq 0 ]] || bad+=" mint"
[[ -z "$bad" ]] && pass "B1 Mac, Fedora, Debian 10, Ubuntu 20.04 refused (3); Mint goes on" || fail "B1:$bad"
# B2
bad=""
boot "${PAYLOAD:0:${#PAYLOAD}-30}${PAYLOAD: -12}" "$TOK"; [[ $? -eq 2 && "$(last)" == *"не е поставена изцяло"* ]] || bad+=" mid-cut"; chk_cyr
boot "${PAYLOAD%.*}" "$TOK"; [[ $? -eq 2 && "$(last)" == *"не е поставена изцяло"* ]] || bad+=" no-crc"
boot "" ""; [[ $? -eq 2 && "$(last)" == *"не е поставена изцяло"* ]] || bad+=" empty"
boot "$PAYLOAD" ""; [[ $? -eq 2 && "$(last)" == *"липсва кодът"* ]] || bad+=" no-token"; chk_cyr
boot "$PAYLOAD" JOIN-TOKEN-HERE; [[ $? -eq 2 && "$(last)" == *"липсва кодът"* ]] || bad+=" placeholder"
[[ -z "$bad" && ! -s "$T/calls.log" ]] && pass "B2 a cut line or no token: one line, rc 2, nothing called" || fail "B2:$bad $(cat "$T/calls.log")"
# B3
bad=""
boot "$PAYLOAD" "$TOK" DF_KB=1048576; [[ $? -eq 5 && "$(last)" == *"Дискът е почти пълен"* ]] || bad+=" disk"; chk_cyr
boot "$PAYLOAD" "$TOK" NET_RC=6; [[ $? -eq 6 && "$(last)" == *"Няма връзка с интернет"* ]] || bad+=" net"; chk_cyr
boot "$PAYLOAD" "$TOK" HUB_RC=7; [[ $? -eq 7 && "$(last)" == *"Сървърът на флота"* ]] || bad+=" hub"; chk_cyr
[[ -z "$bad" ]] && pass "B3 full disk 5, no internet 6, hub down 7" || fail "B3:$bad"
# B4
bad=""
boot "$PAYLOAD" "$TOK" SUDO_RC=1; [[ $? -eq 9 && "$(last)" == *"Паролата не е приета"* ]] || bad+=" pass"; chk_cyr
boot "$PAYLOAD" "$TOK" SUDO_RC=1 ID_GROUPS="me users"; [[ $? -eq 8 && "$(last)" == *"няма администраторски права"* ]] || bad+=" nosudo"; chk_cyr
[[ -z "$bad" ]] && ! grep -q ARGS "$T/calls.log" && pass "B4 wrong password 9, not a sudoer 8, no install" || fail "B4:$bad"
# B5
bad=""
boot "$PAYLOAD" "$TOK" INST_RC=4 INST_OUT='To authenticate, visit:\n\n\thttps://login.example.com/a/k1\n\nWAIT https://login.example.com/a/k1'
[[ $? -eq 4 && "$(last)" == *"още не е потвърден"* && "$(grep -c 'https://login.example.com/a/k1' "$T/o")" == 1 ]] || bad+=" wait"; chk_cyr
boot "$PAYLOAD" "$TOK" INST_RC=20; [[ $? -eq 1 && "$(last)" == *"Изтеглянето на програмите"* ]] || bad+=" apt"; chk_cyr
boot "$PAYLOAD" "$TOK" INST_RC=1 INST_OUT='FATAL spool-install as agt-u failed (exit 5)'; [[ $? -eq 1 && "$(last)" == *"не беше приет във флота"* ]] || bad+=" join"; chk_cyr
rm -f "$T/home/spl-box-install.log"
boot "$PAYLOAD" "$TOK" INST_RC=1 INST_OUT='FATAL spool-install as agt-u failed (exit 4)'; [[ $? -eq 1 && "$(last)" == *"Нещо се обърка"* ]] || bad+=" seated-cli"; chk_cyr
rm -f "$T/home/spl-box-install.log"
boot "$PAYLOAD" "$TOK" INST_RC=1; [[ $? -eq 1 && "$(last)" == *"Нещо се обърка"* ]] || bad+=" other"; chk_cyr
[[ -z "$bad" && ! -e "$T/mark" ]] && pass "B5 the install's exits: approval URL once, wait 4, apt, join (install.sh 5), paste again (install.sh 4), other" || fail "B5:$bad"
SNIPPET='spl_mesh_paste_payload "$SHA" /srv/org/app prd box3 "Mon-Fri 09:00-17:00" t9 home-x agt-u@100.101.9.9 hub.example.com' \
  in_orc MESH_CHECKOUT="$CO" MESH_ENV=prd SHA="$SHA" PASTE_DRY=1 >"$T/dp" 2>&1
boot "$(cat "$T/dp")" ""; rc=$?
[[ $rc -eq 0 && "$(last)" == *"пробен режим"* && ! -e "$T/mark" ]] && grep -q -- '--dry-run 1' "$T/calls.log" && pass "B5 a dry payload: no token needed, --dry-run 1, no marker" || fail "B5 dry rc=$rc $(cat "$T/o")"
# B6
boot "$PAYLOAD" "$TOK" INST_OUT='OK for the workspace admin: ssh-ed25519 AAAAk1 spl-laptop-box:box3\nOK   and the move key: ssh-ed25519 AAAAk2 spl-laptop-box-move:box3'; rc=$?
[[ $rc -eq 0 && "$(cat "$T/mark")" == "$SHA" && "$(wc -l <"$T/home/spl-box-keys.txt")" == 2 ]] && grep -q '^    ssh-ed25519 AAAAk2' "$T/o" \
  && pass "B6 done: the keys shown and kept, the marker written" || fail "B6 rc=$rc $(cat "$T/o")"
KEEP_MARK=1 boot "$PAYLOAD" "$TOK"; rc=$?
[[ $rc -eq 0 && "$(last)" == *"вече е инсталиран"* ]] && ! grep -qE 'SUDO|ARGS' "$T/calls.log" && grep -q AAAAk1 "$T/o" \
  && pass "B6 second paste: nothing run, rc 0" || fail "B6 again rc=$rc $(cat "$T/calls.log")"
# G5 -- a paste cut anywhere is an unfinished command (bash waits at >), never
# a silent half run such as the bare assignment of a cut url
cut_ok=""; [[ -n "$LINE" ]] || cut_ok=" empty"
for ((i = 2; i < ${#LINE}; i++)); do
  bash -n -c "${LINE:0:i}" 2>/dev/null && { cut_ok+=" $i"; [[ ${#cut_ok} -gt 40 ]] && break; }
done
bash -n -c "$LINE" 2>/dev/null || cut_ok+=" whole"
[[ -z "$cut_ok" ]] && pass "G5 every part of the line short of the whole is unfinished; the whole line parses" || fail "G5 complete at:$cut_ok"

# B8
bad=""; WHO="на човека, който ви е изпратил командата"
boot "$PAYLOAD" "$TOK" UNAME_S=Darwin; [[ $? -eq 3 && "$(last)" == *"на Тестер." ]] || bad+=" mac-name"; chk_cyr
boot "${PAYLOAD%.*}" "$TOK" UNAME_S=Darwin; [[ $? -eq 3 && "$(last)" == *"Това е Mac"*"$WHO." ]] || bad+=" mac-cut"; chk_cyr
printf 'ID=debian\nVERSION_ID="10"\n' >"$T/os-old"; boot "${PAYLOAD:0:40}" "" BOOT_OS_RELEASE="$T/os-old"; [[ $? -eq 3 && "$(last)" == *"твърде стара"*"$WHO." ]] || bad+=" old-cut"; chk_cyr
boot "" "" BOOT_OS_RELEASE="$T/os-old"; [[ $? -eq 3 && "$(last)" == *"$WHO." ]] || bad+=" old-empty"; chk_cyr
SNIPPET=do_spl_box_mesh_paste in_orc MESH_CHECKOUT="$CO" APP_PATH="$APP_ROOT" PASTE_BOX_TAG=box3 "PASTE_HOURS=Mon-Sun 00:00-23:59" PASTE_TENANT=t9 \
  PASTE_MOVE_BOX=home-x PASTE_MOVE_HOST=100.101.9.9 PASTE_SHA="$SHA" >"$T/msg0" 2>&1 || bad+=" msg-rc"
chk_role "$T/msg0"; grep -q "$WHO" "$T/msg0" || bad+=" msg-who"
boot "$(grep '^ { u=' "$T/msg0" | awk '{print $(NF-2)}')" "$TOK" INST_RC=4 INST_OUT='To authenticate, visit:\n\n\thttps://login.example.com/a/k2'
[[ $? -eq 4 && "$(last)" == *"не е потвърден от човека"* ]] || bad+=" wait-who"; chk_cyr
# the name or the phrase ends its sentence, so a long phrase never splits a verb from its object
grep -qx "Изпратете този линк $WHO. След това изчакайте потвърждението (до 5 минути):" "$T/o" || bad+=" approve-who"
grep -qx "5. Ако се появи линк, изпратете го $WHO. След това изчакайте потвърждението." "$T/msg0" || bad+=" step5-who"
[[ -z "$bad" ]] && (( role_ok )) && pass "B8 no role word: the payload's name on a Mac, the sender phrase for a cut paste and a message without a name" \
  || fail "B8:$bad role_ok=$role_ok $(last)"
# B7
(( cyr_ok )) && pass "B7 every run ends in a Bulgarian line, no FATAL or trace" || fail "B7 a run did not end in Bulgarian"

echo "spl-box-bootstrap: $fails failure(s)"
exit $(( fails > 0 ))

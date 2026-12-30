#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_laptop_box_install (SPL-6680, spec 037 "Laptop box"): a member's
#          Debian laptop as a fleet worker box, one line. Everything runs in a
#          mktemp root with stubs: no apt, no user, no sudo, no hub.
#   1. the hours window: valid forms -> systemd days + start + end; a window
#      that ends before it starts, a 9:00 hour, a bad day -> exit 2
#   2. bad values are refused before anything runs (exit 2): tag, hours,
#      tenant, env, agent cap, move box, member user, ask way, ask person
#   2b. LAPTOP_TZ (SPL-7985): the laptop's own zone by default (the link, else
#      the name file), the flag wins; none found, unknown or no zone file -> exit 2
#   3. not Debian -> exit 3, nothing run
#   4. DRY_RUN (default): the root plan (packages, the agents' user with a
#      locked password and no sudo group, box.env, laptop-box.env with the
#      hours, the cap and the move box; her controls and pop-up root-owned,
#      the tick timer as the agents' user, the pop-up only in her session),
#      the hub from the cnf, no root call, no install call
#   5. DRY_RUN=0: the root runner gets the same plan; install.sh runs as the
#      agent user with --cli claude --fleet and the tag; the token reaches it
#      through SPOOL_JOIN_TOKEN only, never an argv or a log, and no file
#      under the test root holds it afterwards
#   6. no token -> exit 2, nothing run as root
#   7. a failing install.sh -> exit 1, the token file still removed
#   4b. the root plan also makes the services' var log dir and their
#      <checkout>-desk-cron worktree (as the agents' user)
#   W3-W7 (R7 a-664 on cf385342c): her config root's under /etc, files 0644,
#      the tick's UMask; the token prompt only with a tty on stdin (a pty
#      via script(1)); the hours: wrap-around, lists, C locale; no member,
#      no user units
#   8. the fleet services step (desk reconcile + spawn receiver, as the
#      agents' user, no prd probe): run after install.sh; its failure -> exit 1
#   W1 (R7 a-736): the agents' user's tools dir (yq, go) on the PATH of both
#      units and of the services step, and at the head of its crontab
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
export IN_ORC_RUN="spl-laptop-box-install provision-spool-root"

CO="$T/co"; mkdir -p "$CO/csi-spl-cnf/csi-spl" "$CO/csi-spl-orc"
printf '{"env":{"dns":{"api_fqdn":"hub.example.com"},"box":{"spool_root":"%s/spool","spool_root_group":"grp-x"},"steps":{"060-gcp-vm-satellite":{"box_agent_user":"agt-u"}}}}\n' "$T" \
  >"$CO/csi-spl-cnf/csi-spl/prd.env.json"
: >"$T/debian_version"
# the laptop's own zone: never this box's
ln -s /usr/share/zoneinfo/Europe/Helsinki "$T/localtime"; export LAPTOP_LOCALTIME="$T/localtime" LAPTOP_TIMEZONE_FILE="$T/timezone"
cat >"$T/rootrun" <<'EOF'
#!/usr/bin/env bash
for c in "$@"; do echo "$c" >>"$ROOTLOG"; done
EOF
cat >"$T/install.sh" <<'EOF'
#!/usr/bin/env bash
{ echo "ARGS $*"; echo "TOKEN ${SPOOL_JOIN_TOKEN:-}"; echo "HUB $SPOOL_HUB_URL"; echo "TF_LEFT $( [ -e "$TOKEN_FILE" ] && echo yes || echo no)"; } >>"$INSTLOG"
exit "${INST_RC:-0}"
EOF
# the agents' user's crontab: a file (never the real one of whoever runs this),
# replaced only once stdin is read, like crontab(1): -l reads it in the same pipe
cat >"$T/crontab" <<EOF
#!/usr/bin/env bash
if [ "\$1" = -l ]; then cat "$T/ct" 2>/dev/null; else cat >"$T/ct.new" && mv -f "$T/ct.new" "$T/ct"; fi
EOF
chmod +x "$T/rootrun" "$T/install.sh" "$T/crontab"
run_install() {
  : >"$T/root.log"; : >"$T/inst.log"
  SNIPPET=do_spl_laptop_box_install in_orc LAPTOP_CHECKOUT="$CO" LAPTOP_OS_RELEASE="${OSREL:-$T/debian_version}" \
    LAPTOP_ROOT_RUN="$T/rootrun" LAPTOP_AS_USER=env LAPTOP_INSTALL_SH="$T/install.sh" \
    LAPTOP_SERVICES_CMD='echo "SVC $ENV $TENANT_ID $DESK_CRON_PROBE $DRY_RUN" >>"$INSTLOG"; exit ${SVC_RC:-0}' \
    LAPTOP_CRONTAB="$T/crontab" ROOTLOG="$T/root.log" INSTLOG="$T/inst.log" TMPDIR="$T" "$@" >"$T/o" 2>&1
}
OK=(BOX_TAG=lap-a "HOURS=Mon-Fri 09:00-17:00" TENANT_ID=t9 MOVE_BOX=home LAPTOP_MEMBER=mem)

# 1
src() { bash -c 'do_log(){ :; }; source "$1"; shift; spl_laptop_hours_parse "$1"' _ "$PROJ_ROOT/lib/bash/funcs/spl-laptop-box.func.sh" "$1"; }
[[ "$(src 'Mon-Fri 09:00-17:00')" == "Mon..Fri 09:00 17:00" ]] && pass "1 Mon-Fri window" || fail "1 Mon-Fri window: $(src 'Mon-Fri 09:00-17:00')"
[[ "$(src 'Mon,Wed-Fri 08:30-16:00')" == "Mon,Wed..Fri 08:30 16:00" ]] && pass "1 list + range" || fail "1 list + range"
bad=0; for h in 'Mon-Fri 17:00-09:00' 'Mon 09:00-09:00' 'Mon-Fri 9:00-17:00' 'Xyz 09:00-10:00' ''; do src "$h" >/dev/null; [[ $? -eq 2 ]] || bad=1; done
(( bad == 0 )) && pass "1 bad windows exit 2" || fail "1 a bad window was taken"
# W5: a wrap-around range, a list after it, and the weekday in the C locale
inh() { TZ=UTC bash -c 'do_log(){ :; }; source "$1"; spl_laptop_in_hours "$2" "$3"' _ "$PROJ_ROOT/lib/bash/funcs/spl-laptop-box.func.sh" "$1" "$(TZ=UTC date -d "$2" +%s)"; echo $?; }
w5="$(inh 'Fri-Mon 09:00-17:00' '2026-11-28 10:00')$(inh 'Fri-Mon 09:00-17:00' '2026-11-30 10:00')$(inh 'Fri-Mon 09:00-17:00' '2026-11-25 10:00')"
w5+="$(inh 'Fri-Mon,Wed 09:00-17:00' '2026-12-01 10:00')$(inh 'Fri-Mon,Wed 09:00-17:00' '2026-11-25 10:00')$(inh 'Mon-Fri 09:00-17:00' '2026-11-27 18:00')"
[[ "$w5" == "001101" ]] && pass "1 W5 hours: Fri-Mon takes Sat and Mon, not Wed; ,Wed after it not Tue" || fail "1 W5 hours: $w5 (want 001101)"
# W5 locale case: an installed bg/de/fr locale, else one built here with
# localedef (no root; LOCPATH). CI forbids a SKIP, so a box that can build
# none fails this case instead of skipping it.
nl="$(grep -m 1 -iE '^(bg_BG|de_DE|fr_FR)\.utf-?8$' <<<"$(locale -a 2>/dev/null)")"; lp=""
if [[ -z "$nl" ]] && mkdir -p "$T/loc" && localedef -i de_DE -f UTF-8 "$T/loc/de_DE.UTF-8" >/dev/null 2>&1; then nl=de_DE.UTF-8; lp="$T/loc"; fi
if [[ -n "$nl" ]] && [[ "$(LOCPATH="$lp" LC_ALL="$nl" date -d 2026-11-27 +%A)" != Friday ]]; then
  r="$(LOCPATH="$lp" LC_ALL="$nl" inh 'Mon-Fri 09:00-17:00' '2026-11-27 10:00')"; [[ "$r" == 0 ]] && pass "1 W5 hours under $nl" || fail "1 W5 hours under $nl: $r"
else fail "1 W5 locale case: no bg/de/fr UTF-8 locale and localedef could not build de_DE (install the locales package)"; fi

# 2
for kv in BOX_TAG=Lap_A "HOURS=Mon 18:00-08:00" TENANT_ID=T1 LAPTOP_ENV=stage AGENT_MAX=0 MOVE_BOX=Home "LAPTOP_MEMBER=a b" LAPTOP_ASK=sms LAPTOP_ASK_HUM=bob LAPTOP_TZ=Europe/Nowhere "LAPTOP_TZ=../../../etc/passwd"; do
  run_install "${OK[@]}" "$kv"; rc=$?
  [[ $rc -eq 2 && ! -s "$T/root.log" ]] && pass "2 refused: $kv" || fail "2 $kv: rc=$rc $(head -2 "$T/o")"
done

# 2b (SPL-7985)
envtz() { grep -o "'LAPTOP_TZ=[^']*'" "$T/o"; }
run_install "${OK[@]}" TZ=America/New_York; a="$(envtz)"
run_install "${OK[@]}" LAPTOP_TZ=Europe/Sofia; b="$(envtz)"
echo Asia/Tokyo >"$T/timezone"; : >"$T/lt.copy"; run_install "${OK[@]}" LAPTOP_LOCALTIME="$T/lt.copy"; c="$(envtz)"
rm -f "$T/timezone"; run_install "${OK[@]}" LAPTOP_LOCALTIME="$T/lt.copy"; rc=$?
[[ "$a $b $c" == "'LAPTOP_TZ=Europe/Helsinki' 'LAPTOP_TZ=Europe/Sofia' 'LAPTOP_TZ=Asia/Tokyo'" ]] && pass "2b LAPTOP_TZ recorded: the laptop's own, the flag, the name file" || fail "2b LAPTOP_TZ: $a $b $c"
[[ $rc -eq 2 && ! -s "$T/root.log" ]] && grep -q "FATAL LAPTOP_TZ" "$T/o" && pass "2b no zone found: exit 2, never UTC" || fail "2b no zone: rc=$rc $(head -2 "$T/o")"

mkdir -p "$T/zi/Europe"; cp /usr/share/zoneinfo/Europe/Helsinki "$T/zi/Europe/Helsinki"; echo "# not a zone" >"$T/zi/leapseconds"
run_install "${OK[@]}" TZDIR="$T/zi" LAPTOP_TZ=Europe/Helsinki; r1=$?; run_install "${OK[@]}" TZDIR="$T/zi" LAPTOP_TZ=leapseconds; rc=$?
[[ $r1 -eq 0 && $rc -eq 2 && ! -s "$T/root.log" ]] && grep -q "FATAL LAPTOP_TZ" "$T/o" && pass "2b a file of the zone folder that is no zone: exit 2" || fail "2b leapseconds: rc=$r1/$rc $(head -2 "$T/o")"

# 3
OSREL="$T/nope" run_install "${OK[@]}"; rc=$?
[[ $rc -eq 3 && ! -s "$T/root.log" ]] && pass "3 not Debian: exit 3" || fail "3 not Debian: rc=$rc"

# 4
VARD="${CO%/*}"; VARD="${VARD%/*}"; VARD="${VARD%/*}/var/$(basename "$(dirname "$CO")")/${CO##*/}"
run_install "${OK[@]}"; rc=$?
o="$(cat "$T/o")"
if [[ $rc -eq 0 && ! -s "$T/root.log" && ! -s "$T/inst.log" ]] \
  && grep -q "useradd -m -s /bin/bash 'agt-u' && passwd -l 'agt-u'" <<<"$o" \
  && ! grep -qE 'usermod -aG (sudo|adm)' <<<"$o" \
  && grep -q "SPOOL_BOX_TAG=lap-a" <<<"$o" && grep -q "SPOOL_FLEET_TENANT=t9" <<<"$o" \
  && grep -q "LAPTOP_HOURS=Mon-Fri 09:00-17:00' 'LAPTOP_AGENT_MAX=4'" <<<"$o" \
  && grep -q "'LAPTOP_MOVE_BOX=home' 'LAPTOP_MEMBER=mem' 'LAPTOP_ASK=wui'" <<<"$o" && grep -q "usermod -aG 'grp-x' 'mem'" <<<"$o" \
  && grep -q "'User=agt-u'" <<<"$o" && grep -q "'ExecStart=$CO/csi-spl-orc/run -a do_spl_laptop_box_tick'" <<<"$o" \
  && grep -q "'ConditionUser=mem'" <<<"$o" && grep -q "install -o root -g root -m 0755 '$CO/csi-spl-orc/src/bash/features/laptop-box/laptop-box-ctl.sh' /usr/local/bin/spl-laptop-box" <<<"$o" \
  && grep -q "systemctl enable --now spl-laptop-box-tick.timer" <<<"$o" \
  && grep -q "install -d -o 'agt-u' -g 'grp-x' -m 2770 '$T/spool'" <<<"$o" \
  && grep -qF ">'/etc/spl-laptop-box/laptop-box.env' && chown 'root:root' '/etc/spl-laptop-box/laptop-box.env' && chmod 0644" <<<"$o" \
  && grep -qF ">'$T/spool/box.env' && chown 'root:grp-x'" <<<"$o" && ! grep -q "chmod 0664" <<<"$o" && grep -q "'UMask=0007'" <<<"$o" && grep -qF '%h/.local/share/spool-agent/tools/bin:' <<<"$o" \
  && grep -q "apt-get update" <<<"$o" \
  && grep -qF "install -d -o 'agt-u' -g 'grp-x' -m 2775 '$VARD'" <<<"$o" \
  && grep -qF "[ -e '$CO-desk-cron/.git' ] || { install -d -o 'agt-u' -g 'agt-u' '$CO-desk-cron' && runuser -u 'agt-u' -- git -C '$CO' worktree add -q --detach '$CO-desk-cron' origin/master; }" <<<"$o" \
  && grep -q "hub https://hub.example.com" <<<"$o"; then pass "4 dry run: the plan, nothing run"
else fail "4 dry run: rc=$rc"; echo "$o"; fi

# 5
SECRET="spj1.t9.secret-$$"
run_install "${OK[@]}" DRY_RUN=0 SPOOL_JOIN_TOKEN="$SECRET"; rc=$?
if [[ $rc -eq 0 ]] && grep -q "useradd" "$T/root.log" \
  && grep -qx "ARGS --cli claude --fleet --env prd --tenant t9 --box lap-a" "$T/inst.log" \
  && grep -qx "TOKEN $SECRET" "$T/inst.log" && grep -qx "TF_LEFT no" "$T/inst.log" && grep -qx "SVC prd t9 0 0" "$T/inst.log" \
  && ! grep -q "$SECRET" "$T/root.log" "$T/o" && ! grep -q "ARGS.*$SECRET" "$T/inst.log" \
  && [[ -z "$(grep -rl --exclude=inst.log -- "$SECRET" "$T")" ]]; then pass "5 real run: root plan, install as user, token by file only"
else fail "5 real run: rc=$rc"; cat "$T/o" "$T/inst.log"; fi

# 6
run_install "${OK[@]}" DRY_RUN=0 SPOOL_JOIN_TOKEN= </dev/null; rc=$?
[[ $rc -eq 2 && ! -s "$T/root.log" ]] && pass "6 no token: exit 2, nothing as root" || fail "6 no token: rc=$rc"

# W4: a controlling terminal but stdin not one: no read from /dev/tty, no hang
if command -v script >/dev/null; then
  w4="$(env -u SPOOL_JOIN_TOKEN timeout 15 script -qec "bash -c 'do_log(){ :; }; source $PROJ_ROOT/lib/bash/funcs/spl-laptop-box.func.sh; t=\$(spl_laptop_read_token </dev/null); echo W4rc=\$? len=\${#t}'" /dev/null 2>&1 < <(sleep 30))"; w4rc=$?
  [[ $w4rc -eq 0 ]] && grep -q "W4rc=0 len=0" <<<"$w4" && pass "6 W4 token: a tty but stdin /dev/null -> no prompt, no hang" || fail "6 W4 token: rc=$w4rc $w4"
else echo "SKIP: 6 W4: no script(1) for a pty"; fi

# 7
run_install "${OK[@]}" DRY_RUN=0 SPOOL_JOIN_TOKEN="$SECRET" INST_RC=5; rc=$?
[[ $rc -eq 1 && -z "$(grep -rl --exclude=inst.log -- "$SECRET" "$T")" ]] && pass "7 install fails: exit 1, token file gone" || fail "7 install fails: rc=$rc"

# 8
run_install "${OK[@]}" DRY_RUN=0 SPOOL_JOIN_TOKEN="$SECRET" SVC_RC=3; rc=$?
[[ $rc -eq 1 ]] && grep -q "the fleet services as agt-u failed (exit 3)" "$T/o" && pass "8 a failing services step: exit 1, named" || fail "8 services rc=$rc"

# W1 (R7 a-736): yq and go live in the agents' user's tools dir only. Both
# units have it on PATH; the services step runs with it on PATH and writes
# PATH + DESK_CRON_PATH_EXTRA at the head of its crontab, other lines kept
run_install "${OK[@]}"; up="'Environment=PATH=%h/.local/bin:%h/.local/share/spool-agent/tools/bin:%h/.local/share/spool-agent/tools/go/bin:"
[[ "$(grep -cF "$up" "$T/o")" == 2 ]] && grep -F "spl-laptop-box-login.service" "$T/o" | grep -F "$up" >/dev/null \
  && pass "8 W1 units: the tick and the login pull have the tools dir on PATH" || fail "8 W1 units: $(grep -cF "$up" "$T/o") unit(s) with the tools dir"
printf 'PATH=/old\n*/5 * * * * job # other-tag\n' >"$T/ct"; tb="$HOME/.local/share/spool-agent/tools"
run_install "${OK[@]}" DRY_RUN=0 SPOOL_JOIN_TOKEN="$SECRET" LAPTOP_SERVICES_CMD='echo "SVCPATH $PATH" >>"$INSTLOG"'; rc=$?
if [[ $rc -eq 0 ]] && grep -q "^SVCPATH $HOME/.local/bin:$tb/bin:$tb/go/bin:" "$T/inst.log" \
  && [[ "$(sed -n 1p "$T/ct")" == "PATH=$HOME/.local/bin:$tb/bin:$tb/go/bin:"* && "$(sed -n 2p "$T/ct")" == "DESK_CRON_PATH_EXTRA=$tb/bin:$tb/go/bin" ]] \
  && ! grep -qx "PATH=/old" "$T/ct" && grep -qx "\*/5 \* \* \* \* job # other-tag" "$T/ct"; then pass "8 W1 services: the tools dir on PATH and at the head of the crontab"
else fail "8 W1 services: rc=$rc"; cat "$T/inst.log" "$T/ct"; fi

# W6: every install flag is a flag (one @param per variable), through ./run
w6="$(cd "$PROJ_ROOT" && LAPTOP_OS_RELEASE="$T/debian_version" ./run -a do_spl_laptop_box_install --laptop-checkout "$CO" --box-tag lap-a \
  --hours "Mon-Fri 09:00-17:00" --tenant-id t9 --move-box home --laptop-member mem --laptop-ask wui --laptop-ask-channel lap-ch \
  --laptop-ask-from c-200 --laptop-ask-hum HUM-24 --agent-max 2 2>&1)"; rc=$?
[[ $rc -eq 0 ]] && grep -q "'LAPTOP_ASK_CHANNEL=lap-ch' 'LAPTOP_ASK_FROM=c-200' 'LAPTOP_ASK_HUM=HUM-24'" <<<"$w6" && grep -q "'LAPTOP_AGENT_MAX=2'" <<<"$w6" \
  && pass "9 W6 flags: --laptop-ask-from / --laptop-ask-hum reach laptop-box.env" || fail "9 W6 flags: rc=$rc $(grep -m1 FATAL <<<"$w6")"

# W7: no member: no user units, nothing enabled for every user
run_install BOX_TAG=lap-a "HOURS=Mon-Fri 09:00-17:00" TENANT_ID=t9 MOVE_BOX=home LAPTOP_MEMBER= SUDO_USER=; rc=$?
[[ $rc -eq 0 ]] && ! grep -q "ConditionUser\|spl-laptop-box-ask" "$T/o" && grep -q "enable --now spl-laptop-box-tick.timer" "$T/o" \
  && pass "9 W7 no member: no ask units" || fail "9 W7: rc=$rc $(grep -c ConditionUser "$T/o")"

# 10 (SPL-7797, row A4): --mesh 1 joins the mesh once, as a pulling box named
# by its tag, before the root plan writes the timers; without it nothing
# changes; its exit 4 (not approved yet) ends the install before any root call
printf '#!/usr/bin/env bash\necho "MESH role=$MESH_ROLE cmd=$MESH_CMD host=$MESH_HOSTNAME env=$MESH_ENV dry=$DRY_RUN" >>"$ROOTLOG"; exit ${MESH_RC:-0}\n' >"$T/meshstub"
chmod +x "$T/meshstub"
run_install "${OK[@]}" MESH=1 LAPTOP_MESH_CMD="$T/meshstub"; rc=$?
[[ $rc -eq 0 && "$(grep -c '^MESH ' "$T/root.log")" == 1 ]] && grep -q '^MESH role=box cmd=join host=lap-a env=prd dry=1$' "$T/root.log" \
  && pass "10 --mesh 1 dry run: the join planned once, as box lap-a, dry" || fail "10 mesh dry: rc=$rc $(cat "$T/root.log")"
run_install "${OK[@]}" MESH=1 DRY_RUN=0 SPOOL_JOIN_TOKEN=tok LAPTOP_MESH_CMD="$T/meshstub"; rc=$?
m="$(grep -n '^MESH ' "$T/root.log" | cut -d: -f1)"; t="$(grep -n 'enable --now spl-laptop-box-tick.timer' "$T/root.log" | cut -d: -f1)"
[[ $rc -eq 0 && "$(grep -c '^MESH ' "$T/root.log")" == 1 && -n "$t" && "$m" -lt "$t" ]] && grep -q 'dry=0$' "$T/root.log" \
  && pass "10 --mesh 1: the join once, before the timers" || fail "10 mesh order: rc=$rc mesh@$m timer@$t"
run_install "${OK[@]}" MESH=1 DRY_RUN=0 SPOOL_JOIN_TOKEN=tok MESH_RC=4 LAPTOP_MESH_CMD="$T/meshstub"; rc=$?
[[ $rc -eq 4 && "$(wc -l <"$T/root.log")" == 1 && ! -s "$T/inst.log" ]] && pass "10 not approved yet -> 4, no root plan, no install" || fail "10 mesh 4: rc=$rc $(cat "$T/root.log")"
run_install "${OK[@]}" DRY_RUN=0 SPOOL_JOIN_TOKEN=tok LAPTOP_MESH_CMD="$T/meshstub"; rc=$?
[[ $rc -eq 0 ]] && ! grep -q '^MESH ' "$T/root.log" && pass "10 without --mesh: no join" || fail "10 no mesh: rc=$rc"
run_install "${OK[@]}" MESH=2; rc=$?
[[ $rc -eq 2 ]] && pass "10 MESH=2 -> 2" || fail "10 MESH=2 rc=$rc"

echo "=== spl-laptop-box-install: $fails failure(s) ==="
(( fails == 0 ))

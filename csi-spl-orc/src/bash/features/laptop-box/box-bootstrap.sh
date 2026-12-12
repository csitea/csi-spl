#!/usr/bin/env bash
#------------------------------------------------------------------------------
# box-bootstrap.sh <payload> [<join token>] - the ONE line the person at a new
# box pastes (SPL-7797, spec 058 third-box-tunnel-plan.md section 8): it needs
# nothing installed or checked out. do_spl_box_mesh_paste prints the line:
#   { u=<raw url of this file at a pinned sha>; { curl -fsSL $u || wget -qO- $u ||
#   echo '<no-internet line>'; } 2>/dev/null | bash -s -- <payload> <token>; }
# The payload is base64 of KEY=value lines (the values of the install line,
# baked in by the generator) plus ".<cksum>", so a line pasted only in part is
# refused. In order: the OS (Debian or Ubuntu, never a Mac), the payload and
# the token, free disk, the internet, the hub; her sudo password once; then,
# as root: git, python3, curl; the checkout at the pinned sha; and
# do_spl_laptop_box_install --mesh 1 with the payload's values. Every failure
# ends in ONE Bulgarian line naming her next step; the detail goes to
# ~/spl-box-install.log. A box it already finished is left as it is.
# The script arrives on stdin: everything runs in main, on the last line, and
# no child reads stdin.
# Env (tests): BOOT_OS_RELEASE, BOOT_MARK (the done marker), BOOT_FETCH (the
# url fetcher), BOOT_SUDO (the root runner), BOOT_INSTALL (the install step).
#------------------------------------------------------------------------------
set -uo pipefail

# boot_txt <key>: her line, in Bulgarian; <O> is the owner's name from the
# payload, else "the person who sent you the command" (never a role word).
boot_txt() {
  local o="${P_OWNER:-човека, който ви е изпратил командата}" t
  # shellcheck disable=SC1111 # Bulgarian quotes „ “ in her text
  case "$1" in
    start) t="Започва инсталирането на компютъра за агентите. Отнема около 10-20 минути. Не затваряйте прозореца." ;;
    s1) t="[1/4] Проверка на компютъра..." ;;
    s2) t="[2/4] Въведете паролата, с която влизате в компютъра, и натиснете Enter. Докато пишете, нищо не се показва - това е нормално." ;;
    s3) t="[3/4] Изтегляне на необходимите програми..." ;;
    s4) t="[4/4] Инсталиране и свързване (най-дългата стъпка)..." ;;
    approve) t="Изпратете този линк на <O>. След това изчакайте потвърждението (до 5 минути):" ;;
    keys) t="Ключове за <O> (запазени и във файла spl-box-keys.txt в домашната ви папка):" ;;
    "done") t="ГОТОВО. Направете снимка на този прозорец и я изпратете на <O>." ;;
    again) t="ГОТОВО. Този компютър вече е инсталиран - няма какво да се прави." ;;
    dry) t="ГОТОВО (пробен режим): проверките минаха, нищо не е инсталирано." ;;
    mac) t="ГРЕШКА: Това е Mac, а инсталацията е само за Linux (Debian или Ubuntu). Изпратете снимка на този прозорец на <O>." ;;
    os) t="ГРЕШКА: Тази система не се поддържа (нужен е Debian или Ubuntu Linux). Изпратете снимка на този прозорец на <O>." ;;
    old) t="ГРЕШКА: Версията на системата е твърде стара (нужни са Debian 11 или Ubuntu 22.04 и по-нови). Изпратете снимка на този прозорец на <O>." ;;
    cut) t="ГРЕШКА: Командата не е поставена изцяло. Копирайте отново цялата команда от съобщението и я поставете пак." ;;
    token) t="ГРЕШКА: В командата липсва кодът за достъп. Поискайте нова команда от <O>." ;;
    disk) t="ГРЕШКА: Дискът е почти пълен. Освободете място (например изтрийте стари файлове от папката „Изтегляния“) и поставете командата отново." ;;
    net) t="ГРЕШКА: Няма връзка с интернет. Проверете Wi-Fi или кабела и поставете командата отново." ;;
    hub) t="ГРЕШКА: Сървърът на флота не отговаря. Опитайте отново след 10 минути; ако пак не стане, изпратете снимка на този прозорец на <O>." ;;
    nosudo) t="ГРЕШКА: Вашият потребител няма администраторски права на този компютър. Изпратете снимка на този прозорец на <O>." ;;
    pass) t="ГРЕШКА: Паролата не е приета. Поставете командата отново и въведете внимателно паролата, с която влизате в компютъра." ;;
    apt) t="ГРЕШКА: Изтеглянето на програмите не успя. Проверете интернета, рестартирайте компютъра и поставете командата отново." ;;
    wait) t="СПРЯНО: Компютърът още не е потвърден от <O>. Когато ви кажат, че е готово, поставете същата команда отново." ;;
    join) t="ГРЕШКА: Компютърът не беше приет във флота (кодът за достъп може да е използван или изтекъл). Поискайте нова команда от <O>." ;;
    *) t="ГРЕШКА: Нещо се обърка. Поставете командата отново; ако грешката се повтори, изпратете снимка на този прозорец на <O>." ;;
  esac
  printf '%s\n' "${t//<O>/$o}"
}

# say <text>: to her and to the log; bye <key> [rc]: her last line, then exit.
say() { printf '%s\n' "$*"; printf '%s\n' "$*" >>"$LOG" 2>/dev/null || true; }
bye() { say ""; say "$(boot_txt "$1")"; exit "${2:-1}"; }

# boot_fetch <url>: the url's body on stdout (curl, else wget).
boot_fetch() {
  [[ -z "${BOOT_FETCH:-}" ]] || { $BOOT_FETCH "$1"; return; }
  if command -v curl >/dev/null; then curl -fsSL --max-time 20 "$1"; else wget -qO- --timeout=20 "$1"; fi
}

# boot_os: refuse a Mac, a non Debian/Ubuntu system, an old release.
boot_os() {
  [[ "$(uname -s 2>/dev/null)" == Darwin ]] && bye mac 3
  local f="${BOOT_OS_RELEASE:-/etc/os-release}" id like ver
  [[ "$(uname -s 2>/dev/null)" == Linux && -r "$f" ]] || bye os 3
  id="$(sed -n 's/^ID=//p' "$f" | tr -d '"')"; like="$(sed -n 's/^ID_LIKE=//p' "$f" | tr -d '"')"
  ver="$(sed -n 's/^VERSION_ID=//p' "$f" | tr -d '"')"
  case "$id" in
    debian) [[ "${ver%%.*}" =~ ^[0-9]+$ ]] && (( ${ver%%.*} >= 11 )) || bye old 3 ;;
    ubuntu) [[ "${ver%%.*}" =~ ^[0-9]+$ ]] && (( ${ver%%.*} >= 22 )) || bye old 3 ;;
    *) [[ " $like " == *" debian "* || " $like " == *" ubuntu "* ]] || bye os 3 ;;
  esac
}

# boot_read <word>: P_<KEY> from an intact payload, 1 for a cut one. It runs
# before the OS check, so even those lines carry the owner's name.
boot_read() {
  local w="${1:-}" b c l k v
  [[ "$w" =~ ^([A-Za-z0-9+/=]+)\.([0-9]+)$ ]] || return 1
  b="${BASH_REMATCH[1]}"; c="${BASH_REMATCH[2]}"
  [[ "$(printf '%s' "$b" | cksum | cut -d' ' -f1)" == "$c" ]] || return 1
  while IFS= read -r l; do
    k="${l%%=*}"; v="${l#*=}"
    case "$k" in V|SHA|REPO|DIR|ENV|TAG|HOURS|TENANT|MOVE_BOX|MOVE_SSH|HUB|MINGB|OWNER|DRY) printf -v "P_$k" '%s' "$v" ;; esac
  done < <(printf '%s' "$b" | base64 -d 2>/dev/null)
}

# boot_payload <word> <token>: the payload read and checked; a cut line or a
# missing token ends it.
boot_payload() {
  boot_read "${1:-}" || bye cut 2
  [[ "${P_V:-}" == 1 && "${P_SHA:-}" =~ ^[0-9a-f]{40}$ && -n "${P_TAG:-}" && -n "${P_DIR:-}" ]] || bye cut 2
  [[ "${P_DRY:-0}" == 1 || "${2:-}" == "spj1.${P_TENANT:-}."?* ]] || bye token 2
  [[ "${P_DRY:-0}" == 1 || "${2:-}" =~ ^[A-Za-z0-9._-]+$ ]] || bye token 2
}

# boot_checks: free disk under the checkout's first existing parent, the
# internet (the repo), the hub.
boot_checks() {
  local d="${P_DIR:-/}" kb
  while [[ ! -d "$d" ]]; do d="$(dirname "$d")"; done
  kb="$(df -Pk "$d" 2>/dev/null | awk 'NR==2 {print $4}')"
  [[ "$kb" =~ ^[0-9]+$ ]] && (( kb / 1048576 >= ${P_MINGB:-10} )) || { say "(свободно: $(( ${kb:-0} / 1048576 )) GB, нужно: ${P_MINGB:-10} GB)"; bye disk 5; }
  boot_fetch "${P_REPO:-}" >/dev/null 2>>"$LOG" || bye net 6
  [[ -z "${P_HUB:-}" ]] || boot_fetch "https://$P_HUB/version" >/dev/null 2>>"$LOG" || bye hub 7
}

# boot_sudo: her password once; tells a wrong password from no admin rights.
boot_sudo() {
  command -v sudo >/dev/null || bye nosudo 8
  say "$(boot_txt s2)"
  ${BOOT_SUDO:-sudo} -p "Парола: " -v && return 0
  grep -qxE 'sudo|admin|wheel' <<<"$(id -nG 2>/dev/null | tr ' ' '\n')" && bye pass 9
  bye nosudo 8
}

# boot_root_part <dir> <repo> <sha> <token file> <install args...>: as root.
# Exit 20 = apt failed, 21 = the checkout failed, else the install's own.
boot_root_part() {
  local dir="$1" repo="$2" sha="$3" tf="$4" tok=""; shift 4
  export DEBIAN_FRONTEND=noninteractive
  [[ -s "$tf" ]] && tok="$(cat "$tf")"; rm -f "$tf"
  dpkg --configure -a || true
  apt-get -o DPkg::Lock::Timeout=600 update -q && apt-get -o DPkg::Lock::Timeout=600 install -y -q git python3 curl ca-certificates || exit 20
  local -a g=(git -c safe.directory='*' -C "$dir")
  { [[ -d "$dir/.git" ]] || { mkdir -p "$dir" && git -c safe.directory='*' clone -q --no-checkout "$repo" "$dir"; }; } || exit 21
  "${g[@]}" fetch -q origin "$sha" && "${g[@]}" checkout -q --detach "$sha" || exit 21
  cd "$dir/csi-spl-orc" || exit 21
  SPOOL_JOIN_TOKEN="$tok" ./run -a do_spl_laptop_box_install "$@"
}

# boot_filter: the install's lines go to the log; she sees the approval URL
# (a line that is only a URL) and the key lines.
boot_filter() {
  local l shown=""
  while IFS= read -r l; do
    printf '%s\n' "$l" >>"$LOG" 2>/dev/null || true
    if [[ -z "$shown" && "$l" =~ ^[[:space:]]*(https://[^[:space:]]+)[[:space:]]*$ ]]; then
      shown=1; say ""; say "$(boot_txt approve)"; say "    ${BASH_REMATCH[1]}"; say ""
    fi
    [[ "$l" == *ssh-ed25519* ]] && printf '%s\n' "ssh-ed25519${l##*ssh-ed25519}" >>"$KEYS.new"
  done
}

# boot_install: the root part under sudo, its lines through the filter; then
# her last line from its exit and the log.
boot_install() {
  local tf rc dry="${P_DRY:-0}"
  tf="$(umask 077 && mktemp)" || bye other 1
  printf '%s' "${TOKEN:-}" >"$tf"
  local -a args=(--box-tag "$P_TAG" --hours "$P_HOURS" --tenant-id "$P_TENANT" --move-box "$P_MOVE_BOX" --move-ssh "$P_MOVE_SSH" --laptop-env "${P_ENV:-prd}" --mesh 1 --dry-run "$dry")
  : >"$KEYS.new"
  if [[ -n "${BOOT_INSTALL:-}" ]]; then $BOOT_INSTALL "$tf" "${args[@]}" </dev/null 2>&1 | boot_filter
  else ${BOOT_SUDO:-sudo} bash -c "$(declare -f boot_root_part); boot_root_part \"\$@\"" _ "$P_DIR" "$P_REPO" "$P_SHA" "$tf" "${args[@]}" </dev/null 2>&1 | boot_filter
  fi
  rc=${PIPESTATUS[0]}; rm -f "$tf"
  case "$rc" in
    0) [[ "$dry" == 1 ]] && bye dry 0
       mv -f "$KEYS.new" "$KEYS"; say ""; say "$(boot_txt keys)"; sed 's/^/    /' "$KEYS"
       ${BOOT_SUDO:-sudo} sh -c "printf '%s\n' '$P_SHA' >'${BOOT_MARK:-/etc/spl-laptop-box/bootstrap.done}'" </dev/null 2>>"$LOG"
       bye "done" 0 ;;
    4) bye wait 4 ;;
    20|21) bye apt 1 ;;
  esac
  # the join line only when install.sh says the token or the seat failed (2,
  # 5); after the seat (4: a CLI failed) or before it the token is pinned or
  # unspent, and the same line pasted again goes on (spl_desk_pin: a pinned
  # box never sends the token again)
  grep -qE 'FATAL spool-install as .* failed \(exit (2|5)\)' "$LOG" 2>/dev/null && bye join 1
  bye other 1
}

main() {
  LOG="${HOME:-/tmp}/spl-box-install.log"; KEYS="${HOME:-/tmp}/spl-box-keys.txt"
  printf '\n=== %s\n' "$(date -u +%FT%TZ)" >>"$LOG" 2>/dev/null || true
  say "$(boot_txt start)"; say "$(boot_txt s1)"
  boot_read "${1:-}"
  boot_os
  TOKEN="${2:-}"
  boot_payload "${1:-}" "$TOKEN"
  if [[ -e "${BOOT_MARK:-/etc/spl-laptop-box/bootstrap.done}" ]]; then
    [[ -s "$KEYS" ]] && { say "$(boot_txt keys)"; sed 's/^/    /' "$KEYS"; }
    bye again 0
  fi
  boot_checks
  boot_sudo
  say "$(boot_txt s3)"; say "$(boot_txt s4)"
  boot_install
}

main "$@" </dev/null; exit $?

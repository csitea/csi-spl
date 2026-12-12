#!/bin/bash
#------------------------------------------------------------------------------
# @description Print the ONE message the owner copy-pastes to the person at a
# @description new box (SPL-7797, spec 058 third-box-tunnel-plan.md section 8):
# @description Bulgarian steps (open a terminal, paste, Enter, the password),
# @description the one line she pastes, and what to do if something goes
# @description wrong. The line fetches box-bootstrap.sh at a pinned commit and
# @description runs it with every value of the install baked in (a payload
# @description with a checksum, so a line pasted only in part is refused);
# @description she types nothing but her sudo password. Run it on the box
# @description the login is pulled from, once it is on the mesh: the move box
# @description is this box and its mesh address is read from the client.
# @description The join token is never read from a file here: with
# @description PASTE_JOIN_TOKEN unset the line carries JOIN-TOKEN-HERE, which
# @description the owner replaces with the token he minted (Settings ->
# @description Agents -> Join tokens). Prints only; touches nothing.
# @description Exit 0 printed, 2 a value is missing or not valid.
# @param PASTE_BOX_TAG (required) - the new box's tag
# @param PASTE_HOURS (required) - its hours, "<days> <HH:MM>-<HH:MM>"
# @param PASTE_TENANT (required) - the workspace the box serves
# @param PASTE_MOVE_BOX (optional) - the box its lanes move to and the login comes from, default this box's tag
# @param PASTE_MOVE_HOST (optional) - that box's mesh address, default `tailscale ip -4` here
# @param PASTE_MOVE_USER (optional) - the agents' user there, default cnf env.steps.060-gcp-vm-satellite.box_agent_user
# @param PASTE_SHA (optional) - the commit the line pins, default HEAD; it must be on a remote branch
# @param PASTE_OWNER (optional) - the owner's name as she knows him, default "човека, който ви е изпратил командата"
# @param PASTE_ENV (optional) - dev or prd, default prd
# @param PASTE_DRY (optional) - 1: the line runs the install as a dry run (a rehearsal), default 0
# @param PASTE_JOIN_TOKEN (optional) - the join token, put in the line (the owner's own terminal only)
# @example ./run -a do_spl_box_mesh_paste --paste-box-tag box3 --paste-hours "Mon-Fri 09:00-17:00" --paste-tenant t1
#------------------------------------------------------------------------------
do_spl_box_mesh_paste() {
  local tag="${PASTE_BOX_TAG:-}" hours="${PASTE_HOURS:-}" ten="${PASTE_TENANT:-}" env="${PASTE_ENV:-prd}" co="${MESH_CHECKOUT:-$APP_PATH}"
  local mb="${PASTE_MOVE_BOX:-$(spl_box_name 2>/dev/null)}" host="${PASTE_MOVE_HOST:-}" u="${PASTE_MOVE_USER:-}" sha dir hub
  spl_laptop_install_args_ok "$tag" "$hours" "$ten" "$env" 4 || return 2
  # shellcheck disable=SC2034 # read by spl_mesh_cnf (dynamic scope)
  local MESH_ENV="$env"
  spl_laptop_box_tag_ok "$mb" || { do_log "FATAL PASTE_MOVE_BOX must be a box tag, got '$mb'"; return 2; }
  [[ -n "$host" ]] || host="$(tailscale ip -4 2>/dev/null | sed -n 1p)"
  spl_mesh_inside "$host" "$(spl_mesh_cnf cidr)" || {
    do_log "FATAL no mesh address of the move box ('$host'): run do_spl_box_mesh_join --mesh-role src here first, or set PASTE_MOVE_HOST"; return 2; }
  [[ -n "$u" ]] || u="$(spl_laptop_cnf_get "$co" "$env" env.steps.060-gcp-vm-satellite.box_agent_user)"
  [[ "$u" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || { do_log "FATAL PASTE_MOVE_USER is not a user name: '$u'"; return 2; }
  sha="$(git -C "$APP_PATH" rev-parse "${PASTE_SHA:-HEAD}" 2>/dev/null)"
  [[ "$sha" =~ ^[0-9a-f]{40}$ && -n "$(git -C "$APP_PATH" branch -r --contains "$sha" 2>/dev/null)" ]] || {
    do_log "FATAL commit '${PASTE_SHA:-HEAD}' is not on a remote branch: push it first, the line fetches it"; return 2; }
  [[ "${PASTE_DRY:-0}" =~ ^[01]$ ]] || { do_log "FATAL PASTE_DRY must be 0 or 1"; return 2; }
  dir="$(spl_main_checkout 2>/dev/null)"; [[ -n "$dir" ]] || dir="$co"
  hub="$(spl_laptop_cnf_get "$co" "$env" env.dns.api_fqdn)"
  local line; line="$(spl_mesh_paste_line "$sha" "$(spl_mesh_paste_payload "$sha" "$dir" "$env" "$tag" "$hours" "$ten" "$mb" "$u@$host" "$hub")")" || return 2
  spl_mesh_paste_msg "${PASTE_OWNER:-човека, който ви е изпратил командата}" "$line"
}

# spl_mesh_paste_payload <sha> <dir> <env> <tag> <hours> <tenant> <move box>
#   <move ssh> <hub>: the KEY=value lines box-bootstrap.sh reads, base64 on
# one line, then .<cksum of that base64>.
spl_mesh_paste_payload() {
  local b
  b="$(printf '%s\n' V=1 "SHA=$1" "REPO=$(spl_mesh_cnf repo_url)" "DIR=$2" "ENV=$3" "TAG=$4" "HOURS=$5" "TENANT=$6" \
    "MOVE_BOX=$7" "MOVE_SSH=$8" "HUB=$9" "MINGB=$(spl_mesh_cnf min_free_gb)" "OWNER=${PASTE_OWNER:-човека, който ви е изпратил командата}" "DRY=${PASTE_DRY:-0}" | base64 -w0)"
  printf '%s.%s' "$b" "$(printf '%s' "$b" | cksum | cut -d' ' -f1)"
}

# spl_mesh_paste_line <sha> <payload>: the one line. A leading space keeps it
# out of her shell history (Debian and Ubuntu set HISTCONTROL=ignoreboth). The
# outer { ...; } makes every part of the line short of the whole an unfinished
# command: a paste cut anywhere waits at the > prompt (the message says what to
# do there), never a silent half run such as a bare u=<cut url>. If neither
# curl nor wget fetches the script (no internet), bash runs the echo: one
# Bulgarian line instead of an English error.
spl_mesh_paste_line() {
  local base u tok="${PASTE_JOIN_TOKEN:-JOIN-TOKEN-HERE}"
  base="$(spl_mesh_cnf bootstrap_url)"
  [[ "$base" =~ ^https://[A-Za-z0-9./-]+$ ]] || { do_log "FATAL env.box.mesh.bootstrap_url must be an https URL, got '$base'" >&2; return 2; }
  [[ "$tok" =~ ^[A-Za-z0-9._-]+$ ]] || { do_log "FATAL PASTE_JOIN_TOKEN has characters a join token never has" >&2; return 2; }
  u="$base/$1/csi-spl-orc/src/bash/features/laptop-box/box-bootstrap.sh"
  printf ' { u=%s; { curl -fsSL $u || wget -qO- $u || echo %s; } 2>/dev/null | bash -s -- %s %s; }\n' "$u" \
    "'echo ГРЕШКА: Няма интернет или командата не е поставена изцяло. Проверете Wi-Fi и поставете цялата команда отново.; exit 1'" "$2" "$tok"
}

# spl_mesh_paste_msg <owner> <line>: the message, in Bulgarian.
spl_mesh_paste_msg() {
  cat <<EOF
Здравейте! Моля, направете следното на компютъра. Отнема 15-20 минути.

1. Отворете Терминал: натиснете клавиша с логото на Windows, напишете terminal и натиснете Enter. (На Ubuntu може и с Ctrl + Alt + T.)
2. Копирайте цялата команда по-долу. Тя е един дълъг ред, който започва с { u=https
3. Щракнете в прозореца на терминала, поставете командата с Ctrl + Shift + V (или десен бутон и Поставяне) и натиснете Enter.
4. Когато поиска парола, напишете паролата, с която влизате в компютъра, и натиснете Enter. Докато пишете, нищо не се показва - това е нормално.
5. Ако се появи линк, изпратете го на $1. След това изчакайте потвърждението.
6. Накрая ще видите ГОТОВО. Направете снимка на прозореца и я изпратете на $1.

$2

Ако нещо се обърка:
- Последният ред на екрана казва какво да направите. Направете точно това.
- Виждате знак > в началото на реда или много редове текст, без ГОТОВО или ГРЕШКА: натиснете Ctrl + C, копирайте отново цялата команда и я поставете пак.
- Пише, че няма интернет: проверете Wi-Fi, после поставете командата отново.
- Затворили сте прозореца по средата или компютърът е спрял: отворете терминала отново и поставете същата команда. Безопасно е да я пуснете повече от веднъж.
- Нищо ново не се появява повече от 30 минути: рестартирайте компютъра и поставете командата отново.
- На Mac (Cmd + Интервал, terminal, Enter; поставяне с Cmd + V) инсталацията не работи: тогава изпратете снимка на $1.
- Ако нищо от това не помогне: направете снимка на целия прозорец (може и с телефона) и я изпратете на $1.
EOF
}

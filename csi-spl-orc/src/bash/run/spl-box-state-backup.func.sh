#!/bin/bash
#------------------------------------------------------------------------------
# @description Pack this box's box-only state into ONE tar.zst and upload it to
# @description the env's box state bucket (iac 056, owner t1 d80ed72c: a nightly
# @description copy, 30-day retention, restored on a new box by
# @description do_spl_box_state_restore).
# @description
# @description What goes in (BOX_STATE_SOURCES overrides the list):
# @description   - the agent user's ~/.claude/projects (transcripts + memory)
# @description   - the spool root ($SPOOL_ROOT, default /var/spool-hub)
# @description   - the csi-spl state dirs: <SPL_VAR_APP_DIR> (less graft/, a
# @description     rebuilt index, and backups/, the DB dumps that have their
# @description     own buckets 045/046) and $HOME/.local/state/csi-spl
# @description What never goes in: ~/.gcp, ~/.ssh, key files, tokens, .env
# @description files, the tenants store, NetVisor / bank credential files and
# @description any 0600 file under a home's dot-dirs not on the allow-list
# @description (owner rule csitea fc0119cd msg 072a9990: keys and secrets stay
# @description on the box); box-state-pack.sh holds the one list. After the pack a scan of the archive REFUSES the upload
# @description (exit 3) if any member name is excluded or any member holds key
# @description material: the scan, not the pack's filter, is the verdict.
# @description
# @description Each source is read as its OWNER (sudo -n -u <owner> when that
# @description is another user): the agent user's transcript dirs are 0700; as
# @description this user when it can read more of the source's files. The result
# @description line names the unreadable files and folders per source; more than
# @description BOX_STATE_UNREADABLE_MAX in all: a WARN result and exit 4, after
# @description the upload. The agent user's own 0600 files and 0700 folders in
# @description the spool root are counted apart (agent-only), never in that limit.
# @description The object: <box>/<YYYY-MM-DD>/<box>-<YYYYMMDDTHHMMSSZ>.tar.zst.
# @description The upload runs as the env's project SA impersonating the
# @description write-only box writer SA (056: objectCreator only, no key).
# @param ENV (required) - dev or prd
# @param DRY_RUN (optional) - 1 (default): pack and scan, upload nothing
# @param BOX (optional) - the box name; default SPOOL_BOX_TAG, BOX_TAG,
# @param   SPOOL_BOX_TAG in $SPOOL_ROOT/box.env, else hostname -s
# @param BOX_STATE_SOURCES (optional) - space-separated dirs to pack
# @param BOX_CRONS_STATE_DIR (optional) - the state root packed, default SPL_VAR_APP_DIR
# @param   (<var>/<org>/<app>, spl_run_paths); refused when neither is known
# @param BOX_STATE_SKIP (optional) - space-separated absolute paths left out
# @param BOX_STATE_HOMES (optional) - home dirs (globs allowed) for the 0600 rule;
# @param   default the getent passwd homes of this user, the agent user and root
# @param BOX_STATE_ALLOW_0600 (optional) - path globs of 0600 files that may go,
# @param   default "*/.claude/projects/*" (the transcripts, key-filtered)
# @param BOX_STATE_UNREADABLE_MAX (optional) - unreadable files and folders a
# @param   good run may leave out, all sources together; default 3
# @param BOX_STATE_WORK_DIR (optional) - an existing dir on disk for the work
# @param   folder and the packer's lists; default that key in
# @param   ${SPOOL_LIVE_ROOT:-$SPOOL_ROOT}/box.env, else TMPDIR, else /var/tmp
# @param BOX_STATE_KEEP (optional) - a path: keep the archive there (tests, drills)
# @example ENV=prd ./run -a do_spl_box_state_backup
# @example ENV=prd DRY_RUN=0 ./run -a do_spl_box_state_backup
#------------------------------------------------------------------------------
do_spl_box_state_backup() {
  spl_require_cloud_env || return 1
  local dry=1 drc
  if spl_dry_run; then :; else drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  do_require_bin tar find || return 1
  spl_box_state_tools zstd || return 1

  local box stamp day obj work arch size left lvl=OK rc=0
  [[ "${BOX_STATE_UNREADABLE_MAX:=3}" =~ ^(0|[1-9][0-9]{0,5})$ ]] || { do_log "FATAL BOX_STATE_UNREADABLE_MAX must be a number, got: '$BOX_STATE_UNREADABLE_MAX'"; return 1; }
  box="$(spl_box_state_box)" || return 1
  stamp="${BOX_STATE_STAMP:-$(date -u +%Y%m%dT%H%M%SZ)}"
  [[ "$stamp" =~ ^[0-9]{8}T[0-9]{6}Z$ ]] || { do_log "FATAL BOX_STATE_STAMP must be YYYYMMDDTHHMMSSZ, got: '$stamp'"; return 1; }
  day="${stamp:0:4}-${stamp:4:2}-${stamp:6:2}"
  obj="$(spl_box_state_object "$box" "$stamp")"

  do_spl_cloud_cnf || return 1
  local bucket writer
  bucket="$(spl_box_state_cnf state_bucket_name)" || return 1
  writer="$(spl_box_state_cnf writer_sa_account_id)" || return 1
  writer="$writer@$SPL_PROJECT.iam.gserviceaccount.com"

  # the 0600 rule's homes, for the pack and the scan alike: the passwd homes
  # of this user, the agent user and root (a satellite keeps them under
  # /mnt/data/home, so no /home/* guess)
  BOX_STATE_HOMES="${BOX_STATE_HOMES:-$(spl_box_state_homes)}"
  export BOX_STATE_HOMES
  # a signal ends the run when the step in hand ends: no work folder, no upload.
  # PIPE: a TERM to the whole group takes the run log's reader first
  trap 'rm -rf -- "${work:-}"; exit 143' TERM INT HUP PIPE
  # box.env: the cron line sets no work folder, and a box may have no room in /var/tmp
  declare -F spl_box_key >/dev/null || source "$PROJ_PATH/lib/bash/funcs/spl-cloud-cnf.func.sh"
  BOX_STATE_WORK_DIR="$(SPOOL_LIVE_ROOT="${SPOOL_LIVE_ROOT:-${SPOOL_ROOT:-/var/spool-hub}}" spl_box_key BOX_STATE_WORK_DIR)"
  BOX_STATE_WORK_DIR="${BOX_STATE_WORK_DIR:-${TMPDIR:-/var/tmp}}"
  work="$(spl_box_state_work)" || return 1
  arch="$work/${obj##*/}"
  spl_box_state_pack "$arch" "$work" || { rm -rf "$work"; return 1; }
  if ! spl_box_state_scan "$arch"; then
    rm -rf "$work"
    do_log "FATAL $ENV: the archive holds an excluded path or key material (HIT lines above): upload REFUSED, nothing left this box"
    return 3
  fi
  size="$(stat -c %s "$arch")"
  left="$(spl_box_state_left "$work")" || lvl=WARN
  [[ -z "${BOX_STATE_KEEP:-}" ]] || install -m 600 "$arch" "$BOX_STATE_KEEP" || { rm -rf "$work"; return 1; }

  if (( dry )); then
    do_log "$lvl $ENV DRY_RUN: $box state packed and scanned clean ($size bytes, $day); would upload gs://$bucket/$obj as $writer. DRY_RUN=0 uploads it. $left"
    rm -rf "$work"; [[ $lvl == OK ]] || return 4; return 0
  fi
  do_require_bin gcloud curl jq python3 || { rm -rf "$work"; return 1; }
  do_gcp_pin_account "$SPL_CNF" || { rm -rf "$work"; return 1; }
  do_gcp_require_live_account "$GCP_ACCOUNT" || { rm -rf "$work"; return 1; }
  spl_box_state_put "$arch" "$bucket" "$obj" "$writer" "$size" "$work" || rc=$?
  rm -rf "$work"
  (( rc == 0 )) || return 1
  do_log "$lvl $ENV: $box state -> gs://$bucket/$obj ($size bytes). $left"
  [[ $lvl == OK ]] || return 4
}

# spl_box_state_work -> a new 0700 folder in BOX_STATE_WORK_DIR, or a FATAL
spl_box_state_work() {
  [[ "$BOX_STATE_WORK_DIR" == /* && -d "$BOX_STATE_WORK_DIR" && -w "$BOX_STATE_WORK_DIR" ]] ||
    { do_log "FATAL the work folder '$BOX_STATE_WORK_DIR' (BOX_STATE_WORK_DIR of the environment or box.env, else TMPDIR, else /var/tmp) is no writable absolute dir" >&2; return 1; }
  ( umask 077 && mktemp -d "$BOX_STATE_WORK_DIR/box-state-backup.XXXXXX" )
}

# spl_box_state_left <work dir> -> what the pack left out for want of a right,
# per source, from its left.tsv (<unreadable> <agent-only> <source>); rc 1 over
# BOX_STATE_UNREADABLE_MAX
spl_box_state_left() {
  local un ag src sum=0 agent=0 out=""
  [[ -f "$1/left.tsv" ]] || return 0
  while IFS=$'\t' read -r un ag src; do
    sum=$((sum + un)) agent=$((agent + ag)) out+=" $src=$un"
  done <"$1/left.tsv"
  printf 'unreadable, not in the copy:%s (limit %s in all)' "$out" "$BOX_STATE_UNREADABLE_MAX"
  (( agent == 0 )) || printf '; agent-only in the spool root, not in the copy: %s (outside the limit)' "$agent"
  (( sum <= BOX_STATE_UNREADABLE_MAX ))
}

# spl_box_state_as <user> <box-state-pack.sh args...> -> the pack script run as
# that user (sudo -n when it is another one), at nice 19
spl_box_state_as() {
  local u="$1"; shift
  local -a pre=()
  [[ "$u" == "$(id -un)" ]] || pre=(sudo -n -u "$u")
  "${pre[@]}" env BOX_STATE_HOMES="${BOX_STATE_HOMES:-}" BOX_STATE_ALLOW_0600="${BOX_STATE_ALLOW_0600:-*/.claude/projects/*}" \
    BOX_STATE_WORK_DIR="${BOX_STATE_WORK_DIR:-}" BOX_STATE_AGENT="$(spl_box_state_agent)" BOX_STATE_SPOOL="$(readlink -f "${SPOOL_ROOT:-/var/spool-hub}")" \
    nice -n 19 bash "$PROJ_PATH/src/bash/scripts/box-state-pack.sh" "$@"
}

# spl_box_state_put <file> <bucket> <object> <writer SA> <size> <work dir>
# -> one upload AS THE WRITER through the JSON API, create-only
# (ifGenerationMatch=0). Not `gcloud storage cp`: it also GETs the object,
# and the writer holds objectCreator only (403 on storage.objects.get,
# measured 2026-10-10 on the first prd run). The size GCS reports is the
# verdict. The token is the writer's, about an hour, and goes to curl in a
# 0600 header file in the work dir: never on a command line or in a log.
spl_box_state_put() {
  local f="$1" bucket="$2" obj="$3" writer="$4" size="$5" work="$6" tok name got
  tok="$(gcloud auth print-access-token --account="$GCP_ACCOUNT" --impersonate-service-account="$writer" 2>"$work/tok.err")"
  [[ -n "$tok" ]] || { do_log "FATAL $ENV: no token as $writer: $(tail -n 1 "$work/tok.err")"; return 1; }
  ( umask 077 && printf 'Authorization: Bearer %s\n' "$tok" >"$work/auth.h" ) || return 1
  tok=""
  name="$(python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$obj")"
  curl -sS --fail-with-body -X POST -H @"$work/auth.h" -H 'Content-Type: application/zstd' -T "$f" \
    -o "$work/put.json" "https://storage.googleapis.com/upload/storage/v1/b/$bucket/o?uploadType=media&ifGenerationMatch=0&name=$name" 2>"$work/put.err" ||
    { do_log "FATAL $ENV: cannot upload gs://$bucket/$obj as $writer: $(tail -n 2 "$work/put.err" | tr '\n' ' ') $(jq -r '.error.message // empty' "$work/put.json" 2>/dev/null)"; return 1; }
  got="$(jq -r '.size // ""' "$work/put.json" 2>/dev/null)"
  [[ "$got" == "$size" ]] || { do_log "FATAL $ENV: gs://$bucket/$obj reports size '${got:-none}', the archive is $size bytes"; return 1; }
}

# spl_box_state_object <box> <stamp> -> the object name; the restore picks by
# its <box>/<YYYY-MM-DD>/ prefix
spl_box_state_object() {
  local box="$1" stamp="$2"
  printf '%s/%s-%s-%s/%s-%s.tar.zst' "$box" "${stamp:0:4}" "${stamp:4:2}" "${stamp:6:2}" "$box" "$stamp"
}

# spl_box_state_box -> this box's name: BOX, SPOOL_BOX_TAG, BOX_TAG, box.env,
# hostname -s; refused unless [a-z0-9][a-z0-9-]*
spl_box_state_box() {
  local b="${BOX:-${SPOOL_BOX_TAG:-${BOX_TAG:-}}}"
  [[ -n "$b" ]] || b="$(sed -n 's/^SPOOL_BOX_TAG=//p' "${SPOOL_ROOT:-/var/spool-hub}/box.env" 2>/dev/null | sed -n 1p)"
  [[ -n "$b" ]] || b="$(hostname -s 2>/dev/null)"
  b="${b,,}"
  [[ "$b" =~ ^[a-z0-9][a-z0-9-]{0,39}$ ]] || { do_log "FATAL BOX must be [a-z0-9][a-z0-9-]* (<= 40 chars), got: '$b'" >&2; return 1; }
  printf '%s' "$b"
}

# spl_box_state_cnf <key> -> env.steps."056-gcs-box-state".<key> of $SPL_CNF,
# or a refusal: never a guessed name
spl_box_state_cnf() {
  local v
  v="$(yq -r ".env.steps.\"056-gcs-box-state\".$1 // \"\"" "$SPL_CNF")"
  [[ -n "$v" && "$v" != null ]] || { do_log "FATAL cnf env.steps.\"056-gcs-box-state\".$1 is empty for $ENV" >&2; return 1; }
  printf '%s' "$v"
}

# spl_box_state_agent -> the agent user: SPOOL_AGENT_USER, else box.env
spl_box_state_agent() {
  printf '%s' "${SPOOL_AGENT_USER:-$(sed -n 's/^SPOOL_AGENT_USER=//p' "${SPOOL_ROOT:-/var/spool-hub}/box.env" 2>/dev/null | sed -n 1p)}"
}

# spl_box_state_homes -> the passwd home dirs of this user, the agent user and
# root, space-separated, each once
spl_box_state_homes() {
  local u h out=""
  for u in "$(id -un)" "$(spl_box_state_agent)" root; do
    [[ -n "$u" ]] || continue
    h="$(getent passwd "$u" | cut -d: -f6)"
    [[ -n "$h" && " $out " != *" $h "* ]] && out+="${out:+ }$h"
  done
  printf '%s' "$out"
}

# spl_box_state_sources -> one "<dir><TAB><user to read it as, or empty>" per
# line: BOX_STATE_SOURCES (no user), else the defaults
spl_box_state_sources() {
  if [[ -n "${BOX_STATE_SOURCES:-}" ]]; then tr ' ' '\n' <<<"$BOX_STATE_SOURCES" | sed '/^$/d; s/$/\t/'; return 0; fi
  local agent home root
  agent="$(spl_box_state_agent)"
  [[ -n "$agent" ]] && home="$(getent passwd "$agent" | cut -d: -f6)"
  [[ -n "${home:-}" ]] && printf '%s\t%s\n' "$home/.claude/projects" "$agent"
  root="$(spl_box_state_root)" || return 1
  printf '%s\t\n' "${SPOOL_ROOT:-/var/spool-hub}" "$root" "$HOME/.local/state/csi-spl"
}

# spl_box_state_root -> BOX_CRONS_STATE_DIR, else SPL_VAR_APP_DIR
# (spl_run_paths, sourced on first use: no literal box path); rc 1 with a
# FATAL line when neither is known
spl_box_state_root() {
  if [[ -n "${BOX_CRONS_STATE_DIR:-}" ]]; then printf '%s' "$BOX_CRONS_STATE_DIR"; return 0; fi
  declare -F spl_run_paths >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../lib/bash/funcs/spl-run-paths.func.sh"
  spl_run_paths && [[ -n "${SPL_VAR_APP_DIR:-}" ]] && { printf '%s' "$SPL_VAR_APP_DIR"; return 0; }
  do_log "FATAL cannot derive the box state root (no tree for spl_run_paths): set BOX_CRONS_STATE_DIR" >&2
  return 1
}

# spl_box_state_hidden <path> -> 0 when <path> may exist but this user cannot
# see it: its nearest existing ancestor is not readable and searchable. 1 when
# it is simply not there.
spl_box_state_hidden() {
  local p="$1"
  while [[ ! -e "$p" && "$p" != / ]]; do p="$(dirname "$p")"; done
  [[ "$p" != "$1" && ! ( -r "$p" && -x "$p" ) ]]
}

# spl_box_state_reader <dir> <hint user> [<skip path>...] -> the user to pack
# <dir> as: its owner, or this user when it can read more of the files; or 1
# with a FATAL: a source no one we can be can read never packs as empty
spl_box_state_reader() {
  local src="$1" hint="$2" me owner mine theirs
  shift 2
  me="$(id -un)"
  if [[ -d "$src" && -r "$src" && -x "$src" ]]; then
    owner="$(stat -c %U "$src")"
    [[ "$owner" == "$me" ]] && { printf '%s' "$me"; return 0; }
    if sudo -n -u "$owner" true 2>/dev/null; then
      mine="$(spl_box_state_as "$me" count "$src" "$@" 2>/dev/null)"
      theirs="$(spl_box_state_as "$owner" count "$src" "$@" 2>/dev/null)"
      (( ${mine:-0} > ${theirs:-0} )) && owner="$me"
      printf '%s' "$owner"; return 0
    fi
    do_log "WARN $src belongs to $owner and sudo -n -u $owner is refused: packed as $me (its unreadable files are dropped)" >&2
    printf '%s' "$me"; return 0
  fi
  if [[ -n "$hint" && "$hint" != "$me" ]] && sudo -n -u "$hint" test -d "$src" 2>/dev/null; then
    sudo -n -u "$hint" test -r "$src" -a -x "$src" && { printf '%s' "$hint"; return 0; }
  fi
  if [[ -d "$src" ]] || spl_box_state_hidden "$src"; then
    do_log "FATAL $src is unreadable as $me${hint:+ and as $hint (sudo -n -u $hint)}: refusing a backup without it" >&2
    return 2
  fi
  return 1
}

# spl_box_state_room <work dir> <bytes> -> 0 when its disk has <bytes> free
spl_box_state_room() {
  local free
  free="$(df --output=avail -B1 "$1" 2>/dev/null | tail -n 1 | tr -d ' ')"
  [[ "$free" =~ ^[0-9]+$ ]] && (( free >= $2 )) && return 0
  do_log "FATAL too little room in ${1%/*}: ${free:-unknown} bytes free, $2 needed (the files, and a quarter of that for the compressed copy): nothing packed"
  return 1
}

# spl_box_state_pack <archive> <work dir> -> one tar.zst of every existing
# source, each read as its owner; the DROP lines are counted, not printed
# one by one (a name can say more than it should)
spl_box_state_pack() {
  local arch="$1" work="$2" src hint owner i n need=0 drops skip root rrc unreadable=0 cpus
  # the state root is proven here: a failed spl_box_state_sources in the
  # < <(...) below would only read as fewer sources
  if [[ -z "${BOX_STATE_SOURCES:-}" || -z "${BOX_STATE_SKIP+x}" ]]; then
    root="$(spl_box_state_root)" || return 1
  fi
  skip="${BOX_STATE_SKIP-$root/graft $root/backups}"
  local -a skips=() srcs=() owners=() prc
  read -r -a skips <<<"$skip"
  while IFS=$'\t' read -r src hint; do
    owner="$(spl_box_state_reader "$src" "$hint" "${skips[@]}")"; rrc=$?
    if (( rrc == 1 )); then do_log "INFO $src is not on this box: skipped"; continue; fi
    if (( rrc )); then unreadable=$((unreadable + 1)); continue; fi
    n="$(spl_box_state_as "$owner" size "$src" "${skips[@]}")"
    [[ "$n" =~ ^[0-9]+$ ]] || { do_log "FATAL cannot add up the size of $src as $owner"; return 1; }
    srcs+=("$src") owners+=("$owner") need=$((need + n))
  done < <(spl_box_state_sources)
  (( unreadable == 0 )) || { do_log "FATAL $unreadable source(s) unreadable (above): nothing packed is uploaded"; return 1; }
  (( ${#srcs[@]} )) || { do_log "FATAL nothing to pack: no source dir exists on this box"; return 1; }
  spl_box_state_room "$work" $((need + need / 4)) || return 1
  : >"$work/all.tar"
  for i in "${!srcs[@]}"; do
    src="${srcs[i]}" owner="${owners[i]}"
    # straight onto the joined tar: no second copy of a source on the disk
    spl_box_state_as "$owner" tar "$src" "${skips[@]}" 2>"$work/drop$i" | tar -Af "$work/all.tar" /dev/stdin
    prc=("${PIPESTATUS[@]}") # 1: a file changed while it was read
    (( prc[0] < 2 && prc[1] == 0 )) || { do_log "FATAL cannot append $src to the archive (pack ${prc[0]}, append ${prc[1]}) $(grep -m1 '^FATAL' "$work/drop$i")"; return 1; }
    awk -v s="$src" '/^DROP /{c[$NF]++} END{printf "%d\t%d\t%s\n", c["unreadable"], c["agent-only"], s}' "$work/drop$i" >>"$work/left.tsv"
    n="$(tar -tf "$work/all.tar" 2>/dev/null | wc -l)"
    drops="$(awk '/^DROP /{print $NF}' "$work/drop$i" | sort | uniq -c | awk '{printf "%s%s=%s", (NR>1?" ":""), $2, $1}')"
    do_log "INFO packed $src as $owner (archive now $n entries)${drops:+; dropped: $drops}"
  done
  cpus="$(nproc 2>/dev/null)"; cpus=$(( ${cpus:-1} / 4 ))
  nice -n 19 zstd -q "-T$(( cpus > 0 ? cpus : 1 ))" -10 -o "$arch" "$work/all.tar" || { do_log "FATAL zstd failed"; return 1; }
  rm -f "$work/all.tar"
}

# spl_box_state_scan <archive> -> 0 clean; else the HIT lines and 1
spl_box_state_scan() {
  local out rc=0
  out="$(bash "$PROJ_PATH/src/bash/scripts/box-state-pack.sh" scan "$1")" || rc=$?
  (( rc == 0 )) && return 0
  [[ -n "$out" ]] && sed -n '1,20s/^/  /p' <<<"$out"
  return 1
}

# spl_box_state_tools <bin>... -> refuses, naming each missing one. Not
# do_require_bin: that list is what the satellite's verify must install, and
# these two join it when the satellite runs the backup (its own lane).
spl_box_state_tools() {
  local b miss=""
  for b in "$@"; do command -v "$b" >/dev/null 2>&1 || miss+=" $b"; done
  [[ -z "$miss" ]] || { do_log "FATAL missing tool(s):$miss"; return 1; }
}

#!/usr/bin/env bash
#------------------------------------------------------------------------------
# @description Helpers of the two box OS baseline kinds that edit a shared
# @description system file instead of owning one (SPL-7329, spec 071, the
# @description owner's H4): `@box-os-kind groups` (memberships in /etc/group)
# @description and `@box-os-kind fstab` (one line per mount point in /etc/fstab
# @description plus the live options in /proc/mounts). Every path is read
# @description under BOX_OS_ROOT, so a test runs them on a fake root.
# @example source lib/bash/funcs/box-os.func.sh; box_os_gid spool-agents
#------------------------------------------------------------------------------

# box_os_gid <group>: the group's number from <root>/etc/group, empty if none
box_os_gid() {
  awk -F: -v g="$1" '$1 == g { print $3; exit }' "${BOX_OS_ROOT:-}/etc/group" 2>/dev/null
}

# box_os_user_exists <user>: rc 0 when <root>/etc/passwd has the user
box_os_user_exists() {
  awk -F: -v u="$1" '$1 == u { f = 1 } END { exit !f }' "${BOX_OS_ROOT:-}/etc/passwd" 2>/dev/null
}

# box_os_group_members <group>: every member, one a line: the member list of
# <root>/etc/group and the users whose primary group it is
box_os_group_members() {
  local gid
  gid="$(box_os_gid "$1")"
  [[ -n "$gid" ]] || return 0
  {
    awk -F: -v g="$1" '$1 == g { n = split($4, m, ","); for (i = 1; i <= n; i++) if (m[i] != "") print m[i] }' "${BOX_OS_ROOT:-}/etc/group"
    awk -F: -v g="$gid" '$4 == g { print $1 }' "${BOX_OS_ROOT:-}/etc/passwd" 2>/dev/null
  } | sort -u
}

# box_os_in_group <user> <group>: rc 0 when the user is a member
box_os_in_group() {
  local m
  while IFS= read -r m; do [[ "$m" == "$1" ]] && return 0; done < <(box_os_group_members "$2")
  return 1
}

# box_os_group_add <user> <group>: add the member. Real root: usermod -aG; a
# fake root: the member list of <root>/etc/group is edited in place
box_os_group_add() {
  local f="${BOX_OS_ROOT:-}/etc/group" t rc
  if [[ -z "${BOX_OS_ROOT:-}" ]]; then usermod -aG "$2" "$1"; return; fi
  t="$(mktemp)" || return 1
  awk -F: -v OFS=: -v g="$2" -v u="$1" '$1 == g { $4 = ($4 == "" ? u : $4 "," u) } { print }' "$f" >"$t" &&
    cat "$t" >"$f"
  rc=$?
  rm -f "$t"; return "$rc"
}

# box_os_cnf_box <key>: env.box.<key> of the cnf (all.env.yaml), empty if none
box_os_cnf_box() {
  local f="${BOX_OS_CNF:-${PROJ_PATH:-.}/../csi-spl-cnf/csi-spl/all.env.yaml}"
  [[ -r "$f" ]] || return 0
  yq -r ".env.box.$1 // \"\"" "$f" 2>/dev/null
}

# box_os_forbidden_count <rendered groups file> <group>: how many members match
# an @box-os-forbid-user name or an @box-os-forbid-prefix-cnf prefix. Names are
# never printed (a workspace user names a tenant); prints "unresolved" and
# rc 4 when a prefix key does not resolve (the check could not be made)
box_os_forbidden_count() {
  local users=() prefixes=() k p m n=0
  mapfile -t users < <(box_os_meta "$1" forbid-user)
  for k in $(box_os_meta "$1" forbid-prefix-cnf); do
    p="$(box_os_cnf_box "$k")"
    [[ -n "$p" ]] || { echo unresolved; return 4; }
    prefixes+=("$p")
  done
  while IFS= read -r m; do
    [[ -n "$m" ]] || continue
    for p in "${users[@]}"; do [[ "$m" == "$p" ]] && { n=$((n + 1)); continue 2; }; done
    for p in "${prefixes[@]}"; do [[ "$m" == "$p"* ]] && { n=$((n + 1)); continue 2; }; done
  done < <(box_os_group_members "$2")
  echo "$n"
}

# box_os_groups_rows <rendered tsv> <class>: `group<TAB>member<TAB>need` rows
# of the class (need: required, or if-user = only where the user exists)
box_os_groups_rows() {
  awk -F '\t' -v c="$2" '
    /^[[:space:]]*#/ || NF < 4 { next }
    { n = split($1, cl, ","); for (i = 1; i <= n; i++) if (cl[i] == c) print $2 "\t" $3 "\t" $4 }' "$1"
}

# box_os_row_state <member> <group> <need>: ok, missing (not a member), n/a
# (if-user and no such user) or nouser (required and no such user)
box_os_row_state() {
  if ! box_os_user_exists "$1"; then
    [[ "$3" == if-user ]] && { echo n/a; return 0; }
    echo nouser; return 0
  fi
  if box_os_in_group "$1" "$2"; then echo ok; else echo missing; fi
}

# box_os_files_of_kind <kind>: the baseline file names of that kind
box_os_files_of_kind() {
  local n
  while IFS= read -r n; do
    [[ "$(box_os_meta "$(box_os_dir)/$n" kind | tail -n1)" == "$1" ]] && printf '%s\n' "$n"
  done < <(box_os_files)
  return 0
}

# box_os_census <user> <gid>: "<in> <out> <unknown>": the processes running
# as the user (effective uid: a setuid sudo of the user runs as root and sees
# everything anyway) in the host pid namespace (that of pid 1) that carry the gid (Gid: or Groups:
# of <root>/proc/<pid>/status), that lack it, and whose namespace could not
# be read (run as root for none). A process keeps the groups it started with,
# so a member added to /etc/group is still "out" until its session restarts
# (hidepid-h4-measure.md 2.2). (sd-pam) is left out, as in the measurement.
box_os_census() {
  local r="${BOX_OS_ROOT:-}" uid host d st ns in=0 out=0 unk=0
  uid="$(awk -F: -v u="$1" '$1 == u { print $3; exit }' "$r/etc/passwd" 2>/dev/null)"
  [[ -n "$uid" ]] || { echo "0 0 0"; return 0; }
  host="$(readlink "$r/proc/1/ns/pid" 2>/dev/null)"
  for d in "$r"/proc/[0-9]*; do
    st="$(cat "$d/status" 2>/dev/null)" || continue
    awk -v u="$uid" '$1 == "Uid:" && $3 == u { f = 1 } END { exit !f }' <<<"$st" || continue
    awk '$1 == "Name:" && $2 == "(sd-pam)" { f = 1 } END { exit !f }' <<<"$st" && continue
    ns="$(readlink "$d/ns/pid" 2>/dev/null)"
    if [[ -z "$ns" || -z "$host" ]]; then unk=$((unk + 1)); continue; fi
    [[ "$ns" == "$host" ]] || continue
    if awk -v g="$2" '$1 == "Gid:" && ($2 == g || $3 == g) { f = 1 } $1 == "Groups:" { for (i = 2; i <= NF; i++) if ($i == g) f = 1 } END { exit !f }' <<<"$st"
    then in=$((in + 1)); else out=$((out + 1)); fi
  done
  echo "$in $out $unk"
}

# box_os_group_gate_file <groups file> <group> <class> <members-pending>: the
# gate's reasons for one groups baseline file; rc 3 with them, 2 when the file
# does not name the group for this class
box_os_group_gate_file() {
  local rnd g m need st cnt rc=0 found=0 out=0 nouser=0 gid c ci co cu pin=0 pout=0 punk=0
  rnd="$(mktemp)" || return 1
  gid="$(box_os_gid "$2")"
  if ! box_os_render "$(box_os_dir)/$1" "$rnd" 2>/dev/null; then
    echo "group $2: $1 has an unset token"; rm -f "$rnd"; return 3
  fi
  while IFS=$'\t' read -r g m need; do
    [[ "$g" == "$2" ]] || continue
    found=1; st="$(box_os_row_state "$m" "$g" "$need")"
    case "$st" in missing) [[ "$4" == 1 ]] || out=$((out + 1)) ;; nouser) nouser=$((nouser + 1)) ;; esac
    [[ "$st" == ok && -n "$gid" ]] || continue
    c="$(box_os_census "$m" "$gid")"; read -r ci co cu <<<"$c"
    pin=$((pin + ci)); pout=$((pout + co)); punk=$((punk + cu))
  done < <(box_os_groups_rows "$rnd" "$3")
  if (( pout + punk > 0 )); then
    echo "group $2: census in=$pin out=$pout unknown=$punk: processes of its members lack the gid (started before they joined): restart those sessions (re-login, polkit), then apply the fstab file alone; unknown = a pid namespace this user cannot read: run it as root"; rc=3
  fi
  [[ "$out" == 0 ]] || { echo "group $2: $out member(s) of $1 not in it (apply $1 first)"; rc=3; }
  [[ "$nouser" == 0 ]] || { echo "group $2: $nouser required member(s) of $1 are no user here"; rc=3; }
  if [[ "$found" == 1 ]]; then
    cnt="$(box_os_forbidden_count "$rnd" "$2")"
    case "$cnt" in
      0) ;;
      unresolved) echo "group $2: forbidden members: unresolved (the cnf has no workspace user prefix)"; rc=3 ;;
      *) echo "group $2: forbidden members: $cnt (a workspace or CI runner user; remove by hand)"; rc=3 ;;
    esac
  fi
  rm -f "$rnd"
  [[ "$found" == 1 ]] || return 2
  return "$rc"
}

# box_os_group_gate <group> <class> [members-pending]: rc 0 when the group is
# ready for a mount that exempts it: it exists, every required member (by the
# groups baseline files) is in it and no forbidden user is. Otherwise one
# reason a line and rc 3. members-pending=1: a missing member is no refusal
# (the groups file runs first in the same apply)
box_os_group_gate() {
  local n one rc=0 found=0
  [[ -n "$(box_os_gid "$1")" ]] || { echo "group $1: does not exist on this box"; return 3; }
  for n in $(box_os_files_of_kind groups); do
    box_os_group_gate_file "$n" "$1" "$2" "${3:-0}"; one=$?
    case "$one" in 0) found=1 ;; 2) ;; *) found=1; rc=3 ;; esac
  done
  [[ "$found" == 1 ]] || { echo "group $1: no groups baseline file names it for class $2"; return 3; }
  return "$rc"
}

# box_os_fstab_lines <rendered fstab file>: the body's fstab lines, fields
# joined by one space
box_os_fstab_lines() {
  awk '/^[[:space:]]*#/ || NF < 4 { next } { $1 = $1; print }' "$1"
}

# box_os_fstab_have <mount point>: the box's fstab line for it, normalised;
# empty when none (the last uncommented one wins, as for mount)
box_os_fstab_have() {
  awk -v mp="$1" '/^[[:space:]]*#/ || NF < 4 { next } $2 == mp { $1 = $1; l = $0 } END { if (l != "") print l }' \
    "${BOX_OS_ROOT:-}/etc/fstab" 2>/dev/null
}

# box_os_live_opts <mount point> <fstype>: its options in <root>/proc/mounts
box_os_live_opts() {
  awk -v mp="$1" -v t="$2" '$2 == mp && $3 == t { o = $4 } END { print o }' "${BOX_OS_ROOT:-}/proc/mounts" 2>/dev/null
}

# box_os_live_missing <want opts> <have opts>: the wanted options the live
# mount lacks, comma joined ("defaults" is not an option; hidepid=invisible
# and hidepid=2 are the same)
box_os_live_missing() {
  local w o miss=""
  IFS=, read -ra w <<<"$1"
  for o in "${w[@]}"; do
    [[ "$o" == defaults || -z "$o" ]] && continue
    case ",$2," in *",$o,"*) continue ;; esac
    [[ "$o" == hidepid=invisible && ",$2," == *",hidepid=2,"* ]] && continue
    [[ "$o" == hidepid=2 && ",$2," == *",hidepid=invisible,"* ]] && continue
    miss+="${miss:+,}$o"
  done
  printf '%s' "$miss"
}

# box_os_fstab_set <line> <mount point>: replace the box's uncommented fstab
# line(s) of the mount point by line, or append it; the file keeps its mode
# and owner. Atomic: a temp file in the same dir, then mv
box_os_fstab_set() {
  local f="${BOX_OS_ROOT:-}/etc/fstab" t
  touch "$f" || return 1
  t="$(mktemp "$f.box-os.XXXXXX")" || return 1
  if awk -v mp="$2" -v l="$1" '
    !/^[[:space:]]*#/ && NF >= 4 && $2 == mp { if (!d) print l; d = 1; next }
    { print } END { if (!d) print l }' "$f" >"$t" && chmod --reference="$f" "$t" &&
    { [[ -n "${BOX_OS_ROOT:-}" ]] || chown --reference="$f" "$t"; } && mv -f "$t" "$f"; then
    return 0
  fi
  rm -f "$t"; return 1
}

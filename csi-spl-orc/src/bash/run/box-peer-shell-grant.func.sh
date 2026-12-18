#!/bin/bash
#------------------------------------------------------------------------------
# @description Give named users of a peer box a FULL SHELL on THIS box through
# @description the reverse tunnel of do_setup_reverse_tunnel (SPL-8170, owner t1
# @description 65548771: "ssh from the sat box to it", with "my key and the
# @description agents' key"). The opposite of do_box_peer_ssh_grant, which
# @description allows only the forced command peer-ssh-gate.sh:
# @description   1. per user of PEER_SHELL_USERS, its PUBLIC key: from
# @description      PEER_SHELL_KEYS_DIR/<user>.pub when set (no ssh), else
# @description      over this box's ssh to the peer (BOX_SSH_<BOX> or the
# @description      satellite alias), as that user there: an ed25519 key
# @description      ~/.ssh/id_ed25519_spl_shell_<this box> made THERE if
# @description      missing (the private key never leaves the peer) and a
# @description      Host <this box>-shell block (127.0.0.1:<port>, that key,
# @description      User <user>)
# @description   2. here, ONE TO ONE (owner poll dfc57886 = B): only in the
# @description      authorized_keys of the local user of the SAME name (one of
# @description      SHELL_GRANT_LOCAL_USERS): one line `<key> spl-<peer>-shell:<user>`,
# @description      no forced command, no restrict; that tag's old line replaced,
# @description      every other line kept, a backup written first; the same tag
# @description      in any other listed user's file is dropped. A peer user with
# @description      no local user of its name: one WARN line, no key fetched,
# @description      nothing placed, any old line of it dropped. Idempotent.
# @description The port is the one recorded for the tunnel to the peer
# @description (<state>/<peer>.conf), else REVERSE_TUNNEL_PORT, else 2222.
# @description Undo: PEER_SHELL_CMD=revoke drops the tagged lines (backup first).
# @description Prints fingerprints, never a private key. Dry run unless DRY_RUN=0.
# @param PEER_SHELL_USERS (required) - the peer's users that get a shell here, space separated
# @param PEER_SHELL_CMD (optional) - grant (default) | revoke
# @param FROM_BOX (optional) - the peer box id (its BOX_TAG), default sat
# @param BOX_SSH_<BOX> (optional) - its ssh destination (<BOX>: upper case, - as _), default the satellite alias
# @param SATELLITE_ALIAS (optional) - default satellite (do_satellite_ssh_config)
# @param PEER_SHELL_KEYS_DIR (optional) - a dir of <user>.pub files: take the keys from there, no ssh to the peer
# @param SHELL_GRANT_LOCAL_USERS (optional) - local users whose authorized_keys may get a line (each only its own name's), default SPOOL_AGENT_USER of <spool root>/box.env
# @param REVERSE_TUNNEL_PORT (optional) - the tunnel port on the peer when none is recorded, default 2222
# @param REVERSE_TUNNEL_STATE_DIR (optional) - default SPL_VAR_APP_DIR/reverse-tunnel
# @param SPOOL_ROOT (optional) - default /var/spool-hub (its box.env names this box: SPOOL_BOX_TAG)
# @param DRY_RUN (optional) - 1 (default) or 0
# @example PEER_SHELL_USERS="<AGENT_USER> <OWNER_USER>" ./run -a do_box_peer_shell_grant
# @example PEER_SHELL_USERS="<AGENT_USER>" PEER_SHELL_CMD=revoke DRY_RUN=0 ./run -a do_box_peer_shell_grant
#------------------------------------------------------------------------------
do_box_peer_shell_grant() {
  local cmd="${PEER_SHELL_CMD:-grant}" box="${FROM_BOX:-sat}" root="${SPOOL_ROOT:-/var/spool-hub}" dry=1
  local benv me locals port k s dest u lu l pub line fp nomatch
  case "$cmd" in grant|revoke) ;; *) do_log "FATAL PEER_SHELL_CMD must be grant or revoke, got: '$cmd'"; return 1 ;; esac
  [[ "$box" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || { do_log "FATAL FROM_BOX must be a box id (e.g. sat), got: '$box'"; return 1; }
  spl_bpshg_names PEER_SHELL_USERS "${PEER_SHELL_USERS:-}" || return 1
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  benv="$root/box.env"
  me="$(sed -n 's/^SPOOL_BOX_TAG=\([a-z0-9][a-z0-9-]*\)$/\1/p' "$benv" 2>/dev/null | tail -n1)"
  [[ -n "$me" ]] || { do_log "FATAL $benv names no SPOOL_BOX_TAG: this box has no id"; return 1; }
  [[ "$me" != "$box" ]] || { do_log "FATAL FROM_BOX=$box is this box"; return 1; }
  locals="${SHELL_GRANT_LOCAL_USERS:-$(sed -n 's/^SPOOL_AGENT_USER=\([a-z_][a-z0-9_-]*\)$/\1/p' "$benv" 2>/dev/null | tail -n1)}"
  spl_bpshg_names SHELL_GRANT_LOCAL_USERS "$locals" || return 1
  port="$(spl_bpshg_port "$box")" || return 1
  k="$(tr 'a-z-' 'A-Z_' <<<"$box")"; s="BOX_SSH_$k"
  dest="${!s:-${SATELLITE_ALIAS:-satellite}}"
  [[ "$dest" =~ ^[A-Za-z0-9_.@-]+$ ]] || { do_log "FATAL the ssh destination must be an ssh alias or user@host, got: '$dest'"; return 1; }
  if (( dry )); then
    do_log "INFO DRY_RUN would: $cmd a full shell here for $box users [$PEER_SHELL_USERS] each only in the authorized_keys of the local user of its name, of [$locals] (tag spl-$box-shell:<user>, tunnel port $port, keys from ${PEER_SHELL_KEYS_DIR:-ssh $dest})"
    do_log "OK DRY_RUN nothing was changed. Re-run with DRY_RUN=0."
    return 0
  fi
  for u in $PEER_SHELL_USERS; do
    line="" nomatch=0
    if [[ "$cmd" == grant && " $locals " != *" $u "* ]]; then
      nomatch=1
    elif [[ "$cmd" == grant ]]; then
      pub="$(spl_bpshg_pub "$dest" "$u" "$me" "$port" "$u")" || return 1
      line="$pub spl-$box-shell:$u"
    fi
    # one to one: the line only in $u's own file; any other listed user's
    # copy of that tag (an older grant) is dropped, also when $u has no
    # local user here (no key fetched then). A revoke drops it from all.
    for lu in $locals; do
      l=""; [[ "$lu" == "$u" ]] && l="$line"
      spl_bpsg_as "$lu" bash -c "$(spl_bpshg_local_script)" box-peer-shell "spl-$box-shell:$u" "$l" ||
        { do_log "FATAL cannot write the authorized_keys of $lu"; return 1; }
    done
    if (( nomatch )); then
      do_log "WARN $u@$box: no local user $u in [$locals]: no key fetched or placed, any old line of it dropped (one to one)"
    elif [[ "$cmd" == grant ]]; then
      fp="$(ssh-keygen -lf - <<<"$pub" 2>/dev/null | cut -d' ' -f2)"
      do_log "OK $u@$box has a shell here as $u only (key ${fp:-?}); on $box, as $u: ssh $me-shell"
    else
      do_log "OK $u@$box: its shell lines dropped from [$locals]"
    fi
  done
}

# spl_bpshg_names <VAR> <list> - every word a user name, at least one
spl_bpshg_names() {
  local w n=0
  for w in $2; do
    [[ "$w" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || { do_log "FATAL $1 holds a bad user name: '$w'"; return 1; }
    n=$((n + 1))
  done
  (( n > 0 )) || { do_log "FATAL $1 names no user"; return 1; }
}

# spl_bpshg_port <peer> -> the tunnel port: the recorded one, else
# REVERSE_TUNNEL_PORT, else 2222
spl_bpshg_port() {
  local dir="${REVERSE_TUNNEL_STATE_DIR:-}" p=""
  if [[ -z "$dir" ]]; then
    declare -F spl_var_app_subdir >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../lib/bash/funcs/spl-run-paths.func.sh"
    spl_var_app_subdir dir reverse-tunnel 2>/dev/null || dir=""
  fi
  [[ -n "$dir" && -f "$dir/$1.conf" ]] && p="$(sed -n 's/^port=//p' "$dir/$1.conf")"
  p="${p:-${REVERSE_TUNNEL_PORT:-2222}}"
  [[ "$p" =~ ^[0-9]{4,5}$ ]] || { do_log "FATAL the tunnel port must be a port, got: '$p'" >&2; return 1; }
  echo "$p"
}

# spl_bpshg_pub <dest> <user> <me> <port> <login> -> "ssh-ed25519 <b64>" of
# that peer user: from PEER_SHELL_KEYS_DIR, else made / read on the peer
spl_bpshg_pub() {
  local dest="$1" u="$2" pub err
  if [[ -n "${PEER_SHELL_KEYS_DIR:-}" ]]; then
    pub="$(head -n1 "$PEER_SHELL_KEYS_DIR/$u.pub" 2>/dev/null)"
  else
    err="$(mktemp)" || return 1
    # shellcheck disable=SC2029 # the command is built for the remote shell on purpose
    pub="$(ssh -o BatchMode=yes "$dest" "$(printf '%q ' sudo -n -u "$u" -H bash -c "$(spl_bpshg_peer_script)" box-peer-shell "$3" "$4" "$5")" </dev/null 2>"$err")" ||
      { do_log "FATAL on ${dest}: no key for $u: $(tail -n1 "$err")" >&2; rm -f "$err"; return 1; }
    rm -f "$err"; pub="$(tail -n1 <<<"$pub")"
  fi
  [[ "$pub" =~ ^ssh-ed25519\ [A-Za-z0-9+/]+=*(\ .*)?$ ]] || { do_log "FATAL no ed25519 public key for $u" >&2; return 1; }
  cut -d' ' -f1,2 <<<"$pub"
}

# The step on the peer, as the granted user: the key (made there if missing)
# and the Host <me>-shell block; prints the PUBLIC key last.
spl_bpshg_peer_script() {
  cat <<'SCRIPT'
me="$1" port="$2" login="$3"
umask 077
mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh" || exit 1
key="$HOME/.ssh/id_ed25519_spl_shell_$me"
[ -f "$key" ] || ssh-keygen -q -t ed25519 -N '' -C "spl-shell-$me" -f "$key" </dev/null >/dev/null || exit 1
cfg="$HOME/.ssh/config" b="# csi-spl:peer-shell:$me begin" e="# csi-spl:peer-shell:$me end"
touch "$cfg"
[ "$(grep -cxF -- "$b" "$cfg")" = "$(grep -cxF -- "$e" "$cfg")" ] || { echo "$cfg: a '$b' line without its end line, fix it by hand" >&2; exit 1; }
awk -v b="$b" -v e="$e" '$0==b{s=1} !s{print} $0==e{s=0}' "$cfg" >"$cfg.new" || exit 1
printf '%s\nHost %s-shell\n  HostName 127.0.0.1\n  Port %s\n  User %s\n  IdentityFile %s\n  IdentitiesOnly yes\n  StrictHostKeyChecking accept-new\n%s\n' \
  "$b" "$me" "$port" "$login" "$key" "$e" >>"$cfg.new" && mv "$cfg.new" "$cfg" && chmod 600 "$cfg" || exit 1
cat "$key.pub"
SCRIPT
}

# The step here, as the local user: back up authorized_keys, drop the line of
# that tag, append the new one (none: a revoke).
spl_bpshg_local_script() {
  cat <<'SCRIPT'
tag="$1" line="$2"
umask 077
mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh" || exit 1
ak="$HOME/.ssh/authorized_keys"
touch "$ak"
if [ -n "$line" ]; then
  grep -qxF -- "$line" "$ak" && [ "$(grep -c -- " $tag\$" "$ak")" = 1 ] && exit 0
else
  grep -q -- " $tag\$" "$ak" || exit 0
fi
cp -p "$ak" "$ak.bak-spl-shell-$(date -u +%Y%m%dT%H%M%SZ)" || exit 1
grep -v -- " $tag\$" "$ak" >"$ak.new"
[ -z "$line" ] || printf '%s\n' "$line" >>"$ak.new"
chmod 600 "$ak.new" && mv "$ak.new" "$ak"
SCRIPT
}

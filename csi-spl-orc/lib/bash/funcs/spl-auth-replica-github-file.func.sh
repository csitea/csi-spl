#!/bin/bash
# spl-auth-replica-github-file.func.sh - one user's GitHub token file
# ($HOME/.github/.csi/crs) for do_spl_auth_replica_github (SPL-9953): read it,
# ask GitHub about a token, install a new one. A token goes over pipes and the
# environment of one gh call, never argv, a here-string or a line of output.

# _arg_as <user> <command...>: run as that user.
_arg_as() { local u="$1"; shift; if [[ "$u" == "$(id -un)" ]]; then "$@"; else sudo -n -u "$u" "$@"; fi; }

_arg_file() { local h; h="$(getent passwd "$1" | cut -d: -f6)"; [[ "$h" == /?* ]] && echo "$h/.github/.csi/crs"; }

# _arg_read <user> <file>: "none", or "<sha256 of the file> <token>" ("-" = no token line); else exit 1.
_arg_read() {
  local raw tok
  raw="$(_arg_as "$1" bash -c '[[ -e "$1" || -L "$1" ]] || { echo none; exit 0; }; sha256sum <"$1" | cut -c1-64 && cat -- "$1"' _ "$2" 2>/dev/null)" || return 1
  [[ "$raw" != none ]] || { echo none; return 0; }
  [[ "${raw%%$'\n'*}" =~ ^[0-9a-f]{64}$ ]] || return 1
  tok="$(printf '%s\n' "$raw" | tail -n +2 | GH_BOX_TOKEN_FILE=/dev/stdin gh_box_token_read 2>/dev/null)"
  printf '%s %s\n' "${raw%%$'\n'*}" "${tok:--}"
}

# _arg_ask <token>: "<account id>", "refused" (a 401 only), else "unknown".
_arg_ask() {
  local out id
  [[ "$1" =~ ^[A-Za-z0-9_]{20,255}$ ]] || { echo refused; return 0; }
  out="$(GH_TOKEN="$1" timeout 10 gh api --hostname github.com -i user 2>/dev/null </dev/null | tr -d '\r')"
  id="$(printf '%s\n' "$out" | sed '1,/^$/d' | jq -r '.id // empty' 2>/dev/null)"
  if [[ "$out" =~ ^HTTP/[0-9.]+\ 200 && "$id" =~ ^[1-9][0-9]*$ ]]; then echo "$id"
  elif [[ "$out" =~ ^HTTP/[0-9.]+\ 401 ]]; then echo refused; else echo unknown; fi
}

# _arg_put_script: run as the file's user, the token on stdin: $1 the file, $2
# its sha256 as read ("none" = no file); a file changed since then is kept.
_arg_put_script() {
  cat <<'S'
set -euo pipefail; umask 077
f="$1"; d="${f%/*}"; seen=0; IFS= read -r t
[[ ! -L "$f" && ! -L "$d" ]]; mkdir -p "$d"; chmod 700 "$d"
tmp="$(mktemp "$d/.crs.XXXXXX")"; trap 'rm -f -- "$tmp"' EXIT
{ if [[ -e "$f" ]]; then while IFS= read -r l || [[ -n "$l" ]]; do
    if [[ "$l" =~ ^[[:space:]]*(export[[:space:]]+)?(ALL_CSI_GITHUB_TOKEN|GITHUB_TOKEN)= ]]; then
      printf '%s%s=%s\n' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "$t"; [[ "${BASH_REMATCH[2]}" == GITHUB_TOKEN ]] || seen=1
    else printf '%s\n' "$l"; fi; done <"$f"; fi
  ((seen)) || printf 'ALL_CSI_GITHUB_TOKEN=%s\n' "$t"; } >"$tmp"
now=none; [[ ! -e "$f" ]] || now="$(sha256sum <"$f" | cut -c1-64)"
[[ "$now" == "$2" ]]
[[ "$now" == none ]] || { rm -f -- "$f.replaced"; cp -p -- "$f" "$f.replaced"; chmod 600 "$f.replaced"; }
mv -f -- "$tmp" "$f"
S
}

# _arg_install <state dir> <dry> <user> <token> <its account id>: the token into
# that user's file. github.account.<user> = the last account GitHub accepted there.
_arg_install() {
  local st="$1" dry="$2" u="$3" tok="$4" id="$5" f have sha old was rec
  f="$(_arg_file "$u")" && have="$(_arg_read "$u" "$f")" || { _arg_say "FAILED $u: the token file cannot be read"; return 1; }
  sha="${have%% *}"; old="${have#* }"; rec="$(cat "$st/github.account.$u" 2>/dev/null)"
  if [[ "$old" == "$tok" ]]; then
    ((dry)) || echo "$id" >"$st/github.account.$u"
    _arg_say "$u: up to date"; return 0
  fi
  if [[ "$sha" == none ]]; then was="${rec:-$id}"; elif [[ "$old" == - ]]; then was=""
  else was="$(_arg_ask "$old")"; [[ "$was" != refused ]] || was="$rec"; fi
  [[ "$was" != unknown ]] || { _arg_say "$u: nothing changed: could not ask GitHub about the token here"; return 1; }
  [[ -n "$was" ]] || { _arg_say "$u: nothing changed: the GitHub account of the file here is not known"; return 1; }
  [[ "$was" == "$id" ]] || { _arg_say "$u: REFUSED: the new token is of another GitHub account"; return 1; }
  ((dry == 0)) || { _arg_say "PLAN $u: install the new token (DRY_RUN)"; return 0; }
  printf '%s\n' "$tok" | _arg_as "$u" bash -c "$(_arg_put_script)" _ "$f" "$sha" 2>/dev/null || { _arg_say "FAILED $u: the token file was not written"; return 1; }
  echo "$id" >"$st/github.account.$u"; _arg_say "$u: the new token is installed"
}

#!/usr/bin/env bash
# tax-index-send.sh <data dir> - the main finance box sends a changed yearly
# tax index to the stand-in box (SPL-9637; owner HUM-10, t1 1dfda844, msg
# e2cc82e9: "May <main box> send the changed tax index to <standby box> by itself, with a key
# that can write only that file?" - "A - Yes"). tax-sync-cron.sh runs it after
# its own weekly sync; the stand-in's forced command is tax-index-receive.sh.
#
# Off by default: it does nothing unless box.env (or the env) sets
# TAX_INDEX_PUSH_SSH to an ssh host alias of the box user's ssh config. The
# route, the login, the key (a pair made only for this) and the pinned host
# key all live in that alias, on the box, never in this repository.
#
# For each year of the current UTC year, the one before and the one after
# whose <data dir>/<year>/index.tsv exists here: ask the stand-in for its
# sha256 ("sum YYYY"); equal = nothing sent; else "put YYYY <sha256>" with the
# file on stdin, the sha256 being the whole file's here, so the stand-in refuses
# one that arrives cut off; then compare the sha256 it answers. Printed: one
# line a year, "OK ..." or "WARN ..."; never a row, a value, a path or the alias. A failed year is
# tried again at the next weekly run.
#
# Env: TAX_INDEX_PUSH_SSH (box.env key, empty = off), TAX_INDEX_SSH (the ssh
# program, default ssh; tests), TAX_INDEX_SEND_NOW (epoch s, tests),
# TAX_INDEX_SSH_TIMEOUT (s a call, default 120; at most 6 calls a run, and
# tax-sync-cron.sh's limit on this script covers them all).
# Exit: 0 every year sent or unchanged (or off), 1 a year failed.
set -uo pipefail

here="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=../../../lib/bash/funcs/spl-cloud-cnf.func.sh
source "$here/../../../lib/bash/funcs/spl-cloud-cnf.func.sh" || { echo "WARN tax index not sent: cannot read the box settings"; exit 1; }
alias_="$(spl_box_key TAX_INDEX_PUSH_SSH)"
[[ -n "$alias_" ]] || exit 0
[[ "$alias_" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || { echo "WARN tax index not sent: TAX_INDEX_PUSH_SSH is not a plain ssh host alias"; exit 1; }
data="${1:?usage: tax-index-send.sh <data dir>}"
now="${TAX_INDEX_SEND_NOW:-$EPOCHSECONDS}"
[[ "$now" =~ ^[0-9]+$ ]] || { echo "WARN tax index not sent: TAX_INDEX_SEND_NOW must be whole seconds"; exit 1; }
tmo="${TAX_INDEX_SSH_TIMEOUT:-120}"

call() { # "sum YYYY" | "put YYYY <sha256>" < stdin -> the stand-in's one answer line
  timeout "$tmo" "${TAX_INDEX_SSH:-ssh}" -T -o BatchMode=yes -o ConnectTimeout=30 \
    -o ServerAliveInterval=15 -o ServerAliveCountMax=4 "$alias_" "$1" 2>/dev/null | sed -n 1p
}
why() { # ANSWER -> a reason safe to log
  if [[ "$1" =~ ^REFUSED\ [a-z0-9\ ,-]{1,80}$ ]]; then echo "the stand-in ${1,,}"
  elif [[ -z "$1" ]]; then echo "no answer (no route, login refused or timed out)"
  else echo "an unexpected answer"; fi
}

send_year() { # YEAR FILE
  local y="$1" f="$2" mine theirs ans
  mine="$(sha256sum "$f" | cut -d' ' -f1)"
  theirs="$(call "sum $y" </dev/null)"
  [[ "$theirs" =~ ^([0-9a-f]{64}|none)$ ]] || { echo "WARN tax index $y not sent: $(why "$theirs"); tried again next week"; return 1; }
  [[ "$theirs" == "$mine" ]] && { echo "OK tax index $y unchanged on the stand-in box"; return 0; }
  ans="$(call "put $y $mine" <"$f")"
  [[ "$ans" =~ ^OK\ [0-9a-f]{64}$ ]] || { echo "WARN tax index $y not sent: $(why "$ans"); tried again next week"; return 1; }
  [[ "${ans#OK }" == "$mine" ]] || { echo "WARN tax index $y sent but the stand-in's sha256 differs; tried again next week"; return 1; }
  echo "OK tax index $y sent to the stand-in box, sha256 match"
}

cur="$(date -u -d "@$now" +%Y)" rc=0
for y in $(( cur - 1 )) "$cur" $(( cur + 1 )); do
  f="$data/$y/index.tsv"
  [[ -f "$f" && -r "$f" ]] || continue
  send_year "$y" "$f" || rc=1
done
exit "$rc"

#!/usr/bin/env bash
# claude-account-moves.sh <plan|apply> <claude.json> - one user's half of
# do_spl_claude_account_moves (SPL-8389, spec 058 "Claude account moves").
# Run AS the user who owns the file (the action uses sudo -n -u <user> for
# another user), so the file, its .bak and the replacement stay that user's.
#
# Stdin: the trusted e-mail addresses, one a line (never argv: an address in
# argv shows in every process list). Reads knownAccounts of the file, keeps
# the accounts whose emailAddress is trusted (whole address, any letter case),
# and UNIONs approvedAccountMoves with every directed pair of their
# "login:<account uuid>:<org uuid>" keys, "<from>><to>": true. An entry already
# there is kept as it is; one that says false is set true (the owner approves
# every move between the owner's own accounts); nothing is ever removed.
#
# apply: only when something is to add, and only while holding Claude Code's
# own config lock, <file>.lock (SPL-8511): Claude Code (proper-lockfile, seen
# in 2.1.311) mkdirs that directory around every save, re-reads the file
# under it and refreshes its mtime while it holds it. The helper mkdirs it
# too (waits up to CLAUDE_MOVES_LOCK_WAIT s, default 30, then exit 1 with
# nothing written; a lock older than CLAUDE_MOVES_LOCK_STALE s, default 30,
# is a dead holder's and is removed), then reads, builds and writes under it,
# and removes it. Under the lock: a .bak first (mode 0600), then a temp file
# in the same directory, mode 0600, checked as JSON, mv'd over the file; the
# file must still be the one read (sha256), else it is read again (3 tries),
# so a writer that takes no lock (an older claude) is not overwritten either.
#
# Stdout, one line, counts only (never an address, uuid or token):
#   known=<accounts in knownAccounts> trusted=<trusted addresses>
#   matched=<trusted addresses seen here> unseen=<trusted, not seen here>
#   keys=<login keys of the matched> have=<approvedAccountMoves entries>
#   add=<entries to add or set true> wrote=<0|1>
# Exit: 0 done (or nothing to do), 1 an error (named on stderr), 3 no file.
set -uo pipefail
mode="${1:-}"; f="${2:-}"
[[ "$mode" == plan || "$mode" == apply ]] || { echo "FATAL mode must be plan or apply, got '$mode'" >&2; exit 1; }
[[ -n "$f" ]] || { echo "FATAL no file named" >&2; exit 1; }
[[ -e "$f" ]] || exit 3
[[ -f "$f" && ! -L "$f" ]] || { echo "FATAL $f is not a regular file" >&2; exit 1; }
command -v jq >/dev/null || { echo "FATAL no jq" >&2; exit 1; }
trusted="$(tr -d '\r')"

# The jq program: $tr is the trusted list; $out "counts" prints the counts
# line, "doc" the new document.
read -r -d '' PROG <<'JQ'
def ids: test("^[A-Za-z0-9-]+$");
($tr | ascii_downcase | split("\n") | map(gsub("^\\s+|\\s+$"; "")) | map(select(test("^[^@\\s]+@[^@\\s]+$"))) | unique) as $t
| (if (.knownAccounts // {} | type) == "object" then (.knownAccounts // {}) else error("knownAccounts is not an object") end) as $ka
| (if (.approvedAccountMoves // {} | type) == "object" then (.approvedAccountMoves // {}) else error("approvedAccountMoves is not an object") end) as $have
| [ $ka | to_entries[] | select((.value.emailAddress // "" | tostring | ascii_downcase) as $e | any($t[]; . == $e)) ] as $m
| ([ $m[] | (.value.emailAddress | ascii_downcase) ] | unique) as $seen
| ([ $m[] | .key as $a | select($a | ids) | (.value.organizations // {} | if type == "object" then keys[] else empty end) as $o
     | select($o | ids) | "login:\($a):\($o)" ] | unique) as $keys
| ([ $keys[] as $x | $keys[] as $y | select($x != $y) | "\($x)>\($y)" ]) as $pairs
| ([ $pairs[] | select($have[.] != true) ]) as $add
| if $out == "counts" then
    "known=\($ka | length) trusted=\($t | length) matched=\($seen | length) unseen=\(($t | length) - ($seen | length)) keys=\($keys | length) have=\($have | length) add=\($add | length)"
  else .approvedAccountMoves = ($have + ([ $add[] | {key: ., value: true} ] | from_entries)) end
JQ

# run_jq <counts|doc> <file>: the program on <file>.
run_jq() { jq -r --arg out "$1" --rawfile tr <(printf '%s\n' "$trusted") "$PROG" "$2"; }

# lock_take: mkdir <file>.lock, Claude Code's lock; 1 = still held by a live
# holder after CLAUDE_MOVES_LOCK_WAIT s. One "waiting" line on stderr.
lock_take() {
  local end=$((SECONDS + ${CLAUDE_MOVES_LOCK_WAIT:-30})) said="" age
  until mkdir -- "$lock" 2>/dev/null; do
    age=$(($(date +%s) - $(stat -c %Y -- "$lock" 2>/dev/null || date +%s)))
    if ((age > ${CLAUDE_MOVES_LOCK_STALE:-30})); then
      rmdir -- "$lock" 2>/dev/null && echo "WARN removed a stale $lock (${age} s old)" >&2; continue
    fi
    ((SECONDS < end)) || return 1
    [[ -n "$said" ]] || { said=1; echo "waiting: $lock is held (a running claude is saving)" >&2; }
    sleep 0.2
  done
  held=1
}
held=""
lock="$f.lock"
trap '[[ -z "$held" ]] || rmdir -- "$lock" 2>/dev/null' EXIT

umask 077
d="$(dirname "$f")"
for _ in 0 1 2 3; do
  sum="$(sha256sum <"$f")"
  line="$(run_jq counts "$f")" || { echo "FATAL $f does not read as a claude config" >&2; exit 1; }
  if [[ "$mode" == plan || "${line##*add=}" == 0 ]]; then echo "$line wrote=0"; exit 0; fi
  if [[ -z "$held" ]]; then
    lock_take || { echo "FATAL $lock held for ${CLAUDE_MOVES_LOCK_WAIT:-30} s; nothing written" >&2; exit 1; }
    continue
  fi
  tmp="$(mktemp "$d/.claude.json.moves.XXXXXXXX")" || { echo "FATAL cannot make a temp file in $d" >&2; exit 1; }
  if ! run_jq doc "$f" >"$tmp" || ! jq -e 'type == "object"' "$tmp" >/dev/null; then
    rm -f -- "$tmp"; echo "FATAL the new $f does not build" >&2; exit 1
  fi
  chmod 600 "$tmp"
  [[ "$(sha256sum <"$f")" == "$sum" ]] || { rm -f -- "$tmp"; continue; }
  if ! { cp -p -- "$f" "$f.bak" && chmod 600 "$f.bak"; }; then rm -f -- "$tmp"; echo "FATAL cannot write $f.bak" >&2; exit 1; fi
  mv -f -- "$tmp" "$f" || { rm -f -- "$tmp"; echo "FATAL cannot replace $f" >&2; exit 1; }
  echo "$line wrote=1"; exit 0
done
echo "FATAL $f changed under every one of 3 tries; nothing written" >&2
exit 1

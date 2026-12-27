#!/usr/bin/env bash
# claude-account-moves.sh <plan|apply|pairs> <claude.json> - one user's half of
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
# The hold is bounded (SPL-8528): Claude Code takes a lock older than 10 s
# as stale, and the helper never refreshes its mtime, so it mv's only while
# the lock is younger than CLAUDE_MOVES_LOCK_HOLD s (default 5, at most 8)
# AND is still the directory it made (device, inode and mtime, read right
# after its mkdir); else exit 1, nothing written. On exit (any path, TERM,
# INT and HUP included) it removes the lock only while it is still that
# directory, never a claude's that replaced it, and removes its temp file.
#
# Stdout, one line, counts only (never an address, uuid or token):
#   known=<accounts in knownAccounts> trusted=<trusted addresses>
#   matched=<trusted addresses seen here> unseen=<trusted, not seen here>
#   keys=<login keys of the matched> have=<approvedAccountMoves entries>
#   add=<entries to add or set true> wrote=<0|1>
# pairs (SPL-8393): reads only, takes no lock. One line per directed pair of
# the matched accounts, "held <from>><to>" or "missing <from>><to>", then
# "pairs= held= missing= other= unseen=" (other: entries already there that
# are no such pair). An account is its label, acct-<8 hex> (the sha256 of its
# uuid, as agent-login-cred.sh acct); one with several organizations is held
# only when every one of its moves is. The uuids reach sha256sum on stdin.
# Exit: 0 done (or nothing to do), 1 an error (named on stderr), 3 no file.
set -uo pipefail
mode="${1:-}"; f="${2:-}"
[[ "$mode" == plan || "$mode" == apply || "$mode" == pairs ]] || { echo "FATAL mode must be plan, apply or pairs, got '$mode'" >&2; exit 1; }
[[ -n "$f" ]] || { echo "FATAL no file named" >&2; exit 1; }
[[ -e "$f" ]] || exit 3
[[ -f "$f" && ! -L "$f" ]] || { echo "FATAL $f is not a regular file" >&2; exit 1; }
command -v jq >/dev/null || { echo "FATAL no jq" >&2; exit 1; }
trusted="$(tr -d '\r')"

# The jq program: $tr is the trusted list; $out "counts" prints the counts
# line, "pairs" "<from uuid> <to uuid> <held 0|1>" lines and "other <n>",
# "doc" the new document.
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
  elif $out == "pairs" then
    ($pairs[] | . as $p | (split(">") | map(split(":")[1]) | join(" ")) + (if $have[$p] == true then " 1" else " 0" end)),
    "other \([ $have | keys[] | select(. as $k | any($pairs[]; . == $k) | not) ] | length)"
  else .approvedAccountMoves = ($have + ([ $add[] | {key: ., value: true} ] | from_entries)) end
JQ

# run_jq <counts|pairs|doc> <file>: the program on <file>.
run_jq() { jq -r --arg out "$1" --rawfile tr <(printf '%s\n' "$trusted") "$PROG" "$2"; }

# pairs_report: the pairs mode's lines.
pairs_report() {
  local counts out x y h k other=0 held=0 missing=0
  local -A lab=() ok=()
  { counts="$(run_jq counts "$f")" && out="$(run_jq pairs "$f")"; } || { echo "FATAL $f does not read as a claude config" >&2; return 1; }
  while read -r x y h; do
    [[ "$x" != other ]] || { other="$y"; continue; }
    for k in "$x" "$y"; do [[ -n "${lab[$k]:-}" ]] || lab[$k]="acct-$(printf '%s' "$k" | sha256sum | cut -c1-8)"; done
    k="${lab[$x]}>${lab[$y]}"
    [[ "$h" == 1 && "${ok[$k]:-1}" == 1 ]] && ok[$k]=1 || ok[$k]=0
  done <<<"$out"
  while read -r k; do
    [[ -n "$k" ]] || continue
    if [[ "${ok[$k]}" == 1 ]]; then held=$((held + 1)); echo "held $k"; else missing=$((missing + 1)); echo "missing $k"; fi
  done < <(printf '%s\n' "${!ok[@]}" | sort)
  [[ "$counts" =~ unseen=([0-9]+) ]]
  echo "pairs=$((held + missing)) held=$held missing=$missing other=$other unseen=${BASH_REMATCH[1]}"
}

# lock_take: mkdir <file>.lock, Claude Code's lock; 1 = still held by a live
# holder after CLAUDE_MOVES_LOCK_WAIT s. One "waiting" line on stderr.
lock_take() {
  local end=$((SECONDS + ${CLAUDE_MOVES_LOCK_WAIT:-30})) said="" age t
  until t="${EPOCHREALTIME//[!0-9]/}"; mkdir -- "$lock" 2>/dev/null; do
    age=$(($(date +%s) - $(stat -c %Y -- "$lock" 2>/dev/null || date +%s)))
    if ((age > ${CLAUDE_MOVES_LOCK_STALE:-30})); then
      rmdir -- "$lock" 2>/dev/null && echo "WARN removed a stale $lock (${age} s old)" >&2; continue
    fi
    ((SECONDS < end)) || return 1
    [[ -n "$said" ]] || { said=1; echo "waiting: $lock is held (a running claude is saving)" >&2; }
    sleep 0.2
  done
  held="$(lock_id)" t0="$t"
}
# lock_id: what makes <file>.lock the directory this helper made: its
# device, inode and mtime (ns). The helper never touches it, so a lock a
# claude makes after taking ours as stale (>= 10 s later) differs.
lock_id() { stat -c '%d:%i:%.9Y' -- "$lock" 2>/dev/null; }
# lock_ours: the lock is still the one this helper made.
lock_ours() { [[ -n "$held" && "$(lock_id)" == "$held" ]]; }
# hold_ok: the lock was taken under CLAUDE_MOVES_LOCK_HOLD s ago (ms).
hold_ok() { local now="${EPOCHREALTIME//[!0-9]/}"; ((${now:0:-3} - ${t0:0:-3} < hold_ms)); }
# cleanup: on every exit path, the temp copy goes and our lock is released.
# shellcheck disable=SC2317  # called by the EXIT trap
cleanup() {
  [[ -z "$tmp" ]] || rm -f -- "$tmp"
  if lock_ours; then rmdir -- "$lock" 2>/dev/null
  elif [[ -n "$held" ]]; then echo "WARN $lock is no longer the one this helper made: left to its holder" >&2; fi
}
if [[ "$mode" == pairs ]]; then pairs_report; exit; fi
held="" t0="" tmp=""
lock="$f.lock"
hold_s="${CLAUDE_MOVES_LOCK_HOLD:-5}"
[[ "$hold_s" =~ ^[1-8]$ ]] || { echo "FATAL CLAUDE_MOVES_LOCK_HOLD must be 1..8 s (Claude Code takes a 10 s old lock as stale), got '$hold_s'" >&2; exit 1; }
hold_ms=$((hold_s * 1000))
trap cleanup EXIT
trap 'exit 129' HUP; trap 'exit 130' INT; trap 'exit 143' TERM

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
  tmp="$(mktemp "$d/.claude.json.moves.XXXXXXXX")" || { tmp=""; echo "FATAL cannot make a temp file in $d" >&2; exit 1; }
  if ! run_jq doc "$f" >"$tmp" || ! jq -e 'type == "object"' "$tmp" >/dev/null; then
    echo "FATAL the new $f does not build" >&2; exit 1
  fi
  chmod 600 "$tmp"
  [[ "$(sha256sum <"$f")" == "$sum" ]] || { rm -f -- "$tmp"; tmp=""; continue; }
  if ! { cp -p -- "$f" "$f.bak" && chmod 600 "$f.bak"; }; then echo "FATAL cannot write $f.bak" >&2; exit 1; fi
  if ! { hold_ok && lock_ours; }; then echo "FATAL $lock held over ${hold_s} s or no longer ours; nothing written" >&2; exit 1; fi
  mv -f -- "$tmp" "$f" || { echo "FATAL cannot replace $f" >&2; exit 1; }
  tmp=""; echo "$line wrote=1"; exit 0
done
echo "FATAL $f changed under every one of 3 tries; nothing written" >&2
exit 1

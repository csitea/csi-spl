#!/bin/bash
#------------------------------------------------------------------------------
# @description The ONE lock that serialises every move of the self-updating
# @description <shared checkout>-desk-cron checkout (bug round 2 row 03). Up to
# @description 16 crontab lines fetch and `git checkout --detach origin/<trunk>`
# @description in that checkout, several in the same minute, while the desk
# @description reconcile tick judges "is HEAD on trunk?". Unserialised, a tick
# @description read HEAD and trunk between another line's fetch and checkout,
# @description or a half-written tree, and reported (or "recovered") a checkout
# @description that was only moving. The lock file lives in that checkout's own
# @description git directory, so every line and the tick of ONE checkout share
# @description it and two checkouts never block each other.
# @description Sourced by every install-cron action and by desk-reconcile-cron.sh;
# @description it never exits and sets no trap.
#------------------------------------------------------------------------------

# The lock file name, inside `git rev-parse --absolute-git-dir` of the checkout.
SPL_DESK_CRON_LOCK_NAME="${SPL_DESK_CRON_LOCK_NAME:-desk-cron-checkout.lock}"

# The fetch stamp, inside the same git directory: the epoch second the last
# fetch of this checkout started (SPL-8698).
SPL_DESK_CRON_FETCH_STAMP="${SPL_DESK_CRON_FETCH_STAMP:-desk-cron-fetch.at}"

#------------------------------------------------------------------------------
# @description Print the crontab prefix that moves <src> to origin/<trunk>
# @description under the lock: cd, then flock (waits up to
# @description DESK_CRON_LOCK_WAIT seconds, default 300) around fetch +
# @description checkout. It ends in "; ", so the job after it runs even when the
# @description move failed, as before (the reconcile tick reports a stuck tree).
# @description ONE FETCH PER CHECKOUT PER INTERVAL (SPL-8698): up to 16 lines
# @description start in the same minute and each one fetched; on a loaded box
# @description that was ~1,700 processes per 10 min. Under the lock, a line
# @description fetches only when the stamp <git dir>/desk-cron-fetch.at is
# @description DESK_CRON_FETCH_MIN_S seconds old or more (default 50, so a line
# @description each minute still fetches each minute; 0 = every line fetches),
# @description then checks out origin/<trunk> as before. The check is bash
# @description builtins only ($EPOCHSECONDS, read): no extra process. A stamp it
# @description cannot write (another user's) only means every line fetches, as
# @description before; a stamp in the future (clock set back) counts as old.
# @param src (required) - the checkout path (SPL_DESK_CRON_SRC)
# @param trunk (required) - the trunk branch, already checked as a branch name
# @return 0
# @example pre="$(spl_desk_cron_update_pre "$src" "$trunk")"
#------------------------------------------------------------------------------
spl_desk_cron_update_pre() {
  local src="$1" trunk="$2" wait="${DESK_CRON_LOCK_WAIT:-300}" min="${DESK_CRON_FETCH_MIN_S:-50}"
  [[ "$wait" =~ ^[0-9]+$ ]] || wait=300
  [[ "$min" =~ ^[0-9]{1,5}$ ]] || min=50
  # No percent sign may reach the line: cron turns an unescaped one into a newline.
  printf 'cd %s && d="$(git rev-parse --absolute-git-dir)" && flock -w %s "$d/%s" bash -c '\''f="$0/%s"; t=0; read -r t 2>/dev/null <"$f"; [[ $t =~ ^[0-9]+$ ]] || t=0; n=$EPOCHSECONDS; if (( n - t >= %s || n < t )); then git fetch -q origin %s || exit 1; { echo "$n" >"$f"; } 2>/dev/null; fi; git checkout -q --detach origin/%s'\'' "$d"; ' \
    "$src" "$wait" "$SPL_DESK_CRON_LOCK_NAME" "$SPL_DESK_CRON_FETCH_STAMP" "$((10#$min))" "$trunk" "$trunk"
}

#------------------------------------------------------------------------------
# @description Print the SHORT form of the prefix above (SPL-8957): one call
# @description of <src>/<org>-<app>-orc/src/bash/scripts/desk-cron-update.sh,
# @description which runs the very same prefix text (spl_desk_cron_update_pre,
# @description the lock wait and the fetch interval passed as they are now).
# @description For a line that does not fit cron's 1000-char limit with the
# @description prefix inlined: the @reboot agent boot restore (boot gate +
# @description prefix + job was 1159 chars). Ends in "; " like the long form.
# @param src (required) - the checkout path (SPL_DESK_CRON_SRC)
# @param trunk (required) - the trunk branch, already checked as a branch name
# @return 0
# @example pre="$(spl_desk_cron_update_call "$src" "$trunk")"
#------------------------------------------------------------------------------
spl_desk_cron_update_call() {
  local src="$1" trunk="$2" wait="${DESK_CRON_LOCK_WAIT:-300}" min="${DESK_CRON_FETCH_MIN_S:-50}"
  [[ "$wait" =~ ^[0-9]+$ ]] || wait=300
  [[ "$min" =~ ^[0-9]{1,5}$ ]] || min=50
  printf '%s/%s-orc/src/bash/scripts/desk-cron-update.sh %s %s %s %s; ' \
    "$src" "${SPL_ORG_APP:?SPL_ORG_APP unset}" "$src" "$trunk" "$wait" "$((10#$min))"
}

# The longest crontab line an install action writes (SPL-8957). Debian cron
# refuses a command over 1000 characters ("command too long"), and with it the
# WHOLE new crontab; the whole line is held to it, schedule included.
SPL_CRON_LINE_MAX="${SPL_CRON_LINE_MAX:-1000}"

#------------------------------------------------------------------------------
# @description Refuse a crontab that cron would refuse for its length
# @description (SPL-8957): a line that is not a comment and is longer than
# @description SPL_CRON_LINE_MAX bytes (1000). One FATAL line (do_log, else
# @description stderr) names the line number, its length and its tail (the
# @description tag). Every desk-cron install action calls it on the crontab it
# @description would write, in DRY_RUN=1 as well as DRY_RUN=0, before it
# @description prints a diff or writes anything.
# @param file (required) - the crontab as it would be written
# @return 0 every line fits, 1 refused
# @example spl_cron_lines_fit "$tmp/after" || return 1
#------------------------------------------------------------------------------
spl_cron_lines_fit() {
  local max="${SPL_CRON_LINE_MAX:-1000}" bad msg
  [[ "$max" =~ ^[0-9]+$ ]] || max=1000
  bad="$(LC_ALL=C awk -v m="$max" '!/^[[:space:]]*(#|$)/ && length($0) > m {
    printf "line %d is %d chars (...%s)", NR, length($0), substr($0, length($0) - 59); exit }' "$1")"
  [[ -z "$bad" ]] && return 0
  bad="${bad//\*/?}"   # do_log expands a glob (spl_desk_cron_say)
  msg="FATAL crontab $bad: cron refuses a line over $max chars (command too long) - nothing was touched"
  if declare -F do_log >/dev/null; then do_log "$msg"; else echo "$msg" >&2; fi
  return 1
}

#------------------------------------------------------------------------------
# @description Print the lock file path of the checkout at <root>; nothing and
# @description rc 1 when <root> is not a git checkout.
# @param root (required) - the checkout path
# @return 0 printed, 1 not a git checkout
# @example lock="$(spl_desk_cron_lock_path "$ROOT")" || lock=""
#------------------------------------------------------------------------------
spl_desk_cron_lock_path() {
  local gd
  gd="$(git -C "$1" rev-parse --absolute-git-dir 2>/dev/null)" && [[ -n "$gd" ]] || return 1
  printf '%s/%s\n' "$gd" "$SPL_DESK_CRON_LOCK_NAME"
}

#------------------------------------------------------------------------------
# @description Print the crontab words that run one line's job under its own
# @description non-blocking lock (SPL-4495): "<orc>/src/bash/scripts/
# @description cron-no-stack.sh <lock> ", to put right before the job. A second
# @description start while the first still runs exits 0 at once with one SKIP
# @description line, so a job slower than its period never stacks. Every
# @description every-minute and every-few-minute installer writes it.
# @param orc (required) - the <org>-<app>-orc dir of the checkout the line runs
# @param lock (required) - the line's own lock file, an absolute path
# @return 0 printed, 1 a relative lock path or one with a blank or quote
# @example ns="$(spl_cron_no_stack_pre "$src/$SPL_ORG_APP-orc" "$logdir/cron.lock")" || return 1
#------------------------------------------------------------------------------
spl_cron_no_stack_pre() {
  local orc="$1" lock="$2"
  [[ "$lock" == /* && "$lock" =~ ^[^[:space:]\'\"]+$ ]] ||
    { echo "FATAL spl_cron_no_stack_pre: the lock must be an absolute path with no blank or quote, got: '$lock'" >&2; return 1; }
  printf '%s/src/bash/scripts/cron-no-stack.sh %s ' "$orc" "$lock"
}

#------------------------------------------------------------------------------
# @description Declare the stuck threshold of the cron-no-stack.sh line this
# @description job runs under (SPL-4768): append max=<s> to the holder record
# @description of the lock the wrapper names in CRON_NO_STACK_LOCK, so the next
# @description starts call this holder stuck only past <s>, not past the
# @description wrapper's 1800 s default. For a job that runs long by design
# @description (the file follower runs run_s); a hang past <s> still alerts.
# @description The record is rewritten in place (the same inode: flock holds).
# @description No CRON_NO_STACK_LOCK (a by-hand run) or no holder record there:
# @description nothing written.
# @param s (required) - the threshold in seconds, a whole number of 1..6
# @param s digits (11.5 days at most): a longer one test(1) cannot compare
# @return 0 declared or nothing to declare, 1 not a whole number of 1..6 digits
# @example spl_cron_no_stack_declare_max $(( run_s + 600 ))
#------------------------------------------------------------------------------
spl_cron_no_stack_declare_max() {
  local s="$1" lock="${CRON_NO_STACK_LOCK:-}" rec
  [[ "$s" =~ ^[0-9]{1,6}$ ]] || { echo "FATAL spl_cron_no_stack_declare_max: not a whole number of 1..6 digits: '$s'" >&2; return 1; }
  s=$(( 10#$s ))
  [[ -n "$lock" && -f "$lock" && -w "$lock" ]] || return 0
  IFS= read -r rec <"$lock" || true
  [[ "$rec" == pid=*" start="*" job="* ]] || return 0
  rec="${rec%% max=*}"
  printf '%s max=%s\n' "$rec" "$s" >"$lock"
}

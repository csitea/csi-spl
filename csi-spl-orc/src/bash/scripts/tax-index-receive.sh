#!/usr/bin/env bash
# tax-index-receive.sh - the forced command of the stand-in finance box's
# authorized_keys line for the tax index push (SPL-9637; owner HUM-10, t1
# 1dfda844, msg e2cc82e9: "May <main box> send the changed tax index to <standby box> by
# itself, with a key that can write only that file?" - "A - Yes"). The main
# box's tax-index-send.sh is its only caller. Its line on the stand-in box:
#
#   restrict,command="TAX_SYNC_DATA_DIR=<data dir> <checkout>/csi-spl-orc/src/bash/scripts/tax-index-receive.sh" ssh-ed25519 <key> <comment>
#
# `restrict` turns off the pty, every forward, the agent and X11; sshd runs
# this script whatever the caller asked for. It reads from the caller only
# SSH_ORIGINAL_COMMAND and stdin, and takes exactly one of:
#   sum YYYY   -> prints the sha256 of that year's index, or "none"
#   put YYYY <sha256>  -> stdin becomes that year's index, answers "OK <sha256>"
# <sha256> is the whole file's, 64 lower-case hex digits, as the sender has it:
# a dropped connection looks like a normal end of input, so only this tells a
# cut-off file from a whole one. YYYY is the current UTC year, the one before
# or the one after. Anything else: one "REFUSED <reason>" line, exit 2. The
# answer never carries a row
# or a value of the index: a sha256, "none", "OK <sha256>" or a fixed reason;
# no tool's error text goes out (stderr is closed to the caller).
#
# put: stdin goes into a 0600 temp file next to the index (cap
# TAX_INDEX_MAX_BYTES, all of it within TAX_INDEX_READ_TIMEOUT seconds, less
# than a call waits for the lock), must have the announced sha256, is checked
# (UTF-8 text, no NUL, the nine-column header do_spl_tax_sync reads, 9 tab
# fields a row, at most 10000 rows), then the old
# index is hard-linked aside, the temp file renamed over the index (atomic),
# re-hashed, and the old copy removed only when the hash holds (else put
# back). One flock on the year dir around all of it; a temp file or an old
# copy a killed run left is cleaned by the next run, under the same lock.
# Names, all in the year dir: index.tsv, .index.tsv.in.XXXXXX (temp),
# .index.tsv.prev (old copy).
#
# Env (from the authorized_keys line, never the caller): TAX_SYNC_DATA_DIR
# (default $VERO_DATA_DIR, else $HOME/var/csi-tax/vero, as tax-sync-cron.sh),
# TAX_INDEX_MAX_BYTES (default 1048576), TAX_INDEX_READ_TIMEOUT (s, default
# 45), TAX_INDEX_RECV_NOW (epoch s, tests).
# Exit: 0 done, 1 refused file or state (nothing changed), 2 refused command.
set -uo pipefail
umask 077
PATH="/usr/local/bin:/usr/bin:/bin"
export LC_ALL=C   # [0-9] is ten digits only, whatever locale sshd passes on
exec 2>/dev/null  # the caller gets the one answer line, never a tool's error text

refuse() { printf 'REFUSED %s\n' "$2"; exit "$1"; }

[[ "${SSH_ORIGINAL_COMMAND:-}" =~ ^(sum\ (20[0-9]{2})|put\ (20[0-9]{2})\ ([0-9a-f]{64}))$ ]] || refuse 2 "only sum or put of one year"
verb="${BASH_REMATCH[1]%% *}" year="${BASH_REMATCH[2]}${BASH_REMATCH[3]}" want="${BASH_REMATCH[4]}"
now="${TAX_INDEX_RECV_NOW:-$EPOCHSECONDS}"
[[ "$now" =~ ^[0-9]+$ ]] || refuse 1 "bad clock"
cur="$(date -u -d "@$now" +%Y)"
(( year >= cur - 1 && year <= cur + 1 )) || refuse 2 "year out of range"
max="${TAX_INDEX_MAX_BYTES:-1048576}"
[[ "$max" =~ ^[0-9]+$ ]] || refuse 1 "bad size limit"
read_s="${TAX_INDEX_READ_TIMEOUT:-45}"
[[ "$read_s" =~ ^[1-9][0-9]*$ ]] || refuse 1 "bad time limit"

data="${TAX_SYNC_DATA_DIR:-${VERO_DATA_DIR:-$HOME/var/csi-tax/vero}}"
[[ -d "$data" && ! -L "$data" ]] || refuse 1 "no data dir"
dir="$data/$year" idx="$data/$year/index.tsv" prev="$data/$year/.index.tsv.prev"
[[ -L "$dir" ]] && refuse 1 "year dir is a link"
if [[ ! -d "$dir" ]]; then
  [[ "$verb" == sum ]] && { echo none; exit 0; }
  mkdir -m 700 "$dir" || [[ -d "$dir" && ! -L "$dir" ]] || refuse 1 "cannot make the year dir"
fi
exec 9<"$dir" || refuse 1 "cannot open the year dir"
flock -w 60 9 || refuse 1 "busy"
[[ -L "$idx" || -L "$prev" ]] && refuse 1 "index is a link"

# a killed run: its temp file goes; an old copy goes, or comes back when the
# index is missing (killed between moving it aside and the rename)
rm -f "$dir"/.index.tsv.in.??????
if [[ -e "$prev" ]]; then
  if [[ -e "$idx" ]]; then rm -f "$prev"; else mv -f "$prev" "$idx"; fi
fi

if [[ "$verb" == sum ]]; then
  [[ -f "$idx" ]] || { echo none; exit 0; }
  sha256sum "$idx" | cut -d' ' -f1
  exit 0
fi

tmp="$(mktemp "$dir/.index.tsv.in.XXXXXX")" || refuse 1 "cannot make a temp file"
trap 'rm -f "$tmp"' EXIT
timeout -k 5 "$read_s" head -c "$(( max + 1 ))" >"$tmp"
case $? in
  0) ;; 124 | 137) refuse 1 "the file did not arrive in time" ;; *) refuse 1 "could not store the file" ;;
esac
(( $(stat -c %s "$tmp") <= max )) || refuse 1 "too large"
[[ "$(sha256sum "$tmp" | cut -d' ' -f1)" == "$want" ]] || refuse 1 "the file is not the announced one, cut off or changed"
[[ -s "$tmp" ]] || refuse 1 "empty"
(( $(tr -d '\000' <"$tmp" | wc -c) == $(stat -c %s "$tmp") )) || refuse 1 "not text"
iconv -f UTF-8 -t UTF-8 <"$tmp" >/dev/null || refuse 1 "not utf-8"
awk -F'\t' -v want=$'arrival_date\tkind\ttype\ttax_type\tperiod\tdue_date\tcategory\tsha256\tfile_name' '
  { sub(/\r$/, "") }
  NR == 1 { if ($0 != want) exit 3; next }
  $0 == "" { next }
  NF != 9 { exit 4 }
  { if (++rows > 10000) exit 5 }' "$tmp"
case $? in
  0) ;; 3) refuse 1 "header is not the nine known columns" ;;
  4) refuse 1 "a row has not 9 columns" ;; 5) refuse 1 "more than 10000 rows" ;; *) refuse 1 "check failed" ;;
esac

chmod 600 "$tmp"
[[ -e "$idx" ]] && { ln "$idx" "$prev" || refuse 1 "cannot keep the old copy"; }
mv -f "$tmp" "$idx" || { rm -f "$prev"; refuse 1 "rename failed"; }
got="$(sha256sum "$idx" | cut -d' ' -f1)"
if [[ "$got" != "$want" ]]; then
  if [[ -e "$prev" ]]; then mv -f "$prev" "$idx"; else rm -f "$idx"; fi
  refuse 1 "stored copy did not verify, old copy kept"
fi
rm -f "$prev"
echo "OK $got"

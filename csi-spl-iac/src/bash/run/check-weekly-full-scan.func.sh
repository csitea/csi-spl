#!/usr/bin/env bash
#------------------------------------------------------------------------------
# @description The WEEKLY FULL SCAN (owner 2026-10-01: "use 1, but make it
# @description friday at 17:00"). Every scanner the pre-push lint parts run on
# @description touched files runs here over the WHOLE scope, plus the ones too
# @description slow for the hook (checkov, gosec, semgrep, govulncheck, trivy,
# @description OSV, gitleaks full history, pnpm audit), for csi-spl and csi-web,
# @description at CI's versions, configs and baselines. It replaces the weekly
# @description GitHub schedules of those scanners; GitHub keeps only CodeQL (60)
# @description and DAST (68), which cannot run here.
# @description csi-spl is scanned in a throwaway detached worktree of
# @description origin/master through its own do_sec_* actions (a FAIL there is
# @description a finding NEW against the action's baseline). csi-web has no
# @description scanner baselines, so each csi-web row counts its findings and
# @description reports the change against last week's report.
# @description Output: ONE report, <WEEKLY_SCAN_DIR>/<date>.md (one row per
# @description scanner: verdict, findings, change vs last week, seconds, log),
# @description a <date>.tsv for next week's deltas, and <date>.summary.txt, the
# @description short text the cron posts to #spool-hub-ops as the ops desk. No triage,
# @description no issues.
# @description MISSED WEEK: GitHub no longer runs these weekly, so a Friday the
# @description box was down must be visible. No report from 7 days before here and
# @description no summary of it at the hub, or an unreadable hub (SPL-9627):
# @description <date>.missed.txt holds a one-line alert, which the cron posts too.
# @description DRY_RUN=1 (the default) prints the plan and scans nothing.
# @param DRY_RUN (optional) - 1 (default) prints the plan; 0 scans
# @param WEEKLY_SCAN_DIR (optional) - default ~/.cache/csi-spl/weekly-scan
# @param WEEKLY_SCAN_WEB (optional) - the csi-web checkout, default csi-web beside the shared csi-spl checkout
# @param WEEKLY_SCAN_ROWS (optional) - space list of row ids to run, default all
# @param WEEKLY_SCAN_ROW_TIMEOUT (optional) - seconds per row, default 1800
# @param WEEKLY_SCAN_HUB_ENV (optional) - the hub last week's summary is looked up at, default prd
# @param WEEKLY_SCAN_TENANT (optional) - its workspace, default t1
# @param WEEKLY_SCAN_DATE (optional) - the report date, default today (the UTC day)
# @example ./run -a do_check_weekly_full_scan
# @example DRY_RUN=0 ./run -a do_check_weekly_full_scan
#------------------------------------------------------------------------------

# csi-spl rows: <id> <do_sec action> [ENV=VAL ...]
# spl-gitleaks reads what is on origin, not every local ref (SPL-10377): a local
# branch or stash of the shared clone is not published, and once it is pushed it
# is read here. lint-rest: lint-wui-syntax over every file took 277 s on a quiet
# box (2027-01-01, n=1), the part default is 300 s.
_WFS_SPL_ROWS="
spl-shellcheck do_sec_shellcheck
spl-actionlint do_sec_actionlint
spl-hadolint do_sec_hadolint
spl-eslint do_sec_eslint
spl-trufflehog do_sec_trufflehog
spl-checkov do_sec_checkov
spl-gosec do_sec_gosec
spl-semgrep do_sec_semgrep
spl-govulncheck do_sec_scan SEC_SCAN=go
spl-osv do_sec_scan SEC_SCAN=osv
spl-trivy-iac do_sec_scan SEC_SCAN=iac
spl-gitleaks do_sec_scan SEC_SCAN=secrets SEC_SCAN_GITLEAKS_LOG_OPTS=--remotes=origin
spl-pnpm-audit do_sec_scan SEC_SCAN=wui
spl-lint-rest do_check_pre_push_lint PRE_PUSH_MODE=full PRE_PUSH_PART_TIMEOUT=1200 PRE_PUSH_LINT_ONLY=lint-syntax+lint-mdlinks+lint-compose+lint-py+lint-py-heredoc+lint-tf+lint-wui-syntax+lint-tmp-path
"
# csi-web rows (no baselines: counted, compared with last week)
_WFS_WEB_ROWS="web-shellcheck web-actionlint web-hadolint web-config-syntax web-trufflehog web-gitleaks web-typos"

_wfs_root() {
  local base="${APP_PATH:-}"
  if [[ -n "$base" && -f "$base/../csi-spl-api/src/go/spool-hub-api/go.mod" ]]; then (cd "$base/.." && pwd); return 0; fi
  if [[ -n "$base" && -f "$base/csi-spl-api/src/go/spool-hub-api/go.mod" ]]; then printf '%s\n' "$base"; return 0; fi
  do_log "FATAL APP_PATH is not the csi-spl tree"; return 1
}

_wfs_want() {  # <row-id>
  [[ -z "${WEEKLY_SCAN_ROWS:-}" || " $WEEKLY_SCAN_ROWS " == *" $1 "* ]]
}

# A csi-web row: prints the number of findings, rc 0 when it could run.
_wfs_web_row() {  # <id> <web-root> <spl-root> <log>
  local id="$1" web="$2" spl="$3" log="$4" n rc=0
  local -a files=()
  case "$id" in
    web-shellcheck)
      mapfile -t files < <(git -C "$web" ls-files '*.sh' | sed "s|^|$web/|")
      shellcheck -S error -f gcc "${files[@]}" >"$log" 2>&1 || rc=$?
      [[ "$rc" -le 1 ]] || return 1
      grep -c ': error:' "$log" || true ;;
    web-actionlint)
      ( cd "$web" && SHELLCHECK_OPTS="-e SC2015 -e SC2034 -e SC2001" actionlint -no-color ) >"$log" 2>&1 || rc=$?
      [[ "$rc" -le 1 ]] || return 1
      grep -cE '^[^ ].*:[0-9]+:[0-9]+:' "$log" || true ;;
    web-hadolint)
      mapfile -t files < <(git -C "$web" ls-files | grep -E '(^|/)(Dockerfile(\.[^/]*)?|[^/]*\.dockerfile)$' | sed "s|^|$web/|")
      [[ "${#files[@]}" -gt 0 ]] || { echo 0; return 0; }
      hadolint --config "$spl/.hadolint.yaml" --no-color "${files[@]}" >"$log" 2>&1 || rc=$?
      [[ "$rc" -le 1 ]] || return 1
      grep -cE ' DL[0-9]{4} error| SC[0-9]{4} error' "$log" || true ;;
    web-config-syntax)
      mapfile -t files < <(git -C "$web" ls-files '*.yml' '*.yaml' '*.json' '*.toml' | grep -v node_modules)
      ( cd "$web" && python3 "$spl/csi-spl-iac/src/bash/scripts/config-syntax-check.py" "${files[@]}" ) >"$log" 2>&1 || rc=$?
      [[ "$rc" -le 1 ]] || return 1
      grep -vc '^config-syntax-check:' "$log" || true ;;
    web-trufflehog)
      trufflehog filesystem "$web" --only-verified --no-update --json >"$log" 2>/dev/null || return 1
      grep -c '"DetectorName"' "$log" || true ;;
    web-gitleaks)
      local cfg=(); [[ -f "$web/.gitleaks.toml" ]] && cfg=(--config "$web/.gitleaks.toml")
      gitleaks detect --source "$web" --log-opts=--all --no-banner --redact "${cfg[@]}" \
        --report-format json --report-path "$log.json" --exit-code 0 >"$log" 2>&1 || return 1
      python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1])) or []))' "$log.json" ;;
    web-typos)
      ( cd "$web" && typos --config "$spl/_typos.toml" --format brief ) >"$log" 2>&1 || rc=$?
      [[ "$rc" -le 2 ]] || return 1
      grep -c . "$log" || true ;;
  esac
}

# The tools a csi-web row needs (missing -> the row says DID NOT RUN).
_wfs_web_tools() {  # <id>
  case "$1" in
    web-shellcheck) echo shellcheck ;; web-actionlint) echo "actionlint shellcheck" ;;
    web-hadolint) echo hadolint ;; web-config-syntax) echo python3 ;;
    web-trufflehog) echo trufflehog ;; web-gitleaks) echo "gitleaks python3" ;; web-typos) echo typos ;;
  esac
}

# Last week's findings for a row (empty when there is no earlier report).
_wfs_last() {  # <dir> <today> <row-id>
  local prev
  prev="$(find "$1" -maxdepth 1 -name '*.tsv' ! -name "$2.tsv" 2>/dev/null | sort | tail -1)"
  [[ -n "$prev" ]] && awk -F'\t' -v r="$3" '$1==r {print $3}' "$prev"
}

# DRY_RUN: the rows that would run, nothing scanned.
_wfs_plan() {  # <report-dir> <date> <web-root>
  local dir="$1" date="$2" web="$3" id act rest
  do_log "INFO DRY_RUN weekly full scan plan (report -> $dir/$date.md):"
  while read -r id act rest; do
    [[ -n "$id" ]] && _wfs_want "$id" && echo "  csi-spl  $id  ${rest:+$rest }./run -a $act"
  done <<<"$_WFS_SPL_ROWS"
  for id in $_WFS_WEB_ROWS; do
    _wfs_want "$id" && echo "  csi-web  $id  ($(_wfs_web_tools "$id")) over $web"
  done
  do_log "OK DRY_RUN nothing was scanned. Re-run with DRY_RUN=0."
}

# The hub's posts about the scan of <day>, read-only: "<its summaries> <its
# missed-week alerts> <summaries of any week, 35 days back>"; rc 1 = not read.
_wfs_hub() {  # <day>
  local orc out sql from="from messages where tenant_id = '${WEEKLY_SCAN_TENANT:-t1}' and channel is not null and copied_from is null and revoked_at is null"
  orc="$(dirname "${BASH_SOURCE[0]}")/../../../../csi-spl-orc"
  sql="select 'WFS|' || count(*) filter (where body like '**Weekly full scan $1** %') || '|' || count(*) filter (where body like 'Weekly full scan did NOT run on $1%') || '|' || count(*) filter (where body like '**Weekly full scan ____-__-__** %') as r $from and received_at > date '$1' - 35"
  out="$(cd "$orc" && ENV="${WEEKLY_SCAN_HUB_ENV:-prd}" SQL="$sql" timeout 120 ./run -a do_spl_db_query 2>&1)" || return 1
  out="$(grep -m1 -oE 'WFS(\|[0-9]+){3}' <<<"$out")" || return 1
  out="${out#*|}"; echo "${out//|/ }"
}

# MISSED WEEK: no report of the week before here, and no summary of it at the
# hub. The cron's <date>.other-box is no evidence of a scan, only of an earlier run.
_wfs_missed() {  # <report-dir> <date>
  local dir="$1" date="$2" prev hub posted alerted any msg
  prev="$(date -u -d "$date -7 days" +%F 2>/dev/null)" || return 0
  rm -f "$dir/$date.missed.txt"
  [[ ! -f "$dir/$prev.md" ]] || return 0
  if ! hub="$(_wfs_hub "$prev")"; then
    msg="Weekly full scan of $prev could NOT be checked: no report on this box, and the hub could not be read. Another box may have scanned."
  else
    read -r posted alerted any <<<"$hub"
    (( posted == 0 && alerted == 0 )) || return 0
    (( any > 0 )) || find "$dir" -maxdepth 1 \( -name '????-??-??.md' -o -name '????-??-??.other-box' \) ! -name "$date.*" 2>/dev/null | grep . >/dev/null || return 0
    msg="Weekly full scan did NOT run on $prev, or never posted: no report on this box, no summary at the hub (box down, cron missing or a failed scan?)."
  fi
  echo "$msg" >"$dir/$date.missed.txt"
  do_log "WARN $msg"
}

# csi-spl: a detached worktree of origin/master, so nothing another agent or
# the desk-cron checkout does mid-scan changes what is scanned. Every branch of
# origin is fetched: spl-gitleaks reads them all. Sets the caller's wt (empty =
# scan <root> as it is), sha and note (what the report must say about the fetch).
_wfs_spl_tree() {  # <root>
  local root="$1" id act rest any_spl=0
  wt=""; sha="?"; note=""
  while read -r id act rest; do [[ -n "$id" ]] && _wfs_want "$id" && any_spl=1; done <<<"$_WFS_SPL_ROWS"
  if [[ "$any_spl" == 0 ]]; then
    sha="$(git -C "$root" rev-parse --short HEAD 2>/dev/null || echo '?')"
    return 0
  fi
  if ! git -C "$root" fetch -q origin '+refs/heads/*:refs/remotes/origin/*' 2>/dev/null; then
    note="The fetch of origin FAILED: the csi-spl rows read what an earlier fetch left, newer commits were not checked."
    do_log "WARN $note"
  fi
  if wt="$(mktemp -d)" && git -C "$root" worktree add -q --detach "$wt" origin/master >/dev/null 2>&1; then
    sha="$(git -C "$wt" rev-parse --short HEAD)"
  else
    note+="${note:+ }No origin/master worktree could be made: the csi-spl rows read the checkout as it was."
    do_log "WARN could not make an origin/master worktree -- scanning $root as it is"
    [[ -n "$wt" ]] && rmdir "$wt" 2>/dev/null; wt=""
    sha="$(git -C "$root" rev-parse --short HEAD 2>/dev/null || echo '?')"
  fi
}

# One tsv row, with the change vs last week. Reads the caller's dir, date, tsv.
_wfs_row() {  # <repo> <id> <verdict> <findings> <secs>
  local last delta
  last="$(_wfs_last "$dir" "$date" "$2")"
  delta="-"; [[ -n "$last" && "$4" =~ ^[0-9]+$ && "$last" =~ ^[0-9]+$ ]] && delta="$(( $4 - last ))"
  [[ "$delta" =~ ^[0-9]+$ && "$delta" -gt 0 ]] && delta="+$delta"
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$2" "$3" "$4" "$delta" "$5" "$1" >>"$tsv"
}

# The verdict of a csi-spl row. FAIL is a finding: an action whose deciding
# (last) FATAL says that it checked nothing DID NOT RUN; so did a lint row whose
# failed parts all miss their tool, and one whose parts only timed out is a TIMEOUT.
_wfs_verdict() {  # <rc> <log>
  local why parts
  case "$1" in 0) echo PASS; return 0 ;; 124|137) echo TIMEOUT; return 0 ;; esac
  why="$(grep '^FATAL ' "$2" | grep -v "^FATAL Command '" | tail -n 1)" || true
  parts="$(grep '^  FAIL ' "$2")" || true
  if [[ "$why" =~ (not on PATH|not found|prove[sd]?\ nothing|checks\ nothing|not\ a\ passing\ control|is\ not\ this\ gate) ]]; then echo "DID NOT RUN"
  elif [[ -n "$parts" ]] && ! grep -vE 'TIMED OUT|MISSING TOOL' <<<"$parts" >/dev/null; then
    if grep 'TIMED OUT' <<<"$parts" >/dev/null; then echo TIMEOUT; else echo "DID NOT RUN"; fi
  else echo FAIL; fi
}

# The csi-spl rows, each its do_sec action in <tree>. Reads the caller's dir, date, tsv.
_wfs_spl_rows() {  # <tree> <logs-dir> <row-timeout>
  local tree="$1" logs="$2" to="$3" id act rest start rc v n secs
  # where do_install_lint_tools puts eslint; cron's PATH has no go either.
  # RUN_LOG: a scan started on a terminal hands its decorated log form on
  local eslint="${SEC_ESLINT_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/csi-spl/eslint}"
  while read -r id act rest; do
    [[ -n "$id" ]] && _wfs_want "$id" || continue
    do_log "INFO weekly scan: $id"
    start=$SECONDS; rc=0
    # shellcheck disable=SC2086
    ( cd "$tree/csi-spl-iac" && PATH="$PATH:/usr/local/go/bin" SEC_ESLINT_DIR="$eslint" RUN_LOG=compact timeout -k 10 "$to" env $rest ./run -a "$act" ) >"$logs/$id.log" 2>&1 || rc=$?
    secs=$((SECONDS - start))
    v="$(_wfs_verdict "$rc" "$logs/$id.log")"
    n="-"; [[ "$v" == PASS ]] && n=0
    _wfs_row csi-spl "$id" "$v" "$n" "$secs"
  done <<<"$_WFS_SPL_ROWS"
}

# The csi-web rows, counted. Reads the caller's dir, date, tsv.
_wfs_web_rows() {  # <web-root> <spl-tree> <logs-dir>
  local web="$1" tree="$2" logs="$3" id t miss start v n
  for id in $_WFS_WEB_ROWS; do
    _wfs_want "$id" || continue
    start=$SECONDS
    if [[ ! -d "$web/.git" && ! -f "$web/.git" ]]; then
      _wfs_row csi-web "$id" "DID NOT RUN" - 0; echo "no csi-web checkout at $web" >"$logs/$id.log"; continue
    fi
    miss=""; for t in $(_wfs_web_tools "$id"); do command -v "$t" >/dev/null 2>&1 || miss+=" $t"; done
    if [[ -n "$miss" ]]; then
      _wfs_row csi-web "$id" "DID NOT RUN" - 0; echo "missing tool:$miss -- cd csi-spl-iac && ./run -a do_install_lint_tools" >"$logs/$id.log"; continue
    fi
    do_log "INFO weekly scan: $id"
    if n="$(_wfs_web_row "$id" "$web" "$tree" "$logs/$id.log" | tail -1)" && [[ "$n" =~ ^[0-9]+$ ]]; then
      if [[ "$n" -eq 0 ]]; then v=PASS; else v=FINDINGS; fi
    else
      v="DID NOT RUN"; n="-"
    fi
    _wfs_row csi-web "$id" "$v" "$n" "$((SECONDS - start))"
  done
}

# The report <date>.md and the short <date>.summary.txt the cron posts. Both
# carry the caller's note, when there is one.
_wfs_report() {  # <report-dir> <date> <tsv> <logs-dir> <spl-sha> <web-root>
  local dir="$1" date="$2" tsv="$3" logs="$4" sha="$5" web="$6"
  local md="$dir/$date.md" bad=0 total=0 r_id r_v r_n r_d r_s r_repo
  {
    echo "# Weekly full scan $date"
    echo
    echo "csi-spl at origin/master \`$sha\`, csi-web at \`$(git -C "$web" rev-parse --short HEAD 2>/dev/null || echo '?')\`. FAIL on a csi-spl row = a finding NEW against that scanner's baseline (its log names it). DID NOT RUN = a missing tool or a failed control: nothing was checked, the log says why. csi-web has no baselines: FINDINGS rows count everything, with the change vs last week."
    echo
    [[ -z "${note:-}" ]] || printf '%s\n\n' "$note"
    echo "| repo | scanner | verdict | findings | vs last week | secs | log |"
    echo "|---|---|---|---|---|---|---|"
    while IFS=$'\t' read -r r_id r_v r_n r_d r_s r_repo; do
      echo "| $r_repo | $r_id | $r_v | $r_n | $r_d | $r_s | \`$logs/$r_id.log\` |"
    done <"$tsv"
  } >"$md"
  while IFS=$'\t' read -r r_id r_v _; do
    total=$((total + 1)); [[ "$r_v" == PASS ]] || bad=$((bad + 1))
  done <"$tsv"
  {
    echo "**Weekly full scan $date** (csi-spl \`$sha\` + csi-web): $((total - bad))/$total scanners clean."
    [[ -z "${note:-}" ]] || printf '\n%s\n' "$note"
    if [[ "$bad" -gt 0 ]]; then
      echo
      echo "| scanner | verdict | findings | vs last week |"
      echo "|---|---|---|---|"
      while IFS=$'\t' read -r r_id r_v r_n r_d _; do
        [[ "$r_v" == PASS ]] || echo "| $r_id | $r_v | $r_n | $r_d |"
      done <"$tsv"
    fi
    echo
    echo "Report on the box: \`$md\`"
  } >"$dir/$date.summary.txt"
  do_log "INFO weekly full scan: $((total - bad))/$total clean -- report $md"
}

do_check_weekly_full_scan() {
  local root web dir date dry="${DRY_RUN:-1}" to="${WEEKLY_SCAN_ROW_TIMEOUT:-1800}"
  root="$(_wfs_root)" || return 1
  # beside the SHARED checkout (the common git dir names it), so the default is
  # the same from an agent worktree, the desk-cron checkout or the shared one
  local common shared
  common="$(git -C "$root" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
  shared="$(dirname "${common:-$root/.git}")"
  web="${WEEKLY_SCAN_WEB:-$(dirname "$shared")/csi-web}"
  dir="${WEEKLY_SCAN_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/csi-spl/weekly-scan}"
  date="${WEEKLY_SCAN_DATE:-$(date -u +%F)}"

  if [[ "$dry" != 0 ]]; then
    _wfs_plan "$dir" "$date" "$web"
    return 0
  fi

  mkdir -p "$dir" || return 1
  _wfs_missed "$dir" "$date"
  local logs="$dir/$date.logs"; rm -rf "$logs"; mkdir -p "$logs"
  local tsv="$dir/$date.tsv"; : >"$tsv"

  local wt sha note
  _wfs_spl_tree "$root"
  local tree="${wt:-$root}"
  _wfs_spl_rows "$tree" "$logs" "$to"
  _wfs_web_rows "$web" "$tree" "$logs"
  [[ -n "$wt" ]] && { git -C "$root" worktree remove --force "$wt" >/dev/null 2>&1 || rm -rf "$wt"; }

  _wfs_report "$dir" "$date" "$tsv" "$logs" "$sha" "$web"
  return 0
}

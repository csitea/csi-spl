#!/usr/bin/env bash
#------------------------------------------------------------------------------
# @description SAST (Semgrep) over the hub Go + WUI TS trees with the
# @description p/golang + p/javascript + p/owasp-top-ten rulesets, gated against
# @description .semgrep-baseline.txt (count per rule+file) so only NEW findings
# @description fail. Runs a negative control first: a planted eval() Semgrep MUST
# @description flag with a local rule. A tool that reports nothing on it proves
# @description nothing and the action fails closed. A missing tool fails closed.
# @description The rulesets are downloaded and compared with .semgrep-rules.tsv
# @description (hashes only, their licence forbids redistribution): a finding of a
# @description rule changed since then fails as THE RULES CHANGED (SPL-7792).
# @param SEC_SEMGREP_ROOT (optional) - repo root; default the parent of APP_PATH
# @param SEC_SEMGREP_BIN (optional) - override the tool, used by the hermetic test
# @param SEC_SEMGREP_BASELINE (optional) - baseline; default <root>/.semgrep-baseline.txt
# @param SEC_SEMGREP_DIRS (optional) - scan dirs (root-relative)
# @param SEC_SEMGREP_CONFIG (optional) - semgrep --config args; default the p/ rulesets
# @param SEMGREP_URL (optional) - the rules registry (semgrep's own variable); default https://semgrep.dev
# @param SEC_SEMGREP_WRITE_BASELINE (optional) - 1 to rewrite the baseline counts and .semgrep-rules.tsv
# @example ./run -a do_sec_semgrep
#------------------------------------------------------------------------------

_SEC_SEMGREP_VER=1.178.0

# shellcheck source=../../../lib/bash/funcs/sec-baseline.func.sh
declare -F _sec_baseline_gate >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/sec-baseline.func.sh"

_sec_semgrep_root() {
  if [[ -n "${SEC_SEMGREP_ROOT:-}" ]]; then printf '%s\n' "$SEC_SEMGREP_ROOT"; return 0; fi
  local base="${APP_PATH:-}"
  if [[ -n "$base" && -f "$base/../csi-spl-api/src/go/spool-hub-api/go.mod" ]]; then (cd "$base/.." && pwd); return 0; fi
  if [[ -n "$base" && -f "$base/csi-spl-api/src/go/spool-hub-api/go.mod" ]]; then printf '%s\n' "$base"; return 0; fi
  do_log "FATAL SEC_SEMGREP_ROOT is unset and APP_PATH is not the csi-spl tree"
  return 1
}

_sec_semgrep_need() {
  command -v "$1" >/dev/null 2>&1 && return 0
  do_log "FATAL $1 is not on PATH -- the scan proved nothing"
  return 1
}

# _sec_semgrep_rules <work> <baseline> <ruleset>... - downloads each ruleset and
# compares it with .semgrep-rules.tsv beside the baseline. Writes <work>/record
# (today's), /moved (a line per changed ruleset) and /changed (ids of new or
# changed rules, and baselined ids that are gone). Rule metadata is not hashed.
_sec_semgrep_rules() {
  local work="$1" r url; for r in "${@:3}"; do
    url="${SEMGREP_URL:-https://semgrep.dev}/c/$r"
    curl -fsSL --retry 2 --max-time 120 -o "$work/${r//\//_}.yaml" "$url" \
      || { do_log "FATAL could not download the ruleset $r from $url -- the scan proved nothing"; return 1; }
  done
  python3 - "$@" <<'PY'
import hashlib, os, re, sys
work, bl, names = sys.argv[1], sys.argv[2], sys.argv[3:]
record = os.path.join(os.path.dirname(bl), ".semgrep-rules.tsv")
rows = lambda p: [l for l in open(p) if l.strip() and l[0] != "#"] if os.path.exists(p) else []
sha = lambda text: hashlib.sha256(text.encode()).hexdigest()
old = {f[0]: f[1:] for f in map(str.split, rows(record))}
known = {h for f in old.values() for h in f[1:]}
now, moved, changed, ids = [], [], set(), set()
for name in names:
    raw = open(f"{work}/{name.replace('/', '_')}.yaml", encoding="utf-8").read()
    rules = {}
    for rule in re.split(r"^- ", raw, flags=re.M)[1:]:
        rule = re.sub(r"^  metadata:\n(?:(?:   |  - ).*\n|\n)*", "", "  " + rule, flags=re.M)
        rules[re.search(r"^  id: *(\S+)", rule, re.M)[1]] = sha(rule)[:12]
    if not rules:
        sys.exit(f"FATAL the ruleset {name} holds no rules -- the scan proved nothing")
    ids |= set(rules)
    now.append(" ".join([name, sha(raw), *sorted(set(rules.values()))]) + "\n")
    if name not in old:
        print(f"WARN {name} is not in {record}: a change of its rules cannot be told from ours")
    elif old[name][0] != sha(raw):
        new = {i for i, h in rules.items() if h not in known}
        changed |= new
        moved.append(f"{name} (sha256 {old[name][0][:12]} -> {sha(raw)[:12]}, {len(new)} new or changed rules)\n")
if moved:
    changed |= {l.split("|")[0] for l in rows(bl)} - ids
for f, lines in (("record", now), ("moved", moved), ("changed", [i + "\n" for i in sorted(changed)])):
    open(f"{work}/{f}", "w").writelines(lines)
PY
}

# _sec_semgrep_gate <work> <baseline> <dir>... - the baseline gate; the rules
# that changed since the record get a verdict of their own, never "fix it".
_sec_semgrep_gate() {
  local work="$1" bl="$2" theirs="" moved rc=0; shift 2
  moved=$(paste -sd' ' "$work/moved" 2>/dev/null)
  [[ -z "$moved" ]] || do_log "WARN semgrep rulesets changed upstream: $moved"
  if [[ -s "$work/changed" ]]; then
    theirs=$(_sec_baseline_diff "$work/counts" "$bl" "$@" | awk 'NR==FNR{c[$1];next} $2 in c' "$work/changed" -)
    { awk -F'|' 'NR==FNR{c[$1];next} !($1 in c)' "$work/changed" "$work/counts"
      awk -F'|' 'NR==FNR{c[$1];next} $1 in c' "$work/changed" "$bl"; } >"$work/ours"
    mv "$work/ours" "$work/counts"
  fi
  if [[ -n "$theirs" ]]; then
    do_log "FATAL semgrep: THE RULES CHANGED, in $moved. Only a new, changed or removed rule gives these, also on code no commit touched; triage, then SEC_SEMGREP_WRITE_BASELINE=1:"
    sed 's/^/  /' <<<"$theirs"; rc=1
  fi
  _sec_baseline_gate semgrep "$work/counts" "$bl" "$@" || rc=1
  return "$rc"
}

do_sec_semgrep() {
  local bin="${SEC_SEMGREP_BIN:-semgrep}"
  _sec_semgrep_need "$bin" || return 1
  local root baseline
  root=$(_sec_semgrep_root) || return 1
  baseline="${SEC_SEMGREP_BASELINE:-$root/.semgrep-baseline.txt}"
  [[ -f "$baseline" ]] || { do_log "FATAL no $baseline -- semgrep without a baseline is not this gate"; return 1; }

  # --- control: a local rule that must flag a planted eval() -----------------
  local ctl; ctl=$(mktemp -d)
  cat >"$ctl/rule.yaml" <<'EOF'
rules:
  - id: control-eval
    patterns:
      - pattern: eval(...)
    message: control eval
    languages: [javascript]
    severity: ERROR
EOF
  printf 'function f(x){ return eval(x); }\n' >"$ctl/bad.js"
  do_log "INFO semgrep $_SEC_SEMGREP_VER control (want a finding on a planted eval)"
  local n
  n=$(SEC_SEMGREP_PHASE=control "$bin" scan --config "$ctl/rule.yaml" --metrics=off --quiet --json "$ctl/bad.js" 2>/dev/null \
      | python3 -c 'import json,sys
try: print(len(json.load(sys.stdin).get("results",[])))
except Exception: print(-1)')
  rm -rf "$ctl"
  if [[ "${n:-0}" -lt 1 ]]; then
    do_log "FATAL control: semgrep flagged nothing on a planted eval (results=${n:-0}) -- the check proved nothing"
    return 1
  fi

  # --- scan: the p/ rulesets over the code, JSON -----------------------------
  local dirs="${SEC_SEMGREP_DIRS:-csi-spl-api/src/go/spool-hub-api csi-spl-wui/src}"
  local cfg="${SEC_SEMGREP_CONFIG:---config p/golang --config p/javascript --config p/owasp-top-ten}"
  local work rc=0; work=$(mktemp -d)
  do_log "INFO semgrep scan ($cfg) on: $dirs"
  _sec_semgrep_scan "$work" || rc=1
  rm -rf "$work"
  return "$rc"
}

# _sec_semgrep_scan <work> - with bin, root, baseline, cfg, dirs of do_sec_semgrep
_sec_semgrep_scan() {
  local work="$1" out="$1/out.json" counts="$1/counts" r rc=0
  # shellcheck disable=SC2154,SC2046
  set -- $(tr ' ' '\n' <<<"$cfg" | grep '^p/')
  if [[ $# -gt 0 ]]; then
    _sec_semgrep_rules "$work" "$baseline" "$@" || return 1
    for r in "$@"; do cfg="${cfg/"$r"/"$work/${r//\//_}.yaml"}"; done
  fi
  # shellcheck disable=SC2086
  ( cd "$root" && SEC_SEMGREP_PHASE=scan "$bin" scan $cfg --no-rewrite-rule-ids --metrics=off --quiet --json $dirs ) >"$out" 2>/dev/null || rc=$?
  if [[ "$rc" -gt 1 ]] || ! python3 -c 'import json,sys; sys.exit(json.load(open(sys.argv[1])).get("paths",{}).get("scanned")==[])' "$out" 2>/dev/null; then
    do_log "FATAL semgrep exited $rc, scanned no file or gave no parseable JSON -- the scan proved nothing"
    return 1
  fi

  python3 - "$out" "$root" >"$counts" <<'PY'
import json,sys,collections
root=sys.argv[2].rstrip("/")+"/"
cur=collections.Counter()
for i in json.load(open(sys.argv[1])).get("results",[]):
    p=i["path"]; p=p[len(root):] if p.startswith(root) else p.lstrip("./")
    cur[(i["check_id"],p)]+=1
for (rule,p),n in sorted(cur.items()): print(f"{rule}|{p}|{n}")
PY
  if [[ "${SEC_SEMGREP_WRITE_BASELINE:-0}" == 1 ]]; then
    _sec_baseline_write "$counts" "$baseline" || return 1
    [[ $# -eq 0 ]] || { echo '# ruleset, sha256, a hash per rule: do_sec_semgrep'; cat "$work/record"; } >"$(dirname "$baseline")/.semgrep-rules.tsv"
  else
    # shellcheck disable=SC2086
    _sec_semgrep_gate "$work" "$baseline" $dirs
  fi
}

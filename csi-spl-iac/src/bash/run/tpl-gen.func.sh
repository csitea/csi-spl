#!/bin/bash
#------------------------------------------------------------------------------
# @description Render csi-spl-cnf/csi-spl/<env>/tf/*.tfvars and <env>.env.json
# @description from the EFFECTIVE config of the env: all.env.yaml deep-merged
# @description under <env>.env.yaml plus the derived env.dns.fqdn
# @description (do_spl_merged_cnf). tpl-gen runs locally from its venv.
# @description tpl-gen is the git-ignored sibling clone $APP_PATH/tpl-gen; its
# @description HEAD must equal cnf/tpl-gen.ref so a render is reproducible.
# @description <env>.env.json is rewritten only when a value changed, so an
# @description equal render keeps the committed bytes (SPL-5199), and a changed
# @description one keeps the form of every number that did not change
# @description (SPL-10047); without jq it refuses before any write (SPL-5242).
# @param ENV (required) - dev or prd
# @param TPL_GEN_PATH (optional) - default: $APP_PATH/tpl-gen
# @example ENV=dev ./run -a do_tpl_gen
#------------------------------------------------------------------------------
do_tpl_gen() {
  do_resolve_oap ORG
  do_resolve_oap APP
  do_require_var ENV "${ENV:-}"
  [[ "$ENV" == dev || "$ENV" == prd ]] || { do_log "FATAL ENV must be dev or prd, got: $ENV"; return 1; }
  do_require_bin yq jq python3 || return 1

  local tpl_gen="${TPL_GEN_PATH:-$APP_PATH/tpl-gen}"
  local py_proj="$tpl_gen/src/python/tpl-gen"
  local cnf_proj="$APP_PATH/$ORG-$APP-cnf"
  local cnf_dir="$cnf_proj/$ORG-$APP"

  [[ -d "$tpl_gen/.git" ]] || {
    do_log "FATAL tpl-gen not found at $tpl_gen"
    do_log "INFO  git clone git@github.com:csitea/tpl-gen.git $tpl_gen && git -C $tpl_gen checkout $(<"$PROJ_PATH/cnf/tpl-gen.ref")"
    return 1
  }
  local want have
  want=$(<"$PROJ_PATH/cnf/tpl-gen.ref")
  have=$(git -C "$tpl_gen" rev-parse HEAD)
  [[ "$want" == "$have" ]] || {
    do_log "FATAL tpl-gen HEAD $have is not the pinned $want (cnf/tpl-gen.ref)"
    return 1
  }
  [[ -x "$py_proj/.venv/bin/python" ]] || {
    do_log "FATAL no venv at $py_proj/.venv"
    do_log "INFO  python3 -m venv $py_proj/.venv && $py_proj/.venv/bin/pip install jinja2 pyyaml jq colorama rich pprintjson requests"
    return 1
  }
  local work cnf_src
  work=$(mktemp -d) || return 1
  cnf_src="$work/$ENV.env.yaml"
  do_spl_merged_cnf "$cnf_dir" "$ENV" "$cnf_src" || { rm -rf "$work"; do_log "FATAL cannot build the effective config for $ENV"; return 1; }

  do_log "INFO rendering all.env.yaml + $ENV.env.yaml -> $cnf_dir/$ENV/tf/"
  (
    cd "$py_proj" &&
      ORG="$ORG" APP="$APP" ENV="$ENV" \
        CNF_SRC="$cnf_src" \
        TPL_SRC="$PROJ_PATH/src/tpl/%org%-%app%/%env%/tf" \
        TGT="$cnf_proj" \
        .venv/bin/python tpl_gen/tpl_gen.py >/dev/null
  ) || { rm -rf "$work"; do_log "FATAL tpl-gen failed for ENV=$ENV"; return 1; }
  _tpl_gen_write_json "$cnf_src" "$cnf_dir/$ENV.env.json" || { rm -rf "$work"; return 1; }
  rm -rf "$work"
  do_log "INFO rendered $cnf_dir/$ENV.env.json (effective config, generated)"

  local f
  for f in "$cnf_proj/$ORG-$APP/$ENV/tf/"*.tfvars; do
    grep -q '{{\|{%\|%org%\|%env%' "$f" && { do_log "FATAL unrendered token left in $f"; return 1; }
    do_log "INFO rendered $f"
  done
  return 0
}

# _tpl_gen_write_json <yaml> <json>: render <yaml> to <json>, but write only
# when a value differs. Two yq versions print one number two ways (the box's
# v4.43.1 "1", the yq that rendered a27e25136 "1.0"), so an unconditional
# rewrite of an equal file dirtied the main checkout every hour (SPL-5199: the
# prune cron's push ran the pre-push cnf part there). jq compares by value.
# A missing jq is refused, never read as "differs" (SPL-5242: that was a
# silent unconditional write). The make path do-spl-merged-cnf
# (csi-spl-orc/src/make/spl-merged-cnf.func.mk) writes through this too.
# When a value differs, only that value's lines change: _tpl_gen_keep_numbers.
_tpl_gen_write_json() {
  local tmp="$1.json"
  do_require_bin yq jq python3 || return 1
  yq -o json '.' "$1" >"$tmp" || return 1
  if [[ -f "$2" ]] && jq -en --slurpfile a "$2" --slurpfile b "$tmp" '$a == $b' >/dev/null 2>&1; then
    return 0
  fi
  if [[ -f "$2" ]]; then
    _tpl_gen_keep_numbers "$2" "$tmp" >"$tmp.kept" || { do_log "FATAL cannot carry the number forms of $2 over"; return 1; }
    tmp="$tmp.kept"
  fi
  cat "$tmp" >"$2"
}

# _tpl_gen_keep_numbers <old json> <new json> -> the new json's text, each
# number written as <old> writes it when its value is the same there (1.0 stays
# 1.0 where this box's yq prints 1, SPL-10047). Same place = same key; in a
# list, entries are aligned by value first, so an added entry shifts nothing.
# An <old> that is no JSON gives the new text as it is.
_tpl_gen_keep_numbers() {
  python3 - "$1" "$2" <<'PY'
import json, re, sys
from decimal import Decimal
from difflib import SequenceMatcher

class Num:
    def __init__(self, text):
        self.text = text

def load(text):
    nums = []  # every number, in the order of the text
    def num(t):
        nums.append(Num(t))
        return nums[-1]
    return json.loads(text, parse_int=num, parse_float=num), nums

def key(x):  # equal keys = equal values, whatever the numbers look like
    if isinstance(x, Num):
        return ("num", Decimal(x.text))
    if isinstance(x, dict):
        return ("map", frozenset((k, key(v)) for k, v in x.items()))
    if isinstance(x, list):
        return ("list", tuple(map(key, x)))
    return (type(x).__name__, x)

def keep(old, new):
    if isinstance(old, Num) and isinstance(new, Num):
        if key(old) == key(new):
            new.text = old.text
    elif isinstance(old, dict) and isinstance(new, dict):
        for k in new.keys() & old.keys():
            keep(old[k], new[k])
    elif isinstance(old, list) and isinstance(new, list):
        same = SequenceMatcher(None, [key(x) for x in old], [key(x) for x in new], False)
        for _, i1, i2, j1, j2 in same.get_opcodes():
            for a, b in zip(old[i1:i2], new[j1:j2]):
                keep(a, b)

old_text, text = (open(p, encoding="utf-8", newline="").read() for p in sys.argv[1:3])
new, nums = load(text)
try:
    keep(load(old_text)[0], new)
except ValueError:
    pass
left = iter(nums)
token = r'"(?:[^"\\]|\\.)*"|-?[0-9][0-9.eE+-]*'  # a string is matched whole, so its digits are skipped
text = re.sub(token, lambda m: m[0] if m[0][0] == '"' else next(left).text, text)
sys.stdout.buffer.write(text.encode())
PY
}

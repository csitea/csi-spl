#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the per-kind vendor split (spec 115) has ONE source, cnf
#          env.box.agent_split_by_kind in csi-spl-cnf/csi-spl/all.env.yaml.
#          Two copies of its default rows are compiled into code and must
#          equal it, row for row:
#            wui  DEFAULT_SPLIT_KINDS in csi-spl-wui/src/utils/tenant-settings.mjs
#                 (the mock hub serves it; normalizeAgentSplitKinds falls back
#                 to it)
#            hub  DefaultSplitKinds() in
#                 csi-spl-api/src/go/spool-hub-api/internal/store/agent_split_kind.go
#                 (the rows GET /v1/agent-split shows for a kind a workspace
#                 has not set)
#          Neither can read the cnf at run time: the WUI module is imported by
#          plain node tests and the mock with no build step, and the hub's
#          defaults are Go literals. So this check compares them instead.
#
#          Why (SPL-4876, t1 8e1fd458): e696477ab (SPL-4826, 01:27Z) changed
#          the cnf rows and left both copies; wf 10's tenant-settings e2e
#          (8m-8o) was red on every master run for ~3.5 h until 93c36aebe
#          updated the copies by hand. It is a cheap iac test so the pre-push
#          gate runs it in about a second on a push that touches any of the
#          three files (part iac-cross, its _PPX_MAP row), not only inside the
#          3..5 min wui part.
#
#          Code reviews (spec 115 section 13, SPL-7253): the cnf row
#          env.box.agent_split_review.code_review is compared as the kind
#          code_review (the WUI's DEFAULT_SPLIT_KINDS.code_review, the hub's
#          row(SplitReviewKind, ...)), and its policy (same_vendor_fallback,
#          exception_hours) with WUI DEFAULT_REVIEW_POLICY and hub
#          DefaultReviewPolicy() in csi-spl-api/.../store/review_policy.go.
#
#          CONTROLS (scratch copies of the files): a tests row planted
#          in the cnf alone reds both copies; a drift planted in one
#          copy names only that copy; a copy whose rows cannot be read, or that
#          lacks a kind, fails closed.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0

CNF=csi-spl-cnf/csi-spl/all.env.yaml
WUI=csi-spl-wui/src/utils/tenant-settings.mjs
HUB=csi-spl-api/src/go/spool-hub-api/internal/store/agent_split_kind.go
HUBP=csi-spl-api/src/go/spool-hub-api/internal/store/review_policy.go

# drift <root> -> one line per disagreement, nothing when the copies equal the
# cnf: "DRIFT <copy> <kind> cnf=<row> <copy>=<row>", "UNREAD <copy>" when a
# copy yields no row (a renamed const, a new literal form), "MISSING <copy>
# <kind>" when a copy lacks a cnf kind or carries one the cnf does not have,
# "MISSING <copy> <kind> (duplicate)" when a copy lists a kind twice (the hub
# serves a slice: both rows would reach the WUI).
drift() {
  python3 - "$1" "$CNF" "$WUI" "$HUB" "$HUBP" <<'PY'
import re, sys, yaml
root, cnf_p, wui_p, hub_p, hubp_p = sys.argv[1:6]
VENDORS = ['claude', 'grok', 'agy', 'qwen', 'mistral', 'codex']

def row(weights, backup):
    extra = sorted(set(weights) - set(VENDORS))
    return ' '.join(f'{v}={int(weights.get(v, 0))}' for v in VENDORS) + f' backup={backup}' + ''.join(f' {x}=?' for x in extra)

def read(p):
    with open(f'{root}/{p}', encoding='utf-8') as f:
        return f.read()

def cnf_box():
    return ((yaml.safe_load(read(cnf_p)) or {}).get('env') or {}).get('box') or {}

def cnf_rows():
    box = cnf_box()
    kinds = dict(box.get('agent_split_by_kind') or {})
    review = (box.get('agent_split_review') or {}).get('code_review')
    if review:
        kinds['code_review'] = review
    return {k: row({v: n for v, n in r.items() if v != 'backup'}, r.get('backup', '')) for k, r in kinds.items()}

def policy(fallback, hours):
    return f'same_vendor_fallback={str(fallback).lower()} exception_hours={hours}'

def cnf_policy():
    r = cnf_box().get('agent_split_review') or {}
    if 'same_vendor_fallback' not in r or 'exception_hours' not in r:
        return None
    return policy(bool(r['same_vendor_fallback']), int(r['exception_hours']))

def wui_policy():
    m = re.search(r'^export const DEFAULT_REVIEW_POLICY = Object\.freeze\(\{ same_vendor_fallback: (true|false), exception_hours: (\d+) \}\)', read(wui_p), re.M)
    return policy(m.group(1) == 'true', int(m.group(2))) if m else None

def hub_policy():
    m = re.search(r'^func DefaultReviewPolicy\(\) ReviewPolicy \{ return ReviewPolicy\{([^}]*)\} \}', read(hubp_p), re.M)
    if not m:
        return None
    f = dict(re.findall(r'(SameVendorFallback|ExceptionHours): (true|false|\d+)', m.group(1)))
    return policy(f.get('SameVendorFallback') == 'true', int(f.get('ExceptionHours', 0)))

def wui_rows():
    m = re.search(r'^export const DEFAULT_SPLIT_KINDS = Object\.freeze\(\{\n(.*?)^\}\)', read(wui_p), re.S | re.M)
    rx = r"^\s+([a-z0-9_]+): \{ weights: \{([^}]*)\}, backup: '([a-z]+)' \},?$"
    return [(k, row({v: int(n) for v, n in re.findall(r'([a-z]+): (\d+)', w)}, b))
            for k, w, b in re.findall(rx, m.group(1) if m else '', re.M)]

def hub_rows():
    m = re.search(r'^func DefaultSplitKinds\(\) \[\]SplitKind \{\n(.*?)^\}', read(hub_p), re.S | re.M)
    rx = r'row\("([a-z0-9_]+)", "([a-z]+)", map\[string\]int\{([^}]*)\}\)'
    return [(k, row({v: int(n) for v, n in re.findall(r'"([a-z]+)": (\d+)', w)}, b))
            for k, b, w in re.findall(rx, m.group(1) if m else '')]

cnf = cnf_rows()
if not cnf:
    print('UNREAD cnf')
cp = cnf_policy()
if cp is None:
    print('UNREAD cnf review policy')
for name, got in (('wui', wui_policy()), ('hub', hub_policy())):
    if got is None:
        print(f'UNREAD {name} review policy')
    elif cp is not None and got != cp:
        print(f'DRIFT {name} review_policy cnf={cp.replace(" ", ",")} {name}={got.replace(" ", ",")}')
for name, pairs in (('wui', wui_rows()), ('hub', hub_rows())):
    if not pairs:
        print(f'UNREAD {name}')
        continue
    kinds = [k for k, _ in pairs]
    for k in sorted({k for k in kinds if kinds.count(k) > 1}):
        print(f'MISSING {name} {k} (duplicate)')
    rows = dict(pairs)
    for k in sorted(set(cnf) | set(rows)):
        if k not in cnf or k not in rows:
            print(f'MISSING {name} {k}')
        elif rows[k] != cnf[k]:
            print(f'DRIFT {name} {k} cnf={cnf[k].replace(" ", ",")} {name}={rows[k].replace(" ", ",")}')
PY
}

python3 -c 'import yaml' 2>/dev/null || { fail "python3 with PyYAML is required (the iac suite's other yaml tests use it)"; exit 1; }

# ---- the real tree ----------------------------------------------------------
out=$(drift "$APP_ROOT" 2>&1); rc=$?
if [[ $rc -ne 0 ]]; then
  fail "the split reader crashed (rc $rc): $out"
elif [[ -n "$out" ]]; then
  fail "a compiled copy of env.box.agent_split_by_kind disagrees with $CNF; change the copy, not the cnf (owner decisions, spec 115):"
  sed 's/^/      /' <<<"$out"
else
  pass "the wui and hub default rows equal cnf env.box.agent_split_by_kind and agent_split_review"
fi

# ---- controls on a scratch copy of the three files --------------------------
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
fresh() {
  rm -rf "${scratch:?}"/*
  local p
  for p in "$CNF" "$WUI" "$HUB" "$HUBP"; do mkdir -p "$scratch/$(dirname "$p")"; cp "$APP_ROOT/$p" "$scratch/$p"; done
}
# set_cnf_row <kind> <flow row>: rewrite one cnf row the way a hand edit does.
set_cnf_row() {
  sed -i -E "s/^(\s+$1:\s*)\{[^}]*\}/\1{ $2 }/" "$scratch/$CNF"
}

# CONTROL 1: the cnf moves, the copies do not (e696477ab's shape). qwen 100
# is a row no real split carries, so the plant differs from any current value.
fresh
set_cnf_row tests 'qwen: 100, backup: claude'
got=$(drift "$scratch")
if grep -q '^DRIFT wui tests ' <<<"$got" && grep -q '^DRIFT hub tests ' <<<"$got" && [[ $(wc -l <<<"$got") -eq 2 ]]; then
  pass "CONTROL: a cnf-only change of the tests row reds both copies, naming the kind"
else
  fail "CONTROL: a cnf-only change of the tests row was not caught in both copies (got: '$got')"
fi

# CONTROL 2: a drift in the WUI copy alone names only the WUI.
fresh
sed -i -E "s/^(\s+i18n: \{ weights: \{ )claude: 0,/\1claude: 1,/" "$scratch/$WUI"
got=$(drift "$scratch")
if [[ "$got" == "DRIFT wui i18n "* && $(wc -l <<<"$got") -eq 1 ]]; then
  pass "CONTROL: a WUI-only drift (i18n claude 1) names the wui copy alone"
else
  fail "CONTROL: a WUI-only drift was not named (got: '$got')"
fi

# CONTROL 3: a drift in the hub copy alone names only the hub (a backup this time).
fresh
sed -i -E 's/^(\s+row\("secret", )"[a-z]+"/\1"mistral"/' "$scratch/$HUB"
got=$(drift "$scratch")
if [[ "$got" == "DRIFT hub secret "* && $(wc -l <<<"$got") -eq 1 ]]; then
  pass "CONTROL: a hub-only drift (secret backup) names the hub copy alone"
else
  fail "CONTROL: a hub-only drift was not named (got: '$got')"
fi

# CONTROL 4: fail closed -- an unreadable copy and a missing kind are failures,
# never an empty pass.
fresh
sed -i 's/^export const DEFAULT_SPLIT_KINDS = /export const DEFAULT_SPLIT_KINDS_RENAMED = /' "$scratch/$WUI"
sed -i '/^\s*row("orchestration", /d' "$scratch/$HUB"
got=$(drift "$scratch")
if grep -qx 'UNREAD wui' <<<"$got" && grep -qx 'MISSING hub orchestration' <<<"$got"; then
  pass "CONTROL: an unreadable WUI copy is UNREAD and a hub copy without orchestration is MISSING"
else
  fail "CONTROL: an unreadable copy or a missing kind passed (got: '$got')"
fi

# CONTROL 5: a kind listed twice is a failure, even when one of the rows
# equals the cnf (a dict would keep only the last one).
fresh
sed -i -E 's/^(\s+)(row\("tests", .*)$/\1row("tests", "grok", map[string]int{"claude": 1}),\n\1\2/' "$scratch/$HUB"
got=$(drift "$scratch")
if [[ "$got" == "MISSING hub tests (duplicate)" ]]; then
  pass "CONTROL: a hub copy that lists tests twice is MISSING (duplicate)"
else
  fail "CONTROL: a duplicate kind row was not caught (got: '$got')"
fi

# CONTROL 6 (spec 115 section 13): the code_review row moves in the cnf
# alone, and the review policy drifts in the hub copy alone; each is named.
fresh
sed -i -E 's/^(\s+code_review:\s*)\{[^}]*\}/\1{ agy: 70, grok: 30, backup: claude }/' "$scratch/$CNF"
sed -i -E 's/return ReviewPolicy\{ExceptionHours: 24\}/return ReviewPolicy{SameVendorFallback: true, ExceptionHours: 24}/' "$scratch/$HUBP"
got=$(drift "$scratch")
if grep -q '^DRIFT wui code_review ' <<<"$got" && grep -q '^DRIFT hub code_review ' <<<"$got" &&
   grep -q '^DRIFT hub review_policy ' <<<"$got" && [[ $(wc -l <<<"$got") -eq 3 ]]; then
  pass "CONTROL: a cnf-only code_review change reds both copies, a hub-only policy drift names the hub"
else
  fail "CONTROL: a code_review or review policy drift was not named (got: '$got')"
fi

[[ "$fails" -eq 0 ]] && echo "PASS: all agent-split-one-source.tst.sh assertions"
exit "$fails"

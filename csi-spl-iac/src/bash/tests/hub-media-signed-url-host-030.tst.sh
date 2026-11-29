#!/usr/bin/env bash
# pre-push-tier: slow -- its control render needs the tpl-gen venv (CI runs do_setup_tpl_gen)
#------------------------------------------------------------------------------
# Purpose: spec 190 C9 (SPL-6152) -- cnf hub.media.signed_url_host, the host a
#          Qto media file's GCS V4 signed URL names, reaches 030 as
#          media_signed_url_host and the hub as SPOOL_HUB_MEDIA_SIGNED_URL_HOST;
#          the WUI CSP reads the same row. The value lives only in cnf.
#          CONTROL: a scratch render with the row, then with it removed (""
#          = no variable); a missing tpl-gen venv is a SKIP.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
skip() { echo "SKIP: $1"; }
ENVVAR=SPOOL_HUB_MEDIA_SIGNED_URL_HOST
CNF="$APP_ROOT/csi-spl-cnf/csi-spl"
STEP="$PROJ_ROOT/src/terraform/030-cloud-run-hub"

for env in dev prd; do
  v="$CNF/$env/tf/030-cloud-run-hub.vars.tfvars"
  want=$(yq -r '.env.hub.media.signed_url_host // ""' "$CNF/$env.env.json")
  [[ -n "$want" ]] && pass "$env cnf hub.media.signed_url_host is \"$want\"" \
    || fail "$env cnf has no hub.media.signed_url_host"
  grep -qxF "media_signed_url_host        = \"$want\"" "$v" \
    && pass "$env 030 carries media_signed_url_host = \"$want\" from cnf" \
    || fail "$env 030 lacks media_signed_url_host = \"$want\""
done

grep -qF 'variable "media_signed_url_host"' "$STEP/02-variables.tf" \
  && pass "030 declares media_signed_url_host" || fail "02-variables.tf has no media_signed_url_host"
grep -qF "$ENVVAR = var.media_signed_url_host" "$STEP/04-cloud-run-service.tf" \
  && pass "030 passes it to the hub as $ENVVAR" || fail "04-cloud-run-service.tf does not map $ENVVAR"
grep -qE '^[[:space:]]*hub_env += merge\(.*, local\.media_env, ' "$STEP/04-cloud-run-service.tf" \
  && pass "hub_env merges local.media_env" || fail "hub_env does not merge local.media_env"
host=$(yq -r '.env.hub.media.signed_url_host // ""' "$CNF/dev.env.json")
if [[ -n "$host" ]] && grep -rqF "$host" "$STEP"; then
  fail "a literal $host in $STEP (the value lives only in cnf)"
else
  pass "no literal signing host in the 030 terraform"
fi

# --- control: the row renders its host, no row renders "" ---------------------
TPG="$APP_ROOT/tpl-gen/src/python/tpl-gen"
if [[ -x "$TPG/.venv/bin/python" ]]; then
  tmp=$(mktemp -d)
  # shellcheck disable=SC1091
  source "$PROJ_ROOT/lib/bash/funcs/spl-merged-cnf.func.sh"
  do_spl_merged_cnf "$CNF" dev "$tmp/dev.env.yaml"
  render() { (cd "$TPG" && TPL="$PROJ_ROOT/src/tpl/%org%-%app%/%env%/tf/030-cloud-run-hub.vars.tfvars.tpl" CNF="$tmp/dev.env.yaml" \
    .venv/bin/python -c '
import os, yaml, jinja2
cnf = yaml.safe_load(open(os.environ["CNF"]))["env"]
tpl = jinja2.Environment(undefined=jinja2.StrictUndefined).from_string(open(os.environ["TPL"]).read())
print(tpl.render(**{**cnf, "ORG": "csi", "APP": "spl", "ENV": "dev"}))' 2>&1); }
  yq -i '.env.hub.media.signed_url_host = "media.example.com"' "$tmp/dev.env.yaml"
  out=$(render)
  grep -qxF 'media_signed_url_host        = "media.example.com"' <<<"$out" \
    && pass "control: the row renders its host" || fail "control row: ${out:0:300}"
  yq -i 'del(.env.hub.media)' "$tmp/dev.env.yaml"
  out=$(render)
  grep -qxF 'media_signed_url_host        = ""' <<<"$out" \
    && pass "control: no row renders \"\"" || fail "control no row: ${out:0:300}"
  rm -rf "$tmp"
else
  skip "no tpl-gen venv at $TPG (control render)"
fi

[[ "$fails" -eq 0 ]] && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1

#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the satellite's box actions (spec 057), offline, in a throwaway HOME
#          with a throwaway cnf (no GCP, no ssh, no network):
#   1. do_satellite_ssh_keygen mints the pair at the cnf path (private 0600,
#      public = the cnf .pub), is idempotent, and REFUSES a lone half.
#   2. do_satellite_ssh_config writes ONE marked `Host satellite` block with
#      the IAP ProxyCommand, keeps the rest of ~/.ssh/config, and a re-run
#      replaces the block instead of appending a second one.
#   3. (retired 2026-10-02: the credentials, the box setup and the replica
#      are box-playbook.yaml roles now - satellite-ansible.tst.sh)
#   4. satellite-iap-proxy.sh refuses without the SA key and pins --account.
#   2b. after a recreate the stale host key is dropped and the guest's
#      published host keys are pinned (stub gcloud), and with none published
#      the stale entry is still gone (the first connect accepts the new key).
#   5. destroy + recreate path (owner 2026-10-01): make do-tf-plan-destroy and
#      do-deprovision pass the billing id, do_tf_plan_destroy plans -destroy
#      only, and do_satellite_verify runs as the csi-spl-all SA ONLY (drops
#      ACCOUNT / GCP_ACCOUNT, refuses another identity, --account on every
#      gcloud) and prints one PASS/FAIL per check.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_PATH=$(cd "$TEST_DIR/../../.." && pwd)
export PROJ_PATH
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export HOME="$T/home"; mkdir -p "$HOME"
export SATELLITE_CNF_FILE="$T/prd.env.yaml"
cat >"$SATELLITE_CNF_FILE" <<'EOF'
env:
  steps:
    060-gcp-vm-satellite:
      gcp_project: test-proj
      vm_name: test-satellite
      gcp_zone: europe-north1-a
      os_user: debian
      ssh_public_key_file: ~/.ssh/.t/debian@test-satellite.pub
    120-github-general-secrets:
      gh_repo: example/repo
EOF
do_log() { echo "$*"; }
# offline stand-ins: the SA pin and a gcloud that serves guest-attribute host keys
# shellcheck disable=SC2034  # read by the sourced do_satellite_pin_host_key
do_gcp_pin_account() { GCP_ACCOUNT=sa@test-proj.iam.gserviceaccount.com; }
mkdir -p "$T/bin"
cat >"$T/bin/gcloud" <<'STUB'
#!/usr/bin/env bash
[[ "$*" == *get-guest-attributes*--account=* && -n "${STUB_HOSTKEYS:-}" ]] && printf '%b\n' "$STUB_HOSTKEYS"
exit 0
STUB
chmod +x "$T/bin/gcloud"; export PATH="$T/bin:$PATH"
# shellcheck disable=SC1091
source "$PROJ_PATH/lib/bash/funcs/satellite.func.sh"
for f in satellite-ssh-keygen satellite-ssh-config satellite-verify; do
  # shellcheck disable=SC1090
  source "$PROJ_PATH/src/bash/run/$f.func.sh"
done

# --- 1. keygen ---------------------------------------------------------------------
key="$HOME/.ssh/.t/debian@test-satellite"
( do_satellite_ssh_keygen ) >/dev/null 2>&1
[[ -f "$key" && -f "$key.pub" && "$(stat -c %a "$key")" == 600 ]] \
  && pass "keygen mints the pair at the cnf path, private 0600" || fail "keygen did not mint $key (+.pub, 0600)"
sum=$(sha256sum "$key" | cut -d' ' -f1)
( do_satellite_ssh_keygen ) >/dev/null 2>&1
[[ "$(sha256sum "$key" | cut -d' ' -f1)" == "$sum" ]] && pass "keygen is idempotent (the pair is kept)" || fail "keygen re-minted an existing pair"
mv "$key.pub" "$T/pub.bak"
if ( do_satellite_ssh_keygen ) >/dev/null 2>&1; then fail "keygen accepted a lone private half"; else pass "keygen refuses a lone half"; fi
mv "$T/pub.bak" "$key.pub"

# --- 2. ssh config -----------------------------------------------------------------
printf 'Host other\n  HostName other.example\n' >"$HOME/.ssh/config"
kh="$HOME/.ssh/known_hosts.satellite"
printf 'test-satellite ssh-ed25519 AAAAOLDSTALEKEY\nother.example ssh-ed25519 AAAAKEEP\n' >"$kh"
export STUB_HOSTKEYS='ssh-ed25519\tAAAANEWKEY1\necdsa-sha2-nistp256\tAAAANEWKEY2'
( do_satellite_ssh_config ) >/dev/null 2>&1
( do_satellite_ssh_config ) >/dev/null 2>&1
c="$HOME/.ssh/config"
n=$(grep -c '^Host satellite test-satellite$' "$c")
[[ "$n" == 1 ]] && pass "one Host satellite block after two runs" || fail "Host satellite block count is $n"
grep -q '^Host other$' "$c" && pass "the rest of ~/.ssh/config is kept" || fail "do_satellite_ssh_config dropped another Host"
grep -qE "^  ProxyCommand bash .*/satellite-iap-proxy.sh test-proj europe-north1-a %h %p$" "$c" \
  && pass "ProxyCommand goes through the IAP proxy as the project" || fail "no IAP ProxyCommand in the block"
grep -qx "  IdentityFile $key" "$c" && pass "the block names the minted private key" || fail "IdentityFile is not $key"
# perf E15: one IAP tunnel reused (fresh ~3.9 s, reused ~0.1 s per ssh); private socket dir, short persist
grep -qx '  ControlMaster auto' "$c" && pass "the block reuses one connection (ControlMaster auto)" || fail "no ControlMaster auto: every ssh opens a new IAP tunnel"
grep -qx "  ControlPath $HOME/.ssh/cm/%C" "$c" && pass "ControlPath is the private cm dir, %C hash" || fail "ControlPath is not $HOME/.ssh/cm/%C"
cp_s=$(awk '$1 == "ControlPersist" { print $2 }' "$c")
[[ "$cp_s" =~ ^[0-9]+$ ]] && (( cp_s >= 60 && cp_s <= 300 )) && pass "ControlPersist $cp_s s is within 60..300" || fail "ControlPersist '${cp_s}' is not 60..300 s"
[[ "$(stat -c %a "$HOME/.ssh/cm")" == 700 ]] && pass "the control socket dir is mode 700" || fail "the control socket dir is not mode 700"

grep -q AAAAOLDSTALEKEY "$kh" && fail "the stale host key of a recreated VM is kept" || pass "the stale host key is dropped"
grep -qx 'test-satellite ssh-ed25519 AAAANEWKEY1' "$kh" && grep -qx 'test-satellite ecdsa-sha2-nistp256 AAAANEWKEY2' "$kh" \
  && pass "the guest's published host keys are pinned" || fail "the published host keys are not pinned"
grep -q AAAAKEEP "$kh" && pass "other hosts' keys are kept" || fail "another host's key was removed"
printf 'test-satellite ssh-ed25519 AAAAOLDSTALEKEY\n' >"$kh"; STUB_HOSTKEYS='' 
( STUB_HOSTKEYS='' do_satellite_ssh_config ) >/dev/null 2>&1
[[ ! -s "$kh" ]] && pass "no published keys: the stale entry is still gone (accept-new on first connect)" || fail "no published keys: a stale entry survives"
grep -q 'enable-guest-attributes\s*=\s*"TRUE"' "$PROJ_PATH/src/terraform/060-gcp-vm-satellite/03-vm.tf" \
  && pass "060 lets the guest publish its host keys" || fail "060 does not enable guest attributes"

# --- 4. scripts -------------------------------------------------------------------------
px="$PROJ_PATH/src/bash/scripts/satellite-iap-proxy.sh"
if SATELLITE_SA_KEY="$T/none.json" bash "$px" p z i 22 >/dev/null 2>&1; then fail "the proxy ran without an SA key"; else pass "the proxy refuses without the SA key"; fi
grep -qE 'start-iap-tunnel .*' "$px" && grep -q -- '--account="\$account"' "$px" && pass "the proxy pins --account" || fail "the proxy does not pin --account"

# --- 5. destroy / recreate / verify ---------------------------------------------------
mk="$PROJ_PATH/../csi-spl-orc/src/make/tf-tasks.func.mk"
for tgt in do-tf-plan-destroy do-deprovision; do
  awk -v t="$tgt:" '$1 == t { on = 1; next } on && /^\.PHONY/ { on = 0 } on' "$mk" | grep 'TF_VAR_billing_account_id="$${GCP_BILLING_ACCOUNT_ID:-}"' >/dev/null \
    && pass "make $tgt passes GCP_BILLING_ACCOUNT_ID" || fail "make $tgt does not pass GCP_BILLING_ACCOUNT_ID"
done
pd="$PROJ_PATH/src/bash/run/tf-plan-destroy.func.sh"
grep -q 'plan -destroy' "$pd" && ! grep -qE 'terraform[^|]* (apply|destroy)( |$)' "$pd" \
  && pass "do_tf_plan_destroy only plans" || fail "do_tf_plan_destroy can change state"
v="$PROJ_PATH/src/bash/run/satellite-verify.func.sh"
grep -q 'unset ACCOUNT GCP_ACCOUNT' "$v" && grep -q 'refusing' "$v" && ! grep -q 'bootstrap_account\|gcp_account_owner_email' "$v" \
  && pass "verify runs as the csi-spl-all SA only" || fail "verify can run as another identity"
n_g=$(grep -cE 'gcloud (compute|billing|storage) ' "$v"); n_a=$(grep -E 'gcloud ' "$v" | grep -v 'command -v gcloud' | grep -cv -- '"\$acct"')
[[ "$n_g" -ge 4 && "$n_a" == 0 ]] && pass "every gcloud call in verify carries --account ($n_g)" || fail "a gcloud call in verify lacks \$acct ($n_a of them)"
grep -q 'prevent_destroy' "$PROJ_PATH/src/terraform/060-gcp-vm-satellite/03-vm.tf" | grep true >/dev/null \
  && fail "060 still blocks the owner's destroy drill" || pass "060 has no prevent_destroy (owner-gated destroy drill)"

# --- 6. the replica checks (the setup itself is box-playbook.yaml) ---------------------
for gone in satellite-bootstrap satellite-install-tools satellite-home-persist satellite-replicate-ai-user satellite-creds-push satellite-claude-config; do
  [[ -e "$PROJ_PATH/src/bash/run/$gone.func.sh" ]] && fail "retired $gone.func.sh is back (the playbook owns it)" || pass "retired: $gone.func.sh"
done
# spec 069 Y8: the satellite's ~/.claude is the harness's install.sh (role 08),
# never a ysg-box engine render: no role 07, no render-yield workaround, and
# no action or role names the engine's claude-config scripts or repos
[[ ! -e "$PROJ_PATH/src/terraform/060-gcp-vm-satellite/roles/07_ysg_box" ]] \
  && [[ ! -e "$PROJ_PATH/../csi-spl-orc/src/bash/features/spool-install/render-yield.sh" ]] \
  && pass "no ysg-box render on the satellite (role 07 and render-yield.sh are gone)" \
  || fail "the ysg-box render is back (role 07 or render-yield.sh)"
eng=$(grep -rnE 'ysg-box[a-z-]*\.git|claude-(apply|render|pack)\.sh|render-yield\.sh|ysg-box-orc/' \
  "$PROJ_PATH/src/terraform/060-gcp-vm-satellite" "$PROJ_PATH"/src/bash/run/satellite-*.func.sh | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#')
[[ -z "$eng" ]] && pass "no satellite action or role clones or runs the ysg-box engine" \
  || fail "a satellite action or role still uses the ysg-box engine: $(tr '\n' ' ' <<<"$eng")"
grep -q 'claude auth status --json .*jq -r .loggedIn' "$PROJ_PATH/src/bash/run/satellite-verify.func.sh" \
  && pass "verify reads only claude's loggedIn flag" || fail "verify does not check the claude login (loggedIn)"
grep -q 'ok "timezone \$tz"' "$PROJ_PATH/src/bash/run/satellite-verify.func.sh" && pass "verify has the timezone row" || fail "verify has no timezone row"
# SPL-10288: the version script runs on a manifest of the test's own, never the
# real tools (they took 8..60+ s and met the file's 120 s limit). Each row kind:
# a version, none, a failure (with and without a version), several lines,
# quotes and a pipe, a missing tool; a comment and an empty line are skipped.
mkdir -p "$T/vs/cnf"
{ printf '%s\t%s\tx\n' '# comment' 'exit 1' vone 'echo "tool 1.2.3"' vnone 'echo hello' vfail 'exit 3'; echo
  printf '%s\t%s\tx\n' vfailv 'echo 9.9.9; exit 1' vmulti "printf 'x\nv 4.5\nw 6.7.8\n'" \
    vquote "echo 'a \"b\" 7.1' | cat" vgone 'no-such-tool-spl10288 --version'; } >"$T/vs/cnf/satellite-replica.tsv"
want=$'ver vone 1.2.3\nver vnone present\nver vfail MISSING\nver vfailv MISSING\nver vmulti 4.5\nver vquote 7.1\nver vgone MISSING'
got=$( PROJ_PATH="$T/vs"; _satellite_versions_script | bash 2>/dev/null | grep '^ver ' )
[[ "$got" == "$want" ]] && pass "verify's version script: each row kind gives its ver line (7 rows)" \
  || fail "verify's version script on the test manifest: $(tr '\n' '|' <<<"$got")"
# the real manifest, no command run: one `ver <name>` echo per row, in order
rn=$(awk -F'\t' '!/^#/ && NF { print $1 }' "$PROJ_PATH/cnf/satellite-replica.tsv")
vs=$(_satellite_versions_script)
sn=$(sed -n 's/.*; echo "ver \([^ ]*\) \$v"$/\1/p' <<<"$vs")
nr=$(grep -c . <<<"$rn")
[[ "$sn" == "$rn" && "$nr" -gt 20 ]] && pass "verify's version script: one ver line per manifest row ($nr)" || fail "verify's version script: $(grep -c . <<<"$sn") ver lines for $nr rows"
# and bash parses it, still without running it (an unclosed here-doc only warns, rc 0)
se=$(LC_ALL=C bash -n <<<"$vs" 2>&1); rc=$?
[[ -n "$vs" && $rc -eq 0 && -z "$se" ]] && pass "verify's version script: the real manifest's rows are valid shell" \
  || fail "verify's version script: bash -n rc $rc on the real manifest (script of ${#vs} chars): $se"

[[ "$fails" -eq 0 ]] && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1

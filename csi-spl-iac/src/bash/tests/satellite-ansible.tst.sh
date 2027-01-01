#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the satellite's Ansible setup (owner topic 6f10f92b, the eli-vta
#          pattern), offline - no GCP, no ssh, no ansible needed:
#   1. step 060 writes the inventory + run-ansible script with local_file
#      (never a sensitive file), the inventory reaches the VM through the IAP
#      proxy (no public IP), and the script name is the one do_tf_apply runs.
#   2. both generated files are git-ignored (they carry run-time paths).
#   3. box-playbook.yaml parses, names roles 01..10 in order, and every role
#      it names has tasks/main.yml (and no role dir is orphaned).
#   4. secrets: every task that reads a key or the token is no_log, the token
#      reaches git through a helper (never a URL), no .credentials.json is
#      copied, and terraform never reads GITHUB_TOKEN or a key file's content.
#  4b. the controller's GitHub token only seeds a missing or empty token file
#      (one token per box, SPL-2902). CONTROL: the unguarded tasks are caught.
#   5. users come from the csi-spl cnf (steps.060-gcp-vm-satellite
#      box_owner_user / box_agent_user, spec 069 Y8), sudoers is
#      visudo-validated, homes are on the data disk.
#  18. no ysg-box engine or overlay (spec 069 Y8): nothing in the step clones,
#      reads or runs either, and role 07 is gone. CONTROL: an engine clone
#      planted in a copy of the step is caught.
#   6. do_satellite_playbook refuses with no running tf-runner (stub docker),
#      and do_satellite_verify carries the users block.
#   7. the repo is fast-forwarded to origin/master on every run (a non-ff is a
#      FAIL, never left as is), the box user gets spool + spool-agent, and
#      verify has rows for both; the repo row is run against a real git repo.
#   8. yq (pinned), psql and pandoc are system-wide (the box user runs the
#      actions), and verify checks every tool the orc actions require on the
#      box user's login PATH.
#  10. the agent's claude first-run state is seeded (only those keys), the
#      owner's tmux main is a systemd user unit, and verify starts claude
#      (--print + an interactive no-menu smoke).
#  14. the toolchain gaps 10/12/13/14: terraform system-wide, the api gates'
#      images pre-pulled (tags read from the tests, = the manifest rows),
#      pnpm + a warm store for both users, Google Chrome; verify checks them.
#  15. role 10 installs both hourly rotation crons (orch :05, dispatch :15)
#      for the box user through the named install actions, then checks them;
#      run against a stub ./run + crontab: one line each, idempotent.
#  17. role 10 also installs the PC-only csi-spl crons (spec 064 L4): the dev
#      desk reconcile (*/3, c-001 muted) and the weekly full scan (sat-only)
#      as the box user, the tmp scratch sweep as the agent user, each the PC's
#      line through its named action; run against a stub: one line each,
#      other lines kept, idempotent, a failing action fails the task.
#   9. /var/csi lives on the data disk, /var/csi/csi-spl is the owner's and
#      group-writable, and verify checks both users can write it.
#------------------------------------------------------------------------------
set -uo pipefail
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_PREFIX
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_PATH=$(cd "$TEST_DIR/../../.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
STEP="$PROJ_PATH/src/terraform/060-gcp-vm-satellite"
TF="$STEP/07-ansible.tf"
PB="$STEP/box-playbook.yaml"
R="$STEP/roles"

# 1. terraform writes the two files, eli-vta style
grep -q '^resource "local_file" "ansible_inventory"' "$TF" && grep -q '^resource "local_file" "ansible_script"' "$TF" \
  && pass "060 writes the inventory and the run-ansible script (local_file)" || fail "060 does not write the ansible files"
grep -q 'ProxyCommand="bash ${local.iap_proxy}' "$TF" && ! grep -q 'nat_ip\|access_config' "$TF" \
  && pass "the inventory reaches the VM through the IAP proxy" || fail "the inventory does not use the IAP proxy"
grep -q 'run-ansible-${var.org}-${var.app}-${var.env}-${local.ansible_step}.sh' "$TF" \
  && grep -q 'run-ansible-${ORG}-${APP}-${ENV}-${STEP}.sh' "$PROJ_PATH/src/bash/run/tf-apply.func.sh" \
  && pass "the script name is the one do_tf_apply runs after the apply" || fail "the script name does not match do_tf_apply's hook"
grep -q 'ansible-playbook --syntax-check' "$TF" && pass "the script syntax-checks before it runs" || fail "no syntax check in the script"
grep -nE 'GITHUB_TOKEN|private_key\b|file\(.*key-' "$TF" | grep -v '^\s*#' | grep -v 'ssh_private_key' \
  && fail "terraform reads a secret for the ansible files" || pass "terraform reads no secret for the ansible files"

# 2. generated files are git-ignored
if git -C "$PROJ_PATH" rev-parse --git-dir >/dev/null 2>&1; then
  git -C "$PROJ_PATH" check-ignore -q "src/terraform/060-gcp-vm-satellite/inventory.prd.ini" \
    && git -C "$PROJ_PATH" check-ignore -q "src/bash/scripts/run-ansible-csi-spl-prd-060-gcp-vm-satellite.sh" \
    && pass "the generated inventory + script are git-ignored" || fail "a generated ansible file is not git-ignored"
else
  pass "not a git checkout: the git-ignore check needs one (exported tree)"
fi

# 3. the playbook and its roles
out=$(python3 - "$PB" "$R" <<'PY'
import os, sys, yaml
pb, rdir = sys.argv[1], sys.argv[2]
plays = yaml.safe_load(open(pb))
roles = [r["role"] if isinstance(r, dict) else r for r in plays[0]["roles"]]
print("roles " + " ".join(roles))
print("sorted " + str(roles == sorted(roles)))
print("missing " + " ".join(r for r in roles if not os.path.isfile(os.path.join(rdir, r, "tasks", "main.yml"))))
print("orphan " + " ".join(d for d in sorted(os.listdir(rdir)) if d not in roles))
for r in roles:
    yaml.safe_load(open(os.path.join(rdir, r, "tasks", "main.yml")))
for f in ("tasks/git-sync.yml",):
    yaml.safe_load(open(os.path.join(os.path.dirname(pb), f)))
print("parsed ok")
# ansible splits a free-form shell body on quotes: an odd ' or " (an apostrophe
# in a comment) fails the syntax check (loop run 2 prep, 2026-10-01)
files = [os.path.join(rdir, r, "tasks", "main.yml") for r in roles] + [os.path.join(os.path.dirname(pb), "tasks/git-sync.yml")]
bad = []
for f in files:
    for t in yaml.safe_load(open(f)) or []:
        sh = t.get("ansible.builtin.shell")
        if isinstance(sh, str) and (sh.count("'") % 2 or sh.count('"') % 2):
            bad.append(os.path.basename(os.path.dirname(os.path.dirname(f))) + ":" + t.get("name", "?"))
print("unbalanced " + ", ".join(bad))
PY
)
grep -qx 'roles 01_data_disk 02_os_binaries 03_timezone 04_ssh_hardening 05_users 06_secrets 08_spool_harness 09_agent_tools 10_rotation_cron 11_boot_restore' <<<"$out" \
  && pass "the playbook runs roles 01..11" || fail "the playbook roles are not 01..11 ($(grep '^roles' <<<"$out"))"
grep -qx 'sorted True' <<<"$out" && pass "the roles run in their numbered order" || fail "the roles are out of order"
grep -qx 'missing ' <<<"$out" && pass "every role has tasks/main.yml" || fail "a role has no tasks/main.yml ($(grep '^missing' <<<"$out"))"
grep -qx 'orphan ' <<<"$out" && pass "no orphaned role dir" || fail "a role dir is not in the playbook ($(grep '^orphan' <<<"$out"))"
grep -qx 'parsed ok' <<<"$out" && pass "the playbook, its roles and tasks/ parse as YAML" || fail "a playbook YAML does not parse"
grep -qx 'unbalanced ' <<<"$out" && pass "every shell body has balanced quotes (ansible's splitter)" || fail "a shell body has an odd quote ($(grep '^unbalanced' <<<"$out"))"

# 4. secrets
n=$(grep -c 'no_log: true' "$R/06_secrets/tasks/main.yml")
[[ "$n" -ge 3 ]] && pass "06_secrets: the key, assert and token tasks are no_log ($n)" || fail "06_secrets has $n no_log tasks, want 3"
grep -q 'no_log: true' "$STEP/tasks/git-sync.yml" && grep -q 'password=$GH_TOKEN' "$STEP/tasks/git-sync.yml" \
  && ! grep -q 'x-access-token:' "$STEP/tasks/git-sync.yml" \
  && pass "git-sync: the token goes through a helper, no_log, never in a URL" || fail "git-sync leaks the token"
grep -rn 'credentials\.json' "$R" | grep -v 'grep -q' | grep -v '^\S*:\s*#' | grep -vi 'no \.credentials\|never\|FAIL a credentials' \
  && fail "a role copies .credentials.json" || pass "no role copies an AI CLI login (.credentials.json)"

# 4b. one token per box (SPL-2902): the controller's GITHUB_TOKEN only seeds a
# missing or empty token file; a box's own token is never overwritten, and the
# assert does not refuse a run where every box user has its own. Rows found in
# a 06_secrets tasks file (none = guarded); ansible itself is not needed.
token_guard_rows() {
  python3 - "$1" <<'PY'
import sys, yaml
tasks = yaml.safe_load(open(sys.argv[1])) or []
reg = [t["register"] for t in tasks if "ansible.builtin.stat" in t and "token" in str(t["ansible.builtin.stat"].get("path", ""))]
if not reg:
    print("no stat of the token files registered")
for t in tasks:
    mod = "copy" if "ansible.builtin.copy" in t else "assert" if "ansible.builtin.assert" in t else None
    body = str(t.get("ansible.builtin." + mod, "")) if mod else ""
    if "GITHUB_TOKEN" not in body:
        continue
    when = str(t.get("when", ""))
    if not reg or reg[0] not in when + str(t.get("loop", "")) or "size" not in when:
        print(mod + " of GITHUB_TOKEN runs without the token-file guard: " + t.get("name", "?"))
    if t.get("no_log") is not True:
        print(mod + " of GITHUB_TOKEN is not no_log: " + t.get("name", "?"))
PY
}
rows=$(token_guard_rows "$R/06_secrets/tasks/main.yml")
[[ -z "$rows" ]] && pass "4b. 06_secrets writes the controller's GitHub token only into a missing or empty token file, and asserts it only then" \
  || fail "4b. 06_secrets may overwrite a box's own GitHub token: $(tr '\n' ';' <<<"$rows")"
# CONTROL: the unguarded copy + assert (origin/master before SPL-2902) is caught
C4="$(mktemp)"; sed '/^  when: /d' "$R/06_secrets/tasks/main.yml" >"$C4"
crow=$(token_guard_rows "$C4"); rm -f "$C4"
[[ $(grep -c 'without the token-file guard' <<<"$crow") -eq 2 ]] && pass "4b. CONTROL: an unguarded token copy and assert are caught" \
  || fail "4b. CONTROL: an unguarded token copy or assert was NOT caught: '$crow'"

# 5. users
grep -q "'/csi-spl-cnf/csi-spl/' + env + '.env.json'" "$R/05_users/tasks/main.yml" \
  && grep -q 'sat_step.box_owner_user' "$R/05_users/tasks/main.yml" && grep -q 'sat_step.box_agent_user' "$R/05_users/tasks/main.yml" \
  && ! grep -q 'box\.env' "$R/05_users/tasks/main.yml" \
  && pass "05 reads the users from the csi-spl cnf, not a box.env" || fail "05 does not read box_owner_user / box_agent_user from the cnf"
CNFJ="$PROJ_PATH/../csi-spl-cnf/csi-spl/prd.env.json"
cu=$(jq -r '.env.steps["060-gcp-vm-satellite"] | "\(.box_owner_user // "") \(.box_agent_user // "")"' "$CNFJ" 2>/dev/null)
[[ "$cu" =~ ^[a-z_][a-z0-9_-]*\ [a-z_][a-z0-9_-]*$ && "${cu% *}" != "${cu#* }" ]] \
  && pass "the prd cnf names two different satellite users (box_owner_user, box_agent_user)" || fail "prd.env.json lacks the two satellite users: '$cu'"
grep -q 'validate: /usr/sbin/visudo -cf %s' "$R/05_users/tasks/main.yml" && pass "sudoers is visudo-validated" || fail "sudoers is not validated"
grep -q 'owner_home: "{{ home_root }}/' "$R/05_users/tasks/main.yml" && grep -q 'home_root: /mnt/data/home' "$PB" \
  && pass "homes live on the data disk" || fail "homes are not on the data disk"
grep -q 'validate: /usr/sbin/sshd -t -f %s' "$R/04_ssh_hardening/tasks/main.yml" && pass "the sshd drop-in is validated" || fail "the sshd drop-in is not validated"
grep -q 'force: false' "$R/01_data_disk/tasks/main.yml" && pass "01 formats only a blank disk" || fail "01 may reformat the data disk"
grep -q 'SUM: "{{ cloud_sql_proxy_sha256 }}"' "$R/09_agent_tools/tasks/main.yml" && grep -q 'FAIL sha256 mismatch' "$R/09_agent_tools/tasks/main.yml" \
  && pass "cloud-sql-proxy is sha256-pinned" || fail "cloud-sql-proxy is not sha256-pinned"
# ansible-core 2.14's url modules pass cert_file, gone from Python 3.12+ (Debian 13): loop run 2
grep -rnE '^\s*(ansible\.builtin\.)?(get_url|uri):' "$R" "$STEP/tasks" && fail "a role uses get_url/uri (breaks on the VM's Python)" \
  || pass "no role uses get_url/uri (ansible 2.14 vs Python 3.13)"
grep -q 'FAIL no ~/.local/bin/$b after install.sh' "$R/08_spool_harness/tasks/main.yml" && pass "08 proves claude/spool/spool-agent exist after install.sh" || fail "08 trusts an empty install.sh ok"

# 4b. no task fights become's pty (loop run 1 hung on claude-apply's `bash -ic`)
grep -q 'timeout 1800 setsid -w bash csi-spl-orc/src/bash/features/spool-install/install.sh' "$R/08_spool_harness/tasks/main.yml" \
  && pass "08 runs install.sh with no controlling tty, bounded" || fail "08 runs install.sh on become's pty"
grep -q '"SPOOL_DESK_BOX={{ box_tag }}"' "$R/08_spool_harness/tasks/main.yml" && grep -q '^    box_tag: sat$' "$PB" \
  && pass "08 writes SPOOL_DESK_BOX=<box_tag> (sat) with box-config.sh" || fail "08 does not set SPOOL_DESK_BOX"
grep -q '"SPOOL_BOX_TAG={{ box_tag }}"' "$R/08_spool_harness/tasks/main.yml" \
  && pass "08 writes SPOOL_BOX_TAG=<box_tag> into box.env (cron + @reboot name agents <ID>@<box>)" || fail "08 does not set SPOOL_BOX_TAG in box.env"
grep -q '"SPOOL_FLEET_ENV={{ fleet_env }}" "SPOOL_FLEET_TENANT={{ fleet_tenant }}"' "$R/08_spool_harness/tasks/main.yml" \
  && pass "08 names the fleet desk (SPOOL_FLEET_ENV/TENANT) for cross-machine sends" || fail "08 does not name the fleet desk"
gv=$(sed -n 's/^go_version: //p' "$R/02_os_binaries/defaults/main.yml")
mv=$(sed -n 's/^go \([0-9.]*\)$/\1/p' "$PROJ_PATH/../csi-spl-api/src/go/spool-hub-api/go.mod")
# >=, not ==: the boxes take a new Go before go.mod requires it (go 1.26.9,
# dispatch-wf70-go126), else every box's GOTOOLCHAIN=local api build breaks.
[[ -n "$gv" && -n "$mv" && "$(printf '%s\n%s\n' "$mv" "$gv" | sort -V | sed -n 1p)" == "$mv" ]] &&
  grep -q 'FAIL go$VER sha256 mismatch' "$R/02_os_binaries/tasks/main.yml" \
  && pass "02 installs Go $gv, sha256-pinned, >= go.mod $mv (CI's go-version-file)" || fail "02 Go pin ($gv) < go.mod ($mv), or no sha check"
grep -q '/usr/local/go/bin' "$R/09_agent_tools/tasks/main.yml" && pass "09 runs the lint tools with Go on PATH (loop run 3)" || fail "09 has no Go on PATH"
grep -q '^  hostname     = var.vm_hostname$' "$STEP/03-vm.tf" && pass "060 sets the OS hostname from cnf vm_hostname" || fail "060 does not set the hostname"

# 6. the host action and verify
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"; printf '#!/usr/bin/env bash\nexit 1\n' >"$T/bin/docker"; chmod +x "$T/bin/docker"
o=$(PATH="$T/bin:$PATH" bash -c '
  do_log() { echo "$*"; }; do_resolve_oap() { :; }; export ORG=csi APP=spl
  source "'"$PROJ_PATH"'/src/bash/run/satellite-playbook.func.sh"; do_satellite_playbook; echo "rc=$?"' 2>&1)
grep -q 'FATAL the tf-runner con-csi-csi-spl-tf-runner is not running' <<<"$o" && grep -qx 'rc=1' <<<"$o" \
  && pass "do_satellite_playbook refuses without a running tf-runner" || fail "do_satellite_playbook did not refuse ($o)"
grep -q 'docker exec -i "$con" bash "$script"' "$PROJ_PATH/src/bash/run/satellite-playbook.func.sh" \
  && pass "do_satellite_playbook runs the generated script inside the container" || fail "do_satellite_playbook does not run in the container"
v="$PROJ_PATH/src/bash/run/satellite-verify.func.sh"
grep -q '^_satellite_verify_users()' "$v" && grep -q '/etc/csi-spl-satellite.env' "$v" && grep -q '/etc/csi-spl-satellite.env' "$R/05_users/tasks/main.yml" \
  && pass "verify reads the users the playbook recorded" || fail "verify has no users block"
grep -qF "sudo -n -u \${agent} -H bash -c 'cd \\\"\\\$HOME\\\" && exec bash -s'" "$v" && pass "verify runs the replica checks as the agent, from its home (run 4)" || fail "verify does not check as the agent from its home"
grep -qF "sudo -n env O='\${owner}' A='\${agent}' OWNER_TOOLS='\${owner_tools}' C='\${sv_clone}' OD='\${sv_org}' V='\${sv_var}' bash -s" "$v" && pass "verify passes the user names through sudo (env, run 4)" || fail "verify sets the user names before sudo (sudo drops them)"

# 7. the repo at trunk, and the box user's harness (CLE-77911)
gs="$STEP/tasks/git-sync.yml"; h8="$R/08_spool_harness/tasks/main.yml"
grep -q 'merge -q --ff-only "origin/$BRANCH"' "$gs" && grep -q 'FAIL $DIR did not fast-forward' "$gs" && grep -q "BRANCH: \"{{ git_branch | default('') }}\"" "$gs" \
  && pass "git-sync: with git_branch, fetch + merge --ff-only, a non-ff FAILS" || fail "git-sync does not fast-forward to origin/<branch> strictly"
grep -q 'git_branch: master' "$h8" && pass "role 08 syncs the repo on master" || fail "role 08 does not pin the repo to master"
grep -qF 'install.sh --cli "{{ agent_clis }}" --no-seat --fleet <' "$h8" \
  && pass "role 08 installs the agent with --fleet (spec 072 A49: our boxes get the fleet config)" || fail "role 08 agent install lacks --fleet"
grep -q 'install.sh --cli none --no-seat --no-hooks --no-skills' "$h8" && grep -q 'become_user: "{{ owner_user }}"' "$h8" \
  && pass "role 08 installs spool + spool-agent for the owner (box user), no AI CLI, no hooks/skills" || fail "role 08 does not install the owner's harness"
grep -q 'installed for $owner (the box user runs the desks)' "$v" && grep -q '^_satellite_verify_repo()' "$v" \
  && pass "verify has the owner-harness and repo rows" || fail "verify lacks the owner-harness or repo rows"
G="$T/git"; mkdir -p "$G"
( set -e; cd "$G"; git init -q -b master up; cd up; git -c user.email=a@b -c user.name=n commit -q --allow-empty -m c1
  for i in 2 3 4 5; do git -c user.email=a@b -c user.name=n commit -q --allow-empty -m "c$i"; done
  cd "$G"; git clone -q up here ) || fail "7. git fixture"
repo_rows() {
  env -u GIT_DIR bash -c '
    fails=0; ok() { echo "PASS $1"; }; ko() { echo "FAIL $1"; fails=$((fails + 1)); }
    source "'"$v"'"; PROJ_PATH="$1"; shift
    _satellite_verify_repo "$1"' _ "$G/here" "$@"
}
c1=$(git -C "$G/up" rev-list --max-parents=0 HEAD); tip=$(git -C "$G/up" rev-parse HEAD)
o=$(repo_rows "$(printf 'repo branch master\nrepo head %s\nrepo dirty 0\n' "$tip")")
[[ "$(grep -c '^PASS' <<<"$o")" == 3 ]] && pass "7. repo row: master, clean, at the tip -> 3 PASS" || fail "7. at tip: $o"
o=$(SATELLITE_REPO_LAG=2 repo_rows "$(printf 'repo branch master\nrepo head %s\nrepo dirty 0\n' "$c1")")
grep -q '^FAIL .* is at trunk (4 behind' <<<"$o" && pass "7. repo row: 4 behind with a lag of 2 is a FAIL" || fail "7. lagging: $o"
o=$(repo_rows "$(printf 'repo branch master\nrepo head %s\nrepo dirty 0\n' "$c1")")
grep -q '^PASS .* is at trunk (4 behind, <= 10)' <<<"$o" && pass "7. repo row: within the default lag is a PASS" || fail "7. within lag: $o"
o=$(repo_rows "$(printf 'repo branch feature\nrepo head %s\nrepo dirty 2\n' "$(printf '%040d' 7)")")
[[ "$(grep -c '^FAIL' <<<"$o")" == 3 ]] && pass "7. repo row: another branch, local changes and a HEAD off trunk are 3 FAILs" || fail "7. bad clone: $o"

# 8. the box user's required tools (2026-10-02: do_spl_desk_pin as the box
#    user -> "Missing required tool(s): yq")
r2="$R/02_os_binaries"
grep -q 'yq_sha256: [0-9a-f]\{64\}$' "$r2/defaults/main.yml" && grep -q 'sha256sum "$t/yq"' "$r2/tasks/main.yml" && grep -q 'install -m 0755 "$t/yq" /usr/local/bin/yq' "$r2/tasks/main.yml" \
  && pass "role 02 installs yq system-wide, sha256-pinned" || fail "role 02 has no pinned system-wide yq"
grep -q '^      - postgresql-client$' "$r2/tasks/main.yml" && grep -q '^      - pandoc$' "$r2/tasks/main.yml" \
  && grep -q '^      - zstd$' "$r2/tasks/main.yml" && grep -q '^      - rsync$' "$r2/tasks/main.yml" \
  && grep -q '^      - poppler-utils$' "$r2/tasks/main.yml" \
  && pass "role 02 installs psql (postgresql-client), pandoc, zstd, rsync and pdftotext (poppler-utils)" || fail "role 02 lacks postgresql-client, pandoc, zstd, rsync or poppler-utils"
miss=""
for b in $(grep -rhoE 'do_require_bin [a-z0-9 _.-]+' "$PROJ_PATH/../csi-spl-orc/src/bash/run" | sed 's/do_require_bin //' | tr ' ' '\n' | grep -E '^[a-z0-9_-]+$' | sort -u); do
  case "$b" in yq|python3|psql|curl|gcloud|jq|sha256sum|git|setsid|flock|docker|gh|crontab|setfacl|getfacl|perl|pandoc|openssl|tmux|zstd|pdftotext) ;;
    # coreutils / base system, or not a box-user tool: pnpm + node (WUI lanes, the agent), sudo, systemctl, install, getent, tee ...
    sudo|pnpm|node|install|getent|tee|sed|mkdir|hostname|find|date|awk|tar|systemctl|df|du|readlink) ;;
    *) miss="$miss $b" ;; esac
done
[[ -z "$miss" ]] && pass "every do_require_bin tool of the orc actions is in verify's owner list or the base system" || fail "orc requires tools verify does not check for the box user:$miss"
grep -q 'owner_tools="yq jq python3 psql pandoc' "$v" && grep -q "required tools on its login PATH" "$v" \
  && pass "verify checks the actions' tools on the box user's login PATH" || fail "verify has no owner-tools row"

# 9. /var/csi: on the data disk, the owner's, group-writable; verify rows
grep -q '{ src: var-csi, dst: /var/csi }' "$R/01_data_disk/tasks/main.yml" && grep -q 'loop: \[opt, spool-hub, var-csi, docker, home\]' "$R/01_data_disk/tasks/main.yml" \
  && pass "role 01 binds /var/csi onto the data disk" || fail "role 01 does not put /var/csi on the data disk"
grep -q 'path: /var/csi/csi-spl' "$R/05_users/tasks/main.yml" && grep -A5 'path: /var/csi/csi-spl$' "$R/05_users/tasks/main.yml" | grep 'mode: "2775"' >/dev/null \
  && pass "role 05 gives /var/csi/csi-spl to the owner, 2775" || fail "role 05 has no owner-writable /var/csi/csi-spl"
grep -qF 'test -w "$V" && echo "varcsi writable $u"' "$v" && grep -qF 'for m in /mnt/data /opt /var/spool-hub "${sv_var%/*}"; do grep' "$v" \
  && pass "verify checks /var/csi is mounted and writable by both users" || fail "verify lacks the /var/csi rows"
# every /var/<org>/<org>-<app> path the orc actions write sits under the dir role 05 makes
bad=$(grep -rhoE '/var/(\$\{?[A-Za-z_%*-]+\}?|csi)/[^ "]*(desk-reconcile|unanswered-sweep|weekly-scan|backup|tenants)' "$PROJ_PATH/../csi-spl-orc/src/bash" "$PROJ_PATH/src/bash" | grep -vE '^/var/(csi/csi-spl|\$\{?(org|ORG|SPL_ORG_APP%%-\*|ORG_APP%%-\*)\}?/)' || true)
n_sd=$(grep -rhoE '/var/(\$\{?[A-Za-z_%*-]+\}?|csi)/[^ "]*(desk-reconcile|unanswered-sweep|weekly-scan|backup|tenants)|spl_var_app_subdir [A-Za-z_]+ (desk-reconcile|unanswered-sweep|weekly-scan|backup|tenants)' "$PROJ_PATH/../csi-spl-orc/src/bash" "$PROJ_PATH/src/bash" | sort -u | wc -l)
[[ -z "$bad" && "$n_sd" -ge 3 ]] && pass "every state dir the actions write ($n_sd paths) is under /var/<org>/<org>-<app>" || fail "state dirs outside /var/<org>/<org>-<app>: $bad"

# 10. claude starts with no first-run menu; tmux main is a user unit (2026-10-02)
H="$T/home"; mkdir -p "$H/.local/bin"
printf '#!/bin/sh\necho "2.1.160 (Claude Code)"\n' >"$H/.local/bin/claude"; chmod +x "$H/.local/bin/claude"
printf '{"oauthAccount": {"emailAddress": "x@example.com"}, "hasCompletedOnboarding": false, "numStartups": 3}' >"$H/.claude.json"
fr=$(python3 -c "
import yaml,sys
for t in yaml.safe_load(open('$h8')):
    if t.get('name','').startswith('Claude Code first-run state'): print(t['ansible.builtin.shell'])")
[[ -n "$fr" ]] || fail "10. no first-run task in role 08"
o1=$(HOME="$H" bash -c "$fr" 2>&1); o2=$(HOME="$H" bash -c "$fr" 2>&1)
python3 -c "
import json,sys
d=json.load(open('$H/.claude.json'))
ok = d['hasCompletedOnboarding'] is True and d['lastOnboardingVersion']=='2.1.160' and d['oauthAccount']=={'emailAddress':'x@example.com'} and d['numStartups']==3 and d['hasSeenAutoModeEntryWarning'] is True
sys.exit(0 if ok else 1)" && [[ "$o1" == CHANGED* && "$o2" == OK && "$(stat -c %a "$H/.claude.json")" == 600 ]] \
  && pass "10. the first-run seed sets onboarding + version, keeps every other key (the login too), 0600, idempotent" || fail "10. first-run seed: o1=$o1 o2=$o2 $(cat "$H/.claude.json")"
grep -qF 'has-session -t main 2>/dev/null || /usr/bin/tmux -S /tmp/tmux-%U/default new-session -d -s main' "$h8" && grep -q 'Type=oneshot' "$h8" && grep -q 'KillMode=process' "$h8" && ! grep -q '^      ExecStop=' "$h8" && ! grep -q '^      ExecStart=.*\$' "$h8" && grep -q 'systemctl --user enable -q tmux-main.service' "$h8" \
  && pass "10. role 08 keeps the owner's tmux main as an enabled systemd user unit: adopts an existing main, agents survive a unit restart" || fail "10. no tmux-main user unit"
grep -q '^_satellite_verify_claude_start()' "$v" && grep -q 'claude -p "Reply with exactly the word ok"' "$v" && grep -q 'select login method' "$v" && grep -qF 'trust-workdir.sh" "$d"' "$v" && grep -q 'owner tmux-unit' "$v" \
  && pass "10. verify: claude --print, the interactive no-menu smoke (pre-trusted dir), tmux main + its unit" || fail "10. verify lacks the claude-start or tmux rows"

# 11. the order bug of 203b20f2: the unit's dir is made BEFORE the unit is copied
python3 -c "
import yaml,sys
names=[t.get('name','') for t in yaml.safe_load(open('$h8'))]
d=next(i for i,n in enumerate(names) if n.startswith(\"The owner's systemd user dir\"))
c=next(i for i,n in enumerate(names) if n.startswith(\"The owner's tmux session\"))
sys.exit(0 if d < c else 1)" && pass "11. role 08 makes ~/.config/systemd/user before it copies tmux-main.service" || fail "11. the unit is copied before its dir exists"
# 12. the claude-start rows run the whole remote script although claude reads
#     stdin (the script itself arrives on stdin): a fake claude that drains
#     stdin is the control - without </dev/null both rows read empty
CB="$T/cbin"; mkdir -p "$CB/home/.local/bin"
printf '#!/usr/bin/env bash\ncat >/dev/null\necho ok\n' >"$CB/home/.local/bin/claude"; chmod +x "$CB/home/.local/bin/claude"
printf '#!/usr/bin/env bash\ncase " $* " in *" capture-pane "*) echo "> try a prompt" ;; esac\nexit 0\n' >"$CB/tmux"; chmod +x "$CB/tmux"
o=$(env HOME="$CB/home" PATH="$CB:$PATH" bash -c '
  fails=0; ok() { echo "PASS $1"; }; ko() { echo "FAIL $1"; }
  sleep() { :; }; export -f sleep
  source "'"$v"'"; SATELLITE_AGENT=agentx; SATELLITE_AS_AGENT=(bash -s)
  _satellite_verify_claude_start' 2>&1)
[[ "$(grep -c '^PASS' <<<"$o")" == 2 ]] && pass "12. claude --print + the no-menu smoke both run, with a claude that reads stdin" || fail "12. claude-start rows: $o"

# 13. the tmux-main task: an active unit with main visible -> OK; a has-session
#     miss with the unit active and the socket present -> WARN with tmux's
#     error, exit 0 (playbook 916d1d4f failed the run here); no socket -> FAIL
tm=$(python3 -c "
import yaml
for t in yaml.safe_load(open('$h8')):
    if t.get('name','').startswith('Enable + start tmux-main'): print(t['ansible.builtin.shell'])")
TB="$T/tmuxbin"; mkdir -p "$TB"
printf '#!/usr/bin/env bash\nexit 0\n' >"$TB/systemctl"; chmod +x "$TB/systemctl"
printf '#!/usr/bin/env bash\n[ "$TMUX_FAKE" = up ] && exit 0; echo "no server running on $2" >&2; exit 1\n' >"$TB/tmux"; chmod +x "$TB/tmux"
run_tm() { local sock="$1"; shift; env PATH="$TB:$PATH" "$@" bash -c "$(sed "s#/usr/bin/tmux#$TB/tmux#g; s#/tmp/tmux-\$(id -u)/default#$sock#g" <<<"$tm")" 2>&1; }
SK="$T/sock"; python3 -c "import socket,sys; s=socket.socket(socket.AF_UNIX); s.bind(sys.argv[1])" "$SK"
o=$(run_tm "$SK" TMUX_FAKE=up); r=$?
[[ $r -eq 0 && "$o" == OK* ]] && pass "13. tmux task: unit active, main visible -> OK" || fail "13. visible: rc=$r $o"
o=$(run_tm "$SK" TMUX_FAKE=down); r=$?
[[ $r -eq 0 && "$o" == *"WARN unit active, socket"*"no server running"* ]] && pass "13. tmux task: a has-session miss with the unit active is a WARN carrying tmux's error, not a failed run" || fail "13. miss: rc=$r $o"
o=$(run_tm "$T/no-such-sock" TMUX_FAKE=down); r=$?
[[ $r -ne 0 && "$o" == *"FAIL no tmux server socket"* ]] && pass "13. tmux task: no server socket at all is a FAIL" || fail "13. no socket: rc=$r $o"

# 14. the toolchain gaps that kept lane classes off the satellite (HOWTO-satellite-work.md 4: 10, 12, 13, 14)
tsv="$PROJ_PATH/cnf/satellite-replica.tsv"
grep -q 'for t in shellcheck actionlint hadolint trufflehog gosec typos gitleaks ruff terraform; do' "$PROJ_PATH/src/bash/run/install-lint-tools.func.sh" \
  && pass "14. LINT_TOOLS_SYSTEM=1 copies terraform to /usr/local/bin too (the box user runs the iac suite, gap 10)" || fail "14. terraform stays per-user (gap 10)"
grep -q 'google-chrome-stable_current_amd64.deb' "$R/02_os_binaries/tasks/main.yml" && grep -q '\[ -x /usr/bin/google-chrome \]' "$R/02_os_binaries/tasks/main.yml" \
  && grep -q '^google-chrome	google-chrome --version	box-playbook 02_os_binaries' "$tsv" \
  && pass "14. role 02 installs Google Chrome at /usr/bin/google-chrome, and the manifest checks it (gap 14)" || fail "14. no Chrome install + manifest row (gap 14)"
p9=$(python3 -c "
import yaml
for t in yaml.safe_load(open('$R/09_agent_tools/tasks/main.yml')):
    if t.get('name','').startswith('pnpm,'): print(t.get('loop'), t.get('become_user')); print(t['ansible.builtin.shell'])")
grep -qF '{{ [owner_user, agent_user] }} {{ item }}' <<<"$p9" && grep -q 'pnpm install --frozen-lockfile --ignore-scripts' <<<"$p9" \
  && pass "14. role 09 puts pnpm on the box user's AND the agent's PATH and warms each pnpm store (gap 13)" || fail "14. pnpm is not set up for both users with a warm store (gap 13)"
grep -q 'setsid -w ./run -a do_pull_test_images' "$R/09_agent_tools/tasks/main.yml" \
  && pass "14. role 09 pre-pulls the api gates' images through do_pull_test_images (gap 12)" || fail "14. role 09 does not pull the test images (gap 12)"
imgs=$(cd "$PROJ_PATH" && bash -c 'do_log() { echo "$*" >&2; }; PROJ_PATH="'"$PROJ_PATH"'"; source src/bash/run/pull-test-images.func.sh; DRY_RUN=1 do_pull_test_images' 2>/dev/null | sed -n 's/^PLAN pull //p')
grep -qx 'postgres:16-alpine' <<<"$imgs" && grep -qx 'fsouza/fake-gcs-server:[0-9.]*' <<<"$imgs" \
  && pass "14. do_pull_test_images reads hub-pg's and hub-gcs's image defaults from the tests ($(tr '\n' ' ' <<<"$imgs"))" || fail "14. do_pull_test_images lists: ${imgs:-nothing}"
rows=$(sed -nE "s/^img-[a-z-]+	docker image inspect -f '\{\{\.Id\}\}' ([^	]+)	.*/\1/p" "$tsv" | sort)
[[ -n "$rows" && "$rows" == "$imgs" ]] && pass "14. the manifest's img-* rows are exactly the images the tests use" || fail "14. manifest img rows ($(tr '\n' ' ' <<<"$rows")) != test images ($(tr '\n' ' ' <<<"$imgs"))"
for b in terraform pnpm google-chrome pdftotext; do
  grep -qE "owner_tools=\"[^\"]* $b( |\")" "$v" || { fail "14. verify does not check $b on the box user's PATH"; continue; }
  pass "14. verify checks $b on the box user's login PATH"
done

# 15. the hourly role rotation on the satellite too (owner t1 6a02db62)
r10="$R/10_rotation_cron/tasks/main.yml"
rt=$(python3 -c "
import yaml
for t in yaml.safe_load(open('$r10')):
    if t.get('name','').startswith('Rotation cron'):
        print(t.get('loop'), t.get('become_user')); print(t['ansible.builtin.shell'])")
grep -qx "\['orch', 'dispatch'\] {{ owner_user }}" <<<"$(head -n1 <<<"$rt")" \
  && pass "15. role 10 installs the orch AND dispatch rotation crons as the box user" || fail "15. role 10 loop/user: $(head -n1 <<<"$rt")"
grep -q 'DRY_RUN=0 ./run -a do_spl_{{ item }}_rotate_install_cron' <<<"$rt" && grep -q 'ROTATE_CRON_ACTION=check ./run -a do_spl_{{ item }}_rotate_install_cron' <<<"$rt" \
  && pass "15. role 10 goes through the named install actions and their check" || fail "15. role 10 does not use the install actions"
O="$PROJ_PATH/../csi-spl-orc/src/bash/run"
[[ -f "$O/spl-orch-rotate-install-cron.func.sh" && -f "$O/spl-dispatch-rotate-install-cron.func.sh" ]] \
  && grep -q 'tag="$SPL_ORG_APP:orch-rotate"' "$O/spl-orch-rotate-install-cron.func.sh" && grep -q 'tag="$SPL_ORG_APP:dispatch-rotate"' "$O/spl-dispatch-rotate-install-cron.func.sh" \
  && pass "15. the actions role 10 calls exist and tag their lines <org>-<app>:{orch,dispatch}-rotate" || fail "15. the install actions or their tags moved"
RB="$T/rot"; mkdir -p "$RB/repo/csi-spl-orc" "$RB/bin" "$RB/spool/dispatch"; : >"$RB/spool/dispatch/lease.conf"
cat >"$RB/bin/crontab" <<'CR'
#!/usr/bin/env bash
[ "$1" = -l ] && { cat "$FAKE_CRON" 2>/dev/null; exit 0; }
cat >"$FAKE_CRON"
CR
cat >"$RB/repo/csi-spl-orc/run" <<'RUN'
#!/usr/bin/env bash
w=${2#do_spl_}; w=${w%_rotate_install_cron}; m=5; [ "$w" = dispatch ] && m=15
if [ "${ROTATE_CRON_ACTION:-}" = check ]; then grep -q " # csi-spl:$w-rotate$" "$FAKE_CRON"; exit; fi
[ "${DRY_RUN:-1}" = 0 ] || exit 0
{ grep -v " # csi-spl:$w-rotate$" "$FAKE_CRON" 2>/dev/null; echo "$m * * * * x/$w-rotate-cron.sh # csi-spl:$w-rotate"; } >"$FAKE_CRON.n"; mv "$FAKE_CRON.n" "$FAKE_CRON"
RUN
chmod +x "$RB/bin/crontab" "$RB/repo/csi-spl-orc/run"
echo '*/5 * * * * desk # csi-spl:desk-reconcile-prd' >"$RB/cron"
run_rot() { local it="$1" body; body=$(tail -n +2 <<<"$rt" | sed "s#{{ spool_root }}#$RB/spool#g; s#{{ repo_dir }}#$RB/repo#g; s#{{ item }}#$it#g")
  env FAKE_CRON="$RB/cron" PATH="$RB/bin:$PATH" bash -c "$body" 2>&1; }
o1=$(run_rot orch); o2=$(run_rot dispatch); o3=$(run_rot orch)
[[ "$o1" == *"CHANGED 5 * * * *"*"csi-spl:orch-rotate" && "$o2" == *"CHANGED 15 * * * *"*"csi-spl:dispatch-rotate" && "$o3" == *"OK 5 * * * *"* ]] \
  && [[ "$(grep -c 'csi-spl:orch-rotate$' "$RB/cron")" == 1 && "$(grep -c 'csi-spl:dispatch-rotate$' "$RB/cron")" == 1 && "$(grep -c 'desk-reconcile-prd$' "$RB/cron")" == 1 ]] \
  && pass "15. role 10 against a stub: :05 orch + :15 dispatch, one line each, the desk line kept, a re-run is OK (no change)" || fail "15. role 10 run: o1=$o1 o2=$o2 o3=$o3 cron=$(cat "$RB/cron")"

# 16. the @reboot agent restore, as the agent user (owner t1 6a02db62)
r11="$R/11_boot_restore/tasks/main.yml"
bt=$(python3 -c "
import yaml
for t in yaml.safe_load(open('$r11')):
    print('TASK', t.get('name'), t.get('become_user'))
    if t.get('name','').startswith('The @reboot'): print(t['ansible.builtin.shell'])")
[[ "$(grep -c '^TASK .* {{ owner_user }}$' <<<"$bt")" == 2 ]] \
  && pass "16. role 11 runs both its tasks as the box user (the tmux owner)" || fail "16. role 11 tasks/users: $(grep '^TASK' <<<"$bt")"
grep -q 'DRY_RUN=0 ./run -a do_spl_agent_identity_install' "$r11" && grep -q 'DRY_RUN=0 ./run -a do_spl_agent_boot_restore_install_cron' <<<"$bt" \
  && grep -q 'BOOT_CRON_ACTION=check ./run -a do_spl_agent_boot_restore_install_cron' <<<"$bt" \
  && pass "16. role 11 goes through the named actions (identity map, @reboot line + its check)" || fail "16. role 11 does not use the named actions"
grep -q "SPOOL_AGENT_USER={{ agent_user }}" <<<"$bt" \
  && pass "16. role 11 refuses a box.env that does not name the agent user" || fail "16. role 11 does not check SPOOL_AGENT_USER"
[[ -f "$O/spl-agent-boot-restore-install-cron.func.sh" && -f "$O/spl-agent-boot-restore.func.sh" && -f "$O/spl-agent-identity-install.func.sh" ]] \
  && grep -q 'tag="$SPL_ORG_APP:agent-boot-restore"' "$O/spl-agent-boot-restore-install-cron.func.sh" \
  && pass "16. the actions role 11 calls exist and tag the line <org>-<app>:agent-boot-restore" || fail "16. the boot restore actions or their tag moved"
grep -q "SPOOL_BOX_TAG={{ box_tag }}" <<<"$bt" \
  && pass "16. role 11 refuses a box.env that does not name the box tag" || fail "16. role 11 does not check SPOOL_BOX_TAG"
BB="$T/boot"; mkdir -p "$BB/repo/csi-spl-orc" "$BB/bin" "$BB/spool"; printf 'SPOOL_AGENT_USER=agentu\nSPOOL_BOX_TAG=sat\n' >"$BB/spool/box.env"
cp "$RB/bin/crontab" "$BB/bin/crontab"
cat >"$BB/repo/csi-spl-orc/run" <<'RUN'
#!/usr/bin/env bash
case "$2" in
  do_spl_agent_boot_restore_install_cron)
    if [ "${BOOT_CRON_ACTION:-}" = check ]; then grep -q " # csi-spl:agent-boot-restore$" "$FAKE_CRON"; exit; fi
    [ "${DRY_RUN:-1}" = 0 ] || exit 0
    { grep -v " # csi-spl:agent-boot-restore$" "$FAKE_CRON" 2>/dev/null; echo "@reboot x/agent-boot-restore-cron.sh # csi-spl:agent-boot-restore"; } >"$FAKE_CRON.n"; mv "$FAKE_CRON.n" "$FAKE_CRON" ;;
  do_spl_agent_boot_restore) echo "RESTORE CLE-1: claude session s in /w, as agentu, new window in 'main'" ;;
esac
RUN
chmod +x "$BB/bin/crontab" "$BB/repo/csi-spl-orc/run"
echo '5 * * * * x # csi-spl:orch-rotate' >"$BB/cron"
run_boot() { local body; body=$(sed -n '/^set -uo/,$p' <<<"$bt" | sed "s#{{ spool_root }}#$BB/spool#g; s#{{ repo_dir }}#$BB/repo#g; s#{{ agent_user }}#${1:-agentu}#g; s#{{ box_tag }}#${2:-sat}#g")
  env FAKE_CRON="$BB/cron" PATH="$BB/bin:$PATH" bash -c "$body" 2>&1; }
b1=$(run_boot); b2=$(run_boot); b3=$(run_boot other-user); b3rc=$?; b4=$(run_boot agentu other); b4rc=$?
[[ "$b1" == *"CHANGED @reboot "*"csi-spl:agent-boot-restore" && "$b1" == *"as agentu,"* && "$b2" == *"OK @reboot "* ]] \
  && [[ "$(grep -c 'csi-spl:agent-boot-restore$' "$BB/cron")" == 1 && "$(grep -c 'orch-rotate$' "$BB/cron")" == 1 ]] \
  && pass "16. role 11 against a stub: one @reboot line, the rotation line kept, the plan shown, a re-run is OK" || fail "16. role 11 run: b1=$b1 b2=$b2 cron=$(cat "$BB/cron")"
[[ $b3rc -ne 0 && "$b3" == *"does not name SPOOL_AGENT_USER=other-user"* ]] \
  && pass "16. role 11 fails when box.env names another agent user" || fail "16. role 11 box.env check: rc=$b3rc $b3"
[[ $b4rc -ne 0 && "$b4" == *"does not name SPOOL_BOX_TAG=other"* ]] \
  && pass "16. role 11 fails when box.env names another box tag" || fail "16. role 11 box tag check: rc=$b4rc $b4"

# 17. the PC-only csi-spl crons on the satellite too (spec 064 L4, owner t1 1e48c889)
pt=$(python3 -c "
import yaml
for t in yaml.safe_load(open('$r10')):
    if t.get('name','').startswith('PC-only cron'):
        print(t.get('become_user'))
        for i in t['loop']: print('ITEM', i['tag'], i['user'], i['dir'], i['action'], '|' + i['env'] + '|' + i['check'] + '|')
        print(t['ansible.builtin.shell'])")
grep -qx "{{ owner_user if item.user == 'box' else agent_user }}" <<<"$(head -n1 <<<"$pt")" \
  && grep -qx 'ITEM desk-reconcile box csi-spl-orc do_spl_desk_install_service |ENV=dev TENANT_ID=t1 DESK_MUTE=c-001 DESK_CRON_EVERY=3|DESK_SERVICE_ACTION=check|' <<<"$pt" \
  && grep -qx 'ITEM weekly-full-scan box csi-spl-iac do_install_weekly_full_scan_cron |WEEKLY_SCAN_CRON_ACTION=install||' <<<"$pt" \
  && grep -qx 'ITEM tmp-scratch-sweep agent csi-spl-orc do_tmp_scratch_sweep_install_cron |SCRATCH_CRON_MINUTE=17 SCRATCH_CRON_DRY_RUN=0||' <<<"$pt" \
  && pass "17. role 10 installs the PC's dev desk reconcile (*/3, c-001 muted) + weekly scan as the box user, the scratch sweep as the agent user" \
  || fail "17. role 10 PC-only items: $(grep -E '^(ITEM|\{\{)' <<<"$pt" | tr '\n' ' ')"
grep -q 'DRY_RUN=0 ./run -a {{ item.action }}' <<<"$pt" && grep -q '{{ item.check }} ./run -a {{ item.action }}' <<<"$pt" \
  && pass "17. role 10 goes through the named install actions (and the desk check)" || fail "17. role 10 does not use the PC-only install actions"
[[ -f "$O/spl-desk-install-service.func.sh" && -f "$O/tmp-scratch-sweep-install-cron.func.sh" && -f "$PROJ_PATH/src/bash/run/install-weekly-full-scan-cron.func.sh" ]] \
  && grep -q "printf '%s:desk-reconcile%s'" "$O/spl-desk-install-service.func.sh" \
  && grep -q 'tag="csi-spl:tmp-scratch-sweep"' "$O/tmp-scratch-sweep-install-cron.func.sh" \
  && grep -q 'tag="# $app:weekly-full-scan"' "$PROJ_PATH/src/bash/run/install-weekly-full-scan-cron.func.sh" \
  && pass "17. the actions exist and tag their lines csi-spl:{desk-reconcile,weekly-full-scan,tmp-scratch-sweep}" || fail "17. a PC-only install action or its tag moved"
PB17="$T/pconly"; mkdir -p "$PB17/repo/csi-spl-orc" "$PB17/repo/csi-spl-iac" "$PB17/spool"; cp "$RB/bin/crontab" "$PB17/crontab"
cat >"$PB17/run" <<'RUN'
#!/usr/bin/env bash
[ "${STUB_FAIL:-}" = "$2" ] && exit 1
case "$2" in
  do_spl_desk_install_service) t=desk-reconcile; [ "${ENV:-dev}" = dev ] || t=desk-reconcile-$ENV
    l="*/${DESK_CRON_EVERY:-5} * * * * ENV=$ENV TENANT_ID=$TENANT_ID DESK_MUTE=$DESK_MUTE x/desk-reconcile-cron.sh # csi-spl:$t" ;;
  do_install_weekly_full_scan_cron) t=weekly-full-scan; l="0 21 * * 5 x/weekly-full-scan-cron.sh # csi-spl:$t" ;;
  do_tmp_scratch_sweep_install_cron) t=tmp-scratch-sweep; l="$SCRATCH_CRON_MINUTE * * * * DRY_RUN=$SCRATCH_CRON_DRY_RUN x/tmp-scratch-sweep.sh # csi-spl:$t" ;;
  *) exit 2 ;;
esac
if [ "${DESK_SERVICE_ACTION:-}" = check ]; then grep -q " # csi-spl:$t$" "$FAKE_CRON"; exit; fi
[ "${DRY_RUN:-1}" = 0 ] || exit 0
{ grep -v " # csi-spl:$t$" "$FAKE_CRON" 2>/dev/null; echo "$l"; } >"$FAKE_CRON.n"; mv "$FAKE_CRON.n" "$FAKE_CRON"
RUN
mkdir -p "$PB17/bin"; mv "$PB17/crontab" "$PB17/bin/crontab"; cp "$PB17/run" "$PB17/repo/csi-spl-orc/run"; cp "$PB17/run" "$PB17/repo/csi-spl-iac/run"
chmod +x "$PB17/bin/crontab" "$PB17/repo/csi-spl-orc/run" "$PB17/repo/csi-spl-iac/run"
printf '%s\n' '1-59/5 * * * * desk # csi-spl:desk-reconcile-prd' '5 * * * * x # csi-spl:orch-rotate' >"$PB17/cron"
run_pc() { local body; body=$(python3 -c "
import sys, yaml
for t in yaml.safe_load(open('$r10')):
    if t.get('name','').startswith('PC-only cron'):
        i = [x for x in t['loop'] if x['tag'] == sys.argv[1]][0]; s = t['ansible.builtin.shell']
        for k, v in i.items(): s = s.replace('{{ item.%s }}' % k, v)
        print(s.replace('{{ spool_root }}', '$PB17/spool').replace('{{ repo_dir }}', '$PB17/repo'))" "$1")
  env FAKE_CRON="$PB17/cron" PATH="$PB17/bin:$PATH" STUB_FAIL="${2:-}" bash -c "$body" 2>&1; }
p1=$(run_pc desk-reconcile); p2=$(run_pc weekly-full-scan); p3=$(run_pc tmp-scratch-sweep); p4=$(run_pc desk-reconcile); p5=$(run_pc tmp-scratch-sweep)
[[ "$p1" == "CHANGED */3 * * * * ENV=dev TENANT_ID=t1 DESK_MUTE=c-001 "*"# csi-spl:desk-reconcile" && "$p2" == "CHANGED 0 21 * * 5 "*"# csi-spl:weekly-full-scan" \
   && "$p3" == "CHANGED 17 * * * * DRY_RUN=0 "*"# csi-spl:tmp-scratch-sweep" && "$p4" == "OK */3 "* && "$p5" == "OK 17 "* ]] \
  && [[ "$(grep -c 'csi-spl:desk-reconcile$' "$PB17/cron")" == 1 && "$(grep -c 'csi-spl:desk-reconcile-prd$' "$PB17/cron")" == 1 \
     && "$(grep -c 'csi-spl:weekly-full-scan$' "$PB17/cron")" == 1 && "$(grep -c 'csi-spl:tmp-scratch-sweep$' "$PB17/cron")" == 1 \
     && "$(grep -c 'orch-rotate$' "$PB17/cron")" == 1 && "$(wc -l <"$PB17/cron")" == 5 ]] \
  && pass "17. role 10 against a stub: the PC's three lines, one each, the prd desk + rotation lines kept, a re-run is OK (no change)" \
  || fail "17. role 10 PC-only run: p1=$p1 p2=$p2 p3=$p3 p4=$p4 p5=$p5 cron=$(cat "$PB17/cron")"
# Every DESK_MUTE id role 10 passes must survive the action's own check
# (spl_is_participant_id) after the legacy-id cutoff (spec 061 section 0):
# DESK_MUTE=CLE-00 failed every prd provision of step 060 in this task.
mutes=$(sed -n 's/.*DESK_MUTE=\([^ "]*\).*/\1/p' "$r10" | sort -u)
bad=$(for m in $mutes; do (export SPOOL_NOW=2026-11-11T00:00:00Z; source "$O/../features/spawn-agents/lib/spool-env.inc.sh" >/dev/null 2>&1
  spl_is_participant_id "$m" 2>/dev/null) || printf '%s ' "$m"; done)
[[ -n "$mutes" && -z "$bad" ]] \
  && pass "17. role 10's DESK_MUTE ids ($(tr '\n' ' ' <<<"$mutes" | sed 's/ $//')) are agent ids the desk install accepts after the legacy cutoff" \
  || fail "17. role 10 passes DESK_MUTE '${bad:-<none found>}': not an agent id after the legacy cutoff (spec 061), the provision task fails"
p6=$(run_pc weekly-full-scan do_install_weekly_full_scan_cron); p6rc=$?
[[ $p6rc -ne 0 && "$p6" == *"FAIL do_install_weekly_full_scan_cron"* ]] \
  && pass "17. role 10 fails when an install action fails" || fail "17. role 10 swallowed a failing action: rc=$p6rc $p6"

# 18. no ysg-box engine or overlay (spec 069 Y8). A code line (not a comment)
# that clones, reads or runs either is a row; the step must have none.
engine_rows() { # <step dir> -> one file:line per row
  grep -rnE 'ysg-box[a-z-]*\.git|ysg_box_(engine|overlay)|BOX_ENGINE_ROOT|boxes/[^ ]*/box\.env|claude-(apply|render|pack)\.sh|render-yield\.sh|ysg-box-orc/' \
    "$1/box-playbook.yaml" "$1/roles" "$1/tasks" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#'
}
rows=$(engine_rows "$STEP")
[[ -z "$rows" ]] && pass "18. the playbook clones, reads and runs no ysg-box engine or overlay" \
  || fail "18. the playbook still depends on ysg-box: $(tr '\n' ' ' <<<"$rows")"
[[ ! -e "$R/07_ysg_box" ]] && pass "18. role 07_ysg_box is gone" || fail "18. role 07_ysg_box is back"
[[ ! -e "$PROJ_PATH/../csi-spl-orc/src/bash/features/spool-install/render-yield.sh" ]] \
  && pass "18. render-yield.sh (the engine-render workaround) is gone" || fail "18. render-yield.sh is back"
# CONTROL: an engine clone planted in a copy of the step is caught
C18="$T/step18"; cp -a "$STEP" "$C18"
cat >>"$C18/roles/05_users/tasks/main.yml" <<'EOF'

- name: planted engine clone
  ansible.builtin.include_tasks: "{{ playbook_dir }}/tasks/git-sync.yml"
  vars:
    git_url: https://github.com/csitea/ysg-box.git
    git_dir: "{{ ysg_box_engine_dir }}"
EOF
crow=$(engine_rows "$C18")
[[ $(grep -c . <<<"$crow") -eq 2 ]] && pass "18. CONTROL: a planted engine clone is caught ($(grep -c . <<<"$crow") rows)" \
  || fail "18. CONTROL: a planted engine clone was NOT caught: '$crow'"

[[ "$fails" -eq 0 ]] && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1

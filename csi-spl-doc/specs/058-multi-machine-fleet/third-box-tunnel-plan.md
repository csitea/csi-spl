# 058: a network path from the third box to the home box, for the login pull

Status: **plan v0.1, for the owner's decision** (2026-12-12; SPL-7797, owner
poll 79118b8b = TUNNEL, msg 2afc5b1e; follow-up of SPL-7795). Nothing in this
file has been installed, opened or changed on any box, in GCP or at a router.
Spec: [058](spec.md). The pull it feeds: [037, Laptop box](../037-spool-agent-install/spec.md#laptop-box-spl-6680).

Words: the **home box** is the box PC that runs the fleet and holds the
fleet's claude sign-in (spec 058 section 1); the **satellite** is the GCP VM
(box tag `sat`); the **third box** is the 32-CPU Debian box on a home LAN
that should take agent lanes.

## 1. The problem, and what already exists

The owner wants the third box to get the fleet's claude sign-in copied
automatically from the home box. The copy itself is built (SPL-6680):

- `do_spl_laptop_box_install` writes `LAPTOP_MOVE_SSH=<user>@<host>` and the
  `spl-laptop-box-login.timer` (every 15 min).
- `do_spl_laptop_box_login_pull` runs `do_spl_agent_cred_sync` from the move
  box through `laptop-login-peer.sh`, which is plain
  `ssh -i ~/.ssh/spl-laptop-box -o BatchMode=yes <user>@<host> "<op> <file>"`.
- On the source, `do_spl_laptop_box_login_grant` adds ONE `restrict` +
  forced-command line (`laptop-login-serve.sh`, root-owned): the read ops on
  the cnf's claude login files only (`env.box.agent_cred_sync.claude.main`:
  `.claude/.credentials.json` and `.claude.json`).

What is missing is a `<host>` the third box can reach that lands on the home
box's sshd. The client is the third box (it pulls); the server is the home box.

Facts (c-303, SPL-7795, msg d38db37a; **relayed, not re-measured by this
lane**, which ran on the satellite and touched no box):

| | address | reachable inbound? |
|---|---|---|
| third box | `192.168.0.29` on a home LAN (gateway `.1`), outbound internet works | no (home NAT) |
| home box | `10.102.173.126/24`, NATed | no |
| satellite | GCP VM | ssh only through IAP |

Neither end can be dialled from the other, so every working option either
puts a meeting point both can dial out to, or opens a port somewhere. Lane
traffic itself needs no tunnel: lanes are pulled outbound through the hub.

`MOVE_SSH` is checked against `^[A-Za-z0-9._-]+@[A-Za-z0-9.-]+$`
(`csi-spl-orc/src/bash/run/spl-laptop-box-install.func.sh` line 58): a user
and a host, **no port**. A host may be an IP, a DNS name or an
`~/.ssh/config` alias, so a non-22 port needs an alias in the agents' user's
ssh config.

## 2. The docker-bridge clash on the home box

c-303 reports a local docker bridge on the home box that covers
`192.168.0.0/20` (`192.168.0.0`-`192.168.15.255`). The third box's LAN
address `192.168.0.29` is inside it, so on the home box any packet to that
address goes into the bridge, never out of the box. Not verified by this
lane.

Every option below avoids it the same way:

1. The home box **never addresses the third box by its LAN address**. In the
   recommended option it only answers on its own tunnel interface.
2. The tunnel uses addresses outside `192.168.0.0/20` (the mesh's
   `100.64.0.0/10`, or loopback for a reverse tunnel).
3. **No subnet route** is advertised or accepted on either end: the third
   box's `192.168.0.0/24` is never routed to the home box, so it can never
   meet the bridge's route.
4. The check action (section 5.1, row A2) proves it before any login moves:
   `ip route get <third box mesh ip>` on the home box names the mesh device,
   and no `192.168.0.0/*` route points at it.

## 3. The options (four)

### 3.1 A: a hosted mesh VPN (Tailscale), recommended

**How.** Both boxes run the mesh client (`tailscaled`, WireGuard inside).
Each dials out to the vendor's coordination server; they then talk directly
(NAT traversal) or through the vendor's encrypted relays when direct fails.
Each gets a `100.x` address and a stable name. The third box sets
`MOVE_SSH=<agent user>@<home box mesh name>`, port 22: no installer change.

**Once.** Owner: a mesh account (or an existing one), the access policy
(drafted from the repo, pasted by the owner), and approving the two devices.
Agent: the named actions of section 5.1. Person at the third box: one
command.

**Moving parts.** `tailscaled` on both boxes (systemd restarts it, apt
updates it from the vendor's signed repo); the vendor's control plane (if it
is down, connected peers keep working; a new connection may fail); node key
expiry (tagged devices do not expire by default; the check action reads the
expiry anyway).

**Security.**
- Exposed: the home box's sshd, on its mesh address only, to the ONE tag of
  the third box, port 22 only (policy below). Nothing is exposed to the
  internet; no router port is opened.
- On the home box the client runs with `--accept-routes=false`,
  `--accept-dns=false`, no `--advertise-routes`, no exit node, no `--ssh`
  (plain OpenSSH keeps the forced-command key). The home box cannot reach
  the third box at all: the policy has no rule that way.
- The login still crosses only ssh, under the existing `restrict` +
  forced-command key: the mesh adds a path, not a permission.
- Keys: a device joins by the interactive URL the owner approves in the
  vendor's console, so no join key is written anywhere. If an auth key is
  ever used instead, the owner types it at the box; it never goes into git,
  the spool, a brief or a log.
- Trust: the vendor sees device metadata (names, addresses, times), not the
  traffic (end-to-end WireGuard). A self-hosted control plane (Headscale)
  removes the vendor but needs a host both boxes can reach, which brings
  back option B's problem; not proposed.

The policy A3 prints, for the owner to paste:

```json
{
  "tagOwners": { "tag:spl-login-src": ["autogroup:admin"], "tag:spl-box": ["autogroup:admin"] },
  "acls": [ { "action": "accept", "src": ["tag:spl-box"], "dst": ["tag:spl-login-src:22"] } ]
}
```

**Cost.** I believe, unchecked today, that the vendor's free personal plan
covers two devices. The owner checks the price page at sign-up.

**Undo.** `MESH_CMD=leave` (A1: logout, purge the package) on both boxes,
delete both devices in the console, `LAPTOP_GRANT_CMD=revoke` on the home
box. No router, GCP or terraform state to roll back.

### 3.2 B: a reverse ssh tunnel to a reachable host

**How.** One end keeps `autossh -N -R 127.0.0.1:2222:localhost:22` open to a
host the other end can reach; the puller then ssh's to `127.0.0.1:2222` on
that host. Nothing here is reachable today, so a meeting point must be made:
- B1, the third box itself: a port forward on its home router to the third
  box; the home box dials the reverse tunnel into the third box, which then
  reads `127.0.0.1:2222` locally (an ssh config alias, since `MOVE_SSH` has
  no port).
- B2, a small public VM: a GCP change (owner go per step, a terraform step,
  a firewall rule).

**Once.** B1: the owner or the person at the box opens the router port and
keeps a dynamic DNS name; an agent writes the autossh unit and the alias
action. B2: the owner's go on a VM step, then the same.

**Moving parts.** autossh on the home box; the router forward and dynamic
DNS (B1) or a VM with its patches and firewall (B2). If the ISP puts the
home LAN behind carrier NAT, B1 cannot work at all (not checked).

**Security.** B1 exposes the third box's sshd to the internet (key-only,
but scanned all day). The tunnel key needs `restrict` +
`permitlisten="127.0.0.1:2222"` on the far end. B2 adds a public VM that
holds a key reaching the home box.

**Cost.** B1 none; B2 a small VM per month plus its upkeep.

**Undo.** Remove the router forward and the unit (B1); destroy the step (B2).

### 3.3 C: the hub relay carries the login copy (no tunnel)

**How.** The home box encrypts the login to the third box's public key and
puts it on the hub (the file API); the third box fetches and decrypts it on
its timer. No network path between the boxes.

**Once.** Agent: new code on both ends (encrypt, put, fetch, newer-only,
replay guard) and a hub change. Owner: the go for a credential channel
through the hub.

**Moving parts.** Only the hub, which already runs.

**Security.** The weakest of the four: the fleet's sign-in, even encrypted,
lands in the hub's storage and in spool files, and the standing rule is that
no credential goes through the spool (the data rule). A bug in the
encryption or in who may fetch puts the login on every box and in prd
storage. It also builds a general credential channel nobody asked for.

**Cost.** No infra; the most new code.

**Undo.** Revert the code, purge the stored copies from the hub's storage.

### 3.4 D: ssh through the satellite's IAP

**How.** The third box gets a GCP identity allowed to open an IAP tunnel to
the satellite, then jumps on to the home box through the satellite's
existing gated path, or pulls a login the satellite holds.

**Once.** Owner: an IAM change and a service-account key (owner go,
terraform). Agent: an ssh config alias action with a ProxyCommand.

**Moving parts.** gcloud on the third box, the key's rotation, IAP, the
satellite's own path to the home box.

**Security.** c-303 advised against it: a GCP identity on a personal
machine. Even narrowed to `iap.tunnelInstances.accessViaIAP` on one VM, it
is a project key off the fleet's machines, against the spirit of the
per-environment service-account rule (repo CLAUDE.md).

**Cost.** IAP itself has no charge; the cost is the key's upkeep.

**Undo.** Delete the key and the IAM binding (owner go), remove the alias.

### 3.5 Side by side

| | A mesh | B reverse ssh | C hub relay | D IAP |
|---|---|---|---|---|
| port opened to the internet | none | B1: the third box's sshd | none | none |
| GCP / terraform change | none | B2: yes | a hub change | yes (IAM, key) |
| the login leaves ssh | no | no | yes, through the hub | no, but a GCP key sits on the box |
| new code | 3 small actions + an installer flag | a unit + an alias | the most | an alias |
| owner's hands | account, policy, 2 approvals | router or VM go | the go for the channel | the IAM go |
| docker clash | avoided (`100.64.0.0/10`, no routes) | avoided (loopback) | none | avoided (loopback) |

## 4. Recommendation: A, the hosted mesh

It opens nothing to the internet, changes nothing in GCP, keeps the login on
the path that is already built and reviewed (ssh + forced command), and
needs no change to the pull: `MOVE_SSH` takes the home box's mesh name as it
is. The only new trust is the mesh vendor's control plane, which never sees
the traffic.

## 5. The steps

### 5.1 Agent actions (named `./run` actions in `csi-spl-orc`, each lands with its test)

| # | action | does | its test proves |
|---|---|---|---|
| A1 | `do_spl_box_mesh_join` | `MESH_ROLE=src\|box`: adds the vendor's signed apt repo and installs the client (through `do_box_pkg_install`, so it is recorded), then `tailscale up` with the fixed flags of section 3.1 and `--advertise-tags=tag:spl-login-src` or `tag:spl-box`; prints the approval URL. `MESH_CMD=leave` undoes it. Dry run unless `DRY_RUN=0`. | the exact `up` line: no `--advertise-routes`, no `--accept-routes`, no `--ssh`, no `--exit-node`; a dry run touches nothing; no auth key on a command line or in the log |
| A2 | `do_spl_box_mesh_check` | read-only. On the home box: the mesh is up, `ip route get <peer mesh ip>` names the mesh device, no `192.168.0.0/*` route on it, no docker network in `100.64.0.0/10`, the node key expiry. On the third box: the same, then one `fstat` through `laptop-login-peer.sh` (exit 0 = the pull will work). | each failure has its own exit and line; the clash case (a `192.168.0.0/20` route on the mesh device) fails |
| A3 | `do_spl_box_mesh_policy` | prints the policy JSON of section 3.1 from cnf (new `env.box.mesh`: the two tags, the source box tag, port 22). | the policy has exactly one rule, src `tag:spl-box`, dst `tag:spl-login-src:22` |
| A4 | `do_spl_laptop_box_install --mesh 1` | runs A1 (`MESH_ROLE=box`) before its own steps, so the person at the box runs one line. | `--mesh 1` calls A1 once, before the timer is written; without it nothing changes |
| A5 | docs | spec 037 "Laptop box" and this spec: the mesh path, the undo, the check. | the docs gate |

Task kind for that lane: `simple_coding` (shell actions on an existing
pattern).

### 5.2 Owner's hands

1. Sign in to the mesh vendor (or use an existing account) and paste the
   policy A3 prints. Once.
2. Go for A1 on the home box (`MESH_ROLE=src DRY_RUN=0`, run by an agent),
   then approve that device in the console.
3. Approve the third box's device after the person at the box ran 5.3.
4. Go for `do_spl_laptop_box_login_grant` on the home box with the third
   box's printed key (the existing action, which already needs the owner's
   go on a live box).

No router change, no GCP change, no terraform.

### 5.3 The person at the third box (one command)

```bash
sudo ./run -a do_spl_laptop_box_install --box-tag <tag> --hours "<days> <HH:MM>-<HH:MM>" --tenant-id <tenant> --move-box <home box tag> --move-ssh <agent user>@<home box mesh name> --mesh 1 --dry-run 0
```

It joins the mesh (prints the URL the owner approves), installs the box, and
prints the login key for 5.2 step 4. From then on the 15-min timer pulls the
login on its own; A2 on the third box proves it.

### 5.4 Order

A3, A1, A2 land first (one agent lane); A4 and A5 land with them. Then owner
5.2 steps 1-2; then 5.3; then 5.2 steps 3-4; then A2 on both boxes.

## 6. Open points

- Whether the two clients connect directly through both NATs is unknown; if
  not, the traffic goes through the vendor's relays (slower, still
  encrypted). The pull is a few kB every 15 min, so either is enough.
- The docker-bridge clash, and the home box's sshd listening on all
  addresses, are from c-303's report and the default config, not measured
  here; A2 checks both before any login moves.

## 7. Built (SPL-7797)

Section 5.1 as built: named `./run` actions in `csi-spl-orc`, the cnf block
`env.box.mesh` (`csi-spl-cnf/csi-spl/all.env.yaml`: the two tags, the port,
the mesh device and range, the vendor's apt repo, the approval wait), and
one hermetic suite, `csi-spl-orc/src/bash/tests/spl-box-mesh.tst.sh`
(tailscale, ip, docker and the root runner are stubs).

| action | file | exits |
|---|---|---|
| `do_spl_box_mesh_join` (A1) | `src/bash/run/spl-box-mesh-join.func.sh` | 0 on (or off) the mesh, 2 usage, 3 not Debian/Ubuntu, 4 waiting for the owner's approval (the URL is printed), 1 a step failed |
| `do_spl_box_mesh_check` (A2) | `src/bash/run/spl-box-mesh-check.func.sh` | 0 the path works, 3 no client, 4 not up, 5 peer not on the mesh, 6 the peer routed off the mesh device, 7 the clash (a route on the mesh device outside `cidr`), 8 a docker network inside `cidr`, 9 the login probe failed |
| `do_spl_box_mesh_policy` (A3) | `src/bash/run/spl-box-mesh-policy.func.sh` | 0 printed, 2 a bad cnf value |
| `do_spl_laptop_box_install --mesh 1` (A4) | `src/bash/run/spl-laptop-box-install.func.sh` | its own, plus 4 passed through from A1 |

The helpers (the prefix math, the `up` words, the os-release read, the
status JSON read) are in `csi-spl-orc/lib/bash/funcs/spl-box-mesh.func.sh`.

What the build changed against sections 3.1 and 5.3:

- **`MOVE_SSH` names the home box's mesh address, not its name.** The fixed
  flags include `--accept-dns=false`, so the mesh's names do not resolve on
  the third box. The home box's `100.x` address is stable for the device and
  is read from the home box once it is on the mesh (`tailscale ip -4`).
- **A second run is harmless.** A1 leaves a box that is already up with its
  tag as it is; `tailscale up --reset` sets exactly the fixed flags.
- **The approval wait.** `tailscale up` waits `env.box.mesh.up_timeout`
  (300 s) for the owner to open the printed URL. Past it A1 exits 4; the
  device stays pending, and the same line run again after the approval
  finds it up.

The order of section 5.4 holds: the policy (A3) to the owner, A1 on the
home box with `MESH_ROLE=src` (the owner's go), then the line of 5.3 on the
third box, then the grant, then A2 on both boxes:

```bash
cd csi-spl-orc && ./run -a do_spl_box_mesh_policy
```

```bash
cd csi-spl-orc && ./run -a do_spl_box_mesh_check --mesh-role src --mesh-peer <third box tag>
```

Undo on either box: `MESH_CMD=leave DRY_RUN=0 ./run -a do_spl_box_mesh_join`,
then delete the device in the mesh console.

## 8. The one paste for the person at the box (SPL-7797, A6)

The owner's ask (msgs 711fd6c3, 09df2f2e, d2f66950): the person at the box
is an absolute beginner; the owner copy-pastes ONE message to her and it
has to work at once. On the home box, once it is on the mesh:

```bash
cd csi-spl-orc && ./run -a do_spl_box_mesh_paste --paste-box-tag <tag> --paste-hours "<days> <HH:MM>-<HH:MM>" --paste-tenant <workspace> --paste-owner <name>
```

It prints the message, in Bulgarian: how to open a terminal, paste
(Ctrl+Shift+V), press Enter and type the password (nothing shows while
typing), what success looks like, and an "if something goes wrong" part.
The owner replaces `JOIN-TOKEN-HERE` in it with a join token he minted
(Settings -> Agents -> Join tokens); no agent ever handles the token.

The line needs nothing installed or checked out:

- It fetches `csi-spl-orc/src/bash/features/laptop-box/box-bootstrap.sh`
  at a pinned commit (cnf `env.box.mesh.bootstrap_url`) with curl, else
  wget (a fresh Ubuntu desktop has no curl), and runs it with `bash -s`.
  If neither fetches it (no internet), the line prints one Bulgarian line
  instead of an English error.
- The whole line is one `{ ...; }` group, so every part of it short of the
  whole is an unfinished command: a paste cut anywhere leaves bash waiting
  at its `>` prompt, which the message's "if something goes wrong" part
  covers (Ctrl+C, paste the whole command again). Without the group a paste
  cut inside the url was the bare assignment `u=<cut url>`: no output, the
  prompt back, nothing said (found by the rehearsal below).
- Every value of the install (box tag, hours, workspace, move box, the move
  box's agent user and mesh address, env, the checkout path, the hub) is
  baked into one payload word, base64 plus a checksum, so a line pasted
  only in part is refused. Box names and addresses are box-local values: the
  generator reads them from its env and the mesh client, never from the
  repository.
- A leading space keeps the line, and the token in it, out of her shell
  history (Debian and Ubuntu default to `HISTCONTROL=ignoreboth`); the
  token reaches the installer through a 0600 file, never an argv.
- The script checks the OS (Debian 11+ or Ubuntu 22.04+, derivatives by
  `ID_LIKE`; a Mac and anything else are refused), the payload and token,
  free disk (`env.box.mesh.min_free_gb`), the internet and the hub; asks
  her password once (`sudo -v`); then as root installs git, python3 and
  curl, checks out the pinned commit, and runs
  `do_spl_laptop_box_install --mesh 1 --dry-run 0` with the payload's
  values. While it waits for the owner's approval it shows her the URL to
  send him.
- Every end is ONE Bulgarian line naming her next step; the detail goes to
  `~/spl-box-install.log`. On success it shows the two public keys for
  `do_spl_laptop_box_login_grant` (also in `~/spl-box-keys.txt`) and writes
  `/etc/spl-laptop-box/bootstrap.done`, so a second paste does nothing.

Test: `csi-spl-orc/src/bash/tests/spl-box-bootstrap.tst.sh` (hermetic; it
also runs the printed line itself with stub fetchers).

The Bulgarian text (the script's lines and the message) passed the
language check twice, Google Cloud Translation through
`do_spl_lang_review_gct` on a scratch tree of the lines (keys `boot_*`,
`msg_*`, `line_fallback`): round 1, 41 rows, 0 placeholder failures; its
back translations read "paste the line" as "place the order", so the
pasted thing is now "командата" (the command) everywhere; round 2 on the 17
changed rows, 0 placeholder failures, every back translation keeps the
meaning; round 3 on the one row the `{` group changed (step 2: the line
"starts with { u=https"), 0 placeholder failures, the back translation
keeps the meaning. Reports: [round 1](lang-review/third-box-paste-20261212T095351Z-5c2eaf80.json),
[round 2](lang-review/third-box-paste-20261212T095430Z-5aaea184.json),
[round 3](lang-review/third-box-paste-20261212T102730Z-45589443.json).

### 8.1 The rehearsal on clean machines

The line printed by `do_spl_box_mesh_paste` with a dry payload
(`PASTE_DRY=1`: every check runs, nothing is installed), pinned to the
review head `eb852cb9f`, pasted into an interactive bash in a fresh
container through a pty (Debian 12 and Ubuntu 24.04 desktops as she gets
them: sudo and wget, no curl, git or python3; her user in the sudo group),
on 2026-12-12. n = 1 run per case. After the `{` group, four cases were
run again with the new line (Debian 12, no internet, both cuts): the same
`ГОТОВО` and no-internet line, and the `>` prompt for both cuts. That
Ctrl+C at `>` drops the cut paste is bash's own behaviour; it was not
rehearsed.

| case | how it was provoked | what she sees (the last line) | rc | what she does |
|---|---|---|---|---|
| Debian 12 | as is | `ГОТОВО (пробен режим): проверките минаха, нищо не е инсталирано.` | 0 | (a real run: sends the photo of the keys) |
| Ubuntu 24.04 | as is | the same `ГОТОВО` | 0 | the same |
| pasted twice | the line again after the first ended | `ГОТОВО` both times | 0, 0 | nothing |
| no internet | `--network none` | `ГРЕШКА: Няма интернет или командата не е поставена изцяло. Проверете Wi-Fi и поставете цялата команда отново.` | 1 | checks the Wi-Fi, pastes again |
| wrong password | three wrong passwords | `ГРЕШКА: Паролата не е приета. Поставете командата отново и въведете внимателно паролата, с която влизате в компютъра.` | 9 | pastes again, types the login password |
| not a sudoer | a user outside the sudo group | `ГРЕШКА: Вашият потребител няма администраторски права на този компютър. Изпратете снимка на този прозорец на <O>.` | 8 | sends the photo |
| cut: the tail lost | the last 40 characters dropped | `ГРЕШКА: Командата не е поставена изцяло. Копирайте отново цялата команда от съобщението и я поставете пак.` (before the `{` group; with it: the `>` prompt) | 2 | pastes the whole command again |
| cut: inside the url | the first 70 characters only | before the `{` group: nothing at all, the prompt back (fixed, G5); with it: the `>` prompt | 0 | Ctrl+C, pastes the whole command again |
| cut: before `\|\| wget` | the line up to the brace | the `>` prompt | - | Ctrl+C, pastes the whole command again |
| terminal interrupted | Ctrl+C at 8 s (step 4/4), then the line again | `ГОТОВО` on the second paste, no password asked again | 0 | pastes again |
| old OS | Ubuntu 20.04 | `ГРЕШКА: Версията на системата е твърде стара (нужни са Debian 11 или Ubuntu 22.04 и по-нови). Изпратете снимка на този прозорец на <O>.` | 3 | sends the photo |
| full disk | `/opt` on a 64 MB tmpfs | `ГРЕШКА: Дискът е почти пълен. Освободете място (например изтрийте стари файлове от папката „Изтегляния“) и поставете командата отново.` | 5 | frees space, pastes again |
| hub down | the hub's name pointed at 127.0.0.1 | `ГРЕШКА: Сървърът на флота не отговаря. Опитайте отново след 10 минути; ако пак не стане, изпратете снимка на този прозорец на <O>.` | 7 | waits 10 min, pastes again, else the photo |
| no token | the real payload, `JOIN-TOKEN-HERE` left in | `ГРЕШКА: В командата липсва кодът за достъп. Поискайте нова команда от <O>.` | 2 | asks for a new message |

Not rehearsed in a container, covered by the hermetic suite only: a Mac
(B1: refused, rc 3), the owner's mesh approval still pending (B5: the URL
shown once, rc 4), and a run cut or repeated after a REAL install (a real
run needs a minted join token; B6 covers the done marker).

**Her contact is named, never by a role** (owner, 2026-12-12: "Not the
owner"). The rehearsal above printed a role word; the table shows `<O>`
there, and the no-token row in its new wording. The lines now read the name from the payload (`PASTE_OWNER`) before the OS
check, so the Mac and old-OS lines carry it too. A paste too cut to read,
and a message made without `PASTE_OWNER`, say "на човека, който ви е
изпратил командата" (the person who sent you the command). The lines that
name him read "Поискайте нова команда от <O>" and "Компютърът още не е
потвърден от <O>", and the approval line and message step 5 end on the name
("Изпратете този линк на <O>. След това изчакайте потвърждението"), so the
long phrase never splits a verb from its object; this works for both forms. B8 holds that no run and no
message prints the role word; language checks: gct 20261212T181931Z-3346189f and 20261212T185347Z-4539bf4f.

**A paste again after a real install (the join token is one-use).** The
token is spent by `install.sh`'s seat step, the last one; on success
`do_spl_desk_pin` writes `<state>/desk/<tenant>/<box>/pinned`, and every
later run returns "already pinned" before any join, so a pinned box never
sends the token again. `box-bootstrap.sh` writes its done marker only after
the whole install, so the cases are:

| how the first run ended | the token | what a paste again does | what she sees |
|---|---|---|---|
| `ГОТОВО` | spent, box pinned | nothing (the marker) | `ГОТОВО. Този компютър вече е инсталиран` |
| a step before the seat failed | unspent | the whole install, the seat with the same token | the usual end |
| the seat failed (`install.sh` 5) or a token of another workspace (2) | refused at the hub, or never sent | - | the join line: ask the owner for a new command |
| a step after the seat failed (`install.sh` 4: a CLI; or the fleet services) | spent, box pinned | the install again, no join | the usual end |

Proven hermetically (n = 1 run): the desk-pin suite's join case run again
with the same token and a hub that refuses every join returned "already
pinned", exit 0, with no `spool join` call; with the `pinned` file moved
away the same run called `spool join` and failed (the control). The fourth
row first showed the join line ("the code may be used or expired") for
every `install.sh` failure; it now shows the join line only for 2 and 5
(test B5, `seated-cli`). Not covered: a crash between the hub accepting the
join and `pinned` being written: the re-run then sends the spent token; a
one-use token should be refused (not checked against a real hub), and she
sees the join line.

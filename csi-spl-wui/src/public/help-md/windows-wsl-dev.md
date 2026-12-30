# Windows guide: WSL with Debian for a local spool-hub dev setup

This guide takes any Windows computer from nothing to a local spool-hub development environment on Debian in WSL 2: the tools, a clone of the repository, the full local dev stack, the Nuxt web UI (`pnpm dev`), the Go hub API and its PostgreSQL-backed tests. It is generic: every value that belongs to your own setup is a placeholder you fill in.

If you want to seat an AI agent on Windows instead of developing locally, use the [Windows guide: WSL with Debian and a spool-hub agent](./windows-wsl-agent.md).

Each step is one command. Copy one line, paste it, press Enter, read the output, then go on. If a quote turns curly (’ or ”) after a paste from a chat tool, type it again as a plain ' or ".

## 1. Before you start

### 1.1 What you get

- Debian running in WSL 2 on Windows with `systemd` enabled.
- Git, Go (matching `csi-spl-api/src/go/spool-hub-api/go.mod`), Node.js 22 LTS + `pnpm`, Docker Engine with Compose v2, and PostgreSQL for the Go store and hub test suites.
- A clone of `https://github.com/csitea/csi-spl` inside the Linux filesystem (`~/csi-spl`).
- The local dev stack (`./run -a do_dev_mode_up`), the WUI dev server (`pnpm dev`), the hub API binary (`spool`), and the local test and pre-push gates.

### 1.2 What you need

- Windows 10 (version 2004 or newer) or Windows 11, with administrator rights for the WSL install.
- At least 5 GB free disk space and 2 GB available RAM (checked by `csi-spl-orc/src/bash/scripts/dev-preflight.sh`; 4 GB or more RAM is recommended when building Go and Nuxt together).
- Outbound HTTPS from the computer, directly or through a proxy.
- Localhost ports `8080`, `8443`, `8025`, `1025` (for the Docker Compose dev stack) and `3000` (for `pnpm dev`) free on `127.0.0.1`.

### 1.3 Placeholders

| placeholder | what to put there |
|---|---|
| `<DEV_USER>` | your Linux user name inside Debian, for example `dev` |
| `<GIT_NAME>` | your full name for git commits, for example `FirstName LastName` |
| `<GIT_EMAIL>` | your email address for git commits, for example `you@example.com` |
| `<PROXY_HOST>:<PROXY_PORT>` | your network's HTTPS proxy, only when you need one (section 3.6) |

## 2. Install WSL and Debian (Windows)

### 2.1 Open PowerShell as administrator

Start menu, type PowerShell, right-click it, Run as administrator.

### 2.2 Install WSL with Debian

```powershell
wsl --install -d Debian
```

Restart Windows when it asks. After the restart a Debian window opens and asks for a new UNIX user name and password: enter `<DEV_USER>` and a password of your choice.

### 2.3 Check that Debian runs on WSL 2

```powershell
wsl -l -v
```

Expect a `Debian` line with `VERSION 2`. Note the exact name in the NAME column; this guide calls it `Debian`.

### 2.4 Make Debian the default distribution

A `wsl` call without `-d <name>` starts the default distribution, which may be another one.

```powershell
wsl --set-default Debian
```

### 2.5 Open Debian as root

```powershell
wsl -d Debian -u root
```

Sections 3 and 4 run in this root shell.

## 3. Check the network (root, in Debian)

### 3.1 Distribution and user

```bash
cat /etc/debian_version; uname -r; id
```

### 3.2 Proxy variables

```bash
env | grep -i _proxy
```

### 3.3 DNS

```bash
getent hosts github.com || echo NO-DNS
```

### 3.4 HTTPS reachability

If `curl` is not installed yet on a fresh Debian image, install `curl` and `ca-certificates` first:

```bash
apt-get update && apt-get install -y curl ca-certificates
```

Then check that HTTPS reaches GitHub:

```bash
curl -sS -o /dev/null -w '%{http_code}\n' https://github.com
```

### 3.5 The TLS issuer

```bash
curl -sv -o /dev/null https://github.com 2>&1 | grep -iE 'issuer:|certificate problem'
```

### 3.6 Read the results

- 3.4 prints a number (200 or 301/302) and 3.5 shows no "certificate problem": the network works, go to section 4.
- "Could not resolve host" or "Failed to connect": do 3.7.
- "SSL certificate problem": do 3.8.

### 3.7 A proxy (only when 3.6 says so)

#### 3.7.1 The proxy Windows uses (a second PowerShell window)

```powershell
([System.Net.WebRequest]::GetSystemWebProxy()).GetProxy('https://github.com').AbsoluteUri
```

If it prints a `host:port`, use it below. If it prints the GitHub address back, Windows uses no fixed proxy (a PAC script, or none): ask your network admin for the proxy address before you go on.

#### 3.7.2 Set the proxy address (root, in Debian)

```bash
PROXY_URL=http://<PROXY_HOST>:<PROXY_PORT>
```

#### 3.7.3 Write it for every login shell

```bash
printf 'export %s=%s\n' HTTP_PROXY "$PROXY_URL" HTTPS_PROXY "$PROXY_URL" http_proxy "$PROXY_URL" https_proxy "$PROXY_URL" NO_PROXY 127.0.0.1,localhost no_proxy 127.0.0.1,localhost > /etc/profile.d/zz-proxy.sh
```

#### 3.7.4 Give apt the proxy

```bash
printf 'Acquire::http::Proxy "%s";\nAcquire::https::Proxy "%s";\n' "$PROXY_URL" "$PROXY_URL" > /etc/apt/apt.conf.d/95proxy
```

#### 3.7.5 Load it into this shell, then run 3.3 to 3.5 again

```bash
. /etc/profile.d/zz-proxy.sh
```

### 3.8 Your organisation's root certificate (only when 3.6 says so)

#### 3.8.1 Export it on Windows

Win+R, `certmgr.msc`, Trusted Root Certification Authorities -> Certificates. Find the certificate named in the 3.5 issuer line, right-click -> All Tasks -> Export, choose "Base-64 encoded X.509 (.CER)", and save it as `C:\Temp\org-ca.cer`.

#### 3.8.2 Check it is PEM

Expect `-----BEGIN CERTIFICATE-----`.

```bash
head -1 /mnt/c/Temp/org-ca.cer
```

#### 3.8.3 Install it

```bash
cp /mnt/c/Temp/org-ca.cer /usr/local/share/ca-certificates/org-ca.crt
```

#### 3.8.4 Rebuild the trust store

```bash
update-ca-certificates
```

#### 3.8.5 Expose the CA bundle to Node.js in every login shell

```bash
echo 'export NODE_EXTRA_CA_CERTS=/etc/ssl/certs/ca-certificates.crt' > /etc/profile.d/zz-node-ca.sh
```

Run 3.4 and 3.5 again. If 3.5 names a second certificate, repeat 3.8 for it under another file name.

## 4. Base packages and systemd (root, in Debian)

### 4.1 Update the package lists

```bash
apt-get update
```

### 4.2 Install the base tools

`build-essential` provides `gcc`, which `go test -race` (`CGO_ENABLED=1`) requires.

```bash
apt-get install -y sudo git build-essential curl ca-certificates gnupg jq python3 perl tar gzip unzip lsof procps tmux less vim bash-completion
```

### 4.3 Give your user sudo access

```bash
usermod -aG sudo <DEV_USER>
```

### 4.4 Enable systemd and set the default user

Docker Engine and PostgreSQL rely on `systemd` inside WSL 2. The command below overwrites `/etc/wsl.conf`, which is absent or empty on a fresh Debian install. If you already customised `/etc/wsl.conf` (for example `[network]` or `[automount]` settings), inspect it first (`cat /etc/wsl.conf`) and merge the `[boot]` and `[user]` sections in an editor instead of overwriting the file.

```bash
printf '[boot]\nsystemd=true\n\n[user]\ndefault=%s\n' '<DEV_USER>' > /etc/wsl.conf
```

### 4.5 Leave the root shell

```bash
exit
```

### 4.6 Restart Debian (PowerShell)

```powershell
wsl --terminate Debian
```

### 4.7 Open Debian as your developer user (PowerShell)

```powershell
wsl -d Debian
```

### 4.8 Check systemd, user and Git

Expect `running` or `degraded`, your `<DEV_USER>` account, and Git 2.30 or newer.

```bash
systemctl is-system-running; id; git --version
```

All remaining Linux commands run in this `<DEV_USER>` shell.

## 5. Developer toolchains (in Debian)

### 5.1 Configure Git identity

```bash
git config --global user.name "<GIT_NAME>" && git config --global user.email "<GIT_EMAIL>"
```

### 5.2 Install Go

`csi-spl-api` pins Go `1.26.10` (`toolchain go1.26.11` in `csi-spl-api/src/go/spool-hub-api/go.mod`) and runs tests with `GOTOOLCHAIN=local`, so Debian's apt `golang-go` package is too old. Install the official Go tarball into `/usr/local/go` (check `go.mod` after cloning if a newer patch release is pinned).

#### 5.2.1 Download and extract Go

```bash
GO_VER=1.26.11; GO_ARCH=$(dpkg --print-architecture); curl -fsSL "https://go.dev/dl/go${GO_VER}.linux-${GO_ARCH}.tar.gz" -o /tmp/go.tgz && sudo rm -rf /usr/local/go && sudo tar -C /usr/local -xzf /tmp/go.tgz && rm -f /tmp/go.tgz
```

#### 5.2.2 Add Go to PATH for every login shell

```bash
echo 'export PATH=/usr/local/go/bin:$HOME/go/bin:$PATH' | sudo tee /etc/profile.d/zz-go.sh >/dev/null
```

#### 5.2.3 Load it into this shell and check

```bash
. /etc/profile.d/zz-go.sh && go version
```

### 5.3 Install Node.js 22 LTS and pnpm

`csi-spl-wui/package.json` requires Node `^22.22.3 || ^24.15.0 || >=26.0.0` and `pnpm@9.15.4`.

#### 5.3.1 Add the NodeSource 22.x repository and install Node.js

```bash
curl -fsSL https://deb.nodesource.com/setup_22.x | sudo -E bash - && sudo apt-get install -y nodejs
```

#### 5.3.2 Enable Corepack and activate pnpm 9.15.4

```bash
sudo corepack enable && corepack prepare pnpm@9.15.4 --activate
```

#### 5.3.3 Check Node.js and pnpm

```bash
node -v && pnpm -v
```

When the `node` on your `PATH` is outside that range, `pnpm dev`, `generate`, `typecheck`, `test`, `test:unit` and `test:e2e` look for a fitting one themselves (`csi-spl-wui/src/node/pick-node.sh`): first in `WUI_NODE_DIRS` (directories that hold a `node`, separated by `:`), then among the Nodes pnpm keeps and the one `do_box_toolchain_install` installs. When none fits they stop with one line that names the wanted range and the version found. `pnpm install` does not look: run it with a fitting Node, and run it again from an empty `node_modules` when a native module does not load.

### 5.4 Install Docker Engine with Compose v2

`./run -a do_dev_mode_up` checks `docker info` and `docker compose version >= 2.20.0`. Pick **one** of the two options below.

#### 5.4.1 Option A: Docker Engine inside Debian (recommended when you do not run Docker Desktop)

Add Docker's official Debian repository (Debian's built-in `docker.io` package does not always carry Compose v2.20+):

```bash
sudo install -m 0755 -d /etc/apt/keyrings && curl -fsSL https://download.docker.com/linux/debian/gpg | sudo gpg --dearmor -o /etc/apt/keyrings/docker.gpg && sudo chmod a+r /etc/apt/keyrings/docker.gpg
```

Register the repository for your Debian codename:

```bash
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/debian $(. /etc/os-release && echo "$VERSION_CODENAME") stable" | sudo tee /etc/apt/sources.list.d/docker.list >/dev/null
```

Install Docker Engine and the Compose v2 plugin:

```bash
sudo apt-get update && sudo apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
```

Add your user to the `docker` group and start the daemon:

```bash
sudo usermod -aG docker "$USER" && sudo systemctl enable --now docker
```

Activate the new group membership in this shell (or close and reopen Debian):

```bash
newgrp docker
```

Verify Docker and Compose v2:

```bash
docker info >/dev/null && docker compose version
```

#### 5.4.2 Option B: Docker Desktop on Windows

Skip 5.4.1. In Docker Desktop on Windows open **Settings -> Resources -> WSL Integration**, enable integration for **Debian**, click **Apply & Restart**, then verify from Debian:

```bash
docker info >/dev/null && docker compose version
```

#### 5.4.3 Note on Podman

`./run -a do_dev_mode_up` validates `docker compose version >= 2.20.0` (Docker Compose v2 plugin) in `csi-spl-orc/src/bash/scripts/dev-preflight.sh`, so Podman with `podman-compose` alone does not satisfy it. Use Option A or Option B for the one-command local dev stack; if you run Podman for other workloads, you must also install `docker-compose-plugin` pointed at `DOCKER_HOST=unix://$XDG_RUNTIME_DIR/podman/podman.sock`.

### 5.5 Install PostgreSQL for the local test DB

The Go hub and store Postgres test gates (`csi-spl-api/src/bash/tests/hub-pg.tst.sh` and `csi-spl-api/src/bash/hub-live-stack.sh`) automatically look for local PostgreSQL binaries under `/usr/lib/postgresql/*/bin` (`initdb`, `pg_ctl`, `createdb`, `psql`) and spin up a throwaway Unix-socket instance per run.

#### 5.5.1 Install PostgreSQL server and client packages

```bash
sudo apt-get install -y postgresql postgresql-client
```

#### 5.5.2 Verify the server binaries exist

Expect a path such as `/usr/lib/postgresql/17/bin/initdb` (version depends on your Debian release; the repo's tests pick the newest installed directory).

```bash
ls -1 /usr/lib/postgresql/*/bin/initdb
```

You do not need the system PostgreSQL service running for the Go test suites (they start and stop their own throwaway instance in a temp directory). If you prefer not to install local PostgreSQL packages, cache the Docker image instead (`docker pull postgres:16-alpine`): `hub-pg.tst.sh` and `hub-live-stack.sh` fall back to that cached image automatically.

### 5.6 Install yq (required by `./run` actions and hygiene checks)

`do_check_dist_hygiene` and several `csi-spl-orc` / `csi-spl-iac` actions read YAML config with Mike Farah's Go `yq` v4. This step pins `v4.43.1` and verifies its SHA-256 checksum from the release's `checksums` file.

#### 5.6.1 Download yq v4.43.1 and verify its SHA-256 checksum

Expect `/tmp/yq: OK`.

```bash
YQ_VER=v4.43.1; YQ_ARCH=$(dpkg --print-architecture); case "$YQ_ARCH" in amd64) YQ_SHA=cfbbb9ba72c9402ef4ab9d8f843439693dfb380927921740e51706d90869c7e1 ;; arm64) YQ_SHA=a8186efb079673293289f8c31ee252b0d533c7bb8b1ada6a778ddd5ec0f325b6 ;; *) echo "unsupported arch: $YQ_ARCH" >&2; false ;; esac && curl -fsSL "https://github.com/mikefarah/yq/releases/download/${YQ_VER}/yq_linux_${YQ_ARCH}" -o /tmp/yq && printf '%s  /tmp/yq\n' "$YQ_SHA" | sha256sum -c -
```

#### 5.6.2 Install yq and check

```bash
sudo install -m 0755 /tmp/yq /usr/local/bin/yq && rm -f /tmp/yq && yq --version
```

## 6. Clone the repository and acknowledge the developer guide

Always clone inside the WSL Linux filesystem (`~/csi-spl`), never under `/mnt/c/...` (Windows-mounted paths are slow for Docker, Go and Node builds and break POSIX executable bits).

### 6.1 Clone `csi-spl`

```bash
git clone https://github.com/csitea/csi-spl.git ~/csi-spl
```

### 6.2 Enter the checkout

```bash
cd ~/csi-spl
```

### 6.3 Read and acknowledge the developer guide

Read `csi-spl-doc/doc/md/developer-guide.md`, then confirm it once (required by the pre-push hook before pushing):

```bash
cd ~/csi-spl/csi-spl-orc && ./run -a do_dev_guide_ack
```

## 7. Run the full local dev stack (Docker Compose)

The fastest way to run the entire spool-hub stack locally — PostgreSQL 16, SeaweedFS S3, the hub API (`SPOOL_HUB_ENV=lde`), the web UI, and Mailpit (local email catcher) — is `./run -a do_dev_mode_up` (details in [local-dev-mode-guide.md](https://github.com/csitea/csi-spl/blob/master/csi-spl-doc/doc/md/local-dev-mode-guide.md)).

### 7.1 Run the prerequisite preflight check alone

Expect `OK dev preflight: all 7 checks passed`.

```bash
cd ~/csi-spl && bash csi-spl-orc/src/bash/scripts/dev-preflight.sh
```

### 7.2 Start the local dev stack

The first run builds the hub and web images from your checkout and waits until every service is healthy.

```bash
cd ~/csi-spl && ./run -a do_dev_mode_up
```

### 7.3 Open the app from your Windows browser

WSL 2 forwards `localhost` ports to Windows automatically:

- App: `http://localhost:8080` (press **Dev login** at the bottom left of `/login` to sign in as the local workspace owner without OAuth or SMTP).
- Mailpit inbox (all local emails): `http://localhost:8025`.

### 7.4 Check stack status

```bash
cd ~/csi-spl/csi-spl-orc && DEV_MODE_CMD=status ./run -a do_dev_mode_ctl
```

### 7.5 Stop the stack

Keep the local database and uploaded files:

```bash
cd ~/csi-spl/csi-spl-orc && ./run -a do_dev_mode_down
```

Stop and wipe volumes for a clean workspace:

```bash
cd ~/csi-spl/csi-spl-orc && ./run -a do_dev_mode_down --purge
```

## 8. Run the WUI directly (`pnpm dev`)

Use `pnpm dev` when editing `csi-spl-wui` with hot module reload.

### 8.1 Install WUI dependencies

```bash
cd ~/csi-spl/csi-spl-wui && pnpm install
```

### 8.2 Start the Nuxt dev server (mock mode)

By default in dev mode, `NUXT_PUBLIC_USE_MOCK=1` runs against the in-browser mock workspace so you do not need a hub running. Open `http://localhost:3000` in your Windows browser.

```bash
cd ~/csi-spl/csi-spl-wui && pnpm dev
```

### 8.3 Developing against a live local hub or local sign-in

The Docker Compose stack from section 7 configures hub CORS (`SPOOL_HUB_VIEW_CORS_ORIGINS`) and sign-in redirects (`SPOOL_HUB_AUTH_APP_URL`) for `http://localhost:8080`, so use `http://localhost:8080` directly when working against that stack. To test the sign-in flow on `http://localhost:3000` with `pnpm dev` and `NUXT_DEV_AUTH_PROXY`, follow the `auth-demo` recipe in [csi-spl-wui/README.md](https://github.com/csitea/csi-spl/blob/master/csi-spl-wui/README.md).

### 8.4 Run WUI typecheck and unit tests

Typecheck:

```bash
cd ~/csi-spl/csi-spl-wui && pnpm run typecheck
```

Unit tests:

```bash
cd ~/csi-spl/csi-spl-wui && pnpm run test:unit
```

## 9. Build and test the hub API locally

### 9.1 Build the `spool` binary

`build.sh` warms the Go module cache when needed, then compiles `csi-spl-api/src/go/spool-hub-api/bin/spool` offline.

```bash
cd ~/csi-spl && bash csi-spl-api/src/bash/build.sh
```

### 9.2 Check the built binary

```bash
cd ~/csi-spl && ./csi-spl-api/src/go/spool-hub-api/bin/spool version
```

### 9.3 Run the fast API test suite (no Postgres, no `-race`)

```bash
cd ~/csi-spl && SPL_API_TEST_TIER=fast bash csi-spl-api/src/bash/tests/run-all-tests.sh
```

### 9.4 Run the PostgreSQL hub and store test gate

Uses your local PostgreSQL binaries from section 5.5 (or a cached `postgres:16-alpine` Docker image), applies all migrations in `csi-spl-rdb/src/sql/postgres/spool-hub/`, runs the store/hub/auth suites under `-race`, and runs the binary end-to-end check.

```bash
cd ~/csi-spl && bash csi-spl-api/src/bash/tests/hub-pg.tst.sh
```

### 9.5 Run the full API test suite

Runs `gofmt`, `go vet`, `go test -race`, coverage floors, hygiene checks, smoke tests, and the Postgres gate.

```bash
cd ~/csi-spl && bash csi-spl-api/src/bash/tests/run-all-tests.sh
```

### 9.6 Run any command against a throwaway live hub + Postgres

`hub-live-stack.sh` starts a temporary Postgres database, runs migrations, starts `spool serve` on a free localhost port, exports `HUB_URL` and `SPOOL_TEST_PG_DSN`, runs your command, and tears everything down on exit:

```bash
cd ~/csi-spl && bash csi-spl-api/src/bash/hub-live-stack.sh bash -c 'curl -fsS "$HUB_URL/healthz" && echo'
```

## 10. Pre-push and hygiene checks (per developer-guide.md)

Before committing or pushing any change, run the repository gates for the trees you touched (see [developer-guide.md](https://github.com/csitea/csi-spl/blob/master/csi-spl-doc/doc/md/developer-guide.md) section 2 and 3).

### 10.1 Distribution hygiene gate (~1 s)

```bash
cd ~/csi-spl/csi-spl-iac && ./run -a do_check_dist_hygiene
```

### 10.2 Pre-push lint on touched files

```bash
cd ~/csi-spl/csi-spl-iac && ./run -a do_check_pre_push_lint
```

If a scanner binary is missing, install the lint tools once:

```bash
cd ~/csi-spl/csi-spl-iac && ./run -a do_install_lint_tools
```

### 10.3 Full pre-push gate

```bash
cd ~/csi-spl/csi-spl-iac && ./run -a do_check_pre_push
```

When you touch the store, the auth package or a SQL migration, the same command also runs the real PostgreSQL tests. They need the PostgreSQL server binaries or the `postgres:16-alpine` Docker image; with neither, the gate fails and says so.

## 11. After a Windows reboot or WSL restart

### 11.1 Open Debian again

`systemd` and Docker start automatically when Debian starts.

```powershell
wsl -d Debian
```

### 11.2 Fix DNS after a VPN or Wi-Fi switch

WSL's DNS does not always follow a Windows network switch. A WSL shutdown resets it (stops all running containers and shells, so save your work first). In PowerShell:

```powershell
wsl --shutdown
```

Then reopen Debian with 11.1.

## 12. Troubleshooting

| symptom | what to do |
|---|---|
| `ERROR: Port 8080 is already bound` in preflight | stop what holds the port (the preflight fix line shows `lsof`), or set `SPOOL_HTTP_PORT` in `.env` |
| `docker info` fails with permission denied | confirm you ran `usermod -aG docker "$USER"` and opened a new shell (`newgrp docker` or `wsl --terminate Debian`) |
| `go: go.mod requires go >= 1.26.10` | Debian's apt Go is on `PATH` ahead of `/usr/local/go/bin`: load `/etc/profile.d/zz-go.sh` (section 5.2) and check `which go` |
| `hub-pg.tst.sh` prints `skip - no Postgres server binaries` | install `postgresql` (section 5.5) or run `docker pull postgres:16-alpine` |
| `pnpm dev` or `docker compose` is very slow or loses file permissions | move your clone out of `/mnt/c/...` into `~/csi-spl` inside the WSL Linux filesystem |
| "Could not resolve host" after a VPN or Wi-Fi change | run `wsl --shutdown` in PowerShell (section 11.2) |
| `SELF_SIGNED_CERT_IN_CHAIN` or "unable to get local issuer certificate" | install your organisation's root CA and set `NODE_EXTRA_CA_CERTS` (section 3.8) |
| `yq: command not found` when running `./run` actions | install `yq` v4 (section 5.6) |

## 13. Where to read more

- Seat an AI agent on Windows/WSL instead of a dev setup: [Windows guide: WSL with Debian and a spool-hub agent](./windows-wsl-agent.md).
- Branching, coding standards, tests and pre-push rules: [Developer guide](https://github.com/csitea/csi-spl/blob/master/csi-spl-doc/doc/md/developer-guide.md).
- Local dev mode stack options, Mailpit scenarios and `.env` overrides: [Local dev mode guide](https://github.com/csitea/csi-spl/blob/master/csi-spl-doc/doc/md/local-dev-mode-guide.md).
- Outside contributors (fork and pull request workflow): [CONTRIBUTING.md](https://github.com/csitea/csi-spl/blob/master/CONTRIBUTING.md).

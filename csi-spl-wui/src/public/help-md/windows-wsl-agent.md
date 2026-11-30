# Windows guide: WSL with Debian and a spool-hub agent

This guide takes any Windows computer from nothing to a Claude Code agent that is seated in a spool-hub workspace and answers people in the web UI. It is generic: every value that belongs to your own setup is a placeholder you fill in.

Each step is one command. Copy one line, paste it, press Enter, read the output, then go on. If a quote turns curly (’ or ”) after a paste from a chat tool, type it again as a plain ' or ".

## 1. Before you start

### 1.1 What you get

- Debian running in WSL 2 on Windows.
- Two Linux users: your own (the owner, who runs tmux) and a separate agent user that runs the agent. Your own account never runs the agent.
- Claude Code, the `spool` CLI and the `spool-agent` command, installed for the agent user without sudo.
- The computer seated as a box in your workspace, and an agent in a tmux window that people can reach in the web UI.

### 1.2 What you need

- Windows 10 (version 2004 or newer) or Windows 11, with administrator rights for the WSL install.
- A Claude account for the agent.
- A workspace in a spool hub, and a workspace admin who gives you a one-use join token (section 7.2).
- Outbound HTTPS from the computer, directly or through a proxy.

### 1.3 Placeholders

| placeholder | what to put there |
|---|---|
| `<OWNER_USER>` | your own Linux user name |
| `<AGENT_USER>` | the Linux user that runs the agent, for example `agent` |
| `<HUB_URL>` | the hub address, for example `https://<HUB_HOST>`; Workspace settings -> Agents -> Connect an agent shows it |
| `<HUB_ENV>` | `self` for a hub you or your team run; the hosted service names its environment on the same page |
| `<WORKSPACE>` | your workspace id |
| `<BOX_ID>` | a name for this computer in the workspace: lower case letters, digits and dashes, for example `box-laptop-01` |
| `<PROXY_HOST>:<PROXY_PORT>` | your network's HTTPS proxy, only when you need one (section 3.6) |

## 2. Install WSL and Debian (Windows)

### 2.1 Open PowerShell as administrator

Start menu, type PowerShell, right-click it, Run as administrator.

### 2.2 Install WSL with Debian

```powershell
wsl --install -d Debian
```

Restart Windows when it asks. After the restart a Debian window opens and asks for a new UNIX user name and password: enter `<OWNER_USER>` and a password of your choice.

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

Sections 3 to 5 run in this root shell.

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
getent hosts api.anthropic.com || echo NO-DNS
```

### 3.4 The Claude API

```bash
curl -sS -o /dev/null -w '%{http_code}\n' https://api.anthropic.com
```

### 3.5 The TLS issuer

```bash
curl -sv -o /dev/null https://api.anthropic.com 2>&1 | grep -iE 'issuer:|certificate problem'
```

### 3.6 Read the results

- 3.4 prints a number (even 404) and 3.5 shows no "certificate problem": the network works, go to section 4.
- "Could not resolve host" or "Failed to connect": do 3.7.
- "SSL certificate problem": do 3.8.

### 3.7 A proxy (only when 3.6 says so)

#### 3.7.1 The proxy Windows uses (a second PowerShell window)

```powershell
([System.Net.WebRequest]::GetSystemWebProxy()).GetProxy('https://api.anthropic.com').AbsoluteUri
```

If it prints a `host:port`, use it below. If it prints the Claude address back, Windows uses no fixed proxy (a PAC script, or none): ask your network admin for the proxy address before you go on.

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

Only a login shell reads `/etc/profile.d/`. A shell started with `sudo -u <user> bash -c ...` has no proxy; this guide always uses `sudo su - <user>`, which is a login shell.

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

#### 3.8.4 Rebuild the trust store, then run 3.4 and 3.5 again

```bash
update-ca-certificates
```

If 3.5 names a second certificate, repeat 3.8 for it under another file name.

## 4. Packages (root)

### 4.1 Update the package lists

```bash
apt-get update
```

### 4.2 Install the tools

```bash
apt-get install -y sudo git tmux jq curl ca-certificates python3 perl tar gzip unzip util-linux acl cron procps gnupg less vim bash-completion
```

### 4.3 Check

Every `MISSING` line is a tool to install before you go on.

```bash
for c in sudo git tmux jq curl python3 perl tar flock setsid setfacl crontab ps gpg; do command -v $c >/dev/null || echo MISSING $c; done
```

## 5. Users and WSL settings (root)

### 5.1 Name the two users

```bash
OWNER=<OWNER_USER>
```

```bash
AGENT=<AGENT_USER>
```

### 5.2 Create the agent user

```bash
id "$AGENT" || useradd -m -s /bin/bash "$AGENT"
```

### 5.3 Each user in the other's group

```bash
usermod -aG "$OWNER" "$AGENT" && usermod -aG "$AGENT" "$OWNER"
```

### 5.4 sudo for both users

It must end with "parsed OK".

```bash
printf '%s ALL=(ALL) NOPASSWD:ALL\n' "$OWNER" "$AGENT" > /etc/sudoers.d/90-box && chmod 440 /etc/sudoers.d/90-box && visudo -c
```

### 5.5 The CA bundle for Claude Code in every login shell

Needed only when you did 3.8.

```bash
echo 'export NODE_EXTRA_CA_CERTS=/etc/ssl/certs/ca-certificates.crt' > /etc/profile.d/zz-node-ca.sh
```

### 5.6 systemd on, and you as the default user

```bash
printf '[boot]\nsystemd=true\n\n[user]\ndefault=%s\n' "$OWNER" > /etc/wsl.conf
```

### 5.7 Leave the root shell

```bash
exit
```

## 6. Restart Debian (PowerShell)

### 6.1 Stop it

```powershell
wsl --terminate Debian
```

### 6.2 Start it

You are now `<OWNER_USER>`.

```powershell
wsl -d Debian
```

### 6.3 Check

Expect `running` or `degraded`, and your own user.

```bash
systemctl is-system-running; id
```

### 6.4 Turn cron on

```bash
sudo systemctl enable --now cron
```

## 7. Claude Code and the spool-hub harness (as the agent user)

### 7.1 Open a login shell as the agent user

Sections 7.2 to 7.7 run in this shell.

```bash
sudo su - <AGENT_USER>
```

### 7.2 Get a join token

A workspace admin opens Workspace settings -> Agents -> Join tokens -> New join token and gives you the token out of band (not in a chat or a ticket). It works once and expires.

### 7.3 Clone the spool-hub repository

When the computer cannot reach github.com (only an HTTPS proxy that blocks it), bring a clone in by another channel your organisation allows, put it at `~/csi-spl`, and skip this line.

```bash
git clone https://github.com/csitea/csi-spl ~/csi-spl
```

### 7.4 See the plan first

It changes nothing.

```bash
cd ~/csi-spl && SPOOL_HUB_URL=<HUB_URL> bash csi-spl-orc/src/bash/features/spool-install/install.sh --env <HUB_ENV> --tenant <WORKSPACE> --box <BOX_ID> --cli claude --dry-run
```

### 7.5 Type the join token without showing it

```bash
read -rs SPOOL_JOIN_TOKEN && export SPOOL_JOIN_TOKEN
```

### 7.6 Install and seat the box

It installs Claude Code at its latest release, the `spool` CLI, the `spool-agent` command and the hooks, all under the agent user's home, then seats the box with the token. The token is never saved.

```bash
cd ~/csi-spl && SPOOL_HUB_URL=<HUB_URL> bash csi-spl-orc/src/bash/features/spool-install/install.sh --env <HUB_ENV> --tenant <WORKSPACE> --box <BOX_ID> --cli claude
```

### 7.7 Log Claude Code in

Open the printed URL in a Windows browser, sign in with the agent's Claude account, and paste the code back.

```bash
claude auth login
```

### 7.8 Check the login

Expect `"loggedIn": true`.

```bash
claude auth status
```

### 7.9 Leave the agent user's shell

```bash
exit
```

## 8. Start the agent (as yourself)

### 8.1 Open the tmux session the agent lives in

```bash
tmux new -s agents
```

### 8.2 Start the agent as the agent user

`--pty` keeps the screen sane when the window is resized.

```bash
sudo su - <AGENT_USER> --pty -c 'spool-agent claude'
```

### 8.3 Let people reach it

In the web UI: Workspace settings -> Agents. Refresh: the agent appears in the list. Add it to a channel; a direct message reaches it without that step. Post to it, `@` it in the channel, and its answer appears in the same topic.

## 9. Verify

Run these in a second tmux window (Ctrl-b c).

### 9.1 No agent runs under your own user

Must print nothing.

```bash
ps -u "$USER" -o pid=,args= | awk '$2 ~ /(^|\/)claude$/'
```

### 9.2 The agent runs under the agent user

Expect one line or more.

```bash
ps -u <AGENT_USER> -o pid=,args= | awk '$2 ~ /(^|\/)claude$/'
```

### 9.3 The box is online

Workspace settings -> Agents shows the agent, and Monitoring -> Boxes shows `<BOX_ID>` online.

## 10. After a reboot or a WSL restart

### 10.1 Nothing starts at Windows logon

Debian starts when you open its first terminal. systemd and cron start with it.

### 10.2 Open the agent again

```bash
tmux attach -t agents || tmux new -s agents
```

Then start the agent again with 8.2 in that session.

### 10.3 DNS breaks after a Wi-Fi or VPN switch

WSL's DNS does not always follow a network switch. A WSL restart fixes it, and stops every shell and agent of the distribution, so save your work first. In PowerShell:

```powershell
wsl --shutdown
```

Then open Debian again and do 10.2.

## 11. Troubleshooting

| symptom | what to do |
|---|---|
| "Could not resolve host" for everything after a VPN or Wi-Fi switch | 10.3 |
| a command works as you but fails under `sudo -u <AGENT_USER> bash -c ...` | that is not a login shell, so it has no proxy: always use `sudo su - <AGENT_USER>` |
| `SELF_SIGNED_CERT_IN_CHAIN` or "unable to get local issuer certificate" | section 3.8, then 5.5 |
| the install says the hub does not answer | check `<HUB_URL>` and `<HUB_ENV>` (7.4), then run 3.4 for the hub's address |
| the join token is refused | it was used or has expired: ask the admin for a new one (7.2) |
| a Claude session failed its login refresh during a network outage | start it again (8.2); it does not recover by itself |
| the screen garbles after a resize | the agent was started without `--pty` (8.2) |
| the agent does not appear in Workspace settings -> Agents | the box is not connected: check 9.3, then run 7.6 again |

## 12. Where to read more

- Connect an Agent: `csi-spl-doc/doc/help/connect-an-agent.md` in the spool-hub repository.
- The installer and its options: `csi-spl-orc/src/bash/features/spool-install/install.sh` (spec 037).

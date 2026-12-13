/**
 * "Connect an agent" (W12, spec 047, SPL-1166): the lines a tenant admin
 * pastes on the machine where an agent runs. They build the spool CLI from
 * the public repository, seat the machine as a box with the tenant root key
 * (spool keygen + hub-pin), keep it connected (hub-run), and register the
 * spool MCP server with Claude Code; a Cursor mcp.json does the same there.
 * B2 (join tokens) replaces the root key step later. The steps are the ones
 * csi-spl-doc/doc/help/connect-an-agent.md walks through. Node tests import
 * this file.
 */

import { isWritableAgentId } from '~/utils/agent-id.mjs'

/**
 * The source repository the lines clone: cnf env.wui.repo_clone_url
 * (/config.json repoCloneUrl). '' = this site names none, and the guide
 * hides the lines (no fallback repository).
 */
export function spoolRepo(cloneUrl: unknown): string {
  const s = String(cloneUrl ?? '').trim().replace(/\/+$/, '')
  return /^https?:\/\/[^\s"'<>`$\\]+$/i.test(s) ? s : ''
}

/* the hub's id rules (internal/msg: idRe, boxRe; spec 061: c-004, or a legacy
   id until LEGACY_ID_UNTIL - this is a write path) */
export const validAgentId = (s: unknown): boolean => typeof s === 'string' && isWritableAgentId(s)
export const validBoxId = (s: unknown): boolean => typeof s === 'string' && /^[a-z0-9][a-z0-9-]{0,31}$/.test(s)

/* a single-quoted shell word: the values are checked, this is belt and braces */
const q = (s: unknown): string => "'" + String(s).replace(/'/g, "'\\''") + "'"

/** The root key path as one shell word: a leading ~/ stays expandable. */
export function keyFileArg(path: unknown): string {
  const p = String(path || '').trim()
  if (p.startsWith('~/')) return '"$HOME/' + p.slice(2).replace(/["\\$`]/g, '\\$&') + '"'
  return q(p)
}

/**
 * The hub URL a box talks to: the WUI's api base ({tenant} filled in, the lde
 * form), or this page's origin when the WUI and the hub share one (a
 * self-hosted compose stack).
 */
export function boxHubUrl(apiBase: unknown, origin: unknown, tenant: unknown = ''): string {
  const b = String(apiBase || '').trim().replace(/\/+$/, '').split('{tenant}').join(String(tenant || ''))
  if (/^https?:\/\/[^/]+$/i.test(b)) return b
  return String(origin || '').replace(/\/+$/, '')
}

/** The env file every later line (and the MCP server) reads. */
function spoolEnv({ hubUrl, tenant, box }: { hubUrl: string, tenant: string, box: string }): string {
  return [
    `export SPOOL_HUB_URL=${q(hubUrl)}`,
    `export SPOOL_TENANT=${q(tenant)}`,
    `export SPOOL_BOX_ID=${q(box)}`,
    'export SPOOL_ROOT="$HOME/.spool/root"',
    'export PATH="$HOME/.local/bin:$PATH"',
  ].join('\n')
}

/**
 * The check before the clone (SPL-2695): git must be there; a miss stops
 * the block with one line saying what to install.
 */
export function toolChecks(): string[] {
  return [
    'need() { echo "spool: $1, then paste the block again" >&2; exit 1; }',
    'command -v git >/dev/null || need \'install git first (git-scm.com)\'',
  ]
}

/** A join token as the hub mints it: spj1.<tenant>.<43 base64url>. */
export const validJoinToken = (s: unknown): boolean => typeof s === 'string' && /^spj1\.[a-z0-9][a-z0-9-]*\.[A-Za-z0-9_-]{43}$/.test(s)

/**
 * The line that seats the box (spec 073 4.10, SPL-7289). With a join token:
 * `spool join` with the token in the environment (never argv) and the box id
 * the token is bound to, so the machine takes the admin's name, not its
 * hostname; the hub then adds the agent to the channels the token carries.
 * Without one: the root-key pin (Advanced).
 */
export function seatLine({ keyFile, joinToken }: { keyFile?: string, joinToken?: string }): string {
  if (joinToken) return `SPOOL_JOIN_TOKEN=${q(joinToken)} spool join --box "$SPOOL_BOX_ID"`
  return `spool hub-pin --box "$SPOOL_BOX_ID" --pubkey "$(spool keygen)" --root-key ${keyFileArg(keyFile)}`
}

/**
 * The claim that seats a join-token box as DEDICATED to its workspace
 * (SPL-7851, spec 108 3.8). A workspace whose box_join switch is on takes
 * dedicated boxes only, and `spool join` reads the box mode from
 * $SPL_WS_BASE/claim (default /var/spool-ws, root's). A member's own machine
 * has none, so the join was refused box_mode_shared. This line writes the
 * claim under ~/.spool/ws (no sudo) and points the join at it; a machine
 * that already has a claim (SPL_WS_BASE set, or /var/spool-ws/claim) keeps
 * its own, and a claim already in ~/.spool/ws is never overwritten.
 */
function claimLine(): string {
  return `[ -n "\${SPL_WS_BASE:-}" ] || [ -e /var/spool-ws/claim ] || { mkdir -p ~/.spool/ws; [ -s ~/.spool/ws/claim ] || printf '%s\\n' "$SPOOL_TENANT" >~/.spool/ws/claim; export SPL_WS_BASE="$HOME/.spool/ws"; }`
}

/**
 * Go for the build (SPL-7283), run inside the cloned spool-hub-api dir. The
 * version comes from its go.mod (the `go` line is the minimum, the
 * `toolchain` line the one to install), never from a literal here, so a
 * go.mod bump needs no WUI change. A Go that is missing or older (a stock
 * Debian or Ubuntu golang-go; Go before 1.21 cannot even read a three-part
 * version) is replaced by a user-local one in ~/.local/go from go.dev/dl,
 * without sudo. The tarball is downloaded to a file and unpacked beside
 * ~/.local/go first; it replaces ~/.local/go only when the whole unpack
 * worked and its go runs, so a download that dies half-way never leaves a
 * half GOROOT that the next paste would take for a good one.
 * ~/.local/go/bin goes on PATH for the build and in the shell's rc file. When that fails, one line names the version. The
 * compare is awk arithmetic, the same on Linux and macOS; a Go with no
 * GOVERSION at all (before 1.16) counts as too old.
 */
export function goEnsure(): string[] {
  return [
    'GV=$(awk \'$1 == "go" { print $2 }\' go.mod); GT=$(awk \'$1 == "toolchain" { print substr($2, 3) }\' go.mod); GT=${GT:-$GV}',
    'export PATH="$HOME/.local/go/bin:$PATH"',
    'goold() { go env GOVERSION 2>/dev/null | awk -F\'[.a-z]+\' -v n="$GV" \'BEGIN { split(n, m, ".") } { g = $2 * 1000000 + $3 * 1000 + $4 } END { exit !(g < m[1] * 1000000 + m[2] * 1000 + m[3]) }\'; }',
    'if goold; then',
    '  case $(uname -m) in x86_64|amd64) GA=amd64 ;; aarch64|arm64) GA=arm64 ;; *) need "install Go $GV or newer from go.dev/dl" ;; esac',
    '  echo "spool: installing Go $GT into ~/.local/go, for this user only" >&2',
    '  GU="https://go.dev/dl/go$GT.$(uname -s | tr \'[:upper:]\' \'[:lower:]\')-$GA.tar.gz"',
    '  mkdir -p ~/.local; GD=$(mktemp -d ~/.local/go-dl.XXXXXX)',
    '  { curl -fsSL -o "$GD/go.tgz" "$GU" || wget -qO "$GD/go.tgz" "$GU"; } 2>/dev/null && tar -xzf "$GD/go.tgz" -C "$GD" 2>/dev/null && "$GD/go/bin/go" version >/dev/null 2>&1 && rm -rf ~/.local/go && mv "$GD/go" ~/.local/go || true',
    '  rm -rf "$GD"',
    '  ! goold || need "Go $GT could not be installed into ~/.local/go (it needs curl or wget); install Go $GV or newer from go.dev/dl"',
    '  RC=~/.$(basename "${SHELL:-bash}")rc; grep -qs \'local/go/bin\' "$RC" || echo \'export PATH="$HOME/.local/go/bin:$PATH"\' >>"$RC"',
    'fi',
  ]
}

/**
 * The Claude Code step (SPL-7283): with no `claude` on the machine (a Cursor
 * box, or Claude Code not installed yet) the block skips only this step and
 * prints the command to run later, instead of stopping on its last line.
 */
export function mcpAddStep(agent: string): string[] {
  return [
    `MCP="claude mcp add --scope user spool -- bash -c '. ~/.spool/env && exec spool mcp --as ${agent}'"`,
    'if command -v claude >/dev/null; then eval "$MCP"; else echo "spool: no Claude Code here (claude.com/claude-code); once it is installed, run: $MCP" >&2; fi',
  ]
}

/**
 * The one block to paste in a terminal (bash or zsh; needs git, and installs
 * Go into ~/.local/go when it is missing or older than go.mod asks).
 * joinToken (spec 073 4.10) seats the machine as box and the agent in the
 * token's channels; else keyFile is where the tenant root key sits on that
 * machine. repo is spoolRepo(). No repo: '' (nothing to clone, the guide
 * hides the block).
 */
export function connectAgentScript({ hubUrl, tenant, box, agent, keyFile, joinToken, repo }: { hubUrl: string, tenant: string, box: string, agent: string, keyFile?: string, joinToken?: string, repo?: string }): string {
  const src = spoolRepo(repo)
  if (!src) return ''
  /* one subshell: set -e stops at the first failing line without closing
     the terminal the block was pasted into */
  return [
    '(',
    'set -e',
    ...toolChecks(),
    'mkdir -p ~/.spool ~/.local/bin',
    `[ -d ~/.spool/src ] || git clone --depth 1 ${q(src)} ~/.spool/src`,
    /* the build in its own subshell: its cd and PATH end with it, so a
       relative key path and hub-run stay in the dir the block was pasted in */
    '(',
    'cd ~/.spool/src/csi-spl-api/src/go/spool-hub-api',
    ...goEnsure(),
    'go build -o ~/.local/bin/spool ./cmd/spool',
    ')',
    "cat > ~/.spool/env <<'SPOOL_ENV'",
    spoolEnv({ hubUrl, tenant, box }),
    'SPOOL_ENV',
    '. ~/.spool/env',
    `mkdir -p "$SPOOL_ROOT/${agent}"`,
    ...(joinToken ? [claimLine()] : []),
    seatLine({ keyFile, joinToken }),
    'nohup spool hub-run >~/.spool/hub-run.log 2>&1 &',
    ...mcpAddStep(agent),
    ')',
  ].join('\n')
}

/** Cursor: ~/.cursor/mcp.json (after the block above ran once on that machine). */
export function cursorMcpJson({ agent }: { agent: string }): string {
  return JSON.stringify({
    mcpServers: { spool: { command: 'bash', args: ['-c', `. ~/.spool/env && exec spool mcp --as ${agent}`] } },
  }, null, 2)
}

/** The first thing to tell the agent, so it answers what waits for it. */
export function firstPrompt(agent: string): string {
  return `You are ${agent} on spool. Call spool_recv, answer every message with spool_send (to: its sender, task_id: its task_id, kind: msg), then call spool_recv again.`
}

/**
 * The channels the admin typed (spec 073 4.10): split on commas or spaces, a
 * leading # dropped, lower case, the hub's slug rule, no repeats; at most 20
 * (rdb 0355). null = something typed is not a channel id.
 */
export function channelList(text: unknown): string[] | null {
  const out: string[] = []
  for (const raw of String(text ?? '').split(/[\s,]+/)) {
    const c = raw.replace(/^#/, '').trim().toLowerCase()
    if (!c) continue
    if (!/^[a-z0-9][a-z0-9-]{0,63}$/.test(c)) return null
    if (!out.includes(c)) out.push(c)
  }
  return out.length <= 20 ? out : null
}

/** The mint body of the Connect-an-agent block: bound to box, seating agent in channels. */
export function connectMintBody({ agent, box, channels }: { agent: string, box: string, channels: string[] }): { label: string, box_id: string, agent_id: string, channels: string[] } {
  return { label: `${agent}@${box}`, box_id: box, agent_id: agent, channels }
}

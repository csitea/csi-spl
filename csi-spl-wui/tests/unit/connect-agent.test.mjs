// W12 (spec 047, SPL-1166): the "Connect an agent" lines (utils/connect-agent.mjs)
// - the block is valid bash, names this tenant's hub, box and agent, never
// closes the terminal it is pasted into (one subshell), and the MCP lines
// seat the server as the one agent.
//
// Run: node tests/unit/connect-agent.test.mjs
import { spawnSync } from 'node:child_process'
import { existsSync, mkdtempSync, mkdirSync, writeFileSync, chmodSync, readFileSync, readdirSync, rmSync, symlinkSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import { previewOf } from '../../src/utils/code-view.mjs'
import { runsInUnitSuite } from './lib/in-suite.mjs'
import { setAgentIdNow } from '../../src/utils/agent-id.mjs'
import { importTs } from './lib/load-ts.mjs'
const { toolChecks, goEnsure, mcpAddStep, spoolRepo, boxHubUrl, connectAgentScript, cursorMcpJson, firstPrompt, keyFileArg, validAgentId, validBoxId,
  seatLine, validJoinToken, channelList, connectMintBody } = await importTs('src/utils/connect-agent.ts')

/* spec 061 FR-004: these ids are legacy (CLE-01); pin the clock before
   LEGACY_ID_UNTIL so this file does not turn red at the deadline on its own */
setAgentIdNow('2026-10-02T12:00:00Z')

let failed = 0
const ok = (name, cond, why = '') => { if (cond) console.log(`  OK   ${name}`); else { failed++; console.log(`  FAIL ${name} ${why}`) } }
const bashN = (src) => spawnSync('bash', ['-n'], { input: src, encoding: 'utf8' })

console.log('connect-agent')
const o = { hubUrl: 'https://api.example.com', tenant: 't1', box: 'box-laptop', agent: 'CLE-01', keyFile: '~/Downloads/t1.root.key', repo: 'https://git.example.org/acme/spool' }
const s = connectAgentScript(o)
const lines = s.split('\n')
ok('the block is valid bash', bashN(s).status === 0, bashN(s).stderr)
ok('CONTROL a broken block is caught by bash -n', bashN(s.replace(/\)$/, '')).status !== 0)
ok('one subshell: set -e cannot close the terminal', lines[0] === '(' && lines.at(-1) === ')' && lines[1] === 'set -e')
ok('it names the hub, the tenant and the box', s.includes("SPOOL_HUB_URL='https://api.example.com'") && s.includes("SPOOL_TENANT='t1'") && s.includes("SPOOL_BOX_ID='box-laptop'"))
ok('it builds spool from the configured repo', s.includes("git clone --depth 1 'https://git.example.org/acme/spool' ~/.spool/src") && s.includes('cd ~/.spool/src/csi-spl-api/src/go/spool-hub-api') && s.includes('go build -o ~/.local/bin/spool ./cmd/spool'))
ok('no repo configured: no block at all (no fallback repo)', connectAgentScript({ ...o, repo: '' }) === '' && connectAgentScript({ ...o, repo: undefined }) === '')
ok('a repo that is not an http(s) url is no repo', spoolRepo('ftp://x/y') === '' && spoolRepo('https://x/$(id)') === '' && spoolRepo('https://x/y/') === 'https://x/y')
ok('it seats the box with the root key file', s.includes('spool hub-pin --box "$SPOOL_BOX_ID" --pubkey "$(spool keygen)" --root-key "$HOME/Downloads/t1.root.key"'))
ok('it announces the agent (its spool dir)', s.includes('mkdir -p "$SPOOL_ROOT/CLE-01"'))
ok('it keeps the box connected', s.includes('nohup spool hub-run'))
ok('Claude Code gets the spool MCP seated as the agent, in every directory (--scope user, SPL-2698)', s.includes(`MCP="claude mcp add --scope user spool -- bash -c '. ~/.spool/env && exec spool mcp --as CLE-01'"`) && s.includes('eval "$MCP"'))
ok('no secret in the block: the key stays a file path', !/[A-Za-z0-9+/]{80,}={0,2}/.test(s))
const c = JSON.parse(cursorMcpJson({ agent: 'CLE-02' }))
ok('Cursor mcp.json seats the same server', c.mcpServers.spool.command === 'bash' && c.mcpServers.spool.args[1] === '. ~/.spool/env && exec spool mcp --as CLE-02')
ok('the first prompt names the agent and the tools', /CLE-01/.test(firstPrompt('CLE-01')) && /spool_recv/.test(firstPrompt('CLE-01')) && /spool_send/.test(firstPrompt('CLE-01')))
ok('ids follow the hub rules', validAgentId('c-004') && !validAgentId('C-004') && validAgentId('CLE-01') && validAgentId('GRK-3') && !validAgentId('cle-01') && !validAgentId('HUM-4') && !validAgentId('BOX-1') &&
  validBoxId('box-laptop') && !validBoxId('Box') && !validBoxId('-x') && !validBoxId('a'.repeat(33)))
ok('a ~/ key path stays expandable, others are one quoted word', keyFileArg('~/k.key') === '"$HOME/k.key"' && keyFileArg("/a b/c'd") === "'/a b/c'\\''d'")
ok('hub url: the api base, {tenant} filled, else this origin', boxHubUrl('https://api.example.com/', 'https://w.example.com') === 'https://api.example.com' &&
  boxHubUrl('http://{tenant}.localhost:58080', 'x', 't1') === 'http://t1.localhost:58080' && boxHubUrl('', 'https://chat.example.org') === 'https://chat.example.org')
/* the quoted values survive a hostile-looking tenant or hub (they are validated upstream too) */
ok('values are quoted shell words', bashN(connectAgentScript({ ...o, hubUrl: "https://x'; rm -rf ~; '" })).status === 0 &&
  connectAgentScript({ ...o, hubUrl: "https://x'; rm -rf ~; '" }).includes("'https://x'\\''; rm -rf ~; '\\'''"))

/* SPL-2695 + SPL-7283: git is checked before the clone; Go is checked after
   it, against the cloned go.mod, and installed into ~/.local/go when it is
   missing or older; a machine without Claude Code skips only the mcp step */
const here = dirname(fileURLToPath(import.meta.url))
const goModPath = join(here, '../../../csi-spl-api/src/go/spool-hub-api/go.mod')
const goMod = readFileSync(goModPath, 'utf8')
const GV = goMod.match(/^go (\S+)$/m)?.[1]
const GT = goMod.match(/^toolchain go(\S+)$/m)?.[1] ?? GV
const tsSrc = readFileSync(join(here, '../../src/utils/connect-agent.ts'), 'utf8')
ok('no Go version literal in the TS: the block reads go.mod', !/\b1\.\d+\.\d+\b/.test(tsSrc) && !tsSrc.includes(GV) && /go\.mod\)/.test(s) && /"toolchain"/.test(s),
  (tsSrc.match(/\b1\.\d+\.\d+\b/) || [''])[0])
const checks = toolChecks()
const goLines = goEnsure()
const mcpLines = mcpAddStep('CLE-01')
const cloneAt = lines.findIndex((l) => l.includes('git clone'))
const cdAt = lines.indexOf('cd ~/.spool/src/csi-spl-api/src/go/spool-hub-api')
const buildAt = lines.indexOf('go build -o ~/.local/bin/spool ./cmd/spool')
ok('git is checked before the clone', checks.every((c) => lines.indexOf(c) > 1 && lines.indexOf(c) < cloneAt) && /command -v git/.test(s))
ok('Go is checked in the cloned dir, before the build', cloneAt < cdAt && cdAt < buildAt && goLines.every((c) => { const i = lines.indexOf(c); return i > cdAt && i < buildAt }))
ok('the mcp step is the last step', mcpLines.every((c, i) => lines.at(-1 - mcpLines.length + i) === c))
ok('no sudo anywhere in the block', !/\bsudo\b/.test(s))
/* the block is longer than a card preview now (code-view.mjs PREVIEW_LIMIT):
   the card shows its head and the copy button and dialog carry the whole
   block; what matters is that the head holds the first check */
ok('the card preview starts with the git check', previewOf(s).text.includes(checks[1]))
const locDir = join(here, '../../i18n/locales')
const stale = readdirSync(locDir).filter((f) => f.endsWith('.json'))
  .filter((f) => !JSON.parse(readFileSync(join(locDir, f), 'utf8')).connect_agent.intro.includes(`Go ${GV}`))
ok('every locale intro names the go line of go.mod', stale.length === 0, stale.join(' '))

/* run the lines in bash against stub tools: PATH holds only what we put there */
const box = mkdtempSync(join(tmpdir(), 'connect-agent-'))
const bin = join(box, 'bin'); const home = join(box, 'home'); const mod = join(box, 'mod')
for (const d of [bin, home, mod]) mkdirSync(d)
writeFileSync(join(mod, 'go.mod'), goMod)
for (const t of ['sed', 'awk', 'bash', 'tr', 'basename', 'rm', 'grep', 'mkdir', 'cat', 'chmod', 'mktemp', 'mv']) {
  /* the system tool, not a box wrapper of the same name earlier on PATH */
  const w = ['/usr/bin', '/bin'].map((dir) => join(dir, t)).find((f) => existsSync(f)) ?? spawnSync('bash', ['-c', `command -v ${t}`], { encoding: 'utf8' }).stdout.trim()
  symlinkSync(w, join(bin, t))
}
const stub = (name, body) => { writeFileSync(join(bin, name), `#!${join(bin, 'bash')}\n${body}\n`); chmodSync(join(bin, name), 0o755) }
const rmStub = (name) => rmSync(join(bin, name), { force: true })
const goAt = (v) => stub('go', `[ "$1 $2" != "env GOVERSION" ] || echo go${v}`)
/* uname as on a Debian amd64 box; curl (-fsSL -o FILE URL) logs the url it
   was asked for and writes FILE; tar (-xzf FILE -C DIR) "unpacks" DIR/go
   with a go that reports the toolchain version (nothing, on GOT=). With
   TAR_PART it dies after go/bin/go, before go/src, as a download cut
   mid-stream does: the real tarball has go/bin/go before go/pkg and go/src */
stub('uname', '[ "$1" = -m ] && echo "${ARCH:-x86_64}" || echo Linux')
stub('curl', 'echo "${@: -1}" >>"$HOME/dl.log"; [ -z "$DL_FAIL" ] || exit 18; echo tarball >"$3"')
stub('tar', `[ -n "$GOT" ] || exit 2; mkdir -p "$4/go/bin"; printf '#!${join(bin, 'bash')}\\necho go%s\\n' "$GOT" >"$4/go/bin/go"; chmod +x "$4/go/bin/go"; [ -z "$TAR_PART" ] || exit 2; mkdir -p "$4/go/src"; : >"$4/go/src/ok"`)
const run = (body, env = {}, keepHome = false) => {
  if (!keepHome) { rmSync(home, { recursive: true, force: true }); mkdirSync(home) }
  const r = spawnSync(join(bin, 'bash'), ['-c', ['(', 'set -e', ...body, 'echo LINES-PASSED', ')'].join('\n')],
    { encoding: 'utf8', cwd: mod, env: { PATH: bin, HOME: home, SHELL: '/bin/bash', GOT: GT, ...env } })
  const read = (f) => { try { return readFileSync(join(home, f), 'utf8') } catch { return '' } }
  return { ...r, dl: read('dl.log'), rc: read('.bashrc') }
}
const goRun = (env, keepHome, lns = goLines) => run([...checks, ...lns, 'go env GOVERSION'], env, keepHome)
stub('git', 'exit 0')
goAt(GV)
let r = goRun()
ok('go at the go.mod version: nothing is downloaded, the build would run', r.status === 0 && r.stdout.includes('LINES-PASSED') && r.dl === '' && r.rc === '', r.stderr)
goAt('1.27.0'); r = goRun()
ok('a newer go: nothing is downloaded', r.status === 0 && r.dl === '', r.stderr)
goAt('1.19.8'); r = goRun()
ok('a stock Debian go (1.19): the toolchain go is installed into ~/.local/go and used', r.status === 0 && r.stdout.includes(`go${GT}\nLINES-PASSED`) &&
  r.dl.includes(`https://go.dev/dl/go${GT}.linux-amd64.tar.gz`), `${r.stdout} ${r.stderr} ${r.dl}`)
ok('... and ~/.local/go/bin goes on PATH in the rc file, once', (r.rc.match(/local\/go\/bin/g) || []).length === 1, r.rc)
goAt('1.26.0'); r = goRun()
ok('an older patch release counts as old too (numeric compare)', r.status === 0 && r.dl.includes(`go${GT}.linux`), r.stderr)
goAt('1.9.9'); r = goRun()
ok('1.9 < 1.26: numeric, not string compare', r.status === 0 && r.dl !== '', r.stderr)
rmStub('go'); r = goRun({ ARCH: 'aarch64' })
ok('no go at all, arm64: the arm64 toolchain is installed', r.status === 0 && r.dl.includes(`go${GT}.linux-arm64.tar.gz`) && r.stdout.includes(`go${GT}`), `${r.stderr} ${r.dl}`)
r = goRun({ DL_FAIL: '1', GOT: '' })
ok('the download fails: one line naming the version, no build', r.status !== 0 && !r.stdout.includes('LINES-PASSED') && r.stderr.trim().split('\n').length === 2 &&
  r.stderr.trim().split('\n')[1].includes(`Go ${GT} could not be installed`) && r.stderr.includes(`Go ${GV} or newer`), r.stderr)
r = goRun({ ARCH: 'riscv64' })
ok('a CPU go.dev/dl has no build for here: one line naming the version', r.status !== 0 && r.stderr.trim().split('\n').length === 1 && r.stderr.includes(`install Go ${GV} or newer`) && r.dl === '', r.stderr)
/* W1 (R7 c-845): a download cut mid-stream must not leave a half GOROOT.
   The stand-in for the build: the whole tree is there (go/src/ok) */
const whole = '[ -f ~/.local/go/src/ok ] || { echo "spool: HALF GOROOT" >&2; exit 1; }'
const halfRuns = (lns) => {
  goAt('1.19.8')
  const r1 = goRun({ TAR_PART: '1' }, false, [...lns, whole])
  const r2 = goRun({}, true, [...lns, whole])
  return { r1, r2, left: existsSync(join(home, '.local/go')), tmp: readdirSync(join(home, '.local')).filter((f) => f.startsWith('go-dl.')) }
}
let h = halfRuns(goLines)
ok('a download cut mid-unpack: one line naming the version, no half ~/.local/go, no temp dir left', h.r1.status !== 0 && h.r1.stderr.includes(`Go ${GT} could not be installed`) && !h.r1.stderr.includes('HALF') && h.tmp.length === 0,
  `${h.r1.stderr} tmp=${h.tmp}`)
ok('... and the next paste installs the whole Go and builds', h.r2.status === 0 && h.r2.stdout.includes('LINES-PASSED') && h.left, h.r2.stderr)
const streamed = goLines.map((l) => l.includes('mktemp') ? '  rm -rf ~/.local/go; mkdir -p ~/.local/go-dl.x; GD=~/.local/go-dl.x' : l.includes('tar -xzf') ? '  { curl -fsSL -o "$GD/go.tgz" "$GU"; tar -xzf "$GD/go.tgz" -C ~/.local; } 2>/dev/null || true' : l)
h = halfRuns(streamed)
ok('CONTROL unpacking straight into ~/.local leaves a half GOROOT that every later paste keeps', h.r1.stderr.includes('HALF') && h.r2.stderr.includes('HALF') && h.r2.status !== 0, `${h.r1.stderr} | ${h.r2.stderr}`)
goAt(GV); rmStub('git'); r = goRun()
ok('no git: one line, install git first', r.status !== 0 && r.stderr.trim().split('\n').length === 1 && r.stderr.includes('install git first'), r.stderr)
r = run(mcpLines)
ok('no Claude Code: the mcp step is skipped with the command to run later, the block goes on', r.status === 0 && r.stdout.includes('LINES-PASSED') &&
  r.stderr.includes('no Claude Code here') && r.stderr.includes("claude mcp add --scope user spool -- bash -c '. ~/.spool/env && exec spool mcp --as CLE-01'"), r.stderr)
stub('claude', 'printf "%s|" "$@" >"$HOME/claude.log"')
r = run(mcpLines)
let cl = ''; try { cl = readFileSync(join(home, 'claude.log'), 'utf8') } catch { /* none */ }
ok('Claude Code here: mcp add runs with the agent seated', r.status === 0 && cl === 'mcp|add|--scope|user|spool|--|bash|-c|. ~/.spool/env && exec spool mcp --as CLE-01|', cl || r.stderr)
/* W2 (R7 c-845): the build's cd ends with its subshell, so a relative key
   path resolves in the dir the block was pasted in. The whole block runs
   against stubs: git clones nothing (the source dir is made here), go builds
   nothing, spool hub-pin checks the key file and logs its cwd */
stub('git', 'exit 0'); goAt(GV)
stub('spool', 'case $1 in keygen) echo pk ;; hub-pin) pwd >"$HOME/pin.cwd"; while [ $# -gt 0 ]; do [ "$1" != --root-key ] || [ -f "$2" ] || { echo "hub-pin: no file $2" >&2; exit 1; }; shift; done ;; esac')
stub('nohup', 'exit 0')
const pasted = join(box, 'Downloads')
mkdirSync(pasted); writeFileSync(join(pasted, 't1.root.key'), 'k')
const fullRun = (src) => {
  rmSync(home, { recursive: true, force: true })
  const srcDir = join(home, '.spool/src/csi-spl-api/src/go/spool-hub-api')
  mkdirSync(srcDir, { recursive: true }); writeFileSync(join(srcDir, 'go.mod'), goMod)
  const r = spawnSync(join(bin, 'bash'), ['-c', src], { encoding: 'utf8', cwd: pasted, env: { PATH: bin, HOME: home, SHELL: '/bin/bash', GOT: GT } })
  let cwd = ''; try { cwd = readFileSync(join(home, 'pin.cwd'), 'utf8').trim() } catch { /* none */ }
  return { ...r, cwd }
}
const rel = connectAgentScript({ ...o, keyFile: 't1.root.key' })
r = fullRun(rel)
ok('a relative key path: found in the dir the block was pasted in', r.status === 0 && r.cwd === pasted, `${r.stderr} cwd=${r.cwd}`)
const rl = rel.split('\n'); const cdI = rl.indexOf('cd ~/.spool/src/csi-spl-api/src/go/spool-hub-api'); const bI = rl.indexOf('go build -o ~/.local/bin/spool ./cmd/spool')
ok('the build runs in its own subshell', rl[cdI - 1] === '(' && rl[bI + 1] === ')')
r = fullRun(rl.filter((_, i) => i !== cdI - 1 && i !== bI + 1).join('\n'))
ok('CONTROL without that subshell the key is looked for in the source dir', r.status !== 0 && r.stderr.includes('hub-pin: no file t1.root.key'), r.stderr)
/* SPL-7851: a workspace whose box_join switch is on takes dedicated boxes
   only (spec 108 3.8), and spool join reads the box mode from
   $SPL_WS_BASE/claim (default /var/spool-ws, root's). On a member's own
   machine nothing writes that claim, so the join block was refused
   box_mode_shared (dev t1, 2026-12-13). The block writes the claim under
   ~/.spool/ws and points spool join at it, unless the machine already has a
   claim (SPL_WS_BASE set, or /var/spool-ws/claim): that one is kept. */
stub('spool', 'case $1 in join) printf "%s|" "${SPL_WS_BASE:-unset}" >"$HOME/join.log"; cat "${SPL_WS_BASE:-/nonexistent}/claim" >>"$HOME/join.log" 2>/dev/null || echo none >>"$HOME/join.log" ;; esac')
const joinRun = (src, env = {}) => {
  rmSync(home, { recursive: true, force: true })
  const srcDir = join(home, '.spool/src/csi-spl-api/src/go/spool-hub-api')
  mkdirSync(srcDir, { recursive: true }); writeFileSync(join(srcDir, 'go.mod'), goMod)
  const r2 = spawnSync(join(bin, 'bash'), ['-c', src], { encoding: 'utf8', cwd: pasted, env: { PATH: bin, HOME: home, SHELL: '/bin/bash', GOT: GT, ...env } })
  let jlog = ''; try { jlog = readFileSync(join(home, 'join.log'), 'utf8').trim() } catch { /* none */ }
  return { ...r2, jlog }
}
const jtok = 'spj1.t1.' + 'B'.repeat(43)
const jb = connectAgentScript({ ...o, keyFile: '', joinToken: jtok })
r = joinRun(jb)
ok('the join block seats as a box dedicated to its workspace: the claim names it', r.status === 0 && r.jlog === `${home}/.spool/ws|t1`, `${r.stderr} log=${r.jlog}`)
r = joinRun(jb, { SPL_WS_BASE: join(box, 'ws-own') })
ok('a machine with its own claim base keeps it: no claim is written for it', r.status === 0 && r.jlog === `${join(box, 'ws-own')}|none` && !existsSync(join(home, '.spool/ws/claim')), `${r.stderr} log=${r.jlog}`)
r = joinRun(jb.split('\n').filter((l) => !l.includes('.spool/ws')).join('\n'))
ok('CONTROL without the claim line spool join sees no claim (the hub answers box_mode_shared)', r.status === 0 && r.jlog === 'unset|none', `${r.stderr} log=${r.jlog}`)
rmSync(box, { recursive: true, force: true })

/* spec 073 4.10 (SPL-7289): the join-token block. The machine joins with a
   one-use token bound to the box id typed in the panel (never the hostname),
   the token is in the environment (never argv), and no root key is named. */
const tok = 'spj1.t1.' + 'A'.repeat(43)
const j = connectAgentScript({ ...o, keyFile: '', joinToken: tok })
const jl = j.split('\n')
ok('the join block is valid bash', bashN(j).status === 0, bashN(j).stderr)
ok('the join block seats with spool join, the token in the environment, the bound box id',
  jl.includes(`SPOOL_JOIN_TOKEN='${tok}' spool join --box "$SPOOL_BOX_ID"`) && j.includes("SPOOL_BOX_ID='box-laptop'"))
ok('CONTROL the root-key block has no spool join, the join block no root key',
  !s.includes('spool join') && !/hub-pin|root-key|root\.key/.test(j))
ok('the box id never comes from the hostname', !/hostname/.test(j) && !/hostname/.test(s))
ok('the join block keeps every other line of the root-key block',
  JSON.stringify(jl.filter((l) => !l.includes('spool join') && !l.includes('.spool/ws'))) === JSON.stringify(lines.filter((l) => !l.includes('hub-pin'))))
ok('only the join block writes a claim (SPL-7851): the root-key block is unchanged', jl.filter((l) => l.includes('.spool/ws')).length === 1 && !s.includes('.spool/ws'))
ok('seatLine: token -> join, else the root-key pin', seatLine({ joinToken: tok }).startsWith('SPOOL_JOIN_TOKEN=') && seatLine({ keyFile: '~/k' }).includes('--root-key "$HOME/k"'))
ok('a join token is the hub shape only', validJoinToken(tok) && !validJoinToken('spj1.t1.short') && !validJoinToken("spj1.t1.'$(id)'" + 'A'.repeat(36)) && !validJoinToken(undefined))
ok('channels: commas or spaces, # dropped, lower case, no repeats', JSON.stringify(channelList(' #Lobby, ops  lobby,')) === '["lobby","ops"]' && JSON.stringify(channelList('')) === '[]')
ok('channels: a non-slug or more than 20 is refused', channelList('lob by!') === null && channelList('a_b') === null &&
  channelList(Array.from({ length: 21 }, (_, i) => 'c' + i).join(',')) === null && channelList(Array.from({ length: 20 }, (_, i) => 'c' + i).join(','))?.length === 20)
ok('the mint body binds the box, the agent and the channels', JSON.stringify(connectMintBody({ agent: 'c-001', box: 'box-a', channels: ['lobby'] })) ===
  JSON.stringify({ label: 'c-001@box-a', box_id: 'box-a', agent_id: 'c-001', channels: ['lobby'] }))
ok('the join block card preview starts with the git check', previewOf(j).text.includes(checks[1]))

const suite = runsInUnitSuite(import.meta.url)
ok('pnpm test runs this suite', suite.ok, suite.why)

if (failed) {
  console.log(`connect-agent: ${failed} FAILED`)
  process.exit(1)
}
console.log('connect-agent: all passed')

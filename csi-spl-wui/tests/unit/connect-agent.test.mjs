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
const { toolChecks, goEnsure, mcpAddStep, spoolRepo, boxHubUrl, connectAgentScript, cursorMcpJson, firstPrompt, keyFileArg, validAgentId, validBoxId } = await importTs('src/utils/connect-agent.ts')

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
for (const t of ['sed', 'awk', 'bash', 'tr', 'basename', 'rm', 'grep', 'mkdir', 'cat', 'chmod']) {
  /* the system tool, not a box wrapper of the same name earlier on PATH */
  const w = ['/usr/bin', '/bin'].map((dir) => join(dir, t)).find((f) => existsSync(f)) ?? spawnSync('bash', ['-c', `command -v ${t}`], { encoding: 'utf8' }).stdout.trim()
  symlinkSync(w, join(bin, t))
}
const stub = (name, body) => { writeFileSync(join(bin, name), `#!${join(bin, 'bash')}\n${body}\n`); chmodSync(join(bin, name), 0o755) }
const rmStub = (name) => rmSync(join(bin, name), { force: true })
const goAt = (v) => stub('go', `[ "$1 $2" = "env GOVERSION" ] && echo go${v}`)
/* uname as on a Debian amd64 box; curl logs the url it was asked for; tar
   "unpacks" a go that reports the toolchain version (or nothing, on GOT=) */
stub('uname', '[ "$1" = -m ] && echo "${ARCH:-x86_64}" || echo Linux')
stub('curl', 'echo "$@" >>"$HOME/dl.log"; [ -z "$DL_FAIL" ] && echo tarball')
stub('tar', `cat >/dev/null; [ -n "$GOT" ] || exit 2; mkdir -p "$HOME/.local/go/bin"; printf '#!${join(bin, 'bash')}\\necho go%s\\n' "$GOT" >"$HOME/.local/go/bin/go"; chmod +x "$HOME/.local/go/bin/go"`)
const run = (body, env = {}) => {
  rmSync(home, { recursive: true, force: true }); mkdirSync(home)
  const r = spawnSync(join(bin, 'bash'), ['-c', ['(', 'set -e', ...body, 'echo LINES-PASSED', ')'].join('\n')],
    { encoding: 'utf8', cwd: mod, env: { PATH: bin, HOME: home, SHELL: '/bin/bash', GOT: GT, ...env } })
  const read = (f) => { try { return readFileSync(join(home, f), 'utf8') } catch { return '' } }
  return { ...r, dl: read('dl.log'), rc: read('.bashrc') }
}
const goRun = (env) => run([...checks, ...goLines, 'go env GOVERSION'], env)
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
goAt(GV); rmStub('git'); r = goRun()
ok('no git: one line, install git first', r.status !== 0 && r.stderr.trim().split('\n').length === 1 && r.stderr.includes('install git first'), r.stderr)
r = run(mcpLines)
ok('no Claude Code: the mcp step is skipped with the command to run later, the block goes on', r.status === 0 && r.stdout.includes('LINES-PASSED') &&
  r.stderr.includes('no Claude Code here') && r.stderr.includes("claude mcp add --scope user spool -- bash -c '. ~/.spool/env && exec spool mcp --as CLE-01'"), r.stderr)
stub('claude', 'printf "%s|" "$@" >"$HOME/claude.log"')
r = run(mcpLines)
let cl = ''; try { cl = readFileSync(join(home, 'claude.log'), 'utf8') } catch { /* none */ }
ok('Claude Code here: mcp add runs with the agent seated', r.status === 0 && cl === 'mcp|add|--scope|user|spool|--|bash|-c|. ~/.spool/env && exec spool mcp --as CLE-01|', cl || r.stderr)
rmSync(box, { recursive: true, force: true })

const suite = runsInUnitSuite(import.meta.url)
ok('pnpm test runs this suite', suite.ok, suite.why)

if (failed) {
  console.log(`connect-agent: ${failed} FAILED`)
  process.exit(1)
}
console.log('connect-agent: all passed')

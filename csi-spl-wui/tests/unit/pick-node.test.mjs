// SPL-10213: dev, generate, typecheck, test:unit, test and test:e2e choose a
// Node that package.json engines.node allows (src/node/pick-node.sh). Each case
// runs the script text of package.json under `sh -c`, as pnpm does, with stub
// Nodes that log their version; the listed dir has a space in its name.
// Run: node --test tests/unit/pick-node.test.mjs
import { after, test } from 'node:test'
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { chmodSync, copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const PICK = join(WUI, 'src/node/pick-node.sh')
const { scripts, engines } = JSON.parse(readFileSync(join(WUI, 'package.json'), 'utf8'))
const T = mkdtempSync(join(tmpdir(), 'pick-node-'))
after(() => rmSync(T, { recursive: true, force: true }))

function exe(path, body) {
  mkdirSync(dirname(path), { recursive: true })
  writeFileSync(path, `#!/bin/sh\n${body}\n`)
  chmodSync(path, 0o755)
}
/** A dir whose node says it is <v>, and logs <v> on any other call. */
function nodeDir(v, name = v) {
  exe(join(T, name, 'node'), `[ "$1" = -v ] && { echo v${v}; exit 0; }\necho ${v} >>"$LOG"`)
  return join(T, name)
}
mkdirSync(join(T, 'wui/src/node'), { recursive: true })
copyFileSync(join(WUI, 'package.json'), join(T, 'wui/package.json'))
if (existsSync(PICK)) copyFileSync(PICK, join(T, 'wui/src/node/pick-node.sh'))
exe(join(T, 'bin/nuxt'), 'exec node nuxt "$@"') // as the .bin shim: the node on PATH

/** Run package.json's <script> with <path> first on PATH: status, stderr, the Nodes that ran. */
function run(script, path, env = {}) {
  const log = join(T, 'log')
  writeFileSync(log, '')
  const r = spawnSync('/bin/sh', ['-c', scripts[script]], {
    cwd: join(T, 'wui'),
    encoding: 'utf8',
    env: { PATH: `${path}:${join(T, 'bin')}:/usr/bin:/bin`, HOME: join(T, 'home'), TOOLCHAIN_PREFIX: join(T, 'tools'), LOG: log, ...env },
  })
  return { status: r.status, err: r.stderr, ran: [...new Set(readFileSync(log, 'utf8').split('\n').filter(Boolean))] }
}

const old = nodeDir('20.20.2')
const good = nodeDir('22.22.3', 'node 22/bin')
const NAMES = ['dev', 'generate', 'typecheck', 'test:unit', 'test', 'test:e2e']

for (const name of NAMES) {
  test(`${name}: Node 20 on PATH, the listed 22 runs it`, () => {
    const r = run(name, old, { WUI_NODE_DIRS: `${join(T, 'gone')}::${old}:${good}` })
    assert.deepEqual(r.ran, ['22.22.3'], r.err)
    assert.equal(r.status, 0)
  })
  test(`${name}: Node 20 on PATH, none listed: one clear line, nothing runs`, () => {
    const r = run(name, old)
    assert.deepEqual(r.ran, [])
    assert.equal(r.status, 1)
    assert.equal(r.err.trim().split('\n').length, 1, r.err)
    for (const s of [engines.node, 'v20.20.2', 'WUI_NODE_DIRS=<']) assert.ok(r.err.includes(s), `${s} in: ${r.err}`)
  })
}

test('a Node that fits is kept, silently, whatever is listed', () => {
  const r = run('dev', nodeDir('24.15.0'), { WUI_NODE_DIRS: good })
  assert.deepEqual([r.ran, r.err, r.status], [['24.15.0'], '', 0])
})

test('the edges of the engines range', () => {
  const fits = { '22.22.2': 0, '22.22.3': 1, '22.100.0': 1, '23.9.0': 0, '24.14.9': 0, '24.15.0': 1, '25.9.9': 0, '26.0.0': 1, '30.0.0': 1, '26.0.0-rc.1': 0 }
  for (const [v, ok] of Object.entries(fits)) assert.equal(run('dev', nodeDir(v)).status, ok ? 0 : 1, v)
})

test('with no list, the Node pnpm keeps is found, then the box toolchain\'s', () => {
  nodeDir('24.16.0', 'tools/node-24.16.0/bin')
  assert.deepEqual(run('dev', old).ran, ['24.16.0'])
  nodeDir('22.23.0', 'home/.local/share/pnpm/nodejs/22.23.0/bin')
  assert.deepEqual(run('dev', old).ran, ['22.23.0'])
})

test('an engines range it cannot read stops the script', () => {
  const pkg = join(T, 'wui/package.json')
  const text = readFileSync(pkg, 'utf8')
  writeFileSync(pkg, text.replace(engines.node, '>=22 <23'))
  const r = run('dev', good)
  writeFileSync(pkg, text)
  assert.deepEqual([r.ran, r.status], [[], 1])
  assert.match(r.err, /cannot read engines\.node '>=22 <23'/)
})

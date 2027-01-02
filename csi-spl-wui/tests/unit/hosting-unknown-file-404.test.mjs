// SPL-10424 (spec 116, ai-bots-discovery.md step 3a): an address that can
// never be a page of the app (/.well-known/**, a missing .json, .txt, .xml,
// .php, .yaml or .yml) answers 404, not the app's page with a 200. A file that
// exists is served before any rewrite, and every page of the app keeps its 200.
import { describe, it, before, after } from 'node:test'
import assert from 'node:assert/strict'
import { spawn, spawnSync } from 'node:child_process'
import { mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { freePort } from '../../src/node/test/free-port.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const ORC = join(WUI, '../csi-spl-orc/src')
const read = (p) => readFileSync(p, 'utf8')

/* the files of the probe bundle; security.txt is step 3b, not published yet */
const FILES = ['/200.html', '/robots.txt', '/sitemap.xml', '/llms.txt', '/build.json', '/roadmap.json', '/help-md/index.md', '/help-md/pages.json', '/blog-md/index.json', '/.well-known/later.txt']
const MISSING = ['/.well-known/agent-card.json', '/.well-known/security.txt', '/.well-known/x', '/.well-known/tag/x', '/security.txt', '/openapi.json', '/wp-login.php', '/a/b/feed.xml', '/x.yaml', '/fi/x.yml']
const PAGES = ['/checkout', '/login', '/fi/login', '/channel/general', '/t/0b1c', '/docs/csi-spl-doc/specs/072-x/spec.md', '/docs/ws/a/b.md', '/releases/v3.8.8', '/tag/package.json', '/fi/tag/a,robots.txt', '/views/t/x.yaml', '/fi/views/t/x.yml', '/no-such-page']

const dir = mkdtempSync(join(tmpdir(), 'unknown-file-404-'))
after(() => rmSync(dir, { recursive: true, force: true }))
const pub = join(dir, 'public')
for (const f of FILES) {
  mkdirSync(dirname(join(pub, f)), { recursive: true })
  writeFileSync(join(pub, f), f === '/200.html' ? '<!doctype html><html><head></head><body>shell</body></html>' : '{}')
}

/** Hosting glob -> RegExp: `**`, `*` and the extglob `@(a|b)`. */
const globRe = (glob) => new RegExp('^' + (glob.startsWith('/') ? glob : '/' + glob)
  .replace(/[.]/g, '\\.').replace(/@\(/g, '(?:')
  .replace(/\*\*\/|\*\*|\*/g, (m) => ({ '**/': '(?:.*/)?', '**': '.*', '*': '[^/]*' })[m]) + '$')

/** What Hosting answers: a file first, then the first matching rewrite; a missing destination is a 404. */
function status(doc, path) {
  if (FILES.includes(path)) return 200
  const r = doc.hosting.rewrites.find((x) => globRe(x.source).test(path))
  return r && (r.run || FILES.includes(r.destination)) ? 200 : 404
}

function rendered(env) {
  const out = join(dir, env + '.json')
  const r = spawnSync('bash', [join(ORC, 'bash/scripts/render-wui-firebase-json.sh')], { env: { ...process.env, ENV: env, OUT: out, PUBLIC_DIR: pub }, encoding: 'utf8' })
  assert.equal(r.status, 0, r.stderr)
  return JSON.parse(read(out))
}

for (const [name, load] of [['render dev', () => rendered('dev')], ['render prd', () => rendered('prd')], ['checked-in firebase.json', () => JSON.parse(read(join(WUI, 'firebase.json')))]]) {
  describe(`unknown file addresses: ${name}`, () => {
    let doc
    before(() => { doc = load() })
    it('a missing one is a 404', () => { for (const p of MISSING) assert.equal(status(doc, p), 404, p) })
    it('a file that exists and every page of the app stay 200', () => { for (const p of [...FILES, ...PAGES]) assert.equal(status(doc, p), 200, p) })
  })
}

describe('unknown file addresses: serve-generated.mjs answers as Hosting does', () => {
  let proc
  let base
  before(async () => {
    const port = await freePort()
    base = `http://127.0.0.1:${port}`
    proc = spawn(process.execPath, [join(WUI, 'src/node/test/serve-generated.mjs'), '--root', pub, '--port', String(port)], { stdio: ['ignore', 'pipe', 'inherit'] })
    await new Promise((ready, fail) => { proc.stdout.once('data', ready); proc.once('exit', fail) })
  })
  after(() => proc?.kill())
  it('404 for a missing one, 200 for a file and a page', async () => {
    for (const p of MISSING) assert.equal((await fetch(base + p)).status, 404, p)
    for (const p of [...FILES, ...PAGES]) assert.equal((await fetch(base + p)).status, 200, p)
  })
  it('the deploy-written /config.json reads as an empty file when the bundle has none', async () => {
    assert.deepEqual(await (await fetch(base + '/config.json')).json(), {})
  })
})

it('no route file of the app is named like one of these files', () => {
  const pages = readdirSync(join(WUI, 'src/pages'), { recursive: true }).filter((f) => f.endsWith('.vue'))
  assert.ok(pages.length > 50, String(pages.length))
  for (const f of pages) assert.doesNotMatch(f.replace(/\.vue$/, ''), /\.(json|txt|xml|php|ya?ml)$|^\.well-known/, f)
})

it('both Caddyfiles hold the same kinds', () => {
  for (const f of [join(WUI, 'src/docker/Caddyfile'), join(ORC, 'docker/local-hub/Caddyfile')]) {
    assert.match(read(f), /path \/\.well-known\/\* \*\.json \*\.txt \*\.xml \*\.php \*\.yaml \*\.yml\n/, f)
  }
})

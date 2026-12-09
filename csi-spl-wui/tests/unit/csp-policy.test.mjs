// The WUI's Content-Security-Policy (spec 017 FR-SEC-005, T013/T014).
//
// The AUTHORITATIVE policy is the Firebase Hosting header written by
// csi-spl-orc/src/bash/scripts/render-wui-firebase-json.sh — the WUI is static
// files, so nuxt.config.ts routeRules never run in a deployed env. That script
// hashes the inline <script>/<style> blocks of the GENERATED bundle, so this
// suite renders it against a fixture bundle and reads the header it emits,
// rather than grepping the source.
//
// nuxt.config.ts CSP_PROD is what `nuxt preview` (lde) serves. It keeps
// 'unsafe-inline' — there is no render step to hash there — and otherwise
// matches the Hosting policy directive for directive.
import { describe, it, before, after } from 'node:test'
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'


// Every scratch dir this file makes is removed when it ends: run on every
// pre-push and CI job, the leaked dirs filled the box's shared /tmp inodes.
const scratchDirs = []
const scratch = (prefix) => { const d = mkdtempSync(join(tmpdir(), prefix)); scratchDirs.push(d); return d }
after(() => { for (const d of scratchDirs) rmSync(d, { recursive: true, force: true }) })
const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const REPO = join(WUI, '..')
const RENDER = join(REPO, 'csi-spl-orc/src/bash/scripts/render-wui-firebase-json.sh')

const INLINE_JS = 'window.__NUXT__={};window.__NUXT__.config={public:{}}'
const INLINE_CSS = '.layout[data-v-1]{max-width:100%}'
const sha = (s) => `'sha256-${createHash('sha256').update(s, 'utf8').digest('base64')}'`

/** @returns {Map<string, string>} directive -> value */
function parse(policy) {
  const out = new Map()
  for (const part of policy.split(';').map((s) => s.trim()).filter(Boolean)) {
    const [name, ...rest] = part.split(/\s+/)
    out.set(name, rest.join(' '))
  }
  return out
}

/** A generated-bundle look-alike: .output/public with 200.html (+ extra files). */
function bundle(page200, extra = {}) {
  const dir = scratch('csp-bundle-')
  writeFileSync(join(dir, '200.html'), page200)
  for (const [rel, body] of Object.entries(extra)) {
    mkdirSync(dirname(join(dir, rel)), { recursive: true })
    writeFileSync(join(dir, rel), body)
  }
  return dir
}

function render(env, publicDir) {
  const out = join(scratch('csp-out-'), 'firebase.json')
  const r = spawnSync('bash', [RENDER], { env: { ...process.env, ENV: env, OUT: out, PUBLIC_DIR: publicDir }, encoding: 'utf8' })
  return { status: r.status, stderr: r.stderr, out }
}

function hostingPolicy(env, publicDir) {
  const r = render(env, publicDir)
  assert.equal(r.status, 0, r.stderr)
  const doc = JSON.parse(readFileSync(r.out, 'utf8'))
  const h = doc.hosting.headers.find((b) => b.source === '**').headers.find((x) => x.key === 'Content-Security-Policy')
  return parse(h.value)
}

function nuxtProdPolicy() {
  const src = readFileSync(join(WUI, 'nuxt.config.ts'), 'utf8')
  const block = /const CSP_PROD = \[([\s\S]*?)\]\.join/.exec(src)
  assert.ok(block, 'CSP_PROD literal in nuxt.config.ts')
  const items = [...block[1].matchAll(/["`]([^"`]+)["`]/g)].map((m) => m[1])
  return parse(items.join('; '))
}

const cnf = (env) => JSON.parse(readFileSync(join(REPO, `csi-spl-cnf/csi-spl/${env}.env.json`), 'utf8')).env
/** cnf env.payment.wui_csp: the card step's vendor origins per directive (empty lists = none). */
const card = (env) => {
  const c = cnf(env).payment?.wui_csp ?? {}
  return { script: c.script ?? [], frame: c.frame ?? [], connect: c.connect ?? [] }
}

/** cnf env.hub.media.signed_url_host: the store host of a Qto doc's signed media URLs (spec 190 C9), '' = none */
const mediaHost = (env) => String(cnf(env).hub?.media?.signed_url_host ?? '').trim().toLowerCase()

/** the render run on a copy of the repo whose cnf env.hub.media.signed_url_host is `host` */
function renderWithMediaHost(env, host) {
  const dir = scratch('csp-media-')
  const e = JSON.parse(readFileSync(join(REPO, `csi-spl-cnf/csi-spl/${env}.env.json`), 'utf8'))
  e.env.hub = { ...(e.env.hub || {}), media: { ...(e.env.hub?.media || {}), signed_url_host: host } }
  const repo = join(dir, 'r')
  mkdirSync(join(repo, 'csi-spl-cnf/csi-spl'), { recursive: true })
  mkdirSync(join(repo, 'csi-spl-orc/src/bash/scripts'), { recursive: true })
  writeFileSync(join(repo, `csi-spl-cnf/csi-spl/${env}.env.json`), JSON.stringify(e))
  writeFileSync(join(repo, 'csi-spl-orc/src/bash/scripts/render.sh'), readFileSync(RENDER, 'utf8'))
  const out = join(dir, 'firebase.json')
  const r = spawnSync('bash', [join(repo, 'csi-spl-orc/src/bash/scripts/render.sh')], { env: { ...process.env, ENV: env, OUT: out, PUBLIC_DIR: bundle(PAGE) }, encoding: 'utf8' })
  if (r.status !== 0) return { status: r.status, stderr: r.stderr }
  const h = JSON.parse(readFileSync(out, 'utf8')).hosting.headers.find((b) => b.source === '**').headers.find((x) => x.key === 'Content-Security-Policy')
  return { status: 0, policy: parse(h.value) }
}

const PAGE = [
  '<!DOCTYPE html><html><head>',
  `<style>${INLINE_CSS}</style>`,
  '<link rel="stylesheet" href="/_nuxt/entry.css">',
  '<script type="module" src="/_nuxt/entry.js" crossorigin></script>',
  '<script id="unhead:payload" type="application/json">{"title":"Spool"}</script>',
  `<script>${INLINE_JS}</script>`,
  '<script type="application/json" data-nuxt-data="nuxt-app">[{}]</script>',
  '</head><body><div id="__nuxt"></div></body></html>',
].join('')

for (const env of ['dev', 'prd']) {
  describe(`CSP (${env}): Hosting header rendered from the bundle`, () => {
    let p
    before(() => {
      p = hostingPolicy(env, bundle(PAGE, { 'login/index.html': PAGE }))
    })

    it("script-src is 'self' plus the hash of the one executable inline script, plus cnf's card SDK origins", () => {
      assert.equal(p.get('script-src'), [`'self'`, sha(INLINE_JS), ...card(env).script].join(' '))
    })

    it("frame-src is 'self' plus exactly cnf's card iframe origins (006 T021w)", () => {
      assert.equal(p.get('frame-src'), [`'self'`, ...card(env).frame].join(' '))
    })

    it("style-src is 'self' plus the hash of the inline <style> block", () => {
      assert.equal(p.get('style-src'), `'self' ${sha(INLINE_CSS)}`)
    })

    it("no 'unsafe-inline' / 'unsafe-eval' anywhere", () => {
      for (const [k, v] of p) assert.equal(/'unsafe-(inline|eval|hashes)'/.test(v), false, `${k}: ${v}`)
    })

    it('the locked-down directives', () => {
      assert.equal(p.get('default-src'), "'self'")
      assert.equal(p.get('frame-ancestors'), "'none'")
      assert.equal(p.get('base-uri'), "'self'")
      assert.equal(p.get('object-src'), "'none'")
      assert.equal(p.get('form-action'), "'self'")
    })

    it("connect-src: 'self' plus the cnf hub hosts, each over https and wss, and nothing else", () => {
      const e = cnf(env)
      const [self, ...all] = p.get('connect-src').split(' ')
      assert.equal(self, "'self'")
      // the card API origins (cnf env.payment.wui_csp.connect) come last, https only
      const cardConnect = card(env).connect
      assert.deepEqual(all.slice(all.length - cardConnect.length), cardConnect)
      const rest = all.slice(0, all.length - cardConnect.length)
      assert.equal(rest.length % 2, 0, rest.join(' '))
      const hosts = []
      for (let i = 0; i < rest.length; i += 2) {
        const [a, b] = [rest[i], rest[i + 1]]
        assert.match(a, /^https:\/\/[^/\s]+$/)
        assert.equal(b, a.replace(/^https:/, 'wss:'))
        hosts.push(a.slice('https://'.length))
      }
      const base = e.dns.BASE_DOMAIN
      for (const h of hosts) assert.ok(h === base || h.endsWith(`.${base}`), `${h} is outside ${base}`)
      // the api host of this env (env.dns.api_fqdn: sign-in and the session
      // probe go there cross-origin) and the tenant host(s)
      assert.ok(e.dns.api_fqdn, 'cnf env.dns.api_fqdn')
      assert.ok(hosts.includes(e.dns.api_fqdn), `api host ${e.dns.api_fqdn}`)
      for (const l of e.steps?.['031-gcp-hub-ingress']?.extra_host_labels ?? []) assert.ok(hosts.includes(`${l}.${base}`), `extra host ${l}.${base}`)
      const tenantHosts = (e.dns.mapped_tenants ?? []).map((t) => `${t}.${e.dns.fqdn}`)
      for (const t of tenantHosts) assert.ok(hosts.includes(t), `tenant host ${t}`)
      // exactly the named hosts; no *.<fqdn> fallback (tenant hosts
      // retired in spec 026, the WUI talks to the one api host)
      for (const h of hosts) assert.equal(h.includes('*'), false, `wildcard host ${h}`)
    })

    it("media-src is 'self' plus cnf's signed media host, and img-src 'self' data: plus the same (spec 190 C9)", () => {
      const m = mediaHost(env) ? [`https://${mediaHost(env)}`] : []
      assert.equal(p.get('media-src'), ["'self'", ...m].join(' '))
      assert.equal(p.get('img-src'), ["'self' data:", ...m].join(' '))
    })

    it('never a bare scheme (anti-exfiltration)', () => {
      for (const [k, v] of p) {
        for (const tok of v.split(' ')) {
          assert.equal(/^(\*|https?:|wss?:|blob:)$/.test(tok), false, `${k}: ${tok}`)
          if (tok === 'data:') assert.ok(['img-src', 'font-src'].includes(k), `${k}: data:`)
        }
      }
    })
  })
}

describe('CSP: the render refuses what a hash cannot allow (CONTROLS)', () => {
  it('no generated bundle -> refuses, never falls back to unsafe-inline', () => {
    const r = render('dev', scratch('csp-empty-'))
    assert.notEqual(r.status, 0)
    assert.match(r.stderr, /nuxt generate/)
  })

  it('an inline event handler -> refuses', () => {
    const r = render('dev', bundle(PAGE.replace('<div id="__nuxt">', '<div id="__nuxt" onclick="x()">')))
    assert.notEqual(r.status, 0)
    assert.match(r.stderr, /onclick=/)
  })

  it('a style="" attribute -> refuses', () => {
    const r = render('dev', bundle(PAGE.replace('<div id="__nuxt">', '<div id="__nuxt" style="color:red">')))
    assert.notEqual(r.status, 0)
    assert.match(r.stderr, /style=/)
  })

  it('a card origin that is not an absolute https origin -> refuses (no bare scheme, wildcard or path)', () => {
    for (const bad of ['https:', '*', 'http://cards.example.com', 'https://*', 'https://cards.example.com/v3', "'unsafe-inline'"]) {
      const dir = scratch('csp-cnf-')
      const e = JSON.parse(readFileSync(join(REPO, 'csi-spl-cnf/csi-spl/dev.env.json'), 'utf8'))
      e.env.payment = { ...(e.env.payment || {}), wui_csp: { script: [bad], frame: [], connect: [] } }
      const repo = join(dir, 'r')
      mkdirSync(join(repo, 'csi-spl-cnf/csi-spl'), { recursive: true })
      mkdirSync(join(repo, 'csi-spl-orc/src/bash/scripts'), { recursive: true })
      writeFileSync(join(repo, 'csi-spl-cnf/csi-spl/dev.env.json'), JSON.stringify(e))
      writeFileSync(join(repo, 'csi-spl-orc/src/bash/scripts/render.sh'), readFileSync(RENDER, 'utf8'))
      const out = join(dir, 'firebase.json')
      const r = spawnSync('bash', [join(repo, 'csi-spl-orc/src/bash/scripts/render.sh')], { env: { ...process.env, ENV: 'dev', OUT: out, PUBLIC_DIR: bundle(PAGE) }, encoding: 'utf8' })
      assert.notEqual(r.status, 0, bad)
      assert.match(r.stderr, /wui_csp/, bad)
    }
  })

  it('the cnf media host goes into media-src and img-src over https (spec 190 C9, row W2)', () => {
    const r = renderWithMediaHost('dev', 'media.example.com')
    assert.equal(r.status, 0, r.stderr)
    assert.equal(r.policy.get('media-src'), "'self' https://media.example.com")
    assert.equal(r.policy.get('img-src'), "'self' data: https://media.example.com")
    assert.equal(r.policy.get('connect-src').includes('media.example.com'), false, 'the WUI never fetch()es the store (C9)')
  })

  it('CONTROL: without a cnf media host, media-src is only self', () => {
    const r = renderWithMediaHost('prd', '')
    assert.equal(r.status, 0, r.stderr)
    assert.equal(r.policy.get('media-src'), "'self'")
    assert.equal(r.policy.get('img-src'), "'self' data:")
  })

  it('a media host that is not a bare host -> refuses (no scheme, port, path or wildcard)', () => {
    for (const bad of ['https://media.example.com', '*.example.com', 'media.example.com/b', 'media.example.com:443', 'localhost', "'unsafe-inline'"]) {
      const r = renderWithMediaHost('dev', bad)
      assert.notEqual(r.status, 0, bad)
      assert.match(r.stderr, /signed_url_host/, bad)
    }
  })

  it('CONTROL: without card origins in cnf, script/frame/connect carry no vendor origin', () => {
    const dir = scratch('csp-nocard-')
    const e = JSON.parse(readFileSync(join(REPO, 'csi-spl-cnf/csi-spl/prd.env.json'), 'utf8'))
    e.env.payment = { ...(e.env.payment || {}), wui_csp: { script: [], frame: [], connect: [] } }
    const repo = join(dir, 'r')
    mkdirSync(join(repo, 'csi-spl-cnf/csi-spl'), { recursive: true })
    mkdirSync(join(repo, 'csi-spl-orc/src/bash/scripts'), { recursive: true })
    writeFileSync(join(repo, 'csi-spl-cnf/csi-spl/prd.env.json'), JSON.stringify(e))
    writeFileSync(join(repo, 'csi-spl-orc/src/bash/scripts/render.sh'), readFileSync(RENDER, 'utf8'))
    const out = join(dir, 'firebase.json')
    const r = spawnSync('bash', [join(repo, 'csi-spl-orc/src/bash/scripts/render.sh')], { env: { ...process.env, ENV: 'prd', OUT: out, PUBLIC_DIR: bundle(PAGE) }, encoding: 'utf8' })
    assert.equal(r.status, 0, r.stderr)
    const h = JSON.parse(readFileSync(out, 'utf8')).hosting.headers.find((b) => b.source === '**').headers.find((x) => x.key === 'Content-Security-Policy')
    const p = parse(h.value)
    assert.equal(p.get('frame-src'), "'self'")
    assert.equal(p.get('script-src'), `'self' ${sha(INLINE_JS)}`)
    for (const o of card('prd').connect) assert.equal(p.get('connect-src').includes(o), false, o)
  })

  it('a changed inline script changes the hash (it is taken from the build, not written down)', () => {
    const a = hostingPolicy('dev', bundle(PAGE)).get('script-src')
    const b = hostingPolicy('dev', bundle(PAGE.replace(INLINE_JS, `${INLINE_JS};1`))).get('script-src')
    assert.notEqual(a, b)
  })

  // SPL-5070: Nuxt 4 (vite 8) writes <script type="importmap"> mapping #entry
  // into every page. Chrome applies script-src to an inline import map, so an
  // unhashed one is blocked and the app never boots under the Hosting CSP.
  it('a Nuxt 4 import map is hashed like an executable inline script', () => {
    const MAP = '{"imports":{"#entry":"/_nuxt/entry.js"}}'
    const page = PAGE.replace('<script type="module"', `<script type="importmap">${MAP}</script><script type="module"`)
    const s = hostingPolicy('dev', bundle(page)).get('script-src').split(' ')
    assert.ok(s.includes(sha(MAP)), 'import map hash in script-src')
    assert.ok(s.includes(sha(INLINE_JS)), 'config script hash still there')
  })
})

describe('CSP: nuxt.config CSP_PROD (nuxt preview) matches the Hosting policy', () => {
  it('same directive set', () => {
    const h = hostingPolicy('dev', bundle(PAGE))
    assert.deepEqual([...nuxtProdPolicy().keys()].sort(), [...h.keys()].sort())
  })

  it('same value for every directive except the hashed ones and connect-src', () => {
    const a = nuxtProdPolicy()
    for (const [k, v] of hostingPolicy('dev', bundle(PAGE))) {
      if (['script-src', 'style-src', 'connect-src', 'frame-src', 'img-src', 'media-src'].includes(k)) continue
      assert.equal(a.get(k), v, k)
    }
  })

  it("preview: 'self' 'unsafe-inline' for script/style (no render step to hash), hub origin from NUXT_PUBLIC_API_BASE", () => {
    const a = nuxtProdPolicy()
    assert.equal(a.get('script-src'), "'self' 'unsafe-inline'")
    assert.equal(a.get('style-src'), "'self' 'unsafe-inline'")
    assert.ok(a.get('connect-src').startsWith("'self'"))
    assert.ok(a.get('connect-src').includes('${HUB_SOURCES}'))
    // preview has no card rail: frame-src is 'self' only
    assert.equal(a.get('frame-src'), "'self'")
  })

  it("preview: media-src 'self' and img-src 'self' data:, each plus the signed media host from MEDIA_SIGNED_URL_HOST (spec 190 C9)", () => {
    const a = nuxtProdPolicy()
    assert.equal(a.get('media-src'), "'self' ${MEDIA_SOURCES}")
    assert.equal(a.get('img-src'), "'self' data: ${MEDIA_SOURCES}")
  })
})

// SPL-7596 (spec 190 section 10): the Graphviz worker compiles WebAssembly,
// which needs 'wasm-unsafe-eval'. Only the worker's own script carries it
// (dispatch c-003, msg eeffb898): the pages' policy stays as it was.
for (const env of ['dev', 'prd']) {
  describe(`CSP (${env}): only the Graphviz worker may compile WebAssembly`, () => {
    let doc
    before(() => {
      const r = render(env, bundle(PAGE))
      assert.equal(r.status, 0, r.stderr)
      doc = JSON.parse(readFileSync(r.out, 'utf8'))
    })
    const cspOf = (b) => b.headers.find((x) => x.key === 'Content-Security-Policy')?.value

    it("the pages' policy names no wasm-unsafe-eval and no unsafe-eval", () => {
      const page = cspOf(doc.hosting.headers.find((b) => b.source === '**'))
      assert.doesNotMatch(page, /wasm-unsafe-eval|'unsafe-eval'/)
    })

    it("the worker's script, and only it, gets script-src 'self' 'wasm-unsafe-eval' and nothing else", () => {
      const rules = doc.hosting.headers.filter((b) => /wasm-unsafe-eval/.test(cspOf(b) ?? ''))
      assert.deepEqual(rules.map((b) => b.source), ['/_nuxt/graphviz-worker-*.js'])
      const p = parse(cspOf(rules[0]))
      assert.deepEqual([...p.entries()], [['default-src', "'none'"], ['script-src', "'self' 'wasm-unsafe-eval'"]])
    })

    it('the worker rule comes after `**`, so its policy replaces that one for the worker', () => {
      const at = (src) => doc.hosting.headers.findIndex((b) => b.source === src)
      assert.ok(at('/_nuxt/graphviz-worker-*.js') > at('**'))
    })

    /* SPL-7596 R7 W1: a prefixed path is not under /_nuxt/, so the `**` rewrite answers it
       with the HTML shell; that shell must keep the page policy, not the worker's */
    it('the worker rule is anchored at /_nuxt/: no `**/` prefix, so /foo/_nuxt/graphviz-worker-x.js keeps the page policy', () => {
      const rules = doc.hosting.headers.filter((b) => /wasm-unsafe-eval/.test(cspOf(b) ?? ''))
      for (const r of rules) assert.ok(r.source.startsWith('/_nuxt/'), r.source)
      assert.ok(doc.hosting.rewrites.some((r) => r.source === '/_nuxt/**'), 'the /_nuxt/** rewrite answers a missing worker')
    })
  })
}

// Spec 190 row E1, the red control (owner HUM-10, t1 bc3df46d, msg 653f9c91,
// Q2 B: "A short-lived signed URL (5 min) issued after the doc check", Q6 A:
// "Access follows the doc at every fetch"). The access scenario of
// lib/doc-media-access.mjs runs here against a mock hub on a fake clock, the
// same scenario the dev proof (workspace-doc-media-access-live.proof.mjs)
// runs against the real hub and bucket:
//
//   A. the mock's issue route asks the doc check on every call (C1): every
//      step of the scenario passes; the lock flips the issue from 200 to 404
//      within one request, the URL already out answers 403 past its 300 s;
//   B. RED CONTROL: the same scenario against an issue route WITHOUT the
//      check must FAIL, at the 404 step. This file passes only when it does.
//
// The mock signs as the hub's DirSigner does (HMAC over the key, the expiry
// and both response overrides; 403 past the expiry; Range 206). No browser.
//
//   node tests/e2e/workspace-doc-media-access.test.mjs
import { createHmac } from 'node:crypto'
import { createServer } from 'node:http'
import { accessScenario, EXPIRED_DIR, TTL_S } from './lib/doc-media-access.mjs'
import { CLIP } from './lib/media-clip.mjs'

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}

const SECRET = 'e1-e2e-dir-signer'
const DOC = 'd0c00000-0000-4000-8000-0000000000e1'
const NAME = `${'e'.repeat(64)}.webm`
const sig = (key, exp, rt, rd) => createHmac('sha256', SECRET).update([key, exp, rt, rd].join('\n')).digest('hex')

/** one mock hub: the doc, its one indexed file, the lock, a skewable clock; door=false drops the doc check */
async function mockHub({ door }) {
  let skew = 0
  const now = () => Date.now() + skew
  const docs = { [DOC]: { lockedTo: '', media: { [NAME]: { bytes: CLIP, type: 'video/webm' } } } }
  const json = (res, status, body) => { res.writeHead(status, { 'content-type': 'application/json', 'cache-control': 'no-store' }); res.end(JSON.stringify(body)) }
  const notFound = (res) => json(res, 404, { error: 'not_found', message: 'no such document or file' })
  const srv = createServer((req, res) => {
    const u = new URL(req.url, 'http://x')
    const who = req.headers['x-who'] || ''
    let m = /^\/v1\/workspace\/doctree\/([^/]+)\/media\/([^/]+)\/url$/.exec(u.pathname)
    if (m && req.method === 'POST') {
      const d = docs[m[1]]
      if (!d || (door && d.lockedTo && d.lockedTo !== who)) return notFound(res)
      const f = d.media[m[2]]
      if (!f) return notFound(res)
      const exp = String(Math.floor(now() / 1000) + TTL_S)
      const key = `qto-media/${m[1]}/${m[2]}`
      const q = new URLSearchParams({ 'X-Exp': exp, 'response-content-type': f.type, 'response-content-disposition': 'inline' })
      q.set('X-Sig', sig(key, exp, f.type, 'inline'))
      return json(res, 200, { url: `${base}/signed/${key}?${q}`, expires_at: new Date(Number(exp) * 1000).toISOString().replace(/\.\d{3}Z$/, 'Z') })
    }
    m = /^\/v1\/workspace\/doctree\/([^/]+)\/lock$/.exec(u.pathname)
    if (m && req.method === 'PUT') {
      const d = docs[m[1]]
      if (!d || (d.lockedTo && d.lockedTo !== who)) return notFound(res)
      let raw = ''
      req.on('data', (c) => { raw += c })
      req.on('end', () => { d.lockedTo = JSON.parse(raw || '{}').restricted ? who : ''; json(res, 200, { rev: 2, restricted: Boolean(d.lockedTo) }) })
      return
    }
    m = /^\/signed\/(qto-media\/([^/]+)\/([^/]+))$/.exec(u.pathname)
    if (m && req.method === 'GET') {
      const exp = u.searchParams.get('X-Exp') || ''
      const rt = u.searchParams.get('response-content-type') || ''
      const rd = u.searchParams.get('response-content-disposition') || ''
      const f = docs[m[2]]?.media[m[3]]
      if (!f || u.searchParams.get('X-Sig') !== sig(m[1], exp, rt, rd) || Number(exp) * 1000 <= now()) {
        res.writeHead(403, { 'content-type': 'text/plain' })
        return res.end('signature does not match or has expired')
      }
      const r = /^bytes=(\d+)-(\d+)$/.exec(req.headers.range || '')
      if (!r) { res.writeHead(200, { 'content-type': rt, 'content-length': f.bytes.length }); return res.end(f.bytes) }
      const a = Number(r[1]), b = Math.min(Number(r[2]), f.bytes.length - 1)
      res.writeHead(206, { 'content-type': rt, 'content-range': `bytes ${a}-${b}/${f.bytes.length}`, 'content-length': b - a + 1 })
      return res.end(f.bytes.subarray(a, b + 1))
    }
    notFound(res)
  })
  await new Promise((resolve) => srv.listen(0, '127.0.0.1', resolve))
  const base = `http://127.0.0.1:${srv.address().port}`
  const as = (who) => ({
    issue: async (doc, name) => {
      const r = await fetch(`${base}/v1/workspace/doctree/${doc}/media/${name}/url`, { method: 'POST', headers: { 'x-who': who } })
      return { status: r.status, body: await r.json().catch(() => ({})) }
    },
    lock: async (doc, restricted) => {
      const r = await fetch(`${base}/v1/workspace/doctree/${doc}/lock`, { method: 'PUT', headers: { 'x-who': who, 'content-type': 'application/json' }, body: JSON.stringify({ restricted, rev: 1 }) })
      return { status: r.status, body: await r.json().catch(() => ({})) }
    },
  })
  const fetchSigned = async (url) => {
    const r = await fetch(url, { headers: { range: 'bytes=0-15' } })
    const buf = Buffer.from(await r.arrayBuffer())
    return { status: r.status, bytes: buf.length, text: r.ok ? '' : buf.toString('utf8') }
  }
  /* the fake clock: jump the store's clock past the moment, no wall-clock wait */
  const waitPast = async (ms) => { if (now() <= ms) skew += ms - now() + 1 }
  return { owner: as('owner-human'), reader: as('reader-human'), fetchSigned, waitPast, now, close: () => srv.close() }
}

/** the scenario on one hub; its steps in their own list */
async function run(door) {
  const hub = await mockHub({ door })
  const steps = []
  try {
    await accessScenario({ ...hub, doc: DOC, name: NAME, expired: EXPIRED_DIR, ok: (name, pass, ev) => steps.push({ name, pass, ev }) })
  } finally { hub.close() }
  return steps
}

console.log('A. the issue route asks the doc check on every call')
const withDoor = await run(true)
for (const s of withDoor) ok(s.name, s.pass, s.ev)
ok('every step of the scenario passed with the check', withDoor.length >= 9 && withDoor.every((s) => s.pass), { steps: withDoor.length })

console.log('B. RED CONTROL: the same scenario against an issue route without the check')
const noDoor = await run(false)
for (const s of noDoor) console.log(`  ${s.pass ? 'ok  ' : 'red '} ${s.name} ${JSON.stringify(s.ev)}`)
const red = noDoor.find((s) => !s.pass)
ok('RED CONTROL: without the check the scenario FAILS, first at the 404 step after the lock',
  Boolean(red) && /next issue after the lock answers 404/.test(red.name), { first_red: red?.name, ev: red?.ev })

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `workspace-doc-media-access: ${failed} FAILED` : `workspace-doc-media-access: all ${results.length} passed`)
process.exit(failed ? 1 : 0)

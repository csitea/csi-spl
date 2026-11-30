// The access scenario of spec 190 row E1 (section 4, C1, C5, C8), shared by
// the dev proof (workspace-doc-media-access-live.proof.mjs, a real hub and a
// real bucket) and its mock-hub twin (workspace-doc-media-access.test.mjs,
// which also runs the red control: the same scenario against an issue route
// without the doc check must FAIL).
//
// A document holds one media file. A second reader is issued a signed URL
// (200) and reads the bytes with it; the owner locks the document to
// themselves; the reader's very next issue answers 404 not_found, while the
// URL already out keeps working until its own expiry and is refused after it.
//
// The caller hands in the two readers and the store, so the scenario never
// knows which hub it runs on:
//   owner.issue(doc, name), reader.issue(doc, name) -> { status, body }
//   owner.lock(doc, restricted)                      -> { status, body }
//   fetchSigned(url)  -> { status, bytes, text }: one GET, no session, Range 0-15
//   waitPast(ms)      -> resolves once the store's clock is past ms (epoch)
//   now()             -> the store's clock, epoch ms
//   expired           -> the store's answer to a URL past its expiry:
//                        { status, code? } (code: a substring of the body)
//   ok(name, pass, ev) records one step
// Returns { url, expiresAt } of the reader's URL (never printed in full).

export const TTL_S = 300
/* a store's answer to a signed URL past its expiry. C8 says 403; the hub's
   DirSigner answers that. GCS answers 400 with <Code>ExpiredToken</Code>
   (measured on dev 2026-11-30, n=1, this proof). */
export const EXPIRED_DIR = { status: 403 }
export const EXPIRED_GCS = { status: 400, code: '<Code>ExpiredToken</Code>' }

/** the URL with its query cut, for evidence lines: a signed URL is a bearer link */
export const bare = (u) => String(u || '').split('?')[0]

export async function accessScenario({ owner, reader, doc, name, fetchSigned, waitPast, now, expired, ok }) {
  /* 1. before the lock: the second reader is issued a URL, 300 s */
  const first = await reader.issue(doc, name)
  const url = first.body?.url || ''
  const expiresAt = Date.parse(first.body?.expires_at || '')
  const ttl = Math.round((expiresAt - now()) / 1000)
  ok('before the lock the second reader is issued a URL (200 {url, expires_at})',
    first.status === 200 && Boolean(url), { status: first.status, url: bare(url), expires_at: first.body?.expires_at })
  ok('the URL lives 300 s (expires_at - now within 5 s of 300)', Math.abs(ttl - TTL_S) <= 5, { ttl })
  if (first.status !== 200 || !url) return { url, expiresAt }

  const read1 = await fetchSigned(url)
  ok('the URL reads the bytes with no session (200 or 206)', read1.status === 200 || read1.status === 206,
    { status: read1.status, bytes: read1.bytes })

  /* 2. the owner locks the document to themselves */
  const lock = await owner.lock(doc, true)
  ok('the owner locks the document (200)', lock.status === 200, { status: lock.status, body: lock.body })

  /* 3. the very next issue for the second reader is 404, the same body as an unknown file */
  const after = await reader.issue(doc, name)
  ok('the next issue after the lock answers 404 not_found (within one request)',
    after.status === 404 && after.body?.error === 'not_found', { status: after.status, error: after.body?.error, url: bare(after.body?.url) })
  const ghost = await reader.issue(doc, '0'.repeat(64) + '.webm')
  ok('"locked" and "no such file" read the same (C1: one 404 body)',
    ghost.status === 404 && ghost.body?.error === after.body?.error, { status: ghost.status, error: ghost.body?.error })

  /* 4. the owner still reads it: the lock narrowed who, it removed nothing */
  const mine = await owner.issue(doc, name)
  ok('the owner is still issued a URL (200)', mine.status === 200 && Boolean(mine.body?.url), { status: mine.status })

  /* 5. the URL already out works until its own expiry (section 4: a bearer link), then stops */
  const read2 = await fetchSigned(url)
  ok('the URL issued before the lock still reads before its expiry (200 or 206)',
    (read2.status === 200 || read2.status === 206) && now() < expiresAt, { status: read2.status, left_s: Math.round((expiresAt - now()) / 1000) })
  await waitPast(expiresAt + 2000)
  const read3 = await fetchSigned(url)
  ok(`the URL issued before the lock is refused once its 300 s are over (${expired.status}${expired.code ? ' ' + expired.code : ''})`,
    read3.status === expired.status && (!expired.code || String(read3.text || '').includes(expired.code)), { status: read3.status, past_s: Math.round((now() - expiresAt) / 1000), text: String(read3.text || '').slice(0, 160) })
  return { url, expiresAt }
}

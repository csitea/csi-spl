/**
 * CLE-77795: a file upload (POST /v1/files) must never fail with 401 while the
 * member session is valid.
 *
 * The upload carries a short-lived Bearer "upload token" minted on the live
 * WebSocket and kept in the hub's PER-PROCESS memory (max-instances=1, OQ-05).
 * A hub redeploy — or a Cloud Run instance recycle — starts a new process with
 * an EMPTY token map, while this tab's socket may still sit on the drained
 * revision (it keeps ponging, so the token looks fresh to us). The POST then
 * lands on the live revision, which never minted that token, and is refused
 * 401 'door' before the body is even read. That is why the SAME file uploaded
 * fine on a later manual retry: by then the socket had redialled.
 *
 * The fix mirrors the box client's session probe (redeploy_test.go): on a 401
 * 'door', redial onto the live revision, re-mint the token, and retry ONCE. A
 * second 'door' means the session itself is gone → a "session expired" prompt.
 *
 * SPL-2285: a hub the upload cannot reach (socket down for a few seconds, no
 * connection, no answer) is 'hub_down', which the composer names with a Retry.
 * SPL-10293 (before it SPL-5755): a 'hub_down' is a drop until proven longer:
 * the upload waits for the connection and goes once more before it is shown.
 */

/** The hub's 401 for a bad/missing/expired upload token (rest.go tokenTenant). */
export function isUploadDoor(err) {
  const e = err || {}
  return e.status === 401 && e.token === 'door'
}

/** The rejection a truly-expired session earns; carries a token like the others. */
export function sessionExpiredError() {
  return Object.assign(new Error('session expired'), { status: 401, token: 'session_expired' })
}

/**
 * Upload one File/Blob, transparently refreshing the token and retrying once on
 * a 401 'door'. `api` is the spool client (uploadFile), `live` the live
 * composable (freshUploadToken(force)). `onWait` is called when the upload has
 * to wait for the connection; the other options are connectionReturns's.
 * @template T
 * @param {{ onWait?: () => void, ask?: () => Promise<unknown>, waitMs?: number, stepMs?: number }} [o]
 * @returns {Promise<T>}
 */
export async function uploadWithFreshToken(api, live, file, o = {}) {
  /* SPL-2285: the retry, the socket wait and 'hub_down' load with the upload, never with `/` (ci_home_gzip_kb) */
  const up = await import('./upload-fail.mjs')
  if (up.linkDown(live)) o.onWait?.()
  try {
    return await up.uploadWithLink(api, live, file)
  } catch (e) {
    if (/** @type {{ token?: unknown } | null | undefined} */ (e)?.token !== 'hub_down') throw e
  }
  /* SPL-10293: the same bytes once more when the connection is back. The hub
     names a file by its sha256, so a first copy that did land is not kept twice */
  o.onWait?.()
  await up.connectionReturns(live, o)
  return up.uploadWithLink(api, live, file)
}

/*
 * Spec 212 row M4 part (b), SPL-9441: the issue window's Discussion tab reads
 * GET /v1/issues/{ref}/comments, the issue's own comments merged with every
 * readable message tagged with its key. A mirrored message stays a message of
 * its own topic: the card is read-only here and names its source.
 */

/** Each msg_id once, the first row kept (a native comment wins over its mirror). */
export function dedupeByMsgId(rows) {
  const seen = new Set()
  const out = []
  for (const m of rows || []) {
    const id = String((m && m.msg_id) || '')
    if (!id || seen.has(id)) continue
    seen.add(id)
    out.push(m)
  }
  return out
}

const MIRROR_FIELDS = ['source_task_id', 'source_topic_title', 'source_channel']

/** The hub's mirror fields of one feed row, which the view envelope does not carry. */
export function mirrorFields(raw) {
  const m = raw || {}
  if (m.mirrored !== true) return {}
  const out = { mirrored: true }
  for (const f of MIRROR_FIELDS) out[f] = String(m[f] || '')
  return out
}

/** The body names `key` as a whole key: SPL-1 is not in SPL-12 or XSPL-1. */
export function mentionsIssueKey(body, key) {
  const k = String(key || '')
  if (!k) return false
  const esc = k.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
  return new RegExp(`(^|[^A-Za-z0-9_-])${esc}(?![0-9A-Za-z_])`).test(String(body || ''))
}

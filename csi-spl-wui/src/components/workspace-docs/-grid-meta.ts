/* SPL-7512: the Qto grid's Meta column, read and edited as text. The cell
   shows the item's own attrs as "key: value" lines (an empty value left out);
   an edit of that text becomes one attrs edit (editDocAttrs) that sets the
   changed keys and drops the removed ones. A key whose line is unchanged
   keeps its stored value as it is (a code block's multi-line src, a
   numbered: false), so editing one line never rewrites another. */

/** one attrs value as its one-line cell text */
function valueText(v: unknown): string {
  return (typeof v === 'string' ? v : JSON.stringify(v) ?? String(v)).replace(/\s+/g, ' ').trim()
}

const shown = (v: unknown) => v !== null && v !== undefined && v !== ''

/** the item's own attrs, one "key: value" line each; an empty value is left out */
export function metaText(attrs: Record<string, unknown> | null | undefined): string {
  return Object.entries(attrs ?? {})
    .filter(([, v]) => shown(v))
    .map(([k, v]) => `${k}: ${valueText(v)}`)
    .join('\n')
}

/** the cell text as key -> value: "key: value" or "key:value" per line, split
    on the first colon, both sides trimmed; a later line wins over an earlier
    one; a blank line, one with no key before a colon, and a "__proto__" key
    (an attrs object cannot hold it as its own key) are skipped */
export function parseMeta(text: string): Map<string, string> {
  const out = new Map<string, string>()
  for (const line of text.split('\n')) {
    const at = line.indexOf(':')
    const key = (at < 0 ? line : line.slice(0, at)).trim()
    if (!key || key === '__proto__') continue
    out.set(key, at < 0 ? '' : line.slice(at + 1).trim())
  }
  return out
}

/** the attrs edit the new cell text asks for, as editDocAttrs takes it: a
    changed or new key = its text, a shown key no longer there or left with
    no value = '' (dropped); unchanged and hidden keys are not named */
export function metaEdits(attrs: Record<string, unknown> | null | undefined, text: string): Record<string, string> {
  const before = attrs ?? {}
  const after = parseMeta(text)
  const set: Record<string, string> = {}
  for (const [k, v] of Object.entries(before)) {
    if (shown(v) && !after.has(k)) set[k] = ''
  }
  for (const [k, v] of after) {
    // own keys only: a typed "constructor" or "toString" must not read Object.prototype
    const old = Object.prototype.hasOwnProperty.call(before, k) ? before[k] : undefined
    if (shown(old) && valueText(old) === v) continue
    if (!shown(old) && v === '') continue
    set[k] = v
  }
  return set
}

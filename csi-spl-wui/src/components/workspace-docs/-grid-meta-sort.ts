/* SPL-7584 (owner HUM-10, csitea #laskut a221b6c4, msg 47b589aa): the Qto
   grid sorts by one Meta key. The hub's grid read returns the whole document
   in one answer (no paging, 413 above its item cap), so the grid sorts its
   rows here: a value that reads as a number ("sum: 1 441,41") sorts as that
   number, any other value as text (locale compare), numbers before text.
   Rows without the key sort last in either direction; ties keep the order
   the rows came in (document order). */

/* the spaces a thousands group may be written with: space, no-break space,
   thin space, narrow no-break space */
const GROUP = /[    ]/g
/* an optional sign, digits written plain or in groups of three, then one
   decimal comma or point and its digits */
const NUMBER = /^[+\-−]?(\d+|\d{1,3}(?: \d{3})+)(?:[.,](\d+))?$/

/** the meta value as a number: "1 441,41" = 1441.41, "-3.5" = -3.5; NaN
    when it is not one ("12abc", "1,2,3", "1 2", "") */
export function metaNumber(value: string): number {
  const v = value.trim().replace(GROUP, ' ')
  const m = NUMBER.exec(v)
  if (!m) return NaN
  const sign = /^[\-−]/.test(v) ? -1 : 1
  return sign * Number(`${m[1].replace(/ /g, '')}.${m[2] ?? '0'}`)
}

type Attrs = Record<string, unknown> | null | undefined

/** the key's value as the Meta cell shows it; '' when the row has none */
function valueOf(attrs: Attrs, key: string): string {
  if (!attrs || !Object.prototype.hasOwnProperty.call(attrs, key)) return ''
  const v = attrs[key]
  if (v === null || v === undefined) return ''
  return (typeof v === 'string' ? v : JSON.stringify(v) ?? String(v)).trim()
}

/** the Meta keys the rows hold a value for, sorted as text */
export function metaKeys(rows: { attrs?: Attrs }[]): string[] {
  const keys = new Set<string>()
  for (const r of rows) {
    for (const k of Object.keys(r.attrs ?? {})) if (valueOf(r.attrs, k)) keys.add(k)
  }
  return [...keys].sort((a, b) => a.localeCompare(b))
}

/** the rows sorted by one Meta key (a new array): numbers by value, then
    text by locale compare, desc reverses both; rows without the key last */
export function sortByMeta<T extends { attrs?: Attrs }>(rows: T[], key: string, desc: boolean): T[] {
  const keyed = rows.map((r, i) => {
    const text = valueOf(r.attrs, key)
    return { r, i, text, num: metaNumber(text) }
  })
  const dir = desc ? -1 : 1
  keyed.sort((a, b) => {
    if (!a.text || !b.text) return (a.text ? 0 : 1) - (b.text ? 0 : 1) || a.i - b.i
    const an = !Number.isNaN(a.num)
    const bn = !Number.isNaN(b.num)
    let c: number
    if (an && bn) c = a.num - b.num
    else if (an !== bn) c = an ? -1 : 1
    else c = a.text.localeCompare(b.text, undefined, { sensitivity: 'base', numeric: true })
    return c * dir || a.i - b.i
  })
  return keyed.map((x) => x.r)
}

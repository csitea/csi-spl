import { LANGUAGES, type Code } from './languages'

/** The From and To languages, kept in the browser as `bg>nl` (spec 213 section 3). */
export type Pair = [Code, Code]
const KEY = 'polyglot-pair'
const isCode = (c: string): c is Code => LANGUAGES.some(l => l.code === c)

export function parsePair(raw: string | null): Pair {
  const [from = '', to = '', ...rest] = (raw ?? '').split('>')
  return isCode(from) && isCode(to) && !rest.length ? [from, to] : ['en', 'nl']
}

// Storage can be blocked by the browser: the page then works, it only forgets.
export function loadPair(): Pair {
  try { return parsePair(localStorage.getItem(KEY)) } catch { return parsePair(null) }
}
export function savePair(pair: Pair): void {
  try { localStorage.setItem(KEY, pair.join('>')) } catch { /* forgotten, see above */ }
}

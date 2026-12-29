// Copy of csi-spl-wui/src/utils/localeSearch.ts, cut to the app's languages (spec 213 D3).
import { LANGUAGES, type Language } from './languages'

const fold = (s: string) => s.normalize('NFD').replace(/\p{Mn}/gu, '').toLowerCase().trim()

/** What was typed, without the current language that the field still shows, and without flags. */
export function typedQuery(raw: string, shown: string): string {
  return (shown ? raw.split(shown).join('') : raw).replace(/[\u{1F1E6}-\u{1F1FF}]/gu, '').trim()
}

/** Matches the own name, the English name, the code and the region; under 2 characters: all. */
export function findLanguages(query: string): readonly Language[] {
  const q = fold(query)
  if (q.length < 2) return LANGUAGES
  return LANGUAGES.filter(l => [l.name, l.english, l.code, l.iso].some(term => fold(term).includes(q)))
}

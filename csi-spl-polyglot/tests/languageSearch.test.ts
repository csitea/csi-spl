// @vitest-environment node
import { expect, test } from 'vitest'
import { LANGUAGES } from '../src/languages'
import { findLanguages, typedQuery } from '../src/languageSearch'

test.each([['dutch', 'nl'], ['Neder', 'nl'], ['бълг', 'bg'], ['se', 'sv'], ['русскии', 'ru']])('%s finds %s', (q, code) =>
  expect(findLanguages(q).map(l => l.code)).toEqual([code]))
test('typing after the shown name still searches', () => expect(typedQuery('🇫🇮 Suomieng', '🇫🇮 Suomi')).toBe('eng'))
test('under 2 characters all are listed; nonsense finds none', () => {
  expect(findLanguages('d')).toEqual(LANGUAGES)
  expect(findLanguages('xyz')).toEqual([])
})

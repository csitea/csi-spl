// SPL-2466 row 04 (md-tables panel plan v1.0, section 3.2): the sort helper
// for a table in a post reads numbers with units, dates and clock times,
// collates text, keeps empty cells last in both directions and keeps the
// author's order on ties.
//
// Red control: sortOrder as a plain localeCompare sort (no kinds, no empty
// rule) fails 6 checks: value, units, descending, empty cells, collation and
// descending ties (measured on 7acf41189, n=1).
//
// SPL-8062: a decimal comma is a number too. Red control: on 8cec2358e1 the
// decimal comma cases fail, the '.' column passes.
//
// Run: node tests/unit/table-sort.test.mjs
import { importTs } from './lib/load-ts.mjs'
import { amountColumn } from './lib/amount-column.mjs'

const { cellText, columnKind, isEmptyCell, parseCell, sortOrder } = await importTs('src/utils/table-sort.ts')

let failed = 0
const ok = (name, cond, why = '') => {
  if (cond) console.log(`  OK   ${name}`)
  else { failed++; console.log(`  FAIL ${name} ${why}`) }
}
const eq = (name, got, want) => ok(name, JSON.stringify(got) === JSON.stringify(want), `got ${JSON.stringify(got)} want ${JSON.stringify(want)}`)
const sorted = (texts, dir = 'ascending', locale = 'en') => sortOrder(texts, dir, locale).map((i) => texts[i])

// ---- parseCell --------------------------------------------------------------
eq('a negative number with a unit', parseCell('-28 dBFS'), { kind: 'num', v: -28 })
eq('a unicode minus', parseCell('−3.5'), { kind: 'num', v: -3.5 })
eq('a percentage', parseCell('74%'), { kind: 'num', v: 74 })
eq('thousands separators', parseCell('1,234,567'), { kind: 'num', v: 1234567 })
eq('a currency prefix', parseCell('€12.50'), { kind: 'num', v: 12.5 })
eq('a currency suffix', parseCell('40 EUR'), { kind: 'num', v: 40 })
eq('a size scales to bytes', parseCell('1.2 MB'), { kind: 'num', v: 1.2e6 })
eq('a duration scales to seconds', parseCell('250 ms'), { kind: 'num', v: 0.25 })
eq('a leading decimal point', parseCell('.5'), { kind: 'num', v: 0.5 })
eq('an ISO date', parseCell('2026-11-11'), { kind: 'date', v: Date.UTC(2026, 10, 11) })
eq('an ISO date-time in UTC', parseCell('2026-11-11T08:59:30Z'), { kind: 'date', v: Date.UTC(2026, 10, 11, 8, 59, 30) })
eq('an ISO date-time with an offset', parseCell('2026-11-11 10:59+02:00'), { kind: 'date', v: Date.UTC(2026, 10, 11, 8, 59) })
eq('a short UTC time', parseCell('17:05Z'), { kind: 'clock', v: 17 * 3600 + 5 * 60 })
eq('a time with seconds', parseCell('09:00:30'), { kind: 'clock', v: 9 * 3600 + 30 })
// a decimal comma (SPL-8062)
eq('a decimal comma, a unicode minus, a space group', parseCell('−5 321,47'), { kind: 'num', v: -5321.47 })
eq('the same with a decimal point', parseCell('−5 321.47'), { kind: 'num', v: -5321.47 })
for (const [name, sp] of [['no-break', '\u00a0'], ['narrow no-break', '\u202f'], ['thin', '\u2009']]) {
  eq(`a ${name} space group`, parseCell(`−5${sp}321,47`), { kind: 'num', v: -5321.47 })
}
eq('a plus sign', parseCell('+21,84'), { kind: 'num', v: 21.84 })
eq('a decimal comma and a currency', parseCell('16,99 €'), { kind: 'num', v: 16.99 })
eq('a decimal comma and a size', parseCell('1,5 MB'), { kind: 'num', v: 1.5e6 })
eq('point groups with a decimal comma', parseCell('1.234.567,89'), { kind: 'num', v: 1234567.89 })
eq('comma groups with a decimal point', parseCell('1,234,567.89'), { kind: 'num', v: 1234567.89 })
eq('three decimals after a space group', parseCell('1 234,567'), { kind: 'num', v: 1234.567 })
eq('a zero never leads a thousands group', parseCell('0,125'), { kind: 'num', v: 0.125 })
eq('"1,234" alone stays a thousand', parseCell('1,234'), { kind: 'num', v: 1234 })
eq('"1,234" in a decimal comma column is a decimal', parseCell('1,234', true), { kind: 'num', v: 1.234 })
eq('"1.234" in a decimal comma column is a thousand', parseCell('1.234', true), { kind: 'num', v: 1234 })
eq('"1,234,567" stays groups in a decimal comma column', parseCell('1,234,567', true), { kind: 'num', v: 1234567 })
// an exponent is read with its digits in one step: 1.15 * 1e2 is 114.99999999999999
eq('an exponent rounds nothing', parseCell('1.15e2'), { kind: 'num', v: 115 })
eq('a negative exponent rounds nothing', parseCell('2.3e-1'), { kind: 'num', v: 0.23 })
eq('an exponent after a decimal comma', parseCell('1,15e2', true), { kind: 'num', v: 115 })
eq('a unit after the exponent', parseCell('1.15e2 KB'), { kind: 'num', v: 115000 })
eq('an exponent out of range is text', parseCell('1e400'), null)
ok('"0" and "-0" are zero', parseCell('0')?.v === 0 && parseCell('-0')?.v === 0)
for (const s of ['FR-ML-001', 'dbafa68e', '1.2.3', '1.234.567', '1,2,3', '12,', '1,2.3,4', '1 2', 'v2', '20 per path', 'abc', '%', '25:00']) {
  eq(`"${s}" is text`, parseCell(s), null)
}

// ---- empty cells and cell text -------------------------------------------------
for (const s of ['', ' ', '-', '—', '–', 'N/A', 'n/a']) ok(`"${s}" is an empty cell`, isEmptyCell(s))
ok('"0" is not an empty cell', !isEmptyCell('0'))
eq('cell text joins inline children', cellText({ tag: 'td', attrs: {}, children: ['a ', { tag: 'code', attrs: {}, children: ['b'] }, '  c'] }), 'a b c')

// ---- column kind -------------------------------------------------------------
eq('a column of numbers is num', columnKind(['3', '-1', '10 KB']), 'num')
eq('4 of 5 numbers (80%) is still num', columnKind(['1', '2', '3', '4', 'many']), 'num')
eq('3 of 5 numbers is text', columnKind(['1', '2', '3', 'x', 'y']), 'text')
eq('empty cells do not count against the kind', columnKind(['1', '-', '2', '', '3']), 'num')
eq('point groups count as numbers beside a decimal comma', columnKind(['1.234.567', '2.345.678', '12,50']), 'num')
eq('versions stay text', columnKind(['1.234.567', '2.345.678', '3.456.789']), 'text')
eq('dates', columnKind(['2026-11-01', '2026-10-31']), 'date')
eq('an all-empty column is text', columnKind(['-', '']), 'text')

// ---- sortOrder -----------------------------------------------------------------
eq('negative numbers sort below positive ones', sorted(['5', '-28', '0', '-3']), ['-28', '-3', '0', '5'])
eq('numbers sort by value, not as text', sorted(['10', '9', '100', '1.5']), ['1.5', '9', '10', '100'])
eq('units scale before they compare', sorted(['900 KB', '1.2 MB', '149.4 KB']), ['149.4 KB', '900 KB', '1.2 MB'])
eq('descending reverses the values', sorted(['2', '30', '4'], 'descending'), ['30', '4', '2'])
eq('empty cells last ascending', sorted(['3', '-', '1', '', '2']), ['1', '2', '3', '-', ''])
eq('empty cells last descending, in the author\'s order', sorted(['3', '-', '1', '', '2'], 'descending'), ['3', '2', '1', '-', ''])
eq('a stray text cell in a number column sits after the numbers, before the empties', sorted(['2', 'n/a', 'many', '1', '3', '4']), ['1', '2', '3', '4', 'many', 'n/a'])
eq('dates sort in time order', sorted(['2026-11-11', '2025-01-02', '2026-01-31T10:00Z']), ['2025-01-02', '2026-01-31T10:00Z', '2026-11-11'])
eq('clock times sort in time order', sorted(['17:05Z', '09:30Z', '23:59Z']), ['09:30Z', '17:05Z', '23:59Z'])
eq('text collates case-insensitively with numeric runs', sorted(['item 10', 'Item 2', 'beta', 'Alpha']), ['Alpha', 'beta', 'Item 2', 'item 10'])
for (const mark of [',', '.']) {
  const { rows, asc } = amountColumn(mark)
  eq(`36 amounts with "${mark}" decimals, smallest first`, sorted(rows), asc)
  eq(`36 amounts with "${mark}" decimals, biggest first`, sorted(rows, 'descending'), [...asc].reverse())
}
eq('one clear decimal comma settles "1,234" and "1.234" for the column', sorted(['1.234', '2,5', '1,234', '12,50']), ['1,234', '2,5', '12,50', '1.234'])
eq('a column of thousands stays thousands', sorted(['1,234', '999', '12,000', '1.5']), ['1.5', '999', '1,234', '12,000'])
eq('ties keep the author\'s order (stable)', sortOrder(['b', 'a', 'B', 'A'], 'ascending', 'en'), [1, 3, 0, 2])
eq('ties keep the author\'s order descending too', sortOrder(['1', '2', '1', '2'], 'descending', 'en'), [1, 3, 0, 2])
eq('a tie written with an exponent keeps the author\'s order', sortOrder(['115', '1.15e2'], 'ascending', 'en'), [0, 1])
eq('the same tie in a decimal comma column', sortOrder(['115', '1,15e2', '12,50'], 'ascending', 'en'), [2, 0, 1])
eq('an unknown locale falls back to the default collator', sorted(['b', 'a'], 'ascending', 'xx-invalid-@@'), ['a', 'b'])

console.log(failed ? `\ntable-sort: ${failed} FAILED` : '\ntable-sort: all OK')
process.exit(failed ? 1 : 0)

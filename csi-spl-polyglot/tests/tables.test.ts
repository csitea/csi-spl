// @vitest-environment node
// Spec 213 section 4: every cell of every table has a text in all languages.
import { readFileSync, readdirSync } from 'node:fs'
import { expect, test } from 'vitest'
import { LANGUAGES } from '../src/languages'

const DIR = new URL('../src/tables/', import.meta.url)
const CODES = LANGUAGES.map(l => l.code).sort().join()

function faults(t: any, file: string): string[] {
  const out: string[] = []
  const cell = (at: string, v: any) => {
    if (Object.keys(v ?? {}).sort().join() !== CODES) out.push(`${at}: languages are not ${CODES}`)
    for (const [k, s] of Object.entries(v ?? {})) if (typeof s !== 'string' || !s.trim()) out.push(`${at}.${k}: empty`)
    if (v?.en === 'TODO') out.push(`${at}.en: the source text is TODO`)
  }
  if (`${t.id}.json` !== file) out.push(`id ${t.id} is not the file name`)
  cell('expression', t.expression)
  if (!t.blocks?.length) out.push('no blocks')
  const seen = new Set<string>()
  for (const b of t.blocks ?? []) {
    if (!b.rows?.length) out.push(`${b.form}: no rows`)
    for (const r of b.rows ?? []) {
      const at = `${b.form}/${r.id}`
      if (seen.has(at)) out.push(`${at}: twice`)
      seen.add(at)
      cell(`${at}.form`, r.form)
      cell(`${at}.example`, r.example)
    }
  }
  return out
}

const files = readdirSync(DIR).filter(f => f.endsWith('.json'))
const load = (f: string) => JSON.parse(readFileSync(new URL(f, DIR), 'utf8'))

test('the two first tables are there', () => expect(files).toEqual(expect.arrayContaining(['01-to-be.json', '01-to-have.json'])))
test.each(files)('%s is complete', f => expect(faults(load(f), f)).toEqual([]))
test('a missing, an empty and a doubled cell are found', () => {
  const t = load('01-to-be.json')
  const [a, b, c] = t.blocks[0].rows
  delete a.form.nl
  b.example.fi = ' '
  c.id = a.id
  expect(faults(t, '01-to-be.json')).toHaveLength(3)
})

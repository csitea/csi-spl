// SPL-10237: in a scoped Vue style `:global(X) .y { ... }` compiles to
// `X { ... }`: Vue puts what is inside :global() in the place of the WHOLE
// selector and drops the rest. Eleven right-to-left selectors were written so and
// hit <html>: every Hebrew page was drawn mirrored. So :global() is the whole
// selector or it is not used: `[dir="rtl"] .y { ... }` needs none.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync, readdirSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'

const SRC = join(dirname(fileURLToPath(import.meta.url)), '../../src')

/** The index after the bracket that closes the one opened just before `i`. */
function closeOf(css, i) {
  let depth = 1
  while (i < css.length && depth) {
    if (css[i] === '(') depth++
    else if (css[i] === ')') depth--
    i++
  }
  return i
}

/** `line: selector` of each :global() with a part before or after it. */
function partialGlobals(vue) {
  const bad = []
  for (const block of vue.matchAll(/<style\b[^>]*>([\s\S]*?)<\/style>/g)) {
    const at = block.index + block[0].indexOf('>') + 1
    /* comments become blanks of the same length, so the line numbers hold */
    const css = block[1].replace(/\/\*[\s\S]*?\*\//g, (c) => c.replace(/[^\n]/g, ' '))
    for (const m of css.matchAll(/(?::|::v-)global\(/g)) {
      const end = closeOf(css, m.index + m[0].length)
      const before = css.slice(0, m.index).match(/[^{},;]*$/)[0]
      const after = css.slice(end).match(/^[^{},;]*/)[0]
      if (!before.trim() && !after.trim()) continue
      const line = vue.slice(0, at + m.index).split('\n').length
      bad.push(`${line}: ${(before + css.slice(m.index, end) + after).trim()}`)
    }
  }
  return bad
}

const style = (css) => `<template><p /></template>\n<style scoped>\n${css}\n</style>\n`

describe('scoped styles: :global() is the whole selector (SPL-10237)', () => {
  it('no style in src has a selector part outside its :global()', () => {
    const files = readdirSync(SRC, { recursive: true }).filter((f) => f.endsWith('.vue')).sort()
    assert.ok(files.length > 100, `only ${files.length} .vue files read`)
    const bad = files.flatMap((f) => partialGlobals(readFileSync(join(SRC, f), 'utf8')).map((b) => `${f}:${b}`))
    assert.deepEqual(bad, [], 'Vue drops the part outside :global(): write [dir="rtl"] .y, or put the whole selector inside')
  })

  for (const [name, css] of [
    ['a descendant', ':global([dir="rtl"]) .y { transform: scaleX(-1); }'],
    ['a compound', ':global(html).y { color: red; }'],
    ['a pseudo-class', ':global(.x):hover { color: red; }'],
    ['a part before it', '.y :global(.x) { color: red; }'],
    ['the second of a list, on its own line', '.a,\n:global(html:not(.b)) .y { color: red; }'],
    ['one inside a media query', '@media (max-width: 1px) {\n  :global(html) > .y { color: red; }\n}'],
    ['the ::v-global spelling', '::v-global(html) .y { color: red; }'],
  ]) it(`RED control: ${name} is found`, () => assert.equal(partialGlobals(style(css)).length, 1))

  it('the control names the line', () => {
    assert.deepEqual(partialGlobals(style('.a { color: red; }\n:global(html) .y { color: red; }')), ['4: :global(html) .y'])
  })

  for (const [name, css] of [
    ['the whole selector inside', ':global(html:not([data-x]) .y) { color: red; }'],
    ['a list of whole ones', ':global(.x .y), :global(.z) { color: red; }'],
    ['a comment', '/* not :global(html) .y */\n.y { color: red; }'],
    ['after a declaration block', '.a { color: red; }\n:global(.x) { color: red; }'],
    ['a plain scoped rule', '[dir="rtl"] .y { color: red; }'],
  ]) it(`${name} passes`, () => assert.deepEqual(partialGlobals(style(css)), []))
})

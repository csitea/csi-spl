// SPL-6953 (HUM-10 csitea 35b60e15): on a blog post a click, or Enter, on a
// section title scrolls it to the top and lights it up for a moment, as the
// scrum file template's click-to-top. The helper on fake elements (no DOM
// library in the deps), and blog.vue's wiring by its source. The browser
// half: tests/e2e/blog.test.mjs (blogTitleJump).
//
// Run: node --test tests/unit/blog-heading-jump.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { FLASH_CLASS, FLASH_MS, JUMP_CLASS, JUMP_TITLES, jumpToTitle, makeTitlesJumpable, titleJumpHandler } from '../../src/utils/blog-heading-jump.mjs'
import { runsInUnitSuite } from './lib/in-suite.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')

/** A fake element: classList, attributes, closest over a parent chain, scroll calls counted. */
function el(tag, { parent = null, href = null } = {}) {
  const classes = new Set()
  const attrs = new Map(href ? [['href', href]] : [])
  const e = {
    tag, parent, scrolls: [], offsetWidth: 1,
    classList: { add: (c) => classes.add(c), remove: (c) => classes.delete(c), contains: (c) => classes.has(c) },
    setAttribute: (k, v) => attrs.set(k, v),
    getAttribute: (k) => attrs.get(k) ?? null,
    scrollIntoView(o) { e.scrolls.push(o) },
    closest(sel) {
      for (let n = e; n; n = n.parent) {
        if (sel === 'a[href]' && n.tag === 'a' && n.getAttribute('href') !== null) return n
        if (sel.startsWith('.') && n.classList.contains(sel.slice(1))) return n
      }
      return null
    },
  }
  return e
}

describe('makeTitlesJumpable', () => {
  it('makes every h2..h4 of the body focusable and jumpable, nothing else', () => {
    const hs = [el('h2'), el('h3'), el('h4')]
    let asked = ''
    const root = { querySelectorAll: (sel) => { asked = sel; return hs } }
    assert.equal(makeTitlesJumpable(root), 3)
    assert.equal(asked, JUMP_TITLES)
    assert.equal(JUMP_TITLES, 'h2, h3, h4')
    for (const h of hs) {
      assert.equal(h.getAttribute('tabindex'), '0')
      assert.ok(h.classList.contains(JUMP_CLASS))
    }
  })
  it('no body (a list page) is no error', () => assert.equal(makeTitlesJumpable(null), 0))
})

describe('a jump', () => {
  it('scrolls the title to the top and lights it, the colour goes after FLASH_MS', (t) => {
    t.mock.timers.enable({ apis: ['setTimeout'] })
    const h = el('h2')
    jumpToTitle(h)
    assert.deepEqual(h.scrolls, [{ block: 'start' }])
    assert.ok(h.classList.contains(FLASH_CLASS))
    t.mock.timers.tick(FLASH_MS - 1)
    assert.ok(h.classList.contains(FLASH_CLASS), 'still lit just before FLASH_MS')
    t.mock.timers.tick(1)
    assert.ok(!h.classList.contains(FLASH_CLASS), 'the colour goes')
  })
  it('a second jump while lit restarts the colour', (t) => {
    t.mock.timers.enable({ apis: ['setTimeout'] })
    const timers = new WeakMap()
    const h = el('h2')
    jumpToTitle(h, timers)
    t.mock.timers.tick(FLASH_MS - 100)
    jumpToTitle(h, timers)
    t.mock.timers.tick(200)
    assert.ok(h.classList.contains(FLASH_CLASS), 'the first timer no longer clears it')
    t.mock.timers.tick(FLASH_MS)
    assert.ok(!h.classList.contains(FLASH_CLASS))
  })
  it('FLASH_MS is "a moment": between 0.5 and 3 s', () => assert.ok(FLASH_MS >= 500 && FLASH_MS <= 3000, String(FLASH_MS)))
})

describe('the handler', () => {
  const jumpable = () => { const h = el('h3'); makeTitlesJumpable({ querySelectorAll: () => [h] }); return h }
  const ev = (type, target, key) => { const e = { type, target, key, prevented: false, preventDefault() { e.prevented = true } }; return e }

  it('a click on a title, or on text inside it, jumps', () => {
    const h = jumpable()
    const inner = el('em', { parent: h })
    titleJumpHandler()(ev('click', inner))
    assert.equal(h.scrolls.length, 1)
  })
  it('Enter on a focused title jumps and is consumed; other keys do nothing', () => {
    const h = jumpable()
    const on = titleJumpHandler()
    const tab = ev('keydown', h, 'Tab')
    on(tab)
    assert.equal(h.scrolls.length, 0)
    assert.equal(tab.prevented, false)
    const enter = ev('keydown', h, 'Enter')
    on(enter)
    assert.equal(h.scrolls.length, 1)
    assert.equal(enter.prevented, true)
  })
  it('a link inside a title keeps its own click', () => {
    const h = jumpable()
    titleJumpHandler()(ev('click', el('a', { parent: h, href: '#x' })))
    assert.equal(h.scrolls.length, 0)
  })
  it('a click on body text that is no title does nothing', () => {
    const p = el('p')
    titleJumpHandler()(ev('click', p))
    assert.equal(p.scrolls.length, 0)
  })
})

describe('blog.vue wires it to the post body', () => {
  const blog = readFileSync(join(WUI, 'src/pages/blog.vue'), 'utf8')
  it('the body takes click and keydown, and its ref', () => {
    assert.match(blog, /<div ref="bodyEl" class="bpost__body"[^>]*@click="onTitleJump" @keydown="onTitleJump"[^>]*v-html="post\.html"/)
  })
  it('titles are made jumpable on mount and on each new post', () => {
    assert.match(blog, /onMounted\(\(\) => \{\s*makeTitlesJumpable\(bodyEl\.value\)/)
    assert.match(blog, /watch\(\(\) => post\.value\?\.html, \(\) => nextTick\(\(\) => makeTitlesJumpable\(bodyEl\.value\)\)\)/)
  })
  it('a title stops under the sticky bar + 3 mm, and the colour is a theme token', () => {
    assert.match(blog, /scroll-margin-top: calc\(var\(--top-bar-h\) \+ 3mm\)/)
    assert.match(blog, /\.bpost__jump\.is-flash\)/)
    assert.match(blog, /--jump-bg: color-mix\(in srgb, var\(--color-warn\)/)
  })
  it('no new user-visible string (no title attribute on a heading)', () => {
    assert.doesNotMatch(readFileSync(join(WUI, 'src/utils/blog-heading-jump.mjs'), 'utf8'), /setAttribute\('(title|aria-label)'/)
  })
  it('pnpm test runs this file', () => { const s = runsInUnitSuite(import.meta.url); assert.ok(s.ok, s.why) })
})

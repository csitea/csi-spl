// SPL-7596 (spec 190 section 10): a ```dot / ```graphviz block of a Qto doc
// is a diagram. Pure parts: the fence tag, the block detection MarkdownBlock
// uses on markdown.mjs's tree, the SVG sanitiser (on a stand-in element
// tree: no DOM in node), the error text; and the wiring: only the Qto doc
// view asks for diagrams, and both the component and the engine are lazy.
//
// Run: node tests/unit/dot-diagram.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'

import { markdownTree } from '../../src/utils/markdown.mjs'
import { importTs } from './lib/load-ts.mjs'

const { DIAGRAM_CLASS, dotErrorText, dotSourceOf, hasDotBlock, isDotLang, sanitizeSvgTree } = await importTs('src/utils/dot-diagram.ts')

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const read = (p) => readFileSync(join(WUI, p), 'utf8')

/** the pre nodes of a markdown text, as MarkdownBlock (bare) sees them */
const pres = (md) => {
  const out = []
  const walk = (n) => { if (typeof n === 'string') return; if (n.tag === 'pre') out.push(n); n.children.forEach(walk) }
  markdownTree(md, { breaks: true, html: true }).forEach(walk)
  return out
}

describe('dot block detection', () => {
  it('dot and graphviz, any case, are diagram tags; others are not', () => {
    for (const l of ['dot', 'DOT', 'graphviz', 'GraphViz', ' dot ']) assert.equal(isDotLang(l), true, l)
    for (const l of ['', null, undefined, 'dotnet', 'gv', 'mermaid', 'md', 'bash', 'graph']) assert.equal(isDotLang(l), false, String(l))
  })

  it('a ```dot fence in markdown gives its source; a ```bash fence gives null', () => {
    const [dot, bash] = pres('Intro\n\n```dot\ndigraph { a -> b }\n```\n\n```bash\necho hi\n```\n')
    assert.equal(dotSourceOf(dot), 'digraph { a -> b }')
    assert.equal(dotSourceOf(bash), null)
  })

  it('a ```graphviz fence is detected too', () => {
    const [g] = pres('```graphviz\ngraph { x -- y }\n```')
    assert.equal(dotSourceOf(g), 'graph { x -- y }')
  })

  it('a string or a non-pre node is no diagram', () => {
    assert.equal(dotSourceOf('digraph {}'), null)
    assert.equal(dotSourceOf({ tag: 'p', attrs: { 'data-lang': 'dot' }, children: ['x'] }), null)
    assert.equal(dotSourceOf(null), null)
  })

  it('hasDotBlock finds a dot / graphviz fence (``` or ~~~) and nothing else', () => {
    assert.equal(hasDotBlock('a\n```dot\ndigraph{}\n```'), true)
    assert.equal(hasDotBlock('~~~graphviz\ngraph{}\n~~~'), true)
    assert.equal(hasDotBlock('```bash\ndot -Tsvg\n```'), false)
    assert.equal(hasDotBlock('the word dot in text'), false)
    assert.equal(hasDotBlock(''), false)
  })
})

/* a stand-in for a DOM Element: what sanitizeSvgTree touches */
function el(tag, attrs = {}, children = []) {
  const node = {
    tagName: tag,
    attributes: Object.entries(attrs).map(([name, value]) => ({ name, value })),
    children: [],
    parent: null,
    removeAttribute(n) { node.attributes = node.attributes.filter((a) => a.name !== n) },
    remove() { if (node.parent) node.parent.children = node.parent.children.filter((c) => c !== node) },
  }
  for (const c of children) { c.parent = node; node.children.push(c) }
  return node
}
const tags = (n) => [n.tagName.toLowerCase(), ...n.children.flatMap(tags)]
const attrsOf = (n) => [...n.attributes.map((a) => `${n.tagName}@${a.name}=${a.value}`), ...n.children.flatMap(attrsOf)]

describe('SVG sanitiser', () => {
  it('keeps what Graphviz draws: shapes, text, groups, the viewBox', () => {
    const svg = el('svg', { viewBox: '0 0 62 116', xmlns: 'http://www.w3.org/2000/svg' }, [
      el('g', { id: 'graph0', class: 'graph', transform: 'scale(1)' }, [
        el('title', {}, []),
        el('polygon', { fill: 'white', stroke: 'none', points: '-4,4 -4,-112 58,-112 58,4 -4,4' }),
        el('ellipse', { fill: 'none', stroke: 'black', cx: '27', cy: '-90', rx: '27', ry: '18' }),
        el('text', { 'text-anchor': 'middle', x: '27', y: '-85.8', 'font-family': 'Times,serif', 'font-size': '14.00' }),
        el('path', { d: 'M27,-71.7C27,-64', fill: 'none', stroke: 'black' }),
      ]),
    ])
    assert.deepEqual(sanitizeSvgTree(svg), [])
    assert.deepEqual(tags(svg), ['svg', 'g', 'title', 'polygon', 'ellipse', 'text', 'path'])
    assert.ok(attrsOf(svg).includes('svg@viewBox=0 0 62 116'))
  })

  it('drops script, foreignObject, style, image, use and their subtrees', () => {
    const svg = el('svg', {}, [
      el('script', {}, []),
      el('g', {}, [el('foreignObject', {}, [el('div', {}, [])]), el('rect', { x: '1' })]),
      el('style', {}, []), el('image', { href: 'https://example.com/x.png' }), el('use', { href: '#a' }),
      el('animate', { attributeName: 'href' }), el('set', {}),
    ])
    const gone = sanitizeSvgTree(svg)
    assert.deepEqual(tags(svg), ['svg', 'g', 'rect'])
    for (const t of ['script', 'foreignobject', 'style', 'image', 'use', 'animate', 'set']) assert.ok(gone.includes(t), t)
  })

  it('drops every handler, style attribute and code or resource value', () => {
    const svg = el('svg', { onload: 'alert(1)' }, [
      el('rect', { onclick: 'x()', style: 'fill:red', fill: 'url(https://example.com/p#g)', stroke: 'url(#grad)' }),
      el('a', { href: 'javascript:alert(1)' }, [el('text', { 'xlink:href': 'data:text/html,x' })]),
    ])
    sanitizeSvgTree(svg)
    assert.deepEqual(attrsOf(svg), ['rect@stroke=url(#grad)'])
  })

  it('an external href goes; an in-page #fragment stays', () => {
    const svg = el('svg', {}, [
      el('a', { href: 'https://example.com/', 'xlink:href': '//example.com/' }, []),
      el('a', { href: '#node1', 'xlink:title': 'a' }, []),
    ])
    sanitizeSvgTree(svg)
    assert.deepEqual(attrsOf(svg), ['a@href=#node1', 'a@xlink:title=a'])
  })

  it('a root that is not an svg is removed whole', () => {
    const root = el('html', {}, [el('svg')])
    const gone = sanitizeSvgTree(root)
    assert.deepEqual(gone, ['html'])
  })
})

describe('error text', () => {
  it('the first error, not a warning, trimmed', () => {
    assert.equal(dotErrorText([{ level: 'warning', message: 'w' }, { level: 'error', message: ' syntax error in line 1 near \'->\'\n' }], 'F'), "syntax error in line 1 near '->'")
  })
  it('never blank: the fallback when Graphviz says nothing', () => {
    assert.equal(dotErrorText([], 'Could not draw'), 'Could not draw')
    assert.equal(dotErrorText(null, 'Could not draw'), 'Could not draw')
    assert.equal(dotErrorText([{ message: '   ' }], 'Could not draw'), 'Could not draw')
  })
})

describe('home bundle', () => {
  it('the diagram labels stay out of the core catalogue (ci_home_gzip_kb unchanged)', async () => {
    const { firstScreenFiles, keysNamedBy, LOCALES_DIR } = await import('../../src/node/i18n/split-catalogue.mjs')
    const en = JSON.parse(readFileSync(join(LOCALES_DIR, 'en.json'), 'utf8'))
    const keep = keysNamedBy(firstScreenFiles(), en)
    for (const k of ['ws_doctree.diagram_label', 'ws_doctree.diagram_error']) assert.equal(keep.has(k), false, k)
  })
})

describe('wiring', () => {
  const md = read('src/components/MarkdownBlock.vue')
  const view = read('src/components/workspace-docs/WorkspaceDocView.vue')
  const comp = read('src/components/DotDiagram.vue')
  const client = read('src/workers/graphviz-client.ts')
  const worker = read('src/workers/graphviz-worker.ts')

  it('only the Qto doc view asks MarkdownBlock for diagrams', () => {
    assert.match(view, /h\(MarkdownBlock,\s*\{[^}]*diagrams:\s*true/)
    assert.match(md, /const dot = props\.diagrams \? dotSourceOf\(n\) : null/)
  })

  it('DotDiagram is an async component; Graphviz runs only in the worker', () => {
    assert.match(md, /defineAsyncComponent\(\(\) => import\('~\/components\/DotDiagram\.vue'\)\)/)
    assert.doesNotMatch(md, /^import DotDiagram/m)
    assert.doesNotMatch(comp + client, /from '@viz-js\/viz'|import\('@viz-js\/viz'\)/)
    assert.match(worker, /from '@viz-js\/viz'/)
    assert.match(client, /new Worker\(new URL\('\.\/graphviz-worker\.ts', import\.meta\.url\)/)
  })

  it('the SVG is sanitised, gets the viewer class, and is never v-html', () => {
    assert.equal(DIAGRAM_CLASS, 'qto-diagram')
    assert.match(comp, /sanitizeSvgTree\(root\)/)
    assert.match(comp, /classList\.add\(DIAGRAM_CLASS\)/)
    assert.doesNotMatch(comp, /v-html=|\.innerHTML/)
  })

  it('a failed draw shows the source and the error text', () => {
    assert.match(comp, /data-test="qto-dot-error-text"/)
    assert.match(comp, /v-if="state !== 'ok'"[^>]*data-test="qto-dot-src"/)
  })
})

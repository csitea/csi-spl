// SPL-9966: 200.html asks for the message page's files at once.
//
// 200.html serves every route that is not prerendered, so it cannot name one
// page's files as the prerendered documents do (first-screen-hints.mjs). But
// the browser knows its address: a small inline script adds the modulepreload
// links on /channel/<name>, with or without a language prefix, and does nothing
// anywhere else. The files are the static import closure of the page, its
// layout and the language's catalogue, from the client build's chunk graph.
//
// A hint only: a listed file that is gone is a failed preload and the app still
// imports what it needs; a browser without modulepreload ignores the links.
// modules/channel-preload.ts writes the script and fails the build on a bad one.
import { firstScreenFiles } from './first-screen-hints.mjs'

/** The script's own mark, by which channelPreloadProblem finds it. */
const MARK = 'spl-channel-preload'
const CATALOGUE_RE = /\/i18n\/(?:\.split|locales)\/([a-z]{2,3})\.json$/

/**
 * What /channel/<name> loads before its first message: the files every language
 * shares, and per language the files only its catalogue adds.
 * @param {{ moduleChunk: Record<string,string>, chunks: Record<string,{imports:string[],css:string[]}> }} graph
 * @param {string[]} roots the page's and the layout's module ids
 * @returns {{ files: string[], byLocale: Record<string, string[]> }}
 */
export function channelPreloadFiles(graph, roots) {
  const lost = roots.filter((id) => !graph.moduleChunk[id])
  if (lost.length) throw new Error(`no chunk holds ${lost.join(', ')}`)
  const { scripts, styles } = firstScreenFiles(graph, roots)
  const files = [...scripts, ...styles]
  /** @type {Record<string, string[]>} */
  const byLocale = {}
  for (const id of Object.keys(graph.moduleChunk)) {
    const code = CATALOGUE_RE.exec(id)?.[1]
    if (code) byLocale[code] = firstScreenFiles(graph, [id]).scripts.filter((f) => !files.includes(f))
  }
  return { files, byLocale }
}

/**
 * The inline script (ES5, its bytes are hashed into the Hosting CSP).
 * @param {{ files: string[], byLocale: Record<string, string[]> }} want
 * @param {{ base: string, defaultLocale: string }} opts
 */
export function buildChannelPreloadScript(want, { base, defaultLocale }) {
  const json = (/** @type {unknown} */ v) => JSON.stringify(v).replace(/</g, '\\u003c')
  return `/*${MARK}*/(function(){try{if(window.__spoolLeaving)return;`
    + 'var m=/^\\/(?:([a-z]{2,3})\\/)?channel\\/./.exec(location.pathname);if(!m)return;'
    + `var l=${json(want.byLocale)}[m[1]||${json(defaultLocale)}];if(!l)return;`
    + `${json(want.files)}.concat(l).forEach(function(f){var e=document.createElement("link");`
    + 'if(/\\.css$/.test(f)){e.rel="preload";e.as="style"}else e.rel="modulepreload";'
    + `e.crossOrigin="";e.href=${json(base)}+f;document.head.appendChild(e)})}catch(e){}})()`
}

/** The /_nuxt files a document already asks for itself (a held prefetch does not count). */
function namedFiles(/** @type {string} */ html, /** @type {string} */ base) {
  const tags = (html.match(/<(?:script|link)\b[^>]*>/g) || []).filter((t) => !t.includes('rel="prefetch"'))
  return new Set(tags.map((t) => (/\b(?:src|href)="([^"]+)"/.exec(t)?.[1] || '').slice(base.length)))
}

/**
 * Put the script into 200.html, after the entry's own links, so the entry is
 * asked first. A file the document already names is left out of the list.
 * @param {string} html
 * @param {{ files: string[], byLocale: Record<string, string[]> }} want
 * @param {{ base: string, defaultLocale: string }} opts
 */
export function addChannelPreload(html, want, opts) {
  const named = namedFiles(html, opts.base)
  const rest = { ...want, files: want.files.filter((f) => !named.has(f)) }
  return html.replace('</head>', () => `<script>${buildChannelPreloadScript(rest, opts)}</script></head>`)
}

/**
 * What is wrong with the list a written 200.html carries, or "": no list, a
 * file outside the page's static import closure, or one of the closure missing.
 * @param {string} html
 * @param {{ files: string[], byLocale: Record<string, string[]> }} want
 * @param {string} base
 */
export function channelPreloadProblem(html, want, base) {
  const body = (html.match(/<script>[^<]*<\/script>/g) || []).find((s) => s.includes(MARK))
  const lists = body && /var l=(\{.*?\})\[m\[1\].*?if\(!l\)return;(\[.*?\])\.concat/.exec(body)
  if (!lists) return '200.html carries no channel preload list'
  const files = JSON.parse(lists[2])
  const outside = files.filter((/** @type {string} */ f) => !want.files.includes(f))
  if (outside.length) return `the list names files outside the page's static import closure: ${outside.join(' ')}`
  const named = namedFiles(html, base)
  const missing = want.files.filter((f) => !files.includes(f) && !named.has(f))
  if (missing.length) return `the list misses files of the closure: ${missing.join(' ')}`
  return lists[1] === JSON.stringify(want.byLocale) ? '' : 'the catalogue files per language differ from the build'
}

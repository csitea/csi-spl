#!/usr/bin/env node
/**
 * SPL-9224 (owner HUM-10, csitea 4d6d2bf6, msgs b84a5be6, b97d8aff): a
 * checkbox poll form, one checkbox and one clickable link per line, built
 * from tab-separated rows `key<TAB>title<TAB>url`. Run by do_spl_poll_form.
 *
 *   node spl-poll-form.mjs <wui utils dir> <rows file> <question> <max bytes>
 *
 * stdout: the finished ```poll block, `[KEY] [title](url)` per row.
 * exit 3: refused, one `row <n>: <why>` line per problem on stderr, nothing
 * on stdout. The form is read back through the WUI's own parsers
 * (poll.mjs parsePoll / pollProblems, poll-links.mjs pollTextParts), so what
 * it prints is what the reader gets.
 */
import { readFileSync } from 'node:fs'
import { register } from 'node:module'
import { join } from 'node:path'
import { pathToFileURL } from 'node:url'

/* poll-links.mjs takes safeHref from markdown.mjs, which imports markdown-it at
   load but only calls it to render a body. A box or CI job without the WUI's
   node_modules gets a stub for it, which throws if it is ever called; the
   link reading under test (pollTextParts, safeHref) is the WUI's own code. */
const STUB = 'data:text/javascript,' + encodeURIComponent(
  "export default class { constructor() { throw new Error('markdown-it is not installed') } }")
register('data:text/javascript,' + encodeURIComponent(`
  export async function resolve(spec, ctx, next) {
    try { return await next(spec, ctx) } catch (e) {
      if (spec === 'markdown-it' && e && e.code === 'ERR_MODULE_NOT_FOUND') return { url: ${JSON.stringify(STUB)}, shortCircuit: true }
      throw e
    }
  }`))

const [utils, rowsFile, question, maxArg] = process.argv.slice(2)
const { parsePoll, pollProblems } = await import(pathToFileURL(join(utils, 'poll.mjs')).href)
const { pollTextParts } = await import(pathToFileURL(join(utils, 'poll-links.mjs')).href)
const MAX_BYTES = Number(maxArg) || 64 * 1024
const KEY_RE = /^[A-Za-z0-9]{1,8}$/
const CHAT_RE = /^chat about this\.?$/i

/* a `[` or `]` in a title would end the link label early: shown as ( ) */
const safeTitle = (t) => t.replace(/\[/g, '(').replace(/\]/g, ')').replace(/\s+/g, ' ').trim()

/* -> { href } (the url as written, `(` `)` escaped so the link does not end early) or { why } */
function checkUrl(raw) {
  if (/\s/.test(raw)) return { why: `url "${raw}" holds a space` }
  let u
  try { u = new URL(raw) } catch { return { why: `url "${raw}" is not a url` } }
  if (u.protocol !== 'http:' && u.protocol !== 'https:') return { why: `url "${raw}" is not http(s)` }
  if (!u.hostname) return { why: `url "${raw}" has no host` }
  return { href: raw.replace(/\(/g, '%28').replace(/\)/g, '%29') }
}

/* one row -> { key, title, href } or { why } */
function readRow(line, seen) {
  const [key = '', title = '', url = '', ...rest] = line.split('\t').map((c) => c.trim())
  if (rest.some(Boolean)) return { why: 'more than 3 tab-separated columns (key, title, url)' }
  if (!key) return { why: 'the key is missing' }
  if (!KEY_RE.test(key)) return { why: `key "${key}" is not 1 to 8 letters or digits (how-to-post.md section 7)` }
  const k = key.toUpperCase()
  if (seen.has(k)) return { why: `key ${k} doubled (first on row ${seen.get(k)})` }
  if (!title) return { why: `key ${k}: the title is missing` }
  if (CHAT_RE.test(title)) return { why: `key ${k}: the title "${title}" is the WUI's own last option` }
  if (!url) return { why: `key ${k}: the url is missing` }
  const u = checkUrl(url)
  if (u.why) return { why: `key ${k}: ${u.why}` }
  return { key: k, title: safeTitle(title), href: u.href }
}

/* the option text read back by poll-links: exactly one link, label and href ours */
function linkOk(row, text) {
  const parts = pollTextParts(text)
  return parts.length === 1 && parts[0].text === row.title && parts[0].href === new URL(row.href).href
}

function build() {
  const errs = []
  const q = String(question || '').trim()
  if (!q || /\n/.test(q)) errs.push(`question: ${q ? 'one line only' : 'missing'}`)
  const rows = []
  const seen = new Map()
  readFileSync(rowsFile, 'utf8').replace(/\r\n?/g, '\n').split('\n').forEach((line, i) => {
    if (!line.trim() || /^\s*#/.test(line)) return
    const r = readRow(line, seen)
    if (r.why) return errs.push(`row ${i + 1}: ${r.why}`)
    seen.set(r.key, i + 1)
    rows.push({ ...r, n: i + 1, line: `[${r.key}] [${r.title}](${r.href})` })
  })
  if (!errs.length && !rows.length) errs.push(`rows: ${rowsFile} holds no row`)
  return { errs, q, rows }
}

/* the message limit: the row whose line takes the form past it */
function sizeErrs(q, rows, block) {
  const bytes = Buffer.byteLength(block)
  if (bytes <= MAX_BYTES) return []
  let sum = Buffer.byteLength(`\`\`\`poll\n${q}\n\`\`\``)
  const over = rows.find((r) => (sum += Buffer.byteLength(r.line) + 1) > MAX_BYTES) || rows[rows.length - 1]
  return [`row ${over.n}: the form passes the message limit of ${MAX_BYTES} bytes here (${bytes} in all); split the rows into two forms`]
}

/* the read-back: the WUI parser sees one checkbox question, our rows in order, one link each */
function verify(q, rows, block) {
  const errs = [...sizeErrs(q, rows, block), ...pollProblems(block)]
  const poll = parsePoll(block.split('\n').slice(1, -1).join('\n'))
  const one = poll && poll.multi && poll.questions.length === 1
  if (!one) return [...errs, 'question: the WUI does not read the form as one checkbox question']
  if (poll.questions[0].text !== q) errs.push(`question: the WUI reads it as "${poll.questions[0].text}"`)
  const opts = poll.questions[0].options
  rows.forEach((r, i) => {
    const o = opts[i]
    if (!o || o.key !== r.key || !linkOk(r, o.text)) errs.push(`row ${r.n}: the WUI does not read "${r.line}" as one checkbox with one link`)
  })
  if (opts.length !== rows.length) errs.push(`rows: the WUI reads ${opts.length} option(s), ${rows.length} given`)
  return errs
}

const { errs, q, rows } = build()
const block = ['```poll', q, ...rows.map((r) => r.line), '```'].join('\n')
if (!errs.length) errs.push(...verify(q, rows, block))
if (errs.length) {
  process.stderr.write(errs.join('\n') + '\n')
  process.exit(3)
}
process.stdout.write(block + '\n')

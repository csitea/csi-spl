/**
 * Qto plain-text formatting and Shift+C / Shift+T shortcut matching (SPL-7067).
 * Pure: node tests import this file directly.
 */
import { plainInline, plainLine } from './plain-text.mjs'

const FENCE_RE = /^[ \t]*(`{3,}|~{3,})/
const HR_RE = /^[ \t]*(?:[-*_][ \t]*){3,}$/
const TABLE_SEP_RE = /^[ \t]*\|?[ \t]*:?-+:?[ \t]*(?:\|[ \t]*:?-+:?[ \t]*)+\|?[ \t]*$|^[ \t]*\|[ \t]*:?-+:?[ \t]*\|[ \t]*$/
const PIC_RE = /!\[([^\]\n]*)\]\((\/v1\/workspace\/doctree\/([^/\s()]+)\/images\/[0-9a-f]{64}\.(?:png|jpg|gif|webp))\)/g

function fenceTick(line, fence) {
  const m = FENCE_RE.exec(line)
  if (!m) return { matched: false, next: fence }
  if (!fence) return { matched: true, next: m[1][0].repeat(m[1].length) }
  if (m[1][0] === fence[0] && m[1].length >= fence.length && line.trim() === m[1]) {
    return { matched: true, next: '' }
  }
  return { matched: false, next: fence }
}

function tableCells(line) {
  const trimmed = line.trim().replace(/^\|/, '').replace(/\|$/, '')
  return trimmed.split(/(?<!\\)\|/).map((c) => plainInline(c.trim())).join('\t')
}

function isTableRow(lines, i) {
  if (!lines[i].includes('|')) return false
  return TABLE_SEP_RE.test(lines[i + 1] || '') || TABLE_SEP_RE.test(lines[i - 1] || '')
}

/** Convert a Qto section body to multi-line plain text with no markdown markup. */
function bodyToPlainText(body) {
  const lines = String(body ?? '').replace(/\r\n?/g, '\n').split('\n')
  const out = []
  let fence = ''
  let inTable = false
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i]
    const f = fenceTick(line, fence)
    if (f.matched) { fence = f.next; inTable = false; continue }
    if (fence) { out.push(line); continue }
    if (TABLE_SEP_RE.test(line)) { inTable = true; continue }
    if (inTable && line.includes('|')) { out.push(tableCells(line)); continue }
    inTable = false
    if (isTableRow(lines, i)) { inTable = true; out.push(tableCells(line)); continue }
    if (HR_RE.test(line)) continue
    out.push(plainInline(plainLine(line)))
  }
  return out.join('\n').replace(/\n{3,}/g, '\n\n').trim()
}

function plainBodyWithFigures(it, f) {
  if (!f) return bodyToPlainText(it.body)
  let n = f.figs.get(it.id)?.first ?? 1
  const raw = String(it.body ?? '').replace(PIC_RE, (all, cap, _p, doc) => {
    if (doc !== f.doc) return all
    const label = `${f.figure(n++)} ${String(cap || '').trim()}`.trim()
    return label
  })
  return bodyToPlainText(raw)
}

function itemHeading(it, untitled) {
  const title = it.title || untitled
  const dot = it.attrs?.outline_dot === true ? '.' : ''
  return it.outline ? `${it.outline}${dot} ${title}` : title
}

/**
 * Format a Qto document (optional preamble + items) as plain text with no markup.
 * Matches branchToMarkdown's section order, figures and untitled fallback.
 */
export function docToPlainText(items, untitled, f, preamble) {
  const parts = []
  const pre = preamble ? plainBodyWithFigures(preamble, f) : ''
  if (pre) parts.push(pre)
  for (const it of items || []) {
    parts.push(itemHeading(it, untitled))
    const body = plainBodyWithFigures(it, f)
    if (body) parts.push(body)
    const src = typeof it.attrs?.src === 'string' ? it.attrs.src.trimEnd() : ''
    if (src) parts.push(src)
    const img = typeof it.attrs?.img_http_path === 'string' ? it.attrs.img_http_path : ''
    const n = f?.figs.get(it.id)?.image
    if (img && f && n) {
      const name = typeof it.attrs?.img_name === 'string' ? it.attrs.img_name.trim() : ''
      parts.push(name ? `${f.figure(n)} ${name}` : f.figure(n))
    }
  }
  return parts.join('\n\n')
}

/**
 * Match Shift+C ('copy_md') and Shift+T ('copy_text') for Qto docs.
 * Returns null when disabled, on phone, under an overlay, with modifier keys or repeat.
 */
export function qtoShortcutFor(ev, { enabled = true, phone = false, overlayOpen = false } = {}) {
  if (!ev || !enabled || phone || overlayOpen) return null
  if (ev.isComposing || ev.defaultPrevented || ev.repeat) return null
  if (ev.ctrlKey || ev.metaKey || ev.altKey || !ev.shiftKey) return null
  const k = String(ev.key || '').toUpperCase()
  if (k === 'C' || ev.code === 'KeyC') return 'copy_md'
  if (k === 'T' || ev.code === 'KeyT') return 'copy_text'
  return null
}

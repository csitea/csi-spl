// csi-spl-wui/src/utils/event-origin.mjs
//
// Spec 162 B8 (E6, owner HUM-10 msg f4e43cc4: "log also the orgin of the log
// entry - a msg , a topic , an issue , a component in the system"): the
// Origin cell of Monitoring -> Events. Pure, so the unit suite runs it.
//
// A Workspace or System row carries its origin (origin_kind, origin_ref, rdb
// 0240). A Mine row has none: it is derived here from `route`, the page the
// error showed on (spec 162 D5, no new column): /t/<uuid> is a topic,
// /issues/<KEY> an issue, anything else the component the row's `source`
// names. A link only when it resolves; a component is always plain text.

import { productPath } from './signed-out-redirect.mjs'

/** @typedef {'' | 'msg' | 'topic' | 'issue' | 'component'} OriginKind */
/** @typedef {{ kind: OriginKind, ref: string, to: string }} EventOrigin */

const TOPIC_UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
/* a hub row's topic is any task id; a Mine route's only a uuid (C27) */
const TASK_RE = /^[A-Za-z0-9][A-Za-z0-9._-]{0,119}$/
const ISSUE_KEY_RE = /^[A-Z][A-Z0-9]{0,9}-[1-9][0-9]{0,9}$/
const MSG_ID_RE = /^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$/

/** @type {EventOrigin} */
const NO_ORIGIN = Object.freeze({ kind: '', ref: '', to: '' })

/** The topic's page. */
function topicPath(task) {
  return '/t/' + encodeURIComponent(task)
}

/** The issue's page: the Issues sheet opens the key (utils/note-links.mjs). */
function issuePath(key) {
  return '/issues?issue=' + encodeURIComponent(key)
}

/**
 * A message origin links to its topic with the message focused only when
 * the ref names the topic too, `<task_id>/<msg id>`; a bare msg id is text.
 */
function msgPath(ref) {
  const cut = ref.lastIndexOf('/')
  if (cut <= 0) return ''
  const task = ref.slice(0, cut)
  const msg = ref.slice(cut + 1)
  return TASK_RE.test(task) && MSG_ID_RE.test(msg) ? topicPath(task) + '#' + encodeURIComponent(msg) : ''
}

/**
 * A Workspace or System row's origin. An unknown kind or a blank ref is no
 * origin (kind '').
 * @param {unknown} kind origin_kind
 * @param {unknown} ref origin_ref
 * @returns {EventOrigin}
 */
export function eventOrigin(kind, ref) {
  const k = String(kind || '')
  const r = String(ref || '').trim()
  if (!r) return NO_ORIGIN
  if (k === 'topic') return { kind: 'topic', ref: r, to: TASK_RE.test(r) ? topicPath(r) : '' }
  if (k === 'issue') return { kind: 'issue', ref: r, to: ISSUE_KEY_RE.test(r) ? issuePath(r) : '' }
  if (k === 'msg') return { kind: 'msg', ref: r, to: msgPath(r) }
  if (k === 'component') return { kind: 'component', ref: r, to: '' }
  return NO_ORIGIN
}

/**
 * A Mine row's origin, from its route (with or without a locale prefix):
 * /t/<uuid> a topic, /issues/<KEY> an issue, else the component `source`
 * (no source: the route itself, as text).
 * @param {{ route?: unknown, source?: unknown } | null | undefined} row
 * @returns {EventOrigin}
 */
export function mineOrigin(row) {
  const route = String((row && row.route) || '').trim()
  const segs = route ? productPath(route).split('/').filter(Boolean) : []
  if (segs.length === 2 && segs[0] === 't' && TOPIC_UUID_RE.test(segs[1])) return eventOrigin('topic', segs[1])
  if (segs.length === 2 && segs[0] === 'issues' && ISSUE_KEY_RE.test(segs[1])) return eventOrigin('issue', segs[1])
  const source = String((row && row.source) || '').trim()
  return eventOrigin('component', source || route)
}

/** The origin as one string, for the column's text filter and sort. */
export function eventOriginText(o) {
  return o && o.ref ? o.kind + ' ' + o.ref : ''
}

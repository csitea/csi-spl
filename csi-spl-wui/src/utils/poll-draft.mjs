import { shallowRef } from 'vue'
import { parseAnswer } from './poll.mjs'
import { storageGetJson, storageSetJson } from './prefs.mjs'

/* SPL-9247 (owner HUM-10, t1 66e16d99): what a reader clicked on a poll form
   and has not sent yet. One draft per reader and form, shared by every card
   of that form in the tab (the feed's and the topic pane's) and kept in this
   browser, so a click stays selected over a re-render, a remount and a
   reload. A draft is

     { picks: { <question>: { keys, at, seen } },   clicked options, not posted
       chats: { <question>: { at, seen } },   "Chat about this", no reply yet
       deadline,                              ms the lock-in posts at, 0 none
       failed }                               the last send of it failed

   (`at`: when it was clicked; `seen`: ownNewest() at that moment)
   or null when nothing waits. A piece goes when it is sent (the form drops
   it) or when a row of the reader's own says so (settleDraft); from then on
   the form shows the shared state of utils/poll.mjs formState. */
export const POLL_DRAFTS_KEY = 'spool.poll-drafts'
export const POLL_DRAFT_MAX_AGE_MS = 30 * 24 * 60 * 60 * 1000
export const POLL_DRAFT_MAX_ENTRIES = 50
/* the browser's clock and the hub's may differ by this much */
export const CLOCK_SKEW_MS = 5 * 60 * 1000

const held = new Map()
const keyOf = (human, msgId) => `${human}\n${msgId}`
const isObject = (v) => Boolean(v) && typeof v === 'object' && !Array.isArray(v)

function piecesOf(raw, good) {
  return Object.fromEntries(Object.entries(isObject(raw) ? raw : {})
    .filter(([qi, p]) => /^\d+$/.test(qi) && isObject(p) && Number.isFinite(p.at) && good(p)))
}

/** a well-formed draft, or null when it holds no click */
function cleanDraft(raw) {
  if (!isObject(raw)) return null
  const picks = piecesOf(raw.picks, (p) => Array.isArray(p.keys) && p.keys.every((k) => typeof k === 'string'))
  const chats = piecesOf(raw.chats, () => true)
  const waits = Object.keys(picks).length > 0
  if (!waits && !Object.keys(chats).length) return null
  return { picks, chats, deadline: waits && Number.isFinite(raw.deadline) ? raw.deadline : 0, failed: raw.failed === true }
}

const newestAt = (d) => Math.max(...[...Object.values(d.picks), ...Object.values(d.chats)].map((p) => p.at))

function readAll(store) {
  const all = storageGetJson(POLL_DRAFTS_KEY, {}, store)
  return isObject(all) ? all : {}
}

/* one reader's drafts without the malformed, the old and all but the newest */
function pruned(forms, now) {
  return Object.fromEntries(Object.entries(isObject(forms) ? forms : {})
    .map(([id, raw]) => [id, cleanDraft(raw)])
    .filter(([, d]) => d && now - newestAt(d) <= POLL_DRAFT_MAX_AGE_MS)
    .sort((a, b) => newestAt(b[1]) - newestAt(a[1]))
    .slice(0, POLL_DRAFT_MAX_ENTRIES))
}

/**
 * The shared ref of `human`'s draft of form `msgId`. A lock-in time that
 * passed while no page was open sends nothing by itself: the picks show
 * selected and wait for Send.
 */
export function heldPollDraft(human, msgId, store, now = Date.now()) {
  const key = keyOf(human, msgId)
  let h = held.get(key)
  if (!h) {
    const kept = human && msgId ? pruned(readAll(store)[human], now)[msgId] || null : null
    h = shallowRef(kept && kept.deadline <= now ? { ...kept, deadline: 0 } : kept)
    held.set(key, h)
  }
  return h
}

/** keep `draft` (null: nothing waits) for every card of the form and for a reload */
export function savePollDraft(human, msgId, draft, store, now = Date.now()) {
  const next = cleanDraft(draft)
  heldPollDraft(human, msgId, store, now).value = next
  if (!human || !msgId) return
  const all = readAll(store)
  const forms = pruned(all[human], now)
  if (next) forms[msgId] = next
  else delete forms[msgId]
  if (Object.keys(forms).length) all[human] = forms
  else delete all[human]
  storageSetJson(POLL_DRAFTS_KEY, all, store)
}

/** clicks made before the page knew who reads it become `human`'s */
export function adoptPollDraft(human, msgId, store) {
  const h = held.get(keyOf('', msgId))
  if (!human || !h?.value) return
  savePollDraft(human, msgId, h.value, store)
  h.value = null
}

/** sign-out: the next member in this browser sees none of these clicks */
export function clearPollDrafts(human, store) {
  for (const h of held.values()) h.value = null
  held.clear()
  const all = readAll(store)
  if (!human || !(human in all)) return
  delete all[human]
  storageSetJson(POLL_DRAFTS_KEY, all, store)
}

/**
 * The time (ms) of the newest reply of `human`'s to the form among `rows`, 0
 * when none: a reply the reader saw before a click never ends that click.
 */
export function ownNewest(rows, msgId, human) {
  let newest = 0
  for (const r of rows || []) {
    if (!human || !r || String(r.from || '') !== String(human) || parseAnswer(r.body)?.msgId !== String(msgId)) continue
    newest = Math.max(newest, Date.parse(String(r.ts || '')) || 0)
  }
  return newest
}

/* does this answer of the reader's end the waiting click `p` on question
   `qi`? The same keys: it is that click, sent (a reload came between). Other
   keys: only when clearly later than the click (another device); an answer
   still on its way when the reader clicked again is not. */
function endedByAnswer(p, keys, ts, waiting) {
  if (ts <= (p.seen || 0)) return false
  if (ts > p.at + CLOCK_SKEW_MS) return true
  return !waiting && Array.isArray(p.keys) && ts > p.at - CLOCK_SKEW_MS && p.keys.join() === keys.join()
}

/**
 * `draft` without the pieces the reader's own rows have ended (the same
 * object when none): a waiting chat by a chat reply to its question, a
 * waiting pick by the answer that holds it. Rows of others end nothing.
 */
export function settlePollDraft(poll, draft, rows, msgId, human) {
  if (!draft || !human) return draft
  const picks = { ...draft.picks }
  const chats = { ...draft.chats }
  for (const r of rows || []) {
    const a = r && String(r.from || '') === String(human) ? parseAnswer(r.body) : null
    if (!a || a.msgId !== String(msgId)) continue
    /* a row with no ts yet is our own, on its way */
    const ts = Date.parse(String(r.ts || '')) || Infinity
    if (a.chat) {
      const qi = Math.max(0, poll.questions.findIndex((q) => q.text && q.text === a.quote))
      if (chats[qi] && ts > (chats[qi].seen || 0) && ts > chats[qi].at - CLOCK_SKEW_MS) delete chats[qi]
      continue
    }
    if (ts === Infinity) continue
    for (const [n, keys] of Object.entries(a.picks)) {
      const qi = Number(n) - 1
      if (picks[qi] && endedByAnswer(picks[qi], keys, ts, draft.deadline > 0)) delete picks[qi]
      /* a checkbox answer names every question, so it says nothing of a chat */
      if (!poll.multi && chats[qi] && endedByAnswer(chats[qi], keys, ts, true)) delete chats[qi]
    }
  }
  const same = Object.keys(picks).length === Object.keys(draft.picks).length && Object.keys(chats).length === Object.keys(draft.chats).length
  return same ? draft : cleanDraft({ ...draft, picks, chats })
}

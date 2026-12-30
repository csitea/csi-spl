// csi-spl-wui/src/utils/loops-yaml.mjs
//
// Spec 182 section 13 (SPL-9876; HUM-10, t1 4d943c08 msgs 81d8d4c5,
// 06d1a48d "not json file , yaml file" and 48148cfd "should be working for
// the channels as well"): a list of loops as one YAML file, and such a file
// checked before anything is written. It takes loop rows and the limits,
// never a topic or a channel, so the channel loops dialog (spec 182 C3)
// calls it unchanged with its own rows and `max`.
//
//   version: 1
//   loops:
//     - prompt: |-
//         <the prompt, as written>
//       triggers:
//         - every_n_minutes
//       interval_min: 30
//       paused: false
//
// The field names are the loop JSON's (spec 182 7.1.2). Only what the form
// sets is written: no id, author, workspace or run state. The order of the
// list is the loops' order. js-yaml is imported on the first export or
// import, so the dialog's own chunk does not carry it; CORE_SCHEMA knows
// plain values only (no custom tag, no date, no code).

import { LOOP_DAILY, LOOP_EVERY_N, LOOP_IDLE, LOOP_KEYS, LOOP_KEYWORD, LOOP_TIMED, loopBody, loopFormError } from './topic-loops.mjs'

export const LOOPS_YAML_VERSION = 1
/** A bigger file is refused unread (its limit in MB, for the message, beside it): about 600 loops of the longest prompt. */
export const LOOPS_FILE_MB = 5
export const LOOPS_FILE_BYTES = LOOPS_FILE_MB * 1024 * 1024

const KEY = 'feed.loops_file.'
const ALL = Object.freeze([...LOOP_KEYS])
/* field -> [its type, the triggers it belongs to] */
const FIELDS = Object.freeze({
  prompt: ['string', ALL],
  interval_min: ['number', [LOOP_EVERY_N]],
  keyword: ['string', [LOOP_KEYWORD]],
  idle_min: ['number', [LOOP_IDLE]],
  daily_at: ['string', [LOOP_DAILY]],
  daily_tz: ['string', [LOOP_DAILY, ...LOOP_TIMED]],
  window_from: ['string', LOOP_TIMED],
  window_to: ['string', LOOP_TIMED],
  workdays_only: ['boolean', LOOP_TIMED],
  silent: ['boolean', ALL],
  paused: ['boolean', ALL],
})

/**
 * One loop row (the hub's JSON) as its file entry: the form's fields only,
 * each only when it says something, in one fixed order.
 */
export function loopConfig(loop) {
  const l = loop && typeof loop === 'object' ? loop : {}
  const triggers = LOOP_KEYS.filter((k) => Array.isArray(l.triggers) && l.triggers.includes(k))
  const out = { prompt: String(l.prompt ?? '').trim(), triggers }
  for (const k of ['interval_min', 'keyword', 'idle_min', 'daily_at', 'window_from', 'window_to']) if (l[k]) out[k] = l[k]
  if (l.workdays_only === true) out.workdays_only = true
  if (out.daily_at || out.window_from || out.workdays_only) out.daily_tz = l.daily_tz || 'UTC'
  if (l.silent === true) out.silent = true
  out.paused = l.state === 'paused' || l.paused === true
  return out
}

/** The loops as the text of the file; a prompt of several lines is a block scalar. */
export async function loopsToYaml(loops) {
  const { dump, CORE_SCHEMA } = await import('js-yaml')
  return dump({ version: LOOPS_YAML_VERSION, loops: loops.map(loopConfig) }, { schema: CORE_SCHEMA, lineWidth: -1, noRefs: true })
}

/** `<channel>-<topic8>-loops.yaml`; a direct message names no person, so only a plain channel name goes in. */
export function loopsFileName(channel, id) {
  const name = String(channel ?? '')
  const plain = /^[\p{L}\p{N}][\p{L}\p{N}._-]*$/u.test(name) ? name : ''
  return [plain, String(id ?? '').slice(0, 8), 'loops'].filter(Boolean).join('-') + '.yaml'
}

/**
 * The text of a file -> its raw entries, or why the whole file is refused
 * as [i18n key, params]: not YAML, another version, no list.
 */
export async function loopsFromYaml(text) {
  const { load, CORE_SCHEMA } = await import('js-yaml')
  let doc
  try {
    doc = load(String(text), { schema: CORE_SCHEMA })
  } catch {
    return { error: [KEY + 'err_yaml', {}], entries: [] }
  }
  if (!doc || typeof doc !== 'object' || doc.version !== LOOPS_YAML_VERSION) {
    return { error: [KEY + 'err_version', { version: LOOPS_YAML_VERSION }], entries: [] }
  }
  if (!Array.isArray(doc.loops) || !doc.loops.length) return { error: [KEY + 'err_loops', {}], entries: [] }
  return { error: null, entries: doc.loops }
}

/** The first field of an entry that is unknown, of the wrong type or not its trigger's; '' when none. */
function badField(e) {
  if (!Array.isArray(e.triggers) || e.triggers.some((k) => !LOOP_KEYS.includes(k))) return 'triggers'
  for (const k of Object.keys(e)) {
    if (k === 'triggers') continue
    const rule = Object.hasOwn(FIELDS, k) ? FIELDS[k] : null
    if (!rule || typeof e[k] !== rule[0] || !rule[1].some((t) => e.triggers.includes(t))) return k
  }
  return ''
}

/** An entry as the dialog's form, so the form's own rules judge it. */
function entryForm(e) {
  return {
    prompt: e.prompt, trigger: e.triggers.length === 1 ? e.triggers[0] : '', interval: e.interval_min, keyword: e.keyword,
    idle: e.idle_min, dailyAt: e.daily_at, dailyTz: e.daily_tz ?? 'UTC', workdays: e.workdays_only === true,
    windowOn: e.window_from !== undefined || e.window_to !== undefined, windowFrom: e.window_from, windowTo: e.window_to,
    silent: e.silent === true,
  }
}

/** Why an entry is no loop, as [i18n key, params]; null when it is one. */
function entryError(e) {
  if (!e || typeof e !== 'object' || Array.isArray(e)) return [KEY + 'reason_field', { field: 'loops' }]
  const field = badField(e)
  if (field) return [KEY + 'reason_field', { field }]
  const rule = loopFormError(entryForm(e))
  return rule ? [rule, {}] : null
}

/* the same loop, on or paused: a second copy would run the prompt twice */
const sameKey = (c) => JSON.stringify({ ...c, paused: false })

/**
 * What an import of `entries` would do, in file order, nothing written:
 * `add` the loops to add (`body` is the add route's, `paused` asks for a
 * pause after it), `skip` the others with their reason.
 *
 * @param {unknown[]} entries loopsFromYaml's
 * @param {{ existing?: unknown[], max?: number }} [limits] the list now, and the most loops it may hold (none: no ceiling)
 */
export function planLoopImport(entries, { existing = [], max = Infinity } = {}) {
  const seen = new Set(existing.map((l) => sameKey(loopConfig(l))))
  const add = []
  const skip = []
  for (const e of entries) {
    const bad = entryError(e)
    const config = loopConfig(e)
    if (bad) skip.push({ config, reason: bad })
    else if (seen.has(sameKey(config))) skip.push({ config, reason: [KEY + 'reason_duplicate', {}] })
    else if (existing.length + add.length >= max) skip.push({ config, reason: [KEY + 'reason_max', { max }] })
    else {
      seen.add(sameKey(config))
      add.push({ config, body: loopBody(entryForm(e)), paused: config.paused })
    }
  }
  return { add, skip }
}

/**
 * Writes a plan's loops one by one, in order: `addLoop(body)` answers the
 * new row, `pauseLoop(row)` pauses it. It stops at the first refusal and
 * says how many went in and which one did not.
 */
export async function runLoopImport(add, { addLoop, pauseLoop }) {
  let done = 0
  for (const item of add) {
    try {
      const row = await addLoop(item.body)
      if (item.paused) await pauseLoop(row)
    } catch (cause) {
      return { done, failed: item, cause }
    }
    done++
  }
  return { done, failed: null, cause: null }
}

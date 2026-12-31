/**
 * Tenant settings (SPL-1037, specs/046), the section pages' helpers: the
 * body readers, the responder id rule, the error words. The entry gate and
 * the section list are tenant-settings-nav.ts (the sidebar and the avatar
 * menu load it eagerly; this file only rides with the lazy pages). Node
 * tests import this file.
 */

import { isWritableAgentId } from './agent-id.mjs'

const str = (v) => (typeof v === 'string' ? v : '')

/** A GET/PATCH /v1/tenant/settings body with safe types. */
export function normalizeTenantSettings(body) {
  const b = body && typeof body === 'object' ? body : {}
  return {
    tenantId: str(b.tenant_id),
    displayName: str(b.display_name),
    defaultLocale: str(b.default_locale),
    responders: (Array.isArray(b.responders) ? b.responders : []).filter((r) => typeof r === 'string' && r),
    maxResponders: Number.isInteger(b.max_responders) && b.max_responders > 0 ? b.max_responders : 20,
    /* W16 (spec 047): '' when the hub keeps no issues (the field hides) */
    issuePrefix: str(b.issue_prefix),
    /* CLE-77819: "Who can archive topics"; an absent / unknown value is the default */
    topicArchivePolicy: TOPIC_ARCHIVE_POLICY_OPTIONS.includes(b.topic_archive_policy) ? b.topic_archive_policy : 'everyone',
    /* rdb 0109: a guideline. Absent, junk or a sum other than 100 is the default. */
    agentSplit: agentSplitOf(b.agent_split),
    /* spec 184 row W1: the workspace's model per vendor and kind (an empty cell reads as the cnf) */
    agentModels: agentModelsOf(b.agent_models),
    /* spec 202 row W2: the document languages turned on; null when the hub sends none (the list hides) */
    docLocales: Array.isArray(b.doc_locales) ? b.doc_locales.filter((c) => typeof c === 'string' && c) : null,
  }
}

/** The PATCH that turns one document language on or off: the hub replaces the whole list (spec 202 row S1). */
export function docLocalesPatch(list, code, on) {
  const rest = list.filter((c) => c !== code)
  return { doc_locales: on ? [...rest, code] : rest }
}

/** CLE-77819: the "Who can archive topics" choices, in the order General lists them. */
export const TOPIC_ARCHIVE_POLICY_OPTIONS = Object.freeze(['everyone', 'admins', 'starter'])

/** Vendor kinds, in the order the settings page lists them. */
export const AGENT_SPLIT_KINDS = Object.freeze(['claude', 'grok', 'agy', 'qwen', 'mistral', 'codex'])

/** Owner's current split. qwen, mistral (spec 110) and codex (spec 161, rdb 0283) are 0 so the six sum to 100. */
export const DEFAULT_AGENT_SPLIT = Object.freeze({ claude: 40, grok: 50, agy: 10, qwen: 0, mistral: 0, codex: 0 })

/**
 * Six whole-number shares that sum to 100 (the hub refuses four, spec 110). Anything else (absent, a
 * fraction, a share outside 0..100, a sum other than 100) is the default. codex left out (a hub
 * before rdb 0283, SPL-5454) reads as 0.
 */
export function agentSplitOf(raw) {
  const src = raw && typeof raw === 'object' ? raw : null
  if (!src) return { ...DEFAULT_AGENT_SPLIT }
  const out = {}
  for (const k of AGENT_SPLIT_KINDS) {
    const n = k === 'codex' && src[k] === undefined ? 0 : src[k]
    if (!Number.isInteger(n) || n < 0 || n > 100) return { ...DEFAULT_AGENT_SPLIT }
    out[k] = n
  }
  const sum = AGENT_SPLIT_KINDS.reduce((total, k) => total + out[k], 0)
  return sum === 100 ? out : { ...DEFAULT_AGENT_SPLIT }
}

/** The issue key prefix as the hub stores it (upper-cased), or '' when the hub would refuse it. */
export function issuePrefixOf(s) {
  const v = String(s || '').trim().toUpperCase()
  return /^[A-Z][A-Z0-9]{0,9}$/.test(v) ? v : ''
}

/** A GET /v1/tenant/channels body → rows with safe types, default channels first, then by name. */
export function normalizeTenantChannels(body) {
  const b = body && typeof body === 'object' ? body : {}
  const rows = (Array.isArray(b.channels) ? b.channels : []).filter((c) => c && str(c.channel)).map((c) => ({
    channel: c.channel,
    name: str(c.name) || c.channel,
    description: str(c.description),
    visibility: c.visibility === 'default' ? 'default' : 'members',
    members: Number(c.members) || 0,
    agents: Number(c.agents) || 0,
    messages: Number(c.messages) || 0,
    noFallback: c.no_fallback === true,
    createdBy: str(c.created_by),
    lastTs: str(c.last_ts),
    archivable: c.archivable === true,
    /* spec 164 B6: [] = any box of the workspace (the default) */
    boxPins: boxIdsOf(c.box_pins),
  }))
  rows.sort((a, b) => (a.visibility === b.visibility ? a.name.localeCompare(b.name) : a.visibility === 'default' ? -1 : 1))
  return rows
}

/** An agent id the hub accepts as a responder (c-004; CLE-01 until LEGACY_ID_UNTIL); never a HUM-*. */
export function validResponderId(s) {
  return isWritableAgentId(String(s || '').trim())
}

/** Move item i of list by delta (-1 up, +1 down); a new array, unchanged when out of range. */
export function moveItem(list, i, delta) {
  const out = list.slice()
  const j = i + delta
  if (i < 0 || i >= out.length || j < 0 || j >= out.length) return out
  ;[out[i], out[j]] = [out[j], out[i]]
  return out
}

/** The i18n key for a failed tenant-settings call's hub token. */
export function tenantSettingsErrorKey(err) {
  const token = err && typeof err.token === 'string' ? err.token : ''
  const known = ['forbidden', 'bad_setting', 'bad_split', 'bad_model', 'bad_responder', 'channel_public', 'unknown_channel', 'shared_account', 'bad_name', 'bad_locale', 'last_admin', 'last_owner', 'self']
  return 'tenant_settings.error.' + (known.includes(token) ? token : 'generic')
}

/**
 * SPL-1856: does a refused Marketing part say why, in ONE plain line, instead
 * of hiding? The switch says 404 (outside the cnf allow-list: the hub answers
 * it before any role check); the Publish list says 403 (not the owner who
 * connected LinkedIn). The list's own 404 (outside the allow-list, or switched
 * off) stays hidden: the switch already says it. The lines' i18n keys stay in
 * the components: this file is reachable from the first screen, and a key
 * named here would ride in the core catalogue.
 */
export function marketingSaysWhy(part, err) {
  const status = err && typeof err === 'object' ? err.status : 0
  return (part === 'switch' && status === 404) || (part === 'publish' && status === 403)
}

/** spec 115 (rdb 0163, 0178): the task kinds, in the order the Vendor split table lists them. */
export const SPLIT_TASK_KINDS = Object.freeze(['specs_and_docs', 'tests', 'simple_coding', 'complex_coding', 'i18n', 'secret', 'orchestration'])

/** The secret-class kinds and the only vendors they may weigh or name as the backup (the data rule;
 * agy: owner HUM-10, t1 bc110159, msgs 6bc5e849, b846aec4, rdb 0364). */
const SPLIT_SECRET_KINDS = Object.freeze(['secret', 'orchestration'])
const SPLIT_SECRET_VENDORS = Object.freeze(['claude', 'grok', 'mistral', 'agy'])

/** spec 115 section 2: the row of a kind the workspace has not set (cnf
 * env.box.agent_split_by_kind, the one source; mistral writes no code, owner
 * msg 91bf8278; agy takes grok's coding share, owner msg dc673043; codex
 * takes 15 of claude's in tests and simple_coding, owner msg ea50c4b0). */
export const DEFAULT_SPLIT_KINDS = Object.freeze({
  specs_and_docs: { weights: { claude: 5, grok: 0, agy: 80, qwen: 0, mistral: 15, codex: 0 }, backup: 'claude' },
  tests: { weights: { claude: 70, grok: 0, agy: 15, qwen: 0, mistral: 0, codex: 15 }, backup: 'agy' },
  simple_coding: { weights: { claude: 44, grok: 0, agy: 41, qwen: 0, mistral: 0, codex: 15 }, backup: 'agy' },
  complex_coding: { weights: { claude: 90, grok: 0, agy: 10, qwen: 0, mistral: 0, codex: 0 }, backup: 'agy' },
  i18n: { weights: { claude: 0, grok: 0, agy: 100, qwen: 0, mistral: 0, codex: 0 }, backup: 'claude' },
  secret: { weights: { claude: 100, grok: 0, agy: 0, qwen: 0, mistral: 0, codex: 0 }, backup: 'grok' },
  orchestration: { weights: { claude: 100, grok: 0, agy: 0, qwen: 0, mistral: 0, codex: 0 }, backup: 'grok' },
  reporting: { weights: { claude: 0, grok: 0, agy: 100, qwen: 0, mistral: 0, codex: 0 }, backup: 'claude' },
  code_review: { weights: { claude: 0, grok: 0, agy: 100, qwen: 0, mistral: 0, codex: 0 }, backup: 'claude' },
})

/* spec 115 section 13 (SPL-7253): Vendor split -> Code reviews. The
   code_review row (the reviewer shares, the author's own vendor never drawn,
   and the backup) and the review policy. The defaults are today's rule
   (owner HUM-10 msg 10ce89de, poll 0ad69890 answer T): agy 100, backup
   claude, no same-vendor fallback, an exception lasts 24 h. */

/** The code reviews row's kind (store.SplitReviewKind). */
export const SPLIT_REVIEW_KIND = 'code_review'

/** The review policy of a workspace that has not set it (cnf env.box.agent_split_review). */
export const DEFAULT_REVIEW_POLICY = Object.freeze({ same_vendor_fallback: false, exception_hours: 24 })

/** An owner's same-vendor exception lasts 1..REVIEW_POLICY_MAX_HOURS hours. */
export const REVIEW_POLICY_MAX_HOURS = 168

/** The vendor with the strict highest weight, '' on a tie. */
export function splitMainOf(weights) {
  let main = ''
  let top = -1
  let tie = false
  for (const v of AGENT_SPLIT_KINDS) {
    const w = weights[v]
    if (w > top) { main = v; top = w; tie = false } else if (w === top) tie = true
  }
  return tie ? '' : main
}

/**
 * The first spec 115 section 2 rule a row breaks, as its i18n key suffix
 * (split_rule_<x>), or '' when the hub would take it: whole numbers 0..100
 * summing to 100 ('sum'), one strict main ('tie'), a backup other than the
 * main ('backup'), only claude, grok, mistral or agy in secret and
 * orchestration ('secret'). agy may code (owner msg dc673043, rdb 0262) and
 * take secrets (msgs 6bc5e849, b846aec4, rdb 0364). The hub checks the same.
 */
export function splitKindRule(kind, weights, backup) {
  let sum = 0
  for (const v of AGENT_SPLIT_KINDS) {
    const n = weights[v]
    if (!Number.isInteger(n) || n < 0 || n > 100) return 'sum'
    sum += n
  }
  if (sum !== 100) return 'sum'
  const main = splitMainOf(weights)
  if (!main) return 'tie'
  if (!AGENT_SPLIT_KINDS.includes(backup) || backup === main) return 'backup'
  if (SPLIT_SECRET_KINDS.includes(kind) && (AGENT_SPLIT_KINDS.some((v) => !SPLIT_SECRET_VENDORS.includes(v) && weights[v] > 0) || !SPLIT_SECRET_VENDORS.includes(backup))) return 'secret'
  /* mistral sits on no review (owner HUM-10, t1 91992830, msgs 65a45673, 591ca574) */
  if (kind === SPLIT_REVIEW_KIND && (weights.mistral > 0 || backup === 'mistral')) return 'review_mistral'
  return ''
}

/** The review policy rule a value breaks ('hours'), or '' when the hub takes it. */
export function reviewPolicyRule(hours) {
  return Number.isInteger(hours) && hours >= 1 && hours <= REVIEW_POLICY_MAX_HOURS ? '' : 'hours'
}

/**
 * A GET/PATCH /v1/agent-split body → the Code reviews section: its
 * code_review row (as normalizeAgentSplitKinds reads a row) and its policy.
 * An absent or broken part reads as its default, unset.
 */
export function normalizeCodeReviews(body) {
  const b = body && typeof body === 'object' ? body : {}
  const src = (Array.isArray(b.kinds) ? b.kinds : []).find((k) => k && typeof k === 'object' && k.kind === SPLIT_REVIEW_KIND)
  const row = splitRowOf(SPLIT_REVIEW_KIND, src)
  const p = b.review_policy && typeof b.review_policy === 'object' ? b.review_policy : null
  const ok = p && typeof p.same_vendor_fallback === 'boolean' && !reviewPolicyRule(p.exception_hours)
  const policy = ok
    ? { sameVendorFallback: p.same_vendor_fallback, exceptionHours: p.exception_hours, set: p.set === true, updatedBy: str(p.updated_by), updatedAt: str(p.updated_at) }
    : { sameVendorFallback: DEFAULT_REVIEW_POLICY.same_vendor_fallback, exceptionHours: DEFAULT_REVIEW_POLICY.exception_hours, set: false, updatedBy: '', updatedAt: '' }
  return { row, policy }
}

/** One kind's row from its body entry; absent or broken → the default, unset. */
function splitRowOf(kind, src) {
  const weights = {}
  for (const v of AGENT_SPLIT_KINDS) weights[v] = src && src.weights && typeof src.weights === 'object' ? src.weights[v] ?? 0 : 0
  const backup = src ? str(src.backup) : ''
  if (!src || splitKindRule(kind, weights, backup)) {
    const d = DEFAULT_SPLIT_KINDS[kind]
    return { kind, weights: { ...d.weights }, backup: d.backup, main: splitMainOf(d.weights), set: false, updatedBy: '', updatedAt: '' }
  }
  return { kind, weights, backup, main: splitMainOf(weights), set: src.set === true, updatedBy: str(src.updated_by), updatedAt: str(src.updated_at) }
}

/**
 * A GET/PATCH /v1/agent-split body → one row per kind of SPLIT_TASK_KINDS,
 * in order. A kind absent or broken in the body reads as its default, unset.
 */
export function normalizeAgentSplitKinds(body) {
  const b = body && typeof body === 'object' ? body : {}
  const got = {}
  for (const k of Array.isArray(b.kinds) ? b.kinds : []) {
    if (k && typeof k === 'object' && SPLIT_TASK_KINDS.includes(k.kind)) got[k.kind] = k
  }
  return SPLIT_TASK_KINDS.map((kind) => splitRowOf(kind, got[kind]))
}

/* spec 164 row B6 (SPL-5560): a channel's box pins. No pin = any box of the
   workspace (owner HUM-10, t1 021d4921 msg 6b6d092c); an admin may fix a
   channel to some of the workspace's pinned boxes. */

/** A list of box ids, trimmed, deduped and sorted; anything else is []. */
export function boxIdsOf(list) {
  const ids = (Array.isArray(list) ? list : []).filter((b) => typeof b === 'string').map((b) => b.trim()).filter(Boolean)
  return [...new Set(ids)].sort()
}

/** A GET /v1/pins body ({ pins: [{ box_id, pubkey }] }) → the workspace's box ids. */
export function workspaceBoxIds(body) {
  const pins = body && typeof body === 'object' && Array.isArray(body.pins) ? body.pins : []
  return boxIdsOf(pins.map((p) => (p && typeof p === 'object' ? p.box_id : '')))
}

/** A GET/PUT /v1/channels/{channel}/box-pins body → { boxPins, pinned }. */
export function normalizeChannelBoxPins(body) {
  const boxPins = boxIdsOf(body && typeof body === 'object' ? body.box_pins : [])
  return { boxPins, pinned: boxPins.length > 0 }
}

/**
 * A channel's pins from a GET /v1/tenant/channels body (the admin view, spec
 * 164 4.2.3): how a tenant.settings admin who is not a member of a private
 * channel reads them, since its GET box-pins answers 404. null = not listed.
 */
export function tenantChannelBoxPins(body, channel) {
  const rows = body && typeof body === 'object' && Array.isArray(body.channels) ? body.channels : []
  const row = rows.find((c) => c && typeof c === 'object' && c.channel === channel)
  return row ? boxIdsOf(row.box_pins) : null
}

/**
 * The boxes the dialog offers: every pinned box of the workspace, plus a
 * channel pin whose box left the workspace (so the admin sees and can drop it).
 */
export function channelBoxChoices(workspace, pinned) {
  return boxIdsOf([...boxIdsOf(workspace), ...boxIdsOf(pinned)])
}

/** The box_pins a save sends: [] for "any box", else the ticked boxes. */
export function channelBoxPinsBody(anyBox, ticked) {
  return { box_pins: anyBox ? [] : boxIdsOf(ticked) }
}

/** The i18n key for a refused box-pin call's hub token (the default channels' refusal included). */
export function channelBoxPinsErrorKey(err) {
  const token = err && typeof err.token === 'string' ? err.token : ''
  const known = ['channel_default_unpinnable', 'unknown_box', 'unknown_channel', 'forbidden']
  return 'channels.properties.boxes_error.' + (known.includes(token) ? token : 'generic')
}

/**
 * The i18n key for a failed read of the dialog's Boxes (SPL-5589): a refusal
 * the hub names says why in words; only an unknown cause (no hub answer, e.g.
 * a network or CORS failure) keeps the bare "could not be loaded" line.
 */
export function channelBoxesLoadErrorKey(err) {
  const token = err && typeof err.token === 'string' ? err.token : ''
  return 'channels.properties.boxes_error.' + (token === 'unknown_channel' ? token : 'load')
}

/* spec 184 row W1 (SPL-6725): the default model per vendor and task kind,
   the workspace override of cnf env.box.agent_model (owner HUM-10 msg
   0d33aa83, Q1 bo, Q2 bo). The hub (rdb 0309, contract 7.1.5) checks the
   same syntax and answers 400 bad_model. */

/** The model syntax of spec 184 7.1.2: no space, no quote. */
export const AGENT_MODEL_RX = /^[A-Za-z0-9._:/-]{1,80}$/

/** The kinds a model cell is set for: '*' (every kind, the vendor default) first, then the split kinds. */
export const AGENT_MODEL_KINDS = Object.freeze(['*', ...SPLIT_TASK_KINDS])

/** '' (the CLI default) or a model the hub would take; the text is trimmed first. */
export function agentModelValid(s) {
  const v = String(s ?? '').trim()
  return v === '' || AGENT_MODEL_RX.test(v)
}

/** GET /v1/tenant/settings agent_models ([{vendor, kind, model}]) → { <vendor>: { <kind>: model } }; junk rows are dropped. */
export function agentModelsOf(list) {
  const out = Object.fromEntries(AGENT_SPLIT_KINDS.map((v) => [v, {}]))
  for (const r of Array.isArray(list) ? list : []) {
    if (!r || typeof r !== 'object' || !AGENT_SPLIT_KINDS.includes(r.vendor) || !AGENT_MODEL_KINDS.includes(r.kind)) continue
    if (typeof r.model === 'string' && AGENT_MODEL_RX.test(r.model)) out[r.vendor][r.kind] = r.model
  }
  return out
}

/**
 * The agent_models of a PATCH: each cell that differs from what the hub
 * holds, '' dropping it (it then reads as the cnf). null when nothing
 * changed. A cell outside the syntax throws (token bad_model), so nothing
 * is sent.
 */
export function agentModelsPatchOf(stored, edited) {
  const out = {}
  for (const v of AGENT_SPLIT_KINDS) {
    for (const k of AGENT_MODEL_KINDS) {
      const was = stored?.[v]?.[k] ?? ''
      const now = String(edited?.[v]?.[k] ?? '').trim()
      if (now === was) continue
      if (!agentModelValid(now)) {
        const e = new Error(`bad model ${v}/${k}`)
        e.token = 'bad_model'
        throw e
      }
      ;(out[v] ||= {})[k] = now
    }
  }
  return Object.keys(out).length ? out : null
}

/**
 * GET /v1/tenant/agent-model-readings → per vendor the newest reading of any
 * box ({ box, cliVersion, models, readAt }). A display only (N1): the
 * launcher checks the model live at spawn.
 */
export function agentModelReadingsOf(body) {
  const rows = body && typeof body === 'object' && Array.isArray(body.readings) ? body.readings : []
  const out = {}
  for (const r of rows) {
    if (!r || typeof r !== 'object' || !AGENT_SPLIT_KINDS.includes(r.vendor) || !str(r.read_at)) continue
    const cur = out[r.vendor]
    if (cur && Date.parse(cur.readAt) >= Date.parse(r.read_at)) continue
    const models = (Array.isArray(r.models) ? r.models : []).filter((m) => typeof m === 'string' && AGENT_MODEL_RX.test(m))
    out[r.vendor] = { box: str(r.box), cliVersion: str(r.cli_version), models: [...new Set(models)], readAt: r.read_at }
  }
  return out
}

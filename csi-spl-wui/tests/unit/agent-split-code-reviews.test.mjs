// spec 115 section 13 (SPL-7253): Tenant settings -> Vendor split -> Code
// reviews, WUI side - the body reader, the rules the section checks before
// Save (the hub checks the same), the mock hub, the defaults against the cnf
// (env.box.agent_split_review), and the page wiring.
//   The defaults are today's rule (owner HUM-10 msg 10ce89de, answer T):
//   agy 100, backup claude, no same-vendor fallback, 24 h. Saving unchanged
//   changes nothing: Save is off until a value differs from the stored one,
//   and only the changed part is sent. CONTROLS: mistral as a share or the
//   backup is refused (owner msgs 65a45673, 591ca574) by the rule and the
//   mock; hours 0 / 169 / 1.5 are refused.
// Run: node tests/unit/agent-split-code-reviews.test.mjs
import { readFileSync } from 'node:fs'
import { AGENT_SPLIT_KINDS, DEFAULT_REVIEW_POLICY, DEFAULT_SPLIT_KINDS, normalizeCodeReviews, REVIEW_POLICY_MAX_HOURS, reviewPolicyRule, SPLIT_REVIEW_KIND, splitKindRule } from '../../src/utils/tenant-settings.mjs'
import { createMockTenant } from '../../src/utils/tenant-settings-mock.mjs'

let failed = 0
const ok = (name, cond, why = '') => { if (cond) console.log(`  OK   ${name}`); else { failed++; console.log(`  FAIL ${name} ${why}`) } }
const throws = (fn, token) => { try { fn(); return false } catch (e) { return e.token === token } }
const w = (o) => ({ claude: 0, grok: 0, agy: 0, qwen: 0, mistral: 0, codex: 0, ...o })
const rowText = (r) => AGENT_SPLIT_KINDS.map((v) => `${v}=${r.weights[v]}`).join(' ') + ` backup=${r.backup}`

console.log('agent-split-code-reviews')

// --- the defaults: today's rule ---------------------------------------------
ok('the kind is code_review', SPLIT_REVIEW_KIND === 'code_review')
ok('the default row is agy 100, backup claude', rowText(DEFAULT_SPLIT_KINDS.code_review) === rowText({ weights: w({ agy: 100 }), backup: 'claude' }))
ok('the default policy is no fallback, 24 h', DEFAULT_REVIEW_POLICY.same_vendor_fallback === false && DEFAULT_REVIEW_POLICY.exception_hours === 24)
ok('the max is a week', REVIEW_POLICY_MAX_HOURS === 168)

// --- the body reader --------------------------------------------------------
const fresh = normalizeCodeReviews({})
ok('an empty body reads the default row, unset', fresh.row.kind === 'code_review' && fresh.row.main === 'agy' && fresh.row.backup === 'claude' && !fresh.row.set)
ok('an empty body reads the default policy, unset', !fresh.policy.sameVendorFallback && fresh.policy.exceptionHours === 24 && !fresh.policy.set)
const owner = normalizeCodeReviews({
  kinds: [{ kind: 'tests', weights: { claude: 100 }, backup: 'agy' }, { kind: 'code_review', weights: { agy: 70, grok: 30 }, backup: 'claude', set: true, updated_by: 'HUM-10' }],
  review_policy: { same_vendor_fallback: true, exception_hours: 48, set: true, updated_by: 'HUM-10' },
})
ok("the owner's numbers read back (msg 01c4012c)", owner.row.set && owner.row.weights.agy === 70 && owner.row.weights.grok === 30 && owner.row.main === 'agy' && owner.row.updatedBy === 'HUM-10')
ok('a set policy reads back', owner.policy.set && owner.policy.sameVendorFallback && owner.policy.exceptionHours === 48)
ok('CONTROL: a mistral row in the body reads as the default',
  normalizeCodeReviews({ kinds: [{ kind: 'code_review', weights: { agy: 90, mistral: 10 }, backup: 'claude', set: true }] }).row.weights.mistral === 0)
ok('a broken policy reads as the default', normalizeCodeReviews({ review_policy: { same_vendor_fallback: 'yes', exception_hours: 999 } }).policy.exceptionHours === 24)

// --- the rules --------------------------------------------------------------
ok('the default row passes', splitKindRule('code_review', DEFAULT_SPLIT_KINDS.code_review.weights, 'claude') === '')
ok("the owner's numbers pass", splitKindRule('code_review', w({ agy: 70, grok: 30 }), 'claude') === '')
ok('CONTROL: mistral as a share is refused', splitKindRule('code_review', w({ agy: 90, mistral: 10 }), 'claude') === 'review_mistral')
ok('mistral as the backup is refused', splitKindRule('code_review', w({ agy: 100 }), 'mistral') === 'review_mistral')
ok('mistral stays allowed in specs_and_docs', splitKindRule('specs_and_docs', DEFAULT_SPLIT_KINDS.specs_and_docs.weights, 'claude') === '')
ok('the split rules hold (a tie)', splitKindRule('code_review', w({ agy: 50, grok: 50 }), 'claude') === 'tie')
for (const h of [1, 24, 168]) ok(`hours ${h} pass`, reviewPolicyRule(h) === '')
for (const h of [0, 169, 1.5, NaN, '24']) ok(`CONTROL: hours ${String(h)} are refused`, reviewPolicyRule(h) === 'hours')

// --- the defaults are cnf ---------------------------------------------------
{
  const text = readFileSync(new URL('../../../csi-spl-cnf/csi-spl/all.env.yaml', import.meta.url), 'utf8')
  const block = text.split(/^\s+agent_split_review:\s*$/m)[1] || ''
  const row = block.match(/^\s+code_review:\s*\{(.*)\}/m)
  const kv = row ? Object.fromEntries(row[1].split(',').map((p) => p.split(':').map((x) => x.trim()))) : {}
  const cnfRow = AGENT_SPLIT_KINDS.map((v) => `${v}=${Number(kv[v] ?? 0)}`).join(' ') + ` backup=${kv.backup}`
  ok('the code_review default is the cnf row', cnfRow === rowText(DEFAULT_SPLIT_KINDS.code_review), cnfRow)
  const fb = block.match(/^\s+same_vendor_fallback:\s*(true|false)/m)
  const hr = block.match(/^\s+exception_hours:\s*(\d+)/m)
  ok('the policy default is the cnf', fb && hr && (fb[1] === 'true') === DEFAULT_REVIEW_POLICY.same_vendor_fallback && Number(hr[1]) === DEFAULT_REVIEW_POLICY.exception_hours)
}

// --- the mock hub -----------------------------------------------------------
{
  const m = createMockTenant()
  const cr = (b) => b.kinds.find((k) => k.kind === 'code_review')
  const first = m.splitKinds()
  ok('mock: code_review and the policy are served, unset', cr(first) && !cr(first).set && first.review_policy && !first.review_policy.set && first.review_policy.exception_hours === 24)
  const same = m.patchSplitKinds({ kinds: { code_review: { weights: { agy: 100 }, backup: 'claude' } }, review_policy: { same_vendor_fallback: false, exception_hours: 24 } })
  ok('mock: saving the defaults back reads the same values', rowText(cr(same)) === rowText(cr(first)) && same.review_policy.exception_hours === 24 && !same.review_policy.same_vendor_fallback)
  const after = m.patchSplitKinds({ kinds: { code_review: { weights: { agy: 70, grok: 30 }, backup: 'claude' } }, review_policy: { same_vendor_fallback: true, exception_hours: 24 } })
  ok("mock: the owner's numbers and fallback store", cr(after).set && cr(after).weights.grok === 30 && after.review_policy.same_vendor_fallback && after.review_policy.set)
  ok('mock: the policy alone is a PATCH', m.patchSplitKinds({ kinds: {}, review_policy: { same_vendor_fallback: true, exception_hours: 48 } }).review_policy.exception_hours === 48)
  ok('mock CONTROL: mistral in code_review is refused', throws(() => m.patchSplitKinds({ kinds: { code_review: { weights: { agy: 90, mistral: 10 }, backup: 'claude' } } }), 'bad_split'))
  ok('mock: hours 0 beside a good row write neither', throws(() => m.patchSplitKinds({
    kinds: { code_review: { weights: { agy: 100 }, backup: 'claude' } },
    review_policy: { same_vendor_fallback: false, exception_hours: 0 },
  }), 'bad_split') && cr(m.splitKinds()).weights.grok === 30 && m.splitKinds().review_policy.exception_hours === 48)
  ok('mock: an unknown policy field is refused', throws(() => m.patchSplitKinds({ review_policy: { same_vendor_fallback: false, exception_hours: 24, barred: [] } }), 'bad_split'))
  const back = m.patchSplitKinds({ kinds: { code_review: null }, review_policy: null })
  ok('mock: null resets both to the default', !cr(back).set && cr(back).weights.agy === 100 && !back.review_policy.set && back.review_policy.exception_hours === 24)
}

// --- the page wiring --------------------------------------------------------
const page = readFileSync(new URL('../../src/pages/tenant-settings/split.vue', import.meta.url), 'utf8')
const comp = readFileSync(new URL('../../src/components/AgentSplitCodeReviews.vue', import.meta.url), 'utf8')
ok('the split page mounts the Code reviews section', /<AgentSplitCodeReviews\b[^>]*\/>/.test(page))
ok('it comes right after the per-kind table', page.indexOf('<AgentSplitKinds') < page.indexOf('<AgentSplitCodeReviews') && page.indexOf('<AgentSplitCodeReviews') < page.indexOf('<AgentModels'))
ok('the section reads and writes /v1/agent-split', comp.includes('api.getAgentSplit()') && comp.includes('api.patchAgentSplit('))
ok('Save is off until something differs and while a rule is broken', /:disabled="busy \|\| !dirty \|\| !valid"/.test(comp))
ok('only the changed part is sent', /rowDirty\.value \?/.test(comp) && /policyDirty\.value \?/.test(comp))
const en = JSON.parse(readFileSync(new URL('../../i18n/locales/en.json', import.meta.url), 'utf8')).tenant_settings
for (const k of ['split_reviews_title', 'split_reviews_hint', 'split_kind_code_review', 'split_reviews_fallback', 'split_reviews_hours', 'split_rule_hours', 'split_rule_review_mistral']) {
  ok(`en has ${k}`, typeof en[k] === 'string' && en[k] !== '')
}
ok('the hours rule names its max', en.split_rule_hours.includes('{max}'))

if (failed) {
  console.error(`\n${failed} failure(s)`)
  process.exit(1)
}
console.log('\nAll agent-split-code-reviews checks passed.')

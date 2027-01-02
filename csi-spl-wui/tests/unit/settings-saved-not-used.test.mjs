// SPL-10401: three workspace settings sections (Agent takeover, Vendor split
// per task kind, Code reviews) are saved in the hub, yet no program that
// starts, places or reviews an agent reads them. Each section opens with the
// one shared line tenant_settings.saved_not_used, shown before and outside
// its loading and error states, so a person sees at once that the choice
// has no effect yet. Red on the tree before SPL-10401: no section has it.
// Run: node --test tests/unit/settings-saved-not-used.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync, readdirSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..', '..')
const KEY = 'saved_not_used'
const SECTIONS = [
  ['src/pages/tenant-settings/takeover.vue', 'takeover'],
  ['src/components/AgentSplitKinds.vue', 'split-kinds'],
  ['src/components/AgentSplitCodeReviews.vue', 'split-reviews'],
]

describe('settings sections nothing reads say so (SPL-10401)', () => {
  for (const [file, tag] of SECTIONS) {
    it(`${tag}: the line is the section's first child, outside loading and error`, () => {
      const src = readFileSync(join(ROOT, file), 'utf8')
      const lines = src.slice(src.indexOf('<SettingsSection')).split('\n')
      const first = lines[1].trim()
      assert.match(first, new RegExp(`data-test="${tag}-not-used"`), first)
      assert.ok(first.includes(`t('tenant_settings.${KEY}')`), first)
      assert.ok(!/\bv-(if|else|show)\b/.test(first), `the line must show in every state: ${first}`)
    })
  }
  it('every locale carries the line, not empty', () => {
    const dir = join(ROOT, 'i18n', 'locales')
    const en = JSON.parse(readFileSync(join(dir, 'en.json'), 'utf8')).tenant_settings[KEY]
    for (const f of readdirSync(dir).filter((n) => n.endsWith('.json'))) {
      const v = JSON.parse(readFileSync(join(dir, f), 'utf8')).tenant_settings?.[KEY]
      assert.ok(typeof v === 'string' && v.trim() !== '', `${f} lacks tenant_settings.${KEY}`)
      if (f !== 'en.json') assert.notEqual(v, en, `${f} is left in English`)
    }
  })
})

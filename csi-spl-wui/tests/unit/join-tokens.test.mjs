// Spec 073 4.6 / 4.7 (spec 108 T010): the join-token panel's helpers and the
// mock hub. The panel shows only when the session holds agents.join: an
// admin's permission list does, a biz_owner's (keys.manage, no agents.join)
// does not. The browser half is tests/e2e/tenant-settings.test.mjs step 7b.
// Run: node tests/unit/join-tokens.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readdirSync, readFileSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import {
  AGENTS_JOIN, canJoinAgents, joinCountdown, joinEnabled, joinMemberOptions, joinMintBody, joinTokenRows, seatedBoxes,
} from '../../src/utils/join-tokens.mjs'
import { createMockJoinTokens } from '../../src/utils/join-tokens-mock.mjs'
import { myBoxLine } from '../../src/utils/my-box-install.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const src = (rel) => readFileSync(join(WUI, rel), 'utf8')

describe('canJoinAgents', () => {
  it('admin (holds agents.join) sees the controls', () => {
    assert.equal(canJoinAgents({ permissions: ['keys.manage', AGENTS_JOIN] }), true)
  })
  it('biz_owner (keys.manage, no agents.join) does not', () => {
    assert.equal(canJoinAgents({ permissions: ['keys.manage', 'members.invite', 'tenant.settings'] }), false)
  })
  it('no permission list fails open, like accessAllows (the hub 403 is the control)', () => {
    assert.equal(canJoinAgents(null), true)
    assert.equal(canJoinAgents({ permissions: null }), true)
  })
  it('the permission name matches the hub rbac.AgentsJoin', () => {
    assert.match(src('../csi-spl-api/src/go/spool-hub-api/internal/rbac/rbac.go'), /AgentsJoin\s*=\s*"agents\.join"/)
  })
})

describe('joinTokenRows', () => {
  it('normalizes, drops id-less rows, open first then by expiry', () => {
    const rows = joinTokenRows({ tokens: [
      { id: 'cccccccc', state: 'revoked', expires_at: '2026-10-08T10:00:00Z' },
      { id: 'bbbbbbbb', state: 'open', expires_at: '2026-10-08T12:00:00Z', for_human: 'HUM-3' },
      { id: 'aaaaaaaa', state: 'open', expires_at: '2026-10-08T11:00:00Z' },
      { state: 'open' },
    ] })
    assert.deepEqual(rows.map((r) => r.id), ['aaaaaaaa', 'bbbbbbbb', 'cccccccc'])
    assert.equal(rows[1].forHuman, 'HUM-3')
    assert.deepEqual(joinTokenRows(null), [])
  })
  it('never carries a token value', () => {
    const rows = joinTokenRows({ tokens: [{ id: 'aaaaaaaa', token: 'spj1.x.y', state: 'open' }] })
    assert.equal(JSON.stringify(rows).includes('spj1.'), false)
  })
})

describe('joinCountdown', () => {
  const t0 = Date.parse('2026-10-08T10:00:00Z')
  it('reads the expiry from the answer: m:ss under an hour, h:mm:ss above', () => {
    assert.equal(joinCountdown('2026-10-08T10:05:00Z', t0), '5:00')
    assert.equal(joinCountdown('2026-10-08T11:00:00Z', t0), '1:00:00')
    assert.equal(joinCountdown('2026-10-08T10:00:09Z', t0), '0:09')
  })
  it('is empty once passed or unparsable', () => {
    assert.equal(joinCountdown('2026-10-08T10:00:00Z', t0), '')
    assert.equal(joinCountdown('nope', t0), '')
  })
})

describe('joinMintBody / seatedBoxes / joinMemberOptions', () => {
  it('omits empty optional fields', () => {
    assert.deepEqual(joinMintBody({}), {})
    assert.deepEqual(joinMintBody({ label: ' laptop ', boxId: 'Box-A', forHuman: 'hum-3' }), { label: 'laptop', box_id: 'box-a', for_human: 'HUM-3' })
  })
  it('lists each seated box once, never box-wui', () => {
    assert.deepEqual(seatedBoxes([{ box: 'b2' }, { box: 'box-wui' }, { box: 'b1' }, { box: 'b2' }]), ['b1', 'b2'])
  })
  it('offers current members only', () => {
    const now = Date.parse('2026-10-08T10:00:00Z')
    const opts = joinMemberOptions({ members: [
      { human_id: 'HUM-1', display_name: 'Admin' },
      { human_id: 'HUM-2', disabled: true },
      { human_id: 'HUM-3', access_until: '2026-10-01T00:00:00Z' },
      { human_id: 'HUM-4', access_until: '2026-11-01T00:00:00Z' },
    ] }, now)
    assert.deepEqual(opts, [{ id: 'HUM-1', name: 'Admin' }, { id: 'HUM-4', name: 'HUM-4' }])
  })
})

describe('mock hub join tokens', () => {
  it('mint answers the token once; list never carries it; revoke flips the state', () => {
    let now = Date.parse('2026-10-08T10:00:00Z')
    const m = createMockJoinTokens({ now: () => now })
    const r = m.mint({ label: 'laptop' })
    assert.match(r.token, /^spj1\./)
    assert.ok(r.join_line.startsWith('SPOOL_JOIN_TOKEN=' + r.token + ' spool join '))
    assert.equal(JSON.stringify(m.list()).includes('spj1.'), false)
    assert.deepEqual(m.revoke(r.id), { id: r.id, state: 'revoked' })
    assert.equal(m.list().tokens[0].state, 'revoked')
    now += 2 * 60 * 60 * 1000
    assert.equal(m.list().tokens.length, 0)
  })
  it('refuses box-wui like the hub', () => {
    const m = createMockJoinTokens()
    assert.throws(() => m.mint({ box_id: 'box-wui' }), (e) => e.token === 'reserved_box')
    assert.throws(() => m.revokeSeat('box-wui'), (e) => e.token === 'reserved_box')
  })
})

// SPL-9882: the panel shows the complete line of Connect my computer
describe('the minted line', () => {
  const at = { origin: 'https://acme.example.com', hub: 'https://api.example.com' }
  for (const box_id of ['debian13', '']) {
    it(`runs agent-install.sh with the token in the environment (machine id ${box_id || 'none'})`, () => {
      const r = createMockJoinTokens().mint({ box_id })
      assert.equal(myBoxLine({ ...at, token: r.token, box: r.box_id }),
        `curl -fsSL https://acme.example.com/agent-install.sh | SPOOL_JOIN_TOKEN='${r.token}' bash -s -- --hub https://api.example.com${box_id ? ' --box debian13' : ''}`)
    })
  }
  it('the panel builds it with myBoxLine from the mint answer, and the page hands it the hub', () => {
    assert.match(src('src/components/JoinTokensPanel.vue'),
      /myBoxLine\(\{ origin: window\.location\.origin, hub: props\.hubUrl, token: r\.token, box: r\.box_id \}\)/)
    assert.match(src('src/pages/tenant-settings/agents.vue'), /<JoinTokensPanel [^>]*:hub-url="hubUrl"/)
  })
})

describe('Agents page wiring', () => {
  const page = src('src/pages/tenant-settings/agents.vue')
  it('renders the panel only with agents.join, after me() answered, loaded on demand', () => {
    assert.match(page, /<JoinTokensPanel v-if="mayJoin"/)
    assert.match(page, /accessReady\.value && canJoinAgents\(access\.me\)/)
    assert.match(page, /defineAsyncComponent\(\(\) => import\('~\/components\/JoinTokensPanel\.vue'\)\)/)
  })
  it('the panel keeps no duration literal: the countdown reads expires_at', () => {
    const panel = src('src/components/JoinTokensPanel.vue')
    assert.match(panel, /joinCountdown\(at, now\.value\)/)
    assert.doesNotMatch(panel, /3600|60 \* 60/)
  })
})

// Spec 108 3.8 (owner msg 9bdc5980): the hub's per-workspace switch, off by
// default. The panel reads it from the list answer and hides the new-token
// part; open tokens and seats stay, so they can still be revoked.
describe('spec 108 switch (join_tokens.disabled)', () => {
  it('joinEnabled reads the list answer; only an explicit false turns it off', () => {
    assert.equal(joinEnabled({ tokens: [], enabled: false }), false)
    assert.equal(joinEnabled({ tokens: [], enabled: true }), true)
    // CONTROL: a hub that predates the switch answers no field: old behaviour
    assert.equal(joinEnabled({ tokens: [] }), true)
    assert.equal(joinEnabled(null), true)
  })
  it('the mock hub refuses to mint with the switch off, like the hub (403 box_join_disabled)', () => {
    const off = createMockJoinTokens({ enabled: false })
    assert.throws(() => off.mint({}), (e) => e.status === 403 && e.token === 'box_join_disabled')
    assert.equal(off.list().enabled, false)
    // CONTROL: the default mock workspace has it on and mints
    const on = createMockJoinTokens()
    assert.match(on.mint({}).token, /^spj1\./)
    assert.equal(on.list().enabled, true)
  })
  it('the panel gates the new-token button and form on enabled, and shows the line when off', () => {
    const panel = src('src/components/JoinTokensPanel.vue')
    assert.match(panel, /<form v-else-if="formOpen && enabled"/)
    assert.match(panel, /<button v-else-if="enabled"[^>]*data-test="join-token-new"/)
    assert.match(panel, /data-test="join-tokens-disabled">\{\{ t\('join_tokens\.disabled'\) \}\}/)
    assert.match(panel, /enabled\.value = joinEnabled\(body\)/)
    assert.match(panel, /err\?\.token === 'box_join_disabled'/)
    // CONTROL: the open-token list and the seats are not gated on the switch
    assert.doesNotMatch(panel, /v-if="[^"]*enabled[^"]*"[^>]*data-test="join-tokens-list"/)
    assert.doesNotMatch(panel, /v-if="[^"]*enabled[^"]*"[^>]*data-test="join-seats-list"/)
  })
  it('every locale carries join_tokens.disabled; sr is Latin', () => {
    const dir = join(WUI, 'i18n/locales')
    for (const f of readdirSync(dir).filter((x) => x.endsWith('.json'))) {
      const v = JSON.parse(readFileSync(join(dir, f), 'utf8')).join_tokens?.disabled
      assert.ok(typeof v === 'string' && v.length > 10, `${f} lacks join_tokens.disabled`)
    }
    const sr = JSON.parse(readFileSync(join(dir, 'sr.json'), 'utf8')).join_tokens.disabled
    assert.doesNotMatch(sr, /[\u0400-\u04FF]/)
  })
})

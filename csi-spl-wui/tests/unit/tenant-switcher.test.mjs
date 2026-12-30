// The sidebar tenant drop box: with one membership one option, the signed-in
// session's tenant (display name when the session has one, else the id), and
// choosing it does nothing. With several (specs/026 §6) every membership is a
// row and choosing one switches the session (POST /api/v1/auth/tenant). No
// tenant id is hard-coded.
//
// Run: node tests/unit/tenant-switcher.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync, readdirSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import { fixedTenantOption, measureControlText, tenantMatches, TENANT_ARROW_GAP_PX, TENANT_DESKTOP_ARROW_GAP_PX, TENANT_TEXT_PAD_PX, tenantClosedWidthPx, tenantDrawnLabels, tenantHint, tenantNameArrowGapPx, tenantSwitchOptions, widestLabelWidth } from '../../src/utils/tenant-switcher.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const src = (rel) => readFileSync(join(WUI, rel), 'utf8')

describe('fixedTenantOption', () => {
  it('uses the membership display name for the active tenant, else its id', () => {
    const claims = {
      active_tenant: 'acme',
      t: 'other',
      tenants: [
        { tenant_id: 'other', display_name: 'Other Co' },
        { tenant_id: 'acme', role: 'admin', display_name: 'Acme Co' },
      ],
    }
    assert.deepEqual(fixedTenantOption(claims, 'configured'), { id: 'acme', label: 'Acme Co' })
    assert.deepEqual(
      fixedTenantOption({ active_tenant: 'acme', tenants: [{ tenant_id: 'acme', name: 'Acme' }] }),
      { id: 'acme', label: 'Acme' },
    )
    assert.deepEqual(fixedTenantOption({ t: 'acme' }), { id: 'acme', label: 'acme' })
    assert.deepEqual(fixedTenantOption({ active_tenant: '  acme  ' }), { id: 'acme', label: 'acme' })
    assert.deepEqual(
      fixedTenantOption({ active_tenant: 't1', tenants: [{ tenant_id: 't1', role: 'admin', display_name: 'csitea' }] }),
      { id: 't1', label: 'csitea' },
    )
  })

  it('prefers active_tenant over t, and a display_name over name', () => {
    assert.deepEqual(
      fixedTenantOption({
        active_tenant: 'acme',
        t: 'beta',
        tenants: [{ tenant_id: 'acme', display_name: 'Shown', name: 'Hidden' }],
      }),
      { id: 'acme', label: 'Shown' },
    )
  })

  it('uses the only membership when the session has not bound one', () => {
    assert.deepEqual(
      fixedTenantOption({ active_tenant: null, tenants: [{ tenant_id: 'solo', display_name: 'Solo' }] }),
      { id: 'solo', label: 'Solo' },
    )
  })

  it('does not pick among several memberships, and does not borrow their name for the configured id', () => {
    const many = {
      tenants: [
        { tenant_id: 'aa', display_name: 'Aa' },
        { tenant_id: 'bb', display_name: 'Bb' },
      ],
    }
    assert.deepEqual(fixedTenantOption(many, 'configured'), { id: 'configured', label: 'configured' })
    assert.deepEqual(fixedTenantOption(many), { id: '', label: '' })
  })

  it('a session tenant_name labels the session id, not a configured-only fallback', () => {
    assert.deepEqual(
      fixedTenantOption({ t: 'acme', tenant_name: 'Acme Co' }, 'other'),
      { id: 'acme', label: 'Acme Co' },
    )
    assert.deepEqual(
      fixedTenantOption({ tenant_name: 'Acme Co' }, 'configured'),
      { id: 'configured', label: 'configured' },
    )
  })

  it('falls back to the client tenant, and names nothing when that is empty too', () => {
    assert.deepEqual(fixedTenantOption(null, 'beta'), { id: 'beta', label: 'beta' })
    assert.deepEqual(fixedTenantOption(undefined, ''), { id: '', label: '' })
    assert.deepEqual(fixedTenantOption({ active_tenant: 1, t: null, tenants: 'nope' }, '  '), { id: '', label: '' })
  })
})

describe('tenantSwitchOptions (specs/026 §6)', () => {
  it('one membership (or none): the single fixed row, no switching', () => {
    assert.deepEqual(
      tenantSwitchOptions({ active_tenant: 't1', tenants: [{ tenant_id: 't1', display_name: 'csitea' }] }),
      { selected: 't1', canSwitch: false, options: [{ id: 't1', label: 'csitea' }] },
    )
    assert.deepEqual(tenantSwitchOptions(null, 'beta'), { selected: 'beta', canSwitch: false, options: [{ id: 'beta', label: 'beta' }] })
    // a duplicated row is still one membership
    assert.equal(tenantSwitchOptions({ tenants: [{ tenant_id: 'aa' }, { tenant_id: 'aa' }] }).canSwitch, false)
  })

  it('several memberships: every one listed, the active one selected', () => {
    const claims = {
      active_tenant: 'bb',
      t: 'aa',
      tenants: [{ tenant_id: 'aa', display_name: 'Aa Co' }, { tenant_id: 'bb', name: 'Bb' }, { tenant_id: 'cc' }, 'junk', null],
    }
    assert.deepEqual(tenantSwitchOptions(claims, 'configured'), {
      selected: 'bb',
      canSwitch: true,
      options: [{ id: 'aa', label: 'Aa Co' }, { id: 'bb', label: 'Bb' }, { id: 'cc', label: 'cc' }],
    })
  })

  it('SPL-71: rows keep the hub order (tenants.sort_order), never re-sorted by id or name', () => {
    // a hub order: csitea, hooli, stark, wayne, globex
    const hub = [
      { tenant_id: 't1', display_name: 'csitea' },
      { tenant_id: 'csi-rel', display_name: 'hooli' },
      { tenant_id: 'umbrella', display_name: 'stark' },
      { tenant_id: 'initech', display_name: 'wayne' },
      { tenant_id: 'globex', display_name: 'globex' },
    ]
    const box = tenantSwitchOptions({ active_tenant: 'initech', tenants: hub })
    assert.deepEqual(box.options.map((o) => o.label), ['csitea', 'hooli', 'stark', 'wayne', 'globex'])
    assert.equal(box.selected, 'initech')
    const none = tenantSwitchOptions({ tenants: hub })
    assert.deepEqual(none.options.map((o) => o.id), ['', 't1', 'csi-rel', 'umbrella', 'initech', 'globex'])
  })

  it('SPL-9006: `system` comes after every other workspace, the rest in the hub order', () => {
    const ids = ['system', 't2', 't1', 'system-x', 't3']
    const box = tenantSwitchOptions({ active_tenant: 'system', tenants: ids.map((tenant_id) => ({ tenant_id })) })
    assert.deepEqual(box.options.map((o) => o.id), ['t2', 't1', 'system-x', 't3', 'system'])
    assert.equal(box.selected, 'system')
    const none = tenantSwitchOptions({ tenants: [{ tenant_id: 'system' }, { tenant_id: 't1' }] })
    assert.deepEqual(none.options.map((o) => o.id), ['', 't1', 'system'])
  })

  it('several memberships and none active (or a stale one): a blank first row, nothing chosen for the human', () => {
    const many = { t: 'gone', tenants: [{ tenant_id: 'aa' }, { tenant_id: 'bb' }] }
    const box = tenantSwitchOptions(many, 'configured')
    assert.equal(box.selected, '')
    assert.equal(box.canSwitch, true)
    assert.deepEqual(box.options.map((o) => o.id), ['', 'aa', 'bb'])
  })
})

describe('tenantHint (the hover explanation)', () => {
  const t = (key, p) => (p ? key + '(' + JSON.stringify(p) + ')' : key)

  it('names the selected tenant, then says it is the only one', () => {
    const box = tenantSwitchOptions({ active_tenant: 'acme', tenants: [{ tenant_id: 'acme', display_name: 'Acme Co' }] })
    assert.equal(tenantHint(box, t), 'sidebar.tenant_hint({"name":"Acme Co"}) sidebar.tenant_hint_one')
  })

  it('several memberships: the tail says picking another one switches', () => {
    const box = tenantSwitchOptions({ active_tenant: 'bb', tenants: [{ tenant_id: 'aa' }, { tenant_id: 'bb', name: 'Bb' }] })
    assert.equal(tenantHint(box, t), 'sidebar.tenant_hint({"name":"Bb"}) sidebar.tenant_hint_switch')
  })

  it('nothing selected (blank row, or no tenant at all): the caption stands in for the name, never an empty slot', () => {
    const blank = tenantSwitchOptions({ tenants: [{ tenant_id: 'aa' }, { tenant_id: 'bb' }] })
    assert.equal(tenantHint(blank, t), 'sidebar.tenant_hint({"name":"sidebar.tenant"}) sidebar.tenant_hint_switch')
    assert.equal(tenantHint(tenantSwitchOptions(null), t), 'sidebar.tenant_hint({"name":"sidebar.tenant"}) sidebar.tenant_hint_one')
    assert.equal(tenantHint(null, t), 'sidebar.tenant_hint({"name":"sidebar.tenant"}) sidebar.tenant_hint_one')
  })
})

describe('the drop box sits in the top bar where the brand text was', () => {
  /* owner 2026-09-27 (topic d5504c2b): the spool-hub brand text is gone and the
     tenant drop box takes its place, just before the theme palette icon; the
     sidebar no longer carries it */
  const vue = src('src/components/TenantDropBox.vue')
  const topBar = src('src/components/TopBar.vue')
  const css = src('src/assets/css/main.css')

  it('one combobox, wired to the session; only a real switch calls the hub', () => {
    const box = vue.indexOf('data-testid="tenant-switcher"')
    const rail = vue.indexOf('</template>')
    assert.ok(box > 0 && rail > box)
    const start = topBar.slice(topBar.indexOf('class="top-bar__start"'), topBar.indexOf('<TopBarTenant'))
    assert.ok(start.indexOf('<TenantDropBox />') > 0 && start.indexOf('<ThemeToggle />') > start.indexOf('<TenantDropBox />'), 'drop box, then the theme icon')
    /* owner 2026-09-27 (topic 38ba1dae): the logo just before the drop box; a click opens LogoDialog */
    const logo = start.indexOf('data-test="top-bar-logo"')
    assert.ok(logo > 0 && logo < start.indexOf('<TenantDropBox />'), 'logo, then the drop box')
    assert.match(start, /<img src="\/logo\.webp"/)
    assert.doesNotMatch(topBar, /top-bar__brand|>spool-hub</)
    assert.doesNotMatch(src('src/components/ChannelSidebar.vue'), /tenant-switcher|TENANT_TEXT_PAD_PX/)
    /* HUM-10: a combobox (input + listbox), not a native select */
    assert.doesNotMatch(vue, /<select|<option/)
    assert.equal(vue.split('role="option"').length - 1, 1)
    assert.match(vue, /tenantSwitchOptions\(session\.claims, api\.tenant\)/)
    // CLE-555 red on e443566: with no session and no configured tenant (the CI
    // mock bundle) the one row had an empty label and rendered as a blank
    // option. The row text falls back to the caption, as before e443566.
    assert.match(vue, /<li\s+v-for="\(o, i\) in shownRows"[^>]*>\{\{ o\.label \|\| t\('sidebar\.tenant'\) \}\}<SystemWsBadge :tenant="o\.id" \/><\/li>/)
    assert.match(vue, /data-testid="tenant-switcher-select"/)
    assert.doesNotMatch(vue.slice(box, rail), /disabled/)
    const fn = vue.slice(vue.indexOf('async function pickTenant'))
    const body = fn.slice(0, fn.indexOf('\n}'))
    // SPL-995: the switch is useTenantSwitch, shared with the phone top bar
    assert.match(body, /tenantSwitch\.switchTo\(id\)/)
    assert.doesNotMatch(body, /fetch\(/)
    const sw = src('src/composables/useTenantSwitch.ts')
    const swBody = sw.slice(sw.indexOf('async function switchTo'))
    // the guard (single row, mock, busy, same tenant) returns before the call
    const guard = swBody.indexOf('!b.canSwitch || api.mock')
    const callAt = swBody.indexOf('authClient.switchTenant(want)')
    assert.ok(guard > 0 && callAt > guard, 'guard before the switch call')
    assert.doesNotMatch(swBody, /fetch\(/)
    assert.match(sw, /tenantSwitchOptions\(session\.claims, api\.tenant\)/)
    assert.equal(src('src/utils/tenant-switcher.mjs').includes("'t1'"), false)
    assert.equal(vue.includes('t1'), false)
  })

  it('CLE-34991: one slim row - no visible caption, the caption names the select, hover explains', () => {
    const box = vue.slice(vue.indexOf('data-testid="tenant-switcher"') - 60, vue.indexOf('</template>'))
    assert.doesNotMatch(box, /tenant-switcher__label/)
    assert.doesNotMatch(box, /<label/)
    /* HUM-10 (topic dff51150): no workspace glyph next to the logo on the desktop */
    assert.doesNotMatch(box, /<UiIcon/)
    assert.doesNotMatch(vue, /tenant-switcher__icon/)
    assert.match(box, /:aria-label="t\('sidebar\.tenant'\)"/)
    assert.match(box, /class="tenant-switcher" data-testid="tenant-switcher" :title="tenantHintText"/)
    assert.match(box, /aria-describedby="tenant-switcher-hint"/)
    assert.match(box, /id="tenant-switcher-hint" class="sr-only"[^>]*>\{\{ tenantHintText \}\}/)
    assert.match(vue, /const tenantHintText = computed\(\(\) => tenantHint\(tenantBox\.value, t\)\)/)
    const style = vue.slice(vue.indexOf('<style'))
    assert.doesNotMatch(style, /\.tenant-switcher__label/)
    const rule = style.slice(style.indexOf('.tenant-switcher {'), style.indexOf('}', style.indexOf('.tenant-switcher {')))
    assert.match(rule, /align-items:\s*center/)
    assert.doesNotMatch(rule, /flex-direction:\s*column|border:/)
    const sel = style.slice(style.indexOf('.tenant-switcher__select {'), style.indexOf('}', style.indexOf('.tenant-switcher__select {')))
    assert.match(sel, /(^|[^-])height:\s*26px/)
    /* owner 2026-09-27: the tenant text a bit bigger than the sidebar's 0.75rem */
    assert.match(rule, /font-size:\s*0\.875rem/)
  })

  it('SPL-71: a drop box - name and arrow in one bordered box; a press anywhere in it opens the list', () => {
    const box = vue.slice(vue.indexOf('data-testid="tenant-switcher"'), vue.indexOf('</template>'))
    const field = box.slice(box.indexOf('class="tenant-switcher__field"'))
    assert.match(field, /data-testid="tenant-switcher-box"/)
    assert.match(field, /@click="onTenantBoxPress"/)
    assert.ok(field.indexOf('<input') > 0 && field.indexOf('tenant-switcher-arrow') > field.indexOf('<input'), 'the name (input) then the arrow inside the box')
    const style = vue.slice(vue.indexOf('<style'))
    const rule = style.slice(style.indexOf('.tenant-switcher__field {'), style.indexOf('}', style.indexOf('.tenant-switcher__field {')))
    assert.match(rule, /border:\s*1px solid var\(--color-border-strong\)/)
    assert.match(rule, /background:\s*var\(--color-bg\)/)
    assert.match(rule, /(^|[^-])height:\s*28px/)
    /* owner 2026-09-27: 4 px wider than the 6px-a-side box - 2px more on each side */
    assert.match(rule, /padding:\s*0 8px/)
    assert.match(rule, /box-sizing:\s*border-box/)
    const fnOf = (name) => { const f = vue.slice(vue.indexOf('function ' + name)); return f.slice(0, f.indexOf('\n}')) }
    /* HUM-10: a press anywhere in the box focuses the combobox and opens the
       page-drawn list; a press inside the list is the list's own */
    const press = fnOf('onTenantBoxPress')
    assert.match(press, /sel\.focus\(\)/)
    assert.match(press, /openTenantList\(\)/)
    assert.match(press, /closest\('\[role=listbox\]'\)/)
    assert.doesNotMatch(press, /switchTenant|fetch\(/)
    /* SPL-980: the open list keeps 2 px between every row and its border */
    const list = style.slice(style.indexOf('.tenant-switcher__list {'), style.indexOf('}', style.indexOf('.tenant-switcher__list {')))
    assert.match(list, /(^|[^-])padding:\s*2px/)
    assert.match(list, /border:\s*1px solid/)
    const row = style.slice(style.indexOf('.tenant-switcher__option {'), style.indexOf('}', style.indexOf('.tenant-switcher__option {')))
    /* SPL-2219 (owner topic 65999af9): even padding, the other menus' 12px */
    assert.match(row, /padding-inline:\s*12px/)
    assert.match(row, /white-space:\s*nowrap/)
    assert.match(src('src/utils/uiIcons.ts'), /building:\s*\[/)
  })

  it('the strip stays a row under a full-width switcher', () => {
    assert.match(css, /\.sidebar\s*\{[^}]*flex-direction:\s*column/)
    assert.match(css, /\.sidebar-main\s*\{[^}]*flex-direction:\s*row/)
    assert.match(css, /\.sidebar-main\s*\{[^}]*min-width:\s*0/)
    assert.match(css, /\.sidebar-main\s*\{[^}]*min-height:\s*0/)
  })
})

describe('sidebar.tenant is translated in every locale', () => {
  it('every non-English value differs from English', () => {
    const dir = join(WUI, 'i18n/locales')
    const en = JSON.parse(src('i18n/locales/en.json')).sidebar.tenant
    assert.equal(en, 'Workspace')
    const codes = readdirSync(dir).filter((f) => f.endsWith('.json')).map((f) => f.replace(/\.json$/, ''))
    assert.equal(codes.length, 19)
    for (const code of codes) {
      const value = JSON.parse(readFileSync(join(dir, code + '.json'), 'utf8')).sidebar.tenant
      assert.equal(typeof value, 'string', code)
      assert.ok(value.trim().length > 0, code)
      if (code !== 'en') assert.notEqual(value, en, code)
    }
  })
})

describe('switchTenant (auth-client, specs/026 §6)', () => {
  it('POSTs only {tenant} to /api/v1/auth/tenant with credentials and CORS-allowed headers', async () => {
    const { createAuthClient } = await import('../../src/utils/auth-client.mjs')
    const calls = []
    const fetchFn = async (url, opts) => {
      calls.push({ url, opts })
      return { ok: true, status: 200, json: async () => ({ t: 'bb', active_tenant: 'bb' }) }
    }
    const out = await createAuthClient({ fetchFn, base: 'https://api.example.com', locale: () => 'fi', sendLocale: true }).switchTenant('bb')
    assert.equal(out.ok, true)
    assert.equal(out.data.active_tenant, 'bb')
    assert.equal(calls.length, 1)
    assert.equal(calls[0].url, 'https://api.example.com/api/v1/auth/tenant')
    assert.equal(calls[0].opts.method, 'POST')
    assert.equal(calls[0].opts.credentials, 'include')
    assert.deepEqual(JSON.parse(calls[0].opts.body), { tenant: 'bb' })
    const sent = Object.keys(calls[0].opts.headers).map((h) => h.toLowerCase())
    assert.deepEqual(sent.filter((h) => !['accept', 'content-type', 'x-locale'].includes(h)), [], sent.join(','))
  })

  it('CONTROL: a 403 not_member resolves to ok:false with the token, never throws', async () => {
    const { createAuthClient } = await import('../../src/utils/auth-client.mjs')
    const fetchFn = async () => ({ ok: false, status: 403, headers: { get: () => null }, json: async () => ({ error: 'not_member' }) })
    const out = await createAuthClient({ fetchFn }).switchTenant('zz')
    assert.equal(out.ok, false)
    assert.equal(out.error, 'not_member')
  })
})


describe('the closed drop box is the widest name, then 3px, then the arrow', () => {
  it('the gap constant is 3px and a blank option draws the caption', () => {
    assert.equal(TENANT_ARROW_GAP_PX, 3)
    assert.deepEqual(
      tenantDrawnLabels([{ label: 'Aa' }, { label: '' }, { id: 'x' }, { label: '  ' }], 'Tenant'),
      ['Aa', 'Tenant', 'Tenant', '  '],
    )
    assert.deepEqual(tenantDrawnLabels(null, 'Tenant'), [])
  })

  it('uses the widest label, not the first, and a larger font measure widens the control', () => {
    const labels = ['short', 'much-longer']
    assert.equal(widestLabelWidth(labels, (s) => s.length), 'much-longer'.length)
    assert.equal(widestLabelWidth(['a', 'bb'], (s) => (s === 'a' ? NaN : 4)), 4)
    assert.equal(widestLabelWidth([], () => 10), 0)
    const small = widestLabelWidth(labels, (s) => s.length * 8)
    const big = widestLabelWidth(labels, (s) => s.length * 11)
    assert.ok(tenantClosedWidthPx(big, 10) > tenantClosedWidthPx(small, 10))
  })

  it('closed width is widest + 3 + the arrow, and the gap helper reads 3', () => {
    const widest = 72.5
    const arrow = 7.796875
    const width = tenantClosedWidthPx(widest, arrow)
    assert.equal(width, widest + TENANT_ARROW_GAP_PX + arrow)
    const selLeft = 52
    assert.equal(tenantNameArrowGapPx({
      selLeft,
      selRight: selLeft + width,
      padStartPx: 0,
      widestPx: widest,
      arrowLeft: selLeft + widest + TENANT_ARROW_GAP_PX,
      arrowRight: selLeft + width,
      direction: 'ltr',
    }), 3)
    // RTL: arrow on the inline-end (left), text ending 3px to its right.
    assert.equal(tenantClosedWidthPx(50, 17), 70)
    assert.equal(tenantNameArrowGapPx({
      selLeft: 10,
      selRight: 80,
      padStartPx: 0,
      widestPx: 50,
      arrowLeft: 10,
      arrowRight: 27,
      direction: 'rtl',
    }), 3)
    assert.equal(Number.isNaN(tenantClosedWidthPx(-1, 4)), true)
    assert.equal(Number.isNaN(tenantClosedWidthPx(4, -1)), true)
    assert.equal(Number.isNaN(tenantNameArrowGapPx({ widestPx: NaN })), true)
    assert.equal(Number.isNaN(measureControlText(null, 'Aa')), true)
    assert.equal(Number.isNaN(measureControlText({}, 'Aa')), true)
  })

  it('the drop box measures every option in the select font and recomputes on the font setting', () => {
    const vue = src('src/components/TenantDropBox.vue')
    const style = vue.slice(vue.indexOf('<style'))
    assert.match(vue, /tenantDrawnLabels\(tenantBox\.value\.options, t\('sidebar\.tenant'\)\)/)
    assert.match(vue, /widestLabelWidth\(labels, \(label\) => measureControlText\(sel, label\)\)/)
    /* owner 2026-09-27 (topic 72773b61): one letter after the longest name, the control 4 px wider */
    assert.match(vue, /gap: \(TENANT_DESKTOP_ARROW_GAP_PX - TENANT_TEXT_PAD_PX\) \+ 'px'/)
    assert.equal(TENANT_DESKTOP_ARROW_GAP_PX, TENANT_ARROW_GAP_PX + 4)
    /* SPL-980: 2px of the select's own background before and after the name in the closed box */
    assert.equal(TENANT_TEXT_PAD_PX, 2)
    assert.match(vue, /width: \(text \+ 2 \* TENANT_TEXT_PAD_PX\) \+ 'px', paddingInline: TENANT_TEXT_PAD_PX \+ 'px'/)
    /* owner 2026-09-27: 2px more before and after every item of the open list,
       and the rows carry the theme's colours (the darkest theme's light text
       was drawn on the browser's white popup) */
    const opt = style.slice(style.indexOf('.tenant-switcher__option {'), style.indexOf('}', style.indexOf('.tenant-switcher__option {')))
    assert.match(opt, /padding-inline:\s*12px/)
    assert.match(opt, /background-color:\s*var\(--color-bg-2\)/)
    /* SPL-2219: a softer theme colour for the names, not the body's --color-fg */
    assert.match(opt, /(^|[^-])color:\s*var\(--color-muted\)/)
    assert.match(vue, /attributeFilter: \['data-font-size'\]/)
    assert.match(vue, /matchMedia\(MOBILE_STACK_QUERY\)/)
    assert.match(vue, /data-testid="tenant-switcher-arrow"/)
    assert.match(vue, /:style="tenantSelectStyle"/)
    assert.doesNotMatch(style, /width:\s*min\(9rem/)
    const sel = style.slice(style.indexOf('.tenant-switcher__select {'), style.indexOf('}', style.indexOf('.tenant-switcher__select {')))
    assert.match(sel, /appearance:\s*none/)
    assert.match(sel, /flex:\s*0\s*0\s*auto/)
    assert.doesNotMatch(sel, /width:\s*0/)
  })
})

describe('HUM-10: the workspace switcher is a searchable combobox', () => {
  const vue = src('src/components/TenantDropBox.vue')
  const fnOf = (name) => { const f = vue.slice(vue.indexOf('function ' + name)); return f.slice(0, f.indexOf('\n}')) }

  it('tenantMatches is a case-insensitive "contains" on the name', () => {
    assert.equal(tenantMatches('Northwind-Trading', 'WIND-t'), true)
    assert.equal(tenantMatches('globex', 'GLO'), true)
    assert.equal(tenantMatches('initech', 'tech'), true)
    assert.equal(tenantMatches('initech', ''), true)
    assert.equal(tenantMatches('initech', null), true)
    // CONTROL: no prefix-only or fuzzy match, a miss is a miss
    assert.equal(tenantMatches('initech', 'itc'), false)
    assert.equal(tenantMatches('globex', 'zzz'), false)
    assert.equal(tenantMatches(undefined, 'a'), false)
  })

  it('ARIA combobox + listbox, filtered by tenantMatches, keyboard driven', () => {
    assert.match(vue, /role="combobox"/)
    assert.match(vue, /aria-autocomplete="list"/)
    assert.match(vue, /:aria-expanded="listOpen \? 'true' : 'false'"/)
    assert.match(vue, /:aria-controls="TENANT_LIST_ID"/)
    assert.match(vue, /:aria-activedescendant="activeId"/)
    assert.match(vue, /role="listbox"/)
    assert.match(vue, /tenantMatches\(o\.label \|\| o\.id, query\.value \|\| ''\)/)
    const key = fnOf('onTenantKey')
    for (const k of ['ArrowDown', 'ArrowUp', 'Enter', 'Escape']) assert.ok(key.includes(`'${k}'`), k)
    /* Enter: the highlighted row, or the only one left; nothing when none match */
    assert.match(key, /rows\[activeIndex\.value\] \|\| \(rows\.length === 1 \? rows\[0\] : null\)/)
    assert.match(key, /if \(row\) void pickTenant\(row\.id\)/)
    /* Esc closes and puts the current name back */
    const close = fnOf('closeTenantList')
    assert.match(close, /listOpen\.value = false/)
    assert.match(close, /query\.value = null/)
    assert.match(vue, /const inputText = computed\(\(\) => query\.value \?\? tenantSwitch\.name\.value\)/)
    /* a click on a row switches; the press does not steal the input's focus */
    assert.match(vue, /@mousedown\.prevent/)
    assert.match(vue, /@click="pickTenant\(o\.id\)"/)
    /* one workspace: still the same box, nothing to type */
    assert.match(vue, /:readonly="!tenantBox\.canSwitch"/)
  })
})

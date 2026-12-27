// The admin's Users page, proved in a REAL browser (owner
// 2026-09-25): "the admin role owning user should see besides direct
// messages channels, topics and flow the users" ... "to be able to CRUD
// users" ... "each of the users should be listed and when clicking on it
// ... the user edit form should appear".
//
// Against the mock bundle (the mock plays an admin, tenant-users.mjs): owner
// 2026-09-28 (topic bea3a4e6), no Users icon on the rail - the users CRUD
// opens from the settings gear at the foot of the rail (Settings -> Members),
// and an old /users link lands there; a click on a row opens the
// edit pane with THAT user's data on USER_PANE_SIDE; change role, remove
// (confirmed), invite, revoke (confirmed) each land in the list; your own
// row cannot be removed; the admin adds a member's sign-in email, pending
// until the member signs in with it (t1 f265541a). The non-admin half (no entry, hub 403) is the
// unit test tenant-users.test.mjs plus hub TestMembersAdminAPI.
//
// Plant the defect and watch it go red (the proof cancels the remove
// confirmation, so the row stays):
//   PROVE_RED=no-remove pnpm run test:e2e users
//   PROVE_RED=no-reset pnpm run test:e2e users    (cancels the password reset)
//
// Run:
//   pnpm run test:e2e users
//   BASE_URL=<generated bundle> pnpm run test:e2e users     # what CI does
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const RED = process.env.PROVE_RED || ''

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

async function launch() {
  const require = createRequire(import.meta.url)
  for (const spec of [process.env.PUPPETEER_CORE, 'puppeteer-core'].filter(Boolean)) {
    try {
      const href = spec.startsWith('/') ? pathToFileURL(spec).href : pathToFileURL(require.resolve(spec)).href
      const mod = await import(href)
      const puppeteer = mod.default ?? mod
      return puppeteer.launch({
        executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
        headless: true,
        defaultViewport: { width: 1400, height: 900 },
        args: CHROME_LAUNCH_ARGS,
      })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

const rowKeys = (p) => p.$$eval('[data-test=users-row]', (els) => els.map((e) => e.getAttribute('data-key')))
const rowRole = (p, key) => p.$eval(`[data-test=users-row][data-key="${key}"] [data-test=users-row-role]`, (e) => e.textContent.trim()).catch(() => '')
const roleText = (p, id) => p.$eval(`[data-test=users-pane-role-${id}]`, (e) => e.closest('label').textContent.trim()).catch(() => '')
const text = (p, sel) => p.$eval(sel, (e) => e.textContent.trim()).catch(() => '')
const row = (key) => `[data-test=users-row][data-key="${key}"]`
// SPL-1232: an invite row's status column - its value, words, and whether it
// sits inside the row and the viewport with the row not scrolling sideways
const statusOf = (p, key) => p.$eval(`${row(key)} [data-test=users-invite-status]`, (e) => {
  const r = e.getBoundingClientRect()
  const rowEl = e.closest('[data-test=users-row]')
  const rr = rowEl.getBoundingClientRect()
  const name = rowEl.querySelector('.users-row__name').getBoundingClientRect()
  return {
    status: e.getAttribute('data-status'), text: e.textContent.trim(),
    fits: r.width > 0 && r.left >= rr.left && r.right <= rr.right + 0.5 && r.right <= window.innerWidth && r.left >= name.left,
    noScroll: rowEl.scrollWidth <= rowEl.clientWidth + 1 && document.documentElement.scrollWidth <= window.innerWidth + 1,
  }
}).catch(() => null)

const checkRole = (p, id) => p.click(`[data-test=users-pane-role-${id}]`)

async function confirm(p, yes) {
  await p.waitForSelector('[data-test=users-confirm-ok]', { visible: true, timeout: 5000 })
  await p.click(yes ? '[data-test=users-confirm-ok]' : '[data-test=users-confirm-cancel]')
  await sleep(500)
}

const server = await startServer()
const browser = await launch()
try {
  const p = await browser.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message)))
  // specs/054 (CLE-77781): the mock is signed-OUT by default and its /session no
  // longer rides the network. Opt into a signed-in admin (HUM-1 is the mock's
  // admin viewer) exactly as act-as.test.mjs does — set the localStorage session
  // on the real origin, then reload — else the rail, the tenant-settings gear and
  // the Members list never render and every step below fails at the empty rail.
  await p.goto(server.base + '/lobby', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.evaluate(() => localStorage.setItem('spool.mock.session',
    JSON.stringify({ hum: 'HUM-1', name: 'Admin', email: 'admin@example.com', t: 'mock' })))
  await p.reload({ waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })

  // 1. the entry (owner 2026-09-28): no Users icon; the settings gear at the
  // foot of the rail opens Settings -> Members, the users CRUD
  const rail = await p.$$eval('.sidebar-rail [role=tab]', (els) => els.map((e) => e.getAttribute('data-testid')))
  const gear = await p.$eval('.sidebar-rail [data-testid=tenant-settings-open]', (e) => {
    const r = e.getBoundingClientRect()
    const tabs = [...document.querySelectorAll('.sidebar-rail [role=tab]')].map((t) => t.getBoundingClientRect().bottom)
    return { top: Math.round(r.top), belowTabs: tabs.every((b) => b <= r.top + 1), vhGap: Math.round(window.innerHeight - r.bottom) }
  }).catch(() => null)
  ok('1 the rail has no Users icon; the settings gear sits at its foot, under every tab', !rail.includes('sidebar-tab-users') && rail.includes('sidebar-tab-flow') && Boolean(gear && gear.belowTabs && gear.vhGap < 80), { rail, gear })
  await p.click('.sidebar-rail [data-testid=tenant-settings-open]')
  await p.waitForSelector('[data-test=users-page] [data-test=users-row]', { visible: true, timeout: NAV_TIMEOUT })
  ok('2 the gear opens Settings -> Members, the users list', new URL(p.url()).pathname.endsWith('/tenant-settings/members'), p.url())
  await p.goto(server.base + '/users', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForFunction(() => location.pathname.endsWith('/tenant-settings/members'), { timeout: 10000 }).catch(() => null)
  await p.waitForSelector('[data-test=users-page] [data-test=users-row]', { visible: true, timeout: NAV_TIMEOUT })
  ok('2b an old /users link lands on Settings -> Members', new URL(p.url()).pathname.endsWith('/tenant-settings/members'), p.url())
  const keys = await rowKeys(p)
  ok('3 one row per member and per pending invite', keys.includes('m:HUM-1') && keys.includes('m:HUM-3') && keys.includes('i:pending@example.com'), keys)
  ok('4 no pane before a click', !(await p.$('[data-test=users-pane]')))

  // SPL-1232: each invite row has a status column (expired / sent / not sent)
  // next to its role, at 1440 px and on a 390 px phone. The mock's seed invite
  // expired on 2026-10-01 and was never mailed: expired wins.
  for (const width of [1440, 390]) {
    await p.setViewport({ width, height: 900 })
    await sleep(400)
    const st = await statusOf(p, 'i:pending@example.com')
    ok(`4b ${width} px: the expired invite's status column reads expired, inside the row, no sideways scroll`,
      Boolean(st && st.status === 'expired' && st.text === 'expired' && st.fits && st.noScroll), st)
    if (process.env.SHOT_DIR) await p.screenshot({ path: `${process.env.SHOT_DIR}/users-invite-status-${width}.png` })
  }
  await p.setViewport({ width: 1400, height: 900 })
  await sleep(300)

  // 2. click a row -> that user's edit form, beside the list
  await p.click(row('m:HUM-3'))
  await p.waitForSelector('[data-test=users-pane]', { visible: true, timeout: 5000 })
  const email = await text(p, '[data-test=users-pane-email]')
  ok('5 the pane shows the clicked user', email === 'dev1@example.com' && (await text(p, '[data-test=users-pane-id]')) === 'HUM-3', { email })
  const side = await p.evaluate(() => {
    const list = document.querySelector('.users-col').getBoundingClientRect()
    const pane = document.querySelector('[data-test=users-pane]').getBoundingClientRect()
    const cls = document.querySelector('[data-test=users-page]').className
    return { cls, paneRight: pane.left >= list.right - 1, paneLeft: pane.right <= list.left + 1 }
  })
  const wantRight = side.cls.includes('users-page--pane-right')
  ok('6 the pane opens on USER_PANE_SIDE', wantRight ? side.paneRight : side.paneLeft, side)

  // 2b. t1 f265541a: the member's sign-in emails, as the admin sees them -
  // add and remove, but no "Confirm with" (only the member confirms)
  await p.waitForSelector('[data-test=users-pane-emails] [data-test=signin-emails-row-active]', { visible: true, timeout: 10000 }).catch(() => null)
  await p.type('[data-test=users-pane-emails] [data-test=signin-emails-input]', 'dev1.extra@example.com')
  await p.click('[data-test=users-pane-emails] [data-test=signin-emails-add]')
  await p.waitForSelector('[data-test=users-pane-emails] [data-test=signin-emails-row-pending]', { visible: true, timeout: 5000 }).catch(() => null)
  const adminEmails = await p.evaluate(() => ({
    pending: document.querySelectorAll('[data-test=users-pane-emails] [data-test=signin-emails-row-pending]').length,
    confirm: document.querySelectorAll('[data-test=users-pane-emails] [data-test^=signin-emails-confirm-]').length,
    notice: document.querySelector('[data-test=users-pane-emails] [data-test=signin-emails-notice]')?.textContent.trim() || '',
  }))
  ok('6b the admin adds a sign-in email: pending until the member signs in with it, no Confirm button',
    adminEmails.pending === 1 && adminEmails.confirm === 0 && /works once the member signs in with it/.test(adminEmails.notice), adminEmails)

  // 3. change role
  await checkRole(p, 'tester')
  await p.click('[data-test=users-pane-primary-tester]')
  await p.click('[data-test=users-pane-save-role]')
  await sleep(500)
  const both = await rowRole(p, 'm:HUM-3')
  ok('7 two roles land in the list, the primary first (SPL-5056)', /^Tester, Developer$/.test(both) && /Roles changed/.test(await text(p, '[data-test=users-pane-notice]')), { both, notice: await text(p, '[data-test=users-pane-notice]') })
  // CONTROLS: what is not grantable is not offered; a set is never empty
  ok('7a CONTROL a role the admin cannot grant is not offered', !(await p.$('[data-test=users-pane-role-biz_owner]')) && Boolean(await p.$('[data-test=users-pane-role-product_owner]')))
  ok('7a2 architect and visitor are offered by name (025 14)', /Architect/.test(await roleText(p, 'architect')) && /Visitor/.test(await roleText(p, 'visitor')))
  await checkRole(p, 'developer')
  await checkRole(p, 'tester')
  const empty = await p.$eval('[data-test=users-pane-save-role]', (b) => b.disabled)
  ok('7a CONTROL no role picked: Save is off, in words', empty && /at least one/.test(await text(p, '[data-test=users-pane-roles-empty]')), { empty })
  await checkRole(p, 'tester')
  // CONTROL: another admin changed the member meanwhile: 409 role_changed, in words, the list reloads
  await p.evaluate(() => localStorage.setItem('spool.mock.members.next', JSON.stringify({ human: 'HUM-3', roles: ['regular_user'] })))
  await p.click('[data-test=users-pane-save-role]')
  await sleep(500)
  const stale = await text(p, '[data-test=users-pane-error]')
  ok('7a CONTROL a stale from_roles is refused, said in words, the row reloads', /changed this user meanwhile/.test(stale) && /Regular user/.test(await rowRole(p, 'm:HUM-3')), { stale, row: await rowRole(p, 'm:HUM-3') })
  // CONTROL: the hub's last-owner refusal, in words
  await checkRole(p, 'tester')
  await p.evaluate(() => localStorage.setItem('spool.mock.members.next', JSON.stringify({ refuse: 'last_owner' })))
  await p.click('[data-test=users-pane-save-role]')
  await sleep(500)
  const lastOwner = await text(p, '[data-test=users-pane-error]')
  ok('7a CONTROL the last-owner refusal is said in words', /last business owner/.test(lastOwner), { lastOwner })
  // a held role the admin cannot grant: shown ticked and locked, on a member it cannot manage
  await p.click(row('m:HUM-2'))
  await sleep(300)
  const held = await p.$eval('[data-test=users-pane-role-biz_owner]', (e) => ({ checked: e.checked, disabled: e.disabled })).catch(() => null)
  ok('7a a held role the actor cannot grant shows locked', Boolean(held && held.checked && held.disabled) && Boolean(await p.$('[data-test=users-pane-role-locked-biz_owner]')), held)
  // the phone: no sideways scroll with several roles, in the list and the pane
  await p.click(row('m:HUM-3'))
  await sleep(300)
  await checkRole(p, 'developer')
  await p.click('[data-test=users-pane-save-role]')
  await sleep(500)
  await p.setViewport({ width: 390, height: 844 })
  await sleep(400)
  const phonePane = await p.evaluate(() => ({ docFits: document.documentElement.scrollWidth <= window.innerWidth + 1, field: document.querySelector('[data-test=users-pane-roles]')?.getBoundingClientRect().right <= window.innerWidth + 1 }))
  ok('7a 390 px: the role picker fits, no sideways scroll', phonePane.docFits && phonePane.field, phonePane)
  if (process.env.SHOT_DIR) await p.screenshot({ path: `${process.env.SHOT_DIR}/users-roles-pane-390.png` })
  await p.setViewport({ width: 1400, height: 900 })
  await sleep(400)
  await p.click('[data-test=users-pane-close]').catch(() => null)
  await sleep(300)
  await p.setViewport({ width: 390, height: 844 })
  await sleep(400)
  const phoneRow = await p.$eval(`${row('m:HUM-3')} [data-test=users-row-role]`, (e) => {
    const rowEl = e.closest('[data-test=users-row]')
    return { text: e.textContent.trim(), visible: e.getBoundingClientRect().width > 0, inRow: e.getBoundingClientRect().right <= rowEl.getBoundingClientRect().right + 0.5, noScroll: rowEl.scrollWidth <= rowEl.clientWidth + 1 && document.documentElement.scrollWidth <= window.innerWidth + 1 }
  }).catch(() => null)
  ok('7a 390 px: a several-roles row stays inside the list row', Boolean(phoneRow && phoneRow.visible && phoneRow.inRow && phoneRow.noScroll && phoneRow.text.includes(',')), phoneRow)
  // Every row, invite rows too: a word on two lines is a mid-word break.
  const splitRoles = await p.$$eval('[data-test=users-row-role]', (els) => els.flatMap((e) => {
    const node = e.firstChild
    const out = []
    for (const m of (node?.textContent || '').matchAll(/\S+/g)) {
      const r = document.createRange()
      r.setStart(node, m.index)
      r.setEnd(node, m.index + m[0].length)
      if (new Set([...r.getClientRects()].map((c) => Math.round(c.top))).size > 1) out.push(m[0])
    }
    return out
  }))
  const roleCount = await p.$$eval('[data-test=users-row-role]', (els) => els.length)
  ok('7a 390 px: no role breaks mid-word, invite rows too', roleCount > 1 && splitRoles.length === 0, { roleCount, splitRoles })
  if (process.env.SHOT_DIR) await p.screenshot({ path: `${process.env.SHOT_DIR}/users-roles-list-390.png` })
  await p.setViewport({ width: 1400, height: 900 })
  await sleep(400)
  await p.click(row('m:HUM-3'))
  await p.waitForSelector('[data-test=users-pane]', { visible: true, timeout: 5000 })
  await sleep(300)

  // 3b. t1 ea0af569: Reset password. A password member: the confirmation
  // names the member and the address, "sign them out everywhere" is on by
  // default, and the send ends in "Reset link sent to <email>".
  await p.waitForSelector('[data-test=users-pane-reset-password]', { visible: true, timeout: 5000 })
  await p.click('[data-test=users-pane-reset-password]')
  await p.waitForSelector('[data-test=users-reset-ok]', { visible: true, timeout: 5000 })
  const resetText = await text(p, '[data-test=users-reset-text]')
  const signOutOn = await p.$eval('[data-test=users-reset-sign-out]', (e) => e.checked).catch(() => null)
  ok('7b reset password: the confirmation names the member and the address, sign-out on by default',
    resetText.includes('Dev One') && resetText.includes('dev1@example.com') && signOutOn === true, { resetText, signOutOn })
  if (process.env.SHOT_DIR) {
    await p.setViewport({ width: 1440, height: 900 })
    await sleep(300)
    await p.screenshot({ path: `${process.env.SHOT_DIR}/users-reset-password-dialog.png` })
  }
  await p.click(RED === 'no-reset' ? '[data-test=users-reset-cancel]' : '[data-test=users-reset-ok]')
  await sleep(500)
  const resetNotice = await text(p, '[data-test=users-pane-notice]')
  ok('7c reset password: the pane says the link went to the member', resetNotice === 'Reset link sent to dev1@example.com', { resetNotice })
  if (process.env.SHOT_DIR) {
    await p.screenshot({ path: `${process.env.SHOT_DIR}/users-reset-password-sent.png` })
    await p.setViewport({ width: 1400, height: 900 })
  }
  // an identity-provider-only member: the action is there, greyed out, with the reason
  await p.click(row('m:HUM-12'))
  await sleep(300)
  const fedReset = await p.$eval('[data-test=users-pane-reset-password]', (b) => b.disabled).catch(() => null)
  const fedWhy = await text(p, '[data-test=users-pane-reset-password-reason]')
  ok('7d reset password: a Google-only member shows it disabled, saying why', fedReset === true && /Google/.test(fedWhy), { fedReset, fedWhy })
  // CONTROL: a member beyond the reader's role (the owner) gets no reset at all
  await p.click(row('m:HUM-2'))
  await sleep(300)
  ok('7e CONTROL reset password: not offered on a member the reader cannot manage', !(await p.$('[data-test=users-pane-reset-password]')))
  await p.click(row('m:HUM-3'))
  await p.waitForSelector('[data-test=users-pane-remove]', { visible: true, timeout: 5000 })

  // 4. remove, confirmed
  await p.click('[data-test=users-pane-remove]')
  await confirm(p, RED !== 'no-remove')
  ok('8 remove (after the confirmation) takes the row out', !(await rowKeys(p)).includes('m:HUM-3'))

  // 5. your own row cannot be removed
  await p.click(row('m:HUM-1'))
  await sleep(300)
  const selfRemove = await p.$eval('[data-test=users-pane-remove]', (b) => b.disabled).catch(() => null)
  ok('9 your own row: remove is disabled', selfRemove === true && Boolean(await p.$('[data-test=users-pane-locked]')))
  ok('9b CONTROL your own row: no reset password', !(await p.$('[data-test=users-pane-reset-password]')))

  // 6. invite
  await p.click('[data-test=users-invite-open]')
  await p.waitForSelector('[data-test=users-invite-form]', { visible: true, timeout: 5000 })
  await p.type('[data-test=users-invite-email]', 'E2E-Invitee@example.com')
  await p.select('[data-test=users-invite-role]', 'visitor')
  await p.click('[data-test=users-invite-send]')
  await p.waitForSelector(row('i:e2e-invitee@example.com'), { visible: true, timeout: 5000 }).catch(() => null)
  ok('10 invite adds a pending row with its role', /visitor/i.test(await rowRole(p, 'i:e2e-invitee@example.com')), await rowKeys(p))
  const newStatus = await statusOf(p, 'i:e2e-invitee@example.com')
  ok('10a SPL-1232 the new, unmailed invite reads not sent', newStatus?.status === 'not_sent' && newStatus.text === 'not sent', newStatus)
  const notice = await text(p, '[data-test=users-pane-notice]')
  ok('10b the pane moves to the new invite and keeps the notice', notice.includes('e2e-invitee@example.com') && (await text(p, '[data-test=users-pane-email]')) === 'e2e-invitee@example.com', { notice })
  // 047 W13: the invite's sign-in link, for when no mail arrived
  const link = await p.$eval('[data-test=users-pane-copy-link]', (e) => e.getAttribute('data-link')).catch(() => '')
  await browser.defaultBrowserContext().overridePermissions(server.base, ['clipboard-read', 'clipboard-write', 'clipboard-sanitized-write'])
  await p.click('[data-test=users-pane-copy-link]').catch(() => null)
  await sleep(200)
  const clip = await p.evaluate(() => navigator.clipboard.readText()).catch((e) => 'ERR ' + e)
  // SPL-1231: the link also carries the invitee's address as login_hint
  ok('10c Copy invite link copies <origin>/login?tenant=<the tenant>&login_hint=<the invitee>', /^http:\/\/127\.0\.0\.1:\d+\/login\?tenant=[a-z0-9-]+&login_hint=e2e-invitee%40example\.com$/.test(link) && clip === link &&
    /copied/i.test(await text(p, '[data-test=users-pane-copy-link]')), { link, clip })

  // 6b. CLE-77780: the create never mails (no mail without a click). An unmailed
  // invite shows "Send the invite email"; clicking it sends the mail and the
  // button becomes "Resend" (distinct actions, both explicit).
  await p.click(row('i:e2e-invitee@example.com'))
  await p.waitForSelector('[data-test=users-pane-send-mail]', { visible: true, timeout: 5000 })
  await p.click('[data-test=users-pane-send-mail]')
  await sleep(300)
  const sentNotice = await text(p, '[data-test=users-pane-notice]')
  ok('10d Send the invite email mails it and the button turns into Resend',
    /sent/i.test(sentNotice) && Boolean(await p.$('[data-test=users-pane-resend]')) && !(await p.$('[data-test=users-pane-send-mail]')),
    { sentNotice })
  const sentStatus = await statusOf(p, 'i:e2e-invitee@example.com')
  ok('10d2 SPL-1232 once mailed the status column reads sent', sentStatus?.status === 'sent' && sentStatus.text === 'sent', sentStatus)

  // 6c. HUM-10 2026-10-03: the prd sequence. After the mail went out the owner
  // submitted the invite form again for the same address and pressed Resend
  // twice; the page then said "not sent" with no word on what happened. Now
  // the row says when it was mailed, a second submit opens the existing invite
  // and says so, and a too-soon Resend says the earlier mail stands.
  const sentSub = await text(p, `${row('i:e2e-invitee@example.com')} [data-test=users-invite-sub]`)
  ok('10e the row says the invite was mailed, with the time', /sent \d{4}-\d{2}-\d{2} \d{2}:\d{2}/.test(sentSub), { sentSub })
  await p.click('[data-test=users-invite-open]')
  await p.waitForSelector('[data-test=users-invite-form]', { visible: true, timeout: 5000 })
  await p.type('[data-test=users-invite-email]', 'e2e-invitee@example.com')
  await p.click('[data-test=users-invite-send]')
  await p.waitForSelector('[data-test=users-pane][data-kind=invite]', { visible: true, timeout: 5000 }).catch(() => null)
  const againNotice = await text(p, '[data-test=users-pane-notice]')
  const againSub = await text(p, `${row('i:e2e-invitee@example.com')} [data-test=users-invite-sub]`)
  ok('10f a second invite for the same address opens the pending one, says so, and keeps it mailed',
    /already has a pending invite/i.test(againNotice) && /mailed \d{4}-/.test(againNotice) && /sent \d{4}-/.test(againSub) &&
    (await text(p, '[data-test=users-pane-email]')) === 'e2e-invitee@example.com' && Boolean(await p.$('[data-test=users-pane-resend]')),
    { againNotice, againSub })
  await p.click('[data-test=users-pane-resend]')
  await sleep(300)
  const limitNotice = await text(p, '[data-test=users-pane-notice]')
  ok('10g a Resend inside the gap says it was not sent again and when the earlier mail went',
    /not sent again/i.test(limitNotice) && /\d{4}-\d{2}-\d{2} \d{2}:\d{2}/.test(limitNotice) &&
    /^Sent \d{4}-/.test(await text(p, '[data-test=users-pane-invite-mailed]')),
    { limitNotice, mailed: await text(p, '[data-test=users-pane-invite-mailed]') })
  if (process.env.SHOT_DIR) await p.screenshot({ path: `${process.env.SHOT_DIR}/users-hum10-resend.png` })

  // 7. revoke, confirmed
  await p.click(row('i:e2e-invitee@example.com'))
  await p.waitForSelector('[data-test=users-pane-revoke]', { visible: true, timeout: 5000 })
  await p.click('[data-test=users-pane-revoke]')
  await confirm(p, true)
  ok('11 revoke (after the confirmation) takes the invite out', !(await rowKeys(p)).includes('i:e2e-invitee@example.com'))
  // SPL-5056: the People card names the whole set for a reader who may list members
  await p.goto(server.base + '/people/HUM-12', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector('[data-test=person-role]', { visible: true, timeout: 10000 }).catch(() => null)
  await sleep(500)
  const personRole = await text(p, '[data-test=person-role]')
  ok('11b the People card shows every role, the primary first', personRole === 'Tester, Regular user', { personRole })
  ok('12 no page errors', errors.length === 0, errors)
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(failed.length ? `FAIL: ${failed.length}/${results.length} checks failed` : `${results.length}/${results.length} checks passed`)
process.exit(failed.length ? 1 : 0)

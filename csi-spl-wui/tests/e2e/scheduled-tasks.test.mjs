// Spec 187 row S9 (SPL-7603): the scheduled tasks on the mock bundle, at
// 1440 px, through the web UI row S8 built (SPL-7559) and its mock twin
// (utils/spool-client-tasks-mock.mjs).
//
// Cases (spec 187 section 9, row S9; plan 3.12):
//   T1  Settings -> Scheduled tasks: each of the four templates (section 7)
//       fills the editor (name, object, query, when, action; the agent
//       templates their prompt) and saves as a row
//   T2  edit a task: the new name is the row's
//   T3  pause and resume: the row's state follows
//   T4  run now: the row's last run reads done; the history lists the runs,
//       newest first, and its link opens the result, a reply in the task's
//       topic in #scheduled-runs (6.1, D12)
//   T5  a cron task (4.2.1): the editor lists its next three times, the
//       ones the rule gives in its zone, and the saved row has a next run
//   T6  the one dialog (D21, D23) from a channel row, a topic card, an
//       issue (its row menu and the open issue's button) and an epic, each
//       listing only its own tasks; a New task from the topic binds it
//       (topic:<id>, D24)
//
//   T7  edit a hub-shaped topic task (trigger_spec.at = 0001-01-01T00:00:00Z,
//       non-UTC tz) from the topic dialog: editor opens visible on top and
//       save updates the row (SPL-8537)
//
// Red control (plan 3.12): skip the template fill (the Manager opens an
// empty form for a template) and T1 finds an empty editor; on origin/master
// before SPL-8537, T7 fails with RangeError in taskForm/localAt and no editor opens.
//
// Run:
//   BASE_URL=http://127.0.0.1:4321 node tests/e2e/scheduled-tasks.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const results = []
function check(name, pass, ev) {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}

async function launch() {
  const require = createRequire(import.meta.url)
  for (const spec of [process.env.PUPPETEER_CORE, 'puppeteer-core'].filter(Boolean)) {
    try {
      const href = spec.startsWith('/') ? pathToFileURL(spec).href : pathToFileURL(require.resolve(spec)).href
      const mod = await import(href)
      const puppeteer = mod.default ?? mod
      return puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

const NAV = Number(process.env.NAV_TIMEOUT ?? 90000)

const signIn = (p) => p.evaluate(() => {
  const session = document.querySelector('#__nuxt')?.__vue_app__?.config?.globalProperties?.$pinia?._s.get('session')
  if (!session) return false
  session.adopt({ hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' })
  return true
})
const go = (p, path) => p.evaluate((path) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(path), path)
const visible = (p, sel, timeout = 15000) => p.waitForSelector(sel, { visible: true, timeout }).then(() => true, () => false)
const gone = (p, sel, timeout = 5000) => p.waitForFunction((s) => !document.querySelector(s), { timeout }, sel).then(() => true, () => false)
const clickSel = (p, sel) => p.evaluate((s) => { const el = document.querySelector(s); el?.click(); return Boolean(el) }, sel)

/* a form field as the person sets it: the value, then the event v-model listens to */
const setField = (p, sel, value) => p.evaluate((s, v) => {
  const el = document.querySelector(s)
  if (!el) return false
  el.value = v
  el.dispatchEvent(new Event(el.tagName === 'SELECT' ? 'change' : 'input', { bubbles: true }))
  return true
}, sel, value)

async function openPage(browser, base) {
  const p = await browser.newPage()
  await p.setViewport({ width: 1440, height: 900 })
  const resp = await p.goto(`${base}/`, { waitUntil: 'networkidle2', timeout: NAV })
  if (!resp?.ok()) throw new Error(`the app shell answered ${resp?.status()}`)
  await p.waitForSelector('[data-test=top-bar]', { timeout: NAV })
  if (!(await signIn(p))) throw new Error('no session store')
  return p
}

/* the open editor's fields, as the person reads them */
const editorState = (p) => p.evaluate(() => {
  const ed = document.querySelector('[data-test=sched-editor]')
  if (!ed) return null
  const val = (s) => ed.querySelector(s)?.value ?? null
  return {
    name: val('[data-test=sched-editor-name]'),
    object: val('[data-test=sched-editor-object]'),
    where: val('[data-test=sched-editor-where]'),
    query: val('[data-test=sched-editor-query]'),
    trigger: ed.querySelector('input[name=sched-trigger]:checked')?.value || '',
    atTime: val('[data-test=sched-editor-at-time]'),
    weekdays: [...ed.querySelectorAll('[data-test^=sched-editor-weekday-]:checked')].map((e) => Number(e.value)),
    action: val('[data-test=sched-editor-action]'),
    mentionAssignee: ed.querySelector('[data-test=sched-editor-mention-assignee]')?.checked ?? null,
    prompt: val('[data-test=sched-editor-prompt]'),
    summary: ed.querySelector('[data-test=sched-editor-summary]')?.textContent.trim() || '',
  }
})

/* the rows of the list in `root` (the Settings section or the dialog) */
const rowsIn = (p, root) => p.evaluate((r) => [...document.querySelectorAll(`${r} [data-test=sched-tasks-row]`)].map((row) => ({
  id: row.getAttribute('data-id'),
  state: row.getAttribute('data-state'),
  name: row.querySelector('[data-test=sched-tasks-name]')?.textContent.trim() || '',
  last: row.querySelector('[data-test=sched-tasks-last]')?.textContent.trim() || '',
  next: row.querySelector('[data-test=sched-tasks-next]')?.textContent.trim() || '',
  stateText: row.querySelector('[data-test=sched-tasks-state]')?.textContent.trim() || '',
})), root)
const waitRow = (p, root, name, cond = '', timeout = 10000) => p.waitForFunction((r, n, c) => [...document.querySelectorAll(`${r} [data-test=sched-tasks-row]`)].some((row) =>
  row.querySelector('[data-test=sched-tasks-name]')?.textContent.trim() === n && (!c || row.matches(c))), { timeout }, root, name, cond).then(() => true, () => false)
/* a row's action button (Edit, Pause / Resume, Run now, History, Delete) */
const rowAct = (p, root, name, act) => p.evaluate((r, n, a) => {
  const row = [...document.querySelectorAll(`${r} [data-test=sched-tasks-row]`)].find((x) => x.querySelector('[data-test=sched-tasks-name]')?.textContent.trim() === n)
  const b = row?.querySelector(`[data-test=sched-tasks-${a}]`)
  if (!b || b.disabled) return false
  b.click()
  return true
}, root, name, act)

async function saveEditor(p) {
  await clickSel(p, '[data-test=sched-editor-save]')
  return gone(p, '[data-test=sched-editor]', 10000)
}

const SETTINGS = '[data-test=tenant-settings-scheduled-tasks]'

/* section 7's four templates, as utils/scheduled-tasks.mjs taskTemplateForm fills them */
const TEMPLATES = [
  { id: 'channel_digest', name: 'Daily digest of a channel', object: 'message', query: 'after:1d', trigger: 'daily', atTime: '08:00', action: 'agent', prompt: true },
  { id: 'stale_issues', name: 'Nudge stale issues', object: 'issue', query: 'status:wip idle:7d', trigger: 'weekly', atTime: '09:00', weekdays: [1], action: 'notify', mentionAssignee: true },
  { id: 'idle_topics', name: 'Archive idle topics', object: 'topic', query: 'idle:30d', trigger: 'daily', atTime: '03:00', action: 'archive' },
  { id: 'weekly_status', name: 'Weekly status report', object: 'issue', query: 'changed:7d', trigger: 'weekly', atTime: '15:00', weekdays: [5], action: 'agent', prompt: true },
]

/* T1: each template fills the editor and saves as a row */
async function templates(p) {
  for (const tpl of TEMPLATES) {
    const tag = `T1 template ${tpl.id}`
    await setField(p, `${SETTINGS} [data-test=sched-tasks-template]`, tpl.id)
    const up = await visible(p, '[data-test=sched-editor]')
    const s = up ? await editorState(p) : null
    const filled = Boolean(s) && s.name === tpl.name && s.object === tpl.object && s.query === tpl.query && s.trigger === tpl.trigger && s.atTime === tpl.atTime && s.action === tpl.action
    check(`${tag}: the editor opens filled (name, object, query, when, action)`, filled, s)
    if (tpl.weekdays) check(`${tag}: its weekdays`, JSON.stringify(s?.weekdays) === JSON.stringify(tpl.weekdays), s?.weekdays)
    if (tpl.mentionAssignee) check(`${tag}: it mentions the assignee (D22)`, s?.mentionAssignee === true, s?.mentionAssignee)
    if (tpl.prompt) check(`${tag}: the agent prompt is filled`, Boolean(s?.prompt && s.prompt.trim().length > 20), s?.prompt)
    check(`${tag}: the summary sentence is written`, Boolean(s?.summary) && !s.summary.includes('tasks.'), s?.summary)
    const saved = up && await saveEditor(p)
    check(`${tag}: it saves as a row, on`, saved && await waitRow(p, SETTINGS, tpl.name, '[data-state=on]'), await rowsIn(p, SETTINGS))
    if (!saved) {
      await clickSel(p, '[data-test=sched-editor-cancel]')
      await gone(p, '[data-test=sched-editor]')
    }
  }
}

/* T2: edit a task's name */
async function edit(p) {
  const tag = 'T2 edit'
  const opened = await rowAct(p, SETTINGS, 'Archive idle topics', 'edit') && await visible(p, '[data-test=sched-editor]')
  const before = opened ? await editorState(p) : null
  check(`${tag}: the editor opens with the task's fields`, before?.name === 'Archive idle topics' && before.query === 'idle:30d' && before.action === 'archive', before)
  await setField(p, '[data-test=sched-editor-name]', 'Archive old topics')
  const saved = opened && await saveEditor(p)
  const renamed = saved && await waitRow(p, SETTINGS, 'Archive old topics')
  const rows = await rowsIn(p, SETTINGS)
  check(`${tag}: the row has the new name, and only that row changed`, renamed && !rows.some((r) => r.name === 'Archive idle topics') && rows.length === TEMPLATES.length, rows)
}

/* T3: pause, then resume */
async function pauseResume(p) {
  const tag = 'T3'
  const name = 'Nudge stale issues'
  check(`${tag} pause: the button is there`, await rowAct(p, SETTINGS, name, 'toggle'))
  const paused = await waitRow(p, SETTINGS, name, '[data-state=paused]')
  const row = (await rowsIn(p, SETTINGS)).find((r) => r.name === name)
  check(`${tag} pause: the row reads Paused`, paused && row?.stateText === 'Paused', row)
  check(`${tag} resume: the button is there`, await rowAct(p, SETTINGS, name, 'toggle'))
  const on = await waitRow(p, SETTINGS, name, '[data-state=on]')
  const row2 = (await rowsIn(p, SETTINGS)).find((r) => r.name === name)
  check(`${tag} resume: the row reads On`, on && row2?.stateText === 'On', row2)
}

/* the next three fire times of "0 9 * * 1-5" in UTC, from now: weekdays at 09:00 */
function weekdayNines(now, n = 3) {
  const out = []
  const d = new Date(now)
  for (let day = 0; out.length < n && day < 14; day++) {
    const at = Date.UTC(d.getUTCFullYear(), d.getUTCMonth(), d.getUTCDate() + day, 9, 0)
    const wd = new Date(at).getUTCDay()
    if (at > now && wd >= 1 && wd <= 5) out.push(new Date(at).toISOString().slice(0, 16).replace('T', ' '))
  }
  return out
}

/* T5: a cron task; the editor reads its next three times */
async function cron(p) {
  const tag = 'T5 cron'
  await clickSel(p, `${SETTINGS} [data-test=sched-tasks-new]`)
  await visible(p, '[data-test=sched-editor]')
  await setField(p, '[data-test=sched-editor-name]', 'Weekday morning check')
  await p.evaluate(() => { const d = document.querySelector('[data-test=sched-editor-advanced]'); if (d) d.open = true })
  await clickSel(p, '[data-test=sched-trigger-cron]')
  await visible(p, '[data-test=sched-editor-cron]')
  /* the client works its times out between these two reads: a run across 09:00 UTC may see either list */
  const before = Date.now()
  await setField(p, '[data-test=sched-editor-cron]', '0 9 * * 1-5')
  await setField(p, '[data-test=sched-editor-tz]', 'UTC')
  await setField(p, '[data-test=sched-editor-mention]', '@HUM-1')
  const listed = await p.waitForFunction(() => document.querySelectorAll('[data-test=sched-editor-cron-next] li').length === 3 &&
    !document.querySelector('[data-test=sched-editor-cron-next] li.muted'), { timeout: 5000 }).then(() => true, () => false)
  const next = await p.$$eval('[data-test=sched-editor-cron-next] li', (els) => els.map((e) => e.textContent.trim()))
  const wants = [weekdayNines(before), weekdayNines(Date.now())]
  const want = wants.find((w) => JSON.stringify(next) === JSON.stringify(w)) || wants[0]
  check(`${tag}: the editor lists the next three times, weekdays at 09:00 UTC`, listed && JSON.stringify(next) === JSON.stringify(want), { listed, next, want })
  const s = await editorState(p)
  check(`${tag}: the summary names the rule and its next times`, Boolean(s?.summary.includes('0 9 * * 1-5')) && want.every((w) => s.summary.includes(w)), s?.summary)
  const saved = await saveEditor(p)
  const row = saved && await waitRow(p, SETTINGS, 'Weekday morning check') ? (await rowsIn(p, SETTINGS)).find((r) => r.name === 'Weekday morning check') : null
  check(`${tag}: it saves as a row with a next run`, Boolean(row) && /^Next run: \d{4}-\d{2}-\d{2} \d{2}:\d{2}/.test(row.next), row)
}

/* T4: run now twice; the history; its link opens the result as a reply in #scheduled-runs */
async function runNow(p) {
  const tag = 'T4'
  const name = 'Weekly status report'
  const before = (await rowsIn(p, SETTINGS)).find((r) => r.name === name)
  check(`${tag}: before a run the last run reads none yet`, before?.last === 'Last run: none yet', before)
  let ran = true
  for (let i = 0; i < 2; i++) {
    await rowAct(p, SETTINGS, name, 'run')
    ran = await p.waitForFunction((r, n) => [...document.querySelectorAll(`${r} [data-test=sched-tasks-row]`)].some((row) =>
      row.querySelector('[data-test=sched-tasks-name]')?.textContent.trim() === n && row.querySelector('[data-test=sched-tasks-last]')?.textContent.includes('done') &&
      !row.querySelector('[data-test=sched-tasks-run]')?.disabled), { timeout: 10000 }, SETTINGS, name).then(() => ran, () => false)
  }
  const after = (await rowsIn(p, SETTINGS)).find((r) => r.name === name)
  check(`${tag} run now: the last run reads done`, ran && after?.last === 'Last run: done', { ran, ...after })
  check(`${tag} history: the button is there`, await rowAct(p, SETTINGS, name, 'history'))
  const listed = await visible(p, '[data-test=sched-history] [data-test=sched-history-row]')
  const hist = await p.$$eval('[data-test=sched-history-row]', (els) => els.map((e) => ({ outcome: e.getAttribute('data-outcome'), link: e.querySelector('[data-test=sched-history-link]')?.getAttribute('href') || '' })))
  check(`${tag} history: two runs, each done and linked to its result`, listed && hist.length === 2 && hist.every((h) => h.outcome === 'ok' && /\/m\/[0-9a-f-]{36}$/.test(h.link)), hist)
  const resultId = (hist[0]?.link || '').split('/m/')[1] || ''
  await clickSel(p, '[data-test=sched-history-row] [data-test=sched-history-link]')
  const landed = await p.waitForFunction(() => location.pathname.endsWith('/channel/scheduled-runs') && new URLSearchParams(location.search).get('topic'), { timeout: 15000 }).then(() => true, () => false)
  const marked = await visible(p, `.msg[data-msg-id="${resultId}"].open-focus`)
  const shown = await p.evaluate((id) => {
    const el = [...document.querySelectorAll(`.msg[data-msg-id="${id}"]`)].find((e) => e.getBoundingClientRect().height > 0)
    return { url: location.pathname + location.search, text: el?.textContent.replace(/\s+/g, ' ').trim() || '' }
  }, resultId)
  check(`${tag} result: the link opens #scheduled-runs with the task's topic open`, landed, shown.url)
  check(`${tag} result: the newest run's reply is shown, marked, naming the task and its outcome`, marked && shown.text.includes(`${name}: ok, 1 / 1`), shown)
}

async function settings(browser, base) {
  const p = await openPage(browser, base)
  await go(p, '/tenant-settings/scheduled-tasks')
  const up = await visible(p, `${SETTINGS} [data-test=sched-tasks-template]`, 30000)
  check('Settings: the Scheduled tasks section lists the workspace\'s tasks, none yet', up && await visible(p, `${SETTINGS} [data-test=sched-tasks-empty]`))
  if (!up) { await p.close(); return }
  await templates(p)
  await edit(p)
  await pauseResume(p)
  await cron(p)
  await runNow(p)
  await p.close()
}

/* the #alerts card of the mock (add-to-note.test.mjs's) */
const ALERTS_CARD = 'article.msg[data-msg-id="66666666-6666-4666-8666-666666666666"]'
const DIALOG = '[data-test=sched-dialog]'

/* the mock workspace starts with no issue: make one (the New issue row), its key */
async function newIssue(p, title) {
  await p.click('[data-test=issues-new]')
  await p.waitForSelector('[data-test=issues-newrow-title]', { visible: true, timeout: 5000 })
  await p.type('[data-test=issues-new-attr_context]', 'why')
  await p.type('[data-test=issues-newrow-title]', title)
  await p.keyboard.press('Enter')
  return p.waitForFunction((want) => {
    const row = [...document.querySelectorAll('[data-test=issues-row]')].find((r) => r.querySelector('.issues-title')?.textContent.trim() === want)
    return !document.querySelector('[data-test=issues-newrow]') && row ? row.getAttribute('data-key') : false
  }, { timeout: 5000 }, title).then((h) => h.jsonValue())
}

/* the dialog is up for `kind` (and `id`) and its list has loaded: the names it lists */
async function dialogNames(p, kind, id) {
  const sel = `${DIALOG}[data-kind="${kind}"]${id ? `[data-id="${id}"]` : ''}`
  const shown = await visible(p, `${sel} [data-test=sched-tasks-template]`)
  const loaded = shown && await p.waitForFunction((s) => document.querySelector(`${s} [data-test=sched-tasks-list], ${s} [data-test=sched-tasks-empty]`), { timeout: 10000 }, sel).then(() => true, () => false)
  const names = loaded ? (await rowsIn(p, sel)).map((r) => r.name).sort() : null
  return { up: loaded, shown, names }
}

async function closeDialog(p) {
  await p.keyboard.press('Escape')
  await gone(p, DIALOG)
}

/* T6: the one dialog from an issue, an epic, a channel and a topic */
async function dialogs(browser, base) {
  const p = await openPage(browser, base)
  await go(p, '/issues')
  await visible(p, '[data-test=issues-page]')
  const key = await newIssue(p, 'Fix the login')
  /* seed before the first task read (the mock reads spool.mock.tasks once): one task per object, and decoys */
  const seed = [
    { name: 'Alerts sweep', scope_object: 'topic', scope_where: ['alerts'], scope_query: '' },
    { name: 'Lobby sweep', scope_object: 'topic', scope_where: ['lobby'], scope_query: '' },
    { name: 'Issue nudge', scope_object: 'issue', scope_where: [], scope_query: `key:${key}` },
    { name: 'Other issue nudge', scope_object: 'issue', scope_where: [], scope_query: 'key:SPL-999' },
    { name: 'Epic report', scope_object: 'issue', scope_where: [], scope_query: 'epic:SPL-1' },
  ].map((t, i) => ({ task_id: `00000000-0000-4000-8000-00000000000${i + 1}`, trigger_kind: 'daily', trigger_spec: { at: '08:00' }, tz: 'UTC', action_kind: 'archive', action_spec: {}, max_objects: 100, owner_id: 'HUM-1', ...t }))
  await p.evaluate((s) => localStorage.setItem('spool.mock.tasks', JSON.stringify(s)), seed)

  /* an issue: its row menu */
  const row = `[data-test=issues-row][data-key="${key}"]`
  const box = await p.$eval(row, (el) => { const b = el.getBoundingClientRect(); return { x: b.x + Math.min(40, b.width / 2), y: b.y + b.height / 2 } })
  await p.mouse.click(box.x, box.y, { button: 'right' })
  await visible(p, '[data-test=issues-ctxmenu]')
  check('T6 issue: the row menu has Scheduled tasks', await clickSel(p, '[data-test=issues-ctxmenu-tasks]'))
  let d = await dialogNames(p, 'issue', key)
  check('T6 issue (row menu): the dialog lists only that issue\'s task', d.up && JSON.stringify(d.names) === '["Issue nudge"]', d)
  await closeDialog(p)

  /* the open issue's header button */
  await go(p, `/issues?issue=${key}`)
  await visible(p, '[data-test=issues-detail-archive]')
  check('T6 issue: the open issue has the Scheduled tasks button', await p.evaluate(() => {
    const b = [...document.querySelectorAll('[data-test=issues-detail-tasks]')].find((e) => e.offsetParent)
    b?.click()
    return Boolean(b)
  }))
  d = await dialogNames(p, 'issue', key)
  check('T6 issue (header button): the same dialog, only that issue\'s task', d.up && JSON.stringify(d.names) === '["Issue nudge"]', d)
  await closeDialog(p)

  /* an epic: the title-row button on its filtered view */
  await go(p, '/issues?epic=SPL-1')
  await visible(p, '[data-test=issues-page]')
  const ready = await p.waitForFunction(() => { const b = document.querySelector('[data-test=issues-epic-menu]'); return b && b.getAttribute('data-disabled') !== 'true' }, { timeout: 10000 }).then(() => true, () => false)
  await clickSel(p, '[data-test=issues-epic-menu]')
  await visible(p, '[data-test=issues-ctxmenu]')
  check('T6 epic: its menu has Scheduled tasks', ready && await clickSel(p, '[data-test=issues-ctxmenu-tasks]'), { ready })
  d = await dialogNames(p, 'epic', 'SPL-1')
  check('T6 epic: the dialog lists only the epic\'s task', d.up && JSON.stringify(d.names) === '["Epic report"]', d)
  await closeDialog(p)

  /* a channel row: #alerts */
  await go(p, '/channel/alerts')
  await visible(p, ALERTS_CARD)
  await visible(p, '[data-testid=sidebar-row-menu][data-menu-id="ch:alerts"]')
  await clickSel(p, '[data-testid=sidebar-row-menu][data-menu-id="ch:alerts"]')
  await visible(p, '[data-testid=sidebar-row-menu-panel]')
  check('T6 channel: the row menu has Scheduled tasks', await clickSel(p, '[data-testid=sidebar-row-menu-scheduled-tasks]'))
  d = await dialogNames(p, 'channel', 'alerts')
  check('T6 channel: the dialog lists only #alerts\'s task', d.up && JSON.stringify(d.names) === '["Alerts sweep"]', d)
  await closeDialog(p)

  /* a topic card: its menu; nothing bound to it yet, then a New task binds it */
  await p.evaluate((sel) => document.querySelector(`${sel} [data-testid=msg-menu-btn]`)?.click(), ALERTS_CARD)
  await visible(p, '[data-testid=msg-menu]')
  check('T6 topic: the topic card menu has Scheduled tasks', await clickSel(p, '[data-testid=msg-menu-topic-tasks]'))
  d = await dialogNames(p, 'topic', '')
  const topicId = await p.$eval(DIALOG, (el) => el.getAttribute('data-id')).catch(() => '')
  check('T6 topic: the dialog lists none of the channel\'s, issue\'s or epic\'s tasks', d.up && Boolean(topicId) && JSON.stringify(d.names) === '[]', { ...d, topicId })
  await clickSel(p, `${DIALOG} [data-test=sched-tasks-new]`)
  await visible(p, '[data-test=sched-editor]')
  const s = await editorState(p)
  check('T6 topic: New task binds the topic in its channel (D24)', s?.object === 'topic' && s.where === 'alerts' && s.query.split(/\s+/).includes(`topic:${topicId}`), s)
  await setField(p, '[data-test=sched-editor-name]', 'Topic follow-up')
  await setField(p, '[data-test=sched-editor-mention]', '@HUM-1')
  const saved = await saveEditor(p)
  const listed = saved && await waitRow(p, DIALOG, 'Topic follow-up')
  const rows = await rowsIn(p, DIALOG)
  check('T6 topic: the bound task saves into the topic\'s dialog, alone', listed && JSON.stringify(rows.map((r) => r.name)) === '["Topic follow-up"]', rows)
  await closeDialog(p)
  await p.close()
}

/* T7: edit a task the member owns in the topic dialog, with Go's zero time.Time in trigger_spec.at */
async function topicEdit(browser, base) {
  const p = await openPage(browser, base)
  const topicId = 'ffffffff-ffff-4fff-8fff-ffffffffffff'
  const seed = [{
    task_id: '11111111-1111-4111-8111-111111111111',
    name: 'hourly triage for orchestrator',
    owner_id: 'HUM-1',
    scope_object: 'topic',
    scope_where: ['alerts'],
    scope_query: `topic:${topicId}`,
    max_objects: 100,
    trigger_kind: 'every_n_minutes',
    trigger_spec: { at: '0001-01-01T00:00:00Z', interval_min: 60 },
    tz: 'Europe/Sofia',
    action_kind: 'agent',
    action_spec: { prompt: 'triage this topic' },
    state: 'on',
  }]
  await p.evaluate((s) => localStorage.setItem('spool.mock.tasks', JSON.stringify(s)), seed)
  await go(p, '/channel/alerts')
  await visible(p, ALERTS_CARD)
  await p.evaluate((sel) => document.querySelector(`${sel} [data-testid=msg-menu-btn]`)?.click(), ALERTS_CARD)
  await visible(p, '[data-testid=msg-menu-topic-tasks]')
  await clickSel(p, '[data-testid=msg-menu-topic-tasks]')
  const up = await dialogNames(p, 'topic', topicId)
  check('T7 topic edit: dialog lists the member-owned task', up.up && JSON.stringify(up.names) === '["hourly triage for orchestrator"]', up)
  const clicked = await rowAct(p, DIALOG, 'hourly triage for orchestrator', 'edit')
  const edVisible = clicked && await visible(p, '[data-test=sched-editor]', 5000)
  const onTop = edVisible && await p.evaluate(() => {
    const input = document.querySelector('[data-test=sched-editor-name]')
    if (!input) return false
    const r = input.getBoundingClientRect()
    const hit = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2)
    return r.width > 0 && r.height > 0 && hit === input
  })
  check('T7 topic edit: clicking Edit opens the editor visible and on top', clicked && edVisible && onTop, { clicked, edVisible, onTop })
  if (edVisible) {
    await setField(p, '[data-test=sched-editor-name]', 'hourly triage v2')
    const saved = await saveEditor(p)
    const updated = saved && await waitRow(p, DIALOG, 'hourly triage v2')
    const rows = await rowsIn(p, DIALOG)
    check('T7 topic edit: save updates the task in the dialog', updated && JSON.stringify(rows.map((r) => r.name)) === '["hourly triage v2"]', rows)
  } else {
    check('T7 topic edit: save updates the task in the dialog', false, 'editor did not open')
  }
  await closeDialog(p)
  await p.close()
}

const server = await startServer()
const browser = await launch()
let code = 0
try {
  await settings(browser, server.base)
  await dialogs(browser, server.base)
  await topicEdit(browser, server.base)
} catch (e) {
  console.error(e)
  code = 1
} finally {
  await browser.close()
  await server.stop()
}
const failed = results.filter((r) => !r.ok)
console.log(`\nscheduled-tasks: ${results.length - failed.length}/${results.length} passed`)
process.exit(code || (failed.length ? 1 : 0))

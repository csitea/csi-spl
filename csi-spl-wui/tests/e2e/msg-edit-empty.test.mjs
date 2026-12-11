// SPL-5057 (HUM-24, topic 4d98c1cf): a sent message edited down to no text
// left the box with no way out. "the field stays empty and can be neither
// deleted nor closed". The hub stays strict (empty_body), so the way out is
// the browser's: a visible Cancel that keeps the original text, and a Save on
// an empty box that asks to delete the message. Nothing is deleted unasked.
//
// SPL-7361 (owner HUM-10, t1 1b0cc8ad, msg f44c1cb7): "this buttons should
// be with icons and not text - abou the same size". Section 0 proves Cancel
// and Save are icon-only, carry their names, and are the same square within
// 2 px, at desktop 1440 and phone 390 (there at least the 44 px tap target).
//
// Run:
//   BASE_URL=<generated bundle> pnpm run test:e2e msg-edit-empty
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { applyViewport, CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
/* a reply of HUM-1: a plain message (is_parent 0), so its delete is the message confirm */
/* SPL-7357: the #lobby topic aaaa... (its opening card is 1111..., mock-data.mjs); /t/<id> now opens an id in its place, and 1111... is that card's msg_id, not a topic */
const OWNER_TOPIC = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
const REPLY = '13131313-1313-4313-8313-131313131313'
const ORIGINAL = 'a reply line, about to be emptied'
const REPLY_ROW = {
  v: 1, msg_id: REPLY, task_id: REPLY, ts: '2026-10-06T10:06:00Z',
  from: 'HUM-1', from_box: 'box-wui', to: '@channel', to_box: 'box-wui',
  kind: 'note', body: ORIGINAL, channel: 'lobby',
  parent_task_id: OWNER_TOPIC, is_parent: 0, files: [],
}
const MOCK_SESSION = { hum: 'HUM-1', name: 'Member', email: 'member@example.com', t: 'mock' }
const ROW = `article.msg[data-msg-id="${REPLY}"]`
const BOX = `${ROW} [data-test=msg-edit-box]`
const CANCEL = `${ROW} [data-test=msg-edit-cancel]`
const SAVE = `${ROW} [data-test=msg-edit-save]`
const DIALOG = '[data-testid=msg-delete-confirm]'
const DESKTOP = { name: 'desktop 1440x900', width: 1440, height: 900 }
const PHONE = { name: 'phone 390x844', width: 390, height: 844 }
const TAP_MIN = 44

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
async function until(read, want, ms = 5000) {
  const t0 = Date.now()
  let v = await read()
  while (!want(v) && Date.now() - t0 < ms) {
    await sleep(100)
    v = await read()
  }
  return v
}

/**
 * SPL-7710: press a control where it IS, once it has stopped moving. Emptying
 * the box changes the card's height; the card's ResizeObserver and the pane's
 * scroll clamp settle on a later frame (the pane scrolled 175 -> 78 px about
 * 44 ms after the Backspace, measured), and under CPU load that frame came
 * after page.click() had taken its point: the press missed Cancel and focus
 * left the box (wf 10 run 48732257827, shard 4/8). So wait for the same box on
 * two frames in a row with the control on top at its centre, then press there.
 * A control that is still but covered (on a hosted runner Cancel came to rest
 * under the pane header's card-clip control, wf 10 run 48811270479, 2/2) is
 * scrolled to the middle of its pane, as a person would scroll before
 * pressing; it still has to be on top at its centre to be pressed. On giving
 * up the error says why (the last frame's reason and the try count).
 */
async function clickSteady(p, sel, ms = 10000) {
  const t0 = Date.now()
  let at = null
  let why = 'no frame ran'
  let tries = 0
  while (!at && Date.now() - t0 < ms) {
    tries += 1
    const got = await p.evaluate((sel) => new Promise((done) => {
      const rect = () => {
        const el = document.querySelector(sel)
        if (!el) return ''
        const r = el.getBoundingClientRect()
        return [r.x, r.y, r.width, r.height].map((n) => Math.round(n)).join()
      }
      const name = (n) => (n ? `${n.tagName.toLowerCase()}.${String(n.className?.baseVal ?? n.className ?? '').trim().split(/\s+/).slice(0, 3).join('.')}[${n.getAttribute?.('data-test') || ''}]` : 'null')
      requestAnimationFrame(() => {
        const a = rect()
        requestAnimationFrame(() => {
          const el = document.querySelector(sel)
          const b = rect()
          if (!el || !a) return done({ why: `absent a=${a} b=${b}` })
          if (a !== b) return done({ why: `moved ${a} -> ${b}` })
          const r = el.getBoundingClientRect()
          const x = r.x + r.width / 2
          const y = r.y + r.height / 2
          const hit = document.elementFromPoint(x, y)
          if (hit && el.contains(hit)) return done({ at: { x, y } })
          /* off screen, or covered (wf 10 run 48804385244: under the pane
             header's card-clip control): bring it to the middle of its pane */
          el.scrollIntoView({ block: 'center' })
          done({ why: `centre ${Math.round(x)},${Math.round(y)} of ${b} in ${innerWidth}x${innerHeight} hits ${name(hit)}, scrolled to the centre` })
        })
      })
    }), sel)
    if (got.at) at = got.at
    else why = got.why
  }
  if (!at) throw new Error(`${sel} did not hold still under the pointer in ${ms} ms (${tries} tries; last: ${why})`)
  await p.mouse.click(at.x, at.y)
}

async function launch() {
  const require = createRequire(import.meta.url)
  const mod = await import(pathToFileURL(process.env.PUPPETEER_CORE || require.resolve('puppeteer-core')).href)
  const puppeteer = mod.default ?? mod
  return puppeteer.launch({
    executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
    headless: true,
    defaultViewport: null,
    args: CHROME_LAUNCH_ARGS,
  })
}

const read = (p) => p.evaluate((ROW, BOX, CANCEL, SAVE, DIALOG) => {
  const box = document.querySelector(BOX)
  const body = document.querySelector(`${ROW} .msg-body`)
  const error = document.querySelector(`${ROW} [data-test=msg-edit-error]`)
  return {
    row: Boolean(document.querySelector(ROW)),
    editing: Boolean(box),
    value: box ? box.value : null,
    body: body ? body.textContent.trim() : '',
    error: error ? error.textContent.trim() : '',
    cancel: Boolean(document.querySelector(CANCEL)),
    save: Boolean(document.querySelector(SAVE)),
    dialog: Boolean(document.querySelector(DIALOG)),
  }
}, ROW, BOX, CANCEL, SAVE, DIALOG)

/**
 * SPL-7710: the E key on the focused row opens its editor. Under load the
 * first press after a reload sometimes opened nothing within 5 s (n=40, CPU
 * throttle 4: 1 run; earlier at throttle 20: 2/12, on the unchanged test too).
 * A person whose key did nothing presses it again, so press again only while
 * no editor has appeared, up to the page cap. The editor still has to open.
 */
async function openEditor(p) {
  const t0 = Date.now()
  for (;;) {
    await p.evaluate((ROW) => document.querySelector(ROW)?.focus(), ROW)
    if (!(await p.$(BOX))) await p.keyboard.press('e')
    try {
      await p.waitForSelector(BOX, { timeout: 3000 })
      return
    } catch (e) {
      if (Date.now() - t0 > NAV_TIMEOUT) throw e
    }
  }
}

/** Open the editor on the reply and take all its text out, as a person would. */
async function openAndEmpty(p) {
  await openEditor(p)
  await p.focus(BOX)
  await p.keyboard.down('Control')
  await p.keyboard.press('a')
  await p.keyboard.up('Control')
  await p.keyboard.press('Backspace')
  return until(() => read(p), (s) => s.value === '')
}

/** Cancel and Save as a person sees them: visible text, name, icon, box. */
const readButtons = (p) => p.evaluate((sels) => sels.map((sel) => {
  const b = document.querySelector(sel)
  if (!b) return null
  const r = b.getBoundingClientRect()
  return {
    text: (b.innerText || '').trim(),
    name: (b.getAttribute('aria-label') || '').trim(),
    title: (b.getAttribute('title') || '').trim(),
    icon: Boolean(b.querySelector('svg')),
    w: Math.round(r.width * 10) / 10,
    h: Math.round(r.height * 10) / 10,
  }
}), [CANCEL, SAVE])

/** Section 0 at one viewport: open the editor, check both buttons, close it. */
async function proveIconButtons(p, vp) {
  await applyViewport(p, vp)
  /* a change of isMobile reloads the page: wait for the row to come back */
  await p.waitForSelector(ROW, { timeout: NAV_TIMEOUT })
  await p.evaluate((ROW) => document.querySelector(ROW)?.scrollIntoView({ block: 'center' }), ROW)
  await openEditor(p)
  const [c, v] = await readButtons(p)
  const tag = `${vp.width}:`
  ok(`${tag} Cancel and Save are shown`, Boolean(c && v), { c, v })
  if (c && v) {
    ok(`${tag} Cancel is icon-only`, c.icon && c.text === '', c)
    ok(`${tag} Save is icon-only`, v.icon && v.text === '', v)
    ok(`${tag} both have an accessible name and a title`, Boolean(c.name && v.name && c.title && v.title), { c: c.name, v: v.name })
    const dw = Math.abs(c.w - v.w)
    const dh = Math.abs(c.h - v.h)
    ok(`${tag} same size within 2 px`, dw <= 2 && dh <= 2, { c: [c.w, c.h], v: [v.w, v.h] })
    if (vp.width < 821) {
      ok(`${tag} each is at least the ${TAP_MIN} px tap target`, Math.min(c.w, c.h, v.w, v.h) >= TAP_MIN, { c: [c.w, c.h], v: [v.w, v.h] })
    }
  }
  await p.keyboard.press('Escape')
  await until(() => read(p), (s) => !s.editing)
}

const srv = await startServer()
const browser = await launch()
try {
  const page = await browser.newPage()
  page.setDefaultNavigationTimeout(NAV_TIMEOUT)
  await applyViewport(page, DESKTOP)
  await page.evaluateOnNewDocument((row, s) => {
    try {
      localStorage.setItem('spool.mock.extra-messages', JSON.stringify([row]))
      localStorage.setItem('spool.mock.session', JSON.stringify(s))
    } catch { /* about:blank */ }
  }, REPLY_ROW, MOCK_SESSION)
  await page.goto(`${srv.base}/t/${OWNER_TOPIC}`, { waitUntil: 'networkidle2' })
  await page.waitForSelector(ROW, { timeout: NAV_TIMEOUT })

  /* ---- 0. SPL-7361: Cancel and Save are same-size icon buttons -------- */
  await proveIconButtons(page, DESKTOP)
  await proveIconButtons(page, PHONE)
  await applyViewport(page, DESKTOP)
  await page.waitForSelector(ROW, { timeout: NAV_TIMEOUT })

  /* ---- 1. Escape on an emptied box ------------------------------------ */
  let s = await openAndEmpty(page)
  ok('the box is open and empty', s.editing && s.value === '', s)
  await page.keyboard.press('Escape')
  s = await until(() => read(page), (v) => !v.editing)
  ok('Escape closes an emptied box', !s.editing, s)
  ok('Escape keeps the original text', s.body.includes(ORIGINAL), { body: s.body })

  /* ---- 2. a visible Cancel, the way out without a keyboard ------------ */
  s = await openAndEmpty(page)
  ok('an emptied box shows a Cancel button', s.cancel, s)
  if (s.cancel) {
    await clickSteady(page, CANCEL)
    s = await until(() => read(page), (v) => !v.editing)
    ok('Cancel closes the box', !s.editing, s)
    ok('Cancel keeps the original text', s.body.includes(ORIGINAL), { body: s.body })
  }
  if ((await read(page)).editing) await page.keyboard.press('Escape')

  /* ---- 3. Save on an empty box asks; declining changes nothing -------- */
  s = await openAndEmpty(page)
  ok('an emptied box shows a Save button', s.save, s)
  await page.keyboard.press('Enter')
  s = await until(() => read(page), (v) => v.dialog, 2000)
  ok('Enter on an empty box asks to delete', s.dialog, s)
  ok('nothing is deleted before the answer', s.row, s)
  if (s.dialog) {
    await page.keyboard.press('Escape')
    s = await until(() => read(page), (v) => !v.dialog)
    ok('declining leaves the row', s.row && !s.dialog, s)
    ok('declining leaves the editor open to carry on', s.editing, s)

    /* ---- 4. confirming deletes it, and only then -------------------- */
    await page.focus(BOX)
    await page.keyboard.press('Enter')
    await until(() => read(page), (v) => v.dialog)
    await clickSteady(page, DIALOG)
    /* the delete is a request to the hub: its cap is the page's, not 5 s */
    s = await until(() => read(page), (v) => !v.row, NAV_TIMEOUT)
    ok('confirming deletes the message', !s.row, s)
  }
} catch (e) {
  ok('the proof ran to the end', false, String(e).slice(0, 600))
} finally {
  await browser.close()
  await srv.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\n${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length || !results.length ? 1 : 0)

// SPL-6882: the channel composer's empty-state hint, per user language.
//
// Owner, HUM-10, t1 #spool-hub-ui topic 2d01c146 (msgs bf8daad5, 41a024aa,
// ba788019): "+ <<channel-name>> start a new topic by writing here your first
// msg and hitting Ctrl + Enter ( Enter ) according to personal settings" "and
// /s to search" "of course the text should be different according to the
// language setting of the user".
//
// In the mock tenant, at 1440 (the desktop Omnibox), with no topic open:
//   1. /channel/alerts, submit_key ctrl-enter: "+ #alerts ... Ctrl + Enter, and /s to search"
//   2. the same page, submit_key enter: "... pressing Enter, ..." (no Ctrl)
//   3. /lobby: the channel name follows the page ("+ #lobby ...")
//   4. /fi/channel/alerts: the Finnish text, not the English one, both modes
// CONTROL: on the base (search.placeholder_target) case 1 reads "Message #alerts — ..." and fails.
//
//   node tests/e2e/composer-new-topic-hint.test.mjs
//   BASE_URL=<generated bundle> node tests/e2e/composer-new-topic-hint.test.mjs
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'
import { loadPuppeteer } from './lib/proof.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const cat = (loc) => JSON.parse(readFileSync(join(WUI, `i18n/locales/${loc}.json`), 'utf8')).search
const EN = cat('en')
const FI = cat('fi')
const NAV = Number(process.env.NAV_TIMEOUT ?? 90000)
const BOX = '[data-test=top-bar-omnibox] textarea'

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
const fill = (s, channel) => String(s ?? '').replace('{channel}', channel)

/** Adopt a member session whose send setting is `key`. */
const signIn = (p, key) => p.evaluate((key) => {
  const pinia = document.querySelector('#__nuxt')?.__vue_app__?.config?.globalProperties?.$pinia
  const session = pinia?._s.get('session')
  if (!session) return false
  session.adopt({ hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1', submit_key: key })
  return true
}, key)

/** The Omnibox placeholder on `path` once it settles on `want` (or the last read after 10 s). */
async function placeholder(p, base, path, key, want) {
  await p.goto(base + path, { waitUntil: 'networkidle2', timeout: NAV })
  await p.waitForSelector(BOX, { visible: true, timeout: NAV })
  if (!(await signIn(p, key))) throw new Error('no session store')
  let got = ''
  for (let i = 0; i < 40; i++) {
    got = await p.$eval(BOX, (el) => el.getAttribute('placeholder') || '')
    if (got === want) break
    await sleep(250)
  }
  return got
}

async function run(browser, base) {
  const p = await browser.newPage()
  await p.setViewport({ width: 1440, height: 900 })
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e.message || e)))

  const ctrlWant = fill(EN.placeholder_new_topic, '#alerts')
  const ctrl = await placeholder(p, base, '/channel/alerts', 'ctrl-enter', ctrlWant)
  ok('1 #alerts, Ctrl+Enter sends: "+ #alerts start a new topic ... Ctrl + Enter, and /s to search"',
    ctrl === ctrlWant && ctrl.startsWith('+ #alerts ') && ctrl.includes('Ctrl + Enter') && ctrl.includes('/s to search'), { ctrl })

  const enterWant = fill(EN.placeholder_new_topic_enter, '#alerts')
  const enter = await placeholder(p, base, '/channel/alerts', 'enter', enterWant)
  ok('2 #alerts, Enter sends: the hint names Enter, not Ctrl', enter === enterWant && !enter.includes('Ctrl') && enter.includes('pressing Enter'), { enter })

  const lobbyWant = fill(EN.placeholder_new_topic, '#lobby')
  const lobby = await placeholder(p, base, '/lobby', 'ctrl-enter', lobbyWant)
  ok('3 /lobby: the hint names #lobby', lobby === lobbyWant && lobby.startsWith('+ #lobby '), { lobby })

  for (const [key, k] of [['ctrl-enter', 'placeholder_new_topic'], ['enter', 'placeholder_new_topic_enter']]) {
    const want = fill(FI[k], '#alerts')
    const fi = await placeholder(p, base, '/fi/channel/alerts', key, want)
    ok(`4 /fi/channel/alerts (${key}): the Finnish hint, not the English one`, fi === want && fi !== fill(EN[k], '#alerts') && fi.startsWith('+ #alerts '), { fi })
  }

  ok('no page error', errors.length === 0, errors)
  await p.close()
}

const server = await startServer()
const puppeteer = await loadPuppeteer()
const browser = await puppeteer.launch({
  executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
  headless: true,
  defaultViewport: null,
  args: CHROME_LAUNCH_ARGS,
})
let code = 0
try {
  await run(browser, server.base)
} catch (e) {
  console.error(e)
  code = 1
} finally {
  await browser.close()
  await server.stop()
}
const failed = results.filter((r) => !r.ok)
console.log(`\ncomposer-new-topic-hint: ${results.length - failed.length}/${results.length} passed`)
process.exit(code || (failed.length ? 1 : 0))

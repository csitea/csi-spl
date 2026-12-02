// SPL-7067: Qto doc right-click menu ("Copy as text", "Copy as markdown"),
// Shift+C / Shift+T shortcuts while focus is in the Qto docs section (and
// never inside an editable field), and 1:1 round-trip rendering from Qto
// into the message composer and onto the sent message card.
//
// Run:
//   node tests/e2e/qto-copy-text-md.test.mjs
//   BASE_URL=<generated bundle> node tests/e2e/qto-copy-text-md.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const STEP = 10000
const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${pass || ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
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
        defaultViewport: { width: 1280, height: 800 },
        args: CHROME_LAUNCH_ARGS,
      })
    } catch { /* try next */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

const signIn = (p) => p.evaluateOnNewDocument(() => {
  try { localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'owner@example.com', name: 'FirstName LastName', t: 't1' })) } catch { /* private mode */ }
})

async function createFixtureDoc(p) {
  return p.evaluate(async () => {
    const call = window.__wsDocTreeCall
    const doc = await call('POST', '', { title: 'Prompt Fixture' })
    let rev = doc.rev
    const rootId = doc.root
    await call('PATCH', `/${doc.id}/items/${rootId}`, { field: 'body', value: 'Intro **bold** and [docs](https://example.com).', rev: 1 })
    const s1 = await call('POST', `/${doc.id}/items`, { rev, anchor: rootId, where: 'child', ord: 0, title: 'Goals', body: '' })
    rev = s1.rev
    await call('PATCH', `/${doc.id}/items/${s1.item}`, { field: 'body', value: '- First bullet\n- Second bullet', rev: 1 })
    const s2 = await call('POST', `/${doc.id}/items`, { rev, anchor: s1.item, where: 'child', ord: 0, title: 'Code sample', body: '' })
    rev = s2.rev
    await call('PATCH', `/${doc.id}/items/${s2.item}`, { field: 'body', value: '```bash\necho hello\n```', rev: 1 })
    const s3 = await call('POST', `/${doc.id}/items`, { rev, anchor: s2.item, where: 'sibling', ord: 0, title: 'Matrix', body: '' })
    rev = s3.rev
    await call('PATCH', `/${doc.id}/items/${s3.item}`, { field: 'body', value: '| Col A | Col B |\n| --- | --- |\n| val 1 | val 2 |', rev: 1 })
    return doc.id
  })
}

const MENU = '[data-testid=qto-doc-menu]'
const menuShown = (p) => p.waitForSelector(MENU, { visible: true, timeout: STEP }).then(Boolean, () => false)
const menuGone = (p) => p.waitForFunction((sel) => !document.querySelector(sel), { timeout: STEP }, MENU).then(() => true, () => false)

async function rightClickDoc(p, docId) {
  const row = await p.waitForSelector(`#qto-file-tree [data-test=file-tree-row][data-key="d:${docId}"]`, { visible: true, timeout: STEP })
  const b = await row.evaluate((el) => { const r = el.getBoundingClientRect(); return { x: r.left + 40, y: r.top + r.height / 2 } })
  await p.mouse.click(b.x, b.y, { button: 'right' })
  return menuShown(p)
}

async function readClipboard(p) {
  return p.evaluate(() => navigator.clipboard.readText().catch(() => ''))
}

async function writeSentinel(p, s) {
  await p.evaluate((v) => navigator.clipboard.writeText(v), s)
}

const server = await startServer()
const browser = await launch()
try {
  await browser.defaultBrowserContext().overridePermissions(server.base, ['clipboard-read', 'clipboard-write', 'clipboard-sanitized-write'])

  const p = await browser.newPage()
  await signIn(p)
  await p.goto(`${server.base}/workspace/docs`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector('#qto-file-tree [data-test=file-tree-row]', { visible: true, timeout: STEP })

  const docId = await createFixtureDoc(p)
  await p.goto(`${server.base}/workspace/docs?doc=${docId}&view=doc`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector('[data-test=ws-doc-row]', { visible: true, timeout: STEP })
  await p.waitForFunction(() => [...document.querySelectorAll('[data-test=ws-doc-para] [data-rendered=true]')].length >= 3, { timeout: STEP })

  /* 1. Right-click doc row: both entries present in menu, with shortcut hints */
  ok('right-click doc row opens menu', await rightClickDoc(p, docId))
  const menuIds = await p.$$eval(`${MENU} [role=menuitem]`, (els) => els.map((e) => e.getAttribute('data-testid').replace('qto-doc-menu-', '')))
  ok('menu includes copy_text and copy_md next to copy_link',
    menuIds.includes('copy_text') && menuIds.includes('copy_md') && menuIds.indexOf('copy_link') < menuIds.indexOf('copy_text'), menuIds)
  const hints = await p.evaluate(() => ({
    text: document.querySelector('[data-testid=qto-doc-menu-key-copy_text]')?.getAttribute('data-key'),
    md: document.querySelector('[data-testid=qto-doc-menu-key-copy_md]')?.getAttribute('data-key'),
  }))
  ok('desktop menu shows Shift+T and Shift+C hints', hints.text === '⇧T' && hints.md === '⇧C', hints)

  /* 2. Menu: Copy as markdown */
  await p.click('[data-testid=qto-doc-menu-copy_md]')
  await menuGone(p)
  await p.waitForFunction(() => navigator.clipboard.readText().then((t) => t.includes('# 1 Goals')).catch(() => false), { timeout: STEP }).catch(() => {})
  const copiedMd = await readClipboard(p)
  ok('Copy as markdown copies doc markdown to clipboard',
    copiedMd.includes('Intro **bold** and [docs](https://example.com).')
    && copiedMd.includes('# 1 Goals')
    && copiedMd.includes('- First bullet')
    && copiedMd.includes('## 1.1 Code sample')
    && copiedMd.includes('```bash\necho hello\n```')
    && copiedMd.includes('## 1.2 Matrix')
    && copiedMd.includes('| Col A | Col B |'), copiedMd)

  /* 3. Menu: Copy as text */
  await rightClickDoc(p, docId)
  await p.click('[data-testid=qto-doc-menu-copy_text]')
  await menuGone(p)
  await p.waitForFunction(() => navigator.clipboard.readText().then((t) => t.includes('1 Goals') && !t.includes('# 1 Goals')).catch(() => false), { timeout: STEP }).catch(() => {})
  const copiedText = await readClipboard(p)
  ok('Copy as text copies plain text with no markup',
    copiedText.includes('Intro bold and docs.')
    && copiedText.includes('1 Goals')
    && copiedText.includes('First bullet')
    && copiedText.includes('1.1 Code sample')
    && copiedText.includes('echo hello')
    && copiedText.includes('1.2 Matrix')
    && copiedText.includes('Col A\tCol B')
    && !/^#/m.test(copiedText)
    && !copiedText.includes('**')
    && !copiedText.includes('```')
    && !copiedText.includes('| --- |'), copiedText)

  /* 4. Shortcuts: Shift+C / Shift+T when focus is in the Qto docs section */
  await writeSentinel(p, 'SENTINEL')
  await p.focus('[data-test=ws-doc-toc] a')
  await p.keyboard.down('Shift')
  await p.keyboard.press('KeyC')
  await p.keyboard.up('Shift')
  await p.waitForFunction(() => navigator.clipboard.readText().then((t) => t.includes('# 1 Goals')).catch(() => false), { timeout: STEP }).catch(() => {})
  ok('Shift+C with focus in Qto docs copies markdown', (await readClipboard(p)) === copiedMd)

  await p.keyboard.down('Shift')
  await p.keyboard.press('KeyT')
  await p.keyboard.up('Shift')
  await p.waitForFunction(() => navigator.clipboard.readText().then((t) => t.includes('1 Goals') && !t.includes('# 1 Goals')).catch(() => false), { timeout: STEP }).catch(() => {})
  ok('Shift+T with focus in Qto docs copies plain text', (await readClipboard(p)) === copiedText)

  /* 5. Shortcuts inside an editable field in Qto MUST type C / T, never copy */
  await writeSentinel(p, 'EDIT_SENTINEL')
  const titleBox = await p.waitForSelector('[data-test=ws-doc-row] [data-test=ws-doc-title]', { visible: true, timeout: STEP })
  await titleBox.click()
  await p.keyboard.down('Shift')
  await p.keyboard.press('KeyC')
  await p.keyboard.press('KeyT')
  await p.keyboard.up('Shift')
  await sleep(100)
  const typedTitle = await titleBox.evaluate((el) => el.value)
  ok('Shift+C / Shift+T inside a Qto textarea type C and T and leave clipboard alone',
    typedTitle.endsWith('CT') && (await readClipboard(p)) === 'EDIT_SENTINEL', { typedTitle })
  await p.keyboard.press('Escape')

  /* 6. Shortcuts outside the Qto docs section (e.g. sidebar rail) do nothing */
  await writeSentinel(p, 'OUTSIDE_SENTINEL')
  await p.focus('[data-testid=qto-open]')
  await p.keyboard.down('Shift')
  await p.keyboard.press('KeyC')
  await p.keyboard.press('KeyT')
  await p.keyboard.up('Shift')
  await sleep(100)
  ok('Shift+C / Shift+T outside Qto docs section do not copy', (await readClipboard(p)) === 'OUTSIDE_SENTINEL')

  /* 7. Light / dark theme visibility check on menu */
  for (const theme of ['light', 'dark']) {
    await p.evaluate((th) => document.documentElement.setAttribute('data-theme', th), theme)
    const opened = await rightClickDoc(p, docId)
    const box = await p.evaluate(() => {
      const a = document.querySelector('[data-testid=qto-doc-menu-copy_text]')?.getBoundingClientRect()
      const b = document.querySelector('[data-testid=qto-doc-menu-copy_md]')?.getBoundingClientRect()
      return { a: a ? { w: a.width, h: a.height } : null, b: b ? { w: b.width, h: b.height } : null }
    })
    ok(`${theme} theme: menu entries visible`, opened && box.a?.h > 0 && box.b?.h > 0, box)
    await p.keyboard.press('Escape')
    await menuGone(p)
  }

  /* 8. Round-trip: paste copied markdown into message composer -> send -> compare message card vs Qto doc rendering */
  const docRender = await p.evaluate(() => {
    const paras = [...document.querySelectorAll('[data-test=ws-doc-para]')]
    return {
      headings: [...document.querySelectorAll('[data-test=ws-doc-row]')].map((r) => {
        const num = r.querySelector('[data-test=ws-doc-num]')?.textContent?.trim() || ''
        const tit = r.querySelector('[data-test=ws-doc-title]')?.value?.trim() || ''
        return `${num} ${tit}`.trim()
      }),
      listItems: paras.flatMap((x) => [...x.querySelectorAll('li')].map((li) => li.textContent.trim())),
      codeBlocks: paras.flatMap((x) => [...x.querySelectorAll('pre')].map((pre) => pre.textContent.trim())),
      tableCells: paras.flatMap((x) => [...x.querySelectorAll('th, td')].map((c) => c.textContent.trim())),
    }
  })

  await p.goto(`${server.base}/channel/general`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  const plus = await p.waitForSelector('[data-test=feed-header-new-topic]', { visible: true, timeout: STEP })
  await plus.click()
  const composerTa = await p.waitForSelector('[data-test=new-topic-composer] textarea', { visible: true, timeout: STEP })
  await composerTa.focus()
  await p.evaluate((sel, val) => {
    const el = document.querySelector(sel)
    el.value = val
    el.dispatchEvent(new Event('input', { bubbles: true }))
  }, '[data-test=new-topic-composer] textarea', copiedMd)
  const composerVal = await composerTa.evaluate((el) => el.value)
  ok('pasted markdown in message composer matches copied markdown 1:1', composerVal === copiedMd)
  await p.click('[data-test=new-topic-composer] [data-testid=send]')
  await p.waitForFunction(() => !document.querySelector('[data-test=new-topic-dialog]'), { timeout: STEP })
  await p.waitForFunction(() => [...document.querySelectorAll('article.msg .md-block[data-rendered=true]')].some((el) => el.textContent.includes('Matrix')), { timeout: STEP })

  const cardRender = await p.evaluate(() => {
    const md = [...document.querySelectorAll('article.msg .md-block[data-rendered=true]')].find((el) => el.textContent.includes('Matrix'))
    if (!md) return null
    return {
      headings: [...md.querySelectorAll('h1, h2, h3, h4, h5, h6')].map((h) => h.textContent.trim()),
      listItems: [...md.querySelectorAll('li')].map((li) => li.textContent.trim()),
      codeBlocks: [...md.querySelectorAll('pre code')].map((c) => c.textContent.trim()),
      tableCells: [...md.querySelectorAll('th, td')].map((c) => c.textContent.trim()),
    }
  })
  ok('round-trip: sent message card renders headings, lists, code blocks and table 1:1 with Qto doc',
    Boolean(cardRender)
    && JSON.stringify(cardRender.headings) === JSON.stringify(docRender.headings)
    && JSON.stringify(cardRender.listItems) === JSON.stringify(docRender.listItems)
    && JSON.stringify(cardRender.codeBlocks) === JSON.stringify(docRender.codeBlocks)
    && JSON.stringify(cardRender.tableCells) === JSON.stringify(docRender.tableCells),
    { docRender, cardRender })

  await p.close()

  /* 9. Phone width (390x740): long-press doc row opens bottom sheet with both entries */
  const m = await browser.newPage()
  await m.setViewport({ width: 390, height: 740, isMobile: true, hasTouch: true })
  await signIn(m)
  await m.goto(`${server.base}/workspace/docs`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await m.waitForSelector('[data-test=ws-docs-page] [data-test=qto-file-tree] [data-key="/"]', { visible: true, timeout: STEP })
  const phoneDocId = await createFixtureDoc(m)
  await m.goto(`${server.base}/workspace/docs`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  const rowEl = await m.waitForSelector(`[data-test=ws-docs-page] [data-test=qto-file-tree] [data-key="d:${phoneDocId}"]`, { visible: true, timeout: STEP })
  const box = await rowEl.evaluate((el) => { const r = el.getBoundingClientRect(); return { x: r.left + 60, y: r.top + r.height / 2 } })
  await m.touchscreen.touchStart(box.x, box.y)
  await sleep(750)
  await m.touchscreen.touchEnd()
  const sheetOpen = await menuShown(m)
  const phoneMenuIds = await m.$$eval(`${MENU} [role=menuitem]`, (els) => els.map((e) => e.getAttribute('data-testid').replace('qto-doc-menu-', '')))
  ok('phone: long press opens sheet with copy_text and copy_md',
    sheetOpen && phoneMenuIds.includes('copy_text') && phoneMenuIds.includes('copy_md'), phoneMenuIds)
  if (sheetOpen) {
    await m.click('[data-testid=qto-doc-menu-copy_md]')
    await menuGone(m)
    await m.waitForFunction(() => navigator.clipboard.readText().then((t) => t.includes('# 1 Goals')).catch(() => false), { timeout: STEP }).catch(() => {})
    ok('phone: Copy as markdown copies doc markdown', (await readClipboard(m)).includes('# 1 Goals'))
  }
  await m.close()
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `qto-copy-text-md: ${failed} FAILED` : `qto-copy-text-md: all ${results.length} passed`)
process.exit(failed ? 1 : 0)

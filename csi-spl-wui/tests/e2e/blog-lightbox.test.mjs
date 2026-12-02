// HUM-10 csitea 779aef41 (SPL-7028): on a blog post a click (or Enter) on a
// picture opens it at its own size in BlogLightbox. In a fresh browser
// context (signed out), on a post with a cover and gallery pictures:
//   - the cover is not cropped: its drawn aspect is its natural aspect, a
//     square picture included, at 1440 px;
//   - a click opens the viewer, the picture drawn at its natural width when
//     it fits the screen; "Actual size" draws it 1:1 when it does not (phone);
//   - arrows, the arrow keys and a swipe step through the post's pictures;
//   - Esc, the close button, a click outside and Back close it, the page
//     stays the post and the focus goes back to the picture;
//   - dark at desktop width, light at phone width, no sideways page scroll.
// No bundle holds the pictures (serve-generated.mjs answers one 1200x675
// placeholder), so this test answers /blog/img/* itself with pictures of
// known sizes: the cover SQUARE (1024x1024, like the 2026-11-27 post's), the
// gallery 1600x900. BLOG_LIGHTBOX_SHOTS=<dir> saves screenshots; with
// BLOG_IMG_BASE=<site origin> too, the screenshots use that site's real
// pictures instead (the sizes are then measured, not assumed).
// When the build has no post with a cover and two gallery pictures (the
// repo's posts carry no gallery today), the test gives a cover post two in
// the browser's copy of blog-md/index.json and opens it by an in-app
// navigation: payloadExtraction is off, so useAsyncData then reads that copy.
//
// Run:
//   BASE_URL=<generated bundle> pnpm run test:e2e blog-lightbox
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const SHOTS = process.env.BLOG_LIGHTBOX_SHOTS || ''
const IMG_BASE = (process.env.BLOG_IMG_BASE || '').replace(/\/+$/, '')
const COVER = { w: 1024, h: 1024 }
const GALLERY = { w: 1600, h: 900 }
const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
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

const svg = ({ w, h }, fill) => `<svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}" viewBox="0 0 ${w} ${h}"><rect width="100%" height="100%" fill="${fill}"/><circle cx="${w / 2}" cy="${h / 2}" r="${Math.min(w, h) / 3}" fill="#fff"/></svg>`

/** A cover post given two gallery pictures by the test (see the header). */
const withGallery = (post) => ({ ...post, synthetic: true, gallery: [1, 2].map((n) => ({ image: `${post.id}-g${n}.webp`, alt: `gallery picture ${n}` })) })

/** blog-md/index.json with a synthetic post's gallery in every locale's entry. */
async function patchedIndex(post) {
  const index = await fetch(server.base + '/blog-md/index.json').then((r) => r.json())
  for (const list of Object.values(index.locales || {})) for (const e of list) if (e.id === post.id) e.gallery = post.gallery
  return JSON.stringify(index)
}

/** Answer /blog/img/* with known sizes (or, for screenshots, the real site's). */
async function servePictures(p, post) {
  const cover = post.image
  await p.setRequestInterception(true)
  p.on('request', async (r) => {
    const u = new URL(r.url())
    if (post.synthetic && u.pathname === '/blog-md/index.json') return r.respond({ status: 200, contentType: 'application/json', body: await patchedIndex(post) })
    if (!u.pathname.startsWith('/blog/img/')) return r.continue()
    if (IMG_BASE) {
      const real = await fetch(IMG_BASE + u.pathname).catch(() => null)
      if (real?.ok) return r.respond({ status: 200, contentType: real.headers.get('content-type') || 'image/webp', body: Buffer.from(await real.arrayBuffer()) })
    }
    const isCover = u.pathname.endsWith(`/${cover}`)
    return r.respond({ status: 200, contentType: 'image/svg+xml', body: svg(isCover ? COVER : GALLERY, isCover ? '#2a6' : '#a52') })
  })
}

async function postPage(browser, { width, height, theme }, post) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  await p.setViewport({ width, height, hasTouch: width < 600, isMobile: width < 600 })
  await p.evaluateOnNewDocument((t) => { try { localStorage.setItem('spool-theme', t) } catch { /* none */ } }, theme)
  await servePictures(p, post)
  if (post.synthetic) {
    await p.goto(`${server.base}/blog`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
    await p.evaluate((path) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(path), `/blog/${post.id}`)
    await p.waitForSelector('[data-test=blog-post-gallery]', { visible: true, timeout: 15000 }).catch(() => null)
  } else {
    await p.goto(`${server.base}/blog/${post.id}`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  }
  await p.waitForSelector('[data-test=blog-post-cover]', { visible: true, timeout: 15000 })
  await p.waitForFunction(() => document.querySelector('[data-test=blog-post-cover]')?.complete, { timeout: 15000 }).catch(() => null)
  return { ctx, p }
}

const isOpen = (p) => p.evaluate(() => Boolean(document.querySelector('[data-test=blog-lightbox]')?.open))
const waitOpen = (p) => p.waitForSelector('[data-test=blog-lightbox][open] [data-test=blog-lightbox-img]', { visible: true, timeout: 15000 }).then(() => p.waitForFunction(() => document.querySelector('[data-test=blog-lightbox-img]')?.complete && document.querySelector('[data-test=blog-lightbox-img]').naturalWidth > 0, { timeout: 15000 })).then(() => true, () => false)
const waitClosed = (p) => p.waitForFunction(() => !document.querySelector('[data-test=blog-lightbox]'), { timeout: 5000 }).then(() => true, () => false)
const shown = (p) => p.$eval('[data-test=blog-lightbox-img]', (el) => ({ src: new URL(el.src).pathname, natural: el.naturalWidth, naturalH: el.naturalHeight, drawn: Math.round(el.getBoundingClientRect().width) }))
const count = (p) => p.$eval('[data-test=blog-lightbox-count]', (el) => el.textContent.trim()).catch(() => '')

async function coverNotCropped(p, label) {
  const c = await p.$eval('[data-test=blog-post-cover]', (el) => {
    const r = el.getBoundingClientRect()
    return { natural: [el.naturalWidth, el.naturalHeight], drawn: [Math.round(r.width), Math.round(r.height)], fit: getComputedStyle(el).objectFit }
  })
  const ratio = (a) => a[0] / a[1]
  const same = c.natural[0] > 0 && Math.abs(ratio(c.drawn) - ratio(c.natural)) < 0.02
  ok(`${label}: the cover is drawn whole, at its natural aspect (no crop)`, same && c.fit !== 'cover', c)
}

async function desktop(browser, post) {
  console.log('-- desktop 1440 px, dark')
  const { ctx, p } = await postPage(browser, { width: 1440, height: 1200, theme: 'dark' }, post)
  await coverNotCropped(p, 'desktop')
  if (SHOTS) await p.screenshot({ path: `${SHOTS}/blog-lightbox-closed.png` })
  ok('closed: no viewer in the page before a click', !(await p.$('[data-test=blog-lightbox]')))
  const url0 = p.url()

  await p.click('[data-test=blog-post-cover-open]')
  ok('a click on the cover opens the viewer', await waitOpen(p))
  const s = await shown(p)
  ok('it shows the cover', s.src === `/blog/img/${post.image}`, s)
  /* the stage's room (its padding off): the synthetic 1024 px square fits a
     1440x1200 screen, so it is drawn at its natural width; a real picture
     (BLOG_IMG_BASE) bigger than the room is drawn fitted, never upscaled */
  const room = await p.$eval('[data-test=blog-lightbox-stage]', (el) => { const cs = getComputedStyle(el); return { w: el.clientWidth - parseFloat(cs.paddingLeft) - parseFloat(cs.paddingRight), h: el.clientHeight - parseFloat(cs.paddingTop) - parseFloat(cs.paddingBottom) } })
  const fits = s.natural <= room.w && s.naturalH <= room.h
  ok(fits ? 'the picture is drawn at its natural width (it fits the screen)' : 'a picture bigger than the screen is drawn fitted, smaller than its natural width',
    s.natural > 0 && (fits ? s.drawn === s.natural : s.drawn < s.natural && s.drawn <= room.w), { ...s, room })
  if (SHOTS) await p.screenshot({ path: `${SHOTS}/blog-lightbox-open.png` })
  const n = 1 + (post.gallery || []).length
  ok(`the counter reads 1 / ${n}`, await count(p) === `1 / ${n}`, await count(p))
  const focusIn = await p.evaluate(() => document.querySelector('[data-test=blog-lightbox]').contains(document.activeElement))
  ok('the focus is inside the viewer', focusIn)

  const seq = [post.image, ...post.gallery.map((g) => g.image)].map((f) => `/blog/img/${f}`)
  await p.click('[data-test=blog-lightbox-next]')
  ok('the next arrow shows the first gallery picture', (await shown(p)).src === seq[1], await shown(p))
  ok(`the counter reads 2 / ${n}`, await count(p) === `2 / ${n}`, await count(p))
  const walk = []
  for (let i = 2; i <= n; i++) {
    await p.keyboard.press('ArrowRight')
    walk.push((await shown(p)).src)
  }
  ok('ArrowRight steps through the rest and wraps to the cover', JSON.stringify(walk) === JSON.stringify([...seq.slice(2), seq[0]]), walk)
  await p.click('[data-test=blog-lightbox-prev]')
  ok('the previous arrow wraps back to the last picture', (await shown(p)).src === seq[n - 1], await shown(p))
  await p.keyboard.press('ArrowLeft')
  ok('ArrowLeft steps back', (await shown(p)).src === seq[n - 2], await shown(p))

  await p.keyboard.press('Escape')
  ok('Esc closes it', await waitClosed(p))
  ok('Esc: the page is still the post, the history entry it pushed is popped', p.url() === url0 && await p.waitForFunction(() => !history.state?.blogLightbox, { timeout: 5000 }).then(() => true, () => false), p.url())
  const back = await p.evaluate(() => document.activeElement?.getAttribute('data-test'))
  ok('the focus is back on the cover', back === 'blog-post-cover-open', back)

  await p.keyboard.press('Enter')
  ok('Enter on the cover opens it (keyboard)', await waitOpen(p))
  await p.click('[data-test=blog-lightbox-close]')
  ok('the close button closes it', await waitClosed(p))

  /* the gallery pictures load lazily: scroll to them, as a reader does */
  await p.$eval('[data-test=blog-post-gallery-open]', (el) => el.scrollIntoView({ block: 'center' }))
  await p.waitForFunction(() => { const i = document.querySelector('[data-test=blog-post-gallery-img]'); return i?.complete && i.naturalWidth > 0 }, { timeout: 15000 }).catch(() => null)
  await p.click('[data-test=blog-post-gallery-open]')
  ok('a click on a gallery picture opens the viewer at that picture', await waitOpen(p) && (await shown(p)).src === `/blog/img/${post.gallery[0].image}`)
  await p.mouse.click(8, 8)
  ok('a click outside the picture closes it', await waitClosed(p))

  await p.click('[data-test=blog-post-cover-open]')
  await waitOpen(p)
  await p.goBack()
  ok('Back closes it', await waitClosed(p))
  ok('Back: the page is still the post', p.url() === url0, p.url())
  await p.click('[data-test=blog-post-cover-open]')
  ok('it opens again after Back', await waitOpen(p))
  await p.keyboard.press('Escape')
  await waitClosed(p)
  await ctx.close()
}

async function swipe(p, dx) {
  const y = Math.round((await p.evaluate(() => window.innerHeight)) / 2)
  const x = 200
  await p.touchscreen.touchStart(x, y)
  await p.touchscreen.touchMove(x + dx / 2, y)
  await p.touchscreen.touchMove(x + dx, y)
  await p.touchscreen.touchEnd()
}

async function phone(browser, post) {
  console.log('-- phone 390 px, light')
  const { ctx, p } = await postPage(browser, { width: 390, height: 844, theme: 'light' }, post)
  await coverNotCropped(p, 'phone')
  ok('phone: the page is light', await p.evaluate(() => document.documentElement.getAttribute('data-theme')) === 'light')
  await p.tap('[data-test=blog-post-cover-open]')
  ok('phone: a tap opens the viewer', await waitOpen(p))
  const fit = await shown(p)
  ok('phone: a picture wider than the screen fits it', fit.drawn <= 390 && fit.drawn > 0, fit)
  await p.tap('[data-test=blog-lightbox-actual]')
  await p.waitForFunction(() => document.querySelector('[data-test=blog-lightbox-stage]')?.classList.contains('is-actual'), { timeout: 5000 }).catch(() => null)
  const one = await shown(p)
  ok('phone: "Actual size" draws it 1:1, its natural width', one.drawn === one.natural && one.natural > 390, one)
  const pressed = await p.$eval('[data-test=blog-lightbox-actual]', (el) => el.getAttribute('aria-pressed'))
  ok('phone: "Actual size" says it is pressed', pressed === 'true', pressed)
  const scroll = await p.$eval('[data-test=blog-lightbox-stage]', (el) => ({ sw: el.scrollWidth, cw: el.clientWidth }))
  ok('phone: the 1:1 picture scrolls inside the viewer', scroll.sw > scroll.cw, scroll)
  if (SHOTS) await p.screenshot({ path: `${SHOTS}/blog-lightbox-phone-actual.png` })
  await p.tap('[data-test=blog-lightbox-actual]')
  await swipe(p, -120)
  ok('phone: a swipe left shows the next picture', (await shown(p)).src === `/blog/img/${post.gallery[0].image}`, await shown(p))
  await swipe(p, 120)
  ok('phone: a swipe right goes back', (await shown(p)).src === `/blog/img/${post.image}`, await shown(p))
  await p.tap('[data-test=blog-lightbox-close]')
  ok('phone: the close button closes it', await waitClosed(p))
  const wide = await p.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth)
  ok('phone: no sideways page scroll', wide <= 0, wide)
  await ctx.close()
}

/** A post's cover alone: no arrows, no counter. */
async function single(browser, post) {
  console.log(`-- a post with only a cover (${post.id})`)
  const { ctx, p } = await postPage(browser, { width: 1440, height: 1200, theme: 'dark' }, post)
  await coverNotCropped(p, 'square cover at 1440 px')
  if (SHOTS) await p.screenshot({ path: `${SHOTS}/blog-lightbox-square-cover-1440.png` })
  await p.click('[data-test=blog-post-cover-open]')
  ok('one picture: the viewer opens', await waitOpen(p))
  ok('one picture: no arrows and no counter', !(await p.$('[data-test=blog-lightbox-next]')) && !(await p.$('[data-test=blog-lightbox-count]')))
  if (SHOTS) await p.screenshot({ path: `${SHOTS}/blog-lightbox-square-open-1440.png` })
  await p.keyboard.press('Escape')
  ok('one picture: Esc closes it', await waitClosed(p))
  await ctx.close()
}

const server = await startServer()
const browser = await launch()
try {
  const index = await fetch(server.base + '/blog-md/index.json').then((r) => (r.ok ? r.json() : null), () => null)
  const posts = index?.locales?.en || []
  ok('the bundle carries the blog copy (blog-md/index.json)', posts.length > 0, posts.length)
  const covers = posts.filter((e) => e.image && !(e.gallery || []).length)
  const coverOnly = covers[0]
  const real = posts.find((e) => e.image && (e.gallery || []).length >= 2)
  const gallery = real || (covers.length ? withGallery(covers[covers.length - 1]) : null)
  ok('a post with a cover and two gallery pictures (the build\'s, or one the test makes)', Boolean(gallery), gallery && { id: gallery.id, synthetic: Boolean(gallery.synthetic) })
  if (gallery) {
    await desktop(browser, gallery)
    await phone(browser, gallery)
  }
  if (coverOnly) await single(browser, coverOnly)
  else console.log('  (no cover-only post in this build: that step did not run)')
} catch (e) {
  ok('the run finished without an exception', false, String(e?.stack || e))
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `blog-lightbox: ${failed} FAILED` : `blog-lightbox: all ${results.length} passed`)
process.exit(failed ? 1 : 0)

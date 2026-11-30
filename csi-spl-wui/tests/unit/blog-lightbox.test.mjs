// HUM-10 csitea 779aef41 (SPL-7028): on a blog post a click on any picture
// (the cover and the gallery) opens BlogLightbox at the picture's own size;
// arrows and swipe step through the post's pictures; Esc, the close button,
// a click outside and Back close it. The cover never crops. This file holds
// the pure parts (src/utils/blog-lightbox.mjs, blog-pictures.mjs) and the
// wiring in blog.vue;
// the browser half: tests/e2e/blog-lightbox.test.mjs.
//
// Run: node tests/unit/blog-lightbox.test.mjs
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { runsInUnitSuite } from './lib/in-suite.mjs'
import { LIGHTBOX_SWIPE_PX, nextIndex, swipeStep } from '../../src/utils/blog-lightbox.mjs'
import { postPictures } from '../../src/utils/blog-pictures.mjs'

const here = dirname(fileURLToPath(import.meta.url))
const WUI = join(here, '../..')
let failed = 0
const ok = (name, cond, why = '') => {
  if (cond) console.log(`  OK   ${name}`)
  else { failed++; console.log(`  FAIL ${name} ${why}`) }
}
const eq = (name, got, want) => ok(name, JSON.stringify(got) === JSON.stringify(want), `got ${JSON.stringify(got)} want ${JSON.stringify(want)}`)

console.log('-- nextIndex: a ring that wraps both ways')
eq('next of the last wraps to the first', nextIndex(2, 1, 3), 0)
eq('previous of the first wraps to the last', nextIndex(0, -1, 3), 2)
eq('one step forward', nextIndex(0, 1, 3), 1)
eq('delta 0 clamps a start past the end', nextIndex(7, 0, 3), 2)
eq('delta 0 clamps a negative start', nextIndex(-4, 0, 3), 0)
eq('no pictures: 0', nextIndex(1, 1, 0), 0)
eq('a NaN start reads as 0', nextIndex(Number.NaN, 0, 2), 0)

console.log('-- swipeStep: a finger left is the next picture')
eq('left past the threshold: next', swipeStep(300, 300 - LIGHTBOX_SWIPE_PX), 1)
eq('right past the threshold: previous', swipeStep(100, 100 + LIGHTBOX_SWIPE_PX + 5), -1)
eq('a short move is a tap, no step', swipeStep(100, 100 + LIGHTBOX_SWIPE_PX - 1), 0)
eq('no start point: no step', swipeStep(null, 50), 0)

console.log('-- postPictures: the cover, then the gallery, in page order')
eq('cover + two gallery pictures', postPictures({
  image: 'a.webp', image_alt: 'A',
  gallery: [{ image: 'a-g1.webp', alt: 'G1' }, { image: 'a-g2.webp', alt: 'G2' }],
}), [{ src: '/blog/img/a.webp', alt: 'A' }, { src: '/blog/img/a-g1.webp', alt: 'G1' }, { src: '/blog/img/a-g2.webp', alt: 'G2' }])
eq('a gallery without a cover', postPictures({ gallery: [{ image: 'b-g1.webp', alt: 'B' }] }), [{ src: '/blog/img/b-g1.webp', alt: 'B' }])
eq('no post: none', postPictures(null), [])
eq('a cover with no alt keeps an empty alt', postPictures({ image: 'c.webp' }), [{ src: '/blog/img/c.webp', alt: '' }])

console.log('-- blog.vue wires the viewer')
const blog = readFileSync(join(WUI, 'src/pages/blog.vue'), 'utf8')
const tpl = /<template>([\s\S]*)<\/template>/.exec(blog)?.[1] || ''
const css = /<style scoped>([\s\S]*)<\/style>/.exec(blog)?.[1] || ''
ok('the cover sits in a button that opens the viewer at index 0',
  /<button[^>]*class="bpost__zoom"[^>]*data-test="blog-post-cover-open"[^>]*@click="openPicture\(0, \$event\)"[\s\S]*?data-test="blog-post-cover"/.test(tpl))
ok('each gallery picture sits in a button that opens the viewer after the cover',
  /data-test="blog-post-gallery-open" @click="openPicture\(i \+ \(post\.entry\.image \? 1 : 0\), \$event\)"/.test(tpl))
ok('the buttons say they open a dialog', (tpl.match(/aria-haspopup="dialog"/g) || []).length === 2)
ok('each button names its action for a screen reader (a key in every locale)',
  (tpl.match(/<span class="sr-only">\{\{ t\('blog\.picture_open'\) \}\}<\/span>/g) || []).length === 2)
ok('BlogLightbox is a lazy chunk (defineAsyncComponent), never a static import',
  /defineAsyncComponent\(\(\) => import\('~\/components\/BlogLightbox\.vue'\)\)/.test(blog) && !/^import\s+BlogLightbox\b/m.test(blog))
ok('the viewer renders only while open (v-if), so its chunk loads on the first click',
  /<BlogLightbox v-if="lightboxAt !== null"/.test(tpl))
const cover = /\.bpost__cover \{([^}]*)\}/.exec(css)?.[1] || ''
ok('the cover never crops (object-fit: contain, not cover)', /object-fit: contain/.test(cover) && !/object-fit: cover/.test(cover), cover)
ok('the cover keeps its natural aspect (height auto, no fixed width)', /height: auto/.test(cover) && /width: auto/.test(cover), cover)

console.log('-- BlogLightbox.vue')
const lb = readFileSync(join(WUI, 'src/components/BlogLightbox.vue'), 'utf8')
ok('a modal <dialog> (focus kept inside, Esc fires cancel)', /<dialog/.test(lb) && /showModal\(\)/.test(lb))
ok('Esc closes: cancel -> close', /@cancel\.prevent="close"/.test(lb))
ok('Back closes: a history entry is pushed and popstate closes', /history\.pushState\(/.test(lb) && /addEventListener\('popstate', onPop\)/.test(lb))
ok('a close by other means pops the entry it pushed', /if \(pushed\) \{[\s\S]*?history\.back\(\)/.test(lb))
ok('arrows render only for more than one picture', (lb.match(/v-if="pictures\.length > 1"/g) || []).length === 3)
ok('the picture is never upscaled (max 100%, width auto)', /\.lb__img \{[^}]*max-width: 100%;[^}]*width: auto;/.test(lb))
ok('"Actual size" drops the caps (1:1)', /\.is-actual \.lb__img \{ max-width: none; max-height: none; \}/.test(lb))
ok('every label is a translation key', ['blog.picture_prev', 'blog.picture_next', 'blog.picture_actual', 'common.close'].every((k) => lb.includes(`t('${k}')`)))

console.log('-- every locale has the keys')
const LOC = join(WUI, 'i18n/locales')
for (const code of ['en', 'bg', 'el', 'es', 'et', 'fi', 'he', 'lt', 'lv', 'mk', 'nl', 'pl', 'ro', 'ru', 'sk', 'sr', 'sv', 'tr', 'uk']) {
  const b = JSON.parse(readFileSync(join(LOC, `${code}.json`), 'utf8')).blog || {}
  ok(`${code}: blog.picture_{open,prev,next,actual}`, ['picture_open', 'picture_prev', 'picture_next', 'picture_actual'].every((k) => typeof b[k] === 'string' && b[k].trim()))
}

const suite = runsInUnitSuite(import.meta.url)
ok('pnpm test runs blog-lightbox.test.mjs', suite.ok, suite.why)

if (failed) {
  console.error(`\n${failed} failure(s)`)
  process.exit(1)
}
console.log('\nblog-lightbox: ok')

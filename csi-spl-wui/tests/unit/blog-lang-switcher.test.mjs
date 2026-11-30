// HUM-10 t1 4d6bc718 (SPL-3871): the blog's language control is the app's
// own LanguageSwitcher (flags, search, keyboard), not a copy of it: blog.vue
// hands it the page's languages and their URLs, and loads it after mount so
// the blog's first download does not grow. The prerendered <details> links
// stay for JS off and a crawler. The browser half: tests/e2e/blog.test.mjs
// (blogSwitcher).
//
// SPL-6896: on /fi/blog/<post> with no fi copy the post's list is [en] and
// the field was empty (its placeholder). The shipped SFC's setup is compiled
// HERE and run with stubbed Headless UI and i18n, so the field's value is
// read off the real selectedLocale / displayLocale.
//
// Run: node tests/unit/blog-lang-switcher.test.mjs
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import * as Vue from 'vue'
import { parse, compileScript } from 'vue/compiler-sfc'
import ts from 'typescript'
import { runsInUnitSuite } from './lib/in-suite.mjs'

const here = dirname(fileURLToPath(import.meta.url))
const WUI = join(here, '../..')
let failed = 0
const ok = (name, cond, why = '') => {
  if (cond) console.log(`  OK   ${name}`)
  else { failed++; console.log(`  FAIL ${name} ${why}`) }
}

const blog = readFileSync(join(WUI, 'src/pages/blog.vue'), 'utf8')
const sw = readFileSync(join(WUI, 'src/components/LanguageSwitcher.vue'), 'utf8')
const tpl = /<template>([\s\S]*)<\/template>/.exec(blog)?.[1] || ''

ok('blog.vue renders the app switcher with the page\'s list and language',
  /<component :is="switcher" v-if="switcher" :choices="langMenu" :current="lang"/.test(tpl))
ok('blog.vue loads LanguageSwitcher with a dynamic import, never a static one',
  blog.includes("import('~/components/LanguageSwitcher.vue')") && !/^import\s+LanguageSwitcher\b/m.test(blog))
ok('the dynamic import runs after mount (client only)',
  /onMounted\(\(\) => \{[\s\S]*?import\('~\/components\/LanguageSwitcher\.vue'\)/.test(blog))
ok('the <details> links are the fallback (JS off, a crawler)',
  /<details v-else [^>]*data-test="blog-lang"/.test(tpl) && /:hreflang="l\.code"/.test(tpl))
ok('no inline :style on the blog (CSP)', !/:style=/.test(tpl))

ok('LanguageSwitcher takes a page\'s own choices and current language',
  /defineProps<\{ fill\?: boolean, choices\?: LocaleChoice\[\], current\?: string \}>/.test(sw))
ok('a choice opens its URL as a full load', /window\.location\.assign\(loc\.href\)/.test(sw))
ok('the blog-only de has its flag', /EXTRA_FLAGS[^=]*= \{ de: '🇩🇪' \}/.test(sw))
ok('without choices the app path (useLocaleSwitch) is unchanged', sw.includes('await switchTo(loc.code)') && /if \(!props\.choices\) return uiLocales\.value/.test(sw))
ok('each option names the URL it opens (data-href)', sw.includes(':data-href="loc.href"'))

/* ---------- SPL-6896: the field names the page's language ---------- */
const VUE_URL = import.meta.resolve('vue')
const dataUrl = (code) => 'data:text/javascript;base64,' + Buffer.from(code).toString('base64')
const STUBS = {
  '@headlessui/vue': 'export const Combobox = {}, ComboboxButton = {}, ComboboxInput = {}, ComboboxLabel = {}, ComboboxOption = {}, ComboboxOptions = {}',
  '@/utils/localeSearch': 'export const filterLocales = (l) => l; export const normalizeLocaleQuery = (q) => q',
  '@/composables/useLocaleSwitch': 'export const useLocaleSwitch = () => ({ switchTo() {}, persist() {} })',
  '~/utils/place-popover': 'export const observePopover = () => () => {}',
}
const { descriptor } = parse(sw)
let js = ts.transpileModule(compileScript(descriptor, { id: 'lang-switcher', inlineTemplate: false }).content,
  { compilerOptions: { module: ts.ModuleKind.ESNext, target: ts.ScriptTarget.ES2022, verbatimModuleSyntax: false } }).outputText
js = js.replace(/from ['"]vue['"]/g, `from '${VUE_URL}'`)
for (const [spec, body] of Object.entries(STUBS)) js = js.split(`'${spec}'`).join(`'${dataUrl(body)}'`)
/* the Nuxt auto-import: the app's i18n, global scope */
js = 'const useI18n = () => globalThis.__ls.i18n;\n' + js
const Switcher = (await import(dataUrl(js))).default
const UI = [{ code: 'en', name: 'English' }, { code: 'fi', name: 'Suomi' }, { code: 'sv', name: 'Svenska' }, { code: 'bg', name: 'Български' }]

/** the field's text for these props, with the app in `appLocale` */
function field(props, appLocale = 'en') {
  globalThis.__ls = { i18n: { locales: Vue.ref(UI), locale: Vue.ref(appLocale), t: (k) => k } }
  const scope = Vue.effectScope()
  const warn = console.warn; console.warn = () => {} /* onMounted outside an instance */
  try {
    const b = scope.run(() => Switcher.setup(Vue.reactive({ fill: false, choices: undefined, current: '', ...props }), { expose() {}, emit() {}, attrs: {}, slots: {} }))
    return { text: b.displayLocale(b.selectedLocale.value), list: b.availableLocales.value.map((l) => l.code), sizers: b.sizerLocales?.value?.map((l) => l.code) ?? [] }
  } finally { console.warn = warn; scope.stop() }
}
const enOnly = [{ code: 'en', href: '/blog/p' }]
let r = field({ choices: enOnly, current: 'fi' }, 'fi')
ok('SPL-6896: /fi/blog/<post> with only an en copy names Suomi, not an empty field', r.text === '🇫🇮 Suomi', JSON.stringify(r))
ok('SPL-6896: ... and its list stays the post\'s one copy (en)', r.list.join() === 'en', JSON.stringify(r))
r = field({ choices: enOnly, current: 'sv' }, 'sv')
ok('SPL-6896: /sv/blog/<post> with only an en copy names Svenska', r.text === '🇸🇪 Svenska', JSON.stringify(r))
ok('SPL-6896: ... and the field is sized for Svenska too (a sizer beside en), so it fits', r.sizers.join() === 'en,sv' && r.list.join() === 'en', JSON.stringify(r))
r = field({ choices: enOnly, current: 'de' })
ok('SPL-6896: the blog-only de, not among the copies, names Deutsch with its flag', r.text === '🇩🇪 Deutsch', JSON.stringify(r))
r = field({ choices: [...enOnly, { code: 'fi', href: '/fi/blog/p' }], current: 'fi' }, 'fi')
ok('a post with its fi copy names Suomi (unchanged), no extra sizer', r.text === '🇫🇮 Suomi' && r.list.join() === 'en,fi' && r.sizers.join() === 'en,fi', JSON.stringify(r))
r = field({ choices: enOnly, current: 'en' })
ok('the en post names English (unchanged)', r.text === '🇬🇧 English', JSON.stringify(r))
r = field({}, 'bg')
ok('the app switcher (no choices) names the app locale (unchanged)', r.text === '🇧🇬 Български' && r.list.length === UI.length, JSON.stringify(r))
r = field({ choices: enOnly, current: '' })
ok('no current language: an empty field, no invented one', r.text === '', JSON.stringify(r))

const suite = runsInUnitSuite(import.meta.url)
ok('pnpm test runs blog-lang-switcher.test.mjs', suite.ok, suite.why)

if (failed) {
  console.error(`\n${failed} failure(s)`)
  process.exit(1)
}
console.log('\nblog-lang-switcher: ok')

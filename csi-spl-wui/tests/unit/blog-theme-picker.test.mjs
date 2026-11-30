// HUM-10 t1 6b15f850 (SPL-6861): the blog's top bar carries the app's own
// theme picker (ThemeToggle.vue), signed out and signed in, on every blog
// page. blog.vue reuses the component (no second theme control) and loads it
// after mount, like the language switcher, so the blog's first download does
// not grow. A visitor's pick persists through ThemeToggle -> useTheme
// (localStorage 'spool-theme') and the early head script, which the blog keeps
// (nuxt.config BLOG_STRIPPED_SCRIPTS does not hold it). The browser half:
// tests/e2e/blog.test.mjs (blogThemePicker).
//
// Run: node tests/unit/blog-theme-picker.test.mjs
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { runsInUnitSuite } from './lib/in-suite.mjs'

const here = dirname(fileURLToPath(import.meta.url))
const WUI = join(here, '../..')
let failed = 0
const ok = (name, cond, why = '') => {
  if (cond) console.log(`  OK   ${name}`)
  else { failed++; console.log(`  FAIL ${name} ${why}`) }
}

const blog = readFileSync(join(WUI, 'src/pages/blog.vue'), 'utf8')
const cfg = readFileSync(join(WUI, 'nuxt.config.ts'), 'utf8')
const tpl = /<template>([\s\S]*)<\/template>/.exec(blog)?.[1] || ''
const bar = /<header class="blog-bar"[\s\S]*?<\/header>/.exec(tpl)?.[0] || ''

ok('the blog bar renders the loaded theme picker, opening to the end',
  /<component :is="themePicker" v-if="themePicker" align="end"/.test(bar), bar.slice(0, 80))
ok('the picker sits outside any signed-in condition (visitors and users)',
  !/v-if="[^"]*session/.test(bar) && !/v-if="[^"]*signed/i.test(bar))
ok('blog.vue loads ThemeToggle with a dynamic import, never a static one',
  blog.includes("import('~/components/ThemeToggle.vue')") && !/^import\s+ThemeToggle\b/m.test(blog))
ok('the dynamic import runs after mount (client only)',
  /onMounted\(\(\) => \{[\s\S]*?import\('~\/components\/ThemeToggle\.vue'\)/.test(blog))
ok('no second theme control on the blog (no setTheme / data-theme write of its own)',
  !/setTheme|data-theme|useTheme/.test(blog))
ok('the blog keeps the early theme script (a reload paints the stored theme)',
  /buildEarlyThemeScript\(\)/.test(cfg) && !/BLOG_STRIPPED_SCRIPTS[^\]]*buildEarlyThemeScript/.test(cfg))

const suite = runsInUnitSuite(import.meta.url)
ok('pnpm test runs blog-theme-picker.test.mjs', suite.ok, suite.why)

if (failed) {
  console.error(`\n${failed} failure(s)`)
  process.exit(1)
}
console.log('\nblog-theme-picker: ok')

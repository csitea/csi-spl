// PWA install (mobile step 1): a manifest, its icons and a service worker,
// so the WUI installs to a phone home screen. Since W9 the worker keeps an
// app shell that never outlives a deploy (sw-app-shell.test.mjs).
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync, existsSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const src = (rel) => readFileSync(join(WUI, rel), 'utf8')

describe('pwa', () => {
  const manifest = JSON.parse(src('src/public/manifest.webmanifest'))

  it('the manifest is installable: name, start_url, standalone, 192 + 512 icons', () => {
    assert.equal(manifest.name, 'spool-hub')
    assert.equal(manifest.short_name, 'spool-hub')
    assert.equal(manifest.start_url, '/')
    assert.equal(manifest.display, 'standalone')
    const sizes = manifest.icons.map((i) => i.sizes)
    assert.ok(sizes.includes('192x192'))
    assert.ok(sizes.includes('512x512'))
    assert.ok(manifest.icons.some((i) => i.purpose === 'maskable'))
  })

  it('every icon the manifest names ships in public/', () => {
    for (const i of manifest.icons) assert.ok(existsSync(join(WUI, 'src/public', i.src)), i.src)
    assert.ok(existsSync(join(WUI, 'src/public/icons/apple-touch-icon.png')))
  })

  it('W9: the service worker caches only the app shell (and, SPL-2149, the hashed bundle files), with its own kill switch', () => {
    const sw = src('src/public/sw.js').replace(/^\s*\/\/.*$/gm, '')
    /* behaviour: tests/unit/sw-app-shell.test.mjs drives the fetch handler */
    assert.match(sw, /const SHELL_CACHE = 'spool-shell-v1'/)
    assert.match(sw, /navigationPreload\.enable\(\)/)
    assert.match(sw, /const CHUNK_CACHE = 'spool-chunks-v1'/)
    assert.match(sw, /k !== SHELL_CACHE && k !== CHUNK_CACHE\)\.map\(\(k\) => caches\.delete\(k\)\)/)
    assert.doesNotMatch(sw, /\.addAll\(/, 'no precache: only documents the network just served')
  })

  it('W9: a stale-shell notice from the worker moves the tab by build-watch rules', () => {
    /* SPL-2115: the check loads once the app is ready, not in the first download */
    /* SPL-9495: from the late chunk the plugin asks after onNuxtReady */
    assert.match(src('src/utils/background-late.ts'), /void import\('~\/utils\/pwa-shell-watch'\)\.then\(\(m\) => m\.watchShellBuild\(ownBuild, build\)\)/)
    assert.doesNotMatch(src('src/utils/background-late.ts'), /^import[^\n]*pwa-shell-watch/m)
    const p = src('src/utils/pwa-shell-watch.ts')
    assert.match(p, /const SHELL_STALE = 'spool:shell-stale'/)
    assert.match(src('src/public/sw.js'), /const SHELL_STALE = 'spool:shell-stale'/)
    assert.match(p, /decide\(\{ running: watch\.value\.running, live, busy: pageBusy\(\), guard \}\)/)
    assert.match(p, /const guard = readReloadGuard\(\)/)
    assert.match(p, /if \(act === 'reload'\) return reloadForBuild\(live\)/)
    assert.match(p, /idleSeen = pageBusy\(\) \? 0 : idleSeen \+ 1/)
  })

  it('SPL-990: the viewport covers the notch and resizes for the keyboard; SPL-2829: no page zoom', () => {
    const cfg = src('nuxt.config.ts')
    /* SPL-2829 (owner, t1 d8ede89a): "If it is possible to disable this
       Android zooming, that would be okay" - the font setting is the resize */
    assert.match(cfg, /name: "viewport", content: "width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no, viewport-fit=cover, interactive-widget=resizes-content"/)
    /* cover without the insets would put the bar under the status bar */
    assert.match(src('src/components/TopBar.vue'), /env\(safe-area-inset-top, 0px\)/)
    /* and no double-tap zoom on a phone */
    assert.match(src('src/assets/css/main.css'), /@media \(max-width: 820px\) \{\n  html \{ touch-action: manipulation; \}/)
  })

  it('the head links the apple touch icon; the manifest is linked once the first page is ready', () => {
    const cfg = src('nuxt.config.ts')
    assert.match(cfg, /rel: "apple-touch-icon", href: "\/icons\/apple-touch-icon\.png"/)
    /* CLE-77933: in the document head Chrome fetched manifest + icon-192 before the rail */
    assert.doesNotMatch(cfg, /rel: "manifest"/)
    /* SPL-9495: the link is made by the late chunk the plugin asks after onNuxtReady */
    assert.match(src('src/plugins/background-late.client.ts'), /onNuxtReady\(\(\) => \{\s*void quietChunk\(import\('~\/utils\/background-late'\)\)/)
    const p = src('src/utils/background-late.ts')
    assert.match(p, /const MANIFEST_HREF = '\/manifest\.webmanifest'/)
    assert.match(p, /function startPwa\(\) \{\s*if \(!document\.querySelector\('link\[rel="manifest"\]'\)\)/)
    assert.match(p, /link\.rel = 'manifest'/)
    assert.match(src('src/plugins/pwa.client.ts'), /addEventListener\('beforeinstallprompt'/, 'the install event is caught from the start')
  })

  it('the worker is registered only in a built bundle', () => {
    const p = src('src/utils/background-late.ts')
    assert.match(p, /if \(import\.meta\.dev\) return/)
    assert.match(p, /register\('\/sw\.js'/)
  })
})

// SPL-7606 (spec 027, lazy-load study Batch 1): a module a first-screen file
// needs one small thing from must not ride the first download whole. Each
// case below was a static import of a whole secondary subsystem for a flag
// or a check; that now lives in a small module of its own.
//
// The set is the static closure of what / (index.html) loads before its
// first paint: app.vue, the plugins, middleware and src/app (the entry), the
// index page and the default layout, through static imports, eager
// components and auto-imported composables (firstScreenFiles with
// staticOnly). A dynamic import() or a <Lazy...> component is no edge: it
// loads later, in its own chunk. The built proof is perf-budget.py's
// ci_home_gzip_kb; this one names the module that came back.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { relative } from 'node:path'
import { SRC, firstScreenFiles } from '../../src/node/i18n/split-catalogue.mjs'

const home = new Set([...firstScreenFiles({ pages: ['pages/index.vue'], staticOnly: true })].map((f) => relative(SRC, f)))

describe('first screen static closure (SPL-7606)', () => {
  it('reaches the layout, the rail and the composer', () => {
    for (const p of ['layouts/default.vue', 'pages/index.vue', 'components/ChannelSidebar.vue', 'components/MessageComposer.vue', 'composables/useGlobalKeys.ts']) {
      assert.ok(home.has(p), p)
    }
  })
  it('never follows a dynamic import or a lazy component', () => {
    assert.ok(home.has('utils/spool-client.mjs'))
    assert.ok(!home.has('utils/spool-client-lazy.mjs'))
  })
  for (const [mod, why] of [
    ['utils/msg-shortcuts.mjs', 'the layout needs only the Shift + ? flag (useMsgShortcutsHelp.ts) and the switch (msg-shortcuts-core.mjs)'],
    ['utils/msg-menu.mjs', 'reached only through msg-shortcuts.mjs'],
    ['composables/useMsgShortcuts.ts', 'the layout needs only the Shift + ? flag'],
    ['utils/code-blocks.mjs', 'the composer and the message edit need only the fence helpers (code-fence-core.mjs), not the body renderer'],
    ['utils/code-view.mjs', 'the composer needs only the send limit (code-fence-core.mjs), not the highlighter tokens'],
    ['utils/operator-console.mjs', 'the rail store needs only the probe (operator-probe-core.mjs), not the console'],
    ['utils/reporting-costs.mjs', 'the phone section strip needs only the Costs paths (reporting-costs-paths.mjs), not the period and currency code'],
    ['utils/notify-show.mjs', 'the notification store raises its first alert after the first paint, so it loads the alert half then'],
  ]) {
    it(`keeps ${mod} off the first download: ${why}`, () => {
      assert.ok(!home.has(mod), `${mod} is back in the static closure of /`)
    })
  }
})

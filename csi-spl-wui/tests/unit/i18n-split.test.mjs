// Perf round 3, P3-06: the build splits each locale catalogue into the
// messages the first screen can show (core) and the rest, which
// src/plugins/i18n-more.client.ts loads before any other page or ?settings=
// and when the browser is idle (src/node/i18n/split-catalogue.mjs).
// tests/e2e/i18n-split.test.mjs proves it in Chrome; this proves the parts:
// nothing is lost or doubled, the first-screen graph reaches what it must and
// stops at other pages, key literals keep their subtree, a template cut and
// a suffixed sibling, and the loader's gates match the split's.
import { after, describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, dirname, relative } from 'node:path'
import { fileURLToPath } from 'node:url'
import {
  SRC, LOCALES_DIR, compiledModule, firstScreenFiles, keysNamedBy, leafKeys, splitCatalogue,
} from '../../src/node/i18n/split-catalogue.mjs'
import { FIRST_SCREEN_PAGES, ON_DEMAND_COMPONENTS, isFirstScreenRoute } from '../../src/utils/i18n-first-screen.mjs'
import { importTs } from './lib/load-ts.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const read = (p) => readFileSync(join(WUI, p), 'utf8')
const files = firstScreenFiles()
const reached = new Set([...files].map((f) => relative(SRC, f)))
const en = JSON.parse(readFileSync(join(LOCALES_DIR, 'en.json'), 'utf8'))
const keep = keysNamedBy(files, en)

describe('first-screen graph', () => {
  it('starts at every first-screen page, which exists', () => {
    for (const p of Object.values(FIRST_SCREEN_PAGES)) assert.ok(reached.has(p), p)
  })
  it('reaches the layout, rail, feed and composer, and lazy first-screen parts', () => {
    for (const p of ['app.vue', 'layouts/default.vue', 'components/ChannelSidebar.vue', 'components/MessageCard.vue',
      'components/MessageComposer.vue', 'components/common/DebugPanel.vue']) {
      assert.ok(reached.has(p), p)
    }
  })
  it('never walks into another page or an on-demand component', () => {
    for (const p of ['pages/issues.vue', 'pages/help/[[page]].vue', 'pages/tenant-settings.vue', ...Object.keys(ON_DEMAND_COMPONENTS)]) {
      assert.ok(!reached.has(p), p)
    }
  })
  it('never follows a type-only import: the status check prompt reader reaches the doc export, not the doc view client (SPL-7082)', () => {
    /* -doctree-export.ts holds `import type { DocItem } from './-doctree-api'`; following it put the doc
       view's ws_doctree.* keys in core and ci_home_gzip_kb over its ceiling (352.4 > 352.1) */
    assert.ok(reached.has('utils/ai-prompt-doc.ts'))
    assert.ok(reached.has('components/workspace-docs/-doctree-export.ts'))
    assert.ok(!reached.has('components/workspace-docs/-doctree-api.ts'))
    assert.equal(keep.has('ws_doctree.menu.add_sibling'), false)
  })
  it('keeps the status check refusal out of core: it shows only after a click and a doc read (SPL-7082 R7 W1)', () => {
    /* in core it put ci_home_gzip_kb at 352.2 > 352.1; the menu label itself stays in core */
    assert.equal(keep.has('feed.msg_menu.ai_prompt_missing'), false)
    assert.equal(keep.has('feed.msg_menu.ai.status'), true)
  })
  it('keeps Free up, Close lanes, Close and Discard out of core: entries, lines and confirm wait for the second catalogue (SPL-7064)', () => {
    /* in core they put ci_home_gzip_kb at 352.9 > 352.1; only the bar's button label stays */
    for (const k of ['topic.free.free_up', 'topic.free.close', 'topic.free.closed', 'topic.free.err.not_allowed', 'topic.free.freed', 'topic_select.bulk.freed', 'topic_select.bulk.closed', 'topic.close_confirm.close_title', 'topic.close_confirm.discard_body']) {
      assert.equal(keep.has(k), false, k)
    }
    assert.equal(keep.has('topic_select.bulk.free_up'), true)
    assert.ok(!reached.has('utils/topic-free.mjs') && !reached.has('utils/topic-free-notice.mjs'))
  })
  it('keeps the Tenant settings section labels out of core: only the settings page reads them (p25-01)', async () => {
    /* in tenant-settings-nav.ts, which the rail and the avatar menu import, the labels kept 143
       tenant_settings.* keys in core through the prefix rule ('...performance' keeps performance_title) */
    const { TENANT_SECTION_LABELS } = await importTs('src/utils/tenant-settings-labels.ts')
    const moved = Object.values(TENANT_SECTION_LABELS)
    assert.ok(moved.length >= 13, String(moved.length))
    assert.ok(!reached.has('utils/tenant-settings-labels.ts'))
    assert.ok(reached.has('utils/tenant-settings-nav.ts'))
    for (const k of moved) assert.equal(keep.has(k), false, k)
    assert.equal(keep.has('tenant_settings.performance_title'), false)
    assert.equal(keep.has('tenant_settings.title'), true, 'the rail and the menu name Workspace settings themselves')
    const labels = join(SRC, 'utils/tenant-settings-labels.ts')
    const added = [...keysNamedBy([...files, labels], en)].filter((k) => !keep.has(k))
    assert.ok(added.length >= 100, `the labels would put ${added.length} keys in core`)
    assert.ok(added.every((k) => k.startsWith('tenant_settings.')), added.find((k) => !k.startsWith('tenant_settings.')))
  })
  it('keeps the agent split texts out of core: the operator caps form names only the vendor labels (SPL-7457)', async () => {
    /* OperatorPane.vue built each vendor label as a prefix plus the vendor, so the prefix rule
       kept all 34 tenant_settings.split_* keys (the Agent split page's texts) in core */
    const { AGENT_CAP_VENDORS, AGENT_CAP_VENDOR_LABELS } = await import('../../src/utils/agent-caps.mjs')
    /* SPL-7577: OperatorPane.vue itself is on demand; SPL-7606: agent-caps.mjs, which names the labels,
       is reached no more (the rail store reads operator-probe-core.mjs, spool-client-lazy.mjs is on
       demand), so the labels left core as well */
    assert.ok(!reached.has('utils/agent-caps.mjs'))
    const leaves = new Set(leafKeys(en))
    for (const v of AGENT_CAP_VENDORS) {
      const k = AGENT_CAP_VENDOR_LABELS[v]
      assert.equal(k, `tenant_settings.split_${v}`)
      assert.ok(leaves.has(k), k)
    }
    const inCore = [...leaves].filter((k) => k.startsWith('tenant_settings.split_') && keep.has(k))
    assert.deepEqual(inCore, [])
    assert.equal(keep.has('tenant_settings.split_kinds_title'), false)
  })
})

describe('key literals', () => {
  const cat = { a: { b: { c: 'x', d: 'y' }, b_enter: 'z', e: 'w' }, f: { g: 'v' } }
  const tmp = mkdtempSync(join(tmpdir(), 'i18n-split-'))
  const at = (name, src) => { const p = join(tmp, name); writeFileSync(p, src); return p }
  it('keep a subtree, a template cut at ${ and a suffixed sibling', () => {
    assert.deepEqual([...keysNamedBy([at('1.vue', "t('a.b')")], cat)].sort(), ['a.b.c', 'a.b.d', 'a.b_enter'])
    assert.deepEqual([...keysNamedBy([at('2.ts', 't(`f.${x}`)')], cat)], ['f.g'])
    assert.deepEqual([...keysNamedBy([at('3.ts', "const k = 'a.e'")], cat)], ['a.e'])
  })
  it('ignore a bare word that only looks like a namespace', () => {
    assert.deepEqual([...keysNamedBy([at('4.ts', "mode = 'a'")], cat)], [])
  })
  after(() => rmSync(tmp, { recursive: true, force: true }))
})

describe('split', () => {
  it('keeps the first screen catalogue well under the whole one', () => {
    const n = leafKeys(en).length
    assert.ok(keep.size > 300 && keep.size < n * 0.75, `${keep.size} of ${n}`)
  })
  it('partitions every locale: each key once, in core or in the rest', () => {
    for (const f of readdirSync(LOCALES_DIR).filter((n) => n.endsWith('.json'))) {
      const cat = JSON.parse(readFileSync(join(LOCALES_DIR, f), 'utf8'))
      const { core, more } = splitCatalogue(cat, keep)
      const c = leafKeys(core), m = leafKeys(more)
      assert.equal(c.length + m.length, leafKeys(cat).length, f)
      assert.deepEqual([...c, ...m].sort(), leafKeys(cat).sort(), f)
      assert.ok(c.every((k) => keep.has(k)) && m.every((k) => !keep.has(k)), f)
    }
  })
  it('keeps the channel Properties dialog, the operator console and the release notes out of core, their gate keys too (SPL-7577)', () => {
    /* in core their 153 keys put about 1.5 KB on ci_home_gzip_kb; the row menu's Properties
       label is the dialog title and stays */
    for (const p of ['components/ChannelPropertiesDialog.vue', 'components/OperatorPane.vue', 'components/ReleaseNotesDialog.vue']) {
      assert.ok(!reached.has(p), p)
    }
    /* the console's own form, list and confirm texts; the rail button label and the readiness
       lines (utils/operator-console.mjs, reached through stores/operator-pane) stay */
    for (const k of ['operator.title', 'operator.create', 'operator.status_all']) assert.equal(keep.has(k), false, k)
    assert.equal(keep.has('operator.open'), true)
    assert.equal(keep.has('release_notes.title'), false)
    assert.equal(keep.has('release_notes.open'), true)
    /* boxes_error.* stays: utils/tenant-settings.mjs, which the first screen reaches, builds those keys */
    const inCore = leafKeys(en).filter((k) => k.startsWith('channels.properties.') && !k.startsWith('channels.properties.boxes_error.') && keep.has(k))
    assert.deepEqual(inCore, [])
    /* each gate key must wait in the second catalogue: in core it would hold at first paint
       and the view would open on raw keys (g-029 R7 on 2341534169) */
    for (const k of ['channels.properties.about_tab', 'operator.title', 'release_notes.col_seq']) assert.equal(keep.has(k), false, k)
    assert.equal(keep.has('sidebar.row_menu.properties'), true)
  })
  it('keeps the Move to workspace dialog and its gate key out of core (SPL-7598)', () => {
    /* a first-screen file quoting the gate key would keep it in core: the gate would hold at
       first paint and the dialog would open on raw keys */
    assert.ok(!reached.has('components/ChannelWorkspaceMoveDialog.vue'))
    assert.deepEqual(leafKeys(en).filter((k) => k.startsWith('channel_move.') && keep.has(k)), [])
    assert.equal(keep.has('channel_move.target'), false)
  })
  it('keeps Act as, the search panel, the channel Delete / Archive confirm and the command palette out of core, their gate keys too (p26-01)', () => {
    /* each opens only on a user's action; in core their words put about 1.3 KB on ci_home_gzip_kb */
    const four = ['components/ActAsPicker.vue', 'components/SearchPanel.vue', 'components/ChannelConfirmDialog.vue', 'components/CommandPalette.vue']
    for (const p of four) {
      assert.ok(!reached.has(p), p)
      /* the gate key is read from the component itself: in core it would hold at first paint
         and the view would open on raw keys (the SPL-7577 pitfall) */
      const gate = read(`src/${p}`).match(/const ready = computed\(\(\) => te\('([\w.]+)'\)\)/)
      assert.ok(gate, `${p}: no te() gate`)
      assert.equal(keep.has(gate[1]), false, `${p}: its gate key ${gate[1]} is in core`)
    }
    /* the results list the panel mounts goes with it */
    assert.ok(!reached.has('components/SearchSidePanel.vue'))
    /* the parent: the same walk with the four reachable again (89 keys more on f35c1bcb6) */
    const saved = four.map((p) => [p, ON_DEMAND_COMPONENTS[p]])
    for (const p of four) delete ON_DEMAND_COMPONENTS[p]
    let parent
    try { parent = keysNamedBy(firstScreenFiles(), en) } finally { for (const [p, v] of saved) if (v !== undefined) ON_DEMAND_COMPONENTS[p] = v }
    assert.ok(parent.size - keep.size >= 70, `core keys ${parent.size} -> ${keep.size}`)
  })
  it('keeps the local dev toolbar out of core: a deployed page never downloads its text (spec 148 B7)', () => {
    assert.ok(![...keep].some((k) => k.startsWith('dev_toolbar.')), [...keep].filter((k) => k.startsWith('dev_toolbar.')).join(' '))
  })
  it('keeps the admin, monitoring, event log, checkout and contact words out of core: mocks and three on-demand hub clients (SPL-7606)', () => {
    /* in core they kept ~220 keys (1387 -> 1165) and ~3 KB gzip on ci_home_gzip_kb */
    for (const m of ['utils/spool-client-mock.mjs', 'utils/tenant-users-mock.mjs', 'utils/tenant-settings-mock.mjs', 'utils/spool-client-lazy.mjs', 'utils/checkout-client.ts', 'utils/contacts-client.mjs']) {
      assert.ok(!reached.has(m), m)
    }
    for (const ns of ['monitoring.', 'events.kind.', 'events.level.', 'events.col_', 'contacts.error_', 'contacts.import.', 'checkout.error', 'box_lock.err_']) {
      assert.ok(![...keep].some((k) => k.startsWith(ns)), `${ns}: ${[...keep].filter((k) => k.startsWith(ns)).join(' ')}`)
    }
    /* the first screen's own words stay: the composer still sends, the sidebar still lists */
    assert.ok(reached.has('utils/spool-client.mjs'))
  })
  it('writes the rest as compiled messages (runtime-only vue-i18n has no compiler)', () => {
    const code = compiledModule({ x: { y: 'Hello', z: 'Hi {name}' } }, 'x.mjs')
    assert.match(code, /"z": \{"t":0,"b":\{"t":2/)
    assert.match(code, /"k":"name"/)
    assert.match(code, /"y": "Hello"/) // P3-20: a static message stays its plain string
    assert.match(code, /export default resource/)
  })
})

describe('loader gates', () => {
  it('names first-screen routes by their Nuxt name, any locale', () => {
    assert.ok(isFirstScreenRoute({ name: 'index___bg' }))
    assert.ok(isFirstScreenRoute({ name: 't-task_id___en' }))
    assert.ok(!isFirstScreenRoute({ name: 'issues___en' }))
    assert.ok(!isFirstScreenRoute({ name: undefined }))
  })
  it('the Settings modal is mounted only on ?settings=, which the loader awaits', () => {
    assert.deepEqual(Object.keys(ON_DEMAND_COMPONENTS), ['components/SettingsDialog.vue', 'components/ChannelWorkspaceMoveDialog.vue', 'components/ChannelPropertiesDialog.vue', 'components/OperatorPane.vue', 'components/ReleaseNotesDialog.vue', 'components/StatusPicker.vue', 'components/ComposerStatusLine.vue', 'components/DemoIntro.vue', 'components/AttachmentRemoveX.vue', 'components/PollBody.vue', 'components/PollForm.vue', 'components/TopicTagsBar.vue', 'components/SearchErrorNotice.vue', 'components/PlainErrorNotice.vue', 'components/AwaitReply.vue', 'components/FeedEmpty.vue', 'components/ComposerDraftState.vue', 'components/TabletStrip.vue', 'components/OfflineBanner.vue', 'components/DevToolbar.vue', 'utils/topic-lane.mjs', 'components/TopicCloseConfirm.vue', 'utils/topic-free-notice.mjs', 'utils/topic-free.mjs', 'components/ScheduledTasksDialog.vue', 'components/TopicLoopDeleteConfirm.vue', 'components/TopicLoopsDialog.vue', 'components/TopicLoopRuns.vue', 'components/DotDiagram.vue', 'components/PromptSourceField.vue', 'utils/prompt-doc.mjs', 'utils/spool-client-lazy.mjs', 'utils/checkout-client.ts', 'utils/contacts-client.mjs', 'components/ActAsPicker.vue', 'components/SearchPanel.vue', 'components/ChannelConfirmDialog.vue', 'components/CommandPalette.vue'])
    /* spec 182 "On a phone" (SPL-7622): a loop's delete confirm opens only once its strings are merged */
    assert.match(read('src/components/TopicLoopDeleteConfirm.vue'), /const ready = computed\(\(\) => te\('feed\.loop_delete\.title'\)\)/)
    assert.equal(keep.has('feed.loop_delete.title'), false)
    /* spec 182 v0.18 (SPL-7654): Discussion loops dialog + silent last-runs wait for the second catalogue */
    assert.match(read('src/components/TopicLoopsDialog.vue'), /const ready = computed\(\(\) => te\('feed\.loop_silent\.silent'\)\)/)
    assert.equal(keep.has('feed.loop_silent.silent'), false)
    /* spec 187 S8: the Scheduled tasks dialog renders only once its strings are merged */
    assert.match(read('src/components/ScheduledTasksDialog.vue'), /const ready = computed\(\(\) => te\('tasks\.title'\)\)/)
    /* SPL-7598: a channel row's Move to workspace dialog opens only once its strings are merged */
    assert.match(read('src/components/ChannelWorkspaceMoveDialog.vue'), /<UiDialog :open="open && ready"/)
    assert.match(read('src/components/ChannelWorkspaceMoveDialog.vue'), /const ready = computed\(\(\) => te\('channel_move\.target'\)\)/)
    /* SPL-7577: the channel Properties dialog and the release notes modal open, and the
       operator console renders, only once their strings are merged; each gates on its own key */
    assert.match(read('src/components/ChannelPropertiesDialog.vue'), /<UiDialog :open="open && ready"/)
    assert.match(read('src/components/ChannelPropertiesDialog.vue'), /const ready = computed\(\(\) => te\('channels\.properties\.about_tab'\)\)/)
    assert.match(read('src/components/OperatorPane.vue'), /<aside\s+v-if="ready"/)
    assert.match(read('src/components/OperatorPane.vue'), /const ready = computed\(\(\) => te\('operator\.title'\)\)/)
    assert.match(read('src/components/ReleaseNotesDialog.vue'), /<UiDialog :open="open && ready"/)
    assert.match(read('src/components/ReleaseNotesDialog.vue'), /const ready = computed\(\(\) => te\('release_notes\.col_seq'\)\)/)
    /* SPL-2149: the offline strip renders only once its strings are merged */
    assert.match(read('src/components/OfflineBanner.vue'), /const ready = computed\(\(\) => te\('offline\.banner\.title'\)\)/)
    /* SPL-2145: the tablet strip's expand button says the core "Channels" until its own string is merged */
    assert.match(read('src/components/TabletStrip.vue'), /te\('mobile\.tablet_expand'\) \? t\('mobile\.tablet_expand'\) : t\('sidebar\.channels'\)/)
    /* SPL-2143: the composer's "Draft saved" line renders only once its strings are merged */
    assert.match(read('src/components/ComposerDraftState.vue'), /const ready = computed\(\(\) => te\('composer\.draft_state\.saved'\)\)/)
    /* SPL-2141: an empty channel says the core "No messages yet." until its strings are merged */
    assert.match(read('src/components/FeedEmpty.vue'), /const ready = computed\(\(\) => te\('feed\.first_post\.title'\)\)/)
    /* SPL-1994: the hourglass renders only once its strings are merged */
    assert.match(read('src/components/AwaitReply.vue'), /const ready = computed\(\(\) => te\('await_reply\.spin'\)\)/)
    /* SPL-1839: every other screen's plain error says the core "Something went wrong" until its strings are merged */
    assert.match(read('src/components/PlainErrorNotice.vue'), /te\('plain_err\.retry'\) \? t\(`plain_err\.\$\{kind\.value\}`\) : t\('error\.title_other'\)/)
    /* SPL-1833: a failed search's notice says the core "Something went wrong" until its own strings are merged */
    assert.match(read('src/components/SearchErrorNotice.vue'), /if \(!te\('search\.err\.slow'\)\) return t\('error\.title_other'\)/)
    /* SPL-1637: a ```poll form renders only once its strings are merged; until then its fence text */
    assert.match(read('src/components/PollBody.vue'), /te\('poll\.chat'\) \? splitPolls/)
    /* spec 196 T6: both open-topic panes mount the tag bar only once its strings are merged */
    for (const pane of ['src/components/TopicPane.vue', 'src/components/LiveTopicPane.vue']) {
      assert.match(read(pane), /v-if="tagRow && te\('topic_tags\.placeholder'\)"[^>]*><LazyTopicTagsBar /)
    }
    /* spec 116 T3: the sign-in page mounts the demo intro only once its strings are merged */
    assert.match(read('src/pages/login.vue'), /<LazyDemoIntro v-if="[^"]*&& te\('demo\.intro\.title'\)"/)
    /* spec 148 B7: the local dev toolbar renders only once its strings are merged */
    assert.match(read('src/components/DevToolbar.vue'), /const visible = computed\(\(\) => te\('dev_toolbar\.login'\) && devToolbarVisible\(/)
    /* SPL-1560: a file card mounts its remove X only once its strings are merged */
    assert.match(read('src/components/FileAttachment.vue'), /removable = computed\(\(\) => [^\n]*te\('feed\.file_remove\.label'\)\)/)
    /* the one place that renders it: a second mount without the gate would leave it keyless */
    const tags = (dir, out = []) => {
      for (const n of readdirSync(dir, { withFileTypes: true })) {
        const p = join(dir, n.name)
        if (n.isDirectory()) { if (n.name !== 'node') tags(p, out) } else if (/\.(vue|ts)$/.test(n.name) && /<(?:Lazy)?SettingsDialog\b|import\(.*SettingsDialog\.vue/.test(readFileSync(p, 'utf8'))) out.push(relative(SRC, p))
      }
      return out
    }
    assert.deepEqual(tags(SRC), ['app.vue'])
    assert.match(read('src/app.vue'), /<LazySettingsDialog v-if="settingsMounted"/)
    assert.match(read('src/app.vue'), /settingsQuerySection\(route\.query/)
    const plugin = read('src/plugins/i18n-more.client.ts')
    assert.match(plugin, /settingsQuerySection\(to\.query\) !== null/)
    assert.match(plugin, /isFirstScreenRoute\(to\)/)
    assert.match(plugin, /beforeResolve/)
  })
  it('the build points the i18n module at the core catalogues', () => {
    const cfg = read('nuxt.config.ts')
    assert.match(cfg, /writeSplitCatalogues\(I18N_LOCALES\.map/)
    assert.match(cfg, /locales: I18N_MODULE_LOCALES,/)
    assert.match(cfg, /file: `\.\.\/\.split\/\$\{l\.file\}`/)
  })
})

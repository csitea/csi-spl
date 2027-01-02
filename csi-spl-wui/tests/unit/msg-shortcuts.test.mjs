// HUM-10 (topic ae2e5093): Shift + letter message shortcuts - the key matcher.
// Run: node tests/unit/msg-shortcuts.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync, readdirSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import {
  FLOW_LINE_ACTIONS, FLOW_SHORTCUTS, ISSUE_PAGE_SHORTCUTS, ISSUE_SHORTCUTS, MSG_SHORTCUTS, NAV_SHORTCUTS, backJump, keyCap, canReincarnate, issueShortcutFor, issueShortcutHint, issueShortcutItem, issueShortcutsSection, flowShortcutFor, flowShortcutHint, flowShortcutItem, flowShortcutsSection, inTypingOrOverlay, listRowFor, mdCell, messageShortcutsSection, offeredItems, parentJump, replyBack, shortcutFor, shortcutHint, shortcutItem, shortcutsOn,
} from '../../src/utils/msg-shortcuts.mjs'
import { aiMenuItems } from '../../src/utils/msg-ai-actions.mjs'
import { dropQtoStamp } from '../../src/node/help/sync-help.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')

/* a stand-in element: `closest(sel)` hits when one of the selector's parts names a tag it carries */
function el(...tags) {
  return {
    closest(sel) {
      return sel.split(',').map((s) => s.trim()).some((s) => tags.includes(s)) ? this : null
    },
  }
}
const row = el('article')
const key = (k, o = {}) => ({ key: k, code: /^[a-z]$/i.test(k) ? 'Key' + k.toUpperCase() : '', target: row, ...o })
const shift = (k, o = {}) => key(k, { shiftKey: true, ...o })

describe('shortcutFor', () => {
  it('Shift + a mapped letter is that action', () => {
    for (const s of MSG_SHORTCUTS) assert.deepEqual(shortcutFor(shift(s.key)), { type: 'action', key: s.key })
  })

  it('a plain letter, or an unmapped Shift letter, is nothing (capitals still type)', () => {
    assert.equal(shortcutFor(key('h')), null)
    assert.equal(shortcutFor(shift('Z')), null)
    assert.equal(shortcutFor(shift('J')), null)
  })

  it('never with Ctrl, Cmd or Alt held (the browser / OS chords)', () => {
    for (const mod of ['ctrlKey', 'metaKey', 'altKey']) {
      assert.equal(shortcutFor(shift('A', { [mod]: true })), null, mod)
      assert.equal(shortcutFor(key('j', { [mod]: true })), null, mod)
      assert.equal(shortcutFor(key('?', { shiftKey: true, [mod]: true })), null, mod)
    }
  })

  it('never while the caret is in an input, a textarea, a contenteditable or a menu / dialog', () => {
    for (const tag of ['input', 'textarea', 'select', '[contenteditable="true"]', '[role="textbox"]', '[role="menu"]', '[role="dialog"]', 'dialog']) {
      assert.equal(shortcutFor(shift('A', { target: el(tag) })), null, tag)
      assert.equal(shortcutFor(key('j', { target: el(tag) })), null, tag)
    }
    assert.equal(shortcutFor(shift('A', { target: { isContentEditable: true, closest: () => null } })), null)
    assert.equal(shortcutFor(shift('A'), { overlayOpen: true }), null)
  })

  it('the setting off, a phone width, an IME, a handled or a repeated key: nothing fires', () => {
    assert.equal(shortcutFor(shift('A'), { enabled: false }), null)
    assert.equal(shortcutFor(key('j'), { enabled: false }), null)
    assert.equal(shortcutFor(key('?', { shiftKey: true }), { enabled: false }), null)
    assert.equal(shortcutFor(shift('A'), { phone: true }), null)
    assert.equal(shortcutFor(shift('A', { isComposing: true })), null)
    assert.equal(shortcutFor(key('j', { defaultPrevented: true })), null)
    assert.equal(shortcutFor(shift('D', { repeat: true })), null)
  })

  it('j / ArrowDown step to the next message, k / ArrowUp to the previous; Shift+Arrow stays the browser\'s', () => {
    assert.deepEqual(shortcutFor(key('j')), { type: 'step', step: 1 })
    assert.deepEqual(shortcutFor(key('ArrowDown')), { type: 'step', step: 1 })
    assert.deepEqual(shortcutFor(key('k')), { type: 'step', step: -1 })
    assert.deepEqual(shortcutFor(key('ArrowUp')), { type: 'step', step: -1 })
    assert.equal(shortcutFor(shift('ArrowDown')), null)
  })

  it('Shift + ? opens the list', () => {
    assert.deepEqual(shortcutFor(key('?', { shiftKey: true })), { type: 'help' })
  })

  it('a non-Latin layout still reads the physical key', () => {
    assert.deepEqual(shortcutFor({ key: 'Ф', code: 'KeyA', shiftKey: true, target: row }), { type: 'action', key: 'A' })
  })
})

describe('inTypingOrOverlay', () => {
  it('no element, or a plain row, is not typing', () => {
    assert.equal(inTypingOrOverlay(null), false)
    assert.equal(inTypingOrOverlay(row), false)
  })
})

describe('shortcutItem / offeredItems: the menu decides', () => {
  it('spec 155 C26 (B8): N is in MSG_SHORTCUTS; Shift + N runs Add to note, only while the menu offers it', () => {
    assert.deepEqual(MSG_SHORTCUTS.find((s) => s.key === 'N'), { key: 'N', items: ['add-to-note'], labelKey: 'feed.msg_menu.add_to_note' })
    assert.equal(shortcutItem('N', offeredItems({ note: true })), 'add-to-note')
    assert.equal(shortcutHint('add-to-note'), '⇧N')
    assert.equal(shortcutItem('N', offeredItems({})), '', 'CONTROL: notes off, the key does nothing')
    assert.deepEqual(shortcutFor({ key: 'N', shiftKey: true }), { type: 'action', key: 'N' })
  })
  it('a key runs its item only when the message offers it', () => {
    assert.equal(shortcutItem('E', new Set(['open', 'copy'])), '')
    assert.equal(shortcutItem('E', new Set(['open', 'edit'])), 'edit')
    assert.equal(shortcutItem('A', ['archive']), 'archive')
    assert.equal(shortcutItem('Q', ['archive']), '')
  })

  it('Shift + R opens the menu: it names no item, so Reply keeps no key', () => {
    const row = MSG_SHORTCUTS.find((s) => s.key === 'R')
    assert.equal(row.labelKey, 'feed.shortcuts.open_menu')
    assert.deepEqual([...row.items], [])
    assert.equal(shortcutItem('R', offeredItems({ editable: true })), '')
    assert.equal(shortcutHint('reply'), '')
  })

  it('Move or merge takes whichever picker the message offers; Delete the topic\'s first', () => {
    assert.equal(shortcutItem('M', new Set(['move-topic'])), 'move-topic')
    assert.equal(shortcutItem('M', new Set(['merge-topic', 'move-channel'])), 'move-channel')
    assert.equal(shortcutItem('D', new Set(['delete', 'delete-topic'])), 'delete-topic')
    assert.equal(shortcutItem('D', new Set(['delete'])), 'delete')
  })

  it('the offer is the desktop menu and the phone sheet together, never a locked entry', () => {
    const own = offeredItems({ editable: true })
    for (const id of ['open', 'copy', 'edit', 'delete', 'reply', 'copy-text']) assert.ok(own.has(id), id)
    assert.equal(own.has('kind'), false)
    assert.ok(offeredItems({ kind: true }).has('kind'))
    assert.ok(offeredItems({ hide: true }).has('hide-flow'))
    assert.equal(offeredItems({}).has('edit'), false)
    const locked = offeredItems({ locks: { archive: 'x', delete: 'y' } })
    assert.equal(locked.has('archive'), false)
    assert.equal(locked.has('delete-topic'), false)
  })
})

/* SPL-6590 (HUM-10 t1 127f600b, msg 9eaac5cd): Shift + L opens Discussion
   loops… on a topic card, Shift + C copies the link, Copy text has no key */
describe('Shift + L is Discussion loops, Shift + C is Copy link (SPL-6590)', () => {
  it('Shift + L runs topic-loops on a topic card the menu offers it for, nothing elsewhere', () => {
    assert.equal(shortcutItem('L', offeredItems({ loops: true })), 'topic-loops')
    assert.equal(shortcutItem('L', offeredItems({ editable: true })), '', 'a reply offers no loops')
    assert.equal(shortcutItem('L', offeredItems({ loops: false, locks: { loops: 'feed.msg_menu.why.loops_admins' } })), '',
      'locked: the menu shows it disabled, the key does nothing')
  })

  it('Shift + C runs Copy link; Copy text keeps its phone-sheet item and has no key', () => {
    const offered = offeredItems({ editable: true })
    assert.ok(offered.has('copy-text'), 'still on the phone sheet')
    assert.equal(shortcutItem('C', offered), 'copy')
    assert.equal(MSG_SHORTCUTS.some((s) => s.items.includes('copy-text')), false)
  })

  it('no key is used twice in the message, issue or Flow maps; issue and Flow copy the link with C', () => {
    const keys = MSG_SHORTCUTS.map((s) => s.key)
    assert.equal(new Set(keys).size, keys.length, keys.join(''))
    const ik = ISSUE_SHORTCUTS.map((s) => s.key)
    assert.equal(new Set(ik).size, ik.length, ik.join(''))
    assert.equal(ISSUE_SHORTCUTS.find((s) => s.item === 'copy').key, 'C')
    assert.equal(FLOW_LINE_ACTIONS.find((a) => a.id === 'copy').key, 'C')
    assert.equal(FLOW_LINE_ACTIONS.find((a) => a.id === 'copy-text').key, '')
  })
})

/* SPL-7655 (HUM-10 t1 1d86cdd8, msg 0e42a9f1; spec 186 7.1.9): Shift + F runs
   Free up resources on a live topic card the viewer may archive, nothing else */
describe('Shift + F is Free up resources (SPL-7655)', () => {
  it('Shift + F runs topic-free on a live allowed topic card, nothing when locked, paused or on a reply', () => {
    assert.deepEqual(shortcutFor(shift('F')), { type: 'action', key: 'F' })
    assert.equal(shortcutItem('F', offeredItems({ pause: { paused: false, allowed: true } })), 'topic-free')
    assert.equal(shortcutItem('F', offeredItems({ pause: { paused: false, allowed: false } })), '',
      'locked: the menu shows it disabled, the key does nothing')
    assert.equal(shortcutItem('F', offeredItems({ pause: { paused: true, allowed: true } })), '',
      'paused: the menu hides Free up resources while paused, the key does nothing')
    assert.equal(shortcutItem('F', offeredItems({ editable: true })), '', 'a reply card has no pause flag')
    assert.equal(shortcutItem('F', offeredItems({})), '')
  })

  it('the menu hint is ⇧F on topic-free only; Close lanes, Close and Discard keep no key', () => {
    assert.equal(shortcutHint('topic-free'), '⇧F')
    assert.equal(shortcutHint('topic-close-lanes'), '')
    assert.equal(shortcutHint('topic-close'), '')
    assert.equal(shortcutHint('topic-discard'), '')
  })

  it('follows the typing, overlay, phone, setting and modifier guards; Issue and Flow do not map F', () => {
    assert.equal(shortcutFor(shift('F'), { enabled: false }), null)
    assert.equal(shortcutFor(shift('F'), { phone: true }), null)
    assert.equal(shortcutFor(shift('F'), { overlayOpen: true }), null)
    assert.equal(shortcutFor(shift('F', { target: el('textarea') })), null)
    assert.equal(shortcutFor(shift('F', { ctrlKey: true })), null)
    assert.equal(shortcutFor(key('f')), null, 'plain f is no shortcut')
    assert.equal(issueShortcutFor(shift('F')), null)
    assert.equal(flowShortcutFor(shift('F')), null)
  })
})

describe('hints, the setting, the catalogue', () => {
  it('a menu item shows ⇧ + its letter, an item with no key shows nothing', () => {
    assert.equal(shortcutHint('hide-flow'), '⇧H')
    assert.equal(shortcutHint('copy'), '⇧C')
    assert.equal(shortcutHint('topic-loops'), '⇧L')
    assert.equal(shortcutHint('copy-text'), '')
    assert.equal(shortcutHint('delete-topic'), '⇧D')
    assert.equal(shortcutHint('merge-topic'), '⇧M')
    assert.equal(shortcutHint('merge-prev'), '')
  })

  it('only a literal false turns them off (never picked = on)', () => {
    assert.equal(shortcutsOn(undefined), true)
    assert.equal(shortcutsOn(null), true)
    assert.equal(shortcutsOn(true), true)
    assert.equal(shortcutsOn(false), false)
  })

  it('every key is one letter, used once', () => {
    const keys = MSG_SHORTCUTS.map((s) => s.key)
    assert.equal(new Set(keys).size, keys.length)
    for (const k of keys) assert.match(k, /^[A-Z]$/)
  })

  it('every label is in every locale', () => {
    const dir = join(WUI, 'i18n/locales')
    const labels = [...MSG_SHORTCUTS, ...NAV_SHORTCUTS, ...ISSUE_PAGE_SHORTCUTS].map((s) => s.labelKey)
      .concat(['feed.shortcuts.title', 'settings.keyboard_shortcuts.label', 'settings.keyboard_shortcuts.hint'])
    for (const f of readdirSync(dir).filter((n) => n.endsWith('.json'))) {
      const cat = JSON.parse(readFileSync(join(dir, f), 'utf8'))
      for (const k of labels) {
        const v = k.split('.').reduce((o, p) => (o && typeof o === 'object' ? o[p] : undefined), cat)
        assert.equal(typeof v, 'string', `${f}: ${k}`)
      }
    }
  })
})

/* SPL-9179 (HUM-10 t1 0ee43db4, msg fa4c4092; spec 081 FR-019) */
describe('Shift + I is Re-incarnate discussion (SPL-9179)', () => {
  const T = '0ee43db4-fad2-4ac1-8187-b38224803029'
  const opener = { msg_id: T, task_id: T, is_parent: 1, from: 'HUM-1', from_box: 'box-wui', body: 'x' }

  it('runs ai-reincarnate only on a card that says it is offered', () => {
    assert.deepEqual(shortcutFor(shift('I')), { type: 'action', key: 'I' })
    assert.equal(shortcutItem('I', offeredItems({ reincarnate: true })), 'ai-reincarnate')
    assert.equal(shortcutItem('I', offeredItems({ reincarnate: false, editable: true })), '')
    assert.equal(shortcutItem('I', offeredItems({})), '')
    assert.equal(shortcutHint('ai-reincarnate'), '⇧I')
    assert.equal(shortcutHint('ai-debate'), '')
  })

  it('canReincarnate is the card menu\'s own rule (msg-ai-actions.mjs aiMenuItems)', () => {
    const table = [
      [opener, true],
      [{ ...opener, from: 'c-004' }, true],
      [{ ...opener, is_parent: '1' }, true],
      [{ ...opener, task_id: '', parent_task_id: T }, true],
      [{ ...opener, is_parent: 0 }, false],
      [{ ...opener, is_parent: undefined }, false],
      [{ ...opener, pending: true }, false],
      [{ ...opener, msg_id: '' }, false],
      [{ ...opener, task_id: '' }, false],
      [{ ...opener, from: '' }, false],
      [null, false], ['x', false],
    ]
    for (const [m, want] of table) {
      assert.equal(canReincarnate(m), want, JSON.stringify(m))
      assert.equal(aiMenuItems(m).some((it) => it.id === 'ai-reincarnate'), want, `menu: ${JSON.stringify(m)}`)
    }
  })

  it('follows the typing, overlay, phone, setting and modifier guards; Issue and Flow do not map I', () => {
    assert.equal(shortcutFor(shift('I'), { enabled: false }), null)
    assert.equal(shortcutFor(shift('I'), { phone: true }), null)
    assert.equal(shortcutFor(shift('I'), { overlayOpen: true }), null)
    assert.equal(shortcutFor(shift('I', { target: el('textarea') })), null)
    assert.equal(shortcutFor(shift('I', { ctrlKey: true })), null, 'Ctrl + Shift + I stays the browser\'s')
    assert.equal(shortcutFor(shift('I', { repeat: true })), null, 'a held key posts once')
    assert.equal(shortcutFor(key('i')), null, 'plain i is no shortcut')
    assert.equal(issueShortcutFor(shift('I')), null)
    assert.equal(flowShortcutFor(shift('I')), null)
  })
})

/** The help section, from the "## 7" heading up to the next heading or the version footer. */
/* the section's text as the reader gets it: a qto export's stamp and heading anchors dropped, as the served copy does */
function helpSection(raw) {
  const md = dropQtoStamp(raw)
  const at = md.indexOf('## 7. Message shortcuts')
  if (at < 0) return ''
  const rest = md.slice(at)
  const cut = rest.slice(1).search(/\n(?:## |<!-- version:)/)
  return (cut < 0 ? rest : rest.slice(0, cut + 1)).replace(/\s+$/, '')
}

describe('help page: the Message shortcuts section is this map', () => {
  const en = JSON.parse(readFileSync(join(WUI, 'i18n/locales/en.json'), 'utf8'))
  const label = (key) => key.split('.').reduce((o, p) => (o && typeof o === 'object' ? o[p] : undefined), en)
  const want = messageShortcutsSection(label)

  it('doc/help and the served copy both equal messageShortcutsSection', () => {
    for (const rel of ['../csi-spl-doc/doc/help/keyboard-shortcuts.md', 'src/public/help-md/keyboard-shortcuts.md']) {
      const md = readFileSync(join(WUI, rel), 'utf8')
      assert.equal(helpSection(md), want, rel)
    }
  })

  it('a section that drops a key no longer matches, and every Shift + letter is one map key', () => {
    const keys = [...want.matchAll(/Shift \+ ([A-Z])/g)].map((m) => m[1])
    assert.deepEqual(keys, MSG_SHORTCUTS.map((s) => s.key))
    const dropped = want.replace(/\| \*\*`Shift \+ H`\*\*[^\n]*\n/, '')
    assert.notEqual(dropped, want)
    assert.equal(helpSection('## 6. Earlier\n\n' + dropped + '\n\n<!-- version: x -->'), dropped)
  })

  it('a qto export (spec 138: an anchor line before each heading) still matches (SPL-2546)', () => {
    const md = readFileSync(join(WUI, '../csi-spl-doc/doc/help/keyboard-shortcuts.md'), 'utf8').replace(/^<a id="ws-doc-[^"]+"><\/a>\n/gm, '')
    let n = 0
    const anchored = md.replace(/^(?=#{1,6} )/gm, () => `<a id="ws-doc-${(++n).toString(16).padStart(8, '0')}"></a>\n`)
    assert.ok(n > 8 && anchored.includes('></a>\n## 8. '), 'CONTROL: the section after 7 carries an anchor')
    assert.equal(helpSection(anchored), want)
  })
})


/* SPL-10438 (spec 081 FR-011): the Shift + ? window names every key that works */
describe('every key of the help page has a row in the window\'s map (SPL-10438)', () => {
  /* on the help page alone; the mouse: */
  const NOT_LISTED = ['Double-Click', 'Right-Click', 'Ctrl+click', /* the browser's: */ 'Tab', '⇧Tab',
    /* typed text: */ '@', 'in:', '```', /* the tag field's: */ ',']
  const CAP = { Escape: 'Esc', ArrowUp: '↑', ArrowDown: '↓', ArrowLeft: '←', ArrowRight: '→', Cmd: 'Ctrl', Shift: '⇧' }
  const norm = (k) => {
    const caps = k.trim().split(/ \+ /).map((x) => CAP[x] || x)
    return caps.length > 1 && caps[0] !== '⇧' ? caps.join('+') : caps.join('')
  }
  /** the keys a help page's tables name: the code spans of each row's first cell */
  function helpKeys(md) {
    const out = new Set()
    for (const row of md.matchAll(/^\| (\*\*.*?) \| /gm)) {
      for (const m of row[1].matchAll(/(?<!`)(`+)(?!`) ?(.+?) ?(?<!`)\1(?!`)/g)) for (const k of m[2].split(' / ')) out.add(norm(k))
    }
    return out
  }
  /** the keys the window draws */
  function shown(nav = NAV_SHORTCUTS) {
    const out = new Set([...MSG_SHORTCUTS, ...ISSUE_SHORTCUTS, ...FLOW_SHORTCUTS].map((s) => '⇧' + s.key))
    for (const { keys } of [...nav, ...ISSUE_PAGE_SHORTCUTS]) {
      if (keys[0] === 'Ctrl' || keys[0] === '⇧') out.add(keys.join(keys[0] === 'Ctrl' ? '+' : ''))
      else for (const k of keys) out.add(k)
    }
    return out
  }
  const page = readFileSync(join(WUI, 'src/public/help-md/keyboard-shortcuts.md'), 'utf8')
  const missing = (map) => [...helpKeys(page)].filter((k) => !map.has(k) && !NOT_LISTED.includes(k))

  it('no key of the page is missing, and no exception is stale', () => {
    const named = helpKeys(page)
    for (const k of ['Ctrl+K', '/', 'Esc', '⇧W', '⇧A', 'j', 'Home', 'Space', 'Ctrl+Enter', '```']) assert.ok(named.has(k), `CONTROL: the page names ${k}`)
    assert.deepEqual(missing(shown()), [])
    for (const k of NOT_LISTED) assert.ok(named.has(k) && !shown().has(k), `stale exception ${k}`)
  })

  it('CONTROL: a map without the Ctrl + K row is caught', () => {
    assert.deepEqual(missing(shown(NAV_SHORTCUTS.filter((s) => !s.keys.includes('K')))), ['Ctrl+K'])
  })

  it('F6 and the Issues page\'s plain letters are listed, each label once per list', () => {
    assert.ok(shown().has('F6') && shown().has('⇧F6'))
    const src = readFileSync(join(WUI, 'src/composables/useIssueKeys.ts'), 'utf8')
    const pickers = /\(\{ (s: 'status'[^}]*) \} as Record/.exec(src)[1].match(/\b[a-z](?=:)/g)
    const keys = ISSUE_PAGE_SHORTCUTS.flatMap((s) => s.keys)
    for (const k of [...pickers, 'c', 'e', 'x', 'j', 'k', '/', 'Enter']) assert.ok(keys.includes(k), k)
    for (const list of [NAV_SHORTCUTS, ISSUE_PAGE_SHORTCUTS]) assert.equal(new Set(list.map((s) => s.labelKey)).size, list.length)
  })

  it('a Mac shows Cmd for Ctrl; every other key and platform is as written', () => {
    assert.equal(keyCap('Ctrl', 'MacIntel'), '⌘')
    for (const p of ['Win32', 'Linux x86_64', '', undefined]) assert.equal(keyCap('Ctrl', p), 'Ctrl')
    assert.equal(keyCap('K', 'MacIntel'), 'K')
  })
})

describe('Topics view gone (t1 e4bfddb1): no topic-row keys', () => {
  it('Shift + A is the selected message\'s Archive only', () => {
    assert.equal(shortcutItem('A', offeredItems({ topicArchive: true })), 'archive')
    const md = messageShortcutsSection(() => 'x')
    assert.doesNotMatch(md, /Topics view|Focused topic/)
    assert.equal([...md.matchAll(/Shift \+ A`/g)].length, 1, 'CONTROL: the message row stays')
  })
  it('a role the menu locks Archive for gets nothing', () => {
    const locked = offeredItems({ topicArchive: false, locks: { archive: 'feed.msg_menu.why.archive_admins' } })
    assert.equal(shortcutItem('A', locked), '')
  })
})

describe('Shift + B / Shift + U: reply to its topic\'s first message and back (t1 29c3b055)', () => {
  /* a topic pane: the opener, two replies, newest first as the pane draws them */
  const P = { id: 'p', task: 't', opener: true, ts: '2026-10-07T10:00:00Z' }
  const R1 = { id: 'r1', task: 't', opener: false, ts: '2026-10-07T10:01:00Z' }
  const R2 = { id: 'r2', task: 't', opener: false, ts: '2026-10-07T10:02:00Z' }
  const pane = [R2, R1, P]

  it('both keys resolve, name no menu item, and are labelled', () => {
    assert.deepEqual(shortcutFor(shift('U')), { type: 'action', key: 'U' })
    assert.deepEqual(shortcutFor(shift('B')), { type: 'action', key: 'B' })
    assert.equal(MSG_SHORTCUTS.find((s) => s.key === 'B').labelKey, 'feed.shortcuts.to_parent')
    assert.equal(MSG_SHORTCUTS.find((s) => s.key === 'U').labelKey, 'feed.shortcuts.back_to_reply')
    assert.equal(shortcutItem('U', offeredItems({ editable: true })), '')
    assert.equal(shortcutItem('B', offeredItems({ editable: true })), '')
    assert.equal(shortcutFor(shift('U'), { enabled: false }), null)
    assert.equal(shortcutFor(shift('B'), { phone: true }), null)
  })

  it('U from a reply selects the opener held in the same feed', () => {
    assert.deepEqual(parentJump(pane, 'r1'), { parent: 'p', held: true })
    assert.deepEqual(parentJump(pane, 'r2', 'zzz'), { parent: 'p', held: true })
  })

  it('U on the opener, on a message with no topic, or an unknown row: nothing', () => {
    assert.equal(parentJump(pane, 'p'), null)
    assert.equal(parentJump([{ id: 'x', task: '', opener: true }], 'x', 'y'), null)
    assert.equal(parentJump(pane, 'nope'), null)
    /* a channel feed holds topic roots only: each is its own opener */
    assert.equal(parentJump([P, { id: 'q', task: 'u', opener: true }], 'q'), null)
  })

  it('U with the opener paged out names the fallback, read in like a link', () => {
    assert.deepEqual(parentJump([R2, R1], 'r1', 'p'), { parent: 'p', held: false })
    assert.equal(parentJump([R2, R1], 'r1', ''), null)
    assert.equal(parentJump([R2, R1], 'r1', 'r1'), null)
  })

  it('the earliest level-1 row is the opener, not a later is_parent 1 line', () => {
    const late = { id: 'l', task: 't', opener: true, ts: '2026-10-07T10:03:00Z' }
    assert.deepEqual(parentJump([late, R1, P], 'l'), { parent: 'p', held: true })
  })

  it('B from the opener returns to the reply U left, else the latest reply', () => {
    assert.equal(backJump(pane, 'p', { parent: 'p', reply: 'r1' }), 'r1')
    assert.equal(backJump(pane, 'p', null), 'r2')
    assert.equal(backJump(pane, 'p', { parent: 'other', reply: 'r1' }), 'r2')
  })

  it('B on a reply, or an opener with no reply: nothing', () => {
    assert.equal(backJump(pane, 'r1', { parent: 'p', reply: 'r1' }), '')
    assert.equal(backJump([P], 'p'), '')
    assert.equal(backJump(pane, 'nope'), '')
  })
})

describe('Shift + B / Shift + U: the 2nd panel, the centre list (t1 29c3b055, owner "yes , do it that way")', () => {
  const P = { id: 't', task: 't', opener: true, ts: '2026-10-07T10:00:00Z' }
  const R1 = { id: 'r1', task: 't', opener: false, ts: '2026-10-07T10:01:00Z' }
  const R2 = { id: 'r2', task: 't', opener: false, ts: '2026-10-07T10:02:00Z' }
  const pane = [P, R1, R2]

  it('U from a reply names the topic\'s card in the channel / DM list', () => {
    const list = [{ key: 'other', task: 'other' }, { key: 't', task: 't' }]
    assert.equal(listRowFor(list, 't'), 't')
  })

  it('a card whose own id is the topic wins over one of the same task (a #lobby message topic)', () => {
    const lobby = [{ key: 'm1', task: 'lobby' }, { key: 'm2', task: 'lobby' }]
    assert.equal(listRowFor(lobby, 'm2'), 'm2')
    assert.equal(listRowFor(lobby, 'lobby'), 'm1')
  })

  it('the topic view\'s topic rows (key = task id) are matched too', () => {
    assert.equal(listRowFor([{ key: 'a', task: 'a' }, { key: 't', task: 't' }], 't'), 't')
  })

  it('no row in the list, or no topic: nothing (the caller stays in the same feed)', () => {
    assert.equal(listRowFor([{ key: 'a', task: 'a' }], 't'), '')
    assert.equal(listRowFor([{ key: 'a', task: 'a' }], ''), '')
    assert.equal(listRowFor(null, 't'), '')
  })

  it('B from the list row goes back to the reply U left, while the pane holds it', () => {
    assert.equal(replyBack(pane, 't', { topic: 't', reply: 'r1' }), 'r1')
    assert.equal(replyBack([P, R2], 't', { topic: 't', reply: 'r1' }), 'r2')
  })

  it('B with no memo, or a memo of another topic: the topic\'s latest reply', () => {
    assert.equal(replyBack(pane, 't', null), 'r2')
    assert.equal(replyBack(pane, 't', { topic: 'x', reply: 'r1' }), 'r2')
  })

  it('B: never the opener, nothing for a topic with no reply or not in the pane', () => {
    assert.equal(replyBack([P], 't'), '')
    assert.equal(replyBack(pane, 'x'), '')
    assert.equal(replyBack(pane, ''), '')
  })
})

describe('issue rows take the message keys (HUM-10 t1 aedca86a, d8f61702)', () => {
  const en = JSON.parse(readFileSync(join(WUI, 'i18n/locales/en.json'), 'utf8'))
  const label = (k) => k.split('.').reduce((o, p) => (o && typeof o === 'object' ? o[p] : undefined), en)

  it('Shift + A is Archive, and every issue key is the message key of the same action', () => {
    assert.equal(issueShortcutItem('A', ['archive', 'delete']), 'archive')
    const msg = new Map(MSG_SHORTCUTS.map((s) => [s.key, s.items]))
    const same = { edit: 'edit', archive: 'archive', open: 'open', copy: 'copy', kind: 'kind', parent: 'parent', delete: 'delete', move: 'move-channel' }
    for (const s of ISSUE_SHORTCUTS) {
      assert.ok(msg.has(s.key), `Shift + ${s.key} is a message key too`)
      if (s.item) assert.ok(msg.get(s.key).includes(same[s.item]), `Shift + ${s.key}: ${s.item}`)
    }
  })

  it('a key runs only an item the row\'s menu offers (an epic offers no Move)', () => {
    assert.equal(issueShortcutItem('M', ['open', 'archive', 'delete']), '')
    assert.equal(issueShortcutItem('R', ['open']), '', 'Shift + R opens the menu, it runs no item')
    assert.equal(issueShortcutItem('Z', ['open']), '')
  })

  it('the matcher keeps the message guards; Shift + K stays KindKeyHost\'s; Shift + H has no issue action', () => {
    assert.deepEqual(issueShortcutFor(shift('A')), { type: 'action', key: 'A' })
    assert.deepEqual(issueShortcutFor(key('?')), { type: 'help' })
    assert.equal(issueShortcutFor(key('a')), null, 'plain a is the sheet\'s assignee picker')
    assert.equal(issueShortcutFor(shift('K')), null)
    assert.equal(issueShortcutFor(shift('H')), null)
    assert.equal(issueShortcutFor(shift('A', { ctrlKey: true })), null)
    assert.equal(issueShortcutFor(shift('A'), { phone: true }), null)
    assert.equal(issueShortcutFor(shift('A'), { enabled: false }), null)
    assert.equal(issueShortcutFor(shift('A', { target: el('input') })), null)
  })

  it('the menu hints are the keys', () => {
    assert.equal(issueShortcutHint('archive'), '⇧A')
    assert.equal(issueShortcutHint('status'), '')
    for (const s of ISSUE_SHORTCUTS) assert.equal(typeof label(s.labelKey), 'string', s.labelKey)
  })

  it('doc/help and the served copy both carry issueShortcutsSection', () => {
    const want = issueShortcutsSection(label)
    for (const rel of ['../csi-spl-doc/doc/help/keyboard-shortcuts.md', 'src/public/help-md/keyboard-shortcuts.md']) {
      assert.ok(readFileSync(join(WUI, rel), 'utf8').includes(want + '\n'), rel)
    }
    assert.notEqual(issueShortcutsSection(() => 'x'), want, 'CONTROL: other labels do not match')
  })
})

describe('Flow lines take the message keys (spec 130, owner t1 1cde1dd4 f9300a98)', () => {
  const en = JSON.parse(readFileSync(join(WUI, 'i18n/locales/en.json'), 'utf8'))
  const label = (k) => k.split('.').reduce((o, p) => (o && typeof o === 'object' ? o[p] : undefined), en)

  it('every Flow key is a message key of the same meaning', () => {
    const msg = new Map(MSG_SHORTCUTS.map((s) => [s.key, s.items]))
    /* SPL-6781: Shift + O opens the line in its place, the message's Open */
    const same = { place: 'open', open: 'open', release: 'open', copy: 'copy', 'copy-text': 'copy-text' }
    for (const a of FLOW_LINE_ACTIONS.filter((x) => x.key)) {
      assert.ok(msg.has(a.key), `Shift + ${a.key} is a message key too`)
      assert.ok(msg.get(a.key).includes(same[a.id]), `Shift + ${a.key}: ${a.id}`)
    }
    for (const s of FLOW_SHORTCUTS) assert.ok(msg.has(s.key), s.key)
  })

  it('Shift + O opens what the line points to; a key runs only an offered action', () => {
    /* SPL-6781 (owner t1 4e4dc104 msg 22c8a872): on a topic line it is Open in channels view */
    assert.equal(flowShortcutItem('O', ['place', 'open', 'issue', 'copy']), 'place')
    assert.equal(flowShortcutItem('O', ['open', 'issue', 'copy']), '', 'CONTROL: Open discussion has no key now')
    assert.equal(flowShortcutItem('O', ['release', 'copy']), 'release')
    assert.equal(flowShortcutItem('C', ['open', 'copy']), 'copy')
    assert.equal(flowShortcutItem('C', ['open']), '')
    assert.equal(flowShortcutItem('L', ['open', 'copy', 'copy-text']), '', 'SPL-6590: L is no Flow key, Copy text has none')
    assert.equal(flowShortcutItem('R', ['open']), '', 'Shift + R opens the menu, it runs no action')
    assert.equal(flowShortcutItem('A', ['open']), '', 'no archive on a folded line')
  })

  it('the matcher keeps the message guards; Shift + K stays KindKeyHost\'s; A / D / E do nothing', () => {
    assert.deepEqual(flowShortcutFor(shift('O')), { type: 'action', key: 'O' })
    assert.deepEqual(flowShortcutFor(shift('R')), { type: 'action', key: 'R' })
    assert.deepEqual(flowShortcutFor(key('?')), { type: 'help' })
    for (const k of ['K', 'A', 'D', 'E', 'H', 'M']) assert.equal(flowShortcutFor(shift(k)), null, k)
    assert.equal(flowShortcutFor(key('o')), null)
    assert.equal(flowShortcutFor(shift('O', { ctrlKey: true })), null)
    assert.equal(flowShortcutFor(shift('O'), { phone: true }), null)
    assert.equal(flowShortcutFor(shift('O'), { enabled: false }), null)
    assert.equal(flowShortcutFor(shift('O', { target: el('input') })), null)
    /* the Flow list is a listbox itself: its own keydown is not an open dropdown's */
    const list = { getAttribute: (a) => (a === 'role' ? 'listbox' : null), closest: (sel) => (sel.includes('[role="listbox"]') ? list : null), parentElement: row }
    assert.deepEqual(flowShortcutFor(shift('O', { target: list })), { type: 'action', key: 'O' })
    assert.equal(shortcutFor(shift('O', { target: list })), null, 'CONTROL: the message matcher reads it as an overlay')
  })

  it('the menu hints are the keys; every label exists', () => {
    assert.equal(flowShortcutHint('copy'), '⇧C')
    assert.equal(flowShortcutHint('copy-text'), '')
    assert.equal(flowShortcutHint('issue'), '')
    assert.equal(flowShortcutHint('place'), '⇧O')
    assert.equal(flowShortcutHint('open'), '')
    for (const a of FLOW_LINE_ACTIONS) assert.equal(typeof label(a.labelKey), 'string', a.labelKey)
    for (const s of FLOW_SHORTCUTS) assert.equal(typeof label(s.labelKey), 'string', s.labelKey)
  })

  it('doc/help and the served copy both carry flowShortcutsSection', () => {
    const want = flowShortcutsSection(label)
    for (const rel of ['../csi-spl-doc/doc/help/keyboard-shortcuts.md', 'src/public/help-md/keyboard-shortcuts.md']) {
      assert.ok(readFileSync(join(WUI, rel), 'utf8').includes(want + '\n'), rel)
    }
    assert.notEqual(flowShortcutsSection(() => 'x'), want, 'CONTROL: other labels do not match')
  })
})

describe('help table cells escape the backslash before the pipe (CodeQL js/incomplete-sanitization, security round 1 row 9)', () => {
  // a label "a\|b" must stay one cell: "a\\\|b" (backslash escaped, then the pipe),
  // never "a\\|b", which markdown reads as a literal backslash and a cell split
  const hostile = () => 'a\\|b'
  const cell = 'a\\\\\\|b'
  const rowOf = (md) => md.split('\n').filter((l) => l.startsWith('| **`Shift')).pop()
  it('mdCell escapes \\ then |', () => {
    assert.equal(mdCell('a\\|b'), cell)
    assert.equal(mdCell('x\\'), 'x\\\\')
    assert.equal(mdCell(null), '')
  })
  it('messageShortcutsSection', () => {
    assert.ok(rowOf(messageShortcutsSection(hostile)).endsWith(`| ${cell} |`))
  })
  it('issueShortcutsSection', () => {
    assert.ok(rowOf(issueShortcutsSection(hostile)).endsWith(`| ${cell} |`))
  })
  it('flowShortcutsSection', () => {
    assert.ok(rowOf(flowShortcutsSection(hostile)).endsWith(`| ${cell} |`))
  })
})

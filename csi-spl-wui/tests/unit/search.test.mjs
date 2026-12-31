// 022 top-bar global search — pure helpers (src/utils/search.mjs).
// Run: node tests/unit/search.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import {
  SEARCH_OPERATORS,
  applyCompletion,
  completeOperators,
  omniboxMode,
  omniboxTextLeavingSearch,
  operatorTokenAt,
  searchApiQuery,
  searchPath,
  searchQueryOf,
  channelLookupOf,
  channelNamedIn,
  noteTitleOf,
  pageNoteLink,
  NOTE_TITLE_MAX,
  ensureSearchOperators,
  OP_PICKER_CAP,
  operatorHelpRows,
  shouldLoadOperators,
} from '../../src/utils/search.mjs'
import {
  SEARCH_GROUPS,
  clientSearch,
  flattenGroups,
  highlightSegments,
  mergeSearchPage,
  mockSearch,
  moveIndex,
  normalizeOperators,
  normalizeSearchResponse,
  hitLang,
  originalHref,
  rowAt,
  searchRowMenuItems,
  searchTarget,
} from '../../src/utils/search-results.mjs'
import { readFileSync, readdirSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { messageComposerSrc } from './lib/message-composer-src.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const read = (rel) => readFileSync(join(WUI, rel), 'utf8')

describe('omnibox mode switch', () => {
  it('/search and /s switch to search, with or without a query', () => {
    for (const s of ['/search', '/search ', '/search from:EZB-1 is:task', '/s foo', '/SEARCH x', '/search\nx', '/search:test', '/s:foo', '/SEARCH:x']) {
      assert.equal(omniboxMode(s), 'search', s)
    }
  })
  it('CONTROL: everything else sends', () => {
    for (const s of ['', 'hello', ' /search x', '/searching', '/sx', 'use /search later', '@CLE-07 /search', '```\n/search\n```']) {
      assert.equal(omniboxMode(s), 'send', s)
    }
  })
  it('the query is the rest of the line, verbatim (grammar stays the hub\'s)', () => {
    assert.equal(searchQueryOf('/search from:EZB-1 is:task'), 'from:EZB-1 is:task')
    assert.equal(searchQueryOf('/s   "exact  phrase" -foo OR (a b)  '), '"exact  phrase" -foo OR (a b)')
    assert.equal(searchQueryOf('/search'), '')
    assert.equal(searchQueryOf('/search:test'), 'test')
    assert.equal(searchQueryOf('/search:from:EZB-1 is:task'), 'from:EZB-1 is:task')
    assert.equal(searchQueryOf('/search:'), '')
    assert.equal(searchQueryOf('hello'), '')
  })
})

// spec 155 2.5, C28 (B9): `/note <text>` is a third omnibox mode.
describe('C28: /note, /n and /note: are the note mode', () => {
  it('/note buy milk, /n x and /note:x are note; /notes sends', () => {
    assert.equal(omniboxMode('/note buy milk'), 'note')
    assert.equal(omniboxMode('/n x'), 'note')
    assert.equal(omniboxMode('/notes'), 'send')
  })
  it('a space, a colon or the end of the line ends the command, any case', () => {
    for (const s of ['/note', '/note ', '/n', '/note:x', '/n:x', '/NOTE Plan', '/N x', '/note\nx']) {
      assert.equal(omniboxMode(s), 'note', s)
    }
  })
  it('CONTROL: a word that only starts like it, or /note later in the line, sends', () => {
    for (const s of ['/notes', '/nx', '/notebook x', ' /note x', 'a /note x', 'note x', '```\n/note x\n```']) {
      assert.equal(omniboxMode(s), 'send', s)
    }
  })
  it('the title is the rest of the line, trimmed, one line, the first 200 characters', () => {
    assert.equal(noteTitleOf('/note buy milk'), 'buy milk')
    assert.equal(noteTitleOf('/n   x  '), 'x')
    assert.equal(noteTitleOf('/note:Plan'), 'Plan')
    assert.equal(noteTitleOf('/note a\nb'), 'a b')
    assert.equal(noteTitleOf('/note'), '')
    assert.equal(noteTitleOf('/note ' + 'x'.repeat(250)).length, NOTE_TITLE_MAX)
    assert.equal(NOTE_TITLE_MAX, 200)
    assert.equal(noteTitleOf('hello'), '')
  })
  it('a bare /note or /n is no channel lookup (it is the note command)', () => {
    assert.equal(channelLookupOf('/note'), null)
    assert.equal(channelLookupOf('/n'), null)
    assert.equal(channelLookupOf('/notes'), 'notes')
  })
})

// spec 155 2.5 (B9): the object the page shows is the new note's first link.
describe('pageNoteLink: the open topic, issue or calendar entry', () => {
  const T = '0b3c0a6e-1f2d-4c5b-9a8e-7d6c5b4a3f21'
  it('an open topic: /t/<id>, or ?topic=<id> on a feed page, in any locale', () => {
    assert.deepEqual(pageNoteLink('/t/' + T, {}), { kind: 'topic', ref: T })
    assert.deepEqual(pageNoteLink('/fi/t/' + T.toUpperCase(), {}), { kind: 'topic', ref: T })
    assert.deepEqual(pageNoteLink('/channel/lobby', { topic: T }), { kind: 'topic', ref: T })
  })
  it('an open issue: /issues?issue=<KEY>', () => {
    assert.deepEqual(pageNoteLink('/issues', { issue: 'SPL-12' }), { kind: 'issue', ref: 'SPL-12' })
    assert.deepEqual(pageNoteLink('/de/issues', { issue: 'SPL-12' }), { kind: 'issue', ref: 'SPL-12' })
  })
  it('a calendar entry: /calendar?d=<day>&event=<id>', () => {
    assert.deepEqual(pageNoteLink('/calendar', { d: '2026-11-01', event: 'ev-1' }), { kind: 'event', ref: 'ev-1', day: '2026-11-01' })
  })
  it('CONTROL: a page that shows no object, or a bad id, gives no link', () => {
    assert.equal(pageNoteLink('/issues', {}), null)
    assert.equal(pageNoteLink('/issues', { issue: 'not a key' }), null)
    assert.equal(pageNoteLink('/t/not-a-uuid', {}), null)
    assert.equal(pageNoteLink('/calendar', { event: 'ev-1' }), null)
    assert.equal(pageNoteLink('/channel/lobby', {}), null)
    assert.equal(pageNoteLink('/notes', { note: 'x' }), null)
    assert.equal(pageNoteLink('', null), null)
  })
})

// t1 2b15a748: `lobby`, `/csi-fina` typed to find a channel were posted.
describe('channelLookupOf: a one-word #name or /name line looks a channel up', () => {
  it('#name is searched as typed, /name without the slash', () => {
    assert.equal(channelLookupOf('#lobby'), '#lobby')
    assert.equal(channelLookupOf('  #csi-fina \n'), '#csi-fina')
    assert.equal(channelLookupOf('/csi-fina'), 'csi-fina')
    assert.equal(channelLookupOf('/lobby'), 'lobby')
    assert.equal(channelLookupOf('#общи'), '#общи')
  })
  it('CONTROL: a message, a command, a path or a bare word is not a lookup', () => {
    for (const s of ['', 'lobby', 'hello #lobby', '#lobby is down', '#', '/', '/search', '/s', '/search lobby',
      '/switch-pane: flow', '/etc/hosts', '#-x', '/csi fina', '```\n#lobby\n```', '@CLE-07']) {
      assert.equal(channelLookupOf(s), null, s)
    }
  })
})

// t1 2b15a748 option A: the bare word was left posting. The same matcher
// now also recognises it when a visible channel has that name.
describe('channelNamedIn: one word that is a visible channel', () => {
  const channels = [
    { channel_id: 'lobby', name: 'lobby' },
    { channel_id: 'csi-fina', name: 'CSI-Fina' },
  ]
  it('bare, # and / match case-insensitively and keep the visible name', () => {
    assert.deepEqual(channelNamedIn('lobby', channels), { name: 'lobby', id: 'lobby' })
    assert.deepEqual(channelNamedIn('  Lobby \n', channels), { name: 'lobby', id: 'lobby' })
    assert.deepEqual(channelNamedIn('#lobby', channels), { name: 'lobby', id: 'lobby' })
    assert.deepEqual(channelNamedIn('/LOBBY', channels), { name: 'lobby', id: 'lobby' })
    assert.deepEqual(channelNamedIn('csi-fina', channels), { name: 'CSI-Fina', id: 'csi-fina' })
    assert.deepEqual(channelNamedIn('#CSI-Fina', channels), { name: 'CSI-Fina', id: 'csi-fina' })
  })
  it('an id matches when the visible name differs', () => {
    assert.deepEqual(channelNamedIn('csi-fina', [{ channel_id: 'csi-fina', name: 'Finance' }]), { name: 'Finance', id: 'csi-fina' })
  })
  it('CONTROL: a sentence, an unknown word, a command or a non-name is not a channel', () => {
    for (const s of ['', 'hello world', 'nosuchchannel', 'hello #lobby', '/search', '/search lobby', '/s', '#', '/', '```', '/etc/hosts']) {
      assert.equal(channelNamedIn(s, channels), null, s)
    }
    assert.equal(channelNamedIn('lobby', []), null)
    assert.equal(channelNamedIn('lobby', null), null)
  })
})

// SPL-13: a search line left in the Omnibox kept search mode on every page,
// and search mode renders no Attach and no Send.
describe('leaving the search', () => {
  it('a search line is cleared', () => {
    for (const s of ['/search hello', '/s foo', '/search:x', '/search']) assert.equal(omniboxTextLeavingSearch(s), '', s)
  })
  it('CONTROL: a send draft is kept verbatim', () => {
    for (const s of ['', 'hello', '@CLE-07 /search x', '```\n/search\n```']) assert.equal(omniboxTextLeavingSearch(s), s, s)
  })
  it('the top bar calls it when the search panel closes (SPL-6675)', () => {
    assert.match(read('src/components/TopBar.vue'), /watch\(\(\) => search\.panelOpen, \(now, was\) => \{ if \(was && !now\) composer\.value\?\.leaveSearch\(\) \}/)
    assert.match(messageComposerSrc(), /defineExpose\(\{[^}]*leaveSearch/)
  })
})

describe('query building', () => {
  it('deep link encodes q, empty → help view', () => {
    assert.equal(searchPath('from:EZB-1 is:task'), '/search?q=from%3AEZB-1%20is%3Atask')
    assert.equal(searchPath('  '), '/search')
    assert.equal(searchPath('a&b=c#d'), '/search?q=a%26b%3Dc%23d')
  })
  it('API query carries q raw plus cursor/limit only when set', () => {
    const p = new URLSearchParams(searchApiQuery({ q: 'in:#lobby "x y" -z', cursor: 'c1', limit: 25 }))
    assert.equal(p.get('q'), 'in:#lobby "x y" -z')
    assert.equal(p.get('cursor'), 'c1')
    assert.equal(p.get('limit'), '25')
    const bare = new URLSearchParams(searchApiQuery({ q: 'x' }))
    assert.deepEqual([...bare.keys()], ['q'])
  })
  it('CONTROL: an injection-shaped query is just an encoded string', () => {
    const q = "'; DROP TABLE messages; --"
    assert.equal(new URLSearchParams(searchApiQuery({ q })).get('q'), q)
  })
})

describe('operator autocomplete', () => {
  it('token at caret, only past the /search command', () => {
    assert.deepEqual(operatorTokenAt('/search fr', 10), { token: 'fr', start: 8, end: 10 })
    assert.deepEqual(operatorTokenAt('/search:fr', 10), { token: 'fr', start: 8, end: 10 })
    assert.equal(operatorTokenAt('/search', 7), null)
    assert.equal(operatorTokenAt('hello fr', 8), null)
  })
  it('negation and paren are not part of the token', () => {
    assert.deepEqual(operatorTokenAt('/search -is:', 12), { token: 'is:', start: 9, end: 12 })
    assert.deepEqual(operatorTokenAt('/search (fro', 12), { token: 'fro', start: 9, end: 12 })
  })
  it('the token extends to the right of the caret', () => {
    assert.deepEqual(operatorTokenAt('/search from:x y', 10), { token: 'from:x', start: 8, end: 14 })
  })
  it('CONTROL: nothing to complete inside a quoted phrase', () => {
    assert.equal(operatorTokenAt('/search "fr', 11), null)
    assert.equal(operatorTokenAt('/search "a fr', 13), null)
  })
  it('any part of an operator, example, or value matches', () => {
    assert.deepEqual(completeOperators('f').map((c) => c.insert), ['from:', 'in:file-streams ', 'channel:file-streams ', 'is:feature ', 'is:offline ', 'has:file ', 'type:file ', 'type:file_line ', 'kind:file ', 'kind:file_line ', 'before:', 'after:', 'filename:', 'ext:'])
    assert.deepEqual(completeOperators('task').map((c) => c.insert), ['is:task ', 'topic:'])
    assert.ok(completeOperators('Is').some((c) => c.insert === 'is:'))
  })
  it('closed values after the colon', () => {
    assert.deepEqual(completeOperators('is:r').map((c) => c.insert), ['is:result ', 'is:reject ', 'is:blocker ', 'is:feature ', 'is:alert ', 'is:relay ', 'is:root ', 'is:revoked '])
    // spec 033 T025: the seven new message kinds are is: values (hub grammar.go T022)
    for (const k of ['feature', 'bug', 'alert', 'question', 'idea', 'decision', 'docs']) {
      assert.ok(completeOperators(`is:${k.slice(0, 2)}`).some((c) => c.insert === `is:${k} `), `is:${k}`)
    }
    assert.deepEqual(completeOperators('type:r').map((c) => c.insert), ['type:robot ', 'type:user ', 'type:calendar ', 'type:thread ', 'type:person ', 'type:workspace '])
    assert.deepEqual(completeOperators('type:ten').map((c) => c.insert), ['type:tenant '])
    assert.deepEqual(completeOperators('type:ev').map((c) => c.insert), ['type:event '])
    assert.deepEqual(completeOperators('kind:ten').map((c) => c.insert), ['kind:tenant '])
    assert.deepEqual(completeOperators('channel:').map((c) => c.insert), ['channel:dm ', 'channel:archive ', 'channel:file-streams ', 'channel:contacts '])
    assert.deepEqual(completeOperators('type:top').map((c) => c.insert), ['type:topic '])
    assert.deepEqual(completeOperators('has:c').map((c) => c.insert), ['has:attachment ', 'has:code '])
  })
  it('CONTROL: a finished closed value and an unknown prefix offer nothing', () => {
    assert.deepEqual(completeOperators('is:task'), [])
    assert.deepEqual(completeOperators('to:'), [])
    assert.deepEqual(completeOperators('zz'), [])
    assert.deepEqual(completeOperators(''), [])
  })
  it('from: lists roster ids by contains, and a miss invents nothing', () => {
    const roster = [
      { id: 'CLE-3994', label: 'CLE-3994@box-desk' },
      { id: 'CLE-07', label: 'CLE-07@box-a' },
      { id: 'CLE-07', label: 'CLE-07@box-b' },
      { id: 'HUM-1', label: 'HUM-1@box-wui' },
      { id: 'GRK-03', label: 'GRK-03@box-a' },
      { id: 'AGY-02', label: 'AGY-02@box-b' },
      { id: 'GST-3', label: 'GST-3@box-wui' },
      { id: 'EZB-1', label: 'EZB-1@box-a' },
      { id: 'ALL-0', label: 'ALL-0' },
    ]
    const inserts = (token) => completeOperators(token, SEARCH_OPERATORS, roster).map((c) => c.insert)
    assert.deepEqual(completeOperators('from:'), [])
    assert.deepEqual(inserts('from:'), [
      'from:CLE-3994 ',
      'from:CLE-07 ',
      'from:HUM-1 ',
      'from:GRK-03 ',
      'from:AGY-02 ',
      'from:GST-3 ',
    ])
    assert.deepEqual(inserts('from:cle'), ['from:CLE-3994 ', 'from:CLE-07 '])
    assert.deepEqual(inserts('from:hum-1'), ['from:HUM-1 '])
    assert.deepEqual(inserts('from:3994'), ['from:CLE-3994 '])
    assert.equal(inserts('from:3994').includes('from:CLE-07 '), false)
    assert.deepEqual(inserts('from:desk'), ['from:CLE-3994 '])
    assert.deepEqual(inserts('from:nomatch'), [])
    assert.deepEqual(inserts('from:ezb'), [])
    assert.deepEqual(completeOperators('to:', SEARCH_OPERATORS, roster), [])
    assert.deepEqual(completeOperators('to:hum', SEARCH_OPERATORS, roster), [])
    assert.deepEqual(
      completeOperators('is:r', SEARCH_OPERATORS, roster).map((c) => c.insert),
      ['is:result ', 'is:reject ', 'is:blocker ', 'is:feature ', 'is:alert ', 'is:relay ', 'is:root ', 'is:revoked '],
    )
    assert.deepEqual(
      completeOperators('f', SEARCH_OPERATORS, roster).map((c) => c.insert),
      ['from:', 'in:file-streams ', 'channel:file-streams ', 'is:feature ', 'is:offline ', 'has:file ', 'type:file ', 'type:file_line ', 'kind:file ', 'kind:file_line ', 'before:', 'after:', 'filename:', 'ext:'],
    )
    const many = Array.from({ length: 9 }, (_, n) => ({ id: `CLE-${n + 1}` }))
    const capped = completeOperators('from:', SEARCH_OPERATORS, many)
    assert.equal(capped.length, 8)
    assert.deepEqual(capped.map((c) => c.insert), many.slice(0, 8).map((peer) => `from:${peer.id} `))
    const line = '/search from:3994 is:task'
    const tok = operatorTokenAt(line, '/search from:3994'.length)
    assert.equal(tok.token, 'from:3994')
    const hit = completeOperators(tok.token, SEARCH_OPERATORS, roster)[0]
    assert.equal(hit.label, 'from:CLE-3994')
    assert.deepEqual(applyCompletion(line, tok, hit.insert), {
      text: '/search from:CLE-3994 is:task',
      cursor: '/search from:CLE-3994'.length,
    })
    const endLine = '/s from:3994'
    const endTok = operatorTokenAt(endLine, endLine.length)
    assert.equal(endTok.token, 'from:3994')
    assert.deepEqual(applyCompletion(endLine, endTok, hit.insert), {
      text: '/s from:CLE-3994 ',
      cursor: '/s from:CLE-3994 '.length,
    })
  })
  it('the composer passes the roster into from: completions', () => {
    const src = messageComposerSrc()
    assert.match(src, /completeOperators\(opTok\.value\.token, props\.operators, roster\.peers, tagValues\.value\)/)
    assert.match(src, /data-test="search-syntax-help"/)
    assert.match(src, /OP_PICKER_CAP/)
    assert.match(read('src/components/SearchPanelHelp.vue'), /data-test="search-operator-help"/)
    assert.match(read('src/pages/monitoring/events/index.vue'), /scrollRowToTop/)
  })
  it('the catalogue carries every operator the brief names', () => {
    const ops = SEARCH_OPERATORS.map((o) => o.op)
    for (const op of ['from:', 'to:', 'in:', 'channel:', 'is:', 'has:', 'before:', 'after:', 'on:', 'type:', 'kind:', 'title:', 'subject:', 'name:', 'filename:', 'ext:', 'larger:', 'smaller:', 'box:', 'topic:']) {
      assert.ok(ops.includes(op), op)
    }
    const types = SEARCH_OPERATORS.find((o) => o.op === 'type:').values
    for (const v of ['tenant', 'event', 'issue', 'issues', 'ticket', 'tickets']) assert.ok(types.includes(v), v)
    const shown = completeOperators('type:').map((c) => c.insert).slice(0, OP_PICKER_CAP)
    assert.ok(shown.includes('type:tenant '))
    assert.ok(shown.includes('type:event '))
    assert.ok(shown.includes('type:issue '))
    assert.equal(operatorHelpRows().some((r) => r.op === 'name:' && r.hintKey === 'search.op.name'), true)
    const en = JSON.parse(read('i18n/locales/en.json'))
    assert.match(en.search.help_content, /deploy\*/)
  })
  it('applying a completion replaces the token and puts the caret after it', () => {
    const tok = operatorTokenAt('/search a fr b', 12)
    assert.deepEqual(applyCompletion('/search a fr b', tok, 'from:'), { text: '/search a from: b', cursor: 15 })
  })
})

describe('highlight segments (offsets, never HTML)', () => {
  it('splits text around [start,end] pairs', () => {
    assert.deepEqual(highlightSegments('deploy the task now', [[11, 15]]), [
      { text: 'deploy the ', mark: false },
      { text: 'task', mark: true },
      { text: ' now', mark: false },
    ])
  })
  it('accepts {start,end} and {offset,length}', () => {
    assert.deepEqual(highlightSegments('abcdef', [{ start: 0, end: 2 }, { offset: 4, length: 2 }]).map((s) => s.mark), [true, false, true])
  })
  it('CONTROL: overlapping, out-of-range, reversed and junk offsets', () => {
    assert.deepEqual(highlightSegments('abcdef', [[1, 4], [3, 5]]), [
      { text: 'a', mark: false }, { text: 'bcde', mark: true }, { text: 'f', mark: false },
    ])
    assert.deepEqual(highlightSegments('abc', [[-5, 99]]), [{ text: 'abc', mark: true }])
    assert.deepEqual(highlightSegments('abc', [[2, 1], [1, 1], ['x', 2], null]), [{ text: 'abc', mark: false }])
    assert.deepEqual(highlightSegments('', [[0, 3]]), [{ text: '', mark: false }])
  })
  it('CONTROL: markup in a snippet stays text', () => {
    const t = '<script>alert(1)</script><img src=x onerror=alert(1)>'
    const segs = highlightSegments(t, [[0, 8]])
    assert.equal(segs.map((s) => s.text).join(''), t)
    assert.equal(segs[0].text, '<script>')
  })
})

describe('response normalisation (search-v1 §4)', () => {
  const answer = {
    query: 'deploy foo:bar',
    sort: 'newest',
    types: ['message', 'topic', 'file', 'robot', 'user', 'channel', 'box'],
    warnings: [{ token: 'foo:bar', pos: 7, detail: 'unknown operator foo: searched as text' }],
    groups: {
      messages: { results: [{ msg_id: 'm1', task_id: 't1', snippet: { text: 'we deploy', highlights: [[3, 9]] } }], next: 'cm' },
      topics: { results: [{ task_id: 't1', title: { text: 'Deploy plan', highlights: [[0, 6]] }, count: 2 }], next: null },
      files: { results: [{ file_id: null, name: { text: 'deploy.pdf', highlights: [] }, msg_id: 'm1', task_id: 't1' }, { file_id: null, name: { text: 'b.txt', highlights: [] }, msg_id: 'm1', task_id: 't1' }], next: null },
      robots: { results: [{ id: 'CLE-07', box: 'box-a', online: true, name: { text: 'CLE-07@box-a', highlights: [[0, 3]] } }], next: null },
      users: { results: [], next: null },
      channels: { results: [{ channel: 'tasks', name: { text: 'tasks', highlights: [] } }], next: null },
      boxes: { results: [{ box_id: 'box-a', name: { text: 'box-a', highlights: [] } }], next: null },
      tenants: { results: [{ tenant_id: 't1', name: { text: 'csitea (t1)', highlights: [] } }], next: null },
      events: { results: [{ event_id: 4, code: 'network', message: 'Failed to fetch', name: { text: 'network', highlights: [] } }], next: null },
    },
  }
  it('groups in render order, per-group next, empty groups dropped', () => {
    const r = normalizeSearchResponse(answer)
    assert.deepEqual(r.groups.map((g) => g.type), ['robots', 'channels', 'boxes', 'tenants', 'topics', 'files', 'messages', 'events'])
    assert.equal(r.groups.find((g) => g.type === 'messages').next, 'cm')
    assert.equal(r.groups.find((g) => g.type === 'topics').next, null)
    assert.deepEqual(r.warnings, [{ token: 'foo:bar', pos: 7, detail: 'unknown operator foo: searched as text' }])
  })
  it('display text per type: snippet / title / name', () => {
    const r = normalizeSearchResponse(answer)
    const by = Object.fromEntries(r.groups.map((g) => [g.type, g.items[0].display]))
    assert.deepEqual(by.messages, { text: 'we deploy', highlights: [[3, 9]] })
    assert.deepEqual(by.topics, { text: 'Deploy plan', highlights: [[0, 6]] })
    assert.deepEqual(by.robots, { text: 'CLE-07@box-a', highlights: [[0, 3]] })
    assert.equal(by.boxes.text, 'box-a')
  })
  it('keys are unique even for two null-id attachments of one message', () => {
    const r = normalizeSearchResponse(answer)
    const keys = flattenGroups(r.groups).map((x) => x.key)
    assert.equal(new Set(keys).size, keys.length)
  })
  it('a flat results[] or bare-array group is accepted', () => {
    assert.deepEqual(normalizeSearchResponse({ results: [{ msg_id: 'a', snippet: { text: 'hi', highlights: [] } }] }).groups.map((g) => g.type), ['messages'])
    assert.deepEqual(normalizeSearchResponse({ groups: { users: [{ id: 'HUM-1' }] } }).groups[0].items[0].display.text, 'HUM-1')
  })
  it('a cursor page (one section) appends to its group and takes its next', () => {
    const cur = normalizeSearchResponse(answer)
    const page = normalizeSearchResponse({ groups: { messages: { results: [{ msg_id: 'm1' }, { msg_id: 'm2' }], next: null } } })
    const m = mergeSearchPage(cur, page)
    const msgs = m.groups.find((g) => g.type === 'messages')
    assert.deepEqual(msgs.items.map((x) => x.msg_id), ['m1', 'm2'])
    assert.equal(msgs.next, null)
    assert.equal(m.groups.length, cur.groups.length)
  })
  it('CONTROL: junk input is an empty result, not a throw', () => {
    for (const d of [null, undefined, 'x', 42, { groups: 'x' }, { results: 'x' }, { groups: { messages: { results: [null, 3] } } }]) {
      const r = normalizeSearchResponse(d)
      assert.deepEqual(r.groups, [])
    }
  })
})

describe('operators document (search-v1 §6)', () => {
  it('names, aliases, enum keys and type values become completions', () => {
    const ops = normalizeOperators({
      version: '1.0',
      types: [{ type: 'message' }, { type: 'robot' }],
      operators: [
        { name: 'from', aliases: [], values: 'id', example: 'from:CLE-07' },
        { name: 'is', values: 'enum', enum: { task: ['message'], online: ['robot'] } },
        { name: 'title', aliases: ['subject'], values: 'text' },
        { name: 'type', values: 'type' },
      ],
    })
    assert.deepEqual(ops.map((o) => o.op), ['from:', 'is:', 'title:', 'subject:', 'type:'])
    assert.deepEqual(completeOperators('is:', ops).map((c) => c.insert), ['is:task ', 'is:online '])
    assert.deepEqual(completeOperators('type:', ops).map((c) => c.insert), ['type:message ', 'type:robot '])
    assert.deepEqual(completeOperators('su', ops).map((c) => c.insert), ['subject:'])
  })
  it('CONTROL: junk or empty → the built-in catalogue; bad names dropped', () => {
    assert.equal(normalizeOperators(null), SEARCH_OPERATORS)
    assert.equal(normalizeOperators({ operators: [] }), SEARCH_OPERATORS)
    assert.equal(normalizeOperators({ operators: [{ name: '<img>' }] }), SEARCH_OPERATORS)
  })
})

describe('1.1 operators on an older catalogue', () => {
  it('adds tenant, event, kind: and channel: without duplicating them', () => {
    const older = [
      { op: 'type:', values: ['message', 'topic'] },
      { op: 'in:', example: 'in:#lobby', values: ['dm'] },
    ]
    const once = ensureSearchOperators(older)
    assert.deepEqual(once.find((o) => o.op === 'type:').values.slice(0, 2), ['message', 'topic'])
    for (const v of ['tenant', 'event', 'issue', 'thread', 'person', 'workspace', 'log', 'issues', 'ticket', 'tickets']) {
      assert.ok(once.find((o) => o.op === 'type:').values.includes(v), v)
    }
    assert.equal(once.find((o) => o.op === 'kind:').example, 'kind:message')
    assert.equal(once.find((o) => o.op === 'channel:').example, 'channel:#lobby')
    assert.equal(once.find((o) => o.op === 'status:').example, 'status:wip')
    assert.deepEqual(once.find((o) => o.op === 'prio:').values, ['1', '2', '3', '4', '5']) // rdb 0054
    assert.deepEqual(once.find((o) => o.op === 'assignee:').values, ['me', 'none'])
    assert.equal(once.find((o) => o.op === 'label:').example, 'label:bug')
    assert.equal(ensureSearchOperators(once), once)
    assert.equal(ensureSearchOperators(SEARCH_OPERATORS), SEARCH_OPERATORS)
  })
  it('folds type aliases after the canonical names, and accepts hl', () => {
    const ops = normalizeOperators({
      types: [
        { type: 'message', aliases: ['msg'] },
        { type: 'topic', aliases: ['thread'] },
        { type: 'tenant', aliases: ['workspace'] },
        { type: 'event', aliases: ['log'] },
      ],
      operators: [{ name: 'type', aliases: ['kind'], values: 'type' }],
    })
    const values = ops.find((o) => o.op === 'type:').values
    assert.deepEqual(values.slice(0, 4), ['message', 'topic', 'tenant', 'event'])
    assert.ok(values.indexOf('thread') > values.indexOf('event'))
    assert.ok(completeOperators('type:per', ensureSearchOperators(ops)).some((c) => c.insert === 'type:person '))
    const row = normalizeSearchResponse({
      groups: { tenants: { results: [{ tenant_id: 't1', name: { text: 'acme', hl: [[0, 2]] } }] } },
    }).groups[0].items[0]
    assert.deepEqual(row.display, { text: 'acme', highlights: [[0, 2]] })
    assert.equal(row.key, 'tenants:t1')
  })
})

describe('keyboard', () => {
  it('ArrowDown/Up wrap; Home/End jump; others keep', () => {
    assert.equal(moveIndex(-1, 3, 'ArrowDown'), 0)
    assert.equal(moveIndex(2, 3, 'ArrowDown'), 0)
    assert.equal(moveIndex(0, 3, 'ArrowUp'), 2)
    assert.equal(moveIndex(-1, 3, 'ArrowUp'), 2)
    assert.equal(moveIndex(1, 3, 'Home'), 0)
    assert.equal(moveIndex(1, 3, 'End'), 2)
    assert.equal(moveIndex(1, 3, 'x'), 1)
    assert.equal(moveIndex(0, 0, 'ArrowDown'), -1)
  })
  it('flattened rows walk across sections', () => {
    const r = normalizeSearchResponse({ groups: { robots: { results: [{ id: 'A' }] }, messages: { results: [{ msg_id: '1' }, { msg_id: '2' }] } } })
    assert.deepEqual(flattenGroups(r.groups).map((x) => x.key), ['robots:A', 'messages:1', 'messages:2'])
  })
})

describe('click targets', () => {
  it('per type', () => {
    assert.deepEqual(searchTarget({ type: 'messages', task_id: 't', msg_id: 'm' }), { topic: 't', focus: 'm' })
    assert.deepEqual(searchTarget({ type: 'messages', task_id: 'r', parent_task_id: 'p', msg_id: 'm' }), { topic: 'p', focus: 'm' })
    assert.deepEqual(searchTarget({ type: 'topics', task_id: 't' }), { topic: 't', focus: '' })
    assert.deepEqual(searchTarget({ type: 'files', task_id: 't', msg_id: 'm' }), { topic: 't', focus: 'm' })
    assert.deepEqual(searchTarget({ type: 'robots', id: 'CLE-07', box: 'box-a' }), { path: '/dm/CLE-07%40box-a' })
    assert.deepEqual(searchTarget({ type: 'users', id: 'HUM-1' }), { path: '/dm/HUM-1' })
    assert.deepEqual(searchTarget({ type: 'channels', channel: 'lobby' }), { path: '/channel/lobby' })
    assert.deepEqual(searchTarget({ type: 'boxes', box_id: 'box-a' }), { search: 'box:box-a' })
    assert.deepEqual(searchTarget({ type: 'tenants', tenant_id: 't1' }), { tenant: 't1' })
    assert.deepEqual(searchTarget({ type: 'events', event_id: 4 }), { path: '/monitoring/events#4' })
    assert.deepEqual(searchTarget({ type: 'events', id: 9 }), { path: '/monitoring/events#9' })
    assert.deepEqual(searchTarget({ type: 'events' }), { path: '/monitoring/events' })
  })
  it('CONTROL: a row without an id goes nowhere', () => {
    for (const r of [null, {}, { type: 'messages' }, { type: 'robots' }, { type: 'channels' }, { type: 'boxes' }, { type: 'tenants' }, { type: 'nope', id: 'x' }]) {
      assert.equal(searchTarget(r), null)
    }
  })
})

describe('issue hits (grammar 1.2)', () => {
  it('issues is the group after events', () => {
    assert.equal(SEARCH_GROUPS[SEARCH_GROUPS.indexOf('events') + 1], 'issues')
    const r = normalizeSearchResponse({
      groups: {
        events: { results: [{ event_id: 1, name: { text: 'network', highlights: [] } }], next: null },
        issues: { results: [{ key: 'SPL-4', number: 4, title: { text: 'Scan hub', highlights: [[0, 4]] }, status: 'in_progress', priority: 0, assignee: null, task_id: 't-shared' }], next: 'ci' },
      },
    })
    assert.deepEqual(r.groups.map((g) => g.type), ['events', 'issues'])
    const hit = r.groups.find((g) => g.type === 'issues').items[0]
    assert.equal(hit.display.text, 'Scan hub')
    assert.equal(hit.key, 'issues:SPL-4')
    assert.equal(hit.issue_key, 'SPL-4')
    assert.equal(r.groups.find((g) => g.type === 'issues').next, 'ci')
    assert.deepEqual(searchTarget(hit), { path: '/issues?issue=SPL-4' })
  })
  it('two issues that share a thread stay two hits', () => {
    const r = normalizeSearchResponse({
      groups: {
        issues: {
          results: [
            { key: 'SPL-1', task_id: 'same', title: { text: 'A', highlights: [] } },
            { key: 'SPL-2', task_id: 'same', title: { text: 'B', highlights: [] } },
          ],
          next: null,
        },
      },
    })
    assert.deepEqual(r.groups[0].items.map((x) => x.key), ['issues:SPL-1', 'issues:SPL-2'])
    assert.deepEqual(r.groups[0].items.map((x) => searchTarget(x)), [
      { path: '/issues?issue=SPL-1' },
      { path: '/issues?issue=SPL-2' },
    ])
  })
  it('a row with only a key shows that key', () => {
    const hit = normalizeSearchResponse({ groups: { issues: { results: [{ key: 'SPL-9' }] } } }).groups[0].items[0]
    assert.equal(hit.display.text, 'SPL-9')
    assert.deepEqual(searchTarget(hit), { path: '/issues?issue=SPL-9' })
    assert.deepEqual(searchTarget({ type: 'issues', key: 'SPL-4' }), { path: '/issues?issue=SPL-4' })
  })
  it('CONTROL: a row without a key goes nowhere', () => {
    for (const row of [{ type: 'issues' }, { type: 'issues', key: '' }, { type: 'issues', key: '   ' }, { type: 'issues', issue_key: '' }]) {
      assert.equal(searchTarget(row), null)
    }
    const bare = normalizeSearchResponse({ groups: { issues: { results: [{ status: 'todo' }] } } }).groups[0].items[0]
    assert.equal(searchTarget(bare), null)
  })
  it('the fallback catalogue offers issue operators', () => {
    const ops = SEARCH_OPERATORS.map((o) => o.op)
    for (const op of ['status:', 'prio:', 'assignee:', 'label:']) assert.ok(ops.includes(op), op)
    assert.ok(SEARCH_OPERATORS.find((o) => o.op === 'type:').values.includes('issue'))
    assert.deepEqual(completeOperators('status:w').map((c) => c.insert), ['status:wip '])
    assert.deepEqual(completeOperators('prio:').map((c) => c.insert), ['prio:1 ', 'prio:2 ', 'prio:3 ', 'prio:4 ', 'prio:5 '])
    assert.deepEqual(completeOperators('assignee:').map((c) => c.insert), ['assignee:me ', 'assignee:none '])
    assert.deepEqual(completeOperators('label:'), [])
    assert.match(read('src/components/SearchPanelHelp.vue'), /status:in_progress/)
    assert.match(read('src/composables/useSearchSideItems.ts'), /case 'issues'/)
  })
  it('every locale names the issues group and the issue operators', () => {
    const files = readdirSync(join(WUI, 'i18n/locales')).filter((f) => f.endsWith('.json')).sort()
    assert.equal(files.length, 19)
    const en = JSON.parse(read('i18n/locales/en.json')).search.group.issues
    for (const f of files) {
      const data = JSON.parse(read('i18n/locales/' + f))
      const label = data.search.group.issues
      assert.equal(typeof label, 'string', f)
      assert.ok(label.trim(), f)
      const help = data.search.help_content
      for (const tok of ['status:', 'priority:', 'assignee:', 'label:']) assert.ok(help.includes(tok), f + ' ' + tok)
      if (f !== 'en.json') assert.notEqual(label, en, f)
    }
  })
  it('the help says how a search starts, and every example carries /search:', () => {
    const files = readdirSync(join(WUI, 'i18n/locales')).filter((f) => f.endsWith('.json')).sort()
    assert.equal(files.length, 19)
    for (const f of files) {
      const data = JSON.parse(read('i18n/locales/' + f))
      const intro = data.search.help_intro
      assert.equal(typeof intro, 'string', f)
      assert.ok(intro.includes('/search:'), f + ' /search:')
      assert.ok(intro.includes('/search '), f + ' /search space')
      assert.ok(intro.includes('/s '), f + ' /s space')
      assert.ok(intro.includes('/search: deploy from:HUM-10'), f + ' copied example')
      assert.ok(intro.indexOf('/search:') < 80, f + ' start line is first')
      const help = data.search.help_content
      assert.ok(help.includes('/search: deploy*'), f)
      assert.ok(help.includes('/search: type:workspace'), f)
      assert.ok(!help.includes('/search: /search:'), f)
    }
    const composer = messageComposerSrc()
    const introAt = composer.indexOf("t('search.help_intro')")
    const contentAt = composer.indexOf("t('search.help_content')")
    assert.ok(introAt > 0 && contentAt > introAt, 'popover leads with the start line')
    assert.match(composer, /\/search: \{\{ row\.example \}\}/)
    const page = read('src/components/SearchPanelHelp.vue')
    const pageIntro = page.indexOf("t('search.help_intro')")
    assert.ok(pageIntro > 0 && pageIntro < page.indexOf('/search: {{ ex }}'))
    assert.match(page, /\/search: \{\{ ex \}\}/)
    assert.match(page, /\/search: \{\{ row\.example \}\}/)
    const index = read('src/public/help-md/index.md')
    assert.match(index, /\/search: deploy from:HUM-10/)
    assert.match(index, /\/s ` with a space/)
  })
})

describe('mock matcher (lde only)', () => {
  const msgs = [
    { msg_id: '1', task_id: 't1', ts: '2026-09-19T10:00:00Z', from: 'EZB-1', from_box: 'box-a', to: 'CLE-07', kind: 'task', channel: 'lobby', body: 'Deploy the hub' },
    { msg_id: '2', task_id: 't2', ts: '2026-09-19T11:00:00Z', from: 'CLE-07', from_box: 'box-a', to: 'EZB-1', kind: 'result', channel: null, body: 'deploy done, deploy ok' },
  ]
  it('free words + from:/is:/in:, newest first, offsets on every hit', () => {
    assert.deepEqual(mockSearch(msgs, 'deploy').groups.messages.results.map((m) => m.msg_id), ['2', '1'])
    assert.deepEqual(mockSearch(msgs, 'from:EZB-1 is:task').groups.messages.results.map((m) => m.msg_id), ['1'])
    assert.deepEqual(mockSearch(msgs, 'in:dm').groups.messages.results.map((m) => m.msg_id), ['2'])
    assert.deepEqual(mockSearch(msgs, 'in:#lobby').groups.messages.results.map((m) => m.msg_id), ['1'])
    assert.deepEqual(mockSearch(msgs, 'deploy').groups.messages.results[0].snippet.highlights, [[0, 6], [13, 19]])
  })
  it('CONTROL: no match → empty; an operator the mock does not model warns', () => {
    assert.deepEqual(mockSearch(msgs, 'nothing-like-this').groups.messages.results, [])
    assert.equal(mockSearch(msgs, 'larger:1M deploy').warnings.length, 1)
  })
  it('SPL-7280: in:archive searches only archived topics (card + replies), marked; without it they stay out', () => {
    const arch = [{ msg_id: 'a1', task_id: 'ta', ts: '2026-09-18T10:00:00Z', from: 'HUM-1', channel: 'lobby', body: 'zebra card', archived_at: '2026-09-20T00:00:00Z' }]
    const live = [...msgs, { msg_id: 'a2', task_id: 'ta', ts: '2026-09-18T10:05:00Z', from: 'HUM-1', channel: 'lobby', body: 'zebra reply' }]
    assert.deepEqual(mockSearch(live, 'zebra', [], arch).groups.messages.results, [])
    const hits = mockSearch(live, 'in:archive zebra', [], arch).groups.messages.results
    assert.deepEqual(hits.map((m) => [m.msg_id, m.archived]), [['a2', true], ['a1', true]])
    assert.deepEqual(mockSearch(live, 'in:archive deploy', [], arch).groups.messages.results, [])
    assert.deepEqual(mockSearch(live, 'deploy', [], arch).groups.messages.results.map((m) => m.msg_id), ['2', '1'])
  })
  it('SPL-7592: is:archived and is:archive search the archive as in:archive (as the hub)', () => {
    const arch = [{ msg_id: 'a1', task_id: 'ta', ts: '2026-09-18T10:00:00Z', from: 'HUM-1', channel: 'lobby', body: 'wf-14 card', archived_at: '2026-09-20T00:00:00Z' }]
    for (const q of ['wf-14 is:archived type:message', 'is:archive wf-14', 'IS:Archived wf-14']) {
      assert.deepEqual(mockSearch(msgs, q, [], arch).groups.messages.results.map((m) => [m.msg_id, m.archived]), [['a1', true]], q)
    }
  })
  it('SPL-7627: is:paused answers the paused topics and the on-hold issues, marked (as the hub)', async () => {
    const tp = 'f7627000-0000-4000-8000-000000000001'
    const tl = 'f7627000-0000-4000-8000-000000000002'
    const live = [...msgs,
      { msg_id: 'p1', task_id: tp, ts: '2026-09-18T10:00:00Z', from: 'HUM-1', channel: 'lobby', body: 'dingo plan\nmore' },
      { msg_id: 'p2', task_id: tp, ts: '2026-09-18T10:05:00Z', from: 'HUM-1', channel: 'lobby', body: 'dingo reply' },
      { msg_id: 'l1', task_id: tl, ts: '2026-09-18T11:00:00Z', from: 'HUM-1', channel: 'lobby', body: 'dingo live' }]
    const issues = [{ key: 'SPL-2', number: 2, title: 'dingo on hold', status: 'onhold' }, { key: 'SPL-3', number: 3, title: 'dingo in flight', status: 'wip' }]
    const mk = { state: { messages: live, channels: [], archived: [] },
      answers: async () => ({ mockPausedTaskIds: () => [tp] }),
      issuesMock: () => ({ list: async () => ({ issues }) }) }
    const groups = async (q) => Object.fromEntries((await clientSearch({ mock: true, mk }, { q })).groups.map((g) => [g.type, g.items.map((r) => [r.issue_key || (g.type === 'topics' ? r.task_id : r.msg_id), r.paused])]))
    for (const q of ['is:paused', 'IS:paused dingo', 'is:paused plan']) {
      const g = await groups(q)
      assert.deepEqual(g.topics, [[tp, true]], q)
      assert.deepEqual(g.issues, q.endsWith('plan') ? undefined : [['SPL-2', true]], q)
      assert.equal(g.messages, undefined, q)
    }
    assert.deepEqual(Object.keys(await groups('is:paused type:issue')), ['issues'])
    assert.deepEqual(Object.keys(await groups('type:topic is:paused')), ['topics'])
    assert.deepEqual(await groups('dingo'), { messages: [['l1', undefined], ['p2', undefined], ['p1', undefined]] }, 'CONTROL: without it, no paused sections')
  })
  it('SPL-7627: the is: suggestions offer paused', () => {
    assert.ok(SEARCH_OPERATORS.find((o) => o.op === 'is:').values.includes('paused'))
    assert.deepEqual(completeOperators('is:pau').map((c) => c.insert), ['is:paused '])
  })
  it('t1 2b15a748: a channel by its name, #name or part of it (as the hub)', () => {
    const chans = [{ channel_id: 'lobby', name: 'lobby' }, { channel_id: 'csi-fina', name: 'csi-fina' }]
    for (const q of ['lobby', '#lobby', 'lob']) {
      assert.deepEqual(mockSearch(msgs, q, chans).groups.channels.results.map((c) => c.channel), ['lobby'], q)
    }
    assert.deepEqual(mockSearch(msgs, '#lobby', chans).groups.channels.results[0].name, { text: 'lobby', highlights: [[0, 5]] })
    assert.deepEqual(mockSearch(msgs, 'csi-fina', chans).groups.channels.results.map((c) => c.channel), ['csi-fina'])
    assert.deepEqual(mockSearch(msgs, 'in:#lobby', chans).groups.channels.results, [])
    assert.deepEqual(mockSearch(msgs, 'deploy', chans).groups.channels.results, [])
  })
})

describe('spool-client search()', async () => {
  const { createSpoolClient } = await import('../../src/utils/spool-client.mjs')
  it('live: GET /v1/view/search with q raw, Bearer token, normalised groups', async () => {
    const calls = []
    const fetchFn = async (url, opts) => {
      calls.push({ url, opts })
      return new Response(JSON.stringify({ groups: { messages: { results: [{ msg_id: 'm1', task_id: 't1', snippet: { text: 'hi', highlights: [[0, 2]] } }], next: 'n' } } }), { status: 200, headers: { 'content-type': 'application/json' } })
    }
    const c = createSpoolClient({ mock: false, base: 'https://t1.example.com/', fetchFn, token: 'tok' })
    const r = await c.search({ q: 'from:EZB-1 is:task', cursor: 'c', sort: 'relevance' })
    const u = new URL(calls[0].url)
    assert.equal(u.origin + u.pathname, 'https://t1.example.com/v1/view/search')
    assert.equal(u.searchParams.get('q'), 'from:EZB-1 is:task')
    assert.equal(u.searchParams.get('cursor'), 'c')
    assert.equal(u.searchParams.get('sort'), 'relevance')
    assert.equal(calls[0].opts.headers.authorization, 'Bearer tok')
    assert.equal(r.groups[0].items[0].key, 'messages:m1')
    assert.equal(r.groups[0].next, 'n')
  })
  it('live: 400 bad_query surfaces status + the hub detail', async () => {
    const fetchFn = async () => new Response(JSON.stringify({ error: 'bad_query', detail: "unbalanced '('", pos: 2, token: '(' }), { status: 400, headers: { 'content-type': 'application/json' } })
    const c = createSpoolClient({ mock: false, base: 'https://h', fetchFn })
    await assert.rejects(c.search({ q: 'a (b' }), (e) => e.status === 400 && e.token === 'bad_query' && /unbalanced/.test(e.detail) && e.pos === 2 && e.badToken === '(')
  })
  it('live: 429 carries Retry-After', async () => {
    const fetchFn = async () => new Response(JSON.stringify({ error: 'rate_limited' }), { status: 429, headers: { 'content-type': 'application/json', 'retry-after': '12' } })
    const c = createSpoolClient({ mock: false, base: 'https://h', fetchFn })
    await assert.rejects(c.search({ q: 'x' }), (e) => e.status === 429 && e.retryAfter === 12)
  })
  it('live: operators come from GET /v1/view/search/operators', async () => {
    const urls = []
    const fetchFn = async (url) => { urls.push(url); return new Response(JSON.stringify({ operators: [{ name: 'from' }] }), { status: 200, headers: { 'content-type': 'application/json' } }) }
    const c = createSpoolClient({ mock: false, base: 'https://h', fetchFn })
    assert.deepEqual((await c.searchOperators()).map((o) => o.op), ['from:'])
    assert.equal(urls[0], 'https://h/v1/view/search/operators')
  })
  it('mock: searches the local corpus, no fetch', async () => {
    const c = createSpoolClient({ mock: true, fetchFn: () => { throw new Error('no fetch in mock') } })
    const r = await c.search({ q: '' })
    assert.ok(Array.isArray(r.groups))
  })
})

describe('shouldLoadOperators (signed-out gate)', () => {
  it('mock hydrates immediately, live only when session is in', () => {
    assert.equal(shouldLoadOperators({ mock: true, sessionState: 'out' }), true)
    assert.equal(shouldLoadOperators({ mock: true, sessionState: 'loading' }), true)
    assert.equal(shouldLoadOperators({ mock: false, sessionState: 'in' }), true)
  })
  it('CONTROL: live signed-out / loading / unknown / missing does not fetch', () => {
    for (const st of ['out', 'loading', 'unknown', '', undefined]) {
      assert.equal(shouldLoadOperators({ mock: false, sessionState: st }), false, st)
    }
    assert.equal(shouldLoadOperators({}), false)
  })
  it('TopBar watches the session and does not fetch on mount', () => {
    const bar = read('src/components/TopBar.vue')
    assert.match(bar, /shouldLoadOperators\(\{ mock: api\.mock, sessionState: st \}\)/)
    assert.match(bar, /watch\(\(\) => session\.state/)
    assert.match(bar, /useSessionStore\(\)/)
    assert.match(bar, /useSpoolApi\(\)/)
    assert.match(bar, /immediate: true/)
    assert.doesNotMatch(bar, /onMounted\([\s\S]*loadOperators/)
    assert.match(bar, /void search\.loadOperators\(\)/)
  })
})

// CLE-555 item 20 (027 perf budget): the result half of search stays off the
// first paint. Only the lazy search panel's list imports search-results.mjs
// statically; everything else must use import(). CONTROL: the scan finds the
// list's own static import, so an empty match cannot pass for "none".
describe('search-results.mjs stays out of the initial bundle', () => {
  const STATIC = /^\s*import\s[^;]*?from\s+['"](?:~\/utils\/|\.\/|\.\.\/utils\/)search-results\.mjs['"]/m
  const walk = (dir) => readdirSync(join(WUI, dir), { withFileTypes: true }).flatMap((e) =>
    e.isDirectory() ? walk(join(dir, e.name)) : /\.(vue|ts|mjs)$/.test(e.name) ? [join(dir, e.name)] : [])
  const files = walk('src')
  it('CONTROL: components/SearchSidePanel.vue imports it statically', () => {
    assert.ok(files.includes(join('src', 'components', 'SearchSidePanel.vue')))
    assert.match(readFileSync(join(WUI, 'src/components/SearchSidePanel.vue'), 'utf8'), STATIC)
  })
  /* CLE-77884, SPL-6675: the search panel's list; it is itself async-only */
  const LAZY = [join('src', 'pages', 'search.vue'), join('src', 'components', 'SearchSidePanel.vue'), join('src', 'composables', 'useSearchSideItems.ts'),
    /* spec 209 W3: the hits of a view, in the chunk of ViewsPane's lazy list */
    join('src', 'components', 'ViewHitList.vue'), join('src', 'utils', 'view-hits.ts')]
  it('the list of a view\'s hits is only ever mounted lazily', () => {
    const users = files.filter((f) => /<(Lazy)?ViewHitList\b/.test(readFileSync(join(WUI, f), 'utf8')))
    assert.deepEqual(users, [join('src', 'components', 'ViewsPane.vue')])
    assert.doesNotMatch(readFileSync(join(WUI, users[0]), 'utf8'), /<ViewHitList\b|^\s*import\s+(?!type)[^;\n]*ViewHitList/m)
  })
  it('no other source file imports it statically', () => {
    const bad = files.filter((f) => !LAZY.includes(f) && STATIC.test(readFileSync(join(WUI, f), 'utf8')))
    assert.deepEqual(bad, [])
  })
  it('SearchSidePanel.vue is only ever loaded with import()', () => {
    const users = files.filter((f) => /SearchSidePanel/.test(readFileSync(join(WUI, f), 'utf8')) && f !== LAZY[1])
    assert.ok(users.length, 'CONTROL: someone mounts it')
    for (const f of users) {
      const src = readFileSync(join(WUI, f), 'utf8')
      assert.doesNotMatch(src, /^\s*import\s+SearchSidePanel\b/m, f)
      assert.match(src, /import\(['"]~\/components\/SearchSidePanel\.vue['"]\)|<LazySearchSidePanel\b/, f)
    }
  })
  it('the first-paint callers load it with import()', () => {
    for (const f of ['src/utils/spool-client.mjs', 'src/stores/search.ts']) {
      assert.match(readFileSync(join(WUI, f), 'utf8'), /await import\(['"](?:~\/utils\/|\.\/)search-results\.mjs['"]\)/, f)
    }
  })
})

describe('doc hits (spec 100 section 14, SPL-3337)', () => {
  const DOC = '3e4e8e2b-ca74-4a21-b308-257b78817bc8'
  const ITEM = 'd3126449-bed2-4c27-8451-c1ecc522cbd6'
  const ROOT = 'cf95bcb4-f763-47f2-95e6-c0ff938cb3e6'
  const res = () => normalizeSearchResponse({
    groups: {
      messages: { results: [{ msg_id: 'm1', task_id: 't1', snippet: { text: 'rotate', highlights: [[0, 6]] } }], next: null },
      docs: {
        results: [
          { doc_id: DOC, item_id: ITEM, top: false, doc_title: { text: 'Runbook', highlights: [] }, title: { text: 'Deploy steps', highlights: [] },
            snippet: { text: 'rotate the keys', highlights: [[0, 6]] }, updated_at: '2026-10-25T12:00:00Z' },
          { doc_id: DOC, item_id: ROOT, top: true, doc_title: { text: 'Runbook', highlights: [[0, 7]] }, title: { text: 'Runbook', highlights: [[0, 7]] },
            snippet: { text: '', highlights: [] }, updated_at: '2026-10-24T12:00:00Z' },
        ],
        next: 'cd',
      },
    },
  })
  it('docs is a group of its own, right after messages', () => {
    assert.equal(SEARCH_GROUPS[SEARCH_GROUPS.indexOf('messages') + 1], 'docs')
    const r = res()
    assert.deepEqual(r.groups.map((g) => g.type), ['messages', 'docs'])
    assert.equal(r.groups[1].next, 'cd')
    assert.deepEqual(r.groups[1].items.map((x) => x.key), [`docs:${ITEM}`, `docs:${ROOT}`])
  })
  it('a section shows its snippet where the words matched, the top its title', () => {
    const [sec, top] = res().groups[1].items
    assert.equal(sec.display.text, 'rotate the keys')
    assert.equal(top.display.text, 'Runbook')
    assert.deepEqual(top.display.highlights, [[0, 7]])
    assert.equal(rowAt(sec), '2026-10-25T12:00:00Z')
  })
  it('opens the document at its section; the top opens the document', () => {
    const [sec, top] = res().groups[1].items
    assert.deepEqual(searchTarget(sec), { path: `/workspace/docs?doc=${DOC}&view=doc#ws-doc-${ITEM}` })
    assert.deepEqual(searchTarget(top), { path: `/workspace/docs?doc=${DOC}&view=doc` })
    assert.equal(originalHref(sec), `/workspace/docs?doc=${DOC}&view=doc#ws-doc-${ITEM}`)
    assert.deepEqual(searchRowMenuItems(sec).map((m) => m.id), ['original', 'copy'])
  })
  const pathFor = (p, lang = 'fi') => (lang === 'en' ? p : `/${lang}${p}`) /* the page is Finnish */
  it('opens under the prefix of the language that matched (spec 202 section 8) when the document has a translation', () => {
    const [row] = res().groups[1].items
    const sec = { ...row, has_translation: true }
    const to = `/workspace/docs?doc=${DOC}&view=doc#ws-doc-${ITEM}`
    assert.equal(originalHref({ ...sec, lang: 'sv' }, { pathFor }), '/sv' + to)
    assert.equal(originalHref({ ...sec, lang: 'en' }, { pathFor }), to)
    for (const lang of [undefined, '', '../x']) assert.equal(originalHref({ ...sec, lang }, { pathFor }), '/fi' + to)
    assert.equal(hitLang({ type: 'issues', lang: 'fi', has_translation: true }), undefined)
  })
  it('a document without a translation, or a hub that does not say, keeps the page\'s own prefix', () => {
    const [sec] = res().groups[1].items
    for (const lang of ['en', 'et', 'fi']) for (const x of [{ has_translation: false }, {}, { has_translation: 'true' }]) {
      const row = { ...sec, lang, ...x }
      assert.equal(hitLang(row), undefined)
      assert.equal(originalHref(row, { pathFor }), `/fi/workspace/docs?doc=${DOC}&view=doc#ws-doc-${ITEM}`)
    }
  })
  it('CONTROL: a doc row without a document id has no target (no link built from junk)', () => {
    for (const r of [{ type: 'docs' }, { type: 'docs', doc_id: '../x', item_id: ITEM }, { type: 'docs', doc_id: 'not-a-uuid' }]) {
      assert.equal(searchTarget(r), null)
    }
    assert.deepEqual(searchTarget({ type: 'docs', doc_id: DOC, item_id: 'x/../y' }), { path: `/workspace/docs?doc=${DOC}&view=doc` })
  })
})

describe('file stream lines (spec 160 3.6, SPL-3888)', () => {
  const SID = '189b59bf-7478-4d7b-b427-65f02b25fc6b'
  const res = () => normalizeSearchResponse({
    notices: [],
    groups: {
      file_lines: {
        results: [
          { stream_id: SID, box_id: 'box-a', stream_key: 'app', seq: 3, at: '2026-10-28T00:10:00Z', text: 'retry zqline ok', highlights: [[6, 12]] },
          { stream_id: SID, box_id: 'box-a', stream_key: 'app', seq: 1, at: '2026-10-28T00:09:00Z', text: 'deploy zqline failed', highlights: [[7, 13]] },
        ],
        next: 'cf',
      },
    },
  })
  it('file_lines is a group of its own, right after docs; a row shows its line', () => {
    assert.equal(SEARCH_GROUPS[SEARCH_GROUPS.indexOf('docs') + 1], 'file_lines')
    const g = res().groups[0]
    assert.equal(g.type, 'file_lines')
    assert.equal(g.next, 'cf')
    assert.deepEqual(g.items.map((x) => x.key), [`file_lines:${SID}:3`, `file_lines:${SID}:1`])
    assert.equal(g.items[0].display.text, 'retry zqline ok')
    assert.deepEqual(g.items[0].display.highlights, [[6, 12]])
    assert.equal(rowAt(g.items[0]), '2026-10-28T00:10:00Z')
  })
  it('opens the File streams tab at that line', () => {
    assert.deepEqual(searchTarget(res().groups[0].items[0]), { path: '/monitoring/file-streams?box=box-a&stream=app&seq=3' })
  })
  it('CONTROL: a line row with a junk box, stream or seq has no target', () => {
    for (const r of [{ type: 'file_lines' }, { type: 'file_lines', box_id: '../x', stream_key: 'app', seq: 1 },
      { type: 'file_lines', box_id: 'box-a', stream_key: 'App/..', seq: 1 }, { type: 'file_lines', box_id: 'box-a', stream_key: 'app', seq: 0 },
      { type: 'file_lines', box_id: 'box-a', stream_key: 'app', seq: 'x' }]) {
      assert.equal(searchTarget(r), null, JSON.stringify(r))
    }
  })
  it('the answer keeps its notices (stable codes only), [] when absent', () => {
    assert.deepEqual(normalizeSearchResponse({ notices: ['file_streams_staff_only', 'Free Text!', 7] }).notices, ['file_streams_staff_only'])
    assert.deepEqual(normalizeSearchResponse({}).notices, [])
    assert.deepEqual(res().notices, [])
  })
  it('in: and channel: offer archive, file-streams and contacts beside dm', () => {
    for (const op of ['in:', 'channel:']) {
      assert.deepEqual(SEARCH_OPERATORS.find((o) => o.op === op).values, ['dm', 'archive', 'file-streams', 'contacts'])
    }
    assert.deepEqual(completeOperators('in:con').map((c) => c.insert), ['in:contacts '])
    assert.deepEqual(completeOperators('in:arc').map((c) => c.insert), ['in:archive '])
  })
  it('SPL-7280: the hub catalogue (in: is free text there) still offers in:archive', () => {
    const live = normalizeOperators({ operators: [{ name: 'in', aliases: ['channel'], values: 'channel', example: 'in:#lobby' }] })
    assert.equal(live.find((o) => o.op === 'in:').values, undefined, 'CONTROL: the document itself has no values')
    const ops = ensureSearchOperators(live)
    for (const op of ['in:', 'channel:']) assert.ok(ops.find((o) => o.op === op).values.includes('archive'), op)
    assert.deepEqual(completeOperators('in:arc', ops).map((c) => c.insert), ['in:archive '])
    assert.equal(ensureSearchOperators(ops), ops)
  })
  it('SPL-7280: an archived hit keeps the flag, and its place says archived in every locale', () => {
    const g = normalizeSearchResponse({ groups: { topics: { results: [{ task_id: 'a1', channel: 'lobby', title: { text: 'old plan', highlights: [] }, count: 2, archived: true }] } } }).groups[0]
    assert.equal(g.items[0].archived, true)
    assert.match(read('src/composables/useSearchSideItems.ts'), /r\.archived === true \? \[where, c\.t\('search\.archived'\)\]/)
    for (const f of readdirSync(join(WUI, 'i18n/locales')).filter((x) => x.endsWith('.json'))) {
      const v = JSON.parse(read('i18n/locales/' + f)).search.archived
      assert.ok(typeof v === 'string' && v.trim(), f)
    }
  })
  it('SPL-7627: a paused hit keeps the flag, and its place says paused in every locale', () => {
    const g = normalizeSearchResponse({ groups: { issues: { results: [{ key: 'SPL-2', title: { text: 'held', highlights: [] }, status: 'onhold', paused: true }] } } }).groups[0]
    assert.equal(g.items[0].paused, true)
    const src = read('src/composables/useSearchSideItems.ts')
    assert.match(src, /r\.paused === true \? \[where, c\.t\('search\.paused'\)\]/)
    assert.match(src, /case 'topics':\s*return [^\n]*withPaused\(/)
    assert.match(src, /case 'issues':\s*return \{ \.\.\.base, where: withPaused\(c, r, metaOf\(c, row\)\) \}/)
    for (const f of readdirSync(join(WUI, 'i18n/locales')).filter((x) => x.endsWith('.json'))) {
      const v = JSON.parse(read('i18n/locales/' + f)).search.paused
      assert.ok(typeof v === 'string' && v.trim(), f)
    }
  })
  it('a contact hit is a row of its own and opens the card (spec 154 2.3)', () => {
    const g = normalizeSearchResponse({ groups: { contacts: { results: [{ contact_id: 'k/1', name: { text: 'FirstName LastName', highlights: [[0, 5]] } }], next: null } } }).groups[0]
    assert.equal(g.type, 'contacts')
    assert.equal(g.items[0].key, 'contacts:k/1')
    assert.equal(g.items[0].display.text, 'FirstName LastName')
    assert.deepEqual(searchTarget(g.items[0]), { path: '/people/contact/k%2F1' })
    assert.equal(searchTarget({ type: 'contacts' }), null)
  })
  it('every locale names the group and the notice', () => {
    for (const f of readdirSync(join(WUI, 'i18n/locales')).filter((x) => x.endsWith('.json'))) {
      const s = JSON.parse(readFileSync(join(WUI, 'i18n/locales', f), 'utf8')).search
      assert.ok(s.group.file_lines && s.group.contacts && s.notice.file_streams_staff_only, f)
    }
  })
})

describe('calendar hits (spec 100 section 15, SPL-6251)', () => {
  const ID = '00000000-0000-4000-8000-000000000101'
  const row = { id: ID, kind: 'release', starts_at: '2026-11-25T23:30:00Z', ends_at: '2026-11-26T00:30:00Z', all_day: false,
    location: 'Gate 7', title: { text: 'Flight SQ323', highlights: [[7, 12]] }, snippet: { text: '', highlights: [] } }
  it('a calendar entry is a row of its own, after the issues, shown by its title', () => {
    const r = normalizeSearchResponse({ groups: { issues: { results: [{ key: 'SPL-1', title: 'x' }], next: null }, calendars: { results: [row], next: 'c1' } } })
    assert.deepEqual(r.groups.map((g) => g.type), ['issues', 'calendars'])
    const g = r.groups[1]
    assert.equal(g.next, 'c1')
    assert.equal(g.items[0].key, `calendars:${ID}`)
    assert.deepEqual(g.items[0].display, { text: 'Flight SQ323', highlights: [[7, 12]] })
  })
  it('it opens the entry in the calendar at the UTC day it starts', () => {
    const g = normalizeSearchResponse({ groups: { calendars: { results: [row], next: null } } }).groups[0]
    assert.deepEqual(searchTarget(g.items[0]), { path: `/calendar?d=2026-11-25&event=${ID}` })
    assert.deepEqual(searchRowMenuItems(g.items[0]).map((m) => m.id), ['original', 'copy'])
  })
  it('CONTROL: junk ids and times build no link', () => {
    for (const r of [{ type: 'calendars', id: 'x/../y', starts_at: row.starts_at }, { type: 'calendars', id: ID, starts_at: 'soon' }, { type: 'calendars' }]) {
      assert.equal(searchTarget(r), null, JSON.stringify(r))
    }
  })
  it('type: offers calendar and cal', () => {
    const types = SEARCH_OPERATORS.find((o) => o.op === 'type:').values
    assert.ok(types.includes('calendar') && types.includes('cal'), types.join(','))
    assert.deepEqual(completeOperators('type:cale').map((c) => c.insert), ['type:calendar '])
    assert.ok(completeOperators('type:ca').some((c) => c.insert === 'type:cal '))
  })
  it('every locale names the group', () => {
    for (const f of readdirSync(join(WUI, 'i18n/locales')).filter((x) => x.endsWith('.json'))) {
      const d = JSON.parse(readFileSync(join(WUI, 'i18n/locales', f), 'utf8'))
      assert.equal(d.search.group.calendars, d.calendar.title, f)
    }
  })
})

// Spec 196 section 8 (SPL-7387, grammar 1.11): tag: is global, and the
// omnibox offers the workspace's tags after it. CONTROLS: a tag: token
// without tags offers nothing (no invented value); a finished tag offers
// nothing; an older hub catalogue without tag: gets it added.
describe('tag: in the omnibox', () => {
  const tags = ['billing', 'bills-q4', 'ops']
  it('offers the workspace tags after tag:', () => {
    assert.deepEqual(completeOperators('tag:bil', SEARCH_OPERATORS, [], tags).map((c) => c.insert), ['tag:billing ', 'tag:bills-q4 '])
    assert.deepEqual(completeOperators('tag:', SEARCH_OPERATORS, [], tags).map((c) => c.label), ['tag:billing', 'tag:bills-q4', 'tag:ops'])
    assert.deepEqual(completeOperators('tag:billing', SEARCH_OPERATORS, [], tags), [])
    assert.deepEqual(completeOperators('tag:bil', SEARCH_OPERATORS, []), [])
  })
  it('lists tag: itself', () => {
    assert.ok(SEARCH_OPERATORS.some((o) => o.op === 'tag:' && o.example === 'tag:billing'))
    assert.ok(completeOperators('ta').some((c) => c.insert === 'tag:'))
    const older = [{ op: 'from:', example: 'from:CLE-07' }]
    assert.ok(ensureSearchOperators(older).some((o) => o.op === 'tag:'))
  })
})

// Spec 212 5.1 (SPL-9441, grammar 1.13): issue:<KEY>. CONTROLS: a typed key
// is offered nothing (no invented key); an older hub catalogue without issue:
// gets it added once.
describe('issue: in the omnibox', () => {
  it('is offered while its name is typed, with its example', () => {
    assert.deepEqual(completeOperators('issue').filter((c) => c.insert === 'issue:'), [{ insert: 'issue:', label: 'issue:SPL-7' }])
    assert.ok(completeOperators('iss').slice(0, OP_PICKER_CAP).some((c) => c.insert === 'issue:'))
    assert.deepEqual(completeOperators('issue:'), [])
    assert.deepEqual(completeOperators('issue:SPL-7', SEARCH_OPERATORS, [], ['spl-7']), [])
  })
  it('has a help row, and is added to an older catalogue once', () => {
    assert.equal(operatorHelpRows().find((r) => r.op === 'issue:').example, 'issue:SPL-7')
    const added = ensureSearchOperators([{ op: 'from:', example: 'from:CLE-07' }])
    assert.equal(added.filter((o) => o.op === 'issue:').length, 1)
    assert.equal(ensureSearchOperators(added).filter((o) => o.op === 'issue:').length, 1)
  })
})

// Ids in a message body become links to the topic, the DM, or the message.
// Controls: a hex string that is not an id, an id in code, an unknown id.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'

import { idTitles, noteTitles } from '../../src/utils/id-link-gate.mjs'
import { parseBody, markdownSource } from '../../src/utils/code-blocks.mjs'
import {
  indexCatalog,
  linkifyBlocks,
  linkifyMarkdown,
  linkifyText,
  resetIdCatalogProvider,
  setIdCatalogProvider,
} from '../../src/utils/id-links.mjs'

const TOPIC = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
const OTHER = 'abababab-abab-4bab-8bab-abababababab'
const MSG = '33333333-3333-4333-8333-333333333333'
const DM_TOPIC = '99999999-9999-4999-8999-999999999999'
const DM_MSG = '77777777-7777-4777-8777-777777777777'
const DM_REPLY = '7a7a7a7a-7a7a-4a7a-8a7a-7a7a7a7a7a7a'
const UNKNOWN = '00000000-0000-4000-8000-000000000099'

const channelMsg = {
  msg_id: MSG,
  task_id: 'cccccccc-cccc-4ccc-8ccc-cccccccccccc',
  parent_task_id: TOPIC,
  channel: 'lobby',
  from: 'CLE-07',
  from_box: 'box-a',
  to: 'HUM-1',
  to_box: 'box-wui',
}
const dmRoot = {
  msg_id: DM_MSG,
  task_id: DM_TOPIC,
  channel: null,
  from: 'HUM-1',
  from_box: 'box-wui',
  to: 'GRK-03',
  to_box: 'box-a',
}
const dmReply = {
  msg_id: DM_REPLY,
  task_id: DM_MSG,
  parent_task_id: DM_TOPIC,
  channel: null,
  from: 'GRK-03',
  from_box: 'box-a',
  to: 'HUM-1',
  to_box: 'box-wui',
}

function catalog() {
  return indexCatalog({
    self: 'HUM-1',
    topics: [{ task_id: OTHER, channel: 'lobby', participants: ['HUM-1@box-wui'] }],
    messages: [channelMsg, dmRoot, dmReply],
  })
}

const link = (text, href) => ({ type: 'link', text, href })
const txt = (text) => ({ type: 'text', text })

describe('id links', () => {
  const index = catalog()

  it('a full topic uuid opens that topic', () => {
    assert.deepEqual(linkifyText(`topic ${TOPIC} please`, index), [
      txt('topic '),
      link(TOPIC, `/channel/lobby?topic=${TOPIC}`),
      txt(' please'),
    ])
  })

  it('a bare 8-hex token stays text, even when one topic starts with it (SPL-1693)', () => {
    assert.deepEqual(linkifyText('see bbbbbbbb now', index), [txt('see bbbbbbbb now')])
  })

  it('a topic prefix shared by two topics stays text', () => {
    const ambiguous = indexCatalog({
      topics: [
        { task_id: 'abcdef01-0000-4000-8000-000000000001', channel: 'lobby' },
        { task_id: 'abcdef01-0000-4000-8000-000000000002', channel: 'lobby' },
      ],
    })
    assert.deepEqual(linkifyText('ref abcdef01 end', ambiguous), [txt('ref abcdef01 end')])
  })

  it('a channel message id opens its topic, scrolled to the message', () => {
    const href = `/channel/lobby?topic=${TOPIC}#${MSG}`
    assert.deepEqual(linkifyText(`msg ${MSG}.`, index), [
      txt('msg '),
      link(MSG, href),
      txt('.'),
    ])
    assert.deepEqual(linkifyText('short 33333333', index), [txt('short 33333333')])
  })

  it('a DM topic opens the direct message with that topic', () => {
    const href = `/dm/GRK-03%40box-a?topic=${DM_TOPIC}`
    assert.deepEqual(linkifyText(DM_TOPIC, index), [link(DM_TOPIC, href)])
    assert.deepEqual(linkifyText('99999999', index), [txt('99999999')])
  })

  it('a DM message opens the direct message, scrolled to it', () => {
    const href = `/dm/GRK-03%40box-a?topic=${DM_TOPIC}#${DM_REPLY}`
    assert.deepEqual(linkifyText(DM_REPLY, index), [link(DM_REPLY, href)])
  })

  it('a DM topic known only from the topic list still opens the DM', () => {
    const only = indexCatalog({
      self: 'HUM-1',
      topics: [{
        task_id: DM_TOPIC,
        channel: null,
        participants: ['HUM-1@box-wui', 'GRK-03@box-a'],
      }],
    })
    assert.deepEqual(linkifyText(DM_TOPIC, only), [
      link(DM_TOPIC, `/dm/GRK-03%40box-a?topic=${DM_TOPIC}`),
    ])
  })

  it('an unknown uuid stays text', () => {
    assert.deepEqual(linkifyText(`missing ${UNKNOWN}`, index), [txt(`missing ${UNKNOWN}`)])
  })

  it('a hex string that is not an id stays text', () => {
    assert.deepEqual(linkifyText('code deadbeef and cafe', index), [txt('code deadbeef and cafe')])
    const sha = 'a'.repeat(64)
    assert.deepEqual(linkifyText(sha, index), [txt(sha)])
    assert.deepEqual(linkifyText('bbbbbbb', index), [txt('bbbbbbb')])
    assert.deepEqual(linkifyText('bbbbbbbbb', index), [txt('bbbbbbbbb')])
  })

  it('the letters of the id are kept as written', () => {
    const upper = TOPIC.toUpperCase()
    assert.deepEqual(linkifyText(upper, index), [link(upper, `/channel/lobby?topic=${TOPIC}`)])
  })

  it('an id in inline code or a fence stays text', () => {
    const inline = linkifyBlocks(parseBody(`run \`${TOPIC}\` now`), index)
    assert.deepEqual(inline[0].parts[1], { type: 'inline', text: TOPIC })
    assert.equal(inline[0].parts.some((p) => p.type === 'link'), false)

    const fence = linkifyBlocks(parseBody('```\n' + TOPIC + '\n```'), index)
    assert.equal(fence[0].type, 'code')
    assert.equal(fence[0].text, TOPIC)
    assert.equal(JSON.stringify(fence).includes('"type":"link"'), false)
  })

  it('an id inside an existing link stays that link', () => {
    const href = `https://example.com/${TOPIC}`
    const blocks = linkifyBlocks([{
      type: 'para',
      parts: [{ type: 'link', text: href, href }],
    }], index)
    assert.deepEqual(blocks[0].parts, [{ type: 'link', text: href, href }])
    const md = `[go](https://example.com/${TOPIC}) and https://example.com/${OTHER}`
    assert.equal(linkifyMarkdown(md, index), md)
  })

  it('an empty catalog changes nothing', () => {
    const none = indexCatalog({})
    assert.equal(none.empty, true)
    const blocks = parseBody(`topic ${TOPIC}`)
    assert.equal(linkifyBlocks(blocks, none), blocks)
  })

  it('a link carries its kind, and an archived id opens /m/<id> (never the Topics view)', () => {
    const labels = {
      topic: 'Topic',
      'channel-message': 'Channel message',
      'direct-message': 'direct message',
      archived: 'Archived',
    }
    const named = indexCatalog({
      self: 'HUM-1',
      labels,
      topics: [{ task_id: OTHER, channel: 'lobby', archived_at: '2026-10-01T00:00:00Z' }],
      messages: [channelMsg, dmRoot],
    })
    assert.deepEqual(linkifyText(`see ${TOPIC}`, named), [
      txt('see Topic: '),
      link(TOPIC, `/channel/lobby?topic=${TOPIC}`),
    ])
    assert.deepEqual(linkifyText(MSG, named), [
      txt('Channel message: '),
      link(MSG, `/channel/lobby?topic=${TOPIC}#${MSG}`),
    ])
    assert.deepEqual(linkifyText(DM_TOPIC, named), [
      txt('direct message: '),
      link(DM_TOPIC, `/dm/GRK-03%40box-a?topic=${DM_TOPIC}`),
    ])
    assert.deepEqual(linkifyText(OTHER, named), [
      txt('Topic (Archived): '),
      link(OTHER, `/m/${OTHER}`),
    ])
    const archivedMsg = indexCatalog({
      self: 'HUM-1',
      labels,
      messages: [{ ...channelMsg, archived_at: '2026-10-01T00:00:00Z' }],
    })
    assert.deepEqual(linkifyText(MSG, archivedMsg), [
      txt('Channel message (Archived): '),
      link(MSG, `/m/${MSG}`),
    ])
    assert.deepEqual(linkifyText(`missing ${UNKNOWN}`, named), [txt(`missing ${UNKNOWN}`)])
    const fence = linkifyBlocks(parseBody('```\n' + TOPIC + '\n```'), named)
    assert.equal(fence[0].type, 'code')
    assert.equal(fence[0].text, TOPIC)
    assert.equal(
      linkifyMarkdown(`see ${TOPIC}`, named),
      `see Topic: [${TOPIC}](/channel/lobby?topic=${TOPIC})`,
    )
  })

  it('parseBody and markdownSource use the registered catalog, and skip code', () => {
    setIdCatalogProvider(() => index)
    try {
      const blocks = parseBody(`topic ${TOPIC} and \`${TOPIC}\``)
      const parts = blocks[0].parts
      assert.equal(parts.some((p) => p.type === 'link' && p.href === `/channel/lobby?topic=${TOPIC}`), true)
      assert.equal(parts.some((p) => p.type === 'inline' && p.text === TOPIC), true)

      const md = markdownSource(`# Note\n\nsee ${TOPIC}\n\n\`${MSG}\`\n`)
      assert.match(md, new RegExp(`\\[${TOPIC}\\]\\(/channel/lobby\\?topic=${TOPIC}\\)`))
      assert.match(md, new RegExp('`' + MSG + '`'))
      assert.equal(md.includes(`[${MSG}](`), false)
    } finally {
      resetIdCatalogProvider()
    }
  })
})

describe('type:id links (SPL-1693, owner t1 ae38a1a6)', () => {
  const SITE = 'https://spool-hub.example'
  const ws = (tenant) => indexCatalog({
    self: 'HUM-1',
    tenant,
    siteUrl: SITE,
    apexTenant: 't1',
    labels: { topic: 'Topic', 'channel-message': 'Channel message', 'direct-message': 'direct message', archived: 'Archived' },
    topics: [{ task_id: OTHER, channel: 'lobby' }],
    messages: [channelMsg, { ...dmRoot, tenant_id: 'ws-a' }],
  })

  it('msg:<uuid> opens the message on its workspace host: the apex for t1', () => {
    assert.deepEqual(linkifyText(`see msg:${MSG} now`, ws('t1')), [
      txt('see '),
      link(`msg:${MSG}`, `${SITE}/channel/lobby?topic=${TOPIC}#${MSG}`),
      txt(' now'),
    ])
  })

  it('topic:<uuid> of another workspace opens https://<tenant>.<site host>', () => {
    assert.deepEqual(linkifyText(`topic:${OTHER}`, ws('csitea')), [
      link(`topic:${OTHER}`, `https://csitea.spool-hub.example/channel/lobby?topic=${OTHER}`),
    ])
    assert.equal(
      linkifyMarkdown(`see topic:${OTHER}`, ws('csitea')),
      `see [topic:${OTHER}](https://csitea.spool-hub.example/channel/lobby?topic=${OTHER})`,
    )
  })

  it('a row that names its workspace wins over the page one', () => {
    assert.deepEqual(linkifyText(`msg:${DM_MSG}`, ws('csitea')), [
      link(`msg:${DM_MSG}`, `https://ws-a.spool-hub.example/dm/GRK-03%40box-a?topic=${DM_TOPIC}#${DM_MSG}`),
    ])
  })

  it('CONTROL: no workspace, an unknown id or a wrong type stays text, whole', () => {
    const noWs = indexCatalog({ self: 'HUM-1', topics: [{ task_id: OTHER, channel: 'lobby' }], messages: [channelMsg] })
    assert.deepEqual(linkifyText(`msg:${MSG}`, noWs), [txt(`msg:${MSG}`)])
    assert.deepEqual(linkifyText(`topic:${OTHER}`, indexCatalog({ tenant: 't1', apexTenant: 't1', topics: [{ task_id: OTHER, channel: 'lobby' }] })), [txt(`topic:${OTHER}`)])
    assert.deepEqual(linkifyText(`msg:${UNKNOWN}`, ws('t1')), [txt(`msg:${UNKNOWN}`)])
    assert.deepEqual(linkifyText(`topic:${MSG}`, ws('t1')), [txt(`topic:${MSG}`)])
    assert.deepEqual(linkifyText(`msg:${MSG.slice(0, 8)}`, ws('t1')), [txt(`msg:${MSG.slice(0, 8)}`)])
  })

  it('a typed id in code stays text', () => {
    const blocks = linkifyBlocks(parseBody(`run \`msg:${MSG}\``), ws('t1'))
    assert.equal(JSON.stringify(blocks).includes('"type":"link"'), false)
  })
})

describe('/t/<uuid> and /m/<uuid> with no host (SPL-10408)', () => {
  const SITE = 'https://spool-hub.example'
  const ACME = 'https://acme.spool-hub.example'
  const page = (over = {}) => indexCatalog({
    self: 'HUM-1', tenant: 't1', siteUrl: SITE, apexTenant: 't1',
    labels: { topic: 'Topic', discussion: 'Discussion', message: 'Message' },
    workspaces: [{ tenant_id: 't1', display_name: 'Home' }, { tenant_id: 'acme', display_name: 'Acme Oy' }],
    ...over,
  })
  const own = (path, text = 'Discussion \u00b7 Home') => ({ ...link(text, SITE + path), title: SITE + path })
  const acme = (path, text = 'Discussion \u00b7 Acme Oy') => ({ ...link(text, ACME + path), title: ACME + path })
  const T = `/t/${UNKNOWN}`
  const M = `/m/${UNKNOWN}`
  for (const [name, text, want] of [
    ['a workspace of the reader right before it', `discussion acme ${T}`, [txt('discussion acme '), acme(T)]],
    ['the workspace, then the address in brackets', `see acme (${T}).`, [txt('see acme ('), acme(T), txt(').')]],
    ['alone', T, [own(T)]],
    ['a message', `${M}, then`, [own(M, 'Message \u00b7 Home'), txt(', then')]],
    ['a message of a discussion', `${T}#${MSG}.`, [own(`${T}#${MSG}`, 'Message \u00b7 Home'), txt('.')]],
    ['twice in one line', `${T} and acme: ${M}`, [own(T), txt(' and acme: '), acme(M, 'Message \u00b7 Acme Oy')]],
    ['a workspace the reader is not in', `discussion other ${T}`, [txt('discussion other '), own(T)]],
    ['a word that is no workspace', `Source: ${T}`, [txt('Source: '), own(T)]],
    ['a channel named like a workspace', `#acme ${T}`, [txt('#acme '), own(T)]],
  ]) it(`links: ${name}`, () => assert.deepEqual(linkifyText(text, page()), want))

  it('stays as written: a host in front, a longer path, a query, an attribute, code, a link', () => {
    for (const s of [`${SITE}${T}`, `host.example${T}`, `/x${T}`, `${T}/edit`, `${T}?a=1`, `${T}0`, `<td title="${T}">`, '/t/abc']) assert.deepEqual(linkifyText(s, page()), [txt(s)])
    for (const s of [`\`${T}\``, '```\n' + T + '\n```', `[x](${T})`, `${ACME}${T}`]) assert.equal(linkifyMarkdown(s, page()), s)
  })

  it('a loaded row gives its place and its title; a title is never markup', () => {
    const index = page({ topics: [{ task_id: OTHER, channel: 'lobby', subject: 'a [b](javascript:x) <img src=x>\n"c"' }], messages: [channelMsg] })
    const at = `/channel/lobby?topic=${OTHER}`
    assert.deepEqual(linkifyText(`/t/${OTHER}`, index), [own(at, 'a [b](javascript:x) <img src=x> "c"')])
    const md = linkifyMarkdown(`/t/${OTHER}`, index)
    assert.ok(md.endsWith(`](${SITE}${at})`) && !/[<>"]|\]\(java/.test(md), md)
    assert.deepEqual(linkifyText(`/m/${MSG}`, index), [own(`/channel/lobby?topic=${TOPIC}#${MSG}`, 'Message \u00b7 Home')])
    assert.equal(linkifyText(T, page({ topics: [{ task_id: UNKNOWN, channel: 'x', subject: 'y'.repeat(90) }] }))[0].text, 'y'.repeat(79) + '\u2026')
  })

  it('a title the page read names the link, also in another workspace', () => {
    noteTitles([{ task_id: UNKNOWN, title: 'The plan' }])
    try {
      assert.deepEqual(linkifyText(`acme ${T}`, page()), [txt('acme '), acme(T, 'The plan')])
    } finally { idTitles.clear() }
  })

  it('tenant hosts off: one host, a relative link, the locale kept; no words, the address', () => {
    const off = page({ tenant: '', pathFor: (p) => '/fi' + p, labels: undefined })
    assert.deepEqual(linkifyText(`acme ${T}`, off), [txt('acme '), { ...link(T, '/fi' + T), title: '/fi' + T }])
  })
})

const source = (rel) => readFileSync(fileURLToPath(new URL(rel, import.meta.url)), 'utf8')

describe('the linker stays out of the first script', () => {
  it('code-blocks reaches it through the gate, and the plugin does not import the stores', () => {
    const blocks = source('../../src/utils/code-blocks.mjs')
    assert.match(blocks, /from '\.\/id-link-gate\.mjs'/)
    assert.doesNotMatch(blocks, /from '\.\/id-links\.mjs'/)
    const plugin = source('../../src/plugins/id-catalog.ts')
    assert.match(plugin, /import\('~\/utils\/id-catalog-install'\)/)
    assert.doesNotMatch(plugin, /from '~\/utils\/id-links/)
    assert.doesNotMatch(plugin, /stores\/flow/)
    assert.doesNotMatch(plugin, /parent-section/)
  })
})

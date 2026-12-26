// SPL-952: message kind badges. Every kind the hub accepts has a glyph, a
// word in all 19 locales.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync, readdirSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { MSG_KINDS, KIND_SETTER_ROLES, canSetKind, kindFailure, kindIcon } from '../../src/utils/msg-kind.mjs'
import { normalizeViewMessage } from '../../src/utils/view-api.mjs'
import { messageFromFrame } from '../../src/utils/live-ws.mjs'
import { buildErrorRecord } from '../../src/composables/errorJournal.mjs'
import { createEventShipper } from '../../src/utils/event-log.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const API_MSG = join(WUI, '../csi-spl-api/src/go/spool-hub-api/internal/msg/msg.go')
const ICONS = readFileSync(join(WUI, 'src/utils/uiIcons.ts'), 'utf8')
const LOCALES = join(WUI, 'i18n/locales')

describe('msg kinds (SPL-952)', () => {
  it('the WUI knows exactly the hub validKinds (spec 033 T025: the seven listed)', () => {
    const src = readFileSync(API_MSG, 'utf8')
    const block = src.match(/var validKinds = map\[string\]bool\{([\s\S]*?)\n\}/)
    assert.ok(block, 'validKinds block found in msg.go')
    const hub = [...block[1].matchAll(/"([a-z]+)": true/g)].map((m) => m[1])
    assert.equal(hub.length, 13)
    assert.deepEqual([...MSG_KINDS].sort(), hub.sort())
  })

  it('the picker lists the old six first, then the owner\'s seven (spec 033 K.2)', () => {
    assert.deepEqual(MSG_KINDS, ['msg', 'note', 'task', 'blocker', 'result', 'reject', 'feature', 'bug', 'alert', 'question', 'idea', 'decision', 'docs'])
  })

  it('every kind has a glyph in uiIcons', () => {
    for (const k of MSG_KINDS) {
      const icon = kindIcon(k)
      assert.ok(icon, `${k} has an icon`)
      assert.ok(ICONS.includes(`"${icon}": [`), `${icon} is in UI_ICON_PATHS`)
    }
    assert.equal(kindIcon('bogus'), '')
    assert.equal(kindIcon(undefined), '')
  })

  it('every locale names every kind', () => {
    const files = readdirSync(LOCALES).filter((f) => f.endsWith('.json'))
    assert.equal(files.length, 19)
    for (const f of files) {
      const d = JSON.parse(readFileSync(join(LOCALES, f), 'utf8'))
      for (const k of MSG_KINDS) assert.ok(d.feed.kind[k], `${f} feed.kind.${k}`)
      assert.equal(d.composer.kind_auto, undefined, `${f} the composer picker is gone`)
      for (const k of ['change', 'menu', 'failed']) assert.ok(d.feed.kind_set[k], `${f} feed.kind_set.${k}`)
      assert.ok(d.feed.kind_set.change.includes('{kind}'), `${f} feed.kind_set.change names the kind`)
    }
  })

  it('who may set a kind: the author, a biz_owner or an admin (the hub rule)', () => {
    const m = { msg_id: 'm1', from: 'HUM-1' }
    assert.equal(canSetKind(m, 'HUM-1', 'developer'), true)
    assert.equal(canSetKind(m, 'HUM-2', 'developer'), false)
    for (const r of KIND_SETTER_ROLES) assert.equal(canSetKind(m, 'HUM-2', r), true)
    assert.equal(canSetKind({ ...m, pending: true }, 'HUM-1', 'admin'), false)
    assert.equal(canSetKind({ from: 'HUM-1' }, 'HUM-1', 'admin'), false)
    const hub = readFileSync(join(WUI, '../csi-spl-api/src/go/spool-hub-api/internal/hub/message_kind.go'), 'utf8')
    assert.match(hub, /kindSetterRoles = map\[string\]bool\{rbac\.BizOwner: true, rbac\.Admin: true\}/)
  })

  it('nobody sets a kind in an archived discussion, and Unarchive gives it back (SPL-8561)', () => {
    const m = { msg_id: 'm1', task_id: 't1', parent_task_id: 'p1', from: 'HUM-1' }
    /* the open discussion's task while archived: a lobby card's thread is its
       msg_id, a reply's its task_id, a thread below it its parent_task_id */
    for (const archived of ['m1', 't1', 'p1']) {
      assert.equal(canSetKind(m, 'HUM-1', 'developer', archived), false, `the author, ${archived}`)
      for (const r of KIND_SETTER_ROLES) assert.equal(canSetKind(m, 'HUM-2', r, archived), false, `${r}, ${archived}`)
    }
    for (const live of ['', 'another-topic']) assert.equal(canSetKind(m, 'HUM-1', 'admin', live), true, `CONTROL ${live}`)
  })

  it('a 409 topic_archived says the same words but is no error event; any other failure is (SPL-8561)', () => {
    const shipped = (token) => {
      const err = Object.assign(new Error('spool 409'), { status: 409, token })
      const rec = buildErrorRecord(kindFailure(err, 'The type was not changed'))
      assert.equal(rec.message, 'The type was not changed')
      const s = createEventShipper({ client: {}, session: () => 'loading' })
      s.note(rec)
      return s.size()
    }
    assert.equal(shipped('topic_archived'), 0)
    for (const t of ['not_allowed', 'internal', undefined]) assert.equal(shipped(t), 1, `CONTROL ${t}`)
    for (const f of ['KindBadge', 'KindKeyHost']) {
      assert.match(readFileSync(join(WUI, `src/components/${f}.vue`), 'utf8'), /noteError\(kindFailure\(err, t\('feed\.kind_set\.failed'\)\)\)/, f)
    }
  })

  it('a kind set after sending wins over the envelope, on reload and live', () => {
    const env = { from_box: 'box-a', to_box: 'box-wui', msg: { msg_id: 'm1', kind: 'note', body: 'x' } }
    assert.equal(normalizeViewMessage({ env }).kind, 'note')
    const set = normalizeViewMessage({ env, kind: 'blocker', kind_set_by: 'HUM-1', kind_set_at: '2026-09-26T12:00:00Z' })
    assert.deepEqual([set.kind, set.kind_set_by], ['blocker', 'HUM-1'])
    const f = messageFromFrame({ type: 'message_edited', msg_id: 'm1', env, kind: 'task' })
    assert.equal(f.kind, 'task')
    assert.equal(messageFromFrame({ type: 'message_edited', env }).kind, 'note')
  })
})

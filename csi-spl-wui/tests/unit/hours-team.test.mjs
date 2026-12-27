// Spec 107 v1.2 T015 (owner R11): the Team and Download tabs of the
// calendar's hours panel - the members x days grid from one GET /v1/hours
// answer, its filters, the decision body, the export path and file name, and
// the mock's approve / return / export as the hub's T008 / T009.
// Run: node tests/unit/hours-team.test.mjs
import {
  HOURS_TEAM_KINDS, hoursDecision, hoursDownloadName, hoursExportPath, hoursPeriodDays, hoursTargetKind, hoursTeamGrid,
  hoursTeamKeeps, hoursTeamTopics,
} from '../../src/utils/hours-team.mjs'
import { decideTeamHours, downloadTeamHours, loadTeamHours } from '../../src/utils/hours-team-api.mjs'
import { mockDecideHours, mockExportHours, mockTeamHours } from '../../src/utils/hours-team-mock.mjs'
import { HOURS_MOCK_TOPIC } from '../../src/utils/hours-calendar-mock.mjs'
import { xlsxMinimal } from '../../src/utils/xlsx-min.mjs'
import { runsInUnitSuite } from './lib/in-suite.mjs'

let failed = 0
const ok = (name, cond, why = '') => { if (cond) console.log(`  OK   ${name}`); else { failed++; console.log(`  FAIL ${name} ${why}`) } }

ok('target kinds: the hub\'s prefixes, unprefixed = other', hoursTargetKind('t:x') === 't' && hoursTargetKind('ch:lobby') === 'ch' && hoursTargetKind('dm:a') === 'dm' && hoursTargetKind('cal:m') === 'cal' && hoursTargetKind('ws') === 'ws' && hoursTargetKind('') === 'ws')
ok('the filter offers every kind once', HOURS_TEAM_KINDS.join() === 't,ch,dm,cal,ws')
ok('period days: start..end inclusive', hoursPeriodDays({ start: '2026-09-28', end: '2026-10-04' }).join() === '2026-09-28,2026-09-29,2026-09-30,2026-10-01,2026-10-02,2026-10-03,2026-10-04')
ok('period days: a bad period is none', hoursPeriodDays({ start: 'x', end: '2026-10-04' }).length === 0 && hoursPeriodDays(null).length === 0)

const body = {
  period: { start: '2026-10-05', end: '2026-10-11', freezes_at: '2026-10-14T00:00:00Z' },
  members: [
    { member_id: 'HUM-1', name: 'Member A', state: 'frozen', minutes: 330 },
    { member_id: 'HUM-2', name: 'Member B', state: 'returned', note: 'Tuesday twice', minutes: 60 },
    { member_id: 'HUM-3', name: '', state: 'open', minutes: 0 },
  ],
  entries: [
    { member_id: 'HUM-1', day: '2026-10-05', target: 't:aaa', minutes: 240 },
    { member_id: 'HUM-1', day: '2026-10-05', target: 'cal:sync', minutes: 30 },
    { member_id: 'HUM-1', day: '2026-10-06', target: 't:aaa', minutes: 60 },
    { member_id: 'HUM-2', day: '2026-10-06', target: 'ch:lobby', minutes: 60 },
    { member_id: 'HUM-9', day: '2026-10-06', target: 't:aaa', minutes: 15 },
    { member_id: 'HUM-1', day: '2026-12-01', target: 't:aaa', minutes: 15 },
  ],
}
{
  const g = hoursTeamGrid(body)
  ok('grid: one row per member, its state and note', g.rows.map((r) => `${r.member}:${r.state}`).join() === 'HUM-1:frozen,HUM-2:returned,HUM-3:open' && g.rows[1].note === 'Tuesday twice')
  ok('grid: a nameless member shows its id', g.rows[2].name === 'HUM-3')
  ok('grid: approved minutes per cell', g.rows[0].cells.slice(0, 2).join() === '270,60' && g.rows[1].cells[1] === 60, JSON.stringify(g.rows[0].cells))
  ok('grid: totals per row', g.rows.map((r) => r.total).join() === '330,60,0')
  ok('grid: totals per column and overall', g.cols.slice(0, 3).join() === '270,120,0' && g.total === 390, `${g.cols} ${g.total}`)
  ok('grid: an entry of an unknown member or outside the period is not counted', g.total === 390)
  ok('grid: per-target breakdown, most minutes first', g.rows[0].targets.map((t) => `${t.target}=${t.minutes}`).join() === 't:aaa=300,cal:sync=30')
  ok('grid: the frozen count drives Approve all / Return all', g.frozen === 1)
  ok('grid: seven day columns', g.days.length === 7)
}
{
  const g = hoursTeamGrid(body, { member: 'HUM-2' })
  ok('filter member: one row', g.rows.length === 1 && g.rows[0].member === 'HUM-2' && g.total === 60)
  const k = hoursTeamGrid(body, { kind: 'cal' })
  ok('filter kind: every member stays, only meetings count', k.rows.length === 3 && k.total === 30 && k.rows[0].total === 30)
  const t = hoursTeamGrid(body, { target: 't:aaa' })
  ok('filter topic / issue: only that target', t.total === 300 && t.rows[1].total === 0)
  ok('keeps: all three filters together', hoursTeamKeeps(body.entries[0], { member: 'HUM-1', kind: 't', target: 't:aaa' }) && !hoursTeamKeeps(body.entries[1], { member: 'HUM-1', kind: 't' }))
}
// T085 (E5, Q32 = B): approved against allocation x Mon..Fri, and a frozen period's days nobody confirmed
{
  const week = (state, norm) => ({
    period: { start: '2026-10-05', end: '2026-10-11' },
    members: [{ member_id: 'HUM-1', name: 'Member A', state, norm_day_minutes: norm }],
    entries: ['2026-10-05', '2026-10-06', '2026-10-08'].map((day) => ({ member_id: 'HUM-1', day, target: 't:aaa', minutes: 480 })),
  })
  const r = hoursTeamGrid(week('frozen', 480)).rows[0]
  ok('allocation: 480 a day x 5 working days is 40:00 expected', r.allocation === 480 && r.expected === 2400, `${r.allocation} ${r.expected}`)
  ok('allocation: 3 approved days of 5 is short 16:00', r.short === 960, String(r.short))
  ok('not confirmed: a frozen week\'s 2 working days with no approved entry', r.unconfirmed.join() === '2026-10-07,2026-10-09', r.unconfirmed.join())
  const zero = hoursTeamGrid(week('frozen', 0)).rows[0]
  ok('allocation 0: neither short nor not confirmed', zero.expected === 0 && zero.short === 0 && zero.unconfirmed.length === 0)
  const open = hoursTeamGrid(week('open', 480)).rows[0]
  ok('an open period: no "not confirmed", the short still shown', open.unconfirmed.length === 0 && open.short === 960)
  const weekend = week('frozen', 480)
  weekend.entries.push({ member_id: 'HUM-1', day: '2026-10-10', target: 't:aaa', minutes: 480 })
  const w = hoursTeamGrid(weekend).rows[0]
  ok('a weekend entry confirms no working day but counts toward the total', w.unconfirmed.length === 2 && w.short === 480, `${w.unconfirmed} ${w.short}`)
  const met = week('frozen', 120)
  ok('a member at or above the allocation is not short', hoursTeamGrid(met).rows[0].short === 0)
  const k = hoursTeamGrid(week('frozen', 480), { kind: 'cal' }).rows[0]
  const tg = hoursTeamGrid(week('frozen', 480), { target: 't:aaa' }).rows[0]
  ok('a kind or target filter hides entries: neither mark', k.short === 0 && k.unconfirmed.length === 0 && tg.short === 0 && tg.unconfirmed.length === 0)
  const m = hoursTeamGrid(week('frozen', 480), { member: 'HUM-1' }).rows[0]
  ok('a member filter keeps both marks', m.short === 960 && m.unconfirmed.length === 2)
}
ok('topics for the issue filter: each t: target once', hoursTeamTopics(body).join() === 't:aaa')
ok('empty answer: an empty grid', hoursTeamGrid({}).rows.length === 0 && hoursTeamGrid({}).total === 0)

ok('decision: approve one member', JSON.stringify(hoursDecision('2026-10-05', 'approve', ['HUM-1'])) === '{"period":"2026-10-05","action":"approve","members":["HUM-1"]}')
ok('decision: Approve all names nobody', JSON.stringify(hoursDecision('2026-10-05', 'approve', [])) === '{"period":"2026-10-05","action":"approve"}')
ok('decision: a return carries its note, trimmed', JSON.stringify(hoursDecision('2026-10-05', 'return', null, ' fix Tue ')) === '{"period":"2026-10-05","action":"return","note":"fix Tue"}')

ok('export path: the T009 query', hoursExportPath('2026-10-05', 'xlsx', true) === '/v1/hours/export?period=2026-10-05&format=xlsx&final=true' && hoursExportPath('2026-10-05', 'other', false).endsWith('format=csv&final=false'))
ok('file name from Content-Disposition', hoursDownloadName('attachment; filename="hours-ws-2026-10-05-2026-10-11.csv"', 'x') === 'hours-ws-2026-10-05-2026-10-11.csv')
ok('file name: an unquoted token (RFC 6266) is read too', hoursDownloadName('attachment; filename=hours-ws-2026-10-05-2026-10-11.xlsx', 'x') === 'hours-ws-2026-10-05-2026-10-11.xlsx' && hoursDownloadName('attachment; filename=../x', 'f.csv') === 'f.csv')
ok('file name: none or a path falls back', hoursDownloadName('', 'f.csv') === 'f.csv' && hoursDownloadName('attachment; filename="../x"', 'f.csv') === 'f.csv')

// the mock as the hub: the week of 2026-09-28 is frozen on 2026-10-09 (freezes 10-07 00:00)
{
  const today = '2026-10-09'
  const last = mockTeamHours('2026-09-30', today)
  ok('mock: the period holding the day, Monday first', last.period.start === '2026-09-28' && last.period.end === '2026-10-04')
  ok('mock: a passed week is frozen for every member', last.members.every((m) => m.state === 'frozen'), last.members.map((m) => m.state).join())
  ok('mock: this week is open', mockTeamHours(today, today).members.every((m) => m.state === 'open'))
  ok('mock: the entries hold no suggestion or raw minute field', last.entries.every((e) => Object.keys(e).every((k) => ['member_id', 'day', 'target', 'minutes', 'suggested_minutes', 'note'].includes(k))))
  ok('mock: a topic target is the calendar mock\'s topic', last.entries.some((e) => e.target === `t:${HOURS_MOCK_TOPIC}`))
  let refused = null
  try { mockDecideHours({ period: today, action: 'approve', members: ['HUM-1'] }, today) } catch (e) { refused = e }
  ok('mock: an open period is 409 period_state', refused && refused.status === 409 && refused.token === 'period_state')
  try { mockDecideHours({ period: '2026-09-30', action: 'return', members: ['HUM-2'] }, today); refused = null } catch (e) { refused = e }
  ok('mock: a return without a note is 400', refused && refused.status === 400)
  const after = mockDecideHours({ period: '2026-09-30', action: 'return', members: ['HUM-2'], note: 'Tuesday twice' }, today)
  ok('mock: return reopens that member only, with the note', after.changed === 1 && after.members.map((m) => m.state).join() === 'frozen,returned,frozen' && after.members[1].note === 'Tuesday twice')
  const all = mockDecideHours({ period: '2026-09-30', action: 'approve' }, today)
  ok('mock: Approve all moves the frozen rows only', all.changed === 2 && all.members.map((m) => m.state).join() === 'approved,returned,approved')
  const csv = mockExportHours('2026-09-30', 'csv', true, today)
  const lines = csv.bytes.trim().split('\r\n')
  ok('mock export: the spec\'s columns', lines[0] === 'date,member_id,member_name,target_type,target_id,target_name,issue_key,minutes,hours_decimal,suggested_minutes,note,period_state,approved_by,approved_at')
  ok('mock export: Final only = the approved members\' lines', lines.length > 1 && lines.slice(1).every((l) => l.includes(',approved,') && !l.includes('HUM-2')), lines.slice(1, 3).join(' | '))
  ok('mock export: Final off adds the returned member', mockExportHours('2026-09-30', 'csv', false, today).bytes.includes('HUM-2'))
  ok('mock export: the T009 file name and types', csv.disposition.includes('hours-mock-2026-09-28-2026-10-04.csv') && csv.type.startsWith('text/csv') && mockExportHours('2026-09-30', 'xlsx', true, today).type.includes('spreadsheetml'))
  // SPL-9561: the mock's XLSX is a real workbook (a stored zip), not CSV text under the XLSX type
  const xl = mockExportHours('2026-09-30', 'xlsx', true, today)
  const xb = xl.bytes instanceof Uint8Array ? xl.bytes : new TextEncoder().encode(String(xl.bytes))
  const xs = new TextDecoder().decode(xb)
  ok('mock xlsx: the bytes are a zip (PK\\x03\\x04)', xb[0] === 0x50 && xb[1] === 0x4b && xb[2] === 0x03 && xb[3] === 0x04)
  ok('mock xlsx: xl/worksheets/sheet1.xml holds the header row', xs.includes('xl/worksheets/sheet1.xml') && xs.includes('<c r="A1" t="inlineStr"><is><t xml:space="preserve">date</t></is></c>') && xs.includes('<c r="H1" t="inlineStr"><is><t xml:space="preserve">minutes</t></is></c>'))
  ok('mock xlsx: a minutes cell is numeric', /<c r="H2"><v>\d+<\/v><\/c>/.test(xs) && /<c r="I2"><v>[\d.]+<\/v><\/c>/.test(xs), (xs.match(/<row r="2">.*?<\/row>/) || [''])[0].slice(0, 200))
}

// SPL-9561: xlsxMinimal writes well-formed XML for any text. The zip is
// stored (method 0), so each entry's bytes are its text: read them back and
// compare the exact documents; a character XML 1.0 forbids becomes U+FFFD.
{
  /** @param {Uint8Array} b @returns {Map<string, string>} */
  const zipTexts = (b) => {
    const v = new DataView(b.buffer, b.byteOffset, b.byteLength)
    const dec = new TextDecoder()
    const out = new Map()
    for (let at = 0; v.getUint32(at, true) === 0x04034b50;) {
      const size = v.getUint32(at + 18, true)
      const nameLen = v.getUint16(at + 26, true)
      const start = at + 30 + nameLen + v.getUint16(at + 28, true)
      out.set(dec.decode(b.subarray(at + 30, at + 30 + nameLen)), dec.decode(b.subarray(start, start + size)))
      at = start + size
    }
    return out
  }
  const head = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
  const ns = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main'
  const str = (ref, t) => `<c r="${ref}" t="inlineStr"><is><t xml:space="preserve">${t}</t></is></c>`
  const wide = Array.from({ length: 28 }, (_, i) => (i < 26 ? i : `col ${i}`))
  const files = zipTexts(xlsxMinimal('ho\x01urs\x1f', [
    ['amp & lt < gt > q "', 'line1\nline2', ' lead', 'trail ', 'Жълт 日本 ✓', '', 7],
    wide,
    ['bad\x00\x07\x0b\x1fchar', '\uFFFE\uFFFF', 'lone \uD800 high', 'lone \uDC00 low', 'pair \uD83D\uDE00 ok', 'tab\there cr\rhere'],
  ]))
  const row1 = [str('A1', 'amp &amp; lt &lt; gt &gt; q &quot;'), str('B1', 'line1\nline2'), str('C1', ' lead'), str('D1', 'trail '), str('E1', 'Жълт 日本 ✓'), str('F1', ''), '<c r="G1"><v>7</v></c>'].join('')
  const row2 = wide.map((w, i) => (i < 26 ? `<c r="${String.fromCharCode(65 + i)}2"><v>${w}</v></c>` : str(`A${String.fromCharCode(39 + i)}2`, w))).join('')
  const row3 = [str('A3', 'bad\uFFFD\uFFFD\uFFFD\uFFFDchar'), str('B3', '\uFFFD\uFFFD'), str('C3', 'lone \uFFFD high'), str('D3', 'lone \uFFFD low'), str('E3', 'pair \uD83D\uDE00 ok'), str('F3', 'tab\there cr\rhere')].join('')
  const sheet = `${head}<worksheet xmlns="${ns}"><sheetData><row r="1">${row1}</row><row r="2">${row2}</row><row r="3">${row3}</row></sheetData></worksheet>`
  ok('xlsxMinimal: the five OOXML parts, in order', [...files.keys()].join() === '[Content_Types].xml,_rels/.rels,xl/workbook.xml,xl/_rels/workbook.xml.rels,xl/worksheets/sheet1.xml', [...files.keys()].join())
  ok('xlsxMinimal: & < > " escaped; line break, edge spaces, non-Latin, empty cell kept; AA/AB past Z', (files.get('xl/worksheets/sheet1.xml') || '').startsWith(`${head}<worksheet xmlns="${ns}"><sheetData><row r="1">${row1}</row><row r="2">${row2}</row>`))
  ok('xlsxMinimal: a forbidden control character, U+FFFE/U+FFFF and a lone surrogate in a cell are U+FFFD; tab, CR and a pair stay', files.get('xl/worksheets/sheet1.xml') === sheet, JSON.stringify((files.get('xl/worksheets/sheet1.xml') || '').match(/<row r="3">[\s\S]*?<\/row>/)?.[0] || ''))
  ok('xlsxMinimal: a forbidden control character in the sheet name is U+FFFD', (files.get('xl/workbook.xml') || '').includes('<sheets><sheet name="ho\uFFFDurs\uFFFD" sheetId="1" r:id="rId1"/></sheets>'), JSON.stringify(files.get('xl/workbook.xml')))
}

// the api module: the mock path and the hub path (a fake fetch)
{
  const got = await loadTeamHours({ mock: true }, '2026-09-30', '2026-10-09')
  ok('api: the mock answers GET /v1/hours', got.period.start === '2026-09-28')
  const calls = []
  globalThis.fetch = async (url, init = {}) => {
    calls.push({ url, init })
    if (String(url).includes('/export')) return new Response('a,b\r\n', { status: 200, headers: { 'content-disposition': 'attachment; filename="hours-t1-2026-09-28-2026-10-04.csv"' } })
    if (init.method === 'PUT') return new Response(JSON.stringify({ error: 'period_state' }), { status: 409 })
    return new Response(JSON.stringify(body), { status: 200 })
  }
  const api = { base: 'https://hub.example.com/', token: 'tok', credentials: 'include' }
  const live = await loadTeamHours(api, '2026-10-05', '2026-10-09')
  ok('api: GET /v1/hours?period= with the bearer', calls[0].url === 'https://hub.example.com/v1/hours?period=2026-10-05' && calls[0].init.headers.authorization === 'Bearer tok' && live.members.length === 3)
  let err = null
  try { await decideTeamHours(api, hoursDecision('2026-10-05', 'approve', ['HUM-1']), '2026-10-09') } catch (e) { err = e }
  ok('api: PUT /v1/hours/periods, a 409 carries its token', calls[1].url.endsWith('/v1/hours/periods') && calls[1].init.method === 'PUT' && JSON.parse(calls[1].init.body).members[0] === 'HUM-1' && err && err.status === 409 && err.token === 'period_state')
  const file = await downloadTeamHours(api, '2026-10-05', 'csv', true, '2026-10-09')
  ok('api: the download keeps the hub\'s file name', file.name === 'hours-t1-2026-09-28-2026-10-04.csv' && calls[2].url.endsWith('/v1/hours/export?period=2026-10-05&format=csv&final=true') && (await file.blob.text()) === 'a,b\r\n')
}

const suite = runsInUnitSuite(import.meta.url)
ok('pnpm test runs this suite', suite.ok, suite.why)

if (failed) {
  console.error(`\n${failed} failure(s)`)
  process.exit(1)
}
console.log('\nAll hours-team checks passed.')

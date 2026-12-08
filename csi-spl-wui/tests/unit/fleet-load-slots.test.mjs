// Fleet load time slots (rdb 0362, spec 074 section 14): the slot in force
// on the UTC clock, the night draft to the PATCH `slots` (and back), the
// card's night check, and the mock hub that refuses what the hub refuses.
// Run: node tests/unit/fleet-load-slots.test.mjs
import {
  FLEET_DAY_FROM,
  FLEET_NIGHT_FROM,
  fleetNightEmpty,
  fleetNightOf,
  fleetSlotAt,
  fleetSlotsOk,
  fleetSlotsPatch,
  fleetSlotsWire,
} from '../../src/utils/fleet-load-slots.mjs'
import {
  FLEET_OPERATOR_KEY,
  fleetLoadPatchBody,
  fleetNightOk,
  mockFleetRead,
  mockFleetWrite,
  normalizeFleetLoad,
} from '../../src/utils/fleet-load.mjs'
import { runsInUnitSuite } from './lib/in-suite.mjs'

let failed = 0
const ok = (name, cond, why = '') => { if (cond) console.log(`  OK   ${name}`); else { failed++; console.log(`  FAIL ${name} ${why}`) } }

console.log('fleet-load-slots')

const utc = (hhmm) => new Date(`2026-12-08T${hhmm}:00Z`)
const empty = { low: '', high: '', runnerCpuPct: '', runnerCpus: '', boxes: [] }
const night = { low: 80, high: 95, runnerCpuPct: '', runnerCpus: 4, boxes: [{ box: 'box-s', low: 85, high: 98, aim: 90 }] }
const wire = fleetSlotsWire(night)

ok('the card slots are day 08:00-20:00 and night 20:00-08:00', FLEET_DAY_FROM === '08:00' && FLEET_NIGHT_FROM === '20:00')
ok('slot at 09:00 UTC is day, at 21:00 and 03:00 night, at 20:00 night, at 08:00 day',
  fleetSlotAt(wire, utc('09:00')) === 'day' && fleetSlotAt(wire, utc('21:00')) === 'night' &&
  fleetSlotAt(wire, utc('03:00')) === 'night' && fleetSlotAt(wire, utc('20:00')) === 'night' && fleetSlotAt(wire, utc('08:00')) === 'day')
ok('no slots: no slot in force', fleetSlotAt([], utc('21:00')) === '' && fleetSlotAt(null, utc('21:00')) === '')

ok('wire: day has no values, night carries only its own', JSON.stringify(wire) === JSON.stringify([
  { name: 'day', from: '08:00', to: '20:00' },
  { name: 'night', from: '20:00', to: '08:00', low: 80, high: 95, runner_cpus: 4, boxes: { 'box-s': { low: 85, high: 98, aim: 90 } } },
]), JSON.stringify(wire))
ok('wire: a night with no value of its own is null (no slots)', fleetSlotsWire(empty) === null && fleetNightEmpty(empty))
const back = fleetNightOf(wire)
ok('night of the wire round-trips', back.low === 80 && back.high === 95 && back.runnerCpuPct === '' && back.runnerCpus === 4 &&
  back.boxes.length === 1 && back.boxes[0].aim === 90, JSON.stringify(back))
ok('night of no slots is empty', fleetNightEmpty(fleetNightOf([])))

ok('patch: unchanged slots send nothing', fleetSlotsPatch(wire, back) === undefined && fleetSlotsPatch([], empty) === undefined)
ok('patch: a new night sends both slots', JSON.stringify(fleetSlotsPatch([], night)) === JSON.stringify(wire))
ok('patch: emptying the night sends null', fleetSlotsPatch(wire, empty) === null)
ok('patch: a changed night value sends the slots', fleetSlotsPatch(wire, { ...back, high: 96 })[1].high === 96)

const base = { low: 50, high: 75 }
ok('check: the card slots pass', fleetSlotsOk(wire, base) && fleetSlotsOk(null, base) && fleetSlotsOk([], base))
ok('CONTROL check: a gap, an overlap, one slot, a duplicate name, a bad clock and low >= high are refused',
  !fleetSlotsOk([{ name: 'day', from: '08:00', to: '19:00' }, { name: 'night', from: '20:00', to: '08:00' }], base) &&
  !fleetSlotsOk([{ name: 'day', from: '08:00', to: '21:00' }, { name: 'night', from: '20:00', to: '08:00' }], base) &&
  !fleetSlotsOk([{ name: 'day', from: '08:00', to: '20:00' }], base) &&
  !fleetSlotsOk([{ name: 'day', from: '08:00', to: '20:00' }, { name: 'day', from: '20:00', to: '08:00' }], base) &&
  !fleetSlotsOk([{ name: 'day', from: '8:00', to: '20:00' }, { name: 'night', from: '20:00', to: '8:00' }], base) &&
  !fleetSlotsOk([{ name: 'day', from: '08:00', to: '20:00', low: 80 }, { name: 'night', from: '20:00', to: '08:00' }], base))

ok('card check: night own values in range, low < high on the values in force', fleetNightOk(night, { low: 50, high: 75 }) &&
  fleetNightOk(empty, { low: 50, high: 75 }))
ok('card check: a night with no mark of its own leaves a bad day band (80 / 70) to the day check and the hub (e2e case 5)',
  fleetNightOk(empty, { low: 80, high: 70 }))
ok('CONTROL card check: night low 80 over the day high 75 with no night high is refused; a bad night band too',
  !fleetNightOk({ ...empty, low: 80 }, { low: 50, high: 75 }) &&
  !fleetNightOk({ ...empty, boxes: [{ box: 'box-s', low: 90, high: 80 }] }, { low: 50, high: 75 }) &&
  !fleetNightOk({ ...empty, runnerCpuPct: 101 }, { low: 50, high: 75 }))

const view = normalizeFleetLoad({ low: 50, high: 75, box_order: [], slots: wire, slot: 'night', stored: {}, defaults: {} })
ok('reader: slots, the slot in force and the night draft', view.slot === 'night' && view.slots.length === 2 && view.night.high === 95)
const draft = { low: 50, high: 75, boxOrder: [], resetLow: false, resetHigh: false, resetOrder: false, night: { ...view.night, low: 70 } }
const body = fleetLoadPatchBody(view, draft)
ok('patch body: a night edit sends slots only', Object.keys(body).join() === 'slots' && body.slots[1].low === 70, JSON.stringify(body))
ok('patch body: no night in the draft (the box page) sends no slots',
  !('slots' in fleetLoadPatchBody(view, { ...draft, night: undefined })))

{
  const mem = new Map()
  const store = { getItem: (k) => (mem.has(k) ? mem.get(k) : null), setItem: (k, v) => mem.set(k, String(v)) }
  store.setItem(FLEET_OPERATOR_KEY, '1')
  const saved = mockFleetWrite({ slots: wire }, store)
  const read = normalizeFleetLoad(mockFleetRead(store))
  ok('mock: slots are stored and read back', saved.slots.length === 2 && read.night.high === 95 && read.slots[1].runner_cpus === 4)
  let refused = false
  try { mockFleetWrite({ slots: [{ name: 'day', from: '08:00', to: '19:00' }, { name: 'night', from: '20:00', to: '08:00' }] }, store) } catch { refused = true }
  ok('mock: a gap is 400 and leaves the slots', refused && normalizeFleetLoad(mockFleetRead(store)).night.high === 95)
  const cleared = mockFleetWrite({ slots: null }, store)
  ok('mock: null resets the slots', cleared.slots.length === 0 && cleared.slot === '')
}

const suite = runsInUnitSuite(import.meta.url)
ok('pnpm test runs this suite', suite.ok, suite.why)

if (failed) {
  console.error(`\n${failed} failure(s)`)
  process.exit(1)
}
console.log('\nAll fleet-load-slots checks passed.')

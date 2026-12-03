// Stop a paused agent after N minutes, WUI side (SPL-7187, spec 179 3.3.2
// step 5; owner HUM-10, t1 8ed88c16: "let's put 17 minutes", "configurable
// in the workspace settings level"): the hub's registered key
// pause_stop_after_min (store/pause_stop.go: default 17, 1..1440) and the
// mock hub's check of it.
// Run: node tests/unit/pause-stop-setting.test.mjs
import { PAUSE_STOP_DEFAULT, PAUSE_STOP_KEY, PAUSE_STOP_RANGE, pauseStopOf, pauseStopPatch, pauseStopValid } from '../../src/utils/pause-stop-settings.mjs'
import { createMockTenant } from '../../src/utils/tenant-settings-mock.mjs'
import { runsInUnitSuite } from './lib/in-suite.mjs'

let failed = 0
const ok = (name, cond, why = '') => { if (cond) console.log(`  OK   ${name}`); else { failed++; console.log(`  FAIL ${name} ${why}`) } }
const throws = (fn, token) => { try { fn(); return false } catch (e) { return e.token === token } }
const same = (a, b) => JSON.stringify(a) === JSON.stringify(b)

console.log('pause-stop: the setting')
ok('the key is the hub registry (store/pause_stop.go)', PAUSE_STOP_KEY === 'pause_stop_after_min')
ok('default 17, range 1..1440', PAUSE_STOP_DEFAULT === 17 && same(PAUSE_STOP_RANGE, { min: 1, max: 1440 }))
ok('no settings map = the default', pauseStopOf(undefined) === 17)
ok('a stored value is read', pauseStopOf({ [PAUSE_STOP_KEY]: 25 }) === 25)
ok('CONTROL: junk, 0 and 1441 read as the default', pauseStopOf({ [PAUSE_STOP_KEY]: 'x' }) === 17 && pauseStopOf({ [PAUSE_STOP_KEY]: 0 }) === 17 && pauseStopOf({ [PAUSE_STOP_KEY]: 1441 }) === 17)
ok('valid: 1, 17, 1440', pauseStopValid(1) && pauseStopValid(17) && pauseStopValid(1440))
ok('CONTROL: invalid: 0, -1, 1441, 2.5, "17"', !pauseStopValid(0) && !pauseStopValid(-1) && !pauseStopValid(1441) && !pauseStopValid(2.5) && !pauseStopValid('17'))
ok('patch: a change', same(pauseStopPatch(17, 25), { [PAUSE_STOP_KEY]: 25 }))
ok('patch: the input as text', same(pauseStopPatch(17, '5'), { [PAUSE_STOP_KEY]: 5 }))
ok('CONTROL: patch: unchanged, 0 or out of range sends nothing', same(pauseStopPatch(17, 17), {}) && same(pauseStopPatch(17, 0), {}) && same(pauseStopPatch(17, 2000), {}) && same(pauseStopPatch(17, ''), {}))

console.log('pause-stop: the mock hub')
const m = createMockTenant()
ok('the mock reads the default of pause-stop-settings.mjs', m.settings().settings[PAUSE_STOP_KEY] === PAUSE_STOP_DEFAULT)
m.patch({ settings: { [PAUSE_STOP_KEY]: 25 } })
ok('the mock stores 25', m.settings().settings[PAUSE_STOP_KEY] === 25)
ok('CONTROL: the mock refuses 0 as bad_setting (the stop is never off)', throws(() => m.patch({ settings: { [PAUSE_STOP_KEY]: 0 } }), 'bad_setting'))
ok('CONTROL: the mock refuses 1441 as bad_setting', throws(() => m.patch({ settings: { [PAUSE_STOP_KEY]: 1441 } }), 'bad_setting'))
m.patch({ settings: { [PAUSE_STOP_KEY]: PAUSE_STOP_RANGE.max } })
ok('the mock takes the top of the range (its copy of the range is pause-stop-settings.mjs\'s)', m.settings().settings[PAUSE_STOP_KEY] === PAUSE_STOP_RANGE.max)
m.patch({ settings: { [PAUSE_STOP_KEY]: null } })
ok('null resets it to the default', m.settings().settings[PAUSE_STOP_KEY] === 17)
ok('the blocker key keeps its own range (0 is off there)', (() => { m.patch({ settings: { 'blocker.issue_after_minutes': 0 } }); return m.settings().settings['blocker.issue_after_minutes'] === 0 })())

const suite = runsInUnitSuite(import.meta.url)
ok('pnpm test runs this suite', suite.ok, suite.why)

if (failed) {
  console.error(`\n${failed} failure(s)`)
  process.exit(1)
}
console.log('\nAll pause-stop-setting checks passed.')

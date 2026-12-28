// SPL-7851: "Connect my computer" (Settings -> Keys): the one line a member
// pastes on her own computer, built from her own mint (POST /v1/me/box-install).
//
// Run: node tests/unit/my-box-install.test.mjs
import { spawnSync } from 'node:child_process'
import { myBoxLine } from '../../src/utils/my-box-install.mjs'
import { runsInUnitSuite } from './lib/in-suite.mjs'

let failed = 0
const ok = (name, cond, why = '') => { if (cond) console.log(`  OK   ${name}`); else { failed++; console.log(`  FAIL ${name} ${why}`) } }
console.log('my-box-install')
const tok = 'spj1.csitea.' + 'A'.repeat(43)
const o = { origin: 'https://csitea.example.com/', hub: 'https://api.example.com', token: tok, box: 'hum-10-pc-3f9a' }
const line = myBoxLine(o)
ok('one line, the installer from this site, the token in the environment of bash (never the URL), the hub and the box',
  line === `curl -fsSL https://csitea.example.com/agent-install.sh | SPOOL_JOIN_TOKEN='${tok}' bash -s -- --hub https://api.example.com --box hum-10-pc-3f9a`, line)
for (const box of ['', undefined]) {
  ok(`SPL-9882 a token bound to no machine (box ${JSON.stringify(box)}): the same line with no --box, the installer names the machine`,
    myBoxLine({ ...o, box }) === line.replace(' --box hum-10-pc-3f9a', ''), myBoxLine({ ...o, box }))
}
ok('the line is valid bash', spawnSync('bash', ['-n'], { input: line, encoding: 'utf8' }).status === 0)
ok('no newline: one paste, one Enter', !line.includes('\n'))
ok('CONTROL the token is never in a URL', !/https?:\/\/[^ ]*spj1/.test(line))
for (const [what, bad] of [['token', { token: "spj1.x.'$(id)'" }], ['box', { box: 'Box X' }], ['hub', { hub: 'http://api.example.com' }], ['origin', { origin: 'javascript:alert(1)' }]]) {
  ok(`a bad ${what} makes no line`, myBoxLine({ ...o, ...bad }) === '')
}
ok('http only for localhost (the lde)', myBoxLine({ ...o, hub: 'http://localhost:8080', origin: 'http://localhost:3000' }) !== '')
const suite = runsInUnitSuite(import.meta.url)
ok('pnpm test runs this suite', suite.ok, suite.why)
if (failed) { console.log(`my-box-install: ${failed} FAILED`); process.exit(1) }
console.log('my-box-install: all passed')

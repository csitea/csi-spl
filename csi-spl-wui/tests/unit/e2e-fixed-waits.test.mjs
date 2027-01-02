// A limit for fixed waiting times in the browser tests (SPL-10443, spec 016).
// A fixed wait sleeps N ms whatever the page does: a loaded runner outlasts it,
// an idle one wastes it. This counts them per file under tests/e2e:
//
//   • `new Promise((r) => setTimeout(r, N))`, also inside p.evaluate()
//   • each call of a helper that only does that (sleep, pause, settle, ...),
//     declared in the file or imported from ./lib
//   • `waitForTimeout(N)` and `setTimeout(N)` of node:timers/promises
//
// No fixed wait: a sleep in a polling loop (while, do, or a `for (;;)` that can
// end early), a timeout raced against an event, a comment, a string. A stub that
// plays a slow peer with such a promise does count: the code looks the same.
//
// e2e-fixed-waits-baseline.json holds today's number per file. It may only go
// down: a file above its number fails, and a file below it fails until the
// number is lowered too. A file that is not listed may hold NEW_FILE_LIMIT.
//
// Run: node tests/unit/e2e-fixed-waits.test.mjs
//      E2E_WAITS_PRINT=1 node tests/unit/e2e-fixed-waits.test.mjs   # print today's numbers
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync, readdirSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import ts from 'typescript'

const HERE = dirname(fileURLToPath(import.meta.url))
const E2E = join(HERE, '../e2e')
const LIST = 'tests/unit/e2e-fixed-waits-baseline.json'
const NEW_FILE_LIMIT = 2

const some = (n, test) => test(n) || Boolean(ts.forEachChild(n, (c) => some(c, test) || undefined))
const isCallOf = (n, names) => ts.isCallExpression(n) && ts.isIdentifier(n.expression) && names.has(n.expression.text)

// `new Promise((r) => setTimeout(r, N))`: r is used once, by the timer. Used
// twice (an event may also resolve it), it is a wait with a timeout.
function isTimerPromise(n) {
  if (!ts.isNewExpression(n) || n.expression.getText() !== 'Promise') return false
  const fn = n.arguments?.[0]
  const r = fn && ts.isFunctionLike(fn) && fn.parameters[0]?.name.getText()
  if (!r) return false
  let uses = 0
  let timed = false
  some(fn.body, (c) => {
    if (ts.isIdentifier(c) && c.text === r) uses++
    if (isCallOf(c, new Set(['setTimeout'])) && c.arguments[0]) {
      const cb = c.arguments[0]
      const inner = ts.isArrowFunction(cb) ? cb.body : cb
      timed ||= inner.getText() === r || isCallOf(inner, new Set([r]))
    }
    return false
  })
  return timed && uses === 1
}

// A wait of a helper, not of a longer function: no block of steps on the way.
const onlyWaits = (n, test) => test(n)
  || (!(ts.isBlock(n) && n.statements.length > 1) && Boolean(ts.forEachChild(n, (c) => onlyWaits(c, test) || undefined)))
// The one expression a named function is made of, or null.
function soleExpression(fn) {
  if (!fn.body || !ts.isBlock(fn.body)) return fn.body ?? null
  const [s, more] = fn.body.statements
  return s && !more && (ts.isReturnStatement(s) || ts.isExpressionStatement(s)) ? s.expression ?? null : null
}
const nameOf = (fn) => (ts.isFunctionDeclaration(fn) ? fn.name?.text : ts.isVariableDeclaration(fn.parent) && fn.parent.name.getText()) || null

const isSite = (n, helpers) => isTimerPromise(n) || isCallOf(n, helpers)
  || (ts.isCallExpression(n) && ts.isPropertyAccessExpression(n.expression) && n.expression.name.text === 'waitForTimeout')

// A loop that can end early waits for a condition; `for (x of xs)` and a plain
// counter only repeat the sleep.
function isPolling(loop) {
  if (ts.isWhileStatement(loop) || ts.isDoStatement(loop)) return true
  if (!ts.isForStatement(loop)) return false
  if (!loop.condition || some(loop.condition, (c) => c.kind === ts.SyntaxKind.AmpersandAmpersandToken)) return true
  const exits = (n) => ts.isBreakStatement(n) || ts.isReturnStatement(n)
    || (!ts.isFunctionLike(n) && Boolean(ts.forEachChild(n, (c) => exits(c) || undefined)))
  return exits(loop.statement)
}

function isExempt(site, helpers) {
  let loop = null
  let own = true // still in the function the site is written in
  let only = true // no block with other steps around it yet
  for (let n = site.parent; n; n = n.parent) {
    if (own && !loop && ts.isIterationStatement(n, false)) loop = n
    if (ts.isCallExpression(n) && n.expression.getText() === 'Promise.race') return true
    if (ts.isBlock(n) && n.statements.length > 1) only = false
    if (!ts.isFunctionLike(n)) continue
    if (only && helpers.has(nameOf(n)) && soleExpression(n)) return true // counted at its calls
    own = false
  }
  return Boolean(loop && isPolling(loop))
}

// libHelpers: '<file>.mjs' of tests/e2e/lib -> the helper names it declares.
export function fixedWaits(text, libHelpers = new Map()) {
  const sf = ts.createSourceFile('x.mjs', text, ts.ScriptTarget.Latest, true, ts.ScriptKind.JS)
  const helpers = new Set()
  const fns = []
  some(sf, (n) => {
    if (ts.isFunctionLike(n) && nameOf(n)) fns.push(n)
    if (ts.isImportDeclaration(n)) {
      const from = n.moduleSpecifier.text
      const known = /^(node:)?timers\/promises$/.test(from) ? new Set(['setTimeout']) : libHelpers.get(from.split('/').pop())
      for (const e of n.importClause?.namedBindings?.elements ?? []) {
        if (known?.has((e.propertyName ?? e.name).text)) helpers.add(e.name.text)
      }
    }
    return false
  })
  for (let before = -1; before !== helpers.size;) { // a helper may call a helper
    before = helpers.size
    for (const f of fns) {
      const e = soleExpression(f)
      if (e && onlyWaits(e, (n) => isSite(n, helpers) && !isExempt(n, helpers))) helpers.add(nameOf(f))
    }
  }
  let count = 0
  some(sf, (n) => { if (isSite(n, helpers) && !isExempt(n, helpers)) count++; return false })
  return { count, helpers }
}

function countAll() {
  const read = (f) => readFileSync(join(E2E, f), 'utf8')
  const files = readdirSync(E2E, { recursive: true }).filter((f) => f.endsWith('.mjs')).sort()
  const lib = new Map(files.filter((f) => f.startsWith('lib/')).map((f) => [f.slice(4), fixedWaits(read(f)).helpers]))
  return new Map(files.map((f) => [f, fixedWaits(read(f), lib).count]))
}

// One line per file that breaks the limit; [] when all is well.
export function problems(counts, list) {
  const out = []
  for (const [f, n] of counts) {
    const limit = list[f] ?? NEW_FILE_LIMIT
    if (n > limit) out.push(`tests/e2e/${f}: ${n} fixed waits, limit ${limit}. Wait for the condition instead: waitForSelector, waitForFunction, or a loop that ends when it holds.`)
    else if (n < list[f]) out.push(`tests/e2e/${f}: ${n} fixed waits, listed ${list[f]}. Good: ${n ? `lower its number to ${n}` : 'delete its line'} in ${LIST}.`)
  }
  for (const f of Object.keys(list)) {
    if (!counts.has(f)) out.push(`tests/e2e/${f}: listed in ${LIST} but gone. Delete its line; if the file was renamed, move its number to the new name.`)
  }
  return out
}

if (process.env.E2E_WAITS_PRINT) {
  console.log(JSON.stringify(Object.fromEntries([...countAll()].filter(([, n]) => n)), null, 2))
  process.exit(0)
}

const SLEEP = 'const sleep = (ms) => new Promise((r) => setTimeout(r, ms))\n'
const count = (text, lib) => fixedWaits(text, lib).count

describe('what is a fixed wait', () => {
  const cases = [
    ['a bare timer promise', 'await new Promise((r) => setTimeout(r, 500))', 1],
    ['one inside the page', 'await p.evaluate(() => new Promise((r) => setTimeout(() => r(1), 500)))', 1],
    ['helper calls, not the helper', `${SLEEP}await sleep(1); await sleep(2)`, 2],
    ['a helper that calls a helper', `${SLEEP}const settle = () => sleep(300)\nawait settle(); await settle()`, 2],
    ['a helper with a block body', 'async function nap(ms) { await new Promise((r) => setTimeout(r, ms)) }\nawait nap(5)', 1],
    ['a longer function counts once, not per call', `${SLEEP}const open = async (p) => { await p.goto(U); await sleep(9) }\nopen(a); open(b)`, 1],
    ['a method is counted where it is written', `${SLEEP}const o = { settle() { return sleep(3) } }\nawait o.settle()`, 1],
    ['waitForTimeout', 'await page.waitForTimeout(100)', 1],
    ['timers/promises, renamed', "import { setTimeout as nap } from 'node:timers/promises'\nawait nap(5)", 1],
    ['a repeat over a list', `${SLEEP}for (const w of widths) { await go(w); await sleep(9) }`, 1],
    ['a plain counter', `${SLEEP}for (let i = 0; i < 5; i++) { await press(); await sleep(9) }`, 1],
    ['a while loop polls', `${SLEEP}while (!(await done())) await sleep(50)`, 0],
    ['a counter that stops early polls', `${SLEEP}for (let i = 0; i < 9 && !ok; i++) { await sleep(50); ok = await done() }`, 0],
    ['a loop with a return polls', `${SLEEP}async function until() { for (let i = 0; i < 9; i++) { if (await done()) return true; await sleep(50) } }`, 0],
    ['a return in a callback does not end the loop', `${SLEEP}for (let i = 0; i < 9; i++) { a.map((x) => { return x }); await sleep(50) }`, 1],
    ['a timeout raced against an event', 'await Promise.race([tab, new Promise((r) => setTimeout(r, 900))])', 0],
    ['an event with a timeout', "new Promise((r) => { ws.on('open', r); setTimeout(r, 900) })", 0],
    ['a comment and a string', `${SLEEP}// await sleep(500)\n/* await sleep(1) */ const s = 'await sleep(5)'`, 0],
  ]
  for (const [name, text, want] of cases) it(`${name}: ${want}`, () => assert.equal(count(text), want))

  it('a helper imported from ./lib counts at its calls', () => {
    const lib = new Map([['proof.mjs', new Set(['sleep'])]])
    assert.equal(count("import { need, sleep as nap } from './lib/proof.mjs'\nneed(1); await nap(5)", lib), 1)
  })
})

describe('the limit', () => {
  const at = (n) => new Map([['a.test.mjs', n]])
  it('at its number: passes', () => assert.deepEqual(problems(at(3), { 'a.test.mjs': 3 }), []))
  it('one more names the file, the count, the limit and the better way', () =>
    assert.match(problems(at(4), { 'a.test.mjs': 3 })[0], /a\.test\.mjs: 4 fixed waits, limit 3\. Wait for the condition/))
  it('one less asks for the lower number', () => assert.match(problems(at(2), { 'a.test.mjs': 3 })[0], /lower its number to 2/))
  it('none left asks for the line to go', () => assert.match(problems(at(0), { 'a.test.mjs': 3 })[0], /delete its line/))
  it('a new file has the small limit', () => {
    assert.deepEqual(problems(at(NEW_FILE_LIMIT), {}), [])
    assert.match(problems(at(NEW_FILE_LIMIT + 1), {})[0], /limit 2/)
  })
  it('a renamed file moves its number', () => assert.match(problems(at(1), { 'a.test.mjs': 1, 'old.mjs': 5 })[0], /old\.mjs: listed .* but gone/))
})

describe('tests/e2e today', () => {
  it('every file is at its number', () => {
    const counts = countAll()
    assert.ok(counts.size > 100, `only ${counts.size} files read under tests/e2e`)
    const bad = problems(counts, JSON.parse(readFileSync(join(HERE, '../..', LIST), 'utf8')))
    assert.equal(bad.length, 0, `\n${bad.join('\n')}`)
  })
})

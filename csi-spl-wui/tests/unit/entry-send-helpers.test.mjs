// SPL-9775 (spec 027, lazy-load-batch2 section 6): a helper only lazy code
// calls must not sit in a file the entry chunk needs for something else: the
// bundler keeps the whole export set of a file in one chunk, so it rides the
// first download (ci_initial_gzip_kb). Eleven such helpers left three files.
//
// The closure walked here is the entry's own: app.vue, the plugins, the
// middleware and src/app, through static imports. Layouts and pages are chunks
// of their own. The built proof is perf-budget.py's ci_initial_gzip_kb.
//
// Run: node --test tests/unit/entry-send-helpers.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { existsSync, readFileSync, readdirSync } from 'node:fs'
import { dirname, join, relative } from 'node:path'
import { fileURLToPath } from 'node:url'

const SRC = fileURLToPath(new URL('../../src', import.meta.url))
const IMPORT = /^(?:import|export)\s+(?!type\b)(?:[^'"]*?\sfrom\s+)?['"]([~.@][^'"]*)['"]/gm

function resolve(from, spec) {
  const p = /^[~@]\//.test(spec) ? join(SRC, spec.slice(2)) : join(dirname(from), spec)
  return [p, `${p}.ts`, `${p}.mjs`, `${p}.vue`].find((f) => /\.\w+$/.test(f) && existsSync(f))
}

function entryFiles() {
  const list = (d) => readdirSync(join(SRC, d)).filter((f) => !f.includes('.server.')).map((f) => join(SRC, d, f))
  const queue = [join(SRC, 'app.vue'), ...['plugins', 'middleware', 'app'].flatMap(list)]
  const seen = new Map()
  while (queue.length) {
    const f = queue.pop()
    if (!f || seen.has(f)) continue
    const text = readFileSync(f, 'utf8')
    seen.set(f, text)
    for (const m of text.matchAll(IMPORT)) queue.push(resolve(f, m[1]))
  }
  return new Map([...seen].map(([f, text]) => [relative(SRC, f), text]))
}

const entry = entryFiles()
const MOVED = {
  'utils/channel-feed.mjs': ['parseMention', 'rowFromAck', 'sha256Hex', 'normalizeChannelId', 'isPublicChannel', 'rosterHumanIds'],
  'utils/send-failure.mjs': ['shouldAutoResend', 'sendWithResend', 'sendFallbackNote', 'isEmptySend', 'emptySendError'],
}
const defines = (text, name) => new RegExp(`^export (?:async )?(?:function|const) ${name}\\b`, 'm').test(text)

describe('send and dialog helpers are out of the entry chunk (SPL-9775)', () => {
  it('control: the walk reaches the files the helpers left', () => {
    for (const f of ['utils/spool-client.mjs', 'utils/channel-feed-core.mjs', 'utils/offline-queue.mjs', 'utils/failure-token.mjs']) assert.ok(entry.has(f), f)
  })
  for (const [file, names] of Object.entries(MOVED)) {
    it(`${file} is not in the entry, and no entry file defines its helpers`, () => {
      const own = readFileSync(join(SRC, file), 'utf8')
      assert.ok(!entry.has(file), `${file} is back in the entry's static closure`)
      for (const name of names) {
        assert.ok(defines(own, name), `control: ${file} defines ${name}`)
        assert.deepEqual([...entry].filter(([, text]) => defines(text, name)).map(([f]) => f), [], name)
      }
    })
  }
})

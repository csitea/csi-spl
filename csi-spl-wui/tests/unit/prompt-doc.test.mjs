// Spec 204 row QL-3 (SPL-7651): shared WUI PromptSourceField.vue, pure link
// parser / error mapper utils/prompt-doc.mjs, lazy + mock prompt-doc endpoint,
// all prompt_doc.* locale keys, 0 B first-screen core catalogue guarantee, and
// red controls.
// Run: node tests/unit/prompt-doc.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { join, dirname, relative } from 'node:path'
import { fileURLToPath } from 'node:url'
import {
  PROMPT_DOC_DEBOUNCE_MS,
  PROMPT_DOC_ERRORS,
  PROMPT_DOC_MAX_BYTES,
  PROMPT_DOC_READY_KEY,
  fetchPromptDoc,
  isSinglePromptDocLink,
  normalizePromptDocResult,
  parsePromptDocLink,
  promptDocErrorKey,
  promptDocErrorToken,
  promptDocHref,
  promptDocProvenance,
} from '../../src/utils/prompt-doc.mjs'
import { lazySpoolMethods } from '../../src/utils/spool-client-lazy.mjs'
import { mockReadPromptDoc } from '../../src/utils/spool-client-mock.mjs'
import { ON_DEMAND_COMPONENTS } from '../../src/utils/i18n-first-screen.mjs'
import { LOCALES_DIR, SRC, firstScreenFiles, keysNamedBy, leafKeys } from '../../src/node/i18n/split-catalogue.mjs'
import { rawTextHits, templateHits } from '../../src/node/i18n/i18n-gates.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const COMP_PATH = join(WUI, 'src/components/PromptSourceField.vue')
const COMP_SRC = readFileSync(COMP_PATH, 'utf8')
const EN = JSON.parse(readFileSync(join(LOCALES_DIR, 'en.json'), 'utf8'))
const EN_LEAVES = new Set(leafKeys(EN))

const DOC_ID = 'be6e6b23-420f-4866-b83a-8f3b9d6743c5'
const DOC_ID_UPPER = DOC_ID.toUpperCase()
const ITEM_ID = '9a1f2b3c-1111-4222-8333-444455556666'

describe('parsePromptDocLink: Go promptdoc.ParseLink parity (Spec 204 §2.2)', () => {
  const validCases = [
    ['full Qto Copy Link', `https://example.com/workspace/docs?doc=${DOC_ID}&view=doc`],
    ['uppercase UUID in URL', `https://example.com/workspace/docs?doc=${DOC_ID_UPPER}&view=doc`],
    ['http scheme with port', `http://127.0.0.1:3000/workspace/docs?doc=${DOC_ID}`],
    ['grid view + reordered query params', `https://example.com/workspace/docs?view=grid&doc=${DOC_ID}&q=test`],
    ['section-anchored Copy Link (spec 138)', `https://example.com/workspace/docs?doc=${DOC_ID}&view=doc#ws-doc-${ITEM_ID}`],
    ['slug anchor with 8-hex', `https://example.com/workspace/docs?doc=${DOC_ID}#prompt~1a2b3c4d`],
    ['locale-prefixed link (spec 202)', `https://example.com/fi/workspace/docs?doc=${DOC_ID}&view=doc`],
    ['region locale prefix', `https://example.com/pt-BR/workspace/docs?doc=${DOC_ID}`],
    ['namespaced link (spec 137)', `https://example.com/workspace/docs/prompts?doc=${DOC_ID}`],
    ['locale + nested namespace', `/en/workspace/docs/prompts/ops?doc=${DOC_ID}`],
    ['max 7 namespace depth', `/workspace/docs/a/b/c/d/e/f/g?doc=${DOC_ID}`],
    ['relative path', `/workspace/docs?doc=${DOC_ID}`],
    ['trailing slash on path', `/workspace/docs/?doc=${DOC_ID}`],
    ['explicit fs=workspace', `/workspace/docs?doc=${DOC_ID}&fs=workspace`],
    ['bare lowercase UUID', DOC_ID],
    ['bare uppercase UUID with surrounding whitespace', `  ${DOC_ID_UPPER}  `],
  ]

  for (const [label, input] of validCases) {
    it(`accepts ${label}`, () => {
      assert.deepEqual(parsePromptDocLink(input), { ok: true, docId: DOC_ID, error: '' })
      assert.equal(isSinglePromptDocLink(input), true)
    })
  }

  const invalidCases = [
    ['empty string', ''],
    ['whitespace only', '   \t\n '],
    ['null', null],
    ['short 8-hex id', 'be6e6b23'],
    ['non-UUID doc param', 'https://example.com/workspace/docs?doc=not-a-uuid'],
    ['missing doc param', 'https://example.com/workspace/docs?view=doc'],
    ['duplicate doc param', `https://example.com/workspace/docs?doc=${DOC_ID}&doc=${ITEM_ID}`],
    ['topic URL (/t/)', `https://example.com/t/${DOC_ID}`],
    ['message URL (/m/)', `https://example.com/m/${DOC_ID}`],
    ['issues URL', `https://example.com/issues?doc=${DOC_ID}`],
    ['repo doc namespace', `https://example.com/workspace/docs/repo?doc=${DOC_ID}`],
    ['locale + repo doc namespace', `/en/workspace/docs/repo?doc=${DOC_ID}`],
    ['repo doc fs=repo query', `/workspace/docs?doc=${DOC_ID}&fs=repo`],
    ['unknown fs=other query', `/workspace/docs?doc=${DOC_ID}&fs=other`],
    ['javascript scheme', `javascript:alert(1)//workspace/docs?doc=${DOC_ID}`],
    ['data scheme', `data:text/plain,/workspace/docs?doc=${DOC_ID}`],
    ['ftp scheme', `ftp://example.com/workspace/docs?doc=${DOC_ID}`],
    ['protocol-relative URL', `//example.com/workspace/docs?doc=${DOC_ID}`],
    ['opaque http without slashes', `http:workspace/docs?doc=${DOC_ID}`],
    ['userinfo in URL', `https://user:pass@example.com/workspace/docs?doc=${DOC_ID}`],
    ['empty userinfo @ in URL', `https://@example.com/workspace/docs?doc=${DOC_ID}`],
    ['path traversal ..', `https://example.com/workspace/docs/../workspace/docs?doc=${DOC_ID}`],
    ['percent-encoded path', `/workspace/%64ocs?doc=${DOC_ID}`],
    ['namespace deeper than 7', `/workspace/docs/a/b/c/d/e/f/g/h?doc=${DOC_ID}`],
    ['invalid namespace slug (uppercase)', `/workspace/docs/Prompts?doc=${DOC_ID}`],
    ['invalid namespace slug (underscore)', `/workspace/docs/my_ns?doc=${DOC_ID}`],
    ['multi-line prose containing link', `Use this:\nhttps://example.com/workspace/docs?doc=${DOC_ID}`],
    ['single-line prose containing link', `See https://example.com/workspace/docs?doc=${DOC_ID}`],
    ['malformed percent escape in query', `/workspace/docs?doc=%ZZ`],
  ]

  for (const [label, input] of invalidCases) {
    it(`refuses ${label} with prompt_doc_invalid_link`, () => {
      const res = parsePromptDocLink(input)
      assert.equal(res.ok, false)
      assert.equal(res.docId, '')
      assert.equal(res.error, PROMPT_DOC_ERRORS.INVALID_LINK)
      assert.equal(isSinglePromptDocLink(input), false)
    })
  }
})

describe('prompt-doc helpers & error token mapping (Spec 204 §§2.3-2.5)', () => {
  it('formats canonical doc href and provenance string', () => {
    assert.equal(promptDocHref(DOC_ID_UPPER), `/workspace/docs?doc=${DOC_ID}&view=doc`)
    assert.equal(promptDocHref('bad'), '')
    assert.equal(promptDocProvenance(DOC_ID_UPPER, 7, 'A1B2C3D4E5F6'), `doc:${DOC_ID}@r7/a1b2c3d4e5f6`)
    assert.equal(PROMPT_DOC_MAX_BYTES, 59 * 1024)
    assert.equal(PROMPT_DOC_DEBOUNCE_MS, 300)
  })

  it('maps every Spec 204 §2.5 / §3.2 error token to an existing en.json key', () => {
    for (const token of Object.values(PROMPT_DOC_ERRORS)) {
      const key = promptDocErrorKey({ token })
      assert.ok(EN_LEAVES.has(key), `missing en.json key ${key} for token ${token}`)
      assert.equal(promptDocErrorToken({ token }), token)
    }
    assert.equal(promptDocErrorKey({ status: 403 }), 'prompt_doc.err.forbidden')
    assert.equal(promptDocErrorKey(new Error('network')), 'prompt_doc.err.load_failed')
    assert.ok(EN_LEAVES.has('prompt_doc.err.load_failed'))
  })

  it('normalizes wire JSON response', () => {
    const res = normalizePromptDocResult({
      doc: DOC_ID_UPPER,
      title: 'Daily digest',
      rev: 7,
      item_id: ITEM_ID.toUpperCase(),
      item_rev: 3,
      content_sha: 'A1B2C3D4E5F6',
      text: 'Summarize open topics.',
    })
    assert.equal(res.doc, DOC_ID)
    assert.equal(res.item_id, ITEM_ID)
    assert.equal(res.content_sha, 'a1b2c3d4e5f6')
    assert.equal(res.chars, 'Summarize open topics.'.length)
    assert.equal(res.bytes, 22)
  })
})

describe('lazy client & mock endpoint (GET /v1/workspace/doctree/{doc}/prompt)', () => {
  it('mockReadPromptDoc returns metadata + SHA-256 prefix that changes on 1-byte text edit (W4)', async () => {
    const state = {
      promptDocs: {
        [DOC_ID]: { title: 'Daily digest', rev: 7, item_id: ITEM_ID, item_rev: 3, text: 'Check report status.' },
      },
    }
    const a = await mockReadPromptDoc(state, DOC_ID_UPPER, null)
    assert.equal(a.doc, DOC_ID)
    assert.equal(a.title, 'Daily digest')
    assert.equal(a.rev, 7)
    assert.equal(a.item_id, ITEM_ID)
    assert.equal(a.item_rev, 3)
    assert.match(a.content_sha, /^[0-9a-f]{12}$/)
    assert.equal(a.text, 'Check report status.')
    assert.equal(a.chars, 20)
    assert.equal(a.bytes, 20)

    // 1-byte text edit with same doc rev changes content_sha
    state.promptDocs[DOC_ID].text = 'Check report status!'
    state.promptDocs[DOC_ID].item_rev = 4
    const b = await mockReadPromptDoc(state, DOC_ID, null)
    assert.equal(b.rev, 7)
    assert.equal(b.item_rev, 4)
    assert.notEqual(b.content_sha, a.content_sha)
  })

  it('mockReadPromptDoc enforces refusal matrix (invalid, not found, empty, oversize, seeded errors)', async () => {
    await assert.rejects(() => mockReadPromptDoc({}, 'bad-id', null), { status: 400, token: 'prompt_doc_invalid_link' })
    await assert.rejects(() => mockReadPromptDoc({}, DOC_ID, null), { status: 404, token: 'prompt_doc_not_found' })
    await assert.rejects(() => mockReadPromptDoc({ promptDocs: { [DOC_ID]: { title: 'Empty', text: '   ' } } }, DOC_ID, null), { status: 422, token: 'prompt_empty' })
    await assert.rejects(() => mockReadPromptDoc({ promptDocs: { [DOC_ID]: { title: 'Huge', text: 'a'.repeat(PROMPT_DOC_MAX_BYTES + 1) } } }, DOC_ID, null), { status: 422, token: 'prompt_too_long' })
    for (const [tok, status] of [
      ['prompt_doc_restricted', 403],
      ['prompt_doc_writers_too_wide', 403],
      ['prompt_doc_audience_too_wide', 403],
      ['prompt_doc_too_large', 413],
      ['prompt_missing_heading', 422],
    ]) {
      await assert.rejects(() => mockReadPromptDoc({}, DOC_ID, { [DOC_ID]: { error: tok } }), { status, token: tok })
    }
  })

  it('lazySpoolMethods.tasks("promptDoc") calls live endpoint with cache:no-store and fetchPromptDoc parses full URLs', async () => {
    const calls = []
    const live = async (path, opts) => {
      calls.push({ path, opts })
      return { doc: DOC_ID, title: 'Ops prompt', rev: 2, item_id: ITEM_ID, item_rev: 1, content_sha: '0123456789ab', text: 'Run checks', chars: 10, bytes: 10 }
    }
    const api = { tasks: (op, ...args) => lazySpoolMethods.tasks({ mock: false, live }, op, ...args) }
    const out = await fetchPromptDoc(api, `https://example.com/fi/workspace/docs/prompts?doc=${DOC_ID}&view=doc#ws-doc-1`)
    assert.equal(calls.length, 1)
    assert.equal(calls[0].path, `/v1/workspace/doctree/${DOC_ID}/prompt`)
    assert.equal(calls[0].opts.cache, 'no-store')
    assert.equal(out.title, 'Ops prompt')
    assert.equal(out.content_sha, '0123456789ab')

    await assert.rejects(() => fetchPromptDoc(api, 'not-a-link'), { status: 400, token: 'prompt_doc_invalid_link' })
  })
})

describe('PromptSourceField.vue contract, accessibility & 0 B first-screen guarantee', () => {
  it('renders mode switch, badge, clickable link, <details> preview, unlink, error alert, gate notice, and uses createLatest', () => {
    assert.match(COMP_SRC, /const ready = computed\(\(\) => te\('prompt_doc\.mode_link'\)\)/)
    assert.match(COMP_SRC, /createLatest\(\)/)
    assert.doesNotMatch(COMP_SRC, /defineModel/)
    assert.doesNotMatch(COMP_SRC, /\sstyle=/)
    for (const marker of [
      'data-test="prompt-doc-mode-text"',
      'data-test="prompt-doc-mode-link"',
      'data-test="prompt-doc-gate-notice"',
      'data-test="prompt-doc-paste-hint"',
      'data-test="prompt-doc-input"',
      'type="url"',
      'inputmode="url"',
      'spellcheck="false"',
      'data-test="prompt-doc-badge"',
      'name="file-text"',
      'target="_blank"',
      'rel="noopener noreferrer"',
      "t('prompt_doc.linked_badge'",
      'data-test="prompt-doc-unlink"',
      '<details class="prompt-src__preview" data-test="prompt-doc-preview">',
      'role="alert" data-test="prompt-doc-error"',
      'var(--tap, 44px)',
      'overflow-wrap: anywhere',
    ]) {
      assert.ok(COMP_SRC.includes(marker), `PromptSourceField.vue missing ${marker}`)
    }
  })

  it('keeps 0 prompt_doc.* keys in the first-screen core catalogue (0 B ci_home_gzip_kb delta)', () => {
    assert.equal(ON_DEMAND_COMPONENTS['components/PromptSourceField.vue'], 'idle')
    assert.equal(ON_DEMAND_COMPONENTS['utils/prompt-doc.mjs'], 'idle')
    const files = firstScreenFiles()
    const reached = new Set([...files].map((f) => relative(SRC, f)))
    assert.equal(reached.has('components/PromptSourceField.vue'), false)
    assert.equal(reached.has('utils/prompt-doc.mjs'), false)
    const keep = keysNamedBy(files, EN)
    const leaked = [...keep].filter((k) => k.startsWith('prompt_doc.'))
    assert.deepEqual(leaked, [])
    assert.equal(keep.has(PROMPT_DOC_READY_KEY), false)
  })

  it('RED control 1: dropping PromptSourceField.vue from ON_DEMAND_COMPONENTS leaks prompt_doc.* into core', () => {
    const files = firstScreenFiles()
    const keepBefore = keysNamedBy(files, EN)
    const keepIfOnFirstScreen = keysNamedBy([...files, COMP_PATH], EN)
    const leaked = [...keepIfOnFirstScreen].filter((k) => k.startsWith('prompt_doc.') && !keepBefore.has(k))
    assert.ok(leaked.length >= 10, `expected >= 10 leaked prompt_doc.* keys, got ${leaked.length}`)
  })

  it('RED control 2: PromptSourceField.vue has 0 hard-coded strings; a planted raw string is caught', () => {
    assert.deepEqual(rawTextHits(COMP_PATH), [])
    assert.deepEqual(templateHits('<div class="prompt-src">Linked to doc</div>'), ['Linked to doc'])
  })
})

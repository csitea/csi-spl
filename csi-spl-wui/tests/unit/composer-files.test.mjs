// /dm and /channel offered the 📎 attach control and then sent a
// frame with NO files. Measured on the deployed dev build bb20552, signed in
// as the t1 test member, WS `send` frames captured and held back so nothing
// reached the hub (n=1 per route):
//
//     /lobby           1 send frame, 1 file  ["cle3433-attach.txt"]
//     /dm/<peer>       1 send frame, 0 files []
//     /channel/lobby   1 send frame, 0 files []
//
// and the file chip disappeared from the composer in all three, so it LOOKED
// sent. Two independent causes, both pinned below.
//
// TYPES COULD NOT CATCH THIS. `OmniboxTarget.send` is
// `(text: string, files: File[]) => unknown`, and a handler declaring FEWER
// parameters is assignable to it — `onSend(text: string)` typechecked
// perfectly while dropping the argument it never named.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import { messageComposerSrc } from './lib/message-composer-src.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const src = (rel) => readFileSync(join(WUI, rel), 'utf8')
/* r18-08: the DM page's line target lives in useDmLineTarget.ts */
const pageSrc = (rel) => src(rel) + (rel === 'src/pages/dm/[peer].vue' ? src('src/composables/useDmLineTarget.ts') : '')

/* every page that registers a send target for the top-bar Omnibox */
const OMNIBOX_PAGES = [
  'src/pages/dm/[peer].vue',
  'src/pages/channel/[name].vue',
  'src/pages/lobby.vue',
  /* `/` is a redirect since the Topics view went (t1 e4bfddb1): no send target */
  'src/pages/t/[task_id].vue',
]
/* topic panes no longer have their own composer; the top bar sends the reply */

describe('cause 1: the handler has to ACCEPT the files', () => {
  for (const page of OMNIBOX_PAGES) {
    it(`${page}: what it registers takes (text, files)`, () => {
      const s = pageSrc(page)
      /* up to the registration's own closing `})` at column 0, not the first
         `})`: it contains nested calls like t('…', { target }) and slicing at
         those cut the `send:` line off. A fixed 400-character window did the
         same once the phone placeholders (085 T002) lengthened the line. */
      const at = s.indexOf('useOmniboxTarget(')
      const block = s.slice(at, s.indexOf('\n})', at))
      /* either `send: onSend` where onSend names files, or an inline adapter
         that passes them on — both are fine, silence is not */
      const inlineAdapter = /send:\s*\(text: string, files: File\[\][^)]*\)\s*=>[^\n]*files/.test(block)
      const named = /send:\s*onSend\b/.test(block) && /function onSend\([^)]*files\??:\s*File\[\]/.test(s)
      assert.ok(inlineAdapter || named, `${page}: the registered send drops its files argument`)
    })
  }

})

describe('cause 2: a picked File is not a wire value', () => {
  const store = () => (src('src/stores/channel.ts') + src('src/stores/channel-send.ts'))

  it('the channel store uploads a Blob before it puts it on the frame', () => {
    const s = store()
    assert.match(s, /async function toFileRefs\(/)
    assert.match(s, /f instanceof Blob/)
    /* CLE-77795: upload via the shared helper that redials + retries once on a 401 'door' */
    assert.match(s, /uploadWithFreshToken\(api, live, f, \{ onWait \}\)/)
    assert.match(s, /frame\.files = await sendFiles\(s, \(onWait\) => toFileRefs\(a\.files, onWait\)/)
  })

  it('an already-uploaded ref passes through, so the auto-resend cannot upload twice', () => {
    const s = store()
    const fn = s.slice(s.indexOf('async function toFileRefs('))
    const body = fn.slice(0, fn.indexOf('\n  }'))
    assert.match(body, /else if \(f\) \{[\s\S]*?refs\.push\(f as FileRef\)/)
  })

  /* stores/live.ts is where this shape was already right; if it ever stops
     being the reference, this test is reading a fossil */
  it('CONTROL: stores/live.ts still uploads the same way', () => {
    assert.match(src('src/stores/live.ts'), /uploadWithFreshToken\(api, live, f\)/)
  })
})

describe('the composer offers attach on exactly the routes that can honour it', () => {
  it('MessageComposer still renders the attach control outside search mode', () => {
    /* if this ever goes away the tests above are guarding a control nobody
       can reach, and should be deleted rather than left passing */
    assert.match(messageComposerSrc(), /data-testid="attach"/)
  })

  it('Tab from the field reaches Send; attach is a button but not a tab stop', () => {
    /* SPL-953: attach is pointer-only (tabindex=-1), like the resize grip.
       A hidden file input is not a tab stop, and a disabled Send would
       leave the tab order. The owner hit that skip on a DM page. */
    const s = messageComposerSrc()
    assert.match(s, /type="button"[\s\S]{0,120}data-testid="attach"/)
    const attachAt = s.indexOf('data-testid="attach"')
    const attach = s.slice(s.lastIndexOf('<button', attachAt), s.indexOf('>', attachAt) + 1)
    assert.match(attach, /tabindex="-1"/)
    assert.match(s, /tabindex="-1"[\s\S]{0,80}data-testid="attach-input"/)
    const at = s.indexOf('data-testid="send"')
    assert.ok(at > 0, 'send control missing')
    const send = s.slice(s.lastIndexOf('<button', at), s.indexOf('>', at) + 1)
    assert.match(send, /type="submit"/)
    assert.match(send, /aria-disabled/)
    assert.equal(/:disabled\b|\sdisabled\b/.test(send), false, send)
    assert.match(s, /ev\.ctrlKey \|\| ev\.metaKey/)
  })

  it('attach and Send are grey and raised on hover, darker blue when focused or clicked', () => {
    const css = src('src/assets/css/main.css')
    assert.match(css, /\.composer-row button:hover\s*\{[^}]*linear-gradient\(180deg, var\(--color-btn-grey-top\), var\(--color-btn-grey-bottom\)\)/)
    assert.match(css, /\.composer-row button:focus,\s*\.composer-row button:active\s*\{[^}]*background:\s*var\(--color-btn-select\)/)
    assert.equal(css.includes('composer-tab-flash'), false)
    const vue = messageComposerSrc()
    assert.equal(/\.attach:active/.test(vue), false)
  })
})

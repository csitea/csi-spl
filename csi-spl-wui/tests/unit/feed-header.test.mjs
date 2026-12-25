// SPL-941: the middle pane's header is one FeedHeader for the
// channel, DM and lobby pages. Owner, 2026-09-26: the title is what you are
// reading, "last 30 · tenant-scoped" is gone, the channel description is not
// shown (it lives in channel Properties), and the card height control is a
// compact icon control at the right edge with a tooltip per mode.
// Run: node --test tests/unit/feed-header.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readdirSync, readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const read = (p) => readFileSync(join(WUI, p), 'utf8')
const template = (p) => {
  const s = read(p)
  return s.slice(s.indexOf('<template>'), s.lastIndexOf('</template>'))
}
const PAGES = ['src/pages/channel/[name].vue', 'src/pages/dm/[peer].vue', 'src/pages/lobby.vue']

describe('FeedHeader: one header for channel, DM and lobby', () => {
  for (const p of PAGES) {
    it(`${p} renders FeedHeader and no header of its own`, () => {
      const t = template(p)
      assert.match(t, /<FeedHeader\b/)
      assert.doesNotMatch(t, /<header class="feed-header"/)
      assert.doesNotMatch(t, /<CardClipControl/, 'the control comes with FeedHeader')
      assert.doesNotMatch(t, /t\('pane\.msgs'\)/, 'no visible "Msgs" label')
      assert.doesNotMatch(t, /channel-description|feed-header__about/, 'no channel description')
      assert.doesNotMatch(t, /subtitle/, 'no "last 30 · tenant-scoped" note')
    })
  }

  it('the channel title is #<name>, the lobby #lobby, the DM the peer (id@box on hover)', () => {
    assert.match(template(PAGES[0]), /<FeedHeader :title="'#' \+ titleName"/)
    assert.match(template(PAGES[1]), /:title="peerName"[\s\S]*?:title-tip="peer"/)
    assert.match(template(PAGES[2]), /title="#lobby"/)
  })

  it('DM and lobby keep their status as the dot plus its tooltip', () => {
    /* CLE-77862: the DM's is the PEER's presence, also printed beside the name */
    /* spec 096 §5: a peer's manual status replaces the presence words; the
       presence words stay the fallback, and the ring rides the same dot */
    assert.match(template(PAGES[1]), /:status="presence\.status"[\s\S]*?:status-text="headerStatus"[\s\S]*?:ring="peerManual\?\.ring \|\| ''"[\s\S]*?status-shown/)
    assert.match(read(PAGES[1]), /const headerStatus = computed\(\(\) => peerManual\.value\?\.full \|\| t\(presence\.value\.key, presence\.value\.params\)\)/)
    assert.doesNotMatch(template(PAGES[2]), /status-shown/, 'the lobby keeps its words in the tooltip')
    assert.match(template(PAGES[2]), /:status="live\.state\.value === 'open' \? 'on' : 'off'"[\s\S]*?pages\.lobby\.status/)
  })

  it('the component: the pane label for screen readers, title, status text, the control', () => {
    const t = template('src/components/FeedHeader.vue')
    /* spec 186 M3: the selection bar takes the header's place while topics are ticked (v-else) */
    assert.match(t, /<header (?:v-else )?class="feed-header feed-header--pane" data-test="feed-header" :aria-label="t\('pane\.msgs'\)">/)
    assert.match(t, /<h2 class="feed-header__title" :title="titleTip \|\| title">\{\{ title \}\}<\/h2>/)
    assert.match(t, /v-if="status"[\s\S]*?class="dot"[\s\S]*?:title="statusText"/)
    assert.match(t, /<span v-if="statusText && statusShown" class="feed-header__status" data-test="feed-header-status-text">\{\{ statusText \}\}<\/span>/)
    assert.match(t, /<span v-else-if="statusText" class="sr-only">/)
    assert.match(t, /<CardClipControl \/>/)
    /* a boolean prop would read false when omitted and every channel would
       grow an "offline" dot */
    assert.match(read('src/components/FeedHeader.vue'), /status\?: 'on' \| 'off'/)
  })

  /* SPL-5349 (owner HUM-10, t1 2fafde5c, option A; was SPL-941's one row):
     the full channel name on row 1, row 2 = filter + sort left, card size right */
  it('two rows: the full name wraps; row 2 holds the filter + sort, then the card height control', () => {
    const css = read('src/assets/css/main.css')
    assert.match(css, /\.feed-header--pane \{[^}]*flex-wrap: wrap;/)
    assert.match(css, /\.feed-header--pane \.feed-header__title \{[^}]*white-space: normal;/)
    assert.doesNotMatch(css, /\.feed-header--pane \.feed-header__title \{[^}]*text-overflow: ellipsis/)
    assert.doesNotMatch(css, /\.feed-header__about/)
    const t = template('src/components/FeedHeader.vue')
    const row2 = t.slice(t.indexOf('class="feed-header__row2"'))
    assert.ok(t.indexOf('class="feed-header__title"') < t.indexOf('class="feed-header__row2"'))
    const list = row2.indexOf('<LazyTopicListControl />')
    const clip = row2.indexOf('<CardClipControl />')
    assert.ok(list > 0 && clip > list, `row 2: filters ${list} < card size ${clip}`)
  })
})

describe('CardClipControl: three icons with tooltips', () => {
  const src = read('src/components/CardClipControl.vue')

  it('each segment is an icon; its words are the tooltip and the accessible name', () => {
    assert.match(src, /:title="t\('feed\.clip\.mode\.' \+ m\)"/)
    assert.match(src, /<UiIcon :name="ICON\[m\]" size="1em" \/>/)
    assert.match(src, /\{ titles: 'clip-titles', rows: 'clip-rows', full: 'clip-full' \}/)
    assert.match(src, /<span class="sr-only">\{\{ t\('feed\.clip\.mode\.' \+ m\) \}\}<\/span>/)
  })

  it('keeps the radio group, testids and the mode the proofs and useCardClip read', () => {
    assert.match(src, /role="radiogroup"/)
    assert.match(src, /data-testid="card-clip-control"/)
    assert.match(src, /:data-mode="mode"/)
    assert.match(src, /:data-testid="`card-clip-\$\{m\}`"/)
    assert.match(src, /@change="setMode\(m\)"/)
  })

  it('the icons exist', () => {
    const icons = read('src/utils/uiIcons.ts')
    for (const m of ['titles', 'rows', 'full']) assert.match(icons, new RegExp(`"clip-${m}": \\[`))
  })
})

describe('i18n: the "last 30 · tenant-scoped" note is gone from every locale', () => {
  it('no pages.channel.subtitle / subtitle_retention', () => {
    const files = readdirSync(join(WUI, 'i18n/locales')).filter((f) => f.endsWith('.json'))
    assert.equal(files.length, 19)
    for (const f of files) {
      const pages = JSON.parse(read(`i18n/locales/${f}`)).pages
      assert.equal(pages.channel, undefined, f)
    }
  })
})

/* Owner 2026-09-26 (prd topic b8cbfbe1): the thread pane's header - the X
   first, then the title. SPL-1133: the X is the shared UiCloseButton at both
   ends - first in Mac style (the default), last in Windows style; one of the
   two renders. SPL-5349 (owner HUM-10, t1 2fafde5c, option A): the title in
   full (it wraps), then row 2: the priority left, the replies' height
   control (SPL-945) right. */
describe('the thread pane header: X, the full title, X; row 2 = priority, then the control', () => {
  for (const p of ['src/components/TopicPane.vue', 'src/components/LiveTopicPane.vue']) {
    it(p, () => {
      const t = template(p)
      const head = t.slice(t.indexOf('<header>'), t.indexOf('</header>'))
      const x = head.indexOf('<UiCloseButton side="start"')
      const title = head.indexOf('class="topic-heading__title"')
      const xEnd = head.indexOf('<UiCloseButton side="end"')
      const row2 = head.indexOf('class="topic-head__row2"')
      const prio = head.indexOf('<LazyTopicPriorityChooser')
      const ctl = head.indexOf('<LazyCardClipControl pane="thread" />')
      assert.ok(x > 0 && title > x && xEnd > title && row2 > xEnd && prio > row2 && ctl > prio,
        `order X ${x} < title ${title} < X ${xEnd} < row 2 ${row2}: priority ${prio} < control ${ctl}`)
      assert.match(head, /class="topic-heading__title"[^>]*:title="heading"/)
      /* the priority is in the header only, never also at the feed's end */
      assert.equal(t.split('<LazyTopicPriorityChooser').length, 2)
    })
  }

  it('the title is never cut: it wraps at every width, and the header wraps into row 2', () => {
    const css = read('src/assets/css/main.css')
    assert.match(css, /\.topic header \{[^}]*flex-wrap: wrap;/)
    assert.match(css, /\.topic-heading__title \{[^}]*white-space: normal;[^}]*overflow-wrap: anywhere;/)
    assert.doesNotMatch(css, /\.topic-heading__title \{[^}]*text-overflow: ellipsis/)
    assert.doesNotMatch(css, /line-clamp: 4/)
    assert.match(css, /\.topic-head__row2 \{[^}]*flex: 0 0 100%;/)
  })

  /* SPL-9331 (owner HUM-10, t1 96cccb6b msgs 539c1caf, 6ba395e8; replaces
     SPL-9150's dark band and +T on the title's line): +T is under the title,
     first in row 2, the priority 0.5 cm right of it; the title has the
     selected topic card's background and text colour */
  for (const p of ['src/components/TopicPane.vue', 'src/components/LiveTopicPane.vue']) {
    it(`${p}: +T is first in row 2, the priority right after it`, () => {
      const t = template(p)
      const head = t.slice(t.indexOf('<header>'), t.indexOf('</header>'))
      const row2 = head.indexOf('<div class="topic-head__row2"')
      const tags = head.indexOf('<LazyTopicTagsBar')
      const prio = head.indexOf('<LazyTopicPriorityChooser')
      assert.ok(row2 > 0 && tags > row2 && prio > tags, `row 2 ${row2} < +T ${tags} < priority ${prio}`)
      assert.deepEqual(head.slice(row2, prio).match(/<[a-zA-Z]+/g), ['<div', '<div', '<LazyTopicTagsBar', '<div'], 'only the two slots before the priority')
      assert.equal(t.split('<LazyTopicTagsBar').length, 2)
      assert.doesNotMatch(t, /topic-head__title-group/)
    })
  }

  it("the title has the selected card's background and text; +T carries the 0.5 cm to the priority", () => {
    const css = read('src/assets/css/main.css')
    const card = read('src/components/MessageCard.vue')
    assert.match(card, /\.msg\.selected \{[^}]*background: var\(--color-card-selected\);/)
    assert.match(css, /\.topic-heading__title \{[^}]*background: var\(--color-card-selected\);/)
    assert.match(css, /\.topic-heading__title \{[^}]*color: var\(--color-fg\);/)
    assert.match(css, /\.topic-heading__issue \{ color: inherit;/)
    assert.doesNotMatch(css, /\.topic-heading__title[^{]*\{[^}]*--color-btn-select/)
    assert.doesNotMatch(css, /topic-head__title-group/)
    /* the margin sits on +T, so a topic without +T keeps no empty 0.5 cm */
    assert.match(css, /\.topic-head__row2 \{[^}]*gap: 4px 8px;/)
    assert.match(css, /\n\.topic-head__row2 \.tag-add \{ margin-inline-end: calc\(0\.5cm - 8px\); \}/)
    assert.match(css, /\.topic-head__row2 \{ min-height: var\(--tap\); gap: 4px 10px; \}/)
    assert.match(css, /@media \(max-width: 820px\) \{\n  \.topic-head__row2 \.tag-add \{ margin-inline-end: calc\(0\.5cm - 10px\); \}/)
  })
})

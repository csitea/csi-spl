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

  it('the title wraps, cut at 2 lines at every width until it is whole (SPL-9331), and the header wraps into row 2', () => {
    const css = read('src/assets/css/main.css')
    assert.match(css, /\.topic header \{[^}]*flex-wrap: wrap;/)
    assert.match(css, /\.topic-heading__title \{[^}]*white-space: normal;[^}]*overflow-wrap: anywhere;/)
    assert.doesNotMatch(css, /\.topic-heading__title \{[^}]*text-overflow: ellipsis/)
    assert.match(css, /\n\.topic-heading__title:not\(\.is-whole\) \{[^}]*-webkit-line-clamp: 2;/)
    assert.doesNotMatch(css, /line-clamp: [34]/)
    assert.match(css, /\.topic-head__row2 \{[^}]*flex: 0 0 100%;/)
  })

  /* SPL-9331 (owner HUM-10, t1 96cccb6b msgs 587cbf7b, 12250a1a, f7279fac,
     0850da09): on a phone the band (issues, pause, Archive), the title,
     then Back, prio, +T; on a desktop the same without Back (SPL-9685); the
     title has the unread badge's two colours */
  for (const p of ['src/components/TopicPane.vue', 'src/components/LiveTopicPane.vue']) {
    it(`${p}: the band, the title, then Back, the priority, +T in the DOM`, () => {
      const t = template(p)
      const head = t.slice(t.indexOf('<header>'), t.indexOf('</header>'))
      const at = ['<TopicHeadBand', 'class="topic-heading__title"', '<div class="topic-head__row2"', '<MobileBack />', '<LazyTopicPriorityChooser', '<LazyTopicTagsBar', '<LazyCardClipControl'].map((x) => head.indexOf(x))
      assert.ok(at.every((n, i) => n > 0 && (!i || n > at[i - 1])), at.join())
      for (const one of ['<MobileBack', '<LazyTopicPriorityChooser', '<LazyTopicTagsBar']) assert.equal(t.split(one).length, 2, one)
      /* SPL-9685: pause and Archive are the issues row's, at every width */
      const band = template('src/components/TopicHeadBand.vue')
      const in_ = ['<LazyTopicIssueChips', '<LazyPausedBadge', '<TopicPauseControl', '<ArchivedBadge', '<TopicArchiveButton'].map((x) => band.indexOf(x))
      assert.ok(in_.every((n, i) => n > 0 && (!i || n > in_[i - 1])), in_.join())
      assert.doesNotMatch(t, /<(ArchivedBadge|LazyPausedBadge|TopicPauseControl|TopicArchiveButton|LazyTopicIssueChips)/)
      assert.match(head, /class="prio-slot"><span class="prio-slot__room" aria-hidden="true">/)
    })
  }

  it("the title has the unread badge's background and text; +T stands 3 mm after the priority (SPL-9685), the phone's 4 mm / 2 mm / 3 mm (SPL-9683)", () => {
    const css = read('src/assets/css/main.css')
    for (const sel of ['badge-unread', 'topic-heading__title']) {
      assert.match(css, new RegExp(`\\.${sel} \\{[^}]*background: var\\(--color-accent\\);`))
      assert.match(css, new RegExp(`\\.${sel} \\{[^}]*color: var\\(--color-on-accent\\);`))
    }
    assert.match(css, /\.topic-heading__issue:is\(:visited, :hover, :focus, :active\) \{ color: var\(--color-on-accent\);/)
    assert.match(css, /\.topic-head__row2 \{[^}]*gap: 4px 8px;/)
    assert.match(css, /\n\.topic-head__row2 \.tag-add \{ margin-inline-start: calc\(3mm - 8px\); \}/)
    assert.match(css, /\.topic-head__row2 \{ min-height: var\(--tap\); gap: 4px 10px; \}/)
    /* SPL-9683 (owner msg 6d307d4f): Back to the label 4 mm, the dropdown to +T 3 mm; the label to the dropdown 2 mm is TopicPriorityChooser.vue's */
    assert.match(css, /@media \(max-width: 820px\) \{\n  \.topic-head__row2 > \.mobile-back \+ \.prio-slot \{ margin-inline-start: calc\(4mm - 10px\); \}\n  \.topic-head__row2 \.tag-add \{ margin-inline-start: calc\(3mm - 10px\); \}/)
    assert.match(read('src/components/TopicPriorityChooser.vue'), /\.topic-prio \{ column-gap: 2mm;/)
  })
})

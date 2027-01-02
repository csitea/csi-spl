// SPL-989: the phone shell's pure rules (utils/mobile-stack.mjs).
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import {
  DESK_LIST_KEY,
  deskOpenPlan,
  deskPopIsDead,
  MOBILE_STACK_MAX_PX,
  MOBILE_STACK_QUERY,
  MOBILE_LEVEL_KEY,
  MOBILE_BELOW_KEY,
  isMobileBackSwipe,
  isMobileFrontDoor,
  isMobileListPage,
  isStaleLoginStep,
  mobileAfterNavStep,
  mobileBackStep,
  mobileHasBelow,
  mobileBelowLevel,
  mobileDiscussionStack,
  mobileHasPrev,
  mobileHistoryStep,
  mobileInPlaceStep,
  mobileInitialLevel,
  mobileLoginFrontDoor,
  mobileLevelOf,
  mobileLoadLevel,
  mobileOverlayCloseStep,
  mobileRouterPath,
  mobileOverlayOf,
  mobilePopAfterNav,
  mobilePopDropsTopic,
  mobilePopWaitsRoute,
  mobilePushPlan,
  mobileRecordStep,
  mobileStaleLoginLoad,
  mobileStaleTopicUrl,
  mobileStatePosition,
  mobileSwipeStart,
  mobileTagState,
  mobileTaggedLevel,
} from '../../src/utils/mobile-stack.mjs'

describe('mobile stack levels', () => {
  it('820 px is the last mobile width', () => {
    assert.equal(MOBILE_STACK_MAX_PX, 820)
    assert.equal(MOBILE_STACK_QUERY, '(max-width: 820px)')
  })
  it('a topic open is level 3 whatever else', () => {
    assert.equal(mobileLevelOf({ home: true, topicOpen: true }), 3)
    assert.equal(mobileLevelOf({ home: false, topicOpen: true }), 3)
    assert.equal(mobileLevelOf({ home: true, topicOpen: false }), 1)
    assert.equal(mobileLevelOf({ home: false, topicOpen: false }), 2)
  })
  it('the front door opens on the left panel, deep links where they point', () => {
    for (const p of ['/', '', '/fi', '/bg/', '/pt-BR']) assert.equal(mobileInitialLevel(p, {}), 1, p)
    assert.equal(isMobileFrontDoor('/lobby'), false)
    assert.equal(mobileInitialLevel('/channel/general', {}), 2)
    assert.equal(mobileInitialLevel('/fi/dm/HUM-1%40box', {}), 2)
    assert.equal(mobileInitialLevel('/channel/general', { topic: 'abc' }), 3)
    assert.equal(mobileInitialLevel('/lobby', { in: 'abc' }), 3)
    assert.equal(mobileInitialLevel('/', { topic: 'abc' }), 3)
  })
  it('SPL-10434: People opens on its list, a person on the card', () => {
    for (const p of ['/people', '/people/', '/fi/people']) {
      assert.equal(isMobileListPage(p), true, p)
      assert.equal(mobileInitialLevel(p, {}), 1, p)
    }
    for (const p of ['/people/HUM-1', '/people/contact/new', '/peoples', '/channel/people', '/issues', '/']) assert.equal(isMobileListPage(p), false, p)
    assert.equal(mobileInitialLevel('/people/HUM-1', {}), 2)
    assert.equal(mobileInitialLevel('/people', { topic: 'abc' }), 3)
  })
  it('SPL-10434: a reload keeps its level, but a list page tagged 2 opens on its list', () => {
    assert.equal(mobileLoadLevel(null, '/people', {}), 1)
    assert.equal(mobileLoadLevel(2, '/people', {}), 1)
    assert.equal(mobileLoadLevel(3, '/people', {}), 3)
    assert.equal(mobileLoadLevel(2, '/people/HUM-1', {}), 2)
    assert.equal(mobileLoadLevel(1, '/people/HUM-1', {}), 1)
    assert.equal(mobileLoadLevel(1, '/channel/general', {}), 1)
    assert.equal(mobileLoadLevel(null, '/channel/general', {}), 2)
  })
})

describe('mobile stack history tags', () => {
  it('reads only its own keys and keeps the router keys', () => {
    assert.equal(mobileTaggedLevel(null), null)
    assert.equal(mobileTaggedLevel({ position: 3 }), null)
    assert.equal(mobileTaggedLevel({ [MOBILE_LEVEL_KEY]: 2 }), 2)
    assert.equal(mobileTaggedLevel({ [MOBILE_LEVEL_KEY]: 7 }), null)
    const s = mobileTagState({ position: 4, current: '/lobby' }, 3, 2)
    assert.deepEqual(s, { position: 4, current: '/lobby', [MOBILE_LEVEL_KEY]: 3, [MOBILE_BELOW_KEY]: 2 })
    assert.equal(mobileHasBelow(s), true)
    assert.equal(mobileHasBelow(mobileTagState(s, 2, 0)), false)
    assert.equal(mobileHasBelow(mobileTagState(s, 2)), true, 'below undefined keeps the old key')
  })
  it('a fresh entry is tagged, a rise on the same entry is pushed, a fall is re-tagged', () => {
    assert.equal(mobileHistoryStep(null, 2), 'tag')
    assert.equal(mobileHistoryStep(1, 3), 'push')
    assert.equal(mobileHistoryStep(1, 2), 'push')
    assert.equal(mobileHistoryStep(3, 2), 'tag')
    assert.equal(mobileHistoryStep(2, 2), 'none')
  })
})

describe('mobile back swipe', () => {
  const w = 390
  it('a right swipe from the left half pops', () => {
    assert.equal(isMobileBackSwipe({ x0: 20, y0: 300, x1: 120, y1: 310, width: w }), true)
  })
  it('short, vertical, leftward or right-half starts do not', () => {
    assert.equal(isMobileBackSwipe({ x0: 20, y0: 300, x1: 60, y1: 300, width: w }), false)
    assert.equal(isMobileBackSwipe({ x0: 20, y0: 300, x1: 120, y1: 400, width: w }), false)
    assert.equal(isMobileBackSwipe({ x0: 120, y0: 300, x1: 20, y1: 300, width: w }), false)
    assert.equal(isMobileBackSwipe({ x0: 300, y0: 300, x1: 390, y1: 300, width: w }), false)
    assert.equal(isMobileBackSwipe({ x0: 20, y0: 300, x1: 120, y1: 300, width: 0 }), false)
  })
  it('rtl mirrors it', () => {
    assert.equal(isMobileBackSwipe({ x0: 370, y0: 300, x1: 270, y1: 300, width: w, rtl: true }), true)
    assert.equal(isMobileBackSwipe({ x0: 20, y0: 300, x1: 120, y1: 300, width: w, rtl: true }), false)
  })
})

describe('CLE-77882: an open-in-place is one history entry', () => {
  it('the topic opening on the fresh route entry is a tag, not a second push', () => {
    assert.equal(mobileInPlaceStep(mobileHistoryStep(2, 3), 3, true), 'tag')
  })
  it('CONTROL: without an open-in-place pending, a topic opening pushes (Back closes the thread)', () => {
    assert.equal(mobileInPlaceStep(mobileHistoryStep(2, 3), 3, false), 'push')
  })
  it('only the step UP to the thread is folded; other steps pass through', () => {
    assert.equal(mobileInPlaceStep('push', 2, true), 'push')
    assert.equal(mobileInPlaceStep('tag', 1, true), 'tag')
    assert.equal(mobileInPlaceStep('none', 3, true), 'none')
  })
})

describe('c78fb3ec: an entry below level 3 never names a topic', () => {
  const T = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
  it('a level-2 entry drops topic and in, keeping the path and every other parameter', () => {
    assert.equal(mobileStaleTopicUrl(`https://x.example.com/channel/lobby?topic=${T}`, 2), '/channel/lobby')
    assert.equal(mobileStaleTopicUrl(`https://x.example.com/fi/channel/a?q=hi&topic=${T}&in=p#m`, 1), '/fi/channel/a?q=hi#m')
    assert.equal(mobileStaleTopicUrl('https://x.example.com/channel/a?in=p', 2), '/channel/a')
  })
  it('CONTROL: level 3 (the topic itself) and untagged entries keep their URL', () => {
    assert.equal(mobileStaleTopicUrl(`https://x.example.com/channel/lobby?topic=${T}`, 3), null)
    assert.equal(mobileStaleTopicUrl(`https://x.example.com/channel/lobby?topic=${T}`, null), null)
  })
  it('nothing to drop, or no URL, is null', () => {
    assert.equal(mobileStaleTopicUrl('https://x.example.com/channel/lobby?q=hi', 2), null)
    assert.equal(mobileStaleTopicUrl('not a url', 2), null)
  })
})

describe('087 T003: Back never lands on the sign-in page while signed in', () => {
  it('/login under any locale prefix, signed in, is a stale step', () => {
    assert.equal(isStaleLoginStep('/login', 'in'), true)
    assert.equal(isStaleLoginStep('/login/', 'in'), true)
    assert.equal(isStaleLoginStep('/fi/login', 'in'), true)
    assert.equal(isStaleLoginStep('/sr-Latn/login', 'in'), true)
    assert.equal(isStaleLoginStep('/login?redirect=%2Fchannel%2Flobby', 'in'), true)
  })
  it('CONTROL: signed out, still loading or unknown keeps the sign-in page', () => {
    for (const s of ['out', 'loading', 'unknown', '', undefined]) assert.equal(isStaleLoginStep('/login', s), false, String(s))
  })
  it('CONTROL: any other path is not a login step', () => {
    for (const p of ['/', '/fi', '/channel/login', '/login/x', '/loginx', '/help/login', '', null]) assert.equal(isStaleLoginStep(p, 'in'), false, String(p))
  })
  it('the front door keeps the locale prefix', () => {
    assert.equal(mobileLoginFrontDoor('/login'), '/')
    assert.equal(mobileLoginFrontDoor('/fi/login/'), '/fi')
    assert.equal(mobileLoginFrontDoor('/sr-Latn/login?x=1'), '/sr-Latn')
    assert.equal(mobileLoginFrontDoor('/channel/lobby'), '/')
  })
})

// r14-07 (SPL-2696): the stack decisions useMobileStack.ts applies.
describe('r14-07: Back by the chevron or a swipe', () => {
  const s = (o) => ({ mobile: true, overlays: 0, level: 2, below: null, up: () => false, ...o })
  it('the top overlay goes first, then an entry of ours below, else down in place', () => {
    assert.equal(mobileBackStep(s({ overlays: 1, below: 2, level: 3 })), 'overlay')
    assert.equal(mobileBackStep(s({ below: 2, level: 3 })), 'history')
    assert.equal(mobileBackStep(s({ level: 3 })), 'down')
    assert.equal(mobileBackStep(s({ level: 2 })), 'down')
  })
  it('CONTROL: not a phone, or level 1 with nothing before, does nothing', () => {
    assert.equal(mobileBackStep(s({ mobile: false, overlays: 1, level: 3 })), 'none')
    assert.equal(mobileBackStep(s({ level: 1, below: 2 })), 'none')
    assert.equal(mobileBackStep(s({ mobile: false, level: 1, prev: true })), 'none')
  })
  it('a page level above a level-2 deep link steps up first, and is asked only there', () => {
    let asked = 0
    const up = (r) => () => { asked++; return r }
    assert.equal(mobileBackStep(s({ up: up(true) })), 'none')
    assert.equal(mobileBackStep(s({ up: up(false) })), 'down')
    assert.equal(asked, 2)
    mobileBackStep(s({ level: 3, up: up(true) }))
    mobileBackStep(s({ below: 1, up: up(true) }))
    assert.equal(asked, 2, 'up() is not asked on level 3 or with an entry below')
  })
})

// SPL-5232 (owner HUM-10, t1 90194aeb msg 1966d7e6): in a discussion Back is
// one level up - the topic to its topics, the topics to the channel list -
// and from the top it is the browser's Back; never another section.
describe('SPL-5232: Back in a discussion is one level, never another section', () => {
  const s = (o) => ({ mobile: true, overlays: 0, level: 2, below: null, chat: true, up: () => false, ...o })
  it('the topics of a channel opened by a link from another page (Issues: below 2) step down to the list', () => {
    assert.equal(mobileBackStep(s({ level: 2, below: 2 })), 'down')
    assert.equal(mobileBackStep(s({ level: 2, below: 3 })), 'down', 'a link from a topic to another channel')
  })
  it('a topic opened by a link from another topic (below 3) steps down to its own topics', () => {
    assert.equal(mobileBackStep(s({ level: 3, below: 3 })), 'down')
  })
  it('CONTROL: a lower level of ours below is still history.back() (the tap path, an open in place from a list)', () => {
    assert.equal(mobileBackStep(s({ level: 2, below: 1 })), 'history')
    assert.equal(mobileBackStep(s({ level: 3, below: 2 })), 'history')
    assert.equal(mobileBackStep(s({ level: 3, below: 1 })), 'history', 'CLE-77882: Back returns to the list')
  })
  it('CONTROL: outside a discussion any entry of ours below is history.back(), as before', () => {
    assert.equal(mobileBackStep(s({ chat: false, level: 2, below: 2 })), 'history')
    assert.equal(mobileBackStep(s({ chat: false, level: 3, below: 3 })), 'history')
  })
  it('SPL-6356 (owner t1 acfc125c, poll e70d1a05 A): the top of another section opened from a topic (below 3) is browser Back, to that topic', () => {
    assert.equal(mobileBackStep(s({ chat: false, level: 2, below: 3 })), 'history')
    assert.equal(mobileBackStep(s({ chat: false, level: 2, below: 3, up: () => true })), 'history', 'Docs top: no level of its own to step up')
  })
  it('level 1 with an app entry before is the browser Back; with none, nothing', () => {
    assert.equal(mobileBackStep(s({ level: 1, prev: true })), 'history')
    assert.equal(mobileBackStep(s({ level: 1, prev: false })), 'none')
    assert.equal(mobileBackStep(s({ level: 1, prev: true, overlays: 1 })), 'overlay', 'an open sheet still closes first')
  })
  it('reads the level below and vue-router\'s previous entry off history.state', () => {
    assert.equal(mobileBelowLevel(mobileTagState({}, 2, 3)), 3)
    assert.equal(mobileBelowLevel(mobileTagState({}, 2)), null)
    assert.equal(mobileBelowLevel(null), null)
    assert.equal(mobileHasPrev({ back: '/issues', current: '/channel/lobby' }), true)
    assert.equal(mobileHasPrev({ back: null, current: '/' }), false)
    assert.equal(mobileHasPrev(null), false)
  })
  it('a popstate off level 1 waits for its route; any other applies at once (SPL-5232)', () => {
    assert.equal(mobilePopWaitsRoute(2, 1, true), true, '#lobby list -> #alerts: the page must not mount on #lobby')
    assert.equal(mobilePopWaitsRoute(3, 1, true), true)
    assert.equal(mobilePopWaitsRoute(2, 1, false), false, 'the same route: nothing to wait for')
    assert.equal(mobilePopWaitsRoute(2, 2, true), false, 'the page is mounted already: the route change re-reads it')
    assert.equal(mobilePopWaitsRoute(1, 2, true), false)
    assert.equal(mobilePopWaitsRoute(null, 1, true), false)
  })
})

describe('SPL-5254: a popstate off level 1 lands only on its own route', () => {
  const nav = (o) => mobilePopAfterNav({ target: '/channel/general', to: '/channel/general', redirectedFrom: null, failure: null, ...o })
  it('a cancelled navigation (a quicker popstate overtook it) keeps the level waiting', () => {
    assert.equal(nav({ to: '/channel/alerts', failure: 'cancelled' }), 'wait', 'nav 1 to #alerts cancelled while pop 2 waits for #general')
    assert.equal(nav({ failure: 'cancelled' }), 'wait', 'even its own route, cancelled, has not landed')
  })
  it('a guard aborting this pop\'s navigation ends the wait without the level', () => {
    assert.equal(nav({ failure: 'aborted' }), 'cancel')
    assert.equal(nav({ to: '/m/1', redirectedFrom: '/channel/general', failure: 'aborted' }), 'cancel', 'aborted after a redirect from the target')
  })
  it('another navigation aborted, failed or finished first keeps it waiting', () => {
    assert.equal(nav({ to: '/channel/other', failure: 'aborted' }), 'wait')
    assert.equal(nav({ failure: 'other' }), 'wait')
    assert.equal(nav({ to: '/channel/other' }), 'wait', 'an unrelated route resolved before the pop\'s own')
  })
  it('its own route lands the level: exact, redirected from it, or already there (duplicated)', () => {
    assert.equal(nav({}), 'land')
    assert.equal(nav({ target: '/m/123', to: '/channel/alerts?topic=t', redirectedFrom: '/m/123' }), 'land')
    assert.equal(nav({ failure: 'duplicated' }), 'land')
    assert.equal(nav({ to: '/channel/other', failure: 'duplicated' }), 'wait', 'CONTROL: duplicated elsewhere is not this pop')
  })
  it('untagged-popstate-cancels-waiting-level: popSeq moves before the untagged return', () => {
    const src = readFileSync(new URL('../../src/composables/useMobileStack.ts', import.meta.url), 'utf8')
    const body = src.slice(src.indexOf('function listenPopState('), src.indexOf('function routeAligner('))
    const bump = body.indexOf('const seq = ++popSeq')
    const untagged = body.indexOf('if (tagged === null) return')
    assert.ok(bump > 0 && untagged > 0, 'listenPopState still bumps popSeq and returns on an untagged entry')
    assert.ok(bump < untagged, 'an untagged popstate must end a level still waiting for its route')
  })
})

describe('r14-07: recording a level that moved without a popstate', () => {
  it('folds the in-place push to the thread and uses the pending open up', () => {
    assert.deepEqual(mobileRecordStep(2, 3, true), { step: 'tag', clearInPlace: true })
    assert.deepEqual(mobileRecordStep(2, 3, false), { step: 'push', clearInPlace: false })
    assert.deepEqual(mobileRecordStep(null, 2, true), { step: 'tag', clearInPlace: false })
    assert.deepEqual(mobileRecordStep(3, 3, false), { step: 'none', clearInPlace: false })
  })
  it('a push leaves the entry below without the topic; the new entry keeps it', () => {
    const href = 'https://x.example.com/channel/lobby?topic=abc'
    const p = mobilePushPlan(href, { position: 4, splOverlay: 7 }, 3, 2)
    assert.equal(p.under, '/channel/lobby')
    assert.equal(p.url, href)
    assert.deepEqual(p.state, { position: 4, splOverlay: null, [MOBILE_LEVEL_KEY]: 3, [MOBILE_BELOW_KEY]: 2 })
  })
  it('CONTROL: nothing stale to drop keeps the URL; an untagged entry pushes over 1', () => {
    const p = mobilePushPlan('https://x.example.com/channel/lobby', null, 2, null)
    assert.equal(p.under, null)
    assert.equal(p.url, undefined)
    assert.equal(p.state[MOBILE_BELOW_KEY], 1)
  })
})

describe('SPL-6379: a discussion entry gets its levels built under it', () => {
  const T = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
  const X = 'https://x.example.com'
  it("a channel's topics with nothing of ours under them: the channel list, then the topics", () => {
    const want = [{ level: 1, below: 0, url: '/channel/lobby' }, { level: 2, below: 1, url: '/channel/lobby' }]
    assert.deepEqual(mobileDiscussionStack(`${X}/channel/lobby`, 2, null, true), want, 'a fresh tab, a deep link')
    assert.deepEqual(mobileDiscussionStack(`${X}/channel/lobby`, 2, 2, true), want, "a link from another section's page")
    assert.deepEqual(mobileDiscussionStack(`${X}/channel/lobby`, 2, 3, true), want, 'a link from a topic')
  })
  it('a topic: the channel list and its topics (no topic in their URL), then the topic', () => {
    assert.deepEqual(mobileDiscussionStack(`${X}/fi/dm/HUM-2?topic=${T}#m`, 3, null, true), [
      { level: 1, below: 0, url: '/fi/dm/HUM-2#m' },
      { level: 2, below: 1, url: '/fi/dm/HUM-2#m' },
      { level: 3, below: 2, url: `/fi/dm/HUM-2?topic=${T}#m` },
    ])
  })
  it('CONTROL: nothing to build', () => {
    assert.equal(mobileDiscussionStack(`${X}/channel/lobby`, 2, 1, true), null, 'the channel list is under it already')
    assert.equal(mobileDiscussionStack(`${X}/channel/lobby?topic=${T}`, 3, 2, true), null, 'its topics are under it already')
    assert.equal(mobileDiscussionStack(`${X}/issues`, 2, 2, false), null, 'not a discussion')
    assert.equal(mobileDiscussionStack(`${X}/channel/lobby`, 1, null, true), null, 'the channel list itself')
    assert.equal(mobileDiscussionStack(`${X}/channel/lobby?topic=${T}`, 2, 2, true), null, 'level 2 on a topic URL: the topic is opening')
    assert.equal(mobileDiscussionStack(`${X}/channel/lobby?settings=notifications`, 2, null, true), null, 'a modal over the page (?settings=)')
    assert.equal(mobileDiscussionStack('not a url', 2, null, true), null)
  })
})

describe('SPL-9872: above 820 px an open discussion is an entry over its list', () => {
  const X = 'https://x.example.com/channel/lobby'
  const T = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
  const over = { position: 3, [DESK_LIST_KEY]: true }
  it('a click in the list, and a first page that names the discussion, get an entry over the list', () => {
    const click = deskOpenPlan(X, { back: '/issues', position: 3 }, true)
    assert.deepEqual([click.under, click.url, click.state[DESK_LIST_KEY], click.state.position], [null, undefined, true, 3])
    const cold = deskOpenPlan(`${X}?q=a&topic=${T}`, { back: null, position: 0 }, true)
    assert.deepEqual([cold.under, cold.url], ['/channel/lobby?q=a', `${X}?q=a&topic=${T}`])
  })
  it('CONTROL: none for a link from inside the app, over the list already, or off a discussion page', () => {
    assert.equal(deskOpenPlan(`${X}?topic=${T}`, { back: '/issues' }, true), null)
    assert.equal(deskOpenPlan(X, over, true), null)
    assert.equal(deskOpenPlan(X, {}, false), null)
  })
  it('only the step from a closed discussion down to its own list is dead', () => {
    const list = { href: X, state: { position: 3 } }
    assert.equal(deskPopIsDead({ href: X, state: over }, list), true)
    assert.equal(deskPopIsDead({ href: `${X}?topic=${T}`, state: over }, list), false, 'the discussion is open')
    assert.equal(deskPopIsDead(list, { href: X, state: over }), false, 'Forward')
    assert.equal(deskPopIsDead({ href: X, state: over }, { href: X, state: { position: 2 } }), false, 'another entry')
    assert.equal(deskPopIsDead({ href: X, state: over }, { href: 'https://x.example.com/issues', state: { position: 3 } }), false)
  })
})

describe('r14-07: route navigations, popstates and overlays', () => {
  it('after a navigation: a duplicate on a phone shows level 2, a fresh entry is tagged', () => {
    assert.equal(mobileAfterNavStep('duplicated', true, null), 'push')
    assert.equal(mobileAfterNavStep('duplicated', false, null), 'none')
    assert.equal(mobileAfterNavStep('other', true, null), 'none')
    assert.equal(mobileAfterNavStep(null, true, null), 'tag')
    assert.equal(mobileAfterNavStep(null, true, 2), 'none', 'an entry tagged already is not re-tagged')
  })
  it('a popped entry drops its stale topic unless the shell swallows the event', () => {
    assert.equal(mobilePopDropsTopic({ kind: 'none' }), true)
    assert.equal(mobilePopDropsTopic({ kind: 'leave' }), true)
    assert.equal(mobilePopDropsTopic({ kind: 'dead', back: true }), true)
    assert.equal(mobilePopDropsTopic({ kind: 'close', keep: 0 }), false)
    assert.equal(mobilePopDropsTopic({ kind: 'dead', back: false }), false)
  })
  it('an overlay that closed: back over its current entry, drop a gone one, wait under another', () => {
    assert.equal(mobileOverlayCloseStep([1, 2], 2, 2), 'back')
    assert.equal(mobileOverlayCloseStep([1, 2], 2, null), 'drop')
    assert.equal(mobileOverlayCloseStep([1, 2], 1, 2), 'wait')
    assert.equal(mobileOverlayCloseStep([1, 2], 3, 2), 'none')
  })
  it('history position and overlay id read only well-formed values', () => {
    assert.equal(mobileStatePosition({ position: 5 }), 5)
    assert.equal(mobileStatePosition({ position: '5' }), null)
    assert.equal(mobileStatePosition(null), null)
    assert.equal(mobileOverlayOf({ splOverlay: 3 }), 3)
  })
})

describe('r14-07: swipe start and the stale login load', () => {
  it('one finger on an active stack starts a swipe; anything else does not', () => {
    assert.deepEqual(mobileSwipeStart(true, [{ clientX: 10, clientY: 20 }]), { x: 10, y: 20 })
    assert.equal(mobileSwipeStart(false, [{ clientX: 10, clientY: 20 }]), null)
    assert.equal(mobileSwipeStart(true, [{ clientX: 1, clientY: 1 }, { clientX: 2, clientY: 2 }]), null)
    assert.equal(mobileSwipeStart(true, []), null)
  })
  it('only a back_forward load of /login on a phone waits for the session', () => {
    assert.equal(mobileStaleLoginLoad('back_forward', true, '/fi/login'), true)
    assert.equal(mobileStaleLoginLoad('navigate', true, '/login'), false)
    assert.equal(mobileStaleLoginLoad('back_forward', false, '/login'), false)
    assert.equal(mobileStaleLoginLoad('back_forward', true, '/channel/lobby'), false)
  })
})

describe('SPL-5313: the router path an overlay close compares', () => {
  it('path, query and hash, the history base cut off as vue-router cuts it', () => {
    assert.equal(mobileRouterPath('https://example.com/issues?status=done', ''), '/issues?status=done')
    assert.equal(mobileRouterPath('https://example.com/monitoring/lanes?sort=agent&dir=asc#x', ''), '/monitoring/lanes?sort=agent&dir=asc#x')
    assert.equal(mobileRouterPath('https://example.com/app/issues?status=done', '/app'), '/issues?status=done')
    assert.equal(mobileRouterPath('https://example.com/app', '/app'), '/')
    assert.equal(mobileRouterPath('https://example.com/other', '/app'), '/other')
  })
})

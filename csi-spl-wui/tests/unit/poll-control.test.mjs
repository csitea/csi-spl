// SPL-1637 poll-control (owner HUM-10, t1 aab3d88b): a ```poll fence in a
// post is ONE form of radio buttons or checkboxes; a click posts the answer
// as a reply with a machine-readable marker that agents parse.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'

import {
  answerBody, answerMode, chatBody, chatPicks, formState, lockSeconds, locksWhenComplete, mayHavePoll, parseAnswer, parsePoll, pollAnswers, pollEnded, pollProblems, splitPolls,
} from '../../src/utils/poll.mjs'
import { clearPollTopics, heldTopic } from '../../src/utils/poll-topic.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const RADIO = 'Which deploy path?\n(A) Deploy now\n(B) Wait for CI'
const CHECK = 'Which envs?\n- [a] dev\n- [b] prd\nWhich checks?\n[1] unit\n[2] e2e'
const MID = '8d3af7a1-0000-4000-8000-000000000001'
const fence = (s) => `\`\`\`poll\n${s}\n\`\`\``

describe('parsePoll: one form, all radios or all checkboxes', () => {
  it('radio options make a single-choice form', () => {
    assert.deepEqual(parsePoll(RADIO), {
      multi: false,
      questions: [{ text: 'Which deploy path?', kind: 'radio', options: [{ key: 'A', text: 'Deploy now' }, { key: 'B', text: 'Wait for CI' }] }],
    })
  })
  it('SPL-1654: a one-option radio question is a Go button', () => {
    assert.deepEqual(parsePoll('Go?\n(GO) Go'), {
      multi: false,
      questions: [{ text: 'Go?', kind: 'button', options: [{ key: 'GO', text: 'Go' }] }],
    })
  })
  it('SPL-1654 control: two options stay radios; a one-box checkbox question stays a checkbox', () => {
    assert.equal(parsePoll('Go or close?\n(GO) Go\n(C) Close').questions[0].kind, 'radio')
    assert.equal(parsePoll('Opt in?\n[A] yes').questions[0].kind, 'check')
    assert.deepEqual(parsePoll('Q1\n(GO) Go\nQ2\n(A) x\n(B) y').questions.map((q) => q.kind), ['button', 'radio'])
  })
  it('a checkbox form of two questions; keys upper-cased; list dashes allowed', () => {
    const p = parsePoll(CHECK)
    assert.equal(p.multi, true)
    assert.deepEqual(p.questions.map((q) => q.text), ['Which envs?', 'Which checks?'])
    assert.deepEqual(p.questions[0].options.map((o) => o.key), ['A', 'B'])
  })
  it('radios and checkboxes mixed is not a form (owner f24f06f2)', () => {
    assert.equal(parsePoll('Q\n(A) x\n[B] y'), null)
    assert.equal(parsePoll('Q1\n(A) x\nQ2\n[A] y'), null)
  })
  it('a mismatched bracket is not an option; a question with no option is not a form', () => {
    assert.equal(parsePoll('Q\n(A] x'), null)
    assert.equal(parsePoll('just text'), null)
    assert.equal(parsePoll('Q1\n(A) x\nQ2 with none'), null)
  })
  it('SPL-3062: a task-list marker before an option is dropped', () => {
    assert.deepEqual(parsePoll('Q\n[ ] (A) x\n- [ ] (B) y').questions[0].options, [{ key: 'A', text: 'x' }, { key: 'B', text: 'y' }])
    assert.deepEqual(parsePoll('Q\n* [x] (B) y\n[X] (C) z').questions[0].options, [{ key: 'B', text: 'y' }, { key: 'C', text: 'z' }])
    assert.deepEqual(parsePoll('Q\n- [ ] [A] x\n- [x] [B] y').questions[0].options.map((o) => o.key), ['A', 'B'])
    assert.deepEqual(splitPolls(fence('Q\n[ ] (A) x\n[ ] (B) y')).map((s) => s.type), ['poll'])
  })
  it('SPL-3062 control: [x] with no option after it stays checkbox X', () => {
    assert.deepEqual(parsePoll('Q\n[x] yes\n[n] no').questions[0].options, [{ key: 'X', text: 'yes' }, { key: 'N', text: 'no' }])
  })
  it('a key twice in one question is not a form', () => {
    assert.equal(parsePoll('Q\n(A) x\n(a) y'), null)
  })
  it('a multi-line question joins; the author\'s own "Chat about this" is dropped', () => {
    const p = parsePoll('Long\nquestion\n(A) x\n(C) Chat about this')
    assert.equal(p.questions[0].text, 'Long question')
    assert.deepEqual(p.questions[0].options, [{ key: 'A', text: 'x' }])
  })
})

describe('pollProblems: why a form would not render (SPL-3062, the send check)', () => {
  it('a body whose one fence is a form, or with no fence, has no problem', () => {
    assert.deepEqual(pollProblems(`x\n${fence(RADIO)}\ny`), [])
    assert.deepEqual(pollProblems(fence(CHECK)), [])
    assert.deepEqual(pollProblems('no form here'), [])
    assert.deepEqual(pollProblems(`\`\`\`\`text\n${fence('Q\nA) x')}\n\`\`\`\``), [])
  })
  it('each problem is one line naming the fence and why', () => {
    assert.deepEqual(pollProblems(fence('Q\nA) x')), ['the ```poll fence of line 1 is no form: question "Q A) x" has no option line; not an option line: "A) x"'])
    assert.match(pollProblems(fence('Q\n(A) x\n[B] y'))[0], /mixed/)
    assert.match(pollProblems(fence('Q\n(A) x\n(a) y'))[0], /key A twice in question "Q"/)
    assert.deepEqual(pollProblems(`${fence(RADIO)}\n${fence(RADIO)}`), ['a second ```poll fence (line 6): one form per message'])
    assert.deepEqual(pollProblems('```poll\nQ\n(A) x'), ['the ```poll fence of line 1 is never closed'])
  })
  it('agrees with splitPolls: a fence with no problem renders as the form', () => {
    for (const s of [RADIO, CHECK, 'Q\nA) x', 'Q\n(A) x\n[B] y', 'Go?\n(GO) Go']) {
      assert.equal(pollProblems(fence(s)).length === 0, splitPolls(fence(s)).some((x) => x.type === 'poll'), s)
    }
  })
})

describe('splitPolls: at most one form per message (owner b14c95a4)', () => {
  it('keeps text around the form, in order; a second form stays text', () => {
    const seg = splitPolls(`intro\n\n${fence(RADIO)}\nmiddle\n${fence(CHECK)}\nend`)
    assert.deepEqual(seg.map((s) => s.type), ['text', 'poll', 'text'])
    assert.equal(seg[0].text.trim(), 'intro')
    assert.match(seg[2].text, /```poll\nWhich envs/)
  })
  it('a ```poll inside a longer fence is that fence\'s content', () => {
    assert.deepEqual(splitPolls(`\`\`\`\`text\n${fence(RADIO)}\n\`\`\`\``).map((s) => s.type), ['text'])
  })
  it('an unclosed or invalid form stays text', () => {
    assert.deepEqual(splitPolls(`\`\`\`poll\n${RADIO}`).map((s) => s.type), ['text'])
    assert.deepEqual(splitPolls(fence('no options')).map((s) => s.type), ['text'])
  })
  it('mayHavePoll is the cheap gate', () => {
    assert.equal(mayHavePoll(`x\n${fence(RADIO)}`), true)
    assert.equal(mayHavePoll('a ```poll mid-line'), false)
  })
})

describe('the answer marker', () => {
  const p = parsePoll(RADIO)
  it('a radio pick', () => {
    const b = answerBody(p, [['A']], MID)
    assert.equal(b, `Poll: ${MID}\nAnswer: A — Deploy now`)
    assert.deepEqual(parseAnswer(b), { msgId: MID, chat: false, picks: { 1: ['A'] } })
  })
  it('a checkbox form of two questions: one numbered line each, none for an empty one', () => {
    const c = parsePoll(CHECK)
    const b = answerBody(c, [['B', 'A'], []], MID)
    assert.equal(b, `Poll: ${MID}\nAnswer 1: A,B — dev; prd\nAnswer 2: none`)
    assert.deepEqual(parseAnswer(b).picks, { 1: ['A', 'B'], 2: [] })
  })
  it('a chat is a wants-to-discuss marker, not an answer', () => {
    const b = chatBody(p, MID)
    assert.match(b, /^Chat: wants to discuss\nPoll: /)
    assert.match(b, /> Which deploy path\?/)
    assert.equal(parseAnswer(b + 'my text').chat, true)
  })
  it('SPL-1851: the chat marker leads, the question quoted, the reader\'s text after it', () => {
    const b = chatBody(p, MID) + 'my text'
    assert.equal(b, `Chat: wants to discuss\nPoll: ${MID}\n> Which deploy path?\n\nmy text`)
    assert.deepEqual(parseAnswer(b), { msgId: MID, chat: true, picks: {}, quote: 'Which deploy path?' })
  })
  it('SPL-1851: a chat sent with text before the marker (t1 d64c762a msg b09c5a8c) still counts as the chat', () => {
    const b = `I did reset it manually Chat: wants to discuss\nPoll: ${MID}\n> Which deploy path?`
    assert.deepEqual(parseAnswer(b), { msgId: MID, chat: true, picks: {}, quote: 'Which deploy path?' })
  })
  it('no Poll line, no marker', () => {
    assert.equal(parseAnswer('Answer: A'), null)
  })
})

describe('pollAnswers: the newest answer per sender wins', () => {
  const rows = [
    { from: 'HUM-10', ts: '2026-10-13T08:00:00Z', body: `Poll: ${MID}\nAnswer: A` },
    { from: 'HUM-4', ts: '2026-10-13T08:01:00Z', body: `Poll: ${MID}\nAnswer: B` },
    { from: 'HUM-10', ts: '2026-10-13T08:02:00Z', body: `Poll: ${MID}\nAnswer: B — x` },
    { from: 'HUM-10', ts: '2026-10-13T08:03:00Z', body: `Chat: wants to discuss\nPoll: ${MID}\nhm` },
    { from: 'HUM-5', ts: '2026-10-13T08:04:00Z', body: 'Poll: bbbbbbbb-0000\nAnswer: A' },
    { from: 'HUM-6', ts: '2026-10-13T08:05:00Z', body: 'Answer: A' },
  ]
  it('re-answer replaces; chats and other forms are skipped', () => {
    assert.deepEqual(pollAnswers(rows, MID), [
      { from: 'HUM-10', picks: { 1: ['B'] }, ts: '2026-10-13T08:02:00Z' },
      { from: 'HUM-4', picks: { 1: ['B'] }, ts: '2026-10-13T08:01:00Z' },
    ])
  })
})

// SPL-5954 (owner HUM-10, csitea 51150550, msgs 834974be d110f8f8 3c0c6b4a):
// a form's answered state is the SAME for every reader, live and after a
// reload. Measured on b2ac50a07 before the fix (Go, radio, checkbox forms,
// n=3 per case): (a) reader B saw nothing of reader A's answer 3/3, (b) a
// plain reply with no marker left the form unanswered 3/3 (a product
// question, not decided here), (c) the reader's own chat outside the loaded
// window of 30 lines was lost 3/3.
describe('SPL-5954 formState: one shared state per form', () => {
  const go = parsePoll('Approve the draft?\n(GO) Approve')
  const radio = parsePoll(RADIO)
  const check = parsePoll('Which envs?\n[A] dev\n[B] prd')
  const two = parsePoll('First?\n(A) a\n(B) b\nSecond?\n(A) c\n(B) d')
  const row = (from, ts, body) => ({ msg_id: `${from}-${ts}`, from, ts, body })
  it('(a) reader A\'s answer is every reader\'s state: Go, radio and checkbox', () => {
    assert.deepEqual(formState(go, [row('HUM-1', 't1', answerBody(go, [['GO']], MID))], MID).picks, [['GO']])
    assert.deepEqual(formState(radio, [row('HUM-1', 't1', answerBody(radio, [['B']], MID))], MID).picks, [['B']])
    assert.deepEqual(formState(check, [row('HUM-1', 't1', answerBody(check, [['A', 'B']], MID))], MID).picks, [['A', 'B']])
  })
  it('(a) the newest answer of ANY reader wins, so two readers never show two answers', () => {
    const rows = [row('HUM-1', 't1', answerBody(radio, [['A']], MID)), row('HUM-2', 't2', answerBody(radio, [['B']], MID))]
    assert.deepEqual(formState(radio, rows, MID).picks, [['B']])
    assert.deepEqual(formState(radio, rows.slice().reverse(), MID).picks, [['B']])
  })
  it('(a) an answer that leaves a question out keeps the other reader\'s pick there', () => {
    const rows = [row('HUM-1', 't1', answerBody(two, [['A'], ['B']], MID)), row('HUM-2', 't2', answerBody(two, [['B'], []], MID))]
    assert.deepEqual(formState(two, rows, MID).picks, [['B'], ['B']])
  })
  it('(c) a chat of anyone, newer than the answer, is the question\'s state; a newer answer ends it', () => {
    const chat = row('HUM-1', 't2', `${chatBody(two, MID, 1)}my words`)
    const ans = row('HUM-2', 't1', answerBody(two, [['A'], ['A']], MID))
    assert.deepEqual(formState(two, [ans, chat], MID), { picks: [['A'], ['A']], chats: ['', 't2'] })
    assert.deepEqual(formState(two, [ans, chat, row('HUM-2', 't3', answerBody(two, [['A'], ['B']], MID))], MID).chats, ['', ''])
    assert.deepEqual(formState(two, [ans, { from: 'HUM-1', body: chatBody(two, MID, 0) }], MID).chats, ['~', ''])
  })
  it('(b) control: a plain reply with no marker and another form\'s answer change nothing', () => {
    const rows = [row('HUM-2', 't1', 'approved for publishing'), row('HUM-2', 't2', answerBody(go, [['GO']], 'bbbbbbbb-0000'))]
    assert.deepEqual(formState(go, rows, MID), { picks: [[]], chats: [''] })
  })
  it('(c) the form reads its whole topic from the hub, not only the loaded window', () => {
    const src = readFileSync(join(WUI, 'src/components/PollForm.vue'), 'utf8')
    assert.match(src, /usePollTopic\(/)
    assert.match(src, /formState\(props\.form, rows\.value, msgId\.value\)/)
    assert.doesNotMatch(src, /a\.from === me\.value/, 'the form state is no longer the reader\'s own answer only')
    const use = readFileSync(join(WUI, 'src/composables/usePollTopic.ts'), 'utf8')
    assert.match(use, /api\.getTopic\(task, \{ limit: PAGE, after \}\)/)
  })
})

// SPL-5954 R7 W2 (c-350): the topic rows a form reads are the signed-in
// member's; sign-out drops them, so the next member in the same tab never
// renders them on a form (no reload between the two: logout navigates).
describe('SPL-5954 W2: sign-out drops the poll forms\' topic rows', () => {
  const settle = () => new Promise((r) => setTimeout(r, 0))
  it('member A fills the cache, logout, member B in the same tab gets no A rows', async () => {
    const task = 'w2-topic-0001'
    const a = heldTopic(task, async () => [{ msg_id: 'm-a', from: 'HUM-1', body: 'A only' }])
    await settle()
    assert.deepEqual(a.rows.value.map((r) => r.msg_id), ['m-a'])
    clearPollTopics()
    let read = 0
    const b = heldTopic(task, async () => { read++; return [] })
    assert.deepEqual(b.rows.value, [], 'member B starts with no rows of member A')
    await settle()
    assert.equal(read, 1, 'member B reads the topic again as itself')
    assert.deepEqual(b.rows.value, [])
  })
  it('logout() clears it, as it clears drafts and cursors', () => {
    const src = readFileSync(join(WUI, 'src/stores/session.ts'), 'utf8')
    const out = src.slice(src.indexOf('async function logout()'), src.indexOf('async function stopActingAs()'))
    assert.match(out, /clearPollTopics\(\)/)
    const use = readFileSync(join(WUI, 'src/composables/usePollTopic.ts'), 'utf8')
    assert.match(use, /heldTopic\(task, /, 'the composable keeps its rows in the cache sign-out clears')
  })
})

describe('SPL-1851 chatPicks: a chat reply newer than the answer is the reader\'s pick', () => {
  const p = parsePoll(RADIO)
  const two = parsePoll('First?\n(A) a\n(B) b\nSecond?\n(A) c\n(B) d')
  const chat = (q) => `Chat: wants to discuss\nPoll: ${MID}\n> ${q}\n\nhm`
  it('a chat counts as the "chat" pick on the question it quotes', () => {
    assert.deepEqual(chatPicks(p, [{ from: 'HUM-10', ts: 't1', body: chat('Which deploy path?') }], MID, 'HUM-10'), ['t1'])
    assert.deepEqual(chatPicks(two, [{ from: 'HUM-10', ts: 't1', body: chat('Second?') }], MID, 'HUM-10'), ['', 't1'])
  })
  it('the owner\'s reply with the marker after the text is picked too', () => {
    const body = `I did reset it manually Chat: wants to discuss\nPoll: ${MID}\n> Which deploy path?`
    assert.deepEqual(chatPicks(p, [{ from: 'HUM-10', ts: 't1', body }], MID, 'HUM-10'), ['t1'])
  })
  it('a newer answer replaces it; a newer chat replaces the answer; a row with no ts yet is the newest', () => {
    const ans = (ts) => ({ from: 'HUM-10', ts, body: `Poll: ${MID}\nAnswer: A` })
    const ch = (ts) => ({ from: 'HUM-10', ts, body: chat('Which deploy path?') })
    assert.deepEqual(chatPicks(p, [ch('t1'), ans('t2')], MID, 'HUM-10'), [''])
    assert.deepEqual(chatPicks(p, [ans('t1'), ch('t2')], MID, 'HUM-10'), ['t2'])
    assert.deepEqual(chatPicks(p, [ans('t1'), { from: 'HUM-10', body: chat('Which deploy path?') }], MID, 'HUM-10'), ['~'])
  })
  it('other senders and other forms do not count', () => {
    const rows = [{ from: 'HUM-4', ts: 't1', body: chat('Which deploy path?') }, { from: 'HUM-10', ts: 't2', body: 'Chat: wants to discuss\nPoll: bbbbbbbb-0000' }]
    assert.deepEqual(chatPicks(p, rows, MID, 'HUM-10'), [''])
  })
})

describe('lock-in (owner 8f0da7ca)', () => {
  it('45 s per question: 10 questions = 450 s', () => {
    assert.equal(lockSeconds(1), 45)
    assert.equal(lockSeconds(10), 450)
    assert.equal(lockSeconds(0), 45)
  })
})

describe('the WUI wiring', () => {
  it('MessageBody loads the form lazily, only for a body that may hold one', () => {
    const src = readFileSync(join(WUI, 'src/components/MessageBody.vue'), 'utf8')
    assert.match(src, /mayHavePoll\(/)
    assert.doesNotMatch(src, /utils\/poll\.mjs/)
    assert.match(src, /defineAsyncComponent\(\(\) => import\('~\/components\/PollBody\.vue'\)\)/)
  })
  it('the form has a Send only when it locks (no Send on a one-question radio form), always offers "Chat about this"', () => {
    const src = readFileSync(join(WUI, 'src/components/PollForm.vue'), 'utf8')
    assert.match(src, /poll\.chat/)
    assert.match(src, /v-if="locks[^"]*"[^>]*data-testid="poll-send"|data-testid="poll-send"[^>]*v-if="locks/)
    assert.match(src, /const locks = computed\(\(\) => answerMode\(props\.form\) === 'lock'\)/)
  })
})

/* SPL-5517 (csitea 48d75e5f item 3): poll 05640e4b, a radio form of 7
   questions, took 8 answer posts in about 72 s, each one re-read by the
   dispatcher. A radio form of several questions now keeps the clicks as a
   draft and sends ONE answer when it locks. */
describe('SPL-5517: a multi-question form sends one answer when it locks', () => {
  const R1 = parsePoll(RADIO)
  const R3 = parsePoll('Q1\n(A) a\n(B) b\nQ2\n(A) a\n(B) b\nQ3\n(A) a\n(B) b')
  const C2 = parsePoll(CHECK)
  it('a one-question radio form posts on the click; every other form locks', () => {
    assert.equal(answerMode(R1), 'click')
    assert.equal(answerMode(R3), 'lock')
    assert.equal(answerMode(C2), 'lock')
    assert.equal(answerMode(parsePoll('Only one\n[A] a\n[B] b')), 'lock')
  })
  it('a radio form of several questions locks once every question holds a pick, not before', () => {
    assert.equal(locksWhenComplete(R3, [['A'], [], []]), false)
    assert.equal(locksWhenComplete(R3, [['A'], [], ['B']]), false)
    assert.equal(locksWhenComplete(R3, [['A'], ['B'], ['B']]), true)
  })
  it('control: a checkbox form never locks on its picks alone (owner 8f0da7ca: its Send or the timer); a one-question radio form has nothing to lock', () => {
    assert.equal(locksWhenComplete(C2, [['A'], ['1']]), false)
    assert.equal(locksWhenComplete(R1, [['A']]), false)
  })
  it('the one answer a locked form posts holds every question', () => {
    assert.equal(answerBody(R3, [['A'], ['B'], ['B']], MID), `Poll: ${MID}\nAnswer 1: A — a\nAnswer 2: B — b\nAnswer 3: B — b`)
  })
  it('the WUI wiring: a draft click arms the lock, a complete radio form posts at once, only a click form posts per click', () => {
    const src = readFileSync(join(WUI, 'src/components/PollForm.vue'), 'utf8')
    const body = src.slice(src.indexOf('function onPick('), src.indexOf('function onChat('))
    assert.match(body, /if \(!locks\.value\) return void post\(qi\)/)
    assert.match(body, /if \(locksWhenComplete\(props\.form, next\)\) \{\s*stopTimer\(\)\s*return void post\(qi\)/)
    assert.match(body, /\barm\(\)/)
    assert.equal((body.match(/post\(/g) || []).length, 2)
  })
})

/* SPL-3202 (owner HUM-10, t1 8f476aa8 msg 64f8633b): prd msg 01ec04b6, keys of 4 characters */
describe('SPL-3202: option keys of up to 8 letters or digits', () => {
  const LIMITS = 'Default limit for every other secret (an enabled Secret Manager version)\n(S90) 90 days\n(S180) 180 days\n(S365) 365 days\n'
    + 'Default limit for a service account key\n(K90) 90 days\n(K180) 180 days\n(K365) 365 days'
  const days = (p) => ['90', '180', '365'].map((d) => ({ key: `${p}${d}`, text: `${d} days` }))
  it('the owner\'s form is two radio questions keyed S90..K365, not a code block', () => {
    assert.deepEqual(parsePoll(LIMITS), {
      multi: false,
      questions: [
        { text: 'Default limit for every other secret (an enabled Secret Manager version)', kind: 'radio', options: days('S') },
        { text: 'Default limit for a service account key', kind: 'radio', options: days('K') },
      ],
    })
    assert.deepEqual(pollProblems(`intro\n${fence(LIMITS)}\nend`), [])
    assert.deepEqual(splitPolls(fence(LIMITS)).map((s) => s.type), ['poll'])
  })
  it('its answer round-trips', () => {
    const b = answerBody(parsePoll(LIMITS), [['S180'], ['K365']], MID)
    assert.equal(b, `Poll: ${MID}\nAnswer 1: S180 — 180 days\nAnswer 2: K365 — 365 days`)
    assert.deepEqual(parseAnswer(b).picks, { 1: ['S180'], 2: ['K365'] })
  })
  it('a picked key NONE (prd msg 8a3939f7) is a pick; a bare none stays no pick', () => {
    const p = parsePoll('What did you mean?\n(ALL) Keep all\n(NONE) Leave them out\n(LATER) Tick again')
    assert.deepEqual(p.questions[0].options.map((o) => o.key), ['ALL', 'NONE', 'LATER'])
    assert.deepEqual(parseAnswer(answerBody(p, [['NONE']], MID)).picks, { 1: ['NONE'] })
    assert.deepEqual(parseAnswer(`Poll: ${MID}\nAnswer: none`).picks, { 1: [] })
  })
  it('control: a key of 9 characters is no option', () => {
    assert.equal(parsePoll('Q?\n(ABCDEFGHI) nine'), null)
    assert.equal(parsePoll('Q?\n(ABCDEFGH) eight').questions[0].options[0].key, 'ABCDEFGH')
  })
})

describe('SPL-9830: a form carries an end time', () => {
  const END = '2026-12-26T10:30:00.000Z'
  it('an Ends line anywhere in the fence is the end time, not a question', () => {
    for (const body of [`${RADIO}\nEnds: 2026-12-26T10:30Z`, `ends: 2026-12-26 10:30:00Z\n${RADIO}`, RADIO.replace('\n', '\nEnds: 2026-12-26T10:30Z\n')]) {
      assert.deepEqual(parsePoll(body), { ...parsePoll(RADIO), ends: END }, body)
    }
    assert.equal(parsePoll(`${CHECK}\nEnds: 2026-12-26T10:30Z`).ends, END)
  })
  it('control: a form without the line is as before: no `ends`, never ended', () => {
    assert.equal('ends' in parsePoll(RADIO), false)
    assert.equal(pollEnded(parsePoll(RADIO), Infinity), false)
    assert.equal(pollEnded(null), false)
  })
  it('it ends at the time itself, not before', () => {
    const poll = parsePoll(`${RADIO}\nEnds: 2026-12-26T10:30Z`)
    assert.equal(pollEnded(poll, Date.parse(END) - 1), false)
    assert.equal(pollEnded(poll, Date.parse(END)), true)
    assert.equal(pollEnded(poll, Date.parse(END) + 1), true)
  })
  it('every case the hub checks gives the same problem lines here', () => {
    const { cases } = JSON.parse(readFileSync(join(WUI, '../csi-spl-api/src/go/spool-hub-api/internal/pollform/testdata/poll-form-cases.json'), 'utf8'))
    assert.ok(cases.filter((c) => c.name.startsWith('SPL-9830')).length > 10)
    for (const c of cases) assert.deepEqual(pollProblems(c.body), c.problems, c.name)
  })
})

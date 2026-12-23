// HUM-10: git commit hashes in a message link to this instance's repository
// (utils/commit-links.ts, utils/commit-link-hook.mjs, the code-blocks seam).
// The url pieces are cnf env.wui.repo_web_url + repo_commit_path: nothing
// here is a real repository, and unset means no link at all.
//
// Run: node tests/unit/commit-links.test.mjs
import { readFileSync } from 'node:fs'
import { importTs } from './lib/load-ts.mjs'
const {
  commitHref, commitLinker, commitPrefix, isCommitHash, linkifyCommitBlocks, linkifyCommitMarkdown, linkifyCommitText,
} = await importTs('src/utils/commit-links.ts')
import { activeCommitLinker, setCommitLinkProvider } from '../../src/utils/commit-link-hook.mjs'
import { markdownSource, parseBody } from '../../src/utils/code-blocks.mjs'
import { runsInUnitSuite } from './lib/in-suite.mjs'

let failed = 0
const ok = (name, cond, why = '') => { if (cond) console.log(`  OK   ${name}`); else { failed++; console.log(`  FAIL ${name} ${why}`) } }
const links = (parts) => parts.filter((p) => p.type === 'link').map((p) => p.text)

console.log('commit-links')
const WEB = 'https://git.example.org/acme/spool'
const P = commitPrefix(WEB + '/', '/commit/')
ok('the prefix is the two cnf values joined', P === 'https://git.example.org/acme/spool/commit/')
ok('a GitLab-shaped path is the cnf\'s choice', commitPrefix(WEB, '/-/commit/') === WEB + '/-/commit/')
ok('either value unset: no prefix (feature off)', commitPrefix('', '/commit/') === '' && commitPrefix(WEB, '') === '' && commitPrefix(undefined, undefined) === '')
ok('a malformed value is unset', commitPrefix('git.example.org/x', '/commit/') === '' && commitPrefix(WEB, 'commit/') === '' && commitPrefix(WEB, '/commit') === '')
ok('no linker without both values', commitLinker('', '/commit/') === null && commitLinker(WEB, '') === null)

ok('7..40 hex with a digit and a letter is a hash', isCommitHash('785470e') && isCommitHash('785470e9c') && isCommitHash('a'.repeat(39) + '1'))
ok('a plain number, a hex word, too short or too long is not', !isCommitHash('1234567') && !isCommitHash('deadbeef') && !isCommitHash('abc123') && !isCommitHash('a1'.repeat(21)))
ok('the href is lower case', commitHref(P, '785470E9C') === P + '785470e9c')

const t = (s) => links(linkifyCommitText(s, P))
ok('a short hash in prose links', t('landed in 785470e9c on master').join() === '785470e9c')
ok('a full sha links', t('sha 785470e9c0a1b2c3d4e5f60718293a4b5c6d7e8f.').join() === '785470e9c0a1b2c3d4e5f60718293a4b5c6d7e8f')
ok('it ends at punctuation', t('(785470e9c), 785470e9c; 785470e9c.').length === 3)
ok('the link target is <web><path><hash>', linkifyCommitText('see 785470e9c', P)[1].href === P + '785470e9c')
ok('a uuid and its parts never link', t('topic b62c0ad6-e537-4f25-9323-dcd30b582393 here').length === 0)
ok('an id with a hyphen never links', t('msg-785470e9c and 785470e9c-x').length === 0)
ok('inside a word, a path or a host never links', t('x785470e9c 785470e9cx a/785470e9c 785470e9c.example.org #785470e9c @785470e9c').length === 0)
ok('inside a bare url never links', t('https://git.example.org/acme/spool/commit/785470e9c').length === 0)
ok('inside inline code or a fence never links', t('`785470e9c` and ```\n785470e9c\n```').length === 0)
ok('an existing markdown link is left alone', t('[785470e9c](https://x.example.org/c)').length === 0)
ok('a plain number or hex word stays text', t('build 20261004 and deadbeef cafebabe').length === 0)
ok('no prefix: one text part, unchanged', JSON.stringify(linkifyCommitText('785470e9c', '')) === JSON.stringify([{ type: 'text', text: '785470e9c' }]))

ok('markdown: a hash becomes a markdown link', linkifyCommitMarkdown('fixed in 785470e9c', P) === 'fixed in [785470e9c](' + P + '785470e9c)')
ok('a text that is only a hash links', t('785470e9c').join() === '785470e9c' && linkifyCommitMarkdown('785470e9c', P) === '[785470e9c](' + P + '785470e9c)')
ok('markdown: code and links untouched', linkifyCommitMarkdown('`785470e9c` [785470e9c](/t/x)', P) === '`785470e9c` [785470e9c](/t/x)')

const blocks = [
  { type: 'para', parts: [{ type: 'text', text: 'see 785470e9c' }, { type: 'inline', text: '785470e9c' }, { type: 'link', text: 'a1b2c3d4', href: '/t/x' }] },
  { type: 'code', lang: 'bash', text: 'git show 785470e9c' },
  { type: 'list', items: [{ parts: [{ type: 'strong', text: '785470e9c' }] }] },
]
const out = linkifyCommitBlocks(blocks, P)
/* t1 0f2ed820 msg 8847e183: a code span that is only a hash links, shown as code */
ok('blocks: text and a hash-only code span link, an id link stays', links(out[0].parts).join() === '785470e9c,785470e9c,a1b2c3d4' && out[0].parts[2].code === true && out[0].parts[3].href === '/t/x')
ok('blocks: a code block stays code', out[1] === blocks[1])
ok('blocks: list items link', out[2].items[0].parts[0].type === 'link')
ok('blocks: no prefix returns the same tree', linkifyCommitBlocks(blocks, '') === blocks)

/* HUM-10 t1 67e2039a: SPL-1164's description says "in topic bea3a4e6". A hex
   the text names as a topic, discussion or message is an id, never a commit;
   'commit bea3a4e6' is the control and still links to the repository. */
ok('SPL-1164: "in topic bea3a4e6" is not a commit link', t('in topic bea3a4e6').length === 0)
ok('control: "commit bea3a4e6" is a commit link', t('commit bea3a4e6').join() === 'bea3a4e6')
ok('discussion / msg / message / thread / topic: <hex> are ids', t('discussion bea3a4e6, msg 1f5e074b, message: 1f5e074b, thread #bea3a4e6, topic id bea3a4e6, Topic: bea3a4e6').length === 0)
ok('a word that only ends like one does not count', t('subtopic bea3a4e6').join() === 'bea3a4e6')
ok('a known id (isId) is never a commit, even unnamed', linkifyCommitText('see bea3a4e6', P, (k) => k === 'bea3a4e6').length === 1)
ok('markdown: the SPL-1164 sentence stays text', linkifyCommitMarkdown('in topic bea3a4e6', P) === 'in topic bea3a4e6')
ok('a code span named as a topic is not a commit', links(linkifyCommitBlocks([{ type: 'para', parts: [{ type: 'text', text: 'in topic ' }, { type: 'inline', text: 'bea3a4e6' }] }], P)[0].parts).length === 0)
ok('control: a code span after "commit" links', links(linkifyCommitBlocks([{ type: 'para', parts: [{ type: 'text', text: 'commit ' }, { type: 'inline', text: 'bea3a4e6' }] }], P)[0].parts).length === 1)

/* SPL-6073 (t1 15c359fd msg cf05b3ef): c-001's SPAWN QUEUE alert says
   "- ask 0afbe165, 30 min in line"; the WUI linked the ask id as a commit and
   the click opened a 404. A hex the text names as an ask is an id too. */
ok('SPL-6073: "ask 0afbe165" (the alert line) is not a commit link', t('- ask 0afbe165, 30 min in line, held by: CPU overflow').length === 0)
ok('ask / asks / ask_id / ASK_ID= / ask id: <hex> are ids', t('asks 0afbe165, ask_id 0afbe165, ASK_ID=0afbe165, ask id: 0afbe165, Ask #0afbe165').length === 0)
ok('a code span named as an ask is not a commit', links(linkifyCommitBlocks([{ type: 'para', parts: [{ type: 'text', text: 'ask ' }, { type: 'inline', text: '0afbe165' }] }], P)[0].parts).length === 0)
ok('control: a word that only ends like ask still links (task is its own rule)', t('flask 0afbe165').join() === '0afbe165')
ok('control: a sha after "landed" / "fix" / "sha" in the same alert still links', t('ask 0afbe165 landed in 785470e9c, fix 785470e9d, sha 785470e9e').join() === '785470e9c,785470e9d,785470e9e')

/* SPL-9087 (t1 e788e0b0 msgs 01729846, a30cbe10): SPL-9022's description says
   "Owner answers: poll 700bc664 A"; the WUI linked the poll's id as a commit
   (a 404). A poll or a form is a message: its id is never a commit. */
ok('SPL-9087: "poll 700bc664 A" is not a commit link', t('Owner answers: poll 700bc664 A (keep it)').length === 0)
ok('SPL-9087: "form c847d21b" is not a commit link', t('see form c847d21b').length === 0)
ok('polls / forms / poll id: / Form #<hex> are ids', t('polls 700bc664, forms c847d21b, poll id: 700bc664, Form #c847d21b').length === 0)
ok('a code span named as a poll is not a commit', links(linkifyCommitBlocks([{ type: 'para', parts: [{ type: 'text', text: 'poll ' }, { type: 'inline', text: '700bc664' }] }], P)[0].parts).length === 0)
ok('control: a bare sha 368450c92 still links', t('landed in 368450c92').join() === '368450c92')
ok('control: "topic bea3a4e6" stays text', t('topic bea3a4e6').length === 0)
ok('control: a word that only ends like poll / form still links', t('platform 700bc664, uniform c847d21b').join() === '700bc664,c847d21b')

/* the seam: nothing registered (a unit test, the cnf unset, chunk not loaded) = the old tree */
setCommitLinkProvider(null)
ok('hook: no provider is null', activeCommitLinker() === null)
const plain = parseBody('fixed in 785470e9c')
ok('parseBody unchanged without a linker', links(plain[0].parts).length === 0)
setCommitLinkProvider(() => { throw new Error('x') })
ok('hook: a throwing provider is null (the body still renders)', activeCommitLinker() === null)
setCommitLinkProvider(() => commitLinker(WEB, '/commit/'))
ok('parseBody links a hash once a linker is registered', links(parseBody('fixed in 785470e9c')[0].parts).join() === '785470e9c')
ok('markdownSource: SPL-1164 "in topic bea3a4e6" (prose and code span) stays text', markdownSource('# x\nin topic bea3a4e6 and topic `bea3a4e6`, commit bea3a4e6') === '# x\nin topic bea3a4e6 and topic `bea3a4e6`, commit [bea3a4e6](' + P + 'bea3a4e6)')
ok('markdownSource links a hash in prose and a hash-only code span', markdownSource('# x\nfixed in 785470e9c `785470e9c` `git show 785470e9c`') === '# x\nfixed in [785470e9c](' + P + '785470e9c) [`785470e9c`](' + P + '785470e9c) `git show 785470e9c`')
setCommitLinkProvider(null)

/* no repository literal in the three url users: every piece comes from cnf */
for (const f of ['src/utils/commit-links.ts', 'src/utils/help.ts', 'src/utils/connect-agent.ts']) {
  const src = readFileSync(new URL('../../' + f, import.meta.url), 'utf8')
  /* SPL-7283: the one url allowed is Go's own download site (go.dev/dl), from
     which the Connect-an-agent block installs the toolchain go.mod names; it is
     no repository and no tenant host, so it is not cnf */
  const rest = f === 'src/utils/connect-agent.ts' ? src.replaceAll('https://go.dev/dl/', '') : src
  ok(`${f} names no repository url`, !/https?:\/\/(?!\/)[a-z0-9.-]+\.[a-z]{2,}\//i.test(rest))
}

const suite = runsInUnitSuite(import.meta.url)
ok('pnpm test runs this suite', suite.ok, suite.why)

if (failed) {
  console.log(`commit-links: ${failed} FAILED`)
  process.exit(1)
}
console.log('commit-links: all passed')

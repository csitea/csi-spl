/**
 * The task text of do_spl_discussion_over_limit (spec 034 FR-RI-005,
 * SPL-9726): `node discussion-over-limit-task.mjs <start.json> <msg-ai-actions.mjs>`
 * prints it. A re-incarnation is the web page's own instruction
 * (reincarnatePost), so its steps and its title rule have one copy.
 */
import { readFileSync } from 'node:fs'
import { pathToFileURL } from 'node:url'

const [startFile, actions] = process.argv.slice(2)
const { reincarnatePost } = await import(pathToFileURL(actions).href)
const s = JSON.parse(readFileSync(startFile, 'utf8'))
const card = JSON.parse(Buffer.from(s.opening, 'base64').toString('utf8'))
const topic = `topic \`${s.topic}\` (workspace ${s.ws})`
const why = `Started by itself (discussion-over-limit ${s.topic}; spec 034 FR-RI-005): a new issue (number ${s.new.slice(0, 5).join(', ')}) took it to ${s.count} issues, archived ones too, ${s.open} of them open; the limit is ${s.limit}.`
const text = s.kind === 'split'
  ? [
      `**Issue split** (discussion-over-limit): split the open issues of ${topic}.`,
      `Do not re-incarnate it: that would carry all ${s.open} open issues along. Split them by the rule of csi-spl-doc/specs/135-work-process/spec.md section 13 (SPL-9194): 2 or more logically grouped discussions of at most ${s.limit} open issues each, level-1 / level-2 / level-3 by dependency.`,
    ]
  : [reincarnatePost(card, { workspace: s.ws, link: `/t/${s.topic}` })]
process.stdout.write([...text, why].join('\n\n') + '\n')

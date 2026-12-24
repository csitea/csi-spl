// specs/025 FR-006/FR-008: the WUI's reading of GET /v1/view/me.
// Run: node tests/unit/access.test.mjs
import { accessAllows, archivePolicyOf, ownerAllows, canRemoveMember, normalizeActAs, normalizeMe, roleLabelKey, ROLE_IDS, LABELLED_ADDON_ROLE_IDS, MEMBERS_IMPERSONATE } from '../../src/utils/access.mjs'
import { runsInUnitSuite } from './lib/in-suite.mjs'

let failed = 0
const ok = (name, cond, why = '') => { if (cond) console.log(`  OK   ${name}`); else { failed++; console.log(`  FAIL ${name} ${why}`) } }

console.log('access')
const tester = normalizeMe({ human_id: 'HUM-3', tenant_id: 't1', role: 'tester', tenant_owner: false, permissions: ['notes.send', 'topics.read'] })
ok('tester reads and sends notes', accessAllows(tester, 'topics.read') && accessAllows(tester, 'notes.send'))
ok('CONTROL: tester is not offered channel create', !accessAllows(tester, 'channels.manage'))
ok('CONTROL: tester is not offered agent commands', !accessAllows(tester, 'agents.command'))
const owner = normalizeMe({ human_id: 'HUM-1', role: 'biz_owner', tenant_owner: true, permissions: ['billing.manage', 'channels.manage'] })
ok('owner flags', owner.tenantOwner === true && owner.role === 'biz_owner' && accessAllows(owner, 'billing.manage'))
const guest = normalizeMe({ human_id: null, tenant_id: 't1', role: null, tenant_owner: null, permissions: null })
ok('door-off guest: unrestricted, no role', guest.permissions === null && guest.role === null && accessAllows(guest, 'channels.manage'))
ok('no answer (old hub / error): fails open', accessAllows(null, 'channels.manage') && accessAllows(normalizeMe(undefined), 'x'))
// t1 5ea2e615: an owner's action (Make an issue of a blocker) fails open like accessAllows
ok('ownerAllows: the owner yes, a tester no (CONTROL)', ownerAllows(owner) && !ownerAllows(tester))
ok('ownerAllows: no answer or a door-off guest fails open', ownerAllows(null) && ownerAllows(guest))
// spec 153 3.6 C26b (SPL-3229): the whole role set is kept, so an admin whose primary role is not admin is seen as one
ok('C26b normalizeMe keeps roles', JSON.stringify(normalizeMe({ role: 'developer', roles: ['developer', 'admin'] }).roles) === '["developer","admin"]')
ok('C26b roles: not sent = [], junk dropped', normalizeMe({ role: 'admin' }).roles.length === 0 && normalizeMe({ roles: ['admin', 3, '', null] }).roles.join() === 'admin')
ok('junk permissions are dropped', normalizeMe({ permissions: ['a', 3, null] }).permissions.length === 1)
ok('role keys for the ten roles, architect and visitor (025 14) among them', ROLE_IDS.length === 10 && ROLE_IDS.includes('architect') && ROLE_IDS.includes('visitor') && ROLE_IDS.every((r) => roleLabelKey(r) === `role.${r}`))
ok('unknown / empty role has no key', roleLabelKey('custom_x') === '' && roleLabelKey(null) === '')
ok('the accountant roles have a label key (SPL-5359)', LABELLED_ADDON_ROLE_IDS.length === 2 && LABELLED_ADDON_ROLE_IDS.every((r) => roleLabelKey(r) === `role.${r}`) && roleLabelKey('time_accountant') === '')
// CLE-77819: the workspace archive policy, defaulting to everyone.
ok('archive policy: the three values pass through', archivePolicyOf('admins') === 'admins' && archivePolicyOf('starter') === 'starter' && archivePolicyOf('everyone') === 'everyone')
ok('archive policy: unset / unknown falls back to everyone', archivePolicyOf(undefined) === 'everyone' && archivePolicyOf('nobody') === 'everyone')
ok('normalizeMe carries the policy; absent = everyone', normalizeMe({ topic_archive_policy: 'admins' }).topicArchivePolicy === 'admins' && normalizeMe({ role: 'admin' }).topicArchivePolicy === 'everyone')

// CLE-77799: the People card "Remove from workspace" guard (owner 1fc29f99).
const admin = normalizeMe({ human_id: 'HUM-1', role: 'admin', permissions: ['members.invite', 'topics.read'] })
const plain = normalizeMe({ human_id: 'HUM-9', role: 'regular_user', permissions: ['topics.read'] })
ok('admin may remove another member', canRemoveMember(admin, { targetId: 'HUM-3', selfId: 'HUM-1' }))
ok('CONTROL: a regular user is offered no remove', !canRemoveMember(plain, { targetId: 'HUM-3', selfId: 'HUM-9' }))
ok('never remove yourself', !canRemoveMember(admin, { targetId: 'HUM-1', selfId: 'HUM-1' }))
ok('never the last owner', !canRemoveMember(admin, { targetId: 'HUM-2', selfId: 'HUM-1', targetIsOwner: true, ownerCount: 1 }))
ok('an owner among several may be removed', canRemoveMember(admin, { targetId: 'HUM-2', selfId: 'HUM-1', targetIsOwner: true, ownerCount: 2 }))
ok('no target id: no action', !canRemoveMember(admin, { targetId: '', selfId: 'HUM-1' }))
ok('fails open when the role is unknown (mock/old hub), hub is the control', canRemoveMember(null, { targetId: 'HUM-3', selfId: 'HUM-1' }))
// specs/054: the act-as banner state parsed from GET /v1/view/me.
ok('members.impersonate is the act-as permission', MEMBERS_IMPERSONATE === 'members.impersonate')
ok('no act_as: normal session, null (no banner)', normalizeMe({ human_id: 'HUM-1', role: 'admin' }).actAs === null)
const cloneMe = normalizeMe({ human_id: 'HUM-9', role: 'developer', act_as: { target_hum: 'HUM-3', target_name: 'FirstName LastName', expires_at: '2026-09-30T12:00:00Z' } })
ok('act_as parsed for a clone session', cloneMe.actAs && cloneMe.actAs.targetHum === 'HUM-3' && cloneMe.actAs.targetName === 'FirstName LastName')
ok('normalizeActAs: null on junk / missing target', normalizeActAs(null) === null && normalizeActAs({}) === null && normalizeActAs({ target_hum: '' }) === null)
ok('normalizeActAs: name falls back to the hum id', normalizeActAs({ target_hum: 'HUM-3' }).targetName === 'HUM-3')

const s = runsInUnitSuite(import.meta.url)
ok('pnpm test runs this suite', s.ok, s.why)

console.log(failed ? `access: ${failed} FAILED` : 'access: all OK')
if (failed) process.exitCode = 1

<!-- CLE-77794 (owner 2026-09-30, topic 1fc29f99): a tenant member's card - the
     "small info on the right side" the People section opens. Avatar, name,
     owner/member, last seen and their free-text interests (humans.interests,
     rdb 0086), read from /v1/view/roster. A Message button opens the DM. -->
<template>
  <div class="feed-col" data-test="person-page">
    <header class="feed-header">
      <MobileBack />
      <h2 class="person-head">
        <SpoolAvatar :id="humanId" box="box-wui" :size="26" />
        <HumanName :id="humanId" box="box-wui" />
      </h2>
    </header>
    <div class="feed-body">
      <div class="person-card" data-test="person-card">
        <div class="person-card__hero">
          <SpoolAvatar :id="humanId" box="box-wui" :size="64" />
          <div class="person-card__heroText">
            <p class="person-card__name"><HumanName :id="humanId" box="box-wui" /></p>
            <p class="person-card__status" data-test="person-status">
              <span class="status-dot" :class="[{ on: online }, manual ? 'dot--' + manual.ring : '']" aria-hidden="true" />
              {{ online ? t('people.online') : t('people.offline') }}
            </p>
            <!-- spec 096 §5: the full manual status - state, until, note -->
            <p v-if="manual" class="person-card__manual" data-testid="person-manual-status">{{ manual.full }}</p>
          </div>
        </div>
        <dl class="person-card__facts">
          <dt>{{ t('people.role') }}</dt>
          <dd data-test="person-role">{{ roleSet.length ? roleSet.map(roleName).join(', ') : (isOwner ? t('people.owner') : t('people.member')) }}</dd>
          <!-- spec 154 section 12: every member of this workspace reads the address -->
          <template v-if="email">
            <dt>{{ t('settings.email') }}</dt>
            <dd data-test="person-email"><a :href="'mailto:' + email">{{ email }}</a></dd>
          </template>
          <!-- spec 154 section 12.5: the member's own phone, never in t1 (the hub answers null there) -->
          <template v-if="phone">
            <dt>{{ t('contacts.phone') }}</dt>
            <dd data-test="person-phone">
              <a v-if="phoneLink" :href="phoneLink" :target="/^https:/i.test(phoneLink) ? '_blank' : undefined" rel="noopener noreferrer">{{ phone }}</a>
              <template v-else>{{ phone }}</template>
            </dd>
          </template>
          <dt>{{ t('people.last_seen') }}</dt>
          <dd data-test="person-last-seen">{{ lastSeen }}</dd>
          <dt>{{ t('settings.member_id') }}</dt>
          <dd><code>{{ humanId }}</code></dd>
        </dl>
        <!-- spec 154 2.7: one line when one of the reader's contacts is this member -->
        <p v-if="myContactId" class="person-card__contact" data-test="person-in-contacts">
          <NuxtLink :to="localePath('/people/contact/' + encodeURIComponent(myContactId))">{{ t('contacts.in_your_contacts') }}</NuxtLink>
        </p>
        <section class="person-card__interests">
          <h3>{{ t('people.interests') }}</h3>
          <p v-if="interests" class="person-card__interestsText" data-test="person-interests">{{ interests }}</p>
          <p v-else class="muted" data-test="person-interests-empty">{{ t('people.no_interests') }}</p>
        </section>
        <!-- SPL-5558: the member's own average hours per day, hours.norm only -->
        <PersonHoursNorm v-if="canSetHoursNorm" :human-id="humanId" />
        <!-- CLE-77799 (owner 6da1d88e): one action row, same-size buttons with
             icon + label + a tooltip each. Message is the primary; Activity log
             (admin-only, audit.read) and Remove (admin-only) are secondary
             ghost buttons, Remove in a readable danger style (outline red text,
             not red-on-red). Removal reuses DELETE /v1/members/<id>; the hub
             re-checks self / last-owner / role-coverage and is the authority. -->
        <div v-if="hasActions" class="person-card__actions">
          <button v-if="!isSelf" type="button" class="btn person-card__act" data-test="person-message" :title="t('people.message')" @click="message">
            <UiIcon name="messages" :size="16" /><span>{{ t('people.message') }}</span>
          </button>
          <!-- t1 ea0af569 (B): on the reader's OWN card only, password sign-ins
               only; opens Settings -> Sign-in and security -->
          <NuxtLink v-if="canChangePassword" :to="localePath(CHANGE_PASSWORD_PATH)" class="btn ghost person-card__act" data-test="person-change-password" :title="t('user_menu.change_password')">
            <UiIcon name="lock" :size="16" /><span>{{ t('user_menu.change_password') }}</span>
          </NuxtLink>
          <button v-if="canSeeActivity" type="button" class="btn ghost person-card__act" data-test="person-activity-open" :title="t('activity.open_hint')" @click="activityOpen = true">
            <UiIcon name="history" :size="16" /><span>{{ t('activity.open') }}</span>
          </button>
          <button v-if="canRemove" type="button" class="btn ghost danger person-card__act" data-test="person-remove" :title="t('people.remove_hint')" @click="confirmOpen = true">
            <UiIcon name="trash" :size="16" /><span>{{ t('people.remove') }}</span>
          </button>
        </div>
        <p v-if="removeError" class="person-card__error" role="alert" data-test="person-remove-error">{{ removeError }}</p>
      </div>
    </div>

    <PersonActivityDialog v-model:open="activityOpen" :human-id="humanId" />

    <UiDialog :open="confirmOpen" size="md" :title="t('people.remove_confirm_title')" @update:open="confirmOpen = $event">
      <p data-test="person-remove-text">{{ t('people.remove_confirm', { name: personName }) }}</p>
      <template #footer>
        <button type="button" class="btn ghost" data-test="person-remove-cancel" @click="confirmOpen = false">{{ t('common.cancel') }}</button>
        <button type="button" class="btn danger" :disabled="removing" data-test="person-remove-ok" @click="removeMember">{{ t('people.remove') }}</button>
      </template>
    </UiDialog>
  </div>
</template>

<script setup lang="ts">
import UiDialog from '~/components/UiDialog.vue'
import PersonActivityDialog from '~/components/PersonActivityDialog.vue'
import PersonHoursNorm from '~/components/PersonHoursNorm.vue'
import { HOURS_NORM_PERM } from '~/utils/hours-norm.mjs'
import { useRosterStore } from '~/stores/roster'
import { useHumanStatusStore } from '~/stores/human-status'
import { useAccessStore } from '~/stores/access'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useHumanNames } from '~/composables/useHumanNames'
import { shownPerson } from '~/utils/channel-feed.mjs'
import { canRemoveMember } from '~/utils/access.mjs'
import { normalizeDirectory, USERS_PERMISSION, userErrorKey } from '~/utils/tenant-users.mjs'
import { useRoleName } from '~/composables/useRoleName'
import { isoDateTime } from '~/utils/date-iso.mjs'
import { CHANGE_PASSWORD_PATH, changePasswordOffered } from '~/utils/user-menu'
import { useSessionStore } from '~/stores/session'
import { contactsList } from '~/utils/contacts-client.mjs'
import { memberCard } from '~/utils/member-card-client.mjs'
import { contactHref } from '~/utils/contact-links.mjs'

const route = useRoute()
const roster = useRosterStore()
const access = useAccessStore()
const api = useSpoolApi()
const names = useHumanNames()
const localePath = useLocalePath()
const { t } = useI18n({ useScope: 'global' })

const humanId = computed(() => decodeURIComponent(String(route.params.id || '')))
const detail = computed(() => roster.humansDetail[humanId.value] || { owner: false, interests: '', last_seen: '' })
const isOwner = computed(() => detail.value.owner || roster.owners.includes(humanId.value))
const interests = computed(() => String(detail.value.interests || '').trim())
const online = computed(() => roster.isOnline(humanId.value, 'box-wui'))
const manual = computed(() => useHumanStatusStore().statusLabel(humanId.value, t))
const isSelf = computed(() => roster.self?.id === humanId.value)
const lastSeen = computed(() => (detail.value.last_seen ? isoDateTime(detail.value.last_seen) : t('people.never_seen')))
const personName = computed(() => names.label(humanId.value, 'box-wui') || humanId.value)
/* SPL-10214: the browser tab's name */
usePageName(() => shownPerson(humanId.value, 'box-wui', names.names.value))

/* CLE-77799: the "Remove from workspace" action, for tenant admins/owners only
   (members.invite), never on the reader or the last owner. The hub re-checks. */
const canRemove = computed(() => canRemoveMember(access.me, {
  targetId: humanId.value,
  selfId: roster.self?.id,
  targetIsOwner: isOwner.value,
  ownerCount: roster.owners.length,
}))
const confirmOpen = ref(false)
const removing = ref(false)
const removeError = ref('')

/* CLE-77799: the admin-only Activity log (audit.read), a dialog off the card. */
const canSeeActivity = computed(() => access.can('audit.read'))
/* SPL-5558: the member's own average hours per day, for hours.norm holders
   (biz owner, product owner, admin); the hub re-checks. A static import: an
   async one unmounted while the reader's role lands threw in Vue's unmount
   ("Cannot destructure property 'bum'") and left the card unrefreshed. */
const canSetHoursNorm = computed(() => access.can(HOURS_NORM_PERM))
const activityOpen = ref(false)
/* the action row shows only when there is at least one action for this reader. */
/* t1 ea0af569 (B): "Change password" on the reader's own card, same rule as the account menu. */
const session = useSessionStore()
const canChangePassword = computed(() => isSelf.value && changePasswordOffered(session.claims, access.me?.actAs))
const hasActions = computed(() => !isSelf.value || canSeeActivity.value || canRemove.value || canChangePassword.value)

/* the roster is already loaded for the DM list; refresh once so a deep link
   straight to this card (no sidebar visited yet) still has the detail. The
   reader's role/permission (for the remove action) is read once here too. */
onMounted(() => {
  if (!roster.humansDetail[humanId.value]) void roster.refresh()
  void access.load()
})

/* spec 154 2.7: the matching contact, read only where contacts are on; the
   panel shares this one read. A failed read only leaves the line out. */
const myContactId = ref('')
watch([humanId, () => access.contacts && !access.me?.actAs], async ([member, on]) => {
  myContactId.value = ''
  if (!on) return
  const list = await contactsList(api, String(session.claims?.hum || '')).catch(() => [])
  if (member === humanId.value) myContactId.value = list.find((c: { member_id?: string | null }) => c.member_id === member)?.contact_id || ''
}, { immediate: true })

/* spec 154 section 12 (SPL-5431): the member's address, which the hub answers to
   a person of this same workspace only. A refusal (403 under act-as, 404) or a
   failed read only leaves the row out. */
const email = ref('')
/* section 12.5 (SPL-5707): the member's phone from the same card; the hub
   answers null in a name-only workspace (t1) and in the demo. The link
   follows the reader's phone_app choice, as a contact's does. */
const phone = ref('')
const phoneLink = computed(() => (phone.value ? contactHref('tel:' + phone.value, session.claims) : null))
watch([humanId, () => !access.me?.actAs], async ([member, person]) => {
  email.value = ''
  phone.value = ''
  if (!person || !member) return
  const card = await memberCard(api, member).catch(() => null)
  if (member !== humanId.value) return
  email.value = card?.email || ''
  phone.value = card?.phone || ''
}, { immediate: true })

/* SPL-5056: the member's whole role set. Only GET /v1/members carries it
   (members.invite): another reader keeps Owner / Member, and so does a failed read. */
const roleName = useRoleName()
const roleSet = ref<string[]>([])
watch([humanId, () => access.can(USERS_PERMISSION)], async ([member, may]) => {
  roleSet.value = []
  if (!may) return
  const dir = normalizeDirectory(await api.listTenantUsers().catch(() => null))
  if (member === humanId.value) roleSet.value = dir.members.find((m: { humanId: string }) => m.humanId === member)?.roles || []
}, { immediate: true })

function message() {
  void navigateTo(localePath('/dm/' + encodeURIComponent(humanId.value + '@box-wui')))
}

async function removeMember() {
  if (removing.value) return
  removing.value = true
  removeError.value = ''
  try {
    await api.removeTenantUser(humanId.value)
    confirmOpen.value = false
    await navigateTo(localePath('/people'))
  } catch (e) {
    removeError.value = t(userErrorKey(e))
  } finally {
    removing.value = false
  }
}
</script>

<style scoped>
.person-head { display: flex; align-items: center; gap: 8px; min-width: 0; }
.person-head :deep(.spool-avatar) { border-radius: 50%; flex-shrink: 0; }
.person-card { padding: 16px; max-width: 640px; display: flex; flex-direction: column; gap: 18px; min-width: 0; }
.person-card__hero { display: flex; align-items: center; gap: 14px; min-width: 0; }
.person-card__hero :deep(.spool-avatar) { border-radius: 50%; flex-shrink: 0; }
.person-card__heroText { min-width: 0; }
.person-card__name { margin: 0; font-size: 1.1rem; font-weight: 700; overflow-wrap: anywhere; }
.person-card__status { margin: 4px 0 0; display: flex; align-items: center; gap: 6px; color: var(--color-muted); font-size: 0.85rem; }
.status-dot { width: 8px; height: 8px; border-radius: 50%; background: var(--color-muted); flex-shrink: 0; }
.status-dot.on { background: var(--color-ok); }
.status-dot.dot--busy { box-shadow: 0 0 0 1px var(--color-surface), 0 0 0 3px var(--color-warn); }
.status-dot.dot--unavailable { box-shadow: 0 0 0 1px var(--color-surface), 0 0 0 3px var(--color-danger); }
.person-card__manual { margin: 4px 0 0; font-size: 0.85rem; overflow-wrap: anywhere; }
.person-card__facts { display: grid; grid-template-columns: auto minmax(0, 1fr); gap: 6px 14px; margin: 0; }
.person-card__facts dt { color: var(--color-muted); font-size: 0.8125rem; }
.person-card__facts dd { margin: 0; overflow-wrap: anywhere; min-width: 0; }
.person-card__contact { margin: 0; }
.person-card__interests h3 { margin: 0 0 6px; font-size: 0.9rem; }
.person-card__interestsText { margin: 0; white-space: pre-wrap; overflow-wrap: anywhere; }
/* CLE-77799 (owner 6da1d88e): one action row, clear of the pane divider, with
   same-size icon+label buttons. Message is the primary; Activity log and Remove
   are secondary (ghost); Remove is the shared readable danger style. */
.person-card__actions { display: flex; gap: 10px; flex-wrap: wrap; margin-top: 4px; }
.person-card__act { display: inline-flex; align-items: center; gap: 6px; }
/* the Change password link is an <a>: same size as the buttons, no underline */
a.person-card__act { min-height: var(--tap, 44px); text-decoration: none; }
.person-card__error { margin: 8px 0 0; color: var(--color-danger); overflow-wrap: anywhere; }
@media (max-width: 480px) {
  .person-card__facts { grid-template-columns: minmax(0, 1fr); gap: 0; }
  .person-card__facts dd + dt { margin-top: 8px; }
}
</style>

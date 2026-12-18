import type { Ref } from 'vue'
import type { PointMenuItem } from '~/components/UiPointMenu.vue'
import { laneHoldKeys } from '~/utils/monitoring-lanes.mjs'

/**
 * SPL-6895 (owner msg 255b1d71: "the right click menu and option should be
 * pause / set on-hold"): a lane row's right-click menu holds one item. It sets
 * the lane's open issues of this workspace to onhold (laneHoldKeys), a
 * person's hold; the status paused (rdb 0401, SPL-7681) is set by a pause. The lanes page had no row
 * menu before; the result shows on the prio note line.
 */
type HoldLane = { issues: { key: string, status: string }[] }
type HoldApi = { updateIssue: (ref: string, patch: { status: string }) => Promise<unknown> }
type HoldOpts = {
  api: () => HoldApi
  t: (key: string, params?: Record<string, unknown>) => string
  note: Ref<string>
  failed: Ref<boolean>
  refresh: () => void
}

export function useLaneHold(o: HoldOpts) {
  const menu = ref<{ x: number, y: number, keys: string[] } | null>(null)
  const items = computed<PointMenuItem[]>(() => [{
    id: 'hold', icon: 'pause', labelKey: 'issues_menu.hold',
    disabled: !menu.value?.keys.length, hintKey: 'monitoring.lanes.hold_none',
  }])
  function openMenu(lane: HoldLane, ev: MouseEvent) {
    ev.preventDefault()
    menu.value = { x: ev.clientX, y: ev.clientY, keys: laneHoldKeys(lane) }
  }
  function closeMenu() { menu.value = null }
  async function choose(id: string) {
    const keys = menu.value?.keys || []
    menu.value = null
    if (id !== 'hold' || !keys.length) return
    try {
      for (const k of keys) await o.api().updateIssue(k, { status: 'onhold' })
      o.failed.value = false
      o.note.value = o.t('monitoring.lanes.hold_saved', { keys: keys.join(', ') })
      o.refresh()
    } catch (e) {
      o.failed.value = true
      o.note.value = o.t('monitoring.lanes.hold_failed', { token: String((e as { token?: string })?.token || (e as { status?: number })?.status || '') })
    }
  }
  return { holdMenu: menu, holdItems: items, openHoldMenu: openMenu, closeHoldMenu: closeMenu, chooseHold: choose }
}

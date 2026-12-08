// Fleet load card types. Kept apart from mjs-shims.d.ts (that file is another lane's).
declare module '~/utils/fleet-load.mjs' {
  export const FLEET_OPERATOR_KEY: string
  export const FLEET_STORE_KEY: string
  export const FLEET_READS_KEY: string
  export function mockFleetOperator(store?: Storage | null): boolean
  export const FLEET_BOX_MAX: number
  export const FLEET_BAD_SETTING: string
  export const FLEET_DEFAULT_LOW: number
  export const FLEET_DEFAULT_HIGH: number
  export const FLEET_DEFAULT_RUNNER_CPU: number
  export const FLEET_DEFAULT_CI_OVERFLOW: boolean
  export const FLEET_DEFAULT_RUNNER_CPUS: number
  export const FLEET_RUNNER_CPUS_MAX: number
  export const FLEET_AGENT_KINDS: string[]

  export interface FleetBoxBand {
    box: string
    low: number
    high: number
    /** SPL-3876: the level the box pick aims to keep this box at, low..high; absent / null = high */
    aim?: number | null
    /** rdb 0152: this box's own runner CPU cap; absent / null = the fleet's */
    runnerCpuPct?: number | null
    /** rdb 0185: this box's own CI runner cores; absent / null = the fleet's */
    runnerCpus?: number | null
  }
  export interface FleetKindPause {
    kind: string
    until: string
    reason: string
    box: string
  }
  export interface FleetLoadStored {
    low: number | null
    high: number | null
    boxOrder: string[] | null
    boxes?: FleetBoxBand[] | null
    kindsOff?: string[] | null
    runnerCpuPct?: number | null
    ciOverflow?: boolean | null
    runnerCpus?: number | null
    slots?: Record<string, unknown>[] | null
  }
  /** rdb 0362: the night slot's own values; '' / [] = the day band's */
  export interface FleetNight {
    low: number | ''
    high: number | ''
    runnerCpuPct: number | ''
    runnerCpus: number | ''
    boxes: FleetBoxBand[]
  }
  export interface FleetLoadView {
    low: number
    high: number
    boxOrder: string[]
    boxes: FleetBoxBand[]
    kindsOff: string[]
    paused: FleetKindPause[]
    runnerCpuPct: number
    ciOverflow: boolean
    runnerCpus: number
    source: string
    /** rdb 0362: the slots as the hub sent them, and the one in force ('' = none) */
    slots: Record<string, unknown>[]
    slot: string
    night: FleetNight
    stored: FleetLoadStored
    defaults: { low: number, high: number, boxOrder: string[], runnerCpuPct: number, ciOverflow: boolean, runnerCpus: number }
  }
  export interface FleetLoadDraft {
    low: number
    high: number
    boxOrder: string[]
    resetLow: boolean
    resetHigh: boolean
    resetOrder: boolean
    boxes?: FleetBoxBand[]
    resetBoxes?: boolean
    kindsOff?: string[]
    lift?: string[]
    runnerCpuPct?: number | ''
    resetCpu?: boolean
    ciOverflow?: boolean
    resetOverflow?: boolean
    runnerCpus?: number | ''
    resetCpus?: boolean
    night?: FleetNight
  }

  export function validFleetBox(id: unknown): boolean
  export function fleetBandList(v: unknown): FleetBoxBand[]
  export function fleetBandMap(list: FleetBoxBand[]): Record<string, { low: number, high: number }>
  export function fleetBandOk(b: unknown): boolean
  export function fleetAimOk(b: unknown): boolean
  export function fleetCpuOk(v: unknown): boolean
  export function fleetCpusOk(v: unknown): boolean
  export function fleetKindList(v: unknown): string[]
  export function fleetPauseList(v: unknown): FleetKindPause[]
  export function fleetKindsOk(kindsOff: unknown): boolean
  export function fleetNightOk(night: FleetNight, fallback: { low: number | '', high: number | '' }): boolean
  export function fleetLoadReadable(me: { operatorAdmin?: boolean | null } | null | undefined): boolean
  export function fleetLoadForbidden(err: unknown): boolean
  export function fleetLoadStatusDetail(err: unknown): string
  export function normalizeFleetLoad(body: unknown): FleetLoadView
  export function fleetLoadPatchBody(saved: FleetLoadView, draft: FleetLoadDraft): Record<string, unknown>
  export function suggestFleetBoxes(stats: unknown): string[]
  export function fleetBoxBandOf(view: FleetLoadView | null | undefined, box: string): { low: number, high: number } | null
  export function fleetBoxCpusOf(view: FleetLoadView | null | undefined, box: string): number | null
  export function fleetBoxCpuOf(view: FleetLoadView | null | undefined, box: string): number | null
  export function fleetBoxBandPatch(view: FleetLoadView | null | undefined, box: string, band: { low: number, high: number } | null): Record<string, unknown>
  export function boxLoadPct(row: unknown): number | null
  export function fleetStoredOk(stored: FleetLoadStored | null | undefined): boolean
  export function applyFleetPatch(stored: FleetLoadStored | null | undefined, patch: Record<string, unknown>): FleetLoadStored | null
  export function mockFleetRead(store?: { getItem(key: string): string | null }): unknown
  export function mockFleetWrite(patch: Record<string, unknown>, store?: { getItem(key: string): string | null, setItem(key: string, value: string): void }): unknown
}

declare module '~/utils/fleet-load-slots.mjs' {
  import type { FleetNight } from '~/utils/fleet-load.mjs'
  export const FLEET_DAY_FROM: string
  export const FLEET_NIGHT_FROM: string
  export const FLEET_SLOTS_MAX: number
  export function fleetSlotAt(slots: unknown, now?: Date): string
  export function fleetNightOf(slots: unknown): FleetNight
  export function fleetNightEmpty(night: FleetNight | null | undefined): boolean
  export function fleetSlotsWire(night: FleetNight): Record<string, unknown>[] | null
  export function fleetSlotsPatch(savedSlots: unknown, night: FleetNight): Record<string, unknown>[] | null | undefined
  export function fleetSlotsOk(slots: unknown, base: { low: number, high: number }): boolean
}

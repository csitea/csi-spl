// Operator console types (spec 074 T008). Kept apart from mjs-shims.d.ts.
declare module '~/utils/operator-console.mjs' {
  export const OPERATOR_MOCK_KEY: string
  export const OPERATOR_STATUSES: readonly ['active', 'suspended', 'archived']
  export const OPERATOR_BILLING: readonly string[]
  export const OPERATOR_WS_ID_RE: RegExp

  export type OperatorStatus = 'active' | 'suspended' | 'archived'
  export interface OperatorWorkspace {
    id: string
    displayName: string
    billingStatus: string
    planId: string
    createdAt: string
    suspendedAt: string
    archivedAt: string
    operator: boolean
  }
  export interface OperatorDraft {
    id?: string
    displayName?: string
    adminEmail?: string
    billingStatus?: string
  }

  export function operatorForbidden(err: unknown): boolean
  export function normalizeOperatorWorkspace(raw: unknown): OperatorWorkspace
  export function normalizeOperatorWorkspaces(body: unknown): OperatorWorkspace[]
  export function operatorWorkspaceStatus(ws: OperatorWorkspace | null | undefined): OperatorStatus
  export function operatorConsoleVisible(rows: unknown): boolean
  export function filterOperatorWorkspaces(rows: OperatorWorkspace[], opts?: { q?: string, status?: string }): OperatorWorkspace[]
  export function operatorCreateBody(draft?: OperatorDraft): { body?: Record<string, string>, error?: string }
  export function operatorRootKey(body: unknown): string
  export function replaceOperatorWorkspace(rows: OperatorWorkspace[], row: unknown): OperatorWorkspace[]
  export function opError(status: number, token: string, detail?: string, permission?: string): Error & { status: number, token: string, detail: string, permission?: string }
  export function browserStore(): Storage | null

  export const READINESS_STEPS: readonly ['invite', 'host', 'docs', 'pin', 'seats', 'first_answer']
  export interface OperatorReadinessStep {
    step: string
    u: string
    state: string
    detail: string
    at: string
    row: string
  }
  export interface OperatorReadiness {
    workspace: string
    readAt: string
    steps: OperatorReadinessStep[]
  }
  export function normalizeOperatorReadiness(body: unknown): OperatorReadiness
  export function readinessStuck(step: { step?: string, state?: string } | null | undefined): boolean
  export function readinessDetailText(
    detail: unknown,
    translate: (key: string, params?: Record<string, string>) => string,
    hasKey: (key: string) => boolean,
  ): string
  export function readinessBagKind(
    bag: { pending?: boolean, error?: boolean, body?: unknown } | null | undefined,
  ): 'loading' | 'failed' | 'ready'
}

// The operator console's mock hub (perf round 25 row 02): off the first screen.
declare module '~/utils/operator-console-mock.mjs' {
  export const OPERATOR_MOCK_STORE_KEY: string
  export const OPERATOR_MOCK_READINESS_KEY: string
  export function operatorMockSeed(): Array<Record<string, unknown>>
  export function mockOperatorList(store?: Storage | null): { workspaces: Array<Record<string, unknown>> }
  export function mockOperatorCreate(body?: Record<string, unknown>, store?: Storage | null, now?: string): Record<string, unknown>
  export function mockOperatorPatch(id: string, patch?: Record<string, unknown>, store?: Storage | null, now?: string): { workspace: Record<string, unknown> }
  export function mockOperatorArchive(id: string, store?: Storage | null, now?: string): { workspace: Record<string, unknown> }
  export function mockOperatorReadiness(id: string, store?: Storage | null): Record<string, unknown>
}

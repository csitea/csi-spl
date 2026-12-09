// Spec 187 row S8 (SPL-7559): the types of scheduled-tasks.mjs, the task and
// run JSON of 9.1.5 (/v1/tasks, /v1/operator/tasks) and the editor's form.
export interface ScheduledTask {
  task_id: string
  level: 'workspace' | 'instance'
  name: string
  owner_id: string
  template: string
  scope_object: string
  scope_where: string[]
  scope_query: string
  max_objects: number
  trigger_kind: string
  trigger_spec: Record<string, unknown>
  tz: string
  action_kind: string
  action_spec: Record<string, unknown>
  state: 'on' | 'paused'
  paused_reason: string
  next_due_at: string | null
  fail_streak: number
  created_by: string
  created_at: string | null
  updated_at: string | null
  /** an instance task: the workspaces it runs in, [] = every one */
  tenants?: string[]
}
export interface TaskRun {
  run_id: string
  task_id: string
  level: string
  cause: string
  chain: string[]
  started_at: string | null
  ended_at: string | null
  outcome: string
  matched: number
  acted: number
  failures: { object: string, reason: string }[]
  error: string
  tokens: number
  agent_id: string
  result_msg_id: string
  /** an instance run: the workspace it ran in */
  tenant?: string
}
export interface TaskForm {
  task_id: string
  name: string
  template: string
  object: string
  where: string[]
  query: string
  maxObjects: number
  trigger: string
  at: string
  interval: number
  atTime: string
  weekdays: number[]
  monthDay: number
  cron: string
  on: string
  tz: string
  action: string
  channel: string
  label: string
  priority: number
  mention: string
  mentionAssignee: boolean
  prompt: string
  agent: string
  state: 'on' | 'paused'
  tenants: string
}
export interface TaskScope { kind: 'channel' | 'topic' | 'issue' | 'epic', id: string, channel?: string, title?: string }
export type TaskListFilter = Partial<Record<'channel' | 'topic' | 'issue' | 'epic', string>>
export interface TaskSummaryPart { key: string, params: Record<string, string | number>, days?: string[], next?: number[] }

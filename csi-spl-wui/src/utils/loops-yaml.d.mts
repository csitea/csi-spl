// Spec 182 section 13 (SPL-9876): the types of loops-yaml.mjs.
import type { TopicLoopBody } from './topic-loops'

/** An i18n key and its params. */
export type LoopText = [string, Record<string, unknown>]

/** One loop of the file: the loop JSON's config fields (spec 182 7.1.2) and `paused`. */
export interface LoopConfig extends TopicLoopBody {
  paused: boolean
}
export interface LoopImportAdd { config: LoopConfig, body: TopicLoopBody, paused: boolean }
export interface LoopImportSkip { config: LoopConfig, reason: LoopText }
export interface LoopImportPlan { add: LoopImportAdd[], skip: LoopImportSkip[] }

export const LOOPS_YAML_VERSION: number
export const LOOPS_FILE_BYTES: number
export const LOOPS_FILE_MB: number
export function loopConfig(loop: unknown): LoopConfig
export function loopsToYaml(loops: readonly unknown[]): Promise<string>
export function loopsFileName(channel: unknown, id: unknown): string
export function loopsFromYaml(text: string): Promise<{ error: LoopText | null, entries: unknown[] }>
export function planLoopImport(entries: readonly unknown[], limits?: { existing?: readonly unknown[], max?: number }): LoopImportPlan
export function runLoopImport<Row>(add: readonly LoopImportAdd[], write: {
  addLoop: (body: TopicLoopBody) => Promise<Row>
  pauseLoop: (row: Row) => Promise<unknown>
}): Promise<{ done: number, failed: LoopImportAdd | null, cause: unknown }>

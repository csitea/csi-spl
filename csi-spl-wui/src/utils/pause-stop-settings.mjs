/**
 * "Stop a paused agent after N minutes", the WUI side (SPL-7187, spec 179
 * 3.3.2 step 5; owner HUM-10, t1 8ed88c16: "let's put 17 minutes", "let's
 * have this configurable in the workspace settings level"): the registered
 * workspace key of tenants.settings (spec 098) that the hub hands the box on
 * every paused lane row (store/pause_stop.go). A lane of a paused discussion
 * still running N minutes after the pause has its work snapshotted and its
 * agent process stopped. Rides only with the lazy General page. Node tests
 * import this file.
 */

export const PAUSE_STOP_KEY = 'pause_stop_after_min'

/** The range as the hub registers it; a value outside is refused 400 bad_setting. */
export const PAUSE_STOP_RANGE = Object.freeze({ min: 1, max: 1440 })
export const PAUSE_STOP_DEFAULT = 17

/** Whether v is a value the hub takes for the key. */
export function pauseStopValid(v) {
  return Number.isInteger(v) && v >= PAUSE_STOP_RANGE.min && v <= PAUSE_STOP_RANGE.max
}

/** N in force from a GET/PATCH /v1/tenant/settings `settings` map; absent or junk = the default. */
export function pauseStopOf(settings) {
  const v = settings && typeof settings === 'object' ? settings[PAUSE_STOP_KEY] : undefined
  return pauseStopValid(v) ? v : PAUSE_STOP_DEFAULT
}

/**
 * The PATCH settings map for the form value: {} when unchanged or invalid.
 * @returns {Record<string, number>}
 */
export function pauseStopPatch(stored, form) {
  const n = typeof form === 'string' && form.trim() !== '' ? Number(form) : form
  if (!pauseStopValid(n) || n === stored) return {}
  return { [PAUSE_STOP_KEY]: n }
}

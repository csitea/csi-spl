/**
 * The alert half of the in-browser notifications (notify.mjs keeps the
 * rules): the options every alert takes, the target a tap opens and the one
 * place that raises an alert. Only a ping and Settings' test alert need it,
 * so stores/notification.ts loads it on the first alert and it stays off the
 * entry chunk (spec 027 ci_initial_gzip_kb, SPL-7606).
 */

/**
 * SPL-998: the note is the ONE switch for sound. A browser Notification plays
 * the operating system's own alert sound unless it is `silent`, so with the
 * bell on and the note off every alert still beeped. Every alert the WUI
 * raises takes its options from here.
 */
export function notificationOptions(body, chime, tag, data) {
  const o = { body: String(body || ''), silent: !chime }
  /* CLE-77890: what a tap opens (notificationTarget); the worker reads it back */
  if (data) o.data = data
  /* bug A: one alert per feed, the newest replacing the last, so a busy
     channel does not stack a pile of popups */
  if (tag) {
    o.tag = String(tag)
    /* HUM-24 (311427c6): a same-tag alert REPLACES the last one SILENTLY
       unless renotify is set, so while the first alert of a feed still sat in
       the phone's tray (or the desktop's notification centre) every later
       message of that feed changed it without a popup, sound or vibration */
    o.renotify = true
  }
  return o
}

/**
 * The target an alert carries in its `data`: the message id and its deep link
 * /m/<msg_id> (CLE-77882), locale-aware through `pathFor`. No id: the app root.
 * @param {{ msg_id?: string } | null | undefined} msg
 * @param {(p: string) => string} [pathFor] localePath
 * @returns {{ msgId: string, url: string }}
 */
export function notificationTarget(msg, pathFor = (p) => p) {
  const msgId = String((msg && msg.msg_id) || '').toLowerCase()
  const path = msgId ? '/m/' + encodeURIComponent(msgId) : '/'
  return { msgId, url: String(pathFor(path) || path) }
}

/**
 * Raise one browser alert. Desktop browsers take `new Notification()`; Android
 * Chrome THROWS on it ("Illegal constructor", bug A: the phone never showed an
 * alert and the error was swallowed) and only shows one through the service
 * worker's registration, so a throw falls back to that.
 *
 * CLE-77890: `env.onOpen(data)` runs when a desktop alert is clicked (after the
 * tab is brought forward); an Android alert's click is the worker's.
 *
 * @returns {Promise<boolean>} whether an alert was raised
 */
export async function showAlert(title, opts, env = {}) {
  const N = 'Notification' in env ? env.Notification : (typeof Notification === 'undefined' ? undefined : Notification)
  const sw = 'serviceWorker' in env
    ? env.serviceWorker
    : (typeof navigator !== 'undefined' && navigator.serviceWorker ? navigator.serviceWorker : undefined)
  if (typeof N === 'function') {
    try {
      const n = new N(title, opts)
      if (typeof env.onOpen === 'function') {
        n.onclick = (e) => {
          if (e && typeof e.preventDefault === 'function') e.preventDefault()
          try {
            if (typeof window !== 'undefined') window.focus()
          } catch { /* not allowed: the click still opens the message */ }
          if (typeof n.close === 'function') n.close()
          env.onOpen(opts && opts.data)
        }
      }
      return true
    } catch {
      /* Android Chrome: only the service worker may show one */
    }
  }
  try {
    const reg = sw && typeof sw.getRegistration === 'function' ? await sw.getRegistration() : null
    if (!reg || typeof reg.showNotification !== 'function') return false
    await reg.showNotification(title, opts)
    return true
  } catch {
    return false
  }
}

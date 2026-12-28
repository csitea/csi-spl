/**
 * "Connect my computer" (SPL-7851, Settings -> Keys): the ONE line a member
 * pastes on her own computer. POST /v1/me/box-install mints her a one-use
 * join token bound to a box id of her own; this builds the line that runs
 * the site's agent-install.sh with it. The token rides in the environment of
 * bash (never a URL, never argv of curl); agent-install.sh seats the box as
 * dedicated to her workspace, starts spool hub-run (and keeps it running
 * after a restart) and gives Claude Code the spool tools. The join-token panel
 * of Settings -> Agents shows the same line (SPL-9882).
 */

const TOKEN = /^spj1\.[a-z0-9][a-z0-9-]*\.[A-Za-z0-9_-]{43}$/
const BOX = /^[a-z0-9][a-z0-9-]{0,31}$/
/* https, or http only for localhost (the lde); no quote, space or shell char */
const BASE = /^(https:\/\/[A-Za-z0-9.-]+(:[0-9]+)?|http:\/\/(localhost|127\.0\.0\.1)(:[0-9]+)?)$/

/**
 * The line, or '' when any part is not what the hub and the site answer. A
 * token bound to no machine id (box '' or left out) makes a line with no
 * --box: the installer names the machine.
 */
export function myBoxLine({ origin, hub, token, box = '' }) {
  const site = String(origin || '').replace(/\/+$/, '')
  const h = String(hub || '').replace(/\/+$/, '')
  if (!BASE.test(site) || !BASE.test(h) || !TOKEN.test(String(token || '')) || (box && !BOX.test(String(box)))) return ''
  return `curl -fsSL ${site}/agent-install.sh | SPOOL_JOIN_TOKEN='${token}' bash -s -- --hub ${h}${box ? ` --box ${box}` : ''}`
}

/**
 * A blog post's section titles jump (HUM-10 csitea 35b60e15, SPL-6953): a
 * click, or Enter on a focused title, scrolls that title to the top of the
 * view and lights it up in colour for a moment. The look and the 3 mm gap
 * come from the scrum file template's click-to-top (spec 111 section 13).
 *
 * The titles are the h2..h4 of the post body, a v-html fragment built by
 * markdownToHtml, so they are made jumpable in the browser after mount:
 * tabindex="0" makes them keyboard-focusable and keeps them headings for a
 * screen reader. The scroll is scrollIntoView, so the title's CSS
 * scroll-margin-top (the sticky bar + 3 mm, blog.vue) sets where it stops.
 * Plain DOM, no dependency: blog.vue calls it, node tests import it.
 */

/** The post body's section titles. */
export const JUMP_TITLES = 'h2, h3, h4'
/** The class every jumpable title carries (pointer, hover colour). */
export const JUMP_CLASS = 'bpost__jump'
/** The class of the title just jumped to, for FLASH_MS. */
export const FLASH_CLASS = 'is-flash'
/** How long the colour stays after a jump. */
export const FLASH_MS = 1600

/** Make each title under `root` focusable and jumpable; returns how many. */
export function makeTitlesJumpable(root) {
  const titles = root ? [...root.querySelectorAll(JUMP_TITLES)] : []
  for (const h of titles) {
    h.classList.add(JUMP_CLASS)
    h.setAttribute('tabindex', '0')
  }
  return titles.length
}

/** Scroll `title` to the top and light it up; a second jump restarts the colour. */
export function jumpToTitle(title, timers = new WeakMap()) {
  title.scrollIntoView({ block: 'start' })
  clearTimeout(timers.get(title))
  title.classList.remove(FLASH_CLASS)
  void title.offsetWidth /* a reflow, so a jump while still lit restarts the fade */
  title.classList.add(FLASH_CLASS)
  timers.set(title, setTimeout(() => title.classList.remove(FLASH_CLASS), FLASH_MS))
}

/**
 * The post body's click and keydown handler: a click, or Enter, on a title
 * jumps to it; a link inside a title and a click that ends a text selection
 * do not (as in the template).
 */
export function titleJumpHandler(timers = new WeakMap()) {
  return (e) => {
    if (e.type === 'keydown' && e.key !== 'Enter') return
    const target = e.target
    if (!target?.closest || target.closest('a[href]')) return
    const title = target.closest(`.${JUMP_CLASS}`)
    if (!title) return
    const sel = typeof window === 'undefined' ? null : window.getSelection?.()
    if (e.type === 'click' && sel && !sel.isCollapsed) return
    if (e.type === 'keydown') e.preventDefault()
    jumpToTitle(title, timers)
  }
}

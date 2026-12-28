// SPL-9800 (owner HUM-10, t1 88cf7e74 msgs 0f227804, 2bde4c41): the calendar's
// day title in the open discussion's three colours. The reference is read from
// the discussion's own classes (main.css .topic-head__bar, .topic-heading__title,
// .mobile-back__glyph) on a probe in the same page, theme and width, so a check
// compares against the one home of those colours, never a copy of them. The probe
// has the page's own markup: Back is MobileBack.vue's button with its UiIcon in it,
// as main.css styles the icon through that button (SPL-9804).

/**
 * The open discussion's title colours on this page as it is.
 * @param {import('puppeteer-core').Page} p
 * @returns {Promise<{ barBg: string, titleBg: string, titleColor: string, glyphBg: string }>}
 */
export function bandRefs(p) {
  return p.evaluate(() => {
    const host = document.createElement('div')
    host.setAttribute('aria-hidden', 'true')
    host.style.cssText = 'position:fixed;left:-9999px;top:0;width:300px'
    host.innerHTML = '<div class="topic-head__bar"><button type="button" class="icon-btn mobile-back" tabindex="-1"><svg class="ui-icon mobile-back__glyph"></svg></button><strong class="topic-heading__title">x</strong></div>'
    document.body.appendChild(host)
    const cs = (s) => getComputedStyle(host.querySelector(s))
    const out = {
      barBg: cs('.topic-head__bar').backgroundColor,
      titleBg: cs('.topic-heading__title').backgroundColor,
      titleColor: cs('.topic-heading__title').color,
      glyphBg: cs('.mobile-back__glyph').backgroundColor,
    }
    host.remove()
    return out
  })
}

/** a colour that paints: not transparent */
export const painted = (c) => Boolean(c) && c !== 'transparent' && !/rgba\([^)]*,\s*0\)$/.test(c)

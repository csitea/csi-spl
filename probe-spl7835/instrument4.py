import sys
f = sys.argv[1]
s = open(f).read()
anchor = "    await p.evaluate(() => document.activeElement?.blur())\n"
assert s.count(anchor) == 1, 'anchor blur'
trace = r"""    await p.evaluate(() => {
      const t0 = performance.now(); window.__t0 = t0; window.__tr = []
      const d = (e) => e ? (e.getAttribute?.('data-test') || e.tagName || e.nodeName) + (e.closest?.('[data-id]') ? '@' + e.closest('[data-id]').getAttribute('data-id').slice(0, 8) : '') : null
      const st = () => (new Error().stack || '').split('\n').slice(2, 9).map((l) => l.trim().replace(/https?:\/\/[^/]+/, '')).join(' < ')
      const log = (o) => window.__tr.push({ ms: Math.round(performance.now() - window.__t0), ...o })
      for (const ty of ['focusin', 'focusout']) document.addEventListener(ty, (e) => log({ ev: ty, target: d(e.target), related: d(e.relatedTarget), active: d(document.activeElement), stack: st() }), true)
      for (const ty of ['mousedown', 'mouseup', 'click', 'pointerdown', 'pointerup']) document.addEventListener(ty, (e) => log({ ev: ty, target: d(e.target), xy: [e.clientX, e.clientY] }), true)
      document.addEventListener('scroll', (e) => log({ ev: 'scroll', target: d(e.target), sy: scrollY }), true)
      const of = HTMLElement.prototype.focus; HTMLElement.prototype.focus = function (...a) { log({ ev: 'focus()', target: d(this), connected: this.isConnected, stack: st() }); return of.apply(this, a) }
      const ob = HTMLElement.prototype.blur; HTMLElement.prototype.blur = function (...a) { log({ ev: 'blur()', target: d(this), stack: st() }); return ob.apply(this, a) }
      const want = (n) => n.nodeType === 1 && (n.matches('[data-test=ws-doc-text],[data-test=ws-doc-para],[data-test=qto-dot],.wsdoc__item') || n.querySelector('[data-test=ws-doc-text],[data-test=ws-doc-para]'))
      new MutationObserver((ms) => { for (const m of ms) { for (const n of m.removedNodes) if (want(n)) log({ ev: 'removed', node: d(n), active: d(document.activeElement) }); for (const n of m.addedNodes) if (want(n)) log({ ev: 'added', node: d(n), active: d(document.activeElement) }) } }).observe(document.body, { childList: true, subtree: true })
      const ofe = window.fetch; window.fetch = function (...a) { const u = String(a[0]?.url ?? a[0]); log({ ev: 'fetch', url: u.slice(0, 80) }); return ofe.apply(this, a).then((r) => { log({ ev: 'fetched', url: u.slice(0, 80) }); return r }) }
    })
"""
s = s.replace(anchor, trace + anchor)
a2 = "    if (text) await p.mouse.click(text.x, text.y)\n"
assert s.count(a2) == 1, 'anchor click'
s = s.replace(a2, "    await p.evaluate((pt) => { const q = document.querySelector('[data-test=ws-doc-para] [data-test=ws-doc-md] p'); const r = q?.getBoundingClientRect(); const h = document.elementFromPoint(pt?.x ?? 0, pt?.y ?? 0); window.__tr.push({ ms: Math.round(performance.now() - window.__t0), ev: 'CLICK-NEXT', pt, rect: r && [r.x, r.y, r.width, r.height].map(Math.round), hit: h && (h.getAttribute('data-test') || h.tagName), sy: scrollY, vv: [visualViewport.offsetTop, visualViewport.scale, innerWidth, innerHeight] }) }, text)\n" + a2)
a3 = "    const deskText = await readDrawn(p)\n"
assert s.count(a3) == 1, 'anchor read'
s = s.replace(a3, a3 + "    await new Promise((r) => setTimeout(r, 1500))\n    console.log('PROBE ' + JSON.stringify(deskText) + ' LATER ' + JSON.stringify(await readDrawn(p)))\n    for (const e of await p.evaluate(() => window.__tr)) console.log('TRACE ' + JSON.stringify(e))\n")
s = s.replace("  focus: document.activeElement?.getAttribute('data-test') ?? '',\n", "  focus: document.activeElement?.getAttribute('data-test') ?? '',\n  hasFocus: document.hasFocus(),\n", 1)
open(f, 'w').write(s)

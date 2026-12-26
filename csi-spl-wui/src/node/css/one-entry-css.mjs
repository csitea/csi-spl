// SPL-9682: a page applies one build's main stylesheet, never two.
//
// A lazy chunk imports the entry as "#entry" (Nuxt's entry import map), so its
// file name stays the same when only the entry changes, while its preload list
// names the entry's stylesheet by hash (Nuxt drops the entry's script from
// those lists, Vite adds the CSS past that filter). /_nuxt/** is immutable: a
// browser that kept the chunk from the build before a deploy put that build's
// entry.<hash>.css behind the new one, and the old rules won.
//
// Every document already links its own entry stylesheet, so Vite's preload
// helper skips another one. The helper is in the entry chunk, which is new
// after each deploy: the chunks browsers already hold are covered too.

const ANCHOR = 'if ((isCss ? preloadedHrefs.styles : preloadedHrefs.all).has(dep.href)) return;'
const SKIP = 'if (isCss) { const main = /\\/entry\\.[\\w-]+\\.css$/; if (main.test(dep.pathname) && [...preloadedHrefs.styles].some((h) => main.test(h))) return; }'

/**
 * Vite's preload helper with the skip added.
 * @param {string} code the source of vite/preload-helper.js
 */
export function skipSecondEntryCss(code) {
  if (code.split(ANCHOR).length !== 2) {
    throw new Error('one-entry-css (SPL-9682): Vite\'s preload helper changed; find the new place of the "already on the page" check')
  }
  return code.replace(ANCHOR, () => `${ANCHOR} ${SKIP}`)
}

/**
 * The client build's plugin; the build fails when the helper was never seen.
 * @returns {import('vite').Plugin}
 */
export function oneEntryCssPlugin() {
  let done = false
  return {
    name: 'spool:one-entry-css',
    apply: 'build',
    transform(code, id) {
      if (!id.includes('vite/preload-helper')) return null
      done = true
      return { code: skipSecondEntryCss(code), map: null }
    },
    generateBundle() {
      if (!done) throw new Error('one-entry-css (SPL-9682): the build has no vite/preload-helper to change')
    },
  }
}

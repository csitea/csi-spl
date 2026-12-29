// stable-chunk-names.ts - a script file's name changes only when its own
// content changes (SPL-9967, spec 027 stable-chunk-names.md).
//
// Without this a chunk names its imports by their content hash, so one edit
// renames every file above it. With Vite's build.chunkImportMap (experimental)
// a chunk names its imports and their stylesheets by a fixed key, and an
// import map gives each key its file. Vite writes that map to importmap.json;
// Nuxt 4.6 leaves it out of its pages, so it is merged here into the map Nuxt
// writes ("#entry"), which already needs the same browsers.
//
// Off again: NUXT_STABLE_CHUNK_NAMES=0 at build time.
import { addVitePlugin, defineNuxtModule } from '@nuxt/kit'

const MAP_RE = /(<script\b[^>]*\btype="importmap"[^>]*>)([\s\S]*?)(<\/script>)/g

/** The page with `imports` merged into its import map; a page without scripts has none and stays. */
export function mergeImportMap(html: string, imports: Record<string, string>): string {
  const maps = [...html.matchAll(MAP_RE)]
  if (!maps.length && !/<script\b[^>]*\btype="module"/.test(html)) return html
  const first = html.search(/<link\b[^>]*\brel="modulepreload"|<script\b[^>]*\btype="module"/)
  // browsers before Chrome 133 / Safari 18.4 take one map, and none after the first module
  if (maps.length !== 1 || (first >= 0 && first < maps[0]!.index)) throw new Error(`${maps.length} import maps, or a module before it`)
  const own = JSON.parse(maps[0]![2]!) as { imports: Record<string, string> }
  const body = JSON.stringify({ ...own, imports: { ...imports, ...own.imports } }).replace(/</g, '\\u003c')
  return html.replace(MAP_RE, (_m, open: string, _b, close: string) => open + body + close)
}

/** Nuxt builds with a relative base, and a browser reads "./_nuxt/x.js" in a map against the page's own path (/channel/_nuxt/x.js). */
export function fromBase(imports: Record<string, string>, base: string): Record<string, string> {
  const abs = (f: string) => (f.startsWith('./') ? base.replace(/\/*$/, '/') + f.slice(2) : f)
  return Object.fromEntries(Object.entries(imports).map(([key, file]) => [abs(key), abs(file)]))
}

/** Client build only: turn the option on, and hand over the map Vite wrote. */
export function stableChunkNamesPlugin(onMap: (imports: Record<string, string>) => void) {
  return {
    name: 'spool:stable-chunk-names',
    apply: 'build' as const,
    enforce: 'post' as const,
    configEnvironment: (name: string) => (name === 'client' ? { build: { chunkImportMap: true } } : undefined),
    applyToEnvironment: (env: { name: string }) => env.name === 'client',
    generateBundle(_opts: unknown, bundle: Record<string, { source?: string | Uint8Array }>) {
      const src = bundle['importmap.json']?.source
      if (!src) throw new Error('stable chunk names (SPL-9967): the build wrote no importmap.json')
      onMap(JSON.parse(typeof src === 'string' ? src : new TextDecoder().decode(src)).imports)
    },
  }
}

export default defineNuxtModule({
  meta: { name: 'spool:stable-chunk-names' },
  setup(_options, nuxt) {
    if (nuxt.options.dev || process.env.NUXT_STABLE_CHUNK_NAMES === '0') return
    let imports: Record<string, string> = {}
    addVitePlugin(() => stableChunkNamesPlugin((m) => { imports = fromBase(m, nuxt.options.app.baseURL) }) as never, { server: false })
    nuxt.hook('nitro:init', (nitro) => {
      const failed: string[] = []
      nitro.hooks.hook('prerender:generate', (route) => {
        if (!(route.fileName || '').endsWith('.html') || typeof route.contents !== 'string') return
        try { route.contents = mergeImportMap(route.contents, imports) } catch (e) { failed.push(`${route.route}: ${e}`) }
      })
      // a throw inside prerender:generate only drops that page: fail the generate here
      nitro.hooks.hook('prerender:done', () => {
        if (failed.length || !Object.keys(imports).length) throw new Error(`stable chunk names (SPL-9967): ${failed.join('\n') || 'no import map'}`)
      })
    })
  },
})

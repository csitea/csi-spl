<!-- Spec 111 T003: the public blog, ONE route (path /blog/:slug(.*)*) for /blog,
     /blog/page/<n> and /blog/<id> (and every /<lang>/ copy). Ported and adapted from a sibling
     project's blog (spec 047/049): list and post pages, prerendered so the
     HTML holds the post with JS off. The data is the build-time copy
     sync-blog.mjs writes to public/blog-md/ (index.json + one escaped
     fragment per post copy, made ONLY by markdownToHtml); this page parses
     no markdown. Public: no layout (the login layout probes the session), no
     API call, and nuxt.config strips the session probe and the config.json
     script from these documents. A locale without its copy shows the en text
     with lang="en". Chrome strings are translation keys (SPL-2417).
     The language menu (HUM-10 t1 35aea5bb) is a <details> of plain <a href>
     links: it works signed out and with JS off, a crawler follows it, and it
     lists exactly the hreflang locales (localeAlternates, public-seo.mjs).
     At <= 820 px its button shows the locale code, not the name, so the bar's
     "SPOOL-HUB" stays on one line at 390 px (t1 ff3953c1).
     A blog-only locale (cnf env.blog.extra_locales, owner poll 6bace52f B:
     German) has its own record, blog-<code> for the /<code>/blog/ pages (nuxt.config):
     the posts in that language, the chrome in the i18n locale.
     HUM-10 t1 4d6bc718 (SPL-3871): with JS the menu becomes the app's own
     LanguageSwitcher (flags, search, keyboard) over the same list and hrefs,
     loaded after mount so the blog's first download does not grow; the
     prerendered document (JS off, a crawler) keeps the <details> links. -->
<template>
  <div class="blog-page" data-test="blog-page">
    <!-- spec 111 section 12: the theme's pulsating colour field, behind the page -->
    <LazyPulseField />
    <header class="blog-bar" data-test="blog-bar">
      <NuxtLink :to="localePath('/login')" class="blog-bar__home" data-test="blog-bar-home">
        <img src="/logo.webp" alt="" width="28" height="28" decoding="async">
        <span class="blog-bar__name">spool-hub</span>
        <span class="blog-bar__sep" aria-hidden="true">/</span>
        <span class="blog-bar__blog">{{ t('auth.login.links.blog') }}</span>
      </NuxtLink>
      <div class="blog-bar__end">
        <component :is="switcher" v-if="switcher" :choices="langMenu" :current="lang" class="blog-lang-switcher" />
        <details v-else ref="langMenuEl" class="blog-lang" data-test="blog-lang">
          <summary class="blog-lang__button" :title="t('nav.lang_label')" data-test="blog-lang-button">
            <span class="visually-hidden">{{ t('nav.lang_label') }}: </span>
            <span class="blog-lang__current">{{ localeName(lang) }}</span>
            <span class="blog-lang__code" aria-hidden="true">{{ lang }}</span>
            <span class="blog-lang__chevron" aria-hidden="true">&#9662;</span>
          </summary>
          <ul class="blog-lang__list" :aria-label="t('nav.lang_label')" data-test="blog-lang-list">
            <li v-for="l in langMenu" :key="l.code">
              <a
                :href="l.href"
                :hreflang="l.code"
                :lang="l.code"
                class="blog-lang__item"
                :aria-current="l.code === lang ? 'page' : undefined"
                :data-code="l.code"
                data-test="blog-lang-item"
                @click="persist(l.code)"
              >{{ localeName(l.code) }}</a>
            </li>
          </ul>
        </details>
        <!-- HUM-10 t1 6b15f850 (SPL-6861): the app's own theme picker, signed
             out or in, loaded after mount like the switcher (first download) -->
        <component :is="themePicker" v-if="themePicker" align="end" class="blog-theme" />
        <NuxtLink :to="localePath('/login')" class="blog-bar__signin" data-test="blog-bar-signin">{{ t('nav.login') }}</NuxtLink>
      </div>
    </header>

    <main class="blog-main" :lang="blogOnly || undefined">
      <article v-if="view.kind === 'post' && post" class="bpost" :lang="post.fallback ? 'en' : undefined" data-test="blog-post">
        <nav class="bpost__crumb" :aria-label="t('blog.breadcrumb')">
          <NuxtLink :to="blogPath('/blog')" data-test="blog-post-crumb">{{ t('auth.login.links.blog') }}</NuxtLink>
          <span aria-hidden="true"> / </span>
          <span>{{ post.entry.title }}</span>
        </nav>
        <header class="bpost__head">
          <h1 class="bpost__title" data-test="blog-post-title">{{ post.entry.title }}</h1>
          <BlogShareRow test-id-suffix="top" :share-title="shareTitle" :share-page-url="sharePageUrl" :share-summary="shareSummary" :share-text="shareText" :share-long="shareLong" />
          <p class="bpost__meta" data-test="blog-post-meta">
            <time :datetime="post.entry.published || post.entry.date">{{ post.entry.date }}</time>
            <span class="bpost__type" :data-type="post.entry.type">{{ typeLabel(post.entry.type) }}</span>
            <span class="bpost__author">{{ post.entry.author }}</span>
          </p>
          <p v-if="post.fallback" class="bpost__pending" data-test="blog-post-pending">{{ t('blog.pending') }}</p>
        </header>
        <!-- HUM-10 csitea 779aef41 (SPL-7028): every picture is a button
             that opens the viewer (BlogLightbox) at the picture's own size -->
        <button
          v-if="post.entry.image"
          type="button"
          class="bpost__zoom"
          aria-haspopup="dialog"
          data-test="blog-post-cover-open"
          @click="openPicture(0, $event)"
        >
          <img
            class="bpost__cover"
            :src="`/blog/img/${post.entry.image}`"
            :alt="post.entry.image_alt || ''"
            data-test="blog-post-cover"
          >
          <span class="sr-only">{{ t('blog.picture_open') }}</span>
        </button>
        <!-- the one v-html sink: a fragment escaped and allow-listed at build
             time (sync-blog.mjs, markdownToHtml) and refused there and in
             render-wui-firebase-json.sh when it holds a script or handler -->
        <!-- SPL-6953: a click or Enter on a section title jumps it to the top, lit (blog-heading-jump.mjs) -->
        <!-- eslint-disable-next-line vue/no-v-html -- SAFE: SPL-1053, built by markdownToHtml, hostile copy refused at build -->
        <div ref="bodyEl" class="bpost__body" data-test="blog-post-body" @click="onTitleJump" @keydown="onTitleJump" v-html="post.html" />
        <!-- the gallery (SPL-3787): pictures the frontmatter names, served
             from the site's own blog/img copy (CSP img-src 'self') -->
        <div v-if="post.entry.gallery?.length" class="bpost__gallery" data-test="blog-post-gallery">
          <figure v-for="(g, i) in post.entry.gallery" :key="g.image" class="bpost__figure">
            <button type="button" class="bpost__zoom" aria-haspopup="dialog" data-test="blog-post-gallery-open" @click="openPicture(i + (post.entry.image ? 1 : 0), $event)">
              <img :src="`/blog/img/${g.image}`" :alt="g.alt" loading="lazy" decoding="async" data-test="blog-post-gallery-img">
              <span class="sr-only">{{ t('blog.picture_open') }}</span>
            </button>
          </figure>
        </div>
        <BlogLightbox v-if="lightboxAt !== null" :pictures="pictures" :start="lightboxAt" @close="closePicture" />
        <BlogShareRow test-id-suffix="end" :share-title="shareTitle" :share-page-url="sharePageUrl" :share-summary="shareSummary" :share-text="shareText" :share-long="shareLong" />
        <nav class="bpost__pager" :aria-label="t('blog.more_posts')">
          <NuxtLink v-if="post.newer" :to="blogPath(`/blog/${post.newer.id}`)" rel="prev" data-test="blog-post-newer">&larr; {{ post.newer.title }}</NuxtLink>
          <NuxtLink :to="blogPath('/blog')" class="bpost__all" data-test="blog-post-back">{{ t('blog.all_posts') }}</NuxtLink>
          <NuxtLink v-if="post.older" :to="blogPath(`/blog/${post.older.id}`)" rel="next" data-test="blog-post-older">{{ post.older.title }} &rarr;</NuxtLink>
        </nav>
      </article>

      <section v-else-if="view.kind === 'list' && list" class="blog" data-test="blog-list-page">
        <header class="blog__head">
          <h1 class="blog__title" data-test="blog-title">{{ t('auth.login.links.blog') }}</h1>
          <p class="blog__lede">{{ t('blog.lede') }}</p>
        </header>
        <div v-if="list.total" class="blog__chips" role="group" :aria-label="t('blog.post_type')">
          <button
            v-for="c in TYPE_CHIPS"
            :key="c"
            type="button"
            class="blog__chip"
            :aria-pressed="typeFilter === c"
            :data-test="`blog-chip-${c}`"
            @click="typeFilter = c"
          >{{ typeLabel(c) }}</button>
        </div>
        <p v-if="!list.total" class="blog__empty" data-test="blog-empty">{{ t('blog.empty') }}</p>
        <ul v-else class="blog__list" data-test="blog-list">
          <li v-for="p in shown" :key="p.entry.id" class="blog__item" :lang="p.fallback ? 'en' : undefined" data-test="blog-item">
            <NuxtLink :to="blogPath(`/blog/${p.entry.id}`)" class="blog__card" data-test="blog-item-link">
              <h2 class="blog__card-title">{{ p.entry.title }}</h2>
              <p class="blog__card-meta">
                <time :datetime="p.entry.published || p.entry.date">{{ p.entry.date }}</time>
                <span class="bpost__type" :data-type="p.entry.type">{{ typeLabel(p.entry.type) }}</span>
              </p>
              <p class="blog__card-summary">{{ p.entry.summary }}</p>
            </NuxtLink>
          </li>
        </ul>
        <nav v-if="list.pages > 1" class="blog__pager" :aria-label="t('blog.pages')" data-test="blog-pager">
          <NuxtLink v-if="list.page > 1" :to="blogPath(pagePath(list.page - 1))" rel="prev" data-test="blog-page-newer">&larr; {{ t('blog.newer') }}</NuxtLink>
          <span>{{ t('blog.page_of', { page: list.page, pages: list.pages }) }}</span>
          <NuxtLink v-if="list.page < list.pages" :to="blogPath(pagePath(list.page + 1))" rel="next" data-test="blog-page-older">{{ t('blog.older') }} &rarr;</NuxtLink>
        </nav>
      </section>

      <section v-else class="blog" data-test="blog-not-found">
        <h1 class="blog__title">{{ t('blog.not_found') }}</h1>
        <p>{{ t('blog.no_such_post') }} <NuxtLink :to="blogPath('/blog')">{{ t('blog.all_posts') }}</NuxtLink></p>
      </section>
    </main>
  </div>
</template>

<script setup lang="ts">
import { computed, defineAsyncComponent, nextTick, onBeforeUnmount, onMounted, ref, shallowRef, watch, type Component } from 'vue'
import { LOCALE_LS_KEY } from '~/composables/useLocaleSwitch'
import { DOC_READ_TIMEOUT_MS } from '~/utils/fetch-timeouts.mjs'
import { SITE_IMAGE, SITE_NAME, jsonLd, localeAlternates, localeLinks, localizedPath, seoIndexOn, socialMeta } from '~/utils/public-seo.mjs'
import BlogShareRow from '~/components/BlogShareRow.vue'
import { makeTitlesJumpable, titleJumpHandler } from '~/utils/blog-heading-jump.mjs'
import { postPictures } from '~/utils/blog-pictures.mjs'

/* one record for all three paths (spec 111 3.1): nuxt.config sets its path
   to /blog/:slug(.*)* (blogDocumentsModule); a "..." file name would put
   "..." in a chunk name, which a ".."-refusing server loops on (docs.vue) */
definePageMeta({ layout: false })

interface BlogEntry {
  id: string
  type: string
  title: string
  summary: string
  /* the share row's teaser (spec 090 T043); the row falls back to summary */
  share_text?: string
  /* the long share text: hook, emoji-led points, call to read (spec 090 section 23) */
  share_long?: string
  date: string
  published?: string
  author: string
  tags?: string[]
  image?: string
  image_alt?: string
  gallery?: { image: string, alt: string }[]
}
interface Copy { entry: BlogEntry, fallback: boolean }

const PAGE_SIZE = 20
const TYPE_CHIPS = ['all', 'digest', 'news', 'event'] as const
const ID_RE = /^\d{4}-\d{2}-\d{2}-[a-z0-9]+(?:-[a-z0-9]+)*$/

const route = useRoute()
const localePath = useLocalePath()
const { locale, locales, t, te } = useI18n({ useScope: 'global' })
const pub = useRuntimeConfig().public
const siteUrl = String(pub.siteUrl || '').replace(/\/+$/, '')
const defaultLocale = String(pub.defaultLocale || 'en')
const uiCodes = computed(() => (locales.value as Array<{ code: string }>).map((l) => l.code))
/* the blog-only locale of this record (blog-de -> de), '' on the i18n ones */
const blogOnly = computed(() => /^blog-([a-z]{2,3})$/.exec(String(route.name || ''))?.[1] || '')
/* the posts' language: the blog-only one, else the i18n locale */
const lang = computed(() => blogOnly.value || String(locale.value))
const blogPath = (p: string) => (blogOnly.value ? `/${blogOnly.value}${p}` : localePath(p))

/** /blog -> list 1, /blog/page/<n> -> list n, /blog/<id> -> post, else none. */
const view = computed(() => {
  const raw = route.params.slug
  const seg = (Array.isArray(raw) ? raw : [raw]).filter((s): s is string => typeof s === 'string' && s !== '')
  if (seg.length === 0) return { kind: 'list' as const, page: 1, id: '' }
  if (seg.length === 2 && seg[0] === 'page' && /^[1-9]\d{0,4}$/.test(seg[1])) return { kind: 'list' as const, page: Number(seg[1]), id: '' }
  if (seg.length === 1 && ID_RE.test(seg[0])) return { kind: 'post' as const, page: 0, id: seg[0] }
  return { kind: 'none' as const, page: 0, id: '' }
})
const pagePath = (n: number) => (n <= 1 ? '/blog' : `/blog/page/${n}`)

/** A file of the build-time copy: read from disk while prerendering, fetched in the browser. */
async function readBlog(name: string): Promise<string | null> {
  if (import.meta.server) {
    const { readFile } = await import('node:fs/promises')
    const { join } = await import('node:path')
    try { return await readFile(join(process.cwd(), 'src/public/blog-md', name), 'utf8') } catch { return null }
  }
  try {
    const r = await fetch(`/blog-md/${name}`, { cache: 'no-cache', signal: AbortSignal.timeout(DOC_READ_TIMEOUT_MS) })
    return r.ok ? await r.text() : null
  } catch { return null }
}

/** The list in this locale: every en post, as this locale's copy where it has one. */
function copiesFor(index: { locales?: Record<string, BlogEntry[]> } | null, lang: string): Copy[] {
  const en = index?.locales?.en || []
  const own = new Map((index?.locales?.[lang] || []).map((e) => [e.id, e]))
  return en.map((e) => (own.has(e.id) ? { entry: own.get(e.id)!, fallback: false } : { entry: e, fallback: lang !== 'en' }))
}

const { data } = await useAsyncData(
  () => `blog:${lang.value}:${route.path}`,
  async () => {
    const v = view.value
    if (v.kind === 'none') return null
    const text = await readBlog('index.json')
    let index = null
    try { index = text ? JSON.parse(text) : null } catch { index = null }
    const all = copiesFor(index, lang.value)
    const extra: string[] = Array.isArray(index?.blog_only) ? index.blog_only : []
    if (v.kind === 'list') {
      const pages = Math.max(1, Math.ceil(all.length / PAGE_SIZE))
      if (v.page > pages) return null
      return { extra, list: { page: v.page, pages, total: all.length, items: all.slice((v.page - 1) * PAGE_SIZE, v.page * PAGE_SIZE) } }
    }
    const i = all.findIndex((c) => c.entry.id === v.id)
    if (i < 0) return null
    const c = all[i]
    const html = await readBlog(`${c.fallback ? 'en' : lang.value}/${v.id}.html`)
    if (html === null) return null
    const brief = (x?: Copy) => (x ? { id: x.entry.id, title: x.entry.title } : null)
    /* spec 116 T7: hreflang only for the locales that have this post */
    const langs = Object.keys(index?.locales || {}).filter((l) => l === 'en' || (index.locales[l] || []).some((e: BlogEntry) => e.id === v.id))
    return { extra, post: { ...c, html, langs, newer: brief(all[i - 1]), older: brief(all[i + 1]) } }
  },
  { watch: [locale, lang] },
)

const post = computed(() => data.value?.post || null)
const list = computed(() => data.value?.list || null)
const typeFilter = ref<(typeof TYPE_CHIPS)[number]>('all')
/* a post type's label; a type with no key (a new one in the data) shows as is */
const typeLabel = (type: string) => (te(`blog.type.${type}`) ? t(`blog.type.${type}`) : type)
const shown = computed(() => (list.value?.items || []).filter((p) => typeFilter.value === 'all' || p.entry.type === typeFilter.value))

/* the picture viewer (SPL-7028): a chunk of its own, fetched on the first
   click, so the blog's first download does not grow. The cover, then the
   gallery, in page order; the focus goes back to the picture on close. */
const BlogLightbox = defineAsyncComponent(() => import('~/components/BlogLightbox.vue'))
const pictures = computed(() => postPictures(post.value?.entry))
const lightboxAt = ref<number | null>(null)
let opener: HTMLElement | null = null
function openPicture(i: number, e: Event) {
  opener = e.currentTarget as HTMLElement | null
  lightboxAt.value = i
}
function closePicture() {
  lightboxAt.value = null
  const el = opener
  opener = null
  nextTick(() => el?.focus())
}

/* canonical + hreflang on the apex (NUXT_PUBLIC_SITE_URL), never the request host */
function unprefixed(path: string): string {
  const codes = [...uiCodes.value, blogOnly.value]
  const m = /^\/([a-z]{2,3})(\/.*|$)/.exec(path)
  return m && codes.includes(m[1]) ? (m[2] || '/') : path
}
const absolute = (path: string) => `${siteUrl}${path}`

/* Share row (HUM-10 t1 c15a822c): Copy link first, then plain share URLs.
   Substack has no share URL: it copies the link and opens Notes.
   Web Share, when the browser has it, is last and does not replace the row. */
const canNativeShare = ref(false)
const sharePageUrl = computed(() => {
  const p = post.value
  if (!p) return ''
  const code = p.fallback ? defaultLocale : lang.value
  return absolute(localizedPath(code, `/blog/${p.entry.id}`, defaultLocale))
})
const shareTitle = computed(() => post.value?.entry.title || '')
const shareSummary = computed(() => post.value?.entry.summary || '')
const shareText = computed(() => post.value?.entry.share_text || '')
const shareLong = computed(() => post.value?.entry.share_long || '')
const indexOn = seoIndexOn(pub.seoIndex)

/* the page's path in no locale, and the locales it really has: a post only
   those with its copy (spec 116 T7), a list page all of them. ONE pair for
   the hreflang alternates and the language menu. */
const seoBase = computed(() => unprefixed(route.path).replace(/\/+$/, '') || '/blog')
const pageLangs = computed(() => post.value ? post.value.langs : [...uiCodes.value, ...(data.value?.extra || [])])
const langMenu = computed(() => localeAlternates({ siteUrl: '', base: seoBase.value, langs: pageLangs.value, defaultLocale }))
/* the app's switcher, a chunk of its own fetched after mount (SPL-3871) */
const switcher = shallowRef<Component | null>(null)
/* the app's theme picker (ThemeToggle.vue), a chunk of its own after mount
   too (SPL-6861): a visitor's pick stays in localStorage, a signed-in pick
   goes to the account as everywhere else */
const themePicker = shallowRef<Component | null>(null)
/* a blog-only locale has no i18n entry: its own name for itself (de -> Deutsch) */
function nativeName(code: string): string {
  try {
    const n = new Intl.DisplayNames([code], { type: 'language' }).of(code) || code
    return n.charAt(0).toLocaleUpperCase(code) + n.slice(1)
  } catch { return code }
}
const localeName = (code: string) => (locales.value as Array<{ code: string, name?: string }>).find((l) => l.code === code)?.name || nativeName(code)

/* A pick is a full page load of the link (it works with JS off too); with JS
   the localStorage mirror is written here and the i18n_redirected cookie by
   plugins/locale-cookie.client.ts once the new locale's page runs. */
function persist(code: string) {
  if (!uiCodes.value.includes(code)) return /* a blog-only locale is no UI locale */
  try { localStorage.setItem(LOCALE_LS_KEY, code) } catch { /* private mode: the cookie still works */ }
}
/* with JS, a click outside or Escape closes the menu */
const langMenuEl = ref<HTMLDetailsElement | null>(null)
function closeLangMenu(e: Event) {
  const el = langMenuEl.value
  if (!el?.open) return
  if (e instanceof KeyboardEvent ? e.key === 'Escape' : !el.contains(e.target as Node)) el.open = false
}
/* SPL-6953: the post body's titles jump to the top, lit, on a click or Enter;
   made focusable after mount and on each new post (a client-side move) */
const bodyEl = ref<HTMLElement | null>(null)
const onTitleJump = titleJumpHandler()
watch(() => post.value?.html, () => nextTick(() => makeTitlesJumpable(bodyEl.value)))
onMounted(() => {
  makeTitlesJumpable(bodyEl.value)
  canNativeShare.value = typeof navigator.share === 'function'
  import('~/components/LanguageSwitcher.vue').then((m) => { switcher.value = m.default }, () => { /* the links stay */ })
  import('~/components/ThemeToggle.vue').then((m) => { themePicker.value = m.default }, () => { /* no picker; the stored theme still applies */ })
  document.addEventListener('click', closeLangMenu)
  document.addEventListener('keydown', closeLangMenu)
})
onBeforeUnmount(() => {
  document.removeEventListener('click', closeLangMenu)
  document.removeEventListener('keydown', closeLangMenu)
})

useHead(() => {
  const base = seoBase.value
  const p = post.value
  const title = p ? p.entry.title : view.value.kind === 'list' ? t('auth.login.links.blog') : t('blog.not_found')
  const description = p ? p.entry.summary : t('blog.description')
  if (view.value.kind === 'none') return { title, meta: [{ name: 'robots', content: 'noindex, nofollow' }, { name: 'description', content: description }] }
  /* spec 116 T7: a copy the locale lacks (the en text) canonicalises to the default one */
  const link = localeLinks({ siteUrl, base, canonicalCode: p?.fallback ? defaultLocale : lang.value, langs: pageLangs.value, defaultLocale })
  const url = link[0].href
  const image = p?.entry.image ? absolute(`/blog/img/${p.entry.image.replace(/\.(webp|jpg)$/, '-og.$1')}`) : absolute(SITE_IMAGE)
  const meta: Array<{ property: string, content: string } | { name: string, content: string }> = [
    /* spec 111 3.1 + 116 T7: the blog is indexable on an indexable build only (the app default is noindex) */
    { name: 'robots', content: indexOn ? 'index, follow' : 'noindex, nofollow' },
    { name: 'description', content: description },
    ...socialMeta({ title, description, url, image, type: p ? 'article' : 'website' }),
  ]
  if (p?.entry.published) meta.push({ property: 'article:published_time', content: p.entry.published })
  const script = p
    ? [{
        type: 'application/ld+json' as const,
        key: 'ld-post',
        innerHTML: jsonLd({
          '@context': 'https://schema.org',
          '@type': 'BlogPosting',
          headline: p.entry.title,
          description,
          datePublished: p.entry.published || p.entry.date,
          inLanguage: p.fallback ? 'en' : lang.value,
          author: { '@type': 'Person', name: p.entry.author },
          publisher: { '@type': 'Organization', '@id': `${siteUrl}/#organization`, name: SITE_NAME, logo: absolute('/logo.webp') },
          image,
          mainEntityOfPage: url,
          ...(p.entry.tags?.length ? { keywords: p.entry.tags.join(', ') } : {}),
        }),
      }]
    : []
  return { title, meta, link, script }
})
</script>

<style scoped>
.blog-page {
  height: 100%;
  overflow-x: clip;
  overflow-y: auto;
  background: var(--color-bg);
  color: var(--color-fg);
  /* spec 111 section 12: its own stacking context, so the pulse field
     (z-index -1) draws over this background and under the content */
  position: relative;
  isolation: isolate;
}
.blog-bar {
  position: sticky;
  top: 0;
  z-index: 2;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  min-height: var(--top-bar-h);
  padding: 4px 16px;
  background: var(--color-sidebar);
  border-bottom: 1px solid var(--color-border);
}
.blog-bar__home { display: inline-flex; flex: 0 0 auto; align-items: center; gap: 8px; min-width: 0; color: var(--color-fg); font-weight: 700; }
.blog-bar__home img { display: block; width: 28px; height: 28px; border-radius: var(--radius-sm); }
.blog-bar__name { color: var(--color-accent); letter-spacing: 0.08em; text-transform: uppercase; font-size: 0.9375rem; white-space: nowrap; }
.blog-bar__sep { color: var(--color-muted); }
.blog-bar__signin { display: inline-flex; align-items: center; min-height: var(--tap, 44px); font-weight: 600; }
.blog-bar__end { display: flex; align-items: center; justify-content: flex-end; gap: 12px; flex: 0 1 auto; min-width: 0; }
.blog-bar__signin { flex: 0 0 auto; }
.blog-theme { flex: 0 0 auto; }
/* SPL-3871: the app's switcher gives up width on a phone, never the bar's
   name (as in the sign-in frame, login.vue): a long name scrolls in its field */
.blog-bar__end :deep(.lang-switcher) { flex: 0 1 auto; min-width: 0; }
/* the Headless UI root takes no scoped style of the switcher: let it shrink */
.blog-bar__end :deep(.lang-switcher__combobox) { min-width: 0; max-width: 100%; }
.blog-lang { position: relative; }
.blog-lang__button {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  min-height: var(--tap, 44px);
  padding: 0 4px;
  color: var(--color-fg);
  cursor: pointer;
  list-style: none;
  user-select: none;
}
.blog-lang__button::-webkit-details-marker { display: none; }
.blog-lang__chevron { color: var(--color-muted); font-size: 0.8em; }
.blog-lang__code { display: none; text-transform: uppercase; }
.blog-lang__list {
  position: absolute;
  inset-inline-end: 0;
  top: 100%;
  z-index: 3;
  min-width: 180px;
  max-height: min(70vh, 520px);
  overflow-y: auto;
  margin: 0;
  padding: 4px 0;
  list-style: none;
  background: var(--color-surface);
  border: 1px solid var(--color-border);
  border-radius: var(--radius-md);
  box-shadow: 0 6px 20px rgba(0, 0, 0, 0.25);
}
.blog-lang__item { display: block; padding: 8px 14px; color: var(--color-fg); white-space: nowrap; }
.blog-lang__item:hover { background: var(--color-surface-hover); }
.blog-lang__item[aria-current="page"] { font-weight: 700; color: var(--color-accent); }
.visually-hidden {
  position: absolute;
  width: 1px;
  height: 1px;
  padding: 0;
  margin: -1px;
  overflow: hidden;
  clip: rect(0, 0, 0, 0);
  white-space: nowrap;
  border: 0;
}
.blog-main { max-width: 720px; margin: 0 auto; padding: 24px 16px 48px; }
.blog, .bpost { display: grid; gap: 16px; min-width: 0; }
.blog__title, .bpost__title { margin: 0; font-size: 1.85rem; font-weight: 700; line-height: 1.2; overflow-wrap: anywhere; }
.blog__lede { margin: 0.35rem 0 0; color: var(--color-muted); }
.blog__chips { display: flex; flex-wrap: wrap; gap: 8px; }
.blog__chip {
  min-height: 32px;
  padding: 0 12px;
  border: 1px solid var(--color-border);
  background: var(--color-surface);
  color: var(--color-fg);
  cursor: pointer;
  text-transform: capitalize;
}
.blog__chip[aria-pressed="true"] { background: var(--color-accent); border-color: var(--color-accent); color: var(--color-on-accent); }
.blog__empty { margin: 0; color: var(--color-muted); }
.blog__list { list-style: none; margin: 0; padding: 0; display: grid; gap: 12px; }
.blog__card {
  display: grid;
  gap: 6px;
  padding: 16px 18px;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-md);
  background: var(--color-surface);
  color: inherit;
}
.blog__card:hover { background: var(--color-surface-hover); }
.blog__card-title { margin: 0; font-size: 1.2rem; font-weight: 700; color: var(--color-fg); overflow-wrap: anywhere; }
.blog__card-meta, .bpost__meta { display: flex; flex-wrap: wrap; align-items: center; gap: 10px; margin: 0; font-size: 0.85rem; color: var(--color-muted); }
.blog__card-summary { margin: 0; color: var(--color-fg); overflow-wrap: anywhere; }
.bpost__type { padding: 1px 8px; border: 1px solid var(--color-border); border-radius: var(--radius-pill); text-transform: capitalize; }
.blog__pager, .bpost__pager { display: flex; flex-wrap: wrap; justify-content: space-between; align-items: center; gap: 12px; }
.bpost__crumb { font-size: 0.9rem; color: var(--color-muted); overflow-wrap: anywhere; }
.bpost__crumb a { color: inherit; }
.bpost__head { display: grid; gap: 8px; }
.bpost__pending { margin: 0; font-size: 0.85rem; color: var(--color-muted); }
/* SPL-7028 (HUM-10 msgs 9cd971f5 + 258a1259): the cover never crops, whatever
   its shape: its natural aspect, at most the column wide and 70% of the screen
   tall, centred. A click opens the viewer at the picture's own size. */
.bpost__zoom { display: block; width: 100%; padding: 0; border: 0; border-radius: var(--radius-md); background: none; color: inherit; font: inherit; cursor: zoom-in; }
.bpost__zoom:focus-visible { outline: var(--focus-ring-w) solid var(--focus-ring); outline-offset: var(--focus-offset); }
.bpost__cover { display: block; width: auto; max-width: 100%; height: auto; max-height: 70vh; margin: 0 auto; object-fit: contain; border-radius: var(--radius-md); }
.bpost__body { min-width: 0; line-height: 1.6; overflow-wrap: anywhere; }
.bpost__body :deep(img) { max-width: 100%; }
/* SPL-9796: a number or a word in a cell stays whole (the body's `anywhere`
   is for a long web address in the text); a table wider than the screen
   scrolls in its own box, the page never sideways (min-width: 0 above: a grid
   item is else as wide as its widest table) */
.bpost__body :deep(table) { display: block; max-width: 100%; overflow-x: auto; overflow-wrap: normal; }
.bpost__gallery { display: grid; grid-template-columns: repeat(auto-fit, minmax(16rem, 1fr)); gap: 0.75rem; margin: 1.5rem 0; }
.bpost__figure { margin: 0; }
.bpost__figure img { display: block; width: 100%; height: auto; border-radius: var(--radius-md); }
.bpost__body :deep(pre) { white-space: pre-wrap; overflow-wrap: anywhere; }
/* SPL-6953, the scrum template's click-to-top: a title stops 3 mm under the
   sticky bar, shows the template's colour on hover and keeps it a moment
   after a jump; warn-tinted so it reads in every theme */
.bpost__body :deep(.bpost__jump) {
  --jump-bg: color-mix(in srgb, var(--color-warn) 28%, transparent);
  scroll-margin-top: calc(var(--top-bar-h) + 3mm);
  margin-inline: -6px;
  padding-inline: 6px;
  border-radius: var(--radius-sm);
  cursor: pointer;
  transition: background-color 0.6s ease-out;
}
.bpost__body :deep(.bpost__jump:hover),
.bpost__body :deep(.bpost__jump.is-flash) { background: var(--jump-bg); transition: none; }
.bpost__pager { padding-top: 16px; border-top: 1px solid var(--color-border); }
.bpost__all { font-weight: 600; }

.bpost__share { display: flex; flex-wrap: wrap; align-items: center; gap: 4px; max-width: 100%; min-width: 0; }
.bpost__share-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  flex: 0 1 32px;
  width: 32px;
  min-width: 28px;
  max-width: 32px;
  height: 32px;
  padding: 0;
  border: 0;
  border-radius: var(--radius-md);
  background: transparent;
  color: var(--color-muted);
  font: inherit;
  line-height: 1;
  text-decoration: none;
  cursor: pointer;
}
.bpost__share-btn:hover,
.bpost__share-btn:focus-visible { background: var(--color-surface-hover); color: var(--color-fg); }
.bpost__share-btn.is-copied { color: var(--color-fg); }
.bpost__share-icon { width: 16px; height: 16px; flex: none; fill: none; stroke: currentColor; stroke-width: 2; stroke-linecap: round; stroke-linejoin: round; }
.bpost__share-icon.is-fill { fill: currentColor; stroke: none; }
@media (max-width: 820px) {
  /* the name stays for a screen reader (the code is aria-hidden) */
  .blog-lang__current { position: absolute; width: 1px; height: 1px; overflow: hidden; clip: rect(0, 0, 0, 0); white-space: nowrap; }
  .blog-lang__code { display: inline; }
}
@media (max-width: 480px) {
  /* SPL-3871: a 390 px bar holds the name and the switcher, not also the
     crumb (the post's crumb and the list's title say Blog) or "Sign in" (the
     logo and name are the link to /login; fi's "Kirjaudu sisään" left the
     switcher 34 px) */
  .blog-bar__sep, .blog-bar__blog, .blog-bar__signin { display: none; }
  .blog-bar, .blog-bar__end { gap: 8px; }
  .blog-bar { padding-inline: 10px; }
  /* SPL-6861: the theme picker (44 px) shares the end with the switcher; a
     tighter end keeps "Български" whole in the field at 390 px */
  .blog-bar__end { gap: 4px; }
  /* the switcher's phone row look (its `fill` variant, UserMenu): the box is
     one tap target, the ▾ drawn inside it, so the name keeps the room */
  .blog-bar__end :deep(.lang-switcher__control) { position: relative; }
  .blog-bar__end :deep(.lang-switcher__input),
  .blog-bar__end :deep(.lang-switcher__sizer) { padding-inline-end: 26px; }
  .blog-bar__end :deep(.lang-switcher__button) { position: absolute; inset: 0; justify-content: flex-end; padding: 0 10px; border-inline-start: 0; background: transparent; }
}
@media (max-width: 600px) {
  .blog-main { padding: 16px 12px 32px; }
  .blog__title, .bpost__title { font-size: 1.5rem; }
}
</style>

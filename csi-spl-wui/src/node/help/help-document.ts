/**
 * The help article as part of the prerendered document (SPL-10421, spec 116):
 * layouts/default.vue draws the app client-only, so without this /help/<page>
 * is an empty frame to a reader with no JavaScript. nuxt.config
 * (helpArticlesModule) writes it BESIDE the app's root, so hydration never
 * meets it; pages/help/[[page]].vue takes it away in the frame that draws its
 * own article. Same markdown, renderer and sanitiser as the page; the box
 * sits where the page's own list and article will stand.
 */
import { fillHelpHosts, helpHref, helpRepoBase, hostOf, rewriteHelpLinks } from '../../utils/help'
import { markdownToHtml } from '../../utils/markdown.mjs'

type Labels = { index: string, nav_label: string }
type Site = { apiBase: string, siteUrl: string, repoWebUrl: string, repoHelpPath: string }
type HelpPage = { slug: string, title: string }

const esc = (s: string) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/"/g, '&quot;')

/* one style element, no style attribute: the Hosting render hashes it for the
   CSP. Sizes: pages/help/[[page]].vue (the panes), MarkdownBlock.vue (the text). */
const CSS = `
#help-static{position:fixed;z-index:1;inset:calc(var(--top-bar-h) + 52px) 0 0 49px;background:var(--color-bg);line-height:1.45;overflow-wrap:anywhere}
#help-static nav{position:absolute;inset:16px auto 8px 20px;width:240px;overflow-y:auto;line-height:1.5}
#help-static nav a{display:flex;align-items:center;min-height:36px;padding:6px 12px;margin-bottom:2px;border-inline-start:3px solid transparent;color:var(--color-text);text-decoration:none}
#help-static nav a[aria-current]{background:var(--color-selected);border-color:var(--focus-ring);font-weight:600}
#help-static article{position:fixed;top:calc(var(--top-bar-h) + 73px);bottom:8px;left:max(336px,calc(50% - min(66ch,760px)/2));width:min(66ch,760px,calc(100vw - 352px));overflow:clip auto}
#help-static :is(p,ul,ol,blockquote,pre,table){margin:0 0 .4em}
#help-static :is(ul,ol){padding-left:1.5em}
#help-static :is(h1,h2,h3,h4){color:var(--color-heading);font-weight:600;line-height:1.25;margin:1em 0 .3em;font-size:1.05rem}
#help-static h1{font-size:1.5rem;margin:0 0 .5em}
#help-static h2{font-size:1.2rem;margin:1.2em 0 .4em}
#help-static hr{border:0;border-top:1px solid var(--color-border);margin:1.2em 0}
#help-static code{font-family:var(--font-mono);font-size:.8125rem;padding:0 .25em;border:1px solid var(--color-code-inline-edge);border-radius:var(--radius-sm);color:var(--color-code-inline-fg);background:var(--color-code-inline-bg)}
#help-static pre{padding:8px 10px;border-radius:var(--radius-sm);font-size:.75rem;line-height:1.5;border:1px solid var(--color-border);background:var(--color-bg-2);white-space:pre-wrap}
#help-static pre::before{content:attr(data-lang);display:block;height:27px;color:var(--color-muted)}
#help-static pre code{font-size:inherit;padding:0;border:0;color:inherit;background:none}
#help-static table{display:block;overflow-x:auto;border-collapse:collapse;font-size:.95em}
#help-static :is(th,td){border:1px solid var(--color-border);padding:.4em .75em;text-align:left;vertical-align:top;overflow-wrap:normal}
#help-static article a{color:var(--color-accent)}
@media(max-width:820px){#help-static{inset:calc(var(--top-bar-h) + 114px) 0 0;padding:16px 6px;overflow:clip auto}#help-static nav{display:none}#help-static article{position:static;width:auto}#help-static pre::before{height:36px}}
`

/** The list and the article of one help page ('' = the index) as HTML. */
export function helpArticleHtml(slug: string, md: string, pages: HelpPage[], site: Site, labels: Labels): string {
  const filled = fillHelpHosts(md, { api: hostOf(site.apiBase), site: hostOf(site.siteUrl) })
  const text = rewriteHelpLinks(filled, undefined, helpRepoBase(site.repoWebUrl, site.repoHelpPath))
  const link = (p: HelpPage) => `<a href="${helpHref(`./${p.slug || 'index'}.md`)}"${p.slug === slug ? ' aria-current="page"' : ''}>${esc(p.title)}</a>`
  const list = [{ slug: '', title: labels.index }, ...pages].map(link).join('')
  const article = markdownToHtml(text, site.siteUrl || undefined, { breaks: true, html: true, docsRepo: site.repoWebUrl })
  return `<div id="help-static"><style>${CSS}</style><nav aria-label="${esc(labels.nav_label)}">${list}</nav><article>${article}</article></div>`
}

/** `html` with the article right after the app's root; throws when the document has no such place. */
export function addHelpArticle(html: string, article: string): string {
  const at = html.indexOf('<div id="teleports">')
  if (at < 0) throw new Error('no teleports element after the app root')
  return html.slice(0, at) + article + html.slice(at)
}

<template>
  <!-- spec 116 T3: the front page, look A "Live channel" (section 4.1; the
       owner's pick, t1 2242b163 msg 696412ec). The logo on top (msg
       0c104c07), then the slogan, the text and the highlights. A phone (and a
       tablet) reads one centred column: the mock channel, the sign-in card
       under it. A desktop (>= 1024 px, owner HUM-10 t1 4f98d07c, SPL-1722):
       two panels of the same width side by side, the channel LEFT and the
       sign-in RIGHT, the feature posts under both. -->
  <div class="login-front" data-test="login-front">
    <!-- spec 111 section 12: the theme's pulsating colour field, behind the page -->
    <LazyPulseField />
    <header class="login-front__brand" data-test="login-front-logo">
      <img class="login-front__logo" src="/logo.webp" alt="" width="64" height="64" decoding="async">
      <span class="login-front__name">{{ siteName }}</span>
    </header>
    <div class="login-front__main">
      <section class="login-front__intro">
        <!-- spec 116 section 2: the slogan S1 and the text T1 (116-T2) -->
        <h1 data-test="login-front-slogan">{{ t('auth.login.slogan') }}</h1>
        <p class="login-front__about" data-test="login-front-about">{{ t('auth.login.about') }}</p>
        <!-- SPL-1722: what spool-hub is, a few words each -->
        <ul class="login-front__chips" data-test="login-front-chips">
          <li v-for="h in highlights" :key="h" class="login-front__chip">{{ h }}</li>
        </ul>
      </section>
      <!-- Fixture strings only, never a real agent, workspace or person. CSS
           motion, about 8 s once, then still; reduced motion: the finished
           channel. Decorative: the text above says what it shows. -->
      <div class="login-front__hero hc" aria-hidden="true" data-test="login-front-hero">
        <div class="hc__bar">
          <span class="hc__hash">#</span><span class="hc__chan">release-train</span>
          <span class="hc__topic">{{ t('auth.login.hero.topic') }}</span>
          <span class="hc__live"><i class="hc__dot hc__dot--on" />{{ t('auth.login.hero.online', { n: 3 }) }}</span>
        </div>
        <ol class="hc__feed">
          <!-- no style= binding: the prerendered page's CSP has no
               'unsafe-inline'; the delay and the colour come from classes -->
          <li v-for="(p, i) in HERO_POSTS" :key="i" class="hc__post" :class="{ 'hc__post--agent': p.agent, 'hc__post--early': i < HERO_POSTS.length - 3 }" data-test="login-front-post">
            <span class="hc__avatar" :class="`hc__avatar--${p.tone}`">{{ p.who.charAt(0).toUpperCase() }}<i class="hc__dot hc__dot--on" /></span>
            <div class="hc__body">
              <div class="hc__head">
                <b class="hc__who">{{ p.who }}</b>
                <span v-if="p.agent" class="hc__badge">{{ t('auth.login.hero.agent') }}</span>
                <span class="hc__time">{{ p.time }}</span>
              </div>
              <p class="hc__text"><template v-for="(part, j) in p.text" :key="j"><code v-if="part.code">{{ part.s }}</code><span v-else-if="part.at" class="hc__at">{{ part.s }}</span><template v-else>{{ part.s }}</template></template></p>
            </div>
          </li>
        </ol>
        <!-- the channel's composer, still: the panel reads as the app -->
        <div class="hc__composer"><span class="hc__type">{{ t('auth.login.hero.composer', { chan: '#release-train' }) }}</span><i class="hc__caret" /></div>
      </div>
      <div class="login-front__card" data-test="login-front-card">
        <div class="login-card login-landing-card">
          <p v-if="error" class="login-error" role="alert">{{ error }}</p>
          <!-- HUM-10 fb8d109f: the session this browser held ended (expired or
               revoked), so say so plainly instead of a bare sign-in page -->
          <p v-if="ended" class="login-error" role="status" data-test="session-ended">{{ t('auth.native_error.unauthenticated') }}</p>
          <!-- SPL-1231: arriving from an invite, say which address was invited and
               which sign-in owns it, so the invitee does not bounce between providers. -->
          <div v-if="invited && session.state !== 'in'" class="login-invite-hint" role="note" data-test="login-invite-hint">
            <p data-test="login-invite-email">{{ t('auth.login.invited_as', { email: invited }) }}</p>
            <p class="muted" :data-test="`login-invite-use-${hinted || 'any'}`">{{ t(`auth.login.invited_use_${hinted || 'any'}`) }}</p>
          </div>
          <SocialAuthButtons class="idp" :redirect="socialRedirect" :tenant="tenant" :login-hint="invited" :suggested="hinted" />
          <NativeAuthForm v-if="session.state !== 'in'" :redirect="redirect" :tenant="tenant" :email="invited" />
          <!-- specs/077 T020: the demo intro, only while GET /v1/demo answers 200;
               Lazy: its own chunk, fetched only then. BELOW the sign-in buttons
               (owner HUM-10, 2026-10-05, msg 39c26092). Its strings wait in
               the second catalogue (i18n-first-screen.mjs): shown once merged. -->
          <LazyDemoIntro v-if="demo && session.state !== 'in' && te('demo.intro.title')" class="login-demo" :workspace="demo.workspace" :max-live="demo.maxLive" :redirect="redirect" />
          <p v-if="changed" class="muted" role="status" data-test="password-changed">{{ t('auth.login.password_changed') }}</p>
          <p v-if="session.state === 'unknown'" class="muted">{{ t('auth.login.session_unavailable') }}</p>
          <p v-if="session.state === 'in'" class="muted">
            {{ t('auth.login.signed_in_as', { who: session.label }) }} ·
            <NuxtLink :to="redirect">{{ t('auth.login.continue') }}</NuxtLink>
            ·
            <button class="btn ghost" type="button" @click="session.logout()">{{ t('auth.login.sign_out') }}</button>
          </p>
          <ChangePasswordForm v-if="session.state === 'in' && session.claims?.p === 'password'" @changed="changed = true" />
          <!-- W14 (spec 047): the help pages, also before sign-in -->
          <p class="muted login-help"><NuxtLink :to="localePath('/help')" data-test="login-help">{{ t('help.title') }}</NuxtLink>
            <!-- owner HUM-10 (t1 a3ce2031, e11ec822): the public calendar, signed out too -->
            · <NuxtLink :to="localePath('/public-calendar')" data-test="login-public-calendar">{{ t('public_calendar.title') }}</NuxtLink></p>
        </div>
      </div>
    </div>
    <!-- 116-T4 puts the features row here and 116-T5 the links row under it:
         in flow below the card and the channel, so neither ever lies over
         the card or its demo buttons. -->
    <div class="login-front__more" data-test="login-front-more">
      <!-- spec 116 T4: the feature posts (its own chunk, still in the prerendered HTML) -->
      <LazyLoginFeatures />
      <!-- spec 116 section 9: /llms.txt as a section (its own chunk, still in the prerendered HTML) -->
      <LazyLoginForBots />
      <!-- spec 116-T5: the links row (its own chunk, still in the prerendered HTML) -->
      <LazyLoginLinks />
    </div>
    <!-- SPL-1787 (owner HUM-10, t1 03fc4a65): "Powered by Csitea" at the
         foot of the sign-in page, muted and small, the same link as the
         version pop-up's -->
    <footer class="login-front__powered" data-test="login-powered-by">
      <PoweredBy />
    </footer>
    <!-- spec 148 B7 (SPL-4750): the local dev toolbar, its one-click Dev
         login and the Mailpit link. Its chunk is fetched only once the
         served config names local dev (read after mount, so no prerendered
         page carries it); the component itself waits for its strings (second
         catalogue) and asks for a loopback host. Teleported to the
         body: inside the layout's scrolling body its fixed bar sat under the
         footer, where no click reached it. -->
    <Teleport v-if="localDev" to="body">
      <LazyDevToolbar />
    </Teleport>
  </div>
</template>

<script setup lang="ts">
import { hintedProvider, loginHintOf, safeRedirect } from '~/utils/auth-client.mjs'
import SocialAuthButtons from '~/components/SocialAuthButtons.vue'
import NativeAuthForm from '~/components/NativeAuthForm.vue'
import ChangePasswordForm from '~/components/ChangePasswordForm.vue'
import PoweredBy from '~/components/PoweredBy.vue'
import { useSessionStore } from '~/stores/session'
import { hostTenant, useSpoolApi } from '~/composables/useSpoolApi'
import { useSettledQuery } from '~/composables/useSettledQuery'
import { useAuthCopy } from '~/composables/useAuthCopy'
import { takeEarlyLoginFlag } from '~/utils/signed-out-hint.mjs'
import { loadDemo } from '~/utils/demo-info.mjs'
import { ENDED_QUERY, markSignedIn } from '~/utils/session-recover.mjs'
import { siteHostOf } from '~/utils/tenant-host-core.mjs'
import { signInTenantFor } from '~/utils/login-workspace.mjs'

/* .login-front: the layout draws look A's field instead of the wallpaper */
definePageMeta({ layout: 'login' })

const route = useRoute()
const router = useRouter()
const localePath = useLocalePath()
const session = useSessionStore()
const { t, te } = useI18n({ useScope: 'global' })
const copy = useAuthCopy()
/* the site's own host (cnf BASE_DOMAIN via NUXT_PUBLIC_SITE_URL), never a
   literal; a build without a site URL (lde, mock) shows the app name */
const siteName = siteHostOf(String(useRuntimeConfig().public.siteUrl || '')) || 'spool-hub'

/* spec 116 4.1: a person asks an agent, the agent answers, a second agent
   joins the topic. No fetch; the words are keys (SPL-2417), literal so the
   catalogue split finds them for the core catalogue, the names and code
   spans stay as they are. */
type HeroPart = { s: string, code?: boolean, at?: boolean }
type HeroPost = { who: string, agent?: boolean, tone: 'lead' | 'build' | 'review', time: string, text: HeroPart[] }
const HERO_POSTS = computed((): HeroPost[] => [
  { who: 'team-lead', tone: 'lead', time: '09:41', text: [{ s: '@build-agent', at: true }, { s: ' ' }, { s: t('auth.login.hero.ask') }] },
  { who: 'build-agent', agent: true, tone: 'build', time: '09:41', text: [{ s: `${t('auth.login.hero.on_it')} ` }, { s: 'tests/sign-in', code: true }] },
  { who: 'build-agent', agent: true, tone: 'build', time: '09:44', text: [{ s: `${t('auth.login.hero.result')} ` }, { s: t('auth.login.hero.green', { n: 14 }), code: true }] },
  { who: 'review-agent', agent: true, tone: 'review', time: '09:45', text: [{ s: t('auth.login.hero.joined') }] },
  { who: 'team-lead', tone: 'lead', time: '09:46', text: [{ s: t('auth.login.hero.ship') }] },
])
/* SPL-1722: the hero's highlight chips; literal keys, so the catalogue
   split (i18n-first-screen.mjs) finds them for the core catalogue */
const highlights = computed(() => [t('auth.login.highlights.agents'), t('auth.login.highlights.topics'), t('auth.login.highlights.terminal'), t('auth.login.highlights.open')])
/* spec 116 T7: the front page's search-engine head (robots, canonical, og, JSON-LD) */
usePublicSeo()
/* the auth_error code, rendered in the active locale (spec 021) */
const errorCode = ref('')
const error = computed(() => copy.authError(errorCode.value))
/* 015 §2 password/change 204 clears the cookie: say why the form went away.
   Settings sets the same flag, then this page replaces that screen. */
const changedFromSettings = useState('settings-password-changed', () => false)
const changed = ref(changedFromSettings.value)
if (changedFromSettings.value) changedFromSettings.value = false
/* /login is prerendered: its query only exists once hydration settles. */
const redirectQ = useSettledQuery('redirect')
const tenantQ = useSettledQuery('tenant')
const authError = useSettledQuery('auth_error')
/* SPL-1231: ?login_hint=<the invited address> (the invite mail / copied link) */
const hintQ = useSettledQuery('login_hint')
const invited = computed(() => loginHintOf(hintQ.value.value))
const hinted = computed(() => hintedProvider(invited.value))
/* HUM-10 fb8d109f: ?ended=1 from the signed-out redirect (session-recover.mjs) */
const endedQ = useSettledQuery(ENDED_QUERY)
const ended = computed(() => endedQ.value.value === '1' && session.state !== 'in' && !error.value)
/* said once: a later visit to a bare /login on this browser is not an ending */
watch(ended, (on) => { if (on) markSignedIn(false) }, { immediate: true })
const redirect = computed(() => safeRedirect(redirectQ.value.value || '/'))
/* auth-v1 §1: tenant is optional on start. SPL-9799: never the apex tenant the
   main page only falls back to: the hub then lands a member of another
   workspace in it, by social and password sign-in alike */
const tenant = computed(() => signInTenantFor(tenantQ.value.value, useSpoolApi().tenant, useRuntimeConfig().public.tenant))
/* SPL-959: the OAuth callback lands on the apex (its registered host). From a
   tenant host, the return path carries ?tenant=<t> so the apex hops back
   there (plugins/tenant-host.client.ts). Native sign-in stays on this host. */
const socialRedirect = computed(() => {
  const host = hostTenant()
  const apex = String(useRuntimeConfig().public.tenant || '')
  if (!host || host === apex) return redirect.value
  const [path, hash = ''] = redirect.value.split('#', 2)
  return path + (path.includes('?') ? '&' : '?') + 'tenant=' + host + (hash ? '#' + hash : '')
})

watch(authError.value, (code) => {
  if (!code) return
  errorCode.value = String(code)
  // auth-v1 §2: drop auth_error so a reload does not repeat it; keep redirect
  const { auth_error: _drop, ...rest } = route.query
  void router.replace({ query: rest })
}, { immediate: true })

/* specs/077 T020: the demo and its live limits; null (flag off, 404) = no
   intro. The mock tenant has no hub: it asks its own origin, which never
   answers a demo (e2e answers it in the browser). */
const demo = ref<{ workspace: string, maxLive: number } | null>(null)
/* spec 148 B7: config.json names the hub's local dev env "lde" (compose only) */
const localDev = ref(false)
onMounted(() => {
  localDev.value = String(useRuntimeConfig().public.envName || '').trim().toLowerCase() === 'lde'
  void session.probe()
  const api = useSpoolApi()
  void loadDemo(api.mock ? '' : api.base).then((d) => { demo.value = d })
})

/* P3-02: the document-head script sent this tab here on this browser's
   "signed out" hint. A hint can be stale (signed in where the WUI did not
   see it): a session that reads 'in' goes on to the page asked for. */
let earlyLogin = import.meta.client && takeEarlyLoginFlag(window.sessionStorage)
if (earlyLogin) {
  watch(() => [session.state, redirectQ.settled.value] as const, ([s, settled]) => {
    if (!earlyLogin || !settled || s === 'loading') return
    earlyLogin = false
    if (s === 'in') void navigateTo(redirect.value, { replace: true })
  }, { immediate: true })
}
</script>


<style scoped>
/* One centred column on a phone and a tablet (owner HUM-10 3e952daf,
   099d8794): 760 px, the card 520 px. A desktop widens it to two panels
   (the media query at the end). */
.login-front {
  --lf-col-w: 760px;
  --lf-card-w: 520px;
  width: min(var(--lf-col-w), 100%);
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 28px;
  min-width: 0;
  box-sizing: border-box;
}
/* the owner (HUM-10 0136e0b4, 0c104c07): the site's logo in the centre, on top */
.login-front__brand {
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 6px;
}
.login-front__logo {
  width: 64px;
  height: 64px;
  border-radius: 50%;
  box-shadow: 0 0 0 1px var(--color-border-strong), 0 0 28px var(--color-glow);
}
.login-front__name {
  font-weight: 700;
  font-size: 0.95rem;
  letter-spacing: 0.08em;
  color: var(--color-accent);
}
.login-front__main {
  display: grid;
  grid-template-columns: minmax(0, 1fr);
  grid-template-areas: "intro" "hero" "card";
  gap: 24px;
  width: 100%;
  min-width: 0;
}
.login-front__intro { grid-area: intro; min-width: 0; text-align: center; }
.login-front__hero { grid-area: hero; }
.login-front__card {
  grid-area: card;
  min-width: 0;
  width: min(var(--lf-card-w), 100%);
  justify-self: center;
}
.login-front__intro h1 {
  margin: 0 0 12px;
  font-size: clamp(2rem, 4.2vw, 3.25rem);
  line-height: 1.08;
  letter-spacing: -0.02em;
  color: var(--color-heading);
}
/* SPL-1722: the highlight chips under the text, one after the other */
.login-front__chips {
  display: none;
  list-style: none;
  margin: 16px 0 0;
  padding: 0;
  flex-wrap: wrap;
  justify-content: center;
  gap: 8px;
}
.login-front__chip {
  padding: 4px 12px;
  border-radius: var(--radius-pill);
  border: 1px solid color-mix(in srgb, var(--color-accent) 40%, transparent);
  background: color-mix(in srgb, var(--color-accent) 10%, transparent);
  color: var(--color-heading);
  font-size: 0.8125rem;
  white-space: nowrap;
  animation: lf-rise 0.6s ease-out both;
}
.login-front__chip:nth-child(2) { animation-delay: 0.12s; }
.login-front__chip:nth-child(3) { animation-delay: 0.24s; }
.login-front__chip:nth-child(4) { animation-delay: 0.36s; }
@keyframes lf-rise {
  from { opacity: 0; transform: translateY(8px); }
  to { opacity: 1; transform: none; }
}
.login-front__about {
  margin: 0 auto;
  max-width: 40rem;
  font-size: 1.0625rem;
  line-height: 1.55;
  color: var(--color-muted);
}
.login-front__more { width: 100%; min-width: 0; }
.login-front__more:empty { display: none; }
/* SPL-1787: the powered-by line, muted small text, centred at the bottom */
.login-front__powered {
  width: 100%;
  min-width: 0;
  text-align: center;
  font-size: 0.75rem;
  color: var(--color-muted);
  overflow-wrap: anywhere;
}

/* The compact sign-in card (C2, C3; the owner, HUM-10 cc7c952a: the buttons
   "much much smaller"): the same components in the same order, sized down. */
.login-landing-card {
  width: 100%;
  text-align: center;
  padding: 18px 18px 14px;
  background: color-mix(in srgb, var(--color-surface) 92%, transparent);
  box-shadow: 0 18px 50px -24px rgba(0, 0, 0, 0.55);
}
.login-landing-card :deep(.idp) { margin-top: 0; }
.login-landing-card :deep(.social-auth) {
  flex-direction: row;
  flex-wrap: wrap;
  justify-content: center;
  gap: 6px;
}
.login-landing-card :deep(.social-auth__btn) {
  width: auto;
  min-height: 32px;
  padding: 4px 12px;
  gap: 0.4rem;
  font-size: 0.8125rem;
  border-radius: var(--radius-pill);
}
.login-landing-card :deep(.social-auth__logo) { width: 16px; height: 16px; }
.login-landing-card :deep(.native-auth) { margin-top: 12px; }
.login-landing-card :deep(.native-auth__form) { gap: 8px; }
.login-landing-card :deep(.native-auth__tab),
.login-landing-card :deep(.native-auth__field input) {
  min-height: 32px;
  font-size: 0.8125rem;
}
.login-landing-card :deep(.native-auth__field) { font-size: 0.75rem; text-align: start; }
.login-landing-card :deep(.native-auth__submit) {
  min-height: 32px;
  justify-self: center;
  padding-inline: 22px;
  font-size: 0.8125rem;
}
.login-landing-card :deep(.muted) { font-size: 0.8125rem; }
/* A centered card still types from the start of the field. */
.login-invite-hint {
  margin: 0 auto 12px;
  max-width: 34rem;
}
.login-invite-hint p {
  margin: 4px 0;
}
/* the demo intro sits under the sign-in buttons: space above, not below */
.login-landing-card .login-demo {
  margin: 18px auto 0;
}
.login-landing-card :deep(input),
.login-landing-card :deep(textarea) {
  text-align: start;
}

/* Look A's hero (spec 116 4.1): a channel in the app's own chrome. Posts
   slide in one by one (about 8 s), presence dots pulse, agent avatars glow
   once; then it holds still. */
.hc {
  min-width: 0;
  border: 1px solid var(--color-border-strong);
  border-radius: var(--radius-md);
  background: var(--color-surface);
  box-shadow: 0 24px 60px -30px rgba(0, 0, 0, 0.6), 0 0 0 1px color-mix(in srgb, var(--color-accent) 10%, transparent);
  overflow: hidden;
  text-align: start;
}
.hc__bar {
  display: flex;
  align-items: center;
  gap: 6px;
  padding: 9px 12px;
  /* an inset strip with every corner rounded (rounded-corners e2e) */
  margin: 4px 4px 0;
  border-radius: var(--radius-sm);
  background: var(--color-sidebar);
  border: 1px solid var(--color-border);
  font-size: 0.875rem;
  min-width: 0;
}
.hc__hash { color: var(--color-muted); }
.hc__chan { font-weight: 700; color: var(--color-heading); }
.hc__topic { color: var(--color-muted); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; min-width: 0; }
.hc__live { margin-inline-start: auto; display: inline-flex; align-items: center; gap: 6px; color: var(--color-muted); white-space: nowrap; font-size: 0.8125rem; }
.hc__feed { list-style: none; margin: 0; padding: 8px 6px 12px; display: grid; gap: 2px; align-content: start; }
/* the still composer at the channel's foot (SPL-1722) */
.hc__composer {
  display: none;
  align-items: center;
  gap: 2px;
  margin: 0 8px 8px;
  padding: 10px 12px;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-sm);
  background: var(--color-bg-2);
  font-size: 0.875rem;
  color: var(--color-muted);
}
.hc__caret {
  width: 2px;
  height: 1.1em;
  background: var(--color-accent);
  animation: hc-blink 1s steps(1) 8;
}
@keyframes hc-blink { 50% { opacity: 0; } }
.hc__post {
  display: flex;
  gap: 10px;
  padding: 8px 10px;
  border-radius: var(--radius-sm);
  animation: hc-in 0.55s cubic-bezier(0.2, 1.4, 0.4, 1) both;
  animation-delay: calc(var(--i) * 1.6s + 0.3s);
}
.hc__post:nth-child(1) { --i: 0; }
.hc__post:nth-child(2) { --i: 1; }
.hc__post:nth-child(3) { --i: 2; }
.hc__post:nth-child(4) { --i: 3; }
.hc__post:nth-child(5) { --i: 4; }
.hc__avatar--lead { --hue: 28; }
.hc__avatar--build { --hue: 190; }
.hc__avatar--review { --hue: 270; }
.hc__avatar {
  position: relative;
  flex: 0 0 auto;
  display: grid;
  place-items: center;
  width: 34px;
  height: 34px;
  border-radius: var(--radius-sm);
  font-weight: 700;
  color: hsl(var(--hue) 100% 97%);
  background: linear-gradient(135deg, hsl(var(--hue) 70% 52%), hsl(calc(var(--hue) + 30) 70% 40%));
}
.hc__post--agent .hc__avatar {
  border-radius: 50%;
  animation: hc-glow 1.4s ease-out both;
  animation-delay: calc(var(--i) * 1.6s + 0.5s);
}
.hc__avatar .hc__dot { position: absolute; right: -2px; bottom: -2px; box-shadow: 0 0 0 2px var(--color-surface); }
.hc__dot {
  display: inline-block;
  width: 9px;
  height: 9px;
  border-radius: 50%;
  background: var(--color-muted);
}
.hc__dot--on { background: var(--color-ok); animation: hc-pulse 2s ease-in-out 4; }
.hc__body { min-width: 0; }
.hc__head { display: flex; align-items: baseline; gap: 6px; font-size: 0.875rem; }
.hc__who { color: var(--color-heading); }
.hc__badge {
  font-size: 0.6875rem;
  padding: 0 6px;
  border-radius: var(--radius-pill);
  color: var(--color-accent);
  border: 1px solid color-mix(in srgb, var(--color-accent) 50%, transparent);
}
.hc__time { font-size: 0.75rem; color: var(--color-muted); }
.hc__text { margin: 2px 0 0; color: var(--color-fg); font-size: 0.9375rem; overflow-wrap: anywhere; }
.hc__text code {
  font-family: var(--font-mono);
  font-size: 0.85em;
  padding: 1px 5px;
  border-radius: var(--radius-sm);
  background: var(--color-bg-2);
  color: var(--color-ok);
}
.hc__at { color: var(--color-accent); font-weight: 600; }
@keyframes hc-in {
  from { opacity: 0; transform: translateY(14px) scale(0.98); }
  to { opacity: 1; transform: none; }
}
@keyframes hc-glow {
  0% { box-shadow: 0 0 0 0 var(--color-glow); }
  40% { box-shadow: 0 0 0 6px var(--color-glow), 0 0 22px 4px var(--color-accent); }
  100% { box-shadow: 0 0 0 0 transparent; }
}
@keyframes hc-pulse {
  50% { box-shadow: 0 0 0 4px color-mix(in srgb, var(--color-ok) 30%, transparent); }
}

/* SPL-1722 (owner HUM-10, t1 4f98d07c): a desktop shows two panels of the
   same width, the channel LEFT and the sign-in RIGHT, mirrored on the page
   centre and stretched to the same height; the feature posts under both.
   Effects are CSS only and paint after the text (no script, no image): the
   headline's sheen and the panels' light run a few times, then hold still. */
@property --lf-turn {
  syntax: '<angle>';
  inherits: false;
  initial-value: 0deg;
}
@media (min-width: 1024px) {
  .login-front {
    --lf-col-w: 1160px;
    gap: 18px;
  }
  /* the logo and the name in one row: the panels start higher */
  .login-front__brand { flex-direction: row; gap: 12px; }
  .login-front__logo { width: 48px; height: 48px; }
  .login-front__name { font-size: 1.125rem; }
  .login-front__about { font-size: 1rem; }
  .login-front__chips { display: flex; }
  .login-front__main {
    grid-template-columns: minmax(0, 1fr) minmax(0, 1fr);
    grid-template-areas: "intro intro" "hero card";
    gap: 32px 40px;
    align-items: stretch;
  }
  .login-front__intro { max-width: 52rem; justify-self: center; }
  /* the headline's sheen: a band of light the compositor slides across
     (transform only). Never a background-clip: text gradient on the
     headline: its raster cost the first paint ~0.5 s (trace, n=6). */
  .login-front__intro h1 {
    font-size: clamp(2.75rem, 4.4vw, 4rem);
    position: relative;
    overflow: hidden;
    /* as wide as its words: the light crosses the text, not empty space */
    width: fit-content;
    margin-inline: auto;
  }
  .login-front__intro h1::after {
    content: "";
    position: absolute;
    inset: 0 auto 0 0;
    width: 35%;
    background: linear-gradient(100deg, transparent 10%, color-mix(in srgb, var(--color-accent) 40%, transparent) 50%, transparent 90%);
    transform: translateX(-110%);
    animation: lf-sheen 3.2s ease-in-out 1.2s 2 both;
    pointer-events: none;
  }
  .login-front__card { width: auto; justify-self: stretch; display: flex; }
  .login-front__card > .login-landing-card {
    display: flex;
    flex-direction: column;
    justify-content: center;
    padding: 28px 32px 22px;
  }
  /* the two panels share one frame: a turning light along the edge */
  .login-front__hero,
  .login-front__card > .login-landing-card {
    position: relative;
    isolation: isolate;
    border-radius: var(--radius-lg);
    box-shadow: 0 30px 80px -36px rgba(0, 0, 0, 0.7), 0 0 60px -20px var(--color-glow);
  }
  .login-front__hero::before,
  .login-front__card > .login-landing-card::before {
    content: "";
    position: absolute;
    inset: 0;
    z-index: -1;
    padding: 1px;
    border-radius: inherit;
    background: conic-gradient(from var(--lf-turn), transparent 0deg, var(--color-accent) 60deg, transparent 120deg, transparent 180deg, var(--color-accent-2) 240deg, transparent 300deg);
    -webkit-mask: linear-gradient(#000 0 0) content-box, linear-gradient(#000 0 0);
    -webkit-mask-composite: xor;
    mask-composite: exclude;
    animation: lf-turn 6s linear 1.2s 3;
    pointer-events: none;
  }
  .login-front__hero { display: flex; flex-direction: column; }
  .hc__feed { flex: 1 1 auto; padding: 14px 10px 16px; gap: 6px; }
  .hc__composer { display: flex; }
  .login-front__more { margin-top: 8px; }
}
@keyframes lf-sheen {
  from { transform: translateX(-110%); }
  to { transform: translateX(300%); }
}
@keyframes lf-turn {
  to { --lf-turn: 360deg; }
}

/* Phone (spec 116 4.1, quote 12): the same column, tighter, the channel's
   last 3 posts full width, the card under it; touch targets stay usable but
   compact. */
@media (max-width: 820px) {
  .login-front { gap: 18px; }
  .login-front__logo { width: 52px; height: 52px; }
  .login-front__main { gap: 18px; }
  .login-front__about { font-size: 1rem; }
  .login-landing-card :deep(.social-auth__btn),
  .login-landing-card :deep(.native-auth__tab),
  .login-landing-card :deep(.native-auth__field input),
  .login-landing-card :deep(.native-auth__submit) { min-height: 38px; }
  /* SPL-993: the compact card's 0.8125rem fields outweigh the layout's
     phone rule; under 16 px iOS zooms the page into the field on focus */
  .login-landing-card :deep(.native-auth__field input) { font-size: max(16px, 1rem); }
  .hc__post--early { display: none; }
  /* the three that show arrive straight away, one after the other */
  .hc__post { animation-delay: calc((var(--i) - 2) * 1.2s + 0.3s); }
  .hc__topic { display: none; }
}
/* C5: the finished channel, every post shown, no pulse, no glow */
@media (prefers-reduced-motion: reduce) {
  .hc__post,
  .hc__post--agent .hc__avatar,
  .hc__dot--on,
  .hc__caret,
  .login-front__chip,
  .login-front__hero::before,
  .login-front__card > .login-landing-card::before { animation: none; }
  .login-front__intro h1::after { display: none; }
}
</style>

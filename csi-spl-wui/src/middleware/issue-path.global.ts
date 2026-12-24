// SPL-9283: /issues/<KEY> has no page (a pages/issues/ folder would nest it
// under pages/issues.vue), so a link of that form opened nothing. It is
// replaced by the issues page with the issue open. The name sorts before
// signed-out-redirect, so the sign-in's ?redirect= carries the new address.
import { issuePathTarget } from '~/utils/issue-path'

export default defineNuxtRouteMiddleware((to) => {
  const target = issuePathTarget(to.path, to.query)
  if (target) return navigateTo(target, { replace: true })
})

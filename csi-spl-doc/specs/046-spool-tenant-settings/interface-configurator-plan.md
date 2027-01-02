# 046 Plan: Workspace Settings — Interface (Left Panel Order & Visibility)

**Issue**: `SPL-10451` (epic `SPL-2403`) · **Status**: Plan only (no code) · **Measured on**: `origin/master` `7957f1a2b932`

## 1. What the admin and a member see

- **Admin (`/tenant-settings/interface`)**: sees the left-panel items (`RAIL_TABS`, `csi-spl-wui/src/utils/rail-order.ts:60-118`, minus `RAIL_SWITCHED_OFF`), reorders them by drag grip or up/down buttons (`useDragReorder`), toggles visibility (hide/show) per item, and can click "Reset to built-in order" to clear the workspace order. `archive` stays pinned last (`RAIL_PINNED_LAST`, `rail-order.ts:171`) and cannot be moved or hidden.
- **Member with no own `rail_order`** (`session.claims?.rail_order` null/empty, `csi-spl-wui/src/composables/useRailOrder.ts:20`): sees the workspace's admin order when set, else the built-in `DEFAULT_RAIL_ORDER` (`rail-order.ts:189`).
- **Member with an own `rail_order`**: keeps their own order (`humans.rail_order`, `internal/auth/settings.go:19`).
- **"Default order" button** (`rail-order-reset`, `csi-spl-wui/src/components/RailOrderSetting.vue:60`): clears `humans.rail_order` to `null` and falls back to the admin's workspace order (when set), no longer to `DEFAULT_RAIL_ORDER`.
- **New left-panel item neither list knows yet**: `parseRailOrder` (`rail-order.ts:224-233`) keeps its current rule — `views` is inserted after `channels`, any other new `RAIL_IDS` item is appended before `archive`.
- **Item hidden by admin that a member had placed**: `railOrderDrawn` (`rail-order.ts:53-55`) omits it from the drawn rail and from `RailOrderSetting.vue`, while the member's stored `humans.rail_order` keeps the id (same as `notes_off` / `expensesOn`, so `auth.IsRailOrder` passes and unhiding restores the member's placement).

## 2. What hiding means

- The item leaves the left panel (`ChannelSidebar.vue:787,936`), and its page stays reachable by direct URL (`/calendar`, `/notes`, etc.).
- **Never hideable** (so nobody locks themselves out): `channels`, `dm`, and `archive`. Footer/avatar links (Workspace settings, User menu) are outside `RAIL_TABS` and remain visible.
- **Not access control**: hiding is UI convenience only (`046 §3`). The hub still enforces RBAC permissions on every route.

## 3. Permissions and phone layout

- **Who may change it**: `tenant.settings` (`admin` and `biz_owner` only, `046 §3`). Other roles get `403 forbidden` from `PATCH /v1/tenant/settings` and do not see `interface` in `TENANT_SETTINGS_SECTIONS`.
- **Phone (`<= 820 px`)**: the section strip (`ChannelSidebar.vue:784-791`) renders the same ordered, non-hidden items (`dm` labelled "Messages" via `railLabelKey`, `rail-order.ts:206-208`). `/tenant-settings/interface` opens at level 3 with `44 px` touch targets (`RailOrderSetting.vue:179-182`).

## 4. Storage, routes, and concurrency (no DB migration)

- **No `rdb` migration**: store in `tenants.settings` jsonb (spec `098`, rdb `0136`) via `store.RegisterTenantSetting` (`internal/store/tenant_kv.go:81`), using `SettingString` (comma-separated ids, same pattern as `TakeoverOrderKey` in `internal/store/takeover_ladder.go:110-114`):
  - `ui.rail_order` (`Kind: SettingString`, `Default: ""`, `MaxLen: 200`): `""` = unset (`DEFAULT_RAIL_ORDER` applies); non-empty = validated permutation of `auth.RailTabs` (`internal/auth/handler.go:1096`) with `archive` last.
  - `ui.rail_hidden` (`Kind: SettingString`, `Default: ""`, `MaxLen: 200`): `""` = none hidden; non-empty = comma-separated subset of hideable `RAIL_IDS` (never `channels`, `dm`, `archive`).
- **Admin write/read**: existing `PATCH /v1/tenant/settings` and `GET /v1/tenant/settings` (`internal/hub/tenant_settings.go:110,138`) under `{"settings": {"ui.rail_order": ..., "ui.rail_hidden": ...}}` (`null` resets).
- **Member read**: existing `GET /v1/view/me` (`meBody` in `internal/hub/rbac.go:146,217`) adds `default_rail_order` and `rail_hidden` from the already-cached `store.Tenant` (`t.Settings`), adding **zero** DB round trips (`TestRoundTripsPerRequest`). `useAccessStore` (`csi-spl-wui/src/stores/access.ts`) exposes them to `useRailOrder`.
- **Edge cases**: workspace with no admin order (`ui.rail_order == ""`) sends `null`/empty and changes nothing. Two admins saving at once use `settings || $set - $unset` (`tenant_kv.go:28`, spec `098 §4`), one atomic row update with no lost-update across keys.

## 5. Settings that move

- **`doc_locales` ("Document languages")**: moves from `csi-spl-wui/src/pages/tenant-settings/general.vue:69-87` to `interface.vue` (same `PATCH /v1/tenant/settings` `doc_locales` payload).
- **`default_locale` ("Default language")**: stays in `general.vue:30-39` (invitation email language, not workspace UI).
- **Old addresses & search**: `/tenant-settings/general` stays for workspace identity/defaults; `interface` is added to `TENANT_SETTINGS_SECTIONS` (`tenant-settings-nav.ts:30`) and `TENANT_SECTION_LABELS` (`tenant-settings-labels.ts:12`), and `CommandPalette` (`usePaletteItems.ts:83`) still reaches `/tenant-settings`. A `#tenant-doc-locales` hash on `/tenant-settings/general` redirects to `/tenant-settings/interface`.

## 6. Implementation parts (each <= ~200 lines, lands on its own)

| Part | Size | Files | Red test |
|---|---|---|---|
| 1. Hub `ui.rail_order` & `ui.rail_hidden` + `/v1/view/me` | small (~140 lines) | `internal/store/ui_rail.go`, `internal/hub/rbac.go`, `internal/hub/tenant_settings_ui_test.go` | Rejects unhideable/bad ids (400) & non-admin (403); `/v1/view/me` returns fields for member with 0 extra round trips |
| 2. WUI rail resolution & Behaviour reset | middle (~170 lines) | `utils/rail-order.ts`, `stores/access.ts`, `composables/useRailOrder.ts`, `components/RailOrderSetting.vue`, `tests/unit/rail-order.test.mjs` | Unit test: no own order -> admin order; own order kept; reset (`null`) -> admin order; hidden items omitted from drawn rail |
| 3. WUI `/tenant-settings/interface` + move `doc_locales` + i18n | middle (~190 lines + locales) | `pages/tenant-settings/interface.vue`, `pages/tenant-settings/general.vue`, `utils/tenant-settings-nav.ts`, `utils/tenant-settings-labels.ts`, `utils/tenant-settings-mock.mjs`, `i18n/locales/*.json`, `tests/e2e/tenant-interface.spec.ts` | Playwright e2e (mock hub): admin reorders, hides item, toggles `doc_locales`; member sees order & hidden item gone; non-admin gets forbidden |

## 7. Left out for now

- **Other menus (message menu, issue menu)**: separate action sets; add one by one only if requested.
- **Colours / theme**: workspace branding/theming is a separate design scope beyond layout order.
- **Workspace logo**: requires asset upload/storage and header layout changes outside this scope.

# Feature Specification: Spool native sign-in (email + password)

**Feature ID**: `015-spool-native-auth` · **Milestone**: M3 (WUI login) · **Status**: Partial
**Created**: 2026-09-19 · **Lane**: CLE-3352 (NATIVE-AUTH) · **Owner ask**: 2026-09-19, "native auth beside social, csi-rel has it"
**Donor**: csi-rel `csi-rel-api/src/internal/auth/` (`password.go`, `password_reset.go`,
`email_verification.go`, `handlers.go`) and `src/internal/mail/mail.go`, tree `e4612828`;
specs csi-rel `018-iam-authentication`, `052-social-authentication-google-facebook`.
**Siblings**: 010 social sign-in (same session, same `Registrar`), 004 identity (`HUM-*`),
HUMANS lane (rdb `0006`, store `Registrar` / `Membership`, the view door).

Status words follow `../README.md` §2.3: **Implemented** (cited), **Partial**
(missing part named), **Planned**.

---

## 0. Shape in one paragraph

A person registers with an email and a password. The hub stores an argon2id
hash of the password in `password_credentials` (rdb `0009`) and mails a
single-use confirmation link. After confirming, the person signs in with the
password. A good password produces the **same** `Identity` a social callback
produces — `{Provider:"password", Subject:<lower-cased email>, Email}` — and goes
through the **same** `Registrar` HUMANS implements (010 T012). The Registrar
decides admission (first human = tenant owner, later ones need an invite:
HUMANS' OQ-A3 policy); this spec invents no second policy. The session is the
existing stateless `spool_session` cookie (010 `auth-v1.md` §3), with `p="password"`.

## 1. Deliberate differences from the donor

| csi-rel | here | why |
|---|---|---|
| Fiber, JWT + revocation list, `users` table with `password_hash`, roles, locales, orders | `net/http` on the hub mux, the 010 HMAC session cookie, a separate `password_credentials` table; no roles, no locale, no business columns | spl humans are `HUM-*` with tenant membership (004, HUMANS). A credential is not a human: admission happens at the Registrar on first login. |
| `/register` answers `409 email_taken` | always `202 {"status":"verification_required"}` | enumeration-safe (FR-005). The donor leaks account existence there. |
| `method_policy.go` (staff Google-first, per-user method list) | not ported | spl has no staff role. Which methods a deployment offers is `SPOOL_HUB_AUTH_NATIVE_ENABLED` + the 010 provider list. |
| `debug_token` in the body in `lde` | in `lde` only, behind `SPOOL_HUB_AUTH_NATIVE_DEBUG_TOKENS` (default off); **ignored in dev**, **refused in prd** at boot | dev had no mail relay when this was written (FR-011); dev and prd now mail through the relay (`SPOOL_HUB_MAIL_TRANSPORT: smtp`, OQ-N5), so dev turned it off (SPL-2157, owner: "opt-in for LDE only"). |
| Reset TTL 24 h | 1 h (cnf) | a reset link is a bearer credential; 1 h is the OWASP default. |
| JWT revoked on password change | cookie cleared on the changing browser; other sessions live until their TTL | the session is stateless (OQ-N2). |
| argon2 params `0` → code default | env defaults `m=19456 KiB, t=2, p=1` (OWASP 2023 minimum); dev/prd refuse anything lower | Cloud Run memory; params from config (owner brief). |

## 2. User stories

### US1 — Register (P1)
**Given** the login page, **when** a person submits email + password
(≥ `SPOOL_HUB_AUTH_NATIVE_PASSWORD_MIN_LEN`, default 12), **then** the hub
answers `202` and mails a confirmation link to `<APP_URL>[/<locale>]/verify-email?token=…`.
The same `202` comes back whether or not the address already has a credential.

### US2 — Confirm email (P1)
**Given** the link, **when** the WUI posts the token, **then** the credential
becomes verified with the password sent in the `register` call that
minted the link, and the person is signed in (`200` + session, SPL-6182). A
second click is `204` with no session; an unknown, consumed or
superseded token is `401 verification_token_invalid`; an expired one
`410 verification_token_expired`. A new link is requested by posting
`register` again (there is no separate resend route, FR-015).

### US3 — Sign in (P1)
**Given** a verified credential, **when** the person posts the right password,
**then** the Registrar returns a `HUM-*`, the hub sets `spool_session` and
answers `200` with the session claims. A wrong password, an unknown email and
a credential without a password all answer the **same** `401 invalid_credentials`.
A right password on an unverified credential answers `403 email_unverified`
(checked after the password, so it enumerates nothing) and mails a fresh
confirmation link under the FR-006a floor (`verification_sent` in the body,
SPL-6182: a person whose first link had expired had no way through but a
resend control). A right password never counts toward the per-email
ceiling of FR-006b; only a wrong one does. A Registrar refusal is
`403 not_allowed`.

### US4 — Forgot / reset password (P1)
`POST …/password/forgot` always answers `204`. When the address has a
credential and the per-account floor allows it, a link to
`<APP_URL>[/<locale>]/reset-password?token=…` is mailed. `POST …/password/reset` with a
live token sets the new hash, consumes **every** live reset token of that
credential, marks the email verified (the link proved the inbox), and answers
`200` + `spool_session` (the person lands signed in, every other session of
the human revoked); `204` with no session only when the sign-in cannot
complete. A reused, expired or unknown token is `401 reset_token_invalid`.

### US5 — Change password (P2)
A person signed in with `p="password"` posts current + new password. Wrong
current → `401 invalid_credentials`. Success → `204` and the cookie is cleared
(sign in again).

### US6 — Sign out (P1)
Already built: `POST /api/v1/auth/logout` (010).

## 3. Functional requirements

- **FR-001** Passwords are hashed with argon2id, PHC string
  `$argon2id$v=19$m=<KiB>,t=<iter>,p=1$<salt-b64>$<hash-b64>`, 16-byte salt, 32-byte key,
  constant-time compare. Params from `SPOOL_HUB_AUTH_NATIVE_ARGON2_MEMORY_KIB` /
  `_ITERATIONS`; a stored hash verifies with the params it carries, so raising them never locks anyone out.
- **FR-002** Verification and reset tokens are 32 random bytes (hex), stored as
  **sha256 only**, single-use (`consumed_at`), expiring (`expires_at`). The
  plaintext exists only in the mail (and in the `lde`/`dev` debug body, FR-011).
- **FR-003** Email is trimmed and lower-cased before every lookup; one credential per address.
- **FR-004** While `SPOOL_HUB_AUTH_NATIVE_VERIFY_REQUIRED` (default `true`) a
  credential cannot sign in until verified. The flag may be `false` only in
  `lde` (boot refuses it in dev/prd). Independently of the flag, the
  `Registrar` is called **only for a verified credential**: it treats
  `Identity.Email` as verified and matches invites on it (HUMANS, 2026-09-19),
  so an unverified login (lde, flag off) gets a session with no `hum` claim,
  which the view door refuses.
- **FR-005** Enumeration safety: `register` and `forgot` always answer
  the same status whatever the address; `login` answers one `401` for unknown
  email, no password and wrong password, and burns one argon2 hash on the
  unknown-email path so timing does not tell them apart.
- **FR-006** Rate limits, two layers (donor spec 100 T023/T024):
  (a) **per account, in the database**: at most one verification or reset mail
  per 60 s and 5 per 24 h per credential — refusals are the same `204`;
  (b) **per client IP, in process**, decided **before** any lookup, answering
  `429 rate_limited` with `Retry-After`: login 30/15 min per IP;
  register/forgot/reset/verify 10/15 min per IP. The per-email login
  ceiling is FR-006b below. The client IP is the
  `SPOOL_HUB_TRUSTED_PROXY_HOPS`-th `X-Forwarded-For` entry from the right
  (0 = TCP peer; OQ-N6). One value for every per-IP limit (017 FR-SEC-006);
  the native-only `SPOOL_HUB_AUTH_NATIVE_TRUSTED_PROXY_HOPS` is retired and
  the hub refuses to boot when it disagrees (`cmd/spool/hub.go`).
- **FR-006b** The per-email login ceiling is **in the database** (rdb 0311
  `native_login_failures`, SPL-6182 defect 5), so every hub instance counts
  the same and an operator can clear it without a redeploy. Only a WRONG
  sign-in counts (an unknown email counts like a known one, so the lockout
  enumerates nothing); a right password counts nothing. Before the
  credential is read, the hub counts the email's attempts in the last
  `SPOOL_HUB_AUTH_NATIVE_RATE_WINDOW` (15 min) and claims this one in the
  same step (one transaction under a per-email lock): 10 from the caller's
  address, or 100 from all addresses, answer `429 rate_limited` with
  `Retry-After`, so in a burst of overlapping wrong sign-ins the 11th is a
  429 too. A right password takes its claim back. A stranger's guesses from
  their address therefore never lock the owner out from theirs. A store that
  cannot claim answers `503 unavailable` (fail closed); one that cannot take
  a right password's claim back leaves it counted. Every claim prunes the
  rows past the window. Operator clear:
  `spool hub-clear-lockout --email <addr>` (`do_spl_native_lockout_clear`,
  dry run by default; prd needs `OWNER_GO`), which drops the address's rows
  from every client address. The password-change ceiling stays in process.
- **FR-006c** Operator paths leave a working credential (SPL-6182).
  `spool hub-provision-member --password-stdin` (`do_spl_tenant_member_add
  CREATE_HUMAN=1 PASSWORD_FILE=`) writes the password and marks the email
  verified also when the address already holds a credential (an earlier
  register that never confirmed); a replaced credential ends the human's
  sessions. Its JSON says what changed: `member_added`, `credential`
  (`none` | `created` | `replaced`), `email_verified_now`,
  `sessions_revoked`. `spool hub-reset-password` marks the email verified
  too, as the self-service reset does.
- **FR-006d** A password set on a **test account of ours** can be undone
  (SPL-9421). `spool hub-native-credential-restore --mode
  snapshot|rehearse|restore --human HUM-<n> --file <path>`
  (`do_spl_native_credential_restore`, dry run by default; prd needs
  `OWNER_GO`). `snapshot`, taken before the password is set, reads only and
  writes the account's rows to a new 0600 file. `rehearse` puts them back in
  one transaction, compares row for row and always rolls back; `restore`
  commits only when every row equals the snapshot, else rolls back and exits
  non-zero.
  - Rows: `human_identities`, `password_credentials`, `session_revocations`,
    and `humans.email` / `display_name`, which a sign-in fills when empty.
  - Refused in every mode, with no switch: an account with a membership
    outside `e2e` / `e2e-<x>`, or with none; an address another account
    carries too. Refused on rehearse and restore, before any write: a
    snapshot of another account, and one that names a credential, an identity
    or an address that is not already this account's own in the database.
  - Not undone: the sign-in's `member_activity` row (an audit record), a
    membership the password set added or an invite it accepted (so set the
    password in a workspace the account is already in), and the test's own
    session: a cookie is stateless, so it lives to its TTL. Sign out and
    throw it away.
  - Old sessions can come back: taking back the `session_revocations` row
    removes the cut-off the password set made, so a cookie of this account
    issued before it and still inside its TTL is valid again on every hub
    instance that starts after the restore (a running one keeps the cut-off
    in memory until the TTL or its restart).
  - Output holds table names, row counts and equal or not. The snapshot holds
    a hash and an email: delete it after the restore.
- **FR-007** Admission is the Registrar's (HUMANS, OQ-A3): the login hands it
  `Identity{Provider:"password", Subject:<lower-cased email>, Email}` plus the optional
  `tenant` from the body (HUMANS' key for a native account, rdb `0006` header,
  trunk `cf06dd5`). No native-only admission rule exists. The credential row is
  keyed `(provider, subject)` like `human_identities` but carries **no FK** to
  it: the identity row is created by the Registrar on the first admitted login,
  after the credential already exists (register → verify → login).
- **FR-008** The view door is unchanged: a native session reads a tenant only
  when `Membership` says yes (010 T013, `SessionForTenant`).
- **FR-009** Mutating routes require `Content-Type: application/json` (a
  cross-site form post cannot send it without a CORS preflight the hub does not grant).
- **FR-010** Mail goes through `internal/mail`: `SPOOL_HUB_MAIL_TRANSPORT` =
  `smtp` | `log` | `none` (default `none`). `smtp` requires host, port, from and
  (for a relay) user + password — **no default host in code**; the password is
  a Secret Manager slot. STARTTLS is **required** before AUTH on a non-loopback
  host (the donor's known bug). `log` records recipient-hash + template only, never the link.
  A send ends sent, failed or unknown (SPL-9389): unknown = the whole text was
  handed over and the relay's final answer never came, so the mail may have
  gone out. A QUIT that fails after the relay accepted is still sent. The hub
  logs unknown as the warning `auth.native_mail_outcome_unknown`, a failure as
  the error `auth.native_mail_send`, and sends neither again by itself.
- **FR-011** `SPOOL_HUB_AUTH_NATIVE_DEBUG_TOKENS=true` returns the plaintext
  token in the `register` / `forgot` body. Default off; opt-in for `lde`
  only (SPL-2157). In `dev` the hub drops the flag and logs
  `auth.native_debug_tokens_dropped` (it still boots: the hub deploy rolls
  only the image, the env is 030's); it **refuses to boot** with it in `prd`.
  The dev test tools that read the token use other paths since then
  (SPL-2411): `do_spl_dev_password_reset` sets the password with
  `spool hub-reset-password` through the Cloud SQL proxy as the env's SA;
  `do_spl_paid_owner_probe`, `do_spl_m3_e2e` / `do_spl_invite_e2e` (prd) and
  the WUI live proofs (`MAIL_TOKEN_CMD` = `do_spl_mail_verify_token`) read the
  verify mail of a relay plus-address over IMAP. lde keeps `debug_token`.
  `do_spl_native_auth_e2e` (SPL-6182) runs the whole native flow on dev or
  prd with no human step: register, the verify mail, verify (signed in),
  sign-in, a wrong password refused, forgot, the reset mail
  (`/reset-password` link), reset (signed in), the old password refused,
  sign-in with the new one. One PASS/FAIL line per step with the http code,
  the mail Message-ID and the served `/version`; each run leaves one
  tenant-less native credential for its fresh plus-address (no hub route
  erases a native credential yet; the run logs the address). prd runs are
  picked by hand, never scheduled. `NAE_MODE=wui` runs the same flow in the
  deployed WUI (`csi-spl-wui/tests/e2e/native-auth-live.proof.mjs`, headless
  Chrome) and saves a screenshot of each human-visible step;
  `NAE_CRED_FILE` keeps the account's address and password in one 0600 file
  for a person to inspect it.
  `do_spl_invite_native_e2e` (SPL-6286, owner HUM-10 msg 01649437) proves
  an invite accepted with email + password, no Google, in the deployed WUI:
  the hub invites a fresh relay plus-address to a test workspace (dev, or
  prd `e2e` / `e2e-*` or a listed test workspace (`spl_test_workspaces`)
  only; t1 refused) through `POST /v1/operator/invites`,
  then headless Chrome opens the invite mail's link, signs up on that page
  (Create account, the address pre-filled from `login_hint`), confirms from
  the verify mail (signed in, landed in the invited workspace) and signs in
  again from the link; a wrong password is refused. Step 9 reads the hub
  rows back (`do_spl_hub_member_list`, read-only): the invite's
  `accepted_at` and the membership in the invited role, for the human the
  session named. The invitee stays a member; the run logs its plus tag and
  address digest for the clean-up. The verify mail admits the invite with no
  `?tenant=` (`registerLanding`, SPL-1230). A password sign-up on an address
  that already has a verified Google, Facebook, LinkedIn, Microsoft or xAI
  identity joins THAT human, not a new one: `findHuman` links a new
  identity to the human of the same provider-verified address (CLE-3451
  defect 2; `TestHumansAdmitLinksVerifiedAddress`).
- **FR-012** Fail closed: with verification required and no way to deliver
  the link (transport `none`, and no debug tokens) `register` answers
  `503 email_delivery_unavailable` instead of creating an unusable credential.
- **FR-013** Native sign-in is **off** unless `SPOOL_HUB_AUTH_NATIVE_ENABLED=true`;
  off → the native routes are not mounted (404). ON in dev and prd
  (`SPOOL_HUB_AUTH_NATIVE_ENABLED: "true"`; prd `097e228`, T015; OQ-N1).
- **FR-014** No password, hash, token or full email in any log line; emails are
  logged as the 010 `digest()`.
- **FR-015** Pre-account takeover is closed (found while porting; the donor
  has it). Someone may register another person's address first. So: (a) a
  verification token stores the argon2id hash of the password of the
  `register` call that minted it, and consuming it installs that hash;
  (b) issuing a verification token retires every older live one, so only the
  newest link verifies; (c) there is no password-less resend. A squatter's
  password therefore never becomes active on an address whose owner
  registered after them. Residual: if the squatter registers again **after**
  the owner, the newest link (in the owner's inbox) carries the squatter's
  password; clicking it and failing to sign in leads the owner to `forgot`,
  whose reset replaces the password. Control: `TestNativePreAccountTakeover`.

## 4. Controls (tests that must refuse)

| control | test |
|---|---|
| wrong password refused, same 401 as unknown email | `TestNativeLoginWrongPasswordAndUnknownEmailSame401` |
| reused reset token refused | `TestNativeResetTokenSingleUse` |
| expired reset token refused | `TestNativeResetTokenExpired` |
| unverified email cannot log in | `TestNativeLoginUnverifiedRefused` |
| non-member refused by the view door | `TestNativeSessionNonMemberRefusedByDoor` |
| Registrar refusal = no session | `TestNativeLoginRegistrarRefuses` |
| unverified email never reaches the Registrar (invite claim) | `TestNativeUnverifiedNeverReachesRegistrar` |
| enumeration-safe register/forgot | `TestNativeRegisterEnumerationSafe`, `TestNativeForgotEnumerationSafe` |
| pre-account takeover (FR-015) | `TestNativePreAccountTakeover` |
| CredStore semantics on memory **and Postgres** | `TestCredStoreContract/{memory,postgres}` (postgres in `hub-pg.tst.sh`) |
| rate limits (both layers) | `TestNativeLoginRateLimited`, `TestNativeForgotAccountFloor` |
| debug tokens refused in prd | `TestNativeConfigFailFast` |
| no STARTTLS → no credentials sent | `TestSMTPRefusesAuthWithoutTLS` |
| SMTP dials IPv4 first, any address only if that fails (SPL-4491: an IPv6 STARTTLS timeout failed the prd preflight); Send and the preflight share the dial | `TestPreflightAndSendPreferIPv4`, `TestDialFallsBackWithoutIPv4` |

## 5. Open questions (owner)

- **OQ-N1 — native sign-in on prd. Answered (b): prd ON** (`097e228`, owner
  go, T015). Was: (a) ON in dev now, OFF in prd until a mail relay secret
  exists on prd and the owner says go; (b) ON in both at once.
- **OQ-N2 — sessions after a password change/reset.** (a) **recommended**:
  accept the stateless-session limit — other browsers keep their session until
  `SPOOL_HUB_AUTH_SESSION_TTL` (12 h); (b) add a per-credential `session_epoch`
  that the door checks (a store read per request). Implemented: (a).
- **OQ-N3 — admission at register time.** (a) **recommended**: anyone may hold
  a credential; admission to a tenant is decided at login by the Registrar (one
  policy, HUMANS OQ-A3); (b) require an invite token at `register`. Implemented: (a).
- **OQ-N4 — a social-only human adding a password.** (a) **recommended**: the
  person registers a password credential normally; because 0006 never links a
  new identity to an existing human by email alone (OQ-A3), it becomes a
  separate `HUM-*` unless an invite admits it; (b) a dedicated "add password"
  route behind a signed-in social session that links the identity to the same
  human. **(a) superseded by CLE-3451** (`5ebca8fb`, `internal/store/humans.go`
  `Admit`): a new identity joins the existing human when BOTH addresses are
  provider-verified, so a verified password credential on a verified social
  address is the same `HUM-*`; no (b) route was built.
- **OQ-N5 — prd mail relay. Answered (a): the relay**, per-env Secret
  Manager slot `csi-spl-hub-mail-smtp-password`; `SPOOL_HUB_MAIL_TRANSPORT:
  smtp` in dev and prd (prd `097e228`, T015; dev 010 T065). csi-rel relays
  through Google Workspace SMTP with an app password; (b) was a
  transactional provider.
- **OQ-N6 — client IP behind Cloud Run.** The per-IP limiter needs the real
  client address; behind Cloud Run (and a Hosting rewrite) the TCP peer is
  Google's front end, which would put every caller in one bucket.
  (a) **recommended**: measure the `X-Forwarded-For` shape
  (`do_spl_probe_client_ip`) and set `SPOOL_HUB_TRUSTED_PROXY_HOPS` (017
  FR-SEC-006; the native-only key is retired) per env in cnf;
  (b) drop the per-IP layer and keep only per-email + the DB floor.
  Partial: the knob, `SPOOL_HUB_TRUSTED_PROXY_HOPS: "0"` in `all.env.yaml`;
  missing: the measured per-env value.

<!-- version: 0.1.1 · updated: 2026-09-25 · last-edit: 2026-09-25T19:00:00Z -->

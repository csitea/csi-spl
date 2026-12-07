package auth

import (
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"os"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/csitea/csi-spl/spool-hub-api/internal/i18n"
)

// PgCredStore is the CredStore on rdb 0009 (password_credentials,
// email_verification_tokens, password_reset_tokens).
//
// LoginKey keys the hash of native_login_failures' subject and client_ip
// (rdb 0360): each is stored as hmac-sha256(LoginKey, value) hex, so the
// table holds no email and no address. Nil: derived from
// SPOOL_HUB_AUTH_SESSION_KEY, the secret every hub instance shares; with
// neither, the login-failure calls refuse rather than store plaintext.
type PgCredStore struct {
	Pool     *pgxpool.Pool
	LoginKey []byte
}

const labelLoginFailures = "spool-auth-login-failures-v1"

var errLoginKeyUnset = errors.New("auth: native_login_failures needs SPOOL_HUB_AUTH_SESSION_KEY (at least 32 bytes) to hash its subject and client_ip")

func (p PgCredStore) loginKey() ([]byte, error) {
	if len(p.LoginKey) > 0 {
		return p.LoginKey, nil
	}
	k := os.Getenv("SPOOL_HUB_AUTH_SESSION_KEY")
	if len(k) < minSessionKeyLen || isPlaceholder(k) {
		return nil, errLoginKeyUnset
	}
	return subkey(k, labelLoginFailures), nil
}

// loginHashes is the stored form of a subject and a client address.
func (p PgCredStore) loginHashes(subject, ip string) (string, string, error) {
	key, err := p.loginKey()
	if err != nil {
		return "", "", err
	}
	h := func(v string) string {
		m := hmac.New(sha256.New, key)
		m.Write([]byte(v))
		return hex.EncodeToString(m.Sum(nil))
	}
	return h(subject), h(ip), nil
}

// localeOrEmpty keeps rdb 0017's CHECK from ever refusing a register: an
// unsupported value is stored as NULL.
func localeOrEmpty(loc string) string {
	if i18n.IsSupported(loc) {
		return loc
	}
	return ""
}

var tokenTable = map[string]string{TokenVerify: "email_verification_tokens", TokenReset: "password_reset_tokens"}

func (p PgCredStore) CreateCredential(ctx context.Context, c Credential, now time.Time) (bool, error) {
	tag, err := p.Pool.Exec(ctx, `
		INSERT INTO password_credentials (provider, subject, password_hash, display_name, email_verified_at, created_at, updated_at, preferred_locale)
		VALUES ('password', $1, $2, NULLIF($3, ''), $4, $5, $5, NULLIF($6, ''))
		ON CONFLICT (provider, subject) DO NOTHING`,
		c.Subject, c.PasswordHash, c.DisplayName, c.EmailVerifiedAt, now, localeOrEmpty(c.Locale))
	if err != nil {
		return false, err
	}
	return tag.RowsAffected() == 1, nil
}

func (p PgCredStore) GetCredential(ctx context.Context, subject string) (Credential, error) {
	var c Credential
	err := p.Pool.QueryRow(ctx, `
		SELECT subject, password_hash, COALESCE(display_name, ''), email_verified_at, created_at, COALESCE(preferred_locale, '')
		  FROM password_credentials WHERE provider = 'password' AND subject = $1`, subject).
		Scan(&c.Subject, &c.PasswordHash, &c.DisplayName, &c.EmailVerifiedAt, &c.CreatedAt, &c.Locale)
	if errors.Is(err, pgx.ErrNoRows) {
		return Credential{}, ErrCredNotFound
	}
	return c, err
}

func (p PgCredStore) IssueToken(ctx context.Context, t TokenIssue) (bool, error) {
	table, ok := tokenTable[t.Kind]
	if !ok {
		return false, errors.New("auth: unknown token kind")
	}
	if t.Kind == TokenVerify && t.PwHash == "" {
		return false, errors.New("auth: verification token needs a password hash")
	}
	tx, err := p.Pool.Begin(ctx)
	if err != nil {
		return false, err
	}
	defer tx.Rollback(ctx) //nolint:errcheck
	// The credential row lock serialises concurrent issuers, so the floor is
	// exact across Cloud Run instances.
	var one int
	err = tx.QueryRow(ctx, `SELECT 1 FROM password_credentials WHERE provider = 'password' AND subject = $1 FOR UPDATE`,
		t.Subject).Scan(&one)
	if errors.Is(err, pgx.ErrNoRows) {
		return false, ErrCredNotFound
	}
	if err != nil {
		return false, err
	}
	var last *time.Time
	var today int
	if err := tx.QueryRow(ctx, `
		SELECT MAX(created_at), COUNT(*) FILTER (WHERE created_at > $2::timestamptz - interval '24 hours')
		  FROM `+table+` WHERE provider = 'password' AND subject = $1`, t.Subject, t.Now).Scan(&last, &today); err != nil {
		return false, err
	}
	if last != nil && t.Now.Sub(*last) < t.Floor.MinInterval {
		return false, nil
	}
	if t.Floor.MaxPerDay > 0 && today >= t.Floor.MaxPerDay {
		return false, nil
	}
	var err2 error
	if t.Kind == TokenVerify {
		// Only the newest link verifies (FR-015).
		if _, err := tx.Exec(ctx, `UPDATE email_verification_tokens SET consumed_at = $2
			WHERE provider = 'password' AND subject = $1 AND consumed_at IS NULL`, t.Subject, t.Now); err != nil {
			return false, err
		}
		_, err2 = tx.Exec(ctx, `INSERT INTO email_verification_tokens (token_hash, provider, subject, password_hash, created_at, expires_at)
			VALUES ($1, 'password', $2, $3, $4, $5)`, t.TokenHash, t.Subject, t.PwHash, t.Now, t.Expires)
	} else {
		_, err2 = tx.Exec(ctx, `INSERT INTO password_reset_tokens (token_hash, provider, subject, created_at, expires_at)
			VALUES ($1, 'password', $2, $3, $4)`, t.TokenHash, t.Subject, t.Now, t.Expires)
	}
	if err2 != nil {
		return false, err2
	}
	return true, tx.Commit(ctx)
}

func (p PgCredStore) ConsumeVerification(ctx context.Context, tokenHash string, now time.Time, accept func(pwHash string) bool) (string, error) {
	tx, err := p.Pool.Begin(ctx)
	if err != nil {
		return "", err
	}
	defer tx.Rollback(ctx) //nolint:errcheck
	var subject, pwHash string
	var expires time.Time
	var consumed, verified *time.Time
	err = tx.QueryRow(ctx, `
		SELECT t.subject, t.password_hash, t.expires_at, t.consumed_at, c.email_verified_at
		  FROM email_verification_tokens t
		  JOIN password_credentials c ON c.provider = t.provider AND c.subject = t.subject
		 WHERE t.token_hash = $1
		   FOR UPDATE OF t, c`, tokenHash).Scan(&subject, &pwHash, &expires, &consumed, &verified)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", ErrTokenInvalid
	}
	if err != nil {
		return "", err
	}
	if verified != nil {
		return "", nil
	}
	if consumed != nil {
		return "", ErrTokenInvalid
	}
	if !expires.After(now) {
		return "", ErrTokenExpired
	}
	if !accept(pwHash) {
		return "", ErrVerifyPasswordMismatch
	}
	if _, err := tx.Exec(ctx, `UPDATE password_credentials SET email_verified_at = $2, password_hash = $3, updated_at = $2
		WHERE provider = 'password' AND subject = $1`, subject, now, pwHash); err != nil {
		return "", err
	}
	if _, err := tx.Exec(ctx, `UPDATE email_verification_tokens SET consumed_at = $2
		WHERE provider = 'password' AND subject = $1 AND consumed_at IS NULL`, subject, now); err != nil {
		return "", err
	}
	return subject, tx.Commit(ctx)
}

func (p PgCredStore) ConsumeReset(ctx context.Context, tokenHash, newHash string, now time.Time) (string, error) {
	tx, err := p.Pool.Begin(ctx)
	if err != nil {
		return "", err
	}
	defer tx.Rollback(ctx) //nolint:errcheck
	var subject string
	err = tx.QueryRow(ctx, `
		SELECT subject FROM password_reset_tokens
		 WHERE token_hash = $1 AND consumed_at IS NULL AND expires_at > $2
		   FOR UPDATE`, tokenHash, now).Scan(&subject)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", ErrTokenInvalid
	}
	if err != nil {
		return "", err
	}
	if _, err := tx.Exec(ctx, `UPDATE password_credentials
		SET password_hash = $2, email_verified_at = COALESCE(email_verified_at, $3), updated_at = $3
		WHERE provider = 'password' AND subject = $1`, subject, newHash, now); err != nil {
		return "", err
	}
	if _, err := tx.Exec(ctx, `UPDATE password_reset_tokens SET consumed_at = $2
		WHERE provider = 'password' AND subject = $1 AND consumed_at IS NULL`, subject, now); err != nil {
		return "", err
	}
	return subject, tx.Commit(ctx)
}

func (p PgCredStore) SetPassword(ctx context.Context, subject, newHash string, now time.Time) error {
	tag, err := p.Pool.Exec(ctx, `UPDATE password_credentials SET password_hash = $2, updated_at = $3
		WHERE provider = 'password' AND subject = $1`, subject, newHash, now)
	if err != nil {
		return err
	}
	if tag.RowsAffected() == 0 {
		return ErrCredNotFound
	}
	return nil
}

func (p PgCredStore) TouchLogin(ctx context.Context, subject string, now time.Time) error {
	_, err := p.Pool.Exec(ctx, `UPDATE password_credentials SET last_login_at = $2
		WHERE provider = 'password' AND subject = $1`, subject, now)
	return err
}

// LoginFailures counts in rdb 0311 native_login_failures (FR-006b), by the
// hashed subject and address (rdb 0360).
func (p PgCredStore) LoginFailures(ctx context.Context, subject, ip string, since time.Time) (fromIP, all int, err error) {
	if subject, ip, err = p.loginHashes(subject, ip); err != nil {
		return 0, 0, err
	}
	err = p.Pool.QueryRow(ctx, `SELECT count(*) FILTER (WHERE client_ip = $2), count(*)
		FROM native_login_failures WHERE subject = $1 AND failed_at >= $3`, subject, ip, since).Scan(&fromIP, &all)
	return fromIP, all, err
}

// ClaimLoginAttempt counts and inserts in one transaction under a
// per-subject advisory lock (seed 308), so overlapping sign-ins on any
// instance queue on the count and the 11th sees the ten before it (R7 W1).
// The prune of every row older than since rides in the same transaction,
// so the table holds at most one window of attempts.
func (p PgCredStore) ClaimLoginAttempt(ctx context.Context, subject, ip string, now, since time.Time, perIP, perAll int) (bool, error) {
	subject, ip, err := p.loginHashes(subject, ip)
	if err != nil {
		return false, err
	}
	tx, err := p.Pool.Begin(ctx)
	if err != nil {
		return false, err
	}
	defer tx.Rollback(ctx) //nolint:errcheck
	if _, err := tx.Exec(ctx, `SELECT pg_advisory_xact_lock(hashtextextended($1, 308))`, subject); err != nil {
		return false, err
	}
	if _, err := tx.Exec(ctx, `DELETE FROM native_login_failures WHERE failed_at < $1`, since); err != nil {
		return false, err
	}
	var fromIP, all int
	if err := tx.QueryRow(ctx, `SELECT count(*) FILTER (WHERE client_ip = $2), count(*)
		FROM native_login_failures WHERE subject = $1 AND failed_at >= $3`, subject, ip, since).Scan(&fromIP, &all); err != nil {
		return false, err
	}
	if fromIP >= perIP || all >= perAll {
		return false, tx.Commit(ctx)
	}
	if _, err := tx.Exec(ctx, `INSERT INTO native_login_failures (subject, client_ip, failed_at)
		VALUES ($1, $2, $3)`, subject, ip, now); err != nil {
		return false, err
	}
	return true, tx.Commit(ctx)
}

// ReleaseLoginAttempt deletes one row the claim inserted (rows with the
// same subject, address and instant are interchangeable).
func (p PgCredStore) ReleaseLoginAttempt(ctx context.Context, subject, ip string, at time.Time) error {
	subject, ip, err := p.loginHashes(subject, ip)
	if err != nil {
		return err
	}
	_, err = p.Pool.Exec(ctx, `DELETE FROM native_login_failures WHERE ctid = (
		SELECT ctid FROM native_login_failures
		 WHERE subject = $1 AND client_ip = $2 AND failed_at = $3 LIMIT 1)`, subject, ip, at)
	return err
}

// ClearLoginFailures deletes the subject's rows of rdb 0311 (by its hash).
func (p PgCredStore) ClearLoginFailures(ctx context.Context, subject string) (int, error) {
	subject, _, err := p.loginHashes(subject, "")
	if err != nil {
		return 0, err
	}
	tag, err := p.Pool.Exec(ctx, `DELETE FROM native_login_failures WHERE subject = $1`, subject)
	return int(tag.RowsAffected()), err
}

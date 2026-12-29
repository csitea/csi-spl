package action

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	"path/filepath"
	"slices"
	"sort"
	"strings"
	"time"

	"filippo.io/age"
	"filippo.io/age/armor"

	"github.com/csitea/csi-spl/spool-hub-api/internal/config"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hubclient"
	"github.com/csitea/csi-spl/spool-hub-api/internal/keydesk"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// The Auth Replicator's box side (SPL-7854, spec 058 "Auth Replicator"):
// the verbs behind `spool auth-replica enroll|recipients|publish|fetch`, each one
// lane op on a one-shot role=cli session signed by this box's key.
//
// A sign-in travels as a bundle: the files of one directory (relative
// paths, regular files only), packed as JSON, sealed with age to every
// recipient the hub listed, ASCII-armored. publish packs and seals here, so
// the hub only ever holds ciphertext; fetch opens it with this box's desk
// identity (the key its pin's box_x25519 names) and writes the files under a
// directory, 0600 (directories 0700). Neither verb prints, logs or returns a
// byte of the files: names, counts, the account label and times at most.

// AuthReplicaBundleMax caps a packed bundle (well under the hub's 256 KiB).
const AuthReplicaBundleMax = 128 << 10

// authReplicaBundle is the plaintext a sealed copy holds.
type authReplicaBundle struct {
	V     int               `json:"v"`
	Kind  string            `json:"kind"`
	Files map[string][]byte `json:"files"` // relative path -> content
}

// AuthReplicaArgs is one call of an Auth Replicator verb.
type AuthReplicaArgs struct {
	Kind         string
	Dir          string    // publish: the files to send; fetch: where they land
	AccountLabel string    // publish: acct-<8 hex>
	ExpiresAt    time.Time // publish: the sign-in's expiry
	// SignedInAt (publish): a human signed in on this box then; zero = a
	// renewal. BaseGen: the stored sign-in generation the box last saw
	// before it (SPL-8158, the newest login wins).
	SignedInAt time.Time
	BaseGen    int64
	// Boxes (publish): nil = seal to every other live trusted box; else only
	// to these of them, so a box trusted with one kind never opens another
	// (SPL-9953). Empty, or an empty name in it = refused.
	Boxes []string
	Hub   *hubclient.Client
}

func (in AuthReplicaArgs) hub(cfg *config.Config) *hubclient.Client {
	if in.Hub != nil {
		return in.Hub
	}
	return hubclient.New(cfg)
}

func (in AuthReplicaArgs) check(cfg *config.Config) error {
	if cfg.HubURL == "" {
		return errors.New("the auth replica needs hub mode ($SPOOL_HUB_URL is not set)")
	}
	if !store.ValidAuthReplicaKind(in.Kind) {
		return fmt.Errorf("--kind must match %s", store.AuthReplicaKindRe)
	}
	return nil
}

// AuthReplicaEnrollResult is what enroll reports: never the key.
type AuthReplicaEnrollResult struct {
	State string `json:"state"` // enrolled | unchanged
}

// AuthReplicaEnroll registers this box's desk recipient with the hub, so the
// other trusted boxes can seal to it (a shared box's join sends none). It
// makes the desk identity (0600) when the box has none; only the public
// recipient leaves the box.
func AuthReplicaEnroll(ctx context.Context, cfg *config.Config, in AuthReplicaArgs) (AuthReplicaEnrollResult, error) {
	var res AuthReplicaEnrollResult
	if err := in.check(cfg); err != nil {
		return res, err
	}
	if err := os.MkdirAll(cfg.HubDir(), 0o700); err != nil {
		return res, errors.New("the desk key directory cannot be made")
	}
	id, err := keydesk.LoadOrCreateIdentity(keydesk.IdentityPath(cfg.HubDir()))
	if err != nil {
		return res, errors.New("the desk identity is not usable: it must be an age key of mode 0600")
	}
	row, _ := json.Marshal(wire.AuthReplicaEnroll{Recipient: id.Recipient().String()})
	raw, err := in.hub(cfg).Lane(ctx, wire.AuthReplicaOpEnroll, "", row)
	if err != nil {
		return res, err
	}
	if json.Unmarshal(raw, &res) != nil || (res.State != "enrolled" && res.State != "unchanged") {
		return AuthReplicaEnrollResult{}, errors.New("hub answer is not an enrollment")
	}
	return res, nil
}

// AuthReplicaRecipients asks the hub which boxes to seal kind to: every
// other live trusted box (this box must be one), and the stored copy's
// account and expiry.
func AuthReplicaRecipients(ctx context.Context, cfg *config.Config, in AuthReplicaArgs) (wire.AuthReplicaRecipients, error) {
	var out wire.AuthReplicaRecipients
	if err := in.check(cfg); err != nil {
		return out, err
	}
	row, _ := json.Marshal(map[string]string{"kind": in.Kind})
	raw, err := in.hub(cfg).Lane(ctx, wire.AuthReplicaOpRecipients, "", row)
	if err != nil {
		return out, err
	}
	if err := json.Unmarshal(raw, &out); err != nil || out.Kind != in.Kind {
		return out, fmt.Errorf("hub answer is not auth replica recipients for %s", in.Kind)
	}
	return out, nil
}

// AuthReplicaPublishResult is what publish reports: never a file byte.
type AuthReplicaPublishResult struct {
	Kind        string   `json:"kind"`
	State       string   `json:"state"` // published | no_replicas
	SealedTo    []string `json:"sealed_to"`
	Unenrolled  []string `json:"unenrolled"`
	Files       int      `json:"files"`
	PublishedAt string   `json:"published_at,omitempty"`
	SigninGen   int64    `json:"signin_gen,omitempty"`
}

// authReplicaOnly keeps the recipients whose box is in boxes; nil = all.
func authReplicaOnly(rc []wire.AuthReplicaRecipient, boxes []string) []wire.AuthReplicaRecipient {
	if boxes == nil {
		return rc
	}
	return slices.DeleteFunc(slices.Clone(rc), func(r wire.AuthReplicaRecipient) bool {
		return !slices.Contains(boxes, r.Box)
	})
}

// AuthReplicaPublish seals in.Dir's files to every other live trusted box
// (in.Boxes: only to those of them) and stores the sealed copy; the hub refuses what this box's role may not
// store (no_blob, other_account, not_newer). No such box =
// state no_replicas, nothing sent.
func AuthReplicaPublish(ctx context.Context, cfg *config.Config, in AuthReplicaArgs) (AuthReplicaPublishResult, error) {
	res := AuthReplicaPublishResult{Kind: in.Kind, SealedTo: []string{}}
	if err := in.check(cfg); err != nil {
		return res, err
	}
	if !store.ValidAccountLabel(in.AccountLabel) || in.ExpiresAt.IsZero() {
		return res, errors.New("--account must be acct-<8 hex> and --expires-at a time")
	}
	if in.BaseGen < 0 || (in.BaseGen != 0 && in.SignedInAt.IsZero()) {
		return res, errors.New("--base-gen is a generation and comes with --signed-in-at")
	}
	if in.Boxes != nil && (len(in.Boxes) == 0 || slices.Contains(in.Boxes, "")) {
		return res, errors.New("--boxes must name the boxes to seal to: an empty list or name seals to nobody")
	}
	plain, n, err := packAuthReplica(in.Kind, in.Dir)
	if err != nil {
		return res, err
	}
	res.Files = n
	rc, err := AuthReplicaRecipients(ctx, cfg, in)
	if err != nil {
		return res, err
	}
	res.Unenrolled = rc.Unenrolled
	rc.Recipients = authReplicaOnly(rc.Recipients, in.Boxes)
	if len(rc.Recipients) == 0 {
		res.State = "no_replicas"
		return res, nil
	}
	sealed, keys, err := sealAuthReplica(plain, rc.Recipients)
	if err != nil {
		return res, err
	}
	for _, r := range rc.Recipients {
		res.SealedTo = append(res.SealedTo, r.Box)
	}
	put := wire.AuthReplicaPut{Kind: in.Kind, Sealed: sealed, Recipients: keys,
		AccountLabel: in.AccountLabel, ExpiresAt: in.ExpiresAt.UTC().Format(time.RFC3339)}
	if !in.SignedInAt.IsZero() {
		put.SignedInAt, put.BaseGen = in.SignedInAt.UTC().Format(time.RFC3339), in.BaseGen
	}
	row, _ := json.Marshal(put)
	raw, err := in.hub(cfg).Lane(ctx, wire.AuthReplicaOpPut, "", row)
	if err != nil {
		return res, err
	}
	var ans struct {
		PublishedAt string `json:"published_at"`
		SigninGen   int64  `json:"signin_gen"`
	}
	if json.Unmarshal(raw, &ans) != nil || ans.PublishedAt == "" {
		return res, errors.New("hub answer to the publish is not {kind, published_at}")
	}
	res.State, res.PublishedAt, res.SigninGen = "published", ans.PublishedAt, ans.SigninGen
	return res, nil
}

// packAuthReplica is dir's regular files as a bundle, and their count.
func packAuthReplica(kind, dir string) ([]byte, int, error) {
	if dir == "" {
		return nil, 0, errors.New("--dir is required")
	}
	b := authReplicaBundle{V: 1, Kind: kind, Files: map[string][]byte{}}
	err := filepath.WalkDir(dir, func(p string, d fs.DirEntry, err error) error {
		if err != nil || d.IsDir() {
			return err
		}
		if !d.Type().IsRegular() {
			return fmt.Errorf("%s is not a regular file", d.Name())
		}
		rel, err := filepath.Rel(dir, p)
		if err != nil {
			return err
		}
		c, err := os.ReadFile(p) // #nosec G304 -- the caller's own sign-in directory
		b.Files[filepath.ToSlash(rel)] = c
		return err
	})
	if err != nil {
		return nil, 0, fmt.Errorf("reading the sign-in directory: %w", err)
	}
	if len(b.Files) == 0 {
		return nil, 0, errors.New("the sign-in directory holds no file")
	}
	raw, err := json.Marshal(b)
	if err == nil && len(raw) > AuthReplicaBundleMax {
		err = errors.New("the sign-in files are larger than 128 KiB")
	}
	return raw, len(b.Files), err
}

// sealAuthReplica seals plain to every recipient, armored; and the sorted keys.
func sealAuthReplica(plain []byte, rc []wire.AuthReplicaRecipient) (string, []string, error) {
	to := make([]age.Recipient, 0, len(rc))
	keys := make([]string, 0, len(rc))
	for _, r := range rc {
		x, err := age.ParseX25519Recipient(r.Recipient)
		if err != nil {
			return "", nil, fmt.Errorf("the hub listed a bad recipient for %s", r.Box)
		}
		to, keys = append(to, x), append(keys, r.Recipient)
	}
	var buf bytes.Buffer
	aw := armor.NewWriter(&buf)
	w, err := age.Encrypt(aw, to...)
	if err != nil {
		return "", nil, err
	}
	if _, err := w.Write(plain); err != nil {
		return "", nil, err
	}
	if err := w.Close(); err != nil {
		return "", nil, err
	}
	if err := aw.Close(); err != nil {
		return "", nil, err
	}
	sort.Strings(keys)
	return buf.String(), keys, nil
}

// AuthReplicaFetchResult is what fetch reports: never a file byte.
type AuthReplicaFetchResult struct {
	Kind         string   `json:"kind"`
	AccountLabel string   `json:"account_label"`
	ExpiresAt    string   `json:"expires_at"`
	PublishedAt  string   `json:"published_at"`
	SigninGen    int64    `json:"signin_gen,omitempty"`
	SignedInAt   string   `json:"signed_in_at,omitempty"`
	Files        []string `json:"files"`
}

// AuthReplicaFetch fetches kind's sealed copy, opens it with this box's
// desk identity and writes its files under in.Dir (which must exist and be
// 0700): each 0600, through a temp file and a rename.
func AuthReplicaFetch(ctx context.Context, cfg *config.Config, in AuthReplicaArgs) (AuthReplicaFetchResult, error) {
	var res AuthReplicaFetchResult
	if err := in.check(cfg); err != nil {
		return res, err
	}
	if st, err := os.Stat(in.Dir); err != nil || !st.IsDir() || st.Mode().Perm()&0o077 != 0 {
		return res, errors.New("--dir must be an existing directory of mode 0700")
	}
	id, err := loadDeskIdentity(keydesk.IdentityPath(cfg.HubDir()))
	if err != nil {
		return res, err
	}
	row, _ := json.Marshal(map[string]string{"kind": in.Kind})
	raw, err := in.hub(cfg).Lane(ctx, wire.AuthReplicaOpGet, "", row)
	if err != nil {
		return res, err
	}
	var c wire.AuthReplicaSealedCopy
	if json.Unmarshal(raw, &c) != nil || c.Kind != in.Kind || c.Sealed == "" {
		return res, errors.New("hub answer is not a sealed copy")
	}
	b, err := openAuthReplica(id, c.Sealed)
	if err != nil {
		return res, err
	}
	if b.Kind != in.Kind {
		return res, errors.New("the sealed copy is of another kind")
	}
	names, err := writeAuthReplica(in.Dir, b.Files)
	if err != nil {
		return res, err
	}
	return AuthReplicaFetchResult{Kind: c.Kind, AccountLabel: c.AccountLabel, ExpiresAt: c.ExpiresAt, PublishedAt: c.PublishedAt,
		SigninGen: c.SigninGen, SignedInAt: c.SignedInAt, Files: names}, nil
}

// loadDeskIdentity reads the desk identity; never makes one (a new key
// would not be the one the pin names).
func loadDeskIdentity(path string) (age.Identity, error) {
	st, err := os.Stat(path)
	if err != nil {
		return nil, errors.New("this box has no desk identity: join it to the hub first")
	}
	if st.Mode().Perm()&0o077 != 0 {
		return nil, errors.New("the desk identity must be mode 0600")
	}
	raw, err := os.ReadFile(path) // #nosec G304 -- the box's own desk state file
	if err != nil {
		return nil, err
	}
	id, err := age.ParseX25519Identity(strings.TrimSpace(string(raw)))
	if err != nil {
		return nil, errors.New("the desk identity does not parse")
	}
	return id, nil
}

// openAuthReplica opens an armored sealed copy into its bundle.
func openAuthReplica(id age.Identity, sealed string) (authReplicaBundle, error) {
	var b authReplicaBundle
	r, err := age.Decrypt(armor.NewReader(strings.NewReader(sealed)), id)
	if err != nil {
		return b, errors.New("the sealed copy does not open with this box's desk key (stale_key)")
	}
	raw, err := io.ReadAll(io.LimitReader(r, AuthReplicaBundleMax+1))
	if err != nil || len(raw) > AuthReplicaBundleMax {
		return b, errors.New("the sealed copy does not read")
	}
	if json.Unmarshal(raw, &b) != nil || b.V != 1 || len(b.Files) == 0 {
		return b, errors.New("the sealed copy is not a sign-in bundle")
	}
	return b, nil
}

// writeAuthReplica writes files under dir; a path that leaves dir is refused
// before anything is written. It answers the sorted names.
func writeAuthReplica(dir string, files map[string][]byte) ([]string, error) {
	names := make([]string, 0, len(files))
	for n := range files {
		c := filepath.Clean(filepath.FromSlash(n))
		if n == "" || filepath.IsAbs(c) || c == "." || c == ".." || strings.HasPrefix(c, ".."+string(filepath.Separator)) {
			return nil, fmt.Errorf("the sealed copy names a path outside the directory")
		}
		names = append(names, n)
	}
	sort.Strings(names)
	for _, n := range names {
		p := filepath.Join(dir, filepath.FromSlash(n))
		if err := os.MkdirAll(filepath.Dir(p), 0o700); err != nil {
			return nil, err
		}
		tmp := p + ".tmp-auth-replica"
		os.Remove(tmp) //nolint:errcheck // a leftover keeps its own mode on a rewrite
		if err := os.WriteFile(tmp, files[n], 0o600); err != nil {
			return nil, err
		}
		if err := os.Rename(tmp, p); err != nil {
			os.Remove(tmp) //nolint:errcheck
			return nil, err
		}
	}
	return names, nil
}

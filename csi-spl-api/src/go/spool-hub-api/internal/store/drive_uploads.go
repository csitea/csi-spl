package store

import (
	"context"
	"errors"
	"regexp"
	"slices"
	"strings"
	"sync"
	"time"
	"unicode/utf8"

	uuid "github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// Drive uploads: a workspace's queue and record of posted files copied to
// its Google Drive (spec 194 v0.2 sections 5 and 7, build row B3, SPL-9141;
// rdb 0416). The hub queues a row (row B4: a post in a channel of cnf
// drive.auto_channels, or "Save to Drive"), the desk worker claims it,
// routes and uploads it (row B6) and reports the result. Every state change
// also appends one drive_upload_events row in the same transaction.
//
// Idempotence (section 5): one row per (workspace, file_id, folder_id),
// file_id being the sha256 of the bytes and a NULL folder (not yet routed)
// one value: a second queue of the same file is a no-op that answers the
// row already there, and a report or requeue that would route a row onto a
// folder another row of the same file holds is ErrDriveUploadExists.

// The states of a drive upload (rdb 0416 drive_uploads.state).
const (
	DriveStateQueued = "queued"
	DriveStateDone   = "done"
	DriveStateNoop   = "noop"
	DriveStateFailed = "failed"
	DriveStateAsked  = "asked"
)

// The triggers of a drive upload (spec 194 section 5).
const (
	DriveTriggerAuto   = "auto"
	DriveTriggerAction = "action"
)

// DriveClaimLease is how long a claim holds a queued row: a worker that
// claimed and never reported loses the row to the next claim after it.
const DriveClaimLease = 10 * time.Minute

// The drive upload refusals, each mapped by the hub (row B4).
var (
	ErrDriveUploadBad    = errors.New("store: drive upload field invalid")
	ErrDriveUploadState  = errors.New("store: drive upload is not in a state that allows this")
	ErrDriveUploadExists = errors.New("store: an upload of that file to that folder exists")
)

// DriveUpload is one drive_uploads row. "" and 0 are SQL NULL for the
// optional fields; ClaimedAt is zero when no worker holds the row.
type DriveUpload struct {
	UploadID    string
	FileID      string // the blob id, the sha256 of the posted bytes
	SHA256      string // the bytes this row put in Drive ("" on queue = FileID)
	Name        string // the posted file name
	Bytes       int64
	Trigger     string // auto | action
	RequestedBy string // HUM-n or a box, resolved by the hub
	ChannelID   string
	TaskID      string
	MsgID       string
	FolderID    string
	DriveFileID string
	DriveName   string // YYYY-MM-DD_<type>_<counterparty>.<ext> (Q5 = A)
	Revision    int
	State       string
	Error       string
	ClaimedBy   string
	ClaimedAt   time.Time
	CreatedAt   time.Time
	UpdatedAt   time.Time
}

// DriveReport is a worker's result for the row it claimed.
type DriveReport struct {
	State       string // done | noop | failed | asked
	FolderID    string // "" keeps the row's folder
	DriveFileID string
	DriveName   string
	Revision    int
	Error       string
}

// DriveUploadEvent is one drive_upload_events row.
type DriveUploadEvent struct {
	Action      string // queue | claim | report | requeue
	State       string
	Actor       string
	At          time.Time
	FolderID    string
	DriveFileID string
	Revision    int
	Error       string
}

// DriveUploadStore is the drive upload half of the store contract. A
// driver that does not implement it keeps no uploads (the hub answers 501).
type DriveUploadStore interface {
	// QueueDriveUpload files u in state queued (UploadID minted when "").
	// created is false when a row of the same file and folder exists:
	// that row is answered and nothing is written.
	QueueDriveUpload(ctx context.Context, tenant string, u DriveUpload, now time.Time) (DriveUpload, bool, error)
	// GetDriveUpload is one row; ErrNotFound when tenant has none.
	GetDriveUpload(ctx context.Context, tenant, id string) (DriveUpload, error)
	// ListDriveUploads is tenant's rows, oldest first, of state ("" = all).
	ListDriveUploads(ctx context.Context, tenant, state string, limit int) ([]DriveUpload, error)
	// ClaimDriveUpload hands worker the oldest queued row no live claim
	// holds; ErrNotFound when none.
	ClaimDriveUpload(ctx context.Context, tenant, worker string, now time.Time) (DriveUpload, error)
	// ReportDriveUpload stores worker's result for the row it claimed:
	// ErrDriveUploadState unless the row is queued and claimed by worker.
	ReportDriveUpload(ctx context.Context, tenant, id, worker string, r DriveReport, now time.Time) (DriveUpload, error)
	// RequeueDriveUpload puts an asked or failed row back in the queue,
	// on folderID when given (the owner's answer, Q4 = A).
	RequeueDriveUpload(ctx context.Context, tenant, id, actor, folderID string, now time.Time) (DriveUpload, error)
	// DriveUploadEvents is one row's audit, oldest first.
	DriveUploadEvents(ctx context.Context, tenant, id string) ([]DriveUploadEvent, error)
}

var (
	driveHexRx    = regexp.MustCompile(`^[0-9a-f]{64}$`)
	driveIDRx     = regexp.MustCompile(`^[A-Za-z0-9_-]{1,200}$`)
	driveUUIDRx   = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)
	driveStatesRx = regexp.MustCompile(`^(queued|done|noop|failed|asked)$`)
)

// driveTextOK: s is 1..max characters (rdb 0416's char_length CHECKs).
func driveTextOK(s string, maxLen int) bool {
	n := utf8.RuneCountInString(s)
	return n >= 1 && n <= maxLen
}

// driveOptOK: s is "" or matches rx.
func driveOptOK(s string, rx *regexp.Regexp) bool { return s == "" || rx.MatchString(s) }

// checkDriveActor refuses an empty or over-long worker or actor id.
func checkDriveActor(tenant, actor string) error {
	if err := checkTenant(tenant); err != nil {
		return err
	}
	if strings.TrimSpace(actor) == "" || !driveTextOK(actor, 200) {
		return ErrDriveUploadBad
	}
	return nil
}

// newDriveUpload validates a queue request and fills its defaults: a new
// UploadID, SHA256 = FileID, state queued, no claim, no result.
func newDriveUpload(tenant string, u DriveUpload, now time.Time) (DriveUpload, error) {
	if err := checkDriveActor(tenant, u.RequestedBy); err != nil {
		return u, err
	}
	if u.UploadID == "" {
		u.UploadID = uuid.New()
	}
	if u.SHA256 == "" {
		u.SHA256 = u.FileID
	}
	ok := driveUUIDRx.MatchString(u.UploadID) && driveHexRx.MatchString(u.FileID) && driveHexRx.MatchString(u.SHA256) &&
		driveTextOK(u.Name, 1024) && u.Bytes >= 0 && (u.Trigger == DriveTriggerAuto || u.Trigger == DriveTriggerAction) &&
		(u.ChannelID == "" || driveTextOK(u.ChannelID, 200)) && driveOptOK(u.TaskID, driveUUIDRx) &&
		driveOptOK(u.MsgID, driveUUIDRx) && driveOptOK(u.FolderID, driveIDRx)
	if !ok {
		return u, ErrDriveUploadBad
	}
	u.UploadID = strings.ToLower(u.UploadID)
	u.DriveFileID, u.DriveName, u.Revision, u.Error = "", "", 0, ""
	u.State, u.ClaimedBy, u.ClaimedAt = DriveStateQueued, "", time.Time{}
	u.CreatedAt, u.UpdatedAt = now, now
	return u, nil
}

// driveClaimable: u is queued and no claim younger than the lease holds it.
func driveClaimable(u DriveUpload, now time.Time) bool {
	return u.State == DriveStateQueued && (u.ClaimedBy == "" || !u.ClaimedAt.After(now.Add(-DriveClaimLease)))
}

// applyDriveReport moves u, claimed by worker, to r's state (rdb 0416's
// state CHECKs: done names file, folder and revision; noop the file; failed
// the error). It releases the claim.
func applyDriveReport(u *DriveUpload, worker string, r DriveReport, now time.Time) error {
	if u.State != DriveStateQueued || u.ClaimedBy != worker {
		return ErrDriveUploadState
	}
	folder := u.FolderID
	if r.FolderID != "" {
		folder = r.FolderID
	}
	ok := driveOptOK(folder, driveIDRx) && driveOptOK(r.DriveFileID, driveIDRx) && r.Revision >= 0 &&
		(r.DriveName == "" || driveTextOK(r.DriveName, 255)) && (r.Error == "" || driveTextOK(r.Error, 2000))
	switch r.State {
	case DriveStateDone:
		ok = ok && r.DriveFileID != "" && folder != "" && r.Revision >= 1
	case DriveStateNoop:
		ok = ok && r.DriveFileID != ""
	case DriveStateFailed:
		ok = ok && r.Error != ""
	case DriveStateAsked:
	default:
		ok = false
	}
	if !ok {
		return ErrDriveUploadBad
	}
	u.State, u.FolderID, u.DriveFileID, u.DriveName, u.Revision, u.Error = r.State, folder, r.DriveFileID, r.DriveName, r.Revision, r.Error
	u.ClaimedBy, u.ClaimedAt, u.UpdatedAt = "", time.Time{}, now
	return nil
}

// applyDriveRequeue puts an asked or failed u back in the queue.
func applyDriveRequeue(u *DriveUpload, folderID string, now time.Time) error {
	if u.State != DriveStateAsked && u.State != DriveStateFailed {
		return ErrDriveUploadState
	}
	if !driveOptOK(folderID, driveIDRx) {
		return ErrDriveUploadBad
	}
	if folderID != "" {
		u.FolderID = folderID
	}
	u.State, u.Error, u.ClaimedBy, u.ClaimedAt, u.UpdatedAt = DriveStateQueued, "", "", time.Time{}, now
	return nil
}

// driveEvent is the audit row of u's change by actor.
func driveEvent(u DriveUpload, action, actor string, at time.Time) DriveUploadEvent {
	return DriveUploadEvent{Action: action, State: u.State, Actor: actor, At: at, FolderID: u.FolderID,
		DriveFileID: u.DriveFileID, Revision: u.Revision, Error: u.Error}
}

// The Memory driver keeps its uploads beside the store rather than in it
// (memory.go is shared by every lane), under one lock.
type memDriveTenant struct {
	rows   []DriveUpload
	events map[string][]DriveUploadEvent
}

var (
	memDriveMu sync.Mutex
	memDrive   = map[*Memory]map[string]*memDriveTenant{}
)

func (s *Memory) driveOf(tenant string) *memDriveTenant {
	if memDrive[s] == nil {
		memDrive[s] = map[string]*memDriveTenant{}
	}
	if memDrive[s][tenant] == nil {
		memDrive[s][tenant] = &memDriveTenant{events: map[string][]DriveUploadEvent{}}
	}
	return memDrive[s][tenant]
}

// index is the row id's position, or -1.
func (d *memDriveTenant) index(id string) int {
	return slices.IndexFunc(d.rows, func(u DriveUpload) bool { return u.UploadID == strings.ToLower(id) })
}

// taken: another row than id holds (file, folder), the unique key.
func (d *memDriveTenant) taken(id, file, folder string) bool {
	return slices.ContainsFunc(d.rows, func(u DriveUpload) bool {
		return u.UploadID != id && u.FileID == file && u.FolderID == folder
	})
}

// QueueDriveUpload is DriveUploadStore.QueueDriveUpload.
func (s *Memory) QueueDriveUpload(_ context.Context, tenant string, u DriveUpload, now time.Time) (DriveUpload, bool, error) {
	u, err := newDriveUpload(tenant, u, now)
	if err != nil {
		return DriveUpload{}, false, err
	}
	memDriveMu.Lock()
	defer memDriveMu.Unlock()
	d := s.driveOf(tenant)
	for _, o := range d.rows {
		if o.FileID == u.FileID && o.FolderID == u.FolderID {
			return o, false, nil
		}
	}
	if d.index(u.UploadID) >= 0 {
		return DriveUpload{}, false, ErrConflict
	}
	d.rows = append(d.rows, u)
	d.events[u.UploadID] = append(d.events[u.UploadID], driveEvent(u, "queue", u.RequestedBy, now))
	return u, true, nil
}

// GetDriveUpload is DriveUploadStore.GetDriveUpload.
func (s *Memory) GetDriveUpload(_ context.Context, tenant, id string) (DriveUpload, error) {
	if err := checkTenant(tenant); err != nil {
		return DriveUpload{}, err
	}
	memDriveMu.Lock()
	defer memDriveMu.Unlock()
	d := s.driveOf(tenant)
	if i := d.index(id); i >= 0 {
		return d.rows[i], nil
	}
	return DriveUpload{}, ErrNotFound
}

// ListDriveUploads is DriveUploadStore.ListDriveUploads.
func (s *Memory) ListDriveUploads(_ context.Context, tenant, state string, limit int) ([]DriveUpload, error) {
	if err := checkTenant(tenant); err != nil {
		return nil, err
	}
	if state != "" && !driveStatesRx.MatchString(state) {
		return nil, ErrDriveUploadBad
	}
	memDriveMu.Lock()
	defer memDriveMu.Unlock()
	out := []DriveUpload{}
	for _, u := range s.driveOf(tenant).rows {
		if (state == "" || u.State == state) && (limit <= 0 || len(out) < limit) {
			out = append(out, u)
		}
	}
	return out, nil
}

// ClaimDriveUpload is DriveUploadStore.ClaimDriveUpload.
func (s *Memory) ClaimDriveUpload(_ context.Context, tenant, worker string, now time.Time) (DriveUpload, error) {
	if err := checkDriveActor(tenant, worker); err != nil {
		return DriveUpload{}, err
	}
	memDriveMu.Lock()
	defer memDriveMu.Unlock()
	d := s.driveOf(tenant)
	for i, u := range d.rows {
		if driveClaimable(u, now) {
			u.ClaimedBy, u.ClaimedAt, u.UpdatedAt = worker, now, now
			d.rows[i] = u
			d.events[u.UploadID] = append(d.events[u.UploadID], driveEvent(u, "claim", worker, now))
			return u, nil
		}
	}
	return DriveUpload{}, ErrNotFound
}

// memDriveChange applies change to row id and stores it with its event,
// refusing a (file, folder) another row holds.
func (s *Memory) memDriveChange(tenant, id, action, actor string, now time.Time, change func(*DriveUpload) error) (DriveUpload, error) {
	if err := checkDriveActor(tenant, actor); err != nil {
		return DriveUpload{}, err
	}
	memDriveMu.Lock()
	defer memDriveMu.Unlock()
	d := s.driveOf(tenant)
	i := d.index(id)
	if i < 0 {
		return DriveUpload{}, ErrNotFound
	}
	u := d.rows[i]
	if err := change(&u); err != nil {
		return DriveUpload{}, err
	}
	if d.taken(u.UploadID, u.FileID, u.FolderID) {
		return DriveUpload{}, ErrDriveUploadExists
	}
	d.rows[i] = u
	d.events[u.UploadID] = append(d.events[u.UploadID], driveEvent(u, action, actor, now))
	return u, nil
}

// ReportDriveUpload is DriveUploadStore.ReportDriveUpload.
func (s *Memory) ReportDriveUpload(_ context.Context, tenant, id, worker string, r DriveReport, now time.Time) (DriveUpload, error) {
	return s.memDriveChange(tenant, id, "report", worker, now, func(u *DriveUpload) error {
		return applyDriveReport(u, worker, r, now)
	})
}

// RequeueDriveUpload is DriveUploadStore.RequeueDriveUpload.
func (s *Memory) RequeueDriveUpload(_ context.Context, tenant, id, actor, folderID string, now time.Time) (DriveUpload, error) {
	return s.memDriveChange(tenant, id, "requeue", actor, now, func(u *DriveUpload) error {
		return applyDriveRequeue(u, folderID, now)
	})
}

// DriveUploadEvents is DriveUploadStore.DriveUploadEvents.
func (s *Memory) DriveUploadEvents(_ context.Context, tenant, id string) ([]DriveUploadEvent, error) {
	if err := checkTenant(tenant); err != nil {
		return nil, err
	}
	memDriveMu.Lock()
	defer memDriveMu.Unlock()
	return slices.Clone(s.driveOf(tenant).events[strings.ToLower(id)]), nil
}

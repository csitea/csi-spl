package store

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"testing"
	"time"
)

// Spec 194 row B3 (SPL-9141, rdb 0425): the drive upload store on Memory
// always and, with SPOOL_TEST_PG_DSN, on Postgres with the same assertions:
// queue idempotence on (workspace, file, folder), claim, report, requeue,
// the audit trail and the workspace isolation of every read and write.
// drive_uploads_rls_test.go holds the Postgres catalogue and the red
// controls. Every file, folder and id here is invented.

// driveFile is the blob id (sha256 hex) of the invented bytes s.
func driveFile(s string) string {
	h := sha256.Sum256([]byte(s))
	return hex.EncodeToString(h[:])
}

func driveStore(t *testing.T, st Store) DriveUploadStore {
	t.Helper()
	d, ok := st.(DriveUploadStore)
	if !ok {
		t.Fatalf("%T does not implement DriveUploadStore", st)
	}
	return d
}

func driveQueueReq(file, folder string) DriveUpload {
	return DriveUpload{FileID: file, Name: "contract.pdf", Bytes: 805043, Trigger: DriveTriggerAuto,
		RequestedBy: "HUM-9201", ChannelID: "csi-legal", TaskID: uuid4(), MsgID: uuid4(), FolderID: folder}
}

// TestDriveUploadQueueIdempotent: the same file queued twice (unrouted, or
// on the same folder) is one row; another folder or another workspace is a
// new one.
func TestDriveUploadQueueIdempotent(t *testing.T) {
	ctx := context.Background()
	now := time.Now().UTC().Truncate(time.Microsecond)
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			d := driveStore(t, st)
			a, b := newTenant(t, st), newTenant(t, st)
			file := driveFile("b3-" + name + a)
			first, created, err := d.QueueDriveUpload(ctx, a, driveQueueReq(file, ""), now)
			if err != nil || !created || first.State != DriveStateQueued || first.SHA256 != file || first.UploadID == "" {
				t.Fatalf("first queue: %+v created=%v err=%v", first, created, err)
			}
			again, created, err := d.QueueDriveUpload(ctx, a, driveQueueReq(file, ""), now)
			if err != nil || created || again.UploadID != first.UploadID {
				t.Fatalf("re-queue of the same unrouted file: id %s created=%v err=%v, want the first row %s", again.UploadID, created, err, first.UploadID)
			}
			onF, created, err := d.QueueDriveUpload(ctx, a, driveQueueReq(file, "folderF"), now)
			if err != nil || !created || onF.UploadID == first.UploadID {
				t.Fatalf("same file on a folder: created=%v err=%v", created, err)
			}
			if again, created, _ := d.QueueDriveUpload(ctx, a, driveQueueReq(file, "folderF"), now); created || again.UploadID != onF.UploadID {
				t.Fatalf("re-queue on folderF: created=%v id %s, want %s", created, again.UploadID, onF.UploadID)
			}
			if inB, created, err := d.QueueDriveUpload(ctx, b, driveQueueReq(file, ""), now); err != nil || !created || inB.UploadID == first.UploadID {
				t.Fatalf("same file in workspace B: created=%v err=%v", created, err)
			}
			if all, _ := d.ListDriveUploads(ctx, a, "", 0); len(all) != 2 {
				t.Fatalf("A lists %d rows, want 2", len(all))
			}
			if ev, _ := d.DriveUploadEvents(ctx, a, first.UploadID); len(ev) != 1 || ev[0].Action != "queue" {
				t.Fatalf("events of the first row: %+v, want one queue (a no-op re-queue writes none)", ev)
			}
		})
	}
}

// TestDriveUploadClaimReport walks queued -> claimed -> done, then a re-post
// routed onto the same folder (ErrDriveUploadExists, reported as noop), a
// failed row requeued, and the refusals of a foreign worker or a bad report.
func TestDriveUploadClaimReport(t *testing.T) {
	ctx := context.Background()
	now := time.Now().UTC().Truncate(time.Microsecond)
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			d := driveStore(t, st)
			a := newTenant(t, st)
			file := driveFile("b3-claim-" + name + a)
			u, _, err := d.QueueDriveUpload(ctx, a, driveQueueReq(file, ""), now)
			if err != nil {
				t.Fatal(err)
			}
			c, err := d.ClaimDriveUpload(ctx, a, "box:desk-a", now)
			if err != nil || c.UploadID != u.UploadID || c.ClaimedBy != "box:desk-a" {
				t.Fatalf("claim: %+v %v", c, err)
			}
			if _, err := d.ClaimDriveUpload(ctx, a, "box:desk-b", now.Add(time.Minute)); !errors.Is(err, ErrNotFound) {
				t.Fatalf("second claim inside the lease: %v, want ErrNotFound", err)
			}
			done := DriveReport{State: DriveStateDone, FolderID: "folderF", DriveFileID: "drvFile1", DriveName: "2026-11-24_contract_acme.pdf", Revision: 1}
			if _, err := d.ReportDriveUpload(ctx, a, u.UploadID, "box:desk-b", done, now); !errors.Is(err, ErrDriveUploadState) {
				t.Fatalf("report by a worker that holds no claim: %v, want ErrDriveUploadState", err)
			}
			if _, err := d.ReportDriveUpload(ctx, a, u.UploadID, "box:desk-a", DriveReport{State: DriveStateDone, FolderID: "folderF"}, now); !errors.Is(err, ErrDriveUploadBad) {
				t.Fatalf("done without a Drive file: %v, want ErrDriveUploadBad", err)
			}
			got, err := d.ReportDriveUpload(ctx, a, u.UploadID, "box:desk-a", done, now)
			if err != nil || got.State != DriveStateDone || got.FolderID != "folderF" || got.Revision != 1 || got.ClaimedBy != "" {
				t.Fatalf("report done: %+v %v", got, err)
			}
			driveRepostNoop(t, d, a, file, now)
			driveFailRequeue(t, d, a, now)
			ev, _ := d.DriveUploadEvents(ctx, a, u.UploadID)
			if len(ev) != 3 || ev[0].Action != "queue" || ev[1].Action != "claim" || ev[2].Action != "report" || ev[2].State != DriveStateDone {
				t.Fatalf("events: %+v, want queue, claim, report done (the refused reports write none)", ev)
			}
		})
	}
}

// driveRepostNoop: a re-post of file (a new unrouted row) that the worker
// routes onto the folder the done row holds is ErrDriveUploadExists; the
// worker reports it noop with the Drive file already there.
func driveRepostNoop(t *testing.T, d DriveUploadStore, tenant, file string, now time.Time) {
	t.Helper()
	ctx := context.Background()
	re, created, err := d.QueueDriveUpload(ctx, tenant, driveQueueReq(file, ""), now)
	if err != nil || !created {
		t.Fatalf("re-post: created=%v err=%v", created, err)
	}
	if _, err := d.ClaimDriveUpload(ctx, tenant, "box:desk-a", now); err != nil {
		t.Fatal(err)
	}
	dup := DriveReport{State: DriveStateDone, FolderID: "folderF", DriveFileID: "drvFile1", Revision: 1}
	if _, err := d.ReportDriveUpload(ctx, tenant, re.UploadID, "box:desk-a", dup, now); !errors.Is(err, ErrDriveUploadExists) {
		t.Fatalf("re-post routed onto folderF: %v, want ErrDriveUploadExists", err)
	}
	noop, err := d.ReportDriveUpload(ctx, tenant, re.UploadID, "box:desk-a", DriveReport{State: DriveStateNoop, DriveFileID: "drvFile1"}, now)
	if err != nil || noop.State != DriveStateNoop || noop.FolderID != "" {
		t.Fatalf("noop: %+v %v", noop, err)
	}
}

// driveFailRequeue: a failed row is requeued (and a queued one is not), and
// a claim older than the lease is taken over by the next worker.
func driveFailRequeue(t *testing.T, d DriveUploadStore, tenant string, now time.Time) {
	t.Helper()
	ctx := context.Background()
	u, _, err := d.QueueDriveUpload(ctx, tenant, driveQueueReq(driveFile("b3-fail-"+tenant), ""), now)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := d.RequeueDriveUpload(ctx, tenant, u.UploadID, "HUM-9201", "", now); !errors.Is(err, ErrDriveUploadState) {
		t.Fatalf("requeue of a queued row: %v, want ErrDriveUploadState", err)
	}
	if _, err := d.ClaimDriveUpload(ctx, tenant, "box:desk-a", now); err != nil {
		t.Fatal(err)
	}
	late := now.Add(DriveClaimLease + time.Second)
	if c, err := d.ClaimDriveUpload(ctx, tenant, "box:desk-b", late); err != nil || c.UploadID != u.UploadID {
		t.Fatalf("claim after the lease: %+v %v, want the stale row", c, err)
	}
	if _, err := d.ReportDriveUpload(ctx, tenant, u.UploadID, "box:desk-b", DriveReport{State: DriveStateFailed, Error: "no access"}, late); err != nil {
		t.Fatal(err)
	}
	back, err := d.RequeueDriveUpload(ctx, tenant, u.UploadID, "HUM-9201", "folderG", late)
	if err != nil || back.State != DriveStateQueued || back.FolderID != "folderG" || back.Error != "" {
		t.Fatalf("requeue of the failed row: %+v %v", back, err)
	}
	if q, _ := d.ListDriveUploads(ctx, tenant, DriveStateQueued, 0); len(q) != 1 || q[0].UploadID != u.UploadID {
		t.Fatalf("queued list: %+v, want the requeued row only", q)
	}
}

// TestDriveUploadTenantIsolation: workspace B neither reads, claims,
// reports nor requeues A's row; an empty workspace is refused.
func TestDriveUploadTenantIsolation(t *testing.T) {
	ctx := context.Background()
	now := time.Now().UTC().Truncate(time.Microsecond)
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			d := driveStore(t, st)
			a, b := newTenant(t, st), newTenant(t, st)
			u, _, err := d.QueueDriveUpload(ctx, a, driveQueueReq(driveFile("b3-iso-"+name+a), ""), now)
			if err != nil {
				t.Fatal(err)
			}
			if _, err := d.GetDriveUpload(ctx, b, u.UploadID); !errors.Is(err, ErrNotFound) {
				t.Errorf("B reads A's row: %v, want ErrNotFound", err)
			}
			if l, _ := d.ListDriveUploads(ctx, b, "", 0); len(l) != 0 {
				t.Errorf("B lists %d rows, want 0", len(l))
			}
			if _, err := d.ClaimDriveUpload(ctx, b, "box:desk-b", now); !errors.Is(err, ErrNotFound) {
				t.Errorf("B claims A's row: %v, want ErrNotFound", err)
			}
			if _, err := d.RequeueDriveUpload(ctx, b, u.UploadID, "HUM-1", "", now); !errors.Is(err, ErrNotFound) {
				t.Errorf("B requeues A's row: %v, want ErrNotFound", err)
			}
			if ev, _ := d.DriveUploadEvents(ctx, b, u.UploadID); len(ev) != 0 {
				t.Errorf("B reads %d of A's events, want 0", len(ev))
			}
			if _, _, err := d.QueueDriveUpload(ctx, "", driveQueueReq(driveFile("x"), ""), now); !errors.Is(err, ErrNoTenant) {
				t.Errorf("queue with no workspace: %v, want ErrNoTenant", err)
			}
			if got, err := d.GetDriveUpload(ctx, a, u.UploadID); err != nil || got.UploadID != u.UploadID {
				t.Errorf("CONTROL: A reads its own row: %+v %v", got, err)
			}
		})
	}
}

// TestDriveUploadQueueRefusesBadFields: the store refuses what rdb 0425's
// CHECKs would, before Postgres.
func TestDriveUploadQueueRefusesBadFields(t *testing.T) {
	ctx := context.Background()
	now := time.Now()
	st := NewMemory()
	a := newTenant(t, st)
	good := driveQueueReq(driveFile("b3-bad"), "")
	for name, edit := range map[string]func(*DriveUpload){
		"file id not sha256": func(u *DriveUpload) { u.FileID = "e5a0537e" },
		"no name":            func(u *DriveUpload) { u.Name = "" },
		"unknown trigger":    func(u *DriveUpload) { u.Trigger = "cron" },
		"no requester":       func(u *DriveUpload) { u.RequestedBy = " " },
		"folder with slash":  func(u *DriveUpload) { u.FolderID = "a/b" },
		"msg id not a uuid":  func(u *DriveUpload) { u.MsgID = "9fca2272" },
		"negative bytes":     func(u *DriveUpload) { u.Bytes = -1 },
	} {
		u := good
		edit(&u)
		if _, _, err := st.QueueDriveUpload(ctx, a, u, now); !errors.Is(err, ErrDriveUploadBad) {
			t.Errorf("%s: %v, want ErrDriveUploadBad", name, err)
		}
	}
	if _, created, err := st.QueueDriveUpload(ctx, a, good, now); err != nil || !created {
		t.Errorf("CONTROL: the good request: created=%v err=%v", created, err)
	}
}

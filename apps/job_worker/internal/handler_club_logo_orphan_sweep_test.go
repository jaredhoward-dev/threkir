package internal

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"testing"

	"github.com/jaredhoward-dev/threkir/apps/job_worker/internal/schema"
)

func (f *fakeBackend) ClubLogoOrphanPaths(_ context.Context, limit int) ([]string, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.clubLogoOrphanCalls++
	if f.clubLogoOrphanErr != nil {
		return nil, f.clubLogoOrphanErr
	}
	var out []string
	for _, o := range f.storageObjects[schema.BucketAvatars] {
		if len(out) == limit {
			break
		}
		if slicesContains(f.clubLogoOrphans, o.Path) {
			out = append(out, o.Path)
		}
	}
	return out, nil
}

func clubLogoBackend(present, orphans []string) *fakeBackend {
	objs := make([]StorageObject, 0, len(present))
	for _, p := range present {
		objs = append(objs, StorageObject{Path: p})
	}
	return &fakeBackend{
		storageObjects:  map[string][]StorageObject{schema.BucketAvatars: objs},
		clubLogoOrphans: orphans,
	}
}

func clubLogoJob() *Job { return &Job{Kind: "club_logo_orphan_sweep", Payload: []byte(`{}`)} }

func TestClubLogoOrphanSweep_ErasesOnlyTheWorklistFromAvatars(t *testing.T) {
	be := clubLogoBackend(
		[]string{"clubs/live/logo.png", "clubs/gone/logo.webp", "user-1/avatar.jpg"},
		[]string{"clubs/gone/logo.webp"},
	)
	w := newTestWorker(be, nil)

	if err := w.dispatch(context.Background(), clubLogoJob()); err != nil {
		t.Fatalf("dispatch: %v", err)
	}
	left := be.storageObjects[schema.BucketAvatars]
	if len(left) != 2 || left[0].Path != "clubs/live/logo.png" || left[1].Path != "user-1/avatar.jpg" {
		t.Fatalf("avatars left holding %v, want the live club's logo and the user avatar", left)
	}
	if len(be.storageDeleted) != 1 {
		t.Fatalf("delete calls = %d, want 1", len(be.storageDeleted))
	}
}

func TestClubLogoOrphanSweep_EmptyWorklistDeletesNothing(t *testing.T) {
	be := clubLogoBackend([]string{"clubs/live/logo.png"}, nil)
	w := newTestWorker(be, nil)

	if err := w.handleClubLogoOrphanSweep(context.Background(), clubLogoJob()); err != nil {
		t.Fatalf("handleClubLogoOrphanSweep: %v", err)
	}
	if len(be.storageDeleted) != 0 {
		t.Fatalf("a gate-off (empty) worklist sent %d DELETE(s)", len(be.storageDeleted))
	}
}

func TestClubLogoOrphanSweep_PagesThroughFullBatchesAndStopsOnAShortOne(t *testing.T) {
	n := ClubLogoOrphanBatchSize*2 + 3
	paths := make([]string, n)
	for i := range paths {
		paths[i] = fmt.Sprintf("clubs/c%04d/logo.png", i)
	}
	be := clubLogoBackend(paths, paths)
	w := newTestWorker(be, nil)

	res, err := w.sweepClubLogoOrphans(context.Background())
	if err != nil {
		t.Fatalf("sweep: %v", err)
	}
	if res.Deleted != n || res.Batches != 3 || res.Exhausted {
		t.Fatalf("result = %+v, want %d deleted in 3 batches, not exhausted", res, n)
	}
	if be.clubLogoOrphanCalls != 3 {
		t.Fatalf("worklist reads = %d, want 3 (a short batch ends the run)", be.clubLogoOrphanCalls)
	}
	if len(be.storageObjects[schema.BucketAvatars]) != 0 {
		t.Fatalf("%d object(s) left", len(be.storageObjects[schema.BucketAvatars]))
	}
}

func TestClubLogoOrphanSweep_BoundedPerRun(t *testing.T) {
	n := ClubLogoOrphanBatchSize*ClubLogoOrphanMaxBatches + 1
	paths := make([]string, n)
	for i := range paths {
		paths[i] = fmt.Sprintf("clubs/c%05d/logo.png", i)
	}
	be := clubLogoBackend(paths, paths)
	w := newTestWorker(be, nil)

	res, err := w.sweepClubLogoOrphans(context.Background())
	if err != nil {
		t.Fatalf("sweep: %v", err)
	}
	if !res.Exhausted || res.Batches != ClubLogoOrphanMaxBatches {
		t.Fatalf("result = %+v, want the batch bound hit and reported", res)
	}
	if len(be.storageObjects[schema.BucketAvatars]) != 1 {
		t.Fatalf("%d object(s) left, want 1 for the next run", len(be.storageObjects[schema.BucketAvatars]))
	}
}

func TestClubLogoOrphanSweep_AnObjectStorageKeepsFailsTheJob(t *testing.T) {
	// A full batch, so the run re-reads the worklist and meets the same paths.
	paths := make([]string, ClubLogoOrphanBatchSize)
	for i := range paths {
		paths[i] = fmt.Sprintf("clubs/c%03d/logo.png", i)
	}
	be := clubLogoBackend(paths, paths)
	be.storageDeleteIgnored = true
	w := newTestWorker(be, nil)

	err := w.handleClubLogoOrphanSweep(context.Background(), clubLogoJob())
	if err == nil || !strings.Contains(err.Error(), "did not erase") {
		t.Fatalf("err = %v, want the accepted-but-kept failure rather than a spin to the bound", err)
	}
}

func TestClubLogoOrphanSweep_WorklistErrorFailsTheJob(t *testing.T) {
	be := clubLogoBackend(nil, nil)
	be.clubLogoOrphanErr = errors.New("rpc down")
	w := newTestWorker(be, nil)

	if err := w.handleClubLogoOrphanSweep(context.Background(), clubLogoJob()); err == nil {
		t.Fatal("a worklist error must fail the job so it retries")
	}
}

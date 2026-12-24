package internal

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"testing"

	"github.com/jaredhoward-dev/threkir/apps/job_worker/internal/schema"
)

// RunFilesToErase answers with the listed files still present in their bucket,
// which is how an erased one drops out.
func (f *fakeBackend) RunFilesToErase(_ context.Context, limit int) ([]RunFileToErase, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.runFileReads++
	if f.runFilesErr != nil {
		return nil, f.runFilesErr
	}
	var out []RunFileToErase
	for _, want := range f.runFiles {
		for _, o := range f.storageObjects[want.Bucket] {
			if o.Path == want.Path && len(out) < limit {
				out = append(out, want)
			}
		}
	}
	return out, nil
}

func runFileBackend(files ...RunFileToErase) *fakeBackend {
	be := &fakeBackend{storageObjects: map[string][]StorageObject{}, runFiles: files}
	for _, f := range files {
		be.storageObjects[f.Bucket] = append(be.storageObjects[f.Bucket], StorageObject{Path: f.Path})
	}
	return be
}

func runFileJob() *Job { return &Job{Kind: "run_file_erase", Payload: []byte(`{}`)} }

func TestRunFileErase_ErasesTheWorklistFromBothBucketsAndNothingElse(t *testing.T) {
	be := runFileBackend(
		RunFileToErase{schema.BucketRuns, "u/gone.json.gz"},
		RunFileToErase{schema.BucketRuns, "u/gone.hr.json.gz"},
		RunFileToErase{schema.BucketRunPhotos, "u/p.jpg"},
	)
	be.storageObjects[schema.BucketRuns] = append(be.storageObjects[schema.BucketRuns], StorageObject{Path: "u/live.json.gz"})
	if err := newTestWorker(be, nil).dispatch(context.Background(), runFileJob()); err != nil {
		t.Fatalf("dispatch: %v", err)
	}
	if left := be.storageObjects[schema.BucketRuns]; len(left) != 1 || left[0].Path != "u/live.json.gz" {
		t.Fatalf("runs left holding %v, want only the live run's track", left)
	}
	if left := be.storageObjects[schema.BucketRunPhotos]; len(left) != 0 {
		t.Fatalf("run-photos left holding %v", left)
	}
	if be.runFileReads != 2 {
		t.Fatalf("worklist reads = %d, want a last one so the finished run leaves the list", be.runFileReads)
	}
}

func TestRunFileErase_BoundedPerRun(t *testing.T) {
	files := make([]RunFileToErase, RunFileEraseBatchSize*RunFileEraseMaxBatches+1)
	for i := range files {
		files[i] = RunFileToErase{schema.BucketRuns, fmt.Sprintf("u/r%05d.json.gz", i)}
	}
	be := runFileBackend(files...)
	if err := newTestWorker(be, nil).handleRunFileErase(context.Background(), runFileJob()); err != nil {
		t.Fatalf("handleRunFileErase: %v", err)
	}
	if left := len(be.storageObjects[schema.BucketRuns]); left != 1 {
		t.Fatalf("%d object(s) left, want 1 for the next run", left)
	}
}

func TestRunFileErase_AnObjectStorageKeepsFailsTheJob(t *testing.T) {
	be := runFileBackend(RunFileToErase{schema.BucketRuns, "u/gone.json.gz"})
	be.storageDeleteIgnored = true
	err := newTestWorker(be, nil).handleRunFileErase(context.Background(), runFileJob())
	if err == nil || !strings.Contains(err.Error(), "did not erase") {
		t.Fatalf("err = %v, want the accepted-but-kept failure", err)
	}
}

func TestRunFileErase_WorklistErrorFailsTheJob(t *testing.T) {
	be := runFileBackend()
	be.runFilesErr = errors.New("rpc down")
	if err := newTestWorker(be, nil).handleRunFileErase(context.Background(), runFileJob()); err == nil {
		t.Fatal("a worklist error must fail the job so it retries")
	}
}

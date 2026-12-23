package internal

import (
	"context"
	"encoding/json"
	"errors"
	"strings"
	"testing"
	"time"
)

// stuckMatcher runs until its context ends, or until released.
type stuckMatcher struct {
	entered chan struct{}
	release chan struct{}
}

func (m *stuckMatcher) Match(ctx context.Context, raw []TrackPoint) ([]TrackPoint, error) {
	close(m.entered)
	select {
	case <-m.release:
		return raw, nil
	case <-ctx.Done():
		return nil, ctx.Err()
	}
}
func (m *stuckMatcher) Algorithm() string { return "stuck" }
func (m *stuckMatcher) Version() string   { return "1" }

// strictBackend refuses a report made on a dead context, as an HTTP client
// does and the plain fake does not.
type strictBackend struct{ *fakeBackend }

func (b strictBackend) FinishJob(ctx context.Context, id int64, status string, msg *string) error {
	if ctx.Err() != nil {
		return ctx.Err()
	}
	return b.fakeBackend.FinishJob(ctx, id, status, msg)
}

func (b strictBackend) DeferJob(ctx context.Context, id int64, delay int, msg *string) (string, error) {
	if ctx.Err() != nil {
		return "", ctx.Err()
	}
	return b.fakeBackend.DeferJob(ctx, id, delay, msg)
}

func runUntilStopped(t *testing.T, grace time.Duration, afterStop func(*stuckMatcher)) *fakeBackend {
	t.Helper()
	be := newFakeBackend()
	be.trackURL = "user-A/run-1.json.gz"
	be.trackByPath["user-A/run-1.json.gz"] = []TrackPoint{{Lat: 1, Lng: 1}, {Lat: 1.001, Lng: 1}}
	be.jobs = []*Job{{ID: 7, Kind: "map_match", Attempts: 1, Payload: json.RawMessage(`{"run_id":"run-1","user_id":"user-A"}`)}}
	m := &stuckMatcher{entered: make(chan struct{}), release: make(chan struct{})}
	w := newTestWorker(strictBackend{be}, m)
	w.Config.HandleTimeout = time.Minute
	w.Config.ShutdownGrace = grace
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() { _ = w.Run(ctx); close(done) }()
	<-m.entered
	cancel()
	afterStop(m)
	select {
	case <-done:
	case <-time.After(10 * time.Second):
		t.Fatal("the worker did not stop")
	}
	return be
}

func TestShutdown_AJobThatEndsInTheGraceIsFinished(t *testing.T) {
	be := runUntilStopped(t, 5*time.Second, func(m *stuckMatcher) { close(m.release) })
	if len(be.finished) != 1 || be.finished[0].Status != "done" || len(be.deferred) != 0 {
		t.Fatalf("finished=%+v deferred=%+v, want one done", be.finished, be.deferred)
	}
}

func TestShutdown_AJobCutOffIsHandedBack(t *testing.T) {
	be := runUntilStopped(t, 10*time.Millisecond, func(*stuckMatcher) {})
	if len(be.finished) != 0 || len(be.deferred) != 1 {
		t.Fatalf("finished=%+v deferred=%+v, want one deferral", be.finished, be.deferred)
	}
	if d := be.deferred[0]; d.JobID != 7 || d.DelayS != 0 || !strings.Contains(*d.ErrMsg, "worker stopping") {
		t.Fatalf("deferred %+v, want job 7 at once with the reason", d)
	}
}

// cutOffEmail is a send the shutdown interrupts.
type cutOffEmail struct{ stop context.CancelFunc }

func (s *cutOffEmail) Send(ctx context.Context, _ string, _ Email) error {
	s.stop()
	<-ctx.Done()
	return ctx.Err()
}

func TestShutdown_AKindNotSafeToRepeatFailsInstead(t *testing.T) {
	be := newFakeBackend()
	be.userPrefs = map[string]map[string]interface{}{"u1": {"email_weekly_digest": "on"}}
	be.userEmails = map[string]string{"u1": "runner@example.com"}
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	w := newTestWorker(strictBackend{be}, PassthroughMatcher{})
	w.Email = &cutOffEmail{stop: cancel}
	w.DigestUnsubSecret = "s"
	w.AppBaseURL = "https://threkir.com"
	w.Config.HandleTimeout = time.Minute
	w.Config.ShutdownGrace = 10 * time.Millisecond

	w.handle(ctx, &Job{ID: 9, Kind: "weekly_digest", Attempts: 1, Payload: json.RawMessage(`{"user_id":"u1"}`)})

	if len(be.deferred) != 0 || len(be.finished) != 1 || be.finished[0].Status != "failed" ||
		!strings.Contains(*be.finished[0].ErrorMsg, "not safe to run twice") {
		t.Fatalf("finished=%+v deferred=%+v, want one visible failure", be.finished, be.deferred)
	}
}

// slowClaim answers a claim only after the worker was told to stop.
type slowClaim struct {
	strictBackend
	stop context.CancelFunc
}

func (b *slowClaim) ClaimNextJob(ctx context.Context, _, filter string) (*Job, error) {
	if filter == urgentLaneFilter {
		return nil, nil
	}
	b.stop()
	if ctx.Err() != nil {
		return nil, ctx.Err()
	}
	return &Job{ID: 3, Kind: "no_such_kind", Attempts: 1}, nil
}

func TestShutdown_AClaimInFlightIsNotDropped(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	be := newFakeBackend()
	w := newTestWorker(&slowClaim{strictBackend: strictBackend{be}, stop: cancel}, PassthroughMatcher{})
	_ = w.Run(ctx)
	if len(be.finished) != 1 || be.finished[0].JobID != 3 {
		t.Fatalf("finished=%+v; the job claimed during the shutdown was left running", be.finished)
	}
}

// cutOffBuilder is an export the shutdown interrupts.
type cutOffBuilder struct{ stop context.CancelFunc }

func (b *cutOffBuilder) BuildExportArtifact(ctx context.Context, _, _ string) (ExportArtifact, error) {
	b.stop()
	<-ctx.Done()
	return ExportArtifact{}, &ExportBuildError{Code: "upload_failed", Err: ctx.Err()}
}

func TestShutdown_AnExportIsReportedFailedOnlyOnItsLastAttempt(t *testing.T) {
	for attempt, wantFinishes := range map[int16]int{1: 0, ExportJobMaxAttempts: 1} {
		be := queuedExportBackend("exp-1")
		ctx, cancel := context.WithCancel(context.Background())
		w := exportWorker(be, &cutOffBuilder{stop: cancel})
		w.Config.ShutdownGrace = 10 * time.Millisecond
		w.handle(ctx, exportJob("exp-1", attempt))
		if len(be.exportFinishes) != wantFinishes {
			t.Errorf("attempt %d: export row finished %d times, want %d", attempt, len(be.exportFinishes), wantFinishes)
		}
		if len(be.deferred) != 1 {
			t.Errorf("attempt %d: deferred=%+v, want the job handed back", attempt, be.deferred)
		}
	}
}

func TestDataExport_AReplacedRowIsNotRevived(t *testing.T) {
	be := queuedExportBackend("exp-1")
	be.exportJobs["exp-1"].Status, be.exportJobs["exp-1"].ErrorCode = "failed", "stalled"
	b := &fakeExportBuilder{}
	if err := exportWorker(be, b).handleDataExport(context.Background(), exportJob("exp-1", 2)); err != nil {
		t.Fatal(err)
	}
	if b.calls != 0 || len(be.exportRunningMarks) != 0 {
		t.Fatal("an export a newer request replaced was built again")
	}
}

func TestCutOff_APanicStaysAFailure(t *testing.T) {
	ctx, cancel := context.WithCancelCause(context.Background())
	cancel(errWorkerStopping)
	if cutOff(ctx, &panicError{value: "x"}) || !cutOff(ctx, errors.New("x")) {
		t.Fatal("a panic during a shutdown must not be handed back, anything else must")
	}
}

package internal

import (
	"context"
	"encoding/json"
	"testing"
	"time"
)

// heldMatcher blocks in Match until released, standing in for any job that
// takes minutes.
type heldMatcher struct {
	entered chan struct{}
	release chan struct{}
}

func (m *heldMatcher) Match(ctx context.Context, raw []TrackPoint) ([]TrackPoint, error) {
	close(m.entered)
	select {
	case <-m.release:
	case <-ctx.Done():
	}
	return raw, nil
}
func (m *heldMatcher) Algorithm() string { return "held" }
func (m *heldMatcher) Version() string   { return "1" }

// A safety message queued while an import's job is running must not wait for
// it (decisions § 3018). The main loop is held inside a map_match handler for
// the whole test, so only the urgent loop can finish the safety_sms job.
func TestWorker_UrgentJobDoesNotWaitForARunningJob(t *testing.T) {
	be := newFakeBackend()
	be.trackURL = "user-A/run-1.json.gz"
	be.trackByPath["user-A/run-1.json.gz"] = []TrackPoint{{Lat: 1, Lng: 1}, {Lat: 1.001, Lng: 1}}
	be.jobs = []*Job{{ID: 1, Kind: "map_match", Payload: json.RawMessage(`{"run_id":"run-1","user_id":"user-A"}`)}}
	m := &heldMatcher{entered: make(chan struct{}), release: make(chan struct{})}
	w := newTestWorker(be, m)
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() { _ = w.Run(ctx); close(done) }()
	defer func() { close(m.release); cancel(); <-done }()

	select {
	case <-m.entered:
	case <-time.After(5 * time.Second):
		t.Fatal("the map_match job never started")
	}
	be.mu.Lock()
	be.urgentJobs = []*Job{{ID: 2, Kind: "web_push", Payload: json.RawMessage(`{"notification_id":"n-1"}`)}}
	be.mu.Unlock()

	deadline := time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) {
		be.mu.Lock()
		for _, f := range be.finished {
			if f.JobID == 2 {
				be.mu.Unlock()
				return
			}
		}
		be.mu.Unlock()
		time.Sleep(2 * time.Millisecond)
	}
	t.Fatal("the push waited behind the running map_match job")
}

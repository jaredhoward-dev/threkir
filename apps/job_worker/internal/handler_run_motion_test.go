package internal

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"testing"
)

type fakeRunMotion struct {
	runs    map[string]*MotionRun
	stored  map[string]StoredMotion
	moving  map[string]*int64
	km, mi  map[string][]MotionSplit
	queued  []string
	version string
	reads   int
}

func (f *fakeBackend) ReadRunForMotion(_ context.Context, runID string) (*MotionRun, error) {
	if f.motion == nil {
		return nil, errors.New("fake: motion state not configured")
	}
	run, ok := f.motion.runs[runID]
	if !ok {
		return nil, ErrRunNotFound
	}
	cp := *run
	return &cp, nil
}

func (f *fakeBackend) ListRunsWithTrack(_ context.Context, afterID string, limit int) ([]MotionRun, error) {
	out := []MotionRun{}
	for i := 1; len(out) < limit; i++ {
		id := climbID(i)
		run, ok := f.motion.runs[id]
		if !ok {
			break
		}
		if id > afterID && run.TrackURL != nil {
			out = append(out, *run)
		}
	}
	return out, nil
}

func (f *fakeBackend) StoredMotionSource(_ context.Context, runID string) (StoredMotion, error) {
	f.motion.reads++
	return f.motion.stored[runID], nil
}

func (f *fakeBackend) RecordRunMotion(_ context.Context, runID, trackURL, trackVersion string, axisM *float64, movingS *int64, km, mi []MotionSplit) (bool, error) {
	run := f.motion.runs[runID]
	current := f.motion.version
	if current == "" {
		current = "v1"
	}
	if run == nil || run.TrackURL == nil || *run.TrackURL != trackURL || trackVersion != current ||
		!sameMetres(axisM, motionSplitAxisM(run.Source, run.DistanceM)) {
		return false, nil
	}
	f.motion.stored[runID] = StoredMotion{Track: TrackSource{URL: trackURL, Version: trackVersion}, AxisDistanceM: axisM}
	f.motion.moving[runID] = movingS
	f.motion.km[runID], f.motion.mi[runID] = km, mi
	return true, nil
}

func (f *fakeBackend) EnqueueRunMotionBackfill(_ context.Context, afterID string) error {
	f.motion.queued = append(f.motion.queued, afterID)
	return nil
}

type motionFixture struct {
	Cases []struct {
		Name      string               `json:"name"`
		Source    string               `json:"source"`
		DistanceM *float64             `json:"distance_m"`
		Track     []RecordedTrackPoint `json:"track"`
		Expected  struct {
			MovingTimeS *int64        `json:"moving_time_s"`
			SplitsKm    []MotionSplit `json:"splits_km"`
			SplitsMi    []MotionSplit `json:"splits_mi"`
		} `json:"expected"`
	} `json:"cases"`
}

func readMotionFixture(t *testing.T) motionFixture {
	t.Helper()
	raw, err := os.ReadFile("testdata/run_motion_parity.json")
	if err != nil {
		t.Fatal(err)
	}
	var f motionFixture
	if err := json.Unmarshal(raw, &f); err != nil {
		t.Fatal(err)
	}
	if len(f.Cases) < 6 {
		t.Fatalf("fixture has %d cases", len(f.Cases))
	}
	return f
}

// The fixture is the web helper's own output (run_motion_parity.test.ts).
func TestRunMotionOf_MatchesTheRunPage(t *testing.T) {
	for _, c := range readMotionFixture(t).Cases {
		t.Run(c.Name, func(t *testing.T) {
			moving, km, mi := runMotionOf(c.Track, c.Source, c.DistanceM)
			gotJSON, _ := json.Marshal(map[string]any{"moving_time_s": moving, "splits_km": km, "splits_mi": mi})
			wantJSON, _ := json.Marshal(map[string]any{
				"moving_time_s": c.Expected.MovingTimeS, "splits_km": c.Expected.SplitsKm, "splits_mi": c.Expected.SplitsMi,
			})
			if string(gotJSON) != string(wantJSON) {
				t.Errorf("got  %s\nwant %s", gotJSON, wantJSON)
			}
		})
	}
}

func motionWorker() (*Worker, *fakeBackend) {
	b := &fakeBackend{
		motion: &fakeRunMotion{
			runs: map[string]*MotionRun{}, stored: map[string]StoredMotion{}, moving: map[string]*int64{},
			km: map[string][]MotionSplit{}, mi: map[string][]MotionSplit{},
		},
		distance: &fakeDistanceRecompute{tracks: map[string][]RecordedTrackPoint{}},
	}
	return newTestWorker(b, nil), b
}

func addMotionRun(b *fakeBackend, id, source string, distanceM float64, track []RecordedTrackPoint) *MotionRun {
	path := drUserID + "/" + id + ".json.gz"
	run := &MotionRun{ID: id, UserID: drUserID, Source: source, DistanceM: &distanceM, TrackURL: &path}
	b.motion.runs[id] = run
	b.distance.tracks[path] = track
	return run
}

func motionJob(t *testing.T, p RunMotionPayload) *Job {
	t.Helper()
	raw, err := json.Marshal(p)
	if err != nil {
		t.Fatal(err)
	}
	return &Job{ID: 92, Kind: "run_motion", Payload: raw, Attempts: 1}
}

func TestHandleRunMotion_StoresTheRunPageFigures(t *testing.T) {
	c := readMotionFixture(t).Cases[0]
	w, b := motionWorker()
	addMotionRun(b, climbID(1), c.Source, *c.DistanceM, c.Track)
	if err := w.handleRunMotion(context.Background(), motionJob(t, RunMotionPayload{RunID: climbID(1), UserID: drUserID})); err != nil {
		t.Fatal(err)
	}
	got := b.motion.moving[climbID(1)]
	if got == nil || *got != *c.Expected.MovingTimeS {
		t.Fatalf("moving = %v, want %v", got, *c.Expected.MovingTimeS)
	}
	if len(b.motion.km[climbID(1)]) != len(c.Expected.SplitsKm) || len(b.motion.mi[climbID(1)]) != len(c.Expected.SplitsMi) {
		t.Fatalf("splits not stored: %d km, %d mi", len(b.motion.km[climbID(1)]), len(b.motion.mi[climbID(1)]))
	}
	for _, s := range b.motion.km[climbID(1)] {
		raw, _ := json.Marshal(s)
		var keys map[string]any
		_ = json.Unmarshal(raw, &keys)
		if len(keys) != 4 {
			t.Fatalf("a split carries %v; only n, distance_m, pace_s_per_km, elevation_m", keys)
		}
	}
}

func TestHandleRunMotion_UntimedTrackStoresNullNotZero(t *testing.T) {
	w, b := motionWorker()
	track := climbTrack(400, 401, 402, 403)
	addMotionRun(b, climbID(1), "app", 300, track)
	if err := w.handleRunMotion(context.Background(), motionJob(t, RunMotionPayload{RunID: climbID(1)})); err != nil {
		t.Fatal(err)
	}
	if _, ok := b.motion.stored[climbID(1)]; !ok {
		t.Fatal("nothing stored")
	}
	if b.motion.moving[climbID(1)] != nil {
		t.Fatalf("moving = %d, want null", *b.motion.moving[climbID(1)])
	}
	if b.motion.km[climbID(1)] == nil || len(b.motion.km[climbID(1)]) != 0 {
		t.Fatalf("km splits = %v, want an empty list", b.motion.km[climbID(1)])
	}
}

func TestHandleRunMotion_Skips(t *testing.T) {
	ctx := context.Background()

	w, b := motionWorker()
	run := addMotionRun(b, climbID(1), "app", 1000, climbTrack(1, 2))
	run.Metadata = json.RawMessage(`{"in_progress":true}`)
	if err := w.handleRunMotion(ctx, motionJob(t, RunMotionPayload{RunID: climbID(1)})); err != nil {
		t.Fatal(err)
	}
	if len(b.motion.stored) != 0 {
		t.Fatal("stored a run still in progress")
	}

	w, b = motionWorker()
	addMotionRun(b, climbID(1), "app", 1000, climbTrack(1, 2))
	b.motion.version = "v2"
	if err := w.handleRunMotion(ctx, motionJob(t, RunMotionPayload{RunID: climbID(1)})); err != nil {
		t.Fatal(err)
	}
	if len(b.motion.stored) != 0 {
		t.Fatal("stored figures of bytes that were replaced")
	}

	w, _ = motionWorker()
	if err := w.handleRunMotion(ctx, motionJob(t, RunMotionPayload{RunID: climbID(9)})); err != nil {
		t.Fatalf("deleted run: %v", err)
	}

	w, b = motionWorker()
	addMotionRun(b, climbID(1), "app", 1000, climbTrack(1, 2))
	if err := w.handleRunMotion(ctx, motionJob(t, RunMotionPayload{RunID: climbID(1), UserID: climbID(7)})); err == nil {
		t.Fatal("a payload naming another owner was accepted")
	}
}

func TestBackfillRunMotion_PagesAndSkipsCurrent(t *testing.T) {
	ctx := context.Background()
	w, b := motionWorker()
	for i := 1; i <= runMotionBackfillPage+3; i++ {
		addMotionRun(b, climbID(i), "app", 1000, climbTrack(1, 2))
	}
	path := *b.motion.runs[climbID(2)].TrackURL
	b.motion.stored[climbID(2)] = StoredMotion{Track: TrackSource{URL: path, Version: "v1"}, AxisDistanceM: ptr(1000.0)}
	if err := w.handleRunMotion(ctx, motionJob(t, RunMotionPayload{Backfill: true})); err != nil {
		t.Fatal(err)
	}
	if len(b.motion.queued) != 1 || b.motion.queued[0] != climbID(runMotionBackfillPage) {
		t.Fatalf("queued = %v", b.motion.queued)
	}
	if len(b.motion.km) != runMotionBackfillPage-1 {
		t.Fatalf("stored %d runs, want %d (one was current)", len(b.motion.km), runMotionBackfillPage-1)
	}
	if err := w.handleRunMotion(ctx, motionJob(t, RunMotionPayload{Backfill: true, AfterRunID: climbID(runMotionBackfillPage)})); err != nil {
		t.Fatal(err)
	}
	if len(b.motion.queued) != 1 {
		t.Fatalf("a short page queued another: %v", b.motion.queued)
	}
}

// The server recompute and a hand edit change a recorder's distance_m without
// touching the track; the splits are scaled to it, so the stored figures are
// stale and the run is computed again on the new axis.
func TestHandleRunMotion_DistanceChangeRecomputes(t *testing.T) {
	c := readMotionFixture(t).Cases[1]
	w, b := motionWorker()
	run := addMotionRun(b, climbID(1), c.Source, *c.DistanceM, c.Track)
	path := *run.TrackURL
	b.motion.stored[climbID(1)] = StoredMotion{Track: TrackSource{URL: path, Version: "v1"}, AxisDistanceM: ptr(*c.DistanceM - 40)}
	if err := w.handleRunMotion(context.Background(), motionJob(t, RunMotionPayload{RunID: climbID(1)})); err != nil {
		t.Fatal(err)
	}
	got := b.motion.stored[climbID(1)].AxisDistanceM
	if got == nil || *got != *c.DistanceM {
		t.Fatalf("axis = %v, want %v", got, *c.DistanceM)
	}
	if len(b.motion.km[climbID(1)]) != len(c.Expected.SplitsKm) {
		t.Fatalf("splits not recomputed")
	}

	// An import's distance is not its axis: nil is stored and a stored nil is current.
	w, b = motionWorker()
	imp := addMotionRun(b, climbID(1), "strava", 8000, c.Track)
	b.motion.stored[climbID(1)] = StoredMotion{Track: TrackSource{URL: *imp.TrackURL, Version: "v1"}}
	if err := w.handleRunMotion(context.Background(), motionJob(t, RunMotionPayload{RunID: climbID(1)})); err != nil {
		t.Fatal(err)
	}
	if _, ok := b.motion.km[climbID(1)]; ok {
		t.Fatal("an import's current figures were computed again")
	}
}

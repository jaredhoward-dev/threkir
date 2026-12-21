package internal

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"sort"
	"strings"
	"testing"
)

type fakeRunClimb struct {
	runs   map[string]*ClimbRun
	stored map[string]float64
	queued []string
	// version is the Storage version the track has when the figure is
	// written; "" means unchanged from what ReadRunTrackSource reported ("v1").
	version string
}

func (f *fakeBackend) ReadRunForClimb(_ context.Context, runID string) (*ClimbRun, error) {
	if f.climb == nil {
		return nil, errors.New("fake: climb state not configured")
	}
	run, ok := f.climb.runs[runID]
	if !ok {
		return nil, ErrRunNotFound
	}
	cp := *run
	return &cp, nil
}

func (f *fakeBackend) ListRunsMissingClimb(_ context.Context, afterID string, limit int) ([]ClimbRun, error) {
	if f.climb == nil {
		return nil, errors.New("fake: climb state not configured")
	}
	var out []ClimbRun
	for id, r := range f.climb.runs {
		if id > afterID && r.ElevationGainM == nil && r.TrackURL != nil {
			out = append(out, *r)
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].ID < out[j].ID })
	if len(out) > limit {
		out = out[:limit]
	}
	return out, nil
}

func (f *fakeBackend) RecordRunClimb(_ context.Context, runID, trackURL, trackVersion string, climbM float64) (bool, error) {
	run := f.climb.runs[runID]
	current := f.climb.version
	if current == "" {
		current = "v1"
	}
	if run == nil || run.TrackURL == nil || *run.TrackURL != trackURL || run.ElevationGainM != nil || trackVersion != current {
		return false, nil
	}
	run.ElevationGainM = &climbM
	f.climb.stored[runID] = climbM
	return true, nil
}

func (f *fakeBackend) EnqueueRunClimbBackfill(_ context.Context, afterID string) error {
	f.climb.queued = append(f.climb.queued, afterID)
	return nil
}

func climbTrack(eles ...float64) []RecordedTrackPoint {
	pts := make([]RecordedTrackPoint, len(eles))
	for i := range eles {
		lat, lng := 47.0+float64(i)*0.001, 8.0
		pts[i] = RecordedTrackPoint{Lat: &lat, Lng: &lng, ElevationM: ptr(eles[i])}
	}
	return pts
}

func climbID(i int) string { return fmt.Sprintf("00000000-0000-4000-8000-%012d", i) }

func climbWorker() (*Worker, *fakeBackend) {
	b := &fakeBackend{
		climb:    &fakeRunClimb{runs: map[string]*ClimbRun{}, stored: map[string]float64{}},
		distance: &fakeDistanceRecompute{tracks: map[string][]RecordedTrackPoint{}},
	}
	return newTestWorker(b, nil), b
}

func addClimbRun(b *fakeBackend, id, source string, track []RecordedTrackPoint) *ClimbRun {
	path := drUserID + "/" + id + ".json.gz"
	run := &ClimbRun{ID: id, UserID: drUserID, Source: source, TrackURL: &path}
	b.climb.runs[id] = run
	b.distance.tracks[path] = track
	return run
}

func climbJob(t *testing.T, p RunClimbPayload) *Job {
	t.Helper()
	raw, err := json.Marshal(p)
	if err != nil {
		t.Fatal(err)
	}
	return &Job{ID: 91, Kind: "run_climb", Payload: raw, Attempts: 1}
}

// The cases of run_altitude_test.dart and run_altitude.test.ts.
func TestRunClimbM_MatchesTheRunPage(t *testing.T) {
	wander := climbTrack(400, 408, 400, 408, 400, 408, 400)
	baro := climbTrack(400, 430, 400, 430)
	for i, e := range []float64{400, 404, 400, 404} {
		baro[i].BaroElevationM = ptr(e)
	}
	stalled := climbTrack(400, 500, 600)
	stalled[0].BaroElevationM, stalled[2].BaroElevationM = ptr(400.0), ptr(405.0)
	offTrack := climbTrack(400, 480, 405)
	offTrack[1].OffTrack = true
	onlyOffTrack := climbTrack(400)
	onlyOffTrack[0].OffTrack = true
	dropout := climbTrack(400, 0, 420)
	dropout[1].ElevationM = nil
	bare := climbTrack(1, 2)
	bare[0].ElevationM, bare[1].ElevationM = nil, nil

	for _, c := range []struct {
		name   string
		track  []RecordedTrackPoint
		source string
		want   float64
		ok     bool
	}{
		{"phone GPS wander is gated at 10 m", wander, "app", 0, true},
		{"the same wander on a watch is gated at 3 m", wander, "watch", 24, true},
		{"a real climb on a phone", climbTrack(400, 411, 422, 433), "app", 33, true},
		{"the barometer wins at 3 m", baro, "app", 8, true},
		{"a barometer stall never splices GPS in", stalled, "app", 5, true},
		{"an off-track fix is not on the line", offTrack, "watch", 5, true},
		{"a dropout carries the last reading", dropout, "watch", 20, true},
		{"whole metres", climbTrack(0, 10.6), "watch", 11, true},
		{"a flat run is 0", climbTrack(5, 5, 5), "app", 0, true},
		{"no altitude is unknown", bare, "app", 0, false},
		{"altitude only off the line is unknown", onlyOffTrack, "watch", 0, false},
		{"an empty track is unknown", nil, "app", 0, false},
	} {
		if got, ok := runClimbM(c.track, c.source); got != c.want || ok != c.ok {
			t.Errorf("%s: got %v, %v; want %v, %v", c.name, got, ok, c.want, c.ok)
		}
	}
}

func TestRunClimb_StoresOneRun(t *testing.T) {
	w, b := climbWorker()
	addClimbRun(b, climbID(1), "watch", climbTrack(400, 420))
	job := climbJob(t, RunClimbPayload{RunID: climbID(1), UserID: drUserID})
	if err := w.dispatch(context.Background(), job); err != nil {
		t.Fatal(err)
	}
	if got := b.climb.stored[climbID(1)]; got != 20 {
		t.Fatalf("stored %v, want 20", got)
	}
}

func TestRunClimb_RefusesAFigureForBytesUploadedAgainMeanwhile(t *testing.T) {
	w, b := climbWorker()
	addClimbRun(b, climbID(1), "app", climbTrack(400, 420))
	b.climb.version = "v2"
	if err := w.dispatch(context.Background(), climbJob(t, RunClimbPayload{RunID: climbID(1)})); err != nil {
		t.Fatal(err)
	}
	if len(b.climb.stored) != 0 {
		t.Fatalf("stored %v over a track that was uploaded again", b.climb.stored)
	}
}

func TestRunClimb_SkipsWithoutWriting(t *testing.T) {
	cases := map[string]func(b *fakeBackend, r *ClimbRun){
		"already stored":  func(_ *fakeBackend, r *ClimbRun) { r.ElevationGainM = ptr(7.0) },
		"in progress":     func(_ *fakeBackend, r *ClimbRun) { r.Metadata = json.RawMessage(`{"in_progress": true}`) },
		"no track":        func(_ *fakeBackend, r *ClimbRun) { r.TrackURL = nil },
		"no altitude":     func(b *fakeBackend, r *ClimbRun) { b.distance.tracks[*r.TrackURL] = make([]RecordedTrackPoint, 3) },
		"run was deleted": func(b *fakeBackend, r *ClimbRun) { delete(b.climb.runs, r.ID) },
		"object is absent": func(b *fakeBackend, _ *ClimbRun) {
			b.distance.downloadErr = &HTTPError{StatusCode: http.StatusNotFound}
		},
	}
	for name, set := range cases {
		t.Run(name, func(t *testing.T) {
			w, b := climbWorker()
			set(b, addClimbRun(b, climbID(1), "app", climbTrack(400, 420)))
			if err := w.dispatch(context.Background(), climbJob(t, RunClimbPayload{RunID: climbID(1)})); err != nil {
				t.Fatal(err)
			}
			if len(b.climb.stored) != 0 {
				t.Fatalf("stored %v", b.climb.stored)
			}
		})
	}
}

func TestRunClimb_RefusesABadPayload(t *testing.T) {
	w, b := climbWorker()
	addClimbRun(b, climbID(1), "app", climbTrack(400, 420))
	for _, p := range []RunClimbPayload{
		{},
		{RunID: "1 or 1=1"},
		{RunID: climbID(1), UserID: climbID(9)},
		{Backfill: true, AfterRunID: "x"},
	} {
		if err := w.dispatch(context.Background(), climbJob(t, p)); err == nil {
			t.Errorf("payload %+v was accepted", p)
		}
	}
}

func TestRunClimbBackfill_WalksEveryRunOnceAndEnds(t *testing.T) {
	w, b := climbWorker()
	for i := 1; i <= runClimbBackfillPage+3; i++ {
		track := climbTrack(400, 420)
		if i%2 == 0 {
			track = make([]RecordedTrackPoint, 2)
		}
		addClimbRun(b, climbID(i), "app", track)
	}
	if err := w.dispatch(context.Background(), climbJob(t, RunClimbPayload{Backfill: true})); err != nil {
		t.Fatal(err)
	}
	if len(b.climb.queued) != 1 || b.climb.queued[0] != climbID(runClimbBackfillPage) {
		t.Fatalf("queued %v", b.climb.queued)
	}
	next := climbJob(t, RunClimbPayload{Backfill: true, AfterRunID: b.climb.queued[0]})
	if err := w.dispatch(context.Background(), next); err != nil {
		t.Fatal(err)
	}
	if len(b.climb.queued) != 1 {
		t.Fatalf("a short page queued another: %v", b.climb.queued)
	}
	if want := (runClimbBackfillPage + 4) / 2; len(b.climb.stored) != want {
		t.Fatalf("stored %d, want %d", len(b.climb.stored), want)
	}
}

func TestRunClimbBackfill_TransientFailureFailsThePageAPermanentOneDoesNot(t *testing.T) {
	w, b := climbWorker()
	addClimbRun(b, climbID(1), "app", climbTrack(400, 420))
	b.distance.downloadErr = errors.New("parse track: bad json")
	if err := w.dispatch(context.Background(), climbJob(t, RunClimbPayload{Backfill: true})); err != nil {
		t.Fatalf("one unreadable track stopped the walk: %v", err)
	}
	b.distance.downloadErr = &HTTPError{StatusCode: http.StatusBadGateway}
	err := w.dispatch(context.Background(), climbJob(t, RunClimbPayload{Backfill: true}))
	if err == nil || !isTransient(err) {
		t.Fatalf("err = %v, want a transient one", err)
	}
}

func TestSupabaseClient_RunClimbRequests(t *testing.T) {
	var seen []string
	client := newSupabaseTestServer(t, func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		seen = append(seen, r.URL.Path+" "+r.URL.Query().Get("id")+" "+r.URL.Query().Get("elevation_gain_m")+" "+string(body))
		if strings.Contains(r.URL.Path, "/rpc/") {
			_, _ = w.Write([]byte(`true`))
			return
		}
		_, _ = w.Write([]byte(`[{"id":"` + climbID(2) + `","user_id":"u","source":"app","track_url":"u/x.json.gz","elevation_gain_m":null,"metadata":null}]`))
	})
	ctx := context.Background()
	rows, err := client.ListRunsMissingClimb(ctx, climbID(1), 50)
	if err != nil || len(rows) != 1 || rows[0].ElevationGainM != nil {
		t.Fatalf("rows %+v, err %v", rows, err)
	}
	wrote, err := client.RecordRunClimb(ctx, climbID(2), "u/x.json.gz", "ver-1", 20)
	if err != nil || !wrote {
		t.Fatalf("wrote %v, err %v", wrote, err)
	}
	if err := client.EnqueueRunClimbBackfill(ctx, climbID(2)); err != nil {
		t.Fatal(err)
	}
	want := []string{
		"/rest/v1/runs gt." + climbID(1) + " is.null ",
		`/rest/v1/rpc/record_run_climb   {"p_climb_m":20,"p_run_id":"` + climbID(2) + `","p_track_url":"u/x.json.gz","p_track_version":"ver-1"}`,
		`/rest/v1/rpc/enqueue_run_climb_backfill   {"p_after":"` + climbID(2) + `"}`,
	}
	if strings.Join(seen, "\n") != strings.Join(want, "\n") {
		t.Fatalf("requests:\n%s\nwant:\n%s", strings.Join(seen, "\n"), strings.Join(want, "\n"))
	}
}

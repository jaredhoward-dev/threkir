package internal

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"reflect"
	"testing"
	"time"
)

// The case table the Edge Function replays too
// (`strava-import/other_upload.test.ts`), so the webhook path and the linked
// account's sync answer the same for the same pair of activities.
func TestIsOtherStravaUpload_SharedFixture(t *testing.T) {
	raw, err := os.ReadFile("../../../fixtures/strava_other_upload_cases.json")
	if err != nil {
		t.Fatal(err)
	}
	type caseEffort struct {
		StartS    int64   `json:"start_s"`
		DistanceM float64 `json:"distance_m"`
		DurationS int     `json:"duration_s"`
	}
	var fixture struct {
		Cases []struct {
			Name        string       `json:"name"`
			Candidate   caseEffort   `json:"candidate"`
			Held        []caseEffort `json:"held"`
			OtherUpload bool         `json:"other_upload"`
		} `json:"cases"`
	}
	if err := json.Unmarshal(raw, &fixture); err != nil {
		t.Fatal(err)
	}
	if len(fixture.Cases) < 16 {
		t.Fatalf("only %d cases in the fixture", len(fixture.Cases))
	}
	t0 := ms("2026-04-15T07:00:00Z")
	effort := func(e caseEffort) TimedEffort {
		return TimedEffort{
			RunIdentity: RunIdentity{StartedAtMs: t0 + e.StartS*1000, DistanceM: e.DistanceM},
			DurationS:   e.DurationS,
		}
	}
	yes, no := 0, 0
	for _, c := range fixture.Cases {
		held := make([]TimedEffort, 0, len(c.Held))
		for _, h := range c.Held {
			held = append(held, effort(h))
		}
		if got := IsOtherStravaUpload(effort(c.Candidate), held); got != c.OtherUpload {
			t.Errorf("%s: got %v, want %v", c.Name, got, c.OtherUpload)
		}
		if c.OtherUpload {
			yes++
		} else {
			no++
		}
	}
	if yes == 0 || no == 0 {
		t.Fatalf("the fixture has %d copies and %d distinct runs; it needs both", yes, no)
	}
}

func TestIsOtherStravaUpload_NoDistanceIsNeverACopy(t *testing.T) {
	t0 := ms("2026-04-15T07:00:00Z")
	held := []TimedEffort{{RunIdentity: RunIdentity{StartedAtMs: t0, DistanceM: 0}, DurationS: 600}}
	candidate := TimedEffort{RunIdentity: RunIdentity{StartedAtMs: t0 + 10_000, DistanceM: 0}, DurationS: 600}
	if IsOtherStravaUpload(candidate, held) {
		t.Error("two distance-less Strava activities were taken for one run")
	}
}

func TestStoredStravaDurationS(t *testing.T) {
	for _, tc := range []struct{ moving, elapsed, want int }{
		{1800, 1900, 1800},
		{0, 1900, 1900},
		{0, 0, 0},
	} {
		if got := storedStravaDurationS(&StravaActivity{MovingTime: tc.moving, ElapsedTime: tc.elapsed}); got != tc.want {
			t.Errorf("moving %d, elapsed %d: got %d, want %d", tc.moving, tc.elapsed, got, tc.want)
		}
	}
}

// A new Strava activity against a run already here from Strava under another
// id: one run a watch and a phone each uploaded is saved once, and the next
// repeat of a track session is saved although it starts inside the window and
// measures the same as the one before it. The same holds against another
// provider's runs, except that one with no duration is judged by start and
// distance (decisions § 3463).
func TestStravaEvent_ARunIsACopyOnlyWhenUnderWayTogether(t *testing.T) {
	rep := &StravaActivity{
		ID: 100, Name: "400", Distance: 400, MovingTime: 90, ElapsedTime: 90,
		StartDate: "2026-05-11T10:02:30Z", Type: "Run", SportType: "Run",
	}
	long := &StravaActivity{
		ID: 100, Name: "Morning Run", Distance: 10000, MovingTime: 3000,
		StartDate: "2026-05-11T10:00:20Z", Type: "Run", SportType: "Run",
	}
	repBefore := RunIdentity{StartedAtMs: ms("2026-05-11T10:00:00Z"), DistanceM: 400}
	longHeld := RunIdentity{StartedAtMs: ms("2026-05-11T10:00:00Z"), DistanceM: 10040}
	for _, tc := range []struct {
		name      string
		act       *StravaActivity
		strava    []TimedEffort
		elsewhere []TimedEffort
		inserts   int
	}{
		{"the repeat before it, from Strava", rep,
			[]TimedEffort{{RunIdentity: repBefore, DurationS: 90}}, nil, 1},
		{"the repeat before it ended the second this one began", rep,
			[]TimedEffort{{RunIdentity: repBefore, DurationS: 150}}, nil, 1},
		{"the repeat before it was still going", rep,
			[]TimedEffort{{RunIdentity: repBefore, DurationS: 151}}, nil, 0},
		{"the other upload of this run, from Strava", long,
			[]TimedEffort{{RunIdentity: longHeld, DurationS: 3010}}, nil, 0},
		{"a held Strava run with no duration", long,
			[]TimedEffort{{RunIdentity: longHeld}}, nil, 1},
		{"the repeat before it, from another provider", rep,
			nil, []TimedEffort{{RunIdentity: repBefore, DurationS: 90}}, 1},
		{"the repeat before it, from another provider, was still going", rep,
			nil, []TimedEffort{{RunIdentity: repBefore, DurationS: 151}}, 0},
		{"the same start and distance from another provider, with no duration", rep,
			nil, []TimedEffort{{RunIdentity: repBefore}}, 0},
		{"another provider's copy of this run", long,
			nil, []TimedEffort{{RunIdentity: longHeld, DurationS: 3010}}, 0},
	} {
		t.Run(tc.name, func(t *testing.T) {
			be := newFakeBackend()
			be.integrationByAthlete[200] = "user-A"
			be.tokensByUser["user-A"] = TokenPair{AccessToken: "at-A", RefreshToken: "rt-A"}
			be.nearStrava, be.nearIdentities = tc.strava, tc.elsewhere
			w := newStravaWorker(be, &fakeStrava{
				byActivity: map[int64]StravaActivityResult{100: {Status: StravaFetchOK, Activity: tc.act}},
			})
			job := &Job{ID: 1, Kind: "strava_event", Attempts: 1,
				Payload: stravaEventPayload(t, StravaEventPayload{
					ObjectType: "activity", AspectType: "create",
					ObjectID: 100, OwnerID: 200, EventTime: time.Now().Unix(),
				})}
			if err := w.handleStravaEvent(context.Background(), job); err != nil {
				t.Fatalf("handleStravaEvent: %v", err)
			}
			if len(be.insertedStravaRuns) != tc.inserts {
				t.Errorf("runs saved = %d, want %d", len(be.insertedStravaRuns), tc.inserts)
			}
		})
	}
}

// The read behind the guard tells a run from Strava from a run from anywhere
// else, each with the duration it is stored with.
func TestFetchRunsNear_SplitsStravaFromTheRest(t *testing.T) {
	var selected string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		selected = r.URL.Query().Get("select")
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`[
			{"id":"r1","started_at":"2026-05-11T10:00:00Z","distance_m":400,"duration_s":90,"source":"strava"},
			{"id":"r2","started_at":"2026-05-11T10:01:00Z","distance_m":5000,"duration_s":null,"source":"strava"},
			{"id":"r3","started_at":"2026-05-11T10:02:00Z","distance_m":5000,"duration_s":1800,"source":"garmin"},
			{"id":"r4","started_at":"2026-05-11T10:03:00Z","distance_m":null,"duration_s":600,"source":null},
			{"id":"r5","started_at":"not a time","distance_m":5000,"duration_s":600,"source":"strava"}
		]`))
	}))
	defer srv.Close()

	c := NewSupabaseClient(srv.URL, "service-key")
	got, err := c.FetchRunsNear(context.Background(), "user-A", ms("2026-05-11T10:00:00Z"), 180)
	if err != nil {
		t.Fatalf("read: %v", err)
	}
	if selected != "id,started_at,distance_m,duration_s,source" {
		t.Errorf("select=%q", selected)
	}
	want := HeldRuns{
		FromStrava: []TimedEffort{
			{RunIdentity: RunIdentity{StartedAtMs: ms("2026-05-11T10:00:00Z"), DistanceM: 400}, DurationS: 90},
			{RunIdentity: RunIdentity{StartedAtMs: ms("2026-05-11T10:01:00Z"), DistanceM: 5000}},
		},
		FromElsewhere: []TimedEffort{
			{RunIdentity: RunIdentity{StartedAtMs: ms("2026-05-11T10:02:00Z"), DistanceM: 5000}, DurationS: 1800},
			{RunIdentity: RunIdentity{StartedAtMs: ms("2026-05-11T10:03:00Z"), DistanceM: 0}, DurationS: 600},
		},
		// The unreadable one too, or the insert would name it for ever.
		IDs: []string{"r1", "r2", "r3", "r4", "r5"},
	}
	if !reflect.DeepEqual(got, want) {
		t.Errorf("got %+v\nwant %+v", got, want)
	}
}

func TestIsStoredCopy_SharedFixture(t *testing.T) {
	raw, err := os.ReadFile("../../../fixtures/strava_other_upload_cases.json")
	if err != nil {
		t.Fatal(err)
	}
	type caseRun struct {
		StartS    int64   `json:"start_s"`
		DistanceM float64 `json:"distance_m"`
		DurationS int     `json:"duration_s"`
	}
	var fixture struct {
		Cases []struct {
			Name       string    `json:"name"`
			Candidate  caseRun   `json:"candidate"`
			Held       []caseRun `json:"held"`
			StoredCopy bool      `json:"stored_copy"`
		} `json:"stored_copy_cases"`
	}
	if err := json.Unmarshal(raw, &fixture); err != nil {
		t.Fatal(err)
	}
	if len(fixture.Cases) < 23 {
		t.Fatalf("only %d cases in the fixture", len(fixture.Cases))
	}
	t0 := ms("2026-04-15T07:00:00Z")
	effort := func(r caseRun) TimedEffort {
		return TimedEffort{
			RunIdentity: RunIdentity{StartedAtMs: t0 + r.StartS*1000, DistanceM: r.DistanceM},
			DurationS:   r.DurationS,
		}
	}
	for _, c := range fixture.Cases {
		held := make([]TimedEffort, 0, len(c.Held))
		for _, h := range c.Held {
			held = append(held, effort(h))
		}
		if got := IsStoredCopy(effort(c.Candidate), held); got != c.StoredCopy {
			t.Errorf("%s: got %v, want %v", c.Name, got, c.StoredCopy)
		}
	}
}

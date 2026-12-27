package internal

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"
)

type racingRun struct {
	id     string
	source string
	effort StravaEffort
}

// racingBackend answers the read and the insert as the database does, one
// store behind both, with the insert checked and made in one step
// (insert_strava_run). The first `readers` reads wait for each other, so
// every worker has decided on the same history before any has saved.
type racingBackend struct {
	*fakeBackend
	runs     []racingRun
	readers  int
	bothRead sync.WaitGroup
	// beforeInsert runs ahead of each insert: another writer's chance.
	beforeInsert func(b *racingBackend, attempt int)
	inserts      int
}

func (b *racingBackend) near(aroundMs int64, toleranceS int) []racingRun {
	var out []racingRun
	for _, r := range b.runs {
		if d := r.effort.StartedAtMs - aroundMs; d >= -int64(toleranceS)*1000 && d <= int64(toleranceS)*1000 {
			out = append(out, r)
		}
	}
	return out
}

func (b *racingBackend) FetchRunsNear(_ context.Context, _ string, aroundMs int64, toleranceS int) (HeldRuns, error) {
	b.mu.Lock()
	var held HeldRuns
	for _, r := range b.near(aroundMs, toleranceS) {
		held.IDs = append(held.IDs, r.id)
		if r.source == "strava" {
			held.FromStrava = append(held.FromStrava, r.effort)
		} else {
			held.FromElsewhere = append(held.FromElsewhere, r.effort.RunIdentity)
		}
	}
	wait := b.readers > 0
	b.readers--
	b.mu.Unlock()
	if wait {
		b.bothRead.Done()
		b.bothRead.Wait()
	}
	return held, nil
}

func (b *racingBackend) InsertStravaRun(ctx context.Context, userID string, act *StravaActivity, seen []string) (*IngestedRunInfo, error) {
	b.mu.Lock()
	b.inserts++
	if b.beforeInsert != nil {
		b.beforeInsert(b, b.inserts)
	}
	for _, r := range b.near(ms(act.StartDate), CrossProviderStartToleranceS) {
		if !slices.Contains(seen, r.id) {
			b.mu.Unlock()
			return nil, ErrStravaRunAppeared
		}
	}
	b.runs = append(b.runs, racingRun{id: fmt.Sprintf("run-%d", act.ID), source: "strava", effort: StravaEffort{
		RunIdentity: RunIdentity{StartedAtMs: ms(act.StartDate), DistanceM: act.Distance},
		DurationS:   storedStravaDurationS(act),
	}})
	b.mu.Unlock()
	return b.fakeBackend.InsertStravaRun(ctx, userID, act, seen)
}

func newRacingBackend(readers int) *racingBackend {
	be := &racingBackend{fakeBackend: newFakeBackend(), readers: readers}
	be.bothRead.Add(readers)
	be.integrationByAthlete[200] = "user-A"
	be.tokensByUser["user-A"] = TokenPair{AccessToken: "at-A", RefreshToken: "rt-A"}
	return be
}

func (b *racingBackend) handle(t *testing.T, act *StravaActivity) error {
	t.Helper()
	w := newStravaWorker(b.fakeBackend, &fakeStrava{
		byActivity: map[int64]StravaActivityResult{act.ID: {Status: StravaFetchOK, Activity: act}},
	})
	w.Backend = b
	return w.handleStravaEvent(context.Background(), &Job{ID: act.ID, Kind: "strava_event", Attempts: 1,
		Payload: stravaEventPayload(t, StravaEventPayload{ObjectType: "activity", AspectType: "create",
			ObjectID: act.ID, OwnerID: 200, EventTime: time.Now().Unix()})})
}

func raceActivity(id int64, start string, distance float64, seconds int) *StravaActivity {
	return &StravaActivity{ID: id, Distance: distance, MovingTime: seconds, StartDate: start, SportType: "Run"}
}

func TestStravaEvent_TwoWorkersAtOnce(t *testing.T) {
	for _, tc := range []struct {
		name          string
		first, second *StravaActivity
		want          int
	}{
		{"two uploads of one run are saved once",
			raceActivity(100, "2026-05-11T10:00:00Z", 10000, 3000),
			raceActivity(101, "2026-05-11T10:00:20Z", 10040, 3010), 1},
		{"two repeats of a track session are both saved",
			raceActivity(100, "2026-05-11T10:00:00Z", 400, 90),
			raceActivity(101, "2026-05-11T10:02:30Z", 400, 90), 2},
	} {
		t.Run(tc.name, func(t *testing.T) {
			be := newRacingBackend(2)
			var done sync.WaitGroup
			for _, act := range []*StravaActivity{tc.first, tc.second} {
				done.Add(1)
				go func() {
					defer done.Done()
					if err := be.handle(t, act); err != nil {
						t.Errorf("activity %d: %v", act.ID, err)
					}
				}()
			}
			done.Wait()
			if len(be.insertedStravaRuns) != tc.want {
				t.Errorf("runs saved = %d, want %d: %v", len(be.insertedStravaRuns), tc.want, be.insertedStravaRuns)
			}
		})
	}
}

func TestStravaEvent_AnotherProvidersCopySavedAfterTheReadIsFound(t *testing.T) {
	be := newRacingBackend(0)
	be.beforeInsert = func(b *racingBackend, attempt int) {
		if attempt == 1 {
			b.runs = append(b.runs, racingRun{id: "garmin-1", source: "garmin", effort: StravaEffort{
				RunIdentity: RunIdentity{StartedAtMs: ms("2026-05-11T09:59:50Z"), DistanceM: 10050}}})
		}
	}
	if err := be.handle(t, raceActivity(100, "2026-05-11T10:00:00Z", 10000, 3000)); err != nil {
		t.Fatal(err)
	}
	if len(be.insertedStravaRuns) != 0 {
		t.Errorf("a second copy was saved: %v", be.insertedStravaRuns)
	}
}

func TestStravaEvent_RunsThatKeepArrivingMakeTheEventWait(t *testing.T) {
	be := newRacingBackend(0)
	be.beforeInsert = func(b *racingBackend, attempt int) {
		b.runs = append(b.runs, racingRun{id: fmt.Sprintf("other-%d", attempt), source: "app",
			effort: StravaEffort{RunIdentity: RunIdentity{StartedAtMs: ms("2026-05-11T10:01:00Z"), DistanceM: 100}}})
	}
	var wait *RetryAfterError
	if err := be.handle(t, raceActivity(100, "2026-05-11T10:00:00Z", 10000, 3000)); !errors.As(err, &wait) {
		t.Fatalf("got %v, want a retry", err)
	}
	if be.inserts != stravaInsertAttempts || len(be.insertedStravaRuns) != 0 {
		t.Errorf("asked %d times, saved %v", be.inserts, be.insertedStravaRuns)
	}
}

func TestStravaEvent_AMissingInsertFunctionMakesTheEventWait(t *testing.T) {
	be := newRacingBackend(0)
	be.insertStravaRunErr = &HTTPError{StatusCode: http.StatusNotFound, Body: `{"code":"PGRST202"}`}
	var wait *RetryAfterError
	if err := be.handle(t, raceActivity(100, "2026-05-11T10:00:00Z", 10000, 3000)); !errors.As(err, &wait) {
		t.Fatalf("got %v, want a retry", err)
	}
}

func TestInsertStravaRunReadsTheDatabasesAnswer(t *testing.T) {
	for _, tc := range []struct {
		name, body string
		want       error
	}{
		{"saved", `[{"id":"run-1","inserted":true}]`, nil},
		{"a run not compared", `[{"id":"run-9","inserted":false}]`, ErrStravaRunAppeared},
		{"no row kept", `[]`, ErrStravaRunNotKept},
	} {
		t.Run(tc.name, func(t *testing.T) {
			var call struct {
				Seen      []string `json:"p_seen"`
				Tolerance int      `json:"p_tolerance_s"`
			}
			client := newSupabaseTestServer(t, func(w http.ResponseWriter, r *http.Request) {
				if !strings.HasSuffix(r.URL.Path, "/rpc/insert_strava_run") {
					_, _ = w.Write([]byte(`[]`))
					return
				}
				if err := json.NewDecoder(r.Body).Decode(&call); err != nil {
					t.Error(err)
				}
				_, _ = w.Write([]byte(tc.body))
			})
			info, err := client.InsertStravaRun(context.Background(), "user-A",
				raceActivity(7, "2026-05-11T10:00:00Z", 5000, 1500), []string{"held-1"})
			if !errors.Is(err, tc.want) {
				t.Fatalf("err = %v, want %v", err, tc.want)
			}
			if tc.want == nil && (info.ID != "run-1" || info.UserID != "user-A") {
				t.Errorf("info = %+v", info)
			}
			if !slices.Equal(call.Seen, []string{"held-1"}) || call.Tolerance != CrossProviderStartToleranceS {
				t.Errorf("asked with %+v", call)
			}
		})
	}
}

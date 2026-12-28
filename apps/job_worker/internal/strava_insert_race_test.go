package internal

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"os"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"
)

type racingRun struct {
	id     string
	source string
	effort TimedEffort
	// deleted: in Recently deleted, so only the insert names it.
	deleted bool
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
		if r.deleted {
			continue
		}
		held.IDs = append(held.IDs, r.id)
		if r.source == "strava" {
			held.FromStrava = append(held.FromStrava, r.effort)
		} else {
			held.FromElsewhere = append(held.FromElsewhere, r.effort)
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
	appeared, refused := &StravaRunAppearedError{}, false
	for _, r := range b.near(ms(act.StartDate), CrossProviderStartToleranceS) {
		if slices.Contains(seen, r.id) {
			continue
		}
		refused = true
		if r.deleted {
			appeared.Deleted = append(appeared.Deleted, DeletedRunNear{ID: r.id, Effort: r.effort})
		}
	}
	if refused {
		b.mu.Unlock()
		return nil, appeared
	}
	b.runs = append(b.runs, racingRun{id: fmt.Sprintf("run-%d", act.ID), source: "strava", effort: TimedEffort{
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
			b.runs = append(b.runs, racingRun{id: "garmin-1", source: "garmin", effort: TimedEffort{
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

// A run deleted here is not brought back by its Strava copy while it is in
// Recently deleted, and nothing else is refused for its sake (decisions § 3484).
func TestStravaEvent_ARunInRecentlyDeletedIsNotAddedAgain(t *testing.T) {
	run := func(id, start string, distance float64, seconds int, deleted bool) racingRun {
		return racingRun{id: id, source: "app", deleted: deleted, effort: TimedEffort{
			RunIdentity: RunIdentity{StartedAtMs: ms(start), DistanceM: distance}, DurationS: seconds}}
	}
	long := raceActivity(100, "2026-05-11T10:00:00Z", 10000, 3000)
	lap := raceActivity(100, "2026-05-11T10:01:30Z", 300, 60)
	for _, tc := range []struct {
		name string
		act  *StravaActivity
		runs []racingRun
		want int
	}{
		{"the same effort", long, []racingRun{run("d1", "2026-05-11T09:59:50Z", 10050, 3010, true)}, 0},
		{"a deleted false start", long, []racingRun{run("d1", "2026-05-11T09:59:00Z", 400, 50, true)}, 1},
		{"the lap before it, which had ended", lap, []racingRun{run("d1", "2026-05-11T10:00:00Z", 300, 60, true)}, 1},
		{"a false start and the same effort", long, []racingRun{
			run("d1", "2026-05-11T09:59:00Z", 400, 50, true), run("d2", "2026-05-11T10:00:05Z", 9990, 2990, true)}, 0},
		{"a deleted lap beside another held one", lap, []racingRun{
			run("d1", "2026-05-11T10:00:00Z", 300, 60, true), run("h1", "2026-05-11T10:03:00Z", 300, 60, false)}, 1},
	} {
		t.Run(tc.name, func(t *testing.T) {
			be := newRacingBackend(0)
			be.runs = tc.runs
			if err := be.handle(t, tc.act); err != nil {
				t.Fatal(err)
			}
			if len(be.insertedStravaRuns) != tc.want {
				t.Errorf("runs saved = %d, want %d", len(be.insertedStravaRuns), tc.want)
			}
		})
	}
}

func TestStravaEvent_ARunDeletedOrRestoredWhileDecidingIsStillSeen(t *testing.T) {
	copyOf := racingRun{id: "app-1", source: "app", effort: TimedEffort{
		RunIdentity: RunIdentity{StartedAtMs: ms("2026-05-11T10:00:05Z"), DistanceM: 10050}, DurationS: 3010}}
	for _, deleted := range []bool{true, false} {
		be := newRacingBackend(0)
		be.beforeInsert = func(b *racingBackend, attempt int) {
			if attempt == 1 {
				moved := copyOf
				moved.deleted = deleted
				b.runs = append(b.runs, moved)
			}
		}
		if err := be.handle(t, raceActivity(100, "2026-05-11T10:00:00Z", 10000, 3000)); err != nil {
			t.Fatal(err)
		}
		if len(be.insertedStravaRuns) != 0 {
			t.Errorf("deleted=%v: a second copy was saved: %v", deleted, be.insertedStravaRuns)
		}
	}
}

func TestStravaEvent_RunsThatKeepArrivingMakeTheEventWait(t *testing.T) {
	be := newRacingBackend(0)
	be.beforeInsert = func(b *racingBackend, attempt int) {
		b.runs = append(b.runs, racingRun{id: fmt.Sprintf("other-%d", attempt), source: "app",
			effort: TimedEffort{RunIdentity: RunIdentity{StartedAtMs: ms("2026-05-11T10:01:00Z"), DistanceM: 100}}})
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
				Deleted   bool     `json:"p_with_deleted"`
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
			if !slices.Equal(call.Seen, []string{"held-1"}) || call.Tolerance != CrossProviderStartToleranceS || !call.Deleted {
				t.Errorf("asked with %+v", call)
			}
		})
	}
}

func TestInsertStravaRunNamesTheDeletedRunsNearIt(t *testing.T) {
	answer := `[{"id":"live","inserted":false,"deleted":false,"started_at":"2026-05-11T10:00:01+00:00","distance_m":100,"duration_s":30},
		{"id":"d1","inserted":false,"deleted":true,"started_at":"2026-05-11T10:00:05.25+00:00","distance_m":5010.5,"duration_s":1490},
		{"id":"d2","inserted":false,"deleted":true,"started_at":"2026-05-11T10:02:00+00:00","distance_m":null,"duration_s":null}]`
	client := newSupabaseTestServer(t, func(w http.ResponseWriter, r *http.Request) {
		if strings.HasSuffix(r.URL.Path, "/rpc/insert_strava_run") {
			_, _ = w.Write([]byte(answer))
			return
		}
		_, _ = w.Write([]byte(`[]`))
	})
	_, err := client.InsertStravaRun(context.Background(), "user-A", raceActivity(7, "2026-05-11T10:00:00Z", 5000, 1500), nil)
	var appeared *StravaRunAppearedError
	if !errors.As(err, &appeared) || !errors.Is(err, ErrStravaRunAppeared) {
		t.Fatalf("err = %v", err)
	}
	want := []DeletedRunNear{
		{ID: "d1", Effort: TimedEffort{RunIdentity: RunIdentity{StartedAtMs: ms("2026-05-11T10:00:05Z") + 250, DistanceM: 5010.5}, DurationS: 1490}},
		{ID: "d2", Effort: TimedEffort{RunIdentity: RunIdentity{StartedAtMs: ms("2026-05-11T10:02:00Z")}}},
	}
	if !slices.Equal(appeared.Deleted, want) {
		t.Errorf("deleted = %+v, want %+v", appeared.Deleted, want)
	}
}

func TestIsDeletedRun_SharedFixture(t *testing.T) {
	raw, err := os.ReadFile("../../../fixtures/strava_other_upload_cases.json")
	if err != nil {
		t.Fatal(err)
	}
	type caseRun struct {
		StartS    int64    `json:"start_s"`
		DistanceM *float64 `json:"distance_m"`
		DurationS *int     `json:"duration_s"`
	}
	var fixture struct {
		Cases []struct {
			Name       string  `json:"name"`
			Candidate  caseRun `json:"candidate"`
			Deleted    caseRun `json:"deleted"`
			DeletedRun bool    `json:"deleted_run"`
		} `json:"deleted_run_cases"`
	}
	if err := json.Unmarshal(raw, &fixture); err != nil {
		t.Fatal(err)
	}
	if len(fixture.Cases) < 15 {
		t.Fatalf("only %d cases in the fixture", len(fixture.Cases))
	}
	effort := func(r caseRun) TimedEffort {
		e := TimedEffort{RunIdentity: RunIdentity{StartedAtMs: ms("2026-04-15T07:00:00Z") + r.StartS*1000}}
		if r.DistanceM != nil {
			e.DistanceM = *r.DistanceM
		}
		if r.DurationS != nil {
			e.DurationS = *r.DurationS
		}
		return e
	}
	for _, c := range fixture.Cases {
		if got := IsDeletedRun(effort(c.Candidate), effort(c.Deleted)); got != c.DeletedRun {
			t.Errorf("%s: got %v, want %v", c.Name, got, c.DeletedRun)
		}
	}
}

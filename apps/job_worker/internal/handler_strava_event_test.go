package internal

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"reflect"
	"strings"
	"testing"
	"time"
)

// stravaEventPayload marshals a StravaEventPayload as the job
// queue would store it (json.RawMessage).
func stravaEventPayload(t *testing.T, p StravaEventPayload) json.RawMessage {
	t.Helper()
	b, err := json.Marshal(p)
	if err != nil {
		t.Fatal(err)
	}
	return b
}

func newStravaWorker(be Backend, st StravaIngestor) *Worker {
	w := newTestWorker(be, nil)
	w.Strava = st
	return w
}

func TestStravaEvent_ADeleteForAnAthleteNobodyIsLinkedToIsDropped(t *testing.T) {
	be := newFakeBackend()
	st := &fakeStrava{}
	be.jobs = []*Job{{
		ID: 1, Kind: "strava_event",
		Payload: stravaEventPayload(t, StravaEventPayload{
			ObjectType: "activity", AspectType: "delete",
			ObjectID: 100, OwnerID: 200, EventTime: time.Now().Unix(),
		}),
	}}
	w := newStravaWorker(be, st)
	ctx, cancel := context.WithTimeout(context.Background(), 200*time.Millisecond)
	defer cancel()
	_ = w.Run(ctx)

	if len(be.finished) != 1 || be.finished[0].Status != "done" {
		t.Fatalf("delete aspect should finish done; got %v", be.finished)
	}
	if len(st.activityCalls) != 0 {
		t.Errorf("an unlinked athlete's delete must not hit Strava; got %d activity fetches", len(st.activityCalls))
	}
	if len(be.insertedStravaRuns) != 0 {
		t.Errorf("a delete must not insert a runs row; got %d", len(be.insertedStravaRuns))
	}
}

func TestStravaEvent_DropsUnknownAthlete(t *testing.T) {
	be := newFakeBackend()
	// integrationByAthlete empty → owner 200 has no integration
	st := &fakeStrava{}
	be.jobs = []*Job{{
		ID: 1, Kind: "strava_event",
		Payload: stravaEventPayload(t, StravaEventPayload{
			ObjectType: "activity", AspectType: "create",
			ObjectID: 100, OwnerID: 200, EventTime: time.Now().Unix(),
		}),
	}}
	w := newStravaWorker(be, st)
	ctx, cancel := context.WithTimeout(context.Background(), 200*time.Millisecond)
	defer cancel()
	_ = w.Run(ctx)

	if len(be.finished) != 1 || be.finished[0].Status != "done" {
		t.Fatalf("unknown athlete should finish done (Strava stops retry); got %v", be.finished)
	}
	if len(st.activityCalls) != 0 {
		t.Errorf("unknown athlete must short-circuit before the activity fetch")
	}
}

func TestStravaEvent_SkipsAlreadyImported(t *testing.T) {
	be := newFakeBackend()
	be.integrationByAthlete[200] = "user-A"
	be.stravaRuns[importedKey{"user-A", 100}] = &StravaRunRef{ID: "run-100"}
	st := &fakeStrava{}
	be.jobs = []*Job{{
		ID: 1, Kind: "strava_event",
		Payload: stravaEventPayload(t, StravaEventPayload{
			ObjectType: "activity", AspectType: "create",
			ObjectID: 100, OwnerID: 200, EventTime: time.Now().Unix(),
		}),
	}}
	w := newStravaWorker(be, st)
	ctx, cancel := context.WithTimeout(context.Background(), 200*time.Millisecond)
	defer cancel()
	_ = w.Run(ctx)

	if len(be.finished) != 1 || be.finished[0].Status != "done" {
		t.Fatalf("already-imported short-circuits to done; got %v", be.finished)
	}
	if len(st.activityCalls) != 0 {
		t.Errorf("already-imported must not refetch activity")
	}
}

func TestStravaEvent_HappyPathInsertsRunAndUploadsTrack(t *testing.T) {
	be := newFakeBackend()
	be.integrationByAthlete[200] = "user-A"
	be.tokensByUser["user-A"] = TokenPair{AccessToken: "at-A", RefreshToken: "rt-A"}

	ele := 12.5
	st := &fakeStrava{
		byActivity: map[int64]StravaActivityResult{
			100: {Status: StravaFetchOK, Activity: &StravaActivity{
				ID: 100, Name: "Morning Run", Distance: 5000, MovingTime: 1500,
				ElapsedTime: 1600, TotalElevationGain: ptr(50.0), StartDate: "2026-05-11T10:00:00Z",
				Type: "Run", SportType: "Run",
			}},
		},
		streamsByActivity: map[int64]map[string]StravaStream{
			100: {
				"latlng":   {Data: []json.RawMessage{json.RawMessage(`[51.5,-0.1]`), json.RawMessage(`[51.6,-0.2]`)}},
				"altitude": {Data: []json.RawMessage{json.RawMessage(`12.5`), json.RawMessage(`13.0`)}},
				"time":     {Data: []json.RawMessage{json.RawMessage(`0`), json.RawMessage(`5`)}},
			},
		},
	}
	_ = ele

	be.jobs = []*Job{{
		ID: 1, Kind: "strava_event",
		Payload: stravaEventPayload(t, StravaEventPayload{
			ObjectType: "activity", AspectType: "create",
			ObjectID: 100, OwnerID: 200, EventTime: time.Now().Unix(),
		}),
	}}
	// Seed the dedupe row so the rollback path has something to delete
	// (mirrors what the HTTP endpoint did before enqueueing the job).
	be.webhookEvents[stravaEventID(StravaEventPayload{
		OwnerID: 200, ObjectID: 100, AspectType: "create",
	})] = true

	w := newStravaWorker(be, st)
	ctx, cancel := context.WithTimeout(context.Background(), 200*time.Millisecond)
	defer cancel()
	_ = w.Run(ctx)

	if len(be.finished) != 1 || be.finished[0].Status != "done" {
		t.Fatalf("happy path must finish done; got %v", be.finished)
	}
	if len(be.insertedStravaRuns) != 1 {
		t.Fatalf("expected 1 runs row inserted; got %d", len(be.insertedStravaRuns))
	}
	row := be.insertedStravaRuns[0]
	if row.UserID != "user-A" || row.ActivityID != 100 {
		t.Errorf("inserted row=%+v", row)
	}
	if len(be.uploaded) != 1 {
		t.Errorf("expected 1 Storage upload (gzipped track); got %d", len(be.uploaded))
	}
	if len(be.trackSettles) != 1 {
		t.Errorf("expected the run settled once; got %d", len(be.trackSettles))
	}
	if !strings.HasSuffix(be.trackSettles[0].URL, "/run-100.json.gz") {
		t.Errorf("track_url path=%q does not match {userId}/{runId}.json.gz",
			be.trackSettles[0].URL)
	}
}

// A dual-connected runner's Garmin watch auto-uploads to Strava while the
// same effort already landed under another source (a Garmin ZIP import). The
// strava_id dedupe misses it (different provider id), so the handler must
// consult the cross-provider guard and skip the insert.
func TestStravaEvent_SkipsCrossProviderDuplicate(t *testing.T) {
	be := newFakeBackend()
	be.integrationByAthlete[200] = "user-A"
	be.tokensByUser["user-A"] = TokenPair{AccessToken: "at-A", RefreshToken: "rt-A"}
	st := &fakeStrava{
		byActivity: map[int64]StravaActivityResult{
			100: {Status: StravaFetchOK, Activity: &StravaActivity{
				ID: 100, Name: "Morning Run", Distance: 10000, MovingTime: 3000,
				StartDate: "2026-05-11T10:00:00Z", Type: "Run", SportType: "Run",
			}},
		},
	}
	// An existing run (any source) starting 90s earlier, ~same distance.
	be.nearIdentities = []TimedEffort{
		{RunIdentity: RunIdentity{StartedAtMs: ms("2026-05-11T09:58:30Z"), DistanceM: 10100}, DurationS: 3000},
	}
	be.jobs = []*Job{{
		ID: 1, Kind: "strava_event",
		Payload: stravaEventPayload(t, StravaEventPayload{
			ObjectType: "activity", AspectType: "create",
			ObjectID: 100, OwnerID: 200, EventTime: time.Now().Unix(),
		}),
	}}
	w := newStravaWorker(be, st)
	ctx, cancel := context.WithTimeout(context.Background(), 200*time.Millisecond)
	defer cancel()
	_ = w.Run(ctx)

	if len(be.finished) != 1 || be.finished[0].Status != "done" {
		t.Fatalf("cross-provider duplicate should finish done; got %v", be.finished)
	}
	if len(be.insertedStravaRuns) != 0 {
		t.Errorf("cross-provider duplicate must NOT insert a runs row; got %d", len(be.insertedStravaRuns))
	}
}

// A near-duplicate read that failed says nothing about whether the effort is
// here, whatever it failed with: the event waits, saves nothing and reads
// again. The second attempt finds the copy, or saves the run once.
func TestStravaEvent_AFailedNearDuplicateReadWaitsInsteadOfSaving(t *testing.T) {
	held := []TimedEffort{{RunIdentity: RunIdentity{StartedAtMs: ms("2026-05-11T09:58:30Z"), DistanceM: 10100}, DurationS: 3000}}
	for _, tc := range []struct {
		name    string
		err     error
		near    []TimedEffort
		inserts int
	}{
		{"an outage, then the copy is found", &HTTPError{StatusCode: 503}, held, 0},
		{"a refusal, then the copy is found", &HTTPError{StatusCode: 400, Body: "bad filter"}, held, 0},
		{"an unreadable answer, then nothing is near", errors.New("invalid character '<'"), nil, 1},
	} {
		t.Run(tc.name, func(t *testing.T) {
			be := newFakeBackend()
			be.integrationByAthlete[200] = "user-A"
			be.tokensByUser["user-A"] = TokenPair{AccessToken: "at-A", RefreshToken: "rt-A"}
			be.nearIdentities, be.nearIdentitiesErr = tc.near, tc.err
			w := newStravaWorker(be, &fakeStrava{
				byActivity: map[int64]StravaActivityResult{
					100: {Status: StravaFetchOK, Activity: &StravaActivity{
						ID: 100, Name: "Morning Run", Distance: 10000, MovingTime: 3000,
						StartDate: "2026-05-11T10:00:00Z", Type: "Run", SportType: "Run",
					}},
				},
			})
			job := &Job{ID: 1, Kind: "strava_event", Attempts: 1,
				Payload: stravaEventPayload(t, StravaEventPayload{
					ObjectType: "activity", AspectType: "create",
					ObjectID: 100, OwnerID: 200, EventTime: time.Now().Unix(),
				})}

			var wait *RetryAfterError
			if err := w.handleStravaEvent(context.Background(), job); !errors.As(err, &wait) {
				t.Fatalf("first attempt = %v, want a retry", err)
			}
			if len(be.insertedStravaRuns) != 0 {
				t.Fatalf("a run was saved on an unread history: %v", be.insertedStravaRuns)
			}
			if err := w.handleStravaEvent(context.Background(), job); err != nil {
				t.Fatalf("second attempt = %v", err)
			}
			if len(be.insertedStravaRuns) != tc.inserts {
				t.Errorf("runs saved = %d, want %d", len(be.insertedStravaRuns), tc.inserts)
			}
		})
	}
}

// A distinct run at a nearby time but a different distance must still ingest —
// the guard gates on BOTH axes.
func TestStravaEvent_IngestsWhenNearRunIsDifferentDistance(t *testing.T) {
	be := newFakeBackend()
	be.integrationByAthlete[200] = "user-A"
	be.tokensByUser["user-A"] = TokenPair{AccessToken: "at-A", RefreshToken: "rt-A"}
	st := &fakeStrava{
		byActivity: map[int64]StravaActivityResult{
			100: {Status: StravaFetchOK, Activity: &StravaActivity{
				ID: 100, Name: "Morning Run", Distance: 10000, MovingTime: 3000,
				StartDate: "2026-05-11T10:00:00Z", Type: "Run", SportType: "Run",
			}},
		},
	}
	// A nearby-start run but 40% shorter — a warm-up, not the same effort.
	be.nearIdentities = []TimedEffort{
		{RunIdentity: RunIdentity{StartedAtMs: ms("2026-05-11T09:59:00Z"), DistanceM: 6000}, DurationS: 3000},
	}
	be.jobs = []*Job{{
		ID: 1, Kind: "strava_event",
		Payload: stravaEventPayload(t, StravaEventPayload{
			ObjectType: "activity", AspectType: "create",
			ObjectID: 100, OwnerID: 200, EventTime: time.Now().Unix(),
		}),
	}}
	w := newStravaWorker(be, st)
	ctx, cancel := context.WithTimeout(context.Background(), 200*time.Millisecond)
	defer cancel()
	_ = w.Run(ctx)

	if len(be.insertedStravaRuns) != 1 {
		t.Fatalf("a distinct nearby run must still ingest; got %d inserts", len(be.insertedStravaRuns))
	}
}

func TestStravaEvent_DropsNonRunnableSport(t *testing.T) {
	be := newFakeBackend()
	be.integrationByAthlete[200] = "user-A"
	be.tokensByUser["user-A"] = TokenPair{AccessToken: "at-A", RefreshToken: "rt-A"}
	st := &fakeStrava{
		byActivity: map[int64]StravaActivityResult{
			100: {Status: StravaFetchOK, Activity: &StravaActivity{
				ID: 100, Name: "Bike ride", Distance: 20000, MovingTime: 3000,
				StartDate: "2026-05-11T10:00:00Z", Type: "Ride", SportType: "Ride",
			}},
		},
	}
	be.jobs = []*Job{{
		ID: 1, Kind: "strava_event",
		Payload: stravaEventPayload(t, StravaEventPayload{
			ObjectType: "activity", AspectType: "create",
			ObjectID: 100, OwnerID: 200, EventTime: time.Now().Unix(),
		}),
	}}
	w := newStravaWorker(be, st)
	ctx, cancel := context.WithTimeout(context.Background(), 200*time.Millisecond)
	defer cancel()
	_ = w.Run(ctx)

	if len(be.finished) != 1 || be.finished[0].Status != "done" {
		t.Fatalf("ride should finish done (silently drop); got %v", be.finished)
	}
	if len(be.insertedStravaRuns) != 0 {
		t.Errorf("ride must not insert a runs row")
	}
}

func TestStravaEvent_RateLimitDefersAndRollsBackDedupe(t *testing.T) {
	be := newFakeBackend()
	be.integrationByAthlete[200] = "user-A"
	be.tokensByUser["user-A"] = TokenPair{AccessToken: "at-A", RefreshToken: "rt-A"}
	st := &fakeStrava{
		byActivity: map[int64]StravaActivityResult{
			100: {Status: StravaFetchRateLimited},
		},
	}
	// Seed the dedupe row.
	dedupeKey := stravaEventID(StravaEventPayload{
		OwnerID: 200, ObjectID: 100, AspectType: "create", EventTime: 1700000000,
	})
	be.webhookEvents["strava:"+dedupeKey] = true

	be.jobs = []*Job{{
		ID: 1, Kind: "strava_event",
		Payload: stravaEventPayload(t, StravaEventPayload{
			ObjectType: "activity", AspectType: "create",
			ObjectID: 100, OwnerID: 200, EventTime: 1700000000,
		}),
	}}
	w := newStravaWorker(be, st)
	ctx, cancel := context.WithTimeout(context.Background(), 200*time.Millisecond)
	defer cancel()
	_ = w.Run(ctx)

	// 503 is transient — defer, not fail-permanent.
	if len(be.deferred) != 1 {
		t.Fatalf("rate-limited fetch should defer; got finished=%v deferred=%v",
			be.finished, be.deferred)
	}
	// Dedupe rollback so the retry isn't suppressed.
	if len(be.webhookDeletes) != 1 {
		t.Fatalf("expected the dedupe row to be deleted on retry; got deletes=%v", be.webhookDeletes)
	}
}

// A rate limit takes the notice back, and the database announces the run's
// records only while it is there (decisions § 3690).
func TestStravaEvent_ARetryPutsStravasNoticeBackBeforeTheRun(t *testing.T) {
	payload := StravaEventPayload{
		ObjectType: "activity", AspectType: "create",
		ObjectID: 100, OwnerID: 200, EventTime: 1700000000,
	}
	for name, noticeErr := range map[string]error{"recorded": nil, "refused": errors.New("unreachable")} {
		t.Run(name, func(t *testing.T) {
			be := newFakeBackend()
			be.integrationByAthlete[200] = "user-A"
			be.tokensByUser["user-A"] = TokenPair{AccessToken: "at-A", RefreshToken: "rt-A"}
			be.insertWebhookErr = noticeErr
			be.beforeStravaInsert = func() {
				if got, want := be.webhookEvents["strava:"+stravaEventID(payload)], noticeErr == nil; got != want {
					t.Errorf("notice held when the run is written = %v, want %v", got, want)
				}
			}
			st := &fakeStrava{byActivity: map[int64]StravaActivityResult{
				100: {Status: StravaFetchOK, Activity: &StravaActivity{
					ID: 100, Name: "Morning Run", Distance: 5000, MovingTime: 1500,
					StartDate: "2026-05-11T10:00:00Z", Type: "Run", SportType: "Run",
				}},
			}}
			be.jobs = []*Job{{ID: 1, Kind: "strava_event", Payload: stravaEventPayload(t, payload)}}
			w := newStravaWorker(be, st)
			ctx, cancel := context.WithTimeout(context.Background(), 200*time.Millisecond)
			defer cancel()
			_ = w.Run(ctx)
			if len(be.insertedStravaRuns) != 1 {
				t.Fatalf("the run is saved either way; got %v", be.insertedStravaRuns)
			}
		})
	}
}

// A backfill (strava-import EF) inserting the SAME activity between this
// handler's dedupe check and its own insert hits the per-user external_id
// unique index, surfacing a 23505 (409). That is a benign duplicate — the
// activity is now imported by the other writer — and MUST finish done, not
// flip the job to permanent-failed. Mirrors the docs' "ON CONFLICT DO NOTHING,
// first writer wins, duplicates silently ignored" contract.
func TestStravaEvent_DuplicateInsertRaceFinishesDone(t *testing.T) {
	be := newFakeBackend()
	be.integrationByAthlete[200] = "user-A"
	be.tokensByUser["user-A"] = TokenPair{AccessToken: "at-A", RefreshToken: "rt-A"}
	st := &fakeStrava{
		byActivity: map[int64]StravaActivityResult{
			100: {Status: StravaFetchOK, Activity: &StravaActivity{
				ID: 100, Name: "Morning Run", Distance: 5000, MovingTime: 1500,
				StartDate: "2026-05-11T10:00:00Z", Type: "Run", SportType: "Run",
			}},
		},
	}
	// The concurrent backfill won the race: the runs insert collides on the
	// per-user external_id unique index. PostgREST surfaces 23505 as a 409.
	be.insertStravaRunErr = &HTTPError{
		StatusCode: 409,
		Body:       `{"code":"23505","message":"duplicate key value violates unique constraint \"runs_external_id_user\""}`,
	}
	be.jobs = []*Job{{
		ID: 1, Kind: "strava_event",
		Payload: stravaEventPayload(t, StravaEventPayload{
			ObjectType: "activity", AspectType: "create",
			ObjectID: 100, OwnerID: 200, EventTime: time.Now().Unix(),
		}),
	}}
	w := newStravaWorker(be, st)
	ctx, cancel := context.WithTimeout(context.Background(), 200*time.Millisecond)
	defer cancel()
	_ = w.Run(ctx)

	if len(be.finished) != 1 || be.finished[0].Status != "done" {
		t.Fatalf("a duplicate-key insert race must finish done (benign duplicate); got %v", be.finished)
	}
}

// The runner has the run in Recently deleted, so the database keeps no second
// one. Every sync would meet it again, so it is finished rather than failed.
func TestStravaEvent_RunInTheTrashFinishesDone(t *testing.T) {
	be := newFakeBackend()
	be.integrationByAthlete[200] = "user-A"
	be.tokensByUser["user-A"] = TokenPair{AccessToken: "at-A", RefreshToken: "rt-A"}
	be.insertStravaRunErr = ErrStravaRunNotKept
	st := &fakeStrava{byActivity: map[int64]StravaActivityResult{
		100: {Status: StravaFetchOK, Activity: &StravaActivity{
			ID: 100, Name: "Morning Run", Distance: 5000, MovingTime: 1500,
			StartDate: "2026-05-11T10:00:00Z", Type: "Run", SportType: "Run",
		}},
	}}
	job := &Job{ID: 1, Kind: "strava_event", Payload: stravaEventPayload(t, StravaEventPayload{
		ObjectType: "activity", AspectType: "create", ObjectID: 100, OwnerID: 200, EventTime: time.Now().Unix(),
	})}
	if err := newStravaWorker(be, st).dispatch(context.Background(), job); err != nil {
		t.Fatalf("dispatch: %v", err)
	}
	if len(be.insertedStravaRuns) != 0 {
		t.Fatalf("inserted %v", be.insertedStravaRuns)
	}
}

func TestStravaEvent_ProactiveRefreshOnExpiringToken(t *testing.T) {
	be := newFakeBackend()
	be.integrationByAthlete[200] = "user-A"
	soon := time.Now().Add(2 * time.Minute) // expires inside the 5-min refresh window
	be.tokensByUser["user-A"] = TokenPair{
		AccessToken:  "at-old",
		RefreshToken: "rt-A",
		TokenExpiry:  &soon,
	}
	freshExpiry := time.Now().Add(6 * time.Hour).Unix()
	st := &fakeStrava{
		byToken: map[string]StravaTokenResponse{
			"rt-A": {AccessToken: "at-new", RefreshToken: "rt-A2", ExpiresAt: freshExpiry},
		},
		byActivity: map[int64]StravaActivityResult{
			100: {Status: StravaFetchOK, Activity: &StravaActivity{
				ID: 100, Distance: 100, StartDate: "2026-05-11T10:00:00Z", Type: "Run",
			}},
		},
	}

	be.jobs = []*Job{{
		ID: 1, Kind: "strava_event",
		Payload: stravaEventPayload(t, StravaEventPayload{
			ObjectType: "activity", AspectType: "create",
			ObjectID: 100, OwnerID: 200, EventTime: time.Now().Unix(),
		}),
	}}
	w := newStravaWorker(be, st)
	ctx, cancel := context.WithTimeout(context.Background(), 200*time.Millisecond)
	defer cancel()
	_ = w.Run(ctx)

	if len(st.calls) != 1 {
		t.Fatalf("expected one proactive refresh call; got %d", len(st.calls))
	}
	if len(be.setTokenCalls) != 1 || be.setTokenCalls[0].AccessToken != "at-new" {
		t.Fatalf("rotated token wasn't persisted: %+v", be.setTokenCalls)
	}
}

func TestStravaEvent_ASlowRefreshNeverReplacesANewerPair(t *testing.T) {
	be := newFakeBackend()
	be.integrationByAthlete[200] = "user-A"
	soon := time.Now().Add(2 * time.Minute)
	be.tokensByUser["user-A"] = TokenPair{AccessToken: "at-old", RefreshToken: "rt-A", TokenExpiry: &soon}
	st := &fakeStrava{
		byToken: map[string]StravaTokenResponse{
			"rt-A": {AccessToken: "at-slow", RefreshToken: "rt-slow", ExpiresAt: time.Now().Add(6 * time.Hour).Unix()},
		},
		byActivity: map[int64]StravaActivityResult{100: {Status: StravaFetchNotFound}},
	}
	st.refreshHook = func() {
		be.mu.Lock()
		defer be.mu.Unlock()
		be.tokensByUser["user-A"] = TokenPair{AccessToken: "at-newer", RefreshToken: "rt-newer"}
	}
	w := newStravaWorker(be, st)
	if err := w.processStravaEvent(context.Background(), &StravaEventPayload{
		ObjectType: "activity", AspectType: "create", ObjectID: 100, OwnerID: 200, EventTime: time.Now().Unix(),
	}, true); err != nil {
		t.Fatal(err)
	}
	if len(st.calls) != 1 || be.tokensByUser["user-A"].RefreshToken != "rt-newer" {
		t.Errorf("after %d refreshes the stored pair is %+v, want the newer one", len(st.calls), be.tokensByUser["user-A"])
	}
}

func TestBuildTrackFromStreams_HappyPathWithHr(t *testing.T) {
	streams := map[string]StravaStream{
		"latlng":    {Data: []json.RawMessage{json.RawMessage(`[51.5,-0.1]`), json.RawMessage(`[51.6,-0.2]`)}},
		"altitude":  {Data: []json.RawMessage{json.RawMessage(`12.5`), json.RawMessage(`13.0`)}},
		"time":      {Data: []json.RawMessage{json.RawMessage(`0`), json.RawMessage(`5`)}},
		"heartrate": {Data: []json.RawMessage{json.RawMessage(`140`), json.RawMessage(`145`)}},
	}
	track := BuildTrackFromStreams(streams, "2026-05-11T10:00:00Z")
	if len(track) != 2 {
		t.Fatalf("expected 2 points; got %d", len(track))
	}
	if track[0].Lat != 51.5 || *track[0].Bpm != 140 {
		t.Errorf("first point wrong: %+v", track[0])
	}
}

func TestBuildTrackFromStreams_DropsOutOfRangeBpm(t *testing.T) {
	streams := map[string]StravaStream{
		"latlng":    {Data: []json.RawMessage{json.RawMessage(`[51.5,-0.1]`)}},
		"heartrate": {Data: []json.RawMessage{json.RawMessage(`250`)}}, // out of range
	}
	track := BuildTrackFromStreams(streams, "2026-05-11T10:00:00Z")
	if len(track) != 1 || track[0].Bpm != nil {
		t.Errorf("out-of-range bpm must be dropped; got %+v", track)
	}
}

func TestBuildTrackFromStreams_EmptyLatLngYieldsEmpty(t *testing.T) {
	track := BuildTrackFromStreams(map[string]StravaStream{}, "2026-05-11T10:00:00Z")
	if len(track) != 0 {
		t.Errorf("expected empty track; got %d points", len(track))
	}
}

func runStravaJob(t *testing.T, be *fakeBackend, st StravaIngestor, p StravaEventPayload) {
	t.Helper()
	be.jobs = []*Job{{ID: 1, Kind: "strava_event", Payload: stravaEventPayload(t, p)}}
	w := newStravaWorker(be, st)
	ctx, cancel := context.WithTimeout(context.Background(), 200*time.Millisecond)
	defer cancel()
	_ = w.Run(ctx)
}

func deauthPayload(owner int64) StravaEventPayload {
	return StravaEventPayload{
		ObjectType: "athlete", AspectType: "update",
		ObjectID: owner, OwnerID: owner, EventTime: time.Now().Unix(),
		Updates: map[string]any{"authorized": "false"},
	}
}

func TestStravaEvent_DeauthorizationDisconnectsTheIntegration(t *testing.T) {
	be := newFakeBackend()
	be.integrationByAthlete[200] = "user-A"
	st := &fakeStrava{}
	runStravaJob(t, be, st, deauthPayload(200))

	if len(be.finished) != 1 || be.finished[0].Status != "done" {
		t.Fatalf("deauthorization should finish done; got %v", be.finished)
	}
	if !reflect.DeepEqual(be.deauthorizedUsers, []string{"user-A"}) {
		t.Errorf("cut=%v, want [user-A]", be.deauthorizedUsers)
	}
	if len(be.refusalCalls) != 0 {
		t.Errorf("a separate stamp can hit a newer link; got %v", be.refusalCalls)
	}
	if len(st.activityCalls) != 0 {
		t.Errorf("a deauthorization must not call Strava; got %d", len(st.activityCalls))
	}
}

func TestStravaEvent_DeauthorizationRunsWithoutAStravaClient(t *testing.T) {
	be := newFakeBackend()
	be.integrationByAthlete[200] = "user-A"
	runStravaJob(t, be, nil, deauthPayload(200))
	if len(be.finished) != 1 || be.finished[0].Status != "done" {
		t.Fatalf("deauthorization needs no Strava client; got %v", be.finished)
	}
	if len(be.deauthorizedUsers) != 1 {
		t.Errorf("cut=%v, want one link", be.deauthorizedUsers)
	}
}

func TestStravaEvent_DeauthorizationForUnlinkedAthleteIsANoOp(t *testing.T) {
	be := newFakeBackend()
	runStravaJob(t, be, &fakeStrava{}, deauthPayload(999))
	if len(be.finished) != 1 || be.finished[0].Status != "done" {
		t.Fatalf("unlinked athlete should finish done; got %v", be.finished)
	}
	if len(be.deauthorizedUsers) != 0 {
		t.Errorf("nothing to disconnect; got %v", be.deauthorizedUsers)
	}
}

func TestStravaEventPayload_IsAthleteDeauthorization(t *testing.T) {
	cases := []struct {
		p    StravaEventPayload
		want bool
	}{
		{StravaEventPayload{ObjectType: "athlete", AspectType: "update", Updates: map[string]any{"authorized": "false"}}, true},
		{StravaEventPayload{ObjectType: "athlete", AspectType: "update", Updates: map[string]any{"authorized": false}}, true},
		{StravaEventPayload{ObjectType: "athlete", AspectType: "update", Updates: map[string]any{"authorized": "true"}}, false},
		{StravaEventPayload{ObjectType: "athlete", AspectType: "update"}, false},
		{StravaEventPayload{ObjectType: "activity", AspectType: "update", Updates: map[string]any{"authorized": "false"}}, false},
		{StravaEventPayload{ObjectType: "athlete", AspectType: "create", Updates: map[string]any{"authorized": "false"}}, false},
	}
	for i, c := range cases {
		if got := c.p.IsAthleteDeauthorization(); got != c.want {
			t.Errorf("case %d: got %v, want %v", i, got, c.want)
		}
	}
}

func stravaCreateJob(t *testing.T) *Job {
	t.Helper()
	return &Job{ID: 1, Kind: "strava_event", Payload: stravaEventPayload(t, StravaEventPayload{
		ObjectType: "activity", AspectType: "create",
		ObjectID: 100, OwnerID: 200, EventTime: time.Now().Unix(),
	})}
}

// sixKmStreams is an even 6 km run at 4 m/s, one fix every 10 s, with
// Strava's own distance stream.
func sixKmStreams() map[string]StravaStream {
	var latlng, tm, dist []string
	for s := 0; s <= 1500; s += 10 {
		latlng = append(latlng, fmt.Sprintf("[%g,20]", 10+float64(s)*4/111195))
		tm = append(tm, fmt.Sprint(s))
		dist = append(dist, fmt.Sprint(s*4))
	}
	return map[string]StravaStream{
		"latlng": {Data: rawNums(latlng...)}, "time": {Data: rawNums(tm...)}, "distance": {Data: rawNums(dist...)},
	}
}

func connectedStrava(act *StravaActivity) (*fakeBackend, *fakeStrava) {
	be := newFakeBackend()
	be.integrationByAthlete[200] = "user-A"
	be.tokensByUser["user-A"] = TokenPair{AccessToken: "at-A", RefreshToken: "rt-A"}
	return be, &fakeStrava{
		byActivity:        map[int64]StravaActivityResult{100: {Status: StravaFetchOK, Activity: act}},
		streamsByActivity: map[int64]map[string]StravaStream{100: sixKmStreams()},
	}
}

func TestStravaEvent_StoresTheBestInsideTheTrackAndTheShoe(t *testing.T) {
	be, st := connectedStrava(&StravaActivity{
		ID: 100, Distance: 6000, MovingTime: 1500, StartDate: "2026-05-11T10:00:00Z", SportType: "TrailRun",
		Gear: &StravaGear{ID: "g5", Name: "Daily"},
	})
	if err := newStravaWorker(be, st).handleStravaEvent(context.Background(), stravaCreateJob(t)); err != nil {
		t.Fatal(err)
	}
	if len(be.trackSettles) != 1 {
		t.Fatalf("settles = %+v", be.trackSettles)
	}
	best := be.trackSettles[0].Bests["fastest_5k_s"]
	if best == nil || *best != 1250 {
		t.Errorf("fastest_5k_s = %v, want 1250", best)
	}
	if len(be.gearLinks) != 1 || be.gearLinks[0] != "run-100:g5:Daily" {
		t.Errorf("gear links = %v", be.gearLinks)
	}
}

// A throttled track request used to leave the run without a track for good.
func TestStravaEvent_ThrottledTrackIsRetriedOnTheSameRun(t *testing.T) {
	be, st := connectedStrava(&StravaActivity{
		ID: 100, Distance: 6000, MovingTime: 1500, StartDate: "2026-05-11T10:00:00Z", SportType: "Run",
	})
	st.streamsErrs = map[int64]error{100: &HTTPError{StatusCode: 429}}
	w := newStravaWorker(be, st)
	if err := w.handleStravaEvent(context.Background(), stravaCreateJob(t)); err == nil || !isTransient(err) {
		t.Fatalf("a throttled track must defer the job, got %v", err)
	}
	st.streamsErrs = nil
	if err := w.handleStravaEvent(context.Background(), stravaCreateJob(t)); err != nil {
		t.Fatal(err)
	}
	if len(be.insertedStravaRuns) != 1 {
		t.Errorf("the retry inserted the run again: %d rows", len(be.insertedStravaRuns))
	}
	if len(be.trackSettles) != 1 || be.trackSettles[0].URL != "user-A/run-100.json.gz" {
		t.Errorf("settles = %+v", be.trackSettles)
	}
}

func TestStravaEvent_NoTrackAtStravaIsSettledAsNone(t *testing.T) {
	be, st := connectedStrava(&StravaActivity{
		ID: 100, Distance: 6000, MovingTime: 1500, StartDate: "2026-05-11T10:00:00Z", SportType: "Run",
	})
	st.streamsByActivity = nil
	if err := newStravaWorker(be, st).handleStravaEvent(context.Background(), stravaCreateJob(t)); err != nil {
		t.Fatal(err)
	}
	if len(be.trackSettles) != 1 || be.trackSettles[0].URL != "" {
		t.Errorf("settles = %+v", be.trackSettles)
	}
}

func stravaUpdateJob(t *testing.T, updates map[string]any) *Job {
	t.Helper()
	return &Job{ID: 1, Kind: "strava_event", Payload: stravaEventPayload(t, StravaEventPayload{
		ObjectType: "activity", AspectType: "update", ObjectID: 100, OwnerID: 200,
		EventTime: 1700000000, Updates: updates,
	})}
}

// Strava sends `updates.private` only for a move to or from Only You, so the
// update is acted on whatever it carries (decisions § 3130).
func TestStravaEvent_AnyUpdateNarrowsTheRunAndNeverWidensIt(t *testing.T) {
	yes, no := true, false
	title := map[string]any{"title": "Morning run"}
	for _, c := range []struct {
		name            string
		public, follows bool
		updates         map[string]any
		act             StravaActivity
		want            []string
		fetches         int
	}{
		{"public run made Only You", true, false, map[string]any{"private": "true"}, StravaActivity{Private: &yes, Visibility: "only_me"}, []string{"run-100:false:false"}, 1},
		{"Everyone to Followers, private false", true, false, map[string]any{"private": "false"}, StravaActivity{Private: &no, Visibility: "followers_only"}, []string{"run-100:false:true"}, 1},
		{"Everyone to Followers, no private key", true, false, title, StravaActivity{Private: &no, Visibility: "followers_only"}, []string{"run-100:false:true"}, 1},
		{"Everyone to Followers, no updates at all", true, false, nil, StravaActivity{Private: &no, Visibility: "followers_only"}, []string{"run-100:false:true"}, 1},
		{"Followers to Everyone does not widen", false, true, map[string]any{"private": "false"}, StravaActivity{Private: &no, Visibility: "everyone"}, nil, 1},
		{"title-only update of a public run", true, false, title, StravaActivity{Private: &no, Visibility: "everyone"}, nil, 1},
		{"run nobody else sees costs no request", false, false, title, StravaActivity{Private: &no, Visibility: "everyone"}, nil, 0},
	} {
		t.Run(c.name, func(t *testing.T) {
			act := c.act
			act.ID, act.Distance, act.SportType = 100, 6000, "Run"
			be, st := connectedStrava(&act)
			be.stravaRuns[importedKey{"user-A", 100}] = &StravaRunRef{ID: "run-100", IsPublic: c.public, FollowersOnly: c.follows}
			if err := newStravaWorker(be, st).handleStravaEvent(context.Background(), stravaUpdateJob(t, c.updates)); err != nil {
				t.Fatal(err)
			}
			if !reflect.DeepEqual(be.audiences, c.want) {
				t.Errorf("audiences = %v, want %v", be.audiences, c.want)
			}
			if len(st.activityCalls) != c.fetches {
				t.Errorf("activity fetches = %d, want %d", len(st.activityCalls), c.fetches)
			}
			if len(be.insertedStravaRuns) != 0 {
				t.Error("an update must not import")
			}
		})
	}
}

// The run is read before Strava is asked, which can take many seconds. A
// write computed from that read must not land on a run the runner has made
// more private here since.
func TestStravaEvent_AVisibilityChangeDuringTheStravaReadIsNeverWidened(t *testing.T) {
	no := false
	be, st := connectedStrava(&StravaActivity{ID: 100, Distance: 6000, SportType: "Run", Private: &no, Visibility: "followers_only"})
	held := &StravaRunRef{ID: "run-100", IsPublic: true}
	be.stravaRuns[importedKey{"user-A", 100}] = held
	st.activityHook = func() {
		be.mu.Lock()
		held.IsPublic, held.FollowersOnly = false, false
		be.mu.Unlock()
	}
	if err := newStravaWorker(be, st).handleStravaEvent(context.Background(), stravaUpdateJob(t, nil)); err != nil {
		t.Fatal(err)
	}
	if held.IsPublic || held.FollowersOnly {
		t.Errorf("run is public=%t followers=%t, want the private the runner chose during the read",
			held.IsPublic, held.FollowersOnly)
	}
	if len(be.audiences) != 0 {
		t.Errorf("audiences = %v, want none", be.audiences)
	}
}

func runSeenOnStrava(public, followers bool, lastSeen string) *StravaRunRef {
	meta := map[string]json.RawMessage{"notes": json.RawMessage(`"kept"`), "strava_id": json.RawMessage(`"100"`)}
	if lastSeen != "" {
		meta["strava_audience"], _ = json.Marshal(lastSeen)
	}
	return &StravaRunRef{ID: "run-100", IsPublic: public, FollowersOnly: followers, Metadata: meta}
}

// A run is capped only when Strava's audience is narrower than the one last
// seen, so publishing here on purpose survives a title edit on Strava.
func TestStravaEvent_UpdateNarrowsOnlyWhenStravaIsNarrowerThanLastSeen(t *testing.T) {
	yes, no := true, false
	everyone := StravaActivity{Private: &no, Visibility: "everyone"}
	followers := StravaActivity{Private: &no, Visibility: "followers_only"}
	onlyMe := StravaActivity{Private: &yes, Visibility: "only_me"}
	noVisibility := StravaActivity{Private: &no}
	for _, c := range []struct {
		name            string
		lastSeen        string
		public, follows bool
		act             StravaActivity
		want            []string
		seen            string
	}{
		{"published here on purpose, title edit", "followers", true, false, followers, nil, "followers"},
		{"Everyone to Followers", "everyone", true, false, followers, []string{"run-100:false:true"}, "followers"},
		{"Followers to Only Me", "followers", true, false, onlyMe, []string{"run-100:false:false"}, "only_me"},
		{"Followers to Only Me, followers here", "followers", false, true, onlyMe, []string{"run-100:false:false"}, "only_me"},
		{"Followers to Everyone", "followers", false, true, everyone, nil, "everyone"},
		{"Only Me to Followers, public here", "only_me", true, false, followers, nil, "followers"},
		{"nothing recorded: capped as before", "", true, false, followers, []string{"run-100:false:true"}, "followers"},
		{"nothing recorded, Everyone", "", true, false, everyone, nil, "everyone"},
		{"an unknown record is no record", "friends", true, false, followers, []string{"run-100:false:true"}, "followers"},
		{"no visibility field, recorded Everyone", "everyone", true, false, noVisibility, nil, "everyone"},
		{"no visibility field, recorded Only Me", "only_me", true, false, noVisibility, nil, "followers"},
		{"no visibility field, nothing recorded", "", true, false, noVisibility, []string{"run-100:false:true"}, "followers"},
		{"neither field, recorded Everyone", "everyone", true, false, StravaActivity{}, []string{"run-100:false:false"}, "only_me"},
	} {
		t.Run(c.name, func(t *testing.T) {
			act := c.act
			act.ID, act.Distance, act.SportType = 100, 6000, "Run"
			be, st := connectedStrava(&act)
			held := runSeenOnStrava(c.public, c.follows, c.lastSeen)
			be.stravaRuns[importedKey{"user-A", 100}] = held
			if err := newStravaWorker(be, st).handleStravaEvent(context.Background(), stravaUpdateJob(t, map[string]any{"title": "Renamed"})); err != nil {
				t.Fatal(err)
			}
			if !reflect.DeepEqual(be.audiences, c.want) {
				t.Errorf("audiences = %v, want %v", be.audiences, c.want)
			}
			if got := held.StravaAudience(); got != c.seen {
				t.Errorf("recorded audience = %q, want %q", got, c.seen)
			}
			if string(held.Metadata["notes"]) != `"kept"` || string(held.Metadata["strava_id"]) != `"100"` {
				t.Errorf("other metadata keys were not kept: %v", held.Metadata)
			}
			if c.want == nil && c.seen == c.lastSeen && held.UpdatedAt != nil {
				t.Error("nothing changed, so nothing may be written")
			}
		})
	}
}

func TestAudienceAfterStravaUpdate_NeverWidens(t *testing.T) {
	yes, no := true, false
	rank := func(public, followers bool) int {
		if public {
			return 2
		}
		if followers {
			return 1
		}
		return 0
	}
	for _, here := range [][2]bool{{true, false}, {false, true}, {false, false}} {
		for _, lastSeen := range []string{"everyone", "followers", "only_me", "", "friends"} {
			for _, act := range []StravaActivity{
				{Private: &no, Visibility: "everyone"}, {Private: &no, Visibility: "followers_only"},
				{Private: &yes, Visibility: "only_me"}, {Private: &no}, {Private: &yes}, {}, {Visibility: "new_value"},
			} {
				public, followers, seen := AudienceAfterStravaUpdate(here[0], here[1], lastSeen, &act)
				if rank(public, followers) > rank(here[0], here[1]) {
					t.Errorf("widened: here=%v lastSeen=%q act=%+v -> %t %t", here, lastSeen, act, public, followers)
				}
				if stravaAudienceRank(seen) == 0 && seen != StravaAudienceOnlyMe {
					t.Errorf("recorded %q is not a known audience", seen)
				}
			}
		}
	}
}

// An update that is not read (the run is private here, or Strava refused the
// read) leaves the recorded audience unproven, so it is dropped.
func TestStravaEvent_AnUnreadUpdateDropsTheRecordedAudience(t *testing.T) {
	be, st := connectedStrava(&StravaActivity{ID: 100, SportType: "Run"})
	hidden := runSeenOnStrava(false, false, "only_me")
	be.stravaRuns[importedKey{"user-A", 100}] = hidden
	if err := newStravaWorker(be, st).handleStravaEvent(context.Background(), stravaUpdateJob(t, nil)); err != nil {
		t.Fatal(err)
	}
	if len(st.activityCalls) != 0 || hidden.StravaAudience() != "" || string(hidden.Metadata["notes"]) != `"kept"` {
		t.Errorf("fetches=%d metadata=%v", len(st.activityCalls), hidden.Metadata)
	}

	be, st = connectedStrava(nil)
	st.byActivity[100] = StravaActivityResult{Status: StravaFetchNotFound}
	refused := runSeenOnStrava(true, false, "everyone")
	be.stravaRuns[importedKey{"user-A", 100}] = refused
	if err := newStravaWorker(be, st).handleStravaEvent(context.Background(), stravaUpdateJob(t, nil)); err != nil {
		t.Fatal(err)
	}
	if !refused.IsPublic || refused.StravaAudience() != "" || len(be.audiences) != 0 {
		t.Errorf("public=%t metadata=%v audiences=%v", refused.IsPublic, refused.Metadata, be.audiences)
	}
}

// The metadata bag is written whole, so a key another writer added between
// the read and the write must not be lost.
func TestStravaEvent_AMetadataChangeDuringTheStravaReadIsKept(t *testing.T) {
	yes := true
	be, st := connectedStrava(&StravaActivity{ID: 100, Distance: 6000, SportType: "Run", Private: &yes, Visibility: "only_me"})
	held := runSeenOnStrava(true, false, "everyone")
	be.stravaRuns[importedKey{"user-A", 100}] = held
	st.activityHook = func() {
		be.mu.Lock()
		held.Metadata["title"] = json.RawMessage(`"added meanwhile"`)
		at := "moved"
		held.UpdatedAt = &at
		be.mu.Unlock()
	}
	if err := newStravaWorker(be, st).handleStravaEvent(context.Background(), stravaUpdateJob(t, nil)); err != nil {
		t.Fatal(err)
	}
	if !reflect.DeepEqual(be.audiences, []string{"run-100:false:false"}) {
		t.Errorf("audiences = %v", be.audiences)
	}
	if string(held.Metadata["title"]) != `"added meanwhile"` || held.StravaAudience() != "only_me" {
		t.Errorf("metadata = %v", held.Metadata)
	}
}

// The receiver has already answered Strava 200, so the job is the only copy
// of the event: retried every 30 s, its attempts were spent in two and a half
// minutes of an outage and the run stayed too open (decisions § 3171).
func TestStravaEvent_EveryTransientFailureOutlastsADay(t *testing.T) {
	noAnswer := &url.Error{Op: "Get", URL: "https://db.example/rest/v1/runs", Err: errors.New("network is unreachable")}
	for _, c := range []struct {
		name     string
		aspect   string
		fail     func(be *fakeBackend, st *fakeStrava)
		throttle bool
	}{
		{"Strava outage on an update", "update", func(_ *fakeBackend, st *fakeStrava) {
			st.byActivity[100] = StravaActivityResult{Status: StravaFetchTransient}
		}, false},
		{"Strava outage on a create", "create", func(_ *fakeBackend, st *fakeStrava) {
			st.byActivity[100] = StravaActivityResult{Status: StravaFetchTransient}
		}, false},
		{"Strava throttle on an update", "update", func(_ *fakeBackend, st *fakeStrava) {
			st.byActivity[100] = StravaActivityResult{Status: StravaFetchRateLimited}
		}, true},
		{"token endpoint outage", "update", func(be *fakeBackend, st *fakeStrava) {
			past := time.Now().Add(-time.Hour)
			be.tokensByUser["user-A"] = TokenPair{AccessToken: "at", RefreshToken: "rt-A", TokenExpiry: &past}
			st.errsByToken = map[string]error{"rt-A": &HTTPError{StatusCode: 503}}
			st.byActivity[100] = StravaActivityResult{Status: StravaFetchNotFound}
		}, false},
		{"database 5xx on the owner lookup", "update", func(be *fakeBackend, _ *fakeStrava) {
			be.findIntegrationErr = &HTTPError{StatusCode: 503}
		}, false},
		{"database gives no answer on the run lookup", "update", func(be *fakeBackend, _ *fakeStrava) {
			be.isAlreadyImportedErr = noAnswer
		}, false},
		{"throttled track", "create", func(_ *fakeBackend, st *fakeStrava) {
			st.byActivity[100] = StravaActivityResult{Status: StravaFetchOK, Activity: &StravaActivity{
				ID: 100, Distance: 6000, MovingTime: 1500, StartDate: "2026-05-11T10:00:00Z", SportType: "Run",
			}}
			st.streamsErrs = map[int64]error{100: &HTTPError{StatusCode: 429}}
		}, true},
		{"database outage on a deauthorization", "deauthorization", func(be *fakeBackend, _ *fakeStrava) {
			be.deauthorizeErr = &HTTPError{StatusCode: 503}
		}, false},
	} {
		t.Run(c.name, func(t *testing.T) {
			var span, last time.Duration
			for attempt := 1; attempt < StravaEventMaxAttempts; attempt++ {
				be, st := connectedStrava(nil)
				if c.aspect == "update" {
					be.stravaRuns[importedKey{"user-A", 100}] = &StravaRunRef{ID: "run-100", IsPublic: true}
				}
				c.fail(be, st)
				payload := StravaEventPayload{
					ObjectType: "activity", AspectType: c.aspect, ObjectID: 100, OwnerID: 200, EventTime: 1700000000,
				}
				if c.aspect == "deauthorization" {
					payload = deauthPayload(200)
				}
				newStravaWorker(be, st).handle(context.Background(), &Job{
					ID: 1, Kind: "strava_event", Attempts: int16(attempt),
					Payload: stravaEventPayload(t, payload),
				})
				if len(be.deferred) != 1 || len(be.finished) != 0 || len(be.audiences) != 0 || len(be.deauthorizedUsers) != 0 {
					t.Fatalf("attempt %d: deferred=%v finished=%v audiences=%v, want one deferral and nothing written",
						attempt, be.deferred, be.finished, be.audiences)
				}
				wait := time.Duration(be.deferred[0].DelayS) * time.Second
				if wait < last {
					t.Errorf("attempt %d waits %v, less than the %v before it", attempt, wait, last)
				}
				if c.throttle && wait < 15*time.Minute {
					t.Errorf("attempt %d waits %v, inside Strava's 15-minute window", attempt, wait)
				}
				span, last = span+wait, wait
			}
			if span < 24*time.Hour {
				t.Errorf("the attempts span %v, want at least 24h", span)
			}
		})
	}
}

func TestStravaEvent_APermanentFailureIsNotRetried(t *testing.T) {
	be, st := connectedStrava(nil)
	be.findIntegrationErr = &HTTPError{StatusCode: 403}
	newStravaWorker(be, st).handle(context.Background(), stravaUpdateJob(t, nil))
	if len(be.deferred) != 0 || len(be.finished) != 1 || be.finished[0].Status != "failed" {
		t.Errorf("deferred=%v finished=%v, want one permanent failure", be.deferred, be.finished)
	}
}

func TestStravaEventAttempts_AreStampedByBothReceivers(t *testing.T) {
	var queued struct {
		Kind        string `json:"kind"`
		MaxAttempts int    `json:"max_attempts"`
	}
	var takenBack string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodDelete {
			takenBack = r.URL.Path + "?" + r.URL.RawQuery
			w.WriteHeader(http.StatusNoContent)
			return
		}
		if err := json.NewDecoder(r.Body).Decode(&queued); err != nil {
			t.Error(err)
		}
		_, _ = w.Write([]byte(`[{"id":7}]`))
	}))
	defer srv.Close()
	c := NewSupabaseClient(srv.URL, "service-key")
	id, err := c.EnqueueStravaEvent(context.Background(), map[string]any{"object_id": 1})
	if err != nil || id != 7 {
		t.Fatalf("id=%d err=%v", id, err)
	}
	if queued.Kind != "strava_event" || queued.MaxAttempts != StravaEventMaxAttempts {
		t.Errorf("queued %+v, want strava_event with %d attempts", queued, StravaEventMaxAttempts)
	}
	if err := c.TakeBackJob(context.Background(), id); err != nil {
		t.Fatal(err)
	}
	if takenBack != "/rest/v1/jobs?id=eq.7&status=eq.queued" {
		t.Errorf("take-back = %q, want only the unclaimed row", takenBack)
	}

	src, err := os.ReadFile("../../backend/supabase/functions/strava-webhook/event.ts")
	if err != nil {
		t.Fatal(err)
	}
	if want := fmt.Sprintf("STRAVA_EVENT_MAX_ATTEMPTS = %d;", StravaEventMaxAttempts); !strings.Contains(string(src), want) {
		t.Errorf("the Edge Function does not declare %q", want)
	}
}

func TestRunAsReadFilter_PinsTheWriteToTheRowThatWasRead(t *testing.T) {
	at := "2026-12-21T10:00:00.123456+00:00"
	q := runAsReadFilter(&StravaRunRef{ID: "r1", IsPublic: true, UpdatedAt: &at})
	for key, want := range map[string]string{
		"id": "eq.r1", "is_public": "is.true", "followers_only": "not.is.true", "updated_at": "eq." + at,
	} {
		if got := q.Get(key); got != want {
			t.Errorf("%s = %q, want %q", key, got, want)
		}
	}
	if got := runAsReadFilter(&StravaRunRef{ID: "r1"}).Get("updated_at"); got != "is.null" {
		t.Errorf("updated_at = %q, want is.null", got)
	}
}

func TestStravaEvent_UpdateForAnActivityNotHeldCostsNoRequest(t *testing.T) {
	be, st := connectedStrava(&StravaActivity{ID: 100, SportType: "Run"})
	if err := newStravaWorker(be, st).handleStravaEvent(context.Background(), stravaUpdateJob(t, nil)); err != nil {
		t.Fatal(err)
	}
	if len(st.activityCalls) != 0 || len(be.insertedStravaRuns) != 0 || len(be.audiences) != 0 {
		t.Errorf("fetches=%d inserts=%d audiences=%v", len(st.activityCalls), len(be.insertedStravaRuns), be.audiences)
	}
}

// A run that may be too open is never widened by a failed read, and a
// throttle or an outage leaves the job to be retried.
func TestStravaEvent_UpdateWhoseActivityCannotBeReadIsRetriedAndWritesNothing(t *testing.T) {
	for _, status := range []StravaFetchOutcome{StravaFetchRateLimited, StravaFetchTransient} {
		be, st := connectedStrava(nil)
		st.byActivity[100] = StravaActivityResult{Status: status}
		be.stravaRuns[importedKey{"user-A", 100}] = &StravaRunRef{ID: "run-100", IsPublic: true}
		job := stravaUpdateJob(t, map[string]any{"title": "Morning run"})
		be.webhookEvents["strava:200:100:update:1700000000"] = true
		err := newStravaWorker(be, st).handleStravaEvent(context.Background(), job)
		if !isTransient(err) {
			t.Fatalf("status %v: err = %v, want a transient error so the job is retried", status, err)
		}
		if len(be.webhookDeletes) != 1 {
			t.Errorf("status %v: dedupe row not rolled back: %v", status, be.webhookDeletes)
		}
		if len(be.audiences) != 0 {
			t.Errorf("status %v: audiences = %v, want none", status, be.audiences)
		}
	}
	be, st := connectedStrava(nil)
	st.byActivity[100] = StravaActivityResult{Status: StravaFetchNotFound}
	be.stravaRuns[importedKey{"user-A", 100}] = &StravaRunRef{ID: "run-100", IsPublic: true}
	if err := newStravaWorker(be, st).handleStravaEvent(context.Background(), stravaUpdateJob(t, nil)); err != nil {
		t.Fatal(err)
	}
	if len(be.audiences) != 0 {
		t.Errorf("a refused read must write nothing; audiences = %v", be.audiences)
	}
}

// connectedStravaExpired is a link whose access token has expired, with the
// token endpoint answering refreshErr (nil: a fresh pair) and the activity
// read answering read.
func connectedStravaExpired(refreshErr error, read StravaActivityResult) (*fakeBackend, *fakeStrava) {
	be, st := connectedStrava(nil)
	past := time.Now().Add(-3 * time.Hour)
	be.tokensByUser["user-A"] = TokenPair{AccessToken: "at-old", RefreshToken: "rt-A", TokenExpiry: &past}
	st.byActivity[100] = read
	if refreshErr != nil {
		st.errsByToken = map[string]error{"rt-A": refreshErr}
	} else {
		st.byToken = map[string]StravaTokenResponse{"rt-A": {
			AccessToken: "at-new", RefreshToken: "rt-A2", ExpiresAt: time.Now().Add(6 * time.Hour).Unix(),
		}}
	}
	return be, st
}

// The run is public here and now Only Me on Strava. The token expired, the
// refresh met a throttle or an outage, and the old token is refused. The
// grant is alive, so acknowledging the job would leave the run public.
func TestStravaEvent_AReadRefusedAfterARefreshThatFailedForNowIsRetried(t *testing.T) {
	for _, c := range []struct {
		name      string
		aspect    string
		refresh   error
		wantDelay int
	}{
		{"update, throttled refresh", "update", &HTTPError{StatusCode: 429}, 900},
		{"update, token endpoint outage", "update", &HTTPError{StatusCode: 503}, 60},
		{"update, refresh never answered", "update", errors.New("dial tcp: lookup failed"), 60},
		{"create, throttled refresh", "create", &HTTPError{StatusCode: 429}, 900},
		{"create, token endpoint outage", "create", &HTTPError{StatusCode: 500}, 60},
	} {
		t.Run(c.name, func(t *testing.T) {
			be, st := connectedStravaExpired(c.refresh, StravaActivityResult{Status: StravaFetchNotFound})
			held := runSeenOnStrava(true, false, "everyone")
			if c.aspect == "update" {
				be.stravaRuns[importedKey{"user-A", 100}] = held
			}
			eventID := "200:100:" + c.aspect + ":1700000000"
			be.webhookEvents["strava:"+eventID] = true
			be.jobs = []*Job{{ID: 1, Kind: "strava_event", Payload: stravaEventPayload(t, StravaEventPayload{
				ObjectType: "activity", AspectType: c.aspect, ObjectID: 100, OwnerID: 200, EventTime: 1700000000,
			})}}
			ctx, cancel := context.WithTimeout(context.Background(), 200*time.Millisecond)
			defer cancel()
			_ = newStravaWorker(be, st).Run(ctx)
			if len(be.deferred) != 1 || len(be.finished) != 0 {
				t.Fatalf("deferred=%v finished=%v, want one deferral and no acknowledgement", be.deferred, be.finished)
			}
			if got := be.deferred[0].DelayS; got != c.wantDelay {
				t.Errorf("delay = %d s, want %d", got, c.wantDelay)
			}
			if len(be.webhookDeletes) != 1 {
				t.Errorf("dedupe row not rolled back: %v", be.webhookDeletes)
			}
			if !held.IsPublic || held.StravaAudience() != "everyone" || len(be.audiences) != 0 {
				t.Errorf("a retried update must write nothing and keep the recorded audience: public=%t metadata=%v audiences=%v",
					held.IsPublic, held.Metadata, be.audiences)
			}
		})
	}
}

// A dead grant is permanent, and so is a refusal read with a valid token: a
// retry cannot read the activity either, so the job is acknowledged and the
// run keeps its audience.
func TestStravaEvent_AReadRefusedWithADeadGrantOrAValidTokenIsAcknowledged(t *testing.T) {
	for _, c := range []struct {
		name    string
		aspect  string
		refresh error
	}{
		{"update, revoked grant", "update", &HTTPError{StatusCode: 400, Body: `{"error":"invalid_grant"}`}},
		{"update, refresh token refused with a 401", "update", &HTTPError{StatusCode: 401, Body: refreshTokenRefused}},
		{"update, fresh token", "update", nil},
		{"create, revoked grant", "create", &HTTPError{StatusCode: 400, Body: refreshTokenRefused}},
		{"create, fresh token", "create", nil},
	} {
		t.Run(c.name, func(t *testing.T) {
			be, st := connectedStravaExpired(c.refresh, StravaActivityResult{Status: StravaFetchNotFound})
			held := runSeenOnStrava(true, false, "everyone")
			if c.aspect == "update" {
				be.stravaRuns[importedKey{"user-A", 100}] = held
			}
			job := &Job{ID: 1, Kind: "strava_event", Attempts: 2, Payload: stravaEventPayload(t, StravaEventPayload{
				ObjectType: "activity", AspectType: c.aspect, ObjectID: 100, OwnerID: 200, EventTime: 1700000000,
			})}
			if err := newStravaWorker(be, st).handleStravaEvent(context.Background(), job); err != nil {
				t.Fatalf("err = %v, want the job acknowledged", err)
			}
			if len(be.webhookDeletes) != 0 {
				t.Errorf("dedupe row rolled back for a permanent refusal: %v", be.webhookDeletes)
			}
			if !held.IsPublic || held.FollowersOnly || len(be.audiences) != 0 {
				t.Errorf("run changed: public=%t followers=%t audiences=%v", held.IsPublic, held.FollowersOnly, be.audiences)
			}
			if c.aspect == "update" && held.StravaAudience() != "" {
				t.Errorf("an update that went unread must drop the recorded audience; metadata=%v", held.Metadata)
			}
		})
	}
}

// Strava may refuse a refresh token by name because another refresh has just
// replaced it. The grant is alive: the read uses the newer pair, and a pair
// that cannot be read leaves the job to be retried, not acknowledged.
func TestStravaEvent_ARefusedRefreshThatLostARaceUsesTheNewerPair(t *testing.T) {
	yes := true
	narrowed := StravaActivityResult{
		Status: StravaFetchOK, Activity: &StravaActivity{ID: 100, SportType: "Run", Private: &yes, Visibility: "only_me"},
	}
	refused := &HTTPError{StatusCode: 400, Body: refreshTokenRefused}

	be, st := connectedStravaExpired(refused, narrowed)
	st.refreshHook = func() {
		be.mu.Lock()
		defer be.mu.Unlock()
		be.tokensByUser["user-A"] = TokenPair{AccessToken: "at-winner", RefreshToken: "rt-winner"}
	}
	held := runSeenOnStrava(true, false, "everyone")
	be.stravaRuns[importedKey{"user-A", 100}] = held
	if err := newStravaWorker(be, st).handleStravaEvent(context.Background(), stravaUpdateJob(t, nil)); err != nil {
		t.Fatal(err)
	}
	if len(st.activityTokens) != 1 || st.activityTokens[0] != "at-winner" {
		t.Errorf("read with %v, want the newer pair's access token", st.activityTokens)
	}
	if held.IsPublic {
		t.Error("the run was left public")
	}
	if len(be.setTokenCalls) != 0 {
		t.Errorf("tokens were written: %v", be.setTokenCalls)
	}

	be, st = connectedStravaExpired(refused, StravaActivityResult{Status: StravaFetchNotFound})
	st.refreshHook = func() {
		be.mu.Lock()
		defer be.mu.Unlock()
		be.getTokenErrs["user-A"] = errors.New("connection reset")
	}
	held = runSeenOnStrava(true, false, "everyone")
	be.stravaRuns[importedKey{"user-A", 100}] = held
	err := newStravaWorker(be, st).handleStravaEvent(context.Background(), stravaUpdateJob(t, nil))
	var hErr *HTTPError
	if !errors.As(err, &hErr) || hErr.StatusCode != 503 {
		t.Fatalf("err = %v, want a 503 to retry", err)
	}
	if !held.IsPublic || held.StravaAudience() != "everyone" {
		t.Error("a retried update must write nothing")
	}
}

// The refusal can arrive before the refresh that won has stored its pair, so a
// first attempt that still finds the refused token is retried, whatever the
// event was for. The retry reads with the pair stored meanwhile.
func TestStravaEvent_ARefusalAheadOfTheWinningStoreIsRetriedOnce(t *testing.T) {
	yes := true
	refused := &HTTPError{StatusCode: 400, Body: refreshTokenRefused}
	for _, aspect := range []string{"create", "update", "owed track"} {
		t.Run(aspect, func(t *testing.T) {
			be, st := connectedStravaExpired(refused, StravaActivityResult{Status: StravaFetchNotFound})
			held := runSeenOnStrava(true, false, "everyone")
			payload := StravaEventPayload{ObjectType: "activity", AspectType: aspect, ObjectID: 100, OwnerID: 200, EventTime: 1700000000}
			switch aspect {
			case "update":
				be.stravaRuns[importedKey{"user-A", 100}] = held
			case "owed track":
				payload.AspectType = "create"
				owed := "owed"
				held.TrackState = &owed
				be.stravaRuns[importedKey{"user-A", 100}] = held
			}
			if aspect == "owed track" && !held.OwedTrack() {
				t.Fatal("fixture: the run is owed its track")
			}
			job := &Job{ID: 1, Kind: "strava_event", Attempts: 1, Payload: stravaEventPayload(t, payload)}
			err := newStravaWorker(be, st).handleStravaEvent(context.Background(), job)
			var hErr *HTTPError
			if !errors.As(err, &hErr) || hErr.StatusCode != 503 {
				t.Fatalf("err = %v, want a 503 to retry", err)
			}
			if !held.IsPublic || held.StravaAudience() != "everyone" || len(st.streamsCalls) != 0 {
				t.Error("a retried event must write nothing and ask for no track")
			}

			if aspect != "update" {
				return
			}
			later := time.Now().Add(6 * time.Hour)
			be.tokensByUser["user-A"] = TokenPair{AccessToken: "at-winner", RefreshToken: "rt-winner", TokenExpiry: &later}
			st.byActivity[100] = StravaActivityResult{
				Status: StravaFetchOK, Activity: &StravaActivity{ID: 100, SportType: "Run", Private: &yes, Visibility: "only_me"},
			}
			job.Attempts = 2
			if err := newStravaWorker(be, st).handleStravaEvent(context.Background(), job); err != nil {
				t.Fatal(err)
			}
			if held.IsPublic {
				t.Error("the retry left the run public")
			}
		})
	}
}

// A refresh that failed for now does not block a read the old token is still
// accepted for.
func TestStravaEvent_ARefreshThatFailedForNowStillNarrowsWhenTheReadSucceeds(t *testing.T) {
	yes := true
	be, st := connectedStravaExpired(&HTTPError{StatusCode: 503}, StravaActivityResult{
		Status: StravaFetchOK, Activity: &StravaActivity{ID: 100, SportType: "Run", Private: &yes, Visibility: "only_me"},
	})
	held := runSeenOnStrava(true, false, "everyone")
	be.stravaRuns[importedKey{"user-A", 100}] = held
	if err := newStravaWorker(be, st).handleStravaEvent(context.Background(), stravaUpdateJob(t, nil)); err != nil {
		t.Fatal(err)
	}
	if held.IsPublic || held.FollowersOnly {
		t.Errorf("run is public=%t followers=%t, want private", held.IsPublic, held.FollowersOnly)
	}
}

func TestAudienceWithinStrava(t *testing.T) {
	yes, no := true, false
	for _, c := range []struct {
		public, follows bool
		act             StravaActivity
		wantP, wantF    bool
	}{
		{true, false, StravaActivity{Private: &no, Visibility: "everyone"}, true, false},
		{true, false, StravaActivity{Private: &yes}, false, false},
		{true, false, StravaActivity{Private: &no, Visibility: "only_me"}, false, false},
		{true, false, StravaActivity{Private: &no, Visibility: "followers_only"}, false, true},
		{true, false, StravaActivity{Private: &no}, false, true},
		{true, false, StravaActivity{}, false, false},
		{false, true, StravaActivity{Visibility: "everyone"}, false, true},
		{false, false, StravaActivity{Visibility: "followers_only"}, false, false},
	} {
		p, f := AudienceWithinStrava(c.public, c.follows, &c.act)
		if p != c.wantP || f != c.wantF {
			t.Errorf("AudienceWithinStrava(%t, %t, %+v) = %t, %t", c.public, c.follows, c.act, p, f)
		}
	}
}

// A deauthorization can be retried for a day, and the runner may connect
// again meanwhile: only a grant older than the event may be cut.
func TestStravaEvent_ADeauthorizationNeverCutsANewerGrant(t *testing.T) {
	event := time.Now().Add(-5 * time.Hour).Truncate(time.Second)
	refused := &HTTPError{StatusCode: 400, Body: refreshTokenRefused}
	for _, c := range []struct {
		name     string
		storedAt time.Duration
		noTokens bool
		refresh  error
		want     string
		asked    int
	}{
		{"connected again between attempts", time.Hour, false, nil, "kept", 0},
		{"never connected again", -time.Hour, false, nil, "cut", 0},
		{"an older worker dropped the tokens and did not stamp", -time.Hour, true, nil, "cut", 0},
		{"half-done just after a refresh", -time.Minute, true, nil, "cut", 0},
		{"refreshed just before the event", -time.Minute, false, refused, "cut", 1},
		{"connected again at once", 30 * time.Second, false, nil, "kept", 1},
		{"too close to call and Strava is down", 30 * time.Second, false, &HTTPError{StatusCode: 503}, "deferred", 1},
		{"too close to call and Strava refuses our credentials", 30 * time.Second, false, &HTTPError{StatusCode: 401, Body: applicationRefused}, "deferred", 1},
	} {
		t.Run(c.name, func(t *testing.T) {
			be, st := connectedStrava(nil)
			be.linkUpdatedAt = map[int64]time.Time{200: event.Add(c.storedAt)}
			if c.noTokens {
				delete(be.tokensByUser, "user-A")
			}
			if c.refresh != nil {
				st.errsByToken = map[string]error{"rt-A": c.refresh}
			} else {
				st.byToken = map[string]StravaTokenResponse{"rt-A": {AccessToken: "at-2", RefreshToken: "rt-2", ExpiresAt: 1900000000}}
			}
			p := deauthPayload(200)
			p.EventTime = event.Unix()
			newStravaWorker(be, st).handle(context.Background(), &Job{
				ID: 1, Kind: "strava_event", Attempts: 2, Payload: stravaEventPayload(t, p),
			})
			got := "kept"
			if len(be.deferred) == 1 {
				got = "deferred"
			} else if len(be.deauthorizedUsers) == 1 {
				got = "cut"
			}
			if got != c.want || len(st.calls) != c.asked {
				t.Errorf("%s after %d questions to Strava, want %s after %d", got, len(st.calls), c.want, c.asked)
			}
		})
	}
}

// The runner connects again after Strava refused the old tokens and before the
// link is cut: the new link stays, whichever side of the two minutes it falls.
func TestStravaEvent_AConnectWhileStravaIsAskedIsNotCut(t *testing.T) {
	event := time.Now().Add(-5 * time.Hour).Truncate(time.Second)
	for _, c := range []struct {
		storedAt time.Duration
		deferred int
	}{{time.Minute, 1}, {time.Hour, 0}} {
		be, st := connectedStrava(nil)
		be.linkUpdatedAt = map[int64]time.Time{200: event}
		st.errsByToken = map[string]error{"rt-A": &HTTPError{StatusCode: 400, Body: refreshTokenRefused}}
		be.beforeDeauthorize = func(refused *DeauthorizedLink) {
			if refused != nil {
				be.linkUpdatedAt[200] = event.Add(c.storedAt)
				be.tokensByUser["user-A"] = TokenPair{AccessToken: "at-new", RefreshToken: "rt-new"}
			}
		}
		p := deauthPayload(200)
		p.EventTime = event.Unix()
		newStravaWorker(be, st).handle(context.Background(), &Job{
			ID: 1, Kind: "strava_event", Attempts: 1, Payload: stravaEventPayload(t, p),
		})
		if len(be.deauthorizedUsers) != 0 || be.tokensByUser["user-A"].RefreshToken != "rt-new" || len(be.deferred) != c.deferred {
			t.Errorf("stored %s after: cut=%v tokens=%v deferred=%d, want the new link whole and %d deferrals",
				c.storedAt, be.deauthorizedUsers, be.tokensByUser["user-A"], len(be.deferred), c.deferred)
		}
	}
}

func TestStravaEvent_ARunDeletedBetweenAttemptsIsNotImportedAgain(t *testing.T) {
	act := &StravaActivity{ID: 100, Distance: 6000, MovingTime: 1500, StartDate: "2026-05-11T10:00:00Z", SportType: "Run"}
	be, st := connectedStrava(act)
	st.streamsErrs = map[int64]error{100: &HTTPError{StatusCode: 429}}
	w := newStravaWorker(be, st)
	job := stravaCreateJob(t)
	w.handle(context.Background(), job)
	if len(be.insertedStravaRuns) != 1 || len(be.deferred) != 1 || len(be.jobPayloads) != 1 {
		t.Fatalf("inserted=%v deferred=%v payloads=%s", be.insertedStravaRuns, be.deferred, be.jobPayloads)
	}
	var before, after map[string]any
	_ = json.Unmarshal(job.Payload, &before)
	_ = json.Unmarshal(be.jobPayloads[0], &after)
	before["imported_run_id"] = "run-100"
	if !reflect.DeepEqual(before, after) {
		t.Fatalf("payload = %v, want %v", after, before)
	}

	delete(be.stravaRuns, importedKey{"user-A", 100})
	st.streamsErrs = nil
	job.Payload = be.jobPayloads[0]
	w.handle(context.Background(), job)
	if len(be.insertedStravaRuns) != 1 || len(be.finished) != 1 || be.finished[0].Status != "done" {
		t.Errorf("inserted=%v finished=%v, want the deleted run left deleted", be.insertedStravaRuns, be.finished)
	}
}

func TestStravaEvent_WaitsForMissingStravaCredentials(t *testing.T) {
	be, _ := connectedStrava(nil)
	newStravaWorker(be, nil).handle(context.Background(), stravaCreateJob(t))
	if len(be.deferred) != 1 || len(be.finished) != 0 {
		t.Errorf("deferred=%v finished=%v, want one deferral", be.deferred, be.finished)
	}
}

// The server promises more bytes than it sends (HTTP/1.1), or resets the
// stream (HTTP/2): the request was answered, so no url.Error is involved.
func TestStravaRetryable_AnAnswerCutShort(t *testing.T) {
	for _, http2 := range []bool{false, true} {
		srv := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
			w.Header().Set("Content-Length", "1000")
			_, _ = w.Write([]byte(`[{"id":`))
			w.(http.Flusher).Flush()
			panic(http.ErrAbortHandler)
		}))
		srv.EnableHTTP2 = http2
		srv.StartTLS()
		db := NewSupabaseClient(srv.URL, "service-key")
		db.HTTP = srv.Client()
		strava := &StravaClient{BaseURL: srv.URL, HTTP: srv.Client()}
		_, dbErr := db.FindStravaRun(context.Background(), "user-A", 100)
		_, streamsErr := strava.FetchStreams(context.Background(), "at", 100)
		_, refreshErr := strava.Refresh(context.Background(), "rt")
		for name, err := range map[string]error{"database": dbErr, "streams": streamsErr, "refresh": refreshErr} {
			var urlErr *url.Error
			if err == nil || errors.As(err, &urlErr) || !stravaRetryable(err) {
				t.Errorf("http2=%t %s: %v is not retried as a cut answer", http2, name, err)
			}
			if http2 && isTransient(err) {
				t.Errorf("%s: %v already reads as transient, so this case proves nothing", name, err)
			}
		}
		srv.Close()
	}
}

func TestSetJobPayload_WritesOnlyTheRunningJob(t *testing.T) {
	var got string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		got = r.Method + " " + r.URL.Path + "?" + r.URL.RawQuery + " " + string(body)
		w.WriteHeader(http.StatusNoContent)
	}))
	defer srv.Close()
	if err := NewSupabaseClient(srv.URL, "k").SetJobPayload(context.Background(), 7, json.RawMessage(`{"a":1}`)); err != nil {
		t.Fatal(err)
	}
	if want := `PATCH /rest/v1/jobs?id=eq.7&status=eq.running {"payload":{"a":1}}`; got != want {
		t.Errorf("sent %s, want %s", got, want)
	}
}

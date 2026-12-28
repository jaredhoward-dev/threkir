package internal

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"reflect"
	"strings"
	"testing"
	"time"
)

var followedKey = importedKey{"user-A", 100}

func stravaDeleteJob(t *testing.T, at time.Time) *Job {
	return &Job{ID: 1, Kind: "strava_event", Attempts: 1, Payload: stravaEventPayload(t, StravaEventPayload{
		ObjectType: "activity", AspectType: "delete", ObjectID: 100, OwnerID: 200, EventTime: at.Unix(),
	})}
}

func goneActivity(st *fakeStrava, gone bool) {
	st.byActivity[100] = StravaActivityResult{Status: StravaFetchNotFound, Gone: gone}
}

func TestStravaDelete_ARunIsRemovedOnlyOnceStravaSaysTheActivityIsGone(t *testing.T) {
	for _, c := range []struct {
		name  string
		setup func(be *fakeBackend, st *fakeStrava)
		asked []bool
	}{
		{"gone", func(_ *fakeBackend, st *fakeStrava) { goneActivity(st, true) }, []bool{false, true}},
		{"still there: hidden from us, or a forged event", func(*fakeBackend, *fakeStrava) {}, []bool{false}},
		{"no token", func(be *fakeBackend, _ *fakeStrava) { delete(be.tokensByUser, "user-A") }, []bool{false}},
	} {
		t.Run(c.name, func(t *testing.T) {
			be, st := connectedStrava(&StravaActivity{ID: 100, Distance: 6000, SportType: "Run", Visibility: "everyone"})
			be.stravaRuns[followedKey] = &StravaRunRef{ID: "run-100", IsPublic: true}
			held := &followedActivity{removal: "removed"}
			be.stravaFollowed[followedKey] = held
			c.setup(be, st)
			if err := newStravaWorker(be, st).handleStravaEvent(context.Background(), stravaDeleteJob(t, time.Now())); err != nil {
				t.Fatal(err)
			}
			if !reflect.DeepEqual(held.asked, c.asked) {
				t.Errorf("deletion calls = %v, want %v", held.asked, c.asked)
			}
		})
	}
}

func TestStravaDelete_AnActivityHiddenThereIsHiddenHere(t *testing.T) {
	yes := true
	be, st := connectedStrava(&StravaActivity{ID: 100, Distance: 6000, SportType: "Run", Private: &yes, Visibility: "only_me"})
	be.stravaRuns[followedKey] = &StravaRunRef{ID: "run-100", IsPublic: true}
	be.stravaFollowed[followedKey] = &followedActivity{}
	if err := newStravaWorker(be, st).handleStravaEvent(context.Background(), stravaDeleteJob(t, time.Now())); err != nil {
		t.Fatal(err)
	}
	if want := []string{"run-100:false:false"}; !reflect.DeepEqual(be.audiences, want) {
		t.Errorf("audiences = %v, want %v", be.audiences, want)
	}
}

func TestStravaDelete_AnOutageIsRetried(t *testing.T) {
	be, st := connectedStrava(&StravaActivity{ID: 100})
	held := &followedActivity{removal: "removed"}
	be.stravaFollowed[followedKey] = held
	w := newStravaWorker(be, st)
	var later *RetryAfterError

	st.byActivity[100] = StravaActivityResult{Status: StravaFetchTransient}
	if err := w.handleStravaEvent(context.Background(), stravaDeleteJob(t, time.Now())); !errors.As(err, &later) {
		t.Errorf("Strava down: err = %v, want a retry", err)
	}
	held.err = &HTTPError{StatusCode: 503}
	if err := w.handleStravaEvent(context.Background(), stravaDeleteJob(t, time.Now())); !errors.As(err, &later) {
		t.Errorf("database down: err = %v, want a retry", err)
	}
}

// A run whose fundraiser took money, one waiting for the switch, and one
// already gone are all answers: the job ends.
func TestStravaDelete_EveryAnswerEndsTheJob(t *testing.T) {
	for _, outcome := range []string{"removed", "kept", "waiting", "already_deleted", "not_here", "already_known"} {
		be, st := connectedStrava(&StravaActivity{ID: 100})
		goneActivity(st, true)
		be.stravaFollowed[followedKey] = &followedActivity{removal: outcome}
		if err := newStravaWorker(be, st).handleStravaEvent(context.Background(), stravaDeleteJob(t, time.Now())); err != nil {
			t.Errorf("%s: %v", outcome, err)
		}
	}
}

func TestStravaDelete_ARunNotHereYetIsLookedForAgainThenDropped(t *testing.T) {
	be, st := connectedStrava(&StravaActivity{ID: 100})
	w := newStravaWorker(be, st)
	var later *RetryAfterError
	if err := w.handleStravaEvent(context.Background(), stravaDeleteJob(t, time.Now())); !errors.As(err, &later) {
		t.Errorf("fresh event: err = %v, want a retry, since the import may still be saving", err)
	}
	if err := w.handleStravaEvent(context.Background(), stravaDeleteJob(t, time.Now().Add(-stravaImportSettles-time.Second))); err != nil {
		t.Errorf("older event: %v", err)
	}
	if len(st.activityCalls) != 0 {
		t.Errorf("a deletion of something not here cost %d Strava requests", len(st.activityCalls))
	}
}

// Decisions § 3425: the runs outlive the link they came over.
func TestStravaDelete_ReachesARunWhoseLinkHasEnded(t *testing.T) {
	ended := StravaLink{UserID: "user-B", ReadAll: true}
	for _, c := range []struct {
		name  string
		setup func(be *fakeBackend, st *fakeStrava)
		want  []bool
		reads int
	}{
		{"nobody to ask", func(be *fakeBackend, _ *fakeStrava) {
			delete(be.integrationByAthlete, 200)
		}, []bool{false, true}, 0},
		{"nobody to ask, and a delete may mean hidden", func(be *fakeBackend, _ *fakeStrava) {
			delete(be.integrationByAthlete, 200)
			be.endedStravaLinks[0].ReadAll = false
		}, []bool{false}, 0},
		{"another account holds the athlete now: gone", func(_ *fakeBackend, st *fakeStrava) {
			goneActivity(st, true)
		}, []bool{false, true}, 1},
		{"another account holds the athlete now: still there", func(*fakeBackend, *fakeStrava) {}, []bool{false}, 1},
	} {
		t.Run(c.name, func(t *testing.T) {
			be, st := connectedStrava(&StravaActivity{ID: 100, Distance: 6000, SportType: "Run", Visibility: "everyone"})
			held := &followedActivity{removal: "removed"}
			be.stravaFollowed[importedKey{"user-B", 100}] = held
			be.endedStravaLinks = []StravaLink{ended}
			c.setup(be, st)
			old := time.Now().Add(-stravaImportSettles - time.Second)
			if err := newStravaWorker(be, st).handleStravaEvent(context.Background(), stravaDeleteJob(t, old)); err != nil {
				t.Fatal(err)
			}
			if !reflect.DeepEqual(held.asked, c.want) {
				t.Errorf("deletion calls = %v, want %v", held.asked, c.want)
			}
			if len(st.activityCalls) != c.reads {
				t.Errorf("Strava was asked %d times, want %d", len(st.activityCalls), c.reads)
			}
		})
	}
}

func TestStravaDelete_AnEndedLinkIsServedWhileTheLiveOnesImportMayStillBeSaving(t *testing.T) {
	be, st := connectedStrava(&StravaActivity{ID: 100})
	goneActivity(st, true)
	held := &followedActivity{removal: "removed"}
	be.stravaFollowed[importedKey{"user-B", 100}] = held
	be.endedStravaLinks = []StravaLink{{UserID: "user-B", ReadAll: true}}
	var later *RetryAfterError
	if err := newStravaWorker(be, st).handleStravaEvent(context.Background(), stravaDeleteJob(t, time.Now())); !errors.As(err, &later) {
		t.Errorf("err = %v, want a retry for the live link", err)
	}
	if want := []bool{false, true}; !reflect.DeepEqual(held.asked, want) {
		t.Errorf("deletion calls = %v, want %v", held.asked, want)
	}
}

func TestStravaDelete_ALinkWhoseGrantIsGoneIsTreatedAsEnded(t *testing.T) {
	for _, dead := range []bool{true, false} {
		refusal := error(&HTTPError{StatusCode: 503})
		if dead {
			refusal = &HTTPError{StatusCode: 400, Body: `{"errors":[{"resource":"RefreshToken","field":"refresh_token","code":"invalid"}]}`}
		}
		be, st := connectedStravaExpired(refusal, StravaActivityResult{Status: StravaFetchNotFound})
		be.liveReadAll = true
		held := &followedActivity{removal: "removed"}
		be.stravaFollowed[followedKey] = held
		job := stravaDeleteJob(t, time.Now())
		job.Attempts = 2
		err := newStravaWorker(be, st).handleStravaEvent(context.Background(), job)
		want := []bool{false}
		if dead {
			want = []bool{false, true}
		}
		if (err == nil) != dead || !reflect.DeepEqual(held.asked, want) {
			t.Errorf("dead = %v: err = %v, calls = %v, want %v", dead, err, held.asked, want)
		}
	}
}

// Decisions § 3433: a 401 or 403 on a grant that still refreshes says nothing
// about the activity, so it is asked again once there is a new access token.
func TestStravaDelete_ARefusedReadIsAskedAgainWithTheNextToken(t *testing.T) {
	in := func(d time.Duration) *time.Time { at := time.Now().Add(d); return &at }
	for _, c := range []struct {
		name      string
		eventAge  time.Duration
		tokenEnds *time.Time
		wantWait  time.Duration // 0: the job ends
	}{
		{"a token with two hours left", time.Minute, in(2 * time.Hour), 2 * time.Hour},
		{"a token whose end is not known", time.Minute, nil, 6 * time.Hour},
		{"an end further off than a token lasts", time.Minute, in(30 * time.Hour), 6 * time.Hour},
		{"the next token still comes inside 48 hours", 45 * time.Hour, in(2 * time.Hour), 2 * time.Hour},
		{"an hour old, a full token", time.Hour, in(6 * time.Hour), 6 * time.Hour},
		{"the token outlasts the 48 hours: one read just before", 43 * time.Hour, in(6 * time.Hour), 5*time.Hour - stravaLastReadBefore},
		{"that last read refused", 48*time.Hour - stravaLastReadBefore, in(time.Hour), 0},
		{"that last read refused, made a little early", 48*time.Hour - stravaLastReadBefore - 30*time.Second, in(time.Hour), 0},
		{"47 hours 59 minutes", 48*time.Hour - time.Minute, in(6 * time.Hour), 0},
		{"48 hours", 48 * time.Hour, in(6 * time.Hour), 0},
	} {
		t.Run(c.name, func(t *testing.T) {
			be, st := connectedStrava(nil)
			be.tokensByUser["user-A"] = TokenPair{AccessToken: "at-A", RefreshToken: "rt-A", TokenExpiry: c.tokenEnds}
			goneActivity(st, false)
			held := &followedActivity{removal: "removed"}
			be.stravaFollowed[followedKey] = held
			w := newStravaWorker(be, st)
			job := stravaDeleteJob(t, time.Now().Add(-c.eventAge))
			err := w.handleStravaEvent(context.Background(), job)
			if c.wantWait == 0 {
				if err != nil {
					t.Fatalf("err = %v, want the job ended", err)
				}
				return
			}
			var later *RetryAfterError
			if !errors.As(err, &later) || !isTransient(err) {
				t.Fatalf("err = %v, want a retry", err)
			}
			if off := c.wantWait - later.After; off < 0 || off > time.Minute {
				t.Errorf("asked again in %v, want %v", later.After, c.wantWait)
			}

			goneActivity(st, true)
			job.Attempts++
			if err := w.handleStravaEvent(context.Background(), job); err != nil {
				t.Fatal(err)
			}
			if want := []bool{false, false, true}; !reflect.DeepEqual(held.asked, want) {
				t.Errorf("deletion calls = %v, want %v", held.asked, want)
			}
		})
	}
}

func TestStravaDelete_ATokenAlreadyRunOutIsWaitedOnForAMinute(t *testing.T) {
	be, st := connectedStrava(nil)
	past := time.Now().Add(-time.Hour)
	var later *RetryAfterError
	err := newStravaWorker(be, st).askAgainAboutStravaDeletion(
		&StravaEventPayload{ObjectID: 100, OwnerID: 200, EventTime: time.Now().Add(-time.Hour).Unix()}, &past)
	if !errors.As(err, &later) || later.After != time.Minute {
		t.Errorf("err = %v, later = %v, want a retry in a minute", err, later)
	}
}

// Outages count against the job's attempts too, so a refusal can come on the
// last one with the 48 hours not up. A retry would only end the job as failed.
func TestStravaDelete_ARefusalOnTheLastAttemptIsHandedToTheSweep(t *testing.T) {
	at := time.Now().Add(-30 * time.Hour)
	refusedOn := func(attempt int16, age time.Duration, reportErr error) (*fakeBackend, error) {
		be, st := connectedStrava(nil)
		goneActivity(st, false)
		be.stravaFollowed[followedKey] = &followedActivity{removal: "removed"}
		be.reportDeletionErr = reportErr
		job := stravaDeleteJob(t, time.Now().Add(-age))
		job.Attempts = attempt
		return be, newStravaWorker(be, st).handleStravaEvent(context.Background(), job)
	}
	be, err := refusedOn(StravaEventMaxAttempts, 30*time.Hour, nil)
	if err != nil {
		t.Fatalf("err = %v, want the job ended", err)
	}
	if len(be.reportedDeletions) != 1 || be.reportedDeletions[0][0] != 200 || be.reportedDeletions[0][1] != 100 ||
		be.reportedDeletions[0][2]-at.Unix() > 2 {
		t.Errorf("reported %v, want the athlete, the activity and the event's own time", be.reportedDeletions)
	}
	var later *RetryAfterError
	if be, err = refusedOn(StravaEventMaxAttempts-1, 30*time.Hour, nil); !errors.As(err, &later) || len(be.reportedDeletions) != 0 {
		t.Errorf("one attempt left: err = %v, reported %v, want a plain retry", err, be.reportedDeletions)
	}
	if be, err = refusedOn(StravaEventMaxAttempts, 48*time.Hour, nil); err != nil || len(be.reportedDeletions) != 0 {
		t.Errorf("48 hours up: err = %v, reported %v, want it ended", err, be.reportedDeletions)
	}
	if _, err = refusedOn(StravaEventMaxAttempts, 30*time.Hour, &HTTPError{StatusCode: 503}); err == nil {
		t.Error("a deletion that could not be handed on ended quietly")
	}
}

func TestReportStravaDeletion_CallsTheRpc(t *testing.T) {
	var path string
	var body map[string]int64
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		path = r.URL.Path
		_ = json.NewDecoder(r.Body).Decode(&body)
		w.WriteHeader(http.StatusNoContent)
	}))
	defer srv.Close()
	if err := NewSupabaseClient(srv.URL, "service-key").ReportStravaDeletion(context.Background(), 200, 100, 1700000000); err != nil {
		t.Fatal(err)
	}
	want := map[string]int64{"p_athlete_id": 200, "p_activity_id": 100, "p_event_time": 1700000000}
	if path != "/rest/v1/rpc/report_strava_deletion" || !reflect.DeepEqual(body, want) {
		t.Errorf("called %s with %v, want %v", path, body, want)
	}
}

func TestStravaDelete_AReadRefusedWithAFreshTokenWaitsForThatTokensEnd(t *testing.T) {
	be, st := connectedStravaExpired(nil, StravaActivityResult{Status: StravaFetchNotFound})
	st.byToken["rt-A"] = StravaTokenResponse{AccessToken: "at-new", RefreshToken: "rt-A2", ExpiresAt: time.Now().Add(3 * time.Hour).Unix()}
	be.stravaFollowed[followedKey] = &followedActivity{removal: "removed"}
	var later *RetryAfterError
	err := newStravaWorker(be, st).handleStravaEvent(context.Background(), stravaDeleteJob(t, time.Now()))
	if !errors.As(err, &later) || later.After > 3*time.Hour || later.After < 3*time.Hour-time.Minute {
		t.Errorf("err = %v, later = %v, want a retry in 3 hours", err, later)
	}
}

func TestStravaDelete_LinksThatCannotBeReadAreRetried(t *testing.T) {
	be, st := connectedStrava(&StravaActivity{ID: 100})
	be.stravaLinksErr = &HTTPError{StatusCode: 503}
	var later *RetryAfterError
	if err := newStravaWorker(be, st).handleStravaEvent(context.Background(), stravaDeleteJob(t, time.Now())); !errors.As(err, &later) {
		t.Errorf("err = %v, want a retry", err)
	}
}

func TestStravaLinksOfAthlete_ReadsLiveEndedAndFormerLinks(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var params map[string]int64
		if err := json.NewDecoder(r.Body).Decode(&params); err != nil || r.URL.Path != "/rest/v1/rpc/strava_links_of_athlete" || params["p_athlete_id"] != 42 {
			t.Errorf("%s with %v, %v", r.URL.Path, params, err)
		}
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`[{"user_id":"a","live":true,"read_all":true},{"user_id":"b","live":false,"read_all":true},{"user_id":"c","live":false,"read_all":false}]`))
	}))
	defer srv.Close()
	got, err := NewSupabaseClient(srv.URL, "service-key").StravaLinksOfAthlete(context.Background(), 42)
	want := []StravaLink{{UserID: "a", Live: true, ReadAll: true}, {UserID: "b", ReadAll: true}, {UserID: "c"}}
	if err != nil || !reflect.DeepEqual(got, want) {
		t.Errorf("links = %+v, %v, want %+v", got, err, want)
	}
}

func TestStravaEdit_ARunReadFromTheArchiveIsNeverOffered(t *testing.T) {
	be, st := connectedStrava(&StravaActivity{ID: 100, Name: "Renamed", Distance: 6000, SportType: "Run", Visibility: "everyone"})
	be.stravaRuns[followedKey] = &StravaRunRef{ID: "run-100", IsPublic: true}
	if err := newStravaWorker(be, st).handleStravaEvent(context.Background(), stravaUpdateJob(t, nil)); err != nil {
		t.Fatal(err)
	}
	if len(st.streamsCalls) != 0 || len(be.uploaded) != 0 {
		t.Error("a run that is not followed was changed")
	}
}

func TestStravaEdit_ANewNameCostsNoTrack(t *testing.T) {
	be, st := connectedStrava(&StravaActivity{ID: 100, Name: "Tempo", Distance: 6000.4, ElapsedTime: 1500, Type: "Run", SportType: "TrailRun"})
	held := &followedActivity{}
	be.stravaRuns[followedKey] = &StravaRunRef{ID: "run-100"}
	be.stravaFollowed[followedKey] = held
	if err := newStravaWorker(be, st).handleStravaEvent(context.Background(), stravaUpdateJob(t, nil)); err != nil {
		t.Fatal(err)
	}
	if len(held.edits) != 1 || held.edits[0].Name != "Tempo" || held.edits[0].ActivityType != "run" || held.edits[0].DistanceM != 6000 || held.edits[0].DurationS != 1500 {
		t.Errorf("edits = %+v", held.edits)
	}
	if len(st.streamsCalls) != 0 {
		t.Error("the track was asked for though no figure moved")
	}
}

func TestStravaEdit_ATypeIsTakenWhenThereIsOneHere(t *testing.T) {
	for sport, want := range map[string]string{
		"Run": "run", "Walk": "walk", "Hike": "hike",
		"Ride": "cycle", "MountainBikeRide": "cycle", "VirtualRide": "cycle",
		"Swim": "", "Yoga": "", "Rowing": "", "SomethingNew": "",
	} {
		be, st := connectedStrava(&StravaActivity{ID: 100, Name: "Renamed", Distance: 6000, Type: sport, SportType: sport})
		held := &followedActivity{}
		be.stravaRuns[followedKey] = &StravaRunRef{ID: "run-100", ActivityType: "run"}
		be.stravaFollowed[followedKey] = held
		if err := newStravaWorker(be, st).handleStravaEvent(context.Background(), stravaUpdateJob(t, nil)); err != nil {
			t.Fatalf("%s: %v", sport, err)
		}
		if len(held.edits) != 1 || held.edits[0].ActivityType != want || held.edits[0].Name != "Renamed" {
			t.Errorf("%s: edits = %+v, want the type %q", sport, held.edits, want)
		}
	}
}

// A steady 20 m/s, which a ride may go and a run may not.
func TestStravaEdit_ACropsBestsAreForTheTypeTheRunHas(t *testing.T) {
	var latlng, secs []json.RawMessage
	for i := range 401 {
		latlng = append(latlng, json.RawMessage(fmt.Sprintf(`[%.6f,-0.1]`, 51.5+float64(i)*20/111195)))
		secs = append(secs, json.RawMessage(fmt.Sprint(i)))
	}
	best := func(held string) *int {
		be, st := connectedStrava(&StravaActivity{ID: 100, Distance: 8000, MovingTime: 400, StartDate: "2026-05-11T10:05:00Z", Type: "Ride", SportType: "Ride"})
		st.streamsByActivity = map[int64]map[string]StravaStream{100: {"latlng": {Data: latlng}, "time": {Data: secs}}}
		be.stravaRuns[followedKey] = &StravaRunRef{ID: "run-100", ActivityType: held}
		followed := &followedActivity{takes: []string{"track_changed"}}
		be.stravaFollowed[followedKey] = followed
		if err := newStravaWorker(be, st).handleStravaEvent(context.Background(), stravaUpdateJob(t, nil)); err != nil {
			t.Fatal(err)
		}
		if len(followed.edits) != 2 || !followed.edits[1].TrackStored {
			t.Fatalf("%s: edits = %+v", held, followed.edits)
		}
		return followed.edits[1].Bests["fastest_5k_s"]
	}
	ride, run := best("cycle"), best("run")
	if ride == nil || *ride > 300 {
		t.Errorf("fastest 5k of the ride = %v, want about 250 s", ride)
	}
	if run != nil && *run <= 300 {
		t.Errorf("a run its owner kept as one got a ride's 5k: %d s", *run)
	}
}

func TestStravaEdit_ACropStoresTheTrackThenTakesTheFiguresOnce(t *testing.T) {
	path := "user-A/run-100.json.gz"
	line := map[string]StravaStream{
		"latlng": {Data: []json.RawMessage{json.RawMessage(`[51.5,-0.1]`), json.RawMessage(`[51.51,-0.1]`)}},
		"time":   {Data: []json.RawMessage{json.RawMessage(`0`), json.RawMessage(`400`)}},
	}
	setup := func() (*fakeBackend, *fakeStrava, *followedActivity) {
		be, st := connectedStrava(&StravaActivity{ID: 100, Distance: 4000, MovingTime: 1000, StartDate: "2026-05-11T10:05:00Z", SportType: "Run"})
		st.streamsByActivity = map[int64]map[string]StravaStream{100: line}
		be.stravaRuns[followedKey] = &StravaRunRef{ID: "run-100", TrackURL: &path}
		held := &followedActivity{takes: []string{"track_changed"}}
		be.stravaFollowed[followedKey] = held
		return be, st, held
	}

	be, st, held := setup()
	w := newStravaWorker(be, st)
	for range 2 {
		if err := w.handleStravaEvent(context.Background(), stravaUpdateJob(t, nil)); err != nil {
			t.Fatal(err)
		}
	}
	if len(be.uploaded[path]) != 2 || len(st.streamsCalls) != 1 {
		t.Errorf("points stored = %d, track reads = %d, want 2 and 1 over two events", len(be.uploaded[path]), len(st.streamsCalls))
	}
	if len(held.edits) != 3 || held.edits[0].TrackStored || !held.edits[1].TrackStored || held.edits[1].TrackURL != path || held.edits[2].TrackStored {
		t.Errorf("edits = %+v", held.edits)
	}

	be, st, held = setup()
	be.uploadErr = &HTTPError{StatusCode: 503}
	var later *RetryAfterError
	if err := newStravaWorker(be, st).handleStravaEvent(context.Background(), stravaUpdateJob(t, nil)); !errors.As(err, &later) {
		t.Errorf("err = %v, want a retry", err)
	}
	if len(held.edits) != 1 {
		t.Error("the figures were taken though the track was not stored")
	}

	be, st, held = setup()
	st.streamsByActivity = nil
	if err := newStravaWorker(be, st).handleStravaEvent(context.Background(), stravaUpdateJob(t, nil)); err != nil {
		t.Fatal(err)
	}
	if len(held.edits) != 1 || len(be.uploaded) != 0 {
		t.Error("new figures were put over the old track")
	}
}

func TestStravaEdit_FiguresRefusedAfterTheTrackAreRetried(t *testing.T) {
	be, st := connectedStrava(&StravaActivity{ID: 100, Distance: 4000, MovingTime: 1000, StartDate: "2026-05-11T10:05:00Z", SportType: "Run"})
	st.streamsByActivity = map[int64]map[string]StravaStream{100: {
		"latlng": {Data: []json.RawMessage{json.RawMessage(`[51.5,-0.1]`), json.RawMessage(`[51.51,-0.1]`)}},
		"time":   {Data: []json.RawMessage{json.RawMessage(`0`), json.RawMessage(`400`)}},
	}}
	be.stravaRuns[followedKey] = &StravaRunRef{ID: "run-100"}
	held := &followedActivity{takes: []string{"track_changed", "track_changed"}, takeErrs: []error{nil, &HTTPError{StatusCode: 400, Body: "refused"}}}
	be.stravaFollowed[followedKey] = held
	w := newStravaWorker(be, st)
	var later *RetryAfterError
	err := w.handleStravaEvent(context.Background(), stravaUpdateJob(t, nil))
	if !errors.As(err, &later) || !strings.Contains(err.Error(), "run-100") {
		t.Fatalf("err = %v, want a retry that names the run", err)
	}
	if err := w.handleStravaEvent(context.Background(), stravaUpdateJob(t, nil)); err != nil {
		t.Fatal(err)
	}
	if len(held.edits) != 4 || !held.edits[3].TrackStored {
		t.Errorf("edits = %+v, want the figures taken on the next attempt", held.edits)
	}
}

// A worker released before its migration gets a 404 from the lookup.
func TestStravaEdit_AFailedLookupStillNarrowsTheRun(t *testing.T) {
	yes := true
	for _, status := range []int{404, 503} {
		be, st := connectedStrava(&StravaActivity{ID: 100, Distance: 6000, SportType: "Run", Private: &yes, Visibility: "only_me"})
		be.stravaRuns[followedKey] = &StravaRunRef{ID: "run-100", IsPublic: true}
		held := &followedActivity{followErr: &HTTPError{StatusCode: status}}
		be.stravaFollowed[followedKey] = held
		err := newStravaWorker(be, st).handleStravaEvent(context.Background(), stravaUpdateJob(t, nil))
		if want := []string{"run-100:false:false"}; !reflect.DeepEqual(be.audiences, want) {
			t.Errorf("%d: audiences = %v, want %v", status, be.audiences, want)
		}
		var later *RetryAfterError
		if err == nil || errors.As(err, &later) != (status == 503) {
			t.Errorf("%d: err = %v", status, err)
		}
		if len(held.edits) != 0 {
			t.Errorf("%d: an edit was taken for a run not known to be followed", status)
		}
	}
}

func TestFetchActivity_OnlyA404SaysTheActivityIsGone(t *testing.T) {
	for status, gone := range map[int]bool{401: false, 403: false, 404: true} {
		srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(status) }))
		got, err := (&StravaClient{BaseURL: srv.URL}).FetchActivity(context.Background(), "at", 100)
		srv.Close()
		if err != nil || got.Status != StravaFetchNotFound || got.Gone != gone {
			t.Errorf("%d: %+v, %v", status, got, err)
		}
	}
}

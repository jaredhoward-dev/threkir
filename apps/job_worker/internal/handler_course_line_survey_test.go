package internal

import (
	"bytes"
	"compress/gzip"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"math"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/jaredhoward-dev/threkir/apps/job_worker/internal/linesurvey"
	"github.com/jaredhoward-dev/threkir/apps/job_worker/internal/livehub"
)

const (
	surveyCourseID = "c0c00000-0000-4000-8000-000000000001"
	surveyLat0     = 37.5
	surveyLng0     = -77.3
	surveyEarthM   = 6371008.8
)

type recordedSurvey struct {
	courseID       string
	matcherVersion int
	lineVersion    string
	stations       []linesurvey.Station
}

// fakeCourseSurvey models the calls the handler makes. clip does what
// clip_track_for_user does: it trims the fixes inside the owner's zones
// off each end and leaves the middle alone, and records whose zones each
// track was cut with.
type fakeCourseSurvey struct {
	zonesErr  error
	source    *CourseLineSurveySource
	sourceErr error
	zones     map[string][]livehub.PrivacyZone
	clipErr   error
	clipRaw   json.RawMessage
	clippedAs []string
	records   []recordedSurvey
}

func (f *fakeBackend) CourseLineSurveySource(_ context.Context, _ string) (*CourseLineSurveySource, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.courseSurvey == nil {
		return nil, errors.New("fakeBackend: course_line_survey not configured")
	}
	return f.courseSurvey.source, f.courseSurvey.sourceErr
}

func (f *fakeBackend) ClipTrackForUser(_ context.Context, userID string, points json.RawMessage) (json.RawMessage, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	cs := f.courseSurvey
	if cs == nil {
		return nil, errors.New("fakeBackend: course_line_survey not configured")
	}
	cs.clippedAs = append(cs.clippedAs, userID)
	if cs.clipErr != nil {
		return nil, cs.clipErr
	}
	if cs.clipRaw != nil {
		return cs.clipRaw, nil
	}
	var in []map[string]any
	if err := json.Unmarshal(points, &in); err != nil {
		return nil, err
	}
	hidden := func(p map[string]any) bool {
		lat, okLat := p["lat"].(float64)
		lng, okLng := p["lng"].(float64)
		return !okLat || !okLng || livehub.IsInAnyZone(lat, lng, cs.zones[userID])
	}
	from, to := 0, len(in)
	if len(cs.zones[userID]) > 0 {
		for from < to && hidden(in[from]) {
			from++
		}
		for to > from && hidden(in[to-1]) {
			to--
		}
	}
	out := []map[string]any{}
	for _, p := range in[from:to] {
		delete(p, "distM")
		out = append(out, p)
	}
	return json.Marshal(out)
}

func (f *fakeBackend) PrivacyZonesForUser(_ context.Context, userID string) ([]livehub.PrivacyZone, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.courseSurvey == nil {
		return nil, errors.New("fakeBackend: course_line_survey not configured")
	}
	return f.courseSurvey.zones[userID], f.courseSurvey.zonesErr
}

func (f *fakeBackend) RecordCourseLineSurvey(_ context.Context, courseID string, matcherVersion int, lineVersion string, stations []linesurvey.Station) (int, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.courseSurvey == nil {
		return 0, errors.New("fakeBackend: course_line_survey not configured")
	}
	f.courseSurvey.records = append(f.courseSurvey.records, recordedSurvey{courseID, matcherVersion, lineVersion, stations})
	return len(stations), nil
}

func surveyAt(x, y float64) (lat, lng float64) {
	lat = surveyLat0 + y/surveyEarthM*180/math.Pi
	lng = surveyLng0 + x/(surveyEarthM*math.Cos(surveyLat0*math.Pi/180))*180/math.Pi
	return lat, lng
}

// surveyTrack is a stored track: a fix every 5 m along a line drawn east
// from the origin, rightM to the right of travel, gzipped as the runs
// bucket holds it.
func surveyTrack(t *testing.T, rightM float64, extra ...map[string]any) []byte {
	t.Helper()
	pts := []map[string]any{}
	for x := 2.5; x < 200; x += 5 {
		lat, lng := surveyAt(x, -rightM)
		pts = append(pts, map[string]any{"lat": lat, "lng": lng, "ts": "2026-12-01T10:00:00Z", "distM": x})
	}
	pts = append(pts, extra...)
	raw, err := json.Marshal(pts)
	if err != nil {
		t.Fatal(err)
	}
	var buf bytes.Buffer
	zw := gzip.NewWriter(&buf)
	_, _ = zw.Write(raw)
	_ = zw.Close()
	return buf.Bytes()
}

func surveyUser(i int) string { return fmt.Sprintf("a%07d-0000-4000-8000-000000000000", i) }
func surveyRun(i int) string  { return fmt.Sprintf("b%07d-0000-4000-8000-000000000000", i) }

// surveyFixture is a 200 m line drawn east and n runners' public runs on
// it, each 6 m to the right.
func surveyFixture(t *testing.T, n int) (*fakeBackend, *Worker, *bytes.Buffer) {
	t.Helper()
	src := &CourseLineSurveySource{MatcherVersion: 4, LineVersion: "0123456789abcdef0123456789abcdef"}
	for _, x := range []float64{0, 200} {
		lat, lng := surveyAt(x, 0)
		src.Waypoints = append(src.Waypoints, struct {
			Lat *float64 `json:"lat"`
			Lng *float64 `json:"lng"`
		}{&lat, &lng})
	}
	objects := map[string][]byte{}
	for i := 0; i < n; i++ {
		path := surveyUser(i) + "/" + surveyRun(i) + ".json.gz"
		src.Runs = append(src.Runs, CourseLineSurveyRun{RunID: surveyRun(i), UserID: surveyUser(i), TrackURL: path})
		objects[path] = surveyTrack(t, 6)
	}
	b := &fakeBackend{
		courseSurvey: &fakeCourseSurvey{source: src, zones: map[string][]livehub.PrivacyZone{}},
		healthErase:  &fakeHealthErase{objects: objects},
	}
	w := newTestWorker(b, nil)
	var logs bytes.Buffer
	w.Log = slog.New(slog.NewTextHandler(&logs, &slog.HandlerOptions{Level: slog.LevelDebug}))
	return b, w, &logs
}

func surveyJob() *Job {
	return &Job{ID: 77, Kind: "course_line_survey", Payload: json.RawMessage(`{"course_id":"` + surveyCourseID + `"}`), Attempts: 1}
}

// assertNamesNoRunner fails when text a job leaves behind (its log lines,
// its stored error) holds a run id, a user id or a track path.
func assertNamesNoRunner(t *testing.T, what, text string, n int) {
	t.Helper()
	for i := 0; i < n; i++ {
		for _, id := range []string{surveyUser(i), surveyRun(i)} {
			if strings.Contains(text, id) {
				t.Fatalf("%s names %s: %s", what, id, text)
			}
		}
	}
	if strings.Contains(text, ".json.gz") {
		t.Fatalf("%s names a track path: %s", what, text)
	}
}

// Six runners 6 m right of a 200 m line: 20 stations, six runners each,
// median 6 m, no spread.
func TestCourseLineSurveyWritesTheMeasuredStations(t *testing.T) {
	b, w, logs := surveyFixture(t, 6)
	w.handle(context.Background(), surveyJob())

	if len(b.finished) != 1 || b.finished[0].Status != "done" {
		t.Fatalf("want finish_job(done), got %+v / deferred %+v", b.finished, b.deferred)
	}
	cs := b.courseSurvey
	if len(cs.records) != 1 {
		t.Fatalf("want one write, got %d", len(cs.records))
	}
	rec := cs.records[0]
	if rec.courseID != surveyCourseID || rec.matcherVersion != 4 || rec.lineVersion != "0123456789abcdef0123456789abcdef" {
		t.Fatalf("write is keyed %+v", rec)
	}
	if len(rec.stations) != 20 {
		t.Fatalf("want 20 stations, got %d", len(rec.stations))
	}
	for k, s := range rec.stations {
		if s.StationM != k*10 || s.Runners != 6 || math.Abs(s.MedianOffsetM-6) > 1e-6 || math.Abs(s.IqrM) > 1e-6 {
			t.Fatalf("station %d: %+v", k, s)
		}
	}
	if len(cs.clippedAs) != 6 {
		t.Fatalf("every track is clipped once, got %d clips", len(cs.clippedAs))
	}
	for i, as := range cs.clippedAs {
		if as != surveyUser(i) {
			t.Fatalf("track %d was clipped with %s's zones", i, as)
		}
	}
	assertNamesNoRunner(t, "the log", logs.String(), 6)
}

func TestCourseLineSurveyWritesNoStationUnderTheFloor(t *testing.T) {
	b, w, _ := surveyFixture(t, 4)
	w.handle(context.Background(), surveyJob())
	if len(b.finished) != 1 || b.finished[0].Status != "done" {
		t.Fatalf("want finish_job(done), got %+v", b.finished)
	}
	if recs := b.courseSurvey.records; len(recs) != 1 || len(recs[0].stations) != 0 {
		t.Fatalf("four runners: want one write of no stations, got %+v", recs)
	}
}

// A second public run under a runner already read does not make a fifth
// runner, whatever the source function sends.
func TestCourseLineSurveyCountsARunnerOnce(t *testing.T) {
	b, w, _ := surveyFixture(t, 4)
	src := b.courseSurvey.source
	again := src.Runs[0]
	again.RunID = surveyRun(9)
	src.Runs = append(src.Runs, again)
	w.handle(context.Background(), surveyJob())
	if recs := b.courseSurvey.records; len(recs) != 1 || len(recs[0].stations) != 0 {
		t.Fatalf("want one write of no stations, got %+v", recs)
	}
	if n := len(b.courseSurvey.clippedAs); n != 4 {
		t.Fatalf("the repeat is not read: want 4 clips, got %d", n)
	}
}

// Five runners, one of them with a privacy zone of 100 m around the point
// 50 m along the line. That runner's fixes are 6 m beside the line, so the
// ones up to x = 147.5 lie inside the zone (the furthest is
// hypot(97.5, 6) = 97.7 m from its centre) and the one at 152.5 is the
// first outside (102.7 m). Only stations 150 to 190 hold five runners, so
// only those five are written; measuring the zone's points would write all
// twenty.
func TestCourseLineSurveyNeverMeasuresAPointInsideAPrivacyZone(t *testing.T) {
	b, w, _ := surveyFixture(t, 5)
	lat, lng := surveyAt(50, 0)
	b.courseSurvey.zones[surveyUser(2)] = []livehub.PrivacyZone{{Lat: lat, Lng: lng, RadiusM: 100}}
	w.handle(context.Background(), surveyJob())

	recs := b.courseSurvey.records
	if len(recs) != 1 {
		t.Fatalf("want one write, got %d", len(recs))
	}
	var got []int
	for _, s := range recs[0].stations {
		got = append(got, s.StationM)
		if s.Runners != 5 {
			t.Fatalf("station %d: %d runners", s.StationM, s.Runners)
		}
	}
	if fmt.Sprint(got) != "[150 160 170 180 190]" {
		t.Fatalf("stations written: %v, want only those outside the zone", got)
	}
}

// The same zone, but the runner's track starts with a fix 60 m behind the
// start line, outside the zone (hypot(110, 6) = 110.2 m from its centre),
// so the zone is a pass through the middle of the run: the clip trims
// nothing and serves every fix, as it does to any reader. The worker's own
// zone check still drops the fixes inside, and the same five stations are
// written. The lead-in fix is behind the line's start and is no station's.
func TestCourseLineSurveyNeverMeasuresAZonePassedMidRun(t *testing.T) {
	b, w, _ := surveyFixture(t, 5)
	lat, lng := surveyAt(50, 0)
	b.courseSurvey.zones[surveyUser(2)] = []livehub.PrivacyZone{{Lat: lat, Lng: lng, RadiusM: 100}}
	leadLat, leadLng := surveyAt(-60, -6)
	var pts []map[string]any
	pts = append(pts, map[string]any{"lat": leadLat, "lng": leadLng})
	for x := 2.5; x < 200; x += 5 {
		pLat, pLng := surveyAt(x, -6)
		pts = append(pts, map[string]any{"lat": pLat, "lng": pLng})
	}
	raw, _ := json.Marshal(pts)
	b.healthErase.objects[b.courseSurvey.source.Runs[2].TrackURL] = raw
	w.handle(context.Background(), surveyJob())

	recs := b.courseSurvey.records
	if len(recs) != 1 {
		t.Fatalf("want one write, got %d", len(recs))
	}
	var got []int
	for _, s := range recs[0].stations {
		got = append(got, s.StationM)
	}
	if fmt.Sprint(got) != "[150 160 170 180 190]" {
		t.Fatalf("stations written: %v, want only those outside the zone", got)
	}
}

// A fix whose raw position is outside the zone and whose smoothed position
// is inside it is still a fix in the zone.
func TestCourseLineSurveyNeverMeasuresAFixSmoothedIntoAZone(t *testing.T) {
	b, w, _ := surveyFixture(t, 5)
	zLat, zLng := surveyAt(100, 300)
	b.courseSurvey.zones[surveyUser(2)] = []livehub.PrivacyZone{{Lat: zLat, Lng: zLng, RadiusM: 100}}
	var pts []map[string]any
	for x := 2.5; x < 200; x += 5 {
		pLat, pLng := surveyAt(x, -6)
		pt := map[string]any{"lat": pLat, "lng": pLng}
		if x < 100 {
			pt["smoothedLat"], pt["smoothedLng"] = zLat, zLng
		}
		pts = append(pts, pt)
	}
	raw, _ := json.Marshal(pts)
	b.healthErase.objects[b.courseSurvey.source.Runs[2].TrackURL] = raw
	w.handle(context.Background(), surveyJob())

	recs := b.courseSurvey.records
	if len(recs) != 1 {
		t.Fatalf("want one write, got %d", len(recs))
	}
	var got []int
	for _, s := range recs[0].stations {
		got = append(got, s.StationM)
	}
	if fmt.Sprint(got) != "[100 110 120 130 140 150 160 170 180 190]" {
		t.Fatalf("stations written: %v, want only those whose smoothed fix is outside the zone", got)
	}
}

// Zones that cannot be read are not "no zones": nothing is written.
func TestCourseLineSurveyWritesNothingWhenZonesCannotBeRead(t *testing.T) {
	b, w, _ := surveyFixture(t, 6)
	b.courseSurvey.zonesErr = errors.New("privacy_zones decode: bad value for " + surveyUser(0))
	w.handle(context.Background(), surveyJob())
	if len(b.courseSurvey.records) != 0 || len(b.finished) != 1 || b.finished[0].Status != "failed" {
		t.Fatalf("want failed with nothing written, got %+v / %+v", b.finished, b.courseSurvey.records)
	}
	assertNamesNoRunner(t, "the job error", *b.finished[0].ErrorMsg, 6)
}

// The clip is the only way a track reaches the measurement: when it fails
// nothing is written, and the job is retried or failed, never done.
func TestCourseLineSurveyWritesNothingWhenATrackCannotBeClipped(t *testing.T) {
	for _, clipErr := range []error{
		&HTTPError{StatusCode: 503, Method: "POST", Endpoint: "/rest/v1/rpc/clip_track_for_user", Body: surveyUser(0)},
		&HTTPError{StatusCode: 403, Method: "POST", Endpoint: "/rest/v1/rpc/clip_track_for_user"},
		errors.New("clip exploded for " + surveyUser(0)),
	} {
		b, w, logs := surveyFixture(t, 6)
		b.courseSurvey.clipErr = clipErr
		w.handle(context.Background(), surveyJob())
		if len(b.courseSurvey.records) != 0 {
			t.Fatalf("%v: a survey was written from unclipped tracks", clipErr)
		}
		for _, f := range b.finished {
			if f.Status == "done" {
				t.Fatalf("%v: job finished done", clipErr)
			}
			if f.ErrorMsg != nil {
				assertNamesNoRunner(t, "the job error", *f.ErrorMsg, 6)
			}
		}
		for _, d := range b.deferred {
			if d.ErrMsg != nil {
				assertNamesNoRunner(t, "the deferred error", *d.ErrMsg, 6)
			}
		}
		if len(b.finished)+len(b.deferred) != 1 {
			t.Fatalf("%v: want one finish or defer, got %+v %+v", clipErr, b.finished, b.deferred)
		}
		assertNamesNoRunner(t, "the log", logs.String(), 6)
	}

	b, w, _ := surveyFixture(t, 6)
	b.courseSurvey.clipRaw = json.RawMessage(`null`)
	w.handle(context.Background(), surveyJob())
	if len(b.courseSurvey.records) != 0 || len(b.finished) != 1 || b.finished[0].Status == "done" {
		t.Fatalf("a clip that answers no list must fail the job: %+v", b.finished)
	}
}

// A 5xx on the clip is retried; the status survives the redaction.
func TestCourseLineSurveyRetriesAClipOutage(t *testing.T) {
	b, w, _ := surveyFixture(t, 6)
	b.courseSurvey.clipErr = &HTTPError{StatusCode: 503}
	w.handle(context.Background(), surveyJob())
	if len(b.deferred) != 1 || len(b.finished) != 0 {
		t.Fatalf("want a defer, got finished %+v deferred %+v", b.finished, b.deferred)
	}
}

// A run whose track is not in its owner's folder would be clipped with
// someone else's zones: it is left out, unread. Five runners remain, so
// the survey is still written, from five.
func TestCourseLineSurveyLeavesOutATrackOutsideItsOwnersFolder(t *testing.T) {
	b, w, _ := surveyFixture(t, 6)
	b.courseSurvey.source.Runs[3].TrackURL = b.courseSurvey.source.Runs[0].TrackURL
	w.handle(context.Background(), surveyJob())
	recs := b.courseSurvey.records
	if len(recs) != 1 || len(recs[0].stations) != 20 || recs[0].stations[0].Runners != 5 {
		t.Fatalf("want 20 stations of five runners, got %+v", recs)
	}
	for _, as := range b.courseSurvey.clippedAs {
		if as == surveyUser(3) {
			t.Fatal("the misfiled track was read and clipped")
		}
	}
}

// A deleted track is one runner fewer, unless that leaves no station: then
// the stored survey stands. A refused or failing Storage read fails the job
// rather than writing a survey from whoever was left.
func TestCourseLineSurveyTrackReadFailures(t *testing.T) {
	b, w, _ := surveyFixture(t, 7)
	delete(b.healthErase.objects, b.courseSurvey.source.Runs[6].TrackURL)
	b.healthErase.objects[b.courseSurvey.source.Runs[5].TrackURL] = []byte(`{"not":"a list"}`)
	w.handle(context.Background(), surveyJob())
	recs := b.courseSurvey.records
	if len(recs) != 1 || len(recs[0].stations) != 20 || recs[0].stations[0].Runners != 5 {
		t.Fatalf("two unreadable tracks of seven leave 20 stations of five runners, got %+v", recs)
	}
	if len(b.finished) != 1 || b.finished[0].Status != "done" {
		t.Fatalf("want done, got %+v", b.finished)
	}

	b, w, _ = surveyFixture(t, 6)
	delete(b.healthErase.objects, b.courseSurvey.source.Runs[5].TrackURL)
	b.healthErase.objects[b.courseSurvey.source.Runs[4].TrackURL] = []byte(`{"not":"a list"}`)
	w.handle(context.Background(), surveyJob())
	if len(b.courseSurvey.records) != 0 || len(b.finished) != 1 || b.finished[0].Status == "done" {
		t.Fatalf("unreadable tracks that leave no station must not empty the stored survey: %+v %+v", b.courseSurvey.records, b.finished)
	}

	b, w, _ = surveyFixture(t, 6)
	b.healthErase = nil
	w.handle(context.Background(), surveyJob())
	if len(b.courseSurvey.records) != 0 || len(b.finished) != 1 || b.finished[0].Status != "failed" {
		t.Fatalf("a Storage read that fails must fail the job unwritten: %+v", b.finished)
	}
}

// Every track gone at once is a moved bucket or path, not six deletions:
// the job fails and the stored survey stands.
func TestCourseLineSurveyWritesNothingWhenMostTracksAreUnreadable(t *testing.T) {
	b, w, logs := surveyFixture(t, 6)
	for i := 0; i < 4; i++ {
		delete(b.healthErase.objects, b.courseSurvey.source.Runs[i].TrackURL)
	}
	w.handle(context.Background(), surveyJob())
	if len(b.courseSurvey.records) != 0 {
		t.Fatalf("four of six tracks unreadable must write nothing, got %+v", b.courseSurvey.records)
	}
	if len(b.finished) != 1 || b.finished[0].Status == "done" {
		t.Fatalf("want the job not done, got %+v", b.finished)
	}
	assertNamesNoRunner(t, "the log", logs.String(), 6)
}

// An off-track fix is never line, and a fix far outside the course's box
// is not carried: a sixth runner made only of those adds nothing.
func TestCourseLineSurveyDropsOffTrackAndFarFixes(t *testing.T) {
	b, w, _ := surveyFixture(t, 4)
	var extra []map[string]any
	for x := 2.5; x < 200; x += 5 {
		lat, lng := surveyAt(x, -6)
		extra = append(extra, map[string]any{"lat": lat, "lng": lng, "offTrack": true})
	}
	farLat, farLng := surveyAt(100, 5000)
	extra = append(extra, map[string]any{"lat": farLat, "lng": farLng}, map[string]any{"ts": "2026-12-01T10:00:00Z"})
	path := surveyUser(8) + "/" + surveyRun(8) + ".json.gz"
	raw, _ := json.Marshal(extra)
	b.healthErase.objects[path] = raw
	b.courseSurvey.source.Runs = append(b.courseSurvey.source.Runs,
		CourseLineSurveyRun{RunID: surveyRun(8), UserID: surveyUser(8), TrackURL: path})
	w.handle(context.Background(), surveyJob())
	if recs := b.courseSurvey.records; len(recs) != 1 || len(recs[0].stations) != 0 {
		t.Fatalf("want one write of no stations, got %+v", recs)
	}
}

func TestCourseLineSurveyFinishesUnwrittenWhenTheSourceIsNull(t *testing.T) {
	b, w, _ := surveyFixture(t, 6)
	b.courseSurvey.source = nil
	w.handle(context.Background(), surveyJob())
	if len(b.finished) != 1 || b.finished[0].Status != "done" || len(b.courseSurvey.records) != 0 {
		t.Fatalf("want done with nothing written, got %+v / %+v", b.finished, b.courseSurvey.records)
	}
	if len(b.courseSurvey.clippedAs) != 0 {
		t.Fatal("no track is read when the survey may not run")
	}
}

func TestCourseLineSurveyRefusesAMalformedPayload(t *testing.T) {
	for _, payload := range []string{`{}`, `[]`, `{"course_id":7}`, `{"course_id":"nope"}`, `{"course_id":"C0C00000-0000-4000-8000-000000000001"}`} {
		b, w, _ := surveyFixture(t, 6)
		job := surveyJob()
		job.Payload = json.RawMessage(payload)
		w.handle(context.Background(), job)
		if len(b.finished) != 1 || b.finished[0].Status != "failed" {
			t.Fatalf("payload %s: want failed, got %+v", payload, b.finished)
		}
		if len(b.courseSurvey.records) != 0 || len(b.courseSurvey.clippedAs) != 0 {
			t.Fatalf("payload %s: the backend was called", payload)
		}
	}
}

func TestSupabaseClient_CourseLineSurveyWire(t *testing.T) {
	bodies := map[string]map[string]json.RawMessage{}
	answers := map[string]string{
		"/rest/v1/rpc/course_line_survey_source": `{"course_id":"` + surveyCourseID + `","matcher_version":4,"line_version":"abc","laps":1,` +
			`"waypoints":[{"lat":37.5,"lng":-77.3},{"lat":37.5,"lng":-77.29}],` +
			`"runs":[{"run_id":"r1","user_id":"u1","track_url":"u1/r1.json.gz","started_at":"2026-12-01T10:00:00Z"}]}`,
		"/rest/v1/rpc/clip_track_for_user":       `[{"lat":1,"lng":2}]`,
		"/rest/v1/rpc/record_course_line_survey": `1`,
	}
	srv := httptest.NewServer(http.HandlerFunc(func(rw http.ResponseWriter, r *http.Request) {
		answer, ok := answers[r.URL.Path]
		if !ok {
			t.Errorf("unexpected path %s", r.URL.Path)
		}
		raw, _ := io.ReadAll(r.Body)
		var m map[string]json.RawMessage
		_ = json.Unmarshal(raw, &m)
		bodies[r.URL.Path] = m
		_, _ = rw.Write([]byte(answer))
	}))
	defer srv.Close()
	c := NewSupabaseClient(srv.URL, "service-key")
	ctx := context.Background()

	src, err := c.CourseLineSurveySource(ctx, surveyCourseID)
	if err != nil || src == nil || src.MatcherVersion != 4 || src.LineVersion != "abc" ||
		len(src.Waypoints) != 2 || *src.Waypoints[1].Lng != -77.29 ||
		len(src.Runs) != 1 || src.Runs[0].UserID != "u1" || src.Runs[0].TrackURL != "u1/r1.json.gz" {
		t.Fatalf("source = %+v, %v", src, err)
	}
	if got := string(bodies["/rest/v1/rpc/course_line_survey_source"]["p_course_id"]); got != `"`+surveyCourseID+`"` {
		t.Fatalf("p_course_id = %s", got)
	}

	clipped, err := c.ClipTrackForUser(ctx, "u1", json.RawMessage(`[{"lat":1,"lng":2},{"lat":3,"lng":4}]`))
	if err != nil || string(clipped) != `[{"lat":1,"lng":2}]` {
		t.Fatalf("clip = %s, %v", clipped, err)
	}
	clip := bodies["/rest/v1/rpc/clip_track_for_user"]
	if string(clip["target_user_id"]) != `"u1"` || string(clip["points"]) != `[{"lat":1,"lng":2},{"lat":3,"lng":4}]` {
		t.Fatalf("clip body = %v", clip)
	}

	n, err := c.RecordCourseLineSurvey(ctx, surveyCourseID, 4, "abc",
		[]linesurvey.Station{{StationM: 30, Runners: 5, MedianOffsetM: 6.5, IqrM: 1.25}})
	if err != nil || n != 1 {
		t.Fatalf("record = %d, %v", n, err)
	}
	rec := bodies["/rest/v1/rpc/record_course_line_survey"]
	if string(rec["p_matcher_version"]) != `4` || string(rec["p_line_version"]) != `"abc"` ||
		string(rec["p_stations"]) != `[{"station_m":30,"runners":5,"median_offset_m":6.5,"iqr_m":1.25}]` {
		t.Fatalf("record body = %v", rec)
	}
	if _, err := c.RecordCourseLineSurvey(ctx, surveyCourseID, 4, "abc", nil); err != nil {
		t.Fatal(err)
	}
	if got := string(bodies["/rest/v1/rpc/record_course_line_survey"]["p_stations"]); got != `[]` {
		t.Fatalf("no stations must go as an empty list, got %s", got)
	}
}

func TestSupabaseClient_PrivacyZonesForUser(t *testing.T) {
	answer := `[{"prefs":{"privacy_zones":[{"lat":37.5,"lng":-77.3,"radius_m":250}]}}]`
	var query string
	srv := httptest.NewServer(http.HandlerFunc(func(rw http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/rest/v1/user_settings" {
			t.Errorf("path = %s", r.URL.Path)
		}
		query = r.URL.RawQuery
		_, _ = rw.Write([]byte(answer))
	}))
	defer srv.Close()
	c := NewSupabaseClient(srv.URL, "service-key")
	zones, err := c.PrivacyZonesForUser(context.Background(), "u1")
	if err != nil || len(zones) != 1 || zones[0].RadiusM != 250 || zones[0].Lng != -77.3 {
		t.Fatalf("zones = %+v, %v", zones, err)
	}
	if !strings.Contains(query, "user_id=eq.u1") || !strings.Contains(query, "select=prefs") {
		t.Fatalf("query = %s", query)
	}
	for _, none := range []string{`[]`, `[{"prefs":{}}]`, `[{"prefs":{"privacy_zones":null}}]`} {
		answer = none
		if zones, err := c.PrivacyZonesForUser(context.Background(), "u1"); err != nil || len(zones) != 0 {
			t.Fatalf("%s: want no zones, got %+v, %v", none, zones, err)
		}
	}
	answer = `[{"prefs":{"privacy_zones":"home"}}]`
	if _, err := c.PrivacyZonesForUser(context.Background(), "u1"); err == nil {
		t.Fatal("zones that do not decode must be an error, not no zones")
	}
}

func TestSupabaseClient_CourseLineSurveySourceNull(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(rw http.ResponseWriter, _ *http.Request) {
		_, _ = rw.Write([]byte(`null`))
	}))
	defer srv.Close()
	src, err := NewSupabaseClient(srv.URL, "service-key").CourseLineSurveySource(context.Background(), surveyCourseID)
	if err != nil || src != nil {
		t.Fatalf("a null answer is no source: %+v, %v", src, err)
	}
}

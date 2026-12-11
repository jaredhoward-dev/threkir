package internal

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"strings"

	"github.com/jaredhoward-dev/threkir/apps/job_worker/internal/linesurvey"
	"github.com/jaredhoward-dev/threkir/apps/job_worker/internal/livehub"
)

const (
	// The limits `clip-public-track` puts on a track it will serve.
	surveyMaxTrackBytes  = 5 * 1024 * 1024
	surveyMaxTrackPoints = 50_000
	// A fix outside the line's bounding box grown by this much cannot be
	// within linesurvey.MaxOffsetM of the line, so it is not kept in
	// memory. A degree of latitude is about 111 km and a degree of
	// longitude never longer, so 0.001 degrees is at most 111 m and, up to
	// 60 degrees of latitude, at least 55 m.
	surveyBoxMarginDeg = 0.001
)

// CourseLineSurveyPayload is the queue's shape: {course_id}, a
// park_courses id.
type CourseLineSurveyPayload struct {
	CourseID *string `json:"course_id"`
}

// handleCourseLineSurvey drains kind='course_line_survey' (issue #1588,
// Slice 1): measure where the public runs recorded on a park course sit
// against its drawn line and write the per-station aggregates.
//
// Privacy, fail closed. A track is measured only as another reader of a
// public run would get it: through clip_track_for_user under the run
// owner's id, which trims the stretch inside the owner's privacy zones off
// each end. That function leaves a pass through a zone in the middle of a
// run on the served line, and a survey has no reason to measure one, so
// every fix that survives the clip is also tested against the owner's
// zones here (livehub.IsInAnyZone, the Go mirror of privacy_in_any_zone)
// and dropped inside one. A track that cannot be clipped, or whose owner's
// zones cannot be read, is never measured: either failure fails the job,
// and a run whose track does not sit in its owner's own folder is left
// out, because it would be clipped against someone else's zones. Run ids, user ids and
// fixes live in memory for the length of the job; the write carries
// aggregates only and no log line or job error names a run, a runner or a
// Storage path.
func (w *Worker) handleCourseLineSurvey(ctx context.Context, job *Job) error {
	var p CourseLineSurveyPayload
	if err := json.Unmarshal(job.Payload, &p); err != nil {
		return errors.New("bad payload: not a JSON object")
	}
	if p.CourseID == nil || !reLowerUUID.MatchString(*p.CourseID) {
		return errors.New("bad payload: course_id is not a uuid")
	}
	courseID := *p.CourseID

	src, err := w.Backend.CourseLineSurveySource(ctx, courseID)
	if err != nil {
		return surveyStepError("read source", err)
	}
	if src == nil {
		w.Log.Info("course line survey skipped: flag off or course not surveyable", "course_id", courseID)
		return nil
	}
	line := make([][]float64, 0, len(src.Waypoints))
	for _, wp := range src.Waypoints {
		if wp.Lat == nil || wp.Lng == nil {
			return errors.New("course line survey: the course line has a point without a position")
		}
		line = append(line, []float64{*wp.Lng, *wp.Lat})
	}
	if len(line) < 2 {
		return errors.New("course line survey: the course line has fewer than two points")
	}
	box := surveyBoxOf(line)

	tracks := make([]linesurvey.Track, 0, len(src.Runs))
	seen := map[string]bool{}
	skipped := 0
	for _, run := range src.Runs {
		if run.UserID == "" || seen[run.UserID] {
			continue
		}
		seen[run.UserID] = true
		if !strings.HasPrefix(run.TrackURL, run.UserID+"/") {
			skipped++
			continue
		}
		fixes, ok, err := w.clippedSurveyFixes(ctx, run, box)
		if err != nil {
			return err
		}
		if !ok {
			skipped++
			continue
		}
		tracks = append(tracks, linesurvey.Track{Runner: run.UserID, Fixes: fixes})
	}

	// A survey replaces the course's rows, so one read from half its runs
	// or fewer (every track answering 404 after a bucket or path change),
	// or one left empty by the tracks it could not read, must not stand in
	// for the one already stored.
	if skipped*2 >= skipped+len(tracks) && skipped > 0 {
		return fmt.Errorf("course line survey: %d of %d tracks unreadable", skipped, skipped+len(tracks))
	}

	stations := linesurvey.Survey(line, tracks)
	if skipped > 0 && len(stations) == 0 {
		return fmt.Errorf("course line survey: no station with %d of %d tracks unreadable", skipped, skipped+len(tracks))
	}
	written, err := w.Backend.RecordCourseLineSurvey(ctx, courseID, src.MatcherVersion, src.LineVersion, stations)
	if err != nil {
		return surveyStepError("record", err)
	}
	w.Log.Info("course line survey recorded",
		"course_id", courseID, "tracks", len(tracks), "tracks_skipped", skipped,
		"stations", len(stations), "rows_written", written)
	return nil
}

// clippedSurveyFixes reads one run's track and returns it as a non-owner
// is served it, cut down to the fixes near the line. ok is false for a
// track this job will never be able to read (gone, which Storage answers
// as 404 or 400, malformed, or over the served limits). Anything else is an
// error that fails the job, so a refused key or an outage cannot replace a
// course's rows with an empty survey; a failed clip is always an error.
func (w *Worker) clippedSurveyFixes(ctx context.Context, run CourseLineSurveyRun, box surveyBox) ([]linesurvey.Fix, bool, error) {
	body, err := w.Backend.DownloadRunsObject(ctx, run.TrackURL)
	if err != nil {
		var hErr *HTTPError
		if errors.As(err, &hErr) && (hErr.StatusCode == 404 || hErr.StatusCode == 400) {
			return nil, false, nil
		}
		return nil, false, surveyStepError("read track", err)
	}
	if len(body) > surveyMaxTrackBytes {
		return nil, false, nil
	}
	raw, err := gunzipIfGzipped(body)
	if err != nil {
		return nil, false, nil
	}
	var points []json.RawMessage
	if err := json.Unmarshal(raw, &points); err != nil || len(points) > surveyMaxTrackPoints {
		return nil, false, nil
	}

	clipped, err := w.Backend.ClipTrackForUser(ctx, run.UserID, raw)
	if err != nil {
		return nil, false, surveyStepError("clip track", err)
	}
	zones, err := w.Backend.PrivacyZonesForUser(ctx, run.UserID)
	if err != nil {
		return nil, false, surveyStepError("read privacy zones", err)
	}
	var served []struct {
		Lat            *float64 `json:"lat"`
		Lng            *float64 `json:"lng"`
		SmoothedLat    *float64 `json:"smoothedLat"`
		SmoothedLng    *float64 `json:"smoothedLng"`
		AccuracyMetres *float64 `json:"accuracyMetres"`
		OffTrack       bool     `json:"offTrack"`
	}
	dec := json.NewDecoder(bytes.NewReader(clipped))
	if err := dec.Decode(&served); err != nil || served == nil {
		return nil, false, errors.New("course line survey: clip track: the answer is not a list of points")
	}
	fixes := make([]linesurvey.Fix, 0, len(served))
	for _, pt := range served {
		if pt.OffTrack || pt.Lat == nil || pt.Lng == nil || !box.holds(*pt.Lat, *pt.Lng) {
			continue
		}
		if livehub.IsInAnyZone(*pt.Lat, *pt.Lng, zones) {
			continue
		}
		if pt.SmoothedLat != nil && pt.SmoothedLng != nil && livehub.IsInAnyZone(*pt.SmoothedLat, *pt.SmoothedLng, zones) {
			continue
		}
		fixes = append(fixes, linesurvey.Fix{Lat: *pt.Lat, Lng: *pt.Lng, AccuracyM: pt.AccuracyMetres})
	}
	return fixes, true, nil
}

type surveyBox struct{ minLat, maxLat, minLng, maxLng float64 }

func surveyBoxOf(line [][]float64) surveyBox {
	b := surveyBox{math.Inf(1), math.Inf(-1), math.Inf(1), math.Inf(-1)}
	for _, p := range line {
		b.minLng = math.Min(b.minLng, p[0])
		b.maxLng = math.Max(b.maxLng, p[0])
		b.minLat = math.Min(b.minLat, p[1])
		b.maxLat = math.Max(b.maxLat, p[1])
	}
	return b
}

func (b surveyBox) holds(lat, lng float64) bool {
	return lat >= b.minLat-surveyBoxMarginDeg && lat <= b.maxLat+surveyBoxMarginDeg &&
		lng >= b.minLng-surveyBoxMarginDeg && lng <= b.maxLng+surveyBoxMarginDeg
}

// surveyStepError names the step that failed and how the job should be
// classified, and nothing else: an upstream error's own text carries the
// request path, which for a track is the runner's folder and the run's id.
func surveyStepError(step string, err error) error {
	var hErr *HTTPError
	if errors.As(err, &hErr) {
		return fmt.Errorf("course line survey: %s: %w", step, &HTTPError{StatusCode: hErr.StatusCode})
	}
	if isTransient(err) {
		return fmt.Errorf("course line survey: %s: %w", step, context.DeadlineExceeded)
	}
	return fmt.Errorf("course line survey: %s failed", step)
}

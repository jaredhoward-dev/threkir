package internal

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/url"

	"github.com/jaredhoward-dev/threkir/apps/job_worker/internal/linesurvey"
	"github.com/jaredhoward-dev/threkir/apps/job_worker/internal/livehub"
	"github.com/jaredhoward-dev/threkir/apps/job_worker/internal/schema"
)

// CourseLineSurveyRun is one public timed run of a course: the runner's
// most recent. UserID tells runners apart and names whose privacy zones cut
// the track; neither id is written anywhere.
type CourseLineSurveyRun struct {
	RunID    string `json:"run_id"`
	UserID   string `json:"user_id"`
	TrackURL string `json:"track_url"`
}

// CourseLineSurveySource is what `course_line_survey_source` answers for a
// course whose survey may run.
type CourseLineSurveySource struct {
	MatcherVersion int    `json:"matcher_version"`
	LineVersion    string `json:"line_version"`
	Waypoints      []struct {
		Lat *float64 `json:"lat"`
		Lng *float64 `json:"lng"`
	} `json:"waypoints"`
	Runs []CourseLineSurveyRun `json:"runs"`
}

// CourseLineSurveySource calls the service-role `course_line_survey_source`
// RPC. It answers JSON null, returned here as nil, when the survey flag is
// off, the course is gone or its catalogue segment is inactive.
func (c *SupabaseClient) CourseLineSurveySource(ctx context.Context, courseID string) (*CourseLineSurveySource, error) {
	var out *CourseLineSurveySource
	if err := c.rpc(ctx, "course_line_survey_source", map[string]any{"p_course_id": courseID}, &out); err != nil {
		return nil, err
	}
	return out, nil
}

// ClipTrackForUser runs a stored track through `clip_track_for_user`, the
// function `clip-public-track` serves every non-owner from: it removes the
// owner's privacy zones and every off-track fix.
func (c *SupabaseClient) ClipTrackForUser(ctx context.Context, userID string, points json.RawMessage) (json.RawMessage, error) {
	var out json.RawMessage
	params := map[string]any{"target_user_id": userID, "points": points}
	if err := c.rpc(ctx, "clip_track_for_user", params, &out); err != nil {
		return nil, err
	}
	return out, nil
}

// PrivacyZonesForUser reads a member's privacy zones from
// user_settings.prefs. No row or no key is no zones; zones that do not
// decode are an error, never "none".
func (c *SupabaseClient) PrivacyZonesForUser(ctx context.Context, userID string) ([]livehub.PrivacyZone, error) {
	q := url.Values{}
	q.Set("user_id", "eq."+userID)
	q.Set("select", "prefs")
	q.Set("limit", "1")
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, c.BaseURL+"/rest/v1/"+schema.TableUserSettings+"?"+q.Encode(), nil)
	if err != nil {
		return nil, err
	}
	body, err := c.do(ctx, req)
	if err != nil {
		return nil, err
	}
	var rows []struct {
		Prefs map[string]json.RawMessage `json:"prefs"`
	}
	if err := json.Unmarshal(body, &rows); err != nil {
		return nil, fmt.Errorf("user_settings decode: %w", err)
	}
	if len(rows) == 0 {
		return nil, nil
	}
	raw, ok := rows[0].Prefs[schema.PrefsPrivacyZones]
	if !ok || string(raw) == "null" {
		return nil, nil
	}
	var zones []livehub.PrivacyZone
	if err := json.Unmarshal(raw, &zones); err != nil {
		return nil, fmt.Errorf("privacy_zones decode: %w", err)
	}
	return zones, nil
}

// RecordCourseLineSurvey replaces the course's rows for one matcher and
// line version through `record_course_line_survey` and returns how many
// rows the database kept.
func (c *SupabaseClient) RecordCourseLineSurvey(ctx context.Context, courseID string, matcherVersion int, lineVersion string, stations []linesurvey.Station) (int, error) {
	if stations == nil {
		stations = []linesurvey.Station{}
	}
	params := map[string]any{
		"p_course_id":       courseID,
		"p_matcher_version": matcherVersion,
		"p_line_version":    lineVersion,
		"p_stations":        stations,
	}
	var written int
	if err := c.rpc(ctx, "record_course_line_survey", params, &written); err != nil {
		return 0, err
	}
	return written, nil
}

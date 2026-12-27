package internal

import (
	"context"
	"encoding/json"
	"fmt"
	"math"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"

	"github.com/jaredhoward-dev/threkir/apps/job_worker/internal/schema"
)

// What an activity's later life on Strava does to the run imported from it
// (decisions § 3412). The database decides which runs and which fields may
// follow Strava; this file only asks Strava and stores a changed track.

// stravaImportSettles is how long after a deletion the import of the same
// activity can still be on its way: the Edge Function holds its job for ten
// minutes, and the two events can arrive in either order.
const stravaImportSettles = 15 * time.Minute

// StravaLink is one account's link to a Strava athlete, ended ones included:
// the runs it imported are still here.
type StravaLink struct {
	UserID string
	Live   bool
	// ReadAll is whether the runner granted `activity:read_all`. Without it
	// Strava also sends a delete for an activity its owner only hid
	// (https://developers.strava.com/docs/webhooks/).
	ReadAll bool
}

// askAboutStravaDeletion is the links holding a run that came from the deleted
// activity, so that Strava has to be asked. An account whose link has ended is
// among them (decisions § 3425). notHereYet is set when the live link holds
// none soon after the event: an import that read the activity before it went
// may not have saved its run yet, so the event has to come again.
func (w *Worker) askAboutStravaDeletion(ctx context.Context, p *StravaEventPayload) (holders []StravaLink, notHereYet, err error) {
	links, err := w.Backend.StravaLinksOfAthlete(ctx, p.OwnerID)
	if err != nil {
		return nil, nil, fmt.Errorf("strava_event: links of the athlete: %w", err)
	}
	for _, link := range links {
		outcome, err := w.Backend.RemoveRunDeletedOnStrava(ctx, link.UserID, p.ObjectID, p.EventTime, false)
		if err != nil {
			return nil, nil, fmt.Errorf("strava_event: deletion lookup: %w", err)
		}
		switch {
		case outcome == "ask_strava":
			holders = append(holders, link)
		case outcome == "not_followed" && link.Live && time.Since(time.Unix(p.EventTime, 0)) < stravaImportSettles:
			notHereYet = &HTTPError{StatusCode: http.StatusServiceUnavailable, Body: "no run for the deleted activity yet; looked for again"}
		}
	}
	return holders, notHereYet, nil
}

// stravaDeletionDue is how soon Strava's API Policy § 6.3 wants a deletion
// reflected, and so how long a refused read of it is worth asking again.
const stravaDeletionDue = 48 * time.Hour

// stravaTokenLife is how long Strava's access tokens last.
const stravaTokenLife = 6 * time.Hour

// stravaLastReadBefore is how long before stravaDeletionDue the last read is
// made. A read refused later than that, or within the minute before it, was
// the last.
const stravaLastReadBefore = 10 * time.Minute

// askAgainAboutStravaDeletion ends an attempt whose read was refused on a grant
// that still refreshes (decisions § 3433). The same access token would get the
// same answer, so the next attempt waits until that token has run out, when the
// sweep or the attempt itself has a new one. If the grant turns out to be dead
// by then, the deletion is handled as one with nobody to ask. A token that
// outlasts the 48 hours gets one read just before they are up.
func (w *Worker) askAgainAboutStravaDeletion(p *StravaEventPayload, accessTokenEnds *time.Time) error {
	wait := stravaTokenLife
	if accessTokenEnds != nil {
		wait = min(max(time.Until(*accessTokenEnds), time.Minute), stravaTokenLife)
	}
	untilLast := time.Until(time.Unix(p.EventTime, 0).Add(stravaDeletionDue - stravaLastReadBefore))
	if untilLast <= time.Minute {
		w.Log.Error("strava_event: deletion never confirmed, Strava refused every read; run kept", "activity_id", p.ObjectID)
		return nil
	}
	wait = min(wait, untilLast)
	w.Log.Warn("strava_event: deletion not confirmed, the read was refused; asked again with the next token",
		"activity_id", p.ObjectID, "wait", wait)
	return &RetryAfterError{
		Err:   &HTTPError{StatusCode: http.StatusServiceUnavailable, Body: "strava refused the read of a deleted activity; asked again with the next token"},
		After: wait,
	}
}

// removeRunsWithNobodyToAsk acts on a deletion no grant is left to confirm.
// The event is taken at its word only where a delete can mean nothing else.
func (w *Worker) removeRunsWithNobodyToAsk(ctx context.Context, holders []StravaLink, p *StravaEventPayload) error {
	var sure []StravaLink
	for _, link := range holders {
		if link.ReadAll {
			sure = append(sure, link)
		} else {
			w.Log.Warn("strava_event: deletion not confirmed, no grant to ask with; run kept",
				"activity_id", p.ObjectID, "user_id", link.UserID)
		}
	}
	return w.removeRunsDeletedOnStrava(ctx, sure, p)
}

func (w *Worker) removeRunsDeletedOnStrava(ctx context.Context, holders []StravaLink, p *StravaEventPayload) error {
	for _, link := range holders {
		outcome, err := w.Backend.RemoveRunDeletedOnStrava(ctx, link.UserID, p.ObjectID, p.EventTime, true)
		if err != nil {
			return fmt.Errorf("strava_event: remove deleted run: %w", err)
		}
		w.Log.Info("strava_event: activity deleted on Strava",
			"activity_id", p.ObjectID, "user_id", link.UserID, "link_live", link.Live, "outcome", outcome)
	}
	return nil
}

// StravaEdit is an activity as Strava has it now, for take_strava_edit.
type StravaEdit struct {
	Name         string
	ActivityType string // "" when it is no longer a run, walk or hike
	Sport        string
	StartedAt    string
	DistanceM    int
	DurationS    int
	ElevationM   *int
	AvgBPM       int
	TrackStored  bool
	TrackURL     string
	Bests        map[string]*int
}

func stravaEditOf(act *StravaActivity) StravaEdit {
	activityType, _ := classifyStravaActivity(stravaSport(act))
	edit := StravaEdit{
		Name:         act.Name,
		ActivityType: activityType,
		Sport:        act.Type,
		StartedAt:    act.StartDate,
		DistanceM:    int(math.Round(act.Distance)),
		DurationS:    act.MovingTime,
		AvgBPM:       int(math.Round(act.AverageHeartrate)),
	}
	if edit.DurationS == 0 {
		edit.DurationS = act.ElapsedTime
	}
	if act.TotalElevationGain != nil {
		climb := int(math.Round(*act.TotalElevationGain))
		edit.ElevationM = &climb
	}
	return edit
}

// takeStravaEdit brings a followed run in line with an edit made on Strava,
// field by field, leaving what the runner changed here. A crop replaces the
// track before the figures: storing it queues the matching and scoring every
// rewritten track gets, and the figures are what a repeated event is compared
// with, so an attempt that stops in between is done again and a finished one is
// not. Once the track is stored every failure is retried; a job that still runs
// out of attempts fails with the run named, which jobs-failed-alert raises, and
// the activity's next event finishes it.
func (w *Worker) takeStravaEdit(ctx context.Context, accessToken, userID string, run *StravaRunRef, act *StravaActivity) error {
	edit := stravaEditOf(act)
	outcome, err := w.Backend.TakeStravaEdit(ctx, userID, act.ID, edit)
	if err != nil {
		return fmt.Errorf("strava_event: take edit: %w", err)
	}
	if outcome != "track_changed" {
		return nil
	}
	hasTrack := run.TrackURL != nil && *run.TrackURL != ""
	var track []TrackPoint
	if StravaTrackExpected(act) {
		track, err = w.readStravaTrack(ctx, accessToken, act.ID, run.ID, userID, act.StartDate)
		if err != nil {
			if stravaRetryable(err) {
				return fmt.Errorf("strava_event: fetch changed track: %w", err)
			}
			w.Log.Warn("strava_event: changed track not read; run left as it is", "err", err, "run_id", run.ID)
			return nil
		}
	}
	if len(track) >= 2 {
		edit.TrackURL = stravaTrackPath(userID, run.ID)
		if err := w.Backend.UploadMatchedTrack(ctx, edit.TrackURL, track); err != nil {
			return fmt.Errorf("strava_event: store changed track: %w", err)
		}
		activityType := edit.ActivityType
		if activityType == "" {
			activityType = run.ActivityType
		}
		edit.Bests = importedEmbeddedBests(track, activityType)
	} else if hasTrack {
		// New figures over the old line would disagree with each other.
		w.Log.Warn("strava_event: Strava has no track for the changed activity; run left as it is", "run_id", run.ID)
		return nil
	}
	edit.TrackStored = true
	if _, err := w.Backend.TakeStravaEdit(ctx, userID, act.ID, edit); err != nil {
		if !stravaRetryable(err) {
			err = &HTTPError{StatusCode: http.StatusServiceUnavailable, Body: err.Error()}
		}
		return fmt.Errorf("strava_event: run %s has its new track and its old figures: %w", run.ID, err)
	}
	w.Log.Info("strava_event: run follows its change on Strava", "run_id", run.ID)
	return nil
}

func (c *SupabaseClient) FollowsStravaActivity(ctx context.Context, userID string, activityID int64) (bool, error) {
	var follows bool
	err := c.rpc(ctx, "follows_strava_activity", map[string]any{"p_user_id": userID, "p_activity_id": activityID}, &follows)
	return follows, err
}

func (c *SupabaseClient) TakeStravaEdit(ctx context.Context, userID string, activityID int64, edit StravaEdit) (string, error) {
	orNull := func(s string) any {
		if s == "" {
			return nil
		}
		return s
	}
	bests := map[string]int{}
	for column, secs := range edit.Bests {
		if secs != nil {
			bests[column] = *secs
		}
	}
	var outcome string
	err := c.rpc(ctx, "take_strava_edit", map[string]any{
		"p_user_id":       userID,
		"p_activity_id":   activityID,
		"p_name":          edit.Name,
		"p_activity_type": orNull(edit.ActivityType),
		"p_sport":         edit.Sport,
		"p_started_at":    edit.StartedAt,
		"p_distance_m":    edit.DistanceM,
		"p_duration_s":    edit.DurationS,
		"p_elevation_m":   edit.ElevationM,
		"p_avg_bpm":       edit.AvgBPM,
		"p_track_stored":  edit.TrackStored,
		"p_track_url":     orNull(edit.TrackURL),
		"p_bests":         bests,
	}, &outcome)
	return outcome, err
}

func (c *SupabaseClient) RemoveRunDeletedOnStrava(ctx context.Context, userID string, activityID, deletedAt int64, confirmed bool) (string, error) {
	var outcome string
	err := c.rpc(ctx, "remove_run_deleted_on_strava", map[string]any{
		"p_user_id":     userID,
		"p_activity_id": activityID,
		"p_deleted_at":  time.Unix(deletedAt, 0).UTC().Format(time.RFC3339),
		"p_confirmed":   confirmed,
	}, &outcome)
	return outcome, err
}

// ReportStravaDeletion leaves the deletion for the hourly sweep, which queues
// it as a new job an hour or more later.
func (c *SupabaseClient) ReportStravaDeletion(ctx context.Context, athleteID, activityID, eventTime int64) error {
	return c.rpc(ctx, "report_strava_deletion", map[string]any{
		"p_athlete_id": athleteID, "p_activity_id": activityID, "p_event_time": eventTime,
	}, nil)
}

func (c *SupabaseClient) StravaLinksOfAthlete(ctx context.Context, athleteID int64) ([]StravaLink, error) {
	q := url.Values{}
	q.Set("provider", "eq.strava")
	q.Set("external_id", "eq."+strconv.FormatInt(athleteID, 10))
	q.Set("select", "user_id,disconnected_at,scope")
	req, err := http.NewRequestWithContext(ctx, http.MethodGet,
		c.BaseURL+"/rest/v1/"+schema.TableIntegrations+"?"+q.Encode(), nil)
	if err != nil {
		return nil, err
	}
	body, err := c.do(ctx, req)
	if err != nil {
		return nil, err
	}
	var rows []struct {
		UserID         string  `json:"user_id"`
		DisconnectedAt *string `json:"disconnected_at"`
		Scope          *string `json:"scope"`
	}
	if err := json.Unmarshal(body, &rows); err != nil {
		return nil, err
	}
	links := make([]StravaLink, 0, len(rows))
	for _, row := range rows {
		link := StravaLink{UserID: row.UserID, Live: row.DisconnectedAt == nil}
		if row.Scope != nil {
			for _, scope := range strings.FieldsFunc(*row.Scope, func(r rune) bool { return r == ',' || r == ' ' }) {
				link.ReadAll = link.ReadAll || scope == "activity:read_all"
			}
		}
		links = append(links, link)
	}
	return links, nil
}

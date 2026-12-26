package internal

import (
	"context"
	"fmt"
	"math"
	"net/http"
	"time"
)

// What an activity's later life on Strava does to the run imported from it
// (decisions § 3412). The database decides which runs and which fields may
// follow Strava; this file only asks Strava and stores a changed track.

// stravaImportSettles is how long after a deletion the import of the same
// activity can still be on its way: the Edge Function holds its job for ten
// minutes, and the two events can arrive in either order.
const stravaImportSettles = 15 * time.Minute

// askAboutStravaDeletion is whether a run here came from the deleted activity,
// so that Strava has to be asked. Nothing found soon after the event is looked
// for again: an import that read the activity before it went may not have
// saved its run yet.
func (w *Worker) askAboutStravaDeletion(ctx context.Context, userID string, p *StravaEventPayload) (bool, error) {
	outcome, err := w.Backend.RemoveRunDeletedOnStrava(ctx, userID, p.ObjectID, p.EventTime, false)
	if err != nil {
		return false, fmt.Errorf("strava_event: deletion lookup: %w", err)
	}
	if outcome == "not_followed" && time.Since(time.Unix(p.EventTime, 0)) < stravaImportSettles {
		return false, &HTTPError{StatusCode: http.StatusServiceUnavailable, Body: "no run for the deleted activity yet; looked for again"}
	}
	return outcome == "ask_strava", nil
}

// removeRunDeletedOnStrava acts on an activity Strava would not give us. Only
// "not found" says it was deleted: a refused token says nothing about it.
func (w *Worker) removeRunDeletedOnStrava(ctx context.Context, userID string, p *StravaEventPayload, gone bool) error {
	if !gone {
		w.Log.Warn("strava_event: deletion not confirmed, the grant was refused; run kept", "activity_id", p.ObjectID)
		return nil
	}
	outcome, err := w.Backend.RemoveRunDeletedOnStrava(ctx, userID, p.ObjectID, p.EventTime, true)
	if err != nil {
		return fmt.Errorf("strava_event: remove deleted run: %w", err)
	}
	w.Log.Info("strava_event: activity deleted on Strava", "activity_id", p.ObjectID, "user_id", userID, "outcome", outcome)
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

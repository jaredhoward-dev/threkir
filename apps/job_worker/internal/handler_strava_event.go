package internal

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"net/http"
	"net/url"
	"strings"
	"time"
)

// handleStravaEvent ingests a single Strava webhook event that was
// enqueued by `internal/stravahook/server.go`. Mirrors the
// `apps/backend/supabase/functions/strava-webhook` Edge Function it
// replaces — the runs row, dedupe key, and metadata keys are
// byte-identical so dashboard reads across the EF and Go paths see
// one consistent shape.
//
// Error semantics:
//
//   - Athlete deauthorization (`athlete` / `update`, `authorized:
//     "false"`) → drop the Vault tokens and stamp the integration
//     disconnected (handleStravaDeauthorization).
//   - Any activity `update` for a run held here that others can see →
//     read the activity again and narrow the run when its audience on
//     Strava is narrower than the one last seen (AudienceAfterStravaUpdate),
//     never widen it. `updates.private` is not required: Strava sends it
//     only for a move to or from Only You. For a run the link imported,
//     the name, type and figures are then compared with what Strava last
//     said (takeStravaEdit, decisions § 3412).
//   - An activity `delete` for such a run → once Strava answers that the
//     activity is gone, the run goes to Recently deleted
//     (handler_strava_edits.go). A link that has ended counts here too
//     (decisions § 3425). A read refused with 401 or 403 answers neither
//     way, so it is asked again with each new access token until the event
//     is 48 hours old (decisions § 3433).
//   - Any other aspect → finish_job(done).
//   - Integration row missing (user disconnected since the webhook
//     fired) → finish_job(done). Strava would retry forever on
//     non-200; we'd rather drop the event than have it bounce.
//   - Activity already imported → finish_job(done), unless an earlier
//     attempt left the run owed its track, which is then fetched.
//   - The near-duplicate read fails → defer + retry; nothing is saved.
//   - Strava 429 / 5xx on the activity fetch → defer + retry, and the
//     `webhook_events` dedupe row is rolled back.
//   - Activity is a Ride / sport we don't surface → finish_job(done).
//   - Token-refresh failures + ingest failures bubble through the
//     classifier; 5xx defers, 4xx + parse errors fail permanent.
//   - Every deferral waits stravaRetryDelay, growing with the attempt: the
//     receiver has already answered Strava 200, so this job is the only
//     copy of the event and has to outlast an outage or a spent daily
//     limit (decisions § 3171).
//
// Running a job twice is safe because of what the handler reads, not because
// of the `webhook_events` row, which it never looks at: a create finds the
// run already here (and the per-user unique index on external_id refuses a
// second insert), an update is compared with the audience last recorded and
// never widens, and a deauthorization leaves a newer grant alone.
func (w *Worker) handleStravaEvent(ctx context.Context, job *Job) error {
	var p StravaEventPayload
	if err := json.Unmarshal(job.Payload, &p); err != nil {
		return fmt.Errorf("strava_event: bad payload: %w", err)
	}
	remembered := p.ImportedRunID
	err := w.processStravaEvent(ctx, &p, job.Attempts <= 1)
	if err == nil || !stravaRetryable(err) {
		return err
	}
	if p.ImportedRunID != remembered {
		w.rememberStravaRun(ctx, job, p.ImportedRunID)
	}
	var paced *RetryAfterError
	if errors.As(err, &paced) {
		if job.Attempts < StravaEventMaxAttempts {
			return err
		}
		// Outages can use up the attempts while the deletion is still worth
		// asking about; a new job carries on with the same event time.
		if reportErr := w.Backend.ReportStravaDeletion(ctx, p.OwnerID, p.ObjectID, p.EventTime); reportErr != nil {
			return fmt.Errorf("strava_event: deletion not handed on: %w", reportErr)
		}
		w.Log.Warn("strava_event: attempts used up; deletion left for the hourly sweep", "activity_id", p.ObjectID)
		return nil
	}
	throttled := false
	var hErr *HTTPError
	if errors.As(err, &hErr) {
		throttled = hErr.StatusCode == http.StatusTooManyRequests
	} else if !isTransient(err) {
		err = &HTTPError{StatusCode: http.StatusServiceUnavailable, Body: err.Error()}
	}
	return &RetryAfterError{Err: err, After: stravaRetryDelay(int(job.Attempts), throttled)}
}

// StravaEventMaxAttempts is stamped on the job by both receivers
// (SupabaseClient.EnqueueStravaEvent and STRAVA_EVENT_MAX_ATTEMPTS in the
// Edge Function's strava-webhook/event.ts): one more than the waits below.
const StravaEventMaxAttempts = 12

// stravaRetryDelays is the wait after each failed attempt, 31 h 51 min in
// all. Strava's daily read limit resets at midnight UTC, so a job that spans
// more than 24 hours always gets an attempt on the other side of a reset.
var stravaRetryDelays = [StravaEventMaxAttempts - 1]time.Duration{
	time.Minute, 5 * time.Minute, 15 * time.Minute, 30 * time.Minute,
	time.Hour, 2 * time.Hour, 4 * time.Hour,
	6 * time.Hour, 6 * time.Hour, 6 * time.Hour, 6 * time.Hour,
}

// stravaRetryDelay is the wait before the attempt after `attempt` (counted
// from 1). A throttled request cannot succeed before the window ends.
func stravaRetryDelay(attempt int, throttled bool) time.Duration {
	delay := stravaRetryDelays[min(max(attempt, 1), len(stravaRetryDelays))-1]
	if throttled {
		return max(delay, StravaReadLimitWindow)
	}
	return delay
}

// stravaRetryable is isTransient plus every request that got no answer at
// all: isTransient knows those only by a list of messages.
func stravaRetryable(err error) bool {
	var noAnswer *url.Error
	var cutAnswer *cutAnswerError
	return isTransient(err) || errors.As(err, &noAnswer) || errors.As(err, &cutAnswer)
}

// rememberStravaRun writes the run onto the job, so a later attempt that no
// longer finds it knows the runner deleted it. The attempt's own clock may be
// what ran out, so the write does not use it.
func (w *Worker) rememberStravaRun(ctx context.Context, job *Job, runID string) {
	ctx, cancel := context.WithTimeout(context.WithoutCancel(ctx), 10*time.Second)
	defer cancel()
	payload := map[string]any{}
	dec := json.NewDecoder(bytes.NewReader(job.Payload))
	dec.UseNumber()
	err := dec.Decode(&payload)
	if err == nil {
		payload["imported_run_id"] = runID
		var raw []byte
		if raw, err = json.Marshal(payload); err == nil {
			err = w.Backend.SetJobPayload(ctx, job.ID, raw)
		}
	}
	if err != nil {
		w.Log.Warn("strava_event: run not recorded on the job", "err", err, "run_id", runID)
	}
}

// errStravaNotConfigured is retryable: the setting can be fixed while the job
// waits, and Strava has already been told the event is ours.
func (w *Worker) errStravaNotConfigured() error {
	w.Log.Error("strava_event: STRAVA_CLIENT_ID or STRAVA_CLIENT_SECRET is not set; the event waits for them")
	return &HTTPError{StatusCode: http.StatusServiceUnavailable, Body: "Strava client not configured (STRAVA_CLIENT_ID / STRAVA_CLIENT_SECRET)"}
}

// processStravaEvent sets p.ImportedRunID once a create has a run here.
// firstAttempt says no earlier attempt has seen this event's grant refused.
func (w *Worker) processStravaEvent(ctx context.Context, p *StravaEventPayload, firstAttempt bool) error {
	if p.IsAthleteDeauthorization() {
		return w.handleStravaDeauthorization(ctx, *p)
	}
	updated, deleted := p.IsActivityUpdate(), p.IsActivityDelete()
	if p.ObjectType != "activity" || (p.AspectType != "create" && !updated && !deleted) {
		// Strava ack'd 200 already at the webhook endpoint for these;
		// the job exists only because we enqueued before filtering.
		// Drop cleanly.
		w.Log.Info("strava_event: skip aspect", "aspect", p.AspectType)
		return nil
	}
	if p.ObjectID <= 0 || p.OwnerID <= 0 {
		return fmt.Errorf("strava_event: invalid object_id=%d owner_id=%d", p.ObjectID, p.OwnerID)
	}
	if w.Strava == nil {
		return w.errStravaNotConfigured()
	}

	userID, err := w.Backend.FindIntegrationUserByAthlete(ctx, "strava", p.OwnerID)
	if err != nil {
		return fmt.Errorf("strava_event: integration lookup: %w", err)
	}
	if userID == "" && !deleted {
		w.Log.Info("strava_event: no integration for athlete; dropping", "owner_id", p.OwnerID)
		return nil
	}

	var existing *StravaRunRef
	var holders []StravaLink
	var notHereYet error
	if deleted {
		holders, notHereYet, err = w.askAboutStravaDeletion(ctx, p)
		if err != nil {
			return err
		}
		if len(holders) == 0 {
			return notHereYet
		}
		if userID == "" {
			return w.removeRunsWithNobodyToAsk(ctx, holders, p)
		}
	} else if existing, err = w.Backend.FindStravaRun(ctx, userID, p.ObjectID); err != nil {
		return fmt.Errorf("strava_event: dedupe check: %w", err)
	}
	if updated && existing == nil {
		return nil
	}
	// A failed check is returned once the audience is settled, so it never
	// leaves a run open that Strava has made private.
	followed := false
	var followedErr error
	if updated {
		if followed, followedErr = w.Backend.FollowsStravaActivity(ctx, userID, p.ObjectID); followedErr != nil {
			followedErr = fmt.Errorf("strava_event: followed check: %w", followedErr)
		}
	}
	if !updated && existing == nil && p.ImportedRunID != "" {
		w.Log.Info("strava_event: run deleted since an earlier attempt; not imported again",
			"activity_id", p.ObjectID, "run_id", p.ImportedRunID)
		return nil
	}
	if !updated && existing != nil {
		p.ImportedRunID = existing.ID
	}
	if updated && !followed && !existing.IsPublic && !existing.FollowersOnly {
		// Nothing here to narrow, so no Strava request is spent on it. The
		// update goes unread, so the audience recorded for the run is dropped
		// rather than trusted later.
		return errors.Join(w.forgetStravaAudience(ctx, userID, p.ObjectID, existing), followedErr)
	}
	// A run an earlier attempt inserted without its track is finished below.
	if !updated && existing != nil && !existing.OwedTrack() {
		w.Log.Info("strava_event: already imported (backfill won the race)", "activity_id", p.ObjectID)
		return nil
	}

	tokens, err := w.Backend.GetIntegrationTokens(ctx, userID, "strava")
	if err != nil {
		return fmt.Errorf("strava_event: token fetch: %w", err)
	}
	if tokens == nil || tokens.AccessToken == "" {
		// User disconnected Strava but the integration row outlived
		// the disconnect, or Vault returned nothing. Either way we
		// can't act on this event — ack as done so Strava stops
		// retrying.
		if deleted {
			return errors.Join(w.removeRunsWithNobodyToAsk(ctx, holders, p), notHereYet)
		}
		w.Log.Info("strava_event: no access token in vault; dropping", "user_id", userID)
		return nil
	}

	accessToken := tokens.AccessToken
	accessTokenEnds := tokens.TokenExpiry
	// Proactive refresh: if the token expires within 5 minutes of now,
	// rotate it before the activity fetch. Webhooks can fire hours
	// after the user last touched the app, so the "live" access token
	// at handler time is frequently stale.
	var refreshFailedForNow error
	if tokens.TokenExpiry != nil && time.Now().Add(5*time.Minute).After(*tokens.TokenExpiry) {
		fresh, refreshErr := w.Strava.Refresh(ctx, tokens.RefreshToken)
		if refreshErr == nil && fresh != nil && fresh.AccessToken != "" {
			accessToken = fresh.AccessToken
			expiry := time.Unix(fresh.ExpiresAt, 0).UTC()
			accessTokenEnds = &expiry
			// Compare-and-set, as every refresh: it never replaces a newer pair,
			// and it takes back an end the sweep wrote when it lost this race
			// (decisions § 3366).
			if _, setErr := w.Backend.SetIntegrationTokensCAS(ctx, userID, "strava", tokens.RefreshToken,
				fresh.AccessToken, fresh.RefreshToken, expiry); setErr != nil {
				w.Log.Warn("strava_event: token persist after refresh failed",
					"err", setErr, "user_id", userID)
			}
		} else {
			// The old token may still have a few minutes left, so the read
			// goes ahead with it. A dead grant makes a refused read permanent:
			// the user must re-connect. Anything else is remembered, because
			// a read refused after it says nothing about the activity.
			refreshFailedForNow = stravaRefreshFailureForNow(refreshErr)
			if refreshFailedForNow == nil {
				newer, readErr := w.stravaTokenStoredSince(ctx, userID, tokens.RefreshToken, firstAttempt)
				refreshFailedForNow = readErr
				if newer != "" {
					accessToken, accessTokenEnds = newer, nil
				} else if deleted && readErr == nil {
					return errors.Join(w.removeRunsWithNobodyToAsk(ctx, holders, p), notHereYet)
				}
			}
			w.Log.Warn("strava_event: proactive refresh failed; trying with old token",
				"err", refreshErr, "user_id", userID, "grant_dead", refreshFailedForNow == nil)
		}
	}

	if existing != nil && !updated {
		if refreshFailedForNow != nil && !time.Now().Before(*tokens.TokenExpiry) {
			// An expired token's refusal would be taken as the track's own.
			return refreshFailedForNow
		}
		return w.storeStravaTrack(ctx, accessToken, p.ObjectID, existing.ID, userID, existing.ActivityType, existing.StartedAt)
	}

	result, err := w.Strava.FetchActivity(ctx, accessToken, p.ObjectID)
	if err != nil {
		return fmt.Errorf("strava_event: fetch activity: %w", err)
	}
	switch result.Status {
	case StravaFetchRateLimited, StravaFetchTransient:
		// Transient covers Strava 5xx + network-layer failures —
		// audit/strava H5. Pre-fix every non-2xx-non-429/503
		// silently dropped the user's activity on a Strava outage.
		eventID := stravaEventID(*p)
		if delErr := w.Backend.DeleteWebhookEvent(ctx, "strava", eventID); delErr != nil {
			w.Log.Warn("strava_event: failed to roll back dedupe row before retry",
				"err", delErr, "event_id", eventID)
		}
		if result.Status == StravaFetchTransient {
			return &HTTPError{StatusCode: 503, Body: "strava transient (5xx/network)"}
		}
		return &HTTPError{StatusCode: http.StatusTooManyRequests, Body: "strava rate-limited"}
	case StravaFetchNotFound:
		if refreshFailedForNow != nil {
			// The refusal may be the expired token's, not the activity's:
			// acknowledging it would leave an updated run open to more people
			// than on Strava, or lose a new activity. The recorded audience
			// stays, since the retry is still to read this update.
			eventID := stravaEventID(*p)
			if delErr := w.Backend.DeleteWebhookEvent(ctx, "strava", eventID); delErr != nil {
				w.Log.Warn("strava_event: failed to roll back dedupe row before retry",
					"err", delErr, "event_id", eventID)
			}
			return refreshFailedForNow
		}
		if deleted {
			if !result.Gone {
				return w.askAgainAboutStravaDeletion(p, accessTokenEnds)
			}
			return errors.Join(w.removeRunsDeletedOnStrava(ctx, holders, p), notHereYet)
		}
		if updated {
			w.Log.Warn("strava_event: updated activity unreadable; run left as it is",
				"activity_id", p.ObjectID, "run_id", existing.ID)
			return w.forgetStravaAudience(ctx, userID, p.ObjectID, existing)
		}
		w.Log.Info("strava_event: activity vanished or fetch unauthorised; dropping",
			"activity_id", p.ObjectID)
		return nil
	}
	act := result.Activity
	if act == nil {
		return errors.New("strava_event: fetch ok but activity nil")
	}

	if deleted {
		// Strava sends a delete for an activity its owner only hid from us
		// (https://developers.strava.com/docs/webhooks/), and anyone holding the
		// callback's secret could send one. The activity is still there.
		w.Log.Info("strava_event: activity still on Strava; run kept", "activity_id", p.ObjectID)
		if existing, err = w.Backend.FindStravaRun(ctx, userID, p.ObjectID); err != nil {
			return fmt.Errorf("strava_event: read run: %w", err)
		}
		if existing == nil {
			return nil
		}
		return w.narrowRunToStrava(ctx, userID, existing, act)
	}
	if updated {
		if err := errors.Join(w.narrowRunToStrava(ctx, userID, existing, act), followedErr); err != nil || !followed {
			return err
		}
		return w.takeStravaEdit(ctx, accessToken, userID, existing, act)
	}

	activityType, leftOut := classifyStravaActivity(stravaSport(act))
	if activityType == "" {
		w.Log.Info("strava_event: dropping non-runnable activity",
			"activity_id", p.ObjectID, "kind", leftOut)
		return nil
	}

	// Cross-provider near-duplicate guard. The strava_id dedupe above only
	// catches a re-import of THIS Strava activity; a dual-connected runner
	// (Garmin watch auto-uploading to Strava, then the same run pulled from a
	// Garmin bulk-export ZIP or Apple HealthKit) lands the effort under a
	// different source with no shared provider id. Pull the runs starting
	// within the tolerance window across all sources and skip if this effort
	// already exists under any of them. The two must also have been under way at
	// the same moment, so the next repeat of a track session is not taken for
	// the one before it (decisions § 3315, § 3463). A read that failed cannot say the
	// effort is new, and nothing takes a second copy away later, so the event
	// waits and is read again (decisions § 3212).
	// The database announces a record or badge on an imported run only when this
	// row says Strava told us of it (decisions § 3690), and a wait above took it
	// back.
	if _, noticeErr := w.Backend.InsertWebhookEvent(ctx, "strava", stravaEventID(*p)); noticeErr != nil {
		w.Log.Warn("strava_event: Strava's notice not recorded; the run is saved without news",
			"err", noticeErr, "activity_id", p.ObjectID)
	}
	info, err := w.saveStravaRunOnce(ctx, userID, act)
	if err != nil {
		// A concurrent backfill (strava-import EF) can insert the same
		// activity between our dedupe check and this insert, colliding on the
		// per-user external_id unique index (23505 → PostgREST 409). That's a
		// benign duplicate — the activity is imported, just by the other
		// writer — so ack done rather than flip the job to permanent-failed.
		var hErr *HTTPError
		if errors.As(err, &hErr) && hErr.StatusCode == 409 && strings.Contains(hErr.Body, "23505") {
			w.Log.Info("strava_event: insert raced a concurrent import (23505); treating as already imported",
				"activity_id", p.ObjectID, "user_id", userID)
			return nil
		}
		if hErr != nil && hErr.StatusCode == http.StatusNotFound {
			// insert_strava_run is not there: a worker released ahead of the
			// migration. The activity waits for it rather than being lost.
			err = &HTTPError{StatusCode: http.StatusServiceUnavailable, Body: hErr.Body}
		}
		if errors.Is(err, ErrStravaRunNotKept) {
			w.Log.Info("strava_event: the database keeps no run for this activity; not imported",
				"activity_id", p.ObjectID, "user_id", userID)
			return nil
		}
		return fmt.Errorf("strava_event: insert run: %w", err)
	}
	if info == nil {
		return nil
	}
	p.ImportedRunID = info.ID

	w.Log.Info("strava_event: ingested",
		"activity_id", p.ObjectID, "user_id", userID, "run_id", info.ID)
	if act.Gear != nil && act.Gear.ID != "" {
		if err := w.Backend.LinkStravaGear(ctx, info.ID, act.Gear); err != nil {
			w.Log.Warn("strava_event: shoe not linked", "err", err, "run_id", info.ID)
		}
	}
	if !StravaTrackExpected(act) {
		return nil
	}
	return w.storeStravaTrack(ctx, accessToken, p.ObjectID, info.ID, info.UserID, activityType, act.StartDate)
}

// stravaInsertAttempts bounds how often one event compares itself with runs
// that arrived while it was deciding. Each round takes a new one, so more than
// a few means something is wrong, and the event waits instead.
const stravaInsertAttempts = 5

// saveStravaRunOnce saves the activity unless the runner holds the same effort,
// nil when they do. The database refuses the insert if a run this has not
// compared turned up since the read, whoever saved it, and the read is made
// again (decisions § 3439). The same refusal names the runs in Recently deleted
// near it, and the activity is not saved while one of those is the same effort
// (decisions § 3484).
func (w *Worker) saveStravaRunOnce(ctx context.Context, userID string, act *StravaActivity) (*IngestedRunInfo, error) {
	started, startErr := time.Parse(time.RFC3339, act.StartDate)
	effort := TimedEffort{
		RunIdentity: RunIdentity{StartedAtMs: started.UnixMilli(), DistanceM: act.Distance},
		DurationS:   storedStravaDurationS(act),
	}
	var notThisRun []string
	for attempt := 0; attempt < stravaInsertAttempts; attempt++ {
		var near HeldRuns
		if startErr == nil {
			var err error
			near, err = w.Backend.FetchRunsNear(ctx, userID, effort.StartedAtMs, CrossProviderStartToleranceS)
			if err != nil {
				return nil, stravaNearDuplicateUnread(err)
			}
		}
		if IsStoredCopy(effort, near.FromElsewhere) {
			w.Log.Info("strava_event: skip — same effort already present under another source",
				"activity_id", act.ID, "user_id", userID)
			return nil, nil
		}
		if IsOtherStravaUpload(effort, near.FromStrava) {
			w.Log.Info("strava_event: skip — same run already here from Strava",
				"activity_id", act.ID, "user_id", userID)
			return nil, nil
		}
		info, err := w.Backend.InsertStravaRun(ctx, userID, act, append(near.IDs, notThisRun...))
		if !errors.Is(err, ErrStravaRunAppeared) {
			return info, err
		}
		var appeared *StravaRunAppearedError
		if errors.As(err, &appeared) {
			for _, deleted := range appeared.Deleted {
				if IsDeletedRun(effort, deleted.Effort) {
					w.Log.Info("strava_event: skip — same effort is in Recently deleted", "activity_id", act.ID)
					return nil, nil
				}
				notThisRun = append(notThisRun, deleted.ID)
			}
		}
	}
	return nil, &HTTPError{StatusCode: http.StatusServiceUnavailable, Body: "runs near the activity kept arriving"}
}

// stravaNearDuplicateUnread is always retryable: Strava has been answered, so
// a job that ended here for good would lose the activity.
func stravaNearDuplicateUnread(err error) error {
	if !stravaRetryable(err) {
		err = &HTTPError{StatusCode: http.StatusServiceUnavailable, Body: err.Error()}
	}
	return fmt.Errorf("strava_event: near-duplicate check: %w", err)
}

// stravaRefreshFailureForNow is nil when a failed token refresh means the
// grant is dead (Strava refused the refresh token itself, as the refresh sweep
// reads it), and otherwise the transient error a job returns to be
// retried. The upstream body is left out of the error, which is stored on the
// job.
func stravaRefreshFailureForNow(refreshErr error) error {
	status := http.StatusServiceUnavailable
	var hErr *HTTPError
	if errors.As(refreshErr, &hErr) {
		if readStravaRefreshRefusal(hErr).GrantRefused {
			return nil
		}
		if isRetryableUpstreamStatus(hErr.StatusCode) {
			status = hErr.StatusCode
		}
	}
	return &HTTPError{StatusCode: status, Body: "strava token refresh failed for now; activity read refused"}
}

// stravaTokenStoredSince is the access token of a pair stored since
// refusedRefresh was read, or "" when the link holds nothing newer. Of two
// refreshes sending one token, Strava may refuse the second by name because the
// first replaced it, and the grant is alive (decisions § 3380). The error is
// the transient one a job returns: an unread pair says nothing about the grant,
// nor does a first attempt that still finds the refused token, since the
// refusal can arrive before the other refresh has stored its pair. The next
// attempt is a minute later, long after that store.
func (w *Worker) stravaTokenStoredSince(ctx context.Context, userID, refusedRefresh string, firstAttempt bool) (string, error) {
	stored, err := w.Backend.GetIntegrationTokens(ctx, userID, "strava")
	if err != nil {
		w.Log.Warn("strava_event: stored tokens not read after a refused refresh", "err", err, "user_id", userID)
		return "", &HTTPError{StatusCode: http.StatusServiceUnavailable, Body: "strava tokens unread after a refused refresh"}
	}
	if stored == nil || stored.RefreshToken == "" {
		return "", nil
	}
	if stored.RefreshToken == refusedRefresh {
		if firstAttempt {
			return "", &HTTPError{StatusCode: http.StatusServiceUnavailable, Body: "strava refused the refresh token; asked again in case another refresh replaced it"}
		}
		return "", nil
	}
	return stored.AccessToken, nil
}

// ErrStravaRunNotKept is an insert the database took and kept no row for: the
// runner has the run in Recently deleted, or the activity is held (decisions
// § 3224). Trying again would answer the same.
var ErrStravaRunNotKept = errors.New("strava run insert: no row returned")

// ErrStravaRunAppeared is an insert refused because a run its caller had not
// compared starts near it. Nothing was saved.
var ErrStravaRunAppeared = errors.New("strava run insert: another run appeared near this one")

// StravaRunAppearedError is an ErrStravaRunAppeared with the runs it named that
// are in Recently deleted, which FetchRunsNear does not read.
type StravaRunAppearedError struct {
	Deleted []DeletedRunNear
}

// DeletedRunNear is a run in Recently deleted that starts near a new activity.
type DeletedRunNear struct {
	ID     string
	Effort TimedEffort
}

func (e *StravaRunAppearedError) Error() string { return ErrStravaRunAppeared.Error() }

func (e *StravaRunAppearedError) Unwrap() error { return ErrStravaRunAppeared }

// narrowRunToStrava applies AudienceAfterStravaUpdate to a run and records
// the Strava audience it saw. The write lands only on the row as it was read:
// the read can be many seconds old by the time Strava has answered, and an
// audience computed from it would widen a run the runner made more private
// here in between. A run that changed is read again; a narrowing computed
// from the fresh row cannot widen.
func (w *Worker) narrowRunToStrava(ctx context.Context, userID string, run *StravaRunRef, act *StravaActivity) error {
	for attempt := 0; attempt < stravaNarrowAttempts; attempt++ {
		if attempt > 0 {
			var err error
			if run, err = w.Backend.FindStravaRun(ctx, userID, act.ID); err != nil {
				return fmt.Errorf("strava_event: re-read run: %w", err)
			}
			if run == nil {
				return nil
			}
		}
		lastSeen := run.StravaAudience()
		isPublic, followersOnly, seen := AudienceAfterStravaUpdate(run.IsPublic, run.FollowersOnly, lastSeen, act)
		narrowed := isPublic != run.IsPublic || followersOnly != run.FollowersOnly
		if !narrowed && seen == lastSeen {
			return nil
		}
		written, err := w.Backend.SetRunAudience(ctx, run, isPublic, followersOnly, seen)
		if err != nil {
			return fmt.Errorf("strava_event: narrow audience: %w", err)
		}
		if written {
			if narrowed {
				w.Log.Info("strava_event: run narrowed to its Strava audience", "run_id", run.ID)
			}
			return nil
		}
	}
	return &HTTPError{StatusCode: 503, Body: "run kept changing while its audience was narrowed"}
}

// forgetStravaAudience drops the Strava audience recorded for a run after an
// update that was not read, so the next update that is read caps the run
// outright instead of comparing against an audience that may be out of date.
func (w *Worker) forgetStravaAudience(ctx context.Context, userID string, activityID int64, run *StravaRunRef) error {
	for attempt := 0; attempt < stravaNarrowAttempts; attempt++ {
		if attempt > 0 {
			var err error
			if run, err = w.Backend.FindStravaRun(ctx, userID, activityID); err != nil {
				return fmt.Errorf("strava_event: re-read run: %w", err)
			}
			if run == nil {
				return nil
			}
		}
		if run.StravaAudience() == "" {
			return nil
		}
		written, err := w.Backend.SetRunAudience(ctx, run, run.IsPublic, run.FollowersOnly, "")
		if err != nil {
			return fmt.Errorf("strava_event: forget Strava audience: %w", err)
		}
		if written {
			return nil
		}
	}
	return &HTTPError{StatusCode: 503, Body: "run kept changing while its Strava audience was dropped"}
}

const stravaNarrowAttempts = 3

// StravaReadLimitWindow is the longer of the two windows Strava's read limit
// is counted in below a day: a throttled request cannot succeed before the
// current one ends (https://developers.strava.com/docs/rate-limits/).
const StravaReadLimitWindow = 15 * time.Minute

// storeStravaTrack asks Strava for an imported run's track, stores it and
// settles the run. The run is already inserted and marked as owed its track,
// so a throttle or an outage returns an error: the job is retried, finds the
// run and comes back here. A permanent failure is logged and leaves the mark,
// which the runner's next sync reads (strava_tracks_owed, decisions § 3018).
func (w *Worker) storeStravaTrack(ctx context.Context, accessToken string, activityID int64, runID, userID, activityType, startedAt string) error {
	fail := func(step string, err error) error {
		if stravaRetryable(err) {
			return fmt.Errorf("strava_event: %s: %w", step, err)
		}
		w.Log.Warn("strava_event: track still owed", "step", step, "err", err, "run_id", runID)
		return nil
	}
	track, err := w.readStravaTrack(ctx, accessToken, activityID, runID, userID, startedAt)
	if err != nil {
		return fail("fetch streams", err)
	}
	if len(track) < 2 {
		if err := w.Backend.SettleStravaTrack(ctx, runID, "", nil); err != nil {
			return fail("settle", err)
		}
		return nil
	}
	path := stravaTrackPath(userID, runID)
	if err := w.Backend.UploadMatchedTrack(ctx, path, track); err != nil {
		return fail("upload track", err)
	}
	if err := w.Backend.SettleStravaTrack(ctx, runID, path, importedEmbeddedBests(track, activityType)); err != nil {
		return fail("settle", err)
	}
	return nil
}

func stravaTrackPath(userID, runID string) string {
	return fmt.Sprintf("%s/%s.json.gz", userID, runID)
}

// readStravaTrack is an activity's track as Strava has it now, with heart rate
// only for a runner who has consented to it.
func (w *Worker) readStravaTrack(ctx context.Context, accessToken string, activityID int64, runID, userID, startedAt string) ([]TrackPoint, error) {
	streams, err := w.Strava.FetchStreams(ctx, accessToken, activityID)
	if err != nil {
		return nil, err
	}
	// Per-point heart rate is kept only with health-data consent (decisions
	// § 2514); the database never sees inside the track blob, so the stream is
	// dropped here. Fail-closed on a lookup error.
	consented, cErr := w.Backend.HealthDataConsented(ctx, userID)
	if cErr != nil {
		w.Log.Warn("strava_event: consent lookup failed; heart rate dropped", "err", cErr, "run_id", runID)
	}
	if cErr != nil || !consented {
		delete(streams, "heartrate")
	}
	return BuildTrackFromStreams(streams, startedAt), nil
}

// handleStravaDeauthorization acts on the athlete revoking our access from
// their Strava settings, which Strava API terms require: the tokens are
// already dead at Strava's end, so the grant is forgotten locally the way a
// user-initiated Disconnect forgets it. The database compares each link with
// the event and cuts it under one lock, so a grant the runner has made since is
// left alone (decisions § 3171, § 3183). Too close to call, Strava is asked by
// refreshing, which a revoked grant cannot do.
func (w *Worker) handleStravaDeauthorization(ctx context.Context, p StravaEventPayload) error {
	if p.OwnerID <= 0 {
		return fmt.Errorf("strava_event: deauthorization without owner_id")
	}
	links, err := w.Backend.DisconnectDeauthorizedAthlete(ctx, "strava", p.OwnerID, p.EventTime, nil)
	if err != nil {
		return fmt.Errorf("strava_event: deauthorization: %w", err)
	}
	for _, link := range links {
		if link.Outcome == "undecided" {
			if link.Outcome, err = w.settleDeauthorizedLink(ctx, p, link); err != nil {
				return err
			}
		}
		w.Log.Info("strava_event: athlete deauthorized", "user_id", link.UserID, "outcome", link.Outcome)
	}
	return nil
}

// settleDeauthorizedLink asks Strava whether an undecided link's grant still
// stands, and has the link cut if it does not. The database refuses that when
// tokens were stored while Strava was answering; the job then waits and the
// link is judged afresh.
func (w *Worker) settleDeauthorizedLink(ctx context.Context, p StravaEventPayload, link DeauthorizedLink) (string, error) {
	tokens, err := w.Backend.GetIntegrationTokens(ctx, link.UserID, "strava")
	if err != nil {
		return "", fmt.Errorf("strava_event: deauthorization token read: %w", err)
	}
	if tokens != nil {
		if w.Strava == nil {
			return "", w.errStravaNotConfigured()
		}
		fresh, err := w.Strava.Refresh(ctx, tokens.RefreshToken)
		if err == nil {
			if _, setErr := w.Backend.SetIntegrationTokensCAS(ctx, link.UserID, "strava", tokens.RefreshToken,
				fresh.AccessToken, fresh.RefreshToken, time.Unix(fresh.ExpiresAt, 0).UTC()); setErr != nil {
				w.Log.Warn("strava_event: token persist after refresh failed", "err", setErr, "user_id", link.UserID)
			}
			return "kept", nil
		}
		if forNow := stravaRefreshFailureForNow(err); forNow != nil {
			return "", forNow
		}
	}
	links, err := w.Backend.DisconnectDeauthorizedAthlete(ctx, "strava", p.OwnerID, p.EventTime, &link)
	if err != nil {
		return "", fmt.Errorf("strava_event: deauthorization: %w", err)
	}
	for _, now := range links {
		if now.UserID != link.UserID {
			continue
		}
		if now.Outcome == "undecided" {
			return "", &HTTPError{StatusCode: http.StatusServiceUnavailable, Body: "strava link changed during the deauthorization"}
		}
		return now.Outcome, nil
	}
	return "already disconnected", nil
}

// stravaEventID reconstructs the dedupe key the webhook endpoint
// computed when it inserted the `webhook_events` row. Kept in this
// file so the rollback path doesn't need to round-trip the key
// through the job payload.
func stravaEventID(p StravaEventPayload) string {
	return fmt.Sprintf("%d:%d:%s:%d", p.OwnerID, p.ObjectID, p.AspectType, p.EventTime)
}

// BuildTrackFromStreams walks Strava's per-stream JSON arrays into a
// TrackPoint slice the run's Storage upload can consume. Mirrors the
// EF helper of the same name (apps/backend/supabase/functions/
// _shared/strava.ts) — fields, point shape, dropped-sample policy
// all in lockstep so a webhook-ingested track loads identically to
// one from the strava-import EF.
func BuildTrackFromStreams(streams map[string]StravaStream, startIso string) []TrackPoint {
	latlng := streams["latlng"].Data
	if len(latlng) == 0 {
		return nil
	}
	altitude := streams["altitude"].Data
	time_ := streams["time"].Data
	hr := streams["heartrate"].Data
	// Strava's own cumulative distance, kept per surviving point so it stays
	// index-aligned with the sanitised track. Only a stream as long as
	// latlng is read; a sample that is not a number is NaN, which
	// deviceCumulativeMetres rejects.
	rawDistance := streams["distance"].Data
	if len(rawDistance) != len(latlng) {
		rawDistance = nil
	}
	var distances []float64

	startMs, _ := time.Parse(time.RFC3339, startIso)
	startUnix := startMs.UnixMilli()

	// audit/strava May 2026 High #4 — bounds-check every sample.
	// Pre-fix, lat/lng outside the legal [-90,90]/[-180,180] window
	// (corrupted Strava stream from a third-party uploader, operator
	// error) was persisted as-is and rendered an unmappable run.
	// Also enforce a monotonic-time guard: a sample whose timestamp
	// goes backwards more than 1 second from the previous one is
	// dropped (a 1 s wobble is allowed for upstream clock jitter).
	out := make([]TrackPoint, 0, len(latlng))
	var lastTs int64 = -1 // ms since epoch of the previous accepted sample
	for i, raw := range latlng {
		var pair []float64
		if err := json.Unmarshal(raw, &pair); err != nil || len(pair) < 2 {
			continue
		}
		lat, lng := pair[0], pair[1]
		if !isFiniteFloat(lat) || !isFiniteFloat(lng) {
			continue
		}
		if lat < -90 || lat > 90 || lng < -180 || lng > 180 {
			continue
		}
		pt := TrackPoint{Lat: lat, Lng: lng}
		if i < len(altitude) {
			var ele float64
			if json.Unmarshal(altitude[i], &ele) == nil && isFiniteFloat(ele) && ele >= -500 && ele <= 9000 {
				pt.Elevation = &ele
			}
		}
		if i < len(time_) && !startMs.IsZero() {
			var sec int64
			if json.Unmarshal(time_[i], &sec) == nil {
				ts := startUnix + sec*1000
				// Reject a sample whose ms-since-epoch goes backwards
				// more than 1s from the prior accepted sample. Tolerate
				// 1s wobble for upstream clock jitter.
				if lastTs >= 0 && ts < lastTs-1000 {
					continue
				}
				lastTs = ts
				t := time.UnixMilli(ts).UTC()
				pt.Timestamp = &t
			}
		}
		if i < len(hr) {
			var bpm int
			if json.Unmarshal(hr[i], &bpm) == nil && bpm >= 30 && bpm <= 230 {
				b := bpm
				pt.Bpm = &b
			}
		}
		out = append(out, pt)
		if rawDistance != nil {
			d := math.NaN()
			// json.Unmarshal reads a JSON null into a float64 as a no-op,
			// which would turn a missing sample into 0; it stays NaN.
			var v float64
			if string(rawDistance[i]) != "null" && json.Unmarshal(rawDistance[i], &v) == nil {
				d = v
			}
			distances = append(distances, d)
		}
	}
	// A distance stream that passes deviceCumulativeMetres is on every point
	// as DistM, rebased to 0 at the first, so the split table measures on
	// Strava's distance rather than the hop-sum of the positions
	// (docs/features/gps_distance.md § Splits and moving time, #1387).
	if cum := deviceCumulativeMetres(distances, len(out)); cum != nil {
		for i := range out {
			d := cum[i]
			out[i].DistM = &d
		}
	}
	return out
}

// deviceCumulativeMetres is the provider's per-point distance stream rebased
// to 0 at the first point, or nil when it cannot stand in for the positions:
// a length other than the track's, fewer than two points, any value
// non-finite / negative, a step backwards, or no distance gained at all. One
// bad sample rejects the whole stream. Port of `deviceCumulativeMetres` in
// apps/backend/supabase/functions/_shared/strava.ts.
func deviceCumulativeMetres(stream []float64, pointCount int) []float64 {
	if len(stream) != pointCount || pointCount < 2 {
		return nil
	}
	out := make([]float64, pointCount)
	prev := math.Inf(-1)
	for i, v := range stream {
		if math.IsNaN(v) || math.IsInf(v, 0) || v < 0 || v < prev {
			return nil
		}
		prev = v
		out[i] = v
	}
	base := out[0]
	if !(out[pointCount-1] > base) {
		return nil
	}
	for i := range out {
		out[i] -= base
	}
	return out
}

func isFiniteFloat(f float64) bool {
	return !(f != f) && f > -1e308 && f < 1e308
}

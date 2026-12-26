package internal

import (
	"context"
	"errors"
	"fmt"
	"sync"
	"time"
)

// refreshConcurrency bounds how many per-user Strava refreshes run at once.
// Each refreshOne is ~3 Supabase RPCs + one ~1s Strava /oauth/token call, all
// network-bound and independent (distinct user_ids, CAS-guarded writes), so
// fanning them out lets the ~1s Strava latency overlap instead of summing.
// Serial, a 500-row sweep (the FetchExpiringStravaIntegrations cap) took ~10
// min and blew past the 5-min HandleTimeout — deferring the back half so those
// users' tokens expired. At 12-wide it lands in ~tens of seconds. The
// per-call TryConsumeStravaQuota gate already bounds aggregate Strava volume,
// so concurrency here stays inside Strava's published rate limits.
const refreshConcurrency = 12

// handleTokenRefresh sweeps Strava integrations whose access token
// expires within the next hour and rotates each via Strava's
// `/oauth/token` `grant_type=refresh_token` flow. Mirrors the
// behaviour of the now-deprecated `refresh-tokens` Edge Function
// (see apps/backend/supabase/functions/refresh-tokens/index.ts) so
// the cutover from pg_cron → EF to pg_cron → jobs row is purely
// operational — no schema change.
//
// Payload is currently ignored (`{}` from the cron-enqueued row). A
// later slice may want a `provider` discriminator so a single job
// kind can serve other OAuth providers (Garmin, RunSignUp) — the
// switch lives in dispatch already, so for now we treat
// `token_refresh` as Strava-only and add `token_refresh_garmin`
// when needed.
//
// Error semantics:
//
//   - Strava 5xx / network blip on ONE row → that row is skipped and
//     logged; the job as a whole keeps going. We don't want one stuck
//     user to block 499 others. The next hourly tick retries.
//   - Strava refuses the refresh token itself on ONE row (revoked or
//     expired grant) → stamp `disconnected_at` so subsequent sweeps
//     don't pick the row up. The UI will show "Reconnect Strava" via
//     the existing integrations list (a non-NULL `disconnected_at` is
//     the flag). /audit/strava High #2.
//   - Strava 4xx about our own client id or secret, or one that names
//     nothing → the row keeps its link and is skipped, and the sweep
//     ends with one error line saying so (decisions § 3357).
//   - Supabase-level errors (RPC unavailable, service-role rejected)
//     → fail the job (transient if 5xx, permanent otherwise). The
//     queue's retry policy applies.
//
// The Strava client is plumbed via Worker.Strava so tests substitute
// a fake without booting an HTTP server. When `Strava` is nil the
// handler returns a permanent error — `token_refresh` jobs shouldn't
// be enqueued on a worker that wasn't built with Strava creds.
func (w *Worker) handleTokenRefresh(ctx context.Context, _ *Job) error {
	if w.Strava == nil {
		return errors.New("token_refresh: Strava client not configured (missing STRAVA_CLIENT_ID/SECRET)")
	}

	// Match the EF's 1-hour expiry window. Cron fires hourly; a wider
	// window pre-refreshes too aggressively (Strava quota churn), a
	// narrower one races with users whose token expires in the gap
	// between the cron tick and the row claim.
	const expiryWindow = time.Hour

	rows, err := w.Backend.FetchExpiringStravaIntegrations(ctx, expiryWindow)
	if err != nil {
		return fmt.Errorf("token_refresh: list expiring: %w", err)
	}
	if len(rows) == 0 {
		w.Log.Info("token_refresh: no expiring tokens")
		return nil
	}

	// Fan the independent per-user refreshes across a bounded pool so their
	// ~1s Strava latency overlaps instead of summing (see refreshConcurrency).
	var (
		mu                               sync.Mutex
		refreshed, skipped, disconnected int
		otherRefusals                    int
		wg                               sync.WaitGroup
	)
	sem := make(chan struct{}, refreshConcurrency)
	for _, row := range rows {
		if ctx.Err() != nil {
			break // stop launching; in-flight goroutines drain below
		}
		sem <- struct{}{}
		wg.Add(1)
		go func(userID string) {
			defer wg.Done()
			defer func() { <-sem }()
			if err := w.refreshOne(ctx, userID); err != nil {
				// audit/strava High #2: a refused refresh token is
				// permanent → mark disconnected so the next sweep doesn't
				// pick this row up forever. Everything else is skipped.
				// Scoped to a *stravaGrantError* specifically: only
				// Strava's own /oauth/token leg can tell us the grant
				// is broken. A 4xx from any Supabase hop in refreshOne
				// means our backend is unhappy, not the user's link.
				//
				// ...and even from that leg, a throttle or a timeout is not a
				// revoked grant. Strava's rate limit is per-APPLICATION and
				// this sweep fans out 12-wide, so a 429 says nothing about the
				// user's authorisation — yet disconnecting takes the row out of
				// every future sweep, forcing them to re-authorise a connection
				// that was never revoked.
				var grantErr *stravaGrantError
				isGrantErr := errors.As(err, &grantErr)
				var refusal stravaRefreshRefusal
				if isGrantErr {
					refusal = readStravaRefreshRefusal(grantErr.inner)
				}
				if refusal.GrantRefused {
					const reason = "invalid_grant"
					if dErr := w.Backend.MarkIntegrationDisconnected(ctx, userID, "strava", reason); dErr != nil {
						w.Log.Warn("token_refresh: mark-disconnected failed",
							"user_id", userID, "err", dErr)
					}
					mu.Lock()
					disconnected++
					mu.Unlock()
					w.Log.Info("token_refresh: marked disconnected",
						"user_id", userID, "reason", reason, "status", grantErr.inner.StatusCode)
					return
				}
				// Log + leave the row alone; next sweep retries.
				otherRefusal := isGrantErr && grantErr.inner.StatusCode < 500 &&
					!isRetryableUpstreamStatus(grantErr.inner.StatusCode)
				mu.Lock()
				skipped++
				if otherRefusal {
					otherRefusals++
				}
				mu.Unlock()
				if otherRefusal {
					w.Log.Warn("token_refresh: refused, but not for the refresh token; link kept",
						"user_id", userID, "status", grantErr.inner.StatusCode, "names", refusal.Names)
					return
				}
				w.Log.Warn("token_refresh: skip user (transient)", "user_id", userID, "err", err)
				return
			}
			mu.Lock()
			refreshed++
			mu.Unlock()
		}(row.UserID)
	}
	wg.Wait()
	// A genuinely cancelled context (SIGTERM, or a sweep so large it still
	// outran the deadline) is transient — defer so the next tick retries the
	// rows we didn't reach, rather than marking the job done.
	if ctx.Err() != nil {
		return ctx.Err()
	}
	if otherRefusals > 0 {
		w.Log.Error("token_refresh: Strava refused refreshes without naming the refresh token; no link was ended. Check STRAVA_CLIENT_ID and STRAVA_CLIENT_SECRET",
			"refused", otherRefusals)
	}
	w.Log.Info("token_refresh: done",
		"candidates", len(rows),
		"refreshed", refreshed,
		"skipped", skipped,
		"disconnected", disconnected)
	return nil
}

// stravaGrantError marks a failure that came from Strava's own /oauth/token
// leg — the only failure that says anything about the user's grant. Every
// other hop in refreshOne talks to Supabase, and SupabaseClient.do produces an
// *HTTPError for any non-2xx too, so matching a bare 4xx anywhere in the chain
// let a PostgREST 401 (rotated service key, a migration briefly revoking
// execute on get_integration_tokens) disconnect every integration in the
// batch — permanently, since FetchExpiringStravaIntegrations filters on
// disconnected_at is null. Unwraps to the *HTTPError so isTransient and the
// classifier keep working unchanged.
type stravaGrantError struct{ inner *HTTPError }

func (e *stravaGrantError) Error() string { return e.inner.Error() }
func (e *stravaGrantError) Unwrap() error { return e.inner }

// refreshOne carries out the per-user refresh: pull the current refresh
// token out of Vault, ask Strava for a new pair, write it back. Returns
// a non-nil error to push the caller into the skip path.
func (w *Worker) refreshOne(ctx context.Context, userID string) error {
	tokens, err := w.Backend.GetIntegrationTokens(ctx, userID, "strava")
	if err != nil {
		return fmt.Errorf("get_integration_tokens: %w", err)
	}
	if tokens == nil {
		// Row exists, Vault entry doesn't — see SupabaseClient.GetIntegrationTokens.
		return errors.New("no refresh token in vault")
	}

	// audit/strava May 2026 Medium #7 — global quota gate. Defends
	// against breaching Strava's per-app limits (100/15min, 1000/day)
	// when many user-driven refreshes pile up on the same minute.
	allowed, qerr := w.Backend.TryConsumeStravaQuota(ctx)
	if qerr != nil {
		// Fail-open on RPC error per the helper contract — log so
		// the next cron tick's gate is observable.
		w.Log.Warn("token_refresh: quota check errored, proceeding", "err", qerr)
	} else if !allowed {
		return errors.New("strava app-quota near ceiling, deferring")
	}

	fresh, err := w.Strava.Refresh(ctx, tokens.RefreshToken)
	if err != nil {
		var hErr *HTTPError
		if errors.As(err, &hErr) {
			return fmt.Errorf("strava refresh: %w", &stravaGrantError{inner: hErr})
		}
		return fmt.Errorf("strava refresh: %w", err)
	}

	// audit/strava May 2026 High #3 — CAS write. Pass the refresh
	// token we read pre-network as the "expected" value. Lost race
	// is silently fine: another caller already rotated, the new
	// tokens are in vault. We log so the metric can pick it up.
	expiry := time.Unix(fresh.ExpiresAt, 0).UTC()
	applied, err := w.Backend.SetIntegrationTokensCAS(ctx, userID, "strava",
		tokens.RefreshToken, fresh.AccessToken, fresh.RefreshToken, expiry)
	if err != nil {
		return fmt.Errorf("set_integration_tokens_cas: %w", err)
	}
	if !applied {
		w.Log.Info("token_refresh: CAS race lost — another caller rotated first",
			"user_id", userID)
	}
	return nil
}

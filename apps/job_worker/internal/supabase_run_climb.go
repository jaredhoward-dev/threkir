package internal

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/url"
	"strconv"

	"github.com/jaredhoward-dev/threkir/apps/job_worker/internal/schema"
)

// ClimbRun is the projection of `runs` the climb is computed from.
type ClimbRun struct {
	ID             string          `json:"id"`
	UserID         string          `json:"user_id"`
	Source         string          `json:"source"`
	TrackURL       *string         `json:"track_url"`
	ElevationGainM *float64        `json:"elevation_gain_m"`
	Metadata       json.RawMessage `json:"metadata"`
}

const climbRunColumns = "id,user_id,source,track_url,elevation_gain_m,metadata"

func (c *SupabaseClient) ReadRunForClimb(ctx context.Context, runID string) (*ClimbRun, error) {
	q := url.Values{}
	q.Set("id", "eq."+runID)
	rows, err := c.climbRuns(ctx, q)
	if err != nil {
		return nil, err
	}
	if len(rows) == 0 {
		return nil, ErrRunNotFound
	}
	return &rows[0], nil
}

// ListRunsMissingClimb is up to limit runs after afterID ("" for the first
// page), in id order, that have a track and no stored climb.
func (c *SupabaseClient) ListRunsMissingClimb(ctx context.Context, afterID string, limit int) ([]ClimbRun, error) {
	q := url.Values{}
	if afterID != "" {
		q.Set("id", "gt."+afterID)
	}
	q.Set("elevation_gain_m", "is.null")
	q.Set("track_url", "not.is.null")
	q.Set("order", "id.asc")
	q.Set("limit", strconv.Itoa(limit))
	return c.climbRuns(ctx, q)
}

func (c *SupabaseClient) climbRuns(ctx context.Context, q url.Values) ([]ClimbRun, error) {
	q.Set("select", climbRunColumns)
	u := c.BaseURL + "/rest/v1/" + schema.TableRuns + "?" + q.Encode()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, u, nil)
	if err != nil {
		return nil, err
	}
	body, err := c.do(ctx, req)
	if err != nil {
		return nil, err
	}
	var rows []ClimbRun
	if err := json.Unmarshal(body, &rows); err != nil {
		return nil, fmt.Errorf("decode runs: %w", err)
	}
	return rows, nil
}

// RecordRunClimb writes climbM through `record_run_climb`, which fills only a
// null, only while trackVersion is still the stored object's, and then
// re-checks the runner's climb challenges. false means the run was deleted,
// its track uploaded again, or its climb filled since it was read.
func (c *SupabaseClient) RecordRunClimb(ctx context.Context, runID, trackURL, trackVersion string, climbM float64) (bool, error) {
	var wrote bool
	params := map[string]any{"p_run_id": runID, "p_track_url": trackURL, "p_track_version": trackVersion, "p_climb_m": climbM}
	if err := c.rpc(ctx, "record_run_climb", params, &wrote); err != nil {
		return false, err
	}
	return wrote, nil
}

// MarkRunTrackSameSamples calls `mark_run_track_same_samples`.
func (c *SupabaseClient) MarkRunTrackSameSamples(ctx context.Context, runID, fromVersion string) error {
	return c.rpc(ctx, "mark_run_track_same_samples", map[string]any{"p_run_id": runID, "p_from_version": fromVersion}, nil)
}

// EnqueueRunClimbBackfill queues the backfill page after afterID.
func (c *SupabaseClient) EnqueueRunClimbBackfill(ctx context.Context, afterID string) error {
	var queued bool
	return c.rpc(ctx, "enqueue_run_climb_backfill", map[string]any{"p_after": afterID}, &queued)
}

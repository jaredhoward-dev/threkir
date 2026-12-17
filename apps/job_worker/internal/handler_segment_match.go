package internal

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"regexp"
)

// handleSegmentMatch drains kind='segment_match' (issue #1313 Phase 1,
// decisions § 2392): score a run's stored track against the catalogue
// segments near it, or one batch of a launch backfill, or against the route it
// is linked to (issue #1636, decisions § 3011).
//
// The scoring itself is not here. The matcher is a TS<->Dart parity pair
// whose TS half is apps/web/src/lib/segments/segments.ts; a Go port would be
// a third implementation for the pair to drift from. So the worker keeps what
// it is for — claiming, retrying, failing — and hands the payload to the
// `segment-match` Edge Function, which runs that module bundled. The
// function answers 2xx for done, 5xx for retry, 4xx for a payload it will
// never accept, and InvokeSegmentMatch surfaces the status as an *HTTPError
// so the generic classifier in handle() makes the same call.
//
// The payload is checked here first so a malformed row fails without a
// network round trip: exactly one of run_id, segment_id, coverage_run_id or
// coverage_route_id, a lower-case UUID, and after_run_id only beside the two
// that walk runs. The function's parsePayload holds the same rule, and both
// replay fixtures/segment_match_payloads.json.
func (w *Worker) handleSegmentMatch(ctx context.Context, job *Job) error {
	if err := validateSegmentMatchPayload(job.Payload); err != nil {
		return err
	}
	return w.Backend.InvokeSegmentMatch(ctx, job.Payload)
}

var reLowerUUID = regexp.MustCompile(`^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$`)

// segmentMatchSelectors names what a job scores, and whether it may carry
// after_run_id: a run against the catalogue, the runs near a catalogue
// segment, a run against its linked route, and the runs linked to a route.
var segmentMatchSelectors = []struct {
	key   string
	walks bool
}{
	{"run_id", false},
	{"segment_id", true},
	{"coverage_run_id", false},
	{"coverage_route_id", true},
}

// The refusal of a payload without exactly one selector must not read "bad
// payload: need exactly one of run_id or segment_id": finish_job takes those
// words for a worker that predates the coverage shapes and queues the job
// again (migration 20280216110000).
func validateSegmentMatchPayload(raw json.RawMessage) error {
	var p map[string]json.RawMessage
	if err := json.Unmarshal(raw, &p); err != nil {
		return errors.New("bad payload: not a JSON object")
	}
	isID := func(v json.RawMessage) bool {
		var s string
		return json.Unmarshal(v, &s) == nil && reLowerUUID.MatchString(s)
	}
	selector, walks, found := "", false, 0
	for _, s := range segmentMatchSelectors {
		if _, ok := p[s.key]; ok {
			selector, walks = s.key, s.walks
			found++
		}
	}
	if found != 1 {
		return errors.New("bad payload: need exactly one of run_id, segment_id, coverage_run_id or coverage_route_id")
	}
	if !isID(p[selector]) {
		return fmt.Errorf("bad payload: %s is not a uuid", selector)
	}
	if after, ok := p["after_run_id"]; ok {
		if !walks {
			return fmt.Errorf("bad payload: after_run_id does not go with %s", selector)
		}
		if string(after) != "null" && !isID(after) {
			return errors.New("bad payload: after_run_id is not a uuid")
		}
	}
	return nil
}

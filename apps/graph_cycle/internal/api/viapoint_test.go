package api

import (
	"bytes"
	"encoding/json"
	"log/slog"
	"maps"
	"net/http"
	"slices"
	"testing"

	"github.com/jaredhoward-dev/threkir/apps/graph_cycle/internal/graph"
)

func TestCycleViaPointSwitch(t *testing.T) {
	const lat, lng, target = 40.0, -77.0, 4200.0
	g, stats := graph.BuildTestGrid(15, 15, 150, lat, lng)
	var log bytes.Buffer
	s := New(g, stats, slog.New(slog.NewJSONHandler(&log, nil)))

	off := cycleRaw(t, s, lat, lng, target, "quiet_strict")
	if log.Len() != 0 {
		t.Fatalf("the switch is off and a line was logged: %s", log.String())
	}

	s.ViaPoint = graph.ViaPointOptions{Tries: 100}
	on := cycleRaw(t, s, lat, lng, target, "quiet_strict")
	if on["preferenceApplied"] != "quiet_strict" || off["preferenceApplied"] != "quiet_strict" {
		t.Fatalf("applied %v with the switch off and %v on, want a strict loop from both", off["preferenceApplied"], on["preferenceApplied"])
	}
	fields := func(m map[string]any) []string {
		return slices.DeleteFunc(slices.Sorted(maps.Keys(m)), func(k string) bool { return k == "padding" })
	}
	if !slices.Equal(fields(on), fields(off)) {
		t.Fatalf("the switch changed the answer's fields: %v, was %v", fields(on), fields(off))
	}

	var line map[string]any
	if err := json.Unmarshal(log.Bytes(), &line); err != nil {
		t.Fatalf("want one log line, got %q", log.String())
	}
	if line["tries"] != 100.0 || line["out_of_time"] != false || (line["generator"] != "via_point" && line["generator"] != "far_point") {
		t.Fatalf("the log line does not say how the search went: %v", line)
	}
	if want := []string{"answered", "far_point_out_of_time", "far_point_run", "generator", "level", "msg", "no_slot", "out_of_time", "plain_out_of_time", "reason", "time", "tries", "via_point_ms"}; !slices.Equal(slices.Sorted(maps.Keys(line)), want) {
		t.Fatalf("logged %v, want %v and nothing about the place", line, want)
	}

	log.Reset()
	cycleRaw(t, s, lat, lng, target, "quiet")
	if log.Len() != 0 {
		t.Fatalf("another preference ran the strict search: %s", log.String())
	}
}

func TestCycleViaPointOutOfTimeIsNotNoLoop(t *testing.T) {
	const lat, lng = 40.0, -77.0
	g, stats := graph.BuildTestGrid(15, 15, 150, lat, lng)
	var log bytes.Buffer
	s := New(g, stats, slog.New(slog.NewJSONHandler(&log, nil)))
	s.ViaPoint = graph.ViaPointOptions{Tries: 100, StrictLimit: -1, PlainLimit: -1}
	body := `{"start":{"lat":40.0,"lng":-77.0},"targetDistanceM":4200,"preference":"quiet_strict"}`
	if rec := do(t, s, http.MethodPost, "/cycle", body); rec.Code != http.StatusServiceUnavailable {
		t.Fatalf("status = %d body=%s, want a 503: no time to look is not no loop", rec.Code, rec.Body.String())
	}
	var line map[string]any
	if err := json.NewDecoder(&log).Decode(&line); err != nil || line["msg"] != "strict search" || line["answered"] != false || line["plain_out_of_time"] != true {
		t.Fatalf("logged %v (%v), want the strict search line for the ask that was refused", line, err)
	}
	s.ViaPoint.PlainLimit = 0
	raw := cycleRaw(t, s, lat, lng, 4200, "quiet_strict")
	if raw["found"] != true || raw["strictFallbackReason"] != "undetermined" || raw["preferenceApplied"] != nil {
		t.Fatalf("got found=%v reason=%v applied=%v, want the plain loop and an undetermined reason", raw["found"], raw["strictFallbackReason"], raw["preferenceApplied"])
	}
}

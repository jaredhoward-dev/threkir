package dataexport

import (
	"bytes"
	"compress/gzip"
	"context"
	"encoding/json"
	"errors"
	"io"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"testing"
)

// The "Everything" download of one made-up account, as this builder writes
// it, kept as a file the web restore tests read
// (apps/web/src/lib/backup/everything_roundtrip.test.ts). The two sides then
// cannot drift: a change to what the builder writes fails here until the
// file is rebuilt, and the rebuilt file is what the restore is tested on
// (decisions § 3193).
//
// Rebuild it with:
//
//	UPDATE_EVERYTHING_FIXTURE=1 go test ./internal/dataexport -run TestTheEverythingFixtureIsWhatTheBuilderWrites
const everythingFixture = "testdata/everything_export.zip"

const fixtureOwner = "00000000-0000-4000-8000-00000000000a"

func fixtureRunID(n string) string { return "22222222-2222-4222-8222-00000000000" + n }

func buildEverythingFixture(t *testing.T) []byte {
	t.Helper()
	const route = "33333333-3333-4333-8333-000000000001"
	const workout = "44444444-4444-4444-8444-000000000001"
	str := func(s string) *string { return &s }
	yes, no := true, false
	climb := 42.0
	five := 1500
	track := func(n string) *string { return str(trackPath(fixtureOwner, fixtureRunID(n))) }

	runs := []ExportRun{
		{
			ID: fixtureRunID("4"), UserID: fixtureOwner, StartedAt: "2026-06-04T06:00:00+00:00",
			ConcludedAt: str("2026-06-04T06:40:00+00:00"), DurationS: 2400, DistanceM: 6000,
			Source: "app", ActivityType: "run", IsPublic: &no, TrackURL: track("4"),
			Metadata:  map[string]interface{}{"title": "Lost line"},
			CreatedAt: "2026-06-04T06:41:00+00:00", UpdatedAt: "2026-06-04T06:41:00+00:00",
		},
		{
			ID: fixtureRunID("3"), UserID: fixtureOwner, StartedAt: "2026-06-03T06:00:00+00:00",
			DurationS: 1800, DistanceM: 5000.4, Source: "strava", ActivityType: "run",
			ExternalID: str("strava:9001"), IsPublic: &no, FollowersOnly: true,
			HrSeriesURL: str(hrPath(fixtureOwner, fixtureRunID("3"))),
			Metadata:    map[string]interface{}{"title": "Treadmill", "indoor": true, "avg_bpm": 151.0},
			CreatedAt:   "2026-06-03T07:00:00+00:00", UpdatedAt: "2026-06-03T07:00:00+00:00",
		},
		{
			ID: fixtureRunID("2"), UserID: fixtureOwner, StartedAt: "2026-06-02T17:30:00+00:00",
			DurationS: 3600, DistanceM: 4200, Source: "app", ActivityType: "walk",
			IsPublic: &no, TrackURL: track("2"), Metadata: map[string]interface{}{},
			CreatedAt: "2026-06-02T18:31:00+00:00", UpdatedAt: "2026-06-02T18:31:00+00:00",
		},
		{
			ID: fixtureRunID("1"), UserID: fixtureOwner, StartedAt: "2026-06-01T06:00:00+00:00",
			ConcludedAt: str("2026-06-01T06:50:00+00:00"), DurationS: 3000, DistanceM: 10012.6,
			ElevationGainM: &climb, Source: "app", ActivityType: "run", IsPublic: &yes,
			TrackURL: track("1"), RouteID: str(route), Fastest5kS: &five,
			Metadata:  map[string]interface{}{"title": "River, \"long\" loop"},
			CreatedAt: "2026-06-01T06:51:00+00:00", UpdatedAt: "2026-06-01T06:51:00+00:00",
		},
	}
	line := func(day string) []byte {
		return gzipString(t, `[{"lat":38.03,"lng":-78.48,"ele":120,"ts":"`+day+`T06:00:00Z"},`+
			`{"lat":38.04,"lng":-78.48,"ele":131,"ts":"`+day+`T06:10:00Z","bpm":148},`+
			`{"lat":38.05,"lng":-78.47,"ele":125,"ts":"`+day+`T06:20:00Z"}]`)
	}
	stored := map[string][]byte{
		trackPath(fixtureOwner, fixtureRunID("1")): line("2026-06-01"),
		trackPath(fixtureOwner, fixtureRunID("2")): line("2026-06-02"),
		hrPath(fixtureOwner, fixtureRunID("3")):    gzipString(t, `[{"t":0,"bpm":140},{"t":60,"bpm":155}]`),
	}
	dist := 10000.0
	body, err := buildBackupZip(context.Background(), BuildBackupZipInput{
		Runs: runSource(runs, ExportCompleteness{Totals: map[string]int{"runs": len(runs)}}),
		Routes: routeSource([]ExportRoute{{
			ID: route, Name: "River loop", Slug: str("river-loop"), DistanceM: &dist, IsPublic: &no,
			Waypoints: []map[string]float64{{"lat": 38.03, "lng": -78.48}, {"lat": 38.05, "lng": -78.47}},
		}}),
		ExtraTables: tableSource(map[string][]map[string]interface{}{
			"gym_workouts.json": {{
				"id": workout, "user_id": fixtureOwner, "title": "Legs", "started_at": "2026-06-01T18:00:00+00:00",
				"sets": []interface{}{
					map[string]interface{}{"id": "55555555-5555-4555-8555-000000000002", "workout_id": workout, "set_index": 1, "exercise_name": "Squat", "reps": 5, "weight_kg": 105},
					map[string]interface{}{"id": "55555555-5555-4555-8555-000000000001", "workout_id": workout, "set_index": 0, "exercise_name": "Squat", "reps": 5, "weight_kg": 100},
				},
			}},
			"food_log.json": {{"id": "66666666-6666-4666-8666-000000000001", "user_id": fixtureOwner, "item_name": "Oats", "started_at": "2026-06-01T07:30:00+00:00"}},
		}),
		Profile:       map[string]interface{}{"id": fixtureOwner, "display_name": "Alice", "preferred_unit": "km", "subscription_tier": "pro"},
		SettingsPrefs: map[string]interface{}{"locale": "en", "week_start": "monday"},
		UserID:        fixtureOwner,
		ExportedFrom:  "go-service",
	}, BackupFetchers{
		RawTrack: func(_ context.Context, path string) ([]byte, error) {
			if b, ok := stored[path]; ok {
				return b, nil
			}
			return nil, errors.New("object not found")
		},
	})
	if err != nil {
		t.Fatalf("WriteBackupZip: %v", err)
	}
	return body
}

// comparableEntries is an archive's entries as their content: stored gzip files
// unpacked and the manifest's build time blanked, so neither the clock nor
// the compressor's version shows as a difference.
func comparableEntries(t *testing.T, body []byte) map[string]string {
	t.Helper()
	out := map[string]string{}
	for name, b := range zipEntries(t, body) {
		if strings.HasSuffix(name, ".gz") {
			zr, err := gzip.NewReader(bytes.NewReader(b))
			if err != nil {
				t.Fatalf("%s: %v", name, err)
			}
			if b, err = io.ReadAll(zr); err != nil {
				t.Fatalf("%s: %v", name, err)
			}
		}
		if name == "manifest.json" {
			var m map[string]interface{}
			if err := json.Unmarshal(b, &m); err != nil {
				t.Fatalf("manifest.json: %v", err)
			}
			m["exported_at"] = ""
			b, _ = json.Marshal(m)
		}
		out[name] = string(b)
	}
	return out
}

func TestTheEverythingFixtureIsWhatTheBuilderWrites(t *testing.T) {
	built := buildEverythingFixture(t)
	if os.Getenv("UPDATE_EVERYTHING_FIXTURE") != "" {
		if err := os.MkdirAll(filepath.Dir(everythingFixture), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(everythingFixture, built, 0o644); err != nil {
			t.Fatal(err)
		}
	}
	kept, err := os.ReadFile(everythingFixture)
	if err != nil {
		t.Fatalf("%v (rebuild it: see the comment on everythingFixture)", err)
	}
	want, got := comparableEntries(t, built), comparableEntries(t, kept)
	names := func(m map[string]string) []string {
		out := make([]string, 0, len(m))
		for n := range m {
			out = append(out, n)
		}
		sort.Strings(out)
		return out
	}
	if w, g := strings.Join(names(want), "\n"), strings.Join(names(got), "\n"); w != g {
		t.Fatalf("the kept fixture holds\n%s\nand the builder now writes\n%s\nRebuild it: see the comment on everythingFixture.", g, w)
	}
	for name, w := range want {
		if got[name] != w {
			t.Errorf("%s differs from what the builder now writes. Rebuild the fixture: see the comment on everythingFixture.", name)
		}
	}
}

// What the web restore test relies on the fixture to hold: a run whose track
// could not be fetched, named, in an archive that does not call itself
// complete.
func TestTheEverythingFixtureNamesTheTrackItLacks(t *testing.T) {
	m := manifestOf(t, buildEverythingFixture(t))
	if m["complete"] != false {
		t.Fatalf("complete=%v; a track is missing, so the archive must say so", m["complete"])
	}
	missing, _ := json.Marshal(m["missing"])
	if want := `[{"file":"tracks/` + fixtureRunID("4") + `.json.gz","run_id":"` + fixtureRunID("4") + `"}]`; string(missing) != want {
		t.Errorf("missing=%s; want %s", missing, want)
	}
	if m["exported_by_user_id"] != fixtureOwner {
		t.Errorf("exported_by_user_id=%v; the restore reads it to tell a copy from a restore", m["exported_by_user_id"])
	}
}

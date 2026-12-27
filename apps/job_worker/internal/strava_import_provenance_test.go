package internal

// Strava provenance on the worker's webhook ingest (issue #1455, decisions
// § 2623): a manual, trainer or flagged activity is stored marked so the
// boards skip it, and a payload without the three fields stores no key.

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/url"
	"reflect"
	"strings"
	"testing"
)

func boolPtr(b bool) *bool { return &b }

func TestStravaImportProvenance(t *testing.T) {
	cases := []struct {
		name                     string
		manual, trainer, flagged *bool
		want                     string
	}{
		{"all false is recorded", boolPtr(false), boolPtr(false), boolPtr(false), "recorded"},
		{"one present and false is recorded", boolPtr(false), nil, nil, "recorded"},
		{"manual", boolPtr(true), boolPtr(false), boolPtr(false), "manual"},
		{"trainer", boolPtr(false), boolPtr(true), boolPtr(false), "trainer"},
		{"flagged", boolPtr(false), boolPtr(false), boolPtr(true), "flagged"},
		{"flagged beats manual and trainer", boolPtr(true), boolPtr(true), boolPtr(true), "flagged"},
		{"manual beats trainer", boolPtr(true), boolPtr(true), boolPtr(false), "manual"},
		{"none present is unknown", nil, nil, nil, ""},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			act := &StravaActivity{Manual: tc.manual, Trainer: tc.trainer, Flagged: tc.flagged}
			if got := StravaImportProvenance(act); got != tc.want {
				t.Errorf("StravaImportProvenance = %q; want %q", got, tc.want)
			}
		})
	}
}

func TestStravaActivityDecodesProvenanceFields(t *testing.T) {
	var act StravaActivity
	if err := json.Unmarshal([]byte(`{"id":1,"manual":false,"trainer":true,"flagged":false}`), &act); err != nil {
		t.Fatal(err)
	}
	if got := StravaImportProvenance(&act); got != "trainer" {
		t.Errorf("decoded provenance = %q; want trainer", got)
	}
	var bare StravaActivity
	if err := json.Unmarshal([]byte(`{"id":2}`), &bare); err != nil {
		t.Fatal(err)
	}
	if got := StravaImportProvenance(&bare); got != "" {
		t.Errorf("a payload without the fields = %q; want unknown", got)
	}
}

// insertedStravaMetadata runs InsertStravaRun against a stub PostgREST and
// returns the metadata of the row it POSTed.
func insertedStravaMetadata(t *testing.T, act *StravaActivity) map[string]any {
	t.Helper()
	var meta map[string]any
	client := newSupabaseTestServer(t, func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodPost && strings.HasSuffix(r.URL.Path, "/rest/v1/rpc/insert_strava_run") {
			body, _ := io.ReadAll(r.Body)
			var call struct {
				Run map[string]any `json:"p_run"`
			}
			if err := json.Unmarshal(body, &call); err != nil {
				t.Errorf("insert body: %v", err)
			}
			meta, _ = call.Run["metadata"].(map[string]any)
			_, _ = w.Write([]byte(`[{"id":"run-1","inserted":true}]`))
			return
		}
		_, _ = w.Write([]byte(`[]`))
	})
	if _, err := client.InsertStravaRun(context.Background(), "user-A", act, nil); err != nil {
		t.Fatalf("InsertStravaRun: %v", err)
	}
	if meta == nil {
		t.Fatal("no runs insert reached the stub")
	}
	return meta
}

func TestInsertStravaRunStoresProvenance(t *testing.T) {
	act := &StravaActivity{ID: 7, Type: "Run", SportType: "Run", Distance: 5000, MovingTime: 1500,
		StartDate: "2026-11-01T08:00:00Z", Manual: boolPtr(false), Trainer: boolPtr(false), Flagged: boolPtr(true)}
	if got := insertedStravaMetadata(t, act)["import_provenance"]; got != "flagged" {
		t.Errorf("metadata.import_provenance = %v; want flagged", got)
	}
}

func TestInsertStravaRunWritesNoProvenanceWhenStravaGaveNone(t *testing.T) {
	act := &StravaActivity{ID: 8, Type: "Run", SportType: "Run", Distance: 5000, MovingTime: 1500,
		StartDate: "2026-11-01T08:00:00Z"}
	if got, ok := insertedStravaMetadata(t, act)["import_provenance"]; ok {
		t.Errorf("metadata.import_provenance = %v; want no key", got)
	}
}

func TestInsertStravaRunMarksTrainerAndVirtualRunsIndoor(t *testing.T) {
	cases := []struct {
		name      string
		sportType string
		legacy    string
		trainer   *bool
		want      bool
	}{
		{"trainer", "Run", "Run", boolPtr(true), true},
		{"trainer walk", "Walk", "Walk", boolPtr(true), true},
		{"virtual run", "VirtualRun", "Run", boolPtr(false), true},
		{"legacy type only", "", "VirtualRun", nil, true},
		{"outdoor", "Run", "Run", boolPtr(false), false},
		{"no flag", "TrailRun", "Run", nil, false},
	}
	for _, tc := range cases {
		act := &StravaActivity{ID: 9, Type: tc.legacy, SportType: tc.sportType, Distance: 5000,
			MovingTime: 1500, StartDate: "2026-11-01T08:00:00Z", Trainer: tc.trainer}
		got, present := insertedStravaMetadata(t, act)["indoor"]
		if present != tc.want || (tc.want && got != true) {
			t.Errorf("%s: metadata.indoor = %v (present %v); want %v", tc.name, got, present, tc.want)
		}
	}
}

// The row itself: the elevation column the vert challenges sum, the mark that
// the track is still to come, and an audience no wider than Strava's.
func TestInsertStravaRunRow(t *testing.T) {
	var row map[string]any
	client := newSupabaseTestServer(t, func(w http.ResponseWriter, r *http.Request) {
		if strings.Contains(r.URL.Path, "/user_settings") {
			_, _ = w.Write([]byte(`[{"prefs":{"privacy_default":"public"}}]`))
			return
		}
		var call struct {
			Run map[string]any `json:"p_run"`
		}
		if err := json.NewDecoder(r.Body).Decode(&call); err != nil {
			t.Error(err)
		}
		row = call.Run
		_, _ = w.Write([]byte(`[{"id":"run-1","inserted":true}]`))
	})
	private := true
	act := &StravaActivity{ID: 7, Distance: 6000, MovingTime: 1800, TotalElevationGain: ptr(210.6),
		StartDate: "2026-05-11T10:00:00Z", SportType: "Hike", Private: &private, Visibility: "only_me"}
	if _, err := client.InsertStravaRun(context.Background(), "user-A", act, nil); err != nil {
		t.Fatal(err)
	}
	if row["elevation_gain_m"] != float64(211) || row["activity_type"] != "hike" {
		t.Errorf("elevation_gain_m = %v, activity_type = %v", row["elevation_gain_m"], row["activity_type"])
	}
	if row["is_public"] != false || row["followers_only"] != false {
		t.Errorf("an Only Me activity landed is_public=%v followers_only=%v", row["is_public"], row["followers_only"])
	}
	if md := row["metadata"].(map[string]any); md["strava_track"] != "owed" || md["strava_audience"] != "only_me" {
		t.Errorf("strava_track = %v, strava_audience = %v", md["strava_track"], md["strava_audience"])
	}
	act.TotalElevationGain = nil
	row = nil
	if _, err := client.InsertStravaRun(context.Background(), "user-A", act, nil); err != nil {
		t.Fatal(err)
	}
	if v, ok := row["elevation_gain_m"]; ok {
		t.Errorf("an unknown climb was stored as %v", v)
	}
	if _, err := client.InsertStravaRun(context.Background(), "user-A", &StravaActivity{ID: 8, SportType: "Ride"}, nil); err == nil {
		t.Error("a ride was inserted")
	}
}

// The PATCH names the row as it was read and sends the bag back with one key
// changed; no row back means the run had moved on.
func TestSetRunAudiencePinsTheReadAndMergesTheBag(t *testing.T) {
	var query url.Values
	var body map[string]any
	answer := `[{"id":"run-1"}]`
	client := newSupabaseTestServer(t, func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPatch {
			t.Errorf("method = %s", r.Method)
		}
		query = r.URL.Query()
		if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
			t.Error(err)
		}
		_, _ = w.Write([]byte(answer))
	})
	at := "2026-12-21T10:00:00.123456+00:00"
	read := &StravaRunRef{ID: "run-1", IsPublic: true, UpdatedAt: &at, Metadata: map[string]json.RawMessage{
		"strava_id": json.RawMessage(`"7"`), "elevation_m": json.RawMessage(`211`), "strava_audience": json.RawMessage(`"everyone"`),
	}}
	written, err := client.SetRunAudience(context.Background(), read, false, true, "followers")
	if err != nil || !written {
		t.Fatalf("written = %t, err = %v", written, err)
	}
	for key, want := range map[string]string{"id": "eq.run-1", "is_public": "is.true", "followers_only": "not.is.true", "updated_at": "eq." + at} {
		if got := query.Get(key); got != want {
			t.Errorf("filter %s = %q, want %q", key, got, want)
		}
	}
	wantMeta := map[string]any{"strava_id": "7", "elevation_m": float64(211), "strava_audience": "followers"}
	if body["is_public"] != false || body["followers_only"] != true || !reflect.DeepEqual(body["metadata"], wantMeta) {
		t.Errorf("body = %v", body)
	}

	answer = `[]`
	if written, err := client.SetRunAudience(context.Background(), read, false, true, ""); err != nil || written {
		t.Errorf("a row that moved on: written = %t, err = %v", written, err)
	}
	if _, kept := body["metadata"].(map[string]any)["strava_audience"]; kept {
		t.Error("an empty audience must drop the key")
	}
}

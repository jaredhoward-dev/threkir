package internal

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
)

// The worker ships before the migration that gives record_run_motion
// p_axis_distance_m (decisions § 3262), so it must store against either.
func TestRecordRunMotion_OldAndNewDatabase(t *testing.T) {
	for _, hasAxis := range []bool{true, false} {
		var calls []map[string]any
		srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			var body map[string]any
			if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
				t.Error(err)
			}
			calls = append(calls, body)
			w.Header().Set("Content-Type", "application/json")
			if _, sent := body["p_axis_distance_m"]; sent != hasAxis {
				w.WriteHeader(http.StatusNotFound)
				_, _ = w.Write([]byte(`{"code":"PGRST202"}`))
				return
			}
			_, _ = w.Write([]byte(`true`))
		}))
		c := NewSupabaseClient(srv.URL, "service-key")
		wrote, err := c.RecordRunMotion(context.Background(), "run", "u/run.json.gz", "v1", ptr(5040.0), nil, nil, nil)
		srv.Close()
		if err != nil || !wrote {
			t.Fatalf("hasAxis=%v: wrote=%v err=%v", hasAxis, wrote, err)
		}
		if calls[0]["p_axis_distance_m"] != 5040.0 {
			t.Fatalf("hasAxis=%v: first call sent axis %v, want 5040", hasAxis, calls[0]["p_axis_distance_m"])
		}
		want := 1
		if !hasAxis {
			want = 2
		}
		if len(calls) != want {
			t.Fatalf("hasAxis=%v: %d calls, want %d", hasAxis, len(calls), want)
		}
	}
}

func TestStoredMotionSource_ReadsTheAxis(t *testing.T) {
	for body, want := range map[string]*float64{
		`[{"track_url":"p","track_version":"v1","axis_distance_m":5040.25,"splits_km":[]}]`: ptr(5040.25),
		`[{"track_url":"p","track_version":"v1","axis_distance_m":null}]`:                   nil,
		`[{"track_url":"p","track_version":"v1"}]`:                                          nil,
	} {
		srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			if sel := r.URL.Query().Get("select"); sel != "*" {
				t.Errorf("select=%q names columns an older database may lack", sel)
			}
			_, _ = w.Write([]byte(body))
		}))
		got, err := NewSupabaseClient(srv.URL, "service-key").StoredMotionSource(context.Background(), "run")
		srv.Close()
		if err != nil {
			t.Fatal(err)
		}
		if got.Track != (TrackSource{URL: "p", Version: "v1"}) || !sameMetres(got.AxisDistanceM, want) {
			t.Errorf("%s: got %+v", body, got)
		}
	}
}

package internal

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"reflect"
	"testing"
	"time"
)

// The webhook resolves an athlete to the account that holds the live link.
// A disconnected link must not own it, and duplicates that predate the
// live-athlete unique index resolve to the most recently updated link, the
// keeper the Edge Function and the resolver pick (decisions § 2622).
func TestFindIntegrationUserByAthlete_LiveLinkMostRecentFirst(t *testing.T) {
	var got map[string]string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		q := r.URL.Query()
		got = map[string]string{}
		for _, k := range []string{"provider", "external_id", "disconnected_at", "order", "limit"} {
			got[k] = q.Get(k)
		}
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`[{"user_id":"user-new"}]`))
	}))
	defer srv.Close()

	c := NewSupabaseClient(srv.URL, "service-key")
	uid, err := c.FindIntegrationUserByAthlete(context.Background(), "strava", 42)
	if err != nil {
		t.Fatalf("lookup: %v", err)
	}
	if uid != "user-new" {
		t.Fatalf("user=%q, want user-new", uid)
	}
	want := map[string]string{
		"provider":        "eq.strava",
		"external_id":     "eq.42",
		"disconnected_at": "is.null",
		"order":           "updated_at.desc.nullslast",
		"limit":           "1",
	}
	for k, v := range want {
		if got[k] != v {
			t.Errorf("%s=%q, want %q", k, got[k], v)
		}
	}
}

func TestFindIntegrationUserByAthlete_NoLiveLink(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`[]`))
	}))
	defer srv.Close()

	c := NewSupabaseClient(srv.URL, "service-key")
	uid, err := c.FindIntegrationUserByAthlete(context.Background(), "strava", 42)
	if err != nil {
		t.Fatalf("lookup: %v", err)
	}
	if uid != "" {
		t.Fatalf("user=%q, want empty", uid)
	}
}

func TestDisconnectDeauthorizedAthlete_NamesTheRefusedGrantExactly(t *testing.T) {
	var bodies []map[string]any
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/rest/v1/rpc/disconnect_deauthorized_athlete" {
			t.Errorf("path = %s", r.URL.Path)
		}
		var body map[string]any
		_ = json.NewDecoder(r.Body).Decode(&body)
		bodies = append(bodies, body)
		_, _ = w.Write([]byte(`[{"user_id":"user-A","outcome":"undecided","updated_at":"2026-12-22T10:00:00.123456+00:00"}]`))
	}))
	defer srv.Close()
	c := NewSupabaseClient(srv.URL, "k")
	links, err := c.DisconnectDeauthorizedAthlete(context.Background(), "strava", 42, 1790000000, nil)
	if err != nil || len(links) != 1 || links[0].Outcome != "undecided" {
		t.Fatalf("links=%+v err=%v", links, err)
	}
	if _, err := c.DisconnectDeauthorizedAthlete(context.Background(), "strava", 42, 1790000000, &links[0]); err != nil {
		t.Fatal(err)
	}
	first := map[string]any{"p_provider": "strava", "p_external_id": "42", "p_event_time": float64(1790000000)}
	if !reflect.DeepEqual(bodies[0], first) {
		t.Errorf("first call = %v, want %v", bodies[0], first)
	}
	sent, err := time.Parse(time.RFC3339Nano, bodies[1]["p_refused_updated_at"].(string))
	if err != nil || !sent.Equal(*links[0].UpdatedAt) || sent.Nanosecond() != 123456000 || bodies[1]["p_refused_user_id"] != "user-A" {
		t.Errorf("second call = %v, want the refused link to the microsecond", bodies[1])
	}
}

func TestDisconnectDeauthorizedAthlete_WaitsForItsMigration(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusNotFound)
		_, _ = w.Write([]byte(`{"code":"PGRST202"}`))
	}))
	defer srv.Close()
	_, err := NewSupabaseClient(srv.URL, "k").DisconnectDeauthorizedAthlete(context.Background(), "strava", 42, 1790000000, nil)
	if err == nil || !stravaRetryable(err) {
		t.Errorf("err = %v, want one the job waits out", err)
	}
}

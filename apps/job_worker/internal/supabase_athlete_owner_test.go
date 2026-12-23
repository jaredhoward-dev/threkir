package internal

import (
	"context"
	"net/http"
	"net/http/httptest"
	"testing"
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
		_, _ = w.Write([]byte(`[{"user_id":"user-new","updated_at":"2026-12-22T10:00:00.123456+00:00"}]`))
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

func TestFindIntegrationByAthlete_CarriesWhenTheTokensWereStored(t *testing.T) {
	var selected string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		selected = r.URL.Query().Get("select")
		_, _ = w.Write([]byte(`[{"user_id":"user-new","updated_at":"2026-12-22T10:00:00.123456+00:00"}]`))
	}))
	defer srv.Close()
	link, err := NewSupabaseClient(srv.URL, "k").FindIntegrationByAthlete(context.Background(), "strava", 42)
	if err != nil || link == nil || link.UpdatedAt == nil {
		t.Fatalf("link=%+v err=%v", link, err)
	}
	if selected != "user_id,updated_at" || link.UpdatedAt.Unix() != 1797933600 {
		t.Errorf("select=%q updated_at=%v", selected, link.UpdatedAt)
	}
}

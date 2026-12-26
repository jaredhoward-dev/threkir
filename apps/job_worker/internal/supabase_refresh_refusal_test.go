package internal

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/url"
	"reflect"
	"strings"
	"testing"
	"time"
)

func TestFetchExpiringStravaIntegrations_LeavesAFreshRefusalForADay(t *testing.T) {
	var got url.Values
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		got = r.URL.Query()
		_, _ = w.Write([]byte(`[{"user_id":"user-A"}]`))
	}))
	defer srv.Close()
	before := time.Now().Truncate(time.Second)
	rows, err := NewSupabaseClient(srv.URL, "k").FetchExpiringStravaIntegrations(context.Background(), time.Hour)
	if err != nil || len(rows) != 1 || rows[0].UserID != "user-A" {
		t.Fatalf("rows=%+v err=%v", rows, err)
	}
	for k, want := range map[string]string{
		"provider": "eq.strava",
		// `id` is a uuid; read into an int64 it failed every sweep that had a row.
		"select":          "user_id",
		"disconnected_at": "is.null",
		"order":           "refresh_refused_at.asc.nullsfirst,token_expiry.asc",
		"limit":           "500",
	} {
		if got.Get(k) != want {
			t.Errorf("%s = %q, want %q", k, got.Get(k), want)
		}
	}
	bound, ok := strings.CutPrefix(got.Get("or"), "(refresh_refused_at.is.null,refresh_refused_at.lt.")
	at, err := time.Parse(time.RFC3339, strings.TrimSuffix(bound, ")"))
	if !ok || err != nil {
		t.Fatalf("or = %q", got.Get("or"))
	}
	if ago := before.Sub(at); ago > 24*time.Hour || ago < 24*time.Hour-time.Minute {
		t.Errorf("a refusal is left alone for %s, want a day", ago)
	}
}

func TestFetchExpiringStravaIntegrations_SweepsBeforeItsMigration(t *testing.T) {
	missing := `{"code":"42703","message":"column integrations.refresh_refused_at does not exist"}`
	for _, c := range []struct {
		name  string
		body  string
		reads int
		fails bool
	}{
		{"the column is not there yet", missing, 2, false},
		{"any other bad request", `{"code":"PGRST100"}`, 1, true},
	} {
		var orders []string
		srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			orders = append(orders, r.URL.Query().Get("order"))
			if strings.Contains(r.URL.RawQuery, "refresh_refused_at") {
				w.WriteHeader(http.StatusBadRequest)
				_, _ = w.Write([]byte(c.body))
				return
			}
			_, _ = w.Write([]byte(`[]`))
		}))
		_, err := NewSupabaseClient(srv.URL, "k").FetchExpiringStravaIntegrations(context.Background(), time.Hour)
		srv.Close()
		if (err != nil) != c.fails || len(orders) != c.reads {
			t.Errorf("%s: err=%v after reads ordered %v", c.name, err, orders)
		}
	}
}

func TestRecordRefreshRefusal_SendsTheTokenInTheBodyOnly(t *testing.T) {
	var body map[string]any
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/rest/v1/rpc/record_integration_refresh_refusal" || strings.Contains(r.URL.String(), "rt-old") {
			t.Errorf("url = %s", r.URL)
		}
		_ = json.NewDecoder(r.Body).Decode(&body)
		_, _ = w.Write([]byte(`true`))
	}))
	defer srv.Close()
	recorded, err := NewSupabaseClient(srv.URL, "k").RecordRefreshRefusal(context.Background(), "user-A", "strava", "rt-old", true)
	if err != nil || !recorded {
		t.Fatalf("recorded=%v err=%v", recorded, err)
	}
	want := map[string]any{
		"p_user_id": "user-A", "p_provider": "strava", "p_refused_refresh_token": "rt-old", "p_ends_link": true,
	}
	if !reflect.DeepEqual(body, want) {
		t.Errorf("body = %v, want %v", body, want)
	}
}

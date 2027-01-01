package internal

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"os"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/jaredhoward-dev/threkir/apps/job_worker/internal/schema"
)

// The conditional writes against a real PostgREST (decisions § 3265). The
// fake-server tests pin the query string; only the server can say it reads the
// nested `or` the way it was meant. The `e2e-web-exporthub` CI job sets both
// variables from its local stack; without them the test is skipped.
func stackClient(t *testing.T) *SupabaseClient {
	t.Helper()
	base := os.Getenv("WORKER_STACK_URL")
	if base == "" {
		t.Skip("WORKER_STACK_URL is not set: needs a running local Supabase stack")
	}
	key := os.Getenv("WORKER_STACK_SERVICE_KEY")
	if key == "" {
		t.Fatal("WORKER_STACK_URL is set without WORKER_STACK_SERVICE_KEY")
	}
	return NewSupabaseClient(base, key)
}

func stackSend(t *testing.T, c *SupabaseClient, method, path string, payload any) []byte {
	t.Helper()
	body, err := json.Marshal(payload)
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, method, c.BaseURL+path, bytes.NewReader(body))
	if err != nil {
		t.Fatal(err)
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Prefer", "return=representation")
	out, err := c.do(ctx, req)
	if err != nil {
		t.Fatal(err)
	}
	return out
}

// stackSubject makes an account of its own for the rows, so no seeded one's
// export is touched, and removes it with them.
func stackSubject(t *testing.T, c *SupabaseClient) string {
	t.Helper()
	var user struct {
		ID string `json:"id"`
	}
	created := stackSend(t, c, http.MethodPost, "/auth/v1/admin/users", map[string]any{
		"email":         fmt.Sprintf("export-filter-%d@test.local", time.Now().UnixNano()),
		"email_confirm": true,
	})
	if err := json.Unmarshal(created, &user); err != nil || user.ID == "" {
		t.Fatalf("no id for the created account (err=%v)", err)
	}
	t.Cleanup(func() {
		stackSend(t, c, http.MethodDelete, "/auth/v1/admin/users/"+user.ID, map[string]any{})
	})
	return user.ID
}

type stackExportRow struct {
	status, errorCode, objectPath string
}

func (r stackExportRow) name() string {
	parts := []string{r.status}
	if r.errorCode != "" {
		parts = append(parts, r.errorCode)
	}
	if r.objectPath != "" {
		parts = append(parts, "with an archive")
	}
	return strings.Join(parts, " ")
}

func (r stackExportRow) insert(t *testing.T, c *SupabaseClient, userID string) string {
	t.Helper()
	row := map[string]any{"user_id": userID, "format": "backup", "status": r.status}
	if r.errorCode != "" {
		row["error_code"] = r.errorCode
	}
	if r.objectPath != "" {
		row["object_path"] = r.objectPath
	}
	var rows []ExportJobRow
	if err := json.Unmarshal(stackSend(t, c, http.MethodPost, "/rest/v1/"+schema.TableDataExportJobs, row), &rows); err != nil || len(rows) != 1 {
		t.Fatalf("insert %s: rows=%d err=%v", r.name(), len(rows), err)
	}
	return rows[0].ID
}

func TestDataExportFilters_AgainstTheStack(t *testing.T) {
	c := stackClient(t)
	userID := stackSubject(t, c)
	const archive = "e2e/filter.zip"
	queued := stackExportRow{status: "queued"}
	running := stackExportRow{status: "running"}
	failed := stackExportRow{status: "failed"}
	buildFailed := stackExportRow{status: "failed", errorCode: "build_failed"}
	stalled := stackExportRow{status: "failed", errorCode: "stalled"}
	readyEmpty := stackExportRow{status: "ready"}
	ready := stackExportRow{status: "ready", objectPath: archive}
	expired := stackExportRow{status: "expired"}

	writes := []struct {
		name    string
		becomes string
		write   func(context.Context, string) (bool, error)
		matches map[stackExportRow]bool
	}{
		{
			name:    "start",
			becomes: "running",
			write: func(ctx context.Context, id string) (bool, error) {
				return c.MarkDataExportRunning(ctx, id, time.Now().UTC().Format(time.RFC3339))
			},
			matches: map[stackExportRow]bool{
				queued: true, running: true, failed: true, buildFailed: true, readyEmpty: true,
				stalled: false, ready: false, expired: false,
			},
		},
		{
			name:    "finish",
			becomes: "ready",
			write: func(ctx context.Context, id string) (bool, error) {
				path := archive
				return c.FinishDataExportJob(ctx, id, ExportJobResult{
					Status: "ready", ObjectPath: &path, FinishedAt: time.Now().UTC().Format(time.RFC3339),
				})
			},
			matches: map[stackExportRow]bool{
				queued: true, running: true,
				failed: false, buildFailed: false, stalled: false, readyEmpty: false, ready: false, expired: false,
			},
		},
	}
	for _, w := range writes {
		for row, want := range w.matches {
			t.Run(w.name+"/"+row.name(), func(t *testing.T) {
				ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
				defer cancel()
				neighbour := buildFailed.insert(t, c, userID)
				id := row.insert(t, c, userID)
				defer stackSend(t, c, http.MethodDelete, "/rest/v1/"+schema.TableDataExportJobs+"?user_id=eq."+userID, map[string]any{})

				matched, err := w.write(ctx, id)
				if err != nil {
					t.Fatal(err)
				}
				if matched != want {
					t.Errorf("matched=%v, want %v", matched, want)
				}
				wantStatus := row.status
				if want {
					wantStatus = w.becomes
				}
				after, err := c.GetDataExportJob(ctx, id)
				if err != nil {
					t.Fatal(err)
				}
				if after.Status != wantStatus {
					t.Errorf("status=%q afterwards, want %q", after.Status, wantStatus)
				}
				other, err := c.GetDataExportJob(ctx, neighbour)
				if err != nil {
					t.Fatal(err)
				}
				if other.Status != "failed" {
					t.Errorf("another export of the same runner became %q", other.Status)
				}
			})
		}
	}
}

// Two requests at once may leave one export open, whichever gets there first
// (data_export_jobs_one_in_flight, decisions § 3613).
func TestDataExportRaces_AgainstTheStack(t *testing.T) {
	c := stackClient(t)
	userID := stackSubject(t, c)
	clear := func() {
		stackSend(t, c, http.MethodDelete, "/rest/v1/"+schema.TableDataExportJobs+"?user_id=eq."+userID, map[string]any{})
		stackSend(t, c, http.MethodDelete, "/rest/v1/jobs?kind=eq.data_export&payload->>user_id=eq."+userID, map[string]any{})
	}
	defer clear()
	open := func() int {
		var rows []ExportJobRow
		got := stackSend(t, c, http.MethodGet, "/rest/v1/"+schema.TableDataExportJobs+"?status=in.(queued,running)&user_id=eq."+userID, nil)
		if err := json.Unmarshal(got, &rows); err != nil {
			t.Fatal(err)
		}
		return len(rows)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
	defer cancel()
	atOnce := func(n int, f func(int)) {
		var wg sync.WaitGroup
		start := make(chan struct{})
		for i := range n {
			wg.Add(1)
			go func() {
				defer wg.Done()
				<-start
				f(i)
			}()
		}
		close(start)
		wg.Wait()
	}

	t.Run("a start over a newer request is refused, not an error", func(t *testing.T) {
		defer clear()
		failed := stackExportRow{status: "failed"}.insert(t, c, userID)
		stackExportRow{status: "queued"}.insert(t, c, userID)
		started, err := c.MarkDataExportRunning(ctx, failed, time.Now().UTC().Format(time.RFC3339))
		if started || err != nil {
			t.Errorf("started=%v err=%v, want false, nil", started, err)
		}
	})

	t.Run("two starts at once", func(t *testing.T) {
		for round := range 10 {
			ids := []string{
				stackExportRow{status: "failed"}.insert(t, c, userID),
				stackExportRow{status: "failed"}.insert(t, c, userID),
			}
			started, errs := make([]bool, 2), make([]error, 2)
			atOnce(2, func(i int) {
				started[i], errs[i] = c.MarkDataExportRunning(ctx, ids[i], time.Now().UTC().Format(time.RFC3339))
			})
			if errs[0] != nil || errs[1] != nil || started[0] == started[1] {
				t.Errorf("round %d: started=%v errs=%v, want exactly one", round, started, errs)
			}
			if n := open(); n != 1 {
				t.Errorf("round %d: %d exports open, want 1", round, n)
			}
			clear()
		}
	})

	t.Run("requests at once share one export and one queue entry", func(t *testing.T) {
		for round := range 5 {
			const n = 6
			refs, errs := make([]ExportJobRef, n), make([]error, n)
			atOnce(n, func(i int) { refs[i], errs[i] = c.EnqueueDataExport(ctx, userID, "backup") })
			fresh := 0
			for i := range n {
				if errs[i] != nil {
					t.Fatalf("round %d: %v", round, errs[i])
				}
				if refs[i].ID == "" || refs[i].ID != refs[0].ID {
					t.Errorf("round %d: answered with %q and %q", round, refs[0].ID, refs[i].ID)
				}
				if !refs[i].Reused {
					fresh++
				}
			}
			var queued []map[string]any
			got := stackSend(t, c, http.MethodGet, "/rest/v1/jobs?select=id&kind=eq.data_export&payload->>user_id=eq."+userID, nil)
			if err := json.Unmarshal(got, &queued); err != nil {
				t.Fatal(err)
			}
			if fresh != 1 || len(queued) != 1 {
				t.Errorf("round %d: %d new exports and %d queue entries, want 1 and 1", round, fresh, len(queued))
			}
			clear()
		}
	})
}

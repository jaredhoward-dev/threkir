package dataexport

import (
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/golang-jwt/jwt/v5"

	"github.com/jaredhoward-dev/threkir/apps/job_worker/internal/supajwt"
)

// A connected app must not be able to export the account (decisions § 3039).
func TestJobs_ConnectorTokenIs403AndEnqueuesNothing(t *testing.T) {
	be := &fakeBackend{}
	srv := &Server{Verifier: supajwt.New(testJWTSecret, "", nil), Backend: be}
	base, teardown := newTestServer(t, srv)
	defer teardown()

	tok, err := jwt.NewWithClaims(jwt.SigningMethodHS256, jwt.MapClaims{
		"sub": "user-A", "exp": time.Now().Add(time.Minute).Unix(), "client_id": "claude",
	}).SignedString([]byte(testJWTSecret))
	if err != nil {
		t.Fatal(err)
	}
	for _, req := range []*http.Request{
		mustReq(t, http.MethodPost, base+"/v1/export/jobs", `{"format":"backup"}`),
		mustReq(t, http.MethodGet, base+"/v1/export/jobs/latest", ""),
	} {
		req.Header.Set("Authorization", "Bearer "+tok)
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		resp.Body.Close()
		if resp.StatusCode != http.StatusForbidden {
			t.Errorf("%s %s = %d, want 403", req.Method, req.URL.Path, resp.StatusCode)
		}
	}
	if len(be.enqueued) != 0 {
		t.Fatalf("enqueued %d jobs for a connector token", len(be.enqueued))
	}
}

func mustReq(t *testing.T, method, url, body string) *http.Request {
	t.Helper()
	req, err := http.NewRequest(method, url, strings.NewReader(body))
	if err != nil {
		t.Fatal(err)
	}
	return req
}

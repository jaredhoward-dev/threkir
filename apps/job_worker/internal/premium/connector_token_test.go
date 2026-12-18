package premium

import (
	"encoding/json"
	"net/http"
	"testing"
	"time"

	"github.com/golang-jwt/jwt/v5"
)

func TestServer_ConnectorTokenIs403BeforeTierLookup(t *testing.T) {
	be := &fakeBackend{tier: "pro"}
	base, teardown := newProServer(t, be)
	defer teardown()

	tok := signTestTokenWith(t, jwt.SigningMethodHS256, jwt.MapClaims{
		"sub": "pro-user", "exp": time.Now().Add(time.Minute).Unix(),
		"role": "mcp_connector", "client_id": "claude",
	}, []byte(testJWTSecret))
	resp := postJSON(t, base, "/v1/premium/vo2max", tok, "{}")
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusForbidden {
		t.Fatalf("connector token = %d, want 403", resp.StatusCode)
	}
	var body map[string]string
	_ = json.NewDecoder(resp.Body).Decode(&body)
	if body["error"] != "connector_token_not_allowed" {
		t.Errorf("error = %q", body["error"])
	}
}

package livehub

import (
	"errors"
	"testing"
	"time"

	"github.com/golang-jwt/jwt/v5"

	"github.com/jaredhoward-dev/threkir/apps/job_worker/internal/supajwt"
)

func signConnectorToken(t *testing.T, sub string) string {
	t.Helper()
	s, err := jwt.NewWithClaims(jwt.SigningMethodHS256, jwt.MapClaims{
		"sub": sub, "exp": time.Now().Add(time.Minute).Unix(),
		"role": "mcp_connector", "client_id": "claude",
	}).SignedString([]byte(testJWTSecret))
	if err != nil {
		t.Fatalf("sign: %v", err)
	}
	return s
}

// A Claude connector token is the owner's identity signed by Auth, so
// without the refusal it could push points into the owner's live run and
// read their private live track (decisions § 3039).
func TestJWTAuthorizer_ConnectorTokenRefusedForEveryAction(t *testing.T) {
	f := &fakeRunMetaFetcher{rows: map[string]*RunMeta{
		"private": {UserID: "user-A", IsPublic: false},
		"public":  {UserID: "user-A", IsPublic: true},
	}}
	a := NewJWTAuthorizer(supajwt.New(testJWTSecret, "", nil), NewHub(), f)
	tok := signConnectorToken(t, "user-A")
	for _, run := range []string{"private", "public"} {
		for _, action := range []AuthAction{ActionPush, ActionSubscribe, ActionSnapshot} {
			err := a.Authorize(reqWith("Bearer "+tok), run, action)
			if !errors.Is(err, supajwt.ErrConnectorToken) {
				t.Errorf("%s %v: err = %v, want ErrConnectorToken", run, action, err)
			}
		}
	}
}

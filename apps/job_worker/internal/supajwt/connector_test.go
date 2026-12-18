package supajwt

import (
	"errors"
	"io/fs"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/golang-jwt/jwt/v5"
)

func signHS256Claims(t *testing.T, secret []byte, claims jwt.MapClaims) string {
	t.Helper()
	s, err := jwt.NewWithClaims(jwt.SigningMethodHS256, claims).SignedString(secret)
	if err != nil {
		t.Fatalf("sign: %v", err)
	}
	return s
}

func TestSubjectRefusesConnectorTokens(t *testing.T) {
	secret := []byte("s3cret")
	v := New(string(secret), "", nil)
	exp := time.Now().Add(time.Hour).Unix()
	cases := map[string]jwt.MapClaims{
		"client_id":          {"sub": "u1", "exp": exp, "role": "authenticated", "client_id": "c-123"},
		"mcp_connector role": {"sub": "u1", "exp": exp, "role": "mcp_connector"},
		"both":               {"sub": "u1", "exp": exp, "role": "mcp_connector", "client_id": "c-123"},
	}
	for name, claims := range cases {
		if _, err := v.Subject(signHS256Claims(t, secret, claims)); !errors.Is(err, ErrConnectorToken) {
			t.Errorf("%s: err = %v, want ErrConnectorToken", name, err)
		}
	}
}

func TestSubjectAcceptsFirstPartySessions(t *testing.T) {
	secret := []byte("s3cret")
	v := New(string(secret), "", nil)
	exp := time.Now().Add(time.Hour).Unix()
	for name, claims := range map[string]jwt.MapClaims{
		"no client_id":    {"sub": "u1", "exp": exp, "role": "authenticated"},
		"empty client_id": {"sub": "u1", "exp": exp, "role": "authenticated", "client_id": ""},
	} {
		if sub, err := v.Subject(signHS256Claims(t, secret, claims)); err != nil || sub != "u1" {
			t.Errorf("%s: sub=%q err=%v", name, sub, err)
		}
	}
}

// A forged connector token must still fail as invalid, never reach the
// connector branch: the refusal is only for tokens Auth actually signed.
func TestSubjectChecksSignatureBeforeConnectorClaims(t *testing.T) {
	v := New("s3cret", "", nil)
	forged := signHS256Claims(t, []byte("other"), jwt.MapClaims{
		"sub": "u1", "exp": time.Now().Add(time.Hour).Unix(), "client_id": "c",
	})
	if _, err := v.Subject(forged); err == nil || errors.Is(err, ErrConnectorToken) {
		t.Fatalf("forged token: err = %v", err)
	}
}

// Every user-token check in this binary must go through Verifier.Subject,
// which is where connector tokens are refused (decisions § 3039). A new
// handler that parses a bearer itself with jwt.Parse would skip it. Outbound
// signing (web push VAPID, FCM) uses jwt.NewWithClaims and is not matched.
func TestNoUserTokenParsingOutsideSupajwt(t *testing.T) {
	root, err := filepath.Abs(filepath.Join("..", ".."))
	if err != nil {
		t.Fatal(err)
	}
	var offenders []string
	scanned := 0
	err = filepath.WalkDir(root, func(path string, d fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if d.IsDir() {
			if d.Name() == "vendor" || strings.HasPrefix(d.Name(), ".") {
				return filepath.SkipDir
			}
			return nil
		}
		if !strings.HasSuffix(path, ".go") || strings.HasSuffix(path, "_test.go") {
			return nil
		}
		if filepath.Dir(path) == filepath.Join(root, "internal", "supajwt") {
			return nil
		}
		b, err := os.ReadFile(path)
		if err != nil {
			return err
		}
		scanned++
		src := string(b)
		for _, call := range []string{"jwt.Parse(", "jwt.ParseWithClaims(", "jwt.NewParser(", ".Keyfunc()"} {
			if strings.Contains(src, call) {
				rel, _ := filepath.Rel(root, path)
				offenders = append(offenders, rel+": "+call)
			}
		}
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	if scanned < 20 {
		t.Fatalf("scanned only %d Go files under %s; the walk is not reaching the worker", scanned, root)
	}
	if len(offenders) > 0 {
		t.Fatalf("verify user tokens with supajwt.Verifier.Subject, which refuses connector tokens:\n  %s",
			strings.Join(offenders, "\n  "))
	}
}

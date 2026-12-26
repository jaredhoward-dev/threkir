package internal

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"log/slog"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
	"time"
)

const (
	refreshTokenRefused = `{"message":"Bad Request","errors":[{"resource":"RefreshToken","field":"refresh_token","code":"invalid"}]}`
	applicationRefused  = `{"message":"Authorization Error","errors":[{"resource":"Application","field":"","code":"invalid"}]}`
)

type stravaRefusalCase struct {
	Name         string `json:"name"`
	Status       int    `json:"status"`
	Body         string `json:"body"`
	GrantRefused bool   `json:"grantRefused"`
	Names        string `json:"names"`
}

func stravaRefusalCases(t *testing.T) []stravaRefusalCase {
	t.Helper()
	raw, err := os.ReadFile(filepath.Join("..", "..", "..", "fixtures", "strava_refresh_refusals.json"))
	if err != nil {
		t.Fatal(err)
	}
	var file struct {
		Cases []stravaRefusalCase `json:"cases"`
	}
	if err := json.Unmarshal(raw, &file); err != nil {
		t.Fatal(err)
	}
	if len(file.Cases) == 0 {
		t.Fatal("the fixture has no cases")
	}
	return file.Cases
}

func TestReadStravaRefreshRefusal_SharedCases(t *testing.T) {
	for _, c := range stravaRefusalCases(t) {
		got := readStravaRefreshRefusal(&HTTPError{StatusCode: c.Status, Body: c.Body})
		if got.GrantRefused != c.GrantRefused || got.Names != c.Names {
			t.Errorf("%s: got %+v, want grantRefused=%t names=%q", c.Name, got, c.GrantRefused, c.Names)
		}
	}
}

// Only a refusal of the refresh token ends a link. Our own bad credentials
// refuse every row of the sweep, so ending links on them would cut everyone off.
func TestTokenRefresh_OnlyARefusedRefreshTokenEndsALink(t *testing.T) {
	be := newFakeBackend()
	be.tokensByUser = map[string]TokenPair{}
	st := &fakeStrava{errsByToken: map[string]error{}}
	want := map[string]bool{}
	for i, c := range stravaRefusalCases(t) {
		user := fmt.Sprintf("user-%d", i)
		be.expiring = append(be.expiring, IntegrationRow{ID: int64(i + 1), UserID: user})
		be.tokensByUser[user] = TokenPair{RefreshToken: "rt-" + user}
		st.errsByToken["rt-"+user] = &HTTPError{StatusCode: c.Status, Body: c.Body}
		if c.GrantRefused {
			want[user] = true
		}
	}
	w := newTokenRefreshWorker(be, st)
	var logged bytes.Buffer
	w.Log = slog.New(slog.NewTextHandler(&logged, nil))
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	if err := w.handleTokenRefresh(ctx, &Job{ID: 1, Kind: "token_refresh"}); err != nil {
		t.Fatal(err)
	}
	ended := be.endedLinks()
	if len(ended) != len(want) {
		t.Errorf("ended %d links, want %d", len(ended), len(want))
	}
	for _, user := range ended {
		if !want[user] {
			t.Errorf("ended %s", user)
		}
	}
	if !strings.Contains(logged.String(), "level=ERROR") || !strings.Contains(logged.String(), "STRAVA_CLIENT_SECRET") {
		t.Errorf("the refused credentials were not reported: %s", logged.String())
	}
	if strings.Contains(logged.String(), "abc=123") || strings.Contains(logged.String(), "rt-user") {
		t.Errorf("a value reached the log: %s", logged.String())
	}
}

// Only a refusal is recorded: a throttle or an outage must not take a healthy
// link out of a day of sweeps (decisions § 3366).
func TestTokenRefresh_OnlyAKeptRefusalBacksALinkOff(t *testing.T) {
	be := newFakeBackend()
	be.tokensByUser = map[string]TokenPair{}
	st := &fakeStrava{errsByToken: map[string]error{}}
	answers := map[string]*HTTPError{
		"unnamed":   {StatusCode: 400, Body: "{}"},
		"ours":      {StatusCode: 401, Body: applicationRefused},
		"throttled": {StatusCode: 429, Body: "{}"},
		"timed-out": {StatusCode: 408},
		"down":      {StatusCode: 503},
	}
	for user, answer := range answers {
		be.expiring = append(be.expiring, IntegrationRow{UserID: user})
		be.tokensByUser[user] = TokenPair{RefreshToken: "rt-" + user}
		st.errsByToken["rt-"+user] = answer
	}
	w := newTokenRefreshWorker(be, st)
	if err := w.handleTokenRefresh(context.Background(), &Job{ID: 1, Kind: "token_refresh"}); err != nil {
		t.Fatal(err)
	}
	got := map[string]refusalCall{}
	for _, c := range be.refusalCalls {
		got[c.UserID] = c
	}
	want := map[string]refusalCall{
		"unnamed": {"unnamed", "strava", "rt-unnamed", false, true},
		"ours":    {"ours", "strava", "rt-ours", false, true},
	}
	if !reflect.DeepEqual(got, want) {
		t.Errorf("recorded %+v, want %+v", got, want)
	}
}

// Another refresh stores a new pair while Strava is refusing the old token.
func TestTokenRefresh_ARefusalOfAReplacedTokenLeavesTheLinkAlone(t *testing.T) {
	for _, body := range []string{refreshTokenRefused, "{}"} {
		be := newFakeBackend()
		be.expiring = []IntegrationRow{{ID: 1, UserID: "alice"}}
		be.tokensByUser = map[string]TokenPair{"alice": {RefreshToken: "rt-old"}}
		st := &fakeStrava{errsByToken: map[string]error{"rt-old": &HTTPError{StatusCode: 400, Body: body}}}
		st.refreshHook = func() {
			be.mu.Lock()
			defer be.mu.Unlock()
			be.tokensByUser["alice"] = TokenPair{RefreshToken: "rt-new"}
		}
		w := newTokenRefreshWorker(be, st)
		var logged bytes.Buffer
		w.Log = slog.New(slog.NewTextHandler(&logged, nil))
		if err := w.handleTokenRefresh(context.Background(), &Job{ID: 1, Kind: "token_refresh"}); err != nil {
			t.Fatal(err)
		}
		if len(be.refusalCalls) != 1 || be.refusalCalls[0].RefusedToken != "rt-old" || be.refusalCalls[0].Recorded {
			t.Errorf("%s: refusals = %+v, want the old token judged and nothing written", body, be.refusalCalls)
		}
		for _, bad := range []string{"level=ERROR", "marked disconnected", "rt-old", "rt-new"} {
			if strings.Contains(logged.String(), bad) {
				t.Errorf("%s: %q in the log: %s", body, bad, logged.String())
			}
		}
	}
}

func TestTokenRefresh_ARefusalThatCannotBeRecordedEndsNothing(t *testing.T) {
	be := newFakeBackend()
	be.refusalErr = &HTTPError{StatusCode: 404}
	be.expiring = []IntegrationRow{{ID: 1, UserID: "alice"}}
	be.tokensByUser = map[string]TokenPair{"alice": {RefreshToken: "rt-alice"}}
	st := &fakeStrava{errsByToken: map[string]error{"rt-alice": &HTTPError{StatusCode: 400, Body: refreshTokenRefused}}}
	w := newTokenRefreshWorker(be, st)
	var logged bytes.Buffer
	w.Log = slog.New(slog.NewTextHandler(&logged, nil))
	if err := w.handleTokenRefresh(context.Background(), &Job{ID: 1, Kind: "token_refresh"}); err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(logged.String(), "refusal not recorded") || !strings.Contains(logged.String(), "disconnected=0") {
		t.Errorf("log = %s", logged.String())
	}
}

func TestTokenRefresh_WithoutCredentialsNothingIsReadOrEnded(t *testing.T) {
	be := newFakeBackend()
	be.expiring = []IntegrationRow{{ID: 1, UserID: "alice"}}
	be.tokensByUser = map[string]TokenPair{"alice": {RefreshToken: "rt-alice"}}
	w := newTokenRefreshWorker(be, nil)
	err := w.handleTokenRefresh(context.Background(), &Job{ID: 1, Kind: "token_refresh"})
	if err == nil || !strings.Contains(err.Error(), "STRAVA_CLIENT_ID") {
		t.Errorf("err = %v, want the missing credentials named", err)
	}
	if len(be.fetchExpiringWindows) != 0 || len(be.refusalCalls) != 0 {
		t.Errorf("read %d sweeps and ended %d links, want none", len(be.fetchExpiringWindows), len(be.refusalCalls))
	}
}

func TestNewStravaClient_BlankCredentialsAreNoClient(t *testing.T) {
	for _, c := range [][2]string{{"", ""}, {"1", ""}, {"", "fake"}, {" ", "fake"}, {"1", "\n"}} {
		if NewStravaClient(c[0], c[1], nil) != nil {
			t.Errorf("%q is a client", c)
		}
	}
	if got := NewStravaClient(" 1\n", "fake\n", nil); got == nil || got.ClientID != "1" || got.ClientSecret != "fake" {
		t.Errorf("got %+v, want the credentials without their padding", got)
	}
}

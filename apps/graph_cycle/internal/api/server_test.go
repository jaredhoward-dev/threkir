package api

import (
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"slices"
	"strings"
	"testing"

	"github.com/jaredhoward-dev/threkir/apps/graph_cycle/internal/graph"
)

// testServer builds a 9×9 grid foot graph (loop-rich) behind the API. The
// graph package's exported Build path needs a PBF, so the API tests lean on the
// in-process search over a hand-built graph via a tiny exported test seam.
func testServer(t *testing.T) (*Server, float64, float64) {
	t.Helper()
	g, stats := graph.BuildTestGrid(9, 9, 100, 40.0, -77.0)
	cLat := 40.0 + 4*0.000898 // ~4 cells north; approximate, only used as a query point
	cLng := -77.0 + 4*0.001173
	return New(g, stats, slog.New(slog.NewTextHandler(io.Discard, nil))), cLat, cLng
}

func do(t *testing.T, s *Server, method, target, body string) *httptest.ResponseRecorder {
	t.Helper()
	mux := http.NewServeMux()
	s.RegisterRoutes(mux)
	req := httptest.NewRequest(method, target, strings.NewReader(body))
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, req)
	return rec
}

func TestHealth(t *testing.T) {
	s, _, _ := testServer(t)
	rec := do(t, s, http.MethodGet, "/health", "")
	if rec.Code != http.StatusOK {
		t.Fatalf("health status = %d", rec.Code)
	}
	var body map[string]any
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatal(err)
	}
	if body["status"] != "ok" {
		t.Fatalf("health body = %v", body)
	}
	if body["nodes"].(float64) <= 0 {
		t.Fatalf("health nodes = %v, want > 0", body["nodes"])
	}
}

func TestCycleHappyPath(t *testing.T) {
	s, cLat, cLng := testServer(t)
	body := `{"start":{"lat":` + ftoa(cLat) + `,"lng":` + ftoa(cLng) + `},"targetDistanceM":800}`
	rec := do(t, s, http.MethodPost, "/cycle", body)
	if rec.Code != http.StatusOK {
		t.Fatalf("cycle status = %d body=%s", rec.Code, rec.Body.String())
	}
	var body2 struct {
		Found       bool         `json:"found"`
		Coordinates [][2]float64 `json:"coordinates"`
		DistanceM   float64      `json:"distanceM"`
		AreaEff     float64      `json:"areaEfficiency"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &body2); err != nil {
		t.Fatal(err)
	}
	if !body2.Found {
		t.Fatal("expected found=true in a dense grid")
	}
	if len(body2.Coordinates) < 4 {
		t.Fatalf("coords len = %d", len(body2.Coordinates))
	}
	if body2.DistanceM < 600 || body2.DistanceM > 1000 {
		t.Fatalf("distance = %.0f, want ~800", body2.DistanceM)
	}
	// Wire order is [lng, lat].
	if body2.Coordinates[0][0] > 0 {
		t.Fatalf("first coord lng = %v, expected negative (around -77)", body2.Coordinates[0][0])
	}
}

func TestCycleLoopPoor(t *testing.T) {
	g, stats := graph.BuildTestLine(30, 100, 40.0, -77.0)
	s := New(g, stats, slog.New(slog.NewTextHandler(io.Discard, nil)))
	body := `{"start":{"lat":40.0,"lng":-77.0},"targetDistanceM":1000}`
	rec := do(t, s, http.MethodPost, "/cycle", body)
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d", rec.Code)
	}
	var body2 struct {
		Found bool `json:"found"`
	}
	_ = json.Unmarshal(rec.Body.Bytes(), &body2)
	if body2.Found {
		t.Fatal("line graph must report found=false (loop-poor)")
	}
}

// splitServer builds the attributed lattice: one half arterial, the other
// foot-first and green, so a preference has something to steer onto.
func splitServer(t *testing.T) (*Server, float64, float64) {
	t.Helper()
	g, stats := graph.BuildTestSplitGrid(9, 9, 100, 40.0, -77.0, true)
	return New(g, stats, slog.New(slog.NewTextHandler(io.Discard, nil))),
		40.0 + 4*0.000898, -77.0 + 4*0.001173
}

type cycleBody struct {
	Found             bool    `json:"found"`
	DistanceM         float64 `json:"distanceM"`
	PreferenceApplied string  `json:"preferenceApplied"`
	PreferenceShare   float64 `json:"preferenceShare"`
}

func TestCycleReportsTheHonouredPreference(t *testing.T) {
	s, cLat, cLng := splitServer(t)
	for _, pref := range []string{"quiet", "scenic"} {
		body := `{"start":{"lat":` + ftoa(cLat) + `,"lng":` + ftoa(cLng) + `},"targetDistanceM":800,"preference":"` + pref + `"}`
		rec := do(t, s, http.MethodPost, "/cycle", body)
		if rec.Code != http.StatusOK {
			t.Fatalf("%s: status = %d body=%s", pref, rec.Code, rec.Body.String())
		}
		var got cycleBody
		if err := json.Unmarshal(rec.Body.Bytes(), &got); err != nil {
			t.Fatal(err)
		}
		if !got.Found {
			t.Fatalf("%s: expected a loop", pref)
		}
		if got.PreferenceApplied != pref {
			t.Fatalf("%s: preferenceApplied = %q", pref, got.PreferenceApplied)
		}
		if got.PreferenceShare < 0 || got.PreferenceShare > 1 {
			t.Fatalf("%s: preferenceShare = %v, want 0..1", pref, got.PreferenceShare)
		}
	}
}

func TestCycleQuietStrictIsReported(t *testing.T) {
	// The plain grid is all residential, so a strict loop exists and every
	// metre of it is quiet.
	s, cLat, cLng := testServer(t)
	body := `{"start":{"lat":` + ftoa(cLat) + `,"lng":` + ftoa(cLng) + `},"targetDistanceM":800,"preference":"quiet_strict"}`
	rec := do(t, s, http.MethodPost, "/cycle", body)
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d body=%s", rec.Code, rec.Body.String())
	}
	var got cycleBody
	if err := json.Unmarshal(rec.Body.Bytes(), &got); err != nil {
		t.Fatal(err)
	}
	if !got.Found || got.PreferenceApplied != "quiet_strict" || got.PreferenceShare != 1 {
		t.Fatalf("found=%v preferenceApplied=%q preferenceShare=%v, want a wholly quiet strict loop",
			got.Found, got.PreferenceApplied, got.PreferenceShare)
	}
}

func cycleRaw(t *testing.T, s *Server, lat, lng, target float64, pref string) map[string]any {
	t.Helper()
	body, err := json.Marshal(map[string]any{
		"start": map[string]float64{"lat": lat, "lng": lng}, "targetDistanceM": target, "preference": pref,
	})
	if err != nil {
		t.Fatal(err)
	}
	rec := do(t, s, http.MethodPost, "/cycle", string(body))
	if rec.Code != http.StatusOK {
		t.Fatalf("%s: status = %d body=%s", pref, rec.Code, rec.Body.String())
	}
	var raw map[string]any
	if err := json.Unmarshal(rec.Body.Bytes(), &raw); err != nil {
		t.Fatal(err)
	}
	return raw
}

func quietServer(g *graph.Graph, stats graph.Stats) *Server {
	return New(g, stats, slog.New(slog.NewTextHandler(io.Discard, nil)))
}

func TestCycleQuietStrictListsItsCrossings(t *testing.T) {
	s := quietServer(graph.BuildTestArterialGrid(9, 9, 5, 100, 40.0, -77.0))
	listed := 0
	for _, target := range []float64{400, 800, 1200, 1600, 2000, 2400} {
		raw := cycleRaw(t, s, 40.0+4*0.000898, -77.0+4*0.001173, target, "quiet_strict")
		if raw["preferenceApplied"] != "quiet_strict" {
			continue
		}
		crossings, ok := raw["crossings"].([]any)
		if !ok {
			t.Fatalf("target %.0f: crossings = %v, want an array even when empty", target, raw["crossings"])
		}
		for _, c := range crossings {
			m := c.(map[string]any)
			p := m["point"].([]any)
			if m["roadName"] != "Mill Road" || m["roadClass"] != "secondary" || m["control"] != "signal" || p[0].(float64) > 0 {
				t.Fatalf("target %.0f: crossing = %v, want the signalled one on Mill Road at [lng, lat]", target, m)
			}
			listed++
		}
		if share, ok := raw["runOnceShare"].(float64); !ok || share < 0 || share > 1 {
			t.Fatalf("target %.0f: runOnceShare = %v", target, raw["runOnceShare"])
		}
		if _, ok := raw["turnArounds"].(float64); !ok {
			t.Fatalf("target %.0f: turnArounds = %v", target, raw["turnArounds"])
		}
		if _, ok := raw["strictFallbackReason"]; ok {
			t.Fatalf("target %.0f: a served strict loop names a fallback reason", target)
		}
	}
	if listed == 0 {
		t.Fatal("no served loop listed a crossing")
	}
}

func TestCycleQuietStrictNamesWhyItFellBack(t *testing.T) {
	split := quietServer(graph.BuildTestSplitGrid(9, 9, 100, 40.0, -77.0, true))
	line := quietServer(graph.BuildTestLine(30, 100, 40.0, -77.0))
	for _, c := range []struct {
		name   string
		s      *Server
		found  bool
		reason string
	}{
		{"start among arterials", split, true, "start_not_quiet"},
		// Said even when there is no loop of any kind to serve.
		{"no loop at all", line, false, "distance"},
	} {
		raw := cycleRaw(t, c.s, 40.0, -77.0, 800, "quiet_strict")
		if raw["found"] != c.found || raw["strictFallbackReason"] != c.reason {
			t.Fatalf("%s: found=%v reason=%v, want %v %q", c.name, raw["found"], raw["strictFallbackReason"], c.found, c.reason)
		}
		for _, f := range []string{"crossings", "runOnceShare", "turnArounds", "preferenceApplied", "largestQuietLoop"} {
			if _, ok := raw[f]; ok {
				t.Fatalf("%s: %s present with no strict loop to describe", c.name, f)
			}
		}
	}
}

func TestCycleQuietStrictOffersAShorterLoopAsShorter(t *testing.T) {
	// The whole map is 300 m square: 24 blocks of quiet street, and no loop
	// anywhere near 4 km.
	s := quietServer(graph.BuildTestGrid(4, 4, 100, 40.0, -77.0))
	raw := cycleRaw(t, s, 40.0, -77.0, 4000, "quiet_strict")
	if m, ok := raw["quietNetworkM"].(float64); !ok || m < 2390 || m > 2410 {
		t.Fatalf("quietNetworkM = %v, want 2400", raw["quietNetworkM"])
	}
	if _, ok := raw["quietNetworkCapped"]; ok {
		t.Fatal("quietNetworkCapped on a network measured in full")
	}
	offer, ok := raw["largestQuietLoop"].(map[string]any)
	if !ok || raw["strictFallbackReason"] != "distance" {
		t.Fatalf("largestQuietLoop = %v reason = %v", raw["largestQuietLoop"], raw["strictFallbackReason"])
	}
	d, short := offer["distanceM"].(float64), offer["shortfallM"].(float64)
	if short <= 0 || d+short < 3999.9 || d+short > 4000.1 {
		t.Fatalf("distanceM = %v shortfallM = %v, want them to make up the 4000 m asked", d, short)
	}
	if _, ok := offer["crossings"].([]any); !ok {
		t.Fatalf("crossings = %v, want an array even when empty", offer["crossings"])
	}
	for _, f := range []string{"coordinates", "areaEfficiency", "runOnceShare", "turnArounds"} {
		if offer[f] == nil {
			t.Fatalf("largestQuietLoop has no %s: %v", f, offer)
		}
	}
	if _, ok := raw["preferenceApplied"]; ok {
		t.Fatal("a 4 km ask was called honoured")
	}

	served := cycleRaw(t, s, 40.0, -77.0, 800, "quiet_strict")
	if served["preferenceApplied"] != "quiet_strict" || served["quietNetworkM"] == nil || served["largestQuietLoop"] != nil {
		t.Fatalf("800 m ask = %v, want a served loop, its network and no offer", served)
	}
}

func TestCycleQuietStrictSaysWhenALoopIsPadded(t *testing.T) {
	// A 1200 m ring with two 290 m dead ends: 2360 m with both.
	s := quietServer(graph.BuildTestSpurRing(40.0, -77.0, 290, 60, 290))
	raw := cycleRaw(t, s, 40.0, -77.0, 2350, "quiet_strict")
	pad, ok := raw["padding"].(map[string]any)
	if !ok || raw["preferenceApplied"] != "quiet_strict" || raw["largestQuietLoop"] != nil {
		t.Fatalf("response = %v, want a padded strict loop", raw)
	}
	if pad["spurs"] != 2.0 || pad["spurs"] != raw["turnArounds"] {
		t.Fatalf("spurs = %v turnArounds = %v, want 2 of each", pad["spurs"], raw["turnArounds"])
	}
	twice, want := pad["runTwiceM"].(float64), raw["distanceM"].(float64)*(1-raw["runOnceShare"].(float64))/2
	if twice < 575 || twice > 585 || twice-want > 0.01 || want-twice > 0.01 {
		t.Fatalf("runTwiceM = %v, want 580 and to agree with runOnceShare (%v)", twice, want)
	}

	if served := cycleRaw(t, s, 40.0, -77.0, 1200, "quiet_strict"); served["preferenceApplied"] != "quiet_strict" || served["padding"] != nil {
		t.Fatalf("1200 m ask = %v, want the ring with no padding", served)
	}

	offer, ok := cycleRaw(t, s, 40.0, -77.0, 5000, "quiet_strict")["largestQuietLoop"].(map[string]any)
	if !ok || offer["padding"] == nil || offer["distanceM"].(float64) < 2300 {
		t.Fatalf("5 km offer = %v, want the padded 2360 m loop marked as padded", offer)
	}
}

func TestCycleQuietStrictSaysWhenTheNetworkIsLongerThanMeasured(t *testing.T) {
	// 34 streets of 3.3 km each way: 224 km, past the 200 km the measurement
	// stops at.
	s := quietServer(graph.BuildTestGrid(34, 34, 100, 40.0, -77.0))
	raw := cycleRaw(t, s, 40.0, -77.0, 400, "quiet_strict")
	if raw["quietNetworkM"] != 200_000.0 || raw["quietNetworkCapped"] != true {
		t.Fatalf("quietNetworkM = %v quietNetworkCapped = %v, want 200000 and true", raw["quietNetworkM"], raw["quietNetworkCapped"])
	}
}

func TestCycleSoftModesCarryNoStrictFields(t *testing.T) {
	arterial := quietServer(graph.BuildTestArterialGrid(9, 9, 5, 100, 40.0, -77.0))
	line := quietServer(graph.BuildTestLine(30, 100, 40.0, -77.0))
	allowed := map[string]bool{
		"found": true, "largestClean": true, "coordinates": true, "distanceM": true,
		"areaEfficiency": true, "preferenceApplied": true, "preferenceShare": true,
	}
	for _, s := range []*Server{arterial, line} {
		for _, pref := range []string{"", "quiet", "scenic", "cul_de_sac"} {
			raw := cycleRaw(t, s, 40.0, -77.0, 800, pref)
			for k := range raw {
				if !allowed[k] {
					t.Errorf("preference %q: response gained %q", pref, k)
				}
			}
		}
	}
}

func TestCycleCulDeSacIsReported(t *testing.T) {
	g, stats := graph.BuildTestStubGrid(9, 9, 100, 40.0, -77.0, 0.4)
	s := New(g, stats, slog.New(slog.NewTextHandler(io.Discard, nil)))
	body := `{"start":{"lat":` + ftoa(40.0+4*0.000898) + `,"lng":` + ftoa(-77.0+4*0.001173) + `},"targetDistanceM":1200,"preference":"cul_de_sac"}`
	rec := do(t, s, http.MethodPost, "/cycle", body)
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d body=%s", rec.Code, rec.Body.String())
	}
	var got cycleBody
	if err := json.Unmarshal(rec.Body.Bytes(), &got); err != nil {
		t.Fatal(err)
	}
	if got.PreferenceApplied != "cul_de_sac" || got.PreferenceShare <= 0 {
		t.Fatalf("applied = %q share = %v", got.PreferenceApplied, got.PreferenceShare)
	}
}

func TestCycleCulDeSacOmittedWhenNoSpurWasSpliced(t *testing.T) {
	// The plain lattice has no dead end to splice, so the ask went unhonoured.
	// The web client shows its "not applied" note by comparing applied against
	// asked and never reads the share, so a zero share reported alongside
	// "cul_de_sac" tells the runner they got spurs they did not get.
	s, cLat, cLng := testServer(t)
	body := `{"start":{"lat":` + ftoa(cLat) + `,"lng":` + ftoa(cLng) + `},"targetDistanceM":1200,"preference":"cul_de_sac"}`
	rec := do(t, s, http.MethodPost, "/cycle", body)
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d body=%s", rec.Code, rec.Body.String())
	}
	var raw map[string]any
	if err := json.Unmarshal(rec.Body.Bytes(), &raw); err != nil {
		t.Fatal(err)
	}
	if found, _ := raw["found"].(bool); !found {
		t.Fatal("expected a loop on a dense lattice")
	}
	if _, ok := raw["preferenceApplied"]; ok {
		t.Fatalf("preferenceApplied = %v on a graph with no dead ends", raw["preferenceApplied"])
	}
	if _, ok := raw["preferenceShare"]; ok {
		t.Fatal("preferenceShare must be absent alongside an absent preferenceApplied")
	}
}

func TestCycleUnrecognisedPreferenceIsDropped(t *testing.T) {
	// A stale or garbled knob must never be a 400, and must serve exactly what
	// an unpreferenced request serves.
	s, cLat, cLng := splitServer(t)
	start := `{"start":{"lat":` + ftoa(cLat) + `,"lng":` + ftoa(cLng) + `},"targetDistanceM":800`
	plain := do(t, s, http.MethodPost, "/cycle", start+`}`)
	if plain.Code != http.StatusOK {
		t.Fatalf("plain status = %d", plain.Code)
	}
	for _, pref := range []string{`""`, `"banana"`, `"QUIET"`, `"cul-de-sac"`, `null`} {
		rec := do(t, s, http.MethodPost, "/cycle", start+`,"preference":`+pref+`}`)
		if rec.Code != http.StatusOK {
			t.Fatalf("%s: status = %d, want 200", pref, rec.Code)
		}
		if rec.Body.String() != plain.Body.String() {
			t.Fatalf("%s: response differs from an unpreferenced request", pref)
		}
	}
	// The degrade covers every string the field can carry. A non-string is a
	// JSON type error like any other malformed body, and the README says so.
	for _, pref := range []string{`123`, `[]`, `{}`, `true`} {
		rec := do(t, s, http.MethodPost, "/cycle", start+`,"preference":`+pref+`}`)
		if rec.Code != http.StatusBadRequest {
			t.Fatalf("%s: status = %d, want 400", pref, rec.Code)
		}
	}
}

func TestCycleLoopPoorOmitsThePreference(t *testing.T) {
	g, stats := graph.BuildTestLine(30, 100, 40.0, -77.0)
	s := New(g, stats, slog.New(slog.NewTextHandler(io.Discard, nil)))
	body := `{"start":{"lat":40.0,"lng":-77.0},"targetDistanceM":1000,"preference":"quiet"}`
	rec := do(t, s, http.MethodPost, "/cycle", body)
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d", rec.Code)
	}
	var raw map[string]any
	if err := json.Unmarshal(rec.Body.Bytes(), &raw); err != nil {
		t.Fatal(err)
	}
	if _, ok := raw["preferenceApplied"]; ok {
		t.Fatal("a loop that was never served must not report a preference")
	}
	if _, ok := raw["preferenceShare"]; ok {
		t.Fatal("preferenceShare must be absent alongside an absent preferenceApplied")
	}
}

func TestCycleValidation(t *testing.T) {
	s, _, _ := testServer(t)
	cases := []struct {
		name, body string
	}{
		{"empty body", ``},
		{"bad json", `{`},
		{"unknown field", `{"start":{"lat":40,"lng":-77},"targetDistanceM":800,"x":1}`},
		{"nan target via missing", `{"start":{"lat":40,"lng":-77}}`},
		{"zero target", `{"start":{"lat":40,"lng":-77},"targetDistanceM":0}`},
		{"absurd target", `{"start":{"lat":40,"lng":-77},"targetDistanceM":99999999}`},
		{"out-of-range lat", `{"start":{"lat":120,"lng":-77},"targetDistanceM":800}`},
	}
	for _, c := range cases {
		rec := do(t, s, http.MethodPost, "/cycle", c.body)
		if rec.Code != http.StatusBadRequest {
			t.Errorf("%s: status = %d, want 400", c.name, rec.Code)
		}
	}
}

func TestCycleMethodNotAllowed(t *testing.T) {
	s, _, _ := testServer(t)
	rec := do(t, s, http.MethodGet, "/cycle", "")
	if rec.Code != http.StatusMethodNotAllowed {
		t.Fatalf("status = %d, want 405", rec.Code)
	}
}

func TestRoute(t *testing.T) {
	s, _, _ := testServer(t)
	body := `{"from":{"lat":40.0,"lng":-77.0},"to":{"lat":40.003592,"lng":-77.004692}}`
	rec := do(t, s, http.MethodPost, "/route", body)
	if rec.Code != http.StatusOK {
		t.Fatalf("route status = %d", rec.Code)
	}
	var body2 struct {
		Found     bool    `json:"found"`
		DistanceM float64 `json:"distanceM"`
	}
	_ = json.Unmarshal(rec.Body.Bytes(), &body2)
	if !body2.Found || body2.DistanceM <= 0 {
		t.Fatalf("route found=%v dist=%.0f", body2.Found, body2.DistanceM)
	}
}

func TestNearest(t *testing.T) {
	s, _, _ := testServer(t)
	rec := do(t, s, http.MethodGet, "/nearest?lat=40.0&lng=-77.0", "")
	if rec.Code != http.StatusOK {
		t.Fatalf("nearest status = %d", rec.Code)
	}
	var body struct {
		Found bool `json:"found"`
	}
	_ = json.Unmarshal(rec.Body.Bytes(), &body)
	if !body.Found {
		t.Fatal("nearest should find a node")
	}

	rec = do(t, s, http.MethodGet, "/nearest?lat=abc&lng=-77.0", "")
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("bad nearest status = %d, want 400", rec.Code)
	}
}

func ftoa(f float64) string {
	return strings.TrimRight(strings.TrimRight(strconvFmt(f), "0"), ".")
}

func strconvFmt(f float64) string {
	b, _ := json.Marshal(f)
	return string(b)
}

func townCycle(t *testing.T, body string) (*httptest.ResponseRecorder, map[string]any) {
	t.Helper()
	s := quietServer(graph.BuildTestConnectorTown(40.0, -77.0))
	rec := do(t, s, http.MethodPost, "/cycle", `{"start":{"lat":40.000898,"lng":-77},"targetDistanceM":1600,`+body+`}`)
	var raw map[string]any
	if rec.Code == http.StatusOK {
		if err := json.Unmarshal(rec.Body.Bytes(), &raw); err != nil {
			t.Fatal(err)
		}
	}
	return rec, raw
}

func TestCycleQuietStrictReportsAllowedStreets(t *testing.T) {
	_, raw := townCycle(t, `"preference":"quiet_strict","allowedStreets":[" elm street","Oak Avenue","Birch Lane"]`)
	if raw["preferenceApplied"] != "quiet_strict" {
		t.Fatalf("preferenceApplied = %v, want the loop through the allowed connectors: %v", raw["preferenceApplied"], raw)
	}
	used, _ := raw["allowedStreetsUsed"].([]any)
	if len(used) != 2 || !slices.Contains(used, any(" elm street")) || !slices.Contains(used, any("Oak Avenue")) {
		t.Fatalf("allowedStreetsUsed = %v, want both names as sent", raw["allowedStreetsUsed"])
	}
	if missing, _ := raw["allowedStreetsNotFound"].([]any); len(missing) != 1 || missing[0] != "Birch Lane" {
		t.Fatalf("allowedStreetsNotFound = %v, want Birch Lane", raw["allowedStreetsNotFound"])
	}
	if raw["quietNetworkM"].(float64) < 1990 {
		t.Fatalf("quietNetworkM = %v, want the allowed streets and the far block counted", raw["quietNetworkM"])
	}
	for _, c := range raw["crossings"].([]any) {
		if c.(map[string]any)["roadName"] != "Main Road" {
			t.Fatalf("crossing = %v, want only Main Road listed", c)
		}
	}
}

func TestCycleAllowedStreetsAreOmittedWhenNoneApply(t *testing.T) {
	for _, body := range []string{
		`"preference":"quiet_strict"`,
		`"preference":"quiet_strict","allowedStreets":null`,
		`"preference":"quiet_strict","allowedStreets":[]`,
		`"preference":"quiet","allowedStreets":["Elm Street","Birch Lane"]`,
		`"allowedStreets":["Elm Street"]`,
	} {
		rec, raw := townCycle(t, body)
		if rec.Code != http.StatusOK {
			t.Fatalf("%s: status = %d", body, rec.Code)
		}
		if raw["preferenceApplied"] == "quiet_strict" {
			t.Errorf("%s: a 1600 m strict loop was served with no street allowed", body)
		}
		for _, key := range []string{"allowedStreetsUsed", "allowedStreetsNotFound"} {
			if _, ok := raw[key]; ok {
				t.Errorf("%s: response carries %s", body, key)
			}
		}
	}
}

func TestCycleAllowedStreetsValidation(t *testing.T) {
	long := strings.Repeat("é", 81)
	for _, c := range []struct{ name, streets string }{
		{"four names", `["a","b","c","d"]`},
		{"a number", `["Elm Street",7]`},
		{"a null name", `[null]`},
		{"not an array", `"Elm Street"`},
		{"an object", `{"name":"Elm Street"}`},
		{"an empty name", `[""]`},
		{"a blank name", `["   "]`},
		{"an over-long name", `["` + long + `"]`},
	} {
		for _, pref := range []string{"quiet_strict", "quiet"} {
			rec, _ := townCycle(t, `"preference":"`+pref+`","allowedStreets":`+c.streets)
			if rec.Code != http.StatusBadRequest {
				t.Errorf("%s under %s: status = %d, want 400", c.name, pref, rec.Code)
			}
		}
	}
	rec, _ := townCycle(t, `"preference":"quiet_strict","allowedStreets":["  `+strings.Repeat("é", 80)+`  ","b","c"]`)
	if rec.Code != http.StatusOK {
		t.Errorf("three names of 80 characters: status = %d, want 200", rec.Code)
	}
}

func TestCycleAllowedStreetsFieldsArePresentWhenNamesWereSent(t *testing.T) {
	s := quietServer(graph.BuildTestConnectorTown(40.0, -77.0))
	post := func(target string) string {
		rec := do(t, s, http.MethodPost, "/cycle",
			`{"start":{"lat":40.000898,"lng":-77},"targetDistanceM":`+target+`,"preference":"quiet_strict","allowedStreets":["Elm Street"]}`)
		if rec.Code != http.StatusOK {
			t.Fatalf("target %s: status = %d", target, rec.Code)
		}
		return rec.Body.String()
	}

	unused := post("800")
	for _, want := range []string{`"preferenceApplied":"quiet_strict"`, `"allowedStreetsUsed":[]`, `"allowedStreetsNotFound":[]`} {
		if !strings.Contains(unused, want) {
			t.Errorf("found but not run along: body lacks %s: %s", want, unused)
		}
	}

	unserved := post("9000")
	if strings.Contains(unserved, `"preferenceApplied":"quiet_strict"`) {
		t.Fatalf("a 9 km strict loop was served from a 1.8 km network: %s", unserved)
	}
	if !strings.Contains(unserved, `"allowedStreetsNotFound":[]`) {
		t.Errorf("strict not served: body lacks an empty allowedStreetsNotFound: %s", unserved)
	}
	if strings.Contains(unserved, `"allowedStreetsUsed"`) {
		t.Errorf("strict not served: body names streets a loop it did not serve used: %s", unserved)
	}
}

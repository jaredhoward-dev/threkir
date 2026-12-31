package graph

import (
	"context"
	"math"
	"slices"
	"testing"
)

func townNode(t *testing.T, g *Graph, x, y float64) int32 {
	t.Helper()
	n, ok := g.NearestNode(40.0+metresToDegLat(y), -77.0+metresToDegLng(x, 40.0))
	if !ok {
		t.Fatalf("no node near (%v, %v)", x, y)
	}
	return n
}

func connectorTown() *Graph {
	g, _ := BuildTestConnectorTown(40.0, -77.0)
	return g
}

func TestAllowedStreetIsTravelledWithoutSpendingACrossing(t *testing.T) {
	g := connectorTown()
	west, mid, east := townNode(t, g, 200, 0), townNode(t, g, 300, 0), townNode(t, g, 400, 0)

	if p, _ := strictPath(g, west, east, strictNoCap); p != nil {
		t.Fatalf("strict reached the east block by %v with nothing allowed", p)
	}
	view, matched := g.allowing([]string{"Elm Street"})
	if !matched[0] || view == g {
		t.Fatal("Elm Street matched no busy road")
	}
	p, used := strictPath(view, west, east, strictMaxCrossings)
	if !slices.Equal(p, []int32{west, mid, east}) {
		t.Fatalf("path = %v, want along Elm Street %v", p, []int32{west, mid, east})
	}
	if used != 1 {
		t.Fatalf("crossings = %d, want 1: Main Road, and none for Elm Street itself", used)
	}
	if got := view.crossingAt(mid); got.RoadName != "Main Road" || got.RoadClass != "secondary" || got.Control != ControlSignal {
		t.Fatalf("crossing = %+v, want Main Road, secondary, at its mapped signal", got)
	}
	both, _ := g.allowing([]string{"Oak Avenue"})
	if got := both.crossingAt(townNode(t, g, 300, 200)); got.RoadName != "Main Road" || got.Control != ControlNoneMapped {
		t.Fatalf("crossing = %+v, want Main Road with no control claimed where none is mapped", got)
	}
	if view.busyNode(west) || !g.busyNode(west) || g.allowed != nil {
		t.Fatal("allowing a street changed the built graph, or left its end a busy node in the view")
	}
}

// crosswalkTown is one junction of Elm Street, a tertiary running east to west,
// with Main Road, a secondary running north to south, and a crosswalk over the
// named arm 20 m from it. With quietLanes two quiet streets meet there as well.
func crosswalkTown(crosswalkOver string, quietLanes bool) *Graph {
	at := map[int64][2]float64{
		0: {0, 0}, 1: {-100, 0}, 2: {100, 0}, 3: {0, -100}, 4: {0, 100},
		5: {20, 0}, 6: {0, 20}, 7: {-70, -70}, 8: {70, 70},
	}
	coords := map[int64]Coord{}
	for id, p := range at {
		coords[id] = Coord{Lat: 40.0 + metresToDegLat(p[1]), Lng: -77.0 + metresToDegLng(p[0], 40.0)}
	}
	ways := []footWay{
		{class: classArterial, road: busyClassRank("tertiary"), name: 1, nodes: []int64{1, 0, 5, 2}},
		{class: classArterial, road: busyClassRank("secondary"), name: 2, nodes: []int64{3, 0, 6, 4}},
	}
	if quietLanes {
		ways = append(ways, footWay{class: classResidential, nodes: []int64{7, 0, 8}})
	}
	marked := map[string]int64{"Elm Street": 5, "Main Road": 6}[crosswalkOver]
	return assemble(ways, coords, newGreenGrid(nil), crossingNotes{
		controls: map[int64]ctlBits{marked: ctlMarked},
		names:    []string{"", "Elm Street", "Main Road"},
	})
}

func TestCrosswalkOnTheAllowedStreetIsNotClaimedForTheRoadCrossed(t *testing.T) {
	for _, quietLanes := range []bool{false, true} {
		g := crosswalkTown("Elm Street", quietLanes)
		n := townNode(t, g, 0, 0)
		view, _ := g.allowing([]string{"Elm Street"})
		want := Crossing{Point: g.coordOf(n), RoadName: "Main Road", RoadClass: "secondary", Control: ControlNoneMapped}
		if got := view.crossingAt(n); got != want {
			t.Errorf("quiet lanes %v: crossing = %+v, want Main Road with the crosswalk over Elm Street left out", quietLanes, got)
		}
	}
	// With nothing allowed there the crosswalk stands, whatever else was asked.
	g := crosswalkTown("Main Road", true)
	n := townNode(t, g, 0, 0)
	view, _ := g.allowing([]string{"Birch Lane"})
	for _, v := range []*Graph{g, view} {
		if got := v.crossingAt(n); got.Control != ControlMarked {
			t.Errorf("crossing = %+v, want the mapped crosswalk", got)
		}
	}
}

// Main Road is the busier of the two, so only leaving allowed streets out makes
// the crossing Elm Street's.
func TestCrossingIsNamedAfterTheRoadCrossedNotTheBusierAllowedStreet(t *testing.T) {
	g := connectorTown()
	view, _ := g.allowing([]string{"Main Road"})
	south, mid, north := townNode(t, g, 300, -100), townNode(t, g, 300, 0), townNode(t, g, 300, 100)
	p, used := strictPath(view, south, north, strictMaxCrossings)
	if !slices.Equal(p, []int32{south, mid, north}) || used != 1 {
		t.Fatalf("path = %v with %d crossings, want along Main Road over Elm Street", p, used)
	}
	report := view.strictReport(p)
	if len(report.Crossings) != 1 {
		t.Fatalf("crossings = %+v, want one", report.Crossings)
	}
	if got := report.Crossings[0]; got.RoadName != "Elm Street" || got.RoadClass != "tertiary" || got.Control != ControlSignal {
		t.Fatalf("crossing = %+v, want Elm Street, tertiary, at its signal", got)
	}
}

func TestAllowedStreetDoesNotOpenAnotherBusyRoad(t *testing.T) {
	g := connectorTown()
	view, _ := g.allowing([]string{"Elm Street"})
	mid, north := townNode(t, g, 300, 0), townNode(t, g, 300, 100)
	if p, _ := strictPath(view, mid, north, strictNoCap); p != nil {
		t.Fatalf("strict ran along Main Road by %v", p)
	}
	if p, _ := strictPath(view, townNode(t, g, 200, 200), townNode(t, g, 300, 200), strictNoCap); len(p) == 2 {
		t.Fatal("strict ran along Oak Avenue, which was not allowed")
	}
}

func TestAllowedStreetNamesMatchWholeAndFolded(t *testing.T) {
	g := connectorTown()
	cases := []struct {
		name string
		want bool
	}{
		{"Elm Street", true},
		{"  elm   STREET ", true},
		{"Elm\tStreet", true},
		{"Elm", false},
		{"Elm Street North", false},
		{"lm Street", false},
		{"", false},
	}
	for _, c := range cases {
		view, matched := g.allowing([]string{c.name})
		if matched[0] != c.want || (view != g) != c.want {
			t.Errorf("%q: matched = %v, want %v", c.name, matched[0], c.want)
		}
	}
}

func TestQuietNetworkCountsAllowedStreets(t *testing.T) {
	g := connectorTown()
	src := townNode(t, g, 0, 100)
	cases := []struct {
		allowed []string
		wantM   float64
	}{
		{nil, 800},
		{[]string{"Elm Street"}, 1800},
		{[]string{"Elm Street", "Oak Avenue"}, 2000},
		{[]string{"Far Road"}, 800},
	}
	for _, c := range cases {
		view, _ := g.allowing(c.allowed)
		n := view.quietNetwork(context.Background(), src, strictMaxCrossings, quietNetworkCapM)
		if n == nil || math.Abs(n.LengthM-c.wantM) > 5 {
			t.Errorf("allowed %v: network = %+v, want %.0f m", c.allowed, n, c.wantM)
		}
	}
}

func TestSearchQuietStrictLoopsThroughAllowedStreets(t *testing.T) {
	g := connectorTown()
	lat, lng := 40.0+metresToDegLat(100), -77.0
	sent := []string{"oak avenue", "Elm Street", "Birch Lane", "Far Road", "ELM STREET"}

	plain := g.SearchQuietStrict(context.Background(), lat, lng, 1600, nil, ViaPointOptions{})
	if plain.Applied == PrefQuietStrict || plain.StrictFallback == StrictServed {
		t.Fatalf("a 1600 m strict loop was served from an 800 m quiet block: %+v", plain)
	}
	if plain.AllowedUsed != nil || plain.AllowedNotFound != nil {
		t.Fatalf("nothing allowed, yet used = %v, not found = %v", plain.AllowedUsed, plain.AllowedNotFound)
	}

	res := g.SearchQuietStrict(context.Background(), lat, lng, 1600, sent, ViaPointOptions{})
	if res.Best == nil || res.Applied != PrefQuietStrict || res.StrictFallback != StrictServed {
		t.Fatalf("applied = %v, fallback = %v, want a served strict loop", res.Applied, res.StrictFallback)
	}
	if !inDistanceBand(res.Best.DistanceM, 1600) {
		t.Fatalf("distance = %.0f, want within the band of 1600", res.Best.DistanceM)
	}
	view, _ := g.allowing(sent)
	var order []string
	for i := 1; i < len(res.Best.path); i++ {
		e, ok := g.edgeBetween(res.Best.path[i-1], res.Best.path[i])
		if !ok || !view.strictQuiet(e) {
			t.Fatalf("the loop travels an edge strict mode may not, at step %d", i)
		}
		if at := view.allowedName(e); at >= 0 && !slices.Contains(order, sent[at]) {
			order = append(order, sent[at])
		}
	}
	if len(order) != 2 || !slices.Equal(res.AllowedUsed, order) {
		t.Fatalf("used = %v, want both connectors as sent, in running order %v", res.AllowedUsed, order)
	}
	if !slices.Equal(res.AllowedNotFound, []string{"Birch Lane", "Far Road"}) {
		t.Fatalf("not found = %v, want the name the map lacks and the one out of reach", res.AllowedNotFound)
	}
	if res.PreferredShare != 1 {
		t.Fatalf("quiet share = %v, want allowed streets counted as quiet", res.PreferredShare)
	}
	if res.QuietNetwork == nil || math.Abs(res.QuietNetwork.LengthM-2000) > 5 {
		t.Fatalf("network = %+v, want 2000 m", res.QuietNetwork)
	}
	if len(res.Strict.Crossings) != 2 {
		t.Fatalf("crossings = %+v, want Main Road twice", res.Strict.Crossings)
	}
	for _, c := range res.Strict.Crossings {
		if c.RoadName != "Main Road" || c.RoadClass != "secondary" {
			t.Fatalf("crossing = %+v, want Main Road", c)
		}
	}
}

func TestSearchQuietStrictReportsAnAllowedStreetItDidNotUse(t *testing.T) {
	g := connectorTown()
	res := g.SearchQuietStrict(context.Background(), 40.0+metresToDegLat(100), -77.0, 800, []string{"Elm Street"}, ViaPointOptions{})
	if res.Applied != PrefQuietStrict {
		t.Fatalf("applied = %v, want the 800 m block served strict", res.Applied)
	}
	if len(res.AllowedUsed) != 0 || len(res.AllowedNotFound) != 0 {
		t.Fatalf("used = %v, not found = %v, want Elm Street found and not run along", res.AllowedUsed, res.AllowedNotFound)
	}
	if math.Abs(res.Best.DistanceM-800) > 5 {
		t.Fatalf("distance = %.0f, want the 800 m block", res.Best.DistanceM)
	}
}

func TestAllowedStreetIsNotCalledMissingWhenTheStartIsNotQuiet(t *testing.T) {
	g := connectorTown()
	res := g.SearchQuietStrict(context.Background(), 40.0+metresToDegLat(300), -77.0+metresToDegLng(300, 40.0), 800, []string{"Elm Street", "Birch Lane"}, ViaPointOptions{})
	if res.StrictFallback != StrictStartNotQuiet {
		t.Fatalf("fallback = %v, want a start on Main Road refused as not quiet", res.StrictFallback)
	}
	if !slices.Equal(res.AllowedNotFound, []string{"Birch Lane"}) {
		t.Fatalf("not found = %v, want only the name the map lacks", res.AllowedNotFound)
	}
}

func TestAllowedStreetIsNotCalledMissingBeyondACappedNetwork(t *testing.T) {
	g := connectorTown()
	names := []string{"Elm Street", "Far Road", "Birch Lane"}
	src := townNode(t, g, 0, 100)
	for _, c := range []struct {
		capM float64
		want []string
	}{
		{150, []string{"Birch Lane"}},
		{quietNetworkCapM, []string{"Far Road", "Birch Lane"}},
	} {
		v, matched := g.allowing(names)
		res := CycleResult{QuietNetwork: v.quietNetwork(context.Background(), src, strictMaxCrossings, c.capM)}
		if res.QuietNetwork.Capped != (c.capM == 150) {
			t.Fatalf("cap %.0f: capped = %v", c.capM, res.QuietNetwork.Capped)
		}
		v.reportAllowed(&res, names, matched)
		if !slices.Equal(res.AllowedNotFound, c.want) {
			t.Errorf("cap %.0f: not found = %v, want %v", c.capM, res.AllowedNotFound, c.want)
		}
	}
}

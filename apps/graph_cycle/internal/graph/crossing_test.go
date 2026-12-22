package graph

import (
	"context"
	"encoding/binary"
	"math"
	"os"
	"path/filepath"
	"slices"
	"testing"

	"github.com/paulmach/osm"
)

func TestControlTagsReadsBothSchemes(t *testing.T) {
	for _, c := range []struct {
		name string
		tags osm.Tags
		want uint8
	}{
		{"untagged", nil, 0},
		{"signals", tags("highway", "traffic_signals"), ctlSignal},
		{"ramp meter", tags("highway", "traffic_signals", "traffic_signals", "ramp_meter"), 0},
		{"fire station signal", tags("highway", "traffic_signals", "traffic_signals", "emergency"), 0},
		{"stop", tags("highway", "stop"), ctlStop},
		{"all-way stop", tags("highway", "stop", "stop", "all"), ctlStop | ctlStopAll},
		{"minor-road stop", tags("highway", "stop", "stop", "minor"), ctlStop | ctlStopMinor},
		{"old signalled crossing", tags("highway", "crossing", "crossing", "traffic_signals"), ctlCrossingSignal},
		{"old marked", tags("highway", "crossing", "crossing", "marked"), ctlMarked},
		{"old zebra", tags("highway", "crossing", "crossing", "zebra"), ctlMarked},
		{"old uncontrolled means marked", tags("highway", "crossing", "crossing", "uncontrolled"), ctlMarked},
		{"old unmarked", tags("highway", "crossing", "crossing", "unmarked"), 0},
		{"bare crossing", tags("highway", "crossing"), 0},
		{"new markings", tags("highway", "crossing", "crossing:markings", "ladder"), ctlMarked},
		{"new signals", tags("highway", "crossing", "crossing:signals", "yes"), ctlCrossingSignal},
		{"new signals and markings", tags("highway", "crossing", "crossing:signals", "yes", "crossing:markings", "lines"), ctlCrossingSignal | ctlMarked},
		{"new says no to both", tags("highway", "crossing", "crossing:signals", "no", "crossing:markings", "no"), 0},
		{"new overrides old", tags("highway", "crossing", "crossing", "traffic_signals", "crossing:signals", "no", "crossing:markings", "zebra"), ctlMarked},
		{"crossing key without the highway one", tags("railway", "crossing", "crossing", "marked"), 0},
	} {
		if got := controlTags(c.tags); got != c.want {
			t.Errorf("%s: controlTags = %#b, want %#b", c.name, got, c.want)
		}
	}
}

// signedCrossroads is a quiet street 1-2-3 west to east over a secondary road
// 4-5-2-6-7 south to north, with a node on the secondary 15 m either side of
// the junction, and one (8) on the quiet street's west arm at the same distance.
func signedCrossroads(controls map[int64]uint8) *Graph {
	at := func(x, y float64) Coord {
		return Coord{Lat: 40 + metresToDegLat(y), Lng: -77 + metresToDegLng(x, 40)}
	}
	coords := map[int64]Coord{
		1: at(-100, 0), 2: at(0, 0), 3: at(100, 0),
		4: at(0, -100), 5: at(0, -15), 6: at(0, 15), 7: at(0, 100), 8: at(-15, 0),
	}
	return assemble([]footWay{
		{nodes: []int64{1, 8, 2, 3}, class: classResidential},
		{nodes: []int64{4, 5, 2, 6, 7}, class: classArterial, road: busyClassRank("secondary"), name: 1},
	}, coords, newGreenGrid(nil), crossingNotes{controls: controls, names: []string{"", "Mill Road"}})
}

// nodeAt finds a node by its offset in metres from the fixtures' origin.
func nodeAt(t *testing.T, g *Graph, x, y float64) int32 {
	t.Helper()
	n, ok := g.NearestNode(40+metresToDegLat(y), -77+metresToDegLng(x, 40))
	if !ok {
		t.Fatalf("no node near (%v, %v)", x, y)
	}
	return n
}

func TestCrossingControlMatching(t *testing.T) {
	for _, c := range []struct {
		name     string
		controls map[int64]uint8
		want     Control
	}{
		{"nothing mapped", nil, ControlNoneMapped},
		{"signal on the junction", map[int64]uint8{2: ctlSignal}, ControlSignal},
		{"signal at a stop line", map[int64]uint8{5: ctlSignal}, ControlSignal},
		{"signal at the quiet street's stop line", map[int64]uint8{8: ctlSignal}, ControlSignal},
		{"signalled crosswalk over the busy road", map[int64]uint8{6: ctlCrossingSignal}, ControlSignal},
		{"marked crosswalk over the busy road", map[int64]uint8{6: ctlMarked}, ControlMarked},
		// A crosswalk or a stop sign on the quiet street does not help anyone
		// over the busy one.
		{"crosswalk over the quiet street", map[int64]uint8{8: ctlMarked | ctlCrossingSignal}, ControlNoneMapped},
		{"stop sign on the quiet street", map[int64]uint8{8: ctlStop}, ControlNoneMapped},
		{"stop on the junction for the minor road", map[int64]uint8{2: ctlStop | ctlStopMinor}, ControlNoneMapped},
		{"stop on the junction", map[int64]uint8{2: ctlStop}, ControlStop},
		{"all-way stop mapped on the quiet approach", map[int64]uint8{8: ctlStop | ctlStopAll}, ControlStop},
		{"stop on one busy approach only", map[int64]uint8{5: ctlStop}, ControlNoneMapped},
		{"stop on both busy approaches", map[int64]uint8{5: ctlStop, 6: ctlStop}, ControlStop},
		{"signal beats markings", map[int64]uint8{5: ctlMarked, 6: ctlSignal}, ControlSignal},
		{"signal too far up the road", map[int64]uint8{7: ctlSignal}, ControlNoneMapped},
	} {
		g := signedCrossroads(c.controls)
		got := g.crossingAt(nodeAt(t, g, 0, 0))
		if got.Control != c.want {
			t.Errorf("%s: control = %s, want %s", c.name, got.Control, c.want)
		}
		if got.RoadName != "Mill Road" || got.RoadClass != "secondary" {
			t.Errorf("%s: road = %q (%q), want Mill Road (secondary)", c.name, got.RoadName, got.RoadClass)
		}
	}
}

func TestCrossingControlStopsAtTheNextJunction(t *testing.T) {
	// A second quiet street meets the busy road 20 m north. Its signal is its
	// own, and so is one mapped beyond it.
	at := func(x, y float64) Coord {
		return Coord{Lat: 40 + metresToDegLat(y), Lng: -77 + metresToDegLng(x, 40)}
	}
	coords := map[int64]Coord{
		1: at(-100, 0), 2: at(0, 0), 3: at(100, 0),
		4: at(0, -100), 5: at(0, 20), 6: at(0, 25), 7: at(-100, 20),
	}
	g := assemble([]footWay{
		{nodes: []int64{1, 2, 3}, class: classResidential},
		{nodes: []int64{7, 5}, class: classResidential},
		{nodes: []int64{4, 2, 5, 6}, class: classArterial, road: busyClassRank("primary")},
	}, coords, newGreenGrid(nil), crossingNotes{controls: map[int64]uint8{5: ctlSignal, 6: ctlSignal}, names: []string{""}})
	if got := g.crossingAt(nodeAt(t, g, 0, 0)); got.Control != ControlNoneMapped {
		t.Fatalf("control = %s, want none_mapped: the signal is the next junction's", got.Control)
	}
}

func TestMidBlockCrossingUsesOnlyItsOwnNode(t *testing.T) {
	// A footpath over a busy road, with a stop line 15 m along it.
	at := func(x, y float64) Coord {
		return Coord{Lat: 40 + metresToDegLat(y), Lng: -77 + metresToDegLng(x, 40)}
	}
	coords := map[int64]Coord{
		1: at(-50, 0), 2: at(0, 0), 3: at(50, 0), 4: at(0, -100), 5: at(0, 15), 6: at(0, 100),
	}
	build := func(controls map[int64]uint8) *Graph {
		return assemble([]footWay{
			{nodes: []int64{1, 2, 3}, class: classFootFirst},
			{nodes: []int64{4, 2, 5, 6}, class: classArterial, road: busyClassRank("tertiary_link")},
		}, coords, newGreenGrid(nil), crossingNotes{controls: controls, names: []string{""}})
	}
	g := build(map[int64]uint8{5: ctlSignal})
	got := g.crossingAt(nodeAt(t, g, 0, 0))
	if got.Control != ControlNoneMapped {
		t.Fatalf("control = %s, want none_mapped: that signal stops traffic elsewhere", got.Control)
	}
	if got.RoadClass != "tertiary" || got.RoadName != "" {
		t.Fatalf("road = %q (%q), want an unnamed tertiary", got.RoadName, got.RoadClass)
	}
	g = build(map[int64]uint8{2: ctlMarked})
	if got := g.crossingAt(nodeAt(t, g, 0, 0)); got.Control != ControlMarked {
		t.Fatalf("control = %s, want marked", got.Control)
	}
}

func TestCrossingNamesTheBusiestRoad(t *testing.T) {
	// Two busy roads end at one junction with a quiet street through it. The
	// secondary's first stretch is unnamed and its second is not.
	at := func(x, y float64) Coord {
		return Coord{Lat: 40 + metresToDegLat(y), Lng: -77 + metresToDegLng(x, 40)}
	}
	coords := map[int64]Coord{
		1: at(-100, 0), 2: at(0, 0), 3: at(100, 0), 4: at(0, 100), 5: at(0, -100), 6: at(70, 70),
	}
	g := assemble([]footWay{
		{nodes: []int64{1, 2, 3}, class: classResidential},
		{nodes: []int64{2, 6}, class: classArterial, road: busyClassRank("tertiary"), name: 1},
		{nodes: []int64{4, 2}, class: classArterial, road: busyClassRank("secondary")},
		{nodes: []int64{2, 5}, class: classArterial, road: busyClassRank("secondary"), name: 2},
	}, coords, newGreenGrid(nil), crossingNotes{names: []string{"", "Low Street", "High Street"}})
	if got := g.crossingAt(nodeAt(t, g, 0, 0)); got.RoadName != "High Street" || got.RoadClass != "secondary" {
		t.Fatalf("road = %q (%q), want High Street (secondary)", got.RoadName, got.RoadClass)
	}
	// Only a node a strict loop can cross at has a row: the roads' far ends and
	// the quiet street's do not.
	if len(g.crossings.node) != 1 {
		t.Fatalf("crossing rows = %d, want 1", len(g.crossings.node))
	}
}

func TestRoadNamesInternAndFallBackToRef(t *testing.T) {
	r := newRoadNames()
	a := r.add(tags("highway", "primary", "name", "Main Street", "ref", "US 1"))
	b := r.add(tags("highway", "primary", "ref", "US 1"))
	if r.add(tags("name", "Main Street")) != a || r.add(tags("highway", "primary")) != 0 {
		t.Fatal("a repeated name must reuse its index, and no name must be index 0")
	}
	if r.list[a] != "Main Street" || r.list[b] != "US 1" {
		t.Fatalf("names = %q", r.list)
	}
}

func TestStrictReportOnAPath(t *testing.T) {
	g := signedCrossroads(map[int64]uint8{2: ctlSignal})
	west, junction, east := nodeAt(t, g, -100, 0), nodeAt(t, g, 0, 0), nodeAt(t, g, 100, 0)
	stopLine := nodeAt(t, g, -15, 0)

	// From the junction: west and back, through to the east, and home.
	r := g.strictReport([]int32{junction, stopLine, west, stopLine, junction, east, junction})
	if len(r.Crossings) != 2 {
		t.Fatalf("crossings = %+v, want the mid-path one and the step through the start", r.Crossings)
	}
	for _, c := range r.Crossings {
		if c.Control != ControlSignal || c.RoadName != "Mill Road" || c.Point != g.coordOf(junction) {
			t.Fatalf("crossing = %+v, want the signalled junction on Mill Road", c)
		}
	}
	if r.TurnArounds != 2 || r.RunOnceShare != 0 {
		t.Fatalf("turnArounds = %d runOnceShare = %v, want 2 and 0", r.TurnArounds, r.RunOnceShare)
	}

	// A 100 m tail to a 100 m square: 400 of 600 m is run once, and coming home
	// down the tail is not a turn-around.
	lolly := newMetreGraph([2]float64{0, 0}, [2]float64{100, 0}, [2]float64{200, 0}, [2]float64{200, 100}, [2]float64{100, 100}).
		seg(classResidential, 0, 1, 2, 3, 4, 1).
		b.finalize()
	r = lolly.strictReport([]int32{0, 1, 2, 3, 4, 1, 0})
	if math.Abs(r.RunOnceShare-4.0/6) > 1e-3 || r.TurnArounds != 0 || len(r.Crossings) != 0 {
		t.Fatalf("report = %+v, want two thirds once, no turn-around, no crossing", r)
	}
}

func TestSearchCycleStrictReportsTheLoopItServes(t *testing.T) {
	g := arterialGrid(9, 9, 5, 100)
	lat, lng := 40.0+4*metresToDegLat(100), -77.0+4*metresToDegLng(100, 40.0)
	crossed := false
	for _, target := range []float64{400, 800, 1200, 1600, 2000, 2400} {
		res := g.SearchCycle(context.Background(), lat, lng, target, PrefQuietStrict)
		if res.Applied != PrefQuietStrict {
			if res.Strict != nil || res.StrictFallback == StrictServed {
				t.Fatalf("target %.0f: unserved strict ask: report %+v reason %q", target, res.Strict, res.StrictFallback)
			}
			continue
		}
		if res.Strict == nil || res.StrictFallback != StrictServed {
			t.Fatalf("target %.0f: served strict loop: report %+v reason %q", target, res.Strict, res.StrictFallback)
		}
		if len(res.Strict.Crossings) != res.Best.crossings {
			t.Fatalf("target %.0f: %d crossings listed, the search counted %d", target, len(res.Strict.Crossings), res.Best.crossings)
		}
		crossed = crossed || len(res.Strict.Crossings) > 0
	}
	if !crossed {
		t.Fatal("fixture: no served loop crossed the busy column, so the list was never exercised")
	}
}

func TestStrictWireTokens(t *testing.T) {
	// The web server route validates against these exact strings.
	for f, want := range map[StrictFallback]string{
		StrictServed: "", StrictStartNotQuiet: "start_not_quiet", StrictCrossingCap: "crossing_cap", StrictDistance: "distance",
	} {
		if f.String() != want {
			t.Errorf("fallback %d = %q, want %q", f, f, want)
		}
	}
	for c, want := range map[Control]string{
		ControlNoneMapped: "none_mapped", ControlMarked: "marked", ControlStop: "stop", ControlSignal: "signal",
	} {
		if c.String() != want {
			t.Errorf("control %d = %q, want %q", c, c, want)
		}
	}
}

func TestStrictFallbackReasons(t *testing.T) {
	centre := func(r, c float64) (float64, float64) {
		return 40.0 + r*metresToDegLat(100), -77.0 + c*metresToDegLng(100, 40.0)
	}
	check := func(name string, g *Graph, lat, lng, target float64, want StrictFallback) {
		t.Helper()
		plain := g.SearchCycle(context.Background(), lat, lng, target, PrefNone)
		res := g.SearchCycle(context.Background(), lat, lng, target, PrefQuietStrict)
		if res.StrictFallback != want {
			t.Errorf("%s: reason = %q, want %q", name, res.StrictFallback, want)
		}
		if res.Applied != PrefNone || res.Strict != nil {
			t.Errorf("%s: applied = %d report = %+v on a fallback", name, res.Applied, res.Strict)
		}
		if (res.Best == nil) != (plain.Best == nil) || (res.Best != nil && !slices.Equal(res.Best.path, plain.Best.path)) {
			t.Errorf("%s: the fallback is not the plain search's loop", name)
		}
	}

	split, _ := BuildTestSplitGrid(9, 9, 100, 40.0, -77.0, true)
	check("start among arterials", split, 40.0, -77.0, 800, StrictStartNotQuiet)

	lat, lng := centre(20, 20)
	check("quiet island far smaller than the ask", quietIsland(41, 41, 19, 22, 100), lat, lng, 4000, StrictDistance)

	line, _ := BuildTestLine(30, 100, 40.0, -77.0)
	check("quiet street with no loop at all", line, 40.0, -77.0, 1000, StrictDistance)

	// Quiet streets run east to west over a busy road every 100 m, so getting
	// round to either edge and back crosses far more than twice.
	lat, lng = centre(6, 6)
	check("busy roads every 100 m", stripedGrid(13, 13, 100), lat, lng, 2400, StrictCrossingCap)
}

// stripedGrid is a lattice whose north-south streets are busy except the first
// and last, so the only quiet loops run round the outside, over every busy road
// between, twice.
func stripedGrid(rows, cols int, spacingM float64) *Graph {
	b := newBuilder()
	id := func(r, c int) int64 { return int64(r*cols + c) }
	for r := 0; r < rows; r++ {
		for c := 0; c < cols; c++ {
			b.addNode(id(r, c), Coord{
				Lat: 40.0 + float64(r)*metresToDegLat(spacingM),
				Lng: -77.0 + float64(c)*metresToDegLng(spacingM, 40.0),
			})
			if c > 0 {
				b.addSegment(id(r, c-1), id(r, c), classResidential)
			}
			if r > 0 {
				attr := classArterial
				if c == 0 || c == cols-1 {
					attr = classResidential
				}
				b.addSegment(id(r-1, c), id(r, c), attr)
			}
		}
	}
	return b.finalize()
}

// --- a PBF small enough to write by hand, so Build itself is exercised ---

func pbVarint(b []byte, v uint64) []byte { return binary.AppendUvarint(b, v) }

func pbBytes(b []byte, field uint64, v []byte) []byte {
	b = pbVarint(b, field<<3|2)
	return append(pbVarint(b, uint64(len(v))), v...)
}

func pbPacked(vs []uint64) []byte {
	var b []byte
	for _, v := range vs {
		b = pbVarint(b, v)
	}
	return b
}

// pbDeltas packs values as zigzag deltas, the way PBF stores ids and positions.
func pbDeltas(vs []int64) []byte {
	var out []uint64
	prev := int64(0)
	for _, v := range vs {
		d := v - prev
		out = append(out, uint64(d<<1)^uint64(d>>63))
		prev = v
	}
	return pbPacked(out)
}

type pbfNode struct {
	id   int64
	c    Coord
	tags osm.Tags
}

type pbfWay struct {
	nodes []int64
	tags  osm.Tags
}

func writePBF(t *testing.T, nodes []pbfNode, ways []pbfWay) string {
	t.Helper()
	strs := []string{""}
	str := func(s string) uint64 {
		if i := slices.Index(strs, s); i >= 0 {
			return uint64(i)
		}
		strs = append(strs, s)
		return uint64(len(strs) - 1)
	}

	var ids, lats, lngs []int64
	var kv []uint64
	for _, n := range nodes {
		ids = append(ids, n.id)
		lats = append(lats, int64(math.Round(n.c.Lat*1e7)))
		lngs = append(lngs, int64(math.Round(n.c.Lng*1e7)))
		for _, tag := range n.tags {
			kv = append(kv, str(tag.Key), str(tag.Value))
		}
		kv = append(kv, 0)
	}
	var dense []byte
	dense = pbBytes(dense, 1, pbDeltas(ids))
	dense = pbBytes(dense, 8, pbDeltas(lats))
	dense = pbBytes(dense, 9, pbDeltas(lngs))
	dense = pbBytes(dense, 10, pbPacked(kv))

	var wayGroup []byte
	for i, w := range ways {
		var keys, vals []uint64
		for _, tag := range w.tags {
			keys, vals = append(keys, str(tag.Key)), append(vals, str(tag.Value))
		}
		way := pbVarint(pbVarint(nil, 1<<3), uint64(i+1))
		way = pbBytes(way, 2, pbPacked(keys))
		way = pbBytes(way, 3, pbPacked(vals))
		way = pbBytes(way, 8, pbDeltas(w.nodes))
		wayGroup = pbBytes(wayGroup, 3, way)
	}

	var table []byte
	for _, s := range strs {
		table = pbBytes(table, 1, []byte(s))
	}
	block := pbBytes(nil, 1, table)
	block = pbBytes(block, 2, pbBytes(nil, 2, dense))
	block = pbBytes(block, 2, wayGroup)

	var file []byte
	blob := func(kind string, payload []byte) {
		body := pbBytes(nil, 1, payload)
		header := pbBytes(nil, 1, []byte(kind))
		header = pbVarint(pbVarint(header, 3<<3), uint64(len(body)))
		file = binary.BigEndian.AppendUint32(file, uint32(len(header)))
		file = append(append(file, header...), body...)
	}
	blob("OSMHeader", pbBytes(pbBytes(nil, 4, []byte("OsmSchema-V0.6")), 4, []byte("DenseNodes")))
	blob("OSMData", block)

	path := filepath.Join(t.TempDir(), "region.osm.pbf")
	if err := os.WriteFile(path, file, 0o600); err != nil {
		t.Fatal(err)
	}
	return path
}

func TestBuildReadsCrossingsFromAPBF(t *testing.T) {
	at := func(x, y float64) Coord {
		return Coord{Lat: 40 + metresToDegLat(y), Lng: -77 + metresToDegLng(x, 40)}
	}
	path := writePBF(t, []pbfNode{
		{1, at(-100, 0), nil},
		{2, at(0, 0), nil},
		{3, at(100, 0), nil},
		{4, at(0, -100), nil},
		{5, at(0, 15), tags("highway", "traffic_signals")},
		{6, at(0, 100), nil},
		{7, at(500, 500), tags("highway", "crossing", "crossing", "marked")}, // on no kept way
	}, []pbfWay{
		{[]int64{1, 2, 3}, tags("highway", "residential", "name", "Quiet Street")},
		{[]int64{4, 2, 5, 6}, tags("highway", "secondary_link", "name", "Mill Road")},
	})
	g, stats, err := Build(path)
	if err != nil {
		t.Fatal(err)
	}
	if stats.Nodes != 6 || stats.Ways != 2 {
		t.Fatalf("stats = %+v, want 6 nodes on 2 ways", stats)
	}
	got := g.crossingAt(nodeAt(t, g, 0, 0))
	if got.RoadName != "Mill Road" || got.RoadClass != "secondary" || got.Control != ControlSignal {
		t.Fatalf("crossing = %+v, want a signal on Mill Road (secondary)", got)
	}
	// A quiet street's name is not kept: nothing reports it.
	if slices.Contains(g.crossings.names, "Quiet Street") {
		t.Fatalf("names = %q, want busy roads only", g.crossings.names)
	}

	_, _, controls, err := scanNodes(path, map[int64]struct{}{2: {}, 5: {}}, nil)
	if err != nil {
		t.Fatal(err)
	}
	if len(controls) != 1 || controls[5] != ctlSignal {
		t.Fatalf("controls = %v, want only the tagged foot node", controls)
	}
}

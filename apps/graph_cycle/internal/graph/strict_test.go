package graph

import (
	"context"
	"math"
	"slices"
	"testing"
)

// metreGraph builds a graph from nodes placed on a metre grid, so a fixture
// reads as a street plan. Node ids are their index in pts.
type metreGraph struct {
	b *builder
}

func newMetreGraph(pts ...[2]float64) *metreGraph {
	m := &metreGraph{b: newBuilder()}
	for i, p := range pts {
		m.b.addNode(int64(i), Coord{Lat: 40.0 + metresToDegLat(p[1]), Lng: -77.0 + metresToDegLng(p[0], 40.0)})
	}
	return m
}

func (m *metreGraph) seg(attr uint8, chain ...int64) *metreGraph {
	for i := 1; i < len(chain); i++ {
		m.b.addSegment(chain[i-1], chain[i], attr)
	}
	return m
}

func strictPath(g *Graph, src, dst int32, maxCrossings int) ([]int32, int) {
	t := g.strictDijkstra(context.Background(), src, -1, dst, -1, math.Inf(1), nil, maxCrossings)
	k, ok := t.best(dst, maxCrossings)
	if !ok {
		return nil, 0
	}
	return t.path(k), int(k.used)
}

func softPath(g *Graph, src, dst int32, pref Preference) []int32 {
	_, _, prev := g.dijkstra(context.Background(), src, dst, math.Inf(1), nil, pref)
	return reconstruct(prev, src, dst)
}

func TestStrictNeverTravelsAlongABusyRoad(t *testing.T) {
	// 0 and 1 are joined by 100 m of arterial and by a 300 m quiet street
	// through 2.
	g := newMetreGraph([2]float64{0, 0}, [2]float64{100, 0}, [2]float64{50, 141}).
		seg(classArterial, 0, 1).
		seg(classResidential, 0, 2, 1).
		b.finalize()

	path, crossings := strictPath(g, 0, 1, strictMaxCrossings)
	if !slices.Equal(path, []int32{0, 2, 1}) {
		t.Fatalf("strict path = %v, want the quiet street 0-2-1", path)
	}
	// Leaving a busy road's node at the start, and arriving at one, crosses
	// nothing: the runner never went through.
	if crossings != 0 {
		t.Fatalf("crossings = %d, want 0", crossings)
	}
}

func TestSoftQuietStillTakesTheArterialWhenItIsShorter(t *testing.T) {
	// The same plan: 100 m of arterial at x1.8 beats 300 m of street, and the
	// strict bits on the street change nothing for the soft modes.
	for _, streetAttr := range []uint8{classResidential, classResidential | attrFast, classResidential | attrBarred} {
		g := newMetreGraph([2]float64{0, 0}, [2]float64{100, 0}, [2]float64{50, 141}).
			seg(classArterial, 0, 1).
			seg(streetAttr, 0, 2, 1).
			b.finalize()
		for _, pref := range []Preference{PrefNone, PrefQuiet, PrefScenic, PrefCulDeSac} {
			if path := softPath(g, 0, 1, pref); !slices.Equal(path, []int32{0, 1}) {
				t.Fatalf("street attr %#b pref %d: path = %v, want the arterial 0-1", streetAttr, pref, path)
			}
		}
		for e := int32(0); e < int32(g.NumEdges()); e++ {
			plain := g.edgeAttr[e] & (classMask | attrGreen)
			for _, pref := range []Preference{PrefQuiet, PrefScenic, PrefCulDeSac} {
				if got, want := g.prefCost(e, pref), softCostOf(plain, pref); got != want {
					t.Fatalf("street attr %#b pref %d edge %d: cost = %v, want %v", streetAttr, pref, e, got, want)
				}
			}
		}
	}
}

// softCostOf is the soft multiplier for a bare class + green attribution, read
// off a one-edge graph so the expectation comes from prefCost on a byte with no
// strict bits rather than from a second copy of its table.
func softCostOf(attr uint8, pref Preference) float64 {
	g := newMetreGraph([2]float64{0, 0}, [2]float64{100, 0}).seg(attr, 0, 1).b.finalize()
	return g.prefCost(0, pref)
}

func TestStrictIsUnreachableWhenOnlyABusyRoadConnects(t *testing.T) {
	g := newMetreGraph([2]float64{0, 0}, [2]float64{100, 0}, [2]float64{200, 0}).
		seg(classResidential, 0, 1).
		seg(classArterial, 1, 2).
		b.finalize()
	if path, _ := strictPath(g, 0, 2, strictMaxCrossings); path != nil {
		t.Fatalf("strict path = %v, want none: the last 100 m is arterial", path)
	}
}

// crossroads is a quiet street 0-1-2 running west to east over an arterial
// 3-1-4 running south to north.
func crossroads(busy uint8) *Graph {
	return newMetreGraph([2]float64{-100, 0}, [2]float64{0, 0}, [2]float64{100, 0}, [2]float64{0, -100}, [2]float64{0, 100}).
		seg(classResidential, 0, 1, 2).
		seg(busy, 3, 1, 4).
		b.finalize()
}

func TestStrictCrossesABusyRoadAndCountsIt(t *testing.T) {
	g := crossroads(classArterial)
	path, crossings := strictPath(g, 0, 2, strictMaxCrossings)
	if !slices.Equal(path, []int32{0, 1, 2}) || crossings != 1 {
		t.Fatalf("path = %v crossings = %d, want 0-1-2 with one crossing", path, crossings)
	}
	if got := g.countCrossings([]int32{0, 1, 2}); got != 1 {
		t.Fatalf("countCrossings = %d, want 1", got)
	}
	// Running up to the kerb and turning back crosses nothing.
	if got := g.countCrossings([]int32{0, 1, 0}); got != 0 {
		t.Fatalf("countCrossings of a turn-back = %d, want 0", got)
	}
	if path, _ := strictPath(g, 0, 2, 0); path != nil {
		t.Fatalf("path with no crossings allowed = %v, want none", path)
	}
}

func TestStrictCountsTheStepThroughALoopsStart(t *testing.T) {
	g := crossroads(classArterial)
	// A closed walk from the junction: west and back, through to the east, and
	// home. It goes through the junction mid-path, and again as a loop, since
	// it left to the west and comes home from the east.
	if got := g.countCrossings([]int32{1, 0, 1, 2, 1}); got != 2 {
		t.Fatalf("countCrossings = %d, want 2", got)
	}
	// Out and back the same way never goes through.
	if got := g.countCrossings([]int32{1, 0, 1}); got != 0 {
		t.Fatalf("countCrossings of an out-and-back = %d, want 0", got)
	}
	// An open path through the same nodes has no closing step to count.
	if got := g.countCrossings([]int32{1, 0, 1, 2}); got != 1 {
		t.Fatalf("countCrossings of the open path = %d, want 1", got)
	}
}

func TestStrictCrossingCapIsEnforced(t *testing.T) {
	// A 400 m quiet street 0-1-2-3-4 crosses three arterials at 1, 2 and 3. A
	// quiet bypass 0-8-9-4 goes round all of them and is longer.
	pts := [][2]float64{
		{0, 0}, {100, 0}, {200, 0}, {300, 0}, {400, 0},
		{100, 100}, {200, 100}, {300, 100},
		{0, -300}, {400, -300},
	}
	g := newMetreGraph(pts...).
		seg(classResidential, 0, 1, 2, 3, 4).
		seg(classArterial, 1, 5).seg(classArterial, 2, 6).seg(classArterial, 3, 7).
		seg(classResidential, 0, 8, 9, 4).
		b.finalize()

	direct, bypass := []int32{0, 1, 2, 3, 4}, []int32{0, 8, 9, 4}
	if path, n := strictPath(g, 0, 4, 3); !slices.Equal(path, direct) || n != 3 {
		t.Fatalf("cap 3: path = %v crossings = %d, want the direct street with 3", path, n)
	}
	if path, n := strictPath(g, 0, 4, strictMaxCrossings); !slices.Equal(path, bypass) || n != 0 {
		t.Fatalf("default cap: path = %v crossings = %d, want the bypass with 0", path, n)
	}
	if strictMaxCrossings != 2 {
		t.Fatalf("default cap = %d, want 2", strictMaxCrossings)
	}
}

func TestStrictKeepsADearerPathThatSavesACrossing(t *testing.T) {
	// 0 to 3 has a short way over two arterials (at 1 and 2) and a long way
	// over none (through 7). From 3 the only way on to 5 crosses a third at 4.
	// A search that kept one label per node would hold only the short way at 3,
	// find the budget spent, and report 5 unreachable.
	pts := [][2]float64{
		{0, 0}, {100, 0}, {200, 0}, {300, 0}, {400, 0}, {500, 0},
		{100, 100}, {150, -300}, {200, 100}, {400, 100},
	}
	g := newMetreGraph(pts...).
		seg(classResidential, 0, 1, 2, 3, 4, 5).
		seg(classArterial, 1, 6).seg(classArterial, 2, 8).seg(classArterial, 4, 9).
		seg(classResidential, 0, 7, 3).
		b.finalize()

	path, n := strictPath(g, 0, 5, strictMaxCrossings)
	if !slices.Equal(path, []int32{0, 7, 3, 4, 5}) || n != 1 {
		t.Fatalf("path = %v crossings = %d, want the long way round then one crossing", path, n)
	}
	if got := g.countCrossings(path); got != n {
		t.Fatalf("countCrossings = %d, the search said %d", got, n)
	}
}

func TestStrictReturnLegCountsTheStepThroughTheFarPoint(t *testing.T) {
	g := crossroads(classArterial)
	// Arriving at the junction from the west and carrying on east is a
	// crossing even though the junction is the return search's source.
	tree := g.strictDijkstra(context.Background(), 1, 0, 2, -1, math.Inf(1), nil, strictMaxCrossings)
	k, ok := tree.best(2, strictMaxCrossings)
	if !ok || k.used != 1 {
		t.Fatalf("east of the junction: reached=%v crossings=%d, want reached with 1", ok, k.used)
	}
	tree = g.strictDijkstra(context.Background(), 1, 0, 0, -1, math.Inf(1), nil, strictMaxCrossings)
	if k, ok := tree.best(0, strictMaxCrossings); !ok || k.used != 0 {
		t.Fatalf("back west: reached=%v crossings=%d, want reached with 0", ok, k.used)
	}
}

func TestStrictDropsBarredEdgesWithoutCallingThemBusy(t *testing.T) {
	// The short way 0-1 is a private street; the quiet way round is 0-2-1.
	g := newMetreGraph([2]float64{0, 0}, [2]float64{100, 0}, [2]float64{50, 141}, [2]float64{50, 241}).
		seg(classResidential|attrBarred, 0, 1).
		seg(classResidential, 0, 2, 1).
		seg(classResidential|attrBarred, 2, 3).
		b.finalize()

	if path, _ := strictPath(g, 0, 1, strictMaxCrossings); !slices.Equal(path, []int32{0, 2, 1}) {
		t.Fatalf("path = %v, want 0-2-1 round the private street", path)
	}
	if path, _ := strictPath(g, 0, 3, strictMaxCrossings); path != nil {
		t.Fatalf("path = %v, want none: 3 is only reachable down a private drive", path)
	}
	// Passing the mouth of a driveway is not crossing a busy road.
	if got := g.countCrossings([]int32{0, 2, 1}); got != 0 {
		t.Fatalf("countCrossings = %d, want 0", got)
	}
}

func TestStrictTreatsAFastStreetAsBusy(t *testing.T) {
	// The same crossroads, with a residential road posted above the limit
	// where the arterial was.
	g := crossroads(classResidential | attrFast)
	if path, n := strictPath(g, 0, 2, strictMaxCrossings); !slices.Equal(path, []int32{0, 1, 2}) || n != 1 {
		t.Fatalf("path = %v crossings = %d, want across the fast street with one crossing", path, n)
	}
	if path, _ := strictPath(g, 0, 4, strictMaxCrossings); path != nil {
		t.Fatalf("path = %v, want none: 4 is only reachable along the fast street", path)
	}
	// The soft search still sees an ordinary street.
	if path := softPath(g, 0, 4, PrefQuiet); !slices.Equal(path, []int32{0, 1, 4}) {
		t.Fatalf("soft quiet path = %v, want 0-1-4 along it", path)
	}
}

// arterialGrid is the BuildTestGrid lattice with every north-south segment of
// one column made arterial: a busy road down the map with quiet streets
// crossing it at every row.
func arterialGrid(rows, cols, busyCol int, spacingM float64) *Graph {
	b := newBuilder()
	id := func(r, c int) int64 { return int64(r*cols + c) }
	for r := 0; r < rows; r++ {
		for c := 0; c < cols; c++ {
			b.addNode(id(r, c), Coord{
				Lat: 40.0 + float64(r)*metresToDegLat(spacingM),
				Lng: -77.0 + float64(c)*metresToDegLng(spacingM, 40.0),
			})
		}
	}
	for r := 0; r < rows; r++ {
		for c := 0; c < cols; c++ {
			if c+1 < cols {
				b.addSegment(id(r, c), id(r, c+1), classResidential)
			}
			if r+1 < rows {
				attr := classResidential
				if c == busyCol {
					attr = classArterial
				}
				b.addSegment(id(r, c), id(r+1, c), attr)
			}
		}
	}
	return b.finalize()
}

func TestSearchCycleStrictServesAQuietLoopInsideTheCap(t *testing.T) {
	const rows, cols, busyCol = 9, 9, 5
	g := arterialGrid(rows, cols, busyCol, 100)
	lat := 40.0 + 4*metresToDegLat(100)
	lng := -77.0 + 4*metresToDegLng(100, 40.0)

	served := 0
	for _, target := range []float64{400, 800, 1200, 1600, 2000, 2400} {
		res := g.SearchCycle(context.Background(), lat, lng, target, PrefQuietStrict)
		if res.Best == nil {
			t.Fatalf("target %.0f: no loop on a grid whose quiet half alone is loop-rich", target)
		}
		if res.Applied != PrefQuietStrict {
			continue
		}
		served++
		if res.PreferredShare != 1 {
			t.Fatalf("target %.0f: share = %v, want 1", target, res.PreferredShare)
		}
		for _, l := range []*Loop{res.Best, res.LargestClean} {
			for i := 1; i < len(l.path); i++ {
				attr, ok := g.attrBetween(l.path[i-1], l.path[i])
				if !ok || !strictQuietAttr(attr) {
					t.Fatalf("target %.0f: loop travels edge %d-%d (attr %#b)", target, l.path[i-1], l.path[i], attr)
				}
			}
			if n := g.countCrossings(l.path); n > strictMaxCrossings || n != l.crossings {
				t.Fatalf("target %.0f: crossings = %d (loop recorded %d), cap %d", target, n, l.crossings, strictMaxCrossings)
			}
		}
	}
	if served == 0 {
		t.Fatal("strict mode honoured no target at all")
	}
}

func TestSearchCycleStrictFallsBackUnreportedWhenNothingQuietLoops(t *testing.T) {
	// The west half of the split grid is all arterial. From its far corner
	// there is no quiet edge to leave by, so the strict search has nothing and
	// the plain retry serves the loop, reported as no preference at all.
	g, _ := BuildTestSplitGrid(9, 9, 100, 40.0, -77.0, true)
	res := g.SearchCycle(context.Background(), 40.0, -77.0, 800, PrefQuietStrict)
	if res.Best == nil {
		t.Fatal("strict mode denied a loop the plain search finds")
	}
	if res.Applied != PrefNone || res.PreferredShare != 0 {
		t.Fatalf("applied = %d share = %v, want an unhonoured ask to read as none", res.Applied, res.PreferredShare)
	}
}

// quietIsland is the BuildTestGrid lattice with every segment arterial except
// those wholly inside the block of rows and columns [lo, hi]: a small quiet
// neighbourhood in a town of busy roads.
func quietIsland(rows, cols, lo, hi int, spacingM float64) *Graph {
	b := newBuilder()
	id := func(r, c int) int64 { return int64(r*cols + c) }
	inside := func(v int) bool { return v >= lo && v <= hi }
	for r := 0; r < rows; r++ {
		for c := 0; c < cols; c++ {
			b.addNode(id(r, c), Coord{
				Lat: 40.0 + float64(r)*metresToDegLat(spacingM),
				Lng: -77.0 + float64(c)*metresToDegLng(spacingM, 40.0),
			})
		}
	}
	attrFor := func(r1, c1, r2, c2 int) uint8 {
		if inside(r1) && inside(c1) && inside(r2) && inside(c2) {
			return classResidential
		}
		return classArterial
	}
	for r := 0; r < rows; r++ {
		for c := 0; c < cols; c++ {
			if c+1 < cols {
				b.addSegment(id(r, c), id(r, c+1), attrFor(r, c, r, c+1))
			}
			if r+1 < rows {
				b.addSegment(id(r, c), id(r+1, c), attrFor(r, c, r+1, c))
			}
		}
	}
	return b.finalize()
}

func TestSearchCycleStrictDoesNotClaimAnOffLengthLoop(t *testing.T) {
	// The quiet island is 300 m square, so its longest loop is 1.2 km. The
	// town around it serves 4 km easily. A strict ask for 4 km must not come
	// back as a 1.2 km loop called strict.
	g := quietIsland(41, 41, 19, 22, 100)
	lat := 40.0 + 20*metresToDegLat(100)
	lng := -77.0 + 20*metresToDegLng(100, 40.0)
	const target = 4000.0

	plain := g.SearchCycle(context.Background(), lat, lng, target, PrefNone)
	if plain.Best == nil || !inDistanceBand(plain.Best.DistanceM, target) {
		t.Fatalf("fixture: the plain search must serve an in-band loop for %.0f m", target)
	}
	res := g.SearchCycle(context.Background(), lat, lng, target, PrefQuietStrict)
	if res.Best == nil {
		t.Fatal("strict mode denied a loop the plain search finds")
	}
	if res.Applied != PrefNone {
		t.Fatalf("applied = %d for a %.0f m loop against a %.0f m ask", res.Applied, res.Best.DistanceM, target)
	}
	if res.Best.DistanceM != plain.Best.DistanceM {
		t.Fatalf("served %.0f m, want the plain search's %.0f m loop", res.Best.DistanceM, plain.Best.DistanceM)
	}

	// Inside the island's reach the same start is served strictly.
	small := g.SearchCycle(context.Background(), lat, lng, 800, PrefQuietStrict)
	if small.Applied != PrefQuietStrict || !inDistanceBand(small.Best.DistanceM, 800) {
		t.Fatalf("800 m ask: applied = %d best = %+v, want an in-band strict loop", small.Applied, small.Best)
	}
}

func TestSearchCycleStrictOffLengthIsNotClaimedWhenNothingFits(t *testing.T) {
	// The whole map is the 300 m square, all of it quiet. No search reaches
	// 4 km here; the runner still gets the nearest loop, not called strict.
	g, _ := BuildTestGrid(4, 4, 100, 40.0, -77.0)
	res := g.SearchCycle(context.Background(), 40.0, -77.0, 4000, PrefQuietStrict)
	if res.Best == nil {
		t.Fatal("strict mode denied a loop the plain search finds")
	}
	if inDistanceBand(res.Best.DistanceM, 4000) {
		t.Fatalf("fixture: %.0f m is in band for a 4000 m ask", res.Best.DistanceM)
	}
	if res.Applied != PrefNone || res.PreferredShare != 0 {
		t.Fatalf("applied = %d share = %v for a %.0f m loop against a 4000 m ask", res.Applied, res.PreferredShare, res.Best.DistanceM)
	}
}

func TestStrictReturnLegBudgetsTheStepThroughTheStart(t *testing.T) {
	// The start 0 sits on an arterial (3-0-4) with a quiet arm east to 1 and
	// one west to 2. The loop went out by 1 to 5. Home by 2 is 200 m and comes
	// in on the other side of the arterial; home by 1 is far longer and does
	// not.
	pts := [][2]float64{
		{0, 0}, {100, 0}, {-100, 0},
		{0, -100}, {0, 100},
		{-100, 100}, {100, 300},
	}
	g := newMetreGraph(pts...).
		seg(classResidential, 1, 0, 2).
		seg(classArterial, 3, 0, 4).
		seg(classResidential, 2, 5, 6, 1).
		b.finalize()

	home := func(budget int) ([]int32, int) {
		tree := g.strictDijkstra(context.Background(), 5, -1, 0, 1, math.Inf(1), nil, budget)
		k, ok := tree.best(0, budget)
		if !ok {
			return nil, 0
		}
		return tree.path(k), int(k.used)
	}
	if path, used := home(1); !slices.Equal(path, []int32{5, 2, 0}) || used != 1 {
		t.Fatalf("budget 1: path = %v used = %d, want the short way home with the closing crossing spent", path, used)
	}
	if path, used := home(0); !slices.Equal(path, []int32{5, 6, 1, 0}) || used != 0 {
		t.Fatalf("budget 0: path = %v used = %d, want home by the arm the loop left on", path, used)
	}
}

func TestStrictReSearchesALoopThatOnlyTheClosingStepPutOverTheCap(t *testing.T) {
	// The start 0 is on an arterial (8-0-9). East of it, at the end of a 150 m
	// street, is the square 1-2-3-4. A street round the north joins 3 to the
	// start's west side, and from every far point it is the cheapest way home,
	// because the street back to 1 is priced as reuse. Coming in from the west
	// crosses the arterial, so with no crossings allowed the only loop is out
	// to the square, round it, and back the way it left.
	pts := [][2]float64{
		{0, 0}, {150, 0}, {350, -200}, {550, 0}, {350, 200},
		{-50, 0}, {-50, 400}, {550, 400},
		{0, -100}, {0, 100},
	}
	g := newMetreGraph(pts...).
		seg(classResidential, 0, 1, 2, 3, 4, 1).
		seg(classResidential, 0, 5, 6, 7, 3).
		seg(classArterial, 8, 0, 9).
		b.finalize()

	loops := g.strictCandidates(context.Background(), 0, 1400, 1215, 2800, 0)
	found := false
	for _, l := range loops {
		if n := g.countCrossings(l.path); n != 0 || l.crossings != 0 {
			t.Fatalf("loop %v crosses %d times (recorded %d), cap 0", l.path, n, l.crossings)
		}
		if l.AreaEfficiency >= spurFloor {
			found = true
		}
	}
	if !found {
		t.Fatalf("no clean loop among %d candidates: the tail and square cross nothing", len(loops))
	}
}

func TestStrictCountsADividedArterialTwice(t *testing.T) {
	// A road mapped as two carriageways, 1 and 2, is two busy nodes on the
	// street that crosses it, and nothing says they are one road. Over is two
	// crossings, so over and back at a second junction is four and the default
	// cap never allows it.
	pts := [][2]float64{
		{0, 0}, {100, 0}, {115, 0}, {215, 0},
		{0, 200}, {100, 200}, {115, 200}, {215, 200},
	}
	g := newMetreGraph(pts...).
		seg(classResidential, 0, 1, 2, 3, 7, 6, 5, 4, 0).
		seg(classArterial, 1, 5).seg(classArterial, 2, 6).
		b.finalize()
	if path, n := strictPath(g, 0, 3, strictMaxCrossings); !slices.Equal(path, []int32{0, 1, 2, 3}) || n != 2 {
		t.Fatalf("path = %v crossings = %d, want 0-1-2-3 with two", path, n)
	}
	if n := g.countCrossings([]int32{0, 1, 2, 3, 7, 6, 5, 4, 0}); n != 4 {
		t.Fatalf("over and back = %d crossings, want 4", n)
	}
}

package graph

import (
	"context"
	"math"
	"math/rand"
	"slices"
	"testing"
)

// randomTown is a jittered lattice with streets missing at random, which leaves
// dead ends, a few of them private, and some rows and columns busy.
func randomTown(r *rand.Rand, minSide, maxSide int) *Graph {
	side := minSide + r.Intn(maxSide-minSide+1)
	block, missing, busy := 100+100*r.Float64(), 0.1+0.35*r.Float64(), 0.05+0.25*r.Float64()
	b := newBuilder()
	id := func(row, col int) int64 { return int64(row*side + col) }
	busyRow, busyCol := make([]bool, side), make([]bool, side)
	for i := range side {
		busyRow[i], busyCol[i] = r.Float64() < busy, r.Float64() < busy
		for j := range side {
			x, y := float64(j)+0.3*(r.Float64()-0.5), float64(i)+0.3*(r.Float64()-0.5)
			b.addNode(id(i, j), Coord{Lat: 40.0 + metresToDegLat(y*block), Lng: -77.0 + metresToDegLng(x*block, 40.0)})
		}
	}
	street := func(onBusy bool, u, v int64) {
		if onBusy {
			b.addSegment(u, v, classArterial)
			return
		}
		switch luck := r.Float64(); {
		case luck > missing:
			b.addSegment(u, v, classResidential)
		case luck < 0.05:
			b.addSegment(u, v, classResidential|attrBarred)
		}
	}
	for i := range side {
		for j := range side {
			if j+1 < side {
				street(busyRow[i], id(i, j), id(i, j+1))
			}
			if i+1 < side {
				street(busyCol[j], id(i, j), id(i+1, j))
			}
		}
	}
	return b.finalize()
}

// quietAsk is a random strict ask of a random town.
func quietAsk(seed int64, minSide, maxSide int, maxTargetM float64) (g *Graph, src int32, targetM float64, ok bool) {
	r := rand.New(rand.NewSource(seed))
	g = randomTown(r, minSide, maxSide)
	src = int32(r.Intn(g.NumNodes()))
	return g, src, 1000 + r.Float64()*maxTargetM, g.touchesQuiet(src)
}

func strictAt(g *Graph, src int32, targetM float64) CycleResult {
	return g.SearchCycle(context.Background(), g.lat[src], g.lng[src], targetM, PrefQuietStrict)
}

// checkPadded holds a padded loop to every rule, reading the graph rather than
// anything the padding recorded.
func checkPadded(t *testing.T, g *Graph, src int32, l *Loop, pad *Padding) {
	t.Helper()
	p := l.path
	if p[0] != src || p[len(p)-1] != src {
		t.Errorf("loop runs %d to %d, want from %d and home", p[0], p[len(p)-1], src)
	}
	uses := map[uint64]int{}
	total, once, crossings, turns := 0.0, 0.0, 0, 0
	for i := 1; i < len(p); i++ {
		if attr, ok := g.attrBetween(p[i-1], p[i]); !ok || !strictQuietAttr(attr) {
			t.Errorf("runs %d to %d, which is not a quiet street", p[i-1], p[i])
		}
		uses[edgeKey(p[i-1], p[i])]++
	}
	for i := 1; i < len(p); i++ {
		n := uses[edgeKey(p[i-1], p[i])]
		if n > 2 {
			t.Errorf("runs %d to %d %d times", p[i-1], p[i], n)
		}
		m := g.pathLengthM(p[i-1 : i+1])
		total += m
		if n == 1 {
			once += m
		}
		next := p[1]
		if i+1 < len(p) {
			next = p[i+1]
		}
		if next != p[i-1] {
			if g.busyNode(p[i]) {
				crossings++
			}
			continue
		}
		if i+1 == len(p) {
			continue
		}
		turns++
		for e := g.edgeHead[p[i]]; e < g.edgeHead[p[i]+1]; e++ {
			if g.edgeTo[e] != p[i-1] && g.edgeAttr[e]&attrBarred == 0 {
				t.Errorf("turns round at %d, where the street goes on to %d", p[i], g.edgeTo[e])
			}
		}
	}
	if crossings > strictMaxCrossings {
		t.Errorf("crosses %d busy roads", crossings)
	}
	if math.Abs(total-l.DistanceM) > 1e-6 {
		t.Errorf("%.1f m, recorded as %.1f", total, l.DistanceM)
	}
	if once < 0.5*total-1e-6 {
		t.Errorf("runs %.0f of %.0f m once", once, total)
	}
	if pad.Spurs < 1 || pad.Spurs != turns || math.Abs(2*pad.RunTwiceM-(total-once)) > 1e-6 {
		t.Errorf("padding %+v does not match %d turns and %.0f m run twice", *pad, turns, total-once)
	}
}

func TestPaddedLoopsKeepEveryRule(t *testing.T) {
	padded, offered, several, crossed := 0, 0, 0, 0
	for seed := range int64(1500) {
		g, src, target, ok := quietAsk(seed, 4, 8, 3500)
		if !ok {
			continue
		}
		res := strictAt(g, src, target)
		if o := res.QuietOffer; o != nil && !slices.Equal(g.trimUTurns(o.Loop.path), o.Loop.path) {
			t.Fatalf("seed %d: the offer %v turns round mid-street", seed, o.Loop.path)
		}
		if o := res.QuietOffer; o != nil && o.Report.Padding != nil {
			offered++
			checkPadded(t, g, src, o.Loop, o.Report.Padding)
			if o.Loop.DistanceM >= 0.85*target {
				t.Errorf("offers %.0f m for a %.0f m ask, which it fits", o.Loop.DistanceM, target)
			}
			if t.Failed() {
				t.Fatalf("seed %d, start %d, target %.0f: %v", seed, src, target, o.Loop.path)
			}
		}
		if res.Strict == nil || res.Strict.Padding == nil {
			continue
		}
		padded++
		checkPadded(t, g, src, res.Best, res.Strict.Padding)
		if math.Abs(res.Best.DistanceM-target) > 0.15*target {
			t.Errorf("%.0f m is out of the band", res.Best.DistanceM)
		}
		if res.Strict.Padding.Spurs > 1 {
			several++
		}
		if len(res.Strict.Crossings) > 0 {
			crossed++
		}
		if again := strictAt(g, src, target); !slices.Equal(again.Best.path, res.Best.path) || *again.Strict.Padding != *res.Strict.Padding {
			t.Errorf("seed %d: two runs of one ask differ", seed)
		}
		if t.Failed() {
			t.Fatalf("seed %d, start %d, target %.0f, padding %+v: %v", seed, src, target, *res.Strict.Padding, res.Best.path)
		}
	}
	t.Logf("%d padded offers; %d padded, %d with several spurs, %d crossing a busy road", offered, padded, several, crossed)
	if offered < 50 || padded < 50 || several < 10 || crossed < 10 {
		t.Fatalf("fixture: %d padded, %d with several spurs, %d crossing", padded, several, crossed)
	}
}

func TestALoopThatFitsIsNeverPadded(t *testing.T) {
	served := 0
	for seed := range int64(300) {
		g, src, target, ok := quietAsk(seed, 4, 8, 3500)
		if !ok {
			continue
		}
		out, back := searchRadii(target)
		first, _ := g.strictCandidates(context.Background(), src, target, out, back, strictMaxCrossings)
		want, ok := g.serveStrict(g.withoutUTurns(first), target)
		if !ok {
			continue
		}
		served++
		if got := strictAt(g, src, target); got.Strict == nil || got.Strict.Padding != nil || !slices.Equal(got.Best.path, want.Best.path) {
			t.Fatalf("seed %d: an ask the first search serves came back different", seed)
		}
	}
	if served < 20 {
		t.Fatalf("fixture: only %d served", served)
	}
}

func TestNoStrictLoopTurnsRoundMidStreet(t *testing.T) {
	served, cut, padded, unserved := 0, 0, 0, 0
	for seed := range int64(1500) {
		g, src, target, ok := quietAsk(seed, 4, 8, 3500)
		if !ok {
			continue
		}
		res := strictAt(g, src, target)
		if res.Strict != nil {
			served++
			if !slices.Equal(g.trimUTurns(res.Best.path), res.Best.path) {
				t.Fatalf("seed %d: served %v, which turns round mid-street", seed, res.Best.path)
			}
			if !inDistanceBand(res.Best.DistanceM, target) {
				t.Fatalf("seed %d: served %.0f m for %.0f", seed, res.Best.DistanceM, target)
			}
		}
		out, back := searchRadii(target)
		first, _ := g.strictCandidates(context.Background(), src, target, out, back, strictMaxCrossings)
		uncut, ok := g.serveStrict(first, target)
		if !ok || slices.Equal(g.trimUTurns(uncut.Best.path), uncut.Best.path) {
			continue
		}
		switch {
		case res.Strict == nil:
			unserved++
			if res.StrictFallback == StrictServed || res.Best == nil {
				t.Fatalf("seed %d: reason = %q best = %v, want a reason and the plain loop", seed, res.StrictFallback, res.Best)
			}
		case res.Strict.Padding != nil:
			padded++
		default:
			cut++
		}
	}
	t.Logf("%d served; of the asks whose first pick turned mid-street, %d serve a loop that does not, %d a padded one, %d none", served, cut, padded, unserved)
	if served < 300 || cut < 10 || padded < 5 || unserved < 10 {
		t.Fatalf("fixture: %d served, %d cut, %d padded, %d unserved", served, cut, padded, unserved)
	}
}

func TestPaddingChoosesOnlyRealDeadEnds(t *testing.T) {
	// A 1200 m ring, 0 to 5, with streets south of 1 and north of 4.
	ring := []int32{0, 1, 2, 3, 4, 5, 0}
	town := func() *metreGraph {
		return newMetreGraph(
			[2]float64{0, 0}, [2]float64{100, 0}, [2]float64{300, 0}, [2]float64{300, 300}, [2]float64{200, 300}, [2]float64{0, 300},
			[2]float64{100, -290}, [2]float64{200, 420}, [2]float64{100, -145}, [2]float64{100, -480},
		).seg(classResidential, 0, 1, 2, 3, 4, 5, 0)
	}
	for _, c := range []struct {
		name    string
		g       *metreGraph
		targetM float64
		wantM   float64
		spurs   int
	}{
		{"two dead ends reach the target", town().seg(classResidential, 1, 6).seg(classResidential, 4, 7), 2020, 2020, 2},
		{"the nearer subset wins", town().seg(classResidential, 1, 6).seg(classResidential, 4, 7), 1800, 1780, 1},
		{"a loop in the band gains nothing", town().seg(classResidential, 1, 6).seg(classResidential, 4, 7), 1300, 0, 0},
		{"a loop over the target gains nothing", town().seg(classResidential, 1, 6).seg(classResidential, 4, 7), 1000, 0, 0},
		{"no turning half way down a street", town().seg(classResidential, 1, 8, 6), 1490, 0, 0},
		{"a dead end that is a busy road", town().seg(classArterial, 1, 6).seg(classResidential, 4, 7), 1650, 1440, 1},
		{"a dead end that is private", town().seg(classResidential|attrBarred, 1, 6).seg(classResidential, 4, 7), 1650, 1440, 1},
		{"a dead end reached only along a busy road", town().seg(classArterial, 1, 8).seg(classResidential, 8, 6).seg(classResidential, 4, 7), 1650, 1440, 1},
		{"a street that stops at a busy road", town().seg(classResidential, 1, 6).seg(classArterial, 6, 9).seg(classResidential, 4, 7), 1650, 1440, 1},
	} {
		t.Run(c.name, func(t *testing.T) {
			g := c.g.b.finalize()
			fits, short := g.padLoops(context.Background(), []*Loop{g.loopFromPath(ring)}, c.targetM)
			if c.wantM == 0 {
				if fits != nil || short != nil {
					t.Fatalf("fits = %+v short = %+v, want the loop left alone", fits, short)
				}
				return
			}
			if fits == nil {
				t.Fatalf("no padded loop in the band, short = %+v", short)
			}
			p := fits.Loop.path
			if math.Abs(fits.Loop.DistanceM-c.wantM) > 12 || fits.Report.Padding.Spurs != c.spurs {
				t.Fatalf("%.0f m with %+v, want %.0f m and %d spurs: %v", fits.Loop.DistanceM, *fits.Report.Padding, c.wantM, c.spurs, p)
			}
			if math.Abs(fits.Loop.DistanceM-c.targetM) > 0.15*c.targetM {
				t.Fatalf("%.0f m is out of the band of %.0f", fits.Loop.DistanceM, c.targetM)
			}
			checkPadded(t, g, 0, fits.Loop, fits.Report.Padding)
			if !slices.Equal(g.trimUTurns(p), p) {
				t.Fatalf("turns round mid-street: %v", p)
			}
		})
	}
}

func TestFindSpursAgainstEveryPath(t *testing.T) {
	compared := 0
	for seed := range int64(300) {
		g, src, target, ok := quietAsk(seed, 4, 6, 1500)
		if !ok {
			continue
		}
		out, back := searchRadii(target)
		loops, _ := g.strictCandidates(context.Background(), src, target, out, back, strictMaxCrossings)
		if len(loops) == 0 {
			continue
		}
		loop := loops[0].path
		const reach = 600.0

		// Bellman-Ford from the loop over quiet streets, entering no loop node
		// and going on from no busy one.
		dist := make([]float64, g.NumNodes())
		onLoop := make([]bool, g.NumNodes())
		for i := range dist {
			dist[i] = math.Inf(1)
		}
		for _, n := range loop {
			dist[n], onLoop[n] = 0, true
		}
		for range dist {
			for u := range int32(len(dist)) {
				if !onLoop[u] && g.busyNode(u) {
					continue
				}
				for e := g.edgeHead[u]; e < g.edgeHead[u+1]; e++ {
					if v := g.edgeTo[e]; strictQuietAttr(g.edgeAttr[e]) && !onLoop[v] {
						dist[v] = math.Min(dist[v], dist[u]+float64(g.edgeLen[e]))
					}
				}
			}
		}
		want := map[int32]float64{}
		for n := range int32(len(dist)) {
			public := 0
			for e := g.edgeHead[n]; e < g.edgeHead[n+1]; e++ {
				if g.edgeAttr[e]&attrBarred == 0 {
					public++
				}
			}
			if !onLoop[n] && dist[n] <= reach && public == 1 {
				want[n] = dist[n]
			}
		}

		got := g.findSpurs(context.Background(), loop, reach, 0)
		if len(got) != len(want) {
			t.Fatalf("seed %d: %d spurs, want %d", seed, len(got), len(want))
		}
		branchOf := map[uint64]int32{}
		for _, s := range got {
			compared++
			end := s.path[len(s.path)-1]
			if d, ok := want[end]; !ok || math.Abs(d-s.outM) > 0.01 {
				t.Fatalf("seed %d: spur to %d is %.1f m, want %.1f", seed, end, s.outM, d)
			}
			if loop[s.at] != s.path[0] {
				t.Fatalf("seed %d: spur leaves %d but is put at %d", seed, s.path[0], loop[s.at])
			}
			for key := range pathEdgeKeys(s.path) {
				if b, seen := branchOf[key]; seen && b != s.branch {
					t.Fatalf("seed %d: branches %d and %d share a street", seed, b, s.branch)
				}
				branchOf[key] = s.branch
			}
			if n := g.countCrossings(spliceStubs(loop, []culDeSacStub{s.culDeSacStub})) - g.countCrossings(loop); n != s.crossings {
				t.Fatalf("seed %d: spur adds %d crossings, priced at %d", seed, n, s.crossings)
			}
		}
		for _, s := range g.findSpurs(context.Background(), loop, reach, 1) {
			if n := g.countCrossings(spliceStubs(loop, []culDeSacStub{s.culDeSacStub})) - g.countCrossings(loop); n != s.crossings {
				t.Fatalf("seed %d: spur over a busy road adds %d crossings, priced at %d", seed, n, s.crossings)
			}
		}
	}
	if compared < 200 {
		t.Fatalf("fixture: only %d spurs compared", compared)
	}
}

func TestChooseSpursAgainstEverySubset(t *testing.T) {
	r := rand.New(rand.NewSource(1))
	for round := range 2000 {
		spurs := make([]spur, 1+r.Intn(9))
		for i := range spurs {
			spurs[i] = spur{
				culDeSacStub: culDeSacStub{outM: float64(20 + r.Intn(300))},
				branch:       int32(r.Intn(6)),
				crossings:    []int{0, 0, 1, 2}[r.Intn(4)],
			}
		}
		gap := float64(100 + r.Intn(1200))
		room, left := gap*(0.6+0.8*r.Float64()), r.Intn(3)

		var want padRank
		any := false
		for set := 1; set < 1<<len(spurs); set++ {
			sum, crossings, n := 0.0, 0, 0
			branches, clash := map[int32]bool{}, false
			for i, s := range spurs {
				if set&(1<<i) == 0 {
					continue
				}
				clash = clash || branches[s.branch]
				branches[s.branch] = true
				sum, crossings, n = sum+2*s.outM, crossings+s.crossings, n+1
			}
			if clash || crossings > left || sum > math.Floor(room) {
				continue
			}
			if rank := rankPlan(sum, gap, n); !any || rank.less(want) {
				want, any = rank, true
			}
		}

		chosen, got := chooseSpurs(spurs, gap, room, left)
		if (len(chosen) > 0) != any || (any && got != want) {
			t.Fatalf("round %d: chose %+v, the best subset is %+v (any: %v)", round, got, want, any)
		}
		sum := 0.0
		for _, s := range chosen {
			sum += 2 * s.outM
		}
		if any && rankPlan(sum, gap, len(chosen)) != got {
			t.Fatalf("round %d: the spurs returned add %.0f m, not what %+v says", round, sum, got)
		}
	}
}

func TestChooseSpursTakesTheFewestThatComeClose(t *testing.T) {
	spursOf := func(outs ...float64) []spur {
		var out []spur
		for i, m := range outs {
			out = append(out, spur{culDeSacStub: culDeSacStub{outM: m}, branch: int32(i)})
		}
		return out
	}
	// 800 m wanted: 2 x 390 is 20 m off with one spur, four of 100 are exact.
	if chosen, _ := chooseSpurs(spursOf(100, 390, 100, 100, 100), 800, 1000, 0); len(chosen) != 1 || chosen[0].outM != 390 {
		t.Fatalf("chose %+v, want the one long spur", chosen)
	}
	many := make([]float64, 20)
	for i := range many {
		many[i] = 50
	}
	if chosen, _ := chooseSpurs(spursOf(many...), 2000, 2500, 0); len(chosen) != padMaxSpurs {
		t.Fatalf("chose %d spurs, want the limit of %d", len(chosen), padMaxSpurs)
	}
}

func spurRing(spursM ...float64) *Graph {
	g, _ := BuildTestSpurRing(40.0, -77.0, spursM...)
	return g
}

func TestStrictPadsALoopToTheLengthAskedFor(t *testing.T) {
	// 1200 m of ring and two 290 m dead ends make 2360 m. No single far point
	// reaches both, so the search alone stops at 1780.
	g := spurRing(290, 60, 290)
	res := g.SearchCycle(context.Background(), 40.0, -77.0, 2350, PrefQuietStrict)
	if res.Applied != PrefQuietStrict || res.StrictFallback != StrictServed || res.Strict == nil || res.Strict.Padding == nil {
		t.Fatalf("applied = %d reason = %q report = %+v, want a padded loop served", res.Applied, res.StrictFallback, res.Strict)
	}
	pad := res.Strict.Padding
	if math.Abs(res.Best.DistanceM-2360) > 12 || pad.Spurs != 2 || math.Abs(pad.RunTwiceM-580) > 3 {
		t.Fatalf("%.0f m with %+v, want 2360 m with two spurs of 290", res.Best.DistanceM, *pad)
	}
	if res.Strict.TurnArounds != 2 || math.Abs(res.Strict.RunOnceShare-1200.0/2360) > 0.001 || res.PreferredShare != 1 {
		t.Fatalf("report = %+v share = %v", res.Strict, res.PreferredShare)
	}
	if res.QuietOffer != nil || res.QuietNetwork == nil || res.LargestClean == nil {
		t.Fatalf("offer = %+v network = %+v largest = %+v", res.QuietOffer, res.QuietNetwork, res.LargestClean)
	}
}

func TestPaddingStopsAtHalfTheLoopRunTwice(t *testing.T) {
	// The band for 2800 m starts at 2380. All three spurs make 2660 m, with
	// 1200 of it run once.
	res := spurRing(290, 150, 290).SearchCycle(context.Background(), 40.0, -77.0, 2800, PrefQuietStrict)
	if res.Strict != nil || res.StrictFallback != StrictDistance || res.QuietOffer == nil {
		t.Fatalf("report = %+v reason = %q offer = %+v, want it unserved with an offer", res.Strict, res.StrictFallback, res.QuietOffer)
	}
	if o := res.QuietOffer; o.Report.RunOnceShare < 0.5 || o.Report.Padding == nil || o.Loop.DistanceM < 2300 {
		t.Fatalf("offer = %.0f m, %+v, want it padded as far as the limit allows", o.Loop.DistanceM, o.Report)
	}
}

func TestPaddingStaysInsideTheBudget(t *testing.T) {
	g := spurRing(290, 60, 290)
	if res := g.searchStrict(context.Background(), 40.0, -77.0, 2350, 0, ViaPointOptions{}); res.Strict != nil || res.Best == nil {
		t.Fatalf("spent budget: report = %+v best = %+v, want the plain loop unpadded", res.Strict, res.Best)
	}
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	if spurs := g.findSpurs(ctx, []int32{0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 0}, 1000, 0); spurs != nil {
		t.Fatalf("cancelled: %d spurs", len(spurs))
	}
}

func TestPaddingSpendsCrossingsBothWays(t *testing.T) {
	// The ring again, with 290 m streets off the south and north sides. A busy
	// road runs over one or both of them half way along.
	town := func(overSouth, overNorth bool) *Graph {
		m := newMetreGraph(
			[2]float64{0, 0}, [2]float64{100, 0}, [2]float64{300, 0}, [2]float64{300, 300}, [2]float64{200, 300}, [2]float64{0, 300},
			[2]float64{100, -145}, [2]float64{100, -290}, [2]float64{200, 445}, [2]float64{200, 590},
			[2]float64{400, -145}, [2]float64{400, 445},
		).
			seg(classResidential, 0, 1, 2, 3, 4, 5, 0).
			seg(classResidential, 1, 6, 7).
			seg(classResidential, 4, 8, 9)
		if overSouth {
			m.seg(classArterial, 6, 10)
		}
		if overNorth {
			m.seg(classArterial, 8, 11)
		}
		return m.b.finalize()
	}
	for _, c := range []struct {
		south, north bool
		crossings    int
		served       bool
	}{{false, false, 0, true}, {true, false, 2, true}, {true, true, 0, false}} {
		res := town(c.south, c.north).SearchCycle(context.Background(), 40.0, -77.0, 2350, PrefQuietStrict)
		if (res.Strict != nil) != c.served {
			t.Fatalf("%+v: report = %+v", c, res.Strict)
		}
		if c.served && (res.Strict.Padding == nil || len(res.Strict.Crossings) != c.crossings) {
			t.Fatalf("%+v: padding = %+v, %d crossings", c, res.Strict.Padding, len(res.Strict.Crossings))
		}
	}
}

func TestSpurOffABusyJunctionIsACrossing(t *testing.T) {
	// A square whose corner 1 is on a busy road (1-5), with a dead end 1-4 off
	// the same corner. Round the square is through the junction once; down the
	// dead end and on is through it twice.
	g := newMetreGraph([2]float64{0, 0}, [2]float64{100, 0}, [2]float64{100, 100}, [2]float64{0, 100}, [2]float64{200, 0}, [2]float64{100, -100}).
		seg(classResidential, 0, 1, 2, 3, 0).
		seg(classResidential, 1, 4).
		seg(classArterial, 1, 5).
		b.finalize()
	loop := []int32{0, 1, 2, 3, 0}
	spurs := g.findSpurs(context.Background(), loop, 500, 0)
	if len(spurs) != 1 || spurs[0].crossings != 1 {
		t.Fatalf("spurs = %+v, want one costing one crossing", spurs)
	}
	if n := g.countCrossings(spliceStubs(loop, []culDeSacStub{spurs[0].culDeSacStub})); n != 2 {
		t.Fatalf("spliced loop crosses %d times, want 2", n)
	}
}

func TestPaddingPassesOverSpursItCannotAffordToCross(t *testing.T) {
	// The ring with two 290 m streets, each over a busy road, and a 250 m one
	// over none. The two long ones come nearest 2350 m and cost four crossings.
	g := newMetreGraph(
		[2]float64{0, 0}, [2]float64{100, 0}, [2]float64{300, 0}, [2]float64{300, 300}, [2]float64{200, 300}, [2]float64{0, 300},
		[2]float64{100, -145}, [2]float64{100, -290}, [2]float64{200, 445}, [2]float64{200, 590},
		[2]float64{400, -145}, [2]float64{400, 445}, [2]float64{-250, 300},
	).
		seg(classResidential, 0, 1, 2, 3, 4, 5, 0).
		seg(classResidential, 1, 6, 7).seg(classResidential, 4, 8, 9).seg(classResidential, 5, 12).
		seg(classArterial, 6, 10).seg(classArterial, 8, 11).
		b.finalize()
	ring := g.loopFromPath([]int32{0, 1, 2, 3, 4, 5, 0})
	got := g.padLoop(context.Background(), ring, ring.DistanceM, 2350)
	if got == nil || got.crossings != 2 || math.Abs(got.DistanceM-2280) > 12 {
		t.Fatalf("padded = %+v, want one long street and the short one, 2280 m", got)
	}
}

func TestStreetEnd(t *testing.T) {
	// 0-1 is a street. What carries on from 1 decides whether it ends there.
	for _, c := range []struct {
		name string
		on   []uint8
		want bool
	}{
		{"nothing", nil, true},
		{"a private drive", []uint8{classResidential | attrBarred}, true},
		{"another street", []uint8{classResidential}, false},
		{"a path", []uint8{classFootFirst}, false},
		{"a busy road", []uint8{classArterial}, false},
		{"a private drive and a path", []uint8{classResidential | attrBarred, classFootFirst}, false},
	} {
		m := newMetreGraph([2]float64{0, 0}, [2]float64{100, 0}, [2]float64{200, 0}, [2]float64{100, 100}).seg(classResidential, 0, 1)
		for i, attr := range c.on {
			m.seg(attr, 1, int64(2+i))
		}
		if got := m.b.finalize().streetEnd(1); got != c.want {
			t.Errorf("%s: streetEnd = %v, want %v", c.name, got, c.want)
		}
	}
}

func TestTrimUTurnsKeepsOnlyRealEnds(t *testing.T) {
	// A square 0-1-2-3 with a street 2-4-5 off it.
	g := newMetreGraph([2]float64{0, 0}, [2]float64{100, 0}, [2]float64{100, 100}, [2]float64{0, 100}, [2]float64{200, 100}, [2]float64{300, 100}).
		seg(classResidential, 0, 1, 2, 3, 0).
		seg(classResidential, 2, 4, 5).
		b.finalize()
	square := []int32{0, 1, 2, 3, 0}
	toTheEnd := []int32{0, 1, 2, 4, 5, 4, 2, 3, 0}
	for _, c := range []struct{ in, want []int32 }{
		{square, square},
		{toTheEnd, toTheEnd},
		{[]int32{0, 1, 2, 4, 2, 3, 0}, square},
		{[]int32{0, 1, 2, 3, 2, 3, 0}, square},
		{[]int32{0, 1, 2, 1, 0}, []int32{0}},
	} {
		if got := g.trimUTurns(c.in); !slices.Equal(got, c.want) {
			t.Errorf("trimUTurns(%v) = %v, want %v", c.in, got, c.want)
		}
	}
}

// One of 16,000 random asks the search does not serve is this one: every loop
// it finds in reach is too long, and one is so only by its turn-around.
func TestALoopThatFitsOnceTrimmedIsServed(t *testing.T) {
	ctx := context.Background()
	g, src, target, _ := quietAsk(1407, 4, 16, 12000)
	out, back := searchRadii(target)
	first, _ := g.strictCandidates(ctx, src, target, out, back, strictMaxCrossings)
	network := g.quietNetwork(ctx, src, strictMaxCrossings, quietNetworkCapM)
	all := g.finerCandidates(ctx, src, target, network, g.shorterCandidates(ctx, src, target, network, first))
	if _, ok := g.serveStrict(all, target); ok {
		t.Fatal("fixture: a loop fits untrimmed")
	}
	want, ok := g.serveStrict(g.withoutUTurns(all), target)
	if !ok {
		t.Fatal("fixture: nothing fits once trimmed")
	}
	got := strictAt(g, src, target)
	if got.Strict == nil || got.Strict.Padding != nil || !slices.Equal(got.Best.path, want.Best.path) {
		t.Fatalf("a %.0f m loop fits the %.0f m asked for and was not served", want.Best.DistanceM, target)
	}
}

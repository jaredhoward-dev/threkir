package graph

import (
	"context"
	"math"
	"slices"
	"testing"
)

func measure(t *testing.T, g *Graph, src int32, capM float64) *QuietNetwork {
	t.Helper()
	n := g.quietNetwork(context.Background(), src, strictMaxCrossings, capM)
	if n == nil {
		t.Fatal("no measurement under a live context")
	}
	return n
}

func wantLength(t *testing.T, name string, n *QuietNetwork, want float64) {
	t.Helper()
	if n.Capped || math.Abs(n.LengthM-want) > want*0.005 {
		t.Errorf("%s: length = %.1f capped = %v, want %.0f uncapped", name, n.LengthM, n.Capped, want)
	}
}

func TestQuietNetworkCountsEachStreetOnce(t *testing.T) {
	// A 100 m square with a 50 m dead end, a private drive and a busy road off
	// its corners.
	g := newMetreGraph([2]float64{0, 0}, [2]float64{100, 0}, [2]float64{100, 100}, [2]float64{0, 100},
		[2]float64{150, 100}, [2]float64{0, 200}, [2]float64{-100, 0}).
		seg(classResidential, 0, 1, 2, 3, 0).
		seg(classFootFirst, 2, 4).
		seg(classResidential|attrBarred, 3, 5).
		seg(classArterial, 0, 6).
		b.finalize()
	for src := int32(0); src < 5; src++ {
		wantLength(t, "square and dead end", measure(t, g, src, quietNetworkCapM), 450)
	}

	grid := gridGraph(4, 4, 100, 40.0, -77.0)
	wantLength(t, "4 by 4 lattice", measure(t, grid, 0, quietNetworkCapM), 24*100)
}

func TestQuietNetworkReachesAStreetOnlyByCrossing(t *testing.T) {
	g := crossroads(classArterial)
	wantLength(t, "both sides of the road", measure(t, g, 0, quietNetworkCapM), 200)
	if n := g.quietNetwork(context.Background(), 0, 1, quietNetworkCapM); math.Abs(n.LengthM-100) > 1 {
		t.Errorf("cap 1: length = %.1f, want 100: going over leaves no crossing to come home by", n.LengthM)
	}
	wantLength(t, "from the busy junction", measure(t, g, 1, quietNetworkCapM), 200)
	wantLength(t, "the only street is busy", measure(t, g, 3, quietNetworkCapM), 0)
}

func TestQuietNetworkLeavesOutStreetsNoLoopCanReturnFrom(t *testing.T) {
	// A 400 m street over busy roads at 1, 2 and 3. The block past the second
	// is two crossings away, so a run to it is home on its fourth.
	pts := [][2]float64{
		{0, 0}, {100, 0}, {200, 0}, {300, 0}, {400, 0},
		{100, 100}, {200, 100}, {300, 100},
		{0, -300}, {400, -300},
	}
	street := func() *metreGraph {
		return newMetreGraph(pts...).
			seg(classResidential, 0, 1, 2, 3, 4).
			seg(classArterial, 1, 5).seg(classArterial, 2, 6).seg(classArterial, 3, 7)
	}
	wantLength(t, "street alone", measure(t, street().b.finalize(), 0, quietNetworkCapM), 200)

	// A 1 km way round to the far end makes the whole street one crossing deep
	// from one side or the other.
	round := street().seg(classResidential, 0, 8, 9, 4).b.finalize()
	wantLength(t, "street and the way round", measure(t, round, 0, quietNetworkCapM), 1400)

	// Two blocks each way from a junction on a busy road.
	wantLength(t, "busy roads every 100 m", measure(t, stripedGrid(13, 13, 100), 6*13+6, quietNetworkCapM), 400)
}

func TestQuietNetworkHoldsEveryStreetAStrictLoopUses(t *testing.T) {
	g := arterialGrid(9, 9, 5, 100)
	const src = 4*9 + 4
	n := measure(t, g, src, quietNetworkCapM)
	wantLength(t, "lattice less the busy column", n, (9*8+8*8)*100)

	loops := 0
	for _, target := range []float64{400, 800, 1200, 1600, 2000, 2400} {
		out, back := searchRadii(target)
		candidates, _ := g.strictCandidates(context.Background(), src, target, out, back, strictMaxCrossings)
		for _, l := range candidates {
			loops++
			for key := range pathEdgeKeys(l.path) {
				if _, ok := n.edges[key]; !ok {
					t.Fatalf("target %.0f: loop %v uses a street outside the network", target, l.path)
				}
			}
		}
	}
	if loops == 0 {
		t.Fatal("fixture: no strict loop at all")
	}
}

func TestQuietNetworkStopsAtItsCap(t *testing.T) {
	g := gridGraph(60, 60, 100, 40.0, -77.0)
	n := measure(t, g, 30*60+30, 5000)
	if !n.Capped || n.LengthM != 5000 {
		t.Fatalf("length = %v capped = %v, want 5000 and capped", n.LengthM, n.Capped)
	}
	// 708 km of street in the map, about 50 blocks looked at.
	if len(n.edges) > 55 {
		t.Fatalf("looked at %d blocks for a 5 km cap", len(n.edges))
	}
}

func TestQuietNetworkCancelledIsNotASmallNetwork(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	g := gridGraph(4, 4, 100, 40.0, -77.0)
	if n := g.quietNetwork(ctx, 0, strictMaxCrossings, quietNetworkCapM); n != nil {
		t.Fatalf("cancelled measurement = %+v, want none", n)
	}
	if res := g.SearchCycle(ctx, 40.0, -77.0, 4000, PrefQuietStrict); res.QuietNetwork != nil || res.QuietOffer != nil {
		t.Fatalf("cancelled search reports network %+v offer %+v", res.QuietNetwork, res.QuietOffer)
	}
}

// ring is a square quiet loop of 1200 m, with nodes every 100 m, and nothing
// else.
func ring() *Graph {
	var pts [][2]float64
	for _, side := range [][4]float64{{0, 0, 1, 0}, {300, 0, 0, 1}, {300, 300, -1, 0}, {0, 300, 0, -1}} {
		for i := 0.0; i < 3; i++ {
			pts = append(pts, [2]float64{side[0] + side[2]*100*i, side[1] + side[3]*100*i})
		}
	}
	return newMetreGraph(pts...).seg(classResidential, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 0).b.finalize()
}

func TestStrictOffersALoopOnlyWhenTheTargetDoesNotFit(t *testing.T) {
	g := ring()
	// The band's floor is 1190 m for a 1400 m ask and 1207 m for a 1420 m one,
	// either side of the only loop there is.
	fits := g.SearchCycle(context.Background(), 40.0, -77.0, 1400, PrefQuietStrict)
	if fits.Applied != PrefQuietStrict || fits.QuietOffer != nil || fits.QuietNetwork == nil {
		t.Fatalf("1400 m ask: applied = %d offer = %+v network = %+v, want it served", fits.Applied, fits.QuietOffer, fits.QuietNetwork)
	}
	wantLength(t, "ring", fits.QuietNetwork, 1200)

	misses := g.SearchCycle(context.Background(), 40.0, -77.0, 1420, PrefQuietStrict)
	if misses.Applied != PrefNone || misses.StrictFallback != StrictDistance || misses.QuietOffer == nil {
		t.Fatalf("1420 m ask: applied = %d reason = %q offer = %+v, want an offer", misses.Applied, misses.StrictFallback, misses.QuietOffer)
	}
	if d := misses.QuietOffer.Loop.DistanceM; math.Abs(d-1200) > 6 {
		t.Fatalf("offer = %.1f m, want 1200", d)
	}
	if r := misses.QuietOffer.Report; len(r.Crossings) != 0 || r.RunOnceShare != 1 || r.TurnArounds != 0 {
		t.Fatalf("offer report = %+v, want a plain ring", r)
	}

	// A loop longer than the ask is not a shorter one to offer.
	if res := g.SearchCycle(context.Background(), 40.0, -77.0, 600, PrefQuietStrict); res.Applied != PrefNone || res.QuietOffer != nil {
		t.Fatalf("600 m ask: applied = %d offer = %+v, want neither", res.Applied, res.QuietOffer)
	}
}

func TestStrictOfferKeepsEveryRule(t *testing.T) {
	g := quietIsland(41, 41, 19, 22, 100)
	lat, lng := 40.0+20*metresToDegLat(100), -77.0+20*metresToDegLng(100, 40.0)
	const target = 4000.0
	res := g.SearchCycle(context.Background(), lat, lng, target, PrefQuietStrict)
	wantLength(t, "island", res.QuietNetwork, 24*100)
	if res.QuietOffer == nil {
		t.Fatal("no offer from an island full of loops")
	}
	l := res.QuietOffer.Loop
	if l.DistanceM >= target || l.AreaEfficiency < spurFloor || g.countCrossings(l.path) > strictMaxCrossings {
		t.Fatalf("offer: %.0f m, shape %.2f, %d crossings", l.DistanceM, l.AreaEfficiency, g.countCrossings(l.path))
	}
	if l.path[0] != l.path[len(l.path)-1] || l.path[0] != 20*41+20 {
		t.Fatalf("offer %v does not start and end at the start", l.path)
	}
	for i := 1; i < len(l.path); i++ {
		if attr, ok := g.attrBetween(l.path[i-1], l.path[i]); !ok || !strictQuietAttr(attr) {
			t.Fatalf("offer runs a busy road from %d to %d", l.path[i-1], l.path[i])
		}
	}
	if res.Best == l || res.Applied != PrefNone {
		t.Fatal("the offer was served as the loop asked for")
	}
}

// deadEndRing is a 1200 m ring from the start, node 0, with a dead-end street
// running straight on from each of its other corners, in blocks of stepM.
func deadEndRing(lengthM, stepM float64) *Graph {
	corners := [][2]float64{{0, 0}, {300, 0}, {300, 300}, {0, 300}}
	pts := slices.Clone(corners)
	var streets [][]int64
	for i, c := range corners[1:] {
		street := []int64{int64(i + 1)}
		far := math.Hypot(c[0], c[1])
		for d := stepM; d <= lengthM; d += stepM {
			street = append(street, int64(len(pts)))
			pts = append(pts, [2]float64{c[0] * (1 + d/far), c[1] * (1 + d/far)})
		}
		streets = append(streets, street)
	}
	m := newMetreGraph(pts...).seg(classResidential, 0, 1, 2, 3, 0)
	for _, s := range streets {
		m.seg(classResidential, s...)
	}
	return m.b.finalize()
}

func wantNoLoopFromTheFirstSearch(t *testing.T, g *Graph, target float64) {
	t.Helper()
	out, back := searchRadii(target)
	first, _ := g.strictCandidates(context.Background(), 0, target, out, back, strictMaxCrossings)
	if l := largestCleanUnder(first, target); l != nil {
		t.Fatalf("fixture: the search at %.0f m already has a %.0f m loop", target, l.DistanceM)
	}
}

func TestStrictOfferFindsALoopTheLongSearchOverlooks(t *testing.T) {
	// In every direction the node nearest the length a 6 km search wants is a
	// dead end, and there and back round the ring is too thin to be a loop.
	const target = 6000.0
	g := deadEndRing(2000, 2000)
	wantNoLoopFromTheFirstSearch(t, g, target)
	res := g.SearchCycle(context.Background(), 40.0, -77.0, target, PrefQuietStrict)
	if res.QuietOffer == nil || math.Abs(res.QuietOffer.Loop.DistanceM-1200) > 6 {
		t.Fatalf("offer = %+v, want the 1200 m ring", res.QuietOffer)
	}

	// The shorter searches are what the diagnosis budget pays for, so a spent
	// one runs none of them.
	if res := g.searchStrict(context.Background(), 40.0, -77.0, target, 0, ViaPointOptions{}); res.StrictFallback == StrictServed || res.QuietOffer != nil {
		t.Fatalf("spent budget: reason = %q offer = %+v, want a reason and no offer", res.StrictFallback, res.QuietOffer)
	}
}

func TestStrictOfferKeepsLookingFarBelowTheAsk(t *testing.T) {
	// 12 km dead ends in 100 m blocks. Until a search aims below 4 km the
	// nearest far point is so far down one that the ring is lost in the spur.
	const target = 30_000.0
	g := deadEndRing(12_000, 100)
	wantNoLoopFromTheFirstSearch(t, g, target)
	res := g.SearchCycle(context.Background(), 40.0, -77.0, target, PrefQuietStrict)
	if res.QuietOffer == nil || res.QuietOffer.Loop.DistanceM > 4000 {
		t.Fatalf("offer = %+v, want a loop under 4 km", res.QuietOffer)
	}
}

func TestStrictServesAnInBandLoopAShorterSearchFinds(t *testing.T) {
	// The start is a corner of a 1200 m ring, turned 10 degrees so no corner is
	// on the edge of a compass sector. In each corner's direction a dead-end
	// street from the start has a node at every length a 1400 m search samples,
	// so that search picks only dead ends. 1200 m is inside its band.
	const target = 1400.0
	at := func(r, bearingDeg float64) [2]float64 {
		b := bearingDeg * math.Pi / 180
		return [2]float64{r * math.Sin(b), r * math.Cos(b)}
	}
	pts := [][2]float64{{0, 0}, at(300, 10), at(300*math.Sqrt2, 55), at(300, 100)}
	var streets [][]int64
	for _, bearing := range []float64{15, 48, 105} {
		street := []int64{0}
		for _, f := range farFractions {
			street = append(street, int64(len(pts)))
			pts = append(pts, at(f*target, bearing))
		}
		streets = append(streets, street)
	}
	m := newMetreGraph(pts...).seg(classResidential, 0, 1, 2, 3, 0)
	for _, s := range streets {
		m.seg(classResidential, s...)
	}
	g := m.b.finalize()
	wantNoLoopFromTheFirstSearch(t, g, target)

	res := g.SearchCycle(context.Background(), 40.0, -77.0, target, PrefQuietStrict)
	if res.Applied != PrefQuietStrict || res.StrictFallback != StrictServed || res.Strict == nil || res.PreferredShare != 1 {
		t.Fatalf("applied = %d reason = %q report = %+v, want it served as strict", res.Applied, res.StrictFallback, res.Strict)
	}
	if math.Abs(res.Best.DistanceM-1200) > 6 || res.QuietOffer != nil || res.QuietNetwork == nil {
		t.Fatalf("best = %.0f m offer = %+v network = %+v, want the ring, no offer, a network", res.Best.DistanceM, res.QuietOffer, res.QuietNetwork)
	}
}

func TestStrictOutsideQuietStreetsReportsAnEmptyNetwork(t *testing.T) {
	split, _ := BuildTestSplitGrid(9, 9, 100, 40.0, -77.0, true)
	res := split.SearchCycle(context.Background(), 40.0, -77.0, 800, PrefQuietStrict)
	if res.QuietNetwork == nil || res.QuietNetwork.LengthM != 0 || res.QuietNetwork.Capped || res.QuietOffer != nil {
		t.Fatalf("network = %+v offer = %+v, want a measured zero and no offer", res.QuietNetwork, res.QuietOffer)
	}
}

func TestStrictOutOfTimeKeepsTheOfferItHas(t *testing.T) {
	res := ring().searchStrict(context.Background(), 40.0, -77.0, 1420, 0, ViaPointOptions{})
	if res.QuietNetwork != nil {
		t.Fatalf("network = %+v from a spent budget, want none", res.QuietNetwork)
	}
	if res.Best == nil || res.QuietOffer == nil {
		t.Fatalf("best = %+v offer = %+v: the loops already found were lost", res.Best, res.QuietOffer)
	}
}

func TestStrictOfferIsRarelyWellShort(t *testing.T) {
	// Against what the first search serves when simply asked for less, in steps
	// of 3%, on random towns. Mid-street turn-arounds are cut from both.
	ctx := context.Background()
	offers, short, coarseShort := 0, 0, 0
	for seed := range int64(200) {
		g, src, target, ok := quietAsk(seed, 8, 16, 12000)
		if !ok {
			continue
		}
		search := func(targetM float64) []*Loop {
			out, back := searchRadii(targetM)
			c, _ := g.strictCandidates(ctx, src, targetM, out, back, strictMaxCrossings)
			return c
		}
		found := search(target)
		if _, ok := g.serveStrict(found, target); ok {
			continue
		}
		network := g.quietNetwork(ctx, src, strictMaxCrossings, quietNetworkCapM)
		coarse := g.shorterCandidates(ctx, src, target, network, found)
		finer := g.finerCandidates(ctx, src, target, network, coarse)
		offer, before := largestCleanUnder(g.withoutUTurns(finer), target), largestCleanUnder(g.withoutUTurns(coarse), target)
		if offer == nil || before == nil || inDistanceBand(offer.DistanceM, target) {
			continue
		}
		if res := strictAt(g, src, target); res.QuietOffer != nil && res.QuietOffer.Report.Padding == nil && res.QuietOffer.Loop.DistanceM != offer.DistanceM {
			t.Fatalf("seed %d: offered %.0f m, the finer pass found %.0f", seed, res.QuietOffer.Loop.DistanceM, offer.DistanceM)
		}
		offers++
		best := 0.0
		for ask := target * 0.97; ask*(1+distanceBand) > best && ask > target*0.05; ask *= 0.97 {
			if res, ok := g.serveStrict(search(ask), ask); ok && res.Best.DistanceM < target {
				for _, l := range g.withoutUTurns([]*Loop{res.Best}) {
					best = math.Max(best, l.DistanceM)
				}
			}
		}
		if offer.DistanceM < 0.95*best {
			short++
		}
		if before.DistanceM < 0.95*best {
			coarseShort++
		}
	}
	t.Logf("%d offers: %d more than 5%% short, %d without the finer pass", offers, short, coarseShort)
	if offers < 50 || short*20 > offers || coarseShort <= short {
		t.Fatalf("%d offers, %d more than 5%% short, %d without the finer pass", offers, short, coarseShort)
	}
}

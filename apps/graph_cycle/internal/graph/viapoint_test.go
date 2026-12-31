package graph

import (
	"context"
	"flag"
	"fmt"
	"math"
	"math/rand"
	"slices"
	"testing"
	"time"
)

// TestViaPointAgainstTheFarPointSearch prints a table of both searches with
// -spike.asks=90 and -spike.tries=200 or 2000. The defaults keep the same test
// cheap.
var (
	spikeAsks  = flag.Int("spike.asks", 6, "strict asks per kind of town in the via-point comparison")
	spikeTries = flag.Int("spike.tries", 200, "via-point tries per ask in the comparison")
)

type spikeKind struct {
	name                  string
	side                  int
	blockM, missing, busy float64
}

// Synthetic towns, not map data: a jittered lattice with a share of its streets
// missing and a share of its rows and columns busy.
var spikeKinds = []spikeKind{
	{"dense grid", 28, 120, 0.03, 0.08},
	{"medium suburb", 28, 150, 0.25, 0.15},
	{"loop-poor", 28, 150, 0.45, 0.10},
}

var spikeTargets = []float64{3000, 5000, 10000}

func spikeTown(r *rand.Rand, k spikeKind) *Graph {
	b := newBuilder()
	id := func(row, col int) int64 { return int64(row*k.side + col) }
	busyRow, busyCol := make([]bool, k.side), make([]bool, k.side)
	for i := range k.side {
		busyRow[i], busyCol[i] = r.Float64() < k.busy, r.Float64() < k.busy
		for j := range k.side {
			x, y := float64(j)+0.3*(r.Float64()-0.5), float64(i)+0.3*(r.Float64()-0.5)
			b.addNode(id(i, j), Coord{Lat: 40.0 + metresToDegLat(y*k.blockM), Lng: -77.0 + metresToDegLng(x*k.blockM, 40.0)})
		}
	}
	street := func(onBusy bool, u, v int64) {
		switch {
		case onBusy:
			b.addSegment(u, v, classArterial)
		case r.Float64() > k.missing:
			b.addSegment(u, v, classResidential)
		}
	}
	for i := range k.side {
		for j := range k.side {
			if j+1 < k.side {
				street(busyRow[i], id(i, j), id(i, j+1))
			}
			if i+1 < k.side {
				street(busyCol[j], id(i, j), id(i+1, j))
			}
		}
	}
	return b.finalize()
}

type spikeAsk struct {
	g       *Graph
	src     int32
	targetM float64
}

// spikeAsksFor draws n asks of one kind of town, each from a start whose quiet
// network is at least as long as the loop asked for. A start that fails that is
// drawn again, so the asks say nothing about how often a start has no chance.
func spikeAsksFor(k spikeKind, n int) []spikeAsk {
	var asks []spikeAsk
	for seed := int64(1); len(asks) < n; seed++ {
		r := rand.New(rand.NewSource(seed))
		g := spikeTown(r, k)
		targetM := spikeTargets[len(asks)%len(spikeTargets)]
		for range 20 {
			src := int32(r.Intn(g.NumNodes()))
			if !g.touchesQuiet(src) {
				continue
			}
			if net := g.quietNetwork(context.Background(), src, strictMaxCrossings, quietNetworkCapM); net.LengthM >= targetM {
				asks = append(asks, spikeAsk{g, src, targetM})
				break
			}
		}
	}
	return asks
}

// viaAlone is SearchViaPointAlone with an empty offer in place of nil.
func viaAlone(g *Graph, lat, lng, targetM float64, tries int) QuietOffer {
	best, _ := g.SearchViaPointAlone(context.Background(), lat, lng, targetM, ViaPointOptions{Tries: tries})
	if best == nil {
		return QuietOffer{}
	}
	return *best
}

func (a spikeAsk) viaPoint(tries int) (*Loop, *StrictReport) {
	res := viaAlone(a.g, a.g.lat[a.src], a.g.lng[a.src], a.targetM, tries)
	return res.Loop, res.Report
}

func (a spikeAsk) farPoint() (*Loop, *StrictReport) {
	res := strictAt(a.g, a.src, a.targetM)
	if res.Applied != PrefQuietStrict {
		return nil, nil
	}
	return res.Best, res.Strict
}

// checkStrictLoop holds a loop to every strict rule, reading the graph rather
// than the report.
func checkStrictLoop(t *testing.T, g *Graph, src int32, targetM float64, l *Loop) {
	t.Helper()
	p := l.path
	if len(p) < 4 || p[0] != src || p[len(p)-1] != src {
		t.Fatalf("the loop does not start and end at the start: %v", p)
	}
	for i := 1; i < len(p); i++ {
		e, ok := g.edgeBetween(p[i-1], p[i])
		if !ok || !g.strictQuiet(e) {
			t.Fatalf("step %d→%d is not a quiet street", p[i-1], p[i])
		}
		if i+1 < len(p) && p[i-1] == p[i+1] && !g.streetEnd(p[i]) {
			t.Fatalf("the loop turns round mid-street at node %d", p[i])
		}
	}
	if n := g.countCrossings(p); n > strictMaxCrossings {
		t.Fatalf("%d crossings, the cap is %d", n, strictMaxCrossings)
	}
	if !inDistanceBand(l.DistanceM, targetM) {
		t.Fatalf("%.0f m is outside the band round %.0f m", l.DistanceM, targetM)
	}
	if math.Abs(g.pathLengthM(p)-l.DistanceM) > 1e-6 {
		t.Fatalf("the loop says %.1f m and its path measures %.1f m", l.DistanceM, g.pathLengthM(p))
	}
}

func TestViaPointFindsAKnownLoop(t *testing.T) {
	g, _ := BuildTestSpurRing(40.0, -77.0, 200, 150)
	res := viaAlone(g, 40.0, -77.0, 1190, 100)
	if res.Loop == nil {
		t.Fatal("no loop found on a 1200 m ring")
	}
	src, _ := g.NearestNode(40.0, -77.0)
	checkStrictLoop(t, g, src, 1190, res.Loop)
	if math.Abs(res.Loop.DistanceM-1200) > 5 {
		t.Fatalf("got %.1f m, want the 1200 m ring for an ask of 1190 m", res.Loop.DistanceM)
	}
	if res.Report.RunOnceShare != 1 || res.Report.TurnArounds != 0 {
		t.Fatalf("the ring is run once with no turn: got share %v, %d turns", res.Report.RunOnceShare, res.Report.TurnArounds)
	}
}

func TestViaPointPadsAShortLoopToTheTarget(t *testing.T) {
	g, _ := BuildTestSpurRing(40.0, -77.0, 200, 150)
	res := viaAlone(g, 40.0, -77.0, 1600, 100)
	if res.Loop == nil {
		t.Fatal("no loop found: the ring and its 200 m dead end make 1600 m")
	}
	src, _ := g.NearestNode(40.0, -77.0)
	checkStrictLoop(t, g, src, 1600, res.Loop)
	if math.Abs(res.Loop.DistanceM-1600) > padCloseM {
		t.Fatalf("got %.1f m, want within %.0f m of 1600", res.Loop.DistanceM, padCloseM)
	}
	if res.Report.Padding == nil || res.Report.TurnArounds < 1 {
		t.Fatalf("got report %+v, want a padded loop with a dead-end turn", res.Report)
	}
}

func TestViaPointPaddedLoopsTurnOnlyAtStreetEnds(t *testing.T) {
	padded := 0
	for _, k := range spikeKinds {
		for _, a := range spikeAsksFor(k, 12) {
			res := viaAlone(a.g, a.g.lat[a.src], a.g.lng[a.src], a.targetM, 60)
			if res.Loop == nil {
				continue
			}
			checkStrictLoop(t, a.g, a.src, a.targetM, res.Loop)
			if res.Report.Padding != nil {
				padded++
				if res.Report.Padding.Spurs != res.Report.TurnArounds {
					t.Fatalf("a padded loop reports %+v for %d turn-arounds", res.Report.Padding, res.Report.TurnArounds)
				}
			}
		}
	}
	if padded == 0 {
		t.Fatal("no ask was served a padded loop, so the rule was not exercised")
	}
}

func TestViaPointFindsNothingOnADeadEndStreet(t *testing.T) {
	g := lineGraph(40, 100, 40.0, -77.0)
	res := viaAlone(g, g.lat[20], g.lng[20], 2000, 100)
	if res.Loop != nil {
		t.Fatalf("a street with no loop gave one of %.0f m", res.Loop.DistanceM)
	}
}

func TestViaPointIsRepeatable(t *testing.T) {
	a := spikeAsksFor(spikeKinds[1], 1)[0]
	first, _ := a.viaPoint(150)
	again, _ := a.viaPoint(150)
	if first == nil || again == nil {
		t.Fatal("no loop found on a medium suburb")
	}
	if !slices.Equal(first.path, again.path) {
		t.Fatal("the same seed gave two different loops")
	}
}

type spikeTally struct {
	asks, served, onTarget, both, only int
	once, crossings, turns, offPct     float64
	oncePaired                         float64
	wall, worst                        time.Duration
}

func (s *spikeTally) add(l *Loop, r *StrictReport, targetM float64, took time.Duration) {
	s.asks++
	s.wall += took
	s.worst = max(s.worst, took)
	if r == nil {
		return
	}
	s.served++
	s.once += r.RunOnceShare
	s.crossings += float64(len(r.Crossings))
	s.turns += float64(r.TurnArounds)
	s.offPct += 100 * math.Abs(l.DistanceM-targetM) / targetM
	if l.DistanceM >= targetM && l.DistanceM <= targetM+40 {
		s.onTarget++
	}
}

func (s spikeTally) row(kind, engine string) string {
	n := math.Max(float64(s.served), 1)
	paired := "n/a"
	if s.both > 0 {
		paired = fmt.Sprintf("%.3f", s.oncePaired/float64(s.both))
	}
	return fmt.Sprintf("| %s | %s | %d/%d | %d | %.3f | %s | %.2f | %.2f | %.2f | %d | %.1f | %.1f |",
		kind, engine, s.served, s.asks, s.only, s.once/n, paired, s.crossings/n, s.turns/n, s.offPct/n, s.onTarget,
		float64(s.wall.Microseconds())/1000/float64(s.asks), float64(s.worst.Microseconds())/1000)
}

// The comparison behind the spike's write-up. Every loop either search serves is
// also held to the strict rules, so it is a test at any size.
func TestViaPointAgainstTheFarPointSearch(t *testing.T) {
	t.Logf("%d asks per kind, %d via-point tries per ask", *spikeAsks, *spikeTries)
	t.Log("| town | search | served | served alone | run once | run once, both served | crossings | turn-arounds | distance off % | within 40 m over | mean ms | worst ms |")
	servedByVia := 0
	for _, k := range spikeKinds {
		var via, far, both spikeTally
		for _, a := range spikeAsksFor(k, *spikeAsks) {
			began := time.Now()
			vl, vr := a.viaPoint(*spikeTries)
			viaTook := time.Since(began)
			began = time.Now()
			fl, fr := a.farPoint()
			farTook := time.Since(began)

			began = time.Now()
			on := bothAt(a, ViaPointOptions{Tries: *spikeTries})
			both.add(on.Best, on.Strict, a.targetM, time.Since(began))
			via.add(vl, vr, a.targetM, viaTook)
			far.add(fl, fr, a.targetM, farTook)
			if vl != nil {
				checkStrictLoop(t, a.g, a.src, a.targetM, vl)
				servedByVia++
			}
			if fl != nil {
				checkStrictLoop(t, a.g, a.src, a.targetM, fl)
			}
			switch {
			case vl != nil && fl != nil:
				via.both, far.both = via.both+1, far.both+1
				via.oncePaired += vr.RunOnceShare
				far.oncePaired += fr.RunOnceShare
			case vl != nil:
				via.only++
			case fl != nil:
				far.only++
			}
		}
		t.Log(both.row(k.name, "both (switch on)"))
		t.Log(far.row(k.name, "far-point (switch off)"))
		t.Log(via.row(k.name, "via-point alone"))
	}
	if servedByVia == 0 {
		t.Fatal("the via-point search served no ask of any kind")
	}
}

func benchmarkSpike(b *testing.B, k spikeKind, run func(spikeAsk)) {
	asks := spikeAsksFor(k, 9)
	b.ResetTimer()
	for i := range b.N {
		run(asks[i%len(asks)])
	}
}

func BenchmarkSpikeSearch(b *testing.B) {
	for _, k := range spikeKinds {
		b.Run(k.name+"/far-point", func(b *testing.B) {
			benchmarkSpike(b, k, func(a spikeAsk) { a.farPoint() })
		})
		for _, tries := range []int{200, 2000} {
			b.Run(fmt.Sprintf("%s/via-point-%d", k.name, tries), func(b *testing.B) {
				benchmarkSpike(b, k, func(a spikeAsk) { a.viaPoint(tries) })
			})
		}
	}
}

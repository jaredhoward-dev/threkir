package graph

import (
	"context"
	"math"
	"runtime"
	"slices"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

func judged(distanceM, once float64, crossings int) *QuietOffer {
	return &QuietOffer{
		Loop:   &Loop{DistanceM: distanceM, AreaEfficiency: 0.5},
		Report: &StrictReport{RunOnceShare: once, Crossings: make([]Crossing, crossings)},
	}
}

func TestStrictOrder(t *testing.T) {
	const target = 10000
	cases := []struct {
		name          string
		better, worse *QuietOffer
	}{
		{"on the 5% edge beats just past it, however clean", judged(10500, 0.5, 2), judged(10501, 1, 0)},
		{"on the 5% edge below beats just past it", judged(9500, 0.5, 2), judged(9499, 1, 0)},
		{"inside 5% the cleaner wins though farther off", judged(10500, 0.91, 2), judged(10000, 0.90, 0)},
		{"inside 5% the cleaner wins though shorter", judged(9500, 0.91, 0), judged(10000, 0.90, 0)},
		{"outside 5% the nearer wins though less clean", judged(10600, 0.6, 2), judged(10700, 1, 0)},
		{"outside 5% the nearer wins across the ask", judged(9300, 0.6, 0), judged(10800, 1, 0)},
		{"equally clean inside 5%, the nearer wins", judged(10100, 0.9, 2), judged(9800, 0.9, 0)},
		{"equally near outside 5%, the cleaner wins", judged(9200, 0.9, 2), judged(10800, 0.8, 0)},
		{"level on both, fewer crossings win", judged(10100, 0.9, 1), judged(9900, 0.9, 2)},
	}
	for _, c := range cases {
		if strictOrder(c.better, c.worse, target) >= 0 || strictOrder(c.worse, c.better, target) <= 0 {
			t.Errorf("%s: the order is wrong or not the same both ways round", c.name)
		}
		if betterStrict(c.better, c.worse, target) != c.better || betterStrict(c.worse, c.better, target) != c.better {
			t.Errorf("%s: the pick depends on which was found first", c.name)
		}
	}
	a, b := judged(10000, 0.9, 0), judged(10000, 0.9, 0)
	a.Loop.path, b.Loop.path = []int32{0, 1, 2, 0}, []int32{0, 2, 1, 0}
	if strictOrder(a, b, target) >= 0 || strictOrder(b, a, target) <= 0 {
		t.Error("two loops level on everything are not told apart by their paths")
	}
}

func bothAt(a spikeAsk, via ViaPointOptions) CycleResult {
	return a.g.SearchQuietStrict(context.Background(), a.g.lat[a.src], a.g.lng[a.src], a.targetM, nil, via)
}

// Every loop served with the switch on is held to the strict rules. The far-point
// search runs exactly when the via-point one has nothing within 5%, and what is
// then served is never worse by the owner's rule than its best unpadded loop. (A
// padded one can be better: its base can come from the searches for a shorter
// loop, which run only when nothing fits.) Between them the asks have to show each
// search winning and the via-point one serving an ask the other cannot.
func TestTheViaPointSearchServesWhatTheFarPointSearchCannot(t *testing.T) {
	rescued, viaWon, farWon, skipped := 0, 0, 0, 0
	for _, k := range spikeKinds {
		for i, a := range spikeAsksFor(k, 24) {
			// Few tries leave the far-point search something to win.
			tries := []int{200, 5}[i%2]
			off, on := bothAt(a, ViaPointOptions{}), bothAt(a, ViaPointOptions{Tries: tries})
			if off.ViaPoint != nil {
				t.Fatal("the second search ran with the switch off")
			}
			if on.ViaPoint == nil || on.ViaPoint.Tries != tries || on.ViaPoint.OutOfTime {
				t.Fatalf("the second search reports %+v for %d tries with no budget", on.ViaPoint, tries)
			}
			alone, _ := a.g.SearchViaPointAlone(context.Background(), a.g.lat[a.src], a.g.lng[a.src], a.targetM, ViaPointOptions{Tries: tries})
			enough := alone != nil && nearAsked(alone.Loop.DistanceM, a.targetM)
			if on.ViaPoint.FarPointRun == enough {
				t.Fatalf("via-point has a loop within 5%%: %v, and the far-point search run: %v", enough, on.ViaPoint.FarPointRun)
			}
			if on.Strict == nil {
				if off.Strict != nil {
					t.Fatal("switching the second search on lost a loop the first one serves")
				}
				if on.ViaPoint.Won || on.StrictFallback == StrictServed {
					t.Fatalf("an unserved ask reports won %v, reason %q", on.ViaPoint.Won, on.StrictFallback)
				}
				continue
			}
			checkStrictLoop(t, a.g, a.src, a.targetM, on.Best)
			if off.Strict == nil {
				rescued++
			} else if !on.ViaPoint.FarPointRun {
				skipped++
				if !on.ViaPoint.Won || !slices.Equal(on.Best.path, alone.Loop.path) {
					t.Fatal("the far-point search was skipped and the loop served is not the via-point search's best")
				}
			} else if off.Strict.Padding == nil && strictOrder(&QuietOffer{off.Best, off.Strict}, &QuietOffer{on.Best, on.Strict}, a.targetM) < 0 {
				t.Fatalf("served %.0f m, %.3f once, for an ask of %.0f m where the first search has %.0f m, %.3f once",
					on.Best.DistanceM, on.Strict.RunOnceShare, a.targetM, off.Best.DistanceM, off.Strict.RunOnceShare)
			}
			if on.ViaPoint.Won {
				viaWon++
			} else {
				farWon++
			}
		}
	}
	if rescued == 0 || viaWon == 0 || farWon == 0 || skipped == 0 {
		t.Fatalf("%d asks rescued, %d won by the via-point search and %d by the far-point one, %d the other serves too without it: all four have to happen", rescued, viaWon, farWon, skipped)
	}
}

func TestTheViaPointBudgetIsAHardStopAndKeepsTheFirstSearchsLoop(t *testing.T) {
	a := spikeAsksFor(spikeKinds[1], 3)[2]
	off := bothAt(a, ViaPointOptions{})
	if off.Strict == nil {
		t.Fatal("the far-point search has to serve this ask")
	}
	began := time.Now()
	on := bothAt(a, ViaPointOptions{Tries: 1 << 30, Budget: 150 * time.Millisecond})
	if took := time.Since(began); took > 3*time.Second {
		t.Fatalf("a budget of 150 ms took %v", took)
	}
	if on.Strict == nil || !on.ViaPoint.OutOfTime || on.ViaPoint.Tries == 0 {
		t.Fatalf("out of time with something found: got %+v", on.ViaPoint)
	}
	if on = bothAt(a, ViaPointOptions{Tries: 200, Budget: 1}); on.Strict == nil || on.ViaPoint.Won || on.ViaPoint.Tries != 0 || !on.ViaPoint.OutOfTime {
		t.Fatalf("with no time at all the first search's loop has to be served: got %+v", on.ViaPoint)
	}
}

func TestTheViaPointSearchStopsWithTheRequest(t *testing.T) {
	a := spikeAsksFor(spikeKinds[0], 1)[0]
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	if found := a.g.viaPointLoops(ctx, a.src, a.targetM, 1<<30); found.tries != 0 || len(found.loops()) != 0 {
		t.Fatalf("a request that is gone still drew %d tries", found.tries)
	}
}

// expiring is a context that ends after its Err has been asked a set number of
// times, so a search can be stopped part way without a clock.
type expiring struct {
	context.Context
	left, after int
}

func (c *expiring) Err() error {
	if c.left--; c.left < 0 {
		c.after++
		return context.DeadlineExceeded
	}
	return nil
}

func TestTheFarPointAndPlainSearchesStopPartWayAndKeepWhatTheyFound(t *testing.T) {
	a := spikeAsksFor(spikeKinds[0], 3)[2]
	outRadius, returnRadius := searchRadii(a.targetM)
	searches := map[string]func(context.Context) []*Loop{
		"far-point": func(ctx context.Context) []*Loop {
			loops, _ := a.g.strictCandidates(ctx, a.src, a.targetM, outRadius, returnRadius, strictMaxCrossings)
			return loops
		},
		"plain": func(ctx context.Context) []*Loop {
			return a.g.softCandidates(ctx, a.src, a.targetM, outRadius, returnRadius, PrefNone)
		},
	}
	for name, run := range searches {
		whole := &expiring{Context: context.Background(), left: 1 << 30}
		all := run(whole)
		asked := 1<<30 - whole.left
		cut := &expiring{Context: context.Background(), left: asked / 2}
		if some := run(cut); len(some) == 0 || len(some) >= len(all) {
			t.Errorf("%s: stopped half way with %d loops, the whole search finds %d", name, len(some), len(all))
		}
		if cut.after > 3 {
			t.Errorf("%s: went on asking %d times after its time ran out", name, cut.after)
		}
	}
}

func TestNoTimeForTheFarPointSearch(t *testing.T) {
	plain := 0
	for _, a := range spikeAsksFor(spikeKinds[2], 12) {
		res := bothAt(a, ViaPointOptions{Tries: 200, StrictLimit: -1})
		if res.ViaPoint == nil || !res.ViaPoint.FarPointRun || !res.ViaPoint.FarPointOutOfTime || res.ViaPoint.PlainOutOfTime {
			t.Fatalf("got %+v, want only the strict searches out of time", res.ViaPoint)
		}
		if res.Strict != nil || res.StrictFallback != StrictUndetermined || res.Unfinished {
			t.Fatalf("got reason %q, unfinished %v, want undetermined", res.StrictFallback, res.Unfinished)
		}
		want := a.g.searchCycle(context.Background(), a.g.lat[a.src], a.g.lng[a.src], a.targetM, PrefNone)
		if (res.Best == nil) != (want.Best == nil) {
			t.Fatal("the plain search does not answer as it does alone")
		}
		if res.Best != nil {
			plain++
			if !slices.Equal(res.Best.path, want.Best.path) {
				t.Fatal("the plain loop served is not the plain search's")
			}
		}
		if res = bothAt(a, ViaPointOptions{Tries: 200, StrictLimit: -1, PlainLimit: -1}); res.Best != nil || !res.Unfinished || !res.ViaPoint.PlainOutOfTime {
			t.Fatalf("with no time at all: best %v, unfinished %v", res.Best, res.Unfinished)
		}
	}
	if plain == 0 {
		t.Fatal("no ask was given a plain loop")
	}
}

// The via-point loop is in the band but not within 5%, so the far-point search is
// wanted, and has no time.
func TestAFarPointSearchOutOfTimeLeavesTheViaPointLoop(t *testing.T) {
	g, _ := BuildTestSpurRing(40.0, -77.0)
	src, _ := g.NearestNode(40.0, -77.0)
	loops, best, _, _ := g.viaPointFirst(context.Background(), src, 1300, ViaPointOptions{Tries: 50}, &ViaPointStats{})
	if len(loops) == 0 || best == nil || nearAsked(best.Loop.DistanceM, 1300) {
		t.Fatalf("the 1200 m ring has to be in the band of 1300 m and not within 5%%: got %v", best)
	}
	gone, cancel := context.WithCancel(context.Background())
	cancel()
	far, _ := g.strictCandidates(gone, src, 1300, 2000, 2600, strictMaxCrossings)
	if got := g.judgeWithFar(gone, best, far, 1300, ViaPointOptions{Tries: 50}); len(far) != 0 || got != best {
		t.Fatalf("got %v from %d far-point loops, want the via-point loop", got, len(far))
	}
}

// Wherever the clock stops the strict searches, "no quiet loop near the length" is
// said only when every one of them ran to its end. With two dead ends there is
// such a loop, found by padding, the last step; with one there is none.
func TestDistanceIsNeverTheReasonForACutSearch(t *testing.T) {
	cases := []struct {
		spurs   []float64
		targets []float64
		whole   StrictFallback
	}{
		{[]float64{150, 150}, []float64{1800, 1900, 2000, 2100}, StrictServed},
		{[]float64{150}, []float64{2000, 2100}, StrictDistance},
	}
	for _, c := range cases {
		g, _ := BuildTestSpurRing(40.0, -77.0, c.spurs...)
		src, _ := g.NearestNode(40.0, -77.0)
		for _, target := range c.targets {
			// With no via-point tries, everything falls to the later steps.
			run := func(left int) (StrictFallback, *ViaPointStats, *expiring) {
				ctx, stats := &expiring{Context: context.Background(), left: left}, &ViaPointStats{}
				_, reason, _ := g.strictStages(ctx, src, target, nil, ViaPointOptions{}, stats)
				return reason, stats, ctx
			}
			reason, _, whole := run(1 << 30)
			if reason != c.whole {
				t.Fatalf("%v, %.0f m with all the time it wants: reason = %q, want %q", c.spurs, target, reason, c.whole)
			}
			afterFar := 0
			for left := range 1<<30 - whole.left {
				reason, stats, _ := run(left)
				if reason == StrictDistance {
					t.Fatalf("%v, %.0f m: stopped after %d checks, far-point cut %v, and the reason is distance", c.spurs, target, left, stats.FarPointOutOfTime)
				}
				if stats.FarPointRun && !stats.FarPointOutOfTime && reason == StrictUndetermined {
					afterFar++
				}
			}
			if afterFar == 0 {
				t.Fatalf("%v, %.0f m: no stop fell after the far-point search", c.spurs, target)
			}

			// The switch-off path, past its own limit and inside it.
			if res := g.searchStrict(context.Background(), 40.0, -77.0, target, 0); res.StrictFallback != StrictUndetermined {
				t.Fatalf("%v, %.0f m, switch off, out of time: reason = %q, want undetermined", c.spurs, target, res.StrictFallback)
			}
			if res := strictAt(g, src, target); res.StrictFallback != c.whole {
				t.Fatalf("%v, %.0f m, switch off: reason = %q, want %q", c.spurs, target, res.StrictFallback, c.whole)
			}
		}
	}
}

func TestAPlainSearchCutShortServesOnlyALoopNearTheLength(t *testing.T) {
	// A ring of 1200 m is all there is, so 4000 m has a plain loop and it is far
	// too short. The search is stopped after its first way home.
	g, _ := BuildTestSpurRing(40.0, -77.0)
	ask := func(ctx context.Context, target float64) CycleResult {
		return g.SearchQuietStrict(ctx, 40.0, -77.0, target, nil, ViaPointOptions{Tries: 5, StrictLimit: -1})
	}
	if res := ask(context.Background(), 4000); res.Unfinished || res.Best == nil {
		t.Fatalf("a finished plain search: unfinished %v, best %v, want its short loop", res.Unfinished, res.Best)
	}
	for _, c := range []struct {
		target     float64
		unfinished bool
	}{{4000, true}, {1200, false}} {
		res := g.plainLoop(&expiring{Context: context.Background(), left: 2}, 40.0, -77.0, c.target, &ViaPointStats{})
		if res.Unfinished != c.unfinished || (res.Best == nil) != c.unfinished {
			t.Fatalf("%.0f m, cut short: unfinished %v with best %v, want unfinished %v", c.target, res.Unfinished, res.Best, c.unfinished)
		}
	}
}

func TestStrictSlots(t *testing.T) {
	a := spikeAsksFor(spikeKinds[1], 1)[0]
	slots := NewStrictSlots(1)
	via := ViaPointOptions{Tries: 20, Slots: slots}

	slots <- struct{}{}
	busy := via
	busy.StrictLimit = 20 * time.Millisecond
	res := bothAt(a, busy)
	if !res.ViaPoint.NoSlot || res.ViaPoint.Tries != 0 || res.ViaPoint.FarPointRun || res.StrictFallback != StrictUndetermined || res.Best == nil {
		t.Fatalf("every slot taken: %+v, reason %q, best %v; want the plain loop, undetermined", res.ViaPoint, res.StrictFallback, res.Best)
	}
	<-slots

	want := bothAt(a, ViaPointOptions{Tries: 20})
	via.StrictLimit = time.Minute
	var wg sync.WaitGroup
	got := make([]CycleResult, 12)
	for i := range got {
		wg.Go(func() { got[i] = bothAt(a, via) })
	}
	wg.Wait()
	for _, res := range got {
		if res.ViaPoint.NoSlot || res.Strict == nil || !slices.Equal(res.Best.path, want.Best.path) {
			t.Fatalf("a waiting ask got %+v and reason %q, want the loop it gets alone", res.ViaPoint, res.StrictFallback)
		}
	}
	if len(slots) != 0 {
		t.Fatalf("%d slots were not given back", len(slots))
	}
}

func TestStrictSlotsHoldTheirLimit(t *testing.T) {
	slots := NewStrictSlots(2)
	var in, most atomic.Int32
	var wg sync.WaitGroup
	for range 40 {
		wg.Go(func() {
			if !slots.take(context.Background()) {
				t.Error("no slot with no time limit")
				return
			}
			defer slots.give()
			n := in.Add(1)
			for m := most.Load(); n > m && !most.CompareAndSwap(m, n); m = most.Load() {
			}
			runtime.Gosched()
			in.Add(-1)
		})
	}
	wg.Wait()
	if most.Load() > 2 {
		t.Fatalf("%d ran at once, the limit is 2", most.Load())
	}
}

func TestViaReachTakesTheNearestNodesUpToItsLimit(t *testing.T) {
	g, _ := BuildTestGrid(30, 30, 100, 40.0, -77.0)
	src, _ := g.NearestNode(40.0+15*metresToDegLat(100), -77.0+15*metresToDegLng(100, 40.0))
	// The four corners are folded into the streets that meet there.
	size := func(l *viaLocal) int { return len(l.busy) }
	all, _ := g.viaReach(context.Background(), src, 1e6, 1<<30)
	some, junctions := g.viaReach(context.Background(), src, 1e6, 200)
	if size(all) != 900-4 || size(some) > 200 || size(some) < 150 || len(junctions) == 0 {
		t.Fatalf("reached %d nodes without a limit and %d with one of 200", size(all), size(some))
	}
	for i := range some.x {
		if d := math.Abs(some.x[i]) + math.Abs(some.y[i]); d > 1200 {
			t.Fatalf("a node %.0f m away was taken in ahead of nearer ones", d)
		}
	}
}

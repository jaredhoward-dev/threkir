package graph

import (
	"context"
	"slices"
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

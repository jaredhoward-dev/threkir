package graph

import (
	"fmt"
	"hash/fnv"
	"testing"
)

// The digest below was taken from the code before the via-point search was
// wired in. It covers the loop, the report, the reason and the offer of every
// ask, so a change to what the service answers with the switch off moves it.
//
// A loop is its measurements and not its nodes: the spike grids are symmetric,
// so two loops can tie exactly, and the last bit of a float decides between
// them differently on arm64 (fused multiply-add) and amd64.
const strictOffDigest = "ba0105b353f4aa56"

func strictDigest(results []CycleResult) string {
	h := fnv.New64a()
	loop := func(l *Loop) {
		if l == nil {
			fmt.Fprint(h, "none;")
			return
		}
		fmt.Fprintf(h, "%d %.1f %.6f;", len(l.path), l.DistanceM, l.AreaEfficiency)
	}
	report := func(r *StrictReport) {
		if r == nil {
			fmt.Fprint(h, "none;")
			return
		}
		fmt.Fprintf(h, "%d %.6f %d %t;", len(r.Crossings), r.RunOnceShare, r.TurnArounds, r.Padding != nil)
	}
	for _, res := range results {
		loop(res.Best)
		loop(res.LargestClean)
		report(res.Strict)
		fmt.Fprintf(h, "%s %s %.6f;", res.Applied, res.StrictFallback, res.PreferredShare)
		if res.QuietOffer != nil {
			loop(res.QuietOffer.Loop)
			report(res.QuietOffer.Report)
		}
	}
	return fmt.Sprintf("%016x", h.Sum64())
}

func TestStrictAnswersAreUnchangedWithTheViaPointSearchOff(t *testing.T) {
	var results []CycleResult
	served, padded := 0, 0
	for _, k := range spikeKinds {
		for _, a := range spikeAsksFor(k, 9) {
			res := strictAt(a.g, a.src, a.targetM)
			results = append(results, res)
			if res.Strict != nil {
				served++
				if res.Strict.Padding != nil {
					padded++
				}
			}
		}
	}
	if served == 0 || served == len(results) || padded == 0 {
		t.Fatalf("%d of %d asks served, %d padded: the pin has to cover served, padded and unserved asks", served, len(results), padded)
	}
	if got := strictDigest(results); got != strictOffDigest {
		t.Fatalf("strict answers changed: digest %s, want %s", got, strictOffDigest)
	}
}

package graph

import (
	"cmp"
	"context"
	"math"
	"slices"
)

// strictNearBand is how close to the length asked for a strict loop has to be to
// be judged on repeated streets rather than on its length. The owner's rule: a
// loop within it beats one that is not; among those within it the one with the
// least street run twice wins; when none is, the one nearest the length does.
const strictNearBand = 0.05

func nearAsked(distanceM, targetM float64) bool {
	return math.Abs(distanceM-targetM) <= strictNearBand*targetM
}

// strictOrder compares two strict loops for an ask of targetM, whichever search
// each came from: negative when a is the better one. What the owner's rule
// leaves level goes to fewer crossings, then fewer turn-arounds, then the
// rounder loop, then the path itself, so the answer never depends on the order
// the loops were found in.
func strictOrder(a, b *QuietOffer, targetM float64) int {
	near := func(o *QuietOffer) int {
		if nearAsked(o.Loop.DistanceM, targetM) {
			return 0
		}
		return 1
	}
	off := func(o *QuietOffer) float64 { return snapToQuantum(math.Abs(o.Loop.DistanceM - targetM)) }
	if c := cmp.Compare(near(a), near(b)); c != 0 {
		return c
	}
	nearer := cmp.Compare(off(a), off(b))
	cleaner := cmp.Compare(snapToQuantum(b.Report.RunOnceShare), snapToQuantum(a.Report.RunOnceShare))
	first, second := cleaner, nearer
	if near(a) != 0 {
		first, second = nearer, cleaner
	}
	return cmp.Or(first, second,
		cmp.Compare(len(a.Report.Crossings), len(b.Report.Crossings)),
		cmp.Compare(a.Report.TurnArounds, b.Report.TurnArounds),
		cmp.Compare(b.Loop.AreaEfficiency, a.Loop.AreaEfficiency),
		slices.Compare(a.Loop.path, b.Loop.path))
}

// betterStrict is the better of two loops by strictOrder. Either may be nil.
func betterStrict(a, b *QuietOffer, targetM float64) *QuietOffer {
	if a == nil || (b != nil && strictOrder(b, a, targetM) < 0) {
		return b
	}
	return a
}

// judgeStrict is the loop to serve from candidates that keep every other strict
// rule, or nil when none is within distanceBand of the length asked for. Unless
// one is already within strictNearBand with no street run twice, which no padded
// loop can beat, the short ones are padded with dead-end spurs, until ctx ends,
// and what comes of it is judged with the rest. short is the
// longest padded loop still below the band, for the offer when best is nil.
func (g *Graph) judgeStrict(ctx context.Context, candidates []*Loop, targetM float64) (best, short *QuietOffer) {
	for _, c := range candidates {
		if c.AreaEfficiency >= spurFloor && inDistanceBand(c.DistanceM, targetM) {
			best = betterStrict(best, &QuietOffer{Loop: c, Report: g.strictReport(c.path)}, targetM)
		}
	}
	if best != nil && nearAsked(best.Loop.DistanceM, targetM) && best.Report.RunOnceShare == 1 {
		return best, nil
	}
	for _, p := range g.paddedLoops(ctx, candidates, targetM) {
		if inDistanceBand(p.Loop.DistanceM, targetM) {
			best = betterStrict(best, p, targetM)
		} else if short == nil || p.Loop.DistanceM > short.Loop.DistanceM {
			short = p
		}
	}
	return best, short
}

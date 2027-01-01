package graph

import (
	"cmp"
	"context"
	"slices"
	"time"
)

// How far into a request each half of searchViaPointFirst may run. The web route
// gives up on the sidecar at 8 s, and the plain search is the slow one on a real
// map, so the strict half has to leave it most of the time.
const (
	viaStrictLimit = 2500 * time.Millisecond
	viaPlainLimit  = 7 * time.Second
)

// searchViaPointFirst answers a strict ask with the via-point search on
// (decisions § 3664). That search goes first, and when it has a loop within
// strictNearBand its best is the answer. Otherwise the far-point search, the
// searches for a shorter loop and the padding follow, and strictOrder picks
// between everything found.
//
// The plain loop is looked for last and only when no strict one can be served: on
// a real map it takes many times what all the strict searches do. Every stage
// stops on a clock that started with the request, and a stage cut short gives
// what it had, so the whole answer comes inside via.PlainLimit. A plain search cut
// short is served only when its best is in the band: a loop of some other length
// is where it had got to, not the nearest there is.
//
// The strict searches wait for one of via.Slots. An ask that gets none inside its
// strict time goes without them.
func (g *Graph) searchViaPointFirst(ctx context.Context, startLat, startLng, targetM float64, via ViaPointOptions) CycleResult {
	strict, cancelStrict := context.WithTimeout(ctx, cmp.Or(via.StrictLimit, viaStrictLimit))
	defer cancelStrict()
	plain, cancelPlain := context.WithTimeout(ctx, cmp.Or(via.PlainLimit, viaPlainLimit))
	defer cancelPlain()

	src, snapped := g.NearestNode(startLat, startLng)
	if !snapped {
		return CycleResult{StrictFallback: StrictStartNotQuiet}
	}
	network := g.quietNetwork(strict, src, strictMaxCrossings, quietNetworkCapM)
	stats := &ViaPointStats{}
	reason := StrictStartNotQuiet
	var offer *QuietOffer
	if g.touchesQuiet(src) {
		var res CycleResult
		if res, reason, offer = g.strictInSlot(strict, src, targetM, network, via, stats); res.Best != nil {
			res.QuietNetwork = network
			return res
		}
	}

	res := g.plainLoop(plain, startLat, startLng, targetM, stats)
	res.QuietNetwork, res.ViaPoint, res.StrictFallback, res.QuietOffer = network, stats, reason, offer
	return res
}

func (g *Graph) plainLoop(ctx context.Context, startLat, startLng, targetM float64, stats *ViaPointStats) CycleResult {
	res := g.searchCycle(ctx, startLat, startLng, targetM, PrefNone)
	stats.PlainOutOfTime = ctx.Err() != nil
	if stats.PlainOutOfTime && (res.Best == nil || !inDistanceBand(res.Best.DistanceM, targetM)) {
		return CycleResult{Unfinished: true}
	}
	return res
}

// strictInSlot runs strictStages in one of via.Slots, and gives the slot back
// before the plain search.
func (g *Graph) strictInSlot(ctx context.Context, src int32, targetM float64, network *QuietNetwork, via ViaPointOptions, stats *ViaPointStats) (CycleResult, StrictFallback, *QuietOffer) {
	if !via.Slots.take(ctx) {
		stats.NoSlot = true
		return CycleResult{}, StrictUndetermined, nil
	}
	defer via.Slots.give()
	return g.strictStages(ctx, src, targetM, network, via, stats)
}

// strictStages is every strict search in turn, inside ctx: the loop to serve, or
// an empty result with the reason there is none and the shorter loop to offer.
func (g *Graph) strictStages(ctx context.Context, src int32, targetM float64, network *QuietNetwork, via ViaPointOptions, stats *ViaPointStats) (CycleResult, StrictFallback, *QuietOffer) {
	served := func(best *QuietOffer, candidates []*Loop) (CycleResult, StrictFallback, *QuietOffer) {
		return g.serveJudged(best, candidates, targetM, stats), StrictServed, nil
	}
	loops, viaBest, viaShort, viaCut := g.viaPointFirst(ctx, src, targetM, via, stats)
	if viaBest != nil && nearAsked(viaBest.Loop.DistanceM, targetM) {
		return served(viaBest, loops)
	}
	outRadius, returnRadius := searchRadii(targetM)
	stats.FarPointRun = true
	far, capped := g.strictCandidates(ctx, src, targetM, outRadius, returnRadius, strictMaxCrossings)
	stats.FarPointOutOfTime = ctx.Err() != nil
	if best := g.judgeWithFar(ctx, viaBest, g.withoutUTurns(far), targetM, via); best != nil {
		return served(best, g.withoutUTurns(append(loops, far...)))
	}

	// The via-point loops have had their padding.
	far = g.shorterCandidates(ctx, src, targetM, network, far)
	far, finerCut := g.finerCandidates(ctx, src, targetM, network, far)
	far = g.withoutUTurns(far)
	best, short := g.judgeStrict(ctx, far, targetM)
	all := g.withoutUTurns(append(loops, far...))
	if best != nil {
		return served(best, all)
	}
	if short == nil || (viaShort != nil && viaShort.Loop.DistanceM > short.Loop.DistanceM) {
		short = viaShort
	}
	reason := StrictUndetermined
	if !stats.FarPointOutOfTime {
		reason = g.unservedReason(ctx, src, targetM, capped, viaCut || finerCut)
	}
	return CycleResult{}, reason, g.shorterOffer(all, short, targetM)
}

// StrictSlots limits how many asks run their strict searches at once, as each
// holds its own copy of the quiet streets round its start. Nil is no limit.
type StrictSlots chan struct{}

// NewStrictSlots allows n at once.
func NewStrictSlots(n int) StrictSlots { return make(StrictSlots, n) }

// take waits for a slot until ctx ends. A free one is taken even then.
func (s StrictSlots) take(ctx context.Context) bool {
	if s == nil {
		return true
	}
	select {
	case s <- struct{}{}:
		return true
	default:
	}
	select {
	case s <- struct{}{}:
		return true
	case <-ctx.Done():
		return false
	}
}

func (s StrictSlots) give() {
	if s != nil {
		<-s
	}
}

// ViaPointStats is what the via-point search did on one ask. It holds no
// place and nothing about the runner, so it can be logged.
type ViaPointStats struct {
	// Won is whether the loop served came from the via-point search. It is false
	// when the far-point one's was served and when no strict loop was.
	Won bool
	// FarPointRun is whether the far-point search was needed as well.
	FarPointRun bool
	// FarPointOutOfTime is whether the clock stopped that search part way.
	FarPointOutOfTime bool
	// PlainOutOfTime is whether the clock stopped the search for the plain loop
	// part way.
	PlainOutOfTime bool
	// NoSlot is whether the ask went without strict searches because none of
	// ViaPointOptions.Slots came free in time.
	NoSlot bool
	// Tries is how many random loops were drawn before the count or the clock
	// ran out.
	Tries int
	// Took is the time of the via-point search: its tries, and the padding and
	// judging of their loops.
	Took time.Duration
	// OutOfTime is whether the tries stopped before their count.
	OutOfTime bool
}

// viaPointFirst runs the via-point search and judges what it found, padding
// included, inside its budget. cut is whether that ran out.
func (g *Graph) viaPointFirst(ctx context.Context, src int32, targetM float64, via ViaPointOptions, stats *ViaPointStats) (loops []*Loop, best, short *QuietOffer, cut bool) {
	began := time.Now()
	defer func() { stats.Took = time.Since(began) }()
	whole, tries, cancel := via.limit(ctx)
	defer cancel()
	found := g.viaPointLoops(tries, src, targetM, via.Tries)
	stats.Tries, stats.OutOfTime = found.tries, found.tries < via.Tries && tries.Err() != nil
	loops = found.loops()
	best, short = g.judgeStrict(whole, loops, targetM)
	return loops, best, short, stats.OutOfTime || whole.Err() != nil
}

// judgeWithFar is the better of the via-point search's best loop, which may be
// nil, and the far-point search's, or nil when neither search has one in the band
// yet: the searches for a shorter loop come before padding then. Padding the
// far-point loops gets a budget of its own, as the first is spent.
func (g *Graph) judgeWithFar(ctx context.Context, viaBest *QuietOffer, far []*Loop, targetM float64, via ViaPointOptions) *QuietOffer {
	if viaBest == nil && !slices.ContainsFunc(far, func(l *Loop) bool { return inDistanceBand(l.DistanceM, targetM) }) {
		return nil
	}
	whole, _, cancel := via.limit(ctx)
	defer cancel()
	best, _ := g.judgeStrict(whole, far, targetM)
	return betterStrict(viaBest, best, targetM)
}

// serveJudged is the answer that serves best, chosen from candidates.
func (g *Graph) serveJudged(best *QuietOffer, candidates []*Loop, targetM float64, stats *ViaPointStats) CycleResult {
	best.Loop.share = g.preferredShare(best.Loop, PrefQuietStrict)
	stats.Won = best.Loop.viaPoint
	return CycleResult{
		Best:           best.Loop,
		LargestClean:   selectLoops(candidates, targetM, PrefQuietStrict).LargestClean,
		Applied:        PrefQuietStrict,
		PreferredShare: best.Loop.share,
		Strict:         best.Report,
		ViaPoint:       stats,
	}
}

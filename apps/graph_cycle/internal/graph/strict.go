package graph

import (
	"container/heap"
	"context"
	"math"
	"slices"
	"time"
)

// strictMaxCrossings is the default cap on busy-road crossings in one strict
// loop: enough to get over one road and back, which is what the worked
// examples behind the mode needed, and no licence to weave across it.
const strictMaxCrossings = 2

// strictNoCap in place of a cap counts no crossings at all, so the state is the
// node alone. Only strictFallback searches this way, to ask whether the cap is
// what cost the runner a loop; what it finds is never served.
const strictNoCap = math.MaxInt32

// StrictFallback is why a strict ask was not served. Each value names the rule
// the served loop, if there is one, relaxes.
type StrictFallback uint8

const (
	// StrictServed is the zero value: strict was served, or was not asked for.
	StrictServed StrictFallback = iota
	// StrictStartNotQuiet: no quiet street or path touches the start.
	StrictStartNotQuiet
	// StrictCrossingCap: a quiet loop near the asked length exists, but every
	// one found crosses busy roads more often than the cap allows.
	StrictCrossingCap
	// StrictDistance: no quiet loop near the asked length, however many
	// crossings are allowed.
	StrictDistance
	// StrictUndetermined: no loop fits every rule, and there was no time to find
	// out which one was in the way.
	StrictUndetermined
)

// strictDiagnosisBudget is how far into a request the quiet-network measurement
// and the searches for a shorter loop and for the reason may run. The web route
// gives up on the sidecar at 8 s and would then lose the loop already found, so
// these are what give way.
const strictDiagnosisBudget = 5 * time.Second

// String is the wire token.
func (f StrictFallback) String() string {
	switch f {
	case StrictStartNotQuiet:
		return "start_not_quiet"
	case StrictCrossingCap:
		return "crossing_cap"
	case StrictDistance:
		return "distance"
	case StrictUndetermined:
		return "undetermined"
	}
	return ""
}

// strictKey is one search state: a node, and how many busy-road crossings the
// path that reached it has spent. The crossing count has to be part of the
// state, not a tally on the side: the cheapest way to a node may spend the
// whole budget, and a dearer way that spends none is then the only one that can
// still get across the next road.
type strictKey struct {
	node int32
	used int32
}

type strictLabel struct {
	cost float64 // reuse-penalised, the priority key
	real float64 // true metres
	prev strictKey
}

// strictTree is the result of one strict search: every state reached, with the
// state it was reached from.
type strictTree struct {
	labels map[strictKey]strictLabel
	capped bool // the cap refused a step the radius would have allowed
}

// best is the cheapest state at a node, the fewer crossings on a tie.
func (t *strictTree) best(node int32, maxCrossings int) (strictKey, bool) {
	if maxCrossings == strictNoCap {
		maxCrossings = 0 // every label was spent nothing
	}
	var out strictKey
	found := false
	for used := int32(0); used <= int32(maxCrossings); used++ {
		k := strictKey{node, used}
		l, ok := t.labels[k]
		if ok && (!found || l.cost < t.labels[out].cost) {
			out, found = k, true
		}
	}
	return out, found
}

// path walks a state back to the source, source first.
func (t *strictTree) path(k strictKey) []int32 {
	var rev []int32
	for {
		l, ok := t.labels[k]
		if !ok {
			return nil
		}
		rev = append(rev, k.node)
		if l.prev.node < 0 {
			break
		}
		k = l.prev
	}
	for i, j := 0, len(rev)-1; i < j; i, j = i+1, j-1 {
		rev[i], rev[j] = rev[j], rev[i]
	}
	return rev
}

// isCrossing is whether stepping prev→at→next crosses a busy road: at is a node
// a busy edge touches, and the step goes on rather than turning back. Turning
// round at the kerb crosses nothing. Both edges are quiet by construction, as
// strict travel uses no other kind.
//
// It over-counts on purpose where the map cannot say: two quiet streets meeting
// a busy road from the same side, and a quiet street running past the node
// where a busy road ends, both count. A crossing reported that was not one
// costs a candidate; one missed would break the mode's promise.
func (g *Graph) isCrossing(prev, at, next int32) bool {
	return prev >= 0 && next != prev && g.busyNode(at)
}

// crossingNodes lists the node of every busy-road crossing along a path, in
// running order. A closed path (first node == last) also counts the step through the shared
// node: a runner who leaves a busy road's node on one side and comes home on
// the other has the road between them and where they set off.
func (g *Graph) crossingNodes(path []int32) []int32 {
	var out []int32
	for i := 1; i+1 < len(path); i++ {
		if g.isCrossing(path[i-1], path[i], path[i+1]) {
			out = append(out, path[i])
		}
	}
	if len(path) > 2 && path[0] == path[len(path)-1] && g.isCrossing(path[len(path)-2], path[0], path[1]) {
		out = append(out, path[0])
	}
	return out
}

func (g *Graph) countCrossings(path []int32) int { return len(g.crossingNodes(path)) }

// strictDijkstra is the strict-quiet counterpart of dijkstra. It travels only
// edges strictQuiet allows, so a busy road is never run along, and it keeps
// the busy road's nodes, so a quiet street on the far side is still reachable
// through one. Each such step is a crossing, and no state may spend more than
// maxCrossings of them.
//
// from is the node the path arrived at src from, or -1 when src is where the
// run begins. A return leg passes the outbound leg's second-to-last node, so
// the step through the far point is counted like any other.
//
// leftBy is the first node the loop went to from target, or -1 when reaching
// target closes no loop. Coming home to a start on a busy road by a different
// street than the one the loop left on is a crossing, and it is spent here, on
// the last edge, so that a way home that cannot afford it loses to one that
// can rather than costing the far point its loop.
//
// The radius cap, the reuse penalty and the ctx check mean what they do in
// dijkstra. It is a separate function rather than a branch in that one because
// the soft search must stay bit-identical, and its state is a node, not a
// (node, crossings) pair.
func (g *Graph) strictDijkstra(ctx context.Context, src, from, target, leftBy int32, maxRadiusM float64, penalised map[uint64]struct{}, maxCrossings int) *strictTree {
	start := strictKey{src, 0}
	t := &strictTree{labels: map[strictKey]strictLabel{start: {prev: strictKey{node: -1}}}}
	if maxCrossings < 0 {
		return t
	}
	settled := map[strictKey]struct{}{}
	pq := &strictHeap{{key: start}}

	const ctxCheckEvery = 512
	pops := 0
	for pq.Len() > 0 {
		pops++
		if pops%ctxCheckEvery == 0 && ctx.Err() != nil {
			return t
		}
		top := heap.Pop(pq).(strictItem)
		u := top.key
		if _, done := settled[u]; done {
			continue
		}
		settled[u] = struct{}{}
		if u.node == target {
			return t
		}
		arrivedFrom := t.labels[u].prev.node
		if u == start {
			arrivedFrom = from
		}
		busy := g.busyNode(u.node)

		for e := g.edgeHead[u.node]; e < g.edgeHead[u.node+1]; e++ {
			if !g.strictQuiet(e) {
				continue
			}
			v := g.edgeTo[e]
			used := u.used
			if maxCrossings != strictNoCap {
				if busy && arrivedFrom >= 0 && v != arrivedFrom {
					used++
				}
				if v == target && leftBy >= 0 && g.isCrossing(u.node, v, leftBy) {
					used++
				}
			}
			realW := float64(g.edgeLen[e])
			nReal := top.real + realW
			if nReal > maxRadiusM {
				continue
			}
			if used > int32(maxCrossings) {
				t.capped = true
				continue
			}
			w := realW
			if penalised != nil {
				if _, p := penalised[edgeKey(u.node, v)]; p {
					w *= reusePenalty
				}
			}
			nCost := top.cost + w
			dominated := false
			for j := int32(0); j <= used; j++ {
				if l, ok := t.labels[strictKey{v, j}]; ok && l.cost <= nCost {
					dominated = true
					break
				}
			}
			if dominated {
				continue
			}
			k := strictKey{v, used}
			t.labels[k] = strictLabel{cost: nCost, real: nReal, prev: u}
			heap.Push(pq, strictItem{key: k, cost: nCost, real: nReal})
		}
	}
	return t
}

// strictCandidates is searchCycle's far-point search under strict mode: the
// same outbound tree, far-point sampling and penalised return leg, over quiet
// edges only and inside one crossing budget for the whole loop. The return leg
// is given what the outbound leg left, and pays for the step through the start.
// The assembled loop is counted again from its path, so what is recorded does
// not rest on the search's own tally. capped is whether the cap ever turned the
// search back; when it did not, lifting it would change nothing.
func (g *Graph) strictCandidates(ctx context.Context, src int32, targetM, outRadius, returnRadius float64, maxCrossings int) (candidates []*Loop, capped bool) {
	out := g.strictDijkstra(ctx, src, -1, -1, -1, outRadius, nil, maxCrossings)
	if ctx.Err() != nil {
		return nil, false
	}
	capped = out.capped
	outKey := map[int32]strictKey{}
	outReal := map[int32]float64{}
	for k := range out.labels {
		if _, seen := outKey[k.node]; seen {
			continue
		}
		b, _ := out.best(k.node, maxCrossings)
		outKey[k.node] = b
		outReal[k.node] = out.labels[b].real
	}

	for _, f := range g.pickFarPoints(src, targetM, outReal) {
		if ctx.Err() != nil {
			break
		}
		outPath := out.path(outKey[f])
		if len(outPath) < 2 {
			continue
		}
		left := maxCrossings
		if left != strictNoCap {
			left -= int(outKey[f].used)
		}
		ret := g.strictDijkstra(ctx, f, outPath[len(outPath)-2], src, outPath[1], returnRadius, pathEdgeKeys(outPath), left)
		capped = capped || ret.capped
		home, ok := ret.best(src, left)
		if !ok {
			continue
		}
		back := ret.path(home)
		if len(back) < 2 {
			continue
		}
		loop := g.assembleLoop(outPath, back)
		if loop == nil {
			continue
		}
		loop.crossings = g.countCrossings(loop.path)
		if loop.crossings > maxCrossings {
			capped = true
			continue
		}
		candidates = append(candidates, loop)
	}
	return candidates, capped
}

// searchStrict answers a strict ask: a strict loop with its report, or the
// unpreferenced search's loop with the reason strict could not be served and, as
// a separate offer, the longest strict loop found below the length asked for.
//
// A strict loop outside distanceBand is not served. A hard mode has far fewer
// loops to choose from than a soft one, so its nearest can be a fraction of the
// length asked for, and a loop that misses the length has not honoured the ask.
//
// No loop served or offered turns round anywhere but at a street's end. Every
// candidate has its mid-street turn-arounds cut before it is measured against
// the band, so one that fitted only by such a turn is now short, and is padded
// like any other short loop.
//
// Everything beyond the two searches runs only until diagnosisBudget has passed
// since the request began, so it can never cost the runner the loop. A search
// for a shorter loop that turns up one in the band after all serves it, and so
// does a shorter loop that dead-end spurs bring into the band (padding.go).
//
// With via on, the via-point search goes first, inside its own budget and
// diagnosisBudget both, because on a real map it is many times cheaper and finds
// more (decisions § 3633). When it has a loop within strictNearBand that is the
// answer and nothing else runs. Otherwise the far-point search runs too and
// strictOrder (judge.go) picks between the two. With via off nothing here differs
// from the far-point search alone.
func (g *Graph) searchStrict(ctx context.Context, startLat, startLng, targetM float64, diagnosisBudget time.Duration, via ViaPointOptions) CycleResult {
	diagnosis, cancel := context.WithTimeout(ctx, diagnosisBudget)
	defer cancel()

	src, snapped := g.NearestNode(startLat, startLng)
	if !snapped {
		return CycleResult{StrictFallback: StrictStartNotQuiet}
	}
	network := g.quietNetwork(diagnosis, src, strictMaxCrossings, quietNetworkCapM)
	quiet := g.touchesQuiet(src)
	outRadius, returnRadius := searchRadii(targetM)
	var candidates []*Loop
	capped := false
	var stats *ViaPointStats
	var viaBest, viaShort *QuietOffer
	if quiet && via.Tries > 0 {
		stats = &ViaPointStats{}
		candidates, viaBest, viaShort = g.viaPointFirst(diagnosis, src, targetM, via, stats)
		if viaBest != nil && nearAsked(viaBest.Loop.DistanceM, targetM) {
			strict := g.serveJudged(viaBest, candidates, targetM, stats)
			strict.QuietNetwork = network
			return strict
		}
		if ctx.Err() != nil {
			return CycleResult{}
		}
		stats.FarPointRun = true
	}
	if quiet {
		var far []*Loop
		far, capped = g.strictCandidates(ctx, src, targetM, outRadius, returnRadius, strictMaxCrossings)
		candidates = append(candidates, far...)
		if stats == nil {
			if res, ok := g.serveStrict(g.withoutUTurns(far), targetM); ok {
				res.QuietNetwork = network
				return res
			}
		} else if best := g.judgeWithFar(diagnosis, viaBest, g.withoutUTurns(far), targetM, via); best != nil && ctx.Err() == nil {
			strict := g.serveJudged(best, g.withoutUTurns(candidates), targetM, stats)
			strict.QuietNetwork = network
			return strict
		}
	}
	if ctx.Err() != nil {
		return CycleResult{}
	}
	res := g.searchCycle(ctx, startLat, startLng, targetM, PrefNone)
	if ctx.Err() != nil {
		return res
	}
	res.QuietNetwork = network
	res.ViaPoint = stats
	if !quiet {
		res.StrictFallback = StrictStartNotQuiet
		return res
	}

	candidates = g.shorterCandidates(diagnosis, src, targetM, network, candidates)
	candidates = g.finerCandidates(diagnosis, src, targetM, network, candidates)
	trimmed := g.withoutUTurns(candidates)
	var fits, short *QuietOffer
	if stats != nil {
		// The via-point loops have had their padding.
		rest := slices.DeleteFunc(slices.Clone(trimmed), func(l *Loop) bool { return l.viaPoint })
		var best *QuietOffer
		if best, short = g.judgeStrict(diagnosis, rest, targetM); best != nil {
			strict := g.serveJudged(best, trimmed, targetM, stats)
			strict.QuietNetwork = network
			return strict
		}
		if short == nil || (viaShort != nil && viaShort.Loop.DistanceM > short.Loop.DistanceM) {
			short = viaShort
		}
	} else if strict, ok := g.serveStrict(trimmed, targetM); ok {
		strict.QuietNetwork = network
		return strict
	}
	if stats == nil {
		fits, short = g.padLoops(diagnosis, trimmed, targetM)
	}
	if fits != nil {
		fits.Loop.share = g.preferredShare(fits.Loop, PrefQuietStrict)
		return CycleResult{
			Best:           fits.Loop,
			LargestClean:   selectLoops(trimmed, targetM, PrefQuietStrict).LargestClean,
			Applied:        PrefQuietStrict,
			PreferredShare: fits.Loop.share,
			Strict:         fits.Report,
			QuietNetwork:   network,
		}
	}
	if l := largestCleanUnder(trimmed, targetM); l != nil {
		res.QuietOffer = &QuietOffer{Loop: l, Report: g.strictReport(l.path)}
		if short != nil && short.Loop.DistanceM > padOfferGain*l.DistanceM {
			res.QuietOffer = short
		}
	}
	switch {
	case !capped:
		res.StrictFallback = StrictDistance
	case g.loopsWithoutCap(diagnosis, src, targetM, outRadius, returnRadius):
		res.StrictFallback = StrictCrossingCap
	case diagnosis.Err() != nil:
		res.StrictFallback = StrictUndetermined
	default:
		res.StrictFallback = StrictDistance
	}
	return res
}

// ViaPointStats is what the via-point search did on one ask. It holds no
// place and nothing about the runner, so it can be logged.
type ViaPointStats struct {
	// Won is whether the loop served came from the via-point search. It is false
	// when the far-point one's was served and when no strict loop was.
	Won bool
	// FarPointRun is whether the far-point search was needed as well.
	FarPointRun bool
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
// included, inside its budget.
func (g *Graph) viaPointFirst(ctx context.Context, src int32, targetM float64, via ViaPointOptions, stats *ViaPointStats) (loops []*Loop, best, short *QuietOffer) {
	began := time.Now()
	defer func() { stats.Took = time.Since(began) }()
	whole, tries, cancel := via.limit(ctx)
	defer cancel()
	found := g.viaPointLoops(tries, src, targetM, via.Tries)
	stats.Tries, stats.OutOfTime = found.tries, found.tries < via.Tries && tries.Err() != nil
	loops = found.loops()
	best, short = g.judgeStrict(whole, loops, targetM)
	return loops, best, short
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

// serveStrict picks the loop to serve from strict candidates; ok is false when
// none is within distanceBand of the length asked for.
func (g *Graph) serveStrict(candidates []*Loop, targetM float64) (res CycleResult, ok bool) {
	for _, c := range candidates {
		c.share = g.preferredShare(c, PrefQuietStrict)
	}
	res = selectLoops(candidates, targetM, PrefQuietStrict)
	if res.Best == nil || !inDistanceBand(res.Best.DistanceM, targetM) {
		return CycleResult{}, false
	}
	res.Applied = PrefQuietStrict
	res.PreferredShare = res.Best.share
	res.Strict = g.strictReport(res.Best.path)
	return res, true
}

// loopsWithoutCap is whether the same search finds a clean quiet loop near the
// asked length once crossings are free.
func (g *Graph) loopsWithoutCap(ctx context.Context, src int32, targetM, outRadius, returnRadius float64) bool {
	candidates, _ := g.strictCandidates(ctx, src, targetM, outRadius, returnRadius, strictNoCap)
	return slices.ContainsFunc(g.withoutUTurns(candidates), func(c *Loop) bool {
		return inDistanceBand(c.DistanceM, targetM)
	})
}

func (g *Graph) touchesQuiet(n int32) bool {
	for e := g.edgeHead[n]; e < g.edgeHead[n+1]; e++ {
		if g.strictQuiet(e) {
			return true
		}
	}
	return false
}

type strictItem struct {
	key  strictKey
	cost float64
	real float64
}

type strictHeap []strictItem

func (h strictHeap) Len() int           { return len(h) }
func (h strictHeap) Less(i, j int) bool { return h[i].cost < h[j].cost }
func (h strictHeap) Swap(i, j int)      { h[i], h[j] = h[j], h[i] }
func (h *strictHeap) Push(x any)        { *h = append(*h, x.(strictItem)) }
func (h *strictHeap) Pop() any {
	old := *h
	n := len(old)
	it := old[n-1]
	*h = old[:n-1]
	return it
}

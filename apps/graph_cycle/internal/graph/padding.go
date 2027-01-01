package graph

import (
	"cmp"
	"container/heap"
	"context"
	"math"
	"slices"
)

const (
	// padMinRunOnce is the least share of a padded loop's length run only once.
	// The hand-built routes behind the mode kept 58% at their longest; under a
	// half, more of the run is out-and-back than loop.
	padMinRunOnce = 0.5
	// padMaxSpurs is how many dead ends one loop may be sent down: what the
	// longest hand-built route took.
	padMaxSpurs = 12
	// padCloseM is how near the target is near enough. Between plans that both
	// come this close, fewer spurs matters more than the last few metres.
	padCloseM = 50.0
	// padSpurScore is what one more turn-around costs a plan, in share run once,
	// when choosing between padded loops.
	padSpurScore = 0.01
	// padOfferGain is how much longer padding must make the loop offered when
	// nothing fits. Less is not worth a turn-around.
	padOfferGain = 1.05

	// Bounds on the work: loops padded per request, and per loop the branches
	// off it, the dead ends tried in each, and the steps of the subset sum.
	padMaxLoops    = 8
	padMaxBranches = 256
	padMaxPerGroup = 32
	padMaxUnits    = 2000
)

// Padding marks a strict loop that dead-end spurs were added to so that it
// reaches the length asked for. It describes the whole loop, spurs the search had
// already found included, so that it agrees with the rest of the report.
type Padding struct {
	// Spurs is the number of dead ends the loop runs to and back from.
	Spurs int
	// RunTwiceM is the length of street run twice, so half of what those
	// stretches add to the loop's distance.
	RunTwiceM float64
}

// spur is an out-and-back from the loop to a dead end. Two spurs with the same
// branch leave the loop by the same street, so only one of them can be used.
type spur struct {
	culDeSacStub
	branch    int32
	crossings int // what the loop spends on it, both ways and at the anchor
}

// streetEnd is whether a street stops at n: one way on foot in or out. A private
// or service road carrying on from it does not make it a through street. A busy
// road does, as the runner would be turning at its kerb.
func (g *Graph) streetEnd(n int32) bool {
	only := int32(-1)
	for e := g.edgeHead[n]; e < g.edgeHead[n+1]; e++ {
		v := g.edgeTo[e]
		if g.busyEdge(e) {
			return false
		}
		if !g.strictQuiet(e) || v == only {
			continue
		}
		if only >= 0 {
			return false
		}
		only = v
	}
	return only >= 0
}

// trimUTurns cuts every out-and-back that turns round anywhere but at a street's
// end back to where it left the loop. The far-point search leaves one when its
// far point is mid-street and the way home starts back along it.
func (g *Graph) trimUTurns(path []int32) []int32 {
	out := make([]int32, 0, len(path))
	for _, n := range path {
		out = append(out, n)
		for len(out) >= 3 && out[len(out)-1] == out[len(out)-3] && !g.streetEnd(out[len(out)-2]) {
			out = out[:len(out)-2]
		}
	}
	return out
}

// withoutUTurns is the candidates that are still real loops once their mid-street
// turn-arounds are cut off, each once.
func (g *Graph) withoutUTurns(candidates []*Loop) []*Loop {
	var out []*Loop
	for _, c := range candidates {
		if c.AreaEfficiency < spurFloor {
			continue
		}
		l := g.loopFromPath(g.trimUTurns(c.path))
		if l == nil || l.AreaEfficiency < spurFloor {
			continue
		}
		l.viaPoint = c.viaPoint
		if !slices.ContainsFunc(out, func(o *Loop) bool { return slices.Equal(o.path, l.path) }) {
			out = append(out, l)
		}
	}
	return out
}

// padLoops adds spurs to loops that turn round nowhere but at street ends. fits is the best result within
// distanceBand of targetM; when there is none, short is the longest below it.
func (g *Graph) padLoops(ctx context.Context, loops []*Loop, targetM float64) (fits, short *QuietOffer) {
	bestScore := math.Inf(-1)
	for _, p := range g.paddedLoops(ctx, loops, targetM) {
		if !inDistanceBand(p.Loop.DistanceM, targetM) {
			if short == nil || p.Loop.DistanceM > short.Loop.DistanceM {
				short = p
			}
			continue
		}
		if score := p.Report.RunOnceShare - padSpurScore*float64(p.Report.TurnArounds); score > bestScore {
			fits, bestScore = p, score
		}
	}
	if fits != nil {
		return fits, nil
	}
	return nil, short
}

// paddedLoops is what became of each loop below the band that could take a spur,
// whether or not that brought it into the band. The loops with the most street
// run once are tried first: that is what limits how far a loop can be padded, and
// what is left of it in the end.
func (g *Graph) paddedLoops(ctx context.Context, loops []*Loop, targetM float64) []*QuietOffer {
	type base struct {
		*Loop
		once float64
	}
	var bases []base
	for _, l := range loops {
		if l.DistanceM < targetM && !inDistanceBand(l.DistanceM, targetM) {
			bases = append(bases, base{l, g.strictReport(l.path).RunOnceShare * l.DistanceM})
		}
	}
	slices.SortStableFunc(bases, func(a, b base) int { return cmp.Compare(b.once, a.once) })

	var out []*QuietOffer
	for _, b := range bases[:min(len(bases), padMaxLoops)] {
		if ctx.Err() != nil {
			break
		}
		loop := g.padLoop(ctx, b.Loop, b.once, targetM)
		if loop == nil {
			continue
		}
		loop.viaPoint = b.viaPoint
		report := g.strictReport(loop.path)
		report.Padding = &Padding{Spurs: report.TurnArounds, RunTwiceM: loop.DistanceM * (1 - report.RunOnceShare) / 2}
		out = append(out, &QuietOffer{Loop: loop, Report: report})
	}
	return out
}

// loopFromPath measures a closed path and counts its crossings, or is nil when
// there is no loop left in it.
func (g *Graph) loopFromPath(path []int32) *Loop {
	if len(path) < 4 {
		return nil
	}
	l := &Loop{Coords: g.pathCoords(path), DistanceM: g.pathLengthM(path), path: path, crossings: g.countCrossings(path)}
	l.AreaEfficiency = areaEfficiency(l.Coords, l.DistanceM)
	return l
}

// padLoop adds to one loop the spurs that bring it nearest targetM, or returns
// nil when it can take none. once is the metres of base run only once, which
// spurs never change: they use no street the loop does.
func (g *Graph) padLoop(ctx context.Context, base *Loop, once, targetM float64) *Loop {
	room := math.Min((1+distanceBand)*targetM, once/padMinRunOnce) - base.DistanceM
	left := strictMaxCrossings - base.crossings
	if room <= 0 || left < 0 {
		return nil
	}
	var best []spur
	var bestRank padRank
	// Reaching over a busy road can be the shorter way to a dead end that is also
	// reachable without. Both are tried, as the crossing may be worth more elsewhere.
	for depth := 0; depth <= left/2; depth++ {
		spurs := g.findSpurs(ctx, base.path, room/2, depth)
		if ctx.Err() != nil {
			break
		}
		chosen, rank := chooseSpurs(spurs, targetM-base.DistanceM, room, left)
		if len(chosen) > 0 && (best == nil || rank.less(bestRank)) {
			best, bestRank = chosen, rank
		}
	}
	if best == nil {
		return nil
	}
	slices.SortStableFunc(best, func(a, b spur) int { return cmp.Compare(a.at, b.at) })
	stubs := make([]culDeSacStub, len(best))
	for i, s := range best {
		stubs[i] = s.culDeSacStub
	}
	loop := g.loopFromPath(spliceStubs(base.path, stubs))
	if loop.crossings > strictMaxCrossings || loop.DistanceM > (1+distanceBand)*targetM || once < padMinRunOnce*loop.DistanceM {
		return nil
	}
	return loop
}

// findSpurs lists a spur to every street end within maxOutM of the loop that a
// run off it can reach over quiet streets the loop does not touch, crossing at
// most depth busy roads on the way. Each goes by the shortest such way, so the
// ways form trees rooted on the loop and spurs on different branches share
// nothing.
func (g *Graph) findSpurs(ctx context.Context, loop []int32, maxOutM float64, depth int) []spur {
	type label struct {
		dist      float64
		prev      int32
		branch    int32
		crossings int
	}
	type anchor struct{ at, crossings int }
	anchors := make(map[int32]anchor, len(loop))
	labels := make(map[int32]label, len(loop))
	pq := &strictHeap{}
	for i, n := range loop[:len(loop)-1] {
		cost := 0
		if g.busyNode(n) {
			// Leaving a busy road's node down a spur and coming back to carry
			// on is one crossing more than going through it, and two more than
			// turning back at it.
			before := loop[len(loop)-2]
			if i > 0 {
				before = loop[i-1]
			}
			cost = 1
			if !g.isCrossing(before, n, loop[i+1]) {
				cost = 2
			}
		}
		a, seen := anchors[n]
		if !seen || cost < a.crossings {
			anchors[n] = anchor{i, cost}
		}
		if !seen {
			labels[n] = label{prev: -1, branch: -1}
			heap.Push(pq, strictItem{key: strictKey{node: n}})
		}
	}

	var out []spur
	settled := map[int32]struct{}{}
	const ctxCheckEvery = 512
	for pops := 0; pq.Len() > 0; pops++ {
		if pops%ctxCheckEvery == 0 && ctx.Err() != nil {
			return nil
		}
		u := heap.Pop(pq).(strictItem).key.node
		if _, done := settled[u]; done {
			continue
		}
		settled[u] = struct{}{}
		lu := labels[u]
		if lu.prev >= 0 && g.streetEnd(u) {
			path := []int32{u}
			for n := lu.prev; n >= 0; n = labels[n].prev {
				path = append(path, n)
			}
			slices.Reverse(path)
			a := anchors[path[0]]
			out = append(out, spur{
				culDeSacStub: culDeSacStub{at: a.at, path: path, outM: g.pathLengthM(path)},
				branch:       lu.branch,
				crossings:    a.crossings + 2*lu.crossings,
			})
			continue
		}
		busy := lu.prev >= 0 && g.busyNode(u)
		for e := g.edgeHead[u]; e < g.edgeHead[u+1]; e++ {
			v := g.edgeTo[e]
			if !g.strictQuiet(e) || v == lu.prev {
				continue
			}
			next := label{dist: lu.dist + float64(g.edgeLen[e]), prev: u, branch: lu.branch, crossings: lu.crossings}
			if busy {
				next.crossings++
			}
			if lu.prev < 0 {
				next.branch = v
			}
			if next.dist > maxOutM || next.crossings > depth {
				continue
			}
			if old, ok := labels[v]; ok && old.dist <= next.dist {
				continue
			}
			labels[v] = next
			heap.Push(pq, strictItem{key: strictKey{node: v}, cost: next.dist})
		}
	}
	return out
}

// padRank orders plans: nearest the target in steps of padCloseM, then fewest
// spurs, then nearest outright, then over rather than under.
type padRank struct {
	step, spurs int
	off         float64
	under       bool
}

func rankPlan(gotM, gapM float64, spurs int) padRank {
	off := math.Abs(gotM - gapM)
	return padRank{step: int(off / padCloseM), spurs: spurs, off: off, under: gotM < gapM}
}

func (r padRank) less(o padRank) bool {
	if c := cmp.Or(cmp.Compare(r.step, o.step), cmp.Compare(r.spurs, o.spurs), cmp.Compare(r.off, o.off)); c != 0 {
		return c < 0
	}
	return !r.under && o.under
}

// chooseSpurs picks at most one spur a branch, padMaxSpurs in all and left
// crossings between them, so that out and back they add as near gapM as they can
// and no more than roomM. A subset sum over whole units of length: a metre each,
// or roomM/padMaxUnits when that is longer.
func chooseSpurs(spurs []spur, gapM, roomM float64, left int) ([]spur, padRank) {
	unit := math.Max(1, roomM/padMaxUnits)
	units := int(roomM / unit)
	groups := groupSpurs(spurs, unit, units, left)
	if len(groups) == 0 {
		return nil, padRank{}
	}

	// fewest[c][u] is the least number of spurs adding u units for c crossings;
	// taken[i] says which of group i the best way there uses, 0 for none.
	const never = math.MaxInt32
	width := units + 1
	fewest := make([]int32, (left+1)*width)
	for i := range fewest {
		fewest[i] = never
	}
	fewest[0] = 0
	taken := make([][]uint8, len(groups))
	for i, group := range groups {
		before := slices.Clone(fewest)
		taken[i] = make([]uint8, len(fewest))
		for j, s := range group {
			add := spurUnits(s, unit)
			for c := s.crossings; c <= left; c++ {
				from, to := before[(c-s.crossings)*width:(c-s.crossings+1)*width], c*width
				for u := add; u <= units; u++ {
					if n := from[u-add]; n < padMaxSpurs && n+1 < fewest[to+u] {
						fewest[to+u] = n + 1
						taken[i][to+u] = uint8(j + 1)
					}
				}
			}
		}
	}

	cell := -1
	var rank padRank
	for i, n := range fewest {
		if n == never || n == 0 {
			continue
		}
		if r := rankPlan(float64(i%width)*unit, gapM, int(n)); cell < 0 || r.less(rank) {
			cell, rank = i, r
		}
	}
	if cell < 0 {
		return nil, padRank{}
	}
	var chosen []spur
	for i := len(groups) - 1; i >= 0; i-- {
		if j := taken[i][cell]; j > 0 {
			s := groups[i][j-1]
			chosen = append(chosen, s)
			cell -= s.crossings*width + spurUnits(s, unit)
		}
	}
	return chosen, rank
}

// spurUnits rounds up, so a plan that fits in units fits in metres.
func spurUnits(s spur, unit float64) int { return int(math.Ceil(2 * s.outM / unit)) }

// groupSpurs sorts the usable spurs into branches, longest first in each, and
// bounds both. Past the bounds it keeps the branches with the longest spurs, and
// an even spread of lengths within a branch.
func groupSpurs(spurs []spur, unit float64, units, left int) [][]spur {
	index := map[int32]int{}
	var groups [][]spur
	for _, s := range spurs {
		if n := spurUnits(s, unit); n == 0 || n > units || s.crossings > left {
			continue
		}
		i, ok := index[s.branch]
		if !ok {
			i = len(groups)
			index[s.branch] = i
			groups = append(groups, nil)
		}
		groups[i] = append(groups[i], s)
	}
	for i, group := range groups {
		slices.SortStableFunc(group, func(a, b spur) int {
			return cmp.Or(cmp.Compare(spurUnits(b, unit), spurUnits(a, unit)), cmp.Compare(a.crossings, b.crossings))
		})
		group = slices.CompactFunc(group, func(a, b spur) bool {
			return spurUnits(a, unit) == spurUnits(b, unit) && a.crossings <= b.crossings
		})
		if len(group) > padMaxPerGroup {
			kept := make([]spur, padMaxPerGroup)
			for k := range kept {
				kept[k] = group[k*(len(group)-1)/(padMaxPerGroup-1)]
			}
			group = kept
		}
		groups[i] = group
	}
	slices.SortStableFunc(groups, func(a, b []spur) int { return cmp.Compare(b[0].outM, a[0].outM) })
	return groups[:min(len(groups), padMaxBranches)]
}

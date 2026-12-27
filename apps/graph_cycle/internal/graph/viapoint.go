package graph

import (
	"cmp"
	"container/heap"
	"context"
	"math"
	"math/rand"
	"slices"
)

// The via-point search is a spike (issue #1646): a second way to find a strict
// quiet loop, measured against the far-point search in
// docs/features/graph_cycle_loop_generation.md. Nothing the service serves calls
// it. It is written from the method the issue describes in words, not from the
// scripts that method came from, so every number the issue does not give is
// this file's own and is marked so.
const (
	// The issue's numbers.
	viaReuseCost  = 3.0    // an edge already run costs 1 + 3 × the times it was run
	viaUTurnCost  = 6.0    // leaving a via point by the street the run arrived on
	viaBusyNodeM  = 1500.0 // flat metres added for stepping onto a busy road's node
	viaOverM      = 40.0   // a loop is on target from the length asked for to this far over
	viaDefaultTry = 2000   // "thousands of tries"

	// This file's own. The issue says only that the number of via points grows
	// with the distance.
	viaPointsBase   = 2
	viaPointsPerM   = 4000.0
	viaPointsMax    = 6
	viaMaxShortKept = 256
)

// ViaPointOptions bounds one spike search. The zero value is 2000 tries from
// seed 0 under the strict crossing cap.
type ViaPointOptions struct {
	Tries int
	Seed  int64
}

// ViaPointResult is what the spike search found. Loop is nil when no try made a
// strict loop within distanceBand of the length asked for.
type ViaPointResult struct {
	Loop   *Loop
	Report *StrictReport
	// How is "on_target" for a loop found between the length asked for and 40 m
	// over, "padded" for a shorter one lengthened with dead-end spurs, and
	// "in_band" for one merely within distanceBand.
	How string
	// Kept is the number of tries that made a loop keeping every strict rule, at
	// any length.
	Kept int
}

// viaLocal is the quiet streets within reach of the start, renumbered densely so
// that the thousands of short searches index slices rather than maps.
type viaLocal struct {
	node []int32 // local index to graph node; the start is 0
	head []int32
	to   []int32
	lenM []float64
	uid  []int32 // undirected segment number of each directed edge
	busy []bool
	segs int
}

// viaReach collects the quiet streets a strict run can reach within radiusM of
// src, by shortest quiet distance, and lists the junctions among them.
func (g *Graph) viaReach(ctx context.Context, src int32, radiusM float64) (*viaLocal, []int32) {
	tree := g.strictDijkstra(ctx, src, -1, -1, -1, radiusM, nil, strictNoCap)
	seen := map[int32]int32{src: 0}
	local := &viaLocal{node: []int32{src}}
	for k := range tree.labels {
		if _, ok := seen[k.node]; !ok {
			seen[k.node] = int32(len(local.node))
			local.node = append(local.node, k.node)
		}
	}
	// Map order would make the numbering, and so the random draws, differ from
	// run to run.
	slices.Sort(local.node[1:])
	for i, n := range local.node {
		seen[n] = int32(i)
	}

	segOf := map[uint64]int32{}
	var junctions []int32
	for i, n := range local.node {
		local.head = append(local.head, int32(len(local.to)))
		local.busy = append(local.busy, g.busyNode(n))
		for e := g.edgeHead[n]; e < g.edgeHead[n+1]; e++ {
			v, ok := seen[g.edgeTo[e]]
			if !ok || !g.strictQuiet(e) {
				continue
			}
			key := edgeKey(n, g.edgeTo[e])
			id, known := segOf[key]
			if !known {
				id = int32(len(segOf))
				segOf[key] = id
			}
			local.to = append(local.to, v)
			local.lenM = append(local.lenM, float64(g.edgeLen[e]))
			local.uid = append(local.uid, id)
		}
		if i > 0 && int32(len(local.to))-local.head[i] >= 3 {
			junctions = append(junctions, int32(i))
		}
	}
	local.head = append(local.head, int32(len(local.to)))
	local.segs = len(segOf)
	if len(junctions) < 2 {
		junctions = junctions[:0]
		for i := 1; i < len(local.node); i++ {
			junctions = append(junctions, int32(i))
		}
	}
	return local, junctions
}

// viaRouter runs the legs of one try after another, reusing its arrays.
type viaRouter struct {
	l     *viaLocal
	cost  []float64
	prev  []int32
	stamp []int32
	gen   int32
	uses  []int32
	pq    nodeHeap
}

func newViaRouter(l *viaLocal) *viaRouter {
	n := len(l.node)
	return &viaRouter{l: l, cost: make([]float64, n), prev: make([]int32, n), stamp: make([]int32, n), uses: make([]int32, l.segs)}
}

// leg appends the cheapest way from src to dst to path, which ends at src, and
// counts the streets it runs. cameFrom is the node the run reached src from, or
// -1 at the start. ok is false when dst cannot be reached.
func (r *viaRouter) leg(path []int32, src, dst, cameFrom int32) ([]int32, bool) {
	l := r.l
	r.gen++
	r.pq = r.pq[:0]
	r.cost[src], r.prev[src], r.stamp[src] = 0, -1, r.gen
	heap.Push(&r.pq, heapItem{node: src})
	for r.pq.Len() > 0 {
		top := heap.Pop(&r.pq).(heapItem)
		u := top.node
		if top.dist > r.cost[u] {
			continue
		}
		if u == dst {
			break
		}
		for e := l.head[u]; e < l.head[u+1]; e++ {
			v := l.to[e]
			w := l.lenM[e] * (1 + viaReuseCost*float64(r.uses[l.uid[e]]))
			// A cheapest path never doubles back inside a leg, so the first step
			// of a leg is the only place a U-turn can be.
			if u == src && v == cameFrom {
				w *= viaUTurnCost
			}
			if l.busy[v] {
				w += viaBusyNodeM
			}
			nd := top.dist + w
			if r.stamp[v] != r.gen || nd < r.cost[v] {
				r.cost[v], r.prev[v], r.stamp[v] = nd, u, r.gen
				heap.Push(&r.pq, heapItem{node: v, dist: nd})
			}
		}
	}
	if r.stamp[dst] != r.gen {
		return path, false
	}
	at := len(path)
	for n := dst; n != src; n = r.prev[n] {
		path = append(path, n)
	}
	slices.Reverse(path[at:])
	for i := at; i < len(path); i++ {
		u, v := path[i-1], path[i]
		for e := l.head[u]; e < l.head[u+1]; e++ {
			if l.to[e] == v {
				r.uses[l.uid[e]]++
				break
			}
		}
	}
	return path, true
}

// SearchViaPointSpike looks for a strict quiet loop of targetM from the start by
// routing through random junctions: the issue's hand-built method on the
// service's own graph. It is not part of the service.
//
// What it keeps of the method: the travel costs, the on-target window, the
// crossing cap, the rule against turning round mid-street and the score. What it
// changes, each because the service already has the piece:
//
//   - a try that turns round mid-street has the turn cut off (trimUTurns) and is
//     judged at its new length, where the method threw the try away;
//   - a loop that comes out short is lengthened by padLoops, the service's
//     strict padding (up to 12 spurs, to within distanceBand), where the method
//     took one to three spurs to within 50 m of a base 150 to 1200 m short;
//   - the search is confined to quiet streets no farther from the start, by
//     quiet street, than half the longest loop the band allows: a loop through
//     a farther point is too long to serve.
//
// It has no allow-list of connector streets of its own: it travels whatever
// strictQuiet allows on the graph it is called on.
func (g *Graph) SearchViaPointSpike(ctx context.Context, startLat, startLng, targetM float64, opts ViaPointOptions) ViaPointResult {
	src, ok := g.NearestNode(startLat, startLng)
	if !ok || !g.touchesQuiet(src) {
		return ViaPointResult{}
	}
	tries := opts.Tries
	if tries <= 0 {
		tries = viaDefaultTry
	}
	local, junctions := g.viaReach(ctx, src, (1+distanceBand)*targetM/2)
	if len(junctions) == 0 {
		return ViaPointResult{}
	}
	rng := rand.New(rand.NewSource(opts.Seed))
	router := newViaRouter(local)
	most := min(viaPointsBase+int(targetM/viaPointsPerM), viaPointsMax)

	type found struct {
		loop   *Loop
		report *StrictReport
		score  float64
	}
	better := func(a *found, b found) bool { return a.loop == nil || b.score > a.score }
	var onTarget, inBand found
	var short []*Loop
	res := ViaPointResult{}
	var path []int32
	for range tries {
		if ctx.Err() != nil {
			break
		}
		clear(router.uses)
		path = append(path[:0], 0)
		at, from, whole := int32(0), int32(-1), true
		for range 1 + rng.Intn(most) {
			via := junctions[rng.Intn(len(junctions))]
			if via == at {
				continue
			}
			if path, whole = router.leg(path, at, via, from); !whole {
				break
			}
			at, from = via, path[len(path)-2]
		}
		if !whole || at == 0 {
			continue
		}
		if path, whole = router.leg(path, at, 0, from); !whole {
			continue
		}
		nodes := make([]int32, len(path))
		for i, n := range path {
			nodes[i] = local.node[n]
		}
		loop := g.loopFromPath(g.trimUTurns(nodes))
		if loop == nil || loop.crossings > strictMaxCrossings {
			continue
		}
		res.Kept++
		d := loop.DistanceM
		if d < targetM && !inDistanceBand(d, targetM) {
			if !slices.ContainsFunc(short, func(o *Loop) bool { return slices.Equal(o.path, loop.path) }) {
				short = append(short, loop)
			}
			if len(short) > 2*viaMaxShortKept {
				short = longestOnce(g, short)[:viaMaxShortKept]
			}
			continue
		}
		if !inDistanceBand(d, targetM) {
			continue
		}
		report := g.strictReport(loop.path)
		f := found{loop, report, report.RunOnceShare - padSpurScore*float64(report.TurnArounds)}
		if d >= targetM && d <= targetM+viaOverM && better(&onTarget, f) {
			onTarget = f
		}
		if better(&inBand, f) {
			inBand = f
		}
	}

	serve := func(f found, how string) ViaPointResult {
		f.loop.share = g.preferredShare(f.loop, PrefQuietStrict)
		res.Loop, res.Report, res.How = f.loop, f.report, how
		return res
	}
	if onTarget.loop != nil {
		return serve(onTarget, "on_target")
	}
	fits, _ := g.padLoops(ctx, longestOnce(g, short), targetM)
	off := func(l *Loop) float64 { return math.Abs(l.DistanceM - targetM) }
	switch {
	case fits != nil && (inBand.loop == nil || off(fits.Loop) < off(inBand.loop)):
		return serve(found{loop: fits.Loop, report: fits.Report}, "padded")
	case inBand.loop != nil:
		return serve(inBand, "in_band")
	}
	return res
}

// longestOnce orders loops by the metres they run once, most first: the order
// padLoops tries them in, so cutting the list keeps the ones it would pad.
func longestOnce(g *Graph, loops []*Loop) []*Loop {
	once := make(map[*Loop]float64, len(loops))
	for _, l := range loops {
		once[l] = g.strictReport(l.path).RunOnceShare * l.DistanceM
	}
	slices.SortStableFunc(loops, func(a, b *Loop) int { return cmp.Compare(once[b], once[a]) })
	return loops
}

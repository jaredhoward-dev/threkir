package graph

import (
	"cmp"
	"container/heap"
	"context"
	"math"
	"math/rand"
	"slices"
	"time"
)

// The via-point search is the second strict generator (issue #1646): it routes
// the start through random junctions and home over quiet streets, where the
// far-point search in strict.go goes out to one point and back.
// searchViaPointFirst runs it first, when a caller switches it on, and judge.go picks between what
// the two found when the other is needed too. The method is the one the issue describes in
// words; the numbers it does not give are this file's own and are marked so.
const (
	// The issue's numbers.
	viaReuseCost = 3.0    // an edge already run costs 1 + 3 × the times it was run
	viaUTurnCost = 6.0    // leaving a via point by the street the run arrived on
	viaBusyNodeM = 1500.0 // flat metres added for stepping onto a busy road's node

	// This file's own. The issue says only that the number of via points grows
	// with the distance.
	viaPointsBase   = 2
	viaPointsPerM   = 4000.0
	viaPointsMax    = 6
	viaMaxShortKept = 256
	// viaMaxReach is how many map nodes one search takes in, nearest first. It
	// bounds the memory of an ask in a dense city or for a very long loop, which
	// then draws its via points from the streets nearer the start.
	viaMaxReach = 500_000
	viaSeed     = 1

	// viaTryShare is how much of the budget the tries may use. The rest is for
	// lengthening what they found.
	viaTryShare = 2.0 / 3
	// viaBeelineScale keeps the straight line on a flat map no longer than the
	// street, so aiming a leg at its end never costs it the cheapest way.
	viaBeelineScale = 0.99
)

// What a caller that switches the search on and sets nothing else gets.
const (
	ViaPointDefaultTries  = 1000
	ViaPointDefaultBudget = time.Second
	ViaPointDefaultSlots  = 2
)

// ViaPointOptions switches the via-point search on inside a strict ask and
// bounds it. The zero value is off.
type ViaPointOptions struct {
	// Tries is how many random loops one ask draws. Zero is off.
	Tries int
	// Budget is the wall-clock limit on the tries and on padding their loops
	// together. Zero leaves only the caller's context.
	Budget time.Duration
	// StrictLimit and PlainLimit are how far into a request the strict searches
	// and the search for the plain loop may run. Zero is the service's own limit,
	// and a negative one has already passed.
	StrictLimit, PlainLimit time.Duration
	// Slots is shared by every request, and limits how many run their strict
	// searches at once.
	Slots StrictSlots
}

// limit is the context the whole second search runs in, and the shorter one its
// tries do.
func (o ViaPointOptions) limit(ctx context.Context) (whole, tries context.Context, cancel context.CancelFunc) {
	if o.Budget <= 0 {
		return ctx, ctx, func() {}
	}
	whole, cancelWhole := context.WithTimeout(ctx, o.Budget)
	tries, cancelTries := context.WithTimeout(whole, time.Duration(float64(o.Budget)*viaTryShare))
	return whole, tries, func() { cancelTries(); cancelWhole() }
}

// viaLocal is the quiet streets within reach of the start, renumbered densely so
// that the many short searches index slices rather than maps. Its nodes are the
// start, the junctions, the dead ends and the busy roads' nodes; the plain nodes
// between two of them are folded into the edge that joins them.
type viaLocal struct {
	busy []bool
	x, y []float64 // metres on a flat map round the start

	head []int32
	to   []int32
	lenM []float64
	uid  []int32   // undirected number of each directed edge
	run  [][]int32 // graph nodes along the edge, its first left out
	segs int
}

// viaReach collects the quiet streets a strict run can reach within radiusM of
// src, by shortest quiet distance, and lists the junctions among them. The start
// is local node 0. It takes in the maxNodes nearest nodes at most, and returns nil
// when ctx ends first.
func (g *Graph) viaReach(ctx context.Context, src int32, radiusM float64, maxNodes int) (*viaLocal, []int32) {
	const ctxCheckEvery = 512
	seen := map[int32]int32{src: 0}
	nodes, dist := []int32{src}, []float64{0}
	pq := &nodeHeap{{node: 0}}
	for pops := 0; pq.Len() > 0; pops++ {
		if pops%ctxCheckEvery == 0 && ctx.Err() != nil {
			return nil, nil
		}
		top := heap.Pop(pq).(heapItem)
		if top.dist > dist[top.node] {
			continue
		}
		n := nodes[top.node]
		for e := g.edgeHead[n]; e < g.edgeHead[n+1]; e++ {
			d := top.dist + float64(g.edgeLen[e])
			if d > radiusM || !g.strictQuiet(e) {
				continue
			}
			v, ok := seen[g.edgeTo[e]]
			if !ok {
				if len(nodes) >= maxNodes {
					continue
				}
				v = int32(len(nodes))
				seen[g.edgeTo[e]] = v
				nodes, dist = append(nodes, g.edgeTo[e]), append(dist, d)
			} else if d >= dist[v] {
				continue
			}
			dist[v] = d
			heap.Push(pq, heapItem{node: v, dist: d})
		}
	}

	// next is the quiet neighbours of a graph node inside the reach.
	next := func(buf []int32, n int32) []int32 {
		buf = buf[:0]
		for e := g.edgeHead[n]; e < g.edgeHead[n+1]; e++ {
			if _, ok := seen[g.edgeTo[e]]; ok && g.strictQuiet(e) && !slices.Contains(buf, g.edgeTo[e]) {
				buf = append(buf, g.edgeTo[e])
			}
		}
		return buf
	}
	var buf []int32
	kept := map[int32]int32{}
	l := &viaLocal{}
	var order, junctions []int32
	keep := func(n int32, junction bool) {
		if junction {
			junctions = append(junctions, int32(len(order)))
		}
		kept[n] = int32(len(order))
		order = append(order, n)
		l.busy = append(l.busy, g.busyNode(n))
		l.x = append(l.x, (g.lng[n]-g.lng[src])*mPerDegLat*math.Cos(g.lat[src]*math.Pi/180))
		l.y = append(l.y, (g.lat[n]-g.lat[src])*mPerDegLat)
	}
	for i, n := range nodes {
		if i%ctxCheckEvery == 0 && ctx.Err() != nil {
			return nil, nil
		}
		buf = next(buf, n)
		if i == 0 || len(buf) != 2 || g.busyNode(n) {
			keep(n, i > 0 && len(buf) >= 3)
		}
	}
	if len(junctions) < 2 {
		// A lone ring or lane has nothing to route through but its plain nodes.
		junctions = junctions[:0]
		for _, n := range nodes {
			if _, ok := kept[n]; !ok {
				keep(n, false)
			}
		}
		for i := 1; i < len(order); i++ {
			junctions = append(junctions, int32(i))
		}
	}

	segOf := map[uint64]int32{}
	var along []int32
	for i, n := range order {
		if i%ctxCheckEvery == 0 && ctx.Err() != nil {
			return nil, nil
		}
		l.head = append(l.head, int32(len(l.to)))
		for _, first := range next(nil, n) {
			prev, at := n, first
			run := []int32{at}
			lenM := g.stepM(prev, at)
			for {
				if _, end := kept[at]; end {
					break
				}
				along = next(along, at)
				on := along[0]
				if on == prev {
					on = along[1]
				}
				lenM += g.stepM(at, on)
				prev, at = at, on
				run = append(run, at)
			}
			if at == n {
				continue
			}
			key := min(edgeKey(n, first), edgeKey(prev, at))
			id, known := segOf[key]
			if !known {
				id = int32(len(segOf))
				segOf[key] = id
			}
			l.to = append(l.to, kept[at])
			l.lenM = append(l.lenM, lenM)
			l.uid = append(l.uid, id)
			l.run = append(l.run, run)
		}
	}
	l.head = append(l.head, int32(len(l.to)))
	l.segs = len(segOf)
	return l, junctions
}

func (g *Graph) stepM(u, v int32) float64 {
	return haversineM(g.lat[u], g.lng[u], g.lat[v], g.lng[v])
}

// viaRouter runs the legs of one try after another, reusing its arrays.
type viaRouter struct {
	l     *viaLocal
	cost  []float64
	by    []int32 // the edge a node was reached by
	from  []int32 // the node it was reached from
	stamp []int32
	gen   int32
	uses  []int32
	pq    nodeHeap
}

func newViaRouter(l *viaLocal) *viaRouter {
	n := len(l.busy)
	return &viaRouter{l: l, cost: make([]float64, n), by: make([]int32, n), from: make([]int32, n), stamp: make([]int32, n), uses: make([]int32, l.segs)}
}

// leg appends to edges the cheapest way from src to dst and counts the streets
// it runs. cameBy is the street the run reached src by, or -1 at the start. ok
// is false when dst cannot be reached or ctx ends first.
func (r *viaRouter) leg(ctx context.Context, edges []int32, src, dst, cameBy int32) (_ []int32, ok bool) {
	const ctxCheckEvery = 1024
	l := r.l
	beeline := func(n int32) float64 {
		return viaBeelineScale * math.Hypot(l.x[n]-l.x[dst], l.y[n]-l.y[dst])
	}
	r.gen++
	r.pq = r.pq[:0]
	r.cost[src], r.stamp[src] = 0, r.gen
	heap.Push(&r.pq, heapItem{node: src, dist: beeline(src)})
	reached := false
	for pops := 0; r.pq.Len() > 0; pops++ {
		if pops%ctxCheckEvery == 0 && ctx.Err() != nil {
			return edges, false
		}
		top := heap.Pop(&r.pq).(heapItem)
		u := top.node
		if top.real > r.cost[u] {
			continue
		}
		if u == dst {
			reached = true
			break
		}
		for e := l.head[u]; e < l.head[u+1]; e++ {
			v := l.to[e]
			w := l.lenM[e] * (1 + viaReuseCost*float64(r.uses[l.uid[e]]))
			// A cheapest way never doubles back inside a leg, so the first step
			// of a leg is the only place a U-turn can be.
			if u == src && l.uid[e] == cameBy {
				w *= viaUTurnCost
			}
			if l.busy[v] {
				w += viaBusyNodeM
			}
			c := top.real + w
			if r.stamp[v] != r.gen || c < r.cost[v] {
				r.cost[v], r.by[v], r.from[v], r.stamp[v] = c, e, u, r.gen
				heap.Push(&r.pq, heapItem{node: v, dist: c + beeline(v), real: c})
			}
		}
	}
	if !reached {
		return edges, false
	}
	at := len(edges)
	for n := dst; n != src; n = r.from[n] {
		edges = append(edges, r.by[n])
		r.uses[l.uid[r.by[n]]]++
	}
	slices.Reverse(edges[at:])
	return edges, true
}

// viaFound is what the tries of one ask came to.
type viaFound struct {
	best  *QuietOffer // the best loop inside distanceBand by strictOrder, or nil
	short []*Loop     // the loops below the band, for padding
	tries int
}

func (f viaFound) loops() []*Loop {
	if f.best == nil {
		return f.short
	}
	return append([]*Loop{f.best.Loop}, f.short...)
}

// viaPointLoops draws up to tries random loops from src. Every loop it returns
// keeps the strict rules: quiet streets only, inside the crossing cap, turning
// round nowhere but at a street's end. A try that turns round mid-street has the
// turn cut off and is judged at its new length.
//
// Via points are drawn from the junctions no farther from the start, by quiet
// street, than half the longest loop the band allows: a loop through a farther
// one is too long to serve.
func (g *Graph) viaPointLoops(ctx context.Context, src int32, targetM float64, tries int) viaFound {
	var found viaFound
	local, junctions := g.viaReach(ctx, src, (1+distanceBand)*targetM/2, viaMaxReach)
	if len(junctions) == 0 {
		return found
	}
	rng := rand.New(rand.NewSource(viaSeed))
	router := newViaRouter(local)
	most := min(viaPointsBase+int(targetM/viaPointsPerM), viaPointsMax)
	var edges []int32
	for range tries {
		if ctx.Err() != nil {
			break
		}
		clear(router.uses)
		edges = edges[:0]
		at, cameBy, whole := int32(0), int32(-1), true
		for range 1 + rng.Intn(most) {
			via := junctions[rng.Intn(len(junctions))]
			if via == at {
				continue
			}
			if edges, whole = router.leg(ctx, edges, at, via, cameBy); !whole {
				break
			}
			at, cameBy = via, local.uid[edges[len(edges)-1]]
		}
		if whole && at != 0 {
			edges, whole = router.leg(ctx, edges, at, 0, cameBy)
		}
		if ctx.Err() != nil {
			break
		}
		found.tries++
		if !whole || at == 0 {
			continue
		}
		nodes := []int32{src}
		for _, e := range edges {
			nodes = append(nodes, local.run[e]...)
		}
		loop := g.loopFromPath(g.trimUTurns(nodes))
		if loop == nil || loop.crossings > strictMaxCrossings || loop.AreaEfficiency < spurFloor {
			continue
		}
		loop.viaPoint = true
		switch {
		case inDistanceBand(loop.DistanceM, targetM):
			found.best = betterStrict(found.best, &QuietOffer{Loop: loop, Report: g.strictReport(loop.path)}, targetM)
		case loop.DistanceM < targetM:
			if !slices.ContainsFunc(found.short, func(o *Loop) bool { return slices.Equal(o.path, loop.path) }) {
				found.short = append(found.short, loop)
			}
			if len(found.short) >= 2*viaMaxShortKept {
				found.short = longestOnce(g, found.short)[:viaMaxShortKept]
			}
		}
	}
	found.short = longestOnce(g, found.short)
	return found
}

// SearchViaPointAlone answers a strict ask from the via-point search only, for
// measuring it apart from the far-point one (cmd/measure_strict). The service
// does not call it. The result is nil when no loop fits.
func (g *Graph) SearchViaPointAlone(ctx context.Context, startLat, startLng, targetM float64, opts ViaPointOptions) (*QuietOffer, int) {
	src, ok := g.NearestNode(startLat, startLng)
	if !ok || !g.touchesQuiet(src) {
		return nil, 0
	}
	whole, tries, cancel := opts.limit(ctx)
	defer cancel()
	found := g.viaPointLoops(tries, src, targetM, opts.Tries)
	best, _ := g.judgeStrict(whole, found.loops(), targetM)
	return best, found.tries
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

package graph

import (
	"container/heap"
	"context"
)

// strictMaxCrossings is the default cap on busy-road crossings in one strict
// loop: enough to get over one road and back, which is what the worked
// examples behind the mode needed, and no licence to weave across it.
const strictMaxCrossings = 2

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
}

// best is the cheapest state at a node, the fewer crossings on a tie.
func (t *strictTree) best(node int32, maxCrossings int) (strictKey, bool) {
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

// countCrossings is the number of busy-road crossings along a node path. A
// closed path (first node == last) also counts the step through the shared
// node: a runner who leaves a busy road's node on one side and comes home on
// the other has the road between them and where they set off.
func (g *Graph) countCrossings(path []int32) int {
	n := 0
	for i := 1; i+1 < len(path); i++ {
		if g.isCrossing(path[i-1], path[i], path[i+1]) {
			n++
		}
	}
	if len(path) > 2 && path[0] == path[len(path)-1] && g.isCrossing(path[len(path)-2], path[0], path[1]) {
		n++
	}
	return n
}

// strictDijkstra is the strict-quiet counterpart of dijkstra. It travels only
// edges strictQuietAttr allows, so a busy road is never run along, and it keeps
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
			if !strictQuietAttr(g.edgeAttr[e]) {
				continue
			}
			v := g.edgeTo[e]
			used := u.used
			if busy && arrivedFrom >= 0 && v != arrivedFrom {
				used++
			}
			if v == target && leftBy >= 0 && g.isCrossing(u.node, v, leftBy) {
				used++
			}
			if used > int32(maxCrossings) {
				continue
			}
			realW := float64(g.edgeLen[e])
			nReal := top.real + realW
			if nReal > maxRadiusM {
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
// not rest on the search's own tally.
func (g *Graph) strictCandidates(ctx context.Context, src int32, targetM, outRadius, returnRadius float64, maxCrossings int) []*Loop {
	out := g.strictDijkstra(ctx, src, -1, -1, -1, outRadius, nil, maxCrossings)
	if ctx.Err() != nil {
		return nil
	}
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

	var candidates []*Loop
	for _, f := range g.pickFarPoints(src, targetM, outReal) {
		if ctx.Err() != nil {
			break
		}
		outPath := out.path(outKey[f])
		if len(outPath) < 2 {
			continue
		}
		left := maxCrossings - int(outKey[f].used)
		ret := g.strictDijkstra(ctx, f, outPath[len(outPath)-2], src, outPath[1], returnRadius, pathEdgeKeys(outPath), left)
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
		if loop.crossings <= maxCrossings {
			candidates = append(candidates, loop)
		}
	}
	return candidates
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

package graph

import (
	"container/heap"
	"context"
	"math"
	"time"
)

// quietNetworkCapM is where the measurement stops: twice the longest loop /cycle
// accepts, past which a longer network answers nothing a runner can ask. The cap
// is on the length measured rather than on a radius because length is what the
// work and the memory follow, in a dense city as on a lone trail.
const quietNetworkCapM = 200_000.0

const (
	// shorterAimStep and shorterAims set the searches for a loop shorter than
	// the ask. Each aims at 0.7 of the length before it, so covers about half
	// the area: where streets fill the radius, all of them together cost less
	// than the search that missed. Eight reach down to 6% of the ask.
	shorterAimStep = 0.7
	shorterAims    = 8
	// finerAimStep and finerAims set the second pass, which covers the same
	// range from the top in smaller steps.
	finerAimStep = 0.9
	finerAims    = 26
)

// QuietNetwork is the quiet street and path a strict loop from the start can use.
type QuietNetwork struct {
	// LengthM counts each street once. When Capped it is quietNetworkCapM and
	// the network is at least that long.
	LengthM float64
	Capped  bool

	edges map[uint64]struct{}
}

// QuietOffer is the longest strict loop found when none fits the length asked
// for. It keeps every strict rule, turns round only where a street ends, and is
// always shorter than the ask. It may be
// padded with dead-end spurs, which its report then says.
type QuietOffer struct {
	Loop   *Loop
	Report *StrictReport
}

// quietNetwork measures the quiet street some closed run from src can use inside
// maxCrossings, nearest first. It returns nil when ctx ends before the
// measurement does, as a part-measured length would read as a small network.
//
// A street counts when it can be reached with half the cap, not all of it. A run
// that uses a street and comes home inside the cap spends at most half on one
// side of it, and strict steps cost the same in both directions, so one of the
// two ways there is inside half. The other way about, a street reached with half
// is on the run that goes there and returns the same way.
func (g *Graph) quietNetwork(ctx context.Context, src int32, maxCrossings int, capM float64) *QuietNetwork {
	type label struct {
		real float64
		prev int32
	}
	depth := int32(maxCrossings / 2)
	n := &QuietNetwork{edges: map[uint64]struct{}{}}
	start := strictKey{src, 0}
	labels := map[strictKey]label{start: {prev: -1}}
	settled := map[strictKey]struct{}{}
	pq := &strictHeap{{key: start}}

	const ctxCheckEvery = 512
	for pops := 0; pq.Len() > 0; pops++ {
		if pops%ctxCheckEvery == 0 && ctx.Err() != nil {
			return nil
		}
		top := heap.Pop(pq).(strictItem)
		u := top.key
		if _, done := settled[u]; done {
			continue
		}
		settled[u] = struct{}{}
		from := labels[u].prev
		busy := g.busyNode(u.node)

		for e := g.edgeHead[u.node]; e < g.edgeHead[u.node+1]; e++ {
			if !g.strictQuiet(e) {
				continue
			}
			v, used := g.edgeTo[e], u.used
			if busy && from >= 0 && v != from {
				used++
			}
			if used > depth {
				continue
			}
			length := float64(g.edgeLen[e])
			key := edgeKey(u.node, v)
			if _, counted := n.edges[key]; !counted {
				n.edges[key] = struct{}{}
				n.LengthM += length
				if n.LengthM >= capM {
					n.LengthM, n.Capped = capM, true
					return n
				}
			}
			real := top.real + length
			dominated := false
			for j := int32(0); j <= used && !dominated; j++ {
				l, ok := labels[strictKey{v, j}]
				dominated = ok && l.real <= real
			}
			if dominated {
				continue
			}
			k := strictKey{v, used}
			labels[k] = label{real: real, prev: u.node}
			heap.Push(pq, strictItem{key: k, cost: real, real: real})
		}
	}
	return n
}

// shorterCandidates adds to found the loops of strict searches aimed below
// targetM. A search aimed at a length the network cannot hold samples only its
// far edge, which in a suburb is mostly dead ends, so it can miss the loops
// nearer home. It stops once found has a loop as long as the next aim.
func (g *Graph) shorterCandidates(ctx context.Context, src int32, targetM float64, network *QuietNetwork, found []*Loop) []*Loop {
	return g.searchBelow(ctx, src, targetM, network, found, shorterAimStep, shorterAims)
}

// finerCandidates looks again above the best loop in found. The far points one
// aim samples can all miss a loop that an aim a little lower would find, so one
// coarse pass can settle on a loop well short of the longest. It costs up to five
// times the search that missed, so it gets half of what is left of the budget. cut
// is whether that ran out.
func (g *Graph) finerCandidates(ctx context.Context, src int32, targetM float64, network *QuietNetwork, found []*Loop) (all []*Loop, cut bool) {
	if deadline, ok := ctx.Deadline(); ok {
		var cancel context.CancelFunc
		ctx, cancel = context.WithTimeout(ctx, time.Until(deadline)/2)
		defer cancel()
	}
	all = g.searchBelow(ctx, src, targetM, network, found, finerAimStep, finerAims)
	return all, ctx.Err() != nil
}

func (g *Graph) searchBelow(ctx context.Context, src int32, targetM float64, network *QuietNetwork, found []*Loop, step float64, aims int) []*Loop {
	aim := targetM
	if network != nil {
		aim = math.Min(aim, network.LengthM)
	}
	for range aims {
		aim *= step
		if best := largestCleanUnder(found, targetM); best != nil && best.DistanceM >= aim {
			break
		}
		if aim <= 0 || ctx.Err() != nil {
			break
		}
		outRadius, returnRadius := searchRadii(aim)
		more, _ := g.strictCandidates(ctx, src, aim, outRadius, returnRadius, strictMaxCrossings)
		found = append(found, more...)
	}
	return found
}

// largestCleanUnder is the longest candidate that is a real loop and shorter than
// limitM, or nil. Equal lengths go to the rounder one.
func largestCleanUnder(cands []*Loop, limitM float64) *Loop {
	var best *Loop
	for _, c := range cands {
		if c.AreaEfficiency < spurFloor || c.DistanceM >= limitM {
			continue
		}
		if best == nil || c.DistanceM > best.DistanceM ||
			(c.DistanceM == best.DistanceM && c.AreaEfficiency > best.AreaEfficiency) {
			best = c
		}
	}
	return best
}

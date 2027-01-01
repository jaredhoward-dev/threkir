package graph

import (
	"context"
	"math/rand"
)

// RandomResidentialStarts draws n places on ordinary quiet streets, the same
// ones for the same seed, for measuring the strict search. A place whose quiet
// network is shorter than minNetworkM is passed over and counted in skipped.
// Fewer than n come back when the map has too few such places or ctx ends.
func (g *Graph) RandomResidentialStarts(ctx context.Context, seed int64, n int, minNetworkM float64) (starts []Coord, skipped int) {
	if g.NumNodes() == 0 {
		return nil, 0
	}
	rng := rand.New(rand.NewSource(seed))
	for draws := 0; len(starts) < n && draws < 1000*n && ctx.Err() == nil; draws++ {
		node := int32(rng.Intn(g.NumNodes()))
		if !g.onResidentialStreet(node) {
			continue
		}
		if net := g.quietNetwork(ctx, node, strictMaxCrossings, quietNetworkCapM); net == nil || net.LengthM < minNetworkM {
			skipped++
			continue
		}
		starts = append(starts, g.coordOf(node))
	}
	return starts, skipped
}

func (g *Graph) onResidentialStreet(n int32) bool {
	for e := g.edgeHead[n]; e < g.edgeHead[n+1]; e++ {
		if g.strictQuiet(e) && g.edgeAttr[e]&classMask == classResidential {
			return true
		}
	}
	return false
}

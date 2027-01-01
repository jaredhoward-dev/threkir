package graph

import (
	"cmp"
	"context"
	"slices"
	"strings"
)

// MaxAllowedStreets is how many busier streets one strict request may allow.
// The mode's promise is quiet streets, and the worked examples behind it needed
// one connector; a longer list is a different route preference.
const MaxAllowedStreets = 3

// busyRoadRow is one directed busy edge with the road it belongs to.
type busyRoadRow struct {
	edge int32
	name uint32
	road uint8
}

// busyRoadTable is the name and class of every busy edge, ascending by edge
// index. Only busy edges have a row, so the quiet majority of a country's edges
// cost nothing. The names are the crossing table's.
type busyRoadTable struct {
	edge []int32
	name []uint32 // index into crossingTable.names, 0 for none
	road []uint8  // index into busyClasses
}

func newBusyRoadTable(rows []busyRoadRow) busyRoadTable {
	slices.SortFunc(rows, func(a, b busyRoadRow) int { return cmp.Compare(a.edge, b.edge) })
	t := busyRoadTable{
		edge: make([]int32, len(rows)),
		name: make([]uint32, len(rows)),
		road: make([]uint8, len(rows)),
	}
	for i, r := range rows {
		t.edge[i], t.name[i], t.road[i] = r.edge, r.name, r.road
	}
	return t
}

// at is the name index and class of a busy edge, zero for an edge with no row.
func (t *busyRoadTable) at(e int32) (name uint32, road uint8) {
	if i, ok := slices.BinarySearch(t.edge, e); ok {
		return t.name[i], t.road[i]
	}
	return 0, 0
}

// allowance is the busier streets one strict request allows, by name index.
// The value is the position of the name in the request.
type allowance struct {
	ids map[uint32]int
}

// streetKey is the form two street names are compared in: case folded, trimmed,
// runs of whitespace collapsed. The whole name must match; "Elm" does not allow
// "Elm Street".
func streetKey(name string) string {
	return strings.ToLower(strings.Join(strings.Fields(name), " "))
}

// allowing returns the graph a strict request that allows the named streets
// searches, and for each name whether any busy road carries it. The view shares
// every slice with g, which stays as built. A request that matches nothing gets
// g itself.
//
// Only a busy road can be allowed. A quiet street needs no allowing, and one
// barred to strict travel (private, or a car park aisle) stays barred whatever
// it is called.
func (g *Graph) allowing(names []string) (view *Graph, matched []bool) {
	matched = make([]bool, len(names))
	if len(names) == 0 {
		return g, matched
	}
	want := make(map[string]int, len(names))
	for i, n := range names {
		if k := streetKey(n); k != "" {
			if _, dup := want[k]; !dup {
				want[k] = i
			}
		}
	}
	a := &allowance{ids: map[uint32]int{}}
	for id, name := range g.crossings.names {
		if id == 0 {
			continue
		}
		if i, ok := want[streetKey(name)]; ok {
			a.ids[uint32(id)] = i
			matched[i] = true
		}
	}
	if len(a.ids) == 0 {
		return g, matched
	}
	v := *g
	v.allowed = a
	return &v, matched
}

// allowedName is the request position of the allowed street edge e is part of,
// or -1 when e is not on one.
func (g *Graph) allowedName(e int32) int {
	if g.allowed == nil || !busyAttr(g.edgeAttr[e]) {
		return -1
	}
	name, _ := g.busyRoads.at(e)
	if i, ok := g.allowed.ids[name]; ok {
		return i
	}
	return -1
}

// touchesAllowed is whether a street the request allows meets node n.
func (g *Graph) touchesAllowed(n int32) bool {
	for e := g.edgeHead[n]; e < g.edgeHead[n+1]; e++ {
		if g.allowedName(e) >= 0 {
			return true
		}
	}
	return false
}

// busyEdge is whether an edge is a busy road for this search: one by its
// attributes that the request has not allowed. An allowed street is an ordinary
// quiet street in every strict rule, so running along it or over it spends no
// crossing, and it counts towards the quiet network and the quiet share.
func (g *Graph) busyEdge(e int32) bool {
	return busyAttr(g.edgeAttr[e]) && g.allowedName(e) < 0
}

// strictQuiet is whether strict mode may travel along an edge.
func (g *Graph) strictQuiet(e int32) bool {
	return g.edgeAttr[e]&attrBarred == 0 && !g.busyEdge(e)
}

// busiestRoadAt names the busy road a crossing at n is of, leaving out the
// streets the request allows: the busiest there, and a named one over an
// unnamed one of the same class, as buildCrossings chooses.
func (g *Graph) busiestRoadAt(n int32) (name, class string) {
	var bestName uint32
	var bestRoad uint8
	for e := g.edgeHead[n]; e < g.edgeHead[n+1]; e++ {
		if !g.busyEdge(e) {
			continue
		}
		id, road := g.busyRoads.at(e)
		if road > bestRoad || (road == bestRoad && bestName == 0) {
			bestName, bestRoad = id, road
		}
	}
	if int(bestName) < len(g.crossings.names) {
		name = g.crossings.names[bestName]
	}
	return name, busyClasses[bestRoad]
}

// SearchQuietStrict is SearchCycle under PrefQuietStrict for a runner who
// allows up to MaxAllowedStreets named busier streets. The names are matched
// whole against the map's, see streetKey. The caller bounds how many there are.
//
// via switches the via-point search on beside the far-point one; its zero value
// is off.
//
// AllowedUsed and AllowedNotFound in the result repeat the names as given.
func (g *Graph) SearchQuietStrict(ctx context.Context, startLat, startLng, targetM float64, allowedStreets []string, via ViaPointOptions) CycleResult {
	view, matched := g.allowing(allowedStreets)
	var res CycleResult
	if via.Tries > 0 {
		res = view.searchViaPointFirst(ctx, startLat, startLng, targetM, via)
	} else {
		res = view.searchStrict(ctx, startLat, startLng, targetM, strictDiagnosisBudget)
	}
	if len(allowedStreets) == 0 || ctx.Err() != nil {
		return res
	}

	view.reportAllowed(&res, allowedStreets, matched)
	return res
}

// reportAllowed fills AllowedUsed and AllowedNotFound. matched is, per name,
// whether the extract has a busy road called that.
//
// A network measured whole holds every street a strict run from here can use,
// so a name with no edge in it is out of reach. One that stopped at its cap
// says nothing of the streets beyond it, and an empty one means the start is
// not on a quiet street, which is not the name's fault. For those, as when
// there was no time to measure, all that is known is whether the map has the
// name at all.
func (g *Graph) reportAllowed(res *CycleResult, allowedStreets []string, matched []bool) {
	served := res.Best != nil && res.Applied == PrefQuietStrict
	if served {
		for _, i := range g.allowedAlong(res.Best.path) {
			res.AllowedUsed = append(res.AllowedUsed, allowedStreets[i])
		}
	}
	if n := res.QuietNetwork; n != nil && !n.Capped && len(n.edges) > 0 {
		clear(matched)
		if served {
			for _, i := range g.allowedAlong(res.Best.path) {
				matched[i] = true
			}
		}
		for key := range n.edges {
			if e, ok := g.edgeBetween(int32(key>>32), int32(uint32(key))); ok {
				if i := g.allowedName(e); i >= 0 {
					matched[i] = true
				}
			}
		}
	}
	seen := map[string]struct{}{}
	for i, name := range allowedStreets {
		k := streetKey(name)
		if _, dup := seen[k]; dup {
			continue
		}
		seen[k] = struct{}{}
		if !matched[i] {
			res.AllowedNotFound = append(res.AllowedNotFound, name)
		}
	}
}

// allowedAlong lists the request positions of the allowed streets a path
// travels, each once, in the order the runner first reaches them.
func (g *Graph) allowedAlong(path []int32) []int {
	var out []int
	for i := 1; i < len(path); i++ {
		e, ok := g.edgeBetween(path[i-1], path[i])
		if !ok {
			continue
		}
		if at := g.allowedName(e); at >= 0 && !slices.Contains(out, at) {
			out = append(out, at)
		}
	}
	return out
}

package graph

import (
	"context"
	"fmt"
	"math"
	"os"
	"runtime"
	"strconv"
	"strings"

	"github.com/paulmach/osm"
	"github.com/paulmach/osm/osmpbf"
)

// Stats is a small summary of a built graph, surfaced on /health and logged at
// startup so an operator can confirm the right PBF loaded.
type Stats struct {
	Nodes int `json:"nodes"`
	Edges int `json:"edges"`
	Ways  int `json:"ways"`
}

// footWhitelist is the set of OSM highway= values a pedestrian may use. It
// mirrors the intent of OSRM's foot.lua (the same profile the map-matching
// graph is built with): pedestrian-permitted ways in, motorway-class out. Kept
// deliberately generous — parks and trails are exactly what runners want, and
// over-inclusion at worst routes onto a road a runner could legally walk.
var footWhitelist = map[string]bool{
	"footway":        true,
	"path":           true,
	"pedestrian":     true,
	"steps":          true,
	"living_street":  true,
	"residential":    true,
	"service":        true,
	"unclassified":   true,
	"tertiary":       true,
	"tertiary_link":  true,
	"secondary":      true,
	"secondary_link": true,
	"primary":        true,
	"primary_link":   true,
	"track":          true,
	"road":           true,
	"cycleway":       true,
	"bridleway":      true,
	"corridor":       true,
}

// footBlacklist is the set of highway= values a pedestrian may never use,
// regardless of other tags — motorway-class roads and non-routable placeholders.
var footBlacklist = map[string]bool{
	"motorway":      true,
	"motorway_link": true,
	"trunk":         true,
	"trunk_link":    true,
	"construction":  true,
	"proposed":      true,
	"raceway":       true,
	"bus_guideway":  true,
}

// footAllowed decides whether a way is foot-routable from its tags. An explicit
// foot= tag wins over the highway class either way; otherwise the highway must
// be whitelisted and not access-restricted.
func footAllowed(tags osm.Tags) bool {
	highway := tags.Find("highway")
	if highway == "" {
		return false
	}
	// Non-routable placeholders are never walkable, even with foot=yes — OSRM's
	// foot.lua has no speed-table entry for them at all, so a pedestrian-detour
	// foot tag on a construction site must NOT route through it. This precedes
	// the foot= override (which legitimately lets foot=yes onto a motorway/trunk).
	if highway == "construction" || highway == "proposed" {
		return false
	}
	switch tags.Find("foot") {
	case "no", "private":
		return false
	case "yes", "designated", "permissive", "destination":
		return true
	}
	if footBlacklist[highway] {
		return false
	}
	switch tags.Find("access") {
	case "no", "private":
		return false
	}
	return footWhitelist[highway]
}

// strictFastKmh is the posted limit above which a street-class road is treated
// as busy by strict mode. 50 km/h is the default urban limit across most of
// Europe and 30 mph (48 km/h) the UK's, so a tagged default never demotes a
// street; the first common limit above it is 35 mph (56 km/h), the usual US
// collector, which is the road the tag exists to catch.
const strictFastKmh = 50

// maxspeedKmh reads an OSM maxspeed= value. ok is false for a missing value and
// for the non-numeric ones (walk, signals, a country:zone code): no data, which
// must never read as slow or as fast.
func maxspeedKmh(v string) (kmh float64, ok bool) {
	v = strings.TrimSpace(v)
	if v == "none" {
		return math.Inf(1), true
	}
	digits := 0
	for digits < len(v) && (v[digits] >= '0' && v[digits] <= '9' || v[digits] == '.') {
		digits++
	}
	n, err := strconv.ParseFloat(v[:digits], 64)
	if err != nil {
		return 0, false
	}
	switch strings.TrimSpace(v[digits:]) {
	case "", "km/h", "kmh", "kph":
		return n, true
	case "mph":
		return n * 1.609344, true
	case "knots":
		return n * 1.852, true
	}
	return 0, false
}

// strictAttrFor is the strict-mode half of a kept way's attribution: the tags
// the three-bucket road class is too coarse to carry.
//
//   - A residential-bucket road posted above strictFastKmh is busy (attrFast).
//   - highway=service is barred unless it is service=alley: the rest are car
//     parks, driveways and yard roads, which are neither a street to run along
//     nor a busy road to count a crossing of.
//   - highway=road is barred: the class is unknown, so it cannot be called
//     quiet.
//   - Restricted access is barred. A plain access=private never reaches here
//     (footAllowed drops it for every mode); what does is a private or
//     customers-only way that foot=permissive or foot=destination let in.
//
// An explicit foot=yes or foot=designated lifts the service and access bars, the
// same precedence footAllowed gives the tag. An arterial carries no strict bits:
// its class already says everything strict mode needs.
func strictAttrFor(tags osm.Tags, class uint8) uint8 {
	if class == classArterial {
		return 0
	}
	var attr uint8
	if class == classResidential {
		if kmh, ok := maxspeedKmh(tags.Find("maxspeed")); ok && kmh > strictFastKmh {
			attr |= attrFast
		}
	}
	highway := tags.Find("highway")
	if highway == "road" {
		return attr | attrBarred
	}
	switch tags.Find("foot") {
	case "yes", "designated":
		return attr
	}
	if highway == "service" && tags.Find("service") != "alley" {
		return attr | attrBarred
	}
	switch tags.Find("access") {
	case "private", "no", "customers", "delivery":
		return attr | attrBarred
	}
	return attr
}

// footWay is one kept way: its node-id sequence, the road-class bucket every
// segment along it inherits, and its strict-mode bits. A busy way also carries
// what a crossing of it reports: its class (an index into busyClasses) and its
// name (an index into roadNames).
type footWay struct {
	nodes  []int64
	class  uint8
	strict uint8
	road   uint8
	name   uint32
}

// wayRole is what one way of the extract contributes: green geometry for the
// occupancy raster, a foot-routable way carrying its road class, or neither.
type wayRole struct {
	green  bool
	kept   bool
	class  uint8
	strict uint8
}

// roleForWay is the whole tag→attribution decision for one way, kept out of the
// scanner loop so it can be exercised without a PBF. Green is tested first, but
// the order is not what separates the two: greenWay already refuses anything
// tagged highway=, so a park's footpath is a graph edge and earns its green flag
// from the raster like any other edge.
func roleForWay(tags osm.Tags) wayRole {
	if greenWay(tags) {
		return wayRole{green: true}
	}
	if !footAllowed(tags) {
		return wayRole{}
	}
	class := roadClassFor(tags.Find("highway"))
	return wayRole{kept: true, class: class, strict: strictAttrFor(tags, class)}
}

// wayScan is what one pass over the PBF's ways yields: the foot-routable ways
// with their road class, the green-space ways the scenic attribution needs, and
// the node ids each set references. The two sets stay separate so the green
// coordinates can be released before the graph itself is allocated.
type wayScan struct {
	refs      map[int64]struct{}
	greenRefs map[int64]struct{}
	kept      []footWay
	green     [][]int64
	hidden    []int64  // nodes of roads the foot graph leaves out
	names     []string // busy-road names, indexed by footWay.name
}

// Build parses an OSM PBF at `path` into a foot-routable Graph. Two passes over
// the file: the first reads ways (foot-filtered, plus the green-space areas) to
// learn which node ids are needed; the second reads only those nodes'
// coordinates and crossing-control tags. This keeps the coordinate map to the foot network rather than
// every node in the extract.
func Build(path string) (*Graph, Stats, error) {
	ws, err := scanWays(path)
	if err != nil {
		return nil, Stats{}, err
	}
	coords, greenCoords, controls, err := scanNodes(path, ws.refs, ws.greenRefs)
	if err != nil {
		return nil, Stats{}, err
	}
	for _, id := range ws.hidden {
		if _, onFoot := ws.refs[id]; onFoot {
			controls[id] |= ctlHiddenRoad
		}
	}
	ws.hidden = nil
	// The two id sets have done their whole job — the coordinates are keyed by
	// id now — but ws stays live to the end for ws.kept, and liveness is per
	// variable, not per field, so nothing else releases them before the builder
	// below, which is the run's peak allocation. A country extract's foot
	// network runs to tens of millions of ids and both sets are held to it.
	ws.refs, ws.greenRefs = nil, nil

	gg := newGreenGrid(greenCoords)
	for _, w := range ws.green {
		pts := make([]Coord, 0, len(w))
		for _, id := range w {
			if c, ok := greenCoords[id]; ok {
				pts = append(pts, c)
			}
		}
		gg.markWay(pts, len(w) > 2 && w[0] == w[len(w)-1])
	}
	// The occupancy raster is all that is wanted from the green geometry, and
	// the polygons are held by the same field liveness. greenCoords needs no
	// help — liveness analysis stops treating an unread local as a GC root.
	ws.green = nil

	g := assemble(ws.kept, coords, gg, crossingNotes{controls: controls, names: ws.names})
	return g, Stats{Nodes: g.NumNodes(), Edges: g.NumEdges(), Ways: len(ws.kept)}, nil
}

// assemble walks the kept ways into the graph. Every segment inherits its way's
// road class plus the green flag its own MIDPOINT earns from the raster — green
// is a property of where a way runs, not of the way, so a street clipping a park
// corner is green only along the segments that clip it. A node the second pass
// never saw breaks the chain rather than joining across the hole.
func assemble(kept []footWay, coords map[int64]Coord, gg *greenGrid, notes crossingNotes) *Graph {
	b := newBuilder()
	for _, w := range kept {
		var prev int64 = -1
		var prevOK bool
		for _, id := range w.nodes {
			c, ok := coords[id]
			if ok {
				b.addNode(id, c)
			}
			if prevOK && ok {
				p := coords[prev]
				attr := w.class | w.strict
				if gg.contains((p.Lat+c.Lat)/2, (p.Lng+c.Lng)/2) {
					attr |= attrGreen
				}
				b.addRoadSegment(prev, id, attr, w.road, w.name)
			}
			prev, prevOK = id, ok
		}
	}
	g := b.finalize()
	g.buildCrossings(kept, b.idx, notes)
	return g
}

// scanWays reads only ways, collecting the foot-routable ones with their road
// class and the green-space areas, plus the node ids each references. Both are
// taken in the SAME pass — the file is already streaming every way, so a
// separate pass for green space would double the parse for nothing.
func scanWays(path string) (wayScan, error) {
	f, err := os.Open(path)
	if err != nil {
		return wayScan{}, fmt.Errorf("open pbf: %w", err)
	}
	defer f.Close()

	scanner := osmpbf.New(context.Background(), f, runtime.NumCPU())
	scanner.SkipNodes = true
	scanner.SkipRelations = true
	defer scanner.Close()

	out := wayScan{refs: make(map[int64]struct{}), greenRefs: make(map[int64]struct{})}
	names := newRoadNames()
	for scanner.Scan() {
		w, ok := scanner.Object().(*osm.Way)
		if !ok {
			continue
		}
		role := roleForWay(w.Tags)
		if !role.green && !role.kept {
			if hiddenRoad(w.Tags) {
				for _, wn := range w.Nodes {
					out.hidden = append(out.hidden, int64(wn.ID))
				}
			}
			continue
		}
		refs := out.refs
		if role.green {
			refs = out.greenRefs
		}
		ids := make([]int64, 0, len(w.Nodes))
		for _, wn := range w.Nodes {
			id := int64(wn.ID)
			ids = append(ids, id)
			refs[id] = struct{}{}
		}
		if len(ids) < 2 {
			continue
		}
		if role.green {
			out.green = append(out.green, ids)
		} else {
			fw := footWay{nodes: ids, class: role.class, strict: role.strict}
			if busyAttr(role.class | role.strict) {
				fw.road = busyClassRank(w.Tags.Find("highway"))
				fw.name = names.add(w.Tags)
			}
			out.kept = append(out.kept, fw)
		}
	}
	if err := scanner.Err(); err != nil {
		return wayScan{}, fmt.Errorf("scan ways: %w", err)
	}
	out.names = names.list
	return out, nil
}

// scanNodes reads only nodes, keeping coordinates for the two referenced sets
// and, for the few foot-network nodes that have them, crossing-control bits. The
// tags are in the blocks this pass already decodes, so they cost no third pass.
func scanNodes(path string, refs, greenRefs map[int64]struct{}) (coords, greenCoords map[int64]Coord, controls map[int64]ctlBits, err error) {
	f, err := os.Open(path)
	if err != nil {
		return nil, nil, nil, fmt.Errorf("open pbf: %w", err)
	}
	defer f.Close()

	scanner := osmpbf.New(context.Background(), f, runtime.NumCPU())
	scanner.SkipWays = true
	scanner.SkipRelations = true
	defer scanner.Close()

	coords = make(map[int64]Coord, len(refs))
	greenCoords = make(map[int64]Coord, len(greenRefs))
	controls = make(map[int64]ctlBits)
	for scanner.Scan() {
		n, ok := scanner.Object().(*osm.Node)
		if !ok {
			continue
		}
		id := int64(n.ID)
		c := Coord{Lng: n.Lon, Lat: n.Lat}
		if _, want := refs[id]; want {
			coords[id] = c
			if ctl := controlTags(n.Tags); ctl != 0 {
				controls[id] = ctl
			}
		}
		if _, want := greenRefs[id]; want {
			greenCoords[id] = c
		}
	}
	if err := scanner.Err(); err != nil {
		return nil, nil, nil, fmt.Errorf("scan nodes: %w", err)
	}
	return coords, greenCoords, controls, nil
}

// builder accumulates nodes and undirected segments, deduping each, then emits
// an immutable CSR Graph. Shared by Build (from a PBF) and the unit tests (which
// construct small graphs by hand).
type builder struct {
	idx      map[int64]int32
	lat, lng []float64
	segFrom  []int32
	segTo    []int32
	segLen   []float32
	segAttr  []uint8
	seenSeg  map[uint64]struct{}

	// The busy segments, ascending, with the class and name of the road each
	// belongs to.
	busySeg  []int32
	busyRoad []uint8
	busyName []uint32
}

func newBuilder() *builder {
	return &builder{idx: make(map[int64]int32), seenSeg: make(map[uint64]struct{})}
}

func (b *builder) addNode(id int64, c Coord) int32 {
	if i, ok := b.idx[id]; ok {
		return i
	}
	i := int32(len(b.lat))
	b.idx[id] = i
	b.lat = append(b.lat, c.Lat)
	b.lng = append(b.lng, c.Lng)
	return i
}

func (b *builder) addSegment(idA, idB int64, attr uint8) {
	a, okA := b.idx[idA]
	c, okC := b.idx[idB]
	if !okA || !okC || a == c {
		return
	}
	key := edgeKey(a, c)
	if _, dup := b.seenSeg[key]; dup {
		return
	}
	b.seenSeg[key] = struct{}{}
	b.segFrom = append(b.segFrom, a)
	b.segTo = append(b.segTo, c)
	length := haversineM(b.lat[a], b.lng[a], b.lat[c], b.lng[c])
	b.segLen = append(b.segLen, float32(length))
	b.segAttr = append(b.segAttr, attr)
}

// addRoadSegment is addSegment for a way that knows its road: a busy segment
// keeps the class and name its crossings report and an allowed street is
// matched by.
func (b *builder) addRoadSegment(idA, idB int64, attr, road uint8, name uint32) {
	before := len(b.segFrom)
	b.addSegment(idA, idB, attr)
	if len(b.segFrom) == before || !busyAttr(attr) {
		return
	}
	b.busySeg = append(b.busySeg, int32(before))
	b.busyRoad = append(b.busyRoad, road)
	b.busyName = append(b.busyName, name)
}

// finalize converts the accumulated undirected segments into a directed CSR
// adjacency (each segment becomes two directed edges) and builds the spatial
// index.
func (b *builder) finalize() *Graph {
	n := len(b.lat)
	degree := make([]int32, n)
	for i := range b.segFrom {
		degree[b.segFrom[i]]++
		degree[b.segTo[i]]++
	}
	edgeHead := make([]int32, n+1)
	for i := 0; i < n; i++ {
		edgeHead[i+1] = edgeHead[i] + degree[i]
	}
	total := edgeHead[n]
	edgeTo := make([]int32, total)
	edgeLen := make([]float32, total)
	edgeAttr := make([]uint8, total)
	cursor := make([]int32, n)
	copy(cursor, edgeHead[:n])
	put := func(from, to int32, length float32, attr uint8) int32 {
		pos := cursor[from]
		edgeTo[pos] = to
		edgeLen[pos] = length
		edgeAttr[pos] = attr
		cursor[from]++
		return pos
	}
	busy := make([]busyRoadRow, 0, 2*len(b.busySeg))
	next := 0
	for i := range b.segFrom {
		from, to, length, attr := b.segFrom[i], b.segTo[i], b.segLen[i], b.segAttr[i]
		there := put(from, to, length, attr)
		back := put(to, from, length, attr)
		if next < len(b.busySeg) && b.busySeg[next] == int32(i) {
			road, name := b.busyRoad[next], b.busyName[next]
			busy = append(busy, busyRoadRow{there, name, road}, busyRoadRow{back, name, road})
			next++
		}
	}
	g := &Graph{
		lat:      b.lat,
		lng:      b.lng,
		edgeHead: edgeHead,
		edgeTo:   edgeTo,
		edgeLen:  edgeLen,
		edgeAttr: edgeAttr,
	}
	g.busyRoads = newBusyRoadTable(busy)
	g.grid = buildGrid(b.lat, b.lng)
	return g
}

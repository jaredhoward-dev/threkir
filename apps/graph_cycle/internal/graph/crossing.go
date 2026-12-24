package graph

import (
	"math"
	"slices"
	"strings"

	"github.com/paulmach/osm"
)

// Crossing is one busy-road crossing on a strict loop, in the order the runner
// meets it. RoadName and RoadClass are empty when the map does not say.
type Crossing struct {
	Point     Coord
	RoadName  string
	RoadClass string // the OSM highway= value, with any _link suffix dropped
	Control   Control
}

// Control is what the map says helps a runner over a busy road.
type Control uint8

const (
	// ControlNoneMapped is no data. It is never evidence that the crossing has
	// no signal or markings: most crossings in OSM carry no tag at all.
	ControlNoneMapped Control = iota
	ControlMarked
	ControlStop
	ControlSignal
)

// String is the wire token.
func (c Control) String() string {
	switch c {
	case ControlSignal:
		return "signal"
	case ControlStop:
		return "stop"
	case ControlMarked:
		return "marked"
	}
	return "none_mapped"
}

// ctlBits is what one node's tags say. Kept only until the crossing table is
// built.
type ctlBits uint16

const (
	ctlSignal         ctlBits = 1 << iota // highway=traffic_signals
	ctlCrossingSignal                     // a pedestrian crossing with its own signal
	ctlMarked                             // a pedestrian crossing with markings
	ctlStop                               // highway=stop
	ctlStopAll                            // the stop sign is on every approach
	ctlForward                            // the signal or sign faces traffic running with the way
	ctlBackward                           // or against it
	ctlHiddenRoad                         // a road the foot graph leaves out also meets here
)

// controlTags reads a node's crossing-control tags. 0 means nothing useful, and
// the caller keeps nothing for such a node.
//
// Crossings are tagged in two schemes. The older crossing=traffic_signals /
// marked / zebra / uncontrolled (which means marked, without a signal) is
// deprecated for crossing:signals= and crossing:markings=. Each newer key
// decides its own question when present, including when its answer is no.
func controlTags(tags osm.Tags) ctlBits {
	switch tags.Find("highway") {
	case "traffic_signals":
		switch tags.Find("traffic_signals") {
		case "ramp_meter", "emergency", "blinker":
			return 0 // does not stop ordinary traffic for whoever is crossing
		}
		out := ctlSignal | directionBits(tags, "traffic_signals:direction")
		if tags.Find("crossing") == "traffic_signals" || tags.Find("crossing:signals") == "yes" {
			out |= ctlCrossingSignal
		}
		return out
	case "stop":
		out := ctlStop | directionBits(tags, "direction")
		if v := tags.Find("stop"); v == "all" || v == "4way" {
			out |= ctlStopAll
		}
		return out
	case "crossing":
		old := tags.Find("crossing")
		signal := old == "traffic_signals"
		marked := old == "marked" || old == "zebra" || old == "uncontrolled"
		if v := tags.Find("crossing:signals"); v != "" {
			signal = v != "no"
		}
		if v := tags.Find("crossing:markings"); v != "" {
			marked = v != "no"
		}
		var out ctlBits
		if signal {
			out |= ctlCrossingSignal
		}
		if marked {
			out |= ctlMarked
		}
		return out
	}
	return 0
}

// directionBits reads which way the traffic a control stops is running, relative
// to the node order of its way. Anything but forward or backward, a missing tag
// included, does not say.
func directionBits(tags osm.Tags, key string) ctlBits {
	v := tags.Find(key)
	if v == "" {
		v = tags.Find("direction")
	}
	switch v {
	case "forward":
		return ctlForward
	case "backward":
		return ctlBackward
	}
	return 0
}

// hiddenRoad is whether a way the foot graph leaves out is still a road that can
// make a junction, such as a motorway ramp. A signal beside one is likely that
// junction's, so the matching has to know it is there.
func hiddenRoad(tags osm.Tags) bool {
	return busyClassRank(tags.Find("highway")) > busyClassRank("service")
}

// busyClasses are the highway= values a busy road can have, least busy first,
// so the index doubles as the rank that picks one road where several meet. The
// first is "not known"; the street classes are there for roads demoted by
// maxspeed.
var busyClasses = []string{
	"", "service", "living_street", "residential", "road", "unclassified",
	"tertiary", "secondary", "primary", "trunk", "motorway",
}

func busyClassRank(highway string) uint8 {
	i := slices.Index(busyClasses, strings.TrimSuffix(highway, "_link"))
	return uint8(max(i, 0))
}

// roadNames interns the names of busy roads. Index 0 is "no name".
type roadNames struct {
	list []string
	idx  map[string]uint32
}

func newRoadNames() *roadNames {
	return &roadNames{list: []string{""}, idx: map[string]uint32{"": 0}}
}

// add returns the index of a way's name, or of its ref ("VA 7") when it has no
// name, since that is then what its signs say.
func (r *roadNames) add(tags osm.Tags) uint32 {
	name := strings.TrimSpace(tags.Find("name"))
	if name == "" {
		name = strings.TrimSpace(tags.Find("ref"))
	}
	if i, ok := r.idx[name]; ok {
		return i
	}
	// Cloned so that one name does not hold the PBF block it was cut from.
	name = strings.Clone(name)
	i := uint32(len(r.list))
	r.list = append(r.list, name)
	r.idx[name] = i
	return i
}

// crossingNotes is what the two PBF passes learned that only the crossing table
// needs: the control bits of tagged nodes by OSM id, and the busy-road names.
type crossingNotes struct {
	controls map[int64]ctlBits
	names    []string
}

// crossingTable describes the nodes where a strict loop can cross a busy road,
// ascending by node index. Parallel slices, so a row is 10 bytes, and only
// those nodes have one.
type crossingTable struct {
	node    []int32
	name    []uint32
	class   []uint8
	control []uint8
	names   []string
}

// crossable is whether a strict loop can cross a busy road at a node: a busy
// edge touches it, and there are two quiet edges to step between.
func (g *Graph) crossable(n int32) bool {
	quiet := 0
	for e := g.edgeHead[n]; e < g.edgeHead[n+1]; e++ {
		if g.strictQuiet(e) {
			quiet++
		}
	}
	return quiet >= 2 && g.busyNode(n)
}

// crossableWhenAllowed is whether n can be crossed only once a request allows a
// street: busy roads of different names meet there, so with one allowed the
// runner on it steps over the other. Such a node gets a row for its control,
// which cannot be worked out after the build.
func (g *Graph) crossableWhenAllowed(n int32) bool {
	first, seen, differ := uint32(0), false, false
	for e := g.edgeHead[n]; e < g.edgeHead[n+1]; e++ {
		if !busyAttr(g.edgeAttr[e]) {
			continue
		}
		name, _ := g.busyRoads.at(e)
		if seen && name != first {
			differ = true
		}
		first, seen = name, true
	}
	return differ && !g.crossable(n)
}

// buildCrossings fills the graph's crossing table. idx maps an OSM node id to
// its graph index.
func (g *Graph) buildCrossings(kept []footWay, idx map[int64]int32, notes crossingNotes) {
	rows := 0
	for n := int32(0); n < int32(g.NumNodes()); n++ {
		if g.crossable(n) || g.crossableWhenAllowed(n) {
			rows++
		}
	}
	controls := newControlMap(kept, idx, notes.controls)
	t := crossingTable{
		node:    make([]int32, 0, rows),
		name:    make([]uint32, rows),
		class:   make([]uint8, rows),
		control: make([]uint8, 0, rows),
		names:   notes.names,
	}
	for n := int32(0); n < int32(g.NumNodes()); n++ {
		switch {
		case g.crossable(n):
			t.node = append(t.node, n)
			t.control = append(t.control, uint8(g.controlAt(n, controls)))
		case g.crossableWhenAllowed(n):
			// controlAt credits a crosswalk on any busy arm, and here one arm
			// may be the allowed street the runner is on, whose crosswalk is
			// not over the road being crossed. Markings are not claimed.
			ctl := g.controlAt(n, controls)
			if ctl == ControlMarked {
				ctl = ControlNoneMapped
			}
			t.node = append(t.node, n)
			t.control = append(t.control, uint8(ctl))
		}
	}
	// Where several busy roads meet, the busiest names the crossing, and a
	// named one wins over an unnamed one of the same class.
	for _, w := range kept {
		if !busyAttr(w.class | w.strict) {
			continue
		}
		for _, id := range w.nodes {
			n, ok := idx[id]
			if !ok {
				continue
			}
			row, ok := slices.BinarySearch(t.node, n)
			if !ok {
				continue
			}
			if w.road > t.class[row] || (w.road == t.class[row] && t.name[row] == 0) {
				t.class[row], t.name[row] = w.road, w.name
			}
		}
	}
	g.crossings = t
}

// controlMap is the control bits by graph node, with way-relative directions
// resolved to the nodes the stopped traffic runs between.
type controlMap struct {
	bits    map[int32]ctlBits
	heading map[int32]heading
}

// heading is the traffic a directional control stops: running from one
// neighbouring node to another. A side is -1 where the way ends.
type heading struct {
	from, to int32
	unclear  bool // two ways share the node and disagree
}

func newControlMap(kept []footWay, idx map[int64]int32, byID map[int64]ctlBits) controlMap {
	m := controlMap{bits: make(map[int32]ctlBits, len(byID)), heading: map[int32]heading{}}
	for id, c := range byID {
		if n, ok := idx[id]; ok {
			m.bits[n] = c
		}
	}
	for _, w := range kept {
		if w.class == classFootFirst {
			continue
		}
		at := func(i int) int32 {
			if i >= 0 && i < len(w.nodes) {
				if n, ok := idx[w.nodes[i]]; ok {
					return n
				}
			}
			return -1
		}
		for i, id := range w.nodes {
			if byID[id]&(ctlForward|ctlBackward) == 0 {
				continue
			}
			n := at(i)
			if n < 0 {
				continue
			}
			from, to := at(i-1), at(i+1)
			if byID[id]&ctlBackward != 0 {
				from, to = to, from
			}
			h, seen := m.heading[n]
			if !seen {
				m.heading[n] = heading{from: from, to: to}
				continue
			}
			h.unclear = h.unclear || (from >= 0 && h.from >= 0) || (to >= 0 && h.to >= 0)
			h.from, h.to = max(h.from, from), max(h.to, to)
			m.heading[n] = h
		}
	}
	return m
}

// stopsToward is whether the directional control at cur stops traffic running
// from it to its neighbour next.
func (m controlMap) stopsToward(cur, next int32) bool {
	h, ok := m.heading[cur]
	if !ok || h.unclear {
		return false
	}
	return h.to == next || (h.to < 0 && h.from >= 0 && h.from != next)
}

// controlReachM is how far along an approach a control may sit and still belong
// to the junction. Signals and stop signs are often mapped at the stop line and
// a crosswalk where it is painted, rather than on the shared node.
const controlReachM = 30

// controlAt decides the control at a crossing node. Claiming a control that is
// not there is the unsafe mistake, so whatever the map leaves open is
// ControlNoneMapped.
//
// At a street junction, a signal or a crossing on the node counts, a stop sign
// on it only as an all-way stop (a bare one does not say which road stops), and
// the approaches count as far as approachControls credits them to this junction.
// A signal on any of them signals the junction. A stop sign is mapped on the
// road it stops, so "stop" needs an all-way stop or a sign on every busy
// approach. A crosswalk counts only on the busy road, since one across the quiet
// street is not on the runner's way over.
//
// A path crossing mid-block uses its own node: a pedestrian signal or markings
// count, and a road signal only when it stops both directions and is no nearby
// junction's stop line. A stop sign there stops one direction at most.
func (g *Graph) controlAt(n int32, m controlMap) Control {
	own := m.bits[n]
	signal := own&ctlCrossingSignal != 0
	marked := own&ctlMarked != 0
	allStop := false
	roadSignal := own&ctlSignal != 0

	if g.streetDegree(n) >= 3 {
		signal = signal || roadSignal
		allStop = own&ctlStopAll != 0
		busyArms, stopped := 0, 0
		for e := g.edgeHead[n]; e < g.edgeHead[n+1]; e++ {
			if g.edgeAttr[e]&classMask == classFootFirst {
				continue
			}
			seen, _ := g.approachControls(n, e, m)
			signal = signal || seen&ctlSignal != 0
			allStop = allStop || seen&ctlStopAll != 0
			if !busyAttr(g.edgeAttr[e]) {
				continue
			}
			busyArms++
			if seen&ctlStop != 0 {
				stopped++
			}
			signal = signal || seen&ctlCrossingSignal != 0
			marked = marked || seen&ctlMarked != 0
		}
		allStop = allStop || (busyArms > 0 && stopped == busyArms)
	} else if roadSignal && own&(ctlForward|ctlBackward) == 0 {
		clear := true
		for e := g.edgeHead[n]; e < g.edgeHead[n+1]; e++ {
			if g.edgeAttr[e]&classMask != classFootFirst {
				_, junctionM := g.approachControls(n, e, m)
				clear = clear && junctionM > controlReachM
			}
		}
		signal = signal || clear
	}

	switch {
	case signal:
		return ControlSignal
	case allStop:
		return ControlStop
	case marked:
		return ControlMarked
	}
	return ControlNoneMapped
}

// streetDegree is the number of edges at a node that are streets rather than
// foot-first ways, so a crosswalk joining a road does not read as a junction.
func (g *Graph) streetDegree(n int32) int {
	d := 0
	for e := g.edgeHead[n]; e < g.edgeHead[n+1]; e++ {
		if g.edgeAttr[e]&classMask != classFootFirst {
			d++
		}
	}
	return d
}

// approachControls walks the street that leaves n by edge e to the next junction,
// and returns the control bits along it that belong to n, with the distance to
// that junction (infinite when there is none near enough to matter).
//
// A control within controlReachM of n belongs to n when it faces traffic heading
// for n and n is the nearer junction. One that does not say which way it faces
// belongs to n only when the next junction is out of its reach; otherwise it
// could be either's, and is credited to neither.
func (g *Graph) approachControls(n, e int32, m controlMap) (seen ctlBits, junctionM float64) {
	type found struct {
		bits   ctlBits
		dist   float64
		toward bool
	}
	var near []found
	junctionM = math.Inf(1)
	prev, cur, dist := n, g.edgeTo[e], float64(g.edgeLen[e])
	for dist <= 2*controlReachM {
		bits := m.bits[cur]
		if cur == n || bits&ctlHiddenRoad != 0 || g.streetDegree(cur) >= 3 {
			junctionM = dist
			break
		}
		if bits != 0 && dist <= controlReachM {
			near = append(near, found{bits, dist, m.stopsToward(cur, prev)})
		}
		next := int32(-1)
		for k := g.edgeHead[cur]; k < g.edgeHead[cur+1]; k++ {
			if g.edgeAttr[k]&classMask != classFootFirst && g.edgeTo[k] != prev {
				next = k
			}
		}
		if next < 0 {
			break
		}
		prev, cur, dist = cur, g.edgeTo[next], dist+float64(g.edgeLen[next])
	}
	for _, f := range near {
		beyond := junctionM - f.dist
		if f.bits&(ctlForward|ctlBackward) != 0 {
			if f.toward && f.dist < beyond {
				seen |= f.bits
			}
		} else if beyond > controlReachM {
			seen |= f.bits
		}
	}
	return seen, junctionM
}

// crossingAt describes the crossing at one node.
func (g *Graph) crossingAt(n int32) Crossing {
	c := Crossing{Point: g.coordOf(n)}
	if row, ok := slices.BinarySearch(g.crossings.node, n); ok {
		c.RoadName = g.crossings.names[g.crossings.name[row]]
		c.RoadClass = busyClasses[g.crossings.class[row]]
		c.Control = Control(g.crossings.control[row])
	}
	if g.allowed != nil {
		c.RoadName, c.RoadClass = g.busiestRoadAt(n)
	}
	return c
}

// StrictReport is what a served strict loop tells the runner about itself.
type StrictReport struct {
	// Crossings has one entry per busy-road crossing, in running order. The
	// step through a start on a busy road, which happens on coming home, is
	// last. A junction crossed twice is listed twice.
	Crossings []Crossing
	// RunOnceShare is the share of the loop's length on segments it runs once.
	RunOnceShare float64
	// TurnArounds is how often the runner doubles back on the spot. Coming home
	// by the street the loop left on is not one: the run ends there.
	TurnArounds int
	// Padding is nil for a loop served as the search found it.
	Padding *Padding
}

func (g *Graph) strictReport(path []int32) *StrictReport {
	r := &StrictReport{}
	for _, n := range g.crossingNodes(path) {
		r.Crossings = append(r.Crossings, g.crossingAt(n))
	}
	uses := make(map[uint64]int, len(path))
	for i := 1; i < len(path); i++ {
		uses[edgeKey(path[i-1], path[i])]++
	}
	once, total := 0.0, 0.0
	for i := 1; i < len(path); i++ {
		m := g.pathLengthM(path[i-1 : i+1])
		total += m
		if uses[edgeKey(path[i-1], path[i])] == 1 {
			once += m
		}
		if i+1 < len(path) && path[i-1] == path[i+1] {
			r.TurnArounds++
		}
	}
	if total > 0 {
		r.RunOnceShare = once / total
	}
	return r
}

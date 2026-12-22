package graph

import (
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

// What one node's tags say, as bits. Kept only until the crossing table is
// built.
const (
	ctlSignal         uint8 = 1 << iota // highway=traffic_signals
	ctlCrossingSignal                   // a pedestrian crossing with its own signal
	ctlMarked                           // a pedestrian crossing with markings
	ctlStop                             // highway=stop
	ctlStopAll                          // the stop sign is on every approach
	ctlStopMinor                        // the stop sign is on the minor road only
)

// controlTags reads a node's crossing-control tags. 0 means nothing useful, and
// the caller keeps nothing for such a node.
//
// Crossings are tagged in two schemes. The older crossing=traffic_signals /
// marked / zebra / uncontrolled (which means marked, without a signal) is
// deprecated for crossing:signals= and crossing:markings=. Each newer key
// decides its own question when present, including when its answer is no.
func controlTags(tags osm.Tags) uint8 {
	switch tags.Find("highway") {
	case "traffic_signals":
		switch tags.Find("traffic_signals") {
		case "ramp_meter", "emergency", "blinker":
			return 0 // does not stop ordinary traffic for whoever is crossing
		}
		return ctlSignal
	case "stop":
		switch tags.Find("stop") {
		case "all", "4way":
			return ctlStop | ctlStopAll
		case "minor":
			return ctlStop | ctlStopMinor
		}
		return ctlStop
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
		var out uint8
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
	controls map[int64]uint8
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
		if strictQuietAttr(g.edgeAttr[e]) {
			quiet++
		}
	}
	return quiet >= 2 && g.busyNode(n)
}

// buildCrossings fills the graph's crossing table. idx maps an OSM node id to
// its graph index.
func (g *Graph) buildCrossings(kept []footWay, idx map[int64]int32, notes crossingNotes) {
	rows := 0
	for n := int32(0); n < int32(g.NumNodes()); n++ {
		if g.crossable(n) {
			rows++
		}
	}
	controls := make(map[int32]uint8, len(notes.controls))
	for id, c := range notes.controls {
		if n, ok := idx[id]; ok {
			controls[n] = c
		}
	}
	t := crossingTable{
		node:    make([]int32, 0, rows),
		name:    make([]uint32, rows),
		class:   make([]uint8, rows),
		control: make([]uint8, 0, rows),
		names:   notes.names,
	}
	for n := int32(0); n < int32(g.NumNodes()); n++ {
		if g.crossable(n) {
			t.node = append(t.node, n)
			t.control = append(t.control, uint8(g.controlAt(n, controls)))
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

// controlReachM is how far along an approach a control may sit and still belong
// to the junction. Signals and stop signs are often mapped at the stop line and
// a crosswalk where it is painted, rather than on the shared node.
const controlReachM = 30

// controlAt decides the control at a crossing node.
//
// A signal, a stop sign or a crossing on the node itself counts. At a street
// junction the approaches count too, out to controlReachM and never past the
// next street junction, whose control is its own. A footpath crossing mid-block
// has no approaches: a stop line near it stops traffic somewhere else.
//
// Which approach matters. A signal on any of them signals the junction. A stop
// sign is mapped on the road it stops, so one on the quiet street says nothing
// about the traffic being crossed: "stop" needs an all-way stop, or a sign on
// every busy approach. A crosswalk counts only on the busy road, since one
// across the quiet street is not on the runner's way over.
func (g *Graph) controlAt(n int32, controls map[int32]uint8) Control {
	own := controls[n]
	signal := own&(ctlSignal|ctlCrossingSignal) != 0
	marked := own&ctlMarked != 0
	allStop := own&ctlStop != 0 && own&ctlStopMinor == 0

	if g.streetDegree(n) >= 3 {
		busyArms, stopped := 0, 0
		for e := g.edgeHead[n]; e < g.edgeHead[n+1]; e++ {
			if g.edgeAttr[e]&classMask == classFootFirst {
				continue
			}
			seen := g.approachControls(n, e, controls)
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

// approachControls collects the control bits along the street that leaves n by
// edge e, up to controlReachM or the next street junction.
func (g *Graph) approachControls(n, e int32, controls map[int32]uint8) uint8 {
	var seen uint8
	prev, cur, dist := n, g.edgeTo[e], float64(g.edgeLen[e])
	for dist <= controlReachM && cur != n && g.streetDegree(cur) <= 2 {
		seen |= controls[cur]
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
	return seen
}

// crossingAt describes the crossing at one node.
func (g *Graph) crossingAt(n int32) Crossing {
	c := Crossing{Point: g.coordOf(n)}
	if row, ok := slices.BinarySearch(g.crossings.node, n); ok {
		c.RoadName = g.crossings.names[g.crossings.name[row]]
		c.RoadClass = busyClasses[g.crossings.class[row]]
		c.Control = Control(g.crossings.control[row])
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

package graph

// Synthetic graph constructors. These build deterministic toy foot graphs
// without a PBF — used by the unit tests across packages and handy for a local
// smoke of the HTTP server when no extract is loaded. They're cheap and pure;
// keeping them in the package (rather than a _test.go file) lets the api
// package's tests build a graph without depending on a fixture PBF.

// BuildTestGrid builds a rows×cols lattice spaced spacingM metres apart, every
// node joined to its right and down neighbour — a dense, loop-rich grid.
func BuildTestGrid(rows, cols int, spacingM, originLat, originLng float64) (*Graph, Stats) {
	b := newBuilder()
	dLat := metresToDegLat(spacingM)
	dLng := metresToDegLng(spacingM, originLat)
	id := func(r, c int) int64 { return int64(r*cols + c) }
	for r := 0; r < rows; r++ {
		for c := 0; c < cols; c++ {
			b.addNode(id(r, c), Coord{
				Lat: originLat + float64(r)*dLat,
				Lng: originLng + float64(c)*dLng,
			})
		}
	}
	for r := 0; r < rows; r++ {
		for c := 0; c < cols; c++ {
			if c+1 < cols {
				b.addSegment(id(r, c), id(r, c+1), classResidential)
			}
			if r+1 < rows {
				b.addSegment(id(r, c), id(r+1, c), classResidential)
			}
		}
	}
	g := b.finalize()
	return g, Stats{Nodes: g.NumNodes(), Edges: g.NumEdges(), Ways: rows*(cols-1) + (rows-1)*cols}
}

// BuildTestLine builds a straight chain of n nodes — a loop-POOR graph (the only
// way home is back the way you came).
func BuildTestLine(n int, spacingM, originLat, originLng float64) (*Graph, Stats) {
	b := newBuilder()
	dLng := metresToDegLng(spacingM, originLat)
	for i := 0; i < n; i++ {
		b.addNode(int64(i), Coord{Lat: originLat, Lng: originLng + float64(i)*dLng})
		if i > 0 {
			b.addSegment(int64(i-1), int64(i), classResidential)
		}
	}
	g := b.finalize()
	return g, Stats{Nodes: g.NumNodes(), Edges: g.NumEdges(), Ways: n - 1}
}

// BuildTestSplitGrid builds the same lattice as BuildTestGrid, but every
// segment lying wholly in one half is attributed foot-first and green while the
// other half is arterial — so a preference-weighted search has a measurably
// better half of the map to prefer, and an unweighted one has no reason to
// favour either. preferEast picks which half, so a test can mirror the map and
// watch the chosen loop follow it.
func BuildTestSplitGrid(rows, cols int, spacingM, originLat, originLng float64, preferEast bool) (*Graph, Stats) {
	b := newBuilder()
	dLat := metresToDegLat(spacingM)
	dLng := metresToDegLng(spacingM, originLat)
	id := func(r, c int) int64 { return int64(r*cols + c) }
	attrFor := func(c1, c2 int) uint8 {
		in := c1 >= cols/2 && c2 >= cols/2
		if !preferEast {
			in = c1 <= cols/2 && c2 <= cols/2
		}
		if in {
			return classFootFirst | attrGreen
		}
		return classArterial
	}
	for r := 0; r < rows; r++ {
		for c := 0; c < cols; c++ {
			b.addNode(id(r, c), Coord{
				Lat: originLat + float64(r)*dLat,
				Lng: originLng + float64(c)*dLng,
			})
		}
	}
	for r := 0; r < rows; r++ {
		for c := 0; c < cols; c++ {
			if c+1 < cols {
				b.addSegment(id(r, c), id(r, c+1), attrFor(c, c+1))
			}
			if r+1 < rows {
				b.addSegment(id(r, c), id(r+1, c), attrFor(c, c))
			}
		}
	}
	g := b.finalize()
	return g, Stats{Nodes: g.NumNodes(), Edges: g.NumEdges(), Ways: rows*(cols-1) + (rows-1)*cols}
}

// BuildTestStubGrid builds the BuildTestGrid lattice plus one degree-1 dead end
// hanging north-west off every lattice node, at stubFrac of the lattice spacing
// — the cul-de-sac fixture. Every node therefore has a short quiet spur
// available, which is what lets a loop be augmented wherever it happens to run.
func BuildTestStubGrid(rows, cols int, spacingM, originLat, originLng, stubFrac float64) (*Graph, Stats) {
	b := newBuilder()
	dLat := metresToDegLat(spacingM)
	dLng := metresToDegLng(spacingM, originLat)
	id := func(r, c int) int64 { return int64(r*cols + c) }
	stubID := func(r, c int) int64 { return int64(rows*cols + r*cols + c) }
	for r := 0; r < rows; r++ {
		for c := 0; c < cols; c++ {
			lat := originLat + float64(r)*dLat
			lng := originLng + float64(c)*dLng
			b.addNode(id(r, c), Coord{Lat: lat, Lng: lng})
			b.addNode(stubID(r, c), Coord{Lat: lat + stubFrac*dLat, Lng: lng - stubFrac*dLng})
		}
	}
	for r := 0; r < rows; r++ {
		for c := 0; c < cols; c++ {
			if c+1 < cols {
				b.addSegment(id(r, c), id(r, c+1), classResidential)
			}
			if r+1 < rows {
				b.addSegment(id(r, c), id(r+1, c), classResidential)
			}
			b.addSegment(id(r, c), stubID(r, c), classResidential)
		}
	}
	g := b.finalize()
	return g, Stats{Nodes: g.NumNodes(), Edges: g.NumEdges(), Ways: rows*(cols-1) + (rows-1)*cols + rows*cols}
}

// BuildTestArterialGrid builds the BuildTestGrid lattice with every north-south
// segment of one column made a secondary road called Mill Road, signalled where
// each street crosses it: a busy road down the map with quiet streets over it.
// It goes through assemble, so its crossings carry a name, a class and a control
// the way a PBF's do.
func BuildTestArterialGrid(rows, cols, busyCol int, spacingM, originLat, originLng float64) (*Graph, Stats) {
	id := func(r, c int) int64 { return int64(r*cols + c) }
	coords := make(map[int64]Coord, rows*cols)
	notes := crossingNotes{controls: map[int64]ctlBits{}, names: []string{"", "Mill Road"}}
	var ways []footWay
	for r := 0; r < rows; r++ {
		street := footWay{class: classResidential}
		for c := 0; c < cols; c++ {
			coords[id(r, c)] = Coord{
				Lat: originLat + float64(r)*metresToDegLat(spacingM),
				Lng: originLng + float64(c)*metresToDegLng(spacingM, originLat),
			}
			street.nodes = append(street.nodes, id(r, c))
		}
		ways = append(ways, street)
		notes.controls[id(r, busyCol)] = ctlSignal
	}
	for c := 0; c < cols; c++ {
		w := footWay{class: classResidential}
		if c == busyCol {
			w = footWay{class: classArterial, road: busyClassRank("secondary"), name: 1}
		}
		for r := 0; r < rows; r++ {
			w.nodes = append(w.nodes, id(r, c))
		}
		ways = append(ways, w)
	}
	g := assemble(ways, coords, newGreenGrid(nil), notes)
	return g, Stats{Nodes: g.NumNodes(), Edges: g.NumEdges(), Ways: len(ways)}
}

// BuildTestConnectorTown builds two quiet 800 m blocks, 200 m apart, joined only
// by two tertiary streets: Elm Street along the south and Oak Avenue along the
// north. Main Road, a secondary, runs north to south between the blocks and
// crosses both, with a signal where it meets Elm Street and nothing mapped at
// Oak Avenue. Far Road is a tertiary on its own, joined to nothing. The origin
// is the south-west corner of the west block; nodes are 100 m apart.
func BuildTestConnectorTown(originLat, originLng float64) (*Graph, Stats) {
	coords := map[int64]Coord{}
	ids := map[[2]float64]int64{}
	way := func(class, road uint8, name uint32, pts ...[2]float64) footWay {
		w := footWay{class: class, road: road, name: name}
		for _, p := range pts {
			id, ok := ids[p]
			if !ok {
				id = int64(len(ids))
				ids[p] = id
				coords[id] = Coord{Lat: originLat + metresToDegLat(p[1]), Lng: originLng + metresToDegLng(p[0], originLat)}
			}
			w.nodes = append(w.nodes, id)
		}
		return w
	}
	block := func(x float64) footWay {
		return way(classResidential, 0, 0,
			[2]float64{x, 0}, [2]float64{x + 100, 0}, [2]float64{x + 200, 0}, [2]float64{x + 200, 100}, [2]float64{x + 200, 200},
			[2]float64{x + 100, 200}, [2]float64{x, 200}, [2]float64{x, 100}, [2]float64{x, 0})
	}
	tertiary, secondary := busyClassRank("tertiary"), busyClassRank("secondary")
	ways := []footWay{
		block(0),
		block(400),
		way(classArterial, tertiary, 1, [2]float64{200, 0}, [2]float64{300, 0}, [2]float64{400, 0}),
		way(classArterial, tertiary, 2, [2]float64{200, 200}, [2]float64{300, 200}, [2]float64{400, 200}),
		way(classArterial, secondary, 3, [2]float64{300, -100}, [2]float64{300, 0}, [2]float64{300, 100}, [2]float64{300, 200}, [2]float64{300, 300}),
		way(classArterial, tertiary, 4, [2]float64{1000, 0}, [2]float64{1100, 0}),
	}
	notes := crossingNotes{
		controls: map[int64]ctlBits{ids[[2]float64{300, 0}]: ctlSignal},
		names:    []string{"", "Elm Street", "Oak Avenue", "Main Road", "Far Road"},
	}
	g := assemble(ways, coords, newGreenGrid(nil), notes)
	return g, Stats{Nodes: g.NumNodes(), Edges: g.NumEdges(), Ways: len(ways)}
}

// BuildTestSpurRing builds a square quiet loop of 1200 m, a node every 100 m from
// its south-west corner, with a dead-end street of each given length running
// outward from successive nodes of its south, east and north sides.
func BuildTestSpurRing(originLat, originLng float64, spursM ...float64) (*Graph, Stats) {
	b := newBuilder()
	at := func(id int64, x, y float64) {
		b.addNode(id, Coord{Lat: originLat + metresToDegLat(y), Lng: originLng + metresToDegLng(x, originLat)})
	}
	sides := [4][4]float64{{0, 0, 1, 0}, {300, 0, 0, 1}, {300, 300, -1, 0}, {0, 300, 0, -1}}
	for i := 0; i < 12; i++ {
		s, d := sides[i/3], float64(i%3)*100
		at(int64(i), s[0]+s[2]*d, s[1]+s[3]*d)
	}
	for i := int64(0); i < 12; i++ {
		b.addSegment(i, (i+1)%12, classResidential)
	}
	// One node past each corner, so every spur leaves the ring at a right angle.
	for i, m := range spursM {
		anchor := 1 + i + i/2
		s, d := sides[anchor/3], float64(anchor%3)*100
		at(int64(12+i), s[0]+s[2]*d+s[3]*m, s[1]+s[3]*d-s[2]*m)
		b.addSegment(int64(anchor), int64(12+i), classResidential)
	}
	g := b.finalize()
	return g, Stats{Nodes: g.NumNodes(), Edges: g.NumEdges(), Ways: 1 + len(spursM)}
}

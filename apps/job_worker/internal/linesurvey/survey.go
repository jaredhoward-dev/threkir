// Package linesurvey measures where the runs recorded on a park course sit
// against its drawn line (issue #1588, Slice 1). A course line is traced
// from OpenStreetMap ways, which can sit metres off the ground; the tracks
// runners record on it show where. The survey measures and a person
// decides: nothing here moves a line.
//
// The method is the one apps/web/src/lib/segments/course_line_survey.ts
// states, with the same constants, so the report script's thresholds
// (stretches held for 50 m, five stations) mean the same thing over rows
// written from here. The line is walked in StationM stations. A fix
// projects onto the nearest point of the whole line and lands in the
// station holding that point. Per station each runner's fixes are averaged
// first, then the row is the median and interquartile range over runners,
// so a runner who fixes every second weighs the same as one who fixes
// every five, and a runner who passes a station on every lap still counts
// once.
//
// Where the line passes over its own earlier ground in the same or the
// opposite direction (a lapped course, an out-and-back), the later station
// is folded onto the earlier one and an opposite pass flips the sign: the
// offset is a property of the ground, signed by the drawn direction of the
// station it is folded onto, negative to the left and positive to the
// right.
//
// Two things differ from the TypeScript on purpose. Where the line CROSSES
// its own ground at an angle, a fix near the crossing cannot be told apart
// between the two passes, and its distance to the wrong one is distance
// along the right one; those stations are left out rather than folded.
// And a station is returned only with MinRunners or more distinct runners,
// the floor the table's write function also enforces.
package linesurvey

import (
	"math"
	"sort"
)

const (
	// StationM is how far apart the stations are, and how long the stretch
	// each one stands for.
	StationM = 10.0
	// MaxAccuracyM drops a fix whose reported horizontal accuracy is worse.
	MaxAccuracyM = 15.0
	// MaxOffsetM drops a fix further from the line: a warm-up or a wrong
	// turn, not the course.
	MaxOffsetM = 50.0
	// FoldM is how near a station's midpoint must lie to earlier ground
	// drawn along the same axis to be folded onto it.
	FoldM = 5.0
	// CrossingClearM leaves out a station whose midpoint is this near to
	// another pass of the line drawn across it. A kept fix may sit
	// MaxAccuracyM from its runner, so within that distance of a crossing
	// the nearer pass is not evidence of which pass the runner was on.
	CrossingClearM = MaxAccuracyM
	// MinRunners is the fewest distinct runners a returned station has.
	MinRunners = 5

	earthRadiusM = 6371008.8
	// Two passes within 30 degrees of one axis are the same ground;
	// anything wider is a crossing.
	parallelCos = 0.8660254037844386
)

// Fix is one position of a track. AccuracyM is nil when the recorder
// reported none.
type Fix struct {
	Lat       float64
	Lng       float64
	AccuracyM *float64
}

// Track is one runner's fixes. Runner only tells runners apart; nothing of
// it is returned.
type Track struct {
	Runner string
	Fixes  []Fix
}

// Station is one row of the survey.
type Station struct {
	StationM      int     `json:"station_m"`
	Runners       int     `json:"runners"`
	MedianOffsetM float64 `json:"median_offset_m"`
	IqrM          float64 `json:"iqr_m"`
}

type planeLine struct {
	xs, ys, along []float64
	lat0, lng0    float64
}

type projection struct {
	distM, alongM, offsetM float64
	segment                int
	pastEnd                bool
}

func rad(d float64) float64 { return d * math.Pi / 180 }

func wrapLng(d float64) float64 {
	if d >= 180 {
		return d - 360
	}
	if d < -180 {
		return d + 360
	}
	return d
}

func finite(v float64) bool { return !math.IsNaN(v) && !math.IsInf(v, 0) }

func (pl *planeLine) xy(lat, lng float64) (float64, float64) {
	return rad(wrapLng(lng-pl.lng0)) * earthRadiusM * math.Cos(rad(pl.lat0)),
		rad(lat-pl.lat0) * earthRadiusM
}

// newPlaneLine takes positions as the catalogue stores them, [lng, lat]
// with an optional elevation after.
func newPlaneLine(line [][]float64) *planeLine {
	if len(line) < 2 {
		return nil
	}
	for _, p := range line {
		if len(p) < 2 || !finite(p[0]) || !finite(p[1]) {
			return nil
		}
	}
	n := len(line)
	pl := &planeLine{
		xs: make([]float64, n), ys: make([]float64, n), along: make([]float64, n),
		lat0: line[0][1], lng0: line[0][0],
	}
	for k, p := range line {
		pl.xs[k], pl.ys[k] = pl.xy(p[1], p[0])
		if k > 0 {
			pl.along[k] = pl.along[k-1] + math.Hypot(pl.xs[k]-pl.xs[k-1], pl.ys[k]-pl.ys[k-1])
		}
	}
	if !(pl.along[n-1] > 0) {
		return nil
	}
	return pl
}

// project finds the nearest point of the line to (x, y) over the part of
// the line up to maxAlongM. The first of two equally near segments wins,
// so a fix over repeated ground projects onto the earlier pass.
func (pl *planeLine) project(x, y, maxAlongM float64) (projection, bool) {
	var best projection
	found := false
	for i := 0; i+1 < len(pl.xs) && pl.along[i] < maxAlongM; i++ {
		segLen := pl.along[i+1] - pl.along[i]
		if !(segLen > 0) {
			continue
		}
		dx := pl.xs[i+1] - pl.xs[i]
		dy := pl.ys[i+1] - pl.ys[i]
		rx := x - pl.xs[i]
		ry := y - pl.ys[i]
		raw := (rx*dx + ry*dy) / (segLen * segLen)
		t := math.Min(math.Min(math.Max(raw, 0), 1), (maxAlongM-pl.along[i])/segLen)
		d := math.Hypot(pl.xs[i]+t*dx-x, pl.ys[i]+t*dy-y)
		if found && !(d < best.distM) {
			continue
		}
		offset := d
		if dx*ry-dy*rx > 0 {
			offset = -d
		}
		best = projection{
			distM: d, alongM: pl.along[i] + t*segLen, offsetM: offset, segment: i,
			pastEnd: (i == 0 && raw < 0) || (i == len(pl.xs)-2 && raw > 1),
		}
		found = true
	}
	return best, found
}

func (pl *planeLine) pointAt(alongM float64) (x, y, dx, dy float64) {
	i := 0
	for i+2 < len(pl.xs) && pl.along[i+1] <= alongM {
		i++
	}
	segLen := pl.along[i+1] - pl.along[i]
	t := 0.0
	if segLen > 0 {
		t = math.Min(math.Max((alongM-pl.along[i])/segLen, 0), 1)
	}
	dx = pl.xs[i+1] - pl.xs[i]
	dy = pl.ys[i+1] - pl.ys[i]
	return pl.xs[i] + t*dx, pl.ys[i] + t*dy, dx, dy
}

func (pl *planeLine) segmentCos(i int, dx, dy float64) float64 {
	sx := pl.xs[i+1] - pl.xs[i]
	sy := pl.ys[i+1] - pl.ys[i]
	den := math.Hypot(sx, sy) * math.Hypot(dx, dy)
	if !(den > 0) {
		return 0
	}
	return (dx*sx + dy*sy) / den
}

func distToSegment(x, y, x0, y0, x1, y1 float64) float64 {
	dx := x1 - x0
	dy := y1 - y0
	l2 := dx*dx + dy*dy
	t := 0.0
	if l2 > 0 {
		t = math.Min(math.Max(((x-x0)*dx+(y-y0)*dy)/l2, 0), 1)
	}
	return math.Hypot(x0+t*dx-x, y0+t*dy-y)
}

// crossed reports whether another pass of the line, drawn across the
// direction (dx, dy), comes within CrossingClearM of (x, y). Segments
// within twice that distance along the line are the station's own corner,
// not another pass: a turn of 30 degrees or more keeps its far leg at
// least CrossingClearM away from there on. The same holds for the corners
// of every other pass over this ground (where a lap closes, the end of one
// lap turns onto the start of the next), so "along the line" is measured
// from each pass.
func (pl *planeLine) crossed(x, y, dx, dy, midM float64) bool {
	passes := []float64{midM}
	for i := 0; i+1 < len(pl.xs); i++ {
		segLen := pl.along[i+1] - pl.along[i]
		if !(segLen > 0) || math.Abs(pl.segmentCos(i, dx, dy)) < parallelCos {
			continue
		}
		sx := pl.xs[i+1] - pl.xs[i]
		sy := pl.ys[i+1] - pl.ys[i]
		t := math.Min(math.Max(((x-pl.xs[i])*sx+(y-pl.ys[i])*sy)/(segLen*segLen), 0), 1)
		if math.Hypot(pl.xs[i]+t*sx-x, pl.ys[i]+t*sy-y) <= FoldM {
			passes = append(passes, pl.along[i]+t*segLen)
		}
	}
	for i := 0; i+1 < len(pl.xs); i++ {
		if !(pl.along[i+1] > pl.along[i]) {
			continue
		}
		if math.Abs(pl.segmentCos(i, dx, dy)) >= parallelCos {
			continue
		}
		own := false
		for _, a := range passes {
			if pl.along[i+1] > a-2*CrossingClearM && pl.along[i] < a+2*CrossingClearM {
				own = true
				break
			}
		}
		if own {
			continue
		}
		if distToSegment(x, y, pl.xs[i], pl.ys[i], pl.xs[i+1], pl.ys[i+1]) <= CrossingClearM {
			return true
		}
	}
	return false
}

// foldStations gives, per station, the station it folds onto (itself when
// none), the sign its offsets take there, and whether it is left out
// because another pass crosses it. A station folds when the midpoint of
// its stretch lies within FoldM of the line further back than one station
// and half the fold distance, on a stretch drawn along the same axis.
func (pl *planeLine) foldStations(count int) (to []int, sign []float64, skip []bool) {
	to = make([]int, count)
	sign = make([]float64, count)
	skip = make([]bool, count)
	for k := 0; k < count; k++ {
		to[k] = k
		sign[k] = 1
		midM := float64(k)*StationM + StationM/2
		x, y, dx, dy := pl.pointAt(midM)
		if pl.crossed(x, y, dx, dy, midM) {
			skip[k] = true
			continue
		}
		earlier, ok := pl.project(x, y, midM-StationM-FoldM/2)
		if !ok || earlier.distM > FoldM {
			continue
		}
		c := pl.segmentCos(earlier.segment, dx, dy)
		if math.Abs(c) < parallelCos {
			continue
		}
		root := int(math.Min(math.Floor(earlier.alongM/StationM), float64(count-1)))
		if skip[root] {
			skip[k] = true
			continue
		}
		to[k] = to[root]
		sign[k] = sign[root]
		if c < 0 {
			sign[k] = -sign[root]
		}
	}
	return to, sign, skip
}

func quantile(sorted []float64, q float64) float64 {
	pos := q * float64(len(sorted)-1)
	lo := math.Floor(pos)
	hi := math.Ceil(pos)
	return sorted[int(lo)] + (sorted[int(hi)]-sorted[int(lo)])*(pos-lo)
}

type runnerSum struct {
	sum float64
	n   int
}

// Survey measures one course line over the tracks recorded on it. One
// track per runner: a second track under a runner already seen is ignored.
// It returns the stations of the folded line that MinRunners or more
// distinct runners have a kept fix on, in order along the line.
func Survey(line [][]float64, tracks []Track) []Station {
	pl := newPlaneLine(line)
	if pl == nil {
		return []Station{}
	}
	lengthM := pl.along[len(pl.along)-1]
	count := int(math.Max(1, math.Ceil(lengthM/StationM-1e-6)))
	to, sign, skip := pl.foldStations(count)

	sums := make([]map[int]*runnerSum, count)
	seen := map[string]int{}
	for _, track := range tracks {
		if _, dup := seen[track.Runner]; dup {
			continue
		}
		runner := len(seen)
		seen[track.Runner] = runner
		for _, fix := range track.Fixes {
			if !finite(fix.Lat) || !finite(fix.Lng) {
				continue
			}
			if fix.AccuracyM != nil && !(*fix.AccuracyM <= MaxAccuracyM) {
				continue
			}
			x, y := pl.xy(fix.Lat, fix.Lng)
			hit, ok := pl.project(x, y, math.Inf(1))
			if !ok || hit.pastEnd || hit.distM > MaxOffsetM {
				continue
			}
			k := int(math.Min(math.Floor(hit.alongM/StationM), float64(count-1)))
			if skip[k] {
				continue
			}
			station := to[k]
			if sums[station] == nil {
				sums[station] = map[int]*runnerSum{}
			}
			acc := sums[station][runner]
			if acc == nil {
				acc = &runnerSum{}
				sums[station][runner] = acc
			}
			acc.sum += hit.offsetM * sign[k]
			acc.n++
		}
	}

	rows := []Station{}
	for k := 0; k < count; k++ {
		if to[k] != k || skip[k] || len(sums[k]) < MinRunners {
			continue
		}
		means := make([]float64, 0, len(sums[k]))
		for _, acc := range sums[k] {
			means = append(means, acc.sum/float64(acc.n))
		}
		sort.Float64s(means)
		rows = append(rows, Station{
			StationM:      k * int(StationM),
			Runners:       len(means),
			MedianOffsetM: quantile(means, 0.5),
			IqrM:          quantile(means, 0.75) - quantile(means, 0.25),
		})
	}
	return rows
}

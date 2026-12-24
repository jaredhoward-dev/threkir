package internal

import "math"

// A port of the run page's moving time and split table (web
// apps/web/src/lib/runs/run_stats.ts, Dart run_stats.dart; the run_stats
// row of docs/architecture/parity_pairs.md), so the figures the run_motion
// job stores are the ones the page shows (decisions § 3123).
// run_motion_parity_test.go reads the fixture the web side wrote
// (testdata/run_motion_parity.json) and fails on any difference.

const (
	motionMinSpeedMps   = 0.5
	motionStillWindowS  = 30
	motionStillRadiusM  = motionMinSpeedMps * motionStillWindowS
	motionSplitTailMinM = 50
	metresPerMile       = 1609.344
)

// MotionSplit is one row of the run page's split table: the web's Split,
// with pace in seconds per km whatever the split length.
type MotionSplit struct {
	N          int      `json:"n"`
	DistanceM  int64    `json:"distance_m"`
	PaceSPerKm int64    `json:"pace_s_per_km"`
	ElevationM *float64 `json:"elevation_m"`
}

func motionFinite(v *float64) bool { return v != nil && !math.IsNaN(*v) && !math.IsInf(*v, 0) }

func motionLineLat(p RecordedTrackPoint) float64 {
	if motionFinite(p.SmoothedLat) && motionFinite(p.SmoothedLng) {
		return *p.SmoothedLat
	}
	return motionCoord(p.Lat)
}

func motionLineLng(p RecordedTrackPoint) float64 {
	if motionFinite(p.SmoothedLat) && motionFinite(p.SmoothedLng) {
		return *p.SmoothedLng
	}
	return motionCoord(p.Lng)
}

func motionCoord(v *float64) float64 {
	if v == nil {
		return math.NaN()
	}
	return *v
}

func motionHaversineM(lat1, lng1, lat2, lng2 float64) float64 {
	const r = 6371000.0
	dLat := (lat2 - lat1) * math.Pi / 180
	dLng := (lng2 - lng1) * math.Pi / 180
	sinLat := math.Sin(dLat / 2)
	sinLng := math.Sin(dLng / 2)
	a := sinLat*sinLat + math.Cos(lat1*math.Pi/180)*math.Cos(lat2*math.Pi/180)*sinLng*sinLng
	if a > 1 {
		a = 1
	} else if a < 0 {
		a = 0
	}
	return r * 2 * math.Asin(math.Sqrt(a))
}

// motionMs is the point's time in ms and whether it has one (Date.parse).
func motionMs(p RecordedTrackPoint) (float64, bool) {
	if p.Timestamp == nil {
		return 0, false
	}
	return float64(p.Timestamp.UnixMilli()), true
}

func motionHasRecordedDistances(track []RecordedTrackPoint) bool {
	if len(track) < 2 {
		return false
	}
	prev := 0.0
	for _, p := range track {
		if !motionFinite(p.DistM) || *p.DistM < prev {
			return false
		}
		prev = *p.DistM
	}
	return true
}

// motionCumulativeM is trackCumulativeMetres; totalM <= 0 means none.
func motionCumulativeM(track []RecordedTrackPoint, totalM float64) []float64 {
	n := len(track)
	out := make([]float64, n)
	if n == 0 {
		return out
	}
	if motionHasRecordedDistances(track) {
		last := *track[n-1].DistM
		scale := 1.0
		if totalM > 0 && !math.IsInf(totalM, 0) && last > 0 {
			scale = totalM / last
		}
		for i, p := range track {
			out[i] = *p.DistM * scale
		}
		return out
	}
	for i := 1; i < n; i++ {
		a, b := track[i-1], track[i]
		out[i] = out[i-1] + motionHaversineM(motionLineLat(a), motionLineLng(a), motionLineLat(b), motionLineLng(b))
	}
	return out
}

// motionSplitAxisM is splitAxisTotalMetres: a recorder's distance, nil for
// an import. record_run_motion stores it as axis_distance_m
// (private.run_motion_axis_m is the same rule).
func motionSplitAxisM(source string, distanceM *float64) *float64 {
	if source == "app" || source == "watch" {
		return distanceM
	}
	return nil
}

// motionSplitAxisTotalM is motionSplitAxisM as RealSplits takes it, 0 for none.
func motionSplitAxisTotalM(source string, distanceM *float64) float64 {
	if a := motionSplitAxisM(source, distanceM); a != nil {
		return *a
	}
	return 0
}

// MovingTimeS is movingTimeSeconds, or false when no hop of the track can be
// timed, so a track without timestamps stores null rather than 0.
func MovingTimeS(track []RecordedTrackPoint) (int64, bool) {
	if len(track) < 2 {
		return 0, false
	}
	cum := motionCumulativeM(track, 0)
	movingMs := 0.0
	timed := false
	for i := 1; i < len(track); i++ {
		aMs, okA := motionMs(track[i-1])
		bMs, okB := motionMs(track[i])
		if !okA || !okB {
			continue
		}
		dtMs := bMs - aMs
		if !(dtMs > 0) {
			continue
		}
		timed = true
		if (cum[i]-cum[i-1])/(dtMs/1000) >= motionMinSpeedMps {
			movingMs += dtMs
		}
	}
	if !timed {
		return 0, false
	}
	return int64(motionRound(movingMs / 1000)), true
}

// motionRound is JavaScript's Math.round: halves go up, also below zero.
func motionRound(v float64) float64 { return math.Floor(v + 0.5) }

// motionAltitudes is runAltitudeSeries: the barometer when any on-track point
// carries one, else GPS altitude, never an off-track fix's.
func motionAltitudes(track []RecordedTrackPoint) []*float64 {
	barometric := false
	for _, p := range track {
		if !p.OffTrack && motionFinite(p.BaroElevationM) {
			barometric = true
			break
		}
	}
	out := make([]*float64, len(track))
	for i, p := range track {
		if p.OffTrack {
			continue
		}
		v := p.ElevationM
		if barometric {
			v = p.BaroElevationM
		}
		if motionFinite(v) {
			out[i] = v
		}
	}
	return out
}

func motionElevationReader(altitudes []*float64, cum []float64) func(start, end float64) *float64 {
	var at, alt []float64
	for i, v := range altitudes {
		if v == nil {
			continue
		}
		if i == 0 {
			at = append(at, 0)
		} else {
			at = append(at, cum[i])
		}
		alt = append(alt, *v)
	}
	if len(alt) == 0 {
		return func(float64, float64) *float64 { return nil }
	}
	last := len(at) - 1
	altitudeAt := func(d float64) float64 {
		if d <= at[0] {
			return alt[0]
		}
		if d >= at[last] {
			return alt[last]
		}
		lo, hi := 0, last
		for hi-lo > 1 {
			mid := (lo + hi) >> 1
			if at[mid] <= d {
				lo = mid
			} else {
				hi = mid
			}
		}
		span := at[hi] - at[lo]
		if span > 0 {
			return alt[lo] + ((d-at[lo])/span)*(alt[hi]-alt[lo])
		}
		return alt[hi]
	}
	return func(start, end float64) *float64 {
		if end <= at[0] || start >= at[last] {
			return nil
		}
		v := motionRound(altitudeAt(end) - altitudeAt(start))
		if v == 0 {
			v = 0 // no -0 in the stored JSON
		}
		return &v
	}
}

func motionStoppedFrom(track []RecordedTrackPoint, j int) bool {
	t0, ok := motionMs(track[j])
	if !ok {
		return false
	}
	lat0, lng0 := motionLineLat(track[j]), motionLineLng(track[j])
	for k := j + 1; k < len(track); k++ {
		q := track[k]
		dtS := 0.0
		if t, ok := motionMs(q); ok {
			dtS = (t - t0) / 1000
		}
		reach := math.Max(motionStillRadiusM, motionMinSpeedMps*dtS)
		// A NaN distance (a point with no position) is not >= reach in JS
		// either, so it reads as still.
		if motionHaversineM(lat0, lng0, motionLineLat(q), motionLineLng(q)) >= reach {
			return false
		}
		if dtS >= motionStillWindowS {
			break
		}
	}
	return true
}

func motionLastMovingIndex(track []RecordedTrackPoint, cum []float64) int {
	if !motionHasRecordedDistances(track) {
		last := len(track) - 1
		end := 0
		for j := last - 1; j >= 0; j-- {
			if !motionStoppedFrom(track, j) {
				end = j + 1
				break
			}
		}
		endMs, okE := motionMs(track[end])
		lastMs, okL := motionMs(track[last])
		if okE && okL && lastMs-endMs >= motionStillWindowS*1000 {
			return end
		}
		return last
	}
	for i := len(track) - 1; i > 0; i-- {
		gain := cum[i] - cum[i-1]
		if !(gain > 0) {
			continue
		}
		aMs, okA := motionMs(track[i-1])
		bMs, okB := motionMs(track[i])
		if !okA || !okB || !(bMs-aMs > 0) {
			return i
		}
		if gain/((bMs-aMs)/1000) >= motionMinSpeedMps {
			return i
		}
	}
	return 0
}

// RealSplits is computeRealSplits over splits of tickM metres; totalM is
// motionSplitAxisTotalM's figure (0 for none).
func RealSplits(track []RecordedTrackPoint, tickM, totalM float64) []MotionSplit {
	splits := []MotionSplit{}
	if len(track) < 2 || !(tickM > 0) {
		return splits
	}
	startMs, hasStart := 0.0, false
	for _, p := range track {
		if ms, ok := motionMs(p); ok {
			startMs, hasStart = ms, true
			break
		}
	}
	if !hasStart {
		return splits
	}
	cum := motionCumulativeM(track, totalM)
	elevationOf := motionElevationReader(motionAltitudes(track), cum)
	end := motionLastMovingIndex(track, cum)
	cumDist := 0.0
	startDist, startTime, startTimed := 0.0, startMs, true

	emit := func(endDist, endTimeMs float64, endTimed bool) {
		durationS := 0.0
		if endTimed && startTimed {
			durationS = (endTimeMs - startTime) / 1000
		}
		splitDist := endDist - startDist
		var pace int64
		if durationS > 0 && splitDist > 0 {
			pace = int64(motionRound(durationS / (splitDist / 1000)))
		}
		splits = append(splits, MotionSplit{
			N:          len(splits) + 1,
			PaceSPerKm: pace,
			DistanceM:  int64(motionRound(splitDist)),
			ElevationM: elevationOf(startDist, endDist),
		})
		startDist, startTime, startTimed = endDist, endTimeMs, endTimed
	}

	for i := 1; i <= end; i++ {
		segStart := 0.0
		if i != 1 {
			segStart = cum[i-1]
		}
		cumDist = cum[i]
		segDist := cumDist - segStart
		aMs, okA := motionMs(track[i-1])
		bMs, okB := motionMs(track[i])
		boundary := float64(len(splits)+1) * tickM
		for segDist > 0 && cumDist >= boundary {
			f := (boundary - segStart) / segDist
			cross, crossOK := bMs, okB
			if okA && okB {
				cross, crossOK = aMs+f*(bMs-aMs), true
			}
			emit(boundary, cross, crossOK)
			boundary = float64(len(splits)+1) * tickM
		}
	}

	if len(splits) > 0 || cumDist > 0 {
		endMs, endOK := motionMs(track[end])
		endDist := 0.0
		if end != 0 {
			endDist = cum[end]
		}
		if endDist-startDist > motionSplitTailMinM {
			emit(endDist, endMs, endOK)
		}
	}
	return splits
}

package linesurvey

import (
	"fmt"
	"math"
	"testing"
)

const (
	lat0 = 37.5
	lng0 = -77.3
)

// at is the inverse of the helper's plane: x metres east and y metres
// north of the test origin.
func at(x, y float64) (lat, lng float64) {
	lat = lat0 + y/earthRadiusM*180/math.Pi
	lng = lng0 + x/(earthRadiusM*math.Cos(lat0*math.Pi/180))*180/math.Pi
	return lat, lng
}

func lineOf(vertices ...[2]float64) [][]float64 {
	out := make([][]float64, 0, len(vertices))
	for _, v := range vertices {
		lat, lng := at(v[0], v[1])
		out = append(out, []float64{lng, lat})
	}
	return out
}

func fixAt(x, y float64) Fix {
	lat, lng := at(x, y)
	return Fix{Lat: lat, Lng: lng}
}

// eastward walks a line drawn along y = 0 from x = 0, one fix every 5 m
// from fromX up to toX, rightM to the right of travel (south).
func eastward(fromX, toX, rightM float64) []Fix {
	var out []Fix
	for x := fromX; x < toX; x += 5 {
		out = append(out, fixAt(x, -rightM))
	}
	return out
}

func runner(i int) string { return fmt.Sprintf("runner-%d", i) }

func byStation(rows []Station) map[int]Station {
	out := map[int]Station{}
	for _, r := range rows {
		out[r.StationM] = r
	}
	return out
}

func near(got, want float64) bool { return math.Abs(got-want) < 1e-6 }

var straight200 = lineOf([2]float64{0, 0}, [2]float64{200, 0})

func TestSixRunnersSixMetresRightReadSixMetresRight(t *testing.T) {
	var tracks []Track
	for i := 0; i < 6; i++ {
		tracks = append(tracks, Track{Runner: runner(i), Fixes: eastward(2.5, 200, 6)})
	}
	rows := Survey(straight200, tracks)
	if len(rows) != 20 {
		t.Fatalf("a 200 m line has 20 stations, got %d", len(rows))
	}
	for k, r := range rows {
		if r.StationM != k*10 || r.Runners != 6 || !near(r.MedianOffsetM, 6) || !near(r.IqrM, 0) {
			t.Fatalf("station %d: %+v", k, r)
		}
	}
}

func TestLeftOfTravelIsNegative(t *testing.T) {
	var tracks []Track
	for i := 0; i < 6; i++ {
		tracks = append(tracks, Track{Runner: runner(i), Fixes: eastward(2.5, 200, -6)})
	}
	for _, r := range Survey(straight200, tracks) {
		if !near(r.MedianOffsetM, -6) {
			t.Fatalf("station %d: median %v, want -6", r.StationM, r.MedianOffsetM)
		}
	}
}

// Offsets 2, 4, 6, 8, 10, 12 m: the median is midway between the third and
// fourth (7); the quartiles sit at positions 1.25 and 3.75 of the sorted
// six, 4 + 0.25 * 2 = 4.5 and 8 + 0.75 * 2 = 9.5, so the spread is 5.
func TestMedianAndSpreadAreTakenOverRunners(t *testing.T) {
	var tracks []Track
	for i := 0; i < 6; i++ {
		tracks = append(tracks, Track{Runner: runner(i), Fixes: eastward(2.5, 200, float64(2*(i+1)))})
	}
	rows := Survey(straight200, tracks)
	if len(rows) != 20 {
		t.Fatalf("got %d stations", len(rows))
	}
	for _, r := range rows {
		if !near(r.MedianOffsetM, 7) || !near(r.IqrM, 5) {
			t.Fatalf("station %d: median %v spread %v, want 7 and 5", r.StationM, r.MedianOffsetM, r.IqrM)
		}
	}
}

// One runner fixing every metre at 12 m beside five fixing every 5 m at
// 2 m: each runner is averaged first, so the sorted six are 2, 2, 2, 2, 2,
// 12 and the median stays 2. Pooled by fix it would be 12.
func TestARunnerWithManyFixesWeighsAsOneRunner(t *testing.T) {
	var dense []Fix
	for x := 0.5; x < 200; x++ {
		dense = append(dense, fixAt(x, -12))
	}
	tracks := []Track{{Runner: "dense", Fixes: dense}}
	for i := 0; i < 5; i++ {
		tracks = append(tracks, Track{Runner: runner(i), Fixes: eastward(2.5, 200, 2)})
	}
	for _, r := range Survey(straight200, tracks) {
		if r.Runners != 6 || !near(r.MedianOffsetM, 2) {
			t.Fatalf("station %d: %+v", r.StationM, r)
		}
	}
}

func TestFloorOfFiveDistinctRunners(t *testing.T) {
	var four, five []Track
	for i := 0; i < 5; i++ {
		tr := Track{Runner: runner(i), Fixes: eastward(2.5, 200, 6)}
		five = append(five, tr)
		if i < 4 {
			four = append(four, tr)
		}
	}
	if rows := Survey(straight200, four); len(rows) != 0 {
		t.Fatalf("four runners: want no stations, got %d", len(rows))
	}
	if rows := Survey(straight200, five); len(rows) != 20 || rows[0].Runners != 5 {
		t.Fatalf("five runners: want 20 stations of 5, got %d", len(rows))
	}
	again := append(append([]Track{}, four...), Track{Runner: runner(0), Fixes: eastward(2.5, 200, 6)})
	if rows := Survey(straight200, again); len(rows) != 0 {
		t.Fatalf("a second track of one runner is not a fifth runner, got %d stations", len(rows))
	}
}

// Five runners cover the whole line and a sixth only its first 50 m, with
// one fix every 5 m: stations 0 to 40 hold six runners, the rest five.
func TestSparseTracksCountOnlyWhereTheyHaveAFix(t *testing.T) {
	var tracks []Track
	for i := 0; i < 5; i++ {
		tracks = append(tracks, Track{Runner: runner(i), Fixes: eastward(2.5, 200, 6)})
	}
	tracks = append(tracks, Track{Runner: "short", Fixes: eastward(2.5, 50, 6)})
	rows := Survey(straight200, tracks)
	if len(rows) != 20 {
		t.Fatalf("got %d stations", len(rows))
	}
	for _, r := range rows {
		want := 5
		if r.StationM < 50 {
			want = 6
		}
		if r.Runners != want {
			t.Fatalf("station %d: %d runners, want %d", r.StationM, r.Runners, want)
		}
	}
}

func TestAFarTrackContributesNothing(t *testing.T) {
	var tracks []Track
	for i := 0; i < 5; i++ {
		tracks = append(tracks, Track{Runner: runner(i), Fixes: eastward(2.5, 200, 6)})
	}
	tracks = append(tracks, Track{Runner: "far", Fixes: eastward(2.5, 200, 80)})
	rows := Survey(straight200, tracks)
	if len(rows) != 20 {
		t.Fatalf("got %d stations", len(rows))
	}
	for _, r := range rows {
		if r.Runners != 5 || !near(r.MedianOffsetM, 6) {
			t.Fatalf("station %d: %+v", r.StationM, r)
		}
	}
	if rows := Survey(straight200, tracks[1:]); len(rows) != 0 {
		t.Fatalf("four near runners and a far one: want no stations, got %d", len(rows))
	}
}

func TestPoorAccuracyAndFixesOffTheEndsAreDropped(t *testing.T) {
	poor := 30.0
	limit := 15.0
	var tracks []Track
	for i := 0; i < 4; i++ {
		tracks = append(tracks, Track{Runner: runner(i), Fixes: eastward(2.5, 200, 6)})
	}
	bad := eastward(2.5, 200, 6)
	for i := range bad {
		bad[i].AccuracyM = &poor
	}
	if rows := Survey(straight200, append(tracks, Track{Runner: "poor", Fixes: bad})); len(rows) != 0 {
		t.Fatalf("a 30 m fix is not a fifth runner, got %d stations", len(rows))
	}
	ok := eastward(2.5, 200, 6)
	for i := range ok {
		ok[i].AccuracyM = &limit
	}
	if rows := Survey(straight200, append(tracks, Track{Runner: "limit", Fixes: ok})); len(rows) != 20 {
		t.Fatalf("a fix at the 15 m limit is kept, got %d stations", len(rows))
	}
	pen := []Fix{fixAt(-20, 0), fixAt(-8, 3), fixAt(212, -1)}
	if rows := Survey(straight200, append(tracks, Track{Runner: "pen", Fixes: pen})); len(rows) != 0 {
		t.Fatalf("fixes behind the start and past the finish are not on the course, got %d stations", len(rows))
	}
}

// The line goes out along y = 0 and comes back along y = 2, within the fold
// distance, so the return stations fold onto the outbound ones. Each runner
// goes out 6 m to the right of the outbound line (y = -6) and comes back
// 1 m to the right of the return line (y = 3, north of a line drawn
// westward). On the ground the second pass is on the other side, so folded
// onto the outbound direction it reads -1, and with two fixes a pass in
// every station each runner's mean is (6 + 6 - 1 - 1) / 4 = 2.5. Read
// without the flip it would be 3.5, and unfolded there would be 20 rows.
func TestOutAndBackFoldsOntoOneLineWithTheSignOfTheGround(t *testing.T) {
	line := lineOf([2]float64{0, 0}, [2]float64{100, 0}, [2]float64{100, 2}, [2]float64{0, 2})
	var fixes []Fix
	for x := 2.5; x < 100; x += 5 {
		fixes = append(fixes, fixAt(x, -6))
	}
	for x := 97.5; x > 0; x -= 5 {
		fixes = append(fixes, fixAt(x, 3))
	}
	var tracks []Track
	for i := 0; i < 6; i++ {
		tracks = append(tracks, Track{Runner: runner(i), Fixes: fixes})
	}
	rows := Survey(line, tracks)
	if len(rows) != 10 {
		t.Fatalf("an out-and-back over 100 m of ground has 10 stations, got %d", len(rows))
	}
	for k, r := range rows {
		if r.StationM != k*10 || r.Runners != 6 || !near(r.MedianOffsetM, 2.5) || !near(r.IqrM, 0) {
			t.Fatalf("station %d: %+v", k, r)
		}
	}
}

// Two laps of the same 100 m, drawn twice: the second lap folds onto the
// first in the same direction, so a runner 6 m right on both laps is one
// runner at 6 m, in 10 rows.
func TestLapsFoldOntoTheFirstLap(t *testing.T) {
	line := lineOf(
		[2]float64{0, 0}, [2]float64{100, 0}, [2]float64{100, 40}, [2]float64{0, 40},
		[2]float64{0, 0}, [2]float64{100, 0},
	)
	var tracks []Track
	for i := 0; i < 6; i++ {
		fixes := append(eastward(2.5, 100, 6), eastward(2.5, 100, 6)...)
		tracks = append(tracks, Track{Runner: runner(i), Fixes: fixes})
	}
	rows := byStation(Survey(line, tracks))
	if len(rows) != 10 {
		t.Fatalf("only the first 100 m has fixes, want 10 stations, got %d", len(rows))
	}
	for s := 0; s < 100; s += 10 {
		r, ok := rows[s]
		if !ok || r.Runners != 6 || !near(r.MedianOffsetM, 6) {
			t.Fatalf("station %d: %+v (present %v)", s, r, ok)
		}
	}
}

// The line runs east along y = 0, turns north, west, then south down
// x = 52, crossing its first leg at (52, 0), 248 m along. First-leg
// midpoints at 45, 55 and 65 m are 7, 3 and 13 m from the crossing leg, and
// the last leg's at 235, 245 and 255 m are 13, 3 and 7 m from the first
// leg: those six stations are left out. The ones at 35 m and 265 m are
// 17 m away and stay.
func TestStationsAtACrossingAreLeftOut(t *testing.T) {
	line := lineOf(
		[2]float64{0, 0}, [2]float64{100, 0}, [2]float64{100, 50},
		[2]float64{52, 50}, [2]float64{52, -50},
	)
	fixes := eastward(2.5, 100, 6)
	for y := 47.5; y > -50; y -= 5 {
		fixes = append(fixes, fixAt(46, y))
	}
	var tracks []Track
	for i := 0; i < 6; i++ {
		tracks = append(tracks, Track{Runner: runner(i), Fixes: fixes})
	}
	rows := byStation(Survey(line, tracks))
	for _, s := range []int{40, 50, 60, 230, 240, 250} {
		if r, ok := rows[s]; ok {
			t.Fatalf("station %d sits on the crossing and must be left out: %+v", s, r)
		}
	}
	for _, s := range []int{0, 10, 20, 30, 70, 80, 90, 220, 260, 270} {
		r, ok := rows[s]
		if !ok || r.Runners != 6 || !near(r.MedianOffsetM, 6) {
			t.Fatalf("station %d: %+v (present %v), want 6 runners at 6 m", s, r, ok)
		}
	}
}

// A right-angle corner is not a crossing: the stations either side of it
// are measured.
func TestACornerIsNotACrossing(t *testing.T) {
	line := lineOf([2]float64{0, 0}, [2]float64{100, 0}, [2]float64{100, 100})
	fixes := eastward(2.5, 90, 6)
	var tracks []Track
	for i := 0; i < 6; i++ {
		tracks = append(tracks, Track{Runner: runner(i), Fixes: fixes})
	}
	rows := byStation(Survey(line, tracks))
	for s := 0; s < 90; s += 10 {
		if r, ok := rows[s]; !ok || !near(r.MedianOffsetM, 6) {
			t.Fatalf("station %d: %+v (present %v)", s, r, ok)
		}
	}
}

func TestADegenerateLineHasNoStations(t *testing.T) {
	for _, line := range [][][]float64{
		nil,
		{{lng0, lat0}},
		{{lng0, lat0}, {lng0, lat0}},
		{{lng0, lat0}, {math.NaN(), lat0}},
		{{lng0}, {lng0, lat0}},
	} {
		if rows := Survey(line, nil); rows == nil || len(rows) != 0 {
			t.Fatalf("line %v: want an empty, non-nil result, got %v", line, rows)
		}
	}
}

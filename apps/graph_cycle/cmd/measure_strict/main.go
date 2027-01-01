// measure_strict times the strict quiet search on a real map extract, with the
// via-point search off and on, and prints a table. It is a measuring tool for a
// workstation, not part of the service image.
//
//	go run ./cmd/measure_strict -pbf data/region.osm.pbf
//
// The graph is built once. The starts are drawn from a seed or read from a file
// of "lat,lng" lines, and are never printed unless -print-starts is given.
package main

import (
	"bufio"
	"context"
	"flag"
	"fmt"
	"io"
	"math"
	"os"
	"os/exec"
	"runtime"
	"runtime/debug"
	"slices"
	"strconv"
	"strings"
	"syscall"
	"time"

	"github.com/jaredhoward-dev/threkir/apps/graph_cycle/internal/graph"
)

type config struct {
	pbf, startsFile string
	starts          int
	seed            int64
	minNetworkM     float64
	distancesM      []float64
	tries           []int
	budget          time.Duration
	maxTime         time.Duration
	printStarts     bool
}

func main() {
	var c config
	flag.StringVar(&c.pbf, "pbf", "", "path to the .osm.pbf extract (required)")
	flag.StringVar(&c.startsFile, "starts-file", "", "file of lat,lng lines to start from, in place of random ones")
	flag.IntVar(&c.starts, "starts", 40, "random residential starts to draw")
	flag.Int64Var(&c.seed, "seed", 1, "seed for the random starts")
	minKm := flag.Float64("min-network-km", 25, "pass over random starts with less quiet street than this within reach")
	km := flag.String("km", "10,21.1", "distances to ask for")
	tries := flag.String("tries", "200,1000", "via-point try counts to compare")
	flag.DurationVar(&c.budget, "budget", graph.ViaPointDefaultBudget, "time budget of the via-point search")
	flag.DurationVar(&c.maxTime, "max-time", 4*time.Minute, "stop asking after this long, not counting the graph build")
	flag.BoolVar(&c.printStarts, "print-starts", false, "print the coordinates of the starts")
	flag.Parse()

	c.minNetworkM = *minKm * 1000
	for _, f := range strings.Split(*km, ",") {
		v, err := strconv.ParseFloat(strings.TrimSpace(f), 64)
		if err != nil || !(v > 0 && v <= 100) {
			fail("-km takes distances from 0 to 100, separated by commas")
		}
		c.distancesM = append(c.distancesM, v*1000)
	}
	for _, f := range strings.Split(*tries, ",") {
		v, err := strconv.Atoi(strings.TrimSpace(f))
		if err != nil || v < 1 {
			fail("-tries takes whole numbers above 0, separated by commas")
		}
		c.tries = append(c.tries, v)
	}
	if c.pbf == "" {
		fail("-pbf is required")
	}

	began := time.Now()
	g, stats, err := graph.Build(c.pbf)
	if err != nil {
		fail(err.Error())
	}
	fmt.Printf("graph: %d nodes, %d directed edges, %d ways, built in %.1f s\n", stats.Nodes, stats.Edges, stats.Ways, time.Since(began).Seconds())
	fmt.Printf("memory: %s MB resident as the build ends, %.0f MB peak during it\n", residentMB(), peakMB())
	debug.FreeOSMemory()
	var m runtime.MemStats
	runtime.ReadMemStats(&m)
	fmt.Printf("memory: %s MB resident once the build's garbage is returned, %.0f MB of it live heap\n", residentMB(), float64(m.HeapAlloc)/1e6)

	ctx, cancel := context.WithTimeout(context.Background(), c.maxTime)
	defer cancel()
	var starts []graph.Coord
	if c.startsFile != "" {
		if starts, err = readStarts(c.startsFile); err != nil {
			fail(err.Error())
		}
		fmt.Printf("starts: %d from the file\n", len(starts))
	} else {
		var skipped int
		starts, skipped = g.RandomResidentialStarts(ctx, c.seed, c.starts, c.minNetworkM)
		fmt.Printf("starts: %d drawn from seed %d, %d passed over with under %.0f km of quiet street\n", len(starts), c.seed, skipped, c.minNetworkM/1000)
	}
	if c.printStarts {
		for _, s := range starts {
			fmt.Printf("  %.6f,%.6f\n", s.Lat, s.Lng)
		}
	}
	measure(ctx, g, starts, c, os.Stdout)
	fmt.Printf("memory: %s MB resident after the searches, %.0f MB peak over the whole run\n", residentMB(), peakMB())
}

func fail(msg string) {
	fmt.Fprintln(os.Stderr, "measure_strict: "+msg)
	os.Exit(1)
}

func readStarts(path string) ([]graph.Coord, error) {
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	var out []graph.Coord
	in := bufio.NewScanner(f)
	for n := 1; in.Scan(); n++ {
		line := strings.TrimSpace(in.Text())
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		latS, lngS, _ := strings.Cut(line, ",")
		lat, err1 := strconv.ParseFloat(strings.TrimSpace(latS), 64)
		lng, err2 := strconv.ParseFloat(strings.TrimSpace(lngS), 64)
		if err1 != nil || err2 != nil || !(math.Abs(lat) <= 90 && math.Abs(lng) <= 180) {
			return nil, fmt.Errorf("starts file line %d is not lat,lng", n)
		}
		out = append(out, graph.Coord{Lat: lat, Lng: lng})
	}
	return out, in.Err()
}

// answer is what one search made of one ask.
type answer struct {
	loop   *graph.Loop
	report *graph.StrictReport
	via    *graph.ViaPointStats
	plain  bool // not served strict, and given the plain loop
}

type search struct {
	name string
	run  func(ctx context.Context, at graph.Coord, targetM float64) answer
}

func searches(g *graph.Graph, c config) []search {
	served := func(via graph.ViaPointOptions) func(context.Context, graph.Coord, float64) answer {
		return func(ctx context.Context, at graph.Coord, targetM float64) answer {
			res := g.SearchQuietStrict(ctx, at.Lat, at.Lng, targetM, nil, via)
			if res.Strict == nil {
				return answer{via: res.ViaPoint, plain: res.Best != nil}
			}
			return answer{res.Best, res.Strict, res.ViaPoint, false}
		}
	}
	out := []search{{"far-point (switch off)", served(graph.ViaPointOptions{})}}
	for _, n := range c.tries {
		opts := graph.ViaPointOptions{Tries: n, Budget: c.budget}
		out = append(out,
			search{fmt.Sprintf("via-point alone, %d tries", n), func(ctx context.Context, at graph.Coord, targetM float64) answer {
				best, tries := g.SearchViaPointAlone(ctx, at.Lat, at.Lng, targetM, opts)
				via := &graph.ViaPointStats{Tries: tries, OutOfTime: tries < n, Won: best != nil}
				if best == nil {
					return answer{via: via}
				}
				return answer{best.Loop, best.Report, via, false}
			}},
			search{fmt.Sprintf("both (switch on), %d tries", n), served(opts)})
	}
	return out
}

type tally struct {
	took             []time.Duration
	offPct           []float64
	once             float64
	crossings        int
	near, viaWon     int
	tries, clocked   int
	farRun, plain    int
	farCut, plainCut int
	hasVia           bool
}

func (t *tally) add(a answer, targetM float64, took time.Duration) {
	t.took = append(t.took, took)
	if a.plain {
		t.plain++
	}
	if a.via != nil {
		t.hasVia = true
		t.tries += a.via.Tries
		if a.via.OutOfTime {
			t.clocked++
		}
		if a.via.FarPointRun {
			t.farRun++
		}
		if a.via.FarPointOutOfTime {
			t.farCut++
		}
		if a.via.PlainOutOfTime {
			t.plainCut++
		}
		if a.via.Won {
			t.viaWon++
		}
	}
	if a.loop == nil {
		return
	}
	off := 100 * math.Abs(a.loop.DistanceM-targetM) / targetM
	t.offPct = append(t.offPct, off)
	if off <= 5 {
		t.near++
	}
	t.once += a.report.RunOnceShare
	t.crossings += len(a.report.Crossings)
}

func (t *tally) row(name string, targetM float64) string {
	slices.Sort(t.took)
	slices.Sort(t.offPct)
	asks, served := len(t.took), len(t.offPct)
	if asks == 0 {
		return fmt.Sprintf("| %.1f | %s | 0/0 | | | | | | | | | | | | | | |", targetM/1000, name)
	}
	ms := func(q float64) float64 {
		return float64(t.took[int(math.Ceil(q*float64(asks)))-1].Microseconds()) / 1000
	}
	quality := "| | | "
	if served > 0 {
		quality = fmt.Sprintf("| %.2f | %.3f | %.2f ", t.offPct[served/2], t.once/float64(served), float64(t.crossings)/float64(served))
	}
	via := "| | | | | | |"
	if t.hasVia {
		via = fmt.Sprintf("| %d | %.0f | %d | %d | %d | %d |", t.viaWon, float64(t.tries)/float64(asks), t.clocked, t.farRun, t.farCut, t.plainCut)
	}
	return fmt.Sprintf("| %.1f | %s | %d/%d | %d | %d | %.0f | %.0f | %.0f %s%s", targetM/1000, name, served, asks, t.plain, t.near, ms(0.5), ms(0.95), ms(1), quality, via)
}

// measure puts every start to every search at every distance and prints one row
// for each. It goes start by start, so a run cut short by ctx has still asked
// every search the same questions; the start it was cut in is left out.
func measure(ctx context.Context, g *graph.Graph, starts []graph.Coord, c config, w io.Writer) {
	all := searches(g, c)
	tallies := make([][]tally, len(c.distancesM))
	for i := range tallies {
		tallies[i] = make([]tally, len(all))
	}
	done := 0
	for _, at := range starts {
		type cell struct {
			answer
			took time.Duration
		}
		var cells []cell
		for _, targetM := range c.distancesM {
			for _, s := range all {
				began := time.Now()
				a := s.run(ctx, at, targetM)
				cells = append(cells, cell{a, time.Since(began)})
			}
		}
		if ctx.Err() != nil {
			fmt.Fprintf(w, "stopped by -max-time after %d of %d starts\n", done, len(starts))
			break
		}
		for i, targetM := range c.distancesM {
			for j := range all {
				x := cells[i*len(all)+j]
				tallies[i][j].add(x.answer, targetM, x.took)
			}
		}
		done++
	}
	fmt.Fprintln(w, "| km | search | served | plain loop | within 5% | p50 ms | p95 ms | max ms | median off % | run once | crossings | via-point won | mean tries | out of time | far-point run | far-point cut | plain cut |")
	fmt.Fprintln(w, "|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|")
	for i, targetM := range c.distancesM {
		for j, s := range all {
			fmt.Fprintln(w, tallies[i][j].row(s.name, targetM))
		}
	}
}

// residentMB is this process's resident memory now, by ps, which macOS and
// Linux both have.
func residentMB() string {
	out, err := exec.Command("ps", "-o", "rss=", "-p", strconv.Itoa(os.Getpid())).Output()
	kb, perr := strconv.ParseFloat(strings.TrimSpace(string(out)), 64)
	if err != nil || perr != nil {
		return "unknown"
	}
	return fmt.Sprintf("%.0f", kb*1024/1e6)
}

func peakMB() float64 {
	var u syscall.Rusage
	if syscall.Getrusage(syscall.RUSAGE_SELF, &u) != nil {
		return 0
	}
	peak := float64(u.Maxrss)
	if runtime.GOOS != "darwin" {
		peak *= 1024 // Linux counts it in kilobytes, macOS in bytes
	}
	return peak / 1e6
}

package main

import (
	"context"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
	"time"

	"github.com/jaredhoward-dev/threkir/apps/graph_cycle/internal/graph"
)

func TestMeasurePutsEverySearchToTheSameStarts(t *testing.T) {
	g, _ := graph.BuildTestArterialGrid(40, 40, 20, 120, 40.0, -77.0)
	starts, _ := g.RandomResidentialStarts(context.Background(), 3, 4, 5000)
	again, _ := g.RandomResidentialStarts(context.Background(), 3, 4, 5000)
	if len(starts) != 4 {
		t.Fatalf("drew %d starts, want 4", len(starts))
	}
	for i := range starts {
		if starts[i] != again[i] {
			t.Fatal("the same seed drew different starts")
		}
	}
	var out strings.Builder
	measure(context.Background(), g, starts, config{distancesM: []float64{3000, 5000}, tries: []int{20, 40}, budget: time.Minute}, &out)
	rows := regexp.MustCompile(`(?m)^\| [35]\.0 \| .* \| \d/4 \|`).FindAllString(out.String(), -1)
	if len(rows) != 10 {
		t.Fatalf("got %d rows, want 5 searches at 2 distances with 4 asks each:\n%s", len(rows), out.String())
	}
	if regexp.MustCompile(`\b40\.0\d|-7[67]\.\d`).MatchString(out.String()) {
		t.Fatalf("the output holds a coordinate:\n%s", out.String())
	}
}

func TestMeasureStopsAtItsTimeLimit(t *testing.T) {
	g, _ := graph.BuildTestGrid(20, 20, 120, 40.0, -77.0)
	starts, _ := g.RandomResidentialStarts(context.Background(), 1, 2, 1000)
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	var out strings.Builder
	measure(ctx, g, starts, config{distancesM: []float64{3000}, tries: []int{10}}, &out)
	if !strings.Contains(out.String(), "stopped by -max-time after 0 of 2 starts") {
		t.Fatalf("a run out of time did not say so:\n%s", out.String())
	}
}

func TestReadStarts(t *testing.T) {
	path := filepath.Join(t.TempDir(), "starts.txt")
	write := func(s string) {
		if err := os.WriteFile(path, []byte(s), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	write("# two places\n40.1, -77.2\n\n-37.5,144.9\n")
	got, err := readStarts(path)
	if err != nil || len(got) != 2 || got[0] != (graph.Coord{Lat: 40.1, Lng: -77.2}) {
		t.Fatalf("got %v, %v", got, err)
	}
	write("40.1 -77.2\n")
	if _, err := readStarts(path); err == nil || strings.Contains(err.Error(), "40.1") {
		t.Fatalf("a bad line has to be refused without repeating it, got %v", err)
	}
}

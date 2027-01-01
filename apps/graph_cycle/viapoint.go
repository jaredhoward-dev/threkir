package main

import (
	"fmt"
	"strconv"
	"time"

	"github.com/jaredhoward-dev/threkir/apps/graph_cycle/internal/graph"
)

// Past these a setting is a mistake: the strict search stops everything but the
// plain loop 5 s into a request, and the web route gives up at 8 s.
const (
	viaPointMaxTries  = 10_000
	viaPointMaxBudget = 4 * time.Second
	viaPointMaxSlots  = 32
)

// viaPointFromEnv reads the via-point search's settings. Any value it does
// not recognise leaves the search off and says which one in err, so a typo can
// never switch it on or run it unbounded.
func viaPointFromEnv(getenv func(string) string) (graph.ViaPointOptions, error) {
	const name = "GRAPH_CYCLE_VIA_POINT"
	switch v := getenv(name); v {
	case "", "off":
		return graph.ViaPointOptions{}, nil
	case "on":
	default:
		return graph.ViaPointOptions{}, fmt.Errorf("%s is %q, want on or off", name, v)
	}
	whole := func(name string, def, most int) (int, error) {
		v := getenv(name)
		if v == "" {
			return def, nil
		}
		n, err := strconv.Atoi(v)
		if err != nil || n < 1 || n > most {
			return 0, fmt.Errorf("%s is %q, want a whole number from 1 to %d", name, v, most)
		}
		return n, nil
	}
	tries, err := whole(name+"_TRIES", graph.ViaPointDefaultTries, viaPointMaxTries)
	if err != nil {
		return graph.ViaPointOptions{}, err
	}
	ms, err := whole(name+"_BUDGET_MS", int(graph.ViaPointDefaultBudget.Milliseconds()), int(viaPointMaxBudget.Milliseconds()))
	if err != nil {
		return graph.ViaPointOptions{}, err
	}
	slots, err := whole(name+"_CONCURRENT", graph.ViaPointDefaultSlots, viaPointMaxSlots)
	if err != nil {
		return graph.ViaPointOptions{}, err
	}
	return graph.ViaPointOptions{Tries: tries, Budget: time.Duration(ms) * time.Millisecond, Slots: graph.NewStrictSlots(slots)}, nil
}

package main

import (
	"testing"
	"time"

	"github.com/jaredhoward-dev/threkir/apps/graph_cycle/internal/graph"
)

func TestViaPointFromEnv(t *testing.T) {
	const on, tries, budget = "GRAPH_CYCLE_VIA_POINT", "GRAPH_CYCLE_VIA_POINT_TRIES", "GRAPH_CYCLE_VIA_POINT_BUDGET_MS"
	const slots = "GRAPH_CYCLE_VIA_POINT_CONCURRENT"
	off := graph.ViaPointOptions{}
	defaults := graph.ViaPointOptions{Tries: graph.ViaPointDefaultTries, Budget: graph.ViaPointDefaultBudget}
	cases := []struct {
		env  map[string]string
		want graph.ViaPointOptions
		bad  bool
		once int
	}{
		{nil, off, false, 0},
		{map[string]string{on: "off", tries: "500"}, off, false, 0},
		{map[string]string{tries: "500", budget: "900"}, off, false, 0},
		{map[string]string{on: "on"}, defaults, false, graph.ViaPointDefaultSlots},
		{map[string]string{on: "on", tries: "500", budget: "900"}, graph.ViaPointOptions{Tries: 500, Budget: 900 * time.Millisecond}, false, graph.ViaPointDefaultSlots},
		{map[string]string{on: "on", slots: "5"}, defaults, false, 5},
		{map[string]string{on: "on", slots: "0"}, off, true, 0},
		{map[string]string{on: "on", slots: "33"}, off, true, 0},
		{map[string]string{on: "true"}, off, true, 0},
		{map[string]string{on: "ON"}, off, true, 0},
		{map[string]string{on: "on", tries: "0"}, off, true, 0},
		{map[string]string{on: "on", tries: "many"}, off, true, 0},
		{map[string]string{on: "on", tries: "10001"}, off, true, 0},
		{map[string]string{on: "on", budget: "0"}, off, true, 0},
		{map[string]string{on: "on", budget: "1.5s"}, off, true, 0},
		{map[string]string{on: "on", budget: "4001"}, off, true, 0},
	}
	for _, c := range cases {
		got, err := viaPointFromEnv(func(k string) string { return c.env[k] })
		if cap(got.Slots) != c.once {
			t.Errorf("%v: %d at once, want %d", c.env, cap(got.Slots), c.once)
		}
		got.Slots = nil
		if got != c.want || (err != nil) != c.bad {
			t.Errorf("%v: got %+v, %v; want %+v, an error %v", c.env, got, err, c.want, c.bad)
		}
	}
}

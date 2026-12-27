package dataexport

import (
	"context"
	"errors"
	"testing"
)

// The mark lets a reader tell a whole gym history from one that may be short,
// so it is written only when every workout and every set was read (decisions
// § 3454).
func TestTheManifestSaysTheGymHistoryIsCompleteOnlyWhenItIs(t *testing.T) {
	workout := func(sets interface{}) map[string][]map[string]interface{} {
		return map[string][]map[string]interface{}{
			"gym_workouts.json": {{"id": "w1", "sets": sets}},
		}
	}
	two := []interface{}{map[string]interface{}{"id": "s1"}, map[string]interface{}{"id": "s2"}}
	for _, c := range []struct {
		name   string
		tables TableSource
		want   bool
	}{
		{"every row read", tableSource(workout(two)), true},
		{"a workout with no sets", tableSource(workout([]interface{}{})), true},
		{"no workouts at all", tableSource(nil), true},
		{"another section short", tableSource(workout(two), ExportCompleteness{Incomplete: []string{"food_log"}}), true},
		{"the workouts short", tableSource(workout(two), ExportCompleteness{Incomplete: []string{"gym_workouts"}}), false},
		{"sets that did not come", tableSource(workout(nil)), false},
		{"a workout whose sets fill a page", tableSource(workout(make([]interface{}, embeddedRowCap))), false},
		{"the table walk failed", func(_ context.Context, emit func(string, []map[string]interface{}) error) (ExportCompleteness, error) {
			return ExportCompleteness{}, errors.New("read failed")
		}, false},
	} {
		t.Run(c.name, func(t *testing.T) {
			body, err := buildBackupZip(context.Background(), BuildBackupZipInput{ExtraTables: c.tables, UserID: "u1"}, BackupFetchers{})
			if err != nil {
				t.Fatal(err)
			}
			got, present := manifestOf(t, body)["gym_history_complete"]
			if present != c.want || (present && got != true) {
				t.Errorf("gym_history_complete=%v (present %v); want present %v", got, present, c.want)
			}
		})
	}
}

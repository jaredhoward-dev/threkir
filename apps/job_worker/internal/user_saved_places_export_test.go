package internal

import (
	"testing"

	"github.com/jaredhoward-dev/threkir/apps/job_worker/internal/schema"
)

// user_saved_places holds the subject's one saved place (issue #1586 S7). It
// is owner-only by RLS, so the Art 20 archive carries the subject's own row,
// keyed on user_id, every column.
func TestUserSavedPlacesExportIsTheSubjectsOwnRow(t *testing.T) {
	var found []exportTableSpec
	for _, spec := range exportPersonalDataSpecs("user-A") {
		if spec.table == schema.TableUserSavedPlaces {
			found = append(found, spec)
		}
	}
	if len(found) != 1 {
		t.Fatalf("user_saved_places has %d export specs, want exactly 1", len(found))
	}
	spec := found[0]
	if spec.name != "user_saved_places.json" {
		t.Errorf("entry name %q, want user_saved_places.json", spec.name)
	}
	if spec.filter != "user_id=eq.user-A" {
		t.Errorf("filter %q, want the subject's own row by user_id", spec.filter)
	}
	if spec.sel != "*" {
		t.Errorf("select %q, want every column", spec.sel)
	}
}

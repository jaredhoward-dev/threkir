package dataexport

import (
	"archive/zip"
	"bytes"
	"context"
	"strings"
	"testing"
)

// The account archive is also the "Everything" download (decisions § 3082):
// a page that says what is inside, a list for a spreadsheet, and a GPX file
// for each run another app can import, beside the copy a restore reads.
func TestTheAccountArchiveCarriesAListAGpxFolderAndAStartPage(t *testing.T) {
	url := func(id string) *string { s := "u/" + id + ".json.gz"; return &s }
	be := &fakeBackend{
		runs: []ExportRun{
			{ID: "r1", UserID: "u", StartedAt: "2026-06-01T06:00:00Z", ActivityType: "run", TrackURL: url("r1"),
				Metadata: map[string]interface{}{"title": "Park loop"}},
			{ID: "r2", UserID: "u", StartedAt: "2026-06-02T06:00:00Z", ActivityType: "run", TrackURL: url("r2")},
			{ID: "r3", UserID: "u", StartedAt: "2026-06-03T06:00:00Z", ActivityType: "run"},
		},
		rawTrackBytes: map[string][]byte{
			"u/r1.json.gz": []byte(`[{"lat":51.5,"lng":-0.1,"ts":"2026-06-01T06:00:00Z"},{"lat":51.6,"lng":-0.1,"ts":"2026-06-01T06:10:00Z"}]`),
			// Too short to draw: kept in tracks/, no GPX, nothing missing.
			"u/r2.json.gz": []byte(`[{"lat":51.5,"lng":-0.1}]`),
		},
		prefs: map[string]interface{}{"locale": "de"},
	}
	built, err := BuildArtifact(context.Background(), be, discardLog(), "u", "backup")
	if err != nil {
		t.Fatal(err)
	}
	if !built.Complete {
		t.Error("a track with no GPX is not a missing file")
	}
	body := be.sink.body.Bytes()
	zr, err := zip.NewReader(bytes.NewReader(body), int64(len(body)))
	if err != nil {
		t.Fatal(err)
	}
	if zr.File[0].Name != startHereEntry {
		t.Errorf("the start page comes first, got %q", zr.File[0].Name)
	}
	entries := zipEntries(t, body)
	if !strings.HasPrefix(string(entries[startHereEntry]), "Deine Threkir-Daten") {
		t.Errorf("the start page is in the account's language: %q", entries[startHereEntry][:40])
	}
	lines := strings.Split(strings.TrimSpace(string(entries["runs.csv"])), "\n")
	if len(lines) != 4 || lines[0] != strings.Join(csvColumns, ",") {
		t.Errorf("runs.csv is a header and a row per run, got %d lines: %q", len(lines), lines[0])
	}
	gpx := entries["gpx/2026-06-01-0600-park-loop.gpx"]
	if !strings.Contains(string(gpx), "<name>Park loop</name>") {
		t.Errorf("the mapped run has its GPX file, got %q", gpx)
	}
	for name := range entries {
		if strings.HasPrefix(name, "gpx/") && !strings.Contains(name, "park-loop") {
			t.Errorf("only a drawable track gets a GPX file, found %s", name)
		}
	}
	if _, ok := entries["tracks/r2.json.gz"]; !ok {
		t.Error("the short track is still in the copy a restore reads")
	}
	var m struct {
		Counts map[string]int `json:"counts"`
	}
	entryJSON(t, body, "manifest.json", &m)
	if m.Counts["gpx"] != 1 {
		t.Errorf("the manifest counts the GPX files, got %v", m.Counts)
	}
}

func TestTheStartPageIsInTheRunnersLanguageOrEnglish(t *testing.T) {
	for locale, opening := range map[string]string{
		"":      "Your Threkir data",
		"en-GB": "Your Threkir data",
		"fr":    "Vos données Threkir",
		"pt-BR": "Seus dados do Threkir",
		"pt":    "Os seus dados do Threkir",
		"pt_PT": "Os seus dados do Threkir",
		"ja-JP": "Threkir のデータ",
		"ko":    "Your Threkir data",
	} {
		if got := startHereText(locale); !strings.HasPrefix(got, opening) {
			t.Errorf("%q: got %q", locale, got[:30])
		}
	}
	for locale, text := range startHereTexts {
		if !strings.Contains(text, "runs.csv") || !strings.Contains(text, "gpx/") || !strings.Contains(text, "15") {
			t.Errorf("%s: the page names the list, the GPX folder and Strava's 15 at a time", locale)
		}
	}
}

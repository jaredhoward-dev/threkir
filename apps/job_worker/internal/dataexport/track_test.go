package dataexport

import (
	"archive/zip"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"strings"
	"testing"
)

func TestDecodeTrackBytes_OddValuesCostTheFieldNotTheRun(t *testing.T) {
	pts, err := DecodeTrackBytes([]byte(`[
		{"lat":1,"lng":2,"ele":3.5,"ts":"2026-06-01T06:00:00Z","bpm":150.5},
		{"lat":1.1,"lng":2,"bpm":0},
		{"lat":"1.2","lng":2},
		"nonsense",
		{"lat":1.3,"lng":2,"offTrack":true},
		{"lat":1.4,"lng":2,"ts":17,"ele":"high","smoothedLat":9,"smoothedLng":8}
	]`))
	if err != nil {
		t.Fatal(err)
	}
	if len(pts) != 3 {
		t.Fatalf("want 3 usable points, got %+v", pts)
	}
	if pts[0].Bpm == nil || *pts[0].Bpm != 151 {
		t.Errorf("a fractional heart rate must round, got %v", pts[0].Bpm)
	}
	if pts[1].Bpm != nil {
		t.Error("a heart rate of 0 is a dropped sensor, not a reading")
	}
	if p := pts[2]; p.Lat != 9 || p.Lng != 8 || p.Ts != nil || p.Ele != nil {
		t.Errorf("want the smoothed position and no unreadable fields, got %+v", p)
	}
	if _, err := DecodeTrackBytes([]byte(`{"not":"a list"}`)); err == nil {
		t.Error("a body that is not a track must be an error, or the run is not named as missing")
	}
	if _, err := DecodeTrackBytes([]byte(`null`)); err == nil {
		t.Error("null is not a track")
	}
}

func TestGpxTimes(t *testing.T) {
	track := func(ts ...string) []TrackPoint {
		out := make([]TrackPoint, len(ts))
		for i := range ts {
			out[i] = TrackPoint{Lat: float64(i), Ts: &ts[i]}
		}
		return out
	}
	for _, tc := range []struct {
		name, started, stored, want string
	}{
		{"already UTC", "2026-06-01T06:00:00+00:00", "2026-06-01T06:00:05.000Z", "2026-06-01T06:00:05Z"},
		{"milliseconds kept", "2026-06-01T06:00:00+00:00", "2026-06-01T06:00:05.250Z", "2026-06-01T06:00:05.25Z"},
		{"offset without a colon", "2026-06-01T06:00:00+00:00", "2026-06-01T08:00:05+0200", "2026-06-01T06:00:05Z"},
		{"no zone, local clock two hours ahead", "2026-06-01T06:00:00+00:00", "2026-06-01T08:00:05", "2026-06-01T06:00:05Z"},
		{"no zone, half-hour zone", "2026-06-01T06:00:00+00:00", "2026-06-01 11:30:05", "2026-06-01T06:00:05Z"},
		{"no zone, already UTC", "2026-06-01T06:00:00+00:00", "2026-06-01T06:00:05", "2026-06-01T06:00:05Z"},
		{"no zone, unrelated start", "2026-06-01T06:00:00+00:00", "2026-03-01T06:07:00", "2026-03-01T06:07:00Z"},
		{"unreadable", "2026-06-01T06:00:00+00:00", "yesterday", ""},
	} {
		t.Run(tc.name, func(t *testing.T) {
			got := gpxTime(tc.stored, zoneOffset(track(tc.stored), tc.started))
			if got != tc.want {
				t.Errorf("want %q, got %q", tc.want, got)
			}
		})
	}
}

func TestGpxNames(t *testing.T) {
	n := gpxNames{}
	for _, tc := range []struct{ started, title, kind, want string }{
		{"2026-06-01T06:00:00+00:00", "Morning Run!", "run", "gpx/2026-06-01-0600-morning-run.gpx"},
		{"2026-06-01T06:00:30+00:00", "Morning run", "run", "gpx/2026-06-01-0600-morning-run-2.gpx"},
		{"2026-06-01T06:00:30+00:00", "Morning run 2", "run", "gpx/2026-06-01-0600-morning-run-2-2.gpx"},
		{"2026-06-01T08:00:00+02:00", "../../etc/passwd", "run", "gpx/2026-06-01-0600-etc-passwd.gpx"},
		{"2026-06-01T06:00:00+00:00", "朝ラン", "run", "gpx/2026-06-01-0600-朝ラン.gpx"},
		{"2026-06-01T06:00:00+00:00", "  ", "cycle", "gpx/2026-06-01-0600-ride.gpx"},
		{"", "x", "run", "gpx/undated-x.gpx"},
	} {
		if got := n.next(tc.started, tc.title, tc.kind); got != tc.want {
			t.Errorf("next(%q, %q): want %q, got %q", tc.started, tc.title, tc.want, got)
		}
	}
	if got := fileSlug(strings.Repeat("a", 200)); len(got) != maxSlugRunes {
		t.Errorf("a long title must be cut, got %d", len(got))
	}
}

func TestBuildGpx_NamesTheActivity(t *testing.T) {
	out := BuildGpx(ExportRun{ID: "r", ActivityType: "cycle", StartedAt: "2026-06-01T06:00:00Z"},
		[]TrackPoint{{Lat: 1, Lng: 2}, {Lat: 1, Lng: 3}})
	for _, want := range []string{"<type>cycling</type>\n    <extensions><threkir:run xmlns:threkir=\"https://threkir.com/xmlschemas/run/1\">r</threkir:run></extensions>\n    <trkseg>", "<name>Ride</name>", `creator="Threkir"`} {
		if !strings.Contains(out, want) {
			t.Errorf("GPX missing %q:\n%s", want, out)
		}
	}
}

func entryJSON(t *testing.T, body []byte, name string, into any) {
	t.Helper()
	zr, err := zip.NewReader(bytes.NewReader(body), int64(len(body)))
	if err != nil {
		t.Fatal(err)
	}
	for _, f := range zr.File {
		if f.Name == name {
			rc, err := f.Open()
			if err != nil {
				t.Fatal(err)
			}
			defer rc.Close()
			b, _ := io.ReadAll(rc)
			if err := json.Unmarshal(b, into); err != nil {
				t.Fatal(err)
			}
			return
		}
	}
	t.Fatalf("no %s in the zip", name)
}

type missingManifest struct {
	Complete   bool          `json:"complete"`
	Incomplete []string      `json:"incomplete"`
	Missing    []MissingFile `json:"missing"`
}

func TestAnExportShortOfATrackNamesItAndIsNotComplete(t *testing.T) {
	url := func(id string) *string { s := "u/" + id + ".json.gz"; return &s }
	be := &fakeBackend{
		runs: []ExportRun{
			{ID: "good", UserID: "u", StartedAt: "2026-06-01T06:00:00Z", TrackURL: url("good")},
			{ID: "gone", UserID: "u", StartedAt: "2026-06-02T06:00:00Z", TrackURL: url("gone"),
				Metadata: map[string]interface{}{"title": "Long run"}},
			{ID: "indoor", UserID: "u", StartedAt: "2026-06-03T06:00:00Z"},
		},
		trackByPath:   map[string][]TrackPoint{"u/good.json.gz": {{Lat: 1}, {Lat: 2}}},
		trackErr:      map[string]error{"u/gone.json.gz": errors.New("404")},
		rawTrackBytes: map[string][]byte{"u/good.json.gz": {1}},
		rawTrackErr:   map[string]error{"u/gone.json.gz": errors.New("404")},
	}
	for format, file := range map[string]string{
		"gpx":    "gpx/2026-06-02-0600-long-run.gpx",
		"backup": "tracks/gone.json.gz",
	} {
		t.Run(format, func(t *testing.T) {
			built, err := BuildArtifact(context.Background(), be, discardLog(), "u", format)
			if err != nil {
				t.Fatal(err)
			}
			if built.Complete {
				t.Error("an export without one of its tracks must not say it is complete")
			}
			var m missingManifest
			entryJSON(t, be.sink.body.Bytes(), "manifest.json", &m)
			if m.Complete || len(m.Incomplete) != 1 || m.Incomplete[0] != "tracks" {
				t.Errorf("manifest must name the short section, got %+v", m)
			}
			if len(m.Missing) != 1 || m.Missing[0].File != file || m.Missing[0].RunID != "gone" {
				t.Errorf("manifest must name the missing file, got %+v", m.Missing)
			}
		})
	}
}

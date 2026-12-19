package dataexport

import (
	"bytes"
	"compress/gzip"
	"encoding/json"
	"errors"
	"io"
	"math"
	"strings"
	"time"
)

// storedPoint is one element of a stored track, read without assuming its
// field types. Tracks reach Storage from four clients and every file format
// they import, and one odd value is no reason to lose the run: a heart rate of
// 150.5 used to fail the whole decode, and the run left the export unsaid.
type storedPoint struct {
	Lat         any  `json:"lat"`
	Lng         any  `json:"lng"`
	Ele         any  `json:"ele"`
	Ts          any  `json:"ts"`
	Bpm         any  `json:"bpm"`
	SmoothedLat any  `json:"smoothedLat"`
	SmoothedLng any  `json:"smoothedLng"`
	OffTrack    bool `json:"offTrack"`
}

func number(v any) *float64 {
	f, ok := v.(float64)
	if !ok || math.IsNaN(f) || math.IsInf(f, 0) {
		return nil
	}
	return &f
}

// DecodeTrackBytes reads a stored track, gzipped or plain, as the run's line:
// off-track fixes are left out and a smoothed position is preferred, as the
// matcher does. A point with no usable position is dropped, and a field of the
// wrong type is dropped from its point. Only a body that is not a JSON list is
// an error.
func DecodeTrackBytes(body []byte) ([]TrackPoint, error) {
	if len(body) >= 2 && body[0] == 0x1f && body[1] == 0x8b {
		zr, err := gzip.NewReader(bytes.NewReader(body))
		if err != nil {
			return nil, err
		}
		defer zr.Close()
		if body, err = io.ReadAll(zr); err != nil {
			return nil, err
		}
	}
	var raw []json.RawMessage
	if err := json.Unmarshal(body, &raw); err != nil {
		return nil, err
	}
	if raw == nil {
		return nil, errors.New("track is not a list")
	}
	out := make([]TrackPoint, 0, len(raw))
	for _, r := range raw {
		var p storedPoint
		if err := json.Unmarshal(r, &p); err != nil || p.OffTrack {
			continue
		}
		lat, lng := number(p.Lat), number(p.Lng)
		if lat == nil || lng == nil {
			continue
		}
		if sLat, sLng := number(p.SmoothedLat), number(p.SmoothedLng); sLat != nil && sLng != nil {
			lat, lng = sLat, sLng
		}
		tp := TrackPoint{Lat: *lat, Lng: *lng, Ele: number(p.Ele)}
		if ts, ok := p.Ts.(string); ok && strings.TrimSpace(ts) != "" {
			tp.Ts = &ts
		}
		if bpm := number(p.Bpm); bpm != nil && *bpm >= 1 {
			n := int(math.Round(*bpm))
			tp.Bpm = &n
		}
		out = append(out, tp)
	}
	return out, nil
}

var (
	zonedLayouts    = []string{time.RFC3339Nano, "2006-01-02T15:04:05.999999999Z0700", "2006-01-02 15:04:05.999999999Z07:00"}
	zonelessLayouts = []string{"2006-01-02T15:04:05.999999999", "2006-01-02 15:04:05.999999999"}
)

// parseTrackTime reads a stored timestamp. zoned is false when the text names
// no offset, and the instant is then only right once zoneOffset is applied.
func parseTrackTime(s string) (t time.Time, zoned, ok bool) {
	s = strings.TrimSpace(s)
	for _, l := range zonedLayouts {
		if t, err := time.Parse(l, s); err == nil {
			return t, true, true
		}
	}
	for _, l := range zonelessLayouts {
		if t, err := time.Parse(l, s); err == nil {
			return t, false, true
		}
	}
	return time.Time{}, false, false
}

// zoneOffset is what to add to a track's zoneless times to make them instants.
//
// A file without offsets is in the clock of wherever it was made. The run's
// own start was resolved when the file was imported, so the gap between it and
// the first point, to the nearest quarter hour, is that clock's offset. A gap
// no time zone has is not one, and the times are then read as UTC.
func zoneOffset(track []TrackPoint, startedAt string) time.Duration {
	start, zoned, ok := parseTrackTime(startedAt)
	if !ok || !zoned {
		return 0
	}
	for _, p := range track {
		if p.Ts == nil {
			continue
		}
		t, zoned, ok := parseTrackTime(*p.Ts)
		if !ok {
			continue
		}
		if zoned {
			return 0
		}
		gap := start.Sub(t)
		offset := gap.Round(15 * time.Minute)
		if (gap-offset).Abs() > 5*time.Minute || offset.Abs() > 14*time.Hour {
			return 0
		}
		return offset
	}
	return 0
}

// gpxTime renders a stored timestamp as GPX wants it, in UTC, or "" when it
// cannot be read. The point is still worth having without it.
func gpxTime(s string, offset time.Duration) string {
	t, zoned, ok := parseTrackTime(s)
	if !ok {
		return ""
	}
	if !zoned {
		t = t.Add(offset)
	}
	return t.UTC().Truncate(time.Millisecond).Format(time.RFC3339Nano)
}

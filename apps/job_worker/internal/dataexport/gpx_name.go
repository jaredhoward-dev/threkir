package dataexport

import (
	"fmt"
	"strings"
	"unicode"
)

// gpxActivity is the GPX `<type>` other apps read an activity from. Without
// one, a ride uploaded elsewhere arrives as a run.
func gpxActivity(activityType string) string {
	switch activityType {
	case "run", "stroller":
		return "running"
	case "walk":
		return "walking"
	case "hike":
		return "hiking"
	case "cycle":
		return "cycling"
	default:
		return ""
	}
}

func gpxDefaultTitle(activityType string) string {
	switch activityType {
	case "walk":
		return "Walk"
	case "hike":
		return "Hike"
	case "cycle":
		return "Ride"
	default:
		return "Run"
	}
}

// gpxNames hands out one archive entry name per run:
// `gpx/2026-06-01-0600-morning-run.gpx`, so a folder of them sorts by date and
// can be read. The time is the run's start in UTC. Two runs that would share a
// name get a number.
type gpxNames map[string]bool

func (n gpxNames) next(startedAt, title, activityType string) string {
	stamp := "undated"
	if t, _, ok := parseTrackTime(startedAt); ok {
		stamp = t.UTC().Format("2006-01-02-1504")
	}
	slug := fileSlug(title)
	if slug == "" {
		slug = fileSlug(gpxDefaultTitle(activityType))
	}
	base := stamp + "-" + slug
	name := base
	for i := 2; n[name]; i++ {
		name = fmt.Sprintf("%s-%d", base, i)
	}
	n[name] = true
	return "gpx/" + name + ".gpx"
}

const maxSlugRunes = 40

// fileSlug keeps the letters and digits of any script and joins the rest with
// hyphens, so a title can name a file on every system.
func fileSlug(title string) string {
	var b strings.Builder
	count := 0
	gap := false
	for _, r := range strings.ToLower(title) {
		if !unicode.IsLetter(r) && !unicode.IsDigit(r) && !unicode.IsMark(r) {
			gap = b.Len() > 0
			continue
		}
		if count >= maxSlugRunes {
			break
		}
		if gap {
			b.WriteByte('-')
			gap = false
		}
		b.WriteRune(r)
		count++
	}
	return b.String()
}

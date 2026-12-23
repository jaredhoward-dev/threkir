package internal

import (
	"encoding/json"
	"os"
	"testing"
)

func TestClassifyStravaActivity_SharedFixture(t *testing.T) {
	raw, err := os.ReadFile("../../../fixtures/strava_export_cases.json")
	if err != nil {
		t.Fatal(err)
	}
	var fixture struct {
		Sports []struct {
			Raw          string  `json:"raw"`
			ActivityType *string `json:"activity_type"`
			LeftOut      *string `json:"left_out"`
		} `json:"sports"`
	}
	if err := json.Unmarshal(raw, &fixture); err != nil {
		t.Fatal(err)
	}
	if len(fixture.Sports) < 100 {
		t.Fatalf("only %d names in the fixture", len(fixture.Sports))
	}
	str := func(s *string) string {
		if s == nil {
			return ""
		}
		return *s
	}
	for _, c := range fixture.Sports {
		activityType, leftOut := classifyStravaActivity(c.Raw)
		if activityType != str(c.ActivityType) || leftOut != str(c.LeftOut) {
			t.Errorf("%q: got (%q, %q), want (%q, %q)", c.Raw, activityType, leftOut, str(c.ActivityType), str(c.LeftOut))
		}
	}
}

func TestStravaActivityIndoor_SharedFixture(t *testing.T) {
	raw, err := os.ReadFile("../../../fixtures/strava_export_cases.json")
	if err != nil {
		t.Fatal(err)
	}
	var fixture struct {
		Indoor []struct {
			Sport      string `json:"sport"`
			FileIndoor *bool  `json:"file_indoor"`
			Trainer    *bool  `json:"trainer"`
			Indoor     bool   `json:"indoor"`
		} `json:"indoor"`
	}
	if err := json.Unmarshal(raw, &fixture); err != nil {
		t.Fatal(err)
	}
	if len(fixture.Indoor) < 20 {
		t.Fatalf("only %d indoor cases in the fixture", len(fixture.Indoor))
	}
	for _, c := range fixture.Indoor {
		if got := stravaActivityIndoor(c.Sport, c.FileIndoor, c.Trainer); got != c.Indoor {
			t.Errorf("%+v: got %v", c, got)
		}
	}
}

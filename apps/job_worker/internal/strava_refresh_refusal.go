package internal

import (
	"encoding/json"
	"regexp"
	"strings"
)

// stravaRefreshRefusal is what a refused refresh at Strava's token endpoint
// was about. Strava answers a bad client id or secret with a 4xx too, and that
// says nothing about the runner's grant, so the status alone must never end a
// link (decisions § 3357). Twin of the Edge Functions'
// _shared/strava_refresh_refusal.ts, held to it by
// fixtures/strava_refresh_refusals.json.
type stravaRefreshRefusal struct {
	// GrantRefused: the answer names the refresh token, and not our application.
	GrantRefused bool
	// Names is what the answer names, for the log. Identifiers only, never a value.
	Names string
}

var stravaErrorIdentifier = regexp.MustCompile(`^\w{1,40}$`)

func readStravaRefreshRefusal(err *HTTPError) stravaRefreshRefusal {
	identifier := func(raw json.RawMessage) string {
		var s string
		if json.Unmarshal(raw, &s) != nil || !stravaErrorIdentifier.MatchString(s) {
			return ""
		}
		return s
	}
	var body struct {
		Error  json.RawMessage `json:"error"`
		Errors json.RawMessage `json:"errors"`
	}
	_ = json.Unmarshal([]byte(err.Body), &body)
	var entries []json.RawMessage
	_ = json.Unmarshal(body.Errors, &entries)

	oauthError := identifier(body.Error)
	var names []string
	if oauthError != "" {
		names = append(names, oauthError)
	}
	application, refreshToken := false, oauthError == "invalid_grant"
	for _, entry := range entries {
		var e struct {
			Resource json.RawMessage `json:"resource"`
			Field    json.RawMessage `json:"field"`
		}
		if json.Unmarshal(entry, &e) != nil {
			continue
		}
		resource, field := identifier(e.Resource), identifier(e.Field)
		application = application || resource == "Application"
		refreshToken = refreshToken || resource == "RefreshToken"
		if name := strings.Trim(resource+"."+field, "."); name != "" {
			names = append(names, name)
		}
	}
	if len(names) == 0 {
		names = []string{"nothing"}
	}
	refusal := err.StatusCode >= 400 && err.StatusCode < 500 && !isRetryableUpstreamStatus(err.StatusCode)
	return stravaRefreshRefusal{
		GrantRefused: refusal && refreshToken && !application,
		Names:        strings.Join(names[:min(len(names), 4)], " "),
	}
}

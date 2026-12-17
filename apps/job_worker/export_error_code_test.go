package main

import (
	"context"
	"errors"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/jaredhoward-dev/threkir/apps/job_worker/internal"
)

// The reason has to survive three wraps (the upload, the archive writer, the
// leaf package) to reach the runner as more than "upload failed".
func TestBuildExportArtifact_AnArchiveOverTheLimitSaysSo(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/storage/v1/upload/resumable" {
			w.WriteHeader(http.StatusRequestEntityTooLarge)
			return
		}
		w.Header().Set("Content-Range", "*/0")
		_, _ = w.Write([]byte("[]"))
	}))
	defer srv.Close()
	client := internal.NewSupabaseClient(srv.URL, "test-key")
	b := &dataexportBuilder{backend: &dataexportBackend{client: client}, log: slog.New(slog.DiscardHandler)}
	for _, format := range []string{"csv", "gpx", "backup"} {
		_, err := b.BuildExportArtifact(context.Background(), "user-A", format)
		var be *internal.ExportBuildError
		if !errors.As(err, &be) || be.Code != "too_large" {
			t.Errorf("%s: want code too_large, got %v", format, err)
		}
	}
}

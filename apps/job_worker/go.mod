module github.com/jaredhoward-dev/threkir/apps/job_worker

// Patch-level floor, not a bare `go 1.27`: the stdlib CVEs Trivy raised
// against 1.27.1 (CVE-2026-78667, -78669, -97031 and ten more) are fixed in
// 1.27.2, CVE-2026-111943 (crypto/x509) in 1.27.3, and CVE-2026-97054
// (net/http MaxBytesReader header race, a server panic) in 1.27.4, and the
// net/http, mime/multipart and encoding/json CVE-2026-97044 to -97053 set in
// 1.27.5. CI resolves its toolchain from this line. Each module's Dockerfile
// builder must name this exact version — check_toolchain_pins.mjs fails the PR
// otherwise, so the shipped binary and the tested one agree.
go 1.27.5

require (
	github.com/alicebob/miniredis/v2 v2.41.0
	github.com/coder/websocket v1.8.15
	github.com/golang-jwt/jwt/v5 v5.3.1
	github.com/redis/go-redis/v9 v9.24.1
	golang.org/x/image v0.48.0
)

require (
	github.com/cespare/xxhash/v2 v2.3.0 // indirect
	github.com/yuin/gopher-lua v1.1.1 // indirect
	go.uber.org/atomic v1.12.0 // indirect
	golang.org/x/sys v0.50.0 // indirect
)

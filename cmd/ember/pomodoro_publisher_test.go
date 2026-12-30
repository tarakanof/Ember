package main

import (
	"context"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"testing"
)

func newPublisherAgainst(t *testing.T, h http.HandlerFunc) Publisher {
	t.Helper()
	srv := httptest.NewServer(dropRootProbe(h))
	t.Cleanup(srv.Close)
	cfg := defaultConfig()
	cfg.AWTRIX.HTTPBaseURL = srv.URL
	cfg.applyDefaults()
	return clockPublisher{NewApp(cfg, nil, slog.New(slog.NewTextHandler(io.Discard, nil))).clock}
}

func TestPublisherListAppsParsesNGArray(t *testing.T) {
	pub := newPublisherAgainst(t, func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/api/v1/apps" {
			t.Errorf("path = %q, want /api/v1/apps", r.URL.Path)
		}
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`[{"name":"Time","origin":"builtin"},{"name":"ember-usage-x","origin":"pushed"}]`))
	})
	names, err := pub.ListApps(context.Background())
	if err != nil {
		t.Fatalf("ListApps: %v", err)
	}
	if len(names) != 2 || names[0] != "Time" || names[1] != "ember-usage-x" {
		t.Fatalf("names = %v", names)
	}
}

func TestPublisherPlayRTTTLPostsJSONAudioPlay(t *testing.T) {
	var gotPath, gotCT string
	var gotBody map[string]any
	pub := newPublisherAgainst(t, func(w http.ResponseWriter, r *http.Request) {
		gotPath = r.URL.Path
		gotCT = r.Header.Get("Content-Type")
		_ = json.NewDecoder(r.Body).Decode(&gotBody)
		w.WriteHeader(http.StatusOK)
	})
	if err := pub.PlayRTTTL(context.Background(), "beep:d=16,o=6,b=140:c"); err != nil {
		t.Fatalf("PlayRTTTL: %v", err)
	}
	if gotPath != "/api/v1/audio/play" || gotCT != "application/json" {
		t.Fatalf("got %s (%s), want /api/v1/audio/play (application/json)", gotPath, gotCT)
	}
	if gotBody["rtttl"] != "beep:d=16,o=6,b=140:c" {
		t.Fatalf("body = %v", gotBody)
	}
}

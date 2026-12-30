package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/tarakanof/ember/internal/render"
)

func weatherPreviewServer(t *testing.T) (*App, *httptest.Server) {
	t.Helper()
	app := NewApp(defaultConfig(), &recordingPublisher{}, testLogger())
	mux := http.NewServeMux()
	mux.HandleFunc("GET /v1/weather/preview", app.handleWeatherPreview)
	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	return app, srv
}

func decodeWeatherPreview(t *testing.T, url string) render.Preview {
	t.Helper()
	resp, err := http.Get(url)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("status = %d, want 200", resp.StatusCode)
	}
	var p render.Preview
	if err := json.NewDecoder(resp.Body).Decode(&p); err != nil {
		t.Fatal(err)
	}
	return p
}

func TestWeatherPreview_SampleFallbackAndFlags(t *testing.T) {
	_, srv := weatherPreviewServer(t)

	p := decodeWeatherPreview(t, srv.URL+"/v1/weather/preview")
	if len(p.Frames) != 3 || p.Frames[0].Card != "weather" || p.Frames[1].Card != "forecast" || p.Frames[2].Card != "air" {
		t.Fatalf("default frames = %+v, want [weather forecast air]", p.Frames)
	}
	if len(p.Frames[0].Pixels) != 256 {
		t.Errorf("pixels len = %d, want 256", len(p.Frames[0].Pixels))
	}
	if len(p.Frames[2].Pixels) != 256 {
		t.Errorf("air pixels len = %d, want 256", len(p.Frames[2].Pixels))
	}

	p = decodeWeatherPreview(t, srv.URL+"/v1/weather/preview?forecast_tile=false")
	if len(p.Frames) != 2 || p.Frames[0].Card != "weather" || p.Frames[1].Card != "air" {
		t.Fatalf("forecast off: frames = %+v, want [weather air]", p.Frames)
	}
	p = decodeWeatherPreview(t, srv.URL+"/v1/weather/preview?air_tile=false")
	if len(p.Frames) != 2 || p.Frames[1].Card != "forecast" {
		t.Fatalf("air off: frames = %+v, want [weather forecast]", p.Frames)
	}
	p = decodeWeatherPreview(t, srv.URL+"/v1/weather/preview?rotate_in_apps=false&forecast_tile=false&air_tile=false")
	if len(p.Frames) != 0 {
		t.Fatalf("all off: %d frames, want 0", len(p.Frames))
	}
}

func slicesEqualStr(a, b []string) bool {
	if len(a) != len(b) {
		return false
	}
	for i := range a {
		if a[i] != b[i] {
			return false
		}
	}
	return true
}

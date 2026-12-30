package main

import (
	"fmt"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func BenchmarkUnchangedMarkers(b *testing.B) {
	dir := b.TempDir()
	for i := range 32 {
		if err := os.WriteFile(filepath.Join(dir, fmt.Sprintf("%d.json", i)), []byte(`{"tool":"claude","state":"done","message":"complete"}`), 0600); err != nil {
			b.Fatal(err)
		}
	}
	w := newAgentsWatcher(dir, b.TempDir())
	w.scan()
	b.ReportAllocs()
	b.ResetTimer()
	for b.Loop() {
		_, d := w.scan()
		if len(d) != 32 {
			b.Fatal(len(d))
		}
	}
}

func BenchmarkDoneHeartbeat(b *testing.B) {
	dir := b.TempDir()
	p, l := markerPath(dir, "a"), lockPath(dir, "a")
	if err := os.WriteFile(p, []byte(`{"tool":"claude","state":"done","message":"complete"}`), 0600); err != nil {
		b.Fatal(err)
	}
	b.ReportAllocs()
	for b.Loop() {
		processOneMarker(b.Context(), Config{}, nil, p, l, time.Time{})
	}
}

func TestMarkerScanRefreshesAtomicReplacementWithSameTimestamp(t *testing.T) {
	dir := t.TempDir()
	w := newAgentsWatcher(dir, t.TempDir())
	path := markerPath(dir, "a")
	at := time.Now().Add(-time.Minute)
	for _, state := range []string{"running", "waiting"} {
		if err := writeMarker(path, []byte(fmt.Sprintf(`{"tool":"claude","state":%q}`, state))); err != nil {
			t.Fatal(err)
		}
		if err := os.Chtimes(path, at, at); err != nil {
			t.Fatal(err)
		}
		for range 2 {
			active, _ := w.scan()
			if len(active) != 1 || active[0].m.State != state {
				t.Fatalf("expected %s", state)
			}
		}
	}
	if err := os.Remove(path); err != nil {
		t.Fatal(err)
	}
	if active, dormant := w.scan(); len(active)+len(dormant) != 0 || len(w.markers) != 0 {
		t.Fatal("deleted marker retained")
	}
}

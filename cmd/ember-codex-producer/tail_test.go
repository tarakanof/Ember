package main

import (
	"bytes"
	"errors"
	"io"
	"os"
	"path/filepath"
	"reflect"
	"runtime"
	"slices"
	"strings"
	"testing"
	"testing/iotest"

	"github.com/tarakanof/ember/internal/producer"
)

func readNewLines(path string, offset int64) ([]string, int64, error) {
	var lines []string
	next, err := eachNewLine(path, offset, func(ln []byte) { lines = append(lines, string(ln)) })
	return lines, next, err
}

func TestFoldLinesMatchesSplitAcrossBufferEdges(t *testing.T) {
	var want []string
	for _, n := range []int{0, 1, lineBufferSize - 2, lineBufferSize - 1, lineBufferSize, lineBufferSize + 1, 3, 3*lineBufferSize + 7, 0, 5} {
		want = append(want, strings.Repeat(string(rune('a'+len(want))), n))
	}
	body := strings.Join(want, "\n") + "\n"
	var got []string
	off, err := foldLines(strings.NewReader(body+strings.Repeat("p", lineBufferSize+9)), 100, func(ln []byte) { got = append(got, string(ln)) })
	if err != nil || off != int64(100+len(body)) {
		t.Fatalf("offset = %d, err = %v, want %d: a partial last line must stay unread", off, err, 100+len(body))
	}
	if !slices.Equal(got, want) {
		t.Fatalf("%d lines differ from the %d written", len(got), len(want))
	}
}

func TestStreamedRolloutFoldsLikeWholeLines(t *testing.T) {
	for _, name := range []string{"rollout-paginated-0.160.jsonl", "rollout-tui-0.163.jsonl"} {
		raw, err := os.ReadFile(filepath.Join("testdata", name))
		if err != nil {
			t.Fatal(err)
		}
		big := `{"timestamp":"2026-10-01T00:00:00Z","type":"response_item","payload":{"text":"` + strings.Repeat("z", 3*lineBufferSize) + `"}}` + "\n"
		body := append([]byte(big), raw...)
		body = append(body, big...)
		path := filepath.Join(t.TempDir(), name)
		if err := os.WriteFile(path, body, 0o600); err != nil {
			t.Fatal(err)
		}
		var want, got derived
		for _, ln := range bytes.Split(bytes.TrimSuffix(body, []byte("\n")), []byte("\n")) {
			want.foldEvent(bytes.Clone(ln), true, true, true)
		}
		if _, err := eachNewLine(path, 0, func(ln []byte) {
			got.foldEvent(ln, true, true, true)
			clear(ln)
		}); err != nil {
			t.Fatal(err)
		}
		if want.state == "" || !reflect.DeepEqual(got, want) {
			t.Fatalf("%s: streamed state = %+v, want %+v", name, got, want)
		}
	}
}

func TestFoldLinesKeepsProgressOnAReadError(t *testing.T) {
	boom := errors.New("boom")
	n := 0
	off, err := foldLines(io.MultiReader(strings.NewReader("one\ntwo\npar"), iotest.ErrReader(boom)), 0, func([]byte) { n++ })
	if !errors.Is(err, boom) || n != 2 || off != 8 {
		t.Fatalf("lines = %d, offset = %d, err = %v; want 2, 8, boom so no line folds twice", n, off, err)
	}
}

func TestEachNewLineMemoryFollowsTheLongestLine(t *testing.T) {
	const size, longest = 50 << 20, 1 << 20
	path := filepath.Join(t.TempDir(), "r.jsonl")
	chunk := append(bytes.Repeat(append(bytes.Repeat([]byte("x"), 1023), '\n'), 1024), append(bytes.Repeat([]byte("y"), longest-1), '\n')...)
	if err := os.WriteFile(path, bytes.Repeat(chunk, size/len(chunk)), 0o600); err != nil {
		t.Fatal(err)
	}
	var before, after runtime.MemStats
	runtime.ReadMemStats(&before)
	lines := 0
	off, err := eachNewLine(path, 0, func([]byte) { lines++ })
	runtime.ReadMemStats(&after)
	if err != nil || off != size || lines != 25*1025 {
		t.Fatalf("offset = %d, lines = %d, err = %v", off, lines, err)
	}
	if got := after.TotalAlloc - before.TotalAlloc; got > longest+5<<20 {
		t.Fatalf("reading %d MB allocated %d KB", size>>20, got>>10)
	}
}

func TestReadNewLines_AdvancesAndSkipsPartial(t *testing.T) {
	path := filepath.Join(t.TempDir(), "r.jsonl")
	if err := os.WriteFile(path, []byte("line1\nline2\npartial"), 0o600); err != nil {
		t.Fatal(err)
	}
	lines, off, err := readNewLines(path, 0)
	if err != nil {
		t.Fatal(err)
	}
	if len(lines) != 2 || lines[0] != "line1" || lines[1] != "line2" {
		t.Fatalf("lines = %v", lines)
	}
	if off != 12 {
		t.Fatalf("offset = %d, want 12", off)
	}
	f, _ := os.OpenFile(path, os.O_APPEND|os.O_WRONLY, 0o600)
	f.WriteString("-rest\n")
	f.Close()
	lines, off2, err := readNewLines(path, off)
	if err != nil {
		t.Fatal(err)
	}
	if len(lines) != 1 || lines[0] != "partial-rest" {
		t.Fatalf("second read lines = %v", lines)
	}
	if off2 != 25 {
		t.Fatalf("offset2 = %d, want 25", off2)
	}
}

func TestReadNewLines_NoNewBytes(t *testing.T) {
	path := filepath.Join(t.TempDir(), "r.jsonl")
	if err := os.WriteFile(path, []byte("a\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	lines, off, err := readNewLines(path, 2)
	if err != nil {
		t.Fatal(err)
	}
	if len(lines) != 0 || off != 2 {
		t.Fatalf("lines=%v off=%d, want empty/2", lines, off)
	}
}

func TestBuildStatusRequest(t *testing.T) {
	pct, rw := 50, 42
	cfg := Config{Common: producer.Common{Source: "mbp", SourceColor: "#aa66ff"}}
	req := buildStatusRequest(cfg, "u-1", derived{state: "running", message: "hi", contextPct: &pct, rateWindowPct: &rw})
	if req.Source != "mbp" || req.Tool != "codex" || req.Session != "u-1" || req.State != "running" || req.Message != "hi" {
		t.Fatalf("req = %+v", req)
	}
	if req.ContextPct == nil || *req.ContextPct != 50 || req.RateWindowPct == nil || *req.RateWindowPct != 42 {
		t.Fatalf("metrics = %+v", req)
	}
	if req.SourceColor == nil || *req.SourceColor != "#aa66ff" {
		t.Fatalf("source color = %v", req.SourceColor)
	}
}

func TestBuildStatusRequest_NoColorWhenEmpty(t *testing.T) {
	req := buildStatusRequest(Config{Common: producer.Common{Source: "mbp"}}, "u-1", derived{state: "done"})
	if req.SourceColor != nil {
		t.Errorf("SourceColor should be nil when cfg empty, got %v", *req.SourceColor)
	}
}

func TestBuildStatusRequest_SetsContextNumber(t *testing.T) {
	on := buildStatusRequest(Config{Common: producer.Common{Source: "mbp"}, Gauges: producer.Gauges{ContextNumberEnabled: true}}, "u1", derived{state: "running"})
	if !on.ContextNumber {
		t.Error("ContextNumber should be true when enabled")
	}
	off := buildStatusRequest(Config{Common: producer.Common{Source: "mbp"}}, "u1", derived{state: "running"})
	if off.ContextNumber {
		t.Error("ContextNumber should be false by default")
	}
}

func TestBuildStatusRequest_SetsReset(t *testing.T) {
	on := buildStatusRequest(Config{Common: producer.Common{Source: "mbp"}, Gauges: producer.Gauges{RateResetEnabled: true}}, "u1", derived{state: "running", rateResetAt: 1778614633})
	if !on.RateReset || on.RateResetAt != 1778614633 {
		t.Errorf("reset fields not stamped: %+v", on)
	}
	off := buildStatusRequest(Config{Common: producer.Common{Source: "mbp"}}, "u1", derived{state: "running", rateResetAt: 1778614633})
	if off.RateReset {
		t.Error("RateReset should be false by default")
	}
}

func TestBuildStatusRequest_SetsRateBottomBar(t *testing.T) {
	on := buildStatusRequest(Config{Common: producer.Common{Source: "mbp"}, Gauges: producer.Gauges{RateBottomBarEnabled: true}}, "u1", derived{state: "running"})
	if !on.RateBottomBar {
		t.Error("RateBottomBar should be true when enabled")
	}
	off := buildStatusRequest(Config{Common: producer.Common{Source: "mbp"}}, "u1", derived{state: "running"})
	if off.RateBottomBar {
		t.Error("RateBottomBar should be false by default")
	}
}

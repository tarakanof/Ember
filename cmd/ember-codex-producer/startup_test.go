package main

import (
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
	"time"
)

func BenchmarkStartup125MiB(b *testing.B) {
	dir := b.TempDir()
	path := filepath.Join(dir, "rollout-startup.jsonl")
	f, err := os.Create(path)
	if err != nil {
		b.Fatal(err)
	}
	line := `{"timestamp":"2026-10-22T13:22:15.944Z","ordinal":2,"type":"response_item","payload":{"type":"function_call_output","output":"` + strings.Repeat("x", 63870) + "\"}}\n"
	if _, err = f.WriteString(metaCLI + "\n" + evStarted + "\n"); err != nil {
		b.Fatal(err)
	}
	for range 2048 {
		if _, err = f.WriteString(line); err != nil {
			b.Fatal(err)
		}
	}
	if _, err = f.WriteString(evDone + "\n"); err != nil {
		b.Fatal(err)
	}
	if err = f.Close(); err != nil {
		b.Fatal(err)
	}
	now := time.Now()
	for _, mode := range []string{"first", "restart"} {
		b.Run(mode, func(b *testing.B) {
			if mode == "restart" {
				w := newTestWatcher(dir, now)
				w.tick()
				shutdown(w)
			}
			b.ReportAllocs()
			b.ResetTimer()
			for i := 0; i < b.N; i++ {
				w := newTestWatcher(dir, now)
				posts, _, _ := w.tick()
				if len(posts) != 1 || posts[0].State != "done" {
					b.Fatal(posts)
				}
			}
		})
	}
}

func TestLargeResponsesMatchFullDecode(t *testing.T) {
	at := time.Date(2026, 10, 22, 13, 22, 15, 0, time.UTC)
	padding := strings.Repeat("z", 10000)
	output := `{"type":"function_call_output","call_id":"test","output":"` + padding + `"}`
	prompt := `{"type":"message","role":"user","content":[{"type":"input_text","text":"` + padding + `"}]}`
	wrap := func(ts time.Time, ordinal string, payload string) string {
		return `{"timestamp":"` + ts.Format(time.RFC3339Nano) + `",` + ordinal + `"type":"response_item","payload":` + payload + `}`
	}
	lines := []string{
		metaCLI, evStarted,
		wrap(at, "", output),
		wrap(at.Add(time.Minute), `"ordinal":245,`, output),
		wrap(at.Add(time.Hour), "", prompt),
		`{"type":"response_item","timestamp":"2026-10-22T14:25:00Z","payload":` + prompt + `}`,
		`{"timestamp":"2026-10-22T14:26:00Z","type":"event_msg","payload":{"type":"agent_message","message":"` + padding + `"}}`,
		rateLine(at.Add(2*time.Hour), 45, at.Add(4*time.Hour)), evDone,
	}
	fast, full := newTestWatcher(t.TempDir(), at), newTestWatcher(t.TempDir(), at)
	fast.cfg.RatePctEnabled = true
	a := sessionState{tui: true, derived: derived{eraStarts: []time.Time{at.Add(30 * time.Second)}}}
	b := a
	for i, line := range lines {
		fast.foldLine(&a, []byte(line))
		b.derived.foldEvent([]byte(line), true, true, false)
		full.notePrompt(&b, []byte(line))
		if !reflect.DeepEqual(a.derived, b.derived) || !reflect.DeepEqual(fast.replies, full.replies) {
			t.Fatalf("line %d diverged from full decoding", i)
		}
	}
	if len(fast.replies) != 2 || a.derived.state != "done" || a.derived.primaryRaw != 45 {
		t.Fatal("missing prompt, final state or usage")
	}
}

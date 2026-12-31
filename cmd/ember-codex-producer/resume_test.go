package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func appendRolloutLine(t testing.TB, path, line string, at time.Time) {
	t.Helper()
	f, err := os.OpenFile(path, os.O_WRONLY|os.O_APPEND, 0)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := f.WriteString(line + "\n"); err != nil {
		t.Fatal(err)
	}
	if err := f.Close(); err != nil {
		t.Fatal(err)
	}
	if err := os.Chtimes(path, at, at); err != nil {
		t.Fatal(err)
	}
}

func TestResumeDoesNotReplayPrompts(t *testing.T) {
	dir := t.TempDir()
	now := time.Now()
	prompt := `{"timestamp":"2026-10-05T08:01:00Z","type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"hello"}]}}`
	path := writeRollout(t, dir, "rollout-resume.jsonl", now, metaCLI, evStarted, prompt, evDone)
	w := newTestWatcher(dir, now)
	w.now = func() time.Time { return now }
	w.tick()
	if len(w.replies) != 1 {
		t.Fatal("expected initial prompt")
	}
	w.replies = nil
	now = now.Add(2 * time.Minute)
	w.tick()
	appendRolloutLine(t, path, evStarted, now)
	posts, _, _ := w.tick()
	if len(posts) != 1 || posts[0].State != "running" || len(w.replies) != 0 {
		t.Fatalf("resume posts %v, replayed %d prompts", posts, len(w.replies))
	}
}

func BenchmarkResume125MiB(b *testing.B) {
	dir := b.TempDir()
	now := time.Now()
	path := filepath.Join(dir, "rollout-resume.jsonl")
	f, err := os.Create(path)
	if err != nil {
		b.Fatal(err)
	}
	if _, err = f.WriteString(metaCLI + "\n" + evStarted + "\n"); err != nil {
		b.Fatal(err)
	}
	line := `{"type":"response_item","payload":{"output":"` + strings.Repeat("x", 64000) + "\"}}\n"
	for i := 0; i < 2048; i++ {
		if _, err = f.WriteString(line); err != nil {
			b.Fatal(err)
		}
	}
	if err = f.Close(); err != nil {
		b.Fatal(err)
	}
	w := newTestWatcher(dir, now)
	w.now = func() time.Time { return now }
	if posts, _, _ := w.tick(); len(posts) != 1 {
		b.Fatal("missing initial session")
	}
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		b.StopTimer()
		now = now.Add(2 * time.Minute)
		w.tick()
		now = now.Add(time.Minute)
		appendRolloutLine(b, path, evStarted, now)
		b.StartTimer()
		if posts, _, _ := w.tick(); len(posts) != 1 {
			b.Fatal("missing resume")
		}
	}
}

func TestResumeRejectsRewrittenRollout(t *testing.T) {
	dir := t.TempDir()
	now := time.Now()
	path := writeRollout(t, dir, "rollout-resume.jsonl", now, metaCLI, evStarted)
	w := newTestWatcher(dir, now)
	w.now = func() time.Time { return now }
	w.tick()
	now = now.Add(2 * time.Minute)
	w.tick()
	replacement := metaCLI + "\n" + evDone + "\n" + strings.Repeat(" ", 512) + "\n"
	if err := os.WriteFile(path, []byte(replacement), 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.Chtimes(path, now, now); err != nil {
		t.Fatal(err)
	}
	posts, _, _ := w.tick()
	if len(posts) != 1 || posts[0].State != "done" {
		t.Fatalf("rewritten rollout: %v", posts)
	}
}

func TestUnchangedRolloutSkipsRead(t *testing.T) {
	dir := t.TempDir()
	now := time.Now()
	writeRollout(t, dir, "rollout-static.jsonl", now, metaCLI, evStarted)
	w := newTestWatcher(dir, now)
	w.tick()
	reads := w.reads
	w.tick()
	if w.reads != reads {
		t.Fatal("reopened unchanged rollout")
	}
}

func TestResumeUpdatesUsageFromAppendedEvent(t *testing.T) {
	dir := t.TempDir()
	now := time.Now()
	reset := now.Add(time.Hour)
	path := writeRollout(t, dir, "rollout-resume.jsonl", now, metaCLI, evStarted, rateLine(now, 20, reset))
	w := newTestWatcher(dir, now)
	w.now = func() time.Time { return now }
	w.cfg.RatePctEnabled = true
	w.tick()
	now = now.Add(2 * time.Minute)
	w.tick()
	appendRolloutLine(t, path, rateLine(now, 45, reset), now)
	_, _, usage := w.tick()
	if len(usage) != 1 || usage[0].FiveHour == nil || usage[0].FiveHour.UsedPercent != 45 {
		t.Fatalf("resumed usage: %v", usage)
	}
}

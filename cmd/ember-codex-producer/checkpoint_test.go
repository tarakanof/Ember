package main

import (
	"bytes"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
	"time"
)

const restartPrompt = `{"timestamp":"2026-10-05T08:01:00Z","type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"private prompt"}]}}`

func checkpointWatcher(dir string, now time.Time) *watcher {
	w := newTestWatcher(dir, now)
	w.cfg.RatePctEnabled = true
	w.cfg.ActivityTrailEnabled = true
	return w
}

func TestRestartRestoresStatusWithoutReplayingConfirmedPrompts(t *testing.T) {
	dir := t.TempDir()
	now := time.Now().UTC()
	path := writeRollout(t, dir, "rollout-restart.jsonl", now, metaCLI, evStarted, restartPrompt,
		`{"type":"response_item","payload":{"output":"`+strings.Repeat("x", 2<<20)+`"}}`,
		`{"type":"event_msg","payload":{"type":"agent_message","message":"private answer"}}`,
		`{"type":"event_msg","payload":{"type":"exec_command_begin","command":["private-command"]}}`,
		rateLine(now, 43, now.Add(time.Hour)))
	w := checkpointWatcher(dir, now)
	posts, _, usage := w.tick()
	if len(w.replies) != 1 || len(usage) != 1 || len(posts) != 1 {
		t.Fatal("incomplete fixture")
	}
	w.replies = nil
	shutdown(w)
	next := checkpointWatcher(dir, now)
	got, _, rates := next.tick()
	if len(next.replies) != 0 || !reflect.DeepEqual(got, posts) || !reflect.DeepEqual(usage, rates) {
		t.Fatalf("replayed %d prompts, status equal %t, usage equal %t", len(next.replies), reflect.DeepEqual(got, posts), reflect.DeepEqual(usage, rates))
	}
	raw, err := os.ReadFile(filepath.Join(dir, "codex-restart.json"))
	if err != nil || bytes.Contains(raw, []byte("private")) || len(raw) > 4096 {
		t.Fatalf("checkpoint %d bytes, err %v", len(raw), err)
	}
	appendRolloutLine(t, path, restartPrompt+"\n"+evDone, now)
	next = checkpointWatcher(dir, now)
	got, _, _ = next.tick()
	if len(next.replies) != 1 || len(got) != 1 || got[0].State != "done" {
		t.Fatal("missed appended events")
	}
	shutdown(next)
	retry := checkpointWatcher(dir, now)
	retry.tick()
	if len(retry.replies) == 0 {
		t.Fatal("lost unconfirmed prompt")
	}
}

func TestRestartFallback(t *testing.T) {
	for _, kind := range []string{"corrupt", "replaced", "rewritten", "truncated", "pending", "settings"} {
		t.Run(kind, func(t *testing.T) {
			dir := t.TempDir()
			now := time.Now()
			path := writeRollout(t, dir, "rollout-check.jsonl", now, metaCLI, evStarted, restartPrompt, strings.Repeat(" ", 10000), evDone)
			w := checkpointWatcher(dir, now)
			w.tick()
			if kind != "pending" {
				w.replies = nil
			}
			shutdown(w)
			next := checkpointWatcher(dir, now)
			switch kind {
			case "corrupt":
				if err := os.WriteFile(w.checkpointPath(), []byte("{"), 0600); err != nil {
					t.Fatal(err)
				}
			case "replaced":
				if err := os.Rename(path, path+".old"); err != nil {
					t.Fatal(err)
				}
				writeRollout(t, dir, "rollout-check.jsonl", now, metaCLI, evStarted, restartPrompt, strings.Repeat(" ", 10000), evDone)
			case "rewritten":
				writeRollout(t, dir, "rollout-check.jsonl", now, metaCLI, evStarted, restartPrompt, strings.Repeat("x", 10000), evDone)
			case "truncated":
				writeRollout(t, dir, "rollout-check.jsonl", now, metaCLI, evStarted, restartPrompt, evDone)
			case "settings":
				next.cfg.ActivityTrailEnabled = false
			}
			next.tick()
			if len(next.replies) != 1 {
				t.Fatal("expected a safe replay")
			}
		})
	}
}

func TestRestartKeepsPartialLineAndAvoidsUnchangedWrites(t *testing.T) {
	dir := t.TempDir()
	now := time.Now()
	path := writeRollout(t, dir, "rollout-check.jsonl", now, metaCLI, strings.Repeat(" ", 10000), evStarted)
	w := checkpointWatcher(dir, now)
	w.tick()
	shutdown(w)
	fi, err := os.Stat(w.checkpointPath())
	if err != nil || fi.Mode().Perm() != 0600 {
		t.Fatal("checkpoint must be private", err)
	}
	f, err := os.OpenFile(path, os.O_APPEND|os.O_WRONLY, 0600)
	if err != nil {
		t.Fatal(err)
	}
	if _, err = f.WriteString(evDone); err != nil {
		t.Fatal(err)
	}
	if err = f.Close(); err != nil {
		t.Fatal(err)
	}
	next := checkpointWatcher(dir, now)
	posts, _, _ := next.tick()
	if len(posts) != 1 || posts[0].State != "running" {
		t.Fatal("partial line consumed")
	}
	shutdown(next)
	after, err := os.Stat(w.checkpointPath())
	if err != nil || !os.SameFile(fi, after) {
		t.Fatal("unchanged checkpoint rewritten")
	}
	appendRolloutLine(t, path, "", now)
	posts, _, _ = next.tick()
	if len(posts) != 1 || posts[0].State != "done" {
		t.Fatal("missed completed line")
	}
}

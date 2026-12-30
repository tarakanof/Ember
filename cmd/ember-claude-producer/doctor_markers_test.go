package main

import (
	"os"
	"path/filepath"
	"testing"
)

func TestCountClaudeMarkersSkipsOtherProducersFiles(t *testing.T) {
	dir := t.TempDir()
	for name, body := range map[string]string{
		"a.json": `{"tool":"claude"}`, "b.json": `{}`, "c.json": `{"tool":"codex"}`,
		"t3-d.json": `{"tool":"t3"}`, "t3-replies.cursor": `{}`, "a.lock": "",
	} {
		if err := os.WriteFile(filepath.Join(dir, name), []byte(body), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	entries, err := os.ReadDir(dir)
	if err != nil {
		t.Fatal(err)
	}
	if got := countClaudeMarkers(dir, entries); got != 2 {
		t.Fatalf("count = %d, want 2", got)
	}
}

package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestUninstallSettings_RestoresStatusLine(t *testing.T) {
	home := t.TempDir()
	if err := os.MkdirAll(filepath.Join(home, ".claude"), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(filepath.Join(home, ".config", "ember"), 0o700); err != nil {
		t.Fatal(err)
	}
	settings := filepath.Join(home, ".claude", "settings.json")
	sidecar := filepath.Join(home, ".config", "ember", "wrapped-statusline.json")

	os.WriteFile(settings, []byte(`{"statusLine":{"type":"command","command":"/x/ember-claude-producer statusline 2>>y"}}`), 0o600)
	os.WriteFile(sidecar, []byte(`{"type":"command","command":"mine.sh","padding":2}`), 0o600)

	if err := uninstallSettings(home); err != nil {
		t.Fatal(err)
	}
	sb, _ := os.ReadFile(settings)
	if !strings.Contains(string(sb), "mine.sh") || strings.Contains(string(sb), "ember-claude-producer statusline") {
		t.Errorf("statusLine not restored to user's: %s", sb)
	}
	if !strings.Contains(string(sb), "padding") {
		t.Errorf("object-form extras (padding) lost on restore: %s", sb)
	}
	if _, err := os.Stat(sidecar); !os.IsNotExist(err) {
		t.Error("sidecar should be removed after restore")
	}
}

func TestUninstallSettings_RemovesStatusLineWhenNoSidecar(t *testing.T) {
	home := t.TempDir()
	os.MkdirAll(filepath.Join(home, ".claude"), 0o700)
	settings := filepath.Join(home, ".claude", "settings.json")
	os.WriteFile(settings, []byte(`{"statusLine":{"type":"command","command":"/x/ember-claude-producer statusline 2>>y"}}`), 0o600)

	if err := uninstallSettings(home); err != nil {
		t.Fatal(err)
	}
	sb, _ := os.ReadFile(settings)
	if strings.Contains(string(sb), "statusLine") {
		t.Errorf("statusLine key should be removed when no sidecar: %s", sb)
	}
}

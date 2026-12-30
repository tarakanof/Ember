package producer

import (
	"os"
	"path/filepath"
	"testing"
)

func TestRotateLogsByName(t *testing.T) {
	home := t.TempDir()
	t.Setenv("HOME", home)
	t.Setenv("XDG_STATE_HOME", "")
	big, small := LogPath(home, "big"), LogPath(home, "small")
	if err := os.MkdirAll(filepath.Dir(big), 0o700); err != nil {
		t.Fatal(err)
	}
	for _, p := range []string{big, small} {
		if err := os.WriteFile(p, []byte("x"), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.Truncate(big, DefaultLogThreshold); err != nil {
		t.Fatal(err)
	}
	RotateLogs("big", "small", "absent")
	if _, err := os.Stat(big + ".1"); err != nil {
		t.Fatalf("big not rotated: %v", err)
	}
	if _, err := os.Stat(small + ".1"); !os.IsNotExist(err) {
		t.Fatal("small log rotated")
	}
}

package producer

import (
	"os"
	"path/filepath"
	"slices"
	"testing"
)

func TestRemoveMarkersDeletesOnlyTheGivenTool(t *testing.T) {
	for _, tool := range []string{"codex", "t3"} {
		t.Run(tool, func(t *testing.T) {
			dir := t.TempDir()
			files := map[string]string{
				"own-1.json":         `{"tool":"` + tool + `"}`,
				"own-2.json":         `{"source":"mbp","tool":"` + tool + `","session":"own-2"}`,
				"claude.json":        `{"tool":"claude"}`,
				"untagged.json":      `{"session":"legacy"}`,
				"empty-tool.json":    `{"tool":""}`,
				"corrupt.json":       `{"tool":"` + tool + `"`,
				"t3-replies.cursor":  `{"tool":"` + tool + `"}`,
				"session.lock":       ``,
				".claude.json.tmp-1": `{"tool":"` + tool + `"}`,
			}
			for name, body := range files {
				if err := os.WriteFile(filepath.Join(dir, name), []byte(body), 0o600); err != nil {
					t.Fatal(err)
				}
			}
			RemoveMarkers(dir, tool)
			entries, err := os.ReadDir(dir)
			if err != nil {
				t.Fatal(err)
			}
			var got []string
			for _, e := range entries {
				got = append(got, e.Name())
			}
			want := []string{".claude.json.tmp-1", "claude.json", "corrupt.json", "empty-tool.json", "session.lock", "t3-replies.cursor", "untagged.json"}
			if !slices.Equal(got, want) {
				t.Fatalf("left %v, want %v", got, want)
			}
		})
	}
}

func TestRemoveMarkersIgnoresAMissingDirectory(t *testing.T) {
	RemoveMarkers(filepath.Join(t.TempDir(), "absent"), "t3")
}

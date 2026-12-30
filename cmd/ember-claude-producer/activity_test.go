package main

import (
	"encoding/json"
	"testing"
)

func TestActivityString(t *testing.T) {
	tests := []struct {
		name  string
		tool  string
		input string
		want  string
	}{
		{"write", "Write", `{"file_path":"/a/b/main.go"}`, "Write: main.go"},
		{"read", "Read", `{"file_path":"/x/y/notes.md"}`, "Read: notes.md"},
		{"multiedit", "MultiEdit", `{"file_path":"/p/q.go"}`, "MultiEdit: q.go"},
		{"malformed json", "Bash", `{not json`, "Bash"},
	}
	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			got := activityString(tc.tool, json.RawMessage(tc.input))
			if got != tc.want {
				t.Errorf("activityString(%q, %s) = %q, want %q", tc.tool, tc.input, got, tc.want)
			}
		})
	}
}

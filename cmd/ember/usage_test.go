package main

import (
	"testing"
	"time"
)

func putUsage(t *testing.T, s *UsageStore, tool string, u ToolUsage) {
	t.Helper()
	if _, err := s.PutIfOwned(tool, u, nil, 0, u.UpdatedAt); err != nil {
		t.Fatalf("put %s usage: %v", tool, err)
	}
}

func toolUsage(s *UsageStore, tool string, now time.Time) (ToolUsage, bool) {
	ts := s.state(nil, now).Tools[tool]
	return ts.Report, ts.HaveReport
}

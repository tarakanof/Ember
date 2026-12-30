package main

import (
	"context"
	"errors"
	"io/fs"
	"log/slog"
	"os"
	"path/filepath"
	"strings"
	"time"
)

const (
	lockSweepEvery  = 24 * time.Hour
	orphanLockAfter = 24 * time.Hour
)

func lockSweepLoop(ctx context.Context) {
	dir, err := stateDir()
	if err != nil {
		return
	}
	ticker := time.NewTicker(lockSweepEvery)
	defer ticker.Stop()
	for {
		if n := sweepOrphanLocks(dir, time.Now()); n > 0 {
			slog.Info("claude removed orphan session locks", "count", n)
		}
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
		}
	}
}

func sweepOrphanLocks(dir string, now time.Time) (removed int) {
	entries, err := os.ReadDir(dir)
	if err != nil {
		return 0
	}
	for _, e := range entries {
		id, isLock := strings.CutSuffix(e.Name(), ".lock")
		if !isLock || !e.Type().IsRegular() {
			continue
		}
		info, err := e.Info()
		if err != nil || now.Sub(info.ModTime()) < orphanLockAfter {
			continue
		}
		lockP := filepath.Join(dir, e.Name())
		_ = withLockExWait(lockP, 0, func() error {
			if _, err := os.Stat(markerPath(dir, id)); !errors.Is(err, fs.ErrNotExist) {
				return nil
			}
			if os.Remove(lockP) == nil {
				removed++
			}
			return nil
		})
	}
	return removed
}

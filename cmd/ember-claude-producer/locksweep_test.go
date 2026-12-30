package main

import (
	"context"
	"errors"
	"io/fs"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func writeAged(t *testing.T, path string, age time.Duration) {
	t.Helper()
	if err := os.WriteFile(path, nil, 0o600); err != nil {
		t.Fatal(err)
	}
	at := time.Now().Add(-age)
	if err := os.Chtimes(path, at, at); err != nil {
		t.Fatal(err)
	}
}

func exists(path string) bool {
	_, err := os.Lstat(path)
	return !errors.Is(err, fs.ErrNotExist)
}

func TestSweepOrphanLocks(t *testing.T) {
	dir := t.TempDir()
	const old = 30 * 24 * time.Hour
	at := func(name string) string { return filepath.Join(dir, name) }

	writeAged(t, at("orphan.lock"), old)
	writeAged(t, at("live.lock"), old)
	writeAged(t, at("live.json"), old)
	writeAged(t, at("recent.lock"), time.Hour)
	writeAged(t, at("held.lock"), old)
	holdLock(t, at("held.lock"))
	writeAged(t, at("other.json"), old)
	writeAged(t, at("other.tmp"), old)
	if err := os.Mkdir(at("folder.lock"), 0o700); err != nil {
		t.Fatal(err)
	}

	if n := sweepOrphanLocks(dir, time.Now()); n != 1 {
		t.Errorf("removed %d, want 1", n)
	}
	if exists(at("orphan.lock")) {
		t.Error("old orphan lock was kept")
	}
	for _, name := range []string{"live.lock", "live.json", "recent.lock", "held.lock", "other.json", "other.tmp", "folder.lock"} {
		if !exists(at(name)) {
			t.Errorf("%s was removed", name)
		}
	}
}

func TestSweepOrphanLocks_MissingDir(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "absent")
	if n := sweepOrphanLocks(dir, time.Now()); n != 0 || exists(dir) {
		t.Errorf("removed %d, dir exists %v; want nothing done", n, exists(dir))
	}
}

func TestWithLock_WaiterOnUnlinkedFileLocksTheNewOne(t *testing.T) {
	waiters := map[string]func(string, func() error) error{
		"blocking": withLockEx,
		"timed": func(p string, fn func() error) error {
			return withLockExWait(p, 5*time.Second, fn)
		},
		"shared": withLockSh,
	}
	for name, wait := range waiters {
		t.Run(name, func(t *testing.T) {
			lockP := filepath.Join(t.TempDir(), "x.lock")
			done := make(chan error, 1)
			var second error
			if err := withLockEx(lockP, func() error {
				go func() {
					done <- wait(lockP, func() error {
						second = withLockExWait(lockP, 20*time.Millisecond, func() error { return nil })
						return nil
					})
				}()
				time.Sleep(100 * time.Millisecond)
				return os.Remove(lockP)
			}); err != nil {
				t.Fatal(err)
			}
			if err := <-done; err != nil {
				t.Fatal(err)
			}
			if !errors.Is(second, errLockBusy) {
				t.Errorf("a second exclusive lock got %v while the waiter held it, want errLockBusy", second)
			}
		})
	}
}

func TestLockSweepLoop_SweepsAtStart(t *testing.T) {
	h := newHookHarness(t)
	dir := h.sessionsDir()
	if err := os.MkdirAll(dir, 0o700); err != nil {
		t.Fatal(err)
	}
	orphan := filepath.Join(dir, "gone.lock")
	writeAged(t, orphan, 30*24*time.Hour)
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() { lockSweepLoop(ctx); close(done) }()
	defer func() { cancel(); <-done }()
	deadline := time.Now().Add(2 * time.Second)
	for exists(orphan) && time.Now().Before(deadline) {
		time.Sleep(5 * time.Millisecond)
	}
	if exists(orphan) {
		t.Error("the orphan lock survived the sweep at start")
	}
}

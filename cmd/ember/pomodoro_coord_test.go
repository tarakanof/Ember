package main

import (
	"context"
	"testing"
	"time"

	"github.com/tarakanof/ember/internal/render"
)

func TestCoordinatorPomodoroPreemptsAndTakesOver(t *testing.T) {
	pub := &recordingPublisher{}
	cfg := defaultConfig()
	cfg.applyDefaults()
	c := newCoordinator(cfg, func() *Config { return &cfg }, pub, realClock{}, testLogger(), nil)
	c.ctx = context.Background()

	snap := Snapshot{Now: time.Now()}
	c.snapshot = func() Snapshot { return snap }

	active := false
	c.pomoView = func() (render.PomodoroView, bool) {
		if !active {
			return render.PomodoroView{}, false
		}
		return render.PomodoroView{Phase: "focus", RemainingSec: 1500, PlannedSec: 1500, FocusColor: render.RGB{R: 0xff}}, true
	}

	c.publish(snap)
	if n := len(pub.SettingsSnapshot()); n != 0 {
		t.Fatalf("settings before active = %d, want 0", n)
	}

	active = true
	c.publish(snap)
	apps := pub.CustomAppsSnapshot()
	if len(apps) == 0 {
		t.Fatal("expected a published custom app")
	}
	if got := apps[len(apps)-1]["icon"]; got != "29802" && got != "6396" {
		t.Fatalf("expected pomodoro built-in icon payload, got %+v", apps[len(apps)-1])
	}
	s := pub.SettingsSnapshot()
	if len(s) != 1 || s[0]["autoTransition"] != false || s[0]["blockNavigation"] != true {
		t.Fatalf("takeover settings = %+v, want autoTransition:false blockNavigation:true once", s)
	}
	if sw := pub.SwitchesSnapshot(); len(sw) != 1 || sw[0] != cfg.AWTRIX.AppName {
		t.Fatalf("switch = %+v, want [%s]", sw, cfg.AWTRIX.AppName)
	}

	c.publish(snap)
	if n := len(pub.SettingsSnapshot()); n != 1 {
		t.Fatalf("settings while still active = %d, want 1 (edge only)", n)
	}

	active = false
	c.publish(snap)
	s = pub.SettingsSnapshot()
	if len(s) != 2 || s[1]["autoTransition"] != true || s[1]["blockNavigation"] != false {
		t.Fatalf("restore settings = %+v, want autoTransition:true blockNavigation:false", s)
	}
}

func TestCoordinatorReassertsTakeoverOnRepublish(t *testing.T) {
	pub := &recordingPublisher{}
	cfg := defaultConfig()
	cfg.applyDefaults()
	clk := &fakeClock{now: time.Date(2026, 6, 6, 0, 0, 0, 0, time.UTC)}
	c := newCoordinator(cfg, func() *Config { return &cfg }, pub, clk, testLogger(), nil)
	c.ctx = context.Background()

	snap := Snapshot{Now: clk.Now()}
	c.snapshot = func() Snapshot { return snap }
	c.pomoView = func() (render.PomodoroView, bool) {
		return render.PomodoroView{Phase: "focus", RemainingSec: 1500, PlannedSec: 1500, FocusColor: render.RGB{R: 0xff}}, true
	}

	c.publish(snap)
	if n := len(pub.SettingsSnapshot()); n != 1 {
		t.Fatalf("settings after activate = %d, want 1", n)
	}
	if n := len(pub.SwitchesSnapshot()); n != 1 {
		t.Fatalf("switches after activate = %d, want 1", n)
	}

	clk.Advance(10 * time.Minute)
	c.publish(snap)
	if n := len(pub.SettingsSnapshot()); n != 1 {
		t.Fatalf("settings after 10min of steady state = %d, want 1 (no blind re-assert)", n)
	}
	if n := len(pub.SwitchesSnapshot()); n != 1 {
		t.Fatalf("switches after 10min of steady state = %d, want 1", n)
	}

	c.onRepublish()
	s := pub.SettingsSnapshot()
	if len(s) != 2 || s[1]["autoTransition"] != false || s[1]["blockNavigation"] != true {
		t.Fatalf("re-assert settings = %+v, want a 2nd autoTransition:false blockNavigation:true", s)
	}
	if n := len(pub.SwitchesSnapshot()); n != 2 {
		t.Fatalf("switches after re-assert = %d, want 2", n)
	}
	if c.hold != holdPomodoro {
		t.Fatal("hold should be holdPomodoro again after the re-assert")
	}

	c.pomoView = func() (render.PomodoroView, bool) { return render.PomodoroView{}, false }
	clk.Advance(time.Second)
	c.publish(snap)
	s = pub.SettingsSnapshot()
	if len(s) != 3 || s[2]["autoTransition"] != true || s[2]["blockNavigation"] != false {
		t.Fatalf("restore settings = %+v, want autoTransition:true blockNavigation:false", s)
	}
}

func TestCoordinatorRepublishSkipsPomoWhenIdle(t *testing.T) {
	pub := &recordingPublisher{}
	cfg := defaultConfig()
	cfg.applyDefaults()
	c := newCoordinator(cfg, func() *Config { return &cfg }, pub, realClock{}, testLogger(), nil)
	c.ctx = context.Background()
	c.snapshot = func() Snapshot { return Snapshot{Now: time.Now()} }
	c.pomoView = func() (render.PomodoroView, bool) { return render.PomodoroView{}, false }

	c.onRepublish()
	if n := len(pub.SettingsSnapshot()); n != 0 {
		t.Fatalf("settings after idle republish = %d, want 0", n)
	}
	if n := len(pub.SwitchesSnapshot()); n != 0 {
		t.Fatalf("switches after idle republish = %d, want 0", n)
	}
}

func TestCoordinatorRestoresTakeoverOnShutdown(t *testing.T) {
	pub := &recordingPublisher{}
	cfg := defaultConfig()
	cfg.applyDefaults()
	c := newCoordinator(cfg, func() *Config { return &cfg }, pub, realClock{}, testLogger(), nil)

	c.restorePomoTakeoverOnExit()
	if n := len(pub.SettingsSnapshot()); n != 0 {
		t.Fatalf("restore without active takeover wrote %d settings, want 0", n)
	}

	c.hold = holdPomodoro
	c.restorePomoTakeoverOnExit()
	s := pub.SettingsSnapshot()
	if len(s) != 1 || s[0]["autoTransition"] != true || s[0]["blockNavigation"] != false {
		t.Fatalf("shutdown restore settings = %+v, want autoTransition:true blockNavigation:false", s)
	}
	if c.hold != holdNone {
		t.Fatal("hold should be cleared after restore")
	}
}

func TestCoordinatorHiddenAppDoesNotGrabAttentionLock(t *testing.T) {
	pub := &recordingPublisher{}
	cfg := defaultConfig()
	cfg.applyDefaults()
	c := newCoordinator(cfg, func() *Config { return &cfg }, pub, realClock{}, testLogger(), nil)
	c.ctx = context.Background()

	snap := Snapshot{Now: time.Now(), Sessions: []render.Session{
		{Source: "mbp", Tool: "codex", Session: "b", State: "waiting"},
	}}
	c.snapshot = func() Snapshot { return snap }
	c.hiddenApps = func() map[string]bool { return map[string]bool{"codex": true} }

	c.onUpsert(coordCmd{sessionKey: "mbp/codex/b", priorState: "running", newState: "waiting"})

	if c.locked {
		t.Fatalf("hidden codex grabbed the attention lock: lockedKey=%q", c.lockedKey)
	}
	if c.pointer == "mbp/codex/b" {
		t.Fatalf("hidden codex became the pointer: %q", c.pointer)
	}
}

func TestCoordinatorHidesAppFromDisplay(t *testing.T) {
	pub := &recordingPublisher{}
	cfg := defaultConfig()
	cfg.applyDefaults()
	c := newCoordinator(cfg, func() *Config { return &cfg }, pub, realClock{}, testLogger(), nil)
	c.ctx = context.Background()

	snap := Snapshot{Now: time.Now(), Sessions: []render.Session{
		{Source: "mbp", Tool: "claude", Session: "a", State: "running"},
		{Source: "mbp", Tool: "codex", Session: "b", State: "running"},
	}}
	c.snapshot = func() Snapshot { return snap }

	hidden := map[string]bool{"codex": true}
	c.hiddenApps = func() map[string]bool { return hidden }

	c.onTick()
	if c.pointer == "mbp/codex/b" {
		t.Fatalf("hidden codex session became the display pointer: %q", c.pointer)
	}

	if c.pointer != "mbp/claude/a" {
		t.Fatalf("pointer = %q, want mbp/claude/a", c.pointer)
	}
}

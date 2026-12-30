package main

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/tarakanof/ember/internal/awtrix"
)

func newButtonAckApp(t *testing.T, pub Publisher) *App {
	t.Helper()
	cfg := defaultConfig()
	cfg.Pomodoro.Enabled = true
	cfg.Pomodoro.ButtonCallback = true
	cfg.Pomodoro.DBPath = t.TempDir() + "/s.db"
	app := NewApp(cfg, pub, testLogger())
	if err := app.initPomodoro(cfg.Pomodoro); err != nil {
		t.Fatal(err)
	}
	app.reminderHeldUntil.Store(time.Now().Add(time.Minute).UnixNano())
	return app
}

func TestButtonAckToleratesAlreadyDismissedReminder(t *testing.T) {
	pub := &recordingPublisher{dismissByNameErr: &awtrix.APIError{StatusCode: http.StatusNotFound, Code: "notFound"}}
	app := newButtonAckApp(t, pub)

	req := httptest.NewRequest(http.MethodPost, "/hooks/awtrix/button",
		strings.NewReader("button=select&state=1"))
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	w := httptest.NewRecorder()
	app.handleAwtrixButton(w, req)
	if w.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200", w.Code)
	}
	if app.reminderHeldUntil.Load() != 0 {
		t.Error("the hold window must be disarmed even when the firmware already cleared the alarm")
	}
}

package main

import (
	"fmt"
	"net/http"
	"reflect"
	"strings"
	"testing"
	"time"

	"github.com/tarakanof/ember/internal/render"
	"github.com/tarakanof/ember/internal/sessions"
)

func heartbeatFixture(t testing.TB, n int) (*App, *time.Time, func(i int) StatusRequest) {
	t.Helper()
	app := NewApp(Config{Display: DisplayConfig{StaleSeconds: 90, DoneTTLSeconds: 90}}, disabledPublisher{}, testLogger())
	now := time.Date(2026, 12, 31, 12, 0, 0, 0, time.UTC)
	app.sessions = sessions.New(func() time.Time { return now }, app.sessionPolicy, app.onSessionReaped)
	req := func(i int) StatusRequest {
		pct, color := 40, "#FF8800"
		return StatusRequest{Source: "M4", Tool: "claude", Session: fmt.Sprintf("s%02d", i), State: "running",
			Message: "Working on the thing", Activity: "Edit render.go", ContextPct: &pct, SourceColor: &color, Project: "ember"}
	}
	for i := range n {
		app.Upsert(req(i))
	}
	return app, &now, req
}

func TestHeartbeatsOfManySessionsMoveTheStateTagOnceAMinute(t *testing.T) {
	const n = 20
	app, now, req := heartbeatFixture(t, n)
	tag, moves, notifies := app.moodState().etag(), 0, 0
	for range 3 {
		for i := range n {
			*now = now.Add(3 * time.Second)
			seq, _ := app.changes.subscribe()
			app.Upsert(req(i))
			if app.changes.since(seq)&topicSessions != 0 {
				notifies++
			}
			if got := app.moodState().etag(); got != tag {
				tag, moves = got, moves+1
			}
		}
	}
	if moves != 3 || notifies != 3 {
		t.Fatalf("%d heartbeats over 3 minutes: tag moved %d times, %d notifies, want 3 and 3", 3*n, moves, notifies)
	}
}

func TestStateCopyIsNeverMoreThanAMinuteBehindAHeartbeat(t *testing.T) {
	const n = 7
	app, now, req := heartbeatFixture(t, n)
	held := app.moodState()
	for step := range 60 {
		*now = now.Add(4 * time.Second)
		app.Upsert(req(step % n))
		cur := app.moodState()
		if cur.etag() != held.etag() {
			held = cur
		}
		was := map[string]time.Time{}
		for _, s := range held.Sessions {
			was[s.Key()] = s.UpdatedAt
		}
		for _, s := range cur.Sessions {
			if lag := s.UpdatedAt.Sub(was[s.Key()]); lag > time.Minute {
				t.Fatalf("step %d: %s is %v behind in a client's copy", step, s.Key(), lag)
			}
		}
	}
}

func TestEveryPostedFieldNotifiesWhenItAloneChanges(t *testing.T) {
	typ := reflect.TypeFor[StatusRequest]()
	for i := range typ.NumField() {
		name := typ.Field(i).Name
		t.Run(name, func(t *testing.T) {
			app, _, req := heartbeatFixture(t, 3)
			r := req(1)
			switch f := reflect.ValueOf(&r).Elem().Field(i); f.Interface().(type) {
			case string:
				f.SetString(map[bool]string{true: "waiting", false: "changed"}[name == "State"])
			case int64:
				f.SetInt(7)
			case bool:
				f.SetBool(true)
			case *int:
				f.Set(reflect.ValueOf(new(int)))
			case *bool:
				f.Set(reflect.ValueOf(new(bool)))
			case *string:
				color := "#00FF00"
				f.Set(reflect.ValueOf(&color))
			default:
				t.Fatalf("no sample value for %s", f.Type())
			}
			before := app.moodState().etag()
			seq, _ := app.changes.subscribe()
			_, _, changed := app.Upsert(r)
			if !changed || app.changes.since(seq)&topicSessions == 0 {
				t.Fatalf("a changed %s: changed = %v, notified = %v", name, changed, app.changes.since(seq))
			}
			if app.moodState().etag() == before {
				t.Fatalf("a changed %s left the /state tag alone", name)
			}
		})
	}
}

func TestAnUnchangedHeartbeatLeavesTheFrameToTheTick(t *testing.T) {
	var snaps int
	c := newCoordinator(Config{}, nil, disabledPublisher{}, realClock{}, testLogger(), newMetrics())
	c.snapshot = func() Snapshot {
		snaps++
		return Snapshot{Sessions: []render.Session{{Source: "a", Tool: "b", Session: "s", State: "running"}}}
	}
	beat := coordCmd{kind: cmdUpsert, sessionKey: "a/b/s", priorState: "running", newState: "running", unchanged: true}
	c.handle(beat)
	if snaps != 0 {
		t.Fatalf("an unchanged heartbeat rendered %d times", snaps)
	}
	c.attentionState.acquire("a/b/s", time.Now())
	c.handle(beat)
	if c.locked || snaps != 1 {
		t.Fatalf("a heartbeat out of attention: locked = %v, rendered %d times, want released and once", c.locked, snaps)
	}
	beat.unchanged = false
	c.handle(beat)
	if snaps != 2 {
		t.Fatalf("a changed post rendered %d times in total, want 2", snaps)
	}
}

func TestAnUnchangedHeartbeatPostStaysCheap(t *testing.T) {
	app, _, req := heartbeatFixture(t, 25)
	r := req(3)
	if got := testing.AllocsPerRun(200, func() { app.Upsert(r) }); got > 25 {
		t.Fatalf("an unchanged heartbeat among 25 sessions made %.0f allocations, want at most 25", got)
	}
}

func BenchmarkHeartbeat25Sessions(b *testing.B) {
	app, _, req := heartbeatFixture(b, 25)
	r := req(3)
	b.ReportAllocs()
	for b.Loop() {
		app.Upsert(r)
	}
}

func BenchmarkStateFeedUnchanged(b *testing.B) {
	app, _, _ := heartbeatFixture(b, 25)
	h := app.routes()
	tag := `W/` + app.moodState().etag()
	b.ReportAllocs()
	for b.Loop() {
		w := &discardResponse{h: http.Header{}}
		r, _ := http.NewRequest("GET", "/state", strings.NewReader(""))
		r.Header.Set("If-None-Match", tag)
		h.ServeHTTP(w, r)
		if w.status != http.StatusNotModified {
			b.Fatalf("status %d", w.status)
		}
	}
}

type discardResponse struct {
	h      http.Header
	status int
}

func (d *discardResponse) Header() http.Header         { return d.h }
func (d *discardResponse) WriteHeader(code int)        { d.status = code }
func (d *discardResponse) Write(b []byte) (int, error) { return len(b), nil }

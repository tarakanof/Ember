package main

import (
	"fmt"
	"net/http"
	"reflect"
	"slices"
	"strings"
	"testing"
	"time"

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

func TestAStateCopyLagsAtMostAMinutePlusTheSessionsOwnGap(t *testing.T) {
	app, now, req := heartbeatFixture(t, 2)
	start := *now
	posts := map[int][]int{0: {}, 1: {59, 75, 115, 119, 160, 178, 185, 239}}
	for s := 10; s <= 240; s += 10 {
		posts[0] = append(posts[0], s)
	}
	held := app.moodState()
	last, maxGap, maxLag := map[string]time.Time{}, map[string]time.Duration{}, time.Duration(0)
	for _, s := range held.Sessions {
		last[s.Key()] = s.UpdatedAt
	}
	for sec := 1; sec <= 240; sec++ {
		*now = start.Add(time.Duration(sec) * time.Second)
		for i, at := range posts {
			if slices.Contains(at, sec) {
				app.Upsert(req(i))
			}
		}
		cur := app.moodState()
		if cur.etag() != held.etag() {
			held = cur
		}
		for _, s := range cur.Sessions {
			maxGap[s.Key()] = max(maxGap[s.Key()], s.UpdatedAt.Sub(last[s.Key()]))
			last[s.Key()] = s.UpdatedAt
			was, _ := findSession(held.Sessions, s)
			lag := s.UpdatedAt.Sub(was.UpdatedAt)
			maxLag = max(maxLag, lag)
			if lag > time.Minute+maxGap[s.Key()] {
				t.Fatalf("second %d: %s is %v behind in a client's copy, own gap %v", sec, s.Key(), lag, maxGap[s.Key()])
			}
		}
	}
	if maxLag <= time.Minute {
		t.Fatalf("worst lag %v: the posts no longer exercise a gap across the minute", maxLag)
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

func TestHeartbeatsBeforeTheCoordinatorRunsLeaveRoomForAWait(t *testing.T) {
	f := newViewFixture(t)
	post := func(state string) {
		t.Helper()
		body := fmt.Sprintf(`{"source":"M4","tool":"claude","session":"s1","state":%q}`, state)
		req, err := http.NewRequest("POST", f.srv.URL+"/v1/status", strings.NewReader(body))
		if err != nil {
			t.Fatal(err)
		}
		req.Header.Set("Authorization", "Bearer "+f.app.cfg.Load().Auth.StatusToken)
		resp, err := f.srv.Client().Do(req)
		if err != nil {
			t.Fatal(err)
		}
		defer resp.Body.Close()
		if resp.StatusCode != http.StatusOK {
			t.Fatalf("status %d", resp.StatusCode)
		}
	}
	for range 2 * cap(f.app.coord.cmds) {
		post("running")
	}
	post("waiting")
	var last coordCmd
	for len(f.app.coord.cmds) > 0 {
		last = <-f.app.coord.cmds
	}
	if last.kind != cmdUpsert || last.priorState != "running" || last.newState != "waiting" {
		t.Fatalf("last queued command = %+v, want the running to waiting transition", last)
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

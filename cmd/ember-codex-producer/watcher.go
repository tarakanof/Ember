package main

import (
	"bufio"
	"bytes"
	"fmt"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"github.com/tarakanof/ember/internal/producer"
)

const (
	resumeScanInterval = 30 * time.Second
)

type sessionState struct {
	tail         []byte
	records      restartRecords
	path         string
	info         os.FileInfo
	uuid         string
	offset       int64
	derived      derived
	lastModified time.Time
	post         producer.Repost
	viaClaude    bool
	project      string
	startedAt    time.Time
	tui          bool
	repo         string
}

type watcher struct {
	auto           *producer.AutoServer
	checkpoints    map[string]checkpoint
	cfg            Config
	now            func() time.Time
	activityWindow time.Duration
	sessions       map[string]*sessionState
	ignored        map[string]bool
	loc            *time.Location
	recent         map[string]bool
	lastWalk       time.Time
	paused         []pausedSession
	usagePost      producer.Repost
	owned          map[string]bool
	pending        map[string]bool
	rateExtra      *derived
	handedOver     []string
	reads          int
	accounts       codexAccountCache
	history        accountHistory
	extraSeen      time.Time
	extraKey       string
	extraBound     bool
	replies        []producer.Reply
	nextReplies    time.Time
}

func newWatcher(cfg Config) *watcher {
	return &watcher{
		cfg:            cfg,
		now:            time.Now,
		activityWindow: time.Duration(cfg.ActivityWindowSeconds) * time.Second,
		sessions:       map[string]*sessionState{},
		ignored:        map[string]bool{},
		loc:            time.Local,
		recent:         map[string]bool{},
	}
}

func isRolloutName(name string) bool {
	return strings.HasPrefix(name, "rollout-") && strings.HasSuffix(name, ".jsonl")
}

func (w *watcher) candidateFiles(now time.Time) []string {
	if now.Sub(w.lastWalk) >= resumeScanInterval || now.Before(w.lastWalk) {
		w.recent = w.recentFiles(now)
		w.lastWalk = now
	}
	seen := map[string]bool{}
	var out []string
	local := now.In(w.loc)
	for _, off := range []int{0, -1, 1} {
		day := local.AddDate(0, 0, off)
		dir := filepath.Join(w.cfg.SessionsDir, day.Format("2006"), day.Format("01"), day.Format("02"))
		entries, err := os.ReadDir(dir)
		if err != nil {
			continue
		}
		for _, e := range entries {
			if e.IsDir() || !isRolloutName(e.Name()) {
				continue
			}
			path := filepath.Join(dir, e.Name())
			seen[path] = true
			out = append(out, path)
		}
	}
	for path := range w.recent {
		if !seen[path] {
			out = append(out, path)
		}
	}
	return out
}

func (w *watcher) recentFiles(now time.Time) map[string]bool {
	out := map[string]bool{}
	_ = filepath.WalkDir(w.cfg.SessionsDir, func(path string, d os.DirEntry, err error) error {
		if err != nil || d.IsDir() || !isRolloutName(d.Name()) {
			return nil
		}
		info, err := d.Info()
		if err != nil {
			return nil
		}
		if now.Sub(info.ModTime()) <= w.activityWindow {
			out[path] = true
		}
		return nil
	})
	return out
}

func buildUsageRequest(d derived) (producer.UsageRequest, bool) {
	if d.weeklyResetAt == 0 && d.rateResetAt == 0 {
		return producer.UsageRequest{}, false
	}
	loc := time.Now().Location()
	req := producer.UsageRequest{Tool: "codex", Source: "codex_stream"}
	if d.rateResetAt != 0 {
		req.FiveHour = &producer.UsageWindow{UsedPercent: d.primaryRaw, ResetsAt: d.rateResetAt, WindowMinutes: d.primaryMins,
			ResetLabel: time.Unix(d.rateResetAt, 0).In(loc).Format("15:04")}
	}
	if d.weeklyResetAt != 0 {
		req.SevenDay = &producer.UsageWindow{UsedPercent: d.weeklyRaw, ResetsAt: d.weeklyResetAt, WindowMinutes: d.weeklyMins,
			ResetLabel: strings.ToUpper(time.Unix(d.weeklyResetAt, 0).In(loc).Format("Mon"))}
	}
	return req, true
}

func (w *watcher) tick() (posts []producer.StatusRequest, deletes []producer.DeleteRequest, usages []producer.UsageRequest) {
	acct, _, _ := w.observeAccount(w.now())
	return w.tickWith(acct)
}

func (w *watcher) tickWith(acct codexAccount) (posts []producer.StatusRequest, deletes []producer.DeleteRequest, usages []producer.UsageRequest) {
	now := w.now()
	w.handedOver = nil
	eraStarts := w.history.starts()
	candidates := map[string]bool{}
	for _, path := range w.candidateFiles(now) {
		candidates[path] = true
	}
	scan := map[string]bool{}
	for path := range candidates {
		scan[path] = true
	}
	for path := range w.sessions {
		scan[path] = true
	}
	gone := map[string]bool{}
	for path := range scan {
		if w.ignored[path] {
			continue
		}
		info, err := os.Stat(path)
		if err != nil {
			if os.IsNotExist(err) {
				gone[path] = true
			}
			continue
		}
		ss := w.sessions[path]
		if ss == nil {
			if now.Sub(info.ModTime()) > w.activityWindow {
				continue
			}
			w.reads++
			meta, ok, complete := readFirstMeta(path)
			if !ok {
				if complete {
					w.ignored[path] = true
				}
				continue
			}
			if !w.cfg.tracks(meta) {
				w.ignored[path] = true
				continue
			}
			ss = w.resume(path, info, meta)
			if ss == nil {
				ss = &sessionState{path: path, uuid: meta.id, viaClaude: meta.originator == claudeOriginator, project: producer.ProjectFromCwd(meta.cwd), startedAt: meta.started}
				if meta.originator == tuiOriginator {
					ss.tui, ss.repo = true, w.cfg.Project(producer.RepoFromCwd(meta.cwd))
				}
				w.restoreCheckpoint(ss, info)
			}
			w.sessions[path] = ss
		}
		ss.info = info
		if info.Size() < ss.offset {
			ss.offset = 0
			ss.tail = nil
			ss.derived = derived{}
			ss.records = restartRecords{}
		}
		if info.Size() > ss.offset {
			w.reads++
			seq := ss.derived.rateSeq
			ss.derived.eraStarts = eraStarts
			start := ss.offset
			ss.offset, _ = eachNewLine(path, ss.offset, func(ln []byte) {
				before := ss.derived
				w.foldLine(ss, ln)
				ss.trackBoundary(ln)
				size := int64(len(ln) + 1)
				ss.records.track(recordRef{start, size}, &before, &ss.derived)
				start += size
			})
			if ss.derived.rateSeq != seq {
				w.bindSession(ss)
			}
		}
		ss.derived.expireWindows(now)
		ss.lastModified = info.ModTime()
		if w.owned[ss.uuid] {
			if ss.post.Posted() {
				w.handedOver = append(w.handedOver, ss.uuid)
			}
			ss.post.Reset()
			continue
		}
		if w.pending[ss.uuid] {
			continue
		}
		if ss.derived.state == "" {
			continue
		}
		if now.Sub(ss.lastModified) > w.activityWindow {
			continue
		}
		if ss.post.Due(fingerprint(ss.derived), now) {
			req := buildStatusRequest(w.cfg, ss.uuid, ss.derived)
			req.Project = w.cfg.Project(ss.project)
			if ss.viaClaude {
				req.Message = viaClaudeMessage(req.Message)
			}
			posts = append(posts, req)
		}
	}
	if u, ok := w.usage(now, acct); ok {
		usages = append(usages, u)
	}
	for path, ss := range w.sessions {
		if gone[path] || now.Sub(ss.lastModified) > w.activityWindow {
			if ss.post.Posted() {
				deletes = append(deletes, producer.DeleteRequest{Source: w.cfg.Source, Tool: "codex", Session: ss.uuid})
			}
			if !gone[path] {
				w.pause(ss)
			}
			delete(w.sessions, path)
		}
	}
	for path := range w.ignored {
		if !candidates[path] {
			delete(w.ignored, path)
		}
	}
	return posts, deletes, usages
}

func (w *watcher) foldLine(ss *sessionState, line []byte) {
	if len(line) >= 1024 {
		if stamp, payload := responseHeader(line); payload != nil {
			ss.derived.observeTimestamp(stamp)
			if !bytes.HasPrefix(payload, []byte(`"type":"function_call_output",`)) {
				w.notePrompt(ss, line)
			}
			return
		}
	}
	ss.derived.foldEvent(line, w.cfg.ContextPctEnabled, w.cfg.RatePctEnabled, w.cfg.ActivityTrailEnabled)
	w.notePrompt(ss, line)
}

func (w *watcher) observeAccount(now time.Time) (acct codexAccount, since time.Time, switched bool) {
	if !w.history.loaded {
		w.history.path = w.cfg.AccountsFile
	}
	acct = w.accounts.current(w.cfg.CodexHome)
	boundary, ok := authBoundary(w.cfg.CodexHome)
	since, switched = w.history.observe(acct.key, boundary, ok, now)
	if w.history.rekeyed {
		w.history.rekeyed = false
		for _, ss := range w.sessions {
			w.bindSession(ss)
		}
		w.extraSeen = time.Time{}
	}
	if acct.key != w.history.current() {
		acct = codexAccount{key: w.history.current()}
	}
	return acct, since, switched
}

func (w *watcher) bindSession(ss *sessionState) {
	d := &ss.derived
	started := ss.startedAt
	if d.rateStart.After(started) {
		started = d.rateStart
	}
	start, startKnown := w.history.at(started)
	key, known := w.history.at(d.rateAt)
	d.rateKey, d.rateBound = key, known && startKnown && start == key
}

func (w *watcher) usage(now time.Time, acct codexAccount) (producer.UsageRequest, bool) {
	var newest *derived
	for _, ss := range w.sessions {
		d := &ss.derived
		if d.rateResetAt == 0 && d.weeklyResetAt == 0 || !d.rateBound || d.rateKey != acct.key {
			continue
		}
		if now.Sub(ss.lastModified) > w.activityWindow {
			continue
		}
		if newest == nil || d.rateAt.After(newest.rateAt) {
			newest = d
		}
	}
	if x := w.rateExtra; x != nil {
		if !x.rateAt.Equal(w.extraSeen) {
			w.extraSeen = x.rateAt
			w.extraKey, w.extraBound = w.history.at(x.rateAt)
		}
		if w.extraBound && w.extraKey == acct.key && (newest == nil || x.rateAt.After(newest.rateAt)) {
			newest = x
		}
	}
	if newest == nil {
		return producer.UsageRequest{}, false
	}
	u, ok := buildUsageRequest(*newest)
	if !ok {
		return u, false
	}
	u.AccountKey, u.Plan = acct.key, acct.plan
	if u.Plan == "" {
		u.Plan = producer.Plan(newest.planType)
	}
	fp := fmt.Sprintf("%v|%d|%v|%d|%s|%s", newest.primaryRaw, newest.rateResetAt, newest.weeklyRaw, newest.weeklyResetAt, u.AccountKey, u.Plan)
	if !w.usagePost.Due(fp, now) {
		return producer.UsageRequest{}, false
	}
	return u, true
}

func (w *watcher) posted(id string) bool {
	for _, ss := range w.sessions {
		if ss.uuid == id && ss.post.Posted() {
			return true
		}
	}
	return false
}

func viaClaudeMessage(msg string) string {
	if msg == "" {
		return "via Claude"
	}
	return truncate("via Claude: "+msg, 80)
}

func readFirstMeta(path string) (meta sessionMeta, ok, complete bool) {
	f, err := os.Open(path)
	if err != nil {
		return sessionMeta{}, false, false
	}
	defer f.Close()
	line, err := bufio.NewReader(f).ReadBytes('\n')
	complete = err == nil
	if !complete {
		return sessionMeta{}, false, false
	}
	meta, ok = parseSessionMeta(line)
	return meta, ok, complete
}

func fingerprint(d derived) string {
	return fmt.Sprintf("%s|%s|%s|%s|%s", d.state, d.message, d.activity, ptrStr(d.contextPct), ptrStr(d.rateWindowPct))
}

func ptrStr(p *int) string {
	if p == nil {
		return "-"
	}
	return strconv.Itoa(*p)
}

package main

import (
	"bytes"
	"cmp"
	"crypto/sha256"
	"encoding/json"
	"fmt"
	"maps"
	"os"
	"path/filepath"
	"slices"
	"time"

	"github.com/tarakanof/ember/internal/producer"
)

const (
	minCheckpointSize = 8 << 10
	maxTrailRecords   = 24
)

type recordRef struct {
	Start, Size int64
}

type restartRecords struct {
	Message, Context, Primary, Weekly, Plan recordRef
	Trail                                   []recordRef
}

func (r *restartRecords) track(ref recordRef, before, after *derived) {
	if before.message != after.message {
		r.Message = ref
	}
	if before.contextPct != after.contextPct {
		r.Context = ref
	}
	if before.rateWindowPct != after.rateWindowPct {
		r.Primary = ref
	}
	if before.weeklyPct != after.weeklyPct {
		r.Weekly = ref
	}
	if before.planType != after.planType {
		r.Plan = ref
	}
	if before.activity != after.activity {
		if after.activity == "" {
			r.Trail = nil
			return
		}
		if len(r.Trail) == maxTrailRecords {
			r.Trail = slices.Delete(r.Trail, 0, 1)
		}
		r.Trail = append(r.Trail, ref)
	}
}

type checkpoint struct {
	Offset                               int64
	Checksum                             string
	Records                              restartRecords
	State                                string
	LineAt, SegmentAt, RateAt, RateStart time.Time
	EraCrossed, SawTurnStart             bool
}

func (w *watcher) checkpointPath() string {
	if w.cfg.AccountsFile == "" {
		return ""
	}
	return filepath.Join(filepath.Dir(w.cfg.AccountsFile), "codex-restart.json")
}

func (w *watcher) checkpointKey(ss *sessionState, info os.FileInfo) string {
	dev, ino := fileIdentity(info)
	h := sha256.New()
	fmt.Fprintf(h, "v1|%d|%d|%q|%q|%q|%q|%q", dev, ino, ss.path, ss.uuid, w.cfg.Source, w.cfg.ServerURL, w.cfg.ServerInstance)
	fmt.Fprintf(h, "|%t|%t|%t", w.cfg.ContextPctEnabled, w.cfg.RatePctEnabled, w.cfg.ActivityTrailEnabled)
	return fmt.Sprintf("%x", h.Sum(nil))
}

func (c checkpoint) checksum(boundary [sha256.Size]byte) string {
	c.Checksum = ""
	data, _ := json.Marshal(c)
	return fmt.Sprintf("%x", sha256.Sum256(append(data, boundary[:]...)))
}

func (w *watcher) saveCheckpoints() {
	path := w.checkpointPath()
	if path == "" || (w.auto != nil && w.auto.URLChanged()) {
		return
	}
	entries := map[string]checkpoint{}
	add := func(ss *sessionState, digest [sha256.Size]byte) {
		if ss.offset < minCheckpointSize || len(entries) >= maxPausedSessions {
			return
		}
		for _, reply := range w.replies {
			if reply.Session == ss.uuid {
				return
			}
		}
		d := ss.derived
		c := checkpoint{
			Offset: ss.offset, Records: ss.records, State: d.state,
			LineAt: d.lineAt, SegmentAt: d.segmentAt, RateAt: d.rateAt, RateStart: d.rateStart,
			EraCrossed: d.eraCrossed, SawTurnStart: d.sawTurnStart,
		}
		c.Checksum = c.checksum(digest)
		entries[w.checkpointKey(ss, ss.info)] = c
	}
	for _, ss := range w.sessions {
		if ss.offset >= minCheckpointSize && len(ss.tail) == boundarySize {
			add(ss, sha256.Sum256(ss.tail))
		}
	}
	for i := len(w.paused) - 1; i >= 0; i-- {
		p := w.paused[i]
		add(p.session, p.boundary)
	}
	if len(entries) == 0 {
		return
	}
	old, _ := os.ReadFile(path)
	prior := decodeCheckpoints(old)
	keys := slices.SortedFunc(maps.Keys(prior), func(a, b string) int {
		if order := prior[b].LineAt.Compare(prior[a].LineAt); order != 0 {
			return order
		}
		return cmp.Compare(a, b)
	})
	for _, key := range keys {
		if len(entries) >= maxPausedSessions {
			break
		}
		if _, updated := entries[key]; !updated {
			entries[key] = prior[key]
		}
	}
	data, err := json.Marshal(entries)
	if err != nil {
		return
	}
	if bytes.Equal(old, data) {
		return
	}
	if os.MkdirAll(filepath.Dir(path), 0700) == nil {
		_ = producer.WriteFileAtomic(path, data, 0600)
	}
}

func decodeCheckpoints(data []byte) map[string]checkpoint {
	var entries map[string]checkpoint
	if json.Unmarshal(data, &entries) != nil || len(entries) > maxPausedSessions || entries == nil {
		return map[string]checkpoint{}
	}
	return entries
}

func (w *watcher) restoreCheckpoint(ss *sessionState, info os.FileInfo) {
	if info.Size() < minCheckpointSize || w.checkpointPath() == "" {
		return
	}
	if w.checkpoints == nil {
		data, _ := os.ReadFile(w.checkpointPath())
		w.checkpoints = decodeCheckpoints(data)
	}
	key := w.checkpointKey(ss, info)
	c, ok := w.checkpoints[key]
	delete(w.checkpoints, key)
	if !ok || c.Offset < minCheckpointSize || c.Offset > info.Size() || len(c.Records.Trail) > maxTrailRecords {
		return
	}
	boundary := readBoundary(ss.path, c.Offset)
	if boundary == nil || c.checksum(sha256.Sum256(boundary)) != c.Checksum {
		return
	}
	f, err := os.Open(ss.path)
	if err != nil {
		return
	}
	defer f.Close()
	r := c.Records
	refs := append([]recordRef{r.Message, r.Context, r.Primary, r.Weekly, r.Plan}, r.Trail...)
	slices.SortFunc(refs, func(a, b recordRef) int { return cmp.Compare(a.Start, b.Start) })
	var d derived
	for _, ref := range slices.Compact(refs) {
		if ref == (recordRef{}) {
			continue
		}
		if ref.Start < 0 || ref.Size <= 0 || ref.Size > 16<<20 || ref.Start > c.Offset-ref.Size {
			return
		}
		line := make([]byte, ref.Size)
		if _, err := f.ReadAt(line, ref.Start); err != nil || line[len(line)-1] != '\n' {
			return
		}
		d.foldEvent(line[:len(line)-1], w.cfg.ContextPctEnabled, w.cfg.RatePctEnabled, w.cfg.ActivityTrailEnabled)
	}
	d.state, d.lineAt, d.segmentAt = c.State, c.LineAt, c.SegmentAt
	d.rateAt, d.rateStart = c.RateAt, c.RateStart
	d.eraCrossed, d.sawTurnStart = c.EraCrossed, c.SawTurnStart
	ss.tail = boundary
	ss.offset, ss.records, ss.derived = c.Offset, r, d
	w.bindSession(ss)
}

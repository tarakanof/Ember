package main

import (
	"crypto/sha256"
	"os"
	"slices"
)

const maxPausedSessions = 64

type pausedSession struct {
	session  *sessionState
	boundary [sha256.Size]byte
}

const boundarySize = 4096

func (ss *sessionState) trackBoundary(line []byte) {
	n := min(len(line), boundarySize-1)
	keep := min(len(ss.tail), boundarySize-n-1)
	if cap(ss.tail) < boundarySize {
		ss.tail = append(make([]byte, 0, boundarySize), ss.tail...)
	}
	copy(ss.tail, ss.tail[len(ss.tail)-keep:])
	ss.tail = append(ss.tail[:keep], line[len(line)-n:]...)
	ss.tail = append(ss.tail, '\n')
}

func readBoundary(path string, offset int64) []byte {
	if offset <= 0 {
		return nil
	}
	f, err := os.Open(path)
	if err != nil {
		return nil
	}
	defer f.Close()
	buf := make([]byte, min(offset, boundarySize))
	if _, err := f.ReadAt(buf, offset-int64(len(buf))); err != nil {
		return nil
	}
	return buf
}

func (w *watcher) pause(ss *sessionState) {
	boundary := ss.tail
	ss.tail = nil
	if len(boundary) == 0 {
		return
	}
	ss.post.Reset()
	if len(w.paused) == maxPausedSessions {
		copy(w.paused, w.paused[1:])
		w.paused = w.paused[:maxPausedSessions-1]
	}
	w.paused = append(w.paused, pausedSession{ss, sha256.Sum256(boundary)})
}

func (w *watcher) resume(path string, info os.FileInfo, meta sessionMeta) *sessionState {
	for i, entry := range w.paused {
		ss := entry.session
		if ss.path != path {
			continue
		}
		w.paused = slices.Delete(w.paused, i, i+1)
		boundary := readBoundary(path, ss.offset)
		if ss.uuid != meta.id || !os.SameFile(ss.info, info) || info.Size() < ss.offset ||
			entry.boundary != sha256.Sum256(boundary) {
			return nil
		}
		ss.tail = boundary
		w.bindSession(ss)
		return ss
	}
	return nil
}

//go:build integration

package main

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"sync"
	"testing"
)

type fakeServer struct {
	mu       sync.Mutex
	sessions map[string]StatusRequest
	posts    int
	deletes  int
}

func (f *fakeServer) Handler() http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		f.mu.Lock()
		defer f.mu.Unlock()
		switch r.Method {
		case http.MethodPost:
			var req StatusRequest
			_ = json.Unmarshal(body, &req)
			f.sessions[req.Source+"/"+req.Tool+"/"+req.Session] = req
			f.posts++
			w.WriteHeader(200)
		case http.MethodDelete:
			var req DeleteRequest
			_ = json.Unmarshal(body, &req)
			delete(f.sessions, req.Source+"/"+req.Tool+"/"+req.Session)
			f.deletes++
			w.WriteHeader(204)
		}
	})
}

package main

import (
	"context"
	"fmt"
	"log/slog"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/tarakanof/ember/internal/producer"
)

const httpTimeout = 5 * time.Second

var daemonFailLog = producer.NewFailureLogger(time.Minute)

func runDaemon() {
	producer.StartDaemonLog("ember-codex-producer")
	cfg, err := loadConfig()
	if err != nil || cfg.Source == "" || (cfg.ServerURL == "" && !cfg.ServerAuto) {
		fmt.Fprintln(os.Stderr, "codex producer: EMBER_SOURCE/EMBER_SERVER_URL not set; nothing to do")
		os.Exit(0)
	}
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()
	home, _ := os.UserHomeDir()
	producer.RemoveMarkers(cfg.StateDir, "codex")
	auto, ok := producer.DaemonServer(ctx, home, cfg.ServerURL, cfg.ServerAuto, cfg.ServerInstance)
	if !ok {
		return
	}
	if auto != nil {
		cfg.ServerURL = auto.URL()
	}
	w := newWatcher(cfg)
	w.auto = auto
	var as *appServer
	if cfg.AppServerEnabled {
		as = newAppServer(cfg)
		go as.run(ctx)
	}
	client := producer.NewClient(cfg.ServerURL, cfg.Token, httpTimeout).WithAutoServer(auto)
	if path, err := producer.LinkStatusPath("codex-producer"); err == nil {
		client.WithLinkStatus(producer.NewLinkStatus(path))
	}

	ticker := time.NewTicker(time.Duration(cfg.PollIntervalMs) * time.Millisecond)
	defer ticker.Stop()
	for {
		runOnce(ctx, w, as, client)
		select {
		case <-ctx.Done():
			shutdown(w)
			return
		case <-ticker.C:
		}
	}
}

func shutdown(w *watcher) {
	w.history.save(w.now())
	w.saveCheckpoints()
}

func cycle(w *watcher, as *appServer) (posts []producer.StatusRequest, deletes []producer.DeleteRequest, usages []producer.UsageRequest) {
	acct, since, switched := w.observeAccount(w.now())
	var ap apTick
	if as != nil {
		if switched {
			as.dropRateBefore(since)
		}
		ap = as.tick()
	}
	w.owned, w.pending, w.rateExtra = ap.owned, ap.pending, ap.rate
	posts, deletes, usages = w.tickWith(acct)
	posts = append(ap.posts, posts...)
	deletes = append(deletes, ap.deletes...)
	for _, id := range ap.released {
		if !w.posted(id) {
			deletes = append(deletes, producer.DeleteRequest{Source: w.cfg.Source, Tool: "codex", Session: id})
		}
	}
	for _, id := range w.handedOver {
		if !ap.held[id] {
			deletes = append(deletes, producer.DeleteRequest{Source: w.cfg.Source, Tool: "codex", Session: id})
		}
	}
	seen := map[string]bool{}
	uniq := deletes[:0]
	for _, d := range deletes {
		if !seen[d.Session] {
			seen[d.Session] = true
			uniq = append(uniq, d)
		}
	}
	return posts, uniq, usages
}

func runOnce(ctx context.Context, w *watcher, as *appServer, client *producer.Client) {
	posts, deletes, usages := cycle(w, as)
	for _, req := range posts {
		if err := client.Post(ctx, req); err != nil {
			daemonFailLog.Warn(slog.Default(), "codex_post", "status POST failed", "err", err)
		}
	}
	for _, req := range deletes {
		if err := client.Delete(ctx, req); err != nil {
			daemonFailLog.Warn(slog.Default(), "codex_delete", "status DELETE failed", "err", err)
		}
	}
	for _, u := range usages {
		if err := client.Usage(ctx, u); err != nil {
			daemonFailLog.Warn(slog.Default(), "codex_usage", "usage POST failed", "err", err)
		}
	}
	w.sendReplies(ctx, client)
}

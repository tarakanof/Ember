package main

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"time"

	_ "modernc.org/sqlite"
)

var (
	errNoDatabase    = errors.New("no T3 Code database")
	errUnknownSchema = errors.New("unrecognised T3 Code schema")
)

type thread struct {
	ID              string
	Title           string
	Schema          int
	Status          string
	Active          string
	HoldsCompletion bool
	SoftPending     bool
	Dismissed       bool
	SideChat        bool
	PendingKind     string
	LastError       string
	Archived        bool
	// Not updated_at: settling, renaming and archiving bump it.
	ChangedAt time.Time
}

type snapshot struct {
	Schema    int
	Migration int
	Threads   []thread
}

func readSnapshot(ctx context.Context, home string) (snapshot, error) {
	r := &storeReader{}
	defer r.Close()
	return r.Read(ctx, home)
}

const fullReadEvery = 5 * time.Minute

type readScope struct {
	now   time.Time
	since time.Time
	keep  []string
}

func (s readScope) all() bool { return s.since.IsZero() }

type stmtCache struct {
	conn  *sql.Conn
	stmts map[string]*sql.Stmt
}

func (c *stmtCache) stmt(ctx context.Context, query string) (*sql.Stmt, error) {
	if s, ok := c.stmts[query]; ok {
		return s, nil
	}
	s, err := c.conn.PrepareContext(ctx, query)
	if err != nil {
		return nil, err
	}
	c.stmts[query] = s
	return s, nil
}

func (c *stmtCache) QueryContext(ctx context.Context, query string, args ...any) (*sql.Rows, error) {
	s, err := c.stmt(ctx, query)
	if err != nil {
		return nil, err
	}
	return s.QueryContext(ctx, args...)
}

func (c *stmtCache) Close() {
	for _, s := range c.stmts {
		s.Close()
	}
	c.conn.Close()
}

type storeReader struct {
	emptyPrompts *emptyPromptRange
	path         string
	info         os.FileInfo
	db           *sql.DB
	conn         *stmtCache

	version   int64
	cached    *snapshot
	scope     readScope
	primed    bool
	migration int
	fullAt    time.Time
}

func (r *storeReader) Read(ctx context.Context, home string) (snapshot, error) {
	return r.ReadScoped(ctx, home, readScope{})
}

func (r *storeReader) ReadScoped(ctx context.Context, home string, scope readScope) (snapshot, error) {
	dir := filepath.Join(home, "userdata")
	v1, v2 := filepath.Join(dir, "state.sqlite"), filepath.Join(dir, "statev2.sqlite")
	m1, ok1 := dbModTime(v1)
	m2, ok2 := dbModTime(v2)
	switch {
	case ok2 && (!ok1 || !m1.After(m2)):
		return r.readWith(ctx, v2, 2, v2Query, scope)
	case ok1:
		return r.readWith(ctx, v1, 1, v1Query, scope)
	}
	r.Close()
	return snapshot{}, errNoDatabase
}

func (r *storeReader) Close() {
	r.emptyPrompts = nil
	if r.conn != nil {
		r.conn.Close()
	}
	if r.db != nil {
		r.db.Close()
	}
	r.db, r.conn, r.path, r.info, r.cached, r.primed = nil, nil, "", nil, nil, false
}

func (r *storeReader) handle(ctx context.Context, path string) (*stmtCache, error) {
	info, err := os.Stat(path)
	if err != nil {
		r.Close()
		return nil, err
	}
	if r.db != nil && (r.path != path || !os.SameFile(r.info, info)) {
		r.Close()
	}
	if r.db == nil {
		db, err := openReadOnly(path)
		if err != nil {
			return nil, err
		}
		conn, err := db.Conn(ctx)
		if err != nil {
			db.Close()
			return nil, err
		}
		r.db, r.conn, r.path, r.info = db, &stmtCache{conn: conn, stmts: map[string]*sql.Stmt{}}, path, info
	}
	return r.conn, nil
}

func dbModTime(path string) (time.Time, bool) {
	info, err := os.Stat(path)
	if err != nil || info.IsDir() {
		return time.Time{}, false
	}
	m := info.ModTime()
	if wal, err := os.Stat(path + "-wal"); err == nil && wal.ModTime().After(m) {
		m = wal.ModTime()
	}
	return m, true
}

var (
	v1Tables = []string{"projection_threads", "projection_thread_sessions"}
	v2Tables = []string{
		"orchestration_v2_projection_threads", "orchestration_v2_projection_runs",
		"orchestration_v2_projection_runtime_requests", "orchestration_v2_projection_provider_sessions",
		"orchestration_v2_projection_provider_session_bindings", "orchestration_v2_projection_turn_items",
		"orchestration_v2_projection_provider_threads",
	}
	v2AwarenessTables = append(append([]string(nil), v2Tables...),
		"orchestration_v2_projection_messages", "orchestration_v2_projection_subagents")
)

type schemaQuery func(migration int, hasRecoveryIndex bool, scope readScope) (tables []string, query string, args []any)

func v1Query(int, bool, readScope) ([]string, string, []any) { return v1Tables, queryV1, nil }

func v2Query(migration int, hasRecoveryIndex bool, scope readScope) ([]string, string, []any) {
	if migration >= t3AwarenessMigration {
		if scope.all() {
			return v2AwarenessTables, queryV2, nil
		}
		keep, _ := json.Marshal(append([]string{}, scope.keep...))
		since := scope.since.Add(-time.Second).UTC().Format(t3StampLayout)
		query := queryV2Scoped
		if hasRecoveryIndex {
			query = queryV2ScopedRecovery
		}
		return v2AwarenessTables, query, []any{string(keep), since}
	}
	gate := 0
	if migration >= t3PendingSemanticsMigration {
		gate = 1
	}
	return v2Tables, queryV2Legacy, []any{gate}
}

func (r *storeReader) readWith(ctx context.Context, path string, schema int, pick schemaQuery, scope readScope) (snapshot, error) {
	conn, err := r.handle(ctx, path)
	if err != nil {
		return snapshot{}, err
	}
	var version int64
	if err := scanOne(ctx, conn, `PRAGMA data_version`, nil, &version); err != nil {
		r.Close()
		return snapshot{}, fmt.Errorf("read %s: %w", filepath.Base(path), err)
	}
	if !r.primed || scope.now.Sub(r.fullAt) >= fullReadEvery {
		scope = readScope{now: scope.now}
	}
	if r.cached != nil && version == r.version && covers(r.scope, scope, r.cached.Threads) {
		if scope.all() {
			r.fullAt = scope.now
		}
		return *r.cached, nil
	}
	r.cached = nil
	snap, err := readTables(ctx, conn, path, schema, pick, scope)
	if err == nil && !scope.all() && snap.Migration != r.migration {
		scope = readScope{now: scope.now}
		snap, err = readTables(ctx, conn, path, schema, pick, scope)
	}
	if err != nil {
		if !errors.Is(err, errUnknownSchema) {
			r.Close()
		}
		return snap, err
	}
	if scope.all() {
		r.primed, r.migration, r.fullAt = true, snap.Migration, scope.now
	}
	r.version, r.scope, r.cached = version, scope, &snap
	return snap, nil
}

func covers(had, want readScope, threads []thread) bool {
	if had.all() {
		return true
	}
	if want.all() || want.since.Before(had.since) {
		return false
	}
	known := make(map[string]bool, len(had.keep)+len(threads))
	for _, id := range had.keep {
		known[id] = true
	}
	for _, th := range threads {
		known[th.ID] = true
	}
	for _, id := range want.keep {
		if !known[id] {
			return false
		}
	}
	return true
}

type querier interface {
	QueryContext(ctx context.Context, query string, args ...any) (*sql.Rows, error)
}

func scanOne(ctx context.Context, db querier, query string, args []any, dest any) error {
	rows, err := db.QueryContext(ctx, query, args...)
	if err != nil {
		return err
	}
	defer rows.Close()
	if !rows.Next() {
		return errors.Join(rows.Err(), sql.ErrNoRows)
	}
	return rows.Scan(dest)
}

var schemaNamesArg = func() string {
	b, _ := json.Marshal(append(append([]string{recoveryIndex}, v1Tables...), v2AwarenessTables...))
	return string(b)
}()

func schemaNames(ctx context.Context, db querier) (map[string]bool, error) {
	rows, err := db.QueryContext(ctx, `SELECT name FROM sqlite_master WHERE name IN (SELECT value FROM json_each(?1))`, schemaNamesArg)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	names := map[string]bool{}
	for rows.Next() {
		var name string
		if err := rows.Scan(&name); err != nil {
			return nil, err
		}
		names[name] = true
	}
	return names, rows.Err()
}

func readTables(ctx context.Context, db querier, path string, schema int, pick schemaQuery, scope readScope) (snapshot, error) {
	snap := snapshot{Schema: schema}
	var mig sql.NullInt64
	if err := scanOne(ctx, db, `SELECT max(migration_id) FROM effect_sql_migrations`, nil, &mig); err == nil {
		snap.Migration = int(mig.Int64)
	}
	names, err := schemaNames(ctx, db)
	if err != nil {
		return snapshot{}, fmt.Errorf("read %s: %w", filepath.Base(path), err)
	}
	tables, query, args := pick(snap.Migration, names[recoveryIndex], scope)
	for _, tbl := range tables {
		if !names[tbl] {
			return snapshot{}, fmt.Errorf("%w: %s has no %s", errUnknownSchema, filepath.Base(path), tbl)
		}
	}
	rows, err := db.QueryContext(ctx, query, args...)
	if err != nil {
		if strings.Contains(err.Error(), "no such column") || strings.Contains(err.Error(), "no such table") {
			return snapshot{}, fmt.Errorf("%w: %v", errUnknownSchema, err)
		}
		return snapshot{}, fmt.Errorf("query %s: %w", filepath.Base(path), err)
	}
	defer rows.Close()
	for rows.Next() {
		var (
			id, title                          string
			status, pending, lastErr, archived sql.NullString
			stamps                             [3]sql.NullString
			active                             sql.NullString
			holds, soft, dismissed, side       sql.NullInt64
		)
		if err := rows.Scan(&id, &title, &status, &pending, &lastErr, &archived, &stamps[0], &stamps[1], &stamps[2], &active, &holds, &soft, &dismissed, &side); err != nil {
			return snapshot{}, fmt.Errorf("scan %s: %w", filepath.Base(path), err)
		}
		th := thread{
			ID: id, Title: title, Schema: schema,
			Status: status.String, PendingKind: pending.String, LastError: lastErr.String,
			Archived: archived.Valid && archived.String != "",
			Active:   active.String, HoldsCompletion: holds.Int64 != 0, SoftPending: soft.Int64 != 0,
			Dismissed: dismissed.Int64 != 0, SideChat: side.Int64 != 0,
		}
		for _, s := range stamps {
			if t, ok := parseStamp(s.String); ok && t.After(th.ChangedAt) {
				th.ChangedAt = t
			}
		}
		snap.Threads = append(snap.Threads, th)
	}
	return snap, rows.Err()
}

// mode=ro still reads the live WAL (immutable=1 would not).
func openReadOnly(path string) (*sql.DB, error) {
	u := url.URL{Scheme: "file", Path: path, RawQuery: "mode=ro&_pragma=busy_timeout(2000)&_pragma=query_only(1)&_pragma=temp_store(2)"}
	db, err := sql.Open("sqlite", u.String())
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(1)
	return db, nil
}

const queryV1 = `
SELECT
  t.thread_id,
  t.title,
  s.status,
  CASE
    WHEN t.pending_approval_count > 0 THEN 'approval'
    WHEN t.pending_user_input_count > 0 THEN 'user_input'
  END,
  s.last_error,
  t.archived_at,
  s.updated_at,
  NULL,
  NULL,
  NULL,
  0,
  0,
  0,
  0
FROM projection_threads t
LEFT JOIN projection_thread_sessions s ON s.thread_id = t.thread_id
WHERE t.deleted_at IS NULL`

const t3PendingSemanticsMigration = 63

const queryV2Legacy = `
WITH secret AS (
  SELECT thread_id, node_id, stamp FROM (
    SELECT s.thread_id, s.node_id,
      COALESCE(json_extract(s.payload_json, '$.startedAt'), s.updated_at) AS stamp,
      row_number() OVER (PARTITION BY s.thread_id ORDER BY s.updated_at DESC, s.turn_item_id DESC) AS rn
    FROM orchestration_v2_projection_runs r
    CROSS JOIN orchestration_v2_projection_turn_items s
    WHERE r.status IN ('queued', 'preparing', 'starting', 'running', 'waiting') AND r.status <> 'queued'
      AND s.thread_id = r.thread_id AND s.run_id = r.run_id
      AND s.type = 'secret_request' AND s.status = 'waiting')
  WHERE rn = 1)
SELECT
  t.thread_id,
  t.title,
  presented.status,
  COALESCE(
    CASE WHEN secret.thread_id IS NOT NULL THEN 'user_input' END,
    (SELECT q.kind FROM orchestration_v2_projection_runtime_requests q
      WHERE q.thread_id = t.thread_id AND q.status = 'pending' AND q.kind <> 'auth_refresh'
      ORDER BY q.created_at DESC, q.runtime_request_id DESC LIMIT 1)),
  COALESCE(
    (SELECT json_extract(ps.payload_json, '$.lastError') FROM orchestration_v2_projection_provider_session_bindings b
      -- CROSS JOIN keeps bindings outermost: one provider instance can hold every session.
      CROSS JOIN orchestration_v2_projection_provider_sessions ps
        ON ps.provider_session_id = b.provider_session_id
      WHERE b.thread_id = t.thread_id AND ps.provider_instance_id = t.provider_instance_id
      ORDER BY ps.updated_at DESC, ps.provider_session_id DESC LIMIT 1),
    (SELECT json_extract(i.payload_json, '$.failure.message') FROM orchestration_v2_projection_turn_items i
      WHERE presented.status = 'failed' AND i.run_id = presented.run_id AND i.thread_id = t.thread_id
        AND i.type = 'error' AND i.status = 'failed'
        AND i.node_id IS json_extract(presented.payload_json, '$.rootNodeId')
      ORDER BY i.updated_at DESC, i.ordinal DESC, i.turn_item_id DESC LIMIT 1)),
  COALESCE(t.archived_at, json_extract(t.payload_json, '$.archivedAt')),
  presented.requested_at,
  presented.completed_at,
  COALESCE(
    secret.stamp,
    (SELECT max(q.created_at) FROM orchestration_v2_projection_runtime_requests q
      WHERE q.thread_id = t.thread_id AND q.status = 'pending' AND q.kind <> 'auth_refresh')),
  (SELECT a.status FROM orchestration_v2_projection_runs a
    WHERE a.thread_id = t.thread_id AND a.status IN ('preparing', 'starting', 'running', 'waiting')
    ORDER BY a.ordinal DESC, a.run_id DESC LIMIT 1),
  CASE WHEN presented.status = 'completed' AND (
    EXISTS (SELECT 1 FROM orchestration_v2_projection_provider_threads pt,
        json_each(pt.payload_json, '$.pendingBackgroundTasks') task
      -- The payload's activeProviderThreadId, as T3 decodes it (the
      -- active_provider_thread_id column is not what T3's shell reads).
      WHERE pt.thread_id = t.thread_id
        AND (json_extract(t.payload_json, '$.activeProviderThreadId') IS NULL
          OR pt.provider_thread_id = json_extract(t.payload_json, '$.activeProviderThreadId'))
        AND length(COALESCE(json_extract(task.value, '$.taskId'), '')) > 0
        AND json_extract(task.value, '$.kind') IS NOT 'command')
    OR EXISTS (SELECT 1 FROM orchestration_v2_projection_turn_items i
      LEFT JOIN orchestration_v2_projection_runs ir ON ir.run_id = i.run_id
      -- T3's turn_items_recovery_idx is partial on exactly this type list and
      -- status list; SQLite only uses it when the WHERE repeats them verbatim,
      -- else it scans every item of every completed thread (~0.5 s per poll
      -- on 600k items). command_execution never holds, so exclude it after.
      WHERE i.thread_id = t.thread_id
        AND i.type IN ('command_execution', 'dynamic_tool', 'subagent') AND i.type <> 'command_execution'
        AND i.status IN ('pending', 'running', 'waiting')
        AND NOT (i.type = 'dynamic_tool' AND json_type(i.payload_json, '$.input.persistent') IS 'true')
        AND (i.run_id IS NULL OR ir.status <> 'rolled_back'))
    OR EXISTS (SELECT 1 FROM json_each(t.payload_json, '$.pullRequests') pr
      WHERE json_extract(pr.value, '$.watch') IS NOT NULL
        AND json_extract(pr.value, '$.source') IS NOT 'stack-dismissed')
  ) THEN 1 ELSE 0 END,
  CASE WHEN ?1 = 0 OR secret.thread_id IS NOT NULL THEN 0 ELSE COALESCE(
    (SELECT json_extract(q.payload_json, '$.responseCapability.type') IS 'message'
      FROM orchestration_v2_projection_runtime_requests q
      WHERE q.thread_id = t.thread_id AND q.status = 'pending' AND q.kind <> 'auth_refresh'
      ORDER BY q.created_at DESC, q.runtime_request_id DESC LIMIT 1), 0) END,
  CASE WHEN ?1 = 1 AND json_extract(t.payload_json, '$.settledOverride') IS 'settled' THEN 1 ELSE 0 END,
  0
FROM orchestration_v2_projection_threads t
LEFT JOIN orchestration_v2_projection_runs presented ON presented.run_id = (
  SELECT c.run_id FROM orchestration_v2_projection_runs c
  WHERE c.thread_id = t.thread_id
    AND NOT (c.status = 'queued' AND json_extract(c.payload_json, '$.queueHeld') IS 1)
  ORDER BY c.ordinal DESC, c.run_id DESC LIMIT 1)
LEFT JOIN secret ON secret.thread_id = t.thread_id AND secret.node_id IS NOT NULL
  AND NOT COALESCE((SELECT (?1 = 0 OR json_extract(q.payload_json, '$.responseCapability.type') IS NOT 'message')
    FROM orchestration_v2_projection_runtime_requests q
    WHERE q.thread_id = t.thread_id AND q.status = 'pending'
    ORDER BY q.created_at DESC, q.runtime_request_id DESC LIMIT 1), 0)
WHERE t.deleted_at IS NULL
  AND json_extract(t.payload_json, '$.lineage.relationshipToParent') IS NOT 'subagent'`

func parseStamp(s string) (time.Time, bool) {
	if s == "" {
		return time.Time{}, false
	}
	t, err := time.Parse(time.RFC3339Nano, s)
	if err != nil {
		return time.Time{}, false
	}
	return t.UTC(), true
}

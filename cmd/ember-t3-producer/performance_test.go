package main

import (
	"testing"
	"time"
)

func BenchmarkT3Reads(b *testing.B) {
	home := b.TempDir()
	makeDB(b, home, "statev2.sqlite", "schema_v2.sql",
		`INSERT INTO effect_sql_migrations(migration_id,name) VALUES(185,'x')`,
		`WITH RECURSIVE n(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM n WHERE i<1100)
 INSERT INTO orchestration_v2_projection_threads(thread_id,project_id,title,default_provider,runtime_mode,interaction_mode,created_at,updated_at,payload_json)
 SELECT 't'||i,'p','thread','codex','full-access','default','x','x',json_object('text',printf('%02048d',i)) FROM n`,
		`INSERT INTO orchestration_v2_projection_runs(run_id,thread_id,ordinal,provider,status,requested_at,completed_at,payload_json)
 SELECT 'r'||thread_id,thread_id,1,'codex','completed','2026-11-01T10:01:00.000Z','2026-11-01T10:02:00.000Z',payload_json FROM orchestration_v2_projection_threads`)
	b.Run("full", func(b *testing.B) {
		for b.Loop() {
			s, err := readSnapshot(b.Context(), home)
			if err != nil || len(s.Threads) != 1100 {
				b.Fatal(err, len(s.Threads))
			}
		}
	})
	b.Run("idlePrompts", func(b *testing.B) {
		r := storeReader{}
		defer r.Close()
		cursor := replyCursor{At: time.Now().UTC().Format(t3StampLayout)}
		for b.Loop() {
			p, err := r.prompts(b.Context(), home, cursor, 100)
			if err != nil || len(p) != 0 {
				b.Fatal(err)
			}
		}
	})
}

func TestPromptCacheAllowsRewindAndClearsOnClose(t *testing.T) {
	home := seedPrompts(t)
	r := storeReader{}
	defer r.Close()
	cursor := replyCursor{At: "2026-10-29T09:09:00.000Z", ID: "m6"}
	batch, err := r.prompts(t.Context(), home, cursor, 100)
	if err != nil || len(batch) != 0 || r.emptyPrompts == nil {
		t.Fatal(err, batch)
	}
	batch, err = r.prompts(t.Context(), home, replyCursor{At: "2026-10-29T09:00:00.000Z"}, 100)
	if err != nil || len(batch) == 0 || batch[0].ID != "m1" {
		t.Fatal(err, batch)
	}
	r.Close()
	if r.emptyPrompts != nil {
		t.Fatal("cached prompt range survived close")
	}
}

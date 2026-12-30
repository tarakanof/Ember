package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/tarakanof/ember/internal/producer"
)

func TestLoadConfig_TokenEnvFallback(t *testing.T) {
	t.Setenv("EMBER_TOKEN", "from-env")
	dir := t.TempDir()
	t.Setenv("HOME", dir)
	cfg, err := loadConfig()
	if err != nil {
		t.Fatal(err)
	}
	if cfg.Token != "from-env" {
		t.Errorf("Token = %q, want from-env", cfg.Token)
	}
}

func TestLoadConfig_DefaultTimings(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("HOME", dir)
	cfg, err := loadConfig()
	if err != nil {
		t.Fatal(err)
	}
	if cfg.HeartbeatTTLHours != 6 {
		t.Errorf("HeartbeatTTLHours = %d, want 6", cfg.HeartbeatTTLHours)
	}
	if cfg.HookTimeoutMs != 500 {
		t.Errorf("HookTimeoutMs = %d, want 500", cfg.HookTimeoutMs)
	}
}

func TestLoadConfig_G3Fields(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("HOME", dir)
	envDir := filepath.Join(dir, ".config", "ember")
	if err := os.MkdirAll(envDir, 0o755); err != nil {
		t.Fatal(err)
	}
	content := "EMBER_SOURCE_COLOR=#aa66ff\nEMBER_CONTEXT_PCT_ENABLED=false\n"
	if err := os.WriteFile(filepath.Join(envDir, "producer.env"), []byte(content), 0o600); err != nil {
		t.Fatal(err)
	}
	cfg, err := loadConfig()
	if err != nil {
		t.Fatal(err)
	}
	if cfg.SourceColor != "#aa66ff" {
		t.Errorf("SourceColor = %q, want #aa66ff", cfg.SourceColor)
	}
	if cfg.ContextPctEnabled != false {
		t.Errorf("ContextPctEnabled = %v, want false", cfg.ContextPctEnabled)
	}
}

func TestLoadConfig_ToggleDefaults(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("HOME", dir)
	envDir := filepath.Join(dir, ".config", "ember")
	if err := os.MkdirAll(envDir, 0o755); err != nil {
		t.Fatal(err)
	}
	content := "EMBER_SOURCE=x\n"
	if err := os.WriteFile(filepath.Join(envDir, "producer.env"), []byte(content), 0o600); err != nil {
		t.Fatal(err)
	}
	cfg, err := loadConfig()
	if err != nil {
		t.Fatal(err)
	}
	for _, c := range []struct {
		name      string
		got, want bool
	}{
		{"ContextPctEnabled", cfg.ContextPctEnabled, true},
		{"ActivityDetailEnabled", cfg.ActivityDetailEnabled, true},
		{"ActivityTrailEnabled", cfg.ActivityTrailEnabled, true},
		{"SourceCardEnabled", cfg.SourceCardEnabled, true},
		{"SessionBarEnabled", cfg.SessionBarEnabled, true},
		{"ContextNumberEnabled", cfg.ContextNumberEnabled, false},
		{"RateBottomBarEnabled", cfg.RateBottomBarEnabled, false},
		{"RateResetEnabled", cfg.RateResetEnabled, false},
	} {
		if c.got != c.want {
			t.Errorf("%s = %v, want %v", c.name, c.got, c.want)
		}
	}
}

func TestLoadConfig_RateResetOn(t *testing.T) {
	home := t.TempDir()
	t.Setenv("HOME", home)
	cfgDir := filepath.Join(home, ".config", "ember")
	if err := os.MkdirAll(cfgDir, 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(cfgDir, "producer.env"),
		[]byte("EMBER_SOURCE=mbp\nEMBER_RATE_RESET=true\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	cfg, _ := loadConfig()
	if !cfg.RateResetEnabled {
		t.Error("=true should enable")
	}
}

func TestLoadConfig_SourceDefaultsFromHostOnPlaceholder(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("HOME", dir)
	envDir := filepath.Join(dir, ".config", "ember")
	if err := os.MkdirAll(envDir, 0o755); err != nil {
		t.Fatal(err)
	}
	write := func(body string) {
		if err := os.WriteFile(filepath.Join(envDir, "producer.env"), []byte(body), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	defer producer.SetHostNameForTest("Dmitrys-MacBook-Pro")()
	write("EMBER_SOURCE=set-me-to-this-laptop-id\n")
	cfg, _ := loadConfig()
	if want := "mbp"; cfg.Source != want {
		t.Errorf("placeholder: Source = %q, want host default %q", cfg.Source, want)
	}
	write("EMBER_SOURCE=m5\n")
	cfg, _ = loadConfig()
	if cfg.Source != "m5" {
		t.Errorf("explicit: Source = %q, want m5", cfg.Source)
	}
}

func TestConfigLogValueRedactsTokenAndListsToggles(t *testing.T) {
	cfg := Config{Common: producer.Common{Token: "super-secret"}}
	s := cfg.LogValue().String()
	if strings.Contains(s, "super-secret") || !strings.Contains(s, "token=set") {
		t.Fatalf("LogValue = %s", s)
	}
	for _, k := range []string{"source_card_enabled", "context_pct_enabled", "rate_reset_enabled"} {
		if !strings.Contains(s, k) {
			t.Errorf("LogValue missing %s: %s", k, s)
		}
	}
}

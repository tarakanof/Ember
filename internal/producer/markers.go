package producer

import (
	"encoding/json"
	"os"
	"path/filepath"
)

func RemoveMarkers(dir, tool string) {
	entries, err := os.ReadDir(dir)
	if err != nil {
		return
	}
	for _, e := range entries {
		if !e.Type().IsRegular() || filepath.Ext(e.Name()) != ".json" {
			continue
		}
		path := filepath.Join(dir, e.Name())
		body, err := os.ReadFile(path)
		if err != nil {
			continue
		}
		var m struct {
			Tool string `json:"tool"`
		}
		if json.Unmarshal(body, &m) == nil && m.Tool == tool {
			_ = os.Remove(path)
		}
	}
}

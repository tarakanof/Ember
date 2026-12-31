//go:build !darwin && !linux

package main

import (
	"os"
	"time"
)

func changeTime(os.FileInfo) time.Time { return time.Time{} }

func fileIdentity(os.FileInfo) (uint64, uint64) { return 0, 0 }

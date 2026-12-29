package main

import (
	"bufio"
	"errors"
	"io"
	"os"

	"github.com/tarakanof/ember/internal/producer"
)

const lineBufferSize = 64 << 10

func eachNewLine(path string, offset int64, fold func(line []byte)) (int64, error) {
	f, err := os.Open(path)
	if err != nil {
		return offset, err
	}
	defer f.Close()
	if _, err := f.Seek(offset, io.SeekStart); err != nil {
		return offset, err
	}
	return foldLines(f, offset, fold)
}

func foldLines(r io.Reader, offset int64, fold func(line []byte)) (int64, error) {
	br := bufio.NewReaderSize(r, lineBufferSize)
	var long []byte
	for {
		chunk, err := br.ReadSlice('\n')
		if errors.Is(err, bufio.ErrBufferFull) {
			long = append(long, chunk...)
			continue
		}
		if errors.Is(err, io.EOF) {
			return offset, nil
		}
		if err != nil {
			return offset, err
		}
		line := chunk
		if len(long) > 0 {
			long = append(long, chunk...)
			line = long
		}
		offset += int64(len(line))
		fold(line[:len(line)-1])
		long = long[:0]
	}
}

func buildStatusRequest(cfg Config, uuid string, d derived) producer.StatusRequest {
	req := cfg.StatusRequest("codex", uuid, d.state)
	req.Message = d.message
	req.Activity = d.activity
	req.ContextPct = d.contextPct
	req.RateWindowPct = d.rateWindowPct
	req.RateResetAt = d.rateResetAt
	cfg.Gauges.Apply(&req)
	return req
}

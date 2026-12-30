package main

import (
	"bufio"
	"context"
	"encoding/base64"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"

	"github.com/rodrigogaraujo/lanhop/internal/sharer"
)

func handyTransfer(host, directory string, log io.Writer) sharer.Prepare {
	return func(ctx context.Context, text string, ready func()) {
		allowed := func() bool { _, err := os.Stat(filepath.Join(directory, "clipboard")); return os.IsNotExist(err) }
		if !allowed() || len(text) > 1<<20 || strings.ContainsRune(text, 0) {
			return
		}
		cmd := exec.CommandContext(ctx, "/usr/bin/ssh", "-T", "-oBatchMode=yes", "-oStrictHostKeyChecking=yes", "-oConnectTimeout=3", host, "python3 ~/.local/lib/desk-clipboard/handy.py")
		cmd.Stdin = strings.NewReader(base64.StdEncoding.EncodeToString([]byte(text)) + "\n")
		pipe, err := cmd.StdoutPipe()
		if err != nil {
			return
		}
		if cmd.Start() != nil {
			fmt.Fprintln(log, "Handy clipboard connection unavailable")
			return
		}
		defer cmd.Wait()
		line, err := bufio.NewReader(pipe).ReadString('\n')
		if err != nil || line != "READY\n" {
			fmt.Fprintln(log, "Handy clipboard was not confirmed")
			return
		}
		if ctx.Err() == nil && allowed() {
			ready()
		}
		// Let the focused application request the selection before closing SSH.
		select {
		case <-ctx.Done():
		case <-time.After(400 * time.Millisecond):
		}
	}
}

//go:build linux

// Linux cross-compiled build has no GTK/cgo dependency: runs as a lightweight
// background daemon (systemd user service), with full CLI control available.
// To build a GTK tray on Linux, install libgtk-3-dev and build natively with
// the tray_gtk.go variant or use `coolbar <command>` from cron/systemd.
package main

import (
	"fmt"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/xmgzxmgz/CoolBar-mac/internal/ble"
	"github.com/xmgzxmgz/CoolBar-mac/internal/drivers"
)

func runTray() {
	fmt.Println("CoolBar Linux daemon started (use `coolbar <command>` for control)")
	sig := make(chan os.Signal, 1)
	signal.Notify(sig, syscall.SIGINT, syscall.SIGTERM)

	var drv drivers.Driver
	var target string
	var standby bool
	var saved drivers.Action
	stopTemp := 2.0
	deadline := time.Time{}

	ticker := time.NewTicker(2 * time.Second)
	defer ticker.Stop()
	for {
		select {
		case <-sig:
			fmt.Println("CoolBar stopped")
			return
		case <-ticker.C:
			if drv == nil {
				list, err := ble.Scan(2 * time.Second)
				if err != nil { continue }
				for _, d := range list { if d.Driver != nil { drv, target = d.Driver, d.Address; break } }
				if drv == nil { continue }
			}
			st, err := ble.Perform(drv, "", target, 8*time.Second)
			if err != nil { continue }
			fmt.Printf("[CoolBar] %s: %s\n", drv.Name(), st.String())
			if !deadline.IsZero() && time.Now().After(deadline) {
				deadline = time.Time{}
				_, _ = ble.Perform(drv, drivers.ActionStandby, target, 8*time.Second)
				standby = true
				continue
			}
			if st.Cold != nil && *st.Cold <= stopTemp && !standby {
				_, _ = ble.Perform(drv, drivers.ActionStandby, target, 8*time.Second)
				standby = true
				fmt.Println("[CoolBar] 防冷凝自动停机")
			} else if st.Cold != nil && *st.Cold >= stopTemp+3 && standby && saved != "" {
				_, _ = ble.Perform(drv, saved, target, 8*time.Second)
				standby = false
				fmt.Println("[CoolBar] 恢复制冷")
			}
		}
	}
}

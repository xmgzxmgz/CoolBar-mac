// Package ble provides cross-platform BLE transport via tinygo.org/x/bluetooth
// (WinRT on Windows, BlueZ on Linux, CoreBluetooth on macOS).
package ble

import (
	"fmt"
	"strings"
	"sync"
	"time"

	"github.com/xmgzxmgz/CoolBar-mac/internal/drivers"
	"tinygo.org/x/bluetooth"
)

type Device struct {
	Name      string
	Address   string
	RSSI      int16
	Driver    drivers.Driver
	Services  []string
	addr      bluetooth.Address
}

func (d Device) String() string {
	name := d.Driver.Name()
	if name == "" { name = "未支持" }
	return fmt.Sprintf("%s · %s [%d dBm] (%s)", d.Name, name, d.RSSI, d.Address)
}

func adapter() *bluetooth.Adapter {
	return bluetooth.DefaultAdapter
}

// Scan discovers nearby cooler candidates during the given duration.
func Scan(duration time.Duration) ([]Device, error) {
	a := adapter()
	if err := a.Enable(); err != nil { return nil, fmt.Errorf("启用蓝牙失败: %w", err) }
	var mu sync.Mutex
	found := map[string]Device{}
	scanDone := make(chan error, 1)
	go func() {
		scanDone <- a.Scan(func(_ *bluetooth.Adapter, sr bluetooth.ScanResult) {
			name := sr.LocalName()
			var svcs []string
			for _, u := range sr.ServiceUUIDs() { svcs = append(svcs, u.String()) }
			var mfg []byte
			for _, m := range sr.ManufacturerData() { mfg = append(mfg, m.Data...) }
			drv := drivers.Match(name, svcs, mfg)
			if drv == nil && !drivers.LooksLikeCooler(name) { return }
			addr := sr.Address.String()
			mu.Lock()
			found[addr] = Device{Name: name, Address: addr, RSSI: sr.RSSI,
				Driver: drv, Services: svcs, addr: sr.Address}
			mu.Unlock()
		})
	}()
	time.Sleep(duration)
	_ = a.StopScan()
	<-scanDone
	mu.Lock()
	defer mu.Unlock()
	out := make([]Device, 0, len(found))
	for _, d := range found { out = append(out, d) }
	return out, nil
}

// Perform runs one short BLE transaction: connect → subscribe → query → optional action → disconnect.
func Perform(drv drivers.Driver, action drivers.Action, targetAddr string, timeout time.Duration) (*drivers.Status, error) {
	a := adapter()
	if err := a.Enable(); err != nil { return nil, fmt.Errorf("启用蓝牙失败: %w", err) }

	var chosen *Device
	done := make(chan struct{})
	go func() {
		defer close(done)
		_ = a.Scan(func(_ *bluetooth.Adapter, sr bluetooth.ScanResult) {
			if chosen != nil { return }
			name := sr.LocalName()
			var svcs []string
			for _, u := range sr.ServiceUUIDs() { svcs = append(svcs, u.String()) }
			var mfg []byte
			for _, m := range sr.ManufacturerData() { mfg = append(mfg, m.Data...) }
			if drivers.Match(name, svcs, mfg) != drv { return }
			if targetAddr != "" && !strings.EqualFold(sr.Address.String(), targetAddr) { return }
			d := Device{Name: name, Address: sr.Address.String(), RSSI: sr.RSSI,
				Driver: drv, Services: svcs, addr: sr.Address}
			chosen = &d
		})
	}()

	deadline := time.Now().Add(min(timeout, 6*time.Second))
	for chosen == nil && time.Now().Before(deadline) { time.Sleep(100 * time.Millisecond) }
	_ = a.StopScan()
	<-done
	if chosen == nil { return nil, fmt.Errorf("未发现 %s，请确认设备已开机且手机 App 已断开", drv.Name()) }

	dev, err := a.Connect(chosen.addr, bluetooth.ConnectionParams{})
	if err != nil { return nil, fmt.Errorf("连接失败: %w", err) }
	defer dev.Disconnect()

	services, err := dev.DiscoverServices(nil)
	if err != nil { return nil, fmt.Errorf("发现服务失败: %w", err) }
	chars := map[string]bluetooth.DeviceCharacteristic{}
	for _, svc := range services {
		cs, err := svc.DiscoverCharacteristics(nil)
		if err != nil { continue }
		for _, c := range cs { chars[normalizeUUID(c.UUID().String())] = c }
	}
	writeUUID := normalizeUUID(drv.WriteUUID())
	writeChar, ok := chars[writeUUID]
	if !ok { return nil, fmt.Errorf("缺少写入特征 %s", drv.WriteUUID()) }

	frames := make(chan []byte, 64)
	notifyCount := 0
	for _, nu := range drv.NotifyUUIDs() {
		if c, ok := chars[normalizeUUID(nu)]; ok {
			cu := c
			if err := cu.EnableNotifications(func(buf []byte) {
				cp := append([]byte(nil), buf...)
				select { case frames <- cp: default: }
			}); err == nil { notifyCount++ }
		}
	}
	if notifyCount < len(drv.NotifyUUIDs()) { return nil, fmt.Errorf("订阅通知特征失败") }

	write := func(uuid string, b []byte) {
		c := writeChar
		if uuid != "" {
			if cc, ok := chars[normalizeUUID(uuid)]; ok { c = cc }
		}
		if _, err := c.Write(b); err != nil { _, _ = c.WriteWithoutResponse(b) }
	}

	var status *drivers.Status
	drainFrames := func() {
		for { select { case <-frames: default: return } }
	}
	waitStatus := func(wait time.Duration) {
		timer := time.NewTimer(wait)
		defer timer.Stop()
		for {
			select {
			case buf := <-frames:
				if s, ok := drv.ParseStatus(buf, ""); ok { status = s; return }
			case <-timer.C:
				return
			}
		}
	}

	for _, cmd := range drv.QueryCommands() { write("", cmd); time.Sleep(120 * time.Millisecond) }
	waitStatus(min(timeout, 2500*time.Millisecond))
	if status == nil { return nil, fmt.Errorf("未收到设备状态帧") }
	if action == "" { return status, nil }

	var targets map[string][][]byte
	if mt, ok := drv.(interface {
		CommandTargets(drivers.Action, *drivers.Status) map[string][][]byte
	}); ok {
		targets = mt.CommandTargets(action, status)
	}
	if len(targets) == 0 {
		cmds := drv.Commands(action, status)
		if len(cmds) == 0 { return status, fmt.Errorf("该驱动不支持动作 %s", action) }
		targets = map[string][][]byte{"": cmds}
	}
	drainFrames()
	for uuid, list := range targets {
		for _, cmd := range list { write(uuid, cmd) }
	}
	waitStatus(min(timeout, 1500*time.Millisecond))
	return status, nil
}

func normalizeUUID(s string) string {
	s = strings.ToUpper(strings.TrimSpace(s))
	if strings.HasPrefix(s, "0000") && strings.HasSuffix(s, "-0000-1000-8000-00805F9B34FB") && len(s) == 36 {
		return s[4:8]
	}
	return s
}

func min(a, b time.Duration) time.Duration { if a < b { return a }; return b }

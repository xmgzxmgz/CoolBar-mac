//go:build darwin || windows

package main

import (
	_ "embed"
	"fmt"
	"sync"
	"time"

	"github.com/getlantern/systray"
	"github.com/xmgzxmgz/CoolBar-mac/internal/ble"
	"github.com/xmgzxmgz/CoolBar-mac/internal/drivers"
)

//go:embed assets/tray.png
var trayIcon []byte

func runTray() { systray.Run(onReady, onExit) }

type app struct {
	mu           sync.Mutex
	busy         bool
	status       *drivers.Status
	drv          drivers.Driver
	target       string
	refresh      time.Duration
	autoStop     bool
	stopTemp     float64
	standby      bool
	savedAction  drivers.Action
	stopDeadline time.Time
	statusItem   *systray.MenuItem
	quit         chan struct{}
}

func onReady() {
	systray.SetIcon(trayIcon)
	systray.SetTitle("❄ --")
	systray.SetTooltip("CoolBar · 多品牌散热器控制")

	a := &app{refresh: 2 * time.Second, autoStop: true, stopTemp: 2.0, quit: make(chan struct{})}
	a.statusItem = systray.AddMenuItem("正在扫描散热器…", "")
	a.statusItem.Disable()

	mBoost := systray.AddMenuItem("一键超频最冷（175 档 / 5700 RPM）", "")
	mSmart := systray.AddMenuItem("智能变频 / 标准", "")
	mStandby := systray.AddMenuItem("待机 / 暂停制冷", "")
	systray.AddSeparator()
	mLight := systray.AddMenuItem("灯光开关", "")
	mAuto := systray.AddMenuItemCheckbox("防冷凝自动停机", "", true)
	mTemp := systray.AddMenuItem("停机温度：2°C", "")
	mTimer := systray.AddMenuItem("定时停止制冷：关闭", "")
	mRefresh := systray.AddMenuItem("刷新频率：2 秒", "")
	systray.AddSeparator()
	mQuit := systray.AddMenuItem("退出", "")

	go func() {
		for {
			select {
			case <-mBoost.ClickedCh: a.apply(drivers.ActionBoost, "一键超频最冷")
			case <-mSmart.ClickedCh: a.apply(drivers.ActionSmart, "智能变频")
			case <-mStandby.ClickedCh: a.apply(drivers.ActionStandby, "待机")
			case <-mLight.ClickedCh:
				if a.status != nil && a.status.Light != nil {
					if *a.status.Light { a.apply(drivers.ActionLightOff, "关灯") } else { a.apply(drivers.ActionLightOn, "开灯") }
				}
			case <-mAuto.ClickedCh:
				a.mu.Lock(); a.autoStop = !a.autoStop; on := a.autoStop; a.mu.Unlock()
				if on { mAuto.Check() } else { mAuto.Uncheck() }
			case <-mTemp.ClickedCh: a.cycleStopTemp(mTemp)
			case <-mTimer.ClickedCh: a.cycleTimer(mTimer)
			case <-mRefresh.ClickedCh: a.cycleRefresh(mRefresh)
			case <-mQuit.ClickedCh:
				close(a.quit)
				systray.Quit()
				return
			}
		}
	}()
	go a.loop()
}

func (a *app) cycleStopTemp(m *systray.MenuItem) {
	a.mu.Lock()
	temps := []float64{0, 2, 4, 6, 8}
	for i, t := range temps { if t == a.stopTemp { a.stopTemp = temps[(i+1)%len(temps)]; break } }
	t := a.stopTemp
	a.mu.Unlock()
	m.SetTitle(fmt.Sprintf("停机温度：%.0f°C", t))
}

func (a *app) cycleTimer(m *systray.MenuItem) {
	a.mu.Lock()
	mins := []int{0, 15, 30, 60, 120}
	cur := 0
	if !a.stopDeadline.IsZero() { cur = int(time.Until(a.stopDeadline).Minutes()) + 1 }
	next := 0
	for _, v := range mins { if v > cur { next = v; break } }
	if next == 0 { a.stopDeadline = time.Time{}; m.SetTitle("定时停止制冷：关闭") } else {
		a.stopDeadline = time.Now().Add(time.Duration(next) * time.Minute)
		m.SetTitle(fmt.Sprintf("定时停止制冷：%d 分钟后", next))
	}
	a.mu.Unlock()
}

func (a *app) cycleRefresh(m *systray.MenuItem) {
	a.mu.Lock()
	opts := []time.Duration{time.Second, 2 * time.Second, 3 * time.Second, 5 * time.Second}
	for i, v := range opts { if v == a.refresh { a.refresh = opts[(i+1)%len(opts)]; break } }
	r := a.refresh
	a.mu.Unlock()
	m.SetTitle(fmt.Sprintf("刷新频率：%.0f 秒", r.Seconds()))
}

func (a *app) loop() {
	for {
		a.poll()
		select {
		case <-a.quit: return
		case <-time.After(a.refresh):
		}
	}
}

func (a *app) poll() {
	a.mu.Lock()
	if a.busy { a.mu.Unlock(); return }
	a.busy = true
	drv, target, refresh, autoStop, stopTemp, standby, deadline := a.drv, a.target, a.refresh, a.autoStop, a.stopTemp, a.standby, a.stopDeadline
	a.mu.Unlock()
	defer func() { a.mu.Lock(); a.busy = false; a.mu.Unlock() }()

	if drv == nil || target == "" {
		list, err := ble.Scan(refresh)
		if err != nil { systray.SetTitle("❄ 蓝牙错误"); return }
		for _, d := range list { if d.Driver != nil { drv = d.Driver; target = d.Address; break } }
		if drv == nil {
			systray.SetTitle("❄ --")
			a.statusItem.SetTitle("未发现已支持的散热器")
			return
		}
		a.mu.Lock(); a.drv, a.target = drv, target; a.mu.Unlock()
	}
	st, err := ble.Perform(drv, "", target, 8*time.Second)
	if err != nil { systray.SetTitle("❄ --"); return }
	a.mu.Lock(); a.status = st; a.mu.Unlock()

	cold := "--"
	if st.Cold != nil { cold = fmt.Sprintf("%.1f°", *st.Cold) }
	systray.SetTitle("❄ " + cold)
	a.statusItem.SetTitle(drv.Name() + " · " + st.String() + " · " + st.Detail)

	if !deadline.IsZero() && time.Now().After(deadline) {
		a.mu.Lock(); a.stopDeadline = time.Time{}; a.mu.Unlock()
		a.apply(drivers.ActionStandby, "定时结束"); return
	}
	if autoStop && st.Cold != nil && *st.Cold <= stopTemp && !standby {
		a.apply(drivers.ActionStandby, "防冷凝自动停机")
	} else if autoStop && st.Cold != nil && *st.Cold >= stopTemp+3 && standby {
		a.mu.Lock(); saved := a.savedAction; a.standby = false; a.mu.Unlock()
		if saved != "" { a.apply(saved, "恢复制冷") }
	}
}

func (a *app) apply(action drivers.Action, label string) {
	a.mu.Lock()
	if a.busy { a.mu.Unlock(); return }
	a.busy = true
	drv, target := a.drv, a.target
	if action == drivers.ActionBoost || action == drivers.ActionSmart { a.savedAction = action; a.standby = false }
	if action == drivers.ActionStandby { a.standby = true }
	a.mu.Unlock()
	defer func() { a.mu.Lock(); a.busy = false; a.mu.Unlock() }()
	if drv == nil || target == "" { return }
	st, err := ble.Perform(drv, action, target, 8*time.Second)
	if err == nil && st != nil {
		a.mu.Lock(); a.status = st; a.mu.Unlock()
		fmt.Printf("[CoolBar] %s: %s\n", label, st.String())
	} else {
		fmt.Printf("[CoolBar] %s 失败: %v\n", label, err)
	}
}

func onExit() {}

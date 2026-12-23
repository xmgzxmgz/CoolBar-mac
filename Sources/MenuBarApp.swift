import AppKit
import CoreBluetooth
import UserNotifications

final class MenuBarApp: NSObject, NSApplicationDelegate {
    private var item: NSStatusItem!
    private let ble = BLESession()
    private let mac = MacSystemMonitor()
    private var timer: Timer?
    private var macTimer: Timer?
    private var macSnapshot: MacSnapshot?
    private var powerInfo = PowerInfo()
    private var macFanProfile = "auto"
    private var lastCurveWrite = Date.distantPast
    private var lastPollStart = Date.distantPast
    private var busy = false
    private var actionQueue: [(CoolerAction, String, ((Bool) -> Void)?)] = []
    private var status: CoolerStatus?
    private var activeDevice: DetectedDevice?
    private var detected: [DetectedDevice] = []
    private var lockedIdentifier: UUID?
    private var savedAction: CoolerAction?
    private var standby = false
    private var stopDeadline: Date?

    private let prefs = UserDefaults.standard
    private var autoStop: Bool {
        get { prefs.object(forKey: "autoStop") as? Bool ?? true }
        set { prefs.set(newValue, forKey: "autoStop") }
    }
    private var stopTemp: Double {
        get { prefs.object(forKey: "stopTemp") as? Double ?? 2.0 }
        set { prefs.set(newValue, forKey: "stopTemp") }
    }
    private var refreshInterval: Double {
        get { prefs.object(forKey: "refreshInterval") as? Double ?? 2.0 }
        set { prefs.set(newValue, forKey: "refreshInterval") }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setvbuf(stdout, nil, _IONBF, 0)
        ble.keepAlive = true
        NSApp.setActivationPolicy(.accessory)
        if Bundle.main.bundleURL.pathExtension == "app" {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "❄ --"
        item.button?.toolTip = "CoolBar · 多品牌散热器菜单栏控制"
        rebuildMenu()
        if CommandLine.arguments.contains("--selftest") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                self.poll()
                DispatchQueue.main.asyncAfter(deadline: .now() + 7.0) {
                    self.send(.boost, "SELFTEST boost") { _ in
                        self.send(.light(false), "SELFTEST light off") { _ in
                            self.send(.light(true), "SELFTEST light on") { _ in
                                self.send(.smart, "SELFTEST smart") { _ in
                                    NSApp.terminate(nil)
                                }
                            }
                        }
                    }
                }
            }
            return
        }
        restartTimers()
        poll()
        sampleMac()
    }

    func applicationWillTerminate(_ notification: Notification) {
        if macFanProfile != "auto", MacSystemMonitor.helperInstalled {
            _ = MacSystemMonitor.runHelper(["auto", "0"])
        }
    }

    private func restartTimers() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: refreshInterval, repeats: true) { [weak self] _ in
            guard let self = self, !self.busy, self.actionQueue.isEmpty else { return }
            self.lastPollStart = Date()
            self.poll()
        }
        macTimer?.invalidate()
        macTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in self?.sampleMac() }
        ble.scanDuration = min(max(0.5, refreshInterval * 0.4), 1.2)
    }

    private func sampleMac() {
        let snap = mac.snapshot()
        macSnapshot = snap
        powerInfo = PowerMonitor.read()
        if macFanProfile != "auto", macFanProfile != "max", !macFanProfile.hasPrefix("fixed"),
           Date().timeIntervalSince(lastCurveWrite) >= 5,
           let fan = snap.fans.first, MacSystemMonitor.helperInstalled {
            let rpm = MacSystemMonitor.curveRPM(temp: snap.cpuMax, limits: fan.limits, profile: macFanProfile)
            _ = MacSystemMonitor.runHelper(["set", "0", String(Int(rpm.rounded()))])
            lastCurveWrite = Date()
        }
        rebuildMenu()
    }

    private func setMacFan(_ profile: String) {
        guard let snap = macSnapshot, let fan = snap.fans.first else { return }
        if profile == "auto" {
            macFanProfile = "auto"
            _ = MacSystemMonitor.runHelper(["auto", "0"])
            rebuildMenu()
            return
        }
        guard MacSystemMonitor.helperInstalled else {
            notify("Mac 风扇控制未启用", "请先点击「启用 Mac 风扇控制」并输入管理员密码")
            return
        }
        macFanProfile = profile
        var rpm: Double
        if profile.hasPrefix("fixed") {
            let pct = Double(profile.dropFirst(5)) ?? 60
            rpm = fan.limits.minRpm + (fan.limits.normalizedMax - fan.limits.minRpm) * pct / 100
        } else {
            rpm = MacSystemMonitor.curveRPM(temp: snap.cpuMax, limits: fan.limits, profile: profile)
        }
        let (ok, out) = MacSystemMonitor.runHelper(["set", "0", String(Int(rpm.rounded()))])
        lastCurveWrite = Date()
        if !ok { notify("Mac 风扇控制失败", out) }
        rebuildMenu()
    }

    private func installMacHelper() {
        let res = Bundle.main.resourcePath ?? ""
        let script = res + "/install-helper.sh"
        let helper = res + "/coolbar-helper"
        guard FileManager.default.isExecutableFile(atPath: script),
              FileManager.default.isExecutableFile(atPath: helper) else {
            notify("缺少控制服务文件", "请重新运行 ./build.sh 构建完整包")
            return
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [script, helper]
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
        do { try p.run(); p.waitUntilExit() }
        catch { notify("安装失败", error.localizedDescription); return }
        let msg = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        if p.terminationStatus == 0 && MacSystemMonitor.helperInstalled {
            notify("Mac 风扇控制已启用", "现在可切换自动 / 静音 / 均衡 / 性能 / 固定转速")
        } else {
            notify("未安装控制服务", msg.isEmpty ? "已取消管理员授权" : msg)
        }
        rebuildMenu()
    }

    private func openTutorial() {
        let alert = NSAlert()
        alert.messageText = "添加新设备 / 抓包教程"
        alert.informativeText = """
        1. 散热器通电开机并关闭手机厂商 App；在「设备」子菜单记下广播名与 Service UUID。
        2. 抓包：Android 开启「开发者选项 → 蓝牙 HCI 信息收集日志」→ 操作厂商 App 各功能 → adb pull /sdcard/Android/data/bt_hci_snoop.log → Wireshark 过滤 btatt；或 macOS 用 nRF Connect 订阅 notify 记录读写帧。
        3. 记录查询帧、状态帧、控制帧与校验方式（参考 Sources/Drivers/FlydigiB8X.swift）。
        4. 在 Sources/Drivers/ 实现 CoolerDriver 并注册进 DriverRegistry.all，执行 ./build.sh 自测。
        5. 提 PR 附机型、UUID、抓包与实机验证记录。

        ⚠️ 只发已抓包验证的帧，不要试探未知 opcode（飞智 BS 系列 0xDF 会擦除固件）。
        """
        alert.addButton(withTitle: "打开 GitHub 完整教程")
        alert.addButton(withTitle: "关闭")
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(URL(string: "https://github.com/xmgzxmgz/CoolBar-mac#%E6%8E%A5%E5%85%A5%E6%96%B0%E8%AE%BE%E5%A4%87")!)
        }
    }

    // MARK: 通知

    private func notify(_ title: String, _ body: String) {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        let c = UNMutableNotificationContent()
        c.title = title; c.body = body
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }

    // MARK: BLE 操作

    private func poll() {
        guard !busy, actionQueue.isEmpty else { return }
        busy = true
        ble.scan { [weak self] found in
            guard let self = self else { return }
            self.detected = found
            let supported = found.filter { $0.driverID != nil }
            self.activeDevice = supported.first { self.lockedIdentifier == nil || $0.identifier == self.lockedIdentifier }
                ?? supported.first
            guard let dev = self.activeDevice, let drvID = dev.driverID else {
                self.busy = false
                self.status = nil
                self.rebuildMenu()
                self.drainQueue()
                return
            }
            self.ble.perform(driverID: drvID, identifier: dev.identifier) { [weak self] s in
                guard let self = self else { return }
                self.busy = false
                if let s = s {
                    self.status = s
                    self.activeDevice?.name = dev.name
                    print("[CoolBar] status(\(drvID)): \(s.menuLine) mode=\(s.mode)")
                    self.evaluateAutomation(s)
                } else {
                    print("[CoolBar] poll failed(\(drvID))")
                }
                self.rebuildMenu()
            }
            self.drainQueue()
        }
    }

    /// 动作进入串行队列，绝不被后台轮询抢占或静默丢弃
    private func send(_ action: CoolerAction, _ label: String, done: ((Bool) -> Void)? = nil) {
        actionQueue.append((action, label, done))
        drainQueue()
    }

    private func drainQueue() {
        guard !busy, !actionQueue.isEmpty else { return }
        guard let dev = activeDevice, let drvID = dev.driverID else {
            let queued = actionQueue
            actionQueue.removeAll()
            notify("CoolBar 未连接", "请先让散热器开机并关闭手机厂商 App")
            queued.forEach { $0.2?(false) }
            return
        }
        let item = actionQueue.removeFirst()
        busy = true
        ble.perform(driverID: drvID, action: item.0, identifier: dev.identifier) { [weak self] s in
            guard let self = self else { return }
            self.busy = false
            if let s = s {
                self.status = s
                print("[CoolBar] \(item.1) -> \(s.menuLine) \(s.detail)")
                self.rebuildMenu()
                item.2?(true)
            } else {
                print("[CoolBar] \(item.1) failed")
                self.notify("CoolBar 控制失败", "\(item.1) 未确认，请确认设备未被手机 App 占用")
                item.2?(false)
            }
            self.drainQueue()
        }
    }

    private func apply(_ action: CoolerAction, _ label: String) {
        standby = false
        savedAction = action
        send(action, label)
    }

    private func enterStandby(_ reason: String) {
        guard status != nil, !standby else { return }
        standby = true
        send(.standby, "待机") { [weak self] ok in
            if ok { self?.notify("CoolBar \(reason)", "已切至待机 / 最低档，防止过冷结露") }
            else { self?.standby = false }
        }
    }

    private func evaluateAutomation(_ s: CoolerStatus) {
        if let deadline = stopDeadline, Date() >= deadline {
            stopDeadline = nil
            enterStandby("定时结束")
            return
        }
        guard autoStop, let cold = s.cold else { return }
        if !standby && cold <= stopTemp {
            enterStandby("达到 \(String(format: "%.1f", cold))°C")
        } else if standby && cold >= stopTemp + 3.0, let saved = savedAction {
            standby = false
            send(saved, "恢复制冷") { [weak self] ok in
                if !ok { self?.standby = true }
                else { self?.notify("CoolBar 恢复制冷", "冷面回升至 \(String(format: "%.1f", cold))°C") }
            }
        }
    }

    // MARK: 开机自启

    private var agentPath: String { NSHomeDirectory() + "/Library/LaunchAgents/com.coolbar.mac.plist" }
    private func isLaunchAtLogin() -> Bool { FileManager.default.fileExists(atPath: agentPath) }
    @objc private func toggleLogin() {
        let fm = FileManager.default
        if fm.fileExists(atPath: agentPath) {
            try? fm.removeItem(atPath: agentPath)
            _ = runShell("/bin/launchctl", ["bootout", "gui/\(getuid())/com.coolbar.mac"])
        } else {
            let app = Bundle.main.bundlePath.hasSuffix(".app") ? Bundle.main.bundlePath : NSHomeDirectory() + "/Applications/CoolBar.app"
            let plist = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0"><dict>
              <key>Label</key><string>com.coolbar.mac</string>
              <key>ProgramArguments</key><array><string>/usr/bin/open</string><string>-a</string><string>\(app)</string></array>
              <key>RunAtLoad</key><true/>
            </dict></plist>
            """
            try? fm.createDirectory(atPath: (agentPath as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try? plist.write(toFile: agentPath, atomically: true, encoding: .utf8)
            _ = runShell("/bin/launchctl", ["bootstrap", "gui/\(getuid())", agentPath])
        }
        rebuildMenu()
    }

    @discardableResult
    private func runShell(_ path: String, _ args: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = pipe
        try? p.run(); p.waitUntilExit()
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    }

    // MARK: 菜单

    private func rebuildMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        item.menu = menu

        let dr = activeDevice.flatMap { $0.driverID.flatMap { DriverRegistry.driver(for: $0) } }
        let coolerPart = status?.barTitle ?? "❄ --"
        let macPart = macSnapshot?.cpuMax.map { String(format: "%.0f°", $0) } ?? "--"
        item.button?.title = "\(coolerPart) | \(macPart)"
        item.button?.toolTip = "CoolBar · 外置：\(dr?.displayName ?? "无") · \(macSnapshot?.summaryLine ?? "Mac 传感器读取中")"

        if activeDevice != nil, let dr = dr {
            menu.addItem(withTitle: "\(dr.displayName)  [\(dr.status.rawValue)]", action: nil, keyEquivalent: "")
            if let s = status {
                menu.addItem(withTitle: s.menuLine, action: nil, keyEquivalent: "")
                menu.addItem(withTitle: "\(s.mode) · \(s.detail)", action: nil, keyEquivalent: "")
            } else {
                menu.addItem(withTitle: "正在读取状态…", action: nil, keyEquivalent: "")
            }
        } else {
            menu.addItem(withTitle: "未发现已支持的散热器", action: nil, keyEquivalent: "")
            menu.addItem(withTitle: "通电开机，并关闭手机厂商 App", action: nil, keyEquivalent: "")
        }
        menu.addItem(NSMenuItem.separator())

        add("一键超频最冷（官方 175 档 / 5700 RPM）", "1") { [weak self] in self?.apply(.boost, "一键超频最冷") }
        add("智能变频 / 标准", "2") { [weak self] in self?.apply(.smart, "智能变频") }
        add("待机 / 暂停制冷", "3") { [weak self] in self?.apply(.standby, "待机") }

        let fanSub = NSMenu(title: "风速")
        for p in [20, 40, 60, 80, 100] {
            let mi = NSMenuItem(title: "\(p)%", action: #selector(setFan(_:)), keyEquivalent: "")
            mi.target = self; mi.representedObject = p
            fanSub.addItem(mi)
        }
        let fanItem = NSMenuItem(title: "风速档位", action: nil, keyEquivalent: "")
        fanItem.submenu = fanSub
        menu.addItem(fanItem)

        menu.addItem(NSMenuItem.separator())
        add(status?.light == false ? "开启灯光" : "关闭灯光", "l") { [weak self] in
            guard let on = self?.status?.light else { return }
            self?.send(.light(!on), "灯光")
        }
        add("暂停 / 恢复制冷", "p") { [weak self] in
            guard let mode = self?.status?.modeValue else { return }
            self?.send(.cooling(mode == 2), "制冷开关")
        }

        menu.addItem(NSMenuItem.separator())
        let deviceSub = NSMenu(title: "设备")
        deviceSub.addItem(withTitle: "自动选择", action: #selector(selectDevice(_:)), keyEquivalent: "")
        if detected.isEmpty { deviceSub.addItem(withTitle: "（扫描中…）", action: nil, keyEquivalent: "") }
        for d in detected {
            let drv = d.driverID.flatMap { DriverRegistry.driver(for: $0) }
            let title = "\(d.name) · \(drv?.displayName ?? "未支持") [\(d.rssi)]"
            let mi = NSMenuItem(title: title, action: #selector(selectDevice(_:)), keyEquivalent: "")
            mi.target = self; mi.representedObject = d.identifier
            mi.state = lockedIdentifier == d.identifier ? .on : .off
            deviceSub.addItem(mi)
        }
        let devItem = NSMenuItem(title: "设备（已发现 \(detected.count)）", action: nil, keyEquivalent: "")
        devItem.submenu = deviceSub
        menu.addItem(devItem)

        let autoItem = NSMenuItem(title: "防冷凝自动停机", action: #selector(toggleAutoStop), keyEquivalent: "a")
        autoItem.target = self; autoItem.state = autoStop ? .on : .off
        menu.addItem(autoItem)
        let tempSub = NSMenu(title: "停机温度")
        for t in [0.0, 2.0, 4.0, 6.0, 8.0] {
            let mi = NSMenuItem(title: String(format: "%.0f°C", t), action: #selector(setStopTemp(_:)), keyEquivalent: "")
            mi.target = self; mi.representedObject = t
            mi.state = abs(stopTemp - t) < 0.01 ? .on : .off
            tempSub.addItem(mi)
        }
        let tempItem = NSMenuItem(title: "停机温度（\(String(format: "%.0f", stopTemp))°C）", action: nil, keyEquivalent: "")
        tempItem.submenu = tempSub
        menu.addItem(tempItem)

        let timerSub = NSMenu(title: "定时停止制冷")
        for m in [15, 30, 60, 120] {
            let mi = NSMenuItem(title: "\(m) 分钟后", action: #selector(setTimer(_:)), keyEquivalent: "")
            mi.target = self; mi.representedObject = m
            timerSub.addItem(mi)
        }
        let cancel = NSMenuItem(title: "取消定时", action: #selector(setTimer(_:)), keyEquivalent: "")
        cancel.target = self
        timerSub.addItem(cancel)
        let timerItem = NSMenuItem(title: "定时停止制冷\(stopDeadline != nil ? "（已设定）" : "")", action: nil, keyEquivalent: "")
        timerItem.submenu = timerSub
        menu.addItem(timerItem)

        // MARK: Mac 本机（参考 TG Pro：风扇模式/曲线 + 各元件温度）
        menu.addItem(NSMenuItem.separator())
        if let ms = macSnapshot {
            menu.addItem(withTitle: "Mac 本机 · \(ms.summaryLine)", action: nil, keyEquivalent: "")
            let fanNames = ms.fans.isEmpty ? "无风扇" : ms.fans.map { "风扇\($0.index) \(Int($0.actualRpm)) RPM [\(Int($0.minRpm))-\(Int($0.maxRpm))] \($0.isManual ? "手动" : "自动")" }.joined(separator: " / ")
            menu.addItem(withTitle: fanNames, action: nil, keyEquivalent: "")
        } else {
            menu.addItem(withTitle: "Mac 本机 · 读取传感器中…", action: nil, keyEquivalent: "")
        }

        let fanProfileSub = NSMenu(title: "Mac 风扇模式")
        let profiles: [(String, String)] = [
            ("auto", "系统自动"), ("quiet", "静音曲线（65°C 起）"),
            ("balanced", "均衡曲线（55°C 起）"), ("performance", "性能曲线（45°C 起）"),
            ("max", "全速制冷"), ("fixed40", "固定 40%"), ("fixed60", "固定 60%"),
            ("fixed80", "固定 80%"), ("fixed100", "固定 100%")
        ]
        for (id, title) in profiles {
            let mi = NSMenuItem(title: title, action: #selector(setMacProfile(_:)), keyEquivalent: "")
            mi.target = self; mi.representedObject = id
            mi.state = macFanProfile == id ? .on : .off
            fanProfileSub.addItem(mi)
        }
        let fanProfileItem = NSMenuItem(title: "Mac 风扇控制（当前：\(profiles.first { $0.0 == macFanProfile }?.1 ?? "系统自动")）", action: nil, keyEquivalent: "")
        fanProfileItem.submenu = fanProfileSub
        menu.addItem(fanProfileItem)

        if let ms = macSnapshot {
            let tempSub = NSMenu(title: "Mac 元件温度")
            let fmt: (Double?) -> String = { $0.map { String(format: "%.1f°C", $0) } ?? "--" }
            let rows: [(String, Double?)] = [
                ("CPU 均温 / 最高", ms.cpu), ("CPU 最高探头", ms.cpuMax),
                ("GPU", ms.gpu), ("内存", ms.memory), ("SSD", ms.ssd),
                ("电池", ms.battery), ("环境", ms.ambient)
            ]
            for (label, val) in rows {
                tempSub.addItem(withTitle: "\(label)：\(fmt(val))", action: nil, keyEquivalent: "")
            }
            let others = ms.sensors.filter { $0.category == "other" }
            if !others.isEmpty {
                let top = others.sorted { $0.celsius > $1.celsius }.prefix(6)
                tempSub.addItem(NSMenuItem.separator())
                tempSub.addItem(withTitle: "其它探头（\(others.count) 个，按温度前 6）", action: nil, keyEquivalent: "")
                for o in top {
                    tempSub.addItem(withTitle: "  \(o.key)：\(String(format: "%.1f°C", o.celsius))", action: nil, keyEquivalent: "")
                }
            }
            let tempItem = NSMenuItem(title: "Mac 元件温度（\(ms.sensors.count) 个探头）", action: nil, keyEquivalent: "")
            tempItem.submenu = tempSub
            menu.addItem(tempItem)
        }

        let powerSub = NSMenu(title: "充电器 / 供电功率")
        powerSub.addItem(withTitle: powerInfo.adapterLine, action: nil, keyEquivalent: "")
        powerSub.addItem(withTitle: powerInfo.supplyVerdict, action: nil, keyEquivalent: "")
        if !powerInfo.portOutputs.isEmpty {
            powerSub.addItem(NSMenuItem.separator())
            for p in powerInfo.portOutputs {
                powerSub.addItem(NSMenuItem(title: String(format: "USB-C 端口 %d 输出：%.1fW（%d mV / %d mA）", p.index, p.watts, p.volts, p.mA), action: nil, keyEquivalent: ""))
            }
        }
        let powerItem = NSMenuItem(title: "充电器 / 供电功率\(powerInfo.adapterWatts.map { "（\($0)W）" } ?? "")", action: nil, keyEquivalent: "")
        powerItem.submenu = powerSub
        menu.addItem(powerItem)

        if MacSystemMonitor.helperInstalled {
            add("Mac 风扇控制服务：已启用", "") { [weak self] in self?.notify("控制服务就绪", "SMC 写入需管理员权限，已安装 setuid root helper；退出应用会自动恢复系统自动") }
        } else {
            add("启用 Mac 风扇控制（需管理员密码）", "") { [weak self] in self?.installMacHelper() }
        }

        let refreshSub = NSMenu(title: "刷新频率")
        for sec in [1.0, 2.0, 3.0, 5.0] {
            let mi = NSMenuItem(title: String(format: "%.0f 秒", sec), action: #selector(setRefresh(_:)), keyEquivalent: "")
            mi.target = self; mi.representedObject = sec
            mi.state = abs(refreshInterval - sec) < 0.01 ? .on : .off
            refreshSub.addItem(mi)
        }
        let refreshItem = NSMenuItem(title: "刷新频率（当前 \(String(format: "%.0f", refreshInterval)) 秒）", action: nil, keyEquivalent: "")
        refreshItem.submenu = refreshSub
        menu.addItem(refreshItem)

        add("添加新设备 / 抓包教程", "") { [weak self] in self?.openTutorial() }

        menu.addItem(NSMenuItem.separator())
        let login = NSMenuItem(title: "开机自启", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self; login.state = isLaunchAtLogin() ? .on : .off
        menu.addItem(login)
        add("立即扫描", "r") { [weak self] in self?.poll() }
        add("退出", "q") { NSApp.terminate(nil) }
    }

    private func add(_ title: String, _ key: String, _ block: @escaping () -> Void) {
        let mi = NSMenuItem(title: title, action: nil, keyEquivalent: key)
        mi.target = self
        mi.isEnabled = true
        mi.representedObject = Wrapper(block)
        mi.action = #selector(invoke(_:))
        item.menu?.addItem(mi)
    }

    private final class Wrapper { let block: () -> Void; init(_ b: @escaping () -> Void) { block = b } }
    @objc private func invoke(_ sender: NSMenuItem) { (sender.representedObject as? Wrapper)?.block() }
    @objc private func toggleAutoStop() { autoStop.toggle(); rebuildMenu() }
    @objc private func setStopTemp(_ s: NSMenuItem) { if let t = s.representedObject as? Double { stopTemp = t; rebuildMenu() } }
    @objc private func setFan(_ s: NSMenuItem) {
        if let p = s.representedObject as? Int { standby = false; send(.fanPercent(p), "风速 \(p)%") }
    }
    @objc private func setTimer(_ s: NSMenuItem) {
        if let m = s.representedObject as? Int {
            stopDeadline = Date().addingTimeInterval(TimeInterval(m * 60))
            notify("CoolBar 定时已设", "\(m) 分钟后自动停止制冷")
        } else { stopDeadline = nil }
        rebuildMenu()
    }
    @objc private func setMacProfile(_ s: NSMenuItem) {
        if let id = s.representedObject as? String { setMacFan(id) }
    }
    @objc private func setRefresh(_ s: NSMenuItem) {
        if let sec = s.representedObject as? Double {
            refreshInterval = sec
            restartTimers()
            rebuildMenu()
        }
    }
    @objc private func selectDevice(_ s: NSMenuItem) {
        lockedIdentifier = s.representedObject as? UUID
        status = nil
        poll()
    }
}

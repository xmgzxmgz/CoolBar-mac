import AppKit
import CoreBluetooth
import UserNotifications

final class MenuBarApp: NSObject, NSApplicationDelegate {
    private var item: NSStatusItem!
    private let ble = BLESession()
    private var timer: Timer?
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

    func applicationDidFinishLaunching(_ notification: Notification) {
        setvbuf(stdout, nil, _IONBF, 0)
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
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.poll() }
        poll()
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
        item.button?.title = status?.barTitle ?? "❄ --"
        item.button?.toolTip = "CoolBar · \(dr?.displayName ?? "未发现散热器")"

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

        add("一键超频最冷（230 档 / 4500 转）", "1") { [weak self] in self?.apply(.boost, "一键超频最冷") }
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
    @objc private func selectDevice(_ s: NSMenuItem) {
        lockedIdentifier = s.representedObject as? UUID
        status = nil
        poll()
    }
}

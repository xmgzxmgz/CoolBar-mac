import Foundation
import CoreBluetooth

/// 通用 BLE 短事务引擎：扫描 → 连接 → 订阅 → 查询/控制 → 断开。
/// 所有状态在 bleQueue 上串行访问，不使用阻塞信号量，避免 CoreBluetooth 回调死锁。
final class BLESession: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    private let bleQueue = DispatchQueue(label: "coolbar.ble", qos: .userInitiated)
    private var cm: CBCentralManager!
    private var per: CBPeripheral?
    private var chars: [CBUUID: CBCharacteristic] = [:]
    private var driver: (any CoolerDriver)?
    private var driverID: String?
    private var action: CoolerAction?
    private var completion: ((CoolerStatus?) -> Void)?
    private var scanCompletion: (([DetectedDevice]) -> Void)?
    private var timeoutItem: DispatchWorkItem?
    private var stageItem: DispatchWorkItem?
    private var running = false
    private var lastStatus: CoolerStatus?
    private var devices: [UUID: DetectedDevice] = [:]
    private var targetIdentifier: UUID?
    private var subscribed = 0
    private var pendingServices: Set<CBUUID> = []
    private var queryIndex = 0
    private var queries: [(CBUUID, [UInt8])] = []
    private var commandRetry = 0

    override init() {
        super.init()
        cm = CBCentralManager(delegate: self, queue: bleQueue)
    }

    var poweredOn: Bool { cm.state == .poweredOn }

    // MARK: 公开接口

    func scan(completion: @escaping ([DetectedDevice]) -> Void) {
        bleQueue.async { [self] in
            guard cm.state == .poweredOn, !running else {
                DispatchQueue.main.async { completion([]) }
                return
            }
            running = true
            devices.removeAll()
            scanCompletion = completion
            let item = DispatchWorkItem { [weak self] in self?.finishScan() }
            timeoutItem = item
            bleQueue.asyncAfter(deadline: .now() + 2.5, execute: item)
            cm.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        }
    }

    func perform(driverID: String, action: CoolerAction? = nil, identifier: UUID? = nil,
                 completion: @escaping (CoolerStatus?) -> Void) {
        bleQueue.async { [self] in
            guard cm.state == .poweredOn, !running, let driverType = DriverRegistry.driver(for: driverID) else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            running = true
            self.driverID = driverType.id
            self.driver = driverType.init()
            self.action = action
            self.completion = completion
            self.targetIdentifier = identifier
            self.lastStatus = nil
            self.chars.removeAll()
            self.subscribed = 0
            self.queryIndex = 0
            self.commandRetry = 0
            self.queries = self.driver!.queryTargets()
            let item = DispatchWorkItem { [weak self] in
                print("[CoolBar] transaction timeout (\(driverID))")
                self?.finish(nil)
            }
            timeoutItem = item
            bleQueue.asyncAfter(deadline: .now() + 16, execute: item)
            cm.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        }
    }

    // MARK: 收尾

    private func stopBLE() {
        stageItem?.cancel(); stageItem = nil
        timeoutItem?.cancel(); timeoutItem = nil
        cm.stopScan()
        if let p = per { cm.cancelPeripheralConnection(p) }
        per = nil
        chars.removeAll()
        driver = nil
        driverID = nil
        action = nil
        targetIdentifier = nil
        running = false
    }

    private func finishScan() {
        let list = devices.values.sorted { $0.rssi > $1.rssi }
        let cb = scanCompletion
        scanCompletion = nil
        stopBLE()
        DispatchQueue.main.async { cb?(list) }
    }

    private func finish(_ status: CoolerStatus?) {
        let cb = completion
        completion = nil
        stopBLE()
        DispatchQueue.main.async { cb?(status) }
    }

    private func after(_ seconds: TimeInterval, _ block: @escaping () -> Void) {
        stageItem?.cancel()
        let item = DispatchWorkItem(block: block)
        stageItem = item
        bleQueue.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    private func merge(_ s: CoolerStatus) {
        if lastStatus == nil { lastStatus = s; return }
        var m = lastStatus!
        if let v = s.cold { m.cold = v }
        if let v = s.hot { m.hot = v }
        if let v = s.rpm { m.rpm = v }
        if let v = s.power { m.power = v }
        if let v = s.light { m.light = v }
        if let v = s.wind { m.wind = v }
        if s.mode != "—" { m.mode = s.mode; m.modeValue = s.modeValue }
        if !s.detail.isEmpty { m.detail = s.detail }
        lastStatus = m
    }

    private func shortUUID(_ u: CBUUID) -> String {
        let s = u.uuidString.uppercased()
        if s.hasPrefix("0000"), s.hasSuffix("-0000-1000-8000-00805F9B34FB"), s.count == 36 {
            return String(s.dropFirst(4).prefix(4))
        }
        return s
    }

    private func char(_ uuid: CBUUID) -> CBCharacteristic? {
        let key = shortUUID(uuid)
        return chars.first { shortUUID($0.key) == key }?.value
    }

    private func write(_ target: (CBUUID, [UInt8])) {
        guard let p = per, let d = driver, let w = char(target.0) else { return }
        p.writeValue(Data(target.1), for: w, type: d.writeType)
    }

    // MARK: 控制流程

    private func startQueries() {
        guard let d = driver else { finish(nil); return }
        queries = d.queryTargets()
        queryIndex = 0
        sendNextQuery()
    }

    private func sendNextQuery() {
        if queryIndex < queries.count {
            let cmd = queries[queryIndex]
            queryIndex += 1
            write(cmd)
            after(0.35) { [weak self] in self?.sendNextQuery() }
        } else {
            // 留 0.6s 收集状态通知，再执行动作
            after(0.6) { [weak self] in self?.runAction() }
        }
    }

    private func runAction() {
        guard let d = driver, let act = action else { finish(lastStatus); return }
        let cmds = d.commandTargets(for: act, current: lastStatus)
        guard !cmds.isEmpty else { finish(lastStatus); return }
        for c in cmds { write(c) }
        if !d.expectsAck {
            after(0.4) { [weak self] in self?.finish(self?.lastStatus) }
            return
        }
        // 等待回包确认，最多重试 1 次
        after(1.0) { [weak self] in
            guard let self = self, let d = self.driver, let status = self.lastStatus else { return }
            let ok = self.isConfirmed(act, status: status, driver: d)
            if ok || self.commandRetry >= 1 {
                self.finish(status)
            } else {
                self.commandRetry += 1
                for c in d.commandTargets(for: act, current: status) { self.write(c) }
                self.after(1.0) { [weak self] in self?.finish(self?.lastStatus) }
            }
        }
    }

    private func isConfirmed(_ act: CoolerAction, status: CoolerStatus, driver: any CoolerDriver) -> Bool {
        switch act {
        case .light(let on): return status.light == on
        case .smart: return status.modeValue == 0
        case .boost: return status.modeValue == 1
        case .standby: return true // 各设备待机态表示不统一，写入即视为完成
        case .fanPercent(let p): return status.wind.map { abs($0 - p) <= 2 } ?? true
        case .cooling: return true // 不同设备状态字段不统一，不强行判定
        }
    }

    // MARK: CBCentralManagerDelegate

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        print("[CoolBar] Bluetooth state=\(central.state.rawValue)")
    }

    func centralManager(_ central: CBCentralManager, didDiscover p: CBPeripheral,
                        advertisementData ad: [String: Any], rssi r: NSNumber) {
        let name = p.name ?? (ad[CBAdvertisementDataLocalNameKey] as? String) ?? ""
        let suuids = (ad[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID])?.map { $0.uuidString.uppercased() } ?? []
        let mfg = ad[CBAdvertisementDataManufacturerDataKey] as? Data
        let matched = DriverRegistry.match(name: name, serviceUUIDs: suuids, manufacturerData: mfg)
        if !name.isEmpty && (matched != nil || DriverRegistry.looksLikeCooler(name)) {
            devices[p.identifier] = DetectedDevice(name: name, identifier: p.identifier,
                                                   rssi: r.intValue, driverID: matched?.id,
                                                   serviceUUIDs: suuids)
        }
        guard running, scanCompletion == nil, let did = driverID, matched?.id == did else { return }
        if let tid = targetIdentifier, tid != p.identifier { return }
        print("[CoolBar] connecting \(name) via \(did) rssi=\(r)")
        central.stopScan()
        self.per = p
        p.delegate = self
        central.connect(p)
    }

    func centralManager(_ central: CBCentralManager, didConnect p: CBPeripheral) {
        p.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        print("[CoolBar] connect failed: \(String(describing: error))")
        finish(nil)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        if running && p === per { finish(lastStatus) }
    }

    // MARK: CBPeripheralDelegate

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard let svcs = p.services, !svcs.isEmpty else { finish(nil); return }
        pendingServices = Set(svcs.map { $0.uuid })
        for s in svcs { p.discoverCharacteristics(nil, for: s) }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        for c in s.characteristics ?? [] { chars[c.uuid] = c }
        pendingServices.remove(s.uuid)
        guard pendingServices.isEmpty, let d = driver else { return }
        let notifySet = Set(d.notifyUUIDs.map { shortUUID($0) })
        let foundNotify = chars.keys.filter { notifySet.contains(shortUUID($0)) }
        guard foundNotify.count >= d.notifyUUIDs.count, char(d.writeUUID) != nil else {
            print("[CoolBar] required characteristics missing for \(driverID ?? "?") chars=\(chars.keys.map { $0.uuidString })")
            finish(nil)
            return
        }
        subscribed = 0
        for (uuid, c) in chars where notifySet.contains(shortUUID(uuid)) {
            p.setNotifyValue(true, for: c)
        }
    }

    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        guard let d = driver else { return }
        let notifySet = Set(d.notifyUUIDs.map { shortUUID($0) })
        guard notifySet.contains(shortUUID(c.uuid)) else { return }
        if !c.isNotifying { finish(nil); return }
        subscribed += 1
        if subscribed >= d.notifyUUIDs.count {
            bleQueue.async { [weak self] in self?.startQueries() }
        }
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard let d = driver, let data = c.value, let s = d.parseStatus(data, from: c.uuid) else { return }
        merge(s)
    }
}

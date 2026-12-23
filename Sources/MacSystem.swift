import Foundation

/// Mac 本机传感器与风扇快照（AppleSMC 读取免 root；写入需特权 helper）
struct MacSnapshot {
    var cpu: Double?
    var cpuMax: Double?
    var gpu: Double?
    var ssd: Double?
    var battery: Double?
    var ambient: Double?
    var memory: Double?
    var sensors: [(key: String, category: String, celsius: Double)] = []
    var fans: [FanState] = []

    var summaryLine: String {
        let c = cpuMax.map { String(format: "%.0f°", $0) } ?? "--"
        let g = gpu.map { String(format: "%.0f°", $0) } ?? "--"
        let f = fans.first.map { "\(Int($0.actualRpm)) RPM" } ?? "无风扇"
        return "CPU \(c) · GPU \(g) · Mac 风扇 \(f)"
    }
}

final class MacSystemMonitor {
    static let helperPath = "/Library/PrivilegedHelperTools/com.coolbar.helper"
    private let smc = SMCService()

    init() { try? smc.open() }
    deinit { smc.close() }

    static var helperInstalled: Bool {
        FileManager.default.isExecutableFile(atPath: helperPath)
    }

    func snapshot() -> MacSnapshot {
        var s = MacSnapshot()
        let keys = (try? smc.temperatureKeys()) ?? []
        var cpu: [Double] = []
        var gpu: [Double] = []
        for k in keys {
            guard let desc = SensorCatalog.descriptor(for: k),
                  let v = try? smc.readKey(k), v > -50, v < 130 else { continue }
            s.sensors.append((k, desc.category.rawValue, v))
            switch desc.category {
            case .cpu: cpu.append(v)
            case .gpu: gpu.append(v)
            case .ssd: s.ssd = max(s.ssd ?? -999, v)
            case .battery: s.battery = max(s.battery ?? -999, v)
            case .ambient: s.ambient = max(s.ambient ?? -999, v)
            case .memory: s.memory = max(s.memory ?? -999, v)
            default: break
            }
        }
        s.cpu = cpu.isEmpty ? nil : cpu.reduce(0, +) / Double(cpu.count)
        s.cpuMax = cpu.max()
        s.gpu = gpu.isEmpty ? nil : gpu.reduce(0, +) / Double(gpu.count)

        let driver = FanHardwareDriver(device: smc)
        for i in 0..<driver.fanCount() {
            if let f = try? driver.state(fanIndex: i) { s.fans.append(f) }
        }
        return s
    }

    @discardableResult
    static func runHelper(_ args: [String]) -> (Bool, String) {
        guard helperInstalled else { return (false, "控制服务未安装") }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: helperPath)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = pipe
        do { try p.run(); p.waitUntilExit() }
        catch { return (false, error.localizedDescription) }
        let text = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return (p.terminationStatus == 0, text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// 参照 TG Pro 的温度曲线：按 CPU 最高温映射目标转速
    static func curveRPM(temp: Double?, limits: FanLimits, profile: String) -> Double {
        guard let t = temp, limits.isUsable else { return limits.minRpm }
        let span = limits.normalizedMax - limits.minRpm
        let ratio: Double
        switch profile {
        case "quiet":     // 静音：65°C 前不干预，95°C 满速
            ratio = t <= 65 ? 0 : min(1, (t - 65) / 30)
        case "performance": // 性能：45°C 起 35%，85°C 满速
            ratio = min(1, max(0.35, (t - 45) / 40))
        case "max":       // 全速
            ratio = 1
        default:          // 均衡：55°C 起 20%，90°C 满速
            ratio = min(1, max(0.2, (t - 55) / 35))
        }
        return limits.minRpm + span * ratio
    }
}

import Foundation

/// CoolBar 特权辅助程序（setuid root，仅由 CoolBar.app 调用）
/// 支持的命令：status / set <fanIndex> <rpm> / auto <fanIndex>
/// SMC 核心来自 FunFan（MIT），写入前钳制到硬件 F*Mn–F*Mx 并套用高温安全下限。

func die(_ msg: String, _ code: Int32 = 1) -> Never {
    print(msg)
    exit(code)
}

guard getuid() == 0 else { die("ROOT_REQUIRED") }

let smc = SMCService()
do { try smc.open() } catch { die("SMC_OPEN_FAILED") }
let driver = FanHardwareDriver(device: smc)
let args = CommandLine.arguments
let cmd = args.count > 1 ? args[1] : "status"

func cpuDieTemp() -> Double? {
    let keys = (try? smc.temperatureKeys()) ?? []
    var vals: [Double] = []
    for k in keys {
        guard let desc = SensorCatalog.descriptor(for: k), desc.category == .cpu,
              let v = try? smc.readKey(k), v > 0, v < 120 else { continue }
        vals.append(v)
    }
    return vals.max()
}

switch cmd {
case "status":
    let n = driver.fanCount()
    if n == 0 { print("NO_FANS") }
    for i in 0..<n {
        if let f = try? driver.state(fanIndex: i) {
            print("FAN \(i) actual=\(Int(f.actualRpm)) target=\(Int(f.targetRpm)) min=\(Int(f.minRpm)) max=\(Int(f.maxRpm)) manual=\(f.isManual ? 1 : 0)")
        }
    }
case "set":
    guard args.count >= 4, let idx = Int(args[2]), let rpm = Double(args[3]) else {
        die("USAGE: set <fanIndex> <rpm>", 2)
    }
    do {
        let st = try driver.state(fanIndex: idx)
        _ = try driver.setTarget(fanIndex: idx, rpm: rpm, limits: st.limits, dieCelsius: cpuDieTemp())
        print("OK")
    } catch { die("SET_FAILED: \(error)") }
case "auto":
    guard args.count >= 3, let idx = Int(args[2]) else { die("USAGE: auto <fanIndex>", 2) }
    do {
        try driver.restoreAuto(fanIndex: idx)
        print("OK")
    } catch { die("AUTO_FAILED: \(error)") }
default:
    die("USAGE: status | set <fanIndex> <rpm> | auto <fanIndex>", 2)
}

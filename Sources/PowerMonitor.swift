import Foundation
import IOKit

/// 通过 IOKit 读取 Mac 充电器规格与 USB-C 端口实时输出功率
struct PowerInfo {
    var adapterWatts: Int?
    var adapterVoltage: Int?      // mV
    var adapterCurrent: Int?      // mA
    var pdProfile: Int?
    var portOutputs: [(index: Int, volts: Int, mA: Int, watts: Double)] = []

    var adapterLine: String {
        guard let w = adapterWatts else { return "充电器规格：未检测到" }
        let v = adapterVoltage.map { String(format: "%.1fV", Double($0) / 1000.0) } ?? "—"
        let a = adapterCurrent.map { "\($0)mA" } ?? "—"
        let pd = pdProfile.map { "PD 档 \($0)" } ?? ""
        return "充电器 \(w)W · \(v) / \(a) \(pd)"
    }

    /// 飞智 B8X 满血超频（5700 RPM）建议 PD 30W（12V 2.5A）以上
    var supplyVerdict: String {
        guard let w = adapterWatts else { return "无法判定（散热器若用独立充电头，请确认 ≥30W PD）" }
        if w >= 30 { return "供电充足（≥30W），可满血超频 5700 RPM" }
        return "仅 \(w)W，低于 30W 建议，超频可能达不到 5700 RPM"
    }
}

enum PowerMonitor {
    static func read() -> PowerInfo {
        var info = PowerInfo()
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return info }
        defer { IOObjectRelease(service) }

        if let d = property(service, "AdapterDetails") as? [String: Any] {
            info.adapterWatts = (d["Watts"] as? NSNumber)?.intValue
            info.adapterVoltage = (d["AdapterVoltage"] as? NSNumber)?.intValue
            info.adapterCurrent = (d["Current"] as? NSNumber)?.intValue
            info.pdProfile = (d["UsbHvcHvcIndex"] as? NSNumber)?.intValue
        }
        if let arr = property(service, "PowerOutDetails") as? [[String: Any]] {
            for p in arr {
                let idx = (p["PortIndex"] as? NSNumber)?.intValue ?? -1
                let v = (p["ConfiguredVoltage"] as? NSNumber)?.intValue ?? 0
                let c = (p["Current"] as? NSNumber)?.intValue ?? 0
                let w = (p["Watts"] as? NSNumber)?.doubleValue ?? 0
                if v > 0 || c > 0 || w > 0 {
                    info.portOutputs.append((idx, v, c, w))
                }
            }
        }
        return info
    }

    private static func property(_ service: io_object_t, _ name: String) -> Any? {
        guard let cf = IORegistryEntryCreateCFProperty(service, name as CFString, kCFAllocatorDefault, 0) else {
            return nil
        }
        return cf.takeRetainedValue()
    }
}

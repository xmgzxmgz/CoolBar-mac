import Foundation
import CoreBluetooth

/// 飞智 BS 系列笔记本散热支架（BS2 / BS2 Pro / BS3 / BS3 Pro）
/// 协议来源：ElXreno/flydigictl 固件逆向、zhugeshu/Flydigi-BS2-Pro-Controller
final class FlydigiBSDriver: CoolerDriver {
    static let id = "flydigi-bs"
    static let displayName = "飞智 BS 系列"
    static let status: DriverStatus = .protocolOnly
    static let models = "BS2 / BS2 Pro / BS3 / BS3 Pro（BLE HID）"

    private static let service = CBUUID(string: "FFF0")
    static func matches(name: String, serviceUUIDs: [String], manufacturerData: Data?) -> Bool {
        let n = name.lowercased()
        if n.contains("b8x") || n.contains("b9x") || n.contains("b6x") { return false }
        if n.contains("bs1") || n.contains("bs2") || n.contains("bs3") { return true }
        return serviceUUIDs.contains("FFF0") && n.contains("flydigi")
    }

    let notifyUUIDs: [CBUUID] = [CBUUID(string: "FFF1")]
    let writeUUID = CBUUID(string: "FFF2")

    /// 5A A5 | cmd | len | payload | checksum，len = 2 + payload.count
    private func frame(_ cmd: UInt8, _ payload: [UInt8] = []) -> [UInt8] {
        let len = UInt8(2 + payload.count)
        let sum = checksum8([cmd, len] + payload)
        return [0x5A, 0xA5, cmd, len] + payload + [sum]
    }

    func queryCommands() -> [[UInt8]] {
        [frame(0x22), frame(0x25), frame(0x45)]
    }

    func parseStatus(_ data: Data, from uuid: CBUUID) -> CoolerStatus? {
        let b = [UInt8](data)
        guard b.count >= 5, b[0] == 0x5A, b[1] == 0xA5 else { return nil }
        let cmd = b[2]
        let payload = Array(b[4..<min(b.count - 1, 4 + Int(b[3]) - 2)])
        switch cmd {
        case 0x22 where payload.count >= 4:
            let rpm = Int(payload[0]) | (Int(payload[1]) << 8)
            return CoolerStatus(rpm: rpm, mode: "实时 \(rpm) RPM", modeValue: 0)
        case 0x25 where !payload.isEmpty:
            return CoolerStatus(mode: payload[0] == 0 ? "智能变频" : "档位 \(payload[0])",
                                modeValue: payload[0] == 0 ? 0 : 1)
        case 0x45 where !payload.isEmpty:
            return CoolerStatus(light: payload[0] != 0)
        case 0xEF where b.count >= 16:
            let rpm = Int(b[8]) | (Int(b[9]) << 8)
            return CoolerStatus(rpm: rpm, light: b[13] != 0)
        default:
            return nil
        }
    }

    func commands(for action: CoolerAction, current: CoolerStatus?) -> [[UInt8]] {
        let setRPM: (Int) -> [UInt8] = { rpm in
            let r = max(1300, min(4000, rpm))
            return self.frame(0x21, [UInt8(r & 0xFF), UInt8(r >> 8)])
        }
        switch action {
        case .boost: return [frame(0x23), setRPM(4000)]
        case .smart: return [frame(0x23), setRPM(3000)]
        case .standby: return [frame(0x24), frame(0x08, [0x00])]
        case .light(let on): return [frame(0x46, [on ? 1 : 0])]
        case .fanPercent(let p): return [frame(0x23), setRPM(1700 + p * 23)]
        case .cooling(let on): return on ? [frame(0x23), setRPM(3000)] : [frame(0x24), frame(0x08, [0x00])]
        }
    }
}

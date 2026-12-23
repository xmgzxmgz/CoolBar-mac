import Foundation
import CoreBluetooth

/// 飞智 B8X 手机磁吸散热器（协议：shaoyou11/ha-flydigi-b8x，本机实机验证）
final class FlydigiB8XDriver: CoolerDriver {
    static let id = "flydigi-b8x"
    static let displayName = "飞智 B8X"
    static let status: DriverStatus = .verified
    static let models = "B8X"

    private static let service = CBUUID(string: "FFE0")
    static func matches(name: String, serviceUUIDs: [String], manufacturerData: Data?) -> Bool {
        let n = name.lowercased()
        if n.contains("b8x") { return true }
        return serviceUUIDs.contains("FFE0") && n.contains("flydigi")
    }

    let notifyUUIDs: [CBUUID] = [CBUUID(string: "FFE4")]
    let writeUUID = CBUUID(string: "FFE1")

    func queryCommands() -> [[UInt8]] { [[0x13]] }

    func parseStatus(_ data: Data, from uuid: CBUUID) -> CoolerStatus? {
        let b = [UInt8](data)
        guard b.count == 20, b[0] == 0x13, b[8] <= 9, b[14] == 0 || b[14] == 255 else { return nil }
        let signed: (UInt8) -> Int = { $0 < 128 ? Int($0) : Int($0) - 256 }
        let cold = Double(signed(b[7])) + Double(b[8]) / 10.0
        let mode = Int(b[2]) >> 4
        return CoolerStatus(
            cold: cold,
            hot: signed(b[9]),
            rpm: Int(b[12]) * 100 + Int(b[13]),
            light: b[14] == 255,
            mode: mode == 0 ? "智能变频" : "固定功率",
            modeValue: mode,
            wind: Int(b[4]) * 100 + Int(b[5]),
            detail: "制冷档 \(b[3])",
            rawFrame: data
        )
    }

    func commands(for action: CoolerAction, current: CoolerStatus?) -> [[UInt8]] {
        switch action {
        case .light(let on):
            return [[0x10, on ? 255 : 0]]
        case .boost, .smart, .standby, .fanPercent:
            let raw = current?.rawFrame ?? Data(repeating: 0, count: 20)
            let reserved = raw.count >= 7 ? raw[6] : 0
            // 0x20 帧的 cold 必须同时写入 d[2] 与基准位 d[6]，否则固件忽略制冷档调整
            let mode: UInt8
            let wind: Int
            let cold: UInt8
            switch action {
            case .boost: mode = 1; wind = 5700; cold = 175   // 官方「超频模式」实测参数
            case .fanPercent(let p): mode = 0; wind = 4000 + Int((Double(max(0, min(100, p))) / 100.0 * 17.0).rounded()) * 100; cold = 92
            default: mode = 0; wind = 4000; cold = 92
            }
            return [[0x20, mode, cold, UInt8(wind / 100), UInt8(wind % 100), reserved, cold, 40, 0]]
        case .cooling:
            return [] // B8X 无软件主电源/暂停制冷 opcode
        }
    }
}

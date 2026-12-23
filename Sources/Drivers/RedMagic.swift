import Foundation
import CoreBluetooth

/// 红魔 REDMAGIC VC Cooler 6 Pro（协议来源：hajarrashidi/redmagic-cooler-mac）
final class RedMagicDriver: CoolerDriver {
    static let id = "redmagic-vc6pro"
    static let displayName = "红魔 VC Cooler 6 Pro"
    static let status: DriverStatus = .protocolOnly
    static let models = "VC Cooler 6 Pro (RM Magcooler 6pro)"

    private static let service = CBUUID(string: "d52082ad-e805-9f97-9d4e-1c682d9c9ce6")
    private static let modeChar   = CBUUID(string: "1011")
    private static let fanChar    = CBUUID(string: "1012")
    private static let lightChar  = CBUUID(string: "1013")
    private static let telemetry  = CBUUID(string: "1016")

    static func matches(name: String, serviceUUIDs: [String], manufacturerData: Data?) -> Bool {
        if serviceUUIDs.contains("D52082AD-E805-9F97-9D4E-1C682D9C9CE6") { return true }
        let n = name.lowercased()
        guard n.contains("magcooler") || n.contains("redmagic") || n.contains("red magic") || n.contains("vc cooler") else { return false }
        return !n.contains("blackshark") && !n.contains("black shark") && !n.contains("4pro") && !n.contains("5pro")
    }

    let notifyUUIDs: [CBUUID] = [RedMagicDriver.telemetry]
    let writeUUID = RedMagicDriver.modeChar
    var expectsAck: Bool { false }

    func queryCommands() -> [[UInt8]] { [] } // 遥测由设备周期推送
    func parseStatus(_ data: Data, from uuid: CBUUID) -> CoolerStatus? {
        let b = [UInt8](data)
        guard b.count >= 8, b[0] == 0xAA else { return nil }
        let rpm = b.count >= 15 ? Int(b[13]) | (Int(b[14]) << 8) : nil
        let modeName: String
        let modeVal: Int
        switch b[1] {
        case 0x03: modeName = "制冷关闭"; modeVal = 2
        case 0x08, 0x07: modeName = "强冷"; modeVal = 1
        default: modeName = "制冷中"; modeVal = 0
        }
        return CoolerStatus(cold: Double(Int(b[2])), hot: Int(b[3]), rpm: rpm,
                            mode: modeName, modeValue: modeVal, detail: "环境 \(b[7])°C")
    }

    func commands(for action: CoolerAction, current: CoolerStatus?) -> [[UInt8]] {
        // 红魔使用多个独立特征
        []
    }

    func commandTargets(for action: CoolerAction, current: CoolerStatus?) -> [(CBUUID, [UInt8])] {
        switch action {
        case .boost:
            return [(RedMagicDriver.modeChar, [0x08]), (RedMagicDriver.fanChar, [100])]
        case .smart:
            return [(RedMagicDriver.modeChar, [0x02]), (RedMagicDriver.fanChar, [60])]
        case .standby:
            return [(RedMagicDriver.modeChar, [0x03]), (RedMagicDriver.fanChar, [0])]
        case .light(let on):
            return [(RedMagicDriver.lightChar, on ? [0x01, 0x00, 0x74, 0xFF] : [0x00, 0, 0, 0])]
        case .fanPercent(let p):
            return [(RedMagicDriver.fanChar, [UInt8(max(0, min(100, p)))])]
        case .cooling(let on):
            return [(RedMagicDriver.modeChar, [on ? 0x02 : 0x03])]
        }
    }
}

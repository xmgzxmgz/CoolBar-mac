import Foundation
import CoreBluetooth

/// 黑鲨散热器协议（来源：Spillmaker/BlackSharkLib.swift、jdbscxz/BlackSharkCooler）
enum BlackSharkProtocol {
    static let svc6 = CBUUID(string: "0000F530-1212-EFDE-1523-785FEABCD123")
    static let write6 = CBUUID(string: "0000F532-1212-EFDE-1523-785FEABCD123")
    static let notify6 = CBUUID(string: "0000F531-1212-EFDE-1523-785FEABCD123")

    static let svc45 = CBUUID(string: "0000A0A0-3C17-D293-8E48-14FE2E4DA212")
    static let write45 = CBUUID(string: "A001")
    static let notify45 = CBUUID(string: "A002")

    static func nameLooksLikeBlackShark(_ name: String) -> Bool {
        let n = name.lowercased()
        return (n.contains("blackshark") || n.contains("black shark") || n.contains("magcooler"))
    }

    /// 6 Pro A5 帧解析，校验和为前 n-1 字节之和低 8 位
    static func parseA5(_ data: Data) -> CoolerStatus? {
        let b = [UInt8](data)
        guard b.count >= 5, b[0] == 0xA5, checksum8(Array(b.dropLast())) == b.last else { return nil }
        switch b[2] {
        case 0x05:
            guard b.count >= 10 else { return nil }
            return CoolerStatus(cold: Double(Int(Int8(bitPattern: b[3]))),
                                hot: Int(Int8(bitPattern: b[4])),
                                rpm: Int(b[5]) | (Int(b[6]) << 8),
                                power: Double(b[7]),
                                mode: "实时遥测",
                                detail: "功率 \(b[7])W")
        case 0x41:
            guard b.count >= 4 else { return nil }
            let mode: String
            let val: Int
            switch b[3] {
            case 0x00: mode = "超频"; val = 1
            case 0x01: mode = "智享"; val = 0
            case 0x02: mode = "静音"; val = 2
            default: mode = "模式 \(b[3])"; val = 0
            }
            return CoolerStatus(mode: mode, modeValue: val)
        case 0x11:
            guard b.count >= 4 else { return nil }
            return CoolerStatus(light: b[3] == 0x00)
        case 0x07:
            guard b.count >= 4 else { return nil }
            return CoolerStatus(mode: b[3] == 0x01 ? "已暂停制冷" : "运行中",
                                modeValue: b[3] == 0x01 ? 2 : 0)
        default:
            return nil
        }
    }

    /// 4 Pro / 5 Pro 通知帧解析
    static func parse45(_ data: Data, is5Pro: Bool) -> CoolerStatus? {
        let b = [UInt8](data)
        if b[0] == 0x89 && b.count >= 9 {
            let rpm = Int(b[6]) | (Int(b[7]) << 8)
            return CoolerStatus(cold: Double(Int(Int8(bitPattern: b[4]))),
                                hot: Int(Int8(bitPattern: b[5])),
                                rpm: rpm, power: Double(b[8]),
                                mode: "自定义 \(b[8])", modeValue: b[8] >= 4 ? 1 : 0,
                                detail: "功率档 \(b[8])")
        }
        if b.count >= 8 && b[1] == 0x06 && b[2] == 0x00 {
            return CoolerStatus(cold: Double(Int(Int8(bitPattern: b[5]))),
                                hot: Int(Int8(bitPattern: b[7])))
        }
        if b.count >= 5 && b[1] == 0x02 && b[2] == 0x10 {
            return CoolerStatus(wind: max(0, min(100, 100 - Int(b[4]))))
        }
        return nil
    }

    static let ledOff4 = Data([
        0x2f, 0x01, 0x20, 0x00, 0x01, 0x00, 0xff, 0xff, 0xff, 0x00, 0x01,
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
    ])
    static let ledOn4 = Data([
        0x2f, 0x01, 0x20, 0x00, 0x06, 0x00, 0xff, 0xff, 0xff, 0x00, 0x01,
        0x00, 0x74, 0xff, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
    ])
    static func led5(_ on: Bool) -> [UInt8] {
        [0x10, 0x01, 0x10, 0x00, 0x00, 0x09, 0xff, 0x00, 0x64, 0x01,
         on ? 0x00 : 0, on ? 0x74 : 0, on ? 0xff : 0, 0, 0, 0]
    }
}

/// 黑鲨冰封制冷背夹 6 Pro（F530 / A5 帧）
final class BlackShark6ProDriver: CoolerDriver {
    static let id = "blackshark-6pro"
    static let displayName = "黑鲨冰封 6 Pro"
    static let status: DriverStatus = .protocolOnly
    static let models = "MagCooler 6 Pro"

    static func matches(name: String, serviceUUIDs: [String], manufacturerData: Data?) -> Bool {
        let n = name.lowercased()
        if serviceUUIDs.contains("0000F530-1212-EFDE-1523-785FEABCD123") { return true }
        return BlackSharkProtocol.nameLooksLikeBlackShark(name) && (n.contains("6pro") || n.contains("6 pro"))
    }

    let notifyUUIDs: [CBUUID] = [BlackSharkProtocol.notify6]
    let writeUUID = BlackSharkProtocol.write6
    let writeType: CBCharacteristicWriteType = .withoutResponse

    func queryCommands() -> [[UInt8]] {
        [[0xA5, 0x04, 0x05, 0xAE], [0xA5, 0x04, 0x41, 0xEA], [0xA5, 0x04, 0x11, 0xBA]]
    }

    func parseStatus(_ data: Data, from uuid: CBUUID) -> CoolerStatus? {
        BlackSharkProtocol.parseA5(data)
    }

    func commands(for action: CoolerAction, current: CoolerStatus?) -> [[UInt8]] {
        switch action {
        case .boost: return [[0xA5, 0x06, 0x40, 0x00, 0x00, 0xEB]]
        case .smart: return [[0xA5, 0x06, 0x40, 0x01, 0x00, 0xEC]]
        case .standby: return [[0xA5, 0x05, 0x06, 0x01, 0xB1]]
        case .light(let on): return [on ? [0xA5, 0x05, 0x10, 0x00, 0xBA] : [0xA5, 0x05, 0x10, 0x03, 0xBD]]
        case .cooling(let on): return [on ? [0xA5, 0x05, 0x06, 0x00, 0xB0] : [0xA5, 0x05, 0x06, 0x01, 0xB1]]
        case .fanPercent: return [] // 6 Pro 风扇随模式联动
        }
    }
}

/// 黑鲨冰封 4 Pro（A0A0 / 05 命令族）
final class BlackShark4ProDriver: CoolerDriver {
    static let id = "blackshark-4pro"
    static let displayName = "黑鲨冰封 4 Pro"
    static let status: DriverStatus = .protocolOnly
    static let models = "MagCooler 4 Pro"

    static func matches(name: String, serviceUUIDs: [String], manufacturerData: Data?) -> Bool {
        let n = name.lowercased()
        // 4 Pro / 5 Pro 共用 PCB 与厂商数据，仅凭广播名区分，避免误驱动
        return BlackSharkProtocol.nameLooksLikeBlackShark(n) && n.contains("4pro")
    }

    let notifyUUIDs: [CBUUID] = [BlackSharkProtocol.notify45]
    let writeUUID = BlackSharkProtocol.write45
    let writeType: CBCharacteristicWriteType = .withoutResponse
    var expectsAck: Bool { false }

    func queryCommands() -> [[UInt8]] { [[0x05, 0x06, 0x00, 0x00, 0x00]] }
    func parseStatus(_ data: Data, from uuid: CBUUID) -> CoolerStatus? {
        BlackSharkProtocol.parse45(data, is5Pro: false)
    }

    func commands(for action: CoolerAction, current: CoolerStatus?) -> [[UInt8]] {
        let fan: (Int) -> [UInt8] = { [0x05, 0x02, 0x00, 0x00, $0 == 0 ? 0xFB : UInt8(100 - $0)] }
        let power: (Int) -> [UInt8] = { [0x05, 0x05, 0x00, 0x00, $0 == 0 ? 0xFB : UInt8(100 - $0)] }
        switch action {
        case .boost: return [fan(100), power(100)]
        case .smart: return [fan(70), power(70)]
        case .standby: return [power(0), fan(0)]
        case .light(let on): return [[UInt8](on ? BlackSharkProtocol.ledOn4 : BlackSharkProtocol.ledOff4)]
        case .fanPercent(let p): return [fan(max(0, min(100, p)))]
        case .cooling(let on): return [power(on ? 70 : 0)]
        }
    }
}

/// 黑鲨冰封 5 Pro（A0A0 / 强度档）
final class BlackShark5ProDriver: CoolerDriver {
    static let id = "blackshark-5pro"
    static let displayName = "黑鲨冰封 5 Pro"
    static let status: DriverStatus = .protocolOnly
    static let models = "MagCooler 5 Pro"

    static func matches(name: String, serviceUUIDs: [String], manufacturerData: Data?) -> Bool {
        let n = name.lowercased()
        return BlackSharkProtocol.nameLooksLikeBlackShark(n) && n.contains("5pro")
    }

    let notifyUUIDs: [CBUUID] = [BlackSharkProtocol.notify45]
    let writeUUID = BlackSharkProtocol.write45
    let writeType: CBCharacteristicWriteType = .withoutResponse
    var expectsAck: Bool { false }

    func queryCommands() -> [[UInt8]] { [[0x05, 0x06, 0x20, 0x00, 0x00]] }
    func parseStatus(_ data: Data, from uuid: CBUUID) -> CoolerStatus? {
        BlackSharkProtocol.parse45(data, is5Pro: true)
    }

    func commands(for action: CoolerAction, current: CoolerStatus?) -> [[UInt8]] {
        let intensity: (UInt8) -> [UInt8] = { [0x06, 0x05, 0x00, 0x00, 0x04, $0] }
        switch action {
        case .boost: return [intensity(5), [0x05, 0x07, 0x00, 0x00, 0x00]]
        case .smart: return [intensity(3), [0x05, 0x07, 0x00, 0x00, 0x00]]
        case .standby: return [[0x05, 0x07, 0x00, 0x00, 0x01], intensity(1)]
        case .light(let on): return [BlackSharkProtocol.led5(on)]
        case .cooling(let on): return [[0x05, 0x07, 0x00, 0x00, on ? 0x00 : 0x01]]
        case .fanPercent(let p): return [intensity(UInt8(max(1, min(5, (p + 19) / 20))))]
        }
    }
}

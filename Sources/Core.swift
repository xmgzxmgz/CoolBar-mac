import Foundation
import CoreBluetooth

// MARK: - 统一状态模型

struct CoolerStatus {
    var cold: Double?       // 冷面温度 °C
    var hot: Int?           // 热端温度 °C
    var rpm: Int?           // 实际风扇转速
    var power: Double?      // 功率 W（若设备上报）
    var light: Bool?        // 灯是否开启
    var mode: String = "—"  // 模式显示名
    var modeValue: Int = 0  // 0=智能/自动, 1=手动/强冷, 2=待机/停止
    var wind: Int?          // 风速设定（若设备上报）
    var detail: String = "" // 附加说明
    var rawFrame: Data?     // 原始状态帧（驱动构造后续命令用）

    var menuLine: String {
        let c = cold.map { String(format: "%.1f°C", $0) } ?? "--"
        let h = hot.map { "\($0)°C" } ?? "--"
        let r = rpm.map { "\($0) RPM" } ?? "--"
        let l = light.map { $0 ? "灯开" : "灯关" } ?? "灯—"
        return "冷面 \(c) · 热端 \(h) · \(r) · \(l)"
    }

    var barTitle: String {
        guard let c = cold else { return "❄ --" }
        return String(format: "❄ %.1f°", c)
    }
}

enum CoolerAction {
    case boost                 // 一键强冷
    case smart                 // 智能 / 标准
    case standby               // 待机 / 最低档 / 暂停制冷
    case light(Bool)
    case fanPercent(Int)       // 0-100（支持的驱动）
    case cooling(Bool)         // 暂停/恢复制冷（支持的驱动）
}

enum DriverStatus: String {
    case verified = "实机验证"
    case protocolOnly = "协议已逆向（未实机验证）"
}

// MARK: - 驱动接口

/// 每个散热器驱动只需实现：识别、GATT 特征、查询帧、状态解析、控制帧。
protocol CoolerDriver {
    init()
    static var id: String { get }
    static var displayName: String { get }
    static var status: DriverStatus { get }
    static var models: String { get }
    static func matches(name: String, serviceUUIDs: [String], manufacturerData: Data?) -> Bool

    /// 需要订阅的通知特征
    var notifyUUIDs: [CBUUID] { get }
    /// 写入特征
    var writeUUID: CBUUID { get }
    /// 写入类型（默认 .withResponse）
    var writeType: CBCharacteristicWriteType { get }

    /// 连接并订阅完成后依次下发的查询帧（用于触发状态通知）
    func queryCommands() -> [[UInt8]]
    /// 查询帧及其目标特征（多写特征设备可覆写）
    func queryTargets() -> [(CBUUID, [UInt8])]
    /// 解析通知帧；返回 nil 表示忽略
    func parseStatus(_ data: Data, from uuid: CBUUID) -> CoolerStatus?
    /// 将统一动作编码为设备帧；返回空数组表示不支持该动作
    func commands(for action: CoolerAction, current: CoolerStatus?) -> [[UInt8]]
    /// 控制帧及其目标特征（多写特征设备可覆写）
    func commandTargets(for action: CoolerAction, current: CoolerStatus?) -> [(CBUUID, [UInt8])]
    /// 动作是否需要等待回包确认（默认 true）
    var expectsAck: Bool { get }
}

extension CoolerDriver {
    var writeType: CBCharacteristicWriteType { .withResponse }
    var expectsAck: Bool { true }
    func queryTargets() -> [(CBUUID, [UInt8])] {
        queryCommands().map { (writeUUID, $0) }
    }
    func commandTargets(for action: CoolerAction, current: CoolerStatus?) -> [(CBUUID, [UInt8])] {
        commands(for: action, current: current).map { (writeUUID, $0) }
    }
}

// MARK: - 驱动注册表

struct DetectedDevice {
    var name: String
    let identifier: UUID
    let rssi: Int
    let driverID: String?
    let serviceUUIDs: [String]
}

enum DriverRegistry {
    static let all: [any CoolerDriver.Type] = [
        FlydigiB8XDriver.self,
        FlydigiBSDriver.self,
        BlackShark6ProDriver.self,
        BlackShark5ProDriver.self,
        BlackShark4ProDriver.self,
        RedMagicDriver.self,
    ]

    static func driver(for id: String) -> (any CoolerDriver.Type)? {
        all.first { $0.id == id }
    }

    static func match(name: String, serviceUUIDs: [String], manufacturerData: Data?) -> (any CoolerDriver.Type)? {
        for type in all {
            if type.matches(name: name, serviceUUIDs: serviceUUIDs, manufacturerData: manufacturerData) {
                return type
            }
        }
        return nil
    }

    /// 未匹配驱动但可能是散热器（用于提示用户贡献抓包）
    static func looksLikeCooler(_ name: String) -> Bool {
        let s = name.lowercased()
        let hints = ["cooler", "flydigi", "bs1", "bs2", "bs3", "blackshark", "black shark",
                     "magcooler", "redmagic", "red magic", "vc cooler", "nubia", "rog", "shark"]
        return hints.contains { s.contains($0) }
    }
}

// MARK: - 通用工具

func checksum8(_ bytes: [UInt8]) -> UInt8 {
    UInt8(bytes.reduce(0) { ($0 + Int($1)) & 0xFF })
}

func hex(_ bytes: [UInt8]) -> String {
    bytes.map { String(format: "%02x", $0) }.joined()
}

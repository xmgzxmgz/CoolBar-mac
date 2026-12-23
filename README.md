# CoolBar

macOS 菜单栏散热器控制工具，统一驱动架构，无第三方依赖（Swift + AppKit + CoreBluetooth）。

一次连接短事务完成后立即断开，不长期占用 BLE，可与手机厂商 App 交替使用。

## 驱动与设备支持

> 市面散热器的 BLE 协议基本都是私有的，没有官方 SDK。CoolBar 采用**插件化驱动注册表**：已逆向并公开的协议直接内置，未公开协议按模板贡献抓包即可接入。「支持所有型号」是架构目标，而非已逐台实机验证的承诺。

| 驱动 ID | 品牌 / 型号 | 状态 | 协议来源 |
|---|---|---|---|
| `flydigi-b8x` | 飞智 B8X 磁吸散热器 | ✅ **实机验证** | [shaoyou11/ha-flydigi-b8x](https://github.com/shaoyou11/ha-flydigi-b8x) |
| `flydigi-bs` | 飞智 BS2 / BS2 Pro / BS3 / BS3 Pro（BLE HID） | ⚙️ 协议已逆向，未实机验证 | [ElXreno/flydigictl](https://github.com/ElXreno/flydigictl)、[zhugeshu/Flydigi-BS2-Pro-Controller](https://github.com/zhugeshu/Flydigi-BS2-Pro-Controller) |
| `blackshark-6pro` | 黑鲨冰封 MagCooler 6 Pro | ⚙️ 协议已逆向，未实机验证 | [jdbscxz/BlackSharkCooler](https://github.com/jdbscxz/BlackSharkCooler) |
| `blackshark-5pro` | 黑鲨冰封 MagCooler 5 Pro | ⚙️ 协议已逆向，未实机验证 | [Spillmaker/BlackSharkLib.swift](https://github.com/Spillmaker/BlackSharkLib.swift) |
| `blackshark-4pro` | 黑鲨冰封 MagCooler 4 Pro | ⚙️ 协议已逆向，未实机验证 | [Spillmaker/BlackSharkLib.swift](https://github.com/Spillmaker/BlackSharkLib.swift) |
| `redmagic-vc6pro` | 红魔 VC Cooler 6 Pro（RM Magcooler 6pro） | ⚙️ 协议已逆向，未实机验证 | [hajarrashidi/redmagic-cooler-mac](https://github.com/hajarrashidi/redmagic-cooler-mac) |

未内置的品牌/型号（红魔 8 Pro、ROG、联想拯救者、iQOO、小米、飞智 B6/B7/B9 系列等）：菜单栏「设备」子菜单会显示发现的广播名与信号强度，标注「未支持」，欢迎按下方指南贡献协议抓包。

## 功能

- **一键强冷** `⌘1` / **智能变频** `⌘2` / **待机降频** `⌘3`
- 风速档位、灯光开关 `⌘L`、制冷暂停/恢复 `⌘P`（按驱动能力开放）
- **防冷凝自动停机**：冷面达到阈值（0/2/4/6/8°C，默认 2°C）自动切待机，回温 +3°C 自动恢复原设定
- **定时停止制冷**：15 / 30 / 60 / 120 分钟
- 自动发现与手动锁定设备、开机自启、菜单栏实时显示冷面温度

## 构建与运行

要求 macOS 13+ 与 Xcode Command Line Tools（`xcode-select --install`）。

```bash
git clone https://github.com/xmgzxmgz/CoolBar-mac.git
cd CoolBar-mac
./build.sh
open CoolBar.app
```

首次运行：系统设置 → 隐私与安全性 → 蓝牙，允许 CoolBar 访问蓝牙。

使用前：
1. 散热器通电开机。
2. 退出手机上的厂商 App（BLE 通常只允许一个主机连接）。
3. 菜单栏「设备」可查看已发现的散热器及匹配状态。

## 安全设计

- 仅发送 community 已抓包验证的 opcode；**绝不发送** `0xDF`（飞智 BS 系列擦写固件指令）、`0x06` 恢复出厂、未知 opcode 或超频解锁帧。
- 飞智 B8X 的 `0x20` 帧需将制冷档同时写入 `d[2]` 与基准位 `d[6]` 才生效（92 为基础档；>175 属超频档，一键超频最冷使用 230 + 4500 RPM，并保留防冷凝自动停机保护）。
- 默认开启防冷凝保护，降低过冷结露风险。属非官方逆向项目，使用风险自负。

## 接入新设备

1. **抓包**：iOS/macOS 用 CoreBluetooth 订阅所有 notify 特征并记录写帧；Android 可用 `nRF Connect` 或 HCI snoop log。记录广播名、Service UUID、Write/Notify UUID、查询帧、状态帧格式、控制帧与校验和。
2. **实现驱动**：在 `Sources/Drivers/` 新建文件，实现 `CoolerDriver` 协议（`Core.swift`）：

```swift
final class MyCoolerDriver: CoolerDriver {
    static let id = "brand-model"
    static let displayName = "品牌 型号"
    static let status: DriverStatus = .verified
    static let models = "型号列表"
    static func matches(name: String, serviceUUIDs: [String], manufacturerData: Data?) -> Bool { ... }

    let notifyUUIDs: [CBUUID] = [...]
    let writeUUID: CBUUID = ...
    func queryCommands() -> [[UInt8]] { ... }
    func parseStatus(_ data: Data, from uuid: CBUUID) -> CoolerStatus? { ... }
    func commands(for action: CoolerAction, current: CoolerStatus?) -> [[UInt8]] { ... }
}
```

3. 在 `Core.swift` 的 `DriverRegistry.all` 注册，跑 `./build.sh`，提 PR 并附抓包记录。

## 致谢

本项目协议实现基于以上社区逆向成果，以及 [TIANLI0/THRM](https://github.com/TIANLI0/THRM)、[pgs666/B6-Studio](https://github.com/pgs666/B6-Studio)、[joonhoekim/flydigi-b9x-linux](https://github.com/joonhoekim/flydigi-b9x-linux) 等开源项目。与飞智、黑鲨、红魔等厂商无关。

## License

MIT

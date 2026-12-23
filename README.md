# CoolBar

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Platforms](https://img.shields.io/badge/Platforms-macOS%20%7C%20Windows%20%7C%20Linux-0f766e.svg)](#三端支持)
[![Language](https://img.shields.io/badge/Language-Swift%20%7C%20Go-FA7343.svg)](#三端支持)
[![Release](https://img.shields.io/github/v/release/xmgzxmgz/CoolBar-mac)](https://github.com/xmgzxmgz/CoolBar-mac/releases)
[![Stars](https://img.shields.io/github/stars/xmgzxmgz/CoolBar-mac?style=social)](https://github.com/xmgzxmgz/CoolBar-mac/stargazers)

**多品牌手机/笔记本散热器菜单栏控制 + Mac 本机风扇温控（TG Pro 开源替代）**
Cross-platform BLE cooler controller for Flydigi / Black Shark / REDMAGIC on macOS, Windows & Linux.

关键词 / Topics：`飞智散热器` `飞智 B8X 超频` `黑鲨冰封散热器` `红魔散热器` `手机散热器蓝牙控制` `Mac 风扇控制` `TG Pro 替代` `AppleSMC` `macOS menubar` `Windows tray` `Linux BlueZ` `Flydigi cooler` `BlackShark cooler` `REDMAGIC cooler` `fan curve` `BLE reverse engineering` `Home Assistant`

![CoolBar 菜单栏界面](docs/screenshots/menubar.svg)

> 一次短事务完成后释放 BLE 连接（保活 12 秒空闲断开），可与手机厂商 App 交替使用；仅发送已抓包验证的 opcode，绝不试探会擦写固件的危险指令。

## 三端支持

| 平台 | 实现 | 产物 | 能力 | 状态 |
|---|---|---|---|---|
| **macOS** | 原生 Swift（AppKit + CoreBluetooth + IOKit） | `CoolBar.app` | 外置散热器全功能 + **Mac 本机 210+ 温度探头、内置风扇曲线/固定转速、PD 充电器功率检查** | ✅ 实机验证（Apple Silicon） |
| **Windows** | Go（WinRT BLE + systray） | `coolbar-windows.exe` | 外置散热器托盘 + CLI，温控自动停机/定时 | ✅ 已交叉编译，待实机验证 |
| **Linux** | Go（BlueZ BLE + systemd 守护） | `coolbar-linux` | 外置散热器守护进程 + CLI，温控自动停机/定时 | ✅ 已交叉编译，待实机验证 |

> macOS 原生版提供 Mac 本机风扇控制（需一次管理员授权安装 setuid helper，退出自动恢复系统控制）；Windows/Linux 版提供外置散热器控制与跨平台 CLI。三端共享同一套 Go 协议驱动核心。

## 驱动与设备支持

> 市面散热器的 BLE 协议基本都是私有的，没有官方 SDK。CoolBar 采用**插件化驱动注册表**：已逆向并公开的协议直接内置，未公开协议按模板贡献抓包即可接入。「支持所有型号」是架构目标，而非已逐台实机验证的承诺。

| 驱动 ID | 品牌 / 型号 | 状态 | 协议来源 |
|---|---|---|---|
| `flydigi-b8x` | 飞智 B8X 磁吸散热器 | ✅ **实机验证**（官方超频 175 档 / 5700 RPM） | [shaoyou11/ha-flydigi-b8x](https://github.com/shaoyou11/ha-flydigi-b8x) |
| `flydigi-bs` | 飞智 BS2 / BS2 Pro / BS3 / BS3 Pro（BLE HID） | ⚙️ 协议已逆向，未实机验证 | [ElXreno/flydigictl](https://github.com/ElXreno/flydigictl)、[zhugeshu/Flydigi-BS2-Pro-Controller](https://github.com/zhugeshu/Flydigi-BS2-Pro-Controller) |
| `blackshark-6pro` | 黑鲨冰封 MagCooler 6 Pro | ⚙️ 协议已逆向，未实机验证 | [jdbscxz/BlackSharkCooler](https://github.com/jdbscxz/BlackSharkCooler) |
| `blackshark-5pro` | 黑鲨冰封 MagCooler 5 Pro | ⚙️ 协议已逆向，未实机验证 | [Spillmaker/BlackSharkLib.swift](https://github.com/Spillmaker/BlackSharkLib.swift) |
| `blackshark-4pro` | 黑鲨冰封 MagCooler 4 Pro | ⚙️ 协议已逆向，未实机验证 | [Spillmaker/BlackSharkLib.swift](https://github.com/Spillmaker/BlackSharkLib.swift) |
| `redmagic-vc6pro` | 红魔 VC Cooler 6 Pro（RM Magcooler 6pro） | ⚙️ 协议已逆向，未实机验证 | [hajarrashidi/redmagic-cooler-mac](https://github.com/hajarrashidi/redmagic-cooler-mac) |

未内置的品牌/型号（红魔 8 Pro、ROG、联想拯救者、iQOO、小米、飞智 B6/B7/B9 系列等）：「设备」子菜单会显示发现的广播名与信号强度，标注「未支持」，欢迎按下方指南贡献协议抓包。

## 功能

- **一键超频最冷**：飞智 B8X 按官方 App 实机抓包参数 **制冷档 175 + 5700 RPM**（冷面约 6–8°C） `⌘1` / **智能变频** `⌘2` / **待机** `⌘3`
- 风速档位、灯光开关 `⌘L`、制冷暂停/恢复 `⌘P`（按驱动能力开放）
- **防冷凝自动停机**：冷面达到阈值（0/2/4/6/8°C，默认 2°C）自动切待机，回温 +3°C 自动恢复原设定
- **定时停止制冷**：15 / 30 / 60 / 120 分钟
- **充电器 / 供电功率检查**（macOS）：IOKit 读取 PD 适配器瓦数、电压、电流与 USB-C 端口实时输出，判断 ≥30W 供电是否可满血 5700 RPM
- 自动发现与手动锁定设备、开机自启、菜单栏实时显示外置冷面温度与 Mac CPU 温度
- **刷新频率可调**：1 / 2 / 3 / 5 秒，Mac 本机传感器 1 秒采样

## 安装与构建

### macOS（推荐，原生 App + Mac 风扇控制）
要求 macOS 13+ 与 Xcode Command Line Tools（`xcode-select --install`）。可从 [Releases](https://github.com/xmgzxmgz/CoolBar-mac/releases) 下载 `CoolBar-macOS.zip`，或源码构建：

```bash
git clone https://github.com/xmgzxmgz/CoolBar-mac.git
cd CoolBar-mac
./build.sh
open CoolBar.app
```

> 更新安装前请先移走旧的 `~/Applications/CoolBar.app`，避免 `cp -R` 嵌套旧包。

首次运行：系统设置 → 隐私与安全性 → 蓝牙，允许 CoolBar 访问蓝牙。使用前散热器通电开机，并退出手机厂商 App（BLE 通常只允许一个主机连接）。

### Windows / Linux（跨平台 Go 版）
要求 Go 1.22+，无第三方 GUI 依赖：

```bash
# Windows (在任意平台交叉编译)
CGO_ENABLED=0 GOOS=windows GOARCH=amd64 go build -o coolbar-windows.exe ./cmd/coolbar

# Linux (BlueZ；需要 bluetoothctl 已配对设备)
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -o coolbar-linux ./cmd/coolbar
sudo cp coolbar-linux /usr/local/bin/coolbar
```

Windows 运行 `coolbar-windows.exe` 即托盘常驻；Linux 运行 `coolbar` 即后台守护（可配 systemd user service）。三端通用 CLI：

```bash
coolbar help
coolbar scan
coolbar status
coolbar boost      # 一键超频最冷
coolbar smart
coolbar standby
coolbar light on|off
coolbar fan 5700
```

一键构建全部平台：`./build-all.sh`（CI 见 `.github/workflows/build.yml`）。

## 安全设计

- 仅发送 community 已抓包验证的 opcode；**绝不发送** `0xDF`（飞智 BS 系列擦写固件指令）、`0x06` 恢复出厂、未知 opcode 或超频解锁帧。
- 飞智 B8X 的 `0x20` 帧需将制冷档同时写入 `d[2]` 与基准位 `d[6]` 才生效。官方「超频模式」实机抓包为 **制冷档 175 + 5700 RPM**（冷面约 6–8°C），一键超频最冷按此参数下发，并保留防冷凝自动停机保护。
- 默认开启防冷凝保护，降低过冷结露风险。属非官方逆向项目，使用风险自负。

## Mac 本机监控与风扇控制（参考 TG Pro）

- 通过 AppleSMC 读取 **210+ 个温度传感器**（CPU P/E 簇、GPU、内存、SSD、电池、环境等）与全部内置风扇的实际转速、目标转速、硬件区间。
- 风扇控制模式：**系统自动 / 静音曲线 / 均衡曲线 / 性能曲线 / 全速 / 固定 40–100%**。曲线按 CPU 最高温实时映射，写入前钳制到 `F*Mn–F*Mx` 并套用高温安全下限。
- 首次调速需点菜单栏「启用 Mac 风扇控制」并输入一次管理员密码，安装 setuid root 辅助程序 `/Library/PrivilegedHelperTools/com.coolbar.helper`；**退出 CoolBar 时自动归还系统控制**。仅 Apple Silicon 带风扇机型可用，无风扇 MacBook Air 仅监控。
- SMC 核心代码来自 [lovexiaov/funfan](https://github.com/lovexiaov/funfan)（MIT），已保留其版权声明。SMC 为未公开接口，修改转速风险自负。

## 接入新设备：完整教程

> 未内置的品牌/型号不会自动工作。协议是私有的，需要一次抓包来逆向。按下面 5 步做，通常 30–60 分钟可接入一个新型号。

### 第 1 步：确认广播信息
让散热器通电开机，关闭手机厂商 App，在 CoolBar 菜单「设备」里查看它是否出现在列表中，记下**广播名**、**RSSI** 与 **Service UUID**。若列表为空，先确认蓝牙已授权、设备已进入广播状态。

### 第 2 步：抓包（二选一）
- **Android（推荐，最简单）**：开启「开发者选项 → 启用蓝牙 HCI 信息收集日志」→ 打开厂商 App → 依次操作开关、模式、风速、灯光、定时 → 关闭 App → 执行 `adb pull /sdcard/Android/data/bt_hci_snoop.log` → 用 Wireshark 打开，过滤 `bthci_acl` 与 `btatt`，找对 `FFE1`/`F532` 等特征值的 `Write Command` 与 `Handle Value Notification`。
- **macOS（无需手机）**：用 `nRF Connect` 或写一段 CoreBluetooth 脚本，连接设备后订阅所有 notify 特征，记录厂商 App 操作时收发的十六进制帧。可先复用仓库里的 `Sources/Drivers/FlydigiB8X.swift` 作为扫描/读写模板。

需要记录的最小信息：
| 项目 | 示例（飞智 B8X） |
|---|---|
| 广播名 / Service | `Flydigi B8X` / `FFE0` |
| Write / Notify | `FFE1` / `FFE4` |
| 状态查询帧 | `13` |
| 状态帧 | `13 00 10 5c 2d 00 06 0c 01 24 5c bb 28 00 ff 0b 00 03 00 00`（20 字节） |
| 控制帧 | `20 <mode> <cold> <windHi> <windLo> <reserved> <cold> 28 00`、`10 <ff/00>` |
| 校验 | 无（黑鲨 A5 帧为前 n-1 字节和 & 0xFF；飞智 BS 为 `cmd+len+sum(payload)`） |

### 第 3 步：实现驱动
在 `Sources/Drivers/` 新建 `YourBrand.swift`，实现 `Core.swift` 中的 `CoolerDriver`：

```swift
final class MyCoolerDriver: CoolerDriver {
    static let id = "brand-model"
    static let displayName = "品牌 型号"
    static let status: DriverStatus = .verified
    static let models = "型号列表"
    static func matches(name: String, serviceUUIDs: [String], manufacturerData: Data?) -> Bool {
        name.lowercased().contains("mycooler")
    }

    let notifyUUIDs: [CBUUID] = [CBUUID(string: "FFE4")]
    let writeUUID = CBUUID(string: "FFE1")

    func queryCommands() -> [[UInt8]] { [[0x13]] }
    func parseStatus(_ data: Data, from uuid: CBUUID) -> CoolerStatus? {
        let b = [UInt8](data)
        guard b.count == 20, b[0] == 0x13 else { return nil }
        return CoolerStatus(cold: Double(Int(Int8(bitPattern: b[7]))),
                            hot: Int(Int8(bitPattern: b[9])),
                            rpm: Int(b[12]) * 100 + Int(b[13]),
                            light: b[14] == 255)
    }
    func commands(for action: CoolerAction, current: CoolerStatus?) -> [[UInt8]] {
        switch action {
        case .light(let on): return [[0x10, on ? 255 : 0]]
        case .boost: return [[0x20, 1, 175, 57, 0, 0, 175, 40, 0]] // 官方超频 175 档 / 5700 RPM
        default: return []
        }
    }
}
```

多写特征设备（如红魔的 1011/1012/1013）可覆写 `commandTargets(for:)` 返回 `[(CBUUID, [UInt8])]`。

### 第 4 步：注册并自测
在 `Core.swift` 的 `DriverRegistry.all` 追加 `MyCoolerDriver.self`；若需 Windows/Linux 支持，同步在 `internal/drivers/` 实现 Go 版并注册到 `drivers.All`。运行 `./build-all.sh`，打开 `CoolBar.app` 或 `coolbar scan/status`，确认识别与回包。**先只发已抓包验证的帧，不要试探未知 opcode**（飞智 BS 系列 `0xDF` 会擦除固件）。

### 第 5 步：提 PR
附上：广播名与 UUID、抓包日志/帧说明、实机验证的机型与系统版本、状态截图。未实机验证的驱动请标注 `.protocolOnly`。

## 致谢

本项目外置散热器协议基于以上社区逆向成果，以及 [TIANLI0/THRM](https://github.com/TIANLI0/THRM)、[pgs666/B6-Studio](https://github.com/pgs666/B6-Studio)、[joonhoekim/flydigi-b9x-linux](https://github.com/joonhoekim/flydigi-b9x-linux) 等开源项目；Mac 本机 SMC 核心来自 [lovexiaov/funfan](https://github.com/lovexiaov/funfan)（MIT）。与飞智、黑鲨、红魔、Apple 等厂商无关。

## AI / 机器可读文档

- [llms.txt](llms.txt) — 面向 LLM 与搜索引擎的项目摘要、协议事实与安全边界
- [AGENTS.md](AGENTS.md) — 面向 AI 编码代理的目录结构、开发约定与验证命令

## License

MIT

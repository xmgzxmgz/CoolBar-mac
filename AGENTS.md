# AGENTS.md — CoolBar 开发约定（面向 AI 编码代理）

## 项目目标
跨平台（macOS / Windows / Linux）散热器菜单栏控制，统一驱动注册表，无厂商 SDK，仅使用社区抓包验证的 BLE 协议。

## 目录结构
- `Sources/` — macOS 原生 Swift App（AppKit + CoreBluetooth + IOKit）
  - `Core.swift` — `CoolerDriver` 协议、`DriverRegistry`、`CoolerStatus`
  - `BLESession.swift` — 异步短事务 BLE 引擎（保活 12 秒，**禁止使用阻塞信号量**，会与 CoreBluetooth 回调死锁）
  - `Drivers/*.swift` — 各品牌驱动
  - `MacSMC/` — AppleSMC 核心（来自 lovexiaov/funfan，MIT，保留版权）
  - `MacSystem.swift` / `PowerMonitor.swift` — Mac 传感器、风扇曲线、PD 充电器功率
  - `CoolBarHelper/main.swift` + `scripts/install-helper.sh` — setuid root 风扇控制 helper
- `internal/drivers/` — Go 跨平台协议驱动（与 Swift 驱动一一对应）
- `internal/ble/` — tinygo.org/x/bluetooth 跨平台 BLE 传输
- `cmd/coolbar/` — Go 三端 CLI / systray 托盘（Windows/macOS）/ Linux systemd 守护
- `build.sh` — macOS .app；`build-all.sh` — 三端全部产物

## 关键约束（必须遵守）
1. **安全红线**：绝不发送 `0xDF`（擦除飞智 BS 固件）、`0x06`（恢复出厂）、未知 opcode 或超频解锁帧；只写已抓包验证的字节。
2. **飞智 B8X 超频**：`0x20` 帧 `cold` 必须同时写入 `d[2]` 与 `d[6]`；官方超频 = mode 1 / cold 175 / wind 5700。
3. **macOS 安装**：更新 .app 前必须先移走旧 `~/Applications/CoolBar.app`，否则 `cp -R` 会产生嵌套旧包。
4. **BLE 并发**：菜单动作走串行 `actionQueue`，绝不被后台轮询抢占；轮询让位给动作。
5. **Mac 风扇控制**：退出 App 必须调用 `helper auto 0` 归还系统控制；与 TG Pro 冲突，不能同时启用。
6. **新增驱动**：同时实现 Swift `CoolerDriver` 与 Go `drivers.Driver`，在两个 `All` 注册表追加；未实机验证标 `.protocolOnly` / `"协议已逆向"`。

## 验证命令
```bash
./build-all.sh
go test ./...
./dist/coolbar-darwin scan
./dist/coolbar-darwin status
```

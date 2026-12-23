// CoolBar: cross-platform cooler CLI & tray (Windows / Linux / macOS).
// The native macOS app with AppleSMC Mac fan control lives in Sources/.
package main

import (
	"fmt"
	"os"
	"strings"
	"time"

	"github.com/xmgzxmgz/CoolBar-mac/internal/ble"
	"github.com/xmgzxmgz/CoolBar-mac/internal/drivers"
)

func main() {
	if len(os.Args) > 1 {
		runCLI(os.Args[1:])
		return
	}
	runTray()
}

func runCLI(args []string) {
	cmd := strings.ToLower(args[0])
	if cmd == "help" || cmd == "--help" || cmd == "-h" {
		fmt.Println("CoolBar CLI — 跨平台散热器控制")
		fmt.Println("用法:")
		fmt.Println("  coolbar scan                 扫描附近散热器")
		fmt.Println("  coolbar status               读取状态")
		fmt.Println("  coolbar boost                一键超频最冷")
		fmt.Println("  coolbar smart                智能变频")
		fmt.Println("  coolbar standby              待机")
		fmt.Println("  coolbar light on|off         灯光开关")
		fmt.Println("  coolbar fan <4000-5700>      设定风速 (B8X)")
		fmt.Println("  coolbar driver <id> <action> 指定驱动")
		fmt.Println("驱动列表:")
		for _, d := range drivers.All {
			fmt.Printf("  %-18s %-20s %s\n", d.ID(), d.Name(), d.Verification())
		}
		return
	}
	if cmd == "scan" {
		list, err := ble.Scan(2500 * time.Millisecond)
		if err != nil { fmt.Println("错误:", err); os.Exit(1) }
		for _, d := range list { fmt.Println(d.String()) }
		return
	}

	var drv drivers.Driver
	var action drivers.Action
	target := ""
	if cmd == "driver" && len(args) >= 3 {
		drv = drivers.ByID(args[1])
		if drv == nil { fmt.Println("未知驱动:", args[1]); os.Exit(1) }
		action = parseAction(args[2])
	} else {
		action = parseAction(cmd)
		if len(args) >= 2 && (cmd == "light" || cmd == "fan") { action = drivers.Action(cmd + ":" + args[1]) }
		list, err := ble.Scan(1800 * time.Millisecond)
		if err != nil { fmt.Println("错误:", err); os.Exit(1) }
		for _, d := range list {
			if d.Driver != nil { drv = d.Driver; target = d.Address; break }
		}
	}
	if drv == nil { fmt.Println("未发现支持的散热器"); os.Exit(1) }
	st, err := ble.Perform(drv, action, target, 8*time.Second)
	if err != nil { fmt.Println("错误:", err); os.Exit(1) }
	fmt.Printf("%s [%s] %s\n", drv.Name(), drv.Verification(), st.String())
}

func parseAction(s string) drivers.Action {
	switch strings.ToLower(s) {
	case "boost", "overclock": return drivers.ActionBoost
	case "smart": return drivers.ActionSmart
	case "standby": return drivers.ActionStandby
	case "light-on": return drivers.ActionLightOn
	case "light-off": return drivers.ActionLightOff
	default: return ""
	}
}

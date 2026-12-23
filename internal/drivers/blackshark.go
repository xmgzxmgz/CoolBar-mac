package drivers

import (
	"strconv"
	"strings"
)

// Black Shark protocol references:
// Spillmaker/BlackSharkLib.swift (4/5 Pro), jdbscxz/BlackSharkCooler (6 Pro A5 frames).
const (
	bsSvc6    = "0000F530-1212-EFDE-1523-785FEABCD123"
	bsWrite6  = "0000F532-1212-EFDE-1523-785FEABCD123"
	bsNotify6 = "0000F531-1212-EFDE-1523-785FEABCD123"
	bsSvc45   = "0000A0A0-3C17-D293-8E48-14FE2E4DA212"
	bsWrite45 = "A001"
	bsNotify45 = "A002"
)

func looksLikeBlackShark(name string) bool {
	n := strings.ToLower(name)
	return strings.Contains(n, "blackshark") || strings.Contains(n, "black shark") || strings.Contains(n, "magcooler")
}

// BlackShark6Pro: MagCooler 6 Pro (F530 / A5 framed).
type BlackShark6Pro struct{}

func (BlackShark6Pro) ID() string { return "blackshark-6pro" }
func (BlackShark6Pro) Name() string { return "黑鲨冰封 6 Pro" }
func (BlackShark6Pro) Verification() string { return "协议已逆向" }
func (BlackShark6Pro) Matches(name string, services []string, _ []byte) bool {
	if containsUpper(services, bsSvc6) { return true }
	n := strings.ToLower(name)
	return looksLikeBlackShark(n) && (strings.Contains(n, "6pro") || strings.Contains(n, "6 pro"))
}
func (BlackShark6Pro) NotifyUUIDs() []string { return []string{bsNotify6} }
func (BlackShark6Pro) WriteUUID() string { return bsWrite6 }
func (BlackShark6Pro) QueryCommands() [][]byte {
	return [][]byte{
		{0xA5, 0x04, 0x05, 0xAE},
		{0xA5, 0x04, 0x41, 0xEA},
		{0xA5, 0x04, 0x11, 0xBA},
	}
}
func (BlackShark6Pro) ParseStatus(data []byte, _ string) (*Status, bool) {
	if len(data) < 5 || data[0] != 0xA5 || checksum8(data[:len(data)-1]) != data[len(data)-1] { return nil, false }
	switch data[2] {
	case 0x05:
		if len(data) < 10 { return nil, false }
		rpm := int(data[5]) | int(data[6])<<8
		return &Status{Cold: ptr(float64(signed8(data[3]))), Hot: ptr(signed8(data[4])),
			RPM: ptr(rpm), Power: ptr(float64(data[7])),
			Mode: "实时遥测", Detail: "功率 " + itoa(int(data[7])) + "W",
			Raw: append([]byte(nil), data...)}, true
	case 0x41:
		if len(data) < 4 { return nil, false }
		mode, val := "模式 "+itoa(int(data[3])), 0
		switch data[3] {
		case 0x00: mode, val = "超频", 1
		case 0x01: mode = "智享"
		case 0x02: mode, val = "静音", 2
		}
		return &Status{Mode: mode, ModeValue: val}, true
	case 0x11:
		if len(data) < 4 { return nil, false }
		return &Status{Light: ptr(data[3] == 0)}, true
	case 0x07:
		if len(data) < 4 { return nil, false }
		return &Status{Mode: "已暂停制冷", ModeValue: 2}, true
	}
	return nil, false
}
func (BlackShark6Pro) Commands(action Action, _ *Status) [][]byte {
	switch action {
	case ActionBoost: return [][]byte{{0xA5, 0x06, 0x40, 0x00, 0x00, 0xEB}}
	case ActionSmart: return [][]byte{{0xA5, 0x06, 0x40, 0x01, 0x00, 0xEC}}
	case ActionStandby: return [][]byte{{0xA5, 0x05, 0x06, 0x01, 0xB1}}
	case ActionLightOn: return [][]byte{{0xA5, 0x05, 0x10, 0x00, 0xBA}}
	case ActionLightOff: return [][]byte{{0xA5, 0x05, 0x10, 0x03, 0xBD}}
	}
	return nil
}

// BlackShark4Pro: MagCooler 4 Pro (A0A0 / 05 command family).
type BlackShark4Pro struct{}

func (BlackShark4Pro) ID() string { return "blackshark-4pro" }
func (BlackShark4Pro) Name() string { return "黑鲨冰封 4 Pro" }
func (BlackShark4Pro) Verification() string { return "协议已逆向" }
func (BlackShark4Pro) Matches(name string, _ []string, _ []byte) bool {
	return looksLikeBlackShark(name) && strings.Contains(strings.ToLower(name), "4pro")
}
func (BlackShark4Pro) NotifyUUIDs() []string { return []string{bsNotify45} }
func (BlackShark4Pro) WriteUUID() string { return bsWrite45 }
func (BlackShark4Pro) QueryCommands() [][]byte { return [][]byte{{0x05, 0x06, 0x00, 0x00, 0x00}} }
func (BlackShark4Pro) ParseStatus(data []byte, _ string) (*Status, bool) { return parseBS45(data, false) }
func (BlackShark4Pro) Commands(action Action, _ *Status) [][]byte {
	inv := func(pct int) byte { if pct == 0 { return 0xFB }; return byte(100 - pct) }
	switch action {
	case ActionBoost: return [][]byte{{0x05, 0x02, 0x00, 0x00, inv(100)}, {0x05, 0x05, 0x00, 0x00, inv(100)}}
	case ActionSmart: return [][]byte{{0x05, 0x02, 0x00, 0x00, inv(70)}, {0x05, 0x05, 0x00, 0x00, inv(70)}}
	case ActionStandby: return [][]byte{{0x05, 0x05, 0x00, 0x00, 0xFB}, {0x05, 0x02, 0x00, 0x00, 0xFB}}
	case ActionLightOn: return [][]byte{bsLed4(true)}
	case ActionLightOff: return [][]byte{bsLed4(false)}
	default:
		if strings.HasPrefix(string(action), "fan:") {
			if p, err := strconv.Atoi(strings.TrimPrefix(string(action), "fan:")); err == nil {
				return [][]byte{{0x05, 0x02, 0x00, 0x00, inv(p)}}
			}
		}
	}
	return nil
}

// BlackShark5Pro: MagCooler 5 Pro (A0A0 / intensity steps).
type BlackShark5Pro struct{}

func (BlackShark5Pro) ID() string { return "blackshark-5pro" }
func (BlackShark5Pro) Name() string { return "黑鲨冰封 5 Pro" }
func (BlackShark5Pro) Verification() string { return "协议已逆向" }
func (BlackShark5Pro) Matches(name string, _ []string, _ []byte) bool {
	return looksLikeBlackShark(name) && strings.Contains(strings.ToLower(name), "5pro")
}
func (BlackShark5Pro) NotifyUUIDs() []string { return []string{bsNotify45} }
func (BlackShark5Pro) WriteUUID() string { return bsWrite45 }
func (BlackShark5Pro) QueryCommands() [][]byte { return [][]byte{{0x05, 0x06, 0x20, 0x00, 0x00}} }
func (BlackShark5Pro) ParseStatus(data []byte, _ string) (*Status, bool) { return parseBS45(data, true) }
func (BlackShark5Pro) Commands(action Action, _ *Status) [][]byte {
	intensity := func(i byte) []byte { return []byte{0x06, 0x05, 0x00, 0x00, 0x04, i} }
	switch action {
	case ActionBoost: return [][]byte{intensity(5), {0x05, 0x07, 0x00, 0x00, 0x00}}
	case ActionSmart: return [][]byte{intensity(3), {0x05, 0x07, 0x00, 0x00, 0x00}}
	case ActionStandby: return [][]byte{{0x05, 0x07, 0x00, 0x00, 0x01}, intensity(1)}
	case ActionLightOn: return [][]byte{bsLed5(true)}
	case ActionLightOff: return [][]byte{bsLed5(false)}
	}
	return nil
}

func parseBS45(data []byte, _ bool) (*Status, bool) {
	if len(data) >= 9 && data[0] == 0x89 && data[1] == 0x06 {
		rpm := int(data[6]) | int(data[7])<<8
		return &Status{Cold: ptr(float64(signed8(data[4]))), Hot: ptr(signed8(data[5])),
			RPM: ptr(rpm), Mode: "自定义 "+itoa(int(data[8])), ModeValue: 0,
			Detail: "功率档 " + itoa(int(data[8]))}, true
	}
	if len(data) >= 8 && data[1] == 0x06 && data[2] == 0x00 {
		return &Status{Cold: ptr(float64(signed8(data[5]))), Hot: ptr(signed8(data[7]))}, true
	}
	if len(data) >= 5 && data[1] == 0x02 && data[2] == 0x10 {
		s := 100 - int(data[4]); if s < 0 { s = 0 }; if s > 100 { s = 100 }
		return &Status{Wind: ptr(s)}, true
	}
	return nil, false
}

func bsLed4(on bool) []byte {
	frame := make([]byte, 47)
	copy(frame, []byte{0x2f, 0x01, 0x20, 0x00, 0x01, 0x00, 0xff, 0xff, 0xff, 0x00, 0x01})
	if on {
		frame[4] = 0x06
		frame[11], frame[12], frame[13] = 0x00, 0x74, 0xff
	}
	return frame
}

func bsLed5(on bool) []byte {
	f := []byte{0x10, 0x01, 0x10, 0x00, 0x00, 0x09, 0xff, 0x00, 0x64, 0x01, 0, 0, 0, 0, 0, 0}
	if on { f[10], f[11], f[12] = 0x00, 0x74, 0xff }
	return f
}

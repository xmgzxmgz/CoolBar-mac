package drivers

import (
	"strconv"
	"strings"
)

// RedMagic VC Cooler 6 Pro (RM Magcooler 6pro), protocol from hajarrashidi/redmagic-cooler-mac.
type RedMagicVC6Pro struct{}

const (
	rmSvc     = "d52082ad-e805-9f97-9d4e-1c682d9c9ce6"
	rmMode    = "1011"
	rmFan     = "1012"
	rmLight   = "1013"
	rmTelemetry = "1016"
)

func (RedMagicVC6Pro) ID() string { return "redmagic-vc6pro" }
func (RedMagicVC6Pro) Name() string { return "红魔 VC Cooler 6 Pro" }
func (RedMagicVC6Pro) Verification() string { return "协议已逆向" }
func (RedMagicVC6Pro) Matches(name string, services []string, _ []byte) bool {
	if containsUpper(services, rmSvc) { return true }
	n := strings.ToLower(name)
	if !(strings.Contains(n, "magcooler") || strings.Contains(n, "redmagic") || strings.Contains(n, "red magic") || strings.Contains(n, "vc cooler")) {
		return false
	}
	return !strings.Contains(n, "blackshark") && !strings.Contains(n, "black shark") &&
		!strings.Contains(n, "4pro") && !strings.Contains(n, "5pro")
}
func (RedMagicVC6Pro) NotifyUUIDs() []string { return []string{rmTelemetry} }
func (RedMagicVC6Pro) WriteUUID() string { return rmMode }
func (RedMagicVC6Pro) QueryCommands() [][]byte { return nil } // telemetry is pushed periodically
func (RedMagicVC6Pro) ParseStatus(data []byte, _ string) (*Status, bool) {
	if len(data) < 8 || data[0] != 0xAA { return nil, false }
	var rpm *int
	if len(data) >= 15 { rpm = ptr(int(data[13]) | int(data[14])<<8) }
	mode, val := "制冷中", 0
	switch data[1] {
	case 0x03: mode, val = "制冷关闭", 2
	case 0x08, 0x07: mode, val = "强冷", 1
	}
	return &Status{Cold: ptr(float64(int(data[2]))), Hot: ptr(int(data[3])),
		RPM: rpm, Mode: mode, ModeValue: val,
		Detail: "环境 " + itoa(int(data[7])) + "°C"}, true
}
// CommandTargets returns characteristic UUID + payload pairs for multi-characteristic devices.
func (RedMagicVC6Pro) CommandTargets(action Action, _ *Status) map[string][][]byte {
	switch action {
	case ActionBoost: return map[string][][]byte{rmMode: {{0x08}}, rmFan: {{100}}}
	case ActionSmart: return map[string][][]byte{rmMode: {{0x02}}, rmFan: {{60}}}
	case ActionStandby: return map[string][][]byte{rmMode: {{0x03}}, rmFan: {{0}}}
	case ActionLightOn: return map[string][][]byte{rmLight: {{0x01, 0x00, 0x74, 0xFF}}}
	case ActionLightOff: return map[string][][]byte{rmLight: {{0x00, 0, 0, 0}}}
	default:
		if strings.HasPrefix(string(action), "fan:") {
			if p, err := strconv.Atoi(strings.TrimPrefix(string(action), "fan:")); err == nil {
				if p < 0 { p = 0 }; if p > 100 { p = 100 }
				return map[string][][]byte{rmFan: {{byte(p)}}}
			}
		}
	}
	return nil
}
func (RedMagicVC6Pro) Commands(action Action, current *Status) [][]byte {
	targets := RedMagicVC6Pro{}.CommandTargets(action, current)
	var out [][]byte
	for _, frames := range targets { out = append(out, frames...) }
	return out
}

package drivers

import (
	"strconv"
	"strings"
)

// FlydigiB8X is verified on real hardware (macOS, 2026-12).
// Official overclock mode captured from the vendor app: cooling 175 + 5700 RPM.
type FlydigiB8X struct{}

func (FlydigiB8X) ID() string { return "flydigi-b8x" }
func (FlydigiB8X) Name() string { return "飞智 B8X" }
func (FlydigiB8X) Verification() string { return "实机验证" }
func (FlydigiB8X) Matches(name string, services []string, _ []byte) bool {
	n := strings.ToLower(name)
	if strings.Contains(n, "b8x") { return true }
	return containsUpper(services, "FFE0") && strings.Contains(n, "flydigi")
}
func (FlydigiB8X) NotifyUUIDs() []string { return []string{"FFE4"} }
func (FlydigiB8X) WriteUUID() string { return "FFE1" }
func (FlydigiB8X) QueryCommands() [][]byte { return [][]byte{{0x13}} }

func (FlydigiB8X) ParseStatus(data []byte, _ string) (*Status, bool) {
	if len(data) != 20 || data[0] != 0x13 || data[8] > 9 || (data[14] != 0 && data[14] != 255) {
		return nil, false
	}
	cold := float64(signed8(data[7])) + float64(data[8])/10.0
	rpm := int(data[12])*100 + int(data[13])
	wind := int(data[4])*100 + int(data[5])
	mode := int(data[2]) >> 4
	name := "智能变频"
	if mode == 1 { name = "固定功率" }
	if mode == 1 && data[3] == 175 && wind >= 5600 { name = "官方超频" }
	return &Status{
		Cold: ptr(cold), Hot: ptr(signed8(data[9])), RPM: ptr(rpm),
		Light: ptr(data[14] == 255), Mode: name, ModeValue: mode,
		Wind: ptr(wind), Detail: "制冷档 " + strconv.Itoa(int(data[3])),
		Raw: append([]byte(nil), data...),
	}, true
}

func (FlydigiB8X) Commands(action Action, current *Status) [][]byte {
	if action == ActionLightOn { return [][]byte{{0x10, 0xFF}} }
	if action == ActionLightOff { return [][]byte{{0x10, 0x00}} }
	var reserved byte
	if current != nil && len(current.Raw) == 20 {
		reserved = current.Raw[6]
	}
	mode, wind, cold := byte(0), 4000, byte(92)
	switch {
	case action == ActionBoost:
		mode, wind, cold = 1, 5700, 175
	case strings.HasPrefix(string(action), "fan:"):
		if v, err := strconv.Atoi(strings.TrimPrefix(string(action), "fan:")); err == nil {
			wind = 4000 + ((v*17 + 50) / 100) * 100
			if wind > 5700 { wind = 5700 }
		}
	}
	// d[2] and d[6] must both carry the cooling level or the firmware ignores it.
	return [][]byte{{0x20, mode, cold, byte(wind / 100), byte(wind % 100), reserved, cold, 40, 0}}
}

func containsUpper(list []string, target string) bool {
	for _, s := range list { if strings.EqualFold(s, target) { return true } }
	return false
}

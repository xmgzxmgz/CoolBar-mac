package drivers

import (
	"strconv"
	"strings"
)

// FlydigiBS covers BS2 / BS2 Pro / BS3 / BS3 Pro laptop coolers over BLE HID.
// Protocol reference: ElXreno/flydigictl (firmware reverse-engineered).
type FlydigiBS struct{}

func (FlydigiBS) ID() string { return "flydigi-bs" }
func (FlydigiBS) Name() string { return "飞智 BS 系列" }
func (FlydigiBS) Verification() string { return "协议已逆向" }
func (FlydigiBS) Matches(name string, services []string, _ []byte) bool {
	n := strings.ToLower(name)
	if strings.Contains(n, "b8x") || strings.Contains(n, "b9x") || strings.Contains(n, "b6x") { return false }
	if strings.Contains(n, "bs1") || strings.Contains(n, "bs2") || strings.Contains(n, "bs3") { return true }
	return containsUpper(services, "FFF0") && strings.Contains(n, "flydigi")
}
func (FlydigiBS) NotifyUUIDs() []string { return []string{"FFF1"} }
func (FlydigiBS) WriteUUID() string { return "FFF2" }
func (FlydigiBS) QueryCommands() [][]byte {
	return [][]byte{bsFrame(0x22), bsFrame(0x25), bsFrame(0x45)}
}
func (FlydigiBS) ParseStatus(data []byte, _ string) (*Status, bool) {
	if len(data) < 5 || data[0] != 0x5A || data[1] != 0xA5 { return nil, false }
	cmd, payload := data[2], data[4:]
	if len(payload) > int(data[3])-2 { payload = payload[:int(data[3])-2] }
	switch cmd {
	case 0x22:
		if len(payload) >= 4 {
			rpm := int(payload[0]) | int(payload[1])<<8
			return &Status{RPM: ptr(rpm), Mode: "实时 " + itoa(rpm) + " RPM"}, true
		}
	case 0x25:
		if len(payload) >= 1 {
			if payload[0] == 0 { return &Status{Mode: "智能变频"}, true }
			return &Status{Mode: "档位 " + itoa(int(payload[0])), ModeValue: 1}, true
		}
	case 0x45:
		if len(payload) >= 1 { return &Status{Light: ptr(payload[0] != 0)}, true }
	case 0xEF:
		if len(data) >= 16 {
			rpm := int(data[8]) | int(data[9])<<8
			return &Status{RPM: ptr(rpm), Light: ptr(data[13] != 0)}, true
		}
	}
	return nil, false
}
func (FlydigiBS) Commands(action Action, _ *Status) [][]byte {
	setRPM := func(rpm int) []byte {
		if rpm < 1300 { rpm = 1300 }
		if rpm > 4000 { rpm = 4000 }
		return bsFrame(0x21, []byte{byte(rpm & 0xFF), byte(rpm >> 8)})
	}
	switch action {
	case ActionBoost: return [][]byte{bsFrame(0x23), setRPM(4000)}
	case ActionSmart: return [][]byte{bsFrame(0x23), setRPM(3000)}
	case ActionStandby: return [][]byte{bsFrame(0x24), bsFrame(0x08, []byte{0})}
	case ActionLightOn: return [][]byte{bsFrame(0x46, []byte{1})}
	case ActionLightOff: return [][]byte{bsFrame(0x46, []byte{0})}
	default:
		if strings.HasPrefix(string(action), "fan:") {
			if p, err := strconv.Atoi(strings.TrimPrefix(string(action), "fan:")); err == nil {
				r := 1700 + p*23
				if r > 4000 { r = 4000 }
				return [][]byte{bsFrame(0x23), setRPM(r)}
			}
		}
	}
	return nil
}

func bsFrame(cmd byte, payload ...[]byte) []byte {
	var p []byte
	for _, part := range payload { p = append(p, part...) }
	length := byte(2 + len(p))
	out := []byte{0x5A, 0xA5, cmd, length}
	out = append(out, p...)
	out = append(out, checksum8(append([]byte{cmd, length}, p...)))
	return out
}

func itoa(i int) string {
	if i == 0 { return "0" }
	var b [20]byte
	pos := len(b)
	for i > 0 { pos--; b[pos] = byte('0' + i%10); i /= 10 }
	return string(b[pos:])
}

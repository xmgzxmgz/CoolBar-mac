// Package drivers defines the cross-platform cooler protocol abstraction.
// All protocol frames are pure byte codecs shared by macOS, Windows and Linux.
package drivers

import (
	"fmt"
	"strings"
)

// Status is the unified cooler telemetry across vendors and platforms.
type Status struct {
	Cold      *float64
	Hot       *int
	RPM       *int
	Power     *float64
	Light     *bool
	Mode      string
	ModeValue int // 0=smart/auto, 1=manual/boost, 2=standby/off
	Wind      *int
	Detail    string
	Raw       []byte
}

func (s Status) String() string {
	cold, hot, rpm, light := "--", "--", "--", "灯—"
	if s.Cold != nil { cold = fmt.Sprintf("%.1f°C", *s.Cold) }
	if s.Hot != nil { hot = fmt.Sprintf("%d°C", *s.Hot) }
	if s.RPM != nil { rpm = fmt.Sprintf("%d RPM", *s.RPM) }
	if s.Light != nil { if *s.Light { light = "灯开" } else { light = "灯关" } }
	return fmt.Sprintf("冷面 %s · 热端 %s · %s · %s · %s", cold, hot, rpm, light, s.Mode)
}

// Action is a vendor-neutral control intent.
type Action string

const (
	ActionBoost    Action = "boost"
	ActionSmart    Action = "smart"
	ActionStandby  Action = "standby"
	ActionLightOn  Action = "light-on"
	ActionLightOff Action = "light-off"
	ActionFan      Action = "fan" // parameter encoded as "fan:4000" etc.
)

// Driver is the single extension seam for adding a new cooler model.
type Driver interface {
	ID() string
	Name() string
	Verification() string
	Matches(name string, serviceUUIDs []string, manufacturerData []byte) bool
	NotifyUUIDs() []string
	WriteUUID() string
	QueryCommands() [][]byte
	ParseStatus(data []byte, uuid string) (*Status, bool)
	Commands(action Action, current *Status) [][]byte
}

// All is the driver registry. Append new drivers here.
var All = []Driver{
	FlydigiB8X{},
	FlydigiBS{},
	BlackShark6Pro{},
	BlackShark5Pro{},
	BlackShark4Pro{},
	RedMagicVC6Pro{},
}

func ByID(id string) Driver {
	for _, d := range All {
		if strings.EqualFold(d.ID(), id) { return d }
	}
	return nil
}

func Match(name string, serviceUUIDs []string, manufacturerData []byte) Driver {
	for _, d := range All {
		if d.Matches(name, serviceUUIDs, manufacturerData) { return d }
	}
	return nil
}

func LooksLikeCooler(name string) bool {
	s := strings.ToLower(name)
	for _, hint := range []string{"cooler", "flydigi", "bs1", "bs2", "bs3", "blackshark",
		"black shark", "magcooler", "redmagic", "red magic", "vc cooler", "nubia", "shark"} {
		if strings.Contains(s, hint) { return true }
	}
	return false
}

func ptr[T any](v T) *T { return &v }
func signed8(b byte) int { if b < 128 { return int(b) }; return int(b) - 256 }
func checksum8(b []byte) byte { var s byte; for _, v := range b { s += v }; return s }
func hex(b []byte) string { return fmt.Sprintf("%x", b) }

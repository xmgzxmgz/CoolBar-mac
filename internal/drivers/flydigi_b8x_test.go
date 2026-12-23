package drivers

import (
	hexutil "encoding/hex"
	"testing"
)

// Captured from the official Flydigi app in overclock mode.
const officialOverclockFrame = "130012af390006070433afeb3900ff0b00030000"

func TestB8XParseOfficialOverclock(t *testing.T) {
	raw, err := hexutil.DecodeString(officialOverclockFrame)
	if err != nil { t.Fatal(err) }
	st, ok := (FlydigiB8X{}).ParseStatus(raw, "FFE4")
	if !ok { t.Fatal("failed to parse status frame") }
	if st.Cold == nil || *st.Cold != 7.4 { t.Fatalf("cold = %v, want 7.4", st.Cold) }
	if st.Hot == nil || *st.Hot != 51 { t.Fatalf("hot = %v, want 51", st.Hot) }
	if st.RPM == nil || *st.RPM != 5700 { t.Fatalf("rpm = %v, want 5700", st.RPM) }
	if st.Wind == nil || *st.Wind != 5700 { t.Fatalf("wind = %v, want 5700", st.Wind) }
	if st.Mode != "官方超频" { t.Fatalf("mode = %s", st.Mode) }
	if st.Light == nil || !*st.Light { t.Fatal("light should be on") }
}

func TestB8XBoostCommand(t *testing.T) {
	raw, _ := hexutil.DecodeString(officialOverclockFrame)
	st, _ := (FlydigiB8X{}).ParseStatus(raw, "FFE4")
	cmds := (FlydigiB8X{}).Commands(ActionBoost, st)
	if len(cmds) != 1 { t.Fatalf("expected 1 command, got %d", len(cmds)) }
	want := "2001af390006af2800"
	if got := hexutil.EncodeToString(cmds[0]); got != want {
		t.Fatalf("boost frame = %s, want %s", got, want)
	}
}

func TestB8XLightCommands(t *testing.T) {
	if got := hexutil.EncodeToString((FlydigiB8X{}).Commands(ActionLightOn, nil)[0]); got != "10ff" { t.Fatal(got) }
	if got := hexutil.EncodeToString((FlydigiB8X{}).Commands(ActionLightOff, nil)[0]); got != "1000" { t.Fatal(got) }
}

func TestRegistry(t *testing.T) {
	if d := Match("Flydigi B8X", []string{"FFE0"}, nil); d == nil || d.ID() != "flydigi-b8x" {
		t.Fatal("B8X driver not matched")
	}
	if d := ByID("flydigi-b8x"); d == nil { t.Fatal("B8X driver not found") }
	if len(All) < 6 { t.Fatal("expected >= 6 drivers") }
}

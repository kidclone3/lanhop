//go:build darwin && cgo

package macos

/*
#include <libproc.h>
*/
import "C"
import (
	"os"
	"unsafe"
)

// Only Handy's own synthesized paste may trigger a transcript transfer.
// Physical Command-V remains a normal desktop shortcut.
var handyExecutable = "/Applications/Handy.app/Contents/MacOS/handy"

type handyRoute struct {
	hold    *hold
	deliver func(string)
}

func (c *Capture) EnableHandy(deliver func(string)) {
	c.tap.handy.Store(&handyRoute{hold: c.hold, deliver: deliver})
}

func (r *handyRoute) filter(e Observation, pid int32) (bool, bool) {
	if e.Type != TypeFlagsChanged && e.Type != TypeKeyDown && e.Type != TypeKeyUp {
		return false, false
	}
	if e.KeyCode != 0x36 && e.KeyCode != 0x37 && e.KeyCode != 0x09 {
		return false, false
	}
	r.hold.state.Lock()
	taken := r.hold.taken
	r.hold.state.Unlock()
	if !taken {
		return false, false
	}
	// Let Handy's own local shortcut listener see both transitions.
	if e.KeyCode == 0x36 && e.Type == TypeFlagsChanged {
		return true, false
	}
	if pid <= 0 || pid == int32(os.Getpid()) {
		return false, false
	}
	var path [C.PROC_PIDPATHINFO_MAXSIZE]C.char
	if C.proc_pidpath(C.int(pid), unsafe.Pointer(&path[0]), C.uint(len(path))) <= 0 || C.GoString(&path[0]) != handyExecutable {
		return false, false
	}
	if e.Type == TypeKeyDown && e.KeyCode == 0x09 && !e.Repeat && e.Flags&FlagCommand != 0 {
		board := GeneralPasteboard()
		mark := board.Mark()
		if text, err := board.Read(); err == nil && mark == board.Mark() {
			r.deliver(text)
		}
	}
	return true, true
}

package layout

import (
	"encoding/json"
	"fmt"
	"image"

	"github.com/rodrigogaraujo/lanhop/internal/edge"
	"github.com/rodrigogaraujo/lanhop/internal/trust"
)

// The ordinary grid remains usable by older versions.
const MonitorPrefix = "#@monitors "

// X,Y locate a display on the physical desk. NativeX,NativeY locate it in
// its operating system's desktop. Rectangles have exclusive upper bounds.
type Monitor struct {
	Machine, ID      string
	X, Y, W, H       int
	NativeX, NativeY int
}

type Monitors []Monitor

func (m Monitor) Physical() image.Rectangle { return image.Rect(m.X, m.Y, m.X+m.W, m.Y+m.H) }
func (m Monitor) Native() image.Rectangle {
	return image.Rect(m.NativeX, m.NativeY, m.NativeX+m.W, m.NativeY+m.H)
}
func (m Monitor) Bounds() edge.Bounds {
	r := m.Native()
	return edge.Bounds{MinX: r.Min.X, MinY: r.Min.Y, MaxX: r.Max.X - 1, MaxY: r.Max.Y - 1}
}

func (ms Monitors) Text() string {
	if len(ms) == 0 {
		return ""
	}
	data, _ := json.Marshal(ms)
	return MonitorPrefix + string(data) + "\n"
}

func (ms Monitors) Validate(l *Layout) error {
	if len(ms) == 0 {
		return nil
	}
	if len(ms) > 64 {
		return fmt.Errorf("at most 64 monitors are supported")
	}
	for i, m := range ms {
		if !l.Has(m.Machine) || !trust.ValidName(m.ID) {
			return fmt.Errorf("invalid monitor %q on %q", m.ID, m.Machine)
		}
		if m.W < 2 || m.H < 2 || m.W > 32768 || m.H > 32768 {
			return fmt.Errorf("invalid size for %s", m.ID)
		}
		for _, v := range []int{m.X, m.Y, m.NativeX, m.NativeY} {
			if v < -1000000 || v > 1000000 {
				return fmt.Errorf("invalid position for %s", m.ID)
			}
		}
		for _, n := range ms[:i] {
			if m.Physical().Overlaps(n.Physical()) {
				return fmt.Errorf("%s and %s overlap on the desk", m.ID, n.ID)
			}
			if n.Machine == m.Machine && (n.ID == m.ID || n.Native().Overlaps(m.Native())) {
				return fmt.Errorf("duplicate or overlapping displays on %s", m.Machine)
			}
		}
	}
	for _, name := range l.Machines() {
		r := ms.Desktop(name)
		if r.Empty() || r.Dx() > 65535 || r.Dy() > 65535 {
			return fmt.Errorf("missing or oversized desktop for %s", name)
		}
	}
	return nil
}

func (ms Monitors) Desktop(name string) (r image.Rectangle) {
	for _, m := range ms {
		if m.Machine == name {
			r = r.Union(m.Native())
		}
	}
	return r
}

func (ms Monitors) At(name string, p image.Point) (Monitor, bool) {
	for _, m := range ms {
		if m.Machine == name && p.In(m.Native()) {
			return m, true
		}
	}
	return Monitor{}, false
}

// Across preserves the pixel along a shared edge. Empty space, including
// the part of a portrait display below its neighbour, has no destination.
func (ms Monitors) Across(m Monitor, p image.Point, side edge.Side) (Monitor, image.Point, bool) {
	q := p.Sub(m.Native().Min).Add(m.Physical().Min)
	switch side {
	case edge.Left:
		q.X = m.X - 1
	case edge.Right:
		q.X = m.X + m.W
	case edge.Top:
		q.Y = m.Y - 1
	case edge.Bottom:
		q.Y = m.Y + m.H
	default:
		return Monitor{}, image.Point{}, false
	}
	for _, n := range ms {
		if q.In(n.Physical()) {
			return n, q.Sub(n.Physical().Min).Add(n.Native().Min), true
		}
	}
	return Monitor{}, image.Point{}, false
}

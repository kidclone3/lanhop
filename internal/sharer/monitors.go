package sharer

import (
	"image"
	"math"

	"github.com/rodrigogaraujo/lanhop/internal/edge"
	"github.com/rodrigogaraujo/lanhop/internal/event"
	"github.com/rodrigogaraujo/lanhop/internal/layout"
)

// Aim at the centre of a pixel so the receiver's absolute input device
// doesn't round an entry point onto a different monitor.
func absolutePixel(r image.Rectangle, p image.Point) (int, int) {
	scale := func(v, size int) int {
		return int(math.Round((float64(v) + 0.5) * float64(event.AbsoluteMax) / float64(size)))
	}
	return scale(p.X-r.Min.X, r.Dx()), scale(p.Y-r.Min.Y, r.Dy())
}

func (c *cursor) pixel(r image.Rectangle) image.Point {
	scale := func(v float64, size int) int { return min(size-1, int(v*float64(size)/float64(event.AbsoluteMax))) }
	return r.Min.Add(image.Pt(scale(c.x, r.Dx()), scale(c.y, r.Dy())))
}

func (c *cursor) moveOn(ms layout.Monitors, name string, by movement, speed Speed) (layout.Monitor, image.Point, image.Point) {
	r := ms.Desktop(name)
	p := c.pixel(r)
	m, found := ms.At(name, p)
	if !found {
		// A hotkey or a layout reload can leave the pointer in a desktop gap.
		for _, candidate := range ms {
			if candidate.Machine == name {
				m = candidate
				p = m.Native().Min.Add(m.Native().Size().Div(2))
				break
			}
		}
	}
	defaults := DefaultSpeed()
	delta := image.Pt(int(math.Round(float64(by.dx)*speed.X/defaults.X)), int(math.Round(float64(by.dy)*speed.Y/defaults.Y)))
	// Remember the portion beyond the first pixel of an adjoining monitor.
	var extra image.Point
	// Walk each axis on this receiver. Only the edge watcher can switch hosts.
	for _, step := range []image.Point{{X: delta.X}, {Y: delta.Y}} {
		// Preserve the remaining motion when crossing onto an adjacent
		// monitor, even if its native origin differs from its desk position.
		for remaining := step; remaining != (image.Point{}); {
			q := p.Add(remaining)
			b := m.Bounds()
			p = image.Pt(min(max(q.X, b.MinX), b.MaxX), min(max(q.Y, b.MinY), b.MaxY))
			remaining = q.Sub(p)
			var side edge.Side
			switch {
			case remaining.X < 0:
				side = edge.Left
				remaining.X++
			case remaining.X > 0:
				side = edge.Right
				remaining.X--
			case remaining.Y < 0:
				side = edge.Top
				remaining.Y++
			case remaining.Y > 0:
				side = edge.Bottom
				remaining.Y--
			default:
				continue
			}
			next, entry, ok := ms.Across(m, p, side)
			if !ok || next.Machine != name {
				extra = extra.Add(remaining)
				break
			}
			m, p = next, entry
		}
	}
	x, y := absolutePixel(r, p)
	c.x, c.y = float64(x), float64(y)
	return m, p, extra
}

func monitorArrival(ms layout.Monitors, home string, target layout.Monitor, p image.Point) arrival {
	return func(_ edge.Bounds) (int, int) {
		if target.Machine == home {
			return p.X, p.Y
		}
		return absolutePixel(ms.Desktop(target.Machine), p)
	}
}

// A mapped return already has exact local coordinates. Restore the pointer
// before writing the final remote report and Leave to the connection.
func (s *Sharer) returnAtEdge(ms layout.Monitors, m layout.Monitor, p, extra image.Point, side edge.Side) bool {
	screen, ok := s.capture.(interface{ GiveBackAt(x, y int) })
	if !ok || s.focusedIsANamesakeOfThisMachine() {
		return false
	}
	target, entry, ok := ms.Across(m, p, side)
	if !ok || target.Machine != s.edges.Name {
		return false
	}
	// Only carry the component normal to this edge. The tangential
	// component has already been applied to the remote position.
	if side == edge.Left || side == edge.Right {
		entry.X += extra.X
	} else {
		entry.Y += extra.Y
	}
	b := target.Bounds()
	screen.GiveBackAt(min(max(entry.X, b.MinX), b.MaxX), min(max(entry.Y, b.MinY), b.MaxY))
	s.endDrag()
	s.bringFocusBack(releasingEverything)
	return true
}

package sharer

import (
	"image"
	"testing"

	"github.com/rodrigogaraujo/lanhop/internal/edge"
	"github.com/rodrigogaraujo/lanhop/internal/event"
	"github.com/rodrigogaraujo/lanhop/internal/layout"
)

var fourScreens = layout.Monitors{
	{Machine: "me", ID: "Mac-1", W: 1920, H: 1080},
	{Machine: "me", ID: "Mac-2", X: 1920, NativeX: 1920, W: 1920, H: 1080},
	{Machine: "desk", ID: "HDMI-1", X: -1080, Y: -495, NativeY: 585, W: 1080, H: 1920},
	{Machine: "desk", ID: "DP-1", Y: -1080, NativeX: 1080, W: 1920, H: 1080},
}

func TestFourScreensCrossOnFirstOutwardMovement(t *testing.T) {
	for _, tc := range []struct {
		name                 string
		x, y, dx, dy, rx, ry int
	}{
		{"left to portrait", 0, 540, -1, 0, 1079, 1620},
		{"up to landscape", 960, 0, 0, -1, 2040, 1079},
	} {
		t.Run(tc.name, func(t *testing.T) {
			s := newSharing(t, desk)
			s.speed = DefaultSpeed()
			s.desk.Store(drawn(t, "desk me\n"+fourScreens.Text()))
			s.startWithAScreen(edge.Bounds{MaxX: 3839, MaxY: 1079})
			s.connect(desk)
			s.screen.cursorIsAt(tc.x, tc.y)
			s.moves(tc.dx, tc.dy)
			s.moves(-tc.dx, -tc.dy)
			x, y := absolutePixel(image.Rect(0, 0, 3000, 2505), image.Pt(tc.rx, tc.ry))
			s.expectJournal(story(then(tookInput), gets(desk, enteredAt(x, y)...), gets(desk, positioned(x, y)...), gets(desk, event.Leave()), then(gaveInputBack, cursorPlacedAt(tc.x, tc.y))))
			s.expectInputAtThisMachine()
		})
	}
}
func TestScreenGaps(t *testing.T) {
	for _, tc := range []struct {
		i, x, y int
		side    edge.Side
	}{
		{1, 2500, 0, edge.Top}, {2, 1079, 2300, edge.Right}, {3, 1080, 500, edge.Left},
	} {
		if _, _, ok := fourScreens.Across(fourScreens[tc.i], image.Pt(tc.x, tc.y), tc.side); ok {
			t.Errorf("unexpected crossing at %v", tc)
		}
	}
}

func TestUbuntuSharedEdge(t *testing.T) {
	for _, tc := range []struct {
		start, dx, want int
		monitor         string
	}{
		{1100, -80, 1020, "HDMI-1"}, {1020, 80, 1100, "DP-1"},
	} {
		x, y := absolutePixel(fourScreens.Desktop("desk"), image.Pt(tc.start, 850))
		c := cursor{x: float64(x), y: float64(y)}
		m, p, _ := c.moveOn(fourScreens, "desk", movement{dx: tc.dx}, DefaultSpeed())
		if m.ID != tc.monitor || p != image.Pt(tc.want, 850) {
			t.Errorf("got %s %v, want %s at %d,850", m.ID, p, tc.monitor, tc.want)
		}
	}
}

type returningScreen struct{ *fakeScreen }

func (f returningScreen) GiveBackAt(x, y int) {
	f.PlaceCursor(x, y)
	_ = f.GiveBack()
}

func TestMappedReturnCarriesMotionBeforeSendingLeave(t *testing.T) {
	for _, tc := range []struct{ x, y, dx, dy, rx, ry int }{
		{0, 540, -1, 0, 1079, 1620}, {960, 0, 0, -1, 2040, 1079},
	} {
		s := newSharing(t, desk)
		s.speed = DefaultSpeed()
		s.desk.Store(drawn(t, "desk me\n"+fourScreens.Text()))
		s.screen = &fakeScreen{fakeCapture: s.capture, desktop: edge.Bounds{MaxX: 3839, MaxY: 1079}}
		s.start(returningScreen{s.screen})
		s.connect(desk)
		s.screen.cursorIsAt(tc.x, tc.y)
		s.moves(tc.dx, tc.dy)
		s.moves(-tc.dx*14, -tc.dy*14)
		x, y := absolutePixel(image.Rect(0, 0, 3000, 2505), image.Pt(tc.rx, tc.ry))
		s.expectJournal(story(then(tookInput), gets(desk, enteredAt(x, y)...), then(cursorPlacedAt(tc.x-13*tc.dx, tc.y-13*tc.dy), gaveInputBack), gets(desk, append(positioned(x, y), event.Leave())...)))
		s.expectInputAtThisMachine()
	}
}

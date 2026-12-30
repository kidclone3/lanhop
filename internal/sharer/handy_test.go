package sharer

import (
	"context"
	"testing"
	"time"

	"github.com/rodrigogaraujo/lanhop/internal/event"
	"github.com/rodrigogaraujo/lanhop/internal/trust"
)

type handyTestPeer struct {
	Conn
	sent []event.Event
}

func (p *handyTestPeer) Peer() trust.Peer { return desk }
func (p *handyTestPeer) Send(events ...event.Event) error {
	p.sent = append(p.sent, events...)
	return nil
}

func TestHandyModifiers(t *testing.T) {
	s := &Sharer{focused: &handyTestPeer{}, handyPeer: desk.Name}
	for _, tc := range []struct {
		in   event.Event
		keep bool
	}{
		{press(rightCommand), false}, {release(rightCommand), false},
		{press(leftCommand), true}, {press(leftControl), false}, {release(leftCommand), false}, {release(leftControl), true},
	} {
		e, keep := s.deskKey(tc.in)
		if keep != tc.keep || keep && e.Code != leftControl {
			t.Fatalf("for %v got %v keep=%t", tc.in, e, keep)
		}
	}
	s.handyPeer = "other"
	if e, keep := s.deskKey(press(leftCommand)); !keep || e.Code != leftCommand {
		t.Fatal("unrelated peer remapped")
	}
}

func TestHandyWaitsForReadyAndCancelsOnLeave(t *testing.T) {
	for _, leave := range []bool{false, true} {
		dst := &handyTestPeer{}
		s := &Sharer{focused: dst, clipboard: noClipboard{}, inbox: newInbox()}
		ready := make(chan struct{})
		done := make(chan struct{})
		s.EnableHandy(desk.Name, func(ctx context.Context, text string, ack func()) {
			defer close(done)
			<-ready
			ack()
		})
		s.Dictated("Example")
		<-s.inbox.ready
		s.readInbox()
		if len(dst.sent) != 0 {
			t.Fatal("sent keys before clipboard acknowledgement")
		}
		if leave {
			s.leaveFocused(releasingEverything)
		}
		close(ready)
		select {
		case <-s.inbox.ready:
			s.readInbox()
		case <-time.After(time.Second):
			t.Fatal("missing acknowledgement")
		}
		select {
		case <-done:
		case <-time.After(time.Second):
			t.Fatal("transfer did not finish")
		}
		if leave {
			if len(dst.sent) != 1 || dst.sent[0] != event.Leave() {
				t.Fatal("paste after leaving")
			}
		} else if len(dst.sent) != 8 || dst.sent[0] != press(leftControl) || dst.sent[2] != press(pasteV) || dst.sent[4] != release(pasteV) || dst.sent[6] != release(leftControl) {
			t.Fatalf("unexpected paste %v", dst.sent)
		}
	}
}

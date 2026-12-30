package sharer

import (
	"context"
	"time"

	"github.com/rodrigogaraujo/lanhop/internal/event"
)

const (
	leftControl  = 29
	leftCommand  = 125
	rightCommand = 126
	pasteV       = 47
)

// Prepare starts an asynchronous clipboard transfer. The receiver must
// acknowledge ownership before any paste shortcut can be sent.
type Prepare func(ctx context.Context, text string, ready func())

func (s *Sharer) EnableHandy(peer string, prepare Prepare) {
	s.handyPeer = peer
	s.preparePaste = prepare
}

func (s *Sharer) cancelPaste() {
	if s.pasteCancel != nil {
		s.pasteCancel()
		s.pasteCancel = nil
	}
}

func (s *Sharer) Dictated(text string) {
	s.inbox.put(func() {
		dst := s.focused
		if text == "" || dst == nil || s.preparePaste == nil || dst.Peer().Name != s.handyPeer || len(s.heldOnFocused.Held()) != 0 {
			return
		}
		s.cancelPaste()
		ctx, cancel := context.WithTimeout(context.Background(), 4*time.Second)
		s.pasteCancel = cancel
		go func() {
			defer cancel()
			s.preparePaste(ctx, text, func() {
				done := make(chan struct{})
				s.inbox.put(func() {
					defer close(done)
					if ctx.Err() != nil || dst != s.focused || len(s.heldOnFocused.Held()) != 0 || len(s.unsent) != 0 {
						return
					}
					// Send the whole chord together so a focus change cannot split it.
					_ = dst.Send(event.Key(leftControl, event.KeyPressed), event.Sync(), event.Key(pasteV, event.KeyPressed), event.Sync(), event.Key(pasteV, event.KeyReleased), event.Sync(), event.Key(leftControl, event.KeyReleased), event.Sync())
				})
				select {
				case <-done:
				case <-ctx.Done():
				}
			})
		}()
	})
}

// Keep right Command local. Merge physical Control and left Command so
// releasing one while the other is held does not release Control early.
func (s *Sharer) deskKey(e event.Event) (event.Event, bool) {
	if s.handyPeer == "" || s.focused.Peer().Name != s.handyPeer || e.Type != event.TypeKey {
		return e, true
	}
	if e.Value == event.KeyPressed {
		s.cancelPaste()
	}
	switch e.Code {
	case rightCommand:
		return e, false
	case leftControl, leftCommand:
		before := s.controlSources
		bit := byte(1)
		if e.Code == leftCommand {
			bit = 2
		}
		if e.Value == event.KeyPressed {
			s.controlSources |= bit
		} else if e.Value == event.KeyReleased {
			s.controlSources &^= bit
		}
		e.Code = leftControl
		return e, (before == 0) != (s.controlSources == 0)
	}
	return e, true
}

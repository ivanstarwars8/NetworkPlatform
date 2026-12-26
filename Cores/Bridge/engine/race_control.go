package engine

import (
	"context"
	"crypto/x509"
	"sync"
	"time"
)

// A run has at most one probe session, including any cancelled dials winding down.
// Core teardown joins them before changing the process-wide engine state.
type raceSession struct {
	cancel  context.CancelFunc
	workers sync.WaitGroup
	done    chan struct{}
}

// Race is deliberately separate from Select. A manual selection during a probe
// must not be overwritten by a stale winner. Only the host knows its generation.
func (e *Engine) Race(input []byte) (RaceResult, *Error) { return e.raceWithRoots(input, nil) }

// No control message can supply roots or bypass verification. The in-package
// integration test passes the certificate of its private loopback TLS endpoint.
func (e *Engine) raceWithRoots(input []byte, roots *x509.CertPool) (out RaceResult, rerr *Error) {
	start := time.Now()
	defer func() {
		if recover() != nil {
			rerr = newError(CodeInternal, "probe could not start")
		}
	}()
	req, ok := parseRace(input)
	if !ok {
		return out, newError(CodeInvalidArgument, "invalid race request")
	}
	e.mu.Lock()
	r := e.run
	if e.state != StateRunning || r == nil {
		e.mu.Unlock()
		return out, newError(CodeNotRunning, "engine is not running")
	}
	if r.race != nil {
		e.mu.Unlock()
		return out, newError(CodeInvalidState, "probe already active")
	}
	ctx, cancel := context.WithDeadline(r.raceContext(), start.Add(raceDeadline))
	session := &raceSession{cancel: cancel, done: make(chan struct{})}
	r.race = session
	e.mu.Unlock()
	defer func() {
		cancel()
		go func() {
			session.workers.Wait()
			e.mu.Lock()
			r.race = nil
			close(session.done)
			e.mu.Unlock()
		}()
	}()
	dial, ok := r.raceDialer(req)
	if !ok {
		return out, newError(CodeInvalidArgument, "invalid probe group or member")
	}
	return runRace(ctx, start, req, dial, roots, &session.workers), nil
}

func (e *Engine) CancelRace() { e.interruptRace(false) }

func (e *Engine) interruptRace(wait bool) {
	e.mu.Lock()
	var active *raceSession
	if e.run != nil {
		active = e.run.race
	}
	e.mu.Unlock()
	if active != nil {
		active.cancel()
		if wait {
			<-active.done
		}
	}
}

package engine

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"sync/atomic"
	"testing"
	"time"
)

// A working proxy is selected only by its explicit tag. The default route rejects
// every request. Checking CONNECT makes an accidental direct probe fail the test too.
func TestProbeThroughRunningLeaf(t *testing.T) {
	var count atomic.Int32
	stalled := make(chan struct{})
	server, roots := probeEndpoint(t, func(w http.ResponseWriter, r *http.Request) {
		probeHeaders(w, r)
		if r.URL.Path == "/stall" {
			close(stalled)
			select {
			case <-r.Context().Done():
			case <-time.After(4 * time.Second):
			}
			return
		}
		_, _ = w.Write(make([]byte, probeSize))
	})
	destination := server.Listener.Addr().String()
	originPort := probeProxyPort(t, destination, destination, &count)
	e := New()
	mustStart(t, e, probeTestConfig(originPort), Options{})
	req := raceRequest{Group: "probe-group", URL: server.URL, Members: []raceMember{{Tag: "leaf"}}}
	data, _ := json.Marshal(req)
	result, err := e.raceWithRoots(data, roots)
	if err != nil || count.Load() != 1 || result.Winner != "leaf" || result.Members[0].Bytes != probeSize {
		t.Fatalf("CONNECT count=%d, result=%+v err=%v", count.Load(), result, err)
	}
	e.interruptRace(true)
	req.Members[0].Tag = "outside"
	invalid, _ := json.Marshal(req)
	if _, err := e.Race(invalid); err == nil || err.Code != CodeInvalidArgument {
		t.Fatalf("non-member accepted: %v", err)
	}
	e.interruptRace(true)
	req.Members[0].Tag = "leaf"
	req.URL = server.URL + "/stall"
	data, _ = json.Marshal(req)
	finished := make(chan error, 1)
	go func() {
		response, failure := e.raceWithRoots(data, roots)
		if failure != nil || response.Winner != "" || len(response.Members) != 1 || response.Members[0].Status != "cancelled" {
			finished <- fmt.Errorf("race result %+v, %v", response, failure)
			return
		}
		finished <- nil
	}()
	select {
	case <-stalled:
	case failure := <-finished:
		t.Fatalf("race ended before cancellation: %v", failure)
	case <-time.After(3 * time.Second):
		t.Fatal("no request")
	}
	if _, err = e.Race(data); err == nil || err.Code != CodeInvalidState {
		t.Fatalf("overlapping race: %v", err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), time.Second)
	defer cancel()
	if err = e.Stop(4 * time.Second); err != nil {
		t.Fatal(err)
	}
	select {
	case err := <-finished:
		if err != nil {
			t.Fatal(err)
		}
	case <-ctx.Done():
		t.Fatal("stop did not cancel outstanding race")
	}
}

// Only accept the configured CONNECT authority, forwarding to a fixed loopback test backend.
func probeProxyPort(t *testing.T, destination, backend string, count *atomic.Int32) int {
	t.Helper()
	proxy := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != "CONNECT" || r.Host != destination {
			w.WriteHeader(403)
			return
		}
		remote, err := net.DialTimeout("tcp", backend, time.Second)
		if err != nil {
			w.WriteHeader(502)
			return
		}
		defer remote.Close()
		local, rw, err := w.(http.Hijacker).Hijack()
		if err != nil {
			return
		}
		defer local.Close()
		count.Add(1)
		_ = remote.SetDeadline(time.Now().Add(5 * time.Second))
		_ = local.SetDeadline(time.Now().Add(5 * time.Second))
		if _, err = io.WriteString(local, "HTTP/1.1 200 Connection established\r\n\r\n"); err != nil {
			return
		}
		go func() {
			_, _ = io.Copy(remote, rw.Reader)
			_ = remote.Close()
		}()
		_, _ = io.Copy(local, remote)
	}))
	t.Cleanup(proxy.Close)

	return proxy.Listener.Addr().(*net.TCPAddr).Port
}

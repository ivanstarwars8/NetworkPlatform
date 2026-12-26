package engine

import (
	"context"
	"crypto/x509"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

// All network traffic is confined to local ephemeral listeners or net.Pipe.
func probeEndpoint(t *testing.T, handler http.HandlerFunc) (*httptest.Server, *x509.CertPool) {
	t.Helper()
	server := httptest.NewTLSServer(handler)
	t.Cleanup(server.Close)
	roots := x509.NewCertPool()
	roots.AddCert(server.Certificate())
	return server, roots
}

func probeHeaders(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("X-Probe-Nonce", r.URL.Query().Get("nonce"))
	w.Header().Set("Content-Length", "65536")
	w.Header().Set("Cache-Control", "private, no-store")
}

func localProbeDial(ctx context.Context, _ string, address string) (net.Conn, error) {
	return (&net.Dialer{}).DialContext(ctx, "tcp", address)
}

func raceForTest(t *testing.T, ctx context.Context, req raceRequest, dial raceDial, roots *x509.CertPool) RaceResult {
	t.Helper()
	data, err := json.Marshal(req)
	if err != nil {
		t.Fatal(err)
	}
	parsed, ok := parseRace(data)
	if !ok {
		t.Fatal("rejected test request")
	}
	var workers sync.WaitGroup
	result := runRace(ctx, time.Now(), parsed, dial, roots, &workers)
	drained := make(chan struct{})
	go func() { workers.Wait(); close(drained) }()
	select {
	case <-drained:
	case <-time.After(time.Second):
		t.Fatal("probe worker did not cancel")
	}
	return result
}

func oneProbe(url string) raceRequest {
	return raceRequest{Group: "g", URL: url, Members: []raceMember{{Tag: "a"}}}
}

func TestProbeRejectsInvalidRequest(t *testing.T) {
	for _, url := range []string{"http://test.example", "https://", "https://user:test@host", "https://host/#part",
		"https://host/?x=1&%6Eonce=test", "https://host/?x=1;nonce=test", "https://host:0/", "https://host:70000/", "https://host:bad/"} {
		data, _ := json.Marshal(oneProbe(url))
		if _, valid := parseRace(data); valid {
			t.Fatalf("allowed %s", url)
		}
	}
	valid := oneProbe("https://test.example")
	for _, members := range [][]raceMember{nil, {{Tag: "a"}, {Tag: "a"}}, {{Tag: ""}}, {{Tag: "b", DelayMs: -1}}, {{Tag: "a", DelayMs: 2800}}, make([]raceMember, 9)} {
		valid.Members = members
		data, _ := json.Marshal(valid)
		if _, ok := parseRace(data); ok {
			t.Fatalf("allowed %+v", members)
		}
	}
	data, _ := json.Marshal(oneProbe("https://test.example"))
	if _, ok := parseRace(append(data, data...)); ok {
		t.Fatal("multiple requests")
	}
}

func TestProbeValidatesEveryResponse(t *testing.T) {
	var seen sync.Map
	server, roots := probeEndpoint(t, func(w http.ResponseWriter, r *http.Request) {
		nonce := r.URL.Query().Get("nonce")
		if len(nonce) != 32 || r.URL.Query().Get("token") != "test" || r.Method != "GET" ||
			!strings.Contains(r.Header.Get("Cache-Control"), "no-store") || r.Header.Get("Accept-Encoding") != "identity" {
			t.Error("missing nonce, query or no-cache request")
		}
		if _, loaded := seen.LoadOrStore(nonce, true); loaded {
			t.Error("reused nonce")
		}
		probeHeaders(w, r)
		switch r.URL.Path {
		case "/busy":
			w.WriteHeader(503)
			return
		case "/redirect":
			w.Header().Set("Location", "/pass?token=test")
			w.WriteHeader(302)
			return
		case "/wrong":
			w.Header().Set("X-Probe-Nonce", "wrong")
		case "/cached":
			w.Header().Del("Cache-Control")
		case "/short":
			w.Header().Set("Content-Length", "2048")
			_, _ = w.Write(make([]byte, 2048))
			return
		case "/eof":
			_, _ = w.Write(make([]byte, 32768))
			return
		case "/tail":
			_, _ = w.Write(make([]byte, 65535))
			return
		case "/encoded":
			w.Header().Set("Content-Encoding", "gzip")
		}
		_, _ = w.Write(make([]byte, probeSize))
	})
	for _, test := range []struct {
		path, status, reason string
		received             int
	}{
		{"/busy", "degraded", "http_503", 0}, {"/redirect", "failed", "http_302", 0},
		{"/wrong", "failed", "nonce", 0}, {"/cached", "failed", "cache", 0},
		{"/short", "failed", "length", 0}, {"/eof", "degraded", "body", 32768},
		{"/tail", "degraded", "body", 65535}, {"/encoded", "failed", "encoding", 0},
		{"/pass", "ready", "", probeSize},
	} {
		t.Run(test.path, func(t *testing.T) {
			result := raceForTest(t, context.Background(), oneProbe(server.URL+test.path+"?token=test"), localProbeDial, roots)
			m := result.Members[0]
			if m.Status != test.status || m.Reason != test.reason || m.Bytes != test.received || m.TTFBMs == 0 ||
				(m.Bytes >= 16384) != (m.Ms16 > 0) || (m.Bytes >= 32768) != (m.Ms32 > 0) || (m.Bytes >= 65536) != (m.Ms64 > 0) ||
				(result.Winner != "") != (m.Status == "ready") {
				t.Fatalf("result %+v", result)
			}
			if m.Status == "degraded" && m.Failure != "soft" || m.Status == "failed" && m.Failure != "hard" {
				t.Fatal(m)
			}
			reply, _ := json.Marshal(result)
			if strings.Contains(string(reply), "token") || strings.Contains(string(reply), "127.0.0.1") {
				t.Fatal("probe endpoint leaked")
			}
		})
	}
	untrusted := raceForTest(t, context.Background(), oneProbe(server.URL), localProbeDial, x509.NewCertPool())
	if untrusted.Members[0].Reason != "tls" || untrusted.Winner != "" {
		t.Fatal(untrusted)
	}
}

func TestProbeCancelsSlowMembersOnlyAfterFullBody(t *testing.T) {
	ready := make(chan struct{})
	stopped := make(chan struct{})
	server, roots := probeEndpoint(t, func(w http.ResponseWriter, r *http.Request) {
		probeHeaders(w, r)
		if r.URL.Path == "/slow" {
			_, _ = w.Write(make([]byte, 16384))
			w.(http.Flusher).Flush()
			close(ready)
			<-r.Context().Done()
			close(stopped)
			return
		}
		select {
		case <-ready:
		case <-r.Context().Done():
			return
		}
		time.Sleep(90 * time.Millisecond)
		_, _ = w.Write(make([]byte, probeSize))
	})
	// Route each candidate to its own endpoint on the same trusted test certificate.
	slow, extra := probeEndpoint(t, func(w http.ResponseWriter, r *http.Request) {
		r.URL.Path = "/slow"
		server.Config.Handler.ServeHTTP(w, r)
	})
	_ = extra
	roots.AddCert(slow.Certificate())
	dial := func(ctx context.Context, tag, address string) (net.Conn, error) {
		if tag == "slow" {
			address = slow.Listener.Addr().String()
		}
		return localProbeDial(ctx, tag, address)
	}
	req := oneProbe(server.URL)
	req.Members = []raceMember{{Tag: "slow"}, {Tag: "complete"}, {Tag: "never", DelayMs: 2000}}
	result := raceForTest(t, context.Background(), req, dial, roots)
	loser, winner := result.Members[0], result.Members[1]
	if result.Winner != "complete" || loser.Status != "cancelled" || loser.Failure != "" || loser.Ms16 == 0 ||
		winner.Ms64 == 0 || winner.Ms16 > winner.Ms32 || winner.Ms32 > winner.Ms64 || winner.TTFBMs < 80 ||
		result.Members[2].Status != "skipped" {
		t.Fatalf("result %+v", result)
	}
	select {
	case <-stopped:
	case <-time.After(time.Second):
		t.Fatal("losing stream still open")
	}
}

func TestProbeStalledBodyAndTLSBlackhole(t *testing.T) {
	server, roots := probeEndpoint(t, func(w http.ResponseWriter, r *http.Request) {
		probeHeaders(w, r)
		_, _ = w.Write(make([]byte, 16384))
		w.(http.Flusher).Flush()
		<-r.Context().Done()
	})
	req := oneProbe(server.URL)
	req.Members = append(req.Members, raceMember{Tag: "blackhole"})
	dial := func(ctx context.Context, tag, address string) (net.Conn, error) {
		if tag == "blackhole" {
			c, other := net.Pipe()
			go func() { defer other.Close(); _, _ = io.Copy(io.Discard, other) }()
			return c, nil
		}
		return localProbeDial(ctx, tag, address)
	}
	result := raceForTest(t, context.Background(), req, dial, roots)
	a, b := result.Members[0], result.Members[1]
	if result.Winner != "" || a.Reason != "timeout" || a.Status != "degraded" || a.Bytes != 16384 || a.Ms16 == 0 ||
		b.Reason != "timeout" || b.Status != "failed" || b.TTFBMs != 0 || result.ElapsedMs < 2150 || result.ElapsedMs > 3000 {
		t.Fatalf("result %+v", result)
	}
}

func TestProbeWavesAndSharedBudget(t *testing.T) {
	req := oneProbe("https://test.example/")
	req.Members = nil
	for i := range maxRaceMembers {
		req.Members = append(req.Members, raceMember{Tag: fmt.Sprint(i)})
	}
	starts := make([]time.Duration, maxRaceMembers)
	var inFlight, peak atomic.Int32
	begin := time.Now()
	dial := func(ctx context.Context, tag, address string) (net.Conn, error) {
		i := int(tag[0] - '0')
		starts[i] = time.Since(begin)
		n := inFlight.Add(1)
		defer inFlight.Add(-1)
		for previous := peak.Load(); n > previous && !peak.CompareAndSwap(previous, n); previous = peak.Load() {
		}
		<-ctx.Done()
		return nil, ctx.Err()
	}
	result := raceForTest(t, context.Background(), req, dial, nil)
	if result.ElapsedMs < 2750 || result.ElapsedMs > 3300 || peak.Load() != 6 || inFlight.Load() != 0 || result.Winner != "" {
		t.Fatal(result, peak.Load())
	}
	for i, m := range result.Members {
		if m.Reason != "timeout" || starts[i] <= 0 || i >= 4 && starts[i] < 700*time.Millisecond || i >= 6 && starts[i] < 1100*time.Millisecond {
			t.Fatalf("member %+v timeline %+v", m, starts)
		}
	}
}

func TestProbeExplicitCancel(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	dial := func(ctx context.Context, tag, address string) (net.Conn, error) {
		cancel()
		<-ctx.Done()
		return nil, ctx.Err()
	}
	result := raceForTest(t, ctx, oneProbe("https://test.example/"), dial, nil)
	if result.Members[0].Status != "cancelled" || result.Members[0].Failure != "" || result.Winner != "" {
		t.Fatal(result)
	}
}

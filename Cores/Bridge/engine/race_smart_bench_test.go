package engine

import (
	"bufio"
	"bytes"
	"context"
	"crypto/tls"
	"crypto/x509"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"sort"
	"sync/atomic"
	"testing"
	"time"
)

// Synthetic time to a verified choice on a running core, excluding startup and the
// independent 256 KiB check. The workload is fixed, not a population estimate.
// With ten positive trials nearest-rank p95 and p99 both equal the maximum.
func TestSmartBench(t *testing.T) {
	if os.Getenv("SMART_BENCH") != "1" {
		t.Skip("set SMART_BENCH=1 for the loopback benchmark")
	}
	trials := [...]struct {
		healthy, delay int
		active, peak   atomic.Int32
	}{
		{healthy: 1, delay: 300}, {healthy: 2, delay: 350}, {healthy: 3, delay: 400},
		{healthy: 1, delay: 450}, {healthy: 2, delay: 500}, {healthy: 3, delay: 550},
		{healthy: 1, delay: 600}, {healthy: 4, delay: 650}, {healthy: 6, delay: 700},
		{healthy: 2, delay: 800}, {healthy: -1}, {healthy: -1},
	}
	const positives = 10
	// Each CONNECT proxy reaches its own local TLS fixture for the same authority.
	// A direct connection reaches the first fixture, which never produces a winner.
	var authority string
	roots := x509.NewCertPool()
	var ports []int
	var connects, stopped atomic.Int32
	req := raceRequest{Group: "probe-group"}
	control := bytes.Repeat([]byte("Scope-01"), 32768)
	for leaf := range maxRaceMembers {
		server, _ := probeEndpoint(t, func(w http.ResponseWriter, r *http.Request) {
			var round int
			var kind string
			if _, err := fmt.Sscanf(r.URL.Path, "/%d/%s", &round, &kind); err != nil || round < 0 || round >= len(trials) {
				w.WriteHeader(400)
				return
			}
			trial := &trials[round]
			if kind == "control" {
				if leaf != trial.healthy {
					w.WriteHeader(503)
					return
				}
				w.Header().Set("Content-Length", fmt.Sprint(len(control)))
				_, _ = w.Write(control)
				return
			}
			n := trial.active.Add(1)
			defer trial.active.Add(-1)
			for old := trial.peak.Load(); n > old && !trial.peak.CompareAndSwap(old, n); old = trial.peak.Load() {
			}
			switch {
			case leaf == trial.healthy:
				time.Sleep(time.Duration(trial.delay) * time.Millisecond)
				probeHeaders(w, r)
				_, _ = w.Write(make([]byte, probeSize))
			case trial.healthy >= 0 && (leaf == 0 || trial.delay == 800):
				// For the 800 ms case all losing leaves stall, keeping both initial waves live.
				probeHeaders(w, r)
				_, _ = w.Write(make([]byte, 16384))
				w.(http.Flusher).Flush()
				select {
				case <-r.Context().Done():
					stopped.Add(1)
				case <-time.After(4 * time.Second):
				}
			default:
				w.WriteHeader(503)
			}
		})
		if authority == "" {
			authority = server.Listener.Addr().String()
		}
		roots.AddCert(server.Certificate())
		ports = append(ports, probeProxyPort(t, authority, server.Listener.Addr().String(), &connects))
		req.Members = append(req.Members, raceMember{Tag: fmt.Sprintf("leaf-%d", leaf)})
	}
	e := New()
	mustStart(t, e, probeBenchConfig(ports), Options{})
	var samples []int64
	var fp, fn, under3, verified, stalls, unavailable, cancelled int
	var peak int32
	for i := range trials {
		req.URL = fmt.Sprintf("https://%s/%d/check", authority, i)
		payload, _ := json.Marshal(req)
		started := time.Now()
		result, err := e.raceWithRoots(payload, roots)
		if err != nil {
			t.Fatal(err)
		}
		if result.Winner != "" {
			if err = e.Select(req.Group, result.Winner); err != nil {
				t.Fatal(err)
			}
		}
		elapsed := time.Since(started)
		e.interruptRace(true)
		peak = max(peak, trials[i].peak.Load())
		for _, sample := range result.Members {
			if sample.Reason == "http_503" {
				unavailable++
			}
			if sample.Status == "cancelled" {
				cancelled++
				if sample.Failure != "" {
					t.Fatal("cancelled member penalized")
				}
				if sample.Bytes == 16384 && sample.Ms16 > 0 && sample.Ms32 == 0 {
					stalls++
				}
			}
		}
		ok := false
		if result.Winner != "" {
			// A new connection, the actual selected tag and a different full-size response.
			ok = benchConfirm(e.current(), req, result.Winner, authority, i, roots, control)
			if ok {
				verified++
			} else {
				fp++
			}
		}
		if trials[i].healthy >= 0 {
			if !ok {
				fn++
				continue
			}
			samples = append(samples, elapsed.Milliseconds())
			if elapsed <= 3*time.Second {
				under3++
			}
		}
	}
	if len(samples) == 0 {
		t.Fatal("no winner passed the independent control")
	}
	sort.Slice(samples, func(i, j int) bool { return samples[i] < samples[j] })
	p := func(n int) int64 { return samples[(n*len(samples)+99)/100-1] }
	t.Logf("SMART_BENCH loopback-only trials=%d reachable=%d unreachable=%d verified256KiB=%d p50=%dms p95=%dms p99=%dms <=3s=%d/%d (%.1f%%) FP=%d FN=%d maxActive=%d cancelled=%d stall16KiB=%d closed=%d http503=%d CONNECT=%d",
		len(trials), positives, len(trials)-positives, verified, p(50), p(95), p(99), under3, positives, 100*float64(under3)/positives, fp, fn, peak, cancelled, stalls, stopped.Load(), unavailable, connects.Load())
	if fp != 0 || fn != 0 || verified != positives || peak > maxRaceActive || peak < 4 || stalls == 0 || stopped.Load() == 0 || unavailable == 0 || under3 != positives {
		t.Fatal("unexpected loopback benchmark result")
	}
}

func benchConfirm(r *run, req raceRequest, winner, authority string, round int, roots *x509.CertPool, want []byte) bool {
	dial, ok := r.raceDialer(req)
	if !ok {
		return false
	}
	ctx, cancel := context.WithTimeout(r.raceContext(), 1500*time.Millisecond)
	defer cancel()
	raw, err := dial(ctx, winner, authority)
	if err != nil {
		return false
	}
	stop := context.AfterFunc(ctx, func() { _ = raw.Close() })
	defer func() {
		if stop() {
			_ = raw.Close()
		}
	}()
	conn := tls.Client(raw, &tls.Config{ServerName: "127.0.0.1", RootCAs: roots, MinVersion: tls.VersionTLS12})
	request, err := http.NewRequestWithContext(ctx, "GET", fmt.Sprintf("https://%s/%d/control", authority, round), nil)
	if err != nil {
		return false
	}
	request.Close = true
	if err = request.Write(conn); err != nil {
		return false
	}
	response, err := http.ReadResponse(bufio.NewReader(conn), request)
	if err != nil || response.StatusCode != 200 || response.ContentLength != int64(len(want)) {
		return false
	}
	got, err := io.ReadAll(io.LimitReader(response.Body, int64(len(want)+1)))
	return err == nil && bytes.Equal(got, want)
}

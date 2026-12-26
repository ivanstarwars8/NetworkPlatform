package engine

// Shared by the two bridges. Pure control path: there are no active timers, probes or
// network listeners until the host explicitly asks for a race on a running group.

import (
	"bufio"
	"bytes"
	"context"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"encoding/hex"
	"encoding/json"
	"io"
	"net"
	"net/http"
	"net/url"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

const (
	maxRaceMembers = 8
	maxRaceActive  = 6
	raceDeadline   = 2800 * time.Millisecond
	memberDeadline = 2200 * time.Millisecond
	probeSize      = 64 << 10
	MaxRaceRequest = 16 << 10
	recoveryURL    = "https://www.gstatic.com/generate_204"
)

type raceMember struct {
	Tag     string `json:"tag"`
	DelayMs int    `json:"delayMs"`
}

type raceRequest struct {
	Group       string       `json:"group"`
	URL         string       `json:"url"`
	Members     []raceMember `json:"members"`
	Recovery204 bool         `json:"recovery204,omitempty"`
}

// Member times are measured from that member's own start, excluding its scheduled delay.
// A zero milestone means the corresponding byte was never received.
type RaceMemberResult struct {
	Tag       string `json:"tag"`
	Status    string `json:"status"`
	Failure   string `json:"failure"`
	Reason    string `json:"reason"`
	TTFBMs    int64  `json:"ttfbMs"`
	ElapsedMs int64  `json:"elapsedMs"`
	Bytes     int    `json:"bytes"`
	Ms16      int64  `json:"ms16"`
	Ms32      int64  `json:"ms32"`
	Ms64      int64  `json:"ms64"`
}

type RaceResult struct {
	Winner    string             `json:"winner"`
	ElapsedMs int64              `json:"elapsedMs"`
	Members   []RaceMemberResult `json:"members"`
}

type raceDial func(ctx context.Context, tag, address string) (net.Conn, error)

func parseRace(data []byte) (request raceRequest, valid bool) {
	if len(data) == 0 || len(data) > MaxRaceRequest {
		return
	}
	d := json.NewDecoder(bytes.NewReader(data))
	d.DisallowUnknownFields()
	if d.Decode(&request) != nil || d.Decode(new(any)) != io.EOF {
		return
	}
	// No URL normalization here: reject even an explicit :443 or an empty query.
	if request.Recovery204 && request.URL != recoveryURL {
		return
	}
	if len(request.Members) == 0 || len(request.Members) > maxRaceMembers ||
		request.Group == "" || len(request.Group) > 256 || len(request.URL) > 4096 ||
		strings.ContainsAny(request.URL, "#\\ \r\n\t") {
		return
	}
	u, err := url.Parse(request.URL)
	if err != nil || u.Scheme != "https" || u.User != nil || u.Hostname() == "" ||
		strings.HasSuffix(u.Host, ":") || strings.Contains(u.Host, "%") {
		return
	}
	if port := u.Port(); port != "" {
		if n, err := strconv.ParseUint(port, 10, 16); err != nil || n == 0 {
			return
		}
	}
	query, err := url.ParseQuery(u.RawQuery)
	if err != nil {
		return
	}
	for k := range query {
		if strings.EqualFold(k, "nonce") {
			return
		}
	}
	seen := make(map[string]bool)
	for i, member := range request.Members {
		if member.Tag == "" || len(member.Tag) > 256 || seen[member.Tag] || member.DelayMs < 0 || member.DelayMs >= int(raceDeadline/time.Millisecond) {
			return
		}
		seen[member.Tag] = true
		// The host can delay a member but cannot cause an eight-way burst.
		switch {
		case i >= 6:
			request.Members[i].DelayMs = max(1100, member.DelayMs)
		case i >= 4:
			request.Members[i].DelayMs = max(700, member.DelayMs)
		}
	}
	return request, true
}

// The scheduler owns start times and final classifications. A slow adapter cannot delay
// the reply past the shared deadline. The run stays leased until all actual dials leave.
type probeProgress struct {
	mu     sync.Mutex
	result RaceMemberResult
	start  time.Time
}

func millis(d time.Duration) int64 { return max(int64(1), d.Milliseconds()) }

func (p *probeProgress) firstByte() {
	p.mu.Lock()
	p.result.TTFBMs = millis(time.Since(p.start))
	p.mu.Unlock()
}

func (p *probeProgress) read(n int) {
	p.mu.Lock()
	defer p.mu.Unlock()
	r := &p.result
	r.Bytes += n
	elapsed := millis(time.Since(p.start))
	if r.Bytes >= 16<<10 && r.Ms16 == 0 {
		r.Ms16 = elapsed
	}
	if r.Bytes >= 32<<10 && r.Ms32 == 0 {
		r.Ms32 = elapsed
	}
	if r.Bytes == probeSize {
		r.Ms64 = elapsed
	}
}

func (p *probeProgress) snapshot(at time.Time, reason string) RaceMemberResult {
	p.mu.Lock()
	r := p.result
	p.mu.Unlock()
	if p.start.IsZero() {
		r.Status = "skipped"
		return r
	}
	r.ElapsedMs = millis(min(at.Sub(p.start), memberDeadline))
	r.Reason = reason
	switch {
	case reason == "":
		r.Status = "ready"
	case reason == "cancelled":
		r.Status = "cancelled"
	case reason == "http_429" || strings.HasPrefix(reason, "http_5") ||
		((reason == "timeout" || reason == "body") && r.Bytes > 0):
		r.Status, r.Failure = "degraded", "soft"
	default:
		r.Status, r.Failure = "failed", "hard"
	}
	return r
}

func runRace(ctx context.Context, start time.Time, req raceRequest, dial raceDial, roots *x509.CertPool, workers *sync.WaitGroup) RaceResult {
	ctx, cancel := context.WithDeadline(ctx, start.Add(raceDeadline))
	defer cancel()
	type completion struct {
		index  int
		reason string
		end    time.Time
	}
	count := len(req.Members)
	out := RaceResult{Members: make([]RaceMemberResult, count)}
	progress := make([]probeProgress, count)
	order := make([]int, count)
	for i, m := range req.Members {
		progress[i].result.Tag = m.Tag
		order[i] = i
	}
	sort.SliceStable(order, func(i, j int) bool { return req.Members[order[i]].DelayMs < req.Members[order[j]].DelayMs })
	end := start.Add(raceDeadline)
	done := make(chan completion, count)
	active := 0
	for out.Winner == "" && ctx.Err() == nil && time.Now().Before(end) {
		var wake <-chan time.Time
		var timer *time.Timer
		for len(order) > 0 && active < maxRaceActive {
			i := order[0]
			m := req.Members[i]
			until := time.Until(start.Add(time.Duration(m.DelayMs) * time.Millisecond))
			if until > 0 {
				timer = time.NewTimer(until)
				wake = timer.C
				break
			}
			if ctx.Err() != nil {
				break
			}
			order = order[1:]
			active++
			progress[i].start = time.Now()
			workers.Add(1)
			go func() {
				defer workers.Done()
				memberCtx, stop := context.WithDeadline(ctx, progress[i].start.Add(memberDeadline))
				defer stop()
				reason := probe(memberCtx, req, m.Tag, dial, roots, &progress[i])
				now := time.Now()
				if now.Sub(progress[i].start) >= memberDeadline || memberCtx.Err() == context.DeadlineExceeded {
					reason = "timeout"
				}
				done <- completion{i, reason, now}
			}()
		}
		if active == 0 && wake == nil {
			break
		}
		select {
		case c := <-done:
			active--
			if ctx.Err() == nil && c.end.Before(end) {
				r := progress[c.index].snapshot(c.end, c.reason)
				if r.Status == "ready" {
					out.Winner = r.Tag
					if req.Recovery204 {
						// A 204 establishes reachability only. Never count it as a 64 KiB sample.
						r.Status = "reachable"
					}
				}
				out.Members[c.index] = r
			}
		case <-ctx.Done():
		case <-wake:
		}
		if timer != nil {
			timer.Stop()
		}
	}
	now := time.Now()
	timedOut := ctx.Err() == context.DeadlineExceeded || !now.Before(end)
	cancel()
	out.ElapsedMs = millis(now.Sub(start))
	for i := range progress {
		if out.Members[i].Status != "" {
			continue
		}
		why := "cancelled"
		if timedOut && out.Winner == "" {
			why = "timeout"
		}
		out.Members[i] = progress[i].snapshot(now, why)
	}
	return out
}

// One HTTPS/1.1 request per leaf outbound. No default transport, proxy environment,
// connection pool, redirect, retry, cookie jar, decompression or direct fallback.
// The real core adapters get the request context, including its deadline. Closing the
// raw stream on cancellation also interrupts Xray virtual streams without SetDeadline.
func probe(ctx context.Context, req raceRequest, tag string, dial raceDial, roots *x509.CertPool, state *probeProgress) (reason string) {
	defer func() {
		if recover() != nil {
			reason = "internal"
		} // never pass a panic, URL or native error text to the caller
	}()
	if ctx.Err() != nil {
		return "cancelled"
	}
	if req.Recovery204 && req.URL != recoveryURL {
		return "url"
	}
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, req.URL, nil)
	if err != nil {
		return "url"
	}
	u := request.URL
	var nonce string
	if !req.Recovery204 {
		var random [16]byte
		if _, err := rand.Read(random[:]); err != nil {
			return "internal"
		}
		nonce = hex.EncodeToString(random[:])
		if u.RawQuery != "" {
			u.RawQuery += "&"
		}
		u.RawQuery += "nonce=" + nonce
	}
	request.Header.Set("Cache-Control", "no-store, no-cache")
	request.Header.Set("Pragma", "no-cache")
	request.Header.Set("Accept-Encoding", "identity")
	request.Header.Set("User-Agent", "")
	request.Close = true
	port := u.Port()
	if port == "" {
		port = "443"
	}
	raw, err := dial(ctx, tag, net.JoinHostPort(u.Hostname(), port))
	if err != nil || raw == nil {
		return "dial"
	}
	closeRaw := sync.OnceFunc(func() { _ = raw.Close() })
	interrupt := context.AfterFunc(ctx, closeRaw)
	defer interrupt()
	defer closeRaw()
	conn := tls.Client(raw, &tls.Config{ServerName: u.Hostname(), RootCAs: roots, MinVersion: tls.VersionTLS12, NextProtos: []string{"http/1.1"}})
	if conn.Handshake() != nil {
		return "tls"
	}
	if request.Write(conn) != nil {
		return "write"
	}
	// Cap the untrusted header section separately from the fixed-size body.
	const maxHeader = 16 << 10
	limited := &io.LimitedReader{R: conn, N: maxHeader}
	reader := bufio.NewReader(limited)
	if _, err = reader.Peek(1); err != nil {
		return "headers"
	}
	state.firstByte()
	response, err := http.ReadResponse(reader, request)
	if err != nil {
		return "headers"
	}
	if req.Recovery204 {
		if response.StatusCode != http.StatusNoContent {
			return "http_" + strconv.Itoa(response.StatusCode)
		}
		if length := response.Header.Get("Content-Length"); (length != "" && length != "0") ||
			len(response.TransferEncoding) != 0 || reader.Buffered() != 0 {
			return "length"
		}
		if ctx.Err() != nil {
			return "cancelled"
		}
		return ""
	}
	if response.StatusCode != http.StatusOK {
		return "http_" + strconv.Itoa(response.StatusCode)
	}
	if v := response.Header.Values("X-Probe-Nonce"); len(v) != 1 || v[0] != nonce {
		return "nonce"
	}
	noStore := false
	for _, value := range response.Header.Values("Cache-Control") {
		for _, token := range strings.Split(value, ",") {
			if strings.EqualFold(strings.TrimSpace(token), "no-store") {
				noStore = true
			}
		}
	}
	if !noStore {
		return "cache"
	}
	if response.ContentLength != probeSize || len(response.TransferEncoding) != 0 {
		return "length"
	}
	for _, value := range response.Header.Values("Content-Encoding") {
		if !strings.EqualFold(value, "identity") {
			return "encoding"
		}
	}
	limited.N += probeSize
	// Do not drain a failed or rejected response: closing the underlying stream is final.
	var chunk [8192]byte
	read := 0
	for read < probeSize {
		n, err := response.Body.Read(chunk[:])
		if n > 0 {
			read += n
			state.read(n)
		}
		if read == probeSize {
			break
		}
		if err != nil || n == 0 {
			return "body"
		}
	}
	if reader.Buffered() != 0 {
		return "length"
	}
	if ctx.Err() != nil {
		return "cancelled"
	}
	return ""
}

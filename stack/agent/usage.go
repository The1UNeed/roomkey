package main

// Per-user traffic for the cores other than Xray.
//
// sing-box: roomkey's own sing-box build carries the V2Ray stats API (the
// official builds leave it out). `roomkey-agent stats` asks it, or Xray, for
// the counters of a pattern, the way `xray api statsquery` prints them, so
// lib/users.sh banks both the same way. It speaks gRPC with the standard
// library only: the request and the answer are small, fixed protobuf messages.
//
// mihomo has no per-user counters at all. Its controller lists the open
// connections, each with the user who made it (metadata.inboundUser) and its
// bytes so far. The sampler polls that list every second and credits each
// connection's growth to its user. A connection that opens and closes between
// two polls is missed, so mihomo's counts are close but may be a little low.
// It writes each user's running total, under an epoch that changes whenever
// the sampler starts over, to a file lib/users.sh reads under its own lock: no
// reset handshake, so nothing is counted twice and a missed read loses nothing.

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"time"
)

const (
	statsTimeout   = 10 * time.Second
	mihomoEvery    = time.Second     // how often mihomo's connections are sampled
	mihomoFlush    = 5 * time.Second // how often a changed total reaches the file
	mihomoBeat     = time.Minute     // the file is rewritten this often even unchanged: it says the sampler runs
	defaultDir     = "/etc/roomkey"  // beside agent.json
	mihomoAPIFile  = "mihomo-api.json"
	mihomoUseFile  = "mihomo-usage.json"
	maxConnections = 8 << 20 // the largest /connections answer read
)

// statsServices are the gRPC paths of QueryStats: the same messages, under
// each core's service name. sing-box's proto says experimental.v2rayapi, but
// it registers the service under V2Ray's name (experimental/v2rayapi/stats.go
// sets StatsService_ServiceDesc.ServiceName), which is what it answers to.
var statsServices = map[string]string{
	"xray":     "/xray.app.stats.command.StatsService/QueryStats",
	"sing-box": "/v2ray.core.app.stats.command.StatsService/QueryStats",
}

type stat struct {
	Name  string `json:"name"`
	Value int64  `json:"value"`
}

// ── protobuf, just enough for QueryStats ─────────────────────────────────────

func appendVarint(b []byte, v uint64) []byte {
	for v >= 0x80 {
		b = append(b, byte(v)|0x80)
		v >>= 7
	}
	return append(b, byte(v))
}

// encodeQuery is QueryStatsRequest{pattern = 1, reset = 2}.
func encodeQuery(pattern string, reset bool) []byte {
	var b []byte
	if pattern != "" {
		b = append(b, 0x0a)
		b = appendVarint(b, uint64(len(pattern)))
		b = append(b, pattern...)
	}
	if reset {
		b = append(b, 0x10, 0x01)
	}
	return b
}

func readVarint(b []byte) (uint64, int, error) {
	var v uint64
	for i := 0; i < len(b) && i < 10; i++ {
		v |= uint64(b[i]&0x7f) << (7 * i)
		if b[i] < 0x80 {
			return v, i + 1, nil
		}
	}
	return 0, 0, errors.New("bad varint")
}

// fields walks a message: each field's number, wire type, and its value (the
// varint, or the bytes of a length-delimited field). Other wire types are skipped.
func fields(b []byte, each func(num int, wire int, v uint64, data []byte) error) error {
	for len(b) > 0 {
		key, n, err := readVarint(b)
		if err != nil {
			return err
		}
		b = b[n:]
		num, wire := int(key>>3), int(key&7)
		switch wire {
		case 0:
			v, n, err := readVarint(b)
			if err != nil {
				return err
			}
			b = b[n:]
			if err := each(num, wire, v, nil); err != nil {
				return err
			}
		case 1:
			if len(b) < 8 {
				return errors.New("short fixed64")
			}
			b = b[8:]
		case 2:
			l, n, err := readVarint(b)
			if err != nil || uint64(len(b)-n) < l {
				return errors.New("bad length")
			}
			if err := each(num, wire, 0, b[n:n+int(l)]); err != nil {
				return err
			}
			b = b[n+int(l):]
		case 5:
			if len(b) < 4 {
				return errors.New("short fixed32")
			}
			b = b[4:]
		default:
			return fmt.Errorf("wire type %d", wire)
		}
	}
	return nil
}

// decodeStats reads QueryStatsResponse{repeated Stat stat = 1}, Stat{name = 1, value = 2}.
func decodeStats(b []byte) ([]stat, error) {
	out := []stat{}
	err := fields(b, func(num, wire int, _ uint64, data []byte) error {
		if num != 1 || wire != 2 {
			return nil
		}
		var s stat
		if err := fields(data, func(num, wire int, v uint64, data []byte) error {
			switch {
			case num == 1 && wire == 2:
				s.Name = string(data)
			case num == 2 && wire == 0:
				s.Value = int64(v)
			}
			return nil
		}); err != nil {
			return err
		}
		out = append(out, s)
		return nil
	})
	return out, err
}

// ── gRPC over HTTP/2 without TLS (the APIs listen on loopback) ───────────────

var h2c = func() *http.Client {
	tr := &http.Transport{}
	tr.Protocols = new(http.Protocols)
	tr.Protocols.SetUnencryptedHTTP2(true)
	return &http.Client{Transport: tr, Timeout: statsTimeout}
}()

// queryStats asks a core's stats API for the counters whose names contain
// pattern (reset: each set back to zero as it is read).
func queryStats(ctx context.Context, addr, core, pattern string, reset bool) ([]stat, error) {
	path, ok := statsServices[core]
	if !ok {
		return nil, fmt.Errorf("no stats API for %q", core)
	}
	msg := encodeQuery(pattern, reset)
	frame := make([]byte, 5, 5+len(msg))
	binary.BigEndian.PutUint32(frame[1:], uint32(len(msg)))
	frame = append(frame, msg...)
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, "http://"+addr+path, bytes.NewReader(frame))
	if err != nil {
		return nil, err
	}
	req.Header.Set("Content-Type", "application/grpc")
	req.Header.Set("TE", "trailers")
	resp, err := h2c.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	body, err := io.ReadAll(io.LimitReader(resp.Body, 16<<20))
	if err != nil {
		return nil, err
	}
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("stats API answered %d", resp.StatusCode)
	}
	// the status is a trailer, or a header when there is no message at all
	status := resp.Trailer.Get("Grpc-Status")
	if status == "" {
		status = resp.Header.Get("Grpc-Status")
	}
	if status != "" && status != "0" {
		m := resp.Trailer.Get("Grpc-Message")
		if m == "" {
			m = resp.Header.Get("Grpc-Message")
		}
		return nil, fmt.Errorf("stats API: status %s %s", status, m)
	}
	if len(body) == 0 {
		return []stat{}, nil
	}
	if len(body) < 5 || body[0] != 0 {
		return nil, errors.New("stats API: unexpected answer")
	}
	n := binary.BigEndian.Uint32(body[1:5])
	if uint64(len(body)-5) < uint64(n) {
		return nil, errors.New("stats API: short answer")
	}
	return decodeStats(body[5 : 5+n])
}

// statsCommand is `roomkey-agent stats -s ADDR -core xray|sing-box -pattern P [-reset]`.
func statsCommand(ctx context.Context, args []string) error {
	fs := flag.NewFlagSet("stats", flag.ContinueOnError)
	addr := fs.String("s", "127.0.0.1:10085", "the stats API's address")
	core := fs.String("core", "xray", "xray or sing-box")
	pattern := fs.String("pattern", "", "counters whose name contains this")
	reset := fs.Bool("reset", false, "set each counter back to zero as it is read")
	if err := fs.Parse(args); err != nil {
		return err
	}
	ctx, cancel := context.WithTimeout(ctx, statsTimeout)
	defer cancel()
	st, err := queryStats(ctx, *addr, *core, *pattern, *reset)
	if err != nil {
		return err
	}
	return json.NewEncoder(os.Stdout).Encode(map[string]any{"stat": st})
}

// ── mihomo: sampling the connections ─────────────────────────────────────────

type mihomoAPI struct {
	URL    string `json:"url"`
	Secret string `json:"secret"`
}

type mihomoConn struct {
	ID       string `json:"id"`
	Upload   int64  `json:"upload"`
	Download int64  `json:"download"`
	Metadata struct {
		InboundUser string `json:"inboundUser"`
	} `json:"metadata"`
}

// usageFile is what the sampler writes: each user's bytes since the epoch
// began, keyed by mihomo's inboundUser (rku-NAME, or a TUIC user's UUID).
type usageFile struct {
	Epoch string           `json:"epoch"`
	At    int64            `json:"at"`
	Users map[string]int64 `json:"users"`
}

type sampler struct {
	dir    string
	client *http.Client
	epoch  string
	seen   map[string]int64 // connection id → its bytes at the last poll
	totals map[string]int64
	primed bool // the first poll only notes what is open: those bytes were before this epoch
	dirty  bool
	wrote  time.Time
}

func newSampler(dir string) *sampler {
	r := make([]byte, 3)
	_, _ = rand.Read(r)
	s := &sampler{
		dir:    dir,
		client: &http.Client{Timeout: 5 * time.Second},
		epoch:  fmt.Sprintf("%010d-%s", time.Now().Unix(), hex.EncodeToString(r)),
		seen:   map[string]int64{},
		totals: map[string]int64{},
	}
	// carry on from what an earlier run wrote: lib/users.sh may not have
	// banked all of it yet, and a new epoch would count it from zero
	var f usageFile
	if b, err := os.ReadFile(filepath.Join(dir, mihomoUseFile)); err == nil && json.Unmarshal(b, &f) == nil && f.Epoch != "" && f.Users != nil {
		s.epoch, s.totals = f.Epoch, f.Users
	}
	return s
}

func (s *sampler) api() (mihomoAPI, bool) {
	var a mihomoAPI
	b, err := os.ReadFile(filepath.Join(s.dir, mihomoAPIFile))
	if err != nil || json.Unmarshal(b, &a) != nil || !strings.HasPrefix(a.URL, "http://127.0.0.1:") {
		return a, false
	}
	return a, true
}

// poll reads the open connections once and credits what each grew by.
func (s *sampler) poll(ctx context.Context, a mihomoAPI) error {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, strings.TrimRight(a.URL, "/")+"/connections", nil)
	if err != nil {
		return err
	}
	if a.Secret != "" {
		req.Header.Set("Authorization", "Bearer "+a.Secret)
	}
	resp, err := s.client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("mihomo answered %d", resp.StatusCode)
	}
	var body struct {
		Connections []mihomoConn `json:"connections"`
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, maxConnections)).Decode(&body); err != nil {
		return err
	}
	s.credit(body.Connections)
	return nil
}

func (s *sampler) credit(conns []mihomoConn) {
	now := make(map[string]int64, len(conns))
	for _, c := range conns {
		user := c.Metadata.InboundUser
		if c.ID == "" || user == "" || len(user) > 64 {
			continue
		}
		b := max(c.Upload, 0) + max(c.Download, 0)
		now[c.ID] = b
		prev, known := s.seen[c.ID]
		var d int64
		switch {
		case known:
			d = b - prev
		case s.primed:
			d = b // opened since the last poll: all of it is new
		}
		if d > 0 {
			s.totals[user] += d
			s.dirty = true
		}
	}
	// closed connections leave the list; a failed poll keeps what was seen
	s.seen = now
	s.primed = true
}

func (s *sampler) flush(force bool) error {
	if !force && !(s.dirty && time.Since(s.wrote) >= mihomoFlush) && time.Since(s.wrote) < mihomoBeat {
		return nil
	}
	b, err := json.Marshal(usageFile{Epoch: s.epoch, At: time.Now().Unix(), Users: s.totals})
	if err != nil {
		return err
	}
	tmp, err := os.CreateTemp(s.dir, ".mihomo-usage-*")
	if err != nil {
		return err
	}
	defer os.Remove(tmp.Name())
	if _, err := tmp.Write(b); err != nil {
		tmp.Close()
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	if err := os.Rename(tmp.Name(), filepath.Join(s.dir, mihomoUseFile)); err != nil {
		return err
	}
	s.dirty, s.wrote = false, time.Now()
	return nil
}

// run samples until ctx ends. Without mihomo's controller (no mihomo, no
// panel users, an older roomkey) it waits and looks again; its file is left
// as it is, and grows stale, which tells lib/users.sh nobody is counting.
func (s *sampler) run(ctx context.Context) {
	failing := false
	for {
		if a, ok := s.api(); ok {
			if err := s.poll(ctx, a); err != nil {
				if !failing && ctx.Err() == nil {
					log.Printf("mihomo usage: %v", err)
				}
				failing = true
			} else {
				failing = false
				if err := s.flush(false); err != nil {
					log.Printf("mihomo usage: %v", err)
				}
			}
		}
		select {
		case <-ctx.Done():
			if s.primed {
				_ = s.flush(true)
			}
			return
		case <-time.After(mihomoEvery):
		}
	}
}

// sampleCommand is `roomkey-agent mihomo-sample [-dir /etc/roomkey]`: the
// sampler alone, as `run` starts it beside the sync loop (for tests and for
// a server whose panel is out of reach).
func sampleCommand(ctx context.Context, args []string) error {
	fs := flag.NewFlagSet("mihomo-sample", flag.ContinueOnError)
	dir := fs.String("dir", defaultDir, "where mihomo-api.json is and mihomo-usage.json goes")
	if err := fs.Parse(args); err != nil {
		return err
	}
	newSampler(*dir).run(ctx)
	return nil
}

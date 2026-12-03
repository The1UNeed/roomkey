package main

import (
	"context"
	"encoding/binary"
	"encoding/json"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
)

// encodeStats is QueryStatsResponse, as a core sends it.
func encodeStats(st []stat) []byte {
	var out []byte
	for _, s := range st {
		var m []byte
		m = append(m, 0x0a)
		m = appendVarint(m, uint64(len(s.Name)))
		m = append(m, s.Name...)
		m = append(m, 0x10)
		m = appendVarint(m, uint64(s.Value))
		out = append(out, 0x0a)
		out = appendVarint(out, uint64(len(m)))
		out = append(out, m...)
	}
	return out
}

// a fake stats API over HTTP/2 without TLS, as Xray and sing-box serve it
func fakeStats(t *testing.T, check func(path string, pattern string, reset bool), st []stat) string {
	t.Helper()
	mux := http.NewServeMux()
	mux.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		if r.ProtoMajor != 2 || r.Header.Get("Content-Type") != "application/grpc" {
			http.Error(w, "not gRPC", http.StatusBadRequest)
			return
		}
		body, _ := io.ReadAll(r.Body)
		if len(body) < 5 {
			http.Error(w, "short", http.StatusBadRequest)
			return
		}
		var pattern string
		var reset bool
		_ = fields(body[5:], func(num, wire int, v uint64, data []byte) error {
			if num == 1 && wire == 2 {
				pattern = string(data)
			}
			if num == 2 && wire == 0 {
				reset = v == 1
			}
			return nil
		})
		check(r.URL.Path, pattern, reset)
		msg := encodeStats(st)
		frame := make([]byte, 5, 5+len(msg))
		binary.BigEndian.PutUint32(frame[1:], uint32(len(msg)))
		w.Header().Set("Content-Type", "application/grpc")
		w.Header().Set("Trailer", "Grpc-Status")
		_, _ = w.Write(append(frame, msg...))
		w.Header().Set("Grpc-Status", "0")
	})
	srv := &http.Server{Handler: mux}
	srv.Protocols = new(http.Protocols)
	srv.Protocols.SetUnencryptedHTTP2(true)
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	go srv.Serve(ln)
	t.Cleanup(func() { srv.Close() })
	return ln.Addr().String()
}

func TestQueryStatsSingBox(t *testing.T) {
	want := []stat{{"user>>>rku-alex>>>traffic>>>uplink", 1234}, {"user>>>rku-alex>>>traffic>>>downlink", 5 << 30}}
	addr := fakeStats(t, func(path, pattern string, reset bool) {
		if path != "/v2ray.core.app.stats.command.StatsService/QueryStats" || pattern != "user>>>rku-" || !reset {
			t.Errorf("asked %s %q reset=%v", path, pattern, reset)
		}
	}, want)
	got, err := queryStats(context.Background(), addr, "sing-box", "user>>>rku-", true)
	if err != nil {
		t.Fatal(err)
	}
	if len(got) != 2 || got[0] != want[0] || got[1] != want[1] {
		t.Fatalf("got %+v", got)
	}
}

func TestQueryStatsXrayPathAndEmpty(t *testing.T) {
	addr := fakeStats(t, func(path, _ string, reset bool) {
		if path != "/xray.app.stats.command.StatsService/QueryStats" || reset {
			t.Errorf("asked %s reset=%v", path, reset)
		}
	}, nil)
	got, err := queryStats(context.Background(), addr, "xray", "user>>>", false)
	if err != nil || len(got) != 0 {
		t.Fatalf("got %+v, %v", got, err)
	}
	if _, err := queryStats(context.Background(), addr, "mihomo", "", false); err == nil {
		t.Fatal("mihomo has no stats API")
	}
}

func TestQueryStatsUnreachable(t *testing.T) {
	ln, _ := net.Listen("tcp", "127.0.0.1:0")
	addr := ln.Addr().String()
	ln.Close()
	if _, err := queryStats(context.Background(), addr, "sing-box", "", false); err == nil {
		t.Fatal("no API: an error, never an empty list (that would read as no traffic)")
	}
}

func conn(id, user string, up, down int64) mihomoConn {
	c := mihomoConn{ID: id, Upload: up, Download: down}
	c.Metadata.InboundUser = user
	return c
}

func TestSamplerCredits(t *testing.T) {
	s := newSampler(t.TempDir())
	// the first poll only notes what is open: those bytes are from before
	s.credit([]mihomoConn{conn("a", "rku-alex", 100, 900), conn("o", "", 5, 5)})
	if len(s.totals) != 0 {
		t.Fatalf("first poll counted %v", s.totals)
	}
	// growth of a known connection; a new one counts whole; the owner's (no user) never
	s.credit([]mihomoConn{conn("a", "rku-alex", 150, 1350), conn("b", "rku-bob", 10, 30), conn("o", "", 50, 50)})
	if s.totals["rku-alex"] != 500 || s.totals["rku-bob"] != 40 || len(s.totals) != 2 {
		t.Fatalf("totals %v", s.totals)
	}
	// a closed connection leaves; a counter that went down is not negative
	s.credit([]mihomoConn{conn("b", "rku-bob", 5, 5)})
	if s.totals["rku-alex"] != 500 || s.totals["rku-bob"] != 40 {
		t.Fatalf("totals %v", s.totals)
	}
	// "a" seen again later (an id is never reused, but if it were): counted from zero, not twice
	s.credit([]mihomoConn{conn("a", "rku-alex", 0, 10)})
	if s.totals["rku-alex"] != 510 {
		t.Fatalf("totals %v", s.totals)
	}
}

func TestSamplerPollAndFile(t *testing.T) {
	dir := t.TempDir()
	answers := [][]mihomoConn{
		{conn("a", "rku-alex", 1, 1)},
		{conn("a", "rku-alex", 1001, 1)},
	}
	n := 0
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/connections" || r.Header.Get("Authorization") != "Bearer s3cret" {
			http.Error(w, "no", http.StatusUnauthorized)
			return
		}
		_ = json.NewEncoder(w).Encode(map[string]any{"connections": answers[min(n, len(answers)-1)]})
		n++
	}))
	defer srv.Close()
	s := newSampler(dir)
	if _, ok := s.api(); ok {
		t.Fatal("no api file: not sampling")
	}
	api, _ := json.Marshal(mihomoAPI{URL: srv.URL, Secret: "s3cret"})
	if err := os.WriteFile(filepath.Join(dir, mihomoAPIFile), api, 0o600); err != nil {
		t.Fatal(err)
	}
	a, ok := s.api()
	if !ok {
		t.Fatal("api file not read")
	}
	for i := 0; i < 2; i++ {
		if err := s.poll(context.Background(), a); err != nil {
			t.Fatal(err)
		}
	}
	if err := s.flush(true); err != nil {
		t.Fatal(err)
	}
	var f usageFile
	b, _ := os.ReadFile(filepath.Join(dir, mihomoUseFile))
	if json.Unmarshal(b, &f) != nil || f.Users["rku-alex"] != 1000 || f.Epoch != s.epoch || f.At == 0 {
		t.Fatalf("file %s", b)
	}
	// a wrong secret is an error, and counts nothing
	if err := s.poll(context.Background(), mihomoAPI{URL: srv.URL, Secret: "wrong"}); err == nil {
		t.Fatal("refused poll must fail")
	}
}

func TestSamplerAPIOnlyLoopback(t *testing.T) {
	dir := t.TempDir()
	api, _ := json.Marshal(mihomoAPI{URL: "http://10.0.0.5:9090"})
	_ = os.WriteFile(filepath.Join(dir, mihomoAPIFile), api, 0o600)
	if _, ok := newSampler(dir).api(); ok {
		t.Fatal("a controller off loopback is never asked")
	}
}

func TestSamplerResumesItsFile(t *testing.T) {
	dir := t.TempDir()
	// written by the run before a restart, and not yet banked by lib/users.sh
	_ = os.WriteFile(filepath.Join(dir, mihomoUseFile), []byte(`{"epoch":"0000000001-aaaaaa","at":1,"users":{"rku-alex":262144}}`), 0o600)
	s := newSampler(dir)
	if s.epoch != "0000000001-aaaaaa" || s.totals["rku-alex"] != 262144 {
		t.Fatalf("restart lost the totals: %s %v", s.epoch, s.totals)
	}
	s.credit(nil)
	s.credit([]mihomoConn{conn("a", "rku-alex", 6, 0)})
	if s.totals["rku-alex"] != 262150 {
		t.Fatalf("totals %v", s.totals)
	}
}

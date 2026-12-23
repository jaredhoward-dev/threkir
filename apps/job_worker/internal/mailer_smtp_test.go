package internal

import (
	"bufio"
	"context"
	"errors"
	"net"
	"net/smtp"
	"strings"
	"sync"
	"testing"
	"time"
)

// smtpServer answers one connection with script, which sees each command line.
// An empty answer hangs up.
func smtpServer(t *testing.T, greet bool, answer func(cmd string) string) string {
	t.Helper()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = ln.Close() })
	go func() {
		conn, err := ln.Accept()
		if err != nil {
			return
		}
		defer func() { _ = conn.Close() }()
		if greet {
			_, _ = conn.Write([]byte("220 test ESMTP\r\n"))
		}
		inData := false
		sc := bufio.NewScanner(conn)
		for sc.Scan() {
			line := sc.Text()
			if inData {
				if line == "." {
					inData = false
					_, _ = conn.Write([]byte("250 queued\r\n"))
				}
				continue
			}
			if !greet {
				continue
			}
			out := answer(line)
			if out == "" {
				return
			}
			inData = strings.HasPrefix(out, "354")
			_, _ = conn.Write([]byte(out + "\r\n"))
		}
	}()
	return ln.Addr().String()
}

func TestSMTPSender_AFailedGoodbyeIsStillASentMessage(t *testing.T) {
	var cmds []string
	hungUp := make(chan struct{})
	addr := smtpServer(t, true, func(cmd string) string {
		cmds = append(cmds, cmd)
		switch {
		case cmd == "DATA":
			return "354 go"
		case cmd == "QUIT":
			close(hungUp)
			return ""
		}
		return "250 ok"
	})
	s := &SMTPSender{Addr: addr, From: "Threkir <noreply@threkir.com>"}
	if err := s.Send(context.Background(), "runner@example.com", Email{Subject: "s", Body: "b"}); err != nil {
		t.Fatalf("the server accepted the message, so a retry would send it twice: %v", err)
	}
	<-hungUp
	got := strings.Join(cmds, "|")
	if !strings.Contains(got, "MAIL FROM:<noreply@threkir.com>") || !strings.Contains(got, "RCPT TO:<runner@example.com>") {
		t.Fatalf("commands: %s", got)
	}
}

func TestSMTPSender_AQuietServerCannotOutlastTheJob(t *testing.T) {
	addr := smtpServer(t, false, nil)
	ctx, cancel := context.WithTimeout(context.Background(), 50*time.Millisecond)
	defer cancel()
	start := time.Now()
	err := (&SMTPSender{Addr: addr, From: "a@b.c"}).Send(ctx, "d@e.f", Email{Subject: "s", Body: "b"})
	if !errors.Is(err, context.DeadlineExceeded) || !isTransient(err) {
		t.Fatalf("err=%v, want a deadline the worker retries", err)
	}
	if time.Since(start) > 5*time.Second {
		t.Fatal("Send ignored its context")
	}
}

func TestSMTPSender_SignsInBeforeSending(t *testing.T) {
	var cmds []string
	quit := make(chan struct{})
	addr := smtpServer(t, true, func(cmd string) string {
		cmds = append(cmds, cmd)
		switch {
		case strings.HasPrefix(cmd, "EHLO"):
			return "250-test\r\n250 AUTH PLAIN"
		case strings.HasPrefix(cmd, "AUTH"):
			return "235 ok"
		case cmd == "DATA":
			return "354 go"
		case cmd == "QUIT":
			close(quit)
			return "221 bye"
		}
		return "250 ok"
	})
	s := &SMTPSender{Addr: addr, From: "a@b.c", Auth: smtp.PlainAuth("", "u", "p", "127.0.0.1")}
	if err := s.Send(context.Background(), "d@e.f", Email{Subject: "s", Body: "b"}); err != nil {
		t.Fatal(err)
	}
	<-quit
	got := strings.Join(cmds, "|")
	if auth, mail := strings.Index(got, "AUTH PLAIN"), strings.Index(got, "MAIL FROM"); auth < 0 || mail < auth {
		t.Fatalf("commands: %s", got)
	}
}

func TestSMTPSender_AnUpgradeThatFailsSendsNothing(t *testing.T) {
	var mu sync.Mutex
	var cmds []string
	addr := smtpServer(t, true, func(cmd string) string {
		mu.Lock()
		defer mu.Unlock()
		cmds = append(cmds, cmd)
		switch {
		case strings.HasPrefix(cmd, "EHLO"):
			return "250-test\r\n250 STARTTLS"
		case cmd == "STARTTLS":
			return "454 not now"
		}
		return "250 ok"
	})
	if err := (&SMTPSender{Addr: addr, From: "a@b.c"}).Send(context.Background(), "d@e.f", Email{Subject: "s", Body: "b"}); err == nil {
		t.Fatal("sent without the encryption the server offered")
	}
	mu.Lock()
	defer mu.Unlock()
	if got := strings.Join(cmds, "|"); !strings.Contains(got, "STARTTLS") || strings.Contains(got, "MAIL FROM") {
		t.Fatalf("commands: %s", got)
	}
}

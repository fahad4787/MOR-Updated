package main

// Minimal FastAGI protocol: Asterisk connects to us over TCP, sends the call's details as
// "agi_name: value" lines, then we send commands (SET VARIABLE, GET FULL VARIABLE) one per line
// and read one "200 result=..." reply for each.

import (
	"bufio"
	"fmt"
	"net"
	"strings"
	"time"
)

type agiSession struct {
	conn net.Conn
	r    *bufio.Reader
	env  map[string]string
	args []string
}

func newAGISession(conn net.Conn) (*agiSession, error) {
	_ = conn.SetDeadline(time.Now().Add(10 * time.Second))
	s := &agiSession{conn: conn, r: bufio.NewReader(conn), env: map[string]string{}}
	for {
		line, err := s.r.ReadString('\n')
		if err != nil {
			return nil, err
		}
		line = strings.TrimRight(line, "\r\n")
		if line == "" {
			break
		}
		k, v, ok := strings.Cut(line, ": ")
		if !ok {
			continue
		}
		s.env[k] = v
		if strings.HasPrefix(k, "agi_arg_") {
			s.args = append(s.args, v)
		}
	}
	return s, nil
}

// Script name from agi://host:port/<script>
func (s *agiSession) script() string {
	if v := s.env["agi_network_script"]; v != "" {
		return v
	}
	req := s.env["agi_request"]
	if i := strings.LastIndex(req, "/"); i >= 0 {
		return req[i+1:]
	}
	return req
}

func (s *agiSession) arg(i int) string {
	if i < len(s.args) {
		return s.args[i]
	}
	return ""
}

// command sends one AGI command and returns the text after "200 result=".
func (s *agiSession) command(cmd string) (string, error) {
	if _, err := fmt.Fprintf(s.conn, "%s\n", cmd); err != nil {
		return "", err
	}
	for {
		line, err := s.r.ReadString('\n')
		if err != nil {
			return "", err
		}
		line = strings.TrimRight(line, "\r\n")
		if line == "" || strings.HasPrefix(line, "HANGUP") {
			continue // hangup notice, not our reply
		}
		if !strings.HasPrefix(line, "200 ") {
			return "", fmt.Errorf("agi %q: %s", cmd, line)
		}
		return strings.TrimPrefix(line, "200 result="), nil
	}
}

func (s *agiSession) set(name, value string) error {
	value = strings.NewReplacer(`\`, `\\`, `"`, `\"`).Replace(value)
	_, err := s.command(fmt.Sprintf(`SET VARIABLE %s "%s"`, name, value))
	return err
}

// get evaluates a dial plan expression such as ${CALLERID(all)}.
func (s *agiSession) get(expr string) (string, error) {
	res, err := s.command("GET FULL VARIABLE " + expr)
	if err != nil {
		return "", err
	}
	// "1 (value)" when set, "0" when not
	if i := strings.Index(res, "("); i >= 0 && strings.HasSuffix(res, ")") {
		return res[i+1 : len(res)-1], nil
	}
	return "", nil
}

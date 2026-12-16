// thinrdp-mgr — management server for ThinRDP clients.
// Runs as a container on MikroTik (RouterOS 7) or on any Linux host.
//
//   - serves boot packs over HTTP:        GET  /thinrdp/<file>
//   - receives client heartbeats:         POST /api/hb
//   - receives syslog (UDP):              :514
//   - dashboard, logs, remote commands:   /          (basic auth)
//   - config editor with versioned backups: /config  (basic auth)
package main

import (
	"bufio"
	"crypto/subtle"
	"embed"
	"encoding/json"
	"flag"
	"fmt"
	"html/template"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"sync"
	"time"
)

//go:embed templates/*.html
var tplFS embed.FS

var (
	dataDir   = flag.String("data", envOr("DATA", "/data"), "data directory (tftp/, backup/, logs/)")
	listen    = flag.String("listen", envOr("LISTEN", ":80"), "HTTP listen address")
	syslogLn  = flag.String("syslog", envOr("SYSLOG", ":514"), "syslog UDP listen address (empty = off)")
	adminPass = envOr("ADMIN_PASSWORD", "")
	version   = "dev"
)

func envOr(k, d string) string {
	if v := os.Getenv(k); v != "" {
		return v
	}
	return d
}

// ---------- state ----------

type Client struct {
	MAC, IP, Host, Ver, Mem, CPU, Video, Mode, User, Server, Packs, LastRC string
	Up                                                                     int64
	X, RDP                                                                 bool
	LastSeen                                                               time.Time
	PendingCmd                                                             string `json:",omitempty"`
}

func (c *Client) Online() bool { return time.Since(c.LastSeen) < 3*time.Minute }
func (c *Client) UptimeStr() string {
	d := time.Duration(c.Up) * time.Second
	if d > 24*time.Hour {
		return fmt.Sprintf("%dd %dh", int(d.Hours())/24, int(d.Hours())%24)
	}
	return fmt.Sprintf("%dh %dm", int(d.Hours()), int(d.Minutes())%60)
}
func (c *Client) RCText() string { return rcText(c.LastRC) }

type logLine struct {
	T   time.Time
	Msg string
}

type State struct {
	mu      sync.Mutex
	Clients map[string]*Client // by MAC
	logs    map[string][]logLine // by IP
}

var st = &State{Clients: map[string]*Client{}, logs: map[string][]logLine{}}

const maxLogLines = 3000

func (s *State) load() {
	b, err := os.ReadFile(filepath.Join(*dataDir, "state.json"))
	if err == nil {
		json.Unmarshal(b, &s.Clients)
	}
}

func (s *State) save() {
	s.mu.Lock()
	b, _ := json.MarshalIndent(s.Clients, "", " ")
	s.mu.Unlock()
	tmp := filepath.Join(*dataDir, "state.json.tmp")
	if os.WriteFile(tmp, b, 0644) == nil {
		os.Rename(tmp, filepath.Join(*dataDir, "state.json"))
	}
}

func (s *State) addLog(ip, msg string) {
	s.mu.Lock()
	l := append(s.logs[ip], logLine{time.Now(), msg})
	if len(l) > maxLogLines {
		l = l[len(l)-maxLogLines:]
	}
	s.logs[ip] = l
	s.mu.Unlock()
	// persistent per-IP log, rotated at 2 MB
	p := filepath.Join(*dataDir, "logs", ip+".log")
	if fi, err := os.Stat(p); err == nil && fi.Size() > 2<<20 {
		os.Rename(p, p+".1")
	}
	if f, err := os.OpenFile(p, os.O_APPEND|os.O_CREATE|os.O_WRONLY, 0644); err == nil {
		fmt.Fprintf(f, "%s %s\n", time.Now().Format("2006-01-02 15:04:05"), msg)
		f.Close()
	}
}

func rcText(rc string) string {
	switch rc {
	case "", "0", "1", "2", "3", "4", "5", "11", "12":
		return ""
	case "129", "131":
		return "wrong user/password"
	case "132":
		return "account locked"
	case "136", "137":
		return "DNS: server not found"
	case "134", "138", "144":
		return "server unreachable"
	case "130", "140", "143":
		return "NLA/TLS error"
	}
	return "error " + rc
}

// ---------- syslog ----------

var sysRe = regexp.MustCompile(`^<\d+>(.*)$`)

func syslogServer(addr string) {
	pc, err := net.ListenPacket("udp", addr)
	if err != nil {
		log.Printf("syslog disabled: %v", err)
		return
	}
	log.Printf("syslog on %s", addr)
	buf := make([]byte, 8192)
	for {
		n, from, err := pc.ReadFrom(buf)
		if err != nil {
			continue
		}
		ip, _, _ := net.SplitHostPort(from.String())
		msg := strings.TrimSpace(string(buf[:n]))
		if m := sysRe.FindStringSubmatch(msg); m != nil {
			msg = m[1]
		}
		st.addLog(ip, msg)
	}
}

// ---------- HTTP ----------

var tpl = template.Must(template.New("").Funcs(template.FuncMap{
	"since": func(t time.Time) string {
		if t.IsZero() {
			return "never"
		}
		d := time.Since(t).Round(time.Second)
		if d < time.Minute {
			return fmt.Sprintf("%ds ago", int(d.Seconds()))
		}
		if d < time.Hour {
			return fmt.Sprintf("%dm ago", int(d.Minutes()))
		}
		return t.Format("02.01 15:04")
	},
	"ver": func() string { return version },
}).ParseFS(tplFS, "templates/*.html"))

func auth(h http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if adminPass != "" {
			_, p, ok := r.BasicAuth()
			if !ok || subtle.ConstantTimeCompare([]byte(p), []byte(adminPass)) != 1 {
				w.Header().Set("WWW-Authenticate", `Basic realm="ThinRDP"`)
				http.Error(w, "auth required", http.StatusUnauthorized)
				return
			}
		}
		h(w, r)
	}
}

func render(w http.ResponseWriter, name string, data any) {
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	if err := tpl.ExecuteTemplate(w, name, data); err != nil {
		log.Printf("template %s: %v", name, err)
	}
}

func hbHandler(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, "POST only", http.StatusMethodNotAllowed)
		return
	}
	r.ParseForm()
	mac := strings.ToLower(r.FormValue("mac"))
	if mac == "" {
		http.Error(w, "mac required", http.StatusBadRequest)
		return
	}
	var up int64
	fmt.Sscan(r.FormValue("up"), &up)
	st.mu.Lock()
	c := st.Clients[mac]
	if c == nil {
		c = &Client{MAC: mac}
		st.Clients[mac] = c
	}
	c.IP, c.Host, c.Ver = r.FormValue("ip"), r.FormValue("host"), r.FormValue("ver")
	c.Mem, c.CPU, c.Video, c.Mode = r.FormValue("mem"), r.FormValue("cpu"), r.FormValue("video"), r.FormValue("mode")
	c.User, c.Server, c.Packs, c.LastRC = r.FormValue("user"), r.FormValue("server"), r.FormValue("packs"), r.FormValue("lastrc")
	c.X, c.RDP, c.Up = r.FormValue("x") == "1", r.FormValue("rdp") == "1", up
	c.LastSeen = time.Now()
	cmd := c.PendingCmd
	c.PendingCmd = ""
	st.mu.Unlock()
	if cmd != "" {
		fmt.Fprintf(w, "cmd=%s\n", cmd)
		st.addLog(c.IP, "mgr: sent command "+cmd)
	} else {
		fmt.Fprintln(w, "ok")
	}
}

func dashHandler(w http.ResponseWriter, r *http.Request) {
	if r.URL.Path != "/" {
		http.NotFound(w, r)
		return
	}
	st.mu.Lock()
	list := make([]*Client, 0, len(st.Clients))
	for _, c := range st.Clients {
		cc := *c
		list = append(list, &cc)
	}
	st.mu.Unlock()
	sort.Slice(list, func(i, j int) bool {
		if list[i].Online() != list[j].Online() {
			return list[i].Online()
		}
		return list[i].Host < list[j].Host
	})
	online := 0
	for _, c := range list {
		if c.Online() {
			online++
		}
	}
	render(w, "dash.html", map[string]any{"Clients": list, "Online": online, "Total": len(list)})
}

func cmdHandler(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, "POST only", http.StatusMethodNotAllowed)
		return
	}
	mac, cmd := strings.ToLower(r.FormValue("mac")), r.FormValue("cmd")
	switch cmd {
	case "reboot", "poweroff", "restart-x":
	case "forget":
		st.mu.Lock()
		delete(st.Clients, mac)
		st.mu.Unlock()
		go st.save()
		http.Redirect(w, r, "/", http.StatusSeeOther)
		return
	default:
		http.Error(w, "bad cmd", http.StatusBadRequest)
		return
	}
	st.mu.Lock()
	if c := st.Clients[mac]; c != nil {
		c.PendingCmd = cmd
	}
	st.mu.Unlock()
	http.Redirect(w, r, "/", http.StatusSeeOther)
}

func logsHandler(w http.ResponseWriter, r *http.Request) {
	ip := r.URL.Query().Get("ip")
	st.mu.Lock()
	lines := append([]logLine(nil), st.logs[ip]...)
	ips := make([]string, 0, len(st.logs))
	for k := range st.logs {
		ips = append(ips, k)
	}
	st.mu.Unlock()
	sort.Strings(ips)
	if len(lines) == 0 && ip != "" {
		// fall back to the persisted file after a restart
		if f, err := os.Open(filepath.Join(*dataDir, "logs", filepath.Base(ip)+".log")); err == nil {
			sc := bufio.NewScanner(f)
			for sc.Scan() {
				lines = append(lines, logLine{Msg: sc.Text()})
			}
			f.Close()
			if len(lines) > maxLogLines {
				lines = lines[len(lines)-maxLogLines:]
			}
		}
	}
	if r.URL.Query().Get("raw") == "1" {
		w.Header().Set("Content-Type", "text/plain; charset=utf-8")
		for _, l := range lines {
			fmt.Fprintln(w, l.Msg)
		}
		return
	}
	render(w, "logs.html", map[string]any{"IP": ip, "IPs": ips, "Lines": lines})
}

// ---------- config editor with backups ----------

var confName = regexp.MustCompile(`^(thinrdp\.conf|hosts/[0-9a-f]{2}(-[0-9a-f]{2}){5}\.conf)$`)

// Layout of the data dir (shared with the router, see thinrdp-install.rsc):
//   site/thinrdp/thinrdp.conf, site/thinrdp/hosts/*.conf   — site configs (edited here)
//   rel/v<ver>/tftp/...                                    — immutable releases
//   current.txt                                            — active release, e.g. "v0.1.0"
func confPath(name string) string { return filepath.Join(*dataDir, "site", "thinrdp", name) }
func currentRelease() string {
	b, err := os.ReadFile(filepath.Join(*dataDir, "current.txt"))
	if err != nil {
		return envOr("RELEASE", "")
	}
	return strings.TrimSpace(string(b))
}
func backupDir() string           { return filepath.Join(*dataDir, "backup") }
func backupPrefix(name string) string {
	return strings.ReplaceAll(name, "/", "_") + "."
}

type backup struct{ File, Time string }

func listBackups(name string) []backup {
	var out []backup
	ents, _ := os.ReadDir(backupDir())
	pre := backupPrefix(name)
	for _, e := range ents {
		if strings.HasPrefix(e.Name(), pre) {
			ts := strings.TrimPrefix(e.Name(), pre)
			t, err := time.Parse("20060102-150405.000000", ts)
			disp := ts
			if err == nil {
				disp = t.Format("02.01.2006 15:04:05")
			}
			out = append(out, backup{e.Name(), disp})
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].File > out[j].File })
	return out
}

// writeConf backs up the current version, then atomically writes the new one.
func writeConf(name, content string) error {
	p := confPath(name)
	os.MkdirAll(filepath.Dir(p), 0755)
	os.MkdirAll(backupDir(), 0755)
	if old, err := os.ReadFile(p); err == nil {
		if string(old) == content {
			return nil
		}
		bp := filepath.Join(backupDir(), backupPrefix(name)+time.Now().Format("20060102-150405.000000"))
		if err := os.WriteFile(bp, old, 0644); err != nil {
			return fmt.Errorf("backup failed, not saving: %w", err)
		}
	}
	// keep the newest 50 backups per file
	if bs := listBackups(name); len(bs) > 50 {
		for _, b := range bs[50:] {
			os.Remove(filepath.Join(backupDir(), b.File))
		}
	}
	tmp := p + ".tmp"
	if err := os.WriteFile(tmp, []byte(content), 0644); err != nil {
		return err
	}
	return os.Rename(tmp, p)
}

func configHandler(w http.ResponseWriter, r *http.Request) {
	name := r.FormValue("f")
	if name == "" {
		name = "thinrdp.conf"
	}
	if nm := r.FormValue("newmac"); nm != "" {
		nm = strings.ToLower(strings.NewReplacer(":", "-", ".", "-").Replace(strings.TrimSpace(nm)))
		name = "hosts/" + nm + ".conf"
	}
	if !confName.MatchString(name) {
		http.Error(w, "bad file name (expected thinrdp.conf or hosts/aa-bb-cc-dd-ee-ff.conf)", http.StatusBadRequest)
		return
	}
	msg := ""
	if r.Method == http.MethodPost {
		switch r.FormValue("action") {
		case "save":
			c := strings.ReplaceAll(r.FormValue("content"), "\r\n", "\n")
			if err := writeConf(name, c); err != nil {
				msg = "Error: " + err.Error()
			} else {
				msg = "Saved. The previous version is in Backups. Clients pick it up on their next boot."
			}
		case "restore":
			b := filepath.Base(r.FormValue("backup"))
			if !strings.HasPrefix(b, backupPrefix(name)) {
				http.Error(w, "bad backup", http.StatusBadRequest)
				return
			}
			old, err := os.ReadFile(filepath.Join(backupDir(), b))
			if err == nil {
				err = writeConf(name, string(old))
			}
			if err != nil {
				msg = "Error: " + err.Error()
			} else {
				msg = "Restored from " + b + " (the version it replaced was backed up too)."
			}
		}
	}
	var view string
	if b := r.URL.Query().Get("view"); b != "" {
		if strings.HasPrefix(filepath.Base(b), backupPrefix(name)) {
			c, _ := os.ReadFile(filepath.Join(backupDir(), filepath.Base(b)))
			view = string(c)
		}
	}
	content, _ := os.ReadFile(confPath(name))
	var hosts []string
	ents, _ := os.ReadDir(filepath.Join(*dataDir, "site", "thinrdp", "hosts"))
	for _, e := range ents {
		if confName.MatchString("hosts/" + e.Name()) {
			hosts = append(hosts, "hosts/"+e.Name())
		}
	}
	render(w, "config.html", map[string]any{
		"Name": name, "Content": string(content), "Msg": msg, "Hosts": hosts,
		"Backups": listBackups(name), "View": view, "ViewName": r.URL.Query().Get("view"),
	})
}

// ---------- static boot files ----------

func filesHandler() http.Handler {
	return http.StripPrefix("/thinrdp/", http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		p := r.URL.Path
		if strings.Contains(p, "..") || p == "" || strings.HasSuffix(p, "/") {
			http.NotFound(w, r)
			return
		}
		if confName.MatchString(p) {
			http.ServeFile(w, r, confPath(p))
			return
		}
		rel := currentRelease()
		if rel == "" || strings.ContainsAny(rel, "/\\") {
			http.Error(w, "no active release (current.txt)", http.StatusServiceUnavailable)
			return
		}
		http.ServeFile(w, r, filepath.Join(*dataDir, "rel", rel, "tftp", "thinrdp", filepath.FromSlash(p)))
	}))
}

func main() {
	flag.Parse()
	for _, d := range []string{"site/thinrdp/hosts", "backup", "logs"} {
		os.MkdirAll(filepath.Join(*dataDir, d), 0755)
	}
	st.load()
	go func() {
		for range time.Tick(30 * time.Second) {
			st.save()
		}
	}()
	if *syslogLn != "" {
		go syslogServer(*syslogLn)
	}
	mux := http.NewServeMux()
	mux.Handle("/thinrdp/", filesHandler())
	mux.HandleFunc("/api/hb", hbHandler)
	mux.HandleFunc("/api/health", func(w http.ResponseWriter, r *http.Request) { io.WriteString(w, "ok\n") })
	mux.HandleFunc("/api/cmd", auth(cmdHandler))
	mux.HandleFunc("/logs", auth(logsHandler))
	mux.HandleFunc("/config", auth(configHandler))
	mux.HandleFunc("/", auth(dashHandler))
	if adminPass == "" {
		log.Printf("WARNING: ADMIN_PASSWORD not set, dashboard is open")
	}
	log.Printf("thinrdp-mgr %s: http %s, data %s, release %q", version, *listen, *dataDir, currentRelease())
	log.Fatal(http.ListenAndServe(*listen, mux))
}

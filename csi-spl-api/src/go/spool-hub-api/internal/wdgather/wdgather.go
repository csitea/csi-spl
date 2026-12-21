// Package wdgather is the read-only half of the box watchdog's per-agent
// context (spl_wd_gather_files in csi-spl-orc/src/bash/run/spl-watchdog.func.sh,
// the files of features/watchdog/situations/lib.inc.sh), done for every
// agent of a tick in one process: `spool watchdog gather` (SPL-8806, the Go
// port slice 1 of spec 206). Measured on the wd-fork-budget sandbox (8
// agents, n=1 tick): spl_wd_gather forked 543 times a tick, the hottest
// path. One exec of this binary costs about 25 ms of CPU (its package
// inits), so it runs once a tick, never once an agent.
//
// It reads files only (the tick's ps / panes / clients dumps, the spool
// root, the proc root) and writes each agent's context files into
// <ctx root>/<id>/, the instance's own scratch (spec 102 10.4.1). What needs
// tmux, another user or a per-agent state file stays in bash, under the
// agent's judge lock (spl_wd_gather_live). Two answers it cannot give are
// left to bash in hidden files: .rundir_check (a registry dir this user
// cannot see: asked as the agent user) and .started (a session start that is
// not RFC 3339: parsed by date -d). <ctx>/.go holds the tick's epoch: the
// bash loop then skips its own copy of these reads.
package wdgather

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"time"
	"unicode"
)

// Protocol is what `spool watchdog probe` prints: the bash loop uses this
// binary only when it reads exactly this line (an older spool lacks the verb).
const Protocol = "wd-gather 1"

// Opts names the tick's inputs.
type Opts struct {
	Tick      string         // the tick dir: agents, ps, panes, clients
	CtxRoot   string         // the instance's ctx dir: <CtxRoot>/<id>/
	SpoolRoot string         // the spool root
	ProcRoot  string         // /proc, or the tests' fake one
	Now       int64          // the tick's epoch
	GateRE    *regexp.Regexp // spl_wd_gate_re
}

// agent is one line of <tick>/agents: id, pid, pane ("" for "-").
type agent struct{ id, pid, pane string }

// tickData is the tick's dumps, parsed once.
type tickData struct {
	ps      [][]string        // ps lines split on blanks, in order
	ppid    map[string]string // pid -> ppid
	panes   [][]string        // panes lines split on tabs
	paneOf  map[string]string // pane pid -> pane (the last line wins)
	clients [][]string
	seats   [][]string
	reg     [][]string // registry.tsv split on tabs
}

// Run writes every agent's context dir; the first error stops it.
func Run(o Opts) error {
	ags, err := readAgents(filepath.Join(o.Tick, "agents"))
	if err != nil {
		return err
	}
	td := loadTick(o)
	for _, a := range ags {
		if err := gatherOne(o, td, a); err != nil {
			return fmt.Errorf("%s: %w", a.id, err)
		}
	}
	return nil
}

// idRE is spl_wd_agents' own filter: an id names files.
var idRE = regexp.MustCompile(`^[A-Za-z][A-Za-z0-9-]*$`)

func readAgents(path string) ([]agent, error) {
	raw, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	var out []agent
	for _, l := range lines(string(raw)) {
		f := strings.Split(l, "\t")
		if len(f) < 3 || !idRE.MatchString(f[0]) {
			continue
		}
		out = append(out, agent{f[0], dash(f[1]), dash(f[2])})
	}
	return out, nil
}

func dash(s string) string {
	if s == "-" {
		return ""
	}
	return s
}

func loadTick(o Opts) *tickData {
	td := &tickData{ppid: map[string]string{}, paneOf: map[string]string{}}
	for _, l := range readLines(filepath.Join(o.Tick, "ps")) {
		f := strings.Fields(l)
		td.ps = append(td.ps, f)
		if len(f) > 0 {
			td.ppid[f[0]] = field(f, 1)
		}
	}
	for _, l := range readLines(filepath.Join(o.Tick, "panes")) {
		f := strings.Split(l, "\t")
		td.panes = append(td.panes, f)
		td.paneOf[field(f, 1)] = f[0]
	}
	for _, l := range readLines(filepath.Join(o.Tick, "clients")) {
		td.clients = append(td.clients, strings.Fields(l))
	}
	for _, l := range readLines(filepath.Join(o.SpoolRoot, "peer", "seats")) {
		td.seats = append(td.seats, strings.Fields(l))
	}
	for _, l := range readLines(filepath.Join(o.SpoolRoot, "registry.tsv")) {
		td.reg = append(td.reg, strings.Split(l, "\t"))
	}
	return td
}

// field is f[i], or "" past its end (awk's $n).
func field(f []string, i int) string {
	if i < len(f) {
		return f[i]
	}
	return ""
}

// lines splits text as awk and read do: a last line with no newline counts.
func lines(s string) []string {
	if s == "" {
		return nil
	}
	return strings.Split(strings.TrimSuffix(s, "\n"), "\n")
}

func readLines(path string) []string {
	raw, err := os.ReadFile(path)
	if err != nil {
		return nil
	}
	return lines(string(raw))
}

// gatherOne is spl_wd_gather_files for one agent, in its order.
func gatherOne(o Opts, td *tickData, a agent) error {
	ctx := filepath.Join(o.CtxRoot, a.id)
	if err := os.RemoveAll(ctx); err != nil {
		return err
	}
	if err := os.MkdirAll(ctx, 0o755); err != nil {
		return err
	}
	w := &writer{dir: ctx}
	w.put("now", fmt.Sprintf("%d\n", o.Now))
	agentFiles(o, td, a, w)
	if a.pid != "" {
		procFiles(o, td, a, w)
	}
	if a.pane != "" {
		paneFiles(o, td, a, w)
	}
	w.put(".go", fmt.Sprintf("%d\n", o.Now))
	return w.err
}

// writer keeps the first write error.
type writer struct {
	dir string
	err error
}

func (w *writer) put(name, data string) {
	if w.err == nil {
		w.err = os.WriteFile(filepath.Join(w.dir, name), []byte(data), 0o644)
	}
}

// copyIn is `cp SRC ctx/NAME 2>/dev/null || true`: nothing when SRC is unreadable.
func (w *writer) copyIn(src, name string) {
	if raw, err := os.ReadFile(src); err == nil {
		w.put(name, string(raw))
	}
}

// agentFiles: heartbeat (+ hblog), input_log, held, seat, inbox, the
// registry's rundir, the lifetime files and registry_open.
func agentFiles(o Opts, td *tickData, a agent, w *writer) {
	d := filepath.Join(o.SpoolRoot, a.id)
	if a.pid != "" && heartbeatOwn(filepath.Join(d, "heartbeat.json"), a.id, a.pid) {
		w.copyIn(filepath.Join(d, "heartbeat.json"), "heartbeat")
		w.put("hblog", tail(filepath.Join(d, "heartbeat.log"), 200))
	}
	w.put("input_log", tail(filepath.Join(d, "lifetime", "input.log"), 50))
	w.copyIn(filepath.Join(o.SpoolRoot, "peer", a.id, "held"), "held")
	for _, f := range td.seats {
		if field(f, 0) == a.id {
			w.put("seat", a.id+"\n")
			break
		}
	}
	w.put("inbox", Inbox(filepath.Join(d, "inbox")))
	rundir, open := td.registry(a.id)
	if strings.HasPrefix(rundir, "/") {
		if st, err := os.Stat(rundir); err != nil || !st.IsDir() {
			w.put(".rundir_check", rundir+"\n")
		}
	}
	lifetime(filepath.Join(d, "lifetime"), w)
	w.put("registry_open", open)
}

// registry: the last registry.tsv row of ID gives its workdir ($4) and
// registry_open's line, its pane ($3, "-" when empty); "" with no row.
func (td *tickData) registry(id string) (string, string) {
	rundir, open := "", ""
	for _, f := range td.reg {
		if field(f, 0) == id {
			rundir, open = field(f, 3), field(f, 2)
			if open == "" {
				open = "-"
			}
			open += "\n"
		}
	}
	return rundir, open
}

// heartbeatOwn: heartbeat.json is THIS process's (.id = ID, .pid = PID), the
// jq -e of SPL-4015.
func heartbeatOwn(path, id, pid string) bool {
	raw, err := os.ReadFile(path)
	if err != nil {
		return false
	}
	var hb map[string]json.RawMessage
	if json.Unmarshal(raw, &hb) != nil {
		return false
	}
	var hid string
	if json.Unmarshal(hb["id"], &hid) != nil || hid != id {
		return false
	}
	return jqToString(hb["pid"]) == pid
}

// jqToString is jq's tostring: a string as itself, anything else as its JSON.
func jqToString(v json.RawMessage) string {
	var s string
	if json.Unmarshal(v, &s) == nil {
		return s
	}
	return strings.TrimSpace(string(v))
}

// lifetime: done and rebirth (mtime), session_start (session.json's
// `started`, else its mtime).
func lifetime(lt string, w *writer) {
	for _, f := range []string{"done", "rebirth"} {
		if m, ok := regularMtime(filepath.Join(lt, f)); ok {
			w.put(f, fmt.Sprintf("%d\n", m))
		}
	}
	sj := filepath.Join(lt, "session.json")
	m, ok := regularMtime(sj)
	if !ok {
		return
	}
	started := sessionStarted(sj)
	if t, err := time.Parse(time.RFC3339Nano, started); err == nil {
		w.put("session_start", fmt.Sprintf("%d\n", t.Unix()))
		return
	}
	w.put("session_start", fmt.Sprintf("%d\n", m))
	if started != "" {
		w.put(".started", started+"\n")
	}
}

// regularMtime is `[[ -f P ]] && stat -c %Y P`: -f follows a link, stat
// does not.
func regularMtime(p string) (int64, bool) {
	st, err := os.Stat(p)
	if err != nil || !st.Mode().IsRegular() {
		return 0, false
	}
	if lst, err := os.Lstat(p); err == nil {
		st = lst
	}
	return st.ModTime().Unix(), true
}

// sessionStarted is `jq -r '.started // empty'`: "" when absent, null or false.
func sessionStarted(path string) string {
	raw, err := os.ReadFile(path)
	if err != nil {
		return ""
	}
	var m map[string]json.RawMessage
	if json.Unmarshal(raw, &m) != nil {
		return ""
	}
	v, ok := m["started"]
	if !ok || string(v) == "null" || string(v) == "false" {
		return ""
	}
	return jqToString(v)
}

// procFiles: proc_age, proc_comm, proc_pane, gate.
func procFiles(o Opts, td *tickData, a agent, w *writer) {
	var age, comm strings.Builder
	for _, f := range td.ps {
		if field(f, 0) == a.pid {
			age.WriteString(field(f, 2) + "\n")
			comm.WriteString(field(f, 3) + "\n")
		}
	}
	w.put("proc_age", age.String())
	w.put("proc_comm", comm.String())
	pp := ""
	if p := td.paneOfPid(a.pid); p != "" {
		pp = p + "\n"
	}
	w.put("proc_pane", pp)
	w.put("gate", td.gate(o, a.pid))
}

// paneOfPid is spl_wd_pid_pane: the pane whose pane pid is PID or one of
// its ancestors (64 steps at most).
func (td *tickData) paneOfPid(pid string) string {
	p := pid
	for k := 0; k < 64 && num(p) > 1; k++ {
		if pane, ok := td.paneOf[p]; ok {
			return pane
		}
		p = td.ppid[p]
	}
	return ""
}

func num(s string) int64 {
	n, _ := strconv.ParseInt(strings.TrimSpace(s), 10, 64)
	return n
}

// gate is spl_wd_gate_run: "<pid> <command line>" of the first process under
// PID whose command line matches the gate regex, in the ps dump's order.
func (td *tickData) gate(o Opts, root string) string {
	if o.GateRE == nil {
		return ""
	}
	for _, f := range td.ps {
		p := field(f, 0)
		if !td.under(p, root) {
			continue
		}
		raw, err := os.ReadFile(filepath.Join(o.ProcRoot, p, "cmdline"))
		if err != nil {
			continue
		}
		cl := strings.Join(strings.Split(strings.TrimSuffix(string(raw), "\x00"), "\x00"), " ")
		cl = strings.NewReplacer("\n", " ", "\r", " ").Replace(cl)
		if o.GateRE.MatchString(cl) {
			return p + " " + cut(cl, 160) + "\n"
		}
	}
	return ""
}

// under: ROOT is a strict ancestor of P (the walk starts at P's parent).
func (td *tickData) under(p, root string) bool {
	q := td.ppid[p]
	for k := 0; k < 64 && num(q) > 1; k++ {
		if q == root {
			return true
		}
		q = td.ppid[q]
	}
	return false
}

// cut is ${s:0:n}: n characters.
func cut(s string, n int) string {
	r := []rune(s)
	if len(r) > n {
		return string(r[:n])
	}
	return s
}

// paneFiles: fg, tree, client_age, last_poke.
func paneFiles(o Opts, td *tickData, a agent, w *writer) {
	var fg strings.Builder
	var ppid, sess, win string
	first := true
	for _, f := range td.panes {
		if f[0] != a.pane {
			continue
		}
		fg.WriteString(field(f, 4) + "\n")
		if first {
			ppid, sess, win, first = field(f, 1), field(f, 2), field(f, 5), false
		}
	}
	w.put("fg", fg.String())
	if ppid != "" {
		w.put("tree", td.tree(ppid))
	}
	if sess == "" {
		sess = "none"
	}
	if act := td.clientActivity(sess, win); act > 0 {
		w.put("client_age", fmt.Sprintf("%d\n", o.Now-act))
	}
	w.copyIn(filepath.Join(o.SpoolRoot, ".poke-lock", "pane-"+pokeName(a.pane)+".last"), "last_poke")
}

// tree is spl_wd_tree: the sorted, unique comm of every process at or under ROOT.
func (td *tickData) tree(root string) string {
	seen := map[string]bool{}
	for _, f := range td.ps {
		q := field(f, 0)
		for k := 0; k < 64 && num(q) > 1; k++ {
			if q == root {
				seen[field(f, 3)] = true
				break
			}
			q = td.ppid[q]
		}
	}
	out := make([]string, 0, len(seen))
	for c := range seen {
		out = append(out, c+"\n")
	}
	sort.Strings(out)
	return strings.Join(out, "")
}

// clientActivity: the newest activity of a client showing this window (or,
// for a line or a pane with no window id, this session).
func (td *tickData) clientActivity(sess, win string) int64 {
	var m int64
	for _, f := range td.clients {
		if field(f, 0) != sess || (win != "" && field(f, 2) != "" && field(f, 2) != win) {
			continue
		}
		if v := num(field(f, 1)); v > m {
			m = v
		}
	}
	return m
}

var pokeRE = regexp.MustCompile(`[^A-Za-z0-9._-]`)

func pokeName(pane string) string { return pokeRE.ReplaceAllString(pane, "_") }

// Inbox is spl_wd_inbox: "<mtime epoch> <file> <kind> <from>" per *.json
// file of DIR, in directory order as find lists them; kind and from "-"
// when unreadable.
func Inbox(dir string) string {
	d, err := os.Open(dir)
	if err != nil {
		return ""
	}
	es, err := d.ReadDir(-1)
	d.Close()
	if err != nil {
		return ""
	}
	var b strings.Builder
	for _, e := range es {
		if !e.Type().IsRegular() || !strings.HasSuffix(e.Name(), ".json") {
			continue
		}
		st, err := e.Info()
		if err != nil {
			continue
		}
		kind, from := inboxFields(filepath.Join(dir, e.Name()))
		fmt.Fprintf(&b, "%d %s %s %s\n", st.ModTime().Unix(), e.Name(), kind, from)
	}
	return b.String()
}

// inboxFields: [.kind, .from] with null/false/"" as "-", whitespace dropped.
func inboxFields(path string) (string, string) {
	raw, err := os.ReadFile(path)
	if err != nil {
		return "-", "-"
	}
	var m map[string]json.RawMessage
	if json.Unmarshal(raw, &m) != nil {
		return "-", "-"
	}
	return inboxField(m["kind"]), inboxField(m["from"])
}

func inboxField(v json.RawMessage) string {
	if len(v) == 0 || string(v) == "null" || string(v) == "false" {
		return "-"
	}
	s := strings.Map(func(r rune) rune {
		if unicode.IsSpace(r) {
			return -1
		}
		return r
	}, jqToString(v))
	if s == "" {
		return "-"
	}
	return s
}

// tail is `tail -n N FILE`: "" when unreadable. Read backwards in chunks,
// so a long log costs its last lines only.
func tail(path string, n int) string {
	f, err := os.Open(path)
	if err != nil {
		return ""
	}
	defer f.Close()
	st, err := f.Stat()
	if err != nil {
		return ""
	}
	if !st.Mode().IsRegular() {
		raw, err := io.ReadAll(f)
		if err != nil {
			return ""
		}
		return lastLines(string(raw), n)
	}
	var buf []byte
	for off := st.Size(); off > 0; {
		step := min(int64(64<<10), off)
		off -= step
		chunk := make([]byte, step)
		if _, err := f.ReadAt(chunk, off); err != nil && !errors.Is(err, io.EOF) {
			return ""
		}
		buf = append(chunk, buf...)
		if len(lines(string(buf))) > n {
			break
		}
	}
	return lastLines(string(buf), n)
}

// lastLines keeps the last N lines of S, its final newline as it was.
func lastLines(s string, n int) string {
	ls := lines(s)
	if len(ls) <= n {
		return s
	}
	out := strings.Join(ls[len(ls)-n:], "\n")
	if strings.HasSuffix(s, "\n") {
		out += "\n"
	}
	return out
}

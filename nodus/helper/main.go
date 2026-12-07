// nodus-noctalia is the Linux Secret Service-backed transport for the Noctalia plugin.
// No credential, pairing secret or note text is ever accepted as a command argument.
package main

import (
	"bytes"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"syscall"
	"time"
	"unsafe"
)

type profile struct {
	Origin   string `json:"origin"`
	TokenID  string `json:"tokenId"`
	DeviceID string `json:"deviceId"`
	Realm    string `json:"realmId"`
}
type pendingPair struct {
	Code      string `json:"code"`
	DeviceID  string `json:"deviceId"`
	RequestID string `json:"requestId"`
	Secret    string `json:"credentialSecret"`
}
type cache struct {
	Realm     string                     `json:"realmId"`
	Cursor    string                     `json:"cursor"`
	Until     string                     `json:"until"`
	Resources map[string]json.RawMessage `json:"resources"`
}
type mutation struct {
	State            string `json:"state"`
	Realm            string `json:"realmId"`
	TokenID          string `json:"tokenId"`
	DeviceID         string `json:"deviceId"`
	RequestID        string `json:"requestId"`
	Method           string `json:"method"`
	Path             string `json:"path"`
	Body             []byte `json:"body"`
	Draft            string `json:"draft"`
	ConflictID       string `json:"conflictId,omitempty"`
	ConflictRevision string `json:"conflictRevision,omitempty"`
}
type initialItem struct {
	ID   string `json:"id"`
	Text string `json:"text"`
}
type checklistItem struct {
	ID       string `json:"id"`
	Text     string `json:"text"`
	Checked  bool   `json:"checked"`
	Position int    `json:"position"`
	Revision string `json:"revision"`
	Deleted  bool   `json:"deleted"`
}
type attachment struct {
	ID      string `json:"id"`
	Deleted bool   `json:"deleted"`
}
type note struct {
	ID          string          `json:"id"`
	Kind        string          `json:"kind"`
	Title       string          `json:"title"`
	Text        string          `json:"text"`
	State       string          `json:"state"`
	Revision    string          `json:"revision"`
	Archived    bool            `json:"archived"`
	Pinned      bool            `json:"pinned"`
	Updated     string          `json:"updated"`
	Items       []checklistItem `json:"items"`
	Attachments []attachment    `json:"attachments,omitempty"`
}
type envelope struct {
	OK      bool      `json:"ok"`
	State   string    `json:"state,omitempty"`
	Message string    `json:"message,omitempty"`
	Path    string    `json:"path,omitempty"`
	Notes   []summary `json:"notes,omitempty"`
	Counts  *counts   `json:"counts,omitempty"`
	More    bool      `json:"more,omitempty"`
	Next    bool      `json:"next,omitempty"`
	Note    *note     `json:"note,omitempty"`
	NoteID  string    `json:"noteId,omitempty"`
	Origin  string    `json:"origin,omitempty"`
}
type counts struct {
	Active  int `json:"active"`
	Archive int `json:"archive"`
	Trash   int `json:"trash"`
}
type summary struct {
	ID          string `json:"id"`
	Title       string `json:"title"`
	Preview     string `json:"preview"`
	Kind        string `json:"kind"`
	State       string `json:"state"`
	Archived    bool   `json:"archived"`
	Pinned      bool   `json:"pinned,omitempty"`
	Updated     string `json:"updated"`
	Checked     int    `json:"checked"`
	Items       int    `json:"items"`
	Attachments int    `json:"attachments,omitempty"`
}
type apiError struct {
	Error      string `json:"error"`
	Code       string `json:"code"`
	ConflictID string `json:"conflictId"`
}

// Only the closed v2 durable receipt proves that Web holds this proposal.
// In particular, do not accept duplicate keys or Go's case-insensitive struct keys.
func durableConflict(body []byte) (id, revision string, ok bool) {
	if !json.Valid(body) {
		return
	}
	d := json.NewDecoder(bytes.NewReader(body))
	if start, _ := d.Token(); start != json.Delim('{') {
		return
	}
	fields := map[string]string{}
	for d.More() {
		key, _ := d.Token()
		switch key {
		case "error", "code", "conflictId", "revision":
		default:
			return
		}
		name := key.(string)
		if _, duplicate := fields[name]; duplicate {
			return
		}
		value, _ := d.Token()
		s, isString := value.(string)
		if !isString {
			return
		}
		fields[name] = s
	}
	id, revision = fields["conflictId"], fields["revision"]
	return id, revision, len(fields) == 4 && fields["code"] == "durable_conflict" && validID(id) && validDecimal(revision)
}

var directory string

func main() {
	flag.StringVar(&directory, "data-dir", "", "private state directory (default: XDG_STATE_HOME/nodus-noctalia)")
	flag.Parse()
	if directory == "" {
		root := os.Getenv("XDG_STATE_HOME")
		if !filepath.IsAbs(root) {
			home, err := os.UserHomeDir()
			if err != nil {
				die("Home directory unavailable")
			}
			root = filepath.Join(home, ".local/state")
		}
		directory = filepath.Join(root, "nodus-noctalia")
	}
	if !filepath.IsAbs(directory) {
		die("State directory must be absolute")
	}
	if err := os.MkdirAll(directory, 0700); err != nil {
		die("Cannot create private state directory")
	}
	st, err := os.Lstat(directory)
	if err != nil || !st.IsDir() || st.Mode().Perm() != 0700 {
		die("State directory must be a private 0700 directory")
	}
	lock, err := os.OpenFile(filepath.Join(directory, "lock"), os.O_CREATE|os.O_RDWR, 0600)
	if err != nil {
		die("Cannot lock state")
	}
	defer lock.Close()
	if err = syscall.Flock(int(lock.Fd()), syscall.LOCK_EX|syscall.LOCK_NB); err != nil {
		if errors.Is(err, syscall.EWOULDBLOCK) {
			result(envelope{OK: false, State: "busy", Message: "Another Nodus operation is running; finish pairing if its terminal is open"})
			os.Exit(1)
		}
		die("Cannot lock state")
	}
	switch flag.Arg(0) {
	case "pair":
		pair(flag.Arg(1))
	case "sync":
		offset, err := strconv.Atoi(flag.Arg(1))
		if err != nil || offset < 0 || offset > 1000000 {
			die("Invalid note page")
		}
		syncNotes(offset)
	case "detail":
		detail(flag.Arg(1), flag.Arg(2) == "fresh")
	case "draft":
		makeDraft()
	case "create":
		create(flag.Arg(1))
	case "edit":
		editNote(flag.Arg(1))
	case "item-add":
		addItem(flag.Arg(1))
	case "item-edit":
		editItem(flag.Arg(1))
	case "item-delete":
		deleteItem(flag.Arg(1), flag.Arg(2), flag.Arg(3))
	case "note-flag":
		noteFlag(flag.Arg(1), flag.Arg(2), flag.Arg(3))
	case "checked":
		setChecked(flag.Arg(1), flag.Arg(2), flag.Arg(3), flag.Arg(4))
	case "retry":
		retry()
	case "clear-conflict":
		clearConflict()
	case "status":
		status()
	default:
		die("Use pair ORIGIN, sync OFFSET, detail ID, draft, create PATH, edit PATH, item-add PATH, item-edit PATH, item-delete NOTE ITEM REVISION, note-flag NOTE REVISION ACTION, checked NOTE ITEM REVISION true|false, retry, clear-conflict or status")
	}
}
func result(v envelope) {
	b, err := json.Marshal(v)
	if err != nil {
		die("Cannot encode response")
	}
	fmt.Println(string(b))
}
func die(message string) { result(envelope{OK: false, State: "error", Message: message}); os.Exit(1) }
func id(prefix string) string {
	b := make([]byte, 18)
	if _, err := rand.Read(b); err != nil {
		die("Random source unavailable")
	}
	return prefix + base64.RawURLEncoding.EncodeToString(b)
}
func validID(s string) bool {
	if len(s) < 1 || len(s) > 128 {
		return false
	}
	for _, c := range s {
		if !((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || c == '-') {
			return false
		}
	}
	return true
}
func compareDecimal(a, b string) int {
	if len(a) < len(b) {
		return -1
	}
	if len(a) > len(b) {
		return 1
	}
	return strings.Compare(a, b)
}
func validDecimal(s string) bool {
	if s == "0" {
		return true
	}
	if s == "" || s[0] < '1' || s[0] > '9' || len(s) > 19 {
		return false
	}
	for _, c := range s {
		if c < '0' || c > '9' {
			return false
		}
	}
	return len(s) < 19 || s <= "9223372036854775807"
}
func origin(raw string) string {
	u, err := url.Parse(raw)
	if err != nil || u.User != nil || u.RawQuery != "" || u.ForceQuery || u.Fragment != "" || (u.Path != "" && u.Path != "/") || u.Opaque != "" || u.Host == "" {
		die("Enter an HTTPS origin without a path, query or credentials")
	}
	if u.Scheme != "https" && !(u.Scheme == "http" && (u.Hostname() == "localhost" || u.Hostname() == "127.0.0.1" || u.Hostname() == "::1")) {
		die("HTTPS is required outside loopback")
	}
	u.Path = ""
	return u.String()
}
func path(name string) string { return filepath.Join(directory, name) }
func read(name string, dst any) error {
	b, err := os.ReadFile(path(name))
	if err != nil {
		return err
	}
	return json.Unmarshal(b, dst)
}

// Atomic replacement includes both the file and its directory in the durability boundary.
func save(name string, value any) error {
	b, err := json.Marshal(value)
	if err != nil {
		return err
	}
	f, err := os.CreateTemp(directory, ".write-")
	if err != nil {
		return err
	}
	defer os.Remove(f.Name())
	if err = f.Chmod(0600); err == nil {
		_, err = f.Write(b)
	}
	if err == nil {
		err = f.Sync()
	}
	closeErr := f.Close()
	if err != nil {
		return err
	}
	if closeErr != nil {
		return closeErr
	}
	if err = os.Rename(f.Name(), path(name)); err != nil {
		return err
	}
	return flushDir()
}
func flushDir() error {
	d, err := os.Open(directory)
	if err != nil {
		return err
	}
	defer d.Close()
	return d.Sync()
}
func remove(name string) error {
	if err := os.Remove(path(name)); err != nil && !os.IsNotExist(err) {
		return err
	}
	return flushDir()
}
func loadProfile() profile {
	var p profile
	if read("profile.json", &p) != nil || p.Origin == "" || !validID(p.TokenID) || !validID(p.DeviceID) || !validID(p.Realm) {
		die("Pair this device from the Nodus plugin first")
	}
	return p
}
func loadCache(p profile) cache {
	var c cache
	err := read("cache.json", &c)
	if os.IsNotExist(err) {
		return cache{Realm: p.Realm, Cursor: "0", Resources: map[string]json.RawMessage{}}
	}
	if err != nil || c.Realm != p.Realm || !validDecimal(c.Cursor) || c.Resources == nil || (c.Until != "" && !validDecimal(c.Until)) {
		die("Local feed state needs manual recovery; no data was discarded")
	}
	return c
}
func secret(action, kind, origin string, input string) (string, error) {
	args := []string{action}
	if action == "store" {
		args = append(args, "--label=Nodus Noctalia "+kind)
	}
	args = append(args, "application", "nodus-noctalia", "kind", kind, "origin", origin)
	cmd := exec.Command("secret-tool", args...)
	if action == "store" {
		cmd.Stdin = strings.NewReader(input)
	}
	out, err := cmd.Output()
	if err != nil {
		if action == "lookup" {
			return "", nil // secret-tool exits nonzero when no matching entry exists.
		}
		return "", errors.New("Secret Service is locked or unavailable")
	}
	return strings.TrimSuffix(string(out), "\n"), nil
}
func getCredential(p profile) string {
	s, err := secret("lookup", "credential", p.Origin, "")
	if err != nil || !strings.HasPrefix(s, p.TokenID+".") {
		die("Credential unavailable; unlock Secret Service or pair this device")
	}
	return s
}
func terminalCode() string {
	f, err := os.OpenFile("/dev/tty", os.O_RDWR, 0)
	if err != nil {
		die("Pair in a terminal with a controlling TTY")
	}
	defer f.Close()
	var old syscall.Termios
	if _, _, errno := syscall.Syscall(syscall.SYS_IOCTL, f.Fd(), uintptr(syscall.TCGETS), uintptr(unsafe.Pointer(&old))); errno != 0 {
		die("Cannot configure pairing code input")
	}
	term := old
	term.Lflag |= syscall.ECHO
	if _, _, errno := syscall.Syscall(syscall.SYS_IOCTL, f.Fd(), uintptr(syscall.TCSETS), uintptr(unsafe.Pointer(&term))); errno != 0 {
		die("Cannot enable terminal echo")
	}
	defer syscall.Syscall(syscall.SYS_IOCTL, f.Fd(), uintptr(syscall.TCSETS), uintptr(unsafe.Pointer(&old)))
	fmt.Fprint(f, "Pairing code: ")
	raw := make([]byte, 0, 32)
	tooLong := false
	one := make([]byte, 1)
	for {
		n, e := f.Read(one)
		if e != nil || n == 0 {
			die("Pairing cancelled")
		}
		if one[0] == '\n' || one[0] == '\r' {
			break
		}
		// Drain the whole line so a long paste cannot become a second attempt.
		if len(raw) < 32 {
			raw = append(raw, one[0])
		} else {
			tooLong = true
		}
	}
	fmt.Fprintln(f)
	if tooLong {
		return ""
	}
	return strings.TrimSpace(string(raw))
}

func normalizePairingCode(raw string) (string, bool) {
	code := strings.ToUpper(strings.TrimSpace(raw))
	if len(code) != 11 || code[5] != '-' {
		return "", false
	}
	for i, c := range code {
		if i != 5 && !strings.ContainsRune("23456789ABCDEFGHJKLMNPQRSTUVWXYZ", c) {
			return "", false
		}
	}
	return code, true
}

var transport = &http.Client{Timeout: 20 * time.Second, Transport: &http.Transport{Proxy: nil}, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}

func request(p profile, credential, method, route string, body []byte) (int, []byte, error) {
	req, err := http.NewRequest(method, p.Origin+route, bytes.NewReader(body))
	if err != nil {
		return 0, nil, err
	}
	if credential != "" {
		req.Header.Set("Authorization", "Bearer "+credential)
	}
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	r, err := transport.Do(req)
	if err != nil {
		return 0, nil, err
	}
	defer r.Body.Close()
	data, err := io.ReadAll(io.LimitReader(r.Body, 16*1024*1024+1))
	if err != nil {
		return 0, nil, err
	}
	if len(data) > 16*1024*1024 {
		return 0, nil, errors.New("Response exceeds safety limit")
	}
	if bytes.Contains(data, []byte(credential)) && credential != "" {
		return 0, nil, errors.New("Server echoed protected credential")
	}
	return r.StatusCode, data, nil
}
func discover(p profile, credential string) (string, error) {
	code, b, err := request(p, credential, "GET", "/api/v2/capabilities", nil)
	if err != nil {
		return "", err
	}
	if code == 503 {
		var api apiError
		if json.Unmarshal(b, &api) == nil && api.Code == "recovery_required" {
			return "", errors.New("recovery_required")
		}
	}
	if code != 200 {
		return "", fmt.Errorf("capabilities HTTP %d", code)
	}
	var v struct {
		ContractVersion string   `json:"contractVersion"`
		RealmID         string   `json:"realmId"`
		Features        []string `json:"features"`
	}
	if json.Unmarshal(b, &v) != nil || v.ContractVersion != "2.0" || !validID(v.RealmID) {
		return "", errors.New("unsupported Nodus contract")
	}
	return v.RealmID, nil
}
func capabilities(p profile, credential string) string {
	realm, err := discover(p, credential)
	if err != nil {
		die("Cannot authenticate Nodus capabilities: " + err.Error())
	}
	return realm
}
func pair(raw string) {
	target := origin(raw)
	var existing profile
	if read("profile.json", &existing) == nil {
		die("Already paired; credential replacement requires explicit recovery")
	}
	// Pending identity is kept in Secret Service before the first network request.
	rawPending, err := secret("lookup", "pending", target, "")
	if err != nil {
		die(err.Error())
	}
	var pair pendingPair
	if rawPending != "" {
		if json.Unmarshal([]byte(rawPending), &pair) != nil || pair.Code == "" {
			die("Protected pending pairing needs manual recovery")
		}
		fmt.Fprintln(os.Stderr, "Retrying the original pairing redemption")
	}
	p := profile{Origin: target}
	var receipt []byte
	for {
		if pair.Code == "" {
			code, valid := normalizePairingCode(terminalCode())
			if !valid {
				fmt.Fprintln(os.Stderr, "Incorrect code. Try again.")
				continue
			}
			b := make([]byte, 32)
			if _, err = rand.Read(b); err != nil {
				die("Random source unavailable")
			}
			pair = pendingPair{Code: code, DeviceID: id("dev_"), RequestID: id("req_"), Secret: base64.RawURLEncoding.EncodeToString(b)}
			enc, _ := json.Marshal(pair)
			if _, err = secret("store", "pending", target, string(enc)); err != nil {
				die(err.Error())
			}
		}
		body, _ := json.Marshal(pair)
		status, b, err := request(p, "", "POST", "/auth/pairings/redeem", body)
		if err != nil {
			die("Pairing outcome unknown; use Pair device again with the same server to retry")
		}
		var failure apiError
		if status == http.StatusBadRequest || (status == http.StatusUnauthorized &&
			json.Unmarshal(b, &failure) == nil && failure.Code == "invalid_pairing") {
			// These responses prove rejection. Unknown outcomes must keep the exact tuple.
			if _, err = secret("clear", "pending", target, ""); err != nil {
				die("Incorrect code; unlock Secret Service before trying again")
			}
			pair = pendingPair{}
			fmt.Fprintln(os.Stderr, "Incorrect code. Try again.")
			continue
		}
		if status != http.StatusOK {
			die("Pairing was rejected or temporarily unavailable (HTTP " + fmt.Sprint(status) + "); pending evidence retained")
		}
		receipt = b
		break
	}
	var redeemed struct {
		Credential string `json:"credential"`
		TokenID    string `json:"tokenId"`
	}
	if json.Unmarshal(receipt, &redeemed) != nil || !validID(redeemed.TokenID) || redeemed.Credential != redeemed.TokenID+"."+pair.Secret {
		die("Unexpected pairing receipt; pending evidence retained")
	}
	if _, err = secret("store", "credential", target, redeemed.Credential); err != nil {
		die(err.Error())
	}
	p.TokenID = redeemed.TokenID
	p.DeviceID = pair.DeviceID
	p.Realm = capabilities(p, redeemed.Credential)
	if err = save("profile.json", p); err != nil {
		die("Could not persist pairing profile; pending evidence retained")
	}
	if _, err = secret("clear", "pending", target, ""); err != nil {
		die("Paired; could not clear protected pending evidence")
	}
	result(envelope{OK: true, State: "paired", Origin: target})
}
func validMutationPath(method, route string) bool {
	const prefix = "/api/v2/notes/"
	if !strings.HasPrefix(route, prefix) {
		return false
	}
	parts := strings.Split(strings.TrimPrefix(route, prefix), "/")
	if len(parts) == 1 && validID(parts[0]) {
		return method == "PUT" || method == "PATCH"
	}
	if len(parts) == 2 && validID(parts[0]) {
		return method == "POST" && (parts[1] == "trash" || parts[1] == "restore" || parts[1] == "items")
	}
	if len(parts) == 3 && validID(parts[0]) && parts[1] == "items" && validID(parts[2]) {
		return method == "PATCH" || method == "DELETE"
	}
	return method == "PATCH" && len(parts) == 4 && validID(parts[0]) && parts[1] == "items" && validID(parts[2]) && parts[3] == "checked"
}
func mutationNoteID(route string) string {
	return strings.SplitN(strings.TrimPrefix(route, "/api/v2/notes/"), "/", 2)[0]
}
func journal() (mutation, bool) {
	var m mutation
	err := read("mutation.json", &m)
	if os.IsNotExist(err) {
		return m, false
	}
	if err != nil || !validID(m.RequestID) || len(m.Body) == 0 || !validMutationPath(m.Method, m.Path) {
		die("Mutation journal needs manual recovery")
	}
	// Older helpers recorded every 409 as conflict, even without a durable receipt.
	if m.State == "sending" || (m.State == "conflict" && (!validID(m.ConflictID) || !validDecimal(m.ConflictRevision))) {
		m.State = "unknown"
		if save("mutation.json", m) != nil {
			die("Cannot preserve unknown write")
		}
	}
	return m, true
}
func noteSummaries(c cache, offset int) ([]summary, bool, counts) {
	notes := []note{}
	counts := counts{}
	for key, raw := range c.Resources {
		if !strings.HasPrefix(key, "note:") {
			continue
		}
		var n note
		if json.Unmarshal(raw, &n) == nil && n.State != "purged" {
			notes = append(notes, n)
			if n.State == "trash" {
				counts.Trash++
			} else if n.Archived {
				counts.Archive++
			} else {
				counts.Active++
			}
		}
	}
	sort.Slice(notes, func(i, j int) bool {
		pi := notes[i].State == "live" && !notes[i].Archived && notes[i].Pinned
		pj := notes[j].State == "live" && !notes[j].Archived && notes[j].Pinned
		if pi != pj {
			return pi
		}
		return notes[i].Updated > notes[j].Updated
	})
	if offset > len(notes) {
		offset = len(notes)
	}
	notes = notes[offset:]
	next := len(notes) > 40
	if next {
		notes = notes[:40]
	}
	out := make([]summary, 0, len(notes))
	for _, n := range notes {
		preview := n.Text
		if n.Kind == "checklist" {
			preview = ""
			var firstOpen, firstCompleted *checklistItem
			for index := range n.Items {
				item := &n.Items[index]
				if item.Deleted {
					continue
				}
				if item.Checked {
					if firstCompleted == nil || item.Position < firstCompleted.Position {
						firstCompleted = item
					}
				} else if firstOpen == nil || item.Position < firstOpen.Position {
					firstOpen = item
				}
			}
			if firstOpen != nil {
				preview = firstOpen.Text
			} else if firstCompleted != nil {
				preview = firstCompleted.Text
			}
		}
		r := []rune(strings.ReplaceAll(preview, "\n", " "))
		if len(r) > 110 {
			preview = string(r[:110]) + "…"
		} else {
			preview = string(r)
		}
		itemCount, checked := 0, 0
		for _, item := range n.Items {
			if !item.Deleted {
				itemCount++
				if item.Checked {
					checked++
				}
			}
		}
		attCount := 0
		for _, att := range n.Attachments {
			if !att.Deleted {
				attCount++
			}
		}
		out = append(out, summary{ID: n.ID, Title: n.Title, Preview: preview, Kind: n.Kind, State: n.State, Archived: n.Archived, Pinned: n.Pinned, Updated: n.Updated, Checked: checked, Items: itemCount, Attachments: attCount})
	}
	return out, next, counts
}
func syncNotes(offset int) {
	p := loadProfile()
	cred := getCredential(p)
	c := loadCache(p)
	state := "connected"
	realm, discoveryError := discover(p, cred)
	if discoveryError == nil && realm != p.Realm {
		die("Realm changed; old notes and writes preserved. Pair a new isolated client before reconciliation")
	}
	if discoveryError != nil {
		state = "offline"
		if discoveryError.Error() == "recovery_required" {
			state = "recovery_required"
		}
		if strings.Contains(discoveryError.Error(), "HTTP 401") || strings.Contains(discoveryError.Error(), "HTTP 403") {
			state = "auth"
		}
		if strings.Contains(discoveryError.Error(), "HTTP 429") {
			state = "rate_limited"
		}
	}
	more := false
	after := c.Cursor
	route := "/api/v2/changes?after=" + after + "&limit=10"
	if c.Until != "" {
		route += "&until=" + c.Until
	}
	status, b, err := 0, []byte(nil), discoveryError
	if err == nil {
		status, b, err = request(p, cred, "GET", route, nil)
	}
	if err != nil || status != 200 {
		if state == "connected" {
			state = "offline"
		}
		if status == 503 {
			var api apiError
			if json.Unmarshal(b, &api) == nil && api.Code == "recovery_required" {
				state = "recovery_required"
			}
		}
		if status == 429 {
			state = "rate_limited"
		}
		if status == 401 || status == 403 {
			state = "auth"
		}
	} else {
		var page struct {
			Events []struct {
				Revision     string          `json:"revision"`
				ResourceType string          `json:"resourceType"`
				Resource     json.RawMessage `json:"resource"`
			} `json:"events"`
			Cursor  string `json:"cursor"`
			Until   string `json:"until"`
			HasMore bool   `json:"hasMore"`
		}
		if json.Unmarshal(b, &page) != nil || !validDecimal(page.Cursor) || !validDecimal(page.Until) || compareDecimal(page.Cursor, c.Cursor) < 0 || compareDecimal(page.Cursor, page.Until) > 0 || (page.HasMore && page.Cursor == c.Cursor) || (c.Until != "" && page.Until != c.Until) || (!page.HasMore && page.Cursor != page.Until) {
			die("Invalid change page; cursor was not advanced")
		}
		previous := c.Cursor
		for _, event := range page.Events {
			if !validDecimal(event.Revision) || compareDecimal(event.Revision, previous) <= 0 || compareDecimal(event.Revision, page.Until) > 0 || !json.Valid(event.Resource) {
				die("Invalid feed event; cursor was not advanced")
			}
			var resource struct {
				ID       string `json:"id"`
				Revision string `json:"revision"`
			}
			if json.Unmarshal(event.Resource, &resource) != nil || !validID(resource.ID) || resource.Revision != event.Revision {
				die("Invalid feed snapshot; cursor was not advanced")
			}
			if event.ResourceType != "note" && event.ResourceType != "tag" && event.ResourceType != "notebook" {
				die("Unknown feed resource; cursor was not advanced")
			}
			key := event.ResourceType + ":" + resource.ID
			if retained, ok := c.Resources[key]; ok {
				var existing struct {
					Revision string `json:"revision"`
				}
				if json.Unmarshal(retained, &existing) != nil || !validDecimal(existing.Revision) {
					die("Retained snapshot is invalid; cursor was not advanced")
				}
				if compareDecimal(existing.Revision, event.Revision) >= 0 {
					previous = event.Revision
					continue // A fresh detail read may be ahead of the committed feed cursor.
				}
			}
			c.Resources[key] = event.Resource
			previous = event.Revision
		}
		if len(page.Events) > 0 && compareDecimal(page.Cursor, previous) < 0 {
			die("Invalid change cursor; cursor was not advanced")
		}
		c.Cursor = page.Cursor
		if page.HasMore {
			c.Until = page.Until
		} else {
			c.Until = ""
		}
		if err = save("cache.json", c); err != nil {
			die("Could not commit change page")
		}
		more = page.HasMore
	}
	if m, ok := journal(); ok && state != "recovery_required" && state != "rate_limited" {
		state = m.State
	}
	notes, next, totals := noteSummaries(c, offset)
	result(envelope{OK: true, State: state, Notes: notes, Counts: &totals, More: more, Next: next, Origin: p.Origin})
}
func detail(noteID string, fresh bool) {
	if !validID(noteID) {
		die("Invalid note ID")
	}
	p := loadProfile()
	var raw []byte
	if fresh {
		cred := getCredential(p)
		if capabilities(p, cred) != p.Realm {
			die("Realm changed; old note preserved")
		}
		code, body, err := request(p, cred, "GET", "/api/v2/notes/"+noteID, nil)
		if err != nil || code != 200 {
			die("Note saved, but a fresh read failed; reopen it to refresh")
		}
		raw = body
	} else {
		c := loadCache(p)
		cached, ok := c.Resources["note:"+noteID]
		if !ok {
			die("Note is not cached yet")
		}
		raw = cached
	}
	var n note
	if json.Unmarshal(raw, &n) != nil || n.ID != noteID || (fresh && !validDecimal(n.Revision)) {
		die("Note snapshot is invalid")
	}
	if fresh {
		c := loadCache(p)
		if previous, ok := c.Resources["note:"+noteID]; ok {
			var old note
			if json.Unmarshal(previous, &old) != nil || !validDecimal(old.Revision) || compareDecimal(n.Revision, old.Revision) < 0 {
				die("Fresh note revision is older than the retained snapshot")
			}
		}
		c.Resources["note:"+noteID] = raw
		if err := save("cache.json", c); err != nil {
			die("Could not retain fresh note snapshot")
		}
	}
	if err := save("detail.json", n); err != nil {
		die("Could not open cached note")
	}
	result(envelope{OK: true, Path: path("detail.json")})
}
func makeDraft() {
	loadProfile()
	if _, ok := journal(); ok {
		die("Review the pending mutation before creating another note")
	}
	f, err := os.CreateTemp(directory, "draft-")
	if err != nil {
		die("Cannot create private draft")
	}
	name := f.Name()
	if err = f.Chmod(0600); err == nil {
		err = f.Sync()
	}
	f.Close()
	if err != nil || flushDir() != nil {
		die("Cannot secure private draft")
	}
	result(envelope{OK: true, Path: name})
}
func readDraft(draftPath string, dst any) {
	if filepath.Dir(draftPath) != directory || !strings.HasPrefix(filepath.Base(draftPath), "draft-") {
		die("Invalid private draft path")
	}
	f, err := os.OpenFile(draftPath, os.O_RDONLY|syscall.O_NOFOLLOW, 0)
	if err != nil {
		die("Draft unavailable")
	}
	st, err := f.Stat()
	if err != nil || !st.Mode().IsRegular() || st.Mode().Perm() != 0600 || st.Size() > 1024*1024 {
		f.Close()
		die("Draft must be a private file under 1 MiB")
	}
	b, err := io.ReadAll(f)
	f.Close()
	if err != nil {
		die("Cannot read draft")
	}
	if json.Unmarshal(b, dst) != nil {
		die("Invalid note draft")
	}
}
func create(draftPath string) {
	p := loadProfile()
	if _, ok := journal(); ok {
		die("Resolve the previous write before creating another note")
	}
	var input struct {
		Kind  string   `json:"kind"`
		Title string   `json:"title"`
		Text  string   `json:"text"`
		Items []string `json:"items"`
	}
	readDraft(draftPath, &input)
	if input.Kind == "" {
		input.Kind = "text"
	} // Existing private drafts predate list creation.
	if (input.Kind != "text" && input.Kind != "checklist") || len(input.Items) > 1000 {
		die("Invalid note kind or item count")
	}
	c := loadCache(p)
	cred := getCredential(p)
	if realm := capabilities(p, cred); realm != p.Realm {
		die("Realm changed; write blocked")
	}
	noteID := id("note_")
	requestID := id("req_")
	var body []byte
	if input.Kind == "text" {
		body, _ = json.Marshal(struct {
			DeviceID  string `json:"deviceId"`
			RequestID string `json:"requestId"`
			Kind      string `json:"kind"`
			Title     string `json:"title"`
			Text      string `json:"text"`
		}{p.DeviceID, requestID, "text", input.Title, input.Text})
	} else {
		items := make([]initialItem, 0, len(input.Items))
		for _, text := range input.Items {
			if text != "" {
				items = append(items, initialItem{ID: id("item_"), Text: text})
			}
		}
		body, _ = json.Marshal(struct {
			DeviceID  string        `json:"deviceId"`
			RequestID string        `json:"requestId"`
			Kind      string        `json:"kind"`
			Title     string        `json:"title"`
			Items     []initialItem `json:"items"`
		}{p.DeviceID, requestID, "checklist", input.Title, items})
	}
	m := mutation{State: "prepared", Realm: c.Realm, TokenID: p.TokenID, DeviceID: p.DeviceID, RequestID: requestID, Method: "PUT", Path: "/api/v2/notes/" + noteID, Body: body, Draft: draftPath}
	if err := save("mutation.json", m); err != nil {
		die("Could not durably prepare note")
	}
	send(p, cred, m)
}
func editNote(draftPath string) {
	p := loadProfile()
	if _, ok := journal(); ok {
		die("Resolve the previous write before editing another note")
	}
	var input struct {
		NoteID           string  `json:"noteId"`
		ExpectedRevision string  `json:"expectedRevision"`
		Title            *string `json:"title"`
		Text             *string `json:"text"`
	}
	readDraft(draftPath, &input)
	if !validID(input.NoteID) || !validDecimal(input.ExpectedRevision) || (input.Title == nil && input.Text == nil) {
		die("Invalid note edit")
	}
	c := loadCache(p)
	var n note
	if json.Unmarshal(c.Resources["note:"+input.NoteID], &n) != nil || n.ID != input.NoteID || n.State != "live" {
		die("Live note not found in the local cache")
	}
	if !validDecimal(n.Revision) || n.Revision != input.ExpectedRevision {
		die("Note changed; refresh it before saving")
	}
	if n.Kind == "checklist" && input.Text != nil {
		die("Cannot edit raw text on a checklist note")
	}
	cred := getCredential(p)
	if capabilities(p, cred) != p.Realm {
		die("Realm changed; write blocked")
	}
	requestID := id("req_")
	payload := map[string]any{
		"deviceId":         p.DeviceID,
		"requestId":        requestID,
		"expectedRevision": input.ExpectedRevision,
	}
	if input.Title != nil {
		payload["title"] = *input.Title
	}
	if input.Text != nil {
		payload["text"] = *input.Text
	}
	body, _ := json.Marshal(payload)
	m := mutation{State: "prepared", Realm: c.Realm, TokenID: p.TokenID, DeviceID: p.DeviceID, RequestID: requestID, Method: "PATCH", Path: "/api/v2/notes/" + input.NoteID, Body: body, Draft: draftPath}
	if err := save("mutation.json", m); err != nil {
		die("Could not durably prepare note edit")
	}
	send(p, cred, m)
}
func addItem(draftPath string) {
	p := loadProfile()
	if _, ok := journal(); ok {
		die("Resolve the previous write before adding an item")
	}
	var input struct {
		NoteID           string `json:"noteId"`
		ExpectedRevision string `json:"expectedRevision"`
		Text             string `json:"text"`
	}
	readDraft(draftPath, &input)
	if !validID(input.NoteID) || !validDecimal(input.ExpectedRevision) {
		die("Invalid checklist item")
	}
	c := loadCache(p)
	var n note
	if json.Unmarshal(c.Resources["note:"+input.NoteID], &n) != nil || n.ID != input.NoteID || n.Kind != "checklist" || n.State != "live" {
		die("Live checklist not found in the local cache")
	}
	if !validDecimal(n.Revision) || n.Revision != input.ExpectedRevision {
		die("Checklist changed; refresh it before adding an item")
	}
	cred := getCredential(p)
	if capabilities(p, cred) != p.Realm {
		die("Realm changed; write blocked")
	}
	requestID := id("req_")
	body, _ := json.Marshal(struct {
		DeviceID         string `json:"deviceId"`
		RequestID        string `json:"requestId"`
		ExpectedRevision string `json:"expectedRevision"`
		ItemID           string `json:"itemId"`
		Text             string `json:"text"`
	}{p.DeviceID, requestID, input.ExpectedRevision, id("item_"), input.Text})
	m := mutation{State: "prepared", Realm: c.Realm, TokenID: p.TokenID, DeviceID: p.DeviceID, RequestID: requestID, Method: "POST", Path: "/api/v2/notes/" + input.NoteID + "/items", Body: body, Draft: draftPath}
	if err := save("mutation.json", m); err != nil {
		die("Could not durably prepare checklist item")
	}
	send(p, cred, m)
}
func editItem(draftPath string) {
	p := loadProfile()
	if _, ok := journal(); ok {
		die("Resolve the previous write before editing an item")
	}
	var input struct {
		NoteID           string `json:"noteId"`
		ItemID           string `json:"itemId"`
		ExpectedRevision string `json:"expectedRevision"`
		Text             string `json:"text"`
	}
	readDraft(draftPath, &input)
	if !validID(input.NoteID) || !validID(input.ItemID) || !validDecimal(input.ExpectedRevision) {
		die("Invalid checklist item edit")
	}
	c := loadCache(p)
	var n note
	if json.Unmarshal(c.Resources["note:"+input.NoteID], &n) != nil || n.ID != input.NoteID || n.Kind != "checklist" || n.State != "live" {
		die("Live checklist not found in the local cache")
	}
	found := false
	for _, item := range n.Items {
		if item.ID == input.ItemID && !item.Deleted {
			if !validDecimal(item.Revision) || item.Revision != input.ExpectedRevision {
				die("Item changed; refresh the list before trying again")
			}
			found = true
			break
		}
	}
	if !found {
		die("Checklist item not found")
	}
	cred := getCredential(p)
	if capabilities(p, cred) != p.Realm {
		die("Realm changed; write blocked")
	}
	requestID := id("req_")
	body, _ := json.Marshal(struct {
		DeviceID         string `json:"deviceId"`
		RequestID        string `json:"requestId"`
		ExpectedRevision string `json:"expectedRevision"`
		Text             string `json:"text"`
	}{p.DeviceID, requestID, input.ExpectedRevision, input.Text})
	m := mutation{State: "prepared", Realm: c.Realm, TokenID: p.TokenID, DeviceID: p.DeviceID, RequestID: requestID, Method: "PATCH", Path: "/api/v2/notes/" + input.NoteID + "/items/" + input.ItemID, Body: body, Draft: draftPath}
	if err := save("mutation.json", m); err != nil {
		die("Could not durably prepare checklist item edit")
	}
	send(p, cred, m)
}
func deleteItem(noteID, itemID, revision string) {
	if !validID(noteID) || !validID(itemID) || !validDecimal(revision) {
		die("Invalid checklist item deletion")
	}
	p := loadProfile()
	if _, ok := journal(); ok {
		die("Resolve the previous write before deleting an item")
	}
	c := loadCache(p)
	var n note
	if json.Unmarshal(c.Resources["note:"+noteID], &n) != nil || n.ID != noteID || n.Kind != "checklist" || n.State != "live" {
		die("Live checklist not found in the local cache")
	}
	found := false
	for _, item := range n.Items {
		if item.ID == itemID && !item.Deleted {
			if !validDecimal(item.Revision) || item.Revision != revision {
				die("Item changed; refresh the list before trying again")
			}
			found = true
			break
		}
	}
	if !found {
		die("Checklist item not found")
	}
	cred := getCredential(p)
	if capabilities(p, cred) != p.Realm {
		die("Realm changed; write blocked")
	}
	requestID := id("req_")
	body, _ := json.Marshal(struct {
		DeviceID         string `json:"deviceId"`
		RequestID        string `json:"requestId"`
		ExpectedRevision string `json:"expectedRevision"`
	}{p.DeviceID, requestID, revision})
	m := mutation{State: "prepared", Realm: c.Realm, TokenID: p.TokenID, DeviceID: p.DeviceID, RequestID: requestID, Method: "DELETE", Path: "/api/v2/notes/" + noteID + "/items/" + itemID, Body: body}
	if err := save("mutation.json", m); err != nil {
		die("Could not durably prepare checklist item deletion")
	}
	send(p, cred, m)
}
func noteFlag(noteID, revision, action string) {
	if !validID(noteID) || !validDecimal(revision) {
		die("Invalid note action")
	}
	p := loadProfile()
	if _, ok := journal(); ok {
		die("Resolve the previous write before updating another note")
	}
	c := loadCache(p)
	var n note
	if json.Unmarshal(c.Resources["note:"+noteID], &n) != nil || n.ID != noteID {
		die("Note not found in the local cache")
	}
	if !validDecimal(n.Revision) || n.Revision != revision {
		die("Note changed; refresh it before trying again")
	}
	var method, route string
	requestID := id("req_")
	var body []byte
	switch action {
	case "pin", "unpin":
		if n.State != "live" {
			die("Only live notes can be pinned")
		}
		method = "PATCH"
		route = "/api/v2/notes/" + noteID
		body, _ = json.Marshal(struct {
			DeviceID         string `json:"deviceId"`
			RequestID        string `json:"requestId"`
			ExpectedRevision string `json:"expectedRevision"`
			Pinned           bool   `json:"pinned"`
		}{p.DeviceID, requestID, revision, action == "pin"})
	case "archive", "unarchive":
		if n.State != "live" {
			die("Only live notes can be archived")
		}
		method = "PATCH"
		route = "/api/v2/notes/" + noteID
		body, _ = json.Marshal(struct {
			DeviceID         string `json:"deviceId"`
			RequestID        string `json:"requestId"`
			ExpectedRevision string `json:"expectedRevision"`
			Archived         bool   `json:"archived"`
		}{p.DeviceID, requestID, revision, action == "archive"})
	case "trash":
		if n.State != "live" {
			die("Only live notes can be trashed")
		}
		method = "POST"
		route = "/api/v2/notes/" + noteID + "/trash"
		body, _ = json.Marshal(struct {
			DeviceID         string `json:"deviceId"`
			RequestID        string `json:"requestId"`
			ExpectedRevision string `json:"expectedRevision"`
		}{p.DeviceID, requestID, revision})
	case "restore":
		if n.State != "trash" {
			die("Only trashed notes can be restored")
		}
		method = "POST"
		route = "/api/v2/notes/" + noteID + "/restore"
		body, _ = json.Marshal(struct {
			DeviceID         string `json:"deviceId"`
			RequestID        string `json:"requestId"`
			ExpectedRevision string `json:"expectedRevision"`
		}{p.DeviceID, requestID, revision})
	default:
		die("Unknown note action")
	}
	cred := getCredential(p)
	if capabilities(p, cred) != p.Realm {
		die("Realm changed; write blocked")
	}
	m := mutation{State: "prepared", Realm: c.Realm, TokenID: p.TokenID, DeviceID: p.DeviceID, RequestID: requestID, Method: method, Path: route, Body: body}
	if err := save("mutation.json", m); err != nil {
		die("Could not durably prepare note action")
	}
	send(p, cred, m)
}
func clearConflict() {
	loadProfile()
	m, ok := journal()
	if !ok || m.State != "conflict" {
		die("No conflict to dismiss")
	}
	if err := remove("mutation.json"); err != nil {
		die("Could not clear local conflict state")
	}
	if m.Draft != "" {
		_ = os.Remove(m.Draft)
	}
	result(envelope{OK: true, State: "cleared"})
}
func setChecked(noteID, itemID, revision, value string) {
	if !validID(noteID) || !validID(itemID) || !validDecimal(revision) || (value != "true" && value != "false") {
		die("Invalid checklist assignment")
	}
	p := loadProfile()
	if _, ok := journal(); ok {
		die("Resolve the previous write before changing another item")
	}
	c := loadCache(p)
	var n note
	if json.Unmarshal(c.Resources["note:"+noteID], &n) != nil || n.ID != noteID || n.Kind != "checklist" || n.State != "live" {
		die("Live checklist not found in the local cache")
	}
	found := false
	for _, item := range n.Items {
		if item.ID == itemID && !item.Deleted {
			if !validDecimal(item.Revision) || item.Revision != revision {
				die("Item changed; refresh the list before trying again")
			}
			if item.Checked == (value == "true") {
				die("Item is already in that state; refresh the list")
			}
			found = true
			break
		}
	}
	if !found {
		die("Checklist item not found")
	}
	cred := getCredential(p)
	if capabilities(p, cred) != p.Realm {
		die("Realm changed; write blocked")
	}
	requestID := id("req_")
	body, _ := json.Marshal(struct {
		DeviceID         string `json:"deviceId"`
		RequestID        string `json:"requestId"`
		ExpectedRevision string `json:"expectedRevision"`
		Checked          bool   `json:"checked"`
	}{p.DeviceID, requestID, revision, value == "true"})
	m := mutation{State: "prepared", Realm: c.Realm, TokenID: p.TokenID, DeviceID: p.DeviceID, RequestID: requestID, Method: "PATCH", Path: "/api/v2/notes/" + noteID + "/items/" + itemID + "/checked", Body: body}
	if err := save("mutation.json", m); err != nil {
		die("Could not durably prepare checklist assignment")
	}
	send(p, cred, m)
}
func retry() {
	p := loadProfile()
	m, ok := journal()
	if !ok || m.State != "unknown" {
		die("No unknown write to retry")
	}
	cred := getCredential(p)
	if p.Realm != m.Realm || p.TokenID != m.TokenID || p.DeviceID != m.DeviceID || capabilities(p, cred) != p.Realm {
		die("Realm or credential changed; exact retry blocked")
	}
	send(p, cred, m)
}
func send(p profile, cred string, m mutation) {
	m.State = "sending"
	if err := save("mutation.json", m); err != nil {
		die("Could not persist sending state")
	}
	code, b, err := request(p, cred, m.Method, m.Path, m.Body)
	if err != nil {
		m.State = "unknown"
		_ = save("mutation.json", m)
		die("Write outcome unknown. Use Retry exact request; do not create a replacement")
	}
	if code == 200 {
		var receipt struct {
			ResourceType string `json:"resourceType"`
			ResourceID   string `json:"resourceId"`
			Revision     string `json:"revision"`
		}
		if json.Unmarshal(b, &receipt) == nil && receipt.ResourceType == "note" && receipt.ResourceID == mutationNoteID(m.Path) && validDecimal(receipt.Revision) {
			if err := remove("mutation.json"); err != nil {
				die("Note saved, but journal cleanup failed; do not create another note")
			}
			if m.Draft != "" {
				_ = os.Remove(m.Draft)
			}
			saved := envelope{OK: true, State: "saved"}
			if m.Method != "PUT" {
				saved.NoteID = mutationNoteID(m.Path)
			}
			result(saved)
			return
		}
	}
	if code == 409 {
		if id, revision, ok := durableConflict(b); ok {
			m.ConflictID, m.ConflictRevision = id, revision
			m.State = "conflict"
			if save("mutation.json", m) != nil {
				die("Conflict; could not persist evidence")
			}
			die("This write conflicted with another change; review it in Nodus Web")
		}
		// A terminal or historical receipt may identify related evidence. Keep
		// that reference without treating it as proof of a durable proposal.
		var api apiError
		if m.ConflictID == "" && json.Unmarshal(b, &api) == nil && validID(api.ConflictID) {
			m.ConflictID = api.ConflictID
		}
	}
	if code == 400 || code == 401 || code == 403 || code == 404 || code == 405 || code == 413 || code == 415 {
		var api apiError
		if json.Unmarshal(b, &api) == nil && (api.Code != "" || api.Error != "") {
			if remove("mutation.json") != nil {
				die("Write rejected; journal cleanup failed")
			}
			if m.Draft != "" {
				_ = os.Remove(m.Draft)
			}
			reason := api.Code
			if reason == "" {
				reason = api.Error
			}
			die("Write rejected (" + reason + "); local draft retained")
		}
	}
	m.State = "unknown"
	_ = save("mutation.json", m)
	die("Write outcome unknown (HTTP " + fmt.Sprint(code) + "). Use Retry exact request")
}
func status() {
	p := loadProfile()
	getCredential(p)
	m, ok := journal()
	state := "ready"
	if ok {
		state = m.State
	}
	result(envelope{OK: true, State: state, Origin: p.Origin})
}

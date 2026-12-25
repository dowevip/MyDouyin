package core

import (
	"context"
	"errors"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"

	"douyin/internal/companion"
	"douyin/internal/dy"
	"douyin/internal/tiktok"
)

func TestWebDouyinPastedLoginReachesBothDouyinHosts(t *testing.T) {
	t.Parallel()
	e := &env{profileDir: t.TempDir()}
	tr := &http.Transport{}
	tr.RegisterProtocol("https", roundTripFunc(func(r *http.Request) (*http.Response, error) {
		return &http.Response{StatusCode: http.StatusOK, Header: make(http.Header),
			Body: io.NopCloser(strings.NewReader(`{"status_code":0,"user":{"sec_uid":"test-user"}}`))}, nil
	}))
	client, err := dy.NewAt(e.profileDir, tr)
	if err != nil {
		t.Fatal(err)
	}
	m := &dyMode{e: e, c: client}
	if _, err := m.ImportAuth(t.Context(), []byte("Cookie: sessionid=example; ttwid=device")); err != nil {
		t.Fatal(err)
	}
	check := func(want int) {
		t.Helper()
		seeds := e.seedCookies("douyin", webHome["douyin"])
		if len(seeds) != want {
			t.Fatalf("got %d cookies, want %d", len(seeds), want)
		}
		for _, cookie := range seeds {
			if cookie.Domain != ".douyin.com" {
				t.Fatalf("pasted login has wrong domain %q", cookie.Domain)
			}
		}
	}
	check(2)
	// Older imports used the shared header parser's default domain.
	legacy, err := tiktok.ParseImportedCookies("sessionid=old")
	if err != nil {
		t.Fatal(err)
	}
	if err := client.SaveCookies(legacy); err != nil {
		t.Fatal(err)
	}
	check(1)
}

type desktopLogin struct {
	fakeCompanionOffloader
	session string
	posts   int
}

func (d *desktopLogin) WebEval(_ context.Context, _, op, _, _ string) (WebResult, error) {
	if op == "cookies" {
		return WebResult{Cookies: []webCookie{{Name: "sessionid", Value: d.session, Domain: ".douyin.com"}}}, nil
	}
	d.posts++
	return WebResult{Value: []byte(`true`)}, nil
}

func TestPairedDouyinUsesTheWebViewThatLoggedIn(t *testing.T) {
	t.Parallel()
	desktop := &desktopLogin{session: "other"}
	e := &env{profileDir: t.TempDir(), bridge: &bridge{}, offload: desktop, paired: func() bool { return true }}
	w := e.Web("douyin")
	set := func(data string) {
		t.Helper()
		if err := os.WriteFile(filepath.Join(e.profileDir, "cookies.json"), []byte(data), 0600); err != nil {
			t.Fatal(err)
		}
	}
	set(`[{"name":"sessionid","value":"synced"}]`)
	if _, err := w.Eval(t.Context(), "return true"); err == nil || desktop.posts != 0 {
		t.Error("used a different desktop login")
	}
	desktop.session = "synced"
	desktop.posts = 0
	if _, err := w.Eval(t.Context(), "return true"); err != nil || desktop.posts != 1 {
		t.Fatalf("synced session failed: %v", err)
	}
	set(`[{"name":"sessionid","value":"phone","localWeb":true}]`)
	if _, err := w.Eval(t.Context(), "return true"); err == nil || desktop.posts != 1 {
		t.Error("sent a local login to the desktop while its own WebView was offline")
	}
}

func TestDouyinInteractionsKeepVerifiedAndroidPage(t *testing.T) {
	c := startCore(t, Config{})
	conn := dialWS(t, c, "/api/v1/native/bridge")
	ctx, cancel := context.WithTimeout(t.Context(), 10*time.Second)
	defer cancel()
	for !c.env.bridge.Connected() && ctx.Err() == nil {
		time.Sleep(time.Millisecond)
	}
	client, err := dy.NewAt(c.env.profileDir, &http.Transport{})
	if err != nil {
		t.Fatal(err)
	}
	client.SetWeb(c.env.Web("douyin"))
	if err := client.SaveCookies([]dy.Cookie{{Name: "sessionid", Value: "phone", LocalWeb: true}}); err != nil {
		t.Fatal(err)
	}
	m := &dyMode{e: c.env, c: client, videos: newVideoCache(), users: newUserCache()}
	m.videos.put("123", dy.Video{ID: "123", AuthorID: "author", AuthorUID: "456"})
	for _, tc := range []struct{ action, endpoint string }{
		{"follow", "www.douyin.com/aweme/v1/web/commit/follow/user/"},
		{"like", "www-hj.douyin.com/aweme/v1/web/commit/item/digg/"},
		{"collect", "www-hj.douyin.com/aweme/v1/web/aweme/collect/"},
	} {
		done := make(chan error, 1)
		go func() {
			_, err := m.Interact(ctx, Interaction{ID: "123", Action: tc.action, On: true})
			done <- err
		}()
		// Only the verified page has the signing state. A rejected write is
		// retried three times, a successful one is followed by a cookie read.
		for attempt := 1; attempt <= 3; attempt++ {
			var req struct {
				ID     string
				Params struct {
					URL, JS     string
					SeedCookies []dy.Cookie
				}
			}
			if err := wsjson.Read(ctx, conn, &req); err != nil {
				t.Fatal(err)
			}
			p := req.Params
			read := strings.Contains(p.JS, "return null")
			if len(p.SeedCookies) != 1 || !p.SeedCookies[0].LocalWeb || (!read && !strings.Contains(p.JS, tc.endpoint)) {
				t.Fatalf("%s: unexpected session or endpoint", tc.action)
			}
			value := `{"http":403,"code":null,"text":""}`
			if p.URL == dy.LoginURL {
				value = `{"http":200,"code":0,"text":"{\"status_code\":0,\"follow_status\":1}"}`
			}
			if read {
				if p.URL != dy.LoginURL || attempt != 2 {
					t.Errorf("%s: cookie sync left verified page or retried", tc.action)
				}
				value = "null"
			}
			result := map[string]any{"value": value, "cookies": []string{"sessionid=phone"}}
			if err := wsjson.Write(ctx, conn, map[string]any{"id": req.ID, "result": result}); err != nil {
				t.Fatal(err)
			}
			if read {
				break
			}
		}
		if err := <-done; err != nil {
			t.Errorf("%s: %v", tc.action, err)
		}
	}
}

func TestWebBridgeSeedsCurrentLoginOnlyOnLocalPlatformPage(t *testing.T) {
	t.Setenv("APPDATA", t.TempDir())
	c := startCore(t, Config{})
	conn := dialWS(t, c, "/api/v1/native/bridge")
	ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
	defer cancel()
	for !c.env.bridge.Connected() && ctx.Err() == nil {
		time.Sleep(time.Millisecond)
	}
	writeCookies := func(dir, data string) {
		t.Helper()
		if err := os.MkdirAll(dir, 0o700); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(dir, "cookies.json"), []byte(data), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	check := func(w *brokerWeb, want string) {
		t.Helper()
		done := make(chan error, 1)
		go func() {
			_, err := w.Eval(ctx, "return true")
			done <- err
		}()
		var req struct {
			ID     string
			Method string
			Params struct{ SeedCookies []webCookie }
		}
		if err := wsjson.Read(ctx, conn, &req); err != nil {
			t.Fatal(err)
		}
		if err := wsjson.Write(ctx, conn, map[string]any{"id": req.ID, "result": map[string]any{"value": true}}); err != nil {
			t.Fatal(err)
		}
		if err := <-done; err != nil {
			t.Fatal(err)
		}
		cs := req.Params.SeedCookies
		if req.Method != "webview.eval" || (want == "" && cs != nil) || (want != "" && (len(cs) != 1 || cs[0].Value != want)) {
			t.Errorf("%s: %s sent %d seeds, unexpected login", w.platform, req.Method, len(cs))
		}
	}
	douyin := &brokerWeb{e: c.env, platform: "douyin"}
	writeCookies(c.env.profileDir, `[{"name":"ttwid","value":"visitor"}]`)
	check(douyin, "")
	writeCookies(c.env.profileDir, `[{"name":"sessionid","value":"first","domain":".douyin.com","path":"/"}]`)
	check(douyin, "first")
	writeCookies(c.env.profileDir, `[{"name":"sessionid","value":"second"}]`)
	check(douyin, "second")
	check(&brokerWeb{e: c.env, platform: "douyin", pageURL: "https://www.douyin.com.example.org/"}, "")
	writeCookies(filepath.Join(filepath.Dir(c.env.profileDir), "TikTok"), `[{"name":"sid_tt","value":"other"}]`)
	check(&brokerWeb{e: c.env, platform: "tiktok"}, "other")
	c.env.paired = func() bool { return true }
	if _, err := douyin.Eval(ctx, "return true"); err == nil || ctx.Err() != nil {
		t.Fatal("paired offline Douyin should refuse local evaluation immediately")
	}
	writeCookies(c.env.profileDir, `[{"name":"sessionid","value":"phone","localWeb":true}]`)
	c.env.setOffload(fakeCompanionOffloader{val: "true"})
	check(douyin, "phone")
}

// refusingOffloader is a headless companion: online, but it serves no
// web signing and says so.
type refusingOffloader struct{ calls int }

func (r *refusingOffloader) Online() bool { return true }
func (r *refusingOffloader) WebEval(_ context.Context, _, _, _, _ string) (WebResult, error) {
	r.calls++
	return WebResult{}, errors.New("电脑伴侣：电脑端不提供网页签名")
}
func (r *refusingOffloader) YTPrepare(context.Context, YTPrepare) (YTPrepared, error) {
	return YTPrepared{}, nil
}

// A headless NAS companion advertises no web-eval capability: a synced
// login's signing must run in this device's own WebView, not be refused
// by the companion. A desktop companion advertising web-eval keeps the
// signing, and a refusal before the capability list arrives falls back
// to the local page too.
func TestHeadlessCompanionDoesNotTakeWebSigning(t *testing.T) {
	setup := func(t *testing.T, caps []string, offload offloader) (*Core, *websocket.Conn) {
		t.Helper()
		c := startCore(t, Config{})
		conn := dialWS(t, c, "/api/v1/native/bridge")
		ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
		defer cancel()
		for !c.env.bridge.Connected() && ctx.Err() == nil {
			time.Sleep(time.Millisecond)
		}
		if err := os.MkdirAll(c.env.profileDir, 0700); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(c.env.profileDir, "cookies.json"),
			[]byte(`[{"name":"sessionid","value":"synced"}]`), 0600); err != nil {
			t.Fatal(err)
		}
		c.env.paired = func() bool { return true }
		c.env.companionCaps = func() []string { return caps }
		c.env.setOffload(offload)
		return c, conn
	}
	evalLocal := func(t *testing.T, c *Core, conn *websocket.Conn) {
		t.Helper()
		ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
		defer cancel()
		done := make(chan error, 1)
		go func() {
			_, err := c.env.Web("douyin").Eval(ctx, "return true")
			done <- err
		}()
		var req struct{ ID string }
		if err := wsjson.Read(ctx, conn, &req); err != nil {
			t.Fatal(err)
		}
		if err := wsjson.Write(ctx, conn, map[string]any{"id": req.ID, "result": map[string]any{"value": true}}); err != nil {
			t.Fatal(err)
		}
		if err := <-done; err != nil {
			t.Fatal(err)
		}
	}

	t.Run("no web-eval capability signs locally", func(t *testing.T) {
		desktop := &desktopLogin{session: "synced"}
		c, conn := setup(t, []string{companion.CapHandoff, companion.CapExport}, desktop)
		evalLocal(t, c, conn)
		if desktop.posts != 0 {
			t.Errorf("headless companion was asked to sign %d times", desktop.posts)
		}
		if !c.env.dyPageHere() {
			t.Error("dyPageHere false though the local page signs")
		}
	})
	t.Run("web-eval capability keeps desktop signing", func(t *testing.T) {
		desktop := &desktopLogin{session: "synced"}
		c, _ := setup(t, []string{companion.CapHandoff, companion.CapWebEval}, desktop)
		if _, err := c.env.Web("douyin").Eval(t.Context(), "return true"); err != nil || desktop.posts != 1 {
			t.Fatalf("desktop signing not used: posts=%d err=%v", desktop.posts, err)
		}
		if c.env.dyPageHere() {
			t.Error("dyPageHere true though the desktop page signs")
		}
	})
	t.Run("refusal before caps arrive falls back locally", func(t *testing.T) {
		refusing := &refusingOffloader{}
		c, conn := setup(t, nil, refusing)
		evalLocal(t, c, conn)
		if refusing.calls == 0 {
			t.Error("companion was never asked")
		}
	})
}

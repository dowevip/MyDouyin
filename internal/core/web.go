package core

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"time"

	"douyin/internal/companion"
	"douyin/internal/dy"
	"douyin/internal/tiktok"
)

// Each platform's page, where a script gets the site's signing.
var webHome = map[string]string{
	"douyin": "https://www.douyin.com/?recommend=1",
	"tiktok": "https://www.tiktok.com/explore",
}

// Web is a Douyin or TikTok page (dy.Web) for platform: the paired
// desktop's when it answers, else the TV's own WebView over the native
// bridge, else ErrNeedCompanion.
func (e *env) Web(platform string) dy.Web { return &brokerWeb{e: e, platform: platform} }

type brokerWeb struct {
	e        *env
	platform string
	pageURL  string // the last Load's, where Eval runs
}

const webEvalTimeout = 20 * time.Second

func (w *brokerWeb) page() string {
	if w.pageURL != "" {
		return w.pageURL
	}
	return webHome[w.platform]
}

// companionWebEval tells whether the paired companion may be asked for
// web signing. A headless companion (the NAS daemon) advertises no
// web-eval capability and refuses such requests, so those go to this
// device's own WebView instead. Unknown capabilities (no Ping yet) keep
// the old behaviour so a desktop companion is never bypassed by a race.
func (e *env) companionWebEval() bool {
	if e.companionCaps == nil {
		return true
	}
	caps := e.companionCaps()
	return len(caps) == 0 || slices.Contains(caps, companion.CapWebEval)
}

// noWebSign is the companion's refusal of a web-signing request it does
// not serve; it is the fallback signal when the capability list has not
// arrived yet.
func noWebSign(err error) bool {
	return err != nil && strings.Contains(err.Error(), "不提供网页签名")
}

func (w *brokerWeb) run(ctx context.Context, op, js string) (WebResult, error) {
	page := w.page()
	var seeds []dy.Cookie
	var session dy.Cookie
	if w.platform == "douyin" {
		seeds = w.e.seedCookies(w.platform, page)
		for _, ck := range seeds {
			if ck.Name == "sessionid" && ck.Value != "" {
				session = ck
				break
			}
		}
	}
	// A paired device can subsequently sign in on Android itself. Keep each
	// login on the page that owns its device keys, including during refresh.
	desktopOnly := w.platform == "douyin" && !session.LocalWeb && w.e.paired != nil && w.e.paired() && w.e.companionWebEval()
	if o := w.e.companion(); o != nil && !session.LocalWeb && w.e.companionWebEval() {
		var refused error
		if op == "eval" && session.Value != "" {
			live, err := o.WebEval(ctx, w.platform, "cookies", page, "")
			if err != nil && !noWebSign(err) {
				w.e.recordDiag("companion_route", http.StatusBadGateway, "cookies_eval", w.platform+": "+err.Error())
				return WebResult{}, err
			}
			if err != nil {
				refused = err
			} else if !slices.ContainsFunc(live.Cookies, func(c webCookie) bool {
				return c.Name == "sessionid" && c.Value == session.Value
			}) {
				err := ErrNeedLogin("电脑上的抖音登录已改变，请在电脑确认登录后重新同步，或在本机网页登录")
				w.e.recordDiag("companion_route", http.StatusUnauthorized, "session_mismatch", err.Error())
				return WebResult{}, err
			}
		}
		if refused == nil {
			r, err := o.WebEval(ctx, w.platform, op, page, js)
			if err == nil || (desktopOnly && !noWebSign(err)) {
				if err != nil {
					w.e.recordDiag("companion_route", http.StatusBadGateway, "web_eval", w.platform+" "+op+": "+err.Error())
				}
				return r, err
			}
			refused = err
		}
		// The companion does not serve web signing (a headless NAS
		// daemon): this device's own WebView signs instead.
		w.e.recordDiag("companion_route", http.StatusBadGateway, "web_eval_fallback", w.platform+" "+op+": "+refused.Error())
		if !w.e.bridge.Connected() {
			return WebResult{}, refused
		}
		desktopOnly = false
	}
	if desktopOnly {
		err := ErrNeedCompanion("电脑伴侣离线：请打开电脑上的 MyDouyin。若要独立使用，请在「设置 → 客厅伴侣」中断开配对")
		w.e.recordDiag("companion_route", http.StatusServiceUnavailable, "companion_offline", err.Error())
		return WebResult{}, err
	}
	if !w.e.bridge.Connected() {
		return WebResult{}, ErrNeedCompanion("此操作需要网页签名：请在电脑上打开 MyDouyin 的「客厅伴侣服务」并配对，或使用带 WebView 的电视系统")
	}
	if w.platform != "douyin" {
		seeds = w.e.seedCookies(w.platform, page)
	} else if session.Value != "" && w.pageURL == "" {
		// Signed-in local Douyin evals (both Android WebView login and manual
		// cookie import) use the video-free LoginURL page: Android retains the
		// verified WebView under this URL, and imported logins avoid loading
		// the heavy auto-playing recommend feed (#864).
		page = dy.LoginURL
	}
	r, err := bridgeEval(ctx, w.e.bridge, page, js, false, seeds...)
	if session.LocalWeb {
		for i := range r.Cookies {
			r.Cookies[i].LocalWeb = r.Cookies[i].Name == "sessionid"
		}
	}
	return r, err
}

// dyPageHere tells whether a Douyin page read runs in this device's own
// WebView, as brokerWeb.run picks it: a login made here, no desktop
// paired at all, or a paired companion without web signing (a headless
// NAS daemon). Only then can a verification passed here help.
func (e *env) dyPageHere() bool {
	if e.bridge == nil || !e.bridge.Connected() {
		return false
	}
	if slices.ContainsFunc(e.seedCookies("douyin", webHome["douyin"]), func(c dy.Cookie) bool {
		return c.Name == "sessionid" && c.LocalWeb
	}) {
		return true
	}
	if !e.companionWebEval() {
		return true
	}
	return e.companion() == nil && (e.paired == nil || !e.paired())
}

// Read the current profile for each local call: an import or account switch
// can replace it while the broker and the Android page are both still alive.
func (e *env) seedCookies(platform, page string) []dy.Cookie {
	u, err := url.Parse(page)
	if err != nil || u.Scheme != "https" || u.User != nil || (u.Port() != "" && u.Port() != "443") {
		return nil
	}
	host, domain := strings.ToLower(u.Hostname()), platform+".com"
	if host != domain && !strings.HasSuffix(host, "."+domain) {
		return nil
	}
	var raw []byte
	loggedIn := dy.LoggedIn
	switch platform {
	case "douyin":
		raw, err = os.ReadFile(filepath.Join(e.profileDir, "cookies.json"))
	case "tiktok":
		raw, err = tiktok.ExportPersistedCookiesJSON()
		loggedIn = tiktok.LoggedIn
	default:
		return nil
	}
	var cookies []dy.Cookie
	if err != nil || json.Unmarshal(raw, &cookies) != nil || !loggedIn(cookies) {
		return nil
	}
	if platform == "douyin" {
		fixDouyinHeaderDomain(cookies)
	}
	return cookies
}

// bridgeEval runs js, the body of an async function, in the TV's WebView at
// pageURL. The script the app evaluates resolves to the JSON of what the
// body returns; the app awaits it and answers it as result.value. A blank
// page is an empty document at pageURL's origin, fetched from nowhere: the
// WebView reaches the network without the proxy the core uses (#142).
func bridgeEval(ctx context.Context, b *bridge, pageURL, js string, blank bool, seedCookies ...dy.Cookie) (WebResult, error) {
	wrapped := "(async () => { " + js + "\n})().then(v => JSON.stringify(v === undefined ? null : v))"
	timeout := webEvalTimeout
	if dl, ok := ctx.Deadline(); ok {
		timeout = time.Until(dl)
	}
	params := map[string]any{
		"url": pageURL, "js": wrapped, "timeoutMs": timeout.Milliseconds(), "blank": blank,
	}
	if !blank && b.webProxyURL != nil {
		if ep := b.webProxyURL(); ep != "" {
			params["proxyUrl"] = ep
		}
	}
	if len(seedCookies) != 0 {
		params["seedCookies"] = seedCookies
	}
	raw, err := b.Call(ctx, "webview.eval", params)
	if err != nil {
		return WebResult{}, err
	}
	var res struct {
		Value   json.RawMessage `json:"value"`
		Cookies json.RawMessage `json:"cookies"`
	}
	if err := json.Unmarshal(raw, &res); err != nil {
		return WebResult{}, err
	}
	out := WebResult{Value: unquoteJSON(res.Value), Cookies: parseBridgeCookies(res.Cookies, pageURL)}
	return out, nil
}

// unquoteJSON reads a value the app may have answered as the JSON text
// itself or as a string holding it.
func unquoteJSON(v json.RawMessage) []byte {
	var s string
	if json.Unmarshal(v, &s) == nil {
		return []byte(s)
	}
	return v
}

// parseBridgeCookies reads the page's cookies as objects or as a Cookie
// header ("a=1; b=2"), which is all Android's CookieManager gives.
func parseBridgeCookies(raw json.RawMessage, pageURL string) []webCookie {
	if len(raw) == 0 {
		return nil
	}
	var cs []webCookie
	if json.Unmarshal(raw, &cs) == nil {
		return cs
	}
	// Decoding Android's []string as []webCookie leaves a zero-value
	// element for every string, even though Unmarshal returned an error.
	cs = nil
	var header string
	if json.Unmarshal(raw, &header) != nil {
		var list []string
		if json.Unmarshal(raw, &list) != nil {
			return nil
		}
		header = strings.Join(list, "; ")
	}
	domain := cookieDomain(pageURL)
	for _, part := range strings.Split(header, ";") {
		k, v, ok := strings.Cut(strings.TrimSpace(part), "=")
		if ok && k != "" {
			cs = append(cs, webCookie{Name: k, Value: v, Domain: domain, Path: "/"})
		}
	}
	return cs
}

func cookieDomain(pageURL string) string {
	switch {
	case strings.Contains(pageURL, "tiktok.com"):
		return ".tiktok.com"
	case strings.Contains(pageURL, "douyin.com"):
		return ".douyin.com"
	}
	return ""
}

func (w *brokerWeb) Eval(ctx context.Context, js string) ([]byte, error) {
	r, err := w.run(ctx, "eval", js)
	if err != nil {
		return nil, err
	}
	return r.Value, nil
}

func (w *brokerWeb) Load(ctx context.Context, u string, layout bool) error {
	w.pageURL = u
	_, err := w.run(ctx, "load", "return true")
	return err
}

func (w *brokerWeb) Cookies() ([]dy.Cookie, error) {
	ctx, cancel := context.WithTimeout(context.Background(), webEvalTimeout)
	defer cancel()
	r, err := w.run(ctx, "cookies", "return null")
	if err != nil {
		return nil, err
	}
	if len(r.Cookies) == 0 {
		return nil, errors.New("网页没有登录 Cookie")
	}
	return r.Cookies, nil
}

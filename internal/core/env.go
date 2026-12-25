package core

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"net/url"
	"sync"

	"douyin/internal/companion"
	"douyin/internal/dy"
	"douyin/internal/hub"
	"douyin/internal/media"
	"douyin/internal/plugin"
)

// env is what every mode shares: where data goes, the settings, the hub's
// log, the streams of what plays, and the ways to a WebView.
type env struct {
	dataDir  string
	cacheDir string
	// profileDir is the desktop's settings directory, laid out the same
	// (os.UserConfigDir()/Douyin): the session files a companion exports
	// land where the packages read them.
	profileDir string

	apiBase string // http://127.0.0.1:port
	token   string

	settings *settingsStore
	plugins  *plugin.Registry
	posters  plugin.PosterStore
	hub      *hub.Log
	events   *events
	bridge   *bridge
	// offload is the paired desktop companion; nil until paired.
	offload offloader
	// built is told of each adapter as it is built.
	built func(Mode, adapter)
	// paired tells whether a desktop companion is paired, online or not.
	paired func() bool
	// companionCaps is the paired companion's advertised capabilities,
	// empty until its first Ping answers.
	companionCaps func() []string

	mu        sync.Mutex
	subtitles map[string]subtitleEntry
	webProxy  *webviewForwardProxy
}

func (e *env) activeWebProxyEndpoint() string {
	e.mu.Lock()
	p := e.webProxy
	e.mu.Unlock()
	if p != nil && p.active() {
		return p.endpoint
	}
	return ""
}

func (e *env) closeWebProxy() {
	e.mu.Lock()
	p := e.webProxy
	e.webProxy = nil
	e.mu.Unlock()
	if p != nil {
		p.close()
	}
}

// offloader is the paired desktop's heavy work: its Douyin and TikTok pages
// and its YouTube signer. Online is false while it does not answer.
type offloader interface {
	Online() bool
	WebEval(ctx context.Context, platform, op, pageURL, js string) (WebResult, error)
	YTPrepare(ctx context.Context, req YTPrepare) (YTPrepared, error)
}

// WebResult is what a page answered: the JSON its script returned and the
// page's cookies.
type WebResult struct {
	Value   []byte
	Cookies []webCookie
}

type webCookie = dy.Cookie

// YTPrepare asks for YouTube's playback signing: with ServerABRURL and
// PlayerJSURL the n parameter solved, with VideoID a poToken minted, with
// OrigN alone n solved.
type YTPrepare companion.YTPrepareRequest

type YTPrepared struct {
	SolvedURL string `json:"solvedUrl"`
	SolvedN   string `json:"solvedN"`
	PoToken   []byte `json:"poToken"`
}

// companion is the offloader when one is paired and answering, else nil.
func (e *env) companion() offloader {
	e.mu.Lock()
	o := e.offload
	e.mu.Unlock()
	if o == nil || !o.Online() {
		return nil
	}
	return o
}

func (e *env) setOffload(o offloader) {
	e.mu.Lock()
	e.offload = o
	e.mu.Unlock()
}

// ImageURL is the core's proxy of a cover: the TV's image loader fetches it
// without the site's Referer, proxy or HEIC signing to know of.
func (e *env) ImageURL(m Mode, raw string) string {
	if raw == "" {
		return ""
	}
	q := url.Values{"url": {raw}, "source": {string(m)}, "token": {e.token}}
	return e.apiBase + "/api/v1/image?" + q.Encode()
}

// subtitleEntry is a registered subtitle track: fetch gives its text.
type subtitleEntry struct {
	scope  *PlayScope
	format string
	fetch  func(ctx context.Context) (string, error)
}

// PlayScope is one play session's streams and subtitles: the server
// releases them all when the session falls out of use.
type PlayScope struct {
	e        *env
	id       string
	mu       sync.Mutex
	releases []func()
	streams  map[string]string
	released bool
	live     bool
	// muxed serves split DASH and SABR tracks as one fMP4 stream, which an
	// offline download saves as a single file.
	muxed bool
}

func newScope(e *env) *PlayScope {
	return &PlayScope{e: e, id: "sess-" + randHex(8)}
}

func (s *PlayScope) markLive() {
	s.mu.Lock()
	s.live = true
	s.mu.Unlock()
}

func (s *PlayScope) isLive() bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.live
}

// Stream exposes source through the loopback media proxy for as long as
// the session lives, and returns the URL the player opens.
func (s *PlayScope) Stream(ctx context.Context, source string, opts media.StreamOptions, vod bool) (string, error) {
	if s.muxed {
		if opts.DASH != nil {
			d := *opts.DASH
			d.ForceMuxedFMP4 = true
			opts.DASH = &d
		}
		if opts.SABR != nil {
			sb := *opts.SABR
			sb.ForceMuxedFMP4, sb.ForceMPEGTS = true, false
			opts.SABR = &sb
		}
	}
	u, release, err := media.ExposeCoreProxy(ctx, source, opts, vod)
	if err != nil {
		return "", err
	}
	if !vod {
		s.markLive()
	}
	s.onRelease(release)
	return u, nil
}

// CachedStream reuses a previously exposed loopback proxy URL for cacheKey
// within the same PlayScope so cumulative stream polls do not allocate
// duplicate proxy routes or alter segment URLs across polls.
func (s *PlayScope) CachedStream(ctx context.Context, cacheKey, source string, opts media.StreamOptions, vod bool) (string, error) {
	if cacheKey != "" {
		s.mu.Lock()
		if !s.released && s.streams != nil {
			if existing, ok := s.streams[cacheKey]; ok {
				s.mu.Unlock()
				return existing, nil
			}
		}
		s.mu.Unlock()
	}
	u, err := s.Stream(ctx, source, opts, vod)
	if err != nil {
		return "", err
	}
	if cacheKey != "" {
		s.mu.Lock()
		if !s.released {
			if s.streams == nil {
				s.streams = make(map[string]string)
			}
			if existing, ok := s.streams[cacheKey]; ok {
				s.mu.Unlock()
				return existing, nil
			}
			s.streams[cacheKey] = u
		}
		s.mu.Unlock()
	}
	return u, nil
}

// Subtitle registers a subtitle track whose text fetch gives (WebVTT or
// SRT, as format says) and returns its URL.
func (s *PlayScope) Subtitle(format string, fetch func(ctx context.Context) (string, error)) string {
	id := randHex(8)
	s.e.mu.Lock()
	if s.e.subtitles == nil {
		s.e.subtitles = map[string]subtitleEntry{}
	}
	s.e.subtitles[id] = subtitleEntry{scope: s, format: format, fetch: fetch}
	s.e.mu.Unlock()
	s.onRelease(func() {
		s.e.mu.Lock()
		delete(s.e.subtitles, id)
		s.e.mu.Unlock()
	})
	q := url.Values{"id": {id}, "token": {s.e.token}}
	return s.e.apiBase + "/api/v1/subtitle?" + q.Encode()
}

// OnRelease runs f when the session ends (a live room's poller, a
// download's cancel).
func (s *PlayScope) onRelease(f func()) {
	s.mu.Lock()
	if s.released {
		s.mu.Unlock()
		f()
		return
	}
	s.releases = append(s.releases, f)
	s.mu.Unlock()
}

// OnRelease is onRelease for the modes.
func (s *PlayScope) OnRelease(f func()) { s.onRelease(f) }

func (s *PlayScope) release() {
	s.mu.Lock()
	fs := s.releases
	s.releases, s.streams, s.released = nil, nil, true
	s.mu.Unlock()
	for _, f := range fs {
		f()
	}
}

func randHex(n int) string {
	b := make([]byte, n)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b)
}

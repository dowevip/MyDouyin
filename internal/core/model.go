package core

import (
	"encoding/json"
	"time"

	"douyin/internal/bili"
	"douyin/internal/comic"
	"douyin/internal/media"
	"douyin/internal/plugin"
)

// Wire JSON types shared with tv/android (Models.kt), verified by
// internal/core/contract_test.go and ContractJsonTest.kt.

type Mode string

const (
	ModeTVBox    Mode = "tvbox"
	ModeBili     Mode = "bili"
	ModeHongguo  Mode = "hongguo"
	ModeRenren   Mode = "renren"
	ModeYouTube  Mode = "youtube"
	ModeDouyin   Mode = "douyin"
	ModeTikTok   Mode = "tiktok"
	ModeLive     Mode = "live"
	ModeFanqie   Mode = "fanqie"
	ModeXimalaya Mode = "ximalaya"
	ModeWeread   Mode = "weread"
	ModeDongpian Mode = "dongpian"
)

// builtinModes are the 10 compiled-in Go modes before dynamic plugins.
var builtinModes = []Mode{ModeTVBox, ModeBili, ModeHongguo, ModeRenren, ModeYouTube, ModeDouyin, ModeTikTok, ModeLive, ModeFanqie, ModeXimalaya}

// AllModes is the default mode order (built-ins plus built-in dongpian plugin).
var AllModes = []Mode{ModeTVBox, ModeBili, ModeHongguo, ModeRenren, ModeYouTube, ModeDouyin, ModeTikTok, ModeLive, ModeFanqie, ModeXimalaya, ModeWeread, ModeDongpian}

// modes is the default mode list; each Core instance maintains its own dynamic list.
var modes = AllModes

func parseModeIn(s string, list []Mode) (Mode, bool) {
	for _, m := range list {
		if string(m) == s {
			return m, true
		}
	}
	return "", false
}

func parseMode(s string) (Mode, bool) {
	return parseModeIn(s, AllModes)
}

type ModeInfo struct {
	ID           Mode     `json:"id"`
	Name         string   `json:"name"`
	Label        string   `json:"label"`
	Group        string   `json:"group,omitempty"`
	AccentColor  string   `json:"accentColor"`
	IsVertical   bool     `json:"isVertical"`
	Ready        bool     `json:"ready"`
	SignedIn     bool     `json:"signedIn"`
	NeedsLogin   bool     `json:"needsLogin"`
	NeedsProxy   bool     `json:"needsProxy"`
	Capabilities []string `json:"capabilities,omitempty"`
	IconURL      string   `json:"iconUrl,omitempty"`
	IsPlugin     bool     `json:"isPlugin,omitempty"`
	Layout       string   `json:"layout,omitempty"` // plugin.Manifest.Layout, e.g. "waterfall"
	// Player is how the plugin asks for its works to be played.
	Player plugin.PlayerSpec `json:"player,omitzero"`
	// WebLogins are the login pages a client can show for the mode.
	WebLogins []WebLogin `json:"webLogins,omitempty"`
	// QRLogins are a mode's QR logins when it has one per site; AuthState.CanQR tells of the others'.
	QRLogins []QRLogin `json:"qrLogins,omitempty"`
}

// Aspect is a card's shape.
const (
	Aspect16x9 = "16:9"
	Aspect2x3  = "2:3"
	Aspect3x4  = "3:4"
	Aspect9x16 = "9:16"
)

type MediaCard struct {
	Source        Mode           `json:"source"`
	ID            string         `json:"id"`
	Title         string         `json:"title"`
	Subtitle      string         `json:"subtitle"`
	Author        string         `json:"author"`
	AuthorID      string         `json:"authorId"`
	Cover         string         `json:"cover"`
	CoverFormat   string         `json:"coverFormat"`
	Aspect        string         `json:"aspect"`
	Badge         string         `json:"badge"`
	Score         string         `json:"score"`
	DurationSec   int            `json:"durationSec"`
	ProgressSec   int            `json:"progressSec"`
	Episode       int            `json:"episode"`
	TotalEpisodes int            `json:"totalEpisodes"`
	Ref           int64          `json:"ref"`
	IsLive        bool           `json:"isLive"`
	IsVertical    bool           `json:"isVertical"`
	WatchedAt     *time.Time     `json:"watchedAt"`
	Extra         map[string]any `json:"extra"`
}

type ChannelTab struct {
	ID    string `json:"id"`
	Title string `json:"title"`
	Kind  string `json:"kind"` // shelves grid short_feed live mine sources disk
}

type FilterOption struct {
	Value string `json:"value"`
	Label string `json:"label"`
}

type FilterGroup struct {
	Key     string         `json:"key"`
	Label   string         `json:"label"`
	Options []FilterOption `json:"options"`
}

const (
	ShelfHero  = "hero"
	ShelfTop10 = "top10"
)

type Shelf struct {
	ID    string `json:"id"`
	Title string `json:"title"`
	// Type is how a plugin's home asks for the section to show: ShelfHero
	// for the banner on top, ShelfTop10 for a ranked rail (#1828). A client
	// that does not know it shows a plain shelf.
	Type    string      `json:"type,omitempty"`
	Aspect  string      `json:"aspect"`
	Items   []MediaCard `json:"items"`
	HasMore bool        `json:"hasMore"`
	Cursor  string      `json:"cursor"`
}

type FeedPage struct {
	Hero       *MediaCard    `json:"hero"`
	Shelves    []Shelf       `json:"shelves"`
	Items      []MediaCard   `json:"items"`
	Filters    []FilterGroup `json:"filters"`
	NextCursor string        `json:"nextCursor"`
	HasMore    bool          `json:"hasMore"`
	// PrevCursor reads the items before Items, in a list opened part way down:
	// 抖音's author:<id> with the filter at=<video id> (#1390). "" at the top.
	PrevCursor string `json:"prevCursor,omitempty"`
	// ItemsError is why Items did not come when the Hero did: 抖音's and TikTok's author:<id>.
	// Empty Items without it are all there are.
	ItemsError *Error `json:"itemsError,omitempty"`
}

type Episode struct {
	Index       int            `json:"index"`
	ID          string         `json:"id"`
	Title       string         `json:"title"`
	Ref         int64          `json:"ref"`
	DurationSec int            `json:"durationSec"`
	URL         string         `json:"url"`
	Extra       map[string]any `json:"extra"`
	// Watched marks an episode played through (#773): 红果's and a plugin's (#1432).
	Watched bool `json:"watched,omitempty"`
	// Locked marks an episode a plugin lists but cannot play yet, and Note
	// says why (#1830).
	Locked bool   `json:"locked,omitempty"`
	Note   string `json:"note,omitempty"`
}

type Route struct {
	ID       string    `json:"id"`
	Name     string    `json:"name"`
	Episodes []Episode `json:"episodes"`
}

type Detail struct {
	PostBody           *bili.PostBody `json:"postBody,omitempty"`
	Card               MediaCard      `json:"card"`
	Description        string         `json:"description"`
	Tags               []string       `json:"tags"`
	Year               string         `json:"year"`
	Area               string         `json:"area"`
	Actors             []string       `json:"actors"`
	Cast               []CastPerson   `json:"cast,omitempty"` // 红果's whole cast, where Actors has two of them (#1817)
	Routes             []Route        `json:"routes"`
	ResumeRouteID      string         `json:"resumeRouteId"`
	ResumeEpisodeIndex int            `json:"resumeEpisodeIndex"`
	ResumePositionSec  int            `json:"resumePositionSec"`
	Related            []MediaCard    `json:"related"`
	CanCollect         bool           `json:"canCollect"`
	Collected          bool           `json:"collected"`
	CanFollow          bool           `json:"canFollow"`
	Followed           bool           `json:"followed"`
	// Sources are the sites that have the title, when a card names a title
	// several of MyTV's sites have (#1411); Notice says why none of them opened.
	Sources []MediaSource `json:"sources,omitempty"`
	Notice  string        `json:"notice,omitempty"`
}

// CastPerson is someone who made a drama: author:<ID> is the feed of their works.
type CastPerson struct {
	ID     string `json:"id"`
	Name   string `json:"name"`
	Avatar string `json:"avatar,omitempty"`
	Role   string `json:"role,omitempty"`
}

// MediaSource is a title on one site. Its ID is a card id: Detail opens it.
type MediaSource struct {
	ID     string `json:"id"`
	Name   string `json:"name"`
	Note   string `json:"note,omitempty"`
	Active bool   `json:"active"`
}

type Comment struct {
	ID         string         `json:"id"`
	Author     string         `json:"author"`
	Avatar     string         `json:"avatar"`
	Text       string         `json:"text"`
	TimeText   string         `json:"timeText"`
	Location   string         `json:"location,omitempty"`
	ReplyTo    string         `json:"replyTo,omitempty"`
	Score      string         `json:"score,omitempty"`
	LikeCount  int64          `json:"likeCount"`
	Liked      bool           `json:"liked,omitempty"`
	ReplyCount int64          `json:"replyCount"`
	Pinned     bool           `json:"pinned,omitempty"`
	Level      int            `json:"level,omitempty"`
	VIP        bool           `json:"vip,omitempty"`
	IsAuthor   bool           `json:"isAuthor,omitempty"`
	Images     []string       `json:"images,omitempty"`
	Replies    []CommentReply `json:"replies,omitempty"`
	// Segments is Text split into runs a client draws differently (emotes,
	// mentions, links); empty when Text is plain.
	Segments []CommentSegment `json:"segments,omitempty"`
	// Translatable is whether POST /modes/{mode}/comments/translate has
	// anything to do for Text: it is not Chinese already.
	Translatable bool `json:"translatable,omitempty"`
	// ReplyToReplyID names the reply this comment answers, when known; clients
	// use it to nest replies under their parent instead of guessing by name.
	ReplyToReplyID string `json:"replyToReplyId,omitempty"`
}

// CommentSegment is a run of a comment's text. Kind is "text", "emote"
// (Text such as [doge], drawn from URL), "mention" (@name), "url" (a link
// to URL) or "search" (a word the site links to its search). A creator's
// extra["signatureSegments"] is their signature in the same runs, where a
// mention's AuthorID opens the account named as author:<AuthorID>.
type CommentSegment struct {
	Kind     string `json:"kind"`
	Text     string `json:"text"`
	URL      string `json:"url,omitempty"`
	Size     int    `json:"size,omitempty"`
	AuthorID string `json:"authorId,omitempty"`
}

// EmotePackage is a tab of a mode's comment emote panel; in a Text tab
// (kaomoji) the emotes have no picture and are inserted as they read.
type EmotePackage struct {
	ID     string  `json:"id"`
	Title  string  `json:"title"`
	Icon   string  `json:"icon,omitempty"`
	Text   bool    `json:"text,omitempty"`
	Emotes []Emote `json:"emotes"`
}

type Emote struct {
	Text string `json:"text"`
	URL  string `json:"url,omitempty"`
}

// CommentLikeRequest is POST /modes/{mode}/comments/like: comment
// CommentID under the item ID. Reply tells it is a reply in a comment's
// thread, which Douyin likes apart from a top-level comment.
type CommentLikeRequest struct {
	ID        string `json:"id"`
	CommentID string `json:"commentId"`
	Like      bool   `json:"like"`
	Reply     bool   `json:"reply,omitempty"`
}

// CommentTranslation is the body of POST /modes/{mode}/comments/translate,
// comments' or videos' texts, and its answer, each in Chinese: "" for one that
// is Chinese already or that no provider translated.
type CommentTranslation struct {
	Texts []string `json:"texts"`
}

type CommentReply struct {
	ID      string `json:"id,omitempty"`
	Author  string `json:"author"`
	Avatar  string `json:"avatar,omitempty"`
	ReplyTo string `json:"replyTo,omitempty"`
	// ReplyToReplyID names the reply this reply answers, when known.
	ReplyToReplyID string `json:"replyToReplyId,omitempty"`

	Text      string           `json:"text"`
	TimeText  string           `json:"timeText,omitempty"`
	Location  string           `json:"location,omitempty"`
	LikeCount int64            `json:"likeCount,omitempty"`
	Liked     bool             `json:"liked,omitempty"`
	Images    []string         `json:"images,omitempty"`
	Segments  []CommentSegment `json:"segments,omitempty"`
}

type CommentPage struct {
	Items      []Comment `json:"items"`
	NextCursor string    `json:"nextCursor"`
	HasMore    bool      `json:"hasMore"`
	// CanPost is whether POST /modes/{mode}/comments takes a comment here.
	CanPost bool `json:"canPost,omitempty"`
	// CanLike is whether POST /modes/{mode}/comments/like likes these comments
	// and their replies; without it a client shows the count and no button.
	CanLike bool  `json:"canLike,omitempty"`
	Total   int64 `json:"total,omitempty"`
	// SearchWord is what Douyin suggests searching atop a video's comments
	// (大家都在搜), on the first page; "" when it suggests nothing.
	SearchWord string `json:"searchWord,omitempty"`
}

// CommentPostRequest is POST /api/v1/modes/{mode}/comments: a comment on
// video ID, or with ReplyID a reply in that thread (ReplyToReplyID the
// reply it answers).
type CommentPostRequest struct {
	ID             string `json:"id"`
	Text           string `json:"text"`
	ReplyID        string `json:"replyId,omitempty"`
	ReplyToReplyID string `json:"replyToReplyId,omitempty"`
}

type PlayRequest struct {
	Source       Mode   `json:"source"`
	ID           string `json:"id"`
	RouteID      string `json:"routeId"`
	EpisodeIndex int    `json:"episodeIndex"`
	EpisodeID    string `json:"episodeId"`
	Quality      string `json:"quality"`
	AudioQuality string `json:"audioQuality,omitempty"`
	// AudioTrack is the language track to play (an AudioTracks ID); "" is
	// the original one.
	AudioTrack string         `json:"audioTrack,omitempty"`
	Extra      map[string]any `json:"extra"`
	// KeepLive keeps the older live sessions playing beside this live one
	// (a live grid) instead of releasing them.
	KeepLive bool `json:"keepLive,omitempty"`
	// LivePreview plays a feed room without room chat or recording a live visit.
	LivePreview bool `json:"livePreview,omitempty"`
	// MaxHeight caps a video's quality at this many lines when Quality names
	// none (a phone on mobile data, #875); 0 leaves the mode's pick.
	MaxHeight int `json:"maxHeight,omitempty"`
	// WantQuality is the label of the quality to start in when Quality names
	// none, live rooms too: the one so labelled, else the finest no finer
	// than it (#1577).
	WantQuality string `json:"wantQuality,omitempty"`
}

type Quality struct {
	ID     string `json:"id"`
	Label  string `json:"label"`
	Active bool   `json:"active"`
}

type RouteRef struct {
	ID     string `json:"id"`
	Name   string `json:"name"`
	Active bool   `json:"active"`
	// Episode is the playing video's number in a 抖音 合集 it is not played
	// from, 0 where Douyin gives none (#1687).
	Episode int `json:"episode,omitempty"`
	// Episodes lists an inactive route a client shows on its own, as Bili's
	// 合集 beside 选集; the active route's are PlaySession.Episodes.
	Episodes []Episode `json:"episodes,omitempty"`
}

type Subtitle struct {
	ID        string `json:"id"`
	Label     string `json:"label"`
	Lang      string `json:"lang"`
	URL       string `json:"url"`
	Format    string `json:"format"` // vtt srt
	Bilingual bool   `json:"bilingual"`
}

type DanmakuInfo struct {
	Supported  bool   `json:"supported"`
	Mode       string `json:"mode"` // vod live
	Endpoint   string `json:"endpoint"`
	WSEndpoint string `json:"wsEndpoint"`
}

type PlayActions struct {
	CanLike       bool  `json:"canLike"`
	Liked         bool  `json:"liked"`
	CanCollect    bool  `json:"canCollect"`
	Collected     bool  `json:"collected"`
	CanFollow     bool  `json:"canFollow"`
	Followed      bool  `json:"followed"`
	Coined        bool  `json:"coined,omitempty"`
	LikeCount     int64 `json:"likeCount"`
	CoinCount     int64 `json:"coinCount,omitempty"`
	FavoriteCount int64 `json:"favoriteCount,omitempty"`
	ShareCount    int64 `json:"shareCount,omitempty"`
	CommentCount  int64 `json:"commentCount"`
}

type Chapter struct {
	Title    string `json:"title"`
	StartSec int    `json:"startSec"`
	EndSec   int    `json:"endSec"`
	Cover    string `json:"cover,omitempty"`
}

type PlaySession struct {
	SessionID           string            `json:"sessionId"`
	Source              Mode              `json:"source"`
	ID                  string            `json:"id"`
	Title               string            `json:"title"`
	Subtitle            string            `json:"subtitle"`
	Author              string            `json:"author"`
	AuthorID            string            `json:"authorId,omitempty"`
	AuthorToken         string            `json:"authorToken,omitempty"` // a plugin's site asks for it to open the author's page
	AuthorAvatar        string            `json:"authorAvatar,omitempty"`
	Cover               string            `json:"cover"`
	Description         string            `json:"description,omitempty"` // the uploader's description (Bili videos)
	PubTime             string            `json:"pubTime,omitempty"`     // the day a short video was posted, as 2026-12-13
	PublishedAt         int64             `json:"publishedAt,omitempty"` // when it was posted, in Unix seconds; 0 where the site gave no time
	IPLabel             string            `json:"ipLabel,omitempty"`     // the region it was posted from, as 广东, where the site names one
	AINotice            string            `json:"aiNotice,omitempty"`    // 抖音's words that AI made it or may have, as 作者声明：内容由 AI 生成
	IsLive              bool              `json:"isLive"`
	LiveDVR             bool              `json:"liveDvr,omitempty"` // the live stream's playlist holds its past, to seek in
	IsVertical          bool              `json:"isVertical"`
	AspectRatio         float64           `json:"aspectRatio"`
	StreamURL           string            `json:"streamUrl"`
	StreamType          string            `json:"streamType"`               // hls dash progressive
	WebURL              string            `json:"webUrl,omitempty"`         // a live room's page on its site, to share
	StreamHost          string            `json:"streamHost,omitempty"`     // the CDN node a live stream comes from, which StreamURL, on this device, does not say
	StreamProtocol      string            `json:"streamProtocol,omitempty"` // flv or hls, as that node sends it
	VideoCodec          string            `json:"videoCodec,omitempty"`
	Headers             map[string]string `json:"headers"`
	AudioURL            string            `json:"audioUrl"`
	VolumeGain          float64           `json:"volumeGain,omitempty"`
	DurationSec         int               `json:"durationSec"`
	ResumePositionSec   int               `json:"resumePositionSec"`
	SkipIntroSec        int               `json:"skipIntroSec"`
	SkipOutroSec        int               `json:"skipOutroSec"`
	CanSetSkip          bool              `json:"canSetSkip,omitempty"` // the user sets the two for the title (POST /modes/{mode}/skip)
	Qualities           []Quality         `json:"qualities"`
	AudioQualities      []Quality         `json:"audioQualities,omitempty"`
	AudioTracks         []Quality         `json:"audioTracks,omitempty"` // a dubbed video's languages, when it has more than one
	Routes              []RouteRef        `json:"routes"`
	Episodes            []Episode         `json:"episodes"`
	CurrentEpisodeIndex int               `json:"currentEpisodeIndex"`
	Chapters            []Chapter         `json:"chapters,omitempty"`
	Subtitles           []Subtitle        `json:"subtitles"`
	Danmaku             DanmakuInfo       `json:"danmaku"`
	Actions             PlayActions       `json:"actions"`
	NextCard            *MediaCard        `json:"nextCard"`
	// SeekPreviewEndpoint is where the frames shown over the progress bar
	// while seeking come from (GET, a SeekPreview), "" when there are none.
	SeekPreviewEndpoint string `json:"seekPreviewEndpoint,omitempty"`
	// LiveGuestsEndpoint is where who is on mic in the live room comes from
	// (GET, LiveGuests), "" on a platform that does not tell (#1973).
	LiveGuestsEndpoint string `json:"liveGuestsEndpoint,omitempty"`
	// SkipSegments are the stretches the SponsorBlock community marked
	// (YouTube, and B站 with 空降助手 on, #1140), for clients to skip, offer or
	// color by Category.
	SkipSegments []SkipSegment `json:"skipSegments,omitempty"`
	// Drama is what a drama's player shows beside its title (红果): which
	// season of how many, and its score; its 追剧 count and state are
	// Actions.FavoriteCount and Actions.Collected (#1122).
	Drama *DramaInfo `json:"drama,omitempty"`
	// Photos are a 图文 post's pictures, for a client that shows them
	// (photosHeader); StreamURL is then the music under them (#1388).
	Photos []SessionPhoto `json:"photos,omitempty"`
}

// SessionPhoto is one picture of a 图文 post, its size 0 where unknown.
type SessionPhoto struct {
	URL    string `json:"url"`
	Width  int    `json:"width"`
	Height int    `json:"height"`
	// LiveURL is a 实况 picture's clip, a silent MP4 of LiveMs, for as long
	// as the session lives; "" for a picture that is still (#1761).
	LiveURL string `json:"liveUrl,omitempty"`
	LiveMs  int    `json:"liveMs,omitempty"`
}

// DramaInfo is a drama's place among its seasons, SeasonCount 0 for one of
// a single season, and its score, "" when it has none. A plugin's session with
// one is a short drama's, for the drama player 红果 has (#1825).
type DramaInfo struct {
	SeasonNumber int    `json:"seasonNumber,omitempty"`
	SeasonCount  int    `json:"seasonCount,omitempty"`
	Score        string `json:"score,omitempty"`
	// Producer is the drama's 出品方 when it has an account (#1826).
	Producer *CastPerson `json:"producer,omitempty"`
}

// SkipSegment is a stretch of a video: Action is skip or mute over
// StartSec..EndSec, poi a highlight at StartSec, full the whole video.
// Category is SponsorBlock's: sponsor, selfpromo, interaction, intro,
// outro, preview, music_offtopic, poi_highlight, filler, exclusive_access.
type SkipSegment struct {
	ID       string  `json:"id"`
	Category string  `json:"category"`
	Action   string  `json:"action"`
	StartSec float64 `json:"startSec"`
	EndSec   float64 `json:"endSec"`
}

// SeekPreview is a video's seek preview: Count small frames of Width×Height
// pixels laid out Cols×Rows to a sprite sheet, the sheets at Sheets in order.
// The frame for a moment is the last of TimesMs at or before it, or with
// TimesMs empty the one every IntervalMs. Count is 0 when there are none.
type SeekPreview struct {
	Sheets     []string `json:"sheets"`
	Count      int      `json:"count"`
	Cols       int      `json:"cols"`
	Rows       int      `json:"rows"`
	Width      int      `json:"width"`
	Height     int      `json:"height"`
	IntervalMs int64    `json:"intervalMs,omitempty"`
	TimesMs    []int64  `json:"timesMs,omitempty"`
}

// seekPreviewOf is f's frames with each sheet at proxied(url); nil when f is.
func seekPreviewOf(f *media.Frames, proxied func(string) string) *SeekPreview {
	if f == nil || f.N <= 0 {
		return nil
	}
	p := &SeekPreview{Count: f.N, Cols: f.Cols, Rows: f.Rows, Width: f.W, Height: f.H,
		IntervalMs: f.Interval.Milliseconds(), Sheets: make([]string, len(f.URLs))}
	for i, u := range f.URLs {
		p.Sheets[i] = proxied(u)
	}
	if len(f.Times) > 0 {
		p.TimesMs = make([]int64, len(f.Times))
		for i, t := range f.Times {
			p.TimesMs[i] = t.Milliseconds()
		}
	}
	return p
}

// Send the stream gain even when normalization is off so the client can toggle it mid-playback.
func (s *PlaySession) setVolumeGain(meta media.LoudnessMeta) {
	if !s.IsLive && meta.Valid {
		s.VolumeGain = media.MetadataGainLinear(meta, media.LoudnessTargetLUFS, media.LoudnessPCMMaxBoostDB, media.LoudnessPCMMaxCutDB)
	}
}

// ProgressReport is POST /api/v1/play/progress.
type ProgressReport struct {
	SessionID    string    `json:"sessionId"`
	Source       Mode      `json:"source"`
	ID           string    `json:"id"`
	EpisodeIndex int       `json:"episodeIndex"`
	EpisodeID    string    `json:"episodeId,omitempty"`
	Ref          int64     `json:"ref"`
	PositionSec  int       `json:"positionSec"`
	DurationSec  int       `json:"durationSec"`
	Finished     bool      `json:"finished"`
	Flush        bool      `json:"flush,omitempty"`
	Card         MediaCard `json:"card"`
}

// Interaction is POST /api/v1/play/interact.
type Interaction struct {
	Source   Mode   `json:"source"`
	ID       string `json:"id"`
	AuthorID string `json:"authorId"`
	Action   string `json:"action"` // like collect follow coin triple dislike
	On       bool   `json:"on"`
	// FolderID names the CollectFolder a collect goes to; "" is the mode's default.
	FolderID string `json:"folderId,omitempty"`
}

type DanmakuItem struct {
	TimeSec float64 `json:"timeSec"`
	Text    string  `json:"text"`
	Color   string  `json:"color"`
	Mode    int     `json:"mode"` // 1 scroll, 4 bottom, 5 top
	Size    int     `json:"size"`
	User    string  `json:"user,omitempty"`
	Badge   string  `json:"badge,omitempty"`
}

type SearchSection struct {
	Source    Mode        `json:"source"`
	Kind      string      `json:"kind,omitempty"`
	Label     string      `json:"label"`
	Items     []MediaCard `json:"items"`
	Error     string      `json:"error"`
	ErrorCode string      `json:"errorCode,omitempty"`
	// Verify is an Error's, with ErrorCode need_verify (#1748).
	Verify *VerifyChallenge `json:"verify,omitempty"`
	// NextCursor pages a single-mode search; "" when there is no more.
	NextCursor string `json:"nextCursor,omitempty"`
	// RestCursor fetches the search's other sections, which a client that asked
	// with staged=1 gets after these (#1690).
	RestCursor   string   `json:"restCursor,omitempty"`
	LocalType3   []string `json:"localType3,omitempty"`
	SkippedType3 []string `json:"skippedType3,omitempty"`
	// Filters are what a single-mode search can be narrowed by, as a feed's
	// are: the search's filter parameter ("sort=views&type=video") picks
	// an option of each group.
	Filters []FilterGroup `json:"filters,omitempty"`
}

type QRStart struct {
	SessionID       string `json:"sessionId"`
	QRURL           string `json:"qrUrl"`
	UserCode        string `json:"userCode"`
	VerificationURL string `json:"verificationUrl"`
	ExpiresInSec    int    `json:"expiresInSec"`
	PollIntervalSec int    `json:"pollIntervalSec,omitempty"`
	Hint            string `json:"hint"`
}

// QR poll statuses.
const (
	QRWaiting   = "waiting"
	QRScanned   = "scanned"
	QRConfirmed = "confirmed"
	QRExpired   = "expired"
	QRFailed    = "failed"
)

type QRPoll struct {
	QRURL    string `json:"qrUrl,omitempty"`
	SlowDown bool   `json:"slowDown,omitempty"`
	Status   string `json:"status"`
	Account  string `json:"account"`
	Message  string `json:"message"`
}

type AuthState struct {
	SignedIn bool   `json:"signedIn"`
	Account  string `json:"account"`
	CanQR    bool   `json:"canQr"`
	// CanImport is whether POST /auth/{mode}/import takes cookies.
	CanImport bool `json:"canImport"`
	// MultiAccount is whether the mode keeps several logins
	// (GET /auth/{mode}/accounts); a QR login while signed in adds one.
	MultiAccount bool `json:"multiAccount,omitempty"`
}

// SavedAccount is one login a mode keeps (GET /auth/{mode}/accounts).
type SavedAccount struct {
	ID     string `json:"id"`
	Name   string `json:"name"`
	Handle string `json:"handle,omitempty"`
	Avatar string `json:"avatar,omitempty"`
	Active bool   `json:"active"`
}

// DownloadRequest is POST /api/v1/downloads: what to play, as a PlayRequest
// names it, and the card to show while it saves.
type DownloadRequest struct {
	Source       Mode   `json:"source"`
	ID           string `json:"id"`
	Title        string `json:"title"`
	Subtitle     string `json:"subtitle"`
	Author       string `json:"author"`
	Cover        string `json:"cover"`
	Aspect       string `json:"aspect"`
	RouteID      string `json:"routeId"`
	EpisodeIndex int    `json:"episodeIndex"`
	EpisodeID    string `json:"episodeId"`
	Quality      string `json:"quality"`
	AudioQuality string `json:"audioQuality"`
}

// Download statuses.
const (
	DownloadQueued      = "queued"
	DownloadDownloading = "downloading"
	DownloadCompleted   = "completed"
	DownloadFailed      = "failed"
	DownloadCanceled    = "canceled"
)

// DownloadItem is one offline download. FileURL plays it: a single file, or
// with StreamType "hls" a local playlist.
type DownloadItem struct {
	JobID        string  `json:"jobId"`
	Source       Mode    `json:"source"`
	ID           string  `json:"id"`
	Title        string  `json:"title"`
	Subtitle     string  `json:"subtitle"`
	Author       string  `json:"author"`
	Cover        string  `json:"cover"`
	Aspect       string  `json:"aspect"`
	EpisodeIndex int     `json:"episodeIndex"`
	EpisodeID    string  `json:"episodeId"`
	Quality      string  `json:"quality"`
	MediaType    string  `json:"mediaType"`  // video audio comic
	StreamType   string  `json:"streamType"` // progressive hls
	Status       string  `json:"status"`
	Progress     float64 `json:"progress"`
	BytesDone    int64   `json:"bytesDone"`
	BytesTotal   int64   `json:"bytesTotal"`
	FilePath     string  `json:"filePath"`
	FileURL      string  `json:"fileUrl"`
	// DanmakuEndpoint serves the danmaku saved with the file, as a
	// session's DanmakuInfo.Endpoint does; "" when there are none.
	DanmakuEndpoint string `json:"danmakuEndpoint"`
	// TotalEpisodes counts the title's episodes, downloaded or not; 0 unknown.
	TotalEpisodes int `json:"totalEpisodes"`
	// PositionSec is where the episode was left, 0 at its start or once
	// Watched, that is played through.
	PositionSec int  `json:"positionSec"`
	DurationSec int  `json:"durationSec"`
	Watched     bool `json:"watched"`
	// SkipIntroSec, SkipOutroSec and CanSetSkip are a PlaySession's.
	SkipIntroSec int    `json:"skipIntroSec"`
	SkipOutroSec int    `json:"skipOutroSec"`
	CanSetSkip   bool   `json:"canSetSkip,omitempty"`
	Error        string `json:"error"`
	CreatedAt    string `json:"createdAt"`
	UpdatedAt    string `json:"updatedAt"`
}

type DownloadList struct {
	Items []DownloadItem `json:"items"`
}

// Event is one frame of WS /api/v1/events.
type Event struct {
	Type    string `json:"type"`
	Payload any    `json:"payload"`
}

// bridgeRequest and bridgeReply are WS /api/v1/native/bridge frames.
type bridgeRequest struct {
	ID     string `json:"id"`
	Method string `json:"method"`
	Params any    `json:"params"`
}

type bridgeReply struct {
	ID     string          `json:"id"`
	Result json.RawMessage `json:"result"`
	Error  string          `json:"error"`
}

// ComicPageWire is one image page in a comic chapter served over
// GET /api/v1/modes/{mode}/comic/chapter.
type ComicPageWire struct {
	Index  int    `json:"index"`
	URL    string `json:"url"`
	Width  int    `json:"width,omitempty"`
	Height int    `json:"height,omitempty"`
}

// ComicChapterWire is the response of GET /api/v1/modes/{mode}/comic/chapter.
type ComicChapterWire struct {
	BookID    string          `json:"bookId"`
	BookTitle string          `json:"bookTitle,omitempty"`
	ChapterID string          `json:"chapterId"`
	Title     string          `json:"title"`
	Index     int             `json:"index"`
	Total     int             `json:"total"`
	PrevID    string          `json:"prevId,omitempty"`
	NextID    string          `json:"nextId,omitempty"`
	PageIndex int             `json:"pageIndex,omitempty"`
	Pages     []ComicPageWire `json:"pages"`
}

// ComicProgressWire is the body of POST /api/v1/modes/{mode}/comic/progress.
type ComicProgressWire struct {
	BookID         string  `json:"bookId"`
	ChapterID      string  `json:"chapterId"`
	ChapterTitle   string  `json:"chapterTitle,omitempty"`
	ChapterIndex   int     `json:"chapterIndex,omitempty"`
	PageIndex      int     `json:"pageIndex,omitempty"`
	TotalPages     int     `json:"totalPages,omitempty"`
	ScrollFraction float64 `json:"scrollFraction,omitempty"`
}

// ComicSourcesWire is the response of GET /api/v1/modes/{mode}/comic/sources.
type ComicSourcesWire struct {
	Repos   []comic.RepoSubscription `json:"repos"`
	Sources []comic.SourceMeta       `json:"sources"`
}

// ComicShelfWire is the response of GET /api/v1/modes/{mode}/comic/shelf and
// POST /api/v1/modes/{mode}/comic/shelf/check-updates.
type ComicShelfWire struct {
	Items []comic.ShelfEntry `json:"items"`
}

// ComicPromptsWire is the response of GET /api/v1/modes/{mode}/comic/prompts.
type ComicPromptsWire struct {
	Prompts []comic.PromptRequest `json:"prompts"`
	Notices []comic.PromptNotice  `json:"notices"`
}

type PluginSettingListItemWire struct {
	ID        string `json:"id"`
	Title     string `json:"title"`
	Subtitle  string `json:"subtitle,omitempty"`
	Badge     string `json:"badge,omitempty"`
	Enabled   bool   `json:"enabled,omitempty"`
	HasToggle bool   `json:"hasToggle,omitempty"`
	Removable bool   `json:"removable,omitempty"`
}

type PluginSettingFieldWire struct {
	Key         string                      `json:"key"`
	Kind        string                      `json:"kind"`
	Label       string                      `json:"label"`
	Description string                      `json:"description,omitempty"`
	Placeholder string                      `json:"placeholder,omitempty"`
	Value       string                      `json:"value,omitempty"`
	HasSecret   bool                        `json:"hasSecret,omitempty"`
	Badge       string                      `json:"badge,omitempty"`
	BoolValue   bool                        `json:"boolValue,omitempty"`
	Options     []FilterOption              `json:"options,omitempty"`
	ActionID    string                      `json:"actionId,omitempty"`
	ButtonLabel string                      `json:"buttonLabel,omitempty"`
	Items       []PluginSettingListItemWire `json:"items,omitempty"`
}

type PluginSettingsSectionWire struct {
	ID          string                   `json:"id,omitempty"`
	Title       string                   `json:"title"`
	Description string                   `json:"description,omitempty"`
	Fields      []PluginSettingFieldWire `json:"fields"`
}

type PluginSettingsWire struct {
	Title      string                      `json:"title,omitempty"`
	Status     string                      `json:"status,omitempty"`
	StatusTone string                      `json:"statusTone,omitempty"`
	Sections   []PluginSettingsSectionWire `json:"sections"`
}

type PluginSettingActionRequest struct {
	ActionID string            `json:"actionId"`
	Payload  map[string]string `json:"payload,omitempty"`
}

type PluginSettingActionResultWire struct {
	Message string              `json:"message,omitempty"`
	Reload  bool                `json:"reload,omitempty"`
	Schema  *PluginSettingsWire `json:"schema,omitempty"`
}

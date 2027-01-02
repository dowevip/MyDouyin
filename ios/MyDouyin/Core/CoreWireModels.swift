import Foundation

// Wire JSON types of the Go core's loopback API (internal/core/model.go and the
// handlers in internal/core/server.go). Field names match the Go json tags one
// for one; CoreContractTests decodes internal/core/testdata/contract_fixtures.json
// into these types, so a renamed Go field fails the iOS tests.
//
// Go writes a nil slice or map as `null` and drops `omitempty` fields, so every
// field that can arrive empty is @Lenient: `null` or a missing key decodes as
// the type's empty value.

// MARK: - Lenient decoding

protocol WireDefaultable: Codable, Hashable {
    init()
}

extension String: WireDefaultable {}
extension Int: WireDefaultable {}
extension Int64: WireDefaultable {}
extension Double: WireDefaultable {}
extension Bool: WireDefaultable {}
extension Array: WireDefaultable where Element: Codable & Hashable {}
extension Dictionary: WireDefaultable where Key == String, Value: Codable & Hashable {}

/// A field that decodes `null` or a missing key as its type's empty value.
@propertyWrapper
struct Lenient<Value: WireDefaultable & Sendable>: Codable, Sendable, Hashable {
    var wrappedValue: Value

    init(wrappedValue: Value) {
        self.wrappedValue = wrappedValue
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        wrappedValue = container.decodeNil() ? Value() : try container.decode(Value.self)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(wrappedValue)
    }
}

extension KeyedDecodingContainer {
    func decode<Value: WireDefaultable & Sendable>(_ type: Lenient<Value>.Type, forKey key: Key) throws -> Lenient<Value> {
        try decodeIfPresent(type, forKey: key) ?? Lenient(wrappedValue: Value())
    }
}

/// A switch that is on until turned off: `null` or a missing key decodes as true, where `Lenient` would turn it off.
@propertyWrapper
struct LenientOn: Codable, Sendable, Hashable {
    var wrappedValue: Bool

    init(wrappedValue: Bool) {
        self.wrappedValue = wrappedValue
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        wrappedValue = container.decodeNil() ? true : try container.decode(Bool.self)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(wrappedValue)
    }
}

extension KeyedDecodingContainer {
    func decode(_ type: LenientOn.Type, forKey key: Key) throws -> LenientOn {
        try decodeIfPresent(type, forKey: key) ?? LenientOn(wrappedValue: true)
    }
}

// MARK: - JSON values

/// Any JSON value: `extra` maps, event payloads and bridge params.
enum JSONValue: Codable, Sendable, Hashable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case array([JSONValue])
    case object([String: JSONValue])
    case null

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSONValue].self))
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .double(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }

    var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    var intValue: Int? {
        switch self {
        case .int(let value): return value
        case .double(let value) where value.isFinite: return Int(value)
        case .string(let value): return Int(value)
        default: return nil
        }
    }

    var arrayValue: [JSONValue]? {
        if case .array(let value) = self { return value }
        return nil
    }

    subscript(key: String) -> JSONValue? {
        if case .object(let object) = self { return object[key] }
        return nil
    }
}

// MARK: - Open string enums

/// What an error asks of the app (internal/core/errors.go). Unknown actions decode as themselves.
struct CoreErrorAction: RawRepresentable, WireDefaultable, Sendable, ExpressibleByStringLiteral {
    let rawValue: String

    init(rawValue: String) { self.rawValue = rawValue }
    init() { self.init(rawValue: "none") }
    init(stringLiteral value: String) { self.init(rawValue: value) }

    static let none: CoreErrorAction = "none"
    static let login: CoreErrorAction = "login"
    static let proxy: CoreErrorAction = "proxy"
    static let companion: CoreErrorAction = "companion"
    static let retry: CoreErrorAction = "retry"
}

// MARK: - Errors (internal/core/errors.go)

/// A read the platform held back for its verification (internal/core/errors.go VerifyChallenge).
struct CoreVerifyChallenge: Codable, Sendable, Hashable {
    @Lenient var pageUrl: String = ""
    @Lenient var probeUrl: String = ""
    /// Sign the probe for a page without keys of its own (#1520).
    @Lenient var probeHeaders: [String: String] = [:]
    /// The page would show no captcha, the login being another device's: only signing in here helps (#1704).
    @Lenient var unsigned: Bool = false

    var actionTitle: String { unsigned ? "本机重新登录" : "去验证" }
}

struct CoreErrorDetail: Codable, Sendable, Hashable {
    @Lenient var code: String = ""
    @Lenient var message: String = ""
    @Lenient var action: CoreErrorAction = .none
    var verify: CoreVerifyChallenge? = nil
}

struct CoreErrorEnvelope: Codable, Sendable, Hashable {
    var error: CoreErrorDetail
}

// MARK: - Lifecycle (internal/core/core.go Config and Info)

struct CoreStartConfig: Codable, Sendable, Hashable {
    var deviceId: String
    var deviceName: String
    var appVersion: String
    var platform: String = ""
    var hostVersion: String = ""
    var systemProxy: String = ""
    var enableRemoteWeb: Bool = false
    var apiPort: Int = 0
    var remotePort: Int = 0
    /// Seconds east of UTC: Go cannot read the device's time zone, and would date everything in UTC (#1467).
    var utcOffsetSec: Int = 0
    /// What the core seals its login files with (`CoreRuntime.loginKey`), in base64.
    var secretKey: String = ""
}

/// What `MyDouyinCoreStart` returns: where the API listens and its token.
struct CoreEndpoint: Codable, Sendable, Hashable {
    @Lenient var apiBaseUrl: String = ""
    @Lenient var mediaBaseUrl: String = ""
    @Lenient var remoteWebUrl: String = ""
    @Lenient var token: String = ""
    @Lenient var error: String = ""
}

struct CoreHealth: Codable, Sendable, Hashable {
    @Lenient var ok: Bool = false
    @Lenient var version: String = ""
    @Lenient var remoteWebUrl: String = ""
    @Lenient var companionOnline: Bool = false
}

struct CoreOK: Codable, Sendable, Hashable {
    @Lenient var ok: Bool = false
}

// MARK: - Modes & browsing

/// How a plugin asks for its works to be played (internal/plugin PlayerSpec, #1449); the user's own choice wins.
struct CorePluginPlayer: WireDefaultable, Sendable {
    @Lenient var flow: String = ""
    @Lenient var fit: String = ""
    @Lenient var title: String = ""

    var playsVertically: Bool { flow == "vertical" }
    var hidesTitle: Bool { title == "hidden" }

    /// The scale `fit` names; nil when the plugin leaves it to the settings.
    var scale: VideoScaleOption? {
        switch fit {
        case "cover": return .cropZoom
        case "contain": return .fitCenter
        default: return nil
        }
    }
}

struct CoreModeInfo: Codable, Sendable, Hashable {
    var id: ModeID
    @Lenient var name: String = ""
    @Lenient var label: String = ""
    @Lenient var group: String = ""
    @Lenient var accentColor: String = ""
    @Lenient var isVertical: Bool = false
    @Lenient var ready: Bool = false
    @Lenient var signedIn: Bool = false
    @Lenient var needsLogin: Bool = false
    @Lenient var needsProxy: Bool = false
    @Lenient var capabilities: [String] = []
    @Lenient var iconUrl: String = ""
    @Lenient var isPlugin: Bool = false
    /// A plugin's manifest layout, e.g. "waterfall" for a note community.
    @Lenient var layout: String = ""
    @Lenient var player: CorePluginPlayer = CorePluginPlayer()
    @Lenient var webLogins: [CoreWebLogin] = []
    /// A mode's QR logins when it has one per site (MyLive); `CoreAuthState.canQr` tells of the others'.
    @Lenient var qrLogins: [CoreQRLogin] = []
}

struct CoreQRLogin: Codable, Sendable, Hashable {
    @Lenient var id: String = ""
    @Lenient var title: String = ""
}

/// A site's own login page the app can show, and what tells that someone signed in there
/// (Go `WebLogin`): built-in modes' from the core, a plugin's from its manifest.
struct CoreWebLogin: Codable, Sendable, Hashable {
    /// What the login methods call it; "" is 内置网页登录.
    @Lenient var title: String = ""
    /// Where on the page to sign in, for a site whose login page is its home page, wider than a phone.
    @Lenient var hint: String = ""
    @Lenient var url: String = ""
    /// The site's own, the main one first: only their cookies are read.
    @Lenient var domains: [String] = []
    /// Google, QQ and others the page may go to.
    @Lenient var popupHosts: [String] = []
    /// Any of them means signed in. Without them and `tokenJs` only 完成 imports.
    @Lenient var sessionCookies: [String] = []
    @Lenient var requiredCookies: [String] = []
    /// Visitors get a session cookie too, which the core turns down.
    @Lenient var visitorSession: Bool = false
    /// How long after the session cookie the site goes on writing the others the core needs.
    @Lenient var settleSec: Int = 0
    /// Reads the login of a site that keeps a token in the page's storage, not a cookie; "" while signed out.
    @Lenient var tokenJs: String = ""
    @Lenient var userAgent: String = ""
    /// Shows the page as Safari: Google signs no one in on a page whose browser is not the one it says.
    @Lenient var nativeUserAgent: Bool = false
    /// Goes through the overseas proxy, where one is set.
    @Lenient var proxied: Bool = false
}

struct CoreModesResponse: Codable, Sendable, Hashable {
    @Lenient var modes: [CoreModeInfo] = []
}

struct CoreMediaCard: Codable, Sendable, Hashable {
    var source: ModeID
    var id: String
    @Lenient var title: String = ""
    @Lenient var subtitle: String = ""
    @Lenient var author: String = ""
    @Lenient var authorId: String = ""
    @Lenient var cover: String = ""
    /// "auto" or "heic".
    @Lenient var coverFormat: String = ""
    /// "16:9", "2:3", "3:4" or "9:16".
    @Lenient var aspect: String = ""
    @Lenient var badge: String = ""
    @Lenient var score: String = ""
    @Lenient var durationSec: Int = 0
    @Lenient var progressSec: Int = 0
    @Lenient var episode: Int = 0
    @Lenient var totalEpisodes: Int = 0
    @Lenient var ref: Int64 = 0
    @Lenient var isLive: Bool = false
    @Lenient var isVertical: Bool = false
    /// RFC 3339 time, possibly with fractional seconds; nil when never watched.
    var watchedAt: String? = nil
    @Lenient var extra: [String: JSONValue] = [:]
}

struct CoreChannelTab: Codable, Sendable, Hashable {
    var id: String
    @Lenient var title: String = ""
    /// shelves grid short_feed live mine sources disk
    @Lenient var kind: String = "shelves"
}

struct CoreChannelsResponse: Codable, Sendable, Hashable {
    @Lenient var channels: [CoreChannelTab] = []
    /// 抖音 only: every tab, hidden ones too.
    @Lenient var all: [CoreChannelTab] = []
}

struct CoreFilterOption: Codable, Sendable, Hashable {
    @Lenient var value: String = ""
    @Lenient var label: String = ""
}

struct CoreFilterGroup: Codable, Sendable, Hashable {
    @Lenient var key: String = ""
    @Lenient var label: String = ""
    @Lenient var options: [CoreFilterOption] = []
}

struct CoreShelf: Codable, Sendable, Hashable {
    @Lenient var id: String = ""
    @Lenient var title: String = ""
    @Lenient var aspect: String = ""
    @Lenient var items: [CoreMediaCard] = []
    @Lenient var hasMore: Bool = false
    @Lenient var cursor: String = ""
}

struct CoreFeedPage: Codable, Sendable, Hashable {
    var hero: CoreMediaCard? = nil
    @Lenient var shelves: [CoreShelf] = []
    @Lenient var items: [CoreMediaCard] = []
    @Lenient var filters: [CoreFilterGroup] = []
    @Lenient var nextCursor: String = ""
    @Lenient var hasMore: Bool = false
    /// Reads the items before these, in a list opened part way down.
    @Lenient var prevCursor: String = ""
    /// Why the items did not come when the hero did. Empty items without it are all there are.
    var itemsError: CoreErrorDetail? = nil
}

struct CoreEpisode: Codable, Sendable, Hashable {
    @Lenient var index: Int = 0
    @Lenient var id: String = ""
    @Lenient var title: String = ""
    @Lenient var ref: Int64 = 0
    @Lenient var durationSec: Int = 0
    @Lenient var url: String = ""
    @Lenient var extra: [String: JSONValue] = [:]
}

struct CoreRoute: Codable, Sendable, Hashable {
    @Lenient var id: String = ""
    @Lenient var name: String = ""
    @Lenient var episodes: [CoreEpisode] = []
}

struct CoreDetail: Codable, Sendable, Hashable {
    var card: CoreMediaCard
    @Lenient var description: String = ""
    @Lenient var tags: [String] = []
    @Lenient var year: String = ""
    @Lenient var area: String = ""
    @Lenient var actors: [String] = []
    @Lenient var routes: [CoreRoute] = []
    @Lenient var resumeRouteId: String = ""
    @Lenient var resumeEpisodeIndex: Int = 0
    @Lenient var resumePositionSec: Int = 0
    @Lenient var related: [CoreMediaCard] = []
    @Lenient var canCollect: Bool = false
    @Lenient var collected: Bool = false
    @Lenient var canFollow: Bool = false
    @Lenient var followed: Bool = false
    /// A post's readable body (a Bilibili article or a plugin's photo note); nil for videos.
    var postBody: CorePostBody? = nil
}

/// internal/bili PostBody: a post's title, its blocks in reading order, and the pictures
/// its image blocks index.
struct CorePostBody: Codable, Sendable, Hashable {
    @Lenient var title: String = ""
    @Lenient var blocks: [CorePostBlock] = []
    @Lenient var images: [String] = []
}

struct CorePostBlock: Codable, Sendable, Hashable {
    /// paragraph, heading, quote or image.
    @Lenient var kind: String = ""
    @Lenient var runs: [CorePostRun] = []
    /// Zero-based in `CorePostBody.images`, for an image block.
    @Lenient var imageIndex: Int = 0
    /// Width over height; 0 when unknown.
    @Lenient var ratio: Double = 0
}

struct CorePostRun: Codable, Sendable, Hashable {
    @Lenient var text: String = ""
    @Lenient var url: String = ""
    @Lenient var emoteUrl: String = ""
}

struct CoreCommentReply: Codable, Sendable, Hashable {
    @Lenient var id: String = ""
    @Lenient var author: String = ""
    @Lenient var avatar: String = ""
    @Lenient var replyTo: String = ""
    @Lenient var replyToReplyId: String = ""
    @Lenient var text: String = ""
    @Lenient var timeText: String = ""
    @Lenient var location: String = ""
    @Lenient var likeCount: Int64 = 0
    @Lenient var liked: Bool = false
    @Lenient var images: [String] = []
    @Lenient var segments: [CoreCommentSegment] = []
    @Lenient var translatable: Bool = false
}

/// A run of a comment's text (internal/core/model.go CommentSegment).
struct CoreCommentSegment: Codable, Sendable, Hashable {
    @Lenient var kind: String = ""
    @Lenient var text: String = ""
    @Lenient var url: String = ""
    @Lenient var size: Int = 0
}

struct CoreComment: Codable, Sendable, Hashable {
    @Lenient var id: String = ""
    @Lenient var author: String = ""
    @Lenient var avatar: String = ""
    @Lenient var text: String = ""
    @Lenient var timeText: String = ""
    @Lenient var location: String = ""
    @Lenient var replyTo: String = ""
    @Lenient var replyToReplyId: String = ""
    @Lenient var score: String = ""
    @Lenient var likeCount: Int64 = 0
    @Lenient var liked: Bool = false
    @Lenient var replyCount: Int64 = 0
    @Lenient var pinned: Bool = false
    @Lenient var level: Int = 0
    @Lenient var vip: Bool = false
    @Lenient var isAuthor: Bool = false
    @Lenient var images: [String] = []
    @Lenient var replies: [CoreCommentReply] = []
    @Lenient var segments: [CoreCommentSegment] = []
    /// Whether POST /api/v1/modes/{mode}/comments/translate has anything to do for `text`.
    @Lenient var translatable: Bool = false
}

struct CoreCommentPage: Codable, Sendable, Hashable {
    @Lenient var items: [CoreComment] = []
    @Lenient var nextCursor: String = ""
    @Lenient var hasMore: Bool = false
    /// The signed-in account may post here (POST /api/v1/modes/{mode}/comments).
    @Lenient var canPost: Bool = false
    /// Whether POST /api/v1/modes/{mode}/comments/like likes these comments and their replies.
    @Lenient var canLike: Bool = false
    @Lenient var total: Int64 = 0
    /// Douyin's 大家都在搜 for the video, on the first page (#1683).
    @Lenient var searchWord: String = ""
}

/// POST /api/v1/modes/{mode}/comments: a top-level comment, or a reply under `replyId`.
struct CoreCommentPostRequest: Encodable, Sendable, Hashable {
    var id: String
    var text: String
    var replyId: String?
    var replyToReplyId: String?
}

/// POST /api/v1/modes/{mode}/comments/like.
struct CoreCommentLikeRequest: Encodable, Sendable, Hashable {
    var id: String
    var commentId: String
    var like: Bool
    /// A reply in a comment's thread, not a top-level comment.
    var reply: Bool
}

struct CoreCommentLikeResult: Codable, Sendable, Hashable {
    @Lenient var liked: Bool = false
}

/// POST /api/v1/modes/{mode}/comments/translate: texts, answered in Chinese, "" for one that is already or could not be.
struct CoreCommentTranslation: Codable, Sendable, Hashable {
    var texts: [String]
}

/// POST /api/v1/live/follows: a room link, share text or room number to follow (#1111).
struct CoreLiveFollowRequest: Codable, Sendable, Hashable {
    var input: String
}

/// What importing a backup file did: entries new here, entries it moved forward, entries it had
/// nothing to add to (#1110).
struct CoreBackupImportResult: Codable, Sendable, Hashable {
    @Lenient var added: Int = 0
    @Lenient var updated: Int = 0
    @Lenient var skipped: Int = 0
}

/// POST /api/v1/hongguo/check-updates: the 追剧 checked, and how many dramas have an update not seen yet.
struct CoreHongguoUpdates: Codable, Sendable, Hashable {
    @Lenient var checked: Int = 0
    @Lenient var updated: Int = 0
    /// The 出品方 followed that put out dramas not seen yet (#1707).
    @Lenient var producers: Int = 0
}

/// The room followed; `added` is false when it already was.
struct CoreLiveFollowResult: Codable, Sendable, Hashable {
    var card: CoreMediaCard
    @Lenient var added: Bool = false
}

/// GET /api/v1/modes/{mode}/emotes: the comment emote panel's tabs.
struct CoreEmotePanel: Codable, Sendable, Hashable {
    @Lenient var packages: [CoreEmotePackage] = []
}

struct CoreEmotePackage: Codable, Sendable, Hashable {
    @Lenient var id: String = ""
    @Lenient var title: String = ""
    @Lenient var icon: String = ""
    /// Kaomoji: the emotes have no picture and go in as they read.
    @Lenient var text: Bool = false
    @Lenient var emotes: [CoreEmote] = []
}

struct CoreEmote: Codable, Sendable, Hashable {
    @Lenient var text: String = ""
    @Lenient var url: String = ""
}

// MARK: - Search

struct CoreSearchSection: Codable, Sendable, Hashable {
    var source: ModeID
    @Lenient var kind: String = ""
    @Lenient var label: String = ""
    @Lenient var items: [CoreMediaCard] = []
    @Lenient var error: String = ""
    @Lenient var errorCode: String = ""
    var verify: CoreVerifyChallenge? = nil
    @Lenient var nextCursor: String = ""
    @Lenient var restCursor: String = ""
    @Lenient var localType3: [String] = []
    @Lenient var skippedType3: [String] = []
}

struct CoreSearchResponse: Codable, Sendable, Hashable {
    @Lenient var sections: [CoreSearchSection] = []
}

struct CoreSuggestResponse: Codable, Sendable, Hashable {
    @Lenient var suggestions: [String] = []
    @Lenient var hot: [String] = []
    @Lenient var recent: [String] = []
}

// MARK: - Playback

struct CorePlayRequest: Codable, Sendable, Hashable {
    var source: ModeID
    var id: String
    @Lenient var routeId: String = ""
    @Lenient var episodeIndex: Int = 0
    @Lenient var episodeId: String = ""
    @Lenient var quality: String = ""
    /// The label of the quality to start in when `quality` names none (#1577); the core finds the nearest one.
    @Lenient var wantQuality: String = ""
    @Lenient var audioQuality: String = ""
    @Lenient var audioTrack: String = ""
    @Lenient var extra: [String: JSONValue] = [:]
    /// Keeps an earlier live session open alongside this one (multi-live grid).
    var keepLive: Bool? = nil
}

struct CoreQuality: Codable, Sendable, Hashable {
    @Lenient var id: String = ""
    @Lenient var label: String = ""
    @Lenient var active: Bool = false
}

struct CoreRouteRef: Codable, Sendable, Hashable {
    @Lenient var id: String = ""
    @Lenient var name: String = ""
    @Lenient var active: Bool = false
    @Lenient var episode: Int = 0
}

struct CoreSubtitle: Codable, Sendable, Hashable {
    @Lenient var id: String = ""
    @Lenient var label: String = ""
    @Lenient var lang: String = ""
    @Lenient var url: String = ""
    /// "vtt" or "srt".
    @Lenient var format: String = ""
    @Lenient var bilingual: Bool = false
}

struct CoreDanmakuInfo: Codable, Sendable, Hashable {
    @Lenient var supported: Bool = false
    /// "vod" or "live".
    @Lenient var mode: String = ""
    @Lenient var endpoint: String = ""
    @Lenient var wsEndpoint: String = ""
}

struct CorePlayActions: Codable, Sendable, Hashable {
    @Lenient var canLike: Bool = false
    @Lenient var liked: Bool = false
    @Lenient var canCollect: Bool = false
    @Lenient var collected: Bool = false
    @Lenient var canFollow: Bool = false
    @Lenient var followed: Bool = false
    @Lenient var coined: Bool = false
    @Lenient var likeCount: Int64 = 0
    @Lenient var coinCount: Int64 = 0
    @Lenient var favoriteCount: Int64 = 0
    @Lenient var shareCount: Int64 = 0
    @Lenient var commentCount: Int64 = 0
}

struct CoreChapter: Codable, Sendable, Hashable {
    @Lenient var title: String = ""
    @Lenient var startSec: Int = 0
    @Lenient var endSec: Int = 0
    @Lenient var cover: String = ""
}

struct CorePlaySession: Codable, Sendable, Hashable {
    @Lenient var sessionId: String = ""
    var source: ModeID
    @Lenient var id: String = ""
    @Lenient var title: String = ""
    @Lenient var subtitle: String = ""
    @Lenient var author: String = ""
    @Lenient var authorId: String = ""
    @Lenient var authorAvatar: String = ""
    /// The day a short video was posted, as "2026-12-13", and the region, as "广东" (#1467).
    @Lenient var pubTime: String = ""
    /// When it was posted, in Unix seconds; 0 where the site gave no time.
    @Lenient var publishedAt: Int = 0
    @Lenient var ipLabel: String = ""
    /// 抖音's words that AI made it or may have (#1685).
    @Lenient var aiNotice: String = ""
    @Lenient var cover: String = ""
    @Lenient var isLive: Bool = false
    @Lenient var isVertical: Bool = false
    @Lenient var aspectRatio: Double = 0
    @Lenient var streamUrl: String = ""
    /// "hls", "dash" or "progressive".
    @Lenient var streamType: String = ""
    /// A live room's page on its site, the CDN node its stream comes from, and "flv" or "hls" as that sends it (#1944).
    @Lenient var webUrl: String = ""
    @Lenient var streamHost: String = ""
    @Lenient var streamProtocol: String = ""
    @Lenient var headers: [String: String] = [:]
    @Lenient var audioUrl: String = ""
    @Lenient var volumeGain: Double = 0
    @Lenient var durationSec: Int = 0
    @Lenient var resumePositionSec: Int = 0
    @Lenient var skipIntroSec: Int = 0
    @Lenient var skipOutroSec: Int = 0
    /// The user sets the two for the title, as its site does not say them (`CoreSkipRule`).
    @Lenient var canSetSkip: Bool = false
    @Lenient var qualities: [CoreQuality] = []
    @Lenient var audioQualities: [CoreQuality] = []
    @Lenient var audioTracks: [CoreQuality] = []
    @Lenient var routes: [CoreRouteRef] = []
    @Lenient var episodes: [CoreEpisode] = []
    @Lenient var currentEpisodeIndex: Int = 0
    @Lenient var chapters: [CoreChapter] = []
    @Lenient var subtitles: [CoreSubtitle] = []
    var danmaku: CoreDanmakuInfo = CoreDanmakuInfo()
    var actions: CorePlayActions = CorePlayActions()
    var nextCard: CoreMediaCard? = nil
    /// A 图文 post's pictures; `streamUrl` is the music under them.
    @Lenient var photos: [CoreSessionPhoto] = []
    @Lenient var skipSegments: [CoreSkipSegment] = []
    /// Who is on mic in the live room, read again as it plays (`CoreLiveGuest`); "" where the platform does not tell (#1973).
    @Lenient var liveGuestsEndpoint: String = ""
}

/// Someone on mic in a live room besides its host: `id` is the live card of their own room, "" when they are not on air,
/// and `seat` where the picture shows them, nil where the stream does not tell.
struct CoreLiveGuest: Codable, Sendable, Hashable {
    @Lenient var id: String = ""
    @Lenient var name: String = ""
    @Lenient var authorId: String = ""
    @Lenient var avatar: String = ""
    var seat: CoreLiveSeat? = nil
}

/// A part of a live picture, in parts of its width and height.
struct CoreLiveSeat: Codable, Sendable, Hashable {
    @Lenient var x: Double = 0
    @Lenient var y: Double = 0
    @Lenient var w: Double = 0
    @Lenient var h: Double = 0
}

struct CoreLiveGuestsResponse: Codable, Sendable, Hashable {
    @Lenient var guests: [CoreLiveGuest] = []
}

/// A stretch the SponsorBlock community marked, `category` its type; 空降助手 skips those whose `action` is "skip" (#1716).
struct CoreSkipSegment: Codable, Sendable, Hashable {
    @Lenient var id: String = ""
    @Lenient var category: String = ""
    @Lenient var action: String = ""
    @Lenient var startSec: Double = 0
    @Lenient var endSec: Double = 0
}

struct CoreSessionPhoto: Codable, Sendable, Hashable {
    @Lenient var url: String = ""
    @Lenient var width: Int = 0
    @Lenient var height: Int = 0
}

struct CoreProgressReport: Codable, Sendable, Hashable {
    @Lenient var sessionId: String = ""
    var source: ModeID
    var id: String
    @Lenient var episodeIndex: Int = 0
    @Lenient var ref: Int64 = 0
    @Lenient var positionSec: Int = 0
    @Lenient var durationSec: Int = 0
    @Lenient var finished: Bool = false
    @Lenient var flush: Bool = false
    var card: CoreMediaCard
}

struct CoreInteraction: Codable, Sendable, Hashable {
    var source: ModeID
    var id: String
    @Lenient var authorId: String = ""
    var action: PlayAction
    var on: Bool
}

struct CoreDanmakuItem: Codable, Sendable, Hashable {
    @Lenient var timeSec: Double = 0
    @Lenient var text: String = ""
    @Lenient var color: String = ""
    /// 1 scroll, 4 bottom, 5 top.
    @Lenient var mode: Int = 1
    @Lenient var size: Int = 25
    @Lenient var user: String = ""
    @Lenient var badge: String = ""
}

struct CoreDanmakuPage: Codable, Sendable, Hashable {
    @Lenient var items: [CoreDanmakuItem] = []
}

struct CoreHistoryResponse: Codable, Sendable, Hashable {
    @Lenient var items: [CoreMediaCard] = []
}

// MARK: - MyTV sources, disks and live (internal/core/tvbox_api.go)

struct CoreTvboxSourceEntry: Codable, Sendable, Hashable {
    @Lenient var id: String = ""
    @Lenient var name: String = ""
    @Lenient var url: String = ""
    @Lenient var kind: String = ""
    @Lenient var userAgent: String = ""
    @Lenient var username: String = ""
    @Lenient var rootPath: String = ""
    @Lenient var active: Bool = false
    @Lenient var fromSub: Bool = false
}

struct CoreTvboxSite: Codable, Sendable, Hashable {
    @Lenient var key: String = ""
    @Lenient var name: String = ""
    @Lenient var type: String = ""
    @Lenient var searchable: Bool = false
    @Lenient var active: Bool = false
}

struct CoreTvboxSources: Codable, Sendable, Hashable {
    @Lenient var subscriptions: [CoreTvboxSourceEntry] = []
    @Lenient var disks: [CoreTvboxSourceEntry] = []
    @Lenient var lives: [CoreTvboxSourceEntry] = []
    @Lenient var activeSubId: String = ""
    @Lenient var tmdbKey: String = ""
    @Lenient var sites: [CoreTvboxSite] = []
    @Lenient var skippedType3: [String] = []
    @Lenient var localType3: [String] = []
    @Lenient var engineUrl: String = ""
    @Lenient var filterAds: Bool = false
}

struct CoreTvboxSourceInput: Codable, Sendable, Hashable {
    /// sub disk live tmdb
    var kind: String
    @Lenient var name: String = ""
    var url: String
    @Lenient var userAgent: String = ""
    /// For disks: openlist or webdav.
    @Lenient var type: String = ""
    @Lenient var username: String = ""
    @Lenient var password: String = ""
    @Lenient var token: String = ""
}

struct CoreTvboxSourceAdded: Codable, Sendable, Hashable {
    @Lenient var id: String = ""
    @Lenient var kind: String = ""
    @Lenient var name: String = ""
}

struct CoreDiskEntry: Codable, Sendable, Hashable {
    /// A playable MyTV id (`remote:<disk>` + path).
    @Lenient var id: String = ""
    @Lenient var cover: String = ""
    @Lenient var name: String = ""
    @Lenient var path: String = ""
    @Lenient var isDir: Bool = false
    @Lenient var size: Int64 = 0
    @Lenient var isVideo: Bool = false
    @Lenient var url: String = ""
}

struct CoreDiskListing: Codable, Sendable, Hashable {
    @Lenient var entries: [CoreDiskEntry] = []
}

struct CoreLiveChannel: Codable, Sendable, Hashable {
    @Lenient var id: String = ""
    @Lenient var name: String = ""
    @Lenient var logo: String = ""
    @Lenient var urls: [String] = []
    @Lenient var group: String = ""
}

struct CoreLiveGroup: Codable, Sendable, Hashable {
    @Lenient var name: String = ""
    @Lenient var channels: [CoreLiveChannel] = []
}

struct CoreLiveGroups: Codable, Sendable, Hashable {
    @Lenient var groups: [CoreLiveGroup] = []
}

// MARK: - Fanqie (internal/core/mode_fanqie.go)

struct CoreReadImage: Codable, Sendable, Hashable {
    @Lenient var index: Int = 0
    @Lenient var url: String = ""
    /// Height over width (0 when unknown).
    @Lenient var ratio: Double = 0
}

struct CoreReadChapter: Codable, Sendable, Hashable {
    @Lenient var bookId: String = ""
    @Lenient var bookTitle: String = ""
    @Lenient var itemId: String = ""
    @Lenient var title: String = ""
    @Lenient var index: Int = 0
    @Lenient var total: Int = 0
    @Lenient var prevId: String = ""
    @Lenient var nextId: String = ""
    @Lenient var paragraphs: [String] = []
    /// Where to resume within this chapter.
    @Lenient var paragraph: Int = 0
    @Lenient var locked: Bool = false
    @Lenient var notice: String = ""
    @Lenient var images: [CoreReadImage] = []
    /// "已完结" or "连载中" when the source reports it; empty when unknown (#1319).
    @Lenient var bookStatus: String = ""
}

struct CoreReadProgress: Codable, Sendable, Hashable {
    var bookId: String
    var itemId: String
    var paragraph: Int
}

// MARK: - Comic (internal/core/mode_comic.go & internal/comic/types.go)

struct ComicPageData: Codable, Sendable, Hashable {
    @Lenient var index: Int = 0
    @Lenient var url: String = ""
    @Lenient var width: Int = 0
    @Lenient var height: Int = 0
}

struct ComicChapterData: Codable, Sendable, Hashable {
    @Lenient var bookId: String = ""
    @Lenient var bookTitle: String = ""
    @Lenient var chapterId: String = ""
    @Lenient var title: String = ""
    @Lenient var index: Int = 0
    @Lenient var total: Int = 0
    @Lenient var prevId: String = ""
    @Lenient var nextId: String = ""
    @Lenient var pageIndex: Int = 0
    @Lenient var pages: [ComicPageData] = []
}

struct ComicProgressRequest: Codable, Sendable, Hashable {
    var bookId: String
    var chapterId: String
    var chapterTitle: String = ""
    var chapterIndex: Int = 0
    var pageIndex: Int = 0
    var totalPages: Int = 0
    var scrollFraction: Double = 0
}

struct ComicSettingOptionData: Codable, Sendable, Hashable {
    @Lenient var value: String = ""
    @Lenient var text: String = ""
}

struct ComicSettingFieldData: Codable, Sendable, Hashable {
    @Lenient var key: String = ""
    @Lenient var title: String = ""
    /// "select" | "switch" | "input" | "callback"
    @Lenient var type: String = ""
    @Lenient var options: [ComicSettingOptionData] = []
    var defaultValue: JSONValue? = nil

    private enum CodingKeys: String, CodingKey {
        case key, title, type, options
        case defaultValue = "default"
    }
}

struct ComicExploreTabData: Codable, Sendable, Hashable {
    @Lenient var index: Int = 0
    @Lenient var title: String = ""
    @Lenient var type: String = ""
}

struct ComicRepoSourceData: Codable, Sendable, Hashable {
    @Lenient var key: String = ""
    @Lenient var name: String = ""
    @Lenient var fileName: String = ""
    @Lenient var version: String = ""
    @Lenient var description: String = ""
    @Lenient var url: String = ""
}

struct ComicRepoSubscriptionData: Codable, Sendable, Hashable {
    @Lenient var url: String = ""
    @Lenient var name: String = ""
    @Lenient var updatedAt: String = ""
    @Lenient var sources: [ComicRepoSourceData] = []
}

struct ComicSourceMetaData: Codable, Sendable, Hashable {
    @Lenient var key: String = ""
    @Lenient var name: String = ""
    @Lenient var version: String = ""
    @Lenient var minAppVersion: String = ""
    @Lenient var url: String = ""
    @Lenient var siteUrl: String = ""
    @Lenient var description: String = ""
    @Lenient var enabled: Bool = false
    @Lenient var allowLocal: Bool = false
    @Lenient var networkMode: String = ""
    @Lenient var proxyUrl: String = ""
    @Lenient var repoUrl: String = ""
    @Lenient var settingsSchema: [ComicSettingFieldData] = []
    @Lenient var settings: [String: JSONValue] = [:]
    @Lenient var hasAccount: Bool = false
    @Lenient var hasAccountLogin: Bool = false
    @Lenient var hasCookieLogin: Bool = false
    @Lenient var hasWebLogin: Bool = false
    @Lenient var webLoginUrl: String = ""
    @Lenient var signedIn: Bool = false
    @Lenient var hasFavorites: Bool = false
    @Lenient var hasExplore: Bool = false
    @Lenient var hasCategory: Bool = false
    @Lenient var hasSearch: Bool = false
    @Lenient var exploreTabs: [ComicExploreTabData] = []
}

struct ComicSourcesData: Codable, Sendable, Hashable {
    @Lenient var repos: [ComicRepoSubscriptionData] = []
    @Lenient var sources: [ComicSourceMetaData] = []
}

struct ComicShelfEntryData: Codable, Sendable, Hashable {
    @Lenient var sourceKey: String = ""
    @Lenient var comicId: String = ""
    @Lenient var title: String = ""
    @Lenient var cover: String = ""
    @Lenient var author: String = ""
    @Lenient var tags: [String] = []
    @Lenient var lastChapterId: String = ""
    @Lenient var lastChapterTitle: String = ""
    @Lenient var lastChapterIndex: Int = 0
    @Lenient var lastPageIndex: Int = 0
    @Lenient var totalChapters: Int = 0
    @Lenient var latestUpdateTime: String = ""
    @Lenient var hasUpdate: Bool = false
    @Lenient var updatedAt: String = ""
    @Lenient var addedAt: String = ""
}

struct CoreComicShelfResponse: Codable, Sendable, Hashable {
    @Lenient var items: [ComicShelfEntryData] = []
}

struct CoreComicRepoRequest: Codable, Sendable, Hashable {
    var url: String
}

struct CoreComicInstallSourceRequest: Codable, Sendable, Hashable {
    var url: String = ""
    var script: String = ""
    var repoUrl: String = ""
    var allowLocal: Bool = false
}

struct CoreComicUpdateSourceRequest: Codable, Sendable, Hashable {
    var enabled: Bool? = nil
    var allowLocal: Bool? = nil
    var networkMode: String? = nil
    var proxyUrl: String? = nil
    var settings: [String: JSONValue]? = nil
    var callbackKey: String? = nil
}

struct CoreComicSourceAuthRequest: Codable, Sendable, Hashable {
    var action: String
    var username: String = ""
    var password: String = ""
    var cookie: String = ""
    var url: String = ""
    var userAgent: String = ""
}

struct CoreComicSourceAuthResponse: Codable, Sendable, Hashable {
    @Lenient var ok: Bool = false
    @Lenient var signedIn: Bool = false
    var message: String? = nil
}

struct ComicPromptRequestData: Codable, Sendable, Hashable {
    @Lenient var id: String = ""
    @Lenient var sourceKey: String = ""
    @Lenient var sourceName: String = ""
    /// "input" | "select"
    @Lenient var kind: String = ""
    @Lenient var title: String = ""
    @Lenient var message: String = ""
    @Lenient var imageDataUrl: String = ""
    @Lenient var options: [String] = []
    @Lenient var initialIndex: Int = 0
    @Lenient var createdAt: String = ""
}

struct ComicPromptNoticeData: Codable, Sendable, Hashable {
    @Lenient var id: String = ""
    @Lenient var sourceKey: String = ""
    @Lenient var title: String = ""
    @Lenient var message: String = ""
    @Lenient var createdAt: String = ""
}

struct ComicPromptsResponse: Codable, Sendable, Hashable {
    @Lenient var prompts: [ComicPromptRequestData] = []
    @Lenient var notices: [ComicPromptNoticeData] = []
}

struct CoreComicPromptReplyRequest: Codable, Sendable, Hashable {
    @Lenient var cancelled: Bool = false
    @Lenient var value: String = ""
    @Lenient var index: Int = 0
}

struct CoreFanqieAudioTone: Codable, Sendable, Hashable {
    @Lenient var id: Int64 = 0
    @Lenient var title: String = ""
    @Lenient var displayName: String = ""
    @Lenient var description: String = ""
    @Lenient var badge: String = ""
    @Lenient var multiTone: Bool = false
    @Lenient var gender: Int = 0

    var displayLabel: String {
        let trimmedDisplay = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedDisplay.isEmpty { return trimmedDisplay }
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedTitle.isEmpty ? "音色 \(id)" : trimmedTitle
    }
}

struct CoreFanqieAudioTones: Codable, Sendable, Hashable {
    @Lenient var bookId: String = ""
    @Lenient var defaultToneId: Int64 = 0
    @Lenient var ttsStatus: String = ""
    @Lenient var tones: [CoreFanqieAudioTone] = []
}

struct CoreFanqieAudioPlay: Codable, Sendable, Hashable {
    @Lenient var sessionId: String = ""
    @Lenient var bookId: String = ""
    @Lenient var itemId: String = ""
    @Lenient var toneId: Int64 = 0
    @Lenient var toneTitle: String = ""
    @Lenient var streamUrl: String = ""
    @Lenient var durationMs: Int64 = 0
    @Lenient var codec: String = ""
    @Lenient var bitrate: Int = 0
    @Lenient var size: Int64 = 0
    var expiresAt: String? = nil
}

struct CoreFanqieAudioStreamRequest: Codable, Sendable, Hashable {
    @Lenient var sessionId: String = ""
    var bookId: String
    var itemId: String
    @Lenient var toneId: Int64 = 0
    @Lenient var taskId: String = ""
    @Lenient var isLocalBook: Bool = false
    @Lenient var blockReaderSentencePart: Bool = false
}

struct CoreFanqieAudioStreamSegment: Codable, Sendable, Hashable {
    @Lenient var partNo: Int = 0
    @Lenient var sentenceIndex: Int = 0
    @Lenient var durationMs: Int64 = 0
    @Lenient var predictDurationMs: Int64 = 0
    @Lenient var streamUrl: String = ""
    @Lenient var paraIndex: Int = 0
    @Lenient var hasParaIndex: Bool = false
    @Lenient var startOffset: Int = 0
    @Lenient var endOffset: Int = 0
    @Lenient var text: String = ""
}

struct CoreFanqieAudioStream: Codable, Sendable, Hashable {
    @Lenient var sessionId: String = ""
    @Lenient var bookId: String = ""
    @Lenient var itemId: String = ""
    @Lenient var toneId: Int64 = 0
    @Lenient var toneTitle: String = ""
    var offAudio: CoreFanqieAudioPlay? = nil
    @Lenient var taskId: String = ""
    @Lenient var segments: [CoreFanqieAudioStreamSegment] = []
    @Lenient var isEnd: Bool = false
    @Lenient var status: Int = 0
    @Lenient var reqGapMs: Int = 0
    @Lenient var predictDurationMs: Int64 = 0
    @Lenient var startSentenceIndex: Int = 0
    @Lenient var notSupportAudioSync: Bool = false
}

// MARK: - Accounts

struct CoreAuthState: Codable, Sendable, Hashable {
    @Lenient var signedIn: Bool = false
    @Lenient var account: String = ""
    @Lenient var canQr: Bool = false
    @Lenient var canImport: Bool = false
}

/// GET /api/v1/modes/{mode}/me: the signed-in user's own page.
struct CoreMyProfile: Codable, Sendable, Hashable {
    @Lenient var id: String = ""
    @Lenient var name: String = ""
    @Lenient var handle: String = ""
    @Lenient var signature: String = ""
    @Lenient var avatar: String = ""
    @Lenient var place: String = ""
    @Lenient var followers: Int64 = 0
    @Lenient var following: Int64 = 0
    @Lenient var likes: Int64 = 0
}

struct CoreAuthStatus: Codable, Sendable, Hashable {
    @Lenient var modes: [String: CoreAuthState] = [:]
}

struct CoreQRStart: Codable, Sendable, Hashable {
    @Lenient var sessionId: String = ""
    @Lenient var qrUrl: String = ""
    @Lenient var userCode: String = ""
    @Lenient var verificationUrl: String = ""
    @Lenient var expiresInSec: Int = 180
    @Lenient var pollIntervalSec: Int = 2
    @Lenient var hint: String = ""
}

struct CoreQRPoll: Codable, Sendable, Hashable {
    @Lenient var qrUrl: String = ""
    @Lenient var slowDown: Bool = false
    /// waiting scanned confirmed expired failed
    @Lenient var status: String = "waiting"
    @Lenient var account: String = ""
    @Lenient var message: String = ""
}

/// One cookie as the core reads and writes them (internal/dy/write.go Cookie).
struct CoreCookie: Codable, Sendable, Hashable {
    var name: String
    var value: String
    @Lenient var domain: String = ""
    @Lenient var path: String = "/"
    /// Unix seconds; 0 for a session cookie.
    @Lenient var expires: Int64 = 0
    @Lenient var secure: Bool = false
    @Lenient var httpOnly: Bool = false
    var localWeb: Bool? = nil
}

// MARK: - Settings (internal/core/settings.go)

/// What 推荐 and App 推荐 leave out, as the desktop's rule of the same name does (#1373).
struct CoreDouyinFilter: Codable, Sendable, Hashable, WireDefaultable {
    @Lenient var blockedAuthors: [CoreBlockedAuthor] = []
    /// 增强过滤: `skipAds` leaves out shopping and sponsored videos too.
    @Lenient var skipCommerce: Bool = false
    /// `skipAds` applies to 精选 as well.
    @Lenient var adsInPicks: Bool = false
    /// 屏蔽关键词 (#1479), in 精选 as well.
    @Lenient var keywords: [String] = []
    /// 过滤图文 (#1681).
    @Lenient var skipPhotos: Bool = false
}

struct CoreBlockedAuthor: Codable, Sendable, Hashable {
    @Lenient var secUid: String = ""
    @Lenient var uid: String = ""
    @Lenient var name: String = ""

    var label: String { [name, uid, secUid].first { !$0.isEmpty } ?? "" }
}

struct CoreSettings: Codable, Sendable, Hashable {
    /// "dark" or "oled".
    @Lenient var theme: String = "dark"
    @Lenient var proxyUrl: String = ""
    @Lenient var tvboxUseProxy: Bool = false
    @Lenient var tvboxLocalT3: Bool = false
    /// MyTV's tabs leave out 网盘; its drives stay in 片源 (#1152).
    @Lenient var hideTvboxDisk: Bool = false
    @Lenient var skipLive: Bool = false
    /// Douyin tabs left out of its top bar, by channel id (#753).
    @Lenient var hiddenDouyinChannels: [String] = []
    /// 跳过广告带货, off until turned on.
    @Lenient var skipAds: Bool = false
    @Lenient var douyinFilter = CoreDouyinFilter()
    @Lenient var autoNext: Bool = true
    @Lenient var autoNextShuffle: Bool = false
    /// 单视频循环 (#1974), and Android's 播完暂停, which it excludes.
    @Lenient var douyinLoopSingle: Bool = false
    @Lenient var douyinPauseAtEnd: Bool = false
    @Lenient var danmaku: Bool = true
    @Lenient var danmakuDensity: Double = 1
    @Lenient var danmakuSize: Double = 1
    @Lenient var danmakuOpacity: Double = 0.85
    @Lenient var danmakuArea: Double = 0.35
    @Lenient var danmakuBehindHeader: Bool = false
    @Lenient var showAINotice: Bool = false
    @Lenient var danmakuBlock: [String] = []
    @Lenient var subtitles: Bool = true
    @Lenient var subtitleBilingual: Bool = true
    @Lenient var subtitleSize: Double = 1
    @Lenient var oledBlack: Bool = false
    /// fit_center fit_top crop_zoom stretch_fill
    @Lenient var shortVideoScale: String = "fit_center"
    @Lenient var skipIntroOutro: Bool = true
    @Lenient var loudnessNorm: Bool = true
    @Lenient var defaultSpeed: Double = 1
    @Lenient var tiktokRegion: String = "US"
    @Lenient var defaultMode: ModeID = "tvbox"
    /// A quality name, or "" for automatic.
    @Lenient var preferredQuality: String = ""
    /// YouTube videos play as the account where that spares them an ad's wait (#1349); off, only when YouTube wants a sign-in.
    @LenientOn var youtubeSignedPlay: Bool = true
    /// "" (Dolby first), flac, 192k, 132k or 64k.
    @Lenient var biliAudioQuality: String = ""
    /// B站空降助手 (#1140): Core asks `biliSponsorServer`, a SponsorBlock-compatible server, for segments to skip.
    @Lenient var biliSponsor: Bool = false
    @Lenient var biliSponsorServer: String = ""
    /// What it does with each type of segment the user picked for (#1716).
    @Lenient var biliSponsorPolicy: [String: String] = [:]
    /// TikTok's and YouTube's captions and comments show in Chinese without a tap on each (#1651).
    @Lenient var autoTranslate: Bool = false
    /// 无痕模式 (#1645): plays leave no record and 继续观看 hides what is there until it is off again.
    @Lenient var incognito: Bool = false
    /// The platforms, by mode ID, where 无痕模式 differs from `incognito`.
    @Lenient var incognitoSources: [String: Bool] = [:]
    @Lenient var hiddenModes: [ModeID] = []
    @Lenient var newModesDisabled: Bool = false
    @Lenient var knownModes: [ModeID] = []
}

struct CoreProxyUpdate: Codable, Sendable, Hashable {
    var proxyUrl: String
}

// MARK: - WebDAV sync (internal/core/webdav.go, webdav_sync.go)

/// `GET/PUT /api/v1/webdav`: the folder devices sync through, its secrets told only as set.
struct CoreWebDAVView: Codable, Sendable, Hashable {
    @Lenient var url: String = ""
    @Lenient var dir: String = ""
    @Lenient var user: String = ""
    @Lenient var passwordSet: Bool = false
    @Lenient var passphraseSet: Bool = false
    @Lenient var autoSync: Bool = false
    /// When the last sync went through, in Unix ms; 0 for never. It sent `syncUp` items and took in `syncDown`.
    @Lenient var syncedAt: Int = 0
    @Lenient var syncUp: Int = 0
    @Lenient var syncDown: Int = 0
    @Lenient var syncError: String = ""

    /// 同步状态: the last sync and what it moved, or why it failed.
    func status(in timeZone: TimeZone = .current) -> String {
        if !syncError.isEmpty { return "同步失败：\(syncError)" }
        guard syncedAt > 0 else { return "还没有同步过" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "MM-dd HH:mm"
        let at = formatter.string(from: Date(timeIntervalSince1970: Double(syncedAt) / 1000))
        return "上次同步 \(at) · 上传 \(syncUp) / 拉取 \(syncDown)"
    }
}

/// `PUT /api/v1/webdav`: the fields to change; nil leaves one as it is.
struct CoreWebDAVPatch: Codable, Sendable, Hashable {
    var url: String?
    var dir: String?
    var user: String?
    var password: String?
    var passphrase: String?
    var autoSync: Bool?
}

/// `POST /api/v1/webdav/sync`: a sync now, or with `resumed`, as the app comes and goes, one if it is on and due.
struct CoreWebDAVSyncRequest: Codable, Sendable, Hashable {
    var resumed: Bool
}

// MARK: - Companion (internal/core/companion.go)

struct CoreCompanionPeer: Codable, Sendable, Hashable {
    @Lenient var id: String = ""
    @Lenient var name: String = ""
    @Lenient var host: String = ""
    @Lenient var port: Int = 0
    @Lenient var version: String = ""

    private enum CodingKeys: String, CodingKey {
        case id, name, host, port
        case version = "ver"
    }
}

struct CoreCompanionPeers: Codable, Sendable, Hashable {
    @Lenient var peers: [CoreCompanionPeer] = []
}

struct CorePairRequest: Codable, Sendable, Hashable {
    var host: String
    /// 0 asks the core to probe the desktop's port.
    var port: Int
    var code: String
}

struct CorePairResult: Codable, Sendable, Hashable {
    @Lenient var paired: Bool = false
    @Lenient var peerId: String = ""
    @Lenient var peerName: String = ""
}

struct CoreSavedCompanion: Codable, Sendable, Hashable {
    @Lenient var peerId: String = ""
    @Lenient var peerName: String = ""
    @Lenient var host: String = ""
    @Lenient var port: Int = 0
    @Lenient var version: String = ""
    @Lenient var active: Bool = false
    @Lenient var online: Bool = false
    @Lenient var capabilities: [String] = []
    @Lenient var lastSyncAt: String = ""
    @Lenient var hasSnapshot: Bool = false
    @Lenient var snapshotFiles: Int = 0
}

struct CoreCompanionStatus: Codable, Sendable, Hashable {
    @Lenient var paired: Bool = false
    @Lenient var online: Bool = false
    @Lenient var peerId: String = ""
    @Lenient var peerName: String = ""
    @Lenient var host: String = ""
    @Lenient var port: Int = 0
    @Lenient var capabilities: [String] = []
    @Lenient var lastSyncAt: String = ""
    @Lenient var saved: [CoreSavedCompanion] = []
}

/// A television on the LAN the core can send a stream to (#1587).
struct CoreCastDevice: Codable, Sendable, Hashable {
    var id: String
    var name: String
}

/// What a television was sent.
struct CoreCastSession: Codable, Sendable, Hashable {
    var device: CoreCastDevice
    @Lenient var title: String = ""
}

/// GET /api/v1/cast/devices: a fresh scan, some 3 s long, and the cast under way.
struct CoreCastStatus: Codable, Sendable, Hashable {
    @Lenient var devices: [CoreCastDevice] = []
    var casting: CoreCastSession? = nil
}

struct CoreCastRequest: Codable, Sendable, Hashable {
    var sessionId: String
    var deviceId: String
    var title: String
}

struct CoreCompanionSyncResult: Codable, Sendable, Hashable {
    @Lenient var files: Int = 0
    @Lenient var history: Int = 0
    /// The computer's plugins this device did not take, each with why (#1215).
    @Lenient var skippedPlugins: [String] = []
}

struct CoreActivateCompanionRequest: Codable, Sendable, Hashable {
    var peerId: String
}

struct CoreActivateCompanionResult: Codable, Sendable, Hashable {
    @Lenient var ok: Bool = false
    @Lenient var peerId: String = ""
    @Lenient var peerName: String = ""
    @Lenient var online: Bool = false
    @Lenient var appliedSnapshot: Bool = false
    @Lenient var lastSyncAt: String = ""
}

// MARK: - Offline downloads

/// POST /api/v1/downloads: one episode of a card at a quality.
struct CoreDownloadRequest: Encodable, Sendable, Hashable {
    var source: ModeID
    var id: String
    var title: String = ""
    var subtitle: String = ""
    var author: String = ""
    var cover: String = ""
    var aspect: String = ""
    var routeId: String = ""
    var episodeIndex: Int = 0
    var episodeId: String = ""
    var quality: String = ""
    var audioQuality: String = ""
}

/// One download job; the `download.updated` event carries the same shape.
/// One of 番茄's 自定义书源 (#1652); one not `readable` only finds books.
struct CoreFanqieSource: Codable, Sendable, Hashable {
    @Lenient var id: String = ""
    @Lenient var name: String = ""
    @Lenient var baseUrl: String = ""
    @Lenient var enabled: Bool = false
    @Lenient var readable: Bool = false
}

struct CoreFanqieSources: Codable, Sendable, Hashable {
    @Lenient var sources: [CoreFanqieSource] = []
    /// How many an import added.
    @Lenient var added: Int = 0
}

/// How many seconds are left out at either end of each episode of the title `id`; both 0 for none.
struct CoreSkipRule: Codable, Sendable, Hashable {
    @Lenient var id: String = ""
    @Lenient var introSec: Int = 0
    @Lenient var outroSec: Int = 0
}

struct CoreDownloadItem: Codable, Sendable, Hashable {
    @Lenient var jobId: String = ""
    @Lenient var source: ModeID = ModeID()
    @Lenient var id: String = ""
    @Lenient var title: String = ""
    @Lenient var subtitle: String = ""
    @Lenient var author: String = ""
    @Lenient var cover: String = ""
    @Lenient var aspect: String = ""
    @Lenient var episodeIndex: Int = 0
    @Lenient var episodeId: String = ""
    @Lenient var quality: String = ""
    /// "video", "audio" or "comic", a chapter the reader opens and no player.
    @Lenient var mediaType: String = ""
    /// "progressive" (one file at `filePath`) or "hls" (a local bundle the core serves at `fileUrl`).
    @Lenient var streamType: String = ""
    /// queued downloading completed failed canceled
    @Lenient var status: String = ""
    /// 0...1.
    @Lenient var progress: Double = 0
    @Lenient var bytesDone: Int64 = 0
    @Lenient var bytesTotal: Int64 = 0
    @Lenient var filePath: String = ""
    @Lenient var fileUrl: String = ""
    @Lenient var skipIntroSec: Int = 0
    @Lenient var skipOutroSec: Int = 0
    @Lenient var canSetSkip: Bool = false
    @Lenient var error: String = ""
    @Lenient var createdAt: String = ""
    @Lenient var updatedAt: String = ""

    enum Phase { case active, completed, failed }

    /// queued and downloading are active; an unknown status counts as failed so it can be retried or deleted.
    var phase: Phase {
        switch status {
        case "queued", "downloading": return .active
        case "completed": return .completed
        default: return .failed
        }
    }

    var isAudio: Bool { mediaType == "audio" }
    var isComic: Bool { mediaType == "comic" }

    /// The finished single file, when it is still on disk.
    func localFile(fileExists: (String) -> Bool = FileManager.default.fileExists(atPath:)) -> URL? {
        guard phase == .completed, streamType == "progressive", !filePath.isEmpty, fileExists(filePath) else { return nil }
        return URL(fileURLWithPath: filePath)
    }

    /// What a player opens with no network: the file on disk, else the core's local HLS bundle
    /// (`resolve` adds the core's base and token to `fileUrl`).
    func offlinePlaybackURL(
        fileExists: (String) -> Bool = FileManager.default.fileExists(atPath:),
        resolve: (String) -> URL?
    ) -> URL? {
        guard phase == .completed else { return nil }
        if let file = localFile(fileExists: fileExists) { return file }
        return fileUrl.isEmpty ? nil : resolve(fileUrl)
    }
}

struct OfflineDownloadGroup: Hashable {
    let key: String
    let items: [CoreDownloadItem]
    let episodic: Bool

    var title: String { items.first(where: { !$0.title.isEmpty })?.title ?? "未命名视频" }
    var bytes: Int64 { items.reduce(0) { $0 + max(0, $1.bytesDone, $1.phase == .completed ? $1.bytesTotal : 0) } }
    var summary: String {
        let unit = items.first?.isComic == true ? "话" : "集"
        let done = items.filter { $0.phase == .completed }.count
        let active = items.filter { $0.phase == .active }.count
        let failed = items.filter { $0.phase == .failed }.count
        var parts = ["已下载 \(done)/\(items.count) \(unit)", ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)]
        if active > 0 { parts.append("下载中 \(active)") }
        if failed > 0 { parts.append("失败/取消 \(failed)") }
        return parts.joined(separator: " · ")
    }
    static func groups(_ items: [CoreDownloadItem]) -> [Self] {
        struct Identity: Hashable { let source: ModeID; let id: String; let kind: String }
        var ordered: [Identity] = []
        var byKey: [Identity: [CoreDownloadItem]] = [:]
        for item in items {
            let key = Identity(source: item.source, id: item.id, kind: item.mediaType)
            if byKey[key] == nil { ordered.append(key) }
            byKey[key, default: []].append(item)
        }
        return ordered.flatMap { identity -> [Self] in
            let jobs = byKey[identity] ?? []
            let episodic = !identity.id.isEmpty && (identity.source == .hongguo || jobs.first?.isComic == true || jobs.contains { $0.episodeIndex > 0 || $0.subtitle.range(of: #"第\s*\d+\s*[集话]"#, options: .regularExpression) != nil })
            if episodic {
                return [Self(key: "series:\(identity.source.rawValue):\(identity.kind):\(identity.id)", items: jobs.sorted { ($0.episodeIndex, $0.jobId) < ($1.episodeIndex, $1.jobId) }, episodic: true)]
            }
            return jobs.map { Self(key: "job:\($0.jobId)", items: [$0], episodic: false) }
        }
    }
    /// Preserve the scope of a series manager even if its last remaining job no longer qualifies as a series.
    /// A standalone manager remains scoped to its original job rather than ever widening its scope.
    func managerGroups(from current: [CoreDownloadItem]) -> [Self] {
        guard let first = items.first else { return [] }
        let scoped = current.filter { item in
            if episodic {
                return item.source == first.source && item.id == first.id && item.mediaType == first.mediaType
            }
            return item.jobId == first.jobId
        }
        guard !scoped.isEmpty else { return [] }
        return [Self(key: key, items: scoped.sorted { ($0.episodeIndex, $0.jobId) < ($1.episodeIndex, $1.jobId) }, episodic: episodic)]
    }

    static func playableEpisodes(_ items: [CoreDownloadItem], around item: CoreDownloadItem) -> [CoreDownloadItem] {
        guard !item.isAudio, !item.isComic else { return [item] }
        let candidates = (items + [item]).filter { $0.phase == .completed && $0.source == item.source && $0.id == item.id && !$0.isAudio && !$0.isComic }
        guard let group = groups(candidates).first(where: { $0.episodic && $0.items.contains(where: { $0.jobId == item.jobId }) }) else { return [item] }
        var byIndex: [Int: CoreDownloadItem] = [:]
        for job in group.items { if byIndex[job.episodeIndex] == nil { byIndex[job.episodeIndex] = job } }
        byIndex[item.episodeIndex] = item
        return byIndex.values.sorted { $0.episodeIndex < $1.episodeIndex }
    }
    static func episodeTitle(_ item: CoreDownloadItem) -> String {
        let subtitle = item.subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        // Older jobs can contain a series-wide count instead of an episode title.
        let isSeriesCount = subtitle.range(of: #"^(?:全|共)\s*\d+\s*[集话]$"#, options: .regularExpression) != nil
        return subtitle.isEmpty || isSeriesCount ? "第 \(item.episodeIndex + 1) 集" : subtitle
    }
}

struct CoreDownloadsResponse: Codable, Sendable, Hashable {
    @Lenient var items: [CoreDownloadItem] = []
}

// MARK: - Events and the native bridge (internal/core/events.go, bridge.go, web.go)

/// One frame of WS /api/v1/events.
struct CoreEvent: Codable, Sendable, Hashable {
    var type: String
    var payload: JSONValue = .null

    static let remoteSearch = "remote.search"
    static let remoteOpen = "remote.open"
    static let remoteSourceAdded = "remote.source_added"
    static let remoteProxyUpdated = "remote.proxy_updated"
    static let remoteKey = "remote.key"
    static let companionHandoff = "companion.handoff"
    static let companionStatus = "companion.status"
    static let authUpdated = "auth.updated"
    static let downloadUpdated = "download.updated"
    static let pluginSettingsUpdated = "plugin.settings_updated"
    static let toast = "toast"
    static let webdavSynced = "webdav.synced"
}

// MARK: - Plugin settings (internal/core/model.go PluginSettingsWire)

struct CorePluginSettingListItem: Codable, Sendable, Hashable {
    @Lenient var id: String = ""
    @Lenient var title: String = ""
    @Lenient var subtitle: String = ""
    @Lenient var badge: String = ""
    @Lenient var enabled: Bool = false
    @Lenient var hasToggle: Bool = false
    @Lenient var removable: Bool = false
}

struct CorePluginSettingField: Codable, Sendable, Hashable {
    @Lenient var key: String = ""
    @Lenient var kind: String = ""
    @Lenient var label: String = ""
    @Lenient var description: String = ""
    @Lenient var placeholder: String = ""
    @Lenient var value: String = ""
    @Lenient var hasSecret: Bool = false
    @Lenient var badge: String = ""
    @Lenient var boolValue: Bool = false
    @Lenient var options: [CoreFilterOption] = []
    @Lenient var actionId: String = ""
    @Lenient var buttonLabel: String = ""
    @Lenient var items: [CorePluginSettingListItem] = []
}

struct CorePluginSettingsSection: Codable, Sendable, Hashable {
    @Lenient var id: String = ""
    @Lenient var title: String = ""
    @Lenient var description: String = ""
    @Lenient var fields: [CorePluginSettingField] = []
}

struct CorePluginSettings: Codable, Sendable, Hashable {
    @Lenient var title: String = ""
    @Lenient var status: String = ""
    @Lenient var statusTone: String = ""
    @Lenient var sections: [CorePluginSettingsSection] = []
}

struct CorePluginSettingActionRequest: Codable, Sendable, Hashable {
    var actionId: String
    @Lenient var payload: [String: String] = [:]
}

struct CorePluginSettingActionResult: Codable, Sendable, Hashable {
    @Lenient var message: String = ""
    @Lenient var reload: Bool = false
    var schema: CorePluginSettings? = nil
}

/// A request the core sends down WS /api/v1/native/bridge.
struct CoreBridgeRequest: Codable, Sendable, Hashable {
    var id: String
    var method: String
    var params: JSONValue = .null
}

/// The app's answer to a bridge request of the same id: a result or an error.
struct CoreBridgeReply: Codable, Sendable, Hashable {
    var id: String
    var result: JSONValue? = nil
    @Lenient var error: String = ""
}

/// `webview.eval` params: `js` is an expression whose value is a Promise of a JSON string.
struct CoreWebEvalParams: Codable, Sendable, Hashable {
    var url: String
    var js: String
    @Lenient var timeoutMs: Int = 15_000
    @Lenient var blank: Bool = false
    @Lenient var seedCookies: [CoreCookie] = []
}

struct CoreWebEvalResult: Codable, Sendable, Hashable {
    var value: String
    var cookies: [CoreCookie]
}

// MARK: - Douyin share to friends (internal/core/mode_douyin_dm.go)

struct CoreDouyinShareFriend: Codable, Sendable, Hashable {
    var id: String
    @Lenient var uid: String = ""
    @Lenient var name: String = ""
    @Lenient var nickname: String = ""
    @Lenient var avatar: String = ""
    @Lenient var group: Bool = false
}

struct CoreDouyinShareFriendsResponse: Codable, Sendable, Hashable {
    @Lenient var friends: [CoreDouyinShareFriend] = []
}

struct CoreDouyinShareRequest: Codable, Sendable, Hashable {
    var videoId: String
    var targetId: String
    var name: String
    @Lenient var avatar: String = ""
    @Lenient var group: Bool = false
    @Lenient var note: String = ""
}

struct CoreDouyinShareResult: Codable, Sendable, Hashable {
    @Lenient var ok: Bool = false
    @Lenient var unconfirmed: Bool = false
    @Lenient var noteError: String = ""
    @Lenient var message: String = ""
}

// MARK: - Douyin 私信 (internal/core/mode_douyin_dm.go)

struct CoreDMConversation: Codable, Sendable, Hashable {
    @Lenient var id: String = ""
    @Lenient var name: String = ""
    @Lenient var avatar: String = ""
    @Lenient var group: Bool = false
    @Lenient var lastText: String = ""
    /// Unix ms, 0 with no message.
    @Lenient var lastAt: Int64 = 0
    @Lenient var unread: Int = 0
}

struct CoreDMInbox: Codable, Sendable, Hashable {
    @Lenient var conversations: [CoreDMConversation] = []
}

struct CoreDMMessage: Codable, Sendable, Hashable {
    /// "text", "tip", "sticker", "share" or "picture".
    @Lenient var kind: String = ""
    @Lenient var mine: Bool = false
    @Lenient var sender: String = ""
    @Lenient var senderAvatar: String = ""
    @Lenient var text: String = ""
    @Lenient var image: String = ""
    var share: CoreMediaCard?
    /// Unix ms.
    @Lenient var at: Int64 = 0
}

/// A conversation's messages, oldest first.
struct CoreDMThread: Codable, Sendable, Hashable {
    var conversation: CoreDMConversation
    @Lenient var messages: [CoreDMMessage] = []
}

// MARK: - Coding

enum CoreJSON {
    static func decoder() -> JSONDecoder {
        JSONDecoder()
    }

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}

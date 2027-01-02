package dev.margbug.mydouyin.tv.core

import androidx.annotation.DrawableRes
import dev.margbug.mydouyin.tv.R
import java.util.concurrent.ConcurrentHashMap
import kotlinx.serialization.EncodeDefault
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonEncoder
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonPrimitive

/** One JSON configuration for every boundary with the Go core (verified by ContractJsonTest). */
val CoreJson = Json {
    ignoreUnknownKeys = true
    explicitNulls = false
    coerceInputValues = true
    isLenient = true
    encodeDefaults = true
}

private val EmptyExtra = JsonObject(emptyMap())

/**
 * Open, interned platform/plugin identifier shared with Go `core.Mode`.
 * Built-in modes carry compiled-in drawable icons; runtime-installed `moejs` plugins
 * have `icon == 0` and fetch metadata/icons dynamically from `/api/v1/modes`.
 */
@Serializable(with = Mode.Serializer::class)
class Mode private constructor(
    val id: String,
    val fallbackName: String,
    val fallbackLabel: String,
    val fallbackAccent: Long,
    val vertical: Boolean,
    /** The desktop's mode icon, copied from internal/app (0 for runtime-installed plugins). */
    @DrawableRes val icon: Int,
) {
    val name: String = id.uppercase()

    override fun equals(other: Any?): Boolean = (other is Mode) && id == other.id
    override fun hashCode(): Int = id.hashCode()
    override fun toString(): String = name

    object Serializer : KSerializer<Mode> {
        override val descriptor: SerialDescriptor =
            PrimitiveSerialDescriptor("dev.margbug.mydouyin.tv.core.Mode", PrimitiveKind.STRING)

        override fun serialize(encoder: Encoder, value: Mode) {
            encoder.encodeString(value.id)
        }

        override fun deserialize(decoder: Decoder): Mode {
            val raw = decoder.decodeString().trim().lowercase()
            if (raw.isEmpty()) throw SerializationException("Mode id cannot be blank")
            return of(raw)
        }
    }

    companion object {
        private val interned = ConcurrentHashMap<String, Mode>()
        private val validIdRegex = Regex("^[a-z0-9][a-z0-9_-]*$")

        private fun builtin(
            id: String,
            fallbackName: String,
            fallbackLabel: String,
            fallbackAccent: Long,
            vertical: Boolean,
            @DrawableRes icon: Int,
        ): Mode {
            val m = Mode(id, fallbackName, fallbackLabel, fallbackAccent, vertical, icon)
            interned[id] = m
            return m
        }

        val TVBOX: Mode = builtin("tvbox", "MyTV", "影视", 0xFF7C5CFF, false, R.drawable.mode_tvbox)
        val BILI: Mode = builtin("bili", "MyBili", "哔哩哔哩", 0xFFFB7299, false, R.drawable.mode_bili)
        val HONGGUO: Mode = builtin("hongguo", "MyHongguo", "红果", 0xFFFF4D3D, true, R.drawable.mode_hongguo)
        val RENREN: Mode = builtin("renren", "MyRenren", "人人视频", 0xFF0A84FF, false, R.drawable.mode_renren)
        val YOUTUBE: Mode = builtin("youtube", "MyYouTube", "YouTube", 0xFFFF0033, false, R.drawable.mode_youtube)
        val DOUYIN: Mode = builtin("douyin", "MyDouyin", "抖音", 0xFFFE2C55, true, R.drawable.mode_douyin)
        val TIKTOK: Mode = builtin("tiktok", "MyTikTok", "TikTok", 0xFF25F4EE, true, R.drawable.mode_tiktok)
        val LIVE: Mode = builtin("live", "MyLive", "聚合直播", 0xFF10B981, false, R.drawable.mode_live)
        val FANQIE: Mode = builtin("fanqie", "MyFanqie", "番茄小说", 0xFFFA541C, false, R.drawable.mode_fanqie)
        val XIMALAYA: Mode = builtin("ximalaya", "MyXimalaya", "喜马拉雅", 0xFFF86442, false, R.drawable.mode_ximalaya)
        // Keep the legacy icon and reader identity. The market now controls membership via /modes.
        val WEREAD: Mode = builtin("weread", "MyWXRead", "微信读书", 0xFF1E88E5, false, R.drawable.mode_weread)
        val DONGPIAN: Mode = builtin("dongpian", "MyDongpian", "懂片帝", 0xFF6366F1, false, R.drawable.mode_dongpian)

        /** Canonical built-in mode list in default order. */
        val entries: List<Mode> = listOf(
            TVBOX, BILI, HONGGUO, RENREN, YOUTUBE, DOUYIN, TIKTOK, LIVE, FANQIE, XIMALAYA, DONGPIAN,
        )

        /** Preinstalled plugins among [entries]: they can be uninstalled, and are then not among the core's modes (#879). */
        val removable: Set<Mode> = setOf(DONGPIAN)

        /** Interns and returns a [Mode] for any built-in or runtime plugin [id]. */
        fun of(id: String): Mode {
            val key = id.trim().lowercase()
            require(key.isNotEmpty()) { "Mode id cannot be blank" }
            interned[key]?.let { return it }
            val defaultName = key.replaceFirstChar { it.uppercase() }
            val created = Mode(
                id = key,
                fallbackName = defaultName,
                fallbackLabel = key,
                fallbackAccent = 0xFF6366F1,
                vertical = false,
                icon = 0,
            )
            return interned.putIfAbsent(key, created) ?: created
        }

        /** Parses a non-blank mode ID (built-in or runtime plugin), returning null for empty, "all", or malformed input. */
        fun fromId(id: String): Mode? {
            val key = id.trim().lowercase()
            if (key.isEmpty() || key == "all" || !validIdRegex.matches(key)) return null
            return of(key)
        }
    }
}

const val LAYOUT_FEED = "feed"
const val LAYOUT_WATERFALL = "waterfall"
const val LAYOUT_TIMELINE = "timeline"

@Serializable
data class ModeInfo(
    val id: Mode,
    val name: String = id.fallbackName,
    val label: String = id.fallbackLabel,
    val group: String = "",
    val accentColor: String = "",
    val isVertical: Boolean = id.vertical,
    val ready: Boolean = true,
    val signedIn: Boolean = false,
    val needsLogin: Boolean = false,
    val needsProxy: Boolean = false,
    val capabilities: List<String> = emptyList(),
    val iconUrl: String = "",
    val isPlugin: Boolean = false,
    val layout: String = "",
    val player: PluginPlayer = PluginPlayer(),
    /** Its own login pages to show in a WebView: MyLive has one per platform. */
    val webLogins: List<WebLogin> = emptyList(),
    /** Its QR logins when it has one per site: MyLive. */
    val qrLogins: List<QrLogin> = emptyList(),
) {
    val isFeedLayout: Boolean get() = layout.equals(LAYOUT_FEED, ignoreCase = true)

    /** A community of posts (小红书, Instagram, 推特): each work is one post and its comments, not a film (#1484). */
    val isSocialLayout: Boolean
        get() = layout.equals(LAYOUT_WATERFALL, ignoreCase = true) || layout.equals(LAYOUT_TIMELINE, ignoreCase = true)
}

/** How a plugin asks for its works to be played (internal/plugin PlayerSpec, #1449); the user's own choice wins. */
@Serializable
data class PluginPlayer(val flow: String = "", val fit: String = "", val title: String = "") {
    val hidesTitle: Boolean get() = title == "hidden"

    /** The scale [fit] names, null when the plugin leaves it to the settings. */
    val scale: VideoScaleMode?
        get() = when (fit) {
            "cover" -> VideoScaleMode.CROP_ZOOM
            "contain" -> VideoScaleMode.FIT_CENTER
            else -> null
        }
}

@Serializable
data class ModesResponse(val modes: List<ModeInfo> = emptyList())

@Serializable
enum class Aspect(val ratio: Float) {
    @SerialName("16:9") LANDSCAPE(16f / 9f),
    @SerialName("2:3") POSTER(2f / 3f),
    @SerialName("3:4") PORTRAIT(3f / 4f),
    @SerialName("9:16") VERTICAL(9f / 16f),
}

@Serializable
enum class CoverFormat { @SerialName("auto") AUTO, @SerialName("heic") HEIC }

@Serializable
data class MediaCard(
    val source: Mode,
    val id: String,
    val title: String = "",
    val subtitle: String = "",
    val author: String = "",
    val authorId: String = "",
    val cover: String = "",
    val coverFormat: CoverFormat = CoverFormat.AUTO,
    val aspect: Aspect = Aspect.LANDSCAPE,
    val badge: String = "",
    val score: String = "",
    val durationSec: Int = 0,
    val progressSec: Int = 0,
    val episode: Int = 0,
    val totalEpisodes: Int = 0,
    val ref: Long = 0,
    val isLive: Boolean = false,
    val isVertical: Boolean = false,
    /** RFC 3339 or absent: the core reads it as Go `*time.Time`, which rejects "". */
    val watchedAt: String? = null,
    val extra: JsonObject = EmptyExtra,
) {
    val isCollection: Boolean get() =
        (source == Mode.DOUYIN && id.startsWith("mix:")) ||
            (source == Mode.BILI && (id.startsWith("ugc_season:") || id.startsWith("fav_folder:")))

    /** A directory of a MyTV site (易搜's results, an AList drive) or of a plugin (MyWebDAV): it lists cards rather than playing (#1411). */
    val isFolder: Boolean get() = (extra["folder"] as? JsonPrimitive)?.booleanOrNull == true
}

@Serializable
enum class ChannelKind {
    @SerialName("shelves") SHELVES,
    @SerialName("grid") GRID,
    @SerialName("short_feed") SHORT_FEED,
    @SerialName("live") LIVE,
    @SerialName("mine") MINE,
    @SerialName("sources") SOURCES,
    @SerialName("disk") DISK,
}

/** A 抖音私信 conversation as its list shows it (#703); [lastAt] is Unix ms. */
@Serializable
data class DmConversation(
    val id: String,
    val name: String = "",
    val avatar: String = "",
    val group: Boolean = false,
    val lastText: String = "",
    val lastAt: Long = 0,
    val unread: Int = 0,
)

@Serializable
enum class DmKind {
    @SerialName("text") TEXT,
    @SerialName("tip") TIP,
    @SerialName("sticker") STICKER,
    @SerialName("share") SHARE,
    @SerialName("picture") PICTURE,
}

/** One 私信: [image] a sticker's, [share] the work a share opens (#703). */
@Serializable
data class DmMessage(
    val kind: DmKind = DmKind.TEXT,
    val mine: Boolean = false,
    val sender: String = "",
    val senderAvatar: String = "",
    val text: String = "",
    val image: String = "",
    val share: MediaCard? = null,
    val at: Long = 0,
)

@Serializable
data class DmInbox(val conversations: List<DmConversation> = emptyList())

/** A conversation's messages, oldest first. */
@Serializable
data class DmThread(val conversation: DmConversation, val messages: List<DmMessage> = emptyList())

/** A friend or group chat offered by Douyin's share panel (#1340). */
@Serializable
data class DouyinShareFriend(
    val id: String,
    val uid: String = "",
    val name: String = "",
    val nickname: String = "",
    val avatar: String = "",
    val group: Boolean = false,
) {
    /** Stable key separating a user ID from a group short ID. */
    val cacheKey: String get() = if (group) "g|$id" else "u|$id"
}

/** `GET /api/v1/douyin/share/friends`. */
@Serializable
data class DouyinShareFriends(val friends: List<DouyinShareFriend> = emptyList())

/** `POST /api/v1/douyin/share`. */
@Serializable
data class DouyinShareRequest(
    val videoId: String,
    val targetId: String,
    val name: String,
    val avatar: String = "",
    val group: Boolean = false,
    val note: String = "",
)

/** Returned by `POST /api/v1/douyin/share`. */
@Serializable
data class DouyinShareResult(
    val ok: Boolean = false,
    val unconfirmed: Boolean = false,
    val noteError: String = "",
    val message: String = "",
)

@Serializable
data class ChannelTab(val id: String, val title: String, val kind: ChannelKind = ChannelKind.SHELVES)

@Serializable
data class ChannelsResponse(
    val channels: List<ChannelTab> = emptyList(),
    /** Every tab, hidden ones too, for 设置 to offer; only 抖音 and MyTV, whose core settings hide tabs, send it (#753). */
    val all: List<ChannelTab> = emptyList(),
)

@Serializable
data class FilterOption(val value: String, val label: String)

/** The Picks feed represents 全部 with an empty filter value, settings with ID 0. */
val FilterOption.pickId: Int get() = value.ifEmpty { "0" }.toInt()

@Serializable
data class FilterGroup(val key: String, val label: String, val options: List<FilterOption> = emptyList())

@Serializable
data class Shelf(
    val id: String,
    val title: String,
    val aspect: Aspect = Aspect.LANDSCAPE,
    val items: List<MediaCard> = emptyList(),
    val hasMore: Boolean = false,
    val cursor: String = "",
    /** How a plugin's home asks for it to show: [SHELF_HERO], [SHELF_TOP10] or, "", a plain rail (#1828). */
    val type: String = "",
)

const val SHELF_HERO = "hero"
const val SHELF_TOP10 = "top10"

@Serializable
data class FeedPage(
    val hero: MediaCard? = null,
    val shelves: List<Shelf> = emptyList(),
    val items: List<MediaCard> = emptyList(),
    val filters: List<FilterGroup> = emptyList(),
    val nextCursor: String = "",
    val hasMore: Boolean = false,
    /** Reads the items before these, in a list opened part way down; "" at its top (#1399). */
    val prevCursor: String = "",
    /** Why [items] did not come when [hero] did; empty items without it are all there are. */
    val itemsError: ErrorDetail? = null,
)

@Serializable
data class Episode(
    val index: Int,
    val id: String = "",
    val title: String = "",
    val ref: Long = 0,
    val durationSec: Int = 0,
    val url: String = "",
    val extra: JsonObject = EmptyExtra,
    /** Played through (红果 only, #773). */
    val watched: Boolean = false,
)

@Serializable
data class Route(val id: String, val name: String = "", val episodes: List<Episode> = emptyList())

/** Reads a card that may be a placeholder `{}` (contract §5 `Detail.card`) as null. */
object OptionalCardSerializer : KSerializer<MediaCard?> {
    override val descriptor = JsonObject.serializer().descriptor
    override fun deserialize(decoder: Decoder): MediaCard? {
        val obj = (decoder as JsonDecoder).decodeJsonElement() as? JsonObject ?: return null
        if ("source" !in obj || "id" !in obj) return null
        return runCatching { decoder.json.decodeFromJsonElement(MediaCard.serializer(), obj) }.getOrNull()
    }
    override fun serialize(encoder: Encoder, value: MediaCard?) {
        val json = (encoder as JsonEncoder).json
        encoder.encodeJsonElement(value?.let { json.encodeToJsonElement(MediaCard.serializer(), it) } ?: JsonObject(emptyMap()))
    }
}

@Serializable
data class PostRun(val text: String, val url: String = "")

@Serializable
data class PostBlock(
    val kind: String,
    val runs: List<PostRun> = emptyList(),
    val imageIndex: Int = 0,
    val ratio: Float = 0f,
)

@Serializable
data class PostBody(val title: String = "", val blocks: List<PostBlock>, val images: List<String> = emptyList())

@Serializable
data class HongguoUpdatesResult(
    val checked: Int = 0,
    val updated: Int = 0,
    /** The 出品方 followed that put out dramas not seen yet (#1707). */
    val producers: Int = 0,
)

@Serializable
data class Detail(
    @Serializable(with = OptionalCardSerializer::class)
    val card: MediaCard? = null,
    val description: String = "",
    val tags: List<String> = emptyList(),
    val year: String = "",
    val area: String = "",
    val actors: List<String> = emptyList(),
    /** 红果's whole cast, where [actors] has two of them (#1817). */
    val cast: List<CastPerson> = emptyList(),
    val routes: List<Route> = emptyList(),
    val resumeRouteId: String = "",
    val resumeEpisodeIndex: Int = 0,
    val resumePositionSec: Int = 0,
    val related: List<MediaCard> = emptyList(),
    val canCollect: Boolean = false,
    val collected: Boolean = false,
    val canFollow: Boolean = false,
    val followed: Boolean = false,
    val postBody: PostBody? = null,
    /** The sites that have a title several of MyTV's do, and why none of them opened (#1411). */
    val sources: List<MediaSource> = emptyList(),
    val notice: String = "",
)

/** Someone who made a drama, whose works are the creator feed of [id] (internal/core CastPerson). */
@Serializable
data class CastPerson(val id: String, val name: String, val avatar: String = "", val role: String = "")

/** A title on one of MyTV's sites; [id] is a card id. */
@Serializable
data class MediaSource(val id: String, val name: String = "", val note: String = "", val active: Boolean = false) {
    val label: String get() = listOf(name, note).filter { it.isNotEmpty() }.joinToString(" · ")
}

@Serializable
data class PlayRequest(
    val source: Mode,
    val id: String,
    val routeId: String = "",
    val episodeIndex: Int = 0,
    val episodeId: String = "",
    val quality: String = "",
    val extra: JsonObject = EmptyExtra,
    val audioQuality: String = "",
    /** The language track of a dubbed YouTube video (an [PlaySession.audioTracks] id); "" is the original. */
    val audioTrack: String = "",
    /** Keeps the older live sessions playing beside this live one (a live grid); null is omitted. */
    val keepLive: Boolean? = null,
    /** On mobile data, the most lines a video may start in when [quality] names none (#875); null is omitted. */
    val maxHeight: Int? = null,
    val livePreview: Boolean? = null,
)

enum class StreamType { HLS, DASH, PROGRESSIVE }

@Serializable
data class QualityOption(val id: String, val label: String = id, val active: Boolean = false)

@Serializable
data class RouteOption(
    val id: String,
    val name: String = id,
    val active: Boolean = false,
    /** The playing video's number in a 抖音 合集, 0 for unknown (#1687). */
    val episode: Int = 0,
    /** An inactive route's list when the core sends it along, as Bili's 合集 beside 选集 (#699). */
    val episodes: List<Episode> = emptyList(),
)

@Serializable
enum class SubtitleFormat { @SerialName("vtt") VTT, @SerialName("srt") SRT }

@Serializable
data class SubtitleTrack(
    val id: String,
    val label: String = id,
    val lang: String = "",
    val url: String = "",
    val format: SubtitleFormat = SubtitleFormat.VTT,
    val bilingual: Boolean = false,
)

@Serializable
enum class DanmakuMode { @SerialName("vod") VOD, @SerialName("live") LIVE, @SerialName("none") NONE }

@Serializable
data class DanmakuInfo(
    val supported: Boolean = false,
    val mode: DanmakuMode = DanmakuMode.NONE,
    val endpoint: String = "",
    val wsEndpoint: String = "",
)

@Serializable
data class PlayActions(
    val canLike: Boolean = false,
    val liked: Boolean = false,
    val canCollect: Boolean = false,
    val collected: Boolean = false,
    val canFollow: Boolean = false,
    val followed: Boolean = false,
    val likeCount: Long = 0,
    val commentCount: Long = 0,
    val coined: Boolean = false,
    val coinCount: Long = 0,
    val favoriteCount: Long = 0,
    val shareCount: Long = 0,
)

/**
 * A stretch of a video SponsorBlock marked (#758): [action] skip or mute over [startSec]..[endSec], poi a
 * highlight at [startSec], full the whole video. [category] is SponsorBlock's (sponsor, intro, outro, ...).
 */
@Serializable
data class SkipSegment(
    val id: String,
    val category: String,
    val action: String,
    val startSec: Double,
    val endSec: Double,
)

@Serializable
data class Chapter(val title: String, val startSec: Int, val endSec: Int = 0, val cover: String = "")

@Serializable
data class PlaySession(
    val sessionId: String,
    val source: Mode,
    val id: String,
    val title: String = "",
    val subtitle: String = "",
    val author: String = "",
    val authorId: String = "",
    /** [MediaCard.authorToken] of the playing work. */
    val authorToken: String = "",
    val authorAvatar: String = "",
    val cover: String = "",
    /** The uploader's description (Bili videos, #811). */
    val description: String = "",
    /** The day a short video was posted, as "2026-12-13" (#1467). */
    val pubTime: String = "",
    /** When it was posted, in Unix seconds; 0 where the site gave no time (#1865). */
    val publishedAt: Long = 0,
    /** The region it was posted from, as "广东"; empty where the site names none. */
    val ipLabel: String = "",
    /** 抖音's words that AI made it or may have, as "作者声明：内容由 AI 生成"; empty for none (#1685). */
    val aiNotice: String = "",
    val isLive: Boolean = false,
    /** The live stream's playlist holds its past, to seek in (YouTube's DVR, #1863). */
    val liveDvr: Boolean = false,
    val isVertical: Boolean = false,
    val aspectRatio: Float = 16f / 9f,
    val streamUrl: String,
    /** "hls" in the contract example; anything else falls back to the URL's extension. */
    val streamType: String = "",
    /** A live room's page on its site, to share (#1944). */
    val webUrl: String = "",
    /** The CDN node a live stream comes from, and "flv" or "hls" as it sends it: [streamUrl] is the core's own. */
    val streamHost: String = "",
    val streamProtocol: String = "",
    val headers: Map<String, String> = emptyMap(),
    val audioUrl: String = "",
    val volumeGain: Float = 1f,
    val durationSec: Int = 0,
    val resumePositionSec: Int = 0,
    val skipIntroSec: Int = 0,
    val skipOutroSec: Int = 0,
    /** The user sets the two for the title, as its site does not say them ([SkipRule]). */
    val canSetSkip: Boolean = false,
    val qualities: List<QualityOption> = emptyList(),
    val audioQualities: List<QualityOption> = emptyList(),
    /** A dubbed video's languages (YouTube), shown as 音轨 when there is more than one. */
    val audioTracks: List<QualityOption> = emptyList(),
    val routes: List<RouteOption> = emptyList(),
    val episodes: List<Episode> = emptyList(),
    val currentEpisodeIndex: Int = 0,
    val chapters: List<Chapter> = emptyList(),
    val subtitles: List<SubtitleTrack> = emptyList(),
    val danmaku: DanmakuInfo = DanmakuInfo(),
    val actions: PlayActions = PlayActions(),
    val nextCard: MediaCard? = null,
    val videoCodec: String = "",
    /** Where the seek preview frames come from ([SeekPreview]), "" when there are none (#861). */
    val seekPreviewEndpoint: String = "",
    /** Who is on mic in the live room, read again as it plays ([LiveGuest]); "" where the platform does not tell (#1973). */
    val liveGuestsEndpoint: String = "",
    /** The stretches the SponsorBlock community marked (YouTube, #758), to skip or color on the bar. */
    val skipSegments: List<SkipSegment> = emptyList(),
    /** 红果: which season of how many and the score, beside the title (#1122); 追剧 is [actions]. */
    val drama: DramaInfo? = null,
    /** A 图文 post's pictures (#1388), [streamUrl] being the music under them; only for [CoreClient.showsPhotos]. */
    val photos: List<SessionPhoto> = emptyList(),
) {
    val streamKind: StreamType
        get() = when (streamType.lowercase()) {
            "hls", "m3u8" -> StreamType.HLS
            "dash", "mpd" -> StreamType.DASH
            "mp4", "progressive", "flv", "mkv", "ts", "m4a", "mp3", "aac" -> StreamType.PROGRESSIVE
            else -> {
                val path = streamUrl.substringBefore('?').lowercase()
                when {
                    path.endsWith(".m3u8") -> StreamType.HLS
                    path.endsWith(".mpd") -> StreamType.DASH
                    else -> StreamType.PROGRESSIVE
                }
            }
        }
}

/**
 * Someone on mic in a live room besides its host (internal/core LiveGuest): [id] is the live card of their own room,
 * "" when they are not on air, and [seat] where the picture shows them, null where the stream does not tell.
 */
@Serializable
data class LiveGuest(val id: String = "", val name: String = "", val authorId: String = "", val avatar: String = "", val seat: LiveSeat? = null)

/** A part of a live picture, in parts of its width and height. */
@Serializable
data class LiveSeat(val x: Float, val y: Float, val w: Float, val h: Float)

@Serializable
data class LiveGuestsResponse(val guests: List<LiveGuest> = emptyList())

/**
 * One picture of a 图文 post, its size 0 where unknown (internal/core SessionPhoto). [liveUrl] is a 实况 picture's
 * clip, a silent MP4 of [liveMs] while the session lives; "" for a still one (#1761).
 */
@Serializable
data class SessionPhoto(val url: String, val width: Int = 0, val height: Int = 0, val liveUrl: String = "", val liveMs: Long = 0) {
    val isLive: Boolean get() = liveUrl.isNotEmpty()
}

/** A drama's place among its seasons, [seasonCount] 0 for a single season, and its score (internal/core DramaInfo). */
@Serializable
data class DramaInfo(
    val seasonNumber: Int = 0,
    val seasonCount: Int = 0,
    val score: String = "",
    /** The drama's 出品方 when it has an account (#1826). */
    val producer: CastPerson? = null,
)

/**
 * Body of `POST /api/v1/play/progress` (internal/core ProgressReport). [card] is what the hub
 * stores for "继续观看": without its title and cover the history row is blank.
 */
@Serializable
data class ProgressReport(
    val sessionId: String,
    val source: Mode,
    val id: String,
    val episodeIndex: Int = 0,
    val ref: Long = 0,
    val positionSec: Int,
    val durationSec: Int,
    val finished: Boolean = false,
    val flush: Boolean = false,
    val card: MediaCard,
    val episodeId: String = "",
)

/** The 抖音 合集 a video belongs to; its id is also the feed channel of its episodes. */
internal val PlaySession.douyinMix: RouteOption?
    get() = routes.firstOrNull { source == Mode.DOUYIN && it.id.startsWith("mix:") }
        ?.let { if (it.active) it.copy(episode = currentEpisodeIndex + 1) else it }

/** "合集 · 某某某 · 第3集", as iOS has it. */
internal val RouteOption.mixLabel: String
    get() = listOfNotNull("合集", name.takeIf { it != "合集" }, episode.takeIf { it > 0 }?.let { "第${it}集" }).joinToString(" · ")

internal val PlaySession.isDouyinShortVideo: Boolean
    get() = source == Mode.DOUYIN && !isLive && episodes.size <= 1 && !id.startsWith("mix:")

/**
 * Swiped through with the phone held one way (#633, 小红书 #1723): 横屏 turns it for one video, and a wide video does
 * so by itself only under 横屏视频自动横屏播放.
 */
/** A 红果 drama, or a plugin's short drama, which plays the same way (#1825). */
internal val PlaySession.isShortDrama: Boolean
    get() = source == Mode.HONGGUO || drama != null

internal val MediaCard.isShortDrama: Boolean
    get() = source == Mode.HONGGUO || (extra["contentKind"] as? JsonPrimitive)?.contentOrNull == "short_drama"

internal val PlaySession.turnsForOneVideo: Boolean
    get() = isDouyinShortVideo || source.isXhs && !isLive

internal val Mode.isXhs: Boolean get() = id == "xhs"

@Serializable
enum class InteractAction {
    @SerialName("like") LIKE,
    @SerialName("dislike") DISLIKE,
    @SerialName("collect") COLLECT,
    @SerialName("follow") FOLLOW,
    @SerialName("coin") COIN,
    @SerialName("triple") TRIPLE,
    /** 不看此频道 (YouTube, #758): the channel named by [InteractRequest.authorId] leaves the recommendations. */
    @SerialName("block") BLOCK,
    @SerialName("removeRecent") REMOVE_RECENT,
}

@Serializable
data class InteractRequest(
    val source: Mode,
    val id: String,
    val action: InteractAction,
    val on: Boolean = true,
    val authorId: String = "",
    /** The [CollectFolder] a collect goes to; null is the mode's default (YouTube: 稍后观看). */
    val folderId: String? = null,
)

/** YouTube's 稍后观看 playlist ID (yt.WatchLaterID), the folder a collect without one goes to. */
const val WATCH_LATER_FOLDER = "WL"

/**
 * A folder a video can be collected into, such as one of YouTube's playlists (#758): GET
 * /modes/{mode}/folders?id= lists them for a video, [contains] saying whether each holds it.
 */
@Serializable
data class CollectFolder(
    val id: String,
    val title: String = "",
    val private: Boolean = false,
    val contains: Boolean = false,
)

@Serializable
data class CollectFoldersResponse(val folders: List<CollectFolder> = emptyList())

/** POST /modes/{mode}/folders: a new folder named [title], holding video [id] when one is given. */
@Serializable
data class CollectFolderCreate(val title: String, val private: Boolean = false, val id: String = "")

@Serializable
data class Comment(
    val id: String,
    val author: String = "",
    val avatar: String = "",
    val text: String = "",
    val timeText: String = "",
    val likeCount: Long = 0,
    val replyCount: Long = 0,
    val replies: List<CommentReply> = emptyList(),
    val images: List<String> = emptyList(),
    val location: String = "",
    val replyTo: String = "",
    /** The comment or reply this comment answers, when the site reports it. */
    val replyToReplyId: String = "",
    val score: String = "",
    val liked: Boolean = false,
    val pinned: Boolean = false,
    val level: Int = 0,
    val vip: Boolean = false,
    val isAuthor: Boolean = false,
    /** [text] split into runs drawn differently; empty when the text is plain. */
    val segments: List<CommentSegment> = emptyList(),
    /** Whether `POST /modes/{mode}/comments/translate` has anything to do for [text]. */
    val translatable: Boolean = false,
)

/**
 * A run of a comment's text, or of a creator's signature: kind is "text", "emote" (drawn from [url]), "mention", "url"
 * or "search". A signature's mention opens [authorId]'s page.
 */
@Serializable
data class CommentSegment(val kind: String = "text", val text: String = "", val url: String = "", val size: Int = 0, val authorId: String = "")

@Serializable
data class CommentReply(
    val author: String = "",
    val text: String = "",
    val images: List<String> = emptyList(),
    val id: String = "",
    val avatar: String = "",
    val replyTo: String = "",
    val replyToReplyId: String = "",
    val timeText: String = "",
    val location: String = "",
    val likeCount: Long = 0,
    val liked: Boolean = false,
    val segments: List<CommentSegment> = emptyList(),
    val translatable: Boolean = false,
)

@Serializable
data class CommentPage(
    val items: List<Comment> = emptyList(),
    val nextCursor: String = "",
    val hasMore: Boolean = false,
    /** Whether `POST /modes/{mode}/comments` takes a comment here. */
    val canPost: Boolean = false,
    /** Whether `POST /modes/{mode}/comments/like` likes these comments and their replies. */
    val canLike: Boolean = false,
    val total: Long = 0,
    /** Douyin's 大家都在搜 for the video, on the first page (#1683). */
    val searchWord: String = "",
)

/** `POST /api/v1/modes/{mode}/comments`: a comment on [id], or with [replyId] a reply in that thread. */
@Serializable
data class CommentPostRequest(
    val id: String,
    val text: String,
    val replyId: String? = null,
    val replyToReplyId: String? = null,
)

/** `POST /api/v1/modes/{mode}/comments/like`: comment [commentId] under item [id], with [reply] one in a comment's thread. */
@Serializable
data class CommentLikeRequest(val id: String, val commentId: String, val like: Boolean, val reply: Boolean = false)

@Serializable
data class CommentLikeResult(val liked: Boolean = false)

/** `POST /api/v1/modes/{mode}/comments/translate`: [texts], answered in Chinese, "" for one that is already or could not be. */
@Serializable
data class CommentTranslationTexts(val texts: List<String>)

/** `GET /api/v1/modes/{mode}/emotes`: the comment emote panel's tabs. */
@Serializable
data class EmotePanel(val packages: List<EmotePackage> = emptyList())

/** One tab; in a [text] tab (kaomoji) the emotes have no picture and go in as they read. */
@Serializable
data class EmotePackage(
    val id: String = "",
    val title: String = "",
    val icon: String = "",
    val text: Boolean = false,
    val emotes: List<Emote> = emptyList(),
)

@Serializable
data class Emote(val text: String = "", val url: String = "")

/** `POST /api/v1/modes/{mode}/ai_search` for a plugin declaring `ai_search`. */
@Serializable
data class AISearchRequest(val prompt: String)

@Serializable
data class AISearchResponse(val answer: String = "", val items: List<MediaCard> = emptyList())

/** One card of `GET /api/v1/plugins/market`; [state] is not_installed, installed or update_available. */
@Serializable
data class PluginMarketItem(
    val id: String,
    val label: String = id,
    val description: String = "",
    val author: String = "",
    val version: String = "",
    val installedVersion: String = "",
    val state: String = "not_installed",
    val group: String = "",
    val accentColor: String = "",
    val capabilities: List<String> = emptyList(),
    val tags: List<String> = emptyList(),
    val official: Boolean = false,
    val iconUrl: String = "",
    /** The subscription ([TvSettings.pluginMarketURLs]) that carries it, "" for the official market. */
    val source: String = "",
    /** Installing it puts the subscription's plugin in the place of an official one. */
    val replacesOfficial: Boolean = false,
)

@Serializable
data class PluginMarketResponse(
    val plugins: List<PluginMarketItem> = emptyList(),
    /** Why a source could not be read. */
    val warning: String = "",
)

@Serializable
data class InstalledPlugin(val id: String, val label: String = "", val version: String = "")

/** `POST /api/v1/plugins`: the plugin a package held. */
@Serializable
data class PluginInstallResult(val plugin: InstalledPlugin)

/** A television on the LAN the core can send a stream to (#1587). */
@Serializable
data class CastDevice(val id: String, val name: String)

/** What a television was sent. */
@Serializable
data class CastSession(val device: CastDevice, val title: String = "")

/** `GET /api/v1/cast/devices`: a fresh scan, some 3 s long, and the cast under way. */
@Serializable
data class CastStatus(val devices: List<CastDevice> = emptyList(), val casting: CastSession? = null)

@Serializable
data class CastRequest(val sessionId: String, val deviceId: String, val title: String)

/** `POST /api/v1/downloads`: one episode of a card at a quality, and the card shown while it saves. */
@Serializable
data class DownloadRequest(
    val source: Mode,
    val id: String,
    val title: String = "",
    val subtitle: String = "",
    val author: String = "",
    val cover: String = "",
    val aspect: String = "",
    val routeId: String = "",
    val episodeIndex: Int = 0,
    val episodeId: String = "",
    val quality: String = "",
    val audioQuality: String = "",
)

/**
 * One offline download; the `download.updated` event carries the same shape. [status] is queued,
 * downloading, completed, failed or canceled; [streamType] "progressive" is one file at [filePath],
 * "hls" a local playlist the core serves at [fileUrl].
 */
@Serializable
data class DownloadItem(
    val jobId: String,
    val source: Mode,
    val id: String = "",
    val title: String = "",
    val subtitle: String = "",
    val author: String = "",
    val cover: String = "",
    val aspect: String = "",
    val episodeIndex: Int = 0,
    val episodeId: String = "",
    val quality: String = "",
    val mediaType: String = "",
    val streamType: String = "",
    val status: String = "",
    /** 0..1. */
    val progress: Double = 0.0,
    val bytesDone: Long = 0,
    val bytesTotal: Long = 0,
    val filePath: String = "",
    val fileUrl: String = "",
    /** The danmaku saved with the file, as [DanmakuInfo.endpoint]; empty when there are none (#1536). */
    val danmakuEndpoint: String = "",
    /** The title's episodes, downloaded or not; 0 when unknown. */
    val totalEpisodes: Int = 0,
    /** Where the episode was left; 0 at its start, or once [watched] through (#1542). */
    val positionSec: Int = 0,
    val durationSec: Int = 0,
    val watched: Boolean = false,
    val skipIntroSec: Int = 0,
    val skipOutroSec: Int = 0,
    val canSetSkip: Boolean = false,
    val error: String = "",
    val createdAt: String = "",
    val updatedAt: String = "",
)

/** One of 番茄's 自定义书源 (#1652); one not [readable] only finds books. */
@Serializable
data class FanqieSource(val id: String, val name: String = "", val baseUrl: String = "", val enabled: Boolean = false, val readable: Boolean = false)

/** What each `/api/v1/fanqie/sources` call answers: the sources as they are then, and how many an import [added]. */
@Serializable
data class FanqieSources(val sources: List<FanqieSource> = emptyList(), val added: Int = 0)

@Serializable
internal data class FanqieSourceImport(val text: String)

@Serializable
internal data class FanqieSourceUpdate(val enabled: Boolean)

/** A comic's chapter, which the reader opens and no player (#1652). */
val DownloadItem.isComic: Boolean get() = mediaType == "comic"

/** What one download of a title is counted in. */
val DownloadItem.unit: String get() = if (isComic) "话" else "集"

/** The seconds left out at either end of each episode of the title [id] (#1542); both 0 for none. */
@Serializable
data class SkipRule(val id: String, val introSec: Int = 0, val outroSec: Int = 0)

@Serializable
data class DownloadsResponse(val items: List<DownloadItem> = emptyList())

@Serializable
data class SearchSection(
    val source: Mode,
    val kind: String = "",
    val label: String = source.fallbackLabel,
    val items: List<MediaCard> = emptyList(),
    val error: String = "",
    val nextCursor: String = "",
    /** Fetches the search's other sections, which come after these to a staged search (#1690). */
    val restCursor: String = "",
    val errorCode: String = "",
    /** The verification [error] asks for, which this device can show itself (#1748). */
    val verify: VerifyChallenge? = null,
    val localType3: List<String> = emptyList(),
    val skippedType3: List<String> = emptyList(),
    /**
     * What a single-mode search can be narrowed by (YouTube's 上传时间/排序/类型, #758): the search's
     * filter parameter picks an option of each group, as a feed's does.
     */
    val filters: List<FilterGroup> = emptyList(),
) {
    /** Stable key within a SearchResponse when a mode returns multiple categorized sections. */
    val sectionKey: String get() = if (kind.isEmpty()) source.id else "${source.id}:$kind"
}

@Serializable
data class SearchResponse(val sections: List<SearchSection> = emptyList())

@Serializable
data class SuggestResponse(
    val suggestions: List<String> = emptyList(),
    val hot: List<String> = emptyList(),
    val recent: List<String> = emptyList(),
)

/**
 * One danmaku. `mode` and `color` arrive as Bilibili-style numbers (1/4/5, 16777215)
 * or as words/hex strings; the lenient decoder keeps both as text and [DanmakuItem] reads either.
 */
@Serializable
data class DanmakuItem(
    val timeSec: Double = 0.0,
    val text: String,
    val color: String = "",
    val mode: String = "",
    val size: Int = 25,
    val user: String = "",
    val badge: String = "",
)

/** The 1-based episode number a card carries (0 = none) as the 0-based index [PlayRequest] wants. */
val MediaCard.episodeIndex: Int get() = (episode - 1).coerceAtLeast(0)

/** A plugin's episode as the core words it, 第2季 第1集, on an episode or on a history card; "" where it has none. */
val Episode.episodeLabel: String get() = extra["episodeLabel"]?.jsonPrimitive?.contentOrNull.orEmpty()
val MediaCard.episodeLabel: String get() = extra["episodeLabel"]?.jsonPrimitive?.contentOrNull.orEmpty()

/** [episodeLabel] without the season, for a list that already names it. */
val Episode.shortTitle: String get() = extra["shortTitle"]?.jsonPrimitive?.contentOrNull.orEmpty()

/** True when the episode's number alone does not say which it is, as its season counts from 1 again. */
val Episode.hasSeason: Boolean get() = episodeLabel != shortTitle

/** True when this card represents a creator/user profile (e.g. Douyin user search). */
val MediaCard.isUserCard: Boolean
    get() = extra["kind"]?.jsonPrimitive?.contentOrNull == "user" || id.startsWith("user:")

/** True when this card represents a non-video dynamic post (picture, text, or forwarded post), a photo note included. */
val MediaCard.isDynamicPostCard: Boolean
    get() {
        val kind = extra["kind"]?.jsonPrimitive?.contentOrNull
        val contentKind = extra["contentKind"]?.jsonPrimitive?.contentOrNull
        return kind.equals("dynamic", ignoreCase = true) ||
            contentKind.equals("dynamic", ignoreCase = true) ||
            contentKind.equals("post", ignoreCase = true) ||
            id.startsWith("dyn:") ||
            id.startsWith("opus:") ||
            isPhotoNote
    }

/** A note community plugin's photo note (小红书图文): its pictures come from the detail, it has no stream (#1100). */
val MediaCard.isPhotoNote: Boolean
    get() = extra["contentKind"]?.jsonPrimitive?.contentOrNull.equals("gallery", ignoreCase = true)

/** Creator identifier (`sec_uid` for Douyin) carried by a video, live, or user card. */
/** The 抖音 music a post uses, "" where its list does not say (#1886). */
internal val MediaCard.musicId: String
    get() = (extra["musicId"] as? JsonPrimitive)?.contentOrNull.orEmpty()

internal val MediaCard.musicTitle: String
    get() = (extra["musicTitle"] as? JsonPrimitive)?.contentOrNull.orEmpty()

val MediaCard.creatorAuthorId: String
    get() = authorId.ifEmpty { if (id.startsWith("user:")) id.removePrefix("user:") else "" }

/** Leads the author id of a 红果 出品方, whose page is a creator feed (#1651). */
const val PRODUCER_AUTHOR_PREFIX = "producer:"

/** The 出品方 a 红果 drama's detail names: a card its page opens from. */
val MediaCard.producer: MediaCard?
    get() = (extra["producer"] as? JsonObject)?.let { p ->
        val id = p["id"]?.jsonPrimitive?.contentOrNull.orEmpty()
        val name = p["name"]?.jsonPrimitive?.contentOrNull.orEmpty()
        if (id.isEmpty() || name.isEmpty()) null else MediaCard(source, "user:$id", title = name, author = name, authorId = id)
    }

/** What a plugin's site asks for to open the author's page (小红书's xsec_token); a plugin that sends one has author pages. */
val MediaCard.authorToken: String
    get() = extra["authorToken"]?.jsonPrimitive?.contentOrNull.orEmpty()

/** What to search for more like this short video, the likeliest first: Douyin's words for it, its tags, its author (#1491). */
val MediaCard.relatedSearches: List<String>
    get() = (extra["relatedSearches"] as? JsonArray).orEmpty().mapNotNull { (it as? JsonPrimitive)?.contentOrNull }

/** Proxied avatar URL carried by a user card or a video card's extra metadata. */
val MediaCard.authorAvatarUrl: String
    get() = if (isUserCard) cover else extra["authorAvatar"]?.jsonPrimitive?.contentOrNull.orEmpty()

/** The update marker attached to a followed Hongguo drama or 出品方 after 检查更新. */
val MediaCard.hongguoUpdateBadge: String
    get() = if (source == Mode.HONGGUO) extra["update"]?.jsonPrimitive?.contentOrNull.orEmpty() else ""

/** The new season's series id attached by core when a followed Hongguo drama has a new season. */
val MediaCard.hongguoUpdateSeriesId: String
    get() = if (source == Mode.HONGGUO) extra["updateSeriesId"]?.jsonPrimitive?.contentOrNull.orEmpty() else ""

/** The series ids a 追剧 card stands for: every season folded into it, else its own. */
internal val MediaCard.seasonIds: List<String>
    get() = (extra["trackedSeasons"] as? JsonArray).orEmpty()
        .mapNotNull { ((it as? JsonObject)?.get("id") as? JsonPrimitive)?.contentOrNull }.ifEmpty { listOf(id) }

/** True when this card came from Hongguo's 我的预约 tab (已上线 or 待上线). */
val MediaCard.isHongguoReservation: Boolean
    get() = source == Mode.HONGGUO && extra["isReservation"]?.jsonPrimitive?.booleanOrNull == true

/** True when a Hongguo reservation card belongs to the 已上线 list. */
val MediaCard.hongguoReservationOnline: Boolean
    get() = extra["reservationOnline"]?.jsonPrimitive?.booleanOrNull == true

/** Hongguo UserSubscribeItem.item_id used for deleting a reservation, falling back to card id. */
val MediaCard.hongguoSubscribeItemId: String
    get() = extra["subscribeItemId"]?.jsonPrimitive?.contentOrNull?.takeIf { it.isNotEmpty() }
        ?: id.removePrefix("reservation:")

@Serializable
data class DanmakuPage(val items: List<DanmakuItem> = emptyList())

/**
 * A video's seek preview (#861): [count] frames of [width]×[height] laid out [cols]×[rows] to a
 * sprite sheet, the sheets at [sheets] in order. A moment's frame is the last of [timesMs] at or
 * before it, or with [timesMs] empty the one every [intervalMs].
 */
@Serializable
data class SeekPreview(
    val sheets: List<String> = emptyList(),
    val count: Int = 0,
    val cols: Int = 0,
    val rows: Int = 0,
    val width: Int = 0,
    val height: Int = 0,
    val intervalMs: Long = 0,
    val timesMs: List<Long> = emptyList(),
) {
    /** The frame for [positionMs]: its sheet and its box in the sheet's pixels; null where there is none. */
    fun frameAt(positionMs: Long): SeekFrame? {
        if (count <= 0 || cols <= 0 || rows <= 0 || width <= 0 || height <= 0) return null
        val i = when {
            timesMs.isNotEmpty() -> {
                var lo = 0
                var hi = timesMs.size // first index whose time is past positionMs
                while (lo < hi) {
                    val mid = (lo + hi) ushr 1
                    if (timesMs[mid] > positionMs) hi = mid else lo = mid + 1
                }
                lo - 1
            }
            intervalMs > 0 -> (positionMs / intervalMs).toInt()
            else -> return null
        }.coerceIn(0, count - 1)
        val perSheet = cols * rows
        val sheet = sheets.getOrNull(i / perSheet)?.takeIf { it.isNotEmpty() } ?: return null
        val k = i % perSheet
        return SeekFrame(sheet, k % cols * width, k / cols * height, width, height, cols * width)
    }
}

/** One seek preview frame: [x], [y], [width], [height] in pixels of a [sheetWidth]-wide sheet at [url]. */
data class SeekFrame(val url: String, val x: Int, val y: Int, val width: Int, val height: Int, val sheetWidth: Int)

/** `POST /api/v1/live/comment`: a plain-text comment for the Douyin live room [id] of [source] (#864). */
@Serializable
data class LiveCommentRequest(val source: Mode, val id: String, val text: String)

/** The comment as Douyin took it, for the room's chat. */
@Serializable
data class LiveCommentResult(val item: DanmakuItem)

@Serializable
data class HistoryResponse(
    val items: List<MediaCard> = emptyList(),
    /** Every platform with a record, those past the limit included, for 观看记录's filter (#1117). */
    val modes: List<Mode> = emptyList(),
    /** The platforms whose own history could not be read: only this device's records of them are in [items] (#1515). */
    val failed: List<HistoryFailure> = emptyList(),
)

@Serializable
data class HistoryFailure(val mode: Mode, val message: String = "")

@Serializable
data class SourceEntry(
    val id: String,
    val name: String = "",
    val url: String = "",
    val kind: String = "",
    val userAgent: String = "",
    val active: Boolean = false,
    val fromSub: Boolean = false,
    /** Disks only. */
    val username: String = "",
    val rootPath: String = "",
)

/** `POST /api/v1/tvbox/sources`; [type] picks a disk's protocol (openlist or webdav). */
@Serializable
data class AddSourceRequest(
    val kind: String,
    val name: String = "",
    val url: String,
    val userAgent: String = "",
    val type: String = "",
    val username: String = "",
    val password: String = "",
    val token: String = "",
)

@Serializable
data class AddSourceResult(
    val id: String = "",
    val kind: String = "",
    val name: String = "",
)

/** `POST /api/v1/tvbox/sources/import`: pasted text, or a file's, naming any number of subscriptions (#1514). */
@Serializable
data class ImportSourcesRequest(val text: String, val name: String = "")

@Serializable
data class ImportSourcesResult(
    val added: List<AddSourceResult> = emptyList(),
    /** Subscriptions there already, or named twice. */
    val duplicates: Int = 0,
    val failed: List<ImportSourceFailure> = emptyList(),
)

@Serializable
data class ImportSourceFailure(val name: String = "", val message: String = "")

@Serializable
data class TvboxSources(
    val subscriptions: List<SourceEntry> = emptyList(),
    val disks: List<SourceEntry> = emptyList(),
    val lives: List<SourceEntry> = emptyList(),
    /** The 仓 (and their 线路) of an active subscription that lists several (#1849). */
    val depots: List<SourceEntry> = emptyList(),
    val activeSubId: String = "",
    val tmdbKey: String = "",
    val skippedType3: List<String> = emptyList(),
    val localType3: List<String> = emptyList(),
    /** The active subscription's sites once it is loaded. */
    val sites: List<TvboxSiteSummary> = emptyList(),
    val engineUrl: String = "",
    val filterAds: Boolean = false,
)

@Serializable
data class TvboxSiteSummary(
    val key: String,
    val name: String = key,
    val type: String = "",
    val searchable: Boolean = false,
    val active: Boolean = false,
)

/** [id] is a playable MyTV id (`remote:<disk>` + path): play it as `PlayRequest(tvbox, id)`. */
@Serializable
data class DiskEntry(
    val id: String = "",
    val cover: String = "",
    val name: String,
    val path: String,
    val isDir: Boolean = false,
    val size: Long = 0,
    val isVideo: Boolean = false,
    val url: String = "",
)

@Serializable
data class DiskListing(val entries: List<DiskEntry> = emptyList())

@Serializable
data class LiveChannel(
    val id: String,
    val name: String,
    val logo: String = "",
    val urls: List<String> = emptyList(),
    val group: String = "",
)

@Serializable
data class LiveGroup(val name: String, val channels: List<LiveChannel> = emptyList())

@Serializable
data class LiveGroups(val groups: List<LiveGroup> = emptyList())

/** GET /api/v1/fanqie/chapter: one chapter as paragraphs; [paragraph] is where to resume in it. */
@Serializable
data class ReadChapter(
    val bookId: String,
    val bookTitle: String = "",
    val itemId: String,
    val title: String = "",
    val index: Int = 0,
    val total: Int = 0,
    val prevId: String = "",
    val nextId: String = "",
    val paragraphs: List<String> = emptyList(),
    val paragraph: Int = 0,
    val locked: Boolean = false,
    val notice: String = "",
    /** The chapter's pictures, each in the empty paragraph at its index (微信读书插图、漫画, #1104). */
    val images: List<ReadImage> = emptyList(),
    /** "已完结" or "连载中" when the source reports it; empty when unknown (#1319). */
    val bookStatus: String = "",
)

/** A chapter picture behind the core's image proxy; [ratio] is its height over its width (0 = unknown). */
@Serializable
data class ReadImage(val index: Int = 0, val url: String = "", val ratio: Double = 0.0)

@Serializable
data class ReadProgress(val bookId: String, val itemId: String, val paragraph: Int)

@Serializable
data class FanqieAudioTone(
    val id: Long = 0L,
    val title: String = "",
    val displayName: String = "",
    val description: String = "",
    val badge: String = "",
    val multiTone: Boolean = false,
    val gender: Int = 0,
) {
    val label: String get() = displayName.ifBlank { title }.ifBlank { "音色 $id" }
}

@Serializable
data class FanqieAudioTones(
    val bookId: String = "",
    val defaultToneId: Long = 0L,
    val ttsStatus: String = "",
    val tones: List<FanqieAudioTone> = emptyList(),
)

@Serializable
data class FanqieAudioPlay(
    val sessionId: String = "",
    val bookId: String = "",
    val itemId: String = "",
    val toneId: Long = 0L,
    val toneTitle: String = "",
    val streamUrl: String = "",
    val durationMs: Long = 0L,
    val codec: String = "",
    val bitrate: Int = 0,
    val size: Long = 0L,
    val expiresAt: String? = null,
)

@OptIn(ExperimentalSerializationApi::class)
@Serializable
data class FanqieAudioStreamRequest(
    @EncodeDefault(EncodeDefault.Mode.NEVER) val sessionId: String = "",
    val bookId: String = "",
    val itemId: String = "",
    @EncodeDefault(EncodeDefault.Mode.NEVER) val toneId: Long = 0L,
    @EncodeDefault(EncodeDefault.Mode.NEVER) val taskId: String = "",
    @EncodeDefault(EncodeDefault.Mode.NEVER) val isLocalBook: Boolean = false,
    @EncodeDefault(EncodeDefault.Mode.NEVER) val blockReaderSentencePart: Boolean = false,
)

@Serializable
data class FanqieAudioStreamSegment(
    val partNo: Int = 0,
    val sentenceIndex: Int = 0,
    val durationMs: Long = 0L,
    val predictDurationMs: Long = 0L,
    val streamUrl: String = "",
    val paraIndex: Int = 0,
    val hasParaIndex: Boolean = false,
    val startOffset: Int = 0,
    val endOffset: Int = 0,
    val text: String = "",
)

@Serializable
data class FanqieAudioStream(
    val sessionId: String = "",
    val bookId: String = "",
    val itemId: String = "",
    val toneId: Long = 0L,
    val toneTitle: String = "",
    val offAudio: FanqieAudioPlay? = null,
    val taskId: String = "",
    val segments: List<FanqieAudioStreamSegment> = emptyList(),
    val isEnd: Boolean = false,
    val status: Int = 0,
    val reqGapMs: Int = 0,
    val predictDurationMs: Long = 0L,
    val startSentenceIndex: Int = 0,
    val notSupportAudioSync: Boolean = false,
)

@Serializable
data class AuthModeStatus(
    val signedIn: Boolean = false,
    val account: String = "",
    val needsLogin: Boolean = false,
    /** The mode keeps several logins (`/auth/{mode}/accounts`); a QR login while signed in adds one. */
    val multiAccount: Boolean = false,
    val canQr: Boolean = false,
    /** Whether `POST /auth/{mode}/import` takes cookies. */
    val canImport: Boolean = false,
)

/** One login a mode keeps (`GET /auth/{mode}/accounts`). */
@Serializable
data class SavedAccount(
    val id: String,
    val name: String = "",
    val handle: String = "",
    val avatar: String = "",
    val active: Boolean = false,
)

@Serializable
data class AccountsResponse(val accounts: List<SavedAccount> = emptyList())

/** The signed-in user's own page (`GET /modes/{mode}/me`); its lists are the feeds `me:posts`, `me:likes`, `me:collect`. */
@Serializable
data class MyProfile(
    val id: String = "",
    val name: String = "",
    val handle: String = "",
    val signature: String = "",
    val avatar: String = "",
    val place: String = "",
    val followers: Long = 0,
    val following: Long = 0,
    val likes: Long = 0,
    /** How long a name and a bio the platform takes. */
    val maxName: Int = 20,
    val maxSignature: Int = 80,
)

/** `POST /modes/{mode}/me`: null leaves a part as it is; [avatar] is a square JPEG in Base64. */
@Serializable
data class ProfileEdit(val name: String? = null, val signature: String? = null, val avatar: String? = null)

/** What the platform says of an edit it took, such as that it shows once reviewed. */
@Serializable
data class ProfileEdited(val note: String = "")

/** A privacy setting the platform lets this account change here, its values as the platform numbers them. */
@Serializable
data class PrivacySetting(val key: String, val value: Int = 0, val options: List<Int> = emptyList())

@Serializable
data class PrivacySettings(val settings: List<PrivacySetting> = emptyList())

@Serializable
data class PrivacyChange(val key: String, val value: Int)

@Serializable
data class AuthStatus(val modes: Map<String, AuthModeStatus> = emptyMap())

@Serializable
data class QrStart(
    val sessionId: String,
    val qrUrl: String = "",
    val userCode: String = "",
    val verificationUrl: String = "",
    val expiresInSec: Int = 180,
    val pollIntervalSec: Int = 2,
    val hint: String = "",
)

@Serializable
data class QrPoll(
    val status: String = "waiting",
    val account: String = "",
    val message: String = "",
    val qrUrl: String = "",
    val slowDown: Boolean = false,
) {
    val done: Boolean get() = status == "confirmed" || status == "success" || status == "ok"
    val dead: Boolean get() = status == "expired" || status == "failed" || status == "canceled"
}

@Serializable
enum class VideoScaleMode(val id: String, val label: String) {
    @SerialName("fit_center") FIT_CENTER("fit_center", "自适应居中"),
    @SerialName("fit_top") FIT_TOP("fit_top", "置顶自适应"),
    @SerialName("crop_zoom") CROP_ZOOM("crop_zoom", "铺满裁剪"),
    @SerialName("stretch_fill") STRETCH_FILL("stretch_fill", "拉伸填满"),
    ;

    companion object {
        val DEFAULT: VideoScaleMode = FIT_CENTER
    }
}

/** Which tap pauses phone playback (internal/core TapToPause); the other tap shows or hides the controls. */
@Serializable
enum class TapToPause(val label: String) {
    @SerialName("double") DOUBLE("双击暂停"),
    @SerialName("single") SINGLE("单击暂停"),
}

/** How many pictures a 图文 post has, 0 for anything else: known before its session comes. */
val MediaCard.photoCount: Int get() = (extra["photoCount"] as? JsonPrimitive)?.intOrNull ?: 0

/**
 * What Douyin 推荐 and App 推荐 leave out, as the desktop's rules of the same names do (#1373): 已屏蔽作者's videos,
 * those with one of [keywords], and how far [TvSettings.skipAds] goes.
 */
@Serializable
data class DouyinFilter(
    val blockedAuthors: List<BlockedAuthor> = emptyList(),
    /** 增强过滤: shopping and sponsored videos too, not only what Douyin marks an ad. */
    val skipCommerce: Boolean = false,
    /** 精选 as well. */
    val adsInPicks: Boolean = false,
    /** 屏蔽关键词 (#1479), in 精选 as well. The core splits what was typed at its commas. */
    val keywords: List<String> = emptyList(),
    /** 过滤图文 (#1681). */
    val skipPhotos: Boolean = false,
) {
    fun rejects(card: MediaCard) = hasKeyword(card) || skipPhotos && card.source == Mode.DOUYIN && card.photoCount > 0 ||
        card.source == Mode.DOUYIN && card.authorId.isNotEmpty() && blockedAuthors.any { it.secUid == card.authorId }

    /** One of [keywords] is in the caption, its #话题 included, or in the author's name. */
    fun hasKeyword(card: MediaCard) = card.source == Mode.DOUYIN &&
        keywords.any { it.isNotBlank() && (card.title.contains(it, ignoreCase = true) || card.author.contains(it, ignoreCase = true)) }
}

@Serializable
data class BlockedAuthor(val secUid: String = "", val uid: String = "", val name: String = "") {
    val label get() = name.ifBlank { uid.ifBlank { secUid } }
}

/**
 * TV settings (internal/core Settings). `PUT /api/v1/settings` replaces the whole object, so every
 * field the core has must round-trip here, including ones the TV never edits ([theme], [danmakuBlock]).
 */
@Serializable
data class TvSettings(
    val theme: String = "dark",
    @SerialName("oledBlack") val oledPureBlack: Boolean = false,
    val shortVideoScale: VideoScaleMode = VideoScaleMode.FIT_CENTER,
    val proxyUrl: String = "",
    val tvboxUseProxy: Boolean = false,
    val tvboxLocalT3: Boolean = false,
    val skipLive: Boolean = false,
    /** 抖音 tabs, by channel id, left out of its top bar; one always stays (#753). */
    val hiddenDouyinChannels: List<String> = emptyList(),
    val hiddenDouyinPickTabs: List<Int> = emptyList(),
    val douyinPickTabs: List<FilterOption> = emptyList(),
    /** 跳过广告带货, off until turned on; see [skipsAd]. */
    val skipAds: Boolean = false,
    val douyinFilter: DouyinFilter = DouyinFilter(),
    /** 抖音's search shows no 热搜 (#753). */
    val hideDouyinHot: Boolean = false,
    /** MyTV's tabs leave out 网盘; its drives stay in 片源 (#1152). */
    val hideTvboxDisk: Boolean = false,
    @SerialName("autoNext") val autoplayNext: Boolean = true,
    /** 随机连播: [autoplayNext] picks the next B 站 or YouTube video of a list at random, not in order (#1742). */
    val autoNextShuffle: Boolean = false,
    /** 播完暂停: a phone stops at the end of each 抖音 video, whatever [autoplayNext] is (#1820). */
    val douyinPauseAtEnd: Boolean = false,
    /** 单视频循环: a phone plays each 抖音 video over until swiped past, whatever [autoplayNext] is (#1974). */
    val douyinLoopSingle: Boolean = false,
    /** 精简右侧栏: a phone's 抖音 rail keeps 点赞, 收藏 and 听抖音 behind one key (#1845). */
    val douyinCompactRail: Boolean = false,
    @SerialName("danmaku") val danmakuEnabled: Boolean = true,
    val danmakuDensity: Float = 0.6f,
    @SerialName("danmakuSize") val danmakuFontScale: Float = 1.0f,
    val danmakuOpacity: Float = 0.85f,
    val danmakuArea: Float = 0.35f,
    /** Most rows danmaku use inside [danmakuArea]; 0 fills the area (#748). */
    val danmakuLines: Int = 0,
    /** Short videos' danmaku start at the top of the screen, behind the tabs or 返回 there, rather than under them (#1639, #1700, #1864). */
    val danmakuBehindHeader: Boolean = false,
    /** 抖音's notice that AI made a video shows under its caption (#1698). */
    val showAINotice: Boolean = false,
    val danmakuBlock: List<String> = emptyList(),
    @SerialName("subtitles") val subtitlesEnabled: Boolean = true,
    @SerialName("subtitleBilingual") val subtitlesBilingual: Boolean = true,
    @SerialName("subtitleSize") val subtitleFontScale: Float = 1.0f,
    val skipIntroOutro: Boolean = true,
    val loudnessNorm: Boolean = true,
    val defaultSpeed: Float = 1f,
    val tiktokRegion: String = "US",
    val defaultMode: Mode = Mode.TVBOX,
    /** The definition Douyin and TikTok videos play in unless picked in the player; "" is 智能. */
    val preferredQuality: String = "",
    /** The stream Douyin live rooms play unless picked in the player; "" is 智能 (#835). */
    val douyinLiveQuality: String = "",
    val hongguoResolution: Int = 0,
    /** The height YouTube videos start at, or the highest below it; 0 is 自动. */
    val youtubeQuality: Int = 0,
    /** YouTube videos play as the account where that spares them an ad's wait (#1349); off, only when YouTube wants a sign-in. */
    val youtubeSignedPlay: Boolean = true,
    val biliAudioQuality: String = "",
    /** Platforms hidden by the user; always leaves at least one platform visible. */
    val hiddenModes: List<Mode> = emptyList(),
    /** When true, future platforms not yet in [knownModes] default to hidden. */
    val newModesDisabled: Boolean = false,
    /** Platforms this installation has already seen, paired with [newModesDisabled]. */
    val knownModes: List<Mode> = emptyList(),
    val tapToPause: TapToPause = TapToPause.DOUBLE,
    /** A double tap likes a short video that has likes, whatever [tapToPause] is (#988); off, it follows [tapToPause] (#1095). */
    val doubleTapLike: Boolean = true,
    /** A double tap at either side of a phone long video seeks 10 s; off, the sides tap as the middle does (#1231). */
    val doubleTapSeek: Boolean = true,
    /** A phone video keeps playing its sound after the app leaves the screen, with a media notification. */
    val backgroundPlayback: Boolean = false,
    /** 无痕模式 (#1151): plays leave no record and 继续观看 / 观看记录 hide what is there until it is off again. */
    val incognito: Boolean = false,
    /** The platforms where 无痕模式 differs from [incognito] (#1645); change one with [withIncognito]. */
    val incognitoSources: Map<Mode, Boolean> = emptyMap(),
    /** 更新线路: the one of [releaseSources] updates and plugins are asked of first, "" for 自动 (#1200). */
    val releaseSource: String = "",
    /** The hosts [releaseSource] may be, from the core. */
    val releaseSources: List<String> = emptyList(),
    /** Plugin-market indexes besides the official one, brought by the companion sync (#1552) or added in 插件市场 (#1828). */
    val pluginMarketURLs: List<String> = emptyList(),
    /** 抖音, 红果短剧 and TikTok load anew each time one is switched to, not where they were left (#1154). */
    val refreshOnEnter: Boolean = false,
    /** TikTok's and YouTube's captions and comments show in Chinese without a tap on each (#1651). */
    val autoTranslate: Boolean = false,
    /** B站空降助手 (#1140): Core asks [biliSponsorServer], a SponsorBlock-compatible server, for the segments to skip. */
    val biliSponsor: Boolean = false,
    /** Empty until the user sets one: bsbsb.top stopped in 2026-12 (#1108). */
    val biliSponsorServer: String = "",
    /** What 空降助手 does with each type of segment the user picked for, `auto`, `manual`, `mark` or `off` by SponsorBlock category (#1716). */
    val biliSponsorPolicy: Map<String, String> = emptyMap(),
) {
    fun incognitoFor(mode: Mode): Boolean = incognitoSources[mode] ?: incognito

    /** 播完暂停 and 单视频循环 each say what a video's end does: turning one on turns the other off. */
    fun withDouyinPauseAtEnd(on: Boolean) = copy(douyinPauseAtEnd = on, douyinLoopSingle = douyinLoopSingle && !on)
    fun withDouyinLoopSingle(on: Boolean) = copy(douyinLoopSingle = on, douyinPauseAtEnd = douyinPauseAtEnd && !on)

    /** 无痕模式 switched for [mode] alone. Back at the main switch's state, it follows that again. */
    fun withIncognito(mode: Mode, on: Boolean): TvSettings =
        copy(incognitoSources = if (on == incognito) incognitoSources - mode else incognitoSources + (mode to on))

    /** Whether 观看记录 leaves out some platform's records. */
    val hidesHistory: Boolean get() = incognito || incognitoSources.containsValue(true)
}

/** Whether 跳过广告带货 leaves [card] out of 推荐 and App 推荐, by the marks the core put on it. */
fun TvSettings.skipsAd(card: MediaCard): Boolean {
    fun marked(key: String) = card.extra[key]?.jsonPrimitive?.booleanOrNull == true
    return skipAds && card.source == Mode.DOUYIN && (marked("ad") || douyinFilter.skipCommerce && marked("commerce"))
}

/** What 继续观看 / 观看记录 say while 无痕模式 hides them (#1151). */
const val INCOGNITO_HISTORY_NOTE = "无痕模式已开启：不再记录观看进度，已有记录暂时隐藏，在设置里关闭后恢复显示"

@Serializable
data class Health(
    val ok: Boolean = false,
    val version: String = "",
    val remoteWebUrl: String = "",
    val companionOnline: Boolean = false,
)

/** `GET /api/v1/update`: the newest release and the APK that upgrades this install in place (#304). */
@Serializable
data class TvUpdate(
    val current: String = "",
    val latest: String = "",
    val newer: Boolean = false,
    val notes: String = "",
    /** Empty when the release has no APK this box runs. */
    val asset: String = "",
)

/** `/api/v1/update/download`: [state] is "", "downloading", "ready" (the APK at [path] matched its SHA-256) or "failed". */
@Serializable
data class TvDownload(
    val state: String = "",
    val asset: String = "",
    val done: Long = 0,
    val total: Long = 0,
    val path: String = "",
    val error: String = "",
)

@Serializable
data class CompanionPeer(
    val id: String = "",
    val name: String = "",
    val host: String,
    val port: Int,
    @SerialName("ver") val version: String = "",
)

@Serializable
data class CompanionPeers(val peers: List<CompanionPeer> = emptyList())

@Serializable
data class PairRequest(val host: String, val port: Int, val code: String)

@Serializable
data class PairResult(val paired: Boolean = false, val peerId: String = "", val peerName: String = "")

@Serializable
data class SavedCompanion(
    val peerId: String = "",
    val peerName: String = "",
    val host: String = "",
    val port: Int = 0,
    val version: String = "",
    val active: Boolean = false,
    val online: Boolean = false,
    val capabilities: List<String> = emptyList(),
    val lastSyncAt: String = "",
    val hasSnapshot: Boolean = false,
    val snapshotFiles: Int = 0,
)

@Serializable
data class CompanionStatus(
    val paired: Boolean = false,
    val online: Boolean = false,
    val peerId: String = "",
    val peerName: String = "",
    val host: String = "",
    val port: Int = 0,
    val capabilities: List<String> = emptyList(),
    val lastSyncAt: String = "",
    val saved: List<SavedCompanion> = emptyList(),
)

/** `POST /api/v1/companion/sync`: how many config files and history rows came over. */
@Serializable
data class CompanionSyncResult(
    val files: Int = 0,
    val history: Int = 0,
    /** The computer's plugins this device did not take, each with why (#1215). */
    val skippedPlugins: List<String> = emptyList(),
)

@Serializable
data class ActivateCompanionRequest(val peerId: String)

@Serializable
data class ActivateCompanionResult(
    val ok: Boolean = false,
    val peerId: String = "",
    val peerName: String = "",
    val online: Boolean = false,
    val appliedSnapshot: Boolean = false,
    val lastSyncAt: String = "",
)

/** `GET/PUT /api/v1/webdav`: the WebDAV folder logins trade through (#779), secrets told only as set. */
@Serializable
data class WebDavView(
    val url: String = "",
    val dir: String = "",
    val user: String = "",
    val passwordSet: Boolean = false,
    val passphraseSet: Boolean = false,
    val autoSync: Boolean = false,
    /** When the last sync went through, in Unix ms; 0 for never. It sent [syncUp] items and took in [syncDown]. */
    val syncedAt: Long = 0,
    val syncUp: Int = 0,
    val syncDown: Int = 0,
    val syncError: String = "",
)

/** `PUT /api/v1/webdav`: the fields to change; null leaves one as it is. */
@Serializable
data class WebDavPatch(
    val url: String? = null,
    val dir: String? = null,
    val user: String? = null,
    val password: String? = null,
    val passphrase: String? = null,
    val autoSync: Boolean? = null,
)

/** `POST /api/v1/webdav/sync`: a sync now, or with [resumed], as the app comes back, one if it is on and due. */
@Serializable
data class WebDavSyncRequest(val resumed: Boolean = false)

/**
 * `POST /api/v1/webdav/upload` and `/restore`: the login files and MyTV subscriptions (#1143) the folder holds, or this
 * device took in.
 */
@Serializable
data class WebDavResult(val logins: Int = 0, val tvboxSubscriptions: Int = 0)

@Serializable
data class ProxyUpdate(val proxyUrl: String)

@Serializable
data class ErrorDetail(
    val code: String = "",
    val message: String = "",
    val action: ErrorAction = ErrorAction.NONE,
    /** With code `need_verify`: a verification this device can show itself (#761). */
    val verify: VerifyChallenge? = null,
    /** What to pick instead: MyTV's 片库 lists its sites when the one asked for is dead (#1988). */
    val filters: List<FilterGroup> = emptyList(),
)

/**
 * A read the platform held back for its verification (internal/core/errors.go VerifyChallenge): show [pageUrl],
 * fetch [probeUrl] from it until the answer is no longer held back, then `POST /auth/{mode}/verified` and retry.
 * [probeHeaders] go with the fetch from a page that has no signing keys of its own (#1520). [unsigned] is one the
 * page would show no captcha for, the login being another device's: only signing in here helps (#1704).
 */
@Serializable
data class VerifyChallenge(
    val pageUrl: String = "",
    val probeUrl: String = "",
    val probeHeaders: Map<String, String> = emptyMap(),
    val unsigned: Boolean = false,
) {
    val actionLabel: String get() = if (unsigned) "本机重新登录" else "去验证"
}

@Serializable
data class ErrorBody(val error: ErrorDetail = ErrorDetail())

@Serializable
enum class ErrorAction {
    @SerialName("none") NONE,
    @SerialName("login") LOGIN,
    @SerialName("proxy") PROXY,
    @SerialName("companion") COMPANION,
    @SerialName("retry") RETRY,
}

/** `startCore` input (contract §3). */
@Serializable
data class CoreStartConfig(
    val deviceId: String,
    val deviceName: String,
    val appVersion: String,
    val platform: String = "",
    val hostVersion: String = "",
    val systemProxy: String = "",
    val enableRemoteWeb: Boolean = true,
    val apiPort: Int = 0,
    val remotePort: Int = 0,
    /** The device has no HEVC decoder, hardware or software (#1431): the core then picks H.264. */
    val noHevc: Boolean = false,
    /** Seconds east of UTC: Go cannot read the device's time zone, and would date everything in UTC (#1467). */
    val utcOffsetSec: Int = 0,
    /** What the core seals its login files with ([CoreSecretKey]), in base64. */
    val secretKey: String = "",
)

/** `startCore` output (contract §3). */
@Serializable
data class CoreEndpoint(
    val apiBaseUrl: String = "",
    val mediaBaseUrl: String = "",
    val remoteWebUrl: String = "",
    val token: String = "",
    val error: String = "",
)

/** Latest Android/TV diagnostic text shared over the LAN QR export page. */
@Serializable
data class DiagnosticsSnapshot(
    val report: String = "",
    val version: String = "",
    val platform: String = "",
    val osDetail: String = "",
    val mode: String = "",
    val updatedAt: Long = 0,
)

// ------------------------------------------------------------------ comic (Plan C / Venera)

/** Mode capability flags declared by comic & configurable plugins (`internal/plugin/types.go`). */
const val CAP_READER = "reader"
const val CAP_COMMENTS = "comments"
const val CAP_COMIC = "comic"
const val CAP_COMIC_SOURCES = "comic_sources"
const val CAP_SETTINGS = "settings"
const val CAP_PLAY_PROGRESS = "play_progress"

/** One page image in a comic chapter (`ComicPageWire`). */
@Serializable
data class ComicPage(
    val index: Int = 0,
    val url: String = "",
    val width: Int = 0,
    val height: Int = 0,
)

/** Response of `GET /api/v1/modes/{mode}/comic/chapter` (`ComicChapterWire`). */
@Serializable
data class ComicChapter(
    val bookId: String = "",
    val bookTitle: String = "",
    val chapterId: String = "",
    val title: String = "",
    val index: Int = 0,
    val total: Int = 0,
    val prevId: String = "",
    val nextId: String = "",
    val pageIndex: Int = 0,
    val pages: List<ComicPage> = emptyList(),
)

/** Body of `POST /api/v1/modes/{mode}/comic/progress` (`ComicProgressWire`). */
@Serializable
data class ComicProgress(
    val bookId: String,
    val chapterId: String,
    val chapterTitle: String = "",
    val chapterIndex: Int = 0,
    val pageIndex: Int = 0,
    val totalPages: Int = 0,
    val scrollFraction: Double = 0.0,
)

/** Value/label option for a comic source `select` setting (`comic.SettingOption`). */
@Serializable
data class ComicSettingOption(
    val value: String = "",
    val text: String = "",
)

/** Schema item for a comic source configurable setting (`comic.SettingField`). */
@Serializable
data class ComicSettingField(
    val key: String = "",
    val title: String = "",
    val type: String = "",
    val options: List<ComicSettingOption> = emptyList(),
    val default: JsonElement? = null,
)

/** Explore tab metadata exposed by a comic source (`comic.ExploreTabMeta`). */
@Serializable
data class ComicExploreTabMeta(
    val index: Int = 0,
    val title: String = "",
    val type: String = "",
)

/** One source listed in a subscribed Venera repository index (`comic.RepoSourceEntry`). */
@Serializable
data class ComicRepoSource(
    val key: String = "",
    val name: String = "",
    val fileName: String = "",
    val version: String = "",
    val description: String = "",
    val url: String = "",
)

/** A subscribed Venera `index.json` repository (`comic.RepoSubscription`). */
@Serializable
data class ComicRepoSubscription(
    val url: String = "",
    val name: String = "",
    val updatedAt: String = "",
    val sources: List<ComicRepoSource> = emptyList(),
)

/** Metadata and capabilities of an installed comic source (`comic.SourceMeta`). */
@Serializable
data class ComicSourceMeta(
    val key: String = "",
    val name: String = "",
    val version: String = "",
    val minAppVersion: String = "",
    val url: String = "",
    val siteUrl: String = "",
    val description: String = "",
    val enabled: Boolean = true,
    val allowLocal: Boolean = false,
    val networkMode: String = "",
    val proxyUrl: String = "",
    val repoUrl: String = "",
    val settingsSchema: List<ComicSettingField> = emptyList(),
    val settings: Map<String, JsonElement> = emptyMap(),
    val hasAccount: Boolean = false,
    val hasAccountLogin: Boolean = false,
    val hasCookieLogin: Boolean = false,
    val hasWebLogin: Boolean = false,
    val webLoginUrl: String = "",
    val signedIn: Boolean = false,
    val hasFavorites: Boolean = false,
    val hasExplore: Boolean = false,
    val hasCategory: Boolean = false,
    val hasSearch: Boolean = false,
    val exploreTabs: List<ComicExploreTabMeta> = emptyList(),
)

/** Response of `GET /api/v1/modes/{mode}/comic/sources` (`ComicSourcesWire`). */
@Serializable
data class ComicSourcesPayload(
    val repos: List<ComicRepoSubscription> = emptyList(),
    val sources: List<ComicSourceMeta> = emptyList(),
)

/** One bookshelf entry (`comic.ShelfEntry`). */
@Serializable
data class ComicShelfItem(
    val sourceKey: String = "",
    val comicId: String = "",
    val title: String = "",
    val cover: String = "",
    val author: String = "",
    val tags: List<String> = emptyList(),
    val lastChapterId: String = "",
    val lastChapterTitle: String = "",
    val lastChapterIndex: Int = 0,
    val lastPageIndex: Int = 0,
    val totalChapters: Int = 0,
    val latestUpdateTime: String = "",
    val hasUpdate: Boolean = false,
    val updatedAt: String = "",
    val addedAt: String = "",
)

/** Response of `GET /api/v1/modes/{mode}/comic/shelf` and `POST .../check-updates` (`ComicShelfWire`). */
@Serializable
data class ComicShelfPayload(
    val items: List<ComicShelfItem> = emptyList(),
)

@Serializable
data class ComicRepoUrlRequest(val url: String)

@Serializable
data class ComicInstallSourceRequest(
    val url: String = "",
    val script: String = "",
    val repoUrl: String = "",
    val allowLocal: Boolean = false,
)

@Serializable
data class ComicUpdateSourceRequest(
    val enabled: Boolean? = null,
    val allowLocal: Boolean? = null,
    val networkMode: String? = null,
    val proxyUrl: String? = null,
    val settings: Map<String, JsonElement>? = null,
    val callbackKey: String? = null,
)

@Serializable
data class ComicSourceAuthRequest(
    val action: String,
    val username: String = "",
    val password: String = "",
    val cookie: String = "",
    val url: String = "",
    val userAgent: String = "",
)

@Serializable
data class ComicSourceAuthResult(
    val ok: Boolean = false,
    val signedIn: Boolean = false,
    val message: String = "",
)

/** Interactive UI prompt requested by a comic source (`comic.PromptRequest`). */
@Serializable
data class ComicPromptRequest(
    val id: String = "",
    val sourceKey: String = "",
    val sourceName: String = "",
    val kind: String = "",
    val title: String = "",
    val message: String = "",
    val imageDataUrl: String = "",
    val options: List<String> = emptyList(),
    val initialIndex: Int = 0,
    val createdAt: String = "",
)

/** Non-blocking notice emitted by a comic source (`comic.PromptNotice`). */
@Serializable
data class ComicPromptNotice(
    val id: String = "",
    val sourceKey: String = "",
    val title: String = "",
    val message: String = "",
    val createdAt: String = "",
)

/** Response of `GET /api/v1/modes/{mode}/comic/prompts` (`ComicPromptsWire`). */
@Serializable
data class ComicPromptsPayload(
    val prompts: List<ComicPromptRequest> = emptyList(),
    val notices: List<ComicPromptNotice> = emptyList(),
)

/** Body of `POST /api/v1/modes/{mode}/comic/prompts/{id}` (`comic.PromptReply`). */
@Serializable
data class ComicPromptReply(
    val cancelled: Boolean = false,
    val value: String = "",
    val index: Int = 0,
)

// ------------------------------------------------------------------ plugin settings (declarative schema)

@Serializable
data class PluginSettingListItemWire(
    val id: String,
    val title: String = "",
    val subtitle: String = "",
    val badge: String = "",
    val enabled: Boolean = false,
    val hasToggle: Boolean = false,
    val removable: Boolean = false,
)

@Serializable
data class PluginSettingFieldWire(
    val key: String,
    val kind: String,
    val label: String = "",
    val description: String = "",
    val placeholder: String = "",
    val value: String = "",
    val hasSecret: Boolean = false,
    val badge: String = "",
    val boolValue: Boolean = false,
    val options: List<FilterOption> = emptyList(),
    val actionId: String = "",
    val buttonLabel: String = "",
    val items: List<PluginSettingListItemWire> = emptyList(),
)

@Serializable
data class PluginSettingsSectionWire(
    val id: String = "",
    val title: String = "",
    val description: String = "",
    val fields: List<PluginSettingFieldWire> = emptyList(),
)

@Serializable
data class PluginSettingsWire(
    val title: String = "",
    val status: String = "",
    val statusTone: String = "",
    val sections: List<PluginSettingsSectionWire> = emptyList(),
)

@Serializable
data class PluginSettingActionRequest(
    val actionId: String,
    val payload: Map<String, String> = emptyMap(),
)

@Serializable
data class PluginSettingActionResultWire(
    val message: String = "",
    val reload: Boolean = false,
    val schema: PluginSettingsWire? = null,
)

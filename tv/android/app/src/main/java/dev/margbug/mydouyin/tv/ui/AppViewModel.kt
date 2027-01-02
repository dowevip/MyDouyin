package dev.margbug.mydouyin.tv.ui

import android.app.Application
import android.content.Context
import android.content.ComponentCallbacks2
import android.content.SharedPreferences
import android.content.pm.ActivityInfo
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.PowerManager
import android.os.SystemClock
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import coil3.ImageLoader
import dev.margbug.mydouyin.tv.R
import dev.margbug.mydouyin.tv.core.AISearchResponse
import dev.margbug.mydouyin.tv.core.AuthStatus
import dev.margbug.mydouyin.tv.core.CAP_COMIC
import dev.margbug.mydouyin.tv.core.CAP_COMMENTS
import dev.margbug.mydouyin.tv.core.CAP_COMIC_SOURCES
import dev.margbug.mydouyin.tv.core.CAP_READER
import dev.margbug.mydouyin.tv.core.CAP_SETTINGS
import dev.margbug.mydouyin.tv.core.ChannelKind
import dev.margbug.mydouyin.tv.core.ChannelTab
import dev.margbug.mydouyin.tv.core.CollectFolder
import dev.margbug.mydouyin.tv.core.CollectFolderCreate
import dev.margbug.mydouyin.tv.core.ComicChapter
import dev.margbug.mydouyin.tv.core.ComicPromptReply
import dev.margbug.mydouyin.tv.core.Comment
import dev.margbug.mydouyin.tv.core.CommentPage
import dev.margbug.mydouyin.tv.core.CommentSegment
import dev.margbug.mydouyin.tv.core.CompanionPeer
import dev.margbug.mydouyin.tv.core.CompanionStatus
import dev.margbug.mydouyin.tv.core.CoreClient
import dev.margbug.mydouyin.tv.core.relatedSearches
import dev.margbug.mydouyin.tv.core.seasonIds
import dev.margbug.mydouyin.tv.core.runningAbi
import dev.margbug.mydouyin.tv.core.CoreEvent
import dev.margbug.mydouyin.tv.core.CoreException
import dev.margbug.mydouyin.tv.core.CoreRuntime
import dev.margbug.mydouyin.tv.core.CoreStart
import dev.margbug.mydouyin.tv.core.DanmakuInfo
import dev.margbug.mydouyin.tv.core.DanmakuMode
import dev.margbug.mydouyin.tv.core.Detail
import dev.margbug.mydouyin.tv.core.DmConversation
import dev.margbug.mydouyin.tv.core.DmThread
import dev.margbug.mydouyin.tv.core.DiagnosticsSnapshot
import dev.margbug.mydouyin.tv.core.DiskEntry
import dev.margbug.mydouyin.tv.core.isComic
import dev.margbug.mydouyin.tv.core.DownloadItem
import dev.margbug.mydouyin.tv.core.Episode
import dev.margbug.mydouyin.tv.core.ErrorAction
import dev.margbug.mydouyin.tv.core.ErrorDetail
import dev.margbug.mydouyin.tv.core.FeedPage
import dev.margbug.mydouyin.tv.core.FilterGroup
import dev.margbug.mydouyin.tv.core.HistoryFailure
import dev.margbug.mydouyin.tv.core.InteractAction
import dev.margbug.mydouyin.tv.core.InteractRequest
import dev.margbug.mydouyin.tv.core.BlockedAuthor
import dev.margbug.mydouyin.tv.core.PlayActions
import dev.margbug.mydouyin.tv.core.skipsAd
import dev.margbug.mydouyin.tv.core.LiveGroup
import dev.margbug.mydouyin.tv.core.LiveGuest
import dev.margbug.mydouyin.tv.core.MediaCard
import dev.margbug.mydouyin.tv.core.MediaSource
import dev.margbug.mydouyin.tv.core.Mode
import dev.margbug.mydouyin.tv.core.ModeInfo
import dev.margbug.mydouyin.tv.core.NativeCrash
import dev.margbug.mydouyin.tv.core.NativeReverseBridge
import dev.margbug.mydouyin.tv.core.PairRequest
import dev.margbug.mydouyin.tv.core.PlayRequest
import dev.margbug.mydouyin.tv.core.PlaySession
import dev.margbug.mydouyin.tv.core.PostBody
import dev.margbug.mydouyin.tv.core.QrStart
import dev.margbug.mydouyin.tv.core.QualityOption
import dev.margbug.mydouyin.tv.core.ReadChapter
import dev.margbug.mydouyin.tv.core.Route
import dev.margbug.mydouyin.tv.core.SavedAccount
import dev.margbug.mydouyin.tv.core.SearchResponse
import dev.margbug.mydouyin.tv.core.SearchSection
import dev.margbug.mydouyin.tv.core.Shelf
import dev.margbug.mydouyin.tv.core.SkipSegment
import dev.margbug.mydouyin.tv.core.SuggestResponse
import dev.margbug.mydouyin.tv.core.ToastLevel
import dev.margbug.mydouyin.tv.core.SubtitleTrack
import dev.margbug.mydouyin.tv.core.TvSettings
import dev.margbug.mydouyin.tv.core.VideoScaleMode
import dev.margbug.mydouyin.tv.core.TvboxSources
import dev.margbug.mydouyin.tv.core.SkipRule
import dev.margbug.mydouyin.tv.core.VerifyChallenge
import dev.margbug.mydouyin.tv.core.WATCH_LATER_FOLDER
import dev.margbug.mydouyin.tv.core.WebDavPatch
import dev.margbug.mydouyin.tv.core.WebDavView
import dev.margbug.mydouyin.tv.core.QrLogin
import dev.margbug.mydouyin.tv.core.WebLogin
import dev.margbug.mydouyin.tv.core.WebLoginSite
import dev.margbug.mydouyin.tv.core.WebSession
import dev.margbug.mydouyin.tv.core.authorAvatarUrl
import dev.margbug.mydouyin.tv.core.authorToken
import dev.margbug.mydouyin.tv.core.creatorAuthorId
import dev.margbug.mydouyin.tv.core.episodeIndex
import dev.margbug.mydouyin.tv.core.hongguoReservationOnline
import dev.margbug.mydouyin.tv.core.hongguoUpdateBadge
import dev.margbug.mydouyin.tv.core.hongguoUpdateSeriesId
import dev.margbug.mydouyin.tv.core.hongguoSubscribeItemId
import dev.margbug.mydouyin.tv.core.isDouyinShortVideo
import dev.margbug.mydouyin.tv.core.isShortDrama
import dev.margbug.mydouyin.tv.core.isDynamicPostCard
import dev.margbug.mydouyin.tv.core.isPhotoNote
import dev.margbug.mydouyin.tv.core.isHongguoReservation
import dev.margbug.mydouyin.tv.core.isUserCard
import dev.margbug.mydouyin.tv.core.producer
import dev.margbug.mydouyin.tv.core.pickId
import dev.margbug.mydouyin.tv.image.CoverImages
import dev.margbug.mydouyin.tv.player.AudioLaneKind
import dev.margbug.mydouyin.tv.player.PREF_MOBILE_DATA_MAX_HEIGHT
import dev.margbug.mydouyin.tv.player.mobileDataCap
import dev.margbug.mydouyin.tv.player.onMobileData
import dev.margbug.mydouyin.tv.player.AudioPlaybackService
import dev.margbug.mydouyin.tv.player.MediaKeySession
import dev.margbug.mydouyin.tv.player.AudioTrack
import dev.margbug.mydouyin.tv.player.PhoneAudioManager
import dev.margbug.mydouyin.tv.player.EMBEDDED_AUDIO_TRACK_PREFIX
import dev.margbug.mydouyin.tv.player.EmbeddedSubtitle
import dev.margbug.mydouyin.tv.player.PlaybackController
import dev.margbug.mydouyin.tv.player.ReaderAudioController
import dev.margbug.mydouyin.tv.player.StepSessionPlayer
import dev.margbug.mydouyin.tv.player.albumQueue
import dev.margbug.mydouyin.tv.player.feedQueue
import dev.margbug.mydouyin.tv.player.isLowRamDevice
import dev.margbug.mydouyin.tv.player.SponsorCategory
import dev.margbug.mydouyin.tv.player.SponsorPolicy
import dev.margbug.mydouyin.tv.player.coloredSegments
import dev.margbug.mydouyin.tv.player.listenTitleFor
import dev.margbug.mydouyin.tv.image.SaveNaming
import dev.margbug.mydouyin.tv.image.savedPost
import dev.margbug.mydouyin.tv.core.musicId
import dev.margbug.mydouyin.tv.core.musicTitle
import dev.margbug.mydouyin.tv.player.metadata
import dev.margbug.mydouyin.tv.player.saveVideo
import dev.margbug.mydouyin.tv.player.sessionShareUrl
import dev.margbug.mydouyin.tv.player.shareIntent
import dev.margbug.mydouyin.tv.player.videoDownloadRefusal
import dev.margbug.mydouyin.tv.player.videoFileName
import dev.margbug.mydouyin.tv.player.watchedEpisodeIds
import dev.margbug.mydouyin.tv.player.withWatched
import dev.margbug.mydouyin.tv.remote.Effect
import dev.margbug.mydouyin.tv.remote.KeyInput
import dev.margbug.mydouyin.tv.remote.KeyPhase
import dev.margbug.mydouyin.tv.remote.LongPhase
import dev.margbug.mydouyin.tv.remote.RemoteKey
import dev.margbug.mydouyin.tv.remote.ModalKind
import dev.margbug.mydouyin.tv.remote.OpenAction
import dev.margbug.mydouyin.tv.remote.RemoteMachine
import dev.margbug.mydouyin.tv.remote.RemoteState
import dev.margbug.mydouyin.tv.remote.ShortPhase
import dev.margbug.mydouyin.tv.remote.Transition
import dev.margbug.mydouyin.tv.remote.TvUpDownKeyBehavior
import dev.margbug.mydouyin.tv.remote.UiIntent
import dev.margbug.mydouyin.tv.remote.loadTvUpDownKeyBehavior
import dev.margbug.mydouyin.tv.remote.openActionFor
import dev.margbug.mydouyin.tv.remote.saveTvUpDownKeyBehavior
import dev.margbug.mydouyin.tv.DeepLink
import dev.margbug.mydouyin.tv.ui.phone.CastStore
import dev.margbug.mydouyin.tv.ui.phone.DouyinGridAspect
import dev.margbug.mydouyin.tv.ui.phone.DownloadPhase
import dev.margbug.mydouyin.tv.ui.phone.DownloadsStore
import dev.margbug.mydouyin.tv.ui.phone.EpisodeSwitchCue
import dev.margbug.mydouyin.tv.ui.phone.MyPage
import dev.margbug.mydouyin.tv.ui.phone.MyPageModes
import dev.margbug.mydouyin.tv.ui.phone.MyList
import dev.margbug.mydouyin.tv.ui.phone.MyPeople
import dev.margbug.mydouyin.tv.ui.phone.PhoneOverlayPrefs
import dev.margbug.mydouyin.tv.ui.phone.collectionStep
import dev.margbug.mydouyin.tv.ui.phone.offlineEpisodes
import dev.margbug.mydouyin.tv.ui.phone.phase
import dev.margbug.mydouyin.tv.ui.phone.skipSummary
import dev.margbug.mydouyin.tv.ui.phone.pendingEpisode
import dev.margbug.mydouyin.tv.ui.phone.PhoneNavStack
import dev.margbug.mydouyin.tv.ui.phone.PhoneRoute
import dev.margbug.mydouyin.tv.ui.phone.SettingsSubpage
import dev.margbug.mydouyin.tv.ui.phone.modeShortcut
import dev.margbug.mydouyin.tv.ui.phone.modeShortcutIcon
import dev.margbug.mydouyin.tv.ui.phone.pinModeShortcut
import dev.margbug.mydouyin.tv.ui.theme.AppThemeMode
import java.io.File
import java.util.Calendar
import kotlin.math.abs
import kotlin.random.Random
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.async
import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put

/** A value fetched from the core. */
sealed interface Load<out T> {
    data object Loading : Load<Nothing>
    data class Ready<T>(val value: T) : Load<T>
    data class Failed(val error: ErrorDetail) : Load<Nothing>
}

val <T> Load<T>.valueOrNull: T? get() = (this as? Load.Ready)?.value

sealed interface CoreUi {
    data object Starting : CoreUi
    data object Ready : CoreUi
    data class Missing(val reason: String) : CoreUi
    data class Failed(val message: String) : CoreUi
    /** Starting keeps killing the process (#224); [report] is CoreRuntime.crashReport's. */
    data class Crashed(val report: String) : CoreUi
}

/** Content panes reachable from the rail; a channel's own kind decides how [FEED] renders. */
enum class Page { FEED, SEARCH, HISTORY, ME, SETTINGS, COMPANION }

data class FeedState(
    val load: Load<FeedPage> = Load.Loading,
    val filter: Map<String, String> = emptyMap(),
    val loadingMore: Boolean = false,
    /** Why the last next page did not come; null once another is asked for. */
    val loadMoreError: ErrorDetail? = null,
    /** A first page is being re-fetched behind the one on screen. */
    val refreshing: Boolean = false,
    val hongguoThemes: FilterGroup? = null,
    /** The page a new filter replaces: its filter rows stay up, focus and all, while the next loads (#1162). */
    val previous: FeedPage? = null,
)

data class CommentsState(
    val sessionKey: String = "",
    val load: Load<CommentPage> = Load.Loading,
    val loadingMore: Boolean = false,
    val loadMoreError: String? = null,
)

/** 抖音私信 (#703): the inbox, and the conversation open over it. */
data class DmUi(
    val inbox: Load<List<DmConversation>> = Load.Loading,
    val refreshing: Boolean = false,
    val thread: DmThreadUi? = null,
)

data class DmThreadUi(
    val conversation: DmConversation,
    val load: Load<DmThread> = Load.Loading,
    val refreshing: Boolean = false,
)

/** The one video download running (#742): the session it came from, and how far, 0..1 or -1 while the size is unknown. */
data class VideoDownload(val sessionId: String, val title: String, val progress: Float = -1f)

/** Second-level replies under one loaded comment; [page] is what the core paged in, null until first fetched. */
data class ReplyThread(
    val expanded: Boolean = false,
    val page: CommentPage? = null,
    val loading: Boolean = false,
    val error: String? = null,
    /** Douyin's verification of the failed page, which this device can pass itself (#761). */
    val verify: VerifyChallenge? = null,
)

/** A [VerifyChallenge] being shown, and what to run once it is passed. */
internal data class VerificationUi(
    val mode: Mode,
    val challenge: VerifyChallenge,
    val retry: () -> Unit,
    val passing: Boolean = false,
    val onDismiss: () -> Unit = {},
)

/** Reply threads of one comment list, keyed by [replyThreadKey]; a new [sessionKey] starts empty. */
data class ReplyThreads(val sessionKey: String = "", val threads: Map<String, ReplyThread> = emptyMap())

/** Matches the comment list's item key, so a thread stays with its row as later pages append. */
internal fun replyThreadKey(index: Int, comment: Comment) = "${comment.id}:$index"

/** Inline previews are the whole thread only when the core sent every reply along with the comment. */
internal fun needsReplyFetch(comment: Comment) = comment.id.isNotBlank() && comment.replyCount > comment.replies.size

/** Collection history uses the series ID, but comments and actions target the playing video. */
internal fun commentTargetId(session: PlaySession): String {
    val epId = session.episodes.firstOrNull { it.index == session.currentEpisodeIndex }?.id?.trim().orEmpty()
    if (epId.isEmpty()) return session.id
    return when (session.source) {
        Mode.HONGGUO -> if (session.id.isEmpty()) session.id else "${session.id}:$epId"
        Mode.DOUYIN -> epId
        Mode.BILI -> if (epId.startsWith("ep") || epId.startsWith("BV", ignoreCase = true)) epId else session.id
        else -> session.id
    }
}

internal fun commentSessionKey(session: PlaySession): String =
    "${session.sessionId}|${session.source.id}|${commentTargetId(session)}"

internal fun mergeCommentPage(base: CommentPage, next: CommentPage): CommentPage {
    val seen = base.items.mapTo(HashSet(base.items.size + next.items.size)) { it.id }
    val fresh = next.items.filter { it.id.isEmpty() || seen.add(it.id) }
    val items = if (fresh.isEmpty()) base.items else base.items + fresh
    val nextCursor = next.nextCursor
    val hasMore = next.hasMore && nextCursor.isNotEmpty() && nextCursor != base.nextCursor
    return CommentPage(items = items, nextCursor = nextCursor, hasMore = hasMore)
}

enum class ShortDrawerTab(val label: String) { EPISODES("选集"), RELATED("相关作品"), COMMENTS("评论"), MIX("合集") }

data class DetailUi(
    val card: MediaCard,
    val load: Load<Detail> = Load.Loading,
    val routeId: String = "",
    val group: Int = 0,
    /** The 片源 being opened in place of the one shown. */
    val openingSource: String = "",
)

data class DynamicPostUi(
    val card: MediaCard,
    val selectedImageIndex: Int = 0,
    val fullscreenImage: Boolean = false,
    val body: PostBody? = null,
    /** A photo note's topics and its like, collect and follow, from its detail (#1484). */
    val tags: List<String> = emptyList(),
    val actions: PlayActions = PlayActions(),
)

/** Computes the initial episode/chapter group so DetailScreen opens on the resumed chapter's range. */
internal fun initialDetailGroup(det: Detail, routeId: String = det.resumeRouteId): Int {
    val resolvedRouteId = routeId.ifEmpty { det.routes.firstOrNull()?.id.orEmpty() }
    val episodes = (det.routes.firstOrNull { it.id == resolvedRouteId } ?: det.routes.firstOrNull())?.episodes.orEmpty()
    if (episodes.isEmpty()) return 0
    val pos = episodes.indexOfFirst { it.index == det.resumeEpisodeIndex }
    val targetIndex = if (pos >= 0) pos else det.resumeEpisodeIndex.coerceAtLeast(0)
    val maxGroup = ((episodes.size - 1) / EPISODES_PER_GROUP).coerceAtLeast(0)
    return (targetIndex / EPISODES_PER_GROUP).coerceIn(0, maxGroup)
}

/** MyLive's 关注, with 开播中, 全部关注 and its groups as filters. */
private const val LIVE_FOLLOW_CHANNEL = "live"

/** The mode an author's page opens in: a B站 room in MyLive has its UP主's in MyBili (#1944). */
internal fun creatorModeOf(source: Mode, id: String): Mode =
    if (source == Mode.LIVE && id.startsWith("bilibili:")) Mode.BILI else source

data class CreatorUi(
    val source: Mode,
    val authorId: String,
    val initialName: String = "",
    val initialAvatar: String = "",
    val initialSubtitle: String = "",
    val followedOverride: Boolean? = null,
    val followBusy: Boolean = false,
    /** The 抖音 video this page was opened from: its works open at it, marked. "" opens at the newest (#1399). */
    val playingId: String = "",
    /** [MediaCard.authorToken], for a plugin's author. */
    val authorToken: String = "",
    /** The folder this page lists instead of an author's works (#1411). */
    val folder: MediaCard? = null,
    /** 推特's page on a phone or tablet: a waterfall that opens on the author's videos (#1402). */
    val videoWaterfall: Boolean = false,
    /** The 抖音 music whose posts this page lists instead of an author's (#1886). */
    val musicId: String = "",
    /** The video [musicId]'s page was opened from: more of its kind follow the music's posts (#2019). */
    val musicVideoId: String = "",
) {
    val channel: String get() = when {
        musicId.isNotEmpty() -> "music:$musicId"
        folder != null -> "folder:${folder.id}"
        authorToken.isEmpty() -> "author:$authorId"
        else -> "author:$authorId:$authorToken"
    }
    val filter: Map<String, String> get() = when {
        videoWaterfall -> mapOf("tab" to "video")
        playingId.isEmpty() -> emptyMap()
        else -> mapOf("at" to playingId)
    }
}

internal enum class HongguoStart(val channel: String, val label: String) {
    SWIPE("recommend", "刷剧"), DISCOVER("discover", "推荐"), RANK("rank", "榜单"), RECENT("track", "最近观看"),
}

private const val PREF_HONGGUO_START = "hongguoStart"
private const val PREF_HONGGUO_LIST = "hongguoList"
private const val PREF_YOUTUBE_LIST = "youtubeList"
private const val PREF_YOUTUBE_HIDE_SHORTS = "youtubeHideShorts"
private const val PREF_YOUTUBE_SPONSOR_BLOCK = "youtubeSponsorBlock"
private const val PREF_LIQUID_GLASS_DOCK = "liquidGlassDock"
private const val PREF_UI_SCALE = "uiScale"
private const val PREF_TV_FAR_VIEW = "tvFarView"
private const val PREF_TV_TEXT_SCALE = "tvTextScale"
private const val PREF_SHORT_COVERS_LARGE = "shortCoversLarge"
private const val PREF_DOUYIN_RECOMMEND_GRID = "douyinRecommendGrid"
private const val PREF_DOUYIN_GRID_ASPECT = "douyinGridAspect"
private const val PREF_COMMENT_SWIPE_GESTURES = "commentSwipeGestures"
private const val PREF_LEFT_SWIPE_OPENS_AUTHOR = "leftSwipeOpensAuthor"
private const val PREF_SAVE_NAME_TEMPLATE = "saveNameTemplate"
private const val PREF_SAVE_TITLE_MAX = "saveTitleMax"
private const val PREF_DOUYIN_RECOMMEND_HIDES_LIVE = "douyinRecommendHidesLive"
private const val PREF_BILI_HIDES_BANNER = "biliHidesBanner"
private const val PREF_BILI_HIDES_RESUME = "biliHidesResume"
private const val PREF_HIDES_HOT_SEARCH = "hidesHotSearch"
private const val PREF_SEARCH_TAB_IN_MODE = "searchTabInMode"
private const val PREF_DOUYIN_CITY = "douyinCity"
private const val PREF_DOUYIN_RECOMMEND_ORIENT = "douyinRecommendOrient"

/** 推荐 fetches past pages its filters leave empty until this many cards in a row are left out (the desktop's 连续过滤暂停上限, #1101). */
internal const val DOUYIN_FILTERED_RUN_CAP = 30

/** 推荐画幅 (#1101, the phone's #1037): which shape of video Douyin 推荐 keeps. */
internal enum class DouyinRecommendOrient(val key: String, val label: String) {
    ALL("all", "不限"),
    PORTRAIT("portrait", "仅竖屏"),
    LANDSCAPE("landscape", "仅横屏"),
    ;

    /** A video's shape is its own width and height; a live room, a video of no known size and a square one always stay. */
    fun rejects(card: MediaCard): Boolean {
        if (this == ALL || card.isLive) return false
        val w = card.extra["videoWidth"]?.jsonPrimitive?.intOrNull ?: return false
        val h = card.extra["videoHeight"]?.jsonPrimitive?.intOrNull ?: return false
        return if (this == PORTRAIT) w > h else h > w
    }

    companion object {
        fun of(key: String?): DouyinRecommendOrient = entries.firstOrNull { it.key == key } ?: ALL
    }
}
private const val PREF_DOUYIN_AUTO_LANDSCAPE = "douyinAutoLandscape"
private const val PREF_DOUYIN_LANDSCAPE_HIDES_INFO = "douyinLandscapeHidesInfo"
private const val PREF_HONGGUO_AUTOPLAY_NEXT = "hongguoAutoplayNext"
private const val PREF_HONGGUO_PROGRESS_HIDDEN = "hongguoProgressHidden"
private const val PREF_PAUSE_ICON_SHOWN = "pauseIconShown"
private const val PREF_TABLET_SIDEBAR_COLLAPSED = "tabletSidebarCollapsed"

/** The id of 媒体库's 稍后观看 shelf (yt.BrowseWatchLater). */
internal const val YOUTUBE_WATCH_LATER = "VLWL"

/** The id of 媒体库's 观看记录 shelf (yt.BrowseHistory). */
internal const val YOUTUBE_HISTORY = "FEhistory"

/** The feeds ([AppViewModel.feedKey]) with a list of what was watched, which the core hides in 无痕模式 (#1151). */
private val HISTORY_FEEDS = setOf(
    "tvbox/discover", "bili/mine", "renren/mine", "ximalaya/mine", "youtube/library", "douyin/history", "douyin/me:history", "hongguo/me:history", "fanqie/recent", "emby/home", "jellyfin/home", "webdav/home", "radio/mine",
)

/** The modes [TvSettings.refreshOnEnter] loads anew each time one is switched to (#1154). */
internal val REFRESH_ON_ENTER = setOf(Mode.DOUYIN, Mode.HONGGUO, Mode.TIKTOK)

/** YouTube's 订阅 tab, whose filters are shorts=hide and channel=<ID> (#758). */
internal const val YOUTUBE_SUBS = "subs"
internal const val PREF_THEME_MODE = "themeMode"
internal const val PREF_TOUCH_ORIENTATION = "touchOrientation"
internal const val PREF_TV_PLAYER_CLOCK = "tvPlayerClock"
private const val PREF_EMBEDDED_SUBTITLE = "embeddedSubtitle"
internal const val PREF_TV_LONG_VIDEO_SCALE = "tvLongVideoScale"
private const val PREF_PLUGIN_VIDEO_SCALE = "pluginVideoScale."
internal const val PREF_TV_SHORT_PROGRESS_HIDDEN = "tvShortProgressHidden"
internal const val PREF_TV_SHORT_CAPTION_HIDDEN = "tvShortCaptionHidden"
internal const val PREF_TV_SEEK_STEP_SEC = "tvSeekStepSec"
internal const val PREF_INTERFACE_MODE = "interfaceMode"

/** Which interface shows: the detected one, or the one 设置 › 界面模式 forces (#898). */
enum class InterfaceMode(val id: String, val label: String, val hint: String) {
    AUTO("auto", "自动适配", "按设备自动选择触屏或 TV 界面"),
    TOUCH("touch", "触屏模式", "手机与平板的触屏界面"),
    TV("tv", "TV 遥控模式", "大屏遥控界面，也支持触屏点按");

    fun isTv(detected: Boolean): Boolean = when (this) {
        AUTO -> detected
        TOUCH -> false
        TV -> true
    }

    companion object {
        fun fromId(id: String?): InterfaceMode = entries.firstOrNull { it.id == id } ?: AUTO
        fun next(cur: InterfaceMode): InterfaceMode = entries[(cur.ordinal + 1) % entries.size]
    }
}

enum class TouchScreenOrientation(val id: String, val label: String) {
    AUTO("auto", "自动"),
    PORTRAIT("portrait", "默认竖屏"),
    LANDSCAPE("landscape", "默认横屏");

    fun baseActivityOrientation(): Int = when (this) {
        AUTO -> ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
        PORTRAIT -> ActivityInfo.SCREEN_ORIENTATION_SENSOR_PORTRAIT
        LANDSCAPE -> ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
    }

    companion object {
        fun fromId(id: String?): TouchScreenOrientation = entries.firstOrNull { it.id == id } ?: AUTO
        fun next(cur: TouchScreenOrientation): TouchScreenOrientation = entries[(cur.ordinal + 1) % entries.size]
    }
}

enum class TvPlayerClockMode(val id: String, val label: String) {
    OFF("off", "不显示"),
    WITH_CONTROLS("controls", "按确认键显示"),
    ALWAYS("always", "始终显示");

    companion object {
        fun fromId(id: String?): TvPlayerClockMode = entries.firstOrNull { it.id == id } ?: WITH_CONTROLS
        fun next(cur: TvPlayerClockMode): TvPlayerClockMode = entries[(cur.ordinal + 1) % entries.size]
    }
}

internal fun loadTouchOrientation(prefs: SharedPreferences): TouchScreenOrientation =
    TouchScreenOrientation.fromId(prefs.getString(PREF_TOUCH_ORIENTATION, null))

internal fun loadTvPlayerClockMode(prefs: SharedPreferences): TvPlayerClockMode =
    TvPlayerClockMode.fromId(prefs.getString(PREF_TV_PLAYER_CLOCK, null))

internal fun loadThemeMode(prefs: SharedPreferences): AppThemeMode =
    AppThemeMode.fromId(prefs.getString(PREF_THEME_MODE, null))

/** Phones default to SYSTEM (跟随系统) while TV boxes keep DARK default for dark-room viewing. */
internal fun loadThemeMode(prefs: SharedPreferences, isTv: Boolean): AppThemeMode {
    val saved = prefs.getString(PREF_THEME_MODE, null)
    return if (saved != null) AppThemeMode.fromId(saved)
    else if (isTv) AppThemeMode.DARK else AppThemeMode.SYSTEM
}

internal fun saveThemeMode(prefs: SharedPreferences, mode: AppThemeMode): AppThemeMode {
    prefs.edit().putString(PREF_THEME_MODE, mode.id).apply()
    return mode
}

internal fun isTvDevice(context: Context): Boolean = detectIsTvDevice(context)

internal fun MediaCard.reservationOnly() = extra["reservationOnly"] == JsonPrimitive(true)

/** Where a touch tap on a card goes (iOS `MediaCard.destination` and `player`). */
internal enum class PhoneCardRoute { FOLDER, DYNAMIC_POST, CREATOR, LIVE_PLAYER, DETAIL, SHORT_FEED, READER, LONG_PLAYER }

/**
 * Text-readable novel sources: the built-in novel modes plus plugins declaring `reader` (#1832).
 * Q&A / article feed plugins (`layout == "feed"`, e.g. MyZhihu) are NOT novel readers
 * and route through [isFeedLayoutMode] to the vertical Zhihu Q&A detail screen instead.
 */
internal fun isReadableSource(source: Mode, info: ModeInfo? = null): Boolean =
    source == Mode.FANQIE || source == Mode.WEREAD || source.id == "weread" || source.id == "mywxread" ||
        info.declares(CAP_READER)

/** Single-column Q&A / article feed plugins (`layout: "feed"`, e.g. MyZhihu). */
internal fun isFeedLayoutMode(source: Mode, info: ModeInfo? = null): Boolean =
    info?.isFeedLayout == true || source.id == "zhihu" || source.id == "myzhihu"

internal fun MediaCard.isVideoContentKind(): Boolean =
    extra["contentKind"]?.jsonPrimitive?.contentOrNull.equals("video", ignoreCase = true)

internal fun phoneCardRouteFor(card: MediaCard, modeInfo: ModeInfo? = null): PhoneCardRoute = when {
    card.isFolder -> PhoneCardRoute.FOLDER
    card.isUserCard -> PhoneCardRoute.CREATOR
    card.isLive || card.source == Mode.LIVE -> PhoneCardRoute.LIVE_PLAYER
    isFeedLayoutMode(card.source, modeInfo) ->
        if (card.isVideoContentKind()) PhoneCardRoute.LONG_PLAYER else PhoneCardRoute.DETAIL
    card.isDynamicPostCard -> PhoneCardRoute.DYNAMIC_POST
    card.isCollection -> PhoneCardRoute.DETAIL
    // A video note opens in the swipe player, as a 抖音 video does, not on a film's detail page (#1484).
    modeInfo?.isSocialLayout == true -> PhoneCardRoute.SHORT_FEED
    card.source == Mode.DOUYIN || card.source == Mode.TIKTOK || card.isShortDrama -> PhoneCardRoute.SHORT_FEED
    isReadableSource(card.source, modeInfo) && card.isVideoContentKind() -> PhoneCardRoute.LONG_PLAYER
    isReadableSource(card.source, modeInfo) -> PhoneCardRoute.READER
    card.source == Mode.XIMALAYA || card.source == Mode.BILI || card.source == Mode.YOUTUBE ||
        card.source == Mode.RENREN || card.source == Mode.TVBOX || card.source == Mode.DONGPIAN -> PhoneCardRoute.LONG_PLAYER
    // Plugin modes keep the shared rules.
    else -> when (openActionFor(card)) {
        OpenAction.FOLDER -> PhoneCardRoute.FOLDER
        OpenAction.DYNAMIC_POST -> PhoneCardRoute.DYNAMIC_POST
        OpenAction.CREATOR -> PhoneCardRoute.CREATOR
        OpenAction.LIVE_PLAYER -> PhoneCardRoute.LIVE_PLAYER
        OpenAction.SHORT_FEED -> PhoneCardRoute.SHORT_FEED
        OpenAction.LONG_PLAYER -> PhoneCardRoute.LONG_PLAYER
        OpenAction.DETAIL -> PhoneCardRoute.DETAIL
    }
}

/** The layer a touch page chain starts from: players, readers and modals return to it. */
private tailrec fun phoneChainRoot(state: RemoteState): RemoteState = when (state) {
    is RemoteState.Modal -> phoneChainRoot(state.returnTo)
    is RemoteState.LongPlayer -> phoneChainRoot(state.returnTo)
    is RemoteState.ShortFeed -> phoneChainRoot(state.returnTo)
    is RemoteState.Reader -> phoneChainRoot(state.returnTo)
    else -> state
}

internal sealed interface EndOfPlaybackAction {
    data object None : EndOfPlaybackAction
    data class Episode(val index: Int) : EndOfPlaybackAction
    data class CollectionVideo(val routeId: String, val episode: dev.margbug.mydouyin.tv.core.Episode) : EndOfPlaybackAction
    data class NextCard(val card: MediaCard, val seasonTransition: Boolean) : EndOfPlaybackAction
    data object ShortQueueNext : EndOfPlaybackAction
    data object ShowLastEpisodeToast : EndOfPlaybackAction
}

private fun PlaySession.nextEpisode(): Episode? {
    val pos = episodes.indexOfFirst { it.index == currentEpisodeIndex }
    return if (pos >= 0) {
        episodes.getOrNull(pos + 1)
    } else {
        episodes.firstOrNull { it.index > currentEpisodeIndex }
    }
}

private fun PlaySession.playableNextCard(): MediaCard? = nextCard?.takeIf { next ->
    !next.reservationOnly() &&
        !(next.source == source && next.id == id && next.episodeIndex == currentEpisodeIndex)
}

internal fun prefetchKey(r: PlayRequest): String =
    "${r.source.id}|${r.id}|${r.routeId}|${r.episodeIndex}|${r.episodeId}|${r.quality}|${r.audioQuality}|${r.audioTrack}" + if (r.livePreview == true) "|preview" else ""

internal fun nextPrefetchRequest(
    session: PlaySession?,
    request: PlayRequest?,
    queue: PlaybackQueue?,
    queuedRequest: (MediaCard) -> PlayRequest,
    embeddedFeed: Boolean,
): PlayRequest? {
    // The embedded feed's next page is always its next card (iOS `.dramaRecommend`).
    if (session != null && !embeddedFeed) {
        if (session.episodes.size > 1) {
            val nextEp = session.nextEpisode()
            if (nextEp != null && request != null) {
                return request.copy(episodeIndex = nextEp.index, episodeId = nextEp.id)
            }
        }
        session.playableNextCard()?.let { return queuedRequest(it) }
    }
    val next = queue?.cards?.getOrNull(queue.index + 1) ?: return null
    return queuedRequest(next)
}

internal fun hongguoUpdateStartIndex(card: MediaCard, detail: Detail): Int {
    if (card.hongguoUpdateBadge == "有新季") return 0
    val route = detail.routes.firstOrNull { it.id == detail.resumeRouteId }
        ?: detail.routes.firstOrNull { it.episodes.isNotEmpty() }
    return route?.episodes?.firstOrNull { it.index >= card.episode }?.index ?: -1
}

internal fun nextPlaybackAfterEnd(
    session: PlaySession,
    isShortFeed: Boolean,
    autoplayNext: Boolean,
): EndOfPlaybackAction {
    val nextEp = session.nextEpisode()
    val playableNextCard = session.playableNextCard()
    if (isShortFeed) {
        if (nextEp != null) return EndOfPlaybackAction.Episode(nextEp.index)
        if (autoplayNext && playableNextCard != null) {
            return EndOfPlaybackAction.NextCard(
                card = playableNextCard,
                seasonTransition = playableNextCard.source == session.source && playableNextCard.id != session.id,
            )
        }
        return if (session.episodes.size > 1) EndOfPlaybackAction.ShowLastEpisodeToast else EndOfPlaybackAction.ShortQueueNext
    }
    if (!autoplayNext && session.routes.none { it.id == "collection" && it.active }) return EndOfPlaybackAction.None
    if (nextEp != null) return EndOfPlaybackAction.Episode(nextEp.index)
    collectionStep(session, +1)?.let { (routeId, ep) -> return EndOfPlaybackAction.CollectionVideo(routeId, ep) }
    if (playableNextCard != null) {
        return EndOfPlaybackAction.NextCard(
            card = playableNextCard,
            seasonTransition = playableNextCard.source == session.source && playableNextCard.id != session.id,
        )
    }
    return EndOfPlaybackAction.None
}

/**
 * With 自动连播 off, a single short video on a phone starts over at its end instead of moving on (iOS: shorts
 * loop like the apps they come from); dramas, series with a next card and live rooms keep advancing.
 */
internal fun loopsOnPhone(session: PlaySession): Boolean =
    !session.isLive && session.episodes.size <= 1 && !session.isShortDrama && session.playableNextCard() == null

/** Previous episode metadata for cross-episode horizontal rewind in short dramas (#1258). */
internal data class PreviousEpisodeInfo(val episode: Episode, val number: Int) {
    val durationMs: Long get() = episode.durationSec.coerceAtLeast(0) * 1000L
}

internal fun previousEpisodeInfo(session: PlaySession?): PreviousEpisodeInfo? {
    if (session == null || !session.isShortDrama || session.episodes.size <= 1) return null
    val pos = session.episodes.indexOfFirst { it.index == session.currentEpisodeIndex }
    if (pos <= 0) return null
    return PreviousEpisodeInfo(episode = session.episodes[pos - 1], number = pos)
}

/** The background audio the dock orb and the tablet mini bar show and control. */
internal interface BackgroundAudio {
    val session: PlaySession?
    val isPlaying: Boolean
    fun toggle()
    fun positionMs(): Long
    fun durationMs(): Long
}

internal val Mode.isTwitter: Boolean get() = id == "twitter"

private fun MediaCard.isTwitterVideo() = source.isTwitter && extra["playable"]?.jsonPrimitive?.booleanOrNull == true

/** 推特's lists whose videos swipe from one to the next: 主页 (#1344) and an author's (#1402). */
private fun swipesTweetVideos(feedKey: String?) = feedKey == "twitter/home" || feedKey?.startsWith("twitter/author:") == true

private const val TV_LOCKED_MESSAGE = "这个平台加了密码锁，请切回手机或平板界面解锁"

/** The feed being watched. Its queue grows as more cards load. */
data class PlaybackQueue(
    val cards: List<MediaCard>,
    val index: Int,
    val feedKey: String?,
    /** Where it was opened: the cards before it were passed over, so 随机连播 has them still to play. */
    val openedAt: Int = index,
) {
    val current: MediaCard get() = cards[index]

    /** One of the cards yet to play, at random, moved to follow [current], so that ↑ goes back over what has played (#1742). */
    fun shuffleNext(random: Random = Random): PlaybackQueue {
        val pick = cards.indices.filter { it != index && (it < openedAt || it > index) }.randomOrNull(random) ?: return this
        val at = if (pick < index) index - 1 else index
        val moved = cards.toMutableList().apply { add(at + 1, removeAt(pick)) }
        return copy(cards = moved, index = at, openedAt = if (pick < openedAt) openedAt - 1 else openedAt)
    }

    fun step(delta: Int): PlaybackQueue? = (index + delta).takeIf { it in cards.indices }?.let { copy(index = it) }

    fun append(items: List<MediaCard>): PlaybackQueue {
        val action = openActionFor(current)
        val seen = cards.mapTo(HashSet(cards.size)) { "${it.source.id}:${it.id}" }
        val playable = items.filter {
            !it.reservationOnly() && !it.isUserCard && !it.isDynamicPostCard &&
                (!swipesTweetVideos(feedKey) || it.isTwitterVideo()) &&
                (action != OpenAction.LONG_PLAYER || openActionFor(it) == action) &&
                seen.add("${it.source.id}:${it.id}")
        }
        return copy(cards = cards + playable)
    }
}

/** Live channels the player can step through with ↑↓, CH± or the channel list. */
data class LiveList(val groups: List<Pair<String, List<MediaCard>>>, val index: Int) {
    val flat: List<MediaCard> get() = groups.flatMap { it.second }

    /** The channel [delta] away, round past either end as a TV's channels go; null with no other channel. */
    fun step(delta: Int): Int? {
        val n = flat.size
        return if (n < 2) null else ((index + delta) % n + n) % n
    }
}

enum class KeyboardLayout { T9, LETTERS }

/**
 * The search box and its remote keyboard. Both layouts type real characters into [text]; on T9 a
 * lettered key first opens [picking], its letters and digit to choose from (#305).
 */
data class SearchUi(
    val text: String = "",
    val layout: KeyboardLayout = KeyboardLayout.T9,
    val picking: String? = null,
    val suggest: SuggestResponse = SuggestResponse(),
    val submission: SearchSubmission? = null,
    /** When non-null, search is locked strictly to this single platform (#469). */
    val lockedMode: Mode? = null,
    /** The short video search was opened from (#1491). */
    val openedFrom: MediaCard? = null,
) {
    /** Words of [openedFrom] to offer while nothing is typed; the first is what an empty search looks for. */
    val related: List<String> get() = openedFrom?.takeIf { it.source == lockedMode }?.relatedSearches.orEmpty()

    fun press(key: String): SearchUi =
        if (layout == KeyboardLayout.T9 && T9.options(key).isNotEmpty()) copy(picking = key) else copy(text = text + key, picking = null)

    fun pick(char: String) = copy(text = text + char, picking = null)
    fun cancelPick() = copy(picking = null)
    fun backspace() = copy(text = text.dropLast(1), picking = null)
    fun withText(value: String) = copy(text = value, picking = null)

    /** Switching layouts keeps what was typed: both type the same characters. */
    fun toggleLayout() = copy(layout = if (layout == KeyboardLayout.T9) KeyboardLayout.LETTERS else KeyboardLayout.T9, picking = null)

    /** The core answers a typed query without hot words; keep the last ones for [candidates]. */
    fun withSuggest(r: SuggestResponse) = copy(suggest = if (r.hot.isEmpty()) r.copy(hot = suggest.hot) else r)

    /** Words offered next to the keyboard: the source's suggestions, then recent and hot words matching [text]. */
    fun candidates(): List<String> =
        (suggest.suggestions + (suggest.recent + suggest.hot).filter { T9.matches(text, it) }).distinct()
}

data class SearchSubmission(
    val query: String,
    val mode: Mode?,
    val load: Load<SearchResponse> = Load.Loading,
    val loadingMoreKeys: Set<String> = emptySet(),
    /** The options picked of a single-mode search's [SearchSection.filters] (YouTube's 筛选, #758). */
    val filter: Map<String, String> = emptyMap(),
    /** The groups last offered, kept while a pick searches again so the bar stays put. */
    val offered: List<FilterGroup> = emptyList(),
    /** The TV's 标签 and 评分 picks, which narrow the 番茄 books already loaded (#1308, #1429). */
    val bookFilter: Map<String, String> = emptyMap(),
) {
    /** The filter groups to show: this answer's, or while it loads the last ones offered. */
    val filterGroups: List<FilterGroup>
        get() = load.valueOrNull?.sections?.firstNotNullOfOrNull { it.filters.ifEmpty { null } } ?: offered
}

/** The core's answer for a list's cursor whose pager it no longer keeps. */
internal fun Throwable?.isCursorExpired(): Boolean = (this as? CoreException)?.detail?.code == "cursor_expired"

internal fun dedupCards(base: List<MediaCard>, extra: List<MediaCard>): List<MediaCard> {
    if (extra.isEmpty()) return base
    val seen = base.mapTo(HashSet(base.size + extra.size)) { "${it.source.id}:${it.id}" }
    val fresh = extra.filter { seen.add("${it.source.id}:${it.id}") }
    return if (fresh.isEmpty()) base else base + fresh
}

/** The next page's shelves after [base]'s: one shown already takes the new cards, the rest go below. */
internal fun mergeShelves(base: List<Shelf>, extra: List<Shelf>): List<Shelf> {
    val merged = base.toMutableList()
    for (shelf in extra) {
        val i = merged.indexOfFirst { it.id == shelf.id && it.title == shelf.title }
        if (i < 0) merged += shelf else merged[i] = merged[i].copy(items = dedupCards(merged[i].items, shelf.items))
    }
    return merged
}

internal const val BILI_HOME_REFRESH_CAP = 700

/** Puts a freshly fetched B站首页推荐 batch above the cards already loaded in this session. */
internal fun mergeBiliHomeRefresh(previous: FeedPage, fresh: FeedPage, cap: Int = BILI_HOME_REFRESH_CAP): FeedPage {
    val head = dedupCards(emptyList(), fresh.items)
    val merged = dedupCards(head, previous.items).take(cap.coerceAtLeast(0))
    return fresh.copy(items = merged)
}

internal fun SearchSection.mergePage(next: SearchSection): SearchSection =
    copy(
        items = dedupCards(items, next.items),
        nextCursor = if (next.error.isNotEmpty() && next.nextCursor.isEmpty()) nextCursor else next.nextCursor,
        error = next.error,
        errorCode = next.errorCode,
        verify = next.verify,
    )

internal fun SearchResponse.mergeSectionPage(sectionKey: String, next: SearchSection): SearchResponse =
    copy(
        sections = sections.map { sec ->
            if (sec.sectionKey == sectionKey) sec.mergePage(next) else sec
        },
    )

internal fun searchQueueFeedKey(query: String, sectionKey: String): String = "search:$sectionKey|$query"

data class LoginUi(
    val mode: Mode,
    val start: Load<QrStart> = Load.Loading,
    val message: String = "",
    val retry: Boolean = false,
    /** Which of [ModeInfo.qrLogins] it is, null for a mode with a single one. */
    val site: QrLogin? = null,
)

internal data class AiSearchUi(val mode: Mode, val prompt: String, val load: Load<AISearchResponse> = Load.Loading)

internal fun collectKey(card: MediaCard): String = "${card.source.id}:${card.id}"

/** iOS `toggleCollection` wording: dramas are 追剧, Fanqie is 书架, the rest 收藏. */
internal fun collectToastFor(source: Mode, collected: Boolean, title: String): String {
    val verb = when (source) {
        Mode.HONGGUO, Mode.RENREN, Mode.TVBOX, Mode.DONGPIAN -> if (collected) "已加入追剧" else "已取消追剧"
        Mode.FANQIE -> if (collected) "已加入书架" else "已移出书架"
        else -> if (collected) "已加入收藏" else "已移出收藏"
    }
    return if (title.isBlank()) verb else "$verb「$title」"
}

internal data class WebLoginUi(
    val mode: Mode,
    val page: WebLogin,
    val importing: Boolean = false,
    val error: String = "",
    val searchQuery: String? = null,
    /** The verification this login is made in place of: retried once signed in, dismissed if not (#1520). */
    val insteadOf: VerificationUi? = null,
) {
    val startUrl: String
        get() = if (mode == Mode.DOUYIN && !searchQuery.isNullOrBlank()) {
            "https://www.douyin.com/search/" + android.net.Uri.encode(searchQuery)
        } else page.url
}

data class PairUi(val peer: CompanionPeer, val code: String = "", val busy: Boolean = false, val error: String = "")

data class ToastUi(val message: String, val level: ToastLevel, val id: Long)

/** 3 s, longer for a message with steps to follow (#221's WebView guide), up to 10 s. */
internal fun toastDurationMs(message: String): Long = (message.length * 100L).coerceIn(3_000L, 10_000L)

data class DiskUi(val sourceId: String, val sourceName: String, val path: List<String> = listOf("/"), val entries: Load<List<DiskEntry>> = Load.Loading)

/** A phone can open the remote's QR code only when it names the TV's LAN address, not loopback (#306). */
internal fun phoneCanReach(remoteWebUrl: String): Boolean {
    val host = remoteWebUrl.substringAfter("://", "").substringBefore('/').substringBeforeLast(':')
    return host.isNotEmpty() && host != "127.0.0.1" && host != "localhost"
}

/** Error code of MyTV calls made before any subscription is added (HTTP 409). */
const val NEED_SOURCE = "need_source"

/** need_companion for type-3 JAR sites this device could run once 本机解析 T3 is on (#747). */
const val NEED_LOCAL_T3 = "need_local_t3"

/** What turning 本机解析 T3 on costs, said wherever the app offers it. */
const val LOCAL_T3_OFFER = "也可以让这台设备自己解析其中含 classes.dex 的 JAR 源（实验）：会下载并运行订阅里的代码，请只对可信订阅开启。Python / JS 源仍要桌面伴侣。"

/** [AppViewModel.restoreFocusKey] value asking the page's first card to take focus once it exists. */
const val FOCUS_FIRST = "\u0000first"

internal fun startupMode(
    defaultMode: Mode,
    modes: List<ModeInfo>,
    hiddenModes: Set<Mode> = emptySet(),
): Mode {
    val available = modes.map { it.id }.filter { it !in hiddenModes }.ifEmpty { modes.map { it.id } }
    return defaultMode.takeIf { it in available }
        ?: available.firstOrNull()
        ?: Mode.TVBOX
}

internal data class ModeVisibilityUpdate(
    val settings: TvSettings,
    val fallbackActiveMode: Mode? = null,
    val blockedLastVisible: Boolean = false,
)

/**
 * Toggles [target] in [settings.hiddenModes], keeping at least one platform visible and moving
 * `defaultMode` / [activeMode] to the first remaining visible platform when hidden.
 */
internal fun toggleModeVisibility(
    settings: TvSettings,
    activeMode: Mode,
    target: Mode,
    modeInfos: List<ModeInfo> = emptyList(),
): ModeVisibilityUpdate {
    val hidden = settings.hiddenModes.toMutableList()
    if (target in hidden) {
        hidden.removeAll { it == target }
        return ModeVisibilityUpdate(settings = settings.copy(hiddenModes = hidden))
    }
    val nextHidden = (hidden + target).distinct()
    val visible = ModeGroup.visibleModes(nextHidden.toSet(), modeInfos)
    if (visible.isEmpty()) {
        return ModeVisibilityUpdate(settings = settings, blockedLastVisible = true)
    }
    val nextDefault = if (settings.defaultMode in nextHidden) visible.first() else settings.defaultMode
    val nextActive = if (activeMode in nextHidden) visible.first() else null
    return ModeVisibilityUpdate(
        settings = settings.copy(hiddenModes = nextHidden, defaultMode = nextDefault),
        fallbackActiveMode = nextActive,
    )
}

/**
 * [hidden] with tab [id] shown again, or hidden; null when [id] is the last of [all] still shown,
 * which stays (#753).
 */
internal fun <T> toggleHiddenChannel(hidden: List<T>, all: List<T>, id: T): List<T>? = when {
    id in hidden -> hidden - id
    all.count { it !in hidden && it != id } == 0 -> null
    else -> hidden + id
}

/**
 * A live room met in a feed of short videos (抖音推荐) is one item of that feed: it plays in the short feed,
 * where ↑↓ go on to the feed's next video. Ringing through the feed's live rooms alone left ↓ bouncing
 * between two rooms of a PK (#1239); only a list of nothing but live rooms is a channel ring.
 */
internal fun liveJoinsShortFeed(card: MediaCard, list: List<MediaCard>): Boolean =
    card.isLive && list.any { !it.isLive && openActionFor(it) == OpenAction.SHORT_FEED }

/** Builds a D-pad channel switcher list, grouping Mode.LIVE rooms by their subscription group when >1 group exists. */
internal fun liveListFor(card: MediaCard, list: List<MediaCard>): LiveList {
    val lives = list.filter { it.isLive || it.source == Mode.LIVE }
        .let { if (it.any { c -> c.source == card.source && c.id == card.id }) it else listOf(card) + it }
        .distinctBy { "${it.source.id}:${it.id}" }
    val groupNames = lives.map { it.extra["group"]?.jsonPrimitive?.contentOrNull.orEmpty() }
    val distinctNonEmpty = groupNames.filter { it.isNotEmpty() }.distinct()
    val groups = if (distinctNonEmpty.size > 1) {
        val grouped = LinkedHashMap<String, MutableList<MediaCard>>()
        lives.forEachIndexed { i, c ->
            val g = groupNames[i].ifEmpty { "其他" }
            grouped.getOrPut(g) { mutableListOf() }.add(c)
        }
        grouped.entries.map { it.key to it.value.toList() }
    } else {
        listOf("" to lives)
    }
    val flatIndex = groups.flatMap { it.second }.indexOfFirst { it.source == card.source && it.id == card.id }.coerceAtLeast(0)
    return LiveList(groups, flatIndex)
}

internal const val MAX_LIVE_AUTO_DOWNGRADES = 4
private const val LIVE_REOPEN_REARM_MS = 60_000L
internal const val MAX_PREFETCHED = 2
internal const val MAX_UNDECODABLE_SKIPS = 3
/** How long a plugin's line has to play before the lines that failed are tried again, as on the desktop (#1752). */
internal const val LINE_PLAYED_MS = 30_000L

/** Picks the next lower quality tier from a finest-first live quality list, or null at the lowest tier. */
internal fun nextLowerLiveQuality(qualities: List<QualityOption>): QualityOption? {
    if (qualities.size < 2) return null
    val activeIdx = qualities.indexOfFirst { it.active }
    return if (activeIdx >= 0) qualities.getOrNull(activeIdx + 1) else qualities.getOrNull(1)
}

private val qualityLines = Regex("""(?<!\d)(\d{3,4})(?!\d)""")

/** The lines a quality label names ("高清 1080P", "720p60", "normal_540_0", "4K 超清"), or null. */
private fun qualityLinesOf(label: String): Int? {
    qualityLines.find(label)?.let { return it.groupValues[1].toInt() }
    val upper = label.uppercase()
    return when {
        "8K" in upper -> 4320
        "4K" in upper -> 2160
        "2K" in upper -> 1440
        else -> null
    }
}

private val HONGGUO_QUALITY_RESOLUTIONS = setOf(0, 1080, 720, 540, 480, 360)

/** Maps a Hongguo player quality option id ("智能", "1080p", "720P", etc.) to [TvSettings.hongguoResolution]. */
internal fun hongguoResolutionForQuality(id: String): Int? {
    val trimmed = id.trim()
    if (trimmed.isEmpty() || trimmed == "智能" || trimmed.equals("auto", ignoreCase = true)) return 0
    val lines = qualityLinesOf(trimmed) ?: return null
    return lines.takeIf { it in HONGGUO_QUALITY_RESOLUTIONS }
}

/**
 * The finest of an on-demand title's [qualities] with fewer lines than the active one, or null when
 * none is known to be lower. VOD lists come in each source's own order (Douyin puts 智能 first).
 * An active label naming no lines (Douyin's 智能 pick) takes [playingLines], the decoded stream's (#930).
 */
internal fun lowerResolutionQuality(qualities: List<QualityOption>, playingLines: Int? = null): QualityOption? {
    val active = qualities.firstOrNull { it.active }?.let { qualityLinesOf(it.label) ?: playingLines } ?: return null
    return qualities
        .mapNotNull { q -> qualityLinesOf(q.label)?.takeIf { it < active }?.let { q to it } }
        .maxByOrNull { it.second }?.first
}

class AppViewModel internal constructor(
    app: Application,
    sleepScope: CoroutineScope? = null,
    sleepClockMs: () -> Long = SystemClock::elapsedRealtime,
    private val localTime: () -> Calendar = { Calendar.getInstance() },
    private val startRuntime: suspend (Context, String) -> CoreStart = CoreRuntime::start,
) : AndroidViewModel(app) {
    constructor(app: Application) : this(app, null, SystemClock::elapsedRealtime)

    var core by mutableStateOf<CoreUi>(CoreUi.Starting)
        private set
    var client: CoreClient? = null
        private set
    /**
     * True while [AppRoot] composes a touch layout: card taps follow iOS tap-to-play
     * ([openCardForPhone]) and detail/creator pages stack in [phoneNav]. TV keeps [openActionFor].
     * Up here for [startCore], whose first requests read it while the rest is still being constructed (#1388).
     */
    internal var touchRouting by mutableStateOf(false)
        private set

    var imageLoader by mutableStateOf<ImageLoader?>(null)
        private set
    var remoteWebUrl by mutableStateOf("")
        private set
    private var bridge: NativeReverseBridge? = null

    // --- remote control ---
    var remote by mutableStateOf<RemoteState>(RemoteState.BrowseRail)
        private set
    private val _focus = MutableSharedFlow<Effect>(extraBufferCapacity = 8)
    /** [Effect.FocusRail] / [Effect.FocusContent] for the composition to act on. */
    val focusEffects: SharedFlow<Effect> = _focus
    private val _injectKeys = MutableSharedFlow<String>(extraBufferCapacity = 8)
    /** Phone-remote keys (`remote.key`) the activity replays as real key events. */
    val injectKeys: SharedFlow<String> = _injectKeys
    enum class ExitReason { BACK, SLEEP }
    private val _exit = Channel<ExitReason>(Channel.BUFFERED)
    val exitRequests = _exit.receiveAsFlow()
    private var lastBackAt = 0L

    // --- browsing ---
    internal val isTv: Boolean = isTvDevice(app)
    private val modePreferences = app.getSharedPreferences("browsing", Context.MODE_PRIVATE)
    private var channelsJob: Job? = null

    var hongguoList by mutableStateOf(modePreferences.getBoolean(PREF_HONGGUO_LIST, false))
        private set

    // Until a page is chosen, follow the core's first channel (刷剧 on current cores).
    private var preferredHongguoStart by mutableStateOf(
        modePreferences.getString(PREF_HONGGUO_START, null)?.let { id -> HongguoStart.entries.find { it.channel == id } },
    )
    internal val hongguoStart: HongguoStart get() = preferredHongguoStart ?: HongguoStart.SWIPE

    internal fun chooseHongguoStart(start: HongguoStart) {
        preferredHongguoStart = start
        modePreferences.edit().putString(PREF_HONGGUO_START, start.channel).apply()
    }

    fun toggleHongguoLayout() {
        hongguoList = !hongguoList
        modePreferences.edit().putBoolean(PREF_HONGGUO_LIST, hongguoList).apply()
    }

    /** The tablet sidebar folded away by its 收起 button, so the content takes the whole width (#894). */
    var tabletSidebarCollapsed by mutableStateOf(modePreferences.getBoolean(PREF_TABLET_SIDEBAR_COLLAPSED, false))
        private set

    fun toggleTabletSidebar() {
        tabletSidebarCollapsed = !tabletSidebarCollapsed
        modePreferences.edit().putBoolean(PREF_TABLET_SIDEBAR_COLLAPSED, tabletSidebarCollapsed).apply()
    }

    /** YouTube's browse grid as one column of full-width rows (#758), switched in its header or in settings. */
    var youtubeList by mutableStateOf(modePreferences.getBoolean(PREF_YOUTUBE_LIST, false))
        private set

    fun toggleYouTubeLayout() {
        youtubeList = !youtubeList
        modePreferences.edit().putBoolean(PREF_YOUTUBE_LIST, youtubeList).apply()
    }

    /**
     * YouTube 空降助手 (#758): skip the sponsors, intros and outros SponsorBlock marks, and color its
     * segments on the bar. Off by default and kept on this device, as the desktop keeps it beside its
     * session; Core sends the segments either way.
     */
    var youtubeSponsorBlock by mutableStateOf(modePreferences.getBoolean(PREF_YOUTUBE_SPONSOR_BLOCK, false))
        private set

    fun setYouTubeSponsorBlock(on: Boolean) {
        youtubeSponsorBlock = on
        modePreferences.edit().putBoolean(PREF_YOUTUBE_SPONSOR_BLOCK, on).apply()
    }

    /** 液态玻璃底栏 (#1400): the phone's tab bar shows the page through it. */
    internal var liquidGlassDock by mutableStateOf(modePreferences.getBoolean(PREF_LIQUID_GLASS_DOCK, true))
        private set

    internal fun chooseLiquidGlassDock(on: Boolean) {
        liquidGlassDock = on
        modePreferences.edit().putBoolean(PREF_LIQUID_GLASS_DOCK, on).apply()
    }

    /** 界面缩放 (#1758) as chosen on this device; [UiScaleRoot] draws the most of it that fits. */
    internal var uiScale by mutableStateOf(modePreferences.getFloat(PREF_UI_SCALE, 1f))
        private set

    internal fun chooseUiScale(scale: Float) {
        uiScale = scale
        modePreferences.edit().putFloat(PREF_UI_SCALE, scale).apply()
    }

    /** 远距离 (#1941): a TV's pages laid out to be read from the sofa. Off, everything is 标准 again. */
    internal var tvFarView by mutableStateOf(modePreferences.getBoolean(PREF_TV_FAR_VIEW, false))
        private set

    internal fun toggleTvFarView() {
        tvFarView = !tvFarView
        modePreferences.edit().putBoolean(PREF_TV_FAR_VIEW, tvFarView).apply()
    }

    /** 界面字号 under [tvFarView], kept while it is off. */
    internal var tvTextScale by mutableStateOf(modePreferences.getFloat(PREF_TV_TEXT_SCALE, 1.25f))
        private set

    internal fun cycleTvTextScale() {
        tvTextScale = FAR_TEXT_SCALES.let { it[(it.indexOf(tvTextScale) + 1) % it.size] }
        modePreferences.edit().putFloat(PREF_TV_TEXT_SCALE, tvTextScale).apply()
    }

    internal var appIcon by mutableStateOf(AppIcon.current(app))
        private set

    /** 应用图标 (#1650): the home screen's entry changes at once; the launcher redraws it in a moment. */
    internal fun chooseAppIcon(icon: AppIcon) {
        if (icon == appIcon) return
        icon.apply(getApplication<Application>())
        appIcon = icon
        showToast("应用图标已换成${icon.label}，桌面稍后更新")
    }

    /** Saves B站空降助手's server; Core says what is wrong with an address it cannot ask (#1140). */
    fun saveBiliSponsorServer(raw: String) = saveSettings({ it.copy(biliSponsorServer = raw.trim()) }) {
        showToast(if (raw.isBlank()) "已清除空降助手服务器" else "空降助手服务器已保存")
    }

    /** The segments of [s] 空降助手 colors: YouTube's switch is here, B站's and the types' actions in the core settings (#1140, #1716). */
    internal fun coloredSegments(s: PlaySession): List<SkipSegment> = coloredSegments(s, youtubeSponsorBlock, settings)

    internal fun setSponsorPolicy(category: SponsorCategory, policy: SponsorPolicy) =
        updateSettings { it.copy(biliSponsorPolicy = it.biliSponsorPolicy + (category.key to policy.key)) }

    /** A phone's 9:16 browse grid in two big columns instead of three compact ones (#813), switched in its top bar. */
    var shortCoversLarge by mutableStateOf(modePreferences.getBoolean(PREF_SHORT_COVERS_LARGE, false))
        private set

    fun toggleShortCoversSize() {
        shortCoversLarge = !shortCoversLarge
        modePreferences.edit().putBoolean(PREF_SHORT_COVERS_LARGE, shortCoversLarge).apply()
    }

    /**
     * Douyin 推荐 on a phone or tablet as a grid of videos instead of the single-video swipe feed
     * (#936, the desktop's #907), switched in its top bar or in settings.
     */
    var douyinRecommendGrid by mutableStateOf(modePreferences.getBoolean(PREF_DOUYIN_RECOMMEND_GRID, false))
        private set

    fun toggleDouyinRecommendGrid() {
        douyinRecommendGrid = !douyinRecommendGrid
        modePreferences.edit().putBoolean(PREF_DOUYIN_RECOMMEND_GRID, douyinRecommendGrid).apply()
    }

    /** The card shape of Douyin 推荐's grid (#990): upright 3:4 by default, or wide 16:9 / 4:3. */
    internal var douyinGridAspect by mutableStateOf(DouyinGridAspect.of(modePreferences.getString(PREF_DOUYIN_GRID_ASPECT, null)))
        private set

    internal fun updateDouyinGridAspect(aspect: DouyinGridAspect) {
        douyinGridAspect = aspect
        modePreferences.edit().putString(PREF_DOUYIN_GRID_ASPECT, aspect.key).apply()
    }

    /** Sideways swipes over Douyin's comments: right closes them, left opens the author (#983). On by default. */
    var commentSwipeGestures by mutableStateOf(modePreferences.getBoolean(PREF_COMMENT_SWIPE_GESTURES, true))
        private set

    fun updateCommentSwipeGestures(on: Boolean) {
        commentSwipeGestures = on
        modePreferences.edit().putBoolean(PREF_COMMENT_SWIPE_GESTURES, on).apply()
    }

    /**
     * 左滑进入作者主页 over Douyin's videos (#1689), on by default. Off, a sideways drag in the middle of the picture
     * seeks as one at its bottom does.
     */
    var leftSwipeOpensAuthor by mutableStateOf(modePreferences.getBoolean(PREF_LEFT_SWIPE_OPENS_AUTHOR, true))
        private set

    fun updateLeftSwipeOpensAuthor(on: Boolean) {
        leftSwipeOpensAuthor = on
        modePreferences.edit().putBoolean(PREF_LEFT_SWIPE_OPENS_AUTHOR, on).apply()
    }

    /** 保存文件命名 (#1890). */
    internal var saveNaming by mutableStateOf(
        SaveNaming(
            modePreferences.getString(PREF_SAVE_NAME_TEMPLATE, null) ?: SaveNaming.DEFAULT_TEMPLATE,
            modePreferences.getInt(PREF_SAVE_TITLE_MAX, SaveNaming.DEFAULT_TITLE_MAX),
        ),
    )
        private set

    internal fun updateSaveNaming(naming: SaveNaming) {
        saveNaming = naming
        modePreferences.edit().putString(PREF_SAVE_NAME_TEMPLATE, naming.template).putInt(PREF_SAVE_TITLE_MAX, naming.titleMax).apply()
    }

    /** 推荐过滤直播 (#989): Douyin 推荐 leaves its live rooms out, swipe feed and grid alike. Off by default. */
    var douyinRecommendHidesLive by mutableStateOf(modePreferences.getBoolean(PREF_DOUYIN_RECOMMEND_HIDES_LIVE, false))
        private set

    fun updateDouyinRecommendHidesLive(on: Boolean) {
        douyinRecommendHidesLive = on
        modePreferences.edit().putBoolean(PREF_DOUYIN_RECOMMEND_HIDES_LIVE, on).apply()
        refilterDouyinRecommend()
    }

    /** B 站's home leaves out the banner over its videos, whose cards join the grid (#1956). Off by default. */
    var biliHidesBanner by mutableStateOf(modePreferences.getBoolean(PREF_BILI_HIDES_BANNER, false))
        private set

    fun updateBiliHidesBanner(on: Boolean) {
        biliHidesBanner = on
        modePreferences.edit().putBoolean(PREF_BILI_HIDES_BANNER, on).apply()
    }

    /** B 站's home leaves out 继续观看 (#1956); the records stay in 片库. Off by default. */
    var biliHidesResume by mutableStateOf(modePreferences.getBoolean(PREF_BILI_HIDES_RESUME, false))
        private set

    fun updateBiliHidesResume(on: Boolean) {
        biliHidesResume = on
        modePreferences.edit().putBoolean(PREF_BILI_HIDES_RESUME, on).apply()
    }

    /** 隐藏搜索热搜 (#1956): a phone's search shows no platform's 热搜. Off by default. */
    var hidesHotSearch by mutableStateOf(modePreferences.getBoolean(PREF_HIDES_HOT_SEARCH, false))
        private set

    fun updateHidesHotSearch(on: Boolean) {
        hidesHotSearch = on
        modePreferences.edit().putBoolean(PREF_HIDES_HOT_SEARCH, on).apply()
    }

    /** 搜索默认范围 (#2026): the 搜索 tab starts in the platform being browsed rather than in all. Off by default. */
    var searchTabInMode by mutableStateOf(modePreferences.getBoolean(PREF_SEARCH_TAB_IN_MODE, false))
        private set

    fun updateSearchTabInMode(on: Boolean) {
        searchTabInMode = on
        modePreferences.edit().putBoolean(PREF_SEARCH_TAB_IN_MODE, on).apply()
    }

    /** Applies the filters just changed to what 推荐, App 推荐 and 精选 loaded, fetching on where nothing is left. */
    private fun refilterDouyinRecommend() = douyinRecommendations.keys.forEach { key ->
        filteredRun.remove(key)
        feeds[key]?.load?.valueOrNull?.let { fetchPastFilteredPage(key, it.items) }
    }

    /**
     * 横屏视频自动横屏播放 (#1021): a 抖音 or 小红书 (#1723) video wider than tall turns the phone, a tall one turns it
     * back. Off by default, so the feed keeps its orientation as #633 left it.
     */
    var feedAutoLandscape by mutableStateOf(modePreferences.getBoolean(PREF_DOUYIN_AUTO_LANDSCAPE, false))
        private set

    fun updateFeedAutoLandscape(on: Boolean) {
        feedAutoLandscape = on
        modePreferences.edit().putBoolean(PREF_DOUYIN_AUTO_LANDSCAPE, on).apply()
    }

    /**
     * 横屏进入时自动隐藏作者信息 (#1080): Douyin turned to landscape on a phone starts with the picture alone,
     * and a tap brings the author, caption and controls. On by default.
     */
    var douyinLandscapeHidesInfo by mutableStateOf(modePreferences.getBoolean(PREF_DOUYIN_LANDSCAPE_HIDES_INFO, true))
        private set

    fun updateDouyinLandscapeHidesInfo(on: Boolean) {
        douyinLandscapeHidesInfo = on
        modePreferences.edit().putBoolean(PREF_DOUYIN_LANDSCAPE_HIDES_INFO, on).apply()
    }

    /** 红果隐藏进度条 (#1500): the phone player shows a drama's progress only while it is paused. Off by default. */
    var hongguoProgressHidden by mutableStateOf(modePreferences.getBoolean(PREF_HONGGUO_PROGRESS_HIDDEN, false))
        private set

    fun updateHongguoProgressHidden(on: Boolean) {
        hongguoProgressHidden = on
        modePreferences.edit().putBoolean(PREF_HONGGUO_PROGRESS_HIDDEN, on).apply()
    }

    /** 暂停时显示居中播放图标 (#1960): off, a paused short video or drama is the picture alone, for a screenshot. On by default. */
    var pauseIconShown by mutableStateOf(modePreferences.getBoolean(PREF_PAUSE_ICON_SHOWN, true))
        private set

    fun updatePauseIconShown(on: Boolean) {
        pauseIconShown = on
        modePreferences.edit().putBoolean(PREF_PAUSE_ICON_SHOWN, on).apply()
    }

    /** 红果短剧自动连播下一集 (#2027): on a phone or tablet 红果 goes by this, not by 自动连播. On by default. */
    var hongguoAutoplayNext by mutableStateOf(modePreferences.getBoolean(PREF_HONGGUO_AUTOPLAY_NEXT, true))
        private set

    /** Whether what ends in [source] goes on to the next. A TV has the one switch for all. */
    fun autoplaysNext(source: Mode): Boolean = if (touchRouting && source == Mode.HONGGUO) hongguoAutoplayNext else settings.autoplayNext

    fun updateAutoplaysNext(source: Mode, on: Boolean) {
        if (touchRouting && source == Mode.HONGGUO) updateHongguoAutoplayNext(on) else updateSettings { it.copy(autoplayNext = on) }
    }

    fun updateHongguoAutoplayNext(on: Boolean) {
        hongguoAutoplayNext = on
        modePreferences.edit().putBoolean(PREF_HONGGUO_AUTOPLAY_NEXT, on).apply()
        playback.stopLooping()
    }

    /** 推荐画幅 (#1101): Douyin 推荐 keeps every video, the portrait ones or the landscape ones. Kept across launches. */
    internal var douyinRecommendOrient by mutableStateOf(DouyinRecommendOrient.of(modePreferences.getString(PREF_DOUYIN_RECOMMEND_ORIENT, null)))
        private set

    internal fun updateDouyinRecommendOrient(orient: DouyinRecommendOrient) {
        val portraitChanged = (orient == DouyinRecommendOrient.PORTRAIT) != (douyinRecommendOrient == DouyinRecommendOrient.PORTRAIT)
        douyinRecommendOrient = orient
        modePreferences.edit().putString(PREF_DOUYIN_RECOMMEND_ORIENT, orient.key).apply()
        val key = feedKey(Mode.DOUYIN, "recommend")
        if (portraitChanged) feeds[key]?.let {
            embeddedIndex.remove(key)
            loadFeed(Mode.DOUYIN, "recommend", it.filter)
        }
        refilterDouyinRecommend()
    }

    /** 仅竖屏 has the core read 推荐 from a source of mostly portrait videos (internal/core dyPortraitFeed, #1583). */
    private fun withRecommendOrient(filter: Map<String, String>): Map<String, String> =
        if (douyinRecommendOrient == DouyinRecommendOrient.PORTRAIT) filter + ("orient" to douyinRecommendOrient.key) else filter - "orient"

    /**
     * What feed [key] shows of [cards]: Douyin 推荐 and App 推荐 without its live rooms while 推荐过滤直播 is on (#989),
     * without the videos of the shape 推荐画幅 leaves out (#1101), those of 已屏蔽作者, and ads while 跳过广告带货 is on
     * (#1373). 精选 leaves out ads, when asked to. 屏蔽关键词 go for all three (#1479).
     */
    internal fun shownCards(key: String?, cards: List<MediaCard>): List<MediaCard> {
        val s = settings
        if (key == feedKey(Mode.DOUYIN, "picks")) {
            return cards.filterNot { s.douyinFilter.hasKeyword(it) || s.douyinFilter.adsInPicks && s.skipsAd(it) }
        }
        if (DOUYIN_RECOMMEND_CHANNELS.none { key == feedKey(Mode.DOUYIN, it) }) return cards
        val orient = douyinRecommendOrient
        return cards.filterNot {
            (douyinRecommendHidesLive && it.isLive) || orient.rejects(it) || s.douyinFilter.rejects(it) || s.skipsAd(it)
        }
    }

    /** Cards in a row the filters of feed key left out, toward [DOUYIN_FILTERED_RUN_CAP]. */
    private val filteredRun = HashMap<String, Int>()

    /**
     * After [page] of 推荐 lands: a page the filters leave empty brings nothing to show or swipe to, so the
     * next one is fetched (#989, #1101), until [DOUYIN_FILTERED_RUN_CAP] cards in a row were left out.
     */
    private fun fetchPastFilteredPage(key: String, page: List<MediaCard>) {
        if (page.isEmpty()) {
            // The core read several pages on and its filters emptied each (#1479): say so, or 推荐 only seems stuck.
            if (feeds[key]?.load?.valueOrNull?.hasMore == true) {
                val advice = if (key.startsWith("${Mode.DOUYIN.id}/")) "减少屏蔽关键词" else "放宽筛选条件"
                showToast("接连几页都被过滤，已暂停自动加载，可${advice}后再试")
            }
            return
        }
        if (shownCards(key, page).isNotEmpty()) {
            filteredRun.remove(key)
            return
        }
        val run = (filteredRun[key] ?: 0) + page.size
        filteredRun[key] = run
        if (run >= DOUYIN_FILTERED_RUN_CAP) return showToast("连续 $run 条都被过滤，已暂停自动加载")
        val (m, ch) = key.split('/', limit = 2)
        Mode.fromId(m)?.let { loadMore(it, ch) }
    }

    /** True when [channelId] of the current mode is Douyin 推荐 or App 推荐 shown as a grid (#936). */
    internal fun showsDouyinRecommendGrid(channelId: String?): Boolean =
        douyinRecommendGrid && mode == Mode.DOUYIN && channelId in DOUYIN_SWIPE_CHANNELS

    var themeMode by mutableStateOf(loadThemeMode(modePreferences, isTv))
        private set

    fun chooseThemeMode(mode: AppThemeMode) {
        themeMode = saveThemeMode(modePreferences, mode)
    }

    fun cycleThemeMode() {
        chooseThemeMode(AppThemeMode.next(themeMode))
    }

    var touchOrientation by mutableStateOf(loadTouchOrientation(modePreferences))
        private set

    fun chooseTouchOrientation(orientation: TouchScreenOrientation) {
        modePreferences.edit().putString(PREF_TOUCH_ORIENTATION, orientation.id).apply()
        touchOrientation = orientation
    }

    fun cycleTouchOrientation() = chooseTouchOrientation(TouchScreenOrientation.next(touchOrientation))

    /** The most lines a video starts in on mobile data, 0 for no cap (#875); this phone's own choice. */
    var mobileDataMaxHeight by mutableStateOf(modePreferences.getInt(PREF_MOBILE_DATA_MAX_HEIGHT, 0))
        private set

    fun chooseMobileDataMaxHeight(height: Int) {
        modePreferences.edit().putInt(PREF_MOBILE_DATA_MAX_HEIGHT, height).apply()
        mobileDataMaxHeight = height
    }

    var tvPlayerClockMode by mutableStateOf(loadTvPlayerClockMode(modePreferences))
        private set

    fun chooseTvPlayerClockMode(mode: TvPlayerClockMode) {
        modePreferences.edit().putString(PREF_TV_PLAYER_CLOCK, mode.id).apply()
        tvPlayerClockMode = mode
    }

    fun cycleTvPlayerClockMode() = chooseTvPlayerClockMode(TvPlayerClockMode.next(tvPlayerClockMode))

    /** 画面比例 of the TV long-video player (#1609); short videos have their own in the settings. */
    var tvLongVideoScale by mutableStateOf(
        modePreferences.getString(PREF_TV_LONG_VIDEO_SCALE, null).let { id -> VideoScaleMode.entries.firstOrNull { it.id == id } } ?: VideoScaleMode.DEFAULT,
    )
        private set

    fun chooseTvLongVideoScale(mode: VideoScaleMode) {
        modePreferences.edit().putString(PREF_TV_LONG_VIDEO_SCALE, mode.id).apply()
        tvLongVideoScale = mode
    }

    /** 画面缩放 picked for the plugins that ask for one of their own (#1449), by plugin; the rest share the setting. */
    private val pluginVideoScales = mutableStateMapOf<Mode, VideoScaleMode>()

    fun shortVideoScale(source: Mode): VideoScaleMode {
        val asked = modeInfo(source).player.scale ?: return settings.shortVideoScale
        return pluginVideoScales[source]
            ?: modePreferences.getString("$PREF_PLUGIN_VIDEO_SCALE${source.id}", null)?.let { id -> VideoScaleMode.entries.firstOrNull { it.id == id } }
            ?: asked
    }

    /** The scale of what the swipe feed shows now. */
    internal val playingVideoScale: VideoScaleMode
        get() = shortVideoScale(playback.session?.source ?: playbackQueue?.current?.source ?: mode)

    fun chooseShortVideoScale(source: Mode, scale: VideoScaleMode) {
        if (modeInfo(source).player.scale == null) return updateSettings { it.copy(shortVideoScale = scale) }
        modePreferences.edit().putString("$PREF_PLUGIN_VIDEO_SCALE${source.id}", scale.id).apply()
        pluginVideoScales[source] = scale
    }

    /** The TV short feed's bottom progress line stays off while playing, as 清屏 leaves it (#1157). */
    var tvShortProgressHidden by mutableStateOf(modePreferences.getBoolean(PREF_TV_SHORT_PROGRESS_HIDDEN, false))
        private set

    fun toggleTvShortProgressHidden() {
        tvShortProgressHidden = !tvShortProgressHidden
        modePreferences.edit().putBoolean(PREF_TV_SHORT_PROGRESS_HIDDEN, tvShortProgressHidden).apply()
    }

    /** The TV short feed's info panel leaves out the author and title, its counts and key hints staying (#1673). */
    var tvShortCaptionHidden by mutableStateOf(modePreferences.getBoolean(PREF_TV_SHORT_CAPTION_HIDDEN, false))
        private set

    fun toggleTvShortCaptionHidden() {
        tvShortCaptionHidden = !tvShortCaptionHidden
        modePreferences.edit().putBoolean(PREF_TV_SHORT_CAPTION_HIDDEN, tvShortCaptionHidden).apply()
    }

    /** Configurable D-pad Up/Down behavior during TV VOD/plugin playback (#1316). */
    var tvUpDownKeyBehavior by mutableStateOf(loadTvUpDownKeyBehavior(modePreferences))
        private set

    fun chooseTvUpDownKeyBehavior(behavior: TvUpDownKeyBehavior) {
        tvUpDownKeyBehavior = saveTvUpDownKeyBehavior(modePreferences, behavior)
    }

    fun cycleTvUpDownKeyBehavior() = chooseTvUpDownKeyBehavior(TvUpDownKeyBehavior.next(tvUpDownKeyBehavior))

    /** How far one press of ←/→ seeks in the TV players (#736, #1796). */
    var tvSeekStepSec by mutableIntStateOf(modePreferences.getInt(PREF_TV_SEEK_STEP_SEC, RemoteMachine.SEEK_STEPS_SEC.first()))
        private set

    fun chooseTvSeekStep(seconds: Int) {
        tvSeekStepSec = seconds
        modePreferences.edit().putInt(PREF_TV_SEEK_STEP_SEC, seconds).apply()
    }

    var interfaceMode by mutableStateOf(InterfaceMode.fromId(modePreferences.getString(PREF_INTERFACE_MODE, null)))
        private set

    /** What the device and its last input say; [showsTv] is what shows once 界面模式 has its say (#898). */
    internal var detectedTv by mutableStateOf(isTv)
    internal val showsTv: Boolean get() = interfaceMode.isTv(detectedTv)

    fun chooseInterfaceMode(mode: InterfaceMode) {
        // One press of the TV settings' 界面模式 goes from 自动适配 to 触屏模式: say where the remote turns it back (#1029).
        if (mode == InterfaceMode.TOUCH && interfaceMode != mode && detectIsTvDevice(getApplication<Application>())) {
            showToast("已切换为触屏模式，可在「设置 › 界面模式」用遥控器选回 TV 遥控模式")
        }
        modePreferences.edit().putString(PREF_INTERFACE_MODE, mode.id).apply()
        interfaceMode = mode
    }

    fun cycleInterfaceMode() = chooseInterfaceMode(InterfaceMode.next(interfaceMode))

    var modes by mutableStateOf(Mode.entries.map { ModeInfo(it) })
        private set
    var mode by mutableStateOf(Mode.TVBOX)
        private set
    private var groupMemory by mutableStateOf(
        ModeGroupMemory.decode(modePreferences.all["groupModes"] as? String),
    )
    /** The mode's tabs as the core lists them. */
    private var coreChannels by mutableStateOf<Load<List<ChannelTab>>>(Load.Loading)
    internal val tabLayouts = TabLayouts(modePreferences)
    internal val modeOrder = ModeOrder(modePreferences)
    internal val hongguoReservations = HongguoReservations(this, modePreferences, viewModelScope)

    /** The top bar's tabs, arranged as the user left them (#1494). */
    val channels: Load<List<ChannelTab>>
        get() = when (val loaded = coreChannels) {
            is Load.Ready -> Load.Ready(tabLayouts.of(mode).shown(loaded.value))
            else -> loaded
        }

    /** [channels] in the core's order, by which the mode's first page is told apart whatever the user put first. */
    internal val channelsInCoreOrder: List<ChannelTab>
        get() {
            val shown = channels.valueOrNull.orEmpty()
            return coreChannels.valueOrNull.orEmpty().filter { it in shown }
        }

    /** What the phone's top strip shows: [channels], and 抖音's 私信 where the user put it, even before they load. */
    internal val stripTabs: List<ChannelTab>
        get() = tabLayouts.of(mode).sorted(stripTabs(mode, channelsInCoreOrder)).filter { it != INBOX_TAB || tabShown(mode, it) }

    /** The mode's tab of [kind], one hidden from the top bar too: other pages still lead to it. */
    internal fun channelOf(kind: ChannelKind): ChannelTab? = coreChannels.valueOrNull?.firstOrNull { it.kind == kind }
    var channelId by mutableStateOf<String?>(null)
        private set
    var page by mutableStateOf(Page.FEED)
        private set
    val feeds = mutableStateMapOf<String, FeedState>()
    /** Feeds kept from before their mode was switched to again with [TvSettings.refreshOnEnter] on (#1154). */
    private val staleOnEntry = HashSet<String>()
    var hero by mutableStateOf<MediaCard?>(null)
        private set
    private var heroJob: Job? = null
    /**
     * Key of the card to refocus when it is composed again ([FOCUS_FIRST]: the first card of the
     * page, for a page that is still loading). Cleared by the card that takes focus or by any key.
     */
    var restoreFocusKey by mutableStateOf<String?>(null)
    var detail by mutableStateOf<DetailUi?>(null)
        private set
    private var postJob: Job? = null
    var dynamicPost by mutableStateOf<DynamicPostUi?>(null)
        private set
    var creator by mutableStateOf<CreatorUi?>(null)
        private set

    // --- playback ---
    var settings by mutableStateOf(TvSettings())
        private set
    val playback = PlaybackController(
        app,
        viewModelScope,
        { client },
        { settings },
        ::onPlaybackEnded,
        ::onLivePlayerError,
        ::onLivePlayerStall,
        onSkip = ::skipFromNotification,
        onVodDecodeFailure = ::onVodDecodeFailure,
        onVodStreamError = ::onVodStreamError,
        onUndecodable = ::skipUndecodable,
        youtubeSponsorBlock = { youtubeSponsorBlock },
        embeddedSubtitlePick = { modePreferences.getString(PREF_EMBEDDED_SUBTITLE, null).orEmpty() },
        isTv = isTv,
        showsTv = { showsTv },
    )
    private val sleepPrefs = app.getSharedPreferences("sleep", Context.MODE_PRIVATE)
    internal var sleepSettings by mutableStateOf(SleepSettings.load(sleepPrefs))
        private set
    private val timerScope = sleepScope ?: viewModelScope
    private var dailyJob: Job? = null
    private var started = false
    val sleepTimer = SleepTimerController(
        timerScope, sleepClockMs, ::onSleepTimerExpired,
        autoExit = { sleepSettings.autoExit }, onExit = ::exitForSleep,
    )
    internal val cast = CastStore({ client }, viewModelScope, ::showToast)
    internal val readerPrefs = app.getSharedPreferences("reader", Context.MODE_PRIVATE)
    var readerAudioToneId by mutableLongStateOf(loadReaderAudioToneId(readerPrefs))
        internal set
    var readerAudioSpeed by mutableFloatStateOf(loadReaderAudioSpeed(readerPrefs))
        internal set
    var readerAudioStreamTts by mutableStateOf(loadReaderAudioStreamTts(readerPrefs))
        internal set
    /** Set from a chapter's last word until the next one is read out, or is not. */
    internal var continueReaderAudioAfterLoad by mutableStateOf(false)
    val readerAudio: ReaderAudioController = ReaderAudioController(
        context = app,
        scope = viewModelScope,
        client = { client },
        showsTv = { showsTv },
        onChapterFinished = ::onReaderAudioChapterFinished,
        onNotice = { msg -> if (msg.isNotBlank()) showToast(msg) },
        onError = { msg -> if (msg.isNotBlank()) showToast(msg, ToastLevel.ERROR) },
    ).also {
        it.initPreferences(readerAudioToneId, readerAudioSpeed)
    }
    var playbackQueue by mutableStateOf<PlaybackQueue?>(null)
        private set

    /**
     * The phone's audio lane, beside [playback]: a Ximalaya album that a video pushed out of the
     * player, or a short feed listened to (听抖音). Whenever a video plays the lane pauses, and
     * whenever the lane plays the video pauses. TV never uses it.
     */
    internal val audio = PhoneAudioManager(
        app,
        viewModelScope,
        { client },
        ::resolveForAudio,
        autoplayNext = { settings.autoplayNext },
        stopAtTrackEnd = { sleepTimer.state.isExpired || sleepTimer.onMediaEnded() },
        onStartedPlaying = {
            stopReaderAudio()
            if (playback.player?.playWhenReady == true) playback.playWhenReady(false)
        },
    )

    /** What the dock orb and the tablet mini bar show: the album on the audio lane, else Ximalaya on [playback]. */
    internal val backgroundAudio: BackgroundAudio
        get() = if (audio.queue?.kind == AudioLaneKind.ALBUM) laneAudio else playerAudio

    private val laneAudio = object : BackgroundAudio {
        override val session get() = audio.nowPlaying
        override val isPlaying get() = audio.isPlaying
        override fun toggle() = audio.toggle()
        override fun positionMs() = audio.positionMs()
        override fun durationMs() = audio.durationMs()
    }

    private val playerAudio = object : BackgroundAudio {
        override val session get() = playback.session
        override val isPlaying get() = playback.isPlaying
        override fun toggle() = playback.togglePlayPause()
        override fun positionMs() = playback.positionMs()
        override fun durationMs() = playback.durationMs()
    }

    /** The player [AudioPlaybackService]'s MediaSession follows on a phone: the lane, else Ximalaya on [playback]. */
    private val mediaSessionPlayer: () -> Player? = provider@{
        if (!touchRouting || readerAudioOn) return@provider null
        audio.sessionPlayer ?: ximalayaSessionPlayer()
    }
    private var ximalayaWrapper: Pair<Player, Player>? = null

    private fun ximalayaSessionPlayer(): Player? {
        val p = playback.player ?: return null
        if (playback.session?.source != Mode.XIMALAYA) return null
        ximalayaWrapper?.let { (inner, wrapper) -> if (inner === p) return wrapper }
        fun canStep(delta: Int): Boolean {
            val s = playback.session ?: return false
            val at = s.episodes.indexOfFirst { it.index == s.currentEpisodeIndex }
            return at >= 0 && s.episodes.getOrNull(at + delta) != null
        }
        val wrapper = StepSessionPlayer(p, ::canStep, ::episodeStep) {
            val s = playback.session
            val r = playback.request
            if (s == null || r == null) MediaMetadata.EMPTY
            else AudioTrack(r, s.subtitle, s.author, s.title, sessionCoverUrl(s)).metadata(s)
        }
        ximalayaWrapper = p to wrapper
        return wrapper
    }

    /** The Ximalaya card whose session [playback] last opened, for handing the album to the lane. */
    private var audioOrigin: MediaCard? = null

    /** 听书 is on, the moment between two chapters included. */
    private val readerAudioOn: Boolean get() = readerAudio.active || continueReaderAudioAfterLoad

    private data class ReaderAudioNow(val book: String, val chapter: String, val playing: Boolean, val paused: Boolean)

    private val readerAudioBridge = object : AudioPlaybackService.ControlBridge {
        override fun togglePlayPause() = readerAudio.togglePlayPause()
        override fun stopFromNotification() = stopReaderAudio()
    }

    /** The player's own wake lock ends with a chapter's sound; this one lasts until the next chapter's starts. */
    private val readerAudioWakeLock = (app.getSystemService(Context.POWER_SERVICE) as PowerManager)
        .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "MyDouyin:readerAudio").apply { setReferenceCounted(false) }
    private var readerAudioServiceOn = false

    /** A headset's play and pause: 听书 while it is on, else the video on [playback]. The audio lane has its own. */
    internal val mediaKeys = MediaKeySession(
        app,
        onPlay = {
            when {
                readerAudioOn -> readerAudio.resume()
                playback.error != null -> playback.togglePlayPause() // starts a failed stream again
                else -> playback.playWhenReady(true)
            }
        },
        onPause = { if (readerAudioOn) readerAudio.pause() else playback.playWhenReady(false) },
    )

    /** A TV's remote sends its keys to the activity, so only a phone has the session. */
    private fun syncMediaKeys() = when {
        !touchRouting -> mediaKeys.update(null)
        readerAudioOn -> mediaKeys.update(!readerAudio.paused, reader?.book?.title.orEmpty())
        else -> mediaKeys.update(playback.controllablePlaying, playback.session?.title.orEmpty())
    }

    init {
        playback.onTransportChanged = ::syncMediaKeys
        viewModelScope.launch {
            snapshotFlow { playback.isPlaying }.collect { if (it && audio.isPlaying) audio.pause() }
        }
        AudioPlaybackService.sessionPlayer = mediaSessionPlayer
        viewModelScope.launch {
            snapshotFlow { if (readerAudioOn) ReaderAudioNow(reader?.book?.title.orEmpty(), reader?.chapter?.valueOrNull?.title.orEmpty(), readerAudio.playing, readerAudio.paused) else null }
                .distinctUntilChanged().collect(::syncReaderAudioService)
        }
    }

    /**
     * 听书 runs in the foreground service. Without it the system freezes the app off screen as soon as a chapter falls
     * silent, and the request for the next one times out on the app's own core (#1839).
     */
    private fun syncReaderAudioService(now: ReaderAudioNow?) {
        if (now != null && !now.playing && !now.paused) readerAudioWakeLock.acquire(READER_AUDIO_GAP_MS) else readerAudioWakeLock.release()
        if (now != null) {
            AudioPlaybackService.attach(readerAudioBridge)
            AudioPlaybackService.startOrUpdate(getApplication(), now.book.ifBlank { "番茄小说" }, now.chapter.ifBlank { "正在听书" }, isPlaying = !now.paused)
            readerAudioServiceOn = true
        } else if (readerAudioServiceOn) {
            readerAudioServiceOn = false
            AudioPlaybackService.detach(readerAudioBridge)
            if (!audio.isPlaying) AudioPlaybackService.stop(getApplication())
        }
        syncMediaKeys()
    }
    var liveList by mutableStateOf<LiveList?>(null)
        private set
    private val livePreferredQualityBySource = HashMap<Mode, String>()
    /** A title's step down after a quality failed to decode (#763): what it plays at, and what was asked before. */
    private class StepDown(val asked: String, val plays: String)
    /** By [stepDownKey], for this run: other titles start at the quality asked for (#1546). */
    private val stepDowns = HashMap<String, StepDown>()
    private var liveRecoveryRoomKey = ""
    private var liveAutoDowngradeCount = 0
    private var liveReopenedAtMs: Long? = null
    internal var resolveJob: Job? = null
    private val douyinRecommendations = (DOUYIN_RECOMMEND_CHANNELS + "picks").associateBy { feedKey(Mode.DOUYIN, it) }
    private val pendingDislikes = mutableSetOf<String>()
    private val prefetched = LinkedHashMap<String, PlaySession>()
    private val prefetchInFlight = mutableMapOf<String, Deferred<PlaySession>>()
    var comments by mutableStateOf<CommentsState?>(null)
        private set
    private var commentsJob: Job? = null
    var replyThreads by mutableStateOf(ReplyThreads())
        private set
    var videoDownload by mutableStateOf<VideoDownload?>(null)
        private set
    private var videoDownloadJob: Job? = null
    var shortDrawerTab by mutableStateOf(ShortDrawerTab.EPISODES)
        private set
    var relatedWorks by mutableStateOf<Load<List<MediaCard>>?>(null)
        private set
    private var relatedWorksForId: String? = null
    private var relatedWorksJob: Job? = null

    // --- other panes ---
    var search by mutableStateOf(SearchUi())
        private set
    private var searchReturnPage: Page? = null
    private var searchReturnFocusKey: String? = null
    internal var diagnosticsOpen by mutableStateOf(false)
        private set

    fun openDiagnostics() {
        diagnosticsOpen = true
        refreshRemoteUrl()
    }
    fun closeDiagnostics() { diagnosticsOpen = false }

    fun publishDiagnosticsSnapshot(snapshot: DiagnosticsSnapshot) {
        val c = client ?: return
        viewModelScope.launch { runCatching { c.uploadDiagnosticsSnapshot(snapshot) } }
    }

    internal var settingsCategory by mutableStateOf(SettingsCategory.GENERAL)
    internal var pendingSettingsCategoryFocus by mutableStateOf<SettingsCategory?>(null)
    /** The page the touch settings open on next. */
    internal var pendingSettingsSubpage by mutableStateOf<SettingsSubpage?>(null)
    internal var focusedTarget by mutableStateOf<FocusedTarget>(FocusedTarget.Rail())
        private set
    var history by mutableStateOf<Load<List<MediaCard>>>(Load.Loading)
        private set

    /** Every platform with a record, those older than [history]'s cut included (#1117). */
    var historyModes by mutableStateOf<List<Mode>>(emptyList())
        private set

    /** The platforms whose own history the last read of [history] is without (#1515). */
    var historyFailed by mutableStateOf<List<HistoryFailure>>(emptyList())
        private set

    /** Whether a pull on 片库's list is still re-reading [history], which stays up meanwhile (#1515). */
    var historyPulled by mutableStateOf(false)
        private set

    /** 片库 › 观看记录's platform filter (#1117); null is 全部. */
    var historyFilter by mutableStateOf<Mode?>(null)
        private set

    /** [historyFilter]'s records as the core answers for that platform alone, older ones past [history]'s cut included. */
    var filteredHistory by mutableStateOf<Load<List<MediaCard>>>(Load.Loading)
        private set
    var auth by mutableStateOf(AuthStatus())
        private set
    var login by mutableStateOf<LoginUi?>(null)
        private set
    private var loginJob: Job? = null
    internal var webLogin by mutableStateOf<WebLoginUi?>(null)
        private set
    var companion by mutableStateOf(CompanionStatus())
        private set
    var peers by mutableStateOf<Load<List<CompanionPeer>>?>(null)
        private set
    var pairing by mutableStateOf<PairUi?>(null)
        private set
    var companionManualOpen by mutableStateOf(false)
        private set
    var sources by mutableStateOf<Load<TvboxSources>>(Load.Loading)
        internal set
    var disk by mutableStateOf<DiskUi?>(null)
        internal set
    var liveGroups by mutableStateOf<Load<List<LiveGroup>>>(Load.Loading)
        internal set
    var toast by mutableStateOf<ToastUi?>(null)
        private set

    /** Names the quality or route being opened, up until it plays or fails, as the one before plays on meanwhile (#1516). */
    var streamSwitch by mutableStateOf<ToastUi?>(null)
        private set
    /** The netdisk code a MyTV site waits to be scanned, null when none does (#1411). */
    var tvboxQr by mutableStateOf<CoreEvent.TvboxQr?>(null)
        private set
    internal var cloudSyncClockMs: () -> Long = { SystemClock.elapsedRealtime() }
    private var lastHongguoCloudSyncMs: Long = Long.MIN_VALUE
    private var hongguoCloudSyncJob: Job? = null
    private var hongguoGeneration = 0
    private var hongguoUpdatePlayJob: Job? = null
    private var hongguoUpdateCheckJob: Job? = null
    private var lastHongguoUpdateCheckMs = Long.MIN_VALUE
    private var forceHongguoAutoplay = false

    init {
        viewModelScope.launch { ApkInstall.events.collect(::onInstallEvent) }
        val app = getApplication<Application>()
        val phase = CoreRuntime.takeCrash(app)
        if (phase == null) {
            startCore()
        } else {
            // Starting again would likely crash again: show why, and start on 重试 or the next launch.
            fun report(nativeLines: List<String>?) = CoreUi.Crashed(
                CoreRuntime.crashReport(CoreRuntime.dataDir(app), phase, CoreRuntime.deviceLine(app), CoreRuntime.lastExit(app), nativeLines),
            )
            core = report(nativeLines = null)
            viewModelScope.launch {
                val native = NativeCrash.readCrashBuffer()
                if (core is CoreUi.Crashed) core = report(native)
            }
        }
    }

    fun startCore() {
        core = CoreUi.Starting
        viewModelScope.launch {
            val app = getApplication<Application>()
            when (val r = startRuntime(app, NativeReverseBridge.currentProxy(app))) {
                is CoreStart.LibraryMissing -> core = CoreUi.Missing(r.reason)
                is CoreStart.Failed -> core = CoreUi.Failed(r.message)
                is CoreStart.Ready -> {
                    val c = CoreClient(r.endpoint)
                    c.playMaxHeight = { mobileDataCap(mobileDataMaxHeight, onMobileData(app)) }
                    c.showsPhotos = { touchRouting }
                    client = c
                    imageLoader = CoverImages.loader(app, c)
                    remoteWebUrl = r.endpoint.remoteWebUrl
                    bridge = NativeReverseBridge(app, c, viewModelScope).also {
                        it.signingInToDouyin = {
                            login?.mode == Mode.DOUYIN ||
                                webLogin?.let { w -> w.mode == Mode.DOUYIN && w.searchQuery == null && !w.importing } == true
                        }
                        it.start()
                    }
                    val modesJob = launch { loadModes() }
                    settings = runCatching { c.settings() }.getOrDefault(TvSettings())
                    bridge?.setLocalT3(settings.tvboxLocalT3)
                    modesJob.join()
                    selectMode(startupMode(settings.defaultMode, modes, hiddenModes))
                    core = CoreUi.Ready
                    linkToOpen?.let(::openDeepLink)
                    refreshBookmarks()
                    launch { c.events(onConnected = { viewModelScope.launch { refreshCompanion() } }).collect(::onEvent) }
                    refreshHistory()
                    downloads.refresh() // 继续观看 plays what is downloaded from disk
                    syncHongguoCloud(force = true)
                    launch { refreshCompanion() }
                    refreshRemoteUrl()
                    while (true) {
                        delay(RESERVATION_CHECK_EVERY_MS)
                        hongguoReservations.checkWaiting()
                    }
                }
            }
        }
    }

    fun coverUrl(card: MediaCard): String {
        val c = client ?: return card.cover
        return if (card.cover.isBlank()) "" else c.imageUrl(card.cover, card.source)
    }

    fun imageUrl(raw: String, source: Mode = mode): String {
        val c = client ?: return raw
        return if (raw.isBlank()) "" else c.imageUrl(raw, source)
    }

    fun sessionCoverUrl(session: PlaySession?): String {
        val raw = session?.cover?.takeIf { it.isNotBlank() }
            ?: playOrigin?.takeIf { session == null || (it.source == session.source && it.id == session.id) }?.cover.orEmpty()
                .ifBlank {
                    val detCard = detail?.load?.valueOrNull?.card ?: detail?.card
                    detCard?.takeIf { session == null || (it.source == session.source && it.id == session.id) }?.cover.orEmpty()
                }
        if (raw.isBlank()) return ""
        val src = session?.source ?: playOrigin?.source ?: mode
        return client?.imageUrl(raw, src) ?: raw
    }

    // ---------------------------------------------------------------- remote control

    var playerInputTick by mutableIntStateOf(0)
        private set

    fun showPlayerChrome() {
        playerInputTick++
    }

    /** Feeds one key into the state machine; false hands it to Compose focus. */
    /** True from an OK that answered 空降助手 until its release, which the player must not see. */
    private var sponsorOkHeld = false

    /**
     * 空降助手's 撤销 and 跳过 on a remote (#758, #1716): OK while a skip's notice or offer shows takes it
     * instead of pausing. True when [input] was that press, or its repeats and release.
     */
    private fun sponsorKey(input: KeyInput): Boolean {
        if (input.key != RemoteKey.OK) return false
        if (sponsorOkHeld) {
            if (input.phase == KeyPhase.UP) sponsorOkHeld = false
            return true
        }
        val r = remote as? RemoteState.LongPlayer ?: return false
        if (r.phase != LongPhase.Playing || input.phase != KeyPhase.DOWN || input.repeat > 0) return false
        when {
            playback.sponsorSkip != null -> playback.undoSponsorSkip()
            playback.sponsorOffer != null -> playback.takeSponsorOffer()
            else -> return false
        }
        sponsorOkHeld = true
        return true
    }

    fun onKey(input: KeyInput): Boolean {
        if (restoreFocusKey == FOCUS_FIRST) restoreFocusKey = null
        if (sleepTimer.state.isExpired) {
            if (input.key == RemoteKey.BACK && input.phase == KeyPhase.DOWN) {
                dismissSleepExpired()
                return true
            }
            return false
        }
        if (diagnosticsOpen) {
            if (input.key == RemoteKey.BACK && input.phase == KeyPhase.DOWN) {
                closeDiagnostics()
                return true
            }
            return false
        }
        if (webLogin != null) {
            if (input.key == RemoteKey.BACK && input.phase == KeyPhase.DOWN) {
                closeWebLogin()
                return true
            }
            return false
        }
        if (sponsorKey(input)) return true
        val activeDynamic = dynamicPost
        if ((remote as? RemoteState.Modal)?.kind == ModalKind.DYNAMIC_POST && activeDynamic != null && activeDynamic.fullscreenImage) {
            if (input.phase == KeyPhase.DOWN) {
                val total = activeDynamic.body?.images?.size ?: parseDynamicPost(activeDynamic.card).allImages.size
                when (input.key) {
                    RemoteKey.BACK, RemoteKey.OK -> {
                        setDynamicPostFullscreen(false)
                        return true
                    }
                    RemoteKey.LEFT, RemoteKey.PREVIOUS -> {
                        if (total > 1) stepDynamicPostImage(-1, total)
                        return true
                    }
                    RemoteKey.RIGHT, RemoteKey.NEXT -> {
                        if (total > 1) stepDynamicPostImage(+1, total)
                        return true
                    }
                    else -> Unit
                }
            }
            return false
        }
        if (input.key == RemoteKey.BACK && input.phase == KeyPhase.DOWN && pluginSettings.open) {
            closePluginSettings()
            return true
        }
        if (input.key == RemoteKey.BACK && input.phase == KeyPhase.DOWN && comicSources.open) {
            val active = comicSources.activePrompt
            if (active != null) {
                respondComicPrompt(active.id, ComicPromptReply(cancelled = true))
            } else {
                closeComicSources()
            }
            return true
        }
        if (comicReader != null) {
            if (input.key == RemoteKey.BACK && input.phase == KeyPhase.DOWN) {
                val cr = comicReader
                when {
                    cr?.tocVisible == true -> setComicTocVisible(false)
                    cr?.hudVisible == true -> setComicHudVisible(false)
                    else -> closeComicReader()
                }
                return true
            }
            return false
        }
        if (input.key == RemoteKey.BACK && input.phase == KeyPhase.DOWN && (popPhoneRoute() || leaveMixFeed() || tvFolderBack())) return true
        if (input.key == RemoteKey.BACK && input.phase == KeyPhase.DOWN && remote == RemoteState.BrowseContent && backInsidePage()) return true
        val longLive = remote as? RemoteState.LongPlayer
        if (longLive != null && longLive.live && longLive.phase == LongPhase.Playing && playback.error != null && input.key == RemoteKey.OK) {
            if (input.phase == KeyPhase.DOWN && input.repeat == 0) reconnectLive()
            return true
        }
        if (remote is RemoteState.LongPlayer || remote is RemoteState.ShortFeed) showPlayerChrome()
        val upDown = if (remote is RemoteState.ShortFeed && touchRouting) TvUpDownKeyBehavior.SWITCH_EPISODE else tvUpDownKeyBehavior
        return apply(RemoteMachine.onKey(remote, input, upDown, tvSeekStepSec))
    }

    /** Back inside a pane with its own depth (disk folders, the pairing pad, the T9 letter picker, single-mode search, 批量删除) steps back there first. */
    private fun backInsidePage(): Boolean = when {
        page == Page.HISTORY && showingBookmarks -> { showBookmarks(false); true }
        page == Page.HISTORY && historyPicks != null -> { endHistoryPicks(); true }
        page == Page.COMPANION && pairing != null -> { cancelPairing(); true }
        page == Page.COMPANION && companionManualOpen -> { closeCompanionManual(); true }
        page == Page.SEARCH && search.picking != null -> { cancelPick(); true }
        page == Page.SEARCH && search.lockedMode != null -> exitModeSearch()
        page == Page.FEED && currentChannel()?.kind == ChannelKind.DISK && disk != null -> diskUp()
        else -> false
    }

    /** Number keys on remotes that have them: the pairing code, else the T9 keyboard. */
    fun onDigit(digit: String): Boolean = when {
        page == Page.COMPANION && pairing != null -> { pairDigit(digit); true }
        page == Page.SEARCH && remote == RemoteState.BrowseContent -> { pressKey(digit); true }
        else -> false
    }

    fun intent(intent: UiIntent) {
        if (intent == UiIntent.FocusedRail && focusedTarget !is FocusedTarget.Rail) {
            focusedTarget = FocusedTarget.Rail()
        }
        apply(RemoteMachine.onIntent(remote, intent))
    }

    /** The card a player or page was opened over: Back gives it the focus again, whatever was focused on the way (#1836). */
    private var browseFocusKey: String? = null

    private tailrec fun coversBrowse(state: RemoteState): Boolean = when (state) {
        is RemoteState.Modal -> coversBrowse(state.returnTo)
        is RemoteState.Browse, is RemoteState.ModePicker -> false
        else -> true
    }

    private fun apply(t: Transition): Boolean {
        val prev = remote
        remote = t.state
        if (!touchRouting) {
            if (coversBrowse(t.state) && !coversBrowse(prev)) {
                browseFocusKey = (focusedTarget as? FocusedTarget.Card)?.takeIf { it.fromPage == page }?.focusKey
            } else if (t.state == RemoteState.BrowseContent && coversBrowse(prev)) {
                browseFocusKey?.let { restoreFocusKey = it }
            }
        }
        if (prev is RemoteState.Modal && prev.kind == ModalKind.DYNAMIC_POST &&
            (t.state as? RemoteState.Modal)?.kind != ModalKind.DYNAMIC_POST
        ) {
            postJob?.cancel()
            dynamicPost = null
        }
        // Left up after its sheet, a 抖音 login kept every like and comment waiting for it (#1762).
        if (prev.holds(ModalKind.LOGIN) && !t.state.holds(ModalKind.LOGIN)) endLogin()
        if (prev.holds(ModalKind.HONGGUO_RESERVATION) && !t.state.holds(ModalKind.HONGGUO_RESERVATION)) hongguoReservations.dialog = null
        if (prev is RemoteState.Modal && prev.kind in CARD_MODALS &&
            t.state == RemoteState.BrowseContent && restoreFocusKey == null
        ) {
            val card = focusedTarget as? FocusedTarget.Card
            if (card != null && card.fromPage == page) {
                restoreFocusKey = card.focusKey
            }
        }
        t.effects.forEach(::run)
        return t.consumed
    }

    private fun run(effect: Effect) {
        when (effect) {
            Effect.FocusRail -> _focus.tryEmit(effect)
            Effect.FocusContent -> {
                if (restoreFocusKey == null) restoreFocusKey = FOCUS_FIRST
                _focus.tryEmit(effect)
            }
            Effect.RequestExit -> {
                val now = SystemClock.uptimeMillis()
                if (now - lastBackAt < 2_000) _exit.trySend(ExitReason.BACK) else showToast("再按一次返回键退出")
                lastBackAt = now
            }
            Effect.ClosePlayer -> {
                audioPlayerMinimized = false
                // Leaving the feed ends 听抖音 with it (iOS releases the feed's sessions on dismiss).
                if (audio.queue?.kind == AudioLaneKind.FEED) audio.stop()
                resolveJob?.cancel()
                relatedWorksJob?.cancel()
                val closing = playback.session
                closing?.let(::syncDetailWatched)
                closing?.let(::syncFeedEpisode)
                // An author's page opened from the swipe player covers it, and back plays it on (#1975).
                val covered = (phoneNav.below as? PhoneRoute.ShortFeed)?.request
                val parks = remote == RemoteState.CreatorSheet && covered != null && covered == playback.request
                if (!(parks && holdsVideoInBackground && playback.park())) playback.close()
                forceHongguoAutoplay = false
                hongguoUpdatePlayJob?.cancel()
                // 继续观看 shows what was just watched once its last report has landed (#979).
                if (closing?.source?.id == "radio") viewModelScope.launch {
                    playback.lastReport?.join()
                    invalidateRadioLibrary()
                }
                if (closing != null && !closing.isLive) viewModelScope.launch {
                    playback.lastReport?.join()
                    if (closing.source == Mode.HONGGUO) {
                        refreshHongguoHistory()
                        detail?.card?.takeIf { it.source == Mode.HONGGUO && it.id == closing.id }?.let(::fetchDetail)
                    } else {
                        refreshHistory()
                    }
                }
                // A room watched, or tried, may have gone off the air since the list was read (#1774).
                if (mode == Mode.DOUYIN && channelId == "follow_live") refreshFeed(mode, "follow_live")
                playbackQueue = null
                liveList = null
                livePreferredQualityBySource.clear()
                resetLiveRecoveryState()
                resetComments()
                relatedWorks = null
                relatedWorksForId = null
                shortDrawerTab = ShortDrawerTab.EPISODES
                playOrigin = null
                clearPrefetched()
            }
            Effect.TogglePlayPause -> playback.togglePlayPause()
            is Effect.SetPlaying -> playback.playWhenReady(effect.playing)
            is Effect.SeekBy -> playback.seekBy(effect.seconds)
            is Effect.Boost -> playback.boost(effect.on)
            is Effect.FeedStep -> shortStep(effect.delta)
            is Effect.VideoStep -> videoStep(effect.delta)
            is Effect.ChannelStep -> liveStep(effect.delta)
            is Effect.PageStep -> turnPage(effect.delta)
            Effect.CloseReader -> closeReader()
        }
    }

    // ---------------------------------------------------------------- events

    private fun onEvent(event: CoreEvent) {
        when (event) {
            is CoreEvent.RemoteSearch -> {
                leaveOverlays()
                val targetMode = Mode.fromId(event.mode)?.takeIf { it !in hiddenModes }
                if (targetMode != null && targetMode != mode) chooseMode(targetMode)
                searchReturnPage = null
                searchReturnFocusKey = null
                search = search.copy(lockedMode = null)
                setSearchText(event.query.trim())
                showPage(Page.SEARCH)
                submitSearch(event.query, allSources = event.mode == "all")
                _focus.tryEmit(Effect.FocusContent)
            }
            is CoreEvent.RemoteOpen -> {
                leaveOverlays()
                openCard(MediaCard(source = event.source, id = event.id, isLive = event.source == Mode.LIVE, extra = buildJsonObject { if (event.url.isNotEmpty()) put("url", event.url) }))
            }
            is CoreEvent.SourceAdded -> {
                showToast("手机已添加片源：${event.name.ifEmpty { event.kind }}")
                refreshSources()
                feeds.keys.filter { it.startsWith("${Mode.TVBOX.id}/") }.forEach(feeds::remove)
                if (mode == Mode.TVBOX) loadChannels(Mode.TVBOX)
            }
            is CoreEvent.ProxyUpdated -> showToast(if (event.proxyUrl.isEmpty()) "已关闭代理" else "代理已更新：${event.proxyUrl}")
            is CoreEvent.RemoteKeyPressed -> _injectKeys.tryEmit(event.key)
            is CoreEvent.Handoff -> {
                leaveOverlays()
                val label = if (event.card.source == Mode.LIVE) "正在播放直播：${event.card.title}" else "已从电脑接力：${event.card.title}"
                showToast(label)
                if (event.card.isLive || event.card.source == Mode.LIVE) {
                    val candidates = feeds.values.flatMap { it.load.valueOrNull?.items.orEmpty() }.filter { it.source == event.card.source }
                    liveList = liveListFor(event.card, candidates)
                }
                // `episode` here is the 0-based index (internal/companion Handoff); the card's is 1-based.
                val req = PlayRequest(event.card.source, event.card.id, episodeIndex = event.episode, extra = event.card.extra)
                playOrigin = event.card
                if (event.card.isLive || event.card.source == Mode.LIVE) play(req, live = true, startAtSec = event.positionSec)
                else playCardEpisode(event.card, req, event.positionSec)
            }
            is CoreEvent.CompanionChanged -> {
                companion = companion.copy(paired = event.paired, online = event.online, peerName = event.peerName)
                if (settings.tvboxLocalT3) {
                    invalidateMode(Mode.TVBOX)
                    if (mode == Mode.TVBOX && channelId == "sources") refreshSources()
                }
                if (page == Page.COMPANION) viewModelScope.launch { refreshCompanion() }
            }
            is CoreEvent.AuthUpdated -> {
                modes = modes.map { if (it.id == event.mode) it.copy(signedIn = event.signedIn, needsLogin = !event.signedIn && it.needsLogin) else it }
                if (event.signedIn) showToast("${event.mode.fallbackLabel} 已登录 ${event.account}")
                if (login?.mode == event.mode && event.signedIn) {
                    val reopen = addingAccount == event.mode
                    closeLogin()
                    if (reopen) openAccount(event.mode)
                }
                if (phoneRemoteLoginMode == event.mode && event.signedIn) closeModal()
                viewModelScope.launch { refreshAuth() }
                invalidateMode(event.mode)
            }
            is CoreEvent.WebDavSynced -> onWebDavSynced(event.view)
            is CoreEvent.PluginSettingsUpdated -> {
                if (pluginSettings.open && pluginSettings.mode == event.mode) {
                    reloadPluginSettings()
                }
                if (event.reload) {
                    onPluginSettingsReloaded(event.mode)
                } else {
                    viewModelScope.launch {
                        loadModes()
                        refreshAuth()
                    }
                }
            }
            is CoreEvent.Toast -> showToast(event.message, event.level)
            is CoreEvent.TvboxQr -> tvboxQr = event.takeIf { it.image.isNotEmpty() }
            is CoreEvent.DownloadUpdated -> downloads.onUpdated(event.download)
            is CoreEvent.Unknown -> Unit
        }
    }

    /** A phone action takes over the screen: drop players, details and modals first. */
    /** MyTV has no subscription yet (`need_source`): go to its source manager, or the phone remote. */
    fun openSources() {
        leaveOverlays()
        val tab = channelOf(ChannelKind.SOURCES)
        if (mode == Mode.TVBOX && tab != null) {
            selectChannel(tab)
            run(Effect.FocusContent)
        } else {
            openPhoneRemote()
        }
    }

    private fun leaveOverlays() {
        sleepTimer.dismissExpired()
        playback.dropParked()
        if (comicReader != null) closeComicReader()
        if (comicSources.open) closeComicSources()
        if (pluginSettings.open) closePluginSettings()
        when (remote) {
            is RemoteState.LongPlayer, is RemoteState.ShortFeed -> intent(UiIntent.ClosePlayer)
            is RemoteState.Reader -> intent(UiIntent.CloseReader)
            else -> Unit
        }
        if (remote is RemoteState.Modal) intent(UiIntent.CloseModal)
        closeWebLogin()
        closeCompanionManual()
        if (remote == RemoteState.DetailSheet || remote == RemoteState.CreatorSheet || remote is RemoteState.ModePicker || remote is RemoteState.Browse) remote = RemoteState.BrowseContent
    }

    fun showToast(message: String, level: ToastLevel = ToastLevel.INFO) {
        val t = ToastUi(message, level, SystemClock.uptimeMillis())
        toast = t
        viewModelScope.launch {
            delay(toastDurationMs(message))
            if (toast?.id == t.id) toast = null
        }
    }

    internal fun showError(e: Throwable, prefix: String = "") {
        val detail = (e as? CoreException)?.detail
        val hint = when (detail?.action) {
            ErrorAction.LOGIN -> "（到 设置 › 平台与账号 扫码登录）"
            ErrorAction.PROXY -> if (detail.code == "youtube_verification") "" else "（需要代理：手机扫码助手里填写）"
            ErrorAction.COMPANION -> if (detail.code == NEED_LOCAL_T3) "（需要桌面伴侣，或在设置开启本机解析 T3）" else "（需要桌面伴侣在线）"
            else -> if (detail?.code == NEED_SOURCE) "（MyTV › 片源，或用手机扫码助手粘贴订阅）" else ""
        }
        showToast(prefix + (detail?.message ?: e.message ?: "出错了") + hint, ToastLevel.ERROR)
    }

    internal fun errorOf(e: Throwable): ErrorDetail =
        (e as? CoreException)?.detail ?: ErrorDetail(code = "io", message = e.message ?: "网络错误", action = ErrorAction.RETRY)

    // ---------------------------------------------------------------- modes & feeds

    internal suspend fun loadModes() {
        val c = client ?: return
        runCatching { c.modes() }.onSuccess { list ->
            if (list.isNotEmpty()) {
                modes = list
                modeOrder.add(list)
            }
        }
    }

    /**
     * After a plugin is installed, updated or removed: the core has already dropped a removed
     * mode from its settings, so take its settings too, or the next save would send the removed
     * mode back and be refused with 未知模式 (#879). A mode that is gone is left for the default.
     */
    internal fun reloadModes() {
        val c = client ?: return
        viewModelScope.launch {
            loadModes()
            val prevSettings = settings
            runCatching { c.settings() }.onSuccess { applySavedSettings(prevSettings, it) }
            if (modes.none { it.id == mode }) switchActiveModeInBackground(settings.defaultMode)
        }
    }

    /** Uninstalls [m]'s plugin from 切换平台 (#1908); it goes through even if the sheet closes meanwhile. */
    internal fun uninstallPlugin(m: Mode) {
        val c = client ?: return
        val label = modeInfo(m).label
        viewModelScope.launch {
            runCatching { c.uninstallPlugin(m.id) }
                .onSuccess {
                    showToast("已卸载「$label」")
                    reloadModes()
                }
                .onFailure { showError(it, "卸载失败：") }
        }
    }

    val hiddenModes: Set<Mode> get() = settings.hiddenModes.toSet()

    fun modeInfo(m: Mode = mode): ModeInfo = modes.firstOrNull { it.id == m } ?: ModeInfo(m)

    fun primaryMode(group: ModeGroup): Mode = groupMemory.primaryMode(group, mode, hiddenModes, modes)

    fun chooseMode(m: Mode) {
        if (modes.none { it.id == m } || m in hiddenModes) return
        groupMemory = groupMemory.remember(m, modes)
        modePreferences.edit()
            .putString("groupModes", groupMemory.encode())
            .apply()
        selectMode(m)
    }

    /** Switches active mode without leaving the current pane (e.g. when hiding the active mode in Settings). */
    private fun switchActiveModeInBackground(m: Mode) {
        if (modes.none { it.id == m }) return
        groupMemory = groupMemory.remember(m, modes)
        modePreferences.edit()
            .putString("groupModes", groupMemory.encode())
            .apply()
        if (m != mode) {
            searchJob?.cancel()
            suggestJob?.cancel()
            searchReturnPage = null
            searchReturnFocusKey = null
            search = search.copy(suggest = SuggestResponse(), submission = null, lockedMode = null)
            mode = m
            hero = null
            channelId = null
            loadChannels(m)
        }
    }

    fun selectMode(m: Mode) {
        groupMemory = groupMemory.remember(m)
        if (m != mode && settings.refreshOnEnter && m in REFRESH_ON_ENTER) {
            // 进入时刷新 (#1154): each feed kept from the last visit loads once more as it shows, its swipe feed from the top.
            val prefix = "${m.id}/"
            feeds.keys.filterTo(staleOnEntry) { it.startsWith(prefix) }
            embeddedIndex.keys.removeAll { it.startsWith(prefix) }
        }
        if (m != mode) {
            searchJob?.cancel()
            suggestJob?.cancel()
            searchReturnPage = null
            searchReturnFocusKey = null
            search = search.copy(suggest = SuggestResponse(), submission = null, lockedMode = null)
        }
        if (m != mode || channels !is Load.Ready) {
            mode = m
            hero = null
            channelId = null
            loadChannels(m)
        }
        if (focusedTarget is FocusedTarget.Card) focusedTarget = FocusedTarget.ContentOther
        page = Page.FEED
        if (m == Mode.HONGGUO) hongguoReservations.check()
    }

    internal fun loadChannels(m: Mode) {
        val c = client ?: return
        channelsJob?.cancel()
        coreChannels = Load.Loading
        channelsJob = viewModelScope.launch {
            val result = runCatching { c.channels(m) }
            ensureActive()
            coreChannels = result.fold({ Load.Ready(it) }, { Load.Failed(errorOf(it)) })
            val list = channels.valueOrNull.orEmpty()
            if (list.none { it.id == channelId }) {
                val start = preferredHongguoStart.takeIf { m == Mode.HONGGUO }
                val tab = list.find { it.id == start?.channel } ?: list.firstOrNull() ?: return@launch
                if (start == HongguoStart.RECENT && tab.id == start.channel) {
                    channelId = tab.id
                    loadFeed(m, tab.id, mapOf("track" to "recent"))
                } else {
                    selectChannel(tab, showFeed = false)
                }
            }
        }
    }

    fun currentChannel(): ChannelTab? = coreChannels.valueOrNull?.firstOrNull { it.id == channelId }

    fun selectChannel(tab: ChannelTab, showFeed: Boolean = true) {
        channelId = tab.id
        if (showFeed) {
            searchReturnPage = null
            searchReturnFocusKey = null
            if (search.lockedMode != null) search = search.copy(lockedMode = null)
            page = Page.FEED
        }
        if (focusedTarget is FocusedTarget.Card) focusedTarget = FocusedTarget.ContentOther
        hero = null
        when (tab.kind) {
            ChannelKind.SOURCES -> refreshSources()
            ChannelKind.DISK -> refreshSources()
            ChannelKind.LIVE -> if (mode == Mode.TVBOX) refreshLiveGroups() else ensureFeed(mode, tab.id)
            else -> ensureFeed(mode, tab.id)
        }
    }

    /** OK on a channel of the TV rail or tab row: the one showing already loads again (#1795). */
    internal fun pressChannel(tab: ChannelTab) {
        if (page == Page.FEED && channelId == tab.id) refreshCurrentBrowseList() else selectChannel(tab)
    }

    private var companionReturnPage: Page = Page.SETTINGS

    internal fun leaveCompanion() {
        showPage(companionReturnPage)
    }

    fun showPage(p: Page) {
        if (p == Page.COMPANION && page != Page.COMPANION) {
            companionReturnPage = page
        }
        if (p != Page.SEARCH) {
            searchReturnPage = null
            searchReturnFocusKey = null
            if (search.lockedMode != null) search = search.copy(lockedMode = null)
        }
        if (focusedTarget is FocusedTarget.Card && (focusedTarget as FocusedTarget.Card).fromPage != p) {
            focusedTarget = FocusedTarget.ContentOther
        }
        page = p
        showingBookmarks = false
        historyPicks = null
        when (p) {
            Page.HISTORY -> refreshHistory()
            Page.ME -> {
                myPage.mode = mode // the platform being browsed, whichever was looked at here last (#2009)
                refreshHistory()
            }
            Page.SETTINGS -> {
                viewModelScope.launch { refreshAuth() }
                val readyInstalling = (update as? UpdateUi.Ready)?.installing == true
                val stale = updateCheckedAtMs > 0L && System.currentTimeMillis() - updateCheckedAtMs >= UPDATE_STALE_MS
                if (update == UpdateUi.Idle || (stale && update !is UpdateUi.Checking && update !is UpdateUi.Downloading && !readyInstalling)) {
                    checkUpdate()
                }
            }
            Page.COMPANION -> viewModelScope.launch { refreshCompanion() }
            Page.SEARCH -> if (search.suggest.hot.isEmpty()) loadSuggest()
            Page.FEED -> Unit
        }
    }

    internal fun openSettingsCategory(category: SettingsCategory) {
        settingsCategory = category
        pendingSettingsCategoryFocus = category
        restoreFocusKey = null
        showPage(Page.SETTINGS)
        if (remote !is RemoteState.Browse) {
            leaveOverlays()
        }
        remote = RemoteState.BrowseContent
    }

    /** 切换平台 → 安装插件 (#1908). */
    internal fun openPluginMarket() {
        pendingSettingsSubpage = SettingsSubpage.PLUGINS
        showPage(Page.SETTINGS)
    }

    /** 切换平台 → 添加到桌面 (#1998). */
    internal fun openModeShortcuts() {
        pendingSettingsSubpage = SettingsSubpage.SHORTCUTS
        showPage(Page.SETTINGS)
    }

    internal fun addModeShortcut(m: Mode) {
        viewModelScope.launch {
            val app = getApplication<Application>()
            val info = modeInfo(m)
            val icon = modeShortcutIcon(app, m, info, client?.endpoint?.apiBaseUrl, imageLoader)
            val asked = pinModeShortcut(app, modeShortcut(app, m, info.label, icon))
            showToast(if (asked) "请在系统弹窗里确认添加「${info.label}」" else "当前桌面不支持添加快捷方式")
        }
    }

    fun feedKey(m: Mode, channel: String) = "${m.id}/$channel"

    internal fun ensureFeed(m: Mode, channel: String, first: Map<String, String> = initialFilter(m, channel)) {
        val key = feedKey(m, channel)
        val st = feeds[key]
        val stale = staleOnEntry.remove(key)
        if (st == null || st.load is Load.Failed || stale || (m == Mode.HONGGUO && channel == "track") || (m == Mode.FANQIE && channel == "shelf")) {
            loadFeed(m, channel, st?.filter ?: first)
        }
    }

    private fun initialFilter(m: Mode, channel: String): Map<String, String> = when {
        m == Mode.HONGGUO && channel == "discover" && !touchRouting -> mapOf("theme" to "all")
        m == Mode.YOUTUBE && channel == YOUTUBE_SUBS && modePreferences.getBoolean(PREF_YOUTUBE_HIDE_SHORTS, false) -> mapOf("shorts" to "hide")
        m == Mode.DOUYIN && channel == DOUYIN_NEARBY -> mapOf("city" to modePreferences.getString(PREF_DOUYIN_CITY, "").orEmpty())
        else -> emptyMap()
    }

    fun reloadFeed() {
        val ch = channelId ?: return
        val st = feeds[feedKey(mode, ch)]
        if (st?.load is Load.Ready) refreshFeed(mode, ch) else loadFeed(mode, ch, st?.filter ?: initialFilter(mode, ch))
    }

    /** Once 追剧 is on screen, looks for what is new of the dramas followed and reads the list again for the badges (#1790). */
    private fun checkHongguoUpdates(c: CoreClient, key: String, filter: Map<String, String>) {
        val channel = key.substringAfter('/')
        if (key != feedKey(Mode.HONGGUO, channel) || channel != "track" && channel != MyList.DRAMAS_UPDATED.channel || filter["track"] == "reservations") return
        if (hongguoUpdateCheckJob?.isActive == true) return
        val last = lastHongguoUpdateCheckMs
        if (last != Long.MIN_VALUE && SystemClock.elapsedRealtime() - last < HONGGUO_UPDATE_CHECK_DEBOUNCE_MS) return
        hongguoUpdateCheckJob = viewModelScope.launch {
            val checked = runCatching { c.checkHongguoUpdates() }.isSuccess
            ensureActive()
            lastHongguoUpdateCheckMs = SystemClock.elapsedRealtime()
            if (checked && feeds[key]?.load is Load.Ready) refreshFeed(Mode.HONGGUO, channel)
        }
    }

    /** Re-fetches the first page while the current one stays up, so a refresh never blanks the list. */
    private fun refreshFeed(m: Mode, channel: String) {
        val c = client ?: return
        val key = feedKey(m, channel)
        val st = feeds[key] ?: return
        if (st.refreshing) return
        val previous = st.load.valueOrNull
        // Dropping loadingMore makes an append still in flight stand down instead of landing on the new page.
        val generation = hongguoGeneration
        feeds[key] = st.copy(refreshing = true, loadingMore = false)
        viewModelScope.launch {
            val r = runCatching { c.feed(m, channel, "", st.filter) }
            val now = feeds[key]?.takeIf { it.refreshing } ?: return@launch
            if (m == Mode.HONGGUO && generation != hongguoGeneration) return@launch
            feeds[key] = r.fold(
                {
                    val page = if (m == Mode.BILI && channel == "home" && st.filter.isEmpty() && previous != null) {
                        mergeBiliHomeRefresh(previous, it)
                    } else {
                        it
                    }
                    // The card a remote stood on may go with the old page, and the focus with it (#1795).
                    val stoodOn = (focusedTarget as? FocusedTarget.Card)?.takeIf { it.feedKey == key }
                    if (!touchRouting && remote == RemoteState.BrowseContent && stoodOn != null) {
                        val stays = page.items.any { it.source == stoodOn.card.source && it.id == stoodOn.card.id }
                        restoreFocusKey = if (stays) stoodOn.focusKey else FOCUS_FIRST
                    }
                    now.ready(key, page)
                },
                {
                    showError(it)
                    now.copy(refreshing = false)
                },
            )
            r.getOrNull()?.let {
                filteredRun.remove(key)
                fetchPastFilteredPage(key, it.items)
                checkHongguoUpdates(c, key, st.filter)
            }
        }
    }

    /** Whether the current top tab is re-fetching behind the page on screen. */
    val browseRefreshing: Boolean
        get() = currentChannel()?.let { feeds[feedKey(mode, it.id)] }?.refreshing == true

    /** Increments when a browse refresh starts so the visible editorial list can return to item zero. */
    var browseRefreshGeneration by mutableIntStateOf(0)
        private set

    /** Steps to the neighbouring top tab, [step] -1 for the previous and +1 for the next; false at either end. */
    fun stepChannel(step: Int): Boolean {
        val tabs = channels.valueOrNull.orEmpty()
        val at = tabs.indexOfFirst { it.id == channelId }
        val next = tabs.getOrNull(at + step)?.takeIf { at >= 0 } ?: return false
        selectChannel(next)
        return true
    }

    fun setFilter(key: String, value: String) {
        val ch = channelId ?: return
        val old = feeds[feedKey(mode, ch)]?.filter ?: emptyMap()
        val next = when {
            mode == Mode.LIVE && key.startsWith("area") -> {
                val depth = key.removePrefix("area").toIntOrNull() ?: return
                old.filterKeys { (it.removePrefix("area").toIntOrNull() ?: -1) < depth } + (key to value)
            }
            isComicMode(mode) -> nextComicFilter(old, key, value)
            mode == Mode.TVBOX && key == "site" -> mapOf(key to value) // another site has its own categories (#1988)
            mode == Mode.BILI && ch == "pgc" && key == "type" && value != (old[key] ?: "1") -> {
                // Each category advertises different years, regions, styles and sort IDs.
                mapOf(key to value)
            }
            mode == Mode.FANQIE && ch == "discover" && key == "gender" && value != (old[key] ?: "") -> {
                // Switching 男频 / 女频 / 全部 swaps the category list; keep status/score if chosen.
                buildMap {
                    if (value.isNotEmpty()) put("gender", value)
                    old["status"]?.takeIf { it.isNotEmpty() }?.let { put("status", it) }
                    old["score"]?.takeIf { it.isNotEmpty() }?.let { put("score", it) }
                }
            }
            mode == Mode.FANQIE && ch == "discover" && key == "category" && value != (old[key] ?: "") -> {
                // Switching category resets category-specific upstream filter keys while keeping gender/status/score.
                buildMap {
                    old["gender"]?.takeIf { it.isNotEmpty() }?.let { put("gender", it) }
                    if (value.isNotEmpty()) put("category", value)
                    old["status"]?.takeIf { it.isNotEmpty() }?.let { put("status", it) }
                    old["score"]?.takeIf { it.isNotEmpty() }?.let { put("score", it) }
                }
            }
            else -> old + (key to value)
        }
        if (mode == Mode.YOUTUBE && ch == YOUTUBE_SUBS && key == "shorts") {
            modePreferences.edit().putBoolean(PREF_YOUTUBE_HIDE_SHORTS, value == "hide").apply()
        }
        if (mode == Mode.DOUYIN && ch == DOUYIN_NEARBY) modePreferences.edit().putString(PREF_DOUYIN_CITY, value).apply()
        loadFeed(mode, ch, next)
    }

    /** Switches a filter on the active creator profile (e.g. B站 UP主 投稿视频 / 动态, #1134). */
    fun setCreatorFilter(key: String, value: String) {
        val ui = creator ?: return
        val feedKey = feedKey(ui.source, ui.channel)
        val old = feeds[feedKey]?.filter ?: emptyMap()
        val next = (old + (key to value)).filterValues { it.isNotEmpty() }
        if (next == old) return
        loadFeed(ui.source, ui.channel, next)
    }

    private fun FeedState.ready(key: String, page: FeedPage): FeedState {
        val themes = if (key == feedKey(Mode.HONGGUO, "discover") && "theme" in filter) {
            page.filters.firstOrNull { it.key == "theme" }
        } else null
        return FeedState(Load.Ready(page), filter, hongguoThemes = themes ?: hongguoThemes)
    }

    private fun loadFeed(m: Mode, channel: String, requested: Map<String, String>) {
        val c = client ?: return
        val key = feedKey(m, channel)
        val filter = if (m == Mode.DOUYIN && channel == "recommend") {
            withRecommendOrient(requested)
        } else if (m == Mode.DOUYIN && channel == "picks" &&
            (requested["tab"]?.toIntOrNull() ?: 0) in settings.hiddenDouyinPickTabs
        ) {
            val first = settings.douyinPickTabs.firstOrNull { it.pickId !in settings.hiddenDouyinPickTabs }
            if (first == null || first.value.isEmpty()) requested - "tab" else requested + ("tab" to first.value)
        } else requested
        val shown = feeds[key]
        val pending = FeedState(
            Load.Loading, filter, hongguoThemes = shown?.hongguoThemes,
            previous = shown?.load?.valueOrNull ?: shown?.previous,
        )
        if (feeds[key] == pending) return
        feeds[key] = pending
        viewModelScope.launch {
            val r = runCatching { c.feed(m, channel, "", filter) }
            if (feeds[key] === pending) {
                feeds[key] = r.fold({ pending.ready(key, it) }, { pending.copy(load = Load.Failed(errorOf(it))) })
                r.getOrNull()?.let {
                    filteredRun.remove(key)
                    fetchPastFilteredPage(key, it.items)
                    checkHongguoUpdates(c, key, filter)
                }
            }
        }
    }

    private val loadingShelves = mutableSetOf<String>()

    /**
     * Appends the next page of the shelf [shelfId] in [m]'s [channel]: its cursor pages it as a feed's
     * does, such as each of YouTube 媒体库's playlists (#758) or a MyTV 发现 category.
     */
    fun loadMoreShelf(m: Mode, channel: String, shelfId: String) {
        val c = client ?: return
        val key = feedKey(m, channel)
        val st = feeds[key] ?: return
        val shelf = st.load.valueOrNull?.shelves?.firstOrNull { it.id == shelfId } ?: return
        if (!shelf.hasMore || shelf.cursor.isEmpty() || !loadingShelves.add("$key|$shelfId")) return
        val cursor = shelf.cursor
        val generation = hongguoGeneration
        viewModelScope.launch {
            val next = runCatching { c.feed(m, channel, cursor, st.filter) }
            loadingShelves.remove("$key|$shelfId")
            if (m == Mode.HONGGUO && generation != hongguoGeneration) return@launch
            val current = feeds[key] ?: return@launch
            val page = current.load.valueOrNull ?: return@launch
            val p = next.getOrElse { return@launch showError(it) }
            val shelves = page.shelves.map {
                if (it.id != shelfId || it.cursor != cursor) it
                else it.copy(items = dedupCards(it.items, p.items), hasMore = p.hasMore && p.nextCursor.isNotEmpty(), cursor = p.nextCursor)
            }
            feeds[key] = current.copy(load = Load.Ready(page.copy(shelves = shelves)))
        }
    }

    /** Appends the next page for a grid or short feed, if its current request still owns the feed. */
    fun loadMore(m: Mode, channel: String) {
        val c = client ?: return
        val key = feedKey(m, channel)
        val st = feeds[key] ?: return
        val pageNow = st.load.valueOrNull ?: return
        if (!pageNow.hasMore || st.loadingMore || st.refreshing) return
        val generation = hongguoGeneration
        val pending = st.copy(loadingMore = true, loadMoreError = null)
        feeds[key] = pending
        viewModelScope.launch {
            var fetched = runCatching { c.feed(m, channel, pageNow.nextCursor, st.filter) }
            if (fetched.exceptionOrNull().isCursorExpired()) {
                // The core dropped this list's pager (its memory trim when the app went to the
                // background, or a restart): start the list over, as the merge leaves out what is
                // shown already. Without this, 正在加载更多 stayed for good (#874).
                fetched = runCatching { c.feed(m, channel, "", st.filter) }
            }
            val next = fetched.getOrNull()
            // A failure was silent, so the feed being played just stopped at its end.
            if (next == null && key == playbackQueue?.feedKey) fetched.exceptionOrNull()?.let(::showError)
            val current = feeds[key] ?: return@launch
            val base = current.load.valueOrNull ?: return@launch
            // A dislike can remove cards while this one-use cursor is in flight.
            // So can a page of newer works go above the ones shown, or 关注 change the author (#1459).
            if (m == Mode.HONGGUO && generation != hongguoGeneration) return@launch
            val additions = if (current === pending) {
                next?.items.orEmpty()
            } else {
                val changes = key in douyinRecommendations || base.prevCursor != pageNow.prevCursor || base.hero != pageNow.hero
                if (!changes || !current.loadingMore || base.nextCursor != pageNow.nextCursor) return@launch
                // Exclude repeats of the removed cards even if this page predates the write.
                dedupCards(pageNow.items, next?.items.orEmpty()).drop(pageNow.items.size)
            }
            val merged = if (next == null) base else {
                val items = dedupCards(base.items, additions)
                val boundedItems = if (m == Mode.BILI && channel == "home" && st.filter.isEmpty()) {
                    items.take(BILI_HOME_REFRESH_CAP)
                } else {
                    items
                }
                base.copy(
                    shelves = mergeShelves(base.shelves, next.shelves),
                    items = boundedItems,
                    nextCursor = next.nextCursor,
                    hasMore = next.hasMore,
                )
            }
            feeds[key] = st.copy(load = Load.Ready(merged), loadMoreError = fetched.exceptionOrNull()?.let(::errorOf))
            val shown = shownCards(key, additions)
            playbackQueue?.let { q ->
                if (q.feedKey != key || shown.isEmpty()) return@let
                val longer = q.append(shown)
                playbackQueue = longer
                // A page the filters leave a video or two of is no lead over the viewer yet (#1583).
                if (longer.cards.size > q.cards.size) loadMoreNearEnd(longer)
            }
            if (next != null) fetchPastFilteredPage(key, additions)
        }
    }

    internal fun invalidateMode(m: Mode) {
        if (m == Mode.HONGGUO) {
            hongguoGeneration++
            hongguoUpdatePlayJob?.cancel()
            hongguoUpdateCheckJob?.cancel()
            lastHongguoUpdateCheckMs = Long.MIN_VALUE
            downloads.refresh(hongguoChanged = true)
            hongguoCloudSyncJob?.cancel()
            hongguoCloudSyncJob = null
            lastHongguoCloudSyncMs = Long.MIN_VALUE
            if (hero?.source == m) hero = null
            if (detail?.card?.source == m) {
                // Signed in from the page's 预约: the page is still under the dialog.
                if (hongguoReservations.dialog != null && phoneChainRoot(remote) == RemoteState.DetailSheet) refreshDetail() else detail = null
            }
            hongguoReservations.recheck()
            if (playback.session?.source == m || playbackQueue?.current?.source == m) {
                resolveJob?.cancel()
                relatedWorksJob?.cancel()
                playback.lastReport?.cancel()
                playback.close(report = false)
                offlineDrama = null
                playbackQueue = null
            }
            dropHistory { it.source == m }
            refreshHistory()
            syncHongguoCloud(force = true)
        }
        feeds.keys.filter { it.startsWith("${m.id}/") }.forEach(feeds::remove)
        myPage.forget(m)
        if (m == Mode.FANQIE) {
            feeds.remove(feedKey(Mode.HONGGUO, "track"))
            if (mode == Mode.HONGGUO && page == Page.FEED && channelId == "track") {
                ensureFeed(Mode.HONGGUO, "track")
            }
        }
        if (m == mode && page == Page.FEED) channelId?.let { ensureFeed(m, it) }
        // An author's page signed in from has nothing else to read it again.
        creator?.takeIf { it.source == m && phoneChainRoot(remote) == RemoteState.CreatorSheet }?.let(::ensureCreatorFeed)
    }

    /**
     * Invalidates only Fanqie's personal shelf/recent channels (and Hongguo's synced track shelf),
     * leaving 推荐 (discover) and 排行 (rank) intact so returning from a book never auto-refreshes (#1308).
     */
    internal fun invalidateFanqieShelves() {
        feeds.remove(feedKey(Mode.FANQIE, "shelf"))
        feeds.remove(feedKey(Mode.FANQIE, "recent"))
        feeds.remove(feedKey(Mode.HONGGUO, "track"))
        if (mode == Mode.HONGGUO && page == Page.FEED && channelId == "track") {
            ensureFeed(Mode.HONGGUO, "track")
        } else if (mode == Mode.FANQIE && page == Page.FEED && (channelId == "shelf" || channelId == "recent")) {
            channelId?.let { ensureFeed(Mode.FANQIE, it) }
        }
    }

    var showingBookmarks by mutableStateOf(false)
        private set
    var bookmarks by mutableStateOf<Load<List<MediaCard>>>(Load.Loading)
        private set
    private var bookmarkJob: Job? = null

    fun showBookmarks(show: Boolean) {
        showingBookmarks = show
        if (show) refreshBookmarks()
    }

    fun refreshBookmarks() {
        val c = client ?: return
        bookmarkJob?.cancel()
        bookmarkJob = viewModelScope.launch {
            val result = runCatching { c.localBookmarks() }
            ensureActive()
            bookmarks = result.fold({ Load.Ready(it) }, { Load.Failed(errorOf(it)) })
        }
    }

    fun bookmarked(card: MediaCard) = bookmarks.valueOrNull.orEmpty().any { it.source == card.source && it.id == card.id }

    /** Whether [source] has a collect of its own; a plugin without one (懂片帝) has only 本地收藏 (#1586). */
    /** Whether [source] has comments: a plugin says so in its manifest. */
    internal fun hasComments(source: Mode): Boolean = modeInfo(source).let { !it.isPlugin || it.declares(CAP_COMMENTS) }

    internal fun siteCollects(source: Mode): Boolean = modeInfo(source).let { !it.isPlugin || it.declares(CAP_INTERACT) }

    fun bookmarkLabel(card: MediaCard) = if (bookmarked(card)) "取消本地收藏" else "加入本地收藏"

    fun toggleBookmark(card: MediaCard) {
        val c = client ?: return
        val save = !bookmarked(card)
        viewModelScope.launch {
            runCatching { c.setLocalBookmark(card, save) }.onSuccess {
                if (card.source.id == "radio") {
                    invalidateRadioLibrary()
                    playback.session?.takeIf { it.source == card.source && it.id == card.id }?.let {
                        playback.updateActions(it.actions.copy(collected = save))
                    }
                }
                refreshBookmarks()
                showToast(if (save) "已加入本地收藏" else "已取消本地收藏")
            }.onFailure(::showError)
        }
    }

    fun togglePlayerBookmark() {
        val card = currentPlayerCard() ?: return showToast("暂无可收藏的内容")
        val session = playback.session ?: return
        toggleBookmark(card.copy(episode = if (session.isLive) 0 else session.currentEpisodeIndex + 1, isLive = session.isLive))
    }

    fun openBookmark(card: MediaCard) {
        if (card.extra["unavailable"]?.jsonPrimitive?.booleanOrNull == true) {
            return showToast("无法打开，请先安装或启用来源 ${card.source.id}")
        }
        openCard(card)
    }

    private fun invalidateRadioLibrary() {
        feeds.remove("radio/mine")
        if (mode.id == "radio" && channelId == "mine") ensureFeed(mode, "mine")
    }

    internal fun invalidateAllModes() {
        feeds.clear()
        if (page == Page.FEED) channelId?.let { ensureFeed(mode, it) }
    }

    /** Card focus drives the hero header after 400 ms and tracks the active card for MENU actions (#466). */
    fun onCardFocused(
        card: MediaCard,
        focusKey: String,
        list: List<MediaCard> = listOf(card),
        feedKey: String? = null,
    ) {
        restoreFocusKey = null
        lastFocusKey = focusKey
        focusedTarget = FocusedTarget.Card(
            card = card,
            list = list,
            feedKey = feedKey,
            focusKey = focusKey,
            fromPage = page,
        )
        heroJob?.cancel()
        heroJob = viewModelScope.launch {
            delay(dev.margbug.mydouyin.tv.ui.theme.TvDims.HERO_DEBOUNCE_MS)
            hero = card
        }
    }

    internal fun onRailItemFocused(item: RailFocusItem) {
        if ((remote as? RemoteState.Modal)?.kind == ModalKind.CONTEXT_MENU) return
        focusedTarget = FocusedTarget.Rail(item)
    }

    internal fun onNonCardContentFocused() {
        if ((remote as? RemoteState.Modal)?.kind == ModalKind.CONTEXT_MENU) return
        focusedTarget = FocusedTarget.ContentOther
    }

    /** Focuses [card] and opens its context menu (used by touch long-press on reservation/history cards). */
    fun openCardMenu(card: MediaCard, focusKey: String, list: List<MediaCard>, feedKey: String?) {
        intent(UiIntent.FocusedContent)
        onCardFocused(card, focusKey, list, feedKey)
        onKey(KeyInput(RemoteKey.MENU, KeyPhase.DOWN))
    }

    internal var lastFocusKey: String? = null

    // ---------------------------------------------------------------- opening things

    /** OK on a card. [list] is its row or grid, used for adjacent videos or live channels. */
    fun openCard(card: MediaCard, list: List<MediaCard> = listOf(card), feedKey: String? = null) {
        if (touchRouting) return openCardForPhone(card, list, feedKey)
        if (card.hongguoUpcoming) return hongguoReservations.open(card)
        if (card.reservationOnly()) {
            showToast("这部短剧还未上线")
            return
        }
        hongguoUpdatePlayJob?.cancel()
        forceHongguoAutoplay = false
        if (card.source == Mode.HONGGUO && card.hongguoUpdateBadge.isNotEmpty() && !card.isUserCard) {
            playHongguoUpdate(card)
            return
        }
        restoreFocusKey = lastFocusKey
        when (if (liveJoinsShortFeed(card, list)) OpenAction.SHORT_FEED else openActionFor(card)) {
            OpenAction.FOLDER -> openFolder(card)
            OpenAction.DYNAMIC_POST -> openDynamicPost(card)
            OpenAction.CREATOR -> openCreator(card)
            OpenAction.DETAIL -> openDetail(card)
            OpenAction.LONG_PLAYER -> {
                val cards = list.filter { openActionFor(it) == OpenAction.LONG_PLAYER }.ifEmpty { listOf(card) }
                playbackQueue = PlaybackQueue(cards, cards.indexOf(card).coerceAtLeast(0), feedKey)
                playOrigin = card
                play(requestFor(card), live = false)
                playbackQueue?.let(::loadMoreNearEnd)
            }
            OpenAction.LIVE_PLAYER -> {
                liveList = liveListFor(card, list)
                playOrigin = card
                play(requestFor(card), live = true)
            }
            OpenAction.SHORT_FEED -> {
                val cards = list.filterNot { it.reservationOnly() || it.isUserCard || it.isDynamicPostCard }.ifEmpty { listOf(card) }
                playbackQueue = PlaybackQueue(cards, cards.indexOf(card).coerceAtLeast(0), feedKey)
                intent(UiIntent.PlayShort)
                playQueuedCard()
            }
        }
    }

    private fun requestFor(card: MediaCard) = PlayRequest(card.source, card.id, episodeIndex = card.episodeIndex, extra = card.extra)

    private fun playHongguoUpdate(card: MediaCard) {
        val c = client ?: return
        forceHongguoAutoplay = true
        hongguoUpdatePlayJob?.cancel()
        hongguoUpdatePlayJob = viewModelScope.launch {
            val current = runCatching { c.detail(card, refresh = true) }.getOrNull()
            if (current == null) {
                playbackQueue = PlaybackQueue(listOf(card), 0, feedKey(Mode.HONGGUO, "track"))
                playOrigin = card
                intent(UiIntent.PlayShort)
                play(requestFor(card), live = false)
                return@launch
            }
            val nextCard = if (card.hongguoUpdateBadge == "有新季") {
                current.related.firstOrNull { it.id == card.hongguoUpdateSeriesId }
                    ?: current.related.firstOrNull { it.extra["adaptationKind"]?.jsonPrimitive?.contentOrNull == "season" && it.id != card.id }
            } else {
                null
            }
            val nextDetail = nextCard?.let { runCatching { c.detail(it, refresh = true) }.getOrNull() }
            val target = if (nextCard != null && nextDetail != null) nextCard else card
            val detail = nextDetail ?: current
            val route = detail.routes.firstOrNull { it.id == detail.resumeRouteId }
                ?: detail.routes.firstOrNull { it.episodes.isNotEmpty() }
            val startIndex = if (target == card) hongguoUpdateStartIndex(card, detail) else 0
            val episode = startIndex.takeIf { it >= 0 }?.let { index -> route?.episodes?.firstOrNull { it.index >= index } }
            if (route == null || episode == null) {
                playbackQueue = PlaybackQueue(listOf(target), 0, feedKey(Mode.HONGGUO, "track"))
                playOrigin = target
                intent(UiIntent.PlayShort)
                play(requestFor(target), live = false)
                return@launch
            }
            playbackQueue = PlaybackQueue(listOf(target), 0, feedKey(Mode.HONGGUO, "track"))
            playOrigin = target
            intent(UiIntent.PlayShort)
            play(
                PlayRequest(target.source, target.id, routeId = route.id, episodeIndex = episode.index, episodeId = episode.id, extra = target.extra),
                live = false,
            )
        }
    }

    // ---------------------------------------------------------------- touch navigation

    internal val phoneNav = PhoneNavStack()

    internal fun setTouchRouting(on: Boolean) {
        if (touchRouting == on) return
        touchRouting = on
        syncMediaKeys()
        if (!on) phoneNav.clear()
        if (feeds.remove(feedKey(Mode.HONGGUO, "discover")) != null && mode == Mode.HONGGUO && channelId == "discover") {
            ensureFeed(mode, "discover")
        }
    }

    /** Set by an embedded swipe-feed tab (推荐 / For You / 刷剧): the phone shell hides its dock and floats a dark header. */
    var immersiveBrowseChrome by mutableStateOf(false)

    /**
     * Set while the embedded swipe feed is in clean screen (iOS `setCleanScreenChromeHidden`): the
     * shell hides its header, and the tablet its sidebar, so the video goes full screen (#866).
     */
    var cleanScreenChromeHidden by mutableStateOf(false)

    /** The Discover channel (its feed key) whose swipe feed plays on [playback] inside the tabs. */
    internal var embeddedFeedKey by mutableStateOf<String?>(null)
        private set
    private var embeddedOwner: Any? = null
    private val embeddedIndex = HashMap<String, Int>()

    /** The vertical feed owns [playback]: the short-feed player, or a Discover channel's embedded feed. */
    private val inShortFeed: Boolean
        get() = remote is RemoteState.ShortFeed || (embeddedFeedKey != null && remote !is RemoteState.LongPlayer)

    /**
     * The Discover channel's embedded feed is the one playing (iOS `.shortVideo` / `.dramaRecommend`): a
     * swipe steps to the next card, a multi-episode drama included, and a page loops at its end (#896).
     */
    private val inEmbeddedFeed: Boolean
        get() = embeddedFeedKey != null && playbackQueue?.feedKey == embeddedFeedKey

    /**
     * TV's 红果 → 刷剧 (#935): a drama opened from the swipe channel's posters plays in `TvShortFeed`
     * where ↑/↓ step dramas, as the phone's embedded feed does; → still opens its episodes.
     */
    private val inTvDramaFeed: Boolean
        get() {
            val key = playbackQueue?.feedKey ?: return false
            return !touchRouting && mode == Mode.HONGGUO &&
                channels.valueOrNull.orEmpty().any { it.kind == ChannelKind.SHORT_FEED && feedKey(Mode.HONGGUO, it.id) == key }
        }

    /** A multi-episode title opened on its own (iOS `.dramaBinge`): swipes step its episodes, not the queue. */
    internal val swipeStepsEpisodes: Boolean
        get() = !inEmbeddedFeed && !inTvDramaFeed && (playback.session?.episodes?.size ?: 0) > 1

    /** The episode switch under way, which the phone binge slides to at once, and 切集触感反馈 (#1069). */
    internal val episodeSwitch = EpisodeSwitchCue(modePreferences)

    /** 界面显隐与防烧屏 and 四象限自定义手势 of the phone swipe feed (#1032). */
    internal val phoneOverlay = PhoneOverlayPrefs(modePreferences)

    internal val platformLocks = PlatformLocks(app.getSharedPreferences("platform_locks", Context.MODE_PRIVATE))

    /** Something of a locked platform the user opened, waiting for its passcode (#1402). */
    internal class UnlockRequest(val mode: Mode, val open: () -> Unit)

    internal var unlockRequest by mutableStateOf<UnlockRequest?>(null)
        private set

    internal fun cancelUnlock() {
        unlockRequest = null
    }

    /** Whether [mode] is locked: its passcode is asked for, and [open] runs once it is right. The TV layout has no keypad for it. */
    internal fun unlockFirst(mode: Mode, open: () -> Unit): Boolean {
        if (!platformLocks.isLocked(mode)) return false
        if (touchRouting) unlockRequest = UnlockRequest(mode, open) else showToast(TV_LOCKED_MESSAGE)
        return true
    }

    /** Locks every platform again, and closes the player or page of one that has a passcode. */
    private fun relockPlatforms() {
        platformLocks.lockAll()
        val shown = when (val base = (remote as? RemoteState.Modal)?.returnTo ?: remote) {
            is RemoteState.LongPlayer, is RemoteState.ShortFeed -> playback.session?.source
            RemoteState.DetailSheet -> detail?.card?.source
            RemoteState.CreatorSheet -> creator?.source
            is RemoteState.Reader -> reader?.book?.source
            else -> comicReader?.book?.source
        }
        if (shown != null && platformLocks.isLocked(shown)) leaveOverlays()
    }

    internal fun isFeedLayoutMode(source: Mode = mode): Boolean = isFeedLayoutMode(source, modeInfo(source))

    /** Whether [card] opens in the text reader. A feed-layout plugin's own article page is for touch; a TV reads there too (#1832). */
    internal fun readsAsBook(card: MediaCard): Boolean =
        isReadableSource(card.source, modeInfo(card.source)) && !card.isVideoContentKind() && !isComicMode(card.source) &&
            !(touchRouting && isFeedLayoutMode(card.source))

    /** A video of 小红书, Instagram or 推特 on a phone (#1484): the swipe player is its page, so it has no detail page. */
    internal fun opensAsVideoNote(card: MediaCard): Boolean =
        modeInfo(card.source).let { it.isSocialLayout && phoneCardRouteFor(card, it) == PhoneCardRoute.SHORT_FEED }

    /** A touch tap (iOS `AppRouter.openCard`): anything playable plays at once; the detail page comes from collections or the long-press 「查看详情」. */
    internal fun openCardForPhone(card: MediaCard, list: List<MediaCard> = listOf(card), feedKey: String? = null) {
        if (unlockFirst(card.source) { openCardForPhone(card, list, feedKey) }) return
        if (card.reservationOnly()) {
            showToast("这部短剧还未上线")
            return
        }
        restoreFocusKey = lastFocusKey
        if (isComicMode(card.source) && !card.isUserCard && !card.isDynamicPostCard) {
            return openDetail(card)
        }
        val twitterVideo = swipesTweetVideos(feedKey) && card.isTwitterVideo()
        val videoNote = opensAsVideoNote(card)
        val route = if (twitterVideo || liveJoinsShortFeed(card, list)) PhoneCardRoute.SHORT_FEED else phoneCardRouteFor(card, modeInfo(card.source))
        if (route == PhoneCardRoute.SHORT_FEED || route == PhoneCardRoute.LONG_PLAYER || route == PhoneCardRoute.LIVE_PLAYER) {
            parkBackgroundAudio(card.source)
        }
        when (route) {
            PhoneCardRoute.FOLDER -> openFolder(card)
            PhoneCardRoute.DYNAMIC_POST -> openDynamicPost(card)
            PhoneCardRoute.CREATOR -> openCreator(card)
            PhoneCardRoute.DETAIL -> openDetail(card)
            PhoneCardRoute.READER -> openReader(card)
            PhoneCardRoute.LIVE_PLAYER -> {
                if (!leaveForCard(card)) return
                liveList = liveListFor(card, list)
                playOrigin = card
                play(requestFor(card), live = true)
            }
            PhoneCardRoute.SHORT_FEED -> {
                val cards = list.filterNot {
                    it.reservationOnly() || it.isUserCard || it.isDynamicPostCard || (twitterVideo && !it.isTwitterVideo()) ||
                        (videoNote && !opensAsVideoNote(it))
                }.ifEmpty { listOf(card) }
                playbackQueue = PlaybackQueue(cards, cards.indexOf(card).coerceAtLeast(0), feedKey)
                intent(UiIntent.PlayShort)
                if (card.source != Mode.HONGGUO && card.isShortDrama && opensAtSeriesResume(card)) playDramaAtResume(card) else playQueuedCard()
            }
            PhoneCardRoute.LONG_PLAYER -> {
                if (!leaveForCard(card)) return
                val cards = list.filter { phoneCardRouteFor(it, modeInfo(it.source)) == PhoneCardRoute.LONG_PLAYER }.ifEmpty { listOf(card) }
                playbackQueue = PlaybackQueue(cards, cards.indexOf(card).coerceAtLeast(0), feedKey)
                playOrigin = card
                if (opensAtSeriesResume(card)) playSeriesAtResume(card) else play(requestFor(card), live = false)
                playbackQueue?.let(::loadMoreNearEnd)
            }
        }
    }

    /**
     * A card tapped under the long player (相关视频, 选季): the stage leaves its video for [card] at once
     * (#758). False when [card] is already on its way, so a second tap does not start it over.
     */
    private fun leaveForCard(card: MediaCard): Boolean {
        if (remote !is RemoteState.LongPlayer || playback.session == null) return true
        val next = playback.switchingTo
        if (playback.switching && next?.source == card.source && next.id == card.id) return false
        playback.prepareSwitchTo(card)
        return true
    }

    /** 重试 on a video the long player left its last one for and could not open. */
    internal fun retrySwitch() {
        val card = playback.switchingTo ?: return
        val queue = playbackQueue?.takeIf { card in it.cards }
        openCardForPhone(card, queue?.cards ?: listOf(card), queue?.feedKey)
    }

    /**
     * Whether [card] opens where the core's detail says its series was left: it names no episode, and it
     * says it has several or is a plugin's (懂片帝), whose search and feed cards do not count episodes (#979).
     */
    private fun opensAtSeriesResume(card: MediaCard): Boolean = card.episode == 0 &&
        (card.totalEpisodes > 1 || (card.totalEpisodes == 0 && isPluginSource(card.source)))

    internal fun supportsBatchDownload(source: Mode) = source == Mode.TVBOX || source == Mode.HONGGUO || isPluginSource(source)

    private fun isPluginSource(source: Mode) = source == Mode.DONGPIAN || modeInfo(source).isPlugin

    /** A series card that names no episode resumes where the core's detail says it was left (iOS `startEpisodeIndex == nil`). */
    private fun playSeriesAtResume(card: MediaCard) {
        audioPlayerMinimized = false
        if (remote !is RemoteState.LongPlayer) intent(UiIntent.PlayLong(live = false))
        val c = client ?: return
        resolveJob?.cancel()
        resolveJob = viewModelScope.launch {
            val (req, start) = resumeRequest(c, card)
            ensureActive()
            if (remote !is RemoteState.LongPlayer || playOrigin != card) return@launch
            play(req, live = false, startAtSec = start)
        }
    }

    /** [playSeriesAtResume] in the vertical player, for a plugin's short drama (#1825); 红果's core resumes by itself. */
    private fun playDramaAtResume(card: MediaCard) {
        val c = client ?: return
        playOrigin = card
        playback.prepareSwitch(card)
        resolveJob?.cancel()
        resolveJob = viewModelScope.launch {
            val (req, start) = resumeRequest(c, card)
            ensureActive()
            if (playbackQueue?.current == card) playQueuedCard(start, req)
        }
    }

    /** The episode of [card]'s series the core's detail says it was left at, and where in it. */
    private suspend fun resumeRequest(c: CoreClient, card: MediaCard): Pair<PlayRequest, Int?> {
        val det = runCatching { c.detail(card) }.getOrNull() ?: return requestFor(card) to null
        val route = det.routes.firstOrNull { it.id == det.resumeRouteId } ?: det.routes.firstOrNull()
        val ep = route?.episodes?.firstOrNull { it.index == det.resumeEpisodeIndex }
        val req = PlayRequest(card.source, card.id, routeId = route?.id.orEmpty(), episodeIndex = det.resumeEpisodeIndex, episodeId = ep?.id.orEmpty(), extra = card.extra)
        return req to det.resumePositionSec.takeIf { it > 0 }
    }

    /** Fills in the episodes of [s], a plugin's drama its feed played by the card alone (#1825). */
    internal suspend fun loadDramaEpisodes(s: PlaySession) {
        val c = client ?: return
        val card = playbackQueue?.current?.takeIf { it.source == s.source && it.id == s.id } ?: return
        val det = runCatching { c.detail(card) }.getOrNull() ?: return
        val episodes = det.routes.firstOrNull()?.episodes.orEmpty()
        val playing = episodes.firstOrNull { it.extra["episodeId"] == card.extra["episodeId"] }?.index ?: 0
        if (playback.fillEpisodes(s.sessionId, episodes, playing, det.description)) prefetchNext()
    }

    /** Collect marks the phone UI knows of, by [collectKey]: seeded from the library's shelves, flipped by [toggleCollectCard]. */
    internal val collectedCards = mutableStateMapOf<String, Boolean>()

    internal fun isCardCollected(card: MediaCard): Boolean = collectedCards[collectKey(card)] == true

    /**
     * Collects (追剧, 书架, 收藏) or un-collects [card] in its platform account (iOS `setCollectedRemotely`):
     * the mark flips at once and flips back when the core refuses. A 追剧 card gives up every season it folds (#1920).
     */
    internal fun toggleCollectCard(card: MediaCard) {
        if (card.isFolder) return showToast("文件夹不能收藏，打开后收藏里面的影片")
        val c = client ?: return
        val key = collectKey(card)
        val wanted = collectedCards[key] != true
        collectedCards[key] = wanted
        viewModelScope.launch {
            val ids = if (wanted) listOf(card.id) else card.seasonIds
            runCatching { ids.map { c.interact(InteractRequest(card.source, it, InteractAction.COLLECT, wanted, card.creatorAuthorId)) }.last() }
                .onSuccess { a ->
                    collectedCards[key] = a.collected
                    if (card.source == Mode.RENREN) refreshFeed(Mode.RENREN, "mine")
                    showToast(collectToastFor(card.source, a.collected, card.title))
                }
                .onFailure {
                    if (it is CancellationException) throw it
                    collectedCards[key] = !wanted
                    showError(it)
                }
        }
    }

    /**
     * 关注 or 取消关注 of a MyLive room from its card, which one off the air needs: it never opens a player (#1958).
     * The lists shown say so at once; 关注 is then read again, for its groups count the rooms.
     */
    internal fun followLiveRoom(card: MediaCard, follow: Boolean) {
        val c = client ?: return
        viewModelScope.launch {
            runCatching { c.interact(InteractRequest(Mode.LIVE, card.id, InteractAction.FOLLOW, follow)) }
                .onSuccess { a ->
                    markLiveRoomFollowed(card, a.followed)
                    showToast(actionToast(Mode.LIVE, InteractAction.FOLLOW, a))
                    refreshFeed(Mode.LIVE, LIVE_FOLLOW_CHANNEL)
                }
                .onFailure {
                    if (it is CancellationException) throw it
                    showError(it, prefix = if (follow) "关注失败：" else "取消关注失败：")
                }
        }
    }

    private fun markLiveRoomFollowed(card: MediaCard, followed: Boolean) {
        fun List<MediaCard>.marked() = map {
            if (it.source != Mode.LIVE || it.id != card.id) it else it.copy(extra = JsonObject(it.extra + ("followed" to JsonPrimitive(followed))))
        }
        val followKey = feedKey(Mode.LIVE, LIVE_FOLLOW_CHANNEL)
        feeds.keys.filter { it.startsWith("${Mode.LIVE.id}/") }.forEach { key ->
            val st = feeds[key] ?: return@forEach
            val page = st.load.valueOrNull ?: return@forEach
            val items = if (key == followKey && !followed) page.items.filterNot { it.id == card.id } else page.items.marked()
            feeds[key] = st.copy(load = Load.Ready(page.copy(items = items)))
        }
        val sub = search.submission ?: return
        val found = sub.load.valueOrNull ?: return
        search = search.copy(submission = sub.copy(load = Load.Ready(found.copy(sections = found.sections.map { it.copy(items = it.items.marked()) }))))
    }

    /** 我的, on phones and tablets (#1702). */
    internal val myPage = MyPage(viewModelScope, { client }, { showToast(it) }, { showError(it) }, ::errorOf)

    /** The platforms 我的 switches between: the one being browsed, then those with a whole page of the user's own. */
    internal val myPageModes: List<Mode> get() = (listOf(mode) + MyPageModes.filter { it !in hiddenModes }).distinct()

    /** Shows the list chosen; 观看历史 and 红果's are read again each time, as what was played since belongs in them. */
    internal fun openMyList() {
        val (m, channel) = myPage.mode to myPage.list.channel
        if ((m == Mode.HONGGUO || myPage.list == MyList.HISTORY) && feeds[feedKey(m, channel)]?.load is Load.Ready) refreshFeed(m, channel) else ensureFeed(m, channel)
    }

    /** 全部, 已看完 or 未看完 of 红果's list on show. */
    internal fun setMyStatus(status: String) = loadFeed(Mode.HONGGUO, myPage.list.channel, mapOf("status" to status))

    /** Who is on air changes, so the list shown stays up while it is read again. */
    internal fun openMyPeople(m: Mode, people: MyPeople) {
        if (feeds[feedKey(m, people.channel)]?.load is Load.Ready) refreshFeed(m, people.channel) else ensureFeed(m, people.channel)
    }

    /** Someone in 关注 or 粉丝: into their room while they are on air, else their page (#1986). */
    internal fun openPerson(card: MediaCard) {
        val room = card.extra["liveId"]?.jsonPrimitive?.contentOrNull ?: return openCreator(card)
        openCard(MediaCard(card.source, room, "${card.title}的直播", author = card.title, authorId = card.authorId, cover = card.cover, isLive = true))
    }

    internal fun refreshMyPage() {
        myPage.load(myPage.mode)
        val key = feedKey(myPage.mode, myPage.list.channel)
        if (feeds[key]?.load is Load.Ready) refreshFeed(myPage.mode, myPage.list.channel) else openMyList()
    }

    /** Offline downloads, kept current by `download.updated`. */
    internal val downloads = DownloadsStore(viewModelScope, { client }, { showToast(it) })

    /** A drama's finished downloads while one of them plays, so its next episode plays from disk too (#1068). */
    private var offlineDrama: List<DownloadItem>? = null
    /** Offline play that began in 继续观看 streams on after the last downloaded episode, as it did before (#1542). */
    private var offlineStreamsOn = false

    /**
     * Plays a finished download from the core's loopback file server, without asking the platform again. A drama's
     * other finished episodes come along as its episodes, so auto-play and the picker go on offline (#1068). It
     * goes on from [startAtSec], by default where the episode was left (#1542).
     */
    internal fun openDownload(
        item: DownloadItem,
        seekFromEndMs: Long? = null,
        startAtSec: Int = item.positionSec,
        streamsOn: Boolean = false,
    ) {
        val c = client ?: return
        if (item.isComic) {
            openComicReader(MediaCard(item.source, item.id, title = item.title, author = item.author, cover = item.cover), chapterId = item.episodeId)
            return
        }
        val drama = offlineEpisodes(downloads.items, item).takeIf { eps -> eps.size > 1 && eps.any { it.jobId == item.jobId } }
        val card = MediaCard(
            source = item.source,
            id = item.id,
            title = item.title,
            subtitle = item.subtitle,
            author = item.author,
            cover = item.cover,
            isVertical = item.aspect == "9:16",
            episode = item.episodeIndex + 1,
            totalEpisodes = item.totalEpisodes,
        )
        val last = drama == null || drama.last().jobId == item.jobId
        val session = PlaySession(
            sessionId = "",
            source = item.source,
            id = item.id,
            title = item.title,
            subtitle = item.subtitle,
            author = item.author,
            cover = item.cover,
            isVertical = card.isVertical,
            streamUrl = item.fileUrl.ifEmpty { c.downloadFileUrl(item.jobId) },
            streamType = item.streamType,
            episodes = drama?.map { Episode(index = it.episodeIndex, id = it.episodeId, title = "第 ${it.episodeIndex + 1} 集") }.orEmpty(),
            currentEpisodeIndex = item.episodeIndex,
            resumePositionSec = startAtSec,
            skipIntroSec = item.skipIntroSec,
            skipOutroSec = item.skipOutroSec,
            canSetSkip = item.canSetSkip || item.source == Mode.TVBOX, // MyTV downloads from before the core said so
            nextCard = if (streamsOn && last && card.episode < item.totalEpisodes) card.copy(subtitle = "", episode = card.episode + 1) else null,
            danmaku = if (item.danmakuEndpoint.isEmpty()) DanmakuInfo() else DanmakuInfo(true, DanmakuMode.VOD, item.danmakuEndpoint),
        )
        resolveJob?.cancel()
        offlineDrama = drama
        offlineStreamsOn = streamsOn
        playbackQueue = null
        liveList = null
        playOrigin = card
        audioPlayerMinimized = false
        if (remote !is RemoteState.LongPlayer) intent(UiIntent.PlayLong(live = false))
        playback.open(
            session,
            PlayRequest(item.source, item.id, episodeIndex = item.episodeIndex, episodeId = item.episodeId),
            origin = card,
            seekFromEndMs = seekFromEndMs,
        )
    }

    /** Opens [card] of 继续观看, from its file when the episode it was left at is downloaded (#1542). */
    internal fun openHistoryCard(card: MediaCard) {
        val saved = downloads.items.firstOrNull {
            it.phase == DownloadPhase.COMPLETED && it.source == card.source && it.id == card.id && it.episodeIndex == card.episodeIndex
        } ?: return openCard(card)
        if (unlockFirst(card.source) { openHistoryCard(card) }) return
        parkBackgroundAudio(card.source)
        // Downloaded after it was watched online: only the record knows where it was left.
        val recorded = card.progressSec.takeIf { !saved.watched && (card.durationSec == 0 || it < card.durationSec - 15) } ?: 0
        openDownload(saved, startAtSec = saved.positionSec.takeIf { it > 0 } ?: recorded, streamsOn = true)
    }

    private val savingSkip = Mutex()

    /**
     * Keeps how much of the title playing is skipped at either end of every episode (#1542). It holds at once, so that
     * quick steps of a remote add up (#1745), and is saved in the order asked.
     */
    internal fun setSkip(introSec: Int, outroSec: Int) {
        val c = client ?: return
        val s = playback.session ?: return
        val rule = SkipRule(s.id, introSec.coerceAtLeast(0), outroSec.coerceAtLeast(0))
        playback.setSkip(rule.id, rule.introSec, rule.outroSec)
        viewModelScope.launch {
            try {
                savingSkip.withLock { c.setSkip(s.source, rule) }
                // An episode already resolved carries the rule before this one.
                clearPrefetched()
                val on = rule.introSec > 0 || rule.outroSec > 0
                if (on && !settings.skipIntroOutro) updateSettings { it.copy(skipIntroOutro = true) }
                showToast(if (on) "${skipSummary(rule.introSec, rule.outroSec)}，整部剧生效" else "已关闭这部剧的片头片尾跳过")
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                playback.setSkip(s.id, s.skipIntroSec, s.skipOutroSec)
                showError(e)
            }
        }
    }

    /** The latest 「AI 找片」 question on the phone search page and the plugin's answer. */
    internal var aiSearchUi by mutableStateOf<AiSearchUi?>(null)
        private set
    private var aiSearchJob: Job? = null

    /** Asks [mode]'s plugin (`ai_search`) in plain words; a newer question replaces the one in flight. */
    internal fun aiSearch(mode: Mode, prompt: String) {
        val c = client ?: return
        val asked = AiSearchUi(mode, prompt.trim())
        if (asked.prompt.isEmpty()) return
        aiSearchJob?.cancel()
        aiSearchUi = asked
        aiSearchJob = viewModelScope.launch {
            val r = runCatching { c.aiSearch(mode, asked.prompt) }
            if (r.exceptionOrNull() is CancellationException) return@launch
            aiSearchUi = asked.copy(load = r.fold({ Load.Ready(it) }, { Load.Failed(errorOf(it)) }))
        }
    }

    internal fun clearAiSearch() {
        aiSearchJob?.cancel()
        aiSearchUi = null
    }

    /**
     * Before a touch page is pushed: a chain rooted at the tabs starts a new stack, otherwise the covered page's
     * state is saved; then the player or post on screen, to come back to.
     */
    private fun beginPhoneRoute() {
        if (!touchRouting) return
        val root = phoneChainRoot(remote)
        val top = phoneNav.top
        val ui = detail
        val profile = creator
        when {
            root == RemoteState.DetailSheet && top is PhoneRoute.Detail && ui != null -> phoneNav.replaceTop(PhoneRoute.Detail(ui))
            root == RemoteState.CreatorSheet && top is PhoneRoute.Creator && profile != null -> phoneNav.replaceTop(PhoneRoute.Creator(profile))
            else -> phoneNav.clear()
        }
        (coveredShortFeed() ?: coveredLongPlayer())?.let(phoneNav::push)
        if (phoneNav.depth == 0) return
        val post = dynamicPost
        if ((remote as? RemoteState.Modal)?.kind == ModalKind.DYNAMIC_POST && post != null) phoneNav.push(PhoneRoute.DynamicPost(post.card))
    }

    /** The swipe player on screen, to come back to from the author's page about to cover it (#1593). */
    private fun coveredShortFeed(): PhoneRoute.ShortFeed? {
        val base = (remote as? RemoteState.Modal)?.returnTo ?: remote
        val queue = playbackQueue
        if (base !is RemoteState.ShortFeed || queue == null) return null
        val opened = playback.request?.takeIf { it.source == queue.current.source && it.id == queue.current.id }
        return PhoneRoute.ShortFeed(queue, opened, (playback.positionMs() / 1000).toInt())
    }

    /** The long player on screen, to come back to from the page about to cover it (#1715). */
    private fun coveredLongPlayer(): PhoneRoute.LongPlayer? {
        val player = ((remote as? RemoteState.Modal)?.returnTo ?: remote) as? RemoteState.LongPlayer ?: return null
        val card = playOrigin
        val opened = playback.request.takeIf { !playback.switching }
        return PhoneRoute.LongPlayer(
            card, playbackQueue, liveList, opened ?: card?.let(::requestFor) ?: return null, player.live,
            if (opened == null) 0 else (playback.positionMs() / 1000).toInt(),
        )
    }

    /** Back on a stacked touch page shows the page under it; false leaves it to the state machine (back to the tabs). */
    private fun popPhoneRoute(): Boolean {
        if (!touchRouting || (remote != RemoteState.DetailSheet && remote != RemoteState.CreatorSheet)) return false
        if (phoneNav.depth < 2) {
            phoneNav.clear()
            return false
        }
        phoneNav.pop()
        showPhoneRoute()
        return true
    }

    private fun showPhoneRoute() {
        when (val top = phoneNav.top) {
            is PhoneRoute.Detail -> {
                detail = top.ui
                intent(UiIntent.OpenDetail)
                if (top.ui.load !is Load.Ready) fetchDetail(top.ui.card)
            }
            is PhoneRoute.Creator -> {
                creator = top.ui
                intent(UiIntent.OpenCreator)
                ensureCreatorFeed(top.ui)
            }
            is PhoneRoute.DynamicPost -> {
                phoneNav.pop()
                showPhoneRoute()
                openDynamicPost(top.card)
            }
            is PhoneRoute.LongPlayer -> {
                phoneNav.pop()
                if (phoneNav.top == null) remote = RemoteState.BrowseContent else showPhoneRoute()
                playbackQueue = top.queue
                liveList = top.liveList
                playOrigin = top.card
                play(top.request, top.live, top.positionSec.takeIf { it > 0 })
            }
            is PhoneRoute.ShortFeed -> {
                phoneNav.pop()
                if (phoneNav.top == null) remote = RemoteState.BrowseContent else showPhoneRoute()
                playbackQueue = top.queue
                intent(UiIntent.PlayShort)
                if (!playParked()) playQueuedCard(top.positionSec.takeIf { top.request != null }, top.request)
            }
            null -> Unit
        }
    }

    /** `mydouyin://mode/<id>`, `search`, `library` and `settings` (parsed by AppActivity): leaves any overlay for that tab. */
    /** The link the app was started with, opened again once the core has told of its plugins and the default platform (#1998). */
    private var linkToOpen: DeepLink? = null

    fun openDeepLink(link: DeepLink) {
        linkToOpen = link.takeIf { core != CoreUi.Ready }
        leaveOverlays()
        when (link) {
            is DeepLink.ModeTab -> {
                if (linkToOpen == null && (link.mode in hiddenModes || modes.none { it.id == link.mode })) {
                    showToast("这个平台已隐藏或卸载，可在「设置」里恢复")
                }
                chooseMode(link.mode)
                showPage(Page.FEED)
            }
            DeepLink.Search -> openSearchTab()
            DeepLink.Library -> showPage(Page.HISTORY)
            DeepLink.Settings -> showPage(Page.SETTINGS)
        }
    }

    internal var playOrigin by mutableStateOf<MediaCard?>(null)
        @JvmName("setPlayOrigin") internal set

    fun openDetail(card: MediaCard) {
        if (unlockFirst(card.source) { openDetail(card) }) return
        // Dynamic posts and photo notes have no episodes to play: open the post sheet directly (#1100, #1134).
        // Feed-layout plugins (MyZhihu) render pins/answers/articles inside the Zhihu detail screen instead.
        if (card.isDynamicPostCard && !isFeedLayoutMode(card.source)) return openDynamicPost(card)
        if (card.isFolder) return openFolder(card)
        if (touchRouting && opensAsVideoNote(card)) return openCardForPhone(card)
        when (phoneChainRoot(remote)) {
            RemoteState.CreatorSheet -> tvFolderDetailKey = lastFocusKey.takeIf { !touchRouting && creator?.folder != null }
            RemoteState.DetailSheet -> Unit
            else -> tvFolderDetailKey = null
        }
        beginPhoneRoute()
        val ui = DetailUi(card)
        detail = ui
        if (touchRouting) phoneNav.push(PhoneRoute.Detail(ui))
        intent(UiIntent.OpenDetail)
        fetchDetail(card, refresh = card.source == Mode.FANQIE)
    }

    /** Forces a live upstream reload of the open detail page's metadata and catalog (#1319). */
    fun refreshDetail() {
        val d = detail ?: return
        detail = d.copy(load = Load.Loading)
        fetchDetail(d.card, refresh = true)
    }

    fun openDynamicPost(card: MediaCard) {
        if (unlockFirst(card.source) { openDynamicPost(card) }) return
        postJob?.cancel()
        dynamicPost = DynamicPostUi(card)
        intent(UiIntent.OpenModal(ModalKind.DYNAMIC_POST))
        val c = client ?: return
        if (card.isPhotoNote) return loadPhotoNote(c, card)
        val opusId = card.extra["opusId"] ?: return
        val ref = buildJsonObject {
            put("opusId", opusId)
            card.extra["cvid"]?.let { put("cvid", it) }
        }
        postJob = viewModelScope.launch {
            val body = runCatching {
                withContext(Dispatchers.Default) { c.detail(card.copy(extra = ref)).postBody }
            }.getOrNull() ?: return@launch
            val current = dynamicPost ?: return@launch
            if (body.blocks.isEmpty()) return@launch
            dynamicPost = current.copy(
                body = body,
                selectedImageIndex = current.selectedImageIndex.coerceIn(0, body.images.lastIndex.coerceAtLeast(0)),
                fullscreenImage = current.fullscreenImage && body.images.isNotEmpty(),
            )
        }
    }

    /**
     * A photo note's pictures, text, author and counts are its detail's (#1100): the post body, and
     * the detail card over the tapped one, so the author row and counts fill in.
     */
    private fun loadPhotoNote(c: CoreClient, card: MediaCard) {
        postJob = viewModelScope.launch {
            val det = runCatching { withContext(Dispatchers.Default) { c.detail(card) } }
                .onFailure { if (it is CancellationException) throw it }
                .getOrElse { e ->
                    if (dynamicPost?.card == card) showToast("加载笔记失败：${e.message.orEmpty()}", ToastLevel.ERROR)
                    return@launch
                }
            val current = dynamicPost?.takeIf { it.card == card } ?: return@launch
            val body = det.postBody?.takeIf { it.blocks.isNotEmpty() }
            val shown = det.card?.let { it.copy(source = card.source, id = card.id, extra = JsonObject(card.extra + it.extra)) } ?: card
            dynamicPost = current.copy(
                card = shown,
                body = body ?: current.body,
                selectedImageIndex = current.selectedImageIndex.coerceIn(0, (body?.images?.lastIndex ?: 0).coerceAtLeast(0)),
                tags = det.tags,
                actions = noteActions(det, shown),
            )
        }
    }

    /** The bar of a photo note, which has no play session to bring one. The core takes a like wherever it takes a collect. */
    private fun noteActions(det: Detail, card: MediaCard): PlayActions {
        fun count(key: String) = card.extra[key]?.jsonPrimitive?.longOrNull ?: 0L
        return PlayActions(
            canLike = det.canCollect, liked = card.extra["liked"]?.jsonPrimitive?.booleanOrNull == true, likeCount = count("likeCount"),
            canCollect = det.canCollect, collected = det.collected, favoriteCount = count("collectCount"),
            canFollow = det.canFollow, followed = det.followed, commentCount = count("commentCount"),
        )
    }

    /** Likes or collects the open photo note, or follows its author: shown at once, put back if the site refuses (#1484). */
    internal fun interactWithNote(action: InteractAction) {
        val ui = dynamicPost ?: return
        val c = client ?: return
        val before = ui.actions
        val target = before.stateOf(action)?.not() ?: return
        val shown = before.toggled(action, target) ?: return
        dynamicPost = ui.copy(actions = shown)
        showToast(actionToast(ui.card.source, action, shown))
        // A later tap on the same note owns what shows; its own answer settles it.
        fun settle(actions: PlayActions) {
            val now = dynamicPost ?: return
            if (now.card.source == ui.card.source && now.card.id == ui.card.id && now.actions == shown) dynamicPost = now.copy(actions = actions)
        }
        viewModelScope.launch {
            runCatching { c.interact(InteractRequest(ui.card.source, ui.card.id, action, target, ui.card.authorId)) }
                .onSuccess(::settle)
                .onFailure { e ->
                    if (e is CancellationException) throw e
                    settle(before)
                    showError(e, prefix = actionToast(ui.card.source, action, shown).removePrefix("已") + "失败：")
                }
        }
    }

    fun selectDynamicPostImage(index: Int, total: Int) {
        val cur = dynamicPost ?: return
        if (total <= 0) return
        dynamicPost = cur.copy(selectedImageIndex = index.coerceIn(0, total - 1))
    }

    fun stepDynamicPostImage(delta: Int, total: Int) {
        val cur = dynamicPost ?: return
        if (total <= 1) return
        val next = (cur.selectedImageIndex + delta).coerceIn(0, total - 1)
        if (next != cur.selectedImageIndex) {
            dynamicPost = cur.copy(selectedImageIndex = next)
        }
    }

    fun setDynamicPostFullscreen(fullscreen: Boolean) {
        val cur = dynamicPost ?: return
        if (cur.fullscreenImage != fullscreen) {
            dynamicPost = cur.copy(fullscreenImage = fullscreen)
        }
    }

    fun closeDynamicPost() {
        dynamicPost = null
        if ((remote as? RemoteState.Modal)?.kind == ModalKind.DYNAMIC_POST) {
            intent(UiIntent.CloseModal)
        }
    }

    fun openDynamicLinkedVideo(bvid: String, title: String = "", cover: String = "") {
        val id = bvid.trim()
        if (id.isEmpty()) return
        closeDynamicPost()
        openCard(MediaCard(source = Mode.BILI, id = id, title = title, cover = cover))
    }

    fun openCreator(
        source: Mode,
        authorId: String,
        name: String = "",
        avatar: String = "",
        subtitle: String = "",
        followed: Boolean? = null,
        playingId: String = "",
        authorToken: String = "",
    ) {
        openCreator(
            CreatorUi(
                source = source,
                authorId = authorId.trim(),
                initialName = name,
                initialAvatar = avatar,
                initialSubtitle = subtitle,
                followedOverride = followed,
                playingId = playingId,
                authorToken = authorToken,
                videoWaterfall = touchRouting && source.isTwitter,
            ),
        )
    }

    internal fun openCreator(ui: CreatorUi) {
        if (ui.authorId.isEmpty()) {
            showToast("暂无法打开该作者主页")
            return
        }
        if (unlockFirst(ui.source) { openCreator(ui) }) return
        beginPhoneRoute()
        creator = ui
        if (touchRouting) phoneNav.push(PhoneRoute.Creator(ui))
        intent(UiIntent.OpenCreator)
        ensureCreatorFeed(ui)
    }

    /** 同音乐作品 (#1886): the posts that use [card]'s music, over the video it was opened from. */
    internal fun openMusic(card: MediaCard) {
        val id = card.musicId
        if (!touchRouting || id.isEmpty()) return
        stopFeedListening() // the feed goes on from the track heard, should the viewer come back
        val ui = CreatorUi(card.source, authorId = "", initialName = card.musicTitle, musicId = id, musicVideoId = card.id)
        beginPhoneRoute()
        creator = ui
        phoneNav.push(PhoneRoute.Creator(ui))
        intent(UiIntent.OpenCreator)
        // 最新 or a search left on this music's page does not greet the next visit.
        if (feeds[feedKey(ui.source, ui.channel)]?.filter.isNullOrEmpty()) ensureCreatorFeed(ui) else loadFeed(ui.source, ui.channel, emptyMap())
    }

    /** Folders open over each other on a TV, each with the card it was opened from; phones stack them on [phoneNav]. */
    private var tvFolders: List<Pair<CreatorUi, String?>> = emptyList()
    /** The card a detail sheet was opened from inside the TV's folder: Back returns to it. */
    private var tvFolderDetailKey: String? = null

    /** Lists a folder over the page it was found on, so Back finds the search or 片库 as it was (#1411). */
    private fun openFolder(card: MediaCard) {
        val ui = CreatorUi(card.source, authorId = "", folder = card)
        val inFolder = phoneChainRoot(remote) == RemoteState.CreatorSheet && creator?.folder != null
        beginPhoneRoute()
        if (touchRouting) phoneNav.push(PhoneRoute.Creator(ui))
        else tvFolders = (if (inFolder) tvFolders else emptyList()) + (ui to lastFocusKey)
        creator = ui
        restoreFocusKey = null
        intent(UiIntent.OpenCreator)
        ensureCreatorFeed(ui)
    }

    /** Back on a TV: from a film to the folder it is in, and from a folder to the one around it. */
    private fun tvFolderBack(): Boolean {
        if (touchRouting) return false
        if (remote == RemoteState.DetailSheet && tvFolderDetailKey != null) {
            restoreFocusKey = tvFolderDetailKey
            tvFolderDetailKey = null
            intent(UiIntent.OpenCreator)
            return true
        }
        if (remote != RemoteState.CreatorSheet || creator?.folder == null) return false
        val from = tvFolders.lastOrNull()?.second
        tvFolders = tvFolders.dropLast(1)
        restoreFocusKey = from
        val parent = tvFolders.lastOrNull()?.first ?: return false
        creator = parent
        ensureCreatorFeed(parent)
        return true
    }

    /** An author has one feed: one that opened at another video than [ui] is read again. */
    internal fun ensureCreatorFeed(ui: CreatorUi) {
        val at = feeds[feedKey(ui.source, ui.channel)]?.filter?.get("at").orEmpty()
        if (at == ui.playingId) ensureFeed(ui.source, ui.channel, ui.filter) else loadFeed(ui.source, ui.channel, ui.filter)
    }

    /** Plays [card] immediately from a context menu action, bypassing the detail sheet when possible. */
    fun playCardImmediately(card: MediaCard, list: List<MediaCard> = listOf(card), feedKey: String? = null) {
        if (!touchRouting && card.hongguoUpcoming) return hongguoReservations.open(card)
        if (card.reservationOnly()) {
            showToast("这部短剧还未上线")
            return
        }
        restoreFocusKey = lastFocusKey
        when {
            card.isFolder -> openFolder(card)
            card.isUserCard -> openCreator(card)
            isComicMode(card.source) -> openComicReader(card)
            readsAsBook(card) -> openReader(card)
            isFeedLayoutMode(card.source) && !card.isVideoContentKind() -> openDetail(card)
            touchRouting && opensAsVideoNote(card) -> openCard(card, list, feedKey)
            openActionFor(card) == OpenAction.DETAIL -> {
                playOrigin = card
                play(requestFor(card), live = card.isLive)
            }
            else -> openCard(card, list, feedKey)
        }
    }

    /** Opens the detail sheet for the item currently playing in ShortFeed or LongPlayer (#466). */
    fun openCurrentPlayerDetail() {
        val card = currentPlayerCard() ?: return
        // A player opened from this title's detail page goes back to it rather than stacking a second copy (#1009).
        val shown = detail?.card
        val fromDetail = (remote as? RemoteState.ShortFeed)?.returnTo ?: (remote as? RemoteState.LongPlayer)?.returnTo
        if (touchRouting && fromDetail == RemoteState.DetailSheet && shown?.source == card.source && shown.id == card.id) {
            return intent(UiIntent.ClosePlayer)
        }
        openDetail(card)
    }

    internal fun currentPlayerCard(): MediaCard? {
        val origin = playbackQueue?.current ?: playOrigin
        val s = playback.session
        return when {
            origin != null && (s == null || (origin.source == s.source && origin.id == s.id)) -> origin
            s != null -> MediaCard(
                source = s.source,
                id = s.id,
                title = s.title,
                subtitle = s.subtitle,
                author = s.author,
                authorId = s.authorId,
                cover = s.cover,
                isLive = s.isLive,
                isVertical = s.isVertical,
                totalEpisodes = s.episodes.size,
            )
            else -> origin
        }
    }

    /** Closes any active context menu/player and opens ModePickerOverlay (#466). */
    fun openModePickerFromContextMenu() {
        intent(UiIntent.OpenModePicker)
    }

    /** Dismisses ContextMenuModal, or the reminder of a reserved drama, without emitting a conflicting focus restore before navigating away. */
    internal fun dismissContextMenuForAction() {
        val m = remote as? RemoteState.Modal ?: return
        if (m.kind == ModalKind.CONTEXT_MENU || m.kind == ModalKind.HONGGUO_RELEASE) {
            remote = m.returnTo
        }
    }

    /** Refreshes the active browse/history/search/creator list (#466). */
    fun refreshCurrentBrowseList() {
        if (page == Page.FEED) {
            currentChannel()?.takeUnless { it.kind == ChannelKind.SOURCES || it.kind == ChannelKind.DISK }?.let {
                browseRefreshGeneration++
            }
        }
        when {
            remote == RemoteState.DetailSheet -> detail?.card?.let(::fetchDetail)
            remote == RemoteState.CreatorSheet -> reloadCreator()
            page == Page.HISTORY -> refreshHistory()
            page == Page.SEARCH -> if (search.submission != null) retrySearch() else loadSuggest(immediate = true)
            page == Page.COMPANION -> viewModelScope.launch { refreshCompanion() }
            page == Page.FEED -> when (val tab = currentChannel()) {
                null -> loadChannels(mode)
                else -> when (tab.kind) {
                    ChannelKind.SOURCES -> refreshSources()
                    ChannelKind.DISK -> if (disk != null) listDisk() else refreshSources()
                    ChannelKind.LIVE -> if (mode == Mode.TVBOX) refreshLiveGroups() else reloadFeed()
                    else -> reloadFeed()
                }
            }
            else -> Unit
        }
    }

    fun openCreator(card: MediaCard) {
        openCreator(
            source = creatorModeOf(card.source, card.id),
            authorId = card.creatorAuthorId,
            name = if (card.isUserCard) card.title.ifEmpty { card.author } else card.author.ifEmpty { card.title },
            avatar = card.authorAvatarUrl,
            subtitle = if (card.isUserCard) card.subtitle else "",
            followed = card.extra["followed"]?.jsonPrimitive?.booleanOrNull,
            authorToken = card.authorToken,
        )
    }

    /** The room of someone on mic in the one playing, or their page when they are on air nowhere (#1973). */
    internal fun openLiveGuest(guest: LiveGuest) {
        val source = playback.session?.source ?: return
        if (guest.id.isEmpty()) return openCreator(source, guest.authorId, guest.name, guest.avatar)
        openCard(MediaCard(source, guest.id, "${guest.name}的直播间", author = guest.name, authorId = guest.authorId, cover = guest.avatar, isLive = true))
    }

    /** The account an @某人 in a signature names. */
    internal fun openCreator(source: Mode, mention: CommentSegment) =
        openCreator(source, mention.authorId, mention.text.removePrefix("@").trim())

    fun openCurrentPlayerCreator() {
        playerCreator()?.let(::openCreator)
    }

    /** The page of the author of what plays. */
    internal fun playerCreator(): CreatorUi? {
        val s = playback.session
        val card = playbackQueue?.current ?: playOrigin
        val source = s?.source ?: card?.source ?: return null
        val authorId = s?.let(::authorIdOf).orEmpty().ifEmpty { card?.creatorAuthorId.orEmpty() }
        val name = s?.author?.ifEmpty { null } ?: card?.author.orEmpty()
        val avatar = s?.authorAvatar?.ifEmpty { null } ?: card?.authorAvatarUrl.orEmpty()
        val authorToken = s?.authorToken?.ifEmpty { null } ?: card?.authorToken.orEmpty()
        // On phones 抖音's page opens at the video (#1399). A live room, a 合集 card and a 私信 video
        // (live:, mix:, dmvideo:) are not among the author's works.
        val videoId = s?.takeIf { touchRouting && source == Mode.DOUYIN }?.let(::commentTargetId).orEmpty()
        // A MyLive room's own id is not its host's; 关注 there keeps the room in MyLive, not the account's follow.
        val host = creatorModeOf(source, s?.id ?: card?.id.orEmpty())
        return CreatorUi(
            host, authorId.trim(), name, avatar, followedOverride = s?.actions?.followed?.takeIf { host == source }, playingId = videoId.takeUnless { ':' in it }.orEmpty(),
            authorToken = authorToken, videoWaterfall = touchRouting && source.isTwitter,
        )
    }

    fun reloadCreator() {
        val ui = creator ?: return
        loadFeed(ui.source, ui.channel, ui.filter)
    }

    /** The button of [footer], under the works of [ui]. */
    internal fun onWorksFooter(ui: CreatorUi, footer: WorksFooter) {
        val more = { loadMore(ui.source, ui.channel) }
        when {
            footer.reloads -> reloadCreator()
            footer.verify != null -> startVerification(ui.source, footer.verify, more)
            else -> more()
        }
    }

    /** Asks again for what [section] did not get. */
    internal fun retrySearch(section: SearchSection) {
        if (section.nextCursor.isEmpty() || section.errorCode == "cursor_expired") retrySearch() else loadMoreSearch(section, retry = true)
    }

    /** 看最新: the works from the newest, on a page that opened at a video. */
    internal fun showNewestWorks() {
        val ui = creator?.copy(playingId = "") ?: return
        creator = ui
        if (phoneNav.top is PhoneRoute.Creator) phoneNav.replaceTop(PhoneRoute.Creator(ui))
        reloadCreator()
    }

    /** The [FeedPage.prevCursor] being read. */
    private var newerWorksCursor = ""

    /** Puts one batch of the works newer than the first shown above it. A failure is told, and waits for the next scroll up. */
    internal fun loadNewerWorks() {
        val c = client ?: return
        val ui = creator ?: return
        val key = feedKey(ui.source, ui.channel)
        val shown = feeds[key]?.load?.valueOrNull ?: return
        val cursor = shown.prevCursor
        if (cursor.isEmpty() || cursor == newerWorksCursor) return
        newerWorksCursor = cursor
        viewModelScope.launch {
            var fetched = runCatching { c.feed(ui.source, ui.channel, cursor) }
            if (fetched.exceptionOrNull().isCursorExpired()) {
                // Trimmed in the background, as [loadMore]'s: the first work shown finds the way up again.
                fetched = runCatching {
                    val again = c.feed(ui.source, ui.channel, filter = mapOf("at" to shown.items.first().id))
                    if (again.prevCursor.isEmpty()) throw fetched.exceptionOrNull()!!
                    c.feed(ui.source, ui.channel, again.prevCursor)
                }
            }
            if (newerWorksCursor == cursor) newerWorksCursor = ""
            val newer = fetched.getOrElse { return@launch showError(it) }
            val current = feeds[key] ?: return@launch
            // 看最新 or another video may have started the list over.
            val page = current.load.valueOrNull?.takeIf { it.prevCursor == cursor } ?: return@launch
            feeds[key] = current.copy(load = Load.Ready(page.copy(items = newer.items.filterNot { n -> page.items.any { it.id == n.id } } + page.items, prevCursor = newer.prevCursor)))
        }
    }

    fun toggleCreatorFollow() {
        val ui = creator ?: return
        if (ui.followBusy) return
        val c = client ?: return
        val key = feedKey(ui.source, ui.channel)
        val heroFollowed = feeds[key]?.load?.valueOrNull?.hero?.extra?.get("followed")?.jsonPrimitive?.booleanOrNull
        val currentlyFollowed = ui.followedOverride ?: heroFollowed ?: false
        val target = !currentlyFollowed
        creator = ui.copy(followBusy = true)
        viewModelScope.launch {
            runCatching { c.interact(InteractRequest(ui.source, "user:${ui.authorId}", InteractAction.FOLLOW, target, ui.authorId)) }
                .onSuccess { a ->
                    if (creator?.authorId == ui.authorId && creator?.source == ui.source) {
                        creator = creator?.copy(followedOverride = a.followed, followBusy = false)
                    }
                    feeds[key]?.let { st ->
                        val page = st.load.valueOrNull
                        val hero = page?.hero
                        if (hero != null) {
                            val nextExtra = buildJsonObject {
                                hero.extra.forEach { (k, v) -> put(k, v) }
                                put("followed", a.followed)
                            }
                            feeds[key] = st.copy(load = Load.Ready(page.copy(hero = hero.copy(extra = nextExtra))))
                        }
                    }
                    if (ui.source == Mode.DOUYIN) {
                        feeds.remove(feedKey(Mode.DOUYIN, "mine"))
                    }
                    // The drama its 出品方 was opened from says so as well on the way back.
                    detail?.let { d ->
                        val det = d.load.valueOrNull
                        if (det?.card?.producer?.authorId == ui.authorId) detail = d.copy(load = Load.Ready(det.copy(followed = a.followed)))
                    }
                    showToast(actionToast(ui.source, InteractAction.FOLLOW, a))
                }
                .onFailure { e ->
                    if (creator?.authorId == ui.authorId && creator?.source == ui.source) {
                        creator = creator?.copy(followBusy = false)
                    }
                    showError(e)
                }
        }
    }

    internal fun fetchDetail(card: MediaCard, refresh: Boolean = false) {
        val c = client ?: return
        viewModelScope.launch {
            val r = runCatching { c.detail(card, refresh = refresh) }
            val d = detail ?: return@launch
            if (d.card != card) return@launch
            detail = r.fold(
                { det ->
                    val routeId = det.resumeRouteId.ifEmpty { det.routes.firstOrNull()?.id.orEmpty() }
                    d.copy(load = Load.Ready(det), routeId = routeId, group = initialDetailGroup(det, routeId))
                },
                { d.copy(load = Load.Failed(errorOf(it))) },
            )
        }
    }

    /** Marks in the detail page's 选集 the episodes [s] saw played through (#773). */
    private fun syncDetailWatched(s: PlaySession) {
        val d = detail ?: return
        val det = d.load.valueOrNull ?: return
        val card = det.card ?: d.card
        if (card.source != s.source || card.id != s.id) return
        val ids = s.watchedEpisodeIds
        if (ids.isEmpty()) return
        detail = d.copy(load = Load.Ready(det.copy(routes = det.routes.map { it.copy(episodes = it.episodes.withWatched(ids)) })))
    }

    /** Puts the episode [s] was left at on its short drama's feed cards, which 刷剧 plays on from after a full player (#1654). */
    private fun syncFeedEpisode(s: PlaySession) {
        if (!s.isShortDrama || s.episodes.size < 2) return
        feeds.entries.toList().forEach { (key, st) ->
            val page = st.load.valueOrNull ?: return@forEach
            if (page.items.none { it.source == s.source && it.id == s.id }) return@forEach
            val items = page.items.map { if (it.source == s.source && it.id == s.id) it.copy(episode = s.currentEpisodeIndex + 1) else it }
            feeds[key] = st.copy(load = Load.Ready(page.copy(items = items)))
        }
    }

    private var sourceJob: Job? = null

    /** Opens the title of the detail page on another site. One that fails leaves the page as it was (#1411). */
    fun selectSource(source: MediaSource) {
        val c = client ?: return
        val d = detail ?: return
        val shown = d.load.valueOrNull ?: return
        if (source.id == d.openingSource || source.active && shown.routes.isNotEmpty()) return
        detail = d.copy(openingSource = source.id)
        sourceJob?.cancel()
        sourceJob = viewModelScope.launch {
            val r = runCatching { c.detail(MediaCard(d.card.source, source.id)) }
            ensureActive()
            val now = detail?.takeIf { it.card == d.card && it.openingSource == source.id } ?: return@launch
            r.onSuccess { det ->
                // The core forgets a title's sites after a while; the page still knows them.
                val sources = det.sources.ifEmpty { shown.sources.map { it.copy(active = it.id == source.id) } }
                val routeId = det.resumeRouteId.ifEmpty { det.routes.firstOrNull()?.id.orEmpty() }
                detail = now.copy(
                    load = Load.Ready(det.copy(sources = sources)), routeId = routeId,
                    group = initialDetailGroup(det, routeId), openingSource = "",
                )
            }.onFailure {
                detail = now.copy(openingSource = "")
                showToast("「${source.name}」打不开：${errorOf(it).message}", ToastLevel.ERROR)
            }
        }
    }

    fun selectRoute(routeId: String) { detail = detail?.copy(routeId = routeId, group = 0) }
    fun selectEpisodeGroup(group: Int) { detail = detail?.copy(group = group) }

    /** [routeId] picks a list shown outside the 线路 chips, as Bili's 合集 section (#699). */
    fun playFromDetail(episodeIndex: Int, resume: Boolean, routeId: String = detail?.routeId.orEmpty()) {
        val d = detail ?: return
        val det = d.load.valueOrNull ?: return
        val route = det.routes.firstOrNull { it.id == routeId } ?: det.routes.firstOrNull()
        val ep = route?.episodes?.firstOrNull { it.index == episodeIndex }
        val card = det.card ?: d.card
        if (isComicMode(card.source)) {
            return openComicReader(
                book = card,
                chapterId = if (resume) "" else ep?.id.orEmpty(),
                routeId = route?.id.orEmpty(),
                routes = det.routes,
            )
        }
        if (readsAsBook(card)) return openReader(card, if (resume) "" else ep?.id.orEmpty())
        if (isFeedLayoutMode(card.source) && !card.isVideoContentKind()) return
        playOrigin = card
        val req = PlayRequest(card.source, card.id, routeId = route?.id.orEmpty(), episodeIndex = episodeIndex, episodeId = ep?.id.orEmpty(), extra = card.extra)
        val start = when {
            !resume -> 0
            card.source == Mode.HONGGUO -> null
            else -> det.resumePositionSec
        }
        playCardEpisode(card, req, start)
    }

    /**
     * Plays [request], an episode of [card] named by a detail page or a handoff. A short drama plays in the vertical
     * player it opens in from the tabs (#1009), which has its next episode loaded and keeps the controls away as it
     * goes on (#1989); anything else in the long player.
     */
    internal fun playCardEpisode(card: MediaCard, request: PlayRequest, startAtSec: Int?) {
        if (unlockFirst(card.source) { playCardEpisode(card, request, startAtSec) }) return
        if (card.isShortDrama) {
            parkBackgroundAudio(card.source)
            playbackQueue = PlaybackQueue(listOf(card), 0, null)
            intent(UiIntent.PlayShort)
            return playQueuedCard(startAtSec, request.withDecodableQuality())
        }
        play(request, live = card.isLive, startAtSec = startAtSec)
    }

    fun toggleDetailAction(action: InteractAction) {
        val d = detail ?: return
        val det = d.load.valueOrNull ?: return
        val card = det.card ?: d.card
        val target = when (action) {
            InteractAction.COLLECT -> !det.collected
            InteractAction.FOLLOW -> !det.followed
            else -> true
        }
        val c = client ?: return
        viewModelScope.launch {
            runCatching { c.interact(InteractRequest(card.source, card.id, action, target, card.authorId)) }
                .onSuccess { a ->
                    detail = detail?.copy(load = Load.Ready(det.copy(collected = a.collected, followed = a.followed)))
                    if (card.source == Mode.FANQIE) {
                        invalidateFanqieShelves()
                    } else if (card.source == Mode.XIMALAYA || card.source == Mode.WEREAD || isComicMode(card.source)) {
                        invalidateMode(card.source)
                    }
                    if (card.source == Mode.RENREN) refreshFeed(Mode.RENREN, "mine")
                    if (card.source == Mode.YOUTUBE && action == InteractAction.COLLECT) {
                        feeds.remove(feedKey(Mode.YOUTUBE, "library"))
                        showToast(actionToast(card.source, action, a))
                    }
                }
                .onFailure(::showError)
        }
    }

    /** Phone audio player minimize: returns to browse while keeping background audio alive. */
    var audioPlayerMinimized by mutableStateOf(false)
        private set

    val hasMinimizedAudio: Boolean
        get() = (audioPlayerMinimized && playback.session?.source == Mode.XIMALAYA) || audio.queue?.kind == AudioLaneKind.ALBUM

    fun minimizeAudioPlayer() {
        if (playback.session?.source != Mode.XIMALAYA) {
            onKey(KeyInput(RemoteKey.BACK, KeyPhase.DOWN))
            return
        }
        audioPlayerMinimized = true
        remote = RemoteState.BrowseContent
    }

    fun reopenAudioPlayer() {
        // The album on the lane goes back to the full player, where it left off.
        if (audio.queue?.kind == AudioLaneKind.ALBUM) {
            val back = audio.stop() ?: return
            val track = back.queue.current
            playOrigin = track.card
            play(track.request, live = false, startAtSec = (back.positionMs / 1000).toInt())
            return
        }
        val s = playback.session ?: return
        if (s.source != Mode.XIMALAYA) return
        audioPlayerMinimized = false
        if (remote !is RemoteState.LongPlayer) intent(UiIntent.PlayLong(live = false))
    }

    fun stopBackgroundAudio() {
        audioPlayerMinimized = false
        if (audio.queue?.kind == AudioLaneKind.ALBUM) audio.stop()
        // Only Ximalaya: a video playing beside the lane's album stays.
        if (playback.session?.source == Mode.XIMALAYA || playback.session == null) {
            resolveJob?.cancel()
            playback.close()
        }
    }

    /**
     * Something other than Ximalaya ([next]) is about to take [playback]: on a phone, an album left
     * playing behind the tabs moves to the audio lane, paused where it was, and stays in the orb
     * (iOS: a video pauses the background audio, it does not end it).
     */
    private fun parkBackgroundAudio(next: Mode?) {
        if (!touchRouting || !audioPlayerMinimized || next == Mode.XIMALAYA) return
        val s = playback.session ?: return
        val r = playback.request ?: return
        if (s.source != Mode.XIMALAYA) return
        audio.park(albumQueue(s, r, audioOrigin, sessionCoverUrl(s)), playback.positionMs(), display = s)
    }

    /** Resolves a lane track, taking the session [prefetchNext] already holds for it. */
    private suspend fun resolveForAudio(request: PlayRequest): PlaySession {
        val key = prefetchKey(request)
        prefetched.remove(key)?.let { return it }
        prefetchInFlight.remove(key)?.let { flight -> return withContext(NonCancellable) { flight.await() } }
        val c = checkNotNull(client) { "core stopped" }
        return withContext(Dispatchers.IO) { c.play(request) }
    }

    /** Resolves [request] and opens it; the player layer shows right away with a spinner. */
    fun play(request: PlayRequest, live: Boolean, startAtSec: Int? = null) {
        if (unlockFirst(request.source) { play(request, live, startAtSec) }) return
        parkBackgroundAudio(request.source)
        if (audio.queue?.kind == AudioLaneKind.FEED) audio.stop()
        audioPlayerMinimized = false
        if (remote !is RemoteState.LongPlayer) intent(UiIntent.PlayLong(live))
        resolve(if (live) request else request.withDecodableQuality(), startAtSec)
    }

    /** The core moved a MyTV title off a dead line (#1411): its next episodes start on the one that opened. */
    private fun PlayRequest.onOpenedRoute(s: PlaySession): PlayRequest {
        val opened = s.routes.firstOrNull { it.active }?.id ?: return this
        if (source != Mode.TVBOX || s.isLive || opened == routeId) return this
        return copy(routeId = opened, episodeIndex = s.currentEpisodeIndex, episodeId = "")
    }

    private fun stepDownKey(r: PlayRequest) = "${r.source.id}|${r.id}"

    /** A title that stepped down starts there when played again, unless another quality is asked for. */
    private fun PlayRequest.withDecodableQuality(): PlayRequest {
        val down = stepDowns[stepDownKey(this)] ?: return this
        return if (quality.isEmpty() || quality == down.asked) copy(quality = down.plays) else this
    }

    /** The quality [r] was asked for in, before any step down of its title. */
    private fun askedQuality(r: PlayRequest): String =
        stepDowns[stepDownKey(r)]?.takeIf { it.plays == r.quality }?.asked ?: r.quality

    /**
     * Plays the title on at a lower resolution after its stream failed to decode twice (#763), or
     * once when it is beyond every decoder (#930). Only this title: the next may well decode (#1546).
     */
    internal fun onVodDecodeFailure(failedLines: Int? = null): Boolean {
        val s = playback.session ?: return false
        val r = playback.request ?: return false
        val next = lowerResolutionQuality(s.qualities, failedLines) ?: return false
        stepDowns[stepDownKey(r)] = StepDown(asked = askedQuality(r), plays = next.id)
        val resumeSec = (playback.positionMs() / 1000).toInt()
        showToast("当前画质无法解码，已切换至${next.label}")
        playback.prepareSwitch(playOrigin)
        resolve(r.copy(quality = next.id), resumeSec)
        return true
    }

    /** The lines of the plugin episode [failedLinesOf] that would not play on past [failedLinesAtMs]. */
    private val failedLines = HashSet<String>()
    private var failedLinesOf = ""
    private var failedLinesAtMs = 0L

    /** The line after the one playing that has not failed here yet, as the desktop's 自动换线路, or null. */
    private fun nextPluginLine(s: PlaySession, positionMs: Long): QualityOption? {
        if (!isPluginSource(s.source)) return null
        val episode = "${s.source.id}|${s.id}|${s.currentEpisodeIndex}"
        // Played on for a while since: what fails now is something new. A line opens at the whole second before.
        if (episode != failedLinesOf || abs(positionMs - failedLinesAtMs) > LINE_PLAYED_MS) failedLines.clear()
        failedLinesOf = episode
        failedLinesAtMs = positionMs
        val at = s.qualities.indexOfFirst { it.active }
        s.qualities.getOrNull(at)?.let { failedLines += it.id }
        // The plugin may open another line than this one: it has had its turn all the same.
        return (s.qualities.drop(at + 1) + s.qualities.take(at + 1)).firstOrNull { it.id !in failedLines }?.also { failedLines += it.id }
    }

    /**
     * Opens an on-demand title that broke or stands still at [positionMs] again from there: resolved anew, as its
     * address may be dead though its line is not (#1127, #1752), or with [nextLine] on the plugin's next one.
     */
    internal fun onVodStreamError(positionMs: Long, nextLine: Boolean): Boolean {
        val s = playback.session ?: return false
        val r = playback.request ?: return false
        val line = if (nextLine) nextPluginLine(s, positionMs) ?: return false else null
        val paused = playback.player?.playWhenReady == false && playback.error == null
        val resumeSec = (positionMs.coerceAtLeast(0L) / 1000L).toInt()
        val onOpened = { _: PlaySession -> if (paused) playback.playWhenReady(false) }
        val request = if (line == null) r else r.copy(quality = line.id)
        playback.prepareSwitch(playOrigin)
        // A line asked for by name is the only one tried. Left to choose, the plugin goes through them all.
        val anyLine = request.copy(routeId = "", quality = "").takeIf { isPluginSource(r.source) && it != request }
        resolve(request, resumeSec, onOpened = onOpened, onFailed = anyLine?.let { { resolve(it, resumeSec, onOpened = onOpened) } })
        if (line != null) showToast("当前线路播放中断，正在切换到「${line.label}」")
        return true
    }

    private fun resolve(
        request: PlayRequest,
        startAtSec: Int? = null,
        seekFromEndMs: Long? = null,
        errorPrefix: String = "",
        onOpened: ((PlaySession) -> Unit)? = null,
        /** Takes over from showing why the core could not resolve [request]. */
        onFailed: (() -> Unit)? = null,
        beforeOpen: (() -> Unit)? = null,
    ) {
        val c = client ?: return
        episodeSwitch.resolving(request)
        offlineDrama = null
        stopReaderAudio()
        resolveJob?.cancel()
        resolveJob = viewModelScope.launch {
            if (request.source == Mode.HONGGUO) playback.lastReport?.join()
            val key = prefetchKey(request)
            var pending = prefetched.remove(key)
            try {
                if (pending == null) {
                    // Removing a flight transfers its sole close/open responsibility to this job.
                    val flight = prefetchInFlight.remove(key)
                    if (flight != null) {
                        pending = withContext(NonCancellable) { flight.await() }
                    } else {
                        // Capture the result before dispatching back to a possibly cancelled UI job.
                        withContext(Dispatchers.IO) { pending = c.play(request) }
                    }
                }
                ensureActive()
            } catch (e: CancellationException) {
                pending?.let { closeCorePlayAsync(it.sessionId) }
                throw e
            } catch (e: Exception) {
                ensureActive()
                val code = if (e is CoreException) "HTTP_${e.status}" else e.javaClass.simpleName
                playback.diagnostics.record("play_resolve $code")
                val detail = errorOf(e)
                if (detail.code == "need_verify" && detail.verify != null) {
                    startVerificationWithDismiss(
                        request.source,
                        detail.verify,
                        onDismiss = {
                            playback.failSwitch(detail.message)
                            if (playback.session == null) intent(UiIntent.ClosePlayer)
                        },
                    ) {
                        resolve(request, startAtSec, seekFromEndMs, errorPrefix, onOpened, onFailed, beforeOpen)
                    }
                    return@launch
                }
                if (onFailed != null) return@launch onFailed()
                showError(e, errorPrefix)
                playback.failSwitch(detail.message)
                if (playback.session == null) intent(UiIntent.ClosePlayer)
                return@launch
            }
            if (inShortFeed) beforeOpen?.invoke()
            val opened = checkNotNull(pending)
            onSessionResolved(opened, request, startAtSec, seekFromEndMs)
            onOpened?.invoke(opened)
        }
    }

    /**
     * Opens the quality or route called [name] in place of the one playing. The core may take many seconds, and a
     * plugin whose line fails opens another one instead, so both are said: silence read as a tap that did nothing (#1516).
     */
    private fun switchStream(request: PlayRequest, resumeSec: Int?, name: String, took: (PlaySession) -> Boolean) {
        if (client == null) return
        resolve(request, resumeSec, errorPrefix = "没能切换到「$name」：", onOpened = { s ->
            val instead = s.qualities.firstOrNull { it.active }?.label
            if (instead != null && isPluginSource(s.source) && !took(s)) {
                showToast("「$name」暂时放不了，已换到「$instead」", ToastLevel.WARN)
            }
        })
        val notice = ToastUi("正在切换到「$name」…", ToastLevel.INFO, SystemClock.uptimeMillis())
        streamSwitch = notice
        resolveJob?.invokeOnCompletion { if (streamSwitch === notice) streamSwitch = null }
    }

    private fun onSessionResolved(
        s: PlaySession,
        asked: PlayRequest,
        startAtSec: Int?,
        seekFromEndMs: Long? = null,
    ) {
        val request = asked.onOpenedRoute(s)
        if (remote is RemoteState.LongPlayer || inShortFeed) {
            playback.open(s, request, startAtSec, playOrigin, seekFromEndMs)
            (remote as? RemoteState.LongPlayer)?.let { remote = it.copy(rewinds = playback.rewinds) }
            // A short that looped ([onPlaybackEnded]) left its player repeating; each item starts plain.
            // A 图文 post's music goes on under its pictures, which end the post (#1388).
            playback.player?.repeatMode = if (s.photos.isEmpty()) Player.REPEAT_MODE_OFF else Player.REPEAT_MODE_ONE
            if (s.source == Mode.XIMALAYA) audioOrigin = playOrigin
            if (inShortFeed) onShortOpened(s) else resetComments()
        } else {
            closeCorePlayAsync(s.sessionId)
        }
    }

    /** What the swipe feed shows around [s], now playing in it. */
    private fun onShortOpened(s: PlaySession) {
        resetComments()
        if (relatedWorksForId != s.id) {
            relatedWorksJob?.cancel()
            relatedWorks = null
            relatedWorksForId = null
            shortDrawerTab = if (s.episodes.size > 1) ShortDrawerTab.EPISODES else ShortDrawerTab.COMMENTS
        }
        if (s.source == Mode.HONGGUO && relatedWorksForId != s.id) {
            loadRelatedWorks()
        }
        prefetchNext()
        queueAutoplayEpisode()
    }

    fun switchQuality(id: String) {
        val r = playback.request ?: return
        val isLive = playback.session?.isLive == true
        if (isLive) {
            livePreferredQualityBySource[r.source] = id
            resetLiveRecoveryState()
        }
        if (r.source == Mode.DOUYIN) rememberDouyinQuality(id, isLive)
        if (r.source == Mode.HONGGUO && !isLive) rememberHongguoQuality(id)
        // The title follows the pick, not the step down before it (#1278).
        if (!isLive) stepDowns.remove(stepDownKey(r))
        val resumeSec = if (isLive) null else (playback.positionMs() / 1000).toInt()
        val name = playback.session?.qualities?.firstOrNull { it.id == id }?.label?.ifEmpty { id } ?: id
        switchStream(r.copy(quality = id), resumeSec, name) { s -> s.qualities.any { it.active && it.id == id } }
    }

    /**
     * A quality picked in a Hongguo player persists to [TvSettings.hongguoResolution] ("智能" / ""
     * maps to 0), matching Douyin's preference persistence (#1273). Automatic decoder step-downs do
     * not come here, so they never overwrite the preference.
     */
    private fun rememberHongguoQuality(id: String) {
        val target = hongguoResolutionForQuality(id) ?: return
        if (target != settings.hongguoResolution) {
            updateSettings { it.copy(hongguoResolution = target) }
        }
    }

    /**
     * A quality picked in a Douyin player becomes the default for later videos or live rooms, as on
     * the desktop (#835). Automatic step-downs (#763, #930, #1030, live recovery) do not come here,
     * so they never overwrite the preference.
     */
    private fun rememberDouyinQuality(id: String, live: Boolean) {
        val pref = if (id == "智能") "" else id
        when {
            live && pref in DOUYIN_LIVE_QUALITIES && pref != settings.douyinLiveQuality ->
                updateSettings { it.copy(douyinLiveQuality = pref) }
            !live && pref in PREFERRED_QUALITIES && pref != settings.preferredQuality ->
                updateSettings { it.copy(preferredQuality = pref) }
        }
    }

    /** 重试 on the phone audio player's error: asks the core again for the same episode, where it stopped. */
    internal fun retryPlayback() {
        val r = playback.request ?: return
        val resumeSec = (playback.positionMs() / 1000).toInt()
        playback.prepareSwitch(playOrigin)
        resolve(r, resumeSec)
    }

    fun switchAudioQuality(id: String) {
        val r = playback.request ?: return
        val resumeSec = if (playback.session?.isLive == true) null else (playback.positionMs() / 1000).toInt()
        resolve(r.copy(audioQuality = id), resumeSec)
    }

    /** 字幕 in the player: a file beside the stream, or null for none. */
    fun chooseSubtitle(track: SubtitleTrack?) {
        updateSettings { it.copy(subtitlesEnabled = track != null) }
        if (track != null) modePreferences.edit().remove(PREF_EMBEDDED_SUBTITLE).apply()
        playback.selectSubtitle(track)
    }

    /** 字幕 in the player: a track inside the stream, remembered by its label for the next episode (#1610). */
    fun chooseSubtitle(track: EmbeddedSubtitle) {
        updateSettings { it.copy(subtitlesEnabled = true) }
        modePreferences.edit().putString(PREF_EMBEDDED_SUBTITLE, track.label).apply()
        playback.selectEmbeddedSubtitle(track)
    }

    /** Plays a dubbed video's other language from where it is (#758), or switches an embedded ExoPlayer audio track. */
    fun switchAudioTrack(id: String) {
        if (id.startsWith(EMBEDDED_AUDIO_TRACK_PREFIX)) {
            playback.selectEmbeddedAudioTrack(id)
            return
        }
        val r = playback.request ?: return
        resolve(r.copy(audioTrack = id), (playback.positionMs() / 1000).toInt())
    }

    fun switchRoute(id: String) {
        val r = playback.request ?: return
        val s = playback.session ?: return
        val resumeSec = if (s.isLive) null else (playback.positionMs() / 1000).toInt()
        val current = s.episodes.firstOrNull { it.index == s.currentEpisodeIndex }
        val request = when {
            s.source == Mode.BILI && current != null && id == "season" && r.routeId != id ->
                r.copy(routeId = id, episodeId = current.id)
            s.source == Mode.BILI && current != null && r.routeId == "season" && id != r.routeId ->
                r.copy(id = current.id, routeId = id, episodeIndex = 0, episodeId = current.ref.toString())
            // A plugin's qualities are its lines, which the core puts before the route (#1516).
            isPluginSource(s.source) -> r.copy(routeId = id, quality = "")
            else -> r.copy(routeId = id)
        }
        val name = s.routes.firstOrNull { it.id == id }?.name?.ifEmpty { id } ?: id
        switchStream(request, resumeSec, name) { opened -> opened.routes.any { it.active && it.id == id } }
    }

    /**
     * Plays [ep] from the route that is not playing, as the 合集 or 分P list beside the other (#699). Leaving
     * 合集 for 分P stays on the video now playing, whose BVID the 合集 list holds.
     */
    fun playRouteEpisode(routeId: String, ep: Episode) {
        val r = playback.request ?: return
        val s = playback.session ?: return
        val current = s.episodes.firstOrNull { it.index == s.currentEpisodeIndex }
        val id = if (r.routeId == "season" && current != null) current.id else r.id
        playback.prepareSwitch()
        resolve(r.copy(id = id, routeId = routeId, episodeIndex = ep.index, episodeId = ep.id), startAtSec = 0)
    }

    fun playEpisode(index: Int, seekFromEndMs: Long? = null) {
        val s = playback.session ?: return
        offlineDrama?.takeIf { s.sessionId.isEmpty() && it.first().id == s.id }?.let { drama ->
            drama.firstOrNull { it.episodeIndex == index }?.let { openDownload(it, seekFromEndMs = seekFromEndMs, streamsOn = offlineStreamsOn) }
            return
        }
        val r = playback.request ?: return
        val ep = s.episodes.firstOrNull { it.index == index } ?: return
        episodeSwitch.begin(s.id, ep.index)
        val req = r.copy(episodeIndex = ep.index, episodeId = ep.id)
        val start = if (seekFromEndMs != null || s.source == Mode.HONGGUO) null else 0
        val cached = prefetched.remove(prefetchKey(req))
        if (cached != null) {
            resolveJob?.cancel()
            onSessionResolved(cached, req, startAtSec = start, seekFromEndMs = seekFromEndMs)
            return
        }
        if (playback.canSeamlessEpisodeSwitch()) {
            playback.prepareEpisodeSwitch()
        } else {
            playback.prepareSwitch()
        }
        resolve(req, start, seekFromEndMs = seekFromEndMs)
    }

    /** Rewinds past 00:00 of the current 红果 episode into the tail of the previous episode (#1258). */
    internal fun rewindToPreviousEpisode(overflowMs: Long) {
        val prev = previousEpisodeInfo(playback.session) ?: return
        playEpisode(prev.episode.index, seekFromEndMs = overflowMs.coerceAtLeast(0L))
    }

    /**
     * Plays the episode [delta] away and returns it, or says there is none. A B 站 video opens on its own 分P with
     * its 合集 beside them, so past the first or last 分P the 合集 goes on (#1759), as on the desktop.
     */
    internal fun stepEpisode(delta: Int): Episode? {
        val s = playback.session ?: return null
        // A swipe while an episode still loads steps on from that one, the page on screen.
        val from = pendingEpisode(s, episodeSwitch.hop, playback.switching)?.index ?: s.currentEpisodeIndex
        val pos = s.episodes.indexOfFirst { it.index == from }
        s.episodes.getOrNull(pos + delta)?.let { next ->
            playEpisode(next.index)
            return next
        }
        collectionStep(s, delta)?.let { (routeId, next) ->
            playRouteEpisode(routeId, next)
            return next
        }
        showToast(if (delta > 0) "已经是最后一集" else "已经是第一集")
        return null
    }

    private fun episodeStep(delta: Int) {
        stepEpisode(delta)
    }

    internal fun updateSleepSettings(settings: SleepSettings) {
        sleepSettings = settings
        settings.save(sleepPrefs)
        scheduleDailySleep()
    }

    private fun scheduleDailySleep() {
        dailyJob?.cancel()
        if (!sleepSettings.daily) return
        dailyJob = timerScope.launch {
            while (true) {
                val now = localTime()
                val wait = dailySleepDelayMs(now, sleepSettings.minuteOfDay, sleepPrefs.getInt("lastDate", 0))
                if (wait == 0L && (started || playback.isPlaying || audio.isPlaying || readerAudio.playing)) {
                    sleepPrefs.edit().putInt("lastDate", now.sleepDate).apply()
                    sleepTimer.expire()
                }
                // Recheck the local clock after timezone and system time changes.
                delay(if (wait > 0) minOf(wait, 60_000L) else 60_000L)
            }
        }
    }

    /** Whether the running timer was set from the reader's menu, so leaving the reader takes it away (#1217). */
    internal var sleepTimerFromReader = false

    fun selectSleepTimer(preset: SleepTimerPreset) {
        val wasActive = sleepTimer.state.isActive
        sleepTimer.select(preset)
        // A looping video has no end for 播完本集 to stop at.
        if (preset == SleepTimerPreset.END_OF_EPISODE) playback.stopLooping()
        sleepTimerFromReader = false
        if (preset != SleepTimerPreset.OFF || wasActive) {
            showToast(when {
                preset == SleepTimerPreset.OFF && sleepSettings.daily -> "已关闭单次定时，每天 ${sleepSettings.timeLabel} 仍生效"
                preset != SleepTimerPreset.OFF && sleepSettings.autoExit -> "已设置：${preset.label}后倒计时退出"
                else -> sleepTimerSelectedToast(preset)
            })
        }
    }

    /**
     * The reader's 定时停止 (#1217): the one sleep timer, worded for 听书. A countdown pauses the reading voice
     * when it runs out; 读完本章 stops it at the chapter's end instead of turning on to the next.
     */
    fun selectReaderSleepTimer(preset: SleepTimerPreset) {
        val wasActive = sleepTimer.state.isActive
        sleepTimer.select(preset)
        sleepTimerFromReader = preset != SleepTimerPreset.OFF
        if (preset == SleepTimerPreset.OFF && !wasActive) return
        showToast(when {
            preset == SleepTimerPreset.OFF -> "已关闭定时停止"
            sleepSettings.autoExit -> "已设置：${preset.readerLabel}后停止朗读并倒计时退出"
            else -> "已设置：${preset.readerLabel}后停止朗读"
        })
    }

    fun openSleepTimerModal() = openPlayerModal(ModalKind.SLEEP_TIMER)

    fun openCastModal() = openPlayerModal(ModalKind.CAST)

    internal fun openPlayerModal(kind: ModalKind) {
        val st = remote
        if (st is RemoteState.ShortFeed && st.phase != ShortPhase.FEED_PLAYING) {
            intent(UiIntent.PickedFromList)
        }
        if ((remote as? RemoteState.Modal)?.kind != kind) {
            intent(UiIntent.OpenModal(kind))
        }
    }

    fun dismissSleepExpired() {
        if (!sleepTimer.state.isExpired) return
        sleepTimer.dismissExpired()
        when (remote) {
            is RemoteState.LongPlayer, is RemoteState.ShortFeed -> {
                val reopen = playback.reopenRequestAfterSuspend()
                if (reopen != null) resolve(reopen.first, reopen.second) else playback.resumeFromSleep()
            }
            RemoteState.BrowseRail -> run(Effect.FocusRail)
            RemoteState.BrowseContent -> run(Effect.FocusContent)
            else -> Unit
        }
    }

    fun exitForSleep() {
        sleepTimer.clear()
        resolveJob?.cancel()
        clearPrefetched()
        stopReaderAudio()
        dailyJob?.cancel()
        audio.stop()
        playback.close()
        CoreRuntime.stop()
        _exit.trySend(ExitReason.SLEEP)
    }

    private fun onSleepTimerExpired() {
        resolveJob?.cancel()
        readerAudio.pause()
        audio.pause()
        playback.pauseForSleep()
        if ((remote as? RemoteState.Modal)?.kind == ModalKind.SLEEP_TIMER) {
            intent(UiIntent.CloseModal)
        }
    }

    internal fun onPlaybackEnded() {
        if (sleepTimer.state.isExpired) {
            playback.pauseForSleep()
            return
        }
        if (sleepTimer.onMediaEnded()) return
        val s = playback.session ?: return
        undecodableRun = 0
        if (touchRouting && settings.douyinPauseAtEnd && s.source == Mode.DOUYIN && !s.isLive) {
            playback.playWhenReady(false)
            return
        }
        val inShortFeed = inShortFeed
        val autoplayNext = autoplaysNext(s.source) || forceHongguoAutoplay
        val loopsSingle = settings.douyinLoopSingle && s.source == Mode.DOUYIN && !s.isLive
        // With 自动连播 off, a phone short loops, as the apps it comes from (iOS), and so does every page of the
        // embedded feed, the next drama a swipe away (iOS `playbackEnded`). With it on, the feed moves on (#1144).
        if (touchRouting && (loopsSingle || inShortFeed && !autoplaysNext(s.source) && (loopsOnPhone(s) || (inEmbeddedFeed && !s.isLive)))) {
            playback.player?.let {
                it.repeatMode = Player.REPEAT_MODE_ONE
                it.seekTo(0)
                it.playWhenReady = true
            }
            return
        }
        if (touchRouting && inShortFeed && s.isShortDrama && !autoplayNext) return
        val action = nextPlaybackAfterEnd(s, isShortFeed = inShortFeed, autoplayNext = autoplayNext)
        // The embedded feed plays a drama's episodes on, then goes on to its next card as a swipe would.
        if (inShortFeed && inEmbeddedFeed && autoplayNext && action !is EndOfPlaybackAction.Episode) {
            stepQueue(+1)
            return
        }
        when (action) {
            EndOfPlaybackAction.None -> if (autoplayNext) playNextOfList(s)
            is EndOfPlaybackAction.Episode -> playEpisode(action.index)
            is EndOfPlaybackAction.CollectionVideo -> playRouteEpisode(action.routeId, action.episode)
            is EndOfPlaybackAction.NextCard -> advanceToNextCard(s, action.card, inShortFeed, action.seasonTransition)
            EndOfPlaybackAction.ShortQueueNext -> stepQueue(+1)
            EndOfPlaybackAction.ShowLastEpisodeToast -> showToast("已经是最后一集")
        }
    }

    /**
     * A B 站 or YouTube video, its 分P or 合集 through, goes on to the next of the list it was opened from (#1742), as
     * on the desktop. Films and dramas do not: the next card of theirs is another title, not more of the same.
     */
    private fun playNextOfList(s: PlaySession) {
        if (s.isLive || (s.source != Mode.BILI && s.source != Mode.YOUTUBE)) return
        // A video opened from a detail page is not on the list.
        val queue = playbackQueue?.takeIf { it.current == playOrigin && it.cards.size > 1 } ?: return
        if (settings.autoNextShuffle) playbackQueue = queue.shuffleNext()
        stepQueue(+1)
    }

    /** Cards in a row [skipUndecodable] left; a swipe or a card played to its end starts it over. */
    private var undecodableRun = 0

    /** With 自动连播 on, a feed goes on past a card nothing decodes instead of stopping on it (#1451). */
    private fun skipUndecodable() {
        if (!inShortFeed || !autoplaysNext(playbackQueue?.current?.source ?: mode) || swipeStepsEpisodes || playbackQueue?.step(+1) == null) return
        // Several in a row are the device's trouble, not theirs: stop with the error on screen.
        if (undecodableRun >= MAX_UNDECODABLE_SKIPS) return
        undecodableRun++
        showToast("这条无法解码，已跳到下一条")
        stepQueue(+1)
    }

    private fun advanceToNextCard(previous: PlaySession, next: MediaCard, inShortFeed: Boolean, seasonTransition: Boolean) {
        syncDetailForSeriesSwitch(previous, next)
        syncFeedEpisode(previous)
        if (seasonTransition && next.source == Mode.HONGGUO) {
            val label = next.badge.ifBlank { next.title }.ifBlank { "下一季" }
            showToast("已自动连播下一季：$label")
        }
        if (inShortFeed) {
            val existing = playbackQueue?.cards.orEmpty()
            val idx = existing.indexOfFirst { it.source == next.source && it.id == next.id }
            playbackQueue = if (idx >= 0) playbackQueue?.copy(index = idx) else PlaybackQueue(listOf(next), 0, null)
            playOrigin = next
            if (next.id != previous.id) {
                shortDrawerTab = ShortDrawerTab.EPISODES
                relatedWorksJob?.cancel()
                relatedWorks = null
                relatedWorksForId = null
                resetComments()
            }
            playback.prepareSwitch(next)
            resolve(queuedRequestFor(next), startAtSec = 0)
            return
        }
        playOrigin = next
        playback.prepareSwitchTo(next)
        play(queuedRequestFor(next), live = next.isLive, startAtSec = 0)
    }

    private fun syncDetailForSeriesSwitch(previous: PlaySession?, next: MediaCard) {
        val currentDetail = detail ?: return
        val detailCard = currentDetail.load.valueOrNull?.card ?: currentDetail.card
        val matchesPrevious = previous != null && detailCard.source == previous.source && detailCard.id == previous.id
        if (matchesPrevious && (detailCard.source != next.source || detailCard.id != next.id)) {
            detail = DetailUi(next)
            fetchDetail(next)
        }
    }

    // --- vertical feed ---

    /** [request] names an episode the queue's card does not, as a detail page's 选集 does. */
    private fun playQueuedCard(startAtSec: Int? = null, request: PlayRequest? = null) {
        val q = playbackQueue ?: return
        playOrigin = q.current
        if (q.feedKey != null && q.feedKey == embeddedFeedKey) embeddedIndex[q.feedKey] = q.index
        if (remote is RemoteState.LongPlayer) playback.prepareSwitchTo(q.current) else playback.prepareSwitch(q.current)
        resolve(request ?: queuedRequestFor(q.current), startAtSec)
        // From the first video on: Douyin's first page can be two videos, and the first swipe ran out of them (#1583).
        loadMoreNearEnd(q)
    }

    /** Plays the queue's card on where an author's page covered it; false where it has to be opened again. */
    private fun playParked(): Boolean {
        val q = playbackQueue ?: return false
        val s = playback.unpark(q.current) ?: return false
        playOrigin = q.current
        onShortOpened(s)
        loadMoreNearEnd(q)
        return true
    }

    /** A swipe on the phone feed, modal or embedded: the embedded feed steps cards, a drama opened alone its episodes. */
    internal fun stepShortFeed(delta: Int) = shortStep(delta)

    /**
     * 选集 in the embedded drama feed (iOS `openDramaBinge`): the drama on screen goes full screen on its own,
     * where swipes step its episodes. [episodeIndex] is the episode picked, null keeps the one playing where
     * it is. Back returns to the feed at this drama.
     */
    internal fun enterLivePreview() {
        val card = playbackQueue?.current ?: return
        if (!inEmbeddedFeed || remote !is RemoteState.Browse || card.source != Mode.DOUYIN || !card.isLive) return
        clearPrefetched()
        playbackQueue = PlaybackQueue(listOf(card), 0, null)
        intent(UiIntent.PlayShort)
        playQueuedCard(request = requestFor(card))
    }

    internal fun openDramaBinge(episodeIndex: Int? = null) {
        val card = playbackQueue?.current ?: return
        playbackQueue = PlaybackQueue(listOf(card), 0, null)
        // A drama that looped in the embedded feed left REPEAT_MODE_ONE on the reused player; clear it so binge auto-advances.
        playback.player?.repeatMode = Player.REPEAT_MODE_OFF
        intent(UiIntent.PlayShort)
        // The feed's next card was warming; the binge's next page is the next episode.
        clearPrefetched()
        if (episodeIndex != null && episodeIndex != playback.session?.currentEpisodeIndex) playEpisode(episodeIndex) else prefetchNext()
    }

    internal suspend fun loadMix(mixId: String): Load<List<MediaCard>> {
        val c = client ?: return Load.Loading
        val res = runCatching { c.feed(Mode.DOUYIN, mixId).items }
        currentCoroutineContext().ensureActive()
        return res.fold({ Load.Ready(it) }, { Load.Failed(errorOf(it)) })
    }

    /** The swipe player a 合集 was opened over, for back to return to. */
    private var feedUnderMix: PhoneRoute.ShortFeed? = null

    private fun mixFeedKey(mixId: String) = feedKey(Mode.DOUYIN, mixId)

    /**
     * Plays [cards], the 合集 [mixId] whole, from [index] on (#1687), swipes and 自动连播 stepping its episodes. A pick
     * within it moves there; from any other feed it opens over that one, as on iOS.
     */
    internal fun playMixEpisode(mixId: String, cards: List<MediaCard>, index: Int) {
        val key = mixFeedKey(mixId)
        if (playbackQueue?.feedKey != key) feedUnderMix = coveredShortFeed()
        playbackQueue = PlaybackQueue(cards, index, key)
        playback.player?.repeatMode = Player.REPEAT_MODE_OFF
        intent(UiIntent.PlayShort)
        clearPrefetched()
        playQueuedCard()
    }

    /** Back from a 合集 opened over the full-screen swipe player: that one again, where it was. */
    private fun leaveMixFeed(): Boolean {
        val under = feedUnderMix ?: return false
        val inMix = playbackQueue?.feedKey?.startsWith(mixFeedKey("mix:")) == true
        if (!inMix || (remote as? RemoteState.ShortFeed)?.phase != ShortPhase.FEED_PLAYING) return false
        feedUnderMix = null
        playbackQueue = under.queue
        playQueuedCard(under.positionSec.takeIf { under.request != null }, under.request)
        return true
    }

    /**
     * Plays the Discover channel [feedKey]'s swipe feed in place (iOS embedded `ShortFeedViewController`),
     * from where it was last left; the tabs stay. [owner] is the composable showing it: the feed
     * already playing these cards only changes hands, and only its owner's [stopEmbeddedShortFeed] ends it.
     */
    internal fun startEmbeddedShortFeed(feedKey: String, cards: List<MediaCard>, owner: Any) {
        val list = cards.filterNot { it.reservationOnly() || it.isUserCard || it.isDynamicPostCard }
        if (list.isEmpty() || remote !is RemoteState.Browse) return
        val q = playbackQueue
        if (embeddedFeedKey == feedKey && q?.feedKey == feedKey && q.cards.firstOrNull() == list.first()) {
            embeddedOwner = owner
            return
        }
        parkBackgroundAudio(list.first().source)
        if (audio.queue?.kind == AudioLaneKind.FEED) audio.stop()
        val at = (embeddedIndex[feedKey] ?: 0).coerceIn(list.indices)
        embeddedFeedKey = feedKey
        embeddedOwner = owner
        playbackQueue = PlaybackQueue(list, at, feedKey)
        if (!playParked()) playQueuedCard()
    }

    /** The video [feedKey]'s embedded feed goes on from. */
    internal fun embeddedCard(feedKey: String, cards: List<MediaCard>): MediaCard? {
        val list = cards.filterNot { it.reservationOnly() || it.isUserCard || it.isDynamicPostCard }
        return list.getOrNull(embeddedIndex[feedKey] ?: 0) ?: list.lastOrNull()
    }

    /** Leaving the channel: the embedded feed's playback ends, unless a full player already took it over. */
    internal fun stopEmbeddedShortFeed(owner: Any) {
        if (embeddedOwner !== owner) return
        embeddedOwner = null
        embeddedFeedKey = null
        if (remote is RemoteState.LongPlayer || remote is RemoteState.ShortFeed) return
        if (audio.queue?.kind == AudioLaneKind.FEED) audio.stop()
        resolveJob?.cancel()
        clearPrefetched()
        if (!(remote == RemoteState.CreatorSheet && holdsVideoInBackground && playback.park())) playback.close()
        playbackQueue = null
        playOrigin = null
        resetComments()
    }

    /** Pulled down on the embedded feed's first video, or 发现 tapped on any: reload the channel and start it over from the top. */
    internal fun refreshEmbeddedShortFeed(feedKey: String) {
        playbackQueue?.takeIf { it.feedKey == feedKey && it.index > 0 }?.let { stepQueue(-it.index) }
        embeddedIndex.remove(feedKey)
        refreshCurrentBrowseList()
    }

    /** 发现 tapped while it is showing (#1755): back to the top, and the channel reloads. */
    internal fun refreshDiscover() {
        val swiping = embeddedFeedKey
        if (swiping != null) refreshEmbeddedShortFeed(swiping) else refreshCurrentBrowseList()
    }

    /**
     * 听抖音 / 听音频 (iOS `toggleListening`): the feed from the video on screen goes to the audio lane,
     * sound only, on through screen-off and the background, moving to the next video at each end.
     */
    internal fun startFeedListening() {
        val q = playbackQueue ?: return
        val title = listenTitleFor(q.current) ?: return
        val lane = feedQueue(q.cards, q.index, q.feedKey, ::queuedRequestFor, ::coverUrl) ?: return
        val position = playback.positionMs()
        playback.playWhenReady(false)
        audio.start(lane, position)
        showToast("$title：锁屏或切到后台也会继续播放，播完接着下一条")
    }

    /** 返回看视频: the video feed picks up at the track the lane reached, where it reached it. */
    internal fun stopFeedListening() {
        if (audio.queue?.kind != AudioLaneKind.FEED) return
        val back = audio.stop() ?: return
        val q = playbackQueue ?: return
        val card = back.queue.current.card
        val at = q.cards.indexOf(card).takeIf { it >= 0 } ?: q.index
        if (at == q.index && playback.player != null) {
            playback.seekTo(back.positionMs)
            playback.playWhenReady(true)
            return
        }
        playbackQueue = q.copy(index = at)
        playQueuedCard(startAtSec = (back.positionMs / 1000).toInt())
    }

    /**
     * A quality picked while playing a queue carries to the next card from the same source, but not one
     * the title stepped down to (#1546). Douyin's picks are its saved preferences, which the core applies
     * to a request naming none (#835), so a change in 设置 reaches the next video too.
     */
    private fun queuedRequestFor(card: MediaCard): PlayRequest {
        val now = playback.request
        val carried = now?.takeIf { it.source == card.source && card.source != Mode.DOUYIN }?.let(::askedQuality).orEmpty()
        val request = requestFor(card).copy(quality = carried, livePreview = true.takeIf { inEmbeddedFeed && card.source == Mode.DOUYIN && card.isLive })
        return if (card.isLive) request else request.withDecodableQuality()
    }

    /** ↑/↓ in the vertical stage: a drama opened alone steps episodes, a feed steps videos. */
    internal fun shortStep(delta: Int) {
        undecodableRun = 0
        if (swipeStepsEpisodes) episodeStep(delta) else stepQueue(delta)
    }

    private fun videoStep(delta: Int) {
        val session = playback.session ?: return
        if (session.episodes.size > 1) episodeStep(delta) else stepQueue(delta)
    }

    private fun stepQueue(delta: Int) {
        val now = playbackQueue ?: return
        val q = now.step(delta)
        if (q != null) {
            playbackQueue = q
            playQueuedCard()
        }
        if (q == null) {
            // At the end too: a page that brought nothing playable (图文 are left out) or had not come yet
            // left ↓ only saying 没有更多了, with the list stuck at a card or two (#267).
            if (delta > 0) loadMoreNearEnd(now)
            val key = now.feedKey
            val more = delta > 0 && key != null && if (key.startsWith("search:")) {
                hasMoreSearchForFeedKey(key)
            } else {
                feeds[key]?.load?.valueOrNull?.hasMore == true
            }
            showToast(if (delta < 0) "已经是第一个" else if (more) "正在加载更多…" else "没有更多了")
        }
    }

    private fun loadMoreNearEnd(queue: PlaybackQueue) {
        val key = queue.feedKey ?: return
        if (queue.index < queue.cards.size - 3) return
        if (key.startsWith("search:")) {
            loadMoreSearchByFeedKey(key)
        } else {
            val (m, ch) = key.split('/', limit = 2)
            Mode.fromId(m)?.let { loadMore(it, ch) }
        }
    }

    private fun nextPrefetchRequest(): PlayRequest? =
        nextPrefetchRequest(playback.session, playback.request, playbackQueue, ::queuedRequestFor, inEmbeddedFeed)

    /**
     * The session [prefetchNext] holds or is fetching for [request], started now if the feed's next
     * page asks first: the warm pool shows its frame 0 and the main player takes it on the swipe, so
     * a swipe costs one `/api/v1/play`. The view model keeps owning it; null when it is not the next page.
     */
    internal suspend fun sharedPrefetch(request: PlayRequest): PlaySession? {
        val key = prefetchKey(request)
        prefetched[key]?.let { return it }
        if (nextPrefetchRequest()?.let(::prefetchKey) != key) return null
        prefetchNext()
        val flight = prefetchInFlight[key] ?: return prefetched[key]
        runCatching { flight.await() }
        return prefetched[key]
    }

    /** Resolves the next episode, season, or feed card in the background so advance starts at once. */
    private fun prefetchNext() {
        val req = nextPrefetchRequest() ?: return
        val key = prefetchKey(req)
        if (key in prefetched || key in prefetchInFlight) return
        val c = client ?: return
        val flight = viewModelScope.async(start = CoroutineStart.LAZY) {
            if (req.source == Mode.HONGGUO) playback.lastReport?.join()
            val result = runCatching { c.play(req) }
            if (prefetchInFlight[key] === coroutineContext[Job]) {
                prefetchInFlight.remove(key)
                result.onSuccess { s ->
                    if (inShortFeed && nextPrefetchRequest()?.let(::prefetchKey) == key) {
                        storePrefetched(key, s)
                        queueAutoplayEpisode()
                    } else {
                        closeCorePlayAsync(s.sessionId)
                    }
                }
            }
            result.getOrThrow()
        }
        prefetchInFlight[key] = flight
        flight.start()
    }

    /**
     * Loads the 红果 episode auto-play goes on to, once resolved, behind the one playing, so the
     * handoff plays from the player's buffer instead of starting its stream at the end (#1028).
     */
    private fun queueAutoplayEpisode() {
        val s = playback.session ?: return
        val autoplayNext = autoplaysNext(s.source) || forceHongguoAutoplay
        if (s.source != Mode.HONGGUO || !inShortFeed || inEmbeddedFeed || (touchRouting && !autoplayNext)) return
        val next = nextPlaybackAfterEnd(s, isShortFeed = true, autoplayNext = autoplayNext) as? EndOfPlaybackAction.Episode ?: return
        val req = nextPrefetchRequest()?.takeIf { it.episodeIndex == next.index } ?: return
        prefetched[prefetchKey(req)]?.let(playback::queueNext)
    }

    private fun storePrefetched(key: String, session: PlaySession) {
        prefetched.remove(key)?.let { previous ->
            if (previous.sessionId != session.sessionId) closeCorePlayAsync(previous.sessionId)
        }
        prefetched[key] = session
        while (prefetched.size > MAX_PREFETCHED) {
            val iterator = prefetched.entries.iterator()
            if (!iterator.hasNext()) break
            val evicted = iterator.next().value
            iterator.remove()
            closeCorePlayAsync(evicted.sessionId)
        }
    }

    private fun closeCorePlayAsync(sessionId: String) {
        if (sessionId.isBlank()) return
        // Its stream ends with the session: the player must not go on to it.
        playback.dropQueued(sessionId)
        val c = client ?: return
        viewModelScope.launch { runCatching { c.closePlay(sessionId) } }
    }

    private fun clearPrefetched() {
        val flights = prefetchInFlight.values.toList()
        prefetchInFlight.clear()
        flights.forEach { flight ->
            viewModelScope.launch { runCatching { flight.await() }.onSuccess { closeCorePlayAsync(it.sessionId) } }
        }
        val unused = prefetched.values.map { it.sessionId }
        prefetched.clear()
        unused.forEach(::closeCorePlayAsync)
    }

    private fun resetComments() {
        commentsJob?.cancel()
        commentsJob = null
        comments = null
        replyThreads = ReplyThreads()
    }

    /** Comment totals by [commentTargetId], for a play session that carries no count of its own (红果's). */
    val commentTotals = mutableStateMapOf<String, Long>()

    /** 自动翻译's Chinese for the captions shown, by the original (#1651); one the core left alone is not here. */
    val captionTranslations = mutableStateMapOf<String, String>()
    private val askedCaptions = mutableSetOf<String>()

    fun translateCaption(mode: Mode, text: String) {
        val c = client ?: return
        if (!askedCaptions.add(text)) return
        viewModelScope.launch {
            runCatching { c.translateTexts(mode, listOf(text)).firstOrNull().orEmpty() }
                .onSuccess { if (it.isNotEmpty()) captionTranslations[text] = it }
                .onFailure { askedCaptions -= text }
        }
    }

    /** Reads [s]'s comment total off the first page of its comments, once. */
    suspend fun loadCommentTotal(s: PlaySession) {
        val c = client ?: return
        val target = commentTargetId(s)
        if (target in commentTotals) return
        runCatching { c.comments(s.source, target).total }.onSuccess { commentTotals[target] = it }
    }

    fun loadComments(force: Boolean = false) {
        val s = playback.session ?: return
        val c = client ?: return
        val targetId = commentTargetId(s)
        val key = commentSessionKey(s)
        val cur = comments
        if (!force && cur != null && cur.sessionKey == key && (cur.load is Load.Ready || cur.load == Load.Loading)) {
            return
        }
        commentsJob?.cancel()
        val pending = CommentsState(sessionKey = key, load = Load.Loading)
        comments = pending
        replyThreads = ReplyThreads(sessionKey = key)
        commentsJob = viewModelScope.launch {
            val result = runCatching { c.comments(s.source, targetId, "") }
            ensureActive()
            if (comments !== pending) return@launch
            comments = pending.copy(load = result.fold({ Load.Ready(it) }, { Load.Failed(errorOf(it)) }))
        }
    }

    fun loadMoreComments() {
        val s = playback.session ?: return
        val c = client ?: return
        val cur = comments ?: return
        val targetId = commentTargetId(s)
        val key = commentSessionKey(s)
        if (cur.sessionKey != key) return
        val pageNow = cur.load.valueOrNull ?: return
        if (!pageNow.hasMore || pageNow.nextCursor.isEmpty() || cur.loadingMore) return
        val pending = cur.copy(loadingMore = true, loadMoreError = null)
        comments = pending
        commentsJob = viewModelScope.launch {
            val result = runCatching { c.comments(s.source, targetId, pageNow.nextCursor) }
            ensureActive()
            if (comments !== pending) return@launch
            comments = result.fold(
                onSuccess = { next ->
                    pending.copy(load = Load.Ready(mergeCommentPage(pageNow, next)), loadingMore = false, loadMoreError = null)
                },
                onFailure = { err ->
                    pending.copy(loadingMore = false, loadMoreError = errorOf(err).message)
                },
            )
        }
    }

    fun shareCurrentVideo() {
        val s = playback.session ?: return
        val url = sessionShareUrl(s) ?: return showToast("这个视频没有可分享的网页链接", ToastLevel.WARN)
        runCatching { getApplication<Application>().startActivity(shareIntent(s.title, url)) }
            .onFailure { showToast("没有可以分享的应用", ToastLevel.ERROR) }
    }

    /**
     * Starts saving the playing video, or cancels the download already running. It plays the same request in a
     * core session of its own, so swiping on or closing the player does not cut it off.
     */
    fun toggleVideoDownload() {
        videoDownloadJob?.let {
            it.cancel()
            return
        }
        val s = playback.session ?: return
        val r = playback.request ?: return
        val c = client ?: return
        videoDownloadRefusal(s)?.let { return showToast(it, ToastLevel.WARN) }
        val title = s.title.ifBlank { s.author }
        val post = savedPost(s)
        videoDownload = VideoDownload(s.sessionId, title)
        showToast("开始下载：${title.ifBlank { "视频" }}")
        videoDownloadJob = viewModelScope.launch {
            var own: PlaySession? = null
            try {
                val fresh = c.play(r).also { own = it }
                val path = withContext(Dispatchers.IO) {
                    saveVideo(getApplication(), c, fresh, saveNaming.name(post)) { p ->
                        withContext(Dispatchers.Main) { videoDownload = videoDownload?.copy(progress = p) }
                    }
                }
                showToast("已保存视频：$path")
            } catch (e: CancellationException) {
                showToast("已取消下载")
                throw e
            } catch (e: Exception) {
                showToast("下载视频失败：${errorOf(e).message}", ToastLevel.ERROR)
            } finally {
                own?.let { closeCorePlayAsync(it.sessionId) }
                videoDownload = null
                videoDownloadJob = null
            }
        }
    }

    fun toggleCommentReplies(index: Int, comment: Comment) {
        val s = playback.session ?: return
        val key = replyThreadKey(index, comment)
        val sessionKey = commentSessionKey(s)
        val cur = replyThreads.takeIf { it.sessionKey == sessionKey } ?: ReplyThreads(sessionKey)
        val thread = cur.threads[key] ?: ReplyThread()
        replyThreads = cur.copy(threads = cur.threads + (key to thread.copy(expanded = !thread.expanded)))
        if (!thread.expanded && thread.page == null && needsReplyFetch(comment)) loadCommentReplies(index, comment)
    }

    /** Fetches the first page of a thread, or the next one once a page is in; a no-op while one is in flight. */
    fun loadCommentReplies(index: Int, comment: Comment) {
        val s = playback.session ?: return
        val c = client ?: return
        val key = replyThreadKey(index, comment)
        val sessionKey = commentSessionKey(s)
        val cur = replyThreads.takeIf { it.sessionKey == sessionKey } ?: return
        val thread = cur.threads[key] ?: return
        val base = thread.page
        if (thread.loading || (base != null && (!base.hasMore || base.nextCursor.isEmpty()))) return
        replyThreads = cur.copy(threads = cur.threads + (key to thread.copy(loading = true, error = null)))
        viewModelScope.launch {
            val result = runCatching { c.commentReplies(s.source, commentTargetId(s), comment.id, base?.nextCursor.orEmpty()) }
            val now = replyThreads.takeIf { it.sessionKey == sessionKey } ?: return@launch
            val t = now.threads[key] ?: return@launch
            val next = result.fold(
                { page -> t.copy(page = base?.let { mergeCommentPage(it, page) } ?: page, loading = false) },
                { err -> errorOf(err).let { t.copy(loading = false, error = it.message, verify = it.verify) } },
            )
            replyThreads = now.copy(threads = now.threads + (key to next))
        }
    }

    fun selectShortDrawerTab(tab: ShortDrawerTab) {
        shortDrawerTab = tab
        when (tab) {
            ShortDrawerTab.RELATED -> loadRelatedWorks()
            // The phone's comment sheet runs its own CommentsController: no second fetch here.
            ShortDrawerTab.COMMENTS -> if (!(touchRouting && inShortFeed) && (comments == null || comments?.load is Load.Failed)) loadComments()
            ShortDrawerTab.EPISODES, ShortDrawerTab.MIX -> Unit
        }
    }

    fun openShortDrawer(tab: ShortDrawerTab) {
        if (remote !is RemoteState.ShortFeed) return
        selectShortDrawerTab(tab)
        intent(UiIntent.OpenSideDrawer)
    }

    fun openRelatedWorksDrawer() = openShortDrawer(ShortDrawerTab.RELATED)

    fun loadRelatedWorks(force: Boolean = false) {
        val s = playback.session ?: return
        if (!force && relatedWorksForId == s.id && (relatedWorks is Load.Ready || relatedWorks == Load.Loading)) return
        val cachedDetail = detail?.load?.valueOrNull
        val cachedCard = cachedDetail?.card ?: detail?.card
        if (!force && cachedDetail != null && cachedCard?.source == s.source && cachedCard.id == s.id) {
            relatedWorksForId = s.id
            relatedWorks = Load.Ready(cachedDetail.related)
            return
        }
        val c = client ?: return
        relatedWorksJob?.cancel()
        relatedWorksForId = s.id
        relatedWorks = Load.Loading
        relatedWorksJob = viewModelScope.launch {
            val res = runCatching { c.detail(MediaCard(source = s.source, id = s.id)) }
            ensureActive()
            if (relatedWorksForId != s.id) return@launch
            relatedWorks = res.fold({ Load.Ready(it.related) }, { Load.Failed(errorOf(it)) })
        }
    }

    /** Switches the active vertical drama player straight to a related version/season card (#399). */
    fun playRelatedCard(card: MediaCard) {
        if (!touchRouting && card.hongguoUpcoming) return hongguoReservations.open(card)
        if (card.reservationOnly()) {
            showToast("这部短剧还未上线")
            return
        }
        syncDetailForSeriesSwitch(playback.session, card)
        val existing = playbackQueue?.cards.orEmpty()
        val idx = existing.indexOfFirst { it.source == card.source && it.id == card.id }
        playbackQueue = if (idx >= 0) playbackQueue?.copy(index = idx) else PlaybackQueue(listOf(card), 0, null)
        playOrigin = card
        shortDrawerTab = ShortDrawerTab.EPISODES
        relatedWorksJob?.cancel()
        relatedWorks = null
        relatedWorksForId = null
        resetComments()
        intent(UiIntent.PickedFromList)
        playback.prepareSwitch(card)
        resolve(queuedRequestFor(card))
    }

    fun refreshDouyinRecommend(showConfirmation: Boolean = true) {
        val c = client ?: return
        if (!inShortFeed || playback.switching) return
        val channel = douyinRecommendations[playbackQueue?.feedKey]
            ?: if (playback.session?.source == Mode.DOUYIN) "recommend" else return
        val key = feedKey(Mode.DOUYIN, channel)
        val filter = feeds[key]?.filter.orEmpty()
        clearPrefetched()
        resolveJob?.cancel()
        resolveJob = viewModelScope.launch {
            val page = runCatching { c.feed(Mode.DOUYIN, channel, filter = filter) }.getOrElse {
                ensureActive()
                showError(it)
                return@launch
            }
            ensureActive()
            if (remote !is RemoteState.ShortFeed) return@launch
            val visible = if (pendingDislikes.isEmpty()) page else page.copy(items = page.items.filterNot { it.id in pendingDislikes })
            val cards = shownCards(key, visible.items).filter { openActionFor(it) == OpenAction.SHORT_FEED }
            val first = cards.firstOrNull() ?: return@launch showToast("暂无新推荐")
            // Keep the current player and queue until both the page and its first stream are ready.
            resolve(queuedRequestFor(first)) {
                feeds[key] = FeedState(Load.Ready(visible), filter)
                playbackQueue = PlaybackQueue(cards, 0, key)
                playOrigin = first
                playback.prepareSwitch(first)
                playbackQueue?.let(::loadMoreNearEnd)
                if (showConfirmation) showToast("已刷新推荐")
            }
        }
    }

    fun dislikeDouyinVideo(target: MediaCard? = null) {
        val c = client ?: return
        val session = playback.session
        val card = target ?: run {
            if (remote !is RemoteState.ShortFeed || session?.isDouyinShortVideo != true || playback.switching) return
            playbackQueue?.current?.takeIf { it.id == session.id }
                ?: MediaCard(session.source, session.id, authorId = authorIdOf(session))
        }
        if (card.source != Mode.DOUYIN || openActionFor(card) != OpenAction.SHORT_FEED || !pendingDislikes.add(card.id)) return
        if (remote is RemoteState.ShortFeed && session?.id == card.id && !playback.switching) resolveJob?.cancel()
        val removed = mutableMapOf<String, Pair<FeedState, FeedState>>()
        for (key in douyinRecommendations.keys) {
            val state = feeds[key] ?: continue
            val page = state.load.valueOrNull ?: continue
            val items = page.items.filterNot { it.id == card.id }
            if (items.size == page.items.size) continue
            val updated = state.copy(load = Load.Ready(page.copy(items = items)))
            removed[key] = state to updated
            feeds[key] = updated
        }
        showToast(actionToast(card.source, InteractAction.DISLIKE, PlayActions()))
        viewModelScope.launch {
            val request = InteractRequest(Mode.DOUYIN, card.id, InteractAction.DISLIKE, true, card.authorId)
            val result = runCatching { c.interact(request) }
            pendingDislikes.remove(card.id)
            result.getOrElse { error ->
                removed.forEach { (key, states) ->
                    val (original, updated) = states
                    if (feeds[key] === updated) feeds[key] = original
                }
                showError(error, prefix = "不感兴趣失败：")
                return@launch
            }
            dropFromDouyinQueue(card.id) { it.id == card.id }
        }
    }

    /** Takes the cards [gone] out of the feed playing, and plays on from the next one if the video [fromId] was one. */
    private fun dropFromDouyinQueue(fromId: String, gone: (MediaCard) -> Boolean) {
        if (remote !is RemoteState.ShortFeed || playback.session?.source != Mode.DOUYIN) return
        val queue = playbackQueue
        val remaining = queue?.cards.orEmpty().filterNot(gone)
        if (queue != null && !gone(queue.current)) {
            // The viewer swiped to another video while the local write was pending.
            if (queue.feedKey in douyinRecommendations && remaining.size != queue.cards.size) {
                playbackQueue = queue.copy(cards = remaining, index = remaining.indexOf(queue.current))
            }
            return
        }
        if (playback.session?.id != (queue?.current?.id ?: fromId) || playback.switching) return
        if (queue == null || remaining.isEmpty()) {
            refreshDouyinRecommend(showConfirmation = false)
            playbackQueue = null
            return
        }
        val before = queue.cards.take(queue.index).count { !gone(it) }
        val next = queue.copy(cards = remaining, index = before.coerceAtMost(remaining.lastIndex))
        playbackQueue = next
        playQueuedCard()
    }

    /** 屏蔽作者 is offered where it takes effect: on what Douyin 推荐 and App 推荐 play or list (#1373). */
    internal fun canBlockDouyinAuthor(source: Mode, authorId: String, feedKey: String?): Boolean =
        source == Mode.DOUYIN && authorId.isNotEmpty() && DOUYIN_RECOMMEND_CHANNELS.any { feedKey == feedKey(Mode.DOUYIN, it) }

    /**
     * 屏蔽作者 (#1373): every video of the author leaves 推荐 and App 推荐, those loaded too, until 设置 takes
     * it back. 不感兴趣 hides the one video.
     */
    internal fun blockDouyinAuthor(card: MediaCard) {
        if (card.authorId.isEmpty()) return
        val author = BlockedAuthor(secUid = card.authorId, name = card.author)
        saveSettings({ s ->
            val others = s.douyinFilter.blockedAuthors.filterNot { it.secUid == author.secUid }
            s.copy(douyinFilter = s.douyinFilter.copy(blockedAuthors = others + author))
        }) {
            showToast(getApplication<Application>().getString(R.string.dy_author_blocked, author.label))
            dropFromDouyinQueue(card.id) { it.authorId == author.secUid }
        }
    }

    internal fun unblockDouyinAuthor(author: BlockedAuthor) =
        updateSettings { it.copy(douyinFilter = it.douyinFilter.copy(blockedAuthors = it.douyinFilter.blockedAuthors - author)) }

    /** 屏蔽关键词 (#1479), one or several with commas between them, which the core takes apart. */
    internal fun addDouyinKeywords(typed: String) {
        if (typed.isBlank()) return
        updateSettings { it.copy(douyinFilter = it.douyinFilter.copy(keywords = it.douyinFilter.keywords + typed.trim())) }
    }

    internal fun removeDouyinKeyword(word: String) =
        updateSettings { it.copy(douyinFilter = it.douyinFilter.copy(keywords = it.douyinFilter.keywords - word)) }

    fun interact(action: InteractAction) {
        val s = playback.session ?: return
        val c = client ?: return
        val current = s.actions
        val target = current.stateOf(action)?.not() ?: true
        // A toggle shows its new state and says so at once, clean screen included; the site's answer then
        // confirms it, corrects it or rolls it back (#967).
        val shown = current.toggled(action, target)
        if (shown != null) {
            playback.updateActions(shown)
            showToast(actionToast(s.source, action, shown))
        }
        // A later tap on the same video owns what shows; its own answer settles it.
        fun stillShown() = playback.session?.sessionId == s.sessionId && (shown == null || playback.session?.actions == shown)
        viewModelScope.launch {
            val videoId = if (s.routes.any { it.id == "collection" && it.active }) commentTargetId(s) else s.id
            runCatching { c.interact(InteractRequest(s.source, videoId, action, target, authorIdOf(s))) }
                .onSuccess { a ->
                    val settles = stillShown()
                    if (settles) playback.updateActions(a)
                    detail?.load?.valueOrNull?.let { det ->
                        val detCard = det.card ?: detail?.card
                        if (detCard?.source == s.source && detCard.id == s.id) {
                            detail = detail?.copy(load = Load.Ready(det.copy(collected = a.collected, followed = a.followed)))
                        }
                    }
                    if (s.source == Mode.LIVE && action == InteractAction.FOLLOW) {
                        invalidateMode(Mode.LIVE)
                        if (mode == Mode.LIVE) loadChannels(Mode.LIVE)
                    }
                    if (s.source.id == "radio" && action == InteractAction.COLLECT) {
                        invalidateRadioLibrary()
                        refreshBookmarks()
                    }
                    if (s.source == Mode.XIMALAYA && action == InteractAction.COLLECT) {
                        invalidateMode(Mode.XIMALAYA)
                    }
                    if (s.source == Mode.DOUYIN && (action == InteractAction.FOLLOW || action == InteractAction.LIKE || action == InteractAction.COLLECT)) {
                        feeds.remove(feedKey(Mode.DOUYIN, "mine"))
                    }
                    if (s.source == Mode.YOUTUBE && action == InteractAction.COLLECT) {
                        feeds.remove(feedKey(Mode.YOUTUBE, "library"))
                    }
                    if (s.source == Mode.RENREN) refreshFeed(Mode.RENREN, "mine")
                    if (shown == null || settles && a.stateOf(action) != target) showToast(actionToast(s.source, action, a))
                }
                .onFailure { e ->
                    if (shown != null && stillShown()) playback.updateActions(current)
                    // 已点赞 → 点赞失败：, 已取消收藏 → 取消收藏失败：
                    showError(e, prefix = shown?.let { actionToast(s.source, action, it).removePrefix("已") + "失败：" }.orEmpty())
                }
        }
    }

    /** Whether [action] is on; null for an action that is not a toggle. */
    private fun PlayActions.stateOf(action: InteractAction): Boolean? = when (action) {
        InteractAction.LIKE -> liked
        InteractAction.COLLECT -> collected
        InteractAction.FOLLOW -> followed
        else -> null
    }

    /** These actions with [action] turned [on] and its count moved along; null for an action that is not a toggle. */
    private fun PlayActions.toggled(action: InteractAction, on: Boolean): PlayActions? {
        fun Long.moved(was: Boolean) = when {
            on == was -> this
            on -> this + 1
            else -> (this - 1).coerceAtLeast(0)
        }
        return when (action) {
            InteractAction.LIKE -> copy(liked = on, likeCount = likeCount.moved(liked))
            InteractAction.COLLECT -> copy(collected = on, favoriteCount = favoriteCount.moved(collected))
            InteractAction.FOLLOW -> copy(followed = on)
            else -> null
        }
    }

    internal fun authorIdOf(s: PlaySession): String =
        s.authorId.ifEmpty {
            playbackQueue?.current?.takeIf { it.id == s.id }?.creatorAuthorId
                ?: playOrigin?.takeIf { it.source == s.source && it.id == s.id }?.creatorAuthorId
                ?: ""
        }

    /** 收藏 on a player: YouTube picks 稍后观看 or a playlist (#758), every other mode toggles its collect. */
    fun collectFromPlayer() {
        if (playback.session?.source == Mode.YOUTUBE) openCollectFolders() else interact(InteractAction.COLLECT)
    }

    /** The 加入播放列表 picker for the playing YouTube video (#758); null while it is closed. */
    internal var collectFolderPicker by mutableStateOf<CollectFolderPicker?>(null)
        private set

    /** 收藏 on a YouTube video: a picker of 稍后观看 and the account's playlists, each saying whether it holds the video. */
    fun openCollectFolders() {
        val s = playback.session ?: return
        val c = client ?: return
        collectFolderPicker = CollectFolderPicker(s.source, s.id)
        if ((remote as? RemoteState.Modal)?.kind != ModalKind.COLLECT_FOLDERS) intent(UiIntent.OpenModal(ModalKind.COLLECT_FOLDERS))
        viewModelScope.launch {
            val loaded = runCatching { c.collectFolders(s.source, s.id) }.fold({ Load.Ready(it) }, { Load.Failed(errorOf(it)) })
            updateCollectFolderPicker(s.id) { it.copy(folders = loaded) }
        }
    }

    /** Puts the video in [folder] or takes it out, at once on screen; a failure puts it back and says why. */
    fun toggleCollectFolder(folder: CollectFolder) {
        val p = collectFolderPicker ?: return
        val c = client ?: return
        if (folder.id in p.pending) return
        val on = !folder.contains
        updateCollectFolderPicker(p.videoId) { it.withFolder(folder.id, on).copy(pending = it.pending + folder.id) }
        viewModelScope.launch {
            runCatching { c.interact(InteractRequest(p.source, p.videoId, InteractAction.COLLECT, on, folderId = folder.id)) }
                .onSuccess { a ->
                    updateCollectFolderPicker(p.videoId) { it.copy(pending = it.pending - folder.id) }
                    // The player's 收藏 shows 稍后观看, as a plain collect does.
                    val s = playback.session
                    if (folder.id == WATCH_LATER_FOLDER && s?.source == p.source && s.id == p.videoId) playback.updateActions(s.actions.copy(collected = a.collected))
                    feeds.remove(feedKey(p.source, "library"))
                    showToast(if (on) "已加入「${folder.title}」" else "已从「${folder.title}」移除")
                }
                .onFailure { e ->
                    updateCollectFolderPicker(p.videoId) { it.withFolder(folder.id, !on).copy(pending = it.pending - folder.id) }
                    showError(e, prefix = if (on) "加入「${folder.title}」失败：" else "移出「${folder.title}」失败：")
                }
        }
    }

    /** Makes a playlist named [title] holding the video, and lists it checked. */
    fun createCollectFolder(title: String) {
        val p = collectFolderPicker ?: return
        val c = client ?: return
        val name = title.trim()
        if (name.isEmpty() || p.creating) return
        updateCollectFolderPicker(p.videoId) { it.copy(creating = true) }
        viewModelScope.launch {
            runCatching { c.createCollectFolder(p.source, CollectFolderCreate(name, id = p.videoId)) }
                .onSuccess { f ->
                    val made = f.copy(title = f.title.ifEmpty { name }, contains = true)
                    updateCollectFolderPicker(p.videoId) { picker ->
                        picker.copy(creating = false, folders = picker.folders.valueOrNull?.let { Load.Ready(it + made) } ?: picker.folders)
                    }
                    feeds.remove(feedKey(p.source, "library"))
                    showToast("已新建「${made.title}」并加入")
                }
                .onFailure { e ->
                    updateCollectFolderPicker(p.videoId) { it.copy(creating = false) }
                    showError(e, prefix = "新建播放列表失败：")
                }
        }
    }

    /** Applies [change] to the picker while it is still open on [videoId]. */
    private fun updateCollectFolderPicker(videoId: String, change: (CollectFolderPicker) -> CollectFolderPicker) {
        collectFolderPicker?.takeIf { it.videoId == videoId }?.let { collectFolderPicker = change(it) }
    }

    private fun actionToast(source: Mode, action: InteractAction, a: PlayActions) = when (action) {
        InteractAction.LIKE -> if (a.liked) "已点赞" else "已取消点赞"
        InteractAction.COLLECT -> if (source == Mode.XIMALAYA) {
            if (a.collected) "已订阅" else "已取消订阅"
        } else if (source == Mode.YOUTUBE) {
            if (a.collected) "已加入稍后观看" else "已从稍后观看移除"
        } else {
            if (a.collected) "已收藏" else "已取消收藏"
        }
        InteractAction.FOLLOW -> if (a.followed) "已关注" else "已取消关注"
        InteractAction.COIN -> "已投币"
        InteractAction.TRIPLE -> "三连成功"
        InteractAction.DISLIKE -> getApplication<Application>().getString(R.string.dy_video_hidden)
        InteractAction.BLOCK -> "将不再推荐这个频道"
        InteractAction.REMOVE_RECENT -> getApplication<Application>().getString(R.string.fanqie_recent_removed)
    }

    // --- live ---

    internal fun liveRequestFor(card: MediaCard): PlayRequest {
        val preferred = livePreferredQualityBySource[card.source]
            ?: playback.request?.takeIf { playback.session?.isLive == true && it.source == card.source }?.quality
        return requestFor(card).copy(quality = preferred.orEmpty())
    }

    private fun resetLiveRecoveryState() {
        liveRecoveryRoomKey = ""
        liveAutoDowngradeCount = 0
        liveReopenedAtMs = null
    }

    private fun ensureLiveRecoveryRoom(session: PlaySession) {
        val key = "${session.source.id}|${session.id}"
        if (liveRecoveryRoomKey != key) {
            liveRecoveryRoomKey = key
            liveAutoDowngradeCount = 0
            liveReopenedAtMs = null
        }
    }

    internal fun onLivePlayerError(e: PlaybackException): Boolean {
        val s = playback.session ?: return false
        val r = playback.request ?: return false
        if (!s.isLive) return false
        ensureLiveRecoveryRoom(s)
        // A 4xxx is the decoder's, which the same stream would fail again.
        if (e.errorCode / 1000 != 4 && reopenLiveOnce(r)) return true
        val next = nextLowerLiveQuality(s.qualities)
        if (next == null || liveAutoDowngradeCount >= MAX_LIVE_AUTO_DOWNGRADES) return reopenLiveOnce(r)
        liveAutoDowngradeCount++
        showToast("直播流中断，已自动切换至${next.label}")
        playback.prepareSwitch(playOrigin)
        resolve(r.copy(quality = next.id), startAtSec = null)
        return true
    }

    /**
     * Opens the room again at the quality it has: a connection that broke once says nothing of the quality (#1959).
     * False when that was done in the last [LIVE_REOPEN_REARM_MS], so what follows is not by chance.
     */
    private fun reopenLiveOnce(r: PlayRequest): Boolean {
        val now = SystemClock.elapsedRealtime()
        if (liveReopenedAtMs.let { it != null && now - it < LIVE_REOPEN_REARM_MS }) return false
        liveReopenedAtMs = now
        playback.prepareSwitch(playOrigin)
        resolve(r, startAtSec = null)
        return true
    }

    internal fun onLivePlayerStall(): Boolean {
        val s = playback.session ?: return false
        val r = playback.request ?: return false
        if (!s.isLive) return false
        ensureLiveRecoveryRoom(s)
        val next = nextLowerLiveQuality(s.qualities) ?: return reopenLiveOnce(r)
        if (liveAutoDowngradeCount >= MAX_LIVE_AUTO_DOWNGRADES) return false
        liveAutoDowngradeCount++
        showToast("网络卡顿，已自动降低画质至${next.label}")
        resolve(r.copy(quality = next.id), startAtSec = null)
        return true
    }

    fun reconnectLive() {
        val r = playback.request ?: return
        resetLiveRecoveryState()
        playback.prepareSwitch(playOrigin)
        showToast("正在刷新重连直播…")
        resolve(r, startAtSec = null)
    }

    /** [keepLive]: the other rooms of a live grid go on playing beside this one (#1508). */
    fun playLiveChannel(index: Int, keepLive: Boolean = false) {
        val l = liveList ?: return
        val card = l.flat.getOrNull(index) ?: return
        liveList = l.copy(index = index)
        playOrigin = card
        resetLiveRecoveryState()
        playback.resetLiveRecovery()
        val request = liveRequestFor(card)
        resolve(if (keepLive) request.copy(keepLive = true) else request)
    }

    /** ↑↓, CH± or a swipe on live (#352): the channel's name shows at once, before its stream resolves. */
    private fun liveStep(delta: Int) {
        val l = liveList ?: return
        val i = l.step(delta) ?: return showToast("没有别的直播可以切换")
        val card = l.flat[i]
        showToast("${i + 1}/${l.flat.size}  " + listOf(card.author, card.title).filter { it.isNotEmpty() }.joinToString(" · "))
        playLiveChannel(i)
    }

    /** MyTV live channels become cards so every live source shares one player path. */
    fun playTvboxLive(groups: List<LiveGroup>, groupIndex: Int, channelIndex: Int) {
        val asCards = groups.map { g ->
            g.name to g.channels.map { ch ->
                // The channel id is a full MyTV id (`live:` prefix); the core resolves its URLs.
                MediaCard(source = Mode.TVBOX, id = ch.id, title = ch.name, cover = ch.logo, isLive = true)
            }
        }
        val flatIndex = asCards.take(groupIndex).sumOf { it.second.size } + channelIndex
        liveList = LiveList(asCards, flatIndex)
        restoreFocusKey = lastFocusKey
        playOrigin = asCards[groupIndex].second[channelIndex]
        play(requestFor(asCards[groupIndex].second[channelIndex]), live = true)
    }

    // ---------------------------------------------------------------- search

    /**
     * On touch, search opened from another page starts clean: the last words and results go (#1954). A video, detail
     * or author opened from the results covers the search page without leaving it, so Back finds them as they were.
     */
    private fun startCleanSearch() {
        if (!touchRouting || page == Page.SEARCH) return
        searchJob?.cancel()
        suggestJob?.cancel()
        clearAiSearch()
        search = SearchUi(layout = search.layout)
    }

    /** Opens the top-left global search pane (unlocked, supports all-sources aggregation). */
    fun openGlobalSearch() {
        startCleanSearch()
        searchReturnPage = null
        searchReturnFocusKey = null
        if (search.lockedMode != null) {
            searchJob?.cancel()
            suggestJob?.cancel()
            search = search.copy(lockedMode = null, submission = null, suggest = SuggestResponse())
        }
        showPage(Page.SEARCH)
    }

    /** The touch dock's 搜索 tab, in all platforms or, with [searchTabInMode], the one browsed; clean when it is come to from another tab. */
    fun openSearchTab() {
        val scope = mode.takeIf { searchTabInMode && modeSupportsSearch(it, modeInfo(it)) }
        val stays = page == Page.SEARCH && searchTabInMode
        startCleanSearch()
        searchReturnPage = null
        searchReturnFocusKey = null
        if (!stays && search.lockedMode != scope) search = search.copy(lockedMode = scope)
        showPage(Page.SEARCH)
    }

    /**
     * Opens search strictly locked to [targetMode] from the right-pane header or context menu (#469).
     * Pressing Back returns cleanly to [returnPage] instead of jumping to the left rail.
     */
    fun openModeSearch(
        targetMode: Mode = mode,
        returnPage: Page = if (page == Page.SEARCH) (searchReturnPage ?: Page.FEED) else page,
    ) {
        if (!modeSupportsSearch(targetMode, modeInfo(targetMode))) return
        val openedFrom = if (page == Page.SEARCH) search.openedFrom else currentPlayerCard()?.takeIf { inShortFeed }
        startCleanSearch()
        if (remote !is RemoteState.Browse) {
            leaveOverlays()
        }
        searchJob?.cancel()
        suggestJob?.cancel()
        val restoreKey = if (returnPage == Page.FEED || returnPage == Page.HISTORY) {
            (focusedTarget as? FocusedTarget.Card)?.takeIf { it.fromPage == returnPage }?.focusKey ?: lastFocusKey
        } else {
            null
        }
        searchReturnPage = returnPage
        searchReturnFocusKey = restoreKey
        search = SearchUi(layout = search.layout, lockedMode = targetMode, openedFrom = openedFrom)
        focusedTarget = FocusedTarget.ContentOther
        restoreFocusKey = null
        page = Page.SEARCH
        if (remote != RemoteState.BrowseContent) {
            remote = RemoteState.BrowseContent
        }
        loadSuggest(immediate = true)
    }

    /** Leaves the player to search [word] on [mode], as a tap on 大家都在搜 over Douyin's comments does (#1683). */
    fun searchFor(word: String, mode: Mode) {
        openModeSearch(mode)
        setSearchText(word)
        submitSearch(word)
    }

    /** Exits locked single-mode search and returns focus to the browse pane it came from (#469). */
    fun exitModeSearch(): Boolean {
        if (page != Page.SEARCH || search.lockedMode == null) return false
        searchJob?.cancel()
        suggestJob?.cancel()
        val dest = searchReturnPage ?: Page.FEED
        val restore = searchReturnFocusKey
        searchReturnPage = null
        searchReturnFocusKey = null
        search = search.copy(lockedMode = null)
        page = dest
        restoreFocusKey = restore ?: FOCUS_FIRST
        _focus.tryEmit(Effect.FocusContent)
        return true
    }

    /** An on-screen key or a remote's number key: types it, or opens its T9 letter picker. */
    fun pressKey(key: String) = edit(search.press(key))
    fun pickLetter(char: String) = edit(search.pick(char))
    fun cancelPick() = edit(search.cancelPick())
    fun backspace() = edit(search.backspace())
    fun setSearchText(text: String) = edit(search.withText(text))
    fun clearInput() = setSearchText("")
    fun toggleKeyboard() = edit(search.toggleLayout())

    /** The search box has focus, so the keys a keyboard types go into it, not to T9 (#1203). */
    var searchFieldFocused = false

    private fun edit(next: SearchUi) {
        val typed = next.text != search.text
        if (!typed) {
            search = next
            return
        }
        searchJob?.cancel()
        search = next.copy(submission = null)
        loadSuggest()
    }

    private var suggestJob: Job? = null
    private var searchJob: Job? = null

    private fun loadSuggest(immediate: Boolean = false) {
        val c = client ?: return
        val q = search.text
        val targetMode = search.lockedMode ?: mode
        suggestJob?.cancel()
        suggestJob = viewModelScope.launch {
            if (!immediate) delay(250)
            runCatching { c.suggest(q, targetMode) }.onSuccess {
                ensureActive()
                if ((search.lockedMode ?: mode) == targetMode) {
                    search = search.withSuggest(it)
                }
            }
        }
    }

    fun submitSearch(query: String, allSources: Boolean = false) {
        val q = query.trim()
        if (q.isEmpty()) return
        val targetMode = search.lockedMode ?: if (allSources) null else mode
        runSearch(SearchSubmission(q, targetMode))
    }

    fun retrySearch() {
        search.submission?.let { runSearch(SearchSubmission(it.query, it.mode, filter = it.filter, offered = it.filterGroups, bookFilter = it.bookFilter)) }
    }

    /** Narrows the books shown by [key]'s option [value], without searching again; "" is all of them. */
    fun setBookFilter(key: String, value: String) {
        val sub = search.submission ?: return
        search = search.copy(submission = sub.copy(bookFilter = (sub.bookFilter + (key to value)).filterValues { it.isNotEmpty() }))
    }

    fun clearBookFilter() {
        search = search.copy(submission = search.submission?.copy(bookFilter = emptyMap()))
    }

    /** Searches the same words again with [key]'s option [value] picked; "" is the group's default. */
    fun setSearchFilter(key: String, value: String) {
        val sub = search.submission ?: return
        if (sub.mode == null || (sub.filter[key] ?: "") == value) return
        runSearch(SearchSubmission(sub.query, sub.mode, filter = (sub.filter + (key to value)).filterValues { it.isNotEmpty() }, offered = sub.filterGroups))
    }

    private fun runSearch(submission: SearchSubmission) {
        val c = client ?: return
        val current = search.submission
        if (current?.load == Load.Loading && current.query == submission.query && current.mode == submission.mode && current.filter == submission.filter) return
        suggestJob?.cancel()
        searchJob?.cancel()
        search = search.copy(submission = submission)
        searchJob = viewModelScope.launch {
            val result = runCatching { c.search(submission.query, submission.mode, filter = submission.filter, staged = true) }
            ensureActive()
            val load = result.fold({ Load.Ready(it) }, { Load.Failed(errorOf(it)) })
            val recent = (listOf(submission.query) + search.suggest.recent).distinct().take(20)
            search = search.copy(submission = submission.copy(load = load), suggest = search.suggest.copy(recent = recent))
            // The accounts and live rooms go above the videos, which did not wait for them (#1690).
            val rest = load.valueOrNull?.sections?.firstOrNull { it.restCursor.isNotEmpty() }?.restCursor ?: return@launch
            val more = runCatching { c.search(submission.query, submission.mode, rest) }.getOrNull()?.sections.orEmpty().filter { it.items.isNotEmpty() }
            ensureActive()
            val now = search.submission ?: return@launch
            val shown = now.load.valueOrNull ?: return@launch
            search = search.copy(submission = now.copy(load = Load.Ready(shown.copy(sections = more + shown.sections))))
        }
    }

    /** Appends the next page for a search section using its [SearchSection.nextCursor]. */
    fun loadMoreSearch(section: SearchSection, retry: Boolean = false) {
        val c = client ?: return
        val sub = search.submission ?: return
        val ready = sub.load.valueOrNull ?: return
        val key = section.sectionKey
        val latest = ready.sections.firstOrNull { it.sectionKey == key } ?: return
        if (latest.nextCursor.isEmpty() || latest.nextCursor != section.nextCursor || key in sub.loadingMoreKeys) return
        if (latest.error.isNotEmpty() && !retry) return
        val owner = searchJob
        search = search.copy(submission = sub.copy(loadingMoreKeys = sub.loadingMoreKeys + key))
        val query = sub.query
        val mode = sub.mode
        val cursor = latest.nextCursor
        val filter = if (mode != null) sub.filter else emptyMap()
        viewModelScope.launch {
            val result = runCatching { c.search(query, latest.source, cursor, filter) }
            val curSub = search.submission ?: return@launch
            if (owner !== searchJob || curSub.query != query || curSub.mode != mode) return@launch
            val curReady = curSub.load.valueOrNull
            val nextKeys = curSub.loadingMoreKeys - key
            if (curReady == null) {
                search = search.copy(submission = curSub.copy(loadingMoreKeys = nextKeys))
                return@launch
            }
            val sections = result.getOrNull()?.sections.orEmpty()
            val nextSection = sections.firstOrNull { it.sectionKey == key }
                ?: sections.singleOrNull()?.takeIf { it.source == latest.source && (it.error.isNotEmpty() || latest.kind.isEmpty()) }
                ?: latest.copy(items = emptyList(), error = result.exceptionOrNull()?.let { errorOf(it).message } ?: "未收到下一页，请重试", errorCode = "", verify = null)
            val merged = curReady.mergeSectionPage(key, nextSection)
            search = search.copy(submission = curSub.copy(load = Load.Ready(merged), loadingMoreKeys = nextKeys))
            val qKey = searchQueueFeedKey(query, key)
            playbackQueue?.let { q -> if (q.feedKey == qKey) playbackQueue = q.append(nextSection.items) }
        }
    }

    private fun loadMoreSearchByFeedKey(feedKey: String) {
        val sub = search.submission ?: return
        val ready = sub.load.valueOrNull ?: return
        val section = ready.sections.firstOrNull { searchQueueFeedKey(sub.query, it.sectionKey) == feedKey } ?: return
        loadMoreSearch(section)
    }

    private fun hasMoreSearchForFeedKey(feedKey: String): Boolean {
        val sub = search.submission ?: return false
        val ready = sub.load.valueOrNull ?: return false
        return ready.sections.firstOrNull { searchQueueFeedKey(sub.query, it.sectionKey) == feedKey }?.nextCursor?.isNotEmpty() == true
    }

    fun deleteRecent(query: String) {
        val c = client ?: return
        viewModelScope.launch {
            runCatching { c.deleteRecent(query) }.onSuccess { loadSuggest() }.onFailure(::showError)
        }
    }

    // ---------------------------------------------------------------- history

    private var historyJob: Job? = null

    fun refreshHistory(pulled: Boolean = false) {
        val c = client ?: return
        historyJob?.cancel()
        val job = viewModelScope.launch {
            val local = async { runCatching { c.history(remote = false) } }
            val remote = async { runCatching { c.history() } }
            val localResult = local.await()
            ensureActive()
            localResult.onSuccess {
                historyModes = it.modes
                historyFailed = it.failed
                history = Load.Ready(it.items)
            }.onFailure { history = Load.Failed(errorOf(it)) }
            remote.await().onSuccess {
                ensureActive()
                historyModes = it.modes
                historyFailed = it.failed
                history = Load.Ready(it.items)
            }
        }
        historyJob = job
        historyPulled = pulled
        job.invokeOnCompletion { if (historyJob === job) historyPulled = false }
        historyFilter?.let(::loadFilteredHistory)
    }

    private var filteredHistoryJob: Job? = null

    /** Shows [mode]'s records at once from [history], then all of them from the core; null shows every platform. */
    fun filterHistory(mode: Mode?) {
        historyFilter = mode
        filteredHistoryJob?.cancel()
        if (mode == null) return
        filteredHistory = history.valueOrNull?.let { all -> Load.Ready(all.filter { it.source == mode }) } ?: Load.Loading
        loadFilteredHistory(mode)
    }

    private fun loadFilteredHistory(mode: Mode) {
        val c = client ?: return
        filteredHistoryJob?.cancel()
        filteredHistoryJob = viewModelScope.launch {
            val result = runCatching { c.history(mode = mode) }
            ensureActive()
            filteredHistory = result.fold({ Load.Ready(it.items) }, { e -> filteredHistory.takeIf { it is Load.Ready } ?: Load.Failed(errorOf(e)) })
        }
    }

    /** Takes the records [gone] picks out of [history] and [filteredHistory] once the core has deleted them. */
    private fun dropHistory(gone: (MediaCard) -> Boolean) {
        history = history.valueOrNull?.let { list -> Load.Ready(list.filterNot(gone)) } ?: history
        filteredHistory = filteredHistory.valueOrNull?.let { list -> Load.Ready(list.filterNot(gone)) } ?: filteredHistory
    }

    private fun refreshHongguoHistory() {
        refreshHistory()
        if (page != Page.FEED || mode != Mode.HONGGUO || channelId != "track") return
        // The list stays up while it is read again (#1819): blanked, it lost a TV's focus to the rail (#1836).
        reloadFeed()
    }

    /** 无痕模式 was switched: the core now leaves the watch history out of [HISTORY_FEEDS], or lists it again (#1151). */
    private fun reloadHistoryFeeds() {
        HISTORY_FEEDS.forEach(feeds::remove)
        hero = null // may be a record focused before
        channelId?.takeIf { feedKey(mode, it) in HISTORY_FEEDS }?.let { ensureFeed(mode, it) }
    }

    /**
     * Pulls Hongguo cloud history into the local core store when signed in,
     * then refreshes unified history and the active 追剧 tab (#505 D-3 / D-4).
     */
    internal fun syncHongguoCloud(force: Boolean = false) {
        val c = client ?: return
        if (hongguoCloudSyncJob?.isActive == true) return
        val now = cloudSyncClockMs()
        if (!force && lastHongguoCloudSyncMs != Long.MIN_VALUE && now - lastHongguoCloudSyncMs < HONGGUO_CLOUD_SYNC_DEBOUNCE_MS) return
        lastHongguoCloudSyncMs = now
        hongguoCloudSyncJob = viewModelScope.launch {
            val status = runCatching { c.authStatus() }.getOrNull() ?: return@launch
            if (status.modes[Mode.HONGGUO.id]?.signedIn != true) return@launch
            val synced = runCatching { c.syncHongguo() }.isSuccess
            if (!synced) return@launch
            refreshHongguoHistory()
        }
    }

    fun deleteHongguoReservation(card: MediaCard) {
        if (!card.isHongguoReservation) return
        val c = client ?: return
        val online = card.hongguoReservationOnline
        val itemId = card.hongguoSubscribeItemId
        viewModelScope.launch {
            runCatching { c.deleteHongguoReservation(itemId = itemId, seriesId = card.id, online = online) }
                .onSuccess {
                    hongguoReservations.forget(card)
                    dropHongguoReservationCard(card)
                    showToast(if (online) "已从「已上线」移除「${card.title}」" else "已取消预约「${card.title}」")
                }
                .onFailure(::showError)
        }
    }

    /** Takes a cancelled reservation out of 我的预约 as shown. */
    internal fun dropHongguoReservationCard(card: MediaCard) {
        feeds.remove(feedKey(Mode.HONGGUO, MyList.DRAMAS_RESERVED.channel)) // on show, 我的 reads it again
        val key = feedKey(Mode.HONGGUO, "track")
        val st = feeds[key]?.takeIf { it.filter["track"] == "reservations" } ?: return
        val ready = st.load.valueOrNull ?: return
        val items = ready.items.filterNot { it.id == card.id || it.hongguoSubscribeItemId == card.hongguoSubscribeItemId }
        // The remote stood on the card that goes: it moves to the first one left (#1795).
        val stoodOn = (focusedTarget as? FocusedTarget.Card)?.takeIf { it.feedKey == key }
        if (!touchRouting && remote == RemoteState.BrowseContent && stoodOn != null && items.none { it.id == stoodOn.card.id }) {
            restoreFocusKey = FOCUS_FIRST
        }
        feeds[key] = st.copy(load = Load.Ready(ready.copy(items = items)))
    }

    internal fun refreshHongguoReservationTab() {
        if (feeds[feedKey(Mode.HONGGUO, "track")]?.filter?.get("track") == "reservations") refreshFeed(Mode.HONGGUO, "track")
    }

    /** Whether [list] is the 稍后观看 shelf of YouTube's 媒体库. */
    internal fun isYouTubeWatchLater(list: List<MediaCard>): Boolean =
        feeds[feedKey(Mode.YOUTUBE, "library")]?.load?.valueOrNull?.shelves
            ?.any { it.id == YOUTUBE_WATCH_LATER && it.items === list } == true

    fun removeFromWatchLater(card: MediaCard) {
        val c = client ?: return
        viewModelScope.launch {
            runCatching { c.interact(InteractRequest(Mode.YOUTUBE, card.id, InteractAction.COLLECT, false, card.authorId)) }
                .onSuccess {
                    dropFromLibraryShelf(YOUTUBE_WATCH_LATER, card.id)
                    showToast("已从稍后观看移除「${card.title}」")
                }
                .onFailure(::showError)
        }
    }

    /** Takes [cardId] out of the YouTube 媒体库 shelf [shelfId] as shown. */
    private fun dropFromLibraryShelf(shelfId: String, cardId: String) {
        val key = feedKey(Mode.YOUTUBE, "library")
        val st = feeds[key] ?: return
        val page = st.load.valueOrNull ?: return
        val shelves = page.shelves.map { sh -> if (sh.id == shelfId) sh.copy(items = sh.items.filterNot { it.id == cardId }) else sh }
        feeds[key] = st.copy(load = Load.Ready(page.copy(shelves = shelves)))
    }

    var importingBooks by mutableStateOf(false)
        private set

    /** Copies the picked TXT and EPUB files onto 番茄's shelf (#1478). */
    fun importLocalBooks(uris: List<Uri>) {
        val c = client ?: return
        if (uris.isEmpty() || importingBooks) return
        val resolver = getApplication<Application>().contentResolver
        importingBooks = true
        viewModelScope.launch {
            var done = 0
            var last = ""
            var failure: Throwable? = null
            for (uri in uris) {
                runCatching { withContext(Dispatchers.IO) { c.importBook(resolver.bookFileName(uri), DocumentBody(resolver, uri)) } }
                    .onSuccess { done++; last = it.title }
                    .onFailure { failure = it }
            }
            importingBooks = false
            if (done > 0) {
                invalidateFanqieShelves()
                showToast(if (done == 1) "已导入《$last》" else "已导入 $done 本书")
            }
            failure?.let { showToast("导入失败：${errorOf(it).message}") }
        }
    }

    fun removeFanqieRecent(card: MediaCard) {
        val c = client ?: return
        val request = InteractRequest(Mode.FANQIE, card.id, InteractAction.REMOVE_RECENT)
        viewModelScope.launch {
            runCatching { c.interact(request) }
                .onSuccess {
                    val key = feedKey(Mode.FANQIE, "recent")
                    val st = feeds[key] ?: return@onSuccess
                    val page = st.load.valueOrNull ?: return@onSuccess
                    val items = page.items.filterNot { item -> item.id == card.id }
                    feeds[key] = st.copy(load = Load.Ready(page.copy(items = items)), refreshing = false)
                    showToast(actionToast(card.source, request.action, it))
                }
                .onFailure(::showError)
        }
    }

    /** Whether [list] is the 观看记录 shelf of YouTube's 媒体库. */
    internal fun isYouTubeHistory(list: List<MediaCard>): Boolean =
        feeds[feedKey(Mode.YOUTUBE, "library")]?.load?.valueOrNull?.shelves
            ?.any { it.id == YOUTUBE_HISTORY && it.items === list } == true

    /**
     * 删除这条记录 in YouTube's 观看记录 (#758): Core takes it out of the account's history by its card's
     * token, and out of this device's records.
     */
    fun removeYouTubeHistory(card: MediaCard) {
        val c = client ?: return
        viewModelScope.launch {
            runCatching { c.deleteHistory(Mode.YOUTUBE, card.id) }
                .onSuccess {
                    dropFromLibraryShelf(YOUTUBE_HISTORY, card.id)
                    dropHistory { it.source == Mode.YOUTUBE && it.id == card.id }
                    showToast("已从观看记录中删除「${card.title}」")
                }
                .onFailure(::showError)
        }
    }

    /** 清空观看记录 (#758): every YouTube record on this device; the account's own history is YouTube's to keep. */
    fun clearYouTubeHistory() {
        val c = client ?: return
        viewModelScope.launch {
            runCatching { c.clearHistory(Mode.YOUTUBE) }
                .onSuccess {
                    dropHistory { it.source == Mode.YOUTUBE }
                    showToast("已清空本机的 YouTube 观看记录")
                }
                .onFailure(::showError)
        }
    }

    /**
     * Whether a YouTube card in [feedKey] is a recommendation, which 不感兴趣 and 不看此频道 apply to: Core
     * leaves them out of 首页 and the topic tabs, not 订阅 or 媒体库 (#758).
     */
    internal fun canHideYouTube(card: MediaCard, feedKey: String?): Boolean =
        card.source == Mode.YOUTUBE && !card.isLive && feedKey != null && feedKey.startsWith("${Mode.YOUTUBE.id}/") &&
            feedKey.substringAfter('/') !in setOf("library", YOUTUBE_SUBS)

    /**
     * 不感兴趣 ([channel] false) or 不看此频道 on a YouTube recommendation (#758): the video, or every video of
     * its channel, leaves the recommendations shown at once, and comes back if Core refuses.
     */
    fun hideYouTube(card: MediaCard, channel: Boolean) {
        val c = client ?: return
        if (channel && card.authorId.isEmpty()) return
        val gone: (MediaCard) -> Boolean = if (channel) { it -> it.authorId == card.authorId } else { it -> it.id == card.id }
        val removed = mutableMapOf<String, Pair<FeedState, FeedState>>()
        for ((key, state) in feeds.toList()) {
            if (!canHideYouTube(card, key)) continue
            val page = state.load.valueOrNull ?: continue
            val items = page.items.filterNot { it.source == Mode.YOUTUBE && gone(it) }
            if (items.size == page.items.size) continue
            val updated = state.copy(load = Load.Ready(page.copy(items = items)))
            removed[key] = state to updated
            feeds[key] = updated
        }
        val what = if (channel) "不看此频道" else "不感兴趣"
        showToast(if (channel) "将不再推荐「${card.author.ifBlank { "这个频道" }}」的视频" else "已减少此类推荐")
        viewModelScope.launch {
            val action = if (channel) InteractAction.BLOCK else InteractAction.DISLIKE
            runCatching { c.interact(InteractRequest(Mode.YOUTUBE, card.id, action, true, card.authorId)) }.onFailure { e ->
                removed.forEach { (key, states) -> if (feeds[key] === states.second) feeds[key] = states.first }
                showError(e, prefix = "${what}失败：")
            }
        }
    }

    /** Whether [feedKey] shows 红果's 最近观看, whose cards 从历史记录移除 deletes. */
    internal fun isHongguoRecent(feedKey: String?): Boolean =
        feedKey == feedKey(Mode.HONGGUO, "track") && feeds[feedKey]?.filter?.get("track") == "recent" ||
            feedKey == feedKey(Mode.HONGGUO, MyList.DRAMAS_WATCHED.channel)

    fun deleteHistory(card: MediaCard) = deleteHistory(listOf(card))

    /**
     * Deletes [cards]' records one by one, stopping at the first failure; those deleted leave 继续观看
     * either way, and [done] runs when all are.
     */
    internal fun deleteHistory(cards: List<MediaCard>, done: () -> Unit = {}) {
        val c = client ?: return
        viewModelScope.launch {
            val deleted = mutableListOf<MediaCard>()
            val failure = cards.firstNotNullOfOrNull { card ->
                runCatching { card.seasonIds.forEach { c.deleteHistory(card.source, it) } }
                    .onSuccess { deleted += card }
                    .exceptionOrNull()
            }
            val gone = deleted.flatMapTo(HashSet()) { card -> card.seasonIds.map { historyPickKey(card.copy(id = it)) } }
            if (gone.isNotEmpty()) {
                historyJob?.cancel()
                filteredHistoryJob?.cancel()
                val sources = deleted.mapTo(HashSet()) { it.source.id }
                HISTORY_FEEDS.filter { it.substringBefore('/') in sources }.forEach(feeds::remove)
            }
            dropHistory { historyPickKey(it) in gone }
            historyPicks = historyPicks?.minus(gone)
            val hongguo = deleted.filter { it.source == Mode.HONGGUO }.mapTo(HashSet()) { it.id }
            if (hongguo.isNotEmpty()) {
                val key = feedKey(Mode.HONGGUO, "track")
                feeds[key]?.let { st ->
                    val ready = st.load.valueOrNull
                    if (ready != null && st.filter["track"] == "recent") {
                        feeds[key] = st.copy(
                            load = Load.Ready(ready.copy(items = ready.items.filterNot { it.id in hongguo })),
                        )
                    }
                }
            }
            if (failure != null) return@launch showError(failure)
            showToast(if (deleted.size == 1) "已删除「${deleted[0].title}」的观看记录" else "已删除 ${deleted.size} 条观看记录")
            done()
        }
    }

    /**
     * 继续观看's 批量删除 (#887): the records picked, by [historyPickKey], or null outside it.
     * OK on a card picks or unpicks it there; Back leaves it.
     */
    var historyPicks by mutableStateOf<Set<String>?>(null)
        private set

    internal fun historyPickKey(card: MediaCard) = "${card.source.id}:${card.id}"

    fun startHistoryPicks(first: MediaCard? = null) {
        historyPicks = setOfNotNull(first?.let(::historyPickKey))
    }

    /**
     * Leaves 批量删除 with focus on the card last focused, the first after a delete moved them:
     * the pick buttons that may hold it leave with the mode, and the rail would take it.
     */
    fun endHistoryPicks(afterDelete: Boolean = false) {
        if (historyPicks == null) return
        historyPicks = null
        val last = (focusedTarget as? FocusedTarget.Card)?.takeIf { it.fromPage == Page.HISTORY && !afterDelete }
        restoreFocusKey = last?.focusKey ?: FOCUS_FIRST
    }

    fun toggleHistoryPick(card: MediaCard) {
        val picks = historyPicks ?: return
        val key = historyPickKey(card)
        historyPicks = if (key in picks) picks - key else picks + key
    }

    /** Picks every record shown, or none when all are picked already. */
    fun toggleAllHistoryPicks(shown: List<MediaCard> = history.valueOrNull.orEmpty()) {
        val picks = historyPicks ?: return
        val all = shown.mapTo(LinkedHashSet(), ::historyPickKey)
        historyPicks = if (picks.containsAll(all)) emptySet() else all
    }

    fun deletePickedHistory(shown: List<MediaCard> = history.valueOrNull.orEmpty()) {
        val picks = historyPicks ?: return
        val cards = shown.filter { historyPickKey(it) in picks }.distinctBy(::historyPickKey)
        if (cards.isEmpty()) return showToast("请先选择要删除的记录")
        deleteHistory(cards) { endHistoryPicks(afterDelete = true) }
    }

    // ---------------------------------------------------------------- app update (#304)

    var update by mutableStateOf<UpdateUi>(UpdateUi.Idle)
        private set
    private var updateJob: Job? = null
    private var updateCheckedAtMs: Long = 0L

    fun checkUpdate() {
        val c = client ?: return
        if (update is UpdateUi.Checking || update is UpdateUi.Downloading || (update as? UpdateUi.Ready)?.installing == true) return
        update = UpdateUi.Checking
        updateJob?.cancel()
        updateJob = viewModelScope.launch {
            val res = runCatching { c.checkUpdate(listOfNotNull(runningAbi(getApplication()))) }
                .onFailure { if (it is CancellationException) throw it }
            ensureActive()
            if (res.isSuccess) updateCheckedAtMs = System.currentTimeMillis()
            update = res.fold(::checked) { UpdateUi.Failed("检查失败：" + errorOf(it).message) }
        }
    }

    /** Re-checks for the newest release before downloading so updates jump straight to latest. */
    fun downloadUpdate() {
        val c = client ?: return
        val prev = update.release ?: return
        if (update is UpdateUi.Downloading) return
        update = UpdateUi.Downloading(prev, 0, 0)
        updateJob?.cancel()
        updateJob = viewModelScope.launch {
            // A re-check that fails leaves the release already found: the core still holds its
            // SHA-256, and a flaky check no longer turns 发现新版本 into 检查失败 (#945).
            val latest = runCatching { c.checkUpdate(listOfNotNull(runningAbi(getApplication()))) }
                .onFailure { if (it is CancellationException) throw it }
                .getOrNull()
            ensureActive()
            val u = if (latest == null) {
                prev
            } else {
                updateCheckedAtMs = System.currentTimeMillis()
                val refreshed = checked(latest)
                if (refreshed !is UpdateUi.Found) {
                    update = refreshed
                    return@launch
                }
                refreshed.update
            }
            update = UpdateUi.Downloading(u, 0, 0)
            var d = runCatching { c.startUpdateDownload(u.asset) }
                .getOrElse {
                    if (it is CancellationException) throw it
                    ensureActive()
                    update = UpdateUi.Failed("下载失败：" + errorOf(it).message, u)
                    return@launch
                }
            while (true) {
                ensureActive()
                update = downloadStep(u, d)
                if (d.state != "downloading") break
                delay(500)
                d = runCatching { c.updateDownload() }
                    .getOrElse {
                        if (it is CancellationException) throw it
                        ensureActive()
                        update = UpdateUi.Failed("下载失败：" + errorOf(it).message, u)
                        return@launch
                    }
            }
            ensureActive()
            installUpdate()
        }
    }

    fun cancelUpdate() {
        val c = client ?: return
        val u = update.release ?: return
        updateJob?.cancel()
        update = UpdateUi.Found(u)
        viewModelScope.launch { runCatching { c.cancelUpdateDownload() } }
    }

    /** Opens the system installer on the checked APK, or asks for the permission Android 8 wants first. */
    fun installUpdate(force: Boolean = false) {
        val r = update as? UpdateUi.Ready ?: return
        if (r.installing) return
        val app = getApplication<Application>()
        val allowed = ApkInstall.allowed(app)
        if (!force && !allowed && !r.permissionAttempted) {
            update = r.copy(needsPermission = true, installing = false)
            return
        }
        update = r.copy(needsPermission = !allowed, installing = true)
        updateJob?.cancel()
        updateJob = viewModelScope.launch {
            val result = runCatching { withContext(Dispatchers.IO) { ApkInstall.start(app, File(r.path)) } }
                .getOrElse { t ->
                    if (t is CancellationException) throw t
                    ApkInstallResult.Failed(t.message ?: "启动安装失败")
                }
            val cur = update as? UpdateUi.Ready ?: return@launch
            update = when (result) {
                ApkInstallResult.SessionCommitted -> cur
                ApkInstallResult.StartedFallback -> cur.copy(installing = false)
                is ApkInstallResult.Failed -> installFailed(cur.update, result.message).also(::recordInstallFailure)
            }
        }
    }

    private fun onInstallEvent(event: ApkInstallEvent) {
        val (next, notice) = applyInstallEvent(update, event)
        if (next is UpdateUi.Failed && next !== update) recordInstallFailure(next)
        update = next
        if (notice != null) showToast(notice)
    }

    /** 诊断信息 keeps it once the update card has moved on (#1200). */
    private fun recordInstallFailure(failed: UpdateUi.Failed) = playback.diagnostics.record("update_install ${failed.message}")

    fun allowInstalls() {
        val ready = update as? UpdateUi.Ready
        if (ApkInstall.openPermissionSettings(getApplication())) {
            if (ready != null) update = ready.copy(permissionAttempted = true)
            return
        }
        if (ready != null) {
            update = ready.copy(permissionAttempted = true)
            showToast("打不开系统权限页，正在尝试直接调用安装器…")
            installUpdate(force = true)
        } else {
            showToast("请在系统设置 › 安全里允许 MyDouyin 安装未知应用")
        }
    }

    /** Back from background or system install-permission page (#505 D-3). */
    fun onResumed() {
        (update as? UpdateUi.Ready)?.let { r ->
            when {
                r.needsPermission && ApkInstall.allowed(getApplication()) -> installUpdate()
                r.installing && updateJob?.isActive != true -> update = r.copy(installing = false)
            }
        }
        syncHongguoCloud(force = false)
        hongguoReservations.checkWaiting()
    }

    // ---------------------------------------------------------------- settings & accounts

    fun saveProxyUrl(raw: String) {
        val trimmed = raw.trim()
        saveSettings({ it.copy(proxyUrl = trimmed) }) {
            showToast(if (trimmed.isEmpty()) "已清除代理，恢复跟随系统" else "代理已保存：$trimmed")
        }
    }

    fun updateSettings(transform: (TvSettings) -> TvSettings) = saveSettings(transform) {}

    /** [then] runs once the core has the new settings. */
    private fun saveSettings(transform: (TvSettings) -> TvSettings, then: () -> Unit) {
        val c = client ?: return
        val prev = settings
        val next = transform(prev)
        settings = next
        viewModelScope.launch {
            runCatching { c.saveSettings(next) }
                .onSuccess { applySavedSettings(prev, it); then() }
                .onFailure {
                    if (settings == next) settings = prev
                    showError(it)
                }
        }
    }

    /** Replaces the plugin-market subscriptions; [then] runs once the core reads them (#1828). */
    internal fun setPluginMarketUrls(urls: List<String>, then: () -> Unit) = saveSettings({ it.copy(pluginMarketURLs = urls) }, then)

    /** One tap from a type-3 error to the device's own DEX engine, then [retry] what failed (#747). */
    fun enableLocalT3(retry: () -> Unit) = saveSettings({ it.copy(tvboxLocalT3 = true) }, retry)

    private fun applySavedSettings(prev: TvSettings, saved: TvSettings) {
        settings = saved
        if (prev.backgroundPlayback != saved.backgroundPlayback) playback.followBackgroundSetting()
        if (prev.autoplayNext != saved.autoplayNext || prev.douyinPauseAtEnd != saved.douyinPauseAtEnd || prev.douyinLoopSingle != saved.douyinLoopSingle) playback.stopLooping()
        if (prev.skipAds != saved.skipAds || prev.douyinFilter != saved.douyinFilter) {
            if (touchRouting) refilterDouyinRecommend() else reloadDouyinRecommend()
        }
        if (prev.incognito != saved.incognito || prev.incognitoSources != saved.incognitoSources) {
            refreshHongguoHistory()
            reloadHistoryFeeds()
        }
        // The next video was resolved at the quality the core preferred then (#835, #758).
        if (prev.preferredQuality != saved.preferredQuality || prev.douyinLiveQuality != saved.douyinLiveQuality ||
            prev.youtubeQuality != saved.youtubeQuality || prev.hongguoResolution != saved.hongguoResolution ||
            prev.biliAudioQuality != saved.biliAudioQuality
        ) {
            clearPrefetched()
            if (inShortFeed && !playback.switching) prefetchNext()
        }
        if (prev.tvboxLocalT3 != saved.tvboxLocalT3) {
            bridge?.setLocalT3(saved.tvboxLocalT3)
            invalidateMode(Mode.TVBOX)
            refreshSources()
        }
        // The search tab keeps its results; a platform hidden since is not among them (#1876).
        val searched = search.submission
        val found = searched?.load?.valueOrNull
        if (prev.hiddenModes != saved.hiddenModes && searched?.mode == null && found != null) {
            val shown = found.copy(sections = found.sections.filter { it.source !in saved.hiddenModes })
            search = search.copy(submission = searched.copy(load = Load.Ready(shown)))
        }
        if (prev.hiddenDouyinPickTabs != saved.hiddenDouyinPickTabs) {
            val old = feeds.remove(feedKey(Mode.DOUYIN, "picks"))
            if (mode == Mode.DOUYIN && channelId == "picks" && "picks" !in saved.hiddenDouyinChannels) {
                loadFeed(Mode.DOUYIN, "picks", old?.filter.orEmpty())
            }
        }
        // The core's tabs follow 显示网盘页; reloading moves off 网盘 just hidden, to 发现 (#1152).
        if (prev.hideTvboxDisk != saved.hideTvboxDisk && mode == Mode.TVBOX) loadChannels(Mode.TVBOX)
        if (prev.hiddenDouyinChannels != saved.hiddenDouyinChannels) {
            saved.hiddenDouyinChannels.forEach { feeds.remove(feedKey(Mode.DOUYIN, it)) }
            // Reloading moves off a tab just hidden, to the first one shown.
            if (mode == Mode.DOUYIN) loadChannels(Mode.DOUYIN)
        }
    }

    /** The TV shows its lists as the core filtered them, so a rule changed there reads them again. */
    private fun reloadDouyinRecommend() = douyinRecommendations.forEach { (key, channel) ->
        val old = feeds.remove(key) ?: return@forEach
        if (mode == Mode.DOUYIN && channelId == channel) loadFeed(Mode.DOUYIN, channel, old.filter)
    }

    /** 抖音私信, null while closed (#703). */
    var dm by mutableStateOf<DmUi?>(null)
        private set
    private var dmInboxJob: Job? = null
    private var dmThreadJob: Job? = null

    fun openDms() {
        dm = DmUi()
        loadDmInbox(refresh = false)
    }

    fun refreshDms() = loadDmInbox(refresh = true)

    fun closeDms() {
        dmInboxJob?.cancel()
        dmThreadJob?.cancel()
        dm = null
    }

    /** Reads the inbox; a failed refresh keeps the list on screen and says why. */
    private fun loadDmInbox(refresh: Boolean) {
        val c = client ?: return
        dm = dm?.copy(refreshing = refresh) ?: return
        dmInboxJob?.cancel()
        dmInboxJob = viewModelScope.launch {
            val r = runCatching { c.dmInbox(refresh) }
            val cur = dm ?: return@launch
            val shown = cur.inbox as? Load.Ready
            dm = cur.copy(
                inbox = r.fold({ Load.Ready(it.conversations) }, { shown ?: Load.Failed(errorOf(it)) }),
                refreshing = false,
            )
            if (shown != null) r.exceptionOrNull()?.let(::showError)
        }
    }

    fun openDmThread(conversation: DmConversation) {
        val cur = dm ?: return
        val inbox = (cur.inbox as? Load.Ready)?.let { ready ->
            Load.Ready(ready.value.map { if (it.id == conversation.id) it.copy(unread = 0) else it })
        } ?: cur.inbox
        dm = cur.copy(inbox = inbox, thread = DmThreadUi(conversation))
        loadDmThread(refresh = false)
    }

    /** Opens a video shared or sent inside Douyin 私信 (#1324), detaching any background embedded feed first. */
    fun openDmVideo(card: MediaCard, list: List<MediaCard> = listOf(card)) {
        val normalized = if (card.source.id.isBlank()) card.copy(source = Mode.DOUYIN) else card
        val queue = list.map { if (it.source.id.isBlank()) it.copy(source = Mode.DOUYIN) else it }.ifEmpty { listOf(normalized) }
        if (embeddedFeedKey != null && remote is RemoteState.Browse) {
            resolveJob?.cancel()
            clearPrefetched()
            playback.close()
        }
        openCard(normalized, queue)
    }

    fun refreshDmThread() = loadDmThread(refresh = true)

    /** Back to the inbox, which reads what the conversation left (core keeps the last read for a while). */
    fun closeDmThread() {
        dmThreadJob?.cancel()
        dm = dm?.copy(thread = null) ?: return
        loadDmInbox(refresh = false)
    }

    private fun loadDmThread(refresh: Boolean) {
        val c = client ?: return
        val t = dm?.thread ?: return
        dm = dm?.copy(thread = t.copy(refreshing = refresh))
        dmThreadJob?.cancel()
        dmThreadJob = viewModelScope.launch {
            val r = runCatching { c.dmThread(t.conversation.id, refresh) }
            val cur = dm ?: return@launch
            val th = cur.thread?.takeIf { it.conversation.id == t.conversation.id } ?: return@launch
            val shown = th.load as? Load.Ready
            dm = cur.copy(
                thread = th.copy(
                    load = r.fold({ Load.Ready(it) }, { shown ?: Load.Failed(errorOf(it)) }),
                    refreshing = false,
                ),
            )
            if (shown != null) r.exceptionOrNull()?.let(::showError)
        }
    }

    /** 抖音's tabs, hidden ones too, for 设置 to show or hide (#753). */
    var douyinChannelCatalog by mutableStateOf<List<ChannelTab>>(emptyList())
        private set

    fun loadDouyinChannelCatalog() {
        val c = client ?: return
        if (douyinChannelCatalog.isNotEmpty()) return
        viewModelScope.launch {
            runCatching { c.allChannels(Mode.DOUYIN) }.onSuccess { douyinChannelCatalog = it }
        }
    }

    fun toggleDouyinChannel(id: String) {
        val next = toggleHiddenChannel(settings.hiddenDouyinChannels, douyinChannelCatalog.map { it.id }, id)
        if (next == null) {
            showToast("至少保留一个抖音栏目", ToastLevel.WARN)
            return
        }
        updateSettings { it.copy(hiddenDouyinChannels = next) }
    }

    /** Each mode's tabs in their default order, hidden ones too, for 顶栏标签 to arrange (#1494). */
    internal val tabCatalog = mutableStateMapOf<Mode, Load<List<ChannelTab>>>()

    internal fun loadTabCatalog(m: Mode) {
        val c = client ?: return
        if (tabCatalog[m] !is Load.Ready) tabCatalog[m] = Load.Loading
        viewModelScope.launch {
            val r = runCatching { stripTabs(m, c.allChannels(m)) }
            if (r.isSuccess || tabCatalog[m] !is Load.Ready) tabCatalog[m] = r.fold({ Load.Ready(it) }, { Load.Failed(errorOf(it)) })
        }
    }

    /** 抖音's tabs and MyTV's 网盘 are hidden by the core's settings, which other devices share; the rest here. */
    internal fun tabShown(m: Mode, tab: ChannelTab): Boolean = when {
        m == Mode.DOUYIN && tab != INBOX_TAB -> tab.id !in settings.hiddenDouyinChannels
        m == Mode.TVBOX && tab.kind == ChannelKind.DISK -> !settings.hideTvboxDisk
        else -> tab.id !in tabLayouts.of(m).hidden
    }

    internal fun toggleTab(m: Mode, tab: ChannelTab) {
        val shown = tabShown(m, tab)
        // 私信 is no channel to browse, so it goes freely and is never the one kept.
        if (shown && tab != INBOX_TAB && tabCatalog[m]?.valueOrNull.orEmpty().none { it.id != tab.id && it != INBOX_TAB && tabShown(m, it) }) {
            showToast("至少保留一个顶栏标签", ToastLevel.WARN)
            return
        }
        when {
            m == Mode.DOUYIN && tab != INBOX_TAB -> updateSettings {
                it.copy(hiddenDouyinChannels = if (shown) it.hiddenDouyinChannels + tab.id else it.hiddenDouyinChannels - tab.id)
            }
            m == Mode.TVBOX && tab.kind == ChannelKind.DISK -> updateSettings { it.copy(hideTvboxDisk = shown) }
            else -> {
                tabLayouts.update(m) { it.copy(hidden = if (shown) it.hidden + tab.id else it.hidden - tab.id) }
                val left = channels.valueOrNull.orEmpty()
                if (m == mode && left.none { it.id == channelId }) left.firstOrNull()?.let { selectChannel(it, showFeed = false) }
            }
        }
    }

    fun toggleDouyinPickTab(id: Int) {
        val next = toggleHiddenChannel(settings.hiddenDouyinPickTabs, settings.douyinPickTabs.map { it.pickId }, id)
        if (next == null) {
            showToast(getApplication<Application>().getString(R.string.pick_tabs_last), ToastLevel.WARN)
            return
        }
        updateSettings { it.copy(hiddenDouyinPickTabs = next) }
    }

    fun toggleModeVisibility(target: Mode) {
        val update = toggleModeVisibility(settings, mode, target, modes)
        if (update.blockedLastVisible) {
            showToast("至少保留一个启用的平台", ToastLevel.WARN)
            return
        }
        updateSettings { update.settings }
        update.fallbackActiveMode?.let(::switchActiveModeInBackground)
    }

    internal suspend fun refreshAuth() {
        val c = client ?: return
        runCatching { c.authStatus() }.onSuccess { auth = it }
    }

    fun isSignedIn(m: Mode = mode): Boolean = auth.modes[m.id]?.signedIn ?: modeInfo(m).signedIn

    fun accountName(m: Mode = mode): String = auth.modes[m.id]?.account.orEmpty()

    /**
     * Signs in to [m]: on [page] or by [qr] when the user picked one, on its web login if [preferWeb] and it has just one, else by
     * QR code. A mode without one shows its ways to sign in, several web logins among them.
     */
    internal fun startLogin(m: Mode = mode, preferWeb: Boolean = false, searchQuery: String? = null, page: WebLogin? = null, qr: QrLogin? = null) {
        val c = client ?: return
        if (webLogin?.importing == true) return
        val web = page ?: modeInfo(m).webLogins.singleOrNull()?.takeIf { preferWeb && qr == null }
        if (web != null) {
            closeLogin()
            webLogin = WebLoginUi(m, web, searchQuery = searchQuery)
            return
        }
        if (qr == null && !modeSupportsQrLogin(m, modeInfo(m))) {
            closeWebLogin()
            closeLogin()
            openPhoneRemote(m)
            return
        }

        val adding = addingAccount.takeIf { it == m } // a retried QR code still adds an account
        closeWebLogin()
        closeLogin()
        addingAccount = adding
        login = LoginUi(m, site = qr)
        intent(UiIntent.OpenModal(ModalKind.LOGIN))
        loginJob = viewModelScope.launch {
            val start = runCatching { c.qrStart(m, qr?.id) }.getOrElse {
                if (it is CancellationException) throw it
                login = login?.copy(start = Load.Failed(errorOf(it)))
                return@launch
            }
            var code = start
            val hasCode = code.qrUrl.isNotEmpty() || code.verificationUrl.isNotEmpty()
            login = login?.copy(
                start = Load.Ready(code),
                message = if (hasCode) "等待扫码…" else "正在获取二维码…",
            )
            val deadline = SystemClock.uptimeMillis() + start.expiresInSec * 1000L
            var interval = start.pollIntervalSec.coerceAtLeast(2) * 1_000L
            var consecutiveErrors = 0
            while (SystemClock.uptimeMillis() < deadline) {
                delay(interval)
                if (SystemClock.uptimeMillis() >= deadline) break
                val poll = runCatching { c.qrPoll(m, start.sessionId) }.getOrElse {
                    if (it is CancellationException) throw it
                    consecutiveErrors++
                    val errMsg = errorOf(it).message
                    if (consecutiveErrors >= 3) {
                        login = login?.copy(message = "二维码获取失败：$errMsg", retry = true)
                        return@launch
                    }
                    login = login?.copy(message = "获取二维码重试中（$consecutiveErrors/3）：$errMsg")
                    continue
                }
                consecutiveErrors = 0
                if (poll.slowDown) interval += 5_000
                if (poll.qrUrl.isNotEmpty()) code = code.copy(qrUrl = poll.qrUrl)
                val readyCode = code.qrUrl.isNotEmpty() || code.verificationUrl.isNotEmpty()
                val label = poll.message.ifEmpty {
                    if (!readyCode && poll.status == "waiting") "正在获取二维码…" else pollLabel(poll.status)
                }
                login = login?.copy(start = Load.Ready(code), message = label, retry = poll.dead)
                if (poll.done) {
                    showToast("${modeInfo(m).label} 登录成功 ${poll.account}")
                    refreshAuth()
                    loadModes()
                    invalidateMode(m)
                    val backToAccounts = addingAccount == m
                    closeLogin()
                    if (backToAccounts) openAccount(m)
                    return@launch
                }
                if (poll.dead) return@launch
            }
            login = login?.copy(message = "二维码已过期", retry = true)
        }
    }

    private fun pollLabel(status: String) = when (status) {
        "scanned" -> "已扫码，请在手机上确认"
        "waiting" -> "等待扫码…"
        else -> status
    }

    private fun RemoteState.holds(modal: ModalKind): Boolean = this is RemoteState.Modal && (kind == modal || returnTo.holds(modal))

    private fun endLogin() {
        loginJob?.cancel()
        login = null
        addingAccount = null
    }

    fun closeLogin() {
        endLogin()
        if ((remote as? RemoteState.Modal)?.kind == ModalKind.LOGIN) intent(UiIntent.CloseModal)
    }

    internal fun closeWebLogin() {
        val open = webLogin?.takeIf { !it.importing } ?: return
        webLogin = null
        open.insteadOf?.onDismiss?.invoke()
    }

    internal fun prepareDouyinLogin(view: android.webkit.WebView) = bridge?.prepareDouyinLogin(view)

    /** The verification shown over the app, or null. */
    internal var verification by mutableStateOf<VerificationUi?>(null)
        private set

    /** Shows [challenge] for the user to pass on this device, or the login that one without a captcha needs, then runs [retry] (#761, #1704). */
    fun startVerification(m: Mode, challenge: VerifyChallenge, retry: () -> Unit) {
        verification = VerificationUi(m, challenge, retry)
        if (challenge.unsigned) signInInsteadOfVerifying()
    }

    private fun startVerificationWithDismiss(
        m: Mode,
        challenge: VerifyChallenge,
        onDismiss: () -> Unit,
        retry: () -> Unit,
    ) {
        verification = VerificationUi(m, challenge, retry, onDismiss = onDismiss)
    }

    fun closeVerification() {
        val v = verification
        verification = null
        v?.onDismiss?.invoke()
    }

    /**
     * Signs in on this device in place of the verification shown, then retries what failed. The WebViews forget the
     * login in use first, or the page would just show it signed in again (#1520).
     */
    internal fun signInInsteadOfVerifying() {
        val v = verification?.takeIf { !it.passing } ?: return
        verification = null
        bridge?.forgetDouyinWebLogin()
        startLogin(v.mode, preferWeb = true)
        webLogin = webLogin?.copy(insteadOf = v)
    }

    /** The page answered the held-back read: the core keeps the page's cookies and reads through it, then [VerificationUi.retry]. */
    internal fun verificationPassed() {
        val v = verification?.takeIf { !it.passing } ?: return
        val c = client ?: return
        verification = v.copy(passing = true)
        // The hidden page still holds the captcha of the read it was refused: the retry reads through a fresh one.
        WebLoginSite.forMode(v.mode)?.let { bridge?.reloadPage(it) }
        viewModelScope.launch {
            runCatching { c.verified(v.mode) }.onFailure {
                if (it is CancellationException) throw it
                showError(it)
            }
            if (verification?.challenge == v.challenge) verification = null
            v.retry()
        }
    }

    /**
     * Hands the core the login [read] finds in the page. [auto] is when the page looked signed in, not the user saying
     * so: a visitor's session the core then turns down is no error to show, the next one may be the user's.
     */
    internal fun finishWebLogin(auto: Boolean = false, onImported: () -> Unit = {}, read: suspend () -> WebSession?) {
        val current = webLogin ?: return
        val c = client ?: return
        if (current.importing) return
        val m = current.mode
        webLogin = current.copy(importing = true, error = "")
        fun fail(message: String) {
            webLogin = current.copy(error = if (auto && current.page.visitorSession) "" else message)
        }
        viewModelScope.launch {
            var session = read()
            if (session != null && current.page.settleSec > 0) {
                delay(current.page.settleSec * 1_000L)
                session = read() ?: session
            }
            if (session == null) {
                fail("尚未检测到登录。请先在网页中完成登录和验证。")
                return@launch
            }
            if (m == Mode.DOUYIN) bridge?.importingDouyinLogin(session.cookies)
            val result = runCatching {
                if (session.token.isNotEmpty()) c.importAuthToken(m, session.token) else c.importAuth(m, session.cookies)
            }.getOrElse {
                if (it is CancellationException) throw it
                fail("无法导入登录状态，请确认已在网页中登录后重试。")
                return@launch
            }
            if (!result.signedIn) {
                fail("登录状态未生效，请在网页中重新登录。")
                return@launch
            }

            onImported()
            webLogin = null
            auth = auth.copy(modes = auth.modes + (m.id to result))
            modes = modes.map { if (it.id == m) it.copy(signedIn = true, needsLogin = false) else it }
            refreshAuth()
            loadModes()
            invalidateMode(m)
            if (current.searchQuery != null) retrySearch()
            current.insteadOf?.retry?.invoke()
        }
    }

    var accountMode by mutableStateOf(Mode.YOUTUBE)
        private set

    /** The logins [accountMode] keeps, when it keeps several (`AuthModeStatus.multiAccount`). */
    var savedAccounts by mutableStateOf<List<SavedAccount>>(emptyList())
        private set

    fun openAccount(m: Mode) {
        accountMode = m
        savedAccounts = emptyList()
        intent(UiIntent.OpenModal(ModalKind.LOGOUT))
        val c = client ?: return
        if (auth.modes[m.id]?.multiAccount != true) return
        viewModelScope.launch {
            runCatching { c.accounts(m) }.onSuccess {
                if (accountMode == m) savedAccounts = it
                // Listing them is when the core learns whose a new Douyin login is: the status has the name now (#1474).
                if (accountName(m).isBlank() && it.any(SavedAccount::active)) refreshAuth()
            }.onFailure(::showError)
        }
    }

    /** Makes a saved login the mode's session; the AuthUpdated event that follows reloads its feeds. */
    fun switchAccount(m: Mode, account: SavedAccount) {
        changeAccount(m, "已切换至账号「${account.name}」") { it.switchAccount(m, account.id) }
    }

    /** The mode whose QR login [addAccount] started: its accounts show again once it signs in, the new one among them. */
    private var addingAccount: Mode? = null

    /**
     * Signs another account in beside those kept. Douyin's WebViews forget the login in use first, or its web
     * login would just show that account again; the core keeps it in the list, one tap away (#787).
     */
    fun addAccount(m: Mode, preferWeb: Boolean) {
        if (m == Mode.DOUYIN) bridge?.forgetDouyinWebLogin()
        startLogin(m, preferWeb = preferWeb)
        if (login?.mode == m) addingAccount = m
    }

    fun removeAccount(m: Mode, account: SavedAccount) {
        changeAccount(m, "已移除账号「${account.name}」") { it.removeAccount(m, account.id) }
    }

    private fun changeAccount(m: Mode, done: String, change: suspend (CoreClient) -> List<SavedAccount>) {
        val c = client ?: return
        val active = savedAccounts.firstOrNull { it.active }?.id
        viewModelScope.launch {
            runCatching { change(c) }.onSuccess { left ->
                savedAccounts = left
                if (left.isEmpty() && (remote as? RemoteState.Modal)?.kind == ModalKind.LOGOUT) closeModal()
                showToast(done)
                if (m == Mode.HONGGUO && active != null && left.any { it.active && it.id == active }) return@onSuccess
                refreshAuth()
                loadModes()
                invalidateMode(m)
            }.onFailure(::showError)
        }
    }

    fun logout(m: Mode) {
        val c = client ?: return
        viewModelScope.launch {
            runCatching { c.logout(m) }.onSuccess {
                if (m == Mode.DOUYIN) bridge?.discardDouyinLogin()
                if ((remote as? RemoteState.Modal)?.kind == ModalKind.LOGOUT) closeModal()
                showToast("已退出 ${m.fallbackLabel}")
                refreshAuth()
                loadModes()
                invalidateMode(m)
            }.onFailure(::showError)
        }
    }

    var phoneRemoteLoginMode by mutableStateOf<Mode?>(null)
        private set

    fun openPhoneRemote(loginMode: Mode? = null) {
        phoneRemoteLoginMode = loginMode
        intent(UiIntent.OpenModal(ModalKind.PHONE_REMOTE))
        refreshRemoteUrl()
    }

    /** The core finds the TV's LAN address again: Wi-Fi may have come up or changed since it started (#306). */
    fun refreshRemoteUrl() {
        val c = client ?: return
        viewModelScope.launch { runCatching { c.health() }.onSuccess { if (it.remoteWebUrl.isNotEmpty()) remoteWebUrl = it.remoteWebUrl } }
    }
    fun closeModal() {
        phoneRemoteLoginMode = null
        dynamicPost = null
        collectFolderPicker = null
        intent(UiIntent.CloseModal)
    }

    // ---------------------------------------------------------------- companion

    internal suspend fun refreshCompanion() {
        val c = client ?: return
        runCatching { c.companionStatus() }.onSuccess { companion = it }
    }

    /** mDNS needs a multicast lock on Android, held only while the core searches. */
    fun discoverCompanions() {
        val c = client ?: return
        peers = Load.Loading
        viewModelScope.launch {
            val appContext = getApplication<Application>().applicationContext
            val wifi = appContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
            val lock = runCatching { wifi?.createMulticastLock("mydouyin-companion")?.apply { setReferenceCounted(false); acquire() } }.getOrNull()
            try {
                peers = runCatching { c.discoverCompanions() }.fold({ Load.Ready(it) }, { Load.Failed(errorOf(it)) })
            } finally {
                runCatching { lock?.release() }
            }
        }
    }

    fun beginPairing(peer: CompanionPeer) {
        companionManualOpen = false
        pairing = PairUi(peer)
    }
    fun cancelPairing() { pairing = null }
    fun toggleCompanionManual() { companionManualOpen = !companionManualOpen }
    fun closeCompanionManual() { companionManualOpen = false }

    fun pairDigit(d: String) {
        val p = pairing ?: return
        setPairingCode(if (d == "删除") p.code.dropLast(1) else p.code + d)
    }

    /** The code as a whole: an input method may report one edit more than once (#1861). */
    fun setPairingCode(text: String) {
        val p = pairing ?: return
        val code = text.filter { it in '0'..'9' }.take(6)
        if (p.busy || code == p.code) return
        pairing = p.copy(code = code, error = "")
        if (code.length == 6) submitPairing()
    }

    private fun submitPairing() {
        val p = pairing ?: return
        val c = client ?: return
        pairing = p.copy(busy = true)
        viewModelScope.launch {
            runCatching { c.pair(PairRequest(p.peer.host, p.peer.port, p.code)) }
                .onSuccess { r ->
                    if (r.paired) {
                        pairing = null
                        showToast("已与「${r.peerName}」配对，正在同步…")
                        runCatching { c.companionSync() }
                        refreshCompanion()
                        refreshAuth()
                        loadModes()
                        invalidateAllModes()
                        refreshSources()
                        val prevSettings = settings
                        runCatching { c.settings() }.onSuccess { applySavedSettings(prevSettings, it) }
                    } else {
                        pairing = p.copy(code = "", busy = false, error = "配对码不对，请看电脑上的 6 位数字")
                    }
                }
                .onFailure { pairing = p.copy(code = "", busy = false, error = errorOf(it).message) }
        }
    }

    fun syncCompanion() {
        val c = client ?: return
        viewModelScope.launch {
            runCatching { c.companionSync() }.onSuccess {
                if (it.skippedPlugins.isEmpty()) showToast("已同步桌面配置、登录、插件与观看记录")
                else showToast("已同步，没装上的插件：${it.skippedPlugins.joinToString("；")}", ToastLevel.ERROR)
                refreshCompanion()
                refreshAuth()
                loadModes()
                invalidateAllModes()
                refreshSources()
                val prevSettings = settings
                runCatching { c.settings() }.onSuccess { applySavedSettings(prevSettings, it) }
            }.onFailure(::showError)
        }
    }

    var webdav by mutableStateOf(WebDavView())
        private set

    private fun applyBackup(saved: TvSettings) {
        if (saved.theme.isNotEmpty()) chooseThemeMode(AppThemeMode.fromId(saved.theme))
        applySavedSettings(settings, saved.copy(douyinPickTabs = settings.douyinPickTabs, theme = themeMode.id))
        if (mode in hiddenModes) selectMode(startupMode(settings.defaultMode, modes, hiddenModes))
    }

    /** A password is only supplied for a separate encrypted session document. */
    fun backupDocument(uri: Uri, export: Boolean, password: String?) {
        val c = client ?: return
        val resolver = getApplication<Application>().contentResolver
        viewModelScope.launch {
            runCatching {
                if (export) {
                    withContext(Dispatchers.IO) {
                        val data = if (password == null) c.exportSettings(themeMode.id) else c.exportSessions(password)
                        val out = resolver.openOutputStream(uri, "wt") ?: error("无法写入备份文件")
                        out.use { it.write(data.toByteArray()) }
                    }
                    if (password == null) "已导出设置" else "已导出加密登录会话"
                } else if (password == null) {
                    applyBackup(withContext(Dispatchers.IO) { c.importSettings(resolver.readBackup(uri, 4)) })
                    "已导入设置"
                } else {
                    val count = withContext(Dispatchers.IO) { c.importSessions(resolver.readBackup(uri, 32), password) }
                    check(count > 0) { "文件中没有支持的登录会话" }
                    refreshAuth()
                    loadModes()
                    invalidateAllModes()
                    "已导入 $count 个登录文件"
                }
            }.onSuccess { showToast(it) }.onFailure(::showError)
        }
    }

    var webdavBusy by mutableStateOf("")
        private set

    fun loadWebDav() {
        val c = client ?: return
        viewModelScope.launch { runCatching { c.webdav() }.onSuccess { webdav = it } }
    }

    /** What a sync brought from other devices shows at once; logins announce themselves (auth.updated). */
    private fun onWebDavSynced(view: WebDavView) {
        webdav = view
        if (view.syncDown == 0 || view.syncError.isNotEmpty()) return
        val c = client ?: return
        viewModelScope.launch {
            val prev = settings
            runCatching { c.settings() }.onSuccess { applySavedSettings(prev, it) }
        }
        refreshHistory()
        if (sources is Load.Ready) refreshSources()
    }

    /** Saves [patch], then runs [action] on the WebDAV folder (#779). */
    fun runWebDav(action: String, patch: WebDavPatch) {
        val c = client ?: return
        if (webdavBusy.isNotEmpty()) return
        webdavBusy = action
        viewModelScope.launch {
            runCatching {
                webdav = c.saveWebDav(patch)
                when (action) {
                    "test" -> c.webdavTest().let { "WebDAV 连接正常" }
                    "sync" -> c.webdavSync().let { "同步完成：上传 ${it.syncUp} / 拉取 ${it.syncDown}" }
                    "autoOn" -> "已开启自动同步"
                    "autoOff" -> "已关闭自动同步"
                    "upload" -> webdavUploadedMessage(c.webdavUpload())
                    "settingsUpload" -> {
                        c.uploadSettings(themeMode.id)
                        "已上传安卓设置，未上传账号"
                    }
                    "settingsRestore" -> {
                        applyBackup(c.restoreSettings())
                        "已恢复安卓设置，账号未变"
                    }
                    "restore" -> {
                        val res = c.webdavRestore()
                        refreshAuth()
                        loadModes()
                        invalidateAllModes()
                        if (res.tvboxSubscriptions > 0) refreshSources()
                        webdavRestoredMessage(res)
                    }
                    else -> error("未知的 WebDAV 操作")
                }
            }.onSuccess { showToast(it) }.onFailure(::showError)
            webdavBusy = ""
        }
    }

    fun activateCompanion(peerId: String, fallbackName: String = "") {
        val c = client ?: return
        viewModelScope.launch {
            runCatching { c.activateCompanion(peerId) }.onSuccess { res ->
                val name = res.peerName.ifEmpty { fallbackName.ifEmpty { res.peerId } }
                val msg = if (res.appliedSnapshot && !res.online) {
                    "已切换至 ${name}（离线配置已生效）"
                } else {
                    "已切换至 $name"
                }
                showToast(msg)
                refreshCompanion()
                refreshAuth()
                loadModes()
                invalidateAllModes()
                refreshSources()
                val prevSettings = settings
                runCatching { c.settings() }.onSuccess { applySavedSettings(prevSettings, it) }
            }.onFailure(::showError)
        }
    }

    fun removeSavedCompanion(peerId: String) {
        val c = client ?: return
        viewModelScope.launch {
            runCatching { c.removeSavedCompanion(peerId) }.onSuccess {
                showToast("已移除该客厅伴侣记录")
                refreshCompanion()
            }.onFailure(::showError)
        }
    }

    fun unpairCompanion() {
        val c = client ?: return
        viewModelScope.launch {
            runCatching { c.unpair() }.onSuccess { showToast("已断开当前客厅伴侣连接"); refreshCompanion() }.onFailure(::showError)
        }
    }

    // ---------------------------------------------------------------- MyFanqie reader

    // The code of this and the next three sections is in AppViewModelReader, AppViewModelPluginSettings,
    // AppViewModelComic and AppViewModelSources.kt. An `xImpl` there has its member here for ui.phone, which
    // would have to import an extension. @JvmName keeps the setters' names, which `internal` changes, for tests.

    var reader by mutableStateOf<ReaderUi?>(null)
        @JvmName("setReader") internal set

    var readerToc by mutableStateOf<ReaderTocUi?>(null)
        @JvmName("setReaderToc") internal set

    var readerPaperTheme by mutableStateOf(loadReaderPaperTheme(readerPrefs))
        private set

    fun selectReaderPaperTheme(theme: dev.margbug.mydouyin.tv.ui.designsystem.ReaderPaperTheme) {
        readerPaperTheme = saveReaderPaperTheme(readerPrefs, theme)
    }

    var readerFontSp by mutableIntStateOf(loadReaderFontSp(readerPrefs, isTv))
        private set

    var readerWidth by mutableStateOf(loadReaderWidth(readerPrefs))
        private set

    var readerMode by mutableStateOf(loadReaderMode(readerPrefs))
        private set

    var readerLineHeight by mutableStateOf(loadReaderLineHeight(readerPrefs))
        private set

    var readerPageTransition by mutableStateOf(loadReaderPageTransition(readerPrefs))
        private set

    var readerAntiMistouch by mutableStateOf(loadReaderAntiMistouch(readerPrefs))
        private set

    var readerAutoScrollSpeed by mutableStateOf(loadReaderAutoScrollSpeed(readerPrefs))
        private set

    internal val _readerPages = MutableSharedFlow<Int>(extraBufferCapacity = 8)

    /** Page turns for the reader to step; at a chapter's end it calls [turnChapter]. */
    val readerPages: SharedFlow<Int> = _readerPages

    /** Live reading anchor `(paragraphIndex, charOffset)` preserved across typography/mode changes. */
    var readerAnchor by mutableStateOf(ReaderAnchor())
        internal set

    internal var readerSaveJob: Job? = null

    internal var readerUpdateCheckJob: Job? = null

    internal var readerNext: ReadChapter? = null

    /** Opens [book] at [itemId], or where it was left when empty. */
    fun openReader(book: MediaCard, itemId: String = "") = openReaderImpl(book, itemId)

    /** Past either end of a chapter: the next one from its top, the previous from its last page. */
    fun turnChapter(delta: Int, atEnd: Boolean = delta < 0) = turnChapterImpl(delta, atEnd)

    fun reloadReaderToc() = reloadReaderTocImpl()

    fun toggleReaderTocOrder() = toggleReaderTocOrderImpl()

    fun onReaderTocScrolled(firstVisibleIndex: Int, firstVisibleOffset: Int) = onReaderTocScrolledImpl(firstVisibleIndex, firstVisibleOffset)

    fun resetReaderTocScroll() = resetReaderTocScrollImpl()

    fun openReaderChapter(itemId: String) = openReaderChapterImpl(itemId)

    fun setReaderFont(delta: Int) {
        readerFontSp = saveReaderFontSp(readerPrefs, readerFontSp, delta, isTv)
    }

    fun selectReaderWidth(width: ReaderWidth) {
        readerWidth = saveReaderWidth(readerPrefs, width)
    }

    fun selectReaderMode(mode: ReaderMode) {
        readerMode = saveReaderMode(readerPrefs, mode)
    }

    fun selectReaderLineHeight(lineHeight: ReaderLineHeight) {
        readerLineHeight = saveReaderLineHeight(readerPrefs, lineHeight)
    }

    fun selectReaderPageTransition(transition: ReaderPageTransition) {
        readerPageTransition = saveReaderPageTransition(readerPrefs, transition)
    }

    fun selectReaderAntiMistouch(enabled: Boolean) {
        readerAntiMistouch = saveReaderAntiMistouch(readerPrefs, enabled)
    }

    fun selectReaderAutoScrollSpeed(speed: ReaderAutoScrollSpeed) {
        readerAutoScrollSpeed = saveReaderAutoScrollSpeed(readerPrefs, speed)
    }

    // --- Fanqie official AI reading ---

    fun toggleReaderAudio() = toggleReaderAudioImpl()

    fun cycleReaderAudioSpeed() = cycleReaderAudioSpeedImpl()

    fun selectReaderAudioTone(toneId: Long) = selectReaderAudioToneImpl(toneId)

    fun toggleReaderAudioStreamTts() = toggleReaderAudioStreamTtsImpl()

    private fun onReaderAudioChapterFinished() {
        // 读完本章 (#1217): the voice stops with this chapter, and the timer's prompt says so.
        if (sleepTimer.onMediaEnded()) return
        val ch = reader?.chapter?.valueOrNull ?: return
        if (ch.nextId.isEmpty()) {
            readerAudio.stop()
            showToast("已读完最新章节")
            return
        }
        continueReaderAudioAfterLoad = true
        turnChapterInternal(+1, atEnd = false, stopAudio = false)
    }

    // ---------------------------------------------------------------- declarative plugin settings (Emby / configurable plugins)

    fun modeSupportsPluginSettings(m: Mode = mode): Boolean = supportsPluginSettingsInfo(modeInfo(m))

    var pluginSettings by mutableStateOf(PluginSettingsState())
        internal set

    fun openPluginSettings(target: Mode = mode) = openPluginSettingsImpl(target)

    // ---------------------------------------------------------------- Plan C / Venera comic reader & sources

    fun isComicMode(mode: Mode): Boolean = isComicModeInfo(modeInfo(mode))

    fun supportsComicSources(mode: Mode): Boolean = supportsComicSourcesInfo(modeInfo(mode))

    var comicReader by mutableStateOf<ComicReaderState?>(null)
        internal set

    var comicSources by mutableStateOf(ComicSourcesState())
        internal set

    /** Pages the open reader is asked to go to. One composed later starts at the page read to, not at an old jump. */
    internal val comicJumps = MutableSharedFlow<Int>(extraBufferCapacity = 1, onBufferOverflow = BufferOverflow.DROP_OLDEST)

    internal val comicPageJumps: SharedFlow<Int> = comicJumps

    internal var comicSaveJob: Job? = null

    internal var comicLastChapterId: String = ""

    internal var comicPromptPollJob: Job? = null

    internal val seenComicNoticeIds = LinkedHashSet<String>()

    fun openComicReader(
        book: MediaCard,
        chapterId: String = "",
        routeId: String = "",
        routes: List<Route> = emptyList(),
    ) = openComicReaderImpl(book, chapterId, routeId, routes)

    // --- Comic sources & repos management ---

    fun openComicSources(targetMode: Mode = mode) = openComicSourcesImpl(targetMode)

    // ---------------------------------------------------------------- MyTV sources, disks, live

    fun refreshSources() = refreshSourcesImpl()

    fun addSource(
        kind: String,
        name: String,
        url: String,
        userAgent: String = "",
        type: String = "",
        username: String = "",
        password: String = "",
        token: String = "",
        onError: (String) -> Unit = this::showErrorMessage,
        onDone: () -> Unit = {},
    ) = addSourceImpl(kind, name, url, userAgent, type, username, password, token, onError, onDone)

    /** [importSources] with the text of the .json or .txt file picked. */
    fun importSourceFile(uri: Uri, name: String = "", onError: (String) -> Unit = this::showErrorMessage, onDone: () -> Unit = {}) = importSourceFileImpl(uri, name, onError, onDone)

    fun activateSource(id: String) = activateSourceImpl(id)

    /** Switches to one of the active subscription's 仓 (#1849). */
    fun activateDepot(id: String) = activateDepotImpl(id)

    fun deleteSource(id: String, kind: String) = deleteSourceImpl(id, kind)

    fun openDisk(sourceId: String, name: String) = openDiskImpl(sourceId, name)

    fun diskEnter(entry: DiskEntry) = diskEnterImpl(entry)

    /** Back inside the disk browser goes up one folder; false at the root. */
    fun diskUp(): Boolean = diskUpImpl()

    fun refreshLiveGroups() = refreshLiveGroupsImpl()

    // ---------------------------------------------------------------- lifecycle

    private var leftAtMs = 0L

    fun onStart() {
        started = true
        if (leftAtMs > 0L && SystemClock.elapsedRealtime() - leftAtMs >= RELOCK_AFTER_MS) relockPlatforms()
        leftAtMs = 0L
        client?.let { c -> viewModelScope.launch { runCatching { c.webdavSync(resumed = true) } } }
        scheduleDailySleep()
        val reopen = playback.reopenRequestAfterSuspend()
        if (reopen != null) {
            // Opened again the video plays, over the feed being listened to (#1899): 返回看视频 opens it.
            val listening = audio.queue?.kind == AudioLaneKind.FEED
            if (!sleepTimer.state.isExpired && !listening) resolve(reopen.first, reopen.second)
        } else {
            playback.resume()
        }
    }
    fun onStop() {
        started = false
        saveComicProgressNow() // the system may end the app while it is away
        leftAtMs = SystemClock.elapsedRealtime()
        playback.suspend(backgroundHoldMs = if (holdsVideoInBackground) PlaybackController.BACKGROUND_HOLD_MS else 0L)
    }

    /**
     * A phone holds an on-demand video paused for a moment after leaving the screen, so coming back
     * plays on without resolving it again (#1067). A TV frees its hardware decoders at once, and a
     * low-RAM phone its memory.
     */
    private val holdsVideoInBackground: Boolean = !isTv && !app.isLowRamDevice()

    /** 上一个 / 下一个 in the background-playback notification act as the media keys would in the player. */
    private fun skipFromNotification(step: Int) {
        val key = if (step > 0) RemoteKey.NEXT else RemoteKey.PREVIOUS
        onKey(KeyInput(key, KeyPhase.DOWN))
        onKey(KeyInput(key, KeyPhase.UP))
    }

    fun trimMemory(level: Int) {
        CoreRuntime.trimMemory(level)
        val plan = planMemoryTrim(level)
        if (plan.clearPrefetched) clearPrefetched()
        // A video held in the background (#1067) gives its player back once memory runs short.
        @Suppress("DEPRECATION")
        if (level >= ComponentCallbacks2.TRIM_MEMORY_MODERATE) playback.releaseBackgroundHold()
        when (plan.imageCache) {
            ImageTrimAction.NONE -> Unit
            ImageTrimAction.HALF -> imageLoader?.memoryCache?.let { mc -> mc.trimToSize(mc.size / 2) }
            ImageTrimAction.CLEAR -> imageLoader?.memoryCache?.clear()
        }
        if (plan.evictInactiveModes || plan.evictInactiveChannels) {
            val activeKey = channelId?.let { feedKey(mode, it) }
            val evict = feedKeysToEvict(
                keys = feeds.keys,
                activeMode = mode,
                activeFeedKey = activeKey,
                playingFeedKey = playbackQueue?.feedKey,
                creatorFeedKey = creator?.let { feedKey(it.source, it.channel) },
                evictInactiveChannels = plan.evictInactiveChannels,
            )
            evict.forEach(feeds::remove)
        }
    }

    override fun onCleared() {
        comicPromptPollJob?.cancel()
        hongguoCloudSyncJob?.cancel()
        hongguoUpdatePlayJob?.cancel()
        dailyJob?.cancel()
        sleepTimer.clear()
        readerAudio.release()
        syncReaderAudioService(null)
        audio.stop()
        if (AudioPlaybackService.sessionPlayer === mediaSessionPlayer) AudioPlaybackService.sessionPlayer = null
        playback.close()
        mediaKeys.update(null)
        bridge?.stop()
        CoreRuntime.stop()
    }

    companion object {
        /** The dialogs a card opens or that come up over one: closed, the focus is back on it. */
        private val CARD_MODALS = setOf(ModalKind.CONTEXT_MENU, ModalKind.DYNAMIC_POST, ModalKind.HONGGUO_RESERVATION, ModalKind.HONGGUO_RELEASE)
        internal const val RESERVATION_CHECK_EVERY_MS = 60 * 60_000L
        internal const val HONGGUO_CLOUD_SYNC_DEBOUNCE_MS = 45_000L
        internal const val HONGGUO_UPDATE_CHECK_DEBOUNCE_MS = 45_000L
        internal const val COMIC_PROMPT_POLL_MS = 600L
        private const val READER_AUDIO_GAP_MS = 60_000L
    }
}

/** Modes that support platform search (built-ins plus plugins declaring search / ai_search or open capabilities). */
internal fun modeSupportsSearch(mode: Mode, info: ModeInfo? = null): Boolean {
    if (info?.isPlugin == true || mode !in Mode.entries) {
        val caps = info?.capabilities.orEmpty()
        return caps.isEmpty() || caps.any { it.equals("search", ignoreCase = true) || it.equals("ai_search", ignoreCase = true) }
    }
    return true
}

internal fun modeSearchButtonLabel(info: ModeInfo): String = "搜索${info.label}"

/** Plugin manifest capabilities behind the core's login endpoints (`internal/plugin/types.go`). */
internal const val CAP_QR_LOGIN = "qr_login"
internal const val CAP_COOKIE_AUTH = "cookie_auth"
private const val CAP_INTERACT = "interact"

private fun ModeInfo?.declares(capability: String) = this?.capabilities?.any { it.equals(capability, ignoreCase = true) } == true

/** True when [info] declares the Plan C comic capability (`"comic"`). */
internal fun isComicModeInfo(info: ModeInfo?): Boolean = info.declares(CAP_COMIC)

/** True when [info] declares comic source/repo management (`"comic_sources"`). */
internal fun supportsComicSourcesInfo(info: ModeInfo?): Boolean = info.declares(CAP_COMIC_SOURCES)

/** True when [info] declares declarative plugin settings (`"settings"`). */
internal fun supportsPluginSettingsInfo(info: ModeInfo?): Boolean = info.declares(CAP_SETTINGS)

/** Modes with a direct QR / device-code login flow on TV; others use phone cookie import or companion sync. */
internal fun modeSupportsQrLogin(mode: Mode, info: ModeInfo? = null): Boolean {
    if (mode == Mode.TVBOX || mode == Mode.LIVE || mode == Mode.TIKTOK || mode == Mode.FANQIE || mode == Mode.DONGPIAN) {
        return false
    }
    if (info?.isPlugin == true || mode !in Mode.entries) return info.declares(CAP_QR_LOGIN)
    return true
}

/**
 * A plugin takes a pasted cookie when its manifest says so, or declares nothing (the core's rule in
 * `pluginMode.Auth`). The manifest is in /modes from the start, before the core builds the plugin (#994).
 */
internal fun pluginSupportsCookieImport(mode: Mode, info: ModeInfo?): Boolean =
    (info?.isPlugin == true || mode !in Mode.entries) && (info?.capabilities.isNullOrEmpty() || info.declares(CAP_COOKIE_AUTH))

private const val UPDATE_STALE_MS = 2 * 60 * 1000L

internal enum class ImageTrimAction { NONE, HALF, CLEAR }

internal data class MemoryTrimPlan(
    val imageCache: ImageTrimAction,
    val clearPrefetched: Boolean,
    val evictInactiveModes: Boolean,
    val evictInactiveChannels: Boolean,
)

/**
 * Maps Android `ComponentCallbacks2` levels to concrete cache drops. Note that foreground pressure
 * constants (`TRIM_MEMORY_RUNNING_LOW = 10`, `TRIM_MEMORY_RUNNING_CRITICAL = 15`) sit numerically
 * below `TRIM_MEMORY_UI_HIDDEN = 20`, so a plain `>= UI_HIDDEN` check misses foreground OOM pressure.
 */
@Suppress("DEPRECATION")
internal fun planMemoryTrim(level: Int): MemoryTrimPlan = when {
    level >= ComponentCallbacks2.TRIM_MEMORY_RUNNING_CRITICAL -> MemoryTrimPlan(
        imageCache = ImageTrimAction.CLEAR,
        clearPrefetched = true,
        evictInactiveModes = true,
        evictInactiveChannels = true,
    )
    level >= ComponentCallbacks2.TRIM_MEMORY_RUNNING_LOW -> MemoryTrimPlan(
        imageCache = ImageTrimAction.HALF,
        clearPrefetched = true,
        evictInactiveModes = true,
        evictInactiveChannels = false,
    )
    else -> MemoryTrimPlan(
        imageCache = ImageTrimAction.NONE,
        clearPrefetched = false,
        evictInactiveModes = false,
        evictInactiveChannels = false,
    )
}

/** Douyin's 推荐 and App 推荐, swiped through or shown as a grid. */
internal val DOUYIN_SWIPE_CHANNELS = listOf("recommend", "app")

/** Douyin's 同城 (#1860), a grid whose `city` filter is kept across launches. */
internal const val DOUYIN_NEARBY = "nearby"

/** The same filters, refresh and 不感兴趣 apply to all of these. */
internal val DOUYIN_RECOMMEND_CHANNELS = DOUYIN_SWIPE_CHANNELS + DOUYIN_NEARBY

internal fun feedKeysToEvict(
    keys: Set<String>,
    activeMode: Mode,
    activeFeedKey: String?,
    playingFeedKey: String?,
    /** The author's page on screen, or under a player: nothing reads its works again, and it said 加载中 for good (#1976). */
    creatorFeedKey: String?,
    evictInactiveChannels: Boolean,
): List<String> {
    val activePrefix = "${activeMode.id}/"
    return keys.filter { key ->
        if (key == activeFeedKey || key == playingFeedKey || key == creatorFeedKey) {
            false
        } else if (evictInactiveChannels) {
            true
        } else {
            !key.startsWith(activePrefix)
        }
    }
}

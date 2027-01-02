package dev.margbug.mydouyin.tv.ui

import androidx.activity.ComponentActivity
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import dev.margbug.mydouyin.tv.core.Aspect
import dev.margbug.mydouyin.tv.core.CoreJson
import dev.margbug.mydouyin.tv.core.FeedPage
import dev.margbug.mydouyin.tv.core.MediaCard
import dev.margbug.mydouyin.tv.core.Mode
import dev.margbug.mydouyin.tv.core.PlayRequest
import dev.margbug.mydouyin.tv.core.PlaySession
import kotlinx.serialization.encodeToString
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowLooper

/**
 * #989: 推荐过滤直播 leaves the live rooms out of Douyin 推荐, in the swipe feed and the grid alike, keeps
 * paging past a page of live rooms only, and leaves the 直播 tab alone. Off by default, kept across launches.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "w390dp-h844dp-port-xhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class DouyinRecommendLiveFilter989Test {
    @get:Rule
    val compose = createAndroidComposeRule<ComponentActivity>()
    private val core = PhoneTestCore(compose)
    private val vms = mutableListOf<AppViewModel>()

    private fun video(i: Int) = MediaCard(Mode.DOUYIN, "d$i", "抖音短片$i", author = "作者$i", aspect = Aspect.VERTICAL, isVertical = true, durationSec = 15)
    private fun room(i: Int) = MediaCard(Mode.DOUYIN, "live:$i", "直播间$i", author = "主播$i", aspect = Aspect.VERTICAL, badge = "直播", isLive = true, isVertical = true)

    /** 推荐 by cursor: a live room leads the first page, the second is live rooms only. */
    private val recommend = mapOf(
        "" to FeedPage(items = listOf(room(0), video(1), room(2), video(3)), nextCursor = "p2", hasMore = true),
        "p2" to FeedPage(items = listOf(room(4), room(5)), nextCursor = "p3", hasMore = true),
        "p3" to FeedPage(items = listOf(video(6), video(7))),
    )

    private fun cursors(channel: String) = core.requests.filter {
        it.first.requestUrl!!.encodedPath == "/api/v1/modes/douyin/feed" && it.first.requestUrl!!.queryParameter("channel") == channel
    }.map { it.first.requestUrl!!.queryParameter("cursor").orEmpty() }

    @Before fun setUp() {
        core.start()
        core.route = { req, body ->
            val url = req.requestUrl!!
            when (url.encodedPath) {
                "/api/v1/modes/douyin/channels" -> PhoneTestCore.json(
                    """{"channels":[{"id":"recommend","title":"推荐","kind":"short_feed"},{"id":"live","title":"直播","kind":"live"}]}""",
                )
                "/api/v1/modes/douyin/feed" -> {
                    val page = if (url.queryParameter("channel") == "live") FeedPage(items = listOf(room(8), room(9)))
                    else recommend.getValue(url.queryParameter("cursor").orEmpty())
                    PhoneTestCore.json(CoreJson.encodeToString(page))
                }
                "/api/v1/play" -> {
                    val req = CoreJson.decodeFromString(PlayRequest.serializer(), body)
                    val s = PlaySession(
                        "s-${req.id}", Mode.DOUYIN, req.id, streamUrl = core.server.url("/${req.id}.mp4").toString(),
                        isLive = req.id.startsWith("live:"), isVertical = true, durationSec = 15,
                    )
                    PhoneTestCore.json(CoreJson.encodeToString(s))
                }
                else -> if (url.encodedPath.endsWith(".mp4")) PhoneTestCore.json("", code = 404) else null
            }
        }
    }

    @After fun tearDown() {
        compose.runMain { vms.forEach { it.playback.close() } }
        repeat(2) { ShadowLooper.idleMainLooper() }
        core.stop()
    }

    private fun open(hidesLive: Boolean, grid: Boolean = false): AppViewModel {
        val vm = core.readyVm(Mode.DOUYIN).also { vms += it }
        compose.runMain {
            vm.updateDouyinRecommendHidesLive(hidesLive)
            if (grid) vm.toggleDouyinRecommendGrid()
        }
        compose.setContent { CompositionLocalProvider(LocalIsTv provides false) { AppRoot(vm) } }
        core.await { vm.feeds["douyin/recommend"]?.load is Load.Ready }
        return vm
    }

    private fun queueIds(vm: AppViewModel) = vm.playbackQueue?.cards.orEmpty().map { it.id }

    @Test fun liveRoomsPreviewUntilExplicitEntryAndBackReturnsToPreview() {
        val vm = open(hidesLive = false)
        core.await { vm.embeddedFeedKey == "douyin/recommend" && vm.playback.session?.id == "live:0" }
        fun roomRequests() = core.requests.filter { it.first.requestUrl!!.encodedPath == "/api/v1/play" && CoreJson.decodeFromString(PlayRequest.serializer(), it.second).id == "live:0" }.map { it.second }
        assertTrue("feed must request a live preview", roomRequests().first().contains("\"livePreview\":true"))
        compose.onNodeWithText("点击进入直播间").performClick()
        core.await { vm.remote is dev.margbug.mydouyin.tv.remote.RemoteState.ShortFeed && roomRequests().any { !it.contains("\"livePreview\":true") } }
        compose.runMain { vm.intent(dev.margbug.mydouyin.tv.remote.UiIntent.ClosePlayer) }
        core.await { vm.remote is dev.margbug.mydouyin.tv.remote.RemoteState.Browse && vm.playback.session?.id == "live:0" && roomRequests().size >= 3 && roomRequests().last().contains("\"livePreview\":true") }
    }

    @Test fun offByDefaultTheSwipeFeedKeepsTheLiveRooms() {
        val vm = core.readyVm(Mode.DOUYIN).also { vms += it }
        assertFalse(vm.douyinRecommendHidesLive)
        compose.setContent { CompositionLocalProvider(LocalIsTv provides false) { AppRoot(vm) } }
        core.await { vm.embeddedFeedKey == "douyin/recommend" && vm.playback.session != null }
        assertEquals(listOf("live:0", "d1", "live:2", "d3"), queueIds(vm))
        assertEquals("live:0", vm.playback.session?.id)
    }

    @Test fun onTheSwipeFeedPlaysOnlyVideosAndPagesPastAPageOfLiveRoomsOnly() {
        val vm = open(hidesLive = true)
        core.await { vm.embeddedFeedKey == "douyin/recommend" && vm.playback.session?.id == "d1" }

        // Near the end from the start (#1583), and the next page is all live rooms: the feed fetches on and a swipe lands on a video.
        core.await { queueIds(vm) == listOf("d1", "d3", "d6", "d7") }
        assertEquals(listOf("", "p2", "p3"), cursors("recommend"))
        compose.runMain { vm.stepShortFeed(1) }
        core.await { vm.playback.session?.id == "d3" }
        compose.runMain { vm.stepShortFeed(1) }
        core.await { vm.playback.session?.id == "d6" }
    }

    @Test fun theGridShowsOnlyVideosUntilSwitchedOffAndTheLiveTabKeepsItsRooms() {
        val vm = open(hidesLive = true, grid = true)
        compose.onNodeWithText("抖音短片1").assertExists()
        compose.onNodeWithText("抖音短片3").assertExists()
        compose.onNodeWithText("直播间0").assertDoesNotExist()
        compose.onNodeWithText("直播间2").assertDoesNotExist()

        compose.runMain { vm.updateDouyinRecommendHidesLive(false) }
        compose.onNodeWithText("直播间0").assertExists()
        compose.onNodeWithText("抖音短片1").assertExists()

        compose.runMain { vm.updateDouyinRecommendHidesLive(true) }
        compose.onNodeWithText("直播间0").assertDoesNotExist()
        compose.runMain { assertTrue(vm.stepChannel(1)) }
        core.await { vm.channelId == "live" && vm.feeds["douyin/live"]?.load is Load.Ready }
        // 直播, the first tab that is not a swipe feed, opens on its rooms' banner, one room at a time.
        compose.onNodeWithContentDescription("播放直播间8").assertExists()
    }

    @Test fun theChoiceOutlivesTheViewModel() {
        val vm = core.readyVm(Mode.DOUYIN).also { vms += it }
        compose.runMain { vm.updateDouyinRecommendHidesLive(true) }
        assertTrue(core.readyVm(Mode.DOUYIN).also { vms += it }.douyinRecommendHidesLive)
        compose.runMain { vm.updateDouyinRecommendHidesLive(false) }
        assertFalse(core.readyVm(Mode.DOUYIN).also { vms += it }.douyinRecommendHidesLive)
    }
}

import AVFoundation
import AVKit
import MediaPlayer
import SafariServices
import UIKit

/// The long videos of the list one was opened from, each played once (#1742).
struct VideoQueue {
    private let cards: [MediaCard]
    private var played: Set<MediaCard>
    private(set) var current: MediaCard

    init(_ list: [MediaCard], playing card: MediaCard) {
        cards = list.filter { $0.destination == .player(.longPlayer) && !$0.isLive }
        played = [card]
        current = card
    }

    /// The next card of the list, or one of those not played yet at random; nil once there is none.
    mutating func advance(shuffled: Bool) -> MediaCard? {
        let next = shuffled
            ? cards.filter { !played.contains($0) }.randomElement()
            : cards.firstIndex(of: current).flatMap { cards.indices.contains($0 + 1) ? cards[$0 + 1] : nil }
        guard let next else { return nil }
        played.insert(next)
        current = next
        return next
    }
}

@MainActor
final class LongPlayerViewController: UIViewController {

    private var card: MediaCard
    var playingCard: MediaCard { card }
    private var episodeIndex: Int
    /// Opened without an episode: the stream waits for the detail's resume episode.
    private let startsAtResume: Bool
    private let initialRouteId: String
    private let store: AppStore
    private let router: AppRouting
    private var detail: MediaDetailData
    /// A finished download playing from disk or the core's local bundle: no /api/v1/play, no detail fetch.
    private var offlineDownload: CoreDownloadItem?

    enum StageLayoutMode: Equatable {
        case portraitStacked
        case landscapeSplit
        case fullscreen
    }

    private(set) var selectedRouteIndex: Int = 0
    /// 默认播放倍速, or what was picked for this title, which leaves the setting alone (#1735).
    private(set) var playbackSpeed: Float
    private(set) var isHUDVisible: Bool = true
    private var isScrubbing: Bool = false
    private var isScreenLocked: Bool = false
    private var isBoostSpeedActive: Bool = false
    /// Parallel detail startup guard: prevents duplicate `startStream()` when detail finishes after 1.5s cap.
    private var detailStartToken: Int = 0
    private var detailStreamStartedForToken: Int = 0
    /// Local like / follow, used only without a core (catalogue preview).
    private var isLiked: Bool = false
    private var isFollowed: Bool = false
    private var isDescriptionExpanded: Bool = false

    // Playback
    private(set) lazy var engine: PlaybackEngine = makeEngine()
    private lazy var danmakuEngine = DanmakuEngine(store: store)
    /// The core's like / collect / follow state for the card on stage.
    private var actions: PlayActionState?
    private var loadedSessionId = ""
    private var subtitleTrack: SubtitleTrack?
    private var subtitleItem: SubtitleTrackItem?
    private var subtitleTask: Task<Void, Never>?
    private struct InlineReplyTarget {
        let root: CommentItem
        let replyTo: CommentReplyItem?
    }

    private var commentsLoadedFor = ""
    private var commentsNextCursor = ""
    private var commentsHasMore = false
    private var commentsTotalCount = 0
    private var commentsCanPost: Bool?
    private var commentsCanLike = false
    private var commentsLikeHint = ""
    private var commentSortNewest = false
    private var commentReplyTarget: InlineReplyTarget?
    private var isPostingComment = false
    private var isLoadingComments = false
    private var commentsError: String?
    /// The core answered `unsupported` for this card's comments (plugins such as 懂片帝, TVBox, live).
    private var commentsUnsupported = false
    /// The comment rows on screen, so a like updates its row in place.
    private var commentRowViews: [String: CommentRowView] = [:]
    private var replyRowViews: [String: CommentRowView] = [:]
    private lazy var commentTranslations: CommentTranslations = {
        let translations = CommentTranslations()
        translations.onChange = { [weak self] id in
            let row = self?.commentRowViews[id] ?? self?.replyRowViews[id]
            row?.translation = self?.commentTranslations.byId[id]
        }
        return translations
    }()
    private var titleTranslation: (original: String, chinese: String, showsOriginal: Bool)?
    private var expandedReplyParents: Set<String> = []
    private var fetchedRepliesParents: Set<String> = []
    private var replyCursorByParent: [String: String] = [:]
    private var replyHasMoreByParent: [String: Bool] = [:]
    private var loadingRepliesForParent: Set<String> = []
    private var replyErrorByParent: [String: String] = [:]
    private var commentEmotes: [EmotePackageItem] = []
    private let commentEmoteButton = UIButton(type: .system)
    private var liveChatItems: [CoreDanmakuItem] = []
    /// The stage fills the screen without rotating: vertical videos, and iPad / Mac.
    private var fillsScreen = false
    private var danmakuSessionId = ""
    private var lastPlayingVisual: Bool?
    /// Extra live streams of the grid, by room index; the main `engine` plays another of its rooms.
    private var extraLiveEngines: [Int: PlaybackEngine] = [:]
    private var liveTileHosts: [Int: UIView] = [:]
    private var liveTileArt: [Int: MediaArtworkView] = [:]

    private var playback: PlaybackState { engine.state }
    private var session: PlaySessionData? { engine.state.session }
    var isPlaying: Bool { engine.state.isPlaying }
    private var currentSeconds: Int { Int(engine.state.currentSec) }
    private var totalSeconds: Int { max(Int(engine.state.durationSec), session?.durationSec ?? card.durationSec, 1) }

    // Live multi-grid state
    private var liveLayout: LiveGridLayout
    private var liveRooms: [MediaCard] = []
    /// The live rooms of the list this one was opened from.
    private let liveList: [MediaCard]
    /// What plays on after this video, and after its 分P or 合集.
    private var queue: VideoQueue
    /// How many rooms the layout shows; the free places take a room from 添加直播间.
    private var liveTileCount: Int {
        switch liveLayout {
        case .single: return 1
        case .split: return 3
        case .quad: return 4
        }
    }
    private var activeLiveTileIndex: Int = 0

    // Portrait lower tab state: 0 = 简介, 1 = 评论 or 弹幕, 2 = 关注 (live only)
    private var activeTabIndex: Int = 0 {
        didSet {
            if activeTabIndex == 2, oldValue != 2 { liveRoomsPage?.reload() }
        }
    }
    private var comments: [CommentItem] = []

    // MARK: - Stage Views

    private let stageContainer = UIView()
    private let singleStageArtwork = MediaArtworkView()
    private let videoHost = UIView()
    private let stageSpinner = UIActivityIndicatorView(style: .large)
    private let errorStack = UIStackView()
    private let errorLabel = UILabel()
    private let liveGridContainer = UIView()
    private let danmakuLayerView = UIView()

    private let subtitleContainer = UIView()
    private let subtitleZhLabel = UILabel()
    private let subtitleEnLabel = UILabel()
    private var subtitleBottomConstraint: NSLayoutConstraint!

    private let hudOverlay = LongPlayerPassThroughView()
    private let topScrim = GradientView(
        colors: [UIColor(white: 0, alpha: 0.72), UIColor(white: 0, alpha: 0.28), .clear],
        locations: [0.0, 0.55, 1.0]
    )
    private let bottomScrim = GradientView(
        colors: [.clear, UIColor(white: 0, alpha: 0.45), UIColor(white: 0, alpha: 0.84)],
        locations: [0.0, 0.48, 1.0]
    )
    private var topScrimHeight: NSLayoutConstraint!
    private var bottomScrimHeight: NSLayoutConstraint!

    private let topBar = UIStackView()
    private let backButton = UIButton(type: .system)
    private let stageTitleLabel = UILabel()
    private let stageEpisodePill = PillBadgeView()
    private let liveGridButton = UIButton(type: .system)
    private let airPlayButton = AVRoutePickerView()
    private let castButton = UIButton(type: .system)
    private let pipButton = UIButton(type: .system)
    private let moreButton = UIButton(type: .system)
    private let fullscreenButton = UIButton(type: .system)
    private let screenTurnButton = UIButton(type: .system)

    private var topBarTopConstraint: NSLayoutConstraint!
    private var topBarLeadingConstraint: NSLayoutConstraint!
    private var topBarTrailingConstraint: NSLayoutConstraint!
    private var bottomBarLeadingConstraint: NSLayoutConstraint!
    private var bottomBarTrailingConstraint: NSLayoutConstraint!
    private var bottomBarBottomConstraint: NSLayoutConstraint!

    private let tapOverlay = UIView()
    private(set) var stageSingleTap: UITapGestureRecognizer!
    private(set) var stageDoubleTap: UITapGestureRecognizer!
    private var stagePan: UIPanGestureRecognizer!
    private var stageLongPress: UILongPressGestureRecognizer!
    private var slideBackPanGesture: UIPanGestureRecognizer?
    private var dismissCommentKeyboardTap: UITapGestureRecognizer!

    private enum StagePanMode {
        case none
        case ignored
        case brightness
        case volume
        case scrub
        case verticalAction
    }
    private var panMode: StagePanMode = .none
    private var panStartPoint: CGPoint = .zero
    private var panStartBrightness: CGFloat = 0.5
    private var panStartVolume: Float = 0.5
    private var panStartSeconds: Double = 0
    private var panCurrentScrubTarget: Double = 0
    private var lastScrubSeekTime: CFTimeInterval = 0
    private var panLastChapterIndex: Int?
    private var accumulatedSeekDelta: Int = 0
    private var accumulatedSeekSide: Int = 0

    private let systemVolumeView = MPVolumeView(frame: CGRect(x: -2000, y: -2000, width: 120, height: 32))
    private let lightHaptic = UIImpactFeedbackGenerator(style: .light)
    private let meterHUD = StageMeterHUDView()
    private let boostSpeedPill = StageCapsuleHUDView()
    private let scrubPreviewPill = StageScrubPreviewHUDView()
    private let leftSeekRipple = StageSeekRippleView(isForward: false)
    private let rightSeekRipple = StageSeekRippleView(isForward: true)
    private let screenLockButton = UIButton(type: .system)
    private var screenLockButtonLeadingConstraint: NSLayoutConstraint!

    private let centerPlayBadge = UIButton(type: .custom)

    private let bottomBar = UIStackView()
    private let scrubRow = UIStackView()
    private let controlsRow = UIStackView()
    private let controlsSpacer = UIView()
    private let liveScrubSpacer = UIView()
    private let playPauseButton = UIButton(type: .system)
    private let nextEpisodeButton = UIButton(type: .system)
    private let scrubber = LongPlayerScrubberView()
    private var sponsor = SponsorSkipper()
    private let sponsorButton = UIButton(type: .system)
    private let timeLabel = UILabel()
    private let danmakuToggleButton = UIButton(type: .system)
    private let danmakuSettingsButton = UIButton(type: .system)
    private let qualityButton = UIButton(type: .system)
    private let routeButton = UIButton(type: .system)
    private let speedButton = UIButton(type: .system)
    private let episodesSheetButton = UIButton(type: .system)
    private var isWideControlsBar: Bool = false

    // Stage and detail layout constraints for portrait stacked, iPad landscape split, and fullscreen
    private var stagePortraitTop: NSLayoutConstraint!
    private var stagePortraitHeight: NSLayoutConstraint!
    private var stagePortraitMultiHeight: NSLayoutConstraint!
    private var stageLandscapeTop: NSLayoutConstraint!
    private var stageLandscapeBottom: NSLayoutConstraint!
    private var stageFullTrailing: NSLayoutConstraint!
    private var stageSplitTrailing: NSLayoutConstraint!
    private var detailPortraitTop: NSLayoutConstraint!
    private var detailPortraitLeading: NSLayoutConstraint!
    private var detailSplitTop: NSLayoutConstraint!
    private var detailSplitWidth: NSLayoutConstraint!
    private let splitDividerView = UIView()

    struct PortraitStageMetrics: Equatable {
        let collapsedHeight: CGFloat
        let expandedHeight: CGFloat

        var isCollapsible: Bool {
            expandedHeight > collapsedHeight + 8
        }

        var travel: CGFloat {
            max(0, expandedHeight - collapsedHeight)
        }

        func height(for collapseProgress: CGFloat) -> CGFloat {
            guard isCollapsible else { return expandedHeight }
            let clamped = max(0, min(1, collapseProgress))
            return round(expandedHeight - (expandedHeight - collapsedHeight) * clamped)
        }
    }

    private(set) var portraitStageMetrics = PortraitStageMetrics(collapsedHeight: 244, expandedHeight: 244)
    private(set) var isCollapsiblePortraitVideo: Bool = false
    private(set) var portraitCollapseProgress: CGFloat = 0
    private var portraitCollapseCardId: String = ""
    private var isAdjustingNestedScroll: Bool = false
    private var isNestedScrollDragging: Bool = false
    private var nestedScrollLastOffsetY: CGFloat = 0
    private var tabBarPanStartProgress: CGFloat = 0
    private(set) var tabBarPanGesture: UIPanGestureRecognizer!

    // MARK: - Portrait Detail Panel

    private let portraitDetailContainer = UIView()
    private let tabBarContainer = UIView()
    private let portraitGrabberView = UIView()
    private let tabButtonsStack = UIStackView()
    private var tabButtons: [UIButton] = []
    private let tabUnderline = UIView()
    private var tabUnderlineCenterX: NSLayoutConstraint!
    private var tabUnderlineWidth: NSLayoutConstraint!
    private var tabButtonsBeforePill: NSLayoutConstraint!
    private let danmakuPillControl = UIControl()
    private let danmakuPillLabel = UILabel()
    private let danmakuPillIcon = UIImageView()

    private let tabsPagingScrollView = UIScrollView()
    private let introScrollView = UIScrollView()
    private let introContentStack = UIStackView()
    private let commentsScrollView = UIScrollView()
    private let commentsContentStack = UIStackView()
    /// 关注 of the live player: a tap changes the room without covering the picture (#1580).
    private var liveRoomsPage: LiveRoomPickerViewController?
    private var lastTabsPagingWidth: CGFloat = 0
    private var isProgrammaticTabScroll = false
    private var isSyncingTabPagingOffset = false
    private var hasBuiltLiveChatForCurrentSwipe = false

    // Inline sticky comment compose bar (visible on 评论 tab)
    private let commentFooterBackdrop = UIView()
    private let commentFooterContainer = UIView()
    private let commentReplyBar = UIView()
    private let commentReplyLabel = UILabel()
    private let commentInputRow = UIStackView()
    private let commentInputField = UITextField()
    private let commentSendButton = UIButton(type: .system)
    private let commentReadOnlyLabel = UILabel()

    private nonisolated(unsafe) var hudHideTimer: Timer?
    private nonisolated(unsafe) var meterHideTimer: Timer?
    private nonisolated(unsafe) var seekRippleHideTimer: Timer?
    private nonisolated(unsafe) var lockButtonHideTimer: Timer?

    private static let postableCommentSources: Set<ModeID> = [.douyin, .bili, .tiktok]

    private var accentColor: UIColor { Theme.accent(for: card.source) }
    private var isLiveMode: Bool { card.isLive || card.source == .live }
    /// Film and drama sites, built-in or plugin, get the cinema chrome (seasons, lines, cast).
    private var isCinemaVODMode: Bool { card.source.group == .vodDrama }
    /// Sites with creator pages, and a plugin work whose author came with a token for one.
    private var supportsCreatorProfile: Bool {
        ([.bili, .youtube, .douyin, .tiktok].contains(card.source) || !card.authorToken.isEmpty) && !card.authorId.isEmpty
    }

    /// The live room playing as its own session tells it: a card made from a room's address names neither host nor title (#1944).
    private var liveRoom: MediaCard? {
        guard isLiveMode, let room = session?.card, room.id == card.id else { return nil }
        return room
    }

    private var shownTitle: String { liveRoom.flatMap { $0.title.isEmpty ? nil : $0.title } ?? card.title }

    /// The number a live room is found by on its site, "" where it goes by a name.
    private var liveRoomNumber: String {
        guard isLiveMode, [.live, .bili].contains(card.source), let number = card.id.split(separator: ":").dropFirst().first,
              number.allSatisfy({ $0.isASCII && $0.isNumber }) else { return "" }
        return String(number)
    }

    private var displayedChapters: [ChapterMarkerItem] {
        if let chapters = session?.chapters, !chapters.isEmpty { return chapters }
        if store.usesMockData, card.source == .youtube {
            return [
                ChapterMarkerItem(title: "开场概览", startSec: 0, endSec: 210),
                ChapterMarkerItem(title: "媒体引擎架构", startSec: 210, endSec: 540),
                ChapterMarkerItem(title: "零拷贝硬解管线", startSec: 540, endSec: 980),
                ChapterMarkerItem(title: "功耗与码率实测", startSec: 980, endSec: 1620),
            ]
        }
        return []
    }

    private var showsInlineCommentCompose: Bool {
        guard !isLiveMode else { return false }
        return store.coreRepository != nil
            && (commentsCanPost ?? (Self.postableCommentSources.contains(card.source) || card.source.capabilities.contains(.commentPost)))
    }

    private var seasonRoute: MediaRoute? {
        detail.routes.first { $0.id == "season" && $0.episodes.count > 1 }
    }

    /// The playing video's place in the 合集. `card` stays the video the player opened with, so once
    /// the 合集 plays only `episodeIndex` tells which one is on (#1476).
    private var seasonPosition: Int {
        if playsSeason { return episodeIndex }
        return seasonRoute?.episodes.firstIndex { $0.id == card.id } ?? 0
    }

    private var playsSeason: Bool {
        routeOptions.indices.contains(selectedRouteIndex) && routeOptions[selectedRouteIndex].id == "season"
    }

    /// The 合集 video after this one, while its own 分P play with the 合集 beside them.
    private var nextSeasonEpisode: EpisodeItem? {
        guard !playsSeason, let episodes = seasonRoute?.episodes,
              let position = episodes.firstIndex(where: { $0.id == card.id }), episodes.indices.contains(position + 1) else { return nil }
        return episodes[position + 1]
    }

    private var displayedComments: [CommentItem] {
        let pinned = comments.filter(\.isPinned)
        let normal = comments.filter { !$0.isPinned }
        if commentSortNewest {
            return pinned + normal.sorted { $0.timeText > $1.timeText }
        }
        return pinned + normal
    }

    private var currentEpisodes: [EpisodeItem] {
        if let item = offlineDownload {
            return OfflineDownloadGroup.playableEpisodes(store.downloads, around: item).map { job in
                EpisodeItem(index: job.episodeIndex, id: job.episodeId, title: OfflineDownloadGroup.episodeTitle(job), durationSec: 0, isCurrent: job.episodeIndex == episodeIndex, badge: "已下载")
            }
        }
        if let session, !session.episodes.isEmpty { return session.episodes }
        guard detail.routes.indices.contains(selectedRouteIndex) else {
            return detail.routes.first?.episodes ?? []
        }
        return detail.routes[selectedRouteIndex].episodes
    }

    /// The route marked as playing: none while a plugin plays a line that is no route's, so that 智能优选 can be
    /// gone back to (#1757).
    private var playingRouteIndex: Int {
        if card.source.isPlugin, let routes = session?.routes, !routes.isEmpty, !routes.contains(where: \.active) { return -1 }
        return selectedRouteIndex
    }

    /// Routes to switch between: the session's (with the active one marked), else the detail's.
    private var routeOptions: [MediaRoute] {
        if let session, !session.routes.isEmpty {
            return session.routes.map { MediaRoute(id: $0.id, name: $0.label, qualityHint: "", episodes: []) }
        }
        return detail.routes
    }

    private var playableRoutes: [MediaRoute] {
        routeOptions.filter { $0.id != "season" }
    }

    private var useGrid: Bool { isLiveMode && liveLayout != .single }

    // MARK: - Init

    /// `playlist` is the list the card was opened from: the rooms beside a live one, the videos after another (#1742).
    init(card: MediaCard, episodeIndex: Int?, multiLive: Bool, playlist: [MediaCard] = [], store: AppStore, router: AppRouting, offlineDownload: CoreDownloadItem? = nil, initialTab: Int = 0, initialRouteId: String = "") {
        self.initialRouteId = initialRouteId
        self.card = card
        self.liveList = playlist.filter(\.isLiveRoomOnAir)
        self.queue = VideoQueue(playlist, playing: card)
        self.portraitCollapseCardId = card.id
        let resolvedEpisode = episodeIndex ?? (card.episode > 0 ? card.episode - 1 : 0)
        self.episodeIndex = max(0, resolvedEpisode)
        self.startsAtResume = episodeIndex == nil && offlineDownload == nil
        self.store = store
        self.router = router
        self.offlineDownload = offlineDownload
        self.activeTabIndex = max(0, min(1, initialTab))
        // Without a core the catalogue fills the page; with one the real detail loads in viewDidLoad.
        let loadedDetail = store.coreRepository == nil ? store.repository.detail(for: card) : Self.emptyDetail(for: card)
        self.detail = loadedDetail
        self.comments = loadedDetail.comments
        self.isFollowed = loadedDetail.followed
        self.playbackSpeed = PlaybackMath.clampedRate(store.settings.defaultSpeed)
        self.liveLayout = multiLive ? .quad : store.liveGridLayout
        super.init(nibName: nil, bundle: nil)

        if (card.source == .live || multiLive) && store.coreRepository == nil {
            var rooms = store.repository.feed(mode: .live, channelId: "all", filterChip: nil).gridItems
            if !rooms.contains(where: { $0.id == card.id }) {
                rooms.insert(card, at: 0)
            }
            self.liveRooms = Array(rooms.prefix(4))
            self.activeLiveTileIndex = self.liveRooms.firstIndex(where: { $0.id == card.id }) ?? 0
        } else if isLiveMode || multiLive {
            self.liveRooms = [card]
            fillLiveRooms(from: self.liveList)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        hudHideTimer?.invalidate()
        meterHideTimer?.invalidate()
        seekRippleHideTimer?.invalidate()
        lockButtonHideTimer?.invalidate()
    }

    private var activeScreen: UIScreen {
        view.window?.windowScene?.screen ?? UIScreen.main
    }

    /// Parallel startup rule: only wait for detail when a multi-episode drama/VOD has unknown
    /// resume episode (`card.episode == 0`); everything else starts playback and detail in parallel.
    private func shouldWaitForDetailBeforePlay(for target: MediaCard) -> Bool {
        guard !isLiveMode, offlineDownload == nil, store.coreRepository != nil else { return false }
        if target.source == .bili || target.source == .youtube { return false }
        if target.episode > 0 || target.totalEpisodes <= 1 { return false }
        return true
    }

    /// What the card alone tells; `seasons` keeps the season row up while a season switch loads.
    private static func emptyDetail(for card: MediaCard, seasons: [SeasonItem] = []) -> MediaDetailData {
        MediaDetailData(
            card: card, seriesTitle: card.title, seriesMeta: "", studioName: card.author, description: card.subtitle,
            year: "", area: "", tags: [], actors: [], castMembers: [], seasons: seasons, activeSeasonIndex: 0,
            originalNovelCard: nil, routes: [], resumeRouteId: "", resumeEpisodeIndex: 0, resumePositionSec: 0,
            collected: false, followed: false, related: [], comments: []
        )
    }

    private func makeEngine() -> PlaybackEngine {
        let engine = PlaybackEngine(store: store)
        engine.isShortForm = false
        engine.allowsAutomaticPiP = true
        engine.onRestoreFromPiP = { [weak self] completion in
            guard let self else {
                completion(false)
                return
            }
            self.router.restoreLongPlayerFromPiP(self, completion: completion)
        }
        engine.group = self
        engine.setRate(playbackSpeed)
        engine.onStateChange = { [weak self] state in self?.playbackStateChanged(state) }
        engine.onEnded = { [weak self] in self?.playbackEnded() }
        engine.onLineSwitch = { [weak self] line in
            guard let self else { return }
            ToastPresenter.show("当前线路播放中断，正在切换到「\(line)」", in: self)
        }
        return engine
    }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    // MARK: - Lifecycle

    /// It was playing when a page, as the creator's, covered it: it plays on once that closes (#1715).
    private var liveInfo: LiveStreamInfoOverlay?
    private var showingLiveCreator = false
    private var pausedByCover = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        setupStage()
        setupPortraitDetailPanel()
        setupSlideBackGesture()
        applyOrientationLayout(for: view.bounds.size)
        refreshStageContent()
        updatePortraitStageHeight(for: view.bounds.size, animated: true)
        refreshPortraitTabTitles()
        refreshPortraitTabAppearance()
        rebuildPortraitTabContent(preservingScroll: false)

        observeUserInterfaceStyleChange { vc in
            vc.refreshDynamicChrome()
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleLibraryDidChange),
            name: .myDouyinLibraryDidChange,
            object: store
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleSettingsDidChange),
            name: .myDouyinSettingsDidChange,
            object: store
        )

        router.registerLongPlayer(self)

        if startsAtResume && shouldWaitForDetailBeforePlay(for: card) {
            loadDetail(thenPlay: true)
        } else {
            startStream(routeId: initialRouteId)
            if offlineDownload == nil { loadDetail(thenPlay: false) }
        }
        if isLiveMode { loadLiveRooms() }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if slideBackPanGesture == nil {
            setupSlideBackGesture()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        showingLiveCreator = false
        store.recordHistory(card)
        scheduleAutoHideHUD()
        if pausedByCover {
            pausedByCover = false
            engine.play()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        hudHideTimer?.invalidate()
        meterHideTimer?.invalidate()
        seekRippleHideTimer?.invalidate()
        lockButtonHideTimer?.invalidate()
        if isBoostSpeedActive {
            isBoostSpeedActive = false
            engine.setTemporaryBoostRate(nil)
            boostSpeedPill.setVisible(false, animated: false)
        }
        let isInteractiveDismiss = isBeingDismissed
            && (transitionCoordinator?.isInteractive == true || slideBackTransition?.isInteracting == true)
        if isInteractiveDismiss {
            return
        }
        if isBeingDismissed {
            closeAllPlayback()
        } else if !showingLiveCreator {
            pausedByCover = engine.state.isPlaying
            engine.pause()
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || (presentingViewController == nil && navigationController == nil) {
            closeAllPlayback()
        }
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        applyOrientationLayout(for: view.bounds.size)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyOrientationLayout(for: view.bounds.size)
        let pagingWidth = tabsPagingScrollView.bounds.width
        if pagingWidth > 0, abs(pagingWidth - lastTabsPagingWidth) > 0.5 {
            lastTabsPagingWidth = pagingWidth
            if !tabsPagingScrollView.isDragging && !tabsPagingScrollView.isDecelerating {
                isProgrammaticTabScroll = false
                let targetX = CGFloat(activeTabIndex) * pagingWidth
                if abs(tabsPagingScrollView.contentOffset.x - targetX) > 0.5 {
                    isSyncingTabPagingOffset = true
                    tabsPagingScrollView.contentOffset = CGPoint(x: targetX, y: 0)
                    isSyncingTabPagingOffset = false
                }
            }
        }
        if !tabsPagingScrollView.isDragging && !tabsPagingScrollView.isDecelerating && !isProgrammaticTabScroll {
            updateTabUnderline(animated: false)
        }
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate { _ in
            self.applyOrientationLayout(for: size)
            self.view.layoutIfNeeded()
        }
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        traitCollection.userInterfaceIdiom == .phone ? .allButUpsideDown : .all
    }

    override var prefersStatusBarHidden: Bool { isFullscreen }
    override var prefersHomeIndicatorAutoHidden: Bool { isFullscreen }

    // MARK: - Fullscreen & Split Layout

    var isFullscreen: Bool {
        isFullscreen(at: view.bounds.size)
    }

    var currentStageLayoutMode: StageLayoutMode {
        stageLayoutMode(for: view.bounds.size)
    }

    static func resolvedStageLayoutMode(size: CGSize, idiom: UIUserInterfaceIdiom, fillsScreen: Bool) -> StageLayoutMode {
        if fillsScreen || (idiom == .phone && size.width > size.height) {
            return .fullscreen
        }
        if idiom != .phone && size.width > size.height && size.width >= 700 {
            return .landscapeSplit
        }
        return .portraitStacked
    }

    private func stageLayoutMode(for size: CGSize) -> StageLayoutMode {
        Self.resolvedStageLayoutMode(size: size, idiom: traitCollection.userInterfaceIdiom, fillsScreen: fillsScreen)
    }

    private func splitPanelWidth(for totalWidth: CGFloat) -> CGFloat {
        let width = min(400, max(320, round(totalWidth * 0.34)))
        return isLiveMode ? round(width * 0.65) : width
    }

    /// A phone turned sideways plays full screen; an iPad or Mac window in landscape shows a split layout unless fullscreen is toggled.
    private func isFullscreen(at size: CGSize) -> Bool {
        stageLayoutMode(for: size) == .fullscreen
    }

    private var isVerticalVideo: Bool {
        let size = engine.state.videoSize
        if size.width > 0, size.height > 0 { return size.height > size.width }
        return session?.card.isVertical ?? card.isVertical
    }

    /// A landscape video on a phone turns the phone sideways; a vertical one, or any on iPad / Mac,
    /// fills the screen where it is (toggling fullscreen <-> split-window on iPad landscape).
    @objc private func didTapFullscreen() {
        if isFullscreen {
            exitFullscreen()
        } else if traitCollection.userInterfaceIdiom == .phone, !isVerticalVideo {
            requestOrientation(.landscapeRight)
        } else {
            setFillsScreen(true)
        }
    }

    @objc private func didTapScreenTurn() {
        guard !isScreenLocked else { return }
        let landscape = !PlayerScreenTurn.isLandscape(view.bounds.size)
        let previousFullscreen = fillsScreen
        if fillsScreen { setFillsScreen(false) }
        PlayerScreenTurn.request(from: self, landscape: landscape) { [weak self] in
            guard let self else { return }
            if previousFullscreen { self.setFillsScreen(true) }
            ToastPresenter.show("当前窗口不支持切换屏幕方向", in: self)
        }
    }

    private func exitFullscreen() {
        if fillsScreen {
            setFillsScreen(false)
        } else {
            requestOrientation(.portrait)
        }
    }

    private func setFillsScreen(_ on: Bool) {
        fillsScreen = on
        UIView.animate(withDuration: 0.25) {
            self.applyOrientationLayout(for: self.view.bounds.size)
            self.view.layoutIfNeeded()
        }
    }

    /// Turns the window; where it cannot turn, the stage fills the screen instead.
    private func requestOrientation(_ mask: UIInterfaceOrientationMask) {
        turnWindow(to: mask) { [weak self] in self?.setFillsScreen(mask != .portrait) }
    }

    // MARK: - Stage Setup

    private func setupStage() {
        stageContainer.overrideUserInterfaceStyle = .dark
        stageContainer.backgroundColor = .black
        stageContainer.clipsToBounds = true
        stageContainer.accessibilityIdentifier = "longPlayer.stageContainer"
        stageContainer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stageContainer)

        videoHost.isUserInteractionEnabled = false
        videoHost.accessibilityIdentifier = "longPlayer.videoHost"
        videoHost.translatesAutoresizingMaskIntoConstraints = false
        stageContainer.addSubview(videoHost)

        singleStageArtwork.applyContinuousCorners(0)
        singleStageArtwork.translatesAutoresizingMaskIntoConstraints = false
        stageContainer.addSubview(singleStageArtwork)

        stageSpinner.color = UIColor(white: 1, alpha: 0.85)
        stageSpinner.hidesWhenStopped = true
        stageSpinner.translatesAutoresizingMaskIntoConstraints = false

        errorLabel.font = .systemFont(ofSize: 13, weight: .medium)
        errorLabel.textColor = .white
        errorLabel.textAlignment = .center
        errorLabel.numberOfLines = 3
        var retryConfig = UIButton.Configuration.filled()
        retryConfig.baseBackgroundColor = UIColor(white: 1, alpha: 0.18)
        retryConfig.baseForegroundColor = .white
        retryConfig.cornerStyle = .capsule
        retryConfig.title = "重试"
        let retryButton = UIButton(configuration: retryConfig)
        retryButton.addTarget(self, action: #selector(didTapRetry), for: .touchUpInside)
        errorStack.axis = .vertical
        errorStack.alignment = .center
        errorStack.spacing = 10
        errorStack.isHidden = true
        errorStack.addArrangedSubview(errorLabel)
        errorStack.addArrangedSubview(retryButton)
        errorStack.translatesAutoresizingMaskIntoConstraints = false

        liveGridContainer.backgroundColor = .black
        liveGridContainer.translatesAutoresizingMaskIntoConstraints = false
        liveGridContainer.isHidden = true
        stageContainer.addSubview(liveGridContainer)

        danmakuLayerView.backgroundColor = .clear
        danmakuLayerView.clipsToBounds = true
        danmakuLayerView.isUserInteractionEnabled = false
        danmakuLayerView.accessibilityIdentifier = "longPlayer.danmakuLayer"
        danmakuLayerView.translatesAutoresizingMaskIntoConstraints = false
        stageContainer.addSubview(danmakuLayerView)
        danmakuEngine.overlay.frame = danmakuLayerView.bounds
        danmakuEngine.overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        danmakuLayerView.addSubview(danmakuEngine.overlay)

        // Hidden offscreen MPVolumeView keeps native system volume slider active without showing OS HUD.
        systemVolumeView.alpha = 0.01
        systemVolumeView.isUserInteractionEnabled = false
        view.addSubview(systemVolumeView)

        // Tap & gesture surface (below HUD controls so buttons still receive touches, except in live quad mode)
        tapOverlay.backgroundColor = .clear
        tapOverlay.translatesAutoresizingMaskIntoConstraints = false
        stageContainer.addSubview(tapOverlay)

        stageSingleTap = UITapGestureRecognizer(target: self, action: #selector(handleStageSingleTap))
        stageSingleTap.numberOfTapsRequired = 1
        stageSingleTap.delegate = self

        stageDoubleTap = UITapGestureRecognizer(target: self, action: #selector(handleStageDoubleTap))
        stageDoubleTap.numberOfTapsRequired = 2
        stageDoubleTap.delegate = self
        stageSingleTap.require(toFail: stageDoubleTap)

        stagePan = UIPanGestureRecognizer(target: self, action: #selector(handleStagePan(_:)))
        stagePan.maximumNumberOfTouches = 1
        stagePan.delegate = self

        stageLongPress = UILongPressGestureRecognizer(target: self, action: #selector(handleStageLongPress(_:)))
        stageLongPress.minimumPressDuration = 0.3
        stageLongPress.delegate = self

        tapOverlay.addGestureRecognizer(stageSingleTap)
        tapOverlay.addGestureRecognizer(stageDoubleTap)
        tapOverlay.addGestureRecognizer(stagePan)
        tapOverlay.addGestureRecognizer(stageLongPress)

        // Bilingual subtitle pill
        subtitleContainer.backgroundColor = UIColor(white: 0.0, alpha: 0.66)
        subtitleContainer.applyContinuousCorners(8)
        subtitleContainer.isUserInteractionEnabled = false
        subtitleContainer.translatesAutoresizingMaskIntoConstraints = false

        subtitleZhLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        subtitleZhLabel.textColor = .white
        subtitleZhLabel.textAlignment = .center
        subtitleZhLabel.numberOfLines = 1

        subtitleEnLabel.font = .systemFont(ofSize: 10.5, weight: .medium)
        subtitleEnLabel.textColor = UIColor(white: 1.0, alpha: 0.76)
        subtitleEnLabel.textAlignment = .center
        subtitleEnLabel.numberOfLines = 1

        let subStack = UIStackView(arrangedSubviews: [subtitleZhLabel, subtitleEnLabel])
        subStack.axis = .vertical
        subStack.spacing = 2
        subStack.translatesAutoresizingMaskIntoConstraints = false
        subtitleContainer.addSubview(subStack)
        stageContainer.addSubview(subtitleContainer)

        // HUD Overlay
        hudOverlay.accessibilityIdentifier = "longPlayer.hudOverlay"
        hudOverlay.translatesAutoresizingMaskIntoConstraints = false
        stageContainer.addSubview(hudOverlay)

        hudOverlay.addSubview(topScrim)
        hudOverlay.addSubview(bottomScrim)
        topScrimHeight = topScrim.heightAnchor.constraint(equalToConstant: 62)
        bottomScrimHeight = bottomScrim.heightAnchor.constraint(equalToConstant: 60)
        NSLayoutConstraint.activate([
            topScrim.topAnchor.constraint(equalTo: hudOverlay.topAnchor),
            topScrim.leadingAnchor.constraint(equalTo: hudOverlay.leadingAnchor),
            topScrim.trailingAnchor.constraint(equalTo: hudOverlay.trailingAnchor),
            topScrimHeight,
            bottomScrim.bottomAnchor.constraint(equalTo: hudOverlay.bottomAnchor),
            bottomScrim.leadingAnchor.constraint(equalTo: hudOverlay.leadingAnchor),
            bottomScrim.trailingAnchor.constraint(equalTo: hudOverlay.trailingAnchor),
            bottomScrimHeight,
        ])

        // Tappable center Play/Pause button (visible whenever HUD is shown or video is paused)
        centerPlayBadge.backgroundColor = UIColor.black.withAlphaComponent(0.42)
        centerPlayBadge.tintColor = UIColor(white: 1.0, alpha: 0.96)
        centerPlayBadge.layer.cornerRadius = 27
        centerPlayBadge.layer.borderWidth = 0.75
        centerPlayBadge.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
        centerPlayBadge.clipsToBounds = true
        centerPlayBadge.alpha = 0
        centerPlayBadge.isHidden = true
        centerPlayBadge.accessibilityLabel = "播放或暂停"
        centerPlayBadge.addTarget(self, action: #selector(didTapPlayPause), for: .touchUpInside)
        centerPlayBadge.translatesAutoresizingMaskIntoConstraints = false
        stageContainer.addSubview(centerPlayBadge)
        NSLayoutConstraint.activate([
            centerPlayBadge.widthAnchor.constraint(equalToConstant: 54),
            centerPlayBadge.heightAnchor.constraint(equalToConstant: 54),
        ])
        stageContainer.addSubview(stageSpinner)
        stageContainer.addSubview(errorStack)

        let dismissTap = UITapGestureRecognizer(target: self, action: #selector(handleDismissCommentKeyboardTap))
        dismissTap.cancelsTouchesInView = true
        dismissTap.delegate = self
        view.addGestureRecognizer(dismissTap)
        dismissCommentKeyboardTap = dismissTap

        setupHUDTopBar()
        setupHUDBottomBar()
        setupStageGestureHUDs()

        stagePortraitTop = stageContainer.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor)
        stagePortraitHeight = stageContainer.heightAnchor.constraint(equalToConstant: 244)
        stagePortraitMultiHeight = stageContainer.heightAnchor.constraint(equalTo: stageContainer.widthAnchor, multiplier: 9.0 / 16.0, constant: 96)
        stageLandscapeTop = stageContainer.topAnchor.constraint(equalTo: view.topAnchor)
        stageLandscapeBottom = stageContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        stageFullTrailing = stageContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        subtitleBottomConstraint = subtitleContainer.bottomAnchor.constraint(equalTo: stageContainer.bottomAnchor, constant: -68)

        NSLayoutConstraint.activate([
            stageContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),

            singleStageArtwork.topAnchor.constraint(equalTo: stageContainer.topAnchor),
            singleStageArtwork.leadingAnchor.constraint(equalTo: stageContainer.leadingAnchor),
            singleStageArtwork.trailingAnchor.constraint(equalTo: stageContainer.trailingAnchor),
            singleStageArtwork.bottomAnchor.constraint(equalTo: stageContainer.bottomAnchor),

            videoHost.topAnchor.constraint(equalTo: stageContainer.topAnchor),
            videoHost.leadingAnchor.constraint(equalTo: stageContainer.leadingAnchor),
            videoHost.trailingAnchor.constraint(equalTo: stageContainer.trailingAnchor),
            videoHost.bottomAnchor.constraint(equalTo: stageContainer.bottomAnchor),

            stageSpinner.centerXAnchor.constraint(equalTo: stageContainer.centerXAnchor),
            stageSpinner.centerYAnchor.constraint(equalTo: stageContainer.centerYAnchor),

            errorStack.centerXAnchor.constraint(equalTo: stageContainer.centerXAnchor),
            errorStack.centerYAnchor.constraint(equalTo: stageContainer.centerYAnchor),
            errorStack.leadingAnchor.constraint(greaterThanOrEqualTo: stageContainer.leadingAnchor, constant: 32),
            errorStack.trailingAnchor.constraint(lessThanOrEqualTo: stageContainer.trailingAnchor, constant: -32),

            liveGridContainer.topAnchor.constraint(equalTo: stageContainer.topAnchor, constant: 48),
            liveGridContainer.leadingAnchor.constraint(equalTo: stageContainer.leadingAnchor),
            liveGridContainer.trailingAnchor.constraint(equalTo: stageContainer.trailingAnchor),
            liveGridContainer.bottomAnchor.constraint(equalTo: stageContainer.bottomAnchor, constant: -48),

            danmakuLayerView.topAnchor.constraint(equalTo: stageContainer.topAnchor, constant: 6),
            danmakuLayerView.leadingAnchor.constraint(equalTo: stageContainer.leadingAnchor),
            danmakuLayerView.trailingAnchor.constraint(equalTo: stageContainer.trailingAnchor),
            danmakuLayerView.heightAnchor.constraint(equalTo: stageContainer.heightAnchor, multiplier: 0.50),

            tapOverlay.topAnchor.constraint(equalTo: stageContainer.topAnchor),
            tapOverlay.leadingAnchor.constraint(equalTo: stageContainer.leadingAnchor),
            tapOverlay.trailingAnchor.constraint(equalTo: stageContainer.trailingAnchor),
            tapOverlay.bottomAnchor.constraint(equalTo: stageContainer.bottomAnchor),

            subStack.topAnchor.constraint(equalTo: subtitleContainer.topAnchor, constant: 5),
            subStack.bottomAnchor.constraint(equalTo: subtitleContainer.bottomAnchor, constant: -5),
            subStack.leadingAnchor.constraint(equalTo: subtitleContainer.leadingAnchor, constant: 10),
            subStack.trailingAnchor.constraint(equalTo: subtitleContainer.trailingAnchor, constant: -10),
            subtitleContainer.centerXAnchor.constraint(equalTo: stageContainer.centerXAnchor),
            subtitleContainer.leadingAnchor.constraint(greaterThanOrEqualTo: stageContainer.leadingAnchor, constant: 16),
            subtitleContainer.trailingAnchor.constraint(lessThanOrEqualTo: stageContainer.trailingAnchor, constant: -16),
            subtitleBottomConstraint,

            hudOverlay.topAnchor.constraint(equalTo: stageContainer.topAnchor),
            hudOverlay.leadingAnchor.constraint(equalTo: stageContainer.leadingAnchor),
            hudOverlay.trailingAnchor.constraint(equalTo: stageContainer.trailingAnchor),
            hudOverlay.bottomAnchor.constraint(equalTo: stageContainer.bottomAnchor),

            centerPlayBadge.centerXAnchor.constraint(equalTo: stageContainer.centerXAnchor),
            centerPlayBadge.centerYAnchor.constraint(equalTo: stageContainer.centerYAnchor),
        ])

        // Keep liveGridContainer interactive above tapOverlay when in multi-live grid
        stageContainer.bringSubviewToFront(liveGridContainer)
        stageContainer.bringSubviewToFront(danmakuLayerView)
        stageContainer.bringSubviewToFront(subtitleContainer)
        stageContainer.bringSubviewToFront(leftSeekRipple)
        stageContainer.bringSubviewToFront(rightSeekRipple)
        stageContainer.bringSubviewToFront(hudOverlay)
        stageContainer.bringSubviewToFront(meterHUD)
        stageContainer.bringSubviewToFront(sponsorButton)
        stageContainer.bringSubviewToFront(boostSpeedPill)
        stageContainer.bringSubviewToFront(scrubPreviewPill)
        stageContainer.bringSubviewToFront(screenLockButton)
        stageContainer.bringSubviewToFront(centerPlayBadge)
        stageContainer.bringSubviewToFront(stageSpinner)
        stageContainer.bringSubviewToFront(errorStack)
    }

    private func setupStageGestureHUDs() {
        meterHUD.translatesAutoresizingMaskIntoConstraints = false
        stageContainer.addSubview(meterHUD)

        boostSpeedPill.translatesAutoresizingMaskIntoConstraints = false
        stageContainer.addSubview(boostSpeedPill)

        scrubPreviewPill.translatesAutoresizingMaskIntoConstraints = false
        stageContainer.addSubview(scrubPreviewPill)

        var sponsorCfg = UIButton.Configuration.filled()
        sponsorCfg.baseBackgroundColor = UIColor.black.withAlphaComponent(0.7)
        sponsorCfg.baseForegroundColor = .white
        sponsorCfg.cornerStyle = .capsule
        sponsorButton.configuration = sponsorCfg
        sponsorButton.isHidden = true
        sponsorButton.translatesAutoresizingMaskIntoConstraints = false
        sponsorButton.addTarget(self, action: #selector(didTapSponsor), for: .touchUpInside)
        stageContainer.addSubview(sponsorButton)

        leftSeekRipple.translatesAutoresizingMaskIntoConstraints = false
        rightSeekRipple.translatesAutoresizingMaskIntoConstraints = false
        stageContainer.addSubview(leftSeekRipple)
        stageContainer.addSubview(rightSeekRipple)

        var lockCfg = UIButton.Configuration.plain()
        lockCfg.image = UIImage(
            systemName: "lock.open",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        )
        lockCfg.baseForegroundColor = .white
        screenLockButton.configuration = lockCfg
        screenLockButton.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        screenLockButton.layer.cornerRadius = 21
        screenLockButton.layer.borderWidth = 0.5
        screenLockButton.layer.borderColor = UIColor(white: 1.0, alpha: 0.22).cgColor
        screenLockButton.clipsToBounds = true
        screenLockButton.accessibilityLabel = "锁定屏幕"
        screenLockButton.isHidden = true
        screenLockButton.alpha = 0
        screenLockButton.translatesAutoresizingMaskIntoConstraints = false
        screenLockButton.addTarget(self, action: #selector(didTapScreenLock), for: .touchUpInside)
        stageContainer.addSubview(screenLockButton)

        screenLockButtonLeadingConstraint = screenLockButton.leadingAnchor.constraint(equalTo: stageContainer.leadingAnchor, constant: 16)

        NSLayoutConstraint.activate([
            meterHUD.centerXAnchor.constraint(equalTo: stageContainer.centerXAnchor),
            meterHUD.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 8),

            boostSpeedPill.centerXAnchor.constraint(equalTo: stageContainer.centerXAnchor),
            boostSpeedPill.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 8),

            sponsorButton.trailingAnchor.constraint(equalTo: stageContainer.safeAreaLayoutGuide.trailingAnchor, constant: -12),
            sponsorButton.bottomAnchor.constraint(equalTo: stageContainer.bottomAnchor, constant: -64),

            scrubPreviewPill.centerXAnchor.constraint(equalTo: stageContainer.centerXAnchor),
            scrubPreviewPill.centerYAnchor.constraint(equalTo: stageContainer.centerYAnchor, constant: -10),

            NSLayoutConstraint(item: leftSeekRipple, attribute: .centerX, relatedBy: .equal, toItem: stageContainer, attribute: .centerX, multiplier: 0.44, constant: 0),
            leftSeekRipple.centerYAnchor.constraint(equalTo: stageContainer.centerYAnchor),

            NSLayoutConstraint(item: rightSeekRipple, attribute: .centerX, relatedBy: .equal, toItem: stageContainer, attribute: .centerX, multiplier: 1.56, constant: 0),
            rightSeekRipple.centerYAnchor.constraint(equalTo: stageContainer.centerYAnchor),

            screenLockButtonLeadingConstraint,
            screenLockButton.centerYAnchor.constraint(equalTo: stageContainer.centerYAnchor),
            screenLockButton.widthAnchor.constraint(equalToConstant: 42),
            screenLockButton.heightAnchor.constraint(equalToConstant: 42),
        ])
    }

    private func setupHUDTopBar() {
        topBar.axis = .horizontal
        topBar.alignment = .center
        topBar.spacing = 4
        topBar.translatesAutoresizingMaskIntoConstraints = false
        hudOverlay.addSubview(topBar)

        configurePlainHUDIcon(backButton, systemName: "chevron.backward", size: 17)
        backButton.addTarget(self, action: #selector(didTapBack), for: .touchUpInside)

        stageTitleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        stageTitleLabel.textColor = .white
        stageTitleLabel.lineBreakMode = .byTruncatingTail
        stageTitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        configurePlainHUDIcon(liveGridButton, systemName: "square.grid.2x2", size: 16)
        liveGridButton.addTarget(self, action: #selector(didTapCycleLiveGrid), for: .touchUpInside)

        airPlayButton.tintColor = .white
        airPlayButton.activeTintColor = accentColor
        airPlayButton.prioritizesVideoDevices = true
        airPlayButton.accessibilityLabel = "隔空播放"
        airPlayButton.layer.shadowColor = UIColor.black.cgColor
        airPlayButton.layer.shadowOpacity = 0.55
        airPlayButton.layer.shadowRadius = 2.5
        airPlayButton.layer.shadowOffset = CGSize(width: 0, height: 1)
        airPlayButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            airPlayButton.widthAnchor.constraint(equalToConstant: 40),
            airPlayButton.heightAnchor.constraint(equalToConstant: 40),
        ])

        configurePlainHUDIcon(castButton, systemName: "tv", size: 16)
        castButton.accessibilityLabel = "投屏"
        castButton.addTarget(self, action: #selector(didTapCast), for: .touchUpInside)

        configurePlainHUDIcon(pipButton, systemName: "pip.enter", size: 16)
        pipButton.addTarget(self, action: #selector(didTapPiP), for: .touchUpInside)

        configurePlainHUDIcon(moreButton, systemName: "ellipsis", size: 16)
        moreButton.showsMenuAsPrimaryAction = true
        rebuildMoreMenu()

        topBar.addArrangedSubview(backButton)
        topBar.addArrangedSubview(stageTitleLabel)
        topBar.addArrangedSubview(stageEpisodePill)
        topBar.addArrangedSubview(UIView())
        topBar.addArrangedSubview(liveGridButton)
        topBar.addArrangedSubview(airPlayButton)
        topBar.addArrangedSubview(castButton)
        topBar.addArrangedSubview(pipButton)
        PlayerScreenTurn.configure(screenTurnButton, identifier: "longPlayer.screenTurn")
        screenTurnButton.addTarget(self, action: #selector(didTapScreenTurn), for: .touchUpInside)
        topBar.addArrangedSubview(screenTurnButton)
        topBar.addArrangedSubview(moreButton)

        topBarTopConstraint = topBar.topAnchor.constraint(equalTo: hudOverlay.topAnchor, constant: 2)
        topBarLeadingConstraint = topBar.leadingAnchor.constraint(equalTo: hudOverlay.leadingAnchor, constant: 6)
        topBarTrailingConstraint = topBar.trailingAnchor.constraint(equalTo: hudOverlay.trailingAnchor, constant: -6)

        NSLayoutConstraint.activate([
            topBarTopConstraint,
            topBarLeadingConstraint,
            topBarTrailingConstraint,
            topBar.heightAnchor.constraint(equalToConstant: 40),
        ])
    }

    private func setupHUDBottomBar() {
        bottomBar.axis = .vertical
        bottomBar.spacing = 0
        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        hudOverlay.addSubview(bottomBar)

        // Row 1: scrubber + clock (VOD only; hidden for live streams)
        scrubRow.axis = .horizontal
        scrubRow.alignment = .center
        scrubRow.spacing = 8

        applyScrubberStyle()
        scrubber.setContentHuggingPriority(.defaultLow, for: .horizontal)
        scrubber.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        scrubber.addTarget(self, action: #selector(scrubberBegin), for: .touchDown)
        scrubber.addTarget(self, action: #selector(scrubberChanged), for: .valueChanged)
        scrubber.addTarget(self, action: #selector(scrubberEnd), for: [.touchUpInside, .touchUpOutside, .touchCancel])

        liveScrubSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        liveScrubSpacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        liveScrubSpacer.isUserInteractionEnabled = false

        timeLabel.font = Theme.Font.tabularMeta(size: 11, weight: .semibold)
        timeLabel.textColor = .white
        timeLabel.layer.shadowColor = UIColor.black.cgColor
        timeLabel.layer.shadowOpacity = 0.65
        timeLabel.layer.shadowRadius = 2
        timeLabel.layer.shadowOffset = CGSize(width: 0, height: 1)
        timeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        timeLabel.setContentHuggingPriority(.required, for: .horizontal)

        scrubRow.addArrangedSubview(scrubber)
        scrubRow.addArrangedSubview(liveScrubSpacer)
        scrubRow.addArrangedSubview(timeLabel)

        // Row 2: Play/Pause + inline quick actions (always visible when HUD is shown)
        controlsRow.axis = .horizontal
        controlsRow.alignment = .center
        controlsRow.spacing = 4
        controlsRow.accessibilityIdentifier = "longPlayer.controlsRow"

        controlsSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        controlsSpacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        controlsSpacer.isUserInteractionEnabled = false

        configurePlainHUDIcon(playPauseButton, systemName: "pause.fill", size: 15, minSide: 34)
        playPauseButton.setContentHuggingPriority(.required, for: .horizontal)
        playPauseButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        playPauseButton.accessibilityIdentifier = "longPlayer.playPause"
        playPauseButton.accessibilityLabel = "暂停"
        playPauseButton.addTarget(self, action: #selector(didTapPlayPause), for: .touchUpInside)

        configurePlainHUDIcon(nextEpisodeButton, systemName: "forward.end.fill", size: 14, minSide: 34)
        nextEpisodeButton.setContentHuggingPriority(.required, for: .horizontal)
        nextEpisodeButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        nextEpisodeButton.accessibilityLabel = "下一集"
        nextEpisodeButton.addTarget(self, action: #selector(didTapNextEpisode), for: .touchUpInside)

        configureHUDTextButton(danmakuToggleButton, title: "弹")
        danmakuToggleButton.accessibilityIdentifier = "longPlayer.danmakuToggle"
        danmakuToggleButton.addTarget(self, action: #selector(didTapDanmakuToggle), for: .touchUpInside)

        configurePlainHUDIcon(danmakuSettingsButton, systemName: "slider.horizontal.3", size: 14, minSide: 30)
        danmakuSettingsButton.setContentHuggingPriority(.required, for: .horizontal)
        danmakuSettingsButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        danmakuSettingsButton.accessibilityIdentifier = "longPlayer.danmakuSettings"
        danmakuSettingsButton.accessibilityLabel = "弹幕设置"
        danmakuSettingsButton.addTarget(self, action: #selector(didTapDanmakuSettings), for: .touchUpInside)

        configureHUDTextButton(qualityButton, title: selectedQualityLabel)
        qualityButton.accessibilityIdentifier = "longPlayer.quality"
        qualityButton.accessibilityLabel = "清晰度"
        qualityButton.addTarget(self, action: #selector(didTapQualitySheet), for: .touchUpInside)

        configureHUDTextButton(routeButton, title: "线路")
        routeButton.accessibilityIdentifier = "longPlayer.route"
        routeButton.accessibilityLabel = "切换线路"
        routeButton.addTarget(self, action: #selector(didTapRoutePicker), for: .touchUpInside)

        configureHUDTextButton(speedButton, title: PlaybackMath.rateLabel(playbackSpeed))
        speedButton.accessibilityIdentifier = "longPlayer.speed"
        speedButton.accessibilityLabel = "播放倍速"
        speedButton.addTarget(self, action: #selector(didTapSpeedPicker), for: .touchUpInside)

        configureHUDTextButton(episodesSheetButton, title: "选集")
        episodesSheetButton.accessibilityIdentifier = "longPlayer.episodes"
        episodesSheetButton.accessibilityLabel = "选集"
        episodesSheetButton.addTarget(self, action: #selector(didTapEpisodesSheet), for: .touchUpInside)

        configurePlainHUDIcon(fullscreenButton, systemName: "viewfinder", size: 15, minSide: 34)
        fullscreenButton.setContentHuggingPriority(.required, for: .horizontal)
        fullscreenButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        fullscreenButton.accessibilityIdentifier = "longPlayer.fullscreen"
        fullscreenButton.accessibilityLabel = "全屏"
        fullscreenButton.addTarget(self, action: #selector(didTapFullscreen), for: .touchUpInside)

        controlsRow.addArrangedSubview(playPauseButton)
        controlsRow.addArrangedSubview(nextEpisodeButton)
        controlsRow.addArrangedSubview(controlsSpacer)
        controlsRow.addArrangedSubview(danmakuToggleButton)
        controlsRow.addArrangedSubview(danmakuSettingsButton)
        controlsRow.addArrangedSubview(qualityButton)
        controlsRow.addArrangedSubview(routeButton)
        controlsRow.addArrangedSubview(speedButton)
        controlsRow.addArrangedSubview(episodesSheetButton)
        controlsRow.addArrangedSubview(fullscreenButton)

        bottomBar.addArrangedSubview(scrubRow)
        bottomBar.addArrangedSubview(controlsRow)

        bottomBarLeadingConstraint = bottomBar.leadingAnchor.constraint(equalTo: hudOverlay.leadingAnchor, constant: 6)
        bottomBarTrailingConstraint = bottomBar.trailingAnchor.constraint(equalTo: hudOverlay.trailingAnchor, constant: -6)
        bottomBarBottomConstraint = bottomBar.bottomAnchor.constraint(equalTo: hudOverlay.bottomAnchor, constant: -2)

        NSLayoutConstraint.activate([
            bottomBarLeadingConstraint,
            bottomBarTrailingConstraint,
            bottomBarBottomConstraint,
        ])
    }

    private func updateBottomQuickActionsLayout(wide: Bool) {
        isWideControlsBar = wide
        scrubRow.spacing = wide ? 10 : 8
        controlsRow.spacing = wide ? 6 : 2

        let textInsets = NSDirectionalEdgeInsets(top: 6, leading: wide ? 6 : 4, bottom: 6, trailing: wide ? 6 : 4)
        for button in [danmakuToggleButton, qualityButton, routeButton, speedButton, episodesSheetButton] {
            var cfg = button.configuration
            cfg?.contentInsets = textInsets
            button.configuration = cfg
        }

        let singleStage = !useGrid
        danmakuToggleButton.isHidden = !singleStage
        danmakuSettingsButton.isHidden = !singleStage
        qualityButton.isHidden = !singleStage
        routeButton.isHidden = !singleStage || playableRoutes.count <= 1
        speedButton.isHidden = !singleStage || isLiveMode
        nextEpisodeButton.isHidden = !singleStage || isLiveMode || (currentEpisodes.count <= 1 && seasonRoute == nil) || !wide
        episodesSheetButton.isHidden = !singleStage || isLiveMode || currentEpisodes.count <= 1 || !wide
        fullscreenButton.isHidden = false
    }

    private func applyScrubberStyle() {
        let accent = card.source == .bili ? UIColor(hex: 0xFB7299) : accentColor
        scrubber.minimumTrackTintColor = accent
        scrubber.maximumTrackTintColor = UIColor(white: 1.0, alpha: 0.42)
    }

    private func configurePlainHUDIcon(_ button: UIButton, systemName: String, size: CGFloat, minSide: CGFloat = 40) {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(
            systemName: systemName,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: size, weight: .semibold)
        )
        config.baseForegroundColor = .white
        config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8)
        button.configuration = config
        button.layer.shadowColor = UIColor.black.cgColor
        button.layer.shadowOpacity = 0.55
        button.layer.shadowRadius = 2.5
        button.layer.shadowOffset = CGSize(width: 0, height: 1)
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: minSide),
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: minSide),
        ])
    }

    private func configureHUDTextButton(_ button: UIButton, title: String) {
        var config = UIButton.Configuration.plain()
        config.baseForegroundColor = .white
        config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 5, bottom: 6, trailing: 5)
        config.attributedTitle = AttributedString(
            title,
            attributes: AttributeContainer([.font: Theme.Font.tabularMeta(size: 12, weight: .semibold)])
        )
        button.configuration = config
        button.layer.shadowColor = UIColor.black.cgColor
        button.layer.shadowOpacity = 0.6
        button.layer.shadowRadius = 2
        button.layer.shadowOffset = CGSize(width: 0, height: 1)
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 34).isActive = true
    }

    // MARK: - Portrait Detail Panel

    private var commentCountDisplay: String {
        if let count = actions?.commentCount, count > 0 { return MediaFormat.compactCount(count) }
        if commentsTotalCount > 0 { return MediaFormat.compactCount(commentsTotalCount) }
        if let count = detail.card.extra["commentCount"]?.intValue, count > 0 { return MediaFormat.compactCount(count) }
        if !card.commentCountText.isEmpty { return card.commentCountText }
        return comments.isEmpty ? "" : "\(comments.count)"
    }

    /// With a core, only what the site offers for this video, once its session says so; demo data offers all.
    private func offers(_ action: PlayAction) -> Bool {
        guard store.coreClient != nil else { return true }
        guard let actions else { return false }
        return action.isOffered(by: actions, source: card.source)
    }

    private var isFollowingAuthor: Bool { actions?.canFollow == true ? actions!.followed : isFollowed }
    private var isLikedNow: Bool { actions?.liked ?? isLiked }
    private var isCollectedNow: Bool { actions?.canCollect == true ? actions!.collected : store.isCollected(card) }

    private func setupPortraitDetailPanel() {
        portraitDetailContainer.backgroundColor = PlayerPalette.panelBg
        portraitDetailContainer.accessibilityIdentifier = "longPlayer.detailPanel"
        portraitDetailContainer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(portraitDetailContainer)

        splitDividerView.backgroundColor = Theme.hairline
        splitDividerView.isHidden = true
        splitDividerView.translatesAutoresizingMaskIntoConstraints = false
        portraitDetailContainer.addSubview(splitDividerView)

        tabBarContainer.backgroundColor = PlayerPalette.panelBg
        tabBarContainer.accessibilityIdentifier = "longPlayer.tabBarContainer"
        tabBarContainer.translatesAutoresizingMaskIntoConstraints = false
        portraitDetailContainer.addSubview(tabBarContainer)

        portraitGrabberView.backgroundColor = Theme.textTertiary.withAlphaComponent(0.35)
        portraitGrabberView.layer.cornerRadius = 2
        portraitGrabberView.isUserInteractionEnabled = false
        portraitGrabberView.isHidden = true
        portraitGrabberView.accessibilityIdentifier = "longPlayer.portraitGrabber"
        portraitGrabberView.translatesAutoresizingMaskIntoConstraints = false
        tabBarContainer.addSubview(portraitGrabberView)

        let headerPan = UIPanGestureRecognizer(target: self, action: #selector(handleTabBarPan(_:)))
        headerPan.maximumNumberOfTouches = 1
        headerPan.isEnabled = false
        headerPan.delegate = self
        tabBarContainer.addGestureRecognizer(headerPan)
        tabBarPanGesture = headerPan

        tabButtonsStack.axis = .horizontal
        tabButtonsStack.alignment = .center
        tabButtonsStack.distribution = .fill
        tabButtonsStack.spacing = isLiveMode ? 16 : 24
        tabButtonsStack.translatesAutoresizingMaskIntoConstraints = false
        tabBarContainer.addSubview(tabButtonsStack)

        for idx in 0..<(isLiveMode ? 3 : 2) {
            let btn = UIButton(type: .custom)
            btn.tag = idx
            btn.contentEdgeInsets = UIEdgeInsets(top: 10, left: 2, bottom: 10, right: 2)
            btn.addTarget(self, action: #selector(didTapPortraitTab(_:)), for: .touchUpInside)
            tabButtons.append(btn)
            tabButtonsStack.addArrangedSubview(btn)
        }

        // Right-side Bilibili-style Danmaku toggle capsule
        danmakuPillControl.backgroundColor = PlayerPalette.wellBg
        danmakuPillControl.applyContinuousCorners(14)
        danmakuPillControl.layer.borderWidth = 0.5
        danmakuPillControl.layer.borderColor = Theme.hairline.resolvedColor(with: traitCollection).cgColor
        danmakuPillControl.translatesAutoresizingMaskIntoConstraints = false
        danmakuPillControl.addTarget(self, action: #selector(didTapDanmakuToggle), for: .touchUpInside)
        tabBarContainer.addSubview(danmakuPillControl)

        danmakuPillLabel.font = .systemFont(ofSize: 12, weight: .regular)
        danmakuPillLabel.textColor = Theme.textSecondary
        danmakuPillLabel.isUserInteractionEnabled = false

        let pillDivider = UIView()
        pillDivider.backgroundColor = Theme.hairline
        pillDivider.isUserInteractionEnabled = false
        pillDivider.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            pillDivider.widthAnchor.constraint(equalToConstant: 0.5),
            pillDivider.heightAnchor.constraint(equalToConstant: 13),
        ])

        danmakuPillIcon.contentMode = .scaleAspectFit
        danmakuPillIcon.isUserInteractionEnabled = false
        danmakuPillIcon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            danmakuPillIcon.widthAnchor.constraint(equalToConstant: 18),
            danmakuPillIcon.heightAnchor.constraint(equalToConstant: 18),
        ])

        let pillStack = UIStackView(arrangedSubviews: [danmakuPillLabel, pillDivider, danmakuPillIcon])
        pillStack.axis = .horizontal
        pillStack.alignment = .center
        pillStack.spacing = 8
        pillStack.isUserInteractionEnabled = false
        pillStack.translatesAutoresizingMaskIntoConstraints = false
        danmakuPillControl.addSubview(pillStack)

        let hairline = UIView()
        hairline.backgroundColor = Theme.hairline
        hairline.translatesAutoresizingMaskIntoConstraints = false
        tabBarContainer.addSubview(hairline)

        tabUnderline.backgroundColor = accentColor
        tabUnderline.applyContinuousCorners(1.25)
        tabUnderline.translatesAutoresizingMaskIntoConstraints = false
        tabBarContainer.addSubview(tabUnderline)

        tabUnderlineCenterX = tabUnderline.centerXAnchor.constraint(equalTo: tabBarContainer.leadingAnchor, constant: 32)
        tabUnderlineWidth = tabUnderline.widthAnchor.constraint(equalToConstant: 24)

        tabsPagingScrollView.isPagingEnabled = true
        tabsPagingScrollView.showsHorizontalScrollIndicator = false
        tabsPagingScrollView.showsVerticalScrollIndicator = false
        tabsPagingScrollView.alwaysBounceHorizontal = false
        tabsPagingScrollView.alwaysBounceVertical = false
        tabsPagingScrollView.bounces = false
        tabsPagingScrollView.isDirectionalLockEnabled = true
        tabsPagingScrollView.contentInsetAdjustmentBehavior = .never
        tabsPagingScrollView.keyboardDismissMode = .interactive
        tabsPagingScrollView.delegate = self
        tabsPagingScrollView.translatesAutoresizingMaskIntoConstraints = false
        portraitDetailContainer.addSubview(tabsPagingScrollView)

        introScrollView.showsVerticalScrollIndicator = false
        introScrollView.showsHorizontalScrollIndicator = false
        introScrollView.alwaysBounceVertical = true
        introScrollView.keyboardDismissMode = .interactive
        introScrollView.delegate = self
        introScrollView.accessibilityIdentifier = "longPlayer.introScrollView"
        introScrollView.contentInset = UIEdgeInsets(top: 12, left: 0, bottom: 36, right: 0)
        introScrollView.translatesAutoresizingMaskIntoConstraints = false
        tabsPagingScrollView.addSubview(introScrollView)

        introContentStack.axis = .vertical
        introContentStack.spacing = 12
        introContentStack.translatesAutoresizingMaskIntoConstraints = false
        introScrollView.addSubview(introContentStack)

        commentsScrollView.showsVerticalScrollIndicator = false
        commentsScrollView.showsHorizontalScrollIndicator = false
        commentsScrollView.alwaysBounceVertical = true
        commentsScrollView.keyboardDismissMode = .interactive
        commentsScrollView.delegate = self
        commentsScrollView.accessibilityIdentifier = "longPlayer.commentsScrollView"
        commentsScrollView.contentInset = UIEdgeInsets(top: 8, left: 0, bottom: 84, right: 0)
        commentsScrollView.translatesAutoresizingMaskIntoConstraints = false
        tabsPagingScrollView.addSubview(commentsScrollView)

        commentsContentStack.axis = .vertical
        commentsContentStack.spacing = 12
        commentsContentStack.translatesAutoresizingMaskIntoConstraints = false
        commentsScrollView.addSubview(commentsContentStack)

        setupInlineCommentFooter()

        let lastPage: UIView
        if isLiveMode {
            let page = makeLiveRoomPicker { [weak self] room in
                guard let self else { return }
                self.pickLiveRoom(room, for: self.activeLiveTileIndex)
            }
            addChild(page)
            page.view.backgroundColor = PlayerPalette.panelBg
            page.view.translatesAutoresizingMaskIntoConstraints = false
            tabsPagingScrollView.addSubview(page.view)
            page.didMove(toParent: self)
            NSLayoutConstraint.activate([
                page.view.topAnchor.constraint(equalTo: tabsPagingScrollView.contentLayoutGuide.topAnchor),
                page.view.leadingAnchor.constraint(equalTo: commentsScrollView.trailingAnchor),
                page.view.widthAnchor.constraint(equalTo: tabsPagingScrollView.frameLayoutGuide.widthAnchor),
                page.view.heightAnchor.constraint(equalTo: tabsPagingScrollView.frameLayoutGuide.heightAnchor),
            ])
            liveRoomsPage = page
            lastPage = page.view
        } else {
            lastPage = commentsScrollView
        }
        tabButtonsBeforePill = tabButtonsStack.trailingAnchor.constraint(lessThanOrEqualTo: danmakuPillControl.leadingAnchor, constant: -10)

        stageSplitTrailing = stageContainer.trailingAnchor.constraint(equalTo: portraitDetailContainer.leadingAnchor)
        detailPortraitTop = portraitDetailContainer.topAnchor.constraint(equalTo: stageContainer.bottomAnchor)
        detailPortraitLeading = portraitDetailContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor)
        detailSplitTop = portraitDetailContainer.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor)
        detailSplitWidth = portraitDetailContainer.widthAnchor.constraint(equalToConstant: 360)

        NSLayoutConstraint.activate([
            portraitDetailContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            portraitDetailContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            splitDividerView.topAnchor.constraint(equalTo: portraitDetailContainer.topAnchor),
            splitDividerView.leadingAnchor.constraint(equalTo: portraitDetailContainer.leadingAnchor),
            splitDividerView.bottomAnchor.constraint(equalTo: portraitDetailContainer.bottomAnchor),
            splitDividerView.widthAnchor.constraint(equalToConstant: 0.5),

            tabBarContainer.topAnchor.constraint(equalTo: portraitDetailContainer.topAnchor),
            tabBarContainer.leadingAnchor.constraint(equalTo: portraitDetailContainer.leadingAnchor),
            tabBarContainer.trailingAnchor.constraint(equalTo: portraitDetailContainer.trailingAnchor),
            tabBarContainer.heightAnchor.constraint(equalToConstant: 44),

            portraitGrabberView.topAnchor.constraint(equalTo: tabBarContainer.topAnchor, constant: 4),
            portraitGrabberView.centerXAnchor.constraint(equalTo: tabBarContainer.centerXAnchor),
            portraitGrabberView.widthAnchor.constraint(equalToConstant: 34),
            portraitGrabberView.heightAnchor.constraint(equalToConstant: 4),

            tabButtonsStack.leadingAnchor.constraint(equalTo: tabBarContainer.leadingAnchor, constant: Theme.Space.lg),
            tabButtonsStack.centerYAnchor.constraint(equalTo: tabBarContainer.centerYAnchor),
            tabButtonsBeforePill,

            danmakuPillControl.trailingAnchor.constraint(equalTo: tabBarContainer.trailingAnchor, constant: -Theme.Space.lg),
            danmakuPillControl.centerYAnchor.constraint(equalTo: tabBarContainer.centerYAnchor),
            danmakuPillControl.heightAnchor.constraint(equalToConstant: 28),

            pillStack.topAnchor.constraint(equalTo: danmakuPillControl.topAnchor),
            pillStack.bottomAnchor.constraint(equalTo: danmakuPillControl.bottomAnchor),
            pillStack.leadingAnchor.constraint(equalTo: danmakuPillControl.leadingAnchor, constant: 12),
            pillStack.trailingAnchor.constraint(equalTo: danmakuPillControl.trailingAnchor, constant: -10),

            hairline.leadingAnchor.constraint(equalTo: tabBarContainer.leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: tabBarContainer.trailingAnchor),
            hairline.bottomAnchor.constraint(equalTo: tabBarContainer.bottomAnchor),
            hairline.heightAnchor.constraint(equalToConstant: 0.5),

            tabUnderlineCenterX,
            tabUnderlineWidth,
            tabUnderline.bottomAnchor.constraint(equalTo: tabBarContainer.bottomAnchor),
            tabUnderline.heightAnchor.constraint(equalToConstant: 2.5),

            tabsPagingScrollView.topAnchor.constraint(equalTo: tabBarContainer.bottomAnchor),
            tabsPagingScrollView.leadingAnchor.constraint(equalTo: portraitDetailContainer.leadingAnchor),
            tabsPagingScrollView.trailingAnchor.constraint(equalTo: portraitDetailContainer.trailingAnchor),
            tabsPagingScrollView.bottomAnchor.constraint(equalTo: portraitDetailContainer.bottomAnchor),

            introScrollView.topAnchor.constraint(equalTo: tabsPagingScrollView.contentLayoutGuide.topAnchor),
            introScrollView.bottomAnchor.constraint(equalTo: tabsPagingScrollView.contentLayoutGuide.bottomAnchor),
            introScrollView.leadingAnchor.constraint(equalTo: tabsPagingScrollView.contentLayoutGuide.leadingAnchor),
            introScrollView.widthAnchor.constraint(equalTo: tabsPagingScrollView.frameLayoutGuide.widthAnchor),
            introScrollView.heightAnchor.constraint(equalTo: tabsPagingScrollView.frameLayoutGuide.heightAnchor),

            introContentStack.topAnchor.constraint(equalTo: introScrollView.contentLayoutGuide.topAnchor),
            introContentStack.leadingAnchor.constraint(equalTo: introScrollView.frameLayoutGuide.leadingAnchor, constant: Theme.Space.lg),
            introContentStack.trailingAnchor.constraint(equalTo: introScrollView.frameLayoutGuide.trailingAnchor, constant: -Theme.Space.lg),
            introContentStack.bottomAnchor.constraint(equalTo: introScrollView.contentLayoutGuide.bottomAnchor),

            commentsScrollView.topAnchor.constraint(equalTo: tabsPagingScrollView.contentLayoutGuide.topAnchor),
            commentsScrollView.bottomAnchor.constraint(equalTo: tabsPagingScrollView.contentLayoutGuide.bottomAnchor),
            commentsScrollView.leadingAnchor.constraint(equalTo: introScrollView.trailingAnchor),
            lastPage.trailingAnchor.constraint(equalTo: tabsPagingScrollView.contentLayoutGuide.trailingAnchor),
            commentsScrollView.widthAnchor.constraint(equalTo: tabsPagingScrollView.frameLayoutGuide.widthAnchor),
            commentsScrollView.heightAnchor.constraint(equalTo: tabsPagingScrollView.frameLayoutGuide.heightAnchor),

            commentsContentStack.topAnchor.constraint(equalTo: commentsScrollView.contentLayoutGuide.topAnchor),
            commentsContentStack.leadingAnchor.constraint(equalTo: commentsScrollView.frameLayoutGuide.leadingAnchor, constant: Theme.Space.lg),
            commentsContentStack.trailingAnchor.constraint(equalTo: commentsScrollView.frameLayoutGuide.trailingAnchor, constant: -Theme.Space.lg),
            commentsContentStack.bottomAnchor.constraint(equalTo: commentsScrollView.contentLayoutGuide.bottomAnchor),
        ])
    }

    private func setupSlideBackGesture() {
        guard slideBackPanGesture == nil, let slideBack = slideBackTransition else { return }
        let pan = slideBack.attachPan(
            to: self,
            edgeWidth: 32,
            allowFullWidth: { [weak self] gesture in
                guard let self, !self.isFullscreen, !self.isScreenLocked else { return false }
                guard self.activeTabIndex == 0 else { return false }
                let startInView = self.panStartLocation(of: gesture, in: self.view)
                let startInPortrait = self.view.convert(startInView, to: self.portraitDetailContainer)
                guard self.portraitDetailContainer.bounds.contains(startInPortrait) else { return false }
                return !self.isTouchInHorizontallyScrollableSubview(at: startInView)
            },
            shouldBegin: { [weak self] gesture in
                guard let self, !self.isFullscreen, !self.isScreenLocked else { return false }
                let startInView = self.panStartLocation(of: gesture, in: self.view)
                // Past 简介, swiping left-to-right in the paging area returns to the tab before first.
                let startInPager = self.view.convert(startInView, to: self.tabsPagingScrollView)
                if self.activeTabIndex > 0 && self.tabsPagingScrollView.bounds.contains(startInPager) {
                    return false
                }
                // Never steal horizontal scrub gestures from the visible video scrubber thumb near x = 0.
                let startInScrubber = self.view.convert(startInView, to: self.scrubber)
                if !self.scrubber.isHidden, self.hudOverlay.alpha > 0.5,
                   self.scrubber.bounds.insetBy(dx: -8, dy: -12).contains(startInScrubber) {
                    return false
                }
                // On the video stage in portrait, only left-edge <= 32pt dismisses so center scrub still works.
                let startInStage = self.view.convert(startInView, to: self.stageContainer)
                if self.stageContainer.bounds.contains(startInStage) {
                    return startInView.x <= 32
                }
                return true
            },
            onWillDismiss: { [weak self] in
                self?.prepareForInteractiveDismiss()
            }
        )
        slideBackPanGesture = pan
        stagePan.require(toFail: pan)
        tabsPagingScrollView.panGestureRecognizer.require(toFail: pan)
    }

    private func panStartLocation(of gesture: UIPanGestureRecognizer, in targetView: UIView) -> CGPoint {
        let loc = gesture.location(in: targetView)
        let trans = gesture.translation(in: targetView)
        return CGPoint(x: loc.x - trans.x, y: loc.y - trans.y)
    }

    private func prepareForInteractiveDismiss() {
        if commentInputField.isFirstResponder {
            commentInputField.resignFirstResponder()
        }
        if isBoostSpeedActive {
            isBoostSpeedActive = false
            engine.setTemporaryBoostRate(nil)
            boostSpeedPill.setVisible(false, animated: false)
        }
    }

    private func isTouchInHorizontallyScrollableSubview(at pointInView: CGPoint) -> Bool {
        var current = view.hitTest(pointInView, with: nil)
        while let node = current, node !== portraitDetailContainer, node !== view {
            if let scroll = node as? UIScrollView,
               scroll !== tabsPagingScrollView,
               scroll !== introScrollView,
               scroll !== commentsScrollView,
               scroll.isScrollEnabled,
               scroll.contentSize.width > scroll.bounds.width + 2 {
                return true
            }
            current = node.superview
        }
        return false
    }

    private func attachSlideBackRequirement(to horizontalScroll: UIScrollView) {
        if let pan = slideBackPanGesture {
            horizontalScroll.panGestureRecognizer.require(toFail: pan)
        }
    }

    private func setupInlineCommentFooter() {
        commentFooterBackdrop.backgroundColor = PlayerPalette.panelBg
        commentFooterBackdrop.translatesAutoresizingMaskIntoConstraints = false
        portraitDetailContainer.addSubview(commentFooterBackdrop)

        commentFooterContainer.translatesAutoresizingMaskIntoConstraints = false
        portraitDetailContainer.addSubview(commentFooterContainer)

        let topLine = UIView()
        topLine.backgroundColor = Theme.hairline
        topLine.translatesAutoresizingMaskIntoConstraints = false
        commentFooterContainer.addSubview(topLine)

        commentReplyLabel.font = Theme.Font.meta()
        commentReplyLabel.textColor = Theme.textSecondary
        commentReplyLabel.lineBreakMode = .byTruncatingTail
        commentReplyLabel.translatesAutoresizingMaskIntoConstraints = false

        let clearReply = UIButton(type: .system)
        clearReply.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        clearReply.tintColor = Theme.textTertiary
        clearReply.accessibilityLabel = "取消回复"
        clearReply.translatesAutoresizingMaskIntoConstraints = false
        clearReply.addAction(UIAction { [weak self] _ in self?.setInlineReplyTarget(nil) }, for: .touchUpInside)
        commentReplyBar.addSubview(commentReplyLabel)
        commentReplyBar.addSubview(clearReply)

        commentInputField.placeholder = "发一条友善的评论"
        commentInputField.font = .systemFont(ofSize: 14, weight: .regular)
        commentInputField.textColor = Theme.textPrimary
        commentInputField.backgroundColor = PlayerPalette.inputBg
        commentInputField.applyContinuousCorners(18)
        commentInputField.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 1))
        commentInputField.leftViewMode = .always
        commentInputField.clearButtonMode = .whileEditing
        commentInputField.returnKeyType = .send
        commentInputField.enablesReturnKeyAutomatically = true
        commentInputField.delegate = self
        commentInputField.translatesAutoresizingMaskIntoConstraints = false
        commentInputField.addAction(UIAction { [weak self] _ in self?.refreshInlineSendButton() }, for: .editingChanged)

        commentSendButton.translatesAutoresizingMaskIntoConstraints = false
        commentSendButton.setContentHuggingPriority(.required, for: .horizontal)
        commentSendButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        commentSendButton.addAction(UIAction { [weak self] _ in self?.postInlineComment() }, for: .touchUpInside)
        commentInputRow.axis = .horizontal
        commentInputRow.alignment = .center
        commentInputRow.spacing = 10
        var emoteConfig = UIButton.Configuration.plain()
        emoteConfig.image = UIImage(systemName: "face.smiling", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .regular))
        emoteConfig.baseForegroundColor = Theme.textSecondary
        emoteConfig.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4)
        commentEmoteButton.configuration = emoteConfig
        commentEmoteButton.accessibilityLabel = "表情"
        commentEmoteButton.isHidden = true
        commentEmoteButton.addAction(UIAction { [weak self] _ in self?.toggleCommentEmotes() }, for: .touchUpInside)

        commentInputRow.addArrangedSubview(commentInputField)
        commentInputRow.addArrangedSubview(commentEmoteButton)
        commentInputRow.addArrangedSubview(commentSendButton)

        commentReadOnlyLabel.text = "当前内容评论为只读浏览"
        commentReadOnlyLabel.font = Theme.Font.meta()
        commentReadOnlyLabel.textColor = Theme.textTertiary
        commentReadOnlyLabel.textAlignment = .center

        let stack = UIStackView(arrangedSubviews: [commentReplyBar, commentInputRow, commentReadOnlyLabel])
        stack.axis = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        commentFooterContainer.addSubview(stack)

        NSLayoutConstraint.activate([
            commentFooterBackdrop.topAnchor.constraint(equalTo: commentFooterContainer.topAnchor),
            commentFooterBackdrop.leadingAnchor.constraint(equalTo: portraitDetailContainer.leadingAnchor),
            commentFooterBackdrop.trailingAnchor.constraint(equalTo: portraitDetailContainer.trailingAnchor),
            commentFooterBackdrop.bottomAnchor.constraint(equalTo: portraitDetailContainer.bottomAnchor),

            commentFooterContainer.leadingAnchor.constraint(equalTo: portraitDetailContainer.leadingAnchor),
            commentFooterContainer.trailingAnchor.constraint(equalTo: portraitDetailContainer.trailingAnchor),
            commentFooterContainer.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),

            topLine.topAnchor.constraint(equalTo: commentFooterContainer.topAnchor),
            topLine.leadingAnchor.constraint(equalTo: commentFooterContainer.leadingAnchor),
            topLine.trailingAnchor.constraint(equalTo: commentFooterContainer.trailingAnchor),
            topLine.heightAnchor.constraint(equalToConstant: 0.5),

            stack.topAnchor.constraint(equalTo: commentFooterContainer.topAnchor, constant: 8),
            stack.leadingAnchor.constraint(equalTo: commentFooterContainer.leadingAnchor, constant: Theme.Space.lg),
            stack.trailingAnchor.constraint(equalTo: commentFooterContainer.trailingAnchor, constant: -Theme.Space.lg),
            stack.bottomAnchor.constraint(equalTo: commentFooterContainer.bottomAnchor, constant: -8),

            commentReplyLabel.leadingAnchor.constraint(equalTo: commentReplyBar.leadingAnchor, constant: 4),
            commentReplyLabel.centerYAnchor.constraint(equalTo: commentReplyBar.centerYAnchor),
            clearReply.leadingAnchor.constraint(greaterThanOrEqualTo: commentReplyLabel.trailingAnchor, constant: 8),
            clearReply.trailingAnchor.constraint(equalTo: commentReplyBar.trailingAnchor),
            clearReply.topAnchor.constraint(equalTo: commentReplyBar.topAnchor),
            clearReply.bottomAnchor.constraint(equalTo: commentReplyBar.bottomAnchor),
            clearReply.widthAnchor.constraint(equalToConstant: 28),
            clearReply.heightAnchor.constraint(equalToConstant: 24),

            commentInputField.heightAnchor.constraint(equalToConstant: 36),
        ])
        refreshInlineCommentFooter()
    }

    private func refreshDynamicChrome() {
        danmakuPillControl.layer.borderColor = Theme.hairline.resolvedColor(with: traitCollection).cgColor
        applyScrubberStyle()
        refreshDanmakuAndSubtitleVisuals()
        refreshPortraitTabAppearance()
        rebuildPortraitTabContent()
    }

    private var isCommentFooterSupported: Bool {
        !isLiveMode && !commentsUnsupported && !isFullscreen
    }

    private func refreshInlineCommentFooter() {
        let supported = isCommentFooterSupported
        let visible = activeTabIndex == 1 && supported
        commentFooterBackdrop.isHidden = !visible
        commentFooterContainer.isHidden = !visible
        commentFooterBackdrop.alpha = visible ? 1 : 0
        commentFooterContainer.alpha = visible ? 1 : 0
        commentFooterContainer.isUserInteractionEnabled = visible
        let canPost = showsInlineCommentCompose
        commentInputRow.isHidden = !canPost
        commentReadOnlyLabel.isHidden = canPost
        commentReplyBar.isHidden = !canPost || commentReplyTarget == nil
        if let target = commentReplyTarget {
            let targetAuthor = target.replyTo?.author ?? target.root.author
            commentReplyLabel.text = "回复 @\(targetAuthor)"
            commentInputField.placeholder = "回复 @\(targetAuthor)…"
        } else {
            commentInputField.placeholder = "发一条友善的评论"
        }
        let footerReserve: CGFloat = supported ? (commentReplyBar.isHidden ? 72 : 104) : 36
        commentsScrollView.contentInset = UIEdgeInsets(top: 8, left: 0, bottom: footerReserve, right: 0)
        commentsScrollView.verticalScrollIndicatorInsets.bottom = supported ? (footerReserve - 12) : 0
        if !visible, commentInputField.isFirstResponder {
            commentInputField.resignFirstResponder()
        }
        refreshInlineSendButton()
    }

    private func updateCommentFooterForTabSwipe(progress: CGFloat) {
        guard isCommentFooterSupported else {
            commentFooterBackdrop.isHidden = true
            commentFooterContainer.isHidden = true
            return
        }
        let clamped = max(0, min(1, progress))
        let show = clamped > 0.01
        commentFooterBackdrop.isHidden = !show
        commentFooterContainer.isHidden = !show
        commentFooterBackdrop.alpha = clamped
        commentFooterContainer.alpha = clamped
        commentFooterContainer.isUserInteractionEnabled = clamped >= 0.99
    }

    private var inlineCommentDraft: String {
        (commentInputField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func refreshInlineSendButton() {
        let hasText = !inlineCommentDraft.isEmpty
        commentSendButton.isHidden = !hasText && !isPostingComment && !commentInputField.isFirstResponder
        var cfg = UIButton.Configuration.filled()
        cfg.cornerStyle = .capsule
        cfg.baseBackgroundColor = accentColor
        cfg.baseForegroundColor = Theme.accentOnFillInk(for: card.source)
        cfg.title = "发送"
        cfg.showsActivityIndicator = isPostingComment
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 14, bottom: 7, trailing: 14)
        commentSendButton.configuration = cfg
        commentSendButton.isEnabled = !isPostingComment && hasText
        commentInputField.isEnabled = !isPostingComment
    }

    private func toggleCommentEmotes() {
        commentInputField.toggleEmoteKeyboard(EmoteKeyboardView(
            packages: commentEmotes,
            onInsert: { [weak self] text in self?.commentInputField.insertEmote(text) },
            onDelete: { [weak self] in self?.commentInputField.deleteEmoteBackward() }
        ))
        refreshCommentEmoteButton()
    }

    private func refreshCommentEmoteButton() {
        commentEmoteButton.isHidden = commentEmotes.isEmpty
        commentEmoteButton.configuration?.image = UIImage(
            systemName: commentInputField.inputView == nil ? "face.smiling" : "keyboard",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .regular)
        )
    }

    /// The site's emote panel, fetched when the comments open; the button stays hidden without one.
    private func loadCommentEmotes() {
        let target = card
        Task { [weak self] in
            guard let self else { return }
            let packages = await EmotePanelCache.packages(for: target, store: self.store)
            guard self.card == target else { return }
            self.commentEmotes = packages
            self.refreshCommentEmoteButton()
        }
    }

    private func setInlineReplyTarget(_ target: InlineReplyTarget?) {
        commentReplyTarget = target
        refreshInlineCommentFooter()
        if target != nil {
            commentInputField.becomeFirstResponder()
        }
    }

    private func postInlineComment() {
        let text = inlineCommentDraft
        guard let repository = store.coreRepository, !text.isEmpty, !isPostingComment else { return }
        let target = commentReplyTarget
        isPostingComment = true
        refreshInlineSendButton()
        let targetCard = card
        Task { [weak self] in
            do {
                var posted = try await repository.postComment(
                    on: targetCard,
                    episodeId: nil,
                    text: text,
                    replyId: target?.root.id,
                    replyToReplyId: target?.replyTo?.id
                )
                guard let self, self.card == targetCard else { return }
                self.commentInputField.text = ""
                self.commentInputField.inputView = nil
                self.commentReplyTarget = nil
                self.commentInputField.resignFirstResponder()
                if let target, let index = self.comments.firstIndex(where: { $0.id == target.root.id }) {
                    if posted.replyTo.isEmpty, let replyTo = target.replyTo {
                        posted.replyTo = replyTo.author
                    }
                    var reply = posted.asReply
                    if reply.id.isEmpty {
                        reply = CommentReplyItem(
                            id: "\(target.root.id)-mine-\(self.comments[index].replies.count)",
                            author: posted.author,
                            text: posted.text,
                            timeText: posted.timeText,
                            avatarURL: posted.avatarURL,
                            avatarMood: posted.avatarMood,
                            replyTo: posted.replyTo,
                            replyToReplyId: posted.replyToReplyId,
                            location: posted.location,
                            likeCount: posted.likeCount,
                            liked: posted.liked,
                            imageURLs: posted.imageURLs,
                            segments: posted.segments
                        )
                    }
                    self.comments[index].replies.insert(reply, at: 0)
                    self.comments[index].replyCount += 1
                    self.expandedReplyParents.insert(target.root.id)
                    ToastPresenter.show("回复已发布", in: self)
                } else {
                    self.comments.insert(posted, at: 0)
                    self.commentsTotalCount += 1
                    ToastPresenter.show("评论已发布", in: self)
                }
                self.refreshPortraitTabTitles()
                self.rebuildCommentsTab(preservingScroll: target != nil)
            } catch {
                guard let self else { return }
                ToastPresenter.show(PlaybackEngine.interactionFailure(error, source: targetCard.source), in: self)
            }
            guard let self else { return }
            self.isPostingComment = false
            self.refreshInlineCommentFooter()
        }
    }

    private var selectedQualityLabel: String {
        session?.qualities.first(where: \.active)?.label ?? (isLiveMode ? "原画" : "自动")
    }

    private var displayedQualityButtonTitle: String {
        let label = selectedQualityLabel
        guard !isWideControlsBar, label.count > 6 else { return label }
        if let firstToken = label.split(separator: " ").first, !firstToken.isEmpty, firstToken.count <= 6 {
            return String(firstToken)
        }
        return String(label.prefix(5))
    }

    private var displayedRouteButtonTitle: String {
        let routes = playableRoutes
        guard isWideControlsBar, routes.indices.contains(selectedRouteIndex) else { return "线路" }
        let name = routes[selectedRouteIndex].name.trimmingCharacters(in: .whitespacesAndNewlines)
        return (!name.isEmpty && name.count <= 5) ? name : "线路"
    }

    private func applyOrientationLayout(for size: CGSize) {
        let mode = stageLayoutMode(for: size)
        let fullscreen = mode == .fullscreen
        let useMultiGrid = useGrid
        let panelWidth = splitPanelWidth(for: size.width)
        let stageWidth = mode == .landscapeSplit ? max(0, size.width - panelWidth) : size.width
        let wideControls = stageWidth >= 520

        portraitDetailContainer.isHidden = fullscreen
        splitDividerView.isHidden = mode != .landscapeSplit

        var fsCfg = fullscreenButton.configuration
        fsCfg?.image = UIImage(
            systemName: fullscreen ? "arrow.down.right.and.arrow.up.left" : "viewfinder",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        )
        fullscreenButton.configuration = fsCfg
        fullscreenButton.accessibilityLabel = fullscreen ? "退出全屏" : "全屏"
        PlayerScreenTurn.update(screenTurnButton, landscape: PlayerScreenTurn.isLandscape(size))
        screenTurnButton.isHidden = traitCollection.userInterfaceIdiom == .mac

        stageTitleLabel.isHidden = !fullscreen && mode != .landscapeSplit
        stageEpisodePill.isHidden = isLiveMode ? false : ((!fullscreen && mode != .landscapeSplit) || currentEpisodes.count <= 1)

        updateBottomQuickActionsLayout(wide: wideControls)
        refreshDanmakuAndSubtitleVisuals()
        refreshControlLabels()

        if fullscreen {
            let sideInset = max(view.safeAreaInsets.left, view.safeAreaInsets.right) + 8
            let topInset = max(view.safeAreaInsets.top, 8)
            let bottomInset = max(view.safeAreaInsets.bottom, 10)
            topBarTopConstraint.constant = topInset
            topBarLeadingConstraint.constant = sideInset
            topBarTrailingConstraint.constant = -sideInset
            bottomBarLeadingConstraint.constant = sideInset
            bottomBarTrailingConstraint.constant = -sideInset
            bottomBarBottomConstraint.constant = -bottomInset
            screenLockButtonLeadingConstraint.constant = max(view.safeAreaInsets.left, view.safeAreaInsets.right) + 14
            topScrimHeight.constant = topInset + 76
            bottomScrimHeight.constant = bottomInset + (isLiveMode ? 60 : 94)
        } else {
            if isScreenLocked {
                isScreenLocked = false
                updateScreenLockButtonVisual()
                hudOverlay.isUserInteractionEnabled = true
                hudOverlay.alpha = isHUDVisible ? 1 : 0
            }
            let bottomInset = mode == .landscapeSplit ? max(view.safeAreaInsets.bottom, 6) : 2
            topBarTopConstraint.constant = mode == .landscapeSplit ? 4 : 2
            topBarLeadingConstraint.constant = 6
            topBarTrailingConstraint.constant = -6
            bottomBarLeadingConstraint.constant = 6
            bottomBarTrailingConstraint.constant = -6
            bottomBarBottomConstraint.constant = -bottomInset
            topScrimHeight.constant = 62
            bottomScrimHeight.constant = bottomInset + (isLiveMode ? 52 : 76)
        }
        syncScreenLockButtonVisibility(fullscreen: fullscreen)
        subtitleBottomConstraint.constant = (isHUDVisible && !isScreenLocked) ? (fullscreen ? -88 : (isLiveMode ? -46 : -68)) : -12
        refreshInlineCommentFooter()

        setNeedsStatusBarAppearanceUpdate()
        setNeedsUpdateOfHomeIndicatorAutoHidden()

        NSLayoutConstraint.deactivate([
            stagePortraitTop,
            stagePortraitHeight,
            stagePortraitMultiHeight,
            stageLandscapeTop,
            stageLandscapeBottom,
            stageFullTrailing,
            stageSplitTrailing,
            detailPortraitTop,
            detailPortraitLeading,
            detailSplitTop,
            detailSplitWidth,
        ])

        switch mode {
        case .fullscreen:
            syncPortraitCollapseChrome(collapsible: false)
            NSLayoutConstraint.activate([
                stageLandscapeTop,
                stageLandscapeBottom,
                stageFullTrailing,
                detailSplitTop,
                detailPortraitLeading,
            ])
        case .landscapeSplit:
            syncPortraitCollapseChrome(collapsible: false)
            detailSplitWidth.constant = panelWidth
            NSLayoutConstraint.activate([
                stagePortraitTop,
                stageLandscapeBottom,
                stageSplitTrailing,
                detailSplitTop,
                detailSplitWidth,
            ])
        case .portraitStacked:
            updatePortraitStageHeight(for: size, animated: false)
            NSLayoutConstraint.activate([
                stagePortraitTop,
                stageFullTrailing,
                useMultiGrid ? stagePortraitMultiHeight : stagePortraitHeight,
                detailPortraitTop,
                detailPortraitLeading,
            ])
        }
    }

    static func portraitStageMetrics(for size: CGSize, videoRatio ratio: CGFloat) -> PortraitStageMetrics {
        let collapsedHeight = max(210, round(size.width * 9.0 / 16.0))
        let expandedHeight: CGFloat
        if ratio > 0.72 {
            let maxPortrait = round(size.height * 0.56)
            expandedHeight = min(maxPortrait, max(280, round(size.width * min(ratio, 1.25))))
        } else {
            expandedHeight = collapsedHeight
        }
        return PortraitStageMetrics(collapsedHeight: collapsedHeight, expandedHeight: expandedHeight)
    }

    static func resolvedPortraitCollapseTarget(currentProgress: CGFloat, panVelocityY: CGFloat) -> CGFloat {
        if panVelocityY < -250 { return 1.0 }
        if panVelocityY > 250 { return 0.0 }
        return currentProgress >= 0.5 ? 1.0 : 0.0
    }

    static func resolvedPortraitCollapseTarget(currentProgress: CGFloat, scrollVelocityY: CGFloat) -> CGFloat {
        if scrollVelocityY > 0.25 { return 1.0 }
        if scrollVelocityY < -0.25 { return 0.0 }
        return currentProgress >= 0.5 ? 1.0 : 0.0
    }

    private func currentVideoAspectRatio() -> CGFloat {
        let vSize = engine.state.videoSize
        if vSize.width > 0 && vSize.height > 0 {
            return vSize.height / vSize.width
        } else if let s = session {
            if s.card.isVertical {
                return 16.0 / 9.0
            } else if s.aspectRatio > 0 {
                return 1.0 / CGFloat(s.aspectRatio)
            } else {
                return 9.0 / 16.0
            }
        } else if card.isVertical || card.aspect == .vertical || card.aspect == .portrait {
            return 1.15
        } else {
            return 9.0 / 16.0
        }
    }

    private func syncPortraitCollapseChrome(collapsible: Bool) {
        isCollapsiblePortraitVideo = collapsible
        portraitGrabberView.isHidden = !collapsible
        tabBarPanGesture?.isEnabled = collapsible
    }

    private func resetPortraitCollapseProgress() {
        portraitCollapseCardId = card.id
        portraitCollapseProgress = 0
        isNestedScrollDragging = false
    }

    private func setPortraitCollapseProgress(_ progress: CGFloat, animated: Bool) {
        let clamped = isCollapsiblePortraitVideo ? max(0, min(1, progress)) : 0
        portraitCollapseProgress = clamped
        let targetHeight = portraitStageMetrics.height(for: clamped)
        guard abs(stagePortraitHeight.constant - targetHeight) > 0.5 else { return }
        stagePortraitHeight.constant = targetHeight
        if animated && isViewLoaded && view.window != nil {
            UIView.animate(
                withDuration: 0.22,
                delay: 0,
                options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState]
            ) {
                self.view.layoutIfNeeded()
            }
        } else if isViewLoaded {
            view.layoutIfNeeded()
        }
    }

    /// Gives landscape 16:9 streams an exact 16:9 stage (matching official Bilibili) and expands
    /// smoothly for vertical or square videos instead of boxing them into 16:9. Preserves the
    /// user's collapse progress for the active video across layout, buffering, and HUD updates.
    private func updatePortraitStageHeight(for size: CGSize, animated: Bool) {
        if card.id != portraitCollapseCardId {
            portraitCollapseCardId = card.id
            portraitCollapseProgress = 0
        }
        guard size.width > 0, size.height > 0, stageLayoutMode(for: size) == .portraitStacked, !useGrid else {
            syncPortraitCollapseChrome(collapsible: false)
            return
        }
        let metrics = Self.portraitStageMetrics(for: size, videoRatio: currentVideoAspectRatio())
        portraitStageMetrics = metrics
        if !metrics.isCollapsible {
            portraitCollapseProgress = 0
        }
        syncPortraitCollapseChrome(collapsible: metrics.isCollapsible)

        let target = metrics.height(for: portraitCollapseProgress)
        guard abs(stagePortraitHeight.constant - target) > 0.5 else { return }
        stagePortraitHeight.constant = target
        if animated && isViewLoaded && view.window != nil {
            UIView.animate(withDuration: 0.24, delay: 0, options: [.curveEaseInOut, .allowUserInteraction]) {
                self.view.layoutIfNeeded()
            }
        }
    }

    @objc func handleTabBarPan(_ gesture: UIPanGestureRecognizer) {
        guard isCollapsiblePortraitVideo else { return }
        let travel = portraitStageMetrics.travel
        guard travel > 0 else { return }

        switch gesture.state {
        case .began:
            tabBarPanStartProgress = portraitCollapseProgress
            if commentInputField.isFirstResponder {
                commentInputField.resignFirstResponder()
            }
        case .changed:
            let translationY = gesture.translation(in: view).y
            let nextProgress = tabBarPanStartProgress - (translationY / travel)
            setPortraitCollapseProgress(nextProgress, animated: false)
        case .ended, .cancelled, .failed:
            let velocityY = gesture.velocity(in: view).y
            let target = Self.resolvedPortraitCollapseTarget(
                currentProgress: portraitCollapseProgress,
                panVelocityY: velocityY
            )
            setPortraitCollapseProgress(target, animated: true)
        default:
            break
        }
    }

    private func handleNestedPortraitCollapseScroll(for scrollView: UIScrollView) -> Bool {
        guard !isAdjustingNestedScroll else { return true }
        guard isNestedScrollDragging, isCollapsiblePortraitVideo else {
            nestedScrollLastOffsetY = scrollView.contentOffset.y
            return false
        }
        let travel = portraitStageMetrics.travel
        guard travel > 0 else {
            nestedScrollLastOffsetY = scrollView.contentOffset.y
            return false
        }

        let currentY = scrollView.contentOffset.y
        let topOffsetY = -scrollView.adjustedContentInset.top
        let dy = currentY - nestedScrollLastOffsetY

        if dy > 0 && currentY > topOffsetY && portraitCollapseProgress < 1.0 {
            let upwardDelta = min(dy, currentY - topOffsetY)
            let remainingCollapse = (1.0 - portraitCollapseProgress) * travel
            let consumed = min(upwardDelta, remainingCollapse)
            let nextProgress = min(1.0, portraitCollapseProgress + (consumed / travel))
            let heldY = currentY - consumed

            isAdjustingNestedScroll = true
            defer { isAdjustingNestedScroll = false }
            setPortraitCollapseProgress(nextProgress, animated: false)
            scrollView.contentOffset = CGPoint(x: scrollView.contentOffset.x, y: heldY)
            nestedScrollLastOffsetY = heldY
            return true
        }

        if dy < 0 && currentY < topOffsetY && portraitCollapseProgress > 0.0 {
            let pullDelta = min(-dy, topOffsetY - currentY)
            let remainingExpand = portraitCollapseProgress * travel
            let consumed = min(pullDelta, remainingExpand)
            let nextProgress = max(0.0, portraitCollapseProgress - (consumed / travel))
            let heldY = currentY + consumed

            isAdjustingNestedScroll = true
            defer { isAdjustingNestedScroll = false }
            setPortraitCollapseProgress(nextProgress, animated: false)
            scrollView.contentOffset = CGPoint(x: scrollView.contentOffset.x, y: heldY)
            nestedScrollLastOffsetY = heldY
            return true
        }

        nestedScrollLastOffsetY = currentY
        return false
    }

    // MARK: - Stage Content Refresh

    private func refreshStageContent() {
        stageTitleLabel.text = card.source.player.hidesTitle ? "" : shownTitle
        applyScrubberStyle()
        airPlayButton.activeTintColor = accentColor
        airPlayButton.isHidden = useGrid
        castButton.isHidden = useGrid || offlineDownload != nil
        tabUnderline.backgroundColor = accentColor

        if isLiveMode {
            let liveText = card.viewerCountText.isEmpty ? "LIVE" : "LIVE · \(card.viewerCountText)"
            stageEpisodePill.configure(text: liveText, fill: Theme.positive, ink: .white)
            stageEpisodePill.isHidden = false
            liveGridButton.isHidden = false
            liveRoomsPage?.onScreen = liveRoomsOnScreen
            scrubber.isHidden = true
            liveScrubSpacer.isHidden = false
            scrubRow.isHidden = true
            timeLabel.text = "LIVE · 实时直连"
        } else {
            let epTitle = currentEpisodes.first(where: { $0.index == episodeIndex })?.title
                ?? "第\(episodeIndex + 1)集"
            stageEpisodePill.configure(text: epTitle, fill: UIColor(white: 1.0, alpha: 0.18), ink: .white)
            stageEpisodePill.isHidden = (!isFullscreen && currentStageLayoutMode != .landscapeSplit) || currentEpisodes.count <= 1
            liveGridButton.isHidden = true
            scrubber.isHidden = false
            liveScrubSpacer.isHidden = true
            scrubRow.isHidden = false
            scrubber.minimumValue = 0
            scrubber.maximumValue = Float(totalSeconds)
            scrubber.value = Float(currentSeconds)
            timeLabel.text = "\(MediaFormat.clock(currentSeconds))/\(MediaFormat.clock(totalSeconds))"
        }

        singleStageArtwork.configure(
            mood: card.artworkMood,
            monogram: card.artworkMonogram,
            showBottomScrim: false,
            coverURL: session?.card.coverURL ?? card.coverURL
        )

        rebuildLiveGridIfNeeded()
        applyOrientationLayout(for: view.bounds.size)
        refreshDanmakuAndSubtitleVisuals()
        refreshPlayButtonVisual()
        refreshControlLabels()
    }

    private func rebuildLiveGridIfNeeded() {
        let useGrid = useGrid
        liveGridContainer.isHidden = !useGrid
        singleStageArtwork.isHidden = useGrid
        videoHost.isHidden = useGrid
        topScrim.isHidden = useGrid
        bottomScrim.isHidden = useGrid

        liveGridContainer.subviews.forEach { $0.removeFromSuperview() }
        liveTileHosts.removeAll()
        liveTileArt.removeAll()
        defer { syncLiveEngines() }
        guard useGrid else { return }

        let rooms = Array(liveRooms.prefix(liveTileCount))
        let free = (rooms.count..<max(rooms.count, liveTileCount)).map { (index: $0, tile: makeFreeLiveTile(index: $0)) }

        if liveLayout == .quad {
            let vStack = UIStackView()
            vStack.axis = .vertical
            vStack.distribution = .fillEqually
            vStack.spacing = 2
            vStack.translatesAutoresizingMaskIntoConstraints = false
            liveGridContainer.addSubview(vStack)

            let topRow = UIStackView()
            topRow.axis = .horizontal
            topRow.distribution = .fillEqually
            topRow.spacing = 2

            let bottomRow = UIStackView()
            bottomRow.axis = .horizontal
            bottomRow.distribution = .fillEqually
            bottomRow.spacing = 2

            for (idx, room) in rooms.enumerated() {
                let tile = makeLiveGridTile(room: room, index: idx)
                if idx < 2 {
                    topRow.addArrangedSubview(tile)
                } else {
                    bottomRow.addArrangedSubview(tile)
                }
            }
            for (idx, tile) in free { (idx < 2 ? topRow : bottomRow).addArrangedSubview(tile) }
            vStack.addArrangedSubview(topRow)
            vStack.addArrangedSubview(bottomRow)

            NSLayoutConstraint.activate([
                vStack.topAnchor.constraint(equalTo: liveGridContainer.topAnchor),
                vStack.leadingAnchor.constraint(equalTo: liveGridContainer.leadingAnchor),
                vStack.trailingAnchor.constraint(equalTo: liveGridContainer.trailingAnchor),
                vStack.bottomAnchor.constraint(equalTo: liveGridContainer.bottomAnchor),
            ])
        } else {
            // 1 + 2 split layout: main stream on left (65%), two stacked secondary streams on right (35%)
            let hStack = UIStackView()
            hStack.axis = .horizontal
            hStack.spacing = 2
            hStack.translatesAutoresizingMaskIntoConstraints = false
            liveGridContainer.addSubview(hStack)

            let mainTile = makeLiveGridTile(room: rooms[activeLiveTileIndex % rooms.count], index: activeLiveTileIndex % rooms.count)
            let sideStack = UIStackView()
            sideStack.axis = .vertical
            sideStack.distribution = .fillEqually
            sideStack.spacing = 2

            for (idx, room) in rooms.enumerated() where idx != activeLiveTileIndex % rooms.count {
                sideStack.addArrangedSubview(makeLiveGridTile(room: room, index: idx))
            }
            for (_, tile) in free { sideStack.addArrangedSubview(tile) }

            hStack.addArrangedSubview(mainTile)
            hStack.addArrangedSubview(sideStack)

            NSLayoutConstraint.activate([
                hStack.topAnchor.constraint(equalTo: liveGridContainer.topAnchor),
                hStack.leadingAnchor.constraint(equalTo: liveGridContainer.leadingAnchor),
                hStack.trailingAnchor.constraint(equalTo: liveGridContainer.trailingAnchor),
                hStack.bottomAnchor.constraint(equalTo: liveGridContainer.bottomAnchor),
                mainTile.widthAnchor.constraint(equalTo: hStack.widthAnchor, multiplier: 0.65),
            ])
        }
    }

    /// A place of the grid with no room yet: a tap picks one for it.
    private func makeFreeLiveTile(index: Int) -> UIView {
        let button = UIButton(configuration: .plain())
        button.configuration?.image = UIImage(systemName: "plus")
        button.configuration?.imagePlacement = .top
        button.configuration?.imagePadding = 6
        button.configuration?.attributedTitle = AttributedString(
            "添加直播间", attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 12, weight: .medium)])
        )
        button.configuration?.baseForegroundColor = UIColor(white: 1.0, alpha: 0.72)
        button.backgroundColor = UIColor(white: 0.08, alpha: 1)
        button.accessibilityIdentifier = "longPlayer.liveAdd"
        button.addAction(UIAction { [weak self] _ in self?.presentLiveRoomPicker(for: index) }, for: .touchUpInside)
        return button
    }

    private func makeLiveGridTile(room: MediaCard, index: Int) -> UIControl {
        let tile = UIControl()
        tile.tag = index
        tile.clipsToBounds = true
        tile.addTarget(self, action: #selector(didTapLiveGridTile(_:)), for: .touchUpInside)

        let isActive = index == activeLiveTileIndex

        let host = UIView()
        host.isUserInteractionEnabled = false
        host.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(host)
        liveTileHosts[index] = host

        let art = MediaArtworkView()
        art.isUserInteractionEnabled = false
        art.applyContinuousCorners(0)
        let tag = [room.categoryTag, room.viewerCountText].filter { !$0.isEmpty }.joined(separator: " · ")
        art.configure(
            mood: room.artworkMood,
            monogram: room.artworkMonogram,
            topLeftText: tag.isEmpty ? nil : tag,
            topLeftAccent: isActive ? Theme.positive : UIColor(white: 0.08, alpha: 0.72),
            bottomRightText: isActive ? "主声道" : "点击切音",
            showBottomScrim: true,
            coverURL: room.coverURL
        )
        art.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(art)
        liveTileArt[index] = art

        let nameLabel = UILabel()
        nameLabel.text = room.author
        nameLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        nameLabel.textColor = .white
        nameLabel.isUserInteractionEnabled = false
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(nameLabel)

        tile.layer.borderWidth = isActive ? 2.5 : 0.5
        tile.layer.borderColor = isActive
            ? Theme.positive.cgColor
            : UIColor(white: 1.0, alpha: 0.16).cgColor

        NSLayoutConstraint.activate([
            host.topAnchor.constraint(equalTo: tile.topAnchor),
            host.leadingAnchor.constraint(equalTo: tile.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: tile.trailingAnchor),
            host.bottomAnchor.constraint(equalTo: tile.bottomAnchor),

            art.topAnchor.constraint(equalTo: tile.topAnchor),
            art.leadingAnchor.constraint(equalTo: tile.leadingAnchor),
            art.trailingAnchor.constraint(equalTo: tile.trailingAnchor),
            art.bottomAnchor.constraint(equalTo: tile.bottomAnchor),

            nameLabel.leadingAnchor.constraint(equalTo: tile.leadingAnchor, constant: 8),
            nameLabel.bottomAnchor.constraint(equalTo: tile.bottomAnchor, constant: -8),
            nameLabel.trailingAnchor.constraint(lessThanOrEqualTo: tile.trailingAnchor, constant: -64),
        ])
        return tile
    }

    private func refreshDanmakuAndSubtitleVisuals() {
        let danmakuOn = store.settings.danmakuEnabled && !useGrid
        danmakuLayerView.isHidden = !danmakuOn
        danmakuEngine.applySettings()

        var dmConfig = danmakuToggleButton.configuration
        dmConfig?.baseForegroundColor = store.settings.danmakuEnabled ? accentColor : UIColor(white: 1.0, alpha: 0.56)
        let dmTitle = isWideControlsBar
            ? (store.settings.danmakuEnabled ? "弹幕·开" : "弹幕·关")
            : "弹"
        dmConfig?.attributedTitle = AttributedString(
            dmTitle,
            attributes: AttributeContainer([.font: Theme.Font.tabularMeta(size: 12, weight: .semibold)])
        )
        danmakuToggleButton.configuration = dmConfig
        danmakuToggleButton.accessibilityLabel = store.settings.danmakuEnabled ? "关闭弹幕" : "开启弹幕"

        var dmSettingsConfig = danmakuSettingsButton.configuration
        dmSettingsConfig?.baseForegroundColor = store.settings.danmakuEnabled ? .white : UIColor(white: 1.0, alpha: 0.56)
        danmakuSettingsButton.configuration = dmSettingsConfig

        let showDanmakuPill = session?.danmaku.supported
            ?? ([.bili, .renren, .live].contains(card.source) || card.source.capabilities.contains(.danmaku))
        // A live room's side panel is too narrow for it; the player's own bar has the switch.
        danmakuPillControl.isHidden = !showDanmakuPill || (isLiveMode && currentStageLayoutMode == .landscapeSplit)
        tabButtonsBeforePill.isActive = !danmakuPillControl.isHidden
        danmakuPillLabel.text = store.settings.danmakuEnabled ? "弹幕已开" : "弹幕已关"
        danmakuPillLabel.textColor = store.settings.danmakuEnabled ? Theme.textSecondary : Theme.textTertiary
        danmakuPillIcon.image = makeDanmakuBadgeIcon(enabled: store.settings.danmakuEnabled, accent: accentColor)
        danmakuPillControl.accessibilityLabel = store.settings.danmakuEnabled ? "弹幕已开启，点击关闭" : "弹幕已关闭，点击开启"

        refreshSubtitleCue()
        subtitleBottomConstraint.constant = isHUDVisible ? (isFullscreen ? -88 : (isLiveMode ? -46 : -68)) : -12
    }

    /// Shows the cue at the current position, or hides the pill between cues.
    private func refreshSubtitleCue() {
        let cue = store.settings.subtitlesEnabled && !useGrid ? subtitleTrack?.cue(at: playback.currentSec) : nil
        subtitleContainer.isHidden = cue == nil
        subtitleZhLabel.text = cue?.primaryText
        subtitleZhLabel.numberOfLines = 2
        let secondary = store.settings.subtitlesBilingual ? cue?.secondaryText : nil
        subtitleEnLabel.text = secondary
        subtitleEnLabel.isHidden = secondary == nil
    }

    private func refreshPlayButtonVisual() {
        var config = playPauseButton.configuration
        config?.image = UIImage(
            systemName: isPlaying ? "pause.fill" : "play.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        )
        playPauseButton.configuration = config
        playPauseButton.accessibilityLabel = isPlaying ? "暂停" : "播放"

        let centerIcon = UIImage(
            systemName: isPlaying ? "pause.fill" : "play.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .semibold)
        )
        centerPlayBadge.setImage(centerIcon, for: .normal)
        centerPlayBadge.accessibilityLabel = isPlaying ? "暂停" : "播放"
        let showCenter = !isScreenLocked && !useGrid && errorStack.isHidden && !stageSpinner.isAnimating && (!isPlaying || isHUDVisible)
        if showCenter {
            centerPlayBadge.isHidden = false
        }
        UIView.animate(withDuration: 0.18, animations: {
            self.centerPlayBadge.alpha = showCenter ? 1 : 0
        }, completion: { [weak self] _ in
            guard let self else { return }
            if self.centerPlayBadge.alpha < 0.01 {
                self.centerPlayBadge.isHidden = true
            }
        })
    }

    private func refreshControlLabels() {
        var qConfig = qualityButton.configuration
        qConfig?.attributedTitle = AttributedString(
            displayedQualityButtonTitle,
            attributes: AttributeContainer([.font: Theme.Font.tabularMeta(size: 12, weight: .semibold)])
        )
        qualityButton.configuration = qConfig

        var rConfig = routeButton.configuration
        rConfig?.attributedTitle = AttributedString(
            displayedRouteButtonTitle,
            attributes: AttributeContainer([.font: Theme.Font.tabularMeta(size: 12, weight: .semibold)])
        )
        routeButton.configuration = rConfig

        var sConfig = speedButton.configuration
        sConfig?.attributedTitle = AttributedString(
            PlaybackMath.rateLabel(playbackSpeed),
            attributes: AttributeContainer([.font: Theme.Font.tabularMeta(size: 12, weight: .semibold)])
        )
        speedButton.configuration = sConfig

        var gridConfig = liveGridButton.configuration
        gridConfig?.image = UIImage(
            systemName: liveLayout == .single ? "square.grid.2x2" : "rectangle",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        )
        gridConfig?.baseForegroundColor = liveLayout == .single ? .white : Theme.positive
        liveGridButton.configuration = gridConfig
    }

    @objc private func didTapCast() {
        CastSheetController.present(store: store, session: session, from: self) { [weak self] in
            self?.engine.pause()
        }
    }

    private func rebuildMoreMenu() {
        var actions: [UIMenuElement] = []

        actions.append(UIAction(
            title: "清晰度 · \(selectedQualityLabel)",
            image: UIImage(systemName: "sparkles.tv")
        ) { [weak self] _ in
            self?.didTapQualitySheet()
        })

        actions.append(VideoOrientation.menu(store: store) { [weak self] in
            self?.rebuildMoreMenu()
        })

        if isLiveMode {
            actions.append(UIAction(title: "直播信息", image: UIImage(systemName: "info.circle"), state: liveInfo == nil ? .off : .on) { [weak self] _ in
                guard let self else { return }
                if let overlay = self.liveInfo {
                    overlay.removeFromSuperview()
                    self.liveInfo = nil
                } else {
                    let overlay = LiveStreamInfoOverlay()
                    overlay.show(on: self.stageContainer, engine: self.engine)
                    self.liveInfo = overlay
                }
                self.rebuildMoreMenu()
            })
        } else {
            let speeds: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]
            let speedItems = speeds.map { rate in
                UIAction(title: PlaybackMath.rateLabel(rate), state: abs(playbackSpeed - rate) < 0.05 ? .on : .off) { [weak self] _ in
                    self?.applyPlaybackSpeed(rate)
                }
            }
            actions.append(UIMenu(title: "播放倍速 · \(PlaybackMath.rateLabel(playbackSpeed))", image: UIImage(systemName: compatSymbol("gauge.with.dots.needle.67percent", fallback: "speedometer")), children: speedItems))

            let tracks = session?.subtitles ?? []
            if !tracks.isEmpty {
                let enabled = store.settings.subtitlesEnabled
                var items = [UIAction(title: "关闭字幕", state: enabled ? .off : .on) { [weak self] _ in
                    guard let self else { return }
                    self.store.settings.subtitlesEnabled = false
                    self.refreshDanmakuAndSubtitleVisuals()
                    self.rebuildMoreMenu()
                }]
                items += tracks.map { track in
                    UIAction(title: track.label.isEmpty ? track.language : track.label,
                             state: enabled && track == self.subtitleItem ? .on : .off) { [weak self] _ in
                        guard let self else { return }
                        self.store.settings.subtitlesEnabled = true
                        self.selectSubtitle(track)
                    }
                }
                actions.append(UIMenu(title: "字幕轨道", image: UIImage(systemName: "captions.bubble"), children: items))
            }

            let audioTracks = session?.audioTracks ?? []
            if audioTracks.count > 1 {
                let items = audioTracks.map { track in
                    UIAction(title: track.label.isEmpty ? track.id : track.label,
                             state: track.active ? .on : .off) { [weak self] _ in
                        self?.switchAudioTrack(track)
                    }
                }
                actions.append(UIMenu(title: "音轨", image: UIImage(systemName: "waveform.and.mic"), children: items))
            }

            actions.append(UIAction(
                title: store.settings.subtitlesBilingual ? "仅显示中文字幕" : "开启中英双语字幕",
                image: UIImage(systemName: "text.bubble")
            ) { [weak self] _ in
                guard let self else { return }
                self.store.settings.subtitlesBilingual.toggle()
                self.refreshDanmakuAndSubtitleVisuals()
                self.rebuildMoreMenu()
            })

            actions.append(UIAction(
                title: store.settings.autoplaysNext(in: card.source) ? "关闭自动连播" : "开启自动连播",
                image: UIImage(systemName: compatSymbol("play.square.stack", fallback: "rectangle.stack.badge.play"))
            ) { [weak self] _ in
                guard let self else { return }
                let on = !self.store.settings.autoplaysNext(in: self.card.source)
                self.store.settings.setAutoplaysNext(on, in: self.card.source)
                ToastPresenter.show(on ? "已开启自动连播下一集" : "已关闭自动连播", in: self)
                self.rebuildMoreMenu()
            })

            let skipToggle = UIAction(
                title: store.settings.skipIntroOutro ? "关闭跳过片头片尾" : "开启跳过片头片尾",
                image: UIImage(systemName: "forward.frame")
            ) { [weak self] _ in
                guard let self else { return }
                self.store.settings.skipIntroOutro.toggle()
                ToastPresenter.show(self.store.settings.skipIntroOutro ? "已开启跳过片头片尾" : "已关闭跳过片头片尾", in: self)
                self.rebuildMoreMenu()
            }
            if let session, session.canSetSkip {
                actions.append(skipMenu(for: session, toggle: skipToggle))
            } else {
                actions.append(skipToggle)
            }
        }

        actions.append(UIAction(
            title: "后台听视频",
            image: UIImage(systemName: "headphones"),
            state: engine.continuesInBackground ? .on : .off
        ) { [weak self] _ in
            guard let self else { return }
            self.engine.continuesInBackground.toggle()
            self.rebuildMoreMenu()
            ToastPresenter.show(
                self.engine.continuesInBackground ? "已开启后台听视频（锁屏/切后台继续播放声音）" : "已关闭后台听视频",
                in: self
            )
        })

        if !isLiveMode, offlineDownload == nil, !store.usesMockData {
            actions.append(UIAction(title: "离线下载", image: UIImage(systemName: "arrow.down.circle")) { [weak self] _ in
                self?.downloadCurrentEpisode()
            })
        }

        actions.append(UIAction(
            title: isLiveMode ? "分享直播间" : "分享视频",
            image: UIImage(systemName: "square.and.arrow.up")
        ) { [weak self] _ in
            guard let self else { return }
            self.shareCurrentMedia(from: self.moreButton)
        })

        moreButton.menu = UIMenu(children: actions)
    }

    /// 片头片尾 of a film or drama: whether they are skipped, and how long each is, for the whole title (#1745).
    private func skipMenu(for session: PlaySessionData, toggle: UIAction) -> UIMenu {
        let (intro, outro) = (session.skipIntroSec, session.skipOutroSec)
        func lengths(_ name: String, now: Int, set: @escaping (Int) -> Void) -> UIMenu {
            UIMenu(title: "\(name) · \(now > 0 ? "\(now) 秒" : "不跳")", children: [0, 30, 60, 90, 120].map { sec in
                UIAction(title: sec == 0 ? "不跳" : "\(sec) 秒", state: sec == now ? .on : .off) { _ in set(sec) }
            })
        }
        return UIMenu(
            title: "片头片尾 · \(Self.skipSummary(introSec: intro, outroSec: outro))",
            image: UIImage(systemName: "forward.frame"),
            children: [
                toggle,
                UIAction(title: "当前进度设为片头") { [weak self] _ in
                    guard let self else { return }
                    self.setSkip(introSec: Int(self.engine.state.currentSec), outroSec: outro)
                },
                UIAction(title: "剩余时间设为片尾") { [weak self] _ in
                    guard let self else { return }
                    let left = Int(self.engine.state.durationSec - self.engine.state.currentSec)
                    if left > 0 { self.setSkip(introSec: intro, outroSec: left) }
                },
                lengths("片头", now: intro) { [weak self] in self?.setSkip(introSec: $0, outroSec: outro) },
                lengths("片尾", now: outro) { [weak self] in self?.setSkip(introSec: intro, outroSec: $0) },
            ]
        )
    }

    private static func skipSummary(introSec: Int, outroSec: Int) -> String {
        let parts = [introSec > 0 ? "片头 \(introSec)s" : nil, outroSec > 0 ? "片尾 \(outroSec)s" : nil].compactMap { $0 }
        return parts.isEmpty ? "未设置" : parts.joined(separator: " · ")
    }

    func setSkip(introSec: Int, outroSec: Int) {
        guard let session else { return }
        let rule = CoreSkipRule(id: session.card.id, introSec: introSec, outroSec: outroSec)
        Task { [weak self, store] in
            do {
                _ = try await store.client().setSkip(mode: session.card.source, rule: rule)
                guard let self else { return }
                let on = introSec > 0 || outroSec > 0
                if on { store.settings.skipIntroOutro = true }
                if self.session?.card.id == rule.id { self.engine.setSkip(introSec: introSec, outroSec: outroSec) }
                ToastPresenter.show(on ? "\(Self.skipSummary(introSec: introSec, outroSec: outroSec))，整部剧生效" : "已关闭这部剧的片头片尾跳过", in: self)
                self.rebuildMoreMenu()
            } catch {
                guard let self else { return }
                ToastPresenter.show("保存失败：\(PlaybackEngine.message(for: error))", in: self)
            }
        }
    }

    // MARK: - Portrait Tab Content

    private func refreshPortraitTabTitles() {
        guard tabButtons.count >= 2 else { return }
        let hideSecondTab = !isLiveMode && commentsUnsupported
        tabButtons[1].isHidden = hideSecondTab
        commentsScrollView.isHidden = hideSecondTab
        tabsPagingScrollView.isScrollEnabled = !hideSecondTab
        if hideSecondTab, activeTabIndex == 1 {
            activeTabIndex = 0
            isProgrammaticTabScroll = false
            isSyncingTabPagingOffset = true
            tabsPagingScrollView.setContentOffset(.zero, animated: false)
            isSyncingTabPagingOffset = false
            refreshInlineCommentFooter()
        }
        refreshPortraitTabAppearance()
        tabBarContainer.layoutIfNeeded()
        if !tabsPagingScrollView.isDragging && !tabsPagingScrollView.isDecelerating && !isProgrammaticTabScroll {
            updateTabUnderline(animated: false)
        }
    }

    private func refreshPortraitTabAppearance() {
        guard tabButtons.count >= 2 else { return }
        let overviewSelected = activeTabIndex == 0
        let activeInk = accentColor.resolvedColor(with: traitCollection)
        let idleInk = Theme.textSecondary.resolvedColor(with: traitCollection)
        let countIdleInk = Theme.textTertiary.resolvedColor(with: traitCollection)
        tabButtons[0].setAttributedTitle(NSAttributedString(
            string: "简介",
            attributes: [
                .font: UIFont.systemFont(ofSize: 15, weight: overviewSelected ? .semibold : .regular),
                .foregroundColor: overviewSelected ? activeInk : idleInk,
            ]
        ), for: .normal)

        let commentsSelected = activeTabIndex == 1
        let tabTitleStr = isLiveMode ? "弹幕" : "评论"
        let commentsTitle = NSMutableAttributedString(
            string: tabTitleStr,
            attributes: [
                .font: UIFont.systemFont(ofSize: 15, weight: commentsSelected ? .semibold : .regular),
                .foregroundColor: commentsSelected ? activeInk : idleInk,
            ]
        )
        let countText: String
        if isLiveMode {
            let liveCount = liveChatItems.isEmpty && store.usesMockData ? Self.mockLiveChatItems.count : liveChatItems.count
            countText = liveCount > 0 ? "\(liveCount)" : ""
        } else {
            countText = commentCountDisplay
        }
        if !countText.isEmpty {
            commentsTitle.append(NSAttributedString(
                string: " \(countText)",
                attributes: [
                    .font: Theme.Font.tabularMeta(size: 11.5, weight: commentsSelected ? .semibold : .regular),
                    .foregroundColor: commentsSelected ? activeInk : countIdleInk,
                ]
            ))
        }
        tabButtons[1].setAttributedTitle(commentsTitle, for: .normal)
        if let page = liveRoomsPage {
            let selected = activeTabIndex == 2
            tabButtons[2].setAttributedTitle(NSAttributedString(
                string: page.title ?? "",
                attributes: [
                    .font: UIFont.systemFont(ofSize: 15, weight: selected ? .semibold : .regular),
                    .foregroundColor: selected ? activeInk : idleInk,
                ]
            ), for: .normal)
        }
        tabUnderline.backgroundColor = activeInk
    }

    private func updateTabUnderline(animated: Bool) {
        guard tabButtons.indices.contains(activeTabIndex), !tabButtons[activeTabIndex].isHidden else { return }
        updateTabUnderline(progress: CGFloat(activeTabIndex))
        if animated {
            UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut]) {
                self.tabBarContainer.layoutIfNeeded()
            }
        }
    }

    private func updateTabUnderline(progress: CGFloat) {
        guard tabButtons.count >= 2 else { return }
        let from = min(Int(progress), tabButtons.count - 2)
        let btn0 = tabButtons[from]
        guard btn0.bounds.width > 0 else { return }
        let rect0 = btn0.convert(btn0.bounds, to: tabBarContainer)
        let w0: CGFloat = from == 0 ? 22 : min(max(rect0.width * 0.56, 26), 44)
        let btn1 = tabButtons[from + 1]
        if btn1.isHidden || btn1.bounds.width <= 0 {
            tabUnderlineWidth.constant = w0
            tabUnderlineCenterX.constant = rect0.midX
            return
        }
        let rect1 = btn1.convert(btn1.bounds, to: tabBarContainer)
        let w1: CGFloat = min(max(rect1.width * 0.56, 26), 44)
        let t = max(0, min(1, progress - CGFloat(from)))
        tabUnderlineCenterX.constant = rect0.midX + (rect1.midX - rect0.midX) * t
        tabUnderlineWidth.constant = w0 + (w1 - w0) * t
    }

    private func preserveScrollOffset(in scrollView: UIScrollView, preservingScroll: Bool, while rebuild: () -> Void) {
        let shouldRestore = preservingScroll && scrollView.bounds.height > 0
        let savedOffset = scrollView.contentOffset
        rebuild()
        if shouldRestore {
            scrollView.layoutIfNeeded()
            let minY = -scrollView.adjustedContentInset.top
            let maxY = max(minY, scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom)
            let clampedY = min(max(savedOffset.y, minY), maxY)
            if abs(scrollView.contentOffset.y - clampedY) > 0.5 {
                scrollView.setContentOffset(CGPoint(x: 0, y: clampedY), animated: false)
            }
        } else if !preservingScroll, scrollView.bounds.height > 0 {
            scrollView.setContentOffset(CGPoint(x: 0, y: -scrollView.adjustedContentInset.top), animated: false)
        }
    }

    private func rebuildInfoTab(preservingScroll: Bool = true) {
        preserveScrollOffset(in: introScrollView, preservingScroll: preservingScroll) {
            introContentStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
            buildOverviewTab()
        }
    }

    private func rebuildCommentsTab(preservingScroll: Bool = true) {
        refreshInlineCommentFooter()
        preserveScrollOffset(in: commentsScrollView, preservingScroll: preservingScroll) {
            commentRowViews.removeAll()
            replyRowViews.removeAll()
            commentsContentStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
            buildCommentsTab()
        }
    }

    private func rebuildPortraitTabContent(preservingScroll: Bool = true) {
        rebuildInfoTab(preservingScroll: preservingScroll)
        rebuildCommentsTab(preservingScroll: preservingScroll)
    }

    private func extraString(_ key: String) -> String {
        if let v = detail.card.extra[key]?.stringValue, !v.isEmpty { return v }
        if let v = card.extra[key]?.stringValue, !v.isEmpty { return v }
        return ""
    }

    private func extraInt(_ key: String) -> Int {
        if let v = detail.card.extra[key]?.intValue, v > 0 { return v }
        if let v = card.extra[key]?.intValue, v > 0 { return v }
        return 0
    }

    /// The title in Chinese, once 自动翻译 has it (#1651).
    private func translateTitle() {
        let title = card.title
        guard titleTranslation?.original != title else { return }
        Task { [weak self] in
            guard let self, let chinese = await self.store.autoTranslation(of: title, source: self.card.source),
                  self.card.title == title, self.titleTranslation?.original != title else { return }
            self.titleTranslation = (title, chinese, false)
            self.rebuildInfoTab()
        }
    }

    private func buildOverviewTab() {
        // 1. Official Bilibili-style Top Header Row (Creator Bar for Bili/YouTube/Live; Cinema Bar for Renren/Dongpian/TVBox)
        if isCinemaVODMode {
            let cinemaHeader = makeCinemaHeaderRow()
            introContentStack.addArrangedSubview(cinemaHeader)
            introContentStack.setCustomSpacing(10, after: cinemaHeader)
        } else {
            let authorBar = makeCreatorHeaderRow()
            introContentStack.addArrangedSubview(authorBar)
            introContentStack.setCustomSpacing(10, after: authorBar)
        }

        // 2. Expandable Title + Unified Stats Line (Score · Views · Danmaku · Year/Area/PublishTime)
        let titleBlock = UIStackView()
        titleBlock.axis = .vertical
        titleBlock.spacing = 6

        let titleTrigger = PlayerPressControl()
        titleTrigger.backgroundColor = .clear
        titleTrigger.addTarget(self, action: #selector(didTapToggleDescription), for: .touchUpInside)

        let titleLabel = UILabel()
        titleLabel.numberOfLines = isDescriptionExpanded || textScale > 1 ? 0 : 2
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.isUserInteractionEnabled = false
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        let titleParagraph = NSMutableParagraphStyle()
        titleParagraph.lineSpacing = 3
        let titleAttr = NSMutableAttributedString()
        let badgeText = card.badge.trimmingCharacters(in: .whitespacesAndNewlines)
        if !badgeText.isEmpty, badgeText.count <= 8, !isLiveMode {
            titleAttr.append(NSAttributedString(attachment: makeInlineTagAttachment(text: badgeText, accent: accentColor, includeFlame: badgeText.contains("热门"))))
            titleAttr.append(NSAttributedString(string: " "))
        }
        titleAttr.append(NSAttributedString(
            string: titleTranslation.flatMap { $0.original == card.title && !$0.showsOriginal && store.settings.autoTranslates(card.source) ? $0.chinese : nil } ?? shownTitle,
            attributes: [
                .font: UIFont.systemFont(ofSize: 16.5 * textScale, weight: .semibold),
                .foregroundColor: Theme.textPrimary,
                .paragraphStyle: titleParagraph,
            ]
        ))
        titleLabel.attributedText = titleAttr

        let chevron = UIImageView(
            image: UIImage(
                systemName: isDescriptionExpanded ? "chevron.up" : "chevron.down",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 11.5, weight: .medium)
            )
        )
        chevron.tintColor = Theme.textTertiary
        chevron.contentMode = .scaleAspectFit
        chevron.isUserInteractionEnabled = false
        chevron.translatesAutoresizingMaskIntoConstraints = false

        titleTrigger.addSubview(titleLabel)
        titleTrigger.addSubview(chevron)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: titleTrigger.topAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: titleTrigger.leadingAnchor),
            titleLabel.bottomAnchor.constraint(equalTo: titleTrigger.bottomAnchor),

            chevron.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 10),
            chevron.trailingAnchor.constraint(equalTo: titleTrigger.trailingAnchor),
            chevron.topAnchor.constraint(equalTo: titleLabel.topAnchor, constant: 4),
            chevron.widthAnchor.constraint(equalToConstant: 14),
            chevron.heightAnchor.constraint(equalToConstant: 14),
        ])

        titleBlock.addArrangedSubview(titleTrigger)
        translateTitle()
        if let shown = titleTranslation, shown.original == card.title, store.settings.autoTranslates(card.source) {
            let link = CommentTranslateButton()
            link.setTitle(shown.showsOriginal ? "查看译文" : "已自动翻译 · 查看原文", for: .normal)
            link.contentHorizontalAlignment = .leading
            link.contentEdgeInsets = .zero
            link.addAction(UIAction { [weak self] _ in
                self?.titleTranslation?.showsOriginal.toggle()
                self?.rebuildInfoTab()
            }, for: .touchUpInside)
            titleBlock.addArrangedSubview(link)
        }

        // Compact stats line directly below title (★ score · ▶ views · 💬 danmaku · year/area/publish time)
        let resolvedScore = detail.card.score.isEmpty ? card.score : detail.card.score
        let viewCount = extraString("viewCount").isEmpty ? card.viewerCountText : extraString("viewCount")
        let danmakuCount = extraString("danmakuCount")
        let pubTime = extraString("pubTime").isEmpty ? card.publishedText : extraString("pubTime")
        var tailMetaParts: [String] = []
        if isCinemaVODMode {
            if !detail.year.isEmpty { tailMetaParts.append(detail.year) }
            if !detail.area.isEmpty { tailMetaParts.append(detail.area) }
            if currentEpisodes.count > 1, !badgeText.contains("集") {
                tailMetaParts.append("共\(currentEpisodes.count)集")
            }
            if tailMetaParts.isEmpty && !pubTime.isEmpty { tailMetaParts.append(pubTime) }
        } else if !pubTime.isEmpty {
            tailMetaParts.append(pubTime)
        }
        let tailMeta = tailMetaParts.joined(separator: " · ")

        if !resolvedScore.isEmpty || !viewCount.isEmpty || !danmakuCount.isEmpty || !tailMeta.isEmpty {
            let statsRow = UIStackView()
            statsRow.axis = .horizontal
            statsRow.alignment = .center
            statsRow.spacing = 12

            if !resolvedScore.isEmpty {
                statsRow.addArrangedSubview(makeScoreMiniStatView(score: resolvedScore))
            }
            if !viewCount.isEmpty {
                statsRow.addArrangedSubview(makeMiniStatView(symbol: "play.rectangle", text: viewCount))
            }
            if !danmakuCount.isEmpty {
                statsRow.addArrangedSubview(makeMiniStatView(symbol: "text.bubble", text: danmakuCount))
            }
            if !tailMeta.isEmpty {
                let pubLabel = UILabel()
                pubLabel.text = tailMeta
                pubLabel.font = Theme.Font.tabularMeta(size: 12, weight: .regular)
                pubLabel.textColor = Theme.textTertiary
                pubLabel.lineBreakMode = .byTruncatingTail
                statsRow.addArrangedSubview(pubLabel)
            }
            statsRow.addArrangedSubview(UIView())
            titleBlock.addArrangedSubview(statsRow)
        }

        if isDescriptionExpanded {
            let trimmedDesc = detail.description.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedDesc.isEmpty {
                let paragraph = NSMutableParagraphStyle()
                paragraph.lineSpacing = 4.5
                let descLabel = UILabel()
                descLabel.attributedText = NSAttributedString(
                    string: trimmedDesc,
                    attributes: [
                        .font: UIFont.systemFont(ofSize: 13.5 * textScale, weight: .regular),
                        .foregroundColor: Theme.textSecondary,
                        .paragraphStyle: paragraph,
                    ]
                )
                descLabel.numberOfLines = 0
                titleBlock.addArrangedSubview(descLabel)
            }
            var creditsLines: [String] = []
            if isCinemaVODMode, !card.author.isEmpty {
                creditsLines.append("导演：\(card.author)")
            }
            if !detail.actors.isEmpty {
                let names = detail.actors.prefix(6).joined(separator: " / ")
                if names != card.author {
                    creditsLines.append("主演：\(names)")
                }
            }
            if !creditsLines.isEmpty {
                let creditsLabel = UILabel()
                creditsLabel.text = creditsLines.joined(separator: "\n")
                creditsLabel.font = .systemFont(ofSize: 12.5, weight: .regular)
                creditsLabel.textColor = Theme.textTertiary
                creditsLabel.numberOfLines = 3
                titleBlock.addArrangedSubview(creditsLabel)
            }
        }

        introContentStack.addArrangedSubview(titleBlock)
        introContentStack.setCustomSpacing(10, after: titleBlock)

        // 3. Official Bilibili-style Filled Action Bar (unified across all modes with real capabilities only)
        let actionsRow = UIStackView()
        actionsRow.axis = .horizontal
        actionsRow.distribution = .fillEqually
        actionsRow.alignment = .center
        actionsRow.spacing = 0

        let resolvedLikeCount = actions.flatMap { $0.likeCount > 0 ? $0.likeCount : nil } ?? extraInt("likeCount")
        let resolvedCoinCount = actions.flatMap { $0.coinCount > 0 ? $0.coinCount : nil } ?? extraInt("coinCount")
        let resolvedFavCount = actions.flatMap { $0.favoriteCount > 0 ? $0.favoriteCount : nil } ?? extraInt("favoriteCount")
        let resolvedShareCount = actions.flatMap { $0.shareCount > 0 ? $0.shareCount : nil } ?? extraInt("shareCount")

        let offersCoin = actions.map { PlayAction.coin.isOffered(by: $0, source: card.source) } ?? false
        let offersTriple = actions.map { PlayAction.triple.isOffered(by: $0, source: card.source) } ?? false

        if offers(.like) {
            let liked = isLikedNow
            let likeText = resolvedLikeCount > 0 ? MediaFormat.compactCount(resolvedLikeCount) : card.likeCountText
            let likeCaption = likeText.isEmpty ? (liked ? "已赞" : "点赞") : likeText
            actionsRow.addArrangedSubview(makeFilledActionItem(
                symbol: "hand.thumbsup.fill",
                caption: likeCaption,
                active: liked,
                action: #selector(didTapLikeAction)
            ))
        }

        if offersCoin {
            let coined = actions?.coined ?? false
            let coinCaption = resolvedCoinCount > 0 ? MediaFormat.compactCount(resolvedCoinCount) : "投币"
            actionsRow.addArrangedSubview(makeFilledActionItem(
                customImage: makeBiliCoinIcon(size: 20),
                caption: coinCaption,
                active: coined,
                action: #selector(didTapCoinAction)
            ))
        }

        // Every non-live mode can collect/追剧 (via core when supported, else local library).
        if !isLiveMode || offers(.collect) {
            let collected = isCollectedNow
            let defaultCollect = isCinemaVODMode && currentEpisodes.count > 1 ? (collected ? "已追剧" : "追剧") : (collected ? "已收藏" : "收藏")
            let favCaption = resolvedFavCount > 0 ? MediaFormat.compactCount(resolvedFavCount) : defaultCollect
            actionsRow.addArrangedSubview(makeFilledActionItem(
                symbol: "star.fill",
                caption: favCaption,
                active: collected,
                action: #selector(didTapCollectAction)
            ))
        }

        if offersTriple {
            let tripled = isLikedNow && (actions?.coined ?? false) && isCollectedNow
            actionsRow.addArrangedSubview(makeFilledActionItem(
                symbol: "flame.fill",
                caption: "三连",
                active: tripled,
                action: #selector(didTapTripleAction)
            ))
        }

        // For non-Bili VOD modes (YouTube / Renren / Dongpian / TVBox), surface real Quality/Route & Subtitles actions
        // directly in the Bilibili action row so every mode has a balanced, high-utility bar.
        if !isLiveMode && !offersTriple {
            let qualityCaption = selectedQualityLabel == "自动" && routeOptions.count > 1 ? "线路" : selectedQualityLabel
            actionsRow.addArrangedSubview(makeFilledActionItem(
                symbol: routeOptions.count > 1 ? "arrow.triangle.branch" : "sparkles.tv.fill",
                caption: qualityCaption,
                active: false,
                action: #selector(didTapQualitySheet)
            ))
            let hasSubtitles = !(session?.subtitles.isEmpty ?? true) || (store.usesMockData && (card.source == .youtube || card.source == .renren))
            if hasSubtitles {
                let subtitleCaption: String
                if store.settings.subtitlesEnabled {
                    if let activeLabel = subtitleItem?.label, !activeLabel.isEmpty, (session?.subtitles.count ?? 0) > 1 {
                        subtitleCaption = activeLabel
                    } else {
                        subtitleCaption = "双语字幕"
                    }
                } else {
                    subtitleCaption = "字幕"
                }
                actionsRow.addArrangedSubview(makeFilledActionItem(
                    symbol: "captions.bubble.fill",
                    caption: subtitleCaption,
                    active: store.settings.subtitlesEnabled,
                    action: #selector(didTapSubtitleToggleAction)
                ))
            }
            if (session?.audioTracks.count ?? 0) > 1 {
                let activeAudioLabel = session?.audioTracks.first(where: \.active)?.label
                actionsRow.addArrangedSubview(makeFilledActionItem(
                    symbol: "waveform.and.mic",
                    caption: (activeAudioLabel?.isEmpty == false) ? activeAudioLabel! : "音轨",
                    active: false,
                    action: #selector(didTapAudioTrackAction)
                ))
            }
        }

        let shareCaption = resolvedShareCount > 0 ? MediaFormat.compactCount(resolvedShareCount) : "分享"
        actionsRow.addArrangedSubview(makeFilledActionItem(
            symbol: "arrowshape.turn.up.right.fill",
            caption: shareCaption,
            active: false,
            action: #selector(didTapShareAction(_:))
        ))

        introContentStack.addArrangedSubview(actionsRow)
        introContentStack.setCustomSpacing(10, after: actionsRow)

        // 4. Bilibili UGC Collection / YouTube Playlist (合集) Bar
        if !isLiveMode, let season = seasonRoute {
            let bar = makeCollectionBar(route: season)
            introContentStack.addArrangedSubview(bar)
            introContentStack.setCustomSpacing(10, after: bar)
        }

        // 5. Video Chapters Strip (YouTube & Bilibili chapters)
        if !isLiveMode && !displayedChapters.isEmpty {
            let chapterStrip = makeChaptersStrip(chapters: displayedChapters)
            introContentStack.addArrangedSubview(chapterStrip)
            introContentStack.setCustomSpacing(10, after: chapterStrip)
        }

        // 6. Horizontal Video Tag Chips (matching official Bilibili tag pills)
        if !isLiveMode && !detail.tags.isEmpty {
            let tagsStrip = makeTagChipsStrip(tags: Array(detail.tags.prefix(12)))
            introContentStack.addArrangedSubview(tagsStrip)
            introContentStack.setCustomSpacing(10, after: tagsStrip)
        }

        // 7. Compact Live Layout Switcher (live mode only)
        if isLiveMode {
            let track = UIView()
            track.backgroundColor = PlayerPalette.wellBg
            track.applyContinuousCorners(10)
            track.translatesAutoresizingMaskIntoConstraints = false
            track.heightAnchor.constraint(equalToConstant: 38).isActive = true

            let segStack = UIStackView()
            segStack.axis = .horizontal
            segStack.distribution = .fillEqually
            segStack.spacing = 3
            segStack.translatesAutoresizingMaskIntoConstraints = false
            track.addSubview(segStack)

            NSLayoutConstraint.activate([
                segStack.topAnchor.constraint(equalTo: track.topAnchor, constant: 3),
                segStack.bottomAnchor.constraint(equalTo: track.bottomAnchor, constant: -3),
                segStack.leadingAnchor.constraint(equalTo: track.leadingAnchor, constant: 3),
                segStack.trailingAnchor.constraint(equalTo: track.trailingAnchor, constant: -3),
            ])

            for (idx, option) in LiveGridLayout.allCases.enumerated() {
                let selected = option == liveLayout
                let btn = UIButton(type: .system)
                var cfg = UIButton.Configuration.filled()
                cfg.baseBackgroundColor = selected ? Theme.positive.withAlphaComponent(0.18) : .clear
                cfg.baseForegroundColor = selected ? Theme.positive : Theme.textSecondary
                cfg.cornerStyle = .fixed
                cfg.background.cornerRadius = 7
                cfg.contentInsets = .zero
                cfg.attributedTitle = AttributedString(
                    option.rawValue,
                    attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 12.5, weight: selected ? .semibold : .medium)])
                )
                btn.configuration = cfg
                btn.applyContinuousCorners(7)
                btn.tag = idx
                btn.addTarget(self, action: #selector(didSelectLiveLayoutButton(_:)), for: .touchUpInside)
                segStack.addArrangedSubview(btn)
            }

            introContentStack.addArrangedSubview(track)
        }

        // 8. Season Strip (multi-season series: Renren, Dongpian, TVBox)
        if !isLiveMode && detail.seasons.count > 1 {
            let seasonStrip = makeSeasonStrip()
            introContentStack.addArrangedSubview(seasonStrip)
            introContentStack.setCustomSpacing(10, after: seasonStrip)
        }

        // 9. Multi-Route Quick Switcher (TVBox / Dongpian multi-source routes)
        let playableRoutes = routeOptions.filter { $0.id != "season" }
        if !isLiveMode && playableRoutes.count > 1 {
            let routeBlock = makeInlineRoutesStrip(routes: playableRoutes)
            introContentStack.addArrangedSubview(routeBlock)
            introContentStack.setCustomSpacing(10, after: routeBlock)
        }

        // 10. Compact Episode Strip (non-live, multi-episode only)
        if !isLiveMode && currentEpisodes.count > 1 {
            let epBlock = UIStackView()
            epBlock.axis = .vertical
            epBlock.spacing = 8

            let epHeader = UIStackView()
            epHeader.axis = .horizontal
            epHeader.alignment = .center
            epHeader.spacing = 8

            let title = UILabel()
            title.text = "选集"
            title.font = .systemFont(ofSize: 14.5, weight: .semibold)
            title.textColor = Theme.textPrimary

            let countLabel = UILabel()
            countLabel.text = offlineDownload == nil ? "共 \(currentEpisodes.count) 集" : "已下载 \(currentEpisodes.count) 集"
            countLabel.font = Theme.Font.tabularMeta(size: 12, weight: .regular)
            countLabel.textColor = Theme.textTertiary

            var allCfg = UIButton.Configuration.plain()
            allCfg.baseForegroundColor = Theme.textSecondary
            allCfg.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 0)
            allCfg.attributedTitle = AttributedString(
                "全部 ›",
                attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 13, weight: .regular)])
            )
            let allBtn = UIButton(type: .system)
            allBtn.configuration = allCfg
            allBtn.addTarget(self, action: #selector(didTapEpisodesSheet), for: .touchUpInside)

            epHeader.addArrangedSubview(title)
            epHeader.addArrangedSubview(countLabel)
            epHeader.addArrangedSubview(UIView())
            epHeader.addArrangedSubview(allBtn)
            epBlock.addArrangedSubview(epHeader)

            let epScroll = UIScrollView()
            epScroll.showsHorizontalScrollIndicator = false
            epScroll.translatesAutoresizingMaskIntoConstraints = false
            epScroll.heightAnchor.constraint(equalToConstant: 34).isActive = true
            attachSlideBackRequirement(to: epScroll)

            let epStack = UIStackView()
            epStack.axis = .horizontal
            epStack.spacing = 8
            epStack.translatesAutoresizingMaskIntoConstraints = false
            epScroll.addSubview(epStack)
            NSLayoutConstraint.activate([
                epStack.topAnchor.constraint(equalTo: epScroll.contentLayoutGuide.topAnchor),
                epStack.bottomAnchor.constraint(equalTo: epScroll.contentLayoutGuide.bottomAnchor),
                epStack.leadingAnchor.constraint(equalTo: epScroll.contentLayoutGuide.leadingAnchor),
                epStack.trailingAnchor.constraint(equalTo: epScroll.contentLayoutGuide.trailingAnchor),
                epStack.heightAnchor.constraint(equalTo: epScroll.frameLayoutGuide.heightAnchor),
            ])

            var selectedEpisodeBtn: UIButton?
            for ep in currentEpisodes.prefix(24) {
                let selected = ep.index == episodeIndex
                let btn = UIButton(type: .system)
                var cfg = UIButton.Configuration.filled()
                cfg.baseBackgroundColor = selected ? accentColor.withAlphaComponent(0.14) : PlayerPalette.wellBg
                cfg.baseForegroundColor = selected ? accentColor : Theme.textPrimary
                cfg.cornerStyle = .fixed
                cfg.background.cornerRadius = 8
                cfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12)
                cfg.attributedTitle = AttributedString(
                    ep.title,
                    attributes: AttributeContainer([.font: Theme.Font.tabularMeta(size: 13, weight: selected ? .semibold : .regular)])
                )
                btn.configuration = cfg
                btn.applyContinuousCorners(8)
                btn.tag = ep.index
                btn.addTarget(self, action: #selector(didTapInlineEpisode(_:)), for: .touchUpInside)
                epStack.addArrangedSubview(btn)
                if selected { selectedEpisodeBtn = btn }
            }
            epBlock.addArrangedSubview(epScroll)
            if let targetBtn = selectedEpisodeBtn, episodeIndex > 0 {
                DispatchQueue.main.async { [weak epScroll, weak targetBtn] in
                    guard let scroll = epScroll, let btn = targetBtn else { return }
                    scroll.layoutIfNeeded()
                    let maxX = max(0, scroll.contentSize.width - scroll.bounds.width)
                    guard maxX > 0 else { return }
                    let desiredX = min(maxX, max(0, btn.frame.midX - scroll.bounds.width * 0.5))
                    scroll.setContentOffset(CGPoint(x: desiredX, y: 0), animated: false)
                }
            }

            introContentStack.addArrangedSubview(epBlock)
            introContentStack.setCustomSpacing(10, after: epBlock)
        }

        // 11. Official Bilibili-style Related Videos Feed (16:10 cover + 3-line metadata, up to 20 items)
        if !detail.related.isEmpty {
            let divider = makeAdaptiveHairline()
            introContentStack.addArrangedSubview(divider)
            introContentStack.setCustomSpacing(4, after: divider)

            let relBlock = UIStackView()
            relBlock.axis = .vertical
            relBlock.spacing = 0

            let items = Array(detail.related.prefix(20))
            for (idx, item) in items.enumerated() {
                let row = makeRelatedVideoRow(item: item, index: idx)
                relBlock.addArrangedSubview(row)
                if idx < items.count - 1 {
                    relBlock.addArrangedSubview(makeAdaptiveHairline())
                }
            }

            introContentStack.addArrangedSubview(relBlock)
        }
    }

    private func makeCreatorHeaderRow() -> UIView {
        let authorBar = UIStackView()
        authorBar.axis = .horizontal
        authorBar.alignment = .center
        authorBar.spacing = 12

        let authorControl = PlayerPressControl()
        authorControl.backgroundColor = .clear
        authorControl.setContentHuggingPriority(.defaultLow, for: .horizontal)
        authorControl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        authorControl.addTarget(self, action: #selector(didTapCreatorRow), for: .touchUpInside)

        let displayName = liveRoom.flatMap { $0.author.isEmpty ? nil : $0.author } ?? (card.author.isEmpty ? (detail.studioName.isEmpty ? card.source.label : detail.studioName) : card.author)
        let avatar = AvatarBadgeView()
        avatar.isUserInteractionEnabled = false
        avatar.configure(
            name: displayName,
            mood: card.artworkMood,
            fontSize: 14,
            avatarURL: session?.authorAvatarURL ?? detail.card.authorAvatarURL ?? card.authorAvatarURL
        )
        avatar.translatesAutoresizingMaskIntoConstraints = false

        let nameLabel = UILabel()
        nameLabel.text = displayName
        nameLabel.font = .systemFont(ofSize: 14.5, weight: .semibold)
        let isAuthorHighlighted = card.source == .bili || detail.card.extra["authorVip"]?.boolValue == true
        nameLabel.textColor = isAuthorHighlighted ? accentColor : Theme.textPrimary
        nameLabel.numberOfLines = 1
        nameLabel.isUserInteractionEnabled = false
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        let fansText = extraString("authorFans")
        let videosText = extraString("authorVideos")
        let authorMetaText: String
        if !fansText.isEmpty || !videosText.isEmpty {
            authorMetaText = [fansText, videosText].filter { !$0.isEmpty }.joined(separator: "  ")
        } else if isLiveMode {
            authorMetaText = [liveRoomNumber.isEmpty ? "" : "房间号 \(liveRoomNumber)", card.categoryTag, card.viewerCountText].filter { !$0.isEmpty }.joined(separator: " · ")
        } else {
            authorMetaText = detail.seriesMeta
        }

        let metaLabel = UILabel()
        metaLabel.text = authorMetaText
        metaLabel.font = Theme.Font.tabularMeta(size: 12, weight: .regular)
        metaLabel.textColor = Theme.textTertiary
        metaLabel.numberOfLines = 1
        metaLabel.isHidden = authorMetaText.isEmpty
        metaLabel.isUserInteractionEnabled = false
        metaLabel.translatesAutoresizingMaskIntoConstraints = false

        authorControl.addSubview(avatar)
        authorControl.addSubview(nameLabel)
        authorControl.addSubview(metaLabel)

        var authorConstraints: [NSLayoutConstraint] = [
            authorControl.heightAnchor.constraint(greaterThanOrEqualToConstant: 40),
            avatar.leadingAnchor.constraint(equalTo: authorControl.leadingAnchor),
            avatar.centerYAnchor.constraint(equalTo: authorControl.centerYAnchor),
            avatar.widthAnchor.constraint(equalToConstant: 38),
            avatar.heightAnchor.constraint(equalToConstant: 38),

            nameLabel.leadingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: 10),
            nameLabel.trailingAnchor.constraint(lessThanOrEqualTo: authorControl.trailingAnchor),
        ]
        if authorMetaText.isEmpty {
            authorConstraints.append(nameLabel.centerYAnchor.constraint(equalTo: avatar.centerYAnchor))
        } else {
            authorConstraints.append(contentsOf: [
                nameLabel.topAnchor.constraint(equalTo: avatar.topAnchor, constant: 1),
                metaLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
                metaLabel.bottomAnchor.constraint(equalTo: avatar.bottomAnchor, constant: -1),
                metaLabel.trailingAnchor.constraint(lessThanOrEqualTo: authorControl.trailingAnchor),
            ])
        }
        NSLayoutConstraint.activate(authorConstraints)

        let followed = isFollowingAuthor
        let followButton = UIButton(type: .system)
        var followCfg = UIButton.Configuration.filled()
        followCfg.baseBackgroundColor = followed ? PlayerPalette.wellBg : accentColor
        followCfg.baseForegroundColor = followed ? Theme.textSecondary : Theme.accentOnFillInk(for: card.source)
        followCfg.cornerStyle = .capsule
        followCfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14)
        followCfg.attributedTitle = AttributedString(
            followed ? "已关注" : "+ 关注",
            attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 12.5, weight: followed ? .medium : .semibold)])
        )
        followButton.configuration = followCfg
        followButton.setContentHuggingPriority(.required, for: .horizontal)
        followButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        followButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            followButton.heightAnchor.constraint(equalToConstant: 30),
            followButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 72),
        ])
        followButton.addTarget(self, action: #selector(didTapFollowAuthor), for: .touchUpInside)

        authorBar.addArrangedSubview(authorControl)
        if offers(.follow) { authorBar.addArrangedSubview(followButton) }
        return authorBar
    }

    private func makeCinemaHeaderRow() -> UIView {
        let row = UIStackView()
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 12

        let infoControl = PlayerPressControl()
        infoControl.backgroundColor = .clear
        infoControl.setContentHuggingPriority(.defaultLow, for: .horizontal)
        infoControl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        infoControl.addTarget(self, action: #selector(didTapToggleDescription), for: .touchUpInside)

        let poster = MediaArtworkView()
        poster.isUserInteractionEnabled = false
        poster.applyContinuousCorners(8)
        poster.configure(
            mood: card.artworkMood,
            monogram: card.artworkMonogram,
            showBottomScrim: false,
            coverURL: detail.card.coverURL ?? card.coverURL
        )
        poster.translatesAutoresizingMaskIntoConstraints = false

        let primaryText: String
        if !card.author.isEmpty {
            primaryText = "\(card.source.label) · 导演 \(card.author)"
        } else if !detail.actors.isEmpty {
            primaryText = "\(card.source.label) · \(detail.actors.prefix(2).joined(separator: " / "))"
        } else {
            primaryText = detail.studioName.isEmpty ? card.source.label : detail.studioName
        }

        let titleLbl = UILabel()
        titleLbl.text = primaryText
        titleLbl.font = .systemFont(ofSize: 14, weight: .semibold)
        titleLbl.textColor = Theme.textPrimary
        titleLbl.numberOfLines = 1
        titleLbl.lineBreakMode = .byTruncatingTail
        titleLbl.isUserInteractionEnabled = false
        titleLbl.translatesAutoresizingMaskIntoConstraints = false

        var subParts: [String] = []
        if !card.categoryTag.isEmpty { subParts.append(card.categoryTag) }
        if !detail.area.isEmpty { subParts.append(detail.area) }
        if !detail.year.isEmpty { subParts.append(detail.year) }
        if detail.seasons.count > 1 {
            subParts.append("更新至 \(detail.seasons.count) 季")
        } else if currentEpisodes.count > 1 {
            subParts.append("全 \(currentEpisodes.count) 集")
        } else if !card.formattedDuration.isEmpty {
            subParts.append(card.formattedDuration)
        }
        var seen = Set<String>()
        let metaText = subParts.filter { !$0.isEmpty && seen.insert($0).inserted }.joined(separator: " · ")

        let metaLbl = UILabel()
        metaLbl.text = metaText
        metaLbl.font = Theme.Font.tabularMeta(size: 12, weight: .regular)
        metaLbl.textColor = Theme.textTertiary
        metaLbl.numberOfLines = 1
        metaLbl.isHidden = metaText.isEmpty
        metaLbl.isUserInteractionEnabled = false
        metaLbl.translatesAutoresizingMaskIntoConstraints = false

        infoControl.addSubview(poster)
        infoControl.addSubview(titleLbl)
        infoControl.addSubview(metaLbl)

        var constraints: [NSLayoutConstraint] = [
            infoControl.heightAnchor.constraint(greaterThanOrEqualToConstant: 40),
            poster.leadingAnchor.constraint(equalTo: infoControl.leadingAnchor),
            poster.centerYAnchor.constraint(equalTo: infoControl.centerYAnchor),
            poster.widthAnchor.constraint(equalToConstant: 36),
            poster.heightAnchor.constraint(equalToConstant: 36),

            titleLbl.leadingAnchor.constraint(equalTo: poster.trailingAnchor, constant: 10),
            titleLbl.trailingAnchor.constraint(lessThanOrEqualTo: infoControl.trailingAnchor),
        ]
        if metaText.isEmpty {
            constraints.append(titleLbl.centerYAnchor.constraint(equalTo: poster.centerYAnchor))
        } else {
            constraints.append(contentsOf: [
                titleLbl.topAnchor.constraint(equalTo: poster.topAnchor, constant: 1),
                metaLbl.leadingAnchor.constraint(equalTo: titleLbl.leadingAnchor),
                metaLbl.bottomAnchor.constraint(equalTo: poster.bottomAnchor, constant: -1),
                metaLbl.trailingAnchor.constraint(lessThanOrEqualTo: infoControl.trailingAnchor),
            ])
        }
        NSLayoutConstraint.activate(constraints)

        let collected = isCollectedNow
        let isSeries = currentEpisodes.count > 1
        let trackButton = UIButton(type: .system)
        var trackCfg = UIButton.Configuration.filled()
        trackCfg.baseBackgroundColor = collected ? PlayerPalette.wellBg : accentColor
        trackCfg.baseForegroundColor = collected ? Theme.textSecondary : Theme.accentOnFillInk(for: card.source)
        trackCfg.cornerStyle = .capsule
        trackCfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14)
        trackCfg.attributedTitle = AttributedString(
            collected ? (isSeries ? "已追剧" : "已收藏") : (isSeries ? "+ 追剧" : "+ 收藏"),
            attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 12.5, weight: collected ? .medium : .semibold)])
        )
        trackButton.configuration = trackCfg
        trackButton.setContentHuggingPriority(.required, for: .horizontal)
        trackButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        trackButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            trackButton.heightAnchor.constraint(equalToConstant: 30),
            trackButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 72),
        ])
        trackButton.addTarget(self, action: #selector(didTapCollectAction), for: .touchUpInside)

        row.addArrangedSubview(infoControl)
        row.addArrangedSubview(trackButton)
        return row
    }

    private func makeChaptersStrip(chapters: [ChapterMarkerItem]) -> UIView {
        let block = UIStackView()
        block.axis = .vertical
        block.spacing = 6

        let header = UILabel()
        header.text = "章节 · 共 \(chapters.count) 段"
        header.font = .systemFont(ofSize: 13, weight: .semibold)
        header.textColor = Theme.textSecondary
        block.addArrangedSubview(header)

        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(equalToConstant: 32).isActive = true
        attachSlideBackRequirement(to: scroll)

        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            stack.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
        ])

        let now = currentSeconds
        for (idx, chapter) in chapters.prefix(24).enumerated() {
            let active = now >= chapter.startSec && (chapter.endSec <= chapter.startSec || now < chapter.endSec)
            let btn = UIButton(type: .system)
            var cfg = UIButton.Configuration.filled()
            cfg.baseBackgroundColor = active ? accentColor.withAlphaComponent(0.14) : PlayerPalette.wellBg
            cfg.baseForegroundColor = active ? accentColor : Theme.textPrimary
            cfg.cornerStyle = .fixed
            cfg.background.cornerRadius = 8
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 10)
            cfg.attributedTitle = AttributedString(
                "\(MediaFormat.clock(chapter.startSec))  \(chapter.title)",
                attributes: AttributeContainer([.font: Theme.Font.tabularMeta(size: 12, weight: active ? .semibold : .regular)])
            )
            btn.configuration = cfg
            btn.applyContinuousCorners(8)
            btn.tag = idx
            btn.addTarget(self, action: #selector(didTapChapterChip(_:)), for: .touchUpInside)
            stack.addArrangedSubview(btn)
        }
        block.addArrangedSubview(scroll)
        return block
    }

    private func makeInlineRoutesStrip(routes: [MediaRoute]) -> UIView {
        let block = UIStackView()
        block.axis = .vertical
        block.spacing = 6

        let header = UILabel()
        header.text = "播放线路"
        header.font = .systemFont(ofSize: 13.5, weight: .semibold)
        header.textColor = Theme.textPrimary
        block.addArrangedSubview(header)

        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(equalToConstant: 32).isActive = true
        attachSlideBackRequirement(to: scroll)

        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            stack.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
        ])

        for (idx, route) in routes.enumerated() {
            let selected = idx == playingRouteIndex
            let label = route.qualityHint.isEmpty ? route.name : "\(route.name) · \(route.qualityHint)"
            let btn = UIButton(type: .system)
            var cfg = UIButton.Configuration.filled()
            cfg.baseBackgroundColor = selected ? accentColor.withAlphaComponent(0.14) : PlayerPalette.wellBg
            cfg.baseForegroundColor = selected ? accentColor : Theme.textSecondary
            cfg.cornerStyle = .capsule
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12)
            cfg.attributedTitle = AttributedString(
                label,
                attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 12.5, weight: selected ? .semibold : .regular)])
            )
            btn.configuration = cfg
            btn.tag = idx
            btn.addTarget(self, action: #selector(didTapInlineRoute(_:)), for: .touchUpInside)
            stack.addArrangedSubview(btn)
        }
        block.addArrangedSubview(scroll)
        return block
    }

    private func makeScoreMiniStatView(score: String) -> UIView {
        let clean = score.trimmingCharacters(in: .whitespacesAndNewlines)
        let isHeat = clean.contains("热度")
        let icon = UIImageView(image: UIImage(
            systemName: isHeat ? "flame.fill" : "star.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
        ))
        icon.tintColor = UIColor(hex: 0xF59E0B)
        icon.setContentHuggingPriority(.required, for: .horizontal)

        let label = UILabel()
        label.text = (isHeat || clean.hasSuffix("分")) ? clean : "\(clean)分"
        label.font = Theme.Font.tabularMeta(size: 12, weight: .semibold)
        label.textColor = traitCollection.userInterfaceStyle == .dark ? UIColor(hex: 0xFBBF24) : UIColor(hex: 0xB45309)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)

        let stack = UIStackView(arrangedSubviews: [icon, label])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 3
        stack.isUserInteractionEnabled = false
        return stack
    }

    private func makeCollectionBar(route: MediaRoute) -> UIControl {
        let control = PlayerPressControl()
        control.backgroundColor = PlayerPalette.wellBg
        control.applyContinuousCorners(8)
        control.translatesAutoresizingMaskIntoConstraints = false
        control.heightAnchor.constraint(equalToConstant: 42).isActive = true
        control.addTarget(self, action: #selector(didTapCollectionBar), for: .touchUpInside)

        let rawTitle = extraString("seasonTitle")
        let displayTitle: String
        if !rawTitle.isEmpty {
            displayTitle = "合集 · \(rawTitle)"
        } else {
            displayTitle = route.name.replacingOccurrences(of: "合集·", with: "合集 · ")
        }

        let titleLabel = UILabel()
        titleLabel.text = displayTitle
        titleLabel.font = .systemFont(ofSize: 13.5, weight: .medium)
        titleLabel.textColor = Theme.textPrimary
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.isUserInteractionEnabled = false
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        let currentPos = seasonPosition + 1
        let icon = UIImageView(image: UIImage(
            systemName: "chart.bar.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .medium)
        ))
        icon.tintColor = Theme.textTertiary
        icon.isUserInteractionEnabled = false

        let indexLabel = UILabel()
        indexLabel.text = "\(currentPos)/\(route.episodes.count)"
        indexLabel.font = Theme.Font.tabularMeta(size: 12, weight: .regular)
        indexLabel.textColor = Theme.textSecondary
        indexLabel.isUserInteractionEnabled = false

        let arrow = UIImageView(image: UIImage(
            systemName: "chevron.right",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        ))
        arrow.tintColor = Theme.textTertiary
        arrow.isUserInteractionEnabled = false

        let rightStack = UIStackView(arrangedSubviews: [icon, indexLabel, arrow])
        rightStack.axis = .horizontal
        rightStack.alignment = .center
        rightStack.spacing = 4
        rightStack.isUserInteractionEnabled = false
        rightStack.setContentHuggingPriority(.required, for: .horizontal)
        rightStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        rightStack.translatesAutoresizingMaskIntoConstraints = false

        control.addSubview(titleLabel)
        control.addSubview(rightStack)

        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: control.leadingAnchor, constant: 12),
            titleLabel.centerYAnchor.constraint(equalTo: control.centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: rightStack.leadingAnchor, constant: -10),

            rightStack.trailingAnchor.constraint(equalTo: control.trailingAnchor, constant: -12),
            rightStack.centerYAnchor.constraint(equalTo: control.centerYAnchor),
        ])
        return control
    }

    private func makeTagChipsStrip(tags: [String]) -> UIView {
        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(equalToConstant: 28).isActive = true
        attachSlideBackRequirement(to: scroll)

        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            stack.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
        ])

        for tag in tags {
            let pill = UIView()
            pill.backgroundColor = PlayerPalette.wellBg
            pill.applyContinuousCorners(14)

            let icon = UIImageView(image: UIImage(
                systemName: "number",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
            ))
            icon.tintColor = Theme.textTertiary

            let label = UILabel()
            label.text = tag
            label.font = .systemFont(ofSize: 12, weight: .regular)
            label.textColor = Theme.textSecondary

            let inner = UIStackView(arrangedSubviews: [icon, label])
            inner.axis = .horizontal
            inner.alignment = .center
            inner.spacing = 4
            inner.translatesAutoresizingMaskIntoConstraints = false
            pill.addSubview(inner)
            NSLayoutConstraint.activate([
                inner.topAnchor.constraint(equalTo: pill.topAnchor),
                inner.bottomAnchor.constraint(equalTo: pill.bottomAnchor),
                inner.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 10),
                inner.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -10),
            ])
            stack.addArrangedSubview(pill)
        }
        return scroll
    }

    private func makeRelatedVideoRow(item: MediaCard, index: Int) -> UIControl {
        let row = PlayerPressControl()
        row.backgroundColor = .clear
        row.tag = index
        row.addTarget(self, action: #selector(didTapRelatedCard(_:)), for: .touchUpInside)

        let thumb = MediaArtworkView()
        thumb.isUserInteractionEnabled = false
        thumb.applyContinuousCorners(6)
        thumb.configure(
            mood: item.artworkMood,
            monogram: item.artworkMonogram,
            bottomRightText: item.durationSec > 0 ? item.formattedDuration : nil,
            coverURL: item.coverURL
        )
        thumb.translatesAutoresizingMaskIntoConstraints = false

        let title = UILabel()
        title.text = item.title
        title.font = .systemFont(ofSize: 14.5, weight: .regular)
        title.textColor = Theme.textPrimary
        title.numberOfLines = 2
        title.lineBreakMode = .byTruncatingTail
        title.isUserInteractionEnabled = false
        title.translatesAutoresizingMaskIntoConstraints = false

        let authorRow = UIStackView()
        authorRow.axis = .horizontal
        authorRow.alignment = .center
        authorRow.spacing = 5
        authorRow.isUserInteractionEnabled = false

        if !item.badge.isEmpty {
            let tagLbl = PlayerPaddedBadgeLabel()
            tagLbl.text = item.badge
            tagLbl.font = .systemFont(ofSize: 10, weight: .medium)
            tagLbl.textColor = PlayerPalette.warmBadgeInk
            tagLbl.backgroundColor = PlayerPalette.warmBadgeBg
            tagLbl.setContentHuggingPriority(.required, for: .horizontal)
            tagLbl.setContentCompressionResistancePriority(.required, for: .horizontal)
            authorRow.addArrangedSubview(tagLbl)
        } else if !item.author.isEmpty {
            let upIcon = UIImageView(image: UIImage(
                systemName: "person.crop.square",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 10.5, weight: .regular)
            ))
            upIcon.tintColor = Theme.textTertiary
            upIcon.setContentHuggingPriority(.required, for: .horizontal)
            authorRow.addArrangedSubview(upIcon)
        }

        let authorLbl = UILabel()
        authorLbl.text = item.author
        authorLbl.font = .systemFont(ofSize: 12, weight: .regular)
        authorLbl.textColor = Theme.textSecondary
        authorLbl.lineBreakMode = .byTruncatingTail
        authorLbl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        authorRow.addArrangedSubview(authorLbl)
        authorRow.addArrangedSubview(UIView())

        let statsRow = UIStackView()
        statsRow.axis = .horizontal
        statsRow.alignment = .center
        statsRow.spacing = 12
        statsRow.isUserInteractionEnabled = false

        let relViews = item.extra["viewCount"]?.stringValue ?? item.viewerCountText
        let relDanmaku = item.extra["danmakuCount"]?.stringValue ?? ""
        if !item.score.isEmpty {
            statsRow.addArrangedSubview(makeScoreMiniStatView(score: item.score))
        }
        if !relViews.isEmpty {
            statsRow.addArrangedSubview(makeMiniStatView(symbol: "play.rectangle", text: relViews, fontSize: 11.5))
        }
        if !relDanmaku.isEmpty {
            statsRow.addArrangedSubview(makeMiniStatView(symbol: "text.bubble", text: relDanmaku, fontSize: 11.5))
        }
        let fallbackText = [item.publishedText, item.subtitle].first { !$0.isEmpty } ?? ""
        if relViews.isEmpty && relDanmaku.isEmpty && !fallbackText.isEmpty {
            let fallback = UILabel()
            fallback.text = fallbackText
            fallback.font = Theme.Font.tabularMeta(size: 11.5, weight: .regular)
            fallback.textColor = Theme.textTertiary
            fallback.lineBreakMode = .byTruncatingTail
            statsRow.addArrangedSubview(fallback)
        }
        statsRow.addArrangedSubview(UIView())

        let bottomMeta = UIStackView(arrangedSubviews: [authorRow, statsRow])
        bottomMeta.axis = .vertical
        bottomMeta.spacing = 4
        bottomMeta.isUserInteractionEnabled = false
        bottomMeta.translatesAutoresizingMaskIntoConstraints = false
        statsRow.isHidden = item.score.isEmpty && relViews.isEmpty && relDanmaku.isEmpty && fallbackText.isEmpty

        row.addSubview(thumb)
        row.addSubview(title)
        row.addSubview(bottomMeta)

        NSLayoutConstraint.activate([
            row.heightAnchor.constraint(equalToConstant: 106),

            thumb.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            thumb.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            thumb.widthAnchor.constraint(equalToConstant: 140),
            thumb.heightAnchor.constraint(equalToConstant: 86),

            title.topAnchor.constraint(equalTo: thumb.topAnchor, constant: 1),
            title.leadingAnchor.constraint(equalTo: thumb.trailingAnchor, constant: 12),
            title.trailingAnchor.constraint(equalTo: row.trailingAnchor),

            bottomMeta.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            bottomMeta.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            bottomMeta.bottomAnchor.constraint(equalTo: thumb.bottomAnchor, constant: -1),
        ])
        return row
    }

    private func makeMiniStatView(symbol: String, text: String, fontSize: CGFloat = 12) -> UIView {
        let icon = UIImageView(image: UIImage(
            systemName: symbol,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: fontSize - 1.5, weight: .regular)
        ))
        icon.tintColor = Theme.textTertiary
        icon.setContentHuggingPriority(.required, for: .horizontal)

        let label = UILabel()
        label.text = text
        label.font = Theme.Font.tabularMeta(size: fontSize, weight: .regular)
        label.textColor = Theme.textTertiary
        label.setContentCompressionResistancePriority(.required, for: .horizontal)

        let stack = UIStackView(arrangedSubviews: [icon, label])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 3
        stack.isUserInteractionEnabled = false
        return stack
    }

    private func buildCommentsTab() {
        if isLiveMode {
            buildLiveChatTab()
            return
        }
        if activeTabIndex == 1 {
            loadCommentsIfNeeded()
        }

        // 1. Official Bilibili Sort Header: 热门评论   ≡ 按热度
        let headerRow = UIStackView()
        headerRow.axis = .horizontal
        headerRow.alignment = .center

        let heading = UILabel()
        heading.text = commentSortNewest ? "最新评论" : "热门评论"
        heading.font = .systemFont(ofSize: 14, weight: .semibold)
        heading.textColor = Theme.textPrimary

        let sortBtn = UIButton(type: .system)
        var sortCfg = UIButton.Configuration.plain()
        sortCfg.image = UIImage(
            systemName: "line.3.horizontal.decrease",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        )
        sortCfg.imagePadding = 4
        sortCfg.baseForegroundColor = Theme.textSecondary
        sortCfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 0)
        sortCfg.attributedTitle = AttributedString(
            commentSortNewest ? "按时间" : "按热度",
            attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 12.5, weight: .regular)])
        )
        sortBtn.configuration = sortCfg
        sortBtn.addTarget(self, action: #selector(didTapToggleCommentSort), for: .touchUpInside)

        headerRow.addArrangedSubview(heading)
        headerRow.addArrangedSubview(UIView())
        if AppSettings.translatedModes.contains(card.source) {
            let auto = AutoTranslateButton()
            auto.show(on: store.settings.autoTranslate, accent: accentColor)
            auto.addAction(UIAction { [weak self] _ in self?.toggleAutoTranslate() }, for: .touchUpInside)
            headerRow.addArrangedSubview(auto)
        }
        headerRow.addArrangedSubview(sortBtn)
        commentsContentStack.addArrangedSubview(headerRow)
        commentsContentStack.setCustomSpacing(2, after: headerRow)

        let listStack = UIStackView()
        listStack.axis = .vertical
        listStack.spacing = 0

        let items = displayedComments
        if items.isEmpty {
            let empty = UILabel()
            if let commentsError {
                empty.text = "评论加载失败：\(commentsError)"
                empty.numberOfLines = 2
            } else {
                empty.text = store.coreRepository == nil || commentsLoadedFor == card.id ? "还没有评论" : "评论加载中…"
            }
            empty.font = .systemFont(ofSize: 13.5, weight: .regular)
            empty.textColor = Theme.textTertiary
            empty.textAlignment = .center
            empty.heightAnchor.constraint(equalToConstant: 96).isActive = true
            listStack.addArrangedSubview(empty)
        }

        for item in items {
            listStack.addArrangedSubview(makeCommentRow(item: item))
        }

        if commentsHasMore {
            let footerBtn = UIButton(type: .system)
            var fCfg = UIButton.Configuration.plain()
            fCfg.baseForegroundColor = Theme.textSecondary
            fCfg.showsActivityIndicator = isLoadingComments
            fCfg.attributedTitle = AttributedString(
                isLoadingComments ? "正在加载更多评论…" : "加载更多评论",
                attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 13, weight: .regular)])
            )
            footerBtn.configuration = fCfg
            footerBtn.heightAnchor.constraint(equalToConstant: 44).isActive = true
            footerBtn.addTarget(self, action: #selector(didTapLoadMoreComments), for: .touchUpInside)
            listStack.addArrangedSubview(footerBtn)
        }

        commentsContentStack.addArrangedSubview(listStack)
    }

    /// 小红书's video notes and their comments follow its text size (#1450).
    private var textScale: CGFloat { store.settings.textScale(for: card.source) }

    /// What a comment's heart does: `like`, or say why it cannot (#2017); nil where it only counts.
    private func commentLikeAction(_ like: @escaping (LongPlayerViewController) -> Void) -> (() -> Void)? {
        if commentsCanLike { return { [weak self] in self.map(like) } }
        guard !commentsLikeHint.isEmpty else { return nil }
        return { [weak self] in
            guard let self else { return }
            ToastPresenter.show(self.commentsLikeHint, in: self)
        }
    }

    private func makeCommentRow(item: CommentItem) -> UIView {
        let canReply = showsInlineCommentCompose
        let row = CommentRowView(
            content: CommentContent(item), accent: accentColor,
            accentInk: Theme.accentOnFillInk(for: card.source), canReply: canReply, textScale: textScale
        )
        if canReply {
            row.onReply = { [weak self] in
                self?.setInlineReplyTarget(InlineReplyTarget(root: item, replyTo: nil))
            }
        }
        row.onLike = commentLikeAction { $0.toggleCommentLike(item.id) }
        autoTranslate(item.id, item.text, translatable: item.translatable)
        row.translation = commentTranslations.byId[item.id]
        row.onTranslate = { [weak self] in self?.toggleTranslation(item.id, text: item.text) }
        row.onOpenImage = { [weak self] index in self?.openCommentImages(item.imageURLs, at: index) }
        row.onOpenLink = { [weak self] url in self?.openCommentLink(url) }
        if !item.replies.isEmpty || item.replyCount > 0 {
            row.footerStack.addArrangedSubview(makeInlineRepliesSection(item))
        }
        commentRowViews[item.id] = row
        return row
    }

    /// Flat indented Douyin-style inline replies block directly under a comment's column:
    /// no heavy gray card container, matching `CommentsSheetController` (`── 展开 N 条回复 ∨` / `收起 ∧`).
    private func makeInlineRepliesSection(_ item: CommentItem) -> UIView {
        let total = max(item.replyCount, item.replies.count)
        let isExpanded = expandedReplyParents.contains(item.id)
        let isLoading = loadingRepliesForParent.contains(item.id)
        let canReply = showsInlineCommentCompose

        let wrapper = UIStackView()
        wrapper.axis = .vertical
        wrapper.alignment = .fill
        wrapper.spacing = 10

        let visibleReplies = isExpanded ? orderReplyRows(item.replies) : []
        if !visibleReplies.isEmpty {
            let repliesStack = UIStackView()
            repliesStack.axis = .vertical
            repliesStack.alignment = .fill
            repliesStack.spacing = 12
            let accentInk = Theme.accentOnFillInk(for: card.source)
            for row in visibleReplies {
                let reply = row.reply
                let replyRow = CommentRowView(
                    content: CommentContent(reply),
                    accent: accentColor,
                    accentInk: accentInk,
                    avatarSize: 22,
                    canReply: canReply,
                    compact: true,
                    textScale: textScale,
                    indent: CGFloat(min(max(row.depth, 0), 4)) * 12
                )
                if canReply {
                    replyRow.onReply = { [weak self] in
                        self?.setInlineReplyTarget(InlineReplyTarget(root: item, replyTo: reply))
                    }
                }
                replyRow.onLike = commentLikeAction { $0.toggleReplyLike(parentId: item.id, replyId: reply.id) }
                autoTranslate(reply.id, reply.text, translatable: reply.translatable)
                replyRow.translation = commentTranslations.byId[reply.id]
                replyRow.onTranslate = { [weak self] in self?.toggleTranslation(reply.id, text: reply.text) }
                replyRow.onOpenImage = { [weak self] index in
                    self?.openCommentImages(reply.imageURLs, at: index)
                }
                replyRow.onOpenLink = { [weak self] url in
                    self?.openCommentLink(url)
                }
                replyRowViews[reply.id] = replyRow
                repliesStack.addArrangedSubview(replyRow)
            }
            wrapper.addArrangedSubview(repliesStack)
        } else if isExpanded && !isLoading {
            let emptyLabel = UILabel()
            if let err = replyErrorByParent[item.id] {
                emptyLabel.text = "回复加载失败：\(err)"
                emptyLabel.numberOfLines = 2
            } else {
                emptyLabel.text = "还没有回复"
            }
            emptyLabel.font = .systemFont(ofSize: 12.5, weight: .regular)
            emptyLabel.textColor = Theme.textTertiary
            wrapper.addArrangedSubview(emptyLabel)
        }

        let serverMore = store.coreRepository != nil
            && (replyHasMoreByParent[item.id] ?? (item.replyCount > item.replies.count))
        let canExpandMore = !isExpanded || serverMore || replyErrorByParent[item.id] != nil
        let showExpand = canExpandMore || isLoading
        let showCollapse = isExpanded && !isLoading

        if showExpand || showCollapse {
            let controlsRow = UIStackView()
            controlsRow.axis = .horizontal
            controlsRow.alignment = .center
            controlsRow.spacing = 8

            let expandLine = UIView()
            expandLine.backgroundColor = Theme.textTertiary.withAlphaComponent(0.35)
            expandLine.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                expandLine.widthAnchor.constraint(equalToConstant: 18),
                expandLine.heightAnchor.constraint(equalToConstant: 1),
            ])
            controlsRow.addArrangedSubview(expandLine)

            if showExpand {
                let expandBtn = UIButton(type: .custom)
                expandBtn.contentEdgeInsets = UIEdgeInsets(top: 4, left: 0, bottom: 4, right: 4)
                let label: String
                let symbol: String?
                if isLoading {
                    label = "加载回复中…"
                    symbol = nil
                } else if replyErrorByParent[item.id] != nil {
                    label = "加载失败，重试"
                    symbol = nil
                } else if !isExpanded && total > 0 {
                    label = "展开 \(total) 条回复"
                    symbol = "chevron.down"
                } else {
                    let remaining = max(0, total - visibleReplies.count)
                    label = remaining > 0 ? "展开更多 (\(remaining))" : "展开更多"
                    symbol = "chevron.down"
                }
                expandBtn.setAttributedTitle(makeDouyinChevronActionTitle(label, symbol: symbol), for: .normal)
                expandBtn.isEnabled = !isLoading
                expandBtn.addAction(UIAction { [weak self] _ in
                    guard let self else { return }
                    if !isExpanded {
                        self.expandReplies(for: item.id)
                    } else {
                        self.loadMoreReplies(for: item.id)
                    }
                }, for: .touchUpInside)
                controlsRow.addArrangedSubview(expandBtn)
                if showCollapse {
                    controlsRow.setCustomSpacing(16, after: expandBtn)
                }
            }

            if showCollapse {
                let collapseBtn = UIButton(type: .custom)
                collapseBtn.contentEdgeInsets = UIEdgeInsets(top: 4, left: 4, bottom: 4, right: 4)
                collapseBtn.setAttributedTitle(makeDouyinChevronActionTitle("收起", symbol: "chevron.up"), for: .normal)
                collapseBtn.addAction(UIAction { [weak self] _ in
                    self?.collapseReplies(for: item.id)
                }, for: .touchUpInside)
                controlsRow.addArrangedSubview(collapseBtn)
            }

            controlsRow.addArrangedSubview(UIView())
            wrapper.addArrangedSubview(controlsRow)
        }

        return wrapper
    }

    private func makeDouyinChevronActionTitle(_ text: String, symbol: String?) -> NSAttributedString {
        let ink = Theme.textSecondary.resolvedColor(with: traitCollection)
        let attr = NSMutableAttributedString(
            string: text,
            attributes: [
                .font: UIFont.systemFont(ofSize: 12.5, weight: .medium),
                .foregroundColor: ink,
            ]
        )
        if let symbol,
           let img = UIImage(
               systemName: symbol,
               withConfiguration: UIImage.SymbolConfiguration(pointSize: 9.5, weight: .semibold)
           )?.withTintColor(ink, renderingMode: .alwaysOriginal) {
            let attach = NSTextAttachment()
            attach.image = img
            attach.bounds = CGRect(x: 3, y: -0.5, width: 10, height: 6.5)
            attr.append(NSAttributedString(attachment: attach))
        }
        return attr
    }

    private func resetInlineReplyState() {
        expandedReplyParents.removeAll()
        fetchedRepliesParents.removeAll()
        replyCursorByParent.removeAll()
        replyHasMoreByParent.removeAll()
        loadingRepliesForParent.removeAll()
        replyErrorByParent.removeAll()
        replyRowViews.removeAll()
    }

    private func expandReplies(for parentId: String) {
        guard let item = comments.first(where: { $0.id == parentId }) else { return }
        expandedReplyParents.insert(parentId)
        replyErrorByParent.removeValue(forKey: parentId)
        let needsFetch = store.coreRepository != nil
            && !fetchedRepliesParents.contains(parentId)
            && (item.replies.isEmpty || item.replyCount > item.replies.count || replyHasMoreByParent[parentId] != false)
        if needsFetch {
            loadMoreReplies(for: parentId)
        } else {
            rebuildCommentsTab(preservingScroll: true)
        }
    }

    private func collapseReplies(for parentId: String) {
        let wasScrolledPastParent: Bool
        if let existingRow = commentRowViews[parentId], existingRow.window != nil {
            let parentMinY = existingRow.convert(existingRow.bounds, to: commentsScrollView).minY
            let visibleTop = commentsScrollView.contentOffset.y + commentsScrollView.adjustedContentInset.top
            wasScrolledPastParent = parentMinY < visibleTop + 4
        } else {
            wasScrolledPastParent = false
        }

        expandedReplyParents.remove(parentId)
        UIView.performWithoutAnimation {
            rebuildCommentsTab(preservingScroll: !wasScrolledPastParent)
            if wasScrolledPastParent {
                commentsScrollView.layoutIfNeeded()
                if let collapsedRow = commentRowViews[parentId] {
                    let rowMinY = collapsedRow.convert(collapsedRow.bounds, to: commentsScrollView).minY
                    let minOffsetY = -commentsScrollView.adjustedContentInset.top
                    let maxOffsetY = max(
                        minOffsetY,
                        commentsScrollView.contentSize.height + commentsScrollView.adjustedContentInset.bottom - commentsScrollView.bounds.height
                    )
                    let targetY = min(max(minOffsetY, rowMinY - commentsScrollView.adjustedContentInset.top - 4), maxOffsetY)
                    commentsScrollView.setContentOffset(CGPoint(x: 0, y: targetY), animated: false)
                }
            }
        }
    }

    private func loadMoreReplies(for parentId: String) {
        guard let repository = store.coreRepository, !loadingRepliesForParent.contains(parentId) else { return }
        loadingRepliesForParent.insert(parentId)
        replyErrorByParent.removeValue(forKey: parentId)
        rebuildCommentsTab(preservingScroll: true)
        let targetCard = card
        let cursor = replyCursorByParent[parentId] ?? ""
        Task { [weak self] in
            do {
                let page = try await repository.commentReplies(for: targetCard, parentId: parentId, cursor: cursor)
                guard let self, self.card == targetCard else { return }
                self.loadingRepliesForParent.remove(parentId)
                self.fetchedRepliesParents.insert(parentId)
                if let index = self.comments.firstIndex(where: { $0.id == parentId }) {
                    let known = Set(self.comments[index].replies.map(\.id))
                    let fresh = page.items.map(\.asReply).filter { !known.contains($0.id) }
                    self.comments[index].replies.append(contentsOf: fresh)
                    if page.totalCount > 0 {
                        self.comments[index].replyCount = max(page.totalCount, self.comments[index].replies.count)
                    }
                }
                self.replyCursorByParent[parentId] = page.nextCursor
                self.replyHasMoreByParent[parentId] = page.hasMore && !page.nextCursor.isEmpty
                self.replyErrorByParent.removeValue(forKey: parentId)
                self.rebuildCommentsTab(preservingScroll: true)
            } catch {
                guard let self, self.card == targetCard else { return }
                self.loadingRepliesForParent.remove(parentId)
                self.replyErrorByParent[parentId] = PlaybackEngine.message(for: error)
                self.rebuildCommentsTab(preservingScroll: true)
            }
        }
    }

    private func autoTranslate(_ id: String, _ text: String, translatable: Bool) {
        guard translatable, store.settings.autoTranslates(card.source) else { return }
        commentTranslations.want(id, text: text, source: card.source, repository: store.coreRepository)
    }

    private func toggleAutoTranslate() {
        store.settings.autoTranslate.toggle()
        commentTranslations.showAll(store.settings.autoTranslate)
        rebuildCommentsTab(preservingScroll: true)
        rebuildInfoTab()
    }

    private func toggleTranslation(_ id: String, text: String) {
        commentTranslations.toggle(id, text: text, source: card.source, repository: store.coreRepository)
    }

    private func toggleCommentLike(_ id: String) {
        guard let before = comments.first(where: { $0.id == id }) else { return }
        let liked = !before.liked
        setCommentLike(id, liked: liked, count: max(0, before.likeCount + (liked ? 1 : -1)))
        guard let repository = store.coreRepository else { return }
        let target = card
        Task { [weak self] in
            do {
                try await repository.likeComment(on: target, episodeId: nil, commentId: id, like: liked, reply: false)
            } catch {
                guard let self, self.card == target else { return }
                self.setCommentLike(id, liked: before.liked, count: before.likeCount)
                ToastPresenter.show(PlaybackEngine.interactionFailure(error, source: target.source), in: self)
            }
        }
    }

    private func setCommentLike(_ id: String, liked: Bool, count: Int) {
        guard let index = comments.firstIndex(where: { $0.id == id }) else { return }
        comments[index].liked = liked
        comments[index].likeCount = count
        commentRowViews[id]?.setLiked(liked, count: count)
    }

    private func toggleReplyLike(parentId: String, replyId: String) {
        guard let parentIndex = comments.firstIndex(where: { $0.id == parentId }),
              let replyIndex = comments[parentIndex].replies.firstIndex(where: { $0.id == replyId }) else { return }
        let before = comments[parentIndex].replies[replyIndex]
        let liked = !before.liked
        setReplyLike(parentId: parentId, replyId: replyId, liked: liked, count: max(0, before.likeCount + (liked ? 1 : -1)))
        guard let repository = store.coreRepository else { return }
        let target = card
        Task { [weak self] in
            do {
                try await repository.likeComment(on: target, episodeId: nil, commentId: replyId, like: liked, reply: true)
            } catch {
                guard let self, self.card == target else { return }
                self.setReplyLike(parentId: parentId, replyId: replyId, liked: before.liked, count: before.likeCount)
                ToastPresenter.show(PlaybackEngine.interactionFailure(error, source: target.source), in: self)
            }
        }
    }

    private func setReplyLike(parentId: String, replyId: String, liked: Bool, count: Int) {
        guard let parentIndex = comments.firstIndex(where: { $0.id == parentId }),
              let replyIndex = comments[parentIndex].replies.firstIndex(where: { $0.id == replyId }) else { return }
        comments[parentIndex].replies[replyIndex].liked = liked
        comments[parentIndex].replies[replyIndex].likeCount = count
        replyRowViews[replyId]?.setLiked(liked, count: count)
    }

    private func openCommentImages(_ urls: [URL], at index: Int) {
        guard !urls.isEmpty else { return }
        present(ImageGalleryViewController(urls: urls, startIndex: index), animated: true)
    }

    /// Links leave the app: a Bilibili link opens in its app when installed, else in Safari.
    private func openCommentLink(_ url: URL) {
        UIApplication.shared.open(url)
    }

    private func makeFilledActionItem(
        symbol: String? = nil,
        customImage: UIImage? = nil,
        caption: String,
        active: Bool,
        action: Selector
    ) -> UIControl {
        let control = PlayerPressControl()
        control.backgroundColor = .clear
        control.addTarget(self, action: action, for: .touchUpInside)
        control.translatesAutoresizingMaskIntoConstraints = false
        control.heightAnchor.constraint(equalToConstant: 50).isActive = true

        let iconImage: UIImage?
        if let customImage {
            iconImage = customImage.withRenderingMode(.alwaysTemplate)
        } else if let symbol {
            iconImage = UIImage(
                systemName: symbol,
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .regular)
            )
        } else {
            iconImage = nil
        }

        let iconView = UIImageView(image: iconImage)
        iconView.tintColor = active ? accentColor : PlayerPalette.actionIconIdle
        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        iconView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 21),
            iconView.heightAnchor.constraint(equalToConstant: 21),
        ])

        let label = UILabel()
        label.text = caption
        label.font = Theme.Font.tabularMeta(size: 11, weight: .regular)
        label.textColor = active ? accentColor : PlayerPalette.actionCaptionIdle
        label.textAlignment = .center
        label.isUserInteractionEnabled = false

        let stack = UIStackView(arrangedSubviews: [iconView, label])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 4.5
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        control.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: control.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: control.centerYAnchor),
        ])
        return control
    }

    private func makeBiliCoinIcon(size: CGFloat) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size))
        return renderer.image { ctx in
            let rect = CGRect(x: 1, y: 1, width: size - 2, height: size - 2)
            UIColor.black.setFill()
            ctx.cgContext.fillEllipse(in: rect)
            ctx.cgContext.setBlendMode(.clear)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: size * 0.56, weight: .bold),
                .foregroundColor: UIColor.black,
            ]
            let text = "币" as NSString
            let textSize = text.size(withAttributes: attrs)
            text.draw(
                at: CGPoint(x: (size - textSize.width) / 2, y: (size - textSize.height) / 2 - 0.5),
                withAttributes: attrs
            )
        }.withRenderingMode(.alwaysTemplate)
    }

    private func makeDanmakuBadgeIcon(enabled: Bool, accent: UIColor) -> UIImage {
        let size = CGSize(width: 20, height: 18)
        let strokeColor = (enabled ? Theme.textPrimary : Theme.textTertiary).resolvedColor(with: traitCollection)
        let accentResolved = accent.resolvedColor(with: traitCollection)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            let box = CGRect(x: 1, y: 2, width: 15, height: 14)
            let path = UIBezierPath(roundedRect: box, cornerRadius: 3.5)
            path.lineWidth = 1.4
            strokeColor.setStroke()
            path.stroke()

            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 9.5, weight: .semibold),
                .foregroundColor: strokeColor,
            ]
            let glyph = "弹" as NSString
            let gSize = glyph.size(withAttributes: attrs)
            glyph.draw(
                at: CGPoint(x: box.midX - gSize.width / 2, y: box.midY - gSize.height / 2 - 0.5),
                withAttributes: attrs
            )

            let dot = CGRect(x: 11.5, y: 10, width: 7.5, height: 7.5)
            (enabled ? accentResolved : Theme.textTertiary.resolvedColor(with: traitCollection)).setFill()
            UIBezierPath(ovalIn: dot).fill()

            let mark = UIBezierPath()
            if enabled {
                mark.move(to: CGPoint(x: dot.minX + 1.8, y: dot.midY))
                mark.addLine(to: CGPoint(x: dot.midX - 0.3, y: dot.maxY - 2.0))
                mark.addLine(to: CGPoint(x: dot.maxX - 1.6, y: dot.minY + 2.0))
            } else {
                mark.move(to: CGPoint(x: dot.minX + 2.1, y: dot.minY + 2.1))
                mark.addLine(to: CGPoint(x: dot.maxX - 2.1, y: dot.maxY - 2.1))
                mark.move(to: CGPoint(x: dot.maxX - 2.1, y: dot.minY + 2.1))
                mark.addLine(to: CGPoint(x: dot.minX + 2.1, y: dot.maxY - 2.1))
            }
            mark.lineWidth = 1.25
            mark.lineCapStyle = .round
            mark.lineJoinStyle = .round
            UIColor.white.setStroke()
            mark.stroke()
        }
    }

    private func makeInlineTagAttachment(text: String, accent: UIColor, includeFlame: Bool) -> NSTextAttachment {
        let resolved = accent.resolvedColor(with: traitCollection)
        let font = UIFont.systemFont(ofSize: 11, weight: .semibold)
        let prefix = includeFlame ? "🔥 " : ""
        let label = (prefix + text) as NSString
        let textSize = label.size(withAttributes: [.font: font])
        let size = CGSize(width: ceil(textSize.width) + 12, height: 19)
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { _ in
            resolved.withAlphaComponent(0.12).setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: size.height / 2).fill()
            label.draw(
                at: CGPoint(x: (size.width - textSize.width) / 2, y: (size.height - textSize.height) / 2),
                withAttributes: [.font: font, .foregroundColor: resolved]
            )
        }
        let att = NSTextAttachment(image: image)
        att.bounds = CGRect(x: 0, y: -3.5, width: size.width, height: size.height)
        return att
    }

    private func makeAdaptiveHairline() -> UIView {
        let line = UIView()
        line.backgroundColor = Theme.hairline
        line.translatesAutoresizingMaskIntoConstraints = false
        line.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
        return line
    }

    private func makeInsetHairline(leading: CGFloat) -> UIView {
        let container = UIView()
        let line = UIView()
        line.backgroundColor = Theme.hairline
        line.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(line)
        NSLayoutConstraint.activate([
            container.heightAnchor.constraint(equalToConstant: 0.5),
            line.topAnchor.constraint(equalTo: container.topAnchor),
            line.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            line.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: leading),
            line.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])
        return container
    }

    // MARK: - Playback

    /// Queues the episode on stage at the quality and route playing now.
    private func downloadCurrentEpisode() {
        let episode = currentEpisodes.first { $0.index == episodeIndex }
        let quality = session?.qualities.first(where: \.active)?.id ?? ""
        let routeId = session?.routes.first(where: \.active)?.id ?? ""
        let target = card
        let index = episodeIndex
        Task { [weak self] in
            do {
                try await self?.store.enqueueDownload(
                    for: target, episodeIndex: index, episodeId: episode?.id ?? "", episodeTitle: episode?.downloadTitle, routeId: routeId, quality: quality
                )
                guard let self else { return }
                ToastPresenter.show("已加入离线下载", in: self)
            } catch {
                guard let self else { return }
                ToastPresenter.show("下载失败：\(PlaybackEngine.message(for: error))", in: self)
            }
        }
    }

    /// Opens the card on stage at `episodeIndex` (the core picks the route it left off on).
    private func startStream(startAt: Int? = nil, routeId: String = "") {
        if let offlineDownload {
            engine.openOffline(store.coreRepository?.offlineSession(offlineDownload), card: card, startAt: startAt)
            mount(engine.videoView, in: videoHost)
            return
        }
        let episode = currentEpisodes.first { $0.index == episodeIndex }
        engine.open(PlaybackRequest(card: card, routeId: routeId, episodeIndex: episodeIndex, episodeId: episode?.id ?? "", keepLive: useGrid), startAt: startAt)
        if useGrid {
            syncLiveEngines()
        } else {
            mount(engine.videoView, in: videoHost)
        }
    }

    private func mount(_ video: UIView, in host: UIView) {
        guard video.superview !== host else { return }
        video.removeFromSuperview()
        video.frame = host.bounds
        video.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.addSubview(video)
    }

    private func playEpisode(_ index: Int) {
        guard let episode = currentEpisodes.first(where: { $0.index == index }) else { return }
        if let item = offlineDownload {
            guard let job = OfflineDownloadGroup.playableEpisodes(store.downloads, around: item).first(where: { $0.episodeIndex == index }),
                  let repository = store.coreRepository else { return }
            offlineDownload = job
            card = repository.offlineCard(job)
            episodeIndex = job.episodeIndex
            resetPortraitCollapseProgress()
            startStream()
            refreshStageContent()
            refreshPortraitTabTitles()
            updatePortraitStageHeight(for: view.bounds.size, animated: true)
            rebuildInfoTab()
            return
        }
        episodeIndex = index
        resetPortraitCollapseProgress()
        engine.reopen({ $0.episodeIndex = index; $0.episodeId = episode.id }, keepPosition: false)
        refreshStageContent()
        updatePortraitStageHeight(for: view.bounds.size, animated: true)
        rebuildInfoTab()
    }

    private func playSeasonEpisode(_ episode: EpisodeItem) {
        if let season = routeOptions.firstIndex(where: { $0.id == "season" }) { selectedRouteIndex = season }
        episodeIndex = episode.index
        resetPortraitCollapseProgress()
        engine.reopen({ $0.routeId = "season"; $0.episodeIndex = episode.index; $0.episodeId = episode.id }, keepPosition: false)
        refreshStageContent()
        updatePortraitStageHeight(for: view.bounds.size, animated: true)
        rebuildInfoTab()
    }

    /// Plays the next episode and returns it, nil when there is none. A B 站 video opens on its own 分P, so past
    /// the last of them its 合集 goes on (#1759), as on Android and the desktop.
    private func playNextEpisode() -> EpisodeItem? {
        let episodes = currentEpisodes
        if let position = episodes.firstIndex(where: { $0.index == episodeIndex }), episodes.indices.contains(position + 1) {
            let next = episodes[position + 1]
            playEpisode(next.index)
            return next
        }
        guard offlineDownload == nil, let next = nextSeasonEpisode else { return nil }
        playSeasonEpisode(next)
        return next
    }

    private func playbackStateChanged(_ state: PlaybackState) {
        if let session = state.session, session.sessionId != loadedSessionId {
            sessionDidChange(session)
        }
        if state.videoSize.width > 0 && state.videoSize.height > 0 {
            updatePortraitStageHeight(for: view.bounds.size, animated: true)
        }
        if (state.isLoading || state.isBuffering) && !useGrid {
            stageSpinner.startAnimating()
        } else {
            stageSpinner.stopAnimating()
        }
        errorStack.isHidden = state.errorMessage == nil || useGrid
        errorLabel.text = state.errorMessage.map { "播放失败：\($0)" }
        let coverAlpha: CGFloat = state.isReadyForDisplay ? 0 : 1
        if singleStageArtwork.alpha != coverAlpha {
            UIView.animate(withDuration: 0.2) { self.singleStageArtwork.alpha = coverAlpha }
        }
        if !isLiveMode && !isScrubbing {
            scrubber.maximumValue = Float(totalSeconds)
            scrubber.value = Float(min(currentSeconds, totalSeconds))
            timeLabel.text = "\(MediaFormat.clock(currentSeconds))/\(MediaFormat.clock(totalSeconds))"
        }
        if lastPlayingVisual != state.isPlaying {
            lastPlayingVisual = state.isPlaying
            refreshPlayButtonVisual()
        }
        danmakuEngine.positionDidChange(state.currentSec)
        refreshSubtitleCue()
        refreshTileCovers()
        if state.isPlaying, engine.isAtStart, !isScrubbing {
            seekForSponsor(sponsor.tick(at: state.currentSec, segments: sponsorSegments, settings: store.settings))
        }
    }

    // MARK: - 空降助手 (#1716)

    private var sponsorSegments: [CoreSkipSegment] {
        card.source == .bili && store.settings.biliSponsor ? session?.skipSegments ?? [] : []
    }

    @objc private func didTapSponsor() {
        seekForSponsor(sponsor.take(at: engine.currentSeconds))
    }

    private func seekForSponsor(_ target: Double?) {
        sponsorButton.isHidden = sponsor.notice == nil
        if let title = sponsor.notice?.title { sponsorButton.configuration?.title = title }
        if let target { engine.seek(to: target) }
    }

    private func refreshSponsorMarks() {
        scrubber.marks = sponsorSegments.compactMap { segment in
            guard let category = SponsorCategory(rawValue: segment.category), store.settings.sponsorPolicy(category) != .off,
                  segment.endSec > segment.startSec else { return nil }
            return (Float(segment.startSec)...Float(segment.endSec), category.color)
        }
    }

    private func sessionDidChange(_ session: PlaySessionData) {
        loadedSessionId = session.sessionId
        actions = session.actions
        if !session.episodes.isEmpty { episodeIndex = session.currentEpisodeIndex }
        if let active = session.routes.firstIndex(where: \.active) { selectedRouteIndex = active }
        startDanmakuIfNeeded()
        subtitleTask?.cancel()
        subtitleTrack = nil
        subtitleItem = nil
        if store.settings.subtitlesEnabled,
           let item = SubtitleLoader.preferredTrack(in: session.subtitles, bilingual: store.settings.subtitlesBilingual) {
            selectSubtitle(item)
        }
        refreshStageContent()
        updatePortraitStageHeight(for: view.bounds.size, animated: true)
        refreshPortraitTabTitles()
        rebuildInfoTab()
        if isLiveMode { rebuildCommentsTab() }
        rebuildMoreMenu()
        loadCommentsIfNeeded()
        refreshSponsorMarks()
    }

    private static let mockLiveChatItems: [CoreDanmakuItem] = [
        CoreDanmakuItem(timeSec: 0, text: "这波团战操作拉满了，60帧蓝光真丝滑！", color: "#FFFFFF", mode: 1, size: 25, user: "峡谷观察员", badge: "房管"),
        CoreDanmakuItem(timeSec: 0, text: "无延迟直连看着太舒服了，一点不卡顿", color: "#FFFFFF", mode: 1, size: 25, user: "清风徐来", badge: "Lv.12"),
        CoreDanmakuItem(timeSec: 0, text: "切到四宫格同时看两场解说真方便", color: "#FFFFFF", mode: 1, size: 25, user: "极客客厅", badge: ""),
        CoreDanmakuItem(timeSec: 0, text: "66666666 这波反打绝了", color: "#FFFFFF", mode: 1, size: 25, user: "夜航船", badge: "粉丝团"),
        CoreDanmakuItem(timeSec: 0, text: "原生硬解几乎不发热，音画完全同步", color: "#FFFFFF", mode: 1, size: 25, user: "声景控", badge: ""),
    ]

    private func buildLiveChatTab() {
        let items = liveChatItems.isEmpty && store.usesMockData ? Self.mockLiveChatItems : liveChatItems
        let headerRow = UIStackView()
        headerRow.axis = .horizontal
        headerRow.alignment = .center

        let heading = UILabel()
        heading.text = "实时弹幕"
        heading.font = .systemFont(ofSize: 14, weight: .semibold)
        heading.textColor = Theme.textPrimary

        let status = UILabel()
        status.text = store.settings.danmakuEnabled ? "已连接实时流" : "弹幕已暂停"
        status.font = Theme.Font.tabularMeta(size: 12, weight: .regular)
        status.textColor = Theme.textTertiary

        headerRow.addArrangedSubview(heading)
        headerRow.addArrangedSubview(UIView())
        headerRow.addArrangedSubview(status)
        commentsContentStack.addArrangedSubview(headerRow)
        commentsContentStack.setCustomSpacing(8, after: headerRow)

        if items.isEmpty {
            let empty = UILabel()
            empty.text = "等待直播间实时弹幕…"
            empty.font = .systemFont(ofSize: 13.5, weight: .regular)
            empty.textColor = Theme.textTertiary
            empty.textAlignment = .center
            empty.heightAnchor.constraint(equalToConstant: 96).isActive = true
            commentsContentStack.addArrangedSubview(empty)
            return
        }

        let chatStack = UIStackView()
        chatStack.axis = .vertical
        chatStack.spacing = 8
        for item in items.suffix(40) {
            let row = UIView()
            row.backgroundColor = PlayerPalette.wellBg
            row.applyContinuousCorners(8)

            let label = UILabel()
            label.numberOfLines = 0
            let attr = NSMutableAttributedString()
            if !item.badge.isEmpty {
                attr.append(NSAttributedString(attachment: makeInlineTagAttachment(text: item.badge, accent: accentColor, includeFlame: false)))
                attr.append(NSAttributedString(string: " "))
            }
            if !item.user.isEmpty {
                attr.append(NSAttributedString(
                    string: "\(item.user)：",
                    attributes: [
                        .font: UIFont.systemFont(ofSize: 13.5, weight: .medium),
                        .foregroundColor: PlayerPalette.linkBlue,
                    ]
                ))
            }
            attr.append(NSAttributedString(
                string: item.text,
                attributes: [
                    .font: UIFont.systemFont(ofSize: 13.5, weight: .regular),
                    .foregroundColor: Theme.textPrimary,
                ]
            ))
            label.attributedText = attr
            label.translatesAutoresizingMaskIntoConstraints = false
            row.addSubview(label)
            NSLayoutConstraint.activate([
                label.topAnchor.constraint(equalTo: row.topAnchor, constant: 8),
                label.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: -8),
                label.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 12),
                label.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -12),
            ])
            chatStack.addArrangedSubview(row)
        }
        commentsContentStack.addArrangedSubview(chatStack)
    }

    private func startDanmakuIfNeeded() {
        guard let session, !useGrid, store.settings.danmakuEnabled, danmakuSessionId != session.sessionId else { return }
        danmakuSessionId = session.sessionId
        if session.danmaku.isLive {
            danmakuEngine.onReceiveLiveItem = { [weak self] item in
                guard let self else { return }
                self.danmakuEngine.overlay.pushLive(item)
                self.liveChatItems.append(item)
                if self.liveChatItems.count > 60 {
                    self.liveChatItems.removeFirst(self.liveChatItems.count - 60)
                }
                if self.activeTabIndex == 1 {
                    self.refreshPortraitTabAppearance()
                    self.rebuildCommentsTab(preservingScroll: true)
                }
            }
        } else {
            danmakuEngine.onReceiveLiveItem = nil
        }
        danmakuEngine.start(
            session: session,
            mediaClock: { [weak self] in self?.engine.currentSeconds ?? 0 },
            playbackRate: { [weak self] in
                guard let engine = self?.engine, engine.state.phase == .playing else { return 0 }
                return engine.activeRate
            }
        )
    }

    private func stopDanmaku() {
        danmakuSessionId = ""
        danmakuEngine.stop()
    }

    private func selectSubtitle(_ item: SubtitleTrackItem) {
        subtitleItem = item
        subtitleTrack = nil
        rebuildMoreMenu()
        guard let client = store.coreClient else { return }
        let sessionId = loadedSessionId
        subtitleTask?.cancel()
        subtitleTask = Task { [weak self] in
            do {
                let track = try await SubtitleLoader.load(item, client: client)
                guard let self, self.loadedSessionId == sessionId else { return }
                self.subtitleTrack = track
                self.refreshSubtitleCue()
            } catch {
                guard let self, !(error is CancellationError) else { return }
                ToastPresenter.show("字幕加载失败：\(PlaybackEngine.message(for: error))", in: self)
            }
        }
    }

    func playbackEnded() {
        guard !isLiveMode, store.settings.autoplaysNext(in: card.source) else { return }
        if let next = playNextEpisode() {
            ToastPresenter.show("自动连播：\(next.title)", in: self)
        } else if offlineDownload != nil {
            return
        } else if let next = session?.nextCard {
            switchToCard(next)
        } else if card.source == .bili || card.source == .youtube, queue.current == card,
                  let next = queue.advance(shuffled: store.settings.autoNextShuffle) {
            // As on the desktop, and as Android: a video's 分P or 合集 first, then the list it was opened from (#1742).
            switchToCard(next)
            ToastPresenter.show("自动连播：\(next.title)", in: self)
        }
    }

    /// Puts another card on stage: its stream, detail and comments replace the current ones. It
    /// starts where it was left off once its detail says where.
    private func switchToCard(_ next: MediaCard, keepingSeasons seasons: [SeasonItem] = []) {
        engine.close()
        stopDanmaku()
        card = next
        resetPortraitCollapseProgress()
        detail = store.coreRepository == nil ? store.repository.detail(for: next) : Self.emptyDetail(for: next, seasons: seasons)
        comments = detail.comments
        commentsLoadedFor = ""
        commentsNextCursor = ""
        commentsHasMore = false
        commentsTotalCount = 0
        commentsCanPost = nil
        commentsCanLike = false
        commentReplyTarget = nil
        resetInlineReplyState()
        commentsError = nil
        commentsUnsupported = false
        liveChatItems.removeAll()
        isFollowed = detail.followed
        isLiked = false
        actions = nil
        isDescriptionExpanded = false
        episodeIndex = next.episode > 0 ? next.episode - 1 : 0
        selectedRouteIndex = 0
        // A picked speed was for the last title and its episodes (#1735).
        playbackSpeed = PlaybackMath.clampedRate(store.settings.defaultSpeed)
        engine.setRate(playbackSpeed)
        store.recordHistory(next)
        if shouldWaitForDetailBeforePlay(for: next) {
            loadDetail(thenPlay: true)
        } else {
            startStream()
            loadDetail(thenPlay: false)
        }
        refreshStageContent()
        updatePortraitStageHeight(for: view.bounds.size, animated: true)
        refreshPortraitTabTitles()
        rebuildPortraitTabContent(preservingScroll: false)
    }

    /// Fetches the card's detail. With `thenPlay` the stream starts after it (capped at 1.5s so slow
    /// detail endpoints never delay playback), at the episode and route the detail resumes.
    private func loadDetail(thenPlay: Bool = false) {
        guard let repository = store.coreRepository else {
            if thenPlay { startStream() }
            return
        }
        detailStartToken += 1
        let token = detailStartToken
        if thenPlay {
            stageSpinner.startAnimating()
            Task { [weak self] in
                try? await Task.sleepCompat(milliseconds: 1500)
                guard let self, self.detailStartToken == token, self.detailStreamStartedForToken != token else { return }
                self.detailStreamStartedForToken = token
                self.startStream()
            }
        }
        let target = card
        Task { [weak self] in
            let loaded = try? await repository.detail(for: target)
            guard let self, self.card == target else { return }
            if let loaded {
                self.detail = loaded
                if self.session?.routes.isEmpty ?? true, let index = loaded.routes.firstIndex(where: { $0.id == loaded.resumeRouteId }) {
                    self.selectedRouteIndex = index
                }
                if thenPlay, self.detailStartToken == token, self.detailStreamStartedForToken != token {
                    self.episodeIndex = max(0, loaded.resumeEpisodeIndex)
                }
                self.isFollowed = loaded.followed
            }
            if thenPlay, self.detailStartToken == token, self.detailStreamStartedForToken != token {
                self.detailStreamStartedForToken = token
                self.startStream()
            }
            self.refreshStageContent()
            self.refreshPortraitTabTitles()
            self.rebuildInfoTab()
        }
    }

    private func loadCommentsIfNeeded() {
        guard offlineDownload == nil, !isLiveMode, let repository = store.coreRepository, commentsLoadedFor != card.id, !isLoadingComments else { return }
        fetchCommentsPage(repository: repository, reset: true)
        loadCommentEmotes()
    }

    private func loadMoreComments() {
        guard let repository = store.coreRepository, commentsHasMore, !isLoadingComments else { return }
        fetchCommentsPage(repository: repository, reset: false)
    }

    private func fetchCommentsPage(repository: AsyncMediaRepository, reset: Bool) {
        isLoadingComments = true
        let target = card
        let cursor = reset ? "" : commentsNextCursor
        if !reset {
            rebuildCommentsTab(preservingScroll: true)
        }
        Task { [weak self] in
            let result: Result<PagedCommentResult, Error>
            do { result = .success(try await repository.comments(for: target, cursor: cursor)) } catch { result = .failure(error) }
            guard let self, self.card == target else { return }
            self.isLoadingComments = false
            self.commentsLoadedFor = target.id
            switch result {
            case .success(let page):
                if reset {
                    self.resetInlineReplyState()
                    self.comments = page.items
                    self.commentsCanPost = page.canPost
                    self.commentsCanLike = page.canLike
                    self.commentsLikeHint = page.likeHint
                    if page.totalCount > 0 { self.commentsTotalCount = page.totalCount }
                } else {
                    let known = Set(self.comments.map(\.id))
                    self.comments.append(contentsOf: page.items.filter { !known.contains($0.id) })
                }
                self.commentsNextCursor = page.nextCursor
                self.commentsHasMore = page.hasMore && !page.nextCursor.isEmpty
                self.commentsError = nil
            case .failure(let error):
                if reset, case .server(_, let detail)? = error as? CoreClientError, detail.code == "unsupported" {
                    self.commentsUnsupported = true
                }
                self.commentsError = PlaybackEngine.message(for: error)
            }
            self.refreshPortraitTabTitles()
            self.rebuildCommentsTab(preservingScroll: !reset)
        }
    }

    // MARK: - Live grid

    /// Takes `rooms` into the grid's free places.
    private func fillLiveRooms(from rooms: [MediaCard]) {
        for room in rooms where liveRooms.count < 4 && !liveRooms.contains(where: { $0.id == room.id }) {
            liveRooms.append(room)
        }
    }

    /// Fills what the list this room was opened from left free with MyLive's rooms on air.
    private func loadLiveRooms() {
        guard let repository = store.coreRepository, liveRooms.count < 4 else { return }
        Task { [weak self] in
            guard let channels = try? await repository.channels(for: .live),
                  let channel = channels.first(where: { $0.kind == .live })?.id ?? channels.first?.id,
                  let page = try? await repository.feed(mode: .live, channelId: channel, cursor: "", filter: [:]) else { return }
            guard let self else { return }
            let had = self.liveRooms.count
            self.fillLiveRooms(from: (page.snapshot.gridItems + page.snapshot.shelves.flatMap(\.items)).filter(\.isLiveRoomOnAir))
            guard self.liveRooms.count > had else { return }
            self.refreshStageContent()
            self.rebuildInfoTab()
        }
    }

    private var liveRoomsOnScreen: Set<String> {
        Set(useGrid ? liveRooms.prefix(liveTileCount).map(\.id) : [card.id])
    }

    /// MyLive's player lists who one follows first; another site's live channels, the list they came from.
    private func makeLiveRoomPicker(onPick: @escaping (MediaCard) -> Void) -> LiveRoomPickerViewController {
        let followsFirst = card.source == .live
        let picker = LiveRoomPickerViewController(
            liveList: liveList, followsFirst: followsFirst, onScreen: liveRoomsOnScreen, store: store, onPick: onPick
        )
        picker.title = followsFirst ? "关注" : "频道"
        return picker
    }

    /// 添加直播间 for the free place `index` of the grid (#1508).
    private func presentLiveRoomPicker(for index: Int) {
        let picker = makeLiveRoomPicker { [weak self] room in
            self?.dismiss(animated: true)
            self?.pickLiveRoom(room, for: index)
            self?.scheduleAutoHideHUD()
        }
        picker.title = "添加直播间"
        picker.reload()
        picker.navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "完成", style: .done, target: self, action: #selector(didDismissPresentedSheet)
        )
        let nav = UINavigationController(rootViewController: picker)
        nav.overrideUserInterfaceStyle = store.settings.appearance.resolvedInterfaceStyle
        nav.modalPresentationStyle = .pageSheet
        if let sheet = nav.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
            sheet.preferredCornerRadius = 16
        }
        hudHideTimer?.invalidate()
        present(nav, animated: true)
    }

    /// Puts `room` at place `index` and hears it. One already in the grid trades places with it, so
    /// no room plays twice.
    func pickLiveRoom(_ room: MediaCard, for index: Int) {
        guard room.id != card.id else { return }
        var place = index
        if let at = liveRooms.firstIndex(where: { $0.id == room.id }) {
            if index < liveRooms.count { liveRooms.swapAt(at, index) } else { place = at }
        } else if index < liveRooms.count {
            liveRooms[index] = room
        } else {
            place = liveRooms.count
            liveRooms.append(room)
        }
        showLiveTile(place)
    }

    private func tileEngine(_ index: Int) -> PlaybackEngine? {
        guard liveRooms.indices.contains(index) else { return nil }
        if engine.request?.card.id == liveRooms[index].id { return engine }
        guard let extra = extraLiveEngines[index], extra.request?.card.id == liveRooms[index].id else { return nil }
        return extra
    }

    /// One live stream per visible tile (`keepLive` keeps them all open in the core); only the
    /// active tile has sound. Back on a single stage the extra streams close.
    private func syncLiveEngines() {
        guard store.coreRepository != nil else { return }
        guard useGrid else {
            closeExtraLiveEngines()
            engine.isMuted = false
            mount(engine.videoView, in: videoHost)
            if let playing = engine.request?.card, playing.id != card.id {
                startStream()
            }
            startDanmakuIfNeeded()
            return
        }
        guard engine.request != nil else { return } // startStream comes back here
        stopDanmaku()
        let rooms = Array(liveRooms.prefix(liveTileCount))
        if !rooms.contains(where: { $0.id == engine.request?.card.id }), rooms.indices.contains(activeLiveTileIndex) {
            // The main engine's room has left the grid: it takes the one now heard.
            engine.open(PlaybackRequest(card: rooms[activeLiveTileIndex], keepLive: true))
        }
        let mainId = engine.request?.card.id
        // By room, not place: rooms trade places without opening again.
        var spare = Array(extraLiveEngines.values)
        extraLiveEngines.removeAll()
        for (index, room) in rooms.enumerated() {
            let tile: PlaybackEngine
            if room.id == mainId {
                tile = engine
            } else if let at = spare.firstIndex(where: { $0.request?.card.id == room.id }) {
                tile = spare.remove(at: at)
                extraLiveEngines[index] = tile
            } else {
                let extra = PlaybackEngine(store: store)
                extra.isShortForm = false
                extra.allowsAutomaticPiP = false
                extra.group = self
                extra.isMuted = true
                extra.onStateChange = { [weak self] _ in self?.refreshTileCovers() }
                extra.open(PlaybackRequest(card: room, keepLive: true))
                extraLiveEngines[index] = extra
                tile = extra
            }
            tile.isMuted = index != activeLiveTileIndex
            if let host = liveTileHosts[index] { mount(tile.videoView, in: host) }
        }
        spare.forEach { $0.close() }
        refreshTileCovers()
    }

    /// A tile's cover stays until its stream shows a frame.
    private func refreshTileCovers() {
        for (index, art) in liveTileArt {
            let ready = tileEngine(index)?.state.isReadyForDisplay ?? false
            art.alpha = ready ? 0 : 1
        }
    }

    private func closeExtraLiveEngines() {
        extraLiveEngines.values.forEach { $0.close() }
        extraLiveEngines.removeAll()
    }

    private func closeAllPlayback() {
        if isBoostSpeedActive {
            isBoostSpeedActive = false
            engine.setTemporaryBoostRate(nil)
            boostSpeedPill.setVisible(false, animated: false)
        }
        closeExtraLiveEngines()
        engine.close()
        stopDanmaku()
        subtitleTask?.cancel()
    }

    private func scheduleAutoHideHUD() {
        hudHideTimer?.invalidate()
        guard isHUDVisible, isPlaying else { return }
        hudHideTimer = Timer.scheduledTimer(withTimeInterval: 4.5, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.setHUDVisible(false)
            }
        }
    }

    private func setHUDVisible(_ visible: Bool) {
        guard !isScreenLocked else {
            hudOverlay.alpha = 0
            hudOverlay.isUserInteractionEnabled = false
            return
        }
        isHUDVisible = visible
        hudOverlay.isUserInteractionEnabled = true
        subtitleBottomConstraint.constant = visible ? (isFullscreen ? -88 : (isLiveMode ? -46 : -68)) : -12
        let showLock = isFullscreen && !useGrid && visible
        if showLock { screenLockButton.isHidden = false }
        UIView.animate(withDuration: 0.22) {
            self.hudOverlay.alpha = visible ? 1 : 0
            if self.isFullscreen && !self.useGrid {
                self.screenLockButton.alpha = visible ? 1 : 0
            }
            self.stageContainer.layoutIfNeeded()
        } completion: { [weak self] _ in
            guard let self, !self.isScreenLocked else { return }
            if !self.isFullscreen || self.useGrid || !self.isHUDVisible {
                self.screenLockButton.isHidden = true
            }
        }
        refreshPlayButtonVisual()
        if visible {
            scheduleAutoHideHUD()
        } else {
            hudHideTimer?.invalidate()
        }
    }

    private func updateScreenLockButtonVisual() {
        var cfg = screenLockButton.configuration
        cfg?.image = UIImage(
            systemName: isScreenLocked ? "lock.fill" : "lock.open",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        )
        cfg?.baseForegroundColor = isScreenLocked ? accentColor : .white
        screenLockButton.configuration = cfg
        screenLockButton.accessibilityLabel = isScreenLocked ? "解锁屏幕" : "锁定屏幕"
    }

    private func syncScreenLockButtonVisibility(fullscreen: Bool) {
        guard fullscreen && !useGrid else {
            lockButtonHideTimer?.invalidate()
            screenLockButton.isHidden = true
            screenLockButton.alpha = 0
            return
        }
        if isScreenLocked {
            // Keep its current locked reveal state (auto-hidden via lockButtonHideTimer).
            return
        }
        screenLockButton.isHidden = !isHUDVisible
        screenLockButton.alpha = isHUDVisible ? 1 : 0
    }

    private func revealLockedButtonBriefly() {
        lockButtonHideTimer?.invalidate()
        screenLockButton.isHidden = false
        UIView.animate(withDuration: 0.2) {
            self.screenLockButton.alpha = 1
        }
        lockButtonHideTimer = Timer.scheduledTimer(withTimeInterval: 3.5, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isScreenLocked else { return }
                UIView.animate(withDuration: 0.22) {
                    self.screenLockButton.alpha = 0
                } completion: { [weak self] _ in
                    guard let self, self.isScreenLocked, self.screenLockButton.alpha == 0 else { return }
                    self.screenLockButton.isHidden = true
                }
            }
        }
    }

    private var volumeSlider: UISlider? {
        systemVolumeView.subviews.compactMap { $0 as? UISlider }.first
    }

    private func currentSystemVolume() -> Float {
        if let slider = volumeSlider {
            return slider.value
        }
        return AVAudioSession.sharedInstance().outputVolume
    }

    private func setSystemVolume(_ value: Float) {
        let clamped = min(max(value, 0), 1)
        if let slider = volumeSlider {
            slider.value = clamped
            slider.sendActions(for: .touchUpInside)
        }
    }

    private func scheduleHideMeterHUD() {
        meterHideTimer?.invalidate()
        meterHideTimer = Timer.scheduledTimer(withTimeInterval: 0.65, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.meterHUD.setVisible(false, animated: true)
            }
        }
    }

    private func chapterIndex(for seconds: Double) -> Int? {
        let chapters = displayedChapters
        guard !chapters.isEmpty else { return nil }
        let sec = Int(seconds)
        return chapters.firstIndex { sec >= $0.startSec && ($0.endSec <= $0.startSec || sec < $0.endSec) }
    }

    private func performDoubleTapSeek(delta: Int) {
        let side = delta < 0 ? -1 : 1
        if accumulatedSeekSide == side, seekRippleHideTimer?.isValid == true {
            accumulatedSeekDelta += delta
        } else {
            accumulatedSeekSide = side
            accumulatedSeekDelta = delta
        }
        let target = min(max(engine.currentSeconds + Double(delta), 0), Double(totalSeconds))
        engine.seek(to: target, exact: true)
        scrubber.value = Float(target)
        timeLabel.text = "\(MediaFormat.clock(Int(target)))/\(MediaFormat.clock(totalSeconds))"
        lightHaptic.impactOccurred()

        if side < 0 {
            rightSeekRipple.hide(animated: false)
            leftSeekRipple.show(text: "\(accumulatedSeekDelta)s")
        } else {
            leftSeekRipple.hide(animated: false)
            rightSeekRipple.show(text: "+\(accumulatedSeekDelta)s")
        }

        seekRippleHideTimer?.invalidate()
        seekRippleHideTimer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.accumulatedSeekDelta = 0
                self.accumulatedSeekSide = 0
                self.leftSeekRipple.hide(animated: true)
                self.rightSeekRipple.hide(animated: true)
            }
        }
    }

    /// Of a live room its address alone, which opens as it is where it is pasted (#1944).
    var shareText: String {
        let address = liveRoom == nil ? "" : session?.webURL ?? ""
        return address.isEmpty ? "\(shownTitle) · \(card.author) (\(card.source.label))" : address
    }

    private func shareCurrentMedia(from sourceView: UIView) {
        let activity = UIActivityViewController(activityItems: [shareText], applicationActivities: nil)
        activity.popoverPresentationController?.sourceView = sourceView
        activity.popoverPresentationController?.sourceRect = sourceView.bounds
        present(activity, animated: true)
    }

    // MARK: - Actions

    @objc private func didTapBack() {
        if isFullscreen {
            exitFullscreen()
            return
        }
        closeAllPlayback()
        dismiss(animated: true)
    }

    @objc private func didTapRetry() {
        engine.retry()
    }

    @objc private func handleSettingsDidChange() {
        engine.applyVolume()
        danmakuEngine.applySettings()
        if store.settings.danmakuEnabled {
            startDanmakuIfNeeded()
        } else {
            stopDanmaku()
        }
        refreshDanmakuAndSubtitleVisuals()
        refreshSponsorMarks()
    }

    @objc private func didTapScreenLock() {
        isScreenLocked.toggle()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        updateScreenLockButtonVisual()
        if isScreenLocked {
            isHUDVisible = false
            hudHideTimer?.invalidate()
            hudOverlay.isUserInteractionEnabled = false
            subtitleBottomConstraint.constant = -12
            refreshPlayButtonVisual()
            UIView.animate(withDuration: 0.2) {
                self.hudOverlay.alpha = 0
                self.stageContainer.layoutIfNeeded()
            }
            revealLockedButtonBriefly()
            ToastPresenter.show("已锁定屏幕", in: self)
        } else {
            lockButtonHideTimer?.invalidate()
            setHUDVisible(true)
            ToastPresenter.show("已解锁屏幕", in: self)
        }
    }

    @objc private func handleDismissCommentKeyboardTap() {
        commentInputField.inputView = nil
        commentInputField.resignFirstResponder()
        refreshCommentEmoteButton()
    }

    @objc func handleStageSingleTap() {
        if commentInputField.isFirstResponder {
            handleDismissCommentKeyboardTap()
            return
        }
        if isScreenLocked {
            if screenLockButton.isHidden || screenLockButton.alpha < 0.5 {
                revealLockedButtonBriefly()
            } else {
                lockButtonHideTimer?.invalidate()
                UIView.animate(withDuration: 0.2) {
                    self.screenLockButton.alpha = 0
                } completion: { [weak self] _ in
                    guard let self, self.isScreenLocked else { return }
                    self.screenLockButton.isHidden = true
                }
            }
            return
        }
        guard !useGrid else { return }
        setHUDVisible(!isHUDVisible)
    }

    @objc func handleStageDoubleTap() {
        if commentInputField.isFirstResponder {
            handleDismissCommentKeyboardTap()
            return
        }
        guard !isScreenLocked, !useGrid else { return }
        didTapFullscreen()
    }

    @objc private func handleStageLongPress(_ gesture: UILongPressGestureRecognizer) {
        switch gesture.state {
        case .began:
            guard !isLiveMode, !isScreenLocked, !useGrid else { return }
            isBoostSpeedActive = true
            lightHaptic.impactOccurred()
            engine.setTemporaryBoostRate(2.0)
            boostSpeedPill.show(text: "2.0x 倍速播放中 ▶▶")
        case .ended, .cancelled, .failed:
            guard isBoostSpeedActive else { return }
            isBoostSpeedActive = false
            engine.setTemporaryBoostRate(nil)
            boostSpeedPill.setVisible(false, animated: true)
        default:
            break
        }
    }

    @objc private func handleStagePan(_ gesture: UIPanGestureRecognizer) {
        let translation = gesture.translation(in: tapOverlay)
        let velocity = gesture.velocity(in: tapOverlay)
        let width = max(tapOverlay.bounds.width, 1)
        let height = max(tapOverlay.bounds.height, 1)

        switch gesture.state {
        case .began:
            guard !isScreenLocked, !useGrid else {
                panMode = .none
                return
            }
            panMode = .none
            panStartPoint = gesture.location(in: tapOverlay)

        case .changed:
            guard !isScreenLocked, !useGrid else { return }
            if panMode == .none {
                guard hypot(translation.x, translation.y) >= 8 else { return }
                if abs(translation.x) > abs(translation.y) * 1.15 {
                    guard !isLiveMode else {
                        panMode = .ignored
                        return
                    }
                    panMode = .scrub
                    panStartSeconds = engine.currentSeconds
                    panCurrentScrubTarget = panStartSeconds
                    lastScrubSeekTime = 0
                    panLastChapterIndex = chapterIndex(for: panStartSeconds)
                    isScrubbing = true
                    hudHideTimer?.invalidate()
                    scrubPreviewPill.setVisible(true, animated: true)
                } else {
                    let xRatio = panStartPoint.x / width
                    if xRatio < 0.40 {
                        panMode = .brightness
                        panStartBrightness = activeScreen.brightness
                        meterHideTimer?.invalidate()
                        meterHUD.setVisible(true, animated: true)
                    } else if xRatio > 0.60 {
                        panMode = .volume
                        panStartVolume = currentSystemVolume()
                        meterHideTimer?.invalidate()
                        meterHUD.setVisible(true, animated: true)
                    } else {
                        panMode = .verticalAction
                    }
                }
            }

            switch panMode {
            case .brightness:
                let sensitivity = max(height * 0.72, 160)
                let next = min(max(panStartBrightness + (-translation.y / sensitivity), 0.0), 1.0)
                activeScreen.brightness = next
                meterHUD.update(symbol: "sun.max.fill", progress: Float(next))

            case .volume:
                let sensitivity = max(height * 0.72, 160)
                let next = min(max(panStartVolume + Float(-translation.y / sensitivity), 0.0), 1.0)
                setSystemVolume(next)
                let icon = next <= 0.01 ? "speaker.slash.fill" : (next < 0.5 ? "speaker.wave.1.fill" : "speaker.wave.2.fill")
                meterHUD.update(symbol: icon, progress: next)

            case .scrub:
                let total = Double(totalSeconds)
                let span = total <= 180 ? total : min(total, max(120.0, total * 0.25))
                let delta = Double(translation.x / width) * span
                let target = min(max(panStartSeconds + delta, 0), total)
                panCurrentScrubTarget = target

                scrubber.value = Float(target)
                previewScrub(to: target)

            case .verticalAction:
                if !isFullscreen && translation.y > 0 {
                    let pull = min(translation.y * 0.35, 64)
                    view.transform = CGAffineTransform(translationX: 0, y: pull)
                } else if view.transform != .identity {
                    view.transform = .identity
                }

            case .none, .ignored:
                break
            }

        case .ended, .cancelled, .failed:
            let completed = gesture.state == .ended
            let mode = panMode
            panMode = .none

            switch mode {
            case .brightness, .volume:
                scheduleHideMeterHUD()

            case .scrub:
                isScrubbing = false
                if completed {
                    engine.seek(to: panCurrentScrubTarget, exact: true)
                }
                scrubPreviewPill.setVisible(false, animated: true)
                refreshDanmakuAndSubtitleVisuals()
                scheduleAutoHideHUD()

            case .verticalAction:
                if completed {
                    if isFullscreen {
                        if translation.y > 60 || velocity.y > 520 {
                            lightHaptic.impactOccurred()
                            exitFullscreen()
                        }
                    } else {
                        if translation.y < -52 || velocity.y < -480 {
                            view.transform = .identity
                            lightHaptic.impactOccurred()
                            didTapFullscreen()
                            return
                        } else if translation.y > 72 || velocity.y > 550 {
                            lightHaptic.impactOccurred()
                            closeAllPlayback()
                            dismiss(animated: true)
                            return
                        }
                    }
                }
                if view.transform != .identity {
                    UIView.animate(withDuration: 0.24, delay: 0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0.4) {
                        self.view.transform = .identity
                    }
                }

            case .none, .ignored:
                break
            }

        default:
            break
        }
    }

    @objc private func didTapPlayPause() {
        engine.togglePlayPause()
        refreshPlayButtonVisual()
        if isPlaying {
            scheduleAutoHideHUD()
        } else {
            setHUDVisible(true)
        }
    }

    @objc private func didTapNextEpisode() {
        guard let next = playNextEpisode() else {
            ToastPresenter.show("已是最后一集", in: self)
            return
        }
        ToastPresenter.show("已切换至 \(next.title)", in: self)
    }

    @objc private func didTapDanmakuToggle() {
        store.settings.danmakuEnabled.toggle()
        refreshDanmakuAndSubtitleVisuals()
        rebuildInfoTab()
        if isLiveMode { rebuildCommentsTab(preservingScroll: true) }
        scheduleAutoHideHUD()
    }

    @objc private func didTapDanmakuSettings() {
        let settingsVC = DanmakuSubtitleSettingsViewController(store: store)
        settingsVC.navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "完成",
            style: .done,
            target: self,
            action: #selector(didDismissPresentedSheet)
        )
        let nav = UINavigationController(rootViewController: settingsVC)
        nav.overrideUserInterfaceStyle = store.settings.appearance.resolvedInterfaceStyle
        nav.modalPresentationStyle = .pageSheet
        if let sheet = nav.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.selectedDetentIdentifier = .medium
            sheet.prefersGrabberVisible = true
            sheet.preferredCornerRadius = 16
        }
        hudHideTimer?.invalidate()
        present(nav, animated: true)
    }

    @objc private func didDismissPresentedSheet() {
        dismiss(animated: true) { [weak self] in
            self?.scheduleAutoHideHUD()
        }
    }

    @objc private func didTapCycleLiveGrid() {
        let all = LiveGridLayout.allCases
        let nextIdx = ((all.firstIndex(of: liveLayout) ?? 0) + 1) % all.count
        setLiveLayout(all[nextIdx])
        ToastPresenter.show("直播布局：\(liveLayout.rawValue)", in: self)
    }

    @objc private func didSelectLiveLayoutButton(_ sender: UIButton) {
        let all = LiveGridLayout.allCases
        guard all.indices.contains(sender.tag) else { return }
        setLiveLayout(all[sender.tag])
    }

    private func setLiveLayout(_ layout: LiveGridLayout) {
        liveLayout = layout
        store.setLiveGridLayout(layout)
        // The room heard stays on screen when the places it had are gone.
        if useGrid, activeLiveTileIndex >= liveTileCount {
            liveRooms.swapAt(0, activeLiveTileIndex)
            activeLiveTileIndex = 0
        }
        refreshStageContent()
        rebuildInfoTab()
    }

    @objc private func didTapLiveGridTile(_ sender: UIControl) {
        guard liveRooms.indices.contains(sender.tag) else { return }
        if sender.tag == activeLiveTileIndex {
            setHUDVisible(!isHUDVisible)
            return
        }
        showLiveTile(sender.tag)
    }

    /// Hears room `index` and turns the page to it.
    private func showLiveTile(_ index: Int) {
        activeLiveTileIndex = index
        card = liveRooms[index]
        stopDanmaku() // the room before's would fly over this one until it has a session
        resetPortraitCollapseProgress()
        detail = store.coreRepository == nil ? store.repository.detail(for: card) : Self.emptyDetail(for: card)
        comments = detail.comments
        commentsLoadedFor = ""
        commentsNextCursor = ""
        commentsHasMore = false
        commentsTotalCount = 0
        commentsCanPost = nil
        commentsCanLike = false
        commentReplyTarget = nil
        resetInlineReplyState()
        commentsError = nil
        commentsUnsupported = false
        liveChatItems.removeAll()
        isFollowed = detail.followed
        actions = tileEngine(index)?.state.session?.actions
        isDescriptionExpanded = false
        loadDetail()
        refreshStageContent()
        updatePortraitStageHeight(for: view.bounds.size, animated: true)
        refreshPortraitTabTitles()
        rebuildPortraitTabContent(preservingScroll: false)
        if !isHUDVisible {
            setHUDVisible(true)
        }
        ToastPresenter.show("主声道已切换：\(card.author) (\(card.categoryTag))", in: self)
    }

    @objc private func didTapPiP() {
        guard !useGrid, engine.togglePictureInPicture() else {
            ToastPresenter.show(useGrid ? "多屏直播时不支持画中画" : "当前设备或视频暂不支持画中画", in: self)
            return
        }
    }

    func applyPlaybackSpeed(_ rate: Float) {
        playbackSpeed = rate
        engine.setRate(rate)
        refreshControlLabels()
        rebuildMoreMenu()
        ToastPresenter.show("播放倍速：\(PlaybackMath.rateLabel(rate))", in: self)
        scheduleAutoHideHUD()
    }

    @objc private func didTapSpeedPicker() {
        guard !isLiveMode else { return }
        let speeds: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]
        let sheet = UIAlertController(title: "播放倍速", message: nil, preferredStyle: .actionSheet)
        sheet.overrideUserInterfaceStyle = store.settings.appearance.resolvedInterfaceStyle
        for rate in speeds {
            let active = abs(playbackSpeed - rate) < 0.05
            let title = active ? "\(PlaybackMath.rateLabel(rate)) ✓" : PlaybackMath.rateLabel(rate)
            sheet.addAction(UIAlertAction(title: title, style: .default) { [weak self] _ in
                self?.applyPlaybackSpeed(rate)
            })
        }
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = speedButton
            popover.sourceRect = speedButton.bounds
        }
        hudHideTimer?.invalidate()
        present(sheet, animated: true)
    }

    @objc private func didTapRoutePicker() {
        let routes = playableRoutes
        guard routes.count > 1 else { return }
        let sheet = UIAlertController(title: "切换播放线路", message: nil, preferredStyle: .actionSheet)
        sheet.overrideUserInterfaceStyle = store.settings.appearance.resolvedInterfaceStyle
        for (idx, route) in routes.enumerated() {
            let active = idx == playingRouteIndex
            let detailSuffix = route.qualityHint.isEmpty ? "" : " · \(route.qualityHint)"
            let title = "\(route.name)\(detailSuffix)\(active ? " ✓" : "")"
            sheet.addAction(UIAlertAction(title: title, style: .default) { [weak self] _ in
                self?.selectRoute(at: idx)
            })
        }
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = routeButton
            popover.sourceRect = routeButton.bounds
        }
        hudHideTimer?.invalidate()
        present(sheet, animated: true)
    }

    private func selectRoute(at index: Int) {
        let routes = playableRoutes
        guard routes.indices.contains(index), index != playingRouteIndex else { return }
        selectedRouteIndex = index
        let route = routes[index]
        engine.switchRoute(route.id)
        refreshStageContent()
        rebuildInfoTab()
        ToastPresenter.show("已切换线路：\(route.name)", in: self)
        scheduleAutoHideHUD()
    }

    private func switchAudioTrack(_ track: PlayOptionItem) {
        guard !track.active else { return }
        engine.reopen({ $0.audioTrack = track.id }, keepPosition: true)
        rebuildMoreMenu()
        ToastPresenter.show("音轨切换为 \(track.label.isEmpty ? track.id : track.label)", in: self)
    }

    @objc private func didTapAudioTrackAction() {
        let tracks = session?.audioTracks ?? []
        guard tracks.count > 1 else {
            presentPickerSheet(initialSegment: 0)
            return
        }
        let sheet = UIAlertController(title: "选择音轨", message: nil, preferredStyle: .actionSheet)
        sheet.overrideUserInterfaceStyle = store.settings.appearance.resolvedInterfaceStyle
        for track in tracks {
            let label = track.label.isEmpty ? track.id : track.label
            sheet.addAction(UIAlertAction(title: track.active ? "\(label) ✓" : label, style: .default) { [weak self] _ in
                self?.switchAudioTrack(track)
            })
        }
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = view
            popover.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        }
        hudHideTimer?.invalidate()
        present(sheet, animated: true)
    }

    @objc private func didTapQualitySheet() {
        presentPickerSheet(initialSegment: 0)
    }

    @objc private func didTapEpisodesSheet() {
        presentPickerSheet(initialSegment: 1)
    }

    private func presentPickerSheet(initialSegment: Int) {
        let serverAudioTracks = session?.audioTracks ?? []
        if serverAudioTracks.count <= 1 && engine.hasCurrentItem {
            Task { [weak self] in
                guard let self else { return }
                let nativeTracks = await self.engine.nativeAudioTrackOptions()
                self.presentPickerSheetNow(initialSegment: initialSegment, nativeAudioTracks: nativeTracks)
            }
        } else {
            presentPickerSheetNow(initialSegment: initialSegment, nativeAudioTracks: [])
        }
    }

    private func presentPickerSheetNow(
        initialSegment: Int,
        nativeAudioTracks: [PlaybackEngine.NativeAudioTrackOption]
    ) {
        let qualities = session?.qualities ?? []
        let audioQualities = session?.audioQualities ?? []
        let serverAudioTracks = session?.audioTracks ?? []
        let subtitles = session?.subtitles ?? []
        let routes = playableRoutes

        let useServerAudioTracks = serverAudioTracks.count > 1
        let audioTrackLabels: [String]
        let selectedAudioTrackLabel: String
        if useServerAudioTracks {
            audioTrackLabels = serverAudioTracks.map { $0.label.isEmpty ? $0.id : $0.label }
            selectedAudioTrackLabel = serverAudioTracks.first(where: \.active).map { $0.label.isEmpty ? $0.id : $0.label } ?? ""
        } else {
            audioTrackLabels = nativeAudioTracks.map(\.label)
            selectedAudioTrackLabel = nativeAudioTracks.first(where: \.active)?.label ?? ""
        }

        let subtitleLabels = subtitles.map { $0.label.isEmpty ? $0.language : $0.label }
        let selectedSubtitleIdx: Int? = store.settings.subtitlesEnabled
            ? subtitles.firstIndex(where: { $0 == subtitleItem })
            : nil

        let sheetVC = LongPlayerPickerSheetController(
            initialSegment: initialSegment,
            qualities: qualities.isEmpty ? [selectedQualityLabel] : qualities.map(\.label),
            selectedQualityIndex: qualities.isEmpty ? 0 : qualities.firstIndex(where: \.active),
            audioQualities: audioQualities.map(\.label),
            selectedAudioQuality: audioQualities.first(where: \.active)?.label ?? "",
            audioTracks: audioTrackLabels,
            selectedAudioTrack: selectedAudioTrackLabel,
            subtitleLabels: subtitleLabels,
            selectedSubtitleIndex: selectedSubtitleIdx,
            routes: routes,
            selectedRouteIndex: playingRouteIndex,
            episodes: currentEpisodes,
            selectedEpisodeIndex: episodeIndex,
            isOffline: offlineDownload != nil,
            accent: accentColor,
            interfaceStyle: store.settings.appearance.resolvedInterfaceStyle,
            onSelectQuality: { [weak self] index in
                guard let self, qualities.indices.contains(index), !qualities[index].active else { return }
                let quality = qualities[index]
                self.engine.switchQuality(quality)
                ToastPresenter.show("画质切换为 \(quality.label)", in: self)
            },
            onSelectAudioQuality: { [weak self] index in
                guard let self, audioQualities.indices.contains(index), !audioQualities[index].active else { return }
                let quality = audioQualities[index]
                self.engine.reopen({ $0.audioQuality = quality.id }, keepPosition: true)
                ToastPresenter.show("音质切换为 \(quality.label)", in: self)
            },
            onSelectAudioTrack: { [weak self] index in
                guard let self else { return }
                if useServerAudioTracks {
                    guard serverAudioTracks.indices.contains(index) else { return }
                    self.switchAudioTrack(serverAudioTracks[index])
                } else {
                    guard nativeAudioTracks.indices.contains(index), !nativeAudioTracks[index].active else { return }
                    let targetIndex = nativeAudioTracks[index].index
                    Task { [weak self] in
                        guard let self, let label = await self.engine.selectNativeAudioTrack(at: targetIndex) else { return }
                        ToastPresenter.show("音轨切换为 \(label)", in: self)
                    }
                }
            },
            onSelectSubtitle: { [weak self] selectedIndex in
                guard let self else { return }
                if let selectedIndex, subtitles.indices.contains(selectedIndex) {
                    let track = subtitles[selectedIndex]
                    self.store.settings.subtitlesEnabled = true
                    self.selectSubtitle(track)
                    self.refreshDanmakuAndSubtitleVisuals()
                    self.rebuildInfoTab()
                    let label = track.label.isEmpty ? track.language : track.label
                    ToastPresenter.show("字幕切换为 \(label)", in: self)
                } else {
                    self.store.settings.subtitlesEnabled = false
                    self.refreshDanmakuAndSubtitleVisuals()
                    self.rebuildMoreMenu()
                    self.rebuildInfoTab()
                    ToastPresenter.show("已关闭字幕", in: self)
                }
            },
            onSelectRoute: { [weak self] rIdx in
                self?.selectRoute(at: rIdx)
            },
            onSelectEpisode: { [weak self] epIdx in
                self?.playEpisode(epIdx)
            }
        )
        if !isLiveMode, offlineDownload == nil, !store.usesMockData, card.source.supportsEpisodeDownloads, currentEpisodes.count > 1 {
            let routeId = session?.routes.first(where: \.active)?.id ?? routeOptions.enumerated().first { $0.offset == selectedRouteIndex }?.element.id ?? ""
            sheetVC.batchDownload = EpisodeBatchDownloadSheetController(
                card: card, store: store, routeId: routeId, quality: qualities.first(where: \.active)?.id ?? "", episodes: currentEpisodes
            )
        }
        if let sheet = sheetVC.sheetPresentationController {
            sheet.applyCompatCustomDetent(identifier: "longPlayerPicker", fraction: 0.65)
            sheet.prefersGrabberVisible = false
            sheet.preferredCornerRadius = 16
            sheet.prefersScrollingExpandsWhenScrolledToEdge = false
        }
        present(sheetVC, animated: true)
    }

    /// Shows where a drag from `panStartSeconds`, over the picture or on the bar, would land, and seeks there as it goes.
    private func previewScrub(to target: Double) {
        timeLabel.text = "\(MediaFormat.clock(Int(target)))/\(MediaFormat.clock(totalSeconds))"

        let diff = Int(round(target - panStartSeconds))
        let sign = diff >= 0 ? "+" : "-"
        let chapterTitle: String?
        let newChapter = chapterIndex(for: target)
        if let idx = newChapter, displayedChapters.indices.contains(idx) {
            chapterTitle = displayedChapters[idx].title
        } else {
            chapterTitle = nil
        }
        if newChapter != panLastChapterIndex {
            panLastChapterIndex = newChapter
            if newChapter != nil {
                lightHaptic.impactOccurred()
            }
        }
        scrubPreviewPill.update(
            timeText: "\(MediaFormat.clock(Int(target))) / \(MediaFormat.clock(totalSeconds))",
            deltaText: "\(sign)\(MediaFormat.clock(abs(diff)))",
            chapterTitle: chapterTitle
        )

        let now = CACurrentMediaTime()
        if now - lastScrubSeekTime >= 0.06 {
            lastScrubSeekTime = now
            engine.seek(to: target, exact: false)
        }
    }

    @objc private func scrubberBegin() {
        isScrubbing = true
        lastScrubSeekTime = 0
        panStartSeconds = Double(scrubber.value)
        panLastChapterIndex = chapterIndex(for: panStartSeconds)
        hudHideTimer?.invalidate()
    }

    @objc private func scrubberChanged() {
        previewScrub(to: Double(scrubber.value))
        scrubPreviewPill.setVisible(true, animated: true)
    }

    @objc private func scrubberEnd() {
        isScrubbing = false
        scrubPreviewPill.setVisible(false, animated: true)
        engine.seek(to: Double(scrubber.value), exact: true)
        refreshDanmakuAndSubtitleVisuals()
        scheduleAutoHideHUD()
    }

    @objc private func didTapPortraitTab(_ sender: UIButton) {
        let idx = sender.tag
        if idx == 1 && !isLiveMode && commentsUnsupported { return }
        if idx == activeTabIndex {
            guard let targetScroll = [introScrollView, commentsScrollView, liveRoomsPage?.tableView][idx] else { return }
            targetScroll.setContentOffset(CGPoint(x: 0, y: -targetScroll.adjustedContentInset.top), animated: true)
            return
        }
        activeTabIndex = idx
        if activeTabIndex == 1 {
            if isLiveMode {
                rebuildCommentsTab(preservingScroll: true)
            } else {
                loadCommentsIfNeeded()
            }
        }
        refreshPortraitTabAppearance()
        refreshInlineCommentFooter()
        let width = tabsPagingScrollView.bounds.width
        let targetX = CGFloat(activeTabIndex) * width
        if width > 0, abs(tabsPagingScrollView.contentOffset.x - targetX) > 0.5 {
            isProgrammaticTabScroll = true
            tabsPagingScrollView.setContentOffset(CGPoint(x: targetX, y: 0), animated: true)
        } else {
            isProgrammaticTabScroll = false
            tabBarContainer.layoutIfNeeded()
            updateTabUnderline(animated: true)
        }
    }

    @objc private func didTapToggleCommentSort() {
        commentSortNewest.toggle()
        rebuildCommentsTab(preservingScroll: false)
    }

    @objc private func didTapChapterChip(_ sender: UIButton) {
        let chapters = displayedChapters
        guard chapters.indices.contains(sender.tag) else { return }
        let ch = chapters[sender.tag]
        engine.seek(to: Double(ch.startSec))
        rebuildInfoTab()
        ToastPresenter.show("已跳转至 \(MediaFormat.clock(ch.startSec)) · \(ch.title)", in: self)
    }

    @objc private func didTapInlineRoute(_ sender: UIButton) {
        selectRoute(at: sender.tag)
    }

    @objc private func didTapSubtitleToggleAction() {
        let tracks = session?.subtitles ?? []
        if tracks.count > 1 {
            let sheet = UIAlertController(title: "选择字幕", message: nil, preferredStyle: .actionSheet)
            sheet.overrideUserInterfaceStyle = store.settings.appearance.resolvedInterfaceStyle
            let enabled = store.settings.subtitlesEnabled
            for track in tracks {
                let label = track.label.isEmpty ? track.language : track.label
                let isSelected = enabled && track == subtitleItem
                sheet.addAction(UIAlertAction(title: isSelected ? "\(label) ✓" : label, style: .default) { [weak self] _ in
                    guard let self else { return }
                    self.store.settings.subtitlesEnabled = true
                    self.selectSubtitle(track)
                    self.refreshDanmakuAndSubtitleVisuals()
                    self.rebuildInfoTab()
                    ToastPresenter.show("字幕切换为 \(label)", in: self)
                })
            }
            sheet.addAction(UIAlertAction(title: enabled ? "关闭字幕" : "关闭字幕 ✓", style: .default) { [weak self] _ in
                guard let self else { return }
                self.store.settings.subtitlesEnabled = false
                self.refreshDanmakuAndSubtitleVisuals()
                self.rebuildMoreMenu()
                self.rebuildInfoTab()
                ToastPresenter.show("已关闭字幕", in: self)
            })
            sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
            if let popover = sheet.popoverPresentationController {
                popover.sourceView = view
                popover.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
            }
            hudHideTimer?.invalidate()
            present(sheet, animated: true)
            return
        }
        store.settings.subtitlesEnabled.toggle()
        refreshDanmakuAndSubtitleVisuals()
        rebuildMoreMenu()
        rebuildInfoTab()
        ToastPresenter.show(store.settings.subtitlesEnabled ? "已开启字幕" : "已关闭字幕", in: self)
    }

    @objc private func didTapLoadMoreComments() {
        loadMoreComments()
    }

    @objc private func didTapCollectionBar() {
        guard let season = seasonRoute else { return }
        let currentIdx = seasonPosition
        if let seasonIdx = routeOptions.firstIndex(where: { $0.id == "season" }), seasonIdx != selectedRouteIndex {
            selectedRouteIndex = seasonIdx
            episodeIndex = currentIdx
            engine.reopen({ $0.routeId = "season"; $0.episodeId = card.id }, keepPosition: true)
        }
        let sheetVC = LongPlayerPickerSheetController(
            initialSegment: 1,
            qualities: (session?.qualities ?? []).isEmpty ? [selectedQualityLabel] : (session?.qualities ?? []).map(\.label),
            selectedQualityIndex: (session?.qualities ?? []).isEmpty ? 0 : session?.qualities.firstIndex(where: \.active),
            audioQualities: (session?.audioQualities ?? []).map(\.label),
            selectedAudioQuality: session?.audioQualities.first(where: \.active)?.label ?? "",
            routes: routeOptions,
            selectedRouteIndex: playingRouteIndex,
            episodes: season.episodes,
            selectedEpisodeIndex: currentIdx,
            accent: accentColor,
            interfaceStyle: store.settings.appearance.resolvedInterfaceStyle,
            onSelectQuality: { [weak self] index in
                guard let self, let qualities = self.session?.qualities, qualities.indices.contains(index), !qualities[index].active else { return }
                let quality = qualities[index]
                self.engine.switchQuality(quality)
                ToastPresenter.show("画质切换为 \(quality.label)", in: self)
            },
            onSelectAudioQuality: { [weak self] index in
                guard let self, let audioQualities = self.session?.audioQualities, audioQualities.indices.contains(index), !audioQualities[index].active else { return }
                let quality = audioQualities[index]
                self.engine.reopen({ $0.audioQuality = quality.id }, keepPosition: true)
                ToastPresenter.show("音质切换为 \(quality.label)", in: self)
            },
            onSelectRoute: { [weak self] rIdx in
                guard let self, self.routeOptions.indices.contains(rIdx), rIdx != self.playingRouteIndex else { return }
                let route = self.routeOptions[rIdx]
                self.selectedRouteIndex = rIdx
                self.engine.switchRoute(route.id)
                self.refreshStageContent()
                self.rebuildInfoTab()
                ToastPresenter.show("已切换线路：\(route.name)", in: self)
            },
            onSelectEpisode: { [weak self] epIdx in
                guard let self, let ep = season.episodes.first(where: { $0.index == epIdx }) else { return }
                self.playSeasonEpisode(ep)
            }
        )
        if let sheet = sheetVC.sheetPresentationController {
            sheet.applyCompatCustomDetent(identifier: "longPlayerPicker", fraction: 0.65)
            sheet.prefersGrabberVisible = false
            sheet.preferredCornerRadius = 16
            sheet.prefersScrollingExpandsWhenScrolledToEdge = false
        }
        present(sheetVC, animated: true)
    }

    @objc private func didTapCreatorRow() {
        if let host = liveRoom, !host.authorId.isEmpty,
           card.source == .bili || card.id.hasPrefix("bilibili:") || card.id.hasPrefix("douyin:") {
            showingLiveCreator = true
            router.openCreator(authorId: host.authorId, name: host.author, source: card.id.hasPrefix("douyin:") ? .douyin : .bili, from: self)
        } else if card.source == .live, let url = URL(string: session?.authorURL ?? ""), url.scheme == "https" {
            showingLiveCreator = true
            let browser = SFSafariViewController(url: url)
            browser.modalPresentationStyle = .fullScreen
            present(browser, animated: true)
        } else if supportsCreatorProfile {
            router.openCreator(of: card, from: self)
        } else {
            didTapToggleDescription()
        }
    }

    @objc private func didTapFollowAuthor() {
        perform(.follow, fallback: { [unowned self] in isFollowed.toggle(); return isFollowed })
    }

    /// Sends `action` to the core and toasts the result. Without a core `fallback` flips the local
    /// state and returns it; with one, an action the site does not offer says so instead of pretending.
    private func perform(_ action: PlayAction, fallback: (() -> Bool)? = nil) {
        guard let client = store.coreClient else {
            guard let fallback else { return }
            let on = fallback()
            rebuildInfoTab()
            ToastPresenter.show(action.toast(on: on), in: self)
            return
        }
        guard let actions, action.isOffered(by: actions, source: card.source) else {
            ToastPresenter.show(actions == nil ? "视频还在加载，稍后再试" : "这个内容暂不支持该操作", in: self)
            return
        }
        let on = action.on(from: actions)
        let target = card
        Task { [weak self] in
            do {
                let updated = try await PlaybackEngine.interact(action, on: on, card: target, client: client)
                guard let self, self.card == target else { return }
                self.actions = updated
                self.rebuildInfoTab()
                ToastPresenter.show(action.toast(on: on), in: self)
            } catch {
                guard let self else { return }
                ToastPresenter.show(PlaybackEngine.interactionFailure(error, source: target.source), in: self)
            }
        }
    }

    @objc private func didTapToggleDescription() {
        isDescriptionExpanded.toggle()
        rebuildInfoTab()
    }

    @objc private func didTapLikeAction() {
        perform(.like, fallback: { [unowned self] in isLiked.toggle(); return isLiked })
    }

    @objc private func didTapCoinAction() {
        perform(.coin)
    }

    @objc private func didTapTripleAction() {
        perform(.triple)
    }

    @objc private func didTapCollectAction() {
        guard actions?.canCollect == true else {
            // The site has no collection: the app's own library keeps it.
            let now = store.toggleCollection(card)
            rebuildInfoTab()
            ToastPresenter.show(now ? "已加入收藏" : "已移出收藏", in: self)
            return
        }
        perform(.collect)
    }

    @objc private func didTapShareAction(_ sender: UIView) {
        shareCurrentMedia(from: sender)
    }

    @objc private func didTapInlineEpisode(_ sender: UIButton) {
        playEpisode(sender.tag)
    }

    @objc private func didTapRelatedCard(_ sender: UIControl) {
        guard detail.related.indices.contains(sender.tag) else { return }
        let related = detail.related
        queue = VideoQueue(related, playing: related[sender.tag])
        switchToCard(related[sender.tag])
    }

    /// The season on stage: the one whose series id is the card's, else the one the detail marks.
    private var activeSeasonIndex: Int {
        detail.seasons.firstIndex { $0.seriesId == card.id } ?? detail.activeSeasonIndex
    }

    private func makeSeasonStrip() -> UIView {
        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(equalToConstant: 34).isActive = true
        attachSlideBackRequirement(to: scroll)

        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            stack.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
        ])

        let active = activeSeasonIndex
        for (idx, season) in detail.seasons.enumerated() {
            let selected = idx == active
            var cfg = UIButton.Configuration.filled()
            cfg.baseBackgroundColor = selected ? accentColor.withAlphaComponent(0.14) : PlayerPalette.wellBg
            cfg.baseForegroundColor = season.isUpcoming
                ? Theme.textTertiary
                : (selected ? accentColor : Theme.textPrimary)
            cfg.cornerStyle = .capsule
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14)
            cfg.attributedTitle = AttributedString(
                season.label,
                attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 13, weight: selected ? .bold : .medium)])
            )
            let btn = UIButton(type: .system)
            btn.configuration = cfg
            btn.tag = idx
            btn.addTarget(self, action: #selector(didTapSeason(_:)), for: .touchUpInside)
            stack.addArrangedSubview(btn)
        }
        return scroll
    }

    @objc private func didTapSeason(_ sender: UIButton) {
        guard detail.seasons.indices.contains(sender.tag), sender.tag != activeSeasonIndex else { return }
        let season = detail.seasons[sender.tag]
        guard !season.isUpcoming else {
            ToastPresenter.show("「\(season.label)」暂未上线", in: self)
            return
        }
        switchToCard(detail.card(for: season), keepingSeasons: detail.seasons)
    }

    @objc private func handleLibraryDidChange() {
        rebuildInfoTab()
    }
}

extension LongPlayerViewController: UIGestureRecognizerDelegate {
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === dismissCommentKeyboardTap {
            return commentInputField.isFirstResponder
        }
        if gestureRecognizer === tabBarPanGesture {
            guard isCollapsiblePortraitVideo, let pan = gestureRecognizer as? UIPanGestureRecognizer else {
                return false
            }
            let velocity = pan.velocity(in: view)
            return abs(velocity.y) > abs(velocity.x)
        }
        if gestureRecognizer === stageSingleTap {
            return !useGrid
        }
        if gestureRecognizer === stageDoubleTap {
            return !isScreenLocked && !useGrid
        }
        if gestureRecognizer === stagePan || gestureRecognizer === stageLongPress {
            return !isScreenLocked && !useGrid
        }
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gestureRecognizer === tabBarPanGesture {
            return isCollapsiblePortraitVideo
        }
        if gestureRecognizer === dismissCommentKeyboardTap {
            guard commentInputField.isFirstResponder else { return false }
            let pt = touch.location(in: commentFooterContainer)
            return !commentFooterContainer.bounds.contains(pt)
        }
        if gestureRecognizer === stageDoubleTap, isScreenLocked || useGrid {
            return false
        }
        var current: UIView? = touch.view
        while let view = current {
            if view is UIControl || view is AVRoutePickerView {
                return false
            }
            if view === tapOverlay {
                return true
            }
            current = view.superview
        }
        return true
    }
}

extension LongPlayerViewController: UIScrollViewDelegate {
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        if scrollView === tabsPagingScrollView {
            isProgrammaticTabScroll = false
            hasBuiltLiveChatForCurrentSwipe = false
            return
        }
        if scrollView === introScrollView || scrollView === commentsScrollView {
            isNestedScrollDragging = true
            nestedScrollLastOffsetY = scrollView.contentOffset.y
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if scrollView === tabsPagingScrollView {
            guard !isSyncingTabPagingOffset else { return }
            let width = scrollView.bounds.width
            guard width > 0 else { return }
            let progress = max(0, min(CGFloat(tabButtons.count - 1), scrollView.contentOffset.x / width))
            updateTabUnderline(progress: progress)
            updateCommentFooterForTabSwipe(progress: progress)
            if progress > 0.12 {
                if isLiveMode {
                    if !hasBuiltLiveChatForCurrentSwipe {
                        hasBuiltLiveChatForCurrentSwipe = true
                        rebuildCommentsTab(preservingScroll: true)
                    }
                } else {
                    loadCommentsIfNeeded()
                }
            }
            if !isProgrammaticTabScroll {
                let targetTab = Int(progress.rounded())
                if targetTab != activeTabIndex {
                    activeTabIndex = targetTab
                    refreshPortraitTabAppearance()
                    if activeTabIndex == 0 && commentInputField.isFirstResponder {
                        commentInputField.resignFirstResponder()
                    }
                }
            }
            return
        }
        if scrollView === introScrollView || scrollView === commentsScrollView {
            if handleNestedPortraitCollapseScroll(for: scrollView) {
                return
            }
        }
        guard scrollView === commentsScrollView, commentsHasMore, !isLoadingComments else { return }
        let remaining = scrollView.contentSize.height - scrollView.contentOffset.y - scrollView.bounds.height
        if remaining < 240 {
            loadMoreComments()
        }
    }

    func scrollViewWillEndDragging(
        _ scrollView: UIScrollView,
        withVelocity velocity: CGPoint,
        targetContentOffset: UnsafeMutablePointer<CGPoint>
    ) {
        guard scrollView === introScrollView || scrollView === commentsScrollView else { return }
        guard isCollapsiblePortraitVideo,
              portraitCollapseProgress > 0.001,
              portraitCollapseProgress < 0.999 else { return }
        let target = Self.resolvedPortraitCollapseTarget(
            currentProgress: portraitCollapseProgress,
            scrollVelocityY: velocity.y
        )
        let topOffsetY = -scrollView.adjustedContentInset.top
        targetContentOffset.pointee.y = max(topOffsetY, scrollView.contentOffset.y)
        setPortraitCollapseProgress(target, animated: true)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if scrollView === tabsPagingScrollView, !decelerate {
            finishTabPagingTransition()
            return
        }
        if scrollView === introScrollView || scrollView === commentsScrollView {
            isNestedScrollDragging = false
            if isCollapsiblePortraitVideo,
               portraitCollapseProgress > 0.001,
               portraitCollapseProgress < 0.999 {
                let target: CGFloat = portraitCollapseProgress >= 0.5 ? 1.0 : 0.0
                setPortraitCollapseProgress(target, animated: true)
            }
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        if scrollView === tabsPagingScrollView {
            finishTabPagingTransition()
        }
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        if scrollView === tabsPagingScrollView {
            isProgrammaticTabScroll = false
            finishTabPagingTransition()
        }
    }

    private func finishTabPagingTransition() {
        let width = tabsPagingScrollView.bounds.width
        if width > 0 {
            let page = Int(round(tabsPagingScrollView.contentOffset.x / width))
            activeTabIndex = max(0, min(tabButtons.count - 1, page))
        }
        hasBuiltLiveChatForCurrentSwipe = false
        if activeTabIndex == 1 {
            if isLiveMode {
                rebuildCommentsTab(preservingScroll: true)
            } else {
                loadCommentsIfNeeded()
            }
        }
        refreshPortraitTabAppearance()
        updateTabUnderline(animated: false)
        refreshInlineCommentFooter()
    }
}

extension LongPlayerViewController: UITextFieldDelegate {
    func textFieldDidBeginEditing(_ textField: UITextField) {
        refreshInlineSendButton()
    }

    func textFieldDidEndEditing(_ textField: UITextField) {
        textField.inputView = nil
        refreshCommentEmoteButton()
        refreshInlineSendButton()
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        postInlineComment()
        return false
    }
}

enum PlayerPalette {
    static let panelBg = Theme.dynamic(light: .white, dark: UIColor(hex: 0x0B0C10))
    static let wellBg = Theme.dynamic(light: UIColor(hex: 0xF5F6F8), dark: UIColor(hex: 0x181A20))
    static let inputBg = Theme.dynamic(light: UIColor(hex: 0xF1F2F3), dark: UIColor(hex: 0x181A20))
    static let actionIconIdle = Theme.dynamic(light: UIColor(hex: 0x61666D), dark: UIColor(white: 1.0, alpha: 0.72))
    static let actionCaptionIdle = Theme.dynamic(light: UIColor(hex: 0x61666D), dark: UIColor(white: 1.0, alpha: 0.56))
    static let linkBlue = Theme.dynamic(light: UIColor(hex: 0x1877C9), dark: UIColor(hex: 0x5CA9F8))
    static let warmBadgeBg = Theme.dynamic(light: UIColor(hex: 0xFF6633, alpha: 0.12), dark: UIColor(hex: 0xFF7A45, alpha: 0.18))
    static let warmBadgeInk = Theme.dynamic(light: UIColor(hex: 0xE65A2B), dark: UIColor(hex: 0xFF8C5A))
}

@MainActor
private final class PlayerPaddedBadgeLabel: UILabel {
    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = 3
        clipsToBounds = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: size.width + 8, height: size.height + 3)
    }

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.insetBy(dx: 4, dy: 0))
    }
}

// MARK: - Quality / Route / Episode Picker Sheet

@MainActor
final class LongPlayerPickerSheetController: UIViewController {
    private let headerTitleLabel = UILabel()
    private let closeButton = UIButton(type: .system)
    private let headerHairline = UIView()
    private let segmented = UISegmentedControl(items: ["画质与线路", "选集"])
    private let scrollView = UIScrollView()
    private let stack = UIStackView()

    private let qualities: [String]
    private let selectedQualityIndex: Int?
    private let audioQualities: [String]
    private let selectedAudioQuality: String
    private let audioTracks: [String]
    private let selectedAudioTrack: String
    private let subtitleLabels: [String]
    private let selectedSubtitleIndex: Int?
    private let routes: [MediaRoute]
    private var selectedRouteIndex: Int
    private let episodes: [EpisodeItem]
    private var selectedEpisodeIndex: Int
    private let isOffline: Bool
    private let accent: UIColor
    private let interfaceStyle: UIUserInterfaceStyle
    var batchDownload: EpisodeBatchDownloadSheetController?
    private let batchButton = UIButton(type: .system)
    private weak var currentButton: UIButton?
    /// The sheet settles on its height while it comes up, so the playing episode is centred until it has.
    private var hasAppeared = false

    private let onSelectQuality: (Int) -> Void
    private let onSelectAudioQuality: (Int) -> Void
    private let onSelectAudioTrack: (Int) -> Void
    private let onSelectSubtitle: (Int?) -> Void
    private let onSelectRoute: (Int) -> Void
    private let onSelectEpisode: (Int) -> Void

    init(
        initialSegment: Int,
        qualities: [String],
        selectedQualityIndex: Int?,
        audioQualities: [String],
        selectedAudioQuality: String,
        audioTracks: [String] = [],
        selectedAudioTrack: String = "",
        subtitleLabels: [String] = [],
        selectedSubtitleIndex: Int? = nil,
        routes: [MediaRoute],
        selectedRouteIndex: Int,
        episodes: [EpisodeItem],
        selectedEpisodeIndex: Int,
        isOffline: Bool = false,
        accent: UIColor,
        interfaceStyle: UIUserInterfaceStyle = .unspecified,
        onSelectQuality: @escaping (Int) -> Void,
        onSelectAudioQuality: @escaping (Int) -> Void,
        onSelectAudioTrack: @escaping (Int) -> Void = { _ in },
        onSelectSubtitle: @escaping (Int?) -> Void = { _ in },
        onSelectRoute: @escaping (Int) -> Void,
        onSelectEpisode: @escaping (Int) -> Void
    ) {
        self.qualities = qualities
        self.selectedQualityIndex = selectedQualityIndex
        self.audioQualities = audioQualities
        self.selectedAudioQuality = selectedAudioQuality
        self.audioTracks = audioTracks
        self.selectedAudioTrack = selectedAudioTrack
        self.subtitleLabels = subtitleLabels
        self.selectedSubtitleIndex = selectedSubtitleIndex
        self.onSelectAudioQuality = onSelectAudioQuality
        self.onSelectAudioTrack = onSelectAudioTrack
        self.onSelectSubtitle = onSelectSubtitle
        self.routes = routes
        self.selectedRouteIndex = selectedRouteIndex
        self.episodes = episodes
        self.selectedEpisodeIndex = selectedEpisodeIndex
        self.isOffline = isOffline
        self.accent = accent
        self.interfaceStyle = interfaceStyle
        self.onSelectQuality = onSelectQuality
        self.onSelectRoute = onSelectRoute
        self.onSelectEpisode = onSelectEpisode
        super.init(nibName: nil, bundle: nil)
        segmented.selectedSegmentIndex = episodes.count > 1 ? initialSegment : 0
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = interfaceStyle
        view.backgroundColor = Theme.canvas

        headerTitleLabel.text = episodes.count > 1 && segmented.selectedSegmentIndex == 1 ? (isOffline ? "选集 · 已下载 \(episodes.count) 集" : "选集 · 共 \(episodes.count) 集") : "播放设置"
        headerTitleLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        headerTitleLabel.textColor = Theme.textPrimary
        headerTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(headerTitleLabel)

        closeButton.setImage(
            UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)),
            for: .normal
        )
        closeButton.tintColor = Theme.textSecondary
        closeButton.backgroundColor = Theme.surfaceElevated
        closeButton.layer.cornerRadius = 14
        closeButton.clipsToBounds = true
        closeButton.accessibilityLabel = "关闭"
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.addTarget(self, action: #selector(didTapClose), for: .touchUpInside)
        view.addSubview(closeButton)

        headerHairline.backgroundColor = Theme.hairline
        headerHairline.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(headerHairline)

        segmented.translatesAutoresizingMaskIntoConstraints = false
        batchButton.setTitle("多选下载", for: .normal)
        batchButton.translatesAutoresizingMaskIntoConstraints = false
        batchButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.batchDownload?.show(from: self)
        }, for: .touchUpInside)
        view.addSubview(batchButton)
        segmented.isHidden = episodes.count <= 1
        segmented.addTarget(self, action: #selector(didChangeSegment), for: .valueChanged)
        view.addSubview(segmented)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)

        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)

        let px = 1.0 / max(traitCollection.displayScale, 2.0)
        NSLayoutConstraint.activate([
            headerTitleLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
            headerTitleLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 18),
            headerTitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: batchButton.leadingAnchor, constant: -8),
            batchButton.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -12),
            batchButton.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),

            closeButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            closeButton.centerYAnchor.constraint(equalTo: headerTitleLabel.centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 28),
            closeButton.heightAnchor.constraint(equalToConstant: 28),

            headerHairline.topAnchor.constraint(equalTo: headerTitleLabel.bottomAnchor, constant: 12),
            headerHairline.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerHairline.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            headerHairline.heightAnchor.constraint(equalToConstant: px),

            segmented.topAnchor.constraint(equalTo: headerHairline.bottomAnchor, constant: 12),
            segmented.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 18),
            segmented.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -18),

            scrollView.topAnchor.constraint(equalTo: segmented.isHidden ? headerHairline.bottomAnchor : segmented.bottomAnchor, constant: 14),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -18),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -28),
        ])

        rebuild()
    }

    @objc private func didTapClose() {
        dismiss(animated: true)
    }

    private func rebuild() {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        currentButton = nil
        batchButton.isHidden = batchDownload == nil || segmented.selectedSegmentIndex != 1
        if segmented.selectedSegmentIndex == 0 {
            let qTitle = UILabel()
            qTitle.text = "清晰度"
            qTitle.font = .systemFont(ofSize: 14, weight: .semibold)
            qTitle.textColor = Theme.textSecondary
            stack.addArrangedSubview(qTitle)

            for (idx, q) in qualities.enumerated() {
                let active = idx == selectedQualityIndex
                let btn = makeOptionRow(title: q, subtitle: active ? "当前选择" : "", active: active)
                btn.tag = idx
                if active {
                    btn.accessibilityTraits.insert(.selected)
                    currentButton = btn
                }
                btn.addTarget(self, action: #selector(didPickQuality(_:)), for: .touchUpInside)
                stack.addArrangedSubview(btn)
            }

            if audioQualities.count > 1 {
                let aTitle = UILabel()
                aTitle.text = "音质"
                aTitle.font = .systemFont(ofSize: 14, weight: .semibold)
                aTitle.textColor = Theme.textSecondary
                stack.addArrangedSubview(aTitle)

                for (idx, label) in audioQualities.enumerated() {
                    let active = label == selectedAudioQuality
                    let btn = makeOptionRow(title: label, subtitle: active ? "当前选择" : "", active: active)
                    btn.tag = idx
                    btn.addTarget(self, action: #selector(didPickAudioQuality(_:)), for: .touchUpInside)
                    stack.addArrangedSubview(btn)
                }
            }

            if audioTracks.count > 1 {
                let tTitle = UILabel()
                tTitle.text = "音轨"
                tTitle.font = .systemFont(ofSize: 14, weight: .semibold)
                tTitle.textColor = Theme.textSecondary
                stack.addArrangedSubview(tTitle)

                for (idx, label) in audioTracks.enumerated() {
                    let active = label == selectedAudioTrack
                    let btn = makeOptionRow(title: label, subtitle: active ? "当前选择" : "", active: active)
                    btn.tag = idx
                    btn.addTarget(self, action: #selector(didPickAudioTrack(_:)), for: .touchUpInside)
                    stack.addArrangedSubview(btn)
                }
            }

            if subtitleLabels.count > 1 {
                let sTitle = UILabel()
                sTitle.text = "字幕"
                sTitle.font = .systemFont(ofSize: 14, weight: .semibold)
                sTitle.textColor = Theme.textSecondary
                stack.addArrangedSubview(sTitle)

                let offActive = selectedSubtitleIndex == nil
                let offBtn = makeOptionRow(title: "关闭字幕", subtitle: offActive ? "当前选择" : "", active: offActive)
                offBtn.tag = -1
                offBtn.addTarget(self, action: #selector(didPickSubtitle(_:)), for: .touchUpInside)
                stack.addArrangedSubview(offBtn)

                for (idx, label) in subtitleLabels.enumerated() {
                    let active = selectedSubtitleIndex == idx
                    let btn = makeOptionRow(title: label, subtitle: active ? "当前选择" : "", active: active)
                    btn.tag = idx
                    btn.addTarget(self, action: #selector(didPickSubtitle(_:)), for: .touchUpInside)
                    stack.addArrangedSubview(btn)
                }
            }

            if routes.count > 1 {
                let rTitle = UILabel()
                rTitle.text = "播放线路"
                rTitle.font = .systemFont(ofSize: 14, weight: .semibold)
                rTitle.textColor = Theme.textSecondary
                stack.addArrangedSubview(rTitle)

                for (idx, route) in routes.enumerated() {
                    let active = idx == selectedRouteIndex
                    let btn = makeOptionRow(title: route.name, subtitle: route.qualityHint, active: active)
                    btn.tag = idx
                    btn.addTarget(self, action: #selector(didPickRoute(_:)), for: .touchUpInside)
                    stack.addArrangedSubview(btn)
                }
            }
        } else {
            let cols = 5
            let rows = Int(ceil(Double(episodes.count) / Double(cols)))
            for r in 0..<rows {
                let row = UIStackView()
                row.axis = .horizontal
                row.distribution = .fillEqually
                row.spacing = 8
                for c in 0..<cols {
                    let idx = r * cols + c
                    if idx < episodes.count {
                        let ep = episodes[idx]
                        let active = ep.index == selectedEpisodeIndex
                        let btn = UIButton(type: .system)
                        var cfg = UIButton.Configuration.filled()
                        cfg.baseBackgroundColor = active ? accent.withAlphaComponent(0.18) : Theme.surfaceElevated
                        cfg.baseForegroundColor = active ? accent : Theme.textPrimary
                        cfg.cornerStyle = .fixed
                        cfg.background.cornerRadius = 10
                        cfg.attributedTitle = AttributedString(
                            ep.hasSeason ? ep.label.replacingOccurrences(of: " ", with: "\n") : "\(ep.index + 1)",
                            attributes: AttributeContainer([.font: Theme.Font.tabularMeta(size: ep.hasSeason ? 12 : 14, weight: .semibold)])
                        )
                        btn.configuration = cfg
                        btn.tag = ep.index
                        if active {
                            btn.accessibilityTraits.insert(.selected)
                            currentButton = btn
                        }
                        btn.heightAnchor.constraint(equalToConstant: 44).isActive = true
                        btn.addTarget(self, action: #selector(didPickEpisode(_:)), for: .touchUpInside)
                        row.addArrangedSubview(btn)
                    } else {
                        row.addArrangedSubview(UIView())
                    }
                }
                stack.addArrangedSubview(row)
            }
        }
    }

    private func makeOptionRow(title: String, subtitle: String, active: Bool) -> UIButton {
        let btn = UIButton(type: .system)
        var cfg = UIButton.Configuration.filled()
        cfg.baseBackgroundColor = active ? accent.withAlphaComponent(0.16) : Theme.surfaceElevated
        cfg.baseForegroundColor = active ? accent : Theme.textPrimary
        cfg.cornerStyle = .fixed
        cfg.background.cornerRadius = 12
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
        let full = subtitle.isEmpty ? title : "\(title)  ·  \(subtitle)"
        cfg.attributedTitle = AttributedString(
            full,
            attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 14, weight: active ? .semibold : .medium)])
        )
        btn.configuration = cfg
        btn.contentHorizontalAlignment = .leading
        btn.heightAnchor.constraint(equalToConstant: 48).isActive = true
        return btn
    }

    @objc private func didChangeSegment() {
        headerTitleLabel.text = segmented.selectedSegmentIndex == 1 ? (isOffline ? "选集 · 已下载 \(episodes.count) 集" : "选集 · 共 \(episodes.count) 集") : "播放设置"
        rebuild()
        showCurrent()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if !hasAppeared { showCurrent() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        showCurrent()
        hasAppeared = true
    }

    /// Opens 选集 at the episode playing (#1476), and a plugin's 30-odd lines at the one playing (#1757), in the middle
    /// of the sheet. A short list stays at its top.
    private func showCurrent() {
        // The view's own pass comes before the stack's and the row's.
        for v in [scrollView, stack, currentButton?.superview] { v?.layoutIfNeeded() }
        var y: CGFloat = 0
        if let button = currentButton {
            y = button.convert(button.bounds, to: scrollView).midY - scrollView.bounds.height / 2
        }
        let end = max(0, scrollView.contentSize.height - scrollView.bounds.height)
        scrollView.contentOffset.y = min(max(0, y), end)
    }

    @objc private func didPickQuality(_ sender: UIButton) {
        guard qualities.indices.contains(sender.tag) else { return }
        onSelectQuality(sender.tag)
        dismiss(animated: true)
    }

    @objc private func didPickAudioQuality(_ sender: UIButton) {
        guard audioQualities.indices.contains(sender.tag) else { return }
        onSelectAudioQuality(sender.tag)
        dismiss(animated: true)
    }

    @objc private func didPickAudioTrack(_ sender: UIButton) {
        guard audioTracks.indices.contains(sender.tag) else { return }
        onSelectAudioTrack(sender.tag)
        dismiss(animated: true)
    }

    @objc private func didPickSubtitle(_ sender: UIButton) {
        if sender.tag < 0 {
            onSelectSubtitle(nil)
        } else if subtitleLabels.indices.contains(sender.tag) {
            onSelectSubtitle(sender.tag)
        }
        dismiss(animated: true)
    }

    @objc private func didPickRoute(_ sender: UIButton) {
        guard routes.indices.contains(sender.tag) else { return }
        selectedRouteIndex = sender.tag
        onSelectRoute(selectedRouteIndex)
        dismiss(animated: true)
    }

    @objc private func didPickEpisode(_ sender: UIButton) {
        selectedEpisodeIndex = sender.tag
        onSelectEpisode(sender.tag)
        dismiss(animated: true)
    }
}

@MainActor
private final class LongPlayerPassThroughView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}

@MainActor
final class PlayerPressControl: UIControl {
    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.14) {
                self.alpha = self.isHighlighted ? 0.58 : 1.0
            }
        }
    }
}

/// Official Bilibili-style hairline scrubber that renders a crisp 3pt track + 12pt thumb
/// consistently across all iOS versions without UISlider track-image quirks.
@MainActor
final class LongPlayerScrubberView: UIControl {
    var minimumValue: Float = 0 { didSet { setNeedsLayout() } }
    var maximumValue: Float = 1 { didSet { setNeedsLayout() } }
    var value: Float = 0 {
        didSet {
            let clamped = max(minimumValue, min(maximumValue, value))
            if clamped != value { value = clamped; return }
            setNeedsLayout()
        }
    }
    var minimumTrackTintColor: UIColor = UIColor(hex: 0xFB7299) {
        didSet { fillTrack.backgroundColor = minimumTrackTintColor }
    }
    var maximumTrackTintColor: UIColor = UIColor(white: 1.0, alpha: 0.42) {
        didSet { baseTrack.backgroundColor = maximumTrackTintColor }
    }

    /// The stretches 空降助手 colors, in the scrubber's values.
    var marks: [(range: ClosedRange<Float>, color: UIColor)] = [] {
        didSet {
            markViews.forEach { $0.removeFromSuperview() }
            markViews = marks.map { mark in
                let view = UIView()
                view.backgroundColor = mark.color
                view.isUserInteractionEnabled = false
                insertSubview(view, belowSubview: thumbView)
                return view
            }
            setNeedsLayout()
        }
    }

    private let baseTrack = UIView()
    private let fillTrack = UIView()
    private let thumbView = UIView()
    private var markViews: [UIView] = []
    private var isDraggingThumb = false
    private var seekTouch: SeekBarTouch?
    private static let inset: CGFloat = 6

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: 32)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isExclusiveTouch = true

        baseTrack.backgroundColor = maximumTrackTintColor
        baseTrack.layer.cornerRadius = 1.5
        baseTrack.isUserInteractionEnabled = false
        addSubview(baseTrack)

        fillTrack.backgroundColor = minimumTrackTintColor
        fillTrack.layer.cornerRadius = 1.5
        fillTrack.isUserInteractionEnabled = false
        addSubview(fillTrack)

        thumbView.backgroundColor = .white
        thumbView.isUserInteractionEnabled = false
        thumbView.layer.shadowColor = UIColor.black.cgColor
        thumbView.layer.shadowOpacity = 0.45
        thumbView.layer.shadowRadius = 2.5
        thumbView.layer.shadowOffset = CGSize(width: 0, height: 1)
        addSubview(thumbView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let thumbD: CGFloat = isDraggingThumb ? 14 : 11
        let trackH: CGFloat = isDraggingThumb ? 3.5 : 2.8
        let inset = thumbD * 0.5
        let usableW = max(0, bounds.width - thumbD)
        let span = max(0.0001, maximumValue - minimumValue)
        let fraction = CGFloat(max(0, min(1, (value - minimumValue) / span)))
        let midY = bounds.midY

        baseTrack.frame = CGRect(x: inset, y: midY - trackH * 0.5, width: usableW, height: trackH)
        baseTrack.layer.cornerRadius = trackH * 0.5

        let fillW = usableW * fraction
        fillTrack.frame = CGRect(x: inset, y: midY - trackH * 0.5, width: fillW, height: trackH)
        fillTrack.layer.cornerRadius = trackH * 0.5

        for (view, mark) in zip(markViews, marks) {
            let from = CGFloat((mark.range.lowerBound - minimumValue) / span), to = CGFloat((mark.range.upperBound - minimumValue) / span)
            view.frame = CGRect(x: inset + usableW * min(1, from), y: midY - trackH * 0.5, width: usableW * (min(1, to) - min(1, from)), height: trackH)
        }

        thumbView.frame = CGRect(x: inset + fillW - thumbD * 0.5, y: midY - thumbD * 0.5, width: thumbD, height: thumbD)
        thumbView.layer.cornerRadius = thumbD * 0.5
    }

    private var trackLength: CGFloat { max(1, bounds.width - Self.inset * 2) }

    private func drag(to fraction: CGFloat) {
        value = minimumValue + (maximumValue - minimumValue) * Float(max(0, min(1, fraction)))
        sendActions(for: .valueChanged)
    }

    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        isDraggingThumb = true
        setNeedsLayout()
        let progress = CGFloat((value - minimumValue) / max(0.0001, maximumValue - minimumValue))
        seekTouch = SeekBarTouch(at: touch.location(in: self).x, progress: progress)
        sendActions(for: .touchDown)
        return true
    }

    override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        if let to = seekTouch?.move(to: touch.location(in: self).x, length: trackLength) { drag(to: to) }
        return true
    }

    override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
        if let x = seekTouch?.tapX { drag(to: (x - Self.inset) / trackLength) }
        isDraggingThumb = false
        setNeedsLayout()
        sendActions(for: .touchUpInside)
    }

    override func cancelTracking(with event: UIEvent?) {
        isDraggingThumb = false
        setNeedsLayout()
        sendActions(for: .touchCancel)
    }
}

// MARK: - Mobile Stage Gesture HUD Views

@MainActor
private final class StageMeterHUDView: UIView {
    private let blurView = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    private let iconView = UIImageView()
    private let progressTrack = UIView()
    private let progressFill = UIView()
    private var fillWidthConstraint: NSLayoutConstraint!
    private let percentLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        alpha = 0
        isHidden = true

        blurView.overrideUserInterfaceStyle = .dark
        blurView.applyContinuousCorners(16)
        blurView.clipsToBounds = true
        blurView.layer.borderWidth = 0.5
        blurView.layer.borderColor = UIColor(white: 1.0, alpha: 0.16).cgColor
        blurView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(blurView)

        iconView.tintColor = .white
        iconView.contentMode = .scaleAspectFit
        iconView.translatesAutoresizingMaskIntoConstraints = false

        progressTrack.backgroundColor = UIColor(white: 1.0, alpha: 0.25)
        progressTrack.layer.cornerRadius = 2
        progressTrack.clipsToBounds = true
        progressTrack.translatesAutoresizingMaskIntoConstraints = false

        progressFill.backgroundColor = .white
        progressFill.layer.cornerRadius = 2
        progressFill.translatesAutoresizingMaskIntoConstraints = false
        progressTrack.addSubview(progressFill)

        percentLabel.font = Theme.Font.tabularMeta(size: 11, weight: .semibold)
        percentLabel.textColor = UIColor(white: 1.0, alpha: 0.9)
        percentLabel.textAlignment = .right
        percentLabel.translatesAutoresizingMaskIntoConstraints = false

        let stack = UIStackView(arrangedSubviews: [iconView, progressTrack, percentLabel])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        blurView.contentView.addSubview(stack)

        fillWidthConstraint = progressFill.widthAnchor.constraint(equalTo: progressTrack.widthAnchor, multiplier: 0.5)

        NSLayoutConstraint.activate([
            blurView.topAnchor.constraint(equalTo: topAnchor),
            blurView.leadingAnchor.constraint(equalTo: leadingAnchor),
            blurView.trailingAnchor.constraint(equalTo: trailingAnchor),
            blurView.bottomAnchor.constraint(equalTo: bottomAnchor),

            stack.topAnchor.constraint(equalTo: blurView.contentView.topAnchor, constant: 9),
            stack.bottomAnchor.constraint(equalTo: blurView.contentView.bottomAnchor, constant: -9),
            stack.leadingAnchor.constraint(equalTo: blurView.contentView.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: blurView.contentView.trailingAnchor, constant: -14),

            iconView.widthAnchor.constraint(equalToConstant: 17),
            iconView.heightAnchor.constraint(equalToConstant: 17),

            progressTrack.widthAnchor.constraint(equalToConstant: 108),
            progressTrack.heightAnchor.constraint(equalToConstant: 4),
            progressFill.leadingAnchor.constraint(equalTo: progressTrack.leadingAnchor),
            progressFill.topAnchor.constraint(equalTo: progressTrack.topAnchor),
            progressFill.bottomAnchor.constraint(equalTo: progressTrack.bottomAnchor),
            fillWidthConstraint,

            percentLabel.widthAnchor.constraint(equalToConstant: 32),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(symbol: String, progress: Float) {
        let clamped = CGFloat(min(max(progress, 0), 1))
        iconView.image = UIImage(
            systemName: symbol,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        )
        percentLabel.text = "\(Int(round(clamped * 100)))%"
        fillWidthConstraint.isActive = false
        fillWidthConstraint = progressFill.widthAnchor.constraint(equalTo: progressTrack.widthAnchor, multiplier: max(clamped, 0.001))
        fillWidthConstraint.isActive = true
        layoutIfNeeded()
    }

    func setVisible(_ visible: Bool, animated: Bool) {
        if visible { isHidden = false }
        let apply = { self.alpha = visible ? 1 : 0 }
        if animated {
            UIView.animate(withDuration: 0.18, delay: 0, options: [.beginFromCurrentState]) {
                apply()
            } completion: { _ in
                if !visible && self.alpha == 0 { self.isHidden = true }
            }
        } else {
            apply()
            if !visible { isHidden = true }
        }
    }
}

@MainActor
private final class StageCapsuleHUDView: UIView {
    private let blurView = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        alpha = 0
        isHidden = true

        blurView.overrideUserInterfaceStyle = .dark
        blurView.applyContinuousCorners(15)
        blurView.clipsToBounds = true
        blurView.layer.borderWidth = 0.5
        blurView.layer.borderColor = UIColor(white: 1.0, alpha: 0.18).cgColor
        blurView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(blurView)

        label.font = Theme.Font.tabularMeta(size: 12.5, weight: .semibold)
        label.textColor = .white
        label.translatesAutoresizingMaskIntoConstraints = false
        blurView.contentView.addSubview(label)

        NSLayoutConstraint.activate([
            blurView.topAnchor.constraint(equalTo: topAnchor),
            blurView.leadingAnchor.constraint(equalTo: leadingAnchor),
            blurView.trailingAnchor.constraint(equalTo: trailingAnchor),
            blurView.bottomAnchor.constraint(equalTo: bottomAnchor),

            label.topAnchor.constraint(equalTo: blurView.contentView.topAnchor, constant: 7),
            label.bottomAnchor.constraint(equalTo: blurView.contentView.bottomAnchor, constant: -7),
            label.leadingAnchor.constraint(equalTo: blurView.contentView.leadingAnchor, constant: 14),
            label.trailingAnchor.constraint(equalTo: blurView.contentView.trailingAnchor, constant: -14),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(text: String) {
        label.text = text
        setVisible(true, animated: true)
    }

    func setVisible(_ visible: Bool, animated: Bool) {
        if visible { isHidden = false }
        let apply = { self.alpha = visible ? 1 : 0 }
        if animated {
            UIView.animate(withDuration: 0.18, delay: 0, options: [.beginFromCurrentState]) {
                apply()
            } completion: { _ in
                if !visible && self.alpha == 0 { self.isHidden = true }
            }
        } else {
            apply()
            if !visible { isHidden = true }
        }
    }
}

@MainActor
private final class StageScrubPreviewHUDView: UIView {
    private let blurView = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    private let timeLabel = UILabel()
    private let deltaLabel = UILabel()
    private let chapterLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        alpha = 0
        isHidden = true

        blurView.overrideUserInterfaceStyle = .dark
        blurView.applyContinuousCorners(12)
        blurView.clipsToBounds = true
        blurView.layer.borderWidth = 0.5
        blurView.layer.borderColor = UIColor(white: 1.0, alpha: 0.18).cgColor
        blurView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(blurView)

        timeLabel.font = Theme.Font.tabularMeta(size: 15, weight: .bold)
        timeLabel.textColor = .white

        deltaLabel.font = Theme.Font.tabularMeta(size: 13, weight: .semibold)
        deltaLabel.textColor = UIColor(white: 1.0, alpha: 0.78)

        let topRow = UIStackView(arrangedSubviews: [timeLabel, deltaLabel])
        topRow.axis = .horizontal
        topRow.alignment = .firstBaseline
        topRow.spacing = 8

        chapterLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        chapterLabel.textColor = UIColor(white: 1.0, alpha: 0.76)
        chapterLabel.textAlignment = .center
        chapterLabel.lineBreakMode = .byTruncatingTail
        chapterLabel.isHidden = true

        let stack = UIStackView(arrangedSubviews: [topRow, chapterLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 3
        stack.translatesAutoresizingMaskIntoConstraints = false
        blurView.contentView.addSubview(stack)

        NSLayoutConstraint.activate([
            blurView.topAnchor.constraint(equalTo: topAnchor),
            blurView.leadingAnchor.constraint(equalTo: leadingAnchor),
            blurView.trailingAnchor.constraint(equalTo: trailingAnchor),
            blurView.bottomAnchor.constraint(equalTo: bottomAnchor),

            stack.topAnchor.constraint(equalTo: blurView.contentView.topAnchor, constant: 9),
            stack.bottomAnchor.constraint(equalTo: blurView.contentView.bottomAnchor, constant: -9),
            stack.leadingAnchor.constraint(equalTo: blurView.contentView.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: blurView.contentView.trailingAnchor, constant: -16),
            chapterLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 210),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(timeText: String, deltaText: String, chapterTitle: String?) {
        timeLabel.text = timeText
        deltaLabel.text = deltaText
        if let chapterTitle, !chapterTitle.isEmpty {
            chapterLabel.text = chapterTitle
            chapterLabel.isHidden = false
        } else {
            chapterLabel.isHidden = true
        }
    }

    func setVisible(_ visible: Bool, animated: Bool) {
        if visible { isHidden = false }
        let apply = { self.alpha = visible ? 1 : 0 }
        if animated {
            UIView.animate(withDuration: 0.16, delay: 0, options: [.beginFromCurrentState]) {
                apply()
            } completion: { _ in
                if !visible && self.alpha == 0 { self.isHidden = true }
            }
        } else {
            apply()
            if !visible { isHidden = true }
        }
    }
}

@MainActor
private final class StageSeekRippleView: UIView {
    private let iconView = UIImageView()
    private let label = UILabel()

    init(isForward: Bool) {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        backgroundColor = UIColor.black.withAlphaComponent(0.56)
        applyContinuousCorners(22)
        layer.borderWidth = 0.5
        layer.borderColor = UIColor(white: 1.0, alpha: 0.18).cgColor
        alpha = 0
        isHidden = true

        iconView.image = UIImage(
            systemName: isForward ? "goforward.10" : "gobackward.10",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        )
        iconView.tintColor = .white
        iconView.contentMode = .scaleAspectFit

        label.font = Theme.Font.tabularMeta(size: 13.5, weight: .bold)
        label.textColor = .white

        let stack = UIStackView(arrangedSubviews: isForward ? [label, iconView] : [iconView, label])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 44),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(text: String) {
        label.text = text
        isHidden = false
        transform = CGAffineTransform(scaleX: 0.88, y: 0.88)
        UIView.animate(
            withDuration: 0.2,
            delay: 0,
            usingSpringWithDamping: 0.72,
            initialSpringVelocity: 0.6,
            options: [.beginFromCurrentState]
        ) {
            self.alpha = 1
            self.transform = .identity
        }
    }

    func hide(animated: Bool) {
        let apply = {
            self.alpha = 0
            self.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
        }
        if animated {
            UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState]) {
                apply()
            } completion: { _ in
                if self.alpha == 0 {
                    self.isHidden = true
                    self.transform = .identity
                }
            }
        } else {
            apply()
            isHidden = true
            transform = .identity
        }
    }
}

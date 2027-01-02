import AVFoundation
import AVKit
import MediaPlayer
import UIKit

/// Timing rules shared by the video and audio players, kept pure so tests can pin them.
enum PlaybackMath {
    /// Where a VOD stream starts: the resume point, or past the intro when skipping it. As on the desktop, an
    /// episode too short for the rule is left alone; `durationSec` is 0 when unknown.
    static func startPosition(resumeSec: Int, skipIntroSec: Int, skipIntro: Bool, isLive: Bool, durationSec: Int = 0) -> Int {
        guard !isLive else { return 0 }
        let resume = max(0, resumeSec)
        if skipIntro, resume < skipIntroSec, durationSec == 0 || durationSec > skipIntroSec + 15 { return skipIntroSec }
        return resume
    }

    /// Whether playback reached the outro the core marked, which counts as the end.
    static func reachedOutro(positionSec: Double, durationSec: Double, skipOutroSec: Int, skipOutro: Bool, isLive: Bool) -> Bool {
        guard !isLive, skipOutro, skipOutroSec > 0, durationSec > Double(skipOutroSec + 30) else { return false }
        return positionSec >= durationSec - Double(skipOutroSec)
    }

    /// A finite whole second inside `0...duration` (any non-negative value when the duration is unknown).
    static func clampedSeconds(_ value: Double, durationSec: Double) -> Int {
        guard value.isFinite, value > 0 else { return 0 }
        guard durationSec.isFinite, durationSec > 0 else { return Int(value) }
        return Int(min(value, durationSec))
    }

    static func clampedRate(_ rate: Float) -> Float {
        min(max(rate, 0.5), 2.0)
    }

    /// 1.0x, 1.25x: two decimals only where the rate has them.
    static func rateLabel(_ rate: Float) -> String {
        String(format: abs(rate * 10 - round(rate * 10)) < 0.01 ? "%.1fx" : "%.2fx", rate)
    }

    static func clampedBoostRate(_ rate: Float) -> Float {
        min(max(rate, 0.5), 4.0)
    }

    /// The player volume for the core's loudness gain. `AVPlayer.volume` and `AVAudioMix` both
    /// stop at 1, so a gain above 1 plays at full volume rather than boosting.
    static func playerVolume(gain: Float, loudnessNorm: Bool, isLive: Bool) -> Float {
        guard loudnessNorm, !isLive, gain.isFinite, gain > 0 else { return 1 }
        return min(gain, 1)
    }
}

extension Notification.Name {
    /// A player started with sound and the others should pause. `object` is the poster's group:
    /// players in one group (the tiles of a live grid) keep playing together.
    static let myDouyinPlaybackWillStart = Notification.Name("MyDouyin.PlaybackWillStart")
}

/// Shows the player's picture, turned and mirrored as 画面方向 says.
final class PlayerVideoView: UIView {
    /// The picture is a view of its own: turning a view's own layer would move and resize the view with it.
    private final class PictureView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
    }

    private let picture = PictureView()

    var playerLayer: AVPlayerLayer { picture.layer as! AVPlayerLayer }

    /// Where the video shows in this view, turned as it is.
    var videoRect: CGRect { convert(playerLayer.videoRect, from: picture) }

    var orientation: VideoOrientation = .default {
        didSet {
            guard oldValue != orientation else { return }
            layoutPicture()
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        addSubview(picture)
        followSettings()
        NotificationCenter.default.addObserver(self, selector: #selector(followSettings), name: .myDouyinSettingsDidChange, object: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func followSettings() {
        orientation = AppStore.shared.videoOrientation
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutPicture()
    }

    private func layoutPicture() {
        let size = orientation.rotation.swapsDimensions ? CGSize(width: bounds.height, height: bounds.width) : bounds.size
        picture.bounds = CGRect(origin: .zero, size: size)
        picture.center = CGPoint(x: bounds.midX, y: bounds.midY)
        picture.transform = orientation.transform
    }
}

/// What to ask the core to play.
struct PlaybackRequest: Hashable, Sendable {
    var card: MediaCard
    var routeId: String = ""
    var episodeIndex: Int = 0
    var episodeId: String = ""
    var quality: String = ""
    var audioQuality: String = ""
    var audioTrack: String = ""
    var keepLive: Bool = false
    var livePreview: Bool = false
}

/// Explicit playback lifecycle state machine for `PlaybackEngine`.
enum PlaybackPhase: Equatable, Sendable {
    case idle
    case waitingCore
    case resolving
    case buffering
    case playing
    case paused
    case recovering(attempt: Int)
    case failed(String)
}

struct PlaybackState: Equatable {
    var phase: PlaybackPhase = .idle
    var isLoading = false
    var isBuffering = false
    /// The user's intent: true while playing or waiting to play.
    var isPlaying = false
    /// The first video frame is on screen, so the cover can go.
    var isReadyForDisplay = false
    var currentSec: Double = 0
    var durationSec: Double = 0
    var videoSize: CGSize = .zero
    var errorMessage: String?
    var session: PlaySessionData?
}

/// One video stream from the core on an `AVPlayer`: resolves the session, plays it, reports
/// progress, self-heals across background suspension / proxy interception / stalls, and always
/// releases the core's session (and its loopback proxy) when done.
@MainActor
final class PlaybackEngine: NSObject {
    static let progressInterval: TimeInterval = 5

    /// Tracks engines currently playing with `continuesInBackground == true` (听抖音 / 后台听视频),
    /// so `AppStore.handleDidEnterBackground()` keeps the Go core alive for active audio streams.
    private static var backgroundActiveIDs: Set<ObjectIdentifier> = []

    static var hasActiveBackgroundPlayback: Bool {
        !backgroundActiveIDs.isEmpty
    }

    let videoView = PlayerVideoView()
    var onStateChange: ((PlaybackState) -> Void)?
    /// A headset's pause (true) or play, for a screen that keeps its own; without it the engine does it.
    var onMediaKey: ((_ paused: Bool) -> Void)?
    /// The stream ended, or reached the outro the core marked.
    var onEnded: (() -> Void)?
    /// Called when the user taps restore on a Picture in Picture window.
    var onRestoreFromPiP: ((@escaping (Bool) -> Void) -> Void)?

    /// Short-form progressive feeds disable stall-wait and keep a 3s forward buffer for instant
    /// swipe startup; live and HLS streams always keep stall-wait enabled so AVPlayer never
    /// freezes after decoding frame 1 on live fMP4 playlists.
    var isShortForm: Bool = false {
        didSet {
            guard isShortForm != oldValue else { return }
            let keepWaits = Self.shouldWaitToMinimizeStalling(
                isShortForm: isShortForm,
                isLive: isCurrentStreamLive,
                isHLS: isCurrentStreamHLS
            )
            player.automaticallyWaitsToMinimizeStalling = keepWaits
            if let item = player.currentItem, !isCurrentStreamLive {
                item.preferredForwardBufferDuration = isShortForm ? 3.0 : 20.0
            }
        }
    }

    /// Only engines with `allowsAutomaticPiP == true` (e.g. `LongPlayerViewController`'s main engine)
    /// attach an `AVPictureInPictureController` with `canStartPictureInPictureAutomaticallyFromInline`.
    var allowsAutomaticPiP: Bool = false {
        didSet {
            guard allowsAutomaticPiP != oldValue else { return }
            syncPictureInPicture()
        }
    }

    private(set) var state = PlaybackState() {
        didSet {
            if state != oldValue {
                updateBackgroundPlaybackRegistration()
                onStateChange?(state)
                if state.session == nil { MediaKeys.shared.drop(self) } else if !isMuted { MediaKeys.shared.update(self) }
            }
        }
    }
    private(set) var request: PlaybackRequest?
    /// A finished download playing locally; Retry reattaches it instead of asking the core.
    private var offlineSession: PlaySessionData?
    private(set) var rate: Float = 1
    private(set) var temporaryBoostRate: Float?

    private var isCurrentStreamLive: Bool {
        state.session?.card.isLive == true || request?.card.isLive == true
    }

    private var isCurrentStreamHLS: Bool {
        guard let session = state.session else { return false }
        return Self.isHLSStream(session)
    }

    static func isHLSStream(_ session: PlaySessionData) -> Bool {
        if session.streamKind == .hls { return true }
        guard let ext = session.streamURL?.pathExtension.lowercased() else { return false }
        return ext == "m3u8" || ext == "m3u"
    }

    /// Live and HLS streams MUST keep `automaticallyWaitsToMinimizeStalling = true` in AVPlayer.
    /// Setting it to `false` with `playImmediately(atRate:)` on live FLV-fMP4 HLS streams causes
    /// AVPlayer to decode frame 1 and silently drop to `.paused` (`timeControlStatus == 0`) forever.
    static func shouldWaitToMinimizeStalling(isShortForm: Bool, isLive: Bool, isHLS: Bool) -> Bool {
        !isShortForm || isLive || isHLS
    }

    /// The actual playback rate applied to `AVPlayer` (live streams always play at 1.0x;
    /// temporary boost overrides `rate` for VOD).
    var activeRate: Float {
        if isCurrentStreamLive || state.session?.photoURLs.isEmpty == false { // music under pictures
            return 1.0
        }
        return temporaryBoostRate ?? rate
    }

    private var userMuted = false
    var isMuted: Bool {
        get { player.isMuted }
        set {
            userMuted = newValue
            player.isMuted = newValue
        }
    }

    /// Keeps the sound going when the app leaves the screen or the phone locks (听抖音 / 后台听视频);
    /// otherwise iOS pauses a video player in the background.
    var continuesInBackground: Bool {
        get { player.audiovisualBackgroundPlaybackPolicy == .continuesIfPossible }
        set {
            player.audiovisualBackgroundPlaybackPolicy = newValue ? .continuesIfPossible : .automatic
            updateBackgroundPlaybackRegistration()
        }
    }

    /// Non-background video playback without active/possible automatic PiP must pause immediately
    /// when the app resigns active (screen lock, app switcher, home gesture) rather than waiting
    /// for iOS background suspension or AVPlayer audio buffer drain (#1290).
    static func shouldPauseOnWillResignActive(
        continuesInBackground: Bool,
        allowsAutomaticPiP: Bool,
        isPiPPossible: Bool,
        isPiPActive: Bool
    ) -> Bool {
        guard !continuesInBackground, !isPiPActive else { return false }
        if allowsAutomaticPiP && isPiPPossible { return false }
        return true
    }

    /// Once the app enters the background, any engine that neither opts into background audio
    /// nor entered Picture in Picture must pause immediately (#1290).
    static func shouldPauseOnDidEnterBackground(
        continuesInBackground: Bool,
        isPiPActive: Bool
    ) -> Bool {
        !continuesInBackground && !isPiPActive
    }

    /// Exposes the underlying AVPlayer's live pause state for lifecycle regression tests.
    var isAVPlayerPaused: Bool {
        player.rate == 0 && player.timeControlStatus == .paused
    }

    /// Engines sharing a group do not pause each other; by default each engine is its own group.
    weak var group: AnyObject?

    private let store: AppStore
    private let player = AVPlayer()
    private var generation = 0
    private var loadTask: Task<Void, Never>?
    private var recoveryTask: Task<Void, Never>?
    private var stallWatchTask: Task<Void, Never>?
    private var pendingStartSec: Int?
    /// False until the stream has gone to where it starts: before that its position means nothing and a seek is lost.
    private(set) var isAtStart = false
    private var endedFired = false
    private var lastReport = Date.distantPast
    private var observations: [NSKeyValueObservation] = []
    private var itemObservations: [NSKeyValueObservation] = []
    private nonisolated(unsafe) var timeObserver: Any?
    private nonisolated(unsafe) var noteTokens: [NSObjectProtocol] = []
    private nonisolated(unsafe) var exclusivityToken: NSObjectProtocol?
    private nonisolated(unsafe) var lifecycleTokens: [NSObjectProtocol] = []
    private var pip: AVPictureInPictureController?
    private var resourceLoader: LoopbackAssetResourceLoader?
    private var attachedEndpoint: CoreEndpoint?
    private var retryCount = 0
    private var stallRecoveryCount = 0
    /// Whether the title has played: what fails before that fails to open (#1752).
    private var hasPlayed = false
    /// Resolved again since it last played for `lineHoldSec`: failing once more, a plugin's next line has its turn.
    private var resolvedAgain = false
    /// The plugin's lines that failed since then.
    private var failedLines: Set<String> = []
    private var playedSec = 0.0
    private var lastTickSec = 0.0
    /// Where the item goes to once it is ready.
    private var startSec: Int?
    private static let lineHoldSec = 30.0
    /// How long an on-demand stream may stand still with nothing more loaded, as on the desktop.
    var stallLimitSec = 10
    /// Whether a recovery first sees to it that the core still runs; a test's canned core is no real one.
    var revivesCore = true
    /// A plugin's line kept failing and the one of this name opens in its place.
    var onLineSwitch: ((String) -> Void)?
    private var forceBypassNextAttempt = false
    private var isPreparedWarm = false
    private var isRecoveringNow = false
    private var isAppInactive = false
    private var pausedForInactive = false
    private var wasPlayingBeforeBackground = false
    private var resumeAfterInterruption = false
    private var lastErrorSummary = "none"

    init(store: AppStore) {
        self.store = store
        self.rate = PlaybackMath.clampedRate(store.settings.defaultSpeed)
        super.init()
        player.automaticallyWaitsToMinimizeStalling = true
        videoView.playerLayer.player = player
        videoView.playerLayer.videoGravity = .resizeAspect
        observations = [
            player.observe(\.timeControlStatus) { [weak self] _, _ in
                Task { @MainActor in self?.syncPlayerStatus() }
            },
            videoView.playerLayer.observe(\.isReadyForDisplay) { [weak self] _, _ in
                Task { @MainActor in self?.syncPlayerStatus() }
            },
        ]
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 2), queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        exclusivityToken = NotificationCenter.default.addObserver(forName: .myDouyinPlaybackWillStart, object: nil, queue: .main) { [weak self] note in
            let poster = note.object.map { ObjectIdentifier($0 as AnyObject) }
            MainActor.assumeIsolated {
                guard let self, poster != ObjectIdentifier(self.group ?? self) else { return }
                self.pause()
            }
        }
        installLifecycleObservers()
    }

    deinit {
        noteTokens.forEach(NotificationCenter.default.removeObserver)
        lifecycleTokens.forEach(NotificationCenter.default.removeObserver)
        if let exclusivityToken { NotificationCenter.default.removeObserver(exclusivityToken) }
        let id = ObjectIdentifier(self)
        Task { @MainActor in PlaybackEngine.backgroundActiveIDs.remove(id) }
    }

    private func updateBackgroundPlaybackRegistration() {
        let id = ObjectIdentifier(self)
        if continuesInBackground && state.isPlaying && state.session != nil {
            Self.backgroundActiveIDs.insert(id)
        } else {
            Self.backgroundActiveIDs.remove(id)
        }
    }

    /// Tells the other players to pause, unless this one is muted.
    private func claimAudio() {
        guard !player.isMuted else { return }
        NotificationCenter.default.post(name: .myDouyinPlaybackWillStart, object: group ?? self)
    }

    /// The position the player is at right now, in seconds.
    var liveStreamState: LiveStreamState { player.currentItem.map(LiveStreamState.init(item:)) ?? LiveStreamState() }

    var currentSeconds: Double {
        let seconds = player.currentTime().seconds
        return seconds.isFinite ? max(0, seconds) : 0
    }

    // MARK: - Opening & Warm Preloading

    /// Asks the core for `request` and plays it, closing the stream before. `startAt` overrides
    /// the session's resume point. If the core is still starting, enters `.waitingCore` and
    /// awaits `store.media()` rather than dropping the request.
    func open(_ request: PlaybackRequest, startAt: Int? = nil, autoplay: Bool = true) {
        releaseSession(flush: true)
        generation += 1
        let token = generation
        self.request = request
        offlineSession = nil
        isPreparedWarm = false
        resetRecovery()
        lastErrorSummary = "none"
        pendingStartSec = startAt

        if store.usesMockData {
            state = PlaybackState(phase: .idle, isLoading: false, isPlaying: autoplay)
            return
        }

        if let repository = store.coreRepository {
            state = PlaybackState(phase: .resolving, isLoading: true, isPlaying: autoplay)
            startResolveTask(request: request, repository: repository, startAt: startAt, token: token)
        } else {
            state = PlaybackState(phase: .waitingCore, isLoading: true, isPlaying: autoplay)
            loadTask = Task { [weak self] in
                guard let self else { return }
                do {
                    _ = try await self.store.media()
                } catch {
                    guard token == self.generation, !(error is CancellationError) else { return }
                    self.fail(Self.message(for: error))
                    return
                }
                guard token == self.generation, !Task.isCancelled else { return }
                if self.store.usesMockData {
                    self.state = PlaybackState(phase: .idle, isLoading: false, isPlaying: self.state.isPlaying)
                    return
                }
                guard let repository = self.store.coreRepository else {
                    self.fail("内核未就绪，请稍后重试")
                    return
                }
                self.setPhase(.resolving)
                self.startResolveTask(request: request, repository: repository, startAt: startAt, token: token)
            }
        }
    }

    /// Resolves `/api/v1/play` and attaches `AVPlayerItem` muted & paused so `AVPlayer` decodes
    /// frame 0 into `videoView` ahead of a swipe without claiming audio or starting motion.
    func prepareWarm(_ request: PlaybackRequest, startAt: Int? = nil) {
        releaseSession(flush: state.currentSec > 1)
        generation += 1
        let token = generation
        self.request = request
        offlineSession = nil
        isPreparedWarm = true
        resetRecovery()
        lastErrorSummary = "none"
        pendingStartSec = startAt
        player.isMuted = true

        if store.usesMockData {
            state = PlaybackState(phase: .idle, isLoading: false, isPlaying: false)
            return
        }

        if let repository = store.coreRepository {
            state = PlaybackState(phase: .resolving, isLoading: true, isPlaying: false)
            startResolveTask(request: request, repository: repository, startAt: startAt, token: token)
        } else {
            state = PlaybackState(phase: .waitingCore, isLoading: true, isPlaying: false)
            loadTask = Task { [weak self] in
                guard let self else { return }
                _ = try? await self.store.media()
                guard token == self.generation, !Task.isCancelled else { return }
                if self.store.usesMockData {
                    self.state = PlaybackState(phase: .idle, isLoading: false, isPlaying: self.state.isPlaying)
                    return
                }
                guard let repository = self.store.coreRepository else { return }
                self.setPhase(.resolving)
                self.startResolveTask(request: request, repository: repository, startAt: startAt, token: token)
            }
        }
    }

    /// Promotes a warm-prepared slot (or paused slot) to active audible playback. If still
    /// resolving or buffering, sets `state.isPlaying = true` so playback starts the instant it attaches.
    func activatePrepared() {
        isPreparedWarm = false
        player.isMuted = userMuted
        var next = state
        next.isPlaying = true
        state = next

        if endedFired, state.session?.card.isLive == false {
            endedFired = false
            player.seek(to: .zero)
        }

        if player.currentItem != nil {
            Self.activateAudioSession(mode: .moviePlayback)
            claimAudio()
            player.playImmediately(atRate: activeRate)
            syncPlayerStatus()
        } else if loadTask == nil && recoveryTask == nil {
            if let offlineSession, let request {
                openOffline(offlineSession, card: request.card, startAt: pendingStartSec)
            } else if let request {
                open(request, startAt: pendingStartSec, autoplay: true)
            }
        }
    }

    /// Pauses cleanly for `FeedPlayerPool` without releasing the core session or clearing
    /// `player.currentItem`, preserving the last decoded frame for instant swipe-back.
    func pauseForPool() {
        stallWatchTask?.cancel()
        stallWatchTask = nil
        isPreparedWarm = false
        pausedForInactive = false
        wasPlayingBeforeBackground = false
        if state.isPlaying {
            reportProgress(flush: true)
        }
        player.pause()
        var next = state
        next.isPlaying = false
        next.isBuffering = false
        if next.phase == .playing || next.phase == .buffering {
            next.phase = .paused
        }
        state = next
    }

    private func startResolveTask(
        request: PlaybackRequest,
        repository: CoreMediaRepository,
        startAt: Int?,
        token: Int
    ) {
        let client = store.coreClient
        let wantQuality = store.wantedQuality(for: request.card)
        loadTask = Task { [weak self] in
            do {
                let session = try await repository.play(
                    request.card, routeId: request.routeId, episodeIndex: request.episodeIndex,
                    episodeId: request.episodeId, quality: request.quality, wantQuality: wantQuality,
                    audioQuality: request.audioQuality, audioTrack: request.audioTrack, keepLive: request.keepLive, livePreview: request.livePreview
                )
                guard let self, token == self.generation, !Task.isCancelled else {
                    if let client, !session.sessionId.isEmpty { try? await client.closePlay(sessionId: session.sessionId) }
                    return
                }
                self.loadTask = nil
                self.attach(session, startAt: startAt)
            } catch {
                guard let self, token == self.generation, !(error is CancellationError) else { return }
                self.loadTask = nil
                self.lastErrorSummary = Self.message(for: error)
                self.fail(Self.message(for: error))
            }
        }
    }

    /// Plays a finished download from disk or the core's local HLS bundle, without /api/v1/play.
    /// A nil `session` (the file is gone) shows the error instead.
    func openOffline(_ session: PlaySessionData?, card: MediaCard, startAt: Int? = nil) {
        releaseSession(flush: true)
        generation += 1
        request = PlaybackRequest(card: card)
        offlineSession = session
        isPreparedWarm = false
        resetRecovery()
        lastErrorSummary = "none"
        guard let session else {
            state = PlaybackState(
                phase: .failed("离线文件已不存在，请在片库「离线下载」里重新下载"),
                isLoading: false,
                isPlaying: true,
                errorMessage: "离线文件已不存在，请在片库「离线下载」里重新下载"
            )
            return
        }
        state = PlaybackState(phase: .buffering, isLoading: true, isPlaying: true)
        attach(session, startAt: startAt)
    }

    /// The title playing skips `introSec` and `outroSec` from now on (#1745).
    func setSkip(introSec: Int, outroSec: Int) {
        state.session?.skipIntroSec = introSec
        state.session?.skipOutroSec = outroSec
    }

    /// Opens the last request again, for a Retry button.
    func retry() {
        let position = isCurrentStreamLive ? nil : (state.currentSec > 1 ? Int(state.currentSec) : startSec)
        if let offlineSession, let request {
            openOffline(offlineSession, card: request.card, startAt: position)
            return
        }
        guard let request else { return }
        open(request, startAt: position)
    }

    /// Reopens the current stream at another quality, route or episode, keeping the position for a quality change.
    /// Another episode always plays: the one that just ended reads as paused (#1854).
    func reopen(_ change: (inout PlaybackRequest) -> Void, keepPosition: Bool) {
        guard var next = request else { return }
        change(&next)
        let position = keepPosition && !(state.session?.card.isLive ?? false) ? Int(currentSeconds) : nil
        open(next, startAt: position, autoplay: state.isPlaying || !keepPosition)
    }

    /// Switches to the quality the user picked, which the platform's next videos or rooms start in too (#1577).
    func switchQuality(_ quality: PlayOptionItem) {
        guard let request else { return }
        store.pickQuality(quality.label, for: request.card)
        reopen({ $0.quality = quality.id }, keepPosition: true)
    }

    /// Switches to a route. A plugin's qualities are its lines, which the core puts before the route: the one picked
    /// before would go on playing (#1516, #1757).
    func switchRoute(_ id: String) {
        guard let card = request?.card else { return }
        if card.source.isPlugin { store.forgetPickedQuality(for: card) }
        reopen({
            $0.routeId = id
            $0.episodeId = ""
            if card.source.isPlugin { $0.quality = "" }
        }, keepPosition: true)
    }

    private func attach(_ session: PlaySessionData, startAt: Int?) {
        var next = state
        next.session = session
        next.durationSec = Double(session.durationSec)
        state = next

        guard let url = session.streamURL else {
            fail("内核没有返回可播放的地址")
            return
        }

        attachedEndpoint = store.coreState.endpoint
        let isLive = session.card.isLive
        let isHLS = Self.isHLSStream(session)
        player.automaticallyWaitsToMinimizeStalling = Self.shouldWaitToMinimizeStalling(
            isShortForm: isShortForm,
            isLive: isLive,
            isHLS: isHLS
        )

        let shouldBypass = store.loopbackProxyIntercepted || forceBypassNextAttempt
        let (asset, loader) = LoopbackAssetResourceLoader.makeAsset(
            for: url,
            headers: session.headers,
            forceProxyBypass: shouldBypass
        )
        resourceLoader?.invalidate()
        resourceLoader = loader

        let item = AVPlayerItem(asset: asset)
        if isLive {
            // Let AVPlayer manage its own live buffer window (matching macOS live_darwin.go).
            // Forcing a large forward buffer fights short-fragment (400ms) FLV-fMP4 playlists.
            item.preferredForwardBufferDuration = 0
        } else {
            item.preferredForwardBufferDuration = isShortForm ? 3.0 : 20.0
        }
        observe(item)
        endedFired = false
        lastReport = Date()
        pendingStartSec = isLive ? nil : (startAt ?? PlaybackMath.startPosition(
            resumeSec: session.resumePositionSec, skipIntroSec: session.skipIntroSec,
            skipIntro: store.settings.skipIntroOutro, isLive: false, durationSec: session.durationSec
        ))
        startSec = pendingStartSec
        isAtStart = false
        player.replaceCurrentItem(with: item)
        applyVolume()

        if state.isPlaying {
            isPreparedWarm = false
            player.isMuted = userMuted
            if shouldSuppressAutoplayForLifecycle {
                wasPlayingBeforeBackground = true
                pausedForInactive = true
                player.pause()
                setPhase(.paused)
            } else {
                Self.activateAudioSession(mode: .moviePlayback)
                claimAudio()
                setPhase(.buffering)
                player.playImmediately(atRate: activeRate)
                watchForStall()
            }
        } else {
            player.pause()
            if isPreparedWarm {
                player.isMuted = true
            }
            setPhase(.paused)
        }
        syncPictureInPicture()
    }

    private func syncPictureInPicture() {
        if allowsAutomaticPiP {
            if pip == nil, AVPictureInPictureController.isPictureInPictureSupported() {
                let controller = AVPictureInPictureController(playerLayer: videoView.playerLayer)
                controller?.delegate = self
                controller?.canStartPictureInPictureAutomaticallyFromInline = true
                pip = controller
            } else {
                pip?.delegate = self
                pip?.canStartPictureInPictureAutomaticallyFromInline = true
            }
        } else if let pip {
            pip.canStartPictureInPictureAutomaticallyFromInline = false
            if pip.isPictureInPictureActive {
                pip.stopPictureInPicture()
            }
            pip.delegate = nil
            self.pip = nil
        }
    }

    private func observe(_ item: AVPlayerItem) {
        itemObservations = [
            item.observe(\.status) { [weak self] _, _ in
                Task { @MainActor in self?.itemStatusChanged() }
            },
            item.observe(\.presentationSize) { [weak self] item, _ in
                let size = item.presentationSize
                Task { @MainActor in
                    guard let self, size.width > 0, size.height > 0, self.state.videoSize != size else { return }
                    self.state.videoSize = size
                }
            },
        ]
        noteTokens.forEach(NotificationCenter.default.removeObserver)
        noteTokens = [
            NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.fireEnded() }
            },
            NotificationCenter.default.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.handleItemFailure(item: self?.player.currentItem, fallbackMessage: "播放中断，请重试") }
            },
            NotificationCenter.default.addObserver(forName: AVPlayerItem.playbackStalledNotification, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.handlePlaybackStalled() }
            },
        ]
    }

    private func itemStatusChanged() {
        guard let item = player.currentItem else { return }
        switch item.status {
        case .readyToPlay:
            var next = state
            next.isLoading = false
            if item.presentationSize.width > 0, item.presentationSize.height > 0 {
                next.videoSize = item.presentationSize
            }
            state = next
            if let start = pendingStartSec, start > 0, !isCurrentStreamLive {
                player.seek(to: CMTime(seconds: Double(start), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak item] _ in
                    Task { @MainActor in
                        if let self, self.player.currentItem === item { self.isAtStart = true }
                    }
                }
            } else {
                isAtStart = true
            }
            pendingStartSec = nil
            if state.isPlaying && player.timeControlStatus == .paused {
                if shouldSuppressAutoplayForLifecycle {
                    wasPlayingBeforeBackground = true
                    pausedForInactive = true
                } else {
                    player.playImmediately(atRate: activeRate)
                }
            }
            syncPlayerStatus()
        case .failed:
            handleItemFailure(item: item, fallbackMessage: "无法播放这个视频")
        default:
            break
        }
    }

    private func fail(_ message: String) {
        stallWatchTask?.cancel()
        stallWatchTask = nil
        lastErrorSummary = message
        setPhase(.failed(message))
    }

    private func setPhase(_ phase: PlaybackPhase) {
        var next = state
        next.phase = phase
        switch phase {
        case .idle:
            next.isLoading = false
            next.isBuffering = false
            next.isPlaying = false
            next.errorMessage = nil
        case .waitingCore, .resolving:
            next.isLoading = true
            next.isBuffering = false
            next.errorMessage = nil
        case .buffering:
            next.isLoading = false
            next.isBuffering = true
            next.errorMessage = nil
        case .playing:
            next.isLoading = false
            next.isBuffering = false
            next.errorMessage = nil
        case .paused:
            next.isLoading = false
            next.isBuffering = false
            next.errorMessage = nil
        case .recovering:
            next.isLoading = false
            next.isBuffering = true
            next.errorMessage = nil
        case .failed(let message):
            next.isLoading = false
            next.isBuffering = false
            next.errorMessage = message
        }
        state = next
    }

    // MARK: - Auto-Recovery & Hardware/Lifecycle Observers

    private var shouldSuppressAutoplayForLifecycle: Bool {
        guard isAppInactive else { return false }
        return Self.shouldPauseOnWillResignActive(
            continuesInBackground: continuesInBackground,
            allowsAutomaticPiP: allowsAutomaticPiP,
            isPiPPossible: pip?.isPictureInPicturePossible == true,
            isPiPActive: pip?.isPictureInPictureActive == true
        )
    }

    private func installLifecycleObservers() {
        let center = NotificationCenter.default
        lifecycleTokens = [
            center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.handleWillResignActive() }
            },
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.handleDidBecomeActive() }
            },
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.handleDidEnterBackground() }
            },
            center.addObserver(forName: .myDouyinWillEnterForeground, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.handleWillEnterForeground() }
            },
            center.addObserver(forName: .myDouyinCoreDidRecover, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.handleCoreDidRecover() }
            },
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
                let typeRaw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                let optionsRaw = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
                MainActor.assumeIsolated {
                    self?.handleAudioInterruption(typeRaw: typeRaw, optionsRaw: optionsRaw)
                }
            },
            center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
                let reasonRaw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
                MainActor.assumeIsolated {
                    self?.handleAudioRouteChange(reasonRaw: reasonRaw)
                }
            },
            center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.handleMediaServicesReset() }
            },
        ]
    }

    private func handleItemFailure(item: AVPlayerItem?, fallbackMessage: String) {
        let detail = Self.describeItemError(item: item) ?? fallbackMessage
        lastErrorSummary = detail

        let midPlay = hasPlayed && !isCurrentStreamLive
        guard offlineSession == nil,
              let currentRequest = request,
              midPlay || retryCount < 2 else {
            fail(item?.error?.localizedDescription ?? fallbackMessage)
            return
        }

        let streamURL = state.session?.streamURL
        let isLoopback = streamURL.map(LoopbackAssetResourceLoader.isLoopbackURL) ?? false
        let isHLS = state.session.map(Self.isHLSStream) ?? false
        retryCount += 1
        let attempt = retryCount
        if attempt == 1, isLoopback, !isHLS, resourceLoader == nil {
            forceBypassNextAttempt = true
        }
        if midPlay {
            if !recoverMidPlay() { fail(item?.error?.localizedDescription ?? fallbackMessage) }
            return
        }
        let resumePos = isCurrentStreamLive ? nil : (currentSeconds > 1 ? Int(currentSeconds) : pendingStartSec)
        triggerSilentRecovery(
            request: currentRequest,
            attempt: attempt,
            resumeSec: resumePos,
            shouldPlay: state.isPlaying,
            recoverCore: isLoopback || attempt == 1
        )
    }

    private func resetRecovery() {
        retryCount = 0
        stallRecoveryCount = 0
        forceBypassNextAttempt = false
        isRecoveringNow = false
        hasPlayed = false
        resolvedAgain = false
        failedLines = []
        playedSec = 0
        startSec = nil
    }

    /// Resolves an on-demand title that broke or stands still again where it got to, as leaving it and coming back
    /// does. When that did not help, the plugin's next line opens. False when nothing is left to try (#1752).
    private func recoverMidPlay() -> Bool {
        guard var next = request, !isRecoveringNow else { return false }
        if resolvedAgain {
            guard let line = nextPluginLine() else { return false }
            next.quality = line.id
            request = next
            onLineSwitch?(line.label)
        }
        resolvedAgain = true
        playedSec = 0
        triggerSilentRecovery(
            request: next, attempt: 1,
            resumeSec: isAtStart ? Int(currentSeconds) : startSec,
            shouldPlay: state.isPlaying, recoverCore: true
        )
        return true
    }

    /// The line after the one playing that has not failed yet, as the desktop's 自动换线路.
    private func nextPluginLine() -> PlayOptionItem? {
        guard let session = state.session, session.card.source.isPlugin else { return nil }
        let lines = session.qualities
        let playing = lines.firstIndex(where: \.active)
        if let playing { failedLines.insert(lines[playing].id) }
        let after = (playing ?? -1) + 1
        let next = (lines[after...] + lines[..<after]).first { !failedLines.contains($0.id) }
        // The plugin may open another line than this one: it has had its turn all the same.
        if let next { failedLines.insert(next.id) }
        return next
    }

    /// Waits while an on-demand stream stands still, and recovers it once nothing more has loaded for `stallLimitSec`:
    /// a slow connection still brings something, one that hangs does not.
    private func watchForStall() {
        guard stallWatchTask == nil, hasPlayed, state.isPlaying, !isCurrentStreamLive, offlineSession == nil, !isRecoveringNow else { return }
        let token = generation
        stallWatchTask = Task { [weak self] in
            var stood = 0
            var last = (0.0, 0.0)
            while true {
                try? await Task.sleepCompat(seconds: 1)
                guard let self, !Task.isCancelled, token == self.generation else { return }
                guard self.state.isPlaying, !self.isRecoveringNow, self.player.timeControlStatus != .playing else {
                    self.stallWatchTask = nil
                    return
                }
                // A short clip does not wait for data but stops, and stays stopped when it comes.
                let waits = self.player.timeControlStatus == .waitingToPlayAtSpecifiedRate
                let loaded = self.player.currentItem?.loadedTimeRanges.last?.timeRangeValue.end.seconds ?? 0
                let now = (self.currentSeconds, waits ? loaded : 0)
                stood = now == last && UIApplication.shared.applicationState == .active ? stood + 1 : 0
                last = now
                if stood >= (waits ? self.stallLimitSec : 4) {
                    self.stallWatchTask = nil
                    _ = self.recoverMidPlay()
                    return
                }
            }
        }
    }

    private func handlePlaybackStalled() {
        guard isCurrentStreamLive else { return watchForStall() }
        guard state.isPlaying,
              offlineSession == nil,
              request != nil,
              !isRecoveringNow,
              stallRecoveryCount < 1,
              UIApplication.shared.applicationState == .active else {
            return
        }
        stallWatchTask?.cancel()
        let startPosition = currentSeconds
        let token = generation
        stallWatchTask = Task { [weak self] in
            try? await Task.sleepCompat(seconds: 4)
            guard let self, !Task.isCancelled, token == self.generation else { return }
            guard self.state.isPlaying,
                  !self.isRecoveringNow,
                  UIApplication.shared.applicationState == .active,
                  let currentRequest = self.request,
                  abs(self.currentSeconds - startPosition) < 0.25 else {
                return
            }
            self.stallRecoveryCount += 1
            self.triggerSilentRecovery(
                request: currentRequest,
                attempt: max(1, self.retryCount + 1),
                resumeSec: nil,
                shouldPlay: true,
                recoverCore: true
            )
        }
    }

    private func handleWillResignActive() {
        isAppInactive = true
        guard Self.shouldPauseOnWillResignActive(
            continuesInBackground: continuesInBackground,
            allowsAutomaticPiP: allowsAutomaticPiP,
            isPiPPossible: pip?.isPictureInPicturePossible == true,
            isPiPActive: pip?.isPictureInPictureActive == true
        ) else {
            return
        }
        stallWatchTask?.cancel()
        stallWatchTask = nil
        if state.isPlaying {
            wasPlayingBeforeBackground = true
            pausedForInactive = true
        }
        player.pause()
    }

    private func handleDidEnterBackground() {
        isAppInactive = true
        if state.isPlaying {
            wasPlayingBeforeBackground = true
        }
        pausedForInactive = false
        stallWatchTask?.cancel()
        stallWatchTask = nil
        guard Self.shouldPauseOnDidEnterBackground(
            continuesInBackground: continuesInBackground,
            isPiPActive: pip?.isPictureInPictureActive == true
        ) else {
            return
        }
        MediaKeys.shared.leaveScreen(self)
        player.pause()
        if wasPlayingBeforeBackground {
            reportProgress(flush: true)
        }
    }

    private func handleDidBecomeActive() {
        isAppInactive = false
        guard pausedForInactive else { return }
        pausedForInactive = false
        wasPlayingBeforeBackground = false
        guard state.isPlaying,
              !isRecoveringNow,
              player.currentItem != nil,
              player.timeControlStatus == .paused else {
            return
        }
        Self.activateAudioSession(mode: .moviePlayback)
        claimAudio()
        player.playImmediately(atRate: activeRate)
        syncPlayerStatus()
    }

    private func handleWillEnterForeground() {
        MediaKeys.shared.returnToScreen(self)
        isAppInactive = false
        pausedForInactive = false
        let shouldResume = wasPlayingBeforeBackground
        wasPlayingBeforeBackground = false
        if offlineSession != nil {
            if shouldResume, state.isPlaying, player.currentItem != nil, player.timeControlStatus == .paused {
                Self.activateAudioSession(mode: .moviePlayback)
                claimAudio()
                player.playImmediately(atRate: activeRate)
                syncPlayerStatus()
            }
            return
        }
        guard request != nil, !isRecoveringNow else { return }
        let token = generation
        Task { [weak self] in
            guard let self else { return }
            _ = await self.store.recoverCoreIfNeeded(force: false)
            guard token == self.generation,
                  let currentRequest = self.request,
                  self.offlineSession == nil,
                  !self.isRecoveringNow else {
                return
            }
            let endpointChanged = self.attachedEndpoint != nil && self.store.coreState.endpoint != self.attachedEndpoint
            let itemFailed = self.player.currentItem?.status == .failed
            let phaseFailed: Bool
            if case .failed = self.state.phase { phaseFailed = true } else { phaseFailed = false }
            let isStalled = shouldResume && self.player.currentItem != nil && self.player.timeControlStatus == .waitingToPlayAtSpecifiedRate

            if endpointChanged || itemFailed || phaseFailed || isStalled {
                let resumePos = self.isCurrentStreamLive ? nil : (self.currentSeconds > 1 ? Int(self.currentSeconds) : self.pendingStartSec)
                self.triggerSilentRecovery(
                    request: currentRequest,
                    attempt: max(1, self.retryCount + 1),
                    resumeSec: resumePos,
                    shouldPlay: shouldResume,
                    recoverCore: false
                )
            } else if shouldResume, self.state.isPlaying, self.player.currentItem != nil, self.player.timeControlStatus == .paused {
                Self.activateAudioSession(mode: .moviePlayback)
                self.claimAudio()
                self.player.playImmediately(atRate: self.activeRate)
            }
        }
    }

    private func handleCoreDidRecover() {
        guard let currentRequest = request, offlineSession == nil, !isRecoveringNow else { return }
        let endpointChanged = attachedEndpoint != nil && store.coreState.endpoint != attachedEndpoint
        let itemFailed = player.currentItem?.status == .failed
        let isStalled = state.isPlaying && player.currentItem != nil && player.timeControlStatus == .waitingToPlayAtSpecifiedRate
        guard endpointChanged || itemFailed || isStalled else { return }
        let shouldPlay = wasPlayingBeforeBackground || state.isPlaying
        wasPlayingBeforeBackground = false
        let resumePos = isCurrentStreamLive ? nil : (currentSeconds > 1 ? Int(currentSeconds) : pendingStartSec)
        triggerSilentRecovery(
            request: currentRequest,
            attempt: max(1, retryCount + 1),
            resumeSec: resumePos,
            shouldPlay: shouldPlay,
            recoverCore: false
        )
    }

    private func handleAudioInterruption(typeRaw: UInt?, optionsRaw: UInt?) {
        guard let typeRaw, let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else { return }
        switch type {
        case .began:
            if state.isPlaying {
                resumeAfterInterruption = true
                pause()
            }
        case .ended:
            let shouldResume = resumeAfterInterruption
            resumeAfterInterruption = false
            guard shouldResume,
                  let optionsRaw,
                  AVAudioSession.InterruptionOptions(rawValue: optionsRaw).contains(.shouldResume),
                  player.currentItem != nil else {
                return
            }
            Self.activateAudioSession(mode: .moviePlayback)
            play()
        @unknown default:
            break
        }
    }

    private func handleAudioRouteChange(reasonRaw: UInt?) {
        guard let reasonRaw,
              let reason = AVAudioSession.RouteChangeReason(rawValue: reasonRaw),
              reason == .oldDeviceUnavailable else {
            return
        }
        pause()
    }

    private func handleMediaServicesReset() {
        guard let currentRequest = request else { return }
        let shouldPlay = state.isPlaying
        let resumePos = isCurrentStreamLive ? nil : (currentSeconds > 1 ? Int(currentSeconds) : pendingStartSec)
        if let offlineSession {
            openOffline(offlineSession, card: currentRequest.card, startAt: resumePos)
            if !shouldPlay { pause() }
            return
        }
        triggerSilentRecovery(
            request: currentRequest,
            attempt: 1,
            resumeSec: resumePos,
            shouldPlay: shouldPlay,
            recoverCore: true
        )
    }

    private func triggerSilentRecovery(
        request: PlaybackRequest,
        attempt: Int,
        resumeSec: Int?,
        shouldPlay: Bool,
        recoverCore: Bool
    ) {
        guard !isRecoveringNow else { return }
        isRecoveringNow = true
        stallWatchTask?.cancel()
        stallWatchTask = nil
        loadTask?.cancel()
        loadTask = nil
        recoveryTask?.cancel()

        // Drop old notifications so the failed item never fires duplicates, while keeping the last
        // rendered video frame on `AVPlayerLayer` until the replacement item attaches.
        itemObservations.removeAll()
        noteTokens.forEach(NotificationCenter.default.removeObserver)
        noteTokens.removeAll()
        player.pause()
        if let oldId = state.session?.sessionId, !oldId.isEmpty, let client = store.coreClient {
            Task { try? await client.closePlay(sessionId: oldId) }
        }

        generation += 1
        let token = generation
        var recoveringState = state
        recoveringState.isPlaying = shouldPlay
        state = recoveringState
        setPhase(.recovering(attempt: attempt))

        recoveryTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if token == self.generation {
                    self.isRecoveringNow = false
                    self.recoveryTask = nil
                }
            }
            if recoverCore, self.revivesCore {
                _ = await self.store.recoverCoreIfNeeded(force: false)
            }
            guard token == self.generation, !Task.isCancelled else { return }
            if self.store.coreRepository == nil, !self.store.usesMockData {
                _ = try? await self.store.media()
            }
            guard token == self.generation, !Task.isCancelled,
                  let repository = self.store.coreRepository else {
                if token == self.generation {
                    self.fail("内核连接恢复失败，请重试")
                }
                return
            }
            let client = self.store.coreClient
            do {
                let session = try await repository.play(
                    request.card, routeId: request.routeId, episodeIndex: request.episodeIndex,
                    episodeId: request.episodeId, quality: request.quality, wantQuality: self.store.wantedQuality(for: request.card),
                    audioQuality: request.audioQuality, audioTrack: request.audioTrack, keepLive: request.keepLive, livePreview: request.livePreview
                )
                guard token == self.generation, !Task.isCancelled else {
                    if let client, !session.sessionId.isEmpty { try? await client.closePlay(sessionId: session.sessionId) }
                    return
                }
                self.isRecoveringNow = false
                self.recoveryTask = nil
                self.attach(session, startAt: resumeSec)
            } catch {
                guard token == self.generation, !(error is CancellationError) else { return }
                // A line asked for by name is the only one tried. Left to choose, the plugin goes through them all.
                if request.card.source.isPlugin, !request.card.isLive, !(request.quality.isEmpty && request.routeId.isEmpty) {
                    var anyLine = request
                    anyLine.quality = ""
                    anyLine.routeId = ""
                    self.request = anyLine
                    self.isRecoveringNow = false
                    self.triggerSilentRecovery(
                        request: anyLine, attempt: attempt, resumeSec: resumeSec, shouldPlay: self.state.isPlaying, recoverCore: false
                    )
                    return
                }
                self.fail(Self.message(for: error))
            }
        }
    }

    // MARK: - Controls

    func play() {
        isPreparedWarm = false
        player.isMuted = userMuted
        var next = state
        next.isPlaying = true
        state = next
        if endedFired, state.session?.card.isLive == false {
            endedFired = false
            player.seek(to: .zero)
        }
        Self.activateAudioSession(mode: .moviePlayback)
        claimAudio()
        player.playImmediately(atRate: activeRate)
        syncPlayerStatus()
    }

    func pause() {
        stallWatchTask?.cancel()
        stallWatchTask = nil
        pausedForInactive = false
        wasPlayingBeforeBackground = false
        guard state.isPlaying else { return }
        var next = state
        next.isPlaying = false
        state = next
        player.pause()
        reportProgress(flush: true)
        if player.currentItem != nil {
            setPhase(.paused)
        }
    }

    func togglePlayPause() {
        state.isPlaying ? pause() : play()
    }

    func seek(to seconds: Double, exact: Bool = true) {
        let target = max(0, seconds)
        endedFired = false
        let tolerance: CMTime = exact ? .zero : .positiveInfinity
        player.seek(
            to: CMTime(seconds: target, preferredTimescale: 600),
            toleranceBefore: tolerance,
            toleranceAfter: tolerance
        ) { [weak self] landed in
            // `state` has said `target` since the call; what reads the player's own clock (danmaku) looks again now.
            guard landed else { return }
            Task { @MainActor in
                guard let self else { return }
                self.onStateChange?(self.state)
            }
        }
        state.currentSec = target
        MediaKeys.shared.publishNowPlaying()
    }

    func setRate(_ newRate: Float) {
        rate = PlaybackMath.clampedRate(newRate)
        if state.isPlaying, player.currentItem != nil, temporaryBoostRate == nil {
            player.rate = activeRate
        }
    }

    /// Temporarily plays at `boostRate` (e.g. `2.0` or `3.0` on long-press) without overwriting `rate`;
    /// passing `nil` restores `rate`.
    func setTemporaryBoostRate(_ boostRate: Float?) {
        temporaryBoostRate = boostRate.map(PlaybackMath.clampedBoostRate)
        if state.isPlaying, player.currentItem != nil {
            player.rate = activeRate
        }
    }

    func setVideoGravity(_ gravity: AVLayerVideoGravity) {
        videoView.playerLayer.videoGravity = gravity
    }

    /// Re-reads the loudness setting.
    func applyVolume() {
        guard let session = state.session else { return }
        player.volume = PlaybackMath.playerVolume(gain: session.volumeGain, loudnessNorm: store.settings.loudnessNorm, isLive: session.card.isLive)
    }

    /// Starts or stops picture in picture; false when this device cannot do it or PiP is disabled.
    @discardableResult
    func togglePictureInPicture() -> Bool {
        if allowsAutomaticPiP, pip == nil {
            syncPictureInPicture()
        }
        guard let pip, pip.isPictureInPicturePossible || pip.isPictureInPictureActive else { return false }
        if pip.isPictureInPictureActive { pip.stopPictureInPicture() } else { pip.startPictureInPicture() }
        return true
    }

    /// Concise diagnostic summary for debugging / Settings / HUD inspection.
    struct NativeAudioTrackOption: Equatable, Sendable {
        let index: Int
        let label: String
        let active: Bool
    }

    var hasCurrentItem: Bool {
        player.currentItem != nil
    }

    /// Audible media selection tracks embedded in the current AVPlayerItem (DirectPlay multi-audio).
    func nativeAudioTrackOptions() async -> [NativeAudioTrackOption] {
        guard let item = player.currentItem,
              let group = try? await item.asset.loadMediaSelectionGroup(for: .audible),
              group.options.count > 1 else {
            return []
        }
        let selected = item.currentMediaSelection.selectedMediaOption(in: group)
        return group.options.enumerated().map { idx, option in
            let title = option.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = title.isEmpty ? "音轨 \(idx + 1)" : title
            return NativeAudioTrackOption(index: idx, label: label, active: option == selected)
        }
    }

    /// Selects a native AVPlayer audible track by index, returning its display label if switched.
    func selectNativeAudioTrack(at index: Int) async -> String? {
        guard let item = player.currentItem,
              let group = try? await item.asset.loadMediaSelectionGroup(for: .audible),
              group.options.indices.contains(index) else {
            return nil
        }
        let option = group.options[index]
        item.select(option, in: group)
        let title = option.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? "音轨 \(index + 1)" : title
    }

    func currentPlaybackDiagnostics() -> String {
        let phaseLabel: String
        switch state.phase {
        case .idle: phaseLabel = "idle"
        case .waitingCore: phaseLabel = "waitingCore"
        case .resolving: phaseLabel = "resolving"
        case .buffering: phaseLabel = "buffering"
        case .playing: phaseLabel = "playing"
        case .paused: phaseLabel = "paused"
        case .recovering(let attempt): phaseLabel = "recovering(\(attempt))"
        case .failed(let reason): phaseLabel = "failed(\(reason))"
        }
        let bypass = resourceLoader != nil ? "on" : "off"
        let errorText = Self.describeItemError(item: player.currentItem) ?? lastErrorSummary
        return "phase=\(phaseLabel) | loopbackBypass=\(bypass) | proxyIntercepted=\(store.loopbackProxyIntercepted) | lastError=\(errorText)"
    }

    /// Flushes progress, releases the core's session and empties the player.
    func close() {
        releaseSession(flush: true)
        generation += 1
        request = nil
        offlineSession = nil
        temporaryBoostRate = nil
        isPreparedWarm = false
        pausedForInactive = false
        wasPlayingBeforeBackground = false
        resumeAfterInterruption = false
        resetRecovery()
        attachedEndpoint = nil
        state = PlaybackState()
    }

    // MARK: - Progress

    private func tick() {
        guard let item = player.currentItem, let session = state.session else { return }
        let position = currentSeconds
        let itemDuration = item.duration.seconds
        let duration = itemDuration.isFinite && itemDuration > 0 ? itemDuration : Double(session.durationSec)
        if state.isPlaying && player.timeControlStatus == .playing && position > 0.5 {
            retryCount = 0
            stallRecoveryCount = 0
            stallWatchTask?.cancel()
            stallWatchTask = nil
            hasPlayed = true
            if (0...2).contains(position - lastTickSec) { playedSec += position - lastTickSec }
            if playedSec >= Self.lineHoldSec {
                resolvedAgain = false
                failedLines = []
            }
        }
        lastTickSec = position
        var next = state
        next.currentSec = position
        next.durationSec = duration
        state = next
        guard state.isPlaying, !endedFired else { return }
        if PlaybackMath.reachedOutro(
            positionSec: position, durationSec: duration, skipOutroSec: session.skipOutroSec,
            skipOutro: store.settings.skipIntroOutro, isLive: session.card.isLive
        ) {
            fireEnded()
            return
        }
        if Date().timeIntervalSince(lastReport) >= Self.progressInterval {
            reportProgress()
        }
    }

    private func syncPlayerStatus() {
        var next = state
        next.isReadyForDisplay = videoView.playerLayer.isReadyForDisplay
        if player.currentItem != nil {
            switch next.phase {
            case .failed, .recovering:
                if player.timeControlStatus == .playing {
                    next.phase = .playing
                    next.isLoading = false
                    next.isBuffering = false
                    next.errorMessage = nil
                }
            default:
                if next.isPlaying {
                    switch player.timeControlStatus {
                    case .playing:
                        next.phase = .playing
                        next.isLoading = false
                        next.isBuffering = false
                        next.errorMessage = nil
                    case .waitingToPlayAtSpecifiedRate:
                        next.phase = .buffering
                        next.isLoading = false
                        next.isBuffering = true
                        next.errorMessage = nil
                        watchForStall()
                    case .paused:
                        next.isBuffering = false
                    @unknown default:
                        break
                    }
                } else if next.phase != .waitingCore && next.phase != .resolving {
                    next.phase = .paused
                    next.isLoading = false
                    next.isBuffering = false
                }
            }
        } else {
            next.isBuffering = false
        }
        state = next
    }

    private func fireEnded() {
        guard !endedFired else { return }
        endedFired = true
        stallWatchTask?.cancel()
        stallWatchTask = nil
        reportProgress(finished: true, flush: true)
        player.pause()
        var next = state
        next.isPlaying = false
        next.isBuffering = false
        next.phase = .paused
        state = next
        onEnded?()
    }

    private func reportProgress(finished: Bool = false, flush: Bool = false) {
        // A download plays offline: no history entry, nothing for the core to report to the site.
        guard let session = state.session, let request, !session.card.isLive, offlineSession == nil,
              let client = store.coreClient, let repository = store.coreRepository else { return }
        lastReport = Date()
        let position = PlaybackMath.clampedSeconds(finished ? state.durationSec : currentSeconds, durationSec: state.durationSec)
        let duration = PlaybackMath.clampedSeconds(state.durationSec, durationSec: 0)
        let report = Self.progressReport(
            session: session, origin: repository.wireCard(request.card), requestedEpisode: request.episodeIndex,
            positionSec: position, durationSec: duration, finished: finished, flush: flush
        )
        Task { try? await client.reportProgress(report) }
    }

    /// The core's progress report: the card the user opened, refreshed from the session.
    static func progressReport(
        session: PlaySessionData, origin: CoreMediaCard, requestedEpisode: Int,
        positionSec: Int, durationSec: Int, finished: Bool, flush: Bool
    ) -> CoreProgressReport {
        var card = origin
        if !session.card.title.isEmpty { card.title = session.card.title }
        if !session.card.subtitle.isEmpty { card.subtitle = session.card.subtitle }
        if !session.card.author.isEmpty { card.author = session.card.author }
        card.isLive = session.card.isLive
        card.isVertical = session.card.isVertical || origin.isVertical
        card.durationSec = durationSec
        card.progressSec = positionSec
        if !session.episodes.isEmpty {
            card.episode = session.currentEpisodeIndex + 1
            card.totalEpisodes = session.episodes.count
        }
        return CoreProgressReport(
            sessionId: session.sessionId,
            source: origin.source,
            id: session.card.id.isEmpty ? origin.id : session.card.id,
            episodeIndex: session.episodes.isEmpty ? requestedEpisode : session.currentEpisodeIndex,
            ref: origin.ref,
            positionSec: positionSec,
            durationSec: durationSec,
            finished: finished,
            flush: flush,
            card: card
        )
    }

    // MARK: - Teardown

    /// Flushes progress for the current session and tells the core to drop it.
    private func releaseSession(flush: Bool) {
        loadTask?.cancel()
        loadTask = nil
        recoveryTask?.cancel()
        recoveryTask = nil
        stallWatchTask?.cancel()
        stallWatchTask = nil
        if flush, !endedFired { reportProgress(flush: true) }
        if let id = state.session?.sessionId, !id.isEmpty, let client = store.coreClient {
            Task { try? await client.closePlay(sessionId: id) }
        }
        if pip?.isPictureInPictureActive == true { pip?.stopPictureInPicture() }
        player.pause()
        player.replaceCurrentItem(with: nil)
        resourceLoader?.invalidate()
        resourceLoader = nil
        itemObservations.removeAll()
        noteTokens.forEach(NotificationCenter.default.removeObserver)
        noteTokens.removeAll()
        pendingStartSec = nil
        state.session = nil
    }

    // MARK: - Interactions & Diagnostics

    /// Sends `action` for `card` to the core and returns the new action state.
    static func interact(_ action: PlayAction, on: Bool, card: MediaCard, client: CoreClient) async throws -> PlayActionState {
        let wire = try await client.interact(CoreInteraction(
            source: card.source,
            id: card.id, authorId: card.authorId, action: action, on: on
        ))
        return PlayActionState(
            canLike: wire.canLike, liked: wire.liked, canCollect: wire.canCollect, collected: wire.collected,
            canFollow: wire.canFollow, followed: wire.followed, coined: wire.coined,
            likeCount: Int(clamping: wire.likeCount),
            coinCount: Int(clamping: wire.coinCount),
            favoriteCount: Int(clamping: wire.favoriteCount),
            shareCount: Int(clamping: wire.shareCount),
            commentCount: Int(clamping: wire.commentCount)
        )
    }

    /// A failed interaction as a toast: a login hint when the site needs an account.
    static func interactionFailure(_ error: Error, source: ModeID) -> String {
        if case .server(_, let detail) = error as? CoreClientError, detail.action == .login {
            return "需要先在「设置 → 账号」登录\(source.label)"
        }
        return "操作失败：\(message(for: error))"
    }

    static func activateAudioSession(mode: AVAudioSession.Mode) {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: mode)
        try? session.setActive(true)
    }

    static func message(for error: Error) -> String {
        if let core = error as? CoreClientError, let text = core.errorDescription { return text }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain, ns.code == NSURLErrorTimedOut { return "等待响应超时，请稍后重试" }
        if ns.domain == NSURLErrorDomain { return "连接内核失败：\(ns.localizedDescription)" }
        return error.localizedDescription
    }

    private static func describeItemError(item: AVPlayerItem?) -> String? {
        if let event = item?.errorLog()?.events.last {
            let comment = event.errorComment ?? ""
            if comment.isEmpty {
                return "\(event.errorDomain) (\(event.errorStatusCode))"
            }
            return "\(event.errorDomain) (\(event.errorStatusCode)): \(comment)"
        }
        if let err = item?.error as NSError? {
            return "\(err.domain) (\(err.code)): \(err.localizedDescription)"
        }
        return nil
    }
}

extension PlaybackEngine: AVPictureInPictureControllerDelegate {
    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        nonisolated(unsafe) let finish = completionHandler
        MainActor.assumeIsolated {
            if let restore = onRestoreFromPiP {
                restore(finish)
            } else {
                finish(true)
            }
        }
    }
}

extension PlaybackEngine: MediaKeyTarget {
    var mediaKeysPlaying: Bool { state.isPlaying }

    var mediaKeyInfo: [String: Any] {
        guard let session = state.session else { return [:] }
        let card = session.card
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: card.title.isEmpty ? card.author : card.title,
            MPMediaItemPropertyArtist: card.author,
            MPMediaItemPropertyAlbumTitle: card.source.label,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
            MPNowPlayingInfoPropertyIsLiveStream: card.isLive,
        ]
        if !card.isLive {
            info[MPMediaItemPropertyPlaybackDuration] = state.durationSec
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = state.currentSec
        }
        return info
    }

    func mediaKey(play: Bool) {
        if let onMediaKey { onMediaKey(!play) } else if play { self.play() } else { pause() }
    }
}

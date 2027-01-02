import UIKit

extension Notification.Name {
    static let myDouyinModeDidChange = Notification.Name("MyDouyin.ModeDidChange")
    static let myDouyinSettingsDidChange = Notification.Name("MyDouyin.SettingsDidChange")
    static let myDouyinAudioDidChange = Notification.Name("MyDouyin.AudioDidChange")
    static let myDouyinLibraryDidChange = Notification.Name("MyDouyin.LibraryDidChange")
    static let myDouyinCompanionDidChange = Notification.Name("MyDouyin.CompanionDidChange")
    static let myDouyinCoreStateDidChange = Notification.Name("MyDouyin.CoreStateDidChange")
    static let myDouyinCoreDidRecover = Notification.Name("MyDouyin.CoreDidRecover")
    static let myDouyinWillEnterForeground = Notification.Name("MyDouyin.WillEnterForeground")
    /// The core pulled 红果's cloud history, 追剧 and reservations: its 追剧 lists are stale.
    static let myDouyinHongguoDidSync = Notification.Name("MyDouyin.HongguoDidSync")
    /// MyLive's followed rooms changed outside its page (a backup import): its feeds are stale.
    static let myDouyinLiveFollowsDidChange = Notification.Name("MyDouyin.LiveFollowsDidChange")
    /// A mode's login changed (`auth.updated`, a login or a logout): its channels and feeds may differ.
    static let myDouyinAuthDidChange = Notification.Name("MyDouyin.AuthDidChange")
    /// The core refused a settings change; `userInfo["message"]` says why and the settings were rolled back.
    static let myDouyinSettingsSaveFailed = Notification.Name("MyDouyin.SettingsSaveFailed")
    /// Comic sources, repos or shelf update status changed: comic browse tabs & channels should refresh.
    static let myDouyinComicSourcesDidChange = Notification.Name("MyDouyin.ComicSourcesDidChange")
    /// A plugin's declarative settings changed (`plugin.settings_updated` or action with `reload: true`).
    static let myDouyinPluginSettingsDidChange = Notification.Name("MyDouyin.PluginSettingsDidChange")
    /// The core took a change of 无痕模式: the lists of what was watched are stale (#1645).
    static let myDouyinIncognitoDidChange = Notification.Name("MyDouyin.IncognitoDidChange")
}

/// Bridge from AppStore / MiniAudioBar / AppRouter into the native audio player engine.
@MainActor
protocol AudioPlaybackControlling: AnyObject {
    /// `episodeIndex` nil plays the episode the album was left off at.
    func start(card: MediaCard, episodeIndex: Int?)
    /// Plays a finished download's local session; no core play session, no network.
    func startOffline(card: MediaCard, session: PlaySessionData)
    func togglePlayPause()
    func seek(seconds: Int)
    func selectEpisode(index: Int)
    func setSpeed(_ speed: Float)
    func stop()
}

/// Why a screen got no data source.
enum AppStoreError: LocalizedError {
    case coreUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .coreUnavailable(let reason): return reason
        }
    }
}

/// Central single-source-of-truth state container on `@MainActor`.
///
/// The Go core is the data source. `MockMediaRepository` backs the app only when
/// MyDouyinCore is not linked (`CoreRuntimeState.unavailable`) or `-mock` is passed.
@MainActor
final class AppStore {
    static let shared = AppStore(repository: MockMediaRepository.shared)

    /// Synchronous demo data: the whole app in mock mode, and the players' own fallbacks.
    let repository: MediaRepository

    /// Live Go core transport, attached once `CoreRuntime.shared.start()` succeeds.
    private(set) var coreClient: CoreClient?
    private(set) var coreRepository: CoreMediaRepository?
    private(set) var coreState: CoreRuntimeState = .stopped
    private(set) var loopbackProxyIntercepted: Bool = false
    var isCoreReady: Bool { coreClient != nil }

    /// Demo data instead of the core.
    var usesMockData: Bool { forcesMock || coreState == .unavailable }
    private let forcesMock = ProcessInfo.processInfo.arguments.contains("-mock")

    /// Native audio playback controller (implemented by `AudioPlaybackManager` in Wave 2B).
    var audioPlaybackDelegate: (any AudioPlaybackControlling)?

    private var bootTask: Task<Void, Never>?
    private var postBootRefreshTask: Task<Void, Never>?
    private var recoveryTask: Task<Bool, Never>?
    private var recoveryTaskForced = false
    private var eventStream: CoreEventStream?
    private var eventTask: Task<Void, Never>?
    private(set) var bridge: NativeReverseBridge?
    /// The page the user is signing in to Douyin on, until it hands its login to the core or closes (#1455).
    private weak var douyinSignInPage: UIViewController?
    private var eventsConnectedBefore = false
    private var hongguoSyncTask: Task<Void, Never>?
    private var lastHongguoSync: Date?
    private var isCheckingHongguoUpdates = false
    private var lastHongguoUpdateCheck = Date.distantPast
    private static let hongguoSyncInterval: TimeInterval = 45
    private let startRuntime: (@Sendable () async -> CoreRuntimeState)?
    private let coreClientConfiguration: URLSessionConfiguration?
    private let feedCacheDirectory: URL?

    func attachCore(state: CoreRuntimeState, client: CoreClient?, repository: CoreMediaRepository?) {
        self.coreState = state
        self.coreClient = client
        self.coreRepository = repository
        NotificationCenter.default.post(name: .myDouyinCoreStateDidChange, object: self)
    }

    func updateActiveAudio(_ state: AudioTrackState?) {
        activeAudio = state
        NotificationCenter.default.post(name: .myDouyinAudioDidChange, object: self)
    }

    private(set) var activeMode: ModeID = .douyin
    private(set) var rememberedModes: [ModeGroup: ModeID] = [
        .shortVideo: .douyin,
        .hongguo: .hongguo,
        .videoCommunity: .bili,
        .vodDrama: .renren,
        .liveHub: .live,
        .readListen: .fanqie,
    ]
    private(set) var selectedChannelByMode: [ModeID: String] = [:]
    private(set) var hongguoCompactList: Bool
    private(set) var liveCompactList: Bool
    /// The mode the app opens on (#1112), kept on this device only.
    private(set) var launchMode: ModeID
    /// The platforms last used, newest first: what a long press on the app's icon offers (#1998).
    private(set) var recentModes: [ModeID]
    /// The tab each mode opens on until one is picked this session (#1112); a mode without one opens
    /// on its first tab.
    private(set) var launchChannels: [ModeID: String]
    /// The live player's layout as last chosen; one room until then (#1111).
    private(set) var liveGridLayout: LiveGridLayout
    private let defaults: UserDefaults
    let cast = CastStore()

    var settings = AppSettings() {
        didSet {
            guard settings != oldValue else { return }
            if settings.defaultQuality != oldValue.defaultQuality { pickedQualities = [:] }
            persistLocalSettings()
            if !isApplyingCoreSettings, coreSettingsBase != nil {
                scheduleCoreSettingsSave()
            }
            NotificationCenter.default.post(name: .myDouyinSettingsDidChange, object: self)
        }
    }

    var videoOrientation: VideoOrientation {
        VideoOrientation(rotation: settings.videoRotation, mirror: settings.videoMirror)
    }

    /// How the swipe feed shows `source`'s videos: 短视频画面缩放, or for a plugin that asks for a fit
    /// of its own, that one until the user picks another for it (#1449).
    func videoScale(for source: ModeID) -> VideoScaleOption {
        guard let asked = source.player.scale else { return settings.shortVideoScale }
        return defaults.string(forKey: LocalSettingsKey.pluginVideoScale + source.rawValue).flatMap(VideoScaleOption.init) ?? asked
    }

    func pickVideoScale(_ scale: VideoScaleOption, for source: ModeID) {
        guard source.player.scale != nil else {
            settings.shortVideoScale = scale
            return
        }
        defaults.set(scale.rawValue, forKey: LocalSettingsKey.pluginVideoScale + source.rawValue)
        NotificationCenter.default.post(name: .myDouyinSettingsDidChange, object: self)
    }

    private struct QualityScope: Hashable {
        let source: ModeID
        let isLive: Bool
    }

    /// The label of the quality last picked in a player since the app started, for each platform's videos and live rooms.
    private var pickedQualities: [QualityScope: String] = [:]

    func pickQuality(_ label: String, for card: MediaCard) {
        pickedQualities[QualityScope(source: card.source, isLive: card.isLive)] = label
    }

    func forgetPickedQuality(for card: MediaCard) {
        pickedQualities[QualityScope(source: card.source, isLive: card.isLive)] = nil
    }

    /// The quality `card` starts in (#1577): the one last picked, else 短视频偏好清晰度 where it applies, which the core
    /// reads itself, else 默认清晰度.
    func wantedQuality(for card: MediaCard) -> String {
        if let picked = pickedQualities[QualityScope(source: card.source, isLive: card.isLive)] { return picked }
        let isShortVideo = !card.isLive && [.douyin, .tiktok].contains(card.source)
        if isShortVideo, settings.preferredQuality != CoreMediaRepository.automaticQuality { return "" }
        return settings.defaultQuality.rawValue
    }

    private(set) var modeStatuses: [ModeID: ModeStatusInfo] = [:]
    /// Each mode's login state and the ways it can sign in, from GET /api/v1/auth/status.
    private(set) var authStates: [ModeID: CoreAuthState] = [:]
    private(set) var watchHistory: [MediaCard] = []
    /// The episode the full player was last at in each 红果 drama, by card ID: 刷剧 plays on from it (#1654).
    var dramaEpisodeLeft: [String: Int] = [:]
    private(set) var collections: [MediaCard] = []
    /// 本地收藏: the works of the sites with no collect of their own (#1586).
    private(set) var bookmarks: [MediaCard] = []
    private(set) var tvboxSources: [TvboxSourceItem] = []
    private(set) var companionStatus: CompanionStatusSnapshot?
    private(set) var recentSearches: [String] = []
    /// Whom 抖音's share panel last offered, and the account they are of.
    private var shareFriends: (account: String, list: [DouyinShareFriendItem])?
    /// The core's download jobs, newest first as the core lists them; `download.updated` keeps them current.
    private(set) var downloads: [CoreDownloadItem] = []
    private(set) var hiddenLiveChannels: Set<String> = []
    /// 抖音's top tabs, hidden ones too, for 设置 to show or hide; the core's list once loaded.
    private(set) var douyinChannelCatalog = AppStore.builtinSeedChannels(for: .douyin)
    private var channelsByMode: [ModeID: [ChannelTab]] = [:]
    private var cachedChannelsByMode: [ModeID: [ChannelTab]] = [:]
    private var feedSnapshotCache: [String: PagedFeedResult] = [:]

    var companions: [CompanionDevice] { companionStatus?.devices ?? [] }

    /// Persistent background audio track (Ximalaya / audiobook) powering the floating mini bar.
    private(set) var activeAudio: AudioTrackState?

    init(
        repository: MediaRepository,
        defaults: UserDefaults = .standard,
        feedCacheDirectory: URL? = nil,
        startRuntime: (@Sendable () async -> CoreRuntimeState)? = nil,
        coreClientConfiguration: URLSessionConfiguration? = nil
    ) {
        self.repository = repository
        self.defaults = defaults
        self.startRuntime = startRuntime
        self.coreClientConfiguration = coreClientConfiguration
        self.feedCacheDirectory = feedCacheDirectory ?? (defaults == .standard ? Self.defaultFeedCacheDirectory() : nil)
        hongguoCompactList = defaults.bool(forKey: LocalSettingsKey.hongguoCompactList)
        liveCompactList = defaults.bool(forKey: LocalSettingsKey.liveCompactList)
        launchMode = defaults.string(forKey: LocalSettingsKey.launchMode).map(ModeID.init(rawValue:)) ?? .douyin
        let savedChannels = defaults.dictionary(forKey: LocalSettingsKey.launchChannels) as? [String: String] ?? [:]
        launchChannels = Dictionary(uniqueKeysWithValues: savedChannels.map { (ModeID(rawValue: $0.key), $0.value) })
        liveGridLayout = defaults.string(forKey: LocalSettingsKey.liveGridLayout).flatMap(LiveGridLayout.init(rawValue:)) ?? .single
        hiddenLiveChannels = Set(defaults.stringArray(forKey: LocalSettingsKey.hiddenLiveChannels) ?? [])
        cachedChannelsByMode = Self.loadCachedChannels(defaults: defaults)
        settings = Self.loadLocalSettings(over: AppSettings(), defaults: defaults)
        recentModes = (defaults.stringArray(forKey: LocalSettingsKey.recentModes) ?? []).map(ModeID.init(rawValue:))
        activeMode = launchMode
        rememberedModes[launchMode.group] = launchMode
        if forcesMock {
            seedMockData()
        }
    }

    // MARK: - Core lifecycle

    /// Starts the Go core once and loads the app's state from it; later calls do nothing.
    func bootstrapCore() {
        guard bootTask == nil, !forcesMock else { return }
        bootTask = Task { await self.runBootstrap() }
    }

    private func runBootstrap() async {
        let state: CoreRuntimeState
        if let startRuntime {
            state = await startRuntime()
        } else {
            state = await CoreRuntime.shared.start()
        }
        guard let endpoint = state.endpoint else {
            attachCore(state: state, client: nil, repository: nil)
            if usesMockData {
                seedMockData()
            }
            return
        }
        do {
            let client = try makeCoreClient(endpoint: endpoint)
            let repository = CoreMediaRepository(client: client)
            startBridge(client: client)
            startEvents(client: client)
            attachCore(state: state, client: client, repository: repository)
            postBootRefreshTask?.cancel()
            postBootRefreshTask = Task { @MainActor [weak self] in
                guard let self else { return }
                async let probe: Void = self.refreshLoopbackProxyProbe()
                async let refresh: Void = self.refreshAll()
                _ = await (probe, refresh)
            }
        } catch {
            attachCore(state: .failed(error.localizedDescription), client: nil, repository: nil)
        }
    }

    private func makeCoreClient(endpoint: CoreEndpoint) throws -> CoreClient {
        try CoreClient(endpoint: endpoint, configuration: coreClientConfiguration ?? .ephemeral) { [weak self] in
            guard let self else { return nil }
            return await self.recoverAndReturnClient()
        }
    }

    private func recoverAndReturnClient() async -> CoreClient? {
        guard await recoverCoreIfNeeded(force: false) else { return nil }
        return coreClient
    }

    /// Probes loopback health with a direct session and with the system proxy (0.6s timeout).
    /// When direct loopback answers `204`/`200` but the system-proxy session fails (e.g.
    /// Shadowrocket intercepts `127.0.0.1` without `skip-proxy`), marks `loopbackProxyIntercepted`.
    func refreshLoopbackProxyProbe() async {
        guard let endpoint = coreState.endpoint else {
            setLoopbackProxyIntercepted(false)
            return
        }
        guard let request = Self.loopbackProbeRequest(for: endpoint) else {
            setLoopbackProxyIntercepted(false)
            return
        }
        async let directStatus = Self.probeLoopbackStatus(request: request, bypassProxy: true)
        async let proxyStatus = Self.probeLoopbackStatus(request: request, bypassProxy: false)
        let (direct, proxied) = await (directStatus, proxyStatus)
        let directOK = direct.map { (200..<300).contains($0) } ?? false
        let proxyOK: Bool
        if let direct, let proxied {
            proxyOK = direct == 204 ? proxied == 204 : (200..<300).contains(proxied)
        } else {
            proxyOK = false
        }
        setLoopbackProxyIntercepted(directOK && !proxyOK)
    }

    private func setLoopbackProxyIntercepted(_ intercepted: Bool) {
        guard intercepted != loopbackProxyIntercepted else { return }
        loopbackProxyIntercepted = intercepted
        NotificationCenter.default.post(name: .myDouyinCoreStateDidChange, object: self)
    }

    private static func loopbackProbeRequest(for endpoint: CoreEndpoint) -> URLRequest? {
        let mediaRaw = endpoint.mediaBaseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if !mediaRaw.isEmpty, let mediaBase = URL(string: mediaRaw), mediaBase.host != nil {
            var request = URLRequest(url: mediaBase.appendingPathComponent("_health"))
            request.httpMethod = "GET"
            request.timeoutInterval = 0.6
            request.cachePolicy = .reloadIgnoringLocalCacheData
            return request
        }
        let apiRaw = endpoint.apiBaseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if !apiRaw.isEmpty, let apiBase = URL(string: apiRaw), apiBase.host != nil {
            var request = URLRequest(url: apiBase.appendingPathComponent("api/v1/health"))
            request.httpMethod = "GET"
            request.timeoutInterval = 0.6
            request.cachePolicy = .reloadIgnoringLocalCacheData
            if !endpoint.token.isEmpty {
                request.setValue("Bearer \(endpoint.token)", forHTTPHeaderField: "Authorization")
            }
            return request
        }
        return nil
    }

    nonisolated private static func probeLoopbackStatus(request: URLRequest, bypassProxy: Bool) async -> Int? {
        let config: URLSessionConfiguration
        if bypassProxy {
            config = CoreClient.loopbackConfiguration(.ephemeral)
        } else {
            config = .ephemeral
            config.waitsForConnectivity = false
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            config.urlCache = nil
        }
        config.timeoutIntervalForRequest = 0.6
        config.timeoutIntervalForResource = 0.6
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (_, response) = try await session.data(for: request)
            return (response as? HTTPURLResponse)?.statusCode
        } catch {
            return nil
        }
    }

    /// Flushes pending settings and drops idle Go sockets before iOS freezes the process,
    /// unless background audio or background video listening is actively playing.
    func handleDidEnterBackground() {
        let keepAliveForAudio = activeAudio?.isPlaying == true || PlaybackEngine.hasActiveBackgroundPlayback
        // With the core about to stop, what changed here goes to the WebDAV folder first.
        let syncsFirst = webdav.autoSync && !keepAliveForAudio
        if pendingCoreSave != nil || syncsFirst {
            let application = UIApplication.shared
            let work = Task {
                try? await self.saveSettingsToCore()
                if syncsFirst { try? await self.syncWebDAV() }
                if !keepAliveForAudio, application.applicationState == .background {
                    await CoreRuntime.shared.suspend()
                }
            }
            let taskID = application.beginBackgroundTask(withName: "MyDouyin.backgroundSuspend") { work.cancel() }
            Task {
                await work.value
                application.endBackgroundTask(taskID)
            }
            return
        }
        guard !keepAliveForAudio else { return }
        let application = UIApplication.shared
        let suspendTask = Task { await CoreRuntime.shared.suspend() }
        let taskID = application.beginBackgroundTask(withName: "MyDouyin.suspendCore") { suspendTask.cancel() }
        Task {
            await suspendTask.value
            application.endBackgroundTask(taskID)
        }
    }

    /// Posts `.myDouyinWillEnterForeground`, heals the Go core if iOS reclaimed its sockets,
    /// refreshes the loopback proxy-interception probe, and wakes WebSockets immediately.
    func handleWillEnterForeground() {
        NotificationCenter.default.post(name: .myDouyinWillEnterForeground, object: self)
        guard !usesMockData else { return }
        Task { @MainActor in
            let ok = await self.recoverCoreIfNeeded(force: false)
            await self.refreshLoopbackProxyProbe()
            if !ok {
                self.eventStream?.reconnectNow()
                self.bridge?.reconnectNow()
            }
            _ = try? await self.coreClient?.syncWebDAV(resumed: true)
        }
    }

    /// Single-flight core health check & recovery. Rebuilds `CoreClient`, `CoreMediaRepository`,
    /// `CoreEventStream`, and `NativeReverseBridge` if the core rebound to a new endpoint.
    @discardableResult
    func recoverCoreIfNeeded(force: Bool = false) async -> Bool {
        if usesMockData { return false }
        if let existing = recoveryTask {
            if !force || recoveryTaskForced {
                return await existing.value
            }
            _ = await existing.value
        }
        recoveryTaskForced = force
        let task = Task { @MainActor in
            await self.performCoreRecovery(force: force)
        }
        recoveryTask = task
        let ok = await task.value
        recoveryTask = nil
        recoveryTaskForced = false
        return ok
    }

    private func performCoreRecovery(force: Bool) async -> Bool {
        if coreClient == nil, let bootTask {
            await bootTask.value
        }
        if usesMockData { return false }
        let previousEndpoint = coreState.endpoint
        let nextState = force ? await CoreRuntime.shared.resume() : await CoreRuntime.shared.ensureHealthy()
        guard let nextEndpoint = nextState.endpoint else {
            attachCore(state: nextState, client: nil, repository: nil)
            return false
        }

        if previousEndpoint != nextEndpoint || coreClient == nil {
            do {
                let client = try makeCoreClient(endpoint: nextEndpoint)
                let repository = CoreMediaRepository(client: client)
                stopCoreSockets()
                startBridge(client: client)
                startEvents(client: client)
                attachCore(state: nextState, client: client, repository: repository)
                NotificationCenter.default.post(name: .myDouyinCoreDidRecover, object: self)
                return true
            } catch {
                attachCore(state: .failed(error.localizedDescription), client: nil, repository: nil)
                return false
            }
        }

        coreClient?.resetSession()
        eventStream?.reconnectNow()
        bridge?.reconnectNow()
        if force {
            NotificationCenter.default.post(name: .myDouyinCoreDidRecover, object: self)
        }
        return true
    }

    private func startBridge(client: CoreClient) {
        let bridge = NativeReverseBridge(client: client, defaults: defaults)
        bridge.signingInToDouyin = { [weak self] in self?.douyinSignInPage != nil }
        bridge.start()
        self.bridge = bridge
    }

    private func stopCoreSockets() {
        eventTask?.cancel()
        eventTask = nil
        eventStream?.stop()
        eventStream = nil
        bridge?.stop()
        bridge = nil
    }

    /// The data source screens read: the core once it runs (waiting for it to start), else demo data.
    func media() async throws -> any AsyncMediaRepository {
        if let coreRepository { return coreRepository }
        if usesMockData { return MockAsyncMediaRepository() }
        bootstrapCore()
        await bootTask?.value
        if let coreRepository { return coreRepository }
        if usesMockData { return MockAsyncMediaRepository() }
        throw AppStoreError.coreUnavailable(coreStateDescription)
    }

    /// The core's client for calls without a repository counterpart (auth, companion, sources).
    func client() async throws -> CoreClient {
        if let coreClient { return coreClient }
        if !usesMockData {
            bootstrapCore()
            await bootTask?.value
            if let coreClient { return coreClient }
        }
        throw AppStoreError.coreUnavailable(usesMockData ? "演示数据模式下不可用（内核未链接）" : coreStateDescription)
    }

    var coreStateDescription: String {
        switch coreState {
        case .stopped: return "内核未启动"
        case .running(let endpoint): return "运行中 · \(endpoint.apiBaseUrl)"
        case .unavailable: return "未链接 MyDouyinCore，使用演示数据"
        case .failed(let reason): return "内核启动失败：\(reason)"
        }
    }

    /// Writes what is still pending (a debounced settings save) before the app is suspended.
    func flushPendingState() {
        guard pendingCoreSave != nil else { return }
        let application = UIApplication.shared
        let save = Task { try? await saveSettingsToCore() }
        let taskID = application.beginBackgroundTask(withName: "MyDouyin.saveSettings") { save.cancel() }
        Task {
            await save.value
            application.endBackgroundTask(taskID)
        }
    }

    /// Stops the event stream, the bridge and the core; waits up to two seconds for the core to stop.
    func shutdown() {
        postBootRefreshTask?.cancel()
        postBootRefreshTask = nil
        eventTask?.cancel()
        eventTask = nil
        eventStream?.stop()
        eventStream = nil
        bridge?.stop()
        bridge = nil
        let stopped = DispatchSemaphore(value: 0)
        Task.detached {
            await CoreRuntime.shared.stop()
            stopped.signal()
        }
        _ = stopped.wait(timeout: .now() + 2)
    }

    // MARK: - Events

    private func startEvents(client: CoreClient) {
        let stream = CoreEventStream(client: client)
        eventStream = stream
        let events = stream.start { [weak self] in
            await self?.eventsConnected()
        }
        eventTask = Task { [weak self] in
            for await event in events {
                await self?.handle(event)
            }
        }
    }

    /// A reconnect may have missed events: refetch what they would have refreshed.
    private func eventsConnected() async {
        guard eventsConnectedBefore else {
            eventsConnectedBefore = true
            return
        }
        await refreshAll()
    }

    private func handle(_ event: CoreEvent) async {
        switch event.type {
        case CoreEvent.authUpdated:
            await refreshModeStatuses()
        case CoreEvent.companionStatus, CoreEvent.companionHandoff:
            async let companion: Void = refreshCompanion()
            async let history: Void = refreshHistory()
            _ = await (companion, history)
        case "history.updated":
            await refreshHistory()
        case CoreEvent.remoteSourceAdded:
            await refreshTvboxSources()
        case CoreEvent.downloadUpdated:
            guard let data = try? CoreJSON.encoder().encode(event.payload),
                  let item = try? CoreJSON.decoder().decode(CoreDownloadItem.self, from: data) else { return }
            upsertDownload(item)
        case CoreEvent.webdavSynced:
            guard let data = try? CoreJSON.encoder().encode(event.payload),
                  let view = try? CoreJSON.decoder().decode(CoreWebDAVView.self, from: data) else { return }
            await webdavSynced(view)
        case CoreEvent.pluginSettingsUpdated:
            let mode = event.payload["mode"]?.stringValue.flatMap { $0.isEmpty ? nil : ModeID(rawValue: $0) }
            await handlePluginSettingsReload(mode: mode)
        default:
            break
        }
    }

    // MARK: - Fetching

    /// Settings, logins, history, MyTV sources and companion status, in parallel.
    func refreshAll() async {
        async let settings: Void = refreshSettings()
        async let statuses: Void = refreshModeStatuses()
        async let history: Void = refreshHistory()
        async let bookmarks: Void = refreshBookmarks()
        async let sources: Void = refreshTvboxSources()
        async let companion: Void = refreshCompanion()
        async let downloads: Void = refreshDownloads()
        async let webdav: Void = refreshWebDAV()
        _ = await (settings, statuses, history, bookmarks, sources, companion, downloads, webdav)
    }

    // MARK: - WebDAV sync

    private(set) var webdav = CoreWebDAVView() {
        didSet {
            if webdav != oldValue { NotificationCenter.default.post(name: .myDouyinSettingsDidChange, object: self) }
        }
    }

    func refreshWebDAV() async {
        if let view = try? await coreClient?.webdav() { webdav = view }
    }

    func saveWebDAV(_ patch: CoreWebDAVPatch) async throws {
        webdav = try await client().saveWebDAV(patch)
    }

    func testWebDAV() async throws {
        try await client().testWebDAV()
    }

    func syncWebDAV() async throws {
        do {
            webdav = try await client().syncWebDAV()
        } catch {
            await refreshWebDAV()
            throw error
        }
    }

    /// What a sync brought from other devices shows at once; logins announce themselves (`auth.updated`).
    private func webdavSynced(_ view: CoreWebDAVView) async {
        webdav = view
        guard view.syncDown > 0, view.syncError.isEmpty else { return }
        async let settings: Void = refreshSettings()
        async let history: Void = refreshHistory()
        async let bookmarks: Void = refreshBookmarks()
        async let sources: Void = refreshTvboxSources()
        _ = await (settings, history, bookmarks, sources)
        NotificationCenter.default.post(name: .myDouyinLiveFollowsDidChange, object: self)
    }

    func refreshModeStatuses() async {
        guard let coreRepository, let coreClient else { return }
        async let modes = coreClient.modes()
        async let auth = coreClient.authStatus()
        guard let modes = try? await modes, let auth = try? await auth else { return }
        let statuses = coreRepository.mapModeStatuses(modes, auth: auth)
        var states: [ModeID: CoreAuthState] = [:]
        for (key, state) in auth.modes {
            states[ModeID(rawValue: key)] = state
        }
        let loginChanged = statuses.mapValues(\.signedIn) != modeStatuses.mapValues(\.signedIn)
        let hongguoSignedIn = statuses[.hongguo]?.signedIn == true && modeStatuses[.hongguo]?.signedIn != true
        ModeRegistry.shared.update(plugins: modes, iconURL: coreClient.iconURL)
        modeStatuses = statuses
        authStates = states
        if let mode = awaitedMode {
            awaitedMode = nil
            if isInstalled(mode) { selectMode(mode) }
        }
        // An uninstalled plugin's page goes away: back to the default mode, else the first shown.
        if !isInstalled(activeMode), let fallback = fallbackMode {
            selectMode(fallback)
        }
        if loginChanged {
            channelsByMode.removeAll()
            clearFeedSnapshots()
            NotificationCenter.default.post(name: .myDouyinAuthDidChange, object: self)
        }
        if hongguoSignedIn { syncHongguoCloud(force: true) }
        NotificationCenter.default.post(name: .myDouyinSettingsDidChange, object: self)
    }

    /// After a plugin install or uninstall: the modes it changed, and the hidden-mode list the core reconciled.
    func reloadPlugins() async {
        async let statuses: Void = refreshModeStatuses()
        async let settings: Void = refreshSettings()
        _ = await (statuses, settings)
    }

    func refreshHistory() async {
        guard let coreRepository else { return }
        async let merged = coreRepository.history(limit: 60)
        // The sites can take seconds: until they answer, an empty list shows this device's records (#1599).
        if watchHistory.isEmpty, let local = try? await coreRepository.localHistory(limit: 60) {
            watchHistory = local
            NotificationCenter.default.post(name: .myDouyinLibraryDidChange, object: self)
        }
        guard let items = try? await merged else { return }
        watchHistory = items
        NotificationCenter.default.post(name: .myDouyinLibraryDidChange, object: self)
    }

    func refreshBookmarks() async {
        guard let coreRepository, let items = try? await coreRepository.bookmarks() else { return }
        bookmarks = items
        NotificationCenter.default.post(name: .myDouyinLibraryDidChange, object: self)
    }

    func refreshTvboxSources() async {
        guard let coreRepository, let items = try? await coreRepository.tvboxSources() else { return }
        tvboxSources = items
        NotificationCenter.default.post(name: .myDouyinLibraryDidChange, object: self)
    }

    func refreshCompanion() async {
        guard let coreRepository, let snapshot = try? await coreRepository.companionStatus() else { return }
        companionStatus = snapshot
        NotificationCenter.default.post(name: .myDouyinCompanionDidChange, object: self)
    }

    func refreshDownloads() async {
        guard let coreClient, let items = try? await coreClient.downloads() else { return }
        downloads = items
        NotificationCenter.default.post(name: .myDouyinLibraryDidChange, object: self)
    }

    // MARK: - Offline downloads

    private func upsertDownload(_ item: CoreDownloadItem) {
        guard !item.jobId.isEmpty else { return }
        if let index = downloads.firstIndex(where: { $0.jobId == item.jobId }) {
            downloads[index] = item
        } else {
            downloads.insert(item, at: 0)
        }
        NotificationCenter.default.post(name: .myDouyinLibraryDidChange, object: self)
    }

    /// Queues one episode of `card` (POST /api/v1/downloads); the core fetches it in the background.
    func enqueueDownload(
        for card: MediaCard, episodeIndex: Int = 0, episodeId: String = "", episodeTitle: String? = nil, routeId: String = "",
        quality: String = "", audioQuality: String = ""
    ) async throws {
        let client = try await self.client()
        let item = try await client.enqueueDownload(CoreDownloadRequest(
            source: card.source, id: card.id,
            title: card.title, subtitle: episodeTitle ?? card.subtitle, author: card.author, cover: client.rawImageURL(card.coverURL),
            aspect: card.aspect.rawValue, routeId: routeId, episodeIndex: episodeIndex, episodeId: episodeId,
            quality: quality, audioQuality: audioQuality
        ))
        upsertDownload(item)
    }

    func cancelDownload(jobId: String) async throws {
        try await client().cancelDownload(jobId: jobId)
        await refreshDownloads()
    }

    func retryDownload(jobId: String) async throws {
        try await client().retryDownload(jobId: jobId)
        await refreshDownloads()
    }

    func deleteDownload(jobId: String) async throws {
        try await client().deleteDownload(jobId: jobId)
        downloads.removeAll { $0.jobId == jobId }
        NotificationCenter.default.post(name: .myDouyinLibraryDidChange, object: self)
    }

    /// Starts a finished audio download in the background player; false when its file is gone.
    func startOfflineAudio(_ item: CoreDownloadItem) -> Bool {
        guard let coreRepository, let session = coreRepository.offlineSession(item),
              let delegate = audioPlaybackDelegate else { return false }
        delegate.startOffline(card: session.card, session: session)
        return true
    }

    // MARK: - Settings persistence

    /// What the core last confirmed; nil until the core's settings are loaded.
    private var coreSettingsBase: CoreSettings?
    private var isApplyingCoreSettings = false
    private var pendingCoreSave: Task<Void, Never>?

    private func refreshSettings() async {
        guard let coreClient, let core = try? await coreClient.settings() else { return }
        applyCoreSettings(core)
    }

    private func applyCoreSettings(_ core: CoreSettings) {
        coreSettingsBase = core
        isApplyingCoreSettings = true
        settings = CoreMediaRepository.appSettings(from: core, local: settings)
        isApplyingCoreSettings = false
    }

    private func scheduleCoreSettingsSave() {
        guard let base = coreSettingsBase,
              CoreMediaRepository.coreSettings(from: settings, base: base) != base else { return }
        pendingCoreSave?.cancel()
        pendingCoreSave = Task { [weak self] in
            try? await Task.sleepCompat(milliseconds: 600)
            guard !Task.isCancelled, let self else { return }
            self.pendingCoreSave = nil
            do {
                try await self.saveSettingsToCore()
            } catch {
                NotificationCenter.default.post(
                    name: .myDouyinSettingsSaveFailed, object: self,
                    userInfo: ["message": error.localizedDescription]
                )
            }
        }
    }

    /// Writes the core settings now (PUT /api/v1/settings). On a refusal (an invalid proxy URL, an
    /// unknown tier) the app's settings roll back to the core's and the error is thrown.
    func saveSettingsToCore() async throws {
        pendingCoreSave?.cancel()
        pendingCoreSave = nil
        guard let coreClient, let base = coreSettingsBase else { return }
        let wanted = CoreMediaRepository.coreSettings(from: settings, base: base)
        guard wanted != base else { return }
        do {
            let saved = try await coreClient.saveSettings(wanted)
            applyCoreSettings(saved)
            if saved.hiddenDouyinChannels != base.hiddenDouyinChannels {
                let tabs = (try? await loadChannels(for: .douyin)) ?? []
                if let first = tabs.first, let selected = selectedChannelByMode[.douyin],
                   !tabs.contains(where: { $0.id == selected }) {
                    selectedChannelByMode[.douyin] = first.id
                }
                NotificationCenter.default.post(name: .myDouyinSettingsDidChange, object: self)
            }
            // MyTV's tabs follow 显示网盘页; one left on 网盘 falls back to the first tab (#1152).
            if saved.hideTvboxDisk != base.hideTvboxDisk {
                _ = try? await loadChannels(for: .tvbox)
                NotificationCenter.default.post(name: .myDouyinSettingsDidChange, object: self)
            }
            if saved.incognito != base.incognito || saved.incognitoSources != base.incognitoSources {
                clearFeedSnapshots()
                NotificationCenter.default.post(name: .myDouyinIncognitoDidChange, object: self)
                await refreshHistory()
            }
        } catch {
            applyCoreSettings(base)
            throw error
        }
    }

    private enum LocalSettingsKey {
        static let appearance = "MyDouyin.local.appearance"
        static let readerPaperTheme = "MyDouyin.local.readerPaperTheme"
        static let readerFontSize = "MyDouyin.local.readerFontSize"
        static let readerAutoScrollWPM = "MyDouyin.local.readerAutoScrollWPM"
        static let defaultQuality = "MyDouyin.local.defaultQuality"
        static let douyinOrient = "MyDouyin.local.douyinOrient"
        static let videoRotation = "MyDouyin.local.videoRotation"
        static let videoMirror = "MyDouyin.local.videoMirror"
        static let hidesShortCaption = "MyDouyin.local.hidesShortCaption"
        static let hidesHongguoProgress = "MyDouyin.local.hidesHongguoProgress"
        static let showsPauseIcon = "MyDouyin.local.showsPauseIcon"
        static let hidesBiliBanner = "MyDouyin.local.hidesBiliBanner"
        static let hidesBiliResume = "MyDouyin.local.hidesBiliResume"
        static let hidesHotSearch = "MyDouyin.local.hidesHotSearch"
        static let searchScope = "MyDouyin.local.searchScope"
        static let leftSwipeOpensAuthor = "MyDouyin.local.leftSwipeOpensAuthor"
        static let dramaAutoplayNext = "MyDouyin.local.dramaAutoplayNext"
        static let douyinTabOrder = "MyDouyin.local.douyinTabOrder"
        static let hidesDouyinInbox = "MyDouyin.local.hidesDouyinInbox"
        static let xhsTextPercent = "MyDouyin.local.xhsTextPercent"
        static let xhsBrowsePercent = "MyDouyin.local.xhsBrowsePercent"
        static let hongguoCompactList = "MyDouyin.local.hongguoCompactList"
        static let liveCompactList = "MyDouyin.local.liveCompactList"
        static let recentModes = "MyDouyin.local.recentModes"
        static let launchMode = "MyDouyin.local.launchMode"
        static let launchChannels = "MyDouyin.local.launchChannels"
        static let liveGridLayout = "MyDouyin.local.liveGridLayout"
        static let pluginVideoScale = "MyDouyin.local.pluginVideoScale."
        static let hiddenLiveChannels = "MyDouyin.local.hiddenLiveChannels"
        static let cachedChannelsByMode = "MyDouyin.local.cachedChannelsByMode.v1"
    }

    /// The settings only the iOS app has; the core knows nothing of them.
    private static func loadLocalSettings(over base: AppSettings, defaults: UserDefaults) -> AppSettings {
        var settings = base
        if let raw = defaults.string(forKey: LocalSettingsKey.appearance), let value = AppAppearanceMode(rawValue: raw) {
            settings.appearance = value
        }
        if let raw = defaults.string(forKey: LocalSettingsKey.readerPaperTheme), let value = ReaderPaperTheme(rawValue: raw) {
            settings.readerPaperTheme = value
        }
        if defaults.object(forKey: LocalSettingsKey.readerFontSize) != nil {
            settings.readerFontSize = CGFloat(defaults.double(forKey: LocalSettingsKey.readerFontSize))
        }
        settings.readerAutoScrollWPM = defaults.integer(forKey: LocalSettingsKey.readerAutoScrollWPM)
        if let raw = defaults.string(forKey: LocalSettingsKey.defaultQuality), let value = DefaultQuality(rawValue: raw) {
            settings.defaultQuality = value
        }
        if let raw = defaults.string(forKey: LocalSettingsKey.douyinOrient), let value = DouyinOrient(rawValue: raw) {
            settings.douyinOrient = value
        }
        if let raw = defaults.string(forKey: LocalSettingsKey.videoRotation), let value = VideoRotation(rawValue: raw) {
            settings.videoRotation = value
        }
        if let raw = defaults.string(forKey: LocalSettingsKey.videoMirror), let value = VideoMirror(rawValue: raw) {
            settings.videoMirror = value
        }
        settings.hidesShortCaption = defaults.bool(forKey: LocalSettingsKey.hidesShortCaption)
        settings.hidesHongguoProgress = defaults.bool(forKey: LocalSettingsKey.hidesHongguoProgress)
        settings.showsPauseIcon = defaults.object(forKey: LocalSettingsKey.showsPauseIcon) as? Bool ?? true
        settings.hidesBiliBanner = defaults.bool(forKey: LocalSettingsKey.hidesBiliBanner)
        settings.hidesBiliResume = defaults.bool(forKey: LocalSettingsKey.hidesBiliResume)
        settings.hidesHotSearch = defaults.bool(forKey: LocalSettingsKey.hidesHotSearch)
        settings.searchScope = defaults.string(forKey: LocalSettingsKey.searchScope).flatMap(SearchScope.init) ?? .currentMode
        settings.leftSwipeOpensAuthor = defaults.object(forKey: LocalSettingsKey.leftSwipeOpensAuthor) as? Bool ?? true
        settings.dramaAutoplayNext = defaults.object(forKey: LocalSettingsKey.dramaAutoplayNext) as? Bool ?? true
        settings.douyinTabOrder = defaults.stringArray(forKey: LocalSettingsKey.douyinTabOrder) ?? []
        settings.hidesDouyinInbox = defaults.bool(forKey: LocalSettingsKey.hidesDouyinInbox)
        if let percent = defaults.object(forKey: LocalSettingsKey.xhsTextPercent) as? Int, AppSettings.xhsTextPercents.contains(percent) {
            settings.xhsTextPercent = percent
        }
        if let percent = defaults.object(forKey: LocalSettingsKey.xhsBrowsePercent) as? Int, AppSettings.xhsBrowsePercents.contains(percent) {
            settings.xhsBrowsePercent = percent
        }
        return settings
    }

    private func persistLocalSettings() {
        defaults.set(settings.appearance.rawValue, forKey: LocalSettingsKey.appearance)
        defaults.set(settings.readerPaperTheme.rawValue, forKey: LocalSettingsKey.readerPaperTheme)
        defaults.set(Double(settings.readerFontSize), forKey: LocalSettingsKey.readerFontSize)
        defaults.set(settings.readerAutoScrollWPM, forKey: LocalSettingsKey.readerAutoScrollWPM)
        defaults.set(settings.defaultQuality.rawValue, forKey: LocalSettingsKey.defaultQuality)
        defaults.set(settings.douyinOrient.rawValue, forKey: LocalSettingsKey.douyinOrient)
        defaults.set(settings.videoRotation.rawValue, forKey: LocalSettingsKey.videoRotation)
        defaults.set(settings.videoMirror.rawValue, forKey: LocalSettingsKey.videoMirror)
        defaults.set(settings.hidesShortCaption, forKey: LocalSettingsKey.hidesShortCaption)
        defaults.set(settings.hidesHongguoProgress, forKey: LocalSettingsKey.hidesHongguoProgress)
        defaults.set(settings.showsPauseIcon, forKey: LocalSettingsKey.showsPauseIcon)
        defaults.set(settings.hidesBiliBanner, forKey: LocalSettingsKey.hidesBiliBanner)
        defaults.set(settings.hidesBiliResume, forKey: LocalSettingsKey.hidesBiliResume)
        defaults.set(settings.hidesHotSearch, forKey: LocalSettingsKey.hidesHotSearch)
        defaults.set(settings.searchScope.rawValue, forKey: LocalSettingsKey.searchScope)
        defaults.set(settings.leftSwipeOpensAuthor, forKey: LocalSettingsKey.leftSwipeOpensAuthor)
        defaults.set(settings.dramaAutoplayNext, forKey: LocalSettingsKey.dramaAutoplayNext)
        defaults.set(settings.douyinTabOrder, forKey: LocalSettingsKey.douyinTabOrder)
        defaults.set(settings.hidesDouyinInbox, forKey: LocalSettingsKey.hidesDouyinInbox)
        defaults.set(settings.xhsTextPercent, forKey: LocalSettingsKey.xhsTextPercent)
        defaults.set(settings.xhsBrowsePercent, forKey: LocalSettingsKey.xhsBrowsePercent)
    }

    // MARK: - Modes & channels

    var visibleGroups: [ModeGroup] {
        ModeGroup.allCases.filter { !visibleModes(in: $0).isEmpty }
    }

    /// The group's installed, shown modes: built-ins, then plugins the core lists in that group.
    func visibleModes(in group: ModeGroup) -> [ModeID] {
        group.modes.filter { !settings.hiddenModes.contains($0) }
    }

    func primaryMode(for group: ModeGroup) -> ModeID {
        let visible = visibleModes(in: group)
        if let current = rememberedModes[group], visible.contains(current) {
            return current
        }
        return visible.first ?? group.modes.first ?? .douyin
    }

    /// Where the app goes when the active mode disappears: the default mode when it is still
    /// installed and shown, else the first shown group's mode.
    var fallbackMode: ModeID? {
        let mode = settings.defaultMode
        if isInstalled(mode), !settings.hiddenModes.contains(mode) { return mode }
        return visibleGroups.first.map(primaryMode(for:))
    }

    /// A plugin a link opened the app on before the core listed any (#1998), until it does or another platform is chosen.
    private var awaitedMode: ModeID?

    func selectOnceInstalled(_ mode: ModeID) {
        awaitedMode = mode
    }

    func selectMode(_ mode: ModeID) {
        activeMode = mode
        awaitedMode = nil
        rememberedModes[mode.group] = mode
        recentModes = [mode] + recentModes.filter { $0 != mode }.prefix(HomeScreenShortcuts.limit - 1)
        defaults.set(recentModes.map(\.rawValue), forKey: LocalSettingsKey.recentModes)
        NotificationCenter.default.post(name: .myDouyinModeDidChange, object: self)
        if mode == .hongguo { syncHongguoCloud(force: false) }
    }

    /// Pulls 红果's cloud history, 追剧 and reservations into the core (POST /api/v1/hongguo/sync)
    /// when signed in, at most once per `hongguoSyncInterval` unless `force`d, then refreshes what
    /// shows them.
    private func syncHongguoCloud(force: Bool) {
        guard let coreClient, hongguoSyncTask == nil, modeStatuses[.hongguo]?.signedIn == true else { return }
        let now = Date()
        if !force, let lastHongguoSync, now.timeIntervalSince(lastHongguoSync) < Self.hongguoSyncInterval { return }
        lastHongguoSync = now
        hongguoSyncTask = Task {
            defer { hongguoSyncTask = nil }
            guard (try? await coreClient.syncHongguo()) != nil else { return }
            await refreshHistory()
            NotificationCenter.default.post(name: .myDouyinHongguoDidSync, object: self)
        }
    }

    func selectOrCycleGroup(_ group: ModeGroup) {
        let visible = visibleModes(in: group)
        guard !visible.isEmpty else { return }
        if activeMode.group == group, visible.count > 1, let idx = visible.firstIndex(of: activeMode) {
            selectMode(visible[(idx + 1) % visible.count])
        } else {
            selectMode(primaryMode(for: group))
        }
    }

    /// Filters MyLive's tabs by the user's hidden set while keeping at least one visible tab.
    private func visibleLiveChannels(from raw: [ChannelTab]) -> [ChannelTab] {
        guard !hiddenLiveChannels.isEmpty else { return raw }
        let filtered = raw.filter { !hiddenLiveChannels.contains($0.id) }
        if !filtered.isEmpty { return filtered }
        return raw.first.map { [$0] } ?? []
    }

    /// 私信 among 抖音's top tabs: a page of the app's own, so the core does not list it.
    static let douyinInboxTab = ChannelTab(
        id: "ios:inbox", title: Locale.preferredLanguages.first?.hasPrefix("zh") == false ? "Messages" : "私信", kind: .inbox
    )

    /// 抖音's `tabs` with 私信 after 推荐, or where the user moved it.
    func withDouyinInbox(_ tabs: [ChannelTab]) -> [ChannelTab] {
        var result = tabs
        let index = tabs.firstIndex { $0.id == "recommend" }.map { $0 + 1 } ?? tabs.endIndex
        result.insert(Self.douyinInboxTab, at: index)
        return sortedDouyinTabs(result)
    }

    /// `tabs` in the user's order; ones the core added since come last, in its order.
    private func sortedDouyinTabs(_ tabs: [ChannelTab]) -> [ChannelTab] {
        let order = settings.douyinTabOrder
        return tabs.enumerated()
            .sorted { (order.firstIndex(of: $0.element.id) ?? order.count, $0.offset) < (order.firstIndex(of: $1.element.id) ?? order.count, $1.offset) }
            .map(\.element)
    }

    /// Refreshes `douyinChannelCatalog` from the core.
    func loadDouyinChannelCatalog() async {
        guard let coreClient, let all = try? await coreClient.allChannels(mode: .douyin), !all.isEmpty else { return }
        douyinChannelCatalog = all.map { CoreMediaRepository.channelTab($0, mode: .douyin) }
    }

    /// Shows or hides one of 抖音's top tabs (#1342). False, changing nothing, for the last one shown.
    @discardableResult
    func setDouyinChannel(_ channelId: String, visible: Bool) -> Bool {
        var hidden = settings.hiddenDouyinChannels.filter { $0 != channelId }
        if !visible { hidden.append(channelId) }
        guard douyinChannelCatalog.contains(where: { !hidden.contains($0.id) }) else { return false }
        settings.hiddenDouyinChannels = hidden
        return true
    }

    /// 屏蔽作者 (#1373): 推荐 and App 推荐 leave the author's videos out from now on. Throws, blocking no one,
    /// when the core does not take it.
    func blockDouyinAuthor(of card: MediaCard) async throws {
        if coreSettingsBase == nil { applyCoreSettings(try await client().settings()) }
        settings.douyinBlockedAuthors.removeAll { $0.secUid == card.authorId }
        settings.douyinBlockedAuthors.append(CoreBlockedAuthor(secUid: card.authorId, name: card.author))
        try await saveSettingsToCore()
    }

    /// Every MyLive tab returned by the core/repository before local hiding.
    func allLiveChannels() -> [ChannelTab] {
        if let cached = channelsByMode[.live] { return cached }
        if usesMockData { return repository.channels(for: .live) }
        return cachedChannelsByMode[.live] ?? Self.builtinSeedChannels(for: .live)
    }

    /// The mode's channels: live core tabs once loaded, else disk-cached tabs from the previous
    /// session, else built-in default tabs so cold launch and mode switches start without waiting.
    func channels(for mode: ModeID) -> [ChannelTab] {
        let raw: [ChannelTab]
        if let loaded = channelsByMode[mode] {
            raw = loaded
        } else if usesMockData {
            raw = repository.channels(for: mode)
        } else if let cached = cachedChannelsByMode[mode], !cached.isEmpty {
            raw = cached
        } else {
            raw = Self.builtinSeedChannels(for: mode, hideTVBoxDisk: settings.hideTVBoxDisk)
        }
        switch mode {
        case .live: return visibleLiveChannels(from: raw)
        case .douyin: return sortedDouyinTabs(raw)
        default: return raw
        }
    }

    /// Whether `mode` opens on an immersive full-screen swipe tab (`推荐` / `For You` / `刷剧`).
    /// Used on frame 0 so the window and browse chrome never flash light canvas before channels load.
    func opensImmersive(for mode: ModeID) -> Bool {
        let tabs = channels(for: mode)
        let activeId = activeChannelId(for: mode)
        if let channel = tabs.first(where: { $0.id == activeId }) ?? tabs.first {
            return channel.kind.isImmersiveSwipe
        }
        return mode.isVerticalFeed || mode.content == .drama
    }

    /// Fetches the mode's channels (GET /api/v1/modes/{mode}/channels) and caches them.
    func loadChannels(for mode: ModeID) async throws -> [ChannelTab] {
        let tabs = try await media().channels(for: mode)
        channelsByMode[mode] = tabs
        if !usesMockData, !tabs.isEmpty {
            cachedChannelsByMode[mode] = tabs
            persistCachedChannels()
        }
        return channels(for: mode)
    }

    // MARK: - Startup channel seeds & first-page feed snapshot cache

    static func builtinSeedChannels(for mode: ModeID, hideTVBoxDisk: Bool = false) -> [ChannelTab] {
        switch mode {
        case .douyin:
            return [
                ChannelTab(id: "recommend", title: "推荐", kind: .shortFeed),
                ChannelTab(id: "app", title: "App 推荐", kind: .shortFeed),
                ChannelTab(id: "picks", title: "精选", kind: .grid),
                ChannelTab(id: "follow", title: "关注", kind: .grid),
                ChannelTab(id: "follow_live", title: "关注直播", kind: .live),
                ChannelTab(id: "live", title: "直播", kind: .live),
                ChannelTab(id: "history", title: "历史", kind: .grid),
                ChannelTab(id: "mine", title: "我的", kind: .grid),
            ]
        case .tiktok:
            return [
                ChannelTab(id: "foryou", title: "For You", kind: .shortFeed),
                ChannelTab(id: "following", title: "关注", kind: .grid),
                ChannelTab(id: "live", title: "直播", kind: .live),
            ]
        case .hongguo:
            return [
                ChannelTab(id: "recommend", title: "刷剧", kind: .dramaFeed),
                ChannelTab(id: "discover", title: "推荐", kind: .grid),
                ChannelTab(id: "live_action", title: "真人剧", kind: .grid),
                ChannelTab(id: "comic", title: "漫剧", kind: .grid),
                ChannelTab(id: "category", title: "分类", kind: .grid),
                ChannelTab(id: "rank", title: "榜单", kind: .grid),
                ChannelTab(id: "track", title: "追剧", kind: .grid),
            ]
        case .bili:
            return [
                ChannelTab(id: "home", title: "首页", kind: .grid),
                ChannelTab(id: "dynamic", title: "动态", kind: .grid),
                ChannelTab(id: "hot", title: "热门", kind: .grid),
                ChannelTab(id: "pgc", title: "番剧", kind: .grid),
                ChannelTab(id: "live", title: "直播", kind: .live),
                ChannelTab(id: "mine", title: "我的", kind: .grid),
            ]
        case .youtube:
            return [
                ChannelTab(id: "home", title: "首页", kind: .grid),
                ChannelTab(id: "subs", title: "订阅", kind: .grid),
                ChannelTab(id: "music", title: "音乐", kind: .grid),
                ChannelTab(id: "news", title: "新闻", kind: .grid),
                ChannelTab(id: "courses", title: "课程", kind: .grid),
                ChannelTab(id: "sports", title: "体育", kind: .grid),
                ChannelTab(id: "live", title: "直播", kind: .live),
                ChannelTab(id: "library", title: "媒体库", kind: .grid),
            ]
        case .renren:
            return [
                ChannelTab(id: "home", title: "精选", kind: .shelves),
                ChannelTab(id: "filter", title: "片库", kind: .grid),
                ChannelTab(id: "rank", title: "榜单", kind: .grid),
                ChannelTab(id: "mine", title: "追剧", kind: .grid),
            ]
        case .tvbox:
            var tabs = [
                ChannelTab(id: "discover", title: "发现", kind: .shelves),
                ChannelTab(id: "library", title: "片库", kind: .grid),
                ChannelTab(id: "disk", title: "网盘", kind: .sources),
                ChannelTab(id: "live", title: "直播", kind: .live),
                ChannelTab(id: "sources", title: "片源", kind: .sources),
            ]
            if hideTVBoxDisk {
                tabs.removeAll { $0.id == "disk" }
            }
            return tabs
        case .live:
            return [
                ChannelTab(id: "live", title: "开播中", kind: .live),
                ChannelTab(id: "all", title: "全部关注", kind: .live),
                ChannelTab(id: "huya", title: "虎牙", kind: .live),
                ChannelTab(id: "douyu", title: "斗鱼", kind: .live),
                ChannelTab(id: "bilibili", title: "B站", kind: .live),
                ChannelTab(id: "douyin", title: "抖音", kind: .live),
                ChannelTab(id: "twitch", title: "Twitch", kind: .live),
                ChannelTab(id: "kick", title: "Kick", kind: .live),
                ChannelTab(id: "soop", title: "SOOP", kind: .live),
                ChannelTab(id: "pandatv", title: "PandaTV", kind: .live),
                ChannelTab(id: "rec_huya", title: "虎牙热门", kind: .live),
                ChannelTab(id: "rec_douyu", title: "斗鱼热门", kind: .live),
                ChannelTab(id: "rec_bili", title: "B站热门", kind: .live),
                ChannelTab(id: "rec_dy", title: "抖音热门", kind: .live),
                ChannelTab(id: "rec_twitch", title: "Twitch热门", kind: .live),
                ChannelTab(id: "rec_kick", title: "Kick热门", kind: .live),
                ChannelTab(id: "rec_soop", title: "SOOP热门", kind: .live),
                ChannelTab(id: "rec_pandatv", title: "PandaTV热门", kind: .live),
            ]
        case .fanqie:
            return [
                ChannelTab(id: "discover", title: "推荐", kind: .books),
                ChannelTab(id: "shelf", title: "书架", kind: .books),
                ChannelTab(id: "recent", title: "最近在读", kind: .books),
                ChannelTab(id: "rank", title: "排行", kind: .books),
            ]
        case .ximalaya:
            return [
                ChannelTab(id: "home", title: "推荐", kind: .audio),
                ChannelTab(id: "filter", title: "分类库", kind: .audio),
                ChannelTab(id: "rank", title: "榜单", kind: .audio),
                ChannelTab(id: "mine", title: "订阅", kind: .audio),
            ]
        default:
            return []
        }
    }

    private struct CachedChannelTabRecord: Codable {
        let id: String
        let title: String
        let kind: String
    }

    private static func loadCachedChannels(defaults: UserDefaults) -> [ModeID: [ChannelTab]] {
        guard let data = defaults.data(forKey: LocalSettingsKey.cachedChannelsByMode),
              let raw = try? JSONDecoder().decode([String: [CachedChannelTabRecord]].self, from: data) else {
            return [:]
        }
        var out: [ModeID: [ChannelTab]] = [:]
        for (modeKey, records) in raw where !modeKey.isEmpty && !records.isEmpty {
            let tabs = records.compactMap { record -> ChannelTab? in
                guard !record.id.isEmpty, let kind = ChannelKind(rawValue: record.kind) else { return nil }
                return ChannelTab(id: record.id, title: record.title, kind: kind)
            }
            if !tabs.isEmpty {
                out[ModeID(rawValue: modeKey)] = tabs
            }
        }
        return out
    }

    private func persistCachedChannels() {
        var payload: [String: [CachedChannelTabRecord]] = [:]
        for (mode, tabs) in cachedChannelsByMode where !tabs.isEmpty {
            payload[mode.rawValue] = tabs.map {
                CachedChannelTabRecord(id: $0.id, title: $0.title, kind: $0.kind.rawValue)
            }
        }
        guard let data = try? JSONEncoder().encode(payload) else { return }
        defaults.set(data, forKey: LocalSettingsKey.cachedChannelsByMode)
    }

    private static func defaultFeedCacheDirectory() -> URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("feed-snapshots-v1", isDirectory: true)
    }

    private static func feedSnapshotKey(mode: ModeID, channelId: String) -> String {
        let sanitize: (String) -> String = { raw in
            String(raw.map { ch in
                ch.isLetter || ch.isNumber || ch == "-" || ch == "_" ? ch : "_"
            })
        }
        return "\(sanitize(mode.rawValue))__\(sanitize(channelId))"
    }

    /// Returns a previously cached first-page feed snapshot (memory first, then disk) for instant
    /// stale-while-revalidate display on cold launch and mode switches.
    func cachedFeedSnapshot(mode: ModeID, channelId: String) -> PagedFeedResult? {
        guard !usesMockData, !channelId.isEmpty else { return nil }
        let key = Self.feedSnapshotKey(mode: mode, channelId: channelId)
        if let memory = feedSnapshotCache[key] {
            return rehydrateFeedSnapshot(memory)
        }
        guard let dir = feedCacheDirectory else { return nil }
        let fileURL = dir.appendingPathComponent("\(key).json", isDirectory: false)
        guard let data = try? Data(contentsOf: fileURL),
              let record = try? JSONDecoder().decode(CachedFeedSnapshotRecord.self, from: data) else {
            return nil
        }
        let decoded = record.toModel(client: coreClient)
        feedSnapshotCache[key] = decoded
        return decoded
    }

    /// Persists a non-empty first-page feed snapshot to memory and disk (using raw image URLs so
    /// ephemeral loopback ports/tokens from an earlier launch never go stale).
    func saveFeedSnapshot(_ result: PagedFeedResult, mode: ModeID, channelId: String) {
        guard !usesMockData, !channelId.isEmpty else { return }
        let snap = result.snapshot
        guard snap.hero != nil || !snap.shelves.isEmpty || !snap.gridItems.isEmpty else { return }
        let key = Self.feedSnapshotKey(mode: mode, channelId: channelId)
        feedSnapshotCache[key] = result
        guard let dir = feedCacheDirectory else { return }
        let record = CachedFeedSnapshotRecord(result: result, client: coreClient)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        guard let data = try? encoder.encode(record) else { return }
        let fileURL = dir.appendingPathComponent("\(key).json", isDirectory: false)
        Task.detached(priority: .utility) {
            let fm = FileManager.default
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    /// Takes cards out of the first page a cold start shows before the core answers, or the video just
    /// hidden would open the feed again (#1373).
    func dropCachedCards(mode: ModeID, channelId: String, where gone: (MediaCard) -> Bool) {
        guard let cached = cachedFeedSnapshot(mode: mode, channelId: channelId) else { return }
        let snap = cached.snapshot
        let items = snap.gridItems.filter { !gone($0) }
        guard items.count != snap.gridItems.count else { return }
        guard !items.isEmpty else {
            let key = Self.feedSnapshotKey(mode: mode, channelId: channelId)
            feedSnapshotCache[key] = nil
            if let dir = feedCacheDirectory { try? FileManager.default.removeItem(at: dir.appendingPathComponent("\(key).json")) }
            return
        }
        saveFeedSnapshot(PagedFeedResult(
            snapshot: FeedSnapshot(
                mode: snap.mode, channelId: snap.channelId, hero: snap.hero, filterChips: snap.filterChips,
                shelves: snap.shelves, gridItems: items
            ),
            filters: cached.filters, nextCursor: cached.nextCursor, hasMore: cached.hasMore
        ), mode: mode, channelId: channelId)
    }

    func clearFeedSnapshots() {
        feedSnapshotCache.removeAll()
        guard let dir = feedCacheDirectory else { return }
        Task.detached(priority: .utility) {
            try? FileManager.default.removeItem(at: dir)
        }
    }

    private func rehydrateFeedSnapshot(_ result: PagedFeedResult) -> PagedFeedResult {
        guard let coreClient else { return result }
        let rehydrate: (MediaCard) -> MediaCard = { card in
            let rawCover = coreClient.rawImageURL(card.coverURL)
            let nextCover = rawCover.isEmpty ? card.coverURL : (coreClient.imageURL(for: rawCover, source: card.source.rawValue) ?? card.coverURL)
            let rawAvatar = coreClient.rawImageURL(card.authorAvatarURL)
            let nextAvatar = rawAvatar.isEmpty ? card.authorAvatarURL : (coreClient.imageURL(for: rawAvatar, source: card.source.rawValue) ?? card.authorAvatarURL)
            return MediaCard(
                id: card.id, source: card.source, title: card.title, subtitle: card.subtitle,
                author: card.author, authorId: card.authorId, aspect: card.aspect, badge: card.badge,
                categoryTag: card.categoryTag, score: card.score, durationSec: card.durationSec,
                progressSec: card.progressSec, episode: card.episode, totalEpisodes: card.totalEpisodes,
                isLive: card.isLive, isVertical: card.isVertical, viewerCountText: card.viewerCountText,
                likeCountText: card.likeCountText, commentCountText: card.commentCountText,
                publishedText: card.publishedText, artworkMood: card.artworkMood,
                artworkMonogram: card.artworkMonogram, coverURL: nextCover, ref: card.ref,
                extra: card.extra, authorAvatarURL: nextAvatar
            )
        }
        let snap = result.snapshot
        return PagedFeedResult(
            snapshot: FeedSnapshot(
                mode: snap.mode,
                channelId: snap.channelId,
                hero: snap.hero.map(rehydrate),
                filterChips: snap.filterChips,
                shelves: snap.shelves.map { shelf in
                    MediaShelf(id: shelf.id, title: shelf.title, subtitle: shelf.subtitle, aspect: shelf.aspect, items: shelf.items.map(rehydrate))
                },
                gridItems: snap.gridItems.map(rehydrate)
            ),
            filters: result.filters,
            nextCursor: result.nextCursor,
            hasMore: result.hasMore
        )
    }

    private struct CachedFilterOptionRecord: Codable {
        let value: String
        let label: String
    }

    private struct CachedFilterGroupRecord: Codable {
        let key: String
        let label: String
        let options: [CachedFilterOptionRecord]
    }

    private struct CachedMediaCardRecord: Codable {
        let id: String
        let source: String
        let title: String
        let subtitle: String
        let author: String
        let authorId: String
        let aspect: String
        let badge: String
        let categoryTag: String
        let score: String
        let durationSec: Int
        let progressSec: Int
        let episode: Int
        let totalEpisodes: Int
        let isLive: Bool
        let isVertical: Bool
        let viewerCountText: String
        let likeCountText: String
        let commentCountText: String
        let publishedText: String
        let artworkMood: String
        let artworkMonogram: String
        let coverRawURL: String
        let ref: Int64
        let extra: [String: JSONValue]
        let authorAvatarRawURL: String

        init(card: MediaCard, client: CoreClient?) {
            id = card.id
            source = card.source.rawValue
            title = card.title
            subtitle = card.subtitle
            author = card.author
            authorId = card.authorId
            aspect = card.aspect.rawValue
            badge = card.badge
            categoryTag = card.categoryTag
            score = card.score
            durationSec = card.durationSec
            progressSec = card.progressSec
            episode = card.episode
            totalEpisodes = card.totalEpisodes
            isLive = card.isLive
            isVertical = card.isVertical
            viewerCountText = card.viewerCountText
            likeCountText = card.likeCountText
            commentCountText = card.commentCountText
            publishedText = card.publishedText
            artworkMood = card.artworkMood.rawValue
            artworkMonogram = card.artworkMonogram
            coverRawURL = client?.rawImageURL(card.coverURL) ?? Self.stripLoopbackImageProxy(card.coverURL)
            ref = card.ref
            extra = card.extra
            authorAvatarRawURL = client?.rawImageURL(card.authorAvatarURL) ?? Self.stripLoopbackImageProxy(card.authorAvatarURL)
        }

        private static func stripLoopbackImageProxy(_ url: URL?) -> String {
            guard let url else { return "" }
            if let host = url.host?.lowercased(),
               (host == "127.0.0.1" || host == "localhost" || host == "::1"),
               url.path.hasSuffix("/image"),
               let raw = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "url" })?.value {
                return raw
            }
            return url.absoluteString
        }

        func toModel(client: CoreClient?) -> MediaCard {
            let mode = ModeID(rawValue: source)
            let resolveURL: (String) -> URL? = { raw in
                guard !raw.isEmpty else { return nil }
                if let client {
                    return client.imageURL(for: raw, source: source)
                }
                return URL(string: raw)
            }
            return MediaCard(
                id: id,
                source: mode,
                title: title,
                subtitle: subtitle,
                author: author,
                authorId: authorId,
                aspect: MediaAspect(rawValue: aspect) ?? (isVertical ? .vertical : .landscape),
                badge: badge,
                categoryTag: categoryTag,
                score: score,
                durationSec: durationSec,
                progressSec: progressSec,
                episode: episode,
                totalEpisodes: totalEpisodes,
                isLive: isLive,
                isVertical: isVertical,
                viewerCountText: viewerCountText,
                likeCountText: likeCountText,
                commentCountText: commentCountText,
                publishedText: publishedText,
                artworkMood: ArtworkMood(rawValue: artworkMood) ?? CoreMediaRepository.mood(seed: source + "/" + id),
                artworkMonogram: artworkMonogram,
                coverURL: resolveURL(coverRawURL),
                ref: ref,
                extra: extra,
                authorAvatarURL: resolveURL(authorAvatarRawURL)
            )
        }
    }

    private struct CachedMediaShelfRecord: Codable {
        let id: String
        let title: String
        let subtitle: String
        let aspect: String
        let items: [CachedMediaCardRecord]
    }

    private struct CachedFeedSnapshotRecord: Codable {
        let mode: String
        let channelId: String
        let hero: CachedMediaCardRecord?
        let filterChips: [String]
        let shelves: [CachedMediaShelfRecord]
        let gridItems: [CachedMediaCardRecord]
        let filters: [CachedFilterGroupRecord]
        let nextCursor: String
        let hasMore: Bool

        init(result: PagedFeedResult, client: CoreClient?) {
            let snap = result.snapshot
            mode = snap.mode.rawValue
            channelId = snap.channelId
            hero = snap.hero.map { CachedMediaCardRecord(card: $0, client: client) }
            filterChips = snap.filterChips
            shelves = snap.shelves.map { shelf in
                CachedMediaShelfRecord(
                    id: shelf.id, title: shelf.title, subtitle: shelf.subtitle,
                    aspect: shelf.aspect.rawValue,
                    items: shelf.items.map { CachedMediaCardRecord(card: $0, client: client) }
                )
            }
            gridItems = snap.gridItems.map { CachedMediaCardRecord(card: $0, client: client) }
            filters = result.filters.map { group in
                CachedFilterGroupRecord(
                    key: group.key, label: group.label,
                    options: group.options.map { CachedFilterOptionRecord(value: $0.value, label: $0.label) }
                )
            }
            nextCursor = result.nextCursor
            hasMore = result.hasMore
        }

        func toModel(client: CoreClient?) -> PagedFeedResult {
            let snap = FeedSnapshot(
                mode: ModeID(rawValue: mode),
                channelId: channelId,
                hero: hero?.toModel(client: client),
                filterChips: filterChips,
                shelves: shelves.map { shelf in
                    MediaShelf(
                        id: shelf.id, title: shelf.title, subtitle: shelf.subtitle,
                        aspect: MediaAspect(rawValue: shelf.aspect) ?? .poster,
                        items: shelf.items.map { $0.toModel(client: client) }
                    )
                },
                gridItems: gridItems.map { $0.toModel(client: client) }
            )
            let filterModels = filters.map { group in
                FilterGroupItem(
                    key: group.key, label: group.label,
                    options: group.options.map { FilterOptionItem(value: $0.value, label: $0.label) }
                )
            }
            return PagedFeedResult(snapshot: snap, filters: filterModels, nextCursor: nextCursor, hasMore: hasMore)
        }
    }

    /// Hides a MyLive top group tab (built-in or imported) and persists it across reloads/restarts (#1265).
    @discardableResult
    func hideLiveChannel(_ channelId: String) -> Bool {
        let trimmed = channelId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let visible = channels(for: .live)
        guard visible.count > 1, visible.contains(where: { $0.id == trimmed }) else { return false }
        hiddenLiveChannels.insert(trimmed)
        defaults.set(Array(hiddenLiveChannels).sorted(), forKey: LocalSettingsKey.hiddenLiveChannels)
        let remaining = channels(for: .live)
        if selectedChannelByMode[.live] == trimmed {
            selectedChannelByMode[.live] = remaining.first?.id
        }
        if launchChannels[.live] == trimmed {
            launchChannels.removeValue(forKey: .live)
            defaults.set(
                Dictionary(uniqueKeysWithValues: launchChannels.map { ($0.key.rawValue, $0.value) }),
                forKey: LocalSettingsKey.launchChannels
            )
        }
        NotificationCenter.default.post(name: .myDouyinSettingsDidChange, object: self)
        return true
    }

    /// Restores a single hidden MyLive top group tab (#1265).
    func unhideLiveChannel(_ channelId: String) {
        guard hiddenLiveChannels.remove(channelId) != nil else { return }
        if hiddenLiveChannels.isEmpty {
            defaults.removeObject(forKey: LocalSettingsKey.hiddenLiveChannels)
        } else {
            defaults.set(Array(hiddenLiveChannels).sorted(), forKey: LocalSettingsKey.hiddenLiveChannels)
        }
        NotificationCenter.default.post(name: .myDouyinSettingsDidChange, object: self)
    }

    /// Restores all hidden MyLive top group tabs (#1265).
    func restoreHiddenLiveChannels() {
        guard !hiddenLiveChannels.isEmpty else { return }
        hiddenLiveChannels.removeAll()
        defaults.removeObject(forKey: LocalSettingsKey.hiddenLiveChannels)
        NotificationCenter.default.post(name: .myDouyinSettingsDidChange, object: self)
    }

    func activeChannelId(for mode: ModeID, among visibleTabs: [ChannelTab]? = nil) -> String {
        let tabs = visibleTabs ?? channels(for: mode)
        if let saved = selectedChannelByMode[mode], tabs.isEmpty || tabs.contains(where: { $0.id == saved }) {
            return saved
        }
        if let launch = launchChannels[mode], tabs.contains(where: { $0.id == launch }) {
            return launch
        }
        // 私信 put first is still not where 抖音 opens.
        return tabs.first { $0.kind != .inbox }?.id ?? ""
    }

    func selectChannel(_ channelId: String, for mode: ModeID) {
        selectedChannelByMode[mode] = channelId
    }

    /// Sets the mode the app opens on, here and as the core's default mode.
    func setLaunchMode(_ mode: ModeID) {
        launchMode = mode
        defaults.set(mode.rawValue, forKey: LocalSettingsKey.launchMode)
        settings.defaultMode = mode
    }

    /// Sets the tab `mode` opens on; nil goes back to its first tab.
    func setLaunchChannel(_ channelId: String?, for mode: ModeID) {
        launchChannels[mode] = channelId
        defaults.set(
            Dictionary(uniqueKeysWithValues: launchChannels.map { ($0.key.rawValue, $0.value) }),
            forKey: LocalSettingsKey.launchChannels
        )
        NotificationCenter.default.post(name: .myDouyinSettingsDidChange, object: self)
    }

    func setLiveGridLayout(_ layout: LiveGridLayout) {
        liveGridLayout = layout
        defaults.set(layout.rawValue, forKey: LocalSettingsKey.liveGridLayout)
    }

    /// Follows the live room a pasted link, share text or room number names (POST /api/v1/live/follows).
    /// `added` is false when it was already followed.
    func followLive(input: String) async throws -> (card: MediaCard, added: Bool) {
        guard let coreClient, let coreRepository else {
            throw AppStoreError.coreUnavailable("内核还没启动，稍后再试")
        }
        let result = try await coreClient.followLive(input: input)
        return (coreRepository.card(result.card), result.added)
    }

    /// A backup file of `file`'s kind as the desktop writes it (#1110).
    func exportBackup(_ file: BackupFile) async throws -> Data {
        guard let coreClient else { throw AppStoreError.coreUnavailable("内核还没启动，稍后再试") }
        return try await coreClient.exportBackup(file)
    }

    /// Merges a backup file from the desktop or a phone, then refreshes what shows it.
    func importBackup(_ file: BackupFile, data: Data) async throws -> CoreBackupImportResult {
        guard let coreClient else { throw AppStoreError.coreUnavailable("内核还没启动，稍后再试") }
        let result = try await coreClient.importBackup(file, data: data)
        switch file {
        case .liveFollows:
            NotificationCenter.default.post(name: .myDouyinLiveFollowsDidChange, object: self)
        case .hongguoTrack:
            await refreshHistory()
            NotificationCenter.default.post(name: .myDouyinHongguoDidSync, object: self)
        }
        return result
    }

    func toggleHongguoLayout() {
        hongguoCompactList.toggle()
        defaults.set(hongguoCompactList, forKey: LocalSettingsKey.hongguoCompactList)
    }

    func toggleLiveLayout() {
        liveCompactList.toggle()
        defaults.set(liveCompactList, forKey: LocalSettingsKey.liveCompactList)
    }

    func cycleAppearance() {
        let all = AppAppearanceMode.allCases
        settings.appearance = all[(all.firstIndex(of: settings.appearance)! + 1) % all.count]
    }

    func toggleModeVisibility(_ mode: ModeID) -> Bool {
        let allVisible = ModeRegistry.shared.allModes.filter { !settings.hiddenModes.contains($0) }
        if !settings.hiddenModes.contains(mode) && allVisible.count <= 1 {
            return false
        }
        if settings.hiddenModes.contains(mode) {
            settings.hiddenModes.remove(mode)
        } else {
            settings.hiddenModes.insert(mode)
            if activeMode == mode, let fallback = allVisible.first(where: { $0 != mode }) {
                selectMode(fallback)
            }
        }
        return true
    }

    // MARK: - Accounts

    /// Notes that `page` is up for the user to sign in to `mode`; `endSignIn` when it is done.
    func beginSignIn(to mode: ModeID, on page: UIViewController) {
        if mode == .douyin { douyinSignInPage = page }
    }

    /// Has the login page about to open ask for a login instead of showing the one in use.
    func forgetDouyinWebLogin() async { await bridge?.forgetDouyinWebLogin() }

    func endSignIn(on page: UIViewController) {
        if douyinSignInPage === page { douyinSignInPage = nil }
    }

    /// POST /api/v1/auth/{mode}/logout, then the new login state.
    func logout(_ mode: ModeID) async throws {
        try await client().logout(mode: mode)
        if mode == .douyin { bridge?.forgetDouyinLogin() }
        await refreshModeStatuses()
    }

    /// Hands cookies to the mode (POST /api/v1/auth/{mode}/import), then the new login state.
    @discardableResult
    func importCookies(_ cookies: [CoreCookie], for mode: ModeID) async throws -> CoreAuthState {
        let client = try await client()
        if mode == .douyin { await bridge?.importingDouyinLogin(cookies) }
        let state = try await client.importAuth(mode: mode, payload: cookies)
        await refreshModeStatuses()
        return state
    }

    /// `importCookies` for 人人视频, whose login is a token.
    func importToken(_ token: String, for mode: ModeID) async throws -> CoreAuthState {
        let state = try await client().importAuth(mode: mode, payload: ["token": token])
        await refreshModeStatuses()
        return state
    }

    /// Forces the hidden reverse-bridge WebView to reload the mode's site afresh and notifies Core that
    /// local verification passed (`POST /api/v1/auth/{mode}/verified`, #761 / #1325).
    func markVerified(_ mode: ModeID) async throws {
        bridge?.reloadPage(of: mode)
        try await client().verified(mode: mode)
    }

    // MARK: - Library & History

    func recordHistory(_ card: MediaCard) {
        guard !settings.isIncognito(card.source) else { return }
        watchHistory.removeAll { $0.id == card.id && $0.source == card.source }
        watchHistory.insert(card, at: 0)
        NotificationCenter.default.post(name: .myDouyinLibraryDidChange, object: self)
    }

    /// Drops the card from history at once, then from the core's (DELETE /api/v1/hub/history).
    func removeHistory(_ card: MediaCard) {
        watchHistory.removeAll { $0.id == card.id && $0.source == card.source }
        NotificationCenter.default.post(name: .myDouyinLibraryDidChange, object: self)
        guard coreClient != nil else { return }
        Task { [weak self] in
            do {
                try await self?.deleteHistory(card)
                if card.source == .hongguo { self?.notifyHongguoTrackChanged() }
            } catch {
                await self?.refreshHistory()
            }
        }
    }

    /// Deletes the card's record from the core, or the record of each season a 红果 card folds.
    func deleteHistory(_ card: MediaCard) async throws {
        let seasons = HongguoSeasonGrouper.trackedSeasons(from: card).map(\.id)
        for id in seasons.isEmpty ? [card.id] : seasons {
            try await client().deleteHistory(source: card.source, id: id)
            watchHistory.removeAll { $0.id == id && $0.source == card.source }
        }
        NotificationCenter.default.post(name: .myDouyinLibraryDidChange, object: self)
    }

    func toggleCollection(_ card: MediaCard) -> Bool {
        guard card.source.siteCollects else {
            let saved = !isCollected(card)
            markBookmarked(saved, card: card)
            Task { try? await saveBookmark(saved, card: card) }
            return saved
        }
        if let idx = collections.firstIndex(where: { $0.id == card.id && $0.source == card.source }) {
            collections.remove(at: idx)
            NotificationCenter.default.post(name: .myDouyinLibraryDidChange, object: self)
            return false
        }
        collections.insert(card, at: 0)
        NotificationCenter.default.post(name: .myDouyinLibraryDidChange, object: self)
        return true
    }

    private func markBookmarked(_ saved: Bool, card: MediaCard) {
        bookmarks.removeAll { $0.id == card.id && $0.source == card.source }
        if saved { bookmarks.insert(card, at: 0) }
        NotificationCenter.default.post(name: .myDouyinLibraryDidChange, object: self)
    }

    /// Has the core keep what `markBookmarked` showed; what it holds shows again when it refuses.
    private func saveBookmark(_ saved: Bool, card: MediaCard) async throws {
        guard !usesMockData else { return }
        do {
            _ = try await client()
            try await coreRepository?.setBookmark(card, saved: saved)
        } catch {
            await refreshBookmarks()
            throw error
        }
    }

    /// Mirrors a collect the site confirmed, so `isCollected` agrees with it.
    func setCollected(_ collected: Bool, card: MediaCard) {
        guard card.source.siteCollects, collected != isCollected(card) else { return }
        _ = toggleCollection(card)
    }

    /// Notifies Hongguo 追剧 views (Browse & Library) to invalidate and refetch their track lists (#1267).
    func notifyHongguoTrackChanged() {
        NotificationCenter.default.post(name: .myDouyinHongguoDidSync, object: self)
    }

    /// 检查更新 for 红果's 追剧 (#1578), whose cards then say what is new. Returns what to tell the user.
    func checkHongguoUpdates() async -> String {
        guard !isCheckingHongguoUpdates else { return "正在检查追剧更新…" }
        isCheckingHongguoUpdates = true
        defer { isCheckingHongguoUpdates = false }
        do {
            let result = try await client().checkHongguoUpdates()
            lastHongguoUpdateCheck = Date()
            notifyHongguoTrackChanged()
            return "已检查 \(result.checked) 部追剧，" + (result.updated > 0 ? "\(result.updated) 部有更新" : "暂无更新")
                + (result.producers > 0 ? "，\(result.producers) 家出品方上新" : "")
        } catch {
            return "检查更新失败：\(PlaybackEngine.message(for: error))"
        }
    }

    /// The check 追剧 makes by itself when opened, as on Android; its cards load again only when something is new.
    func checkHongguoUpdatesQuietly() {
        guard Date().timeIntervalSince(lastHongguoUpdateCheck) >= 45 else { return }
        lastHongguoUpdateCheck = Date()
        Task {
            guard let result = try? await client().checkHongguoUpdates(), result.updated + result.producers > 0 else { return }
            notifyHongguoTrackChanged()
        }
    }

    /// Collects (追剧, 书架, 收藏) or un-collects the card in its platform account (POST /api/v1/play/interact).
    /// The local mark flips at once and flips back when the core refuses; demo data only flips it.
    /// Returns the collect count the core reports (0 when it has none).
    @discardableResult
    func setCollectedRemotely(_ collected: Bool, card: MediaCard) async throws -> Int64 {
        guard card.source.siteCollects else {
            markBookmarked(collected, card: card)
            try await saveBookmark(collected, card: card)
            return 0
        }
        setCollected(collected, card: card)
        guard !usesMockData else {
            if card.source == .hongguo {
                notifyHongguoTrackChanged()
            }
            return 0
        }
        do {
            let count = try await client().interact(CoreInteraction(
                source: card.source,
                id: card.id, authorId: card.authorId, action: .collect, on: collected
            )).favoriteCount
            if card.source == .hongguo {
                notifyHongguoTrackChanged()
            }
            return count
        } catch {
            setCollected(!collected, card: card)
            throw error
        }
    }

    /// Likes or unlikes a work (POST /api/v1/play/interact with `like`); returns the core's like
    /// state and count, which a plugin reads back from the site.
    func setLiked(_ on: Bool, card: MediaCard) async throws -> (liked: Bool, likeCount: Int64) {
        guard !usesMockData else { return (on, 0) }
        let actions = try await client().interact(CoreInteraction(
            source: card.source, id: card.id, authorId: card.authorId, action: .like, on: on
        ))
        return (actions.liked, actions.likeCount)
    }

    /// Reposts or un-reposts a timeline post (POST /api/v1/play/interact with `repost`).
    func setReposted(_ on: Bool, card: MediaCard) async throws -> (reposted: Bool, shareCount: Int64) {
        guard !usesMockData else { return (on, 0) }
        let actions = try await client().interactRaw(
            source: card.source, id: card.id, authorId: card.authorId, action: "repost", on: on
        )
        return (on, actions.shareCount)
    }

    /// Follows or unfollows a creator (POST /api/v1/play/interact with `follow`); returns the core's answer.
    /// The 出品方 followed or not since the app started, for a drama's page to say so on the way back from theirs.
    private(set) var producerFollows: [String: Bool] = [:]

    func setFollowing(_ on: Bool, source: ModeID, id: String, authorId: String) async throws -> Bool {
        guard !usesMockData else { return on }
        let actions = try await client().interact(CoreInteraction(
            source: source, id: id, authorId: authorId, action: .follow, on: on
        ))
        if authorId.hasPrefix(DetailProducer.idPrefix) {
            producerFollows[authorId] = actions.followed
            notifyHongguoTrackChanged()
        }
        return actions.followed
    }

    /// 自动翻译's Chinese for the captions shown, by the original; "" for one the core left alone.
    private var captionTranslations: [String: String] = [:]

    /// `text` in Chinese when 自动翻译 is on for `source` and the core has it; nil otherwise.
    func autoTranslation(of text: String, source: ModeID) async -> String? {
        guard settings.autoTranslates(source), !text.isEmpty else { return nil }
        if captionTranslations[text] == nil, let repository = coreRepository,
           let chinese = try? await repository.translateTexts([text], source: source).first {
            captionTranslations[text] = chinese
        }
        return captionTranslations[text].flatMap { $0.isEmpty ? nil : $0 }
    }

    func isCollected(_ card: MediaCard) -> Bool {
        (card.source.siteCollects ? collections : bookmarks).contains { $0.id == card.id && $0.source == card.source }
    }

    // MARK: - Search history

    /// The core's recent queries, from a `suggest` reply.
    private var douyinAccount: String { authStates[.douyin]?.account ?? "" }

    /// The friends the share sheet opens with while it asks for them again (#1962).
    var knownShareFriends: [DouyinShareFriendItem] {
        shareFriends?.account == douyinAccount ? shareFriends?.list ?? [] : []
    }

    func loadShareFriends() async throws -> [DouyinShareFriendItem] {
        let account = douyinAccount
        let list = try await media().douyinShareFriends()
        shareFriends = (account, list)
        return list
    }

    func updateRecentSearches(_ words: [String]) {
        recentSearches = words
    }

    func addRecentSearch(_ word: String) {
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        recentSearches.removeAll { $0 == trimmed }
        recentSearches.insert(trimmed, at: 0)
        if recentSearches.count > 12 {
            recentSearches = Array(recentSearches.prefix(12))
        }
    }

    /// Removes one recent query, or all of them for an empty `word` (DELETE /api/v1/search/recent).
    func removeRecentSearch(_ word: String) {
        if word.isEmpty {
            recentSearches.removeAll()
        } else {
            recentSearches.removeAll { $0 == word }
        }
        guard let coreClient else { return }
        Task { try? await coreClient.deleteRecent(query: word) }
    }

    // MARK: - Audio Bar State (Ximalaya)

    func startAudio(from card: MediaCard, episodeIndex: Int? = nil) {
        recordHistory(card)
        if let delegate = audioPlaybackDelegate {
            delegate.start(card: card, episodeIndex: episodeIndex)
            return
        }
        activeAudio = repository.audioTrack(for: card)
        NotificationCenter.default.post(name: .myDouyinAudioDidChange, object: self)
    }

    func toggleAudioPlayPause() {
        if let delegate = audioPlaybackDelegate {
            delegate.togglePlayPause()
            return
        }
        guard var track = activeAudio else { return }
        track.isPlaying.toggle()
        activeAudio = track
        NotificationCenter.default.post(name: .myDouyinAudioDidChange, object: self)
    }

    func updateAudioProgress(seconds: Int) {
        if let delegate = audioPlaybackDelegate {
            delegate.seek(seconds: seconds)
            return
        }
        guard var track = activeAudio else { return }
        track.currentSec = min(max(0, seconds), track.durationSec)
        activeAudio = track
        NotificationCenter.default.post(name: .myDouyinAudioDidChange, object: self)
    }

    func selectAudioEpisode(index: Int) {
        if let delegate = audioPlaybackDelegate {
            delegate.selectEpisode(index: index)
            return
        }
        guard let track = activeAudio, index >= 0, index < track.playlist.count else { return }
        activeAudio = AudioTrackState(
            card: track.card,
            trackTitle: track.playlist[index].title,
            albumTitle: track.albumTitle,
            anchor: track.anchor,
            isPlaying: true,
            currentSec: 0,
            durationSec: track.playlist[index].durationSec,
            speed: track.speed,
            transcriptLines: track.transcriptLines,
            playlist: track.playlist,
            currentIndex: index
        )
        NotificationCenter.default.post(name: .myDouyinAudioDidChange, object: self)
    }

    func updateAudioSpeed(_ speed: Float) {
        if let delegate = audioPlaybackDelegate {
            delegate.setSpeed(speed)
            return
        }
        guard var track = activeAudio else { return }
        track.speed = speed
        activeAudio = track
        NotificationCenter.default.post(name: .myDouyinAudioDidChange, object: self)
    }

    func dismissAudio() {
        if let delegate = audioPlaybackDelegate {
            delegate.stop()
            return
        }
        activeAudio = nil
        NotificationCenter.default.post(name: .myDouyinAudioDidChange, object: self)
    }

    // MARK: - Companion

    /// POST /api/v1/companion/activate, then the new status.
    func activateCompanion(id: String) async throws {
        _ = try await client().activateCompanion(peerId: id)
        await refreshCompanion()
        await reloadPlugins()
        await refreshHistory()
    }

    /// POST /api/v1/companion/pair with the desktop's 6-digit code, then the new status.
    func pairCompanion(host: String, port: Int, code: String) async throws -> CorePairResult {
        let result = try await client().pairCompanion(CorePairRequest(host: host, port: port, code: code))
        await refreshCompanion()
        return result
    }

    /// POST /api/v1/companion/sync, then the refreshed status, plugins and history.
    func syncCompanion() async throws -> CoreCompanionSyncResult {
        let result = try await client().companionSync()
        await refreshCompanion()
        await reloadPlugins()
        await refreshHistory()
        notifyHongguoTrackChanged()
        return result
    }

    /// DELETE /api/v1/companion/pair: forgets the active desktop.
    func unpairCompanion() async throws {
        try await client().unpairCompanion()
        await refreshCompanion()
    }

    /// DELETE /api/v1/companion/saved/{id}.
    func removeSavedCompanion(id: String) async throws {
        try await client().removeSavedCompanion(peerId: id)
        await refreshCompanion()
    }

    // MARK: - Comic (Venera sources, chapters & bookshelf)

    private func requireCoreRepository() async throws -> CoreMediaRepository {
        _ = try await client()
        guard let coreRepository else { throw AppStoreError.coreUnavailable(coreStateDescription) }
        return coreRepository
    }

    func comicChapter(mode: ModeID, bookId: String, chapterId: String = "") async throws -> ComicChapterData {
        try await requireCoreRepository().comicChapter(mode: mode, bookId: bookId, chapterId: chapterId)
    }

    func saveComicProgress(mode: ModeID, _ progress: ComicProgressRequest) async throws {
        try await requireCoreRepository().saveComicProgress(mode: mode, progress)
    }

    func comicSources(mode: ModeID) async throws -> ComicSourcesData {
        try await requireCoreRepository().comicSources(mode: mode)
    }

    func addComicRepo(mode: ModeID, url: String) async throws -> ComicRepoSubscriptionData {
        let sub = try await requireCoreRepository().addComicRepo(mode: mode, url: url)
        notifyComicSourcesChanged(mode: mode)
        return sub
    }

    func refreshComicRepo(mode: ModeID, url: String) async throws -> ComicRepoSubscriptionData {
        let sub = try await requireCoreRepository().refreshComicRepo(mode: mode, url: url)
        notifyComicSourcesChanged(mode: mode)
        return sub
    }

    func removeComicRepo(mode: ModeID, url: String) async throws {
        try await requireCoreRepository().removeComicRepo(mode: mode, url: url)
        notifyComicSourcesChanged(mode: mode)
    }

    func installComicSource(
        mode: ModeID,
        url: String = "",
        script: String = "",
        repoUrl: String = "",
        allowLocal: Bool = false
    ) async throws -> ComicSourceMetaData {
        let meta = try await requireCoreRepository().installComicSource(
            mode: mode, url: url, script: script, repoUrl: repoUrl, allowLocal: allowLocal
        )
        notifyComicSourcesChanged(mode: mode)
        return meta
    }

    func updateComicSource(
        mode: ModeID,
        key: String,
        enabled: Bool? = nil,
        allowLocal: Bool? = nil,
        networkMode: String? = nil,
        proxyUrl: String? = nil,
        settings: [String: JSONValue]? = nil,
        callbackKey: String? = nil
    ) async throws -> ComicSourceMetaData {
        let meta = try await requireCoreRepository().updateComicSource(
            mode: mode,
            key: key,
            enabled: enabled,
            allowLocal: allowLocal,
            networkMode: networkMode,
            proxyUrl: proxyUrl,
            settings: settings,
            callbackKey: callbackKey
        )
        notifyComicSourcesChanged(mode: mode)
        return meta
    }

    func removeComicSource(mode: ModeID, key: String) async throws {
        try await requireCoreRepository().removeComicSource(mode: mode, key: key)
        notifyComicSourcesChanged(mode: mode)
    }

    func authComicSource(
        mode: ModeID,
        key: String,
        action: String,
        username: String = "",
        password: String = "",
        cookie: String = "",
        url: String = "",
        userAgent: String = ""
    ) async throws -> CoreComicSourceAuthResponse {
        let result = try await requireCoreRepository().authComicSource(
            mode: mode,
            key: key,
            action: action,
            username: username,
            password: password,
            cookie: cookie,
            url: url,
            userAgent: userAgent
        )
        notifyComicSourcesChanged(mode: mode)
        return result
    }

    func comicPrompts(mode: ModeID, drain: Bool = false, source: String = "") async throws -> ComicPromptsResponse {
        try await requireCoreRepository().comicPrompts(mode: mode, drain: drain, source: source)
    }

    func respondComicPrompt(mode: ModeID, id: String, reply: CoreComicPromptReplyRequest) async throws {
        try await requireCoreRepository().respondComicPrompt(mode: mode, id: id, reply: reply)
    }

    func comicShelf(mode: ModeID) async throws -> [ComicShelfEntryData] {
        try await requireCoreRepository().comicShelf(mode: mode)
    }

    func checkComicShelfUpdates(mode: ModeID) async throws -> [ComicShelfEntryData] {
        let items = try await requireCoreRepository().checkComicShelfUpdates(mode: mode)
        notifyComicSourcesChanged(mode: mode)
        return items
    }

    private func notifyComicSourcesChanged(mode: ModeID) {
        channelsByMode.removeValue(forKey: mode)
        NotificationCenter.default.post(name: .myDouyinComicSourcesDidChange, object: self, userInfo: ["mode": mode])
        NotificationCenter.default.post(name: .myDouyinLibraryDidChange, object: self)
    }

    // MARK: - Plugin settings

    func pluginSettings(mode: ModeID) async throws -> CorePluginSettings {
        try await client().pluginSettings(mode: mode)
    }

    func callPluginSettingAction(
        mode: ModeID,
        actionId: String,
        payload: [String: String] = [:]
    ) async throws -> CorePluginSettingActionResult {
        let result = try await client().pluginSettingAction(mode: mode, actionId: actionId, payload: payload)
        if result.reload {
            await handlePluginSettingsReload(mode: mode)
        }
        return result
    }

    func handlePluginSettingsReload(mode: ModeID?) async {
        await refreshModeStatuses()
        if let mode {
            channelsByMode.removeValue(forKey: mode)
            NotificationCenter.default.post(
                name: .myDouyinPluginSettingsDidChange,
                object: self,
                userInfo: ["mode": mode]
            )
        } else {
            channelsByMode.removeAll()
            NotificationCenter.default.post(name: .myDouyinPluginSettingsDidChange, object: self)
        }
    }

    // MARK: - Demo data

    private func seedMockData() {
        // The demo data has the preinstalled 懂片帝 plugin's sample, as a core would list it.
        ModeRegistry.shared.update(plugins: [CoreModeInfo(
            id: .dongpian, name: "MyDongpian", label: "懂片帝", group: ModeGroup.vodDrama.rawValue, accentColor: "#6366F1",
            ready: true, capabilities: ["home", "catalog", "detail", "search", "danmaku", "ai_search"], isPlugin: true
        )], iconURL: { _ in nil })
        modeStatuses = repository.modeStatuses()
        watchHistory = repository.initialHistory()
        collections = repository.initialCollections()
        tvboxSources = repository.tvboxSources()
        let devices = repository.companions()
        let active = devices.first(where: \.active)
        companionStatus = CompanionStatusSnapshot(
            paired: active != nil, online: active?.online ?? false,
            activePeerId: active?.id ?? "", activePeerName: active?.name ?? "",
            capabilities: active?.capabilities ?? [], devices: devices
        )
        recentSearches = ["乐山跷脚牛肉", "我只是个开乐坊的", "人生切割术", "4K 航拍"]
        NotificationCenter.default.post(name: .myDouyinLibraryDidChange, object: self)
        NotificationCenter.default.post(name: .myDouyinCompanionDidChange, object: self)
        NotificationCenter.default.post(name: .myDouyinSettingsDidChange, object: self)
    }
}

/// `MockMediaRepository` behind the async interface, so a screen has one code path for core and demo data.
struct MockAsyncMediaRepository: AsyncMediaRepository {
    private static let unsupported = AppStoreError.coreUnavailable("演示数据模式下不可用（内核未链接）")

    func modeStatuses() async throws -> [ModeID: ModeStatusInfo] {
        await MainActor.run { MockMediaRepository.shared.modeStatuses() }
    }

    func channels(for mode: ModeID) async throws -> [ChannelTab] {
        await MainActor.run { MockMediaRepository.shared.channels(for: mode) }
    }

    func feed(mode: ModeID, channelId: String, cursor: String, filter: [String: String]) async throws -> PagedFeedResult {
        guard cursor.isEmpty else {
            throw Self.unsupported
        }
        let snapshot = await MainActor.run { MockMediaRepository.shared.feed(mode: mode, channelId: channelId, filterChip: nil) }
        return PagedFeedResult(snapshot: snapshot, filters: [], nextCursor: "", hasMore: false)
    }

    func detail(for card: MediaCard) async throws -> MediaDetailData {
        await MainActor.run { MockMediaRepository.shared.detail(for: card) }
    }

    func playerDetail(for card: MediaCard) async throws -> MediaDetailData {
        try await detail(for: card)
    }

    func comments(for card: MediaCard, cursor: String) async throws -> PagedCommentResult {
        try await comments(for: card, episodeId: nil, cursor: cursor)
    }

    func comments(for card: MediaCard, episodeId: String?, cursor: String) async throws -> PagedCommentResult {
        let items = await MainActor.run {
            if let episodeId, !episodeId.isEmpty, card.source == .hongguo {
                return MockMediaRepository.shared.episodeComments(for: card, episodeId: episodeId)
            }
            return MockMediaRepository.shared.comments(for: card)
        }
        let total = (episodeId?.isEmpty == false && card.source == .hongguo) ? 326 : (card.source == .hongguo ? 1080 : items.count)
        return PagedCommentResult(items: items, nextCursor: "", hasMore: false, canPost: card.source != .hongguo, canLike: true, totalCount: total)
    }

    func commentReplies(for card: MediaCard, parentId: String, cursor: String) async throws -> PagedCommentResult {
        try await commentReplies(for: card, episodeId: nil, parentId: parentId, cursor: cursor)
    }

    func commentReplies(for card: MediaCard, episodeId: String?, parentId: String, cursor: String) async throws -> PagedCommentResult {
        let replies: [CommentItem] = [
            CommentItem(
                id: "\(parentId)-extra-1",
                author: "远山青黛",
                location: "北京",
                text: "确实，这个思路很落地，比泛泛而谈强太多了。",
                timeText: "昨天 16:20",
                likeCount: 38,
                liked: false,
                isPinned: false,
                replies: [],
                avatarMood: .forestJade,
                replyTo: ""
            ),
        ]
        return PagedCommentResult(items: replies, nextCursor: "", hasMore: false)
    }

    func postComment(on card: MediaCard, episodeId: String?, text: String, replyId: String?, replyToReplyId: String?) async throws -> CommentItem {
        throw Self.unsupported
    }

    func likeComment(on card: MediaCard, episodeId: String?, commentId: String, like: Bool, reply: Bool) async throws {}

    func emotePanel(for card: MediaCard) async throws -> [EmotePackageItem] { [] }

    func chapter(mode: ModeID, bookId: String, itemId: String) async throws -> ReadChapterData {
        throw Self.unsupported
    }

    func search(query: String, mode: ModeID?, cursor: String) async throws -> [SearchSectionData] {
        await MainActor.run { MockMediaRepository.shared.search(query: query, mode: mode) }
    }

    func hotKeywords(for mode: ModeID) async throws -> [String] {
        await MainActor.run { MockMediaRepository.shared.hotKeywords(for: mode) }
    }

    func history(limit: Int) async throws -> [MediaCard] {
        await MainActor.run { Array(AppStore.shared.watchHistory.prefix(limit)) }
    }

    func play(_ card: MediaCard, routeId: String, episodeIndex: Int, episodeId: String, quality: String, wantQuality: String, audioQuality: String, audioTrack: String, keepLive: Bool, livePreview: Bool) async throws -> PlaySessionData {
        throw Self.unsupported
    }

    func tvboxSources() async throws -> [TvboxSourceItem] {
        await MainActor.run { MockMediaRepository.shared.tvboxSources() }
    }

    func liveGroups() async throws -> [LiveGroupItem] {
        throw Self.unsupported
    }

    func diskList(sourceId: String, path: String) async throws -> [DiskEntryItem] {
        throw Self.unsupported
    }

    func companionStatus() async throws -> CompanionStatusSnapshot {
        throw Self.unsupported
    }

    func settings(local: AppSettings) async throws -> AppSettings {
        local
    }

    func saveSettings(_ settings: AppSettings) async throws -> AppSettings {
        settings
    }
}

import AVFoundation
import MediaPlayer
import UIKit

/// Ximalaya audio on a background `AVPlayer`: resolves each episode through the core, keeps the
/// lock screen (Now Playing + remote commands) and `AppStore.activeAudio` in step, reports
/// progress, handles Shadowrocket loopback bypass / audio hardware interruptions / foreground
/// recovery, and advances to the next episode unless the sleep timer has run out.
@MainActor
final class AudioPlaybackManager: AudioPlaybackControlling, NowPlayingSource {
    static let shared = AudioPlaybackManager(store: .shared)
    static let progressInterval: TimeInterval = 10

    private let store: AppStore
    private let player = AVPlayer()
    private var card: MediaCard?
    private var playlist: [EpisodeItem] = []
    private var albumTitle = ""
    private var anchor = ""
    private var currentIndex = 0
    private var session: PlaySessionData?
    /// A finished download playing from disk: `play(index:)` reattaches it instead of asking the core.
    private var offlineSession: PlaySessionData?
    private var isPlaying = false
    private var speed: Float = 1
    private var generation = 0
    private var loadTask: Task<Void, Never>?
    private var lastReport = Date.distantPast
    private var sleepDeadline: Date?
    private var sleepMinutes: Int?
    private var artwork: MPMediaItemArtwork?
    private var artworkURL: URL?
    private var remoteCommandsInstalled = false
    private var statusObservation: NSKeyValueObservation?
    private var resourceLoader: LoopbackAssetResourceLoader?
    private var attachedEndpoint: CoreEndpoint?
    private var retryCount = 0
    private var forceBypassNextAttempt = false
    private var resumeAfterInterruption = false
    private var pendingResumeSec: Int?
    private nonisolated(unsafe) var timeObserver: Any?
    private nonisolated(unsafe) var settingsToken: NSObjectProtocol?
    private nonisolated(unsafe) var endToken: NSObjectProtocol?
    private nonisolated(unsafe) var failToken: NSObjectProtocol?
    private nonisolated(unsafe) var exclusivityToken: NSObjectProtocol?
    private nonisolated(unsafe) var lifecycleTokens: [NSObjectProtocol] = []

    /// Whether this manager plays the store's current audio (and not the mock fallback).
    var isActive: Bool { card != nil }

    init(store: AppStore) {
        self.store = store
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 1), queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        settingsToken = NotificationCenter.default.addObserver(
            forName: .myDouyinSettingsDidChange, object: store, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncSleepTimer() }
        }
        exclusivityToken = NotificationCenter.default.addObserver(
            forName: .myDouyinPlaybackWillStart, object: nil, queue: .main
        ) { [weak self] note in
            let poster = note.object.map { ObjectIdentifier($0 as AnyObject) }
            MainActor.assumeIsolated {
                guard let self, self.isPlaying, poster != ObjectIdentifier(self) else { return }
                self.pause()
            }
        }
        installLifecycleObservers()
    }

    deinit {
        [settingsToken, endToken, failToken, exclusivityToken].compactMap { $0 }.forEach(NotificationCenter.default.removeObserver)
        lifecycleTokens.forEach(NotificationCenter.default.removeObserver)
    }

    /// Makes this manager the store's audio engine, once.
    func install() {
        guard store.audioPlaybackDelegate == nil else { return }
        store.audioPlaybackDelegate = self
        installRemoteCommands()
    }

    private func installLifecycleObservers() {
        let center = NotificationCenter.default
        lifecycleTokens = [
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
            center.addObserver(forName: .myDouyinWillEnterForeground, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.handleForegroundOrCoreRecovery() }
            },
            center.addObserver(forName: .myDouyinCoreDidRecover, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.handleForegroundOrCoreRecovery() }
            },
        ]
    }

    // MARK: - AudioPlaybackControlling

    func start(card: MediaCard, episodeIndex: Int?) {
        installRemoteCommands()
        if store.usesMockData {
            stopPlayer()
            self.card = nil
            store.updateActiveAudio(store.repository.audioTrack(for: card))
            return
        }
        let sameAlbum = offlineSession == nil && self.card?.id == card.id && self.card?.source == card.source && !playlist.isEmpty
        if offlineSession != nil {
            closeSession()
            offlineSession = nil
        }
        self.card = card
        retryCount = 0
        forceBypassNextAttempt = false
        pendingResumeSec = nil
        speed = speed > 0 ? speed : PlaybackMath.clampedRate(store.settings.defaultSpeed)
        if !sameAlbum {
            playlist = []
            albumTitle = card.title
            anchor = card.author
            loadArtwork(card.coverURL)
        }
        if sameAlbum && episodeIndex == nil {
            // Already this album: keep the episode on air.
            if !isPlaying { togglePlayPause() }
            return
        }
        currentIndex = max(0, episodeIndex ?? 0)
        isPlaying = true
        publish()
        if sameAlbum {
            play(index: currentIndex)
            return
        }
        generation += 1
        let token = generation
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            guard let self else { return }
            if self.store.coreRepository == nil {
                _ = try? await self.store.media()
            }
            guard token == self.generation, !Task.isCancelled else { return }
            guard let repository = self.store.coreRepository else {
                if self.store.usesMockData {
                    self.stopPlayer()
                    self.card = nil
                    self.store.updateActiveAudio(self.store.repository.audioTrack(for: card))
                }
                return
            }
            let detail = try? await repository.detail(for: card)
            guard token == self.generation else { return }
            if let detail {
                self.playlist = detail.routes.first?.episodes ?? []
                if episodeIndex == nil { self.currentIndex = max(0, detail.resumeEpisodeIndex) }
                if !detail.seriesTitle.isEmpty { self.albumTitle = detail.seriesTitle }
                if !detail.studioName.isEmpty { self.anchor = detail.studioName }
            }
            self.play(index: self.currentIndex)
        }
    }

    func startOffline(card: MediaCard, session: PlaySessionData) {
        installRemoteCommands()
        reportProgress(flush: true)
        closeSession()
        loadTask?.cancel()
        generation += 1
        self.card = card
        offlineSession = session
        playlist = []
        albumTitle = card.title
        anchor = card.author
        currentIndex = 0
        retryCount = 0
        forceBypassNextAttempt = false
        pendingResumeSec = nil
        speed = speed > 0 ? speed : PlaybackMath.clampedRate(store.settings.defaultSpeed)
        loadArtwork(card.coverURL)
        isPlaying = true
        play(index: 0)
    }

    func togglePlayPause() {
        isPlaying ? pause() : resume()
    }

    func seek(seconds: Int) {
        let target = max(0, seconds)
        player.seek(to: CMTime(seconds: Double(target), preferredTimescale: 600))
        publish(currentSec: target)
        publishNowPlaying()
    }

    func selectEpisode(index: Int) {
        guard card != nil else { return }
        if !playlist.isEmpty, !playlist.indices.contains(index) { return }
        retryCount = 0
        forceBypassNextAttempt = false
        pendingResumeSec = nil
        isPlaying = true
        play(index: index)
    }

    func setSpeed(_ speed: Float) {
        self.speed = PlaybackMath.clampedRate(speed)
        if isPlaying { player.rate = self.speed }
        publish()
        publishNowPlaying()
    }

    func stop() {
        reportProgress(flush: true)
        closeSession()
        stopPlayer()
        loadTask?.cancel()
        generation += 1
        card = nil
        offlineSession = nil
        playlist = []
        isPlaying = false
        retryCount = 0
        forceBypassNextAttempt = false
        resumeAfterInterruption = false
        pendingResumeSec = nil
        attachedEndpoint = nil
        NowPlayingOwner.release(self)
        store.updateActiveAudio(nil)
    }

    // MARK: - Playback

    private func play(index: Int, startAt: Int? = nil, preserveRetryState: Bool = false) {
        guard let card else { return }
        if let offlineSession {
            stopPlayer()
            pendingResumeSec = startAt
            attach(offlineSession)
            return
        }
        guard let repository = store.coreRepository else { return }
        if !preserveRetryState {
            retryCount = 0
            forceBypassNextAttempt = false
        }
        pendingResumeSec = startAt
        reportProgress(flush: true)
        closeSession()
        stopPlayer()
        currentIndex = index
        generation += 1
        let token = generation
        let episode = playlist.indices.contains(index) ? playlist[index] : nil
        publish(currentSec: startAt ?? 0)
        let client = store.coreClient
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            do {
                let session = try await repository.play(
                    card, routeId: "", episodeIndex: episode?.index ?? index, episodeId: episode?.id ?? "",
                    quality: "", audioQuality: "", audioTrack: "", keepLive: false, livePreview: false
                )
                guard let self, token == self.generation else {
                    if let client, !session.sessionId.isEmpty { try? await client.closePlay(sessionId: session.sessionId) }
                    return
                }
                self.attach(session)
            } catch {
                guard let self, token == self.generation, !(error is CancellationError) else { return }
                self.isPlaying = false
                self.publish()
                Self.showError(PlaybackEngine.message(for: error))
            }
        }
    }

    private func attach(_ session: PlaySessionData) {
        self.session = session
        attachedEndpoint = store.coreState.endpoint
        if playlist.isEmpty, !session.episodes.isEmpty { playlist = session.episodes }
        if !session.episodes.isEmpty { currentIndex = session.currentEpisodeIndex }
        guard let url = session.streamURL else {
            isPlaying = false
            publish()
            return
        }
        PlaybackEngine.activateAudioSession(mode: .spokenAudio)
        let shouldBypass = store.loopbackProxyIntercepted || forceBypassNextAttempt
        let (asset, loader) = LoopbackAssetResourceLoader.makeAsset(
            for: url,
            headers: session.headers,
            forceProxyBypass: shouldBypass
        )
        resourceLoader?.invalidate()
        resourceLoader = loader
        let item = AVPlayerItem(asset: asset)
        let resume = pendingResumeSec ?? session.resumePositionSec
        pendingResumeSec = nil
        let sessionId = session.sessionId
        statusObservation = item.observe(\.status) { [weak self] observedItem, _ in
            let status = observedItem.status
            Task { @MainActor [weak self] in
                guard let self, self.session?.sessionId == sessionId else { return }
                switch status {
                case .readyToPlay:
                    self.retryCount = 0
                    if resume > 0 {
                        self.player.seek(to: CMTime(seconds: Double(resume), preferredTimescale: 600))
                    }
                case .failed:
                    self.handleItemFailure(item: self.player.currentItem)
                default:
                    break
                }
            }
        }
        endToken = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.trackEnded() }
        }
        failToken = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleItemFailure(item: self?.player.currentItem) }
        }
        player.replaceCurrentItem(with: item)
        player.volume = PlaybackMath.playerVolume(gain: session.volumeGain, loudnessNorm: store.settings.loudnessNorm, isLive: false)
        lastReport = Date()
        NowPlayingOwner.claim(self)
        if isPlaying {
            NotificationCenter.default.post(name: .myDouyinPlaybackWillStart, object: self)
            player.playImmediately(atRate: speed)
        }
        publish(currentSec: resume)
        publishNowPlaying()
    }

    // MARK: - Recovery & Hardware Handling

    private func handleItemFailure(item: AVPlayerItem?) {
        guard offlineSession == nil, card != nil, retryCount < 2 else {
            isPlaying = false
            publish()
            publishNowPlaying()
            Self.showError(item?.error?.localizedDescription ?? "音频播放中断")
            return
        }
        let isLoopback = session?.streamURL.map(LoopbackAssetResourceLoader.isLoopbackURL) ?? false
        retryCount += 1
        if isLoopback && resourceLoader == nil {
            forceBypassNextAttempt = true
        }
        let resumePos = currentSeconds > 1 ? Int(currentSeconds) : nil
        let index = currentIndex
        let token = generation
        Task { [weak self] in
            guard let self else { return }
            _ = await self.store.recoverCoreIfNeeded(force: false)
            guard token == self.generation, self.card != nil else { return }
            self.play(index: index, startAt: resumePos, preserveRetryState: true)
        }
    }

    private func handleForegroundOrCoreRecovery() {
        guard card != nil, offlineSession == nil else { return }
        let token = generation
        Task { [weak self] in
            guard let self else { return }
            _ = await self.store.recoverCoreIfNeeded(force: false)
            guard token == self.generation, self.card != nil, self.offlineSession == nil else { return }
            let endpointChanged = self.attachedEndpoint != nil && self.store.coreState.endpoint != self.attachedEndpoint
            let itemFailed = self.player.currentItem?.status == .failed
            guard endpointChanged || itemFailed else { return }
            let resumePos = self.currentSeconds > 1 ? Int(self.currentSeconds) : nil
            self.play(index: self.currentIndex, startAt: resumePos, preserveRetryState: true)
        }
    }

    private func handleAudioInterruption(typeRaw: UInt?, optionsRaw: UInt?) {
        guard let typeRaw, let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else { return }
        switch type {
        case .began:
            if isPlaying {
                resumeAfterInterruption = true
                pause()
            }
        case .ended:
            let shouldResume = resumeAfterInterruption
            resumeAfterInterruption = false
            guard shouldResume,
                  let optionsRaw,
                  AVAudioSession.InterruptionOptions(rawValue: optionsRaw).contains(.shouldResume),
                  card != nil else {
                return
            }
            PlaybackEngine.activateAudioSession(mode: .spokenAudio)
            resume()
        @unknown default:
            break
        }
    }

    private func handleAudioRouteChange(reasonRaw: UInt?) {
        guard let reasonRaw,
              let reason = AVAudioSession.RouteChangeReason(rawValue: reasonRaw),
              reason == .oldDeviceUnavailable,
              isPlaying else {
            return
        }
        pause()
    }

    private func handleMediaServicesReset() {
        guard card != nil else { return }
        let resumePos = currentSeconds > 1 ? Int(currentSeconds) : nil
        play(index: currentIndex, startAt: resumePos, preserveRetryState: false)
    }

    private func resume() {
        guard card != nil else { return }
        isPlaying = true
        if player.currentItem == nil || player.currentItem?.status == .failed {
            let resumePos = currentSeconds > 1 ? Int(currentSeconds) : nil
            play(index: currentIndex, startAt: resumePos)
            return
        }
        NotificationCenter.default.post(name: .myDouyinPlaybackWillStart, object: self)
        NowPlayingOwner.claim(self)
        player.playImmediately(atRate: speed)
        publish()
        publishNowPlaying()
    }

    private func pause() {
        isPlaying = false
        player.pause()
        reportProgress(flush: true)
        publish()
        publishNowPlaying()
    }

    private func trackEnded() {
        reportProgress(finished: true, flush: true)
        let next = currentIndex + 1
        if sleepDeadline.map({ Date() >= $0 }) ?? false {
            sleepFired()
        } else if store.settings.autoplayNext, playlist.indices.contains(next) {
            play(index: next)
        } else {
            isPlaying = false
            publish()
            publishNowPlaying()
        }
    }

    private func tick() {
        guard card != nil, session != nil else { return }
        if let sleepDeadline, Date() >= sleepDeadline, isPlaying {
            sleepFired()
            return
        }
        publish()
        if isPlaying, Date().timeIntervalSince(lastReport) >= Self.progressInterval { reportProgress() }
    }

    private func stopPlayer() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        resourceLoader?.invalidate()
        resourceLoader = nil
        statusObservation = nil
        if let endToken { NotificationCenter.default.removeObserver(endToken) }
        endToken = nil
        if let failToken { NotificationCenter.default.removeObserver(failToken) }
        failToken = nil
    }

    private func closeSession() {
        guard let id = session?.sessionId, !id.isEmpty, let client = store.coreClient else {
            session = nil
            return
        }
        session = nil
        Task { try? await client.closePlay(sessionId: id) }
    }

    private func reportProgress(finished: Bool = false, flush: Bool = false) {
        guard let session, let card, offlineSession == nil,
              let client = store.coreClient, let repository = store.coreRepository else { return }
        lastReport = Date()
        let duration = durationSec
        let position = finished ? duration : PlaybackMath.clampedSeconds(currentSeconds, durationSec: Double(duration))
        let report = PlaybackEngine.progressReport(
            session: session, origin: repository.wireCard(card), requestedEpisode: currentIndex,
            positionSec: position, durationSec: duration, finished: finished, flush: flush
        )
        Task { try? await client.reportProgress(report) }
    }

    // MARK: - Sleep timer

    /// Follows `settings.sleepTimerMinutes`: a new value starts the countdown from now.
    private func syncSleepTimer() {
        let minutes = store.settings.sleepTimerMinutes
        guard minutes != sleepMinutes else { return }
        sleepMinutes = minutes
        sleepDeadline = minutes.map { Date().addingTimeInterval(TimeInterval($0 * 60)) }
    }

    private func sleepFired() {
        sleepDeadline = nil
        sleepMinutes = nil
        store.settings.sleepTimerMinutes = nil
        pause()
    }

    // MARK: - State

    private var currentSeconds: Double {
        let seconds = player.currentTime().seconds
        return seconds.isFinite ? max(0, seconds) : 0
    }

    private var durationSec: Int {
        let itemDuration = player.currentItem?.duration.seconds ?? .nan
        if itemDuration.isFinite, itemDuration > 0 { return Int(itemDuration) }
        if let session, session.durationSec > 0 { return session.durationSec }
        return playlist.indices.contains(currentIndex) ? playlist[currentIndex].durationSec : 0
    }

    private func publish(currentSec: Int? = nil) {
        guard let card else { return }
        let episode = playlist.indices.contains(currentIndex) ? playlist[currentIndex] : nil
        let title = episode?.title ?? session?.card.title ?? card.title
        let list = playlist.enumerated().map { offset, item in
            EpisodeItem(index: item.index, id: item.id, title: item.title, durationSec: item.durationSec, isCurrent: offset == currentIndex, badge: item.badge)
        }
        store.updateActiveAudio(AudioTrackState(
            card: card,
            trackTitle: title,
            albumTitle: albumTitle,
            anchor: anchor,
            isPlaying: isPlaying,
            currentSec: currentSec ?? Int(currentSeconds),
            durationSec: durationSec,
            speed: speed,
            transcriptLines: [],
            playlist: list,
            currentIndex: currentIndex
        ))
    }

    // MARK: - Lock screen

    func publishNowPlaying() {
        guard NowPlayingOwner.owns(self), let track = store.activeAudio else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.trackTitle,
            MPMediaItemPropertyAlbumTitle: track.albumTitle,
            MPMediaItemPropertyArtist: track.anchor,
            MPMediaItemPropertyPlaybackDuration: track.durationSec,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentSeconds,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(speed) : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func loadArtwork(_ url: URL?) {
        artworkURL = url
        artwork = nil
        guard let url else { return }
        Task { [weak self] in
            guard let image = try? await ImagePipeline.shared.image(for: url), let self, self.artworkURL == url else { return }
            self.artwork = Self.nowPlayingArtwork(image)
            self.publishNowPlaying()
        }
    }

    /// MediaPlayer calls the image handler on its own queue: built here, outside the main actor,
    /// the handler carries no main-actor isolation for Swift to trap on.
    nonisolated private static func nowPlayingArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    private func installRemoteCommands() {
        guard !remoteCommandsInstalled else { return }
        remoteCommandsInstalled = true
        let center = MPRemoteCommandCenter.shared()
        center.skipBackwardCommand.preferredIntervals = [15]
        center.skipForwardCommand.preferredIntervals = [30]
        func on(_ command: MPRemoteCommand, _ action: @escaping @MainActor (AudioPlaybackManager, MPRemoteCommandEvent) -> Bool) {
            command.isEnabled = true
            command.addTarget { [weak self] event in
                MainActor.assumeIsolated {
                    guard let self, self.card != nil, NowPlayingOwner.owns(self) else { return .noActionableNowPlayingItem }
                    return action(self, event) ? .success : .commandFailed
                }
            }
        }
        on(center.playCommand) { manager, _ in manager.resume(); return true }
        on(center.pauseCommand) { manager, _ in manager.pause(); return true }
        on(center.togglePlayPauseCommand) { manager, _ in manager.togglePlayPause(); return true }
        on(center.nextTrackCommand) { manager, _ in
            guard manager.playlist.indices.contains(manager.currentIndex + 1) else { return false }
            manager.selectEpisode(index: manager.currentIndex + 1)
            return true
        }
        on(center.previousTrackCommand) { manager, _ in
            guard manager.currentIndex > 0 else { return false }
            manager.selectEpisode(index: manager.currentIndex - 1)
            return true
        }
        on(center.skipBackwardCommand) { manager, _ in
            manager.seek(seconds: Int(manager.currentSeconds) - 15)
            return true
        }
        on(center.skipForwardCommand) { manager, _ in
            manager.seek(seconds: min(manager.durationSec, Int(manager.currentSeconds) + 30))
            return true
        }
        on(center.changePlaybackPositionCommand) { manager, event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return false }
            manager.seek(seconds: Int(event.positionTime))
            return true
        }
    }
}

private extension AudioPlaybackManager {
    /// Shows a playback failure over whatever screen is on top.
    static func showError(_ message: String) {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        var top = scene?.windows.first(where: \.isKeyWindow)?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        ToastPresenter.show("音频播放失败：\(message)", in: top)
    }
}

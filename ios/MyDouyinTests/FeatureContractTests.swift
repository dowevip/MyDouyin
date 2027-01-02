import XCTest
@testable import MyDouyin

/// Comment posting, offline downloads and companion QR pairing: the wire shapes shared with the
/// Go core, where offline playback reads its file from, and every QR form a desktop may show.
final class FeatureContractTests: XCTestCase {

    // MARK: - App icon

    /// 设置 → 应用图标 (#1650) can only switch to icons the build put in the app.
    func testEveryModeIconIsInTheApp() throws {
        let icons = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any])
        let alternates = try XCTUnwrap(icons["CFBundleAlternateIcons"] as? [String: Any])
        XCTAssertEqual(Set(alternates.keys), Set(ModeID.builtins.compactMap(AppIconViewController.alternateName)))
        for mode in ModeID.builtins {
            XCTAssertNotNil(UIImage(named: mode.iconAssetName), mode.rawValue)
        }
    }

    // MARK: - Companion pairing QR

    func testPairQRParsesEveryForm() {
        let full = CompanionPairQRPayload(host: "192.168.1.10", port: 43220, code: "123456", name: "书房电脑")
        XCTAssertEqual(CompanionPairQRParser.parse("mydouyin://pair?host=192.168.1.10&port=43220&code=123456&name=%E4%B9%A6%E6%88%BF%E7%94%B5%E8%84%91"), full)
        XCTAssertEqual(CompanionPairQRParser.parse(#"{"host":"192.168.1.10","port":43220,"code":"123456","name":"书房电脑"}"#), full)
        XCTAssertEqual(CompanionPairQRParser.parse(#" {"host":"192.168.1.10","port":"43220","code":123456,"name":"书房电脑"} "#), full)

        let plain = CompanionPairQRPayload(host: "192.168.1.10", port: 43221, code: "654321")
        XCTAssertEqual(CompanionPairQRParser.parse("http://192.168.1.10:43221/pair?code=654321"), plain)
        XCTAssertEqual(CompanionPairQRParser.parse("https://example.com/pair?host=192.168.1.10&port=43221&code=654321"), plain)
        XCTAssertEqual(CompanionPairQRParser.parse("192.168.1.10:43221/654321"), plain)
        XCTAssertEqual(CompanionPairQRParser.parse("192.168.1.10:43221?code=654321"), plain)
        XCTAssertEqual(CompanionPairQRParser.parse("192.168.1.10:43221#654321"), plain)

        XCTAssertEqual(CompanionPairQRParser.parse("[fd7a:115c::1]:43221/654321"), CompanionPairQRPayload(host: "fd7a:115c::1", port: 43221, code: "654321"))
        XCTAssertEqual(CompanionPairQRParser.parse("nas.local/654321"), CompanionPairQRPayload(host: "nas.local", port: 43220, code: "654321"), "the port defaults to 43220")
        XCTAssertEqual(CompanionPairQRParser.parse("mydouyin://pair?host=nas.local&code=654321")?.port, 43220)
    }

    func testPairQRBareCodeLeavesThePeerOpen() throws {
        let payload = try XCTUnwrap(CompanionPairQRParser.parse("\n012345 "))
        XCTAssertTrue(payload.isCodeOnly)
        XCTAssertEqual(payload.code, "012345")
        XCTAssertEqual(payload.port, 43220)
        XCTAssertFalse(try XCTUnwrap(CompanionPairQRParser.parse("10.0.0.2:43220/012345")).isCodeOnly)
    }

    func testPairQRRejectsWhatIsNotAPairingCode() {
        for raw in [
            "", "12345", "1234567", "12345a", "１２３４５６",
            "https://www.douyin.com/video/7300000000000000000",
            "mydouyin://pair?host=10.0.0.2&code=12345",
            "mydouyin://pair?code=123456",
            "ftp://10.0.0.2/123456",
            "10.0.0.2:99999/123456",
            "10.0.0.2:43220",
            #"{"host":"10.0.0.2","port":43220}"#,
            #"{"code":"123456"}"#,
            "bad host!:43220/123456",
        ] {
            XCTAssertNil(CompanionPairQRParser.parse(raw), raw)
        }
    }

    // MARK: - Opening a card

    func testTappedCardsPlayAtOnce() {
        XCTAssertEqual(card(.bili).destination, .player(.longPlayer))
        XCTAssertEqual(card(.bili, id: "ugc_season:42", totalEpisodes: 30).destination, .player(.longPlayer), "a collection plays its first video")
        XCTAssertEqual(card(.renren, totalEpisodes: 24).destination, .player(.longPlayer))
        XCTAssertEqual(card(.tvbox).destination, .player(.longPlayer))
        XCTAssertEqual(card(.hongguo, totalEpisodes: 80).destination, .player(.dramaBinge))
        XCTAssertEqual(card(.douyin).destination, .player(.shortFeed))
        XCTAssertEqual(card(.fanqie).destination, .player(.reader))
        XCTAssertEqual(card(.ximalaya).destination, .player(.audio))
    }

    func testCardsWithNothingToPlayGoElsewhere() {
        let user = card(.douyin, id: "user:MS4w")
        XCTAssertEqual(user.destination, .creator)
        XCTAssertEqual(user.creatorId, "MS4w")
        XCTAssertEqual(card(.bili, extra: ["kind": .string("user")]).destination, .creator)
        XCTAssertEqual(card(.bili, id: "dyn:9").destination, .post)
        let note = card(.dongpian, extra: ["contentKind": .string("gallery"), "authorToken": .string("tk")])
        XCTAssertEqual(note.destination, .post, "a plugin's photo note opens its post, not a player")
        XCTAssertEqual(note.authorToken, "tk")
        XCTAssertEqual(card(.dongpian, extra: ["contentKind": .string("video")]).destination, .player(.longPlayer))
        XCTAssertEqual(card(.hongguo, extra: ["reservationOnly": .bool(true)]).destination, .upcoming)
        XCTAssertEqual(card(.dongpian, extra: ["folder": .bool(true)]).destination, .folder)
    }

    func testStartEpisodeLeavesASeriesToItsResumePoint() {
        XCTAssertEqual(card(.bili).startEpisodeIndex, 0, "a single video starts at once")
        XCTAssertNil(card(.renren, totalEpisodes: 24).startEpisodeIndex, "the detail names the episode left off at")
        XCTAssertEqual(card(.renren, episode: 5, totalEpisodes: 24).startEpisodeIndex, 4, "a history card knows its episode")
    }

    func testSeasonCardPlaysThatSeason() {
        let show = card(.renren, id: "s1", totalEpisodes: 10)
        let detail = MediaDetailData(
            card: show, seriesTitle: "", seriesMeta: "", studioName: "", description: "", year: "", area: "",
            tags: [], actors: [], castMembers: [], seasons: [], activeSeasonIndex: 0, originalNovelCard: nil,
            routes: [], resumeRouteId: "", resumeEpisodeIndex: 0, resumePositionSec: 0,
            collected: false, followed: false, related: [], comments: []
        )
        let second = SeasonItem(
            seasonNumber: 2, label: "第 2 季", title: "", episodeCount: 12, score: "", ratingCountText: "",
            heatValueText: "", heatLabel: "", collectCountText: "", description: "", mood: .inkPorcelain,
            monogram: "", episodes: [], seriesId: "s2"
        )
        XCTAssertEqual(detail.card(for: second).id, "s2")
        XCTAssertEqual(detail.card(for: second).totalEpisodes, 12)
        var first = second
        first.seriesId = "s1"
        XCTAssertEqual(detail.card(for: first), show, "the detail's own season is its own card")
    }

    // MARK: - Opening a drama (#1148)

    /// The core's answer for drama `id`: six episodes, left off at the fifth.
    private func dramaDetailJSON(_ id: String) -> Data {
        let episodes = (0..<6).map { #"{"index":\#($0),"id":"\#(id)-e\#($0)","title":"第\#($0 + 1)集"}"# }.joined(separator: ",")
        return Data(#"{"card":{"source":"hongguo","id":"\#(id)","title":"剧"},"routes":[{"id":"route-0","name":"选集","episodes":[\#(episodes)]}],"resumeRouteId":"route-0","resumeEpisodeIndex":4,"resumePositionSec":30}"#.utf8)
    }

    @MainActor
    private func dramaPlayer() throws -> (store: AppStore, router: AppRouter, presenter: UIViewController, window: UIWindow) {
        MockURLProtocol.reset()
        let suite = "FeatureContractTests.drama"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let client = try makeClient()
        let store = AppStore(repository: MockMediaRepository.shared, defaults: defaults)
        store.attachCore(state: .stopped, client: client, repository: CoreMediaRepository(client: client))
        let presenter = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 820, height: 1180))
        window.rootViewController = presenter
        window.makeKeyAndVisible()
        return (store, AppRouter(store: store), presenter, window)
    }

    /// The bodies of POST /api/v1/play so far, as (id, episodeIndex, episodeId): the episode shown
    /// and, in no set order, the neighbours warmed beside it.
    private func playRequests() throws -> [(String, Int, String)] {
        try MockURLProtocol.captured(path: "/api/v1/play").map {
            let body = try CoreJSON.decoder().decode(CorePlayRequest.self, from: $0.body)
            return (body.id, body.episodeIndex, body.episodeId)
        }
    }

    @MainActor
    private func waitUntil(_ timeout: TimeInterval = 3, _ condition: () throws -> Bool) async rethrows {
        let deadline = Date().addingTimeInterval(timeout)
        while try !condition(), Date() < deadline {
            try? await Task.sleepCompat(milliseconds: 20)
        }
    }

    /// A tapped 红果 card shows its player before the core answers; the player asks for the episodes
    /// alone and then plays the one the series was left off at.
    @MainActor
    func testDramaCardOpensItsPlayerAtOnceAndPlaysWhereLeftOff() async throws {
        let (_, router, presenter, window) = try dramaPlayer()
        defer { window.isHidden = true; MockURLProtocol.reset() }
        MockURLProtocol.route("/api/v1/modes/hongguo/detail", 200, dramaDetailJSON("71001"))
        MockURLProtocol.delay("/api/v1/modes/hongguo/detail", 0.5)

        router.openCard(card(.hongguo, id: "71001", totalEpisodes: 6), playlist: [], from: presenter)
        XCTAssertTrue(presenter.presentedViewController is ShortFeedViewController, "the player is on screen before the core answers")
        XCTAssertTrue(try playRequests().isEmpty, "nothing plays a stand-in episode")

        try await waitUntil { try !playRequests().isEmpty }
        let details = MockURLProtocol.captured(path: "/api/v1/modes/hongguo/detail")
        XCTAssertEqual(details.count, 1, "the episodes are asked for once")
        XCTAssertEqual(details.first.flatMap { URLComponents(url: $0.request.url!, resolvingAgainstBaseURL: false) }?
            .queryItems?.first { $0.name == "episodesOnly" }?.value, "1")
        try await waitUntil { try playRequests().contains { $0.2 == "71001-e4" } }
        let played = try playRequests()
        XCTAssertTrue(played.contains { $0 == ("71001", 4, "71001-e4") }, "plays the episode the series was left off at: \(played)")
        XCTAssertFalse(played.contains { $0.1 == 0 }, "not the first episode: \(played)")
    }

    /// Another drama opened in the player before the first one's episodes came is the one that plays.
    @MainActor
    func testDramaSwitchedToBeforeItsEpisodesComeIsTheOneThatPlays() async throws {
        let (_, router, presenter, window) = try dramaPlayer()
        defer { window.isHidden = true; MockURLProtocol.reset() }
        MockURLProtocol.route("/api/v1/modes/hongguo/detail", 200, dramaDetailJSON("shared"))
        MockURLProtocol.delay("/api/v1/modes/hongguo/detail", 0.4)

        router.openCard(card(.hongguo, id: "first", totalEpisodes: 6), playlist: [], from: presenter)
        let player = try XCTUnwrap(presenter.presentedViewController as? ShortFeedViewController)
        let second = card(.hongguo, id: "second", totalEpisodes: 6)
        player.reload(items: [second], kind: .dramaBinge(card: second, detail: nil, startEpisode: 1))

        try await waitUntil { try !playRequests().isEmpty }
        try await Task.sleepCompat(milliseconds: 600)
        let played = try playRequests()
        XCTAssertFalse(played.contains { $0.0 == "first" }, "the first drama's late answer plays nothing: \(played)")
        XCTAssertTrue(played.contains { $0.0 == "second" && $0.1 == 1 }, "the episode asked for: \(played)")
        XCTAssertFalse(played.contains { $0.1 == 4 }, "not the resume point: \(played)")
    }

    /// A detail page that has the episodes hands them over: the player plays without asking again.
    @MainActor
    func testDramaPlayedFromItsDetailPageDoesNotAskForTheEpisodesAgain() async throws {
        let (store, router, presenter, window) = try dramaPlayer()
        defer { window.isHidden = true; MockURLProtocol.reset() }
        let drama = card(.hongguo, id: "71001", totalEpisodes: 6)
        let detail = try XCTUnwrap(store.coreRepository).detail(
            try CoreJSON.decoder().decode(CoreDetail.self, from: dramaDetailJSON("71001"))
        )

        router.play(drama, episodeIndex: 2, playlist: [], detail: detail, from: presenter)
        try await waitUntil { try playRequests().contains { $0.2 == "71001-e2" } }
        let played = try playRequests()
        XCTAssertTrue(played.contains { $0.2 == "71001-e2" }, "plays the episode picked: \(played)")
        XCTAssertTrue(MockURLProtocol.captured(path: "/api/v1/modes/hongguo/detail").isEmpty)
    }

    /// #1654: back from the full player, 刷剧 goes on at the episode the drama was left at.
    @MainActor
    func testTheDramaFeedPlaysOnAtTheEpisodeTheFullPlayerWasLeftAt() async throws {
        let (store, router, _, window) = try dramaPlayer()
        defer { window.isHidden = true; MockURLProtocol.reset() }
        let drama = card(.hongguo, id: "71001", totalEpisodes: 6)
        let detail = try XCTUnwrap(store.coreRepository).detail(
            try CoreJSON.decoder().decode(CoreDetail.self, from: dramaDetailJSON("71001"))
        )
        let feed = ShortFeedViewController(items: [drama], kind: .dramaRecommend, embedded: true, store: store, router: router)
        window.rootViewController = feed
        try await waitUntil { try playRequests().contains { $0 == ("71001", 0, "") } }

        router.openDramaBinge(card: drama, detail: detail, episodeIndex: 1, from: feed)
        try await waitUntil { try playRequests().contains { $0.2 == "71001-e1" } }
        let player = try XCTUnwrap(feed.presentedViewController as? ShortFeedViewController)
        player.scrollToPage(2, animated: false)
        player.dismiss(animated: false)

        try await waitUntil { try playRequests().contains { $0 == ("71001", 2, "") } }
        let played = try playRequests()
        XCTAssertTrue(played.contains { $0 == ("71001", 2, "") }, "the feed plays episode 3: \(played)")
    }

    private func card(
        _ source: ModeID, id: String = "1", episode: Int = 0, totalEpisodes: Int = 0, extra: [String: JSONValue] = [:]
    ) -> MediaCard {
        MediaCard(
            id: id, source: source, title: "标题", subtitle: "", author: "", authorId: "", aspect: .landscape,
            badge: "", categoryTag: "", score: "", durationSec: 0, progressSec: 0, episode: episode,
            totalEpisodes: totalEpisodes, isLive: false, isVertical: false, viewerCountText: "", likeCountText: "",
            commentCountText: "", publishedText: "", artworkMood: .inkPorcelain, artworkMonogram: "", coverURL: nil,
            extra: extra
        )
    }

    // MARK: - Reader pages

    @MainActor
    func testChapterPagesCoverTheTextOnceInOrder() {
        let font = UIFont.systemFont(ofSize: 18)
        let paragraphs = (0..<40).map { "第\($0)段" + String(repeating: "这是一段用来分页的正文。", count: 6) }
        var starts: [Int] = []
        let text = NSMutableAttributedString()
        for paragraph in paragraphs {
            if text.length > 0 { text.append(NSAttributedString(string: "\n")) }
            starts.append(text.length)
            text.append(NSAttributedString(string: paragraph, attributes: [.font: font]))
        }
        let pages = ChapterPages(text: text, paragraphStarts: starts, pageSize: CGSize(width: 340, height: 600), background: .white)

        XCTAssertGreaterThan(pages.count, 3, "40 long paragraphs do not fit one phone page")
        var next = 0
        for page in 0..<pages.count {
            let range = pages.characterRange(of: page)
            XCTAssertEqual(range.location, next, "page \(page) starts where page \(page - 1) stopped")
            XCTAssertGreaterThan(range.length, 0)
            next = NSMaxRange(range)
        }
        XCTAssertEqual(next, text.length, "the pages end on the chapter's last character")

        let middle = pages.characterRange(of: 2).location + 3
        XCTAssertEqual(pages.index(for: .character(middle)), 2)
        XCTAssertEqual(pages.index(for: .last), pages.count - 1)
        let resumePage = pages.index(for: .paragraph(30))
        XCTAssertTrue(NSLocationInRange(starts[30], pages.characterRange(of: resumePage)), "a resume paragraph opens on its page")
        XCTAssertEqual(pages.paragraph(containing: starts[30] + 5), 30)
    }

    // MARK: - Comments

    func testCommentPageCanPostDefaultsToReadOnly() throws {
        let open = try CoreJSON.decoder().decode(CoreCommentPage.self, from: Data(#"{"items":null,"canPost":true}"#.utf8))
        XCTAssertTrue(open.canPost)
        XCTAssertEqual(open.items, [])
        let old = try CoreJSON.decoder().decode(CoreCommentPage.self, from: Data(#"{"items":[],"nextCursor":"c","hasMore":true}"#.utf8))
        XCTAssertFalse(old.canPost, "a core without canPost reads as read-only")
    }

    func testPostCommentSendsTheReplyTargetOnly() async throws {
        let client = try makeClient()
        MockURLProtocol.respond(200, Data(#"{"id":"c9","author":"我","text":"好看","replies":null}"#.utf8))
        let posted = try await client.postComment(mode: "douyin", id: "7300", text: "好看", replyId: "c1")
        XCTAssertEqual(posted.id, "c9")
        XCTAssertEqual(posted.replies, [])

        let captured = try XCTUnwrap(MockURLProtocol.last)
        XCTAssertEqual(captured.request.httpMethod, "POST")
        XCTAssertEqual(captured.request.url?.path, "/api/v1/modes/douyin/comments")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: captured.body) as? [String: Any])
        XCTAssertEqual(body["id"] as? String, "7300")
        XCTAssertEqual(body["text"] as? String, "好看")
        XCTAssertEqual(body["replyId"] as? String, "c1")
        XCTAssertNil(body["replyToReplyId"], "an unset reply target is left out")
    }

    // MARK: - Downloads

    func testDownloadItemDecodesAndDefaultsMissingFields() throws {
        let items = try CoreJSON.decoder().decode(CoreDownloadsResponse.self, from: Data("""
        {"items":[
          {"jobId":"j1","source":"bili","id":"BV1","title":"第一集","episodeIndex":2,"episodeId":"ep3",
           "mediaType":"video","streamType":"hls","status":"downloading","progress":0.42,
           "bytesDone":4200,"bytesTotal":10000,"filePath":"","fileUrl":"/api/v1/downloads/j1/index.m3u8",
           "error":null,"createdAt":"2026-12-14T10:00:00Z","updatedAt":"2026-12-14T10:01:00Z"},
          {"jobId":"j2","status":"completed"},
          {"jobId":"j3","status":"canceled"},
          {"jobId":"j4","status":"failed","error":"403"}
        ]}
        """.utf8)).items
        let first = items[0]
        XCTAssertEqual(first.source.rawValue, "bili")
        XCTAssertEqual(first.episodeIndex, 2)
        XCTAssertEqual(first.progress, 0.42)
        XCTAssertEqual(first.bytesTotal, 10000)
        XCTAssertEqual(first.error, "", "null reads as empty")
        XCTAssertEqual(items[1].title, "", "missing fields read as empty")
        XCTAssertEqual(items.map(\.phase), [.active, .completed, .failed, .failed])
    }

    func testDownloadRoutes() async throws {
        let client = try makeClient()
        MockURLProtocol.respond(200, Data(#"{"jobId":"j1","status":"queued"}"#.utf8))
        let queued = try await client.enqueueDownload(CoreDownloadRequest(source: "youtube", id: "v1", episodeIndex: 1, quality: "1080"))
        XCTAssertEqual(queued.jobId, "j1")
        var captured = try XCTUnwrap(MockURLProtocol.last)
        XCTAssertEqual(captured.request.httpMethod, "POST")
        XCTAssertEqual(captured.request.url?.path, "/api/v1/downloads")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: captured.body) as? [String: Any])
        XCTAssertEqual(body["source"] as? String, "youtube")
        XCTAssertEqual(body["episodeIndex"] as? Int, 1)
        XCTAssertEqual(body["quality"] as? String, "1080")

        MockURLProtocol.respond(200, Data(#"{"items":null}"#.utf8))
        let listed = try await client.downloads()
        XCTAssertEqual(listed, [])
        XCTAssertEqual(MockURLProtocol.last?.request.url?.path, "/api/v1/downloads")

        MockURLProtocol.respond(200, Data())
        try await client.cancelDownload(jobId: "j1")
        captured = try XCTUnwrap(MockURLProtocol.last)
        XCTAssertEqual("\(captured.request.httpMethod ?? "") \(captured.request.url?.path ?? "")", "POST /api/v1/downloads/j1/cancel")
        try await client.retryDownload(jobId: "j1")
        captured = try XCTUnwrap(MockURLProtocol.last)
        XCTAssertEqual("\(captured.request.httpMethod ?? "") \(captured.request.url?.path ?? "")", "POST /api/v1/downloads/j1/retry")
        try await client.deleteDownload(jobId: "j1")
        captured = try XCTUnwrap(MockURLProtocol.last)
        XCTAssertEqual("\(captured.request.httpMethod ?? "") \(captured.request.url?.path ?? "")", "DELETE /api/v1/downloads/j1")
    }

    func testDownloadSendsTheSiteCoverNotTheCoreProxy() throws {
        let client = try makeClient()
        let site = "https://p3.douyinpic.com/a.heic?x=1&y=2"
        XCTAssertEqual(client.rawImageURL(client.imageURL(for: site, source: "douyin")), site)
        XCTAssertEqual(client.rawImageURL(URL(string: site)), site)
        XCTAssertEqual(client.rawImageURL(nil), "")
    }

    // MARK: - Offline playback

    func testOfflinePlaybackPrefersTheFileOnDisk() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("offline-\(UUID().uuidString).mp4")
        try Data("mp4".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let repository = CoreMediaRepository(client: try makeClient())

        var item = CoreDownloadItem(jobId: "j1", source: "bili", id: "BV1", title: "第一集", mediaType: "video",
                                    streamType: "progressive", status: "completed", filePath: file.path,
                                    fileUrl: "/api/v1/downloads/j1/file")
        let session = try XCTUnwrap(repository.offlineSession(item))
        XCTAssertEqual(session.streamURL, file)
        XCTAssertEqual(session.streamKind, .progressive)
        XCTAssertEqual(session.sessionId, "", "no core play session to close")
        XCTAssertEqual(session.card.extra["offlineJobId"], .string("j1"))
        XCTAssertNotNil(item.localFile(), "a progressive file on disk can be exported")

        item.filePath = file.path + ".gone"
        let fallback = try XCTUnwrap(repository.offlineSession(item)?.streamURL)
        XCTAssertEqual(fallback.path, "/api/v1/downloads/j1/file", "a missing file falls back to the core's copy")
        XCTAssertEqual(fallback.host, "127.0.0.1")
        XCTAssertTrue(fallback.query?.contains("token=test-token") ?? false)
        XCTAssertNil(item.localFile(), "nothing to export once the file is gone")
    }

    func testOfflinePlaybackOfAnHLSBundleUsesTheCoreURL() throws {
        let repository = CoreMediaRepository(client: try makeClient())
        let hls = CoreDownloadItem(jobId: "j2", source: "youtube", id: "v1", mediaType: "video", streamType: "hls",
                                   status: "completed", fileUrl: "/api/v1/downloads/j2/index.m3u8")
        let session = try XCTUnwrap(repository.offlineSession(hls))
        XCTAssertEqual(session.streamURL?.path, "/api/v1/downloads/j2/index.m3u8")
        XCTAssertEqual(session.streamKind, .hls)

        XCTAssertNil(repository.offlineSession(CoreDownloadItem(jobId: "j3", streamType: "hls", status: "downloading", fileUrl: "/x.m3u8")),
                     "an unfinished job does not play")
        XCTAssertNil(repository.offlineSession(CoreDownloadItem(jobId: "j4", streamType: "progressive", status: "completed", filePath: "/nope.mp4")),
                     "nothing on disk and no core copy")
    }

    func testOfflineEpisodeTitlesIgnoreSeriesCount() {
        let items = (0..<80).map { index in
            CoreDownloadItem(jobId: "e\(index)", source: "hongguo", id: "show", title: "剧", subtitle: "全134集", episodeIndex: index, mediaType: "video", status: "completed")
        }
        XCTAssertEqual(OfflineDownloadGroup.groups(items).first?.items.map(OfflineDownloadGroup.episodeTitle), (1...80).map { "第 \($0) 集" })
        XCTAssertEqual(OfflineDownloadGroup.episodeTitle(CoreDownloadItem(subtitle: "共 134 集", episodeIndex: 12)), "第 13 集")
        XCTAssertEqual(OfflineDownloadGroup.episodeTitle(CoreDownloadItem(subtitle: "", episodeIndex: 2)), "第 3 集")
        XCTAssertEqual(OfflineDownloadGroup.episodeTitle(CoreDownloadItem(subtitle: "第2季 第1集", episodeIndex: 10)), "第2季 第1集")
        XCTAssertEqual(OfflineDownloadGroup.episodeTitle(CoreDownloadItem(subtitle: "特别篇", episodeIndex: 10)), "特别篇")
    }

    func testOfflineGroupsSeparateSitesAndKeepAllStatuses() {
        let items = [
            CoreDownloadItem(jobId: "a3", source: "hongguo", id: "same", title: "剧", episodeIndex: 2, status: "completed"),
            CoreDownloadItem(jobId: "a1", source: "hongguo", id: "same", title: "剧", episodeIndex: 0, status: "downloading"),
            CoreDownloadItem(jobId: "a2", source: "hongguo", id: "same", title: "剧", episodeIndex: 1, status: "failed"),
            CoreDownloadItem(jobId: "b1", source: "tvbox", id: "same", title: "另一部", episodeIndex: 0, status: "completed"),
            CoreDownloadItem(jobId: "single", source: "douyin", id: "solo", title: "独立视频", status: "completed")
        ]
        let groups = OfflineDownloadGroup.groups(items)
        XCTAssertEqual(groups.count, 3)
        XCTAssertEqual(groups.first(where: { $0.items.contains(items[0]) })?.items.map(\.jobId), ["a1", "a2", "a3"])
        XCTAssertFalse(groups.first(where: { $0.items.contains(items[4]) })!.episodic)
    }

    func testOfflineManagerScopeSurvivesDeletingSecondEpisode() {
        let first = CoreDownloadItem(jobId: "e1", source: "tvbox", id: "show", title: "剧", episodeIndex: 0, mediaType: "video", status: "completed")
        let second = CoreDownloadItem(jobId: "e2", source: "tvbox", id: "show", title: "剧", episodeIndex: 1, mediaType: "video", status: "completed")
        let otherSite = CoreDownloadItem(jobId: "x", source: "hongguo", id: "show", mediaType: "video", status: "completed")
        let otherKind = CoreDownloadItem(jobId: "y", source: "tvbox", id: "show", mediaType: "audio", status: "completed")
        let original = OfflineDownloadGroup.groups([first, second]).first!
        XCTAssertTrue(original.episodic)
        let remaining = original.managerGroups(from: [first, otherSite, otherKind])
        XCTAssertEqual(remaining.count, 1)
        XCTAssertEqual(remaining.first?.key, original.key)
        XCTAssertEqual(remaining.first?.items.map(\.jobId), ["e1"])
        XCTAssertTrue(original.managerGroups(from: [otherSite, otherKind]).isEmpty)
        let standalone = OfflineDownloadGroup.groups([first]).first!
        XCTAssertFalse(standalone.episodic)
        XCTAssertEqual(standalone.managerGroups(from: [first, second]).first?.items.map(\.jobId), ["e1"])
    }

    func testOfflineQueueOnlyUsesFinishedEpisodesInOrder() {
        let a = CoreDownloadItem(jobId: "a", source: "hongguo", id: "show", episodeIndex: 0, mediaType: "video", status: "completed")
        let c = CoreDownloadItem(jobId: "c", source: "hongguo", id: "show", episodeIndex: 2, mediaType: "video", status: "completed")
        let failed = CoreDownloadItem(jobId: "b", source: "hongguo", id: "show", episodeIndex: 1, status: "failed")
        let other = CoreDownloadItem(jobId: "d", source: "tvbox", id: "show", episodeIndex: 1, status: "completed")
        XCTAssertEqual(OfflineDownloadGroup.playableEpisodes([c, failed, other, a], around: a).map(\.jobId), ["a", "c"])
    }

    @MainActor
    func testOfflinePlayerAdvancesWithoutOpeningOnlineSession() async throws {
        let harness = try DouyinHarness()
        let clip = try await DouyinHarness.clip()
        defer { try? FileManager.default.removeItem(at: clip) }
        let items = [
            CoreDownloadItem(jobId: "a", source: "hongguo", id: "show", title: "剧", episodeIndex: 0, mediaType: "video", streamType: "progressive", status: "completed", filePath: clip.path),
            CoreDownloadItem(jobId: "b", source: "hongguo", id: "show", title: "剧", episodeIndex: 1, mediaType: "video", status: "failed"),
            CoreDownloadItem(jobId: "c", source: "hongguo", id: "show", title: "剧", episodeIndex: 2, mediaType: "video", streamType: "progressive", status: "completed", filePath: clip.path)
        ]
        MockURLProtocol.route("/api/v1/downloads", 200, try JSONEncoder().encode(CoreDownloadsResponse(items: items)))
        await harness.store.refreshDownloads()
        harness.store.settings.autoplayNext = true
        let vc = LongPlayerViewController(card: harness.repository.offlineCard(items[0]), episodeIndex: 0, multiLive: false, store: harness.store, router: harness.router, offlineDownload: items[0])
        vc.loadViewIfNeeded()
        vc.playbackEnded()
        XCTAssertEqual(vc.playingCard.extra["offlineJobId"], .string("c"))
        vc.playbackEnded()
        XCTAssertEqual(vc.playingCard.extra["offlineJobId"], .string("c"))
        XCTAssertTrue(MockURLProtocol.captured(path: "/api/v1/play").isEmpty)
    }

    // MARK: - Launch page (#1112)

    @MainActor
    func testLaunchPageSurvivesRelaunchAndOpensOnTheChosenTab() throws {
        let suite = "MyDouyinTests.launch.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let fresh = AppStore(repository: MockMediaRepository.shared, defaults: defaults)
        fresh.attachCore(state: .unavailable, client: nil, repository: nil)
        XCTAssertEqual(fresh.activeMode, .douyin, "a fresh install opens on 抖音 as before")
        XCTAssertEqual(fresh.activeChannelId(for: .douyin), "recommend", "on its first tab as before")
        XCTAssertEqual(fresh.activeChannelId(for: .hongguo), "recommend")

        fresh.setLaunchMode(.hongguo)
        fresh.setLaunchChannel("theater", for: .hongguo)
        fresh.setLaunchChannel("picks", for: .douyin)
        XCTAssertEqual(fresh.settings.defaultMode, .hongguo, "the core's default mode follows")

        let relaunched = AppStore(repository: MockMediaRepository.shared, defaults: defaults)
        relaunched.attachCore(state: .unavailable, client: nil, repository: nil)
        XCTAssertEqual(relaunched.activeMode, .hongguo, "the chosen platform opens")
        XCTAssertEqual(relaunched.activeChannelId(for: .hongguo), "theater")
        let opened = try XCTUnwrap(relaunched.channels(for: .hongguo).first { $0.id == "theater" })
        XCTAssertFalse(opened.kind.isImmersiveSwipe, "a browse tab: no swipe feed starts playing on open")
        XCTAssertEqual(relaunched.activeChannelId(for: .douyin), "picks")

        relaunched.selectChannel("recommend", for: .douyin)
        XCTAssertEqual(relaunched.activeChannelId(for: .douyin), "recommend", "a tab picked this session wins")

        relaunched.setLaunchChannel("gone", for: .tiktok)
        XCTAssertEqual(relaunched.activeChannelId(for: .tiktok), "foryou", "a tab the mode no longer has falls back to its first")
        relaunched.setLaunchChannel(nil, for: .hongguo)
        XCTAssertEqual(AppStore(repository: MockMediaRepository.shared, defaults: defaults).launchChannels[.hongguo], nil)
    }

    // MARK: - MyLive (#1111)

    @MainActor
    func testLiveFollowsAPastedLinkAndOpensOnOneRoom() async throws {
        let suite = "MyDouyinTests.live.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let client = try makeClient()
        MockURLProtocol.route("/api/v1/live/follows", 200, Data(#"{"card":{"source":"live","id":"huya:660000","author":"TheShy","isLive":true},"added":true}"#.utf8))
        let store = AppStore(repository: MockMediaRepository.shared, defaults: defaults)
        store.attachCore(state: .stopped, client: client, repository: CoreMediaRepository(client: client))

        let (card, added) = try await store.followLive(input: "https://www.huya.com/660000")
        XCTAssertTrue(added)
        XCTAssertEqual(card.id, "huya:660000")
        XCTAssertEqual(card.author, "TheShy")
        XCTAssertTrue(card.isLive)
        let sent = try XCTUnwrap(MockURLProtocol.captured(path: "/api/v1/live/follows").first)
        XCTAssertEqual(sent.request.httpMethod, "POST")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: sent.body) as? [String: Any])
        XCTAssertEqual(body["input"] as? String, "https://www.huya.com/660000")

        XCTAssertEqual(store.liveGridLayout, .single, "a room opens on its own, not in a 2×2 grid")
        store.setLiveGridLayout(.quad)
        XCTAssertEqual(AppStore(repository: MockMediaRepository.shared, defaults: defaults).liveGridLayout, .quad, "a layout picked in the player is kept")
    }

    // MARK: - Backup files (#1110)

    @MainActor
    func testBackupFilesPassThroughToTheCoreAsTheDesktopWroteThem() async throws {
        let client = try makeClient()
        MockURLProtocol.respond(200, Data("{}".utf8))
        let liveFile = Data(#"{"schema":"mylive-follows","channels":[{"platform":"huya","roomId":"660000"}]}"#.utf8)
        MockURLProtocol.route("/api/v1/live/follows/backup", 200, liveFile)
        MockURLProtocol.route("/api/v1/hongguo/backup", 200, Data(#"{"added":1,"updated":2,"skipped":0}"#.utf8))
        let store = AppStore(repository: MockMediaRepository.shared)
        store.attachCore(state: .stopped, client: client, repository: CoreMediaRepository(client: client))

        let exported = try await store.exportBackup(.liveFollows)
        XCTAssertEqual(exported, liveFile, "the core's file is handed on byte for byte")

        let hongguoFile = Data(#"{"kind":"mydouyin-hongguo-history","version":1,"entries":[]}"#.utf8)
        let refreshed = XCTNSNotificationExpectation(name: .myDouyinHongguoDidSync, object: store)
        let result = try await store.importBackup(.hongguoTrack, data: hongguoFile)
        XCTAssertEqual(result, CoreBackupImportResult(added: 1, updated: 2, skipped: 0))
        let sent = try XCTUnwrap(MockURLProtocol.captured(path: "/api/v1/hongguo/backup").last)
        XCTAssertEqual(sent.request.httpMethod, "POST")
        XCTAssertEqual(sent.body, hongguoFile, "the picked file goes to the core as it is")
        await fulfillment(of: [refreshed], timeout: 5)
        XCTAssertEqual(BackupTransfer.summary(result, file: .hongguoTrack), "已导入红果追剧：新增 1 部，更新进度 2 部")
    }

    // MARK: - MyLive followed card status & grid layout (#1263)

    @MainActor
    private func allVisibleLabels(in root: UIView) -> [UILabel] {
        guard !root.isHidden, root.alpha > 0.01 else { return [] }
        var labels: [UILabel] = []
        if let label = root as? UILabel, let text = label.text, !text.isEmpty {
            labels.append(label)
        }
        for child in root.subviews {
            labels.append(contentsOf: allVisibleLabels(in: child))
        }
        return labels
    }

    @MainActor
    private func firstArtworkView(in root: UIView) -> MediaArtworkView? {
        if let artwork = root as? MediaArtworkView { return artwork }
        for child in root.subviews {
            if let found = firstArtworkView(in: child) { return found }
        }
        return nil
    }

    @MainActor
    func testMyLiveRoomCardRendersDistinctLiveReplayAndOfflineBadges() {
        let cell = LiveRoomCardCell(frame: CGRect(x: 0, y: 0, width: 180, height: 170))

        let coreLive = MediaCard(
            id: "huya:660000", source: .live, title: "LPL 季后赛", subtitle: "英雄联盟", author: "姿态", authorId: "",
            aspect: .landscape, badge: "[虎牙] 直播中", categoryTag: "", score: "", durationSec: 0, progressSec: 0,
            episode: 1, totalEpisodes: 1, isLive: true, isVertical: false, viewerCountText: "12.3万",
            likeCountText: "", commentCountText: "", publishedText: "", artworkMood: .forestJade,
            artworkMonogram: "虎", coverURL: nil, extra: ["platform": .string("huya"), "state": .string("live")]
        )
        let coreReplay = MediaCard(
            id: "douyu:6657", source: .live, title: "赛事回放", subtitle: "CS2", author: "玩机器", authorId: "",
            aspect: .landscape, badge: "[斗鱼] 轮播中", categoryTag: "", score: "", durationSec: 0, progressSec: 0,
            episode: 1, totalEpisodes: 1, isLive: true, isVertical: false, viewerCountText: "1.2万",
            likeCountText: "", commentCountText: "", publishedText: "", artworkMood: .obsidianEmber,
            artworkMonogram: "斗", coverURL: nil, extra: ["platform": .string("douyu"), "state": .string("replay")]
        )
        let coreOffline = MediaCard(
            id: "bilibili:7734200", source: .live, title: "今晚八点开播", subtitle: "单机游戏", author: "老戴", authorId: "",
            aspect: .landscape, badge: "[B站] 未开播", categoryTag: "", score: "", durationSec: 0, progressSec: 0,
            episode: 1, totalEpisodes: 1, isLive: true, isVertical: false, viewerCountText: "999",
            likeCountText: "", commentCountText: "", publishedText: "", artworkMood: .slateCobalt,
            artworkMonogram: "B", coverURL: nil, extra: ["platform": .string("bilibili"), "state": .string("offline")]
        )
        let explicitReplay = MediaCard(
            id: "huya:1", source: .live, title: "重播房间", subtitle: "", author: "主播A", authorId: "",
            aspect: .landscape, badge: "轮播", categoryTag: "虎牙", score: "", durationSec: 0, progressSec: 0,
            episode: 1, totalEpisodes: 1, isLive: false, isVertical: false, viewerCountText: "",
            likeCountText: "", commentCountText: "", publishedText: "", artworkMood: .warmOchre,
            artworkMonogram: "重", coverURL: nil
        )
        let explicitOfflineEmptyBadge = MediaCard(
            id: "douyu:2", source: .live, title: "休息中", subtitle: "", author: "主播B", authorId: "",
            aspect: .landscape, badge: "", categoryTag: "斗鱼", score: "", durationSec: 0, progressSec: 0,
            episode: 1, totalEpisodes: 1, isLive: false, isVertical: false, viewerCountText: "",
            likeCountText: "", commentCountText: "", publishedText: "", artworkMood: .inkPorcelain,
            artworkMonogram: "休", coverURL: nil
        )
        let badgeOnlyReplay = MediaCard(
            id: "bilibili:3", source: .live, title: "热门轮播", subtitle: "", author: "主播C", authorId: "",
            aspect: .landscape, badge: "[B站] 轮播中", categoryTag: "", score: "", durationSec: 0, progressSec: 0,
            episode: 1, totalEpisodes: 1, isLive: true, isVertical: false, viewerCountText: "",
            likeCountText: "", commentCountText: "", publishedText: "", artworkMood: .coralRose,
            artworkMonogram: "热", coverURL: nil, extra: ["platform": .string("bilibili")]
        )

        XCTAssertEqual(coreLive.liveBroadcastState, .live)
        XCTAssertEqual(coreReplay.liveBroadcastState, .replay)
        XCTAssertEqual(coreOffline.liveBroadcastState, .offline)
        XCTAssertEqual(explicitReplay.liveBroadcastState, .replay)
        XCTAssertEqual(explicitOfflineEmptyBadge.liveBroadcastState, .offline)
        XCTAssertEqual(badgeOnlyReplay.liveBroadcastState, .replay)

        // Configure offline first, then reuse the same cell for live and replay to ensure clean state resets.
        cell.configure(with: coreOffline)
        let offlineTexts = allVisibleLabels(in: cell.contentView).compactMap(\.text)
        XCTAssertTrue(offlineTexts.contains("未开播"), "offline card shows 未开播: \(offlineTexts)")
        XCTAssertFalse(offlineTexts.contains("LIVE"), "offline card must never show LIVE: \(offlineTexts)")
        XCTAssertFalse(offlineTexts.contains("999"), "offline card hides viewer count pill: \(offlineTexts)")
        XCTAssertLessThan(firstArtworkView(in: cell.contentView)?.alpha ?? 1, 0.9, "offline cover is visually dimmed")

        cell.configure(with: coreLive)
        let liveTexts = allVisibleLabels(in: cell.contentView).compactMap(\.text)
        XCTAssertTrue(liveTexts.contains("LIVE"), "live card shows LIVE: \(liveTexts)")
        XCTAssertFalse(liveTexts.contains("未开播"), "reused live card clears 未开播: \(liveTexts)")
        XCTAssertFalse(liveTexts.contains("轮播"), "live card does not show 轮播: \(liveTexts)")
        XCTAssertTrue(liveTexts.contains("12.3万"), "live card shows viewer count: \(liveTexts)")
        XCTAssertEqual(firstArtworkView(in: cell.contentView)?.alpha ?? 0, 1.0, accuracy: 0.01)

        cell.configure(with: coreReplay)
        let replayTexts = allVisibleLabels(in: cell.contentView).compactMap(\.text)
        XCTAssertTrue(replayTexts.contains("轮播"), "replay card shows 轮播: \(replayTexts)")
        XCTAssertFalse(replayTexts.contains("LIVE"), "replay card must never show LIVE: \(replayTexts)")
        XCTAssertFalse(replayTexts.contains("未开播"), "replay card does not show 未开播: \(replayTexts)")

        cell.configure(with: explicitReplay)
        let explicitReplayTexts = allVisibleLabels(in: cell.contentView).compactMap(\.text)
        XCTAssertTrue(explicitReplayTexts.contains("轮播"), "isLive=false badge=轮播 shows 轮播: \(explicitReplayTexts)")
        XCTAssertFalse(explicitReplayTexts.contains("LIVE"))

        cell.configure(with: explicitOfflineEmptyBadge)
        let explicitOfflineTexts = allVisibleLabels(in: cell.contentView).compactMap(\.text)
        XCTAssertTrue(explicitOfflineTexts.contains("未开播"), "isLive=false empty badge shows 未开播: \(explicitOfflineTexts)")
        XCTAssertFalse(explicitOfflineTexts.contains("LIVE"))
    }

    @MainActor
    func testCinematicHeroCellNeverShowsLiveBadgeForReplayOrOfflineCards() {
        let hero = CinematicHeroCell(frame: CGRect(x: 0, y: 0, width: 390, height: 340))

        let liveCard = MediaCard(
            id: "huya:10", source: .live, title: "开播房间", subtitle: "", author: "主播1", authorId: "",
            aspect: .landscape, badge: "[虎牙] 直播中", categoryTag: "", score: "", durationSec: 0, progressSec: 0,
            episode: 1, totalEpisodes: 1, isLive: true, isVertical: false, viewerCountText: "5.2万",
            likeCountText: "", commentCountText: "", publishedText: "", artworkMood: .forestJade,
            artworkMonogram: "开", coverURL: nil, extra: ["platform": .string("huya"), "state": .string("live")]
        )
        let replayCard = MediaCard(
            id: "douyu:20", source: .live, title: "轮播房间", subtitle: "", author: "主播2", authorId: "",
            aspect: .landscape, badge: "轮播", categoryTag: "斗鱼", score: "", durationSec: 0, progressSec: 0,
            episode: 1, totalEpisodes: 1, isLive: false, isVertical: false, viewerCountText: "",
            likeCountText: "", commentCountText: "", publishedText: "", artworkMood: .warmOchre,
            artworkMonogram: "轮", coverURL: nil
        )
        let offlineCard = MediaCard(
            id: "bilibili:30", source: .live, title: "下播房间", subtitle: "", author: "主播3", authorId: "",
            aspect: .landscape, badge: "[B站] 未开播", categoryTag: "", score: "", durationSec: 0, progressSec: 0,
            episode: 1, totalEpisodes: 1, isLive: true, isVertical: false, viewerCountText: "",
            likeCountText: "", commentCountText: "", publishedText: "", artworkMood: .slateCobalt,
            artworkMonogram: "未", coverURL: nil, extra: ["platform": .string("bilibili"), "state": .string("offline")]
        )

        hero.configure(with: liveCard, isCollected: false, pageIndex: 0, pageCount: 1, onPlay: {}, onCollect: {})
        let liveLabels = allVisibleLabels(in: hero.contentView).compactMap(\.text).joined(separator: " | ")
        XCTAssertTrue(liveLabels.contains("LIVE"), "live hero shows LIVE: \(liveLabels)")

        hero.configure(with: replayCard, isCollected: false, pageIndex: 0, pageCount: 1, onPlay: {}, onCollect: {})
        let replayLabels = allVisibleLabels(in: hero.contentView).compactMap(\.text).joined(separator: " | ")
        XCTAssertTrue(replayLabels.contains("轮播"), "replay hero shows 轮播: \(replayLabels)")
        XCTAssertFalse(replayLabels.contains("LIVE"), "replay hero must never show LIVE: \(replayLabels)")

        hero.configure(with: offlineCard, isCollected: false, pageIndex: 0, pageCount: 1, onPlay: {}, onCollect: {})
        let offlineLabels = allVisibleLabels(in: hero.contentView).compactMap(\.text).joined(separator: " | ")
        XCTAssertTrue(offlineLabels.contains("未开播"), "offline hero shows 未开播: \(offlineLabels)")
        XCTAssertFalse(offlineLabels.contains("LIVE"), "offline hero must never show LIVE: \(offlineLabels)")
    }

    @MainActor
    func testMyLiveBrowseRendersFollowedStreamersAsGridCardsWithoutHeroCarousel() async throws {
        MockURLProtocol.reset()
        let suite = "FeatureContractTests.liveBrowse.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite); MockURLProtocol.reset() }

        let client = try makeClient()
        MockURLProtocol.route("/api/v1/modes/live/channels", 200, Data("""
        {"channels":[
          {"id":"live","title":"开播中","kind":"live"},
          {"id":"all","title":"全部关注","kind":"live"}
        ]}
        """.utf8))
        MockURLProtocol.route("/api/v1/modes/live/feed", 200, Data("""
        {"items":[
          {"source":"live","id":"huya:660000","title":"LPL 季后赛","subtitle":"英雄联盟","author":"姿态","aspect":"16:9","badge":"[虎牙] 直播中","isLive":true,"extra":{"platform":"huya","roomId":"660000","state":"live"}},
          {"source":"live","id":"douyu:6657","title":"CS2 解说","subtitle":"CS2","author":"玩机器","aspect":"16:9","badge":"[斗鱼] 直播中","isLive":true,"extra":{"platform":"douyu","roomId":"6657","state":"live"}}
        ]}
        """.utf8))

        let store = AppStore(repository: MockMediaRepository.shared, defaults: defaults)
        store.attachCore(state: .stopped, client: client, repository: CoreMediaRepository(client: client))
        store.selectMode(.live)
        store.selectChannel("live", for: .live)

        let browseVC = BrowseViewController(store: store, router: AppRouter(store: store))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = browseVC
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        func feedCollectionView(in root: UIView) -> UICollectionView? {
            for sub in root.subviews {
                if let cv = sub as? UICollectionView, cv.dataSource === browseVC, cv.collectionViewLayout is UICollectionViewCompositionalLayout {
                    return cv
                }
                if let found = feedCollectionView(in: sub) { return found }
            }
            return nil
        }

        let cv = try XCTUnwrap(feedCollectionView(in: browseVC.view))
        await waitUntil {
            cv.layoutIfNeeded()
            return cv.visibleCells.contains { $0 is LiveRoomCardCell }
        }

        let liveCells = cv.visibleCells.compactMap { $0 as? LiveRoomCardCell }
        let heroCells = cv.visibleCells.compactMap { $0 as? CinematicHeroCell }
        XCTAssertTrue(heroCells.isEmpty, "开播中 must not promote followed live streamers into a top hero carousel")
        XCTAssertEqual(liveCells.count, 2, "both live followed streamers render as standard grid cards")

        // Switch to 全部关注 with mixed offline / replay / live rooms and verify uniform grid + ordering + badges.
        MockURLProtocol.route("/api/v1/modes/live/feed", 200, Data("""
        {"items":[
          {"source":"live","id":"bilibili:300","title":"下播中","subtitle":"单机","author":"下播主播","aspect":"16:9","badge":"[B站] 未开播","isLive":true,"extra":{"platform":"bilibili","roomId":"300","state":"offline"}},
          {"source":"live","id":"douyu:200","title":"经典重播","subtitle":"赛事","author":"轮播主播","aspect":"16:9","badge":"[斗鱼] 轮播中","isLive":true,"extra":{"platform":"douyu","roomId":"200","state":"replay"}},
          {"source":"live","id":"huya:100","title":"正在冲分","subtitle":"英雄联盟","author":"开播主播","aspect":"16:9","badge":"[虎牙] 直播中","isLive":true,"extra":{"platform":"huya","roomId":"100","state":"live"}}
        ]}
        """.utf8))
        store.selectChannel("all", for: .live)
        browseVC.syncWithStoreIfNeeded()

        await waitUntil {
            cv.layoutIfNeeded()
            return cv.visibleCells.compactMap { $0 as? LiveRoomCardCell }.count == 3
        }

        let allHeroCells = cv.visibleCells.compactMap { $0 as? CinematicHeroCell }
        XCTAssertTrue(allHeroCells.isEmpty, "全部关注 must not render a top hero carousel")

        let orderedCells = cv.indexPathsForVisibleItems
            .sorted()
            .compactMap { cv.cellForItem(at: $0) as? LiveRoomCardCell }
        XCTAssertEqual(orderedCells.count, 3)
        let badgesPerCard = orderedCells.map { cell in
            allVisibleLabels(in: cell.contentView).compactMap(\.text)
        }
        XCTAssertTrue(badgesPerCard[0].contains("LIVE"), "first grid card is live: \(badgesPerCard[0])")
        XCTAssertTrue(badgesPerCard[1].contains("轮播"), "second grid card is replay: \(badgesPerCard[1])")
        XCTAssertFalse(badgesPerCard[1].contains("LIVE"))
        XCTAssertTrue(badgesPerCard[2].contains("未开播"), "third grid card is offline: \(badgesPerCard[2])")
        XCTAssertFalse(badgesPerCard[2].contains("LIVE"))

        // #1579: the header changes to the list and back, and the choice is kept.
        try XCTUnwrap(cv.button(titled: "列表视图")).sendActions(for: .touchUpInside)
        await waitUntil {
            cv.layoutIfNeeded()
            return cv.visibleCells.compactMap { $0 as? LiveRoomRowCell }.count == 3
        }
        XCTAssertTrue(cv.visibleCells.allSatisfy { !($0 is LiveRoomCardCell) })
        XCTAssertTrue(AppStore(repository: MockMediaRepository.shared, defaults: defaults).liveCompactList)
        try XCTUnwrap(cv.button(titled: "海报视图")).sendActions(for: .touchUpInside)
        await waitUntil {
            cv.layoutIfNeeded()
            return cv.visibleCells.compactMap { $0 as? LiveRoomCardCell }.count == 3
        }
    }

    /// #1578: 检查更新 on 红果's 追剧 asks the core, and the cards then say what is new.
    @MainActor
    func testHongguoTrackChecksForUpdates() async throws {
        let store = try DouyinHarness().store
        func track(_ update: String) {
            MockURLProtocol.route("/api/v1/modes/hongguo/feed", 200, Data("""
            {"items":[
              {"source":"hongguo","id":"s1","title":"追光","subtitle":"看到第40集","aspect":"3:4","totalEpisodes":45,"extra":{"watchStatus":"继续观看"\(update)}},
              {"source":"hongguo","id":"s2","title":"长夜","subtitle":"查看剧集","aspect":"3:4","totalEpisodes":60,"extra":{"watchStatus":"查看剧集"}}
            ]}
            """.utf8))
        }
        MockURLProtocol.route("/api/v1/modes/hongguo/channels", 200, Data(#"{"channels":[{"id":"discover","title":"发现","kind":"grid"},{"id":"track","title":"追剧","kind":"grid"}]}"#.utf8))
        MockURLProtocol.route("/api/v1/hongguo/check-updates", 200, Data(#"{"checked":2}"#.utf8))
        track("")
        store.selectMode(.hongguo)
        store.selectChannel("track", for: .hongguo)
        let browseVC = BrowseViewController(store: store, router: AppRouter(store: store))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = browseVC
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        func texts() -> [String] { allVisibleLabels(in: window).compactMap(\.text) }
        await waitUntil { browseVC.view.layoutIfNeeded(); return browseVC.view.button(titled: "检查更新") != nil }
        XCTAssertFalse(texts().contains("更新至45集"))

        // It checks by itself once, and says nothing when nothing is new (#1707).
        let checks = { MockURLProtocol.captured(path: "/api/v1/hongguo/check-updates").count }
        await waitUntil { checks() == 1 }
        XCTAssertFalse(window.shows("已检查 2 部追剧，暂无更新"))

        MockURLProtocol.route("/api/v1/hongguo/check-updates", 200, Data(#"{"checked":2,"updated":1,"producers":1}"#.utf8))
        track(#","update":"更新至45集""#)
        try XCTUnwrap(browseVC.view.button(titled: "检查更新")).sendActions(for: .touchUpInside)
        await waitUntil { browseVC.view.layoutIfNeeded(); return texts().contains("更新至45集") }
        XCTAssertEqual(checks(), 2)
        XCTAssertTrue(texts().contains("更新至45集"))
        await waitUntil { window.shows("已检查 2 部追剧，1 部有更新，1 家出品方上新") }
        XCTAssertTrue(window.shows("已检查 2 部追剧，1 部有更新，1 家出品方上新"))
    }

    /// #1679: deleting a 红果 card that folds several seasons deletes each one's record, or the next would show in its place.
    @MainActor
    func testDeletingAFoldedDramaDeletesEverySeason() async throws {
        let harness = try DouyinHarness()
        MockURLProtocol.route("/api/v1/hub/history", 200, Data(#"{"ok":true}"#.utf8))
        let folded = harness.repository.card(CoreMediaCard(source: .hongguo, id: "s2", title: "追光", extra: [
            "trackedSeasons": .array([.object(["id": .string("s1")]), .object(["id": .string("s2")])]),
        ]))
        try await harness.store.deleteHistory(folded)
        let sent = MockURLProtocol.captured(path: "/api/v1/hub/history").filter { $0.request.httpMethod == "DELETE" }
        XCTAssertEqual(sent.compactMap { URLComponents(url: $0.request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "id" }?.value }, ["s1", "s2"])
    }

    /// #1579: an iPad's cards take two thirds of the width they had, or less; a phone's stay.
    @MainActor
    func testMyLiveCardsShrinkOnIPadOnly() {
        XCTAssertEqual([390, 594, 834, 954, 1194].map { BrowseViewController.liveGridColumns(width: $0) }, [2, 3, 4, 4, 5])
    }

    // MARK: - Helpers

    override func tearDown() {
        MockURLProtocol.reset()
        super.tearDown()
    }

    private func makeClient() throws -> CoreClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        return try CoreClient(
            endpoint: CoreEndpoint(apiBaseUrl: "http://127.0.0.1:43210", token: "test-token"),
            configuration: configuration
        )
    }
}

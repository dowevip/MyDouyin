import XCTest
@testable import MyDouyin

final class VideoOrientationTests: XCTestCase {
    @MainActor func testScreenTurnButtonsAcrossVideoPlayers() throws {
        let harness = try DouyinHarness()
        func button(_ id: String, in root: UIView) -> UIButton? {
            if let b = root as? UIButton, b.accessibilityIdentifier == id { return b }
            for child in root.subviews {
                if let found = button(id, in: child) { return found }
            }
            return nil
        }
        func layout(_ vc: UIViewController, size: CGSize) {
            vc.loadViewIfNeeded()
            vc.view.frame = CGRect(origin: .zero, size: size)
            vc.view.setNeedsLayout()
            vc.view.layoutIfNeeded()
        }
        let upright = CGSize(width: 393, height: 852)
        let sideways = CGSize(width: 852, height: 393)
        for source in [ModeID.douyin, .tiktok, .hongguo] {
            let card = harness.repository.card(CoreMediaCard(source: source, id: "video-1", title: "video", author: "author", aspect: "9:16", isVertical: true))
            let second = harness.repository.card(CoreMediaCard(source: source, id: "video-2", title: "video 2", author: "author", aspect: "16:9"))
            for embedded in [false, true] {
                let feed = ShortFeedViewController(items: [card, second], startIndex: 1, embedded: embedded, store: harness.store, router: harness.router)
                layout(feed, size: upright)
                let turn = try XCTUnwrap(button("shortFeed.screenTurn", in: feed.view), "missing short-feed screen turn")
                XCTAssertFalse(turn.isHidden)
                XCTAssertTrue(turn.actions(forTarget: feed, forControlEvent: .touchUpInside)?.contains("didTapScreenTurn") == true)
                XCTAssertEqual(turn.accessibilityLabel, "横屏")
                layout(feed, size: sideways)
                XCTAssertEqual(turn.accessibilityLabel, "竖屏")
                XCTAssertEqual(feed.currentPageIndex, 1)
                XCTAssertEqual(feed.currentPageCard?.id, second.id)
                layout(feed, size: upright)
                XCTAssertEqual(turn.accessibilityLabel, "横屏")
                XCTAssertEqual(feed.currentPageIndex, 1)
            }
        }
        for source in [ModeID.bili, .youtube, .tvbox] {
            let card = harness.repository.card(CoreMediaCard(source: source, id: "long-video", title: "video", author: "author", aspect: "16:9"))
            let player = LongPlayerViewController(card: card, episodeIndex: 0, multiLive: false, store: harness.store, router: harness.router)
            layout(player, size: upright)
            let turn = try XCTUnwrap(button("longPlayer.screenTurn", in: player.view), "missing long-player screen turn")
            XCTAssertFalse(turn.isHidden)
            XCTAssertTrue(turn.actions(forTarget: player, forControlEvent: .touchUpInside)?.contains("didTapScreenTurn") == true)
            XCTAssertEqual(turn.accessibilityLabel, "横屏")
            XCTAssertNotNil(button("longPlayer.fullscreen", in: player.view), "existing fullscreen control must remain")
            layout(player, size: sideways)
            XCTAssertEqual(turn.accessibilityLabel, "竖屏")
            layout(player, size: upright)
            XCTAssertEqual(turn.accessibilityLabel, "横屏")
        }
    }

    @MainActor func testEmbeddedFeedOrientationDoesNotLeakIntoBrowsing() throws {
        let harness = try DouyinHarness()
        let shell = MainShellController(store: harness.store, router: harness.router)
        shell.loadViewIfNeeded()
        XCTAssertEqual(shell.supportedInterfaceOrientations, .portrait)
        shell.setEmbeddedFeedLandscape(true)
        XCTAssertEqual(shell.supportedInterfaceOrientations, .landscapeRight)
        shell.setEmbeddedFeedLandscape(false)
        XCTAssertEqual(shell.supportedInterfaceOrientations, .portrait)
        shell.setEmbeddedFeedLandscape(true)
        shell.setImmersiveDarkChrome(false)
        XCTAssertEqual(shell.supportedInterfaceOrientations, .portrait)
    }

    @MainActor func testShortFeedScreenTurnImmediatelyFollowsLock() async throws {
        let harness = try DouyinHarness()
        let card = harness.repository.card(CoreMediaCard(source: .douyin, id: "turn-button", title: "video", author: "author", aspect: "16:9"))
        let feed = ShortFeedViewController(items: [card], embedded: true, store: harness.store, router: harness.router)
        let window = harness.show(feed)
        defer { window.isHidden = true; window.rootViewController = nil; MockURLProtocol.reset() }
        await waitFor("visible screen lock", in: window) {
            feed.view.shown(UIButton.self).contains { $0.accessibilityIdentifier == "shortFeed.lock" }
        }
        let lock = try XCTUnwrap(feed.view.shown(UIButton.self).first { $0.accessibilityIdentifier == "shortFeed.lock" })
        let turn = try XCTUnwrap(feed.view.shown(UIButton.self).first { $0.accessibilityIdentifier == "shortFeed.screenTurn" })
        XCTAssertTrue(turn.superview === lock.superview, "screen turn should follow lock in same control row")
        let row = try XCTUnwrap(lock.superview as? UIStackView)
        let i = try XCTUnwrap(row.arrangedSubviews.firstIndex(of: lock))
        XCTAssertTrue(row.arrangedSubviews.indices.contains(i + 1) && row.arrangedSubviews[i + 1] === turn)
        XCTAssertEqual(turn.accessibilityLabel, "横屏")
        XCTAssertNotNil(turn.configuration?.image)
    }

    @MainActor func testTurnGlyphReflectsCurrentScreenDirection() {
        XCTAssertNotEqual(PlayerScreenTurn.icon(landscape: false).pngData(), PlayerScreenTurn.icon(landscape: true).pngData())
    }

    func testQuarterTurnsSwapDimensions() {
        XCTAssertTrue(VideoRotation.clockwise90.swapsDimensions)
        XCTAssertTrue(VideoRotation.counterclockwise90.swapsDimensions)
        XCTAssertFalse(VideoRotation.normal.swapsDimensions)
        XCTAssertFalse(VideoRotation.rotate180.swapsDimensions)
        XCTAssertEqual(VideoRotation.clockwise90.radians, .pi / 2)
        XCTAssertEqual(VideoRotation.counterclockwise90.radians, -.pi / 2)
        XCTAssertEqual(VideoRotation.rotate180.radians, .pi)
    }

    func testMirrorFlipsOnlyTheChosenAxis() {
        XCTAssertEqual(VideoMirror.none.scaleX, 1)
        XCTAssertEqual(VideoMirror.none.scaleY, 1)
        XCTAssertEqual(VideoMirror.horizontal.scaleX, -1)
        XCTAssertEqual(VideoMirror.horizontal.scaleY, 1)
        XCTAssertEqual(VideoMirror.vertical.scaleX, 1)
        XCTAssertEqual(VideoMirror.vertical.scaleY, -1)
    }

    func testMenuTitleMarksActiveOrientation() {
        XCTAssertEqual(VideoOrientation.default.menuTitle, "画面方向")
        XCTAssertEqual(VideoOrientation(rotation: .clockwise90).menuTitle, "画面方向 · 顺时针旋转 90°")
        XCTAssertEqual(VideoOrientation(mirror: .horizontal).menuTitle, "画面方向 · 水平镜像")
    }

    /// Where the corners of the picture, top left first and then clockwise, show in the view's superview.
    @MainActor private func corners(of view: PlayerVideoView) -> [CGPoint] {
        let layer = view.playerLayer, b = layer.bounds
        return [CGPoint(x: b.minX, y: b.minY), CGPoint(x: b.maxX, y: b.minY), CGPoint(x: b.maxX, y: b.maxY), CGPoint(x: b.minX, y: b.maxY)]
            .map { layer.convert($0, to: view.superview!.layer) }
            .map { CGPoint(x: $0.x.rounded(), y: $0.y.rounded()) }
    }

    @MainActor func testTurnedPictureFillsTheViewWhichStaysPut() {
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 400, height: 400))
        let view = PlayerVideoView()
        host.addSubview(view)
        let frame = CGRect(x: 30, y: 40, width: 300, height: 100)
        view.frame = frame
        let tl = CGPoint(x: 30, y: 40), tr = CGPoint(x: 330, y: 40), br = CGPoint(x: 330, y: 140), bl = CGPoint(x: 30, y: 140)
        // Mirroring follows the screen, as on the desktop: a turned picture still flips side to side as it shows.
        let cases: [(VideoOrientation, [CGPoint])] = [
            (.default, [tl, tr, br, bl]),
            (VideoOrientation(rotation: .clockwise90), [tr, br, bl, tl]),
            (VideoOrientation(rotation: .rotate180), [br, bl, tl, tr]),
            (VideoOrientation(rotation: .counterclockwise90), [bl, tl, tr, br]),
            (VideoOrientation(mirror: .horizontal), [tr, tl, bl, br]),
            (VideoOrientation(mirror: .vertical), [bl, br, tr, tl]),
            (VideoOrientation(rotation: .clockwise90, mirror: .horizontal), [tl, bl, br, tr]),
            (VideoOrientation(rotation: .clockwise90, mirror: .vertical), [br, tr, tl, bl]),
        ]
        for (orientation, want) in cases {
            view.orientation = orientation
            for _ in 0..<3 { // laid out again and again, it stays as it is
                view.setNeedsLayout()
                host.layoutIfNeeded()
                XCTAssertEqual(view.frame, frame, "\(orientation)")
                XCTAssertEqual(corners(of: view), want, "\(orientation)")
            }
        }
    }

    /// 画面方向 picked in a player's menu turns the pictures already on screen.
    @MainActor func testPickingAnOrientationTurnsTheOpenPlayer() {
        let store = AppStore.shared
        let before = store.videoOrientation
        defer { (store.settings.videoRotation, store.settings.videoMirror) = (before.rotation, before.mirror) }
        (store.settings.videoRotation, store.settings.videoMirror) = (.normal, .none)
        let view = PlayerVideoView()
        store.settings.videoRotation = .clockwise90
        store.settings.videoMirror = .vertical
        XCTAssertEqual(view.orientation, VideoOrientation(rotation: .clockwise90, mirror: .vertical))
        XCTAssertEqual(PlayerVideoView().orientation, view.orientation)
    }
}

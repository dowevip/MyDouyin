import UIKit
import XCTest
@testable import MyDouyin

/// #1973: in a PK of 抖音 each of the others has their name on their part of the picture, which opens their room.
@MainActor
final class LiveGuests1973Tests: XCTestCase {
    private var window: UIWindow?
    private var clip: URL?

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        if let clip { try? FileManager.default.removeItem(at: clip) }
        MockURLProtocol.reset()
    }

    /// 子龙 on the left, as in the issue's picture, and two others one above the other on the right.
    private static let seated = #"{"guests":[{"id":"live:2","name":"叶清清","authorId":"sec-2","seat":{"x":0.5,"y":0.19,"w":0.5,"h":0.2}},{"name":"路瑶","authorId":"sec-3","seat":{"x":0.5,"y":0.39,"w":0.5,"h":0.2}}]}"#

    private func open(_ guests: String) async throws -> ShortFeedViewController {
        let harness = try DouyinHarness()
        let file = try await DouyinHarness.clip()
        clip = file
        MockURLProtocol.route("/api/v1/live/guests", 200, Data(guests.utf8))
        MockURLProtocol.route("/api/v1/play", 200, Data(#"{"sessionId":"s","source":"douyin","id":"live:1","author":"子龙","isLive":true,"isVertical":true,"streamUrl":"\#(file.absoluteString)","streamType":"progressive","liveGuestsEndpoint":"/api/v1/live/guests?session=s","danmaku":{},"actions":{}}"#.utf8))
        let card = harness.repository.card(CoreMediaCard(source: .douyin, id: "live:1", title: "百强第一", author: "子龙", authorId: "sec-host", aspect: "9:16", isLive: true, isVertical: true))
        let feed = ShortFeedViewController(items: [card], embedded: false, store: harness.store, router: harness.router)
        window = harness.show(feed)
        await waitFor("the picture", in: window, timeout: 10) { feed.view.shown(PlayerVideoView.self).first?.videoRect.isEmpty == false }
        await waitFor("the names", in: window, timeout: 10) { self.tags(in: feed).count == 2 }
        window?.layoutIfNeeded()
        return feed
    }

    private func tags(in feed: UIViewController) -> [LiveGuestTag] { feed.view.shown(LiveGuestTag.self) }
    private func frame(_ name: String, in feed: UIViewController) throws -> CGRect {
        let tag = try XCTUnwrap(tags(in: feed).first { $0.accessibilityLabel == name })
        return tag.convert(tag.bounds, to: nil)
    }

    func testEmbeddedDouyinLivePreviewsUntilExplicitEntry() async throws {
        let harness = try DouyinHarness()
        let file = try await DouyinHarness.clip()
        clip = file
        MockURLProtocol.route("/api/v1/live/guests", 200, Data(Self.seated.utf8))
        MockURLProtocol.route("/api/v1/play", 200, Data(#"{"sessionId":"preview-test","source":"douyin","id":"live:1","author":"主播","isLive":true,"isVertical":true,"streamUrl":"\#(file.absoluteString)","streamType":"progressive","liveGuestsEndpoint":"/api/v1/live/guests?session=preview-test","danmaku":{},"actions":{}}"#.utf8))
        let card = harness.repository.card(CoreMediaCard(source: .douyin, id: "live:1", title: "直播", author: "主播", aspect: "9:16", isLive: true, isVertical: true))
        let feed = ShortFeedViewController(items: [card], embedded: true, store: harness.store, router: harness.router)
        window = harness.show(feed)
        await waitFor("preview request", in: window) {
            !MockURLProtocol.captured(path: "/api/v1/play").isEmpty
        }
        let first = try XCTUnwrap(MockURLProtocol.captured(path: "/api/v1/play").first)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: first.body) as? [String: Any])
        XCTAssertEqual(body["livePreview"] as? Bool, true, "feed must request a preview")
        XCTAssertFalse(harness.store.watchHistory.contains { $0.id == card.id })
        await waitFor("preview picture", in: window, timeout: 10) { feed.view.shown(PlayerVideoView.self).first?.videoRect.isEmpty == false }
        XCTAssertTrue(MockURLProtocol.captured(path: "/api/v1/live/guests").isEmpty)
        let enter = try XCTUnwrap(feed.view.shown(UIButton.self).first { $0.accessibilityLabel == "点击进入直播间" })
        XCTAssertEqual(enter.alpha, 1)
        feed.setCleanScreen(true, showToast: false)
        XCTAssertEqual(enter.alpha, 0, "preview entry must hide in clean-screen mode")
        XCTAssertNil(enter.hitTest(CGPoint(x: enter.bounds.midX, y: enter.bounds.midY), with: nil))
        feed.setCleanScreen(false, showToast: false)
        XCTAssertEqual(enter.alpha, 1, "preview entry must return when leaving clean-screen mode")
        XCTAssertEqual(MockURLProtocol.captured(path: "/api/v1/play").count, 1)
        enter.sendActions(for: .touchUpInside)
        await waitFor("explicit room request", in: window) {
            MockURLProtocol.captured(path: "/api/v1/play").dropFirst().contains {
                let body = (try? JSONSerialization.jsonObject(with: $0.body)) as? [String: Any]
                return body?["id"] as? String == "live:1" && body?["livePreview"] as? Bool != true
            }
        }
    }

    func testEachNameIsInTheLowerRightOfItsPart() async throws {
        let feed = try await open(Self.seated)
        let video = try XCTUnwrap(feed.view.shown(PlayerVideoView.self).first)
        let picture = video.convert(video.videoRect, to: nil)
        for (name, bottom) in [("叶清清", 0.39), ("路瑶", 0.59)] {
            let at = try frame(name, in: feed)
            XCTAssertEqual(at.maxX, picture.maxX, accuracy: 1, name)
            XCTAssertEqual(at.maxY, picture.minY + picture.height * bottom, accuracy: 1, name)
        }
        if let window { await saveShot(window, "1973-ios-seats") }
    }

    func testANameOpensTheirRoom() async throws {
        let feed = try await open(Self.seated)
        try XCTUnwrap(tags(in: feed).first { $0.accessibilityLabel == "叶清清" }).sendActions(for: .touchUpInside)
        await waitFor("the other room", in: window) {
            MockURLProtocol.captured(path: "/api/v1/play").contains {
                ((try? JSONSerialization.jsonObject(with: $0.body)) as? [String: Any])?["id"] as? String == "live:2"
            }
        }
    }

    /// The names alone take touches: the picture under them stays the feed's.
    func testOnlyTheNamesTakeATouch() async throws {
        let feed = try await open(Self.seated)
        let view = try XCTUnwrap(feed.view.shown(LiveGuestsView.self).first)
        let tag = try frame("路瑶", in: feed)
        XCTAssertTrue(view.hitTest(view.convert(CGPoint(x: tag.midX, y: tag.midY), from: nil), with: nil) is LiveGuestTag)
        XCTAssertNil(view.hitTest(view.convert(CGPoint(x: tag.midX, y: tag.minY - 40), from: nil), with: nil))
    }

    /// Without a layout, or under the chat, the names are in a line; 清屏 takes them off.
    func testNamesWithoutAPlaceAreInALineAndClearScreenHidesThem() async throws {
        let feed = try await open(#"{"guests":[{"id":"live:2","name":"叶清清"},{"id":"live:3","name":"路瑶","seat":{"x":0.72,"y":0.68,"w":0.25,"h":0.2}}]}"#)
        let (first, second) = (try frame("叶清清", in: feed), try frame("路瑶", in: feed))
        XCTAssertEqual(first.minY, second.minY, accuracy: 1)
        XCTAssertEqual(first.maxX, second.minX, accuracy: 1)
        if let window { await saveShot(window, "1973-ios-row") }
        feed.setCleanScreen(true, showToast: false)
        await waitFor("清屏", in: window) { feed.view.shown(LiveGuestsView.self).first?.alpha == 0 }
    }

    /// A room of eight has its lower four over the chat, as measured in rooms on air.
    func testARoomOfEightKeepsItsLowerRow() {
        let bounds = CGRect(x: 0, y: 0, width: 390, height: 844)
        let picture = CGRect(x: 0, y: 75, width: 390, height: 693)
        let lower = CoreLiveSeat(x: 0.752, y: 0.4405, w: 0.248, h: 0.249)
        XCTAssertNotNil(LiveGuestsView.frame(of: lower, on: picture, in: bounds))
        XCTAssertNil(LiveGuestsView.frame(of: lower, on: nil, in: bounds))
    }
}

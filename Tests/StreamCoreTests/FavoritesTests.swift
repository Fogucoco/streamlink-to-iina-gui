import XCTest
@testable import StreamCore

private func twitch(_ name: String) -> Channel { Channel(.twitch, name)! }
private func kick(_ name: String) -> Channel { Channel(.kick, name)! }
private func live(_ viewers: Int?) -> ChannelInfo.Status { .live(.init(viewers: viewers, start: nil, game: nil, title: nil)) }

final class TwitchAPITests: XCTestCase {
    private func parse(_ json: String, _ names: String...) -> [ChannelInfo] { TwitchAPI.parse(Data(json.utf8), names.map(twitch)) }

    func testErrorIsNotOffline() {
        let user = #"{"user": {"displayName": "One"}, "userResultByLogin": {"__typename": "User", "stream": null}}"#
        XCTAssertEqual(parse(#"[{"errors": [{"message": "service timeout"}], "data": \#(user)}]"#, "one").map(\.status), [.unknown])
        XCTAssertEqual(parse(#"[{"errors": [], "data": \#(user)}]"#, "one").map(\.status), [.offline])
    }

    func testStatuses() {
        let infos = parse(#"""
        [{"data": {"user": {"displayName": "One", "profileImageURL": "https://a.b/1.png"}, "userResultByLogin": {"__typename": "User",
            "stream": {"createdAt": "2026-12-31T17:45:55Z", "viewersCount": 499, "title": " A\nB ", "game": {"displayName": "Always On"}}}}},
         {"data": {"user": {"displayName": "Two"}, "userResultByLogin": {"__typename": "User", "stream": null}}},
         {"data": {"user": {"displayName": "Three"}, "userResultByLogin": {"__typename": "UserDoesNotExist", "reason": "TOS_INDEFINITE"}}},
         {"data": {"user": null, "userResultByLogin": {"__typename": "UserDoesNotExist", "reason": "TOS_TEMPORARY"}}},
         {"data": {"user": null, "userResultByLogin": {"__typename": "UserDoesNotExist", "reason": "UNKNOWN"}}},
         {"data": {"user": null, "userResultByLogin": {"__typename": "UserDoesNotExist", "reason": "SOMETHING_ELSE"}}},
         {"data": {"user": null, "userResultByLogin": null}},
         {"errors": [{"message": "service timeout"}]}]
        """#, "a", "b", "c", "d", "e", "f", "g", "h")
        let start = Date(timeIntervalSince1970: 1_798_739_155)
        XCTAssertEqual(infos.map(\.status), [
            .live(.init(viewers: 499, start: start, game: "Always On", title: "A B")), .offline, .banned(permanently: true),
            .banned(permanently: false), .missing, .unavailable, .unknown, .unknown])
        XCTAssertEqual(infos.map(\.name), ["One", "Two", "Three", nil, nil, nil, nil, nil])
        XCTAssertEqual(infos[0].avatar?.absoluteString, "https://a.b/1.png")
    }

    func testRequest() throws {
        let body = try XCTUnwrap(TwitchAPI.request([twitch("a"), twitch("b_1")]).httpBody)
        let queries = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [[String: Any]])
        XCTAssertEqual(queries.map { ($0["variables"] as? [String: String])?["name"] }, ["a", "b_1"])
    }

    func testErrorsAreNotOffline() {
        for reply in ["", "<html>", "{}", "[]", #"{"errors": [{"message": "x"}]}"#,
                      #"[{"data": {"userResultByLogin": {"__typename": "User"}}}]"#] {
            XCTAssertEqual(parse(reply, "a").map(\.status), [.unknown], reply)
        }
    }
}

final class KickAPITests: XCTestCase {
    private func parse(_ json: String, code: Int = 200) -> (info: ChannelInfo, stream: Int?) {
        KickAPI.parse(Data(json.utf8), code: code, kick("a"))
    }

    func testLive() {
        let result = parse(#"""
        {"slug": "a", "is_banned": false, "user": {"username": "A_b", "profile_pic": "https://a.b/1.webp"},
         "livestream": {"id": 7, "is_live": true, "viewer_count": 3947, "start_time": "2027-01-02 06:27:21",
                        "session_title": "T", "categories": [{"name": "Just Chatting"}]}}
        """#)
        XCTAssertEqual(result.stream, 7)
        XCTAssertEqual(result.info, ChannelInfo(
            channel: kick("a"), name: "A_b", avatar: URL(string: "https://a.b/1.webp"),
            status: .live(.init(viewers: 3947, start: Date(timeIntervalSince1970: 1_798_871_241), game: "Just Chatting", title: "T"))))
    }

    func testOtherStatuses() {
        XCTAssertEqual(parse(#"{"slug": "a", "is_banned": false, "livestream": null}"#).info.status, .offline)
        XCTAssertEqual(parse(#"{"slug": "a", "is_banned": true, "livestream": null}"#).info.status, .banned(permanently: false))
        XCTAssertEqual(parse(#"{"message": "Channel not found."}"#, code: 404).info.status, .missing)
        XCTAssertEqual(parse("<html>", code: 403).info.status, .unknown)
        XCTAssertEqual(parse("<html>").info.status, .unknown)
    }

    func testViewers() {
        let reply = #"[{"livestream_id": 1, "viewers": 5, "show_view_count": true}, {"livestream_id": 2, "viewers": 6, "show_view_count": false}]"#
        let viewers = KickAPI.parseViewers(Data(reply.utf8))
        XCTAssertEqual(viewers.count, 2)
        XCTAssertEqual(viewers[1], .some(.some(5)))
        XCTAssertEqual(viewers[2], .some(.none))
    }
}

/// Answers requests by a part of their address and counts them.
private actor FakeSites {
    var replies: [String: (String, Int)]
    private(set) var requests: [String] = []
    init(_ replies: [String: (String, Int)]) { self.replies = replies }

    nonisolated var fetch: ChannelChecker.Fetch { { try await self.answer($0) } }
    func set(_ part: String, _ reply: (String, Int)) { replies[part] = reply }
    func answer(_ request: URLRequest) throws -> (Data, Int) {
        let url = request.url!.absoluteString
        requests.append(url)
        guard let (text, code) = replies.first(where: { url.hasSuffix($0.key) })?.value else { throw URLError(.timedOut) }
        return (Data(text.utf8), code)
    }
}

final class ChannelCheckerTests: XCTestCase {
    private let offlineTwitch = (#"[{"data": {"userResultByLogin": {"__typename": "User", "stream": null}}}]"#, 200)
    private let offlineKick = (#"{"slug": "a", "livestream": null}"#, 200)
    private let missing = (#"{"message": "Channel not found."}"#, 404)

    private func liveKick(_ id: Int) -> (String, Int) {
        (#"{"slug": "a", "livestream": {"id": \#(id), "is_live": true, "viewer_count": 9}}"#, 200)
    }

    func testOneSiteDoesNotAffectTheOther() async {
        let sites = FakeSites(["/gql": offlineTwitch])
        let infos = await ChannelChecker(fetch: sites.fetch).check([twitch("a"), kick("a")])
        XCTAssertEqual(infos[twitch("a")]?.status, .offline)
        XCTAssertEqual(infos[kick("a")]?.status, .unknown)
    }

    func testHiddenViewers() async {
        let sites = FakeSites(["/a": liveKick(1), "/b": liveKick(2), "=2": ("", 500), "=1": ("", 500)])
        let checker = ChannelChecker { request in
            if request.url!.path == "/current-viewers" {
                return (Data(#"[{"livestream_id": 1, "viewers": 8, "show_view_count": false}, {"livestream_id": 2, "viewers": 7, "show_view_count": true}]"#.utf8), 200)
            }
            return try await sites.answer(request)
        }
        let infos = await checker.check([kick("a"), kick("b")])
        XCTAssertEqual(infos[kick("a")]?.status, live(nil))
        XCTAssertEqual(infos[kick("b")]?.status, live(7))
        let without = await ChannelChecker(fetch: sites.fetch).check([kick("a")])
        XCTAssertEqual(without[kick("a")]?.status, live(9), "the channel's own number is used if the second request fails")
    }

    func testManyChannels() async {
        let sites = FakeSites(["/gql": ("{}", 200)])
        let names = (0..<45).map { "n\($0)" }
        let infos = await ChannelChecker(fetch: sites.fetch).check(names.map(twitch) + names.map(kick))
        XCTAssertEqual(infos.count, 90)
        let requests = await sites.requests
        XCTAssertEqual(requests.filter { $0.hasSuffix("/gql") }.count, 2)
        XCTAssertEqual(requests.count, 47)
    }

    func testRateLimitPausesOneSite() async {
        final class Clock: @unchecked Sendable { var now = Date(timeIntervalSince1970: 0) }
        let clock = Clock()
        let sites = FakeSites(["/gql": offlineTwitch, "/a": ("", 429)])
        let checker = ChannelChecker(fetch: sites.fetch, now: { clock.now })
        var infos = await checker.check([kick("a")])
        XCTAssertEqual(infos[kick("a")]?.status, .unknown)
        await sites.set("/a", offlineKick)
        clock.now += 119
        infos = await checker.check([kick("a"), twitch("a")])
        XCTAssertEqual(infos[kick("a")]?.status, .unknown)
        XCTAssertEqual(infos[twitch("a")]?.status, .offline)
        let count = await sites.requests.count
        XCTAssertEqual(count, 2)
        clock.now += 2
        infos = await checker.check([kick("a")])
        XCTAssertEqual(infos[kick("a")]?.status, .offline)
    }

    func testFindName() async {
        let sites = FakeSites(["/gql": offlineTwitch, "/some_name": missing, "/some-name": offlineKick, "/a": offlineKick, "/long-name": offlineKick])
        let checker = ChannelChecker(fetch: sites.fetch)
        let both = await checker.find("a")
        XCTAssertEqual(both.favorite, .choose([ChannelInfo(channel: twitch("a"), status: .offline), ChannelInfo(channel: kick("a"), status: .offline)]))
        let dashed = await checker.find("some_name")
        XCTAssertEqual(dashed.kick?.channel, kick("some-name"))
        let kickOnly = await checker.find("long-name")
        XCTAssertNil(kickOnly.twitch)
        XCTAssertEqual(kickOnly.favorite, .take(ChannelInfo(channel: kick("long-name"), status: .offline)))
        let silent = await checker.find("zzz")
        XCTAssertEqual(silent.silent.map(\.channel), [kick("zzz")])
    }
}

final class NameSearchTests: XCTestCase {
    private func search(_ t: ChannelInfo.Status?, _ k: ChannelInfo.Status?) -> NameSearch {
        NameSearch(name: "a", twitch: t.map { ChannelInfo(channel: twitch("a"), status: $0) },
                   kick: k.map { ChannelInfo(channel: kick("a"), status: $0) })
    }

    func testFavorite() {
        func info(_ channel: Channel, _ status: ChannelInfo.Status) -> ChannelInfo { ChannelInfo(channel: channel, status: status) }
        XCTAssertEqual(search(.offline, .missing).favorite, .take(info(twitch("a"), .offline)))
        XCTAssertEqual(search(.missing, .banned(permanently: false)).favorite, .take(info(kick("a"), .banned(permanently: false))))
        XCTAssertEqual(search(live(1), .offline).favorite, .choose([info(twitch("a"), live(1)), info(kick("a"), .offline)]))
        XCTAssertEqual(search(.missing, .missing).favorite, .notFound)
        XCTAssertEqual(search(nil, .missing).favorite, .notFound)
        XCTAssertEqual(search(.offline, .unknown).favorite, .chooseBlindly([info(twitch("a"), .offline), info(kick("a"), .unknown)]))
        XCTAssertEqual(search(.missing, .unknown).favorite, .chooseBlindly([info(kick("a"), .unknown)]))
    }
}

final class OpeningTests: XCTestCase {
    private func search(_ t: ChannelInfo.Status, _ k: ChannelInfo.Status) -> NameSearch {
        NameSearch(name: "a", twitch: ChannelInfo(channel: twitch("a"), status: t), kick: ChannelInfo(channel: kick("a"), status: k))
    }

    func testOpensWhereTheChannelIsLive() {
        XCTAssertEqual(search(live(1), .offline).opening, .take(ChannelInfo(channel: twitch("a"), status: live(1))))
        XCTAssertEqual(search(.missing, live(nil)).opening, .take(ChannelInfo(channel: kick("a"), status: live(nil))))
        XCTAssertEqual(search(.offline, .banned(permanently: false)).opening, .notFound)
        guard case .choose(let both) = search(live(1), live(2)).opening else { return XCTFail() }
        XCTAssertEqual(both.count, 2)
    }

    func testDoesNotGuessWithoutAnAnswer() {
        guard case .chooseBlindly(let sites) = search(live(1), .unknown).opening else { return XCTFail() }
        XCTAssertEqual(sites.map(\.channel), [twitch("a"), kick("a")])
    }

    func testSummary() {
        XCTAssertEqual(search(.offline, .missing).summary, "Twitch: offline\nKick: doesn’t exist")
    }
}

final class FavoritesTests: XCTestCase {
    private let suite = "s2i-favorites-test"
    private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }
    override func setUp() { UserDefaults.standard.removePersistentDomain(forName: suite) }
    override func tearDown() { UserDefaults.standard.removePersistentDomain(forName: suite) }

    func testStorage() {
        var favorites = Favorites(defaults)
        favorites.add(Favorite(channel: twitch("a"), name: "A"))
        favorites.add(Favorite(channel: kick("a")))
        favorites.add(Favorite(channel: twitch("a")))
        XCTAssertEqual(favorites.all.map(\.channel), [twitch("a"), kick("a")])
        favorites.update([kick("a"): ChannelInfo(channel: kick("a"), name: "Aa", avatar: URL(string: "https://a.b/c"), status: .offline)])
        favorites.update([kick("a"): ChannelInfo(channel: kick("a"), status: .unknown)])
        XCTAssertEqual(Favorites(defaults).all, [Favorite(channel: twitch("a"), name: "A"),
                                                 Favorite(channel: kick("a"), name: "Aa", avatar: URL(string: "https://a.b/c"))])
        favorites.remove(twitch("a"))
        XCTAssertEqual(Favorites(defaults).all.map(\.channel), [kick("a")])
    }

    func testOrder() {
        var favorites = Favorites(defaults)
        let statuses: [(String, ChannelInfo.Status)] = [
            ("gone", .missing), ("ban", .banned(permanently: true)), ("silent", .unknown), ("off2", .offline), ("off1", .offline),
            ("hidden", live(nil)), ("small", live(5)), ("big", live(500))]
        var infos: [Channel: ChannelInfo] = [:]
        for (name, status) in statuses {
            favorites.add(Favorite(channel: twitch(name)))
            infos[twitch(name)] = ChannelInfo(channel: twitch(name), status: status)
        }
        var launches = Launches(defaults)
        XCTAssertEqual(favorites.sorted(infos, launches: launches).map(\.name),
                       ["big", "small", "hidden", "off2", "off1", "silent", "ban", "gone"], "equal ones as they were added")
        for name in ["off1", "small", "small", "gone"] { launches.add(twitch(name)) }
        XCTAssertEqual(favorites.sorted(infos, launches: launches).map(\.name),
                       ["big", "small", "hidden", "off1", "off2", "silent", "ban", "gone"], "launches count only within a group")
    }

    func testLaunches() {
        let now = Date(), day: TimeInterval = 24 * 3600
        var launches = Launches(defaults)
        launches.add(twitch("a"), at: now - 31 * day)
        launches.add(twitch("a"), at: now - 29 * day)
        launches.add(kick("a"), at: now)
        XCTAssertEqual([twitch("a"), kick("a"), twitch("b")].map { launches.count($0, at: now) }, [1, 1, 0])
        XCTAssertEqual(Launches(defaults).count(twitch("a"), at: now), 1, "kept between launches of the app")
        XCTAssertEqual(launches.count(twitch("a"), at: now + 2 * day), 0, "old ones stop counting by themselves")
        launches.reset()
        XCTAssertEqual(Launches(defaults).count(kick("a"), at: now), 0)
    }

    func testTexts() {
        defer { Language.current = .en }
        func text(_ minutes: Int) -> String? {
            ChannelInfo.Live(viewers: 12480, start: Date(timeIntervalSince1970: 0), game: nil, title: nil)
                .duration(at: Date(timeIntervalSince1970: Double(minutes) * 60))
        }
        Language.current = .en
        XCTAssertEqual([text(8), text(192), text(1505), text(-5)], ["8 min", "3 h 12 min", "1 d 1 h", "0 min"])
        let live = ChannelInfo.Live(viewers: 12480, start: nil, game: nil, title: nil)
        XCTAssertEqual(live.viewersText, "12,480")
        XCTAssertNil(live.duration(at: Date()))
        Language.current = .ru
        XCTAssertEqual(text(192), "3 ч 12 мин")
        XCTAssertEqual(live.viewersText, "12\u{a0}480")
    }
}

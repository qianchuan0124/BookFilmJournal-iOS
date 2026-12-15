import XCTest
@testable import BookFilmJournal_iOS

final class Top250StoreTests: XCTestCase {
    private func makeTempCacheURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("Top250StoreTests-\(UUID().uuidString)")
            .appendingPathComponent("top250.json")
    }

    func testCacheItemsLoadSortedWithRatingAndURL() throws {
        let url = makeTempCacheURL()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let object: [String: Any] = [
            "version": 3,
            "movie": ["1292052": 1, "1291546": 2],
            "book": ["1007305": 1],
            "movie_items": [
                ["rank": 2, "id": "1291546", "title": "霸王别姬", "rating": 9.6, "url": "https://movie.douban.com/subject/1291546/"],
                ["rank": 1, "id": "1292052", "title": "肖申克的救赎", "rating": 9.7, "url": "https://movie.douban.com/subject/1292052/"],
            ],
            "book_items": [
                ["rank": 1, "id": "1007305", "title": "红楼梦", "rating": 9.7, "url": "https://book.douban.com/subject/1007305/"],
            ],
            "fetched_at": "2026-12-15 10:00:00",
        ]
        let data = try JSONSerialization.data(withJSONObject: object)
        try data.write(to: url)

        let store = Top250Store(cacheURL: url)
        let movies = store.items(media: .movie)
        XCTAssertEqual(movies.map(\.rank), [1, 2])
        XCTAssertEqual(movies.map(\.title), ["肖申克的救赎", "霸王别姬"])
        XCTAssertEqual(movies.first?.rating, 9.7)
        XCTAssertEqual(movies.first?.url, "https://movie.douban.com/subject/1292052/")
        XCTAssertEqual(store.rank(media: .movie, subjectID: "1291546"), 2)
        XCTAssertEqual(store.items(media: .book).first?.title, "红楼梦")
    }

    func testFailedRefreshDoesNotMarkStaleCacheFresh() async throws {
        let url = makeTempCacheURL()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer {
            Top250StubURLProtocol.responseData = nil
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        }
        let staleStamp = "2020-01-01 00:00:00"
        let object: [String: Any] = [
            "version": 3,
            "movie": ["1292052": 1],
            "book": ["1007305": 1],
            "movie_items": [["rank": 1, "id": "1292052", "title": "肖申克的救赎", "rating": 9.7, "url": "https://movie.douban.com/subject/1292052/"]],
            "book_items": [["rank": 1, "id": "1007305", "title": "红楼梦", "rating": 9.7, "url": "https://book.douban.com/subject/1007305/"]],
            "fetched_at": staleStamp,
        ]
        try JSONSerialization.data(withJSONObject: object).write(to: url)

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Top250StubURLProtocol.self]
        Top250StubURLProtocol.statusCode = 200
        Top250StubURLProtocol.responseData = try JSONSerialization.data(withJSONObject: ["subject_collection_items": []])
        let store = Top250Store(cacheURL: url, session: URLSession(configuration: configuration))

        await store.refreshIfNeeded()

        let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        XCTAssertEqual(saved?["fetched_at"] as? String, staleStamp)
        XCTAssertEqual(store.items(media: .movie).first?.title, "肖申克的救赎")
    }

    func testLegacyCacheKeepsRankAndLeavesItemsEmpty() throws {
        let url = makeTempCacheURL()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let object: [String: Any] = [
            "movie": ["1292052": 1],
            "book": ["1007305": 1],
            "fetched_at": "2026-12-15 10:00:00",
        ]
        let data = try JSONSerialization.data(withJSONObject: object)
        try data.write(to: url)

        let store = Top250Store(cacheURL: url)
        XCTAssertEqual(store.rank(media: .movie, subjectID: "1292052"), 1)
        XCTAssertEqual(store.rank(media: .book, subjectID: "1007305"), 1)
        XCTAssertTrue(store.items(media: .movie).isEmpty)
        XCTAssertTrue(store.items(media: .book).isEmpty)
    }
}

private final class Top250StubURLProtocol: URLProtocol {
    static var responseData: Data?
    static var statusCode = 200

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let response = HTTPURLResponse(
            url: request.url ?? URL(string: "https://example.com")!,
            statusCode: Self.statusCode,
            httpVersion: nil,
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if let data = Self.responseData {
            client?.urlProtocol(self, didLoad: data)
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

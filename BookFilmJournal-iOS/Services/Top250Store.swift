import Foundation
import Observation
import SwiftUI

struct Top250Entry: Identifiable, Equatable, Hashable {
    let rank: Int
    let subjectID: String
    let title: String
    let rating: Double
    let url: String

    var id: String { "\(rank)-\(subjectID)" }
}

@Observable
final class Top250Store {
    private(set) var movieRanks: [String: Int] = [:]
    private(set) var bookRanks: [String: Int] = [:]
    private(set) var movieItems: [Top250Entry] = []
    private(set) var bookItems: [Top250Entry] = []
    private(set) var isRefreshing = false
    private var loaded = false
    private let cacheURL: URL?
    private let session: URLSession

    private static let defaultSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        return URLSession(configuration: configuration)
    }()

    init(cacheURL: URL? = nil, session: URLSession? = nil) {
        self.cacheURL = cacheURL ?? Self.defaultCacheURL
        self.session = session ?? Self.defaultSession
        loadCacheIfNeeded()
    }

    private static var defaultCacheURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("BookFilmJournal", isDirectory: true)
            .appendingPathComponent("top250.json")
    }

    func rank(media: MediaType, subjectID: String) -> Int {
        let key = subjectID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return 0 }
        return (media == .book ? bookRanks : movieRanks)[key] ?? 0
    }

    func isTop250(media: MediaType, subjectID: String) -> Bool {
        rank(media: media, subjectID: subjectID) > 0
    }

    func items(media: MediaType) -> [Top250Entry] {
        let source = media == .book ? bookItems : movieItems
        return source.sorted { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            return lhs.subjectID < rhs.subjectID
        }
    }

    func refreshIfNeeded() async {
        loadCacheIfNeeded()
        guard !isRefreshing else { return }
        guard movieItems.isEmpty || bookItems.isEmpty || movieRanks.isEmpty || bookRanks.isEmpty || cacheIsStale else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        var cache = readCache()
        var updated = false
        let movie = await fetchCollection(media: .movie)
        if movie.items.count >= 200 {
            cache.movieRanks = movie.ranks
            cache.movieRatings = movie.ratings
            cache.movieItems = movie.items
            updated = true
        }
        let book = await fetchCollection(media: .book)
        if book.items.count >= 200 {
            cache.bookRanks = book.ranks
            cache.bookRatings = book.ratings
            cache.bookItems = book.items
            updated = true
        }
        guard updated, !cache.movieItems.isEmpty || !cache.bookItems.isEmpty else { return }

        cache.fetchedAt = Self.stampFormatter.string(from: Date())
        movieRanks = cache.movieRanks
        bookRanks = cache.bookRanks
        movieItems = cache.movieItems
        bookItems = cache.bookItems
        writeCache(cache)
    }

    private var cacheIsStale: Bool {
        guard let url = cacheURL,
              let cache = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: cache) as? [String: Any] else { return true }
        if (object["version"] as? Int ?? 0) < 3 { return true }
        guard let stamp = object["fetched_at"] as? String,
              let date = Self.stampFormatter.date(from: stamp) else { return true }
        return Date().timeIntervalSince(date) > 7 * 24 * 3600
    }

    private func loadCacheIfNeeded() {
        guard !loaded else { return }
        loaded = true
        let cache = readCache()
        movieRanks = cache.movieRanks
        bookRanks = cache.bookRanks
        movieItems = cache.movieItems
        bookItems = cache.bookItems
    }

    private func readCache() -> Cache {
        guard let url = cacheURL,
              let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return Cache()
        }
        func ranks(_ key: String) -> [String: Int] {
            guard let raw = object[key] as? [String: Any] else { return [:] }
            return raw.compactMapValues { ($0 as? NSNumber)?.intValue }
        }
        func ratings(_ key: String) -> [String: Double] {
            guard let raw = object[key] as? [String: Any] else { return [:] }
            return raw.compactMapValues { ($0 as? NSNumber)?.doubleValue }
        }
        return Cache(
            movieRanks: ranks("movie"),
            bookRanks: ranks("book"),
            movieRatings: ratings("movie_ratings"),
            bookRatings: ratings("book_ratings"),
            movieItems: Self.parseItems(object["movie_items"]),
            bookItems: Self.parseItems(object["book_items"]),
            fetchedAt: object["fetched_at"] as? String
        )
    }

    private func writeCache(_ cache: Cache) {
        guard let url = cacheURL else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let object: [String: Any] = [
            "version": 3,
            "movie": cache.movieRanks,
            "book": cache.bookRanks,
            "movie_ratings": cache.movieRatings,
            "book_ratings": cache.bookRatings,
            "movie_items": Self.encodeItems(cache.movieItems),
            "book_items": Self.encodeItems(cache.bookItems),
            "fetched_at": cache.fetchedAt ?? "",
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return }
        try? data.write(to: url, options: .atomic)
    }

    private static func parseItems(_ raw: Any?) -> [Top250Entry] {
        guard let rows = raw as? [[String: Any]] else { return [] }
        return rows.compactMap { row in
            guard let rank = (row["rank"] as? NSNumber)?.intValue, rank > 0,
                  let subjectID = string(row["id"]), !subjectID.isEmpty else { return nil }
            let title = string(row["title"]) ?? ""
            let rating = (row["rating"] as? NSNumber)?.doubleValue ?? 0
            let url = string(row["url"]) ?? ""
            return Top250Entry(rank: rank, subjectID: subjectID, title: title, rating: max(0, rating), url: url)
        }
    }

    private static func encodeItems(_ items: [Top250Entry]) -> [[String: Any]] {
        items.map {
            [
                "rank": $0.rank,
                "id": $0.subjectID,
                "title": $0.title,
                "rating": $0.rating,
                "url": $0.url,
            ]
        }
    }

    private static func string(_ value: Any?) -> String? {
        if let value = value as? String { return value.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let value = value as? NSNumber { return value.stringValue }
        return nil
    }

    private struct CollectionResult {
        var ranks: [String: Int] = [:]
        var ratings: [String: Double] = [:]
        var items: [Top250Entry] = []
    }

    private func fetchCollection(media: MediaType) async -> CollectionResult {
        let path = media == .book ? "book_top250" : "movie_top250"
        var result = CollectionResult()
        for start in stride(from: 0, to: 250, by: 50) {
            if Task.isCancelled { break }
            guard let url = URL(string: "https://m.douban.com/rexxar/api/v2/subject_collection/\(path)/items?start=\(start)&count=50&for_mobile=1") else { break }
            var request = URLRequest(url: url)
            request.timeoutInterval = 15
            request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
            request.setValue("https://m.douban.com/subject_collection/\(path)", forHTTPHeaderField: "Referer")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            var retried = false
            while true {
                guard let (data, response) = try? await session.data(for: request),
                      let http = response as? HTTPURLResponse else {
                    return result
                }
                if http.statusCode == 403 || http.statusCode == 418 || http.statusCode == 429 {
                    if retried { return result }
                    retried = true
                    do {
                        try await Task.sleep(nanoseconds: 20_000_000_000)
                    } catch {
                        return result
                    }
                    continue
                }
                guard (200..<300).contains(http.statusCode),
                      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let items = object["subject_collection_items"] as? [[String: Any]] else {
                    return result
                }
                if items.isEmpty { return result }
                for (offset, item) in items.enumerated() {
                    let subjectID = Self.string(item["id"]) ?? ""
                    guard !subjectID.isEmpty, subjectID != "0" else { continue }
                    let rank = start + offset + 1
                    let title = Self.string(item["title"]) ?? ""
                    let rating = Self.ratingValue(item["rating"])
                    let webURL = Self.string(item["url"])
                        ?? "https://\(media == .book ? "book" : "movie").douban.com/subject/\(subjectID)/"
                    result.ranks[subjectID] = rank
                    if rating > 0 { result.ratings[subjectID] = rating }
                    result.items.append(Top250Entry(
                        rank: rank,
                        subjectID: subjectID,
                        title: title,
                        rating: rating,
                        url: webURL
                    ))
                }
                break
            }
            if Task.isCancelled { break }
            do {
                try await Task.sleep(nanoseconds: 600_000_000)
            } catch {
                break
            }
        }
        return result
    }

    private static func ratingValue(_ raw: Any?) -> Double {
        if let dictionary = raw as? [String: Any] {
            return max(0, (dictionary["value"] as? NSNumber)?.doubleValue ?? 0)
        }
        return max(0, (raw as? NSNumber)?.doubleValue ?? 0)
    }

    private struct Cache {
        var movieRanks: [String: Int] = [:]
        var bookRanks: [String: Int] = [:]
        var movieRatings: [String: Double] = [:]
        var bookRatings: [String: Double] = [:]
        var movieItems: [Top250Entry] = []
        var bookItems: [Top250Entry] = []
        var fetchedAt: String?
    }

    private static let stampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()
}

struct Top250Badge: View {
    var rank: Int? = nil
    var body: some View {
        Text(rank.map { "TOP250 #\($0)" } ?? "TOP250")
            .font(.system(size: 8.5, weight: .bold))
            .foregroundStyle(Theme.goldDeep)
            .padding(.horizontal, 5)
            .frame(height: 16)
            .background(Theme.goldSoft)
            .overlay(Capsule().stroke(Theme.goldBorder, lineWidth: 1))
            .clipShape(Capsule())
    }
}

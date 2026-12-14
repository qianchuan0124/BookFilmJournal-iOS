import Foundation
import Observation
import SwiftUI

@Observable
final class Top250Store {
    private(set) var movieRanks: [String: Int] = [:]
    private(set) var bookRanks: [String: Int] = [:]
    private var loaded = false
    private var isRefreshing = false

    init() {
        loadCacheIfNeeded()
    }

    private var cacheURL: URL? {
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

    func refreshIfNeeded() async {
        loadCacheIfNeeded()
        guard !isRefreshing else { return }
        guard movieRanks.isEmpty || bookRanks.isEmpty || cacheIsStale else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        var cache = readCache()
        let movie = await fetchCollection(media: .movie)
        if movie.count >= 200 || movie.count > cache.movie.count { cache.movie = movie }
        let book = await fetchCollection(media: .book)
        if book.count >= 200 || book.count > cache.book.count { cache.book = book }
        guard !cache.movie.isEmpty || !cache.book.isEmpty else { return }

        cache.fetchedAt = Self.stampFormatter.string(from: Date())
        movieRanks = cache.movie
        bookRanks = cache.book
        writeCache(cache)
    }

    private var cacheIsStale: Bool {
        guard let cache = cacheURL.flatMap({ try? Data(contentsOf: $0) }),
              let object = try? JSONSerialization.jsonObject(with: cache) as? [String: Any],
              let stamp = object["fetched_at"] as? String,
              let date = Self.stampFormatter.date(from: stamp) else { return true }
        return Date().timeIntervalSince(date) > 7 * 24 * 3600
    }

    private func loadCacheIfNeeded() {
        guard !loaded else { return }
        loaded = true
        let cache = readCache()
        movieRanks = cache.movie
        bookRanks = cache.book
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
        return Cache(movie: ranks("movie"), book: ranks("book"), fetchedAt: object["fetched_at"] as? String)
    }

    private func writeCache(_ cache: Cache) {
        guard let url = cacheURL else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let object: [String: Any] = [
            "movie": cache.movie,
            "book": cache.book,
            "fetched_at": cache.fetchedAt ?? "",
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return }
        try? data.write(to: url, options: .atomic)
    }

    private func fetchCollection(media: MediaType) async -> [String: Int] {
        let path = media == .book ? "book_top250" : "movie_top250"
        var ranks: [String: Int] = [:]
        for start in stride(from: 0, to: 250, by: 50) {
            guard let url = URL(string: "https://m.douban.com/rexxar/api/v2/subject_collection/\(path)/items?start=\(start)&count=50&for_mobile=1") else { break }
            var request = URLRequest(url: url)
            request.timeoutInterval = 15
            request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
            request.setValue("https://m.douban.com/subject_collection/\(path)", forHTTPHeaderField: "Referer")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            var retried = false
            while true {
                guard let (data, response) = try? await URLSession.shared.data(for: request),
                      let http = response as? HTTPURLResponse else {
                    return ranks
                }
                if http.statusCode == 403 || http.statusCode == 418 || http.statusCode == 429 {
                    if retried { return ranks }
                    retried = true
                    try? await Task.sleep(nanoseconds: 20_000_000_000)
                    continue
                }
                guard (200..<300).contains(http.statusCode),
                      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let items = object["subject_collection_items"] as? [[String: Any]] else {
                    return ranks
                }
                if items.isEmpty { return ranks }
                for (offset, item) in items.enumerated() {
                    let id = String(describing: item["id"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !id.isEmpty, id != "0" { ranks[id] = start + offset + 1 }
                }
                break
            }
            try? await Task.sleep(nanoseconds: 600_000_000)
        }
        return ranks
    }

    private struct Cache {
        var movie: [String: Int] = [:]
        var book: [String: Int] = [:]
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

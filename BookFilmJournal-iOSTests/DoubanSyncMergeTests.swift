import XCTest
@testable import BookFilmJournal_iOS

@MainActor
final class DoubanSyncMergeTests: XCTestCase {
    func testWishTransitionsToDoneAndUnhidesShadowRecord() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sync-merge-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = LibraryStore(directory: dir)
        let wish = MediaRecord(
            mediaType: .movie,
            status: .wish,
            title: "钢铁侠",
            subjectID: "1432146",
            doubanURL: "https://movie.douban.com/subject/1432146/",
            art: .bookCream,
            markedDate: Date(timeIntervalSince1970: 1_700_000_000),
            effectiveDate: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let hiddenDone = MediaRecord(
            mediaType: .movie,
            status: .done,
            title: "钢铁侠",
            subjectID: "1432146",
            doubanURL: "https://movie.douban.com/subject/1432146/",
            art: .bookCream,
            markedDate: Date(timeIntervalSince1970: 1_700_000_000),
            effectiveDate: Date(timeIntervalSince1970: 1_700_000_000),
            isHidden: true
        )
        store.records = [wish, hiddenDone]

        let remoteDone = DoubanSyncService.RemoteRecord(
            media: .movie,
            status: .done,
            subjectID: "1432146",
            title: "钢铁侠",
            url: "https://movie.douban.com/subject/1432146/",
            rating: 5,
            date: Date(timeIntervalSince1970: 1_710_000_000),
            comment: "经典",
            intro: "2008 / 美国",
            coverURL: nil,
            releaseDate: "2008-04-30",
            durationMinutes: 126,
            pages: nil,
            wordCount: nil,
            year: "2008"
        )

        DoubanSyncService.merge(
            remote: [remoteDone],
            mode: .incrementalSync,
            scopes: [.movieDone],
            store: store
        )

        let activeWish = store.activeRecords(media: .movie, status: .wish)
        let activeDone = store.activeRecords(media: .movie, status: .done)
        XCTAssertTrue(activeWish.isEmpty)
        XCTAssertEqual(activeDone.count, 1)
        XCTAssertEqual(activeDone.first?.rating, 5)
        XCTAssertEqual(activeDone.first?.comment, "经典")
        XCTAssertNotEqual(activeDone.first?.isHidden, true)
    }
}

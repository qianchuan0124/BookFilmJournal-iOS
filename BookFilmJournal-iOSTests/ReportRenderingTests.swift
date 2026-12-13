import XCTest
import UIKit
@testable import BookFilmJournal_iOS

@MainActor
final class ReportRenderingTests: XCTestCase {
    private var directory: URL!
    private var oldAvatarURL: String?

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BookFilmJournal-ReportTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        oldAvatarURL = UserDefaults.standard.string(forKey: "bookfilm.doubanAvatarURL")
        UserDefaults.standard.removeObject(forKey: "bookfilm.doubanAvatarURL")
    }

    override func tearDownWithError() throws {
        if let oldAvatarURL {
            UserDefaults.standard.set(oldAvatarURL, forKey: "bookfilm.doubanAvatarURL")
        } else {
            UserDefaults.standard.removeObject(forKey: "bookfilm.doubanAvatarURL")
        }
        let query = Self.query
        UserDefaults.standard.removeObject(forKey: "bookfilm.report.format.\(NativeReportRenderer.fileName(for: query))")
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
        directory = nil
        try super.tearDownWithError()
    }

    private static let query = ReportQuery(
        mediaType: .movie,
        scope: .year,
        year: 2026,
        month: 12,
        startDate: Date(timeIntervalSince1970: 1_797_000_000),
        endDate: Date(timeIntervalSince1970: 1_797_100_000),
        darkTheme: true
    )

    private var records: [MediaRecord] {
        [
            MediaRecord(
                mediaType: .movie,
                status: .done,
                title: "测试电影",
                subjectID: "report-subject",
                art: .war,
                markedDate: Date(timeIntervalSince1970: 1_797_000_000),
                effectiveDate: Date(timeIntervalSince1970: 1_797_000_000),
                rating: 5,
                durationMinutes: 120
            )
        ]
    }

    func testRenderAndSavePNG() async throws {
        let rendered = await NativeReportRenderer.render(query: Self.query, records: records, scale: 1)
        let image = try XCTUnwrap(rendered)
        XCTAssertGreaterThan(image.size.width, 0)
        XCTAssertGreaterThan(image.size.height, 0)
        XCTAssertEqual(image.scale, 1, accuracy: 0.01)

        let url = try XCTUnwrap(
            NativeReportRenderer.savePNG(image, query: Self.query, directory: directory)
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(url.lastPathComponent, NativeReportRenderer.fileName(for: Self.query))
        XCTAssertGreaterThan(try Data(contentsOf: url).count, 0)
    }

    func testReportSharePayloadUsesSavedFileURL() throws {
        let url = directory.appendingPathComponent("share-test.png")
        let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        try XCTUnwrap(image.pngData()).write(to: url)
        let items = ReportSharePayload.items(for: url)

        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first as? URL, url)
        XCTAssertNotNil(UIActivityViewController(activityItems: items, applicationActivities: nil))
    }

    func testPosterWallSmallGridFallback() {
        let layout = PosterWallLayout.build(ratings: [5, 4, 4, 3, 3], targetWidth: 358)
        XCTAssertEqual(layout.slots.count, 5)
        XCTAssertEqual(Set(layout.slots.map(\.itemIndex)).count, 5)
        XCTAssertEqual(layout.slots.last?.role, .hero)
        XCTAssertEqual(layout.slots.last?.itemIndex, 0)
        XCTAssertTrue(layout.slots.allSatisfy { $0.rowSpan == 1 && $0.colSpan == 1 })
    }

    func testPosterWallMediumUsesCenteredHero2x2() {
        let ratings = [5, 5, 4, 4, 4, 3, 3, 3, 2, 2]
        let layout = PosterWallLayout.build(ratings: ratings, targetWidth: 358)
        let heroes = layout.slots.filter { $0.role == .hero }
        XCTAssertEqual(heroes.count, 1)
        XCTAssertEqual(heroes.first?.rowSpan, 2)
        XCTAssertEqual(heroes.first?.colSpan, 2)
        XCTAssertEqual(heroes.first?.itemIndex, 0)
        XCTAssertEqual(layout.slots.last?.role, .hero)
        XCTAssertEqual(Set(layout.slots.map(\.itemIndex)), Set(0..<ratings.count))
    }

    func testPosterWallLargePlacesTopFiveAndSpreadsDuplicates() {
        let ratings = [5, 5, 5, 5, 5] + Array(repeating: 4, count: 10) + Array(repeating: 3, count: 15)
        let layout = PosterWallLayout.build(ratings: ratings, targetWidth: 358)
        let heroes = layout.slots.filter { $0.role == .hero }
        let larges = layout.slots.filter { $0.role == .large }

        XCTAssertEqual(heroes.count, 1)
        XCTAssertEqual(heroes.first?.rowSpan, 3)
        XCTAssertEqual(heroes.first?.colSpan, 3)
        XCTAssertEqual(heroes.first?.itemIndex, 0)
        XCTAssertEqual(larges.count, 4)
        XCTAssertEqual(Set(larges.map(\.itemIndex)), Set(1...4))
        XCTAssertEqual(layout.slots.last?.role, .hero)
        XCTAssertEqual(Set(layout.slots.map(\.itemIndex)), Set(0..<ratings.count))

        // No two slots overlap.
        for i in 0..<layout.slots.count {
            for j in (i + 1)..<layout.slots.count {
                let a = layout.slots[i].rect.insetBy(dx: 0.5, dy: 0.5)
                let b = layout.slots[j].rect.insetBy(dx: 0.5, dy: 0.5)
                XCTAssertFalse(a.intersects(b), "Slots \(i) and \(j) overlap")
            }
        }

        // Duplicate items should appear at most twice and stay separated when placed.
        let grouped = Dictionary(grouping: layout.slots, by: \.itemIndex)
        XCTAssertTrue(grouped.values.allSatisfy { $0.count <= 2 })
        for (_, slots) in grouped where slots.count == 2 {
            let dx = slots[0].rect.midX - slots[1].rect.midX
            let dy = slots[0].rect.midY - slots[1].rect.midY
            let distance = hypot(dx, dy)
            XCTAssertGreaterThan(distance, max(layout.cellWidth, layout.cellHeight))
        }
    }

    func testRankScorePrioritizesRatingAndCapsCommentAt2000() {
        let fiveStarNoComment = NativeReportRenderer.rankScore(rating: 5, comment: "")
        let fourStarMaxComment = NativeReportRenderer.rankScore(rating: 4, comment: String(repeating: "影", count: 2000))
        let fourStarOverCap = NativeReportRenderer.rankScore(rating: 4, comment: String(repeating: "影", count: 2500))
        let fiveStarShortComment = NativeReportRenderer.rankScore(rating: 5, comment: "好看")
        let fiveStarLongComment = NativeReportRenderer.rankScore(rating: 5, comment: String(repeating: "评", count: 150))

        XCTAssertGreaterThan(fiveStarNoComment, fourStarMaxComment)
        XCTAssertEqual(fourStarMaxComment, fourStarOverCap, accuracy: 0.001)
        XCTAssertGreaterThan(fiveStarLongComment, fiveStarShortComment)
    }

    func testReportFileNameDistinguishesThemeAndCustomRange() {
        var lightQuery = Self.query
        lightQuery.darkTheme = false
        XCTAssertNotEqual(
            NativeReportRenderer.fileName(for: Self.query),
            NativeReportRenderer.fileName(for: lightQuery)
        )

        let calendar = Calendar.current
        let customA = ReportQuery(
            mediaType: .movie,
            scope: .custom,
            year: 2026,
            month: 1,
            startDate: calendar.date(from: DateComponents(year: 2024, month: 1, day: 1))!,
            endDate: calendar.date(from: DateComponents(year: 2025, month: 12, day: 31))!,
            darkTheme: true
        )
        let customB = ReportQuery(
            mediaType: .movie,
            scope: .custom,
            year: 2026,
            month: 1,
            startDate: calendar.date(from: DateComponents(year: 2025, month: 1, day: 1))!,
            endDate: calendar.date(from: DateComponents(year: 2026, month: 12, day: 31))!,
            darkTheme: true
        )
        XCTAssertNotEqual(
            NativeReportRenderer.fileName(for: customA),
            NativeReportRenderer.fileName(for: customB)
        )
    }

    func testPosterTileImageRendererHandlesMatchingAndMismatchedAspects() {
        let portrait = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 300)).image { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 300))
        }
        let landscape = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 200)).image { ctx in
            UIColor.systemOrange.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 200))
        }
        let tileSize = CGSize(width: 60, height: 90)
        let direct = PosterTileImageRenderer.renderTile(portrait, size: tileSize, dark: true)
        let fittedDark = PosterTileImageRenderer.renderTile(landscape, size: tileSize, dark: true)
        let fittedLight = PosterTileImageRenderer.renderTile(landscape, size: tileSize, dark: false)

        XCTAssertEqual(direct.size.width, tileSize.width, accuracy: 0.5)
        XCTAssertEqual(direct.size.height, tileSize.height, accuracy: 0.5)
        XCTAssertEqual(fittedDark.size.width, tileSize.width, accuracy: 0.5)
        XCTAssertEqual(fittedDark.size.height, tileSize.height, accuracy: 0.5)
        XCTAssertEqual(fittedLight.size.width, tileSize.width, accuracy: 0.5)
        XCTAssertEqual(fittedLight.size.height, tileSize.height, accuracy: 0.5)
    }
}

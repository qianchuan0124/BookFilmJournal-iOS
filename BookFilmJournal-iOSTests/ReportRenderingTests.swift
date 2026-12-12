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
}

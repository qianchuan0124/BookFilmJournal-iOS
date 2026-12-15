import XCTest
@testable import BookFilmJournal_iOS

@MainActor
final class PlanExportServiceTests: XCTestCase {
    func testRendersPlanPNGForLightAndDark() async throws {
        let folder = PlanFolder(
            title: "导出测试-\(UUID().uuidString)",
            mediaType: .movie,
            note: "",
            arts: [],
            itemCount: 1,
            readCount: 1,
            createdAt: Date()
        )
        let item = PlanItem(
            folderID: folder.id,
            mediaType: .movie,
            title: "肖申克的救赎 / The Shawshank Redemption",
            subjectID: "1292052",
            isRead: true,
            art: .war,
            statsText: "142 分钟",
            position: 0,
            durationMinutes: 142,
            communityRating: 9.7
        )

        for dark in [false, true] {
            let url = await PlanExportService.makePNG(folder: folder, items: [item], dark: dark)
            let fileURL = try XCTUnwrap(url)
            defer { try? FileManager.default.removeItem(at: fileURL) }
            XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))
            let data = try Data(contentsOf: fileURL)
            XCTAssertFalse(data.isEmpty)
        }
    }
}

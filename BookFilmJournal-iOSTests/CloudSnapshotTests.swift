import XCTest
@testable import BookFilmJournal_iOS

@MainActor
final class CloudSnapshotTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BookFilmJournal-SnapshotTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
        directory = nil
        try super.tearDownWithError()
    }

    func testSidecarBookAnnotationsReadsDesktopCount() throws {
        let snapshot = directory.appendingPathComponent("douban_trace_20261218_173612_ece5_manual.db")
        let sidecar = directory.appendingPathComponent(snapshot.lastPathComponent + ".ios.json")
        try #"{"version":1,"records":[],"bookAnnotations":429}"#.write(
            to: sidecar, atomically: true, encoding: .utf8)
        XCTAssertEqual(CloudSyncService.sidecarBookAnnotations(at: snapshot), 429)
        let missing = directory.appendingPathComponent("missing.db")
        XCTAssertEqual(CloudSyncService.sidecarBookAnnotations(at: missing), 0)
    }

    func testSQLiteSnapshotRoundTripKeepsRecordsAndLists() throws {
        let record = MediaRecord(
            mediaType: .book,
            status: .done,
            title: "雪国",
            subjectID: "24736899",
            art: .bookCream,
            markedDate: Date(timeIntervalSince1970: 1_797_000_000),
            effectiveDate: Date(timeIntervalSince1970: 1_797_000_000),
            pages: 320,
            wordCount: 80_000,
            year: "2020",
            releaseDate: "2020-01-01",
            summary: "测试简介",
            communityRating: 8.7
        )
        let list = Doulist(
            title: "测试豆列",
            doubanID: "123456",
            mediaType: .book,
            isFollowing: false,
            isPublic: true,
            itemCount: 1,
            readCount: 1,
            arts: [.bookCream],
            updatedAt: Date(timeIntervalSince1970: 1_797_000_000)
        )
        let item = DoulistItem(
            doulistID: list.id,
            mediaType: .book,
            title: "雪国",
            subjectID: "24736899",
            isRead: true,
            art: .bookCream,
            durationMinutes: nil,
            pages: 320,
            wordCount: 80_000,
            year: "2020",
            releaseDate: "2020-01-01",
            summary: "豆列简介",
            communityRating: 8.7
        )
        let folder = PlanFolder(
            title: "测试计划",
            mediaType: .book,
            note: "",
            arts: [.bookCream],
            itemCount: 1,
            readCount: 1,
            createdAt: Date(timeIntervalSince1970: 1_797_000_000)
        )
        let planItem = PlanItem(
            folderID: folder.id,
            mediaType: .book,
            title: "雪国",
            subjectID: "24736899",
            isRead: true,
            isReadEdited: true,
            art: .bookCream,
            statsText: "320 页 · 8 万字",
            position: 0,
            pages: 320,
            wordCount: 80_000,
            statsUpdatedAt: Date(timeIntervalSince1970: 1_797_000_000),
            summary: "计划简介",
            communityRating: 8.7
        )
        let snapshot = LibrarySnapshot(
            records: [record],
            doulists: [list],
            doulistItems: [item],
            planFolders: [folder],
            planItems: [planItem],
            reports: [],
            ignoredSubjects: [],
            purgedRecords: []
        )
        let url = directory.appendingPathComponent("roundtrip.db")

        try DesktopSnapshotBridge.write(snapshot, exploreSites: [], to: url)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertGreaterThan(try Data(contentsOf: url).count, 0)

        let restored = try DesktopSnapshotBridge.read(from: url)
        XCTAssertEqual(restored.records.count, 1)
        XCTAssertEqual(restored.records.first?.subjectID, "24736899")
        XCTAssertEqual(restored.records.first?.status, .done)
        XCTAssertEqual(restored.records.first?.pages, 320)
        XCTAssertEqual(restored.records.first?.wordCount, 80_000)
        XCTAssertEqual(restored.records.first?.summary, "测试简介")
        XCTAssertEqual(restored.records.first?.communityRating, 8.7)
        XCTAssertEqual(restored.doulists.count, 1)
        XCTAssertEqual(restored.doulistItems.count, 1)
        XCTAssertEqual(restored.planFolders.count, 1)
        XCTAssertEqual(restored.planItems.count, 1)
        XCTAssertEqual(restored.planItems.first?.title, "雪国")
        XCTAssertEqual(restored.planItems.first?.subjectID, "24736899")
        XCTAssertEqual(restored.planItems.first?.isRead, true)
        XCTAssertEqual(restored.doulistItems.first?.summary, "豆列简介")
        XCTAssertEqual(restored.doulistItems.first?.communityRating, 8.7)
        XCTAssertEqual(restored.planItems.first?.summary, "计划简介")
        XCTAssertEqual(restored.planItems.first?.communityRating, 8.7)
    }
}

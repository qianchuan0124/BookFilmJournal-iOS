import XCTest
@testable import BookFilmJournal_iOS

@MainActor
final class LibraryStoreTests: XCTestCase {
    private var directory: URL!
    private var store: LibraryStore!

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BookFilmJournal-iOSTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = LibraryStore(directory: directory)
    }

    override func tearDownWithError() throws {
        store = nil
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
        directory = nil
        try super.tearDownWithError()
    }

    private func record(
        _ title: String,
        subjectID: String = "subject-\(UUID().uuidString)",
        status: RecordStatus = .done,
        media: MediaType = .book,
        hidden: Bool? = nil,
        deletedAt: Date? = nil,
        deleteSource: DeleteSource? = nil,
        date: Date = Date()
    ) -> MediaRecord {
        MediaRecord(
            mediaType: media,
            status: status,
            title: title,
            subjectID: subjectID,
            art: .bookCream,
            markedDate: date,
            effectiveDate: date,
            deletedAt: deletedAt,
            deleteSource: deleteSource,
            isHidden: hidden
        )
    }

    func testReconcileRemovesSyncedWishDuplicateAndStaleShadow() {
        let subjectID = "24736899"
        let visibleDone = record("雪国", subjectID: subjectID, status: .done)
        let hiddenWish = record("雪国", subjectID: subjectID, status: .wish, hidden: true)
        let deletedWish = record(
            "雪国",
            subjectID: subjectID,
            status: .wish,
            deletedAt: Date(),
            deleteSource: .sync
        )

        store.records = [visibleDone, hiddenWish, deletedWish]

        XCTAssertTrue(store.reconcileRecords())
        XCTAssertEqual(store.records.count, 1)
        XCTAssertEqual(store.records.first?.id, visibleDone.id)
        XCTAssertTrue(store.deletedRecords.isEmpty)
    }

    func testReplaceRemovesAbsentRecordAndAdvancesRevision() {
        let oldIronMan = record("钢铁侠", subjectID: "old-iron-man", status: .done)
        store.records = [oldIronMan]
        store.markRecordsChanged()
        let before = store.recordsRevision

        let newRecord = record("新的阿甘正传", subjectID: "new-forrest", status: .done)
        let snapshot = LibrarySnapshot(
            records: [newRecord],
            doulists: [],
            doulistItems: [],
            planFolders: [],
            planItems: [],
            reports: [],
            ignoredSubjects: [],
            purgedRecords: []
        )

        store.replace(with: snapshot)

        XCTAssertFalse(store.records.contains { $0.id == oldIronMan.id })
        XCTAssertTrue(store.records.contains { $0.id == newRecord.id })
        XCTAssertGreaterThan(store.recordsRevision, before)
    }

    func testReconcileKeepsUserDeletedRecord() {
        let subjectID = "user-deleted"
        let visibleWish = record("手动删除测试", subjectID: subjectID, status: .wish)
        let deletedWish = record(
            "手动删除测试",
            subjectID: subjectID,
            status: .wish,
            deletedAt: Date(),
            deleteSource: .user
        )

        store.records = [visibleWish, deletedWish]

        XCTAssertFalse(store.reconcileRecords())
        XCTAssertEqual(store.deletedRecords.count, 1)
        XCTAssertEqual(store.deletedRecords.first?.id, deletedWish.id)
    }

    func testReconcileKeepsHiddenDoneWhenVisibleRecordIsWish() {
        let subjectID = "plan-read-shadow"
        let visibleWish = record("计划已读影子", subjectID: subjectID, status: .wish)
        let hiddenDone = record("计划已读影子", subjectID: subjectID, status: .done, hidden: true)

        store.records = [visibleWish, hiddenDone]

        XCTAssertFalse(store.reconcileRecords())
        XCTAssertEqual(store.records.count, 2)
        XCTAssertEqual(store.activeRecords(media: .book, status: .wish).map(\.id), [visibleWish.id])
    }

    func testReconcilePrefersVisibleRecordForSameSubjectAndStatus() {
        let subjectID = "duplicate-done"
        let visibleDone = record("重复已读", subjectID: subjectID, status: .done, date: Date(timeIntervalSince1970: 100))
        let hiddenDone = record("重复已读", subjectID: subjectID, status: .done, hidden: true, date: Date(timeIntervalSince1970: 200))

        store.records = [visibleDone, hiddenDone]

        XCTAssertTrue(store.reconcileRecords())
        XCTAssertEqual(store.records.count, 1)
        XCTAssertEqual(store.records.first?.id, visibleDone.id)
    }

    func testReconcileKeepsDeletedDoneWhenOnlyHiddenWishShadowExists() {
        let subjectID = "hidden-wish-deleted-done"
        let hiddenWish = record("隐藏想看", subjectID: subjectID, status: .wish, hidden: true)
        let deletedDone = record(
            "被同步删除的已读",
            subjectID: subjectID,
            status: .done,
            deletedAt: Date(),
            deleteSource: .sync
        )

        store.records = [hiddenWish, deletedDone]

        XCTAssertFalse(store.reconcileRecords())
        XCTAssertEqual(store.records.count, 2)
        XCTAssertEqual(store.deletedRecords.map(\.id), [deletedDone.id])
    }

    func testReconcilePrefersLocalEditedRecordForSameSubjectAndStatus() {
        let subjectID = "local-edit-duplicate"
        let localEdited = record(
            "本地编辑过的记录",
            subjectID: subjectID,
            status: .done,
            date: Date(timeIntervalSince1970: 100)
        )
        var localEditedValue = localEdited
        localEditedValue.isLocalEdited = true
        let newerRemote = record(
            "较新的同步记录",
            subjectID: subjectID,
            status: .done,
            date: Date(timeIntervalSince1970: 200)
        )

        store.records = [localEditedValue, newerRemote]

        XCTAssertTrue(store.reconcileRecords())
        XCTAssertEqual(store.records.count, 1)
        XCTAssertEqual(store.records.first?.id, localEdited.id)
    }

    func testReconcileKeepsUnrelatedSyncedDeletionInRecycleBin() {
        let deleted = record(
            "只存在于回收站",
            subjectID: "only-deleted",
            status: .wish,
            deletedAt: Date(),
            deleteSource: .sync
        )

        store.records = [deleted]

        XCTAssertFalse(store.reconcileRecords())
        XCTAssertEqual(store.deletedRecords.count, 1)
        XCTAssertEqual(store.deletedRecords.first?.id, deleted.id)
    }

    func testExcelImportRebuildsShadowsFromLists() throws {
        let sourceDirectory = directory.appendingPathComponent("excel-source", isDirectory: true)
        let targetDirectory = directory.appendingPathComponent("excel-target", isDirectory: true)
        let source = LibraryStore(directory: sourceDirectory)
        let listID = UUID()
        let folderID = UUID()
        source.doulists = [
            Doulist(
                id: listID,
                title: "导入豆列",
                mediaType: .book,
                isFollowing: false,
                isPublic: true,
                itemCount: 1,
                readCount: 0,
                arts: [],
                updatedAt: Date()
            )
        ]
        source.doulistItems = [
            DoulistItem(
                doulistID: listID,
                mediaType: .book,
                title: "导入条目",
                subjectID: "excel-subject",
                isRead: false,
                art: .bookCream
            )
        ]
        source.planFolders = [
            PlanFolder(
                id: folderID,
                title: "导入计划",
                mediaType: .book,
                note: "",
                arts: [],
                itemCount: 1,
                readCount: 0,
                createdAt: Date()
            )
        ]
        source.planItems = [
            PlanItem(
                folderID: folderID,
                mediaType: .book,
                title: "导入条目",
                subjectID: "excel-subject",
                isRead: false,
                art: .bookCream,
                statsText: "",
                position: 0
            )
        ]
        let url = try XCTUnwrap(ExcelExportService.makeWorkbook(store: source))
        defer { try? FileManager.default.removeItem(at: url) }
        let data = try Data(contentsOf: url)

        let target = LibraryStore(directory: targetDirectory)
        _ = ExcelImportService.importWorkbook(data, into: target)

        XCTAssertEqual(target.doulistItems.count, 1)
        XCTAssertEqual(target.planItems.count, 1)
        XCTAssertTrue(target.records.contains { $0.subjectID == "excel-subject" && $0.isHidden == true })
    }

    func testMovePlanFolderToLastAndBackToFirst() {
        let first = PlanFolder(title: "A", mediaType: .book, note: "", arts: [], itemCount: 0, readCount: 0, createdAt: Date())
        let second = PlanFolder(title: "B", mediaType: .book, note: "", arts: [], itemCount: 0, readCount: 0, createdAt: Date())
        let last = PlanFolder(title: "C", mediaType: .book, note: "", arts: [], itemCount: 0, readCount: 0, createdAt: Date())
        store.planFolders = [first, second, last]

        XCTAssertTrue(store.movePlanFolder(id: first.id, before: last.id))
        XCTAssertEqual(store.planFolders.map(\.id), [second.id, last.id, first.id])

        XCTAssertTrue(store.movePlanFolder(id: first.id, before: second.id))
        XCTAssertEqual(store.planFolders.map(\.id), [first.id, second.id, last.id])
    }

    func testDoulistReadStateMatchesNormalizedBookTitle() {
        let listID = UUID()
        let itemID = UUID()
        store.doulists = [
            Doulist(
                id: listID,
                title: "测试豆列",
                mediaType: .book,
                isFollowing: false,
                isPublic: true,
                itemCount: 1,
                readCount: 0,
                arts: [],
                updatedAt: Date()
            )
        ]
        store.doulistItems = [
            DoulistItem(
                id: itemID,
                doulistID: listID,
                mediaType: .book,
                title: "《雪国》",
                subjectID: "other-edition",
                isRead: false,
                art: .bookCream
            )
        ]
        store.records = [record("雪国", subjectID: "24736899", status: .done)]

        store.syncDoulistReadStatesFromRecords()

        XCTAssertEqual(store.doulistItems.first?.id, itemID)
        XCTAssertTrue(store.doulistItems.first?.isRead == true)
        XCTAssertEqual(store.doulists.first?.readCount, 1)
    }
}

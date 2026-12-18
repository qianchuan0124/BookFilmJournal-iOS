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


    func testRecordDisplayTitleAndCommunityRating() {
        var record = record("中文标题 / Original Title", subjectID: "display", status: .done)
        record.communityRating = 8.7
        XCTAssertEqual(record.displayTitle, "中文标题")
        XCTAssertEqual(record.communityRatingText, "8.7")

        record.communityRating = 0
        XCTAssertTrue(record.communityRatingText.isEmpty)

        var item = DoulistItem(
            doulistID: UUID(), mediaType: .book, title: "中文标题 / Original Title",
            subjectID: "display-item", isRead: false, art: .bookCream
        )
        XCTAssertEqual(item.displayTitle, "中文标题")
        item.communityRating = 7.8
        XCTAssertEqual(item.communityRatingText, "7.8")

        var plan = PlanItem(
            folderID: UUID(), mediaType: .book, title: "中文标题 / Original Title",
            subjectID: "display-plan", isRead: false, art: .bookCream,
            statsText: "", position: 0
        )
        XCTAssertEqual(plan.displayTitle, "中文标题")
        plan.communityRating = 7.8
        XCTAssertEqual(plan.communityRatingText, "7.8")
    }


    func testMatchedRecordFallsBackToSameBookTitle() {
        var record = record("我与地坛", subjectID: "5910656", status: .done, media: .book)
        record.isHidden = nil
        store.records = [record]

        let matched = store.matchedRecord(
            mediaType: .book,
            subjectID: "1209899",
            title: "我与地坛"
        )
        XCTAssertEqual(matched?.subjectID, "5910656")
        XCTAssertEqual(matched?.status, .done)
    }

    func testMatchedRecordNormalizesEditionSubtitles() {
        var trilogy = record("三体：“地球往事”三部曲之一", subjectID: "2567698", status: .done, media: .book)
        trilogy.isHidden = nil
        var world = record("平凡的世界（全三册）", subjectID: "3523041", status: .done, media: .book)
        world.isHidden = nil
        store.records = [trilogy, world]

        XCTAssertEqual(
            store.matchedRecord(mediaType: .book, subjectID: "6518605", title: "三体全集")?.subjectID,
            "2567698"
        )
        XCTAssertEqual(
            store.matchedRecord(mediaType: .book, subjectID: "1200840", title: "平凡的世界（全三部）")?.subjectID,
            "3523041"
        )
    }

    func testDoneRecordCommentFallsBackToSameTitleEdition() {
        var direct = record("卡拉马佐夫兄弟", subjectID: "1856494", status: .done, media: .book, hidden: true)
        direct.comment = ""
        var otherEdition = record("卡拉马佐夫兄弟", subjectID: "25887924", status: .done, media: .book)
        otherEdition.comment = "同一本书的短评"
        store.records = [direct, otherEdition]

        XCTAssertEqual(
            store.doneRecordComment(mediaType: .book, subjectID: "1856494", title: "卡拉马佐夫兄弟"),
            "同一本书的短评"
        )
    }

    func testApplyMetadataFillsMissingSummaryAndRating() {
        let subject = "metadata-1"
        store.records = [record("记录", subjectID: subject)]
        store.doulistItems = [
            DoulistItem(doulistID: UUID(), mediaType: .book, title: "豆列",
                        subjectID: subject, isRead: false, art: .bookCream)
        ]
        store.planItems = [
            PlanItem(folderID: UUID(), mediaType: .book, title: "计划",
                     subjectID: subject, isRead: false, art: .bookCream,
                     statsText: "", position: 0)
        ]

        XCTAssertEqual(store.applyMetadata(mediaType: .book, subjectID: subject,
                                           summary: "简介", communityRating: 8.6), 6)
        XCTAssertEqual(store.records.first?.summary, "简介")
        XCTAssertEqual(store.records.first?.communityRating, 8.6)
        XCTAssertEqual(store.doulistItems.first?.summary, "简介")
        XCTAssertEqual(store.doulistItems.first?.communityRating, 8.6)
        XCTAssertEqual(store.planItems.first?.summary, "简介")
        XCTAssertEqual(store.planItems.first?.communityRating, 8.6)

        XCTAssertEqual(store.applyMetadata(mediaType: .book, subjectID: subject,
                                           summary: "新简介", communityRating: 9.1), 0)
        XCTAssertEqual(store.records.first?.summary, "简介")
        XCTAssertEqual(store.records.first?.communityRating, 8.6)
    }


    func testApplyMetadataReplacesTruncatedSummaryWithFullCopy() {
        let subject = "metadata-truncated"
        let partial = String(repeating: "截断的简介", count: 20)
        let full = partial + String(repeating: "完整后续内容", count: 20) + "。"
        store.records = [record("记录", subjectID: subject)]
        store.records[0].summary = partial
        store.records[0].communityRating = 7.5

        XCTAssertTrue(SummaryQuality.isIncomplete(partial))
        XCTAssertEqual(store.applyMetadata(mediaType: .book, subjectID: subject,
                                           summary: full, communityRating: nil), 1)
        XCTAssertEqual(store.records.first?.summary, full)
    }

    func testLegacyRecordWithoutMetadataFieldsDecodes() throws {
        let record = record("旧数据", subjectID: "legacy", status: .done)
        let encoded = try JSONEncoder().encode(record)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "summary")
        object.removeValue(forKey: "communityRating")
        let legacy = try JSONSerialization.data(withJSONObject: object)

        let decoded = try JSONDecoder().decode(MediaRecord.self, from: legacy)
        XCTAssertEqual(decoded.title, "旧数据")
        XCTAssertEqual(decoded.summary, "")
        XCTAssertEqual(decoded.communityRating, 0)
    }

    func testRecordLookupPrefersDoneOverWish() {
        var wish = record("钢铁侠", subjectID: "1432146", status: .wish, media: .movie)
        wish.rating = 0
        var done = record("钢铁侠", subjectID: "1432146", status: .done, media: .movie)
        done.rating = 5
        done.comment = "我的感想"
        store.records = [wish, done]

        let resolved = store.record(subjectID: "1432146", mediaType: .movie)
        XCTAssertEqual(resolved?.id, done.id)
        XCTAssertEqual(resolved?.status, .done)
        XCTAssertEqual(resolved?.rating, 5)
    }

    func testReconcilePropagatesMetadataAcrossCollections() {
        let listID = UUID()
        let folderID = UUID()
        let doulistItem = DoulistItem(
            id: UUID(),
            doulistID: listID,
            mediaType: .movie,
            title: "浪客剑心 最终章 人诛篇",
            subjectID: "30167974",
            isRead: false,
            art: .bookCream
        )
        var planItem = PlanItem(
            id: UUID(),
            folderID: folderID,
            mediaType: .movie,
            title: "浪客剑心 最终章 人诛篇",
            subjectID: "30167974",
            isRead: false,
            art: .bookCream,
            statsText: "",
            position: 0
        )
        planItem.summary = "完整电影简介。"
        planItem.communityRating = 7.9
        store.doulistItems = [doulistItem]
        store.planItems = [planItem]

        XCTAssertTrue(store.reconcileRecords())
        XCTAssertEqual(store.doulistItems.first?.summary, "完整电影简介。")
        XCTAssertEqual(store.doulistItems.first?.communityRating, 7.9)
    }
}
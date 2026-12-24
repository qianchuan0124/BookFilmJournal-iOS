import XCTest
@testable import BookFilmJournal_iOS

@MainActor
final class BookNotesExportServiceTests: XCTestCase {
    func testRendersSingleAndBookNotesPNGForLightAndDark() async throws {
        let note1 = BookNote(
            id: "1-\(UUID().uuidString)",
            source: .appleBooks,
            sourceID: "s1",
            assetID: "a1",
            title: "卡拉马佐夫兄弟",
            authors: "[俄] 陀思妥耶夫斯基",
            kind: "note",
            selectedText: "人最怕的，是自己对自己说谎。",
            note: "很刺痛的一段。",
            location: "第 86 页",
            page: "86",
            createdAt: "2026-12-14",
            modifiedAt: "2026-12-14"
        )
        let note2 = BookNote(
            id: "2-\(UUID().uuidString)",
            source: .kindle,
            sourceID: "s2",
            assetID: "a2",
            title: "卡拉马佐夫兄弟",
            authors: "[俄] 陀思妥耶夫斯基",
            kind: "highlight",
            selectedText: "要爱具体的人，不要爱抽象的人。",
            note: "",
            location: "第 214 页",
            page: "214",
            createdAt: "2026-12-09",
            modifiedAt: "2026-12-09"
        )

        for dark in [false, true] {
            let single = await BookNotesExportService.makeSingleNotePNG(note: note1, dark: dark)
            let singleURL = try XCTUnwrap(single)
            defer { try? FileManager.default.removeItem(at: singleURL) }
            XCTAssertTrue(FileManager.default.fileExists(atPath: singleURL.path))
            XCTAssertFalse(try Data(contentsOf: singleURL).isEmpty)

            let book = await BookNotesExportService.makeBookNotesPNG(
                title: "卡拉马佐夫兄弟",
                authors: "[俄] 陀思妥耶夫斯基",
                notes: [note1, note2],
                dark: dark
            )
            let bookURL = try XCTUnwrap(book)
            defer { try? FileManager.default.removeItem(at: bookURL) }
            XCTAssertTrue(FileManager.default.fileExists(atPath: bookURL.path))
            XCTAssertFalse(try Data(contentsOf: bookURL).isEmpty)
        }
    }

    func testTimelineMetaTextSkipsDuplicateKindAndRawCFI() {
        let epubNote = BookNote(
            id: "epub-1",
            source: .appleBooks,
            sourceID: "s3",
            assetID: "a3",
            title: "测试书",
            authors: "作者",
            kind: "highlight",
            selectedText: "摘录",
            note: "",
            location: "epubcfi(/6/14[chap01]!/4/2/1:0)",
            page: "",
            createdAt: "2026-12-20",
            modifiedAt: "2026-12-20"
        )
        XCTAssertNil(BookNotesExportService.locationLabel(for: epubNote))
        XCTAssertEqual(BookNotesExportService.timelineMetaText(for: epubNote), "划线")

        let pagedNote = BookNote(
            id: "page-1",
            source: .appleBooks,
            sourceID: "s4",
            assetID: "a4",
            title: "测试书",
            authors: "作者",
            kind: "note",
            selectedText: "摘录",
            note: "批注",
            location: "",
            page: "42",
            createdAt: "2026-12-20",
            modifiedAt: "2026-12-20"
        )
        XCTAssertEqual(BookNotesExportService.locationLabel(for: pagedNote), "第 42 页")
        XCTAssertEqual(BookNotesExportService.timelineMetaText(for: pagedNote), "第 42 页 · \(L10n.Notes.kindNote)")
    }

    func testBookShareInfoSubtitleDeduplicatesAuthor() {
        let info = BookNotesExportService.BookShareInfo(
            authors: "陀思妥耶夫斯基",
            intro: "[俄] 陀思妥耶夫斯基 / 上海译文出版社 / 2015",
            myRating: 5,
            doubanRating: 9.2,
            top250Rank: 28
        )
        XCTAssertEqual(info.subtitle, "[俄] 陀思妥耶夫斯基 / 上海译文出版社 / 2015")

        let combined = BookNotesExportService.BookShareInfo(
            authors: "黑塞",
            intro: "上海译文出版社 / 2017"
        )
        XCTAssertEqual(combined.subtitle, "黑塞 · 上海译文出版社 / 2017")
    }

    func testSanitizedBookIntroStripsPrices() {
        XCTAssertEqual(
            BookNotesExportService.sanitizedBookIntro("[美] 阿尔弗雷德·金赛 / 人民文学出版社 / 2007-1 / 68.00元"),
            "[美] 阿尔弗雷德·金赛 / 人民文学出版社 / 2007-1"
        )
        XCTAssertEqual(
            BookNotesExportService.sanitizedBookIntro("黑塞 / 上海译文出版社 / 2017-1 / CNY 45.00 / 精装"),
            "黑塞 / 上海译文出版社 / 2017-1 / 精装"
        )
        XCTAssertEqual(
            BookNotesExportService.sanitizedBookIntro("作者 / 出版社 / 2020-08 / 32.00"),
            "作者 / 出版社 / 2020-08"
        )
        XCTAssertEqual(
            BookNotesExportService.sanitizedBookIntro("作者 / 出版社 / 2007.12 / 定价：58元"),
            "作者 / 出版社 / 2007.12"
        )
    }
}

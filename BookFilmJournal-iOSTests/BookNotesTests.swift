import XCTest
@testable import BookFilmJournal_iOS

final class BookNotesTests: XCTestCase {
    func testMergeUpdatesSameSourceAndDeduplicatesExactCopies() {
        let original: [String: Any] = [
            "source": "apple_books",
            "source_id": "asset-note",
            "asset_id": "book-asset",
            "title": "证券分析",
            "authors": "本杰明·格雷厄姆",
            "kind": "highlight",
            "selected_text": "安全边际",
            "note": "",
            "location": "epubcfi(1)",
            "created_at": "2026-12-10 20:46:46",
            "modified_at": "2026-12-10 20:46:48",
        ]
        var updated = original
        updated["selected_text"] = "安全边际是投资的核心"
        updated["modified_at"] = "2026-12-11 09:00:00"

        var exactCopy = original
        exactCopy["source_id"] = "another-id"
        exactCopy["note"] = ""

        let kindle: [String: Any] = [
            "source": "kindle",
            "source_id": "kindle-hash",
            "title": "证券分析",
            "kind": "highlight",
            "content": "市场先生",
            "added_at": "2026-12-09 10:00:00",
        ]

        let firstWithoutID: [String: Any] = [
            "source": "apple_books", "title": "无 ID 的书", "selected_text": "第一段",
        ]
        let secondWithoutID: [String: Any] = [
            "source": "apple_books", "title": "无 ID 的书", "selected_text": "第二段",
        ]

        let crossBookA: [String: Any] = [
            "source": "apple_books", "title": "书 A", "selected_text": "同一句话",
        ]
        let crossBookB: [String: Any] = [
            "source": "apple_books", "title": "书 B", "selected_text": "同一句话",
        ]

        let notes = BookNotesService.merge(payloads: [
            ["notes": [original]],
            ["notes": [updated, exactCopy, kindle]],
            ["notes": [firstWithoutID, secondWithoutID, crossBookA, crossBookB]],
            ["notes": [["source": "apple_books", "source_id": "empty", "title": "空笔记"]]],
        ])

        XCTAssertEqual(notes.count, 6)
        XCTAssertEqual(notes.filter { $0.title == "无 ID 的书" }.count, 2)
        XCTAssertEqual(notes.filter { $0.selectedText == "同一句话" }.count, 2)
        XCTAssertEqual(notes.first(where: { $0.sourceID == "asset-note" })?.selectedText, "安全边际是投资的核心")
        XCTAssertTrue(notes.contains { $0.source == .kindle && $0.selectedText == "市场先生" })
    }

    func testExpandedNoteTitleMatchesShortBookTitle() {
        XCTAssertTrue(BookNotesService.matches(bookTitle: "证券分析", noteTitle: "证券分析：原书第6版(经典畅销版全两册)"))
        XCTAssertTrue(BookNotesService.matches(bookTitle: "证券分析：原书第6版(经典畅销版全两册)", noteTitle: "证券分析"))
        XCTAssertTrue(BookNotesService.matches(bookTitle: "证券分析", noteTitle: "《证券分析》：原书第6版"))
        XCTAssertTrue(BookNotesService.matches(bookTitle: "Dune", noteTitle: "dune: deluxe edition"))
        XCTAssertFalse(BookNotesService.matches(bookTitle: "证券分析", noteTitle: "证券分析入门"))
        XCTAssertFalse(BookNotesService.matches(bookTitle: "证券分析入门", noteTitle: "证券分析"))
    }

    func testSubtitleVolumesDoNotCrossMatch() {
        let macro = "经济学原理（第7版）：宏观经济学分册"
        let micro = "经济学原理（第7版）：微观经济学分册"
        XCTAssertFalse(BookNotesService.matches(bookTitle: macro, noteTitle: micro))
        XCTAssertFalse(BookNotesService.matches(bookTitle: micro, noteTitle: macro))
        XCTAssertFalse(BookNotesService.matches(bookTitle: "经济学原理（宏观）", noteTitle: "经济学原理（微观）"))
        XCTAssertFalse(BookNotesService.matches(bookTitle: "明朝那些事儿（第1部）", noteTitle: "明朝那些事儿（第2部）"))
        XCTAssertTrue(BookNotesService.matches(bookTitle: "叫魂", noteTitle: "叫魂：1768年中国妖术大恐慌"))
        XCTAssertTrue(BookNotesService.matches(bookTitle: "经济学原理（第7版）：宏观经济学分册", noteTitle: "经济学原理（第8版）：宏观经济学分册"))
    }

    func testHasNotesMatchesUniqueNoteTitles() {
        let titles = ["《证券分析》：原书第6版", "雪国"]
        XCTAssertTrue(BookNotesService.hasNotes(bookTitle: "证券分析", noteTitles: titles))
        XCTAssertTrue(BookNotesService.hasNotes(bookTitle: "《雪国》", noteTitles: titles))
        XCTAssertFalse(BookNotesService.hasNotes(bookTitle: "三体", noteTitles: titles))
        XCTAssertFalse(BookNotesService.hasNotes(bookTitle: "证券分析", noteTitles: []))
    }

    func testMergeUsesParsedDateForSameSourceIDAndUpdatesExactSet() {
        let older: [String: Any] = [
            "source": "apple_books", "source_id": "same-id", "title": "证券分析",
            "selected_text": "旧版", "created_at": "2026-12-02 01:00:00",
        ]
        let newer: [String: Any] = [
            "source": "apple_books", "source_id": "same-id", "title": "证券分析",
            "selected_text": "新版", "created_at": "2026-12-01T23:00:00-10:00",
        ]
        var copyOfNewer = newer
        copyOfNewer["source_id"] = "other-id"

        let notes = BookNotesService.merge(payloads: [
            ["notes": [older]],
            ["notes": [newer, copyOfNewer]],
        ])
        XCTAssertEqual(notes.count, 1)
        XCTAssertEqual(notes.first?.selectedText, "新版")
    }

    func testMergeSortsMixedDateFormats() {
        let space: [String: Any] = [
            "source": "apple_books", "source_id": "space", "title": "本地时间",
            "selected_text": "内容", "created_at": "2026-12-02 01:00:00",
        ]
        let offset: [String: Any] = [
            "source": "apple_books", "source_id": "offset", "title": "时区时间",
            "selected_text": "内容", "created_at": "2026-12-01T23:00:00-10:00",
        ]
        let notes = BookNotesService.merge(payloads: [["notes": [space, offset]]])
        XCTAssertEqual(notes.map(\.sourceID), ["offset", "space"])
    }

    func testGroupByNormalizedBookTitle() {
        let first: [String: Any] = [
            "source": "apple_books", "source_id": "first", "title": "《雪国》",
            "authors": "川端康成", "kind": "highlight", "selected_text": "穿过县界长长的隧道",
            "created_at": "2026-12-01 10:00:00",
        ]
        let second: [String: Any] = [
            "source": "apple_books", "source_id": "second", "title": "雪国",
            "authors": "川端康成", "kind": "highlight", "selected_text": "银河倾泻",
            "created_at": "2026-12-02 10:00:00",
        ]
        let notes = BookNotesService.merge(payloads: [["notes": [first, second]]])
        let groups = BookNotesService.group(notes)

        XCTAssertTrue(BookNotesService.normalizedTitle("《雪国》") == BookNotesService.normalizedTitle("雪国"))
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups.first?.notes.count, 2)
        XCTAssertEqual(groups.first?.title, "雪国")
    }

    func testBookNotesScreenStatesAndCollapse() {
        let notes = BookNotesService.merge(payloads: [["notes": [
            ["source": "apple_books", "source_id": "screen", "title": "证券分析",
             "selected_text": "安全边际", "created_at": "2026-12-02 10:00:00"],
        ]]])
        let result = BookNotesLoadResult(
            notes: notes,
            fileCount: 1,
            devices: [],
            snapshotNoteCount: 1
        )

        let searchEmpty = BookNotesScreenState(result: result, bookTitle: "证券分析", query: "不存在")
        XCTAssertTrue(searchEmpty.isFlatDetail)
        XCTAssertEqual(searchEmpty.visibleNotes.count, 0)
        XCTAssertEqual(searchEmpty.emptyState, .noResult)

        let bookEmpty = BookNotesScreenState(result: result, bookTitle: "雪国", query: "")
        XCTAssertEqual(bookEmpty.emptyState, .bookEmpty)

        let overview = BookNotesScreenState(result: result, bookTitle: nil, query: "")
        XCTAssertFalse(overview.isFlatDetail)
        XCTAssertEqual(overview.visibleNotes.count, 1)

        let snapshotOnly = BookNotesScreenState(
            result: BookNotesLoadResult(notes: [], fileCount: 0, devices: [], snapshotNoteCount: 3),
            bookTitle: nil,
            query: ""
        )
        XCTAssertEqual(snapshotOnly.emptyState, .snapshotOnly(3))

        var collapse = BookNotesCollapseState.allCollapsed(["a", "b"])
        XCTAssertTrue(collapse.isCollapsed("a"))
        XCTAssertTrue(collapse.isCollapsed("b"))
        collapse.toggle("a")
        XCTAssertFalse(collapse.isCollapsed("a"))
        XCTAssertTrue(collapse.isCollapsed("b"))
        collapse.expandAll()
        XCTAssertFalse(collapse.isCollapsed("a"))
        XCTAssertFalse(collapse.isCollapsed("b"))
    }

    func testMergeSortsByNewestAndFallsBackToTitle() {
        let older: [String: Any] = [
            "source": "apple_books", "source_id": "old", "title": "旧笔记",
            "selected_text": "旧内容", "created_at": "2026-12-01 10:00:00",
        ]
        let newer: [String: Any] = [
            "source": "apple_books", "source_id": "new", "title": "新笔记",
            "selected_text": "新内容", "created_at": "2026-12-02 10:00:00",
        ]
        let notes = BookNotesService.merge(payloads: [["notes": [older, newer]], ["notes": []]])
        XCTAssertEqual(notes.map(\.sourceID), ["new", "old"])
    }

    func testNoteCountMatchesNormalizedBookTitles() {
        let counts = [
            "《卡拉马佐夫兄弟》": 7,
            "卡拉马佐夫兄弟（上）": 5,
            "悉达多": 3,
        ]
        XCTAssertEqual(BookNotesService.noteCount(bookTitle: "卡拉马佐夫兄弟", noteCountsByTitle: counts), 12)
        XCTAssertEqual(BookNotesService.noteCount(bookTitle: "悉达多", noteCountsByTitle: counts), 3)
        XCTAssertEqual(BookNotesService.noteCount(bookTitle: "长安的荔枝", noteCountsByTitle: counts), 0)
    }

    func testSanitizedAuthorsFiltersPlaceholders() {
        XCTAssertEqual(BookNotesService.sanitizedAuthors("UnknowAuthor"), "")
        XCTAssertEqual(BookNotesService.sanitizedAuthors("Unknown Author"), "")
        XCTAssertEqual(BookNotesService.sanitizedAuthors("unknown_author"), "")
        XCTAssertEqual(BookNotesService.sanitizedAuthors("未知作者"), "")
        XCTAssertEqual(BookNotesService.sanitizedAuthors("[美] 阿尔弗雷德·金赛"), "[美] 阿尔弗雷德·金赛")
    }
}

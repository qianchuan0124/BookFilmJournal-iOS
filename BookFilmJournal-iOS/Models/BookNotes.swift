import Foundation

enum BookNoteSource: String, Hashable, Sendable {
    case appleBooks = "apple_books"
    case kindle = "kindle"
    case unknown

    var label: String {
        switch self {
        case .appleBooks: L10n.Notes.sourceAppleBooks
        case .kindle: L10n.Notes.sourceKindle
        case .unknown: L10n.Notes.sourceUnknown
        }
    }

    var icon: String {
        switch self {
        case .appleBooks: "book.closed.fill"
        case .kindle: "text.book.closed.fill"
        case .unknown: "quote.bubble.fill"
        }
    }
}

struct BookNote: Identifiable, Hashable, Sendable {
    var id: String
    var source: BookNoteSource
    var sourceID: String
    var assetID: String
    var title: String
    var authors: String
    var kind: String
    var selectedText: String
    var note: String
    var location: String
    var page: String = ""
    var createdAt: String
    var modifiedAt: String

    var dateText: String {
        let value = modifiedAt.isEmpty ? createdAt : modifiedAt
        guard value.count >= 10 else { return value }
        return String(value.prefix(10))
    }

    var kindLabel: String {
        switch kind.lowercased() {
        case "highlight": L10n.Notes.kindHighlight
        case "note": L10n.Notes.kindNote
        case "bookmark": L10n.Notes.kindBookmark
        default: kind.isEmpty ? L10n.Notes.kindNote : kind
        }
    }

    var searchText: String {
        [title, authors, selectedText, note].joined(separator: " ").lowercased()
    }
}

struct BookNoteGroup: Identifiable, Sendable {
    var id: String
    var title: String
    var authors: String
    var notes: [BookNote]
}

struct BookNotesLoadResult: Sendable {
    var notes: [BookNote]
    var fileCount: Int
    var devices: [String]
    var snapshotNoteCount: Int
    var invalidFileCount = 0
}

enum BookNoteFilter: String, CaseIterable, Identifiable {
    case all
    case withNotes
    case withoutNotes

    var id: String { rawValue }
    var label: String {
        switch self {
        case .all: L10n.Records.all
        case .withNotes: "有笔记"
        case .withoutNotes: "无笔记"
        }
    }
}

enum BookNotesEmptyState: Equatable {
    case none
    case snapshotOnly(Int)
    case empty
    case bookEmpty
    case noResult
}

struct BookNotesCollapseState: Equatable {
    private(set) var collapsed: Set<String>

    init(collapsed: Set<String> = []) {
        self.collapsed = collapsed
    }

    static func allCollapsed(_ ids: [String]) -> BookNotesCollapseState {
        BookNotesCollapseState(collapsed: Set(ids))
    }

    func isCollapsed(_ id: String) -> Bool {
        collapsed.contains(id)
    }

    mutating func toggle(_ id: String) {
        if collapsed.contains(id) {
            collapsed.remove(id)
        } else {
            collapsed.insert(id)
        }
    }

    mutating func collapse(_ id: String) {
        collapsed.insert(id)
    }

    mutating func expandAll() {
        collapsed.removeAll()
    }
}

struct BookNotesScreenState {
    let scopedNotes: [BookNote]
    let visibleNotes: [BookNote]
    let groups: [BookNoteGroup]
    let isFlatDetail: Bool
    let emptyState: BookNotesEmptyState

    init(result: BookNotesLoadResult?, bookTitle: String?, query: String) {
        let allNotes = result?.notes ?? []
        let scoped: [BookNote]
        if let bookTitle {
            let target = BookNotesService.normalizedTitle(bookTitle)
            scoped = target.isEmpty ? [] : allNotes.filter {
                BookNotesService.matches(bookTitle: bookTitle, noteTitle: $0.title)
            }
        } else {
            scoped = allNotes
        }

        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let visible = keyword.isEmpty ? scoped : scoped.filter { $0.searchText.contains(keyword) }
        let hasAnyNotes = !allNotes.isEmpty
        let hasScopedNotes = !scoped.isEmpty
        let snapshotNotes = result?.snapshotNoteCount ?? 0
        let fileCount = result?.fileCount ?? 0

        self.scopedNotes = scoped
        self.visibleNotes = visible
        self.groups = BookNotesService.group(visible)
        self.isFlatDetail = bookTitle != nil
        if !visible.isEmpty {
            self.emptyState = .none
        } else if snapshotNotes > 0 && !hasAnyNotes && fileCount == 0 {
            self.emptyState = .snapshotOnly(snapshotNotes)
        } else if !hasAnyNotes {
            self.emptyState = .empty
        } else if bookTitle != nil && !hasScopedNotes {
            self.emptyState = .bookEmpty
        } else {
            self.emptyState = .noResult
        }
    }
}

enum BookNotesError: LocalizedError, Sendable {
    case noFolder
    case readFailed(String)

    var errorDescription: String? {
        switch self {
        case .noFolder: L10n.Notes.noFolderDetail
        case .readFailed(let message): message
        }
    }
}

enum BookNotesService {
    nonisolated static let directoryName = "notes"
    nonisolated static let filePrefix = "book_notes_"

    static func load() async throws -> BookNotesLoadResult {
        guard let snapshots = try CloudSyncService.snapshotsDirectory(create: false) else {
            throw BookNotesError.noFolder
        }
        let unknownTitle = L10n.Notes.unknownBook
        return try await Task.detached(priority: .userInitiated) {
            try loadFiles(in: snapshots, unknownTitle: unknownTitle)
        }.value
    }

    nonisolated static func loadCount(in snapshots: URL) -> Int {
        (try? loadFiles(in: snapshots, unknownTitle: "").notes.count) ?? 0
    }

    nonisolated private static func loadFiles(in snapshots: URL, unknownTitle: String) throws -> BookNotesLoadResult {
        let directory = snapshots.appendingPathComponent(directoryName, isDirectory: true)
        let snapshotNoteCount = snapshotNoteCount(in: snapshots)
        guard FileManager.default.fileExists(atPath: directory.path) else {
            return BookNotesLoadResult(
                notes: [],
                fileCount: 0,
                devices: [],
                snapshotNoteCount: snapshotNoteCount
            )
        }

        let files: [URL]
        do {
            files = try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil
            )
            .filter { $0.lastPathComponent.hasPrefix(filePrefix) && $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        } catch {
            throw BookNotesError.readFailed(error.localizedDescription)
        }

        var payloads: [[String: Any]] = []
        var devices: [String] = []
        var invalidFileCount = 0
        for file in files {
            do {
                let data = try Data(contentsOf: file)
                guard let payload = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      payload["notes"] is [[String: Any]] else {
                    invalidFileCount += 1
                    continue
                }
                payloads.append(payload)
                if let device = payload["device"] as? [String: Any],
                   let name = device["name"] as? String, !name.isEmpty {
                    devices.append(name)
                }
            } catch {
                invalidFileCount += 1
            }
        }

        return BookNotesLoadResult(
            notes: merge(payloads: payloads, unknownTitle: unknownTitle),
            fileCount: files.count,
            devices: Array(Set(devices)).sorted(),
            snapshotNoteCount: snapshotNoteCount,
            invalidFileCount: invalidFileCount
        )
    }

    nonisolated private static func snapshotNoteCount(in directory: URL) -> Int {
        let manifest = directory.appendingPathComponent("latest.json")
        guard let data = try? Data(contentsOf: manifest),
              let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let counts = payload["counts"] as? [String: Any] else {
            return 0
        }
        return (counts["book_annotations"] as? NSNumber)?.intValue ?? 0
    }

    static func group(_ notes: [BookNote]) -> [BookNoteGroup] {
        var buckets: [String: [BookNote]] = [:]
        for note in notes {
            let key = normalizedTitle(note.title)
            buckets[key.isEmpty ? "unknown" : key, default: []].append(note)
        }
        return buckets.map { key, value in
            let ordered = sortNotes(value)
            return BookNoteGroup(
                id: key,
                title: ordered.first?.title ?? L10n.Notes.unknownBook,
                authors: ordered.first(where: { !$0.authors.isEmpty })?.authors ?? "",
                notes: ordered
            )
        }
        .sorted {
            guard let left = $0.notes.first, let right = $1.notes.first else {
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
            return compareNotes(left, right)
        }
    }

    static func normalizedTitle(_ value: String) -> String {
        value.lowercased().unicodeScalars
            .filter { CharacterSet.alphanumerics.contains($0) || isCJK($0) }
            .map(String.init)
            .joined()
    }

    static func hasNotes(bookTitle: String, noteTitles: [String]) -> Bool {
        let target = normalizedTitle(bookTitle)
        guard !target.isEmpty, !noteTitles.isEmpty else { return false }
        return noteTitles.contains { matches(bookTitle: bookTitle, noteTitle: $0) }
    }

    static func noteCount(bookTitle: String, noteCountsByTitle: [String: Int]) -> Int {
        let target = normalizedTitle(bookTitle)
        guard !target.isEmpty, !noteCountsByTitle.isEmpty else { return 0 }
        var total = 0
        for (noteTitle, count) in noteCountsByTitle where count > 0 {
            if matches(bookTitle: bookTitle, noteTitle: noteTitle) {
                total += count
            }
        }
        return total
    }

    static func matches(bookTitle: String, noteTitle: String) -> Bool {
        let expected = Set(titleVariants(noteTitle))
        guard !expected.isEmpty else { return false }

        let qualTitle = bracketQualifiers(noteTitle)
        let qualBook = bracketQualifiers(bookTitle)
        if !qualTitle.isEmpty, !qualBook.isEmpty, qualTitle != qualBook {
            return false
        }

        let strictTitle = Set(titleVariants(noteTitle, includePrefix: false))
        let strictBook = Set(titleVariants(bookTitle, includePrefix: false))
        if !strictTitle.isDisjoint(with: strictBook) {
            return true
        }
        if hasSubtitle(noteTitle) && hasSubtitle(bookTitle) {
            return false
        }
        return !expected.isDisjoint(with: Set(titleVariants(bookTitle)))
    }

    private static func titleVariants(_ title: String, includePrefix: Bool = true) -> [String] {
        var raw = title.precomposedStringWithCompatibilityMapping.trimmingCharacters(in: .whitespacesAndNewlines)
        raw = raw.trimmingCharacters(in: CharacterSet(charactersIn: "《》〈〉 "))
        var variants: [String] = []

        func add(_ value: String) {
            let normalized = normalizedTitle(value)
            guard normalized.count >= 2, !variants.contains(normalized) else { return }
            variants.append(normalized)
        }

        add(raw)
        add(raw.components(separatedBy: " / ").first ?? raw)
        add(raw.replacingOccurrences(
            of: #"\[[^\]]*\]|【[^】]*】|\([^)]*\)|（[^）]*）|\{[^{}]*\}"#,
            with: "",
            options: .regularExpression
        ))
        if includePrefix {
            add(raw.replacingOccurrences(of: #"[：:].+$"#, with: "", options: .regularExpression))
        }
        add(raw.replacingOccurrences(of: #"\s*[-—]\s*.+$"#, with: "", options: .regularExpression))
        add(raw.replacingOccurrences(
            of: #"(第\s*[0-9一二三四五六七八九十]+\s*版|修订版|新版|增订版|精装版|套装|全集|全\s*\d+\s*册)$"#,
            with: "",
            options: .regularExpression
        ))
        return variants
    }

    private static func bracketQualifiers(_ title: String) -> Set<String> {
        let text = title.components(separatedBy: " / ").first ?? title
        let pattern = #"[（(【\[]([^）)】\]]*)[）)】\]]"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        var result = Set<String>()
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            guard match.numberOfRanges > 1 else { continue }
            let content = ns.substring(with: match.range(at: 1))
                .replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
                .lowercased()
            guard !content.isEmpty else { continue }
            let isVolume = content.range(of: #"第[0-9一二三四五六七八九十百]+[部册卷]|[上下中]册"#, options: .regularExpression) != nil
            let isEdition = content.range(of: #"版|全[0-9一二三四五六七八九十]+[册部卷]|套装|全集|合集|精装|平装|典藏|插图|修订|增订|纪念|完整"#, options: .regularExpression) != nil
            if isVolume || !isEdition {
                if isVolume || content.count <= 6 {
                    result.insert(content)
                }
            }
        }
        return result
    }

    private static func hasSubtitle(_ title: String) -> Bool {
        let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "《》〈〉 "))
            .components(separatedBy: " / ").first ?? title
        let parts = text.split(maxSplits: 1, whereSeparator: { $0 == "：" || $0 == ":" })
        return parts.count == 2 && !parts[1].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x3040...0x30FF, 0xAC00...0xD7AF:
            return true
        default:
            return false
        }
    }

    nonisolated private static func exactKey(for note: BookNote) -> String {
        [
            note.source.rawValue, note.title, note.assetID, note.kind,
            note.selectedText, note.note, note.location, note.page,
            note.createdAt, note.modifiedAt,
        ].joined(separator: "\u{1F}")
    }

    nonisolated static func merge(payloads: [[String: Any]], unknownTitle: String = "未命名书籍") -> [BookNote] {
        var byKey: [String: BookNote] = [:]
        var exact = Set<String>()

        for payload in payloads {
            guard let rawNotes = payload["notes"] as? [[String: Any]] else { continue }
            for raw in rawNotes {
                guard let note = parse(raw, unknownTitle: unknownTitle) else { continue }
                let key = "\(note.source.rawValue)|\(note.sourceID)"
                let noteExact = exactKey(for: note)

                if let existing = byKey[key] {
                    if isNewer(note, than: existing) {
                        exact.insert(noteExact)
                        byKey[key] = note
                    }
                    continue
                }
                guard exact.insert(noteExact).inserted else { continue }
                byKey[key] = note
            }
        }

        return sortNotes(Array(byKey.values))
    }

    nonisolated static func sanitizedAuthors(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let collapsed = trimmed
            .lowercased()
            .filter { $0.isLetter || $0.isNumber || ("\u{4E00}"..."\u{9FFF}").contains($0) }
        let placeholders: Set<String> = [
            "unknowauthor",
            "unknownauthor",
            "unknown",
            "unknow",
            "na",
            "none",
            "null",
            "未知作者",
            "未知",
        ]
        return placeholders.contains(collapsed) ? "" : trimmed
    }

    nonisolated private static func parse(_ raw: [String: Any], unknownTitle: String) -> BookNote? {
        let sourceRaw = string(raw["source"]).lowercased()
        let source: BookNoteSource
        switch sourceRaw {
        case BookNoteSource.appleBooks.rawValue: source = .appleBooks
        case BookNoteSource.kindle.rawValue: source = .kindle
        default: source = .unknown
        }

        let selected = source == .kindle ? string(raw["content"]) : string(raw["selected_text"])
        let note = string(raw["note"])
        guard !selected.isEmpty || !note.isEmpty else { return nil }

        let createdAt = string(raw["created_at"]).ifEmpty(string(raw["added_at"]))
        let modifiedAt = string(raw["modified_at"]).ifEmpty(createdAt)
        let title = string(raw["title"]).ifEmpty(unknownTitle)
        let assetID = string(raw["asset_id"])
        let location = string(raw["location"])
        let fallbackID = [assetID, title, location, selected, note, createdAt, modifiedAt]
            .filter { !$0.isEmpty }
            .joined(separator: "\u{1F}")
        let sourceID = string(raw["source_id"])
            .ifEmpty(string(raw["fingerprint"]))
            .ifEmpty(fallbackID)
            .ifEmpty(title)
        let id = "\(source.rawValue)|\(sourceID)"

        return BookNote(
            id: id,
            source: source,
            sourceID: sourceID,
            assetID: assetID,
            title: title,
            authors: sanitizedAuthors(string(raw["authors"])),
            kind: string(raw["kind"]),
            selectedText: selected,
            note: note,
            location: location,
            page: string(raw["page"]),
            createdAt: createdAt,
            modifiedAt: modifiedAt
        )
    }

    nonisolated private static func isNewer(_ lhs: BookNote, than rhs: BookNote) -> Bool {
        if let left = noteSortDate(lhs), let right = noteSortDate(rhs), left != right {
            return left > right
        }
        return noteTimestamp(lhs) > noteTimestamp(rhs)
    }

    nonisolated private static func sortNotes(_ notes: [BookNote]) -> [BookNote] {
        notes
            .map { (note: $0, date: noteSortDate($0), timestamp: noteTimestamp($0)) }
            .sorted { lhs, rhs in
                if let left = lhs.date, let right = rhs.date, left != right {
                    return left > right
                }
                if lhs.timestamp != rhs.timestamp { return lhs.timestamp > rhs.timestamp }
                return lhs.note.title.localizedStandardCompare(rhs.note.title) == .orderedAscending
            }
            .map(\.note)
    }

    nonisolated private static func compareNotes(_ lhs: BookNote, _ rhs: BookNote) -> Bool {
        if let left = noteSortDate(lhs), let right = noteSortDate(rhs), left != right {
            return left > right
        }
        let left = noteTimestamp(lhs)
        let right = noteTimestamp(rhs)
        if left != right { return left > right }
        return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
    }

    nonisolated private static func noteSortDate(_ note: BookNote) -> Date? {
        parseDate(note.modifiedAt) ?? parseDate(note.createdAt)
    }

    nonisolated private static func parseDate(_ value: String) -> Date? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        for format in [
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX",
            "yyyy-MM-dd'T'HH:mm:ssXXXXX",
            "yyyy-MM-dd'T'HH:mm:ss.SSS",
            "yyyy-MM-dd'T'HH:mm:ss",
            "yyyy-MM-dd",
        ] {
            formatter.dateFormat = format
            if let date = formatter.date(from: trimmed) { return date }
        }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: trimmed) { return date }
        iso.formatOptions = [.withInternetDateTime]
        return iso.date(from: trimmed)
    }

    nonisolated private static func noteTimestamp(_ note: BookNote) -> String {
        note.modifiedAt.isEmpty ? note.createdAt : note.modifiedAt
    }

    nonisolated private static func string(_ value: Any?) -> String {
        switch value {
        case let value as String: value
        case let value as NSNumber: value.stringValue
        default: ""
        }
    }
}

private extension String {
    nonisolated func ifEmpty(_ fallback: String) -> String { isEmpty ? fallback : self }
}

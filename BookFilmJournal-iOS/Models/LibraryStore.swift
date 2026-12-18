import Foundation
import Observation
import SwiftUI

struct LibrarySnapshot: Codable {
    var version: Int = 1
    var records: [MediaRecord]
    var doulists: [Doulist]
    var doulistItems: [DoulistItem]
    var planFolders: [PlanFolder]
    var planItems: [PlanItem]
    var reports: [GeneratedReport]
    var ignoredSubjects: [IgnoredSubject]? = nil
    var purgedRecords: [PurgedRecord]? = nil
}

@Observable
final class LibraryStore {
    var records: [MediaRecord] = []
    var recordsRevision = 0
    var doulists: [Doulist] = []
    var doulistItems: [DoulistItem] = []
    var planFolders: [PlanFolder] = []
    var planItems: [PlanItem] = []
    var reports: [GeneratedReport] = []
    var ignoredSubjects: [IgnoredSubject] = []
    var purgedRecords: [PurgedRecord] = []

    private let storeURL: URL

    init(directory: URL? = nil) {
        let base = directory
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let folder = base.appendingPathComponent("BookFilmJournal", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        storeURL = folder.appendingPathComponent("library.json")
        load()
        recoverCoverMetadata()
        deduplicateDoulists()
        normalizeDoulistMediaTypes()
        syncDoulistReadStatesFromRecords()
        syncPlanItemsFromSources()
        ensureShadowRecords()
        reconcileRecords()
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-ui-testing-plan") {
            seedPlanFoldersForUITesting()
        }
        #endif
    }

    #if DEBUG
    private func seedPlanFoldersForUITesting() {
        records = []
        doulists = []
        doulistItems = []
        planFolders = [
            PlanFolder(
                id: UUID(uuidString: "AAAAAAAA-0000-4000-8000-000000000001")!,
                title: "计划一",
                mediaType: .movie,
                note: "",
                arts: [],
                itemCount: 0,
                readCount: 0,
                createdAt: Date()
            ),
            PlanFolder(
                id: UUID(uuidString: "AAAAAAAA-0000-4000-8000-000000000002")!,
                title: "计划二",
                mediaType: .movie,
                note: "",
                arts: [],
                itemCount: 0,
                readCount: 0,
                createdAt: Date()
            ),
            PlanFolder(
                id: UUID(uuidString: "AAAAAAAA-0000-4000-8000-000000000003")!,
                title: "计划三",
                mediaType: .movie,
                note: "",
                arts: [],
                itemCount: 0,
                readCount: 0,
                createdAt: Date()
            ),
        ]
        planItems = []
        reports = []
        ignoredSubjects = []
        purgedRecords = []
        save()
    }
    #endif

    private func recoverCoverMetadata() {
        var changed = false
        for index in records.indices where records[index].coverSource == nil && records[index].localCover == nil {
            let linkKey = CoverStore.linkKey(for: records[index].subjectID)
            guard CoverStore.hasCover(for: linkKey) else { continue }
            records[index].coverSource = .link
            records[index].localCover = true
            changed = true
        }
        if changed { save() }
    }

    // MARK: - Queries

    func activeRecords(media: MediaType? = nil, status: RecordStatus? = nil) -> [MediaRecord] {
        records.filter { record in
            guard !record.isDeleted, record.isHidden != true else { return false }
            if let media, record.mediaType != media { return false }
            if let status, record.status != status { return false }
            return true
        }
    }

    func filteredRecords(media: MediaType, status: RecordStatus, year: Int?, query: String) -> [MediaRecord] {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return activeRecords(media: media, status: status)
            .filter { record in
                if let year {
                    let recordYear = Calendar.current.component(.year, from: record.effectiveDate)
                    if recordYear != year { return false }
                }
                if keyword.isEmpty { return true }
                return record.searchText.contains(keyword)
            }
            .sorted { $0.effectiveDate > $1.effectiveDate }
    }

    var activeDoulists: [Doulist] { doulists.filter { $0.deletedAt == nil } }
    var deletedDoulists: [Doulist] { doulists.filter { $0.deletedAt != nil } }
    var activePlanFolders: [PlanFolder] { planFolders.filter { $0.deletedAt == nil } }
    var deletedPlanFolders: [PlanFolder] { planFolders.filter { $0.deletedAt != nil } }
    var deletedPlanItems: [PlanItem] { planItems.filter { $0.deletedAt != nil } }

    func years(media: MediaType) -> [Int] {
        let values = activeRecords(media: media).map {
            Calendar.current.component(.year, from: $0.effectiveDate)
        }
        return Array(Set(values)).sorted(by: >)
    }

    func grouped(_ records: [MediaRecord]) -> [(date: Date, title: String, items: [MediaRecord])] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: records) { calendar.startOfDay(for: $0.effectiveDate) }
        return grouped.keys.sorted(by: >).map { day in
            let items = (grouped[day] ?? []).sorted { $0.effectiveDate > $1.effectiveDate }
            return (day, Self.dayTitle(day), items)
        }
    }

    func ensureShadowRecords() {
        var existing: [String: Int] = [:]
        for (index, record) in records.enumerated() where !record.isDeleted {
            existing[key(record.mediaType, record.subjectID)] = index
        }
        var changed = false

        func apply(_ media: MediaType, _ subjectID: String, _ title: String, _ isRead: Bool,
                   _ art: PosterArt, _ coverURL: String?, _ duration: Int?, _ pages: Int?,
                   _ words: Int?, _ year: String?, _ release: String?) {
            guard !subjectID.isEmpty else { return }
            if isIgnored(media: media, subjectID: subjectID) { return }
            let shadowStatus: RecordStatus = isRead ? .done : .wish
            if isPurged(media: media, subjectID: subjectID, status: shadowStatus) { return }
            let key = key(media, subjectID)
            if let index = existing[key] {
                guard records[index].isHidden == true else { return }
                var value = records[index]
                if value.coverURL == nil { value.coverURL = coverURL }
                if value.durationMinutes == nil { value.durationMinutes = duration }
                if value.pages == nil { value.pages = pages }
                if value.wordCount == nil { value.wordCount = words }
                if value.year == nil { value.year = year }
                if value.releaseDate == nil { value.releaseDate = release }
                if value.art != art { value.art = art }
                let newStatus: RecordStatus = isRead ? .done : .wish
                if value.status != newStatus { value.status = newStatus }
                records[index] = value
                changed = true
                return
            }
            let record = MediaRecord(
                mediaType: media,
                status: isRead ? .done : .wish,
                title: title,
                subjectID: subjectID,
                doubanURL: "https://\(media == .movie ? "movie" : "book").douban.com/subject/\(subjectID)/",
                coverURL: coverURL,
                art: art,
                markedDate: Date(),
                effectiveDate: Date(),
                durationMinutes: duration,
                pages: pages,
                wordCount: words,
                year: year,
                releaseDate: release,
                isHidden: true
            )
            records.append(record)
            existing[key] = records.count - 1
            changed = true
        }

        let activeListIDs = Set(doulists.filter { $0.deletedAt == nil }.map(\.id))
        let activeFolderIDs = Set(planFolders.filter { $0.deletedAt == nil }.map(\.id))
        for item in doulistItems where activeListIDs.contains(item.doulistID) {
            apply(item.mediaType, item.subjectID, item.title, item.isRead, item.art,
                  item.coverURL, item.durationMinutes, item.pages, item.wordCount,
                  item.year, item.releaseDate)
        }
        for item in planItems where item.deletedAt == nil && activeFolderIDs.contains(item.folderID) {
            apply(item.mediaType, item.subjectID, item.title, item.isRead, item.art,
                  item.coverURL, nil, nil, nil, nil, item.releaseDate)
        }
        if changed { save() }
    }

    private func key(_ media: MediaType, _ subjectID: String) -> String {
        "\(media.rawValue)|\(subjectID)"
    }

    func markRecordsChanged() {
        recordsRevision &+= 1
    }

    @discardableResult
    func reconcileRecords() -> Bool {
        var changed = false
        let subjectKey: (MediaRecord) -> String = { [self] record in
            key(record.mediaType, record.subjectID)
        }

        let visibleStatuses = Dictionary(
            records.filter { !$0.isDeleted && $0.isHidden != true }
                .map { (subjectKey($0), $0.status) },
            uniquingKeysWith: { first, _ in first }
        )
        let beforeHidden = records.count
        records.removeAll { record in
            guard record.isHidden == true,
                  let visibleStatus = visibleStatuses[subjectKey(record)] else { return false }
            return visibleStatus == .done || record.status == .wish
        }
        changed = changed || records.count != beforeHidden

        var activeStatuses: [String: Set<RecordStatus>] = [:]
        var visibleSubjects = Set<String>()
        for record in records where !record.isDeleted {
            let recordSubject = subjectKey(record)
            activeStatuses[recordSubject, default: []].insert(record.status)
            if record.isHidden != true {
                visibleSubjects.insert(recordSubject)
            }
        }
        let beforeDeleted = records.count
        records.removeAll { record in
            guard record.isDeleted, record.deleteSource == .sync else { return false }
            let recordSubject = subjectKey(record)
            return visibleSubjects.contains(recordSubject)
                || activeStatuses[recordSubject]?.contains(record.status) == true
        }
        changed = changed || records.count != beforeDeleted

        var keepIndex: [String: Int] = [:]
        var removeIndexes = Set<Int>()
        for (index, record) in records.enumerated() where !record.isDeleted {
            let recordKey = "\(record.mediaType.rawValue)|\(record.subjectID)|\(record.status.rawValue)"
            guard let keptIndex = keepIndex[recordKey] else {
                keepIndex[recordKey] = index
                continue
            }
            let kept = records[keptIndex]
            let keptHidden = kept.isHidden == true
            let recordHidden = record.isHidden == true
            let keepNew: Bool
            if keptHidden != recordHidden {
                keepNew = !recordHidden
            } else if kept.isLocalEdited != record.isLocalEdited {
                keepNew = record.isLocalEdited
            } else {
                keepNew = record.effectiveDate > kept.effectiveDate
            }
            if keepNew {
                removeIndexes.insert(keptIndex)
                keepIndex[recordKey] = index
            } else {
                removeIndexes.insert(index)
            }
        }
        if !removeIndexes.isEmpty {
            records = records.enumerated().compactMap { removeIndexes.contains($0.offset) ? nil : $0.element }
            changed = true
        }

        let metadataUpdated = reconcileSubjectMetadata()
        if changed || metadataUpdated {
            if changed { markRecordsChanged() }
            save()
        }
        return changed || metadataUpdated
    }

    private func reconcileSubjectMetadata() -> Bool {
        var bestSummary: [String: String] = [:]
        var bestRating: [String: Double] = [:]

        func consider(_ media: MediaType, _ subjectID: String, summary: String, rating: Double) {
            guard !subjectID.isEmpty else { return }
            let id = key(media, subjectID)
            if !summary.isEmpty {
                let current = bestSummary[id] ?? ""
                if SummaryQuality.shouldReplace(current, with: summary) {
                    bestSummary[id] = summary
                }
            }
            if rating > 0, (bestRating[id] ?? 0) < rating {
                bestRating[id] = rating
            }
        }

        for record in records where !record.isDeleted {
            consider(record.mediaType, record.subjectID, summary: record.summary, rating: record.communityRating)
        }
        for item in doulistItems {
            consider(item.mediaType, item.subjectID, summary: item.summary, rating: item.communityRating)
        }
        for item in planItems where item.deletedAt == nil {
            consider(item.mediaType, item.subjectID, summary: item.summary, rating: item.communityRating)
        }

        var changed = false
        var recordsUpdated = false
        for index in records.indices where !records[index].isDeleted {
            let id = key(records[index].mediaType, records[index].subjectID)
            if let summary = bestSummary[id], SummaryQuality.shouldReplace(records[index].summary, with: summary) {
                records[index].summary = summary
                changed = true
                recordsUpdated = true
            }
            if records[index].communityRating == 0, let rating = bestRating[id], rating > 0 {
                records[index].communityRating = rating
                changed = true
                recordsUpdated = true
            }
        }
        for index in doulistItems.indices {
            let id = key(doulistItems[index].mediaType, doulistItems[index].subjectID)
            if let summary = bestSummary[id], SummaryQuality.shouldReplace(doulistItems[index].summary, with: summary) {
                doulistItems[index].summary = summary
                changed = true
            }
            if doulistItems[index].communityRating == 0, let rating = bestRating[id], rating > 0 {
                doulistItems[index].communityRating = rating
                changed = true
            }
        }
        for index in planItems.indices where planItems[index].deletedAt == nil {
            let id = key(planItems[index].mediaType, planItems[index].subjectID)
            if let summary = bestSummary[id], SummaryQuality.shouldReplace(planItems[index].summary, with: summary) {
                planItems[index].summary = summary
                changed = true
            }
            if planItems[index].communityRating == 0, let rating = bestRating[id], rating > 0 {
                planItems[index].communityRating = rating
                changed = true
            }
        }
        if recordsUpdated { markRecordsChanged() }
        return changed
    }


    func normalizeDoulistMediaTypes() {
        var changed = false
        for index in doulists.indices {
            let list = doulists[index]
            let items = doulistItems.filter { $0.doulistID == list.id }
            if !items.isEmpty {
                let books = items.filter { $0.mediaType == .book }.count
                let movies = items.count - books
                if books > movies, list.mediaType != .book {
                    doulists[index].mediaType = .book
                    changed = true
                } else if movies > books, list.mediaType != .movie {
                    doulists[index].mediaType = .movie
                    changed = true
                }
            } else if list.mediaType == .movie,
                      ["书", "读", "阅读"].contains(where: { list.title.contains($0) }) {
                doulists[index].mediaType = .book
                changed = true
            }
        }
        if changed { save() }
    }

    func coverRemoteURL(for subjectID: String, media: MediaType? = nil, fallback: String? = nil) -> String? {
        guard let record = records.first(where: {
            !$0.isDeleted && $0.subjectID == subjectID && (media == nil || $0.mediaType == media)
        }) else { return fallback }
        return record.coverRemoteURL
    }

    func coverLocalKey(for subjectID: String, media: MediaType? = nil) -> String? {
        guard let record = records.first(where: {
            !$0.isDeleted && $0.subjectID == subjectID && (media == nil || $0.mediaType == media)
        }) else { return subjectID }
        return record.coverLocalKey
    }

    func coverURL(for subjectID: String, media: MediaType? = nil) -> String? {
        records.first {
            !$0.isDeleted &&
            $0.localCover != true &&
            $0.subjectID == subjectID &&
            (media == nil || $0.mediaType == media) &&
            ($0.coverURL?.isEmpty == false)
        }?.coverURL
    }

    func record(subjectID: String, mediaType: MediaType) -> MediaRecord? {
        let matches = records.filter {
            !$0.isDeleted && $0.subjectID == subjectID && $0.mediaType == mediaType
        }
        return matches.first(where: { $0.status == .done && $0.isHidden != true })
            ?? matches.first(where: { $0.status == .done })
            ?? matches.first(where: { $0.isHidden != true })
            ?? matches.first
    }

    func doneRecordComment(mediaType: MediaType, subjectID: String, title: String? = nil) -> String {
        let direct = doneRecord(mediaType: mediaType, subjectID: subjectID, title: title)?
            .comment.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !direct.isEmpty { return direct }
        guard mediaType == .book, let title else { return "" }
        return records
            .filter {
                !$0.isDeleted && $0.mediaType == .book && $0.status == .done
                    && bookTitleMatches($0.title, title)
                    && !$0.comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            .sorted { $0.effectiveDate > $1.effectiveDate }
            .first?
            .comment.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    func top250Statuses(mediaType: MediaType, entries: [Top250Entry]) -> [String: RecordStatus] {
        var subjectStatus: [String: RecordStatus] = [:]
        var bookTitleStatus: [String: RecordStatus] = [:]
        for record in records where !record.isDeleted && record.mediaType == mediaType {
            if subjectStatus[record.subjectID] != .done {
                subjectStatus[record.subjectID] = record.status
            }
            if mediaType == .book {
                let normalized = normalizedBookTitle(record.title)
                if !normalized.isEmpty, bookTitleStatus[normalized] != .done {
                    bookTitleStatus[normalized] = record.status
                }
            }
        }
        var result: [String: RecordStatus] = [:]
        result.reserveCapacity(entries.count)
        for entry in entries {
            if let status = subjectStatus[entry.subjectID] {
                result[entry.id] = status
            } else if mediaType == .book {
                let normalized = normalizedBookTitle(entry.title)
                if !normalized.isEmpty, let status = bookTitleStatus[normalized] {
                    result[entry.id] = status
                }
            }
        }
        return result
    }

    func matchedRecord(mediaType: MediaType, subjectID: String, title: String? = nil) -> MediaRecord? {
        if let done = doneRecord(mediaType: mediaType, subjectID: subjectID, title: title) {
            return done
        }
        if let direct = record(subjectID: subjectID, mediaType: mediaType) {
            return direct
        }
        guard mediaType == .book, let title else { return nil }
        return records
            .filter {
                !$0.isDeleted && $0.mediaType == .book
                    && bookTitleMatches($0.title, title)
            }
            .sorted { lhs, rhs in
                let lhsHidden = lhs.isHidden == true
                let rhsHidden = rhs.isHidden == true
                if lhsHidden != rhsHidden { return !lhsHidden }
                return lhs.effectiveDate > rhs.effectiveDate
            }
            .first
    }

    func doneRecord(mediaType: MediaType, subjectID: String, title: String? = nil) -> MediaRecord? {
        if let direct = records.first(where: {
            !$0.isDeleted && $0.mediaType == mediaType && $0.status == .done && $0.subjectID == subjectID
        }) {
            return direct
        }
        guard mediaType == .book, let title else { return nil }
        return records.first {
            !$0.isDeleted && $0.mediaType == .book && $0.status == .done
                && bookTitleMatches($0.title, title)
        }
    }

    func record(id: UUID) -> MediaRecord? {
        records.first { $0.id == id }
    }

    func doulist(id: UUID) -> Doulist? {
        doulists.first { $0.id == id }
    }

    func doulistItems(for doulistID: UUID) -> [DoulistItem] {
        doulistItems.filter { $0.doulistID == doulistID }
    }

    func planFolder(id: UUID) -> PlanFolder? {
        planFolders.first { $0.id == id }
    }

    func planItems(for folderID: UUID) -> [PlanItem] {
        planItems.filter { $0.folderID == folderID && $0.deletedAt == nil }.sorted { $0.position < $1.position }
    }

    var deletedRecords: [MediaRecord] {
        records.filter(\.isDeleted).sorted { ($0.deletedAt ?? .distantPast) > ($1.deletedAt ?? .distantPast) }
    }

    var activeWishRecords: [MediaRecord] {
        activeRecords(status: .wish).sorted { $0.effectiveDate > $1.effectiveDate }
    }

    func doneRecords(media: MediaType) -> [MediaRecord] {
        activeRecords(media: media, status: .done).sorted { $0.effectiveDate > $1.effectiveDate }
    }

    func wordTotal(media: MediaType) -> Int {
        activeRecords(media: media, status: .done).reduce(0) { $0 + ($1.wordCount ?? 0) }
    }

    func wordCountSummary() -> (count: Int, total: Int, all: Int) {
        var keys: [String] = []
        var words: [String: Int] = [:]
        var seen = Set<String>()

        func add(title: String, subjectID: String, wordCount: Int?) {
            let id = subjectID.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = id.isEmpty
                ? "title:\(title.lowercased().filter { $0.isLetter || $0.isNumber })"
                : "id:\(id)"
            guard !key.isEmpty else { return }
            if seen.insert(key).inserted { keys.append(key) }
            if let wordCount, wordCount > 0 {
                words[key] = max(words[key] ?? 0, wordCount)
            }
        }

        for record in records where !record.isDeleted && record.mediaType == .book {
            add(title: record.title, subjectID: record.subjectID, wordCount: record.wordCount)
        }
        let activeListIDs = Set(doulists.filter { $0.deletedAt == nil }.map(\.id))
        for item in doulistItems where item.mediaType == .book && activeListIDs.contains(item.doulistID) {
            add(title: item.title, subjectID: item.subjectID, wordCount: item.wordCount)
        }

        let counted = keys.compactMap { words[$0] }
        return (counted.count, counted.reduce(0, +), keys.count)
    }

    func reportRecords(query: ReportQuery) -> [MediaRecord] {
        let range = query.dateRange
        return activeRecords(media: query.mediaType, status: .done)
            .filter { range.contains($0.effectiveDate) }
            .sorted { $0.effectiveDate > $1.effectiveDate }
    }

    // MARK: - Mutations

    func isIgnored(media: MediaType, subjectID: String) -> Bool {
        ignoredSubjects.contains { $0.mediaType == media && $0.subjectID == subjectID }
    }

    func isPurged(media: MediaType, subjectID: String, status: RecordStatus) -> Bool {
        purgedRecords.contains {
            $0.mediaType == media && $0.subjectID == subjectID && $0.status == status
        }
    }

    func ignoreSubject(media: MediaType, subjectID: String, at date: Date = Date()) {
        guard !subjectID.isEmpty, !isIgnored(media: media, subjectID: subjectID) else { return }
        ignoredSubjects.append(IgnoredSubject(mediaType: media, subjectID: subjectID, createdAt: date))
        save()
    }

    func unignoreSubject(media: MediaType, subjectID: String) {
        let count = ignoredSubjects.count
        ignoredSubjects.removeAll { $0.mediaType == media && $0.subjectID == subjectID }
        if ignoredSubjects.count != count { save() }
    }

    func addPurgedRecord(_ value: PurgedRecord) {
        guard !value.subjectID.isEmpty else { return }
        purgedRecords.removeAll {
            $0.mediaType == value.mediaType && $0.subjectID == value.subjectID && $0.status == value.status
        }
        purgedRecords.append(value)
        save()
    }

    func addRecord(_ record: MediaRecord) {
        unignoreSubject(media: record.mediaType, subjectID: record.subjectID)
        let oldCount = purgedRecords.count
        purgedRecords.removeAll {
            $0.mediaType == record.mediaType && $0.subjectID == record.subjectID && $0.status == record.status
        }
        if purgedRecords.count != oldCount { save() }
        var value = record
        if value.wordCount != nil, value.wordCountUpdatedAt == nil {
            value.wordCountUpdatedAt = Date()
        }
        if value.durationMinutes != nil, value.durationUpdatedAt == nil {
            value.durationUpdatedAt = Date()
        }
        records.insert(value, at: 0)
        markRecordsChanged()
        propagateRecordStats(value)
        syncDoulistReadStatesFromRecords()
        syncPlanItemsFromSources()
        save()
    }

    @discardableResult
    func applyMetadata(mediaType: MediaType, subjectID: String, summary: String?, communityRating: Double?) -> Int {
        var changed = 0
        if let summary, !summary.isEmpty {
            for index in records.indices where records[index].mediaType == mediaType
                && records[index].subjectID == subjectID
                && SummaryQuality.shouldReplace(records[index].summary, with: summary) {
                records[index].summary = summary
                changed += 1
            }
            for index in doulistItems.indices where doulistItems[index].mediaType == mediaType
                && doulistItems[index].subjectID == subjectID
                && SummaryQuality.shouldReplace(doulistItems[index].summary, with: summary) {
                doulistItems[index].summary = summary
                changed += 1
            }
            for index in planItems.indices where planItems[index].mediaType == mediaType
                && planItems[index].subjectID == subjectID
                && SummaryQuality.shouldReplace(planItems[index].summary, with: summary) {
                planItems[index].summary = summary
                changed += 1
            }
        }
        if let communityRating, communityRating > 0 {
            for index in records.indices where records[index].mediaType == mediaType
                && records[index].subjectID == subjectID && records[index].communityRating == 0 {
                records[index].communityRating = communityRating
                changed += 1
            }
            for index in doulistItems.indices where doulistItems[index].mediaType == mediaType
                && doulistItems[index].subjectID == subjectID && doulistItems[index].communityRating == 0 {
                doulistItems[index].communityRating = communityRating
                changed += 1
            }
            for index in planItems.indices where planItems[index].mediaType == mediaType
                && planItems[index].subjectID == subjectID && planItems[index].communityRating == 0 {
                planItems[index].communityRating = communityRating
                changed += 1
            }
        }
        if changed > 0 { save() }
        return changed
    }

    func updateRecord(_ record: MediaRecord) {
        guard let index = records.firstIndex(where: { $0.id == record.id }) else { return }
        let old = records[index]
        var value = record
        if value.wordCount != old.wordCount {
            value.wordCountUpdatedAt = value.wordCountUpdatedAt ?? Date()
        } else if value.wordCountUpdatedAt == nil {
            value.wordCountUpdatedAt = old.wordCountUpdatedAt
        }
        if value.durationMinutes != old.durationMinutes {
            value.durationUpdatedAt = value.durationUpdatedAt ?? Date()
        } else if value.durationUpdatedAt == nil {
            value.durationUpdatedAt = old.durationUpdatedAt
        }
        records[index] = value
        markRecordsChanged()
        if old.subjectID != record.subjectID, !old.subjectID.isEmpty {
            ignoreSubject(media: old.mediaType, subjectID: old.subjectID)
            unignoreSubject(media: record.mediaType, subjectID: record.subjectID)
        }
        propagateRecordStats(value)
        syncDoulistReadStatesFromRecords()
        syncPlanItemsFromSources()
        save()
    }

    func deleteRecord(id: UUID, source: DeleteSource = .user) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        records[index].deletedAt = Date()
        records[index].deleteSource = source
        save()
    }

    func restoreRecord(id: UUID) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        records[index].deletedAt = nil
        records[index].deleteSource = nil
        markRecordsChanged()
        save()
    }

    func purgeRecord(id: UUID) {
        guard let record = records.first(where: { $0.id == id }) else { return }
        addPurgedMarker(for: record)
        records.removeAll { $0.id == id }
        markRecordsChanged()
        save()
    }

    func purgeAllDeleted() {
        for record in records where record.isDeleted {
            addPurgedMarker(for: record)
        }
        records.removeAll(where: \.isDeleted)
        markRecordsChanged()
        let deletedListIDs = Set(doulists.filter { $0.deletedAt != nil }.map(\.id))
        doulists.removeAll { $0.deletedAt != nil }
        doulistItems.removeAll { deletedListIDs.contains($0.doulistID) }
        let deletedFolderIDs = Set(planFolders.filter { $0.deletedAt != nil }.map(\.id))
        planFolders.removeAll { $0.deletedAt != nil }
        planItems.removeAll { $0.deletedAt != nil || deletedFolderIDs.contains($0.folderID) }
        save()
    }

    private func addPurgedMarker(for record: MediaRecord) {
        guard !record.subjectID.isEmpty else { return }
        purgedRecords.removeAll {
            $0.mediaType == record.mediaType && $0.subjectID == record.subjectID && $0.status == record.status
        }
        purgedRecords.append(PurgedRecord(
            mediaType: record.mediaType,
            subjectID: record.subjectID,
            status: record.status,
            title: record.title,
            purgedAt: Date()
        ))
    }

    func addPlanItem(_ item: PlanItem) {
        planItems.append(item)
        updatePlanCounts(folderID: item.folderID)
        ensureShadowRecords()
        save()
    }

    func syncDoulistReadStatesFromRecords() {
        var changed = false
        for index in doulistItems.indices where doulistItems[index].isReadEdited != true {
            let item = doulistItems[index]
            let targetTitle = item.mediaType == .book ? normalizedBookTitle(item.title) : ""
            let isRead = records.contains {
                guard !$0.isDeleted,
                      $0.isHidden != true,
                      $0.mediaType == item.mediaType else { return false }
                if $0.subjectID == item.subjectID { return $0.status == .done }
                guard item.mediaType == .book,
                      $0.status == .done,
                      !targetTitle.isEmpty else { return false }
                return normalizedBookTitle($0.title) == targetTitle
            }
            if doulistItems[index].isRead != isRead {
                doulistItems[index].isRead = isRead
                changed = true
            }
        }
        for index in doulists.indices {
            let readCount = doulistItems.filter {
                $0.doulistID == doulists[index].id && $0.isRead
            }.count
            if doulists[index].readCount != readCount {
                doulists[index].readCount = readCount
                changed = true
            }
        }
        if changed { save() }
    }

    private func normalizedBookTitle(_ value: String) -> String {
        value.lowercased().unicodeScalars
            .filter { CharacterSet.alphanumerics.contains($0) || isCJK($0) }
            .map(String.init)
            .joined()
    }

    private func bookTitleMatches(_ lhs: String, _ rhs: String) -> Bool {
        if normalizedBookTitle(lhs) == normalizedBookTitle(rhs) { return true }
        let leftEdition = editionlessBookTitleKey(lhs)
        let rightEdition = editionlessBookTitleKey(rhs)
        if !leftEdition.isEmpty, leftEdition == rightEdition { return true }

        let leftBase = baseBookTitleKey(lhs)
        let rightBase = baseBookTitleKey(rhs)
        guard !leftBase.isEmpty, leftBase == rightBase else { return false }
        // 只有“全集/完整版”或一侧没有冒号副标题时，才按系列基础名匹配；
        // 两个不同的冒号分卷（如“书名：上/下”）不会互相误判。
        return hasSeriesMarker(lhs) || hasSeriesMarker(rhs)
            || !hasSubtitle(lhs) || !hasSubtitle(rhs)
    }

    private func editionlessBookTitleKey(_ value: String) -> String {
        var text = removeEditionBrackets(value)
        text = text.replacingOccurrences(of: "全集", with: "")
        text = text.replacingOccurrences(
            of: #"全[0-9一二三四五六七八九十百]+[册部卷]"#,
            with: "",
            options: .regularExpression
        )
        return normalizedBookTitle(text)
    }

    private func baseBookTitleKey(_ value: String) -> String {
        var text = removeEditionBrackets(value)
        for separator in ["：", ":"] {
            if let range = text.range(of: separator) {
                let head = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !head.isEmpty {
                    text = head
                    break
                }
            }
        }
        text = text.replacingOccurrences(of: "全集", with: "")
        text = text.replacingOccurrences(
            of: #"全[0-9一二三四五六七八九十百]+[册部卷]"#,
            with: "",
            options: .regularExpression
        )
        let normalized = normalizedBookTitle(text)
        return normalized.replacingOccurrences(
            of: #"[ⅠⅡⅢⅣⅤⅥⅦⅧⅨⅩⅪⅫ0-9]+$"#,
            with: "",
            options: .regularExpression
        )
    }

    private func removeEditionBrackets(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(
                of: #"[（(【\[].*?[）)】\]]"#,
                with: "",
                options: .regularExpression
            )
    }

    private func hasSeriesMarker(_ value: String) -> Bool {
        value.contains("全集")
            || value.range(of: #"全[0-9一二三四五六七八九十百]+[册部卷]"#, options: .regularExpression) != nil
    }

    private func hasSubtitle(_ value: String) -> Bool {
        value.contains("：") || value.contains(":")
    }

    private func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x3040...0x30FF, 0xAC00...0xD7AF:
            return true
        default:
            return false
        }
    }

    private func propagateRecordStats(_ record: MediaRecord) {
        let targetTitle = record.mediaType == .book ? normalizedBookTitle(record.title) : ""
        let nowStamp = record.wordCountUpdatedAt
        for index in doulistItems.indices {
            let item = doulistItems[index]
            guard item.mediaType == record.mediaType else { continue }
            let matches = item.subjectID == record.subjectID
                || (record.mediaType == .book && !targetTitle.isEmpty && normalizedBookTitle(item.title) == targetTitle)
            guard matches else { continue }
            if let pages = record.pages { doulistItems[index].pages = pages }
            if let duration = record.durationMinutes {
                let oldStamp = doulistItems[index].durationUpdatedAt ?? .distantPast
                if doulistItems[index].durationMinutes == nil || (record.durationUpdatedAt ?? .distantPast) >= oldStamp {
                    doulistItems[index].durationMinutes = duration
                    doulistItems[index].durationUpdatedAt = record.durationUpdatedAt ?? Date()
                }
            }
            if let words = record.wordCount {
                let oldStamp = item.wordCountUpdatedAt ?? .distantPast
                if item.wordCount == nil || (nowStamp ?? .distantPast) >= oldStamp {
                    doulistItems[index].wordCount = words
                    doulistItems[index].wordCountUpdatedAt = nowStamp ?? Date()
                }
            }
            if doulistItems[index].summary.isEmpty, !record.summary.isEmpty {
                doulistItems[index].summary = record.summary
            }
            if doulistItems[index].communityRating == 0, record.communityRating > 0 {
                doulistItems[index].communityRating = record.communityRating
            }
            if let release = record.releaseDate { doulistItems[index].releaseDate = release }
            if let year = record.year { doulistItems[index].year = year }
            if let cover = record.coverURL, doulistItems[index].coverURL == nil { doulistItems[index].coverURL = cover }
        }
        for index in planItems.indices where planItems[index].deletedAt == nil {
            let item = planItems[index]
            guard item.mediaType == record.mediaType else { continue }
            let matches = item.subjectID == record.subjectID
                || (record.mediaType == .book && !targetTitle.isEmpty && normalizedBookTitle(item.title) == targetTitle)
            guard matches else { continue }
            let recordStamp = max(record.wordCountUpdatedAt ?? .distantPast, record.durationUpdatedAt ?? .distantPast)
            let planStamp = planItems[index].statsUpdatedAt ?? .distantPast
            guard planItems[index].statsUpdatedAt == nil || recordStamp > planStamp else { continue }
            if let pages = record.pages { planItems[index].pages = pages }
            if let duration = record.durationMinutes { planItems[index].durationMinutes = duration }
            if let words = record.wordCount { planItems[index].wordCount = words }
            planItems[index].statsText = record.statsText
            if let cover = record.coverURL, planItems[index].coverURL == nil { planItems[index].coverURL = cover }
            if let release = record.releaseDate { planItems[index].releaseDate = release }
        }
    }

    private func propagateDoulistStats(_ item: DoulistItem) {
        let targetTitle = item.mediaType == .book ? normalizedBookTitle(item.title) : ""
        for index in records.indices {
            let record = records[index]
            guard !record.isDeleted, record.isHidden != true, record.mediaType == item.mediaType else { continue }
            let matches = record.subjectID == item.subjectID
                || (item.mediaType == .book && !targetTitle.isEmpty && normalizedBookTitle(record.title) == targetTitle)
            guard matches else { continue }
            if let pages = item.pages, record.pages == nil { records[index].pages = pages; records[index].isLocalEdited = true }
            if let duration = item.durationMinutes {
                let oldStamp = record.durationUpdatedAt ?? .distantPast
                if record.durationMinutes == nil || (item.durationUpdatedAt ?? .distantPast) >= oldStamp {
                    records[index].durationMinutes = duration
                    records[index].durationUpdatedAt = item.durationUpdatedAt ?? Date()
                    records[index].isLocalEdited = true
                }
            }
            if let words = item.wordCount {
                let oldStamp = record.wordCountUpdatedAt ?? .distantPast
                if record.wordCount == nil || (item.wordCountUpdatedAt ?? .distantPast) >= oldStamp {
                    records[index].wordCount = words
                    records[index].wordCountUpdatedAt = item.wordCountUpdatedAt ?? Date()
                    records[index].isLocalEdited = true
                }
            }
        }
        for index in planItems.indices where planItems[index].deletedAt == nil {
            let plan = planItems[index]
            guard plan.mediaType == item.mediaType else { continue }
            let matches = plan.subjectID == item.subjectID
                || (item.mediaType == .book && !targetTitle.isEmpty && normalizedBookTitle(plan.title) == targetTitle)
            guard matches, plan.statsUpdatedAt == nil else { continue }
            planItems[index].pages = item.pages
            planItems[index].wordCount = item.wordCount
            planItems[index].durationMinutes = item.durationMinutes
            planItems[index].statsText = item.statsText
        }
    }

    func syncPlanItemsFromSources() {
        var changed = false
        var foldersToRefresh: Set<UUID> = []
        for index in planItems.indices where planItems[index].deletedAt == nil {
            let item = planItems[index]
            let targetTitle = item.mediaType == .book ? normalizedBookTitle(item.title) : ""
            let doulistMatches = doulistItems.filter {
                $0.mediaType == item.mediaType
                    && ($0.subjectID == item.subjectID
                        || (item.mediaType == .book && !targetTitle.isEmpty && normalizedBookTitle($0.title) == targetTitle))
            }
            let exactRecord = records.first {
                !$0.isDeleted
                    && $0.isHidden != true
                    && $0.subjectID == item.subjectID
                    && $0.mediaType == item.mediaType
            }
            let editionRecord = item.mediaType == .book && !targetTitle.isEmpty
                ? records.first {
                    !$0.isDeleted
                        && $0.isHidden != true
                        && $0.mediaType == .book
                        && $0.status == .done
                        && normalizedBookTitle($0.title) == targetTitle
                }
                : nil
            let record = exactRecord?.status == .done ? exactRecord : (editionRecord ?? exactRecord)
            let sourceRead: Bool?
            if doulistMatches.contains(where: \.isRead) || record?.status == .done {
                sourceRead = true
            } else if !doulistMatches.isEmpty || record != nil {
                sourceRead = false
            } else {
                sourceRead = nil
            }
            let doulist = doulistMatches.first { $0.isRead } ?? doulistMatches.first
            if planItems[index].isReadEdited != true, let sourceRead, planItems[index].isRead != sourceRead {
                planItems[index].isRead = sourceRead
                foldersToRefresh.insert(planItems[index].folderID)
                changed = true
            }
            if planItems[index].statsUpdatedAt == nil,
               let source = doulist?.statsText ?? record?.statsText,
               planItems[index].statsText.isEmpty
                    || planItems[index].statsText.contains("未设置")
                    || planItems[index].statsText.contains("未统计")
                    || planItems[index].statsText != source {
                if planItems[index].statsText != source {
                    planItems[index].statsText = source
                    changed = true
                }
            }
            if planItems[index].pages == nil {
                planItems[index].pages = doulist?.pages ?? record?.pages
                if planItems[index].pages != nil { changed = true }
            }
            if planItems[index].wordCount == nil {
                planItems[index].wordCount = doulist?.wordCount ?? record?.wordCount
                if planItems[index].wordCount != nil { changed = true }
            }
            if planItems[index].durationMinutes == nil {
                planItems[index].durationMinutes = doulist?.durationMinutes ?? record?.durationMinutes
                if planItems[index].durationMinutes != nil { changed = true }
            }
            if planItems[index].coverURL == nil, let cover = doulist?.coverURL ?? record?.coverURL {
                planItems[index].coverURL = cover
                changed = true
            }
            if planItems[index].releaseDate == nil, let release = doulist?.releaseDate ?? record?.releaseDate {
                planItems[index].releaseDate = release
                changed = true
            }
            if planItems[index].summary.isEmpty, let summary = doulist?.summary ?? record?.summary, !summary.isEmpty {
                planItems[index].summary = summary
                changed = true
            }
            if planItems[index].communityRating == 0,
               let rating = doulist?.communityRating ?? record?.communityRating,
               rating > 0 {
                planItems[index].communityRating = rating
                changed = true
            }
        }
        for folderID in foldersToRefresh {
            updatePlanCounts(folderID: folderID)
        }
        if changed { save() }
    }

    func refreshPlanItemStats(subjectID: String, mediaType: MediaType, statsText: String? = nil) {
        let value: String
        if let statsText {
            value = statsText
        } else {
            guard let record = records.first(where: {
                !$0.isDeleted && $0.subjectID == subjectID && $0.mediaType == mediaType
            }) else { return }
            value = record.statsText
        }
        var changed = false
        for index in planItems.indices where planItems[index].deletedAt == nil && planItems[index].subjectID == subjectID && planItems[index].mediaType == mediaType {
            if planItems[index].statsText != value {
                planItems[index].statsText = value
                changed = true
            }
        }
        if changed { save() }
    }

    func togglePlanItem(id: UUID) {
        guard let index = planItems.firstIndex(where: { $0.id == id }) else { return }
        planItems[index].isRead.toggle()
        planItems[index].isReadEdited = true
        let item = planItems[index]
        propagatePlanReadState(item)
        updatePlanCounts(folderID: item.folderID)
        ensureShadowRecords()
        markRecordsChanged()
        save()
    }

    func updatePlanItemStats(id: UUID, pages: Int?, wordCount: Int?, durationMinutes: Int?) {
        guard let index = planItems.firstIndex(where: { $0.id == id }) else { return }
        let item = planItems[index]
        if let pages { planItems[index].pages = pages }
        if let wordCount { planItems[index].wordCount = wordCount }
        if let durationMinutes { planItems[index].durationMinutes = durationMinutes }
        planItems[index].statsUpdatedAt = Date()
        let now = Date()
        let targetTitle = item.mediaType == .book ? normalizedBookTitle(item.title) : ""
        var foundSource = false
        for recordIndex in records.indices {
            let record = records[recordIndex]
            guard !record.isDeleted, record.isHidden != true, record.mediaType == item.mediaType else { continue }
            let matches = record.subjectID == item.subjectID
                || (item.mediaType == .book && !targetTitle.isEmpty && normalizedBookTitle(record.title) == targetTitle)
            guard matches else { continue }
            foundSource = true
            if let pages { records[recordIndex].pages = pages }
            if let wordCount {
                if records[recordIndex].wordCount != wordCount {
                    records[recordIndex].wordCountUpdatedAt = now
                }
                records[recordIndex].wordCount = wordCount
            }
            if let durationMinutes {
                if records[recordIndex].durationMinutes != durationMinutes {
                    records[recordIndex].durationUpdatedAt = now
                }
                records[recordIndex].durationMinutes = durationMinutes
            }
            records[recordIndex].isLocalEdited = true
            planItems[index].statsText = records[recordIndex].statsText
        }
        for doulistIndex in doulistItems.indices {
            let doulistItem = doulistItems[doulistIndex]
            guard doulistItem.mediaType == item.mediaType else { continue }
            let matches = doulistItem.subjectID == item.subjectID
                || (item.mediaType == .book && !targetTitle.isEmpty && normalizedBookTitle(doulistItem.title) == targetTitle)
            guard matches else { continue }
            foundSource = true
            if let pages { doulistItems[doulistIndex].pages = pages }
            if let wordCount {
                if doulistItems[doulistIndex].wordCount != wordCount {
                    doulistItems[doulistIndex].wordCountUpdatedAt = now
                }
                doulistItems[doulistIndex].wordCount = wordCount
            }
            if let durationMinutes {
                if doulistItems[doulistIndex].durationMinutes != durationMinutes {
                    doulistItems[doulistIndex].durationUpdatedAt = now
                }
                doulistItems[doulistIndex].durationMinutes = durationMinutes
            }
            planItems[index].statsText = doulistItems[doulistIndex].statsText
        }
        if !foundSource {
            planItems[index].statsText = planStatsText(media: item.mediaType, pages: planItems[index].pages, wordCount: planItems[index].wordCount, durationMinutes: planItems[index].durationMinutes)
        }
        ensureShadowRecords()
        markRecordsChanged()
        save()
    }

    private func propagatePlanReadState(_ item: PlanItem) {
        let targetTitle = item.mediaType == .book ? normalizedBookTitle(item.title) : ""
        let status: RecordStatus = item.isRead ? .done : .wish
        if let recordIndex = records.firstIndex(where: {
            !$0.isDeleted
                && $0.isHidden != true
                && $0.mediaType == item.mediaType
                && ($0.subjectID == item.subjectID
                    || (item.mediaType == .book && !targetTitle.isEmpty && normalizedBookTitle($0.title) == targetTitle))
        }) {
            if records[recordIndex].status != status {
                records[recordIndex].status = status
                records[recordIndex].isLocalEdited = true
            }
        }
        for index in doulistItems.indices {
            let doulistItem = doulistItems[index]
            guard doulistItem.mediaType == item.mediaType else { continue }
            let matches = doulistItem.subjectID == item.subjectID
                || (item.mediaType == .book && !targetTitle.isEmpty && normalizedBookTitle(doulistItem.title) == targetTitle)
            guard matches else { continue }
            doulistItems[index].isRead = item.isRead
            doulistItems[index].isReadEdited = true
        }
        for index in doulists.indices {
            let readCount = doulistItems.filter { $0.doulistID == doulists[index].id && $0.isRead }.count
            if doulists[index].readCount != readCount {
                doulists[index].readCount = readCount
            }
        }
    }

    private func planStatsText(media: MediaType, pages: Int?, wordCount: Int?, durationMinutes: Int?) -> String {
        if media == .movie {
            guard let durationMinutes, durationMinutes > 0 else { return L10n.Stats.durationUnset }
            let hours = durationMinutes / 60
            let minutes = durationMinutes % 60
            if hours > 0 && minutes > 0 { return L10n.Stats.hoursMinutes(String(hours), String(minutes)) }
            if hours > 0 { return L10n.Stats.hours(String(hours)) }
            return L10n.Stats.minutes(String(minutes))
        }
        var parts: [String] = []
        if let pages, pages > 0 { parts.append(L10n.Stats.pages(String(pages))) }
        if let wordCount, wordCount > 0 {
            parts.append(L10n.Stats.tenThousandFormat(Double(wordCount) / 10_000))
        }
        return parts.isEmpty ? L10n.Stats.pagesWordsUnset : parts.joined(separator: " · ")
    }

    func deletePlanItem(id: UUID) {
        guard let index = planItems.firstIndex(where: { $0.id == id }) else { return }
        planItems[index].deletedAt = Date()
        updatePlanCounts(folderID: planItems[index].folderID)
        save()
    }

    func restorePlanItem(id: UUID) {
        guard let index = planItems.firstIndex(where: { $0.id == id }) else { return }
        planItems[index].deletedAt = nil
        updatePlanCounts(folderID: planItems[index].folderID)
        save()
    }

    func purgePlanItem(id: UUID) {
        guard let item = planItems.first(where: { $0.id == id }) else { return }
        planItems.removeAll { $0.id == id }
        updatePlanCounts(folderID: item.folderID)
        save()
    }

    @discardableResult
    func movePlanFolder(id: UUID, before targetID: UUID) -> Bool {
        guard id != targetID,
              let from = planFolders.firstIndex(where: { $0.id == id }),
              let to = planFolders.firstIndex(where: { $0.id == targetID }) else { return false }
        let value = planFolders.remove(at: from)
        planFolders.insert(value, at: max(0, min(to, planFolders.count)))
        save()
        return true
    }

    func addPlanFolder(_ folder: PlanFolder) {
        planFolders.insert(folder, at: 0)
        save()
    }

    func updatePlanFolder(_ folder: PlanFolder) {
        guard let index = planFolders.firstIndex(where: { $0.id == folder.id }) else { return }
        var value = folder
        let items = planItems.filter { $0.folderID == folder.id && $0.deletedAt == nil }
        value.itemCount = items.count
        value.readCount = items.filter(\.isRead).count
        planFolders[index] = value
        save()
    }

    func movePlanItem(id: UUID, toPosition: Int) {
        guard let source = planItems.first(where: { $0.id == id }) else { return }
        let folderID = source.folderID
        var list = planItems.filter { $0.folderID == folderID && $0.deletedAt == nil }.sorted { $0.position < $1.position }
        guard let from = list.firstIndex(where: { $0.id == id }) else { return }
        let item = list.remove(at: from)
        let target = min(max(0, toPosition), list.count)
        guard target != from else {
            list.insert(item, at: from)
            return
        }
        list.insert(item, at: target)
        for (index, value) in list.enumerated() {
            if let storeIndex = planItems.firstIndex(where: { $0.id == value.id }) {
                planItems[storeIndex].position = index
            }
        }
        save()
    }

    func movePlanItems(folderID: UUID, from source: IndexSet, to destination: Int) {
        var list = planItems.filter { $0.folderID == folderID && $0.deletedAt == nil }.sorted { $0.position < $1.position }
        list.move(fromOffsets: source, toOffset: destination)
        for (index, value) in list.enumerated() {
            if let storeIndex = planItems.firstIndex(where: { $0.id == value.id }) {
                planItems[storeIndex].position = index
            }
        }
        save()
    }

    func deletePlanFolder(id: UUID) {
        guard let index = planFolders.firstIndex(where: { $0.id == id }) else { return }
        planFolders[index].deletedAt = Date()
        save()
    }

    func restorePlanFolder(id: UUID) {
        guard let index = planFolders.firstIndex(where: { $0.id == id }) else { return }
        planFolders[index].deletedAt = nil
        save()
    }

    func purgePlanFolder(id: UUID) {
        planFolders.removeAll { $0.id == id }
        planItems.removeAll { $0.folderID == id }
        save()
    }

    func addReport(_ report: GeneratedReport) {
        reports.insert(report, at: 0)
        save()
    }

    func deleteReport(_ id: UUID) {
        reports.removeAll { $0.id == id }
        save()
    }

    private func updatePlanCounts(folderID: UUID) {
        guard let index = planFolders.firstIndex(where: { $0.id == folderID }) else { return }
        let items = planItems.filter { $0.folderID == folderID && $0.deletedAt == nil }
        planFolders[index].itemCount = items.count
        planFolders[index].readCount = items.filter(\.isRead).count
    }

    func deduplicateDoulists() {
        guard doulists.count > 1 else { return }
        var kept: [Doulist] = []
        var alias: [UUID: UUID] = [:]

        func normalizedTitle(_ value: String) -> String {
            value
                .replacingOccurrences(of: "\u{200B}", with: "")
                .replacingOccurrences(of: "\u{FEFF}", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .folding(options: [.diacriticInsensitive, .widthInsensitive], locale: .current)
                .lowercased()
        }

        for list in doulists {
            let existingIndex = kept.firstIndex { candidate in
                guard (candidate.deletedAt == nil) == (list.deletedAt == nil) else { return false }
                if let left = candidate.doubanID, !left.isEmpty,
                   let right = list.doubanID, !right.isEmpty {
                    return left == right
                }
                guard normalizedTitle(candidate.title) == normalizedTitle(list.title),
                      candidate.mediaType == list.mediaType else { return false }
                return true
            }

            guard let existingIndex else {
                kept.append(list)
                continue
            }

            var canonical = kept[existingIndex]
            if canonical.doubanID?.isEmpty != false,
               let remoteID = list.doubanID, !remoteID.isEmpty {
                canonical.doubanID = remoteID
                canonical.title = list.title
            }
            canonical.isFollowing = canonical.isFollowing && list.isFollowing
            canonical.isPublic = canonical.isPublic || list.isPublic
            canonical.updatedAt = max(canonical.updatedAt, list.updatedAt)
            kept[existingIndex] = canonical
            alias[list.id] = canonical.id
        }

        guard !alias.isEmpty else { return }
        for index in doulistItems.indices {
            if let canonical = alias[doulistItems[index].doulistID] {
                doulistItems[index].doulistID = canonical
            }
        }

        var mergedItems: [DoulistItem] = []
        var indexByKey: [String: Int] = [:]
        for item in doulistItems {
            let key = "\(item.doulistID.uuidString)|\(item.mediaType.rawValue)|\(item.subjectID)"
            if let index = indexByKey[key] {
                var existing = mergedItems[index]
                if existing.isReadEdited == true {
                } else if item.isReadEdited == true {
                    existing.isRead = item.isRead
                    existing.isReadEdited = true
                } else {
                    existing.isRead = existing.isRead || item.isRead
                }
                existing.durationMinutes = existing.durationMinutes ?? item.durationMinutes
                existing.pages = existing.pages ?? item.pages
                existing.wordCount = existing.wordCount ?? item.wordCount
                existing.year = existing.year ?? item.year
                existing.releaseDate = existing.releaseDate ?? item.releaseDate
                existing.coverURL = existing.coverURL ?? item.coverURL
                mergedItems[index] = existing
            } else {
                indexByKey[key] = mergedItems.count
                mergedItems.append(item)
            }
        }

        doulists = kept
        doulistItems = mergedItems
        for index in doulists.indices {
            let items = doulistItems.filter { $0.doulistID == doulists[index].id }
            doulists[index].itemCount = items.count
            doulists[index].readCount = items.filter(\.isRead).count
            doulists[index].arts = Array(items.prefix(4).map(\.art))
        }
        save()
    }

    func refreshDoulistStats() {
        for index in doulists.indices {
            let items = doulistItems.filter { $0.doulistID == doulists[index].id }
            doulists[index].itemCount = items.count
            doulists[index].readCount = items.filter(\.isRead).count
            doulists[index].arts = Array(items.prefix(4).map(\.art))
        }
        normalizeDoulistMediaTypes()
        ensureShadowRecords()
        save()
    }

    func updateDoulist(_ doulist: Doulist) {
        guard let index = doulists.firstIndex(where: { $0.id == doulist.id }) else { return }
        var value = doulist
        let items = doulistItems.filter { $0.doulistID == doulist.id }
        value.itemCount = items.count
        value.readCount = items.filter(\.isRead).count
        doulists[index] = value
        save()
    }

    func deleteDoulist(id: UUID) {
        guard let index = doulists.firstIndex(where: { $0.id == id }) else { return }
        doulists[index].deletedAt = Date()
        save()
    }

    func restoreDoulist(id: UUID) {
        guard let index = doulists.firstIndex(where: { $0.id == id }) else { return }
        doulists[index].deletedAt = nil
        save()
    }

    func purgeDoulist(id: UUID) {
        doulists.removeAll { $0.id == id }
        doulistItems.removeAll { $0.doulistID == id }
        save()
    }

    func reorderDoulists(_ ids: [UUID]) {
        let ordered = ids.compactMap { id in doulists.first(where: { $0.id == id }) }
        let selected = Set(ordered.map(\.id))
        guard selected.count > 1 else { return }
        var iterator = ordered.makeIterator()
        doulists = doulists.map { selected.contains($0.id) ? (iterator.next() ?? $0) : $0 }
        save()
    }

    func reorderDoulistItems(_ ids: [UUID]) {
        let ordered = ids.compactMap { id in doulistItems.first(where: { $0.id == id }) }
        let selected = Set(ordered.map(\.id))
        guard selected.count > 1 else { return }
        var iterator = ordered.makeIterator()
        doulistItems = doulistItems.map { selected.contains($0.id) ? (iterator.next() ?? $0) : $0 }
        save()
    }

    func moveDoulist(id: UUID, before targetID: UUID) {
        guard id != targetID,
              let from = doulists.firstIndex(where: { $0.id == id }) else { return }
        let value = doulists.remove(at: from)
        if let to = doulists.firstIndex(where: { $0.id == targetID }) {
            doulists.insert(value, at: to)
        } else {
            doulists.append(value)
        }
        save()
    }

    func moveDoulistItem(id: UUID, before targetID: UUID) {
        guard id != targetID,
              let from = doulistItems.firstIndex(where: { $0.id == id }) else { return }
        let value = doulistItems.remove(at: from)
        if let to = doulistItems.firstIndex(where: { $0.id == targetID }) {
            doulistItems.insert(value, at: to)
        } else {
            doulistItems.append(value)
        }
        save()
    }

    func updateDoulistItem(_ item: DoulistItem) {
        guard let index = doulistItems.firstIndex(where: { $0.id == item.id }) else { return }
        let old = doulistItems[index]
        var value = item
        if value.wordCount != old.wordCount {
            value.wordCountUpdatedAt = value.wordCountUpdatedAt ?? Date()
        } else if value.wordCountUpdatedAt == nil {
            value.wordCountUpdatedAt = old.wordCountUpdatedAt
        }
        if value.durationMinutes != old.durationMinutes {
            value.durationUpdatedAt = value.durationUpdatedAt ?? Date()
        } else if value.durationUpdatedAt == nil {
            value.durationUpdatedAt = old.durationUpdatedAt
        }
        doulistItems[index] = value
        propagateDoulistStats(value)
        ensureShadowRecords()
        syncPlanItemsFromSources()
        markRecordsChanged()
        save()
    }

    // MARK: - Persistence

    private func load() {
        guard let data = try? Data(contentsOf: storeURL) else { return }
        guard let snapshot = try? JSONDecoder().decode(LibrarySnapshot.self, from: data),
              snapshot.version == 1 else {
            preserveUnreadableLibrary(data)
            return
        }
        records = snapshot.records
        doulists = snapshot.doulists
        doulistItems = snapshot.doulistItems
        planFolders = snapshot.planFolders
        planItems = snapshot.planItems
        reports = snapshot.reports
        ignoredSubjects = snapshot.ignoredSubjects ?? []
        purgedRecords = snapshot.purgedRecords ?? []
    }

    private func preserveUnreadableLibrary(_ data: Data) {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let backup = storeURL.deletingLastPathComponent()
            .appendingPathComponent("library-unreadable-\(formatter.string(from: Date())).json")
        try? data.write(to: backup, options: .atomic)
    }

    var currentSnapshot: LibrarySnapshot {
        LibrarySnapshot(
            records: records,
            doulists: doulists,
            doulistItems: doulistItems,
            planFolders: planFolders,
            planItems: planItems,
            reports: reports,
            ignoredSubjects: ignoredSubjects,
            purgedRecords: purgedRecords
        )
    }

    func clearAllData() {
        records = []
        doulists = []
        doulistItems = []
        planFolders = []
        planItems = []
        reports = []
        ignoredSubjects = []
        purgedRecords = []
        markRecordsChanged()
        save()
        CoverStore.removeAllCovers()
    }

    func replace(with snapshot: LibrarySnapshot) {
        records = snapshot.records
        doulists = snapshot.doulists
        doulistItems = snapshot.doulistItems
        planFolders = snapshot.planFolders
        planItems = snapshot.planItems
        if let ignored = snapshot.ignoredSubjects {
            ignoredSubjects = ignored
        }
        if let purged = snapshot.purgedRecords {
            purgedRecords = purged
        }
        if !snapshot.reports.isEmpty {
            reports = snapshot.reports
        }
        deduplicateDoulists()
        save()
        ensureShadowRecords()
        reconcileRecords()
        syncPlanItemsFromSources()
        markRecordsChanged()
    }

    func save() {
        let snapshot = LibrarySnapshot(
            records: records,
            doulists: doulists,
            doulistItems: doulistItems,
            planFolders: planFolders,
            planItems: planItems,
            reports: reports,
            ignoredSubjects: ignoredSubjects,
            purgedRecords: purgedRecords
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(snapshot) {
            try? data.write(to: storeURL, options: .atomic)
        }
    }

    static func dayTitle(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy 年 M 月 d 日"
        let weekdays = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        let weekday = Calendar.current.component(.weekday, from: date) - 1
        return formatter.string(from: date) + " · " + weekdays[max(0, min(6, weekday))]
    }
}

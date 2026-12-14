import Foundation

struct MetadataBackfillResult {
    var summaries = 0
    var ratings = 0
    var failed = 0
    var total = 0
}

@MainActor
enum MetadataBackfillService {
    private static var isRunning = false
    private static let summarySkipKey = "bookfilm.metadata.summarySkip.v2"
    private static let ratingSkipKey = "bookfilm.metadata.ratingSkip.v2"
    private static let requestGap: UInt64 = 1_200_000_000

    private struct TaskItem {
        let media: MediaType
        let subjectID: String
        let needsSummary: Bool
        let needsRating: Bool
        var key: String { "\(media.rawValue)|\(subjectID)" }
    }

    static func run(store: LibraryStore) async -> MetadataBackfillResult {
        guard !isRunning else { return MetadataBackfillResult() }
        isRunning = true
        defer { isRunning = false }
        var result = MetadataBackfillResult()
        var summarySkip = Set(UserDefaults.standard.stringArray(forKey: summarySkipKey) ?? [])
        var ratingSkip = Set(UserDefaults.standard.stringArray(forKey: ratingSkipKey) ?? [])
        let cookie = KeychainStore.loadCookie()

        var grouped: [String: (media: MediaType, subjectID: String)] = [:]
        func collect(_ media: MediaType, _ subjectID: String) {
            guard !subjectID.isEmpty, subjectID.allSatisfy(\.isNumber) else { return }
            grouped["\(media.rawValue)|\(subjectID)"] = (media, subjectID)
        }
        for record in store.activeRecords() { collect(record.mediaType, record.subjectID) }
        for item in store.doulistItems { collect(item.mediaType, item.subjectID) }
        for item in store.planItems where item.deletedAt == nil { collect(item.mediaType, item.subjectID) }

        var tasks: [TaskItem] = []
        for entry in grouped.values {
            let key = "\(entry.media.rawValue)|\(entry.subjectID)"
            let records = store.records.filter {
                !$0.isDeleted && $0.mediaType == entry.media && $0.subjectID == entry.subjectID
            }
            let doulistItems = store.doulistItems.filter {
                $0.mediaType == entry.media && $0.subjectID == entry.subjectID
            }
            let planItems = store.planItems.filter {
                $0.deletedAt == nil && $0.mediaType == entry.media && $0.subjectID == entry.subjectID
            }
            var needsSummary = records.contains { SummaryQuality.isIncomplete($0.summary) }
                || doulistItems.contains { SummaryQuality.isIncomplete($0.summary) }
                || planItems.contains { SummaryQuality.isIncomplete($0.summary) }
            var needsRating = records.contains { $0.communityRating == 0 }
                || doulistItems.contains { $0.communityRating == 0 }
                || planItems.contains { $0.communityRating == 0 }
            if summarySkip.contains(key) { needsSummary = false }
            if ratingSkip.contains(key) { needsRating = false }
            guard needsSummary || needsRating else { continue }
            tasks.append(TaskItem(media: entry.media, subjectID: entry.subjectID,
                                  needsSummary: needsSummary, needsRating: needsRating))
        }
        result.total = tasks.count

        var blockedMedia = Set<String>()
        var consecutiveFailures = 0
        for task in tasks {
            if Task.isCancelled { break }
            if blockedMedia.contains(task.media.rawValue) { continue }

            var failure: SubjectDetailFailure?
            var meta = await SubjectDetailService.fetch(
                subjectID: task.subjectID, media: task.media, typeHint: nil, cookie: cookie,
                failure: { failure = $0 }
            )
            if meta == nil, failure == .rateLimited {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                failure = nil
                meta = await SubjectDetailService.fetch(
                    subjectID: task.subjectID, media: task.media, typeHint: nil, cookie: cookie,
                    failure: { failure = $0 }
                )
            }
            if meta == nil, failure == .rateLimited {
                blockedMedia.insert(task.media.rawValue)
                result.failed += 1
                continue
            }

            guard var meta else {
                consecutiveFailures += 1
                result.failed += 1
                if failure != .network {
                    if task.needsSummary { summarySkip.insert(task.key) }
                    if task.needsRating { ratingSkip.insert(task.key) }
                }
                if failure == .network {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                }
                if consecutiveFailures >= 3 { break }
                continue
            }

            consecutiveFailures = 0
            if meta.summary?.isEmpty != false,
               let fallback = await SubjectDetailService.fetchPageSummary(
                    subjectID: task.subjectID, media: task.media, cookie: cookie
               ) {
                meta.summary = fallback
            }
            let hasCompleteSummary = meta.summary.map { !SummaryQuality.isIncomplete($0) } ?? false
            _ = store.applyMetadata(
                mediaType: task.media,
                subjectID: task.subjectID,
                summary: meta.summary,
                communityRating: meta.communityRating
            )
            if task.needsSummary {
                if hasCompleteSummary {
                    result.summaries += 1
                    summarySkip.remove(task.key)
                } else {
                    summarySkip.insert(task.key)
                }
            }
            if task.needsRating {
                if (meta.communityRating ?? 0) > 0 {
                    result.ratings += 1
                    ratingSkip.remove(task.key)
                } else {
                    ratingSkip.insert(task.key)
                }
            }
            try? await Task.sleep(nanoseconds: requestGap)
        }

        UserDefaults.standard.set(Array(summarySkip).sorted(), forKey: summarySkipKey)
        UserDefaults.standard.set(Array(ratingSkip).sorted(), forKey: ratingSkipKey)
        return result
    }
}

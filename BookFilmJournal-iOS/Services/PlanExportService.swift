import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

@MainActor
enum PlanExportService {
    static func makePNG(
        folder: PlanFolder,
        items: [PlanItem],
        dark: Bool,
        library: LibraryStore? = nil,
        top250: Top250Store? = nil
    ) async -> URL? {
        #if canImport(UIKit)
        let rows = makeRows(items: items, library: library, top250: top250)
        let covers = await loadCovers(rows: rows, library: library)
        let canvas = PlanExportCanvas(folder: folder, rows: rows, covers: covers, dark: dark)
        let renderer = ImageRenderer(content: canvas)
        renderer.scale = 2
        guard let image = renderer.uiImage, let data = image.pngData() else { return nil }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let directory = base.appendingPathComponent("BookFilmJournal", isDirectory: true)
            .appendingPathComponent("Reports", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let safeTitle = folder.title
            .replacingOccurrences(of: "/", with: "／")
            .replacingOccurrences(of: ":", with: "：")
            .replacingOccurrences(of: "?", with: "？")
            .replacingOccurrences(of: "*", with: "＊")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let url = directory.appendingPathComponent("\(safeTitle.isEmpty ? "书影记录海报" : safeTitle).png")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
        #else
        return nil
        #endif
    }

    #if canImport(UIKit)
    private static func makeRows(
        items: [PlanItem],
        library: LibraryStore?,
        top250: Top250Store?
    ) -> [PlanExportRow] {
        items.map { item in
            let matched = library?.record(subjectID: item.subjectID, mediaType: item.mediaType)
            let myRating = (item.isRead || matched?.status == .done) ? (matched?.rating ?? 0) : 0
            let communityRating = item.communityRating > 0
                ? item.communityRating
                : (matched?.communityRating ?? 0)
            return PlanExportRow(
                item: item,
                title: item.displayTitle,
                meta: detailText(for: item, record: matched),
                readStatus: item.readStatusLabel,
                isRead: item.isRead,
                myRating: myRating,
                communityRating: communityRating,
                topRank: top250?.rank(media: item.mediaType, subjectID: item.subjectID) ?? 0
            )
        }
    }

    private static func detailText(for item: PlanItem, record: MediaRecord?) -> String {
        var stats = item.statsText
        for prefix in [L10n.Plan.watched, L10n.Plan.unwatched, L10n.Plan.read, L10n.Plan.unread] {
            if stats.hasPrefix(prefix) {
                stats = stats.replacingOccurrences(of: "\(prefix) · ", with: "")
                break
            }
        }
        if item.mediaType == .movie, stats.isEmpty || stats == L10n.Plan.durationUnset {
            stats = record?.durationText ?? L10n.Plan.durationUnset
        }
        let release = item.mediaType == .movie
            ? (item.releaseDate ?? record?.releaseDate ?? record?.year)
            : nil
        return [release, stats].compactMap { value in
            guard let value, !value.isEmpty else { return nil }
            return value
        }.joined(separator: " · ")
    }

    private static func loadCovers(rows: [PlanExportRow], library: LibraryStore?) async -> [UUID: UIImage] {
        var covers: [UUID: UIImage] = [:]
        var pending: [(id: UUID, url: String, key: String)] = []

        for row in rows {
            let item = row.item
            let localKey: String?
            let remote: String?
            if let library {
                if let record = library.record(subjectID: item.subjectID, mediaType: item.mediaType) {
                    localKey = record.coverLocalKey
                    remote = record.coverRemoteURL
                } else {
                    localKey = item.subjectID
                    remote = item.coverURL
                }
            } else {
                localKey = item.subjectID
                remote = item.coverURL
            }
            if let localKey, !localKey.isEmpty,
               let local = CoverStore.cachedThumbnail(for: localKey, maxPixelSize: 1080) {
                covers[item.id] = local
                continue
            }
            if let remote, !remote.isEmpty {
                pending.append((item.id, remote, localKey ?? item.subjectID))
            }
        }

        let batchSize = 4
        var offset = 0
        while offset < pending.count {
            let batch = Array(pending[offset..<min(offset + batchSize, pending.count)])
            await withTaskGroup(of: (UUID, UIImage?).self) { group in
                for entry in batch {
                    group.addTask {
                        let image = await CoverStore.highResolutionImage(
                            urlString: entry.url,
                            key: entry.key
                        )
                        return (entry.id, image)
                    }
                }
                for await (id, image) in group {
                    if let image { covers[id] = image }
                }
            }
            offset += batchSize
        }
        return covers
    }
    #endif
}

#if canImport(UIKit)
private struct PlanExportRow {
    let item: PlanItem
    let title: String
    let meta: String
    let readStatus: String
    let isRead: Bool
    let myRating: Int
    let communityRating: Double
    let topRank: Int
}

private struct PlanExportPalette {
    let dark: Bool

    var bg: Color { dark ? Theme.reportBG : Theme.reportLightBG }
    var panel: Color { dark ? Theme.reportCard : Color(hex: 0xFFFDF8) }
    var line: Color { dark ? Theme.reportLine : Color(hex: 0xE6DECD) }
    var text: Color { dark ? Theme.reportText : Theme.reportLightText }
    var gold: Color { dark ? Theme.reportGold : Theme.reportLightGold }
    var goldSoft: Color { dark ? Color(hex: 0x30291A) : Color(hex: 0xF9ECD2) }
    var goldBorder: Color { dark ? Color(hex: 0x554727) : Color(hex: 0xE7CFA2) }
    var muted: Color { dark ? Theme.reportMuted : Theme.reportLightMuted }
    var read: Color { dark ? Color(hex: 0x94C477) : Color(hex: 0x688A4A) }
    var readSoft: Color { dark ? Color(hex: 0x28321E) : Color(hex: 0xEDF2E3) }
    var wish: Color { dark ? Color(hex: 0xE2A46C) : Color(hex: 0xB86F30) }
    var wishSoft: Color { dark ? Color(hex: 0x392A1B) : Color(hex: 0xF9EEE3) }
}

private struct PlanExportCanvas: View {
    let folder: PlanFolder
    let rows: [PlanExportRow]
    let covers: [UUID: UIImage]
    let dark: Bool

    private var palette: PlanExportPalette { PlanExportPalette(dark: dark) }
    private var readCount: Int { rows.filter(\.isRead).count }
    private var progress: Double {
        rows.isEmpty ? 0 : Double(readCount) / Double(rows.count)
    }
    private var dateText: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy 年 M 月 d 日"
        return formatter.string(from: Date())
    }

    var body: some View {
        let p = palette
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 7) {
                    Text(L10n.Plan.exportTitle)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(p.gold)
                        .tracking(2)
                    Text(folder.title)
                        .font(.system(size: 34, weight: .heavy))
                        .foregroundStyle(p.text)
                        .lineLimit(2)
                    if !folder.note.isEmpty {
                        Text(folder.note)
                            .font(.system(size: 15))
                            .foregroundStyle(p.muted)
                            .lineLimit(2)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 5) {
                    Text("\(Int((progress * 100).rounded()))%")
                        .font(.system(size: 42, weight: .heavy))
                        .foregroundStyle(p.gold)
                    Text("\(folder.mediaType.doneLabel) \(readCount) / \(rows.count) \(folder.mediaType.noun)")
                        .font(.system(size: 14))
                        .foregroundStyle(p.muted)
                }
            }
            .padding(.horizontal, 30)
            .padding(.top, 28)
            .padding(.bottom, 18)

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(p.line)
                    Capsule().fill(p.gold).frame(width: proxy.size.width * progress)
                }
            }
            .frame(height: 8)
            .padding(.horizontal, 30)
            .padding(.bottom, 22)

            VStack(spacing: 10) {
                ForEach(Array(rows.enumerated()), id: \.element.item.id) { index, row in
                    rowView(index: index, row: row)
                }
            }
            .padding(.horizontal, 30)
            .padding(.bottom, 16)

            HStack {
                Text(L10n.Plan.exportSource(folder.mediaType.label))
                Spacer()
                Text(dateText)
            }
            .font(.system(size: 12))
            .foregroundStyle(p.muted)
            .padding(.horizontal, 30)
            .padding(.vertical, 24)
        }
        .frame(width: 900)
        .background(p.bg)
        .environment(\.colorScheme, dark ? .dark : .light)
    }

    private func rowView(index: Int, row: PlanExportRow) -> some View {
        let p = palette
        return HStack(alignment: .center, spacing: 14) {
            Text(String(format: "%02d", index + 1))
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(p.muted)
                .frame(width: 28, alignment: .leading)

            Group {
                if let cover = covers[row.item.id] {
                    Image(uiImage: cover)
                        .resizable()
                        .scaledToFill()
                } else {
                    PosterArtwork(art: row.item.art)
                }
            }
            .frame(width: 72, height: 108)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

            VStack(alignment: .leading, spacing: 7) {
                Text(row.title)
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(p.text)
                    .lineLimit(2)

                if !row.meta.isEmpty {
                    Text(row.meta)
                        .font(.system(size: 14))
                        .foregroundStyle(p.muted)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .trailing, spacing: 7) {
                Text(row.readStatus)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(row.isRead ? p.read : p.wish)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(row.isRead ? p.readSoft : p.wishSoft)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                if row.topRank > 0 {
                    Text("TOP250 #\(row.topRank)")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(p.gold)
                        .padding(.horizontal, 6)
                        .frame(height: 18)
                        .background(p.goldSoft)
                        .overlay(Capsule().stroke(p.goldBorder, lineWidth: 1))
                        .clipShape(Capsule())
                }

                if row.myRating > 0 {
                    Text("★\(row.myRating)")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(p.gold)
                } else if row.communityRating > 0 {
                    Text("豆瓣 \(String(format: "%.1f", row.communityRating))")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(p.gold)
                }
            }
            .frame(width: 132, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(p.panel)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(p.line, lineWidth: 1)
        )
    }
}
#endif

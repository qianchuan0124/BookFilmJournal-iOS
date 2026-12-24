import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

@MainActor
enum BookNotesExportService {
    struct BookShareInfo: Equatable {
        var authors: String = ""
        var intro: String = ""
        var myRating: Int = 0
        var doubanRating: Double = 0
        var top250Rank: Int = 0

        var subtitle: String {
            let cleanAuthor = BookNotesService.sanitizedAuthors(authors)
            let cleanIntro = BookNotesExportService.sanitizedBookIntro(intro)
            if !cleanAuthor.isEmpty && !cleanIntro.isEmpty {
                return cleanIntro.contains(cleanAuthor) ? cleanIntro : "\(cleanAuthor) · \(cleanIntro)"
            }
            return cleanAuthor.isEmpty ? cleanIntro : cleanAuthor
        }
    }

    static func sanitizedBookIntro(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let parts = trimmed
            .split(separator: "/")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !isPriceSegment($0) }
        return parts.joined(separator: " / ")
    }

    private static func isPriceSegment(_ segment: String) -> Bool {
        let patterns = [
            #"^(?:定价\s*[:：]?\s*)?(?:CNY|RMB|USD|HKD|TWD|NTD|NT\$|HK\$|US\$|GBP|EUR|JPY|¥|￥|\$|£|€)\s*\d+(?:\.\d+)?(?:\s*元)?$"#,
            #"^(?:定价\s*[:：]?\s*)?\d+(?:\.\d+)?\s*(?:元|块|圆|CNY|RMB|USD|HKD|TWD|港币|台币|美元|日元|欧元|英镑)$"#,
            #"^定价\s*[:：]?\s*\d+(?:\.\d+)?$"#,
            #"^\d{1,3}\.\d{1,2}$"#,
        ]
        let range = NSRange(segment.startIndex..., in: segment)
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
               regex.firstMatch(in: segment, range: range) != nil {
                return true
            }
        }
        return false
    }

    static func shareInfo(
        title: String,
        authors: String,
        library: LibraryStore? = nil,
        top250: Top250Store? = nil
    ) -> (info: BookShareInfo, record: MediaRecord?) {
        var info = BookShareInfo(authors: authors.trimmingCharacters(in: .whitespacesAndNewlines))
        let matched = library?.matchedRecord(mediaType: .book, subjectID: "", title: title)
        if let matched {
            info.intro = matched.intro.trimmingCharacters(in: .whitespacesAndNewlines)
            info.myRating = max(0, min(5, matched.rating))
            info.doubanRating = matched.communityRating
            let sid = matched.subjectID.trimmingCharacters(in: .whitespacesAndNewlines)
            if let top250, !sid.isEmpty {
                info.top250Rank = top250.rank(media: .book, subjectID: sid)
                if info.doubanRating <= 0 {
                    info.doubanRating = top250.items(media: .book).first(where: { $0.subjectID == sid })?.rating ?? 0
                }
            }
        }
        return (info, matched)
    }

    static func makeSingleNotePNG(
        note: BookNote,
        title: String? = nil,
        dark: Bool,
        library: LibraryStore? = nil,
        top250: Top250Store? = nil
    ) async -> URL? {
        #if canImport(UIKit)
        let resolvedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayTitle = (resolvedTitle?.isEmpty == false) ? resolvedTitle! : note.title
        let resolved = shareInfo(title: displayTitle, authors: note.authors, library: library, top250: top250)
        let coverImage = await loadCover(for: resolved.record)
        let canvas = SingleNoteExportCanvas(
            title: displayTitle,
            note: note,
            bookInfo: resolved.info,
            cover: coverImage,
            art: resolved.record?.art ?? .bookCream,
            dark: dark
        )
        let renderer = ImageRenderer(content: canvas)
        renderer.scale = 2
        guard let image = renderer.uiImage, let data = image.pngData() else { return nil }
        return writePNG(data: data, rawName: "\(displayTitle)-读书笔记")
        #else
        return nil
        #endif
    }

    static func makeBookNotesPNG(
        title: String,
        authors: String,
        notes: [BookNote],
        dark: Bool,
        library: LibraryStore? = nil,
        top250: Top250Store? = nil
    ) async -> URL? {
        #if canImport(UIKit)
        guard !notes.isEmpty else { return nil }
        let resolved = shareInfo(title: title, authors: authors, library: library, top250: top250)
        let coverImage = await loadCover(for: resolved.record)
        let canvas = BookNotesTimelineCanvas(
            title: title,
            bookInfo: resolved.info,
            notes: notes,
            cover: coverImage,
            art: resolved.record?.art ?? .bookCream,
            dark: dark
        )
        let renderer = ImageRenderer(content: canvas)
        renderer.scale = 2
        guard let image = renderer.uiImage, let data = image.pngData() else { return nil }
        return writePNG(data: data, rawName: "\(title)-全部笔记")
        #else
        return nil
        #endif
    }

    #if canImport(UIKit)
    private static func writePNG(data: Data, rawName: String) -> URL? {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let directory = base.appendingPathComponent("BookFilmJournal", isDirectory: true)
            .appendingPathComponent("Reports", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let safeTitle = rawName
            .replacingOccurrences(of: "/", with: "／")
            .replacingOccurrences(of: ":", with: "：")
            .replacingOccurrences(of: "?", with: "？")
            .replacingOccurrences(of: "*", with: "＊")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let url = directory.appendingPathComponent("\(safeTitle.isEmpty ? "读书笔记" : safeTitle).png")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    private static func loadCover(for record: MediaRecord?) async -> UIImage? {
        guard let record else { return nil }
        if let key = record.coverLocalKey, let local = CoverStore.cachedImage(for: key) {
            return local
        }
        guard let raw = record.coverRemoteURL?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              let url = URL(string: raw) else {
            return nil
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.setValue("https://book.douban.com/", forHTTPHeaderField: "Referer")
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let image = UIImage(data: data) else {
            return nil
        }
        return image
    }

    private struct Palette {
        let bg: Color
        let panel: Color
        let text: Color
        let muted: Color
        let dim: Color
        let gold: Color
        let goldSoft: Color
        let goldBorder: Color
        let line: Color

        init(dark: Bool) {
            if dark {
                bg = Theme.reportBG
                panel = Theme.reportCard
                text = Theme.reportText
                muted = Theme.reportMuted
                dim = Color(hex: 0x70798C)
                gold = Theme.reportGold
                goldSoft = Theme.reportGold.opacity(0.13)
                goldBorder = Theme.reportGold.opacity(0.36)
                line = Theme.reportLine
            } else {
                bg = Theme.reportLightBG
                panel = Color(hex: 0xFFFCF6)
                text = Theme.reportLightText
                muted = Color(hex: 0x5E574A)
                dim = Theme.reportLightMuted
                gold = Theme.reportLightGold
                goldSoft = Color(hex: 0xB8860B).opacity(0.09)
                goldBorder = Color(hex: 0xB8860B).opacity(0.30)
                line = Color(hex: 0xE7DFD2)
            }
        }
    }

    static func locationLabel(for note: BookNote) -> String? {
        let page = note.page.trimmingCharacters(in: .whitespacesAndNewlines)
        if !page.isEmpty {
            return page.allSatisfy(\.isNumber) ? "第 \(page) 页" : page
        }
        let loc = note.location.trimmingCharacters(in: .whitespacesAndNewlines)
        if !loc.isEmpty,
           !loc.lowercased().hasPrefix("epubcfi("),
           !loc.contains("!/") {
            return loc
        }
        return nil
    }

    static func timelineMetaText(for note: BookNote) -> String {
        if let loc = locationLabel(for: note) {
            return "\(loc) · \(note.kindLabel)"
        }
        return note.kindLabel
    }

    // MARK: - Shared Header Helpers (aligned with desktop note_share.py)

    private struct WrapFlowLayout: Layout {
        var spacing: CGFloat = 6
        var lineSpacing: CGFloat = 5

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let maxWidth = proposal.width ?? .infinity
            var x: CGFloat = 0
            var y: CGFloat = 0
            var lineHeight: CGFloat = 0
            var usedWidth: CGFloat = 0

            for subview in subviews {
                let size = subview.sizeThatFits(.unspecified)
                if x > 0 && x + size.width > maxWidth {
                    x = 0
                    y += lineHeight + lineSpacing
                    lineHeight = 0
                }
                x += size.width + spacing
                usedWidth = max(usedWidth, x - spacing)
                lineHeight = max(lineHeight, size.height)
            }
            return CGSize(width: maxWidth.isFinite ? maxWidth : usedWidth, height: y + lineHeight)
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            var x = bounds.minX
            var y = bounds.minY
            var lineHeight: CGFloat = 0

            for subview in subviews {
                let size = subview.sizeThatFits(.unspecified)
                if x > bounds.minX && x + size.width > bounds.maxX {
                    x = bounds.minX
                    y += lineHeight + lineSpacing
                    lineHeight = 0
                }
                subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
                lineHeight = max(lineHeight, size.height)
            }
        }
    }

    private struct SharePill: View {
        enum Style {
            case neutral
            case gold
            case rank
        }

        let text: String
        var starText: String? = nil
        var style: Style = .neutral
        let p: Palette
        let dark: Bool

        var body: some View {
            HStack(spacing: 3) {
                Text(text)
                if let starText {
                    Text(starText)
                        .foregroundStyle(p.gold)
                        .tracking(0.3)
                }
            }
            .font(.system(size: 9.5, weight: style == .rank ? .bold : (style == .gold ? .semibold : .regular)))
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, 7.5)
            .padding(.vertical, 3)
            .background(backgroundView)
            .clipShape(Capsule())
        }

        private var foregroundColor: Color {
            switch style {
            case .rank:
                return dark ? Color(hex: 0x171A20) : .white
            case .gold:
                return p.gold
            case .neutral:
                return dark ? Color(hex: 0xB7BECB) : Color(hex: 0x575046)
            }
        }

        @ViewBuilder
        private var backgroundView: some View {
            switch style {
            case .rank:
                LinearGradient(
                    colors: dark ? [Color(hex: 0xE5B45F), Color(hex: 0xC98A22)] : [Color(hex: 0xC98A22), Color(hex: 0xB47A18)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            case .gold:
                p.goldSoft
            case .neutral:
                dark ? Color.white.opacity(0.065) : Color.black.opacity(0.045)
            }
        }
    }

    private static func bookCoverView(cover: UIImage?, art: PosterArt, size: CGSize, p: Palette, dark: Bool) -> some View {
        Group {
            if let cover {
                Image(uiImage: cover)
                    .resizable()
                    .scaledToFill()
            } else {
                PosterArtwork(art: art)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(p.goldBorder, lineWidth: 1))
        .shadow(color: .black.opacity(dark ? 0.30 : 0.12), radius: 5, y: 2)
    }

    @ViewBuilder
    private static func bookMetadataPills(info: BookShareInfo, p: Palette, dark: Bool) -> some View {
        if info.top250Rank > 0 {
            SharePill(text: "豆瓣读书 Top250 · No.\(info.top250Rank)", style: .rank, p: p, dark: dark)
        }
        if info.doubanRating > 0 {
            SharePill(text: String(format: "豆瓣 %.1f", info.doubanRating), style: .gold, p: p, dark: dark)
        }
        if info.myRating > 0 {
            let stars = String(repeating: "★", count: info.myRating) + String(repeating: "☆", count: 5 - info.myRating)
            SharePill(text: "我的评分", starText: stars, style: .neutral, p: p, dark: dark)
        }
    }

    // MARK: - Option A: Single Note Editorial Card

    private struct SingleNoteExportCanvas: View {
        let title: String
        let note: BookNote
        let bookInfo: BookShareInfo
        let cover: UIImage?
        let art: PosterArt
        let dark: Bool

        private var p: Palette { Palette(dark: dark) }

        var body: some View {
            let primaryText = note.selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
            let annotationText = note.note.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayQuote = primaryText.isEmpty ? annotationText : primaryText
            let displayNote = primaryText.isEmpty ? "" : annotationText
            let subtitle = bookInfo.subtitle

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 14) {
                    BookNotesExportService.bookCoverView(
                        cover: cover,
                        art: art,
                        size: CGSize(width: 70, height: 100),
                        p: p,
                        dark: dark
                    )

                    VStack(alignment: .leading, spacing: 5) {
                        Text("BOOK NOTE · 读书笔记摘录")
                            .font(.system(size: 9, weight: .bold))
                            .tracking(1.0)
                            .foregroundStyle(p.gold)

                        Text("《\(title)》")
                            .font(.system(size: 16.5, weight: .bold, design: dark ? .default : .serif))
                            .foregroundStyle(p.text)
                            .lineLimit(2)

                        if !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.system(size: 10.5))
                                .foregroundStyle(p.muted)
                                .lineLimit(2)
                                .lineSpacing(1.5)
                        }

                        WrapFlowLayout(spacing: 5, lineSpacing: 5) {
                            BookNotesExportService.bookMetadataPills(info: bookInfo, p: p, dark: dark)
                            SharePill(text: note.source.label, style: .neutral, p: p, dark: dark)
                        }
                        .padding(.top, 2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.bottom, 14)

                Rectangle()
                    .fill(p.line)
                    .frame(height: 1)

                VStack(alignment: .leading, spacing: 0) {
                    Text("“")
                        .font(.system(size: 30, weight: .bold, design: .serif))
                        .foregroundStyle(p.gold.opacity(0.6))
                        .frame(height: 22, alignment: .topLeading)

                    if !displayQuote.isEmpty {
                        Text(displayQuote)
                            .font(.system(size: 14.5))
                            .foregroundStyle(p.text)
                            .lineSpacing(5.5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 2)
                    }

                    if !displayNote.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("批注")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(p.gold)
                            Text(displayNote)
                                .font(.system(size: 12.5))
                                .foregroundStyle(p.muted)
                                .lineSpacing(4.5)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(p.goldSoft)
                        .overlay(alignment: .leading) {
                            Rectangle()
                                .fill(p.gold)
                                .frame(width: 2.5)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .padding(.top, 14)
                    }
                }
                .padding(16)
                .background(p.panel)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(p.line, lineWidth: 1))
                .padding(.top, 14)

                Rectangle()
                    .fill(p.line)
                    .frame(height: 1)
                    .padding(.top, 16)

                HStack(spacing: 8) {
                    Text(BookNotesExportService.locationLabel(for: note) ?? note.kindLabel)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text("\(note.dateText) · 书影手记")
                        .lineLimit(1)
                }
                .font(.system(size: 10.5))
                .foregroundStyle(p.dim)
                .padding(.top, 11)
            }
            .padding(22)
            .frame(width: 390, alignment: .leading)
            .background(p.bg)
        }
    }

    // MARK: - Option A2: Whole Book Editorial Gold Timeline

    private struct BookNotesTimelineCanvas: View {
        let title: String
        let bookInfo: BookShareInfo
        let notes: [BookNote]
        let cover: UIImage?
        let art: PosterArt
        let dark: Bool

        private var p: Palette { Palette(dark: dark) }

        private var sourceSummary: String {
            let labels = Array(Set(notes.map { $0.source.label })).sorted()
            return labels.joined(separator: " / ")
        }

        private var dateRangeText: String {
            let dates = notes.map(\.dateText).filter { !$0.isEmpty }.sorted()
            guard let first = dates.first, let last = dates.last else { return "" }
            return first == last ? first : "\(first) ~ \(last)"
        }

        var body: some View {
            let subtitle = bookInfo.subtitle

            VStack(alignment: .leading, spacing: 0) {
                // Hero Card
                HStack(alignment: .center, spacing: 14) {
                    BookNotesExportService.bookCoverView(
                        cover: cover,
                        art: art,
                        size: CGSize(width: 72, height: 104),
                        p: p,
                        dark: dark
                    )

                    VStack(alignment: .leading, spacing: 5) {
                        Text("BOOK NOTES · 读书笔记归档")
                            .font(.system(size: 9, weight: .bold))
                            .tracking(1.0)
                            .foregroundStyle(p.gold)

                        Text("《\(title)》")
                            .font(.system(size: 17, weight: .bold, design: dark ? .default : .serif))
                            .foregroundStyle(p.text)
                            .lineLimit(2)

                        if !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.system(size: 10.5))
                                .foregroundStyle(p.muted)
                                .lineLimit(2)
                                .lineSpacing(1.5)
                        }

                        WrapFlowLayout(spacing: 5, lineSpacing: 5) {
                            BookNotesExportService.bookMetadataPills(info: bookInfo, p: p, dark: dark)
                            SharePill(text: "共 \(notes.count) 条", style: .gold, p: p, dark: dark)
                            SharePill(text: sourceSummary, style: .neutral, p: p, dark: dark)
                        }
                        .padding(.top, 2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(14)
                .background(p.panel)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(p.line, lineWidth: 1))

                // Gold Timeline List
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(notes.enumerated()), id: \.element.id) { index, item in
                        timelineRow(
                            item,
                            isFirst: index == 0,
                            isLast: index == notes.count - 1
                        )
                    }
                }
                .padding(.top, 16)

                Rectangle()
                    .fill(p.line)
                    .frame(height: 1)
                    .padding(.top, 16)

                HStack(spacing: 8) {
                    Text(dateRangeText.isEmpty ? sourceSummary : dateRangeText)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text("书影手记")
                }
                .font(.system(size: 10.5))
                .foregroundStyle(p.dim)
                .padding(.top, 10)
            }
            .padding(20)
            .frame(width: 390, alignment: .leading)
            .background(p.bg)
        }

        private func timelineRow(_ item: BookNote, isFirst: Bool, isLast: Bool) -> some View {
            let primaryText = item.selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
            let annotationText = item.note.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayQuote = primaryText.isEmpty ? annotationText : primaryText
            let displayNote = primaryText.isEmpty ? "" : annotationText
            let hasNote = !displayNote.isEmpty
            let railCenterX: CGFloat = 7
            let dotCenterY: CGFloat = 7

            return VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(item.dateText)
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(p.gold)
                    Spacer(minLength: 0)
                    Text(BookNotesExportService.timelineMetaText(for: item))
                        .font(.system(size: 10.5))
                        .foregroundStyle(p.dim)
                        .lineLimit(1)
                }

                VStack(alignment: .leading, spacing: 8) {
                    if !displayQuote.isEmpty {
                        Text(displayQuote)
                            .font(.system(size: 12.5))
                            .foregroundStyle(p.text)
                            .lineSpacing(4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if hasNote {
                        Text(displayNote)
                            .font(.system(size: 12))
                            .foregroundStyle(p.muted)
                            .lineSpacing(3.5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(p.goldSoft)
                            .overlay(alignment: .leading) {
                                Rectangle()
                                    .fill(p.gold)
                                    .frame(width: 2)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                }
                .padding(11)
                .background(p.panel)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(p.line, lineWidth: 1))
            }
            .padding(.leading, 22)
            .padding(.bottom, isLast ? 0 : 14)
            .background(alignment: .leading) {
                if !(isFirst && isLast) {
                    VStack(spacing: 0) {
                        Rectangle()
                            .fill(p.goldBorder)
                            .frame(width: 1.5)
                            .frame(height: isLast ? dotCenterY : nil)
                            .frame(maxHeight: isLast ? nil : .infinity)
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, isFirst ? dotCenterY : 0)
                    .padding(.leading, railCenterX - 0.75)
                }
            }
            .overlay(alignment: .topLeading) {
                ZStack {
                    if hasNote {
                        Circle()
                            .fill(p.goldSoft)
                            .frame(width: 14, height: 14)
                        Circle()
                            .fill(p.gold)
                            .frame(width: 7.5, height: 7.5)
                    } else {
                        Circle()
                            .fill(p.bg)
                            .frame(width: 8, height: 8)
                        Circle()
                            .stroke(p.gold, lineWidth: 1.75)
                            .frame(width: 8, height: 8)
                    }
                }
                .frame(width: 14, height: 14)
            }
        }
    }
    #endif
}

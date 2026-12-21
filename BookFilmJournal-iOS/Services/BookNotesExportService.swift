import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

@MainActor
enum BookNotesExportService {
    static func makeSingleNotePNG(
        note: BookNote,
        dark: Bool
    ) async -> URL? {
        #if canImport(UIKit)
        let canvas = SingleNoteExportCanvas(note: note, dark: dark)
        let renderer = ImageRenderer(content: canvas)
        renderer.scale = 2
        guard let image = renderer.uiImage, let data = image.pngData() else { return nil }
        return writePNG(data: data, rawName: "\(note.title)-读书笔记")
        #else
        return nil
        #endif
    }

    static func makeBookNotesPNG(
        title: String,
        authors: String,
        notes: [BookNote],
        dark: Bool,
        library: LibraryStore? = nil
    ) async -> URL? {
        #if canImport(UIKit)
        guard !notes.isEmpty else { return nil }
        let matched = library?.matchedRecord(mediaType: .book, subjectID: "", title: title)
        let coverImage = await loadCover(for: matched)
        let canvas = BookNotesTimelineCanvas(
            title: title,
            authors: authors,
            notes: notes,
            cover: coverImage,
            art: matched?.art ?? .bookCream,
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

    // MARK: - Option A: Single Note Editorial Card

    private struct SingleNoteExportCanvas: View {
        let note: BookNote
        let dark: Bool

        private var p: Palette { Palette(dark: dark) }

        var body: some View {
            let primaryText = note.selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
            let annotationText = note.note.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayQuote = primaryText.isEmpty ? annotationText : primaryText
            let displayNote = primaryText.isEmpty ? "" : annotationText

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center) {
                    Text("READING NOTE")
                        .font(.system(size: 9.5, weight: .bold))
                        .tracking(1.4)
                        .foregroundStyle(p.gold)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).stroke(p.goldBorder, lineWidth: 1))
                    Spacer(minLength: 0)
                    Text(note.source.label)
                        .font(.system(size: 11))
                        .foregroundStyle(p.dim)
                }

                Text("《\(note.title)》")
                    .font(.system(size: 20, weight: .bold, design: dark ? .default : .serif))
                    .foregroundStyle(p.text)
                    .lineSpacing(3)
                    .padding(.top, 14)

                if !note.authors.isEmpty {
                    Text(note.authors)
                        .font(.system(size: 12))
                        .foregroundStyle(p.muted)
                        .padding(.top, 4)
                }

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
                .padding(.top, 16)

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
        let authors: String
        let notes: [BookNote]
        let cover: UIImage?
        let art: PosterArt
        let dark: Bool

        private var p: Palette { Palette(dark: dark) }

        private var noteCount: Int {
            notes.filter { !$0.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
        }

        private var highlightCount: Int {
            notes.count - noteCount
        }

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
            VStack(alignment: .leading, spacing: 0) {
                // Hero Card
                HStack(alignment: .center, spacing: 13) {
                    Group {
                        if let cover {
                            Image(uiImage: cover)
                                .resizable()
                                .scaledToFill()
                        } else {
                            PosterArtwork(art: art)
                        }
                    }
                    .frame(width: 54, height: 78)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(p.goldBorder, lineWidth: 1))
                    .shadow(color: .black.opacity(dark ? 0.25 : 0.10), radius: 5, y: 2)

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .center) {
                            Text("READING NOTES")
                                .font(.system(size: 9.5, weight: .bold))
                                .tracking(1.2)
                                .foregroundStyle(p.gold)
                            Spacer(minLength: 0)
                            Text("共 \(notes.count) 条")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(p.gold)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(p.goldSoft)
                                .clipShape(Capsule())
                                .overlay(Capsule().stroke(p.goldBorder, lineWidth: 1))
                        }

                        Text("《\(title)》")
                            .font(.system(size: 17, weight: .bold, design: dark ? .default : .serif))
                            .foregroundStyle(p.text)
                            .lineLimit(2)

                        if !authors.isEmpty {
                            Text(authors)
                                .font(.system(size: 11.5))
                                .foregroundStyle(p.muted)
                                .lineLimit(1)
                        }

                        Text("划线 \(highlightCount) · 批注 \(noteCount) · \(sourceSummary)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(p.dim)
                            .lineLimit(1)
                    }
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

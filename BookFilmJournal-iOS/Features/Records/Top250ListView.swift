import SwiftUI

struct Top250ListView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(Top250Store.self) private var top250
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    let media: MediaType
    let currentSubjectID: String

    @State private var didFinishRefresh = false

    private var entries: [Top250Entry] { top250.items(media: media) }

    private var title: String {
        media == .book ? L10n.Records.top250BookTitle : L10n.Records.top250MovieTitle
    }

    var body: some View {
        let currentEntries = entries
        let statuses = currentEntries.isEmpty ? [:] : store.top250Statuses(mediaType: media, entries: currentEntries)
        let readCount = statuses.values.filter { $0 == .done }.count
        VStack(spacing: 0) {
            SheetGrabber()
            SheetHeader(
                title: title,
                leftTitle: L10n.Common.close,
                onLeft: { dismiss() }
            )

            VStack(alignment: .leading, spacing: 8) {
                if !currentEntries.isEmpty {
                    Text(L10n.Records.top250ReadSummary(
                        media.doneLabel,
                        String(describing: readCount),
                        media.noun,
                        String(describing: currentEntries.count),
                        media.noun
                    ))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Theme.goldDeep)
                }
                Text(L10n.Records.top250Hint)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.text3)
                    .lineSpacing(3)
                tableHeader
            }
            .padding(.leading, 24)
            .padding(.trailing, 28)
            .padding(.top, 4)

            if currentEntries.isEmpty {
                if !didFinishRefresh || top250.isRefreshing {
                    ProgressView(L10n.Records.top250Loading)
                        .tint(Theme.gold)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "list.number")
                            .font(.system(size: 28, weight: .regular))
                            .foregroundStyle(Theme.text4)
                        Text(L10n.Records.top250Empty)
                            .font(.appBodySmall)
                            .foregroundStyle(Theme.text3)
                        Button(L10n.Records.top250Retry) {
                            Task { await reload() }
                        }
                        .buttonStyle(OutlineButtonStyle(height: 38, radius: 10, font: .system(size: 14, weight: .semibold)))
                        .frame(width: 104)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(currentEntries) { entry in
                                row(entry, status: statuses[entry.id])
                                    .id(entry.id)
                            }
                        }
                        .padding(.leading, 24)
                        .padding(.trailing, 28)
                        .padding(.bottom, 24)
                    }
                    .scrollIndicators(.hidden)
                    .onAppear { scrollToCurrent(proxy: proxy) }
                    .onChange(of: currentEntries.count) { _, _ in
                        scrollToCurrent(proxy: proxy)
                    }
                }
            }
        }
        .background(Theme.sheet.ignoresSafeArea())
        .task { await reload() }
    }

    private var tableHeader: some View {
        HStack(spacing: 8) {
            Text(L10n.Records.top250ColumnRank)
                .frame(width: 40, alignment: .leading)
            Text(L10n.Records.top250ColumnName)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(L10n.Records.top250ColumnRating)
                .frame(width: 58, alignment: .center)
            Text(L10n.Records.top250ColumnLink)
                .frame(width: 76, alignment: .trailing)
                .padding(.trailing, 8)
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(Theme.text3)
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Theme.border)
                .frame(height: 1)
        }
    }

    private func row(_ entry: Top250Entry, status: RecordStatus?) -> some View {
        let isCurrent = !currentSubjectID.isEmpty && entry.subjectID == currentSubjectID
        return HStack(alignment: .center, spacing: 8) {
            Text(String(format: "%02d", entry.rank))
                .font(.system(size: 14, weight: .semibold, design: .monospaced))
                .foregroundStyle(isCurrent ? Theme.goldDeep : Theme.text3)
                .frame(width: 40, alignment: .leading)

            HStack(alignment: .top, spacing: 6) {
                Text(entry.title)
                    .font(.system(size: 15, weight: isCurrent ? .semibold : .regular))
                    .foregroundStyle(isCurrent ? Theme.goldDeep : Theme.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let tag = statusTag(for: status) {
                    TagView(text: tag.text, style: tag.style)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.top, 1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(entry.rating > 0 ? String(format: "%.1f", entry.rating) : "—")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(entry.rating > 0 ? Theme.star : Theme.text4)
                .frame(width: 58, alignment: .center)

            Button {
                open(entry)
            } label: {
                Text(L10n.Records.top250LinkAction)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.goldDeep)
                    .underline()
                    .lineLimit(1)
                    .frame(width: 76, alignment: .trailing)
                    .padding(.trailing, 8)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 11)
        .background(isCurrent ? Theme.goldSoft.opacity(0.55) : Color.clear)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Theme.border)
                .frame(height: 1)
        }
    }

    private func statusTag(for status: RecordStatus?) -> (text: String, style: TagView.Style)? {
        guard let status else { return nil }
        if status == .done {
            return (media.doneLabel, .read)
        }
        return (L10n.Records.top250Marked, .wish)
    }

    private func open(_ entry: Top250Entry) {
        let webURL: String
        if entry.url.lowercased().hasPrefix("http") {
            webURL = entry.url
        } else {
            webURL = "https://\(media == .book ? "book" : "movie").douban.com/subject/\(entry.subjectID)/"
        }
        DoubanLinkOpener.open(
            webURLString: webURL,
            subjectID: entry.subjectID,
            media: media,
            fallback: { openURL($0) }
        )
    }

    private func reload() async {
        didFinishRefresh = false
        await top250.refreshIfNeeded()
        didFinishRefresh = true
    }

    private func scrollToCurrent(proxy: ScrollViewProxy) {
        guard !currentSubjectID.isEmpty,
              let target = entries.first(where: { $0.subjectID == currentSubjectID }) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            withAnimation(.easeOut(duration: 0.25)) {
                proxy.scrollTo(target.id, anchor: .center)
            }
        }
    }
}

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct RecordDetailView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(Top250Store.self) private var top250
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    let recordID: UUID
    var onDeleted: (() -> Void)? = nil

    @State private var showEdit = false
    @State private var showResource = false
    @State private var showNotes = false
    @State private var showCoverPicker = false
    @State private var showCoverPreview = false
    @State private var showTop250 = false
    @State private var isLoadingMetadata = false
    @State private var bookNoteCount: Int?
    @State private var toast: String?

    private var record: MediaRecord? { store.record(id: recordID) }

    var body: some View {
        Group {
            if let record {
                SheetScaffold {
                    VStack(spacing: 0) {
                        SheetGrabber()
                        SheetHeader(
                            title: L10n.Records.recordDetail,
                            leftTitle: L10n.Common.close,
                            rightTitle: L10n.Common.edit,
                            onLeft: { dismiss() },
                            onRight: { showEdit = true }
                        )
                    }
                } content: {
                    VStack(alignment: .leading, spacing: 0) {
                        detailTop(record)
                        resourceCard(record)
                        if record.mediaType == .book {
                            bookNotesCard(record)
                        }
                        let displayComment = store.doneRecordComment(
                            mediaType: record.mediaType,
                            subjectID: record.subjectID,
                            title: record.title
                        )
                        let hasComment = !displayComment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        let hasSummary = !record.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        if hasComment {
                            narrativeSection(title: L10n.Records.thoughts, text: displayComment)
                        } else if hasSummary {
                            narrativeSection(title: L10n.Data.summary, text: record.summary)
                        } else {
                            sectionTitle(L10n.Records.thoughts)
                            if isLoadingMetadata {
                                Text(L10n.Records.loadingMetadata)
                                    .font(.appCaption)
                                    .foregroundStyle(Theme.text3)
                                    .padding(.vertical, 14)
                                    .padding(.horizontal, 2)
                            } else {
                                VStack(spacing: 12) {
                                    Text(L10n.Records.noThoughtsYet)
                                        .font(.appCaption)
                                        .foregroundStyle(Theme.text3)
                                    Button(L10n.Records.goToAdd) { showEdit = true }
                                        .buttonStyle(GoldButtonStyle(height: 40, radius: 11))
                                        .frame(width: 128)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 18)
                            }
                        }

                        sectionTitle(L10n.Records.actions)
                        HStack(spacing: 8) {
                            Button {
                                DoubanLinkOpener.open(
                                    webURLString: record.doubanURL,
                                    subjectID: record.subjectID,
                                    media: record.mediaType,
                                    fallback: { openURL($0) }
                                )
                            } label: {
                                Label(L10n.Records.doubanPage, systemImage: "link")
                            }
                            .buttonStyle(OutlineButtonStyle())

                            Button {
                                showCoverPicker = true
                            } label: {
                                Label(L10n.Records.changeCover, systemImage: "photo")
                            }
                            .buttonStyle(OutlineButtonStyle())

                            Button {
                                store.deleteRecord(id: record.id)
                                onDeleted?()
                                dismiss()
                            } label: {
                                Label(L10n.Records.delete, systemImage: "trash")
                            }
                            .buttonStyle(OutlineButtonStyle(foreground: Theme.danger))
                            .frame(width: 92)
                        }
                        .padding(.top, 2)

                        Text(L10n.Records.deleteRecordMessage)
                            .font(.appCaption)
                            .foregroundStyle(Theme.text3)
                            .lineSpacing(3)
                            .padding(.top, 10)
                            .padding(.horizontal, 2)
                    }
                    .padding(.horizontal, 16)
                }
                .toast(message: $toast)
                .task(id: recordID) {
                    await fetchMetadataIfNeeded()
                }
                .task(id: recordID) {
                    await loadBookNoteCount()
                }
                .sheet(isPresented: $showEdit) {
                    RecordEditorView(record: record, mediaType: record.mediaType, status: record.status, onSaved: { toast = L10n.Records.recordUpdated })
                        .presentationDetents([.large])
                }
                .sheet(isPresented: $showResource) {
                    ResourceSheet(record: record)
                        .presentationDetents([.large])
                }
                .sheet(isPresented: $showNotes) {
                    BookNotesView(bookTitle: record.title, closesSheet: true)
                        .presentationDetents([.large])
                }
                .sheet(isPresented: $showCoverPicker) {
                    CoverPickerSheet(recordID: record.id, onApplied: { toast = L10n.Records.coverChanged })
                        .presentationDetents([.large])
                }
                .fullScreenCover(isPresented: $showCoverPreview) {
                    CoverFullscreenView(record: record)
                }
                .sheet(isPresented: $showTop250) {
                    Top250ListView(media: record.mediaType, currentSubjectID: record.subjectID)
                        .presentationDetents([.large])
                }
            } else {
                Text(L10n.Records.recordNotFound)
                    .foregroundStyle(Theme.text2)
            }
        }
    }

    private func loadBookNoteCount() async {
        guard let record, record.mediaType == .book else {
            bookNoteCount = nil
            return
        }
        do {
            let loaded = try await BookNotesService.load()
            bookNoteCount = loaded.notes.filter {
                BookNotesService.matches(bookTitle: record.title, noteTitle: $0.title)
            }.count
        } catch {
            bookNoteCount = nil
        }
    }

    private func fetchMetadataIfNeeded() async {
        guard let record,
              record.subjectID.allSatisfy(\.isNumber),
              SummaryQuality.isIncomplete(record.summary) || record.communityRating == 0 else { return }
        isLoadingMetadata = true
        defer { isLoadingMetadata = false }
        guard let meta = await SubjectDetailService.fetch(
            subjectID: record.subjectID,
            media: record.mediaType,
            typeHint: nil,
            cookie: KeychainStore.loadCookie()
        ) else { return }
        _ = store.applyMetadata(
            mediaType: record.mediaType,
            subjectID: record.subjectID,
            summary: meta.summary,
            communityRating: meta.communityRating
        )
    }

    private func detailTop(_ record: MediaRecord) -> some View {
        let topRank = top250.rank(media: record.mediaType, subjectID: record.subjectID)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 14) {
                Button {
                    showCoverPreview = true
                } label: {
                    PosterCover(record: record)
                        .frame(width: 104, height: 156)
                        .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 7) {
                    Text(record.displayTitle)
                        .font(.appH1)
                        .foregroundStyle(Theme.text)
                        .lineLimit(3)

                    HStack(spacing: 6) {
                        TagView(text: record.statusLabel, style: record.isWish ? .wish : .read)
                        if topRank > 0 {
                            Button {
                                showTop250 = true
                            } label: {
                                Top250Badge(rank: topRank)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(L10n.Records.doubanTop250)
                        }
                    }

                    if record.rating > 0 {
                        HStack(spacing: 5) {
                            Text(record.ratingText)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.star)
                            Text(L10n.Records.myRating)
                                .font(.appCaption)
                                .foregroundStyle(Theme.text3)
                        }
                    } else if record.communityRating > 0 {
                        HStack(spacing: 5) {
                            Text(record.communityRatingText)
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(Theme.star)
                            Text(L10n.Records.doubanRating)
                                .font(.appCaption)
                                .foregroundStyle(Theme.text3)
                        }
                    } else {
                        Text(record.ratingText)
                            .font(.appCaption)
                            .foregroundStyle(Theme.text4)
                    }

                    Text(heroMetaSummary(record))
                        .font(.appCaption)
                        .foregroundStyle(Theme.text3)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            VStack(spacing: 0) {
                if record.mediaType == .movie, let releaseDate = record.releaseDate, !releaseDate.isEmpty {
                    infoRow(L10n.Records.releaseDate, value: formattedReleaseDate(releaseDate), valueColor: Theme.text)
                }
                infoRow(recordDateLabel(record), value: record.displayDate, valueColor: Theme.text)
                if record.mediaType == .movie {
                    infoRow(L10n.Records.duration, value: record.statsText, valueColor: Theme.text)
                } else {
                    infoRow(
                        L10n.Records.pages,
                        value: record.pages.map { L10n.Stats.pages(String($0)) } ?? L10n.Common.notSet,
                        valueColor: Theme.text
                    )
                    infoRow(
                        L10n.Records.words,
                        value: record.wordsText ?? L10n.Common.notSet,
                        valueColor: Theme.text
                    )
                }
                infoRow(
                    L10n.Records.source,
                    value: record.isLocalEdited ? L10n.Records.doubanLocalEdit : L10n.Records.douban,
                    valueColor: Theme.text,
                    showsDivider: false
                )
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .background(Theme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .stroke(Theme.border, lineWidth: 1)
            )
        }
        .padding(.top, 2)
    }

    private func heroMetaSummary(_ record: MediaRecord) -> String {
        if record.mediaType == .movie {
            var parts: [String] = []
            if let release = record.releaseDate, !release.isEmpty {
                parts.append(String(release.prefix(4)))
            } else if let year = record.year, !year.isEmpty {
                parts.append(year)
            }
            if !record.statsText.isEmpty && record.statsText != "—" {
                parts.append(record.statsText)
            }
            parts.append(record.displayDate)
            return parts.joined(separator: " · ")
        }
        var parts: [String] = []
        if let pages = record.pages, pages > 0 {
            parts.append(L10n.Stats.pages(String(pages)))
        }
        if let words = record.wordsText, !words.isEmpty {
            parts.append(words)
        }
        parts.append(record.displayDate)
        return parts.joined(separator: " · ")
    }

    private func recordDateLabel(_ record: MediaRecord) -> String {
        switch (record.mediaType, record.status) {
        case (.movie, .done): L10n.Records.watchedDate
        case (.movie, .wish): L10n.Records.wishDate
        case (.book, .done): L10n.Records.readDate
        case (.book, .wish): L10n.Records.toReadDate
        }
    }

    private func formattedReleaseDate(_ value: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: value) else { return value }
        return DateFormatter.recordDate.string(from: date)
    }

    private func narrativeSection(title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionTitle(
                title,
                trailing: toast == L10n.Records.copied ? L10n.Records.copied : L10n.Records.copy
            ) {
                #if canImport(UIKit)
                UIPasteboard.general.string = text
                #endif
                markCopied()
            }
            #if canImport(UIKit)
            DetailSelectableText(text: text, onCopy: markCopied)
                .padding(.horizontal, 2)
            #else
            Text(text)
                .font(.appBody)
                .foregroundStyle(Theme.text2)
                .lineSpacing(6)
                .textSelection(.enabled)
                .padding(.horizontal, 2)
            #endif
        }
    }

    private func markCopied() {
        #if canImport(UIKit)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
        toast = L10n.Records.copied
    }

    private func infoRow(_ label: String, value: String, valueColor: Color, showsDivider: Bool = true) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(.appBodySmall)
                .foregroundStyle(Theme.text3)
            Spacer(minLength: 8)
            Text(value)
                .font(.appBodySmall)
                .fontWeight(.medium)
                .foregroundStyle(valueColor)
                .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 3.5)
        .overlay(alignment: .bottom) {
            if showsDivider {
                Rectangle().fill(Theme.border).frame(height: 1)
            }
        }
    }

    private func bookNotesCard(_ record: MediaRecord) -> some View {
        Button {
            showNotes = true
        } label: {
            HStack(spacing: 11) {
                Image(systemName: "quote.bubble.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.goldDeep)
                    .frame(width: 34, height: 34)
                    .background(Theme.goldSoft)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.Notes.title)
                        .font(.appBodySmall)
                        .fontWeight(.semibold)
                        .foregroundStyle(Theme.text)
                    Text((bookNoteCount ?? 0) > 0 ? L10n.Notes.count(String(describing: bookNoteCount ?? 0)) : L10n.Notes.entryHint)
                        .font(.appCaption)
                        .foregroundStyle(Theme.text3)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.text4)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Theme.surface)
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .stroke(Theme.border, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.top, 8)
    }

    private func resourceCard(_ record: MediaRecord) -> some View {
        Button {
            showResource = true
        } label: {
            HStack(spacing: 11) {
                Image(systemName: "safari")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color(hex: 0x241804))
                    .frame(width: 34, height: 34)
                    .background(Theme.goldBright)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.Records.resources)
                        .font(.appBodySmall)
                        .fontWeight(.semibold)
                        .foregroundStyle(Theme.goldDeep)
                    Text(record.isWish ? L10n.Records.searchOnSite(record.displayTitle) : L10n.Records.searchSourcesHint)
                        .font(.appCaption)
                        .foregroundStyle(Theme.text3)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                HStack(spacing: 2) {
                    Text(L10n.Records.find)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.goldDeep)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Theme.goldSoft)
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .stroke(Theme.goldBorder, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.top, 14)
    }

    private func sectionTitle(_ title: String, trailing: String? = nil, action: (() -> Void)? = nil) -> some View {
        HStack {
            Text(title)
                .font(.appBodySmall)
                .fontWeight(.semibold)
                .foregroundStyle(Theme.text2)
            Spacer()
            if let trailing {
                Button(trailing) { action?() }
                    .font(.appCaption)
                    .foregroundStyle(Theme.gold)
            }
        }
        .padding(.top, 16)
        .padding(.bottom, 8)
        .padding(.horizontal, 2)
    }
}

struct ResourceSheet: View {
    @Environment(ExploreStore.self) private var explore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    let record: MediaRecord
    @State private var toast: String?

    private var sites: [ExploreSite] {
        explore.sites(for: record.mediaType)
    }

    var body: some View {
        SheetScaffold {
            VStack(spacing: 0) {
                SheetGrabber()
                SheetHeader(title: L10n.Records.resources, leftTitle: L10n.Common.close, rightTitle: L10n.Common.done, onLeft: { dismiss() }, onRight: { dismiss() })
            }
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(record.displayTitle)
                            .font(.appH1)
                            .foregroundStyle(Theme.text)
                        Text("\(record.mediaType.label) · \(record.statusLabel) · \(record.statsText)")
                            .font(.appCaption)
                            .foregroundStyle(Theme.text3)
                    }
                    Spacer()
                    TagView(text: record.statusLabel, style: record.isWish ? .wish : .read)
                }
                .padding(.horizontal, 16)

                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(Theme.text3)
                    Text(record.displayTitle)
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.text)
                    Spacer()
                    TagView(text: L10n.Records.titleAutoFill, style: .gold)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Theme.subtle)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.horizontal, 16)
                .padding(.top, 12)

                SectionHeading(title: L10n.Records.siteSummary(String(describing: record.mediaType.label), String(describing: sites.count)), trailing: L10n.Records.preferSearchURL)
                    .padding(.horizontal, 16)
                    .padding(.top, 18)
                    .padding(.bottom, 8)

                InfoGroup {
                    ForEach(Array(sites.enumerated()), id: \.element.id) { index, site in
                        siteRow(site, isLast: index == sites.count - 1)
                    }
                }
                .padding(.horizontal, 16)

                SectionHeading(title: L10n.Records.other, trailing: L10n.Records.fallbackEntry)
                    .padding(.horizontal, 16)
                    .padding(.top, 18)
                    .padding(.bottom, 8)

                Button {
                    DoubanLinkOpener.open(
                        webURLString: record.doubanURL,
                        subjectID: record.subjectID,
                        media: record.mediaType,
                        fallback: { openURL($0) }
                    )
                } label: {
                    HStack(spacing: 11) {
                        Image(systemName: "link")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                            .background(Color(hex: 0x4C7ED6))
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        Text(L10n.Records.doubanItem)
                            .font(.appBody)
                            .foregroundStyle(Theme.text)
                        Spacer()
                        Text(L10n.Records.open)
                            .font(.appCaption)
                            .foregroundStyle(Theme.text3)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.text4)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(Theme.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Theme.border, lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16)

                Text(L10n.Records.searchURLHint)
                    .font(.appCaption)
                    .foregroundStyle(Theme.text3)
                    .lineSpacing(3)
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
            }
        }
        .toast(message: $toast)
    }

    private func siteRow(_ site: ExploreSite, isLast: Bool) -> some View {
        Button {
            if let url = site.searchURL(for: record.title) {
                openURL(url)
            }
        } label: {
            HStack(spacing: 10) {
                Group {
                    switch explore.isReachable(site) {
                    case true?:
                        Image(systemName: "checkmark")
                            .foregroundStyle(Theme.read)
                            .background(Circle().fill(Theme.readSoft).frame(width: 22, height: 22))
                    case false?:
                        Image(systemName: "xmark")
                            .foregroundStyle(Theme.danger)
                            .background(Circle().fill(Theme.dangerSoft).frame(width: 22, height: 22))
                    case nil:
                        Image(systemName: "questionmark")
                            .foregroundStyle(Theme.text4)
                            .background(Circle().fill(Theme.subtle).frame(width: 22, height: 22))
                    }
                }
                .font(.system(size: 11, weight: .bold))
                .frame(width: 22, height: 22)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(site.name)
                            .font(.appBody)
                            .fontWeight(.semibold)
                            .foregroundStyle(Theme.text)
                        if site.isLocal { TagView(text: L10n.Records.local, style: .teal) }
                    }
                    Text(site.searchURLTemplate == nil ? L10n.Records.openSiteHome : L10n.Records.siteSearchTitleAutoFill)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.text3)
                }
                Spacer(minLength: 0)
                if explore.isReachable(site) == false {
                    TagView(text: L10n.Records.errorState, style: .wish)
                } else {
                    TagView(text: site.searchURLTemplate == nil ? L10n.Records.open : L10n.Records.searchAction, style: .gold)
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 10)
            .overlay(alignment: .bottom) {
                if !isLast {
                    Rectangle().fill(Theme.border).frame(height: 1).padding(.leading, 45)
                }
            }
        }
        .buttonStyle(.plain)
    }
}

private enum CoverChoice: Equatable {
    case link
    case builtin(PosterArt)
    case douban
}

private struct CoverPickerSheet: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let recordID: UUID
    var onApplied: () -> Void = {}

    @State private var coverLink = ""
    @State private var isResolvingLink = false
    @State private var linkError: String?
    @State private var pendingCoverData: Data?
    @State private var pendingCoverImage: UIImage?
    @State private var choice: CoverChoice?

    private var record: MediaRecord? { store.record(id: recordID) }

    var body: some View {
        SheetScaffold {
            VStack(spacing: 0) {
                SheetGrabber()
                SheetHeader(
                    title: L10n.Records.chooseCover,
                    leftTitle: L10n.Common.close,
                    rightTitle: L10n.Records.confirm,
                    rightDisabled: !canConfirm || isResolvingLink,
                    onLeft: { dismiss() },
                    onRight: { confirmCover() }
                )
            }
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                Text(L10n.Records.coverPickerHint)
                    .font(.appCaption)
                    .foregroundStyle(Theme.text3)
                    .lineSpacing(3)

                if record?.isCustomCover == true || record?.coverURL != nil {
                    Button {
                        choice = .douban
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: choice == .douban ? "checkmark.circle.fill" : "arrow.uturn.backward")
                            Text(choice == .douban ? L10n.Records.doubanCoverSelected : L10n.Records.chooseOriginalDoubanCover)
                        }
                    }
                    .buttonStyle(OutlineButtonStyle(height: 38, foreground: Theme.gold))
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text(L10n.Records.changeCoverByLink)
                        .font(.appCaption)
                        .foregroundStyle(Theme.text3)
                    HStack(spacing: 8) {
                        TextField("", text: $coverLink, prompt: Text("https://movie.douban.com/subject/…").font(.system(size: 15)).foregroundColor(Theme.text3))
                            .font(.system(size: 15))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(.horizontal, 11)
                            .frame(height: 38)
                            .background(Theme.surface)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Theme.borderStrong, lineWidth: 1))
                        Button {
                            Task { await parseLinkCover() }
                        } label: {
                            if isResolvingLink {
                                ProgressView().tint(Theme.goldDeep).frame(width: 58, height: 38)
                            } else {
                                Text(L10n.Records.parse)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(Theme.goldDeep)
                                    .padding(.horizontal, 10)
                                    .frame(height: 38)
                                    .background(Theme.goldSoft)
                                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(isResolvingLink || coverLink.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    if let linkError {
                        Text(linkError)
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.danger)
                    }
                    Text(L10n.Records.coverLinkSupportHint)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.text4)
                }

                if let previewImage = pendingCoverImage {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L10n.Records.parseResult)
                            .font(.appCaption)
                            .foregroundStyle(Theme.text3)
                        HStack(spacing: 12) {
                            Image(uiImage: previewImage)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 62, height: 93)
                                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .clipped()
                                .onTapGesture { choice = .link }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(L10n.Records.doubanLinkCover)
                                    .font(.appBodySmall)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(Theme.text)
                                Text(choice == .link ? L10n.Records.coverSelectedHint : L10n.Records.tapToSelectCover)
                                    .font(.appCaption)
                                    .foregroundStyle(Theme.text3)
                                HStack(spacing: 12) {
                                    Button(choice == .link ? L10n.Records.selected : L10n.Records.select) {
                                        choice = .link
                                    }
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(choice == .link ? Theme.goldDeep : Theme.text3)
                                    .buttonStyle(.plain)
                                    Button(L10n.Common.remove) {
                                        pendingCoverData = nil
                                        pendingCoverImage = nil
                                        if choice == .link { choice = nil }
                                    }
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(Theme.text3)
                                    .buttonStyle(.plain)
                                }
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(Theme.text3)
                                .buttonStyle(.plain)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(10)
                        .background(choice == .link ? Theme.goldSoft : Theme.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(choice == .link ? Theme.gold : Theme.goldBorder, lineWidth: choice == .link ? 2 : 1))
                        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .onTapGesture { choice = .link }
                    }
                }

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 12) {
                    ForEach(PosterArt.allCases, id: \.self) { art in
                        Button {
                            choice = .builtin(art)
                        } label: {
                            VStack(spacing: 5) {
                                PosterArtwork(art: art)
                                    .aspectRatio(2 / 3, contentMode: .fit)
                                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .stroke(choice == .builtin(art) ? Theme.gold : Theme.border, lineWidth: choice == .builtin(art) ? 2 : 1)
                                    )
                                    .overlay(alignment: .topTrailing) {
                                        if choice == .builtin(art) {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.system(size: 17))
                                                .foregroundStyle(Theme.gold, .white)
                                                .padding(4)
                                        }
                                    }
                                Text(artLabel(art))
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(choice == .builtin(art) ? Theme.gold : Theme.text3)
                                    .lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 16)
        }
        .onAppear {
            if choice == nil, let record, record.usesBuiltinCover {
                choice = .builtin(record.art)
            }
        }
    }

    private var canConfirm: Bool {
        switch choice {
        case .link: pendingCoverData != nil
        case .builtin, .douban: true
        case nil: false
        }
    }

    private func parseLinkCover() async {
        guard let value = record else { return }
        let text = coverLink.trimmingCharacters(in: .whitespacesAndNewlines)
        guard DoubanCoverResolver.parse(text) != nil else {
            linkError = L10n.Records.invalidCoverLink
            return
        }
        isResolvingLink = true
        linkError = nil
        pendingCoverData = nil
        pendingCoverImage = nil
        if choice == .link { choice = nil }
        defer { isResolvingLink = false }

        let cookie = KeychainStore.loadCookie()
        guard let imageURL = await DoubanCoverResolver.coverURL(for: text, fallbackMedia: value.mediaType, cookie: cookie) else {
            linkError = L10n.Records.coverNotFound
            return
        }
        guard let data = await CoverStore.fetchImageData(urlString: imageURL),
              let image = UIImage(data: data) else {
            linkError = L10n.Records.coverDownloadFailed
            return
        }
        pendingCoverData = data
        pendingCoverImage = image
        choice = .link
    }

    private func confirmCover() {
        guard let value = record, let choice else { return }
        var updated = value
        switch choice {
        case .link:
            guard let data = pendingCoverData,
                  CoverStore.write(data: data, key: CoverStore.linkKey(for: value.subjectID)) else {
                linkError = L10n.Records.coverSaveFailed
                return
            }
            updated.coverSource = .link
            updated.localCover = true
        case .builtin(let art):
            updated.art = art
            updated.coverSource = .builtin
            updated.localCover = true
            CoverStore.removeCover(for: CoverStore.linkKey(for: value.subjectID))
        case .douban:
            updated.coverSource = .douban
            updated.localCover = false
            CoverStore.removeCover(for: CoverStore.linkKey(for: value.subjectID))
        }
        store.updateRecord(updated)
        onApplied()
        dismiss()
    }

    private func artLabel(_ art: PosterArt) -> String {
        switch art {
        case .war: L10n.Records.battle
        case .stage: L10n.Records.stage
        case .space: L10n.Records.space
        case .road: L10n.Records.road
        case .dunes: L10n.Records.dune
        case .mountains: L10n.Records.wilderness
        case .sea: L10n.Records.sea
        case .bokeh: L10n.Records.lightSpot
        case .forest: L10n.Records.forest
        case .city: L10n.Records.city
        case .nebula: L10n.Records.nebula
        case .anime: L10n.Records.animation
        case .volcano: L10n.Records.volcano
        case .bookCream: L10n.Records.bookBeige
        case .bookViolet: L10n.Records.bookPurple
        case .bookSand: L10n.Records.bookSand
        case .bookIvory: L10n.Records.bookWhite
        case .bookCharcoal: L10n.Records.bookInk
        case .bookSage: L10n.Records.bookGrayGreen
        case .bookTeal: L10n.Records.bookCyan
        }
    }
}

#if canImport(UIKit)
private final class DetailCopyReportingTextView: UITextView {
    var onCopy: (() -> Void)?

    override func copy(_ sender: Any?) {
        super.copy(sender)
        guard let range = selectedTextRange, !range.isEmpty else { return }
        onCopy?()
    }
}

private struct DetailSelectableText: UIViewRepresentable {
    @Environment(\.colorScheme) private var colorScheme
    let text: String
    let onCopy: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UITextView {
        let view = DetailCopyReportingTextView()
        view.isEditable = false
        view.isSelectable = true
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.isOpaque = false
        view.textContainerInset = .zero
        view.contentInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.textContainer.maximumNumberOfLines = 0
        view.textContainer.lineBreakMode = .byWordWrapping
        view.textContainer.widthTracksTextView = true
        view.dataDetectorTypes = []
        view.tintColor = UIColor(Theme.gold)
        view.onCopy = onCopy
        applyText(to: view)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        let signature = "\(text)|\(colorScheme)"
        if context.coordinator.signature != signature {
            context.coordinator.signature = signature
            applyText(to: view)
        }
        view.tintColor = UIColor(Theme.gold)
        (view as? DetailCopyReportingTextView)?.onCopy = onCopy
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width else { return nil }
        let height = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        return CGSize(width: width, height: ceil(height))
    }

    private func applyText(to view: UITextView) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 6
        paragraph.lineBreakMode = .byWordWrapping
        let attributed = NSAttributedString(
            string: text,
            attributes: [
                .font: UIFont.systemFont(ofSize: 16),
                .foregroundColor: UIColor(Theme.text2),
                .paragraphStyle: paragraph,
            ]
        )
        view.attributedText = attributed
    }

    final class Coordinator {
        var signature = ""
    }
}
#endif

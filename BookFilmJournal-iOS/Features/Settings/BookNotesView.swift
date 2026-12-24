import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct BookNotesView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(Top250Store.self) private var top250
    @Environment(\.colorScheme) private var colorScheme

    private let initialQuery: String
    private let bookTitle: String?
    private let closesSheet: Bool
    @State private var result: BookNotesLoadResult?
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var query: String
    @State private var submittedQuery: String
    @FocusState private var searchFocused: Bool
    @State private var collapseState = BookNotesCollapseState()
    @State private var didInitializeCollapse = false
    @State private var knownGroupIDs: Set<String> = []
    @State private var exportPreview: PlanExportPreview?
    @State private var isExporting = false
    @State private var toast: String?
    @State private var loadSequence = 0

    init(initialQuery: String = "", bookTitle: String? = nil, closesSheet: Bool = false) {
        self.initialQuery = initialQuery
        self.bookTitle = bookTitle
        self.closesSheet = closesSheet
        _query = State(initialValue: initialQuery)
        _submittedQuery = State(initialValue: initialQuery)
    }

    private var screenState: BookNotesScreenState {
        BookNotesScreenState(result: result, bookTitle: bookTitle, query: submittedQuery)
    }

    private var groups: [BookNoteGroup] { screenState.groups }

    var body: some View {
        let state = screenState
        PageScaffoldNoScroll {
            VStack(spacing: 0) {
                if closesSheet {
                    SheetGrabber()
                }
                NavHeader(
                    title: L10n.Notes.title,
                    backLabel: closesSheet ? L10n.Common.close : nil,
                    leftIcon: closesSheet ? nil : "chevron.left",
                    trailing: AnyView(
                        HStack(spacing: 14) {
                            if bookTitle != nil, !state.visibleNotes.isEmpty {
                                Button {
                                    let authors = state.visibleNotes.first(where: { !$0.authors.isEmpty })?.authors ?? ""
                                    exportBook(
                                        title: bookTitle ?? state.visibleNotes[0].title,
                                        authors: authors,
                                        notes: state.visibleNotes
                                    )
                                } label: {
                                    Image(systemName: "square.and.arrow.up")
                                        .font(.system(size: 16, weight: .regular))
                                }
                                .tint(Theme.gold)
                                .buttonStyle(.borderless)
                                .accessibilityLabel(L10n.Notes.shareBook)
                            }
                            Button {
                                Task { await reload() }
                            } label: {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 17, weight: .regular))
                            }
                            .tint(Theme.gold)
                            .buttonStyle(.borderless)
                        }
                    )
                )
            }
            .padding(.horizontal, 0)
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                if let result {
                    Text(L10n.Notes.subtitle(String(describing: state.visibleNotes.count)))
                        .font(.appCaption)
                        .foregroundStyle(Theme.text3)
                        .padding(.horizontal, 16)

                    if result.invalidFileCount > 0 {
                        Label(L10n.Notes.invalidFilesWarning(String(describing: result.invalidFileCount)), systemImage: "exclamationmark.triangle")
                            .font(.appCaption)
                            .foregroundStyle(Theme.danger)
                            .padding(.horizontal, 16)
                    }

                    if !state.scopedNotes.isEmpty {
                        HStack(spacing: 8) {
                            HStack(spacing: 8) {
                                Image(systemName: "magnifyingglass")
                                    .foregroundStyle(Theme.text3)
                                TextField(L10n.Notes.searchPlaceholder, text: $query)
                                    .font(.appBody)
                                    .textInputAutocapitalization(.never)
                                    .disableAutocorrection(true)
                                    .focused($searchFocused)
                                    .submitLabel(.search)
                                    .onSubmit(submitSearch)
                                if !query.isEmpty {
                                    Button {
                                        query = ""
                                        submittedQuery = ""
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .foregroundStyle(Theme.text4)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 40)
                            .background(Theme.surface)
                            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(Theme.border, lineWidth: 1))

                            Button(action: submitSearch) {
                                Text(L10n.Common.search)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Theme.goldDeep)
                                    .padding(.horizontal, 12)
                                    .frame(height: 40)
                                    .background(Theme.goldSoft)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .stroke(Theme.goldBorder, lineWidth: 1)
                                    )
                                    .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 16)
                    }
                }

                if isLoading {
                    ProgressView(L10n.Notes.loading)
                        .tint(Theme.gold)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 50)
                } else if let errorMessage {
                    EmptyStateView(
                        icon: "exclamationmark.triangle",
                        title: L10n.Notes.loadFailed,
                        detail: errorMessage
                    )
                    .padding(.horizontal, 16)
                } else if state.visibleNotes.isEmpty {
                    emptyStateView(state)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            if state.isFlatDetail {
                                ForEach(state.visibleNotes) { note in
                                    BookNoteCard(
                                        note: note,
                                        showsBookHeader: false,
                                        query: submittedQuery,
                                        onCopy: showCopiedToast,
                                        onShare: { exportSingle(note, title: bookTitle) }
                                    )
                                }
                            } else {
                                ForEach(state.groups) { group in
                                    VStack(spacing: 7) {
                                        HStack(spacing: 8) {
                                            Button {
                                                withAnimation(.easeInOut(duration: 0.18)) {
                                                    collapseState.toggle(group.id)
                                                }
                                            } label: {
                                                HStack(spacing: 9) {
                                                    VStack(alignment: .leading, spacing: 2) {
                                                        HighlightedText(
                                                            text: group.title,
                                                            query: submittedQuery,
                                                            font: .system(size: 15, weight: .semibold),
                                                            color: Theme.text,
                                                            lineLimit: 2
                                                        )
                                                        if !group.authors.isEmpty {
                                                            HighlightedText(
                                                                text: group.authors,
                                                                query: submittedQuery,
                                                                font: .appCaption,
                                                                color: Theme.text3,
                                                                lineLimit: 1
                                                            )
                                                        }
                                                    }
                                                    Spacer(minLength: 0)
                                                    Text("\(group.notes.count)")
                                                        .font(.system(size: 11, weight: .semibold))
                                                        .foregroundStyle(Theme.goldDeep)
                                                        .padding(.horizontal, 7)
                                                        .padding(.vertical, 2)
                                                        .background(Theme.goldSoft)
                                                        .clipShape(Capsule())
                                                    Image(systemName: "chevron.down")
                                                        .font(.system(size: 12, weight: .semibold))
                                                        .foregroundStyle(Theme.text3)
                                                        .rotationEffect(.degrees(collapseState.isCollapsed(group.id) ? -90 : 0))
                                                        .animation(.easeInOut(duration: 0.18), value: collapseState)
                                                }
                                                .contentShape(Rectangle())
                                            }
                                            .buttonStyle(.plain)

                                            Button {
                                                exportBook(title: group.title, authors: group.authors, notes: group.notes)
                                            } label: {
                                                Image(systemName: "square.and.arrow.up")
                                                    .font(.system(size: 14, weight: .semibold))
                                                    .foregroundStyle(Theme.goldDeep)
                                                    .frame(width: 28, height: 28)
                                                    .contentShape(Rectangle())
                                            }
                                            .buttonStyle(.plain)
                                            .accessibilityLabel(L10n.Notes.shareBook)
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 10)
                                        .background(Theme.surface)
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.border, lineWidth: 1))

                                        if !collapseState.isCollapsed(group.id) {
                                            VStack(spacing: 12) {
                                                ForEach(group.notes) { note in
                                                    BookNoteCard(
                                                        note: note,
                                                        showsBookHeader: false,
                                                        query: submittedQuery,
                                                        onCopy: showCopiedToast,
                                                        onShare: { exportSingle(note, title: group.title) }
                                                    )
                                                }
                                            }
                                            .transition(.opacity)
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 4)
                    }
                    .scrollIndicators(.hidden)
                }
            }
            .padding(.top, 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .task { await reload() }
        .toast(message: $toast)
        .onChange(of: query) { _, newValue in
            if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !submittedQuery.isEmpty {
                submittedQuery = ""
            }
        }
        .onChange(of: submittedQuery) { _, newValue in
            guard bookTitle == nil, didInitializeCollapse else { return }
            let keyword = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            withAnimation(.easeInOut(duration: 0.18)) {
                if keyword.isEmpty {
                    collapseState = .allCollapsed(groups.map(\.id))
                } else {
                    collapseState.expandAll()
                }
            }
        }
        .fullScreenCover(item: $exportPreview) { preview in
            PlanExportPreviewView(url: preview.url, dark: preview.dark, backLabel: preview.backLabel)
        }
        .overlay {
            if isExporting {
                ZStack {
                    Color.black.opacity(0.16)
                        .ignoresSafeArea()
                    HStack(spacing: 10) {
                        ProgressView()
                            .tint(Theme.gold)
                        Text(L10n.Plan.exporting)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.text)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 14)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
                }
            }
        }
    }

    @ViewBuilder
    private func emptyStateView(_ state: BookNotesScreenState) -> some View {
        switch state.emptyState {
        case .snapshotOnly(let count):
            EmptyStateView(
                icon: "text.book.closed",
                title: L10n.Notes.snapshotOnlyTitle,
                detail: L10n.Notes.snapshotOnlyDetail(String(describing: count))
            )
            .padding(.horizontal, 16)
        case .empty:
            EmptyStateView(
                icon: "text.book.closed",
                title: L10n.Notes.emptyTitle,
                detail: L10n.Notes.emptyDetail
            )
            .padding(.horizontal, 16)
        case .bookEmpty:
            EmptyStateView(
                icon: "text.book.closed",
                title: L10n.Notes.bookEmptyTitle,
                detail: L10n.Notes.bookEmptyDetail
            )
            .padding(.horizontal, 16)
        case .noResult:
            EmptyStateView(
                icon: "magnifyingglass",
                title: L10n.Notes.noResultTitle,
                detail: L10n.Notes.noResultDetail
            )
            .padding(.horizontal, 16)
        case .none:
            EmptyView()
        }
    }

    private func showCopiedToast() {
        toast = L10n.Records.copied
    }

    private func submitSearch() {
        searchFocused = false
        submittedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func exportSingle(_ note: BookNote, title: String? = nil) {
        guard !isExporting else { return }
        isExporting = true
        let dark = colorScheme == .dark
        Task { @MainActor in
            let url = await BookNotesExportService.makeSingleNotePNG(
                note: note,
                title: title,
                dark: dark,
                library: store,
                top250: top250
            )
            isExporting = false
            guard let url else {
                toast = L10n.Notes.exportFailed
                return
            }
            exportPreview = PlanExportPreview(url: url, dark: dark, backLabel: L10n.Notes.title)
        }
    }

    private func exportBook(title: String, authors: String, notes: [BookNote]) {
        guard !isExporting, !notes.isEmpty else { return }
        isExporting = true
        let dark = colorScheme == .dark
        Task { @MainActor in
            let url = await BookNotesExportService.makeBookNotesPNG(
                title: title,
                authors: authors,
                notes: notes,
                dark: dark,
                library: store,
                top250: top250
            )
            isExporting = false
            guard let url else {
                toast = L10n.Notes.exportFailed
                return
            }
            exportPreview = PlanExportPreview(url: url, dark: dark, backLabel: L10n.Notes.title)
        }
    }

    private func reload() async {
        loadSequence += 1
        let sequence = loadSequence
        isLoading = true
        errorMessage = nil
        do {
            let loaded = try await BookNotesService.load()
            guard sequence == loadSequence, !Task.isCancelled else { return }
            result = loaded
            if bookTitle == nil {
                let loadedIDs = BookNotesService.group(loaded.notes).map(\.id)
                let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
                if !didInitializeCollapse {
                    if !loadedIDs.isEmpty {
                        collapseState = .allCollapsed(loadedIDs)
                        knownGroupIDs = Set(loadedIDs)
                        didInitializeCollapse = true
                    }
                } else {
                    if keyword.isEmpty {
                        for id in loadedIDs where !knownGroupIDs.contains(id) {
                            collapseState.collapse(id)
                        }
                    }
                    knownGroupIDs.formUnion(loadedIDs)
                }
            }
        } catch {
            guard sequence == loadSequence, !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
        guard sequence == loadSequence else { return }
        isLoading = false
    }
}

private struct BookNoteCard: View {
    let note: BookNote
    var showsBookHeader = true
    var query = ""
    var onCopy: () -> Void = {}
    var onShare: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: note.source.icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.goldDeep)
                    .frame(width: 25, height: 25)
                    .background(Theme.goldSoft)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .frame(height: 25)
                if showsBookHeader {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(note.title)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.text)
                            .lineLimit(2)
                        if !note.authors.isEmpty {
                            Text(note.authors)
                                .font(.appCaption)
                                .foregroundStyle(Theme.text3)
                                .lineLimit(1)
                        }
                    }
                } else {
                    Text(note.kindLabel)
                        .font(.appCaption)
                        .foregroundStyle(Theme.text3)
                }
                Spacer(minLength: 0)
                Text(note.dateText)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.text4)
            }

            if !note.selectedText.isEmpty {
                NoteBodyText(
                    text: note.selectedText,
                    query: query,
                    fontSize: 14,
                    color: Theme.text2,
                    lineSpacing: 3,
                    onCopy: onCopy
                )
            }

            if !note.note.isEmpty {
                HStack(alignment: .top, spacing: 7) {
                    Rectangle()
                        .fill(Theme.goldBorder)
                        .frame(width: 2)
                    NoteBodyText(
                        text: note.note,
                        query: query,
                        fontSize: 12.5,
                        color: Theme.text3,
                        lineSpacing: 2,
                        onCopy: onCopy
                    )
                }
                .padding(.top, 1)
            }

            HStack(spacing: 6) {
                TagView(text: note.source.label, style: .neutral)
                TagView(text: note.kindLabel, style: .gold)
                Spacer(minLength: 0)
                if let onShare {
                    Button(action: onShare) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.text3)
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.Notes.shareNote)
                }
            }
        }
        .padding(13)
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(Theme.border, lineWidth: 1))
    }
}

private struct NoteBodyText: View {
    let text: String
    let query: String
    let fontSize: CGFloat
    let color: Color
    let lineSpacing: CGFloat
    let onCopy: () -> Void

    var body: some View {
        #if canImport(UIKit)
        SelectableNoteText(
            text: text,
            query: query,
            fontSize: fontSize,
            color: color,
            lineSpacing: lineSpacing,
            onCopy: onCopy
        )
        #else
        HighlightedText(
            text: text,
            query: query,
            font: .system(size: fontSize),
            color: color,
            lineSpacing: lineSpacing
        )
        .textSelection(.enabled)
        #endif
    }
}

#if canImport(UIKit)
private final class CopyReportingTextView: UITextView {
    var onCopy: (() -> Void)?

    override func copy(_ sender: Any?) {
        super.copy(sender)
        guard let range = selectedTextRange, !range.isEmpty else { return }
        onCopy?()
    }
}

private struct SelectableNoteText: UIViewRepresentable {
    @Environment(\.colorScheme) private var colorScheme
    let text: String
    let query: String
    let fontSize: CGFloat
    let color: Color
    let lineSpacing: CGFloat
    let onCopy: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UITextView {
        let view = CopyReportingTextView()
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
        let signature = "\(text)|\(query)|\(fontSize)|\(lineSpacing)|\(colorScheme)"
        if context.coordinator.signature != signature {
            context.coordinator.signature = signature
            applyText(to: view)
        }
        view.tintColor = UIColor(Theme.gold)
        (view as? CopyReportingTextView)?.onCopy = onCopy
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width else { return nil }
        let height = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        return CGSize(width: width, height: ceil(height))
    }

    private func applyText(to view: UITextView) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = lineSpacing
        paragraph.lineBreakMode = .byWordWrapping

        let attributed = NSMutableAttributedString(
            string: text,
            attributes: [
                .font: UIFont.systemFont(ofSize: fontSize),
                .foregroundColor: UIColor(color),
                .paragraphStyle: paragraph,
            ]
        )

        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !keyword.isEmpty {
            var searchRange = text.startIndex..<text.endIndex
            while let found = text.range(of: keyword, options: [.caseInsensitive, .diacriticInsensitive], range: searchRange) {
                let range = NSRange(found, in: text)
                attributed.addAttributes([
                    .foregroundColor: UIColor(Theme.goldDeep),
                    .backgroundColor: UIColor(Theme.goldSoft),
                ], range: range)
                searchRange = found.upperBound..<text.endIndex
                if found.upperBound == text.endIndex { break }
            }
        }

        view.attributedText = attributed
    }

    final class Coordinator {
        var signature = ""
    }
}

#endif

private struct HighlightedText: View {
    let text: String
    let query: String
    var font: Font = .appBody
    var color: Color = Theme.text
    var lineLimit: Int? = nil
    var lineSpacing: CGFloat = 0

    var body: some View {
        Text(attributedText)
            .font(font)
            .foregroundStyle(color)
            .lineSpacing(lineSpacing)
            .lineLimit(lineLimit)
    }

    private var attributedText: AttributedString {
        var attributed = AttributedString(text)
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return attributed }

        var searchRange = text.startIndex..<text.endIndex
        while let found = text.range(of: keyword, options: [.caseInsensitive, .diacriticInsensitive], range: searchRange) {
            if let lower = AttributedString.Index(found.lowerBound, within: attributed),
               let upper = AttributedString.Index(found.upperBound, within: attributed) {
                attributed[lower..<upper].foregroundColor = Theme.goldDeep
                attributed[lower..<upper].backgroundColor = Theme.goldSoft
            }
            searchRange = found.upperBound..<text.endIndex
            if found.upperBound == text.endIndex { break }
        }
        return attributed
    }
}

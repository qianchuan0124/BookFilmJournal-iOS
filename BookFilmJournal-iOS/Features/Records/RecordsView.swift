import SwiftUI

struct RecordsView: View {
    @Environment(LibraryStore.self) private var store

    @State private var media: MediaType = .movie
    @State private var status: RecordStatus = .done
    @State private var searchText = ""
    @State private var selectedYearID = "all"
    @State private var noteFilter: BookNoteFilter = .all
    @State private var noteCountsByTitle: [String: Int] = [:]
    @State private var jumpTarget: String?
    @State private var locateTarget: String?
    @State private var detailRecord: MediaRecord?
    @State private var showAdd = false
    @State private var showSearch = false
    @State private var showSync = false
    @State private var showMonthPicker = false
    @State private var showNoteFilter = false
    @State private var planRecord: MediaRecord?
    @State private var toast: String?

    private var year: Int? {
        selectedYearID == "all" ? nil : Int(selectedYearID)
    }

    private var allCount: Int {
        store.activeRecords(media: media).count
    }

    private var availableMonths: [Date] {
        let calendar = Calendar.current
        let source = filteredRecords(media: media, status: status)
        let months = source.compactMap { record in
            calendar.date(from: calendar.dateComponents([.year, .month], from: record.effectiveDate))
        }
        return Array(Set(months)).sorted(by: >)
    }

    private func filteredRecords(media itemMedia: MediaType, status itemStatus: RecordStatus) -> [MediaRecord] {
        let base = store.filteredRecords(media: itemMedia, status: itemStatus, year: year, query: searchText)
        guard itemMedia == .book, noteFilter != .all else { return base }
        let titles = Array(noteCountsByTitle.keys)
        return base.filter { record in
            let has = BookNotesService.hasNotes(bookTitle: record.title, noteTitles: titles)
            return noteFilter == .withNotes ? has : !has
        }
    }

    private var yearItems: [ChipItem] {
        [ChipItem(id: "all", label: L10n.Records.all)] + store.years(media: media).map {
            ChipItem(id: "\($0)", label: "\($0)")
        }
    }

    var body: some View {
        PageScaffoldNoScroll {
            header
        } content: {
            recordScroll(media: media, status: status)
        }
        .toast(message: $toast)
        .sheet(item: $detailRecord) { record in
            RecordDetailView(recordID: record.id, onDeleted: { toast = L10n.Records.movedToRecycleBin })
                .presentationDetents([.large])
        }
        .sheet(isPresented: $showAdd) {
            RecordEditorView(record: nil, mediaType: media, status: status, onSaved: { toast = L10n.Records.recordAdded })
                .presentationDetents([.large])
        }
        .sheet(isPresented: $showSearch) {
            RecordSearchView(media: media) { record in
                showSearch = false
                DispatchQueue.main.async { locate(record) }
            }
            .presentationDetents([.large])
            .ignoresSafeArea(.keyboard, edges: .bottom)
        }
        .sheet(isPresented: $showSync) {
            SyncSheet(media: media)
                .presentationDetents([.large])
        }
        .sheet(isPresented: $showMonthPicker) {
            MonthJumpSheet(months: availableMonths) { month in
                jumpTarget = monthJumpID(month)
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showNoteFilter) {
            NoteFilterWheelSheet(selection: $noteFilter) {
                jumpTarget = "records-top"
            }
            .presentationDetents([.height(300)])
            .task { await loadNoteTitles() }
        }
        .sheet(item: $planRecord) { record in
            AddToPlanSheet(record: record) {
                toast = L10n.Plan.addedToPlan
            }
            .presentationDetents([.medium, .large])
        }
        .task(id: media) {
            guard media == .book else { return }
            await loadNoteTitles()
        }
    }

    private func loadNoteTitles() async {
        do {
            let loaded = try await BookNotesService.load()
            var counts: [String: Int] = [:]
            for note in loaded.notes {
                counts[note.title, default: 0] += 1
            }
            noteCountsByTitle = counts
        } catch {
            // 同步目录未配置或读取失败时保持空列表，不影响正常浏览记录。
            noteCountsByTitle = [:]
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        Button {
                            switchMedia(media == .movie ? .book : .movie)
                        } label: {
                            Text(media.recordTitle)
                                .font(.appDisplay)
                                .foregroundStyle(Theme.text)
                        }
                        .buttonStyle(.plain)

                        Menu {
                            Button(L10n.Records.movieRecords, systemImage: "film") { switchMedia(.movie) }
                            Button(L10n.Records.bookRecords, systemImage: "book.closed") { switchMedia(.book) }
                        } label: {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(Theme.text3)
                                .frame(width: 28, height: 34)
                                .contentShape(Rectangle())
                        }
                        .padding(.top, 2)
                    }
                    Text(L10n.Records.subtitle(allCount, media.noun))
                        .font(.appCaption)
                        .foregroundStyle(Theme.text3)
                }
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    IconCircleButton(systemName: "magnifyingglass", action: { showSearch = true })
                    IconCircleButton(systemName: "calendar", action: { showMonthPicker = true })
                    IconCircleButton(systemName: "plus", tint: Color(hex: 0x241804), background: Theme.goldBright, action: { showAdd = true })
                }
                .padding(.top, 4)
            }

            HStack(spacing: 10) {
                Picker(L10n.Records.recordStatus, selection: $status) {
                    ForEach(RecordStatus.allCases) { value in
                        Text(value.label(for: media)).tag(value)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 190)
                .tint(Theme.gold)
                Spacer(minLength: 0)
                if media == .book {
                    Button {
                        showNoteFilter = true
                    } label: {
                        Image(systemName: noteFilter == .all ? "quote.bubble" : "quote.bubble.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(noteFilter == .all ? Theme.text2 : Theme.goldDeep)
                            .frame(width: 34, height: 34)
                            .background(noteFilter == .all ? Theme.surface : Theme.goldSoft)
                            .overlay(
                                Circle().stroke(noteFilter == .all ? Theme.border : Theme.goldBorder, lineWidth: 1)
                            )
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("笔记筛选：\(noteFilter.label)")
                }
                Button {
                    showSync = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 14, weight: .semibold))
                        Text(L10n.Records.syncAction)
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(Theme.goldDeep)
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .background(Theme.goldSoft)
                    .overlay(Capsule().stroke(Theme.goldBorder, lineWidth: 1))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }

            ChipBar(items: yearItems, selectedID: $selectedYearID)
                .onChange(of: selectedYearID) { _, _ in
                    jumpTarget = "records-top"
                }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }

    @ViewBuilder
    private func recordScroll(media itemMedia: MediaType, status itemStatus: RecordStatus) -> some View {
        let items = filteredRecords(media: itemMedia, status: itemStatus)
        let itemGroups = store.grouped(items)
        let isActive = media == itemMedia && status == itemStatus
        let layerKey = "\(itemMedia.rawValue)-\(itemStatus.rawValue)"
        RecordsScrollContainer(
            items: items,
            itemGroups: itemGroups,
            itemMedia: itemMedia,
            itemStatus: itemStatus,
            noteCountsByTitle: itemMedia == .book ? noteCountsByTitle : [:],
            isActive: isActive,
            jumpTarget: $jumpTarget,
            locateTarget: $locateTarget,
            monthAnchorID: monthAnchorID,
            onTap: { record in detailRecord = record },
            onAddToPlan: itemStatus == .wish ? { record in planRecord = record } : nil
        )
        .id("\(layerKey)-\(store.recordsRevision)")
        .opacity(isActive ? 1 : 0)
        .allowsHitTesting(isActive)
        .disabled(!isActive)
        .accessibilityHidden(!isActive)
    }

    private func monthAnchorID(groups: [(date: Date, title: String, items: [MediaRecord])], index: Int, date: Date) -> String {
        guard index > 0 else { return monthJumpID(date) }
        let calendar = Calendar.current
        return calendar.isDate(groups[index - 1].date, equalTo: date, toGranularity: .month)
            ? "day-\(date.timeIntervalSince1970)"
            : monthJumpID(date)
    }

    private func locate(_ record: MediaRecord) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            media = record.mediaType
            status = record.status
            selectedYearID = "all"
            noteFilter = .all
            searchText = ""
        }
        let groups = store.grouped(store.filteredRecords(media: record.mediaType, status: record.status, year: nil, query: ""))
        if let groupIndex = groups.firstIndex(where: { group in group.items.contains(where: { $0.id == record.id }) }) {
            let anchor = monthAnchorID(groups: groups, index: groupIndex, date: groups[groupIndex].date)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                locateTarget = anchor
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            locateTarget = record.id.uuidString
        }
    }

    private func switchMedia(_ value: MediaType) {
        guard media != value else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            media = value
            status = .done
            selectedYearID = "all"
            noteFilter = .all
            searchText = ""
        }
    }
}

private struct RecordsGridRow: Identifiable {
    let id: String
    let records: [MediaRecord]
}

private struct RecordsScrollContainer: View {
    @Environment(Top250Store.self) private var top250
    let items: [MediaRecord]
    let itemGroups: [(date: Date, title: String, items: [MediaRecord])]
    let itemMedia: MediaType
    let itemStatus: RecordStatus
    let noteCountsByTitle: [String: Int]
    let isActive: Bool
    @Binding var jumpTarget: String?
    @Binding var locateTarget: String?
    let monthAnchorID: ([(date: Date, title: String, items: [MediaRecord])], Int, Date) -> String
    let onTap: (MediaRecord) -> Void
    let onAddToPlan: ((MediaRecord) -> Void)?

    @State private var showBackToTop = false

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    Color.clear
                        .frame(height: 1)
                        .id("records-top")

                    if items.isEmpty {
                        EmptyStateView(
                            icon: itemMedia.icon,
                            title: L10n.Records.emptyTitle(itemMedia.recordTitle),
                            detail: L10n.Records.emptyDetail
                        )
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                        .padding(.horizontal, 16)
                    } else {
                        ForEach(Array(itemGroups.enumerated()), id: \.element.date) { index, group in
                            let groupRows = stride(from: 0, to: group.items.count, by: 3).map { start -> RecordsGridRow in
                                let slice = Array(group.items[start..<min(start + 3, group.items.count)])
                                let id = "\(group.date.timeIntervalSince1970)-\(slice.map(\.id.uuidString).joined(separator: "|"))"
                                return RecordsGridRow(id: id, records: slice)
                            }
                            HStack(alignment: .firstTextBaseline) {
                                Text(group.title)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(Theme.text2)
                                Spacer()
                                Text("\(group.items.count) \(itemMedia.noun)")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.text4)
                            }
                            .padding(.horizontal, 18)
                            .padding(.top, index == 0 ? 9 : 18)
                            .padding(.bottom, 10)
                            .id(monthAnchorID(itemGroups, index, group.date))

                            ForEach(Array(groupRows.enumerated()), id: \.element.id) { rowIndex, row in
                                HStack(alignment: .top, spacing: 10) {
                                    ForEach(row.records) { record in
                                        PosterCardView(
                                            record: record,
                                            isTop250: top250.isTop250(media: record.mediaType, subjectID: record.subjectID),
                                            noteCount: itemMedia == .book ? BookNotesService.noteCount(bookTitle: record.title, noteCountsByTitle: noteCountsByTitle) : 0,
                                            onTap: { onTap(record) }
                                        )
                                        .equatable()
                                        .frame(maxWidth: .infinity)
                                        .contextMenu {
                                            if let onAddToPlan {
                                                Button {
                                                    onAddToPlan(record)
                                                } label: {
                                                    Label(L10n.Plan.addToPlan, systemImage: "folder.badge.plus")
                                                }
                                            }
                                        }
                                    }
                                    ForEach(0..<max(0, 3 - row.records.count), id: \.self) { _ in
                                        Color.clear
                                            .frame(maxWidth: .infinity)
                                    }
                                }
                                .padding(.horizontal, 16)
                                .padding(.bottom, rowIndex == groupRows.count - 1 ? 9 : 14)
                            }
                        }
                    }
                }
                .padding(.top, 4)
                .padding(.bottom, 82)
            }
            .scrollIndicators(.hidden)
            .background(Theme.bg)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y > 260
            } action: { _, scrolled in
                showBackToTop = scrolled
            }
            .onChange(of: jumpTarget) { _, target in
                guard isActive, let target else { return }
                withAnimation(.easeOut(duration: 0.28)) {
                    proxy.scrollTo(target, anchor: .center)
                }
                DispatchQueue.main.async { jumpTarget = nil }
            }
            .onChange(of: locateTarget) { _, target in
                guard isActive, let target else { return }
                withAnimation(.easeOut(duration: 0.28)) {
                    proxy.scrollTo(target, anchor: .center)
                }
                DispatchQueue.main.async { locateTarget = nil }
            }
            .overlay(alignment: .bottomTrailing) {
                if showBackToTop {
                    Button {
                        withAnimation(.easeOut(duration: 0.28)) {
                            proxy.scrollTo("records-top", anchor: .top)
                        }
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Theme.goldDeep)
                            .frame(width: 42, height: 42)
                            .background(Theme.surface, in: Circle())
                            .overlay(Circle().stroke(Theme.goldBorder, lineWidth: 1))
                            .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.Records.backToTop)
                    .padding(.trailing, 16)
                    .padding(.bottom, 72)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
            }
        }
    }
}

private extension DateFormatter {
    static let monthTitle: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy 年 M 月"
        return formatter
    }()
}

private func monthJumpID(_ date: Date) -> String {
    let components = Calendar.current.dateComponents([.year, .month], from: date)
    return "month-\(components.year ?? 0)-\(components.month ?? 0)"
}

private struct NoteFilterWheelSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var selection: BookNoteFilter
    var onApplied: () -> Void
    @State private var draft: BookNoteFilter

    init(selection: Binding<BookNoteFilter>, onApplied: @escaping () -> Void) {
        self._selection = selection
        self.onApplied = onApplied
        self._draft = State(initialValue: selection.wrappedValue)
    }

    var body: some View {
        SheetScaffold {
            VStack(spacing: 0) {
                SheetGrabber()
                SheetHeader(
                    title: "笔记筛选",
                    leftTitle: L10n.Common.cancel,
                    rightTitle: L10n.Common.done,
                    onLeft: { dismiss() },
                    onRight: {
                        selection = draft
                        onApplied()
                        dismiss()
                    }
                )
            }
        } content: {
            Picker("笔记筛选", selection: $draft) {
                ForEach(BookNoteFilter.allCases) { option in
                    Text(option.label).tag(option)
                }
            }
            .pickerStyle(.wheel)
            .labelsHidden()
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 12)
        }
    }
}

struct MonthJumpSheet: View {
    @Environment(\.dismiss) private var dismiss
    let months: [Date]
    let onSelect: (Date) -> Void

    var body: some View {
        SheetScaffold {
            VStack(spacing: 0) {
                SheetGrabber()
                SheetHeader(title: L10n.Records.jumpDate, leftTitle: L10n.Common.close, onLeft: { dismiss() })
            }
        } content: {
            VStack(spacing: 8) {
                if months.isEmpty {
                    EmptyStateView(icon: "calendar", title: L10n.Records.noJumpableMonths, detail: L10n.Records.monthGroupsHint)
                } else {
                    ForEach(months, id: \.self) { month in
                        Button {
                            onSelect(month)
                            dismiss()
                        } label: {
                            HStack {
                                Text(DateFormatter.monthTitle.string(from: month))
                                    .font(.appBody)
                                    .foregroundStyle(Theme.text)
                                Spacer()
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Theme.text4)
                                    .rotationEffect(.degrees(-90))
                            }
                            .padding(.horizontal, 15)
                            .padding(.vertical, 13)
                            .background(Theme.surface)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }
}


private struct AddToPlanSheet: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let record: MediaRecord
    var onAdded: () -> Void

    private var folders: [PlanFolder] {
        store.activePlanFolders.filter { $0.mediaType == record.mediaType }
    }

    var body: some View {
        SheetScaffold {
            VStack(spacing: 0) {
                SheetGrabber()
                SheetHeader(
                    title: L10n.Plan.choosePlan,
                    leftTitle: L10n.Common.close,
                    onLeft: { dismiss() }
                )
            }
        } content: {
            if folders.isEmpty {
                EmptyStateView(
                    icon: "folder",
                    title: L10n.Plan.noPlanFolders,
                    detail: L10n.Plan.createPlanHint
                )
                .frame(maxWidth: .infinity)
                .padding(.top, 36)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(folders) { folder in
                            let exists = store.planItems.contains {
                                $0.folderID == folder.id
                                    && $0.mediaType == record.mediaType
                                    && $0.subjectID == record.subjectID
                                    && $0.deletedAt == nil
                            }
                            Button {
                                guard !exists else { return }
                                store.addPlanItem(
                                    PlanItem(
                                        folderID: folder.id,
                                        mediaType: record.mediaType,
                                        title: record.title,
                                        subjectID: record.subjectID,
                                        isRead: record.status == .done,
                                        art: record.art,
                                        statsText: record.statsText,
                                        position: store.planItems(for: folder.id).count,
                                        coverURL: record.coverURL,
                                        releaseDate: record.releaseDate,
                                        pages: record.pages,
                                        wordCount: record.wordCount,
                                        durationMinutes: record.durationMinutes,
                                        summary: record.summary,
                                        communityRating: record.communityRating
                                    )
                                )
                                onAdded()
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: folder.mediaType == .movie ? "film" : "book.closed")
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(Theme.gold)
                                        .frame(width: 34, height: 34)
                                        .background(Theme.goldSoft)
                                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(folder.title)
                                            .font(.appBody)
                                            .fontWeight(.semibold)
                                            .foregroundStyle(Theme.text)
                                        Text("\(folder.itemCount) \(record.mediaType.noun) · \(folder.readCount) \(record.mediaType.doneLabel)")
                                            .font(.appCaption)
                                            .foregroundStyle(Theme.text3)
                                    }
                                    Spacer()
                                    if exists {
                                        Text(L10n.Plan.alreadyInPlan)
                                            .font(.appCaption)
                                            .foregroundStyle(Theme.text3)
                                    } else {
                                        Image(systemName: "plus.circle.fill")
                                            .font(.system(size: 20))
                                            .foregroundStyle(Theme.goldDeep)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(Theme.surface)
                                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(Theme.border, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .disabled(exists)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 24)
                }
            }
        }
    }
}

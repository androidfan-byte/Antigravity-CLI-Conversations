import SwiftUI
import AppKit
import AntigravityCore

struct ContentView: View {
    @EnvironmentObject private var store: ConversationStore
    @State private var showIncinerateConfirmation = false

    var body: some View {
        HSplitView {
            SidebarView(store: store, sidebar: store.sidebarState)
                .frame(minWidth: 220, maxWidth: 520, maxHeight: .infinity)
                .background(SidebarBackdrop())
                .background(
                    SplitViewConfigurator(
                        autosaveName: "AntigravityMainSplitView",
                        defaultSidebarWidth: 300,
                        minSidebarWidth: 220,
                        maxSidebarWidth: 520
                    )
                )
                .ignoresSafeArea(.container, edges: .top)

            DetailPaneView(
                store: store,
                detail: store.detailState,
                transcriptCache: store.transcriptCache,
                showIncinerateConfirmation: $showIncinerateConfirmation
            )
            .frame(minWidth: 500, maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea(.container, edges: .top)
        }
        .ignoresSafeArea(.container, edges: .top)
        .navigationTitle("")
        .background(WindowChromeConfigurator())
        .alert(
            "Incinerate \(store.detailState.incineratedConversations.count) Conversation\(store.detailState.incineratedConversations.count == 1 ? "" : "s")?",
            isPresented: $showIncinerateConfirmation
        ) {
            Button("Incinerate", role: .destructive) {
                store.incinerateAll()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently removes \(store.detailState.incineratorSizeFormatted) across brain, conversations, annotations, presence, summaries DB, cache, and history.jsonl. This cannot be undone.")
        }
        .alert(
            "Error",
            isPresented: Binding(
                get: { store.alertMessage != nil },
                set: { if !$0 { store.alertMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { store.alertMessage = nil }
        } message: {
            Text(store.alertMessage ?? "")
        }
        .onReceive(NotificationCenter.default.publisher(for: .moveSelectedToIncinerator)) { _ in
            if store.isViewingIncinerator {
                if let target = store.incineratorPreviewConversation {
                    store.restoreFromIncinerator(id: target.id)
                }
            } else if let id = store.selectedID {
                store.moveToIncinerator(id: id)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openSelectedInAntigravity)) { _ in
            if let conv = store.isViewingIncinerator ? store.incineratorPreviewConversation : store.selectedConversation,
               !conv.isSubagent {
                store.openInAntigravity(conv)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openIncineratorBox)) { _ in
            openIncineratorBox()
        }
    }

    private func openIncineratorBox() {
        store.selectedID = nil
        store.isViewingIncinerator = true
        if let preview = store.incineratorPreviewConversation {
            store.detailState.incineratorPreviewID = preview.id
            store.loadTranscriptIfNeeded(for: preview.id)
        }
    }
}

private struct SidebarView: View {
    let store: ConversationStore
    @ObservedObject var sidebar: SidebarState
    @Environment(\.openWindow) private var openWindow

    @State private var renamingID: String?
    @State private var renameDraft: String = ""
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Color.clear
                        .frame(width: 60, height: 22)

                    Spacer()

                    Picker("Sort", selection: $sidebar.sortOption) {
                        ForEach(SortOption.allCases) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.small)

                    Button {
                        sidebar.showSubagents.toggle()
                    } label: {
                        Image(systemName: sidebar.showSubagents ? "point.3.filled.connected.trianglepath.dotted" : "point.3.connected.trianglepath.dotted")
                            .foregroundStyle(sidebar.showSubagents ? Color.accentColor : Color.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help(sidebar.showSubagents ? "Show all conversations" : "Show subagents only")

                    Button {
                        store.refresh()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                    .help("Refresh conversations (⌘R)")
                }
                .frame(height: 26)
                .background(WindowDragArea())

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search conversations (or title:query)…", text: $sidebar.searchText)
                        .textFieldStyle(.plain)
                        .frame(minWidth: 0, maxWidth: .infinity)
                        .focused($searchFocused)
                    if !sidebar.searchText.isEmpty {
                        Button {
                            sidebar.searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Color(nsColor: .controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .overlay(
                    RoundedRectangle(cornerRadius: 7)
                        .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
                )
            }
            .padding(.horizontal, 10)
            .padding(.top, 3)
            .padding(.bottom, 10)

            Divider()

            if sidebar.sidebarItems.isEmpty {
                ContentUnavailableView(
                    sidebar.activeConversationsCount == 0 && sidebar.activeSubagentCount == 0
                    ? (sidebar.incineratedCount == 0 ? "No Conversations Found" : "All Conversations in Incinerator")
                    : "No Matches",
                    systemImage: sidebar.incineratedCount == 0 ? "tray" : "flame",
                    description: Text(
                        sidebar.activeConversationsCount == 0 && sidebar.activeSubagentCount == 0
                        ? (sidebar.incineratedCount == 0
                           ? "No folders found in ~/.gemini/antigravity-cli/brain."
                           : "Open the Incinerator box below to review or restore them.")
                        : "Try a different search query."
                    )
                )
                .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $sidebar.selectedID) {
                    ForEach(sidebar.sidebarItems) { item in
                        let conv = item.conversation
                        ConversationRow(
                            item: item,
                            isRenaming: renamingID == conv.id,
                            renameDraft: renamingID == conv.id ? $renameDraft : .constant(""),
                            onToggleSubagents: {
                                store.toggleSubagentsExpanded(for: conv.id)
                            },
                            onCommitRename: {
                                store.renameConversation(conv, to: renameDraft)
                                renamingID = nil
                            },
                            onCancelRename: {
                                renamingID = nil
                            }
                        )
                        .equatable()
                        .tag(conv.id)
                        .contextMenu {
                            if !conv.isSubagent {
                                Button {
                                    store.openInAntigravity(conv)
                                } label: {
                                    Label("Open in Antigravity", systemImage: "terminal")
                                }
                            }

                            Button {
                                store.loadTranscriptIfNeeded(for: conv.id, cancelPrevious: false)
                                openWindow(id: "transcript", value: conv.id)
                            } label: {
                                Label("Open Transcript in New Window", systemImage: "macwindow")
                            }

                            Divider()

                            Button {
                                renameDraft = conv.displayTitle
                                renamingID = conv.id
                            } label: {
                                Label("Rename…", systemImage: "pencil")
                            }

                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(conv.id, forType: .string)
                            } label: {
                                Label("Copy Conversation ID", systemImage: "doc.on.doc")
                            }

                            Button {
                                store.revealBrainFolder(for: conv.id)
                            } label: {
                                Label("Reveal Brain Folder in Finder", systemImage: "folder")
                            }

                            Divider()

                            Button(role: .destructive) {
                                store.moveToIncinerator(id: conv.id)
                            } label: {
                                Label("Move to Incinerator", systemImage: "flame")
                            }
                        }
                    }
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
                .overlay {
                    TableDoubleClickMonitor { rowIndex in
                        guard renamingID == nil else { return }
                        let items = sidebar.sidebarItems
                        guard rowIndex >= 0, rowIndex < items.count else { return }
                        let conv = items[rowIndex].conversation
                        store.selectConversation(conv.id)
                        openWindow(id: "transcript", value: conv.id)
                    }
                    .allowsHitTesting(false)
                }
            }

            Divider()

            incineratorBinBox

            Divider()

            HStack {
                Text(sidebarFooterSummary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                Text(sidebar.totalDiskSizeFormatted)
                    .lineLimit(1)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.bar)
        }
        .onReceive(NotificationCenter.default.publisher(for: .focusSearchField)) { _ in
            searchFocused = true
        }
    }

    private var sidebarFooterSummary: String {
        if sidebar.showSubagents {
            return "\(sidebar.visibleTopLevelCount) of \(sidebar.activeSubagentCount) subagents"
        }
        let base: String
        if sidebar.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            base = "\(sidebar.activeConversationsCount) conversations"
        } else {
            base = "\(sidebar.visibleTopLevelCount) of \(sidebar.activeConversationsCount) conversations"
        }
        if sidebar.activeSubagentCount > 0 {
            return "\(base) (+\(sidebar.activeSubagentCount) subagents)"
        }
        return base
    }

    private var incineratorBinBox: some View {
        let count = sidebar.incineratedCount
        let isActive = sidebar.isViewingIncinerator

        return Button {
            NotificationCenter.default.post(name: .openIncineratorBox, object: nil)
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7)
                        .fill(count > 0 ? Color.orange.opacity(0.18) : Color.secondary.opacity(0.12))
                        .frame(width: 28, height: 28)
                    Image(systemName: count > 0 ? "flame.fill" : "flame")
                        .foregroundStyle(count > 0 ? .orange : .secondary)
                        .font(.system(size: 14, weight: .semibold))
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text("Incinerator")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(count == 0 ? "Empty — stage conversations here" : "\(count) staged • \(sidebar.incineratorSizeFormatted)")
                        .font(.caption2)
                        .foregroundStyle(count > 0 ? .orange : .secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                Spacer()

                if count > 0 {
                    Text("\(count)")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.orange)
                        .foregroundStyle(.white)
                        .clipShape(Capsule())
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(isActive ? Color.orange.opacity(0.16) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(isActive ? Color.orange.opacity(0.6) : Color.primary.opacity(0.08), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .help("Open Incinerator bin to review staged conversations (⇧⌘I)")
    }
}

private struct DetailPaneView: View {
    let store: ConversationStore
    @ObservedObject var detail: DetailState
    @ObservedObject var transcriptCache: TranscriptCache
    @Binding var showIncinerateConfirmation: Bool
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ZStack {
            if detail.isViewingIncinerator {
                IncineratorDetailView(
                    store: store,
                    detail: detail,
                    transcriptCache: transcriptCache,
                    showIncinerateConfirmation: $showIncinerateConfirmation
                )
            } else if let selectedID = detail.selectedID,
                      let conv = store.conversation(for: selectedID),
                      !store.isInIncinerator(conv.id) {
                CachedTranscriptContainer(
                    store: store,
                    detail: detail,
                    transcriptCache: transcriptCache,
                    conversation: conv,
                    isPopout: false,
                    isInIncinerator: false,
                    onMoveToIncinerator: {
                        store.moveToIncinerator(id: conv.id)
                    },
                    onPopout: {
                        openWindow(id: "transcript", value: conv.id)
                    }
                )
            } else {
                ContentUnavailableView(
                    "Select a Conversation",
                    systemImage: "bubble.left.and.bubble.right",
                    description: Text("Select a conversation to preview its transcript, or double-click to open it in a dedicated window.")
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct IncineratorDetailView: View {
    let store: ConversationStore
    @ObservedObject var detail: DetailState
    @ObservedObject var transcriptCache: TranscriptCache
    @Binding var showIncinerateConfirmation: Bool
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let staged = detail.incineratedConversations

        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "flame.fill")
                    .font(.title2)
                    .foregroundStyle(.orange)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Incinerator")
                        .font(.title3.weight(.semibold))
                    Text(
                        staged.isEmpty
                        ? "No conversations staged for deletion."
                        : "\(staged.count) conversation\(staged.count == 1 ? "" : "s") staged • \(detail.incineratorSizeFormatted) total"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                Spacer()

                if !staged.isEmpty {
                    Button {
                        store.restoreAllFromIncinerator()
                    } label: {
                        Label("Restore All", systemImage: "arrow.uturn.backward")
                    }
                    .buttonStyle(.bordered)

                    Button(role: .destructive) {
                        showIncinerateConfirmation = true
                    } label: {
                        Label("Incinerate", systemImage: "flame.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background {
                ZStack {
                    Rectangle().fill(.bar)
                    WindowDragArea()
                }
            }

            Divider()

            if staged.isEmpty {
                ContentUnavailableView(
                    "Incinerator is Empty",
                    systemImage: "flame",
                    description: Text("Click \"Move to Incinerator\" while reviewing conversations to stage them here before permanent deletion.")
                )
                .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let rows = orderedIncineratorRows(from: staged)
                HSplitView {
                    List(selection: $detail.incineratorPreviewID) {
                        ForEach(rows) { row in
                            let conv = row.conversation
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        if row.isNestedUnderStagedParent {
                                            Image(systemName: "arrow.turn.down.right")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        Text(conv.displayTitle)
                                            .font(row.isNestedUnderStagedParent ? .subheadline.weight(.medium) : .body.weight(.medium))
                                            .lineLimit(1)
                                            .truncationMode(.tail)

                                        Spacer(minLength: 4)

                                        if row.isOrphaned {
                                            StatusBadge(text: "Orphaned", color: .secondary)
                                        } else if conv.isSubagent {
                                            StatusBadge(text: "Subagent", color: .orange)
                                        }
                                    }

                                    if let parentTitle = row.parentTitle {
                                        Label("From: \(parentTitle)", systemImage: "arrow.turn.down.right")
                                            .font(.caption2)
                                            .foregroundStyle(.orange)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                    }

                                    HStack(spacing: 6) {
                                        if let ws = conv.workspaceName, !ws.isEmpty {
                                            Label(ws, systemImage: "folder")
                                                .lineLimit(1)
                                        }
                                        Text("\(conv.stepCount) steps")
                                        Text("•")
                                        Text(conv.formattedSize)
                                    }
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                }

                                Spacer(minLength: 4)

                                Button {
                                    store.restoreFromIncinerator(id: conv.id)
                                } label: {
                                    Image(systemName: "arrow.uturn.backward.circle")
                                        .font(.system(size: 15))
                                }
                                .buttonStyle(.borderless)
                                .help("Restore conversation back to list (⌘⌫)")
                            }
                            .padding(.leading, row.isNestedUnderStagedParent ? 16 : 0)
                            .padding(.vertical, 3)
                            .contentShape(Rectangle())
                            .tag(conv.id)
                        }
                    }
                    .listStyle(.inset)
                    .overlay {
                        TableDoubleClickMonitor { rowIndex in
                            guard rowIndex >= 0, rowIndex < rows.count else { return }
                            let conv = rows[rowIndex].conversation
                            detail.incineratorPreviewID = conv.id
                            store.loadTranscriptIfNeeded(for: conv.id, cancelPrevious: false)
                            openWindow(id: "transcript", value: conv.id)
                        }
                        .allowsHitTesting(false)
                    }
                    .frame(minWidth: 220, idealWidth: 280, maxWidth: 420)

                    ZStack {
                        if let previewConv = store.incineratorPreviewConversation {
                            CachedTranscriptContainer(
                                store: store,
                                detail: detail,
                                transcriptCache: transcriptCache,
                                conversation: previewConv,
                                isPopout: false,
                                isInIncinerator: true,
                                onMoveToIncinerator: {},
                                onRestore: {
                                    store.restoreFromIncinerator(id: previewConv.id)
                                },
                                onPopout: {
                                    openWindow(id: "transcript", value: previewConv.id)
                                }
                            )
                        }
                    }
                    .frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private struct IncineratorRow: Identifiable {
        let conversation: Conversation
        let isNestedUnderStagedParent: Bool
        let parentTitle: String?
        let isOrphaned: Bool

        var id: String { conversation.id }
    }

    private func orderedIncineratorRows(from staged: [Conversation]) -> [IncineratorRow] {
        let stagedIDs = Set(staged.map(\.id))
        var childrenByStagedParent: [String: [Conversation]] = [:]
        var topLevel: [Conversation] = []

        for conv in staged {
            if conv.isSubagent,
               let pid = conv.parentConversationId,
               !pid.isEmpty,
               pid != conv.id,
               stagedIDs.contains(pid) {
                childrenByStagedParent[pid, default: []].append(conv)
            } else {
                topLevel.append(conv)
            }
        }

        var rows: [IncineratorRow] = []
        rows.reserveCapacity(staged.count)

        for conv in topLevel {
            var parentTitle: String?
            var isOrphaned = false
            if conv.isSubagent {
                if let pid = conv.parentConversationId,
                   !pid.isEmpty,
                   let activeParent = store.conversation(for: pid) {
                    parentTitle = activeParent.displayTitle
                } else {
                    isOrphaned = true
                }
            }

            rows.append(IncineratorRow(
                conversation: conv,
                isNestedUnderStagedParent: false,
                parentTitle: parentTitle,
                isOrphaned: isOrphaned
            ))

            if let stagedChildren = childrenByStagedParent[conv.id] {
                for child in stagedChildren {
                    rows.append(IncineratorRow(
                        conversation: child,
                        isNestedUnderStagedParent: true,
                        parentTitle: nil,
                        isOrphaned: false
                    ))
                }
            }
        }

        return rows
    }
}

private struct ConversationRow: View, Equatable {
    let item: SidebarRowItem
    let isRenaming: Bool
    @Binding var renameDraft: String
    let onToggleSubagents: () -> Void
    let onCommitRename: () -> Void
    let onCancelRename: () -> Void

    @FocusState private var fieldFocused: Bool

    static func == (lhs: ConversationRow, rhs: ConversationRow) -> Bool {
        lhs.item == rhs.item &&
        lhs.isRenaming == rhs.isRenaming &&
        (!lhs.isRenaming || lhs.renameDraft == rhs.renameDraft)
    }

    private var conversation: Conversation { item.conversation }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if isRenaming {
                TextField("Conversation Title", text: $renameDraft)
                    .textFieldStyle(.roundedBorder)
                    .focused($fieldFocused)
                    .onAppear {
                        fieldFocused = true
                    }
                    .onSubmit(onCommitRename)
                    .onExitCommand(perform: onCancelRename)
            } else {
                HStack(spacing: 6) {
                    if item.isNestedChild {
                        Image(systemName: "arrow.turn.down.right")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Text(conversation.displayTitle)
                        .font(item.isNestedChild ? .subheadline.weight(.medium) : .body.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 4)

                    if conversation.isRunning {
                        StatusBadge(text: "Active", color: .green)
                    } else if conversation.isSubagent {
                        StatusBadge(text: "Subagent", color: .orange)
                    } else if item.subagentCount > 0 {
                        Button(action: onToggleSubagents) {
                            HStack(spacing: 3) {
                                Image(systemName: item.isExpanded ? "chevron.down" : "chevron.right")
                                    .font(.system(size: 8, weight: .bold))
                                Text("\(item.subagentCount) subagent\(item.subagentCount == 1 ? "" : "s")")
                            }
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.secondary.opacity(0.14))
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .help(item.isExpanded ? "Collapse subagents" : "Expand \(item.subagentCount) subagents")
                    }
                }
            }

            HStack(spacing: 8) {
                if let workspace = conversation.workspaceName, !workspace.isEmpty {
                    Label(workspace, systemImage: "folder")
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 4)

                Text("\(conversation.stepCount) steps")
                    .lineLimit(1)
                Text("•")
                Text(conversation.relativeTimeString())
                    .lineLimit(1)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.leading, item.isNestedChild ? 16 : 0)
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// Detects native double-clicks on `NSTableView` rows without attaching SwiftUI `TapGesture`s
/// that compete with rapid single-click row selection in `List(selection:)`.
private struct TableDoubleClickMonitor: NSViewRepresentable {
    let onDoubleClickRow: (Int) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onDoubleClickRow: onDoubleClickRow)
    }

    func makeNSView(context: Context) -> ProbeNSView {
        let view = ProbeNSView()
        view.coordinator = context.coordinator
        context.coordinator.probeView = view
        context.coordinator.installMonitorIfNeeded()
        return view
    }

    func updateNSView(_ nsView: ProbeNSView, context: Context) {
        context.coordinator.onDoubleClickRow = onDoubleClickRow
        context.coordinator.probeView = nsView
        context.coordinator.installMonitorIfNeeded()
    }

    static func dismantleNSView(_ nsView: ProbeNSView, coordinator: Coordinator) {
        coordinator.removeMonitor()
    }

    final class ProbeNSView: NSView {
        weak var coordinator: Coordinator?

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        deinit {
            coordinator?.removeMonitor()
        }
    }

    final class Coordinator {
        var onDoubleClickRow: (Int) -> Void
        weak var probeView: NSView?
        private var monitor: Any?

        init(onDoubleClickRow: @escaping (Int) -> Void) {
            self.onDoubleClickRow = onDoubleClickRow
        }

        func installMonitorIfNeeded() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                self?.handleMouseDown(event)
                return event
            }
        }

        func removeMonitor() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        private func handleMouseDown(_ event: NSEvent) {
            guard event.clickCount == 2,
                  let probeView,
                  let window = probeView.window,
                  event.window === window else {
                return
            }

            let ptInProbe = probeView.convert(event.locationInWindow, from: nil)
            guard probeView.bounds.contains(ptInProbe),
                  let hitView = window.contentView?.hitTest(event.locationInWindow),
                  let tableView = enclosingTableView(from: hitView) else {
                return
            }

            let ptInTable = tableView.convert(event.locationInWindow, from: nil)
            let row = tableView.row(at: ptInTable)
            guard row >= 0 else { return }

            let handler = onDoubleClickRow
            DispatchQueue.main.async {
                handler(row)
            }
        }

        private func enclosingTableView(from view: NSView) -> NSTableView? {
            var current: NSView? = view
            while let v = current {
                if let table = v as? NSTableView {
                    return table
                }
                current = v.superview
            }
            return nil
        }

        deinit {
            removeMonitor()
        }
    }
}

private struct SplitViewConfigurator: NSViewRepresentable {
    let autosaveName: String
    let defaultSidebarWidth: CGFloat
    let minSidebarWidth: CGFloat
    let maxSidebarWidth: CGFloat

    func makeCoordinator() -> Coordinator {
        Coordinator(
            autosaveName: autosaveName,
            defaultSidebarWidth: defaultSidebarWidth,
            minSidebarWidth: minSidebarWidth,
            maxSidebarWidth: maxSidebarWidth
        )
    }

    func makeNSView(context: Context) -> ProbeNSView {
        let view = ProbeNSView()
        view.onAttach = { [weak coordinator = context.coordinator, weak view] in
            guard let view else { return }
            coordinator?.attachIfNeeded(from: view)
        }
        return view
    }

    func updateNSView(_ nsView: ProbeNSView, context: Context) {
        context.coordinator.attachIfNeeded(from: nsView)
    }

    static func dismantleNSView(_ nsView: ProbeNSView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class ProbeNSView: NSView {
        var onAttach: (() -> Void)?

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onAttach?()
        }
    }

    @MainActor
    final class Coordinator {
        private let autosaveName: String
        private let defaultSidebarWidth: CGFloat
        private let minSidebarWidth: CGFloat
        private let maxSidebarWidth: CGFloat
        private weak var splitView: NSSplitView?
        private var didApplyInitialWidth = false
        private var isApplyingInitialWidth = false
        private var lastSavedWidth: CGFloat?
        private var resizeObserver: NSObjectProtocol?

        private var widthDefaultsKey: String {
            "AntigravitySplitWidth_\(autosaveName)"
        }

        init(autosaveName: String, defaultSidebarWidth: CGFloat, minSidebarWidth: CGFloat, maxSidebarWidth: CGFloat) {
            self.autosaveName = autosaveName
            self.defaultSidebarWidth = defaultSidebarWidth
            self.minSidebarWidth = minSidebarWidth
            self.maxSidebarWidth = maxSidebarWidth
        }

        func detach() {
            if let resizeObserver {
                NotificationCenter.default.removeObserver(resizeObserver)
                self.resizeObserver = nil
            }
        }

        func attachIfNeeded(from view: NSView) {
            guard let splitView = enclosingSplitView(from: view) else { return }
            if self.splitView !== splitView {
                detach()
                self.splitView = splitView
                self.didApplyInitialWidth = false
                self.isApplyingInitialWidth = false
                if splitView.autosaveName != autosaveName {
                    splitView.autosaveName = autosaveName
                }
                resizeObserver = NotificationCenter.default.addObserver(
                    forName: NSSplitView.didResizeSubviewsNotification,
                    object: splitView,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.handleDidResizeSubviews()
                    }
                }
            }

            if !didApplyInitialWidth && !isApplyingInitialWidth {
                isApplyingInitialWidth = true
                let saved = UserDefaults.standard.object(forKey: widthDefaultsKey) as? Double
                let target = min(max(saved.map { CGFloat($0) } ?? defaultSidebarWidth, minSidebarWidth), maxSidebarWidth)
                lastSavedWidth = target
                DispatchQueue.main.async { [weak self, weak splitView] in
                    guard let self, let splitView, splitView.arrangedSubviews.count >= 2 else { return }
                    splitView.setPosition(target, ofDividerAt: 0)
                    self.didApplyInitialWidth = true
                    self.isApplyingInitialWidth = false
                }
            }
        }

        private func handleDidResizeSubviews() {
            guard let splitView,
                  splitView.arrangedSubviews.count >= 2,
                  didApplyInitialWidth else {
                return
            }
            let width = splitView.arrangedSubviews[0].frame.width
            guard width >= minSidebarWidth - 1, width <= maxSidebarWidth + 1 else { return }
            if let lastSavedWidth, abs(width - lastSavedWidth) < 0.5 {
                return
            }
            lastSavedWidth = width
            UserDefaults.standard.set(Double(width), forKey: widthDefaultsKey)
        }

        private func enclosingSplitView(from view: NSView) -> NSSplitView? {
            var current: NSView? = view.superview
            while let v = current {
                if let split = v as? NSSplitView {
                    return split
                }
                current = v.superview
            }
            return nil
        }
    }
}

private struct SidebarBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

private struct WindowChromeConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> ChromeView {
        ChromeView()
    }

    func updateNSView(_ nsView: ChromeView, context: Context) {
        nsView.applyChrome()
    }

    final class ChromeView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            applyChrome()
            DispatchQueue.main.async { [weak self] in
                self?.applyChrome()
            }
        }

        func applyChrome() {
            guard let window else { return }
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.tabbingMode = .disallowed
            window.styleMask.insert([.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView])
            if window.toolbar != nil {
                window.toolbar = nil
            }
            window.isMovableByWindowBackground = true
            for type: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
                if let button = window.standardWindowButton(type) {
                    button.isHidden = false
                    button.superview?.isHidden = false
                    button.superview?.superview?.isHidden = false
                }
            }
        }
    }
}

struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> DragNSView {
        DragNSView()
    }

    func updateNSView(_ nsView: DragNSView, context: Context) {}

    final class DragNSView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }

        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}

struct TranscriptWindowView: View {
    @EnvironmentObject private var store: ConversationStore
    let conversationID: String

    var body: some View {
        TranscriptWindowContent(
            store: store,
            detail: store.detailState,
            transcriptCache: store.transcriptCache,
            conversationID: conversationID
        )
    }
}

private struct CachedTranscriptContainer: View {
    let store: ConversationStore
    @ObservedObject var detail: DetailState
    @ObservedObject var transcriptCache: TranscriptCache
    let conversation: Conversation
    let isPopout: Bool
    let isInIncinerator: Bool
    let onMoveToIncinerator: () -> Void
    var onRestore: (() -> Void)? = nil
    var onPopout: (() -> Void)? = nil

    var body: some View {
        let payload = transcriptCache.payload(for: conversation.id)
        let isLoading = (isPopout || detail.loadingTranscriptID == conversation.id) && payload == nil
        TranscriptView(
            conversation: conversation,
            entries: payload?.entries ?? [],
            renderedBlocksByEntry: payload?.renderedBlocks ?? [:],
            isLoading: isLoading,
            showThinking: $detail.showThinking,
            showToolCalls: $detail.showToolCalls,
            showErrors: $detail.showErrors,
            isPopout: isPopout,
            isInIncinerator: isInIncinerator,
            onOpenInAntigravity: {
                store.openInAntigravity(conversation)
            },
            onMoveToIncinerator: onMoveToIncinerator,
            onRestore: onRestore,
            onPopout: onPopout
        )
    }
}

private struct TranscriptWindowContent: View {
    let store: ConversationStore
    @ObservedObject var detail: DetailState
    @ObservedObject var transcriptCache: TranscriptCache
    @Environment(\.dismiss) private var dismiss
    let conversationID: String

    var body: some View {
        Group {
            if let conv = store.conversation(for: conversationID) {
                CachedTranscriptContainer(
                    store: store,
                    detail: detail,
                    transcriptCache: transcriptCache,
                    conversation: conv,
                    isPopout: true,
                    isInIncinerator: store.isInIncinerator(conv.id),
                    onMoveToIncinerator: {
                        store.moveToIncinerator(id: conv.id)
                        dismiss()
                    },
                    onRestore: {
                        store.restoreFromIncinerator(id: conv.id)
                    }
                )
                .navigationTitle(conv.displayTitle)
                .onAppear {
                    store.loadTranscriptIfNeeded(for: conv.id, forceReload: true, cancelPrevious: false)
                }
            } else {
                ContentUnavailableView(
                    "Conversation Unavailable",
                    systemImage: "trash",
                    description: Text("This conversation may have been incinerated.")
                )
            }
        }
        .frame(minWidth: 680, minHeight: 520)
    }
}

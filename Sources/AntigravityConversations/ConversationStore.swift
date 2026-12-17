import Foundation
import Combine
import AppKit
import AntigravityCore

@MainActor
final class TranscriptCache: ObservableObject {
    @Published private(set) var revision: UInt64 = 0
    private let backing = BoundedTranscriptCache(countLimit: 3, totalCostLimit: 24 * 1024 * 1024)

    func contains(_ id: String) -> Bool {
        backing.contains(id)
    }

    func payload(for id: String) -> CachedTranscriptPayload? {
        backing.get(id)
    }

    func setTranscript(id: String, entries: [TranscriptEntry], renderedBlocks: [String: [RenderedBlock]]) {
        backing.set(CachedTranscriptPayload(id: id, entries: entries, renderedBlocks: renderedBlocks))
        revision &+= 1
    }

    func invalidate(id: String) {
        if backing.contains(id) {
            backing.invalidate(id)
            revision &+= 1
        }
    }

    func evictNonActive(keeping activeID: String?) {
        backing.evictNonActive(keeping: activeID)
    }
}

@MainActor
final class SidebarState: ObservableObject {
    @Published var selectedID: String? {
        didSet {
            if selectedID != oldValue {
                onSelectionChange?(selectedID)
            }
        }
    }
    @Published var searchText: String = "" {
        didSet {
            if searchText != oldValue {
                onFilterChange?()
            }
        }
    }
    @Published var sortOption: SortOption = .newest {
        didSet {
            if sortOption != oldValue {
                onFilterChange?()
            }
        }
    }
    @Published var showSubagents: Bool = UserDefaults.standard.bool(forKey: "AntigravityShowSubagents") {
        didSet {
            if showSubagents != oldValue {
                UserDefaults.standard.set(showSubagents, forKey: "AntigravityShowSubagents")
                onFilterChange?()
            }
        }
    }
    @Published var expandedParentIDs: Set<String> = [] {
        didSet {
            if expandedParentIDs != oldValue {
                onFilterChange?()
            }
        }
    }
    @Published var collapsedSubagentParentIDs: Set<String> = [] {
        didSet {
            if collapsedSubagentParentIDs != oldValue {
                onFilterChange?()
            }
        }
    }
    @Published var isViewingIncinerator: Bool = false

    @Published fileprivate(set) var sidebarItems: [SidebarRowItem] = []
    @Published fileprivate(set) var activeConversationsCount: Int = 0
    @Published fileprivate(set) var activeSubagentCount: Int = 0
    @Published fileprivate(set) var visibleTopLevelCount: Int = 0
    @Published fileprivate(set) var totalDiskSizeFormatted: String = "0 bytes"
    @Published fileprivate(set) var incineratedCount: Int = 0
    @Published fileprivate(set) var incineratorSizeFormatted: String = "0 bytes"

    fileprivate var onSelectionChange: ((String?) -> Void)?
    fileprivate var onFilterChange: (() -> Void)?
}

@MainActor
final class DetailState: ObservableObject {
    @Published var showThinking: Bool = false
    @Published var showToolCalls: Bool = false
    @Published var showErrors: Bool = false
    @Published fileprivate(set) var selectedID: String?
    @Published fileprivate(set) var loadingTranscriptID: String?
    @Published fileprivate(set) var isViewingIncinerator: Bool = false
    @Published var incineratorPreviewID: String? {
        didSet {
            if incineratorPreviewID != oldValue {
                onIncineratorPreviewChange?(incineratorPreviewID)
            }
        }
    }
    @Published fileprivate(set) var incineratedConversations: [Conversation] = []
    @Published fileprivate(set) var incineratorSizeFormatted: String = "0 bytes"

    fileprivate var onIncineratorPreviewChange: ((String?) -> Void)?
}

@MainActor
final class ConversationStore: ObservableObject {
    @Published private(set) var conversations: [Conversation] = []
    @Published var alertMessage: String?

    let sidebarState = SidebarState()
    let detailState = DetailState()
    let transcriptCache = TranscriptCache()

    private var conversationsByID: [String: Conversation] = [:]
    private var incineratorIDs: Set<String> = []
    private var loadedModifiedByID: [String: Date] = [:]
    private var activeLoadTask: Task<Void, Never>?
    private var activeLoadID: String?

    private static let incineratorDefaultsKey = "AntigravityIncineratorIDs"
    let paths: AntigravityPaths
    private var watchers: [DispatchSourceFileSystemObject] = []
    private var memoryPressureSource: DispatchSourceMemoryPressure?
    private var debounceWorkItem: DispatchWorkItem?

    var selectedID: String? {
        get { sidebarState.selectedID }
        set { sidebarState.selectedID = newValue }
    }

    var isViewingIncinerator: Bool {
        get { sidebarState.isViewingIncinerator }
        set {
            sidebarState.isViewingIncinerator = newValue
            detailState.isViewingIncinerator = newValue
        }
    }

    var selectedConversation: Conversation? {
        guard let id = detailState.selectedID, !incineratorIDs.contains(id) else { return nil }
        return conversationsByID[id]
    }

    var incineratorPreviewConversation: Conversation? {
        let items = detailState.incineratedConversations
        if let id = detailState.incineratorPreviewID, let match = items.first(where: { $0.id == id }) {
            return match
        }
        return items.first
    }

    init(paths: AntigravityPaths = AntigravityPaths()) {
        self.paths = paths
        if let saved = UserDefaults.standard.stringArray(forKey: Self.incineratorDefaultsKey) {
            self.incineratorIDs = Set(saved)
        }

        sidebarState.onSelectionChange = { [weak self] newID in
            self?.handleSidebarSelectionChange(newID)
        }
        sidebarState.onFilterChange = { [weak self] in
            self?.recomputeSidebarAndIncineratorLists()
        }
        detailState.onIncineratorPreviewChange = { [weak self] newPreviewID in
            guard let self, self.isViewingIncinerator, let newPreviewID else { return }
            self.loadTranscriptIfNeeded(for: newPreviewID, cancelPrevious: true)
        }

        refresh()
        startWatching()
        startMemoryPressureMonitoring()
    }

    deinit {
        activeLoadTask?.cancel()
        debounceWorkItem?.cancel()
        memoryPressureSource?.cancel()
        for source in watchers {
            source.cancel()
        }
    }

    private func handleSidebarSelectionChange(_ newID: String?) {
        if sidebarState.isViewingIncinerator && newID != nil {
            isViewingIncinerator = false
        }
        detailState.selectedID = newID
        guard let newID else {
            activeLoadTask?.cancel()
            activeLoadTask = nil
            activeLoadID = nil
            detailState.loadingTranscriptID = nil
            return
        }
        loadTranscriptIfNeeded(for: newID, cancelPrevious: true)
    }

    func selectConversation(_ id: String?) {
        if isViewingIncinerator && id != nil {
            isViewingIncinerator = false
        }
        if sidebarState.selectedID != id {
            sidebarState.selectedID = id
        } else if let id {
            detailState.selectedID = id
            loadTranscriptIfNeeded(for: id, cancelPrevious: true)
        }
    }

    private func saveIncineratorDefaults() {
        let snapshot = Array(incineratorIDs)
        let key = Self.incineratorDefaultsKey
        Task.detached(priority: .utility) {
            UserDefaults.standard.set(snapshot, forKey: key)
        }
    }

    private func recomputeSidebarAndIncineratorLists() {
        var activeList: [Conversation] = []
        var stagedList: [Conversation] = []
        var stagedBytes: Int64 = 0

        activeList.reserveCapacity(conversations.count)
        for conv in conversations {
            if incineratorIDs.contains(conv.id) {
                stagedList.append(conv)
                stagedBytes += conv.diskSizeBytes
            } else {
                activeList.append(conv)
            }
        }

        let stagedSorted = SidebarGrouper.sort(stagedList, by: sidebarState.sortOption)
        let stagedFormatted = ByteCountFormatter.string(fromByteCount: stagedBytes, countStyle: .file)

        let layout = SidebarGrouper.buildSidebarLayout(
            activeConversations: activeList,
            sortOption: sidebarState.sortOption,
            searchText: sidebarState.searchText,
            showSubagents: sidebarState.showSubagents,
            expandedParentIDs: sidebarState.expandedParentIDs,
            collapsedInSubagentModeIDs: sidebarState.collapsedSubagentParentIDs
        )
        let activeFormatted = ByteCountFormatter.string(fromByteCount: layout.totalDiskSizeBytes, countStyle: .file)

        sidebarState.sidebarItems = layout.items
        sidebarState.activeConversationsCount = layout.activeTopLevelCount
        sidebarState.activeSubagentCount = layout.activeSubagentCount
        sidebarState.visibleTopLevelCount = layout.visibleTopLevelCount
        sidebarState.totalDiskSizeFormatted = activeFormatted
        sidebarState.incineratedCount = stagedSorted.count
        sidebarState.incineratorSizeFormatted = stagedFormatted

        detailState.incineratedConversations = stagedSorted
        detailState.incineratorSizeFormatted = stagedFormatted
    }

    func toggleSubagentsExpanded(for parentID: String) {
        if sidebarState.showSubagents {
            if sidebarState.collapsedSubagentParentIDs.contains(parentID) {
                sidebarState.collapsedSubagentParentIDs.remove(parentID)
            } else {
                sidebarState.collapsedSubagentParentIDs.insert(parentID)
            }
        } else if sidebarState.expandedParentIDs.contains(parentID) {
            sidebarState.expandedParentIDs.remove(parentID)
        } else {
            sidebarState.expandedParentIDs.insert(parentID)
        }
    }

    func conversation(for id: String) -> Conversation? {
        conversationsByID[id]
    }

    func isInIncinerator(_ id: String) -> Bool {
        incineratorIDs.contains(id)
    }

    func refresh() {
        let paths = self.paths
        Task.detached(priority: .userInitiated) {
            let loaded: [Conversation] = autoreleasepool {
                ConversationRepository.loadAllConversations(paths: paths)
            }
            await MainActor.run { [weak self] in
                guard let self else { return }
                var map: [String: Conversation] = [:]
                map.reserveCapacity(loaded.count)
                for conv in loaded {
                    map[conv.id] = conv
                }

                let existingIDs = Set(map.keys)
                self.conversations = loaded
                self.conversationsByID = map
                self.incineratorIDs = self.incineratorIDs.intersection(existingIDs)
                self.recomputeSidebarAndIncineratorLists()

                if let selectedID = self.sidebarState.selectedID,
                   (!existingIDs.contains(selectedID) || self.incineratorIDs.contains(selectedID)) {
                    self.sidebarState.selectedID = nil
                }
                if !self.isViewingIncinerator && self.sidebarState.selectedID == nil {
                    self.sidebarState.selectedID = self.sidebarState.sidebarItems.first?.id
                }
                if let previewID = self.detailState.incineratorPreviewID,
                   !self.incineratorIDs.contains(previewID) {
                    self.detailState.incineratorPreviewID = self.detailState.incineratedConversations.first?.id
                }

                for conv in loaded {
                    if let cachedMod = self.loadedModifiedByID[conv.id], cachedMod != conv.lastModified {
                        self.transcriptCache.invalidate(id: conv.id)
                        self.loadedModifiedByID.removeValue(forKey: conv.id)
                    }
                }
                if let selected = self.selectedConversation {
                    self.loadTranscriptIfNeeded(for: selected.id, cancelPrevious: true)
                }
                if self.isViewingIncinerator, let preview = self.incineratorPreviewConversation {
                    self.loadTranscriptIfNeeded(for: preview.id, cancelPrevious: true)
                }
            }
        }
    }

    func loadTranscriptIfNeeded(for id: String, forceReload: Bool = false, cancelPrevious: Bool = true) {
        if cancelPrevious {
            activeLoadTask?.cancel()
            activeLoadTask = nil
            activeLoadID = id
        }

        if !forceReload, transcriptCache.contains(id) {
            if cancelPrevious && detailState.loadingTranscriptID != nil {
                detailState.loadingTranscriptID = nil
            }
            return
        }

        if cancelPrevious {
            detailState.loadingTranscriptID = id
        }

        let brainDir = paths.brainDir.appendingPathComponent(id, isDirectory: true)
        let modDate = conversationsByID[id]?.lastModified ?? .distantPast

        let task = Task.detached(priority: .userInitiated) {
            let result: (entries: [TranscriptEntry], rendered: [String: [RenderedBlock]])? = autoreleasepool {
                if Task.isCancelled { return nil }
                let entries = TranscriptParser.loadTranscript(brainDir: brainDir)
                if Task.isCancelled { return nil }

                var rendered: [String: [RenderedBlock]] = [:]
                rendered.reserveCapacity(entries.count)
                for entry in entries where entry.kind == .user || entry.kind == .assistant {
                    if Task.isCancelled { return nil }
                    rendered[entry.id] = MarkdownBlockParser.parse(entry.text)
                }
                if Task.isCancelled { return nil }
                return (entries, rendered)
            }

            guard let result, !Task.isCancelled else { return }

            await MainActor.run { [weak self] in
                guard let self else { return }
                if cancelPrevious {
                    guard !Task.isCancelled, self.activeLoadID == id else { return }
                }
                self.transcriptCache.setTranscript(id: id, entries: result.entries, renderedBlocks: result.rendered)
                self.loadedModifiedByID[id] = modDate
                if self.detailState.loadingTranscriptID == id {
                    self.detailState.loadingTranscriptID = nil
                }
            }
        }

        if cancelPrevious {
            activeLoadTask = task
        }
    }

    private func nextRemainingID(after id: String, in orderedIDs: [String], excluding excludedIDs: Set<String>) -> String? {
        if let idx = orderedIDs.firstIndex(of: id) {
            for nextIdx in (idx + 1)..<orderedIDs.count where !excludedIDs.contains(orderedIDs[nextIdx]) {
                return orderedIDs[nextIdx]
            }
            for prevIdx in stride(from: idx - 1, through: 0, by: -1) where !excludedIDs.contains(orderedIDs[prevIdx]) {
                return orderedIDs[prevIdx]
            }
        }
        return orderedIDs.first(where: { !excludedIDs.contains($0) })
    }

    func moveToIncinerator(id: String) {
        let cascade = SidebarGrouper.cascadeIDs(for: id, in: conversations)
        let nextCandidate = nextRemainingID(
            after: id,
            in: sidebarState.sidebarItems.map(\.id),
            excluding: cascade
        )

        incineratorIDs.formUnion(cascade)
        saveIncineratorDefaults()
        for removedID in cascade {
            transcriptCache.invalidate(id: removedID)
        }
        if detailState.incineratorPreviewID == nil {
            detailState.incineratorPreviewID = id
        }
        recomputeSidebarAndIncineratorLists()

        if let selected = sidebarState.selectedID, cascade.contains(selected) {
            sidebarState.selectedID = nextCandidate
        }
    }

    func restoreFromIncinerator(id: String) {
        let cascade = SidebarGrouper.cascadeIDs(for: id, in: conversations)
        let nextPreview = nextRemainingID(
            after: id,
            in: detailState.incineratedConversations.map(\.id),
            excluding: cascade
        )

        incineratorIDs.subtract(cascade)
        saveIncineratorDefaults()
        recomputeSidebarAndIncineratorLists()

        if let preview = detailState.incineratorPreviewID, cascade.contains(preview) {
            detailState.incineratorPreviewID = nextPreview
        }
        if !isViewingIncinerator {
            sidebarState.selectedID = id
        }
    }

    func restoreAllFromIncinerator() {
        let firstRestored = detailState.incineratedConversations.first?.id
        incineratorIDs.removeAll()
        saveIncineratorDefaults()
        detailState.incineratorPreviewID = nil
        isViewingIncinerator = false
        recomputeSidebarAndIncineratorLists()

        if sidebarState.selectedID == nil {
            sidebarState.selectedID = firstRestored ?? sidebarState.sidebarItems.first?.id
        }
    }

    func incinerateAll() {
        let ids = Array(incineratorIDs)
        guard !ids.isEmpty else { return }
        let paths = self.paths
        Task.detached(priority: .userInitiated) {
            do {
                try ConversationRepository.deleteConversations(ids: ids, paths: paths, runCLI: true)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    let idSet = Set(ids)
                    for id in ids {
                        self.transcriptCache.invalidate(id: id)
                        self.loadedModifiedByID.removeValue(forKey: id)
                    }
                    self.incineratorIDs.subtract(idSet)
                    self.saveIncineratorDefaults()
                    self.detailState.incineratorPreviewID = nil
                    self.refresh()
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.alertMessage = "Failed to incinerate conversations: \(error.localizedDescription)"
                }
            }
        }
    }

    func openInAntigravity(_ conversation: Conversation) {
        do {
            try ConversationRepository.openInTerminal(conversation: conversation)
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    func renameConversation(_ conversation: Conversation, to newTitle: String) {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != conversation.title else { return }
        let previousTitle = conversation.title

        if let idx = conversations.firstIndex(where: { $0.id == conversation.id }) {
            conversations[idx].title = trimmed
            conversationsByID[conversation.id]?.title = trimmed
            recomputeSidebarAndIncineratorLists()
        }

        let paths = self.paths
        let id = conversation.id
        Task.detached(priority: .userInitiated) {
            do {
                try ConversationRepository.renameConversation(id: id, newTitle: trimmed, paths: paths)
            } catch {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    if let idx = self.conversations.firstIndex(where: { $0.id == id }) {
                        self.conversations[idx].title = previousTitle
                        self.conversationsByID[id]?.title = previousTitle
                        self.recomputeSidebarAndIncineratorLists()
                    }
                    self.alertMessage = "Failed to rename conversation: \(error.localizedDescription)"
                }
            }
        }
    }

    func revealBrainFolder(for id: String) {
        let dir = paths.brainDir.appendingPathComponent(id, isDirectory: true)
        NSWorkspace.shared.activateFileViewerSelecting([dir])
    }

    private func startMemoryPressureMonitoring() {
        let source = DispatchSource.makeMemoryPressureSource(
            eventMask: [.warning, .critical],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            self?.handleMemoryPressure()
        }
        source.resume()
        memoryPressureSource = source
    }

    private func handleMemoryPressure() {
        let keepID = isViewingIncinerator ? detailState.incineratorPreviewID : detailState.selectedID
        transcriptCache.evictNonActive(keeping: keepID)
    }

    private func startWatching() {
        let watchTargets = [paths.brainDir, paths.annotationsDir, paths.summariesDB, paths.summariesWAL]
        for url in watchTargets {
            let fd = open(url.path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .delete, .rename, .extend],
                queue: .main
            )
            source.setEventHandler { [weak self] in
                self?.scheduleDebouncedRefresh()
            }
            source.setCancelHandler {
                close(fd)
            }
            source.resume()
            watchers.append(source)
        }
    }

    private func scheduleDebouncedRefresh() {
        debounceWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.refresh()
        }
        debounceWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: item)
    }
}

import Foundation

public struct SidebarRowItem: Identifiable, Hashable, Sendable {
    public let conversation: Conversation
    public let isNestedChild: Bool
    public let subagentCount: Int
    public let isExpanded: Bool

    public var id: String { conversation.id }

    public init(
        conversation: Conversation,
        isNestedChild: Bool = false,
        subagentCount: Int = 0,
        isExpanded: Bool = false
    ) {
        self.conversation = conversation
        self.isNestedChild = isNestedChild
        self.subagentCount = subagentCount
        self.isExpanded = isExpanded
    }
}

public struct SidebarLayoutResult: Sendable {
    public let items: [SidebarRowItem]
    public let activeTopLevelCount: Int
    public let activeSubagentCount: Int
    public let visibleTopLevelCount: Int
    public let totalDiskSizeBytes: Int64
}

public enum SidebarGrouper {
    public static func sort(_ list: [Conversation], by option: SortOption) -> [Conversation] {
        switch option {
        case .newest:
            return list.sorted { $0.lastModified > $1.lastModified }
        case .largestSize:
            return list.sorted { $0.diskSizeBytes > $1.diskSizeBytes }
        case .mostSteps:
            return list.sorted { $0.stepCount > $1.stepCount }
        case .titleAZ:
            return list.sorted {
                $0.displayTitle.localizedCaseInsensitiveCompare($1.displayTitle) == .orderedAscending
            }
        }
    }

    /// Returns `id` plus any linked child subagent IDs so staging/restoring a parent keeps its subagents together.
    public static func cascadeIDs(for id: String, in conversations: [Conversation]) -> Set<String> {
        var ids: Set<String> = [id]
        for conv in conversations where conv.parentConversationId == id {
            ids.insert(conv.id)
        }
        return ids
    }

    public static func buildSidebarLayout(
        activeConversations: [Conversation],
        sortOption: SortOption,
        searchText: String,
        showSubagents: Bool,
        expandedParentIDs: Set<String>,
        collapsedInSubagentModeIDs: Set<String> = []
    ) -> SidebarLayoutResult {
        var activeByID: [String: Conversation] = [:]
        activeByID.reserveCapacity(activeConversations.count)
        var totalBytes: Int64 = 0
        for conv in activeConversations {
            activeByID[conv.id] = conv
            totalBytes += conv.diskSizeBytes
        }

        var topLevelNonSubagents: [Conversation] = []
        var childrenByParent: [String: [Conversation]] = [:]
        var orphanSubagents: [Conversation] = []
        var totalSubagents = 0

        for conv in activeConversations {
            if conv.isSubagent {
                totalSubagents += 1
                if let pid = conv.parentConversationId, !pid.isEmpty, pid != conv.id, activeByID[pid] != nil {
                    childrenByParent[pid, default: []].append(conv)
                } else {
                    orphanSubagents.append(conv)
                }
            } else {
                topLevelNonSubagents.append(conv)
            }
        }

        let trimmedQuery = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed = trimmedQuery.isEmpty ? nil : parseSearchQuery(trimmedQuery)
        let sortedTop = sort(topLevelNonSubagents, by: sortOption)
        var items: [SidebarRowItem] = []

        // When "Show Subagents" is enabled, show ONLY subagents:
        // linked subagents grouped under their parent (expanded) + orphan subagents at top level.
        if showSubagents {
            var visibleSubagentCount = 0
            for parent in sortedTop {
                let children = sort(childrenByParent[parent.id] ?? [], by: sortOption)
                let matchingChildren = parsed == nil ? children : children.filter { parsed!.matches($0) }
                guard !matchingChildren.isEmpty else { continue }

                let isExpanded = !collapsedInSubagentModeIDs.contains(parent.id)
                visibleSubagentCount += matchingChildren.count
                items.append(SidebarRowItem(
                    conversation: parent,
                    isNestedChild: false,
                    subagentCount: children.count,
                    isExpanded: isExpanded
                ))
                if isExpanded {
                    for child in matchingChildren {
                        items.append(SidebarRowItem(
                            conversation: child,
                            isNestedChild: true,
                            subagentCount: 0,
                            isExpanded: false
                        ))
                    }
                }
            }

            let sortedOrphans = sort(orphanSubagents, by: sortOption)
            for orphan in sortedOrphans where parsed?.matches(orphan) ?? true {
                visibleSubagentCount += 1
                items.append(SidebarRowItem(
                    conversation: orphan,
                    isNestedChild: false,
                    subagentCount: 0,
                    isExpanded: false
                ))
            }

            return SidebarLayoutResult(
                items: items,
                activeTopLevelCount: topLevelNonSubagents.count,
                activeSubagentCount: totalSubagents,
                visibleTopLevelCount: visibleSubagentCount,
                totalDiskSizeBytes: totalBytes
            )
        }

        var visibleTopCount = 0
        for parent in sortedTop {
            let children = sort(childrenByParent[parent.id] ?? [], by: sortOption)
            let isParentExpanded = !children.isEmpty && expandedParentIDs.contains(parent.id)

            if let parsed {
                let parentMatches = parsed.matches(parent)
                let matchingChildren = isParentExpanded ? children.filter { parsed.matches($0) } : []
                guard parentMatches || !matchingChildren.isEmpty else { continue }

                visibleTopCount += 1
                let showChildren = !matchingChildren.isEmpty || isParentExpanded
                items.append(SidebarRowItem(
                    conversation: parent,
                    isNestedChild: false,
                    subagentCount: children.count,
                    isExpanded: showChildren
                ))
                if showChildren {
                    let childrenToShow = matchingChildren.isEmpty ? children : matchingChildren
                    for child in childrenToShow {
                        items.append(SidebarRowItem(
                            conversation: child,
                            isNestedChild: true,
                            subagentCount: 0,
                            isExpanded: false
                        ))
                    }
                }
            } else {
                visibleTopCount += 1
                items.append(SidebarRowItem(
                    conversation: parent,
                    isNestedChild: false,
                    subagentCount: children.count,
                    isExpanded: isParentExpanded
                ))
                if isParentExpanded {
                    for child in children {
                        items.append(SidebarRowItem(
                            conversation: child,
                            isNestedChild: true,
                            subagentCount: 0,
                            isExpanded: false
                        ))
                    }
                }
            }
        }

        return SidebarLayoutResult(
            items: items,
            activeTopLevelCount: topLevelNonSubagents.count,
            activeSubagentCount: totalSubagents,
            visibleTopLevelCount: visibleTopCount,
            totalDiskSizeBytes: totalBytes
        )
    }

    private struct ParsedQuery {
        let titleOnly: Bool
        let term: String

        func matches(_ conv: Conversation) -> Bool {
            if term.isEmpty {
                return true
            }
            if conv.displayTitle.lowercased().contains(term) {
                return true
            }
            if titleOnly {
                return false
            }
            if conv.agentName.lowercased().contains(term) {
                return true
            }
            if (conv.workspacePath ?? "").lowercased().contains(term) {
                return true
            }
            if conv.preview.lowercased().contains(term) {
                return true
            }
            if conv.id.lowercased().contains(term) {
                return true
            }
            return false
        }
    }

    private static func parseSearchQuery(_ raw: String) -> ParsedQuery {
        var working = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var titleOnly = false

        if working.lowercased().hasPrefix("title:") {
            titleOnly = true
            working = String(working.dropFirst("title:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        return ParsedQuery(
            titleOnly: titleOnly,
            term: working.lowercased()
        )
    }
}

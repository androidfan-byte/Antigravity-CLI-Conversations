import SwiftUI
import AppKit
import AntigravityCore

struct TranscriptView: View {
    let conversation: Conversation
    let entries: [TranscriptEntry]
    let renderedBlocksByEntry: [String: [RenderedBlock]]
    var isLoading: Bool = false
    @Binding var showThinking: Bool
    @Binding var showToolCalls: Bool
    @Binding var showErrors: Bool
    var isPopout: Bool = false
    var isInIncinerator: Bool = false

    let onOpenInAntigravity: () -> Void
    let onMoveToIncinerator: () -> Void
    var onRestore: (() -> Void)? = nil
    var onPopout: (() -> Void)? = nil

    @State private var findText: String = ""
    @State private var showFindBar: Bool = false
    @State private var cachedRows: [TranscriptDisplayRow] = []
    @State private var cachedErrorCount: Int = 0

    private struct TranscriptDisplayRow: Identifiable, Equatable {
        let entry: TranscriptEntry
        let showHeader: Bool
        let isGroupedWithNext: Bool

        var id: String { entry.id }
    }

    private func recomputeDisplayRows() {
        var errs = 0
        for entry in entries where entry.kind == .error {
            errs += 1
        }
        cachedErrorCount = errs

        let q = findText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let hasQuery = !q.isEmpty

        let visible = entries.filter { entry in
            switch entry.kind {
            case .user, .assistant:
                break
            case .thinking:
                guard showThinking else { return false }
            case .toolCall, .toolOutput:
                guard showToolCalls else { return false }
            case .system:
                guard conversation.isSubagent || showToolCalls else { return false }
            case .error:
                guard showErrors else { return false }
            }
            if hasQuery && !entry.text.lowercased().contains(q) {
                return false
            }
            return true
        }

        guard !visible.isEmpty else {
            cachedRows = []
            return
        }

        cachedRows = visible.indices.map { index in
            let entry = visible[index]
            let prevKind = index > 0 ? visible[index - 1].kind : nil
            let nextKind = index + 1 < visible.count ? visible[index + 1].kind : nil

            let collapseHeader = entry.kind == .assistant && prevKind == .assistant
            let groupedWithNext = entry.kind == .assistant && nextKind == .assistant

            return TranscriptDisplayRow(
                entry: entry,
                showHeader: !collapseHeader,
                isGroupedWithNext: groupedWithNext
            )
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            if showFindBar {
                findBar
                Divider()
            }
            contentArea
        }
        .background(Color(nsColor: .textBackgroundColor))
        .onAppear {
            recomputeDisplayRows()
        }
        .onChange(of: entries) { _, _ in
            recomputeDisplayRows()
        }
        .onChange(of: showThinking) { _, _ in
            recomputeDisplayRows()
        }
        .onChange(of: showToolCalls) { _, _ in
            recomputeDisplayRows()
        }
        .onChange(of: showErrors) { _, _ in
            recomputeDisplayRows()
        }
        .onChange(of: findText) { _, _ in
            recomputeDisplayRows()
        }
    }

    private var headerBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(conversation.displayTitle)
                            .font(.title3.weight(.semibold))
                            .textSelection(.enabled)
                            .lineLimit(2)

                        if conversation.isRunning {
                            StatusBadge(text: "Active", color: .green)
                        }
                        if conversation.isSubagent {
                            StatusBadge(text: "Subagent", color: .orange)
                        }
                        if isInIncinerator {
                            StatusBadge(text: "In Incinerator", color: .red)
                        }
                    }

                    HStack(spacing: 12) {
                        if let workspacePath = conversation.workspacePath, !workspacePath.isEmpty {
                            Button {
                                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: workspacePath)
                            } label: {
                                Label(workspacePath, systemImage: "folder")
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .help("Reveal workspace folder in Finder")
                        }

                        Label("\(conversation.stepCount) steps", systemImage: "list.number")
                            .foregroundStyle(.secondary)

                        Label(conversation.formattedSize, systemImage: "internaldrive")
                            .foregroundStyle(.secondary)

                        Label(conversation.relativeTimeString(), systemImage: "clock")
                            .foregroundStyle(.secondary)
                    }
                    .font(.caption)
                }

                Spacer(minLength: 8)

                HStack(spacing: 8) {
                    if !conversation.isSubagent {
                        Button(action: onOpenInAntigravity) {
                            Label("Open in Antigravity", systemImage: "terminal")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.regular)
                    }

                    if !isPopout, let onPopout {
                        Button(action: onPopout) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                        }
                        .help("Open transcript in separate window")
                    }

                    if isInIncinerator, let onRestore {
                        Button(action: onRestore) {
                            Label("Restore", systemImage: "arrow.uturn.backward")
                        }
                        .buttonStyle(.bordered)
                    } else {
                        Button(role: .destructive, action: onMoveToIncinerator) {
                            Label("Move to Incinerator", systemImage: "flame")
                        }
                        .buttonStyle(.bordered)
                        .tint(.orange)
                    }
                }
            }

            HStack(spacing: 8) {
                FilterTogglePill(
                    title: "Thinking",
                    systemImage: "brain",
                    isOn: $showThinking,
                    activeTint: .accentColor
                )

                FilterTogglePill(
                    title: "Tool Steps",
                    systemImage: "wrench.and.screwdriver",
                    isOn: $showToolCalls,
                    activeTint: .teal
                )

                FilterTogglePill(
                    title: "Errors",
                    systemImage: "exclamationmark.triangle",
                    isOn: $showErrors,
                    activeTint: .red,
                    badgeCount: cachedErrorCount > 0 ? cachedErrorCount : nil,
                    badgeTint: .red
                )

                Divider()
                    .frame(height: 16)
                    .padding(.horizontal, 2)

                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        showFindBar.toggle()
                        if !showFindBar { findText = "" }
                    }
                } label: {
                    Label("Find in Transcript", systemImage: "magnifyingglass")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            Capsule(style: .continuous)
                                .fill(showFindBar ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05))
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(showFindBar ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.12), lineWidth: 1)
                        )
                        .foregroundStyle(showFindBar ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(conversation.id, forType: .string)
                } label: {
                    Text(conversation.id)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Click to copy conversation UUID")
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
    }

    private var findBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Filter messages in this conversation…", text: $findText)
                .textFieldStyle(.plain)
            if !findText.isEmpty {
                Button {
                    findText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            Text("\(cachedRows.count) shown")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    @ViewBuilder
    private var contentArea: some View {
        if isLoading && entries.isEmpty {
            VStack(spacing: 10) {
                ProgressView()
                Text("Loading transcript…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if entries.isEmpty {
            ContentUnavailableView(
                conversation.hasTranscript ? "No Displayable Messages" : "No Transcript Yet",
                systemImage: "text.bubble",
                description: Text(
                    conversation.hasTranscript
                    ? "Enable Thinking, Tool Steps, or Errors above to view non-message steps."
                    : "This conversation has no transcript log in its brain folder."
                )
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if cachedRows.isEmpty {
            ContentUnavailableView(
                "No Matching Messages",
                systemImage: "magnifyingglass",
                description: Text("Try clearing the transcript filter or toggling Thinking, Tool Steps, or Errors.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                List(cachedRows) { row in
                    TranscriptBubble(
                        entry: row.entry,
                        renderedBlocks: renderedBlocksByEntry[row.entry.id] ?? [],
                        showHeader: row.showHeader
                    )
                    .equatable()
                    .id(row.id)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(
                        top: row.showHeader ? 7 : 2,
                        leading: 16,
                        bottom: row.isGroupedWithNext ? 2 : 7,
                        trailing: 16
                    ))
                    .listRowBackground(Color.clear)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .environment(\.defaultMinListRowHeight, 64)
                .onChange(of: conversation.id) { _, _ in
                    if let firstID = cachedRows.first?.id {
                        var t = Transaction()
                        t.disablesAnimations = true
                        withTransaction(t) {
                            proxy.scrollTo(firstID, anchor: .top)
                        }
                    }
                }
            }
        }
    }
}

private struct FilterTogglePill: View {
    let title: String
    let systemImage: String
    @Binding var isOn: Bool
    let activeTint: Color
    var badgeCount: Int? = nil
    var badgeTint: Color = .red

    private var hasAlertBadge: Bool {
        (badgeCount ?? 0) > 0
    }

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.caption.weight(.medium))

                Text(title)
                    .font(.caption.weight(isOn ? .semibold : .medium))

                if let badgeCount, badgeCount > 0 {
                    Text("\(badgeCount)")
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(
                            Capsule(style: .continuous)
                                .fill(badgeTint.opacity(isOn ? 0.30 : 0.22))
                        )
                        .foregroundStyle(isOn ? badgeTint : badgeTint.opacity(0.95))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(
                Capsule(style: .continuous)
                    .fill(pillBackground)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(pillBorder, lineWidth: 1)
            )
            .foregroundStyle(pillForeground)
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var pillBackground: Color {
        if isOn {
            return activeTint.opacity(0.18)
        }
        if hasAlertBadge {
            return badgeTint.opacity(0.08)
        }
        return Color.primary.opacity(0.05)
    }

    private var pillBorder: Color {
        if isOn {
            return activeTint.opacity(0.55)
        }
        if hasAlertBadge {
            return badgeTint.opacity(0.32)
        }
        return Color.primary.opacity(0.12)
    }

    private var pillForeground: Color {
        if isOn {
            return activeTint
        }
        if hasAlertBadge {
            return .primary
        }
        return .secondary
    }
}

private struct TranscriptBubble: View, Equatable {
    let entry: TranscriptEntry
    let renderedBlocks: [RenderedBlock]
    let showHeader: Bool
    @State private var copied = false

    static func == (lhs: TranscriptBubble, rhs: TranscriptBubble) -> Bool {
        lhs.entry == rhs.entry &&
        lhs.renderedBlocks == rhs.renderedBlocks &&
        lhs.showHeader == rhs.showHeader
    }

    private static let assistantHeaderColor = Color(nsColor: NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor(srgbRed: 0.80, green: 0.70, blue: 1.0, alpha: 1.0)
        } else {
            return NSColor(srgbRed: 0.42, green: 0.16, blue: 0.74, alpha: 1.0)
        }
    })

    private static let modelBadgeForeground = Color(nsColor: NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor(white: 0.82, alpha: 1.0)
        } else {
            return NSColor(white: 0.30, alpha: 1.0)
        }
    })

    var body: some View {
        VStack(alignment: .leading, spacing: showHeader ? 7 : 0) {
            if showHeader {
                HStack(spacing: 6) {
                    Label(roleTitle, systemImage: roleIcon)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(roleColor)

                    if let model = entry.model, !model.isEmpty, entry.kind == .assistant {
                        Text(model)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(Self.modelBadgeForeground)
                    }

                    if let exitCode = entry.exitCode {
                        Text("exit \(exitCode)")
                            .font(.caption2.monospaced())
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(exitCode == 0 ? Color.green.opacity(0.14) : Color.red.opacity(0.14))
                            )
                            .foregroundStyle(exitCode == 0 ? .green : .red)
                    }

                    Spacer()

                    if let date = entry.createdAt {
                        Text(date, style: .time)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    copyButton
                        .opacity(copied ? 1 : 0.45)
                }
                .frame(minHeight: 18)
            }

            BubbleBodyView(entry: entry, renderedBlocks: renderedBlocks)
                .equatable()
                .padding(.trailing, showHeader ? 0 : 22)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, showHeader ? 12 : 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(bubbleBackground)
        )
        .overlay(alignment: .topTrailing) {
            if !showHeader {
                copyButton
                    .padding(.top, 9)
                    .padding(.trailing, 10)
                    .opacity(copied ? 1 : 0.35)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(borderColor, lineWidth: 1)
        )
    }

    private var copyButton: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(entry.text, forType: .string)
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                copied = false
            }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.caption2)
                .frame(width: 16, height: 16)
        }
        .buttonStyle(.borderless)
        .help("Copy message text")
    }

    private var roleTitle: String {
        switch entry.kind {
        case .user: return "You"
        case .assistant: return "Antigravity"
        case .thinking: return "Thinking"
        case .toolCall: return "Tool Call"
        case .toolOutput: return "Tool Output"
        case .system: return "System"
        case .error: return "Error"
        }
    }

    private var roleIcon: String {
        switch entry.kind {
        case .user: return "person.fill"
        case .assistant: return "sparkles"
        case .thinking: return "brain"
        case .toolCall: return "wrench.and.screwdriver"
        case .toolOutput: return "terminal"
        case .system: return "info.circle"
        case .error: return "exclamationmark.triangle.fill"
        }
    }

    private var roleColor: Color {
        switch entry.kind {
        case .user: return .accentColor
        case .assistant: return Self.assistantHeaderColor
        case .thinking: return .secondary
        case .toolCall: return .orange
        case .toolOutput: return .teal
        case .system: return .secondary
        case .error: return .red
        }
    }

    private var bubbleBackground: Color {
        switch entry.kind {
        case .user: return Color.accentColor.opacity(0.08)
        case .assistant: return Color(nsColor: .controlBackgroundColor)
        case .thinking: return Color.secondary.opacity(0.05)
        case .toolCall: return Color.orange.opacity(0.06)
        case .toolOutput: return Color.teal.opacity(0.05)
        case .system: return Color.secondary.opacity(0.05)
        case .error: return Color.red.opacity(0.08)
        }
    }

    private var borderColor: Color {
        switch entry.kind {
        case .user: return Color.accentColor.opacity(0.22)
        case .error: return Color.red.opacity(0.3)
        default: return Color.primary.opacity(0.08)
        }
    }
}

private struct BubbleBodyView: View, Equatable {
    let entry: TranscriptEntry
    let renderedBlocks: [RenderedBlock]

    static func == (lhs: BubbleBodyView, rhs: BubbleBodyView) -> Bool {
        lhs.entry == rhs.entry && lhs.renderedBlocks == rhs.renderedBlocks
    }

    var body: some View {
        Group {
            if entry.kind == .assistant || entry.kind == .user {
                MarkdownMessageText(blocks: renderedBlocks, fallbackText: entry.text)
            } else {
                Text(entry.text)
                    .font(.system(.callout, design: entry.kind == .toolCall || entry.kind == .toolOutput ? .monospaced : .default))
                    .foregroundStyle(entry.kind == .thinking ? .secondary : .primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .textSelection(.enabled)
    }
}

private struct MarkdownMessageText: View {
    let blocks: [RenderedBlock]
    let fallbackText: String

    var body: some View {
        if blocks.isEmpty {
            Text(fallbackText)
                .font(.body)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(blocks.enumerated()), id: \.element.id) { index, block in
                    blockView(for: block)
                        .padding(.top, topSpacing(for: index))
                }
            }
        }
    }

    private func topSpacing(for index: Int) -> CGFloat {
        guard index > 0 else { return 0 }
        let previous = blocks[index - 1]
        let current = blocks[index]

        switch current {
        case .heading(_, let level, _):
            return level <= 2 ? 14 : 11
        case .bulletItem:
            if case .bulletItem = previous {
                return 4
            }
            return 7
        case .code:
            return 9
        case .markdown, .plain:
            return 8
        }
    }

    @ViewBuilder
    private func blockView(for block: RenderedBlock) -> some View {
        switch block {
        case .markdown(_, let attributed):
            Text(attributed)
                .font(.body)
                .frame(maxWidth: .infinity, alignment: .leading)

        case .heading(_, let level, let attributed):
            Text(attributed)
                .font(headingFont(for: level))
                .frame(maxWidth: .infinity, alignment: .leading)

        case .bulletItem(_, let indentLevel, let marker, let attributed):
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(marker)
                    .font(marker == "•" ? .body.weight(.semibold) : .callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(minWidth: marker == "•" ? 10 : 18, alignment: .trailing)
                    .textSelection(.disabled)

                Text(attributed)
                    .font(.body)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, CGFloat(indentLevel * 16) + 2)

        case .plain(_, let content):
            Text(content)
                .font(.body)
                .frame(maxWidth: .infinity, alignment: .leading)

        case .code(_, let lang, let code):
            VStack(alignment: .leading, spacing: 4) {
                if !lang.isEmpty {
                    Text(lang)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.disabled)
                }
                Text(code)
                    .font(.system(.callout, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )
        }
    }

    private func headingFont(for level: Int) -> Font {
        switch level {
        case 1: return .title3.weight(.bold)
        case 2: return .headline.weight(.bold)
        case 3: return .subheadline.weight(.semibold)
        default: return .callout.weight(.semibold)
        }
    }
}

struct StatusBadge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.14))
            .foregroundStyle(color)
            .clipShape(Capsule())
    }
}

import Foundation

public enum SortOption: String, CaseIterable, Identifiable, Sendable {
    case newest = "Newest"
    case largestSize = "Largest"
    case mostSteps = "Most Steps"
    case titleAZ = "Title A–Z"

    public var id: String { rawValue }
}

public struct Conversation: Identifiable, Hashable, Sendable {
    public let id: String
    public var title: String
    public var preview: String
    public var stepCount: Int
    public var lastModified: Date
    public var workspacePath: String?
    public var workspaceName: String?
    public var diskSizeBytes: Int64
    public var status: String
    public var parentConversationId: String?
    public var nestingDepth: Int
    public var agentName: String
    public var hasTranscript: Bool

    public init(
        id: String,
        title: String,
        preview: String = "",
        stepCount: Int = 0,
        lastModified: Date = .distantPast,
        workspacePath: String? = nil,
        workspaceName: String? = nil,
        diskSizeBytes: Int64 = 0,
        status: String = "",
        parentConversationId: String? = nil,
        nestingDepth: Int = 0,
        agentName: String = "",
        hasTranscript: Bool = false
    ) {
        self.id = id
        self.title = title
        self.preview = preview
        self.stepCount = stepCount
        self.lastModified = lastModified
        self.workspacePath = workspacePath
        self.workspaceName = workspaceName
        self.diskSizeBytes = diskSizeBytes
        self.status = status
        self.parentConversationId = parentConversationId
        self.nestingDepth = nestingDepth
        self.agentName = agentName
        self.hasTranscript = hasTranscript
    }

    public var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return trimmed
        }
        let previewTrimmed = preview.trimmingCharacters(in: .whitespacesAndNewlines)
        if !previewTrimmed.isEmpty {
            let singleLine = previewTrimmed
                .components(separatedBy: .newlines)
                .joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if singleLine.count > 64 {
                return String(singleLine.prefix(64)) + "…"
            }
            return singleLine
        }
        let agentTrimmed = agentName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !agentTrimmed.isEmpty {
            return "@\(agentTrimmed)"
        }
        return "(untitled)"
    }

    public var isRunning: Bool {
        status.contains("RUNNING")
    }

    public var isSubagent: Bool {
        nestingDepth > 0 || !(parentConversationId?.isEmpty ?? true)
    }

    public var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: diskSizeBytes, countStyle: .file)
    }

    public func relativeTimeString(relativeTo now: Date = Date()) -> String {
        if lastModified <= Date(timeIntervalSince1970: 1) {
            return "—"
        }
        let delta = max(0, now.timeIntervalSince(lastModified))
        if delta < 60 {
            return "just now"
        }
        let minutes = Int(delta / 60)
        if minutes < 60 {
            return "\(minutes)m ago"
        }
        let hours = Int(delta / 3600)
        if hours < 24 {
            return "\(hours)h ago"
        }
        let days = Int(delta / 86400)
        if days < 30 {
            return "\(days)d ago"
        }
        let months = days / 30
        if months < 12 {
            return "\(months)mo ago"
        }
        return "\(days / 365)y ago"
    }
}

public enum TranscriptEntryKind: String, Sendable {
    case user
    case assistant
    case thinking
    case toolCall
    case toolOutput
    case system
    case error
}

public struct ToolCallInfo: Hashable, Sendable {
    public let name: String
    public let argsSummary: String

    public init(name: String, argsSummary: String) {
        self.name = name
        self.argsSummary = argsSummary
    }
}

public struct TranscriptEntry: Identifiable, Hashable, Sendable {
    public let id: String
    public let stepIndex: Int
    public let kind: TranscriptEntryKind
    public let text: String
    public let model: String?
    public let createdAt: Date?
    public let toolCalls: [ToolCallInfo]
    public let exitCode: Int?

    public init(
        id: String,
        stepIndex: Int,
        kind: TranscriptEntryKind,
        text: String,
        model: String? = nil,
        createdAt: Date? = nil,
        toolCalls: [ToolCallInfo] = [],
        exitCode: Int? = nil
    ) {
        self.id = id
        self.stepIndex = stepIndex
        self.kind = kind
        self.text = text
        self.model = model
        self.createdAt = createdAt
        self.toolCalls = toolCalls
        self.exitCode = exitCode
    }
}

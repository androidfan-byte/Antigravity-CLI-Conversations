import Foundation

public struct AntigravityPaths: Sendable {
    public let rootDir: URL

    public init(rootDir: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".gemini", isDirectory: true)
        .appendingPathComponent("antigravity-cli", isDirectory: true)) {
        self.rootDir = rootDir
    }

    public var brainDir: URL { rootDir.appendingPathComponent("brain", isDirectory: true) }
    public var conversationsDir: URL { rootDir.appendingPathComponent("conversations", isDirectory: true) }
    public var annotationsDir: URL { rootDir.appendingPathComponent("annotations", isDirectory: true) }
    public var presenceDir: URL { rootDir.appendingPathComponent("presence", isDirectory: true) }
    public var implicitDir: URL { rootDir.appendingPathComponent("implicit", isDirectory: true) }
    public var summariesDB: URL { rootDir.appendingPathComponent("conversation_summaries.db") }
    public var summariesWAL: URL { rootDir.appendingPathComponent("conversation_summaries.db-wal") }
    public var historyJSONL: URL { rootDir.appendingPathComponent("history.jsonl") }
    public var cacheDir: URL { rootDir.appendingPathComponent("cache", isDirectory: true) }
    public var metadataJSON: URL { cacheDir.appendingPathComponent("conversation_metadata.json") }
    public var lastConversationsJSON: URL { cacheDir.appendingPathComponent("last_conversations.json") }
}

public enum AnnotationParser {
    public static func readTitle(at url: URL) -> String? {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        // Match title:"..." supporting escaped quotes
        let pattern = #"title\s*:\s*"((?:[^"\\]|\\.)*)""#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return unescapeProtoString(String(text[range]))
    }

    public static func writeTitle(_ title: String, at url: URL) throws {
        let escaped = escapeProtoString(title)
        let newField = "title:\"\(escaped)\""
        if let existing = try? String(contentsOf: url, encoding: .utf8) {
            let pattern = #"title\s*:\s*"(?:[^"\\]|\\.)*""#
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: existing, range: NSRange(existing.startIndex..., in: existing)),
               let range = Range(match.range, in: existing) {
                let updated = existing.replacingCharacters(in: range, with: newField)
                try updated.write(to: url, atomically: true, encoding: .utf8)
                return
            }
            let sep = existing.isEmpty || existing.hasSuffix("\n") ? "" : "\n"
            try (existing + sep + newField).write(to: url, atomically: true, encoding: .utf8)
        } else {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try newField.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    private static func escapeProtoString(_ str: String) -> String {
        str
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
    }

    private static func unescapeProtoString(_ str: String) -> String {
        var result = ""
        var iter = str.makeIterator()
        while let ch = iter.next() {
            if ch == "\\", let next = iter.next() {
                switch next {
                case "n": result.append("\n")
                case "t": result.append("\t")
                case "\"": result.append("\"")
                case "\\": result.append("\\")
                default:
                    result.append(next)
                }
            } else {
                result.append(ch)
            }
        }
        return result
    }
}

public enum ConversationRepository {
    public static func loadAllConversations(paths: AntigravityPaths = AntigravityPaths()) -> [Conversation] {
        let fm = FileManager.default
        guard let brainEntries = try? fm.contentsOfDirectory(
            at: paths.brainDir,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let summaries = SQLiteStore.loadSummaries(dbURL: paths.summariesDB)
        var conversations: [Conversation] = []

        for dirURL in brainEntries {
            let values = try? dirURL.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey])
            guard values?.isDirectory == true else { continue }

            let id = dirURL.lastPathComponent
            let summary = summaries[id]

            let annotationURL = paths.annotationsDir.appendingPathComponent("\(id).pbtxt")
            let annotationTitle = AnnotationParser.readTitle(at: annotationURL) ?? ""
            let summaryTitle = summary?.title ?? ""
            let resolvedTitle = !annotationTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? annotationTitle
                : summaryTitle

            let logsDir = dirURL
                .appendingPathComponent(".system_generated", isDirectory: true)
                .appendingPathComponent("logs", isDirectory: true)
            let fullTranscriptURL = logsDir.appendingPathComponent("transcript_full.jsonl")
            let compactTranscriptURL = logsDir.appendingPathComponent("transcript.jsonl")
            let hasTranscript = fm.fileExists(atPath: fullTranscriptURL.path) || fm.fileExists(atPath: compactTranscriptURL.path)

            let convDBURL = paths.conversationsDir.appendingPathComponent("\(id).db")
            let diskSize = totalConversationSize(id: id, brainDir: dirURL, paths: paths)

            let dbModDate = (try? fm.attributesOfItem(atPath: convDBURL.path)[.modificationDate] as? Date)
            let transcriptModDate = (try? fm.attributesOfItem(atPath: fullTranscriptURL.path)[.modificationDate] as? Date)
            let dirModDate = values?.contentModificationDate
            let lastModified = summary?.lastModified ?? transcriptModDate ?? dbModDate ?? dirModDate ?? .distantPast

            let workspacePath = summary?.workspacePath
            let workspaceName = workspacePath.map { URL(fileURLWithPath: $0).lastPathComponent }

            var stepCount = summary?.stepCount ?? 0
            if stepCount == 0 {
                if let dbSteps = SQLiteStore.countSteps(conversationDBURL: convDBURL), dbSteps > 0 {
                    stepCount = dbSteps
                } else if hasTranscript {
                    let tURL = fm.fileExists(atPath: fullTranscriptURL.path) ? fullTranscriptURL : compactTranscriptURL
                    if let content = try? String(contentsOf: tURL, encoding: .utf8) {
                        stepCount = content.split(whereSeparator: \.isNewline).count
                    }
                }
            }

            let parentId = summary?.parentConversationId
            let nestingDepth = summary?.nestingDepth ?? 0
            let agentName = summary?.agentName ?? ""
            let isSubagent = nestingDepth > 0 || !(parentId?.isEmpty ?? true)

            var preview = summary?.preview ?? ""
            if preview.isEmpty, resolvedTitle.isEmpty, hasTranscript {
                let entries = TranscriptParser.loadTranscript(brainDir: dirURL)
                if isSubagent {
                    preview = TranscriptParser.extractSubagentTitleSummary(from: entries, agentName: agentName)
                } else if let firstUser = entries.first(where: { $0.kind == .user }) {
                    preview = firstUser.text
                } else if let firstSys = entries.first {
                    preview = firstSys.text
                }
            }

            conversations.append(Conversation(
                id: id,
                title: resolvedTitle,
                preview: preview,
                stepCount: stepCount,
                lastModified: lastModified,
                workspacePath: workspacePath,
                workspaceName: workspaceName,
                diskSizeBytes: diskSize,
                status: summary?.status ?? "",
                parentConversationId: parentId,
                nestingDepth: nestingDepth,
                agentName: agentName,
                hasTranscript: hasTranscript
            ))
        }

        return conversations.sorted { $0.lastModified > $1.lastModified }
    }

    public static func totalConversationSize(id: String, brainDir: URL, paths: AntigravityPaths) -> Int64 {
        let fm = FileManager.default
        var total: Int64 = directorySize(at: brainDir)
        let extraFiles = [
            paths.conversationsDir.appendingPathComponent("\(id).db"),
            paths.conversationsDir.appendingPathComponent("\(id).db-wal"),
            paths.conversationsDir.appendingPathComponent("\(id).db-shm"),
            paths.annotationsDir.appendingPathComponent("\(id).pbtxt"),
            paths.presenceDir.appendingPathComponent("\(id).lock"),
            paths.implicitDir.appendingPathComponent("\(id).pb")
        ]
        for fileURL in extraFiles {
            if let attrs = try? fm.attributesOfItem(atPath: fileURL.path),
               let size = attrs[.size] as? Int64 {
                total += size
            }
        }
        return total
    }

    private static func directorySize(at url: URL) -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey],
            options: []
        ) else {
            return 0
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
               values.isRegularFile == true,
               let size = values.fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    public static func findAgyExecutable() -> String? {
        let candidates = [
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy",
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".gemini/antigravity-cli/bin/agy").path,
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".local/bin/agy").path
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        let proc = Process()
        let pipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        proc.arguments = ["which", "agy"]
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        if (try? proc.run()) != nil {
            proc.waitUntilExit()
            if proc.terminationStatus == 0 {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                if let resolved = String(data: data, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !resolved.isEmpty,
                   FileManager.default.isExecutableFile(atPath: resolved) {
                    return resolved
                }
            }
        }
        return nil
    }

    public static func resumeCommand(for conversation: Conversation, agyPath: String) -> String {
        let quotedAgy = shellQuote(agyPath)
        let quotedId = shellQuote(conversation.id)
        if let workspace = conversation.workspacePath,
           !workspace.isEmpty,
           FileManager.default.fileExists(atPath: workspace) {
            return "cd \(shellQuote(workspace)) && \(quotedAgy) --resume \(quotedId)"
        }
        return "\(quotedAgy) --resume \(quotedId)"
    }

    public static func openInTerminal(conversation: Conversation) throws {
        guard let agyPath = findAgyExecutable() else {
            throw NSError(
                domain: "AntigravityLauncher",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Could not find the `agy` CLI binary in /opt/homebrew/bin or PATH."]
            )
        }
        let command = resumeCommand(for: conversation, agyPath: agyPath)
        let escapedForAppleScript = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")

        let scriptSource = """
        tell application "Terminal"
            activate
            do script "\(escapedForAppleScript)"
        end tell
        """

        let proc = Process()
        let errPipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", scriptSource]
        proc.standardError = errPipe
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            let errMsg = String(data: errData, encoding: .utf8) ?? "Failed to launch Terminal.app"
            throw NSError(
                domain: "AntigravityLauncher",
                code: Int(proc.terminationStatus),
                userInfo: [NSLocalizedDescriptionKey: errMsg.trimmingCharacters(in: .whitespacesAndNewlines)]
            )
        }
    }

    public static func renameConversation(
        id: String,
        newTitle: String,
        paths: AntigravityPaths = AntigravityPaths()
    ) throws {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let annotationURL = paths.annotationsDir.appendingPathComponent("\(id).pbtxt")
        try AnnotationParser.writeTitle(trimmed, at: annotationURL)
        try SQLiteStore.updateTitle(dbURL: paths.summariesDB, conversationId: id, newTitle: trimmed)
    }

    /// Runs `agy conversations clean --yes` (when using the default CLI store) and purges any remaining artifacts across all related folders.
    public static func deleteConversations(
        ids: [String],
        paths: AntigravityPaths = AntigravityPaths(),
        runCLI: Bool = true
    ) throws {
        guard !ids.isEmpty else { return }

        if runCLI, let agyPath = findAgyExecutable() {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: agyPath)
            proc.arguments = ["conversations", "clean", "--yes"] + ids
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            try? proc.run()
            proc.waitUntilExit()
        }

        let fm = FileManager.default
        let idSet = Set(ids)

        for id in ids {
            let brainTarget = paths.brainDir.appendingPathComponent(id, isDirectory: true)
            if fm.fileExists(atPath: brainTarget.path) {
                try fm.removeItem(at: brainTarget)
            }

            let relatedFiles = [
                paths.conversationsDir.appendingPathComponent("\(id).db"),
                paths.conversationsDir.appendingPathComponent("\(id).db-wal"),
                paths.conversationsDir.appendingPathComponent("\(id).db-shm"),
                paths.annotationsDir.appendingPathComponent("\(id).pbtxt"),
                paths.presenceDir.appendingPathComponent("\(id).lock"),
                paths.implicitDir.appendingPathComponent("\(id).pb")
            ]
            for fileURL in relatedFiles where fm.fileExists(atPath: fileURL.path) {
                try? fm.removeItem(at: fileURL)
            }
        }

        try? SQLiteStore.deleteRecords(dbURL: paths.summariesDB, conversationIds: ids)
        cleanConversationMetadataJSON(ids: idSet, url: paths.metadataJSON)
        cleanLastConversationsJSON(ids: idSet, url: paths.lastConversationsJSON)
        cleanHistoryJSONL(ids: idSet, url: paths.historyJSONL)
    }

    private static func cleanConversationMetadataJSON(ids: Set<String>, url: URL) {
        guard let data = try? Data(contentsOf: url),
              var root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              var convMap = root["conversations"] as? [String: Any] else {
            return
        }
        var changed = false
        for id in ids where convMap.removeValue(forKey: id) != nil {
            changed = true
        }
        guard changed else { return }
        root["conversations"] = convMap
        if let updated = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys]) {
            try? updated.write(to: url, options: .atomic)
        }
    }

    private static func cleanLastConversationsJSON(ids: Set<String>, url: URL) {
        guard let data = try? Data(contentsOf: url),
              var map = try? JSONSerialization.jsonObject(with: data) as? [String: String] else {
            return
        }
        let beforeCount = map.count
        map = map.filter { !ids.contains($0.value) }
        guard map.count != beforeCount else { return }
        if let updated = try? JSONSerialization.data(withJSONObject: map, options: [.prettyPrinted, .sortedKeys]) {
            try? updated.write(to: url, options: .atomic)
        }
    }

    private static func cleanHistoryJSONL(ids: Set<String>, url: URL) {
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else { return }
        let lines = raw.components(separatedBy: .newlines)
        var kept: [String] = []
        var removedAny = false

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if let data = trimmed.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let convId = obj["conversationId"] as? String,
               ids.contains(convId) {
                removedAny = true
                continue
            }
            kept.append(line)
        }

        guard removedAny else { return }
        let output = kept.isEmpty ? "" : kept.joined(separator: "\n") + "\n"
        try? output.write(to: url, atomically: true, encoding: .utf8)
    }

    public static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

import Foundation

public enum TranscriptParser {
    private static let isoStyleFractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let isoStyleBasic = Date.ISO8601FormatStyle(includingFractionalSeconds: false)
    private static let assignRegex = try? NSRegularExpression(
        pattern: #"^You have just started\.\s*(?:Your assignment(?:\s*\([^)]*\))?:?)?\s*"#,
        options: [.caseInsensitive]
    )

    public static func parseDate(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        return (try? isoStyleFractional.parse(raw)) ?? (try? isoStyleBasic.parse(raw))
    }

    /// Loads transcript entries from `transcript_full.jsonl` if available, falling back to `transcript.jsonl`.
    public static func loadTranscript(brainDir: URL) -> [TranscriptEntry] {
        autoreleasepool {
            let logsDir = brainDir
                .appendingPathComponent(".system_generated", isDirectory: true)
                .appendingPathComponent("logs", isDirectory: true)
            let fullURL = logsDir.appendingPathComponent("transcript_full.jsonl")
            let compactURL = logsDir.appendingPathComponent("transcript.jsonl")

            let targetURL = FileManager.default.fileExists(atPath: fullURL.path) ? fullURL : compactURL
            guard let data = try? Data(contentsOf: targetURL, options: .mappedIfSafe) else {
                return []
            }
            return parseJSONL(data: data)
        }
    }

    public static func parseJSONL(_ jsonl: String) -> [TranscriptEntry] {
        guard let data = jsonl.data(using: .utf8) else { return [] }
        return parseJSONL(data: data)
    }

    /// Splits raw UTF-8 JSONL data directly by newline bytes to avoid per-line String/Data re-encoding.
    public static func parseJSONL(data: Data) -> [TranscriptEntry] {
        var entries: [TranscriptEntry] = []
        var lineIdx = 0
        var start = data.startIndex
        let end = data.endIndex

        while start < end {
            let newlineIdx = data[start..<end].firstIndex(of: 0x0A) ?? end
            var lineEnd = newlineIdx
            if lineEnd > start, data[data.index(before: lineEnd)] == 0x0D {
                lineEnd = data.index(before: lineEnd)
            }

            if lineEnd > start {
                autoreleasepool {
                    let lineData = data[start..<lineEnd]
                    if let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] {
                        appendEntries(from: obj, lineIdx: lineIdx, into: &entries)
                    }
                }
                lineIdx += 1
            }

            start = newlineIdx < end ? data.index(after: newlineIdx) : end
        }

        return entries
    }

    private static func appendEntries(
        from obj: [String: Any],
        lineIdx: Int,
        into entries: inout [TranscriptEntry]
    ) {
        let stepIndex = obj["step_index"] as? Int ?? lineIdx
        let source = obj["source"] as? String ?? ""
        let type = obj["type"] as? String ?? ""
        let createdAt = parseDate(obj["created_at"] as? String)
        let model = obj["model"] as? String
        let content = obj["content"] as? String ?? ""
        let thinking = obj["thinking"] as? String ?? ""
        let errorText = obj["error"] as? String ?? ""
        let exitCode = obj["exit_code"] as? Int

        if source == "USER_EXPLICIT" || type == "USER_INPUT" {
            let cleaned = cleanUserRequest(content)
            if !cleaned.isEmpty {
                entries.append(TranscriptEntry(
                    id: "\(stepIndex)-user-\(lineIdx)",
                    stepIndex: stepIndex,
                    kind: .user,
                    text: cleaned,
                    createdAt: createdAt
                ))
            }
            return
        }

        if type == "PLANNER_RESPONSE" {
            let trimmedThinking = thinking.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedThinking.isEmpty {
                entries.append(TranscriptEntry(
                    id: "\(stepIndex)-thinking-\(lineIdx)",
                    stepIndex: stepIndex,
                    kind: .thinking,
                    text: trimmedThinking,
                    model: model,
                    createdAt: createdAt
                ))
            }

            if let rawTools = obj["tool_calls"] as? [[String: Any]], !rawTools.isEmpty {
                let calls = rawTools.map { parseToolCall($0) }
                let summaryText = calls.map { call in
                    call.argsSummary.isEmpty ? call.name : "\(call.name)(\(call.argsSummary))"
                }.joined(separator: "\n")
                entries.append(TranscriptEntry(
                    id: "\(stepIndex)-tools-\(lineIdx)",
                    stepIndex: stepIndex,
                    kind: .toolCall,
                    text: summaryText,
                    model: model,
                    createdAt: createdAt,
                    toolCalls: calls
                ))
            }

            let trimmedContent = content.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedContent.isEmpty {
                entries.append(TranscriptEntry(
                    id: "\(stepIndex)-assistant-\(lineIdx)",
                    stepIndex: stepIndex,
                    kind: .assistant,
                    text: trimmedContent,
                    model: model,
                    createdAt: createdAt
                ))
            }

            let trimmedError = errorText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedError.isEmpty {
                entries.append(TranscriptEntry(
                    id: "\(stepIndex)-error-\(lineIdx)",
                    stepIndex: stepIndex,
                    kind: .error,
                    text: trimmedError,
                    model: model,
                    createdAt: createdAt
                ))
            }
            return
        }

        if type == "GENERIC" && source == "MODEL" {
            let trimmedContent = content.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedError = errorText.trimmingCharacters(in: .whitespacesAndNewlines)
            let combined: String
            if !trimmedContent.isEmpty && !trimmedError.isEmpty {
                combined = "\(trimmedContent)\n\(trimmedError)"
            } else {
                combined = trimmedContent.isEmpty ? trimmedError : trimmedContent
            }
            if !combined.isEmpty {
                entries.append(TranscriptEntry(
                    id: "\(stepIndex)-toolout-\(lineIdx)",
                    stepIndex: stepIndex,
                    kind: .toolOutput,
                    text: combined,
                    createdAt: createdAt,
                    exitCode: exitCode
                ))
            }
            return
        }

        if type == "ERROR_MESSAGE" {
            let trimmedErr = errorText.trimmingCharacters(in: .whitespacesAndNewlines)
            let text = trimmedErr.isEmpty ? content.trimmingCharacters(in: .whitespacesAndNewlines) : trimmedErr
            if !text.isEmpty {
                entries.append(TranscriptEntry(
                    id: "\(stepIndex)-syserr-\(lineIdx)",
                    stepIndex: stepIndex,
                    kind: .error,
                    text: text,
                    createdAt: createdAt
                ))
            }
            return
        }

        if source == "SYSTEM" && type != "CHECKPOINT" {
            let cleaned = cleanSystemMessage(content)
            if !cleaned.isEmpty {
                entries.append(TranscriptEntry(
                    id: "\(stepIndex)-sys-\(lineIdx)",
                    stepIndex: stepIndex,
                    kind: .system,
                    text: cleaned,
                    createdAt: createdAt
                ))
            }
        }
    }

    public static func cleanUserRequest(_ raw: String) -> String {
        if let extracted = extractTagContent(tag: "USER_REQUEST", from: raw) {
            return extracted.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var text = raw
        for tag in ["ADDITIONAL_METADATA", "USER_SETTINGS_CHANGE", "SYSTEM_MESSAGE"] {
            if let range = text.range(of: "<\(tag)>") {
                text = String(text[..<range.lowerBound])
            }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func cleanSystemMessage(_ raw: String) -> String {
        let extracted: String
        if let lastOpen = raw.range(of: "<SYSTEM_MESSAGE>", options: .backwards)?.upperBound,
           let close = raw.range(of: "</SYSTEM_MESSAGE>", range: lastOpen..<raw.endIndex)?.lowerBound {
            extracted = String(raw[lastOpen..<close]).trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            extracted = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return stripMessageEnvelope(extracted)
    }

    /// Strips `[Message] timestamp=... sender=... priority=... content=` wrapper from swarm/system messages.
    public static func stripMessageEnvelope(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("[Message] "),
              let contentRange = trimmed.range(of: " content=") else {
            return trimmed
        }
        let header = trimmed[..<contentRange.lowerBound]
        guard header.contains("timestamp=") || header.contains("sender=") || header.contains("priority=") else {
            return trimmed
        }
        return String(trimmed[contentRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Extracts a concise, human-readable title summary for subagent conversations.
    public static func extractSubagentTitleSummary(from entries: [TranscriptEntry], agentName: String = "") -> String {
        let cleanAgent = agentName.trimmingCharacters(in: .whitespacesAndNewlines)

        func cleanCandidate(_ raw: String) -> String {
            var text = stripMessageEnvelope(raw)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return "" }

            // Skip pure board/system notification pings with no real task content.
            let lower = text.lowercased()
            if lower.hasPrefix("[swarm] new board message") ||
               lower.hasPrefix("[notice] all your subagents") ||
               lower.hasPrefix("[swarm update]") {
                return ""
            }

            // Strip "You have just started. Your assignment (...):" boilerplate.
            if let assignRegex {
                let nsRange = NSRange(text.startIndex..., in: text)
                text = assignRegex.stringByReplacingMatches(in: text, range: nsRange, withTemplate: "")
            }

            // Strip leading @agentName mention so we don't duplicate "@city — @city ...".
            if !cleanAgent.isEmpty,
               let mentionRegex = try? NSRegularExpression(
                   pattern: "^@\(NSRegularExpression.escapedPattern(for: cleanAgent))\\b[:\\s-]*",
                   options: [.caseInsensitive]
               ) {
                let nsRange = NSRange(text.startIndex..., in: text)
                text = mentionRegex.stringByReplacingMatches(in: text, range: nsRange, withTemplate: "")
            }

            let singleLine = text
                .components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }
                .joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return singleLine
        }

        let orderedKinds: [TranscriptEntryKind] = [.user, .system, .assistant]
        var bestSummary = ""
        outer: for kind in orderedKinds {
            for entry in entries where entry.kind == kind {
                let candidate = cleanCandidate(entry.text)
                if !candidate.isEmpty {
                    bestSummary = candidate
                    break outer
                }
            }
        }

        let clipped = bestSummary.count > 72 ? String(bestSummary.prefix(72)) + "…" : bestSummary
        if !cleanAgent.isEmpty {
            return clipped.isEmpty ? "@\(cleanAgent)" : "@\(cleanAgent) — \(clipped)"
        }
        return clipped
    }

    private static func extractTagContent(tag: String, from raw: String) -> String? {
        let openTag = "<\(tag)>"
        let closeTag = "</\(tag)>"
        guard let start = raw.range(of: openTag)?.upperBound,
              let end = raw.range(of: closeTag, range: start..<raw.endIndex)?.lowerBound else {
            return nil
        }
        return String(raw[start..<end])
    }

    private static func parseToolCall(_ dict: [String: Any]) -> ToolCallInfo {
        let name = dict["name"] as? String ?? "tool"
        guard let args = dict["args"] as? [String: Any], !args.isEmpty else {
            return ToolCallInfo(name: name, argsSummary: "")
        }
        let pairs = args.keys.sorted().compactMap { key -> String? in
            guard let val = args[key] else { return nil }
            let strVal = String(describing: val)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                .replacingOccurrences(of: "\n", with: " ")
            let clipped = strVal.count > 90 ? String(strVal.prefix(90)) + "…" : strVal
            return "\(key): \(clipped)"
        }
        return ToolCallInfo(name: name, argsSummary: pairs.joined(separator: ", "))
    }
}

import Foundation

public enum TranscriptParser {
    private static let isoStyleFractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let isoStyleBasic = Date.ISO8601FormatStyle(includingFractionalSeconds: false)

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
        if let lastOpen = raw.range(of: "<SYSTEM_MESSAGE>", options: .backwards)?.upperBound,
           let close = raw.range(of: "</SYSTEM_MESSAGE>", range: lastOpen..<raw.endIndex)?.lowerBound {
            return String(raw[lastOpen..<close]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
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
